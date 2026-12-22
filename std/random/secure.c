#if defined(__linux__)
#define _DEFAULT_SOURCE
#endif
#include "secure.h"
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int64_t inca_random_bits(int32_t bits) {
  uint64_t value;
#if defined(__APPLE__)
  arc4random_buf(&value, sizeof value);
#else
  if (getentropy(&value, sizeof value) != 0) {
    fputs("panic: failed to generate secure random bytes\n", stderr);
    abort();
  }
#endif
  return (int64_t)(value >> (64 - bits));
}
