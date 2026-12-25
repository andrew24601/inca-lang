// What each function reaches: the functions it calls, the module values it
// touches and the classes it makes. `isolation.do` decides from this what is
// isolated.
//
// A unit's lines are saved with it, so that a later build can judge functions
// that it did not check. Nothing generated depends on them.

import { SourceSpan } from "../syntax/ast"
import { SEPARATOR } from "./program"
import {
  CheckedDefault, CheckedModule, Clause, Construct, Declare, LambdaNode, Node, PatternTest, ProgramCall, Step,
  ArrayFind, ArrayInsert, ArrayPop, ArrayPush, ArrayRemove, ArraySort, ArrayValue, AsOptional, Assign, BinaryNode, BlockValue, YieldBlock, Yield, CaseStep, CaseValue, CatchPanic, Chain,
  Choice, Coalesce, Convert, EnumLookup, EnumValue, EnumValues, Equality, Evaluate, FieldValue, ForArray, ForMap, ForRange, GlobalValue, Group, Guard,
  If, IndexValue, IsAbsent, JoinText, Leave, LocalValue, MakeResult, MakeWeak, MapCall, MapValue, NoneValue, NumberFits, PanicCall,
  PayloadValue, RangeBound, RangeValue, ReadWeak, Recast, Return, RuntimeCall, ScalarLiteral, ShortCircuit, TextLiteral, ThisValue, ToText,
  UnaryNode, Unwrap, Update, ValueCall, While, Widen,
} from "./tree"
import { Type, crossingProblem, typeName } from "./types"

// Kinds of use, which begin a use's text. The line in the source comes next.
export readonly CALLS = "c"
export readonly TOUCHES = "v"
// Followed by the names of the fields that are given, then the class.
export readonly MAKES = "n"
// A default that the callee's module supplies.
export readonly OMITS = "d"

// Names the line, in the same unit, of what is judged apart.
export readonly STARTS = "s"

// These describe a value that goes to another thread. Then, after BETWEEN,
// comes the class it is or holds, or what is wrong with it.
export readonly CROSSES = "x"
export readonly REFUSES = "r"
export readonly BETWEEN = " ~ "

// Begin the key of an `async` call and of a function with an isolated type.
// The rest is its position.
export readonly ASYNC = "!"
export readonly FUNCTION = "?"

// Begins the key of every kind of `MainHandler`.
export readonly HANDLER = "@std/prelude:MainHandler<"

export function defaultKey(owner: string, name: string): string => "${owner}#${name}"
export function destructorKey(class_: string): string => class_ + ".~"

// One line for everything in the unit that reaches anything: its key, then
// its uses.
export function effectsOf(module: CheckedModule): string[] {
  lines: string[] := []
  // What is judged apart from the function it is in.
  apart: Collector[] := []
  finish := (key: string, collector: Collector): none => {
    if collector.uses.size == 0 { return }
    let line = key
    for use, at of collector.uses { line += "${SEPARATOR}${use.substring(0, 1)}${at} ${use.substring(1)}" }
    lines.push(line)
  }
  collectValue := (key: string, value: Node): none => {
    collector := Collector { apart }
    collector.node(value)
    finish(key, collector)
  }
  collectSteps := (key: string, steps: Step[]): none => {
    collector := Collector { apart }
    collector.steps(steps)
    finish(key, collector)
  }
  collectDefaults := (owner: string, items: CheckedDefault[]): none => {
    for item of items { collectValue(defaultKey(owner, item.name), item.value) }
  }
  for function_ of module.functions { collectSteps(function_.key, function_.body) }
  for owner, items of module.fieldDefaults { collectDefaults(owner, items) }
  for owner, items of module.paramDefaults { collectDefaults(owner, items) }
  for owner, steps of module.destructors { collectSteps(destructorKey(owner), steps) }
  // Reading a module value can lead to the functions in it.
  for global of module.globals { collectValue(global.key, global.value) }
  for collector of apart { finish(collector.key, collector) }
  // Each collector refers to this list, which refers to them.
  _ := apart.drainToReadonly()
  return lines
}

class Collector {
  key: string = ""
  // Every use once, with the line it is first at, or 0.
  uses: Map<string, int> = {}
  apart: Collector[]

  private use(what: string, line: int): none { if !uses.has(what) { uses.set(what, line) } }

  steps(items: Step[]): none { for item of items { step(item) } }
  private nodes(items: Node[]): none { for item of items { node(item) } }
  private clauses(items: Clause[]): none { for item of items { node(item.value) } }
  private maybe(item: Node | none): none { if value := item { node(value) } }
  private tests(items: PatternTest[]): none { for item of items { maybe(item.low); maybe(item.high) } }

  private call(value: ProgramCall): none {
    use(CALLS + value.key, value.line)
    // The main thread gets it, and whoever posted it may keep it.
    if value.key.startsWith(HANDLER) && value.key.endsWith(".post") && posted := value.args[0] {
      crosses(posted.type_, "posts a \"${typeName(posted.type_)}\"", value.line)
    }
    for index of 0..<value.args.length { if value.args[index] == none { use(OMITS + defaultKey(value.key, "${index}"), value.line) } }
  }

  private begin(marker: string, span: SourceSpan): Collector {
    inner := Collector { key: "${marker}${span.start.line}:${span.start.column}", apart }
    apart.push(inner)
    use(STARTS + inner.key, span.start.line)
    return inner
  }

