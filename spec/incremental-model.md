# Incremental model

## Facts

A module reads other modules only through `Facts` (`src/facts/facts.do`), which
records each answer. The record is the module's complete dependency list, and
its generated header is that record written as C. If the record is unchanged,
so is the header.

| Fact | Contents | Recorded by |
|---|---|---|
| `field` | offset, slot id, C type, mutability | reading or writing the field |
| `variant` | C value | naming the variant |
| `function` | signature, including `isolated` | calling it |
| `size` | struct capacity and alignment | storing the struct by value |
| `trivial` | whether the struct may be copied as bytes | copying it without its owner |
| `required` | fields with no default | constructing the type |
| `variants`, `implementors` | the whole closed set | an exhaustive `case` only |

A pointer to a class, or a struct passed to a function, needs only its name.
That is a forward declaration, not a fact. `Facts.mention` covers types that a
module names without asking anything about them.

Asking for something that does not exist also records a fact ("missing"), so
adding it later is noticed.

## Layouts

`src/layout/` keeps one record per type between builds.

- A live field never moves while its size and alignment stay the same.
- A new field takes the first gap that fits: padding, a removed field's space,
  or spare room at the end. Otherwise the type grows.
- Slot ids identify fields in construction masks. A field keeps its id while it
  stays in place. Ids of removed or moved fields can be reused, because every
  module that used the old field sees a changed fact and is rebuilt.
- Struct capacity includes spare room in development builds, since growing a
  struct affects every module that stores it by value. Class sizes are private
  to the owner.
- With `keepRemoved`, removed ranges and ids are not reused. A running program
  that accepts new code will need this.
- Release builds start from an empty store and add no spare room, so their
  layout depends only on the source.

The store is saved only after a successful build.

## Generated headers

- One header per C file. Headers include only the runtime header.
- A class view ends after its last used field, and never exposes a size.
- A struct view is padded to the full capacity and alignment when the module
  stores it by value.
- Structs are passed by pointer and returned through a leading out-pointer. The
  platform calling convention depends on a struct's field types, so two
  different views passed by value could disagree.
- Offsets, sizes and alignments are asserted in the header at compile time.
- Everything is compiled with `-fno-strict-aliasing`.
