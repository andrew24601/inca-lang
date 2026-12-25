// Emits one function body as C statements, with reference counting.
//
// Ownership rules:
// - Parameters are borrowed; the caller keeps them alive for the whole call.
// - Results, locals, fields and elements own what they hold.
// - Every new object goes straight into a temporary that belongs to the
//   current scope. `take` moves it out of that scope, or retains a borrowed
//   value, whenever something else is to own it.
// - A scope releases what it still owns at its end and on every way out.

import {
 ArrayFind, CatchPanic, ArrayInsert, ArrayPop, ArrayPush, ArrayRemove, ArrayValue, AsOptional, Assign, BinaryNode, CaseStep, CaseValue, Chain, CheckedDefault,
  CheckedFunction, CheckedGlobal, Choice, Clause, Coalesce, Construct, Convert, Declare, EnumLookup, EnumValue, EnumValues, Equality, Evaluate,
  FieldValue, ForArray, ForRange, GlobalValue, Group, Guard, If, IndexValue, IsAbsent, JoinText, Leave, Local, LocalValue,
  MakeResult, Node, NoneValue, PanicCall, PatternTest, PayloadValue, ProgramCall, RangeBound, RangeValue, Return, RuntimeCall,
  ScalarLiteral, ShortCircuit, Step, TextLiteral, ThisValue, ToText, UnaryNode, Unwrap, Update, While, ArraySort, BlockValue, Yield, YieldBlock,
  ForMap, LambdaNode, MakeWeak, MapCall, MapValue, NumberFits, ReadWeak, Recast, ValueCall, Widen,
} from "../check/tree"
import { isCompileTime } from "../check/initializers"
import { Type, isValueIn, isTuple, simple } from "../check/types"
import { ValueType, runtimePointer } from "../facts/declarations"
import { declarator, prototype, valueSpelling } from "./header"
import { fieldName, globalName, helperName } from "./names"
import { Support, argumentPrototype } from "./support"
import { isNullable, storage } from "./values"

// How long an expression keeps its value.
//   0  for good
//   1  until a later statement
//   2  until a later part of the same expression
//   3  as 2, and also only until a function it is passed to runs code
class Value {
  type_: Type
  code: string
  risk: int = 0
  // The temporary to move from, when the current function owns this value.
  temp: string | none = none
  // A literal, which needs no counting.
  permanent: bool = false
}

class Owned { name: string; type_: ValueType }
class Lines { lines: string[]; dead: bool }
// A test that a value is present, and where to find it if so.
class Present { test: string; place: string }

type Operand = (): Value

// Where a `yield` puts its value and goes on, and the scopes open there.
class YieldTarget { slot: string; label: string; depth: int }

function nothing(type_: Type): Value => Value { type_, code: "" }

export class BodyEmitter {
  support: Support
  result: ValueType | none = none
  // Locals whose struct value is changed in place, so they need their own copy
  // even where borrowing would do. Found by one pass, applied by the next.
  mutated: Set<int> = []
  found: Set<int> = []

  let lines: string[] = []
  // Set after code that never completes; anything written then is dropped.
  let dead: bool = false
  let scopes: Owned[][] = []
  private let temps: int = 0
  private places: Map<int, string> = {}
  // Variables shared with lambdas, by the cell that holds each.
  private cells: Map<int, string> = {}
  // Where `this` is; empty means the C parameter `self`.
  let self: string = ""
  private loopDepths: Map<int, int> = {}
  private usedLabels: Set<string> = []
  private yielding: YieldTarget[] = []

  // ---- Output, scopes and ownership ----

  write(line: string): none { if !dead && line != "" { lines.push(line) } }

  private writeAll(block: Lines): none { for line of block.lines { write("  " + line) } }

  // Runs `body` in its own scope and collects what it writes.
  private capture(body: (): none): Lines {
    outer := lines
    wasDead := dead
    lines = []
    scopes.push([])
    body()
    closeScope()
    block := Lines { lines, dead }
    lines = outer
    dead = wasDead
    return block
  }

  private inScope(body: (): none): none {
    scopes.push([])
    body()
    closeScope()
  }

  private closeScope(): none {
    releaseFrom(scopes.length - 1, "")
    _ := scopes.pop()
  }

  // Releases everything in the scopes from `depth` in, leaving them open.
  private releaseFrom(depth: int, except: string): none {
    let index = scopes.length - 1
    while index >= depth {
      scope := scopes[index]
      let item = scope.length - 1
      while item >= 0 {
        if scope[item].name != except { write(support.release(scope[item].type_, scope[item].name)) }
        item -= 1
      }
      index -= 1
    }
  }

  private jump(label: string, depth: int): none {
    if dead { return }
    releaseFrom(depth, "")
    write("goto ${label};")
    usedLabels.add(label)
    dead = true
  }

  private mark(label: string): none {
    if !usedLabels.has(label) { return }
    dead = false
    write("${label}:;")
  }

  private stored(type_: Type): ValueType {
    result := storage(type_) else { panic("no storage for ${type_.key}") }
    support.facts.use(result)
    return result
  }

  private spell(type_: Type): string => valueSpelling(stored(type_))
  private declare(type_: Type, name: string): string => declarator(stored(type_), name)

  private fresh(prefix: string): string {
    temps += 1
    return "${prefix}${temps}"
  }

  // Makes the current scope responsible for `name`.
  private own(type_: Type, name: string): none {
    owned := stored(type_)
    if support.owns(owned) { scopes[scopes.length - 1].push(Owned { name, type_: owned }) }
  }

  // Saves a value that is already owned, such as a call result.
  private save(type_: Type, code: string): Value {
    name := fresh("t")
    write("${declare(type_, name)} = ${code};")
    own(type_, name)
    return Value { type_, code: name, temp: name }
  }

  // Copies a borrowed value into a temporary that keeps it alive.
  private hold(value: Value): Value {
    if value.code == "" { return value }
    name := fresh("t")
    write("${declare(value.type_, name)} = ${value.code};")
    if !value.permanent {
      write(support.retain(stored(value.type_), name))
      own(value.type_, name)
    }
    return Value { type_: value.type_, code: name, temp: if value.permanent then none else name, permanent: value.permanent }
  }

  // Gives up ownership to whatever the returned expression is stored in.
  private take(value: Value): string {
    if value.code == "" || value.permanent || !support.owns(stored(value.type_)) { return value.code }
    if temp := value.temp && release(temp) { return value.code }
    name := fresh("t")
    write("${declare(value.type_, name)} = ${value.code};")
    write(support.retain(stored(value.type_), name))
    return name
  }

  // Forgets a temporary, if the innermost scope owns it. An outer scope's
  // cannot move: this code may be one of several branches.
  private release(name: string): bool {
    scope := scopes[scopes.length - 1]
    kept := scope.filter(=> it.name != name)
    if kept.length == scope.length { return false }
    scopes[scopes.length - 1] = kept.cloneMutable()
    return true
  }

  // A place that is cheap to repeat and keeps its value: through the current
  // expression, or through later statements too.
  private pin(value: Value, statements: bool): Value {
    if value.code == "" { return value }
    return if value.risk > (if statements then 0 else 1) || !isSimple(value.code) then hold(value) else value
  }

  private bind(local: Local, place: string): none {
    if mutated.has(local.id) {
      name := localName(local)
      write("${declare(local.type_, name)} = ${place};")
      write(support.retain(stored(local.type_), name))
      own(local.type_, name)
      places.set(local.id, name)
    } else { places.set(local.id, place) }
  }

  // Evaluates operands left to right. When one runs code, earlier ones that
  // the code could change are saved first.
  private operands(items: Operand[]): Value[] {
    let values: Value[] = []
    for item of items {
      outer := lines
      lines = []
      value := item()
      inner := lines
      lines = outer
      if inner.length > 0 {
        wasDead := dead
        dead = false
        for index of 0..<values.length { if values[index].risk >= 2 { values[index] = hold(values[index]) } }
        for line of inner { write(line) }
        dead = wasDead
      }
      values.push(value)
    }
    return values
  }

