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

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_git_capture(moonbit_bytes_t cwd, int32_t cwd_len,
                                     moonbit_bytes_t argv, int32_t argv_len,
                                     moonbit_bytes_t prefixes,
                                     int32_t prefixes_len,
                                     moonbit_bytes_t overrides,
                                     int32_t overrides_len,
                                     int32_t timeout_ms) {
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
  nul = CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                    NULL, OPEN_EXISTING, 0, NULL);
  if (nul == INVALID_HANDLE_VALUE) {
    spawn_err = (int32_t)GetLastError();
    goto done;
  }
  SetHandleInformation(nul, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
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
  si.hStdInput = nul;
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
                                     int32_t timeout_ms) {
  mw_buf out;
  mw_buf err;
  mw_buf_init(&out);
  mw_buf_init(&err);
  int32_t exit_code = 0;
  int32_t spawn_err = 0;
  int32_t timed_out = 0;
  int pipe_out[2] = {-1, -1};
  int pipe_err[2] = {-1, -1};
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
    int devnull = open("/dev/null", O_RDONLY);
    if (devnull >= 0) {
      (void)dup2(devnull, STDIN_FILENO);
      close(devnull);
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

#endif
