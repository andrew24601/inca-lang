#include <stdint.h>
// Each returns 0 on failure. The status is that of the last call: 0, or one
// more than the value of a ParsingError.
int64_t inca_parse_integer(const char *text, int32_t radix, int64_t least, int64_t most);
double inca_parse_double(const char *text, _Bool finite);
float inca_parse_float(const char *text, _Bool finite);
int32_t inca_parse_status(void);
