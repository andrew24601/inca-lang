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
| `image` | Inca, with C around ImageIO and CoreGraphics, for macOS only |
| `game` | doof's package with its C++ and Objective-C++, for macOS only |

They have the API of doof's packages. Importing any other package reports that
it does not exist yet. The C parts are for macOS and Linux. Only macOS has been
tested.

`std/prelude.inca` declares `Stream<T>` and `SourceLocation`, which every module
sees without an import. A module may declare its own things by those names. It
also holds the generic functions behind generated JSON, which are private.

## Differences from doof's packages

- `std/time` gets zoned dates before December 1901 right. Doof gives them an
  instant in 1970 on macOS.
- `std/time` sets the `TZ` variable while it converts between zones, as doof
  does. A lock keeps conversions apart, and reading the system's zone. Reading
  `TZ` in another way, or starting a process, can still see the wrong value.
- `std/path` does not look inside application bundles. `dataDirectory` and
  `cacheDirectory` need an identifier, and `resourcesDirectory` is the
  directory that holds the program.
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
- `std/os` keeps the pipes of one child process from reaching another, so
  a child sees the end of its input as soon as it is closed.
- `File.readBytes` and similar calls hold at most 2 GB, the limit of an array.

## C code in a package

C reports failure with a number or a message, and the Inca side turns that into
a `Result`. Enum values do not cross by themselves: C receives `mode.value`,
and `IoError.fromValue` reads what it returns, because an enum variant's own
C value is up to the layout store.
