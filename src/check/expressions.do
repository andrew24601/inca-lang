// Expression checking: turns syntax into typed tree nodes.
//
// `expected` is a hint that gives literals, `none`, enum shorthand and results
// their type. It is not a promise; use `checkAs` when the type must match.

import {
  ArrayLiteral, AsExpression, AssignmentExpression, BinaryExpression, BindingCondition, BoolLiteral, CallArgument,
  CallExpression, CaseExpression, CharLiteral, ConstructExpression, DotShorthand, DoubleLiteral, Expression, FloatLiteral,
  Block, Identifier, IfExpression, IndexExpression, IntLiteral, LongLiteral, MemberExpression, NoneLiteral, ObjectLiteral,
  ObjectProperty, SourceSpan, StringLiteral, ThisExpression, UnaryExpression, CasePattern, TypePattern, WildcardPattern,
  ValuePattern, RangePattern, NamedType,
} from "../syntax/ast"
import { conditionClauses } from "../syntax/ast-walk"
import { ClassInfo, EnumInfo, FunctionInfo, GlobalInfo } from "./program"
import { Body } from "./scope"
import {
  ArrayFind, ArrayPop, ArrayPush, ArrayValue, AsOptional, BinaryNode, CaseValue, CaseValueArm, Chain, Choice, Clause,
  Coalesce, Construct, Convert, EnumValue, Equality, FieldValue, GlobalValue, IndexValue, IsAbsent, JoinText, Local,
  LocalValue, MakeResult, Node, NoneValue, PanicCall, PatternTest, PayloadValue, ProgramCall, RangeBound, RangeValue,
  RuntimeCall, ScalarLiteral, SetField, ShortCircuit, TextLiteral, ThisValue, ToText, UnaryNode, Unwrap,
} from "./tree"
import { Kind, Type, armOf, arrayOf, optional, presentType, primitive, resultOf, simple, typeName } from "./types"

export function checkAs(body: Body, syntax: Expression, type_: Type): Node =>
  convert(body, check(body, syntax, type_), type_, syntax.span)

// Applies the implicit conversions, or reports that there is none.
export function convert(body: Body, node: Node, target: Type, span: SourceSpan): Node {
  from := node.type_
  if from.is_(target) || from.isUnknown() || target.isUnknown() || from.kind == .Never { return node }
  if widens(from, target) { return Convert { type_: target, value: node } }
  if target.kind == .Optional {
    if from.kind == .None { return NoneValue { type_: target } }
    if from.kind != .Optional && assignable(from, target.args[0]) {
      return AsOptional { type_: target, value: convert(body, node, target.args[0], span) }
    }
  }
  return body.mismatch(span, from, target)
}

export function assignable(from: Type, target: Type): bool =>
  from.is_(target) || from.isUnknown() || target.isUnknown() || from.kind == .Never || widens(from, target) ||
  (target.kind == .Optional && from.kind != .Optional && (from.kind == .None || assignable(from, target.args[0])))

function widens(from: Type, target: Type): bool => case from.kind {
  .Byte -> target.kind == .Int || target.kind == .Long || target.isFloating()
  .Int -> target.kind == .Long || target.kind == .Double
  .Float -> target.kind == .Double
  _ -> false
}

// The type both branches of a conditional can take, without inventing unions
// other than "T | none".
function joined(body: Body, a: Type, b: Type, span: SourceSpan): Type {
  if a.isUnknown() || b.kind == .Never { return a }
  if b.isUnknown() || a.kind == .Never { return b }
  if assignable(b, a) { return a }
  if assignable(a, b) { return b }
  if a.kind == .None { return optional(b) }
  if b.kind == .None { return optional(a) }
  if a.kind == .Optional && assignable(b, a.args[0]) { return a }
  if b.kind == .Optional && assignable(a, b.args[0]) { return b }
  _ := body.bad(span, "No common type for ${typeName(a)} and ${typeName(b)}; add a type annotation")
  return simple(.Unknown)
}

export function check(body: Body, syntax: Expression, expected: Type | none = none): Node {
  // Hints look through absence: `x: int | none := 1` checks 1 against int.
  hint: Type | none := if type_ := expected then presentHint(type_) else none
  case syntax {
    literal: IntLiteral -> { return checkInt(body, "${literal.value}", hint, literal.span) }
    literal: LongLiteral -> { return ScalarLiteral { type_: simple(.Long), text: "INT64_C(${literal.value})" } }
    literal: FloatLiteral -> { return ScalarLiteral { type_: simple(.Float), text: floatText(literal.raw, "${literal.value}") + "f" } }
    literal: DoubleLiteral -> {
      text := floatText(literal.raw, "${literal.value}")
      return if hint != none && hint!.kind == .Float then ScalarLiteral { type_: simple(.Float), text: text + "f" } else ScalarLiteral { type_: simple(.Double), text }
    }
    literal: BoolLiteral -> { return ScalarLiteral { type_: simple(.Bool), text: if literal.value then "true" else "false" } }
    literal: CharLiteral -> { return ScalarLiteral { type_: simple(.Char), text: "${int(literal.value)}u" } }
    literal: StringLiteral -> { return checkString(body, literal) }
    literal: NoneLiteral -> { return NoneValue { type_: simple(.None) } }
    name: Identifier -> { return checkName(body, name) }
    this_: ThisExpression -> {
      if !body.hasThis { return body.bad(this_.span, "\"this\" is only available in methods") }
      return ThisValue { type_: body.class_!.type_ }
    }
    shorthand: DotShorthand -> {
      if type_ := hint && type_.kind == .Enum { return enumValue(body, type_, shorthand.name, shorthand.span) }
      return body.bad(shorthand.span, "Cannot tell which enum \".${shorthand.name}\" belongs to")
    }
    binary: BinaryExpression -> { return checkBinary(body, binary, expected) }
    unary: UnaryExpression -> { return checkUnary(body, unary, expected) }
    member: MemberExpression -> { return checkMember(body, member) }
    index: IndexExpression -> { return checkIndex(body, index) }
    call: CallExpression -> { return checkCall(body, call, expected) }
    construct: ConstructExpression -> { return checkConstruct(body, construct, expected) }
    array: ArrayLiteral -> { return checkArray(body, array, hint) }
    object: ObjectLiteral -> {
      if type_ := hint && (type_.kind == .Class || type_.kind == .Struct) {
        if object.spread != none { return body.unsupported(object.span, "Spread is") }
        return construct_(body, body.program.classes.get(type_.key)!, object.properties, object.span)
      }
      return body.unsupported(object.span, "Map literals are")
    }
    if_: IfExpression -> { return checkChoice(body, if_, expected) }
    case_: CaseExpression -> { return checkCaseValue(body, case_, expected) }
    as_: AsExpression -> { return body.unsupported(as_.span, "\"as\" is") }
    binding: BindingCondition -> { return body.bad(binding.span, "A binding must be a top-level \"&&\" operand of a condition") }
    assignment: AssignmentExpression -> { return body.bad(assignment.span, "An assignment cannot be used as a value") }
    _ -> { return body.unsupported(syntax.span, "This expression (${syntax.kind}) is") }
  }
}

