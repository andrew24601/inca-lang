// Both C and C++, as doof runs the same tests.
#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>

// Runs the main thread's loop as an app does, until `main_loop_stop` or for ten
// seconds. Returns whether it was stopped.
static inline bool main_loop_run(void) { return CFRunLoopRunInMode(kCFRunLoopDefaultMode, 10.0, false) == kCFRunLoopRunStopped; }
static inline void main_loop_stop(void) { CFRunLoopStop(CFRunLoopGetMain()); }
