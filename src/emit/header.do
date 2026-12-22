// Writes a module's recorded facts as its private C header.

import { FunctionDeclaration, ValueType } from "../facts/declarations"
import { Facts } from "../facts/facts"

import { compareText } from "../layout/layout-file"
import { fieldName, globalName } from "./names"

export function emitHeader(facts: Facts): string {
  let text = "#pragma once\n#include \"inca.h\"\n"

  // Every type mentioned at all gets a forward declaration, which is enough
  // for pointers and for passing structs.
  let names: Set<string> = []
  for key of facts.named { names.add(key) }
  for key, view of facts.views {
    names.add(key)
    for field of view.fields { addName(field.type_, names) }
  }
  if names.size > 0 { text += "\n" }
  for key of sorted(names.values()) { text += "typedef struct ${globalName(key)} ${globalName(key)};\n" }

  // Optionals and Results used by this module.
  let carriers: Set<string> = []
  for name, _ of facts.carriers { carriers.add(name) }
  for name of facts.pointedCarriers.values() { carriers.add(name) }
  for name of sorted(carriers.values()) { text += "typedef struct ${name} ${name};\n" }

  let constants: string[] = []
  for variant of facts.variantFacts {
    constants.push("enum { ${globalName("${variant.enumKey}.${variant.name}")} = ${variant.value} };\n")
  }
  if constants.length > 0 { text += "\n" }
  for constant of sorted(constants) { text += constant }

  let written: Set<string> = []
  for key of sorted(facts.views.keys()) { text += emitView(key, facts, written) }
  for name of sorted(facts.carriers.keys()) { text += emitCarrier(facts.carriers.get(name)!, facts, written) }

  let globals: string[] = []
  for key, global of facts.globalFacts { globals.push("extern ${declarator(global.type_, globalName(key))};\n") }
  if globals.length > 0 { text += "\n" }
  for line of sorted(globals) { text += line }

  let prototypes: string[] = []
  for helper of facts.helpers.values() { prototypes.push(helper + ";\n") }
  for function_ of facts.functionFacts { prototypes.push(prototype(function_) + ";\n") }
  if prototypes.length > 0 { text += "\n" }
  for line of sorted(prototypes) { text += line }
  return text
}

// Structs travel by pointer in both directions: two modules can hold different
// views of one struct, and C may pass those differently by value.
export function prototype(function_: FunctionDeclaration, names: string[] = []): string {
  let params: string[] = []
  let result = "void"
  if type_ := function_.result {
    if type_.holdsStruct() { params.push("${valueSpelling(type_)} *out") } else { result = valueSpelling(type_) }
  }
  if self := function_.self { params.push(if self.kind == .Struct then "${globalName(self.name)} *self" else declarator(self, "self")) }
  for index of 0..<function_.params.length {
    param := function_.params[index]
    name := if index < names.length then names[index] else ""
    params.push(if param.holdsStruct() then "const ${valueSpelling(param)} *${name}" else declarator(param, name))
  }
  let list = ""
  for param of params { list += if list == "" then param else ", " + param }
  return declarator_(result, "${globalName(function_.key)}(${if list == "" then "void" else list})")
}

function emitCarrier(type_: ValueType, facts: Facts, written: Set<string>): string {
  // The runtime library declares the form of SerialValue.
  if written.has(type_.name) || type_.name == "inca_optional_4inca_any_6" { return "" }
  written.add(type_.name)
  let text = ""
  for item of [type_.value, type_.error] { if part := item { text += emitContents(part, facts, written) } }
  let members = if type_.optional_ then "  bool has;\n" else "  bool ok;\n"
  if type_.optional_ { members += "  ${declarator(type_.value!, "value")};\n" }
  else if type_.value != none || type_.error != none {
    members += "  union {\n"
    if part := type_.value { members += "    ${declarator(part, "value")};\n" }
    if part := type_.error { members += "    ${declarator(part, "error")};\n" }
    members += "  };\n"
  }
  return text + "\nstruct ${type_.name} {\n${members}};\n"
}

// C needs whatever is stored in place to be complete before its container.
function emitContents(type_: ValueType, facts: Facts, written: Set<string>): string => case type_.kind {
  .Struct -> emitView(type_.name, facts, written)
  .Carrier -> emitCarrier(type_, facts, written)
  _ -> ""
}

function emitView(key: string, facts: Facts, written: Set<string>): string {
  view := facts.views.get(key) else { return "" }
  if written.has(key) || (view.fields.length == 0 && !view.sized) { return "" }
  written.add(key)
  let text = ""
  for field of view.fields { text += emitContents(field.type_, facts, written) }

  layout := facts.store.types.get(key)!
  name := globalName(key)
  fields := view.fields.slice(0, view.fields.length)
  fields.sort((a, b) => a.slot.offset - b.slot.offset)
  // Gaps are plain bytes, so state the alignment instead of inheriting it.
  let prefix = if view.sized then "_Alignas(${layout.align}) " else ""
  let members = ""
  let checks = ""
  let end = 0
  let gaps = 0
  for field of fields {
    if field.slot.offset > end {
      members += "  ${prefix}char _gap${gaps}[${field.slot.offset - end}];\n"
      gaps += 1
      prefix = ""
    }
    cName := fieldName(field.name)
    members += "  ${prefix}${declarator(field.type_, cName)};\n"
    prefix = ""
    checks += "_Static_assert(offsetof(${name}, ${cName}) == ${field.slot.offset} && sizeof(((${name} *)0)->${cName}) == ${field.slot.size}, \"layout of ${name}.${cName}\");\n"
    end = field.slot.end()
  }
  if view.sized {
    if layout.capacity > end { members += "  ${prefix}char _gap${gaps}[${layout.capacity - end}];\n" }
    checks += "_Static_assert(sizeof(${name}) == ${layout.capacity} && _Alignof(${name}) == ${layout.align}, \"size of ${name}\");\n"
  }
  return text + "\nstruct ${name} {\n${members}};\n${checks}"
}

export function valueSpelling(type_: ValueType): string => case type_.kind {
  .Scalar | .Any | .Carrier -> type_.name
  .Runtime -> "${type_.name} *"
  .Reference -> "${globalName(type_.name)} *"
  .Struct -> globalName(type_.name)
}

export function declarator(type_: ValueType, name: string): string => declarator_(valueSpelling(type_), name)

export function declarator_(spelling: string, name: string): string =>
  if spelling.endsWith("*") || name == "" then spelling + name else "${spelling} ${name}"

function addName(type_: ValueType, names: Set<string>): none {
  if type_.kind == .Reference || type_.kind == .Struct { names.add(type_.name) }
}

function sorted(items: string[]): string[] {
  result := items.slice(0, items.length)
  result.sort((a, b) => compareText(a, b))
  return result
}
