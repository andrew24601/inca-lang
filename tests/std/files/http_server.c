#include "http_server.h"
#include <CommonCrypto/CommonDigest.h>
#include <arpa/inet.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <unistd.h>

static int32_t port;
static atomic_int connections, close_code;

typedef struct buffer { char *bytes; size_t length; } buffer;

static bool write_all(int to, const void *bytes, size_t length) {
  for (size_t done = 0; done < length;) {
    ssize_t n = write(to, (const char *)bytes + done, length - done);
    if (n <= 0) return false;
    done += (size_t)n;
  }
  return true;
}
static bool read_all(int from, void *bytes, size_t length) {
  for (size_t done = 0; done < length;) {
    ssize_t n = read(from, (char *)bytes + done, length - done);
    if (n <= 0) return false;
    done += (size_t)n;
  }
  return true;
}

static bool answer(int to, const char *status, const char *headers, const void *body, size_t length) {
  char head[600];
  int n = snprintf(head, sizeof head, "HTTP/1.1 %s\r\nContent-Length: %zu\r\n%s\r\n", status, length, headers);
  return write_all(to, head, (size_t)n) && write_all(to, body, length);
}
static bool answer_text(int to, const char *status, const char *headers, const char *text) { return answer(to, status, headers, text, strlen(text)); }

static bool frame(int to, int kind, const void *bytes, size_t length) {
  unsigned char head[10] = {(unsigned char)(0x80 | kind)};
  size_t size = 2;
  if (length < 126) head[1] = (unsigned char)length;
  else {
    int digits = length < 65536 ? 2 : 8;
    head[1] = digits == 2 ? 126 : 127;
    for (int i = 0; i < digits; i++) head[2 + i] = (unsigned char)((uint64_t)length >> 8 * (digits - 1 - i));
    size += (size_t)digits;
  }
  return write_all(to, head, size) && write_all(to, bytes, length);
}

