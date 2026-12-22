// Modules, names and declared types for a whole program.

import {
  CallExpression, ConstructExpression, Identifier, ClassDeclaration, EnumDeclaration, ExportList, Expression, FunctionDeclaration, ImportDeclaration, ImmutableBinding,
  InterfaceDeclaration, LetDeclaration, Program as Syntax, ReadonlyDeclaration, ConstDeclaration, SourceSpan, TypeAliasDeclaration,
  TypeAnnotation, NamedType, ArrayType, UnionType, StringLiteral, CallerExpression, IntLiteral, UnaryExpression,
  AstFunctionType, Block, WeakType, TypeParameterConstraint, MemberExpression, MockImportDirective, EnumVariant, BoolLiteral, CharLiteral, LongLiteral, DoubleLiteral, FloatLiteral,
} from "../syntax/ast"
import { unfit } from "./serial"
import { Recorder, Unit } from "./units"
import { declarationsOnly } from "../syntax/stub"
import { ModuleResolver, STANDARD, locate } from "../syntax/resolver"
import { Diagnostic, SemanticLocation, SemanticSpan, SourceFile } from "../syntax/semantic"
import { Parser } from "../syntax/parser"
import { ISOLATED, Type, arrayOf, describeType, functionOf, keyList, mapOf, nominal, optional, primitive, resultOf, setOf, simple, typeName, unionOf, weakOf, frozen, isSerial, isSerialUnion, isTuple } from "./types"

// Used in descriptions and in the record kept between builds, so it must not
// occur in a module's path.
export readonly SEPARATOR = "\t"

export class FieldInfo {
  name: string
  type_: Type
  mutable: bool
  private_: bool
  readonly_: bool = false
  default_: Expression | none
  // `kind: "Loaded"`: always this value, which tells union arms apart.
  fixed: bool = false
}

export class ParamInfo {
  name: string
  type_: Type
  default_: Expression | none
}

// The concrete types a generic declaration's parameters stand for.
export type Bindings = Map<string, Type>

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
  bindings: Bindings
  // What `this` is, for methods of classes, structs and interfaces.
  self: Type | none = none
  // Set on the declaration of a generic function; its instances have none.
  generic: bool = false
}

export class ClassInfo {
  type_: Type
  module: Module
  declaration: ClassDeclaration
  name: string
  bindings: Bindings = {}
  // Type arguments, in order. Tuples have these too.
  args: Type[] = []
  generic: bool = false
  let declared: bool = false
  statics: GlobalInfo[] = []
  // Code being checked must use the functions below, which record that the
  // answer matters. These lists are for resolving declarations.
  let fields: FieldInfo[] = []
  let methods: FunctionInfo[] = []
  // The interfaces after "implements".
  interfaces: Type[] = []
  log: Recorder

  field(name: string): FieldInfo | none { ask("member", name); return fields.find(=> it.name == name) }
  method(name: string): FunctionInfo | none { ask("member", name); return methods.find(=> it.name == name) }
  static_(name: string): GlobalInfo | none { ask("member", name); return statics.find(=> it.key.endsWith("." + name)) }
  // Every field, in order.
  shape(): FieldInfo[] { ask("shape", ""); return fields }
  // Names of the fields that must be given.
  required(): string[] { ask("required", ""); return requiredFields(this) }

  private ask(what: string, name: string): none {
    // What a tuple has follows from its type, and what an instance has from
    // the declaration it is an instance of.
    if type_.key.startsWith("tuple:") { return }
    log.ask(module.file, if args.length > 0 then templateQuestion(module, this.name) else what + SEPARATOR + type_.key + SEPARATOR + name)
  }
}

export function requiredFields(class_: ClassInfo): string[] {
  let names: string[] = []
  for field of class_.fields { if field.default_ == none { names.push(field.name) } }
  return names
}

// Names of the fields that say where the object was constructed.
export function callerFields(class_: ClassInfo): string[] {
  let names: string[] = []
  for field of class_.fields { if isCaller(field.default_) { names.push(field.name) } }
  return names
}

export function templateQuestion(module: Module, name: string): string => "template" + SEPARATOR + module.file + SEPARATOR + name

export class InterfaceInfo {
  type_: Type
  module: Module
  declaration: InterfaceDeclaration
  bindings: Bindings = {}
  generic: bool = false
  let fields: FieldInfo[] = []
  let methods: FunctionInfo[] = []
  log: Recorder

  field(name: string): FieldInfo | none { ask(name); return fields.find(=> it.name == name) }
  method(name: string): FunctionInfo | none { ask(name); return methods.find(=> it.name == name) }

  private ask(name: string): none {
    log.ask(module.file, if bindings.size > 0 then templateQuestion(module, declaration.name) else "member" + SEPARATOR + type_.key + SEPARATOR + name)
  }
}

export class GlobalInfo {
  key: string
  module: Module
  mutable: bool
  frozen: bool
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
  file: string
  log: Recorder

  has(name: string): bool {
    log.ask(file, "variant" + SEPARATOR + type_.key + SEPARATOR + name)
    return declaration.variants.some((variant): bool => variant.name == name)
  }

  names(): string[] {
    log.ask(file, "variants" + SEPARATOR + type_.key)
    return declaration.variants.map((variant): string => variant.name)
  }

  // The backing value of each variant.
  backings(): string[] {
    log.ask(file, "backings" + SEPARATOR + type_.key)
    return values
  }

  hasTexts(): bool {
    log.ask(file, "texts" + SEPARATOR + type_.key)
    return texts
  }
}

export class AliasInfo {
  module: Module
  declaration: TypeAliasDeclaration
  let resolving: bool = false
}

export type Entity = InterfaceInfo | ClassInfo | EnumInfo | FunctionInfo | GlobalInfo | AliasInfo

