#if defined(__linux__)
#define _GNU_SOURCE
#endif
#include "clock.h"
#include <errno.h>
#include <time.h>

static int64_t now(clockid_t clock) {
  struct timespec time;
  clock_gettime(clock, &time);
  return (int64_t)time.tv_sec * 1000000000 + time.tv_nsec;
}
int64_t inca_time_system(void) { return now(CLOCK_REALTIME); }
int64_t inca_time_monotonic(void) { return now(CLOCK_MONOTONIC); }

void inca_time_sleep(int64_t nanos) {
  if (nanos <= 0) return;
  struct timespec left = {.tv_sec = (time_t)(nanos / 1000000000), .tv_nsec = (long)(nanos % 1000000000)};
  while (nanosleep(&left, &left) != 0 && errno == EINTR) {}
}
