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
| Incremental C compilation | working; every module is still parsed and checked on each build |

The subset: functions, primitives, strings, classes, structs, enums, arrays,
`T | none`, `Result`, `case`, loops, and modules. Not yet: interfaces, other
unions, lambdas, maps and sets, generics, tuples, destructors, `weak`, C
imports and `std/` packages.

## Use

    doof build .
    build/inca run path/to/main.inca
    build/inca build path/to/main.inca --verbose    # lists what was recompiled

Run every check with `scripts/test.sh`. It needs an installed `doof` and
Clang. Samples in `tests/samples` run under both compilers and must print the
same thing; the Inca side runs under sanitizers and must free every object.
