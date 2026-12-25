// Expression checking: turns syntax into typed tree nodes.
//
// `expected` is a hint that gives literals, `none`, enum shorthand and results
// their type. It is not a promise; use `checkAs` when the type must match.

import {
  ArrayLiteral, AsExpression, AssignmentExpression, AsyncExpression, BinaryExpression, BindingCondition, BoolLiteral, CallArgument,
  CallExpression, CaseExpression, CharLiteral, ConstructExpression, DotShorthand, DoubleLiteral, Expression, FloatLiteral,
  Block, CallerExpression, Identifier, IfExpression, IndexExpression, IntLiteral, LongLiteral, MemberExpression, NoneLiteral, ObjectLiteral,
  ObjectProperty, SourceSpan, StringLiteral, ThisExpression, UnaryExpression, CasePattern, TypePattern, WildcardPattern,
  ValuePattern, RangePattern, NamedType, LambdaExpression, TupleLiteral,
} from "../syntax/ast"
import { conditionClauses } from "../syntax/ast-walk"
import { arrayCall, checkArray, checkMapLiteral, mapCall } from "./collections"
import { checkBlock } from "./check"
import { callFactory, checkTuple, construct, genericCall, hasFactory, sourceLocation } from "./generics"
import { asyncBlock, callValue, checkLambda, functionValue, laterCall } from "./lambdas"
import { checkCast, mayHold, overArms } from "./unions"
import { AliasInfo, ClassInfo, EnumInfo, FunctionInfo, GlobalInfo, Program, isCaller } from "./program"
import { Body, YieldScope } from "./scope"
import { builtInCall, decodeCall, encodeCall, helper } from "./serial"
import {
  AsOptional, BinaryNode, CatchPanic, CaseValue, CaseValueArm, Chain, Choice, Clause,
  Coalesce, Construct, Convert, EnumLookup, EnumValue, EnumValues, Equality, FieldValue, GlobalValue, IndexValue, IsAbsent, JoinText, Local,
  LocalValue, MakeResult, Node, NoneValue, PanicCall, PatternTest, PayloadValue, ProgramCall, RangeBound, RangeValue,
  RuntimeCall, ScalarLiteral, ShortCircuit, TextLiteral, ThisValue, ToText, UnaryNode, ValueCall, Unwrap, MakeWeak, MapAction, MapCall, ReadWeak,
  Recast, Step, Widen, YieldBlock,
} from "./tree"
import { aType, counted, Kind, Type, armOf, arrayOf, frozen, hasText, isMixed, isSerialUnion, serialObject, isTuple, optional, presentType, primitive, resultOf, simple, typeName } from "./types"

export function checkAs(body: Body, syntax: Expression, type_: Type): Node =>
  convert(body, check(body, syntax, type_), type_, syntax.span)

// Applies the implicit conversions, or reports that there is none.
export function convert(body: Body, node: Node, target: Type, span: SourceSpan): Node {
  from := node.type_
  if from.is_(target) || from.isUnknown() || target.isUnknown() || from.kind == .Never { return node }
  program := body.program
  if widens(from, target) { return Convert { type_: target, value: node } }
  if target.kind == .Weak {
    if from.kind == .None && target.args[0].kind == .Optional { return NoneValue { type_: target } }
    if from.kind == .Weak && program.sameForm(from.args[0], target.args[0]) { return Recast { type_: target, value: node } }
    if from.kind != .Weak && program.sameForm(from, target.args[0]) { return MakeWeak { type_: target, value: node } }
    return body.mismatch(span, from, target)
  }
  if program.sameForm(from, target) { return Recast { type_: target, value: node } }
  if target.kind == .Optional {
    if from.kind == .None { return NoneValue { type_: target } }
    if from.kind != .Optional && assignable(program, from, target.args[0]) {
      return AsOptional { type_: target, value: convert(body, node, target.args[0], span) }
    }
    if from.kind == .Optional && target.args[0].kind == .Union && assignable(program, from.args[0], target.args[0]) {
      present := body.hidden(from.args[0])
      return Chain { type_: target, receiver: node, present, body: convert(body, LocalValue { type_: present.type_, local: present }, target.args[0], span) }
    }
  }
  if isMixed(target) {
    if holdsAll(program, target, from) { return if isMixed(from) then Recast { type_: target, value: node } else Widen { type_: target, value: node } }
    if arm := widerArm(from, target) { return Widen { type_: target, value: Convert { type_: arm, value: node } } }
  }
  return body.mismatch(span, from, target)
}

// Whether a union has a place for every value of `from` as it is.
function holdsAll(program: Program, union: Type, from: Type): bool =>
  if from.kind == .Union then from.arms().every(=> holdsAll(program, union, it)) else union.arms().some(=> program.sameForm(from, it))

function widerArm(from: Type, union: Type): Type | none => union.arms().find((arm): bool => widens(from, arm))

export function assignable(program: Program, from: Type, target: Type): bool {
  if from.is_(target) || from.isUnknown() || target.isUnknown() || from.kind == .Never || widens(from, target) || program.sameForm(from, target) { return true }
  if target.kind == .Weak {
    if from.kind == .None { return target.args[0].kind == .Optional }
    return program.sameForm(if from.kind == .Weak then from.args[0] else from, target.args[0])
  }
  if target.kind == .Optional {
    if from.kind == .None { return true }
    if from.kind != .Optional { return assignable(program, from, target.args[0]) }
    return target.args[0].kind == .Union && assignable(program, from.args[0], target.args[0])
  }
  return isMixed(target) && (holdsAll(program, target, from) || widerArm(from, target) != none)
}

function widens(from: Type, target: Type): bool => case from.kind {
  .Byte -> target.kind == .Int || target.kind == .Long || target.isFloating()
  .Int -> target.kind == .Long || target.kind == .Double
  .Float -> target.kind == .Double
  _ -> false
}

