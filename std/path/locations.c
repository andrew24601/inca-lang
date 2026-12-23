#if defined(__linux__)
#define _GNU_SOURCE
#endif
#include "locations.h"
#include <errno.h>
#include <limits.h>
#include <pwd.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <TargetConditionals.h>
#define INCA_IOS TARGET_OS_IPHONE
#elif defined(__EMSCRIPTEN__)
#include <emscripten/em_js.h>
EM_JS_DEPS(inca_path, "$stringToUTF8,$lengthBytesUTF8");
// The JavaScript that loads the program stands for it. Returns the length.
EM_JS(int, inca_path_script, (char *path, int size), {
  if (typeof __filename != "string" || lengthBytesUTF8(__filename) >= size) return 0;
  return stringToUTF8(__filename, path, size);
});
#endif

static _Thread_local char found[PATH_MAX], message[PATH_MAX + 200];
const char *inca_path_problem(void) { return message; }

static const char *set(const char *value) { return value && *value ? value : NULL; }

const char *inca_path_home(void) {
  const char *home = set(getenv("HOME"));
  if (home) return home;
  static _Thread_local char names[4096];
  struct passwd entry, *result = NULL;
  if (getpwuid_r(getuid(), &entry, names, sizeof names, &result) != 0 || !result) return NULL;
  return set(entry.pw_dir);
}

const char *inca_path_temp(void) {
  const char *temp = set(getenv("TMPDIR"));
  return temp ? temp : "/tmp";
}

const char *inca_path_working(void) { return getcwd(found, sizeof found); }

const char *inca_path_executable(void) {
#if defined(__APPLE__)
  char path[PATH_MAX];
  uint32_t size = sizeof path;
  if (_NSGetExecutablePath(path, &size) != 0) return NULL;
  return realpath(path, found);
#elif defined(__EMSCRIPTEN__)
  return inca_path_script(found, sizeof found) ? found : NULL;
#else
  ssize_t length = readlink("/proc/self/exe", found, sizeof found - 1);
  if (length <= 0) return NULL;
  found[length] = 0;
  return found;
#endif
}

const char *inca_path_bundle_resources(void) {
#if INCA_IOS
  // Everything is in the bundle itself, "<name>.app".
  char *slash = inca_path_executable() ? strrchr(found, '/') : NULL;
  if (!slash) return NULL;
  *slash = 0;
  size_t length = strlen(found);
  return length > 4 && strcmp(found + length - 4, ".app") == 0 ? found : NULL;
#elif defined(__APPLE__)
  static const char inside[] = "/Contents/MacOS";
  char *slash = inca_path_executable() ? strrchr(found, '/') : NULL;
  if (!slash) return NULL;
  *slash = 0;
  size_t length = strlen(found), most = sizeof inside - 1;
  if (length <= most || strcmp(found + length - most, inside) != 0) return NULL;
  struct stat info;
  char *end = found + length - strlen("MacOS");
  snprintf(end, sizeof found - (size_t)(end - found), "Resources");
  if (stat(found, &info) == 0 && S_ISDIR(info.st_mode)) return found;
#endif
  return NULL;
}

const char *inca_path_bundle_identifier(void) {
#if defined(__APPLE__)
  if (!inca_path_bundle_resources()) return NULL;
  // Loaded here, so that other programs do without it.
  void *library = dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", RTLD_LAZY);
  if (!library) return NULL;
  __typeof__(CFBundleGetMainBundle) *main_bundle = (__typeof__(main_bundle))dlsym(library, "CFBundleGetMainBundle");
  __typeof__(CFBundleGetIdentifier) *identifier = (__typeof__(identifier))dlsym(library, "CFBundleGetIdentifier");
  __typeof__(CFStringGetCString) *characters = (__typeof__(characters))dlsym(library, "CFStringGetCString");
  CFBundleRef bundle = main_bundle && identifier && characters ? main_bundle() : NULL;
  CFStringRef text = bundle ? identifier(bundle) : NULL;
  if (text && characters(text, found, sizeof found, kCFStringEncodingUTF8)) return found;
#endif
  return NULL;
}

const char *inca_path_application_base(bool cache) {
#if !defined(__APPLE__)
  const char *given = set(getenv(cache ? "XDG_CACHE_HOME" : "XDG_DATA_HOME"));
  if (given && *given == '/') return given;
  const char *under = cache ? ".cache" : ".local/share";
#else
  const char *under = cache ? "Library/Caches" : "Library/Application Support";
#endif
  const char *home = inca_path_home();
  if (!home || snprintf(found, sizeof found, "%s/%s", home, under) >= (int)sizeof found) return NULL;
  return found;
}

bool inca_path_change(const char *path) {
  if (chdir(path) == 0) return true;
  snprintf(message, sizeof message, "Failed to change directory to %s: %s", path, strerror(errno));
  return false;
}

static bool ensure_one(const char *path) {
  struct stat info;
  if (mkdir(path, 0777) == 0) return true;
  int error = errno;
  if (stat(path, &info) == 0) {
    if (S_ISDIR(info.st_mode)) return true;
    snprintf(message, sizeof message, "%s exists but is not a directory", path);
  } else snprintf(message, sizeof message, "Failed to create directory %s: %s", path, strerror(error));
  return false;
}

bool inca_path_ensure(const char *path) {
  char part[PATH_MAX];
  size_t length = strlen(path);
  if (length >= sizeof part) return snprintf(message, sizeof message, "Directory path is too long"), false;
  for (size_t end = 1; end <= length; end++) {
    if (path[end] != '/' && end != length) continue;
    memcpy(part, path, end);
    part[end] = 0;
    if (!ensure_one(part)) return false;
  }
  return true;
}
