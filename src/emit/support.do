// C fragments shared by all bodies of one module, and the static data they
// need: string literals and element descriptors.

import { Program } from "../check/program"
import { LambdaNode } from "../check/tree"
import { Type, arrayOf, hasText, isMixed, isSerial, isSerialUnion, serialArray, serialObject, simple, withoutPaths } from "../check/types"
import { ValueType } from "../facts/declarations"
import { Facts } from "../facts/facts"
import { declarator, declarator_, valueSpelling } from "./header"
import { globalName, helperName } from "./names"
import { isNullable, storage } from "./values"

export class Support {
  program: Program
  facts: Facts
  // Static definitions, in the order bodies first needed them.
  let data: string = ""
  private literals: Map<string, string> = {}
  private elements: Map<string, string> = {}
  private arms: Map<string, string> = {}
  private cells: Map<string, string> = {}
  private comparers: Map<string, string> = {}
  // Lambdas already written, which happens once however often their body is.
  lambdas: Map<LambdaNode, string> = {}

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
    .Runtime | .Reference | .Any -> true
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
    if type_.kind == .Any { return "inca_any_${helper}(${place});" }
    if type_.kind != .Carrier { return "INCA_${macro}${if type_.optional_ then "" else "_PRESENT"}(${place});" }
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
    text := what == "name" || what == "fromName" || program.enums.get(key)!.hasTexts()
    facts.helper(enumPrototype(key, what, text))
    return helperName(key, what)
  }

  private spell(type_: Type): string {
    stored := storage(type_)!
    facts.use(stored)
    return valueSpelling(stored)
  }

  // ---- Types at run time ----

  // The descriptor that a class's instances point to.
  typeSymbol(key: string): string {
    facts.helper("extern const inca_type ${helperName(key, "type")}")
    return helperName(key, "type")
  }

  // Whether the value at `place`, a `from`, is a `target`.
  isType(from: Type, target: Type, place: string): string {
    if from.kind == .Optional {
      inner := from.args[0]
      present := if isNullable(from) then "${place} != NULL" else "${place}.has"
      at := if isNullable(from) then place else place + ".value"
      if target.kind == .None { return "(!(${present}))" }
      if target.kind == .Optional { return "(!(${present}) || ${isType(inner, target.args[0], at)})" }
      return "((${present}) && ${isType(inner, target, at)})"
    }
    if program.sameForm(from, target) { return "true" }
    if target.kind == .Union {
      let tests = ""
      for arm of target.args { tests += (if tests == "" then "" else " || ") + isType(from, arm, place) }
      return "(${tests})"
    }
    if !isMixed(from) { return isObjectType(target, place) }
    if isSerialUnion(from) && target.isNumeric() { return "inca_serial_holds(${place}, '${numberCode(target)}')" }
    if target.isObject() { return "(${place}.type->id == INCA_ID_OBJECT && ${isObjectType(target, "((inca_object *)${place}.payload.pointer)")})" }
    return "(${place}.type->id == ${armId(target)})"
  }

  private isObjectType(target: Type, pointer: string): string {
    if target.kind == .Class { return "(${pointer}->type == &${typeSymbol(target.key)})" }
    facts.helper(interfaceTest(target.key))
    return "${helperName(target.key, "is")}(${pointer})"
  }

  // The same value as a `target`, which `isType` has shown it to be.
  narrow(from: Type, target: Type, place: string): string {
    if from.is_(target) { return place }
    if from.kind == .Optional && target.kind != .Optional { return narrow(from.args[0], target, if isNullable(from) then place else place + ".value") }
    if !isMixed(from) { return "((${spell(target)})${place})" }
    if isMixed(target) { return place }
    if isSerialUnion(from) && target.isNumeric() { return "((${spell(target)})inca_serial_${if target.isFloating() then "double" else "long"}(${place}))" }
    if target.isObject() { return "((${spell(target)})${place}.payload.pointer)" }
    pointer := pointerTo(target)
    return if isBoxed(target) then "(*(${pointer})INCA_UNBOX(${place}))" else "(*(${pointer})&${place}.payload)"
  }

  pointerTo(type_: Type): string {
    spelling := spell(type_)
    return if spelling.endsWith("*") then spelling + "*" else spelling + " *"
  }

  private numberCode(type_: Type): string => type_.kind.name.toLowerCase().substring(0, 1)

  private isBoxed(type_: Type): bool {
    stored := storage(type_)!
    return stored.kind == .Struct || stored.kind == .Carrier
  }

  private armId(type_: Type): string => case type_.kind {
    .Bool | .Byte | .Int | .Long | .Float | .Double | .Char | .String -> "INCA_ID_${type_.kind.name.toUpperCase()}"
    .Array | .Map -> if type_.is_(serialArray()) then "INCA_ID_SERIAL_ARRAY" else if type_.is_(serialObject()) then "INCA_ID_SERIAL_OBJECT"
      else if type_.is_(arrayOf(simple(.Byte), true)) then "INCA_ID_SERIAL_BYTES" else "UINT64_C(${program.tag(type_)})"
    _ -> "UINT64_C(${program.tag(type_)})"
  }

  // The descriptor a mixed union keeps beside a value of this type. Unlike an
  // array's, it tells `int[]` from `string[]`.
  arm(type_: Type): string {
    if type_.isObject() { return "&inca_element_object" }
    case type_.kind {
      .Array | .Map | .Set | .Function | .Weak -> { }
      _ -> { return element(type_) }
    }
    if name := arms.get(type_.key) { return "&${name}" }
    name := "arm${arms.size}"
    arms.set(type_.key, name)
    text := if !hasText(type_) then "NULL" else if type_.kind == .Array then "inca_array_text_at" else "inca_map_text_at"
    data += "static const inca_element ${name} = {sizeof(void *), inca_retain_at, inca_release_at, NULL, ${text}, NULL, ${armId(type_)}, false};\n"
    return "&${name}"
  }

  // ---- Functions as values ----

  // The C signature of a function value. With "(*)" for a name, its type.
  signature(type_: Type, name: string, names: string[]): string {
    let list = ""
    let result = "void"
    if returned := storage(type_.result()) {
      facts.use(returned)
      if returned.holdsStruct() { list = "${valueSpelling(returned)} *out, " } else { result = valueSpelling(returned) }
    }
    list += "inca_function *function"
    for index of 0..<type_.args.length - 1 {
      param := storage(type_.args[index])!
      facts.use(param)
      own := if index < names.length then names[index] else ""
      list += ", " + (if param.holdsStruct() then "const ${valueSpelling(param)} *${own}" else declarator(param, own))
    }
    return declarator_(result, "${name}(${list})")
  }

  // A struct type holding one variable that lambdas share.
  cell(type_: Type): string {
    if name := cells.get(type_.key) { return name }
    name := "cell${cells.size}"
    cells.set(type_.key, name)
    stored := storage(type_)!
    facts.use(stored)
    data += "typedef struct {\n  inca_object object;\n  ${declarator(stored, "value")};\n} ${name};\n"
    released := release(stored, "((${name} *)object)->value")
    if released != "" { data += "static void ${name}_drop(void *object) { ${released} }\n" }
    data += "static const inca_type ${name}_type = {\"variable\", ${if released == "" then "NULL" else name + "_drop"}};\n"
    return name
  }

  // Lets the runtime's sort call a function value.
  comparer(type_: Type): string {
    if name := comparers.get(type_.key) { return name }
    name := "compare${comparers.size}"
    comparers.set(type_.key, name)
    element := type_.args[0]
    side := (at: string): string => if storage(element)!.holdsStruct() then at else "*(${pointerTo(element)})${at}"
    data += "static int32_t ${name}(inca_function *function, const void *a, const void *b) {\n"
    data += "  return ((${signature(type_, "(*)", [])})function->call)(function, ${side("a")}, ${side("b")});\n}\n"
    return name
  }

  // ---- Equality and text ----

  // Both sides are repeated, so callers pass simple places.
  equal(type_: Type, a: string, b: string): string => case type_.kind {
    .String -> "inca_equal(${a}, ${b})"
    .Struct -> "${structHelper(type_.key, "equals")}(&${a}, &${b})"
    .Optional -> equalOptional(type_, a, b)
    .Range -> "(${a}.lower == ${b}.lower && ${a}.upper == ${b}.upper)"
    .Union -> if isMixed(type_) then "inca_any_equal(${a}, ${b})" else "(${a} == ${b})"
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

  // `place` must have an address.
  hash(type_: Type, place: string): string => case type_.kind {
    .String -> "inca_hash_string(&${place})"
    .Struct -> "${structHelper(type_.key, "hash")}(&${place})"
    .Union -> if isMixed(type_) then "inca_any_hash(${place})" else "inca_hash_bytes(&${place}, sizeof ${place})"
    .Optional -> if isNullable(type_) then "(${place} ? ${hash(type_.args[0], place)} : 0)" else "(${place}.has ? ${hash(type_.args[0], place + ".value")} : 0)"
    _ -> "inca_hash_bytes(&${place}, sizeof ${place})"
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
    .Map | .Set -> "inca_map_text(${code})"
    .Union -> "inca_any_text(${code})"
    .Struct -> "${structHelper(type_.key, "text")}(&${code})"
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
      .Map | .Set -> { return "&inca_element_map" }
      .Class | .Interface | .Function | .Weak -> { return "&inca_element_object" }
      .Union -> { return if isMixed(type_) then "&inca_element_any" else "&inca_element_object" }
      _ -> { }
    }
    if isSerial(type_) { return "&inca_element_serial" }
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
    let hashName = "NULL"
    if program.hashable(type_) {
      hashName = "${name}_hash"
      functions += "static uint64_t ${hashName}(const void *p) { ${pointer}v = p; return ${hash(type_, "(*v)")}; }\n"
    }
    data += functions + "static const inca_element ${name} = {sizeof(${spelling}), ${retainName}, ${releaseName}, ${name}_equal, ${textName}, ${hashName}, ${armId(type_)}, ${isBoxed(type_)}};\n"
    return "&${name}"
  }
}

