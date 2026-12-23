# C and C++ interop

## Importing C functions

```inca
import function hypotenuse(a: double, b: double): double from "<math.h>" as hypot
import function getenv(name: string): string | none from "<stdlib.h>"
import function greet(name: string, times: int): string from "lib/greet.h"
import function abs(value: int): int                      // no header: declared from this signature
import isolated function crc32(data: readonly byte[]): long from "gzip.h" as inca_zlib_crc32
export import isolated function ...                       // re-export to other modules
```

- A quoted header is found relative to the importing file. A `.c` file with the
  same name beside it (`lib/greet.c`) is compiled into the program automatically.
  So is a `.m` file, in Objective-C without ARC; name `objc` in `linkLibraries`
  and what it uses in `frameworks`. Worked example: `std/game`.
- `as` names the C symbol when it differs from the Inca name.
- Numbers, `bool`, `char` and enums pass as their C types. (Enum variants' C
  values are chosen by the layout store, so packages usually pass `mode.value`
  and convert back with `Enum.fromValue(...)`.)
- A `string` argument is a `const char *` lent for the call
  (`INCA_STRING_OF(text)->length` gives its length; it may contain zeros).
- A returned `const char *` is copied, so C keeps ownership. NULL is `none`, or
  `""` if the type has no `none`.
- A C function may return an `inca_string *` or `inca_array *` it made; the
  caller takes ownership. NULL is `none` where allowed.
- Collections and functions pass as pointers to types in `inca.h`
  (`runtime/inca.h`).
- Generic imports (`function sin<T: float | double>(x: T): T from "<tgmath.h>"`)
  call the same C name for every type, so it should be a type-generic macro.
- Structs, classes and other unions cannot cross.
- Only one generated file includes the header. Editing the header or its `.c`
  recompiles them; editing a header *they* include does not — use `--full`.
- Extra link flags: `INCA_LDFLAGS`, or `linkLibraries`/`frameworks` in the
  nearest `doof.json`'s `build.native`.
- Report failure from C as a number or message and turn it into a `Result` on
  the Inca side.

Worked example: `tests/samples/native/` and every `std/*/*.c`.

## Importing C++

```inca
import class Shop from "shop.hpp" as store::Shop {
  count(): int
}
import function open(name: string): Result<Shop, string> from "shop.hpp" as store::open
```

An import is C++ if it is a class, its name contains `::`, or its header ends
in `.hpp`. The compiler writes one C++ file per importing module to convert
arguments and results; only that file includes the headers. A program with no
C++ imports needs no C++ compiler.

- An imported class can implement interfaces:
  `import class Shop from "shop.hpp" as store::Shop implements Counted { ... }`.
- `doof_runtime.hpp` is a small stand-in for Doof's runtime: `Result`,
  `Success`, `Failure`, `callback`, `panic`. C++ code cannot use more of it.
- Numbers, `bool`, `char`, strings, imported classes, arrays of those, and
  functions using them can cross; so can `T | none` for strings, classes and
  arrays, and a returned `Result`.
- Strings and arrays are **copied** both ways. C++ must not keep references to
  them beyond the call; an array C++ changes does not change for the caller.
- An object handed out twice by C++ is not equal to itself (two references).
- A panic leaves C++ frames without running their destructors.
- List extra sources in `doof.json` `build.native.sourceFiles` and headers to
  watch in `extraCopyPaths`; `frameworks` and `linkLibraries` likewise
  (entries under `macos` are added).

Worked example: `tests/samples/cxx/`.
