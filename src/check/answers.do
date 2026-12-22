// Answers to the questions that units record, as text that differs whenever
// the answer does. Each covers at least as much as the code that recorded the
// question looked at: covering more only means extra checking.

import {
  ArrayType, AstFunctionType, BoolLiteral, CallExpression, ConstructExpression, CharLiteral, DoubleLiteral, Expression, FloatLiteral, FunctionDeclaration, Identifier, IntLiteral,
  LongLiteral, MemberExpression, NamedType, StringLiteral, TypeAnnotation, TypeParameterConstraint, UnaryExpression, UnionType, WeakType,
} from "../syntax/ast"
import {
  AliasInfo, ClassInfo, Entity, EnumInfo, FieldInfo, FunctionInfo, GlobalInfo, InterfaceInfo, Module, Program, SEPARATOR, callerFields, isCaller, requiredFields,
} from "./program"
import { Type, describeType, primitive } from "./types"

// Every unit asks both of these about its own module: how its declarations
// resolve, and what its imports are.
export function declaredQuestion(file: string): string => "declared" + SEPARATOR + file
export function importsQuestion(file: string): string => "imports" + SEPARATOR + file

// `none` means that the answer needs instances that do not exist yet.
export function answer(program: Program, question: string): string | none {
  words := question.split(SEPARATOR)
  subject := words[1]
  case words[0] {
    "declared" -> { return if module := program.byFile.get(subject) then declared(module) else "missing" }
    "imports" -> { return if module := program.byFile.get(subject) then imports(module) else "missing" }
    "template" -> {
      module := program.byFile.get(subject) else { return "missing" }
      entity := module.own.get(words[2]) else { return "missing" }
      return template(entity)
    }
    "member" -> { return member(program, subject, words[2]) }
    "shape" -> {
      class_ := program.classes.get(subject) else { return "missing" }
      let text = ""
      for field of class_.fields { text += describeField(field, class_.module) + ";" }
      return text
    }
    "required" -> {
      class_ := program.classes.get(subject) else { return "missing" }
      let text = ""
      for name of requiredFields(class_) { text += name + " " }
      for name of callerFields(class_) { text += "@${name} " }
      return text
    }
    "variant" -> {
      enum_ := program.enums.get(subject) else { return "missing" }
      return "${enum_.declaration.variants.some((variant): bool => variant.name == words[2])}"
    }
    "variants" -> {
      enum_ := program.enums.get(subject) else { return "missing" }
      let text = ""
      for variant of enum_.declaration.variants { text += variant.name + " " }
      return text
    }
    "texts" -> { return if enum_ := program.enums.get(subject) then "${enum_.texts}" else "missing" }
    "backings" -> {
      enum_ := program.enums.get(subject) else { return "missing" }
      let text = ""
      for value of enum_.values { text += value + SEPARATOR }
      return text
    }
    "classes" -> {
      interface_ := program.interfaces.get(subject) else { return none }
      let text = ""
      for key of program.implementors(interface_.type_) { text += key + " " }
      return text
    }
    "hashable" -> {
      class_ := program.classes.get(subject) else { return none }
      return "${program.hashable(class_.type_)}"
    }
    "conforms" -> {
      from := typeWithKey(program, subject) else { return none }
      target := typeWithKey(program, words[2]) else { return none }
      return if target.kind == .Interface then "${program.conforms(from, target)}" else "missing"
    }
    _ -> { panic("unknown question ${question}") }
  }
}

function typeWithKey(program: Program, key: string): Type | none {
  if class_ := program.classes.get(key) { return class_.type_ }
  if interface_ := program.interfaces.get(key) { return interface_.type_ }
  return none
}

// ---- Resolved declarations -------------------------------------------------

function declared(module: Module): string {
  let text = ""
  for name, entity of module.own {
    text += name + " "
    case entity {
      class_: ClassInfo -> {
        if class_.generic { text += template(class_) }
        else {
          for field of class_.fields { text += describeField(field, module) + ";" }
          for method of class_.methods { text += describeFunction(method) + ";" }
          for global of class_.statics { text += describeGlobal(global) + ";" }
        }
      }
      interface_: InterfaceInfo -> { text += if interface_.generic then template(interface_) else describeInterface(interface_) }
      _ -> { text += describeEntity(entity) }
    }
    text += "\n"
  }
  return text
}

// Values and functions are described in full. A type is only named, because
// whoever uses more than its name asks about that.
function imports(module: Module): string {
  let text = ""
  for name, entity of module.visible { if !module.own.has(name) { text += "${name} ${describeEntity(entity)}\n" } }
  return text
}