export function structPrototype(key: string, what: string): string {
  name := globalName(key)
  helper := helperName(key, what)
  return case what {
    "new" -> "${name} *${helper}(void)"
    "defaults" -> "void ${helper}(${name} *object, const uint64_t *given, int words)"
    "hash" -> "uint64_t ${helper}(const ${name} *value)"
    "text" -> "inca_string *${helper}(const ${name} *value)"
    "equals" -> "bool ${helper}(const ${name} *a, const ${name} *b)"
    _ -> "void ${helper}(const ${name} *value)"
  }
}

export function interfaceTest(key: string): string => "bool ${helperName(key, "is")}(const inca_object *object)"

export function enumPrototype(key: string, what: string, text: bool): string =>
  if what == "values" then "inca_array *${helperName(key, what)}(void)"
  else if what.startsWith("from") then "bool ${helperName(key, what)}(${if text then "const inca_string *" else "int32_t "}given, int32_t *variant)"
  else (if text then "inca_string *" else "int32_t ") + "${helperName(key, what)}(int32_t variant)"

// Structs are returned through a pointer, as from any other function.
export function argumentPrototype(functionKey: string, index: string, type_: ValueType): string {
  name := helperName(functionKey, "arg${index}")
  return if type_.holdsStruct() then "void ${name}(${valueSpelling(type_)} *out)" else declarator(type_, "${name}(void)")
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
