import { Selection, Test, isTestFile, testProgram, testsIn } from "./discover"

function names(tests: Test[]): string => "${tests.map((test) => test.name)}"

export function testFindsExportedTestsInOrder(): none {
  problems: string[] := []
  tests := testsIn("src/a.test.do", `
import { add } from "./a"
export function testSecond(): none { }
function testPrivate(): none { }
export function helper(): int => 1
export function testFirst() { }
function late(): none { }
export { late as testLate, helper as other }
`, problems)
  assert(problems.length == 0, "${problems}")
  assert(names(tests) == "[testSecond, testFirst, testLate]", names(tests))
  assert(tests[0].id == "src/a.test.do::testSecond", tests[0].id)
}

export function testSaysWhatIsWrongWithATest(): none {
  problems: string[] := []
  tests := testsIn("a.test.do", "export function testA(n: int): none { }\nexport function testB<T>(): none { }\nexport function testC(): int => 1\nexport function testD(): none { }", problems)
  assert(names(tests) == "[testD]", names(tests))
  assert(problems.length == 3, "${problems}")
  assert(problems[0] == "a.test.do:1:8: error: The test \"testA\" must not have parameters", problems[0])
  assert(problems[1].contains("type parameters") && problems[2].contains("must return none"), "${problems}")
}

export function testReportsWhatDoesNotParse(): none {
  problems: string[] := []
  _ := testsIn("a.test.do", "export function testA(: none { }", problems)
  assert(problems.length > 0 && problems[0].startsWith("a.test.do:1:"), "${problems}")
}

export function testSelectsByPathAndName(): none {
  tests := [
    Test { id: "src/one.test.do::testAdd", name: "testAdd", file: "src/one.test.do" },
    Test { id: "src/one/two.test.do::testAddMore", name: "testAddMore", file: "src/one/two.test.do" },
    Test { id: "tools/one.test.do::testTake", name: "testTake", file: "tools/one.test.do" },
  ]
  expect := (selection: Selection, wanted: string): none => {
    chosen := names(tests.filter((test) => selection.has(test)))
    assert(chosen == wanted, "chose ${chosen}, not ${wanted}")
  }
  expect(Selection { }, "[testAdd, testAddMore, testTake]")
  expect(Selection { path: "src" }, "[testAdd, testAddMore]")
  expect(Selection { path: "src/one" }, "[testAddMore]")
  expect(Selection { path: "src/one.test.do" }, "[testAdd]")
  expect(Selection { filters: ["ONE.test"] }, "[testAdd, testTake]")
  expect(Selection { filters: ["add", "two"] }, "[testAddMore]")
  expect(Selection { exact: "src/one.test.do::testAdd" }, "[testAdd]")
}

export function testKnowsTestFiles(): none {
  assert(isTestFile("a.test.do") && isTestFile("a.test.inca") && !isTestFile("a.do") && !isTestFile("test.do"), "test files are told by their names")
}

export function testEscapesNamesInTheProgram(): none {
  text := testProgram([Test { id: "a$" + "{b}\".test.do::testA", name: "testA", file: "a$" + "{b}\".test.do" }])
  assert(text.contains("\\$" + "{b}\\\".test.do::testA"), text)
}
