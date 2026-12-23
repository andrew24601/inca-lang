// Everything the compiler asks of the operating system.

import { BlobReader } from "std/blob"
import { exists, mkdir, readText, readTextResource, remove, writeText } from "std/fs"
import { ExecOptions, env, run } from "std/os"
import { MonotonicInstant } from "std/time"
import { absolute, currentWorkingDirectory, executablePath, resourcesDirectory } from "std/path"

// See native_host.h.
export import function fileStamp(path: string): string from "native_host.h" as inca_file_stamp
export import function fingerprint(text: string): long from "native_host.h" as inca_fingerprint
export import isolated function charFromUtf8(text: string): char from "native_host.h" as inca_char_from_utf8
import function _copyFile(from: string, to: string): string from "native_host.h" as inca_copy_file
import function _removeTree(path: string): string from "native_host.h" as inca_remove_tree
import function processors(): int from "native_host.h" as inca_processors
import isolated function nextTicket(): int from "native_host.h" as inca_next_ticket
import function linkTarget(path: string): string from "native_host.h" as inca_link_target
import function makeLink(target: string, path: string): bool from "native_host.h" as inca_make_link
// Where the first byte is that is not part of valid UTF-8, or -1.
export import function invalidUtf8(text: string): int from "native_host.h" as inca_invalid_utf8
// Writes a line where errors go, apart from what a program prints.
export import function complain(text: string): none from "native_host.h" as inca_complain
import function quit(status: int): none from "native_host.h" as inca_quit
import function listNames(path: string): string from "native_host.h" as inca_list_names

// Identifies this build of the compiler. Empty if that cannot be told.
export function compilerStamp(): string {
  path := executablePath() else { return "" }
  return fileStamp(path)
}

export function readFile(path: string): string | none {
  if !exists(path) || isDirectory(path) { return none }
  text := readText(path) else { return none }
  return text
}

// Ends the compiler, for what is wrong with the machine rather than with the
// program, such as a full disk.
function stop(problem: string): none {
  println("error: ${problem}")
  quit(1)
}

// Leaves an unchanged file alone, so its timestamp stays true. Returns
// whether it wrote.
export function writeIfChanged(path: string, text: string): bool {
  if old := readFile(path) && old == text { return false }
  writeText(path, text) else error { stop("Cannot write ${path}: ${error}") }
  return true
}

export function deleteFile(path: string): none {
  if exists(path) { remove(path) else error { stop("Cannot delete ${path}: ${error}") } }
}

export function fileExists(path: string): bool => exists(path)
// Also of a link to one.
export function isDirectory(path: string): bool => exists(path + "/.")

export function isLink(path: string): bool => linkTarget(path) != ""

export function makeDirectory(path: string): none {
  if exists(path) { return }
  slash := lastSlash(path)
  if slash > 0 { makeDirectory(path.substring(0, slash)) }
  mkdir(path) else error { stop("Cannot create ${path}: ${error}") }
}

export function listFiles(path: string): string[] {
  let names: string[] = []
  for name of listNames(path).split("\n") { if name != "" { names.push(name) } }
  return names
}

// Makes `path` a symbolic link to `target`. Whatever else is there stays.
export function replaceLink(target: string, path: string): none {
  if linkTarget(path) == target { return }
  slash := lastSlash(path)
  makeDirectory(path.substring(0, slash))
  if !makeLink(target, path) { stop("Cannot make ${path} a link to ${target}") }
}

export function fullPath(path: string): string => absolute(path)!
export function workingDirectory(): string => currentWorkingDirectory()!

export function resourceDirectory(): string => resourcesDirectory()!
export function resource(path: string): string => readTextResource(path)!

export function environment(name: string): string {
  value := env(name) else { return "" }
  return value
}

// Runs a program with this one's own output, and returns its exit code. It reads
// nothing, unless it is given this one's own `input` too.
export isolated function execute(command: string, args: string[], directory: string, input: bool = false): int {
  result := run(command, args, ExecOptions { cwd: directory, withStdin: !input, inheritOutput: true, processGroupMode: .Inherited }) else error {
    println("Cannot run ${command}: ${error}")
    return 127
  }
  return result.exitCode
}

// Copies the contents of a file and who may do what with it, over whatever is
// there. Creates the directory it goes into.
export function copyFile(from: string, to: string): Result<none, string> {
  makeDirectory(to.substring(0, lastSlash(to)))
  problem := _copyFile(from, to)
  return if problem == "" then Success() else Failure("Cannot copy ${from} to ${to}: ${problem}")
}

// Deletes a directory with all in it. What links lead to stays.
export function removeTree(path: string): Result<none, string> {
  problem := _removeTree(path)
  return if problem == "" then Success() else Failure("Cannot delete ${path}: ${problem}")
}

// How a program ended, with all it wrote.
export class Outcome { readonly exitCode: int; readonly output: string }

// Runs a program with nothing to read. Very long output is cut off.
export isolated function executeCaptured(command: string, arguments: string[], directory: string): Outcome {
  options := ExecOptions { cwd: directory, withStdin: false, mergeStderrIntoStdout: true, maxOutputBytes: 1000000L, processGroupMode: .Inherited }
  result := run(command, arguments, options) else error { return Outcome { exitCode: 127, output: "Cannot run ${command}: ${error}" } }
  text := BlobReader(result.stdout).readString(long(result.stdout.length))
  return Outcome { exitCode: result.exitCode, output: if result.stdoutTruncated then text + "\n(more was written)" else text }
}

// Runs a program once with each argument, as many at a time as there are
// processors. The outcomes are in the order of the arguments. This works only
// once, as the threads share a count of the arguments taken.
export function executeAll(command: string, arguments: readonly string[], directory: string): Outcome[] {
  let workers: Promise<Finished[]>[] = []
  for _ of 0..<processors() { workers.push(async executeSome(command, arguments, directory)) }
  let byIndex: Map<int, Outcome> = {}
  for worker of workers { for finished of worker.get()! { byIndex.set(finished.index, finished.outcome) } }
  let outcomes: Outcome[] = []
  for index of 0..<arguments.length { outcomes.push(byIndex.get(index)!) }
  return outcomes
}

class Finished { readonly index: int; readonly outcome: Outcome }

// Never waits for the other threads: doof's could then all wait for each other.
isolated function executeSome(command: string, arguments: readonly string[], directory: string): Finished[] {
  let done: Finished[] = []
  while true {
    index := nextTicket()
    if index >= arguments.length { return done }
    done.push(Finished { index, outcome: executeCaptured(command, [arguments[index]], directory) })
  }
}

function lastSlash(path: string): int {
  let index = path.length - 1
  while index >= 0 && path[index] != '/' { index -= 1 }
  return index
}

// Reports how long each phase of a build took.
export class Timings {
  let text: string = ""
  private let last: MonotonicInstant = MonotonicInstant.now()

  // Names the phase that just ended.
  mark(phase: string): none {
    now := MonotonicInstant.now()
    millis := now.durationSince(last).toNanos() \ 1000000L
    text += "${phase} ${millis} "
    last = now
  }
}
