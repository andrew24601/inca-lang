# Inca standard library

`import { readText } from "std/fs"` loads `std/fs/index.inca` from the
compiler's resources (`~/.inca/current/std/`, or `std/` in its repository). No `doof.json` dependency is needed. Only
what a program imports is built. The packages have Doof's API; the source in
`std/<name>/` there is the ground truth when a signature is in doubt
(`grep -n '^export' std/<name>/*.inca`).

**Only these packages exist.** Importing any other `std/...` reports that it
does not exist yet: there is no regex, csv, xml, url, sqlite, crypto,
cli, console, log, archive or zstd.

| Package | Purpose |
| --- | --- |
| `std/assert` | `Assert` for tests (see [testing.md](./testing.md)) |
| `std/blob` | `BlobBuilder`, `BlobReader`, `decodeUtf8`, `Endian`, `TextEncoding`, `EncodingError` |
| `std/event` | timers and the main event loop |
| `std/fs` | files, directories, streams, resources |
| `std/game` | Doof's game package (Metal; macOS and iOS, native code in C and Objective-C) |
| `std/gzip` | `gzip`, `gunzip`, `deflateRaw`, `inflateRaw`, `crc32`, `GzipStream` |
| `std/http` | HTTP requests, cookie headers, WebSockets (macOS and iOS only) |
| `std/image` | `Image`, `ImageView`, `PixelBytes` (ImageIO/CoreGraphics, macOS only; reads but cannot write WebP) |
| `std/json` | `parseJsonValue`, `parseJsonObject`, `formatJsonValue` |
| `std/math` | constants and numeric functions |
| `std/os` | env, platform, processes |
| `std/parse` | number/bool parsing |
| `std/path` | path manipulation and well-known directories |
| `std/random` | secure and seeded random sources |
| `std/stream` | `Chain<T>` combinators, `blobStreamToLineStream`, `transformSuccesses` |
| `std/string` | formatting helpers, `StringBuilder`, `join`, `splitLines` |
| `std/time` | durations, instants, dates, zones, stopwatches |

`Stream<T>` (interface with `next(): bool` and `value(): T`) and
`SourceLocation` are in the prelude, visible everywhere without import.

## std/fs

```
readText(path): Result<string, IoError>          writeText(path, content): Result<none, IoError>
readBlob(path): Result<readonly byte[], IoError> writeBlob(path, data) / appendText / appendBlob
readLineStream(path, blockSize = 65536): Result<Stream<Result<string, IoError>>, IoError>
readBlobStream / readBlockStream(path, blockSize): Result<Stream<Result<readonly byte[], IoError>>, IoError>
writeLineStream(path, lines: Stream<string>) / writeBlobStream(path, chunks)
writeLineResults(path, lines: Stream<Result<string, IoError>>) / writeBlobResults(path, chunks)  // what the read streams give
exists(path): bool   isFile(path): bool   isDirectory(path): bool
metadata(path): Result<FileInfo, IoError>        readDir(path): Result<FileInfo[], IoError>
mkdir / remove(path)   rename / exchange / copy / copyPermissions(source, dest): Result<none, IoError>
readTextResource / readBlobResource / readResourceDir / readResource*Stream(path)  // relative to the program's resources
```

Unlike Doof, each item of a read stream is a `Result`; a failure is the last:

```inca
for item of readLineStream("input.log")! {
  try line := item          // or: line := item else error { ... }
  println(line)
}
```

`FileInfo { name, kind: EntryKind (.File/.Directory/.Symlink/.Other), size: long, modifiedAt: Instant }`.
`IoError` is an enum: `.NotFound`, `.PermissionDenied`, `.AlreadyExists`, `.IsDirectory`, ...

`File(path, mode = .ReadOnly, create = false, lock = .None, ...)` returns
`Result<File, IoError>`; methods `readBytes(n)`, `readUpTo(n)`, `writeBytes`,
`read/write{Byte,Short,Int,Long,Float,Double,Bool,String,Text}`, `getPosition`,
`setPosition`, `length`, `truncate`, `flush`, `close`. A single read holds at
most 2 GB.

## std/os

