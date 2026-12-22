# Differences from doof

Source files end in `.inca`. The compiler also accepts `.do`, but one module
may not exist under both names.

## Not supported

These parse, and are reported as "not supported":

- actors (`Actor<T>`, `retire`). There is no plan to add them.
- `async` before a block, and `Promise.onComplete`
- `.metadata`
- `<tag/>` calls, and `...Source` field inclusion
- static interface members, static fields of generic
  classes, defaults on interface methods, spread in map literals,
  and top-level statements
- `as` on a `Result`
- `Result.unwrapOr`

Threads are likely to return, without actors. Until then:

- `async f()` calls `f` at once, on the same thread, and gives a `Promise` that
  already has its result. A panic in `f` is therefore not turned into a
  `Failure`. As in doof, `get` gives the result once.
- Function values have no owner yet. In doof one belongs to the domain that
  made it, and calling it from another panics. With no threads, `async` work
  can call the functions it is given.
- Reference counting goes through `INCA_RETAIN` and `INCA_RELEASE`, or
  their `_PRESENT` forms where the type has no `none`. Counts are
  not atomic today, and generated code must not assume that.

## Isolated functions

`isolated` means safe to call from several threads. For code in Inca, the
compiler checks that:

- the function uses no module value or static field that can change, or whose
  contents can. A `:=` array counts as changeable, and a `readonly` one does not.
- the same holds for all it calls, including every class behind an interface,
  constructors, defaults that it leaves out, and destructors of what it makes.

A called function need not say `isolated` if it is so in fact, as in doof. This
is worked out separately from signatures, so it never causes a recompile. The
callee of `async` is checked in the same way.

For an imported C or C++ function, `isolated` is its author's promise. The
function may have shared state if it guards it, as time-zone conversion does.

- Naming a function in isolated code counts as calling it, as in
  `items.map(touch)`. Doof checks only lambdas and direct calls there.
- A function that is received, as a parameter or in a field, may be called, and
  nothing checks what it does. Its type does not say whether it is isolated.
- `async` arguments are not checked yet. Doof refuses those that can change,
  such as `int[]`.

## Generated JSON

`toSerialObject`, `fromSerialValue`, `SerialValue` and `Serializable` work as in
doof, with the same output and nearly always the same messages. The code for a
type is generated only if the program uses it, in C files of its own.

- Wrong JSON for an optional value inside an array, such as `(int | none)[]`,
  is a `Failure`. Doof panics.
- A tuple of the wrong size is reported as "Expected tuple of length N".
- Generic classes can be read and written, and structs may be part of a union.
- A type without a JSON form is reported at the field that causes it.
- `parseJsonValue` refuses JSON nested more than 10,000 levels deep.

## Rules that keep edits local

- Exported functions and methods state their return type. (Doof already
  treats an omitted one as `none`.)
- A field may omit its type when its default is a literal, a construction, a
  call of a function or static method that states its return type, or a module
  value or field with a known type. Anything that would need checking, such as
  `1 + 2`, needs a type.
- An exported binding may omit its type only when its initializer is a literal
  or a construction.

## Modules

- Module paths start from the entry file's folder, not from a package. A
  relative import may leave that folder; messages then show the file as
  `../lib/a.inca`.

## Evaluation and arguments

- Operands and arguments are evaluated strictly left to right, and each keeps
  the value it had when it was evaluated. In doof, C++ decides the order.
- An argument cannot change during a call. Doof passes strings and structs as
  C++ references, so `holder.replace(holder.name)` can see its own parameter
  change when it assigns `name`. Inca keeps the original value alive instead.