// The type both branches of a conditional can take, without inventing unions
// other than "T | none".
export function joined(body: Body, a: Type, b: Type, span: SourceSpan): Type {
  if a.isUnknown() || b.kind == .Never { return a }
  if b.isUnknown() || a.kind == .Never { return b }
  if assignable(body.program, b, a) { return a }
  if assignable(body.program, a, b) { return b }
  if a.kind == .None { return optional(b) }
  if b.kind == .None { return optional(a) }
  if a.kind == .Optional && assignable(body.program, b, a.args[0]) { return a }
  if b.kind == .Optional && assignable(body.program, a, b.args[0]) { return b }
  _ := body.bad(span, "No common type for ${typeName(a)} and ${typeName(b)}; add a type annotation")
  return simple(.Unknown)
}

function asyncCall(body: Body, syntax: Expression, span: SourceSpan): Node {
  value := check(body, syntax)
  if value.type_.isUnknown() { return value }
  call := value as ProgramCall else { return body.bad(span, "\"async\" needs a block, or a call to a function by name, so that what it runs is known") }
  return laterCall(body, call)
}

export function check(body: Body, syntax: Expression, expected: Type | none = none): Node {
  // Hints look through absence: `x: int | none := 1` checks 1 against int.
  hint: Type | none := if type_ := expected && !type_.isUnknown() then presentHint(type_) else none
  case syntax {
    literal: IntLiteral -> { return checkInt(body, "${literal.value}", hint, literal.span) }
    literal: LongLiteral -> { return ScalarLiteral { type_: simple(.Long), text: longText("${literal.value}") } }
    literal: FloatLiteral -> { return ScalarLiteral { type_: simple(.Float), text: floatText(literal.raw, "${literal.value}") + "f" } }
    literal: DoubleLiteral -> {
      text := floatText(literal.raw, "${literal.value}")
      // From here on, the nearest float would be infinity.
      if hint != none && hint!.kind == .Float && literal.value >= 3.4028235677973366e38 { return body.bad(literal.span, "${literal.raw} does not fit in a float") }
      return if hint != none && hint!.kind == .Float then ScalarLiteral { type_: simple(.Float), text: text + "f" } else ScalarLiteral { type_: simple(.Double), text }
    }
    literal: BoolLiteral -> { return ScalarLiteral { type_: simple(.Bool), text: if literal.value then "true" else "false" } }
    literal: CharLiteral -> { return ScalarLiteral { type_: simple(.Char), text: "${int(literal.value)}u" } }
    literal: StringLiteral -> { return checkString(body, literal) }
    literal: NoneLiteral -> { return NoneValue { type_: simple(.None) } }
    name: Identifier -> { return checkName(body, name, armHint(hint, (type_): bool => type_.kind == .Function)) }
    this_: ThisExpression -> {
      if !body.hasThis { return body.bad(this_.span, "\"this\" is only available in methods") }
      return thisValue(body)
    }
    shorthand: DotShorthand -> {
      if type_ := armHint(hint, (type_): bool => type_.kind == .Enum) { return enumValue(body, type_, shorthand.name, shorthand.span) }
      if type_ := hint && (type_.kind == .Class || type_.kind == .Struct) { return staticMember(body, body.program.classes.get(type_.key)!, shorthand.name, shorthand.span) }
      return body.unclear(hint, shorthand.span, "Cannot tell which enum \".${shorthand.name}\" belongs to")
    }
    binary: BinaryExpression -> { return checkBinary(body, binary, expected) }
    unary: UnaryExpression -> { return checkUnary(body, unary, expected) }
    member: MemberExpression -> { return checkMember(body, member, hint) }
    index: IndexExpression -> { return checkIndex(body, index) }
    call: CallExpression -> { return checkCall(body, call, expected) }
    construct: ConstructExpression -> { return checkConstruct(body, construct, expected) }
    array: ArrayLiteral -> { return checkArray(body, array, armHint(hint, (type_): bool => type_.kind == .Array || type_.kind == .Set)) }
    object: ObjectLiteral -> { return checkObject(body, object, hint) }
    tuple: TupleLiteral -> { return checkTuple(body, tuple, armHint(hint, (type_): bool => type_.kind == .Class || type_.kind == .Struct)) }
    lambda: LambdaExpression -> { return checkLambda(body, lambda, armHint(hint, (type_): bool => type_.kind == .Function)) }
    if_: IfExpression -> { return checkChoice(body, if_, expected) }
    case_: CaseExpression -> { return checkCaseValue(body, case_, expected) }
    as_: AsExpression -> { return checkCast(body, as_, readable(body, check(body, as_.expression))) }
    binding: BindingCondition -> { return body.bad(binding.span, "A binding must be a top-level \"&&\" operand of a condition") }
    assignment: AssignmentExpression -> { return body.bad(assignment.span, "An assignment cannot be used as a value") }
    async_: AsyncExpression -> {
      work := case async_.expression {
        block: Block -> asyncBlock(body, block, hint)
        expression: Expression -> asyncCall(body, expression, async_.span)
        _ -> body.unknown()
      }
      if work.type_.isUnknown() { return work }
      made := helper(body, "started", work.type_.result(), [work], async_.span)
      if start := made as ProgramCall { start.async_ = async_.span }
      return made
    }
    _: CallerExpression -> { return body.bad(syntax.span, "\"@caller\" can only be the default of a parameter or field") }
    _ -> { return body.unsupported(syntax.span, "This expression (${syntax.kind}) is") }
  }
}

// The one alternative of a hint that a literal could stand for.
function armHint(hint: Type | none, fits: (type_: Type): bool): Type | none {
  type_ := hint else { return none }
  if type_.kind != .Union { return if fits(type_) then type_ else none }
  arms := type_.arms().filter(=> fits(it))
  return if arms.length == 1 || isSerialUnion(type_) && arms.length > 0 then arms[0] else none
}

function thisValue(body: Body): Node {
  body.useThis()
  return ThisValue { type_: body.class_!.type_ }
}

// Reading a weak reference gives a strong one, or none if there is no object.
export function readable(body: Body, node: Node): Node =>
  if node.type_.kind == .Weak then ReadWeak { type_: optional(node.type_.args[0]), value: node } else node

export function sameConstant(a: Node, b: Node): bool => case a {
  a_: ScalarLiteral -> if b_ := b as ScalarLiteral then a_.text == b_.text else false
  a_: TextLiteral -> if b_ := b as TextLiteral then a_.value == b_.value else false
  a_: EnumValue -> if b_ := b as EnumValue then a_.name == b_.name else false
  _ -> false
}

