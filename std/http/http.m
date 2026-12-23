#include "http.h"
#include <objc/runtime.h>

// ---- Conversions ---

inca_string *inca_http_text(NSString *text) {
  NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
  return inca_text_sized(data.bytes, (int64_t)data.length);
}

// Data that does not fit in an array has been refused before.
inca_array *inca_http_bytes(NSData *data) {
  int32_t length = (int32_t)data.length;
  inca_array *array = inca_array_new(&inca_element_byte, length);
  if (length) memcpy(array->data, data.bytes, (size_t)length);
  array->length = length;
  return array;
}

NSString *inca_http_string(const inca_string *text) {
  return [[[NSString alloc] initWithBytes:text->bytes length:(NSUInteger)text->length encoding:NSUTF8StringEncoding] autorelease];
}

const char *inca_http_kind_of(NSError *error) {
  if (![error.domain isEqualToString:NSURLErrorDomain]) return "transport";
  switch (error.code) {
    case NSURLErrorBadURL:
    case NSURLErrorUnsupportedURL: return "invalid-url";
    case NSURLErrorTimedOut: return "timeout";
    case NSURLErrorCannotFindHost:
    case NSURLErrorDNSLookupFailed: return "dns";
    case NSURLErrorCannotConnectToHost: return "connect";
    case NSURLErrorSecureConnectionFailed:
    case NSURLErrorServerCertificateHasBadDate:
    case NSURLErrorServerCertificateUntrusted:
    case NSURLErrorServerCertificateHasUnknownRoot:
    case NSURLErrorServerCertificateNotYetValid:
    case NSURLErrorClientCertificateRejected:
    case NSURLErrorClientCertificateRequired: return "tls";
    default: return "transport";
  }
}

const char *inca_http_request(const char *url, const inca_array *headers, NSArray<NSString *> *schemes, NSMutableURLRequest **request) {
  NSString *text = inca_http_string(INCA_STRING_OF(url));
  NSURL *address = text ? [NSURL URLWithString:text] : nil;
  if (!address.scheme || !address.host.length) return "The URL is not valid";
  if (![schemes containsObject:address.scheme.lowercaseString]) return "The URL has a scheme that cannot be used here";
  *request = [NSMutableURLRequest requestWithURL:address];
  // Or else it would say the name of the program.
  [*request setValue:@"inca-http" forHTTPHeaderField:@"User-Agent"];
  NSMutableSet *seen = [NSMutableSet set];
  inca_string **values = headers->data;
  for (int32_t i = 0; i + 1 < headers->length; i += 2) {
    NSString *name = inca_http_string(values[i]), *value = inca_http_string(values[i + 1]);
    if (!value) return "The value of a header is not UTF-8";
    // The first one replaces what is set above.
    if ([seen containsObject:name.lowercaseString]) [*request addValue:value forHTTPHeaderField:name];
    else [*request setValue:value forHTTPHeaderField:name];
    [seen addObject:name.lowercaseString];
  }
  return NULL;
}

// ---- Clients ---

static char stay;

// One delegate serves all tasks of a client, so a task that must not follow
// redirects is marked.
@interface IncaHttpRedirects : NSObject <NSURLSessionTaskDelegate>
@end

@implementation IncaHttpRedirects
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))answer {
  (void)session; (void)response;
  answer(objc_getAssociatedObject(task, &stay) ? nil : request);
}
@end

int64_t inca_http_client_new(void) {
  @autoreleasepool {
    // It keeps nothing but connections from one request to the next.
    NSURLSessionConfiguration *settings = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    settings.HTTPCookieStorage = nil;
    settings.HTTPShouldSetCookies = NO;
    settings.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    settings.URLCache = nil;
    settings.URLCredentialStorage = nil;
    // The session keeps the delegate until it is invalidated.
    IncaHttpRedirects *redirects = [[[IncaHttpRedirects alloc] init] autorelease];
    return (int64_t)[[NSURLSession sessionWithConfiguration:settings delegate:redirects delegateQueue:nil] retain];
  }
}

