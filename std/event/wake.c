#include "wake.h"

#ifdef __APPLE__
#include <dispatch/dispatch.h>

static dispatch_source_t timer;
static inca_function *wake_host;

static void fire(void *context) {
  (void)context;
  inca_function *wake = wake_host;
  if (!wake) return;
  wake_host = NULL;
  ((void (*)(inca_function *))wake->call)(wake);
  INCA_RELEASE(wake);
}

void inca_event_wake_after(int64_t nanos, inca_function *wake) {
  if (!timer) {
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler_f(timer, fire);
    dispatch_resume(timer);
  }
  INCA_RETAIN(wake);
  inca_event_wake_never();
  wake_host = wake;
  dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, nanos), DISPATCH_TIME_FOREVER, 0);
}

void inca_event_wake_never(void) {
  inca_function *wake = wake_host;
  if (!wake) return;
  wake_host = NULL;
  dispatch_source_set_timer(timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
  INCA_RELEASE(wake);
}
#else
void inca_event_wake_after(int64_t nanos, inca_function *wake) { (void)nanos; (void)wake; }
void inca_event_wake_never(void) {}
#endif
