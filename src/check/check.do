// Statement checking, and the entry point that checks a whole program.

import {
  AssignmentExpression, Block, BoolLiteral, BreakStatement, CaseStatement, ConstDeclaration, ContinueStatement, Expression,
  ExpressionStatement, ForOfStatement, ForStatement, IfStatement, ImmutableBinding, IndexExpression,
  LetDeclaration, MemberExpression, ReadonlyDeclaration, ReturnStatement, SourceSpan, Statement, TryStatement,
  TypeAnnotation, WhileStatement, Identifier,
} from "../syntax/ast"
import { hasErrorDiagnostics } from "../syntax/diagnostics"
import { check, checkAs, checkCondition, convert, globalType, operation, Patterns } from "./expressions"
import { ClassInfo, EnumInfo, FunctionInfo, GlobalInfo, Module, Program, checkStructContainment } from "./program"
import { checkInitializers } from "./initializers"
import { Body, LoopScope } from "./scope"
import {
  Assign, CaseArmStep, CaseStep, CheckedDefault, CheckedFunction, CheckedGlobal, CheckedModule, Clause,
  Declare, Evaluate, FieldValue, ForArray, ForRange, GlobalValue, Group, Guard, If, IndexValue, Leave, Local, LocalValue,
  MakeResult, Node, NoneValue, Return, Step, Update, While,
} from "./tree"
import { Type, presentType, simple, typeName } from "./types"

export function checkProgram(program: Program): CheckedModule[] {
  checkStructContainment(program)
  let modules: CheckedModule[] = []
  for module of program.modules { modules.push(checkModule(program, module)) }
  checkInitializers(program, modules)
  if entry := program.entry { checkMain(program, entry) }
  return modules
}

export function succeeded(program: Program): bool => !hasErrorDiagnostics(program.diagnostics)

function checkMain(program: Program, entry: Module): none {
  main := program.functions.get("${entry.path}:main") else {
    program.error(entry, entry.syntax.span, "The entry module needs a main() function")
    return
  }
  span := main.declaration.span
  if main.result.kind != .None && main.result.kind != .Int { program.error(entry, span, "main() must return none or int") }
  if main.params.length > 1 || (main.params.length == 1 && main.params[0].type_.key != "[String]") {
    program.error(entry, span, "main() may only take \"arguments: string[]\"")
  }
}

function checkModule(program: Program, module: Module): CheckedModule {
  checked := CheckedModule { path: module.path, file: module.file }
  for _, entity of module.own {
    case entity {
      function_: FunctionInfo -> { checkFunction(program, function_, checked) }
      class_: ClassInfo -> {
        checked.types.push(class_.type_)
        let defaults: CheckedDefault[] = []
        for field of class_.fields {
          if value := field.default_ {
            defaults.push(CheckedDefault { name: field.name, type_: field.type_, value: checkAs(plainBody(program, module), value, field.type_) })
          }
        }
        checked.fieldDefaults.set(class_.type_.key, defaults)
        for method of class_.methods { checkFunction(program, method, checked) }
      }
      enum_: EnumInfo -> { checked.types.push(enum_.type_) }
      global: GlobalInfo -> {
        body := plainBody(program, module)
        type_ := globalType(body, global)
        if type_.kind == .None || type_.kind == .Never || type_.kind == .Range { program.error(module, global.span, "A module value cannot have this type") }
        value := checkAs(body, global.value, type_)
        checked.globals.push(CheckedGlobal { key: global.key, type_, value })
      }
      _ -> { }
    }
  }
  return checked
}

function plainBody(program: Program, module: Module): Body => Body { program, module, result: simple(.None), scopes: [{}] }

function checkFunction(program: Program, function_: FunctionInfo, checked: CheckedModule): none {
  declaration := function_.declaration
  module := function_.module
  isMethod := function_.owner != none && !function_.static_
  body := Body { program, module, class_: function_.owner, hasThis: isMethod, result: function_.result, scopes: [{}] }
  let params: Local[] = []
  let defaults: CheckedDefault[] = []
  for index of 0..<function_.params.length {
    param := function_.params[index]
    params.push(body.define(param.name, param.type_, false, declaration.params[index].span, true))
    if value := param.default_ {
      defaults.push(CheckedDefault { name: "${index}", type_: param.type_, value: checkAs(plainBody(program, module), value, param.type_) })
    }
  }
  checked.paramDefaults.set(function_.key, defaults)
  let steps: Step[] = []
  case declaration.body {
    block: Block -> {
      completes := checkBlock(body, block, steps)
      if completes && function_.result.kind != .None && !function_.result.isUnknown() {
        body.error(declaration.span, if function_.result.kind == .Never then "\"${declaration.name}\" must never return" else "\"${declaration.name}\" can end without returning a value")
      }
    }
    expression: Expression -> {
      if function_.result.kind == .None {
        value := check(body, expression)
        rejectUnusedResult(body, value, expression.span)
        steps.push(Evaluate { value })
      } else { steps.push(Return { value: checkAs(body, expression, function_.result) }) }
    }
  }
  checked.functions.push(CheckedFunction {
    key: function_.key, self: if isMethod then function_.owner!.type_ else none, params, result: function_.result, body: steps,
  })
}

