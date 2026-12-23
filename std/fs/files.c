#if defined(__linux__)
#define _GNU_SOURCE
#endif
#include "files.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#if defined(__linux__)
#include <sys/syscall.h>
#endif

// The values of IoError.
enum {
  NOT_FOUND, PERMISSION_DENIED, ALREADY_EXISTS, IS_DIRECTORY, NOT_DIRECTORY, INVALID_PATH, INTERRUPTED, OTHER,
  UNSUPPORTED, INVALID_ARGUMENT, CLOSED, UNEXPECTED_EOF, WOULD_BLOCK
};
#define FAILED(error) (-1 - (error))

static _Thread_local int32_t status;
int32_t inca_fs_status(void) { return status; }
static void *nothing(int32_t why) {
  status = why;
  return NULL;
}

static int32_t failure(void) {
  switch (errno) {
    case ENOENT: return FAILED(NOT_FOUND);
    case EACCES: case EPERM: return FAILED(PERMISSION_DENIED);
    case EEXIST: return FAILED(ALREADY_EXISTS);
    case EISDIR: return FAILED(IS_DIRECTORY);
    case ENOTDIR: return FAILED(NOT_DIRECTORY);
    case EINVAL: case ENAMETOOLONG: case ELOOP: return FAILED(INVALID_PATH);
    case EINTR: return FAILED(INTERRUPTED);
    default: return FAILED(OTHER);
  }
}
// For an open file, an invalid argument is not about the path.
static int32_t file_failure(void) { return errno == EINVAL ? FAILED(INVALID_ARGUMENT) : errno == ELOOP ? FAILED(OTHER) : failure(); }

// ---- Open files ------------------------------------------------------------

int32_t inca_fs_open(const char *path, int32_t how) {
  static const int flags[] = {O_RDONLY, O_WRONLY | O_CREAT | O_TRUNC, O_WRONLY | O_CREAT | O_APPEND};
  int number = open(path, flags[how] | O_CLOEXEC, 0666);
  if (number < 0) return failure();
  struct stat info;
  if (how == 0 && (fstat(number, &info) != 0 || S_ISDIR(info.st_mode))) {
    close(number);
    return FAILED(IS_DIRECTORY);
  }
  return number;
}

// Closing is never tried again: a close that fails may already have released
// the number.
int32_t inca_fs_close(int32_t number) { return close(number) == 0 ? 0 : failure(); }

static ssize_t read_some(int number, void *to, size_t most) {
  ssize_t count;
  do count = read(number, to, most); while (count < 0 && errno == EINTR);
  return count;
}

static int32_t write_bytes(int number, const void *from, size_t length) {
  for (size_t done = 0; done < length;) {
    ssize_t count = write(number, (const char *)from + done, length - done);
    if (count < 0 && errno != EINTR) return failure();
    if (count > 0) done += (size_t)count;
  }
  return 0;
}

inca_array *inca_fs_read_chunk(int32_t number, int64_t most) {
  inca_array *data = inca_array_new(&inca_element_byte, (int32_t)most);
  ssize_t count = read_some(number, data->data, (size_t)most);
  if (count < 0) {
    INCA_RELEASE(data);
    return nothing(failure());
  }
  data->length = (int32_t)count;
  return data;
}
int32_t inca_fs_write_chunk(int32_t number, const inca_array *data) { return write_bytes(number, data->data, (size_t)data->length); }
int32_t inca_fs_write_line(int32_t number, const char *line) {
  int32_t result = write_bytes(number, line, (size_t)INCA_STRING_OF(line)->length);
  return result ? result : write_bytes(number, "\n", 1);
}

// ---- Whole files -----------------------------------------------------------

// Doubles the room when it runs out, so that a file may grow while it is read.
inca_array *inca_fs_read_all(const char *path) {
  int32_t number = inca_fs_open(path, 0);
  if (number < 0) return nothing(number);
  struct stat info;
  int64_t expected = fstat(number, &info) == 0 && S_ISREG(info.st_mode) ? (int64_t)info.st_size : 0;
  inca_array *data = inca_array_new(&inca_element_byte, expected < INT32_MAX ? (int32_t)expected + 1 : INT32_MAX);
  int32_t result = 0;
  for (;;) {
    if (data->length == data->capacity) {
      if (data->capacity == INT32_MAX) { result = FAILED(OTHER); break; }
      inca_array_reserve(data, data->capacity > INT32_MAX / 2 ? INT32_MAX : data->capacity < 2048 ? 4096 : data->capacity * 2);
    }
    ssize_t count = read_some(number, (char *)data->data + data->length, (size_t)(data->capacity - data->length));
    if (count < 0) result = failure();
    if (count <= 0) break;
    data->length += (int32_t)count;
  }
  close(number);
  if (result == 0) return data;
  INCA_RELEASE(data);
  return nothing(result);
}