```
env(name): Result<string, string>   pid(): int   platform(): string   architecture(): string
run(command, args = [], options = ExecOptions {}): Result<ExecResult, string>
Exec.spawn(command, args, options): Result<Exec, string>
  // stdoutStream() / stderrStream(): Stream<Result<readonly byte[], string>>
  // nextStdoutChunk() / nextStderrChunk(): Result<readonly byte[] | none, string>, none at the end
  // writeStdinText(s), closeStdin(), wait(): Result<int,string>, terminate(signal = 15)
ExecResult { exitCode: int, stdout: readonly byte[], stderr: readonly byte[], ... }
ExecOptions { cwd, env, inheritEnv = true, withStdin = true, mergeStderrIntoStdout, inheritOutput, timeout: Duration | none, maxOutputBytes }
```

Decode output with `decodeUtf8(result.stdout)` from `std/blob`.

## std/path

`join(parts: string[])`, `dirname`, `basename`, `stem`, `extension`,
`normalize`, `isAbsolute`, `absolute(path)`, `relative(from, to)`,
`resolveWithin(base, path)`, `homeDirectory()`, `tempDirectory()`,
`dataDirectory(appId?)`, `cacheDirectory(appId?)`,
`currentWorkingDirectory()`, `setCurrentWorkingDirectory`,
`resourcesDirectory()`, `resourcePath(path)`, `executablePath()`.
Most fallible ones return `Result<string, string>`.

## std/parse

`parseInt`, `parseLong`, `parseByte`, `parseDouble`, `parseFloat`,
`parseFiniteDouble`, `parseFiniteFloat`, `parseBool`, and `parse*Radix(value, radix)`.
All return `Result<T, ParsingError>`.

## std/string

`StringBuilder()` with `append`, `appendLine`, `length`, `clear`,
`drainToString`. Helpers: `join(values, separator = "")`, `splitLines`,
`plural(count, singular, plural?)`, `pluralWord`, `signed`, `zeroPad(value, width)`,
`formatGrouped(value, ",")`, `ordinal`, `formatFixed(value: double, decimals)`,
`formatPercent(ratio, decimals = 0)`, `format{Byte,Int,Long}Radix`.

Built-in string methods (no import): `length`, `substring`, `indexOf`,
`contains`, `startsWith`, `endsWith`, `split`, `trim`, `replaceAll`,
`toUpperCase`, `toLowerCase`, `repeat`, `padStart`, indexing `s[i]` gives `char`.

## std/math

`PI`, `TAU`, `E`; `abs`, `min`, `max`, `clamp` (int/long/float/double);
`sin cos tan asin acos atan atan2 sqrt cbrt pow exp expm1 log log1p log2 log10
floor ceil round trunc hypot copysign fmod isnan isinf isfinite` (float/double);
`radians`, `degrees`, `lerp`, `approxEqual`, `mod`, `wrapRadians`.

## std/time

- `Duration.ofNanos/ofMicros/ofMillis/ofSeconds/ofMinutes/ofHours/ofDays(long)`,
  `Duration.parse`, `toMillis()`, `toSeconds(): double`, `plus`, `minus`,
  `multipliedBy`, `dividedBy`, `compareTo`, `isLessThan`, `toISOString`.
  Note the arguments are `long`: `Duration.ofMillis(10L)`.
- `Thread.sleep(duration)`.
- `Instant.now()`, `ofEpochMillis`, `parse`, `plus(d)`, `durationSince(other)`,
  `toZonedDateTime(zone)`, `toISOString()`, `parseHttpDate`, `toHttpDate`.
- `MonotonicInstant.now()`, `durationSince(other)` — for measuring elapsed time.
- `Date.create(y, m, d): Result`, `Date.todayUTC()`, `Date.today(zone)`,
  `plusDays/Months/Years`, `daysUntil`, `dayOfWeek()`; `Time.create(h, m, s?, ns?)`;
  `DateTime.create(date, time)`, `DateTime.nowUTC()`, `atZone(zone)`;
  `TimeZone.lookup("Europe/London"): Result`, `TimeZone.local()`;
  `ZonedDateTime.now(zone)`, `withZoneSameInstant`.
- `Stopwatch`, `StopwatchSpan`, `TimerStats`, `TimerSummary` for timing code.
- Zone conversion sets `TZ` under a lock, as Doof does.

## std/event

