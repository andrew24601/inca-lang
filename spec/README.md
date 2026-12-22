# Inca

A statically typed language close to [doof](../../doof-lang/spec), compiled to
plain C11. The aim is the smallest possible incremental rebuild: an edit
recompiles only the C files whose meaning changed.

Unless [differences.md](differences.md) says otherwise, doof's specification
applies. [incremental-model.md](incremental-model.md) defines facts, layouts
and generated headers.

## Status

| Part | State |
|---|---|
| Lexer, AST, parser | working, taken from doof at `bad7c56` |
| Layout store | working |
| Facts and sparse headers | working |
| Checker, C bodies, runtime | working for the subset below |
| Incremental C compilation | working |
| Incremental checking | working; unchanged modules are loaded without function bodies, and reused unless an answer they relied on changed |

The subset is the language itself: functions and lambdas, primitives, strings,
classes, structs, enums, interfaces, unions, tuples, generics, arrays, maps,
sets, `T | none`, `Result`, `weak`, destructors, `case`, generated JSON, modules
and imports from C and C++.
[differences.md](differences.md) lists what is missing, and
[standard-library.md](standard-library.md) the `std/` packages.

## Self-hosting

The compiler's source is the part of the language that doof and Inca share, so
either can build it:

    scripts/self-host.sh --release    # leaves a compiler in build/self/compiler

The doof-built compiler builds a second one, and that builds a third. The
script fails unless both are made of exactly the same C. Doof is still needed
to get the first compiler. The four host functions in `src/host/native_host.h`
serve both languages.

Building the compiler (16,700 lines with its library, 80 C files, unoptimized,
single runs on one machine):

| Build | doof | Inca |
|---|---|---|
| From nothing | 13.8 s | 0.5 s |
| Change one message in a function | 3.0 s | 0.14 s |
| Add a field to `FunctionInfo`, used throughout | 7.1 s | 0.14 s |

The self-built compiler is about as fast as the doof-built one, and uses about
half the memory. It never frees its declarations, which refer to each other in
cycles, so it is not itself checked for leaks.

## A real program

A large game written for doof compiles as it is, its Metal viewer included,
with the C++ and Objective-C++ code of `std/game` and `std/image`. Drawn without
a window, 13 frames from six points in the game are the same PNG files, byte
for byte, as with doof. The program has not been played in its window yet.

Of its 3,599 tests 3,595 pass, also under the address and undefined-behaviour
sanitizers. The other four divide by zero, which panics
here and gives 0 with doof on Apple silicon.

That program is 2,134 generated C and C++ files. With the optimized compiler,
single runs:

| Build | Compiled | Time |
|---|---|---|
| From nothing | 2,134 | 5.9 s |
| No change | 0 | 0.28 s |
| Change a function body | 1 | 0.47 s |
| Add a field to a class that 715 files name | 1 | 0.47 s |
| Add a variant to an enum | 2 | 0.50 s |

Doof took 6 min 15 s from nothing, on a machine that was also busy with other
work, so read that only as a rough comparison.

## Use

    doof build .
    build/inca run path/to/main.inca
    build/inca build path/to/main.inca --verbose    # lists what was recompiled

[bench](../bench/README.md) has incremental build times for 2,000 modules.

`--full` ignores what earlier builds found out. The result must be the same,
and `scripts/test-incremental.sh` checks that with random edits and builds
killed part of the way.

Run every check with `scripts/test.sh`. It needs an installed `doof` and
Clang. Samples in `tests/samples` run under both compilers and must print the
same thing; the Inca side runs under sanitizers and must free every object.
The compiler's unit tests run under both as well. Doof's own tests of its standard library, copied to
`tests/std`, run against Inca's (`scripts/test-std.sh`, or `--doof` for the original).