function describeEntity(entity: Entity): string => case entity {
  class_: ClassInfo -> "${if class_.generic then "generic " else ""}${describeType(class_.type_)}"
  interface_: InterfaceInfo -> "${if interface_.generic then "generic " else ""}${describeType(interface_.type_)}"
  enum_: EnumInfo -> describeType(enum_.type_)
  function_: FunctionInfo -> describeFunction(function_)
  global: GlobalInfo -> describeGlobal(global)
  alias: AliasInfo -> "alias ${list(alias.declaration.typeParams)} ${describeAnnotation(alias.declaration.type_, alias.module, alias.declaration.typeParams, [])}"
}

function describeGlobal(global: GlobalInfo): string =>
  "${global.key} ${global.mutable} ${if type_ := global.type_ then describeType(type_) else "unresolved"}"

function describeInterface(interface_: InterfaceInfo): string {
  let text = ""
  for field of interface_.fields { text += describeField(field, interface_.module) + ";" }
  for method of interface_.methods { text += describeFunction(method) + ";" }
  return text
}

function member(program: Program, key: string, name: string): string {
  if class_ := program.classes.get(key) {
    if field := class_.fields.find(=> it.name == name) { return "field ${describeField(field, class_.module)}" }
    if method := class_.methods.find(=> it.name == name) { return "method ${describeFunction(method)}" }
    if global := class_.statics.find(=> it.key.endsWith("." + name)) { return "static ${describeGlobal(global)}" }
    return "none"
  }
  if interface_ := program.interfaces.get(key) {
    if field := interface_.fields.find(=> it.name == name) { return "field ${describeField(field, interface_.module)}" }
    if method := interface_.methods.find(=> it.name == name) { return "method ${describeFunction(method)}" }
    return "none"
  }
  return "missing"
}

function describeField(field: FieldInfo, module: Module): string {
  value := if literal := field.default_ then (if field.fixed then describeValue(literal, module) else givenLater(literal)) else "required"
  return "${field.name} ${field.mutable} ${field.private_} ${field.readonly_} ${value} ${describeType(field.type_)}"
}

function describeFunction(function_: FunctionInfo): string {
  if function_.generic { return "${function_.key} ${describeSignature(function_.declaration, function_.module, [])}" }
  let text = "${function_.key} ${function_.static_} ${function_.private_} ${function_.declaration.isolated_}"
  for param of function_.params { text += " ${param.name} ${describeDefault(param.default_)} ${describeType(param.type_)}" }
  return text + " -> " + describeType(function_.result)
}

// ---- Generic declarations --------------------------------------------------

// These are described as written, with every name replaced by what it means.
function template(entity: Entity): string {
  case entity {
    class_: ClassInfo -> {
      declaration := class_.declaration
      module := class_.module
      names := declaration.typeParams
      let text = "${describeType(class_.type_)} ${list(names)} ${describeConstraints(declaration.typeParamConstraints, module, names)}"
      for field of declaration.fields {
        value := if literal := field.defaultValue then (if field.const_ then describeValue(literal, module) else givenLater(literal)) else "required"
        type_ := if annotation := field.type_ then describeAnnotation(annotation, module, names, []) else if value := field.defaultValue then "like ${describeSource(value, module, names)}" else "untyped"
        text += "${list(field.names.cloneReadonly())} ${field.static_} ${field.let_} ${field.private_} ${field.readonly_} ${field.weak_} ${value} ${type_};"
      }
      for method of declaration.methods { text += describeSignature(method, module, names) + ";" }
      return text
    }
    interface_: InterfaceInfo -> {
      declaration := interface_.declaration
      names := declaration.typeParams
      let text = "${describeType(interface_.type_)} ${list(names)} "
      for field of declaration.fields { text += "${field.name} ${field.let_} ${field.readonly_} ${describeAnnotation(field.type_, interface_.module, names, [])};" }
      for method of declaration.methods { text += describeSignature(method, interface_.module, names) + ";" }
      return text
    }
    function_: FunctionInfo -> { return describeFunction(function_) }
    _ -> { return "missing" }
  }
}

function describeSignature(declaration: FunctionDeclaration, module: Module, outer: readonly string[]): string {
  let names = outer.cloneMutable()
  for name of declaration.typeParams { names.push(name) }
  bound := names.cloneReadonly()
  let text = "${declaration.name} ${declaration.static_} ${declaration.private_} ${declaration.isolated_} ${list(declaration.typeParams)} ${describeConstraints(declaration.typeParamConstraints, module, bound)}"
  for param of declaration.params {
    type_ := if annotation := param.type_ then describeAnnotation(annotation, module, bound, []) else "none"
    text += "${param.name} ${describeDefault(param.defaultValue)} ${type_},"
  }
  return text + (if annotation := declaration.returnType then describeAnnotation(annotation, module, bound, []) else "none")
}

