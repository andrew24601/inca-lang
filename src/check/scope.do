// Shared state while checking one function body.

import { SourceSpan, TypeAnnotation } from "../syntax/ast"
import { Bindings, ClassInfo, Module, Program } from "./program"
import { Local, Node, ScalarLiteral, Yield } from "./tree"
import { presentType, Type, simple, typeName } from "./types"

export class LoopScope {
  id: int
  label: string | none
}

// A block that gives a value with `yield`.
export class YieldScope {
  // What the values are probably to be.
  let hint: Type | none
  // How many loops are around it. It cannot leave those.
  loops: int
  yields: Yield[] = []
  spans: SourceSpan[] = []
}

export class Body {
  program: Program
  module: Module
  // The class whose members are visible without `this`.
  class_: ClassInfo | none = none
  hasThis: bool = false
  // The function being checked, as `Class.method` for methods.
  name: string = "<module>"
  // Not known yet while a lambda's result is being inferred.
  let result: Type
  let inferring: bool = false
  // An `async` block, which ends with `yield` instead of `return`.
  asyncBlock: bool = false
  bindings: Bindings = {}
  // The body a lambda is written in, and what the lambda uses from it.
  outer: Body | none = none
  captures: Local[] = []
  let usesThis: bool = false
  // Innermost last.
  scopes: Map<string, Local>[] = []
  loops: LoopScope[] = []
  yielding: YieldScope[] = []
  let nextId: int = 0

  error(span: SourceSpan, message: string): none { program.error(module, span, message) }

  // Reports a problem and stands in for the expression that has it.
  // For what is unclear only because of an error reported before.
  unclear(expected: Type | none, span: SourceSpan, message: string): Node {
    if type_ := expected && type_.isUnknown() && program.diagnostics.length > 0 { return unknown() }
    return bad(span, message)
  }

  bad(span: SourceSpan, message: string): Node {
    error(span, message)
    return ScalarLiteral { type_: simple(.Unknown), text: "0" }
  }

  // Stands in for an expression whose problem is already reported.
  unknown(): Node => ScalarLiteral { type_: simple(.Unknown), text: "0" }

  unsupported(span: SourceSpan, what: string): Node => bad(span, "${what} not supported yet")

  // The function this is in, looking out of lambdas.
  functionName(): string => outer?.functionName() ?? name

  open(): none { scopes.push({}) }
  close(): none { _ := scopes.pop() }

  resolve(annotation: TypeAnnotation): Type => program.resolveType(annotation, module, bindings)

  useThis(): none {
    usesThis = true
    if enclosing := outer { enclosing.useThis() }
  }

  freshId(): int {
    if enclosing := outer { return enclosing.freshId() }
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
    enclosing := outer else { return none }
    local := enclosing.find(name) else { return none }
    if local.mutable { local.shared = true }
    if !captures.some(=> it.id == local.id) { captures.push(local) }
    return local
  }

  mismatch(span: SourceSpan, actual: Type, expected: Type): Node =>
    bad(span, "Expected ${typeName(expected)}, got ${typeName(actual)}${program.undeclared(actual, expected)}${copied(actual, presentType(expected))}")
}

// What to add to an error if a copy of the collection would do.
function copied(actual: Type, expected: Type): string {
  if !expected.isCollection() || actual.kind != expected.kind || actual.readonly_ == expected.readonly_ { return "" }
  for index of 0..<actual.args.length { if !actual.args[index].is_(expected.args[index]) { return "" } }
  return "; use \".${if expected.readonly_ then "cloneReadonly" else "cloneMutable"}()\""
}
