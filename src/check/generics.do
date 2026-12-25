// Type arguments: inferring them from call arguments and field values.

import {
  ArrayLiteral, ArrayType, AstFunctionType, CallArgument, CallExpression, FunctionDeclaration, Identifier, DotShorthand, Expression, LambdaExpression, NamedType, NoneLiteral,
  ObjectLiteral, SourceSpan, TupleLiteral, TypeAnnotation, UnionType, WeakType,
} from "../syntax/ast"
import { assignable, check, checkAs, convert, matchArguments, memberOf, programCall, sameConstant } from "./expressions"
import { AliasInfo, Bindings, ClassInfo, FunctionInfo, InterfaceInfo, Module, callerFields, isCaller } from "./program"
import { Body } from "./scope"
import { BlockValue, Construct, Declare, LocalValue, Node, ProgramCall, ScalarLiteral, SetField, Step, TextLiteral } from "./tree"
import { counted, Type, hasUnknown, isTuple, presentType, simple, typeName, unionOf } from "./types"

export class Inference {
  body: Body
  // Where the declaration, and so its annotations, are written.
  module: Module
  names: readonly string[]
  found: Bindings

  // An annotation's type, with Unknown for parameters not inferred yet.
  known(annotation: TypeAnnotation): Type {
    bindings: Bindings := {}
    for name, type_ of found { bindings.set(name, type_) }
    for name of names { if !bindings.has(name) { bindings.set(name, simple(.Unknown)) } }
    return body.program.resolveType(annotation, module, bindings)
  }

  arguments(): Type[] | none {
    let result: Type[] = []
    for name of names {
      type_ := found.get(name) else { return none }
      result.push(type_)
    }
    return result
  }

  match(annotation: TypeAnnotation, actual: Type): none {
    if actual.isUnknown() || actual.kind == .Never { return }
    case annotation {
      array: ArrayType -> { if actual.kind == .Array { match(array.elementType, actual.args[0]) } }
      held: WeakType -> { match(held.type_, if actual.kind == .Weak then actual.args[0] else actual) }
      function_: AstFunctionType -> {
        if actual.kind != .Function { return }
        for index of 0..<function_.params.length { if index < actual.args.length - 1 { match(function_.params[index].type_, actual.args[index]) } }
        match(function_.returnType, actual.result())
      }
      union: UnionType -> { matchUnion(union, actual) }
      named: NamedType -> { matchNamed(named, actual) }
    }
  }

  private matchUnion(union: UnionType, actual: Type): none {
    // The arms no concrete member accounts for belong to the open one.
    let open: TypeAnnotation[] = []
    let closed: Type[] = []
    for member of union.types {
      type_ := known(member)
      if hasUnknown(type_) { open.push(member) } else { closed.push(type_) }
    }
    present := if actual.kind == .Optional then actual.args[0] else actual
    arms := if present.kind == .Union then present.arms() else [present]
    rest := arms.filter((arm): bool => arm.kind != .None && !closed.some(=> it.is_(arm)))
    if rest.length == 0 { return }
    if open.length == 1 { match(open[0], unionOf(rest)); return }
    // `A<T> | B<T>`: each arm can only match an instance of its own class.
    for member of open {
      named := member as NamedType else { continue }
      if named.typeArgs.length > 0 { for arm of rest { match(member, arm) } }
    }
  }

  private matchNamed(named: NamedType, actual: Type): none {
    if named.typeArgs.length == 0 {
      if !names.contains(named.name) || actual.kind == .None { return }
      earlier := found.get(named.name) else { found.set(named.name, actual); return }
      if !assignable(body.program, actual, earlier) && assignable(body.program, earlier, actual) { found.set(named.name, actual) }
      return
    }
    let args: Type[] = []
    if actual.kind == .Map || actual.kind == .Set || actual.kind == .Result || isTuple(actual) { args = actual.args }
    else {
      entity := module.visible.get(named.name) else { return }
      case entity {
        template: ClassInfo -> {
          instance := instanceOf(body, actual, template) else { return }
          args = instance.args
        }
        template: InterfaceInfo -> {
          // Not what a class implements: that would need to be a question too.
          instance := body.program.interfaces.get(presentType(actual).key) else { return }
          if instance.declaration != template.declaration { return }
          for name of template.declaration.typeParams {
            bound := instance.bindings.get(name) else { return }
            args.push(bound)
          }
        }
        alias: AliasInfo -> {
          inner := Inference { body, module: alias.module, names: alias.declaration.typeParams, found: {} }
          inner.match(alias.declaration.type_, actual)
          given := inner.arguments() else { return }
          args = given
        }
        _ -> { return }
      }
    }
    if args.length != named.typeArgs.length { return }
    for index of 0..<args.length {
      bare := named.typeArgs[index] as NamedType else { match(named.typeArgs[index], args[index]); continue }
      // The payload of a Result<none, E> is what its T stands for.
      if args[index].kind == .None && names.contains(bare.name) && !found.has(bare.name) { found.set(bare.name, args[index]) }
      match(bare, args[index])
    }
  }
}

