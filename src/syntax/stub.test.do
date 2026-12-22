import { Assert } from "std/assert"
import { Parser } from "./parser"
import { declarationsOnly } from "./stub"

function stubOf(source: string): string {
  parser := Parser { source }
  _ := parser.parse()!
  return declarationsOnly(source, parser.bodies)
}

export function testRemovesBodiesAndKeepsLines(): none {
  Assert.equal(stubOf("function f(a: int = 2): int {\n  // }\n  return a\n}\nlet x = 1"), "function f(a: int = 2): int {\n\n\n}\nlet x = 1")
  Assert.equal(stubOf("function f(): int => 1 + 2\nenum E { A }"), "function f(): int => 0\nenum E { A }")
}

export function testRemovesBodiesInClasses(): none {
  Assert.equal(stubOf("class C {\n  x: int = 3\n  f(): int => x\n  destructor { println(\"a\") }\n}"), "class C {\n  x: int = 3\n  f(): int => 0\n  destructor {}\n}")
}

export function testAStubOfAStubIsTheSame(): none {
  stub := stubOf("function f(): int {\n  g := (a: int): int => a\n  return g(1)\n}\nclass C { f(): string => \"}\" }")
  Assert.equal(stubOf(stub), stub)
}
