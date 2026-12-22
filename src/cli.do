// Command-line entry point.

import { checkProgram, succeeded } from "./check/check"
import { BuildOptions, build, emitProgram, load, printDiagnostics } from "./build/build"
import { PackageOptions, makePackage } from "./package/package"
import { TestOptions, runTests } from "./test/run"
import { Timings, execute, fileExists, fullPath, workingDirectory } from "./host/host"

readonly USAGE = `usage: inca <check|emit|build|run> <file> [options] [-- program arguments]
       inca package [<directory> | <file>] [options]
       inca test [<path> | <part of a name>] [options]

  check   report errors
  emit    write C files without compiling them
  build   write C files and compile what changed
  run     build, then run the program
  package make an optimized program with its resources, or a macOS application,
          as the project's doof.json says
  test    run the tests of the project around a path, or around this directory;
          those in the path, or whose "file.test.do::testName" has that part

options:
  -o <directory>  where generated files go (default: build, beside the file)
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
  --macos-signing <kind>    developer-id (default), or ad-hoc for this Mac only
  --macos-sign-identity <name>
  --macos-entitlements <file>
  --macos-sandbox           run the application in the App Sandbox
  --macos-notary-profile <name>
                            send it to Apple to be notarized`

function main(arguments: string[]): int {
  if arguments.length > 0 && arguments[0] == "test" { return test(arguments.slice(1, arguments.length)) }
  if arguments.length > 0 && arguments[0] == "package" { return package_(arguments.slice(1, arguments.length)) }
  if arguments.length < 2 { println(USAGE); return if arguments.length == 0 then 0 else 2 }
  command := arguments[0]
  file := arguments[1]
  if !["check", "emit", "build", "run"].contains(command) { println(USAGE); return 2 }
  if !fileExists(file) { println("Cannot find ${file}"); return 2 }
  let directory = ""
  let release = false
  let compact = false
  let full = false
  let verbose = false
  let showTimings = false
  let rest: string[] = []
  let index = 2
  while index < arguments.length {
    argument := arguments[index]
    case argument {
      "-o" -> {
        index += 1
        if index >= arguments.length { println("-o needs a directory"); return 2 }
        directory = arguments[index]
      }
      "--release" -> { release = true }
      "--full" -> { full = true }
      "--compact" -> { compact = true }
      "--verbose" -> { verbose = true }
      "--timings" -> { showTimings = true }
      "--" -> { rest = arguments.slice(index + 1, arguments.length); break }
      _ -> { println("Unknown option ${argument}"); return 2 }
    }
    if argument == "--" { break }
    index += 1
  }

  entry := fullPath(file)
  if command == "check" {
    program := load(entry)
    _ := checkProgram(program)
    printDiagnostics(program)
    return if succeeded(program) then 0 else 1
  }
  parent := entry.substring(0, entry.length - baseName(entry).length)
  // Release and development objects never mix.
  base := if directory == "" then parent + "build" else fullPath(directory)
  options := BuildOptions { directory: base + (if release then "/release" else "/dev"), release, compact, full, timings: Timings {} }
  if command == "emit" {
    emitted := emitProgram(entry, options) else { return 1 }
    if verbose { for name of emitted.checked { println("checked ${name}") } }
    return 0
  }
  report := build(entry, options)
  if showTimings { println("timings ${options.timings.text}") }
  if verbose { for name of report.checked { println("checked ${name}") } }
  if verbose { for name of report.compiled { println("compiled ${name}") } }
  if !report.ok { return 1 }
  return if command == "run" then execute(report.executable, rest, workingDirectory()) else 0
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
    ["--full", "--timings", "--macos-sandbox"]) else problem { println(problem); return 2 }
  return makePackage(PackageOptions {
    path: given.path, distribution: given.value("--distdir"), directory: given.value("-o"), full: given.has("--full"), timings: given.has("--timings"),
    signing: given.value("--macos-signing"), identity: given.value("--macos-sign-identity"), sandbox: given.has("--macos-sandbox"),
    entitlements: given.value("--macos-entitlements"), notaryProfile: given.value("--macos-notary-profile"),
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

function baseName(path: string): string {
  let index = path.length - 1
  while index >= 0 && path[index] != '/' { index -= 1 }
  return path.substring(index + 1)
}
