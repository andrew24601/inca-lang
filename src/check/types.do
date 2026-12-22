// Checked types. Two types are the same exactly when their keys are equal.

export enum Kind {
  // A failed lookup. Accepted everywhere, so one mistake gives one message.
  Unknown,
  None, Never,
  Bool, Byte, Int, Long, Float, Double, Char, String,
  Class, Struct, Enum,
  Array, Range,
  Optional, Result,
  // The type of a binding made by a `Success` or `Failure` pattern.
  Success, Failure,
}

export class Type {
  kind: Kind
  // For classes, structs and enums, the declaration key.
  key: string
  // Element, present value, or success and error types.
  args: Type[] = []
  readonly_: bool = false

  is_(other: Type): bool => kind == other.kind && key == other.key
  isUnknown(): bool => kind == .Unknown
  isInteger(): bool => kind == .Byte || kind == .Int || kind == .Long
  isFloating(): bool => kind == .Float || kind == .Double
  isNumeric(): bool => isInteger() || isFloating()
  // Whether `?`, `!`, `??` and binding conditions apply.
  canBeAbsent(): bool => kind == .Optional || kind == .Result
}

export function simple(kind: Kind): Type => Type { kind, key: kind.name }
export readonly PRIMITIVES = ["bool", "byte", "int", "long", "float", "double", "char", "string", "none", "never"]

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
  _ -> none
}

export function nominal(kind: Kind, key: string): Type => Type { kind, key }

export function arrayOf(element: Type, readonly_: bool): Type {
  prefix := if readonly_ then "readonly " else ""
  return Type { kind: .Array, key: "${prefix}[${element.key}]", args: [element], readonly_ }
}

export function optional(value: Type): Type {
  if value.kind == .Optional || value.kind == .None || value.isUnknown() { return value }
  return Type { kind: .Optional, key: "(${value.key})?", args: [value] }
}

export function resultOf(value: Type, error: Type): Type => Type { kind: .Result, key: "Result<${value.key},${error.key}>", args: [value, error] }
export function armOf(kind: Kind, payload: Type): Type => Type { kind, key: "${kind.name}<${payload.key}>", args: [payload] }

// The value left once every absent layer is removed.
export function presentType(type_: Type): Type {
  let current = type_
  while current.canBeAbsent() { current = current.args[0] }
  return current
}

export function typeName(type_: Type): string => case type_.kind {
  .Unknown -> "unknown"
  .Class | .Struct | .Enum -> type_.key.substring(type_.key.indexOf(":") + 1)
  .Array -> (if type_.readonly_ then "readonly " else "") + (if type_.args[0].kind == .Optional then "(${typeName(type_.args[0])})[]" else "${typeName(type_.args[0])}[]")
  .Range -> "Range"
  .Optional -> "${typeName(type_.args[0])} | none"
  .Result -> "Result<${typeName(type_.args[0])}, ${typeName(type_.args[1])}>"
  .Success | .Failure -> "${type_.kind.name}<${typeName(type_.args[0])}>"
  _ -> type_.kind.name.toLowerCase()
}