```
setTimeout(delay: Duration, handler: (): none, keepsAlive = true): Timer   // timer.cancel(): bool
setInterval(interval: Duration, handler: (): none, keepsAlive = true): Timer
retainMainEventLoop(): MainEventLoopHold   // hold.release(); released by its destructor too
runMainEventLoop(): none    // runs until no holds, timers or pending work remain
drainMainEventLoop(): int   // runs what is due now; returns how many
setMainEventWakeHandler(f) / clearMainEventWakeHandler()   // macOS only
```

Timers run on the thread that runs/drains the loop. A timer a handler starts
always waits for the next drain. `runMainEventLoop` panics if a hold remains
but nothing could ever end the wait. See [concurrency.md](./concurrency.md) for
`onMain`.

## std/http

macOS and iOS only.

```
createClient(): HttpClient                       // keeps connections open; reuse one, from any thread
get(client, url): Result<HttpResponse, HttpError>
postJsonValue(client, url, body: SerialValue): Result<HttpResponse, HttpError>
send(client, HttpRequest { method, url, headers: HttpHeader[] = [], body: readonly byte[] | none = none, timeoutMs = 30000, followRedirects = true })
HttpResponse { status, statusText, headers, body }  // ok() header(name) getText() getBlob() getLineStream() getJsonValue()
HttpError { kind, code, message }  // kind: invalid-url invalid-request timeout dns connect tls transport ...
parseCookieHeader renderCookieHeader parseSetCookieHeader renderSetCookieHeader cookieValue
connectWebSocket(url, onEvent: (event: WebSocketEvent): none, options = WebSocketOptions {}): Result<WebSocketConnection, HttpError>
WebSocketConnection: sendText(s) sendBinary(b) ping() close(code = 1000, reason = "") state()
WebSocketEvent = WebSocketOpen | WebSocketText (text) | WebSocketBinary (bytes) | WebSocketWritable | WebSocketClose (code, reason, wasClean) | WebSocketError (error)
```

Requests wait for their response; a 404 is a `Success`. To go on meanwhile:

```inca
work := async get(client, url)
work.onComplete((result) => { response := result!!; println(response.getText()) })
```

`onEvent` runs on the main thread, from `runMainEventLoop()`, which goes on until
the connection has closed or failed. Each event has its `connection`. An iOS or
macOS application may only use `https` and `wss`, by Apple's rules, unless its
`Info.plist` says otherwise.

## std/json

`parseJsonValue(text): Result<SerialValue, string>`,
`parseJsonObject(text): Result<SerialObject, string>`,
`formatJsonValue(value: SerialValue): string`. Classes get generated
`toSerialObject()` / `T.fromSerialValue(v)` as in Doof (see the doof skill's
`json-and-metadata.md`); code is generated only for types the program uses.
Nesting deeper than 10,000 levels is refused.

## std/random

`random(): double`, `randomInt(n | range)` (secure).
`RandomSource` interface (`nextInt(bound)`; your own sources say `implements RandomSource`): `SecureRandom`,
`SeededRandom.seeded(seed: long)` (`nextLong`, `nextInt`, `nextDouble`, `split`),
`ScriptedRandom.values([...])` / `.rolls([...])` for tests.
Helpers: `rollDie`, `rollDice`, `chance(source, num, den)`, `shuffle(items, source)`, `pick(items, source)`.

## std/stream

`Chain<T> { source: stream }` with `filter`, `map`, `take`, `collect(): T[]`.
`blobStreamToLineStream(blocks)` takes a plain `Stream<readonly byte[]>`. To use
it, `GzipStream` or a `Chain` on a file or process stream, whose items are
`Result`s, wrap it (the type arguments must be written out):

```inca
errors := transformSuccesses<string, string, IoError>(lines, (it) => Chain<string> { source: it }.filter((line) => line.contains("error")))
writeLineResults("errors.log", errors)!
```

Streams are lazy and single-pass; keep the
backing file alive until consumed.

## std/blob

`BlobBuilder(size = 0L, endianness = .LittleEndian)`: `write{Byte,Short,Int,Long,Float,Double,Bool,Bytes,String,Text}`,
`writeZeroes`, `align`, `setPosition`, `build(): readonly byte[]`.
`BlobReader(data, endianness)`: matching `read*` methods returning `Result`.
`decodeUtf8(bytes): Result<string, EncodingError>`.
