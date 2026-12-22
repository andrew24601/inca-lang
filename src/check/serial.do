// Generated JSON: `value.toSerialObject()` and `Type.fromSerialValue(json)`.
//
// The prelude declares one generic function for each shape of type. Classes,
// tuples, enums and unions get bodies written here, field by field; arrays and
// maps have ordinary ones. Each instance is a unit with a C file of its own,
// made only when something asks for it, so a new field changes the class and
// its own two instances.

import {
  BoolLiteral, CallExpression, CharLiteral, DoubleLiteral, Expression, FloatLiteral, Identifier, IntLiteral, LongLiteral,
  MemberExpression, NamedType, SourceSpan, StringLiteral, UnaryExpression,
} from "../syntax/ast"
import { check, checkAs, convert, matchArguments, memberOf } from "./expressions"
import { AliasInfo, ClassInfo, EnumInfo, FieldInfo, FunctionInfo, InterfaceInfo, Module, Program, SEPARATOR, isCaller } from "./program"
import { Body } from "./scope"
import {
  ArrayValue, Assign, BlockValue, CaseArmStep, CaseStep, CaseValue, CaseValueArm, Choice, Clause, Construct, Convert, Declare, EnumLookup, Equality, Evaluate,
  FieldValue, Guard, If, IndexValue, IsAbsent, JoinText, Local, LocalValue, MakeResult, MapCall, MapValue, Node, NoneValue, PanicCall,
  PatternTest, PayloadValue, ProgramCall, Recast, Return, RuntimeCall, ScalarLiteral, SetField, ShortCircuit, Step, TextLiteral, ToText, UnaryNode,
} from "./tree"
import { Type, armOf, isSerial, isSerialUnion, isTuple, optional, resultOf, serialArray, serialObject, serialValue, simple, typeName } from "./types"
import { cast } from "./unions"

// The kinds a decoder can accept, as in runtime/inca.h.
readonly NOTHING = 1
readonly BOOLEAN = 2
readonly NUMBER = 4
readonly STRING = 8
readonly ARRAY = 16
readonly OBJECT = 32
readonly WHOLE = 64
readonly AS_BOOL = 128
readonly AS_BYTE = 256
readonly AS_INT = 512
readonly AS_LONG = 1024
readonly AS_REAL = 2048
readonly AS_CHAR = 4096
readonly AS_STRING = 8192
readonly EVERYTHING = 63

// ---- What has a JSON form ----

// Why a type has no JSON form, or "". Looks into containers but not into
// classes, which answer for their own fields.
export function unfit(program: Program, type_: Type, decode: bool): string {
  case type_.kind {
    .Unknown | .Bool | .Byte | .Int | .Long | .Float | .Double | .Char | .String | .Enum | .Interface -> { return "" }
    .Array | .Optional -> { return if isSerial(type_) then "" else unfit(program, type_.args[0], decode) }
    .Map -> { return if type_.args[0].kind != .String then "JSON objects have string keys, not ${typeName(type_.args[0])}" else unfit(program, type_.args[1], decode) }
    .Class | .Struct -> {
      if isTuple(type_) {
        for part of type_.args { problem := unfit(program, part, decode); if problem != "" { return problem } }
        return ""
      }
      if program.classes.get(type_.key)!.declaration.native_ { return "${typeName(type_)} is a C++ class" }
      return if program.classes.get(type_.key)!.method("constructor") != none then "${typeName(type_)} has its own constructor" else ""
    }
    .Union -> { return if isSerialUnion(type_) then "" else unfitUnion(program, type_, decode) }
    _ -> { return "${typeName(type_)} has no JSON form" }
  }
}

function unfitUnion(program: Program, type_: Type, decode: bool): string {
  for index of 0..<type_.args.length {
    arm := type_.args[index]
    problem := unfit(program, arm, decode)
    if problem != "" { return problem }
    if !decode { continue }
    for earlier of type_.args.slice(0, index) {
      if kindOf(program, arm) != kindOf(program, earlier) || isNamed(arm) && isNamed(earlier) { continue }
      return "${typeName(earlier)} and ${typeName(arm)} cannot be told apart"
    }
  }
  return ""
}

