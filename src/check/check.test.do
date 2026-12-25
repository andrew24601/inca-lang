// Programs the checker must reject, and what it says about them.

import { Assert } from "std/assert"
import { ModuleResolver } from "../syntax/resolver"
import { Diagnostic, SourceFile } from "../syntax/semantic"
import { checkProgram } from "./check"
import { loadProgram } from "./program"

function errorsIn(sources: SourceFile[]): string {
  loader := (path: string): Result<SourceFile | none, Diagnostic> => Success(none)
  program := loadProgram(ModuleResolver { sources, loader }, "/main.inca")
  _ := checkProgram(program)
  let text = ""
  for item of program.diagnostics { text += (if text == "" then "" else "; ") + "${item.span.start.line}: ${item.message}" }
  return text
}

function errors(source: string): string => errorsIn([SourceFile { path: "/main.inca", source }])

// Checks statements inside main(), which starts on line 1.
function inMain(body: string): string => errors("function main(): none { " + body + " }")

export function testAcceptsACorrectProgram(): none {
  Assert.equal(inMain("let x = 1; x += 2; println(x)"), "")
}

export function testNames(): none {
  Assert.equal(inMain("println(missing)"), "1: Unknown name \"missing\"")
  Assert.equal(inMain("x := 1; x := 2"), "1: \"x\" is already declared in this scope")
  Assert.equal(errors("function f(): none {}"), "1: The entry module needs a main() function")
}

export function testMutability(): none {
  Assert.equal(inMain("x := 1; x = 2"), "1: \"x\" cannot be reassigned; declare it with \"let\"")
  Assert.equal(errors("class A { n: int }\nfunction main(): none { a := A(1); a.n = 2 }"), "2: Field \"n\" cannot be reassigned; declare it with \"let\"")
  Assert.equal(errors("function f(a: readonly int[]): none { a[0] = 1 }\nfunction main(): none {}"), "1: A readonly collection cannot be changed")
}

export function testTypes(): none {
  Assert.equal(inMain("x: int := \"a\""), "1: Expected int, got string")
  Assert.equal(inMain("println(1 / 2)"), "1: \"/\" needs a floating-point operand; use \"\\\" for integer division")
  Assert.equal(inMain("x: int | none := 1; y: int := x"), "1: Expected int, got int | none")
  Assert.equal(inMain("println(\"a\" + 1)"), "1: \"+\" cannot be applied to string and int")
  Assert.equal(errors("struct S { inner: S | none }\nfunction main(): none {}"), "1: Struct \"S\" contains itself; use a class or an array")
}

export function testReturns(): none {
  Assert.equal(errors("function f(x: int): int { if x > 0 { return 1 } }\nfunction main(): none {}"), "1: \"f\" can end without returning a value")
  Assert.equal(errors("function f(): int { while true { } }\nfunction main(): none {}"), "")
}

export function testAbsenceAndResults(): none {
  f := "function f(): Result<int, string> => Success(1)\n"
  Assert.equal(errors(f + "function main(): none { f() }"), "2: This Result must be used; handle it, or discard it with \"_ :=\"")
  Assert.equal(errors(f + "function main(): none { x := f() else { println(\"\") } }"), "2: The else block must leave the enclosing scope")
  Assert.equal(errors(f + "function main(): none { try x := f() }"), "2: \"try\" needs the function to return a Result")
}

export function testCaseCoverage(): none {
  e := "enum E { A, B, C }\n"
  Assert.equal(errors(e + "function main(): none { x := E.A; case x { .A -> { } } }"), "2: case does not cover B, C")
  Assert.equal(errors(e + "function main(): none { x := E.A; case x { .A -> { } _ -> { } } }"), "")
  Assert.equal(inMain("case 3 { 3 -> { } }"), "1: case does not cover every int; add \"_\"")
}

export function testModules(): none {
  Assert.equal(errorsIn([
    SourceFile { path: "/main.inca", source: "import { hidden } from \"./other\"\nfunction main(): none {}" },
    SourceFile { path: "/other.inca", source: "function hidden(): none {}" },
  ]), "1: \"./other\" does not export \"hidden\"")
  Assert.equal(errorsIn([
    SourceFile { path: "/main.inca", source: "function main(): none {}" }, SourceFile { path: "/main.do", source: "" },
  ]), "1: This module also exists as \"main.do\"")
  Assert.equal(errors("import { x } from \"./gone\"\nfunction main(): none {}"), "1: Cannot find module \"./gone\"")
}

export function testModuleValuesAreLiterals(): none {
  message := "A module value must be built from literals; do this work in main() or a function it calls"
  Assert.equal(errors("function f(): int => 1\nx := f()\nfunction main(): none {}"), "2: " + message)
  Assert.equal(errors("function f(): int => 1\nclass A { n: int = f() }\nx := A {}\nfunction main(): none {}"), "3: " + message)
  Assert.equal(errors("A := 2\nB := A * 3\nfunction main(): none {}"), "")
}

export function testImplementsIsRequired(): none {
  begin := "interface I { f(): int }\n"
  plain := begin + "class A { f(): int => 1 }\n"
  hint := "; A has its members, but does not say \"implements I\""
  Assert.equal(errors(plain + "function main(): none { a: I := A {} }"), "3: Expected I, got A${hint}")
  Assert.equal(errors(plain + "function main(): none { a: I | none := A {} }"), "3: Expected I | none, got A${hint}")
  Assert.equal(errors(plain + "function g<T: I>(x: T): int => x.f()\nfunction main(): none { _ := g(A {}) }"), "4: A cannot be T, which must be I${hint}")
  Assert.equal(errors(plain + "function g(i: I): bool => case i { _: A -> true, _ -> false }\nfunction main(): none {}"), "3: I is never A${hint}")
  // A class that merely looks alike is no part of an exhaustive case.
  Assert.equal(errors(plain + "class B implements I { f(): int => 2 }\nfunction g(i: I): int => case i { _: B -> 1 }\nfunction main(): none {}"), "")
  // Structs name the bounds that they meet.
  Assert.equal(errors(begin + "struct S implements I { f(): int => 1 }\nstruct T { f(): int => 1 }\nfunction g<X: I>(x: X): int => x.f()\nfunction main(): none { _ := g(S {}); _ := g(T {}) }"),
    "5: T cannot be X, which must be I; T has its members, but does not say \"implements I\"")
  // One interface becomes another only by asking.
  both := begin + "interface J { f(): int }\nclass A implements I, J { f(): int => 1 }\n"
  Assert.equal(errors(both + "function g(i: I): J => i\nfunction main(): none {}"), "4: Expected J, got I")
  Assert.equal(errors(both + "function g(i: I): Result<J, string> => i as J\nfunction main(): none {}"), "")
  // Each instance has the interface with its own arguments.
  generic := "interface R<T> { get(): T }\nclass C<T> implements R<T> { v: T; get(): T => v }\n"
  Assert.equal(errors(generic + "function main(): none { r: R<int> := C<int> { v: 1 } }"), "")
  Assert.equal(errors(generic + "function main(): none { r: R<string> := C<int> { v: 1 } }"), "3: Expected R<string>, got C<int>")
  Assert.equal(errors("interface R<T> { get(): T }\nclass C<T> implements R<T> { v: T }\nfunction main(): none { c := C<int> { v: 1 } }"), "2: C<int> does not implement R<int>: has no method \"get\"")
  Assert.equal(errors(begin + "class A implements A { f(): int => 1 }\nfunction main(): none {}"), "2: A is not an interface")
}

