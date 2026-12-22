# Threads in Inca: `async`, `onMain`, `isolated`

Inca runs `async` work on real OS threads: a pool with one thread per processor
(`INCA_THREADS` overrides). There are no actors.

## `async`

```inca
isolated function sum(span: Span): long { ... }

work := async sum(Span { from: 0, to: 1000 })   // arguments evaluated now; Promise<long> at once
total := work.get()!                            // get() returns a Result; ! propagates

block := async {                                // a block may yield a value...
  yield compute()
}
fire := async { log() }                         // ...or not: then it is Promise<none>
```

- `async` takes a block, or a call to a function by name.
- `Promise.get()` runs the work itself if no thread has begun it, else waits.
  It gives the result once. Waits cannot form a cycle.
- A panic in the work ends the program, even inside `catchPanic`.
- A dropped promise's work still runs, but does not keep the program alive
  unless it has an `onComplete`. When `main` returns, unstarted work is dropped.
- `promise.onComplete((result) => ...)` calls back once, on the main thread,
  from the event loop or after `main` returns.

### What `async` work may be given

No changeable object may be reachable from two threads. Arguments of an
`async` call (and the receiver of a method call, and anything an `async` block
captures, including `this`) must be fixed all the way down:

- no `let` fields, no non-`readonly` arrays/maps/sets, no `weak` references, no promises;
- classes reached need isolated destructors;
- an `async` block cannot use a `let` local of the enclosing function.

Convert a mutable array with `items.cloneReadonly()`. Design data passed to
workers as classes/structs without `let` fields. Results have no such rule.

## `isolated`

`isolated` means safe to call from several threads. The compiler checks, over
the whole program, that the function (and everything it calls, including
implementors behind interfaces, constructors, omitted defaults and destructors)
uses no module value or static field that can change. A `:=` array at module
level counts as changeable; a `readonly` one does not. A callee need not be
marked `isolated` if it is in fact. Naming a function in isolated code counts as
calling it (`items.map(touch)`).

For imported C/C++ functions, `import isolated function ...` is the author's promise.

### Isolated function types

`isolated (x: int): int` is a function value that may go to another thread.
A lambda or named function converts to it where that type is expected; it must
then be isolated and capture only values `async` work may be given. An isolated
function type can be used as a plain one, not the reverse.

## Talking to the main thread: `onMain`

Doof's `post`/`tryPost`/`dispatch` on functions are not supported. Instead:

```inca
import { runMainEventLoop, retainMainEventLoop } from "std/event"

progress := onMain((percent: int): none => println("${percent}%"))   // MainHandler<int>
hold := retainMainEventLoop()
work := async {
  progress.post(50)
  yield compute()
}
work.onComplete((result) => { println("done ${result!}"); _ := hold.release() })
runMainEventLoop()
```

- `onMain(f)` returns `MainHandler<T>` where `T` is what `f` takes. Give the
  handler (not `f`) to `async` work.
- `post` returns at once and gives nothing back, so work can never wait on the
  main thread.
- What is posted must be fixed all the way down.
- Only the main thread may call `onMain` and `onComplete` (checked by the compiler).
- Posts are delivered in order by `runMainEventLoop` / `drainMainEventLoop`.
  After `main` returns they continue only until every `onComplete` has run;
  anything left is dropped.

## Memory

Reference counts are atomic. Weak references are guarded by a lock. Nothing else
in the runtime is shared, because threads only share objects that do not change.