- Dividing by zero with `\` or `%` panics. In doof it is undefined in C++, and
  gives 0 for `\` on Apple silicon, so a program may do it without notice.
- Shifts use the low 5 bits of the count (6 for `long`), and integer overflow
  wraps.

`tests/samples/order` shows these cases.

## Types

- `readonly` fields and bindings make their collections read-only all the way
  in, as in doof. A local one may also view an existing mutable collection,
  which others can still change. Inca does not yet reject one that holds a class with `let`
  fields, or change the arguments of a generic class.
- A generic body is checked once for each set of type arguments it is used
  with, not on its own. An unused generic function is not checked, and an
  operation is allowed if every type actually used supports it.
- Elements of different types do not make a union by themselves:
  `xs: (int | string)[] := [1, "a"]` needs its annotation.
- Looping over a mutable array, map or set visits the elements it had when the
  loop began.

- `catchPanic` works as in doof, but objects held by the calls that a panic
  abandons are never freed, and their destructors do not run.
- The error bound by `value := result else error { }` is `E | none` when the
  success value can itself be `none`, as `none` also reaches the block.

## C imports

    import function hypotenuse(a: double, b: double): double from "<math.h>" as hypot
    import function greet(name: string): string from "greet.h"

- A quoted header is found relative to the importing file, and a `.c` file with
  the same name beside it is compiled into the program. Without `from`, the
  function is declared from its Inca signature.
- Numbers, `bool`, `char` and enums pass as their C types. A `string` argument
  is a `const char *` lent for the call. A returned `const char *` is copied, so
  C keeps ownership; NULL is `none`, or an empty string if the type has no
  `none`. Collections and functions pass as pointers from `inca.h`.
- A C function may return an `inca_string *` or `inca_array *` that it made; the
  caller takes it over. NULL is `none` when the type allows that.
  `INCA_STRING_OF(text)->length` is the length of a lent string, which may
  contain zeros.
- A generic import, such as `function sin<T: float | double>(x: T): T from
  "<tgmath.h>"`, calls the same C name for every type, so that name should be a
  type-generic macro.
- Structs, classes and other unions cannot cross.
- Only one generated file includes the header. Editing the header or its `.c`
  file recompiles them; editing a header that those include does not, so use a
  clean build after that.
- `INCA_LDFLAGS` adds linker flags.

## C++ imports

    import class Shop from "shop.hpp" as store::Shop { count(): int }
    import function open(name: string): Result<Shop, string> from "shop.hpp" as store::open

An import is C++ if it is a class, or if its name has `::` or its header ends in
`.hpp`. Doof's native C++ code mostly works unchanged. The compiler writes one
C++ file per importing module that converts the arguments and results. Only that
file includes the headers, so changing one recompiles that file and nothing
else. A program without such imports needs no C++ compiler.

- `doof_runtime.hpp` is a small stand-in for doof's: `Result`, `Success`,
  `Failure`, `callback` and `panic`. C++ code cannot use more of doof's runtime.
- Strings and arrays are copied in both directions. An array that C++ changes
  does not change for the caller, and a string or array passed to C++ lives only
  as long as the call, so C++ must not keep a reference to it. In doof it may.
- Numbers, `bool`, `char`, strings, imported classes, arrays of those, and
  functions using them can cross. So can `T | none` for strings, classes and
  arrays, and a returned `Result`.
- An object that C++ hands out twice is not equal to itself: each time gives a
  new reference to it.
- A panic leaves C++ calls without running their destructors.
- The `doof.json` nearest to the module names its `sourceFiles`, `frameworks`,
  `linkLibraries`, and in `extraCopyPaths` the headers to watch. Entries under
  `macos` are added. Other keys of `native`, such as `pkgConfig`, are ignored.
- If `doof.json` names the file being built as its `entry`, its `resources`
  appear beside the program as links, not copies.

## Unchanged on purpose

Interfaces stay closed-world: a `case` that names every implementor is
exhaustive and needs no wildcard. Such a `case` depends on the full set of
implementors; ordinary calls through the interface do not.

## Representation

- Classes are reference counted. Cycles leak unless broken with `weak`.
- A union of classes and interfaces is one pointer. Any other union is a type
  id and a value, with structs kept in a separate object.
- Each generic instance is a C file of its own, and so is each interface's
  dispatch. A new implementor recompiles the dispatch and the `case`s that name
  every implementor, and not the callers.
- An enum variant's C value is chosen by the layout store. The declared backing
  value is data, read through the owning module.