export function testInterfaces(): none {
  i := "interface I { name: string; let n: int; f(x: int): int }\n"
  Assert.equal(errors(i + "class A implements I { name: string; n: int; f(x: int): int => x }\nfunction main(): none {}"), "2: A does not implement I: field \"n\" must be declared with \"let\"")
  Assert.equal(errors(i + "class A { name: string }\nfunction main(): none { a: I := A(\"\") }"), "3: Expected I, got A")
  two := "interface N { f(): int }\nclass A implements N { f(): int => 1 }\nclass B implements N { f(): int => 2 }\n"
  Assert.equal(errors(two + "function g(n: N): int => case n { _: A -> 1 }\nfunction main(): none {}"), "4: case does not cover B")
  Assert.equal(errors(two + "function g(n: N): int => case n { _: A -> 1, _: B -> 2 }\nfunction main(): none {}"), "")
  Assert.equal(errors("interface I { f(x: int = 1): int }\nfunction main(): none {}"), "1: Defaults on interface methods are not supported yet")
  // An instance found while checking counts as an implementor too.
  Assert.equal(errors(two + "class C<T> implements N { f(): int => 3 }\nfunction g(n: N): int => case n { _: A -> 1, _: B -> 2 }\nfunction main(): none { println(C<int> {}.f()) }"), "5: case does not cover C<int>")
}

export function testUnions(): none {
  Assert.equal(inMain("x: int | string := true"), "1: Expected int | string, got bool")
  Assert.equal(inMain("x: int | string := 1; case x { _: int -> { } }"), "1: case does not cover string")
  Assert.equal(inMain("x: int | string := 1; println((x as bool)!)"), "1: int | string is never bool")
  Assert.equal(errors("class A { n: int }\nclass B { s: string }\nfunction f(x: A | B): int => x.n\nfunction main(): none {}"), "3: B has no member \"n\"")
}

export function testLambdas(): none {
  Assert.equal(inMain("f := (x) => x"), "1: Cannot tell the type of \"x\"; add a type annotation")
  Assert.equal(inMain("println([1].map((index, value) => value))"), "1: \"index\" is out of position")
  Assert.equal(inMain("x := 1; f := (): none => { x = 2 }"), "1: \"x\" cannot be reassigned; declare it with \"let\"")
  Assert.equal(inMain("f := (x: int): int => x; println(f(\"a\"))"), "1: Expected int, got string")
}

export function testGenerics(): none {
  Assert.equal(errors("function f<T>(): int => 1\nfunction main(): none { println(f()) }"), "2: Cannot tell the type arguments of \"f\"; write them as f<...>(...)")
  Assert.equal(errors("function f<T: int | long>(x: T): T => x\nfunction main(): none { println(f(1.5)) }"), "2: double cannot be T, which must be int | long")
  Assert.equal(errors("class A<T> { x: T }\nfunction main(): none { a: A := A<int>(1) }"), "2: \"A\" takes 1 type argument, got 0")
}

export function testCollectionKeysAndWeak(): none {
  Assert.equal(inMain("m: Map<double, int> := {}"), "1: double cannot be a map key")
  Assert.equal(inMain("m := { 1.5: 2 }"), "1: double cannot be a map key")
  Assert.equal(inMain("m: ReadonlyMap<int, int> := { 1: 2 }; m[1] = 3"), "1: A readonly collection cannot be changed")
  Assert.equal(errors("class A { let w: weak int | none = none }\nfunction main(): none {}"), "1: int | none cannot be held weakly")
  Assert.equal(errors("class A { n: int }\nfunction f(a: weak A): int => a.n\nfunction main(): none {}"), "2: The object may be gone; use \"?.\", \"!.\" or bind it first")
  Assert.equal(errors("struct S { let x: int = 0 }\nfunction f(): S => S {}\nfunction main(): none { f().x = 1 }"), "3: This would change a temporary copy")
}

export function testUnsupportedFeaturesSaySo(): none {
  Assert.equal(errors("async function f(): none { }\nfunction main(): none {}") != "", true)
  Assert.equal(errors("interface I { static make(): int }\nfunction main(): none {}"), "1: Static interface members are not supported yet")
}

export function testConstructors(): none {
  class_ := "class A { let n: int\n static constructor(x: int, y: int = 1): A => A { n: x + y } }\n"
  Assert.equal(errors(class_ + "function main(): none { println(A(1).n + A { x: 2 }.n) }"), "")
  Assert.equal(errors(class_ + "function main(): none { println(A { n: 2 }.n) }"), "3: \"A\" has no parameter \"n\"; 3: \"A\" needs an argument for \"x\"")
  Assert.equal(errors("class A { constructor(x: int): A => A {} }\nfunction main(): none {}"), "1: A constructor must be static and return A, or a Result with it")
  Assert.equal(errors("class A { static constructor(x: int): int => x }\nfunction main(): none {}"), "1: A constructor must be static and return A, or a Result with it")
}

export function testCallerAndStreams(): none {
  Assert.equal(inMain("x := @caller"), "1: \"@caller\" can only be the default of a parameter or field")
  Assert.equal(errors("class A { next(): bool => false }\nfunction main(): none { a := A {}; for x of a { } }"), "2: Cannot loop over A, which lacks next(): bool or value()")
  Assert.equal(errors("class A { next(): bool => false; value(): int => 1 }\nfunction main(): none { a := A {}; for x of a { println(x) } }"), "")
}