// `{ ... }` builds what is expected: a map, a class, or the one arm of a union
// whose fields and declared values fit.
function checkObject(body: Body, object: ObjectLiteral, hint: Type | none): Node {
  type_ := hint else { return checkMapLiteral(body, object, none) }
  if type_.kind == .Map { return checkMapLiteral(body, object, type_) }
  if type_.kind == .Interface { return body.bad(object.span, "Name the class to construct a ${typeName(type_)}") }
  if isSerialUnion(type_) { return checkMapLiteral(body, object, serialObject()) }
  if type_.kind != .Class && type_.kind != .Struct && type_.kind != .Union { return checkMapLiteral(body, object, none) }
  if object.spread != none && type_.kind == .Union { return body.bad(object.span, "Name the class to construct when spreading into a ${typeName(type_)}") }
  let candidates: ClassInfo[] = []
  for arm of (if type_.kind == .Union then type_.args else [type_]) {
    if arm.kind == .Map && object.properties.every(=> it.key != none) { return checkMapLiteral(body, object, arm) }
    if arm.kind != .Class && arm.kind != .Struct { continue }
    class_ := body.program.classes.get(arm.key)!
    if type_.kind != .Union || couldBe(body, class_, object.properties) { candidates.push(class_) }
  }
  if candidates.length != 1 { return body.bad(object.span, if candidates.length == 0 then "No arm of ${typeName(type_)} fits this literal" else "Several arms of ${typeName(type_)} fit this literal; name the class") }
  return construct(body, candidates[0], [], object.properties.map((property): string => property.name), object.properties.map<Expression>((property): Expression => propertyValue(property)), none, object.span, object.spread)
}

function couldBe(body: Body, class_: ClassInfo, properties: ObjectProperty[]): bool {
  for property of properties {
    field := class_.field(property.name) else { return false }
    if field.fixed && !sameConstant(check(body, propertyValue(property), field.type_), check(body, field.default_!)) { return false }
  }
  return class_.shape().every((field): bool => field.default_ != none || properties.some(=> it.name == field.name))
}

function presentHint(type_: Type): Type => if type_.kind == .Optional then type_.args[0] else type_

function floatText(raw: string, fallback: string): string {
  let text = (if raw == "" then fallback else raw).replaceAll("_", "")
  while text.endsWith("f") || text.endsWith("F") { text = text.substring(0, text.length - 1) }
  return if text.contains(".") || text.contains("e") || text.contains("E") then text else text + ".0"
}

// INT64_MIN has no literal spelling in C either.
function longText(digits: string): string => if digits == "-9223372036854775808" then "INT64_MIN" else "INT64_C(${digits})"

