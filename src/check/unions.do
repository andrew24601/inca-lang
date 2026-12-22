// Unions and interfaces: shared members, `as`, and what a value can hold.

import { AsExpression, SourceSpan } from "../syntax/ast"
import { assignable, convert } from "./expressions"
import { Program } from "./program"
import { Body } from "./scope"
import {
  CaseValue, CaseValueArm, Choice, Clause, Convert, Local, LocalValue, MakeResult, Node, NumberFits, PatternTest, TextLiteral,
} from "./tree"
import { Type, isSerial, isSerialUnion, resultOf, simple, typeName, unionOf } from "./types"

// Whether a value of type `from` might be a `target`, so testing makes sense.
export function mayHold(program: Program, from: Type, target: Type): bool {
  if from.is_(target) { return true }
  if from.kind == .Optional { return target.kind == .None || mayHold(program, from.args[0], if target.kind == .Optional then target.args[0] else target) }
  if target.kind == .Union { return target.arms().every(=> mayHold(program, from, it)) }
  if from.kind == .Union { return from.arms().some(=> mayHold(program, it, target)) }
  if target.kind == .Interface { return from.kind == .Interface || from.kind == .Class && program.conforms(from, target) }
  return from.kind == .Interface && target.kind == .Class && program.conforms(target, from)
}

// Runs `step` once per arm of a union, with the value as that arm.
export function overArms(body: Body, object: Node, span: SourceSpan, step: (present: Node): Node): Node {
  local := body.hidden(object.type_)
  let bindings: Local[] = []
  let values: Node[] = []
  for arm of object.type_.args {
    binding := body.hidden(arm)
    value := step(LocalValue { type_: arm, local: binding })
    if value.type_.isUnknown() { return value }
    bindings.push(binding)
    values.push(value)
  }
  let type_ = unionOf(values.map<Type>((value): Type => value.type_))
  if values.every((value): bool => value.type_.kind == .None) { type_ = simple(.None) }
  let arms: CaseValueArm[] = []
  for index of 0..<values.length {
    arms.push(CaseValueArm {
      tests: [PatternTest { kind: .Is, type_: bindings[index].type_ }], binding: bindings[index], value: convert(body, values[index], type_, span),
    })
  }
  return CaseValue { type_, subject: object, local, arms }
}

export function checkCast(body: Body, as_: AsExpression, value: Node): Node {
  target := body.resolve(as_.targetType)
  if value.type_.isUnknown() || target.isUnknown() { return body.unknown() }
  return cast(body, value, target, as_.span)
}

export function cast(body: Body, value: Node, target: Type, span: SourceSpan): Node {
  from := value.type_
  type_ := resultOf(target, simple(.String))
  success := (node: Node): Node => MakeResult { type_, ok: true, value: node }
  failure := (text: string): Node => MakeResult { type_, ok: false, value: TextLiteral { type_: simple(.String), value: text } }
  if assignable(body.program, from, target) { return success(convert(body, value, target, span)) }
  local := body.hidden(from)
  held := LocalValue { type_: from, local }
  let arms: CaseValueArm[] = []
  if from.isNumeric() && target.isNumeric() {
    choice := Choice {
      type_, clauses: [Clause { value: NumberFits { type_: simple(.Bool), value: held, target } }],
      then_: success(Convert { type_: target, value: held }), else_: failure("Numeric narrowing failed"),
    }
    arms.push(CaseValueArm { tests: [PatternTest { kind: .Any }], binding: none, value: choice })
    return CaseValue { type_, subject: value, local, arms }
  }
  if from.kind == .Optional {
    present := body.hidden(from.args[0])
    arms.push(CaseValueArm { tests: [PatternTest { kind: .Absent }], binding: none, value: failure(if isSerial(from) then "SerialValue narrowing failed" else "Nullable narrowing failed") })
    arms.push(CaseValueArm { tests: [PatternTest { kind: .Present }], binding: present, value: cast(body, LocalValue { type_: present.type_, local: present }, target, span) })
    return CaseValue { type_, subject: value, local, arms }
  }
  if from.kind == .Union || from.kind == .Interface {
    if mayHold(body.program, from, target) {
      binding := body.hidden(target)
      arms.push(CaseValueArm { tests: [PatternTest { kind: .Is, type_: target }], binding, value: success(LocalValue { type_: target, local: binding }) })
    }
    // The numbers in a SerialValue match by value already.
    if target.isNumeric() && from.kind == .Union && !isSerialUnion(from) {
      for arm of from.args {
        if !arm.isNumeric() || arm.is_(target) { continue }
        binding := body.hidden(arm)
        arms.push(CaseValueArm { tests: [PatternTest { kind: .Is, type_: arm }], binding, value: cast(body, LocalValue { type_: arm, local: binding }, target, span) })
      }
    }
    if arms.length > 0 {
      arms.push(CaseValueArm { tests: [PatternTest { kind: .Any }], binding: none, value: failure(if isSerialUnion(from) then "SerialValue narrowing failed" else if target.isNumeric() && from.arms().some(=> it.isNumeric()) then "Numeric narrowing failed" else if from.kind == .Interface then "Interface narrowing failed" else "Union narrowing failed") })
      return CaseValue { type_, subject: value, local, arms }
    }
  }
  if from.kind == .Result { return body.unsupported(span, "\"as\" on a Result is") }
  return body.bad(span, "${typeName(from)} is never ${typeName(target)}${body.program.undeclared(target, from)}")
}
