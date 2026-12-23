#include "inca.h"
// Opens a connection. 0 if the URL or a header cannot be used, and then
// inca_socket_problem says why, on the same thread.
int64_t inca_socket_new(const char *url, const inca_array *headers, double timeout, int32_t outbound_capacity, int32_t event_capacity);
const char *inca_socket_problem(void);
// Whether the problem was the URL, and not a header.
bool inca_socket_problem_is_url(void);
// Begins to connect. The main thread calls `arrived` from its event loop for
// each event, to take it. The loop runs until the last one is taken.
void inca_socket_start(int64_t socket, inca_function *arrived);
void inca_socket_free(int64_t socket);

// Any thread may call these. They return one of the following.
enum { INCA_SOCKET_DONE, INCA_SOCKET_CLOSED, INCA_SOCKET_CLOSING, INCA_SOCKET_FULL, INCA_SOCKET_BAD_TEXT };
int32_t inca_socket_send_text(int64_t socket, const char *text);
int32_t inca_socket_send_bytes(int64_t socket, const inca_array *bytes);
int32_t inca_socket_ping(int64_t socket);
int32_t inca_socket_close(int64_t socket, int32_t code, const char *reason);
int32_t inca_socket_state(int64_t socket);

// For the main thread: moves on to the next event and returns its kind. The
// others are about that event, until the next one.
enum { INCA_EVENT_OPEN, INCA_EVENT_TEXT, INCA_EVENT_BYTES, INCA_EVENT_WRITABLE, INCA_EVENT_CLOSE, INCA_EVENT_ERROR };
int32_t inca_socket_take(int64_t socket);
// What was received, the reason for closing, or the message of an error.
inca_string *inca_socket_event_text(int64_t socket);
inca_array *inca_socket_event_bytes(int64_t socket);
int64_t inca_socket_event_code(int64_t socket);
bool inca_socket_event_clean(int64_t socket);
const char *inca_socket_event_problem(int64_t socket);
// The program has dealt with an event. Goes on reading if it had stopped.
void inca_socket_handled(int64_t socket);