// Each statement checker returns whether execution can continue past it.
function checkBlock(body: Body, block: Block, steps: Step[]): bool {
  body.open()
  let completes = true
  for statement of block.statements {
    // Code after a return is allowed, and still checked.
    if !checkStatement(body, statement, steps) { completes = false }
  }
  body.close()
  return completes
}

function blockSteps(body: Body, block: Block): BlockResult {
  let steps: Step[] = []
  completes := checkBlock(body, block, steps)
  return BlockResult { steps, completes }
}

class BlockResult { steps: Step[]; completes: bool }

function checkStatement(body: Body, statement: Statement, steps: Step[]): bool {
  case statement {
    value: ReadonlyDeclaration -> { return declareLocal(body, value.name, value.type_, value.value, false, value.span, steps) }
    value: ConstDeclaration -> { return declareLocal(body, value.name, value.type_, value.value, false, value.span, steps) }
    value: LetDeclaration -> { return declareLocal(body, value.name, value.type_, value.value, true, value.span, steps) }
    value: ImmutableBinding -> {
      if else_ := value.else_ { return checkGuard(body, value, else_, steps) }
      return declareLocal(body, value.name, value.type_, value.value, false, value.span, steps)
    }
    expression: ExpressionStatement -> { return checkExpressionStatement(body, expression.expression, steps) }
    block: Block -> {
      inner := blockSteps(body, block)
      steps.push(Group { body: inner.steps })
      return inner.completes
    }
    if_: IfStatement -> { return checkIf(body, if_, 0, steps) }
    case_: CaseStatement -> { return checkCase(body, case_, steps) }
    while_: WhileStatement -> { return checkWhile(body, while_, steps) }
    for_: ForStatement -> { return checkFor(body, for_, steps) }
    for_: ForOfStatement -> { return checkForOf(body, for_, steps) }
    return_: ReturnStatement -> {
      expected := body.result
      if syntax := return_.value {
        if expected.kind == .Never { body.error(return_.span, "A function returning never cannot return") }
        value := checkAs(body, syntax, expected)
        steps.push(Return { value })
      } else {
        if expected.kind != .None { body.error(return_.span, "Expected a ${typeName(expected)} to return") }
        steps.push(Return { value: none })
      }
      return false
    }
    leave: BreakStatement -> { return checkLeave(body, leave.label, false, leave.span, steps) }
    leave: ContinueStatement -> { return checkLeave(body, leave.label, true, leave.span, steps) }
    try_: TryStatement -> { return checkTry(body, try_, steps) }
    _ -> {
      _ := body.unsupported(statement.span, "This statement (${statement.kind}) is")
      return true
    }
  }
}

function declareLocal(
  body: Body, name: string, annotation: TypeAnnotation | none, syntax: Expression, mutable: bool, span: SourceSpan, steps: Step[],
): bool {
  // Checked before the name exists, so `x := x` means an outer x.
  let value: Node = NoneValue { type_: simple(.None) }
  if type_ := annotation { value = checkAs(body, syntax, body.program.resolveType(type_, body.module)) }
  else { value = check(body, syntax) }
  if name == "_" { steps.push(Evaluate { value }); return value.type_.kind != .Never }
  type_ := if given := annotation then body.program.resolveType(given, body.module) else value.type_
  local := body.define(name, type_, mutable, span)
  steps.push(Declare { local, value })
  return value.type_.kind != .Never
}

function rejectUnusedResult(body: Body, value: Node, span: SourceSpan): none {
  if value.type_.kind == .Result { body.error(span, "This Result must be used; handle it, or discard it with \"_ :=\"") }
}