function presentHint(type_: Type): Type => if type_.kind == .Optional then type_.args[0] else type_

function floatText(raw: string, fallback: string): string {
  let text = (if raw == "" then fallback else raw).replaceAll("_", "")
  while text.endsWith("f") || text.endsWith("F") { text = text.substring(0, text.length - 1) }
  return if text.contains(".") || text.contains("e") || text.contains("E") then text else text + ".0"
}

function checkInt(body: Body, digits: string, hint: Type | none, span: SourceSpan): Node {
  // INT32_MIN has no literal spelling in C.
  text := if digits == "-2147483648" then "INT32_MIN" else digits
  if type_ := hint {
    case type_.kind {
      .Long -> { return ScalarLiteral { type_, text: "INT64_C(${digits})" } }
      .Double -> { return ScalarLiteral { type_, text: digits + ".0" } }
      .Float -> { return ScalarLiteral { type_, text: digits + ".0f" } }
      .Byte -> {
        if digits.startsWith("-") || digits.length > 3 || (digits.length == 3 && digits > "255") { return body.bad(span, "${digits} does not fit in a byte") }
        return ScalarLiteral { type_, text }
      }
      _ -> { }
    }
  }
  return ScalarLiteral { type_: simple(.Int), text }
}

function checkString(body: Body, literal: StringLiteral): Node {
  text := simple(.String)
  if literal.interpolations.length == 0 { return TextLiteral { type_: text, value: literal.value } }
  let parts: Node[] = []
  // `parts` alternates text and a marker for each interpolation.
  for index of 0..<literal.parts.length {
    if index % 2 == 1 {
      value := literal.interpolations[index \ 2]
      parts.push(asText(body, check(body, value), value.span))
    } else if literal.parts[index] != "" { parts.push(TextLiteral { type_: text, value: literal.parts[index] }) }
  }
  return JoinText { type_: text, parts }
}

export function asText(body: Body, node: Node, span: SourceSpan): Node {
  if node.type_.kind == .String || node.type_.isUnknown() { return node }
  if !hasText(node.type_) { return body.bad(span, "${typeName(node.type_)} has no text form") }
  return ToText { type_: simple(.String), value: node }
}

function hasText(type_: Type): bool => case type_.kind {
  .Class | .Struct | .Range | .Success | .Failure | .Never -> false
  .Array | .Optional | .Result -> type_.args.every(=> hasText(it))
  _ -> true
}

function enumValue(body: Body, type_: Type, name: string, span: SourceSpan): Node {
  info := body.program.enums.get(type_.key)!
  if !info.declaration.variants.some(=> it.name == name) { return body.bad(span, "${typeName(type_)} has no variant \"${name}\"") }
  return EnumValue { type_, name }
}

// ---- Names and members -----------------------------------------------------

function thisField(body: Body, name: string): Node | none {
  if !body.hasThis { return none }
  field := body.class_!.field(name) else { return none }
  owner := body.class_!.type_
  return FieldValue { type_: field.type_, object: ThisValue { type_: owner }, owner, name }
}

function checkName(body: Body, name: Identifier): Node {
  if local := body.find(name.name) { return LocalValue { type_: local.type_, local } }
  if field := thisField(body, name.name) { return field }
  if entity := body.module.visible.get(name.name) {
    if global := entity as GlobalInfo { return GlobalValue { type_: globalType(body, global), key: global.key } }
    return body.unsupported(name.span, "Using \"${name.name}\" as a value is")
  }
  return body.bad(name.span, "Unknown name \"${name.name}\"")
}

export function globalType(body: Body, global: GlobalInfo): Type {
  if type_ := global.type_ { return type_ }
  if annotation := global.annotation {
    type_ := body.program.resolveType(annotation, global.module)
    global.type_ = type_
    return type_
  }
  if global.resolving {
    body.program.error(global.module, global.span, "This initializer depends on itself")
    return simple(.Unknown)
  }
  global.resolving = true
  type_ := check(Body { program: body.program, module: global.module, result: simple(.None), scopes: [{}] }, global.value).type_
  global.resolving = false
  global.type_ = type_
  return type_
}

function checkMember(body: Body, member: MemberExpression): Node {
  // `Enum.Variant`
  if name := member.object as Identifier && body.find(name.name) == none && thisField(body, name.name) == none {
    if entity := body.module.visible.get(name.name) {
      if enum_ := entity as EnumInfo { return enumValue(body, enum_.type_, member.property, member.span) }
    }
  }
  object := check(body, member.object)
  return throughChain(body, object, member.optional, member.force, member.shortCircuit, member.span, (present) => memberOf(body, present, member.property, member.span))
}

