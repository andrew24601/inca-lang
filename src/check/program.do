// Modules, names and declared types for a whole program.

import {
  ClassDeclaration, EnumDeclaration, ExportList, Expression, FunctionDeclaration, ImportDeclaration, ImmutableBinding,
  InterfaceDeclaration, LetDeclaration, Program as Syntax, ReadonlyDeclaration, ConstDeclaration, SourceSpan, TypeAliasDeclaration,
  TypeAnnotation, NamedType, ArrayType, UnionType, StringLiteral, IntLiteral, UnaryExpression,
} from "../syntax/ast"
import { ModuleResolver } from "../syntax/resolver"
import { Diagnostic, SemanticLocation, SemanticSpan, SourceFile } from "../syntax/semantic"
import { Parser } from "../syntax/parser"
import { Type, arrayOf, nominal, optional, primitive, resultOf, simple } from "./types"

export class FieldInfo {
  name: string
  type_: Type
  mutable: bool
  private_: bool
  default_: Expression | none
}

export class ParamInfo {
  name: string
  type_: Type
  default_: Expression | none
}

export class FunctionInfo {
  key: string
  name: string
  module: Module
  params: ParamInfo[]
  let result: Type
  static_: bool
  private_: bool
  owner: ClassInfo | none
  declaration: FunctionDeclaration
}

export class ClassInfo {
  type_: Type
  module: Module
  declaration: ClassDeclaration
  let fields: FieldInfo[] = []
  let methods: FunctionInfo[] = []

  field(name: string): FieldInfo | none => fields.find(=> it.name == name)
  method(name: string): FunctionInfo | none => methods.find(=> it.name == name)
}

export class GlobalInfo {
  key: string
  module: Module
  mutable: bool
  annotation: TypeAnnotation | none
  value: Expression
  span: SourceSpan
  let type_: Type | none = none
  let resolving: bool = false
}

export class EnumInfo {
  type_: Type
  declaration: EnumDeclaration
  // Declared backing values, as C literals or source text.
  let texts: bool = false
  let values: string[] = []
}

export class AliasInfo {
  module: Module
  declaration: TypeAliasDeclaration
  let resolving: bool = false
}

export type Entity = ClassInfo | EnumInfo | FunctionInfo | GlobalInfo | AliasInfo

export class Module {
  // Without the extension or a leading slash.
  path: string
  file: string
  syntax: Syntax
  // Declared here, and everything visible here including imports.
  own: Map<string, Entity> = {}
  visible: Map<string, Entity> = {}
  exports: Map<string, Entity> = {}
  let imports: Module[] = []
}

export class Program {
  resolver: ModuleResolver
  diagnostics: Diagnostic[] = []
  // Dependencies first, which is also initialization order.
  modules: Module[] = []
  byFile: Map<string, Module> = {}
  classes: Map<string, ClassInfo> = {}
  enums: Map<string, EnumInfo> = {}
  functions: Map<string, FunctionInfo> = {}
  let entry: Module | none = none

  error(module: Module, span: SourceSpan, message: string): none { errorAt(module.file, span, message) }

  errorAt(file: string, span: SourceSpan, message: string): none {
    start := SemanticLocation { line: span.start.line, column: span.start.column, offset: span.start.offset }
    end := SemanticLocation { line: span.end.line, column: span.end.column, offset: span.end.offset }
    // Defaults and inferred globals can be visited from several places.
    for seen of diagnostics {
      if seen.module == file && seen.message == message && seen.span.start.offset == start.offset { return }
    }
    diagnostics.push(Diagnostic { severity: "error", message, module: file, span: SemanticSpan { start, end } })
  }

  resolveType(annotation: TypeAnnotation, module: Module): Type {
    case annotation {
      array: ArrayType -> { return arrayOf(resolveType(array.elementType, module), array.readonly_) }
      union: UnionType -> {
        let present: Type | none = none
        let absent = false
        for member of union.types {
          type_ := resolveType(member, module)
          if type_.kind == .None { absent = true; continue }
          if type_.isUnknown() { return type_ }
          if existing := present {
            if !existing.is_(type_) { return unsupported(module, union.span, "Unions other than \"T | none\" are") }
          }
          present = type_
        }
        type_ := present ?? simple(.None)
        return if absent then optional(type_) else type_
      }
      named: NamedType -> { return resolveNamed(named, module) }
      other: TypeAnnotation -> { return unsupported(module, other.span, "Function and weak types are") }
    }
  }

