# Differences from doof

Source files end in `.inca`. The compiler also accepts `.do`, but one module
may not exist under both names.

## Not supported

These parse, and will be reported as "not supported" once there is a checker:

- actors (`Actor<T>`, `retire`). There is no plan to add them.
- `async`, `Promise<T>`
- generated `toSerialObject` / `fromSerialValue`, and `.metadata`
- `<tag/>` calls, `Stream<T>`, and `...Source` field inclusion

`isolated` and `async` are likely to return, without actors. Until then:

- `isolated` is accepted, and is an explicit part of a function's signature.
  It is never inferred, because inferring it would let a change deep in one
  module alter the signature of functions elsewhere.
- Reference counting goes through `INCA_RETAIN` and `INCA_RELEASE`. Counts are
  not atomic today, and generated code must not assume that.

## Rules that keep edits local

- Exported functions and methods state their return type. (Doof already
  treats an omitted one as `none`.)
- An exported binding may omit its type only when its initializer is a literal
  or a construction.

## Unchanged on purpose

Interfaces stay closed-world: a `case` that names every implementor is
exhaustive and needs no wildcard. Such a `case` depends on the full set of
implementors; ordinary calls through the interface do not.

## Representation

- Classes are reference counted. Cycles leak unless broken with `weak`.
- An enum variant's C value is chosen by the layout store. The declared backing
  value is data, read through the owning module.
