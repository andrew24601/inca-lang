// The parts of std/math that <tgmath.h> does not cover.
#include <stdint.h>
#include <math.h>

static inline int32_t inca_abs_int(int32_t x) { return x < 0 ? (int32_t)(0u - (uint32_t)x) : x; }
static inline int64_t inca_abs_long(int64_t x) { return x < 0 ? (int64_t)(0u - (uint64_t)x) : x; }
#define inca_abs(x) _Generic((x), int32_t: inca_abs_int, int64_t: inca_abs_long, float: fabsf, double: fabs)(x)
