#include <inca.h>

// Of std/event. It puts off the wake that std/event asked for, and gives another.
void inca_event_wake_after(int64_t nanos, inca_function *wake);