  private resolveNamed(named: NamedType, module: Module): Type {
    if type_ := primitive(named.name) { return type_ }
    if named.name == "Result" && named.typeArgs.length == 2 {
      return resultOf(resolveType(named.typeArgs[0], module), resolveType(named.typeArgs[1], module))
    }
    if named.typeArgs.length > 0 { return unsupported(module, named.span, "Generic type \"${named.name}\" is") }
    entity := module.visible.get(named.name) else {
      error(module, named.span, "Unknown type \"${named.name}\"")
      return simple(.Unknown)
    }
    case entity {
      class_: ClassInfo -> { return class_.type_ }
      enum_: EnumInfo -> { return enum_.type_ }
      alias: AliasInfo -> {
        if alias.resolving {
          error(alias.module, alias.declaration.span, "Type \"${named.name}\" refers to itself")
          return simple(.Unknown)
        }
        alias.resolving = true
        type_ := resolveType(alias.declaration.type_, alias.module)
        alias.resolving = false
        return type_
      }
      _ -> {
        error(module, named.span, "\"${named.name}\" is not a type")
        return simple(.Unknown)
      }
    }
  }

  unsupported(module: Module, span: SourceSpan, what: string): Type {
    error(module, span, "${what} not supported yet")
    return simple(.Unknown)
  }
}

export function moduleKey(file: string): string {
  name := if file.startsWith("/") then file.substring(1) else file
  return if name.endsWith(".inca") then name.substring(0, name.length - 5)
    else if name.endsWith(".do") then name.substring(0, name.length - 3) else name
}

export function loadProgram(resolver: ModuleResolver, entry: string): Program {
  program := Program { resolver }
  zero := parsePosition()
  source := resolver.find(entry) else {
    program.errorAt(entry, zero, "Cannot find \"${entry}\"")
    return program
  }
  program.entry = loadModule(program, source)
  for module of program.modules { resolveImports(program, module) }
  for module of program.modules { declareMembers(program, module) }
  return program
}

function parsePosition(): SourceSpan => Parser { source: "" }.parse().span

function loadModule(program: Program, source: SourceFile): Module | none {
  if module := program.byFile.get(source.path) { return module }
  parser := Parser { source: source.source, editorMode: true }
  syntax := parser.parse()
  for issue of parser.issues { program.errorAt(source.path, issue.span, issue.message) }
  module := Module { path: moduleKey(source.path), file: source.path, syntax }
  other := if source.path.endsWith(".inca") then ".do" else ".inca"
  if program.resolver.find("/" + module.path + other) != none {
    program.errorAt(source.path, syntax.span, "This module also exists as \"${module.path}${other}\"")
  }
  // Registered before its imports, so that a cycle finds it.
  program.byFile.set(source.path, module)
  for statement of syntax.statements {
    let specifier: string | none = none
    case statement {
      import_: ImportDeclaration -> { specifier = import_.source }
      list: ExportList -> { specifier = list.source }
      _ -> { }
    }
    if from := specifier {
      if !from.startsWith(".") {
        program.errorAt(source.path, statement.span, "Package import \"${from}\" is not supported yet")
        continue
      }
      target := program.resolver.resolve(source.path, from)
      dependency := program.resolver.find(target) else {
        program.errorAt(source.path, statement.span, "Cannot find module \"${from}\"")
        continue
      }
      if loaded := loadModule(program, dependency) { module.imports.push(loaded) }
    }
  }
  declareNames(program, module)
  program.modules.push(module)
  return module
}

