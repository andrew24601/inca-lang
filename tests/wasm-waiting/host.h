#include "inca.h"
INCA_HOST_ASYNC(readFile) const char *host_read(const char *path);
INCA_HOST_ASYNC(pause) int32_t host_pause(int32_t millis);
INCA_HOST(note) void host_note(const char *text);