// The instance of a generic class that a type is, looking into unions.
function instanceOf(body: Body, type_: Type, template: ClassInfo): ClassInfo | none {
  present := presentType(type_)
  if present.kind == .Union {
    for arm of present.args { if found := instanceOf(body, arm, template) { return found } }
    return none
  }
  class_ := body.program.classes.get(present.key) else { return none }
  return if class_.declaration == template.declaration then class_ else none
}

// Values that need to know what is expected of them.
function isLate(value: Expression): bool => case value {
  _: LambdaExpression | DotShorthand | NoneLiteral | ObjectLiteral -> true
  array: ArrayLiteral -> array.elements.length == 0
  _ -> false
}

// Checks values against annotations that mention type parameters. Values that
// say what those are go first, and the rest use the answer.
function inferValues(inference: Inference, annotations: (TypeAnnotation | none)[], values: (Expression | none)[]): (Node | none)[] {
  let nodes: (Node | none)[] = []
  for _ of values { nodes.push(none) }
  for last of [false, true] {
    for index of 0..<values.length {
      value := values[index] else { continue }
      annotation := annotations[index] else { continue }
      if nodes[index] != none { continue }
      hint := inference.known(annotation)
      if !last && isLate(value) && hasUnknown(hint) { continue }
      node := check(inference.body, value, if hint.isUnknown() then none else hint)
      nodes[index] = node
      inference.match(annotation, node.type_)
    }
  }
  return nodes
}

function explicitArguments(body: Body, name: string, wanted: int, given: TypeAnnotation[], span: SourceSpan): Type[] | none {
  if given.length != wanted { body.error(span, "\"${name}\" takes ${counted(wanted, "type argument")}, got ${given.length}"); return none }
  args := given.map<Type>((argument): Type => body.resolve(argument))
  return if args.some(=> it.isUnknown()) then none else args
}

export function genericCall(body: Body, template: FunctionInfo, receiver: Node | none, call: CallExpression): Node {
  declaration := template.declaration
  names := declaration.typeParams
  found: Bindings := {}
  for name, type_ of template.bindings { found.set(name, type_) }
  if call.typeArgs.length > 0 {
    args := explicitArguments(body, template.name, names.length, call.typeArgs, call.span) else { return body.unknown() }
    for index of 0..<names.length { found.set(names[index], args[index]) }
  }
  inference := Inference { body, module: template.module, names, found }
  values := matchArguments(body, declaration.params.map<string>((param): string => param.name).cloneReadonly(), call.args, call.span, template.name)
  nodes := inferValues(inference, declaration.params.map<TypeAnnotation | none>((param): TypeAnnotation | none => param.type_), values)
  if nodes.some((node): bool => if checked := node then checked.type_.isUnknown() else false) { return body.unknown() }
  args := inference.arguments() else {
    return body.bad(call.span, "Cannot tell the type arguments of \"${template.name}\"; write them as ${template.name}<...>(...)")
  }
  function_ := body.program.instantiateFunction(template, args, call.span, body.module)
  let given: (Node | none)[] = []
  for index of 0..<function_.params.length {
    if node := nodes[index] { given.push(convert(body, node, function_.params[index].type_, values[index]!.span)) }
    else if isCaller(function_.params[index].default_) { given.push(sourceLocation(body, call.span)) }
    else {
      given.push(none)
      if function_.params[index].default_ == none { body.error(call.span, "\"${template.name}\" needs an argument for \"${function_.params[index].name}\"") }
    }
  }
  return ProgramCall { type_: function_.result, key: function_.key, receiver, args: given, line: call.span.start.line }
}

// Instantiates a generic function used as a value of a known function type.
export function genericReference(body: Body, template: FunctionInfo, expected: Type, span: SourceSpan): FunctionInfo | none {
  found: Bindings := {}
  for name, type_ of template.bindings { found.set(name, type_) }
  inference := Inference { body, module: template.module, names: template.declaration.typeParams, found }
  for index of 0..<template.declaration.params.length {
    if annotation := template.declaration.params[index].type_ && index < expected.args.length - 1 { inference.match(annotation, expected.args[index]) }
  }
  if annotation := template.declaration.returnType { inference.match(annotation, expected.result()) }
  args := inference.arguments() else { return none }
  return body.program.instantiateFunction(template, args, span, body.module)
}

