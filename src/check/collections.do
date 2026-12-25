// Methods of arrays, maps and sets, and their literals.
//
// Array methods that take a function become loops here, so the emitter and the
// runtime library know nothing about them.

import { ArrayLiteral, CallExpression, Expression, ObjectLiteral, SourceSpan, StringLiteral } from "../syntax/ast"
import { builtinArguments, check, checkAs, comparable, convert, joined, matchArguments, propertyValue } from "./expressions"
import { Body } from "./scope"
import {
  ArrayFind, ArrayInsert, ArrayPop, ArrayPush, ArrayRemove, ArraySort, ArrayValue, AsOptional, Assign, BinaryNode, BlockValue, Choice, Clause, Declare, Evaluate, ForArray, ForRange,
  If, IndexValue, Leave, Local, LocalValue, MapAction, MapCall, MapValue, Node, NoneValue, RangeValue, RuntimeCall, ScalarLiteral, Step, Update, ValueCall,
} from "./tree"
import { Type, arrayOf, functionOf, mapOf, optional, resultOf, setOf, simple, typeName } from "./types"

readonly LOOPS: readonly string[] = ["some", "every", "find", "findIndex", "filter", "map", "forEach", "reduce", "reduceRight"]
readonly CHANGES_ARRAY: readonly string[] = ["push", "pushAll", "insert", "pop", "removeAt", "clear", "reserve", "sort", "drainToReadonly", "cloneReadonly"]
readonly CHANGES_MAP: readonly string[] = ["set", "add", "delete", "clear", "drainToReadonly", "cloneReadonly"]

function number(text: string): Node => ScalarLiteral { type_: simple(.Int), text }
function read(local: Local): Node => LocalValue { type_: local.type_, local }

export function arrayCall(body: Body, object: Node, name: string, call: CallExpression, expected: Type | none): Node {
  array := object.type_
  element := array.args[0]
  int_ := simple(.Int)
  nothing := simple(.None)
  if array.readonly_ && CHANGES_ARRAY.contains(name) { return body.bad(call.span, "\"${name}\" needs a mutable array") }
  if LOOPS.contains(name) { return arrayLoop(body, object, name, call, expected) }
  case name {
    "push" -> {
      args := builtinArguments(body, ["value"], [element], 1, call, name)
      return ArrayPush { type_: nothing, array: object, value: args[0] }
    }
    "pop" -> {
      _ := builtinArguments(body, [], [], 0, call, name)
      return ArrayPop { type_: resultOf(element, simple(.String)), array: object }
    }
    "pushAll" -> {
      // It only reads them, so they may be readonly or not.
      wanted := arrayOf(element, true)
      value := matchArguments(body, ["values"], call.args, call.span, name)[0] else { return body.bad(call.span, "\"pushAll\" needs an argument for \"values\"") }
      given := check(body, value, wanted)
      if given.type_.isUnknown() { return given }
      if given.type_.kind != .Array || !given.type_.args[0].is_(element) { return body.mismatch(value.span, given.type_, wanted) }
      return RuntimeCall { type_: nothing, name: "inca_array_push_all", args: [object, given] }
    }
    "insert" -> {
      args := builtinArguments(body, ["index", "value"], [int_, element], 2, call, name)
      return ArrayInsert { type_: nothing, array: object, index: args[0], value: args[1], line: call.span.start.line }
    }
    "removeAt" -> {
      args := builtinArguments(body, ["index"], [int_], 1, call, name)
      return ArrayRemove { type_: element, array: object, index: args[0], line: call.span.start.line }
    }
    "clear" -> {
      _ := builtinArguments(body, [], [], 0, call, name)
      return RuntimeCall { type_: nothing, name: "inca_array_clear", args: [object] }
    }
    "last" -> {
      _ := builtinArguments(body, [], [], 0, call, name)
      return lastOf(body, object, call)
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
      return RuntimeCall { type_: array, name: "inca_array_slice", args: [object, args[0], if args.length > 1 then args[1] else number("INT32_MAX")] }
    }
    "sort" -> {
      compare := functionOf([element, element], int_, ["a", "b"])
      args := builtinArguments(body, ["compare"], [compare], 1, call, name)
      return ArraySort { type_: nothing, array: object, compare: args[0] }
    }
    "drainToReadonly" -> {
      _ := builtinArguments(body, [], [], 0, call, name)
      return RuntimeCall { type_: arrayOf(element, true), name: "inca_array_drain", args: [object] }
    }
    "cloneReadonly" | "cloneMutable" -> {
      _ := builtinArguments(body, [], [], 0, call, name)
      return RuntimeCall { type_: arrayOf(element, name == "cloneReadonly"), name: "inca_array_slice", args: [object, number("0"), number("INT32_MAX")] }
    }
    _ -> { return body.bad(call.span, "Arrays have no method \"${name}\"") }
  }
}

