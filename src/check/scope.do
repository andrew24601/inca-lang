// Shared state while checking one function body.

import { SourceSpan } from "../syntax/ast"
import { ClassInfo, Module, Program } from "./program"
import { Local, Node, ScalarLiteral } from "./tree"
import { Type, simple, typeName } from "./types"

export class LoopScope {
  id: int
  label: string | none
}

export class Body {
  program: Program
  module: Module
  // The class whose members are visible without `this`.
  class_: ClassInfo | none = none
  hasThis: bool = false
  result: Type
  // Innermost last.
  scopes: Map<string, Local>[] = []
  loops: LoopScope[] = []
  let nextId: int = 0

  error(span: SourceSpan, message: string): none { program.error(module, span, message) }

  // Reports a problem and stands in for the expression that has it.
  bad(span: SourceSpan, message: string): Node {
    error(span, message)
    return ScalarLiteral { type_: simple(.Unknown), text: "0" }
  }

  unsupported(span: SourceSpan, what: string): Node => bad(span, "${what} not supported yet")

  open(): none { scopes.push({}) }
  close(): none { _ := scopes.pop() }

  freshId(): int {
    nextId += 1
    return nextId
  }

  // A local the source does not name.
  hidden(type_: Type): Local => Local { name: "it", id: freshId(), type_ }

  define(name: string, type_: Type, mutable: bool, span: SourceSpan, parameter: bool = false): Local {
    local := Local { name, id: freshId(), type_, mutable, parameter }
    if name == "_" { return local }
    scope := scopes[scopes.length - 1]
    if scope.has(name) { error(span, "\"${name}\" is already declared in this scope") }
    if type_.kind == .None { error(span, "\"${name}\" would hold no value") }
    scope.set(name, local)
    return local
  }

  find(name: string): Local | none {
    let index = scopes.length - 1
    while index >= 0 {
      if local := scopes[index].get(name) { return local }
      index -= 1
    }
    return none
  }

  mismatch(span: SourceSpan, actual: Type, expected: Type): Node =>
    bad(span, "Expected ${typeName(expected)}, got ${typeName(actual)}")
}