// Classes and interfaces, which a field can tell apart.
function isNamed(type_: Type): bool => type_.kind == .Class || type_.kind == .Interface || type_.kind == .Struct && !isTuple(type_)

// The one kind of JSON value a union arm is written as.
function kindOf(program: Program, type_: Type): int => case type_.kind {
  .Bool -> BOOLEAN
  .Byte | .Int | .Long | .Float | .Double -> NUMBER
  .String | .Char -> STRING
  .Enum -> if program.enums.get(type_.key)!.hasTexts() then STRING else NUMBER
  .Array -> ARRAY
  .Struct -> if isTuple(type_) then ARRAY else OBJECT
  _ -> OBJECT
}

function accepted(program: Program, type_: Type): int {
  if isSerial(type_) || isSerialUnion(type_) { return EVERYTHING }
  case type_.kind {
    .Bool -> { return AS_BOOL }
    .Byte -> { return AS_BYTE }
    .Int -> { return AS_INT }
    .Long -> { return AS_LONG }
    .Float | .Double -> { return AS_REAL }
    .Char -> { return AS_CHAR }
    .String -> { return AS_STRING }
    .Enum -> { return if program.enums.get(type_.key)!.hasTexts() then STRING else WHOLE }
    .Optional -> { return NOTHING | accepted(program, type_.args[0]) }
    .Union -> {
      let kinds = 0
      for arm of type_.args { kinds = kinds | kindOf(program, arm) }
      return kinds
    }
    _ -> { return kindOf(program, type_) }
  }
}

// What messages call the JSON a type is read from.
function jsonName(program: Program, type_: Type): string {
  case type_.kind {
    .Bool -> { return "boolean" }
    .Byte | .Int | .Long -> { return type_.kind.name.toLowerCase() }
    .Float | .Double -> { return "number" }
    .Char | .String -> { return "string" }
    .Enum -> { return if program.enums.get(type_.key)!.hasTexts() then "string" else "integer" }
    .Array -> { return "array" }
    .Struct -> { return if isTuple(type_) then "array" else "object" }
    .Optional -> { return if isSerial(type_) then "json" else jsonName(program, type_.args[0]) + " or null" }
    .Union -> {
      let names: string[] = []
      for arm of type_.args {
        name := jsonName(program, arm)
        if !names.contains(name) { names.push(name) }
      }
      let text = ""
      for name of names { text += (if text == "" then "" else " or ") + name }
      return text
    }
    _ -> { return "object" }
  }
}

// ---- Calls ----

// `Name.fromSerialValue(json, lenient)`, if that is what the call is.
export function decodeCall(body: Body, member: MemberExpression, call: CallExpression): Node | none {
  name := member.object as Identifier else { return none }
  if member.property != "fromSerialValue" || body.find(name.name) != none { return none }
  let known = body.bindings.has(name.name)
  if entity := body.module.visible.get(name.name) {
    if !known { known = case entity { _: ClassInfo | EnumInfo | InterfaceInfo | AliasInfo -> true, _ -> false } }
  }
  if !known { return none }
  type_ := body.resolve(NamedType { kind: "named-type", name: name.name, typeArgs: member.receiverTypeArgs, span: name.span })
  if type_.isUnknown() { return body.unknown() }
  problem := unfit(body.program, type_, true)
  if problem != "" { return body.bad(call.span, "${typeName(type_)} cannot be read from JSON: ${problem}") }
  values := matchArguments(body, ["json", "lenient"], call.args, call.span, "fromSerialValue")
  given := values[0] else { return body.bad(call.span, "\"fromSerialValue\" needs an argument for \"json\"") }
  json := body.hidden(serialValue())
  lenient := body.hidden(simple(.Bool))
  steps: Step[] := [
    Declare { local: json, value: checkAs(body, given, serialValue()) },
    Declare { local: lenient, value: if value := values[1] then checkAs(body, value, simple(.Bool)) else ScalarLiteral { type_: simple(.Bool), text: "false" } },
  ]
  value := Decoder { body, json: read(json), lenient: read(lenient), span: call.span }.decode(type_)
  return BlockValue { type_: value.type_, steps, value }
}

