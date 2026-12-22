// Whether functions are isolated: they touch no module value that can change,
// and neither does anything they call.
//
// `isolated` is a promise in a function's signature, checked here and relied
// on by its callers. Anything else is looked through, so an isolated function
// may call one that is isolated in fact.
//
// This runs over the whole program once everything is checked, from the lines
// that `effects.do` makes. So a change in one function can turn another into
// an error without that one's unit being checked again.

import { parseInt } from "std/parse"
import { AstLocation, SourceSpan } from "../syntax/ast"
import { ASYNC, CALLS, MAKES, OMITS, TOUCHES, defaultKey, destructorKey } from "./effects"
import { ClassInfo, FunctionInfo, GlobalInfo, Program, SEPARATOR } from "./program"
import { CheckedModule } from "./tree"
import { Type } from "./types"

export function checkIsolation(program: Program, modules: CheckedModule[]): none {
  lines: Map<string, string> := {}
  asyncs: AsyncCall[] := []
  for module of modules {
    for line of module.effects ?? noLines() {
      cut := line.indexOf(SEPARATOR)
      if line.startsWith(ASYNC) { asyncs.push(AsyncCall { file: module.file, at: line.substring(1, cut), uses: line.substring(cut + 1) }) }
      else { lines.set(line.substring(0, cut), line.substring(cut + 1)) }
    }
  }
  judge := Judge { program, lines }
  for key, function_ of program.functions {
    if !function_.declaration.isolated_ || function_.declaration.native_ || function_.generic { continue }
    uses := lines.get(key) else { continue }
    problem := judge.problem(uses)
    if problem != "" { program.error(function_.module, function_.declaration.span, "\"${functionTitle(function_)}\" is not isolated: it ${problem}") }
  }
  for call of asyncs {
    problem := judge.problem(call.uses)
    if problem != "" { program.errorAt(call.file, call.span(), "This \"async\" call is not isolated: it ${problem}") }
  }
}

function noLines(): readonly string[] => []

class AsyncCall {
  file: string
  // Line and column.
  at: string
  uses: string

  span(): SourceSpan {
    colon := at.indexOf(":")
    start := AstLocation { line: parseInt(at.substring(0, colon))!, column: parseInt(at.substring(colon + 1))!, offset: 0 }
    return SourceSpan { start, end: start }
  }
}

// Something still to look into: its uses, and how it was reached.
class Visit {
  uses: string
  path: string
}

class Judge {
  program: Program
  lines: Map<string, string>
  // Known to lead to no problem.
  private clean: Set<string> = []

  // What is wrong with the uses, as text to follow "it", or "". Looks at the
  // nearest uses first, so the explanation is a short one.
  problem(uses: string): string {
    let queue: Visit[] = [Visit { uses, path: "" }]
    seen: Set<string> := []
    let next = 0
    visit := (key: string, path: string): none => {
      if clean.has(key) || seen.has(key) { return }
      seen.add(key)
      if found := lines.get(key) { queue.push(Visit { uses: found, path }) }
    }
    while next < queue.length {
      current := queue[next]
      next += 1
      for use of current.uses.split(SEPARATOR) {
        space := use.indexOf(" ")
        kind := use.substring(0, 1)
        subject := use.substring(space + 1)
        where_ := if current.path == "" && use.substring(1, space) != "0" then " (line ${use.substring(1, space)})" else ""
        if kind == TOUCHES {
          global := program.globals.get(subject) else { continue }
          if global.mutable { return "${current.path}uses the module value \"${globalTitle(global)}\"${where_}, which can change" }
          if !fixed(global.type_!, []) { return "${current.path}uses the module value \"${globalTitle(global)}\"${where_}, whose contents can change" }
          visit(subject, "${current.path}uses \"${globalTitle(global)}\"${where_}, which ")
        } else if kind == OMITS { visit(subject, "${current.path}leaves out an argument${where_} whose default ") }
        else if kind == MAKES {
          at := subject.indexOf(" ")
          given := subject.substring(0, at).split(",")
          class_ := program.classes.get(subject.substring(at + 1)) else { continue }
          visit(destructorKey(class_.type_.key), "${current.path}makes a \"${class_.name}\"${where_}, whose destructor ")
          for field of class_.fields {
            if field.default_ == none || given.contains(field.name) { continue }
            visit(defaultKey(class_.type_.key, field.name), "${current.path}makes a \"${class_.name}\"${where_}, where the default of \"${field.name}\" ")
          }
        } else if kind == CALLS {
          called := program.functions.get(subject) else { continue }
          for target of targets(called) {
            declaration := target.declaration
            if declaration.isolated_ { continue }
            path := "${current.path}calls \"${functionTitle(target)}\"${where_}, which "
            if declaration.native_ { return path + "is imported without \"isolated\"" }
            visit(target.key, path)
          }
        }
      }
    }
    for key of seen { clean.add(key) }
    return ""
  }

  // What a call may run. For a method of an interface, that is the method of
  // every class that has it.
  private targets(called: FunctionInfo): FunctionInfo[] {
    self := called.self else { return [called] }
    if self.kind != .Interface { return [called] }
    let found: FunctionInfo[] = []
    for class_ of program.implementors(self) {
      if method := program.functions.get("${class_}.${called.name}") { found.push(method) }
    }
    return found
  }

  // Whether nothing in a value of this type can change. `within` holds the
  // types being decided, since one can contain itself.
  private fixed(type_: Type, within: string[]): bool {
    case type_.kind {
      .Array | .Map | .Set -> { if !type_.readonly_ { return false } }
      .Class | .Struct | .Interface -> {
        if within.contains(type_.key) { return true }
        within.push(type_.key)
        if type_.kind == .Interface { return program.implementors(type_).every((key): bool => fixed(program.classes.get(key)!.type_, within)) }
        class_ := program.classes.get(type_.key)!
        if class_.declaration.native_ { return class_.declaration.nativeIsolated }
        return class_.fields.every((field): bool => !field.mutable && fixed(field.type_, within))
      }
      // What a function does is looked into where it is made.
      .Function -> { return true }
      .Union -> {
        if within.contains(type_.key) { return true }
        within.push(type_.key)
      }
      _ -> { }
    }
    return type_.args.every((item): bool => fixed(item, within))
  }
}

function functionTitle(function_: FunctionInfo): string =>
  if class_ := function_.owner then "${class_.name}.${function_.name}" else function_.name

// A module value's own name, or `Class.name`.
function globalTitle(global: GlobalInfo): string => global.key.substring(global.module.path.length + 1)
