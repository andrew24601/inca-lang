// What each separately checked piece of a program depended on.
//
// A unit is a module, or one instance of a generic declaration. While a unit
// is being checked or emitted, every question it asks about a declaration
// elsewhere is recorded here. A later build asks the same questions again: if
// all the answers are the same, so is the unit's C. See
// spec/incremental-model.md.

export class Unit {
  // The module path or the instance's key.
  key: string
  // The file the unit's code is in; empty for tuples, which have none.
  file: string
  questions: Set<string> = []
  // Generic instances it needs to exist, in the order it asked for them.
  needs: Set<string> = []
}

export class Recorder {
  // Nothing is recorded without a unit, as when declarations are resolved:
  // that work is repeated in every build.
  let unit: Unit | none = none

  // `file` is where the declaration in question is. A unit's own file needs
  // no questions, because the unit depends on all of it.
  ask(file: string, question: string): none {
    if current := unit && current.file != file { current.questions.add(question) }
  }

  need(what: string): none { if current := unit { current.needs.add(what) } }

  // Runs work whose answer is recorded as a whole, or that is always redone.
  // Restore the result with `resume`.
  pause(): Unit | none {
    current := unit
    unit = none
    return current
  }

  resume(paused: Unit | none): none { unit = paused }
}