function lastOf(body: Body, object: Node, call: CallExpression): Node {
  array := object.type_
  int_ := simple(.Int)
  line := call.span.start.line
  type_ := optional(array.args[0])
  source := body.hidden(array)
  length := RuntimeCall { type_: int_, name: "INCA_LENGTH", args: [read(source)] }
  at := BinaryNode { type_: int_, operator: "-", left: length, right: number("1"), line }
  item := IndexValue { type_: array.args[0], object: read(source), index: at, line }
  value := Choice {
    type_, clauses: [Clause { value: BinaryNode { type_: simple(.Bool), operator: ">", left: length, right: number("0"), line } }],
    then_: convert(body, item, type_, call.span), else_: NoneValue { type_ },
  }
  return BlockValue { type_, steps: [Declare { local: source, value: object }], value }
}

function arrayLoop(body: Body, object: Node, name: string, call: CallExpression, expected: Type | none): Node {
  array := object.type_
  element := array.args[0]
  int_ := simple(.Int)
  bool_ := simple(.Bool)
  nothing := simple(.None)
  folds := name == "reduce" || name == "reduceRight"
  names: readonly string[] := if folds then ["initial", "reducer"] else [if name == "map" then "mapper" else if name == "forEach" then "action" else "predicate"]
  values := matchArguments(body, names, call.args, call.span, name)
  let steps: Step[] = []
  let result: Local | none = none
  keep := (type_: Type, value: Node): Local => {
    local := Local { name: "result", id: body.freshId(), type_, mutable: true }
    steps.push(Declare { local, value })
    return local
  }
  source := body.hidden(array)
  // A backwards loop reads by position, so later changes must not show.
  steps.push(Declare { local: source, value: if name == "reduceRight" && !array.readonly_ then RuntimeCall { type_: array, name: "inca_array_slice", args: [object, number("0"), number("INT32_MAX")] } else object })

  // Every method calls back with the element and its index, after any total.
  let wanted = functionOf([element, int_], if name == "map" then simple(.Unknown) else if name == "forEach" then nothing else bool_, ["it", "index"])
  if folds {
    initial := values[0] else { return body.bad(call.span, "\"${name}\" needs an argument for \"initial\"") }
    total := check(body, initial, expected)
    if total.type_.isUnknown() { return total }
    if total.type_.kind == .None { return body.bad(initial.span, "Cannot tell the type of the total; use a typed value") }
    // An outer expectation such as a wider number applies to the total too.
    type_ := if hint := expected && !hint.isUnknown() && total.type_.isNumeric() && hint.isNumeric() then hint else total.type_
    result = keep(type_, convert(body, total, type_, initial.span))
    wanted = functionOf([type_, element, int_], type_, ["acc", "it", "index"])
  }
  callback := values[names.length - 1] else { return body.bad(call.span, "\"${name}\" needs an argument for \"${names[names.length - 1]}\"") }
  given := check(body, callback, wanted)
  if given.type_.isUnknown() { return given }
  count := given.type_.args.length - 1
  // The index may be left out.
  let fits = given.type_.kind == .Function && (count == wanted.args.length - 1 || count == wanted.args.length - 2)
  if fits { for index of 0..<count { if !given.type_.args[index].is_(wanted.args[index]) { fits = false } } }
  if fits && name != "map" && name != "forEach" && !given.type_.result().is_(wanted.result()) { fits = false }
  if !fits { return body.mismatch(callback.span, given.type_, wanted) }
  mapped := given.type_.result()
  if name == "map" && mapped.kind == .None { return body.bad(callback.span, "\"map\" needs a function that returns a value") }
  function_ := body.hidden(given.type_)
  steps.push(Declare { local: function_, value: given })

  let position: Local | none = none
  if name == "findIndex" || count == wanted.args.length - 1 && name != "reduceRight" { position = keep(int_, number("0")) }
  case name {
    "some" | "every" -> { result = keep(bool_, ScalarLiteral { type_: bool_, text: if name == "every" then "true" else "false" }) }
    "find" -> { result = keep(optional(element), NoneValue { type_: optional(element) }) }
    "findIndex" -> { result = keep(int_, number("-1")) }
    "filter" -> { result = keep(array, ArrayValue { type_: array, elements: [] }) }
    "map" -> { result = keep(arrayOf(mapped, array.readonly_), ArrayValue { type_: arrayOf(mapped, array.readonly_), elements: [] }) }
    _ -> { }
  }

  item := body.hidden(element)
  id := body.freshId()
  let inner: Step[] = []
  invoke := (at: Node): Node => {
    let args: Node[] = if folds then [read(result!), read(item)] else [read(item)]
    if args.length < count { args.push(at) }
    return ValueCall { type_: mapped, callee: read(function_), args }
  }
  if name == "reduceRight" {
    counter := body.hidden(int_)
    line := call.span.start.line
    length := RuntimeCall { type_: int_, name: "INCA_LENGTH", args: [read(source)] }
    last := BinaryNode { type_: int_, operator: "-", left: length, right: number("1"), line }
    at := body.hidden(int_)
    inner.push(Declare { local: at, value: BinaryNode { type_: int_, operator: "-", left: last, right: read(counter), line } })
    inner.push(Declare { local: item, value: IndexValue { type_: element, object: read(source), index: read(at), line } })
    inner.push(Assign { target: read(result!), value: invoke(read(at)) })
    range := RangeValue { type_: simple(.Range), start: number("0"), end: length, inclusive: false }
    steps.push(ForRange { id, local: counter, range, body: inner, then_: [] })
    return BlockValue { type_: result!.type_, steps, value: read(result!) }
  }
  outcome := invoke(if index := position then read(index) else number("0"))
  stop := Leave { loop: id, again: false }
  case name {
    "forEach" -> { inner.push(Evaluate { value: outcome }) }
    "map" -> { inner.push(Evaluate { value: ArrayPush { type_: nothing, array: read(result!), value: outcome } }) }
    "reduce" -> { inner.push(Assign { target: read(result!), value: outcome }) }
    "filter" -> { inner.push(If { clauses: [Clause { value: outcome }], then_: [Evaluate { value: ArrayPush { type_: nothing, array: read(result!), value: read(item) } }], else_: [] }) }
    "find" -> {
      found := convert(body, read(item), optional(element), call.span)
      inner.push(If { clauses: [Clause { value: outcome }], then_: [Assign { target: read(result!), value: found }, stop], else_: [] })
    }
    "findIndex" -> { inner.push(If { clauses: [Clause { value: outcome }], then_: [Assign { target: read(result!), value: read(position!) }, stop], else_: [] }) }
    "some" -> { inner.push(If { clauses: [Clause { value: outcome }], then_: [Assign { target: read(result!), value: ScalarLiteral { type_: bool_, text: "true" } }, stop], else_: [] }) }
    _ -> { inner.push(If { clauses: [Clause { value: outcome }], then_: [], else_: [Assign { target: read(result!), value: ScalarLiteral { type_: bool_, text: "false" } }, stop] }) }
  }
  if index := position { inner.push(Update { target: read(index), operator: "+", value: number("1"), type_: int_, line: 0 }) }
  steps.push(ForArray { id, local: item, array: read(source), body: inner, then_: [] })
  if outcome_ := result { return BlockValue { type_: outcome_.type_, steps, value: read(outcome_) } }
  return BlockValue { type_: nothing, steps, value: NoneValue { type_: nothing } }
}

