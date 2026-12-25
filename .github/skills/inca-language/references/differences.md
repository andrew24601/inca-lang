# How Inca differs from Doof

Condensed from `spec/differences.md`, which is authoritative. Anything
not listed behaves as in Doof.

## Files and modules

- `.inca` extension (`.do` accepted; not both for one module).
- Module paths start from the entry file's folder, not a package root.

## Not supported (parse, then error "not supported")

- Actors (`Actor<T>`, `retire`) — no plan to add.
- `post`, `tryPost`, `dispatch` on functions; `takeFirstCompleted` — use `onMain`.
- `<-` before a block.
- `.metadata`; `...Source` field inclusion.
- Static interface members; static fields of generic classes; default methods
  on interfaces; spread in map literals; top-level statements.
- `Result.unwrapOr` (use `??`).
- `mock import` — no plan to add.

## Rules that keep edits local

- `++` and `--` are errors, also in `--1`; write `x += 1` and `- -1`.
- Exported functions and methods state their return type. So does any function
  that ends in `=> value`, unless that is a call.
- A field may omit its type only when its default is a literal, a construction,
  a call of a function/static method with a stated return type, or a module
  value/field of known type. `count = 1 + 2` needs `count: int = 1 + 2`.
- An exported binding may omit its type only with a literal or construction.

## Evaluation

- Operands and arguments evaluate strictly left to right.
- An argument cannot change during a call (Inca keeps the original alive).
- `\` or `%` by zero panics (Doof: undefined / 0 on Apple silicon).
- Shifts use the low 5 bits of the count (6 for `long`); integer overflow wraps.
- `int(x)` and `long(x)` of a number that does not fit give the nearest one that
  does, and 0 for NaN; `x as int` is a `Failure` instead.
- Escapes that do not exist (`"\q"`, `"\u{41}"`) are errors.

## Types

- `readonly` collections are read-only all the way in. A mutable `T[]` does not
  convert to `readonly T[]`; use `.cloneReadonly()`.
- A generic body is checked once per set of type arguments actually used, not
  on its own. An unused generic function is not checked at all, so write a test
  that instantiates it.
- Mixed elements do not infer a union: `xs: (int | string)[] := [1, "a"]`.
- Looping over a mutable collection visits the elements it had when the loop began.
- Arrays also have `pushAll(values)`, `insert(index, value)`, `removeAt(index): T`,
  `clear()` (keeps the capacity), `findIndex(predicate): int` (-1 if none) and
  `last(): T | none`. A bad index panics; `insert` allows one equal to the
  length. Mutable maps and sets have `clear()` too. Doof has none of these.
- `value := result else error { }` binds `error` as `E | none` when the success
  type can itself be `none`.
- `implements` is required: a class with the right members is not an interface
  it does not name (Doof: matched by shape). Also on structs that meet a bound
  `T: I`. A value of one interface becomes another only with `as` or `case`.
- An arm of a `case` that earlier arms make useless is an error, and so is an
  empty range. A `_` after arms that name every value is allowed.
- Interfaces stay closed-world: a `case` naming every implementor is exhaustive.

## Generated JSON

Same output as Doof, nearly always the same messages. Wrong JSON for an
optional inside an array (`(int | none)[]`) is a `Failure` (Doof panics).
Generic classes can be serialized; structs may be part of a union. A type with
no JSON form is reported at the field that causes it.

## Representation (useful for debugging)

- Classes are reference counted; cycles leak unless broken with `weak`.
- A union of classes/interfaces is one pointer; other unions are a type id and a value.
- Each generic instance and each interface's dispatch is its own C file.
- Generated C is in `build/inca-program/dev/c/`.

## Threads, packages, tests

See [concurrency.md](./concurrency.md), [cli-and-projects.md](./cli-and-projects.md)
and [testing.md](./testing.md).
