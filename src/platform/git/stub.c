/*
 * Synchronous child-process capture plus synchronous filesystem primitives for
 * the platform/git adapter.
 *
 * ---------------------------------------------------------------------------
 * moonwiki_git_capture
 * ---------------------------------------------------------------------------
 * Runs a program with an explicit argument vector (never a shell), reads
 * stdout/stderr with a hard capture cap, and returns a single framed buffer:
 *
 *   int32 exit_code
 *   int32 spawn_error      (0 = spawned, otherwise an OS error / 1)
 *   int32 timed_out        (0/1: wall-clock limit hit, tree terminated)
 *   int32 stdout_len
 *   int32 stdout_truncated (0/1, hard capture cap hit)
 *   int32 stderr_len
 *   int32 stderr_truncated (0/1)
 *   uint8 stdout[stdout_len]
 *   uint8 stderr[stderr_len]
 *
 * `stdin_data` / `stdin_len` optionally feed the child's standard input (used
 * by the `git cat-file --batch` request list). The bytes are staged in a
 * private unlinked temporary file (never through a shell or argv); an empty
 * payload keeps the historical `/dev/null` / `NUL` stdin.
 *
 * `timeout_ms` 0 means "no wall-clock cap" (legacy plumbing path). A positive
 * value bounds the whole invocation; on expiry the *process tree* is
 * terminated (Windows: job object; POSIX: process group + SIGKILL) and the
 * frame records `timed_out`.
 *
 * No credentials are ever placed on the command line by this file; it only
 * forwards the argument vector it is given. The caller is responsible for
 * keeping secrets out of argv (they may only travel in the child environment).
 *
 * ---------------------------------------------------------------------------
 * moonwiki_fs_call / moonwiki_fs_measure
 * ---------------------------------------------------------------------------
 * Small synchronous filesystem helpers used by the remote cache path: create
 * directory trees, remove trees, rename, write a file, test existence, and
 * measure a tree's byte/file counts (symlinks/reparse points are never
 * followed). None of them touches credentials.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "moonbit.h"

#define MW_MAX_CAPTURE (8 * 1024 * 1024)

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#endif

typedef struct {
  uint8_t *data;
  int32_t len;
  int32_t cap;
  int32_t truncated;
} mw_buf;

static void mw_buf_init(mw_buf *b) {
  b->data = NULL;
  b->len = 0;
  b->cap = 0;
  b->truncated = 0;
}

static void mw_buf_free(mw_buf *b) {
  free(b->data);
  b->data = NULL;
  b->len = 0;
  b->cap = 0;
}

static int mw_buf_append(mw_buf *b, const uint8_t *src, int32_t n) {
  if (n <= 0) {
    return 0;
  }
  if (b->len >= MW_MAX_CAPTURE) {
    b->truncated = 1;
    return 0;
  }
  int32_t room = MW_MAX_CAPTURE - b->len;
  int32_t take = n < room ? n : room;
  if (b->len + take > b->cap) {
    int32_t cap = b->cap ? b->cap : 4096;
    while (cap < b->len + take) {
      cap *= 2;
    }
    uint8_t *p = (uint8_t *)realloc(b->data, (size_t)cap);
    if (!p) {
      return -1;
    }
    b->data = p;
    b->cap = cap;
  }
  memcpy(b->data + b->len, src, (size_t)take);
  b->len += take;
  if (take < n) {
    b->truncated = 1;
  }
  return 0;
}

static void put_i32(uint8_t *p, int32_t v) {
  memcpy(p, &v, sizeof(v));
}

static void put_i64(uint8_t *p, int64_t v) {
  memcpy(p, &v, sizeof(v));
}

/* ------------------------------------------------------------------------- */
/* Local directory scan/read shared helpers (ADR-015).                       */
/*                                                                           */
/* Frames:                                                                   */
/*   scan: int32 status, int32 entry_count, int32 skipped, int32 payload_len */
/*         payload = repeated [int32 path_len][int32 size][16 bytes hex][path] */
/*   read: int32 status, int32 truncated, int32 data_len, uint8 data[...]    */
/* ------------------------------------------------------------------------- */
#define MW_LOCAL_OK 0
#define MW_LOCAL_MISSING 1
#define MW_LOCAL_NOT_DIR 2
#define MW_LOCAL_ERROR 3
#define MW_LOCAL_TOO_LARGE 4

#define MW_SCAN_MAX_ENTRIES 1000000
#define MW_SCAN_MAX_PATH_BYTES (64 * 1024 * 1024)
#define MW_SCAN_MAX_DEPTH 128
#define MW_SCAN_MAX_PATH_LEN 4096
#define MW_SCAN_MAX_FILE_BYTES ((int64_t)256 * 1024 * 1024)
#define MW_LOCAL_READ_MAX (64 * 1024 * 1024)

typedef struct {
  uint8_t *path;
  int32_t path_len;
  int32_t size;
  char digest[16];
} mw_scan_entry;

typedef struct {
  mw_scan_entry *items;
  int32_t count;
  int32_t cap;
  int32_t skipped;
  int64_t path_bytes;
  int32_t status;
} mw_scan_ctx;

static uint64_t mw_fnv1a_init(void) { return 14695981039346656037ULL; }

static uint64_t mw_fnv1a_update(uint64_t h, const uint8_t *p, int32_t n) {
  for (int32_t i = 0; i < n; i++) {
    h ^= (uint64_t)p[i];
    h *= 1099511628211ULL;
  }
  return h;
}

static void mw_fnv1a_hex(uint64_t h, char out[16]) {
  static const char hex[] = "0123456789abcdef";
  for (int i = 15; i >= 0; i--) {
    out[i] = hex[h & 0xF];
    h >>= 4;
  }
}

static void mw_scan_ctx_init(mw_scan_ctx *c) {
  c->items = NULL;
  c->count = 0;
  c->cap = 0;
  c->skipped = 0;
  c->path_bytes = 0;
  c->status = 0;
}

static void mw_scan_ctx_free(mw_scan_ctx *c) {
  for (int32_t i = 0; i < c->count; i++) {
    free(c->items[i].path);
  }
  free(c->items);
  c->items = NULL;
  c->count = 0;
  c->cap = 0;
}

static void mw_scan_ctx_add(mw_scan_ctx *c, const uint8_t *path, int32_t len,
                            int64_t size, const char digest[16]) {
  if (c->status != 0) {
    return;
  }
  if (len <= 0 || len > MW_SCAN_MAX_PATH_LEN ||
      c->count >= MW_SCAN_MAX_ENTRIES ||
      c->path_bytes + (int64_t)len > (int64_t)MW_SCAN_MAX_PATH_BYTES) {
    c->status = MW_LOCAL_TOO_LARGE;
    return;
  }
  if (size < 0 || size > MW_SCAN_MAX_FILE_BYTES || size > 2147483647LL) {
    c->status = MW_LOCAL_TOO_LARGE;
    return;
  }
  if (c->count >= c->cap) {
    int32_t next = c->cap ? c->cap * 2 : 64;
    if (next > MW_SCAN_MAX_ENTRIES) {
      next = MW_SCAN_MAX_ENTRIES;
    }
    mw_scan_entry *p =
        (mw_scan_entry *)realloc(c->items, (size_t)next * sizeof(mw_scan_entry));
    if (!p) {
      c->status = MW_LOCAL_ERROR;
      return;
    }
    c->items = p;
    c->cap = next;
  }
  uint8_t *copy = (uint8_t *)malloc((size_t)len);
  if (!copy) {
    c->status = MW_LOCAL_ERROR;
    return;
  }
  memcpy(copy, path, (size_t)len);
  mw_scan_entry *e = &c->items[c->count];
  e->path = copy;
  e->path_len = len;
  e->size = (int32_t)size;
  memcpy(e->digest, digest, 16);
  c->count++;
  c->path_bytes += (int64_t)len;
}

static int mw_scan_cmp(const void *a, const void *b) {
  const mw_scan_entry *x = (const mw_scan_entry *)a;
  const mw_scan_entry *y = (const mw_scan_entry *)b;
  int32_t n = x->path_len < y->path_len ? x->path_len : y->path_len;
  int cmp = n > 0 ? memcmp(x->path, y->path, (size_t)n) : 0;
  if (cmp != 0) {
    return cmp < 0 ? -1 : 1;
  }
  if (x->path_len == y->path_len) {
    return 0;
  }
  return x->path_len < y->path_len ? -1 : 1;
}

static moonbit_bytes_t mw_scan_frame(mw_scan_ctx *c) {
  int32_t status = c->status;
  int32_t count = status == 0 ? c->count : 0;
  int32_t payload = 0;
  if (status == 0) {
    qsort(c->items, (size_t)count, sizeof(mw_scan_entry), mw_scan_cmp);
    for (int32_t i = 0; i < count; i++) {
      int64_t need = 24 + (int64_t)c->items[i].path_len;
      if (payload + need > 2147483647LL - 16) {
        status = MW_LOCAL_TOO_LARGE;
        break;
      }
      payload += (int32_t)need;
    }
  }
  if (status != 0) {
    count = 0;
    payload = 0;
  }
  int32_t total = 16 + payload;
  moonbit_bytes_t r = moonbit_make_bytes_raw(total);
  put_i32(r + 0, status);
  put_i32(r + 4, count);
  put_i32(r + 8, c->skipped);
  put_i32(r + 12, payload);
  int32_t off = 16;
  for (int32_t i = 0; i < count; i++) {
    mw_scan_entry *e = &c->items[i];
    put_i32(r + off, e->path_len);
    put_i32(r + off + 4, e->size);
    memcpy(r + off + 8, e->digest, 16);
    memcpy(r + off + 24, e->path, (size_t)e->path_len);
    off += 24 + e->path_len;
  }
  return r;
}

static moonbit_bytes_t mw_local_scan_status_frame(int32_t status) {
  moonbit_bytes_t r = moonbit_make_bytes_raw(16);
  put_i32(r + 0, status);
  put_i32(r + 4, 0);
  put_i32(r + 8, 0);
  put_i32(r + 12, 0);
  return r;
}

static moonbit_bytes_t mw_local_read_frame(int32_t status, int32_t truncated,
                                           const uint8_t *data, int32_t len) {
  int32_t total = 12 + (status == MW_LOCAL_OK ? len : 0);
  moonbit_bytes_t r = moonbit_make_bytes_raw(total);
  put_i32(r + 0, status);
  put_i32(r + 4, status == MW_LOCAL_OK ? truncated : 0);
  put_i32(r + 8, status == MW_LOCAL_OK ? len : 0);
  if (status == MW_LOCAL_OK && len > 0 && data != NULL) {
    memcpy(r + 12, data, (size_t)len);
  }
  return r;
}

/* Safe repository-relative path check shared by read (defense in depth; the
 * MoonBit caller already validated via @model.RepoPath). */