// Sets are maps without values, and share most methods.
export function mapCall(body: Body, object: Node, name: string, call: CallExpression): Node {
  type_ := object.type_
  key := type_.args[0]
  isSet := type_.kind == .Set
  nothing := simple(.None)
  if type_.readonly_ && CHANGES_MAP.contains(name) { return body.bad(call.span, "\"${name}\" needs a mutable ${if isSet then "set" else "map"}") }
  same := (readonly_: bool): Type => if isSet then setOf(key, readonly_) else mapOf(key, type_.args[1], readonly_)
  keyName := if isSet then "value" else "key"
  if name == "has" || name == "delete" || name == "add" && isSet || name == "get" && !isSet {
    args := builtinArguments(body, [keyName], [key], 1, call, name)
    action: MapAction := case name { "has" -> .Has, "get" -> .Get, "delete" -> .Delete, _ -> .Set }
    result := case name { "has" -> simple(.Bool), "get" -> resultOf(type_.args[type_.args.length - 1], simple(.String)), _ -> nothing }
    return MapCall { type_: result, action, map: object, args }
  }
  if name == "set" && !isSet {
    args := builtinArguments(body, ["key", "value"], [key, type_.args[1]], 2, call, name)
    return MapCall { type_: nothing, action: .Set, map: object, args }
  }
  if !["keys", "values", "clear", "drainToReadonly", "cloneReadonly", "cloneMutable"].contains(name) || name == "keys" && isSet {
    return body.bad(call.span, "${typeName(type_)} has no method \"${name}\"")
  }
  _ := builtinArguments(body, [], [], 0, call, name)
  if name == "keys" && !isSet || name == "values" && isSet { return RuntimeCall { type_: arrayOf(key, false), name: "inca_map_keys", args: [object] } }
  if name == "values" { return RuntimeCall { type_: arrayOf(type_.args[1], false), name: "inca_map_values", args: [object] } }
  if name == "clear" { return RuntimeCall { type_: nothing, name: "inca_map_clear", args: [object] } }
  if name == "drainToReadonly" { return RuntimeCall { type_: same(true), name: "inca_map_drain", args: [object] } }
  return RuntimeCall { type_: same(name == "cloneReadonly"), name: "inca_map_clone", args: [object] }
}

