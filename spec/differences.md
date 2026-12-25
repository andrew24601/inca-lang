# Differences from doof

Source files end in `.inca`. The compiler also accepts `.do`, but one module
may not exist under both names.

## Not supported

These parse, and are reported as "not supported":

- actors (`Actor<T>`, `retire`). There is no plan to add them.
- `post`, `tryPost` and `dispatch` on a function, and `takeFirstCompleted`.
  See "Calls on the main thread".
- `<-` before a block, as in `let x <- { yield 1 }`
- `.metadata`
- `...Source` field inclusion
- static interface members, static fields of generic
  classes, defaults on interface methods, spread in map literals,
  and top-level statements
- `Result.unwrapOr`; use `??`
- `mock import`. There is no plan to add it: give the code under test its
  dependency as an interface or a function instead.

## Limits

- An expression, a type or a block can be nested about 500 levels deep, and a
  chain such as `a + b + c` can have 1,000 operands. More is an error.
- `12abc`, `0x` and `1.5e` are errors, as are `''` and `'ab'`. Doof reads the
  first three as a number and a name.
- An escape in a string or character that does not exist, such as `\q` or
  `\u{41}`, is an error. In doof the backslash is dropped.
- A literal beyond the greatest `float` or `double` is an error, not infinity.
- `++` and `--` are errors, also in `--1`; write `- -1`.
- An arm of a `case` that can never run is an error, as earlier ones match all
  that it does. So is an empty range, such as `5..1`. A `_` after arms that name
  every value is allowed. In a generic body, arms with types are not compared.
- An enum variant without a value cannot follow one with the greatest `int`.
- A type cannot have the name of a built-in one, such as `string`.
- A string has at most 2,147,483,647 bytes, an array as many elements, and a map
  or set 536,870,912 entries. More is a panic.
- A stack overflow in a program is reported as a panic, but `catchPanic` cannot
  catch it.

## Projects

- Keys of `doof.json` that Inca reads must have the right type, and `target`
  must be one that Doof knows. A key that looks misspelled gives a warning.
`inca run`, `build`, `check` and `emit` take a file, a directory, or nothing for
the project around the working directory, as `doof` does.

- For a project, everything goes in `build/inca-program`. For a file it goes in
  `build` beside that file.
- For the target `macos-app`, `build` also makes `<executable>.app` beside the
  program, and `run` runs that. Its resources are links into the project, so
  changes to them need no build. It has no signature of its own and ignores
  entitlements; `inca package` makes the one to give away.

## Running tests

`inca test` finds, names and chooses tests as `doof test` does, and runs each in
a process of its own, in the project's directory. All tests of a project are
built into one program, in `build/inca-tests`, so choosing others builds nothing.

- Files that end in `.test.inca` have tests too.
- Without a `doof.json` around it, a directory is a project by itself.
- There is no `--coverage`, `--json`, `--report-json` or `--selection-json`.
- `INCA_CFLAGS` applies, so `-fsanitize=address,undefined` checks the tests'
  memory. Give such a build its own directory with `-o`.

## Threads

`async f(x)` works out `x`, then runs `f` on a pool with a thread for each
processor, and gives a `Promise` at once. Doof's scheduler limits, actor
mailboxes and deadlock detection have no counterpart:

- `Promise.get` runs the work itself if no thread has begun it, and otherwise
  waits. Promises stay with the code that started the work, so waits cannot form
  a circle, however deeply work starts other work.
- As in doof, `get` gives the result once, and a panic in the work ends the
  program. That is so even when the waiting code is inside `catchPanic`.
- Work goes on if its promise is dropped. It does not keep the program alive,
  unless it has an `onComplete`: when `main` returns, other work that has not
  begun is dropped. If some is still
  running, the program ends without running the destructors of module values.
- The environment variable `INCA_THREADS` sets the number of threads.
- An `async` block may do without `yield`. It then gives a `Promise<none>`. In
  doof it must yield.

### Calls on the main thread

