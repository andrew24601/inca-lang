// Lambdas, functions used as values, and calls to values.

import { Block, CallExpression, Expression, LambdaExpression, SourceSpan } from "../syntax/ast"
import { checkBlock, checkExpressionStatement } from "./check"
import { check, checkAs, matchArguments } from "./expressions"
import { genericReference } from "./generics"
import { FunctionInfo } from "./program"
import { Body } from "./scope"
import { Capture, Evaluate, LambdaNode, Local, LocalValue, Node, ProgramCall, Return, Step, ValueCall } from "./tree"
import { Type, functionOf, hasUnknown, simple, typeName } from "./types"

readonly PROMISE = "@std/prelude:Promise<"

export function checkLambda(body: Body, lambda: LambdaExpression, signature: Type | none): Node {
  inner := Body {
    program: body.program, module: body.module, class_: body.class_, hasThis: body.hasThis, result: simple(.Unknown), scopes: [{}],
    bindings: body.bindings, outer: body,
  }
  let params: Local[] = []
  let names: string[] = []
  if type_ := signature {
    count := type_.args.length - 1
    names = type_.names
    let written: (int | none)[] = []
    for _ of 0..<count { written.push(none) }
    // Names bind by name when all of them are the signature's, else by position.
    byName := lambda.params.every((param): bool => names.contains(param.name))
    if lambda.params.length > count { return body.bad(lambda.span, "Expected at most ${count} parameters, got ${lambda.params.length}") }
    for index of 0..<lambda.params.length {
      param := lambda.params[index]
      own := names.indexOf(param.name)
      if !byName && own >= 0 && own != index { return body.bad(param.span, "\"${param.name}\" is out of position") }
      at := if byName then own else index
      if written[at] != none { return body.bad(param.span, "\"${param.name}\" is given twice") }
      written[at] = index
    }
    for index of 0..<count {
      if at := written[index] {
        param := lambda.params[at]
        given := if annotation := param.type_ then body.resolve(annotation) else type_.args[index]
        params.push(inner.define(param.name, given, false, param.span, true))
      } else if lambda.parameterless && index < names.length { params.push(inner.define(names[index], type_.args[index], false, lambda.span, true)) }
      else { params.push(inner.define("_", type_.args[index], false, lambda.span, true)) }
    }
  } else {
    for param of lambda.params {
      annotation := param.type_ else { return body.bad(param.span, "Cannot tell the type of \"${param.name}\"; add a type annotation") }
      params.push(inner.define(param.name, body.resolve(annotation), false, param.span, true))
      names.push(param.name)
    }
  }
  for param of params { if param.type_.isUnknown() { return body.bad(lambda.span, "Cannot tell the type of \"${param.name}\"; add a type annotation") } }

  if annotation := lambda.returnType { inner.result = body.resolve(annotation) }
  else if type_ := signature && !hasUnknown(type_.result()) { inner.result = type_.result() }
  else { inner.inferring = true }
  if lambda.trailing && !inner.inferring && inner.result.kind != .None { return body.bad(lambda.span, "A trailing lambda cannot return a value; pass it as an argument") }

  let steps: Step[] = []
  case lambda.body {
    block: Block -> {
      completes := checkBlock(inner, block, steps)
      if inner.inferring { inner.result = simple(.None) }
      else if completes && inner.result.kind != .None && !inner.result.isUnknown() { inner.error(lambda.span, "This lambda can end without returning a value") }
    }
    expression: Expression -> {
      if !inner.inferring && inner.result.kind == .None { _ := checkExpressionStatement(inner, expression, steps) }
      else {
      value := if inner.inferring then check(inner, expression, none) else checkAs(inner, expression, inner.result)
      if inner.inferring { inner.result = if value.type_.kind == .Never then simple(.None) else value.type_ }
      if inner.result.kind == .None { steps.push(Evaluate { value }) } else { steps.push(Return { value }) }
      }
    }
  }
  if inner.result.isUnknown() { return body.unknown() }
  wanted := signature?.isIsolated() ?? false
  return LambdaNode {
    type_: functionOf(params.map<Type>((param): Type => param.type_), inner.result, names, wanted), params, isolated_: if wanted then lambda.span else none,
    captures: inner.captures.map<Capture>((local): Capture => Capture { local }),
    this_: if inner.usesThis then body.class_!.type_ else none, body: steps,
  }
}