export class Module {
  // Without the extension or a leading slash.
  path: string
  file: string
  syntax: Syntax
  // Declared here, and everything visible here including imports.
  let own: Map<string, Entity> = {}
  let visible: Map<string, Entity> = {}
  let exports: Map<string, Entity> = {}
  let imports: Module[] = []
  // Whether `syntax` has no function bodies, and the bodies once they have
  // been read after all. Keys are "function", "Class.method" and "Class.~".
  stub: bool = false
  bodies: Map<string, Expression | Block> = {}
  // The text without function bodies, for the next build.
  declarations: string
}

export class Program {
  resolver: ModuleResolver
  // The directory that module files are relative to, as an absolute path.
  let root: string = ""
  diagnostics: Diagnostic[] = []
  // Dependencies first, which is also initialization order.
  modules: Module[] = []
  byFile: Map<string, Module> = {}
  classes: Map<string, ClassInfo> = {}
  enums: Map<string, EnumInfo> = {}
  functions: Map<string, FunctionInfo> = {}
  interfaces: Map<string, InterfaceInfo> = {}
  globals: Map<string, GlobalInfo> = {}
  // Instances of generic declarations, in the order they were first needed.
  // Each becomes a C file of its own.
  classInstances: ClassInfo[] = []
  functionInstances: FunctionInfo[] = []
  // Checks that need every class to be known, run last.
  let deferred: ((): none)[] = []
  log: Recorder = Recorder {}
  private conformity: Map<string, bool> = {}
  let entry: Module | none = none
  // Declares what every module can see without an import.
  let prelude: Module | none = none
  // The directory that holds the standard packages, as an absolute path.
  let library: string = ""

  // Declarations refer to their module and class, which refer to them. Weak
  // references would cost time wherever a name is looked up. Nothing uses
  // declarations without their program, so they come apart when it goes.
  destructor {
    for module of modules {
      module.own = {}
      module.visible = {}
      module.exports = {}
      module.imports = []
    }
    for _, class_ of classes { class_.methods = [] }
  }

  // Never frees this program. For a process that soon ends, as freeing a large
  // one takes a tenth of the time of checking it.
  private let kept: Program | none = none
  keep(): none { kept = this }

  // Where a module's file really is.
  physical(file: string): string => if file.startsWith(STANDARD) then "${library}/${file.substring(STANDARD.length)}" else locate(root, file)

  // Queues a check, which records its questions for the unit that needs it.
  defer(check: (): none): none {
    owner := log.unit
    deferred.push((): none => {
      paused := log.pause()
      log.resume(owner)
      check()
      log.resume(paused)
    })
  }

  // ---- Function bodies ----

  // A module that has not changed is loaded without its bodies.
  body(function_: FunctionInfo): Expression | Block {
    if !function_.module.stub { return function_.declaration.body }
    return laterBody(function_.module, if class_ := function_.owner then "${class_.name}.${function_.name}" else function_.name)
  }

  destructor_(class_: ClassInfo): Block | none {
    block := class_.declaration.destructor_ else { return none }
    if !class_.module.stub { return block }
    case laterBody(class_.module, class_.name + ".~") { found: Block -> { return found }, _ -> { return none } }
  }

  private laterBody(module: Module, name: string): Expression | Block {
    if module.bodies.size == 0 {
      source := resolver.reread(module.file) else { return lostBody(module, "disappeared") }
      parser := Parser { source }
      syntax := parser.parseWithRecovery()
      if parser.issues.length > 0 { return lostBody(module, "changed") }
      for statement of syntax.statements {
        case statement {
          function_: FunctionDeclaration -> { module.bodies.set(function_.name, function_.body) }
          class_: ClassDeclaration -> {
            for method of class_.methods { module.bodies.set("${class_.name}.${method.name}", method.body) }
            if block := class_.destructor_ { module.bodies.set(class_.name + ".~", block) }
          }
          _ -> { }
        }
      }
    }
    found := module.bodies.get(name) else { return lostBody(module, "changed") }
    return found
  }

  // Files can change at any time. A build that relied on what it knew of them
  // gives up because of this error, and starts again without.
  private lostBody(module: Module, what: string): Block {
    error(module, module.syntax.span, "This file ${what} during the build")
    return Block { kind: "block", statements: [], span: module.syntax.span }
  }

  // Reports why a file could not be loaded, if it is there at all.
  addFailure(path: string): bool {
    failure := resolver.failure(path) else { return false }
    if !diagnostics.some(=> it.module == failure.module && it.message == failure.message) { diagnostics.push(failure) }
    return true
  }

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

  resolveType(annotation: TypeAnnotation, module: Module, bindings: Bindings): Type {
    case annotation {
      array: ArrayType -> { return arrayOf(resolveType(array.elementType, module, bindings), array.readonly_) }
      union: UnionType -> { return unionOf(union.types.map<Type>((member): Type => resolveType(member, module, bindings))) }
      named: NamedType -> { return resolveNamed(named, module, bindings) }
      function_: AstFunctionType -> {
        return functionOf(
          function_.params.map<Type>((param): Type => resolveType(param.type_, module, bindings)),
          resolveType(function_.returnType, module, bindings), function_.params.map<string>((param): string => param.name), function_.isolated_,
        )
      }
      held: WeakType -> {
        target := resolveType(held.type_, module, bindings)
        present := if target.kind == .Optional then target.args[0] else target
        if !present.isUnknown() && !present.isObject() && !present.isCollection() {
          error(module, held.span, "${typeName(target)} cannot be held weakly")
          return simple(.Unknown)
        }
        return weakOf(target)
      }
    }
  }

