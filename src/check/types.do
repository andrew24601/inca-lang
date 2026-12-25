// Checked types. Two types are the same exactly when their keys are equal.

import { parseInt } from "std/parse"

export enum Kind {
  // A failed lookup. Accepted everywhere, so one mistake gives one message.
  Unknown,
  None, Never,
  Bool, Byte, Int, Long, Float, Double, Char, String,
  Class, Struct, Enum,
  // A pointer to any class that implements the interface.
  Interface,
  // Two or more alternatives; absence is always an Optional around it.
  Union,
  Function,
  Array, Map, Set, Range,
  // Holds a class, interface, array, map or set without keeping it alive.
  Weak,
  Optional, Result,
  // The type of a binding made by a `Success` or `Failure` pattern.
  Success, Failure,
}

// `SerialValue` is a union with this key, or none.
readonly SERIAL = "SerialValue"
export readonly ISOLATED = "isolated"

export class Type {
  kind: Kind
  // For classes, structs, enums and interfaces, the declaration key.
  key: string
  // Element, present value, alternatives, key and value, success and error, or
  // parameters followed by the result.
  args: Type[] = []
  // Functions only. Not part of the type's identity.
  names: string[] = []
  readonly_: bool = false

  is_(other: Type): bool => kind == other.kind && key == other.key
  isUnknown(): bool => kind == .Unknown
  // An isolated function type is its plain one with this before the key.
  isIsolated(): bool => kind == .Function && key.startsWith(ISOLATED)
  isInteger(): bool => kind == .Byte || kind == .Int || kind == .Long
  isFloating(): bool => kind == .Float || kind == .Double
  isNumeric(): bool => isInteger() || isFloating()
  // Whether `?`, `!`, `??` and binding conditions apply.
  canBeAbsent(): bool => kind == .Optional || kind == .Result
  // Whether taking the value out can fail for more than one reason.
  absentTwice(): bool => canBeAbsent() && args[0].canBeAbsent() && !isValueIn(this)
  isCollection(): bool => kind == .Array || kind == .Map || kind == .Set
  // Class instances behind one plain pointer, told apart by their descriptor.
  isObject(): bool => kind == .Class || kind == .Interface || (kind == .Union && key != SERIAL && args.every(=> it.isObject()))
  result(): Type => args[args.length - 1]
  // The alternatives of a union. Those of SerialValue are not in `args`,
  // because they mention SerialValue itself.
  arms(): Type[] => if key == SERIAL then serialArms() else args
}

export function simple(kind: Kind): Type => Type { kind, key: kind.name }
export readonly PRIMITIVES = ["bool", "byte", "int", "long", "float", "double", "char", "string", "none", "never"]

// For messages, such as "an int" and "1 argument".
export function aType(type_: Type): string {
  name := typeName(type_)
  return (if "aeiouAEIOU".contains(name.substring(0, 1)) then "an " else "a ") + name
}
export function counted(count: int, noun: string): string => if count == 1 then "1 ${noun}" else "${count} ${noun}s"

export function primitive(name: string): Type | none => case name {
  "bool" -> simple(.Bool)
  "byte" -> simple(.Byte)
  "int" -> simple(.Int)
  "long" -> simple(.Long)
  "float" -> simple(.Float)
  "double" -> simple(.Double)
  "char" -> simple(.Char)
  "string" -> simple(.String)
  "none" | "void" -> simple(.None)
  "never" -> simple(.Never)
  "Range" -> simple(.Range)
  "SerialValue" -> serialValue()
  "SerialObject" -> serialObject()
  _ -> none
}

// ---- JSON-shaped values ----

export function serialValue(): Type => optional(Type { kind: .Union, key: SERIAL })
export function serialObject(): Type => mapOf(simple(.String), serialValue(), true)
export function serialArray(): Type => arrayOf(serialValue(), true)
function serialArms(): Type[] => [
  simple(.Bool), simple(.Byte), simple(.Int), simple(.Long), simple(.Float), simple(.Double), simple(.String),
  serialArray(), arrayOf(simple(.Byte), true), serialObject(),
]

// A SerialValue known not to be none. Its numbers are told apart by value.
export function isSerialUnion(type_: Type): bool => type_.kind == .Union && type_.key == SERIAL
export function isSerial(type_: Type): bool => type_.kind == .Optional && isSerialUnion(type_.args[0])

export function nominal(kind: Kind, key: string): Type => Type { kind, key }

export function isTuple(type_: Type): bool => type_.kind == .Struct && type_.key.startsWith("tuple:")

// A union told apart by a descriptor beside the value, not by the object.
export function isMixed(type_: Type): bool => type_.kind == .Union && !type_.isObject()

