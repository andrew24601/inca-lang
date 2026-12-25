import { Assert } from "std/assert"
import { BlobBuilder, BlobReader } from "std/blob"
import { drainMainEventLoop, runMainEventLoop } from "std/event"
import {
  Cookie, HttpClient, HttpError, HttpHeader, HttpRequest, HttpResponse, SetCookie, WebSocketBinary, WebSocketClose, WebSocketConnection,
  WebSocketError, WebSocketEvent, WebSocketOpen, WebSocketOptions, WebSocketState, WebSocketText, WebSocketWritable, connectWebSocket,
  cookieValue, createClient, get, parseCookieHeader, parseSetCookieHeader, postJsonValue, renderCookieHeader, renderSetCookieHeader, send,
} from "std/http"
import { Duration, MonotonicInstant, Thread } from "std/time"

import function port(): int from "./http_server.h" as http_server_port
import function connections(): int from "./http_server.h" as http_server_connections
import function closeCode(): int from "./http_server.h" as http_server_close_code

// The tests of cookies are doof's own. The others talk to a server in this program.

export function testParseCookieHeaderKeepsOrderAndDuplicates(): none {
  cookies := parseCookieHeader("session=abc; theme=dark; session=override")

  Assert.equal(cookies.length, 3)
  Assert.equal(cookies[0].name, "session")
  Assert.equal(cookies[0].value, "abc")
  Assert.equal(cookies[1].name, "theme")
  Assert.equal(cookies[1].value, "dark")
  Assert.equal(cookies[2].name, "session")
  Assert.equal(cookies[2].value, "override")
}

export function testParseCookieHeaderIsLenient(): none {
  cookies := parseCookieHeader(" ; missing ; =empty-name ; a=1 ; b = two = three ; c= ")

  Assert.equal(cookies.length, 3)
  Assert.equal(cookies[0].name, "a")
  Assert.equal(cookies[0].value, "1")
  Assert.equal(cookies[1].name, "b")
  Assert.equal(cookies[1].value, "two = three")
  Assert.equal(cookies[2].name, "c")
  Assert.equal(cookies[2].value, "")
}

export function testRenderCookieHeaderSkipsEmptyNames(): none {
  rendered := renderCookieHeader(readonly [
    Cookie { name: "session", value: "abc" },
    Cookie { name: "", value: "ignored" },
    Cookie { name: "theme", value: "dark" },
  ])

  Assert.equal(rendered, "session=abc; theme=dark")
}

export function testCookieValueReturnsFirstMatch(): none {
  cookies := readonly [
    Cookie { name: "session", value: "first" },
    Cookie { name: "theme", value: "dark" },
    Cookie { name: "session", value: "second" },
  ]

  Assert.equal(cookieValue(cookies, "session"), "first")
  Assert.equal(cookieValue(cookies, "missing"), none)
}

export function testParseSetCookieHeaderWithCommonAttributes(): none {
  cookie := parseSetCookieHeader(
    "sid=abc; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Max-Age=3600; Domain=example.com; Path=/; SameSite=Lax; Secure; HttpOnly",
  )!

  Assert.equal(cookie.name, "sid")
  Assert.equal(cookie.value, "abc")
  Assert.equal(cookie.expires, "Wed, 21 Oct 2026 07:28:00 GMT")
  Assert.equal(cookie.maxAge, "3600")
  Assert.equal(cookie.domain, "example.com")
  Assert.equal(cookie.path, "/")
  Assert.equal(cookie.sameSite, "Lax")
  Assert.isTrue(cookie.secure)
  Assert.isTrue(cookie.httpOnly)
}

export function testParseSetCookieHeaderAttributesAreCaseInsensitive(): none {
  cookie := parseSetCookieHeader(
    "sid=abc; expires=soon; max-age=10; DOMAIN=example.com; path=/app; samesite=Strict; secure; HTTPONLY",
  )!

  Assert.equal(cookie.expires, "soon")
  Assert.equal(cookie.maxAge, "10")
  Assert.equal(cookie.domain, "example.com")
  Assert.equal(cookie.path, "/app")
  Assert.equal(cookie.sameSite, "Strict")
  Assert.isTrue(cookie.secure)
  Assert.isTrue(cookie.httpOnly)
}