// Sends back what it gets. Some texts are orders: "close", "vanish" and
// "count <n>", which sends the numbers below n and then closes. "garble" gets
// a text that is not UTF-8.
static void websocket(int client, const char *request) {
  char key[100] = "";
  const char *given = strcasestr(request, "Sec-WebSocket-Key: ");
  if (given) sscanf(given + 19, "%60s", key);
  strcat(key, "258EAFA5-E914-47DA-95CA-C5AB0DC85B11");
  unsigned char hash[CC_SHA1_DIGEST_LENGTH + 1] = {0};
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  CC_SHA1(key, (CC_LONG)strlen(key), hash);
#pragma clang diagnostic pop
  char accept[29] = "";
  for (int i = 0; i < 7; i++) {
    uint32_t bits = (uint32_t)hash[i * 3] << 16 | (uint32_t)hash[i * 3 + 1] << 8 | hash[i * 3 + 2];
    for (int k = 0; k < 4; k++) accept[i * 4 + k] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"[bits >> (18 - 6 * k) & 63];
  }
  accept[27] = '=';
  char head[200];
  int n = snprintf(head, sizeof head, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n", accept);
  if (!write_all(client, head, (size_t)n)) return;
  while (true) {
    unsigned char start[2], more[8], mask[4];
    if (!read_all(client, start, 2)) return;
    uint64_t length = start[1] & 127;
    if (length > 125) {
      size_t digits = length == 126 ? 2 : 8;
      if (!read_all(client, more, digits)) return;
      length = 0;
      for (size_t i = 0; i < digits; i++) length = length << 8 | more[i];
    }
    char *data = calloc(1, length + 1);
    if (!read_all(client, mask, 4) || !read_all(client, data, length)) { free(data); return; }
    for (uint64_t i = 0; i < length; i++) data[i] ^= (char)mask[i % 4];
    int kind = start[0] & 15, count = 0;
    bool more_to_do = true;
    if (kind == 8) {
      close_code = length >= 2 ? (unsigned char)data[0] << 8 | (unsigned char)data[1] : 1005;
      frame(client, 8, data, length);
      more_to_do = false;
    } else if (kind == 9) frame(client, 10, data, length);
    else if (kind == 1 && strcmp(data, "close") == 0) more_to_do = frame(client, 8, "\x0f\xa1so long", 9);
    else if (kind == 1 && strcmp(data, "vanish") == 0) more_to_do = false;
    else if (kind == 1 && strcmp(data, "garble") == 0) frame(client, 1, "\xff", 1);
    else if (kind == 1 && sscanf(data, "count %d", &count) == 1) {
      for (int i = 0; i < count; i++) { char text[12]; frame(client, 1, text, (size_t)snprintf(text, sizeof text, "%d", i)); }
      more_to_do = frame(client, 8, "\x03\xe8", 2);
    } else if (kind == 1 || kind == 2) frame(client, kind, data, length);
    free(data);
    if (!more_to_do) return;
  }
}

// Answers one request. False if the connection is to be closed.
static bool respond(int client, const char *path, const char *request, size_t length) {
  if (strcmp(path, "/hello") == 0) return answer_text(client, "200 OK", "Content-Type: text/plain\r\nX-Twice: a\r\nX-Twice: b\r\n", "hello\nworld\n");
  // The request itself, as it was received.
  if (strcmp(path, "/echo") == 0) return answer(client, "200 OK", "", request, length);
  if (strcmp(path, "/json") == 0) return answer_text(client, "201 Created", "Content-Type: application/json\r\n", "{\"n\": [1, 2]}");
  if (strcmp(path, "/moved") == 0) return answer_text(client, "302 Found", "Location: /hello\r\n", "elsewhere");
  if (strcmp(path, "/empty") == 0) return write_all(client, "HTTP/1.1 204 No Content\r\n\r\n", 27);
  if (strcmp(path, "/cookies") == 0) return answer_text(client, "200 OK", "Set-Cookie: a=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Path=/\r\nSet-Cookie: b=2\r\n", "");
  if (strcmp(path, "/bytes") == 0) {
    size_t size = 3000000;
    char *bytes = malloc(size);
    for (size_t i = 0; i < size; i++) bytes[i] = (char)i;
    bool sent = answer(client, "200 OK", "", bytes, size);
    free(bytes);
    return sent;
  }
  // Sends a little all the time, but never ends.
  if (strcmp(path, "/drip") == 0) {
    if (!write_all(client, "HTTP/1.1 200 OK\r\nContent-Length: 100000\r\n\r\n", 44)) return false;
    while (write_all(client, ".", 1)) usleep(20000);
    return false;
  }
  if (strcmp(path, "/silent") == 0) { char byte; while (read(client, &byte, 1) > 0) { } return false; }
  if (strcmp(path, "/vanish") == 0) return false;
  if (strcmp(path, "/socket") == 0) { websocket(client, request); return false; }
  return answer_text(client, "404 Not Found", "", "nothing here");
}

static void *serve(void *argument) {
  int client = (int)(intptr_t)argument;
  size_t room = 1 << 16, length = 0;
  char *request = calloc(1, room);
  while (true) {
    char *end = strstr(request, "\r\n\r\n");
    if (end) {
      size_t head = (size_t)(end - request) + 4, body = 0;
      const char *given = strcasestr(request, "Content-Length: ");
      if (given && given < end) body = strtoul(given + 16, NULL, 10);
      while (length < head + body && length < room - 1) {
        ssize_t n = read(client, request + length, room - 1 - length);
        if (n <= 0) break;
        length += (size_t)n;
      }
      char path[100] = "";
      sscanf(request, "%*s %99[^ ?]", path);
      if (!respond(client, path, request, length)) break;
      memset(request, 0, room);
      length = 0;
    }
    ssize_t n = read(client, request + length, room - 1 - length);
    if (n <= 0) break;
    length += (size_t)n;
  }
  free(request);
  close(client);
  return NULL;
}

static void start(void *(*run)(void *), int argument) {
  pthread_t thread;
  pthread_create(&thread, NULL, run, (void *)(intptr_t)argument);
  pthread_detach(thread);
}

static void *listen_for_clients(void *argument) {
  while (true) {
    int client = accept((int)(intptr_t)argument, NULL, NULL);
    if (client < 0) continue;
    connections++;
    start(serve, client);
  }
  return NULL;
}

int32_t http_server_port(void) {
  if (port) return port;
  signal(SIGPIPE, SIG_IGN);
  int server = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in address = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  socklen_t size = sizeof address;
  if (bind(server, (struct sockaddr *)&address, size) || listen(server, 50) || getsockname(server, (struct sockaddr *)&address, &size)) abort();
  port = ntohs(address.sin_port);
  start(listen_for_clients, server);
  return port;
}

int32_t http_server_connections(void) { return connections; }

int32_t http_server_close_code(void) {
  for (int i = 0; i < 500 && !close_code; i++) usleep(10000);
  return atomic_exchange(&close_code, 0);
}
