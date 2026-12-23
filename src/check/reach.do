// Which functions can get to certain imported ones, going by the lines that
// `effects.do` makes. A library in WebAssembly asks this about those that wait
// for JavaScript, as whoever calls them has to wait as well.
//
// It errs on the side of saying yes: a module value that can hold a function
// may hold any function there is.

import { ASYNC, CALLS, FUNCTION, HANDLER, MAKES, OMITS, STARTS, TOUCHES, defaultKey, destructorKey } from "./effects"
import { Program, SEPARATOR } from "./program"
import { CheckedModule } from "./tree"
import { Type } from "./types"

// Stands for whatever function a module value holds.
readonly ANYTHING = "*"

// The keys of all that can get to one of the `goals`, and of the goals.
export function reaching(program: Program, modules: CheckedModule[], goals: string[]): Set<string> {
  // For everything that is used, what uses it.
  users: Map<string, string[]> := {}
  add := (used: string, user: string): none => {
    if known := users.get(used) { known.push(user) } else { users.set(used, [user]) }
  }
  for module of modules {
    for line of module.effects ?? nothing() {
      uses := line.split(SEPARATOR)
      // Positions are only unique within a unit.
      user := if line.startsWith(ASYNC) || line.startsWith(FUNCTION) then module.path + uses[0] else uses[0]
      for index of 1..<uses.length {
        use := uses[index]
        kind := use.substring(0, 1)
        subject := use.substring(use.indexOf(" ") + 1)
        if kind == CALLS {
          add(subject, user)
          called := program.functions.get(subject) else { continue }
          self := called.self else { continue }
          if self.kind == .Interface { for class_ of program.implementors(self) { add("${class_}.${called.name}", user) } }
        } else if kind == OMITS { add(subject, user) }
        else if kind == STARTS { add(module.path + subject, user) }
        else if kind == TOUCHES {
          add(subject, user)
          global := program.globals.get(subject) else { continue }
          for held of holds(program, global.type_!, []) { add(held, user) }
        } else if kind == MAKES {
          at := subject.indexOf(" ")
          given := subject.substring(0, at).split(",")
          class_ := program.classes.get(subject.substring(at + 1)) else { continue }
          add(destructorKey(class_.type_.key), user)
          for field of class_.fields { if field.default_ != none && !given.contains(field.name) { add(defaultKey(class_.type_.key, field.name), user) } }
        }
      }
    }
  }
  found: Set<string> := []
  let queue: string[] = goals.cloneMutable()
  let next = 0
  while next < queue.length {
    key := queue[next]
    next += 1
    if found.has(key) { continue }
    found.add(key)
    if known := users.get(key) { for user of known { queue.push(user) } }
    // Whoever gets to a goal could have left a function that does so.
    if next == queue.length && found.size > goals.length && !found.has(ANYTHING) { queue.push(ANYTHING) }
  }
  return found
}

function nothing(): readonly string[] => []

// What may run through a value of this type: ANYTHING for a function, and the
// destructors of what it lets go of. `within` holds the types already seen.
function holds(program: Program, type_: Type, within: string[]): string[] {
  let found: string[] = []
  add := (more: string[]): none => { for item of more { found.push(item) } }
  case type_.kind {
    .Function -> { return [ANYTHING] }
    .Class | .Struct | .Interface -> {
      if within.contains(type_.key) { return found }
      within.push(type_.key)
      // It knows its function only by a number.
      if type_.key.startsWith(HANDLER) { return [ANYTHING] }
      if type_.kind == .Interface {
        for key of program.implementors(type_) { add(holds(program, program.classes.get(key)!.type_, within)) }
        return found
      }
      class_ := program.classes.get(type_.key) else { return found }
      found.push(destructorKey(type_.key))
      for field of class_.fields { add(holds(program, field.type_, within)) }
    }
    .Union -> {
      if within.contains(type_.key) { return found }
      within.push(type_.key)
    }
    _ -> { }
  }
  for item of type_.args { add(holds(program, item, within)) }
  return found
}