void inca_http_client_free(int64_t client) {
  @autoreleasepool {
    NSURLSession *session = (NSURLSession *)client;
    [session invalidateAndCancel];
    [session release];
  }
}

// ---- Requests ---

typedef struct response {
  NSHTTPURLResponse *head;
  NSData *body;
  const char *kind;
  int64_t code;
  NSString *message;
} response;

static int64_t failed(response *result, const char *kind, int64_t code, NSString *message) {
  result->kind = kind;
  result->code = code;
  result->message = [message copy];
  return (int64_t)result;
}

int64_t inca_http_perform(int64_t client, const char *method, const char *url, const inca_array *headers, const inca_array *body, double timeout, bool follow_redirects) {
  @autoreleasepool {
    response *result = calloc(1, sizeof *result);
    if (!result) inca_panic("std/http", 0, "Out of memory");
    NSMutableURLRequest *request = nil;
    const char *refused = inca_http_request(url, headers, @[@"http", @"https"], &request);
    if (refused) return failed(result, request ? "invalid-request" : "invalid-url", 0, @(refused));
    request.HTTPMethod = @(method);
    request.timeoutInterval = timeout;
    if (body) request.HTTPBody = [NSData dataWithBytes:body->data length:(NSUInteger)body->length];

    __block NSData *data = nil;
    __block NSURLResponse *head = nil;
    __block NSError *error = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [(NSURLSession *)client dataTaskWithRequest:request completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
      data = [d retain];
      head = [r retain];
      error = [e retain];
      dispatch_semaphore_signal(done);
    }];
    if (!follow_redirects) objc_setAssociatedObject(task, &stay, @YES, OBJC_ASSOCIATION_RETAIN);
    [task resume];
    // The request's own limit is for the time between two packets. This one is
    // for all of it.
    bool late = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)));
    if (late) {
      [task cancel];
      dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    }
    dispatch_release(done);
    [data autorelease];
    [head autorelease];
    [error autorelease];

    if (late && error.code == NSURLErrorCancelled) return failed(result, "timeout", NSURLErrorTimedOut, @"The request timed out.");
    if (error) return failed(result, inca_http_kind_of(error), error.code, error.localizedDescription);
    if (![head isKindOfClass:[NSHTTPURLResponse class]]) return failed(result, "transport", 0, @"The response was not HTTP");
    if (data.length > INT32_MAX) return failed(result, "transport", 0, @"The response does not fit in an array");
    result->head = [(NSHTTPURLResponse *)head retain];
    result->body = [data retain];
    return (int64_t)result;
  }
}

void inca_http_free(int64_t handle) {
  response *result = (response *)handle;
  @autoreleasepool {
    [result->head release];
    [result->body release];
    [result->message release];
  }
  free(result);
}

const char *inca_http_error_kind(int64_t handle) { return ((response *)handle)->kind; }
int64_t inca_http_error_code(int64_t handle) { return ((response *)handle)->code; }
inca_string *inca_http_error_message(int64_t handle) {
  @autoreleasepool { return inca_http_text(((response *)handle)->message); }
}

int32_t inca_http_status(int64_t handle) { return (int32_t)((response *)handle)->head.statusCode; }

inca_array *inca_http_headers(int64_t handle) {
  @autoreleasepool {
    NSDictionary *fields = ((response *)handle)->head.allHeaderFields;
    inca_array *array = inca_array_new(&inca_element_string, (int32_t)fields.count * 2);
    // Foundation does not say in which order they came.
    for (NSString *name in [fields.allKeys sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)]) {
      inca_string *parts[] = {inca_http_text(name), inca_http_text([fields[name] description])};
      inca_array_push(array, &parts[0]);
      inca_array_push(array, &parts[1]);
    }
    return array;
  }
}

inca_array *inca_http_body(int64_t handle) {
  @autoreleasepool { return inca_http_bytes(((response *)handle)->body); }
}
