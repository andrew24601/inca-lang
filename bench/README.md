# Incremental build benchmark

    scripts/bench.sh          # 2,000 modules, optimized compiler, about 20 s
    scripts/bench.sh 200      # quick version; also part of scripts/test.sh

`generate.do` writes a program shaped like a large game: wide state classes and
60-variant enums used everywhere, and many small modules that each touch a few
fields. It records what every module uses, so `main.do` can apply an edit and
demand the exact sets of checked modules and recompiled C files. Afterwards the edited program must
print the same as a clean build of the same source, and free every object.

## Results

22 December 2026, Apple M5 Pro (15 cores), Apple Clang 21, `-O0` C.
2,000 modules, 115,000 lines. One run; times are end to end. The two JSON rows were
added later, when the other edits took up to 0.02 s longer than shown.

| Edit | Checked | C files compiled | Time |
|---|---|---|---|
| Clean build | all | all | 4.6 s |
| Nothing | 0 | 0 | 0.16 s |
| A comment | 1 | 0 | 0.18 s |
| Function body | 1 | 1 | 0.28 s |
| Default value | 1 | 1 | 0.28 s |
| Add a field to a shared class | 1 | 1 | 0.29 s |
| Remove an unused field | 1 | 1 | 0.28 s |
| Add an enum variant, with 3 exhaustive `case` users | 4 | 4 | 0.28 s |
| Change a field's type, with 9 users | 10 | 10 | 0.30 s |
| Add a defaulted parameter, with 5 callers | 6 | 6 | 0.29 s |
| Grow a struct within its spare room | 1 | 1 | 0.27 s |
| Grow a struct beyond it, with 214 holders | 215 | 215 | 0.76 s |
| Add a class that implements an interface | 3 | 5 | 0.33 s |
| Use a generic function with a new type | 2 | 2 | 0.28 s |
| Change a generic function's body, with 2 instances | 3 | 2 | 0.28 s |
| Add a method to a class behind an interface | 1 | 1 | 0.28 s |
| Add a field to a class kept as JSON | 3 | 3 | 0.30 s |
| Add a class to an interface kept as JSON | 5 | 6 | 0.30 s |
| Add a module and a call to it | 2 | 3 | 0.30 s |

The five files for a new implementor are its own, the interface's dispatch, the
module that creates it, one `case` that names every implementor, and the
program's entry file. The modules that only call through the interface are left
alone.

A one-body edit splits into: load 70 ms, check 31 ms, layout 15 ms, compare
facts 17 ms, emit 12 ms, save 19 ms, compile 35 ms, link 71 ms. Checking every
module on each build took 0.81 s for the same edit.

Loading, checking declarations and linking still grow with the size of the
program.

Generated headers have a median of 3.4 KB and total 7.7 MB. The C files have a
median of 6.3 KB.

## Limits

- The program is synthetic. Interfaces, generics and lambdas appear in about
  one feature module in 20; maps, sets, mixed unions and C imports do not.
- Objects have no debug information, which would make compiling and linking
  slower.
- The edits run in one fixed order.