export function testEnumLookups(): none {
  enum_ := "enum E { One = 1, Two = 2 }\n"
  Assert.equal(errors(enum_ + "function main(): none { x: E | none := E.fromValue(1); y: E | none := E.fromName(\"Two\") }"), "")
  Assert.equal(errors(enum_ + "function main(): none { x := E.fromValue(\"a\") }"), "2: Expected int, got string")
}

export function testPackagesNotWrittenYet(): none {
  Assert.equal(errors("import { x } from \"std/http\"\nfunction main(): none {}"), "1: There is no package \"std/http\" yet")
}

export function testCaughtPanics(): none {
  Assert.equal(inMain("r: Result<int, string> := catchPanic(=> 1)"), "")
  Assert.equal(inMain("r := catchPanic(1)"), "1: catchPanic takes a function without parameters")
  Assert.equal(inMain("r := catchPanic((n: int): int => n)"), "1: catchPanic takes a function without parameters")
}

export function testElseBlocks(): none {
  maybe := "function f(): int | none => none\n"
  Assert.equal(errors(maybe + "function main(): none { x := f() else { println(1) } }"), "2: The else block must leave the enclosing scope")
  Assert.equal(errors(maybe + "function main(): none { _ := f() else { println(1) } }"), "")
  // A none that is present reaches the block too, so there may be no error.
  Assert.equal(errors("function f(): Result<int | none, string> => Success(none)\nfunction g(): string { x := f() else error { return error }; return \"\" }\nfunction main(): none {}"), "2: Expected string, got string | none")
}

export function testReadonlyIsDeep(): none {
  box := "class A { readonly items: int[][] = []; readonly names: Map<string, int> = {} }\n"
  Assert.equal(errors(box + "function main(): none { a := A {}; a.items.push([1]) }"), "2: \"push\" needs a mutable array")
  Assert.equal(errors(box + "function main(): none { a := A { items: [[1]] }; a.items[0][0] = 2 }"), "2: A readonly collection cannot be changed")
  Assert.equal(errors(box + "function main(): none { a := A {}; a.names.set(\"x\", 1) }"), "2: \"set\" needs a mutable map")
  Assert.equal(errors("readonly XS = [1, 2]\nfunction main(): none { XS.push(3) }"), "2: \"push\" needs a mutable array")
  Assert.equal(inMain("readonly xs = [1, 2]; xs.push(3)"), "1: \"push\" needs a mutable array")
  Assert.equal(inMain("readonly xs = [1, 2]; ys: readonly int[] := xs; readonly m = { \"a\": 1 }; println(m.size + ys[0])"), "")
  Assert.equal(inMain("xs := [1]; readonly ys = xs; xs.push(2); zs: readonly int[] := ys; println(zs[1])"), "")
  Assert.equal(inMain("xs := [1]; readonly ys = xs; ys.push(2)"), "1: \"push\" needs a mutable array")
}

export function testFieldsTypedByTheirValue(): none {
  source := "enum Kind { One, Two }\nclass Pool { let size: int = 0; let kind = Kind.One; static start(): Pool => Pool {} }\nfunction make(): Pool => Pool {}\nreadonly LIMIT = 5\n"
  Assert.equal(errors(source + "class A { let a = Pool {}; let b = make(); let c = LIMIT; let d = make().size; let e = Pool.start(); let f = -1 }\nfunction main(): none { a := A {}; a.a.size = a.b.size + a.c + a.d + a.e.size + a.f; a.c = 6; a.a.kind = .Two }"), "")
  Assert.equal(errors("class A { let a = 1 + 2 }\nfunction main(): none {}"), "1: Field \"a\" needs a type")
  Assert.equal(errors("class A { kind: \"a\" }\nfunction main(): none { a := A { kind: \"b\" } }"), "2: \"kind\" always has its declared value")
  Assert.equal(errors("class A { let kind = \"a\" }\nfunction main(): none { a := A { kind: \"b\" } }"), "")
}

export function testSpread(): none {
  source := "class P { x: int; y: int; private hidden: int = 0 }\nclass Q { x: int; y: string }\n"
  Assert.equal(errors(source + "function main(): none { p := P { x: 1, y: 2 }; q := P { ...p, y: 3 }; r := Q { ...p, y: \"a\" } }"), "")
  Assert.equal(errors(source + "function main(): none { p := P { x: 1, y: 2 }; r := Q { ...p } }"), "3: Expected string, got int")
  Assert.equal(errors("class A { x: int }\nclass B { x: int; y: int }\nfunction main(): none { a := A { x: 1 }; b := B { ...a } }"), "3: B needs a value for \"y\"")
  Assert.equal(inMain("xs := [1]; ys: Result<int, string> := Success(1)"), "")
  Assert.equal(errors(source + "function main(): none { r := Q { ...5, y: \"a\" } }"), "3: Only the fields of a class, struct or interface can be spread, got int")
}

export function testSerialValues(): none {
  Assert.equal(inMain("v: SerialValue := { a: [1, \"x\", none, 2.5, { b: true }] }; o: SerialObject := { c: v }; println(v == none)"), "")
  Assert.equal(inMain("xs := [1]; v: SerialValue := xs"), "1: Expected SerialValue, got int[]")
  Assert.equal(inMain("v: SerialValue := 1; println(v == 1)"), "1: \"==\" cannot be applied to SerialValue and int")
  Assert.equal(inMain("v: SerialValue := 1; case v { none -> { }, _: bool -> { }, _: double -> { }, _: string -> { } }"), "1: case does not cover readonly SerialValue[], readonly byte[], ReadonlyMap<string, SerialValue>")
  Assert.equal(inMain("v: SerialValue := 1; n: int := (v as int)!; s: string := v"), "1: Expected string, got SerialValue")
}

// Enough of the real prelude to generate JSON for objects.
readonly SERIAL_PRELUDE = `function encodeObject<T>(value: T): SerialObject => panic("")
function encodeVariant<T>(value: T): SerialValue => panic("")
function decodeObject<T>(json: SerialValue, lenient: bool): Result<T, string> => panic("")
function decodeVariant<T>(json: SerialValue, lenient: bool): Result<T, string> => panic("")
`
function jsonErrors(source: string): string =>
  errorsIn([SourceFile { path: "/@std/prelude.inca", source: SERIAL_PRELUDE }, SourceFile { path: "/main.inca", source }])