  private pair(left: Node, right: Node): Value[] => operands([(): Value => emit(left), (): Value => emit(right)])

  // ---- Presence ----

  private present(type_: Type, place: string): Present {
    let current = type_
    let at = place
    let test = ""
    while current.canBeAbsent() {
      let check = ""
      if isNullable(current) { check = "${at} != NULL" }
      else {
        check = if current.kind == .Optional then "${at}.has" else "${at}.ok"
        at += ".value"
      }
      test += if test == "" then check else " && " + check
      last := isValueIn(current)
      current = current.args[0]
      if last { break }
    }
    return Present { test: if test == "" then "true" else test, place: if current.kind == .None then "" else at }
  }

  // ---- Expressions ----

  emit(node: Node): Value {
    type_ := node.type_
    case node {
      n: ScalarLiteral -> { return Value { type_, code: n.text } }
      n: TextLiteral -> { return Value { type_, code: support.literal(n.value), permanent: true } }
      n: NoneValue -> {
        if type_.kind != .Optional && type_.kind != .Weak { return nothing(type_) }
        return Value { type_, code: if isNullable(type_) then "NULL" else "((${spell(type_)}){0})", permanent: true }
      }
      n: EnumValue -> {
        _ := support.facts.variant(type_.key, n.name)
        return Value { type_, code: globalName("${type_.key}.${n.name}") }
      }
      n: LocalValue -> {
        risk := if n.local.shared then 3 else if mutated.has(n.local.id) then 2 else if n.local.mutable then 1 else 0
        return Value { type_, code: places.get(n.local.id)!, risk }
      }
      n: ThisValue -> { return Value { type_, code: thisPlace(type_), risk: if type_.kind == .Struct then 3 else 0 } }
      n: GlobalValue -> {
        support.facts.global(n.key)
        return Value { type_, code: globalName(n.key), risk: 3 }
      }
      n: FieldValue -> { return field(n, emit(n.object)) }
      n: IndexValue -> {
        values := pair(n.object, n.index)
        return element(n, values[0], values[1])
      }
      n: PayloadValue -> {
        value := emit(n.object)
        if n.object.type_.kind != .Result { return value }
        return Value { type_, code: "${value.code}.${if n.failed then "error" else "value"}", risk: value.risk }
      }
      n: RangeValue -> {
        values := pair(n.start, n.end)
        return Value { type_, code: "((inca_range){${values[0].code}, ${values[1].code}${if n.inclusive then " + 1" else ""}})", risk: worst(values) }
      }
      n: RangeBound -> {
        range := emit(n.range)
        return Value { type_, code: "${range.code}.${if n.upper then "upper" else "lower"}", risk: range.risk }
      }
      n: ProgramCall -> { return programCall(n) }
      n: RuntimeCall -> { return runtimeCall(n) }
      n: ArrayPush -> {
        values := pair(n.array, n.value)
        item := take(values[1])
        name := fresh("t")
        write("${declare(n.value.type_, name)} = ${item};")
        write("inca_array_push(${values[0].code}, &${name});")
        return nothing(type_)
      }
      n: ArrayPop -> {
        array := emit(n.array)
        name := fresh("t")
        write("${declare(type_, name)};")
        write("${name}.ok = inca_array_pop(${array.code}, &${name}.value);")
        write("if (!${name}.ok) ${name}.error = ${support.literal("Attempted to pop from empty array")};")
        own(type_, name)
        return Value { type_, code: name, temp: name }
      }
      n: ArrayInsert -> {
        values := operands([(): Value => emit(n.array), (): Value => emit(n.index), (): Value => emit(n.value)])
        item := take(values[2])
        name := fresh("t")
        write("${declare(n.value.type_, name)} = ${item};")
        write("inca_array_insert(${values[0].code}, ${values[1].code}, &${name}, INCA_FILE, ${n.line});")
        return nothing(type_)
      }
      n: ArrayRemove -> {
        values := pair(n.array, n.index)
        name := fresh("t")
        write("${declare(type_, name)};")
        write("inca_array_remove(${values[0].code}, ${values[1].code}, &${name}, INCA_FILE, ${n.line});")
        own(type_, name)
        return Value { type_, code: name, temp: name }
      }
      n: EnumLookup -> {
        enum_ := type_.args[0].key
        given := emit(n.value)
        name := fresh("t")
        write("${declare(type_, name)};")
        write("${name}.has = ${support.enumHelper(enum_, n.what)}(${given.code}, &${name}.value);")
        return Value { type_, code: name }
      }
      n: EnumValues -> { return save(type_, "${support.enumHelper(type_.args[0].key, "values")}()") }
      n: ArrayFind -> {
        values := pair(n.array, n.value)
        name := fresh("t")
        write("${declare(n.value.type_, name)} = ${values[1].code};")
        found := "inca_array_index_of(${values[0].code}, &${name})"
        return Value { type_, code: if n.contains then "(${found} >= 0)" else found, risk: 3 }
      }
      n: CatchPanic -> {
        slot := openSlot(type_)
        catcher := fresh("catcher")
        write("inca_catcher ${catcher};")
        write("if (INCA_CATCH(&${catcher})) {")
        node: Node := if n.call.type_.kind == .Never then n.call else MakeResult { type_, ok: true, value: n.call }
        inScope((): none => {
          value := emit(node)
          if n.call.type_.kind != .Never { write("${slot} = ${take(value)};") }
        })
        // A function that never returns still leaves this one through a panic.
        dead = false
        write("inca_uncatch(&${catcher});")
        write("} else {")
        write("${slot}.ok = false;")
        write("${slot}.error = ${catcher}.message;")
        write("}")
        return finishSlot(type_, slot)
      }
      n: PanicCall -> {
        message := emit(n.message)
        write("inca_panic_text(INCA_FILE, ${n.line}, \"\", ${message.code});")
        dead = true
        return nothing(type_)
      }
      n: Construct -> { return construct(n) }
      n: MakeResult -> {
        payload := n.value
        let code = ""
        if value := payload { code = take(emit(value)) }
        part := if code == "" then "" else if n.ok then ", .value = ${code}" else ", .error = ${code}"
        return save(type_, "{.ok = ${n.ok}${part}}")
      }
      n: ArrayValue -> { return arrayValue(n) }
      n: MapValue -> { return mapValue(n) }
      n: MapCall -> { return mapCall(n) }
      n: ArraySort -> {
        values := pair(n.array, n.compare)
        array := hold(values[0])
        function_ := hold(values[1])
        write("inca_array_sort(${array.code}, ${function_.code}, ${support.comparer(n.compare.type_)});")
        return nothing(type_)
      }
      n: LambdaNode -> { return lambda(n) }
      n: ValueCall -> { return valueCall(n) }
      n: Recast -> {
        value := emit(n.value)
        spelling := spell(type_)
        same := value.permanent || spelling == spell(n.value.type_)
        return Value { type_, code: if same then value.code else "((${spelling})${value.code})", risk: value.risk, temp: value.temp, permanent: value.permanent }
      }
      n: Widen -> {
        code := take(emit(n.value))
        if dead { return nothing(type_) }
        name := fresh("t")
        write("${declare(n.value.type_, name)} = ${code};")
        return save(type_, "inca_any_of(${support.arm(n.value.type_)}, &${name})")
      }
      n: NumberFits -> {
        value := emit(n.value)
        kind := if n.value.type_.isInteger() then "long" else "double"
        target := n.target.kind.name.toLowerCase().substring(0, 1)
        return Value { type_, code: "inca_${kind}_fits(${value.code}, '${target}')", risk: value.risk }
      }
      n: MakeWeak -> { return save(type_, "inca_weak_of(${emit(n.value).code})") }
      n: ReadWeak -> {
        weak_ := pin(emit(n.value), false)
        if type_.kind == .Optional { return save(type_, "inca_weak_get(${weak_.code})") }
        // Asked once, since the object can go at any moment.
        found := fresh("found")
        write("void *${found} = inca_weak_get(${weak_.code});")
        return save(type_, "{.ok = !${weak_.code} || ${found}, .value = ${found}}")
      }
      n: BlockValue -> {
        slot := openSlot(type_)
        inner := capture((): none => {
          steps(n.steps)
          if !dead { fill(slot, n.value) }
        })
        write("{")
        writeAll(inner)
        write("}")
        if inner.dead { dead = true }
        return finishSlot(type_, slot)
      }
      n: YieldBlock -> {
        slot := openSlot(type_)
        target := YieldTarget { slot, label: fresh("end"), depth: scopes.length }
        yielding.push(target)
        inner := capture((): none => { steps(n.steps) })
        _ := yielding.pop()
        write("{")
        writeAll(inner)
        write("}")
        if inner.dead { dead = true }
        mark(target.label)
        return finishSlot(type_, slot)
      }
      n: Convert -> {
        value := emit(n.value)
        // C leaves a number that does not fit undefined.
        if type_.isInteger() && !n.value.type_.isInteger() && n.value.type_.isNumeric() {
          return Value { type_, code: "inca_double_to_${type_.kind.name.toLowerCase()}(${value.code})", risk: value.risk }
        }
        return Value { type_, code: "((${spell(type_)})${value.code})", risk: value.risk }
      }
      n: ToText -> {
        value := emit(n.value)
        kind := n.value.type_.kind
        place := if kind == .Optional || kind == .Result then pin(value, false) else value
        return save(type_, support.text(n.value.type_, place.code))
      }
      n: JoinText -> {
        let items: Operand[] = []
        for part of n.parts { items.push((): Value => emit(part)) }
        values := operands(items)
        if values.length == 1 { return values[0] }
        return save(type_, "inca_concat(${values.length}, (const inca_string *const[]){${codes(values)}})")
      }
      n: UnaryNode -> {
        value := emit(n.operand)
        return Value { type_, code: "(${n.operator}${if value.code.startsWith("-") then " " else ""}${value.code})", risk: value.risk }
      }
      n: BinaryNode -> {
        values := pair(n.left, n.right)
        return Value { type_, code: binary(n.operator, n.left.type_, values[0].code, values[1].code, n.line), risk: worst(values) }
      }
      n: Equality -> {
        values := pair(n.left, n.right)
        left := repeatable(values[0])
        right := repeatable(values[1])
        test := support.equal(n.left.type_, left.code, right.code)
        return Value { type_, code: if n.negated then "(!${test})" else test, risk: worst([left, right]) }
      }
      n: IsAbsent -> {
        value := emit(n.value)
        // Only the outermost layer: a present Result that failed is not none.
        absent := if isNullable(n.value.type_) then "(${value.code} == NULL)" else "(!${value.code}.${if n.value.type_.kind == .Result then "ok" else "has"})"
        return Value { type_, code: if n.negated then "(!${absent})" else absent, risk: value.risk }
      }
      n: ShortCircuit -> { return shortCircuit(n) }
      n: Choice -> {
        slot := openSlot(type_)
        branches(n.clauses, (): none => { fill(slot, n.then_) }, (_: string): none => { fill(slot, n.else_) }, true, false)
        return finishSlot(type_, slot)
      }
      n: CaseValue -> {
        slot := openSlot(type_)
        cases(n.subject, n.local, n.arms.map<PatternTest[]>((arm): PatternTest[] => arm.tests), n.arms.map<Local | none>((arm): Local | none => arm.binding), (index: int): none => { fill(slot, n.arms[index].value) })
        return finishSlot(type_, slot)
      }
      n: Unwrap -> {
        subject := pin(emit(n.value), false)
        found := present(n.value.type_, subject.code)
        write("if (${negate(found.test)}) ${unwrapPanic(n, subject.code)}")
        // A nullable pointer is the value itself, so it can still move.
        temp: string | none := if found.place == subject.code then subject.temp else none
        return Value { type_, code: found.place, risk: subject.risk, temp }
      }
      n: Coalesce -> {
        subject := pin(emit(n.value), false)
        found := present(n.value.type_, subject.code)
        slot := openSlot(type_)
        then_ := capture((): none => { bind(n.present, found.place); fill(slot, n.result) })
        else_ := capture((): none => { fill(slot, n.fallback) })
        writeIf(found.test, then_, else_)
        return finishSlot(type_, slot)
      }
      n: Chain -> {
        subject := pin(emit(n.receiver), false)
        found := present(n.receiver.type_, subject.code)
        slot := openSlot(type_)
        then_ := capture((): none => {
          bind(n.present, found.place)
          fill(slot, if n.body.type_.is_(type_) then n.body else AsOptional { type_, value: n.body })
        })
        else_ := capture((): none => { fill(slot, NoneValue { type_ }) })
        writeIf(found.test, then_, else_)
        return finishSlot(type_, slot)
      }
      n: AsOptional -> {
        value := emit(n.value)
        if isNullable(type_) { return Value { type_, code: value.code, risk: value.risk, temp: value.temp, permanent: value.permanent } }
        if support.owns(stored(type_)) { return save(type_, "{.has = true, .value = ${take(value)}}") }
        return Value { type_, code: "((${spell(type_)}){.has = true, .value = ${value.code}})", risk: value.risk }
      }
    }
  }