function describeConstraints(constraints: TypeParameterConstraint[], module: Module, names: readonly string[]): string {
  let text = ""
  for constraint of constraints { text += (if annotation := constraint.type_ then describeAnnotation(annotation, module, names, []) else "any") + "," }
  return text
}

// `path` holds the aliases being expanded, since one can refer to itself by
// mistake.
function describeAnnotation(annotation: TypeAnnotation, module: Module, names: readonly string[], path: string[]): string {
  case annotation {
    array: ArrayType -> { return "${array.readonly_}[${describeAnnotation(array.elementType, module, names, path)}]" }
    held: WeakType -> { return "weak ${describeAnnotation(held.type_, module, names, path)}" }
    union: UnionType -> {
      let text = "("
      for type_ of union.types { text += describeAnnotation(type_, module, names, path) + "|" }
      return text + ")"
    }
    function_: AstFunctionType -> {
      let text = "("
      for param of function_.params { text += "${param.name}:${describeAnnotation(param.type_, module, names, path)}," }
      return "${text}):${describeAnnotation(function_.returnType, module, names, path)}"
    }
    named: NamedType -> {
      let text = if names.contains(named.name) then "$" + named.name else describeName(named, module, path)
      if named.typeArgs.length == 0 { return text }
      text += "<"
      for argument of named.typeArgs { text += describeAnnotation(argument, module, names, path) + "," }
      return text + ">"
    }
  }
}

function describeName(named: NamedType, module: Module, path: string[]): string {
  // Built-in names win over declared ones only for types without arguments.
  if named.typeArgs.length == 0 && primitive(named.name) != none { return named.name }
  entity := module.visible.get(named.name) else { return named.name }
  if alias := entity as AliasInfo {
    key := "${alias.module.file}:${named.name}"
    if path.contains(key) { return key }
    inner := path.cloneMutable()
    inner.push(key)
    return "${key}${list(alias.declaration.typeParams)}=${describeAnnotation(alias.declaration.type_, alias.module, alias.declaration.typeParams, inner)}"
  }
  return case entity {
    class_: ClassInfo -> describeType(class_.type_)
    interface_: InterfaceInfo -> describeType(interface_.type_)
    enum_: EnumInfo -> describeType(enum_.type_)
    _ -> "?" + named.name
  }
}

// A value that fixes a field's type, such as `kind: "Loaded"`.
function describeValue(value: Expression, module: Module): string => case value {
  text: StringLiteral -> "\"${text.value}\""
  number: IntLiteral -> "${number.value}"
  number: LongLiteral -> "${number.value}L"
  number: DoubleLiteral -> "${number.value} ${number.raw}"
  number: FloatLiteral -> "${number.value}f ${number.raw}"
  bool_: BoolLiteral -> "${bool_.value}"
  char_: CharLiteral -> "'${int(char_.value)}"
  unary: UnaryExpression -> unary.operator + describeValue(unary.operand, module)
  member_: MemberExpression -> (if name := member_.object as Identifier && entity := module.visible.get(name.name) then describeEntity(entity) else "?") + "." + member_.property
  _ -> "?"
}

// What gives a field of a generic class its type, when only a value is written.
function describeSource(value: Expression, module: Module, names: readonly string[]): string => case value {
  made: ConstructExpression -> describeAnnotation(NamedType { kind: "named-type", name: made.type_, typeArgs: made.typeArgs, span: made.span }, module, names, [])
  call: CallExpression -> if name := call.callee as Identifier && entity := module.visible.get(name.name) then (
    if _ := entity as ClassInfo then describeAnnotation(NamedType { kind: "named-type", name: name.name, typeArgs: call.typeArgs, span: call.span }, module, names, [])
    else describeEntity(entity)) else "?"
  unary: UnaryExpression -> describeSource(unary.operand, module, names)
  _: StringLiteral -> "string"
  _: IntLiteral -> "int"
  _: LongLiteral -> "long"
  _: DoubleLiteral -> "double"
  _: FloatLiteral -> "float"
  _: BoolLiteral -> "bool"
  _: CharLiteral -> "char"
  _ -> describeValue(value, module)
}

function describeDefault(value: Expression | none): string => if given := value then givenLater(given) else "required"
function givenLater(value: Expression): string => if isCaller(value) then "caller" else "optional"

function list(names: readonly string[]): string {
  let text = "["
  for name of names { text += name + "," }
  return text + "]"
}
