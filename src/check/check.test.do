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

export function testInterfaces(): none {
  i := "interface I { name: string; let n: int; f(x: int): int }\n"
  Assert.equal(errors(i + "class A implements I { name: string; n: int; f(x: int): int => x }\nfunction main(): none {}"), "2: A does not implement I: field \"n\" must be declared with \"let\"")
  Assert.equal(errors(i + "class A { name: string }\nfunction main(): none { a: I := A(\"\") }"), "3: Expected I, got A")
  two := "interface N { f(): int }\nclass A { f(): int => 1 }\nclass B { f(): int => 2 }\n"
  Assert.equal(errors(two + "function g(n: N): int => case n { _: A -> 1 }\nfunction main(): none {}"), "4: case does not cover B")
  Assert.equal(errors(two + "function g(n: N): int => case n { _: A -> 1, _: B -> 2 }\nfunction main(): none {}"), "")
  Assert.equal(errors("interface I { f(x: int = 1): int }\nfunction main(): none {}"), "1: Defaults on interface methods are not supported yet")
  // An instance found while checking counts as an implementor too.
  Assert.equal(errors(two + "class C<T> { f(): int => 3 }\nfunction g(n: N): int => case n { _: A -> 1, _: B -> 2 }\nfunction main(): none { println(C<int> {}.f()) }"), "5: case does not cover C<int>")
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
  Assert.equal(errors("class A<T> { x: T }\nfunction main(): none { a: A := A<int>(1) }"), "2: \"A\" takes 1 type arguments, got 0")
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
  Assert.equal(inMain("xs := [1]; readonly ys = xs"), "1: Expected readonly int[], got int[]")
}
