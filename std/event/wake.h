#include "inca.h"
// Calls `wake` once on the main thread, from its run loop, after a time.
// Each call replaces the one before.
void inca_event_wake_after(int64_t nanos, inca_function *wake);
void inca_event_wake_never(void);
