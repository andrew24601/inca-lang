// Emits one module's C file and its private header, and the program entry.

import { InterfaceInfo } from "../check/program"
import { CheckedDefault, CheckedFunction, CheckedModule, Step } from "../check/tree"
import { isCompileTime } from "../check/initializers"
import { Program } from "../check/program"
import { Type, hasText, isTuple, withoutPaths } from "../check/types"
import { Declarations, ValueType } from "../facts/declarations"
import { Facts } from "../facts/facts"
import { LayoutStore } from "../layout/layout"
import { BodyEmitter, emitBody, functionText } from "./body"
import { declarator, emitHeader, prototype, valueSpelling } from "./header"
import { fieldName, globalName, helperName } from "./names"
import { Support, argumentPrototype, enumPrototype, interfaceTest, quoted, structPrototype } from "./support"
import { storage } from "./values"

export class ModuleOutput {
  // File name without extension, unique within the program.
  name: string
  header: string
  source: string
  facts: Facts
  // "c", or "m" for Objective-C.
  extension: string = "c"
}

export function emitModule(program: Program, declarations: Declarations, store: LayoutStore, checked: CheckedModule): ModuleOutput {
  facts := Facts { declarations, store }
  support := Support { program, facts }
  let text = ""
  for type_ of checked.types {
    text += if type_.kind == .Enum then enumHelpers(support, type_) else typeHelpers(support, type_, checked)
  }
  for function_ of checked.functions { text += emitFunction(support, function_, checked.paramDefaults.get(function_.key) ?? noDefaults()) }
  text += globals(support, checked)
  if !checked.instance { text += lifetime(support, checked) }

  name := fileName(checked.path)
  let source = "#include \"${name}.h\"\n\nINCA_GENERATED\n#define INCA_FILE ${quoted(checked.file.substring(1))}\n"
  if support.data != "" { source += "\n" + support.data }
  return ModuleOutput { name, header: emitHeader(facts), source: source + text, facts }
}

function noDefaults(): CheckedDefault[] => []
function noSteps(): Step[] => []

// File systems limit names to 255 bytes, which nested type arguments can pass.
export function fileName(path: string): string {
  name := globalName(path).substring(2)
  if name.length < 180 { return name }
  let hash = 7L
  for index of 0..<name.length { hash = (hash * 257L + long(int(name[index]))) % 1000000007L }
  return "${name.substring(0, 160)}_9${hash}"
}

function emitFunction(support: Support, function_: CheckedFunction, defaults: CheckedDefault[]): string {
  let text = emitBody(support, storage(function_.result), (body) => {
    prototype_ := body.parameters(function_)
    body.steps(function_.body)
    body.finish()
    return prototype_
  })
  for item of defaults {
    type_ := storage(item.type_)!
    support.facts.use(type_)
    prototype_ := argumentPrototype(function_.key, item.name, type_)
    support.facts.helper(prototype_)
    text += emitBody(support, type_, (body) => {
      body.argument(item)
      return prototype_
    })
  }
  return text
}

// ---- Types -----------------------------------------------------------------