`promise.onComplete(f)` works as in doof: `f` is called once, on the main
thread, from its event loop or after `main` has returned.

For anything else that work tells the main thread, there is a type of its own.
In doof any function can be posted to, from anywhere.

```
progress := onMain((percent: int): none => println("${percent}%"))
work := async { progress.post(50); yield compute() }
```

- `onMain(f)` gives a `MainHandler<T>`, where `T` is what `f` takes. `async` work
  may be given one, though not `f` itself.
- `post` returns at once and gives nothing back. Work can therefore never wait
  for the main thread, which may be waiting for that work.
- What isolated code posts must be fixed all the way down, like what `async`
  work is given, because the poster can keep it.
- Only the main thread can call `onMain` and `onComplete`. The compiler checks
  this, as part of `isolated`.
- As in doof, what was posted is delivered in order by `runMainEventLoop` or
  `drainMainEventLoop`. After `main` returns, that goes on only until every
  `onComplete` has been called. Anything still waiting then is dropped.

Reference counts are atomic, and generated code changes them only through
`INCA_RETAIN` and `INCA_RELEASE`, or their `_PRESENT` forms where the type has
no `none`. Weak references are guarded by a lock. Nothing else in the runtime is
shared, because threads only share objects that do not change.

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

Reading JSON with `fromSerialValue` counts as calling the defaults of the fields
that it may leave out.

For an imported C function, `isolated` is its author's promise. The
function may have shared state if it guards it, as time-zone conversion does.

- Naming a function in isolated code counts as calling it, as in
  `items.map(touch)`. Doof checks only lambdas and direct calls there.
- `async` needs a block, or a call to a function by name.

### What `async` work may be given

No object that can change may be reachable from two threads. So the arguments
of an `async` call, and the object whose method it calls, must be fixed all the
way down: no `let` fields, no arrays, maps or sets that are not `readonly`, no
weak references, and no promises. The classes in them need isolated
destructors, because either thread may be the last to let go. This is judged
over the whole program, like `isolated`, and never causes a recompile.

The same goes for what an `async` block uses from around it, including `this`.
It cannot use a `let` variable of the function it is in.

The result has no such rule. The work is over by then, so whoever takes the
result is its only owner.

### Isolated function types

`isolated (x: int): int` is the type of a function that may go to another
thread and run there. Doof has no such type. There a function belongs to the
domain that made it, and calling it from another panics.

- A lambda or named function becomes one where that type is expected. It must
  then be isolated, and capture only values that `async` work may be given.
- It can be used as a plain function, but not the reverse.
- A plain function never goes to another thread, so any function that code can
  call is safe for it to call.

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