export function testParseSetCookieHeaderIgnoresUnknownAttributes(): none {
  cookie := parseSetCookieHeader("sid=abc; Priority=High; Partitioned; Path=/")!

  Assert.equal(cookie.name, "sid")
  Assert.equal(cookie.value, "abc")
  Assert.equal(cookie.path, "/")
  Assert.isFalse(cookie.secure)
  Assert.isFalse(cookie.httpOnly)
}

export function testParseSetCookieHeaderRejectsInvalidRequiredPair(): none {
  Assert.equal(parseSetCookieHeader(""), none)
  Assert.equal(parseSetCookieHeader("Secure; Path=/"), none)
  Assert.equal(parseSetCookieHeader("=abc; Path=/"), none)
}

export function testRenderSetCookieHeaderUsesStableAttributeOrder(): none {
  rendered := renderSetCookieHeader(SetCookie {
    name: "sid",
    value: "abc",
    domain: "example.com",
    path: "/",
    expires: "Wed, 21 Oct 2026 07:28:00 GMT",
    maxAge: "3600",
    secure: true,
    httpOnly: true,
    sameSite: "Lax",
  })

  Assert.equal(
    rendered,
    "sid=abc; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Max-Age=3600; Domain=example.com; Path=/; SameSite=Lax; Secure; HttpOnly",
  )
}

function at(path: string): string => "http://127.0.0.1:${port()}${path}"

function bytes(text: string): readonly byte[] {
  builder := BlobBuilder()
  builder.writeString(text)
  return builder.build()
}

function kindOf(result: Result<HttpResponse, HttpError>): string => case result {
  s: Success -> "status ${s.value.status}",
  f: Failure -> f.error.kind
}

function kindOfDone(result: Result<none, HttpError>): string => case result {
  _: Success -> "done",
  f: Failure -> f.error.kind
}

export function testGetReadsTheResponse(): none {
  response := get(createClient(), at("/hello"))!
  Assert.equal(response.status, 200)
  Assert.equal(response.statusText, "OK")
  Assert.isTrue(response.ok())
  Assert.equal(response.header("content-TYPE"), "text/plain")
  Assert.equal(response.header("X-Twice"), "a, b")
  Assert.equal(response.header("X-None"), none)
  Assert.equal(response.getText(), "hello\nworld\n")
  Assert.equal(response.getBlob().length, 12)
  let lines: string[] = []
  for line of response.getLineStream() { lines.push(line) }
  Assert.equal(lines.length, 2)
  Assert.equal(lines[1], "world")
}

export function testAStatusIsNotAFailure(): none {
  client := createClient()
  response := get(client, at("/nothing"))!
  Assert.equal(response.status, 404)
  Assert.equal(response.statusText, "Not Found")
  Assert.isFalse(response.ok())
  Assert.equal(response.getText(), "nothing here")
  empty := get(client, at("/empty"))!
  Assert.equal(empty.status, 204)
  Assert.equal(empty.body.length, 0)
}

export function testSendPassesEverythingOn(): none {
  sent := send(createClient(), HttpRequest {
    method: "PATCH",
    url: at("/echo?q=1&r=%20"),
    headers: [HttpHeader { name: "X-One", value: "eins: 1" }, HttpHeader { name: "x-two", value: "a" }, HttpHeader { name: "X-Two", value: "b" }, HttpHeader { name: "User-Agent", value: "me" }],
    body: bytes("the body"),
  })!.getText()
  Assert.stringContains(sent, "PATCH /echo?q=1&r=%20 HTTP/1.1\r\n")
  Assert.stringContains(sent, "X-One: eins: 1\r\n")
  Assert.stringContains(sent.toLowerCase(), "x-two: a,b\r\n")
  Assert.stringContains(sent, "User-Agent: me\r\n")
  Assert.stringContains(sent, "Content-Length: 8\r\n")
  Assert.isTrue(sent.endsWith("\r\n\r\nthe body"))
  plain := get(createClient(), at("/echo"))!.getText()
  Assert.stringContains(plain, "User-Agent: inca-http\r\n")
  Assert.isFalse(plain.contains("Cookie:"))
}

