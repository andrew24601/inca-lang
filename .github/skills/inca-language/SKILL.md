---
name: inca-language
description: Write, build, run, test and package programs in Inca, a statically typed language close to Doof that compiles to plain C11 with very fast incremental rebuilds. Use when writing or reading .inca files (or .do files built with the inca compiler), running the `inca` command line (check, emit, build, run, test, package), writing .test.inca tests, using Inca's std/ packages, importing C or C++ functions and classes, using async/onMain/isolated, or fixing Inca compiler errors such as "not supported" features.
metadata:
    version: "1.0"
---

# Inca

Inca is Doof's language compiled to C11 instead of C++. The aim is the smallest
possible incremental rebuild: an edit recompiles only the C files whose meaning
changed. Source files end in `.inca` (`.do` is also accepted, but one module may
not exist under both names). Projects use the same `doof.json` as Doof.

**Language rule of thumb:** Doof's semantics apply unless Inca says otherwise.
For general syntax and semantics (classes, unions, `case`, `Result`, lambdas,
collections, JSON), the `doof-language` skill's references are correct for Inca
too. This skill covers what is different, the `inca` command line, Inca's
standard library, interop and threads.

Paths such as `spec/`, `std/` and `tests/` are in the compiler's repository, if
there is a checkout. An installed release has `std/` and `runtime/` in
`~/.inca/current/`. When exact
behavior matters, `spec/differences.md` is authoritative.

## The command line

The compiler is `inca` if on `PATH` (an installed release is
`~/.inca/bin/inca`), otherwise `build/inca` in a checkout of its
repository (built with `scripts/bootstrap.sh`). `inca --version` names its version. Full details: [references/cli-and-projects.md](./references/cli-and-projects.md).

```bash
inca run                       # build and run the project around this directory
inca run main.inca -- a b      # a single file; args after -- go to the program
inca check                     # report errors only (fastest)
inca build --verbose           # lists modules checked and C files compiled
inca test                      # run every test of the project
inca test shapes               # tests whose "file.test.inca::testName" contains "shapes"
inca test --list
inca package                   # optimized program + resources in dist/ (signed ad hoc)
inca package --sign            # Developer ID signature; notarized with --macos-notary-profile
```

Exit status: 0 success, 1 compile/test failure, 2 bad usage. Errors print as
`file.inca:line:col: error: message`.

## Working rules

- Always run `inca check` (or `inca build`) after editing; the compiler is fast
  and its messages are precise. Run `inca test` when tests exist.
- **Exported functions and methods must state their return type.**
- A field may omit its type only if its default is a literal, a construction, a
  call to something with a declared return type, or a typed value. `1 + 2` needs a
  type. An exported binding may omit its type only for a literal or construction.
- Union element inference does not happen: `xs: (int | string)[] := [1, "a"]`
  needs the annotation.
