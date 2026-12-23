// C functions imported by a module.
//
// Each imported function gets an adapter with the ordinary calling convention,
// in a C file of its own. Only that file includes the C header, so a large
// header costs one compile however many modules call the function.

import { ClassInfo, FunctionInfo, Module, Program, isCxx } from "../check/program"
import { Type } from "../check/types"
import { Declarations } from "../facts/declarations"
import { Facts } from "../facts/facts"
import { LayoutStore } from "../layout/layout"
import { functionText } from "./body"
import { Bridge } from "./bridge"
import { emitHeader, prototype, valueSpelling } from "./header"
import { relativeBase } from "../syntax/resolver"
import { ModuleOutput, fileName } from "./module"
import { quoted } from "./support"
import { storage } from "./values"

// Paths are absolute in what this returns. `read` gives a file's text, which
// is part of the output so that changing the file recompiles what uses it.
// `watched` stands for the state of a C++ header and what it includes.
export function emitNative(
  program: Program, declarations: Declarations, store: LayoutStore, module: Module, read: (path: string): string | none, watched: (path: string): string,
): ModuleOutput[] {
  let outputs: ModuleOutput[] = []
  sources: Set<string> := []
  // Adds the C and Objective-C code beside a header, once, and returns the line
  // for the header.
  include := (header: string): string => {
    if header.startsWith("<") { return "#include ${header}\n" }
    // One spelling for each file, so that modules in different directories
    // share the code beside a header.
    beside := relativeBase(module.file, header, program.root)
    path := program.physical(beside)
    text := stamp(read(path) ?? "missing")
    for extension of ["c", "m"] {
      source := beside.substring(0, beside.length - 1) + extension
      if sources.has(source) { continue }
      sources.add(source)
      if code := read(program.physical(source)) {
        outputs.push(ModuleOutput {
          name: fileName("native:${source.substring(1)}"), header: "", facts: Facts { declarations, store }, extension,
          source: "#include ${quoted(program.physical(source))}  // ${stamp(code)} ${text}\n",
        })
      }
    }
    return "#include ${quoted(path)}  // ${text}\n"
  }

  facts := Facts { declarations, store }
  let includes = ""
  let text = ""
  headers: Set<string> := []
  for _, entity of module.own {
    function_ := entity as FunctionInfo else { continue }
    if !function_.declaration.native_ || function_.generic || isCxx(function_) { continue }
    header := function_.declaration.nativeHeader
    if header != "" && !headers.has(header) { headers.add(header); includes += include(header) }
    text += adapter(facts, function_, header == "")
  }
  if text != "" {
    name := fileName(module.path + ":native")
    outputs.push(ModuleOutput { name, header: emitHeader(facts), source: "#include \"${name}.h\"\n${includes}${text}", facts })
  }
  if importsCxx(module) { outputs.push(bridge(program, Facts { declarations, store }, module, watched)) }
  // `sin<T>` from <tgmath.h>: C picks the function by the type it is given.
  for function_ of program.functionInstances {
    if function_.module.file != module.file || !function_.declaration.native_ { continue }
    own := Facts { declarations, store }
    header := function_.declaration.nativeHeader
    name := fileName(function_.key)
    line := if header == "" then "" else include(header)
    body := adapter(own, function_, header == "")
    outputs.push(ModuleOutput { name, header: emitHeader(own), source: "#include \"${name}.h\"\n${line}${body}", facts: own })
  }
  return outputs
}

// Whether it imports from a C header of its own package.
export function importsC(module: Module): bool {
  for _, entity of module.own {
    function_ := entity as FunctionInfo else { continue }
    header := function_.declaration.nativeHeader
    if function_.declaration.native_ && header != "" && !header.startsWith("<") { return true }
  }
  return false
}

export function importsCxx(module: Module): bool {
  for _, entity of module.own {
    case entity {
      class_: ClassInfo -> { if class_.declaration.native_ { return true } }
      function_: FunctionInfo -> { if function_.declaration.native_ && isCxx(function_) { return true } }
      _ -> { }
    }
  }
  return false
}

function bridge(program: Program, facts: Facts, module: Module, watched: (path: string): string): ModuleOutput {
  bridge := Bridge.for_(program, facts)
  headers: Set<string> := []
  let text = ""
  for _, entity of module.own {
    let header = ""
    case entity {
      class_: ClassInfo -> {
        if !class_.declaration.native_ { continue }
        header = class_.declaration.nativeHeader
        text += bridge.class_(class_)
      }
      function_: FunctionInfo -> {
        if !function_.declaration.native_ || !isCxx(function_) { continue }
        header = function_.declaration.nativeHeader
        text += bridge.function_(function_)
      }
      _ -> { continue }
    }
    if header != "" { headers.add(header) }
  }
  base := program.physical(directory(module.file))
  name := fileName(module.path + ":bridge")
  let includes = "#include \"inca_cxx.hpp\"\n"
  for header of headers {
    includes += if header.startsWith("<") then "#include ${header}\n" else "#include ${quoted(base + header)}  // ${watched(base + header)}\n"
  }
  includes += "extern \"C\" {\n#include \"${name}.h\"\n"
  if bridge.support.data != "" { includes += "\n" + bridge.support.data }
  return ModuleOutput { name, header: emitHeader(facts), source: "${includes}${text}}\n", facts, extension: "cpp" }
}

function adapter(facts: Facts, function_: FunctionInfo, undeclared: bool): string {
  declaration := facts.function_(function_.key)!
  target := if function_.declaration.nativeCppName == "" then function_.name else function_.declaration.nativeCppName
  let names: string[] = []
  let list = ""
  let types = ""
  for index of 0..<function_.params.length {
    type_ := function_.params[index].type_
    name := "a${index}"
    names.push(name)
    value := if type_.kind == .String then name + "->bytes" else if isOptionalText(type_) then "${name} ? ${name}->bytes : NULL" else name
    list += (if list == "" then "" else ", ") + value
    types += (if types == "" then "" else ", ") + spelling(type_)
  }
  call := "${target}(${list})"
  result := function_.result
  let lines: string[] = []
  if result.kind == .None { lines.push(call + ";") }
  else if result.kind == .String { lines.push("inca_string *text = INCA_RETURNED_TEXT(${call});"); lines.push("return text ? text : inca_text_from(\"\");") }
  else if isOptionalText(result) { lines.push("return INCA_RETURNED_TEXT(${call});") }
  else { lines.push("return ${call};") }
  extern_ := if undeclared then "\nextern ${spelling(result)} ${target}(${if types == "" then "void" else types});" else ""
  return extern_ + functionText(prototype(declaration, names), lines)
}

function isOptionalText(type_: Type): bool => type_.kind == .Optional && type_.args[0].kind == .String

function spelling(type_: Type): string =>
  if type_.kind == .None then "void" else if type_.kind == .String || isOptionalText(type_) then "const char *" else valueSpelling(storage(type_)!)

// The directory part of a module file, with a slash at each end.
function directory(file: string): string {
  let end = file.length
  while end > 0 && file[end - 1] != '/' { end -= 1 }
  return file.substring(0, end)
}

function stamp(text: string): string {
  let hash = 7L
  for index of 0..<text.length { hash = (hash * 257L + long(int(text[index]))) % 2147483587L }
  return "${text.length}-${hash}"
}
