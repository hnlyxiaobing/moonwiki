/*
 * Synchronous child-process capture for the platform/git adapter.
 *
 * Runs a program with an explicit argument vector (never a shell), reads
 * stdout/stderr with a hard capture cap, and returns a single framed buffer:
 *
 *   int32 exit_code
 *   int32 spawn_error      (0 = spawned, otherwise an OS error / 1)
 *   int32 stdout_len
 *   int32 stdout_truncated (0/1, hard capture cap hit)
 *   int32 stderr_len
 *   int32 stderr_truncated (0/1)
 *   uint8 stdout[stdout_len]
 *   uint8 stderr[stderr_len]
 *
 * No credentials are ever placed on the command line by this file; it only
 * forwards the argument vector it is given. The caller is responsible for
 * keeping secrets out of argv.
 */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "moonbit.h"

#define MW_MAX_CAPTURE (8 * 1024 * 1024)

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/types.h>
#include <sys/wait.h>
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

static moonbit_bytes_t mw_frame(int32_t exit_code, int32_t spawn_err,
                                const mw_buf *out, const mw_buf *err) {
  int32_t total = 24 + out->len + err->len;
  moonbit_bytes_t r = moonbit_make_bytes_raw(total);
  put_i32(r + 0, exit_code);
  put_i32(r + 4, spawn_err);
  put_i32(r + 8, out->len);
  put_i32(r + 12, out->truncated);
  put_i32(r + 16, err->len);
  put_i32(r + 20, err->truncated);
  if (out->len > 0) {
    memcpy(r + 24, out->data, (size_t)out->len);
  }
  if (err->len > 0) {
    memcpy(r + 24 + out->len, err->data, (size_t)err->len);
  }
  return r;
}

#ifdef _WIN32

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
moonbit_bytes_t moonwiki_git_capture(moonbit_bytes_t cwd, int32_t cwd_len,
                                     moonbit_bytes_t argv, int32_t argv_len,
                                     moonbit_bytes_t prefixes,
                                     int32_t prefixes_len,
                                     moonbit_bytes_t overrides,
                                     int32_t overrides_len) {
  mw_buf out;
  mw_buf err;
  mw_buf_init(&out);
  mw_buf_init(&err);
  int32_t exit_code = 0;
  int32_t spawn_err = 0;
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
  PROCESS_INFORMATION pi = {0};
  STARTUPINFOW si = {0};
  HANDLE threads[2] = {0};
  mw_reader readers[2];
  int started = 0;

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
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES;
  si.hStdInput = nul;
  si.hStdOutput = out_w;
  si.hStdError = err_w;
  if (!CreateProcessW(NULL, cmd, NULL, NULL, TRUE,
                      CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT, env_w,
                      cwd_w, &si, &pi)) {
    spawn_err = (int32_t)GetLastError();
    goto done;
  }
  started = 1;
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
  WaitForSingleObject(pi.hProcess, INFINITE);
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
    moonbit_bytes_t r = mw_frame(exit_code, spawn_err, &out, &err);
    mw_buf_free(&out);
    mw_buf_free(&err);
    return r;
  }
}

#else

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

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonwiki_git_capture(moonbit_bytes_t cwd, int32_t cwd_len,
                                     moonbit_bytes_t argv, int32_t argv_len,
                                     moonbit_bytes_t prefixes,
                                     int32_t prefixes_len,
                                     moonbit_bytes_t overrides,
                                     int32_t overrides_len) {
  mw_buf out;
  mw_buf err;
  mw_buf_init(&out);
  mw_buf_init(&err);
  int32_t exit_code = 0;
  int32_t spawn_err = 0;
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
    _exit(127);  }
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
    while (open_count > 0) {
      int ready = poll(fds, 2, -1);
      if (ready < 0) {
        if (errno == EINTR) {
          continue;
        }
        break;
      }
      for (int i = 0; i < 2; i++) {
        if (fds[i].fd < 0 || !(fds[i].revents & (POLLIN | POLLHUP | POLLERR))) {
          continue;
        }
        ssize_t got = read(fds[i].fd, tmp, sizeof(tmp));
        if (got > 0) {
          mw_buf *dst = (i == 0) ? &out : &err;
          (void)mw_buf_append(dst, tmp, (int32_t)got);
        } else if (got == 0) {
          close(fds[i].fd);
          fds[i].fd = -1;
          open_count--;
        } else if (errno != EINTR && errno != EAGAIN) {
          close(fds[i].fd);
          fds[i].fd = -1;
          open_count--;
        }
      }
    }
  }
  {
    int status = 0;
    if (waitpid(pid, &status, 0) >= 0) {
      if (WIFEXITED(status)) {
        exit_code = WEXITSTATUS(status);
      } else if (WIFSIGNALED(status)) {
        exit_code = 128 + WTERMSIG(status);
      }
    }
    pid = -1;
  }

done:
  if (pid > 0) {
    int status = 0;
    (void)waitpid(pid, &status, 0);
  }
  if (pipe_out[0] >= 0) {
    close(pipe_out[0]);
  }
  if (pipe_out[1] >= 0) {
    close(pipe_out[1]);
  }
  if (pipe_err[0] >= 0) {
    close(pipe_err[0]);
  }
  if (pipe_err[1] >= 0) {
    close(pipe_err[1]);
  }
  free(args);
  free(argv_copy);
  free(envp);
  free(overrides_copy);
  free(prefixes_copy);
  free(cwd_s);
  {
    moonbit_bytes_t r = mw_frame(exit_code, spawn_err, &out, &err);
    mw_buf_free(&out);
    mw_buf_free(&err);
    return r;
  }
}

#endif