  private resolveNamed(named: NamedType, module: Module, bindings: Bindings): Type {
    if bound := bindings.get(named.name) { return bound }
    args := named.typeArgs.map<Type>((argument): Type => resolveType(argument, module, bindings))
    if args.some(=> it.isUnknown()) { return simple(.Unknown) }
    if type_ := builtinType(named, args, module) { return type_ }
    entity := module.visible.get(named.name) else {
      error(module, named.span, "Unknown type \"${named.name}\"")
      return simple(.Unknown)
    }
    case entity {
      class_: ClassInfo -> {
        if !class_.generic && args.length == 0 { return class_.type_ }
        if !takes(named, class_.declaration.typeParams.length, args.length, module) { return simple(.Unknown) }
        return instantiateClass(class_, args, named.span, module).type_
      }
      interface_: InterfaceInfo -> {
        if !interface_.generic && args.length == 0 { return interface_.type_ }
        if !takes(named, interface_.declaration.typeParams.length, args.length, module) { return simple(.Unknown) }
        return instantiateInterface(interface_, args).type_
      }
      enum_: EnumInfo -> { return enum_.type_ }
      alias: AliasInfo -> {
        if !takes(named, alias.declaration.typeParams.length, args.length, module) { return simple(.Unknown) }
        if alias.resolving {
          error(alias.module, alias.declaration.span, "Type \"${named.name}\" refers to itself")
          return simple(.Unknown)
        }
        alias.resolving = true
        type_ := resolveType(alias.declaration.type_, alias.module, bind(alias.declaration.typeParams, args))
        alias.resolving = false
        return type_
      }
      _ -> {
        error(module, named.span, "\"${named.name}\" is not a type")
        return simple(.Unknown)
      }
    }
  }

  private takes(named: NamedType, wanted: int, given: int, module: Module): bool {
    if wanted == given { return true }
    error(module, named.span, "\"${named.name}\" takes ${wanted} type arguments, got ${given}")
    return false
  }

  private builtinType(named: NamedType, args: Type[], module: Module): Type | none {
    if args.length == 0 {
      // Without arguments, a literal beside the annotation supplies them.
      open := simple(.Unknown)
      case named.name {
        "Map" | "ReadonlyMap" -> { return mapOf(open, open, named.name == "ReadonlyMap") }
        "Set" | "ReadonlySet" -> { return setOf(open, named.name == "ReadonlySet") }
        _ -> { return primitive(named.name) }
      }
    }
    case named.name {
      "Result" -> { if takes(named, 2, args.length, module) { return resultOf(args[0], args[1]) } }
      "Map" | "ReadonlyMap" -> {
        if takes(named, 2, args.length, module) && isKey(args[0], named, module) { return mapOf(args[0], args[1], named.name == "ReadonlyMap") }
      }
      "Set" | "ReadonlySet" -> {
        if takes(named, 1, args.length, module) && isKey(args[0], named, module) { return setOf(args[0], named.name == "ReadonlySet") }
      }
      "Tuple" -> { return tupleOf(args, module) }
      _ -> { return none }
    }
    return simple(.Unknown)
  }

  private isKey(type_: Type, named: NamedType, module: Module): bool {
    // A struct's fields may not be declared yet, so look when they are.
    defer((): none => {
      if !hashable(type_) { error(module, named.span, "${typeName(type_)} cannot be a ${if named.name.endsWith("Map") then "map key" else "set element"}") }
    })
    return true
  }

  // Whether values can be map keys: equality must be exact and never change.
  hashable(type_: Type): bool => case type_.kind {
    .Bool | .Byte | .Int | .Long | .Char | .String | .Enum | .Class | .Interface | .Unknown -> true
    .Union | .Optional -> !isSerialUnion(type_) && type_.args.every(=> hashable(it))
    .Struct -> structHashable(classes.get(type_.key)!)
    _ -> false
  }

  private structHashable(class_: ClassInfo): bool {
    // Asked even about a unit's own struct, whose fields may hold others.
    if unit := log.unit { unit.questions.add("hashable" + SEPARATOR + class_.type_.key) }
    paused := log.pause()
    answer := class_.fields.every(=> hashable(it.type_))
    log.resume(paused)
    return answer
  }

  classOf(type_: Type): ClassInfo | none {
    if class_ := classes.get(type_.key) { return class_ }
    return none
  }

  // ---- Instances ----

  bind(names: readonly string[], args: Type[]): Bindings {
    bindings: Bindings := {}
    for index of 0..<names.length { if index < args.length { bindings.set(names[index], args[index]) } }
    return bindings
  }

  instantiateClass(template: ClassInfo, args: Type[], span: SourceSpan, module: Module): ClassInfo {
    key := "${template.type_.key}<${keyList(args)}>"
    log.need(instanceNeed("class", template.module, "", template.name, args))
    log.ask(template.module.file, templateQuestion(template.module, template.name))
    if existing := classes.get(key) { return existing }
    checkInstanceLimit(key, template.name, span, module)
    // The instance's own declarations are resolved again in every build.
    paused := log.pause()
    bindings := bind(template.declaration.typeParams, args)
    checkConstraints(template.declaration.typeParams, template.declaration.typeParamConstraints, bindings, template.module, span, module)
    class_ := ClassInfo {
      type_: nominal(template.type_.kind, key), module: template.module, declaration: template.declaration, name: template.name, bindings, args, log,
    }
    // Known by name before its fields are, so that it can refer to itself.
    classes.set(key, class_)
    classInstances.push(class_)
    if membersReady && !runaway { declareClass(this, class_) }
    log.resume(paused)
    return class_
  }

  instantiateInterface(template: InterfaceInfo, args: Type[]): InterfaceInfo {
    key := "${template.type_.key}<${keyList(args)}>"
    log.need(instanceNeed("interface", template.module, "", template.declaration.name, args))
    log.ask(template.module.file, templateQuestion(template.module, template.declaration.name))
    if existing := interfaces.get(key) { return existing }
    checkInstanceLimit(key, template.declaration.name, template.declaration.span, template.module)
    paused := log.pause()
    interface_ := InterfaceInfo {
      type_: nominal(.Interface, key), module: template.module, declaration: template.declaration, bindings: bind(template.declaration.typeParams, args), log,
    }
    interfaces.set(key, interface_)
    if !runaway { declareInterface(this, interface_) }
    log.resume(paused)
    return interface_
  }

