// The checked program body: what the checker hands to the C emitter.
//
// Every expression knows its type, conversions are explicit, and names are
// resolved, so the emitter makes no language decisions.

import { Type } from "./types"

export class Local {
  name: string
  // Unique within its function.
  id: int
  type_: Type
  mutable: bool = false
  parameter: bool = false
}

// Text is a complete C literal.
export class ScalarLiteral { type_: Type; text: string }
export class TextLiteral { type_: Type; value: string }
export class NoneValue { type_: Type }
export class EnumValue { type_: Type; name: string }
export class LocalValue { type_: Type; local: Local }
export class ThisValue { type_: Type }
export class GlobalValue { type_: Type; key: string }
export class FieldValue { type_: Type; object: Node; owner: Type; name: string }
export class IndexValue { type_: Type; object: Node; index: Node; line: int }
export class PayloadValue { type_: Type; object: Node }
export class RangeValue { type_: Type; start: Node; end: Node; inclusive: bool }
export class RangeBound { type_: Type; range: Node; upper: bool }

// A call to a function in the program. An argument of `none` was omitted, and
// the callee's module supplies it.
export class ProgramCall { type_: Type; key: string; receiver: Node | none; args: (Node | none)[]; line: int }
// A call to the runtime library, by C name.
export class RuntimeCall { type_: Type; name: string; args: Node[]; located: bool = false; line: int = 0 }
export class ArrayPush { type_: Type; array: Node; value: Node }
export class ArrayPop { type_: Type; array: Node }
export class ArrayFind { type_: Type; array: Node; value: Node; contains: bool }
export class PanicCall { type_: Type; message: Node; line: int }

export class SetField { name: string; value: Node }
export class Construct { type_: Type; fields: SetField[] }
export class MakeResult { type_: Type; ok: bool; value: Node | none }
export class ArrayValue { type_: Type; elements: Node[] }

// A numeric conversion.
export class Convert { type_: Type; value: Node }
export class ToText { type_: Type; value: Node }
export class JoinText { type_: Type; parts: Node[] }

export class UnaryNode { type_: Type; operator: string; operand: Node }
// Operands already share the type the operation works at.
export class BinaryNode { type_: Type; operator: string; left: Node; right: Node; line: int }
export class Equality { type_: Type; left: Node; right: Node; negated: bool }
export class IsAbsent { type_: Type; value: Node; negated: bool }
export class ShortCircuit { type_: Type; and: bool; left: Node; right: Node }

export class Choice { type_: Type; clauses: Clause[]; then_: Node; else_: Node }
export class CaseValue { type_: Type; subject: Node; local: Local; arms: CaseValueArm[] }
export class Unwrap { type_: Type; value: Node; line: int }
export class Coalesce { type_: Type; value: Node; present: Local; result: Node; fallback: Node }
// `receiver?.…`: `body` runs with `present` bound, and its value is wrapped.
export class Chain { type_: Type; receiver: Node; present: Local; body: Node }
export class AsOptional { type_: Type; value: Node }

export type Node =
  ScalarLiteral | TextLiteral | NoneValue | EnumValue | LocalValue | ThisValue | GlobalValue | FieldValue | IndexValue |
  PayloadValue | RangeValue | RangeBound | ProgramCall | RuntimeCall | ArrayPush | ArrayPop | ArrayFind | PanicCall |
  Construct | MakeResult | ArrayValue | Convert | ToText | JoinText | UnaryNode | BinaryNode | Equality | IsAbsent |
  ShortCircuit | Choice | CaseValue | Unwrap | Coalesce | Chain | AsOptional

// One `&&` operand of a condition: a plain test, or a binding that holds when
// its value is present.
export class Clause { value: Node; binding: Local | none = none }

export enum PatternKind { Any, Equal, Between, Absent, Present, Success, Failure }
export class PatternTest { kind: PatternKind; low: Node | none = none; high: Node | none = none; inclusive: bool = true }
export class CaseValueArm { tests: PatternTest[]; binding: Local | none; value: Node }
export class CaseArmStep { tests: PatternTest[]; binding: Local | none; body: Step[] }

export class Declare { local: Local; value: Node }
export class Evaluate { value: Node }
export class Assign { target: Node; value: Node }
// `target = target <operator> value`, evaluating the target's parts once.
export class Update { target: Node; operator: string; value: Node; type_: Type; line: int }
export class If { clauses: Clause[]; then_: Step[]; else_: Step[]; failure: Local | none = none }
export class Guard { value: Node; binding: Local | none; failure: Local | none; else_: Step[] }
export class CaseStep { subject: Node; local: Local; arms: CaseArmStep[] }
export class While { id: int; clauses: Clause[]; body: Step[]; update: Step[]; then_: Step[] }
export class ForRange { id: int; local: Local; range: Node; body: Step[]; then_: Step[] }
export class ForArray { id: int; local: Local; array: Node; body: Step[]; then_: Step[] }
export class Return { value: Node | none }
export class Leave { loop: int; again: bool }
export class Group { body: Step[] }

export type Step =
  Declare | Evaluate | Assign | Update | If | Guard | CaseStep | While | ForRange | ForArray | Return | Leave | Group

export class CheckedFunction {
  key: string
  // Set for methods.
  self: Type | none
  params: Local[]
  result: Type
  body: Step[]
}

export class CheckedDefault { name: string; type_: Type; value: Node }

export class CheckedGlobal { key: string; type_: Type; value: Node }

export class CheckedModule {
  // Module path without extension; also the first half of declaration keys.
  path: string
  file: string
  let functions: CheckedFunction[] = []
  // Defaults of fields by type key, and of parameters by function key.
  fieldDefaults: Map<string, CheckedDefault[]> = {}
  paramDefaults: Map<string, CheckedDefault[]> = {}
  let globals: CheckedGlobal[] = []
  let types: Type[] = []
}