// Applies one postfix step, honouring `?.`, `!.` and short-circuiting chains.
function throughChain(
  body: Body, object: Node, optional_: bool, force: bool, shortCircuit: bool, span: SourceSpan, step: (present: Node): Node,
): Node {
  if object.type_.isUnknown() { return object }
  if force { return step(unwrap(body, object, span)) }
  if optional_ {
    if !object.type_.canBeAbsent() { return body.bad(span, "\"?\" needs a value that can be absent, got ${typeName(object.type_)}") }
    present := body.hidden(presentType(object.type_))
    return chain(object, present, step(LocalValue { type_: present.type_, local: present }))
  }
  if shortCircuit {
    if earlier := object as Chain && !earlier.body.type_.canBeAbsent() { return chain(earlier.receiver, earlier.present, step(earlier.body)) }
  }
  return step(object)
}

function chain(receiver: Node, present: Local, inner: Node): Node => Chain { type_: optional(inner.type_), receiver, present, body: inner }

function memberOf(body: Body, object: Node, name: string, span: SourceSpan): Node {
  type_ := object.type_
  int_ := simple(.Int)
  case type_.kind {
    .Unknown -> { return object }
    .Class | .Struct -> {
      info := body.program.classes.get(type_.key)!
      if field := info.field(name) {
        if field.private_ && info.module.file != body.module.file { return body.bad(span, "\"${name}\" is private") }
        return FieldValue { type_: field.type_, object, owner: type_, name }
      }
      if info.method(name) != none { return body.unsupported(span, "Using method \"${name}\" as a value is") }
    }
    .String -> { if name == "length" { return RuntimeCall { type_: int_, name: "(int32_t)INCA_LENGTH", args: [object] } } }
    .Array -> { if name == "length" { return RuntimeCall { type_: int_, name: "INCA_LENGTH", args: [object] } } }
    .Enum -> {
      info := body.program.enums.get(type_.key)!
      if name == "name" { return ToText { type_: simple(.String), value: object } }
      if name == "value" {
        return ProgramCall { type_: simple(if info.texts then .String else .Int), key: "${type_.key}.value", receiver: none, args: [object], line: span.start.line }
      }
    }
    .Success | .Failure -> {
      wanted := if type_.kind == .Success then "value" else "error"
      if name == wanted && type_.args[0].kind != .None { return PayloadValue { type_: type_.args[0], object } }
    }
    .Range -> { if name == "lowerBound" || name == "upperBound" { return RangeBound { type_: int_, range: object, upper: name == "upperBound" } } }
    .Optional | .Result -> { return body.bad(span, "${typeName(type_)} may be absent; use \"?.\", \"!.\" or bind it first") }
    _ -> { }
  }
  return body.bad(span, "${typeName(type_)} has no member \"${name}\"")
}

function unwrap(body: Body, node: Node, span: SourceSpan): Node {
  if node.type_.isUnknown() { return node }
  if !node.type_.canBeAbsent() { return body.bad(span, "\"!\" needs a value that can be absent, got ${typeName(node.type_)}") }
  return Unwrap { type_: presentType(node.type_), value: node, line: span.end.line }
}

function checkIndex(body: Body, index: IndexExpression): Node {
  object := check(body, index.object)
  return throughChain(body, object, index.optional, false, index.shortCircuit, index.span, (present) => {
    at := checkAs(body, index.index, simple(.Int))
    line := index.span.start.line
    case present.type_.kind {
      .Array -> { return IndexValue { type_: present.type_.args[0], object: present, index: at, line } }
      .String -> { return RuntimeCall { type_: simple(.Char), name: "inca_char_at", args: [present, at], located: true, line } }
      .Unknown -> { return present }
      _ -> { return body.bad(index.span, "${typeName(present.type_)} cannot be indexed") }
    }
  })
}

// ---- Calls -----------------------------------------------------------------

function checkCall(body: Body, call: CallExpression, expected: Type | none): Node {
  if call.typeArgs.length > 0 { return body.unsupported(call.span, "Type arguments are") }
  case call.callee {
    name: Identifier -> { return checkNamedCall(body, call, name.name, expected) }
    member: MemberExpression -> {
      if name := member.object as Identifier && body.find(name.name) == none && thisField(body, name.name) == none {
        if entity := body.module.visible.get(name.name) {
          if class_ := entity as ClassInfo {
            method := class_.method(member.property) else { return body.bad(member.span, "${name.name} has no method \"${member.property}\"") }
            if !method.static_ { return body.bad(member.span, "\"${member.property}\" is not static; call it on a value") }
            return programCall(body, method, none, call)
          }
        }
      }
      object := check(body, member.object)
      return throughChain(body, object, member.optional, member.force, member.shortCircuit, member.span, (present) => methodCall(body, present, member.property, call))
    }
    _ -> { return body.unsupported(call.span, "Calling a value is") }
  }
}

