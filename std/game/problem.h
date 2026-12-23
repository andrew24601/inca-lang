#include "inca.h"
// Why this thread's last call that failed did so.
const char *inca_game_problem(void);
// Keeps such a message, and returns false.
__attribute__((format(printf, 1, 2))) bool inca_game_failed(const char *format, ...);
