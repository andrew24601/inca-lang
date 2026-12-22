#if defined(__linux__)
#define _GNU_SOURCE
#endif
#include "inca.h"
#include "zone.h"
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

// Returns the previous TZ, for `leave`.
static char *enter(const char *zone) {
  const char *before = getenv("TZ");
  char *saved = before ? strdup(before) : NULL;
  setenv("TZ", zone, 1);
  tzset();
  return saved;
}
static void leave(char *saved) {
  if (saved) setenv("TZ", saved, 1);
  else unsetenv("TZ");
  free(saved);
  tzset();
}

static struct tm local(const char *zone, int64_t epoch) {
  time_t time = (time_t)epoch;
  struct tm parts = {0};
  char *saved = enter(zone);
  if (!localtime_r(&time, &parts)) inca_panic("std/time", 0, "Failed to convert instant to local datetime");
  leave(saved);
  return parts;
}

int64_t inca_time_local_seconds(const char *zone, int64_t epoch) {
  return epoch + local(zone, epoch).tm_gmtoff;
}

bool inca_time_is_dst(const char *zone, int64_t epoch) { return local(zone, epoch).tm_isdst > 0; }

int64_t inca_time_epoch_seconds(const char *zone, int64_t seconds) {
  time_t time = (time_t)seconds;
  struct tm parts = {0};
  gmtime_r(&time, &parts);
  parts.tm_isdst = -1;
  // mktime fills these in, and some versions also read them.
  parts.tm_gmtoff = 0;
  parts.tm_zone = NULL;
  char *saved = enter(zone);
  time_t epoch = mktime(&parts);
  leave(saved);
  if (epoch != -1) return (int64_t)epoch;
  // macOS has no answer before December 1901. Zones were simple then: take the
  // offset near that moment, then the one at the moment this gives.
  int64_t guess = seconds - (inca_time_local_seconds(zone, seconds) - seconds);
  return seconds - (inca_time_local_seconds(zone, guess) - guess);
}

static bool found(const char *directory, const char *zone) {
  char path[PATH_MAX];
  struct stat info;
  return snprintf(path, sizeof path, "%s/%s", directory, zone) < (int)sizeof path && stat(path, &info) == 0 && S_ISREG(info.st_mode);
}

bool inca_time_zone_exists(const char *zone) {
  if (strcmp(zone, "UTC") == 0 || strcmp(zone, "Etc/UTC") == 0) return true;
  // Text from Inca may hold a zero, which would hide what follows it.
  if (!*zone || *zone == '/' || strstr(zone, "..")) return false;
  const char *directory = getenv("TZDIR");
  return (directory && *directory && found(directory, zone)) || found("/usr/share/zoneinfo", zone) ||
         found("/var/db/timezone/zoneinfo", zone);
}

const char *inca_time_system_zone(void) {
  static _Thread_local char path[PATH_MAX];
  const char *zone = getenv("TZ");
  if (zone) {
    if (*zone == ':') zone++;
    if (inca_time_zone_exists(zone)) return zone;
  }
  ssize_t length = readlink("/etc/localtime", path, sizeof path - 1);
  if (length > 0) {
    path[length] = 0;
    char *marker = strstr(path, "/zoneinfo/");
    if (marker && inca_time_zone_exists(marker + 10)) return marker + 10;
  }
#if defined(__linux__)
  FILE *file = fopen("/etc/timezone", "r");
  if (file) {
    bool read = fscanf(file, " %4000[^ \t\r\n]", path) == 1;
    fclose(file);
    if (read && inca_time_zone_exists(path)) return path;
  }
#endif
  return "UTC";
}
