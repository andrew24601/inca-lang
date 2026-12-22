#include "inca.h"
// A call that fails returns -1 minus the value of an IoError. One that returns
// a pointer returns NULL and leaves that number in inca_fs_status.
int32_t inca_fs_status(void);

// Open files.
int32_t inca_fs_open(const char *path, int32_t how);
int32_t inca_fs_close(int32_t number);
inca_array *inca_fs_read_chunk(int32_t number, int64_t most);
int32_t inca_fs_write_chunk(int32_t number, const inca_array *data);
int32_t inca_fs_write_line(int32_t number, const char *line);

// Whole files.
inca_array *inca_fs_read_all(const char *path);
inca_string *inca_fs_read_text(const char *path);
int32_t inca_fs_write_all(const char *path, const inca_array *data, bool append);
int32_t inca_fs_write_text(const char *path, const char *content, bool append);

// Directory entries.
int32_t inca_fs_look(const char *path);
int32_t inca_fs_kind(void);
int64_t inca_fs_size(void);
int64_t inca_fs_modified(void);
int64_t inca_fs_directory_open(const char *path);
const char *inca_fs_directory_next(int64_t directory);
int32_t inca_fs_directory_status(void);
void inca_fs_directory_close(int64_t directory);
int32_t inca_fs_mkdir(const char *path);
int32_t inca_fs_remove(const char *path);
int32_t inca_fs_rename(const char *source, const char *destination);
int32_t inca_fs_exchange(const char *first, const char *second);
int32_t inca_fs_copy(const char *source, const char *destination);
int32_t inca_fs_copy_permissions(const char *source, const char *destination);

// Files with a position. Lock: 0 none, 1 shared, 2 exclusive.
int32_t inca_file_open(const char *path, bool writable, bool create, int32_t lock, bool wait);
int64_t inca_file_seek(int32_t number, int64_t position, bool from_here);
int64_t inca_file_length(int32_t number);
inca_array *inca_file_read(int32_t number, int64_t count, bool exact);
int32_t inca_file_write(int32_t number, const inca_array *data);
int32_t inca_file_truncate(int32_t number, int64_t length);
int32_t inca_file_flush(int32_t number);
