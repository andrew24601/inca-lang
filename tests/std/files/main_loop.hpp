#pragma once
#include <CoreFoundation/CoreFoundation.h>

namespace test_loop {
// Runs the main thread's loop as an app does, until `stop` or for ten seconds.
// Returns whether it was stopped.
inline bool run() { return CFRunLoopRunInMode(kCFRunLoopDefaultMode, 10.0, false) == kCFRunLoopRunStopped; }
inline void stop() { CFRunLoopStop(CFRunLoopGetMain()); }
}
