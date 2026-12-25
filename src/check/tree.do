// The checked program body: what the checker hands to the C emitter.
//
// Every expression knows its type, conversions are explicit, and names are
// resolved, so the emitter makes no language decisions.

import { SourceSpan } from "../syntax/ast"
import { Unit } from "./units"
import { Type } from "./types"

export class Local {
  name: string
  // Unique within its function.
  id: int
  type_: Type
  mutable: bool = false
  parameter: bool = false
  // Changed by, or visible to, a lambda: it lives in a cell they all share.
  let shared: bool = false
}

// Text is a complete C literal.
export class ScalarLiteral { type_: Type; text: string }
export class TextLiteral { type_: Type; value: string }
export class NoneValue { type_: Type }
export class EnumValue { type_: Type; name: string }
export class LocalValue { type_: Type; local: Local }
export class ThisValue { type_: Type }
export class GlobalValue { type_: Type; key: string; line: int }
export class FieldValue { type_: Type; object: Node; owner: Type; name: string }
export class IndexValue { type_: Type; object: Node; index: Node; line: int }
// What a pattern binding stands for, or a Result known to have it.
export class PayloadValue { type_: Type; object: Node; failed: bool = false }
export class RangeValue { type_: Type; start: Node; end: Node; inclusive: bool }
export class RangeBound { type_: Type; range: Node; upper: bool }

// A call to a function in the program. An argument of `none` was omitted, and
// the callee's module supplies it. `async_` is where an `async` is that this
// call starts, and its argument the function to run.
export class ProgramCall { type_: Type; key: string; receiver: Node | none; args: (Node | none)[]; line: int; let async_: SourceSpan | none = none }
// A call to the runtime library, by C name.
export class RuntimeCall { type_: Type; name: string; args: Node[]; located: bool = false; line: int = 0 }
export class ArrayPush { type_: Type; array: Node; value: Node }
export class ArrayPop { type_: Type; array: Node }
export class ArrayInsert { type_: Type; array: Node; index: Node; value: Node; line: int }
export class ArrayRemove { type_: Type; array: Node; index: Node; line: int }
// `Kind.fromName(...)` and `Kind.fromValue(...)`.
export class EnumLookup { type_: Type; what: string; value: Node }
// `Kind.values()`, in the order they are declared.
export class EnumValues { type_: Type }
export class ArrayFind { type_: Type; array: Node; value: Node; contains: bool }
// `call` calls `callback`.
export class CatchPanic { type_: Type; callback: Node; call: ValueCall }
export class PanicCall { type_: Type; message: Node; line: int }

// With `whenHeld`, the value is a Result local: its success is the field's
// value, and a failure means the field was not given.
export class SetField { name: string; value: Node; whenHeld: bool = false }
export class Construct { type_: Type; fields: SetField[]; line: int = 0 }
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

// The same C representation under another type.
export class Recast { type_: Type; value: Node }
// Puts a value into a mixed union.
export class Widen { type_: Type; value: Node }
// Whether a number converts to `target` and back unchanged.
export class NumberFits { type_: Type; value: Node; target: Type }
export class MakeWeak { type_: Type; value: Node }
// `T | none`, or `Result<T, none>` to tell expired from absent.
export class ReadWeak { type_: Type; value: Node }

// Steps to run before a value exists.
export class BlockValue { type_: Type; steps: Step[]; value: Node }
// Steps that each end in a `Yield`, which gives the value, or never end.
export class YieldBlock { type_: Type; steps: Step[] }
// `value` is evaluated when the lambda is made; without one, the enclosing
// function's local is copied, or shared if it can change.
export class Capture { local: Local; value: Node | none = none }
// `isolated_` is where it is written, if its type is an isolated one.
export class LambdaNode { type_: Type; params: Local[]; captures: Capture[]; this_: Type | none; body: Step[]; isolated_: SourceSpan | none = none }
export class ValueCall { type_: Type; callee: Node; args: Node[] }

// A set is a map whose keys have no values.
export class MapValue { type_: Type; keys: Node[]; values: Node[] }
export enum MapAction { Has, Get, Set, Delete }
export class MapCall { type_: Type; action: MapAction; map: Node; args: Node[] }
export class ArraySort { type_: Type; array: Node; compare: Node }

export type Node =
  ScalarLiteral | TextLiteral | NoneValue | EnumValue | LocalValue | ThisValue | GlobalValue | FieldValue | IndexValue |
  PayloadValue | RangeValue | RangeBound | ProgramCall | RuntimeCall | ArrayPush | ArrayPop | ArrayInsert | ArrayRemove | EnumLookup | EnumValues | ArrayFind | PanicCall | CatchPanic |
  Construct | MakeResult | ArrayValue | Convert | ToText | JoinText | UnaryNode | BinaryNode | Equality | IsAbsent |
  ShortCircuit | Choice | CaseValue | Unwrap | Coalesce | Chain | AsOptional | Recast |
  Widen | NumberFits | MakeWeak | ReadWeak | BlockValue | YieldBlock | LambdaNode | ValueCall | MapValue | MapCall | ArraySort

// One `&&` operand of a condition: a plain test, or a binding that holds when
// its value is present.
export class Clause { value: Node; binding: Local | none = none }

export enum PatternKind { Any, Equal, Between, Absent, Present, Success, Failure, Is }
export class PatternTest { kind: PatternKind; low: Node | none = none; high: Node | none = none; inclusive: bool = true; type_: Type | none = none }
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
export class ForMap { id: int; key: Local; value: Local | none; map: Node; body: Step[]; then_: Step[] }
export class Return { value: Node | none }
export class Leave { loop: int; again: bool }
// Ends the innermost `YieldBlock`.
export class Yield { let value: Node }
export class Group { body: Step[] }

export type Step =
  Declare | Evaluate | Assign | Update | If | Guard | CaseStep | While | ForRange | ForArray | ForMap | Return | Leave | Yield | Group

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
  // One instance of a generic declaration, in a C file of its own.
  instance: bool = false
  // Its body is C, so it is an adapter and nothing else.
  native_: bool = false
  // Its C from an earlier build is still right, so bodies were not checked.
  reused: bool = false
  // What its functions reach, as `effects.do` describes.
  let effects: readonly string[] | none = none
  unit: Unit
  let functions: CheckedFunction[] = []
  // Defaults of fields by type key, and of parameters by function key.
  fieldDefaults: Map<string, CheckedDefault[]> = {}
  paramDefaults: Map<string, CheckedDefault[]> = {}
  destructors: Map<string, Step[]> = {}
  let globals: CheckedGlobal[] = []
  let types: Type[] = []
}