static int mw_rel_path_valid(const uint8_t *p, int32_t n) {
  if (n <= 0 || n > MW_SCAN_MAX_PATH_LEN || p[0] == '/') {
    return 0;
  }
  int32_t seg_start = 0;
  for (int32_t i = 0; i <= n; i++) {
    uint8_t c = (i < n) ? p[i] : '/';
    if (i < n && (c == 0 || c == '\\')) {
      return 0;
    }
    if (c == '/') {
      int32_t len = i - seg_start;
      if (len == 0) {
        return 0;
      }
      if (len == 1 && p[seg_start] == '.') {
        return 0;
      }
      if (len == 2 && p[seg_start] == '.' && p[seg_start + 1] == '.') {
        return 0;
      }
      seg_start = i + 1;
    }
  }
  return 1;
}

static int mw_utf8_valid(const uint8_t *s, int32_t n) {
  int32_t i = 0;
  while (i < n) {
    uint8_t c = s[i];
    if (c < 0x80) {
      i += 1;
    } else if (c >= 0xC2 && c <= 0xDF) {
      if (i + 1 >= n || (s[i + 1] & 0xC0) != 0x80) {
        return 0;
      }
      i += 2;
    } else if (c >= 0xE0 && c <= 0xEF) {
      if (i + 2 >= n || (s[i + 1] & 0xC0) != 0x80 ||
          (s[i + 2] & 0xC0) != 0x80) {
        return 0;
      }
      if (c == 0xE0 && s[i + 1] < 0xA0) {
        return 0;
      }
      if (c == 0xED && s[i + 1] >= 0xA0) {
        return 0;
      }
      i += 3;
    } else if (c >= 0xF0 && c <= 0xF4) {
      if (i + 3 >= n || (s[i + 1] & 0xC0) != 0x80 ||
          (s[i + 2] & 0xC0) != 0x80 || (s[i + 3] & 0xC0) != 0x80) {
        return 0;
      }
      if (c == 0xF0 && s[i + 1] < 0x90) {
        return 0;
      }
      if (c == 0xF4 && s[i + 1] >= 0x90) {
        return 0;
      }
      i += 4;
    } else {
      return 0;
    }
  }
  return 1;
}

#define MW_FRAME_HEADER 28

static moonbit_bytes_t mw_frame(int32_t exit_code, int32_t spawn_err,
                                int32_t timed_out, const mw_buf *out,
                                const mw_buf *err) {
  int32_t total = MW_FRAME_HEADER + out->len + err->len;
  moonbit_bytes_t r = moonbit_make_bytes_raw(total);
  put_i32(r + 0, exit_code);
  put_i32(r + 4, spawn_err);
  put_i32(r + 8, timed_out);
  put_i32(r + 12, out->len);
  put_i32(r + 16, out->truncated);
  put_i32(r + 20, err->len);
  put_i32(r + 24, err->truncated);
  if (out->len > 0) {
    memcpy(r + MW_FRAME_HEADER, out->data, (size_t)out->len);
  }
  if (err->len > 0) {
    memcpy(r + MW_FRAME_HEADER + out->len, err->data, (size_t)err->len);
  }
  return r;
}

/* ------------------------------------------------------------------------- */
/* Shared filesystem operation codes (mirrored in MoonBit `fssync.mbt`).     */
/* ------------------------------------------------------------------------- */
#define MW_FS_ENSURE_DIR 0
#define MW_FS_REMOVE_TREE 1
#define MW_FS_RENAME 2
#define MW_FS_WRITE_FILE 3
#define MW_FS_EXISTS 4
#define MW_FS_CHMOD_PRIVATE 5

#define MW_FS_OK 0
#define MW_FS_MISSING 1
#define MW_FS_ERROR 2

#ifdef _WIN32

/* ------------------------------------------------------------------------- */
/* Windows: path conversion helpers                                          */
/* ------------------------------------------------------------------------- */

static WCHAR *mw_utf8_to_utf16(const uint8_t *s, int32_t n) {
  int need = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, (const char *)s,
                                 n, NULL, 0);
  if (need <= 0) {
    return NULL;
  }
  WCHAR *w = (WCHAR *)malloc(((size_t)need + 1) * sizeof(WCHAR));
  if (!w) {
    return NULL;
  }
  int got = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, (const char *)s,
                                n, w, need);
  if (got <= 0) {
    free(w);
    return NULL;
  }
  w[got] = L'\0';
  return w;
}

static WCHAR *mw_join_w(const WCHAR *a, const WCHAR *b) {
  size_t la = wcslen(a);
  size_t lb = wcslen(b);
  WCHAR *out = (WCHAR *)malloc((la + lb + 2) * sizeof(WCHAR));
  if (!out) {
    return NULL;
  }
  memcpy(out, a, (la + 1) * sizeof(WCHAR));
  size_t sep = (la > 0 && (a[la - 1] == L'\\' || a[la - 1] == L'/')) ? 0 : 1;
  if (sep) {
    out[la] = L'\\';
  }
  memcpy(out + la + sep, b, (lb + 1) * sizeof(WCHAR));
  return out;
}

static int mw_is_dir(const WCHAR *path) {
  DWORD attr = GetFileAttributesW(path);
  return attr != INVALID_FILE_ATTRIBUTES && (attr & FILE_ATTRIBUTE_DIRECTORY);
}

/* CreateDirectoryW for every prefix of `path`; all errors are retried at the
 * end by checking the final directory, so an existing prefix is not an error. */
static int mw_ensure_dir_w(const WCHAR *path) {
  size_t len = wcslen(path);
  WCHAR *tmp = (WCHAR *)malloc((len + 1) * sizeof(WCHAR));
  if (!tmp) {
    return MW_FS_ERROR;
  }
  memcpy(tmp, path, (len + 1) * sizeof(WCHAR));
  for (size_t i = 1; i < len; i++) {
    if (tmp[i] == L'\\' || tmp[i] == L'/') {
      WCHAR saved = tmp[i];
      tmp[i] = L'\0';
      (void)CreateDirectoryW(tmp, NULL);
      tmp[i] = saved;
    }
  }
  (void)CreateDirectoryW(tmp, NULL);
  free(tmp);
  return mw_is_dir(path) ? MW_FS_OK : MW_FS_ERROR;
}

static int mw_remove_tree_w(const WCHAR *path) {
  DWORD attr = GetFileAttributesW(path);
  if (attr == INVALID_FILE_ATTRIBUTES) {
    DWORD err = GetLastError();
    return (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND)
               ? MW_FS_OK
               : MW_FS_ERROR;
  }
  if (attr & FILE_ATTRIBUTE_DIRECTORY) {
    WCHAR *pattern = mw_join_w(path, L"*");
    if (!pattern) {
      return MW_FS_ERROR;
    }
    WIN32_FIND_DATAW fd;
    HANDLE h = FindFirstFileW(pattern, &fd);
    if (h != INVALID_HANDLE_VALUE) {
      do {
        if (wcscmp(fd.cFileName, L".") == 0 ||
            wcscmp(fd.cFileName, L"..") == 0) {
          continue;
        }
        WCHAR *child = mw_join_w(path, fd.cFileName);
        if (!child) {
          FindClose(h);
          free(pattern);
          return MW_FS_ERROR;
        }
        (void)mw_remove_tree_w(child);
        free(child);
      } while (FindNextFileW(h, &fd));
      FindClose(h);
    }
    free(pattern);
    if (attr & FILE_ATTRIBUTE_READONLY) {
      (void)SetFileAttributesW(path, FILE_ATTRIBUTE_NORMAL);
    }
    return RemoveDirectoryW(path) ? MW_FS_OK : MW_FS_ERROR;
  }
  if (attr & FILE_ATTRIBUTE_READONLY) {
    (void)SetFileAttributesW(path, FILE_ATTRIBUTE_NORMAL);
  }
  if (attr & FILE_ATTRIBUTE_REPARSE_POINT) {
    return RemoveDirectoryW(path) ? MW_FS_OK : MW_FS_ERROR;
  }
  return DeleteFileW(path) ? MW_FS_OK : MW_FS_ERROR;
}

static int mw_write_file_w(const WCHAR *path, const uint8_t *data, int32_t n) {
  HANDLE h = CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS,
                         FILE_ATTRIBUTE_NORMAL, NULL);
  if (h == INVALID_HANDLE_VALUE) {
    return MW_FS_ERROR;
  }
  int32_t written = 0;
  while (written < n) {
    DWORD chunk = 0;
    DWORD want = (DWORD)(n - written);
    if (!WriteFile(h, data + written, want, &chunk, NULL) || chunk == 0) {
      CloseHandle(h);
      return MW_FS_ERROR;
    }
    written += (int32_t)chunk;
  }
  CloseHandle(h);
  return MW_FS_OK;
}

static void mw_measure_w(const WCHAR *path, int64_t *bytes, int32_t *files) {
  DWORD attr = GetFileAttributesW(path);
  if (attr == INVALID_FILE_ATTRIBUTES) {
    return;
  }
  if (attr & FILE_ATTRIBUTE_REPARSE_POINT) {
    return; /* never follow links/reparse points */
  }
  if (!(attr & FILE_ATTRIBUTE_DIRECTORY)) {
    return;
  }
  WCHAR *pattern = mw_join_w(path, L"*");
  if (!pattern) {
    return;
  }
  WIN32_FIND_DATAW fd;
  HANDLE h = FindFirstFileW(pattern, &fd);
  if (h == INVALID_HANDLE_VALUE) {
    free(pattern);
    return;
  }
  do {
    if (wcscmp(fd.cFileName, L".") == 0 || wcscmp(fd.cFileName, L"..") == 0) {
      continue;
    }
    if (fd.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) {
      continue;
    }
    if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
      WCHAR *child = mw_join_w(path, fd.cFileName);
      if (child) {
        mw_measure_w(child, bytes, files);
        free(child);
      }
    } else {
      *bytes += ((int64_t)fd.nFileSizeHigh << 32) | (int64_t)fd.nFileSizeLow;
      *files += 1;
    }
  } while (FindNextFileW(h, &fd));
  FindClose(h);
  free(pattern);
}

/* ------------------------------------------------------------------------- */
/* Windows: local directory snapshot scan/read (ADR-015)                     */
/* ------------------------------------------------------------------------- */

static uint8_t *mw_utf16_to_utf8(const WCHAR *w, int32_t *out_len) {
  int need = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, w, -1, NULL, 0,
                                 NULL, NULL);
  if (need <= 0) {
    return NULL;
  }
  uint8_t *buf = (uint8_t *)malloc((size_t)need);
  if (!buf) {
    return NULL;
  }
  int got = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, w, -1,
                                (char *)buf, need, NULL, NULL);
  if (got <= 0) {
    free(buf);
    return NULL;
  }
  *out_len = got - 1;
  return buf;
}

static int mw_hash_file_w(const WCHAR *path, char digest[16],
                          int64_t *size_out) {
  HANDLE h = CreateFileW(
      path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
      NULL, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_SEQUENTIAL_SCAN,
      NULL);
  if (h == INVALID_HANDLE_VALUE) {
    return -1;
  }
  LARGE_INTEGER sz;
  if (!GetFileSizeEx(h, &sz)) {
    CloseHandle(h);
    return -1;
  }
  if (sz.QuadPart < 0 || sz.QuadPart > MW_SCAN_MAX_FILE_BYTES) {
    CloseHandle(h);
    return -2;
  }
  uint64_t hash = mw_fnv1a_init();
  uint8_t buf[65536];
  for (;;) {
    DWORD got = 0;
    if (!ReadFile(h, buf, (DWORD)sizeof(buf), &got, NULL)) {
      CloseHandle(h);
      return -1;
    }
    if (got == 0) {
      break;
    }
    hash = mw_fnv1a_update(hash, buf, (int32_t)got);
  }
  CloseHandle(h);
  *size_out = sz.QuadPart;
  mw_fnv1a_hex(hash, digest);
  return 0;
}

