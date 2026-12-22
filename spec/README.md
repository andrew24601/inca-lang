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
| Facts and sparse headers | working on hand-built declarations |
| Checker, C bodies, runtime library | not started |

Run every check with `scripts/test.sh`. It needs an installed `doof` and Clang.
