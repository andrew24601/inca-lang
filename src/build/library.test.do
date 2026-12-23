import { Assert } from "std/assert"
import { Diagnostic, SemanticLocation, SemanticSpan } from "../syntax/semantic"
import { Library, declaresWaiting, describeFunctions, explained, libraryOf } from "./library"

function lineOf(library: Library, part: string): int {
  lines := library.text.split("\n")
  for index of 0..<lines.length { if lines[index].contains(part) { return index + 1 } }
  return 0
}

function at(line: int, message: string): Diagnostic {
  place := SemanticLocation { line, column: 1, offset: 0 }
  return Diagnostic { severity: "error", message, module: "/a.do", span: SemanticSpan { start: place, end: place } }
}

export function testAProgramIsNoLibrary(): none {
  Assert.isTrue(libraryOf("export function f(): int => 1\nfunction main(): none { }\n") == none)
  Assert.isTrue(libraryOf("function f(): int => 1\n") == none)
}

export function testFindsWhatIsExported(): none {
  library := libraryOf("export function f(a: int, b: string = \"x\"): int => 1\nfunction g(): none { }\nexport { g as h }\nexport class C { }")!
  Assert.equal(describeFunctions(library), "{ f: { waits: false, parameters: [[\"a\", false], [\"b\", true]] }, h: { waits: false, parameters: [] } }")
}

export function testEachFunctionHasTheLineItsProblemsAreFoundBy(): none {
  for source of ["export function f(): int => 1\nexport function g(): int => 2", "export function f(): int => 1\nexport function g(): int => 2\n"] {
    library := libraryOf(source)!
    Assert.equal(lineOf(library, "function inca_call_f"), library.firstLine)
    Assert.equal(lineOf(library, "function inca_call_g"), library.firstLine + 1)
    shown := explained(library, "/a.do", [at(library.firstLine + 1, "its field \"value\" cannot be: no JSON form")])
    Assert.equal(shown.length, 1)
    Assert.equal(shown[0].span.start.line, 2)
    Assert.equal(shown[0].message, "\"g\" cannot be called from JavaScript: no JSON form")
    // What is wrong with the function itself matters more.
    Assert.equal(explained(library, "/a.do", [at(library.firstLine, "x"), at(1, "own")])[0].message, "own")
  }
}

export function testParametersOnSeveralLinesWithComments(): none {
  library := libraryOf("export function f(\n  a: string = \"// \\\" no\", // it's \"one\"\n  b: Map<string, // key\n    int>): none { }\n")!
  let line = library.text.split("\n")[library.firstLine - 1]
  while line.contains("  ") { line = line.replaceAll("  ", " ") }
  Assert.equal(line.split(" }")[0], "class Inca_given_f { a: string = \"// \\\" no\"; b: Map<string, int>;")
}

export function testFindsWhatAHeaderDeclaresAsWaiting(): none {
  header := "INCA_HOST(now) void host_now(void);\nINCA_HOST_ASYNC(read) const char *host_read(const char *host_path);\nINCA_HOST_ASYNC(rest)\nvoid host_rest (int host_now);\nint host_read_all(void);"
  for name of ["host_read", "host_rest"] { Assert.isTrue(declaresWaiting(header, name), name) }
  for name of ["host_now", "host_path", "host_read_all", "read", "rest"] { Assert.isFalse(declaresWaiting(header, name), name) }
}
