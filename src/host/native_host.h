// The few things the standard library cannot do quickly or precisely enough.
// Included as C++ when doof builds the compiler, and as C when it builds
// itself, so the work is done by the C functions in the first half.
#pragma once
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>

// Changes whenever the file does: size, inode, and both times to the
// nanosecond. Empty if there is no such file.
static inline const char *inca_host_stamp(const char *path) {
  static _Thread_local char stamp[160];
  struct stat info;
  if (stat(path, &info) != 0 || !S_ISREG(info.st_mode)) return "";
#if defined(__APPLE__)
  const struct timespec modified = info.st_mtimespec, changed = info.st_ctimespec;
#else
  const struct timespec modified = info.st_mtim, changed = info.st_ctim;
#endif
  snprintf(
      stamp, sizeof stamp, "%lld.%llu.%lld.%ld.%lld.%ld", (long long)info.st_size, (unsigned long long)info.st_ino,
      (long long)modified.tv_sec, modified.tv_nsec, (long long)changed.tv_sec, changed.tv_nsec);
  return stamp;
}

// 64-bit FNV-1a, finished with a mixing step.
static inline int64_t inca_host_hash(const char *text, size_t length) {
  uint64_t hash = 14695981039346656037ull;
  for (size_t i = 0; i < length; i++) hash = (hash ^ (unsigned char)text[i]) * 1099511628211ull;
  hash = (hash ^ (hash >> 32)) * 0xd6e8feb86659fd93ull;
  return (int64_t)(hash ^ (hash >> 32));
}

// The names in a directory, one per line, for the caller to free.
static inline char *inca_host_names(const char *path) {
  size_t used = 0, room = 4096;
  char *names = (char *)malloc(room);
  DIR *directory = opendir(path);
  struct dirent *entry;
  while (names && directory && (entry = readdir(directory))) {
    if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
    size_t length = strlen(entry->d_name);
    if (used + length + 2 > room) {
      room = (room + length) * 2;
      char *more = (char *)realloc(names, room);
      if (!more) break;
      names = more;
    }
    memcpy(names + used, entry->d_name, length);
    names[used + length] = '\n';
    used += length + 1;
  }
  if (directory) closedir(directory);
  if (!names) abort();
  names[used] = 0;
  return names;
}

// The one character that valid UTF-8 text holds.
static inline uint32_t inca_host_char(const char *text) {
  const unsigned char *bytes = (const unsigned char *)text;
  if (bytes[0] < 0x80) return bytes[0];
  int width = bytes[0] >= 0xF0 ? 4 : bytes[0] >= 0xE0 ? 3 : 2;
  uint32_t point = bytes[0] & (0xFFu >> (width + 1));
  for (int i = 1; i < width && bytes[i]; i++) point = point << 6 | (bytes[i] & 0x3Fu);
  return point;
}

// Where a symbolic link leads. Empty if it is none.
static inline const char *inca_host_link(const char *path) {
  static _Thread_local char target[4096];
  ssize_t length = readlink(path, target, sizeof target - 1);
  target[length < 0 ? 0 : length] = 0;
  return target;
}

// Replaces nothing but another link.
static inline bool inca_host_make_link(const char *target, const char *path) {
  if (*inca_host_link(path)) unlink(path);
  return symlink(target, path) == 0;
}

// These two return what went wrong, or "".
static inline const char *inca_host_copy(const char *from, const char *to) {
  char buffer[65536];
  struct stat info;
  int source = open(from, O_RDONLY | O_CLOEXEC), target = -1, error = 0;
  // A new file, as the old one may be a program that is running.
  if (source < 0 || fstat(source, &info) != 0 || (unlink(to) != 0 && errno != ENOENT) ||
      (target = open(to, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600)) < 0) error = errno;
  while (!error) {
    ssize_t count = read(source, buffer, sizeof buffer);
    if (count == 0) break;
    if (count < 0) error = errno == EINTR ? 0 : errno;
    for (ssize_t done = 0; done < count && !error;) {
      ssize_t written = write(target, buffer + done, (size_t)(count - done));
      if (written >= 0) done += written;
      else if (errno != EINTR) error = errno;
    }
  }
  if (!error && fchmod(target, info.st_mode & 0777) != 0) error = errno;
  if (source >= 0) close(source);
  if (target >= 0 && close(target) != 0 && !error) error = errno;
  return error ? strerror(error) : "";
}