- Exported functions and methods state their return type. So does any function
  that ends in `=> value`, unless that is a call. (Doof already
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
- `int(x)` and `long(x)` of a number that does not fit give the nearest one that
  does, and 0 for NaN. `byte(x)` keeps the low 8 bits of `int(x)`. `x as int` is
  a `Failure` instead.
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
- Arrays have methods that doof does not. The first four need a mutable
  array.
  - `pushAll(values)` adds every element of another array, `readonly` or not, at
    the end. `items.pushAll(items)` doubles the array.
  - `insert(index, value)` moves the elements from `index` on up by one. An index
    equal to the length adds at the end; any other outside the array is a panic.
  - `removeAt(index)` returns the element it takes out, and moves later ones
    down. An index outside the array is a panic, as for `items[index]`.
  - `clear()` takes out all elements, and keeps the capacity for new ones. Every
    holder of the array sees it empty, unlike after `items = []`.
  - `findIndex(predicate)` is the index of the first element that matches, or -1.
    The predicate is as for `find`.
  - `last()` is the last element, or `none` if there is none. In an array of
    `T | none`, a last element that is `none` looks the same.
- Mutable maps and sets also have `clear()`, which does as for arrays.

- `catchPanic` works as in doof, but objects held by the calls that a panic
  abandons are never freed, and their destructors do not run. So a panic is for
  mistakes in the program, and `Result` for failures that are expected. Catch
  panics where a program or a test begins, not in a loop that runs for long:
  each one caught may leak. `INCA_CHECK_LEAKS` cannot tell such objects from
  other leaks. Once a panic was caught it says that it was skipped if objects
  remain, and does not fail.
- The error bound by `value := result else error { }` is `E | none` when the
  success value can itself be `none`, as `none` also reaches the block.

## C imports

    import function hypotenuse(a: double, b: double): double from "<math.h>" as hypot
    import function greet(name: string): string from "greet.h"

- A quoted header is found relative to the importing file, and a `.c` file with
  the same name beside it is compiled into the program. So is a `.m` file, in
  Objective-C without automatic reference counting. Without `from`, the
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
  or `.m` file recompiles them; editing a header that those include does not, so
  use a clean build after that.
- `INCA_LDFLAGS` adds linker flags.

- The `doof.json` nearest to the module names `frameworks` and `linkLibraries`
  under `build.native`. Entries under `macos` are added. Other keys of `native`,
  such as `sourceFiles`, are ignored: C code is found beside its header.
- `--release` defines `NDEBUG`, as doof does when it packages a program.
- If `doof.json` names the file being built as its `entry`, its `resources`
  appear beside the program as links, not copies.

C++ cannot be imported, as doof's `import class` and names with `::` do. Inca
needs no C++ compiler. A C++ library can be used through C functions:

- Declare them in a `.h` file, as `extern "C"` where C++ reads it, and define
  them in C++.
- Hold an object as a `long`, in a class whose destructor calls the function
  that deletes it. `std/game` does this with Objective-C objects.
- Build the C++ code as a library of its own. Name it in `linkLibraries`,
  followed by `c++`, and say where it is with `INCA_LDFLAGS="-L<directory>"`.
- No C++ exception may leave these functions, and a panic in an Inca function
  that they call does not run the destructors of C++.

## Packages

`inca package` reads the same settings in `doof.json` as `doof package`, takes
the same options, and makes the same things: an optimized program with its
resources in `dist`, or for the target `macos-app` a signed and archived bundle.

- The program is built in `build/inca-package`, without link-time optimization.
  That made Inca itself 3% faster, but the build of a large game six times slower.
- Code that nothing uses is left out, and so are the names of local functions.
  `build/inca-package/release/program` still has them, for reading crash reports
  of that package. The next package replaces it.
- On macOS a program is signed ad hoc after it is stripped. With `--sign` it is
  signed as an application is, with the hardened runtime and the manifest's
  identifier, and notarized if a profile is named. A program outside a bundle
  cannot have Apple's approval stapled to it, so a Mac checks it online the
  first time it runs. Doof has no `--sign`.
- Resources that an earlier package put into `dist`, and that are no longer
  listed, are deleted from there. `.DS_Store` files are left out.
- An application is compiled for its `minimumSystemVersion`, so the compiler
  warns about calls that such a system does not have.
- There are no `embeddedLibraries`, or patterns
  such as `*.png` in `resources`. The `DOOF_MACOS_...` variables are not read.

## iOS

`"target": "ios-app"` in `doof.json`, or the option `--target ios-app`, makes an
application for iPhone and iPad with Xcode's SDK. `build.iosApp`, the
`--ios-...` options and the defaults are Doof's, and so are the parts
`iosSimulator` and `iosDevice` of `build.native`.

- `inca run` uses the simulator that runs, or else starts an iPhone with the
  newest iOS. `--ios-device` can name a simulator too. The program's output
  appears here, but Apple's tool does not pass on its exit code.
- For a device, `--ios-destination device` needs a provisioning profile. Inca
  takes the one on this Mac that fits best, and an identity that is part of it.
- `inca package` always makes an `.ipa` file for devices, without
  `--ios-destination`. It needs an Ad Hoc profile. There are no packages for the
  App Store.
- There is no `std/uikit`. `std/game` has the screen, and `main()` need not know
  that UIKit runs already: `app.run()` returns after `app.stop()`, and the
  application ends with `main()`. A program without `std/game` has no window,
  unless its own C or Objective-C code defines `inca_run_program`; see
  `runtime/inca.h`.
- One finger is the mouse button `Other`, as in Doof. Two fingers give separate
  `Pan` and `Magnify` events, where Doof puts both into `Magnify`; the pan goes on
  by itself if it was fast. Nothing is drawn in the background.
- The icon is one PNG file, which is scaled to 1024 by 1024. `infoPlist` can
  replace `UILaunchScreen`, `UIDeviceFamily` and the orientations, which are all
  allowed otherwise, but for upside down on an iPhone.
- iOS cannot start other programs, so `run` and the like of `std/os` fail, and
  `platform()` is `"ios"`. `inca test` runs tests on the Mac.

## WebAssembly

`"target": "wasm"` in `doof.json`, or the option `--target wasm`, compiles with
Emscripten (`emcc`, or what `EMCC` names) for 32-bit WebAssembly.
`--target native` goes against the manifest. The parts of `build.native` under
`wasm` count, instead of those under `macos`. The result is a `.wasm` file and a
`.js` file that loads it, which stay together; in Doof it is only the first.

- An entry with `main()` is a program for Node.js. `inca run` and
  `inca test --target wasm` work, with the real files, variables and exit code.
  `inca test` is native without the option, whatever the manifest says.
- An entry without `main()` is a library. JavaScript can call its exported
  functions, for which it needs neither Node.js nor files:

      const load = require("./marks.js")        // in a page: the global incaLoad
      const library = await load(host)
      library.add(1, 2)

- Arguments are given in order, and those with a default may be left out.
  Arguments and results cross as JSON, by the rules of `fromSerialValue` and
  `toSerialObject`; what has no JSON form is an error when the library is
  built. A `long` beyond 2^53 loses digits in JavaScript.
- A `Failure` is thrown as an `Error`, whose `value` is what the failure holds.
  A panic is thrown too, and the library goes on. Only a panic in `async`
  work, or a stack overflow, ends it: then every call throws.
- The library calls JavaScript through C functions that a header declares with
  `INCA_HOST`; see `runtime/inca.h` and `tests/wasm`. `host` has functions by
  these names, or is a function that returns them. It is given `text`, which
  reads a string argument, and `give`, which makes a string to return.
- `INCA_HOST_ASYNC` is for a function that may return a promise. Inca code
  waits for it as for any other call, and a rejected promise is a panic. This
  needs JavaScript Promise Integration (JSPI): `load` fails without it.
- An exported function that can get to one of these returns a promise itself,
  and the others do not. Inca decides that when it builds, erring towards a
  promise. It does not see a call that other C code makes; there,
  waiting ends the library with an error that says so.
- Functions that return promises run one after another, in the order of the
  calls. While one waits, a call to any other function throws. A host function
  that the library waits for must not await the library, as neither could
  finish: that call fails. In a browser this is only noticed until the host
  function first awaits something; after that, both wait forever.
- There are no threads. `async` work runs when something waits for it. In a
  library all of it, and every `onComplete` and `post`, is done before a call
  returns. Timers of `std/event` run only in `runMainEventLoop`, which does not
  let JavaScript continue meanwhile.
- `load(host, { wasm })` takes the bytes of the `.wasm` file, or a
  `WebAssembly.Module`, where the `.js` file cannot find it by itself.

## Interfaces

A class is an interface only if it says so, as in `class Circle implements Shape`.
Doof accepts any class with the right members. Here an unrelated class that
happens to have them is no part of an exhaustive `case`, and a missing member
is reported at the class. Code that names its interfaces works in both.

- A struct names the interfaces of the bounds it meets (`T: Shape`), but is
  still not a value of them. Doof accepts no `implements` on a struct.
- A value of one interface is not one of another, even if that has fewer
  members. `as` and `case` find out whether its class implements both.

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
