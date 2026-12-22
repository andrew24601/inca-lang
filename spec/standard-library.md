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

They have the API of doof's packages. Importing any other package reports that
it does not exist yet. The C parts are for macOS and Linux. Only macOS has been
tested.

`std/prelude.inca` declares `Stream<T>` and `SourceLocation`, which every module
sees without an import. A module may declare its own things by those names. It
also holds the generic functions behind generated JSON, which are private.

## Differences from doof's packages

- `std/time` gets zoned dates before December 1901 right. Doof gives them an
  instant in 1970 on macOS.
- `std/time` sets the `TZ` variable while it converts between zones, without a
  lock. That has to change before programs can have threads.
- `std/path` does not look inside application bundles. `dataDirectory` and
  `cacheDirectory` need an identifier, and `resourcesDirectory` is the
  directory that holds the program.
- `std/os` keeps the pipes of one child process from reaching another, so
  a child sees the end of its input as soon as it is closed.
- `File.readBytes` and similar calls hold at most 2 GB, the limit of an array.

## C code in a package

C reports failure with a number or a message, and the Inca side turns that into
a `Result`. Enum values do not cross by themselves: C receives `mode.value`,
and `IoError.fromValue` reads what it returns, because an enum variant's own
C value is up to the layout store.