// Whether string(...) and interpolation accept the type.
export function hasText(type_: Type): bool => case type_.kind {
  .Class | .Interface | .Function | .Weak | .Range | .Success | .Failure | .Never -> false
  .Struct -> isTuple(type_) && type_.args.every(=> hasText(it))
  .Array | .Map | .Set | .Union | .Optional | .Result -> type_.args.every(=> hasText(it))
  _ -> true
}

export function hasUnknown(type_: Type): bool => type_.isUnknown() || type_.args.some(=> hasUnknown(it))

export function arrayOf(element: Type, readonly_: bool): Type {
  prefix := if readonly_ then "!" else ""
  return Type { kind: .Array, key: "${prefix}[${element.key}]", args: [element], readonly_ }
}

export function mapOf(key: Type, value: Type, readonly_: bool): Type =>
  Type { kind: .Map, key: "${if readonly_ then "!" else ""}Map<${key.key},${value.key}>", args: [key, value], readonly_ }

export function setOf(value: Type, readonly_: bool): Type =>
  Type { kind: .Set, key: "${if readonly_ then "!" else ""}Set<${value.key}>", args: [value], readonly_ }

// What a `readonly` field or binding holds: its collections, and those inside
// them, cannot be changed through it.
export function frozen(type_: Type): Type => case type_.kind {
  .Array -> arrayOf(frozen(type_.args[0]), true)
  .Map -> mapOf(type_.args[0], frozen(type_.args[1]), true)
  .Set -> setOf(type_.args[0], true)
  .Optional -> optional(frozen(type_.args[0]))
  .Union -> if isSerialUnion(type_) then type_ else unionOf(type_.args.map((arm): Type => frozen(arm)))
  .Result -> resultOf(frozen(type_.args[0]), frozen(type_.args[1]))
  _ -> type_
}

export function weakOf(target: Type): Type => if target.isUnknown() then target else Type { kind: .Weak, key: "weak(${target.key})", args: [target] }

export function functionOf(params: Type[], result: Type, names: string[], isolated_: bool = false): Type {
  args := params.cloneMutable()
  args.push(result)
  return Type { kind: .Function, key: "${if isolated_ then ISOLATED else ""}(${keyList(params)}):${result.key}", args, names }
}

// Why a value of this type may not be used by two threads at once, as text to
// follow a description of it, or "". `trail` names the field it is in.
// `named` decides about classes, structs and interfaces.
export function crossingProblem(type_: Type, trail: string, named: (type_: Type, trail: string): string): string {
  subject := if trail == "" then ", which " else ", whose field \"${trail}\" "
  case type_.kind {
    .Array | .Map | .Set -> { if !type_.readonly_ { return subject + "can change" } }
    .Function -> { return if type_.isIsolated() then "" else subject + "is not an isolated function" }
    .Weak -> { return subject + "is a weak reference" }
    .Class | .Struct | .Interface -> { return named(type_, trail) }
    _ -> { }
  }
  for arg of type_.args {
    problem := crossingProblem(arg, trail, named)
    if problem != "" { return problem }
  }
  return ""
}

// A type as text that `parseType` reads back. Unlike the key, it includes the
// parameter names of functions, which decide what short lambdas can use.
export function describeType(type_: Type): string {
  let text = "${type_.kind.name}\t${type_.key}\t${if type_.readonly_ then "!" else ""}${type_.args.length}\t${type_.names.length}"
  for name of type_.names { text += "\t" + name }
  for arg of type_.args { text += "\t" + describeType(arg) }
  return text
}

export class TypeReader {
  words: readonly string[]
  let at: int = 0

  word(): string {
    at += 1
    return words[at - 1]
  }

  type_(): Type {
    kind := Kind.fromName(word())!
    key := word()
    let count = word()
    readonly_ := count.startsWith("!")
    if readonly_ { count = count.substring(1) }
    nameCount := parseInt(word())!
    let names: string[] = []
    for _ of 0..<nameCount { names.push(word()) }
    let args: Type[] = []
    for _ of 0..<parseInt(count)! { args.push(type_()) }
    return Type { kind, key, args, names, readonly_ }
  }
}

export function keyList(types: Type[]): string {
  let text = ""
  for type_ of types { text += (if text == "" then "" else ",") + type_.key }
  return text
}

