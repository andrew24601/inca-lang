// Finds the tests of a project, by the convention that doof has: exported
// functions whose names start with "test", in files that end in ".test.do".

import { Block, ExportList, FunctionDeclaration, NamedType, Statement } from "../syntax/ast"
import { Parser } from "../syntax/parser"

export class Test {
  // Where it is within the project, and its name: "src/math.test.do::testAdd".
  id: string
  name: string
  // The file, relative to the project.
  file: string
}

export function isTestFile(name: string): bool => name.endsWith(".test.do") || name.endsWith(".test.inca")

// The tests of one file, in the order they are declared or exported. What is
// wrong with the file, or with a test in it, is added to `problems`.
export function testsIn(file: string, source: string, problems: string[]): Test[] {
  let tests: Test[] = []
  parser := Parser { source, editorMode: true }
  statements := parser.parse().statements
  for issue of parser.issues { problems.push("${file}:${issue.span.start.line}:${issue.span.start.column}: error: ${issue.message}") }
  add := (function_: FunctionDeclaration, name: string): none => {
    if problem := unfit(function_) {
      problems.push("${file}:${function_.span.start.line}:${function_.span.start.column}: error: The test \"${name}\" ${problem}")
    } else { tests.push(Test { id: "${file}::${name}", name, file }) }
  }
  for statement of statements {
    case statement {
      function_: FunctionDeclaration -> { if function_.exported && function_.name.startsWith("test") { add(function_, function_.name) } }
      list: ExportList -> {
        if list.source != none { continue }
        for specifier of list.specifiers {
          name := specifier.alias ?? specifier.name
          if !name.startsWith("test") { continue }
          if function_ := declared(statements, specifier.name) { add(function_, name) }
        }
      }
      _ -> { }
    }
  }
  return tests
}

function declared(statements: Statement[], name: string): FunctionDeclaration | none {
  for statement of statements {
    if function_ := statement as FunctionDeclaration { if function_.name == name { return function_ } }
  }
  return none
}

// Why nothing can call it as a test.
function unfit(function_: FunctionDeclaration): string | none {
  if function_.params.length > 0 { return "must not have parameters" }
  if function_.typeParams.length > 0 { return "must not have type parameters" }
  let nothing = false
  if type_ := function_.returnType {
    if named := type_ as NamedType { nothing = named.name == "none" || named.name == "void" }
  } else if _ := function_.body as Block { nothing = true }
  return if nothing then none else "must return none"
}

export class Selection {
  // A file or directory relative to the project, or "" for all of it.
  let path: string = ""
  // Parts that an id must contain, in any case.
  filters: string[] = []
  // The whole id, if not "".
  exact: string = ""

  has(test: Test): bool {
    if path != "" && test.file != path && !test.file.startsWith(path + "/") { return false }
    if exact != "" && test.id != exact { return false }
    id := test.id.toLowerCase()
    return filters.every((filter) => id.contains(filter.toLowerCase()))
  }
}

// A program that runs the test whose id it is given. It has every test of the
// project, so that choosing others builds nothing.
export function testProgram(tests: Test[]): string {
  let imports = ""
  let calls = ""
  for index of 0..<tests.length {
    test := tests[index]
    imports += "import { ${test.name} as test${index} } from ${quoted("./" + test.file)}\n"
    calls += "  if id == ${quoted(test.id)} { test${index}(); return 0 }\n"
  }
  return "${imports}\nfunction main(arguments: string[]): int {\n  id := if arguments.length == 1 then arguments[0] else \"\"\n${calls}  println(\"There is no test \\\"\" + id + \"\\\"\")\n  return 2\n}\n"
}

function quoted(text: string): string => "\"" + text.replaceAll("\\", "\\\\").replaceAll("\"", "\\\"").replaceAll("$", "\\$") + "\""
