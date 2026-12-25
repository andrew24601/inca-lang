// Finds a project, its doof.json and the file its program starts in.

import { complain, fileExists, fullPath, isDirectory, readFile, workingDirectory } from "../host/host"
import { Manifest, parseManifest } from "./manifest"

export class Project {
  // Without a slash at the end.
  directory: string
  manifest: Manifest
  entry: string

  // Whether the program is an application, and not another program of the project.
  isApp(): bool => isFor("macos-app")

  // Whether to make an application for iOS, going by the option --target if it
  // is given.
  isIos(option: string): bool => if option == "" then isFor("ios-app") else option == "ios-app"

  // Whether to make WebAssembly, going by the option --target if it is given.
  isWasm(option: string): bool => if option == "" then isFor("wasm") else option == "wasm"

  private isFor(target: string): bool {
    if manifest.target != target { return false }
    program := entryOf(directory, manifest) else { return false }
    return program == entry
  }
}

// The project around a path, or around the working directory for "". A file is
// the entry itself, and may do without a doof.json; otherwise doof.json names it.
export function findProject(path: string): Result<Project, string> {
  given := withoutSlash(fullPath(if path == "" then workingDirectory() else path))
  if !fileExists(given) { return Failure("Cannot find ${path}") }
  named := !isDirectory(given)
  start := if named then parent(given) else given
  let directory = projectAround(start)
  if directory == "" {
    if !named { return Failure("There is no doof.json in or around ${given}") }
    directory = start
  }
  file := directory + "/doof.json"
  manifest := parseManifest(readFile(file) ?? "{}", "macos") else error { return Failure("${file}: ${error}") }
  for note of manifest.notes { complain("warning: ${file}: ${note}") }
  if named { return Success(Project { directory, manifest, entry: given }) }
  try entry := entryOf(directory, manifest)
  return Success(Project { directory, manifest, entry })
}

// The nearest directory with a doof.json, or "" if there is none.
export function projectAround(start: string): string {
  let directory = start
  while directory != "" && !fileExists(directory + "/doof.json") { directory = parent(directory) }
  return directory
}

function entryOf(directory: string, manifest: Manifest): Result<string, string> {
  if manifest.entry != "" {
    entry := fullPath("${directory}/${manifest.entry}")
    if !fileExists(entry) { return Failure("Cannot find ${entry}, the entry in doof.json") }
    return if isDirectory(entry) then Failure("${entry}, the entry in doof.json, is a directory") else Success(entry)
  }
  for name of ["main.do", "main.inca"] { if fileExists("${directory}/${name}") { return Success("${directory}/${name}") } }
  return Failure("${directory}/doof.json names no entry, and there is no main.do or main.inca")
}

function withoutSlash(path: string): string =>
  if path.length > 1 && path.endsWith("/") then path.substring(0, path.length - 1) else path

export function parent(path: string): string {
  let index = path.length - 1
  while index >= 0 && path[index] != '/' { index -= 1 }
  return path.substring(0, if index < 0 then 0 else index)
}