  private thisPlace(type_: Type): string => if self != "" then self else if type_.kind == .Struct then "(*self)" else "self"

  // `support.equal` repeats both sides, which only some types need.
  private repeatable(value: Value): Value => case value.type_.kind {
    .Struct | .Optional | .Result -> pin(value, false)
    _ -> value
  }

  private unwrapPanic(node: Unwrap, place: string): string {
    type_ := node.value.type_
    if type_.kind == .Result && type_.args[1].kind == .String && !type_.absentTwice() {
      return "inca_panic_text(INCA_FILE, ${node.line}, \"Unwrapped a Failure: \", ${place}.error);"
    }
    return "inca_panic(INCA_FILE, ${node.line}, \"${if type_.kind == .Result then "Unwrapped a Failure" else "Unwrapped none"}\");"
  }

  private field(node: FieldValue, object: Value): Value {
    fact := support.facts.field(node.owner.key, node.name)!
    pointer := node.owner.kind == .Class
    risk := if pointer && fact.mutable then 3 else object.risk
    // `(*p).f` reads better as `p->f`.
    code := if !pointer && object.code.startsWith("(*") && isSimple(object.code)
      then "${object.code.substring(2, object.code.length - 1)}->${fieldName(node.name)}"
      else "${object.code}${if pointer then "->" else "."}${fieldName(node.name)}"
    return Value { type_: node.type_, code, risk }
  }

  private element(node: IndexValue, array: Value, index: Value): Value {
    spelling := spell(node.type_)
    pointer := support.pointerTo(node.type_)
    if node.object.type_.kind == .Map {
      key := address(index)
      place := "(*(${pointer})inca_map_at(${array.code}, &${key}, INCA_FILE, ${node.line}))"
      return Value { type_: node.type_, code: place, risk: if node.object.type_.readonly_ then worst([array, index]) else 3 }
    }
    code := "(*(${pointer})inca_at(${array.code}, sizeof(${spelling}), ${index.code}, INCA_FILE, ${node.line}))"
    fixed := worst([array, index])
    return Value { type_: node.type_, code, risk: if node.object.type_.readonly_ then (if fixed < 1 then 0 else fixed) else 3 }
  }

  // A variable holding the value, for functions that take its address.
  private address(value: Value): string => if value.temp != none && isSimpleName(value.code) then value.code else hold(value).code

