// Statement checking, and the entry point that checks a whole program.

import {
  AssignmentExpression, Block, BoolLiteral, BreakStatement, CallExpression, CaseStatement, ConstDeclaration, ContinueStatement, Expression,
  ExpressionStatement, ForOfStatement, ForStatement, IfStatement, ImmutableBinding, IndexExpression,
  LetDeclaration, MemberExpression, ReadonlyDeclaration, ReturnStatement, SourceSpan, Statement, TryStatement,
  TypeAnnotation, WhileStatement, Identifier, ArrayLiteral, DestructuringStatement, FunctionDeclaration, LambdaExpression, NamedType,
  ObjectLiteral, WithStatement, YieldStatement,
} from "../syntax/ast"
import { hasErrorDiagnostics } from "../syntax/diagnostics"
import { checkLambda } from "./lambdas"
import { caseSubject, check, checkAs, checkCondition, convert, globalType, operation, Patterns, readable } from "./expressions"
import { Bindings, ClassInfo, EnumInfo, FunctionInfo, GlobalInfo, Module, Program, checkStructContainment, isCaller } from "./program"
import { effectsOf } from "./effects"
import { checkInitializers } from "./initializers"
import { checkIsolation } from "./isolation"
import { Body, LoopScope } from "./scope"
import { builtInBody, classesOf, dependsOnClasses } from "./serial"
import { Unit } from "./units"
import {
  Assign, BlockValue, ForMap, MapCall, ProgramCall, Recast, ThisValue, CaseArmStep, CaseStep, CheckedDefault, CheckedFunction, CheckedGlobal, CheckedModule, Clause,
  Declare, Evaluate, FieldValue, ForArray, ForRange, GlobalValue, Group, Guard, If, IndexValue, Leave, Local, LocalValue,
  IsAbsent, MakeResult, Node, NoneValue, PayloadValue, Return, Step, ToText, Update, While, Yield,
} from "./tree"
import { Kind, Type, aType, arrayOf, frozen, hasUnknown, isMixed, mapOf, optional, presentType, setOf, simple, typeName } from "./types"

export function checkProgram(program: Program): CheckedModule[] {
  session := Session { program, isCurrent: (unit) => false }
  session.checkAll()
  session.finish()
  return session.modules
}

// Checks a program one unit at a time, leaving out bodies of units whose
// earlier result still holds.
export class Session {
  program: Program
  // Asked once about each unit, before it would be checked. For a unit that is
  // current, also makes the instances it needs.
  isCurrent: (unit: Unit): bool
  // The saved effects of a unit that is current.
  savedEffects: (key: string): readonly string[] = (key) => []
  modules: CheckedModule[] = []
  private again: Map<string, (reused: bool): CheckedModule> = {}
  private at: Map<string, int> = {}
  private let classes: int = 0
  private let functions: int = 0
  private let deferred: int = 0

  // These refer to the program that holds them. A program that is not checked
  // to the end still has some.
  destructor { program.deferred = [] }

  checkAll(): none {
    // What is kept to check a unit again must not refer to this session.
    program := this.program
    checkStructContainment(program)
    // Any unit can depend on the type of a module value or static field, and
    // that can follow from the value.
    for _, global of program.globals { _ := globalType(plainBody(program, global.module, {}), global) }
    for module of program.modules {
      add(Unit { key: module.path, file: module.file }, (reused) => checkModule(program, module, reused))
    }
    checkInstances()
  }

  // Checking one instance can bring about others.
  private checkInstances(): none {
    while true {
      checkNewInstances()
      // What was generated for an interface must know all of its classes.
      let again_ = false
      for function_ of closed {
        now := classList(function_)
        if known.get(function_.key)! == now { continue }
        known.set(function_.key, now)
        modules[at.get(function_.key)!] = again.get(function_.key)!(false)
        again_ = true
      }
      if !again_ { return }
    }
  }

  private closed: FunctionInfo[] = []
  private known: Map<string, string> = {}

  private classList(function_: FunctionInfo): string {
    let text = ""
    for class_ of classesOf(program, function_.bindings.get("T")!) { text += class_.key + " " }
    return text
  }

