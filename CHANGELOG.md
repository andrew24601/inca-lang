# Changes

## Not released

### Changes that can break programs

- Escapes that do not exist, such as `"\q"`, are errors; the backslash used to be
  dropped. So are `float` and `double` literals that are out of range, types with
  the name of a built-in one, and an enum variant that would need a value beyond
  the greatest `int`.
- `++` and `--` are errors. `++x` did nothing, and `x++` added the next line.
  `- -1` needs its space.
- A function that ends in `=> value` must state its return type, unless the value
  is a call. The value used to be dropped.
- An arm of a `case` that can never run is an error, such as a second `1 ->`, or
  one after `_`. So is an empty range, such as `5..1`.

### New

- Arrays have `pushAll`, `insert`, `removeAt`, `clear`, `findIndex` and `last`; see
  [spec/differences.md](spec/differences.md). Maps and sets have `clear` too.
  Doof does not have them.

### Fixed

- A `case` with several patterns that hold strings or structs, or values of a
  union, could release memory it had not made, and crash.
- `- -1` no longer fails in the C compiler, and `-9223372036854775808L` is a
  literal.
- `int(x)`, `long(x)` and `byte(x)` of a NaN or a number that does not fit were
  undefined in C. They now give 0 or the nearest number that fits; see
  [spec/differences.md](spec/differences.md).
- An array that grew beyond 1,073,741,824 elements wrote outside its memory.
  Strings, arrays, maps and sets that become too long are now a panic.
- `repeat`, `padStart` and `padEnd` make their result in one step.
- Clang no longer warns about generated C, as for a constant that overflows.
- A value whose type is a generic interface tells a generic function its type
  arguments.
- One mistake in the syntax of a statement with braces gives one error, not one
  for each line in them. So does a type that a generic function does not accept.
- Errors about a mutable collection where a `readonly` one is needed, or the
  reverse, name the method that copies it.
- An import that does not fit its C function is always reported at the import.
- `Instant.parse` fails for a time that an `Instant` cannot hold, before 1677 or
  after 2262. It used to give a wrong one.
- `inca package` refuses the names `.` and `..`, and an entry in `doof.json` that
  is a directory is said to be one.
- JSON that is not a single character where a `char` is expected is said to be so.
- An unknown method of a map or set is reported once, and as that.
- The message of a panic is no longer cut off at a zero character.
- `inca help`, `--help` and `-h` exit with 0, an unknown command is named, and an
  empty value for an option is refused.

## 0.0.2

### Changes that can break programs

- C++ can no longer be imported: `import class`, names with `::` and `.hpp`
  headers are errors. Put C functions in front of a C++ library instead; see
  [spec/differences.md](spec/differences.md). `sourceFiles` and `extraCopyPaths`
  in `doof.json` are ignored.
- Streams of files and of a process's output give a `Result` for each item, and
  `nextStdoutChunk` and `nextStderrChunk` return one. A read that fails is no
  longer a panic. `transformSuccesses` applies what works on plain streams.

### New

- WebAssembly, with `--target wasm`: programs for Node.js, and libraries that
  JavaScript can call. It needs Emscripten.
- iOS applications, with `--target ios-app`: `inca run` starts them in a
  simulator or on a device, and `inca package` makes an Ad Hoc `.ipa`. No
  application has run on a real device yet.
- `std/game` works on iOS. It is now C and Objective-C, so programs that use it
  need no C++ compiler.
- `std/http`, with doof's API: requests, cookies and WebSockets, on macOS and iOS.
- `Enum.values()`, blocks with `yield` as arms of a `case` value, and `as` on a
  `Result`.
- `install.sh` builds and installs Inca from the source, on Linux too.

### Fixed

- `inca run` passes its standard input on to the program.
- A syntax error no longer hides the rest of the file, and a `<` in the text of
  a tag no longer hangs the compiler.
- A source file that changes or disappears during a build is an error, not a
  panic.
- A host that was woken slightly too early for a timer of `std/event` was not
  woken again, so the timer could be lost.
- `stop()` in `std/game` ends the application at once when it is called outside
  an input event, such as from a timer.