function typeHelpers(support: Support, type_: Type, checked: CheckedModule): string {
  key := type_.key
  name := globalName(key)
  support.facts.whole(key)
  let text = ""
  let retains: string[] = []
  let owned: string[] = []
  owner := if type_.kind == .Class then "self->" else "value->"
  for field of support.program.classes.get(key)!.fields {
    place := owner + fieldName(field.name)
    stored := storage(field.type_)!
    if support.owns(stored) {
      retains.push(support.retain(stored, place))
      owned.push(support.release(stored, place))
    }
  }
  let releases = owned
  hashed := type_.kind == .Struct && support.program.hashable(type_)
  printed := isTuple(type_) && hasText(type_)
  for what of (if type_.kind == .Class then ["new", "defaults"] else ["defaults", "retain", "release", "equals"]) { _ := support.structHelper(key, what) }

  if type_.kind == .Class {
    let drop = "NULL"
    destructor_ := checked.destructors.get(key) ?? noSteps()
    if checked.destructors.has(key) {
      text += emitBody(support, none, (body) => {
        body.scopes.push([])
        body.steps(destructor_)
        body.finish()
        return "static void ${helperName(key, "destructor")}(${name} *self)"
      })
      releases = [helperName(key, "destructor") + "(self);"]
      for line of owned { releases.push(line) }
    }
    if releases.length > 0 {
      drop = helperName(key, "drop")
      let lines: string[] = ["${name} *self = object;"]
      for line of releases { lines.push(line) }
      text += functionText("static void ${drop}(void *object)", lines)
    }
    text += "\nconst inca_type ${support.typeSymbol(key)} = {${quoted(withoutPaths(key))}, ${drop}};\n"
    text += functionText(structPrototype(key, "new"), ["return inca_new(&${helperName(key, "type")}, sizeof(${name}));"])
  } else {
    text += functionText(structPrototype(key, "retain"), retains)
    text += functionText(structPrototype(key, "release"), releases)
    let tests: string[] = []
    for field of support.program.classes.get(key)!.fields {
      cName := fieldName(field.name)
      tests.push("if (!${support.equal(field.type_, "a->${cName}", "b->${cName}")}) return false;")
    }
    tests.push("return true;")
    text += functionText(structPrototype(key, "equals"), tests)
    if hashed {
      _ := support.structHelper(key, "hash")
      let lines = ["uint64_t hash = 0;"]
      for field of support.program.classes.get(key)!.fields { lines.push("hash = inca_hash_mix(hash, ${support.hash(field.type_, "value->" + fieldName(field.name))});") }
      lines.push("return hash;")
      text += functionText(structPrototype(key, "hash"), lines)
    }
    if printed {
      _ := support.structHelper(key, "text")
      let lines = ["inca_string *text = inca_text_string(${support.literal("(")});"]
      let separator = ""
      for field of support.program.classes.get(key)!.fields {
        if separator != "" { lines.push("text = inca_append(text, ${support.literal(separator)});") }
        separator = ", "
        lines.push("{ inca_string *part = ${support.text(field.type_, "value->" + fieldName(field.name))}; text = inca_append(text, part); INCA_RELEASE_PRESENT(part); }")
      }
      lines.push("return inca_append(text, ${support.literal(")")});")
      text += functionText(structPrototype(key, "text"), lines)
    }
  }
  return text + emitBody(support, none, (body) => {
    body.scopes.push([])
    body.defaults(key, checked.fieldDefaults.get(key) ?? noDefaults())
    body.finish()
    return structPrototype(key, "defaults")
  })
}

function enumHelpers(support: Support, type_: Type): string {
  key := type_.key
  info := support.program.enums.get(key)!
  let names: string[] = ["switch (variant) {"]
  let values: string[] = ["switch (variant) {"]
  for index of 0..<info.declaration.variants.length {
    variant := info.declaration.variants[index].name
    _ := support.facts.variant(key, variant)
    label := "  case ${globalName("${key}.${variant}")}: return "
    names.push(label + support.literal(variant) + ";")
    values.push(label + (if info.texts then support.literal(info.values[index]) else info.values[index]) + ";")
  }
  // Only a corrupted value gets past the switch.
  for lines of [names, values] {
    lines.push("}")
    lines.push("inca_panic(INCA_FILE, 0, \"Invalid enum value\");")
  }
  // Names and texts are few, so these compare with each in turn.
  let byName: string[] = []
  let byValue: string[] = []
  for index of 0..<info.declaration.variants.length {
    variant := info.declaration.variants[index].name
    found := " { *variant = ${globalName("${key}.${variant}")}; return true; }"
    value := info.values[index]
    byName.push("if (inca_equal(given, ${support.literal(variant)}))" + found)
    byValue.push("if (${if info.texts then "inca_equal(given, ${support.literal(value)})" else "given == ${value}"})" + found)
  }
  for lines of [byName, byValue] { lines.push("return false;") }
  let variants = ""
  for variant of info.declaration.variants { variants += (if variants == "" then "" else ", ") + globalName("${key}.${variant.name}") }
  all := ["return inca_array_of(${support.element(type_)}, (int32_t[]){${variants}}, ${info.declaration.variants.length});"]
  _ := support.enumHelper(key, "values")
  _ := support.enumHelper(key, "fromName")
  _ := support.enumHelper(key, "fromValue")
  _ := support.enumHelper(key, "name")
  _ := support.enumHelper(key, "value")
  return functionText(enumPrototype(key, "values", false), all) + functionText(enumPrototype(key, "fromName", true), byName) + functionText(enumPrototype(key, "fromValue", info.texts), byValue) +
    functionText(enumPrototype(key, "name", true), names) + functionText(enumPrototype(key, "value", info.texts), values)
}