function checkNamedCall(body: Body, call: CallExpression, name: string, expected: Type | none): Node {
  line := call.span.start.line
  if body.find(name) != none || thisField(body, name) != none { return body.unsupported(call.span, "Calling a value is") }
  if class_ := body.class_ {
    if method := class_.method(name) {
      if method.static_ { return programCall(body, method, none, call) }
      if body.hasThis { return programCall(body, method, ThisValue { type_: class_.type_ }, call) }
    }
  }
  if entity := body.module.visible.get(name) {
    case entity {
      function_: FunctionInfo -> { return programCall(body, function_, none, call) }
      class_: ClassInfo -> { return constructPositional(body, class_, call) }
      _ -> { return body.bad(call.span, "\"${name}\" cannot be called") }
    }
  }
  if name == "Success" || name == "Failure" {
    if call.args.length > 1 { return body.bad(call.span, "${name} takes at most one value") }
    return makeResult(body, name == "Success", if call.args.length == 1 then call.args[0].value else none, expected, call.span)
  }
  text := simple(.String)
  nothing := simple(.None)
  if type_ := primitive(name) && (type_.isNumeric() || type_.kind == .String || type_.kind == .Bool || type_.kind == .Char) {
    if call.args.length != 1 { return body.bad(call.span, "${name}(...) takes one value") }
    argument := call.args[0].value
    value := check(body, argument)
    if value.type_.isUnknown() { return value }
    if type_.kind == .String { return asText(body, value, argument.span) }
    if type_.isNumeric() && (value.type_.isNumeric() || (type_.kind == .Int && value.type_.kind == .Char)) {
      return if value.type_.is_(type_) then value else Convert { type_, value }
    }
    return body.bad(call.span, "Cannot convert ${typeName(value.type_)} to ${name}")
  }
  case name {
    "println" -> {
      if call.args.length == 0 { return RuntimeCall { type_: nothing, name: "inca_println", args: [TextLiteral { type_: text, value: "" }] } }
      if call.args.length != 1 { return body.bad(call.span, "${name} takes one value") }
      value := check(body, call.args[0].value)
      return RuntimeCall { type_: nothing, name: "inca_${name}", args: [asText(body, value, call.args[0].span)] }
    }
    "panic" -> {
      if call.args.length != 1 { return body.bad(call.span, "panic takes a message") }
      return PanicCall { type_: simple(.Never), message: checkAs(body, call.args[0].value, text), line }
    }
    "assert" -> {
      if call.args.length < 1 || call.args.length > 2 { return body.bad(call.span, "assert takes a condition and a message") }
      let message: Node = TextLiteral { type_: text, value: "Assertion failed" }
      if call.args.length == 2 {
        message = JoinText { type_: text, parts: [TextLiteral { type_: text, value: "Assertion failed: " }, checkAs(body, call.args[1].value, text)] }
      }
      return Choice {
        type_: nothing, clauses: [Clause { value: checkAs(body, call.args[0].value, simple(.Bool)) }],
        then_: NoneValue { type_: nothing }, else_: PanicCall { type_: simple(.Never), message, line },
      }
    }
    _ -> { return body.bad(call.span, "Unknown function \"${name}\"") }
  }
}

function programCall(body: Body, function_: FunctionInfo, receiver: Node | none, call: CallExpression): Node {
  names := function_.params.map((param): string => param.name)
  let args: (Node | none)[] = []
  values := matchArguments(body, names.cloneReadonly(), call.args, call.span, function_.name)
  for index of 0..<function_.params.length {
    param := function_.params[index]
    if value := values[index] { args.push(checkAs(body, value, param.type_)) }
    else {
      args.push(none)
      if param.default_ == none { body.error(call.span, "\"${function_.name}\" needs an argument for \"${param.name}\"") }
    }
  }
  return ProgramCall { type_: function_.result, key: function_.key, receiver, args, line: call.span.start.line }
}

// Lines arguments up with parameters; omitted ones stay none.
function matchArguments(body: Body, names: readonly string[], args: CallArgument[], span: SourceSpan, callee: string): (Expression | none)[] {
  let values: (Expression | none)[] = []
  for _ of names { values.push(none) }
  for index of 0..<args.length {
    let at = index
    if name := args[index].name {
      at = names.indexOf(name)
      if at < 0 { body.error(args[index].span, "\"${callee}\" has no parameter \"${name}\""); continue }
    }
    if at >= names.length { body.error(span, "\"${callee}\" takes ${names.length} arguments, got ${args.length}"); return values }
    if values[at] != none { body.error(args[index].span, "\"${names[at]}\" is given twice") }
    values[at] = args[index].value
  }
  return values
}

function constructPositional(body: Body, class_: ClassInfo, call: CallExpression): Node {
  names := class_.fields.map((field): string => field.name)
  values := matchArguments(body, names.cloneReadonly(), call.args, call.span, class_.declaration.name)
  let fields: SetField[] = []
  for index of 0..<names.length {
    if value := values[index] { fields.push(SetField { name: names[index], value: checkAs(body, value, class_.fields[index].type_) }) }
  }
  return finishConstruct(body, class_, fields, call.span)
}

function checkConstruct(body: Body, construct: ConstructExpression, expected: Type | none): Node {
  name := construct.type_
  if construct.spread != none { return body.unsupported(construct.span, "Spread is") }
  if construct.typeArgs.length > 0 { return body.unsupported(construct.span, "Type arguments are") }
  if (name == "Success" || name == "Failure") && !body.module.visible.has(name) {
    payload := if name == "Success" then "value" else "error"
    if construct.args.length == 0 { return makeResult(body, name == "Success", none, expected, construct.span) }
    if construct.args.length != 1 || construct.args[0].name != payload { return body.bad(construct.span, "${name} takes only \"${payload}\"") }
    return makeResult(body, name == "Success", propertyValue(construct.args[0]), expected, construct.span)
  }
  entity := body.module.visible.get(name) else { return body.bad(construct.span, "Unknown type \"${name}\"") }
  class_ := entity as ClassInfo else { return body.bad(construct.span, "\"${name}\" cannot be constructed") }
  return construct_(body, class_, construct.args, construct.span)
}

// `{ name }` is short for `{ name: name }`.
function propertyValue(property: ObjectProperty): Expression =>
  property.value ?? Identifier { kind: "identifier", name: property.name, span: property.span }

function construct_(body: Body, class_: ClassInfo, properties: ObjectProperty[], span: SourceSpan): Node {
  let fields: SetField[] = []
  for property of properties {
    field := class_.field(property.name) else {
      body.error(property.span, "${class_.declaration.name} has no field \"${property.name}\"")
      continue
    }
    if fields.some(=> it.name == property.name) { body.error(property.span, "\"${property.name}\" is given twice") }
    fields.push(SetField { name: property.name, value: checkAs(body, propertyValue(property), field.type_) })
  }
  return finishConstruct(body, class_, fields, span)
}

function finishConstruct(body: Body, class_: ClassInfo, fields: SetField[], span: SourceSpan): Node {
  for field of class_.fields {
    given := fields.some(=> it.name == field.name)
    if !given && field.default_ == none { body.error(span, "${class_.declaration.name} needs a value for \"${field.name}\"") }
    if given && field.private_ && class_.module.file != body.module.file { body.error(span, "\"${field.name}\" is private") }
  }
  return Construct { type_: class_.type_, fields }
}