// `value.toSerialObject()` and `kind.toSerialValue()`, if that is what the
// call is.
export function encodeCall(body: Body, value: Node, name: string, call: CallExpression): Node | none {
  type_ := value.type_
  whole := isNamed(type_) || type_.kind == .Union && type_.isObject()
  if !(name == "toSerialObject" && whole || name == "toSerialValue" && type_.kind == .Enum) { return none }
  _ := matchArguments(body, [], call.args, call.span, name)
  problem := unfit(body.program, type_, false)
  if problem != "" { return body.bad(call.span, "${typeName(type_)} cannot be written as JSON: ${problem}") }
  return if whole then helper(body, "encodeObject", type_, [value], call.span) else encode(body, value, call.span)
}

// The prelude's own `encoded(value)` and `decoded<T>(json, lenient)`.
export function builtInCall(body: Body, function_: FunctionInfo, call: CallExpression): Node | none {
  if !isPrelude(body.program, function_.module) { return none }
  if function_.name == "encoded" { return encode(body, check(body, call.args[0].value), call.span) }
  if function_.name != "decoded" { return none }
  json := checkAs(body, call.args[0].value, serialValue())
  lenient := checkAs(body, call.args[1].value, simple(.Bool))
  return Decoder { body, json, lenient, span: call.span }.decode(body.resolve(call.typeArgs[0]))
}

function isPrelude(program: Program, module: Module): bool => if prelude := program.prelude then prelude.file == module.file else false

// Calls the prelude's `name<type_>`.
export function helper(body: Body, name: string, type_: Type, args: Node[], span: SourceSpan): Node {
  prelude := body.program.prelude else { return body.bad(span, "This needs the standard library") }
  template := prelude.own.get(name)! as FunctionInfo else { panic("the prelude has no ${name}") }
  function_ := body.program.instantiateFunction(template, [type_], span, body.module)
  let given: (Node | none)[] = []
  for index of 0..<args.length {
    wanted := function_.params[index].type_
    given.push(if args[index].type_.is_(wanted) then args[index] else Recast { type_: wanted, value: args[index] })
  }
  return ProgramCall { type_: function_.result, key: function_.key, receiver: none, args: given, line: span.start.line }
}

function read(local: Local): Node => LocalValue { type_: local.type_, local }
function text(value: string): Node => TextLiteral { type_: simple(.String), value }
function joined(parts: Node[]): Node => JoinText { type_: simple(.String), parts }

// ---- Writing ----

function encode(body: Body, value: Node, span: SourceSpan): Node {
  type_ := value.type_
  target := serialValue()
  if type_.isUnknown() || isSerial(type_) { return value }
  case type_.kind {
    .None -> { return NoneValue { type_: target } }
    .Byte -> { return convert(body, Convert { type_: simple(.Int), value }, target, span) }
    .Char -> { return convert(body, ToText { type_: simple(.String), value }, target, span) }
    .Enum -> { return convert(body, memberOf(body, value, "value", none, span), target, span) }
    .Optional -> {
      present := body.hidden(type_.args[0])
      return Choice { type_: target, clauses: [Clause { value, binding: present }], then_: encode(body, read(present), span), else_: NoneValue { type_: target } }
    }
    .Array -> {
      if isSerial(type_.args[0]) { return convert(body, Recast { type_: serialArray(), value }, target, span) }
      return helper(body, "encodeArray", type_.args[0], [value], span)
    }
    .Map -> {
      if isSerial(type_.args[1]) { return convert(body, Recast { type_: serialObject(), value }, target, span) }
      return helper(body, "encodeMap", type_.args[1], [value], span)
    }
    .Struct -> { if isTuple(type_) { return helper(body, "encodeTuple", type_, [value], span) } }
    .Union -> { if !type_.isObject() && !isSerialUnion(type_) { return helper(body, "encodeVariant", type_, [value], span) } }
    _ -> { }
  }
  if isNamed(type_) || type_.kind == .Union && type_.isObject() { return convert(body, helper(body, "encodeObject", type_, [value], span), target, span) }
  return convert(body, value, target, span)
}