export function testGeneratedJson(): none {
  Assert.equal(jsonErrors("class A { n: int; next: A | none = none }\nfunction main(): none { a := A.fromSerialValue({ n: 1 })!; o := a.toSerialObject() }"), "")
  Assert.equal(jsonErrors("class A { run: (): int }\nfunction main(): none { o := (A { run: => 1 }).toSerialObject() }"), "1: \"A\" is written as JSON, but its field \"run\" cannot be: (): int has no JSON form")
  Assert.equal(jsonErrors("class A { m: Map<int, int> }\nfunction main(): none { a := A.fromSerialValue(none) }"), "1: \"A\" is read from JSON, but its field \"m\" cannot be: JSON objects have string keys, not int")
  Assert.equal(jsonErrors("class A { e: int | double = 1 }\nfunction main(): none { a := A.fromSerialValue(none) }"), "1: \"A\" is read from JSON, but its field \"e\" cannot be: int and double cannot be told apart")
  Assert.equal(jsonErrors("class A { x: int; static constructor(x: int): A => A { x } }\nfunction main(): none { o := A(1).toSerialObject() }"), "2: A cannot be written as JSON: A has its own constructor")
  Assert.equal(jsonErrors("class A { toSerialObject(): int => 1 }\nfunction main(): none { }"), "1: \"toSerialObject\" is a name for generated code")
  Assert.equal(jsonErrors("function f<T: Serializable>(value: T): none { }\nfunction main(): none { f(1) }"), "2: int cannot be T, which must be Serializable: only classes and interfaces are JSON objects")
  classes := "interface I { f(): int }\nclass A implements I { f(): int => 1 }\nclass B implements I { f(): int => 1 }\n"
  Assert.equal(jsonErrors(classes + "function main(): none { i := I.fromSerialValue(none) }"), "2: I is read from JSON, so its classes each need a field with the same name and a different fixed string, such as kind: \"A\"")
}

// Enough of the real prelude for `async`.
readonly PROMISE_PRELUDE = `export class Promise<T> { private result: Result<T, string>; get(): Result<T, string> => result }
export function started<T>(call: (): T): Promise<T> => Promise<T> { result: Success(call()) }
`
function promiseErrors(source: string): string =>
  errorsIn([SourceFile { path: "/@std/prelude.inca", source: PROMISE_PRELUDE }, SourceFile { path: "/main.inca", source }])

export function testAsync(): none {
  Assert.equal(promiseErrors("isolated function f(): int => 1\nfunction main(): none { p: Promise<int> := async f(); n := p.get()! + 1 }"), "")
  Assert.equal(promiseErrors("isolated function f(): none { }\nfunction main(): none { p: Promise<none> := async f() }"), "")
  Assert.equal(promiseErrors("function main(): none { p := async { return 1 } }"), "1: An async block ends with \"yield\", not \"return\"")
  Assert.equal(promiseErrors("function main(): none { yield 1 }"), "1: \"yield\" is only allowed in an async block, or a block that is a case value")
  Assert.equal(promiseErrors("function main(): none { p: Promise<int> := async { yield 1 } }"), "")
  Assert.equal(promiseErrors("function main(): none { p: Promise<none> := async { x := 1 } }"), "")
  Assert.equal(promiseErrors("function main(): none { p := async { if 1 == 2 { yield 1 } } }"), "1: This async block can end without yielding a value")
  Assert.equal(promiseErrors("function main(): none { p := async { yield 1 yield \"s\" } }"), "1: Expected int, got string")
  Assert.equal(promiseErrors("function main(): none { let i = 1\n p := async { yield i } }"), "2: This \"async\" work is not isolated: it captures \"i\" (line 2), which can be assigned")
  Assert.equal(promiseErrors("class A { let n: int = 1\n f(): none { p := async { yield n } } }\nfunction main(): none { }"), "2: This \"async\" work is not isolated: it captures \"this\" (line 2), whose field \"n\" can change")
  Assert.equal(errors("function f(n: int): none { }\nfunction main(): none { f.post(1) }"), "2: A function has no \"post\"; give it to \"onMain\", and post to the handler that this returns")
}

// What the checker says about a program that also has these.
function isolation(source: string): string => errors(
  "let counter = 0\nshared := [0]\nreadonly FIXED = [1, 2]\nfunction touch(x: int): int { counter += x; return counter }\nfunction quiet(x: int): int => x\n${source}\nfunction main(): none { }")

export function testIsolatedModuleValues(): none {
  Assert.equal(isolation("isolated function f(): int => FIXED[0] + quiet(1)"), "")
  Assert.equal(isolation("isolated function f(): int => counter"), "6: \"f\" is not isolated: it uses the module value \"counter\" (line 6), which can change")
  Assert.equal(isolation("isolated function f(): none { counter = 1 }"), "6: \"f\" is not isolated: it uses the module value \"counter\" (line 6), which can change")
  Assert.equal(isolation("isolated function f(): int => shared[0]"), "6: \"f\" is not isolated: it uses the module value \"shared\" (line 6), whose contents can change")
  Assert.equal(isolation("class A { static let n = 0; isolated f(): int => A.n }"), "6: \"A.f\" is not isolated: it uses the module value \"A.n\" (line 6), which can change")
  Assert.equal(isolation("class A { let n: int }\na := A { n: 1 }\nisolated function f(): int => a.n"), "8: \"f\" is not isolated: it uses the module value \"a\" (line 8), whose contents can change")
  Assert.equal(isolation("class A { n: int }\na := A { n: 1 }\nisolated function f(): int => a.n"), "")
}

export function testIsolatedReadingOfJson(): none {
  source := (default_: string): string => "let counter = 0\nfunction touch(): int { counter += 1; return counter }\nclass A { n: int = ${default_} }\nisolated function f(): int => case A.fromSerialValue(none) { s: Success -> s.value.n, _: Failure -> 0 }\nfunction main(): none { }"
  Assert.equal(jsonErrors(source("1")), "")
  // JSON may leave the field out.
  Assert.isTrue(jsonErrors(source("touch()")).contains("\"f\" is not isolated"))
}