  private checkNewInstances(): none {
    program := this.program
    while !program.runaway && (classes < program.classInstances.length || functions < program.functionInstances.length) {
      if classes < program.classInstances.length {
        class_ := program.classInstances[classes]
        classes += 1
        key := class_.type_.key
        file := if key.startsWith("tuple:") then "" else class_.module.file
        for global of class_.statics { _ := globalType(plainBody(program, global.module, class_.bindings), global) }
        add(Unit { key, file }, (reused) => {
          checked := CheckedModule { path: key, file: if file == "" then "/<tuple>" else file, instance: true, reused, unit: Unit { key, file } }
          within(program, checked, (): none => checkClass(program, class_, checked))
          return checked
        })
      } else {
        function_ := program.functionInstances[functions]
        functions += 1
        file := function_.module.file
        if dependsOnClasses(program, function_) { closed.push(function_); known.set(function_.key, classList(function_)) }
        add(Unit { key: function_.key, file }, (reused) => {
          checked := CheckedModule { path: function_.key, file, instance: true, native_: function_.declaration.native_, reused, unit: Unit { key: function_.key, file } }
          within(program, checked, (): none => {
            declared := function_.declaration
            if !reused && program.fits(declared.typeParams, declared.typeParamConstraints, function_.bindings, function_.module) { checkFunction(program, function_, checked) }
          })
          return checked
        })
      }
    }
  }

  private add(unit: Unit, check: (reused: bool): CheckedModule): none {
    again.set(unit.key, check)
    at.set(unit.key, modules.length)
    modules.push(check(isCurrent(unit)))
  }

  // Checks a unit after all. Returns whether that needed nothing new, so that
  // everything decided so far still holds.
  recheck(key: string): bool {
    classCount := program.classInstances.length
    functionCount := program.functionInstances.length
    interfaceCount := program.interfaces.size
    modules[at.get(key)!] = again.get(key)!(false)
    return classCount == program.classInstances.length && functionCount == program.functionInstances.length && interfaceCount == program.interfaces.size
  }

  // Checks that need the whole program. Can be repeated after `recheck`.
  finish(): none {
    // Not everything was declared.
    if program.runaway { return }
    checkStructContainment(program)
    while deferred < program.deferred.length {
      program.deferred[deferred]()
      deferred += 1
    }
    checkInitializers(program, modules)
    for module of modules {
      if module.effects == none { module.effects = if module.reused then savedEffects(module.path) else effectsOf(module).cloneReadonly() }
    }
    checkIsolation(program, modules)
    if entry := program.entry { checkMain(program, entry) }
  }
}