// ---- Reading ----

// Makes values of type Result<T, string>. `json` and `lenient` are locals.
class Decoder {
  body: Body
  json: Node
  lenient: Node
  span: SourceSpan

  decode(type_: Type): Node {
    program := body.program
    if type_.isUnknown() { return body.unknown() }
    if isSerial(type_) { return success(type_, json) }
    case type_.kind {
      .Optional -> {
        return Choice {
          type_: resultOf(type_, simple(.String)), clauses: [Clause { value: IsAbsent { type_: simple(.Bool), value: json, negated: false } }],
          then_: success(type_, NoneValue { type_ }), else_: as_(decode(type_.args[0]), type_),
        }
      }
      .Enum -> { return helper(body, "decodeEnum", type_, [json], span) }
      .Array -> { return as_(helper(body, "decodeArray", type_.args[0], [json, lenient], span), type_) }
      .Map -> { return as_(helper(body, "decodeMap", type_.args[1], [json, lenient], span), type_) }
      .Class | .Struct -> { return helper(body, if isTuple(type_) then "decodeTuple" else "decodeObject", type_, [json, lenient], span) }
      .Interface | .Union -> { return helper(body, "decodeVariant", type_, [json, lenient], span) }
      _ -> { }
    }
    value := scalar(type_) else { return body.bad(span, "${typeName(type_)} cannot be read from JSON") }
    return Choice {
      type_: resultOf(type_, simple(.String)), clauses: [Clause { value: fits(accepted(program, type_)) }], then_: success(type_, value),
      else_: failure(type_, joined([text("Expected ${jsonName(program, type_)} but got "), kind()])),
    }
  }

  // Reads JSON that fits already.
  scalar(type_: Type): Node | none => case type_.kind {
    .Bool -> RuntimeCall { type_, name: "inca_json_bool", args: [json] }
    .Long -> RuntimeCall { type_, name: "inca_json_long", args: [json] }
    .Byte | .Int -> Convert { type_, value: RuntimeCall { type_: simple(.Long), name: "inca_json_long", args: [json] } }
    .Double -> RuntimeCall { type_, name: "inca_json_real", args: [json] }
    .Float -> Convert { type_, value: RuntimeCall { type_: simple(.Double), name: "inca_json_real", args: [json] } }
    .Char -> RuntimeCall { type_, name: "inca_json_char", args: [json] }
    .String -> RuntimeCall { type_, name: "inca_json_string", args: [json] }
    _ -> none
  }

  fits(kinds: int): Node => fitsWhen(kinds, lenient)
  fitsWhen(kinds: int, how: Node): Node =>
    RuntimeCall { type_: simple(.Bool), name: "inca_json_fits", args: [json, ScalarLiteral { type_: simple(.Int), text: "${kinds}" }, how] }
  kind(): Node => RuntimeCall { type_: simple(.String), name: "inca_json_kind", args: [json] }
  reading(other: Local): Decoder => Decoder { body, json: read(other), lenient, span }

  success(type_: Type, value: Node): Node => MakeResult { type_: resultOf(type_, simple(.String)), ok: true, value }
  failure(type_: Type, message: Node): Node => MakeResult { type_: resultOf(type_, simple(.String)), ok: false, value: message }
  fail(type_: Type, message: string): Step => Return { value: failure(type_, text(message)) }

  // A Result with its value converted.
  as_(result: Node, type_: Type): Node {
    from := result.type_.args[0]
    if result.type_.isUnknown() || from.is_(type_) { return result }
    held := body.hidden(armOf(.Success, from))
    problem := body.hidden(armOf(.Failure, simple(.String)))
    value := PayloadValue { type_: from, object: read(held) }
    return CaseValue {
      type_: resultOf(type_, simple(.String)), subject: result, local: body.hidden(result.type_),
      arms: [
        CaseValueArm { tests: [PatternTest { kind: .Success }], binding: held, value: success(type_, if from.isCollection() && from.kind == type_.kind then Recast { type_, value } else convert(body, value, type_, span)) },
        CaseValueArm { tests: [PatternTest { kind: .Failure }], binding: problem, value: failure(type_, PayloadValue { type_: simple(.String), object: read(problem) }) },
      ],
    }
  }