inca_string *inca_fs_read_text(const char *path) {
  inca_array *data = inca_fs_read_all(path);
  if (!data) return NULL;
  inca_string *text = inca_text_sized(data->data, data->length);
  INCA_RELEASE(data);
  return text;
}

static int32_t put(const char *path, const void *from, int64_t length, bool append) {
  int32_t number = inca_fs_open(path, append ? 2 : 1);
  if (number < 0) return number;
  int32_t result = write_bytes(number, from, (size_t)length), closed = inca_fs_close(number);
  return result ? result : closed;
}
int32_t inca_fs_write_all(const char *path, const inca_array *data, bool append) { return put(path, data->data, data->length, append); }
int32_t inca_fs_write_text(const char *path, const char *content, bool append) {
  return put(path, content, INCA_STRING_OF(content)->length, append);
}

// ---- Directory entries -----------------------------------------------------

static _Thread_local struct stat seen;
int32_t inca_fs_look(const char *path) { return lstat(path, &seen) == 0 ? 0 : failure(); }
// The values of EntryKind.
int32_t inca_fs_kind(void) { return S_ISREG(seen.st_mode) ? 0 : S_ISDIR(seen.st_mode) ? 1 : S_ISLNK(seen.st_mode) ? 2 : 3; }
int64_t inca_fs_size(void) { return S_ISREG(seen.st_mode) ? (int64_t)seen.st_size : 0; }
int64_t inca_fs_modified(void) { return (int64_t)seen.st_mtime; }

int64_t inca_fs_directory_open(const char *path) {
  DIR *directory = opendir(path);
  if (!directory) status = failure();
  return (int64_t)(intptr_t)directory;
}
int32_t inca_fs_directory_status(void) { return status; }
const char *inca_fs_directory_next(int64_t directory) {
  for (;;) {
    errno = 0;
    struct dirent *entry = readdir((DIR *)(intptr_t)directory);
    if (!entry) return nothing(errno ? failure() : 0);
    if (strcmp(entry->d_name, ".") != 0 && strcmp(entry->d_name, "..") != 0) return entry->d_name;
  }
}
void inca_fs_directory_close(int64_t directory) { closedir((DIR *)(intptr_t)directory); }

int32_t inca_fs_mkdir(const char *path) { return mkdir(path, 0777) == 0 ? 0 : failure(); }
int32_t inca_fs_remove(const char *path) {
  struct stat info;
  if (lstat(path, &info) != 0) return failure();
  return (S_ISDIR(info.st_mode) ? rmdir(path) : unlink(path)) == 0 ? 0 : failure();
}
int32_t inca_fs_rename(const char *source, const char *destination) { return rename(source, destination) == 0 ? 0 : failure(); }

int32_t inca_fs_exchange(const char *first, const char *second) {
#if defined(__APPLE__)
  return renameatx_np(AT_FDCWD, first, AT_FDCWD, second, RENAME_SWAP) == 0 ? 0 : failure();
#elif defined(__linux__) && defined(SYS_renameat2)
  if (syscall(SYS_renameat2, AT_FDCWD, first, AT_FDCWD, second, 2 /* RENAME_EXCHANGE */) == 0) return 0;
  return errno == ENOSYS || errno == EINVAL || errno == EOPNOTSUPP ? FAILED(UNSUPPORTED) : failure();
#else
  (void)first, (void)second;
  return FAILED(UNSUPPORTED);
#endif
}