  instantiateFunction(template: FunctionInfo, args: Type[], span: SourceSpan, module: Module): FunctionInfo {
    key := "${template.key}<${keyList(args)}>"
    log.need(instanceNeed("function", template.module, if class_ := template.owner then class_.type_.key else "", template.name, args))
    // A method was looked up in its class, which asked about it already.
    if template.owner == none { log.ask(template.module.file, templateQuestion(template.module, template.name)) }
    if existing := functions.get(key) { return existing }
    checkInstanceLimit(key, template.name, span, module)
    paused := log.pause()
    bindings: Bindings := {}
    for name, type_ of template.bindings { bindings.set(name, type_) }
    for name, type_ of bind(template.declaration.typeParams, args) { bindings.set(name, type_) }
    checkConstraints(template.declaration.typeParams, template.declaration.typeParamConstraints, bindings, template.module, span, module)
    function_ := FunctionInfo {
      key, name: template.name, module: template.module, params: [], result: simple(.None), static_: template.static_,
      private_: template.private_, owner: template.owner, self: template.self, declaration: template.declaration, bindings,
    }
    resolveSignature(this, function_)
    functionInstances.push(function_)
    log.resume(paused)
    return function_
  }

  // Runs once every declaration is known.
  private checkConstraints(
    names: readonly string[], constraints: TypeParameterConstraint[], bindings: Bindings, owner: Module, span: SourceSpan, module: Module,
  ): none {
    defer((): none => {
      for index of 0..<constraints.length {
        annotation := constraints[index].type_ else { continue }
        if named := annotation as NamedType && named.name == "Reflectable" {
          _ := unsupported(owner, named.span, "Reflectable is")
          continue
        }
        if named := annotation as NamedType && named.name == "Serializable" {
          type_ := bindings.get(names[index]) else { continue }
          object := type_.kind == .Class || type_.kind == .Struct && !isTuple(type_) || type_.kind == .Interface
          problem := if object || type_.isUnknown() then unfit(this, type_, true) else "only classes and interfaces are JSON objects"
          if problem != "" { error(module, span, "${typeName(type_)} cannot be ${names[index]}, which must be Serializable: ${problem}") }
          continue
        }
        given := bindings.get(names[index]) else { continue }
        wanted := resolveType(annotation, owner, bindings)
        if !meets(given, wanted) { error(module, span, "${typeName(given)} cannot be ${names[index]}, which must be ${typeName(wanted)}${undeclared(given, wanted)}") }
      }
    })
  }

  private meets(given: Type, wanted: Type): bool {
    if given.is_(wanted) || given.isUnknown() || wanted.isUnknown() || sameForm(given, wanted) { return true }
    if wanted.kind == .Union { return wanted.arms().some(=> meets(given, it)) }
    return wanted.kind == .Interface && given.kind == .Struct && conforms(given, wanted)
  }

  private checkInstanceLimit(key: string, name: string, span: SourceSpan, module: Module): none {
    // A generic that instantiates itself with a larger type never settles.
    let depth = 0
    for index of 0..<key.length { if key[index] == '<' || key[index] == '[' { depth += 1 } }
    if depth <= 40 || runaway { return }
    runaway = true
    error(module, span, "\"${name}\" is used with type arguments that never stop growing")
  }

  // Tuples are structs with fields _1, _2 and so on, shared by all modules.
  tupleOf(args: Type[], module: Module): Type {
    key := "tuple:Tuple<${keyList(args)}>"
    log.need(instanceNeed("tuple", module, "", "", args))
    if existing := classes.get(key) { return existing.type_ }
    declaration := ClassDeclaration {
      kind: "class-declaration", name: "Tuple", struct_: true, typeParams: [], implements_: [], fields: [], methods: [],
      exported: true, private_: false, span: module.syntax.span,
    }
    class_ := ClassInfo { type_: Type { kind: .Struct, key, args }, module, declaration, name: "Tuple", args, declared: true, log }
    for index of 0..<args.length {
      class_.fields.push(FieldInfo { name: "_${index + 1}", type_: args[index], mutable: true, private_: false, default_: none })
    }
    classes.set(key, class_)
    classInstances.push(class_)
    return class_.type_
  }

  let membersReady: bool = false
  // Whether a generic uses itself with ever larger types. That is reported,
  // and nothing more is made of any generic.
  let runaway: bool = false

  // ---- Type identity at run time ----

  private tags: Map<long, string> = {}

  // A number that stands for a type in every module and every build. It leaves
  // out the few small numbers the runtime library uses itself.
  tag(type_: Type): long {
    let high = 7L
    let low = 11L
    for index of 0..<type_.key.length {
      c := long(int(type_.key[index]))
      high = (high * 131L + c) % 2147483629L
      low = (low * 257L + c) % 2147483587L
    }
    value := (high << 32) | low | (1L << 31)
    if other := tags.get(value) { if other != type_.key { panic("types ${other} and ${type_.key} share a number") } }
    tags.set(value, type_.key)
    return value
  }

  // ---- Interfaces ----

  // Whether values of one type can be used as another through a pointer alone.
  sameForm(from: Type, target: Type): bool {
    if from.is_(target) { return true }
    if from.isIsolated() && from.key == ISOLATED + target.key { return true }
    if target.kind == .Optional && (target.args[0].isObject()) {
      return if from.kind == .Optional then sameForm(from.args[0], target.args[0]) else sameForm(from, target.args[0])
    }
    if !from.isObject() || !target.isObject() { return false }
    if from.kind == .Union { return from.args.every(=> sameForm(it, target)) }
    if target.kind == .Union { return target.args.some(=> sameForm(from, it)) }
    return target.kind == .Interface && conforms(from, target)
  }

  // Whether a class or struct names the interface and has its members. One
  // interface is never another: a class behind the first need not name the
  // second, whose dispatch would then not know it.
  conforms(from: Type, target: Type): bool {
    fact := "${from.key} ${target.key}"
    if unit := log.unit { unit.questions.add("conforms" + SEPARATOR + from.key + SEPARATOR + target.key) }
    if known := conformity.get(fact) { return known }
    paused := log.pause()
    // Members can refer back to the same question; assume yes meanwhile.
    conformity.set(fact, true)
    answer := declares(from, target) && mismatch(from, target) == ""
    conformity.set(fact, answer)
    log.resume(paused)
    return answer
  }