export function testIsolatedCalls(): none {
  chain := "calls \"touch\" (line 6), which uses the module value \"counter\", which can change"
  Assert.equal(isolation("isolated function f(): int => touch(1)"), "6: \"f\" is not isolated: it ${chain}")
  Assert.equal(isolation("isolated function f(): int[] => [1].map(touch)"), "6: \"f\" is not isolated: it ${chain}")
  Assert.equal(isolation("isolated function f(): int[] => [1].map((x) => touch(x))"), "6: \"f\" is not isolated: it ${chain}")
  Assert.equal(isolation("isolated function f(g: (): int): int => g()"), "")
  Assert.equal(isolation("function g(): int => touch(1)\nisolated function f(): int => g()"),
    "7: \"f\" is not isolated: it calls \"g\" (line 7), which calls \"touch\", which uses the module value \"counter\", which can change")
  // One that promises it is reported itself, and callers rely on it.
  Assert.equal(isolation("isolated function g(): int => counter\nisolated function f(): int => g()"), "6: \"g\" is not isolated: it uses the module value \"counter\" (line 6), which can change")
  // Functions that call each other.
  Assert.equal(isolation("function a(x: int): int => if x > 0 then b(x) else 0\nfunction b(x: int): int => a(x - 1)\nisolated function f(): int => a(1)"), "")
  Assert.isTrue(isolation("function a(x: int): int => if x > 0 then b(x) else 0\nfunction b(x: int): int => a(x - 1) + touch(1)\nisolated function f(): int => a(1)\nisolated function g(): int => b(1)").contains("\"g\" is not isolated"))
  Assert.isTrue(isolation("function g<T>(x: T): int => touch(1)\nisolated function f(): int => g(\"\")").contains("calls \"g\" (line 7), which calls \"touch\""))
  Assert.isTrue(isolation("interface I { go(): int }\nclass A implements I { go(): int => 1 }\nclass B implements I { go(): int => touch(1) }\nisolated function f(i: I): int => i.go()").contains("it calls \"B.go\" (line 9)"))
}

export function testIsolatedConstruction(): none {
  Assert.equal(isolation("class A { n: int = touch(1) }\nisolated function f(): A => A { n: 1 }"), "")
  Assert.equal(isolation("class A { n: int = touch(1) }\nisolated function f(): A => A { }"),
    "7: \"f\" is not isolated: it makes a \"A\" (line 7), where the default of \"n\" calls \"touch\", which uses the module value \"counter\", which can change")
  Assert.isTrue(isolation("class A { destructor { _ := touch(1) } }\nisolated function f(): A => A { }").contains("whose destructor calls \"touch\""))
  Assert.isTrue(isolation("class A { n: int; static constructor(): A => A { n: touch(1) } }\nisolated function f(): A => A()").contains("calls \"A.constructor\""))
  Assert.isTrue(isolation("function g(x: int = touch(1)): int => x\nisolated function f(): int => g()").contains("leaves out an argument (line 7) whose default calls \"touch\""))
  Assert.equal(isolation("function g(x: int = touch(1)): int => x\nisolated function f(): int => g(1)"), "")
}

export function testIsolatedAsync(): none {
  start := "let counter = 0\nfunction touch(x: int): int { counter += x; return counter }\nfunction quiet(x: int): int => x\nfunction run(f: (x: int): int): int => 1\n"
  bad := "5: This \"async\" work is not isolated: it calls \"touch\" (line 5), which uses the module value \"counter\", which can change"
  Assert.equal(promiseErrors(start + "function main(): none { p := async quiet(1) }"), "")
  Assert.equal(promiseErrors(start + "function main(): none { p := async touch(1) }"), bad)
  // The caller works out arguments, and keeps its callbacks.
  Assert.equal(promiseErrors(start + "function main(): none { p := async quiet(touch(1)) }"), "")
  Assert.equal(promiseErrors(start + "function main(): none { p := async run((x) => touch(x)) }"),
    "5: This \"async\" work is not isolated: it passes a \"(int): int\" (line 5), which is not an isolated function")
  Assert.isTrue(promiseErrors(start + "isolated function f(): int { p := async quiet(touch(1)); return 1 }\nfunction main(): none { }").startsWith("5: \"f\" is not isolated"))
  Assert.isTrue(promiseErrors(start + "function main(): none { g := (): int => 1; p := async g() }").contains("needs a block, or a call to a function by name"))
}

export function testIsolatedFunctionTypes(): none {
  take := "function take(f: isolated (x: int): int): int => f(1)\n"
  Assert.equal(isolation(take + "function g(): int => take((x) => x) + take(quiet)"), "")
  Assert.equal(isolation("${take}function g(): int => take((x) => touch(x))"),
    "7: This function is not isolated: it calls \"touch\" (line 7), which uses the module value \"counter\", which can change")
  Assert.isTrue(isolation(take + "function g(): int => take(touch)").contains("7: This function is not isolated: it calls \"touch\""))
  // An isolated function can be used as a plain one, but not the reverse.
  Assert.equal(isolation("function plain(f: (x: int): int): int => f(1)\nfunction g(f: isolated (x: int): int): int[] { h: (x: int): int := f; return [plain(f), h(1)].map(f) }"), "")
  Assert.equal(isolation(take + "function g(f: (x: int): int): int => take(f)"), "7: Expected isolated (int): int, got (int): int")
  // Whoever makes one that breaks the promise is told once.
  Assert.equal(isolation(take + "isolated function g(): int => take((x) => touch(x))").split("; ").length, 1)
  Assert.equal(isolation("class A { f: isolated (x: int): int = (x) => x + 1 }\nfunction g<T>(f: isolated (x: T): T, x: T): T => f(x)\nfunction h(): string => g((x) => x + \"a\", \"b\")"), "")
}

export function testCaptures(): none {
  take := "function take(f: isolated (): int): int => f()\nclass Fixed { n: int }\nclass Open { let n: int; m(): int => n }\n"
  begin := "9: This function is not isolated: it captures "
  Assert.equal(isolation(take + "function g(a: Fixed, b: readonly int[]): int { n := 1; return take((): int => a.n + b[0] + n) }"), "")
  Assert.equal(isolation(take + "function g(): int { let n = 1; n += 1; return take((): int => n) }"), begin + "\"n\" (line 9), which can be assigned")
  Assert.equal(isolation(take + "function g(xs: int[]): int => take((): int => xs[0])"), begin + "\"xs\" (line 9), which can change")
  Assert.equal(isolation(take + "function g(a: Open): int => take((): int => a.n)"), begin + "\"a\" (line 9), whose field \"n\" can change")
  Assert.equal(isolation(take + "function g(f: (): int): int => take((): int => f())"), begin + "\"f\" (line 9), which is not an isolated function")
  Assert.equal(isolation(take + "function g(a: Open): int => take(a.m)"), "9: This function is not isolated: it belongs to a \"Open\" (line 9), whose field \"n\" can change")
  Assert.equal(isolation(take + "class B { let n: int; g(): int => take((): int => n) }"), begin + "\"this\" (line 9), whose field \"n\" can change")
  // What it makes itself is its own, and functions in it may share that.
  Assert.equal(isolation(take + "function g(): int => take((): int => { let n = 0; xs := [1]; xs.forEach((x) => { n += x }); return n })"), "")
}

