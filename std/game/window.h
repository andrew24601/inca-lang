#include "inca.h"
// An app with a window. Only for the main thread, except for what says
// otherwise.

// Has the surface of the screen that the mouse is on, even before it runs. If
// that failed, running it says why. `input` must outlive it.
int64_t inca_game_app_new(const char *title, bool windowed, int32_t width, int32_t height, int64_t input);
// Its surface, to release.
int64_t inca_game_app_surface(int64_t app);
// How many frames it drew during the last whole second. From any thread.
double inca_game_app_fps(int64_t app);

// Shows the window until something stops the app.
//
// `on_event` takes the kind of event, a number that event.inca knows, and then
// what that kind has: a key, a mouse button or a controller's slot; a position,
// or the size of the surface; how far something moved; and a controller's name.
bool inca_game_app_run(int64_t app, bool continuous, inca_function *on_event, inca_function *on_render, inca_function *drain_events);

// These are for the app that is running, if any. The first three are for any
// thread: have it handle events, draw a frame, and end.
void inca_game_app_wake(void);
void inca_game_app_render(void);
void inca_game_app_stop(void);
void inca_game_app_begin_pan(double x, double y);
void inca_game_app_update_pan(double x, double y);
// The pan goes on by itself for a while if it was fast enough.
void inca_game_app_end_pan(void);
void inca_game_app_cancel_pan(void);
void inca_game_app_cancel_pan_inertia(void);
