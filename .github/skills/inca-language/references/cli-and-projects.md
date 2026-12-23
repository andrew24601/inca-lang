# The `inca` command line and projects

```
inca <check|emit|build|run> [<directory> | <file>] [options] [-- program arguments]
inca package [<directory> | <file>] [options]
inca test [<path> | <part of a name>] [options]
inca --version
```

Running `inca` with no arguments prints the usage.

## Commands

| Command | Does |
| --- | --- |
| `check` | Parse and type-check; report errors. Writes nothing. |
| `emit` | Write C files without compiling them. |
| `build` | Write C files and compile what changed. A `macos-app` target also gets a `.app` bundle. |
| `run` | `build`, then run the program (or the `.app`). Arguments after `--` go to the program, which also reads `inca run`'s standard input. |
| `test` | Build all tests of the project into one program and run each test in its own process. |
| `package` | Optimized program plus resources in `dist/`, or a signed, archived macOS app. |

`check`, `emit`, `build`, `run` take a file, or the project in or around a
directory (the working directory if none is given). A file is its own entry and
may do without a `doof.json`.

## Options

| Option | Meaning |
| --- | --- |
| `-o <dir>` | Where generated files go. |
| `--target <kind>` | `wasm`, `ios-app`, or `native` against what the manifest says. |
| `--ios-destination <kind>` | `simulator` (default) or `device`. |
| `--ios-device <name>` | Simulator or device to run on, by name or identifier. |
| `--ios-sign-identity <name>`, `--ios-provisioning-profile <file>` | Signing for a device; default: the best fit on this Mac. |
| `--release` | Optimize (`-O2`), with layouts that ignore earlier builds. Release and dev objects never mix (`<dir>/release` vs `<dir>/dev`). |
| `--compact` | Lay out every type again without gaps. |
| `--full` | Check and emit everything, ignoring what earlier builds found. Result must be identical; use it if you suspect a stale build. |
| `--verbose` | List modules that were checked and C files compiled. |
| `--timings` | Milliseconds spent in each phase. |

`test` takes all of those but `--compact`, plus:

| Option | Meaning |
| --- | --- |
| `--list` | Name the tests without running them. |
| `--filter <part>` | Only tests whose names also contain this. |
| `--exact-filter <name>` | Only the test with exactly this name. |

`package` takes `-o`, `--full`, `--timings`, plus:

| Option | Meaning |
| --- | --- |
| `--distdir <dir>` | Where the package goes (default `dist`). |
| `--sign` | Sign a program that is not an app with a Developer ID (hardened runtime, the manifest's `id` as identifier), and notarize it if a profile is named. Without it, a program is signed ad hoc. Apps are always signed as the options below say. |
| `--macos-signing <kind>` | `developer-id` (default) or `ad-hoc` (this Mac only). |
| `--macos-sign-identity <name>` | |
| `--macos-entitlements <file>` | |
| `--macos-sandbox` | Run in the App Sandbox (apps only). |
| `--macos-notary-profile <name>` | Send to Apple to be notarized. |

## Where output goes

- Project: `build/inca-program/{dev,release}/program`.
- Single file: `build/` beside that file.
- Tests: `build/inca-tests/...`. Choosing other tests rebuilds nothing.
- Package: built in `build/inca-package`, result in `dist/`.
  `build/inca-package/release/program` keeps symbol names for crash reports.

Add `build/` (and `dist/`) to `.gitignore`.

## Incremental builds

Edits recompile only C files whose meaning changed. A comment or body edit
re-checks one module and compiles at most one C file; adding a field to a widely
used class still recompiles roughly one file. `--verbose` shows exactly what was
re-checked/compiled. If a C header that an imported header includes changes,
Inca does not notice: use `--full` then.

## `doof.json`

A project is a directory with `doof.json`. Inca reads the same manifest as Doof:

```json
{
  "name": "demo",
  "version": "0.1.0",
  "build": {
    "entry": "main.inca",
    "native": { "includePaths": ["src/host"] }
  },
  "resources": ["assets", { "from": "data/levels", "to": "levels" }]
}
```

- `build.entry`: defaults to `main.do`, then `main.inca`.
- `resources`: appear beside the program as links (not copies) for `build`/`run`;
  copied into `dist` by `package`. Patterns such as `*.png` are not supported.
- `target`: `"macos-app"` makes `build` produce `<executable>.app` beside the
  program, and `run` runs it. Its resources are links into the project, so
  changing them needs no rebuild. The dev bundle is unsigned and ignores
  entitlements; `inca package` makes the signed one.
- `build.native` (nearest `doof.json` to the importing module):
  `frameworks`, `linkLibraries`. Entries under `macos` are added. Other keys
  (e.g. `sourceFiles`) are ignored.
- App keys (`build.macosApp`): `bundleId`, `displayName`, `icon`, `version`,
  `category`, `minimumSystemVersion` (the app is compiled for it, and the
  compiler warns about unavailable calls), `infoPlist`. Signing under
  `build.package.macos`: `signing`, `identity`, `sandbox`, `entitlements`,
  `notaryProfile`.
- `target`: `"ios-app"` and `"wasm"`; see below.
- No `embeddedLibraries`; `DOOF_MACOS_...`
  variables are not read.
- Std packages need no dependency entry.

Unknown keys are silently ignored, so check spelling.

## iOS

`"target": "ios-app"` (or `--target ios-app`) needs Xcode.

```bash
inca run                                   # on a simulator, starting one if none runs
inca run --ios-destination device          # on the connected iPhone or iPad
inca package                               # dist/<Executable>-<version>-ios.ipa, Ad Hoc only
```

- App keys (`build.iosApp`): `bundleId`, `displayName`, `icon`, `version`,
  `minimumDeploymentTarget` (default `16.0`), `infoPlist`. Signing under
  `build.package.ios`: `identity`, `provisioningProfile`.
- Frameworks for iOS go under `build.native.iosSimulator` and `iosDevice`, not
  `macos`.
- Devices need a provisioning profile for the bundle identifier; without one,
  only the simulator works. App Store builds are not supported.
- Use `std/game` for the screen; `main()` is written as for a Mac. Touches are
  `screenPointer()` (one finger) and `gestures()` (two fingers, double tap).
- `inca run` does not return the program's exit code. No processes can be
  started. `inca test` runs on the Mac.

## WebAssembly

`"target": "wasm"` or `--target wasm` (on `check`, `emit`, `build`, `run`,
`test`, `package`) needs Emscripten (`brew install emscripten`).

- Entry with `main()`: a Node.js program, `build/inca-program/wasm/dev/program.js`.
- Entry without `main()`: a library. Its exported functions are callable from
  JavaScript (Node.js CommonJS, workers, pages):

```js
const load = require("./dist/marks.js")   // from `inca package`, with marks.wasm beside it
const lib = await load((inca) => ({       // or a plain object of functions
  showMessage(text) { console.log(inca.text(text)) },        // C string to JS
  setting(name) { return inca.give(settings[inca.text(name)]) },  // JS string, or null
}))
lib.find("some text")   // positional arguments, JSON-like values; throws on Failure or panic
```

- Parameters and results must have a JSON form (as `toSerialObject` does); no
  functions, sets, promises or generic functions. Errors name the function.
- Calling JavaScript: declare it in a header with `INCA_HOST`, import it as C:

```c
#include "inca.h"
INCA_HOST(showMessage) void host_show(const char *text);
INCA_HOST(setting) const char *host_setting(const char *name);
```
```inca
import function show(text: string): none from "host.h" as host_show
import function setting(name: string): string | none from "host.h" as host_setting
```

- For a JavaScript function that returns a promise, write `INCA_HOST_ASYNC`
  instead of `INCA_HOST`. Inca calls it like any other function and waits; a
  rejection is a panic (`catchPanic` catches it).
- An exported function that can get to such a function returns a promise; the
  others stay synchronous. Inca works this out, but not through other C code:
  import the function straight from the header with `INCA_HOST_ASYNC`.
- Calls that return promises queue: one runs at a time. While one waits,
  synchronous exports throw. A host function being waited for must not await the
  library; start such calls after it has returned.
- This needs JSPI in the JavaScript engine (`WebAssembly.Suspending`). `load`
  fails without it, but only for libraries that use `INCA_HOST_ASYNC`.
- A `long` parameter of a host function is a `BigInt`.
- No threads (`async` work runs when waited for, or before the call returns), no
  processes, no file locks; a library's files are in memory only.

## Environment variables

| Variable | Effect |
| --- | --- |
| `CC` | C compiler (default `cc`). |
| `EMCC` | The same for WebAssembly (default `emcc`). |
| `INCA_CFLAGS` | Extra compiler flags, e.g. `-fsanitize=address,undefined`. Give such a build its own `-o` directory. |
| `INCA_LDFLAGS` | Extra linker flags. |
| `INCA_THREADS` | Number of worker threads for `async` (default: one per processor). |
| `INCA_CHECK_LEAKS` | When set, a program that ends with live objects prints `leak: N objects still alive` and exits 86. After a caught panic it only prints `leak check skipped: ...`. |

## Modules and paths

- `import { x } from "./other"` — relative, no extension. Module paths start
  from the entry file's folder, not from a package root. A relative import may
  leave that folder.
- `import { readText } from "std/fs"` — the compiler's bundled `std/`. A
  program's own `std/` directory does not clash; import it by relative path.
- Code is emitted only for what the program uses.