function makeResult(body: Body, ok: bool, value: Expression | none, expected: Type | none, span: SourceSpan): Node {
  name := if ok then "Success" else "Failure"
  let target: Type | none = expected
  if type_ := expected && type_.kind == .Optional { target = type_.args[0] }
  result := target else { return body.unsupported(span, "${name} without an expected Result type is") }
  if result.kind != .Result { return body.unsupported(span, "${name} without an expected Result type is") }
  payload := result.args[if ok then 0 else 1]
  if payload.kind == .None {
    // `Success(none)` is accepted, as is a call that returns nothing.
    if given := value { return MakeResult { type_: result, ok, value: checkAs(body, given, payload) } }
    return MakeResult { type_: result, ok, value: none }
  }
  given := value else { return body.bad(span, "${name} needs a ${typeName(payload)}") }
  return MakeResult { type_: result, ok, value: checkAs(body, given, payload) }
}

function methodCall(body: Body, object: Node, name: string, call: CallExpression): Node {
  type_ := object.type_
  if type_.isUnknown() { return object }
  if type_.kind == .Class || type_.kind == .Struct {
    info := body.program.classes.get(type_.key)!
    method := info.method(name) else { return body.bad(call.span, "${typeName(type_)} has no method \"${name}\"") }
    if method.static_ { return body.bad(call.span, "\"${name}\" is static; call it on ${typeName(type_)}") }
    if method.private_ && info.module.file != body.module.file { return body.bad(call.span, "\"${name}\" is private") }
    return programCall(body, method, object, call)
  }
  if type_.kind == .String { return stringCall(body, object, name, call) }
  if type_.kind == .Array { return arrayCall(body, object, name, call) }
  if type_.canBeAbsent() { return body.bad(call.span, "${typeName(type_)} may be absent; use \"?.\", \"!.\" or bind it first") }
  return body.bad(call.span, "${typeName(type_)} has no method \"${name}\"")
}

function builtinArguments(body: Body, names: string[], types: Type[], required: int, call: CallExpression, callee: string): Node[] {
  values := matchArguments(body, names.cloneReadonly(), call.args, call.span, callee)
  let args: Node[] = []
  for index of 0..<names.length {
    if value := values[index] { args.push(checkAs(body, value, types[index])) }
    else if index < required { args.push(body.bad(call.span, "\"${callee}\" needs an argument for \"${names[index]}\"")) }
  }
  return args
}

function stringCall(body: Body, object: Node, name: string, call: CallExpression): Node {
  text := simple(.String)
  int_ := simple(.Int)
  char_ := simple(.Char)
  bool_ := simple(.Bool)
  let names: string[] = []
  let types: Type[] = []
  let required = 0
  let result = text
  let function_ = ""
  case name {
    "startsWith" | "endsWith" | "contains" | "indexOf" | "split" -> {
      names = [if name == "split" then "separator" else "value"]; types = [text]; required = 1
      function_ = case name { "startsWith" -> "inca_starts_with", "endsWith" -> "inca_ends_with", "contains" -> "inca_contains", "indexOf" -> "inca_index_of", _ -> "inca_split" }
      result = if name == "indexOf" then int_ else if name == "split" then arrayOf(text, true) else bool_
    }
    "substring" | "slice" -> { names = if name == "slice" then ["start"] else ["start", "end"]; types = [int_, int_]; required = 1; function_ = "inca_substring" }
    "replace" | "replaceAll" -> { names = ["oldValue", "newValue"]; types = [text, text]; required = 2; function_ = if name == "replace" then "inca_replace" else "inca_replace_all" }
    "trim" -> { function_ = "inca_trim" }
    "trimStart" -> { function_ = "inca_trim_start" }
    "trimEnd" -> { names = ["suffix"]; types = [char_]; function_ = if call.args.length == 0 then "inca_trim_end" else "inca_trim_end_char" }
    "toUpperCase" -> { function_ = "inca_upper" }
    "toLowerCase" -> { function_ = "inca_lower" }
    "repeat" -> { names = ["count"]; types = [int_]; required = 1; function_ = "inca_repeat" }
    "charAt" -> { names = ["index"]; types = [int_]; required = 1; function_ = "inca_char_at"; result = char_ }
    "padStart" | "padEnd" -> { names = ["length", "fill"]; types = [int_, char_]; required = 1; function_ = if name == "padStart" then "inca_pad_start" else "inca_pad_end" }
    _ -> { return body.bad(call.span, "string has no method \"${name}\"") }
  }
  given := builtinArguments(body, names, types, required, call, name)
  if function_ == "inca_substring" && given.length == 1 { given.push(ScalarLiteral { type_: int_, text: "INT32_MAX" }) }
  if name.startsWith("pad") && given.length == 1 { given.push(ScalarLiteral { type_: char_, text: "32u" }) }
  let args = [object]
  for value of given { args.push(value) }
  return RuntimeCall { type_: result, name: function_, args, located: name == "charAt", line: call.span.start.line }
}