  private binary(operator: string, type_: Type, a: string, b: string, line: int): string {
    if type_.kind == .String { return "(inca_compare(${a}, ${b}) ${operator} 0)" }
    long_ := type_.kind == .Long
    suffix := if long_ then "long" else "int"
    return case operator {
      "\\" -> "inca_div_${suffix}(${a}, ${b}, INCA_FILE, ${line})"
      "%" -> "inca_rem_${suffix}(${a}, ${b}, INCA_FILE, ${line})"
      "**" -> if type_.kind == .Float then "powf(${a}, ${b})" else "pow(${a}, ${b})"
      "<<" | ">>" -> "(${a} ${operator} (${b} & ${if long_ then 63 else 31}))"
      ">>>" -> if long_ then "((int64_t)((uint64_t)${a} >> (${b} & 63)))" else "((int32_t)((uint32_t)${a} >> (${b} & 31)))"
      _ -> "(${a} ${operator} ${b})"
    }
  }

  private shortCircuit(node: ShortCircuit): Value {
    left := emit(node.left)
    let right = nothing(node.type_)
    let name = ""
    // With no statements of its own, the right side can stay an expression.
    block := capture((): none => {
      right = emit(node.right)
      if lines.length > 0 && !dead {
        name = fresh("t")
        write("${name} = ${right.code};")
      }
    })
    operator := if node.and then "&&" else "||"
    if name == "" && !block.dead { return Value { type_: node.type_, code: "(${left.code} ${operator} ${right.code})", risk: worst([left, right]) } }
    if name == "" { name = fresh("t") }
    write("bool ${name} = ${left.code};")
    write("if (${if node.and then name else "!" + name}) {")
    writeAll(block)
    write("}")
    return Value { type_: node.type_, code: name }
  }

  // ---- Values with several sources ----

  private openSlot(type_: Type): string {
    if storage(type_) == none { return "" }
    name := fresh("t")
    write("${declare(type_, name)};")
    return name
  }

  private fill(slot: string, node: Node): none {
    value := emit(node)
    if slot != "" && !dead { write("${slot} = ${take(value)};") }
  }

  private finishSlot(type_: Type, slot: string): Value {
    if slot == "" { return nothing(type_) }
    own(type_, slot)
    return Value { type_, code: slot, temp: slot }
  }

  private writeIf(test: string, then_: Lines, else_: Lines): none {
    if then_.lines.length == 0 && else_.lines.length > 0 {
      write("if (${negate(test)}) {")
      writeAll(else_)
    } else {
      write("if (${bare(test)}) {")
      writeAll(then_)
      if else_.lines.length > 0 {
        write("} else {")
        writeAll(else_)
      }
    }
    write("}")
    if then_.dead && else_.dead { dead = true }
  }

  // ---- Conditions ----

  // `failurePlace` is where a failed Result keeps its error. Bindings live for
  // the whole branch, so `statements` says whether that is a statement.
  private branches(clauses: Clause[], then_: (): none, else_: (failurePlace: string): none, hasElse: bool, statements: bool): none {
    if clauses.length == 1 {
      clause := clauses[0]
      if clause.binding == none {
        test := settled(clause.value)
        if dead { return }
        writeIf(test, capture(then_), capture((): none => else_("")))
        return
      }
      inScope((): none => {
        subject := pin(emit(clause.value), statements)
        found := present(clause.value.type_, subject.code)
        if dead { return }
        thenBlock := capture((): none => { bindClause(clause, found); then_() })
        writeIf(found.test, thenBlock, capture((): none => else_("${subject.code}.error")))
      })
      return
    }
    end := fresh("end")
    depth := scopes.length
    nested := capture((): none => { nest(clauses, 0, (): none => {
      then_()
      if hasElse { jump(end, depth) }
    }, statements) })
    write("{")
    writeAll(nested)
    write("}")
    if nested.dead { dead = true }
    if hasElse {
      last := capture((): none => else_(""))
      write("{")
      writeAll(last)
      write("}")
      if last.dead { dead = true }
    }
    mark(end)
  }

  private bindClause(clause: Clause, found: Present): none {
    if binding := clause.binding && binding.name != "_" { bind(binding, found.place) }
  }

  private nest(clauses: Clause[], index: int, then_: (): none, statements: bool): none {
    if index == clauses.length { then_(); return }
    clause := clauses[index]
    let test = ""
    let found = Present { test: "", place: "" }
    if clause.binding == none { test = settled(clause.value) }
    else {
      subject := pin(emit(clause.value), statements)
      found = present(clause.value.type_, subject.code)
      test = found.test
    }
    if dead { return }
    inner := capture((): none => { bindClause(clause, found); nest(clauses, index + 1, then_, statements) })
    writeIf(test, Lines { lines: inner.lines, dead: false }, Lines { lines: [], dead: false })
  }

  // A scalar whose temporaries are already released.
  private settled(node: Node): string => settledAs(node.type_, (): string => emit(node).code)

  private settledAs(type_: Type, make: (): string): string {
    let code = ""
    let name = ""
    block := capture((): none => {
      code = make()
      if scopes[scopes.length - 1].length > 0 && !dead {
        name = fresh("t")
        write("${name} = ${code};")
      }
    })
    if name != "" {
      write("${declare(type_, name)};")
      write("{")
      writeAll(block)
      write("}")
      code = name
    } else { for line of block.lines { write(line) } }
    if block.dead { dead = true }
    return code
  }

  // ---- Case ----

  private cases(subjectNode: Node, local: Local, tests: PatternTest[][], bindings: (Local | none)[], body: (index: int): none): none {
    type_ := subjectNode.type_
    end := fresh("end")
    inScope((): none => {
      subject := pin(emit(subjectNode), true)
      if dead { return }
      places.set(local.id, subject.code)
      depth := scopes.length
      if !tests.some((arm): bool => arm.some((test): bool => test.kind == .Any)) { recordVariants(type_) }
      for index of 0..<tests.length {
        // The checker proved that some arm matches, so the last one needs no test.
        last := index == tests.length - 1 || tests[index].some((test): bool => test.kind == .Any)
        let condition = ""
        // An earlier arm jumps past this, so it must leave nothing to release.
        if !last {
          condition = settledAs(simple(.Bool), (): string => {
            let any = ""
            for test of tests[index] { any += (if any == "" then "" else " || ") + matches(test, type_, subject.code) }
            return any
          })
        }
        block := capture((): none => {
          if binding := bindings[index] && binding.name != "_" { bind(binding, payloadPlace(tests[index][0], type_, subject.code)) }
          body(index)
          if !last { jump(end, depth) }
        })
        write(if last then "{" else "if (${bare(condition)}) {")
        writeAll(block)
        write("}")
        if last { if block.dead { dead = true }; break }
      }
      // Arms jump here with this scope still open, so it closes once for all.
      mark(end)
    })
  }

  private recordVariants(type_: Type): none {
    if type_.kind == .Enum { _ := support.facts.variants(type_.key) }
    else if type_.kind == .Interface { _ := support.facts.implementors(type_.key) }
    else if type_.kind == .Optional || type_.kind == .Union { for part of type_.args { recordVariants(part) } }
  }

  private matches(test: PatternTest, type_: Type, place: string): string {
    if test.kind == .Equal { return support.equal(type_, place, repeatable(emit(test.low!)).code) }
    if test.kind == .Is { return support.isType(type_, test.type_!, place) }
    if test.kind == .Between {
      let range = ""
      if low := test.low { range = "${place} >= ${emit(low).code}" }
      if high := test.high { range += "${if range == "" then "" else " && "}${place} ${if test.inclusive then "<=" else "<"} ${emit(high).code}" }
      return if range == "" then "true" else "(${range})"
    }
    has := if isNullable(type_) then "(${place} != NULL)" else "${place}.${if type_.kind == .Result then "ok" else "has"}"
    return if test.kind == .Absent || test.kind == .Failure then "(!${has})" else has
  }

  private payloadPlace(test: PatternTest, type_: Type, place: string): string {
    if test.kind == .Is { return support.narrow(type_, test.type_!, place) }
    if test.kind == .Failure { return "${place}.error" }
    if test.kind == .Success || (test.kind == .Present && !isNullable(type_)) { return "${place}.value" }
    return place
  }

  // ---- Calls and construction ----