// Flattens nested unions, drops duplicates and moves "none" outside.
export function unionOf(types: Type[]): Type {
  let arms: Type[] = []
  let absent = false
  let pending = types.cloneMutable()
  while pending.length > 0 {
    type_ := pending[0]
    pending = pending.slice(1, pending.length)
    if type_.isUnknown() { return type_ }
    if type_.kind == .None { absent = true }
    else if type_.kind == .Optional { absent = true; pending = concat(type_.args, pending) }
    else if type_.kind == .Union { pending = concat(type_.arms(), pending) }
    else if type_.kind != .Never && !arms.some(=> it.is_(type_)) { arms.push(type_) }
  }
  if arms.length == 0 { return simple(if absent then .None else .Never) }
  // Identity must not depend on the order the arms were written in.
  let keys = arms.map((arm): string => arm.key)
  keys.sort((a, b) => if a < b then -1 else if a > b then 1 else 0)
  let key = ""
  for item of keys { key += (if key == "" then "" else "|") + item }
  // Only a SerialValue gives as many arms as this, unless they are other types.
  serial: Type[] := if arms.length == 10 then serialArms() else []
  isWhole := serial.length > 0 && arms.every((arm): bool => serial.some(=> it.is_(arm)))
  result := if arms.length == 1 then arms[0] else if isWhole then Type { kind: .Union, key: SERIAL } else Type { kind: .Union, key: "(${key})", args: arms }
  return if absent then optional(result) else result
}

function concat(a: Type[], b: Type[]): Type[] {
  result := a.cloneMutable()
  for item of b { result.push(item) }
  return result
}

export function optional(value: Type): Type {
  // A weak reference has its own way to be absent.
  if value.kind == .Weak { return weakOf(optional(value.args[0])) }
  if value.kind == .Optional || value.kind == .None || value.isUnknown() { return value }
  return Type { kind: .Optional, key: "(${value.key})?", args: [value] }
}

export function resultOf(value: Type, error: Type): Type => Type { kind: .Result, key: "Result<${value.key},${error.key}>", args: [value, error] }
export function armOf(kind: Kind, payload: Type): Type => Type { kind, key: "${kind.name}<${payload.key}>", args: [payload] }

// Whether what a layer holds is a value although it could be absent itself: the
// none of a SerialValue is JSON's null, and a Result inside a Result is what an
// operation gave, as opposed to whether it ran.
export function isValueIn(layer: Type): bool => isSerial(layer.args[0]) || layer.kind == .Result && layer.args[0].kind == .Result

// The value left once every absent layer is removed.
export function presentType(type_: Type): Type {
  let current = type_
  while current.canBeAbsent() {
    if isValueIn(current) { return current.args[0] }
    current = current.args[0]
  }
  return current
}

export function typeName(type_: Type): string => case type_.kind {
  .Unknown -> "unknown"
  .Class | .Struct | .Enum | .Interface -> withoutPaths(type_.key)
  .Union -> if isSerialUnion(type_) then SERIAL else joinNames(type_.args, " | ")
  .Function -> "${if type_.isIsolated() then "isolated " else ""}(${joinNames(type_.args.slice(0, type_.args.length - 1), ", ")}): ${typeName(type_.result())}"
  .Map -> "${if type_.readonly_ then "ReadonlyMap" else "Map"}<${joinNames(type_.args, ", ")}>"
  .Set -> "${if type_.readonly_ then "ReadonlySet" else "Set"}<${typeName(type_.args[0])}>"
  .Weak -> "weak ${typeName(type_.args[0])}"
  .Array -> (if type_.readonly_ then "readonly " else "") + (if type_.args[0].kind == .Optional && !isSerial(type_.args[0]) || type_.args[0].kind == .Union || type_.args[0].kind == .Function then "(${typeName(type_.args[0])})[]" else "${typeName(type_.args[0])}[]")
  .Range -> "Range"
  .Optional -> if isSerial(type_) then SERIAL else "${typeName(type_.args[0])} | none"
  .Result -> "Result<${typeName(type_.args[0])}, ${typeName(type_.args[1])}>"
  .Success | .Failure -> "${type_.kind.name}<${typeName(type_.args[0])}>"
  _ -> type_.kind.name.toLowerCase()
}

function joinNames(types: Type[], separator: string): string {
  let text = ""
  for index of 0..<types.length { text += (if index == 0 then "" else separator) + typeName(types[index]) }
  return text
}

// "app/state:Box<lib/a:Item>" reads as "Box<Item>".
export function withoutPaths(key: string): string {
  let text = ""
  let word = ""
  let declared = false
  for index of 0..<key.length {
    c := key[index]
    if c == ':' { word = ""; declared = true }
    else if c == '<' || c == '>' || c == ',' || c == '(' || c == ')' || c == '[' || c == ']' || c == '|' {
      text += (if declared then word else plainName(word)) + string(c) + (if c == ',' then " " else "")
      word = ""
      declared = false
    } else { word += string(c) }
  }
  return text + (if declared then word else plainName(word))
}

// Keys spell built-in types by kind; the language spells simple ones in lower case.
function plainName(word: string): string => case word {
  "Bool" | "Byte" | "Int" | "Long" | "Float" | "Double" | "Char" | "String" | "None" -> word.toLowerCase()
  _ -> word
}
