#include "websocket.h"
#include "http.h"

// As WebSocketState in websocket.inca.
enum { CONNECTING, OPEN, CLOSING, CLOSED, FAILED };

@interface IncaSocketEvent : NSObject {
 @public
  int32_t kind;
  NSString *text;
  NSData *bytes;
  int64_t code;
  bool clean;
  const char *problem;
}
@end

@implementation IncaSocketEvent
- (void)dealloc {
  [text release];
  [bytes release];
  [super dealloc];
}
@end

// Foundation calls it on a queue of its own, one call at a time, and the
// program from any thread. The session keeps it until it is invalidated.
@interface IncaSocket : NSObject <NSURLSessionWebSocketDelegate> {
 @public
  // Guards all but the last.
  NSLock *guard;
  NSURLSession *session;
  NSURLSessionWebSocketTask *task;
  NSMutableArray<IncaSocketEvent *> *events;
  double timeout;
  int32_t state, sending, most_sending;
  // Events that the program has not dealt with yet.
  int32_t waiting, most_waiting;
  bool receiving, paused;
  // What to close with once all is sent.
  NSInteger close_code;
  NSData *close_reason;
  int64_t handler;
  inca_function *arrived;
  // Of the main thread.
  IncaSocketEvent *current;
}
@end

@implementation IncaSocket

- (void)dealloc {
  [guard release];
  [session release];
  [task release];
  [events release];
  [close_reason release];
  [current release];
  [super dealloc];
}

// The methods from here on are called with the guard locked.

- (bool)over { return state == CLOSED || state == FAILED; }

- (void)tell:(int32_t)kind text:(NSString *)text bytes:(NSData *)bytes code:(int64_t)code clean:(bool)clean problem:(const char *)name {
  IncaSocketEvent *event = [[[IncaSocketEvent alloc] init] autorelease];
  event->kind = kind;
  event->text = [text copy];
  event->bytes = [bytes retain];
  event->code = code;
  event->clean = clean;
  event->problem = name;
  [events addObject:event];
  waiting++;
  inca_main_post(handler, arrived);
}

- (void)endWithCode:(int64_t)code reason:(NSString *)reason clean:(bool)clean {
  if ([self over]) return;
  state = CLOSED;
  [self tell:INCA_EVENT_CLOSE text:reason bytes:nil code:code clean:clean problem:NULL];
  [session finishTasksAndInvalidate];
}

- (void)failWithCode:(int64_t)code message:(NSString *)message kind:(const char *)kind {
  if ([self over]) return;
  state = FAILED;
  [self tell:INCA_EVENT_ERROR text:message bytes:nil code:code clean:false problem:kind];
  [session invalidateAndCancel];
}

- (void)closeNow {
  if (state != CLOSING) return;
  NSString *reason = [[[NSString alloc] initWithData:close_reason encoding:NSUTF8StringEncoding] autorelease];
  // Foundation does not call back about a close that began here.
  [task cancelWithCloseCode:(NSURLSessionWebSocketCloseCode)close_code reason:close_reason];
  [self endWithCode:close_code reason:reason clean:true];
}

- (void)receive {
  if (receiving || paused || [self over]) return;
  if (waiting >= most_waiting) { paused = true; return; }
  receiving = true;
  [task receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
    [self received:message error:error];
  }];
}

// The methods from here on lock the guard.

- (void)received:(NSURLSessionWebSocketMessage *)message error:(NSError *)error {
  [guard lock];
  receiving = false;
  // After an error, Foundation says below how the connection ended.
  if (!error && ![self over]) {
    if (message.type == NSURLSessionWebSocketMessageTypeString) [self tell:INCA_EVENT_TEXT text:message.string bytes:nil code:0 clean:true problem:NULL];
    else [self tell:INCA_EVENT_BYTES text:nil bytes:message.data code:0 clean:true problem:NULL];
    [self receive];
  }
  [guard unlock];
}

- (void)sentWithError:(NSError *)error {
  [guard lock];
  sending--;
  if (!sending && state == CLOSING) [self closeNow];
  else if (!sending && !error && state == OPEN) [self tell:INCA_EVENT_WRITABLE text:nil bytes:nil code:0 clean:true problem:NULL];
  [guard unlock];
}

- (int32_t)send:(NSURLSessionWebSocketMessage *)message {
  [guard lock];
  int32_t result = [self over] ? INCA_SOCKET_CLOSED : state == CLOSING ? INCA_SOCKET_CLOSING : sending >= most_sending ? INCA_SOCKET_FULL : INCA_SOCKET_DONE;
  if (result == INCA_SOCKET_DONE) {
    sending++;
    [task sendMessage:message completionHandler:^(NSError *error) { [self sentWithError:error]; }];
  }
  [guard unlock];
  return result;
}