function checkExpressionStatement(body: Body, syntax: Expression, steps: Step[]): bool {
  if assignment := syntax as AssignmentExpression { checkAssignment(body, assignment, steps); return true }
  value := check(body, syntax)
  rejectUnusedResult(body, value, syntax.span)
  steps.push(Evaluate { value })
  return value.type_.kind != .Never
}

function checkAssignment(body: Body, assignment: AssignmentExpression, steps: Step[]): none {
  target := checkTarget(body, assignment.target)
  if target.type_.isUnknown() { return }
  if assignment.operator == "=" {
    steps.push(Assign { target, value: checkAs(body, assignment.value, target.type_) })
    return
  }
  operator := assignment.operator.substring(0, assignment.operator.length - 1)
  if operator == "??" {
    if !target.type_.canBeAbsent() { body.error(assignment.span, "\"??=\" needs a target that can be absent"); return }
    if target.type_.kind != .Optional { _ := body.unsupported(assignment.span, "\"??=\" on a Result is"); return }
    value := checkAs(body, assignment.value, target.type_)
    present := body.hidden(presentType(target.type_))
    steps.push(If { clauses: [Clause { value: target, binding: present }], then_: [], else_: [Assign { target, value }] })
    return
  }
  // Checking the combined operation gives the type to work at.
  arithmeticHint: Type | none := if target.type_.isNumeric() then target.type_ else none
  value := check(body, assignment.value, arithmeticHint)
  combined := operation(body, operator, target, value, assignment.span)
  if combined.type_.isUnknown() { return }
  narrows := target.type_.isNumeric() && combined.type_.isNumeric()
  if !narrows && !combined.type_.is_(target.type_) { _ := body.mismatch(assignment.span, combined.type_, target.type_); return }
  if narrows && !combined.type_.is_(target.type_) && !(target.type_.kind == .Byte && combined.type_.kind == .Int) {
    _ := body.mismatch(assignment.span, combined.type_, target.type_)
    return
  }
  steps.push(Update { target, operator, value, type_: combined.type_, line: assignment.span.start.line })
}

function checkTarget(body: Body, syntax: Expression): Node {
  case syntax {
    _: Identifier | IndexExpression -> { }
    member: MemberExpression -> { if member.optional || member.shortCircuit { return body.bad(member.span, "Cannot assign through \"?.\"") } }
    _ -> { return body.bad(syntax.span, "This cannot be assigned to") }
  }
  target := check(body, syntax)
  case target {
    value: LocalValue -> { if !value.local.mutable { return body.bad(syntax.span, "\"${value.local.name}\" cannot be reassigned; declare it with \"let\"") } }
    value: GlobalValue -> {
      for _, entity of body.module.visible {
        if global := entity as GlobalInfo && global.key == value.key && !global.mutable { return body.bad(syntax.span, "This module value cannot be reassigned") }
      }
    }
    value: FieldValue -> {
      field := body.program.classes.get(value.owner.key)!.field(value.name)!
      if !field.mutable { return body.bad(syntax.span, "Field \"${field.name}\" cannot be reassigned; declare it with \"let\"") }
    }
    value: IndexValue -> { if value.object.type_.readonly_ { return body.bad(syntax.span, "A readonly array cannot be changed") } }
    _ -> { if !target.type_.isUnknown() { return body.bad(syntax.span, "This cannot be assigned to") } }
  }
  return target
}

function checkIf(body: Body, if_: IfStatement, branch: int, steps: Step[]): bool {
  condition := if branch == 0 then if_.condition else if_.elseIfs[branch - 1].condition
  block := if branch == 0 then if_.body else if_.elseIfs[branch - 1].body
  body.open()
  clauses := checkCondition(body, condition)
  then_ := blockSteps(body, block)
  body.close()
  let else_: Step[] = []
  let elseCompletes = true
  let failure: Local | none = none
  if branch < if_.elseIfs.length {
    elseCompletes = checkIf(body, if_, branch + 1, else_)
  } else if last := if_.else_ {
    body.open()
    if name := if_.elseFailureName {
      subject := clauses[clauses.length - 1].value.type_
      if clauses.length != 1 || subject.kind != .Result || subject.args[1].kind == .None || subject.args[0].canBeAbsent() {
        body.error(last.span, "\"else ${name}\" needs a condition that is a single Result binding")
      } else { failure = body.define(name, subject.args[1], false, last.span) }
    }
    elseCompletes = checkBlock(body, last, else_)
    body.close()
  }
  steps.push(If { clauses, then_: then_.steps, else_, failure })
  return then_.completes || elseCompletes
}