static inline int inca_host_remove_one(const char *path, const struct stat *info, int kind, struct FTW *place) {
  (void)info, (void)kind, (void)place;
  return remove(path);
}
static inline const char *inca_host_remove(const char *path) {
  if (nftw(path, inca_host_remove_one, 16, FTW_DEPTH | FTW_PHYS) == 0 || errno == ENOENT) return "";
  return strerror(errno);
}

// Where the first byte is that is not part of valid UTF-8, or -1.
static inline int32_t inca_host_invalid(const char *text, size_t length) {
  const unsigned char *bytes = (const unsigned char *)text;
  size_t at = 0;
  while (at < length) {
    unsigned char first = bytes[at];
    if (first < 0x80) { at++; continue; }
    size_t width = first >= 0xF0 ? 4 : first >= 0xE0 ? 3 : 2;
    if (first < 0xC2 || first > 0xF4 || at + width > length) return (int32_t)at;
    for (size_t i = 1; i < width; i++) if ((bytes[at + i] & 0xC0) != 0x80) return (int32_t)at;
    // Spelled too long, half of a surrogate pair, or beyond U+10FFFF.
    if ((first == 0xE0 && bytes[at + 1] < 0xA0) || (first == 0xED && bytes[at + 1] > 0x9F) ||
        (first == 0xF0 && bytes[at + 1] < 0x90) || (first == 0xF4 && bytes[at + 1] > 0x8F)) return (int32_t)at;
    at += width;
  }
  return -1;
}

static inline void inca_host_complain(const char *text) {
  fflush(stdout);
  fprintf(stderr, "%s\n", text);
}

static inline void inca_quit(int32_t status) { exit(status); }

// Counts up from 0, whichever threads ask.
static int32_t inca_tickets;
static inline int32_t inca_next_ticket(void) { return __atomic_fetch_add(&inca_tickets, 1, __ATOMIC_RELAXED); }

static inline int32_t inca_processors(void) {
  long count = sysconf(_SC_NPROCESSORS_ONLN);
  return count < 1 ? 1 : (int32_t)count;
}

#ifdef __cplusplus
#include <iostream>
#include <string>
inline std::string inca_file_stamp(const std::string &path) { return inca_host_stamp(path.c_str()); }
inline std::string inca_link_target(const std::string &path) { return inca_host_link(path.c_str()); }
inline bool inca_make_link(const std::string &target, const std::string &path) { return inca_host_make_link(target.c_str(), path.c_str()); }
inline std::string inca_copy_file(const std::string &from, const std::string &to) { return inca_host_copy(from.c_str(), to.c_str()); }
inline std::string inca_remove_tree(const std::string &path) { return inca_host_remove(path.c_str()); }
inline int64_t inca_fingerprint(const std::string &text) { return inca_host_hash(text.data(), text.size()); }
inline std::string inca_list_names(const std::string &path) {
  char *names = inca_host_names(path.c_str());
  std::string result = names;
  free(names);
  return result;
}
inline int32_t inca_invalid_utf8(const std::string &text) { return inca_host_invalid(text.data(), text.size()); }
inline void inca_complain(const std::string &text) { std::cout.flush(); inca_host_complain(text.c_str()); }
inline char32_t inca_char_from_utf8(const std::string &text) { return inca_host_char(text.c_str()); }
#else
#include "inca.h"
static inline const char *inca_file_stamp(const char *path) { return inca_host_stamp(path); }
static inline const char *inca_link_target(const char *path) { return inca_host_link(path); }
static inline bool inca_make_link(const char *target, const char *path) { return inca_host_make_link(target, path); }
static inline const char *inca_copy_file(const char *from, const char *to) { return inca_host_copy(from, to); }
static inline const char *inca_remove_tree(const char *path) { return inca_host_remove(path); }
static inline int64_t inca_fingerprint(const char *text) { return inca_host_hash(text, (size_t)INCA_STRING_OF(text)->length); }
static inline inca_string *inca_list_names(const char *path) {
  char *names = inca_host_names(path);
  inca_string *result = inca_text_from(names);
  free(names);
  return result;
}
static inline int32_t inca_invalid_utf8(const char *text) { return inca_host_invalid(text, (size_t)INCA_STRING_OF(text)->length); }
static inline void inca_complain(const char *text) { inca_host_complain(text); }
static inline uint32_t inca_char_from_utf8(const char *text) { return inca_host_char(text); }
#endif