- (void)URLSession:(NSURLSession *)from webSocketTask:(NSURLSessionWebSocketTask *)which didOpenWithProtocol:(NSString *)protocol {
  (void)from; (void)which; (void)protocol;
  [guard lock];
  if (state == CONNECTING) {
    state = OPEN;
    [self tell:INCA_EVENT_OPEN text:nil bytes:nil code:0 clean:true problem:NULL];
    [self receive];
  }
  [guard unlock];
}

- (void)URLSession:(NSURLSession *)from webSocketTask:(NSURLSessionWebSocketTask *)which didCloseWithCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason {
  (void)from; (void)which;
  [guard lock];
  NSString *text = [[[NSString alloc] initWithData:reason ?: [NSData data] encoding:NSUTF8StringEncoding] autorelease];
  // 1005 says that the other side gave no code.
  [self endWithCode:code ? code : 1005 reason:text clean:true];
  [guard unlock];
}

- (void)URLSession:(NSURLSession *)from task:(NSURLSessionTask *)which didCompleteWithError:(NSError *)error {
  (void)from;
  [guard lock];
  NSInteger status = [which.response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)which.response).statusCode : 0;
  if (state == CONNECTING && status) [self failWithCode:error.code message:[NSString stringWithFormat:@"The server answered with status %ld instead of a WebSocket", (long)status] kind:"transport"];
  else if (error) [self failWithCode:error.code message:error.localizedDescription kind:inca_http_kind_of(error)];
  else [self endWithCode:1006 reason:@"" clean:false];
  [guard unlock];
}

@end

static _Thread_local const char *refused;
static _Thread_local bool refused_url;
const char *inca_socket_problem(void) { return refused; }
bool inca_socket_problem_is_url(void) { return refused_url; }

int64_t inca_socket_new(const char *url, const inca_array *headers, double timeout, int32_t outbound_capacity, int32_t event_capacity) {
  @autoreleasepool {
    NSMutableURLRequest *request = nil;
    refused = inca_http_request(url, headers, @[@"ws", @"wss"], &request);
    refused_url = !request;
    if (refused) return 0;
    // Foundation's limits would also end a connection that has long been open.
    const NSTimeInterval forever = 100 * 365 * 86400.0;
    request.timeoutInterval = forever;
    NSURLSessionConfiguration *settings = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    settings.HTTPCookieStorage = nil;
    settings.HTTPShouldSetCookies = NO;
    settings.URLCredentialStorage = nil;
    settings.timeoutIntervalForRequest = forever;
    settings.timeoutIntervalForResource = forever;
    NSOperationQueue *queue = [[[NSOperationQueue alloc] init] autorelease];
    queue.maxConcurrentOperationCount = 1;

    IncaSocket *socket = [[IncaSocket alloc] init];
    socket->guard = [[NSLock alloc] init];
    socket->events = [[NSMutableArray alloc] init];
    socket->timeout = timeout;
    socket->most_sending = outbound_capacity;
    socket->most_waiting = event_capacity;
    socket->session = [[NSURLSession sessionWithConfiguration:settings delegate:socket delegateQueue:queue] retain];
    socket->task = [[socket->session webSocketTaskWithRequest:request] retain];
    // Not only 1 MB, but what an array can hold.
    socket->task.maximumMessageSize = INT32_MAX;
    return (int64_t)socket;
  }
}

// What is posted is itself the function to call.
static void call_posted(inca_function *self, inca_object *posted) {
  (void)self;
  inca_function *function = (inca_function *)posted;
  ((void (*)(inca_function *))function->call)(function);
}
static inca_function caller = {{&inca_function_type, INCA_IMMORTAL}, (void (*)(void))call_posted};

void inca_socket_start(int64_t handle, inca_function *arrived) {
  @autoreleasepool {
    IncaSocket *socket = (IncaSocket *)handle;
    socket->handler = inca_main_keep(&caller);
    socket->arrived = arrived;
    INCA_RETAIN_PRESENT(arrived);
    inca_main_outside(1);
    [socket->task resume];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(socket->timeout * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
      [socket->guard lock];
      if (socket->state == CONNECTING) [socket failWithCode:NSURLErrorTimedOut message:@"The connection timed out." kind:"timeout"];
      [socket->guard unlock];
    });
  }
}