  // Leaves with `where: problem` if `result` is a Failure.
  require(result: Local, where: string, target: Type): Step {
    problem := body.hidden(armOf(.Failure, simple(.String)))
    message := joined([text(where + ": "), PayloadValue { type_: simple(.String), object: read(problem) }])
    return CaseStep {
      subject: read(result), local: body.hidden(result.type_),
      arms: [
        CaseArmStep { tests: [PatternTest { kind: .Failure }], binding: problem, body: [Return { value: failure(target, message) }] },
        CaseArmStep { tests: [PatternTest { kind: .Any }], binding: none, body: [] },
      ],
    }
  }
}

function unless(test: Node, then_: Step): Step =>
  If { clauses: [Clause { value: UnaryNode { type_: simple(.Bool), operator: "!", operand: test } }], then_: [then_], else_: [] }

// ---- Bodies ----

readonly BUILT_IN = ["encodeObject", "encodeVariant", "encodeTuple", "decodeObject", "decodeVariant", "decodeTuple", "decodeEnum"]

// The body of a function that the prelude leaves to the compiler, or none.
export function builtInBody(body: Body, function_: FunctionInfo, params: Local[]): Step[] | none {
  if !isPrelude(body.program, function_.module) || !BUILT_IN.contains(function_.name) { return none }
  type_ := function_.bindings.get("T")!
  span := function_.declaration.span
  if function_.name == "encodeObject" { return if isNamed(type_) && type_.kind != .Interface then encodeFields(body, type_, read(params[0]), span) else encodeArms(body, type_, classesOf(body.program, type_), serialObject(), read(params[0]), span) }
  if function_.name == "encodeVariant" { return encodeArms(body, type_, sorted(type_.args), serialValue(), read(params[0]), span) }
  if function_.name == "encodeTuple" {
    let items: Node[] = []
    for index of 0..<type_.args.length { items.push(encode(body, FieldValue { type_: type_.args[index], object: read(params[0]), owner: type_, name: "_${index + 1}" }, span)) }
    return [Return { value: convert(body, ArrayValue { type_: serialArray(), elements: items }, serialValue(), span) }]
  }
  decoder := Decoder { body, json: read(params[0]), lenient: if params.length > 1 then read(params[1]) else ScalarLiteral { type_: simple(.Bool), text: "false" }, span }
  return case function_.name {
    "decodeObject" -> decodeFields(decoder, type_)
    "decodeTuple" -> decodeParts(decoder, type_)
    "decodeEnum" -> decodeBacking(decoder, type_)
    _ -> decodeArms(decoder, type_)
  }
}

// Whether a body depends on which classes an interface has.
export function dependsOnClasses(program: Program, function_: FunctionInfo): bool {
  if !isPrelude(program, function_.module) || !["encodeObject", "decodeVariant"].contains(function_.name) { return false }
  type_ := function_.bindings.get("T")!
  return type_.kind == .Interface || type_.kind == .Union && type_.args.some((arm): bool => arm.kind == .Interface)
}

// The classes that a class, interface or union of them stands for.
export function classesOf(program: Program, type_: Type): Type[] {
  let classes: Type[] = []
  for arm of (if type_.kind == .Union then type_.args else [type_]) {
    let found: Type[] = []
    if arm.kind == .Interface {
      if unit := program.log.unit { unit.questions.add("classes" + SEPARATOR + arm.key) }
      paused := program.log.pause()
      for key of program.implementors(arm) { found.push(program.classes.get(key)!.type_) }
      program.log.resume(paused)
    } else if isNamed(arm) { found = [arm] }
    for class_ of found { if !classes.some(=> it.is_(class_)) { classes.push(class_) } }
  }
  return sorted(classes)
}

// The same type can be written with its arms in any order.
function sorted(types: Type[]): Type[] {
  result := types.cloneMutable()
  result.sort((a, b) => if a.key < b.key then -1 else if a.key > b.key then 1 else 0)
  return result
}

