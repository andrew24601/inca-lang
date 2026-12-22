// C functions imported by a module.
//
// Each imported function gets an adapter with the ordinary calling convention,
// in a C file of its own. Only that file includes the C header, so a large
// header costs one compile however many modules call the function.

import { FunctionInfo, Module, Program } from "../check/program"
import { Type } from "../check/types"
import { Declarations } from "../facts/declarations"
import { Facts } from "../facts/facts"
import { LayoutStore } from "../layout/layout"
import { functionText } from "./body"
import { emitHeader, prototype, valueSpelling } from "./header"
import { ModuleOutput, fileName } from "./module"
import { quoted } from "./support"
import { storage } from "./values"

// Paths are absolute in what this returns. `read` gives a file's text, which
// is part of the output so that changing the file recompiles what uses it.
export function emitNative(
  program: Program, declarations: Declarations, store: LayoutStore, module: Module, read: (path: string): string | none,
): ModuleOutput[] {
  let outputs: ModuleOutput[] = []
  sources: Set<string> := []
  // Adds the C code beside a header, once, and returns the line for the header.
  include := (header: string): string => {
    if header.startsWith("<") { return "#include ${header}\n" }
    base := program.physical(directory(module.file))
    text := stamp(read(base + header) ?? "missing")
    source := header.substring(0, header.length - 2) + ".c"
    if !sources.has(source) {
      sources.add(source)
      if code := read(base + source) {
        outputs.push(ModuleOutput {
          name: fileName("native:${directory(module.file).substring(1)}${source}"), header: "", facts: Facts { declarations, store },
          source: "#include ${quoted(base + source)}  // ${stamp(code)} ${text}\n",
        })
      }
    }
    return "#include ${quoted(base + header)}  // ${text}\n"
  }

  facts := Facts { declarations, store }
  let includes = ""
  let text = ""
  headers: Set<string> := []
  for _, entity of module.own {
    function_ := entity as FunctionInfo else { continue }
    if !function_.declaration.native_ || function_.generic { continue }
    header := function_.declaration.nativeHeader
    if header != "" && !headers.has(header) { headers.add(header); includes += include(header) }
    text += adapter(facts, function_, header == "")
  }
  if text != "" {
    name := fileName(module.path + ":native")
    outputs.push(ModuleOutput { name, header: emitHeader(facts), source: "#include \"${name}.h\"\n${includes}${text}", facts })
  }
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