function checkInt(body: Body, digits: string, hint: Type | none, span: SourceSpan): Node {
  // INT32_MIN has no literal spelling in C.
  text := if digits == "-2147483648" then "INT32_MIN" else digits
  if type_ := hint {
    case type_.kind {
      .Long -> { return ScalarLiteral { type_, text: longText(digits) } }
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

function enumValue(body: Body, type_: Type, name: string, span: SourceSpan): Node {
  if !body.program.enums.get(type_.key)!.has(name) { return body.bad(span, "${typeName(type_)} has no variant \"${name}\"") }
  return EnumValue { type_, name }
}

// ---- Names and members -----------------------------------------------------

function thisField(body: Body, name: string): Node | none {
  if !body.hasThis { return none }
  field := body.class_!.field(name) else { return none }
  owner := body.class_!.type_
  return FieldValue { type_: field.type_, object: thisValue(body), owner, name }
}

function checkName(body: Body, name: Identifier, hint: Type | none): Node {
  if local := body.find(name.name) { return LocalValue { type_: local.type_, local } }
  if field := thisField(body, name.name) { return field }
  if class_ := body.class_ {
    if method := class_.method(name.name) {
      if method.static_ { return functionValue(body, method, none, hint, name.span) }
      if body.hasThis { return functionValue(body, method, thisValue(body), hint, name.span) }
    }
    if global := class_.static_(name.name) { return GlobalValue { type_: globalType(body, global), key: global.key, line: name.span.start.line } }
  }
  if entity := body.module.visible.get(name.name) {
    if global := entity as GlobalInfo { return GlobalValue { type_: globalType(body, global), key: global.key, line: name.span.start.line } }
    if function_ := entity as FunctionInfo { return functionValue(body, function_, none, hint, name.span) }
    return body.bad(name.span, "\"${name.name}\" is a type, not a value")
  }
  return body.bad(name.span, "Unknown name \"${name.name}\"")
}

function staticMember(body: Body, class_: ClassInfo, name: string, span: SourceSpan): Node {
  if global := class_.static_(name) { return GlobalValue { type_: globalType(body, global), key: global.key, line: span.start.line } }
  method := class_.method(name) else { return body.bad(span, "${typeName(class_.type_)} has no static member \"${name}\"") }
  if !method.static_ { return body.bad(span, "\"${name}\" is not static; use it on a value") }
  return functionValue(body, method, none, none, span)
}

// The class that `Name` or `Name<...>` before a dot refers to, if it is one.
function classNamed(body: Body, member: MemberExpression): ClassInfo | none {
  name := member.object as Identifier else { return none }
  if body.find(name.name) != none || thisField(body, name.name) != none { return none }
  if bound := body.bindings.get(name.name) { return body.program.classOf(bound) }
  entity := body.module.visible.get(name.name) else { return none }
  case entity {
    _: ClassInfo | AliasInfo -> {
      type_ := body.resolve(NamedType { kind: "named-type", name: name.name, typeArgs: member.receiverTypeArgs, span: name.span })
      return body.program.classOf(type_)
    }
    _ -> { return none }
  }
}

function enumNamed(body: Body, member: MemberExpression): EnumInfo | none {
  name := member.object as Identifier else { return none }
  if body.find(name.name) != none || thisField(body, name.name) != none { return none }
  entity := body.module.visible.get(name.name) else { return none }
  return case entity { info: EnumInfo -> info, _ -> none }
}

function enumLookup(body: Body, enum_: EnumInfo, name: string, call: CallExpression): Node {
  wanted := simple(if name == "fromName" || enum_.hasTexts() then .String else .Int)
  given := matchArguments(body, [if name == "fromName" then "name" else "value"], call.args, call.span, name)[0] else {
    return body.bad(call.span, "\"${name}\" takes 1 argument")
  }
  return EnumLookup { type_: optional(enum_.type_), what: name, value: checkAs(body, given, wanted) }
}

export function globalType(body: Body, global: GlobalInfo): Type {
  if type_ := global.type_ { return type_ }
  if annotation := global.annotation {
    paused := body.program.log.pause()
    written := body.program.resolveType(annotation, global.module, {})
    type_ := if global.frozen then frozen(written) else written
    body.program.log.resume(paused)
    global.type_ = type_
    return type_
  }
  if global.resolving {
    body.program.error(global.module, global.span, "This initializer depends on itself")
    return simple(.Unknown)
  }
  global.resolving = true
  paused := body.program.log.pause()
  inferred := check(Body { program: body.program, module: global.module, result: simple(.None), scopes: [{}] }, global.value).type_
  type_ := if global.frozen then frozen(inferred) else inferred
  body.program.log.resume(paused)
  global.resolving = false
  global.type_ = type_
  return type_
}

function checkMember(body: Body, member: MemberExpression, hint: Type | none): Node {
  if class_ := classNamed(body, member) { return staticMember(body, class_, member.property, member.span) }
  // `Enum.Variant`
  if name := member.object as Identifier && body.find(name.name) == none && thisField(body, name.name) == none {
    if entity := body.module.visible.get(name.name) {
      if enum_ := entity as EnumInfo { return enumValue(body, enum_.type_, member.property, member.span) }
    }
  }
  object := check(body, member.object)
  return throughChain(body, object, member.optional, member.force, member.shortCircuit, member.span, (present) => memberOf(body, present, member.property, hint, member.span))
}

// Applies one postfix step, honouring `?.`, `!.` and short-circuiting chains.
function throughChain(
  body: Body, given: Node, optional_: bool, force: bool, shortCircuit: bool, span: SourceSpan, step: (present: Node): Node,
): Node {
  if given.type_.isUnknown() { return given }
  object := if force || optional_ then readable(body, given) else given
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

export function memberOf(body: Body, object: Node, name: string, hint: Type | none, span: SourceSpan): Node {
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
      if method := info.method(name) {
        if method.static_ { return body.bad(span, "\"${name}\" is static; use it on ${typeName(type_)}") }
        if method.private_ && info.module.file != body.module.file { return body.bad(span, "\"${name}\" is private") }
        return functionValue(body, method, object, hint, span)
      }
    }
    .Interface -> {
      info := body.program.interfaces.get(type_.key)!
      // The interface's own code reads the field from whichever class it is.
      if field := info.field(name) { return ProgramCall { type_: field.type_, key: "${type_.key}.${name}.get", receiver: object, args: [], line: span.start.line } }
      if method := info.method(name) { return functionValue(body, method, object, hint, span) }
    }
    .Union -> { return overArms(body, object, span, (present) => memberOf(body, present, name, hint, span)) }
    .Map | .Set -> { if name == "size" { return RuntimeCall { type_: int_, name: "INCA_LENGTH", args: [object] } } }
    .Weak -> { return body.bad(span, "The object may be gone; use \"?.\", \"!.\" or bind it first") }
    .String -> { if name == "length" { return RuntimeCall { type_: int_, name: "(int32_t)INCA_LENGTH", args: [object] } } }
    .Array -> { if name == "length" { return RuntimeCall { type_: int_, name: "INCA_LENGTH", args: [object] } } }
    .Enum -> {
      info := body.program.enums.get(type_.key)!
      if name == "name" { return ToText { type_: simple(.String), value: object } }
      if name == "value" {
        return ProgramCall { type_: simple(if info.hasTexts() then .String else .Int), key: "${type_.key}.value", receiver: none, args: [object], line: span.start.line }
      }
    }
    .Success | .Failure -> {
      wanted := if type_.kind == .Success then "value" else "error"
      if name == wanted && type_.args[0].kind != .None { return PayloadValue { type_: type_.args[0], object } }
    }
    .Range -> { if name == "lowerBound" || name == "upperBound" { return RangeBound { type_: int_, range: object, upper: name == "upperBound" } } }
    .Result -> { return body.bad(span, "${typeName(type_)} may be a failure; use \"?.\", \"!.\" or bind it first") }
    .Optional -> { return body.bad(span, "${typeName(type_)} may be absent; use \"?.\", \"!.\" or bind it first") }
    _ -> { }
  }
  return body.bad(span, "${typeName(type_)} has no member \"${name}\"")
}

function unwrap(body: Body, given: Node, span: SourceSpan): Node {
  node := readable(body, given)
  if node.type_.isUnknown() { return node }
  if !node.type_.canBeAbsent() { return body.bad(span, "\"!\" needs a value that can be absent, got ${typeName(node.type_)}") }
  return Unwrap { type_: presentType(node.type_), value: node, line: span.end.line }
}

function checkIndex(body: Body, index: IndexExpression): Node {
  object := check(body, index.object)
  return throughChain(body, object, index.optional, false, index.shortCircuit, index.span, (present) => {
    line := index.span.start.line
    if present.type_.kind == .Map { return IndexValue { type_: present.type_.args[1], object: present, index: checkAs(body, index.index, present.type_.args[0]), line } }
    at := checkAs(body, index.index, simple(.Int))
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
  case call.callee {
    name: Identifier -> { return checkNamedCall(body, call, name.name, expected) }
    shorthand: DotShorthand -> {
      type_ := expected else { return body.bad(call.span, "Cannot tell which class \".${shorthand.name}\" belongs to") }
      class_ := body.program.classes.get(presentHint(type_).key) else { return body.bad(call.span, "Cannot tell which class \".${shorthand.name}\" belongs to") }
      return staticCall(body, class_, shorthand.name, call)
    }
    member: MemberExpression -> {
      // `Channel.constructor(...)` can infer what Channel's parameters are.
      if name := member.object as Identifier && member.property == "constructor" && body.find(name.name) == none {
        if entity := body.module.visible.get(name.name) {
          if template := entity as ClassInfo && template.generic && hasFactory(body, template) {
            return callFactory(body, template, member.receiverTypeArgs, call.args, expected, call.span)
          }
        }
      }
      if decoded := decodeCall(body, member, call) { return decoded }
      if class_ := classNamed(body, member) { return staticCall(body, class_, member.property, call) }
      if member.property == "fromName" || member.property == "fromValue" {
        if enum_ := enumNamed(body, member) { return enumLookup(body, enum_, member.property, call) }
      }
      if member.property == "values" {
        if enum_ := enumNamed(body, member) {
          _ := matchArguments(body, [], call.args, call.span, "values")
          return EnumValues { type_: arrayOf(enum_.type_, true) }
        }
      }
      object := check(body, member.object)
      return throughChain(body, object, member.optional, member.force, member.shortCircuit, member.span, (present) => methodCall(body, present, member.property, call, expected))
    }
    _ -> { return callValue(body, check(body, call.callee), call) }
  }
}

function staticCall(body: Body, class_: ClassInfo, name: string, call: CallExpression): Node {
  if method := class_.method(name) {
    if !method.static_ { return body.bad(call.span, "\"${name}\" is not static; call it on a value") }
    if method.private_ && class_.module.file != body.module.file { return body.bad(call.span, "\"${name}\" is private") }
    return programCall(body, method, none, call)
  }
  return callValue(body, staticMember(body, class_, name, call.span), call)
}

function checkNamedCall(body: Body, call: CallExpression, name: string, expected: Type | none): Node {
  line := call.span.start.line
  if local := body.find(name) { return callValue(body, LocalValue { type_: local.type_, local }, call) }
  if field := thisField(body, name) { return callValue(body, field, call) }
  if class_ := body.class_ {
    if method := class_.method(name) {
      if method.static_ { return programCall(body, method, none, call) }
      if body.hasThis { return programCall(body, method, thisValue(body), call) }
    }
  }
  if entity := body.module.visible.get(name) {
    case entity {
      function_: FunctionInfo -> { return builtInCall(body, function_, call) ?? programCall(body, function_, none, call) }
      class_: ClassInfo -> { return constructPositional(body, class_, call, expected) }
      global: GlobalInfo -> { return callValue(body, GlobalValue { type_: globalType(body, global), key: global.key, line: call.span.start.line }, call) }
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
    "catchPanic" -> {
      if call.args.length != 1 { return body.bad(call.span, "catchPanic takes a function") }
      callback := check(body, call.args[0].value)
      if callback.type_.isUnknown() { return callback }
      if callback.type_.kind != .Function || callback.type_.args.length != 1 { return body.bad(call.span, "catchPanic takes a function without parameters") }
      result := callback.type_.result()
      return CatchPanic { type_: resultOf(if result.kind == .Never then nothing else result, text), callback, call: ValueCall { type_: result, callee: callback, args: [] } }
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

export function programCall(body: Body, function_: FunctionInfo, receiver: Node | none, call: CallExpression): Node {
  if function_.generic { return genericCall(body, function_, receiver, call) }
  if call.typeArgs.length > 0 { return body.bad(call.span, "\"${function_.name}\" takes no type arguments") }
  names := function_.params.map((param): string => param.name)
  called := if function_.name == "constructor" then function_.owner?.name ?? function_.name else function_.name
  let args: (Node | none)[] = []
  values := matchArguments(body, names.cloneReadonly(), call.args, call.span, called)
  for index of 0..<function_.params.length {
    param := function_.params[index]
    if value := values[index] { args.push(checkAs(body, value, param.type_)) }
    else if isCaller(param.default_) { args.push(sourceLocation(body, call.span)) }
    else {
      args.push(none)
      if param.default_ == none { body.error(call.span, "\"${called}\" needs an argument for \"${param.name}\"") }
    }
  }
  return ProgramCall { type_: function_.result, key: function_.key, receiver, args, line: call.span.start.line }
}

// Lines arguments up with parameters; omitted ones stay none.
export function matchArguments(body: Body, names: readonly string[], args: CallArgument[], span: SourceSpan, callee: string): (Expression | none)[] {
  let values: (Expression | none)[] = []
  for _ of names { values.push(none) }
  for index of 0..<args.length {
    let at = index
    if name := args[index].name {
      at = names.indexOf(name)
      if at < 0 { body.error(args[index].span, "\"${callee}\" has no parameter \"${name}\""); continue }
    }
    if at >= names.length { body.error(span, "\"${callee}\" takes ${counted(names.length, "argument")}, got ${args.length}"); return values }
    if values[at] != none { body.error(args[index].span, "\"${names[at]}\" is given twice") }
    values[at] = args[index].value
  }
  return values
}

function constructPositional(body: Body, class_: ClassInfo, call: CallExpression, expected: Type | none): Node {
  if hasFactory(body, class_) { return callFactory(body, class_, call.typeArgs, call.args, expected, call.span) }
  let names: string[] = []
  for field of class_.declaration.fields { if !field.static_ { for name of field.names { names.push(name) } } }
  _ := class_.shape()
  values := matchArguments(body, names.cloneReadonly(), call.args, call.span, class_.name)
  let given: string[] = []
  let expressions: Expression[] = []
  for index of 0..<names.length { if value := values[index] { given.push(names[index]); expressions.push(value) } }
  return construct(body, class_, call.typeArgs, given, expressions, expected, call.span)
}

function checkConstruct(body: Body, syntax: ConstructExpression, expected: Type | none): Node {
  name := syntax.type_
  if (name == "Success" || name == "Failure") && !body.module.visible.has(name) {
    if syntax.spread != none { return body.bad(syntax.span, "${name} takes no spread") }
    payload := if name == "Success" then "value" else "error"
    if syntax.args.length == 0 { return makeResult(body, name == "Success", none, expected, syntax.span) }
    if syntax.args.length != 1 || syntax.args[0].name != payload { return body.bad(syntax.span, "${name} takes only \"${payload}\"") }
    return makeResult(body, name == "Success", propertyValue(syntax.args[0]), expected, syntax.span)
  }
  if bound := body.bindings.get(name) {
    if class_ := body.program.classes.get(bound.key) { return construct(body, class_, syntax.typeArgs, syntax.args.map((property): string => property.name), syntax.args.map<Expression>((property): Expression => propertyValue(property)), expected, syntax.span, syntax.spread) }
  }
  entity := body.module.visible.get(name) else { return body.bad(syntax.span, "Unknown type \"${name}\"") }
  class_ := entity as ClassInfo else { return body.bad(syntax.span, "\"${name}\" cannot be constructed") }
  return construct(body, class_, syntax.typeArgs, syntax.args.map((property): string => property.name), syntax.args.map<Expression>((property): Expression => propertyValue(property)), expected, syntax.span, syntax.spread)
}

// `{ name }` is short for `{ name: name }`.
export function propertyValue(property: ObjectProperty): Expression =>
  property.value ?? Identifier { kind: "identifier", name: property.name, span: property.span }

function makeResult(body: Body, ok: bool, value: Expression | none, expected: Type | none, span: SourceSpan): Node {
  name := if ok then "Success" else "Failure"
  let target: Type | none = expected
  if type_ := expected && type_.kind == .Optional { target = type_.args[0] }
  if type_ := target && type_.isUnknown() && body.program.diagnostics.length > 0 { return body.unknown() }
  result := target else { return body.unsupported(span, "${name} without an expected Result type is") }
  if result.kind != .Result { return body.unsupported(span, "${name} without an expected Result type is") }
  payload := result.args[if ok then 0 else 1]
  if payload.isUnknown() {
    // A type still being inferred takes the value's own type.
    given := value else { return body.unknown() }
    node := check(body, given)
    if node.type_.isUnknown() { return node }
    return MakeResult { type_: if ok then resultOf(node.type_, result.args[1]) else resultOf(result.args[0], node.type_), ok, value: node }
  }
  if payload.kind == .None {
    // `Success(none)` is accepted, as is a call that returns nothing.
    if given := value { return MakeResult { type_: result, ok, value: checkAs(body, given, payload) } }
    return MakeResult { type_: result, ok, value: none }
  }
  given := value else { return body.bad(span, "${name} needs ${aType(payload)}") }
  return MakeResult { type_: result, ok, value: checkAs(body, given, payload) }
}

function methodCall(body: Body, object: Node, name: string, call: CallExpression, expected: Type | none): Node {
  type_ := object.type_
  if type_.isUnknown() { return object }
  if encoded := encodeCall(body, object, name, call) { return encoded }
  if type_.kind == .Class || type_.kind == .Struct {
    info := body.program.classes.get(type_.key)!
    if field := info.field(name) { return callValue(body, memberOf(body, object, name, none, call.span), call) }
    method := info.method(name) else { return body.bad(call.span, "${typeName(type_)} has no method \"${name}\"") }
    if method.static_ { return body.bad(call.span, "\"${name}\" is static; call it on ${typeName(type_)}") }
    if method.private_ && info.module.file != body.module.file { return body.bad(call.span, "\"${name}\" is private") }
    return programCall(body, method, object, call)
  }
  if type_.kind == .String { return stringCall(body, object, name, call) }
  if type_.kind == .Array { return arrayCall(body, object, name, call, expected) }
  if type_.kind == .Map || type_.kind == .Set { return mapCall(body, object, name, call) }
  if type_.kind == .Function && name == "call" { return callValue(body, object, call) }
  if type_.kind == .Interface {
    info := body.program.interfaces.get(type_.key)!
    if method := info.method(name) { return programCall(body, method, object, call) }
    if info.field(name) != none { return callValue(body, memberOf(body, object, name, none, call.span), call) }
  }
  if type_.kind == .Union { return overArms(body, object, call.span, (present) => methodCall(body, present, name, call, expected)) }
  if type_.kind == .Weak { return body.bad(call.span, "The object may be gone; use \"?.\", \"!.\" or bind it first") }
  if type_.kind == .Result && (name == "isSuccess" || name == "isFailure") {
    _ := matchArguments(body, [], call.args, call.span, name)
    return IsAbsent { type_: simple(.Bool), value: object, negated: name == "isSuccess" }
  }
  if type_.kind == .Result {
    if name == "unwrapOr" { return body.bad(call.span, "\"unwrapOr\" is not supported; use \"??\", as in \"result ?? other\"") }
    return body.bad(call.span, "${typeName(type_)} may be a failure; use \"?.\", \"!.\" or bind it first")
  }
  if type_.canBeAbsent() { return body.bad(call.span, "${typeName(type_)} may be absent; use \"?.\", \"!.\" or bind it first") }
  if type_.kind == .Function && (name == "post" || name == "tryPost" || name == "dispatch") {
    return body.bad(call.span, "A function has no \"${name}\"; give it to \"onMain\", and post to the handler that this returns")
  }
  return body.bad(call.span, "${typeName(type_)} has no method \"${name}\"")
}

export function builtinArguments(body: Body, names: string[], types: Type[], required: int, call: CallExpression, callee: string): Node[] {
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
  return RuntimeCall { type_: result, name: function_, args, located: name == "charAt" || name == "repeat", line: call.span.start.line }
}

// ---- Operators -------------------------------------------------------------

export function comparable(type_: Type): bool => case type_.kind {
  .Function | .Weak | .Range | .Success | .Failure | .Never | .None -> false
  .Optional | .Result | .Union -> !isSerialUnion(type_) && type_.args.every(=> it.kind == .None || comparable(it))
  _ -> true
}

function checkUnary(body: Body, unary: UnaryExpression, expected: Type | none): Node {
  if !unary.prefix {
    value := readable(body, check(body, unary.operand))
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
  // An operand takes on a number's type, but never becomes a union.
  wanted: Type | none := if type_ := expected && presentHint(type_).isNumeric() then presentHint(type_) else none
  // Shorthand and literals take their type from the other side.
  let left: Node = NoneValue { type_: simple(.None) }
  let right = left
  if _ := binary.left as DotShorthand {
    right = check(body, binary.right)
    left = check(body, binary.left, right.type_)
  } else {
    left = check(body, binary.left, if arithmetic then wanted else none)
    right = check(body, binary.right, if equality || left.type_.kind == .Enum then left.type_ else if arithmetic then wanted else none)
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
    if a.is_(b) && a.kind == .Enum && !body.program.enums.get(a.key)!.hasTexts() {
      number := (value: Node): Node => ProgramCall { type_: simple(.Int), key: "${a.key}.value", receiver: none, args: [value], line }
      return BinaryNode { type_: bool_, operator, left: number(left), right: number(right), line }
    }
    return wrong()
  }
  if operator == "+" && a.kind == .String && (b.kind == .String || b.kind == .Char) {
    // Flatten `a + b + c` into one concatenation.
    let parts: Node[] = []
    if joinedLeft := left as JoinText { for part of joinedLeft.parts { parts.push(part) } } else { parts.push(left) }
    parts.push(if b.kind == .Char then ToText { type_: simple(.String), value: right } else right)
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
  value := readable(body, check(body, binary.left))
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
      value := readable(body, check(body, binding.value))
      if !value.type_.isUnknown() && !value.type_.canBeAbsent() {
        body.error(binding.span, "\"${binding.name}\" can only bind a value that can be absent, got ${typeName(value.type_)}")
      }
      present := presentType(value.type_)
      if annotation := binding.type_ {
        wanted := body.resolve(annotation)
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
  if type_ := expected && types.every(=> assignable(body.program, it, type_)) { return type_ }
  let result = simple(.Never)
  for type_ of types { result = joined(body, result, type_, span) }
  return result
}

// Whether every number of one type matches a pattern of another in a SerialValue.
function holdsNumbers(pattern: Type, arm: Type): bool =>
  arm.isNumeric() && (pattern.isFloating() || arm.kind == .Byte && pattern.isInteger() || arm.kind == .Int && pattern.kind == .Long)

function checkCaseValue(body: Body, case_: CaseExpression, expected: Type | none): Node {
  subject := caseSubject(body, check(body, case_.subject))
  local := body.hidden(subject.type_)
  patterns := Patterns { body, local }
  let checked: CaseValueArm[] = []
  let hint = expected
  for arm of case_.arms {
    body.open()
    matched := patterns.arm(arm.patterns, arm.span)
    let value: Node = NoneValue { type_: simple(.None) }
    case arm.body {
      block: Block -> { value = yieldBlock(body, block, expected, hint) }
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

// A block whose value is what it yields.
function yieldBlock(body: Body, block: Block, expected: Type | none, hint: Type | none): Node {
  scope := YieldScope { hint, loops: body.loops.length }
  body.yielding.push(scope)
  let steps: Step[] = []
  completes := checkBlock(body, block, steps)
  _ := body.yielding.pop()
  if completes { return body.bad(block.span, "This block can end without yielding a value") }
  if scope.yields.length == 0 { return YieldBlock { type_: simple(.Never), steps } }
  type_ := branchType(body, expected, scope.yields.map<Type>((step): Type => step.value.type_), block.span)
  for index of 0..<scope.yields.length { scope.yields[index].value = convert(body, scope.yields[index].value, type_, scope.spans[index]) }
  return YieldBlock { type_, steps }
}

// A weak subject is read once: expired is a Failure, and absent is none.
export function caseSubject(body: Body, node: Node): Node =>
  if node.type_.kind == .Weak then ReadWeak { type_: resultOf(node.type_.args[0], simple(.None)), value: node } else node

export class MatchedArm {
  tests: PatternTest[]
  binding: Local | none
}

// What the arms of one `case` so far match for certain, to find an arm that can
// never run. It keeps to what is plain to see. A "_" after arms that name every
// value is not reported, as it guards against values that come later.
class Earlier {
  body: Body
  subject: Type
  // Constants, by what `constantKey` gives.
  constants: Set<string> = []
  // Integers from the first to the second. They do not touch.
  let ranges: Tuple<long, long>[] = []
  types: Type[] = []
  let everything: bool = false
  let absent: bool = false
  let success: bool = false
  let failure: bool = false

  // Whether the tests of an arm match nothing that is left.
  cover(tests: PatternTest[]): bool => tests.every(=> covers(it))

  private covers(test: PatternTest): bool {
    if everything { return true }
    case test.kind {
      .Any | .Present -> { return false }
      .Absent -> { return absent }
      .Success -> { return success }
      .Failure -> { return failure }
      .Is -> { return holds(test.type_!) }
      .Between -> {
        bounds := boundsOf(test) else { return false }
        return ranges.some((range): bool => range._1 <= bounds._1 && bounds._2 <= range._2)
      }
      .Equal -> {
        bare := bareConstant(test.low!)
        if holds(bare.type_) { return true }
        if number := numberIn(bare) { return ranges.some((range): bool => range._1 <= number && number <= range._2) }
        key := constantKey(bare)
        return key != "" && constants.has(key)
      }
    }
  }

  // Values of this type were matched before, whatever they are.
  private holds(type_: Type): bool {
    if type_.kind == .Union && !isSerialUnion(type_) { return type_.arms().every(=> holds(it)) }
    return types.some((earlier): bool => body.program.sameForm(type_, earlier) || holdsSerialNumbers(earlier, type_))
  }

  private holdsSerialNumbers(earlier: Type, type_: Type): bool => isSerialUnion(presentType(subject)) && holdsNumbers(earlier, type_)

  add(tests: PatternTest[]): none {
    for test of tests {
      case test.kind {
        .Any -> { everything = true }
        .Absent -> { absent = true }
        .Success -> { success = true }
        .Failure -> { failure = true }
        .Present -> { for arm of arms(presentType(subject)) { types.push(arm) } }
        .Is -> { types.push(test.type_!) }
        .Between -> { if bounds := boundsOf(test) { join(bounds._1, bounds._2) } }
        .Equal -> {
          bare := bareConstant(test.low!)
          if number := numberIn(bare) { join(number, number) }
          key := constantKey(bare)
          if key != "" { constants.add(key) }
        }
      }
    }
  }

  private arms(type_: Type): Type[] => if type_.kind == .Union && !isSerialUnion(type_) then type_.arms() else [type_]

  // Adds the integers from `low` to `high`, and joins what they touch.
  private join(low: long, high: long): none {
    if low > high { return }
    let first = low
    let last = high
    let apart: Tuple<long, long>[] = []
    for range of ranges {
      // Written so that the ends of long cannot overflow.
      before := range._2 < first && range._2 + 1L < first
      after := range._1 > last && range._1 - 1L > last
      if before || after { apart.push(range); continue }
      if range._1 < first { first = range._1 }
      if range._2 > last { last = range._2 }
    }
    apart.push((first, last))
    ranges = apart
  }

  // The first and last integer of a range, if they are constants. The first is
  // the greater one if there are none.
  boundsOf(test: PatternTest): Tuple<long, long> | none {
    let first = -9223372036854775807L - 1L
    let last = 9223372036854775807L
    if low := test.low {
      number := numberIn(bareConstant(low)) else { return none }
      first = number
    }
    if high := test.high {
      number := numberIn(bareConstant(high)) else { return none }
      last = number
      if !test.inclusive {
        if last == -9223372036854775807L - 1L { return (0L, -1L) }
        last -= 1L
      }
    }
    return (first, last)
  }

  // Only where every value is an integer, so that equal numbers are equal.
  private numberIn(value: Node): long | none => if presentType(subject).isInteger() then integerIn(value) else none
}

// A constant without what makes it fit the type of the subject.
function bareConstant(node: Node): Node => case node {
  n: AsOptional -> bareConstant(n.value)
  n: Widen -> bareConstant(n.value)
  _ -> node
}

function constantKey(node: Node): string => case node {
  n: ScalarLiteral -> if n.type_.isUnknown() then "" else "${typeName(n.type_)} ${n.text}"
  n: TextLiteral -> "text ${n.value}"
  n: EnumValue -> "enum ${n.type_.key} ${n.name}"
  _ -> ""
}

// The value of a constant that `checkInt` or `longText` spelled for C.
function integerIn(node: Node): long | none {
  literal := node as ScalarLiteral else { return none }
  if !literal.type_.isInteger() { return none }
  if literal.text == "INT32_MIN" { return -2147483648L }
  if literal.text == "INT64_MIN" { return -9223372036854775807L - 1L }
  digits := literal.text.replace("INT64_C(", "").replace(")", "")
  negative := digits.startsWith("-")
  let value = 0L
  for index of (if negative then 1 else 0)..<digits.length {
    digit := int(digits[index]) - int('0')
    if digit < 0 || digit > 9 { return none }
    value = value * 10L + long(digit)
  }
  return if negative then -value else value
}

// Checks the patterns of one `case`, and tracks what they cover.
export class Patterns {
  body: Body
  local: Local
  covered: Set<string> = []
  held: Type[] = []
  let any: bool = false
  let earlier: Earlier | none = none

  arm(patterns: CasePattern[], span: SourceSpan): MatchedArm {
    matched := matchArm(patterns)
    known := earlier ?? Earlier { body, subject: local.type_ }
    earlier = known
    // One of these had an error, or the subject did.
    if local.type_.isUnknown() || matched.tests.length != patterns.length { return matched }
    for index of 0..<patterns.length {
      if matched.tests[index].kind != .Between { continue }
      bounds := known.boundsOf(matched.tests[index]) else { continue }
      if bounds._1 > bounds._2 { body.error(patterns[index].span, "This range is empty, so nothing can match it"); return matched }
    }
    // Whether types overlap in a generic body can depend on its type arguments.
    generic := body.bindings.size > 0 && patterns.some((pattern): bool => case pattern { _: TypePattern -> true, _ -> false })
    if known.cover(matched.tests) && !generic { body.error(span, "This arm can never run, as the arms before it match all that it does") }
    // For the same reason, such an arm says nothing about later ones.
    if !generic { known.add(matched.tests) }
    return matched
  }

  private matchArm(patterns: CasePattern[]): MatchedArm {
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
    type_ := body.resolve(pattern.type_)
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
    present := if subject.kind == .Optional then subject.args[0] else subject
    if (present.kind == .Union || present.kind == .Interface) && type_.kind != .Optional && mayHold(body.program, present, type_) {
      held.push(type_)
      tests.push(PatternTest { kind: .Is, type_ })
      return body.define(pattern.name, type_, false, pattern.span)
    }
    if type_.kind == .Optional && type_.args[0].isObject() && mayHold(body.program, subject, type_) {
      covered.add("none")
      held.push(type_.args[0])
      tests.push(PatternTest { kind: .Is, type_ })
      return body.define(pattern.name, type_, false, pattern.span)
    }
    if !type_.isUnknown() { body.error(pattern.span, "${typeName(subject)} is never ${typeName(type_)}${body.program.undeclared(type_, subject)}") }
    return none
  }

  requireAll(span: SourceSpan): none {
    if any || local.type_.isUnknown() { return }
    report(span, missing(local.type_))
    // Generic classes can still gain instances that implement an interface.
    program := body.program
    present := if local.type_.kind == .Optional then local.type_.args[0] else local.type_
    if covered.has("present") { return }
    for arm of (if present.kind == .Union then present.arms() else [present]) {
      if arm.kind != .Interface || held.some(=> program.sameForm(arm, it)) { continue }
      program.defer((): none => {
        let left: string[] = []
        for key of program.implementors(arm) {
          type_ := program.classes.get(key)!.type_
          if !held.some(=> program.sameForm(type_, it)) { left.push(typeName(type_)) }
        }
        report(span, left)
      })
    }
  }

  private report(span: SourceSpan, left: string[]): none {
    if left.length == 0 { return }
    let names = ""
    for name of left { names += if names == "" then name else ", " + name }
    body.error(span, "case does not cover ${names}")
  }

  private missing(type_: Type): string[] {
    let wanted: string[] = []
    case type_.kind {
      .Enum -> { wanted = body.program.enums.get(type_.key)!.names() }
      .Bool -> { wanted = ["true", "false"] }
      .Interface -> { return [] }
      .Union -> {
        for arm of type_.arms() {
          covers := (pattern: Type): bool => body.program.sameForm(arm, pattern) || isSerialUnion(type_) && holdsNumbers(pattern, arm)
          if arm.kind != .Interface && !held.some(=> covers(it)) { wanted.push(typeName(arm)) }
        }
        return wanted
      }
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