export function testAsyncArguments(): none {
  source := (types: string, param: string, argument: string): string => promiseErrors("${types}\nfunction f(x: ${param}): int => 1\nfunction main(): none { p := async f(${argument}) }")
  begin := "3: This \"async\" work is not isolated: it passes a "
  Assert.equal(source("class A { n: int; name: string = \"\"; next: A | none = none }", "A", "A { n: 1 }"), "")
  Assert.equal(source("", "readonly int[]", "[1]"), "")
  Assert.equal(source("", "int[]", "[1]"), begin + "\"int[]\" (line 3), which can change")
  Assert.equal(source("class A { xs: int[] = [] }\nclass B { a: A }".replace("\n", ";"), "B", "B { a: A { } }"), begin + "\"B\" (line 3), whose field \"a.xs\" can change")
  Assert.equal(source("class A { f: (): int }", "A", "A { f: (): int => 1 }"), begin + "\"A\" (line 3), whose field \"f\" is not an isolated function")
  Assert.equal(source("class A { f: isolated (): int }", "A", "A { f: (): int => 1 }"), "")
  Assert.equal(source("class A { n: int }; class B { weak a: A }", "B", "B { a: A { n: 1 } }"), begin + "\"B\" (line 3), whose field \"a\" is a weak reference")
  Assert.equal(source("interface I { go(): int }; class A implements I { go(): int => 1 }; class B implements I { let n: int = 0; go(): int => 1 }", "I", "A { }"),
    begin + "\"I\" (line 3), which may be a \"B\", whose field \"n\" can change")
  Assert.equal(source("let n = 0; class A { destructor { n += 1 } }", "A", "A { }"), begin + "\"A\" (line 3), where the destructor of \"A\" uses the module value \"n\", which can change")
}

export function testTryKeepsAnAbsentSuccess(): none {
  source := "class N { x: int }\nfunction f(): Result<N | none, string> => Success(none)\n"
  Assert.equal(errors(source + "function g(): Result<int, string> { try n := f(); return Success(n?.x ?? 0) }\nfunction main(): none { }"), "")
  Assert.equal(errors(source + "function g(): Result<int, string> { try n := f(); return Success(n.x) }\nfunction main(): none { }").contains("4: "), false)
  Assert.isTrue(errors(source + "function g(): Result<int, string> { try n := f(); return Success(n.x) }\nfunction main(): none { }").startsWith("3: "))
}

export function testResultInsideResultIsAValue(): none {
  source := "function f(): Result<Result<int, string>, string> => Success(Failure(\"a\"))\n"
  Assert.equal(errors(source + "function main(): none { r: Result<int, string> := f()!; n: int := f()!! }"), "")
  Assert.equal(errors(source + "function main(): none { n: int := f()! }"), "2: Expected int, got Result<int, string>")
}

export function testCharsJoinStrings(): none {
  Assert.equal(inMain("c := 'x'; let s = \"a\" + c; s += c"), "")
  Assert.equal(inMain("c := 'x'; s := c + \"a\""), "1: \"+\" cannot be applied to char and string")
}

export function testCxxCannotBeImported(): none {
  class_ := "A C++ class cannot be imported; import C functions that make and use it, and hold it in a class with a destructor"
  function_ := "C++ cannot be imported; import a C function from a \".h\" file, which C++ can define as extern \"C\""
  m := "\nfunction main(): none { }"
  // One message, however much the class is used.
  Assert.equal(errors("import class S from \"s.hpp\" as n::S { size(): int; names(): string[]; static make(): Result<S, string> }\nfunction main(): none { s := S.make()!; println(s.names()[0]) }"), "1: " + class_)
  Assert.equal(errors("import isolated class S from \"s.h\" { x: int; size(): int => 1 }" + m), "1: " + class_)
  Assert.equal(errors("import function f(): int from \"s.hpp\"" + m), "1: " + function_)
  Assert.equal(errors("import function f(m: Map<string, int>): none from \"s.h\" as n::f" + m), "1: " + function_)
}

export function testNothingIsDeclaredTwice(): none {
  m := "\nfunction main(): none {}"
  Assert.equal(errors("enum E { A, A }" + m), "1: Variant \"A\" is already declared")
  Assert.equal(errors("enum E { A = 1, B = 1 }" + m), "1: \"B\" has the same value as \"A\"")
  Assert.equal(errors("enum E { A = 1, B = 0, C }" + m), "1: \"C\" has the same value as \"A\"")
  Assert.equal(errors("enum E { A = \"x\", B = \"x\" }" + m), "1: \"B\" has the same value as \"A\"")
  Assert.equal(errors("enum E { A = 2, B, C = 1 }" + m), "")
  for source of ["function f<T, T>(a: T): T => a", "class A<T, T> { }", "class A { f<T, T>(a: T): T => a }", "interface I<T, T> { }", "type P<T, T> = T[]"] {
    Assert.equal(errors(source + m), "1: Type parameter \"T\" is already declared")
  }
}

export function testImportsAndExports(): none {
  other := SourceFile { path: "/other.inca", source: "export function a(): none {}\nexport function b(): none {}" }
  with_ := (source: string): string => errorsIn([SourceFile { path: "/main.inca", source: source + "\nfunction main(): none {}" }, other])
  Assert.equal(with_("import { a, a } from \"./other\""), "1: \"a\" is already imported")
  Assert.equal(with_("import { a, b as a } from \"./other\""), "1: \"a\" is already imported")
  Assert.equal(with_("import { a, a as c } from \"./other\""), "")
  Assert.equal(with_("export { gone }"), "1: Cannot export \"gone\", which is not declared or imported here")
  Assert.equal(with_("export { gone } from \"./other\""), "1: \"./other\" does not export \"gone\"")
  Assert.equal(with_("import { a as c } from \"./other\"\nexport { c, main }\nexport { b } from \"./other\""), "")
}

export function testGenericsThatNeverSettle(): none {
  said := (name: string): string => "\"${name}\" is used with type arguments that never stop growing"
  Assert.equal(errors("class A<T> { v: T }\nfunction f<T>(x: T): int => f(A<T>(x))\nfunction main(): none { println(f(1)) }"), "2: " + said("f"))
  Assert.equal(errors("class A<T> { next: A<A<T>> | none = none }\nfunction main(): none { a := A<int> {} }"), "1: " + said("A"))
  Assert.equal(errors("class A<T> { next: A<A<T>> | none = none }\nclass B { a: A<int> | none = none }\nfunction main(): none { }"), "1: " + said("A"))
  Assert.equal(errors("interface I<T> { next(): I<I<T>> }\nfunction f(i: I<int>): none { }\nfunction main(): none { }"), "1: " + said("I"))
}