function encodeFields(body: Body, type_: Type, value: Node, span: SourceSpan): Step[] {
  class_ := body.program.classes.get(type_.key)!
  let keys: Node[] = []
  let values: Node[] = []
  for field of class_.shape() {
    if !fieldFits(body.program, class_, field, false) { continue }
    keys.push(text(field.name))
    values.push(encode(body, FieldValue { type_: field.type_, object: value, owner: type_, name: field.name }, span))
  }
  return [Return { value: MapValue { type_: serialObject(), keys, values } }]
}

function fieldFits(program: Program, class_: ClassInfo, field: FieldInfo, decode: bool): bool {
  if field.type_.isUnknown() { return false }
  problem := unfit(program, field.type_, decode)
  if problem == "" { return true }
  span := class_.declaration.fields.find((declared): bool => declared.names.contains(field.name))?.span ?? class_.declaration.span
  program.error(class_.module, span, "\"${class_.name}\" is ${if decode then "read from" else "written as"} JSON, but its field \"${field.name}\" cannot be: ${problem}")
  return false
}

function encodeArms(body: Body, type_: Type, arms: Type[], result: Type, value: Node, span: SourceSpan): Step[] {
  if arms.length == 0 { return [Evaluate { value: PanicCall { type_: simple(.Never), message: text("No implementation"), line: span.start.line } }] }
  let cases: CaseValueArm[] = []
  for arm of arms {
    held := body.hidden(arm)
    given := if result.is_(serialObject()) then helper(body, "encodeObject", arm, [read(held)], span) else encode(body, read(held), span)
    cases.push(CaseValueArm { tests: [PatternTest { kind: .Is, type_: arm }], binding: held, value: given })
  }
  return [Return { value: CaseValue { type_: result, subject: value, local: body.hidden(type_), arms: cases } }]
}

function decodeFields(decoder: Decoder, type_: Type): Step[] {
  body := decoder.body
  program := body.program
  class_ := program.classes.get(type_.key)!
  object := body.hidden(serialObject())
  let steps: Step[] = [openObject(decoder, type_, object)]
  let fields: SetField[] = []
  for field of class_.shape() {
    item := body.hidden(serialValue())
    inner := decoder.reading(item)
    entry := MapCall { type_: resultOf(serialValue(), simple(.String)), action: .Get, map: read(object), args: [text(field.name)] }
    if field.fixed {
      steps.push(If { clauses: [Clause { value: entry, binding: item }], then_: [checkFixed(inner, class_, field, type_)], else_: [] })
      continue
    }
    if !fieldFits(program, class_, field, true) { continue }
    held := body.hidden(resultOf(field.type_, simple(.String)))
    expected := joined([text("Field \"${field.name}\" expected ${jsonName(program, field.type_)} but got "), inner.kind()])
    fitting := unless(inner.fits(accepted(program, field.type_)), Return { value: decoder.failure(type_, expected) })
    value := if plain := inner.scalar(field.type_) then inner.success(field.type_, plain) else inner.decode(field.type_)
    required := inner.require(held, "Field \"${field.name}\"", type_)
    if field.default_ == none || isCaller(field.default_) {
      steps.push(Guard { value: entry, binding: item, failure: none, else_: [decoder.fail(type_, "Missing required field \"${field.name}\"")] })
      if !isSerial(field.type_) { steps.push(fitting) }
      steps.push(Declare { local: held, value })
      steps.push(required)
    } else {
      // A Failure stands for a field that was not given.
      steps.push(Declare { local: held, value: inner.failure(field.type_, text("")) })
      let given: Step[] = if isSerial(field.type_) then [] else [fitting]
      given.push(Assign { target: read(held), value })
      given.push(required)
      steps.push(If { clauses: [Clause { value: entry, binding: item }], then_: given, else_: [] })
    }
    fields.push(SetField { name: field.name, value: read(held), whenHeld: true })
  }
  steps.push(Return { value: decoder.success(type_, Construct { type_, fields }) })
  return steps
}

function openObject(decoder: Decoder, type_: Type, object: Local): Step => Guard {
  value: cast(decoder.body, decoder.json, serialObject(), decoder.span), binding: object, failure: none, else_: [decoder.fail(type_, "Expected JSON object")],
}