  private declares(from: Type, target: Type): bool {
    class_ := classes.get(from.key) else { return false }
    return class_.interfaces.some((it): bool => it.is_(target))
  }

  // What to add to an error about a class that is not the interface it was
  // used as, if naming the interface is all that it lacks. Otherwise "".
  undeclared(from: Type, target: Type): string {
    if from.kind == .Optional { return undeclared(from.args[0], target) }
    if target.kind == .Optional { return undeclared(from, target.args[0]) }
    if target.kind != .Interface || from.kind != .Class && from.kind != .Struct { return "" }
    if declares(from, target) || mismatch(from, target) != "" { return "" }
    return "; ${typeName(from)} has its members, but does not say \"implements ${typeName(target)}\""
  }

  // The first member that a class lacks, or "".
  mismatch(from: Type, target: Type): string {
    class_ := classes.get(from.key)!
    wanted := interfaces.get(target.key)!
    for field of wanted.fields {
      found := class_.field(field.name) else { return "has no field \"${field.name}\"" }
      same := if field.mutable then found.type_.is_(field.type_) else sameForm(found.type_, field.type_)
      if !same { return "field \"${field.name}\" is ${typeName(found.type_)}, not ${typeName(field.type_)}" }
      if found.private_ { return "field \"${field.name}\" is private" }
      if field.mutable && !found.mutable { return "field \"${field.name}\" must be declared with \"let\"" }
      if field.readonly_ && !found.readonly_ { return "field \"${field.name}\" must be readonly" }
    }
    for method of wanted.methods {
      found := class_.method(method.name) else { return "has no method \"${method.name}\"" }
      let same = found.params.length == method.params.length && !found.static_ && !found.private_ && sameForm(found.result, method.result)
      if same { for index of 0..<method.params.length { if !found.params[index].type_.is_(method.params[index].type_) { same = false } } }
      if !same { return "method \"${method.name}\" has a different signature" }
    }
    return ""
  }

  // Every class that implements the interface, in a stable order.
  implementors(interface_: Type): string[] {
    if unit := log.unit { unit.questions.add("implementors" + SEPARATOR + interface_.key) }
    paused := log.pause()
    let keys: string[] = []
    for key, class_ of classes {
      if class_.type_.kind == .Class && !class_.generic && conforms(class_.type_, interface_) { keys.push(key) }
    }
    keys.sort((a, b) => if a < b then -1 else if a > b then 1 else 0)
    log.resume(paused)
    return keys
  }

  unsupported(module: Module, span: SourceSpan, what: string): Type {
    error(module, span, "${what} not supported yet")
    return simple(.Unknown)
  }
}

// An instance as text, from which a later build can create it again.
function instanceNeed(kind: string, module: Module, owner: string, name: string, args: Type[]): string {
  let text = if kind == "tuple" then kind else kind + SEPARATOR + module.file + SEPARATOR + owner + SEPARATOR + name
  for type_ of args { text += SEPARATOR + describeType(type_) }
  return text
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
    if !program.addFailure(entry) { program.errorAt(entry, zero, "Cannot find \"${entry}\"") }
    return program
  }
  if known := resolver.find(STANDARD + "prelude.inca") { program.prelude = loadModule(program, known) }
  program.entry = loadModule(program, source)
  for module of program.modules { resolveImports(program, module) }
  for module of program.modules { declareMembers(program, module) }
  program.membersReady = true
  let index = 0
  while index < program.classInstances.length && !program.runaway {
    // Bound first: doof passes the element by reference, and this array grows.
    class_ := program.classInstances[index]
    declareClass(program, class_)
    index += 1
  }
  return program
}

function parsePosition(): SourceSpan => Parser { source: "" }.parseWithRecovery().span

