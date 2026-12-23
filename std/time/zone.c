#if defined(__linux__)
#define _GNU_SOURCE
#endif
#include "inca.h"
#include "zone.h"
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#ifdef __EMSCRIPTEN__
#include <emscripten/em_js.h>

// There are no files with time zones here, and localtime() knows only the
// zone of the machine, but JavaScript knows them all.

// Local seconds of a moment, or NaN.
EM_JS_DEPS(inca_time, "$UTF8ToString,$stringToUTF8,$lengthBytesUTF8");
EM_JS(double, inca_time_js_local, (const char *zone, double epoch), {
  const cache = Module["incaZones"] ||= {};
  const name = UTF8ToString(zone);
  try {
    const format = cache[name] ||= new Intl.DateTimeFormat("en-US", {
      timeZone: name, calendar: "gregory", numberingSystem: "latn", hourCycle: "h23", era: "short", year: "numeric", month: "numeric", day: "numeric",
      hour: "numeric", minute: "numeric", second: "numeric",
    });
    const parts = {};
    for (const { type, value } of format.formatToParts(epoch * 1000)) parts[type] = value;
    const date = new Date(0);
    date.setUTCFullYear(parts.era == "BC" ? 1 - parts.year : +parts.year, parts.month - 1, +parts.day);
    date.setUTCHours(+parts.hour, +parts.minute, +parts.second);
    return date.getTime() / 1000;
  } catch { return NaN; }
});

// 1 or 0 as the zone's name says, or -1 if it has none.
EM_JS(int, inca_time_js_summer, (const char *zone, double epoch), {
  const cache = Module["incaZoneNames"] ||= {};
  const name = UTF8ToString(zone);
  const format = cache[name] ||= new Intl.DateTimeFormat("en-US", { timeZone: name, timeZoneName: "long" });
  const said = format.formatToParts(epoch * 1000).find((part) => part.type == "timeZoneName").value;
  return said.startsWith("GMT") ? -1 : +/Daylight|Summer|Irish Standard/.test(said);
});

EM_JS(bool, inca_time_js_exists, (const char *zone), {
  const name = UTF8ToString(zone);
  if (!/^[A-Za-z]/.test(name)) return false;
  try { return !!new Intl.DateTimeFormat("en-US", { timeZone: name }); } catch { return false; }
});

EM_JS(bool, inca_time_js_system, (char *zone, int size), {
  const name = new Intl.DateTimeFormat().resolvedOptions().timeZone;
  return !!name && lengthBytesUTF8(name) < size && stringToUTF8(name, zone, size) > 0;
});

int64_t inca_time_local_seconds(const char *zone, int64_t epoch) {
  double local = inca_time_js_local(zone, (double)epoch);
  if (isnan(local)) inca_panic("std/time", 0, "Failed to convert instant to local datetime");
  return (int64_t)local;
}

static int64_t offset(const char *zone, int64_t epoch) { return inca_time_local_seconds(zone, epoch) - epoch; }

bool inca_time_is_dst(const char *zone, int64_t epoch) {
  int named = inca_time_js_summer(zone, (double)epoch);
  if (named >= 0) return named;
  // Summer time is ahead of the time half a year away.
  const int64_t half = 182 * 86400;
  int64_t now = offset(zone, epoch);
  return now > offset(zone, epoch - half) && now > offset(zone, epoch + half);
}

int64_t inca_time_epoch_seconds(const char *zone, int64_t seconds) {
  // Around a change of the clocks, a day before and after have both offsets.
  int64_t before = seconds - offset(zone, seconds - 86400), after = seconds - offset(zone, seconds + 86400);
  // The first of two moments, and for one that was skipped, as if the clocks
  // had not changed yet.
  if (inca_time_local_seconds(zone, before) == seconds) return before;
  if (inca_time_local_seconds(zone, after) == seconds) return after;
  return before;
}

bool inca_time_zone_exists(const char *zone) { return inca_time_js_exists(zone); }

const char *inca_time_system_zone(void) {
  static char name[200];
  const char *given = getenv("TZ");
  if (given && inca_time_js_exists(*given == ':' ? given + 1 : given)) return *given == ':' ? given + 1 : given;
  return inca_time_js_system(name, sizeof name) ? name : "UTC";
}
#else

// C converts only in the zone that TZ names, which is the whole process's. One
// thread at a time changes it, and puts it back before another looks.
static pthread_mutex_t guard = PTHREAD_MUTEX_INITIALIZER;

// Returns the previous TZ, for `leave`. Nothing may panic in between.
static char *enter(const char *zone) {
  pthread_mutex_lock(&guard);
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
  pthread_mutex_unlock(&guard);
}

static struct tm local(const char *zone, int64_t epoch) {
  time_t time = (time_t)epoch;
  struct tm parts = {0};
  char *saved = enter(zone);
  bool converted = localtime_r(&time, &parts) != NULL;
  leave(saved);
  if (!converted) inca_panic("std/time", 0, "Failed to convert instant to local datetime");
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
  pthread_mutex_lock(&guard);
  const char *zone = getenv("TZ");
  bool given = zone && strlen(zone) < sizeof path;
  if (given) strcpy(path, zone);
  pthread_mutex_unlock(&guard);
  if (given) {
    zone = *path == ':' ? path + 1 : path;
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
#endif
