// Everything the compiler asks of the operating system.

import { exists, isDirectory, mkdir, readText, readTextResource, remove, writeText } from "std/fs"
import { ExecOptions, env, run } from "std/os"
import { MonotonicInstant } from "std/time"
import { absolute, currentWorkingDirectory, executablePath, resourcesDirectory } from "std/path"

// See native_host.h.
export import function fileStamp(path: string): string from "native_host.h" as inca_file_stamp
export import function fingerprint(text: string): long from "native_host.h" as inca_fingerprint
export import isolated function charFromUtf8(text: string): char from "native_host.h" as inca_char_from_utf8
import function linkTarget(path: string): string from "native_host.h" as inca_link_target
import function makeLink(target: string, path: string): bool from "native_host.h" as inca_make_link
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

// Leaves an unchanged file alone, so its timestamp stays true. Returns
// whether it wrote.
export function writeIfChanged(path: string, text: string): bool {
  if old := readFile(path) && old == text { return false }
  writeText(path, text) else error { panic("Cannot write ${path}: ${error}") }
  return true
}

export function deleteFile(path: string): none {
  if exists(path) { remove(path) else error { panic("Cannot delete ${path}: ${error}") } }
}

export function fileExists(path: string): bool => exists(path)

export function makeDirectory(path: string): none {
  if exists(path) { return }
  slash := lastSlash(path)
  if slash > 0 { makeDirectory(path.substring(0, slash)) }
  mkdir(path) else error { panic("Cannot create ${path}: ${error}") }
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
  if !makeLink(target, path) { panic("Cannot make ${path} a link to ${target}") }
}

export function fullPath(path: string): string => absolute(path)!
export function workingDirectory(): string => currentWorkingDirectory()!

export function resourceDirectory(): string => resourcesDirectory()!
export function resource(path: string): string => readTextResource(path)!

export function environment(name: string): string {
  value := env(name) else { return "" }
  return value
}

// Runs a program with this one's own output, and returns its exit code.
export isolated function execute(command: string, args: string[], directory: string): int {
  result := run(command, args, ExecOptions { cwd: directory, inheritOutput: true, processGroupMode: .Inherited }) else error {
    println("Cannot run ${command}: ${error}")
    return 127
  }
  return result.exitCode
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
