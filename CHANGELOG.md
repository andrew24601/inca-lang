# Changes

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
