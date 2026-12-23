// A server for the tests of std/http, on threads of its own. See http_server.c
// for what it answers.
#include <stdint.h>
// Starts it if it does not run yet, and returns its port.
int32_t http_server_port(void);
// How many connections were made so far.
int32_t http_server_connections(void);
// The code of the last close frame that a client sent. Waits for it.
int32_t http_server_close_code(void);