export function testJsonBothWays(): none {
  client := createClient()
  body: SerialObject := { name: "Zoë" }
  sent := postJsonValue(client, at("/echo"), body)!.getText()
  Assert.stringContains(sent, "POST /echo ")
  Assert.stringContains(sent, "Content-Type: application/json\r\n")
  Assert.isTrue(sent.endsWith("{\"name\":\"Zoë\"}"))
  response := get(client, at("/json"))!
  Assert.equal(response.status, 201)
  object := response.getJsonValue()! as SerialObject else { Assert.fail("expected an object"); return }
  Assert.isTrue(object.has("n"))
  case get(client, at("/hello"))!.getJsonValue() {
    _: Success -> Assert.fail("expected no JSON"),
    _: Failure -> {}
  }
}

export function testRedirects(): none {
  client := createClient()
  Assert.equal(get(client, at("/moved"))!.getText(), "hello\nworld\n")
  stayed := send(client, HttpRequest { method: "GET", url: at("/moved"), followRedirects: false })!
  Assert.equal(stayed.status, 302)
  Assert.equal(stayed.header("location"), "/hello")
  Assert.equal(stayed.getText(), "elsewhere")
}

export function testEachCookieHasItsOwnHeader(): none {
  client := createClient()
  response := get(client, at("/cookies"))!
  cookies := response.headers.filter((header): bool => header.name == "Set-Cookie")
  Assert.equal(cookies.length, 2)
  Assert.equal(parseSetCookieHeader(cookies[0].value)!.expires, "Wed, 21 Oct 2026 07:28:00 GMT")
  Assert.equal(cookies[1].value, "b=2")
  // The client does not keep them.
  Assert.isFalse(get(client, at("/echo"))!.getText().contains("Cookie:"))
}

export function testALargeBody(): none {
  body := get(createClient(), at("/bytes"))!.body
  Assert.equal(body.length, 3000000)
  Assert.equal(int(body[2999999]), 2999999 % 256)
}

export function testAClientReusesItsConnection(): none {
  client := createClient()
  before := connections()
  // Foundation can give the response just before the connection is free again,
  // and then the next request opens another. Without reuse there would be 50.
  for _ of 0..<50 { _ := get(client, at("/hello"))! }
  Assert.isTrue(connections() - before < 50)
}

export function testRequestsSideBySide(): none {
  client := createClient()
  url := at("/hello")
  work: Promise<Result<HttpResponse, HttpError>>[] := []
  for _ of 0..<20 { work.push(async get(client, url)) }
  for promise of work { Assert.equal(promise.get()!!.getText(), "hello\nworld\n") }
}

export function testFailures(): none {
  client := createClient()
  Assert.equal(kindOf(get(client, "not a url")), "invalid-url")
  Assert.equal(kindOf(get(client, "")), "invalid-url")
  Assert.equal(kindOf(get(client, "http:///path")), "invalid-url")
  Assert.equal(kindOf(get(client, "file://localhost/etc/hosts")), "invalid-url")
  Assert.equal(kindOf(get(client, "http://127.0.0.1:1/")), "connect")
  Assert.equal(kindOf(get(client, at("/vanish"))), "transport")
  header := (name: string, value: string): string => kindOf(send(client, HttpRequest { method: "GET", url: at("/hello"), headers: [HttpHeader { name, value }] }))
  Assert.equal(header("X-A", "b\r\nX-C: d"), "invalid-request")
  Assert.equal(header("X A", "b"), "invalid-request")
  Assert.equal(header("", "b"), "invalid-request")
  Assert.equal(header("X-A", BlobReader([255]).readString(1L)), "invalid-request")
  Assert.equal(kindOf(send(client, HttpRequest { method: "GET /", url: at("/hello") })), "invalid-request")
}