// A field whose declaration fixes its value may be left out, but not differ.
function checkFixed(decoder: Decoder, class_: ClassInfo, field: FieldInfo, type_: Type): Step {
  body := decoder.body
  written := field.default_!
  own := Body { program: body.program, module: class_.module, result: simple(.None), scopes: [{}], bindings: class_.bindings }
  value := checkAs(own, written, field.type_)
  let same: Node = ScalarLiteral { type_: simple(.Bool), text: "false" }
  if plain := decoder.scalar(field.type_) {
    exact := field.type_.kind == .String || field.type_.kind == .Int
    fits := decoder.fitsWhen(accepted(body.program, field.type_), if exact then ScalarLiteral { type_: simple(.Bool), text: "false" } else decoder.lenient)
    same = ShortCircuit { type_: simple(.Bool), and: true, left: fits, right: Equality { type_: simple(.Bool), left: plain, right: value, negated: false } }
  } else if field.type_.kind == .Enum {
    result := decoder.decode(field.type_)
    held := body.hidden(armOf(.Success, field.type_))
    same = CaseValue {
      type_: simple(.Bool), subject: result, local: body.hidden(result.type_),
      arms: [
        CaseValueArm { tests: [PatternTest { kind: .Success }], binding: held, value: Equality { type_: simple(.Bool), left: PayloadValue { type_: field.type_, object: read(held) }, right: value, negated: false } },
        CaseValueArm { tests: [PatternTest { kind: .Any }], binding: none, value: same },
      ],
    }
  }
  return unless(same, decoder.fail(type_, "Field \"${field.name}\" must be ${writtenAs(written)}"))
}

function writtenAs(value: Expression): string => case value {
  literal: StringLiteral -> "\"${literal.value}\""
  literal: IntLiteral -> "${literal.value}"
  literal: LongLiteral -> "${literal.value}"
  literal: DoubleLiteral -> literal.raw
  literal: FloatLiteral -> literal.raw
  literal: BoolLiteral -> "${literal.value}"
  literal: CharLiteral -> "'${literal.value}'"
  unary: UnaryExpression -> unary.operator + writtenAs(unary.operand)
  member: MemberExpression -> writtenAs(member.object) + "." + member.property
  name: Identifier -> name.name
  _ -> "its declared value"
}

function decodeParts(decoder: Decoder, type_: Type): Step[] {
  body := decoder.body
  items := body.hidden(serialArray())
  count := type_.args.length
  size := memberOf(body, read(items), "length", none, decoder.span)
  let steps: Step[] = [
    Guard { value: cast(body, decoder.json, serialArray(), decoder.span), binding: items, failure: none, else_: [decoder.fail(type_, "Expected array")] },
    unless(Equality { type_: simple(.Bool), left: size, right: ScalarLiteral { type_: simple(.Int), text: "${count}" }, negated: false }, decoder.fail(type_, "Expected tuple of length ${count}")),
  ]
  let fields: SetField[] = []
  for index of 0..<count {
    item := body.hidden(serialValue())
    held := body.hidden(resultOf(type_.args[index], simple(.String)))
    at := ScalarLiteral { type_: simple(.Int), text: "${index}" }
    steps.push(Declare { local: item, value: IndexValue { type_: serialValue(), object: read(items), index: at, line: decoder.span.start.line } })
    steps.push(Declare { local: held, value: decoder.reading(item).decode(type_.args[index]) })
    steps.push(decoder.require(held, "[${index}]", type_))
    fields.push(SetField { name: "_${index + 1}", value: read(held), whenHeld: true })
  }
  steps.push(Return { value: decoder.success(type_, Construct { type_, fields }) })
  return steps
}