// Records what `check` asks as the unit's own questions, unless the unit is
// reused and has them on record.
function within(program: Program, checked: CheckedModule, check: (): none): none {
  paused := program.log.pause()
  if !checked.reused { program.log.resume(checked.unit) }
  check()
  program.log.resume(paused)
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

function checkModule(program: Program, module: Module, reused: bool): CheckedModule {
  checked := CheckedModule { path: module.path, file: module.file, reused, unit: Unit { key: module.path, file: module.file } }
  within(program, checked, (): none => checkEntities(program, module, checked))
  return checked
}

// Values and defaults are checked even in a reused module, because whether
// others may use them in their own values depends on what they contain.
function checkEntities(program: Program, module: Module, checked: CheckedModule): none {
  for _, entity of module.own {
    case entity {
      function_: FunctionInfo -> { if !function_.generic && !checked.reused { checkFunction(program, function_, checked) } }
      class_: ClassInfo -> { if !class_.generic { checkClass(program, class_, checked) } }
      enum_: EnumInfo -> { checked.types.push(enum_.type_) }
      global: GlobalInfo -> { checkGlobal(program, global, checked) }
      _ -> { }
    }
  }
}

function checkGlobal(program: Program, global: GlobalInfo, checked: CheckedModule): none {
  body := plainBody(program, global.module, {})
  type_ := globalType(body, global)
  if type_.kind == .None || type_.kind == .Never || type_.kind == .Range { program.error(global.module, global.span, "A module value cannot have this type") }
  value := checkAs(body, global.value, type_)
  checked.globals.push(CheckedGlobal { key: global.key, type_, value })
}

function checkClass(program: Program, class_: ClassInfo, checked: CheckedModule): none {
  module := class_.module
  checked.types.push(class_.type_)
  let defaults: CheckedDefault[] = []
  for field of class_.fields {
    if value := field.default_ && !isCaller(value) {
      defaults.push(CheckedDefault { name: field.name, type_: field.type_, value: checkAs(plainBody(program, module, class_.bindings), value, field.type_) })
    }
  }
  checked.fieldDefaults.set(class_.type_.key, defaults)
  for global of class_.statics { checkGlobal(program, global, checked) }
  if checked.reused { return }
  if class_.args.length > 0 && !program.fits(class_.declaration.typeParams, class_.declaration.typeParamConstraints, class_.bindings, module) { return }
  for method of class_.methods { if !method.generic { checkFunction(program, method, checked) } }
  if block := program.destructor_(class_) {
    if class_.type_.kind == .Struct { program.error(module, block.span, "A struct cannot have a destructor") }
    body := Body { program, module, class_, hasThis: true, result: simple(.None), scopes: [{}], bindings: class_.bindings }
    let steps: Step[] = []
    _ := checkBlock(body, block, steps)
    checked.destructors.set(class_.type_.key, steps)
  }
}

function plainBody(program: Program, module: Module, bindings: Bindings): Body => Body { program, module, result: simple(.None), scopes: [{}], bindings }

function checkFunction(program: Program, function_: FunctionInfo, checked: CheckedModule): none {
  // Its body is C.
  if function_.declaration.native_ { return }
  declaration := function_.declaration
  module := function_.module
  isMethod := function_.owner != none && !function_.static_
  name := if class_ := function_.owner then "${class_.name}.${function_.name}" else function_.name
  body := Body { program, module, name, class_: function_.owner, hasThis: isMethod, result: function_.result, scopes: [{}], bindings: function_.bindings }
  let params: Local[] = []
  let defaults: CheckedDefault[] = []
  for index of 0..<function_.params.length {
    param := function_.params[index]
    params.push(body.define(param.name, param.type_, false, declaration.params[index].span, true))
    if value := param.default_ && !isCaller(value) {
      defaults.push(CheckedDefault { name: "${index}", type_: param.type_, value: checkAs(plainBody(program, module, function_.bindings), value, param.type_) })
    }
  }
  checked.paramDefaults.set(function_.key, defaults)
  let steps: Step[] = []
  if generated := builtInBody(body, function_, params) {
    checked.functions.push(CheckedFunction { key: function_.key, self: none, params, result: function_.result, body: generated })
    return
  }
  case program.body(function_) {
    block: Block -> {
      completes := checkBlock(body, block, steps)
      if completes && function_.result.kind != .None && !function_.result.isUnknown() {
        body.error(declaration.span, if function_.result.kind == .Never then "\"${declaration.name}\" must never return" else "\"${declaration.name}\" can end without returning a value")
      }
    }
    expression: Expression -> {
      if function_.result.kind == .None {
        value := check(body, expression)
        // A call may be made for its effect, but anything else is meant as the result.
        isCall := case expression { _: CallExpression -> true, _ -> false }
        if declaration.returnType == none && !isCall && ![Kind.None, Kind.Never, Kind.Unknown].contains(value.type_.kind) {
          body.error(expression.span, "\"${declaration.name}\" gives ${aType(value.type_)}, but does not state its return type")
        }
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
export function checkBlock(body: Body, block: Block, steps: Step[]): bool {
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
    value: ReadonlyDeclaration -> { return declareLocal(body, value.name, value.type_, value.value, false, value.span, steps, true) }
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
    with_: WithStatement -> {
      body.open()
      let inner: Step[] = []
      for binding of with_.bindings { _ := declareLocal(body, binding.name, binding.type_, binding.value, false, binding.span, inner) }
      completes := checkBlock(body, with_.body, inner)
      body.close()
      steps.push(Group { body: inner })
      return completes
    }
    destructuring: DestructuringStatement -> { return checkDestructuring(body, destructuring, steps) }
    function_: FunctionDeclaration -> {
      if function_.typeParams.length > 0 || function_.params.some((param): bool => param.defaultValue != none) {
        _ := body.unsupported(function_.span, "Type parameters and defaults on nested functions are")
        return true
      }
      nothing := NamedType { kind: "named-type", name: "none", typeArgs: [], span: function_.span }
      lambda := LambdaExpression {
        kind: "lambda-expression", params: function_.params, returnType: function_.returnType ?? nothing, body: function_.body,
        parameterless: false, trailing: false, span: function_.span,
      }
      value := checkLambda(body, lambda, none)
      steps.push(Declare { local: body.define(function_.name, value.type_, false, function_.span), value })
      return true
    }
    yield_: YieldStatement -> {
      if body.yielding.length > 0 { checkYield(body, yield_, steps); return false }
      if !body.asyncBlock { body.error(yield_.span, "\"yield\" is only allowed in an async block, or a block that is a case value"); return false }
      checkReturn(body, yield_.value, yield_.span, steps)
      return false
    }
    return_: ReturnStatement -> {
      if body.yielding.length > 0 { body.error(return_.span, "A block that is a case value ends with \"yield\", not \"return\"") }
      else if body.asyncBlock { body.error(return_.span, "An async block ends with \"yield\", not \"return\"") }
      else { checkReturn(body, return_.value, return_.span, steps) }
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

function checkYield(body: Body, yield_: YieldStatement, steps: Step[]): none {
  scope := body.yielding[body.yielding.length - 1]
  value := check(body, yield_.value, scope.hint)
  if scope.hint == none && value.type_.kind != .Never { scope.hint = value.type_ }
  // `yieldBlock` converts the value once it knows them all.
  step := Yield { value }
  scope.yields.push(step)
  scope.spans.push(yield_.span)
  steps.push(step)
}

function checkReturn(body: Body, given: Expression | none, span: SourceSpan, steps: Step[]): none {
  if syntax := given && body.inferring {
    // The first return decides a lambda's result.
    value := check(body, syntax)
    body.result = value.type_
    body.inferring = false
    steps.push(Return { value })
    return
  }
  expected := body.result
  if syntax := given {
    if expected.kind == .Never { body.error(span, "A function returning never cannot return") }
    value := checkAs(body, syntax, expected)
    steps.push(Return { value })
    return
  }
  if expected.kind != .None { body.error(span, "Expected ${aType(expected)} to return") }
  steps.push(Return { value: none })
}

function declareLocal(
  body: Body, name: string, annotation: TypeAnnotation | none, syntax: Expression, mutable: bool, span: SourceSpan, steps: Step[], readonly_: bool = false,
): bool {
  // Checked before the name exists, so `x := x` means an outer x.
  let given: Type | none = if type_ := annotation then body.resolve(type_) else none
  if readonly_ {
    // A literal is made read-only. Anything else is seen through a read-only
    // view, which others may still change.
    literal := case syntax { _: ArrayLiteral | ObjectLiteral -> true, _ -> false }
    unknown := simple(.Unknown)
    if written := given && literal { given = frozen(written) }
    else if _ := syntax as ArrayLiteral { given = arrayOf(unknown, true) }
    else if _ := syntax as ObjectLiteral { given = mapOf(unknown, unknown, true) }
  }
  checked := if type_ := given then (if hasUnknown(type_) then check(body, syntax, type_) else checkAs(body, syntax, type_)) else check(body, syntax)
  viewed := if readonly_ then frozen(checked.type_) else checked.type_
  value: Node := if viewed.is_(checked.type_) || isMixed(presentType(viewed)) then checked else Recast { type_: viewed, value: checked }
  if readonly_ { if known := given && !hasUnknown(known) { given = value.type_ } }
  if name == "_" { steps.push(Evaluate { value }); return value.type_.kind != .Never }
  type_ := if known := given && !hasUnknown(known) then known else value.type_
  local := body.define(name, type_, mutable, span)
  steps.push(Declare { local, value })
  return value.type_.kind != .Never
}

function rejectUnusedResult(body: Body, value: Node, span: SourceSpan): none {
  if value.type_.kind == .Result { body.error(span, "This Result must be used; handle it, or discard it with \"_ :=\"") }
}

export function checkExpressionStatement(body: Body, syntax: Expression, steps: Step[]): bool {
  if assignment := syntax as AssignmentExpression { checkAssignment(body, assignment, steps); return true }
  value := check(body, syntax)
  rejectUnusedResult(body, value, syntax.span)
  steps.push(Evaluate { value })
  return value.type_.kind != .Never
}

function checkAssignment(body: Body, assignment: AssignmentExpression, steps: Step[]): none {
  target := checkTarget(body, assignment.target)
  if target.type_.isUnknown() { return }
  if call := target as ProgramCall { assignThroughInterface(body, call, assignment, steps); return }
  if assignment.operator == "=" {
    value := checkAs(body, assignment.value, target.type_)
    if index := target as IndexValue && index.object.type_.kind == .Map {
      steps.push(Evaluate { value: MapCall { type_: simple(.None), action: .Set, map: index.object, args: [index.index, value] } })
    } else { steps.push(Assign { target, value }) }
    return
  }
  operator := assignment.operator.substring(0, assignment.operator.length - 1)
  if operator == "??" {
    if !target.type_.canBeAbsent() { body.error(assignment.span, "\"??=\" needs a target that can be absent"); return }
    if target.type_.kind != .Optional { _ := body.unsupported(assignment.span, "\"??=\" on a Result is"); return }
    value := checkAs(body, assignment.value, target.type_)
    if target.type_.absentTwice() { _ := body.unsupported(assignment.span, "\"??=\" on nested absence is"); return }
    present := body.hidden(presentType(target.type_))
    steps.push(If { clauses: [Clause { value: target, binding: present }], then_: [], else_: [Assign { target, value }] })
    return
  }
  // Checking the combined operation gives the type to work at.
  arithmeticHint: Type | none := if target.type_.isNumeric() then target.type_ else none
  let value = check(body, assignment.value, arithmeticHint)
  if operator == "+" && target.type_.kind == .String && value.type_.kind == .Char { value = ToText { type_: simple(.String), value } }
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

// `shape.name = x`, where the class behind `shape` owns the field.
function assignThroughInterface(body: Body, target: ProgramCall, assignment: AssignmentExpression, steps: Step[]): none {
  setter := target.key.substring(0, target.key.length - 3) + "set"
  nothing := simple(.None)
  line := assignment.span.start.line
  if assignment.operator == "=" {
    value := checkAs(body, assignment.value, target.type_)
    steps.push(Evaluate { value: ProgramCall { type_: nothing, key: setter, receiver: target.receiver, args: [value], line } })
    return
  }
  // Evaluate the object once, then read, combine and write.
  object := body.hidden(target.receiver!.type_)
  held := LocalValue { type_: object.type_, local: object }
  read := ProgramCall { type_: target.type_, key: target.key, receiver: held, args: [], line }
  hint: Type | none := if target.type_.isNumeric() then target.type_ else none
  combined := operation(body, assignment.operator.substring(0, assignment.operator.length - 1), read, check(body, assignment.value, hint), assignment.span)
  value := convert(body, combined, target.type_, assignment.span)
  steps.push(Group { body: [
    Declare { local: object, value: target.receiver! },
    Evaluate { value: ProgramCall { type_: nothing, key: setter, receiver: held, args: [value], line } },
  ] })
}

// Whether assigning through the node reaches storage, not a temporary copy.
function isPlace(node: Node): bool => case node {
  _: LocalValue | GlobalValue | ThisValue | IndexValue -> true
  field: FieldValue -> field.owner.kind == .Class || isPlace(field.object)
  _ -> false
}

function checkTarget(body: Body, syntax: Expression): Node {
  case syntax {
    _: Identifier | IndexExpression -> { }
    member: MemberExpression -> { if member.optional || member.shortCircuit { return body.bad(member.span, "Cannot assign through \"?.\"") } }
    _ -> { return body.bad(syntax.span, "This cannot be assigned to") }
  }
  target := check(body, syntax)
  if target.type_.isUnknown() { return target }
  case target {
    value: LocalValue -> { if !value.local.mutable { return body.bad(syntax.span, "\"${value.local.name}\" cannot be reassigned; declare it with \"let\"") } }
    value: GlobalValue -> { if !body.program.globals.get(value.key)!.mutable { return body.bad(syntax.span, "This module value cannot be reassigned") } }
    value: ProgramCall -> {
      if !value.key.endsWith(".get") || value.receiver == none { return body.bad(syntax.span, "This cannot be assigned to") }
      parts := value.key.split(".")
      name := parts[parts.length - 2]
      field := body.program.interfaces.get(value.receiver!.type_.key)?.field(name) else { return body.bad(syntax.span, "This cannot be assigned to") }
      if !field.mutable { return body.bad(syntax.span, "Field \"${name}\" cannot be reassigned through this interface") }
    }
    value: FieldValue -> {
      field := body.program.classes.get(value.owner.key)!.field(value.name)!
      if !field.mutable { return body.bad(syntax.span, "Field \"${field.name}\" cannot be reassigned; declare it with \"let\"") }
      if !isPlace(value) { return body.bad(syntax.span, "This would change a temporary copy") }
    }
    value: IndexValue -> { if value.object.type_.readonly_ { return body.bad(syntax.span, "A readonly collection cannot be changed") } }
    _ -> { return body.bad(syntax.span, "This cannot be assigned to") }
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
      if clauses.length != 1 || subject.kind != .Result || subject.args[1].kind == .None || subject.absentTwice() {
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
  value := readable(body, check(body, binding.value))
  if value.type_.isUnknown() { _ := body.define(binding.name, value.type_, false, binding.span); return true }
  if !value.type_.canBeAbsent() { body.error(binding.span, "\"else\" needs a value that can be absent, got ${typeName(value.type_)}") }
  body.open()
  let failure: Local | none = none
  if name := binding.failureName {
    if value.type_.kind != .Result || value.type_.args[1].kind == .None { body.error(else_.span, "There is no error to bind as \"${name}\"") }
    else {
      // A `none` success also reaches the else block, without an error.
      error := if value.type_.absentTwice() then optional(value.type_.args[1]) else value.type_.args[1]
      failure = body.define(name, error, false, else_.span)
    }
  }
  inner := blockSteps(body, else_)
  body.close()
  // With "_" nothing depends on the value, so execution may go on.
  if inner.completes && binding.name != "_" { body.error(else_.span, "The else block must leave the enclosing scope") }
  steps.push(bindPresent(body, value, binding.name, binding.type_, failure, inner.steps, binding.span))
  return true
}

function bindPresent(
  body: Body, value: Node, name: string, annotation: TypeAnnotation | none, failure: Local | none, else_: Step[], span: SourceSpan,
  mutable: bool = false,
): Step {
  present := presentType(value.type_)
  if type_ := annotation {
    wanted := body.resolve(type_)
    if !wanted.is_(present) { _ := body.mismatch(span, present, wanted) }
  }
  binding: Local | none := if name == "_" then none else body.define(name, present, mutable, span)
  return Guard { value, binding, failure, else_ }
}

// `try` is a guard whose else block returns the failure.
function checkTry(body: Body, try_: TryStatement, steps: Step[]): bool {
  if body.yielding.length > 0 { body.error(try_.span, "\"try\" cannot leave a block that is a case value"); return true }
  let name = "_"
  let annotation: TypeAnnotation | none = none
  let syntax: Expression | none = none
  let mutable = false
  case try_.binding {
    value: LetDeclaration -> { name = value.name; annotation = value.type_; syntax = value.value; mutable = true }
    value: ConstDeclaration -> { name = value.name; annotation = value.type_; syntax = value.value }
    value: ImmutableBinding -> { name = value.name; annotation = value.type_; syntax = value.value }
    value: ReadonlyDeclaration -> { name = value.name; annotation = value.type_; syntax = value.value }
    value: ExpressionStatement -> { syntax = value.expression }
    _ -> { _ := body.unsupported(try_.span, "This form of \"try\" is"); return true }
  }
  expression := syntax!
  if _ := expression as AssignmentExpression { _ := body.unsupported(try_.span, "\"try\" with an assignment is"); return true }
  value := check(body, expression)
  if value.type_.isUnknown() { if name != "_" { _ := body.define(name, value.type_, mutable, try_.span) }; return true }
  if value.type_.kind != .Result { body.error(try_.span, "\"try\" needs a Result, got ${typeName(value.type_)}"); return true }
  if body.result.isUnknown() { return true }
  if body.result.kind != .Result { body.error(try_.span, "\"try\" needs the function to return a Result"); return true }
  // An absent value is still a success, so the binding can be absent.
  twice := value.type_.absentTwice()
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
  if twice {
    held := body.hidden(value.type_)
    steps.push(Declare { local: held, value })
    reading := LocalValue { type_: value.type_, local: held }
    let leave: Step[] = []
    if local := failure { leave.push(Declare { local, value: PayloadValue { type_: error, object: reading, failed: true } }) }
    for step of else_ { leave.push(step) }
    steps.push(If { clauses: [Clause { value: IsAbsent { type_: simple(.Bool), value: reading, negated: false } }], then_: leave, else_: [] })
    if name == "_" { return true }
    success := value.type_.args[0]
    if type_ := annotation {
      wanted := body.resolve(type_)
      if !wanted.is_(success) { _ := body.mismatch(try_.span, success, wanted) }
    }
    steps.push(Declare { local: body.define(name, success, mutable, try_.span), value: PayloadValue { type_: success, object: reading } })
    return true
  }
  steps.push(bindPresent(body, value, name, annotation, failure, else_, try_.span, mutable))
  return true
}

function checkCase(body: Body, case_: CaseStatement, steps: Step[]): bool {
  subject := caseSubject(body, check(body, case_.subject))
  local := body.hidden(subject.type_)
  patterns := Patterns { body, local }
  let arms: CaseArmStep[] = []
  let completes = false
  for arm of case_.arms {
    body.open()
    matched := patterns.arm(arm.patterns, arm.span)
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

// `(a, b) := value` takes fields in order, `{ a, b as c } := value` by name.
function checkDestructuring(body: Body, statement: DestructuringStatement, steps: Step[]): bool {
  value := check(body, statement.value)
  if value.type_.isUnknown() { return true }
  if value.type_.kind != .Class && value.type_.kind != .Struct {
    body.error(statement.span, "Only a tuple, struct or class can be taken apart, not ${typeName(value.type_)}")
    return true
  }
  object := body.hidden(value.type_)
  steps.push(Declare { local: object, value })
  held := LocalValue { type_: object.type_, local: object }
  mutable := statement.bindingKind == "let"
  if statement.namedBindings.length > 0 {
    bindFields(
      body, held, statement.namedBindings.map((binding): string => binding.name),
      statement.namedBindings.map((binding): string => binding.alias ?? binding.name), mutable, statement.span, steps,
    )
  } else {
    fields := body.program.classes.get(value.type_.key)!.shape()
    if statement.bindings.length > fields.length { body.error(statement.span, "${typeName(value.type_)} has only ${fields.length} fields"); return true }
    bindFields(body, held, fields.slice(0, statement.bindings.length).map((field): string => field.name), statement.bindings, mutable, statement.span, steps)
  }
  return true
}

function bindFields(body: Body, object: Node, fields: string[], names: string[], mutable: bool, span: SourceSpan, steps: Step[]): none {
  class_ := body.program.classes.get(object.type_.key)!
  for index of 0..<names.length {
    if names[index] == "_" { continue }
    name := fields[index]
    field := class_.field(name) else { body.error(span, "${typeName(object.type_)} has no field \"${name}\""); continue }
    if field.private_ && class_.module.file != body.module.file { body.error(span, "\"${name}\" is private") }
    steps.push(Declare { local: body.define(names[index], field.type_, mutable, span), value: FieldValue { type_: field.type_, object, owner: object.type_, name } })
  }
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
      for_: ForMap -> leaves(for_.body, loop) || leaves(for_.then_, loop)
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
  if type_.kind == .Map || type_.kind == .Set {
    if for_.bindings.length != type_.args.length { body.error(for_.span, if type_.kind == .Map then "Looping over a map needs a key and a value" else "Looping over a set needs one name"); return true }
    body.open()
    key := body.define(for_.bindings[0], type_.args[0], false, for_.span)
    value: Local | none := if type_.kind == .Map then body.define(for_.bindings[1], type_.args[1], false, for_.span) else none
    loop := checkLoopBody(body, for_.body, for_.then_, for_.label)
    steps.push(ForMap { id: loop.id, key, value, map: iterable, body: loop.steps, then_: loop.then_ })
    body.close()
    return true
  }
  if type_.kind == .Class || type_.kind == .Struct || type_.kind == .Interface { return checkForStream(body, for_, iterable, steps) }
  if for_.bindings.length != 1 {
    if type_.kind != .Array || type_.args[0].kind != .Struct { body.error(for_.span, "Several loop variables need a map, or an array of tuples or structs"); return true }
    body.open()
    item := body.hidden(type_.args[0])
    let inner: Step[] = []
    fields := body.program.classes.get(item.type_.key)!.shape()
    if for_.bindings.length > fields.length { body.error(for_.span, "${typeName(item.type_)} has only ${fields.length} fields"); return true }
    bindFields(body, LocalValue { type_: item.type_, local: item }, fields.slice(0, for_.bindings.length).map((field): string => field.name), for_.bindings, false, for_.span, inner)
    loop := checkLoopBody(body, for_.body, for_.then_, for_.label)
    for step of loop.steps { inner.push(step) }
    steps.push(ForArray { id: loop.id, local: item, array: iterable, body: inner, then_: loop.then_ })
    body.close()
    return true
  }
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

// Anything with `next(): bool` and `value(): T` is a stream.
function checkForStream(body: Body, for_: ForOfStatement, iterable: Node, steps: Step[]): bool {
  type_ := iterable.type_
  next := methodOf(body.program, type_, "next")
  value := methodOf(body.program, type_, "value")
  if next == none || value == none || next!.result.kind != .Bool || next!.params.length + value!.params.length > 0 || next!.static_ || value!.static_ {
    body.error(for_.iterable.span, "Cannot loop over ${typeName(type_)}, which lacks next(): bool or value()")
    return true
  }
  if for_.bindings.length != 1 { body.error(for_.span, "Looping over a stream needs one name"); return true }
  line := for_.iterable.span.start.line
  body.open()
  stream := body.hidden(type_)
  held := LocalValue { type_, local: stream }
  element := body.define(for_.bindings[0], value!.result, false, for_.span)
  loop := checkLoopBody(body, for_.body, for_.then_, for_.label)
  body.close()
  let inner: Step[] = [Declare { local: element, value: ProgramCall { type_: element.type_, key: value!.key, receiver: held, args: [], line } }]
  for step of loop.steps { inner.push(step) }
  clauses := [Clause { value: ProgramCall { type_: simple(.Bool), key: next!.key, receiver: held, args: [], line } }]
  steps.push(Group { body: [Declare { local: stream, value: iterable }, While { id: loop.id, clauses, body: inner, update: [], then_: loop.then_ }] })
  return true
}

function methodOf(program: Program, type_: Type, name: string): FunctionInfo | none {
  if class_ := program.classes.get(type_.key) { return class_.method(name) }
  if interface_ := program.interfaces.get(type_.key) { return interface_.method(name) }
  return none
}

function checkLeave(body: Body, label: string | none, again: bool, span: SourceSpan, steps: Step[]): bool {
  word := if again then "continue" else "break"
  let index = body.loops.length - 1
  outside := if body.yielding.length > 0 then body.yielding[body.yielding.length - 1].loops else 0
  if name := label {
    while index >= 0 && (body.loops[index].label ?? "") != name { index -= 1 }
    if index < 0 { body.error(span, "No enclosing loop is labelled \"${name}\""); return false }
  }
  if index < 0 { body.error(span, "\"${word}\" is only allowed in a loop"); return false }
  if index < outside { body.error(span, "\"${word}\" cannot leave a block that is a case value"); return false }
  steps.push(Leave { loop: body.loops[index].id, again })
  return false
}
