/* Minimal synchronous file read for the evaluation binary.
 *
 * The eval harness needs one sync read (raw judge outputs for manual L3
 * measurement) while its `main` stays synchronous: calling the async file
 * bridge from the same process would nest event loops (fail-fast). Paths are
 * ASCII manual-tool paths; this is not used by product code or tests. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "moonbit.h"

#ifdef _WIN32
#include <windows.h>
int64_t moonwiki_eval_now_ms(void) { return (int64_t)GetTickCount64(); }
#else
#include <time.h>
int64_t moonwiki_eval_now_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (int64_t)ts.tv_sec * 1000 + (int64_t)(ts.tv_nsec / 1000000);
}
#endif

#define MW_EVAL_OK 0
#define MW_EVAL_NOT_FOUND 1
#define MW_EVAL_IO 2
#define MW_EVAL_INVALID 3

static void put_i32(uint8_t *p, int32_t v) { memcpy(p, &v, sizeof(v)); }

static moonbit_bytes_t mw_eval_frame(int32_t status, const uint8_t *payload,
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

moonbit_bytes_t moonwiki_eval_read_file(moonbit_bytes_t path, int32_t path_len) {
  if (path_len <= 0) {
    return mw_eval_frame(MW_EVAL_INVALID, NULL, 0);
  }
  char *p = (char *)malloc((size_t)path_len + 1);
  if (p == NULL) {
    return mw_eval_frame(MW_EVAL_IO, NULL, 0);
  }
  memcpy(p, path, (size_t)path_len);
  p[path_len] = 0;
  FILE *f = fopen(p, "rb");
  free(p);
  if (f == NULL) {
    return mw_eval_frame(MW_EVAL_NOT_FOUND, NULL, 0);
  }
  if (fseek(f, 0, SEEK_END) != 0) {
    fclose(f);
    return mw_eval_frame(MW_EVAL_IO, NULL, 0);
  }
  long n = ftell(f);
  if (n < 0) {
    fclose(f);
    return mw_eval_frame(MW_EVAL_IO, NULL, 0);
  }
  rewind(f);
  uint8_t *buf = (uint8_t *)malloc(n > 0 ? (size_t)n : 1);
  if (buf == NULL) {
    fclose(f);
    return mw_eval_frame(MW_EVAL_IO, NULL, 0);
  }
  size_t got = fread(buf, 1, (size_t)n, f);
  fclose(f);
  moonbit_bytes_t r =
    (got == (size_t)n) ? mw_eval_frame(MW_EVAL_OK, buf, (int32_t)n)
                       : mw_eval_frame(MW_EVAL_IO, NULL, 0);
  free(buf);
  return r;
}