void inca_socket_free(int64_t handle) {
  @autoreleasepool {
    IncaSocket *socket = (IncaSocket *)handle;
    [socket->session invalidateAndCancel];
    [socket release];
  }
}

int32_t inca_socket_send_text(int64_t handle, const char *text) {
  @autoreleasepool {
    NSString *string = inca_http_string(INCA_STRING_OF(text));
    if (!string) return INCA_SOCKET_BAD_TEXT;
    return [(IncaSocket *)handle send:[[[NSURLSessionWebSocketMessage alloc] initWithString:string] autorelease]];
  }
}

int32_t inca_socket_send_bytes(int64_t handle, const inca_array *bytes) {
  @autoreleasepool {
    NSData *data = [NSData dataWithBytes:bytes->data length:(NSUInteger)bytes->length];
    return [(IncaSocket *)handle send:[[[NSURLSessionWebSocketMessage alloc] initWithData:data] autorelease]];
  }
}

int32_t inca_socket_ping(int64_t handle) {
  @autoreleasepool {
    IncaSocket *socket = (IncaSocket *)handle;
    [socket->guard lock];
    int32_t result = [socket over] ? INCA_SOCKET_CLOSED : socket->state == CLOSING ? INCA_SOCKET_CLOSING : INCA_SOCKET_DONE;
    // If no pong comes, the connection is lost, and that is told as such.
    if (result == INCA_SOCKET_DONE) [socket->task sendPingWithPongReceiveHandler:^(NSError *error) { (void)error; }];
    [socket->guard unlock];
    return result;
  }
}

int32_t inca_socket_close(int64_t handle, int32_t code, const char *reason) {
  @autoreleasepool {
    const inca_string *text = INCA_STRING_OF(reason);
    if (!inca_http_string(text)) return INCA_SOCKET_BAD_TEXT;
    IncaSocket *socket = (IncaSocket *)handle;
    [socket->guard lock];
    int32_t result = [socket over] ? INCA_SOCKET_CLOSED : socket->state == CLOSING ? INCA_SOCKET_CLOSING : INCA_SOCKET_DONE;
    if (result == INCA_SOCKET_DONE) {
      socket->state = CLOSING;
      socket->close_code = code;
      socket->close_reason = [[NSData alloc] initWithBytes:text->bytes length:(NSUInteger)text->length];
      if (!socket->sending) [socket closeNow];
      // Closing now would lose what is still being sent. But the other side may
      // never read it.
      else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(socket->timeout * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        [socket->guard lock];
        [socket closeNow];
        [socket->guard unlock];
      });
    }
    [socket->guard unlock];
    return result;
  }
}

int32_t inca_socket_state(int64_t handle) {
  IncaSocket *socket = (IncaSocket *)handle;
  [socket->guard lock];
  int32_t state = socket->state;
  [socket->guard unlock];
  return state;
}

int32_t inca_socket_take(int64_t handle) {
  @autoreleasepool {
    IncaSocket *socket = (IncaSocket *)handle;
    [socket->guard lock];
    [socket->current release];
    socket->current = [socket->events.firstObject retain];
    [socket->events removeObjectAtIndex:0];
    [socket->guard unlock];
    int32_t kind = socket->current->kind;
    if (kind == INCA_EVENT_CLOSE || kind == INCA_EVENT_ERROR) {
      // Nothing is posted after these.
      INCA_RELEASE_PRESENT(socket->arrived);
      inca_main_drop(socket->handler);
      inca_main_outside(-1);
    }
    return kind;
  }
}

inca_string *inca_socket_event_text(int64_t handle) {
  @autoreleasepool { return inca_http_text(((IncaSocket *)handle)->current->text); }
}
inca_array *inca_socket_event_bytes(int64_t handle) {
  @autoreleasepool { return inca_http_bytes(((IncaSocket *)handle)->current->bytes); }
}
int64_t inca_socket_event_code(int64_t handle) { return ((IncaSocket *)handle)->current->code; }
bool inca_socket_event_clean(int64_t handle) { return ((IncaSocket *)handle)->current->clean; }
const char *inca_socket_event_problem(int64_t handle) { return ((IncaSocket *)handle)->current->problem; }

void inca_socket_handled(int64_t handle) {
  @autoreleasepool {
    IncaSocket *socket = (IncaSocket *)handle;
    [socket->guard lock];
    socket->waiting--;
    if (socket->paused && socket->waiting <= socket->most_waiting / 2) {
      socket->paused = false;
      [socket receive];
    }
    [socket->guard unlock];
  }
}