export function testTimeoutsAreForTheWholeExchange(): none {
  client := createClient()
  for path of ["/silent", "/drip"] {
    start := MonotonicInstant.now()
    Assert.equal(kindOf(send(client, HttpRequest { method: "GET", url: at(path), timeoutMs: 300 })), "timeout")
    Assert.isTrue(MonotonicInstant.now().durationSince(start).toMillis() < 3000L)
  }
}

export function testHostNamesAreMadeAscii(): none {
  // Nothing has this name, but the failure is not about the URL.
  Assert.equal(kindOf(send(createClient(), HttpRequest { method: "GET", url: "http://bücher.invalid/" })), "dns")
  broken := BlobReader([255]).readString(1L)
  case get(createClient(), "https://${broken}.example/path") {
    _: Success -> Assert.fail("expected malformed hostname to fail"),
    f: Failure -> {
      Assert.equal(f.error.kind, "invalid-url")
      Assert.stringContains(f.error.message, "at byte 8: Invalid UTF-8")
    }
  }
}

// ---- WebSockets ---

function describe(event: WebSocketEvent): string => case event {
  _: WebSocketOpen -> "open",
  it: WebSocketText -> "text ${it.text}",
  it: WebSocketBinary -> "bytes ${it.bytes.length}",
  _: WebSocketWritable -> "writable",
  it: WebSocketClose -> "close ${it.code} ${it.reason} ${it.wasClean}",
  it: WebSocketError -> "error ${it.error.kind}"
}

// The events of a connection until its end, but for "writable".
function converse(path: string, options: WebSocketOptions, react: (event: WebSocketEvent): none): string[] {
  let said: string[] = []
  _ := connectWebSocket("ws://127.0.0.1:${port()}${path}", (event: WebSocketEvent): none => {
    text := describe(event)
    if text != "writable" { said.push(text) }
    react(event)
  }, options)!
  runMainEventLoop()
  return said
}

function onceOpen(act: (connection: WebSocketConnection): none): (event: WebSocketEvent): none =>
  (event: WebSocketEvent): none => { case event { it: WebSocketOpen -> act(it.connection), _ -> {} } }

function assertSaid(said: string[], expected: string[]): none => Assert.equal("${said}", "${expected}")

export function testAWebSocketEchoes(): none {
  large := "x".repeat(2000000)
  said := converse("/socket", WebSocketOptions {}, (event: WebSocketEvent): none => {
    case event {
      it: WebSocketOpen -> {
        Assert.equal(it.connection.state(), WebSocketState.Open)
        it.connection.sendText("Zoë\0!")!
        it.connection.sendBinary([1, 2, 255])!
        it.connection.ping()!
        it.connection.sendText(large)!
      }
      it: WebSocketBinary -> Assert.equal(int(it.bytes[2]), 255)
      it: WebSocketText -> {
        if it.text.length > 100 {
          Assert.isTrue(it.text == large)
          it.connection.close(4321, "bye")!
          Assert.equal(it.connection.state(), WebSocketState.Closed)
          Assert.equal(kindOfDone(it.connection.sendText("late")), "closed")
          Assert.equal(kindOfDone(it.connection.close()), "closed")
        }
      }
      _ -> {}
    }
  })
  Assert.equal(said.length, 5)
  Assert.equal(said[1], "text Zoë\0!")
  Assert.equal(said[2], "bytes 3")
  Assert.equal(said[4], "close 4321 bye true")
  Assert.equal(closeCode(), 4321)
}

export function testTheServerCloses(): none {
  assertSaid(converse("/socket", WebSocketOptions {}, onceOpen((it): none => it.sendText("close")!)), ["open", "close 4001 so long true"])
  // The client answers with the same code.
  Assert.equal(closeCode(), 4001)
}

export function testClosingWritesWhatWasSent(): none {
  let said: string[] = []
  socket := connectWebSocket("ws://127.0.0.1:${port()}/socket", (event: WebSocketEvent): none => { said.push(describe(event)) })!
  // Not even connected yet.
  Assert.equal(socket.state(), WebSocketState.Connecting)
  for _ of 0..<50 { socket.sendText("hello")! }
  socket.close()!
  Assert.equal(kindOfDone(socket.sendText("late")), "closing")
  runMainEventLoop()
  Assert.equal(said[said.length - 1], "close 1000  true")
  Assert.equal(closeCode(), 1000)
}

