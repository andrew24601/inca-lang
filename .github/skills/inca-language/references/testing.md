# Testing Inca code

## Test files

- Put tests in files ending `.test.inca` (or `.test.do`).
- Tests are **exported** top-level functions whose names start with `test`,
  with no parameters, no type parameters, returning `none`.
- A test passes if it returns, fails if it panics (`assert`, `Assert.*`, `panic`, `!` on a `Failure`).
- Each test runs in its own process, in the project directory.

```inca
import { Assert } from "std/assert"
import { add } from "./math"

export function testAdd(): none {
  Assert.equal(add(1, 2), 3)
  Assert.equal(add(5, -2), 3, "negative operand")
}
```

## Assert (`std/assert`)

All take an optional `message` and leave `source: SourceLocation = @caller` implicit.

```
Assert.equal<T>(actual, expected)          Assert.notEqual<T>(actual, expected)
Assert.isTrue(value)                       Assert.isFalse(value)
Assert.approxEqual(actual: double, expected: double, tolerance = 0.000001)
Assert.arrayEqual<T>(actual: readonly T[], expected: readonly T[])
Assert.mutableArrayEqual<T>(actual: T[], expected: readonly T[])
Assert.setEqual / mutableSetEqual, Assert.mapEqual / mutableMapEqual
Assert.contains / notContains<T>(values: readonly T[], item)
Assert.mutableArrayContains / mutableArrayNotContains
Assert.stringContains / stringNotContains(value, part)
Assert.fail(message)
```

`assert(condition, message)` is built in.

Checking for a failure (there is no `is` operator and no `as` on a `Result`):

```inca
case parse("bad") {
  _: Success -> Assert.fail("expected a failure"),
  f: Failure -> Assert.equal(f.error, .InvalidFormat)
}
```

No `mock import`: pass dependencies in as interfaces or functions, and use e.g.
`ScriptedRandom.values([...])` from `std/random` for deterministic randomness.

## Running

```bash
inca test                         # every test in the project around this directory
inca test src/math.test.inca      # one file
inca test src                     # tests under a directory
inca test math                    # ids ("file.test.inca::testName") containing "math"
inca test --filter Negative       # also require this in the name
inca test --exact-filter src/math.test.inca::testAdd
inca test --list
```

Without a `doof.json`, a directory is a project by itself. All tests build into
one program in `build/inca-tests`, so selecting different tests does not
rebuild. There is no `--coverage` or JSON output.

## Memory and UB checks

```bash
INCA_CFLAGS="-fsanitize=address,undefined" inca test -o build/asan
INCA_CHECK_LEAKS=1 inca run       # exit 86 and "leak: N objects still alive" if objects remain
```

Reference cycles leak unless broken with `weak`. Objects held by frames that a
panic abandons (inside `catchPanic`) are never freed. If some remain after a
caught panic, the check prints `leak check skipped: ...` and does not fail, so
use `Result` for expected failures and `catchPanic` only at the edge of a
program or in tests.