function checkGuard(body: Body, binding: ImmutableBinding, else_: Block, steps: Step[]): bool {
  value := check(body, binding.value)
  if value.type_.isUnknown() { _ := body.define(binding.name, value.type_, false, binding.span); return true }
  if !value.type_.canBeAbsent() { body.error(binding.span, "\"else\" needs a value that can be absent, got ${typeName(value.type_)}") }
  body.open()
  let failure: Local | none = none
  if name := binding.failureName {
    if value.type_.kind != .Result || value.type_.args[1].kind == .None { body.error(else_.span, "There is no error to bind as \"${name}\"") }
    else {
      // A `none` success also reaches the else block, without an error.
      error := value.type_.args[1]
      if value.type_.args[0].canBeAbsent() { _ := body.unsupported(else_.span, "Binding the error of a Result that can also be none is") }
      failure = body.define(name, error, false, else_.span)
    }
  }
  inner := blockSteps(body, else_)
  body.close()
  if inner.completes { body.error(else_.span, "The else block must leave the enclosing scope") }
  steps.push(bindPresent(body, value, binding.name, binding.type_, failure, inner.steps, binding.span))
  return true
}

function bindPresent(
  body: Body, value: Node, name: string, annotation: TypeAnnotation | none, failure: Local | none, else_: Step[], span: SourceSpan,
): Step {
  present := presentType(value.type_)
  if type_ := annotation {
    wanted := body.program.resolveType(type_, body.module)
    if !wanted.is_(present) { _ := body.mismatch(span, present, wanted) }
  }
  binding: Local | none := if name == "_" then none else body.define(name, present, false, span)
  return Guard { value, binding, failure, else_ }
}

// `try` is a guard whose else block returns the failure.
function checkTry(body: Body, try_: TryStatement, steps: Step[]): bool {
  let name = "_"
  let annotation: TypeAnnotation | none = none
  let syntax: Expression | none = none
  case try_.binding {
    value: ImmutableBinding -> { name = value.name; annotation = value.type_; syntax = value.value }
    value: ReadonlyDeclaration -> { name = value.name; annotation = value.type_; syntax = value.value }
    value: ExpressionStatement -> { syntax = value.expression }
    _ -> { _ := body.unsupported(try_.span, "This form of \"try\" is"); return true }
  }
  expression := syntax!
  if _ := expression as AssignmentExpression { _ := body.unsupported(try_.span, "\"try\" with an assignment is"); return true }
  value := check(body, expression)
  if value.type_.isUnknown() { if name != "_" { _ := body.define(name, value.type_, false, try_.span) }; return true }
  if value.type_.kind != .Result { body.error(try_.span, "\"try\" needs a Result, got ${typeName(value.type_)}"); return true }
  if body.result.kind != .Result { body.error(try_.span, "\"try\" needs the function to return a Result"); return true }
  if value.type_.args[0].canBeAbsent() { _ := body.unsupported(try_.span, "\"try\" on a Result that can also be none is"); return true }
  error := value.type_.args[1]
  target := body.result.args[1]
  let failure: Local | none = none
  let payload: Node | none = none
  if error.kind != .None {
    local := body.hidden(error)
    failure = local
    payload = convert(body, LocalValue { type_: error, local }, target, try_.span)
  } else if target.kind != .None { _ := body.mismatch(try_.span, error, target) }
  else_: Step[] := [Return { value: MakeResult { type_: body.result, ok: false, value: payload } }]
  if value.type_.args[0].kind == .None && name != "_" { body.error(try_.span, "This Result holds no value to bind") }
  steps.push(bindPresent(body, value, name, annotation, failure, else_, try_.span))
  return true
}

function checkCase(body: Body, case_: CaseStatement, steps: Step[]): bool {
  subject := check(body, case_.subject)
  local := body.hidden(subject.type_)
  patterns := Patterns { body, local }
  let arms: CaseArmStep[] = []
  let completes = false
  for arm of case_.arms {
    body.open()
    matched := patterns.arm(arm.patterns)
    let inner: Step[] = []
    case arm.body {
      block: Block -> { if checkBlock(body, block, inner) { completes = true } }
      expression: Expression -> { if checkExpressionStatement(body, expression, inner) { completes = true } }
    }
    body.close()
    arms.push(CaseArmStep { tests: matched.tests, binding: matched.binding, body: inner })
  }
  patterns.requireAll(case_.span)
  steps.push(CaseStep { subject, local, arms })
  return completes
}