export function testBlocksAsCaseValues(): none {
  within := (block: string): string => errors("function f(n: int): Result<int, string> => Success(n)\nfunction g(n: int): Result<int, string> {\n for i of 0..1 { x: int := case n { 0 -> { " + block + " }, _ -> 1 } }\n return Success(1) }\nfunction main(): none { }")
  Assert.equal(within("if n == 0 { yield 2 }; yield 3"), "")
  Assert.equal(within("panic(\"no\")"), "")
  Assert.equal(within("for j of 0..1 { if j == 1 { break } }; yield 3"), "")
  Assert.equal(within("h := (): int => { return 4 }; yield h()"), "")
  Assert.equal(within("if n == 0 { yield 2 }"), "3: This block can end without yielding a value")
  Assert.equal(within("yield \"s\""), "3: No common type for string and int; add a type annotation")
  Assert.equal(within("return Success(1)"), "3: A block that is a case value ends with \"yield\", not \"return\"")
  Assert.equal(within("break"), "3: \"break\" cannot leave a block that is a case value")
  Assert.equal(within("continue"), "3: \"continue\" cannot leave a block that is a case value")
  Assert.equal(within("try f(1); yield 2"), "3: \"try\" cannot leave a block that is a case value")
  Assert.equal(inMain("x := case 1 { 0 -> { yield 1 }, _ -> { yield \"s\" } }"), "1: No common type for int and string; add a type annotation")
}

export function testCastsOfResults(): none {
  with_ := (body: string): string => errors("function f(): Result<int | string, bool> => Success(1)\nfunction g(): Result<none, string> => Success()\nfunction main(): none { " + body + " }")
  Assert.equal(with_("x: Result<string, bool | string> := f() as string"), "")
  Assert.equal(with_("x: Result<string, string> := f() as string"), "3: Expected Result<string, string>, got Result<string, bool | string>")
  Assert.equal(with_("x := f() as char"), "3: int | string is never char")
  Assert.equal(with_("x := g() as int"), "3: none is never int")
}

export function testEnumValues(): none {
  Assert.equal(errors("enum E { A, B }\nreadonly ALL = E.values()\nfunction main(): none { x: readonly E[] := E.values() }"), "")
  Assert.equal(errors("enum E { A, B }\nfunction main(): none { x := E.values(1) }"), "2: \"values\" takes 0 arguments, got 1")
  Assert.equal(errors("enum E { A, B }\nfunction main(): none { x := E.values }"), "2: E has no variant \"values\"")
}

export function testResultsHaveNoValueYet(): none {
  f := "function f(): Result<string, string> => Success(\"\")\nfunction main(): none { "
  Assert.equal(errors(f + "println(f().unwrapOr(\"\")) }"), "2: \"unwrapOr\" is not supported; use \"??\", as in \"result ?? other\"")
  Assert.equal(errors(f + "println(f().trim()) }"), "2: Result<string, string> may be a failure; use \"?.\", \"!.\" or bind it first")
  Assert.equal(errors(f + "println(f().length) }"), "2: Result<string, string> may be a failure; use \"?.\", \"!.\" or bind it first")
}

export function testAFileThatChangesDuringTheBuildIsAnError(): none {
  loader := (path: string): Result<SourceFile | none, Diagnostic> => Success(none)
  check := (complete: (source: SourceFile): string | none): string => {
    sources: SourceFile[] := [SourceFile { path: "/main.inca", source: "function main(): none {}", stub: true }]
    program := loadProgram(ModuleResolver { sources, loader, complete }, "/main.inca")
    _ := checkProgram(program)
    return if program.diagnostics.length == 0 then "" else program.diagnostics[0].message
  }
  Assert.equal(check((source) => "function main(): none { println(1) }"), "")
  Assert.equal(check((source) => none), "This file disappeared during the build")
  Assert.equal(check((source) => "function other(): none { }"), "This file changed during the build")
  Assert.equal(check((source) => "function main(): none { ) }"), "This file changed during the build")
}

export function testCountsAndArticles(): none {
  m := "\nfunction main(): none { }"
  Assert.equal(errors("function f(a: int): int => a\nfunction main(): none { println(f(1, 2)) }"), "2: \"f\" takes 1 argument, got 2")
  Assert.equal(errors("function f(): int { return }" + m), "1: Expected an int to return")
  Assert.equal(errors("function f(): Result<string, int> => Success()" + m), "1: Success needs a string")
}

export function testNamesOfBuiltInTypes(): none {
  m := "\nfunction main(): none { }"
  for source of ["class string { }", "struct string { }", "interface string { }", "enum string { A }", "type string = int", "function f<string>(x: string): none { }"] {
    Assert.equal(errors(source + m), "1: \"string\" is a built-in type")
  }
}

export function testLimits(): none {
  Assert.equal(inMain("x: float := 1e39"), "1: 1e39 does not fit in a float")
  Assert.equal(inMain("x: float := 3.4028235e38"), "")
  Assert.equal(errors("enum E { A = 2147483647, B }\nfunction main(): none { }"), "1: \"B\" needs a value, as the one before it has the greatest int")
}

export function testUnknownMapMethods(): none {
  Assert.equal(inMain("s: Set<int> := [1]; s.contains(1)"), "1: Set<int> has no method \"contains\"")
  Assert.equal(inMain("m := { 1: 2 }; m.find(1)"), "1: Map<int, int> has no method \"find\"")
}

export function testArmsThatCanNeverRun(): none {
  never := "This arm can never run, as the arms before it match all that it does"
  dead := (subject: string, arms: string): none => {
    Assert.equal(inMain("x: ${subject}; case x { ${arms} }"), "1: ${never}")
  }
  dead("int := 1", "1 -> { } 0x1 -> { } _ -> { }")
  dead("int := 1", "0..5 -> { } 6..<10 -> { } 3..9 -> { } _ -> { }")
  dead("int := 1", "_ -> { } 1 -> { }")
  dead("int := 1", "_ -> { } _ -> { }")
  dead("int := 1", "n: int -> { } _ -> { }")
  dead("long := 1", "-9223372036854775808L.. -> { } 5L -> { } _ -> { }")
  dead("string := \"a\"", "\"a\" | \"b\" -> { } \"b\" -> { } _ -> { }")
  dead("bool := true", "true -> { } true -> { } false -> { }")
  dead("int | none := 1", "none -> { } none -> { } _ -> { }")
  dead("int | none := 1", "n: int -> { } 5 -> { } none -> { }")
  dead("int | string := 1", "n: int -> { } 5 -> { } s: string -> { }")
  dead("int | string := 1", "n: int -> { } s: string -> { } m: int -> { }")
  dead("Result<int, string> := Success(1)", "s: Success -> { } f: Failure -> { } g: Failure -> { }")
  shapes := "interface I { }\nclass A implements I { }\nclass B implements I { }\nfunction main(): none { }\n"
  Assert.equal(errors(shapes + "function f(x: I): int => case x { i: I -> 1, a: A -> 2 }"), "5: ${never}")
  Assert.equal(errors(shapes + "function f(x: I | string): int => case x { i: I -> 1, a: A -> 2, _ -> 3 }"), "5: ${never}")
}

