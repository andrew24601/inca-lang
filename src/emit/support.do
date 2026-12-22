// C fragments shared by all bodies of one module, and the static data they
// need: string literals and element descriptors.

import { Program } from "../check/program"
import { Type } from "../check/types"
import { ValueType } from "../facts/declarations"
import { Facts } from "../facts/facts"
import { declarator, valueSpelling } from "./header"
import { globalName, helperName } from "./names"
import { isNullable, storage } from "./values"

export class Support {
  program: Program
  facts: Facts
  // Static definitions, in the order bodies first needed them.
  let data: string = ""
  private literals: Map<string, string> = {}
  private elements: Map<string, string> = {}

  literal(value: string): string {
    if name := literals.get(value) { return "INCA_TEXT(${name})" }
    name := "s${literals.size}"
    literals.set(value, name)
    data += "INCA_LITERAL(${name}, ${value.length + 1}, ${quoted(value)});\n"
    return "INCA_TEXT(${name})"
  }

  // ---- Ownership ----

  owns(type_: ValueType): bool => case type_.kind {
    .Scalar -> false
    .Runtime | .Reference -> true
    .Struct -> !facts.trivial(type_.name)
    .Carrier -> ownsPart(type_.value) || ownsPart(type_.error)
  }

  private ownsPart(part: ValueType | none): bool {
    if type_ := part { return owns(type_) }
    return false
  }

  // One C statement, or nothing for plain data. `place` must be an lvalue
  // that is cheap to repeat.
  retain(type_: ValueType, place: string): string => adjust(type_, place, "RETAIN", "retain")
  release(type_: ValueType, place: string): string => adjust(type_, place, "RELEASE", "release")

  private adjust(type_: ValueType, place: string, macro: string, helper: string): string {
    if !owns(type_) { return "" }
    if type_.kind == .Struct { return "${structHelper(type_.name, helper)}(&${place});" }
    if type_.kind != .Carrier { return "INCA_${macro}(${place});" }
    value := if part := type_.value then adjust(part, "${place}.value", macro, helper) else ""
    error := if part := type_.error then adjust(part, "${place}.error", macro, helper) else ""
    test := if type_.optional_ then "${place}.has" else "${place}.ok"
    if value == "" { return "if (!${test}) { ${error} }" }
    return "if (${test}) { ${value} }" + (if error == "" then "" else " else { ${error} }")
  }

  structHelper(key: string, what: string): string {
    facts.mention(key)
    facts.helper(structPrototype(key, what))
    return helperName(key, what)
  }

  enumHelper(key: string, what: string): string {
    text := what == "name" || program.enums.get(key)!.texts
    facts.helper(enumPrototype(key, what, text))
    return helperName(key, what)
  }

  // ---- Equality and text ----

  // Both sides are repeated, so callers pass simple places.
  equal(type_: Type, a: string, b: string): string => case type_.kind {
    .String -> "inca_equal(${a}, ${b})"
    .Struct -> "${structHelper(type_.key, "equals")}(&${a}, &${b})"
    .Optional -> equalOptional(type_, a, b)
    .Result -> "(${a}.ok == ${b}.ok && (${a}.ok ? ${equalPart(type_.args[0], "${a}.value", "${b}.value")} : ${equalPart(type_.args[1], "${a}.error", "${b}.error")}))"
    _ -> "(${a} == ${b})"
  }

  private equalPart(type_: Type, a: string, b: string): string => if type_.kind == .None then "true" else equal(type_, a, b)

  private equalOptional(type_: Type, a: string, b: string): string {
    inner := type_.args[0]
    if !isNullable(type_) { return "(${a}.has == ${b}.has && (!${a}.has || ${equal(inner, "${a}.value", "${b}.value")}))" }
    if inner.kind != .String { return "(${a} == ${b})" }
    return "(${a} && ${b} ? inca_equal(${a}, ${b}) : ${a} == ${b})"
  }