- `case` arms cannot be blocks when the `case` is used as a value ("Blocks in a
  case value are not supported yet"). Move the logic into a helper function that
  returns `T | none`, then use declaration-`else`.
- A mutable array is not a `readonly` array. Use `items.cloneReadonly()` to get
  one (e.g. to pass to `async` work or a `readonly T[]` parameter).
- `Promise.get()` returns a `Result`: write `promise.get()!`.
- There is no `is` operator. Test a `Result` with `case r { s: Success -> ..., f: Failure -> ... }`,
  or bind with `value := r else error { ... }`, or `r!` to propagate.
- Plain `if x != none` does not narrow; bind instead: `if v := maybe { ... }`.
- Integer division is `\`; `/` needs a floating operand. Dividing by zero with
  `\` or `%` panics. Integer overflow wraps.
- A class must say `implements I` to be used as an `I`; matching members are not
  enough (unlike Doof).
- Classes are reference counted; break cycles with `weak`.
- Operands and arguments are evaluated strictly left to right.

## Not supported (they parse, then error "not supported")

Actors (`Actor<T>`, `retire`); `post`/`tryPost`/`dispatch` on functions (use
`onMain`); `takeFirstCompleted`; `yield` outside `async`; `.metadata`;
`...Source` field inclusion; static interface members; static fields of
generic classes; default interface methods; spread in map literals; top-level
statements; `as` on a `Result`; `Result.unwrapOr` (use `??`); `mock import` (inject an
interface or function instead). Std packages other than those listed in
[references/stdlib.md](./references/stdlib.md) do not exist (no http, regex,
sqlite, csv, crypto, cli, log, ...).

## Quick example

```inca
// shapes.inca
import { parseDouble } from "std/parse"

export enum Kind { Circle, Square }

export class Shape {
  kind: Kind
  size: double
  area(): double => if kind == .Circle then 3.14159 * size * size else size * size
}

function kindOf(name: string): Kind | none => case name {
  "circle" -> .Circle,
  "square" -> .Square,
  _ -> none
}

export function parseShape(text: string): Result<Shape, string> {
  parts := text.split(" ")
  if parts.length != 2 { return Failure("expected <kind> <size>, got \"${text}\"") }
  kind := kindOf(parts[0]) else { return Failure("unknown kind ${parts[0]}") }
  size := parseDouble(parts[1]) else { return Failure("bad size ${parts[1]}") }
  return Success(Shape { kind, size })
}
```

```inca
// main.inca
import { Shape, parseShape } from "./shapes"
import { formatFixed } from "std/string"

isolated function total(shapes: readonly Shape[]): double =>
  shapes.reduce(0.0, (sum, s) => sum + s.area())

function main(arguments: string[]): int {
  let found: Shape[] = []
  for line of ["circle 1", "square 2", "hexagon 3"] {
    shape := parseShape(line) else error {
      println("skipped: ${error}")
      continue
    }
    found.push(shape)
  }
  work := async total(found.cloneReadonly())   // runs on a worker thread
  println("total ${formatFixed(work.get()!, 2)}")
  return 0
}
```

```inca
// shapes.test.inca
import { Assert } from "std/assert"
import { parseShape } from "./shapes"

export function testSquare(): none {
  Assert.approxEqual(parseShape("square 3")!.area(), 9.0)
}

export function testUnknown(): none {
  case parseShape("blob 1") {
    _: Success -> Assert.fail("expected a failure"),
    f: Failure -> Assert.equal(f.error, "unknown kind blob")
  }
}
```

With `doof.json` = `{ "name": "demo", "build": { "entry": "main.inca" } }`,
`inca run` prints `skipped: unknown kind hexagon` then `total 7.14`, and
`inca test` reports 2 passed.

## Reference map

| Need | Reference |
| --- | --- |
| Commands, options, `doof.json`, output folders, env vars, macOS apps, packaging | [references/cli-and-projects.md](./references/cli-and-projects.md) |
| Everything that differs from Doof: types, evaluation, edit-local rules, JSON | [references/differences.md](./references/differences.md) |
| `async`, `Promise`, `onMain`/`MainHandler`, `isolated`, isolated function types, event loop | [references/concurrency.md](./references/concurrency.md) |
| `import function` from C, `import class` from C++, writing C for a package | [references/interop.md](./references/interop.md) |
| `std/` packages and their APIs | [references/stdlib.md](./references/stdlib.md) |
| Test files, `Assert`, test runner, sanitizers and leak checks | [references/testing.md](./references/testing.md) |
| General language syntax and semantics | the `doof-language` skill (`core-language.md`, `type-system.md`, `classes-and-memory.md`, `error-handling.md`, `json-and-metadata.md`) |

## Working on the compiler itself

The compiler (`src/*.do`) builds itself, without Doof. `scripts/bootstrap.sh`
builds `build/inca`, starting from the C code in `bootstrap/seed.tar.xz`; `scripts/release.sh [--sign]` makes the
release archive that `install.sh` installs into `~/.inca`; `scripts/self-host.sh
--release` makes a self-built compiler in `build/self/compiler`;
`scripts/test.sh` runs every check (needs only Clang). Samples in
`tests/samples/<name>/main.do` must print what the `expected.txt`
beside it says. Keep compiler source and `std/` within what the seed understands;
`scripts/update-seed.sh` replaces the seed when they need something newer.
