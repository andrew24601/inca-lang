#include <stdbool.h>
#include <stdint.h>
// Local seconds are what a clock in the zone shows, counted as if it were UTC.
// These set the TZ variable while they run, so they must not race with other
// uses of the environment.
int64_t inca_time_local_seconds(const char *zone, int64_t epoch);
int64_t inca_time_epoch_seconds(const char *zone, int64_t local);
bool inca_time_is_dst(const char *zone, int64_t epoch);
bool inca_time_zone_exists(const char *zone);
const char *inca_time_system_zone(void);
