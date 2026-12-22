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
  Assert.equal(errors("function f(a: readonly int[]): none { a[0] = 1 }\nfunction main(): none {}"), "1: A readonly array cannot be changed")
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

export function testUnsupportedFeaturesSaySo(): none {
  Assert.equal(inMain("f := (x: int): int => x"), "1: This expression (lambda-expression) is not supported yet")
  Assert.equal(errors("interface I { }\nfunction main(): none {}"), "1: Interfaces are not supported yet")
}