  private programCall(node: ProgramCall): Value {
    // `enum.value` is a helper of the enum's module.
    if node.receiver == none && node.args.length == 1 {
      if argument := node.args[0] && argument.type_.kind == .Enum && node.key == "${argument.type_.key}.value" {
        value := emit(argument)
        code := "${support.enumHelper(argument.type_.key, "value")}(${value.code})"
        return Value { type_: node.type_, code, risk: value.risk, permanent: node.type_.kind == .String }
      }
    }
    declaration := support.facts.function_(node.key)!
    let items: Operand[] = []
    let structReceiver = false
    if receiver := node.receiver {
      structReceiver = receiver.type_.kind == .Struct
      if structReceiver { placeOperands(receiver, items) } else { items.push((): Value => emit(receiver)) }
    }
    first := items.length
    for index of 0..<node.args.length {
      if argument := node.args[index] { items.push((): Value => emit(argument)) }
      else { items.push((): Value => omitted(node, index, declaration.params[index])) }
    }
    values := operands(items)
    if dead { return nothing(node.type_) }

    let list = ""
    let afterwards: string[] = []
    let outName = ""
    if result := declaration.result && result.holdsStruct() {
      outName = fresh("t")
      write("${declare(node.type_, outName)};")
      list = "&${outName}"
    }
    // The callee must not be able to free or change what it was lent.
    for index of 0..<first { if values[index].risk >= 3 && isCounted(values[index]) { values[index] = hold(values[index]) } }
    if receiver := node.receiver {
      code := if structReceiver then structReceiverCode(receiver, values, afterwards) else values[0].code
      list += (if list == "" then "" else ", ") + code
    }
    for index of first..<values.length {
      list += (if list == "" then "" else ", ") + argumentCode(values[index], declaration.params[index - first])
    }
    call := "${globalName(node.key)}(${list})"
    if node.type_.kind == .Never {
      write("${call};")
      write("__builtin_unreachable();")
      dead = true
      return nothing(node.type_)
    }
    if outName != "" || node.type_.kind == .None {
      write("${call};")
      for line of afterwards { write(line) }
      if outName == "" { return nothing(node.type_) }
      own(node.type_, outName)
      return Value { type_: node.type_, code: outName, temp: outName }
    }
    result := save(node.type_, call)
    for line of afterwards { write(line) }
    return result
  }

  private isCounted(value: Value): bool => value.code != "" && support.owns(stored(value.type_))

  private omitted(node: ProgramCall, index: int, type_: ValueType): Value {
    param := support.program.functions.get(node.key)!.params[index].type_
    support.facts.use(type_)
    support.facts.helper(argumentPrototype(node.key, "${index}", type_))
    helper := helperName(node.key, "arg${index}")
    if !type_.holdsStruct() { return save(param, "${helper}()") }
    name := fresh("t")
    write("${declare(param, name)};")
    write("${helper}(&${name});")
    own(param, name)
    return Value { type_: param, code: name, temp: name }
  }

  // Struct methods may change the struct, so they get the original's address.
  // Array storage can move during the call: work on a copy and put it back.
  private structReceiverCode(receiver: Node, values: Value[], afterwards: string[]): string {
    place := buildPlace(receiver, values, [0])
    if !inMutableArray(receiver) { return "&${place}" }
    copy := fresh("t")
    type_ := stored(receiver.type_)
    write("${declare(receiver.type_, copy)} = ${place};")
    write(support.retain(type_, copy))
    if support.owns(type_) {
      old := fresh("t")
      afterwards.push("${declare(receiver.type_, old)} = ${place};")
      afterwards.push("${place} = ${copy};")
      afterwards.push(support.release(type_, old))
    } else { afterwards.push("${place} = ${copy};") }
    return "&${copy}"
  }

  private inMutableArray(node: Node): bool => case node {
    n: IndexValue -> !n.object.type_.readonly_
    n: FieldValue -> n.owner.kind == .Struct && inMutableArray(n.object)
    _ -> false
  }

  private runtimeCall(node: RuntimeCall): Value {
    let items: Operand[] = []
    for argument of node.args { items.push((): Value => emit(argument)) }
    values := operands(items)
    call := "${node.name}(${codes(values)}${if node.located then ", INCA_FILE, ${node.line}" else ""})"
    if node.type_.kind == .None { write("${call};"); return nothing(node.type_) }
    if support.owns(stored(node.type_)) { return save(node.type_, call) }
    changes := node.args[0].type_.isCollection() && !node.args[0].type_.readonly_
    return Value { type_: node.type_, code: if call.startsWith("(") then "(${call})" else call, risk: if changes then 3 else worst(values) }
  }

  private construct(node: Construct): Value {
    let items: Operand[] = []
    for field of node.fields { items.push((): Value => emit(field.value)) }
    values := operands(items)
    if dead { return nothing(node.type_) }
    let taken: string[] = []
    for index of 0..<values.length { taken.push(if node.fields[index].whenHeld then values[index].code else take(values[index])) }
    key := node.type_.key
    pointer := node.type_.kind == .Class
    name := fresh("t")
    write("${declare(node.type_, name)}${if pointer then " = ${support.structHelper(key, "new")}()" else ""};")
    let words: long[] = []
    // Fields that may not have been given, and what to do when they were.
    let later: string[] = []
    for index of 0..<node.fields.length {
      fact := support.facts.field(key, node.fields[index].name)!
      if node.fields[index].whenHeld {
        place := "${name}${if pointer then "->" else "."}${fieldName(fact.name)}"
        field := node.fields[index].value.type_.args[0]
        later.push("if (${taken[index]}.ok) { ${place} = ${taken[index]}.value; ${support.retain(stored(field), place)}${if isTuple(node.type_) then "" else " given_[${fact.slot.id \ 64}] |= UINT64_C(${unsigned(1L << (fact.slot.id % 64))});"} }")
        while words.length <= fact.slot.id \ 64 { words.push(0L) }
        continue
      }
      write("${name}${if pointer then "->" else "."}${fieldName(fact.name)} = ${taken[index]};")
      word := fact.slot.id \ 64
      while words.length <= word { words.push(0L) }
      words[word] = words[word] | (1L << (fact.slot.id % 64))
    }
    let mask = ""
    for word of words { mask += (if mask == "" then "" else ", ") + "UINT64_C(${unsigned(word)})" }
    let given = if mask == "" then "NULL, 0" else "(const uint64_t[]){${mask}}, ${words.length}"
    if later.length > 0 {
      set := fresh("given")
      if !isTuple(node.type_) { write("uint64_t ${set}[] = {${mask}};") }
      for line of later { write(line.replace("given_[", "${set}[")) }
      given = "${set}, ${words.length}"
    }
    // A tuple has no defaults, and its parts never change.
    if !isTuple(node.type_) { write("${support.structHelper(key, "defaults")}(${if pointer then name else "&" + name}, ${given});") }
    own(node.type_, name)
    return Value { type_: node.type_, code: name, temp: name }
  }

  private arrayValue(node: ArrayValue): Value {
    element := node.type_.args[0]
    descriptor := support.element(element)
    count := node.elements.length
    if count > 0 && node.elements.every(=> isConstant(it)) {
      let items = ""
      for item of node.elements { items += (if items == "" then "" else ", ") + emit(item).code }
      return save(node.type_, "inca_array_of(${descriptor}, (${spell(element)}[]){${items}}, ${count})")
    }
    array := save(node.type_, "inca_array_new(${descriptor}, ${count})")
    for item of node.elements {
      code := take(emit(item))
      name := fresh("t")
      write("${declare(element, name)} = ${code};")
      write("inca_array_push(${array.code}, &${name});")
    }
    return array
  }

  private mapValue(node: MapValue): Value {
    descriptor := if node.type_.kind == .Set then "NULL" else support.element(node.type_.args[1])
    map := save(node.type_, "inca_map_new(${support.element(node.type_.args[0])}, ${descriptor}, ${node.keys.length})")
    for index of 0..<node.keys.length {
      let items: Operand[] = [(): Value => emit(node.keys[index])]
      if index < node.values.length { items.push((): Value => emit(node.values[index])) }
      putEntry(map.code, operands(items))
    }
    return map
  }