// ---- Module values ---------------------------------------------------------

function globals(support: Support, checked: CheckedModule): string {
  let text = if checked.globals.length > 0 then "\n" else ""
  for global of checked.globals {
    type_ := storage(global.type_)!
    support.facts.global(global.key)
    let value = ""
    if isCompileTime(global.value) { value = " = " + BodyEmitter { support }.emit(global.value).code }
    text += "${declarator(type_, globalName(global.key))}${value};\n"
  }
  return text
}

// The functions that set up a module's values and release them.
function lifetime(support: Support, checked: CheckedModule): string {
  let text = ""
  // Last initialized, first released.
  let releases: string[] = []
  let index = checked.globals.length - 1
  while index >= 0 {
    global := checked.globals[index]
    released := support.release(storage(global.type_)!, globalName(global.key))
    if released != "" { releases.push(released) }
    index -= 1
  }
  init := "void ${helperName(checked.path, "init")}(void)"
  fini := "void ${helperName(checked.path, "fini")}(void)"
  support.facts.helper(init)
  support.facts.helper(fini)
  text += emitBody(support, none, (body) => {
    body.scopes.push([])
    for global of checked.globals { body.global(global) }
    body.finish()
    return init
  })
  return text + functionText(fini, releases)
}

// ---- Interfaces ------------------------------------------------------------

// Calls through an interface land here and go on to the object's class. Only
// this file depends on which classes there are.
export function emitInterface(program: Program, declarations: Declarations, store: LayoutStore, interface_: InterfaceInfo): ModuleOutput {
  facts := Facts { declarations, store }
  support := Support { program, facts }
  key := interface_.type_.key
  implementors := facts.implementors(key)
  let text = ""

  let tests: string[] = []
  for implementor of implementors { tests.push("if (object->type == &${support.typeSymbol(implementor)}) return true;") }
  tests.push("(void)object;")
  tests.push("return false;")
  facts.helper(interfaceTest(key))
  text += functionText(interfaceTest(key), tests)

  for field of interface_.fields {
    type_ := storage(field.type_) else { continue }
    read := (class_: string): string => {
      own := program.classes.get(class_)!.field(field.name)!
      _ := facts.field(class_, field.name)
      place := "((${globalName(class_)} *)self)->${fieldName(field.name)}"
      value := if own.type_.is_(field.type_) then place else "(${valueSpelling(type_)})${place}"
      retained := support.retain(type_, if type_.holdsStruct() then "(*out)" else "value")
      return if type_.holdsStruct() then "{ *out = ${value}; ${retained} return; }" else "{ ${declarator(type_, "value")} = ${value}; ${retained} return value; }"
    }
    text += dispatcher(support, "${key}.${field.name}.get", implementors, read)
    if field.mutable {
      text += dispatcher(support, "${key}.${field.name}.set", implementors, (class_) => {
        _ := facts.field(class_, field.name)
        place := "((${globalName(class_)} *)self)->${fieldName(field.name)}"
        given := if type_.holdsStruct() then "*a0" else "a0"
        return "{ ${declarator(type_, "value")} = ${given}; ${declarator(type_, "old")} = ${place}; ${support.retain(type_, "value")} ${place} = value; ${support.release(type_, "old")} return; }"
      })
    }
  }
  for method of interface_.methods {
    declaration := declarations.functions.get(method.key)!
    let list = if declaration.result != none && declaration.result!.holdsStruct() then "out, " else ""
    let rest = ""
    for index of 0..<declaration.params.length { rest += ", a${index}" }
    text += dispatcher(support, method.key, implementors, (class_) => {
      own := facts.function_("${class_}.${method.name}")!
      call := "${globalName(own.key)}(${list}(${globalName(class_)} *)self${rest})"
      if declaration.result == none || declaration.result!.holdsStruct() { return "{ ${call}; return; }" }
      return "return (${valueSpelling(declaration.result!)})${call};"
    })
  }
  name := fileName(key)
  source := "#include \"${name}.h\"\n${if support.data == "" then "" else "\n" + support.data}${text}"
  return ModuleOutput { name, header: emitHeader(facts), source, facts }
}