function arrayCall(body: Body, object: Node, name: string, call: CallExpression): Node {
  array := object.type_
  element := array.args[0]
  int_ := simple(.Int)
  nothing := simple(.None)
  if array.readonly_ && ["push", "pop", "reserve", "drainToReadonly", "cloneReadonly"].contains(name) {
    return body.bad(call.span, "\"${name}\" needs a mutable array")
  }
  bound := (value: string): Node => ScalarLiteral { type_: int_, text: value }
  case name {
    "push" -> {
      args := builtinArguments(body, ["value"], [element], 1, call, name)
      return ArrayPush { type_: nothing, array: object, value: args[0] }
    }
    "pop" -> {
      _ := builtinArguments(body, [], [], 0, call, name)
      return ArrayPop { type_: resultOf(element, simple(.String)), array: object }
    }
    "contains" | "indexOf" -> {
      args := builtinArguments(body, ["value"], [element], 1, call, name)
      if !comparable(element) { return body.bad(call.span, "${typeName(element)} values cannot be compared") }
      return ArrayFind { type_: if name == "contains" then simple(.Bool) else int_, array: object, value: args[0], contains: name == "contains" }
    }
    "reserve" -> {
      args := builtinArguments(body, ["capacity"], [int_], 1, call, name)
      return RuntimeCall { type_: nothing, name: "inca_array_reserve", args: [object, args[0]] }
    }
    "slice" -> {
      args := builtinArguments(body, ["start", "end"], [int_, int_], 1, call, name)
      return RuntimeCall { type_: array, name: "inca_array_slice", args: [object, args[0], if args.length > 1 then args[1] else bound("INT32_MAX")] }
    }
    "drainToReadonly" -> {
      _ := builtinArguments(body, [], [], 0, call, name)
      return RuntimeCall { type_: arrayOf(element, true), name: "inca_array_drain", args: [object] }
    }
    "cloneReadonly" | "cloneMutable" -> {
      _ := builtinArguments(body, [], [], 0, call, name)
      return RuntimeCall { type_: arrayOf(element, name == "cloneReadonly"), name: "inca_array_slice", args: [object, bound("0"), bound("INT32_MAX")] }
    }
    _ -> { return body.unsupported(call.span, "Array method \"${name}\" is") }
  }
}

function checkArray(body: Body, literal: ArrayLiteral, hint: Type | none): Node {
  let element: Type | none = none
  let readonly_ = literal.readonly_
  if type_ := hint && type_.kind == .Array { element = type_.args[0]; readonly_ = type_.readonly_ }
  let elements: Node[] = []
  let joined_ = simple(.Never)
  for item of literal.elements {
    node := check(body, item, element)
    if element == none { joined_ = joined(body, joined_, node.type_, item.span) }
    elements.push(node)
  }
  if element == none {
    if elements.length == 0 { return body.bad(literal.span, "Cannot tell the element type of an empty array; add a type annotation") }
    if joined_.kind == .None { return body.bad(literal.span, "An array cannot hold only \"none\"; add a type annotation") }
  }
  target := element ?? joined_
  if target.isUnknown() { return ScalarLiteral { type_: target, text: "0" } }
  for index of 0..<elements.length { elements[index] = convert(body, elements[index], target, literal.elements[index].span) }
  return ArrayValue { type_: arrayOf(target, readonly_), elements }
}

// ---- Operators -------------------------------------------------------------

function comparable(type_: Type): bool => case type_.kind {
  .Range | .Success | .Failure | .Never | .None -> false
  .Optional | .Result -> type_.args.every(=> it.kind == .None || comparable(it))
  _ -> true
}

function checkUnary(body: Body, unary: UnaryExpression, expected: Type | none): Node {
  if !unary.prefix {
    value := check(body, unary.operand)
    if unary.operator == "!" { return unwrap(body, value, unary.span) }
    if value.type_.isUnknown() || value.type_.kind == .Optional && !value.type_.args[0].canBeAbsent() { return value }
    if !value.type_.canBeAbsent() || presentType(value.type_).kind == .None { return body.bad(unary.span, "\"?\" needs a value that can be absent, got ${typeName(value.type_)}") }
    present := body.hidden(presentType(value.type_))
    return chain(value, present, LocalValue { type_: present.type_, local: present })
  }
  if unary.operator == "-" {
    // Lets INT32_MIN and negative literals take the expected type.
    if literal := unary.operand as IntLiteral {
      hint: Type | none := if type_ := expected then presentHint(type_) else none
      return checkInt(body, if literal.value < 0 then "${literal.value}" else "-${literal.value}", hint, unary.span)
    }
  }
  operand := check(body, unary.operand, expected)
  type_ := operand.type_
  if type_.isUnknown() { return operand }
  if unary.operator == "!" {
    if type_.kind != .Bool { return body.mismatch(unary.span, type_, simple(.Bool)) }
    return UnaryNode { type_, operator: "!", operand }
  }
  fits := if unary.operator == "~" then type_.isInteger() else type_.isNumeric()
  if !fits { return body.bad(unary.span, "\"${unary.operator}\" cannot be applied to ${typeName(type_)}") }
  // A byte promotes to int, as in arithmetic.
  result := if type_.kind == .Byte then simple(.Int) else type_
  return UnaryNode { type_: result, operator: unary.operator, operand: convert(body, operand, result, unary.span) }
}

function checkBinary(body: Body, binary: BinaryExpression, expected: Type | none): Node {
  operator := binary.operator
  bool_ := simple(.Bool)
  if operator == "&&" || operator == "||" {
    return ShortCircuit { type_: bool_, and: operator == "&&", left: checkAs(body, binary.left, bool_), right: checkAs(body, binary.right, bool_) }
  }
  if operator == "??" { return checkCoalesce(body, binary, expected) }
  if operator == ".." || operator == "..<" {
    int_ := simple(.Int)
    return RangeValue { type_: simple(.Range), start: checkAs(body, binary.left, int_), end: checkAs(body, binary.right, int_), inclusive: operator == ".." }
  }
  equality := operator == "==" || operator == "!="
  arithmetic := ["+", "-", "*", "/"].contains(operator)
  // Shorthand and literals take their type from the other side.
  let left: Node = NoneValue { type_: simple(.None) }
  let right = left
  if _ := binary.left as DotShorthand {
    right = check(body, binary.right)
    left = check(body, binary.left, right.type_)
  } else {
    left = check(body, binary.left, if arithmetic then expected else none)
    right = check(body, binary.right, if equality || left.type_.kind == .Enum then left.type_ else if arithmetic then expected else none)
  }
  return operation(body, operator, left, right, binary.span)
}