  // Moves a key, and a value unless it is a set, into the map.
  private putEntry(map: string, values: Value[]): none {
    if dead { return }
    let names: string[] = []
    let codes_: string[] = []
    for value of values { codes_.push(take(value)) }
    for index of 0..<values.length {
      name := fresh("t")
      write("${declare(values[index].type_, name)} = ${codes_[index]};")
      names.push(name)
    }
    write("inca_map_put(${map}, &${names[0]}, ${if names.length > 1 then "&" + names[1] else "NULL"});")
  }

  private mapCall(node: MapCall): Value {
    let items: Operand[] = [(): Value => emit(node.map)]
    for argument of node.args { items.push((): Value => emit(argument)) }
    values := operands(items)
    if dead { return nothing(node.type_) }
    case node.action {
      .Has -> { return Value { type_: node.type_, code: "(inca_map_find(${values[0].code}, &${address(values[1])}) != NULL)", risk: 3 } }
      .Get -> {
        found := fresh("p")
        value := node.type_.args[0]
        name := fresh("t")
        write("void *${found} = inca_map_find(${values[0].code}, &${address(values[1])});")
        write("${declare(node.type_, name)};")
        write("${name}.ok = ${found} != NULL;")
        write("if (${found}) {")
        write("  ${name}.value = *(${support.pointerTo(value)})${found};")
        retained := support.retain(stored(value), name + ".value")
        if retained != "" { write("  " + retained) }
        write("} else {")
        write("  ${name}.error = ${support.literal("Map key not found")};")
        write("}")
        own(node.type_, name)
        return Value { type_: node.type_, code: name, temp: name }
      }
      _ -> { }
    }
    // Releasing an old value can run a destructor, which could free the map.
    map := if values[0].risk >= 3 then hold(values[0]) else values[0]
    if node.action == .Delete { write("inca_map_delete(${map.code}, &${address(values[1])});") }
    else { putEntry(map.code, values.slice(1, values.length)) }
    return nothing(node.type_)
  }

  // ---- Functions as values ----

  private lambda(node: LambdaNode): Value {
    type_ := node.type_
    name := lambdaCode(support, node)
    if node.captures.length == 0 && node.this_ == none { return Value { type_, code: "(&${name}_value)", permanent: true } }
    let parts: string[] = []
    for capture of node.captures {
      if value := capture.value { parts.push(take(emit(value))) }
      else if capture.local.shared {
        cell := cells.get(capture.local.id)!
        write("INCA_RETAIN_PRESENT(${cell});")
        parts.push(cell)
      } else { parts.push(take(Value { type_: capture.local.type_, code: places.get(capture.local.id)!, risk: 3 })) }
    }
    if this_ := node.this_ { parts.push(take(Value { type_: this_, code: thisPlace(this_), risk: 3 })) }
    if dead { return nothing(type_) }
    env := fresh("t")
    write("${name} *${env} = inca_new(&${name}_type, sizeof(${name}));")
    write("${env}->function.call = (void (*)(void))${name}_call;")
    for index of 0..<parts.length { write("${env}->${if index < node.captures.length then "c${index}" else "self"} = ${parts[index]};") }
    return save(type_, "&${env}->function")
  }

  // Lets a lambda's body reach what it captured.
  openEnvironment(node: LambdaNode, name: string): none {
    if node.captures.length == 0 && node.this_ == none { return }
    write("${name} *env = (${name} *)function;")
    for index of 0..<node.captures.length {
      local := node.captures[index].local
      if local.shared {
        cells.set(local.id, "env->c${index}")
        places.set(local.id, "env->c${index}->value")
      } else { places.set(local.id, "env->c${index}") }
    }
    if node.this_ != none { self = "env->self" }
  }

  private valueCall(node: ValueCall): Value {
    let items: Operand[] = [(): Value => emit(node.callee)]
    for argument of node.args { items.push((): Value => emit(argument)) }
    values := operands(items)
    if dead { return nothing(node.type_) }
    function_ := if values[0].risk >= 3 || !isSimpleName(values[0].code) then hold(values[0]) else values[0]
    let list = ""
    let outName = ""
    if result := storage(node.type_) && result.holdsStruct() {
      outName = fresh("t")
      write("${declare(node.type_, outName)};")
      list = "&${outName}, "
    }
    list += function_.code
    for index of 0..<node.args.length { list += ", " + argumentCode(values[index + 1], stored(node.args[index].type_)) }
    call := "((${support.signature(node.callee.type_, "(*)", [])})${function_.code}->call)(${list})"
    if outName != "" || node.type_.kind == .None || node.type_.kind == .Never {
      write("${call};")
      if node.type_.kind == .Never { write("__builtin_unreachable();"); dead = true }
      if outName == "" { return nothing(node.type_) }
      own(node.type_, outName)
      return Value { type_: node.type_, code: outName, temp: outName }
    }
    return save(node.type_, call)
  }

  // The callee must not be able to free or change what it was lent.
  private argumentCode(value: Value, type_: ValueType): string {
    if type_.holdsStruct() { return "&" + (if value.risk >= 3 then hold(value) else value).code }
    return (if value.risk >= 3 && isCounted(value) then hold(value) else value).code
  }

  // ---- Places that can be stored to ----

  // The parts of a place that must be evaluated, in order. Struct fields and
  // elements are reached in place rather than copied.
  private placeOperands(node: Node, items: Operand[]): none {
    case node {
      n: LocalValue -> { if n.type_.kind == .Struct { found.add(n.local.id) } }
      n: GlobalValue -> { }
      n: ThisValue -> { }
      n: FieldValue -> {
        if n.owner.kind == .Struct { placeOperands(n.object, items) } else { items.push((): Value => emit(n.object)) }
      }
      n: IndexValue -> {
        items.push((): Value => emit(n.object))
        items.push((): Value => emit(n.index))
      }
      _ -> { items.push((): Value => pin(emit(node), false)) }
    }
  }

  // `next` holds the position of the next unused operand.
  private buildPlace(node: Node, values: Value[], next: int[]): string {
    take_ := (): Value => { next[0] += 1; return values[next[0] - 1] }
    case node {
      n: LocalValue -> { return places.get(n.local.id)! }
      n: GlobalValue -> { return emit(n).code }
      n: ThisValue -> { return thisPlace(n.type_) }
      n: FieldValue -> {
        object := if n.owner.kind == .Struct then Value { type_: n.owner, code: buildPlace(n.object, values, next) } else take_()
        return field(n, object).code
      }
      n: IndexValue -> {
        array := take_()
        return element(n, array, take_()).code
      }
      _ -> { return take_().code }
    }
  }

  // ---- Statements ----

  steps(items: Step[]): none { for step of items { if dead { return }; statement(step) } }

  private block(items: Step[]): Lines => capture((): none => { steps(items) })

  private declareLocal(local: Local, code: string): none {
    name := localName(local)
    if local.shared {
      cell := support.cell(local.type_)
      write("${cell} *${name} = inca_new(&${cell}_type, sizeof(${cell}));")
      write("${name}->value = ${code};")
      scopes[scopes.length - 1].push(Owned { name, type_: runtimePointer("inca_object") })
      cells.set(local.id, name)
      places.set(local.id, name + "->value")
      return
    }
    write("${declare(local.type_, name)} = ${code};")
    own(local.type_, name)
    places.set(local.id, name)
  }

