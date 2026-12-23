# Standard library

`import { readText } from "std/fs"` finds `std/fs/index.inca` in the compiler's
resources. A program's own `std/` directory does not clash with it, and is
imported by relative path. The packages are ordinary modules: only what a
program imports is built, and it is rebuilt by the same rules.

| Package | Written in |
|---|---|
| `assert`, `random`, `stream`, `string` | Inca, with a C function for secure random bits |
| `math` | `<tgmath.h>` |
| `parse`, `blob`, `path` | Inca, with C for number and text conversion and for locations |
| `time` | Inca, with C for clocks and time zones |
| `json` | C, for parsing and formatting |
| `fs`, `os` | Inca, with C for system calls |
| `event` | Inca, with C that wakes a host on macOS |
| `gzip` | C, around zlib |
| `http` | Inca, with Objective-C around Foundation's URL loading, for macOS and iOS |
| `image` | Inca, with C around ImageIO and CoreGraphics, for macOS and iOS |
| `game` | doof's package, with its native code in C and Objective-C, for macOS and iOS |

They have the API of doof's packages, but for the differences below. Importing any other package reports that
it does not exist yet. The C parts are for macOS and Linux, but
for those of `http`, `image` and `game`. On Linux they have been tested on arm64 only. There,
`setMainEventWakeHandler` of `event` never calls its handler; `runMainEventLoop`
works.

`std/prelude.inca` declares `Stream<T>` and `SourceLocation`, which every module
sees without an import. A module may declare its own things by those names. It
also holds the generic functions behind generated JSON, which are private.

## Differences from doof's packages

- `std/time` gets zoned dates before December 1901 right. Doof gives them an
  instant in 1970 on macOS.
- `std/time` sets the `TZ` variable while it converts between zones, as doof
  does. A lock keeps conversions apart, and reading the system's zone. Reading
  `TZ` in another way, or starting a process, can still see the wrong value.
- `std/image` reads WebP images but cannot write them, as that needs libwebp.
- `std/event` runs timers on the thread that calls `runMainEventLoop` or
  `drainMainEventLoop`.
  - A timeout can be cancelled until its handler starts. In doof it is too late
    once its time has come.
  - A timer that a handler starts always waits for the next drain, even
    without a delay.
  - `runMainEventLoop` panics if a hold is left but no timer and no work on
    another thread, as nothing could end the wait.
  - The wake handler is called on the main thread when a timer comes due or
    something is posted, and only on macOS.
  - `onMain` takes the place of `callback.post`, `tryPost` and `dispatch`.
- Streams of files and processes yield a `Result` for each item, as reading can
  fail at any time. A failure is the last item. In doof it is a panic.
  - `readLineStream`, `readBlockStream` and the other readers in `std/fs` give
    a `Stream<Result<T, IoError>>`, and `stdoutStream` and `stderrStream` in
    `std/os` a `Stream<Result<readonly byte[], string>>`. `nextStdoutChunk` and
    `nextStderrChunk` return a `Result` too.
  - `writeLineResults` and `writeBlobResults` write such streams, and return the
    failure of the source. `writeLineStream` and `writeBlobStream` still take
    plain ones.
  - `transformSuccesses` in `std/stream` applies what works on plain streams,
    such as `blobStreamToLineStream` or `GzipStream`, and passes a failure on.
    What was made from a source that broke off is left out.
- `std/os` keeps the pipes of one child process from reaching another, so
  a child sees the end of its input as soon as it is closed.
- `std/http` is for macOS and iOS only so far.
  - Requests with one `HttpClient` can run side by side, with `async`. Each takes
    up one of the pool's threads until its response is there.
  - `timeoutMs` counts milliseconds. Doof rounds it to whole seconds.
  - Headers are sorted by name, and each cookie has a `Set-Cookie` header of its
    own. Doof has them joined into one. A name, value or method that would
    change the rest of the request is an `HttpError` with the kind
    `invalid-request`.
  - `connectWebSocket` can only be called on the main thread, which gets the
    events from its event loop. Any thread may send and close.
  - `WebSocketOpen` comes once the server has agreed. Doof sends it at once. A
    connection that fails before has only a `WebSocketError`. Messages can be
    sent earlier, and wait.
  - `timeoutMs` of `WebSocketOptions` is for connecting, and for writing the rest
    when closing. In doof on Apple's systems it also ends an open connection.
  - If the server closes, that is a `WebSocketClose` with its code. `close` first
    writes what was sent, takes codes up to 4999, and refuses those that may not
    be sent.
  - `NativeHttpClient` is not exported.
- `File.readBytes` and similar calls hold at most 2 GB, the limit of an array.

## In WebAssembly

All packages work but `http`, `image` and `game`, except for the following.

- `platform()` is `"wasm"` and `architecture()` is `"wasm32"`.
- `std/os` cannot start programs: that is a `Failure`.
- Opening a `File` with a lock fails with `IoError.Unsupported`.
- A library has files in memory only, which begin empty. Programs have the real
  ones.
- `std/time` gets time zones from JavaScript. It does not count the American war
  time of 1942 to 1945 as summer time.
- `gzip` uses Emscripten's zlib, which Emscripten downloads the first time.

## C code in a package

C reports failure with a number or a message, and the Inca side turns that into
a `Result`. Enum values do not cross by themselves: C receives `mode.value`,
and `IoError.fromValue` reads what it returns, because an enum variant's own
C value is up to the layout store.
