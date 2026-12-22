// `inca test`: builds one program with every test of a project, then runs each
// chosen test in a process of its own, so that none can affect another.

import { BuildOptions, build } from "../build/build"
import { executeAll, fileExists, fullPath, isDirectory, isLink, listFiles, readFile, workingDirectory } from "../host/host"
import { compareText } from "../layout/layout-file"
import { Selection, Test, isTestFile, testProgram, testsIn } from "./discover"

export class TestOptions {
  // A file, a directory, or a part of the ids of tests. "" means the project
  // around the working directory.
  selector: string = ""
  filter: string = ""
  exact: string = ""
  list: bool = false
  // Where the program is built, or "" for a directory in the project's own.
  directory: string = ""
  release: bool = false
  full: bool = false
  verbose: bool = false
  timings: bool = false
}

// Returns the exit code.
export function runTests(options: TestOptions): int {
  selection := Selection { exact: options.exact }
  if options.filter != "" { selection.filters.push(options.filter) }
  let start = workingDirectory()
  let named = ""
  if options.selector != "" {
    if fileExists(options.selector) {
      named = withoutSlash(fullPath(options.selector))
      start = if isDirectory(named) then named else parent(named)
    } else { selection.filters.push(options.selector) }
  }
  root := projectAround(start)
  if named != "" && named != root { selection.path = named.substring(root.length + 1) }
  output := if options.directory == "" then root + "/build/inca-tests" else fullPath(options.directory)

  let files: string[] = []
  collect(root, "", [root + "/build", output], files)
  // A file that is named may be called anything.
  if selection.path != "" && !isDirectory(named) && !files.contains(selection.path) { files.push(selection.path) }
  files.sort((a, b) => compareText(a, b))
  let tests: Test[] = []
  let problems: string[] = []
  for file of files { for test of testsIn(file, readFile("${root}/${file}") ?? "", problems) { tests.push(test) } }
  if problems.length > 0 {
    for problem of problems { println(problem) }
    return 1
  }
  chosen := tests.filter((test) => selection.has(test))
  if chosen.length == 0 { println("No tests found in ${root}${described(selection)}"); return 1 }
  if options.list {
    for test of chosen { println(test.id) }
    return 0
  }

  buildOptions := BuildOptions {
    directory: output + (if options.release then "/release" else "/dev"), release: options.release, full: options.full, generated: testProgram(tests),
  }
  report := build(root + "/inca_tests.do", buildOptions)
  if options.timings { println("timings ${buildOptions.timings.text}") }
  if options.verbose { for name of report.checked { println("checked ${name}") } }
  if options.verbose { for name of report.compiled { println("compiled ${name}") } }
  if !report.ok { return 1 }

  println("Running ${chosen.length} ${if chosen.length == 1 then "test" else "tests"}")
  outcomes := executeAll(report.executable, chosen.map((test) => test.id).cloneReadonly(), root)
  let failed = 0
  for index of 0..<chosen.length {
    outcome := outcomes[index]
    if outcome.exitCode == 0 { continue }
    failed += 1
    text := outcome.output.trimEnd()
    println(if text == "" then silent(outcome.exitCode) else text)
    println("FAIL ${chosen[index].id}")
  }
  println("Tests finished: ${chosen.length - failed} passed, ${failed} failed")
  return if failed == 0 then 0 else 1
}

// The nearest directory with a doof.json, or `start` if there is none.
function projectAround(start: string): string {
  let directory = start
  while directory != "" {
    if fileExists(directory + "/doof.json") { return directory }
    directory = parent(directory)
  }
  return start
}

// Adds the test files in a directory, relative to `root`. Another project
// within this one has its own tests, and what builds left behind has none.
function collect(root: string, directory: string, skipped: string[], files: string[]): none {
  for name of listFiles(root + directory) {
    path := "${directory}/${name}"
    full := root + path
    if name.startsWith(".") || skipped.contains(full) { continue }
    if isTestFile(name) { if !isDirectory(full) { files.push(path.substring(1)) }; continue }
    if isDirectory(full) && !isLink(full) && !fileExists(full + "/doof.json") { collect(root, path, skipped, files) }
  }
}

function described(selection: Selection): string {
  let text = if selection.path == "" then "" else "/" + selection.path
  for filter of selection.filters { text += " with \"${filter}\" in the name" }
  return if selection.exact == "" then text else "${text} called \"${selection.exact}\""
}

// Of a test that failed without a word. 128 and up stand for signals.
function silent(exitCode: int): string {
  if exitCode <= 128 || exitCode >= 160 { return "The test ended with exit code ${exitCode}" }
  name := case exitCode - 128 {
    4 -> " (SIGILL)", 5 -> " (SIGTRAP)", 6 -> " (SIGABRT)", 8 -> " (SIGFPE)", 9 -> " (SIGKILL)", 10 -> " (SIGBUS)", 11 -> " (SIGSEGV)", 15 -> " (SIGTERM)",
    _ -> "",
  }
  return "The test was stopped by signal ${exitCode - 128}${name}"
}

function parent(path: string): string {
  let end = path.length - 1
  while end > 0 && path[end] != '/' { end -= 1 }
  return path.substring(0, if end < 0 then 0 else end)
}

function withoutSlash(path: string): string => if path.length > 1 && path.endsWith("/") then path.substring(0, path.length - 1) else path
