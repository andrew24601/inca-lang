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
| `function` | signature | calling it |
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

## Reusing checked modules

A unit is a module, or one instance of a generic. While a unit is checked and
emitted, every question it asks about other declarations is recorded
(`src/check/units.do`). The next build answers the same questions again
(`src/check/answers.do`) and reuses the unit's C file if no answer changed.

| Question | Asked by |
|---|---|
| `declared`, `imports` | every module, about how its own declarations and imports resolve |
| `template` | using a generic |
| `member` | naming a field, method or static |
| `shape`, `required` | destructuring; constructing |
| `variant`, `variants`, `texts` | naming a variant; an exhaustive `case`; `.value` |
| `backings` | reading an enum from JSON |
| `hashable`, `conforms` | map keys; use as an interface, which the class must name |
| `implementors` | an exhaustive `case` over an interface |
| `classes` | reading or writing an interface as JSON |
| `fact` | emitting C; one for each recorded fact |

Rules:

- `@caller` is filled in by the caller, so the answers about a function, a
  field or a class tell such a default apart from an ordinary one. The default
  of an ordinary one stays with its owner and is not part of any answer.
- A question must cover everything the code that asked it looked at. Covering
  more only causes extra checking. Covering less is a bug that leaves stale C.
- A changed file is always checked. An unchanged one is loaded without its
  function bodies, which are read again only if it needs checking.
- `implementors` and `fact` can only be answered once all types and layouts are
  known. Units for which one changed are then checked in a second pass.
- Reading and writing JSON are generic functions, so each type has one unit for
  each direction. Adding a field to a class checks its module and those two.
  Defaults stay with the owner, so changing one checks only its module.
- A reused unit also lists the generic instances it needs, since nothing else
  would ask for them.
- Whether functions are isolated depends on what they reach through the whole
  program, so it is no unit's question. Each unit saves one line for every
  function: what it calls, touches and makes (`src/check/effects.do`). Once all
  units are checked or reused, `src/check/isolation.do` follows these lines
  from each isolated function and `async` call. An edit can therefore make a
  function elsewhere an error without that one being checked again, and adding
  or removing `isolated` affects no other module's C.
- If the program has an error, or something relied on turns out differently, no
  file has been touched yet. The build starts again from the full sources, which
  also gives messages their exact positions.

`units.txt` (questions, fingerprints of the answers, units and what
their functions reach) and `sources.txt`
(declarations) hold this between builds. `units.txt` is deleted before the first
generated file changes and written last, so an interrupted build is followed by
a full one. So is a change of compiler.

Files are recognized by size and modification time. Answers are compared by
64-bit fingerprints.
