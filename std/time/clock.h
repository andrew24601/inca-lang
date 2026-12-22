#include <stdint.h>
// Nanoseconds since 1970, and since some moment before the program started.
int64_t inca_time_system(void);
int64_t inca_time_monotonic(void);
void inca_time_sleep(int64_t nanos);