  private crosses(type_: Type, label: string, line: int): none {
    problem := crossingProblem(type_, "", (class_, trail) => {
      use("${CROSSES}${label}${BETWEEN}${class_.key}", line)
      return ""
    })
    if problem != "" { use("${REFUSES}${label}${BETWEEN}${problem}", line) }
  }

  // What a function takes along to another thread. An `async` call takes its
  // arguments, which the caller has worked out. A block or lambda takes what it
  // uses from around it.
  private takes(function_: LambdaNode, span: SourceSpan, call_: bool): none {
    line := span.start.line
    for capture of function_.captures {
      local := capture.local
      label := if capture.value == none then "captures \"${local.name}\""
        else "${if call_ then "passes" else "belongs to"} a \"${typeName(local.type_)}\""
      if local.mutable { use("${REFUSES}${label}${BETWEEN}, which can be assigned", line) } else { crosses(local.type_, label, line) }
    }
    if this_ := function_.this_ { crosses(this_, "captures \"this\"", line) }
    steps(function_.body)
  }

  node(value: Node): none {
    case value {
      _: ScalarLiteral | TextLiteral | NoneValue | EnumValue | EnumValues | LocalValue | ThisValue -> { }
      n: GlobalValue -> { use(TOUCHES + n.key, n.line) }
      n: FieldValue -> { node(n.object) }
      n: IndexValue -> { node(n.object); node(n.index) }
      n: PayloadValue -> { node(n.object) }
      n: RangeValue -> { node(n.start); node(n.end) }
      n: RangeBound -> { node(n.range) }
      n: ProgramCall -> {
        call(n)
        maybe(n.receiver)
        for argument of n.args {
          if span := n.async_ && given := argument && work := given as LambdaNode {
            begin(ASYNC, span).takes(work, span, true)
            for capture of work.captures { maybe(capture.value) }
          } else { maybe(argument) }
        }
      }
      n: RuntimeCall -> { nodes(n.args) }
      n: ArrayPush -> { node(n.array); node(n.value) }
      n: ArrayPop -> { node(n.array) }
      n: ArrayInsert -> { node(n.array); node(n.index); node(n.value) }
      n: ArrayRemove -> { node(n.array); node(n.index) }
      n: EnumLookup -> { node(n.value) }
      n: ArrayFind -> { node(n.array); node(n.value) }
      n: CatchPanic -> { node(n.callback) }
      n: PanicCall -> { node(n.message) }
      n: Construct -> {
        let given = ""
        // One that JSON may leave out can still get its default.
        for field of n.fields { if !field.whenHeld { given += if given == "" then field.name else "," + field.name } }
        use("${MAKES}${given} ${n.type_.key}", n.line)
        for field of n.fields { node(field.value) }
      }
      n: MakeResult -> { maybe(n.value) }
      n: ArrayValue -> { nodes(n.elements) }
      n: Convert -> { node(n.value) }
      n: ToText -> { node(n.value) }
      n: JoinText -> { nodes(n.parts) }
      n: UnaryNode -> { node(n.operand) }
      n: BinaryNode -> { node(n.left); node(n.right) }
      n: Equality -> { node(n.left); node(n.right) }
      n: IsAbsent -> { node(n.value) }
      n: ShortCircuit -> { node(n.left); node(n.right) }
      n: Choice -> { clauses(n.clauses); node(n.then_); node(n.else_) }
      n: CaseValue -> { node(n.subject); for arm of n.arms { tests(arm.tests); node(arm.value) } }
      n: Unwrap -> { node(n.value) }
      n: Coalesce -> { node(n.value); node(n.result); node(n.fallback) }
      n: Chain -> { node(n.receiver); node(n.body) }
      n: AsOptional -> { node(n.value) }
      n: Recast -> { node(n.value) }
      n: Widen -> { node(n.value) }
      n: NumberFits -> { node(n.value) }
      n: MakeWeak -> { node(n.value) }
      n: ReadWeak -> { node(n.value) }
      n: BlockValue -> { steps(n.steps); node(n.value) }
      n: YieldBlock -> { steps(n.steps) }
      // Whoever makes a function answers for what it does.
      n: LambdaNode -> {
        for capture of n.captures { maybe(capture.value) }
        if span := n.isolated_ { begin(FUNCTION, span).takes(n, span, false) } else { steps(n.body) }
      }
      n: ValueCall -> { node(n.callee); nodes(n.args) }
      n: MapValue -> { nodes(n.keys); nodes(n.values) }
      n: MapCall -> { node(n.map); nodes(n.args) }
      n: ArraySort -> { node(n.array); node(n.compare) }
    }
  }

  private step(value: Step): none {
    case value {
      s: Declare -> { node(s.value) }
      s: Evaluate -> { node(s.value) }
      s: Assign -> { node(s.target); node(s.value) }
      s: Update -> { node(s.target); node(s.value) }
      s: If -> { clauses(s.clauses); steps(s.then_); steps(s.else_) }
      s: Guard -> { node(s.value); steps(s.else_) }
      s: CaseStep -> { node(s.subject); for arm of s.arms { tests(arm.tests); steps(arm.body) } }
      s: While -> { clauses(s.clauses); steps(s.body); steps(s.update); steps(s.then_) }
      s: ForRange -> { node(s.range); steps(s.body); steps(s.then_) }
      s: ForArray -> { node(s.array); steps(s.body); steps(s.then_) }
      s: ForMap -> { node(s.map); steps(s.body); steps(s.then_) }
      s: Return -> { maybe(s.value) }
      _: Leave -> { }
      s: Yield -> { node(s.value) }
      s: Group -> { steps(s.body) }
    }
  }
}