// Copies contents and permissions, never over something that exists.
int32_t inca_fs_copy(const char *source, const char *destination) {
  struct stat info;
  int32_t from = inca_fs_open(source, 0);
  if (from < 0) return from;
  int to = fstat(from, &info) == 0 ? open(destination, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0666) : -1;
  if (to < 0) {
    int32_t result = failure();
    close(from);
    return result;
  }
  char buffer[65536];
  int32_t result = 0;
  for (ssize_t count; result == 0 && (count = read_some(from, buffer, sizeof buffer)) != 0;) {
    result = count < 0 ? failure() : write_bytes(to, buffer, (size_t)count);
  }
  if (result == 0 && fchmod(to, info.st_mode & 07777) != 0) result = failure();
  close(from);
  if (close(to) != 0 && result == 0) result = failure();
  if (result != 0) unlink(destination);
  return result;
}

int32_t inca_fs_copy_permissions(const char *source, const char *destination) {
  struct stat info;
  return stat(source, &info) == 0 && chmod(destination, info.st_mode & 07777) == 0 ? 0 : failure();
}

// ---- Files with a position -------------------------------------------------

int32_t inca_file_open(const char *path, bool writable, bool create, int32_t lock, bool wait) {
#ifdef __EMSCRIPTEN__
  // flock() would claim to have locked the file, and does nothing.
  if (lock != 0) return FAILED(UNSUPPORTED);
#endif
  // Without O_NONBLOCK, opening a pipe would wait for its other end.
  int number = open(path, (writable ? O_RDWR : O_RDONLY) | (create ? O_CREAT : 0) | O_CLOEXEC | O_NONBLOCK, 0666);
  if (number < 0) return file_failure();
  int64_t length = inca_file_length(number);
  int32_t result = length < 0 ? (int32_t)length : 0;
  if (result == 0 && lock != 0 && flock(number, (lock == 2 ? LOCK_EX : LOCK_SH) | (wait ? 0 : LOCK_NB)) != 0) {
    result = errno == EWOULDBLOCK || errno == EAGAIN ? FAILED(WOULD_BLOCK) : file_failure();
  }
  if (result == 0) return number;
  close(number);
  return result;
}

int64_t inca_file_seek(int32_t number, int64_t position, bool from_here) {
  off_t result = lseek(number, (off_t)position, from_here ? SEEK_CUR : SEEK_SET);
  return result < 0 ? file_failure() : (int64_t)result;
}

int64_t inca_file_length(int32_t number) {
  struct stat info;
  if (fstat(number, &info) != 0) return file_failure();
  if (S_ISDIR(info.st_mode)) return FAILED(IS_DIRECTORY);
  return S_ISREG(info.st_mode) ? (int64_t)info.st_size : FAILED(UNSUPPORTED);
}

// The count may come from a damaged file, so room is made as data arrives.
inca_array *inca_file_read(int32_t number, int64_t count, bool exact) {
  if (count > INT32_MAX) {
    if (exact) return nothing(FAILED(INVALID_ARGUMENT));
    count = INT32_MAX;
  }
  inca_array *data = inca_array_new(&inca_element_byte, 0);
  int32_t result = 0;
  while (data->length < count) {
    int32_t chunk = count - data->length < 65536 ? (int32_t)(count - data->length) : 65536;
    if (data->capacity - data->length < chunk) {
      int64_t doubled = (int64_t)data->capacity * 2, needed = (int64_t)data->length + chunk;
      inca_array_reserve(data, (int32_t)(doubled > needed && doubled <= count ? doubled : needed));
    }
    ssize_t got = read(number, (char *)data->data + data->length, (size_t)chunk);
    if (got < 0) result = file_failure();
    else if (got == 0 && exact) result = FAILED(UNEXPECTED_EOF);
    if (got <= 0) break;
    data->length += (int32_t)got;
    if (!exact) break;
  }
  if (result == 0) return data;
  INCA_RELEASE(data);
  return nothing(result);
}

int32_t inca_file_write(int32_t number, const inca_array *data) {
  for (int32_t done = 0; done < data->length;) {
    ssize_t count = write(number, (const char *)data->data + done, (size_t)(data->length - done));
    if (count < 0) return file_failure();
    if (count == 0) return FAILED(OTHER);
    done += (int32_t)count;
  }
  return 0;
}
int32_t inca_file_truncate(int32_t number, int64_t length) { return ftruncate(number, (off_t)length) == 0 ? 0 : file_failure(); }
int32_t inca_file_flush(int32_t number) { return fsync(number) == 0 ? 0 : file_failure(); }
