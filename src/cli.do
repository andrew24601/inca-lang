// Command-line entry point.

import { checkProgram, succeeded } from "./check/check"
import { BuildOptions, build, emitProgram, load, printDiagnostics } from "./build/build"
import { execute, fileExists, fullPath, workingDirectory } from "./host/host"

readonly USAGE = `usage: inca <check|emit|build|run> <file> [options] [-- program arguments]

  check   report errors
  emit    write C files without compiling them
  build   write C files and compile what changed
  run     build, then run the program

options:
  -o <directory>  where generated files go (default: build, beside the file)
  --release       optimize, with layouts that ignore earlier builds
  --compact       lay out every type again without gaps
  --verbose       list the C files that were compiled`

function main(arguments: string[]): int {
  if arguments.length < 2 { println(USAGE); return if arguments.length == 0 then 0 else 2 }
  command := arguments[0]
  file := arguments[1]
  if !["check", "emit", "build", "run"].contains(command) { println(USAGE); return 2 }
  if !fileExists(file) { println("Cannot find ${file}"); return 2 }
  let directory = ""
  let release = false
  let compact = false
  let verbose = false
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
      "--compact" -> { compact = true }
      "--verbose" -> { verbose = true }
      "--" -> { rest = arguments.slice(index + 1, arguments.length); break }
      _ -> { println("Unknown option ${argument}"); return 2 }
    }
    if argument == "--" { break }
    index += 1
  }

  entry := fullPath(file)
  program := load(entry)
  if command == "check" {
    _ := checkProgram(program)
    printDiagnostics(program)
    return if succeeded(program) then 0 else 1
  }
  parent := entry.substring(0, entry.length - baseName(entry).length)
  // Release and development objects never mix.
  base := if directory == "" then parent + "build" else fullPath(directory)
  options := BuildOptions { directory: base + (if release then "/release" else "/dev"), release, compact }
  if command == "emit" { return if emitProgram(program, options) == none then 1 else 0 }
  report := build(program, options)
  if verbose { for name of report.compiled { println("compiled ${name}") } }
  if !report.ok { return 1 }
  return if command == "run" then execute(report.executable, rest, workingDirectory()) else 0
}

function baseName(path: string): string {
  let index = path.length - 1
  while index >= 0 && path[index] != '/' { index -= 1 }
  return path.substring(index + 1)
}