// Also used by compound assignment, which has a node for its left side.
export function operation(body: Body, operator: string, left: Node, right: Node, span: SourceSpan): Node {
  a := left.type_
  b := right.type_
  if a.isUnknown() { return left }
  if b.isUnknown() { return right }
  bool_ := simple(.Bool)
  line := span.start.line
  wrong := (): Node => body.bad(span, "\"${operator}\" cannot be applied to ${typeName(a)} and ${typeName(b)}")

  if operator == "==" || operator == "!=" {
    negated := operator == "!="
    if a.kind == .None || b.kind == .None {
      value := if a.kind == .None then right else left
      if value.type_.kind != .Optional { return body.bad(span, "${typeName(value.type_)} is never none") }
      return IsAbsent { type_: bool_, value, negated }
    }
    type_ := if a.isNumeric() && b.isNumeric() then numeric(a, b) else joined(body, a, b, span)
    if type_.isUnknown() { return ScalarLiteral { type_, text: "0" } }
    if !comparable(type_) { return wrong() }
    return Equality { type_: bool_, left: convert(body, left, type_, span), right: convert(body, right, type_, span), negated }
  }
  if ["<", "<=", ">", ">="].contains(operator) {
    if a.isNumeric() && b.isNumeric() {
      type_ := numeric(a, b)
      return BinaryNode { type_: bool_, operator, left: convert(body, left, type_, span), right: convert(body, right, type_, span), line }
    }
    if a.is_(b) && (a.kind == .String || a.kind == .Char) { return BinaryNode { type_: bool_, operator, left, right, line } }
    if a.is_(b) && a.kind == .Enum && !body.program.enums.get(a.key)!.texts {
      number := (value: Node): Node => ProgramCall { type_: simple(.Int), key: "${a.key}.value", receiver: none, args: [value], line }
      return BinaryNode { type_: bool_, operator, left: number(left), right: number(right), line }
    }
    return wrong()
  }
  if operator == "+" && a.kind == .String && b.kind == .String {
    // Flatten `a + b + c` into one concatenation.
    let parts: Node[] = []
    if joinedLeft := left as JoinText { for part of joinedLeft.parts { parts.push(part) } } else { parts.push(left) }
    parts.push(right)
    return JoinText { type_: simple(.String), parts }
  }
  if !a.isNumeric() || !b.isNumeric() { return wrong() }
  let type_ = numeric(a, b)
  if type_.kind == .Byte { type_ = simple(.Int) }
  case operator {
    "+" | "-" | "*" -> { }
    "/" -> { if !type_.isFloating() { return body.bad(span, "\"/\" needs a floating-point operand; use \"\\\" for integer division") } }
    "\\" | "%" | "&" | "|" | "^" -> { if !type_.isInteger() { return wrong() } }
    "<<" | ">>" | ">>>" -> {
      if !type_.isInteger() { return wrong() }
      result := if a.kind == .Byte then simple(.Int) else a
      return BinaryNode { type_: result, operator, left: convert(body, left, result, span), right: Convert { type_: simple(.Int), value: right }, line }
    }
    "**" -> { if a.isInteger() || b.isInteger() { type_ = simple(.Double) } }
    _ -> { return wrong() }
  }
  cast := (value: Node): Node => if value.type_.is_(type_) then value else Convert { type_, value }
  return BinaryNode { type_, operator, left: cast(left), right: cast(right), line }
}

function numeric(a: Type, b: Type): Type {
  rank := (type_: Type): int => case type_.kind { .Byte -> 0, .Int -> 1, .Long -> 2, .Float -> 3, _ -> 4 }
  if rank(a) < rank(b) { return numeric(b, a) }
  // An int or long cannot be held exactly by a float.
  if a.kind == .Float && (b.kind == .Int || b.kind == .Long) { return simple(.Double) }
  return a
}

function checkCoalesce(body: Body, binary: BinaryExpression, expected: Type | none): Node {
  value := check(body, binary.left)
  if value.type_.isUnknown() { return value }
  if !value.type_.canBeAbsent() { return body.bad(binary.left.span, "\"??\" needs a value that can be absent, got ${typeName(value.type_)}") }
  present := body.hidden(presentType(value.type_))
  fallback := check(body, binary.right, expected ?? present.type_)
  type_ := joined(body, present.type_, fallback.type_, binary.span)
  if type_.isUnknown() { return fallback }
  return Coalesce {
    type_, value, present, result: convert(body, LocalValue { type_: present.type_, local: present }, type_, binary.span),
    fallback: convert(body, fallback, type_, binary.right.span),
  }
}

// ---- Conditions and case ---------------------------------------------------

// Leaves bindings in the current scope, for later clauses and the body.
export function checkCondition(body: Body, condition: Expression): Clause[] {
  let clauses: Clause[] = []
  for part of conditionClauses(condition) {
    if binding := part as BindingCondition {
      value := check(body, binding.value)
      if !value.type_.isUnknown() && !value.type_.canBeAbsent() {
        body.error(binding.span, "\"${binding.name}\" can only bind a value that can be absent, got ${typeName(value.type_)}")
      }
      present := presentType(value.type_)
      if annotation := binding.type_ {
        wanted := body.program.resolveType(annotation, body.module)
        if !wanted.is_(present) { _ := body.mismatch(binding.span, present, wanted) }
      }
      if binding.name == "_" || present.isUnknown() || present.kind != .None {
        clauses.push(Clause { value, binding: body.define(binding.name, present, false, binding.span) })
      } else { body.error(binding.span, "\"${binding.name}\" would hold no value; use \"_\"") }
    } else { clauses.push(Clause { value: checkAs(body, part, simple(.Bool)) }) }
  }
  return clauses
}

function checkChoice(body: Body, if_: IfExpression, expected: Type | none): Node {
  body.open()
  clauses := checkCondition(body, if_.condition)
  then_ := check(body, if_.then_, expected)
  body.close()
  else_ := check(body, if_.else_, expected ?? then_.type_)
  type_ := branchType(body, expected, [then_.type_, else_.type_], if_.span)
  return Choice { type_, clauses, then_: convert(body, then_, type_, if_.then_.span), else_: convert(body, else_, type_, if_.else_.span) }
}