function declareNames(program: Program, module: Module): none {
  for statement of module.syntax.statements {
    case statement {
      class_: ClassDeclaration -> {
        key := "${module.path}:${class_.name}"
        info := ClassInfo { type_: nominal(if class_.struct_ then .Struct else .Class, key), module, declaration: class_ }
        program.classes.set(key, info)
        declare(program, module, class_.name, info, class_.exported, class_.span)
        if class_.typeParams.length > 0 { _ := program.unsupported(module, class_.span, "Generic types are") }
        if class_.inclusions.length > 0 { _ := program.unsupported(module, class_.span, "Field inclusion is") }
        if class_.destructor_ != none { _ := program.unsupported(module, class_.span, "Destructors are") }
      }
      enum_: EnumDeclaration -> {
        info := EnumInfo { type_: nominal(.Enum, "${module.path}:${enum_.name}"), declaration: enum_ }
        program.enums.set(info.type_.key, info)
        declareEnumValues(program, module, info)
        declare(program, module, enum_.name, info, enum_.exported, enum_.span)
      }
      function_: FunctionDeclaration -> {
        info := declareFunction(program, module, function_, none)
        declare(program, module, function_.name, info, function_.exported, function_.span)
      }
      alias: TypeAliasDeclaration -> {
        if alias.typeParams.length > 0 { _ := program.unsupported(module, alias.span, "Generic aliases are") }
        declare(program, module, alias.name, AliasInfo { module, declaration: alias }, alias.exported, alias.span)
      }
      value: ReadonlyDeclaration -> { declareGlobal(program, module, value.name, value.type_, value.value, false, value.exported, value.span) }
      value: ConstDeclaration -> { declareGlobal(program, module, value.name, value.type_, value.value, false, value.exported, value.span) }
      value: ImmutableBinding -> { declareGlobal(program, module, value.name, value.type_, value.value, false, value.exported, value.span) }
      value: LetDeclaration -> { declareGlobal(program, module, value.name, value.type_, value.value, true, false, value.span) }
      _: ImportDeclaration | ExportList -> { }
      interface_: InterfaceDeclaration -> { _ := program.unsupported(module, interface_.span, "Interfaces are") }
      _ -> { _ := program.unsupported(module, statement.span, "Top-level statements are") }
    }
  }
}

function declare(program: Program, module: Module, name: string, entity: Entity, exported: bool, span: SourceSpan): none {
  if module.own.has(name) { program.error(module, span, "\"${name}\" is already declared") }
  module.own.set(name, entity)
  module.visible.set(name, entity)
  if exported { module.exports.set(name, entity) }
}

function declareGlobal(
  program: Program, module: Module, name: string, annotation: TypeAnnotation | none, value: Expression,
  mutable: bool, exported: bool, span: SourceSpan,
): none {
  declare(program, module, name, GlobalInfo { key: "${module.path}:${name}", module, mutable, annotation, value, span }, exported, span)
}

function declareEnumValues(program: Program, module: Module, info: EnumInfo): none {
  let next = 0
  for variant of info.declaration.variants {
    value := variant.value else {
      if info.texts { program.error(module, variant.span, "Every variant of a string enum needs a value") }
      info.values.push("${next}")
      next += 1
      continue
    }
    number := constantInt(value)
    if number != none {
      next = number! + 1
      info.values.push("${number!}")
      continue
    }
    if text := value as StringLiteral {
      if info.values.length > 0 && !info.texts { program.error(module, variant.span, "An enum cannot mix integer and string values") }
      info.texts = true
      info.values.push(text.value)
      continue
    }
    program.error(module, variant.span, "An enum value must be an integer or string literal")
    info.values.push("0")
  }
}

function constantInt(value: Expression): int | none {
  case value {
    literal: IntLiteral -> { return literal.value }
    unary: UnaryExpression -> {
      inner := constantInt(unary.operand) else { return none }
      return if unary.operator == "-" then -inner else none
    }
    _ -> { return none }
  }
}

// Signature types are filled in later, once every name is known.
function declareFunction(program: Program, module: Module, declaration: FunctionDeclaration, owner: ClassInfo | none): FunctionInfo {
  key := if class_ := owner then "${class_.type_.key}.${declaration.name}" else "${module.path}:${declaration.name}"
  if declaration.typeParams.length > 0 { _ := program.unsupported(module, declaration.span, "Generic functions are") }
  if declaration.native_ { _ := program.unsupported(module, declaration.span, "Native imports are") }
  return FunctionInfo {
    key, name: declaration.name, module, params: [], result: simple(.None),
    static_: declaration.static_, private_: declaration.private_, owner, declaration,
  }
}

function resolveImports(program: Program, module: Module): none {
  for statement of module.syntax.statements {
    case statement {
      import_: ImportDeclaration -> {
        from := program.byFile.get(program.resolver.resolve(module.file, import_.source)) else { continue }
        for specifier of import_.specifiers {
          entity := findExport(program, from, specifier.name, []) else {
            program.error(module, specifier.span, "\"${import_.source}\" does not export \"${specifier.name}\"")
            continue
          }
          name := specifier.alias ?? specifier.name
          if module.own.has(name) { program.error(module, specifier.span, "\"${name}\" is already declared") }
          module.visible.set(name, entity)
        }
      }
      _ -> { }
    }
  }
}

