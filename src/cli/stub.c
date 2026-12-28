/*
 * Minimal synchronous file-system access for the CLI entry layer.
 *
 * The MoonBit core stdlib ships no `fs` package, so the CLI (the only layer
 * permitted to touch the outside world directly) performs its own small file
 * I/O through this native stub. It is deliberately tiny: read a whole file,
 * write a whole file, list a directory, test existence, and create a directory
 * tree. All paths are validated to reject NUL / ASCII control bytes so a value
 * can never be silently truncated or forged into a different path.
 *
 * Frame protocol for the Bytes-returning calls:
 *   int32 status        (0 ok, 1 not found, 2 io / not-a-dir, 3 invalid path)
 *   int32 payload_len
 *   uint8 payload[payload_len]
 *
 * - read_file : payload = raw file bytes (caller decodes UTF-8)
 * - list_dir  : payload = NUL-separated UTF-8 entry names (files + dirs,
 *               excluding "." and ".."); payload_len is the total byte length
 *               including the terminating NUL
 *
 * write_file / exists / mkdir_p return a plain int32 status (0 ok).
 * No business rules live here; this is pure OS shimming.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "moonbit.h"

#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif

#define MW_PATH_INVALID 3
#define MW_PATH_NOT_FOUND 1
#define MW_PATH_IO 2
#define MW_PATH_OK 0

static void put_i32(uint8_t *p, int32_t v) { memcpy(p, &v, sizeof(v)); }

static void put_i64(uint8_t *p, int64_t v) { memcpy(p, &v, sizeof(v)); }

static int mw_path_invalid(const uint8_t *s, int32_t n) {
  if (n <= 0) {
    return 1;
  }
  for (int32_t i = 0; i < n; i++) {
    uint8_t c = s[i];
    if (c == 0 || c < 0x20 || c == 0x7f) {
      return 1;
    }
  }
  return 0;
}

static moonbit_bytes_t mw_frame(int32_t status, const uint8_t *payload,
                                int32_t payload_len) {
  int32_t total = 8 + (payload_len > 0 ? payload_len : 0);
  moonbit_bytes_t r = moonbit_make_bytes_raw(total);
  put_i32(r + 0, status);
  put_i32(r + 4, payload_len);
  if (payload_len > 0 && payload != NULL) {
    memcpy(r + 8, payload, (size_t)payload_len);
  }
  return r;
}

static moonbit_bytes_t mw_empty_frame(int32_t status) {
  return mw_frame(status, NULL, 0);
}

#ifdef _WIN32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

static WCHAR *mw_utf8_to_utf16(const uint8_t *s, int32_t n) {
  if (n <= 0) {
    return NULL;
  }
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

/* Convert a NUL-terminated UTF-16 string to a freshly malloc'd UTF-8 buffer
 * (not NUL-terminated); returns the byte length via *out_len. NULL on error. */
