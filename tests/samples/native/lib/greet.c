#include "greet.h"
#include <stdio.h>

const char *greet(const char *name, int times) {
  static char text[64];
  snprintf(text, sizeof text, "hello %s x%d", name, times);
  return text;
}
const char *greet_lookup(const char *name) { return strcmp(name, "key") == 0 ? "value" : NULL; }
int64_t greet_sum(const inca_array *values) {
  int64_t total = 0;
  for (int32_t i = 0; i < values->length; i++) total += ((const int32_t *)values->data)[i];
  return total;
}
int32_t greet_twice(inca_function *f, int32_t x) {
  int32_t (*call)(inca_function *, int32_t) = (int32_t (*)(inca_function *, int32_t))f->call;
  return call(f, call(f, x));
}
