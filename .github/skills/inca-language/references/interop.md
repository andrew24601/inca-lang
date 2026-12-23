# C interop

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
  or `.m` recompiles them; editing a header *they* include does not — use `--full`.
- `--release` defines `NDEBUG`.
- Extra link flags: `INCA_LDFLAGS`, or `linkLibraries`/`frameworks` in the
  nearest `doof.json`'s `build.native` (entries under `macos` are added).
- Report failure from C as a number or message and turn it into a `Result` on
  the Inca side.

- In a WebAssembly library, `INCA_HOST(name)` before a C declaration means that
  JavaScript provides the function, and `INCA_HOST_ASYNC(name)` that it may
  return a promise; see [cli-and-projects.md](./cli-and-projects.md).

Worked example: `tests/samples/native/` and every `std/*/*.c`.

## C++ libraries

C++ cannot be imported: `import class`, names with `::` and `.hpp` headers are
errors, and no C++ is compiled. Put C functions in front of the library instead:

```inca
import function shopOpen(name: string): long from "shop.h" as shop_open
import function shopName(shop: long): string from "shop.h" as shop_name
import function shopClose(shop: long): none from "shop.h" as shop_close

class Shop {
  private handle: long
  static open(name: string): Shop => Shop { handle: shopOpen(name) }
  name(): string => shopName(handle)
  destructor { shopClose(handle) }
}
```

- `shop.h` declares them inside `#ifdef __cplusplus` / `extern "C" {`, and C++
  code defines them.
- Build that code yourself as a library, such as `libshop.a`. Name it in
  `linkLibraries` followed by `c++` (`["shop", "c++"]`), and set
  `INCA_LDFLAGS="-L<directory>"` to where it is.
- Catch C++ exceptions before they reach Inca.

The same pattern holds Objective-C objects; see `std/game/native.inca`.
