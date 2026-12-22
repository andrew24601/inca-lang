// Command-line entry point.

import { checkProgram, succeeded } from "./check/check"
import { BuildOptions, build, emitProgram, load, printDiagnostics } from "./build/build"
import { findProject, parent } from "./build/project"
import { developmentApp } from "./package/develop"
import { PackageOptions, makePackage } from "./package/package"
import { TestOptions, runTests } from "./test/run"
import { Timings, execute, fullPath, isDirectory, workingDirectory } from "./host/host"

// Kept the same as "version" in doof.json; scripts/release.sh checks.
readonly VERSION = "0.0.1"

readonly USAGE = `usage: inca <check|emit|build|run> [<directory> | <file>] [options] [-- program arguments]
       inca package [<directory> | <file>] [options]
       inca test [<path> | <part of a name>] [options]
       inca --version

  check   report errors
  emit    write C files without compiling them
  build   write C files and compile what changed; a macOS application also
          gets a bundle
  run     build, then run the program
          All four take a file, or the project in or around a directory, which
          is this one if none is given. Its doof.json names the file.
  package make an optimized program with its resources, or a macOS application,
          as the project's doof.json says
  test    run the tests of the project around a path, or around this directory;
          those in the path, or whose "file.test.do::testName" has that part

options:
  -o <directory>  where generated files go (default: build, beside the file,
                  or build/inca-program in the project)
  --release       optimize, with layouts that ignore earlier builds
  --compact       lay out every type again without gaps
  --full          check and emit everything, even if it has not changed
  --verbose       list the modules that were checked and the C files compiled
  --timings       show milliseconds spent in each phase

options of test, besides those but --compact:
  --list          name the tests, but do not run them
  --filter <part> only tests whose names have this part as well
  --exact-filter <name>
                  only the test with exactly this name

options of package, besides -o, --full and --timings:
  --distdir <directory>     where the package goes (default: dist)
  --sign                    sign a program that is not an application as an
                            application is, and notarize it if a profile is
                            named; otherwise it is signed ad hoc
  --macos-signing <kind>    developer-id (default), or ad-hoc for this Mac only
  --macos-sign-identity <name>
  --macos-entitlements <file>
  --macos-sandbox           run the application in the App Sandbox
  --macos-notary-profile <name>
                            send it to Apple to be notarized`

function main(arguments: string[]): int {
  if arguments.length == 1 && arguments[0] == "--version" { println("inca ${VERSION}"); return 0 }
  if arguments.length > 0 && arguments[0] == "test" { return test(arguments.slice(1, arguments.length)) }
  if arguments.length > 0 && arguments[0] == "package" { return package_(arguments.slice(1, arguments.length)) }
  if arguments.length == 0 { println(USAGE); return 0 }
  command := arguments[0]
  if !["check", "emit", "build", "run"].contains(command) { println(USAGE); return 2 }
  // What follows "--" is for the program.
  let end = 1
  while end < arguments.length && arguments[end] != "--" { end += 1 }
  rest: string[] := if end < arguments.length then arguments.slice(end + 1, arguments.length) else []
  given := parse(arguments.slice(1, end), ["-o"], ["--release", "--compact", "--full", "--verbose", "--timings"]) else problem { println(problem); return 2 }
  project := findProject(given.path) else problem { println("error: ${problem}"); return 2 }
  entry := project.entry
  release := given.has("--release")
  verbose := given.has("--verbose")

  if command == "check" {
    program := load(entry)
    _ := checkProgram(program)
    printDiagnostics(program)
    return if succeeded(program) then 0 else 1
  }
  let base = fullPath(given.value("-o"))
  if !given.has("-o") {
    base = if given.path == "" || isDirectory(given.path) then project.directory + "/build/inca-program" else parent(entry) + "/build"
  }
  // Release and development objects never mix.
  options := BuildOptions { directory: base + (if release then "/release" else "/dev"), release, compact: given.has("--compact"), full: given.has("--full"), timings: Timings {} }
  if command == "emit" {
    emitted := emitProgram(entry, options) else { return 1 }
    if verbose { for name of emitted.checked { println("checked ${name}") } }
    return 0
  }
  report := build(entry, options)
  if given.has("--timings") { println("timings ${options.timings.text}") }
  if verbose { for name of report.checked { println("checked ${name}") } }
  if verbose { for name of report.compiled { println("compiled ${name}") } }
  if !report.ok { return 1 }
  let program = report.executable
  if project.isApp() {
    bundled := developmentApp(project, program, options.directory) else problem { println("error: ${problem}"); return 1 }
    program = bundled
  }
  return if command == "run" then execute(program, rest, workingDirectory()) else 0
}

function test(arguments: string[]): int {
  given := parse(arguments, ["-o", "--filter", "--exact-filter"], ["--list", "--release", "--full", "--verbose", "--timings"]) else problem { println(problem); return 2 }
  return runTests(TestOptions {
    selector: given.path, filter: given.value("--filter"), exact: given.value("--exact-filter"), directory: given.value("-o"),
    list: given.has("--list"), release: given.has("--release"), full: given.has("--full"), verbose: given.has("--verbose"), timings: given.has("--timings"),
  })
}

function package_(arguments: string[]): int {
  given := parse(
    arguments, ["-o", "--distdir", "--macos-signing", "--macos-sign-identity", "--macos-entitlements", "--macos-notary-profile"],
    ["--full", "--timings", "--macos-sandbox", "--sign"]) else problem { println(problem); return 2 }
  return makePackage(PackageOptions {
    path: given.path, distribution: given.value("--distdir"), directory: given.value("-o"), full: given.has("--full"), timings: given.has("--timings"),
    signing: given.value("--macos-signing"), identity: given.value("--macos-sign-identity"), sandbox: given.has("--macos-sandbox"),
    entitlements: given.value("--macos-entitlements"), notaryProfile: given.value("--macos-notary-profile"),
    sign: given.has("--sign"),
  })
}

class Given {
  let path: string = ""
  options: Map<string, string> = {}
  has(option: string): bool => options.has(option)
  value(option: string): string => options.get(option) ?? ""
}

// Splits arguments into options, some with a value, and at most one other.
function parse(arguments: string[], withValue: string[], flags: string[]): Result<Given, string> {
  given := Given { }
  let index = 0
  while index < arguments.length {
    argument := arguments[index]
    if withValue.contains(argument) {
      index += 1
      if index >= arguments.length { return Failure("${argument} needs a value") }
      given.options.set(argument, arguments[index])
    } else if flags.contains(argument) { given.options.set(argument, "") }
    else if argument.startsWith("-") { return Failure("Unknown option ${argument}") }
    else if given.path != "" { return Failure("There is one argument too many: ${argument}") }
    else { given.path = argument }
    index += 1
  }
  return Success(given)
}