function loadModule(program: Program, source: SourceFile): Module | none {
  if module := program.byFile.get(source.path) { return module }
  parser := Parser { source: source.source }
  syntax := parser.parseWithRecovery()
  for issue of parser.issues { program.errorAt(source.path, issue.span, issue.message) }
  module := Module {
    path: moduleKey(source.path), file: source.path, syntax, stub: source.stub,
    declarations: if source.stub then source.source else declarationsOnly(source.source, parser.bodies),
  }
  other := if source.path.endsWith(".inca") then ".do" else ".inca"
  if program.resolver.find("/" + module.path + other) != none {
    program.errorAt(source.path, syntax.span, "This module also exists as \"${module.path}${other}\"")
  }
  if prelude := program.prelude { for name, entity of prelude.exports { module.visible.set(name, entity) } }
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
      if !from.startsWith(".") && !from.startsWith("std/") {
        program.errorAt(source.path, statement.span, "Package import \"${from}\" is not supported yet")
        continue
      }
      target := program.resolver.resolve(source.path, from)
      dependency := program.resolver.find(target) else {
        if program.addFailure(target) { continue }
        program.errorAt(source.path, statement.span, if from.startsWith("std/") then "There is no package \"${from}\" yet" else "Cannot find module \"${from}\"")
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
        info := ClassInfo { type_: nominal(if class_.struct_ then .Struct else .Class, key), module, declaration: class_, name: class_.name, generic: class_.typeParams.length > 0, log: program.log }
        if !info.generic { program.classes.set(key, info) }
        declare(program, module, class_.name, info, class_.exported, class_.span)
        checkTypeParams(program, module, class_.typeParams, class_.span)
        for method of class_.methods { checkTypeParams(program, module, method.typeParams, method.span) }
        if class_.native_ && class_.fields.length > 0 { _ := program.unsupported(module, class_.span, "Fields of imported C++ classes are") }
        if class_.inclusions.length > 0 { _ := program.unsupported(module, class_.span, "Field inclusion is") }
      }
      enum_: EnumDeclaration -> {
        info := EnumInfo { type_: nominal(.Enum, "${module.path}:${enum_.name}"), declaration: enum_, file: module.file, log: program.log }
        program.enums.set(info.type_.key, info)
        declareEnumValues(program, module, info)
        declare(program, module, enum_.name, info, enum_.exported, enum_.span)
      }
      function_: FunctionDeclaration -> {
        info := declareFunction(program, module, function_, none, {})
        checkTypeParams(program, module, function_.typeParams, function_.span)
        declare(program, module, function_.name, info, function_.exported, function_.span)
      }
      alias: TypeAliasDeclaration -> {
        checkTypeParams(program, module, alias.typeParams, alias.span)
        declare(program, module, alias.name, AliasInfo { module, declaration: alias }, alias.exported, alias.span)
      }
      value: ReadonlyDeclaration -> { declareGlobal(program, module, value.name, value.type_, value.value, false, true, value.exported, value.span) }
      value: ConstDeclaration -> { declareGlobal(program, module, value.name, value.type_, value.value, false, false, value.exported, value.span) }
      value: ImmutableBinding -> { declareGlobal(program, module, value.name, value.type_, value.value, false, false, value.exported, value.span) }
      value: LetDeclaration -> { declareGlobal(program, module, value.name, value.type_, value.value, true, false, false, value.span) }
      _: ImportDeclaration | ExportList -> { }
      interface_: InterfaceDeclaration -> {
        key := "${module.path}:${interface_.name}"
        info := InterfaceInfo { type_: nominal(.Interface, key), module, declaration: interface_, generic: interface_.typeParams.length > 0, log: program.log }
        if !info.generic { program.interfaces.set(key, info) }
        checkTypeParams(program, module, interface_.typeParams, interface_.span)
        if interface_.staticFields.length + interface_.staticMethods.length > 0 { _ := program.unsupported(module, interface_.span, "Static interface members are") }
        declare(program, module, interface_.name, info, interface_.exported, interface_.span)
      }
      directive: MockImportDirective -> { program.error(module, directive.span, "\"mock import\" is not supported; give the code under test its dependency as an interface or a function") }
      _ -> { _ := program.unsupported(module, statement.span, "Top-level statements are") }
    }
  }
}

function checkTypeParams(program: Program, module: Module, names: readonly string[], span: SourceSpan): none {
  seen: Set<string> := []
  for name of names {
    if seen.has(name) { program.error(module, span, "Type parameter \"${name}\" is already declared") }
    seen.add(name)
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
  mutable: bool, frozen: bool, exported: bool, span: SourceSpan,
): none {
  global := GlobalInfo { key: "${module.path}:${name}", module, mutable, frozen, annotation, value, span }
  program.globals.set(global.key, global)
  declare(program, module, name, global, exported, span)
}

function declareEnumValues(program: Program, module: Module, info: EnumInfo): none {
  let next = 0
  names: Set<string> := []
  // The variant that has each value.
  owners: Map<string, string> := {}
  // An enum is a value among others in C, so nothing may be there twice.
  distinct := (variant: EnumVariant): none => {
    if names.has(variant.name) { program.error(module, variant.span, "Variant \"${variant.name}\" is already declared"); return }
    names.add(variant.name)
    value := info.values[info.values.length - 1]
    if owner := owners.get(value) { program.error(module, variant.span, "\"${variant.name}\" has the same value as \"${owner}\""); return }
    owners.set(value, variant.name)
  }
  for variant of info.declaration.variants {
    value := variant.value else {
      if info.texts { program.error(module, variant.span, "Every variant of a string enum needs a value") }
      info.values.push("${next}")
      next += 1
      distinct(variant)
      continue
    }
    number := constantInt(value)
    if number != none {
      next = number! + 1
      info.values.push("${number!}")
      distinct(variant)
      continue
    }
    if text := value as StringLiteral {
      if info.values.length > 0 && !info.texts { program.error(module, variant.span, "An enum cannot mix integer and string values") }
      info.texts = true
      info.values.push(text.value)
      distinct(variant)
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
function declareFunction(program: Program, module: Module, declaration: FunctionDeclaration, owner: ClassInfo | none, bindings: Bindings): FunctionInfo {
  key := if class_ := owner then "${class_.type_.key}.${declaration.name}" else "${module.path}:${declaration.name}"
  return FunctionInfo {
    key, name: declaration.name, module, params: [], result: simple(.None),
    static_: declaration.static_, private_: declaration.private_, owner, self: if declaration.static_ then none else owner?.type_, declaration, bindings,
    generic: declaration.typeParams.length > 0,
  }
}

function resolveImports(program: Program, module: Module): none {
  imported: Set<string> := []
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
          else if imported.has(name) { program.error(module, specifier.span, "\"${name}\" is already imported") }
          imported.add(name)
          module.visible.set(name, entity)
        }
      }
      list: ExportList -> {
        for specifier of list.specifiers {
          if source := list.source {
            from := program.byFile.get(program.resolver.resolve(module.file, source)) else { continue }
            if findExport(program, from, specifier.name, []) == none { program.error(module, specifier.span, "\"${source}\" does not export \"${specifier.name}\"") }
          } else if !module.own.has(specifier.name) && !imports(module, specifier.name) {
            program.error(module, specifier.span, "Cannot export \"${specifier.name}\", which is not declared or imported here")
          }
        }
      }
      _ -> { }
    }
  }
}

function imports(module: Module, name: string): bool {
  for statement of module.syntax.statements {
    import_ := statement as ImportDeclaration else { continue }
    if import_.specifiers.some(=> (it.alias ?? it.name) == name) { return true }
  }
  return false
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
      interface_: InterfaceInfo -> { if !interface_.generic { declareInterface(program, interface_) } }
      class_: ClassInfo -> { if !class_.generic { declareClass(program, class_) } }
      function_: FunctionInfo -> { if !function_.generic { resolveSignature(program, function_) } }
      _ -> { }
    }
  }
}