class Items { type_: Type; nodes: Node[] }

// Checks values that share one type: the given one, or one they agree on.
function sharedType(body: Body, values: Expression[], hint: Type | none, span: SourceSpan): Items | none {
  known: Type | none := if type_ := hint && !type_.isUnknown() then type_ else none
  let nodes: Node[] = []
  let common = simple(.Never)
  for value of values {
    node := check(body, value, known)
    if known == none { common = joined(body, common, node.type_, value.span) }
    nodes.push(node)
  }
  type_ := known ?? common
  if type_.isUnknown() { return none }
  if type_.kind == .Never { _ := body.unclear(hint, span, "Cannot tell what an empty collection holds; add a type annotation"); return none }
  if type_.kind == .None { body.error(span, "A collection cannot hold only \"none\"; add a type annotation"); return none }
  for index of 0..<nodes.length { nodes[index] = convert(body, nodes[index], type_, values[index].span) }
  return Items { type_, nodes }
}

export function checkArray(body: Body, literal: ArrayLiteral, expected: Type | none): Node {
  let hint: Type | none = none
  let readonly_ = literal.readonly_
  if type_ := expected && (type_.kind == .Array || type_.kind == .Set) { hint = type_.args[0]; readonly_ = type_.readonly_ }
  if type_ := expected && type_.isUnknown() { hint = type_ }
  items := sharedType(body, literal.elements, hint, literal.span) else { return body.unknown() }
  if type_ := expected && type_.kind == .Set { return finishMap(body, setOf(items.type_, readonly_), hint, items.nodes, [], literal.span) }
  return ArrayValue { type_: arrayOf(items.type_, readonly_), elements: items.nodes }
}

export function checkMapLiteral(body: Body, literal: ObjectLiteral, expected: Type | none): Node {
  if literal.spread != none { return body.unsupported(literal.span, "Spread is") }
  let keyHint: Type | none = none
  let valueHint: Type | none = none
  let readonly_ = false
  if type_ := expected && type_.kind == .Map { keyHint = type_.args[0]; valueHint = type_.args[1]; readonly_ = type_.readonly_ }
  let keys: Expression[] = []
  let values: Expression[] = []
  for property of literal.properties {
    keys.push(property.key ?? StringLiteral { kind: "string-literal", value: property.name, parts: [property.name], interpolations: [], span: property.span })
    values.push(propertyValue(property))
  }
  keyItems := sharedType(body, keys, keyHint, literal.span) else { return body.unknown() }
  valueItems := sharedType(body, values, valueHint, literal.span) else { return body.unknown() }
  return finishMap(body, mapOf(keyItems.type_, valueItems.type_, readonly_), keyHint, keyItems.nodes, valueItems.nodes, literal.span)
}

function finishMap(body: Body, type_: Type, hint: Type | none, keys: Node[], values: Node[], span: SourceSpan): Node {
  // Annotated types were already checked; an inferred one was not.
  inferred := hint == none || hint!.isUnknown()
  body.program.defer((): none => {
    if inferred && !body.program.hashable(type_.args[0]) { body.error(span, "${typeName(type_.args[0])} cannot be a ${if type_.kind == .Map then "map key" else "set element"}") }
  })
  return MapValue { type_, keys, values }
}