export function testALostConnection(): none {
  assertSaid(converse("/socket", WebSocketOptions {}, onceOpen((it): none => it.sendText("vanish")!)), ["open", "error transport"])
  assertSaid(converse("/socket", WebSocketOptions {}, onceOpen((it): none => it.sendText("garble")!)), ["open", "error transport"])
}

export function testConnectingFails(): none {
  assertSaid(converse("/nothing", WebSocketOptions {}, (_: WebSocketEvent): none => {}), ["error transport"])
  assertSaid(converse("/silent", WebSocketOptions { timeoutMs: 200 }, (_: WebSocketEvent): none => {}), ["error timeout"])
}

export function testConnectWebSocketReportsInvalidUrlAsHttpError(): none {
  kind := (url: string, options: WebSocketOptions): string => case connectWebSocket(url, (_: WebSocketEvent): none => {}, options) {
    _: Success -> "connected",
    f: Failure -> f.error.kind
  }
  Assert.equal(kind("not-a-websocket-url", WebSocketOptions {}), "invalid-url")
  Assert.equal(kind(at("/socket"), WebSocketOptions {}), "invalid-url")
  Assert.equal(kind("ws://127.0.0.1/", WebSocketOptions { headers: [HttpHeader { name: "a", value: "\n" }] }), "invalid-request")
}

export function testWhatASocketRefuses(): none {
  let said: string[] = []
  // It never connects, so nothing is written.
  socket := connectWebSocket("ws://127.0.0.1:${port()}/silent", (event: WebSocketEvent): none => { said.push(describe(event)) }, WebSocketOptions { outboundCapacity: 2, timeoutMs: 300 })!
  Assert.equal(kindOfDone(socket.close(999)), "invalid-close")
  Assert.equal(kindOfDone(socket.close(1005)), "invalid-close")
  Assert.equal(kindOfDone(socket.close(1000, "x".repeat(124))), "invalid-close")
  Assert.equal(kindOfDone(socket.sendText(BlobReader([255]).readString(1L))), "invalid-text")
  socket.sendText("1")!
  socket.sendText("2")!
  Assert.equal(kindOfDone(socket.sendText("3")), "backpressure")
  // Closing waits for the messages, but no longer than the timeout.
  socket.close()!
  runMainEventLoop()
  assertSaid(said, ["close 1000  true"])
}

// The server closes long before all is read, and nothing may be lost.
export function testReadingWaitsForTheProgram(): none {

  said := converse("/socket", WebSocketOptions { eventCapacity: 4 }, (event: WebSocketEvent): none => {
    case event {
      it: WebSocketOpen -> it.connection.sendText("count 60")!
      _: WebSocketText -> Thread.sleep(Duration.ofMillis(2L))
      _ -> {}
    }
  })
  Assert.equal(said.length, 62)
  Assert.equal(said[60], "text 59")
  Assert.equal(said[61], "close 1000  true")
  Assert.equal(closeCode(), 1000)
}

// The time to connect must not end a connection that is open.
export function testAnOpenConnectionHasNoTimeout(): none {
  said := converse("/socket", WebSocketOptions { timeoutMs: 300 }, onceOpen((it): none => {
    work := async { Thread.sleep(Duration.ofMillis(1000L)); yield kindOnThread(it) }
    work.onComplete((result: Result<string, string>): none => Assert.equal(result!, "done"))
  }))
  assertSaid(said, ["open", "text from a thread", "close 1000  true"])
}

isolated function kindOnThread(connection: WebSocketConnection): string {
  case connection.sendText("from a thread") {
    _: Success -> {}
    f: Failure -> { return f.error.kind }
  }
  // Time for the answer.
  Thread.sleep(Duration.ofMillis(300L))
  return case connection.close() { _: Success -> "done", f: Failure -> f.error.kind }
}
