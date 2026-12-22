#include "inca.h"
#include "numbers.h"
#include <ctype.h>
#include <errno.h>
#include <stdlib.h>

enum { OK, INVALID_FORMAT, OVERFLOWED, UNDERFLOWED, EMPTY_INPUT, INVALID_RADIX, NON_FINITE };
static _Thread_local int32_t status;
int32_t inca_parse_status(void) { return status; }

static int digit_value(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'z') return c - 'a' + 10;
  if (c >= 'A' && c <= 'Z') return c - 'A' + 10;
  return 36;
}

int64_t inca_parse_integer(const char *text, int32_t radix, int64_t least, int64_t most) {
  const char *end = text + INCA_STRING_OF(text)->length;
  if (radix < 2 || radix > 36) return status = INVALID_RADIX, 0;
  if (text == end) return status = EMPTY_INPUT, 0;
  bool negative = *text == '-';
  if (*text == '+' || *text == '-') text++;
  if (text == end) return status = INVALID_FORMAT, 0;
  uint64_t limit = negative ? 0 - (uint64_t)least : (uint64_t)most, value = 0;
  bool exceeded = false;
  // Bad digits are reported even after the number has become too large.
  for (; text < end; text++) {
    int digit = digit_value(*text);
    if (digit >= radix) return status = INVALID_FORMAT, 0;
    if (exceeded || value > (limit - (uint64_t)digit) / (uint64_t)radix || (uint64_t)digit > limit) exceeded = true;
    else value = value * (uint64_t)radix + (uint64_t)digit;
  }
  if (exceeded) return status = negative ? UNDERFLOWED : OVERFLOWED, 0;
  status = OK;
  return (int64_t)(negative ? 0 - value : value);
}

// What strtod accepts is the format, except that space around it is not.
static bool begins(const char *text) {
  int64_t length = INCA_STRING_OF(text)->length;
  if (length == 0) return status = EMPTY_INPUT, false;
  if (isspace((unsigned char)text[0]) || isspace((unsigned char)text[length - 1])) return status = INVALID_FORMAT, false;
  errno = 0;
  return true;
}
static bool ends(const char *text, const char *end, bool zero, bool wrong) {
  if (end == text || end != text + INCA_STRING_OF(text)->length) status = INVALID_FORMAT;
  else if (errno == ERANGE) status = zero ? UNDERFLOWED : OVERFLOWED;
  else status = wrong ? NON_FINITE : OK;
  return status == OK;
}

double inca_parse_double(const char *text, _Bool finite) {
  if (!begins(text)) return 0;
  char *end;
  double value = strtod(text, &end);
  return ends(text, end, value == 0, finite && !isfinite(value)) ? value : 0;
}
float inca_parse_float(const char *text, _Bool finite) {
  if (!begins(text)) return 0;
  char *end;
  float value = strtof(text, &end);
  return ends(text, end, value == 0, finite && !isfinite(value)) ? value : 0;
}
