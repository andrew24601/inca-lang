// Emits one module's C file and its private header, and the program entry.

import { CheckedDefault, CheckedFunction, CheckedModule } from "../check/tree"
import { isCompileTime } from "../check/initializers"
import { Program } from "../check/program"
import { Type } from "../check/types"
import { Declarations, ValueType } from "../facts/declarations"
import { Facts } from "../facts/facts"
import { LayoutStore } from "../layout/layout"
import { BodyEmitter } from "./body"
import { declarator, emitHeader, prototype } from "./header"
import { fieldName, globalName, helperName } from "./names"
import { Support, argumentPrototype, enumPrototype, quoted, structPrototype } from "./support"
import { storage } from "./values"

export class ModuleOutput {
  // File name without extension, unique within the program.
  name: string
  header: string
  source: string
  facts: Facts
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

  name := fileName(checked.path)
  let source = "#include \"${name}.h\"\n\n#define INCA_FILE ${quoted(checked.file.substring(1))}\n"
  if support.data != "" { source += "\n" + support.data }
  return ModuleOutput { name, header: emitHeader(facts), source: source + text, facts }
}

function noDefaults(): CheckedDefault[] => []

export function fileName(path: string): string => globalName(path).substring(2)

function functionText(prototype_: string, lines: string[]): string {
  let text = "\n${prototype_} {\n"
  for line of lines { text += "  ${line}\n" }
  return text + "}\n"
}

// Struct locals that turn out to be changed in place need their own copy, so
// emission repeats until it knows them all.
function emitBody(support: Support, result: ValueType | none, write: (body: BodyEmitter): string): string {
  let mutated: Set<int> = []
  while true {
    body := BodyEmitter { support, result, mutated }
    prototype_ := write(body)
    let complete = true
    for id of body.found { if !mutated.has(id) { mutated.add(id); complete = false } }
    if complete { return functionText(prototype_, body.lines) }
  }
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
  let releases: string[] = []
  owner := if type_.kind == .Class then "self->" else "value->"
  for field of support.program.classes.get(key)!.fields {
    place := owner + fieldName(field.name)
    stored := storage(field.type_)!
    if support.owns(stored) {
      retains.push(support.retain(stored, place))
      releases.push(support.release(stored, place))
    }
  }
  for what of (if type_.kind == .Class then ["new", "defaults"] else ["defaults", "retain", "release", "equals"]) { _ := support.structHelper(key, what) }

  if type_.kind == .Class {
    let drop = "NULL"
    if releases.length > 0 {
      drop = helperName(key, "drop")
      let lines: string[] = ["${name} *self = object;"]
      for line of releases { lines.push(line) }
      text += functionText("static void ${drop}(void *object)", lines)
    }
    text += "\nstatic const inca_type ${helperName(key, "type")} = {${quoted(key.substring(key.indexOf(":") + 1))}, ${drop}};\n"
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
  _ := support.enumHelper(key, "name")
  _ := support.enumHelper(key, "value")
  return functionText(enumPrototype(key, "name", true), names) + functionText(enumPrototype(key, "value", info.texts), values)
}

// ---- Module values ---------------------------------------------------------

function globals(support: Support, checked: CheckedModule): string {
  let text = if checked.globals.length > 0 then "\n" else ""
  // Last initialized, first released.
  let releases: string[] = []
  for global of checked.globals {
    type_ := storage(global.type_)!
    support.facts.global(global.key)
    let value = ""
    if isCompileTime(global.value) { value = " = " + BodyEmitter { support }.emit(global.value).code }
    text += "${declarator(type_, globalName(global.key))}${value};\n"
  }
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

// ---- Program entry ---------------------------------------------------------

// Depends only on the list of modules and the signature of main().
export function emitMain(program: Program, declarations: Declarations): string {
  key := "${program.entry!.path}:main"
  main := declarations.functions.get(key)!
  let text = "#include \"inca.h\"\n\n"
  for module of program.modules {
    text += "void ${helperName(module.path, "init")}(void);\nvoid ${helperName(module.path, "fini")}(void);\n"
  }
  text += prototype(main) + ";\n\nint main(int count, char **values) {\n"
  for module of program.modules { text += "  ${helperName(module.path, "init")}();\n" }
  let argument = ""
  if main.params.length > 0 {
    text += "  inca_array *arguments = inca_arguments(count, values);\n"
    argument = "arguments"
  } else { text += "  (void)count;\n  (void)values;\n" }
  text += if main.result == none then "  int status = 0;\n  ${globalName(key)}(${argument});\n" else "  int status = ${globalName(key)}(${argument});\n"
  if argument != "" { text += "  INCA_RELEASE(arguments);\n" }
  let index = program.modules.length - 1
  while index >= 0 {
    text += "  ${helperName(program.modules[index].path, "fini")}();\n"
    index -= 1
  }
  return text + "  return inca_finish(status);\n}\n"
}