function declareInterface(program: Program, interface_: InterfaceInfo): none {
  module := interface_.module
  for field of interface_.declaration.fields {
    type_ := program.resolveType(field.type_, module, interface_.bindings)
    interface_.fields.push(FieldInfo {
      name: field.name, type_: if field.readonly_ then frozen(type_) else type_, mutable: field.let_, private_: false,
      readonly_: field.readonly_, default_: none,
    })
  }
  for method of interface_.declaration.methods {
    info := FunctionInfo {
      key: "${interface_.type_.key}.${method.name}", name: method.name, module, params: [], result: simple(.None), static_: false, private_: false,
      owner: none, self: interface_.type_, declaration: method, bindings: interface_.bindings,
    }
    resolveSignature(program, info)
    if info.params.some(=> it.default_ != none) { _ := program.unsupported(module, method.span, "Defaults on interface methods are") }
    interface_.methods.push(info)
  }
}

function declareClass(program: Program, class_: ClassInfo): none {
  if class_.declared { return }
  class_.declared = true
  module := class_.module
  for wanted of class_.declaration.implements_ {
    target := program.resolveType(wanted, module, class_.bindings)
    if target.isUnknown() { continue }
    if target.kind != .Interface { program.error(module, wanted.span, "${typeName(target)} is not an interface"); continue }
    class_.interfaces.push(target)
    // Once every declaration is known. Instances can come at any time.
    program.defer((): none => {
      problem := program.mismatch(class_.type_, target)
      if problem != "" { program.error(module, wanted.span, "${typeName(class_.type_)} does not implement ${typeName(target)}: ${problem}") }
    })
  }
  for field of class_.declaration.fields {
    let type_ = simple(.Unknown)
    if annotation := field.type_ { type_ = program.resolveType(annotation, module, class_.bindings) }
    else if value := field.defaultValue && known := valueType(program, module, class_, value) { type_ = known }
    else if !field.static_ { program.error(module, field.span, "Field \"${field.names[0]}\" needs a type"); continue }
    if type_.kind == .None || type_.kind == .Never || type_.kind == .Range { program.error(module, field.span, "A field cannot have this type") }
    if field.readonly_ { type_ = frozen(type_) }
    if field.weak_ && !type_.isUnknown() { type_ = weakOf(type_) }
    for name of field.names {
      if class_.field(name) != none { program.error(module, field.span, "Field \"${name}\" is already declared") }
      if field.static_ {
        value := field.defaultValue else { program.error(module, field.span, "A static field needs a value"); continue }
        if class_.args.length > 0 { _ := program.unsupported(module, field.span, "Static fields of generic classes are"); continue }
        global := GlobalInfo { key: "${class_.type_.key}.${name}", module, mutable: field.let_, frozen: field.readonly_, annotation: field.type_, value, span: field.span }
        class_.statics.push(global)
        program.globals.set(global.key, global)
        continue
      }
      class_.fields.push(FieldInfo {
        name, type_, mutable: field.let_, private_: field.private_, readonly_: field.readonly_, default_: field.defaultValue, fixed: field.const_,
      })
    }
  }
  for method of class_.declaration.methods {
    if class_.method(method.name) != none || class_.field(method.name) != none {
      program.error(module, method.span, "Member \"${method.name}\" is already declared")
    }
    if ["toSerialObject", "fromSerialValue"].contains(method.name) { program.error(module, method.span, "\"${method.name}\" is a name for generated code") }
    info := declareFunction(program, module, method, class_, class_.bindings)
    if !info.generic { resolveSignature(program, info) }
    class_.methods.push(info)
    if method.name == "constructor" {
      made := if info.result.kind == .Result then info.result.args[0] else info.result
      if !info.static_ || info.generic || !made.is_(class_.type_) {
        program.error(module, method.span, "A constructor must be static and return ${typeName(class_.type_)}, or a Result with it")
      }
    }
  }
}

// `@caller` is filled in where the call is written, not by the callee.
export function isCaller(value: Expression | none): bool {
  given := value else { return false }
  return case given { _: CallerExpression -> true, _ -> false }
}

// The type of a field declared by its value alone, such as `let pool = Pool {}`.
// It comes from other declarations, never from checking code.
function valueType(program: Program, module: Module, class_: ClassInfo, value: Expression, depth: int = 0): Type | none {
  if literal := literalType(program, module, value) { return literal }
  if depth > 16 { return none }
  case value {
    made: ConstructExpression -> { return madeType(program, module, class_, made.type_, made.typeArgs, made.span) }
    call: CallExpression -> {
      if made := call.callee as MemberExpression {
        // A static method, such as `Deck.start()`.
        name := made.object as Identifier else { return none }
        entity := module.visible.get(name.name) else { return none }
        owner := entity as ClassInfo else { return none }
        if owner.declaration.typeParams.length > 0 || class_.args.length > 0 { return none }
        method := owner.declaration.methods.find((method): bool => method.static_ && method.name == made.property) else { return none }
        result := method.returnType else { return none }
        return if method.typeParams.length > 0 then none else program.resolveType(result, owner.module, {})
      }
      name := call.callee as Identifier else { return none }
      entity := module.visible.get(name.name) else { return none }
      case entity {
        _: ClassInfo -> { return madeType(program, module, class_, name.name, call.typeArgs, call.span) }
        function_: FunctionInfo -> {
          result := function_.declaration.returnType else { return none }
          return if function_.generic then none else program.resolveType(result, function_.module, {})
        }
        _ -> { return none }
      }
    }
    _ -> { }
  }
  // The facts about a generic class say what it was written with, and these
  // depend on more than that.
  if class_.args.length > 0 { return none }
  case value {
    name: Identifier -> {
      entity := module.visible.get(name.name) else { return none }
      global := entity as GlobalInfo else { return none }
      type_ := if written := global.annotation then program.resolveType(written, global.module, {}) else valueType(program, global.module, class_, global.value, depth + 1)
      known := type_ else { return none }
      return if global.frozen then frozen(known) else known
    }
    member: MemberExpression -> {
      object := valueType(program, module, class_, member.object, depth + 1) else { return none }
      owner := program.classes.get(object.key) else { return none }
      if owner.args.length > 0 { return none }
      field := owner.declaration.fields.find((field): bool => !field.static_ && field.names.contains(member.property)) else { return none }
      if annotation := field.type_ { return program.resolveType(annotation, owner.module, {}) }
      given := field.defaultValue else { return none }
      return valueType(program, owner.module, owner, given, depth + 1)
    }
    _ -> { return none }
  }
}

