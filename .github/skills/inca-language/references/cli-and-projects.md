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
| `run` | `build`, then run the program (or the `.app`). Arguments after `--` go to the program. |
| `test` | Build all tests of the project into one program and run each test in its own process. |
| `package` | Optimized program plus resources in `dist/`, or a signed, archived macOS app. |

`check`, `emit`, `build`, `run` take a file, or the project in or around a
directory (the working directory if none is given). A file is its own entry and
may do without a `doof.json`.

## Options

| Option | Meaning |
| --- | --- |
| `-o <dir>` | Where generated files go. |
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
  `sourceFiles`, `frameworks`, `linkLibraries`, `extraCopyPaths` (headers to
  watch). Entries under `macos` are added. Other keys (e.g. `pkgConfig`) are ignored.
- App keys (`build.macosApp`): `bundleId`, `displayName`, `icon`, `version`,
  `category`, `minimumSystemVersion` (the app is compiled for it, and the
  compiler warns about unavailable calls), `infoPlist`. Signing under
  `build.package.macos`: `signing`, `identity`, `sandbox`, `entitlements`,
  `notaryProfile`.
- No `ios-app` or `wasm` targets, no `embeddedLibraries`; `DOOF_MACOS_...`
  variables are not read.
- Std packages need no dependency entry.

Unknown keys are silently ignored, so check spelling.

## Environment variables

| Variable | Effect |
| --- | --- |
| `CC`, `CXX` | C / C++ compiler (default `cc`, `c++`). C++ is only needed if the program imports C++. |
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
