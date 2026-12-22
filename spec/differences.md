# Differences from doof

Source files end in `.inca`. The compiler also accepts `.do`, but one module
may not exist under both names.

## Not supported

These parse, and are reported as "not supported":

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

## Evaluation and arguments

- Operands and arguments are evaluated strictly left to right, and each keeps
  the value it had when it was evaluated. In doof, C++ decides the order.
- An argument cannot change during a call. Doof passes strings and structs as
  C++ references, so `holder.replace(holder.name)` can see its own parameter
  change when it assigns `name`. Inca keeps the original value alive instead.
- Shifts use the low 5 bits of the count (6 for `long`), and integer overflow
  wraps.

`tests/samples/order` shows these cases.

## Unchanged on purpose

Interfaces stay closed-world: a `case` that names every implementor is
exhaustive and needs no wildcard. Such a `case` depends on the full set of
implementors; ordinary calls through the interface do not.

## Representation

- Classes are reference counted. Cycles leak unless broken with `weak`.
- An enum variant's C value is chosen by the layout store. The declared backing
  value is data, read through the owning module.