function decodeBacking(decoder: Decoder, type_: Type): Step[] {
  body := decoder.body
  info := body.program.enums.get(type_.key)!
  texts := info.hasTexts()
  name := typeName(type_)
  value := decoder.scalar(simple(if texts then .String else .Int))!
  found := body.hidden(type_)
  let choices = ""
  for backing of info.backings() { choices += (if choices == "" then "" else ", ") + (if texts then "\"${backing}\"" else backing) }
  wrong := joined([text("Expected ${if texts then "string" else "integer"} for enum ${name}, got "), decoder.kind()])
  shown := if texts then value else ToText { type_: simple(.String), value }
  unknown := joined([text("Unknown backing value for enum ${name}: "), shown, text("; expected one of ${choices}")])
  return [
    unless(decoder.fits(if texts then STRING else WHOLE), Return { value: decoder.failure(type_, wrong) }),
    Guard {
      value: EnumLookup { type_: optional(type_), what: "fromValue", value }, binding: found, failure: none,
      else_: [Return { value: decoder.failure(type_, unknown) }],
    },
    Return { value: decoder.success(type_, read(found)) },
  ]
}

// Picks the arm by the kind of JSON value, and the class by a field that is
// fixed to a different text in each.
function decodeArms(decoder: Decoder, type_: Type): Step[] {
  program := decoder.body.program
  arms := if type_.kind == .Union then sorted(type_.args) else [type_]
  named := arms.filter((arm): bool => isNamed(arm))
  if named.length == arms.length { return decodeClasses(decoder, type_, classesOf(program, type_)) }
  let steps: Step[] = []
  for arm of arms {
    if isNamed(arm) && (named.length > 1 || arm.kind == .Interface) { continue }
    steps.push(If { clauses: [Clause { value: decoder.fits(kindOf(program, arm)) }], then_: [Return { value: decoder.as_(decoder.decode(arm), type_) }], else_: [] })
  }
  if named.length > 1 || named.length == 1 && named[0].kind == .Interface {
    steps.push(If { clauses: [Clause { value: decoder.fits(OBJECT) }], then_: decodeClasses(decoder, type_, classesOf(program, type_)), else_: [] })
  }
  steps.push(Return { value: decoder.failure(type_, joined([text("Expected ${jsonName(program, type_)} but got "), decoder.kind()])) })
  return steps
}

function decodeClasses(decoder: Decoder, type_: Type, classes: Type[]): Step[] {
  body := decoder.body
  program := body.program
  if classes.length == 0 { return [decoder.fail(type_, if type_.kind == .Interface then "Interface ${typeName(type_)} has no implementing classes" else "Union has no member classes")] }
  field := tellingField(program, classes)
  if field == "" {
    first := program.classes.get(classes[0].key)!
    program.error(first.module, first.declaration.span, "${typeName(type_)} is read from JSON, so its classes each need a field with the same name and a different fixed string, such as kind: \"${first.name}\"")
    return []
  }
  object := body.hidden(serialObject())
  item := body.hidden(serialValue())
  tag := body.hidden(simple(.String))
  missing := decoder.fail(type_, "Missing or invalid discriminator field \"${field}\"")
  inner := decoder.reading(item)
  let steps: Step[] = [
    openObject(decoder, type_, object),
    Guard { value: MapCall { type_: resultOf(serialValue(), simple(.String)), action: .Get, map: read(object), args: [text(field)] }, binding: item, failure: none, else_: [missing] },
    unless(inner.fits(STRING), missing),
    Declare { local: tag, value: inner.scalar(simple(.String))! },
  ]
  for class_ of classes {
    same := Equality { type_: simple(.Bool), left: read(tag), right: text(fixedText(program.classes.get(class_.key)!, field)!), negated: false }
    steps.push(If { clauses: [Clause { value: same }], then_: [Return { value: decoder.as_(decoder.decode(class_), type_) }], else_: [] })
  }
  steps.push(Return { value: decoder.failure(type_, joined([text("Unknown ${field}: \""), read(tag), text("\"")])) })
  return steps
}

function tellingField(program: Program, classes: Type[]): string {
  for candidate of program.classes.get(classes[0].key)!.shape() {
    seen: Set<string> := []
    for class_ of classes { if value := fixedText(program.classes.get(class_.key)!, candidate.name) { seen.add(value) } }
    if seen.size == classes.length { return candidate.name }
  }
  return ""
}

function fixedText(class_: ClassInfo, name: string): string | none {
  field := class_.field(name) else { return none }
  if !field.fixed { return none }
  literal := field.default_! as StringLiteral else { return none }
  return literal.value
}