function dispatcher(support: Support, key: string, implementors: string[], arm: (class_: string): string): string {
  declaration := support.facts.function_(key)!
  let names: string[] = []
  let lines: string[] = []
  for index of 0..<declaration.params.length { names.push("a${index}") }
  for class_ of implementors { lines.push("if (self->type == &${support.typeSymbol(class_)}) ${arm(class_)}") }
  for name of names { lines.push("(void)${name};") }
  // Every class that can get here is listed above.
  lines.push("inca_panic(self->type->name, 0, \"No implementation\");")
  return functionText(prototype(declaration, names), lines)
}

// ---- Program entry ---------------------------------------------------------

// A library in WebAssembly, whose functions JavaScript calls. Each has a name
// there and one in the entry module; the latter takes and returns JSON.
export function emitLibrary(program: Program, declarations: Declarations, names: string[], callerName: (name: string): string): string {
  let text = "#include \"inca.h\"\n#include <emscripten/emscripten.h>\n\n"
  let start = "\nstatic void start(void) {\n"
  for module of program.modules {
    text += "void ${helperName(module.path, "init")}(void);\n"
    start += "  ${helperName(module.path, "init")}();\n"
  }
  let calls = ""
  for name of names {
    key := "${program.entry!.path}:${callerName(name)}"
    text += prototype(declarations.functions.get(key)!) + ";\n"
    calls += "EMSCRIPTEN_KEEPALIVE char *inca_export_${name}(const char *json) { return inca_library_call(${globalName(key)}, json); }\n"
  }
  return "${text}${start}}\nEMSCRIPTEN_KEEPALIVE char *inca_library_begin(void) { return inca_library_start(start); }\n${calls}"
}

// Depends only on the list of modules and the signature of main().
//
// With `hosted`, as on iOS, std/game or other C code may define
// inca_run_program to start the system's part of an application first.
export function emitMain(program: Program, declarations: Declarations, hosted: bool = false): string {
  key := "${program.entry!.path}:main"
  main := declarations.functions.get(key)!
  let text = "#include \"inca.h\"\n\n"
  for module of program.modules {
    text += "void ${helperName(module.path, "init")}(void);\nvoid ${helperName(module.path, "fini")}(void);\n"
  }
  text += prototype(main) + ";\n\n${if hosted then "static int program" else "int main"}(int count, char **values) {\n  inca_watch_stack();\n"
  for module of program.modules { text += "  ${helperName(module.path, "init")}();\n" }
  let argument = ""
  if main.params.length > 0 {
    text += "  inca_array *arguments = inca_arguments(count, values);\n"
    argument = "arguments"
  } else { text += "  (void)count;\n  (void)values;\n" }
  text += if main.result == none then "  int status = 0;\n  ${globalName(key)}(${argument});\n" else "  int status = ${globalName(key)}(${argument});\n"
  if argument != "" { text += "  INCA_RELEASE_PRESENT(arguments);\n" }
  text += "  inca_work_quit(status);\n"
  let index = program.modules.length - 1
  while index >= 0 {
    text += "  ${helperName(program.modules[index].path, "fini")}();\n"
    index -= 1
  }
  text += "  return inca_finish(status);\n}\n"
  if hosted {
    text += "\n__attribute__((weak)) int inca_run_program(int count, char **values, int (*run)(int, char **)) { return run(count, values); }\n"
    text += "\nint main(int count, char **values) { return inca_run_program(count, values, program); }\n"
  }
  return text
}