static uint8_t *mw_utf16_to_utf8(const WCHAR *w, int32_t *out_len) {
  int len = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
  if (len <= 0) {
    return NULL;
  }
  /* len includes the trailing NUL */
  uint8_t *buf = (uint8_t *)malloc((size_t)len);
  if (!buf) {
    return NULL;
  }
  int got = WideCharToMultiByte(CP_UTF8, 0, w, -1, (char *)buf, len, NULL, NULL);
  if (got <= 0) {
    free(buf);
    return NULL;
  }
  *out_len = got - 1; /* drop the trailing NUL */
  return buf;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_cli_fs_read_file(moonbit_bytes_t path,
                                          int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  WCHAR *w = mw_utf8_to_utf16(path, path_len);
  if (w == NULL) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  HANDLE h = CreateFileW(w, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                         NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
  free(w);
  if (h == INVALID_HANDLE_VALUE) {
    DWORD err = GetLastError();
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
      return mw_empty_frame(MW_PATH_NOT_FOUND);
    }
    return mw_empty_frame(MW_PATH_IO);
  }
  LARGE_INTEGER size;
  if (!GetFileSizeEx(h, &size)) {
    CloseHandle(h);
    return mw_empty_frame(MW_PATH_IO);
  }
  /* The frame carries an int32 length; reject files that cannot be
   * represented instead of truncating the size into a negative/short count. */
  if (size.QuadPart < 0 || size.QuadPart > INT32_MAX) {
    CloseHandle(h);
    return mw_empty_frame(MW_PATH_IO);
  }
  int32_t n = (int32_t)size.QuadPart;
  uint8_t *buf = (uint8_t *)malloc(n > 0 ? (size_t)n : 1);
  if (buf == NULL) {
    CloseHandle(h);
    return mw_empty_frame(MW_PATH_IO);
  }
  DWORD got = 0;
  int32_t total = 0;
  while (total < n) {
    DWORD want = (DWORD)(n - total);
    if (!ReadFile(h, buf + total, want, &got, NULL) || got == 0) {
      break;
    }
    total += (int32_t)got;
  }
  CloseHandle(h);
  moonbit_bytes_t r = mw_frame(MW_PATH_OK, buf, total);
  free(buf);
  return r;
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_cli_fs_write_file(moonbit_bytes_t path, int32_t path_len,
                                   moonbit_bytes_t content,
                                   int32_t content_len) {
  if (mw_path_invalid(path, path_len)) {
    return MW_PATH_INVALID;
  }
  WCHAR *w = mw_utf8_to_utf16(path, path_len);
  if (w == NULL) {
    return MW_PATH_INVALID;
  }
  HANDLE h = CreateFileW(w, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS,
                         FILE_ATTRIBUTE_NORMAL, NULL);
  free(w);
  if (h == INVALID_HANDLE_VALUE) {
    return MW_PATH_IO;
  }
  int32_t written = 0;
  while (written < content_len) {
    DWORD got = 0;
    if (!WriteFile(h, content + written, (DWORD)(content_len - written), &got,
                   NULL) ||
        got == 0) {
      break;
    }
    written += (int32_t)got;
  }
  CloseHandle(h);
  return written == content_len ? MW_PATH_OK : MW_PATH_IO;
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_cli_fs_exists(moonbit_bytes_t path, int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return 0;
  }
  WCHAR *w = mw_utf8_to_utf16(path, path_len);
  if (w == NULL) {
    return 0;
  }
  DWORD attr = GetFileAttributesW(w);
  free(w);
  return attr != INVALID_FILE_ATTRIBUTES ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_cli_fs_mkdir_p(moonbit_bytes_t path, int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return MW_PATH_INVALID;
  }
  WCHAR *w = mw_utf8_to_utf16(path, path_len);
  if (w == NULL) {
    return MW_PATH_INVALID;
  }
  /* Create each ancestor prefix in turn. */
  int32_t wlen = (int32_t)wcslen(w);
  for (int32_t i = 1; i <= wlen; i++) {
    WCHAR c = w[i];
    if (c != L'\\' && c != L'/' && c != L'\0') {
      continue;
    }
    if (i == 1) {
      /* drive root or leading slash */
      continue;
    }
    WCHAR saved = w[i];
    w[i] = L'\0';
    DWORD attr = GetFileAttributesW(w);
    if (attr == INVALID_FILE_ATTRIBUTES) {
      if (!CreateDirectoryW(w, NULL)) {
        DWORD err = GetLastError();
        if (err != ERROR_ALREADY_EXISTS) {
          free(w);
          return MW_PATH_IO;
        }
      }
    } else if (!(attr & FILE_ATTRIBUTE_DIRECTORY)) {
      free(w);
      return MW_PATH_IO;
    }
    w[i] = saved;
  }
  free(w);
  return MW_PATH_OK;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_cli_fs_list_dir(moonbit_bytes_t path,
                                         int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  WCHAR *w = mw_utf8_to_utf16(path, path_len);
  if (w == NULL) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  /* Append "\*" to the search pattern. */
  int32_t wlen = (int32_t)wcslen(w);
  WCHAR *pat = (WCHAR *)malloc(((size_t)wlen + 3) * sizeof(WCHAR));
  if (pat == NULL) {
    free(w);
    return mw_empty_frame(MW_PATH_IO);
  }
  memcpy(pat, w, (size_t)wlen * sizeof(WCHAR));
  pat[wlen] = L'\\';
  pat[wlen + 1] = L'*';
  pat[wlen + 2] = L'\0';
  free(w);

  /* Collect names into a growable NUL-separated UTF-8 buffer. */
  uint8_t *buf = NULL;
  int32_t buf_len = 0;
  int32_t buf_cap = 0;
  WIN32_FIND_DATAW fd;
  HANDLE h = FindFirstFileW(pat, &fd);
  free(pat);
  if (h == INVALID_HANDLE_VALUE) {
    DWORD err = GetLastError();
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
      return mw_empty_frame(MW_PATH_NOT_FOUND);
    }
    return mw_empty_frame(MW_PATH_IO);
  }
  int ok = 1;
  do {
    const WCHAR *name = fd.cFileName;
    if (wcscmp(name, L".") == 0 || wcscmp(name, L"..") == 0) {
      continue;
    }
    int32_t name_len = 0;
    uint8_t *u = mw_utf16_to_utf8(name, &name_len);
    if (u == NULL) {
      ok = 0;
      break;
    }
    if (buf_len + name_len + 1 > buf_cap) {
      int32_t cap = buf_cap ? buf_cap : 1024;
      while (cap < buf_len + name_len + 1) {
        cap *= 2;
      }
      uint8_t *p = (uint8_t *)realloc(buf, (size_t)cap);
      if (p == NULL) {
        free(u);
        ok = 0;
        break;
      }
      buf = p;
      buf_cap = cap;
    }
    memcpy(buf + buf_len, u, (size_t)name_len);
    buf_len += name_len;
    buf[buf_len] = 0;
    buf_len += 1;
    free(u);
  } while (FindNextFileW(h, &fd));
  FindClose(h);
  if (!ok) {
    free(buf);
    return mw_empty_frame(MW_PATH_IO);
  }
  moonbit_bytes_t r = mw_frame(MW_PATH_OK, buf, buf_len);
  free(buf);
  return r;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_cli_fs_real_path(moonbit_bytes_t path,
                                          int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  WCHAR *w = mw_utf8_to_utf16(path, path_len);
  if (w == NULL) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  HANDLE h = CreateFileW(
      w, FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL,
      OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
  free(w);
  if (h == INVALID_HANDLE_VALUE) {
    DWORD err = GetLastError();
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
      return mw_empty_frame(MW_PATH_NOT_FOUND);
    }
    if (err == ERROR_INVALID_NAME) {
      return mw_empty_frame(MW_PATH_INVALID);
    }
    return mw_empty_frame(MW_PATH_IO);
  }
  DWORD cap = 512;
  WCHAR *out = NULL;
  for (;;) {
    out = (WCHAR *)malloc((size_t)cap * sizeof(WCHAR));
    if (!out) {
      CloseHandle(h);
      return mw_empty_frame(MW_PATH_IO);
    }
    DWORD got = GetFinalPathNameByHandleW(
        h, out, cap, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
    if (got == 0) {
      free(out);
      CloseHandle(h);
      return mw_empty_frame(MW_PATH_IO);
    }
    if (got < cap) {
      break;
    }
    free(out);
    out = NULL;
    cap = got + 1;
  }
  CloseHandle(h);
  if (wcsncmp(out, L"\\\\?\\UNC\\", 8) == 0) {
    size_t rest = wcslen(out + 8);
    WCHAR *norm = (WCHAR *)malloc((rest + 3) * sizeof(WCHAR));
    if (!norm) {
      free(out);
      return mw_empty_frame(MW_PATH_IO);
    }
    norm[0] = L'\\';
    norm[1] = L'\\';
    memcpy(norm + 2, out + 8, (rest + 1) * sizeof(WCHAR));
    free(out);
    out = norm;
  } else if (wcsncmp(out, L"\\\\?\\", 4) == 0) {
    size_t rest = wcslen(out + 4);
    WCHAR *norm = (WCHAR *)malloc((rest + 1) * sizeof(WCHAR));
    if (!norm) {
      free(out);
      return mw_empty_frame(MW_PATH_IO);
    }
    memcpy(norm, out + 4, (rest + 1) * sizeof(WCHAR));
    free(out);
    out = norm;
  }
  int len = WideCharToMultiByte(CP_UTF8, 0, out, -1, NULL, 0, NULL, NULL);
  if (len <= 0) {
    free(out);
    return mw_empty_frame(MW_PATH_IO);
  }
  uint8_t *utf8 = (uint8_t *)malloc((size_t)len);
  if (!utf8) {
    free(out);
    return mw_empty_frame(MW_PATH_IO);
  }
  int got = WideCharToMultiByte(CP_UTF8, 0, out, -1, (char *)utf8, len, NULL,
                                NULL);
  free(out);
  if (got <= 0) {
    free(utf8);
    return mw_empty_frame(MW_PATH_IO);
  }
  moonbit_bytes_t frame = mw_frame(MW_PATH_OK, utf8, got - 1);
  free(utf8);
  return frame;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_cli_fs_read_limited(moonbit_bytes_t path,
                                             int32_t path_len,
                                             int32_t max_bytes) {
  if (mw_path_invalid(path, path_len) || max_bytes < 0) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  WCHAR *w = mw_utf8_to_utf16(path, path_len);
  if (w == NULL) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  HANDLE h = CreateFileW(
      w, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
      NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
  free(w);
  if (h == INVALID_HANDLE_VALUE) {
    DWORD err = GetLastError();
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
      return mw_empty_frame(MW_PATH_NOT_FOUND);
    }
    return mw_empty_frame(MW_PATH_IO);
  }
  LARGE_INTEGER size;
  if (!GetFileSizeEx(h, &size) || size.QuadPart < 0) {
    CloseHandle(h);
    return mw_empty_frame(MW_PATH_IO);
  }
  int64_t fsize = (int64_t)size.QuadPart;
  int truncated = fsize > (int64_t)max_bytes;
  int64_t want64 = truncated ? (int64_t)max_bytes + 1 : fsize;
  if (want64 > INT32_MAX) {
    want64 = INT32_MAX;
  }
  int32_t want = (int32_t)(want64 > 0 ? want64 : 0);
  uint8_t *buf = (uint8_t *)malloc(want > 0 ? (size_t)want : 1);
  if (!buf) {
    CloseHandle(h);
    return mw_empty_frame(MW_PATH_IO);
  }
  int32_t total = 0;
  while (total < want) {
    DWORD got = 0;
    if (!ReadFile(h, buf + total, (DWORD)(want - total), &got, NULL) ||
        got == 0) {
      break;
    }
    total += (int32_t)got;
  }
  CloseHandle(h);
  int32_t payload_len = 9 + (truncated ? 0 : total);
  uint8_t *payload = (uint8_t *)malloc((size_t)payload_len);
  if (!payload) {
    free(buf);
    return mw_empty_frame(MW_PATH_IO);
  }
  payload[0] = truncated ? 1 : 0;
  put_i64(payload + 1, fsize);
  if (!truncated && total > 0) {
    memcpy(payload + 9, buf, (size_t)total);
  }
  free(buf);
  moonbit_bytes_t frame = mw_frame(MW_PATH_OK, payload, payload_len);
  free(payload);
  return frame;
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_cli_fs_remove_dir(moonbit_bytes_t path, int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return MW_PATH_INVALID;
  }
  WCHAR *w = mw_utf8_to_utf16(path, path_len);
  if (w == NULL) {
    return MW_PATH_INVALID;
  }
  BOOL ok = RemoveDirectoryW(w);
  DWORD err = ok ? 0 : GetLastError();
  free(w);
  if (ok) {
    return MW_PATH_OK;
  }
  if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
    return MW_PATH_NOT_FOUND;
  }
  return MW_PATH_IO;
}

#else

#include <errno.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <dirent.h>
#include <unistd.h>
#include <time.h>

static char *mw_strdup_n(const uint8_t *s, int32_t n) {
  char *p = (char *)malloc((size_t)n + 1);
  if (p == NULL) {
    return NULL;
  }
  memcpy(p, s, (size_t)n);
  p[n] = '\0';
  return p;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_cli_fs_read_file(moonbit_bytes_t path,
                                          int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  char *p = mw_strdup_n(path, path_len);
  if (p == NULL) {
    return mw_empty_frame(MW_PATH_IO);
  }
  FILE *f = fopen(p, "rb");
  free(p);
  if (f == NULL) {
    if (errno == ENOENT) {
      return mw_empty_frame(MW_PATH_NOT_FOUND);
    }
    return mw_empty_frame(MW_PATH_IO);
  }
  /* On Linux, fopen() succeeds on a directory and fseek/ftell may report
   * LONG_MAX. Casting that to int32_t produced -1, which made the fortified
   * fread() see a huge request against a 1-byte buffer (SIGABRT). Reject
   * non-regular files and unrepresentable sizes before touching the buffer. */
  struct stat st;
  if (fstat(fileno(f), &st) != 0) {
    fclose(f);
    return mw_empty_frame(MW_PATH_IO);
  }
  if (!S_ISREG(st.st_mode) || st.st_size < 0 ||
      st.st_size > (off_t)INT32_MAX) {
    fclose(f);
    return mw_empty_frame(MW_PATH_IO);
  }
  int32_t n = (int32_t)st.st_size;
  uint8_t *buf = (uint8_t *)malloc(n > 0 ? (size_t)n : 1);
  if (buf == NULL) {
    fclose(f);
    return mw_empty_frame(MW_PATH_IO);
  }
  size_t got = n > 0 ? fread(buf, 1, (size_t)n, f) : 0;
  fclose(f);
  moonbit_bytes_t r = mw_frame(MW_PATH_OK, buf, (int32_t)got);
  free(buf);
  return r;
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_cli_fs_write_file(moonbit_bytes_t path, int32_t path_len,
                                   moonbit_bytes_t content,
                                   int32_t content_len) {
  if (mw_path_invalid(path, path_len)) {
    return MW_PATH_INVALID;
  }
  char *p = mw_strdup_n(path, path_len);
  if (p == NULL) {
    return MW_PATH_IO;
  }
  FILE *f = fopen(p, "wb");
  free(p);
  if (f == NULL) {
    return MW_PATH_IO;
  }
  size_t wrote = fwrite(content, 1, (size_t)content_len, f);
  fclose(f);
  return wrote == (size_t)content_len ? MW_PATH_OK : MW_PATH_IO;
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_cli_fs_exists(moonbit_bytes_t path, int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return 0;
  }
  char *p = mw_strdup_n(path, path_len);
  if (p == NULL) {
    return 0;
  }
  struct stat st;
  int r = stat(p, &st);
  free(p);
  return r == 0 ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_cli_fs_mkdir_p(moonbit_bytes_t path, int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return MW_PATH_INVALID;
  }
  char *p = mw_strdup_n(path, path_len);
  if (p == NULL) {
    return MW_PATH_IO;
  }
  /* Walk prefixes, creating each. */
  for (int32_t i = 1; i <= path_len; i++) {
    char c = (i == path_len) ? '\0' : p[i];
    if (c != '/' && c != '\0') {
      continue;
    }
    char saved = p[i];
    p[i] = '\0';
    struct stat st;
    if (stat(p, &st) == 0) {
      if (!S_ISDIR(st.st_mode)) {
        free(p);
        return MW_PATH_IO;
      }
    } else {
      if (mkdir(p, 0755) != 0 && errno != EEXIST) {
        free(p);
        return MW_PATH_IO;
      }
    }
    p[i] = saved;
  }
  free(p);
  return MW_PATH_OK;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_cli_fs_list_dir(moonbit_bytes_t path,
                                         int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  char *p = mw_strdup_n(path, path_len);
  if (p == NULL) {
    return mw_empty_frame(MW_PATH_IO);
  }
  DIR *d = opendir(p);
  free(p);
  if (d == NULL) {
    if (errno == ENOENT) {
      return mw_empty_frame(MW_PATH_NOT_FOUND);
    }
    return mw_empty_frame(MW_PATH_IO);
  }
  uint8_t *buf = NULL;
  int32_t buf_len = 0;
  int32_t buf_cap = 0;
  int ok = 1;
  struct dirent *e;
  while ((e = readdir(d)) != NULL) {
    const char *name = e->d_name;
    if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) {
      continue;
    }
    int32_t name_len = (int32_t)strlen(name);
    if (buf_len + name_len + 1 > buf_cap) {
      int32_t cap = buf_cap ? buf_cap : 1024;
      while (cap < buf_len + name_len + 1) {
        cap *= 2;
      }
      uint8_t *nb = (uint8_t *)realloc(buf, (size_t)cap);
      if (nb == NULL) {
        ok = 0;
        break;
      }
      buf = nb;
      buf_cap = cap;
    }
    memcpy(buf + buf_len, name, (size_t)name_len);
    buf_len += name_len;
    buf[buf_len] = 0;
    buf_len += 1;
  }
  closedir(d);
  if (!ok) {
    free(buf);
    return mw_empty_frame(MW_PATH_IO);
  }
  moonbit_bytes_t r = mw_frame(MW_PATH_OK, buf, buf_len);
  free(buf);
  return r;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_cli_fs_real_path(moonbit_bytes_t path,
                                          int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  char *p = mw_strdup_n(path, path_len);
  if (p == NULL) {
    return mw_empty_frame(MW_PATH_IO);
  }
  char *resolved = realpath(p, NULL);
  free(p);
  if (resolved == NULL) {
    if (errno == ENOENT || errno == ENOTDIR) {
      return mw_empty_frame(MW_PATH_NOT_FOUND);
    }
    if (errno == EINVAL || errno == ENAMETOOLONG) {
      return mw_empty_frame(MW_PATH_INVALID);
    }
    return mw_empty_frame(MW_PATH_IO);
  }
  size_t len = strlen(resolved);
  if (len > INT32_MAX) {
    free(resolved);
    return mw_empty_frame(MW_PATH_IO);
  }
  moonbit_bytes_t frame =
      mw_frame(MW_PATH_OK, (const uint8_t *)resolved, (int32_t)len);
  free(resolved);
  return frame;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_cli_fs_read_limited(moonbit_bytes_t path,
                                             int32_t path_len,
                                             int32_t max_bytes) {
  if (mw_path_invalid(path, path_len) || max_bytes < 0) {
    return mw_empty_frame(MW_PATH_INVALID);
  }
  char *p = mw_strdup_n(path, path_len);
  if (p == NULL) {
    return mw_empty_frame(MW_PATH_IO);
  }
  FILE *f = fopen(p, "rb");
  int saved_errno = errno;
  free(p);
  if (f == NULL) {
    if (saved_errno == ENOENT || saved_errno == ENOTDIR) {
      return mw_empty_frame(MW_PATH_NOT_FOUND);
    }
    return mw_empty_frame(MW_PATH_IO);
  }
  struct stat st;
  if (fstat(fileno(f), &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < 0) {
    fclose(f);
    return mw_empty_frame(MW_PATH_IO);
  }
  int64_t fsize = (int64_t)st.st_size;
  int truncated = fsize > (int64_t)max_bytes;
  int64_t want64 = truncated ? (int64_t)max_bytes + 1 : fsize;
  if (want64 > INT32_MAX) {
    want64 = INT32_MAX;
  }
  int32_t want = (int32_t)(want64 > 0 ? want64 : 0);
  uint8_t *buf = (uint8_t *)malloc(want > 0 ? (size_t)want : 1);
  if (!buf) {
    fclose(f);
    return mw_empty_frame(MW_PATH_IO);
  }
  size_t total = want > 0 ? fread(buf, 1, (size_t)want, f) : 0;
  fclose(f);
  int32_t payload_len = 9 + (truncated ? 0 : (int32_t)total);
  uint8_t *payload = (uint8_t *)malloc((size_t)payload_len);
  if (!payload) {
    free(buf);
    return mw_empty_frame(MW_PATH_IO);
  }
  payload[0] = truncated ? 1 : 0;
  put_i64(payload + 1, fsize);
  if (!truncated && total > 0) {
    memcpy(payload + 9, buf, total);
  }
  free(buf);
  moonbit_bytes_t frame = mw_frame(MW_PATH_OK, payload, payload_len);
  free(payload);
  return frame;
}

MOONBIT_FFI_EXPORT
int32_t moonwiki_cli_fs_remove_dir(moonbit_bytes_t path, int32_t path_len) {
  if (mw_path_invalid(path, path_len)) {
    return MW_PATH_INVALID;
  }
  char *p = mw_strdup_n(path, path_len);
  if (p == NULL) {
    return MW_PATH_IO;
  }
  int r = rmdir(p);
  int saved_errno = errno;
  free(p);
  if (r == 0) {
    return MW_PATH_OK;
  }
  if (saved_errno == ENOENT || saved_errno == ENOTDIR) {
    return MW_PATH_NOT_FOUND;
  }
  return MW_PATH_IO;
}

#endif

/* ---------------------------------------------------------------------------
 * Wall-clock read for the CLI status channel (elapsed time / ETA).
 *
 * Only the entry layer reads a clock (app/core stay deterministic - the
 * artifacts never contain wall-clock values). This is a monotonic-ish elapsed
 * source used exclusively by the human progress renderer and the terminal
 * summary's `elapsed` line; nothing is persisted from it.
 * ------------------------------------------------------------------------- */
int64_t moonwiki_cli_now_ms(void) {
#ifdef _WIN32
  return (int64_t)GetTickCount64();
#else
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return (int64_t)ts.tv_sec * 1000 + (int64_t)(ts.tv_nsec / 1000000);
#endif
}

/* ---------------------------------------------------------------------------
 * Flush the C stdio stdout buffer after each CLI output line.
 *
 * Native `println` writes through libc stdio, which is block-buffered when
 * stdout is a pipe or file. `--json` NDJSON progress events and the VS Code
 * client rely on each event line arriving as soon as it is emitted, so the
 * CLI entry layer flushes stdout after every line. Content is unchanged.
 * ------------------------------------------------------------------------- */
void moonwiki_cli_flush_stdout(void) {
  fflush(stdout);
}

/* ---------------------------------------------------------------------------
 * Read one newline-delimited line from stdin for `mw mcp` (ADR-065).
 *
 * Frame protocol: [i32 status][i32 len][uint8 payload[len]]
 *   status 0 = ok (payload excludes the trailing LF, and a trailing CR of
 *              CRLF is stripped; an empty line has len 0)
 *   status 1 = EOF (no payload)
 *   status 2 = line exceeded max_len bytes; the rest of the line was drained
 *   status 3 = I/O error
 *
 * The read is byte-oriented and works on both Windows (stdin switched to
 * binary mode once so CRLF handling is explicit) and POSIX. `max_len` bounds
 * the payload bytes excluding the line terminator; an internal one-byte
 * allowance lets a CRLF-terminated line of exactly max_len bytes pass before
 * the CR is stripped. Memory is bounded by max_len + 1 regardless of input
 * length, so an unterminated oversized line cannot exhaust memory.
 * ------------------------------------------------------------------------- */
moonbit_bytes_t moonwiki_cli_read_line(int32_t max_len) {
  if (max_len < 0) {
    return mw_empty_frame(3);
  }
#ifdef _WIN32
  static int mw_stdin_binary_set = 0;
  if (!mw_stdin_binary_set) {
    _setmode(_fileno(stdin), _O_BINARY);
    mw_stdin_binary_set = 1;
  }
#endif
  int32_t cap = max_len + 1;
  uint8_t *buf = (uint8_t *)malloc(cap > 0 ? (size_t)cap : 1);
  if (buf == NULL) {
    return mw_empty_frame(3);
  }
  int32_t n = 0;
  int too_long = 0;
  int got_any = 0;
  for (;;) {
    int c = fgetc(stdin);
    if (c == EOF) {
      if (ferror(stdin)) {
        free(buf);
        return mw_empty_frame(3);
      }
      break;
    }
    got_any = 1;
    if (c == '\n') {
      break;
    }
    if (too_long) {
      /* Drain the remainder of the oversized line. */
      continue;
    }
    if (n >= cap) {
      too_long = 1;
      continue;
    }
    buf[n++] = (uint8_t)c;
  }
  if (!got_any && n == 0 && !too_long) {
    free(buf);
    return mw_empty_frame(1);
  }
  if (!too_long && n > 0 && buf[n - 1] == '\r') {
    n--;
  }
  if (!too_long && n > max_len) {
    too_long = 1;
  }
  if (too_long) {
    free(buf);
    return mw_empty_frame(2);
  }
  moonbit_bytes_t r = mw_frame(0, buf, n);
  free(buf);
  return r;
}