function branchType(body: Body, expected: Type | none, types: Type[], span: SourceSpan): Type {
  if type_ := expected && types.every(=> assignable(it, type_)) { return type_ }
  let result = simple(.Never)
  for type_ of types { result = joined(body, result, type_, span) }
  return result
}

function checkCaseValue(body: Body, case_: CaseExpression, expected: Type | none): Node {
  subject := check(body, case_.subject)
  local := body.hidden(subject.type_)
  patterns := Patterns { body, local }
  let checked: CaseValueArm[] = []
  let hint = expected
  for arm of case_.arms {
    body.open()
    matched := patterns.arm(arm.patterns)
    let value: Node = NoneValue { type_: simple(.None) }
    case arm.body {
      block: Block -> { value = body.unsupported(block.span, "Blocks in a case value are") }
      expression: Expression -> { value = check(body, expression, hint) }
    }
    if hint == none && value.type_.kind != .Never { hint = value.type_ }
    body.close()
    checked.push(CaseValueArm { tests: matched.tests, binding: matched.binding, value })
  }
  patterns.requireAll(case_.span)
  type_ := branchType(body, expected, checked.map<Type>((arm): Type => arm.value.type_), case_.span)
  let arms: CaseValueArm[] = []
  for index of 0..<checked.length {
    arms.push(CaseValueArm { tests: checked[index].tests, binding: checked[index].binding, value: convert(body, checked[index].value, type_, case_.arms[index].span) })
  }
  return CaseValue { type_, subject, local, arms }
}

export class MatchedArm {
  tests: PatternTest[]
  binding: Local | none
}

// Checks the patterns of one `case`, and tracks what they cover.
export class Patterns {
  body: Body
  local: Local
  covered: Set<string> = []
  let any: bool = false

  arm(patterns: CasePattern[]): MatchedArm {
    let tests: PatternTest[] = []
    let binding: Local | none = none
    for pattern of patterns {
      case pattern {
        _: WildcardPattern -> { any = true; tests.push(PatternTest { kind: .Any }) }
        value: ValuePattern -> { tests.push(valueTest(value)) }
        range: RangePattern -> {
          if !local.type_.isInteger() && !local.type_.isUnknown() { body.error(range.span, "A range pattern needs an integer, got ${typeName(local.type_)}") }
          low: Node | none := if start := range.start then checkAs(body, start, local.type_) else none
          high: Node | none := if end := range.end then checkAs(body, end, local.type_) else none
          tests.push(PatternTest { kind: .Between, low, high, inclusive: range.inclusive })
        }
        type_: TypePattern -> {
          if patterns.length > 1 && type_.name != "_" { body.error(type_.span, "An arm with several patterns cannot bind a name") }
          binding = typeTest(type_, tests)
        }
      }
    }
    return MatchedArm { tests, binding }
  }

  private valueTest(pattern: ValuePattern): PatternTest {
    if _ := pattern.value as NoneLiteral {
      if local.type_.kind != .Optional && !local.type_.isUnknown() { body.error(pattern.span, "${typeName(local.type_)} is never none") }
      covered.add("none")
      return PatternTest { kind: .Absent }
    }
    value := check(body, pattern.value, local.type_)
    if literal := value as EnumValue { covered.add(literal.name) }
    if literal := value as ScalarLiteral { covered.add(literal.text) }
    if !comparable(local.type_) { body.error(pattern.span, "${typeName(local.type_)} values cannot be compared") }
    return PatternTest { kind: .Equal, low: convert(body, value, local.type_, pattern.span) }
  }

  private typeTest(pattern: TypePattern, tests: PatternTest[]): Local | none {
    subject := local.type_
    if subject.isUnknown() { return none }
    if named := pattern.type_ as NamedType && (named.name == "Success" || named.name == "Failure") {
      if subject.kind != .Result { body.error(pattern.span, "${typeName(subject)} is not a Result"); return none }
      ok := named.name == "Success"
      covered.add(named.name)
      tests.push(PatternTest { kind: if ok then .Success else .Failure })
      return body.define(pattern.name, armOf(if ok then .Success else .Failure, subject.args[if ok then 0 else 1]), false, pattern.span)
    }
    type_ := body.program.resolveType(pattern.type_, body.module)
    if type_.kind == .None && subject.kind == .Optional {
      covered.add("none")
      tests.push(PatternTest { kind: .Absent })
      return none
    }
    if subject.kind == .Optional && type_.is_(subject.args[0]) {
      covered.add("present")
      tests.push(PatternTest { kind: .Present })
      return body.define(pattern.name, type_, false, pattern.span)
    }
    if type_.is_(subject) {
      any = true
      tests.push(PatternTest { kind: .Any })
      return body.define(pattern.name, type_, false, pattern.span)
    }
    if !type_.isUnknown() { body.error(pattern.span, "${typeName(subject)} is never ${typeName(type_)}") }
    return none
  }

  complete(): bool => any || local.type_.isUnknown() || missing(local.type_).length == 0

  requireAll(span: SourceSpan): none {
    if complete() { return }
    let names = ""
    for name of missing(local.type_) { names += if names == "" then name else ", " + name }
    body.error(span, "case does not cover ${names}")
  }

  private missing(type_: Type): string[] {
    let wanted: string[] = []
    case type_.kind {
      .Enum -> { for variant of body.program.enums.get(type_.key)!.declaration.variants { wanted.push(variant.name) } }
      .Bool -> { wanted = ["true", "false"] }
      .Result -> { wanted = ["Success", "Failure"] }
      .Optional -> {
        let result: string[] = []
        if !covered.has("none") { result.push("none") }
        if !covered.has("present") { for name of missing(type_.args[0]) { result.push(name) } }
        return result
      }
      _ -> { wanted = ["every ${typeName(type_)}; add \"_\""] }
    }
    return wanted.filter(=> !covered.has(it))
  }
}