  // An expression for a new string.
  text(type_: Type, code: string): string => case type_.kind {
    .Bool -> "inca_text_bool(${code})"
    .Byte | .Int -> "inca_text_int(${code})"
    .Long -> "inca_text_long(${code})"
    .Float -> "inca_text_float(${code})"
    .Double -> "inca_text_double(${code})"
    .Char -> "inca_text_char(${code})"
    .String -> "inca_text_string(${code})"
    .Enum -> "${enumHelper(type_.key, "name")}(${code})"
    .Array -> "inca_array_text(${code})"
    .Optional -> if isNullable(type_) then "(${code} ? ${text(type_.args[0], code)} : inca_text_none())"
      else "(${code}.has ? ${text(type_.args[0], "${code}.value")} : inca_text_none())"
    .Result -> "(${code}.ok ? ${armText("Success", type_.args[0], "${code}.value")} : ${armText("Failure", type_.args[1], "${code}.error")})"
    _ -> "inca_text_none()"
  }

  private armText(arm: string, type_: Type, code: string): string =>
    "inca_text_arm(\"${arm}\", ${if type_.kind == .None then "NULL" else text(type_, code)})"

  // ---- Array elements ----

  // The address of a descriptor for arrays of this type.
  element(type_: Type): string {
    case type_.kind {
      .Bool | .Byte | .Int | .Long | .Float | .Double | .Char | .String | .Array -> { return "&inca_element_${type_.kind.name.toLowerCase()}" }
      .Class -> { return "&inca_element_object" }
      _ -> { }
    }
    if name := elements.get(type_.key) { return "&${name}" }
    name := "element${elements.size}"
    elements.set(type_.key, name)
    stored := storage(type_)!
    facts.use(stored)
    spelling := valueSpelling(stored)
    pointer := if spelling.endsWith("*") then "${spelling}const *" else "const ${spelling} *"
    let functions = ""
    let retainName = "NULL"
    let releaseName = "NULL"
    if owns(stored) {
      retainName = "${name}_retain"
      releaseName = "${name}_release"
      functions += "static void ${retainName}(const void *p) { ${pointer}v = p; ${retain(stored, "(*v)")} }\n"
      functions += "static void ${releaseName}(const void *p) { ${pointer}v = p; ${release(stored, "(*v)")} }\n"
    }
    functions += "static bool ${name}_equal(const void *p, const void *q) { ${pointer}a = p; ${pointer}b = q; return ${equal(type_, "(*a)", "(*b)")}; }\n"
    let textName = "NULL"
    if hasText(type_) {
      textName = "${name}_text"
      functions += "static inca_string *${textName}(const void *p) { ${pointer}v = p; return ${text(type_, "(*v)")}; }\n"
    }
    data += functions + "static const inca_element ${name} = {sizeof(${spelling}), ${retainName}, ${releaseName}, ${name}_equal, ${textName}};\n"
    return "&${name}"
  }
}

export function structPrototype(key: string, what: string): string {
  name := globalName(key)
  helper := helperName(key, what)
  return case what {
    "new" -> "${name} *${helper}(void)"
    "defaults" -> "void ${helper}(${name} *object, const uint64_t *given, int words)"
    "equals" -> "bool ${helper}(const ${name} *a, const ${name} *b)"
    _ -> "void ${helper}(const ${name} *value)"
  }
}

export function enumPrototype(key: string, what: string, text: bool): string =>
  (if text then "inca_string *" else "int32_t ") + "${helperName(key, what)}(int32_t variant)"

// Structs are returned through a pointer, as from any other function.
export function argumentPrototype(functionKey: string, index: string, type_: ValueType): string {
  name := helperName(functionKey, "arg${index}")
  return if type_.holdsStruct() then "void ${name}(${valueSpelling(type_)} *out)" else declarator(type_, "${name}(void)")
}

function hasText(type_: Type): bool => case type_.kind {
  .Class | .Struct | .Range -> false
  .Array | .Optional | .Result -> type_.args.every(=> hasText(it))
  _ -> true
}

// A C string literal. Octal escapes have a fixed width, unlike hex ones, and
// "\?" avoids trigraphs.
export function quoted(value: string): string {
  let text = "\""
  for index of 0..<value.length {
    c := value[index]
    if c == '"' || c == '\\' || c == '?' { text += "\\" + string(c) }
    else if c == '\n' { text += "\\n" }
    else if int(c) >= 0 && int(c) < 32 || int(c) == 127 { text += "\\" + octal(int(c)) }
    else { text += value.substring(index, index + 1) }
  }
  return text + "\""
}

function octal(code: int): string => "${code \ 64}${code \ 8 % 8}${code % 8}"
