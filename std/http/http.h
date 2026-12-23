#include "inca.h"
// A client is an NSURLSession, which keeps connections open for later requests.
int64_t inca_http_client_new(void);
void inca_http_client_free(int64_t client);

// Sends a request and waits for the response. `headers` has names and values in
// turn. The result is never 0, also when there was no response. It must be freed.
int64_t inca_http_perform(int64_t client, const char *method, const char *url, const inca_array *headers, const inca_array *body, double timeout, bool follow_redirects);
void inca_http_free(int64_t response);
// NULL if a response came. The other two are for when none did.
const char *inca_http_error_kind(int64_t response);
int64_t inca_http_error_code(int64_t response);
inca_string *inca_http_error_message(int64_t response);
int32_t inca_http_status(int64_t response);
// Names and values in turn.
inca_array *inca_http_headers(int64_t response);
inca_array *inca_http_body(int64_t response);

#ifdef __OBJC__
#import <Foundation/Foundation.h>
// Shared with websocket.m.
const char *inca_http_kind_of(NSError *error);
inca_string *inca_http_text(NSString *text);
inca_array *inca_http_bytes(NSData *data);
// Nil if the text is not UTF-8. It may contain zeros.
NSString *inca_http_string(const inca_string *text);
// NULL, or why the URL or a header cannot be used.
const char *inca_http_request(const char *url, const inca_array *headers, NSArray<NSString *> *schemes, NSMutableURLRequest **request);
#endif
