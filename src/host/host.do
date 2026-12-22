// Everything the compiler asks of the operating system. Kept in one place so
// that only this file needs replacing when the compiler builds itself.

import { exists, isDirectory, mkdir, readDir, readText, readTextResource, remove, writeText } from "std/fs"
import { ExecOptions, env, run } from "std/os"
import { absolute, currentWorkingDirectory } from "std/path"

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
  entries := readDir(path) else { return names }
  for entry of entries { names.push(entry.name) }
  return names
}

export function fullPath(path: string): string => absolute(path)!
export function workingDirectory(): string => currentWorkingDirectory()!

export function resource(path: string): string => readTextResource(path)!

export function environment(name: string): string {
  value := env(name) else { return "" }
  return value
}

// Runs a program with this one's own output, and returns its exit code.
export function execute(command: string, args: string[], directory: string): int {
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