  private statement(step: Step): none {
    case step {
      s: Declare -> {
        let code = ""
        inScope((): none => { code = lasting(s.local.type_, take(emit(s.value))) })
        if !dead { declareLocal(s.local, code) }
      }
      s: Evaluate -> {
        inScope((): none => {
          value := emit(s.value)
          // Reads such as `a[i]` can still panic.
          if value.code.contains("(") && !dead { write("(void)${value.code};") }
        })
      }
      s: Assign -> { inScope((): none => { assign(s) }) }
      s: Update -> { inScope((): none => { update(s) }) }
      s: If -> {
        branches(s.clauses, (): none => { steps(s.then_) }, (failurePlace: string): none => {
          if failure := s.failure { bind(failure, failurePlace) }
          steps(s.else_)
        }, s.else_.length > 0, true)
      }
      s: Guard -> { guard(s) }
      s: CaseStep -> {
        cases(s.subject, s.local, s.arms.map<PatternTest[]>((arm): PatternTest[] => arm.tests), s.arms.map<Local | none>((arm): Local | none => arm.binding), (index: int): none => { steps(s.arms[index].body) })
      }
      s: While -> { while_(s) }
      s: ForRange -> { forRange(s) }
      s: ForArray -> { forArray(s) }
      s: ForMap -> { forMap(s) }
      s: Return -> { inScope((): none => { return_(s) }) }
      s: Leave -> { jump("${if s.again then "next" else "done"}${s.loop}", loopDepths.get(s.loop)!) }
      s: Yield -> {
        target := yielding[yielding.length - 1]
        inScope((): none => {
          fill(target.slot, s.value)
          jump(target.label, target.depth)
        })
      }
      s: Group -> {
        inner := block(s.body)
        write("{")
        writeAll(inner)
        write("}")
        if inner.dead { dead = true }
      }
    }
  }

  // Scalars computed from temporaries must be read before those are released.
  private lasting(type_: Type, code: string): string {
    if scopes[scopes.length - 1].length == 0 || isSimpleName(code) || dead { return code }
    name := fresh("t")
    write("${declare(type_, name)} = ${code};")
    return name
  }

  private assign(step: Assign): none {
    let items: Operand[] = []
    placeOperands(step.target, items)
    items.push((): Value => emit(step.value))
    values := operands(items)
    if dead { return }
    code := take(values[values.length - 1])
    place := buildPlace(step.target, values, [0])
    type_ := stored(step.target.type_)
    if !support.owns(type_) { write("${place} = ${code};"); return }
    // The old value goes last: releasing it can free a great deal.
    old := fresh("t")
    write("${declare(step.target.type_, old)} = ${place};")
    write("${place} = ${code};")
    write(support.release(type_, old))
  }

  private update(step: Update): none {
    let items: Operand[] = []
    placeOperands(step.target, items)
    target := step.target.type_
    text := target.kind == .String
    items.push((): Value => emit(step.value))
    values := operands(items)
    if dead { return }
    value := values[values.length - 1].code
    let place = buildPlace(step.target, values, [0])
    if !isSimple(place) {
      pointer := fresh("p")
      spelling := spell(target)
      write("${spelling}${if spelling.endsWith("*") then "*" else " *"}${pointer} = &${place};")
      place = "(*${pointer})"
    }
    if text { write("${place} = inca_append(${place}, ${value});"); return }
    working := spell(step.type_)
    cast := (type_: Type, code: string): string => if type_.is_(step.type_) then code else "((${working})${code})"
    shift := step.operator == "<<" || step.operator == ">>" || step.operator == ">>>"
    right := if shift then "((int32_t)${value})" else cast(step.value.type_, value)
    code := binary(step.operator, step.type_, cast(target, place), right, step.line)
    write("${place} = ${if target.is_(step.type_) then code else "(${spell(target)})${code}"};")
  }

  private guard(step: Guard): none {
    let code = ""
    inScope((): none => {
      subject := pin(emit(step.value), true)
      if dead { return }
      found := present(step.value.type_, subject.code)
      else_ := capture((): none => {
        if failure := step.failure {
          // A present none has no error to bind.
          mixed := failure.type_.kind == .Optional && !step.value.type_.args[1].is_(failure.type_)
          error := "${subject.code}.error"
          let place = error
          if mixed {
            place = fresh("t")
            write("${declare(failure.type_, place)} = ${if isNullable(failure.type_) then "${subject.code}.ok ? NULL : ${error}" else "{.has = !${subject.code}.ok, .value = ${error}}"};")
          }
          bind(failure, place)
        }
        steps(step.else_)
      })
      writeIf(found.test, Lines { lines: [], dead: false }, else_)
      if binding := step.binding {
        // Past the test only the present value is left, so it can move out.
        if temp := subject.temp && support.owns(stored(binding.type_)) && release(temp) { code = found.place }
        else { code = lasting(binding.type_, take(Value { type_: binding.type_, code: found.place, risk: 3 })) }
      }
    })
    if binding := step.binding && !dead { declareLocal(binding, code) }
  }

  private return_(step: Return): none {
    value := step.value else { leave(""); return }
    if local := value as LocalValue {
      // Returning a local the function owns: move it instead of copying.
      name := places.get(local.local.id)!
      if scopes.some((scope): bool => scope.some((item): bool => item.name == name)) {
        let code = name
        if result := this.result && result.holdsStruct() { write("*out = ${name};"); code = "" }
        leave(code, name)
        return
      }
    }
    let code = take(emit(value))
    if dead { return }
    type_ := this.result else { leave(""); return }
    if type_.holdsStruct() { write("*out = ${code};"); leave(""); return }
    if scopes.some((scope): bool => scope.length > 0) && !isSimpleName(code) {
      name := fresh("t")
      write("${declarator(type_, name)} = ${code};")
      code = name
    }
    leave(code)
  }

  private leave(code: string, moved: string = ""): none {
    releaseFrom(0, moved)
    write(if code == "" then "return;" else "return ${code};")
    dead = true
  }

  // ---- Loops ----

  private while_(step: While): none {
    next := "next${step.id}"
    done := "done${step.id}"
    loopDepths.set(step.id, scopes.length)
    endless := step.clauses.length == 0 || (step.clauses.length == 1 && isTrue(step.clauses[0].value))
    simple_ := step.clauses.length == 1 && step.clauses[0].binding == none
    write("for (;;) {")
    inner := capture((): none => {
      if endless || simple_ {
        if !endless {
          test := settled(step.clauses[0].value)
          write("if (${negate(test)}) break;")
        }
        body := block(step.body)
        write("{")
        writeAll(body)
        write("}")
        if body.dead { dead = true }
      } else {
        depth := scopes.length
        branches(step.clauses, (): none => {
          steps(step.body)
          jump(next, depth)
        }, (_: string): none => { }, false, true)
        write("break;")
        dead = true
      }
      mark(next)
      steps(step.update)
    })
    writeAll(inner)
    write("}")
    if endless { dead = true }
    steps(step.then_)
    mark(done)
  }

  private forRange(step: ForRange): none {
    index := "i${step.id}"
    limit := "n${step.id}"
    inScope((): none => {
      let inclusive = false
      if range := step.range as RangeValue {
        values := pair(range.start, range.end)
        inclusive = range.inclusive
        write("int64_t ${index} = ${values[0].code}, ${limit} = ${values[1].code};")
      } else {
        range := emit(step.range)
        write("int64_t ${index} = ${range.code}.lower, ${limit} = ${range.code}.upper;")
      }
      if dead { return }
      loopDepths.set(step.id, scopes.length)
      body := capture((): none => {
        name := localName(step.local)
        write("int32_t ${name} = (int32_t)${index};")
        places.set(step.local.id, name)
        steps(step.body)
      })
      write("for (; ${index} ${if inclusive then "<=" else "<"} ${limit}; ${index}++) {")
      writeAll(body)
      loopEnd(step.id)
      write("}")
      steps(step.then_)
      mark("done${step.id}")
    })
  }

  private loopEnd(id: int): none { if usedLabels.has("next${id}") { write("next${id}:;") } }

  private forArray(step: ForArray): none {
    index := "i${step.id}"
    element := step.local.type_
    inScope((): none => {
      let array = emit(step.array)
      if dead { return }
      // The loop visits what was there at the start, whatever the body does.
      if step.array.type_.readonly_ || isArrayLiteral(step.array) { array = pin(array, true) }
      else { array = save(step.array.type_, "inca_array_slice(${array.code}, 0, INT32_MAX)") }
      loopDepths.set(step.id, scopes.length)
      body := capture((): none => {
        bindItem(step.local, "((${support.pointerTo(element)})${array.code}->data)[${index}]")
        steps(step.body)
      })
      write("for (int32_t ${index} = 0; ${index} < ${array.code}->length; ${index}++) {")
      writeAll(body)
      loopEnd(step.id)
      write("}")
      steps(step.then_)
      mark("done${step.id}")
    })
  }