// `names` and `values` are the fields given, in source order.
export function construct(
  body: Body, template: ClassInfo, typeArgs: TypeAnnotation[], names: string[], values: Expression[], expected: Type | none, span: SourceSpan,
  spread: Expression | none = none,
): Node {
  // `...source` is read before the other values, and gives every field that it
  // has and they do not.
  let source: Node | none = none
  if syntax := spread {
    given := check(body, syntax)
    if given.type_.isUnknown() { return given }
    if given.type_.kind != .Class && given.type_.kind != .Struct && given.type_.kind != .Interface {
      return body.bad(syntax.span, "Only the fields of a class, struct or interface can be spread, got ${typeName(given.type_)}")
    }
    source = given
  }
  if hasFactory(body, template) {
    if source != none { return body.unsupported(span, "Spread into a class with its own constructor is") }
    let args: CallArgument[] = []
    for index of 0..<names.length { args.push(CallArgument { name: names[index], value: values[index], span: values[index].span }) }
    return callFactory(body, template, typeArgs, args, expected, span)
  }
  let class_ = template
  let nodes: (Node | none)[] = []
  for _ of values { nodes.push(none) }
  if !template.generic {
    if typeArgs.length > 0 { return body.bad(span, "\"${template.name}\" takes no type arguments") }
  } else if typeArgs.length > 0 {
    args := explicitArguments(body, template.name, template.declaration.typeParams.length, typeArgs, span) else { return body.unknown() }
    class_ = body.program.instantiateClass(template, args, span, body.module)
  } else if type_ := expected && known := instanceOf(body, type_, template) { class_ = known }
  else if given := source && known := instanceOf(body, given.type_, template) { class_ = known }
  else {
    inference := Inference { body, module: template.module, names: template.declaration.typeParams, found: {} }
    annotations := names.map<TypeAnnotation | none>((name): TypeAnnotation | none =>
      template.declaration.fields.find((field): bool => !field.static_ && field.names.contains(name))?.type_)
    given := values.map<Expression | none>((value): Expression | none => value)
    nodes = inferValues(inference, annotations, given)
    args := inference.arguments() else {
      return body.bad(span, "Cannot tell the type arguments of \"${template.name}\"; write them as ${template.name}<...>")
    }
    class_ = body.program.instantiateClass(template, args, span, body.module)
  }

  let fields: SetField[] = []
  let steps: Step[] = []
  if given := source {
    held := body.hidden(given.type_)
    steps.push(Declare { local: held, value: given })
    for field of class_.shape() {
      if field.fixed || names.contains(field.name) || !hasField(body, given.type_, field.name) { continue }
      value := memberOf(body, LocalValue { type_: given.type_, local: held }, field.name, none, spread!.span)
      fields.push(SetField { name: field.name, value: convert(body, value, field.type_, spread!.span) })
    }
  }
  for index of 0..<names.length {
    name := names[index]
    value := values[index]
    field := class_.field(name) else { body.error(value.span, "${class_.name} has no field \"${name}\""); continue }
    if fields.some(=> it.name == name) { body.error(value.span, "\"${name}\" is given twice") }
    if field.private_ && class_.module.file != body.module.file { body.error(span, "\"${name}\" is private") }
    node := if checked := nodes[index] then convert(body, checked, field.type_, value.span) else checkAs(body, value, field.type_)
    if field.fixed && !sameConstant(node, check(body, field.default_!)) { body.error(value.span, "\"${name}\" always has its declared value") }
    fields.push(SetField { name, value: node })
  }
  for name of class_.required() { if !names.contains(name) && !fields.some(=> it.name == name) { body.error(span, "${class_.name} needs a value for \"${name}\"") } }
  for name of callerFields(class_) { if !fields.some(=> it.name == name) { fields.push(SetField { name, value: sourceLocation(body, span) }) } }
  made := Construct { type_: class_.type_, fields, line: span.start.line }
  if steps.length == 0 { return made }
  return BlockValue { type_: made.type_, steps, value: made }
}

function hasField(body: Body, type_: Type, name: string): bool {
  if type_.kind == .Interface { return body.program.interfaces.get(type_.key)!.field(name) != none }
  return body.program.classes.get(type_.key)!.field(name) != none
}

// ---- Constructors ----------------------------------------------------------

