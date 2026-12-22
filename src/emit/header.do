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
  for function_ of facts.functionFacts {
    for param of function_.params { addName(param, names) }
    if result := function_.result { addName(result, names) }
  }
  if names.size > 0 { text += "\n" }
  for key of sorted(names.values()) { text += "typedef struct ${globalName(key)} ${globalName(key)};\n" }

  let constants: string[] = []
  for variant of facts.variantFacts {
    constants.push("enum { ${globalName("${variant.enumKey}.${variant.name}")} = ${variant.value} };\n")
  }
  if constants.length > 0 { text += "\n" }
  for constant of sorted(constants) { text += constant }

  let written: Set<string> = []
  for key of sorted(facts.views.keys()) { text += emitView(key, facts, written) }

  let prototypes: string[] = []
  for function_ of facts.functionFacts { prototypes.push(prototype(function_) + ";\n") }
  if prototypes.length > 0 { text += "\n" }
  for line of sorted(prototypes) { text += line }
  return text
}

// Structs travel by pointer in both directions: two modules can hold different
// views of one struct, and C may pass those differently by value.
export function prototype(function_: FunctionDeclaration): string {
  let params: string[] = []
  let result = "void"
  if type_ := function_.result {
    if type_.kind == .Struct { params.push("${globalName(type_.name)} *out") } else { result = valueSpelling(type_) }
  }
  for param of function_.params {
    params.push(if param.kind == .Struct then "const ${globalName(param.name)} *" else valueSpelling(param))
  }
  let list = ""
  for param of params { list += if list == "" then param else ", " + param }
  return "${result} ${globalName(function_.key)}(${if list == "" then "void" else list})"
}

function emitView(key: string, facts: Facts, written: Set<string>): string {
  view := facts.views.get(key) else { return "" }
  if written.has(key) || (view.fields.length == 0 && !view.sized) { return "" }
  written.add(key)
  let text = ""
  // C needs an embedded struct to be complete before its container.
  for field of view.fields { if field.type_.kind == .Struct { text += emitView(field.type_.name, facts, written) } }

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

function valueSpelling(type_: ValueType): string => case type_.kind {
  .Scalar -> type_.name
  .Runtime -> "${type_.name} *"
  .Reference -> "${globalName(type_.name)} *"
  .Struct -> globalName(type_.name)
}

function declarator(type_: ValueType, name: string): string {
  spelling := valueSpelling(type_)
  return if spelling.endsWith("*") then spelling + name else "${spelling} ${name}"
}

function addName(type_: ValueType, names: Set<string>): none {
  if type_.kind == .Reference || type_.kind == .Struct { names.add(type_.name) }
}

function sorted(items: string[]): string[] {
  result := items.slice(0, items.length)
  result.sort((a, b) => compareText(a, b))
  return result
}