// A named function or method without a call. The receiver is evaluated now.
export function functionValue(body: Body, given: FunctionInfo, receiver: Node | none, expected: Type | none, span: SourceSpan): Node {
  let function_ = given
  if given.generic {
    type_ := expected else { return body.bad(span, "Cannot tell the type arguments of \"${given.name}\" here") }
    instance := genericReference(body, given, type_, span) else { return body.bad(span, "Cannot tell the type arguments of \"${given.name}\" here") }
    function_ = instance
  }
  let captures: Capture[] = []
  let target: Node | none = none
  if value := receiver {
    local := body.hidden(value.type_)
    captures.push(Capture { local, value })
    target = LocalValue { type_: local.type_, local }
  }
  let params: Local[] = []
  let args: (Node | none)[] = []
  for param of function_.params {
    local := body.hidden(param.type_)
    params.push(local)
    args.push(LocalValue { type_: local.type_, local })
  }
  call := ProgramCall { type_: function_.result, key: function_.key, receiver: target, args, line: span.start.line }
  let step: Step = Return { value: call }
  if function_.result.kind == .None || function_.result.kind == .Never { step = Evaluate { value: call } }
  wanted := expected?.isIsolated() ?? false
  return LambdaNode {
    type_: functionOf(params.map<Type>((param): Type => param.type_), function_.result, function_.params.map((param): string => param.name), wanted),
    isolated_: if wanted then span else none,
    params, captures, this_: none, body: [step],
  }
}

// The function that an `async` block becomes.
export function asyncBlock(body: Body, block: Block, expected: Type | none): Node {
  inner := Body {
    program: body.program, module: body.module, class_: body.class_, hasThis: body.hasThis, result: simple(.Unknown), scopes: [{}],
    bindings: body.bindings, outer: body, inferring: true, asyncBlock: true,
  }
  if type_ := expected && type_.key.startsWith(PROMISE) && class_ := body.program.classes.get(type_.key) {
    inner.result = class_.args[0]
    inner.inferring = false
  }
  let steps: Step[] = []
  completes := checkBlock(inner, block, steps)
  // Without any "yield", the promise only tells that the work is over.
  if inner.inferring { inner.result = simple(if completes then .None else .Never) }
  else if completes && inner.result.kind != .None && !inner.result.isUnknown() { return body.bad(block.span, "This async block can end without yielding a value") }
  if inner.result.isUnknown() { return body.unknown() }
  return LambdaNode {
    type_: functionOf([], inner.result, []), params: [], captures: inner.captures.map<Capture>((local): Capture => Capture { local }),
    this_: if inner.usesThis then body.class_!.type_ else none, body: steps,
  }
}

// A function that makes a call whose receiver and arguments are worked out now.
// What was omitted is left to the call.
export function laterCall(body: Body, call: ProgramCall): Node {
  let captures: Capture[] = []
  held := (value: Node | none): Node | none => {
    given := value else { return none }
    local := body.hidden(given.type_)
    captures.push(Capture { local, value: given })
    return LocalValue { type_: local.type_, local }
  }
  receiver := held(call.receiver)
  args := call.args.map<Node | none>((argument): Node | none => held(argument))
  later := ProgramCall { type_: call.type_, key: call.key, receiver, args, line: call.line }
  let step: Step = Return { value: later }
  if call.type_.kind == .None || call.type_.kind == .Never { step = Evaluate { value: later } }
  return LambdaNode { type_: functionOf([], call.type_, []), params: [], captures, this_: none, body: [step] }
}

export function callValue(body: Body, callee: Node, call: CallExpression): Node {
  type_ := callee.type_
  if type_.isUnknown() { return callee }
  if type_.kind != .Function { return body.bad(call.span, "${typeName(type_)} cannot be called") }
  let names: string[] = []
  for index of 0..<type_.args.length - 1 { names.push(if index < type_.names.length then type_.names[index] else "${index}") }
  values := matchArguments(body, names.cloneReadonly(), call.args, call.span, "function")
  let args: Node[] = []
  for index of 0..<names.length {
    value := values[index] else { return body.bad(call.span, "This call needs an argument for \"${names[index]}\"") }
    args.push(checkAs(body, value, type_.args[index]))
  }
  return ValueCall { type_: type_.result(), callee, args }
}