// Follows re-exports. Works during import resolution in any module order,
// because it reads syntax and declared names only.
function findExport(program: Program, module: Module, name: string, path: string[]): Entity | none {
  if entity := module.exports.get(name) { return entity }
  mark := "${module.file}:${name}"
  if path.contains(mark) { return none }
  path.push(mark)
  for statement of module.syntax.statements {
    list := statement as ExportList else { continue }
    for specifier of list.specifiers {
      if (specifier.alias ?? specifier.name) != name { continue }
      if source := list.source {
        from := program.byFile.get(program.resolver.resolve(module.file, source)) else { return none }
        return findExport(program, from, specifier.name, path)
      }
      if own := module.own.get(specifier.name) { return own }
      return findImported(program, module, specifier.name, path)
    }
  }
  return none
}

function findImported(program: Program, module: Module, name: string, path: string[]): Entity | none {
  for statement of module.syntax.statements {
    import_ := statement as ImportDeclaration else { continue }
    for specifier of import_.specifiers {
      if (specifier.alias ?? specifier.name) != name { continue }
      from := program.byFile.get(program.resolver.resolve(module.file, import_.source)) else { return none }
      return findExport(program, from, specifier.name, path)
    }
  }
  return none
}

function declareMembers(program: Program, module: Module): none {
  for _, entity of module.own {
    case entity {
      class_: ClassInfo -> { declareClass(program, class_) }
      function_: FunctionInfo -> { resolveSignature(program, function_) }
      _ -> { }
    }
  }
}

function declareClass(program: Program, class_: ClassInfo): none {
  module := class_.module
  for field of class_.declaration.fields {
    if field.static_ { _ := program.unsupported(module, field.span, "Static fields are"); continue }
    if field.weak_ { _ := program.unsupported(module, field.span, "Weak references are"); continue }
    annotation := field.type_ else {
      _ := program.unsupported(module, field.span, "Fields without a type are")
      continue
    }
    type_ := program.resolveType(annotation, module)
    if type_.kind == .None || type_.kind == .Never || type_.kind == .Range { program.error(module, field.span, "A field cannot have this type") }
    for name of field.names {
      if class_.field(name) != none { program.error(module, field.span, "Field \"${name}\" is already declared") }
      class_.fields.push(FieldInfo { name, type_, mutable: field.let_, private_: field.private_, default_: field.defaultValue })
    }
  }
  for method of class_.declaration.methods {
    if method.name == "constructor" { _ := program.unsupported(module, method.span, "Custom constructors are"); continue }
    if class_.method(method.name) != none || class_.field(method.name) != none {
      program.error(module, method.span, "Member \"${method.name}\" is already declared")
    }
    info := declareFunction(program, module, method, class_)
    resolveSignature(program, info)
    class_.methods.push(info)
  }
}

function resolveSignature(program: Program, info: FunctionInfo): none {
  for param of info.declaration.params {
    annotation := param.type_ else {
      program.error(info.module, param.span, "Parameter \"${param.name}\" needs a type")
      continue
    }
    info.params.push(ParamInfo { name: param.name, type_: program.resolveType(annotation, info.module), default_: param.defaultValue })
  }
  if annotation := info.declaration.returnType { info.result = program.resolveType(annotation, info.module) }
  program.functions.set(info.key, info)
}

// Structs may not contain themselves, even through `| none` or a Result.
export function checkStructContainment(program: Program): none {
  for _, class_ of program.classes {
    if class_.type_.kind == .Struct && contains(program, class_, class_.type_, []) {
      program.error(class_.module, class_.declaration.span, "Struct \"${class_.declaration.name}\" contains itself; use a class or an array")
    }
  }
}

function contains(program: Program, in_: ClassInfo, target: Type, path: string[]): bool {
  if path.contains(in_.type_.key) { return false }
  path.push(in_.type_.key)
  for field of in_.fields { if embeds(program, field.type_, target, path) { return true } }
  return false
}

function embeds(program: Program, type_: Type, target: Type, path: string[]): bool {
  if type_.kind == .Optional || type_.kind == .Result { return type_.args.some(=> embeds(program, it, target, path)) }
  if type_.kind != .Struct { return false }
  if type_.is_(target) { return true }
  if inner := program.classes.get(type_.key) { return contains(program, inner, target, path) }
  return false
}