static void mw_scan_dir_w(mw_scan_ctx *ctx, const WCHAR *dir,
                          const uint8_t *rel, int32_t rel_len, int32_t depth) {
  if (ctx->status != 0) {
    return;
  }
  if (depth > MW_SCAN_MAX_DEPTH) {
    ctx->status = MW_LOCAL_TOO_LARGE;
    return;
  }
  WCHAR *pattern = mw_join_w(dir, L"*");
  if (!pattern) {
    ctx->status = MW_LOCAL_ERROR;
    return;
  }
  WIN32_FIND_DATAW fd;
  HANDLE h = FindFirstFileW(pattern, &fd);
  if (h == INVALID_HANDLE_VALUE) {
    DWORD err = GetLastError();
    free(pattern);
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
      return;
    }
    ctx->status = MW_LOCAL_ERROR;
    return;
  }
  do {
    if (ctx->status != 0) {
      break;
    }
    if (wcscmp(fd.cFileName, L".") == 0 || wcscmp(fd.cFileName, L"..") == 0) {
      continue;
    }
    if (wcscmp(fd.cFileName, L".git") == 0) {
      continue;
    }
    if (fd.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) {
      continue; /* never follow symlinks / junctions / reparse points */
    }
    int32_t name_len = 0;
    uint8_t *name = mw_utf16_to_utf8(fd.cFileName, &name_len);
    if (name == NULL) {
      ctx->skipped += 1; /* unrepresentable name: safe skip + count */
      continue;
    }
    int32_t sep = rel_len > 0 ? 1 : 0;
    int32_t full_len = rel_len + sep + name_len;
    if (full_len <= 0 || full_len > MW_SCAN_MAX_PATH_LEN) {
      ctx->skipped += 1;
      free(name);
      continue;
    }
    uint8_t *child_rel = (uint8_t *)malloc((size_t)full_len);
    if (!child_rel) {
      free(name);
      ctx->status = MW_LOCAL_ERROR;
      break;
    }
    if (rel_len > 0) {
      memcpy(child_rel, rel, (size_t)rel_len);
      child_rel[rel_len] = '/';
    }
    memcpy(child_rel + rel_len + sep, name, (size_t)name_len);
    free(name);
    if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
      WCHAR *child = mw_join_w(dir, fd.cFileName);
      if (!child) {
        free(child_rel);
        ctx->status = MW_LOCAL_ERROR;
        break;
      }
      mw_scan_dir_w(ctx, child, child_rel, full_len, depth + 1);
      free(child);
    } else if (!mw_rel_path_valid(child_rel, full_len)) {
      ctx->skipped += 1;
    } else {
      WCHAR *child = mw_join_w(dir, fd.cFileName);
      if (!child) {
        free(child_rel);
        ctx->status = MW_LOCAL_ERROR;
        break;
      }
      char digest[16];
      int64_t size = 0;
      int hr = mw_hash_file_w(child, digest, &size);
      free(child);
      if (hr == -2) {
        ctx->status = MW_LOCAL_TOO_LARGE;
      } else if (hr != 0) {
        ctx->status = MW_LOCAL_ERROR;
      } else {
        mw_scan_ctx_add(ctx, child_rel, full_len, size, digest);
      }
    }
    free(child_rel);
  } while (FindNextFileW(h, &fd));
  FindClose(h);
  free(pattern);
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_local_stat(moonbit_bytes_t root, int32_t root_len) {
  WCHAR *r = mw_utf8_to_utf16(root, root_len);
  if (r == NULL) {
    return MW_LOCAL_ERROR;
  }
  DWORD attr = GetFileAttributesW(r);
  int32_t status;
  if (attr == INVALID_FILE_ATTRIBUTES) {
    DWORD err = GetLastError();
    status = (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND)
                 ? MW_LOCAL_MISSING
                 : MW_LOCAL_ERROR;
  } else if (!(attr & FILE_ATTRIBUTE_DIRECTORY)) {
    status = MW_LOCAL_NOT_DIR;
  } else {
    status = MW_LOCAL_OK;
  }
  free(r);
  return status;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_local_scan(moonbit_bytes_t root, int32_t root_len) {
  WCHAR *r = mw_utf8_to_utf16(root, root_len);
  if (r == NULL) {
    return mw_local_scan_status_frame(MW_LOCAL_ERROR);
  }
  DWORD attr = GetFileAttributesW(r);
  if (attr == INVALID_FILE_ATTRIBUTES) {
    DWORD err = GetLastError();
    free(r);
    return mw_local_scan_status_frame(
        (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND)
            ? MW_LOCAL_MISSING
            : MW_LOCAL_ERROR);
  }
  if (!(attr & FILE_ATTRIBUTE_DIRECTORY)) {
    free(r);
    return mw_local_scan_status_frame(MW_LOCAL_NOT_DIR);
  }
  mw_scan_ctx ctx;
  mw_scan_ctx_init(&ctx);
  mw_scan_dir_w(&ctx, r, NULL, 0, 0);
  free(r);
  moonbit_bytes_t frame = mw_scan_frame(&ctx);
  mw_scan_ctx_free(&ctx);
  return frame;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_local_read(moonbit_bytes_t root, int32_t root_len,
                                    moonbit_bytes_t rel, int32_t rel_len,
                                    int32_t byte_limit) {
  if (byte_limit < 0 || byte_limit > MW_LOCAL_READ_MAX) {
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  if (!mw_rel_path_valid(rel, rel_len)) {
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  WCHAR *r = mw_utf8_to_utf16(root, root_len);
  if (r == NULL) {
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  WCHAR *rel_w = mw_utf8_to_utf16(rel, rel_len);
  if (rel_w == NULL) {
    free(r);
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  for (WCHAR *p = rel_w; *p; p++) {
    if (*p == L'/') {
      *p = L'\\';
    }
  }
  WCHAR *full = mw_join_w(r, rel_w);
  free(r);
  free(rel_w);
  if (!full) {
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  DWORD attr = GetFileAttributesW(full);
  if (attr == INVALID_FILE_ATTRIBUTES) {
    DWORD err = GetLastError();
    free(full);
    return mw_local_read_frame(
        (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND)
            ? MW_LOCAL_MISSING
            : MW_LOCAL_ERROR,
        0, NULL, 0);
  }
  if ((attr & FILE_ATTRIBUTE_DIRECTORY) ||
      (attr & FILE_ATTRIBUTE_REPARSE_POINT)) {
    free(full);
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  HANDLE h = CreateFileW(
      full, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
      NULL, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_SEQUENTIAL_SCAN,
      NULL);
  free(full);
  if (h == INVALID_HANDLE_VALUE) {
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  LARGE_INTEGER sz;
  if (!GetFileSizeEx(h, &sz) || sz.QuadPart < 0) {
    CloseHandle(h);
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  if (sz.QuadPart > MW_SCAN_MAX_FILE_BYTES) {
    CloseHandle(h);
    return mw_local_read_frame(MW_LOCAL_TOO_LARGE, 0, NULL, 0);
  }
  int32_t truncated = sz.QuadPart > (int64_t)byte_limit ? 1 : 0;
  int64_t take64 =
      sz.QuadPart < (int64_t)byte_limit ? sz.QuadPart : (int64_t)byte_limit;
  int32_t take = (int32_t)take64;
  uint8_t *buf = take > 0 ? (uint8_t *)malloc((size_t)take) : NULL;
  if (take > 0 && !buf) {
    CloseHandle(h);
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  int32_t got_total = 0;
  while (got_total < take) {
    DWORD got = 0;
    if (!ReadFile(h, buf + got_total, (DWORD)(take - got_total), &got, NULL)) {
      free(buf);
      CloseHandle(h);
      return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
    }
    if (got == 0) {
      break;
    }
    got_total += (int32_t)got;
  }
  CloseHandle(h);
  moonbit_bytes_t frame =
      mw_local_read_frame(MW_LOCAL_OK, truncated, buf, got_total);
  free(buf);
  return frame;
}

/* ------------------------------------------------------------------------- */
/* Windows: process capture with job-object tree kill                        */
/* ------------------------------------------------------------------------- */

typedef struct {
  HANDLE handle;
  mw_buf *buf;
} mw_reader;

static DWORD WINAPI mw_read_thread(LPVOID param) {
  mw_reader *r = (mw_reader *)param;
  uint8_t tmp[4096];
  for (;;) {
    DWORD got = 0;
    if (!ReadFile(r->handle, tmp, sizeof(tmp), &got, NULL) || got == 0) {
      break;
    }
    if (mw_buf_append(r->buf, tmp, (int32_t)got) != 0) {
      break;
    }
  }
  return 0;
}

static void mw_drain(HANDLE h, mw_buf *buf) {
  uint8_t tmp[4096];
  for (;;) {
    DWORD got = 0;
    if (!ReadFile(h, tmp, sizeof(tmp), &got, NULL) || got == 0) {
      break;
    }
    if (mw_buf_append(buf, tmp, (int32_t)got) != 0) {
      break;
    }
  }
}

static int mw_reserve(WCHAR **buf, int32_t *cap, int32_t need) {
  if (need <= *cap) {
    return 0;
  }
  int32_t c = *cap ? *cap : 256;
  while (c < need) {
    c *= 2;
  }
  WCHAR *p = (WCHAR *)realloc(*buf, (size_t)c * sizeof(WCHAR));
  if (!p) {
    return -1;
  }
  *buf = p;
  *cap = c;
  return 0;
}

/* Quote one argument for a CreateProcessW command line (no shell involved). */
static int mw_append_arg(WCHAR **buf, int32_t *len, int32_t *cap,
                         const WCHAR *arg) {
  int32_t need = 0;
  int quote = (arg[0] == L'\0');
  int backslashes = 0;
  for (const WCHAR *p = arg;; p++) {
    if (*p == L'\\') {
      backslashes++;
      continue;
    }
    if (*p == L' ' || *p == L'\t' || *p == L'"') {
      quote = 1;
    }
    if (*p == L'"') {
      need += backslashes * 2 + 2;
    } else if (*p == L'\0') {
      need += backslashes + (quote ? 1 : 0);
      break;
    } else {
      need += backslashes + 1;
    }
    backslashes = 0;
  }
  need += quote ? 2 : 0;
  if (mw_reserve(buf, cap, *len + need + 1) != 0) {
    return -1;
  }
  WCHAR *out = *buf + *len;
  int32_t pos = 0;
  if (quote) {
    out[pos] = L'"';
    pos++;
  }
  backslashes = 0;
  for (const WCHAR *p = arg;; p++) {
    if (*p == L'\\') {
      backslashes++;
      continue;
    }
    if (*p == L'"') {
      for (int i = 0; i < backslashes * 2 + 1; i++) {
        out[pos] = L'\\';
        pos++;
      }
      out[pos] = L'"';
      pos++;
      backslashes = 0;
    } else if (*p == L'\0') {
      for (int i = 0; i < backslashes; i++) {
        out[pos] = L'\\';
        pos++;
      }
      break;
    } else {
      for (int i = 0; i < backslashes; i++) {
        out[pos] = L'\\';
        pos++;
      }
      out[pos] = *p;
      pos++;
      backslashes = 0;
    }
  }
  if (quote) {
    out[pos] = L'"';
    pos++;
  }
  *len += pos;
  return 0;
}

/* Case-insensitive (ASCII) check that an entry's name starts with `prefix`. */
static int mw_name_has_prefix(const WCHAR *entry, const WCHAR *prefix) {
  for (;;) {
    WCHAR p = *prefix;
    if (p == L'\0') {
      return 1;
    }
    WCHAR e = *entry;
    if (e == L'\0' || e == L'=') {
      return 0;
    }
    WCHAR ue = (e >= L'a' && e <= L'z') ? (WCHAR)(e - 32) : e;
    WCHAR up = (p >= L'a' && p <= L'z') ? (WCHAR)(p - 32) : p;
    if (ue != up) {
      return 0;
    }
    entry++;
    prefix++;
  }
}

static int mw_entry_matches_any_prefix(const WCHAR *entry,
                                       const WCHAR *prefixes) {
  for (const WCHAR *p = prefixes; *p; p += wcslen(p) + 1) {
    if (mw_name_has_prefix(entry, p)) {
      return 1;
    }
  }
  return 0;
}

/* True when `entry` and `override` ("NAME=VALUE") share the same name. */
static int mw_same_env_name(const WCHAR *entry, const WCHAR *override) {
  for (;;) {
    WCHAR o = *override;
    if (o == L'\0' || o == L'=') {
      return o == L'=' && *entry == L'=';
    }
    WCHAR e = *entry;
    if (e == L'\0' || e == L'=') {
      return 0;
    }
    WCHAR ue = (e >= L'a' && e <= L'z') ? (WCHAR)(e - 32) : e;
    WCHAR uo = (o >= L'a' && o <= L'z') ? (WCHAR)(o - 32) : o;
    if (ue != uo) {
      return 0;
    }
    entry++;
    override++;
  }
}

static int mw_compare_env_names(const void *a, const void *b) {
  const WCHAR *x = *(const WCHAR *const *)a;
  const WCHAR *y = *(const WCHAR *const *)b;
  for (;;) {
    WCHAR cx = *x;
    WCHAR cy = *y;
    WCHAR ux = (cx >= L'a' && cx <= L'z') ? (WCHAR)(cx - 32) : cx;
    WCHAR uy = (cy >= L'a' && cy <= L'z') ? (WCHAR)(cy - 32) : cy;
    if (ux != uy) {
      return ux < uy ? -1 : 1;
    }
    if (cx == L'\0') {
      return 0;
    }
    x++;
    y++;
  }
}

/*
 * Build a CreateProcessW environment block from the *parent* environment:
 * drop entries whose name matches a prefix, drop entries overridden by name,
 * append the overrides, then sort case-insensitively (as CreateProcessW
 * requires). Building from GetEnvironmentStringsW keeps the special
 * `=C:=...` drive entries and the original encoding; it also avoids handing
 * CreateProcessW a hand-packed block it may reject with ERROR_INVALID_PARAMETER.
 */
static WCHAR *mw_build_child_env(const WCHAR *prefixes,
                                 const WCHAR *overrides) {
  LPWCH parent = GetEnvironmentStringsW();
  if (parent == NULL) {
    return NULL;
  }
  size_t parent_count = 0;
  for (const WCHAR *p = parent; *p; p += wcslen(p) + 1) {
    parent_count++;
  }
  size_t override_count = 0;
  for (const WCHAR *p = overrides; *p; p += wcslen(p) + 1) {
    override_count++;
  }
  size_t cap = parent_count + override_count;
  const WCHAR **items =
      (const WCHAR **)malloc((cap ? cap : 1) * sizeof(const WCHAR *));
  if (items == NULL) {
    FreeEnvironmentStringsW(parent);
    return NULL;
  }
  size_t n = 0;
  for (const WCHAR *p = parent; *p; p += wcslen(p) + 1) {
    if (mw_entry_matches_any_prefix(p, prefixes)) {
      continue;
    }
    int overridden = 0;
    for (const WCHAR *q = overrides; *q; q += wcslen(q) + 1) {
      if (mw_same_env_name(p, q)) {
        overridden = 1;
        break;
      }
    }
    if (!overridden) {
      items[n++] = p;
    }
  }
  for (const WCHAR *q = overrides; *q; q += wcslen(q) + 1) {
    items[n++] = q;
  }
  qsort(items, n, sizeof(const WCHAR *), mw_compare_env_names);
  size_t total = 1;
  for (size_t i = 0; i < n; i++) {
    total += wcslen(items[i]) + 1;
  }
  WCHAR *block = (WCHAR *)malloc(total * sizeof(WCHAR));
  if (block != NULL) {
    size_t pos = 0;
    for (size_t i = 0; i < n; i++) {
      size_t len = wcslen(items[i]);
      memcpy(block + pos, items[i], len * sizeof(WCHAR));
      pos += len;
      block[pos] = L'\0';
      pos++;
    }
    block[pos] = L'\0';
  }
  free(items);
  FreeEnvironmentStringsW(parent);
  return block;
}

/* Convert a NUL-separated UTF-8 list; an empty list becomes one empty string. */
static WCHAR *mw_list_to_utf16(const uint8_t *s, int32_t n) {
  if (n <= 0) {
    WCHAR *w = (WCHAR *)malloc(sizeof(WCHAR));
    if (w != NULL) {
      w[0] = L'\0';
    }
    return w;
  }
  return mw_utf8_to_utf16(s, n);
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_fs_call(int32_t op, moonbit_bytes_t path, int32_t path_len,
                         moonbit_bytes_t arg, int32_t arg_len) {
  WCHAR *p = mw_utf8_to_utf16(path, path_len);
  if (p == NULL) {
    return MW_FS_ERROR;
  }
  int32_t result = MW_FS_ERROR;
  switch (op) {
  case MW_FS_ENSURE_DIR:
    result = mw_ensure_dir_w(p);
    break;
  case MW_FS_REMOVE_TREE:
    result = mw_remove_tree_w(p);
    break;
  case MW_FS_RENAME: {
    WCHAR *to = mw_utf8_to_utf16(arg, arg_len);
    if (to != NULL) {
      result = MoveFileExW(p, to, MOVEFILE_WRITE_THROUGH) ? MW_FS_OK
                                                          : MW_FS_ERROR;
      free(to);
    }
    break;
  }
  case MW_FS_WRITE_FILE:
    result = mw_write_file_w(p, arg, arg_len);
    break;
  case MW_FS_EXISTS:
    result = GetFileAttributesW(p) != INVALID_FILE_ATTRIBUTES ? 1 : 0;
    break;
  case MW_FS_CHMOD_PRIVATE:
    /* Windows has no POSIX mode bits; the file lives in the per-user cache
     * directory and the askpass helper carries no secret. */
    result = MW_FS_OK;
    break;
  default:
    result = MW_FS_ERROR;
    break;
  }
  free(p);
  return result;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_fs_measure(moonbit_bytes_t path, int32_t path_len) {
  WCHAR *p = mw_utf8_to_utf16(path, path_len);
  moonbit_bytes_t r = moonbit_make_bytes_raw(16);
  int32_t status = MW_FS_ERROR;
  int64_t bytes = 0;
  int32_t files = 0;
  if (p != NULL) {
    DWORD attr = GetFileAttributesW(p);
    if (attr == INVALID_FILE_ATTRIBUTES) {
      status = MW_FS_MISSING;
    } else {
      mw_measure_w(p, &bytes, &files);
      status = MW_FS_OK;
    }
    free(p);
  }
  put_i32(r + 0, status);
  put_i64(r + 4, bytes);
  put_i32(r + 12, files);
  return r;
}

/* Stage `data` in a private unlinked temporary file for the child's stdin.
 * Returns INVALID_HANDLE_VALUE on failure; the file is delete-on-close so no
 * hidden state survives even if the child is killed. */
static HANDLE mw_create_stdin_file_w(const uint8_t *data, int32_t len) {
  DWORD cap = 512;
  WCHAR *dir = (WCHAR *)malloc((size_t)cap * sizeof(WCHAR));
  if (dir == NULL) {
    return INVALID_HANDLE_VALUE;
  }
  DWORD got = GetTempPathW(cap, dir);
  if (got == 0) {
    free(dir);
    return INVALID_HANDLE_VALUE;
  }
  if (got >= cap) {
    DWORD new_cap = got + 1;
    WCHAR *grown = (WCHAR *)realloc(dir, (size_t)new_cap * sizeof(WCHAR));
    if (grown == NULL) {
      free(dir);
      return INVALID_HANDLE_VALUE;
    }
    dir = grown;
    got = GetTempPathW(new_cap, dir);
    if (got == 0 || got >= new_cap) {
      free(dir);
      return INVALID_HANDLE_VALUE;
    }
  }
  WCHAR *path = (WCHAR *)malloc(((size_t)got + 32) * sizeof(WCHAR));
  if (path == NULL) {
    free(dir);
    return INVALID_HANDLE_VALUE;
  }
  if (GetTempFileNameW(dir, L"mwg", 0, path) == 0) {
    free(path);
    free(dir);
    return INVALID_HANDLE_VALUE;
  }
  free(dir);
  HANDLE h = CreateFileW(
      path, GENERIC_READ | GENERIC_WRITE,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL,
      CREATE_ALWAYS, FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE,
      NULL);
  free(path);
  if (h == INVALID_HANDLE_VALUE) {
    return INVALID_HANDLE_VALUE;
  }
  int32_t written = 0;
  while (written < len) {
    DWORD chunk = 0;
    if (!WriteFile(h, data + written, (DWORD)(len - written), &chunk, NULL) ||
        chunk == 0) {
      CloseHandle(h);
      return INVALID_HANDLE_VALUE;
    }
    written += (int32_t)chunk;
  }
  if (SetFilePointer(h, 0, NULL, FILE_BEGIN) == INVALID_SET_FILE_POINTER) {
    DWORD err = GetLastError();
    if (err != NO_ERROR) {
      CloseHandle(h);
      return INVALID_HANDLE_VALUE;
    }
  }
  return h;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_git_capture(moonbit_bytes_t cwd, int32_t cwd_len,
                                     moonbit_bytes_t argv, int32_t argv_len,
                                     moonbit_bytes_t prefixes,
                                     int32_t prefixes_len,
                                     moonbit_bytes_t overrides,
                                     int32_t overrides_len,
                                     moonbit_bytes_t stdin_data,
                                     int32_t stdin_len, int32_t timeout_ms) {
  mw_buf out;
  mw_buf err;
  mw_buf_init(&out);
  mw_buf_init(&err);
  int32_t exit_code = 0;
  int32_t spawn_err = 0;
  int32_t timed_out = 0;
  WCHAR *cwd_w = NULL;
  WCHAR *cmd = NULL;
  WCHAR *argv_w = NULL;
  WCHAR *prefixes_w = NULL;
  WCHAR *overrides_w = NULL;
  WCHAR *env_w = NULL;
  HANDLE out_r = NULL;
  HANDLE out_w = NULL;
  HANDLE err_r = NULL;
  HANDLE err_w = NULL;
  HANDLE nul = INVALID_HANDLE_VALUE;
  HANDLE stdin_file = INVALID_HANDLE_VALUE;
  HANDLE job = NULL;
  PROCESS_INFORMATION pi = {0};
  STARTUPINFOW si = {0};
  HANDLE threads[2] = {0};
  mw_reader readers[2];
  int started = 0;
  int in_job = 0;

  argv_w = mw_utf8_to_utf16(argv, argv_len);
  if (argv_w == NULL) {
    spawn_err = 1;
    goto done;
  }
  prefixes_w = mw_list_to_utf16(prefixes, prefixes_len);
  overrides_w = mw_list_to_utf16(overrides, overrides_len);
  if (prefixes_w == NULL || overrides_w == NULL) {
    spawn_err = 1;
    goto done;
  }
  env_w = mw_build_child_env(prefixes_w, overrides_w);
  if (env_w == NULL) {
    spawn_err = 1;
    goto done;
  }
  if (cwd_len > 0) {
    cwd_w = mw_utf8_to_utf16(cwd, cwd_len);
    if (cwd_w == NULL) {
      spawn_err = 1;
      goto done;
    }
  }
  /* Packed argv is NUL-separated; build one quoted command line. */
  {
    int32_t len = 0;
    int32_t cap = 0;
    const WCHAR *arg = argv_w;
    while (*arg) {
      if (len > 0) {
        if (mw_reserve(&cmd, &cap, len + 2) != 0) {
          spawn_err = 1;
          goto done;
        }
        cmd[len] = L' ';
        len++;
      }
      if (mw_append_arg(&cmd, &len, &cap, arg) != 0) {
        spawn_err = 1;
        goto done;
      }
      arg += wcslen(arg) + 1;
    }
    if (mw_reserve(&cmd, &cap, len + 1) != 0) {
      spawn_err = 1;
      goto done;
    }
    cmd[len] = L'\0';
  }
  if (!CreatePipe(&out_r, &out_w, NULL, 0) ||
      !CreatePipe(&err_r, &err_w, NULL, 0)) {
    spawn_err = (int32_t)GetLastError();
    goto done;
  }
  SetHandleInformation(out_r, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(err_r, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(out_w, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
  SetHandleInformation(err_w, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
  if (stdin_len > 0) {
    stdin_file = mw_create_stdin_file_w(stdin_data, stdin_len);
    if (stdin_file == INVALID_HANDLE_VALUE) {
      spawn_err = (int32_t)GetLastError();
      if (spawn_err == 0) {
        spawn_err = 1;
      }
      goto done;
    }
    SetHandleInformation(stdin_file, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
  } else {
    nul = CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                      NULL, OPEN_EXISTING, 0, NULL);
    if (nul == INVALID_HANDLE_VALUE) {
      spawn_err = (int32_t)GetLastError();
      goto done;
    }
    SetHandleInformation(nul, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
  }
  /* A job object with kill-on-close makes the wall-clock cap terminate the
   * whole process tree, including children the program spawns itself. */
  job = CreateJobObjectW(NULL, NULL);
  if (job != NULL) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION info;
    memset(&info, 0, sizeof(info));
    info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &info,
                                 sizeof(info))) {
      CloseHandle(job);
      job = NULL;
    }
  }
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES;
  si.hStdInput = stdin_file != INVALID_HANDLE_VALUE ? stdin_file : nul;
  si.hStdOutput = out_w;
  si.hStdError = err_w;
  if (!CreateProcessW(NULL, cmd, NULL, NULL, TRUE,
                      CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT |
                          CREATE_SUSPENDED,
                      env_w, cwd_w, &si, &pi)) {
    spawn_err = (int32_t)GetLastError();
    goto done;
  }
  started = 1;
  if (job != NULL && AssignProcessToJobObject(job, pi.hProcess)) {
    in_job = 1;
  }
  if (ResumeThread(pi.hThread) == (DWORD)-1) {
    spawn_err = (int32_t)GetLastError();
    goto done;
  }
  CloseHandle(out_w);
  out_w = NULL;
  CloseHandle(err_w);
  err_w = NULL;
  if (stdin_file != INVALID_HANDLE_VALUE) {
    /* The child owns its inherited copy; the delete-on-close flag removes the
     * staged file when the last handle closes. */
    CloseHandle(stdin_file);
    stdin_file = INVALID_HANDLE_VALUE;
  }
  readers[0].handle = out_r;
  readers[0].buf = &out;
  readers[1].handle = err_r;
  readers[1].buf = &err;
  for (int i = 0; i < 2; i++) {
    threads[i] = CreateThread(NULL, 0, mw_read_thread, &readers[i], 0, NULL);
    if (threads[i] == NULL) {
      mw_drain(readers[i].handle, readers[i].buf);
    }
  }
  {
    DWORD wait_ms = timeout_ms > 0 ? (DWORD)timeout_ms : INFINITE;
    DWORD waited = WaitForSingleObject(pi.hProcess, wait_ms);
    if (waited == WAIT_TIMEOUT) {
      timed_out = 1;
      if (in_job) {
        (void)TerminateJobObject(job, 1);
      } else {
        (void)TerminateProcess(pi.hProcess, 1);
      }
      (void)WaitForSingleObject(pi.hProcess, INFINITE);
    }
  }
  {
    DWORD code = 0;
    if (GetExitCodeProcess(pi.hProcess, &code)) {
      exit_code = (int32_t)code;
    }
  }
  for (int i = 0; i < 2; i++) {
    if (threads[i] != NULL) {
      WaitForSingleObject(threads[i], INFINITE);
      CloseHandle(threads[i]);
      threads[i] = NULL;
    }
  }

done:
  if (started) {
    CloseHandle(pi.hProcess);
    CloseHandle(pi.hThread);
  }
  if (job != NULL) {
    /* Closing a kill-on-close job reaps any surviving descendant. */
    CloseHandle(job);
  }
  if (out_w != NULL) {
    CloseHandle(out_w);
  }
  if (err_w != NULL) {
    CloseHandle(err_w);
  }
  if (out_r != NULL) {
    CloseHandle(out_r);
  }
  if (err_r != NULL) {
    CloseHandle(err_r);
  }
  if (nul != INVALID_HANDLE_VALUE) {
    CloseHandle(nul);
  }
  if (stdin_file != INVALID_HANDLE_VALUE) {
    CloseHandle(stdin_file);
  }
  free(cwd_w);
  free(cmd);
  free(argv_w);
  free(prefixes_w);
  free(overrides_w);
  free(env_w);
  {
    moonbit_bytes_t r = mw_frame(exit_code, spawn_err, timed_out, &out, &err);
    mw_buf_free(&out);
    mw_buf_free(&err);
    return r;
  }
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_fs_unique_dir(moonbit_bytes_t parent,
                                       int32_t parent_len,
                                       moonbit_bytes_t prefix,
                                       int32_t prefix_len) {
  moonbit_bytes_t r = moonbit_make_bytes_raw(8);
  put_i32(r + 0, MW_FS_ERROR);
  put_i32(r + 4, 0);
  if (parent_len <= 0 || prefix_len <= 0 || parent_len + prefix_len > 4000) {
    return r;
  }
  char pbuf[4096];
  char kbuf[256];
  if (parent_len >= (int32_t)sizeof(pbuf) ||
      prefix_len >= (int32_t)sizeof(kbuf)) {
    return r;
  }
  memcpy(pbuf, parent, (size_t)parent_len);
  pbuf[parent_len] = '\0';
  memcpy(kbuf, prefix, (size_t)prefix_len);
  kbuf[prefix_len] = '\0';
  static LONG counter = 0;
  static const char hex[] = "0123456789abcdef";
  char pathbuf[4096];
  int32_t path_len = 0;
  for (int attempt = 0; attempt < 256; attempt++) {
    LONG seq = InterlockedIncrement(&counter);
    uint64_t rnd = GetTickCount64() ^
                   ((uint64_t)(uint32_t)GetCurrentProcessId() << 21) ^
                   ((uint64_t)(uint32_t)seq * 2654435761ULL);
    int n;
    if (attempt == 0) {
      n = snprintf(pathbuf, sizeof(pathbuf), "%s/%s-1", pbuf, kbuf);
    } else {
      n = snprintf(pathbuf, sizeof(pathbuf), "%s/%s-%u-%ld-%08x", pbuf,
                   kbuf, (unsigned)GetCurrentProcessId(), (long)seq,
                   (unsigned)(rnd & 0xffffffffu));
    }
    if (n <= 0 || n >= (int32_t)sizeof(pathbuf)) {
      return r;
    }
    WCHAR *w = mw_utf8_to_utf16((const uint8_t *)pathbuf, n);
    if (w == NULL) {
      return r;
    }
    BOOL ok = CreateDirectoryW(w, NULL);
    DWORD err = ok ? 0 : GetLastError();
    free(w);
    if (ok) {
      path_len = n;
      break;
    }
    if (err != ERROR_ALREADY_EXISTS) {
      return r;
    }
  }
  if (path_len <= 0) {
    return r;
  }
  moonbit_bytes_t out = moonbit_make_bytes_raw(8 + path_len);
  put_i32(out + 0, MW_FS_OK);
  put_i32(out + 4, path_len);
  memcpy(out + 8, pathbuf, (size_t)path_len);
  return out;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_fs_lock_acquire(moonbit_bytes_t path,
                                         int32_t path_len) {
  moonbit_bytes_t r = moonbit_make_bytes_raw(16);
  put_i32(r + 0, MW_FS_ERROR);
  put_i32(r + 4, 0);
  put_i64(r + 8, 0);
  WCHAR *w = mw_utf8_to_utf16(path, path_len);
  if (w == NULL) {
    return r;
  }
  HANDLE h = CreateFileW(
      w, GENERIC_READ | GENERIC_WRITE,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL,
      OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
  free(w);
  if (h == INVALID_HANDLE_VALUE) {
    return r;
  }
  OVERLAPPED ov;
  memset(&ov, 0, sizeof(ov));
  int locked = 0;
  for (int tries = 0; tries < 30000; tries++) {
    if (LockFileEx(h, LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY, 0, 1,
                   0, &ov)) {
      locked = 1;
      break;
    }
    DWORD err = GetLastError();
    if (err == ERROR_LOCK_VIOLATION) {
      Sleep(20);
      continue;
    }
    break;
  }
  if (!locked) {
    CloseHandle(h);
    return r;
  }
  put_i32(r + 0, MW_FS_OK);
  put_i64(r + 8, (int64_t)(intptr_t)h);
  return r;
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_fs_lock_release(moonbit_bytes_t token, int32_t token_len) {
  if (token_len < 16) {
    return MW_FS_ERROR;
  }
  int64_t raw = 0;
  memcpy(&raw, token + 8, sizeof(raw));
  HANDLE h = (HANDLE)(intptr_t)raw;
  if (h == NULL || h == INVALID_HANDLE_VALUE) {
    return MW_FS_ERROR;
  }
  OVERLAPPED ov;
  memset(&ov, 0, sizeof(ov));
  (void)UnlockFileEx(h, 0, 1, 0, &ov);
  CloseHandle(h);
  return MW_FS_OK;
}

#else

/* ------------------------------------------------------------------------- */
/* POSIX: filesystem helpers                                                 */
/* ------------------------------------------------------------------------- */

static int mw_ensure_dir_s(const char *path) {
  size_t len = strlen(path);
  char *tmp = (char *)malloc(len + 1);
  if (!tmp) {
    return MW_FS_ERROR;
  }
  memcpy(tmp, path, len + 1);
  for (size_t i = 1; i < len; i++) {
    if (tmp[i] == '/') {
      char saved = tmp[i];
      tmp[i] = '\0';
      if (mkdir(tmp, 0700) != 0 && errno != EEXIST) {
        /* keep going: the final stat decides success */
      }
      tmp[i] = saved;
    }
  }
  if (mkdir(tmp, 0700) != 0 && errno != EEXIST) {
    /* fall through to the stat check */
  }
  free(tmp);
  struct stat st;
  if (stat(path, &st) != 0) {
    return MW_FS_ERROR;
  }
  return S_ISDIR(st.st_mode) ? MW_FS_OK : MW_FS_ERROR;
}

static int mw_remove_tree_s(const char *path) {
  struct stat st;
  if (lstat(path, &st) != 0) {
    return (errno == ENOENT) ? MW_FS_OK : MW_FS_ERROR;
  }
  if (S_ISDIR(st.st_mode)) {
    DIR *dir = opendir(path);
    if (dir == NULL) {
      return MW_FS_ERROR;
    }
    struct dirent *entry;
    int result = MW_FS_OK;
    while ((entry = readdir(dir)) != NULL) {
      if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) {
        continue;
      }
      size_t plen = strlen(path);
      size_t nlen = strlen(entry->d_name);
      char *child = (char *)malloc(plen + nlen + 2);
      if (!child) {
        result = MW_FS_ERROR;
        break;
      }
      memcpy(child, path, plen);
      child[plen] = '/';
      memcpy(child + plen + 1, entry->d_name, nlen + 1);
      if (mw_remove_tree_s(child) != MW_FS_OK) {
        result = MW_FS_ERROR;
      }
      free(child);
    }
    closedir(dir);
    if (rmdir(path) != 0) {
      result = MW_FS_ERROR;
    }
    return result;
  }
  return unlink(path) == 0 ? MW_FS_OK : MW_FS_ERROR;
}

static int mw_write_file_s(const char *path, const uint8_t *data, int32_t n) {
  int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) {
    return MW_FS_ERROR;
  }
  int32_t written = 0;
  while (written < n) {
    ssize_t chunk = write(fd, data + written, (size_t)(n - written));
    if (chunk <= 0) {
      if (errno == EINTR) {
        continue;
      }
      close(fd);
      return MW_FS_ERROR;
    }
    written += (int32_t)chunk;
  }
  if (close(fd) != 0) {
    return MW_FS_ERROR;
  }
  return MW_FS_OK;
}

static void mw_measure_s(const char *path, int64_t *bytes, int32_t *files) {
  struct stat st;
  if (lstat(path, &st) != 0) {
    return;
  }
  if (S_ISLNK(st.st_mode)) {
    return; /* never follow links */
  }
  if (!S_ISDIR(st.st_mode)) {
    return;
  }
  DIR *dir = opendir(path);
  if (dir == NULL) {
    return;
  }
  struct dirent *entry;
  while ((entry = readdir(dir)) != NULL) {
    if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) {
      continue;
    }
    size_t plen = strlen(path);
    size_t nlen = strlen(entry->d_name);
    char *child = (char *)malloc(plen + nlen + 2);
    if (!child) {
      break;
    }
    memcpy(child, path, plen);
    child[plen] = '/';
    memcpy(child + plen + 1, entry->d_name, nlen + 1);
    struct stat cst;
    if (lstat(child, &cst) == 0) {
      if (S_ISLNK(cst.st_mode)) {
        /* skip */
      } else if (S_ISDIR(cst.st_mode)) {
        mw_measure_s(child, bytes, files);
      } else if (S_ISREG(cst.st_mode)) {
        *bytes += (int64_t)cst.st_size;
        *files += 1;
      }
    }
    free(child);
  }
  closedir(dir);
}

/* ------------------------------------------------------------------------- */
/* POSIX: local directory snapshot scan/read (ADR-015)                       */
/* ------------------------------------------------------------------------- */

#ifdef O_NOFOLLOW
#define MW_OPEN_NOFOLLOW O_NOFOLLOW
#else
#define MW_OPEN_NOFOLLOW 0
#endif

static int mw_hash_file_s(const char *path, char digest[16],
                          int64_t *size_out) {
  int fd = open(path, O_RDONLY | MW_OPEN_NOFOLLOW);
  if (fd < 0) {
    return -1;
  }
  struct stat st;
  if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
    close(fd);
    return -1;
  }
  if (st.st_size < 0 || (int64_t)st.st_size > MW_SCAN_MAX_FILE_BYTES) {
    close(fd);
    return -2;
  }
  uint64_t hash = mw_fnv1a_init();
  uint8_t buf[65536];
  for (;;) {
    ssize_t got = read(fd, buf, sizeof(buf));
    if (got < 0) {
      if (errno == EINTR) {
        continue;
      }
      close(fd);
      return -1;
    }
    if (got == 0) {
      break;
    }
    hash = mw_fnv1a_update(hash, buf, (int32_t)got);
  }
  close(fd);
  *size_out = (int64_t)st.st_size;
  mw_fnv1a_hex(hash, digest);
  return 0;
}

static void mw_scan_dir_s(mw_scan_ctx *ctx, const char *dir,
                          const uint8_t *rel, int32_t rel_len, int32_t depth) {
  if (ctx->status != 0) {
    return;
  }
  if (depth > MW_SCAN_MAX_DEPTH) {
    ctx->status = MW_LOCAL_TOO_LARGE;
    return;
  }
  DIR *d = opendir(dir);
  if (d == NULL) {
    ctx->status = MW_LOCAL_ERROR;
    return;
  }
  struct dirent *ent;
  while ((ent = readdir(d)) != NULL) {
    if (ctx->status != 0) {
      break;
    }
    const char *name = ent->d_name;
    if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) {
      continue;
    }
    if (strcmp(name, ".git") == 0) {
      continue;
    }
    int32_t name_len = (int32_t)strlen(name);
    if (!mw_utf8_valid((const uint8_t *)name, name_len)) {
      ctx->skipped += 1;
      continue;
    }
    size_t plen = strlen(dir);
    char *child = (char *)malloc(plen + 1 + (size_t)name_len + 1);
    if (!child) {
      ctx->status = MW_LOCAL_ERROR;
      break;
    }
    memcpy(child, dir, plen);
    child[plen] = '/';
    memcpy(child + plen + 1, name, (size_t)name_len + 1);
    struct stat st;
    if (lstat(child, &st) != 0) {
      free(child);
      ctx->status = MW_LOCAL_ERROR;
      break;
    }
    if (S_ISLNK(st.st_mode)) {
      free(child);
      continue;
    }
    int32_t sep = rel_len > 0 ? 1 : 0;
    int32_t full_len = rel_len + sep + name_len;
    if (full_len <= 0 || full_len > MW_SCAN_MAX_PATH_LEN) {
      ctx->skipped += 1;
      free(child);
      continue;
    }
    uint8_t *child_rel = (uint8_t *)malloc((size_t)full_len);
    if (!child_rel) {
      free(child);
      ctx->status = MW_LOCAL_ERROR;
      break;
    }
    if (rel_len > 0) {
      memcpy(child_rel, rel, (size_t)rel_len);
      child_rel[rel_len] = '/';
    }
    memcpy(child_rel + rel_len + sep, name, (size_t)name_len);
    if (S_ISDIR(st.st_mode)) {
      mw_scan_dir_s(ctx, child, child_rel, full_len, depth + 1);
    } else if (S_ISREG(st.st_mode)) {
      if (!mw_rel_path_valid(child_rel, full_len)) {
        ctx->skipped += 1;
      } else {
        char digest[16];
        int64_t size = 0;
        int hr = mw_hash_file_s(child, digest, &size);
        if (hr == -2) {
          ctx->status = MW_LOCAL_TOO_LARGE;
        } else if (hr != 0) {
          ctx->status = MW_LOCAL_ERROR;
        } else {
          mw_scan_ctx_add(ctx, child_rel, full_len, size, digest);
        }
      }
    }
    free(child_rel);
    free(child);
  }
  closedir(d);
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_local_stat(moonbit_bytes_t root, int32_t root_len) {
  char *r = (char *)malloc((size_t)root_len + 1);
  if (!r) {
    return MW_LOCAL_ERROR;
  }
  memcpy(r, root, (size_t)root_len);
  r[root_len] = '\0';
  struct stat st;
  int32_t status;
  if (stat(r, &st) != 0) {
    if (errno == ENOENT) {
      status = MW_LOCAL_MISSING;
    } else if (errno == ENOTDIR) {
      status = MW_LOCAL_NOT_DIR;
    } else {
      status = MW_LOCAL_ERROR;
    }
  } else if (!S_ISDIR(st.st_mode)) {
    status = MW_LOCAL_NOT_DIR;
  } else {
    status = MW_LOCAL_OK;
  }
  free(r);
  return status;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_local_scan(moonbit_bytes_t root, int32_t root_len) {
  char *r = (char *)malloc((size_t)root_len + 1);
  if (!r) {
    return mw_local_scan_status_frame(MW_LOCAL_ERROR);
  }
  memcpy(r, root, (size_t)root_len);
  r[root_len] = '\0';
  struct stat st;
  if (stat(r, &st) != 0) {
    int32_t status = (errno == ENOENT) ? MW_LOCAL_MISSING : MW_LOCAL_ERROR;
    free(r);
    return mw_local_scan_status_frame(status);
  }
  if (!S_ISDIR(st.st_mode)) {
    free(r);
    return mw_local_scan_status_frame(MW_LOCAL_NOT_DIR);
  }
  mw_scan_ctx ctx;
  mw_scan_ctx_init(&ctx);
  mw_scan_dir_s(&ctx, r, NULL, 0, 0);
  free(r);
  moonbit_bytes_t frame = mw_scan_frame(&ctx);
  mw_scan_ctx_free(&ctx);
  return frame;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_local_read(moonbit_bytes_t root, int32_t root_len,
                                    moonbit_bytes_t rel, int32_t rel_len,
                                    int32_t byte_limit) {
  if (byte_limit < 0 || byte_limit > MW_LOCAL_READ_MAX) {
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  if (!mw_rel_path_valid(rel, rel_len)) {
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  size_t total = (size_t)root_len + 1 + (size_t)rel_len + 1;
  char *full = (char *)malloc(total);
  if (!full) {
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  memcpy(full, root, (size_t)root_len);
  full[root_len] = '/';
  memcpy(full + root_len + 1, rel, (size_t)rel_len);
  full[total - 1] = '\0';
  struct stat st;
  if (lstat(full, &st) != 0) {
    int32_t status = (errno == ENOENT) ? MW_LOCAL_MISSING : MW_LOCAL_ERROR;
    free(full);
    return mw_local_read_frame(status, 0, NULL, 0);
  }
  if (!S_ISREG(st.st_mode) || S_ISLNK(st.st_mode)) {
    free(full);
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  if (st.st_size < 0 || (int64_t)st.st_size > MW_SCAN_MAX_FILE_BYTES) {
    free(full);
    return mw_local_read_frame(MW_LOCAL_TOO_LARGE, 0, NULL, 0);
  }
  int fd = open(full, O_RDONLY | MW_OPEN_NOFOLLOW);
  free(full);
  if (fd < 0) {
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  int32_t truncated = (int64_t)st.st_size > (int64_t)byte_limit ? 1 : 0;
  int64_t take64 =
      (int64_t)st.st_size < (int64_t)byte_limit ? (int64_t)st.st_size
                                                : (int64_t)byte_limit;
  int32_t take = (int32_t)take64;
  uint8_t *buf = take > 0 ? (uint8_t *)malloc((size_t)take) : NULL;
  if (take > 0 && !buf) {
    close(fd);
    return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
  }
  int32_t got_total = 0;
  while (got_total < take) {
    ssize_t got = read(fd, buf + got_total, (size_t)(take - got_total));
    if (got < 0) {
      if (errno == EINTR) {
        continue;
      }
      free(buf);
      close(fd);
      return mw_local_read_frame(MW_LOCAL_ERROR, 0, NULL, 0);
    }
    if (got == 0) {
      break;
    }
    got_total += (int32_t)got;
  }
  close(fd);
  moonbit_bytes_t frame =
      mw_local_read_frame(MW_LOCAL_OK, truncated, buf, got_total);
  free(buf);
  return frame;
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_fs_call(int32_t op, moonbit_bytes_t path, int32_t path_len,
                         moonbit_bytes_t arg, int32_t arg_len) {
  char *p = (char *)malloc((size_t)path_len + 1);
  if (p == NULL) {
    return MW_FS_ERROR;
  }
  memcpy(p, path, (size_t)path_len);
  p[path_len] = '\0';
  int32_t result = MW_FS_ERROR;
  switch (op) {
  case MW_FS_ENSURE_DIR:
    result = mw_ensure_dir_s(p);
    break;
  case MW_FS_REMOVE_TREE:
    result = mw_remove_tree_s(p);
    break;
  case MW_FS_RENAME: {
    char *to = (char *)malloc((size_t)arg_len + 1);
    if (to != NULL) {
      memcpy(to, arg, (size_t)arg_len);
      to[arg_len] = '\0';
      result = rename(p, to) == 0 ? MW_FS_OK : MW_FS_ERROR;
      free(to);
    }
    break;
  }
  case MW_FS_WRITE_FILE:
    result = mw_write_file_s(p, arg, arg_len);
    break;
  case MW_FS_EXISTS:
    result = access(p, F_OK) == 0 ? 1 : 0;
    break;
  case MW_FS_CHMOD_PRIVATE:
    result = chmod(p, 0700) == 0 ? MW_FS_OK : MW_FS_ERROR;
    break;
  default:
    result = MW_FS_ERROR;
    break;
  }
  free(p);
  return result;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_fs_measure(moonbit_bytes_t path, int32_t path_len) {
  char *p = (char *)malloc((size_t)path_len + 1);
  moonbit_bytes_t r = moonbit_make_bytes_raw(16);
  int32_t status = MW_FS_ERROR;
  int64_t bytes = 0;
  int32_t files = 0;
  if (p != NULL) {
    memcpy(p, path, (size_t)path_len);
    p[path_len] = '\0';
    struct stat st;
    if (lstat(p, &st) != 0) {
      status = (errno == ENOENT) ? MW_FS_MISSING : MW_FS_ERROR;
    } else {
      mw_measure_s(p, &bytes, &files);
      status = MW_FS_OK;
    }
    free(p);
  }
  put_i32(r + 0, status);
  put_i64(r + 4, bytes);
  put_i32(r + 12, files);
  return r;
}

/* ------------------------------------------------------------------------- */
/* POSIX: process capture with process-group tree kill                       */
/* ------------------------------------------------------------------------- */

static double mw_now_seconds(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0.0;
  }
  return (double)ts.tv_sec + (double)ts.tv_nsec / 1000000000.0;
}

/* Look up NAME in a sanitized KEY=VALUE environment array. */
static char *mw_env_lookup(char **envp, const char *name) {
  size_t n = strlen(name);
  for (int i = 0; envp[i] != NULL; i++) {
    if (strncmp(envp[i], name, n) == 0 && envp[i][n] == '=') {
      return envp[i] + n + 1;
    }
  }
  return NULL;
}

/* exec with the explicit environment, searching PATH from that environment. */
static void mw_exec_with_env(char **args, char **envp) {
  if (strchr(args[0], '/') != NULL) {
    execve(args[0], args, envp);
    return;
  }
  const char *path = mw_env_lookup(envp, "PATH");
  if (path == NULL) {
    path = "/usr/local/bin:/usr/bin:/bin";
  }
  const char *p = path;
  for (;;) {
    const char *end = strchr(p, ':');
    size_t dlen = end ? (size_t)(end - p) : strlen(p);
    if (dlen == 0) {
      execve(args[0], args, envp);
    } else {
      char buf[4096];
      size_t need = dlen + 1 + strlen(args[0]) + 1;
      if (need <= sizeof(buf)) {
        memcpy(buf, p, dlen);
        buf[dlen] = '/';
        memcpy(buf + dlen + 1, args[0], strlen(args[0]) + 1);
        execve(buf, args, envp);
      }
    }
    if (end == NULL) {
      break;
    }
    p = end + 1;
  }
}

extern char **environ;

/* Case-insensitive (ASCII) check that an entry's name starts with `prefix`. */
static int mw_name_has_prefix(const char *entry, const char *prefix) {
  for (;;) {
    char p = *prefix;
    if (p == '\0') {
      return 1;
    }
    char e = *entry;
    if (e == '\0' || e == '=') {
      return 0;
    }
    char ue = (e >= 'a' && e <= 'z') ? (char)(e - 32) : e;
    char up = (p >= 'a' && p <= 'z') ? (char)(p - 32) : p;
    if (ue != up) {
      return 0;
    }
    entry++;
    prefix++;
  }
}

static int mw_entry_matches_any_prefix(const char *entry,
                                       const char *prefixes) {
  for (const char *p = prefixes; *p; p += strlen(p) + 1) {
    if (mw_name_has_prefix(entry, p)) {
      return 1;
    }
  }
  return 0;
}

/* True when `entry` and `override` ("NAME=VALUE") share the same name. */
static int mw_same_env_name(const char *entry, const char *override) {
  for (;;) {
    char o = *override;
    if (o == '\0' || o == '=') {
      return o == '=' && *entry == '=';
    }
    char e = *entry;
    if (e == '\0' || e == '=') {
      return 0;
    }
    char ue = (e >= 'a' && e <= 'z') ? (char)(e - 32) : e;
    char uo = (o >= 'a' && o <= 'z') ? (char)(o - 32) : o;
    if (ue != uo) {
      return 0;
    }
    entry++;
    override++;
  }
}

/*
 * Build a child environment from the parent's `environ`: drop entries whose
 * name matches a prefix, drop entries overridden by name, then append the
 * overrides. Entries point into `environ` / `overrides`; the caller keeps both
 * alive until after exec.
 */
static char **mw_build_child_env(const char *prefixes, const char *overrides,
                                 int32_t *out_count) {
  int32_t nenv = 0;
  while (environ != NULL && environ[nenv] != NULL) {
    nenv++;
  }
  int32_t nov = 0;
  for (const char *p = overrides; *p; p += strlen(p) + 1) {
    nov++;
  }
  char **out =
      (char **)calloc((size_t)nenv + (size_t)nov + 1, sizeof(char *));
  if (out == NULL) {
    return NULL;
  }
  int32_t k = 0;
  for (int32_t i = 0; i < nenv; i++) {
    const char *entry = environ[i];
    if (mw_entry_matches_any_prefix(entry, prefixes)) {
      continue;
    }
    int overridden = 0;
    for (const char *q = overrides; *q; q += strlen(q) + 1) {
      if (mw_same_env_name(entry, q)) {
        overridden = 1;
        break;
      }
    }
    if (!overridden) {
      out[k++] = (char *)entry;
    }
  }
  for (const char *q = overrides; *q; q += strlen(q) + 1) {
    out[k++] = (char *)q;
  }
  out[k] = NULL;
  *out_count = k;
  return out;
}

/* Close and forget one pipe fd. */
static void mw_close_fd(int *fdp) {
  if (*fdp >= 0) {
    close(*fdp);
    *fdp = -1;
  }
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_git_capture(moonbit_bytes_t cwd, int32_t cwd_len,
                                     moonbit_bytes_t argv, int32_t argv_len,
                                     moonbit_bytes_t prefixes,
                                     int32_t prefixes_len,
                                     moonbit_bytes_t overrides,
                                     int32_t overrides_len,
                                     moonbit_bytes_t stdin_data,
                                     int32_t stdin_len, int32_t timeout_ms) {
  mw_buf out;
  mw_buf err;
  mw_buf_init(&out);
  mw_buf_init(&err);
  int32_t exit_code = 0;
  int32_t spawn_err = 0;
  int32_t timed_out = 0;
  int pipe_out[2] = {-1, -1};
  int pipe_err[2] = {-1, -1};
  FILE *stdin_tmp = NULL;
  int stdin_fd = -1;
  char *cwd_s = NULL;
  char *argv_copy = NULL;
  char **args = NULL;
  int32_t argc = 0;
  char *prefixes_copy = NULL;
  char *overrides_copy = NULL;
  char **envp = NULL;
  int32_t envc = 0;
  pid_t pid = -1;
  pid_t child_pid = -1;
  int reaped = 0;
  int killed = 0;
  int status = 0;
  double started_at = mw_now_seconds();
  double killed_at = 0.0;

  argv_copy = (char *)malloc((size_t)argv_len + 1);
  if (argv_copy == NULL) {
    spawn_err = 1;
    goto done;
  }
  memcpy(argv_copy, argv, (size_t)argv_len);
  argv_copy[argv_len] = '\0';
  {
    int32_t i = 0;
    while (i < argv_len) {
      argc++;
      i += (int32_t)strlen(argv_copy + i) + 1;
    }
  }
  if (argc == 0 || argv_copy[0] == '\0') {
    spawn_err = 1;
    goto done;
  }
  args = (char **)calloc((size_t)argc + 1, sizeof(char *));
  if (args == NULL) {
    spawn_err = 1;
    goto done;
  }
  {
    int32_t i = 0;
    int32_t k = 0;
    while (i < argv_len) {
      args[k] = argv_copy + i;
      k++;
      i += (int32_t)strlen(argv_copy + i) + 1;
    }
    args[k] = NULL;
  }
  /* The environment is the parent's, filtered by the policy lists. */
  prefixes_copy = (char *)malloc((size_t)prefixes_len + 1);
  if (prefixes_copy == NULL) {
    spawn_err = 1;
    goto done;
  }
  memcpy(prefixes_copy, prefixes, (size_t)prefixes_len);
  prefixes_copy[prefixes_len] = '\0';
  overrides_copy = (char *)malloc((size_t)overrides_len + 1);
  if (overrides_copy == NULL) {
    spawn_err = 1;
    goto done;
  }
  memcpy(overrides_copy, overrides, (size_t)overrides_len);
  overrides_copy[overrides_len] = '\0';
  envp = mw_build_child_env(prefixes_copy, overrides_copy, &envc);
  if (envp == NULL) {
    spawn_err = 1;
    goto done;
  }
  if (cwd_len > 0) {
    cwd_s = (char *)malloc((size_t)cwd_len + 1);
    if (cwd_s == NULL) {
      spawn_err = 1;
      goto done;
    }
    memcpy(cwd_s, cwd, (size_t)cwd_len);
    cwd_s[cwd_len] = '\0';
  }
  if (stdin_len > 0) {
    stdin_tmp = tmpfile();
    if (stdin_tmp == NULL) {
      spawn_err = errno ? errno : 1;
      goto done;
    }
    stdin_fd = fileno(stdin_tmp);
    if (stdin_fd < 0) {
      spawn_err = errno ? errno : 1;
      goto done;
    }
    int32_t written = 0;
    while (written < stdin_len) {
      ssize_t chunk =
          write(stdin_fd, stdin_data + written, (size_t)(stdin_len - written));
      if (chunk < 0) {
        if (errno == EINTR) {
          continue;
        }
        spawn_err = errno ? errno : 1;
        goto done;
      }
      if (chunk == 0) {
        break;
      }
      written += (int32_t)chunk;
    }
    if (lseek(stdin_fd, 0, SEEK_SET) != 0) {
      spawn_err = errno ? errno : 1;
      goto done;
    }
  }
  if (pipe(pipe_out) != 0 || pipe(pipe_err) != 0) {
    spawn_err = errno ? errno : 1;
    goto done;
  }
  pid = fork();
  if (pid < 0) {
    spawn_err = errno ? errno : 1;
    goto done;
  }
  if (pid == 0) {
    /* New process group: a wall-clock timeout kills the whole tree. */
    (void)setpgid(0, 0);
    if (stdin_fd >= 0) {
      if (stdin_fd != STDIN_FILENO) {
        if (dup2(stdin_fd, STDIN_FILENO) < 0) {
          _exit(127);
        }
        close(stdin_fd);
      } else {
        int fd_flags = fcntl(STDIN_FILENO, F_GETFD);
        if (fd_flags >= 0) {
          (void)fcntl(STDIN_FILENO, F_SETFD, fd_flags & ~FD_CLOEXEC);
        }
      }
    } else {
      int devnull = open("/dev/null", O_RDONLY);
      if (devnull >= 0) {
        (void)dup2(devnull, STDIN_FILENO);
        close(devnull);
      }
    }
    (void)dup2(pipe_out[1], STDOUT_FILENO);
    (void)dup2(pipe_err[1], STDERR_FILENO);
    close(pipe_out[0]);
    close(pipe_out[1]);
    close(pipe_err[0]);
    close(pipe_err[1]);
    if (cwd_s != NULL) {
      (void)chdir(cwd_s);
    }
    mw_exec_with_env(args, envp);
    _exit(127);
  }
  child_pid = pid;
  (void)setpgid(child_pid, child_pid);
  close(pipe_out[1]);
  pipe_out[1] = -1;
  close(pipe_err[1]);
  pipe_err[1] = -1;
  {
    struct pollfd fds[2];
    fds[0].fd = pipe_out[0];
    fds[0].events = POLLIN;
    fds[1].fd = pipe_err[0];
    fds[1].events = POLLIN;
    int open_count = 2;
    uint8_t tmp[4096];
    while (!reaped || open_count > 0) {
      if (open_count > 0) {
        int ready = poll(fds, 2, 20);
        if (ready > 0) {
          for (int i = 0; i < 2; i++) {
            if (fds[i].fd < 0 ||
                !(fds[i].revents & (POLLIN | POLLHUP | POLLERR))) {
              continue;
            }
            ssize_t got = read(fds[i].fd, tmp, sizeof(tmp));
            if (got > 0) {
              mw_buf *dst = (i == 0) ? &out : &err;
              (void)mw_buf_append(dst, tmp, (int32_t)got);
            } else if (got == 0) {
              mw_close_fd(&fds[i].fd);
              open_count--;
            } else if (errno != EINTR && errno != EAGAIN) {
              mw_close_fd(&fds[i].fd);
              open_count--;
            }
          }
        }
      } else {
        struct timespec pause = {0, 5000000};
        nanosleep(&pause, NULL);
      }
      if (!reaped) {
        pid_t r = waitpid(child_pid, &status, WNOHANG);
        if (r == child_pid) {
          reaped = 1;
        }
      }
      if (!killed && timeout_ms > 0 &&
          (mw_now_seconds() - started_at) * 1000.0 >= (double)timeout_ms) {
        timed_out = 1;
        killed = 1;
        killed_at = mw_now_seconds();
        kill(-child_pid, SIGKILL);
        kill(child_pid, SIGKILL);
      }
      if (killed && open_count > 0 && mw_now_seconds() - killed_at > 2.0) {
        /* Defensive: a descendant escaped the process group and keeps the
         * pipes open. Do not let the capture hang forever after the kill. */
        mw_close_fd(&fds[0].fd);
        mw_close_fd(&fds[1].fd);
        open_count = 0;
      }
      if (reaped && open_count > 0 && timeout_ms > 0 &&
          (mw_now_seconds() - started_at) * 1000.0 >= (double)timeout_ms) {
        timed_out = 1;
        mw_close_fd(&fds[0].fd);
        mw_close_fd(&fds[1].fd);
        open_count = 0;
      }
    }
  }
  if (reaped) {
    if (WIFEXITED(status)) {
      exit_code = WEXITSTATUS(status);
    } else if (WIFSIGNALED(status)) {
      exit_code = 128 + WTERMSIG(status);
    }
    pid = -1;
    child_pid = -1;
  }

done:
  if (child_pid > 0) {
    kill(-child_pid, SIGKILL);
    kill(child_pid, SIGKILL);
    if (!reaped) {
      (void)waitpid(child_pid, &status, 0);
    }
  }
  mw_close_fd(&pipe_out[0]);
  mw_close_fd(&pipe_out[1]);
  mw_close_fd(&pipe_err[0]);
  mw_close_fd(&pipe_err[1]);
  if (stdin_tmp != NULL) {
    fclose(stdin_tmp);
  }
  free(args);
  free(argv_copy);
  free(envp);
  free(overrides_copy);
  free(prefixes_copy);
  free(cwd_s);
  {
    moonbit_bytes_t r = mw_frame(exit_code, spawn_err, timed_out, &out, &err);
    mw_buf_free(&out);
    mw_buf_free(&err);
    return r;
  }
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_fs_unique_dir(moonbit_bytes_t parent,
                                       int32_t parent_len,
                                       moonbit_bytes_t prefix,
                                       int32_t prefix_len) {
  moonbit_bytes_t r = moonbit_make_bytes_raw(8);
  put_i32(r + 0, MW_FS_ERROR);
  put_i32(r + 4, 0);
  if (parent_len <= 0 || prefix_len <= 0 || parent_len + prefix_len > 4000) {
    return r;
  }
  char pbuf[4096];
  char kbuf[256];
  if (parent_len >= (int32_t)sizeof(pbuf) ||
      prefix_len >= (int32_t)sizeof(kbuf)) {
    return r;
  }
  memcpy(pbuf, parent, (size_t)parent_len);
  pbuf[parent_len] = '\0';
  memcpy(kbuf, prefix, (size_t)prefix_len);
  kbuf[prefix_len] = '\0';
  static int32_t counter = 0;
  char pathbuf[4096];
  int32_t path_len = 0;
  for (int attempt = 0; attempt < 256; attempt++) {
    int32_t seq = __sync_add_and_fetch(&counter, 1);
    struct timespec ts;
    (void)clock_gettime(CLOCK_REALTIME, &ts);
    uint64_t rnd = ((uint64_t)ts.tv_sec << 32) ^
                   (uint64_t)ts.tv_nsec ^
                   ((uint64_t)(uint32_t)getpid() << 16) ^
                   ((uint64_t)(uint32_t)seq * 2654435761ULL);
    int n;
    if (attempt == 0) {
      n = snprintf(pathbuf, sizeof(pathbuf), "%s/%s-1", pbuf, kbuf);
    } else {
      n = snprintf(pathbuf, sizeof(pathbuf), "%s/%s-%ld-%d-%08llx", pbuf,
                   kbuf, (long)getpid(), (int)seq,
                   (unsigned long long)(rnd & 0xffffffffu));
    }
    if (n <= 0 || n >= (int32_t)sizeof(pathbuf)) {
      return r;
    }
    if (mkdir(pathbuf, 0700) == 0) {
      path_len = n;
      break;
    }
    if (errno != EEXIST) {
      return r;
    }
  }
  if (path_len <= 0) {
    return r;
  }
  moonbit_bytes_t out = moonbit_make_bytes_raw(8 + path_len);
  put_i32(out + 0, MW_FS_OK);
  put_i32(out + 4, path_len);
  memcpy(out + 8, pathbuf, (size_t)path_len);
  return out;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_fs_lock_acquire(moonbit_bytes_t path,
                                         int32_t path_len) {
  moonbit_bytes_t r = moonbit_make_bytes_raw(16);
  put_i32(r + 0, MW_FS_ERROR);
  put_i32(r + 4, 0);
  put_i64(r + 8, 0);
  if (path_len <= 0) {
    return r;
  }
  char *p = (char *)malloc((size_t)path_len + 1);
  if (p == NULL) {
    return r;
  }
  memcpy(p, path, (size_t)path_len);
  p[path_len] = '\0';
  int fd = open(p, O_RDWR | O_CREAT, 0600);
  free(p);
  if (fd < 0) {
    return r;
  }
  struct flock fl;
  memset(&fl, 0, sizeof(fl));
  fl.l_type = F_WRLCK;
  fl.l_whence = SEEK_SET;
  fl.l_start = 0;
  fl.l_len = 0;
  for (;;) {
    if (fcntl(fd, F_SETLKW, &fl) == 0) {
      break;
    }
    if (errno == EINTR) {
      continue;
    }
    close(fd);
    return r;
  }
  put_i32(r + 0, MW_FS_OK);
  put_i64(r + 8, (int64_t)fd);
  return r;
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_fs_lock_release(moonbit_bytes_t token, int32_t token_len) {
  if (token_len < 16) {
    return MW_FS_ERROR;
  }
  int64_t raw = 0;
  memcpy(&raw, token + 8, sizeof(raw));
  int fd = (int)raw;
  if (fd < 0) {
    return MW_FS_ERROR;
  }
  close(fd);
  return MW_FS_OK;
}

#endif