function madeType(program: Program, module: Module, class_: ClassInfo, name: string, typeArgs: TypeAnnotation[], span: SourceSpan): Type =>
  program.resolveType(NamedType { kind: "named-type", name, typeArgs, span }, module, class_.bindings)

function literalType(program: Program, module: Module, value: Expression): Type | none {
  case value {
    _: StringLiteral -> { return simple(.String) }
    _: IntLiteral -> { return simple(.Int) }
    _: LongLiteral -> { return simple(.Long) }
    _: DoubleLiteral -> { return simple(.Double) }
    _: FloatLiteral -> { return simple(.Float) }
    _: BoolLiteral -> { return simple(.Bool) }
    _: CharLiteral -> { return simple(.Char) }
    unary: UnaryExpression -> { return literalType(program, module, unary.operand) }
    member: MemberExpression -> {
      name := member.object as Identifier else { return none }
      entity := module.visible.get(name.name) else { return none }
      enum_ := entity as EnumInfo else { return none }
      return enum_.type_
    }
    _ -> { return none }
  }
}

// What C code can be given and can return.
function crosses(type_: Type): bool => case type_.kind {
  .Unknown | .Bool | .Byte | .Int | .Long | .Float | .Double | .Char | .String | .Array | .Map | .Set | .Function | .Enum -> true
  .Optional -> isSerial(type_) || case type_.args[0].kind { .String | .Array | .Map | .Set -> true, _ -> false }
  _ -> false
}

// Whether an imported function is C++, which has namespaces and classes.
export function isCxx(info: FunctionInfo): bool {
  declaration := info.declaration
  return info.owner != none || declaration.nativeCppName.contains("::") || declaration.nativeHeader.endsWith(".hpp") || declaration.nativeHeader.endsWith(".hh")
}

// What a bridge can convert to and from a C++ value.
function crossesToCxx(program: Program, type_: Type): bool => case type_.kind {
  .Unknown | .Bool | .Byte | .Int | .Long | .Float | .Double | .Char | .String -> true
  .Class -> program.classes.get(type_.key)!.declaration.native_
  .Array -> type_.args[0].kind != .Optional && type_.args[0].kind != .Array && type_.args[0].kind != .Function && crossesToCxx(program, type_.args[0])
  .Optional -> case type_.args[0].kind { .String | .Class | .Array -> crossesToCxx(program, type_.args[0]), _ -> false }
  _ -> false
}

function checkCxx(program: Program, info: FunctionInfo): none {
  declaration := info.declaration
  report := (what: string): none => program.error(info.module, declaration.span, what)
  if info.generic || declaration.typeParams.length > 0 { report("An imported C++ function cannot be generic") }
  result := info.result
  let returned = if result.kind == .Result then result.args else [result]
  for type_ of returned { if type_.kind != .None && !crossesToCxx(program, type_) { report("C++ cannot return a ${typeName(result)}") } }
  for param of info.params {
    type_ := param.type_
    let fits = crossesToCxx(program, type_)
    if type_.kind == .Function {
      answer := type_.result()
      fits = answer.kind == .None || crossesToCxx(program, answer)
      for index of 0..<type_.args.length - 1 { if !crossesToCxx(program, type_.args[index]) { fits = false } }
    }
    if !fits { report("\"${param.name}\" cannot be passed to C++ as a ${typeName(type_)}") }
    if param.default_ != none { _ := program.unsupported(info.module, declaration.span, "Defaults on imported functions are") }
  }
}

function checkNative(program: Program, info: FunctionInfo): none {
  if isCxx(info) { checkCxx(program, info); return }
  declaration := info.declaration
  if info.result.kind != .None && !crosses(info.result) { program.error(info.module, declaration.span, "C cannot return a ${typeName(info.result)}") }
  for param of info.params {
    // C can hold an object behind an interface, but not look inside.
    if param.type_.kind != .Interface && !crosses(param.type_) { program.error(info.module, declaration.span, "\"${param.name}\" cannot be passed to C as a ${typeName(param.type_)}") }
    if param.default_ != none { _ := program.unsupported(info.module, declaration.span, "Defaults on imported functions are") }
  }
}

function resolveSignature(program: Program, info: FunctionInfo): none {
  for param of info.declaration.params {
    annotation := param.type_ else {
      program.error(info.module, param.span, "Parameter \"${param.name}\" needs a type")
      continue
    }
    info.params.push(ParamInfo { name: param.name, type_: program.resolveType(annotation, info.module, info.bindings), default_: param.defaultValue })
  }
  if annotation := info.declaration.returnType { info.result = program.resolveType(annotation, info.module, info.bindings) }
  program.functions.set(info.key, info)
  if info.declaration.native_ { checkNative(program, info) }
}

// Structs may not contain themselves, even through `| none` or a Result.
export function checkStructContainment(program: Program): none {
  for _, class_ of program.classes {
    if class_.type_.kind == .Struct && contains(program, class_, class_.type_, []) {
      program.error(class_.module, class_.declaration.span, "Struct \"${class_.name}\" contains itself; use a class or an array")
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
  if type_.kind == .Optional || type_.kind == .Result || type_.kind == .Union { return type_.args.some(=> embeds(program, it, target, path)) }
  if type_.kind != .Struct { return false }
  if type_.is_(target) { return true }
  if inner := program.classes.get(type_.key) { return contains(program, inner, target, path) }
  return false
}