// Whether constructing the class calls its static `constructor`. Inside that,
// it means setting fields.
export function hasFactory(body: Body, class_: ClassInfo): bool {
  if class_.type_.key.startsWith("tuple:") { return false }
  if own := body.class_ && own.declaration == class_.declaration && body.functionName() == "${class_.name}.constructor" { return false }
  // An instance's declaration is that of its template.
  if !class_.generic { return class_.method("constructor") != none }
  return factoryIn(class_) != none
}

function factoryIn(class_: ClassInfo): FunctionDeclaration | none => class_.declaration.methods.find((method): bool => method.name == "constructor")

export function callFactory(
  body: Body, template: ClassInfo, typeArgs: TypeAnnotation[], args: CallArgument[], expected: Type | none, span: SourceSpan,
): Node {
  let class_ = template
  if !template.generic {
    if typeArgs.length > 0 { return body.bad(span, "\"${template.name}\" takes no type arguments") }
  } else if typeArgs.length > 0 {
    given := explicitArguments(body, template.name, template.declaration.typeParams.length, typeArgs, span) else { return body.unknown() }
    class_ = body.program.instantiateClass(template, given, span, body.module)
  } else if type_ := expected && known := instanceOf(body, if type_.kind == .Result then type_.args[0] else type_, template) { class_ = known }
  else {
    declaration := factoryIn(template)!
    inference := Inference { body, module: template.module, names: template.declaration.typeParams, found: {} }
    values := matchArguments(body, declaration.params.map<string>((param): string => param.name).cloneReadonly(), args, span, template.name)
    _ := inferValues(inference, declaration.params.map<TypeAnnotation | none>((param): TypeAnnotation | none => param.type_), values)
    found := inference.arguments() else {
      return body.bad(span, "Cannot tell the type arguments of \"${template.name}\"; write them as ${template.name}<...>")
    }
    class_ = body.program.instantiateClass(template, found, span, body.module)
  }
  method := class_.method("constructor") else { return body.unknown() }
  if method.private_ && class_.module.file != body.module.file { return body.bad(span, "The constructor of \"${class_.name}\" is private") }
  callee := Identifier { kind: "identifier", name: class_.name, span }
  return programCall(body, method, none, CallExpression { kind: "call-expression", callee, args, span })
}

// What `@caller` stands for in a call written at `span`.
export function sourceLocation(body: Body, span: SourceSpan): Node {
  prelude := body.program.prelude else { return body.bad(span, "SourceLocation is not available") }
  type_ := (prelude.own.get("SourceLocation")! as ClassInfo)!.type_
  let file = body.module.path
  if file.startsWith("@") { file = file.substring(1) }
  if file.endsWith("/index") { file = file.substring(0, file.length - 6) }
  text := simple(.String)
  return Construct { type_, fields: [
    SetField { name: "fileName", value: TextLiteral { type_: text, value: file } },
    SetField { name: "line", value: ScalarLiteral { type_: simple(.Int), text: "${span.start.line}" } },
    SetField { name: "functionName", value: TextLiteral { type_: text, value: body.functionName() } },
  ] }
}

// `(a, b)`: a construction when a class or struct is expected, else a tuple.
export function checkTuple(body: Body, literal: TupleLiteral, expected: Type | none): Node {
  let elements: Type[] = []
  if type_ := expected && (type_.kind == .Class || type_.kind == .Struct) {
    class_ := body.program.classes.get(type_.key)!
    fields_ := class_.shape()
    if literal.elements.length > fields_.length { return body.bad(literal.span, "${typeName(type_)} has only ${fields_.length} fields") }
    names := fields_.slice(0, literal.elements.length).map((field): string => field.name)
    if isTuple(type_) {
      let fields: SetField[] = []
      if names.length != fields_.length { return body.bad(literal.span, "Expected ${fields_.length} values, got ${names.length}") }
      for index of 0..<names.length { fields.push(SetField { name: names[index], value: checkAs(body, literal.elements[index], fields_[index].type_) }) }
      return Construct { type_, fields }
    }
    return construct(body, class_, [], names, literal.elements, none, literal.span)
  }
  let fields: SetField[] = []
  for index of 0..<literal.elements.length {
    value := check(body, literal.elements[index])
    if value.type_.isUnknown() { return value }
    if value.type_.kind == .None || value.type_.kind == .Never { return body.bad(literal.elements[index].span, "Cannot tell the type of this element; add a type annotation") }
    elements.push(value.type_)
    fields.push(SetField { name: "_${index + 1}", value })
  }
  return Construct { type_: body.program.tupleOf(elements, body.module), fields }
}
