// Bridges to C++: imported classes, their methods, and functions.
//
// Each module's imports get one C++ file. It holds an adapter with the ordinary
// calling convention for every function and method, and converts what crosses:
// text and arrays are copied, functions are wrapped, and a C++ object is held
// by an Inca object of its own. To the rest of the program an imported class
// is a class without fields.

import { ClassInfo, FunctionInfo, Program } from "../check/program"
import { Type } from "../check/types"
import { Facts } from "../facts/facts"
import { functionText } from "./body"
import { prototype, valueSpelling } from "./header"
import { Support, quoted } from "./support"
import { storage } from "./values"

export class Bridge {
  program: Program
  support: Support

  static for_(program: Program, facts: Facts): Bridge => Bridge { program, support: Support { program, facts } }

  // The descriptor of an imported class, and its methods.
  class_(info: ClassInfo): string {
    name := support.typeSymbol(info.type_.key)
    let text = "\nconst inca_type ${name} = {${quoted(info.name)}, inca::drop<${cxxName(info)}>};\n"
    for method of info.methods { text += function_(method) }
    return text
  }

  function_(info: FunctionInfo): string {
    declaration := support.facts.function_(info.key)!
    let names: string[] = []
    let list = ""
    for index of 0..<info.params.length {
      names.push("a${index}")
      list += (if index == 0 then "" else ", ") + toCxx(info.params[index].type_, "a${index}")
    }
    let target = "::" + (if info.declaration.nativeCppName == "" then info.name else info.declaration.nativeCppName)
    if owner := info.owner {
      target = if info.static_ then "${cxxName(owner)}::${info.name}" else "inca::take<${cxxName(owner)}>(self)->${info.name}"
    }
    call := "${target}(${list})"
    result := info.result
    let lines: string[] = []
    if result.kind == .None { lines.push(call + ";") }
    else if result.kind == .Result {
      stored := storage(result)!
      support.facts.use(stored)
      lines.push("auto result = ${call};")
      lines.push("${valueSpelling(stored)} given = {};")
      lines.push("given.ok = doof::is_success(result);")
      parts := ["success_value", "failure_error"]
      for index of 0..<2 {
        part := result.args[index]
        if part.kind == .None { continue }
        member := if index == 0 then "value" else "error"
        lines.push("if (${if index == 0 then "" else "!"}given.ok) given.${member} = ${toInca(part, "doof::${parts[index]}(result)")};")
      }
      lines.push("return given;")
    } else { lines.push("return ${toInca(result, call)};") }
    return functionText(prototype(declaration, names), lines)
  }

  private cxxName(info: ClassInfo): string =>
    "::" + (if info.declaration.nativeCppName == "" then info.name else info.declaration.nativeCppName)
  private cxxClass(type_: Type): string => cxxName(program.classes.get(type_.key)!)

  private spelling(type_: Type): string {
    stored := storage(type_)!
    support.facts.use(stored)
    return valueSpelling(stored)
  }

  // A C++ value for the Inca value at `place`, which stays the caller's.
  private toCxx(type_: Type, place: string): string {
    present := if type_.kind == .Optional then type_.args[0] else type_
    case present.kind {
      .String -> { return if type_.kind == .Optional then "inca::optional_text(${place})" else "inca::text(${place})" }
      .Class -> { return "inca::take<${cxxClass(present)}>(${place})" }
      .Array -> {
        item := present.args[0]
        return "inca::list<${spelling(item)}>(${place}, [](auto item) { return ${toCxx(item, "item")}; })"
      }
      .Function -> { return wrapped(present, place) }
      _ -> { return place }
    }
  }

  // An owned Inca value for the C++ value of an expression.
  private toInca(type_: Type, value: string): string {
    present := if type_.kind == .Optional then type_.args[0] else type_
    let made = value
    case present.kind {
      .String -> { return "inca::give_text(${value})" }
      .Class -> { made = "inca::give<${cxxClass(present)}>(&${support.typeSymbol(present.key)}, ${value})" }
      .Array -> {
        item := present.args[0]
        made = "inca::give_list<${spelling(item)}>(${support.element(item)}, ${value}, [](const auto &item) { return ${toInca(item, "item")}; })"
      }
      _ -> { return value }
    }
    if type_.kind != .Optional { made = "inca::present(${made}, \"C++ returned nothing\")" }
    return "reinterpret_cast<${spelling(present)}>(${made})"
  }

  // A C++ function object that calls an Inca function.
  private wrapped(type_: Type, place: string): string {
    let params = ""
    let owned = ""
    let list = "function"
    for index of 0..<type_.args.length - 1 {
      param := type_.args[index]
      params += (if index == 0 then "" else ", ") + "const auto &a${index}"
      value := toInca(param, "a${index}")
      if support.owns(storage(param)!) {
        owned += "inca::Owned v${index}(${value}); "
        list += ", v${index}.get()"
      } else { list += ", " + value }
    }
    call := "((${support.signature(type_, "(*)", [])})function->call)(${list})"
    result := type_.result()
    let body = ""
    if result.kind == .None { body = call + ";" }
    else if support.owns(storage(result)!) { body = "inca::Owned result(${call}); return ${toCxx(result, "result.get()")};" }
    else { body = "return ${call};" }
    return "[kept = inca::Kept(${place})](${params}) { auto *function = kept.get(); ${owned}${body} }"
  }
}