  // Struct elements are used where they are; others are read once.
  private bindItem(local: Local, item: string): none {
    if local.name == "_" { return }
    if stored(local.type_).holdsStruct() {
      name := "e${local.id}"
      write("${support.pointerTo(local.type_)}${name} = &${item};")
      bind(local, "(*${name})")
    } else {
      name := localName(local)
      write("${declare(local.type_, name)} = ${item};")
      places.set(local.id, name)
    }
  }

  private forMap(step: ForMap): none {
    index := "i${step.id}"
    inScope((): none => {
      let map = emit(step.map)
      if dead { return }
      if step.map.type_.readonly_ { map = pin(map, true) }
      else { map = save(step.map.type_, "inca_map_clone(${map.code})") }
      loopDepths.set(step.id, scopes.length)
      body := capture((): none => {
        key := "k${step.id}"
        write("void *${key} = inca_map_key(${map.code}, ${index});")
        write("if (!${key}) continue;")
        bindItem(step.key, "(*(${support.pointerTo(step.key.type_)})${key})")
        if value := step.value { bindItem(value, "(*(${support.pointerTo(value.type_)})inca_map_value(${map.code}, ${index}))") }
        steps(step.body)
      })
      write("for (int32_t ${index} = 0; ${index} < ${map.code}->used; ${index}++) {")
      writeAll(body)
      loopEnd(step.id)
      write("}")
      steps(step.then_)
      mark("done${step.id}")
    })
  }

  // ---- Entry points ----

  parameters(function_: CheckedFunction): string {
    declaration := support.facts.function_(function_.key)!
    scopes.push([])
    return prototype(declaration, bindParameters(function_.params))
  }

  bindParameters(params: Local[]): string[] {
    let names: string[] = []
    for param of params {
      name := localName(param)
      names.push(name)
      stored_ := stored(param.type_)
      if stored_.holdsStruct() {
        if mutated.has(param.id) {
          copy := name + "_copy"
          write("${declare(param.type_, copy)} = *${name};")
          write(support.retain(stored_, copy))
          own(param.type_, copy)
          places.set(param.id, copy)
        } else { places.set(param.id, "(*${name})") }
      } else { places.set(param.id, name) }
    }
    return names
  }

  finish(): none { closeScope() }

  // Fills in the fields a construction left out.
  defaults(typeKey: string, items: CheckedDefault[]): none {
    for item of items {
      fact := support.facts.field(typeKey, item.name)!
      block_ := capture((): none => {
        code := take(emit(item.value))
        write("object->${fieldName(item.name)} = ${code};")
      })
      write("if (!INCA_GIVEN(given, words, ${fact.slot.id})) {")
      writeAll(block_)
      write("}")
    }
  }

  // The body of a function that supplies one omitted argument.
  argument(item: CheckedDefault): none { inScope((): none => { return_(Return { value: item.value }) }) }

  global(item: CheckedGlobal): none {
    if isCompileTime(item.value) { return }
    inScope((): none => {
      code := take(emit(item.value))
      write("${globalName(item.key)} = ${code};")
    })
  }
}

// ---- Whole functions -------------------------------------------------------

export function functionText(prototype_: string, lines: string[]): string {
  let text = "\n${prototype_} {\n"
  for line of lines { text += "  ${line}\n" }
  return text + "}\n"
}

// Struct locals that turn out to be changed in place need their own copy, so
// emission repeats until it knows them all.
export function emitBody(support: Support, result: ValueType | none, write: (body: BodyEmitter): string): string {
  let mutated: Set<int> = []
  while true {
    body := BodyEmitter { support, result, mutated }
    prototype_ := write(body)
    let complete = true
    for id of body.found { if !mutated.has(id) { mutated.add(id); complete = false } }
    if complete { return functionText(prototype_, body.lines) }
  }
}

// Writes a lambda's function, and a struct for what it captures, among the
// module's static data. Returns the name they share.
function lambdaCode(support: Support, node: LambdaNode): string {
  if name := support.lambdas.get(node) { return name }
  name := "lambda${support.lambdas.size}"
  support.lambdas.set(node, name)
  call := emitBody(support, storage(node.type_.result()), (body) => {
    body.scopes.push([])
    names := body.bindParameters(node.params)
    body.openEnvironment(node, name)
    body.steps(node.body)
    body.finish()
    return "static " + support.signature(node.type_, name + "_call", names)
  })
  if node.captures.length == 0 && node.this_ == none {
    support.data += call + "static inca_function ${name}_value = {{&inca_function_type, INCA_IMMORTAL}, (void (*)(void))${name}_call};\n"
    return name
  }
  let fields = ""
  let releases = ""
  for index of 0..<node.captures.length {
    local := node.captures[index].local
    if local.shared {
      fields += "  ${support.cell(local.type_)} *c${index};\n"
      releases += " INCA_RELEASE_PRESENT(env->c${index});"
      continue
    }
    type_ := storage(local.type_)!
    support.facts.use(type_)
    fields += "  ${declarator(type_, "c${index}")};\n"
    releases += " " + support.release(type_, "env->c${index}")
  }
  if this_ := node.this_ {
    type_ := storage(this_)!
    support.facts.use(type_)
    fields += "  ${declarator(type_, "self")};\n"
    releases += " " + support.release(type_, "env->self")
  }
  support.data += "\ntypedef struct {\n  inca_function function;\n${fields}} ${name};\n"
  support.data += "static void ${name}_drop(void *object) { ${name} *env = object;${releases} }\n"
  support.data += "static const inca_type ${name}_type = {\"function\", ${name}_drop};" + call
  return name
}

function localName(local: Local): string => "v${local.id}_${local.name}"

function codes(values: Value[]): string {
  let list = ""
  for value of values { list += (if list == "" then "" else ", ") + value.code }
  return list
}

function worst(values: Value[]): int {
  let risk = 0
  for value of values { if value.risk > risk { risk = value.risk } }
  return risk
}

// Whether repeating the expression costs next to nothing.
function isSimple(code: string): bool {
  if code == "NULL" { return true }
  inner := if code.startsWith("(*") && code.endsWith(")") then code.substring(2, code.length - 1) else code
  for index of 0..<inner.length {
    c := inner[index]
    if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '.' || c == '-' || c == '>') { return false }
  }
  return true
}

function isSimpleName(code: string): bool => isSimple(code) && !code.contains(".") && !code.contains(">") && !code.contains("(")

// Drops parentheses around a whole condition; compilers warn about them.
function bare(code: string): string {
  if !code.startsWith("(") { return code }
  let depth = 0
  for index of 0..<code.length {
    if code[index] == '"' { return code }
    if code[index] == '(' { depth += 1 }
    if code[index] == ')' {
      depth -= 1
      if depth == 0 { return if index == code.length - 1 then code.substring(1, index) else code }
    }
  }
  return code
}

function negate(test: string): string => "!(${bare(test)})"

function isTrue(node: Node): bool {
  literal := node as ScalarLiteral else { return false }
  return literal.text == "true"
}

function isArrayLiteral(node: Node): bool => case node {
  _: ArrayValue -> true
  _ -> false
}

function isConstant(node: Node): bool => case node {
  _: ScalarLiteral | TextLiteral | EnumValue -> true
  _ -> false
}

function unsigned(value: long): string {
  // Prints the top bit as part of the number.
  let digits = ""
  let rest = value
  for _ of 0..<16 {
    digit := int(rest & 15L)
    digits = "0123456789abcdef".substring(digit, digit + 1) + digits
    rest = rest >>> 4
  }
  while digits.startsWith("0") && digits.length > 1 { digits = digits.substring(1) }
  return "0x" + digits
}