export function testEmptyRanges(): none {
  empty := "1: This range is empty, so nothing can match it"
  for range of ["5..1", "3..<3", "0..<-2147483648"] { Assert.equal(inMain("x := 1; case x { ${range} -> { } _ -> { } }"), empty) }
  Assert.equal(inMain("x := 1; case x { 3..3 -> { } _ -> { } }"), "")
}

export function testArmsThatCanRun(): none {
  // A "_" may guard against what is added later.
  Assert.equal(inMain("x := true; case x { true -> { } false -> { } _ -> { } }"), "")
  Assert.equal(inMain("x := 1; case x { 0..5 -> { } 4..8 -> { } 8 | 9 -> { } _ -> { } }"), "")
  Assert.equal(inMain("x: int | long := 1; case x { 5 -> { } 5L -> { } _ -> { } }"), "")
}

export function testRepeatedSigns(): none {
  there := (sign: string): string => "There is no \"${sign}${sign}\"; write \"x ${sign}= 1\", or a space between the two"
  Assert.equal(inMain("let x = 1; x++"), "1: ${there("+")}")
  Assert.equal(inMain("let x = 1\nx++\nprintln(x)"), "2: ${there("+")}")
  Assert.equal(inMain("let x = 1; ++x"), "1: ${there("+")}")
  Assert.equal(inMain("let x = 1; --x"), "1: ${there("-")}")
  Assert.equal(inMain("x := 1; println(x - -1 + +1)"), "")
}

// One mistake gives one error, and what follows it is still checked.
export function testAfterAMistakeWithBraces(): none {
  rest := "\n  println(missing)\n}"
  begin := "function main(): none {\n  "
  missing := "Unknown name \"missing\""
  Assert.equal(errors(begin + "for x in [1] {\n    println(x)\n  }" + rest), "2: Expected ';' before 'in'; 5: ${missing}")
  Assert.equal(errors(begin + "if 1 is int {\n    println(1)\n  } else {\n    println(2)\n  }" + rest), "2: Expected '{' before 'is'; 7: ${missing}")
  Assert.equal(errors(begin + "case 1 {\n    1: println(1)\n    _: println(2)\n  }" + rest), "3: Expected '->' before ':'; 6: ${missing}")
  Assert.equal(errors("function f() -> int {\n  return 1\n}\n" + begin + "println(missing)\n}"), "1: Expected '{' before '->'; 5: ${missing}")
  // Here the brace that is missing must not hide what comes later.
  Assert.equal(errors("function f(): none {\n  for x in [1] {\n    println(1)\n}\n" + begin + "println(missing)\n}"), "2: Expected ';' before 'in'; 6: ${missing}")
}

export function testUnmetConstraints(): none {
  shape := "interface I { f(): int }\n"
  Assert.equal(errors(shape + "function g<T: I>(x: T): int => x.f()\nfunction main(): none { println(g(3)) }"), "3: int cannot be T, which must be I")
  Assert.equal(errors(shape + "class B<T: I> { v: T; g(): int => v.f() }\nfunction main(): none { println(B<int>(3).g()) }"), "3: int cannot be T, which must be I")
}

export function testAResultWithoutAType(): none {
  m := "\nfunction main(): none { }"
  Assert.equal(errors("export function f(a: int) => a" + m), "1: \"f\" gives an int, but does not state its return type")
  Assert.equal(errors("function f() => println(1)\nfunction g(xs: int[]) => xs.push(1)" + m), "")
}

export function testHints(): none {
  Assert.equal(inMain("a := [1]; b: readonly int[] := a"), "1: Expected readonly int[], got int[]; use \".cloneReadonly()\"")
  Assert.equal(inMain("a: readonly int[] := [1]; b: int[] | none := a"), "1: Expected int[] | none, got readonly int[]; use \".cloneMutable()\"")
  Assert.equal(inMain("a := [1]; b: readonly string[] := a"), "1: Expected readonly string[], got int[]")
  Assert.equal(inMain("x: int | null := 1"), "1: Unknown type \"null\"; write \"none\"")
}

export function testArrayMethods(): none {
  for call of ["pushAll([1])", "insert(0, 1)", "removeAt(0)", "clear()"] {
    name := call.substring(0, call.indexOf("("))
    Assert.equal(inMain("xs: readonly int[] := [1]; xs.${call}"), "1: \"${name}\" needs a mutable array")
  }
  Assert.equal(inMain("m: ReadonlyMap<string, int> := { \"a\": 1 }; m.clear()"), "1: \"clear\" needs a mutable map")
  Assert.equal(inMain("s: ReadonlySet<int> := [1]; s.clear()"), "1: \"clear\" needs a mutable set")
  Assert.equal(inMain("xs: readonly int[] := [1]; println(xs.last() ?? xs.findIndex(=> it > 1))"), "")
  Assert.equal(inMain("xs := [1]; ys: readonly int[] := [2]; xs.pushAll(xs); xs.pushAll(ys)"), "")
  Assert.equal(inMain("xs := [1]; xs.pushAll([\"a\"])"), "1: Expected int, got string")
  Assert.equal(inMain("xs := [1]; ys := [\"a\"]; xs.pushAll(ys)"), "1: Expected readonly int[], got string[]")
  Assert.equal(inMain("xs := [1]; xs.pushAll(2)"), "1: Expected readonly int[], got int")
  Assert.equal(inMain("xs := [1]; xs.pushAll()"), "1: \"pushAll\" needs an argument for \"values\"")
  Assert.equal(inMain("xs := [1]; xs.insert(0)"), "1: \"insert\" needs an argument for \"value\"")
  Assert.equal(inMain("xs := [1]; xs.insert(0, \"a\")"), "1: Expected int, got string")
  Assert.equal(inMain("xs := [1]; x: int := xs.last()"), "1: Expected int, got int | none")
  Assert.equal(inMain("xs := [1]; x: string := xs.removeAt(0)"), "1: Expected string, got int")
}