// ---- Loops -----------------------------------------------------------------

class LoopResult { id: int; steps: Step[]; then_: Step[] }

function checkLoopBody(body: Body, block: Block, then_: Block | none, label: string | none): LoopResult {
  id := body.freshId()
  body.loops.push(LoopScope { id, label })
  let steps: Step[] = []
  _ := checkBlock(body, block, steps)
  _ := body.loops.pop()
  let after: Step[] = []
  if last := then_ { _ := checkBlock(body, last, after) }
  return LoopResult { id, steps, then_: after }
}

function checkWhile(body: Body, while_: WhileStatement, steps: Step[]): bool {
  body.open()
  clauses := checkCondition(body, while_.condition)
  loop := checkLoopBody(body, while_.body, while_.then_, while_.label)
  body.close()
  steps.push(While { id: loop.id, clauses, body: loop.steps, update: [], then_: loop.then_ })
  // `while true` ends only through a break.
  return !isTrue(while_.condition) || leaves(loop.steps, loop.id)
}

function isTrue(condition: Expression): bool {
  if literal := condition as BoolLiteral { return literal.value }
  return false
}

// Whether any step breaks out of the given loop.
function leaves(steps: Step[], loop: int): bool {
  for step of steps {
    found := case step {
      leave: Leave -> leave.loop == loop && !leave.again
      if_: If -> leaves(if_.then_, loop) || leaves(if_.else_, loop)
      guard: Guard -> leaves(guard.else_, loop)
      case_: CaseStep -> case_.arms.some(=> leaves(it.body, loop))
      while_: While -> leaves(while_.body, loop) || leaves(while_.then_, loop)
      for_: ForRange -> leaves(for_.body, loop) || leaves(for_.then_, loop)
      for_: ForArray -> leaves(for_.body, loop) || leaves(for_.then_, loop)
      group: Group -> leaves(group.body, loop)
      _ -> false
    }
    if found { return true }
  }
  return false
}

function checkFor(body: Body, for_: ForStatement, steps: Step[]): bool {
  body.open()
  let outer: Step[] = []
  for item of for_.init { _ := checkStatement(body, item, outer) }
  clauses: Clause[] := if condition := for_.condition then [Clause { value: checkAs(body, condition, simple(.Bool)) }] else []
  let update: Step[] = []
  for item of for_.update { _ := checkExpressionStatement(body, item, update) }
  loop := checkLoopBody(body, for_.body, for_.then_, for_.label)
  body.close()
  outer.push(While { id: loop.id, clauses, body: loop.steps, update, then_: loop.then_ })
  steps.push(Group { body: outer })
  return for_.condition != none || leaves(loop.steps, loop.id)
}

function checkForOf(body: Body, for_: ForOfStatement, steps: Step[]): bool {
  iterable := check(body, for_.iterable)
  type_ := iterable.type_
  if for_.bindings.length != 1 { _ := body.unsupported(for_.span, "Several loop variables are"); return true }
  name := for_.bindings[0]
  body.open()
  if type_.kind == .Array {
    local := body.define(name, type_.args[0], false, for_.span)
    loop := checkLoopBody(body, for_.body, for_.then_, for_.label)
    steps.push(ForArray { id: loop.id, local, array: iterable, body: loop.steps, then_: loop.then_ })
  } else {
    if type_.kind != .Range && !type_.isUnknown() { body.error(for_.iterable.span, "Cannot loop over ${typeName(type_)}") }
    local := body.define(name, if type_.isUnknown() then type_ else simple(.Int), false, for_.span)
    loop := checkLoopBody(body, for_.body, for_.then_, for_.label)
    steps.push(ForRange { id: loop.id, local, range: iterable, body: loop.steps, then_: loop.then_ })
  }
  body.close()
  return true
}

function checkLeave(body: Body, label: string | none, again: bool, span: SourceSpan, steps: Step[]): bool {
  word := if again then "continue" else "break"
  let index = body.loops.length - 1
  if name := label {
    while index >= 0 && (body.loops[index].label ?? "") != name { index -= 1 }
    if index < 0 { body.error(span, "No enclosing loop is labelled \"${name}\""); return false }
  }
  if index < 0 { body.error(span, "\"${word}\" is only allowed in a loop"); return false }
  steps.push(Leave { loop: body.loops[index].id, again })
  return false
}
