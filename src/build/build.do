// Turns a checked program into C files, objects and an executable, redoing
// only what changed.
//
// An object file exists only if it matches the C beside it: rewriting a C file
// or header deletes its object first. A build that stops halfway therefore
// never leaves a stale object behind.

import { checkProgram, succeeded } from "../check/check"
import { Program, loadProgram } from "../check/program"
import { emitMain, emitModule } from "../emit/module"
import { buildDeclarations } from "../emit/values"
import { placeDeclarations } from "../facts/declarations"
import {
  deleteFile, environment, execute, fileExists, listFiles, makeDirectory, readFile, resource, writeIfChanged,
} from "../host/host"
import { LayoutOptions, LayoutStore } from "../layout/layout"
import { parseLayoutStore, renderLayoutStore } from "../layout/layout-file"
import { ModuleResolver } from "../syntax/resolver"
import { Diagnostic, SourceFile } from "../syntax/semantic"

export class BuildOptions {
  // Holds everything generated, including the layout record.
  directory: string
  release: bool = false
  // Forget earlier layouts and start again without gaps.
  compact: bool = false
}

export class BuildReport {
  ok: bool
  // Names of the C files that were compiled.
  compiled: string[] = []
  executable: string = ""
}

// Not valid as a module's file name, so neither can clash.
readonly ENTRY = "program_"
readonly RUNTIME = "runtime_"

// Module paths are relative to the entry file's directory.
export function load(entry: string): Program {
  slash := lastSlash(entry)
  root := if slash < 0 then "." else entry.substring(0, slash)
  name := entry.substring(slash + 1)
  loader := (path: string): Result<SourceFile | none, Diagnostic> => {
    text := readFile(root + path) else { return Success(none) }
    return Success(SourceFile { path, source: text, physicalPath: root + path })
  }
  return loadProgram(ModuleResolver { sources: [], loader }, "/" + name)
}

export function printDiagnostics(program: Program): none {
  for item of program.diagnostics {
    println("${item.module.substring(1)}:${item.span.start.line}:${item.span.start.column}: ${item.severity}: ${item.message}")
  }
}

// Writes C for the whole program. `none` means it had errors.
export function emitProgram(program: Program, options: BuildOptions): string[] | none {
  checked := checkProgram(program)
  printDiagnostics(program)
  if !succeeded(program) { return none }

  layoutFile := options.directory + "/layout.txt"
  // Release layouts must not depend on the history of edits.
  store := if options.release || options.compact then LayoutStore {} else earlierLayouts(layoutFile)
  declarations := buildDeclarations(program)
  placeDeclarations(declarations, store, LayoutOptions { spareRoom: !options.release })

  code := options.directory + "/c"
  makeDirectory(code)
  let names = [RUNTIME, ENTRY]
  if writeIfChanged(code + "/inca.h", resource("runtime/inca.h")) { discardObjects(code) }
  write(code, RUNTIME, resource("runtime/inca.c"), "")
  write(code, ENTRY, emitMain(program, declarations), "")
  for module of checked {
    output := emitModule(program, declarations, store, module)
    write(code, output.name, output.source, output.header)
    names.push(output.name)
  }
  removeOthers(code, names)
  pendingLayout := options.directory + "/layout.next"
  _ := writeIfChanged(pendingLayout, renderLayoutStore(store))
  return names
}

function earlierLayouts(path: string): LayoutStore {
  text := readFile(path) else { return LayoutStore {} }
  store := parseLayoutStore(text) else error {
    println("${path} is damaged (${error}); laying out every type again")
    return LayoutStore {}
  }
  return store
}

function write(directory: string, name: string, source: string, header: string): none {
  base := "${directory}/${name}"
  sourceSame := (readFile(base + ".c") ?? "") == source
  headerSame := header == "" || (readFile(base + ".h") ?? "") == header
  if sourceSame && headerSame { return }
  deleteFile(base + ".o")
  if header != "" { _ := writeIfChanged(base + ".h", header) }
  _ := writeIfChanged(base + ".c", source)
}

function discardObjects(directory: string): none {
  for name of listFiles(directory) { if name.endsWith(".o") { deleteFile("${directory}/${name}") } }
}

// Files of modules that are no longer part of the program.
function removeOthers(directory: string, names: string[]): none {
  let kept: Set<string> = ["inca.h"]
  for name of names { kept.add(name + ".c"); kept.add(name + ".h"); kept.add(name + ".o") }
  for name of listFiles(directory) {
    generated := name.endsWith(".c") || name.endsWith(".h") || name.endsWith(".o")
    if generated && !kept.has(name) { deleteFile("${directory}/${name}") }
  }
}

export function build(program: Program, options: BuildOptions): BuildReport {
  names := emitProgram(program, options) else { return BuildReport { ok: false } }
  code := options.directory + "/c"
  given := environment("CC")
  compiler := if given == "" then "cc" else given
  let flags = "-std=c11 -fwrapv -fno-strict-aliasing ${if options.release then "-O2" else "-O0"}"
  extra := environment("INCA_CFLAGS")
  if extra != "" { flags += " " + extra }
  if writeIfChanged(options.directory + "/flags.txt", "${compiler} ${flags}\n") { discardObjects(code) }

  let pending = ""
  let compiled: string[] = []
  let objects = ""
  for name of names {
    objects += "c/${name}.o\n"
    if !fileExists("${code}/${name}.o") {
      pending += name + ".c\n"
      compiled.push(name)
    }
  }
  executable := options.directory + "/program"
  if compiled.length > 0 {
    // One process per core, several files each, so start-up costs little.
    _ := writeIfChanged(options.directory + "/pending.txt", pending)
    batch := if compiled.length > 200 then 16 else 1
    script := "xargs -P $(getconf _NPROCESSORS_ONLN) -n ${batch} ${compiler} ${flags} -c < ../pending.txt"
    if execute("/bin/sh", ["-c", script], code) != 0 { return BuildReport { ok: false, compiled } }
    deleteFile(executable)
  }
  objectsChanged := writeIfChanged(options.directory + "/objects.txt", objects)
  if objectsChanged || !fileExists(executable) {
    deleteFile(executable)
    script := "${compiler} ${extra} -o program @objects.txt"
    if execute("/bin/sh", ["-c", script], options.directory) != 0 { return BuildReport { ok: false, compiled } }
  }
  // Only a finished build decides which layouts later builds must respect.
  _ := writeIfChanged(options.directory + "/layout.txt", readFile(options.directory + "/layout.next")!)
  deleteFile(options.directory + "/layout.next")
  return BuildReport { ok: true, compiled, executable }
}

function lastSlash(path: string): int {
  let index = path.length - 1
  while index >= 0 && path[index] != '/' { index -= 1 }
  return index
}
