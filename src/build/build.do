// Turns a checked program into C files, objects and an executable, redoing
// only what changed.
//
// An object file exists only if it matches the C beside it: rewriting a C file
// or header deletes its object first. A build that stops halfway therefore
// never leaves a stale object behind.

import { answer, declaredQuestion, importsQuestion } from "../check/answers"
import { Session, succeeded } from "../check/check"
import { Unit } from "../check/units"
import { Program, SEPARATOR, loadProgram } from "../check/program"
import { emitInterface, emitMain, emitModule, fileName } from "../emit/module"
import { emitNative } from "../emit/native"
import { buildDeclarations } from "../emit/values"
import { placeDeclarations } from "../facts/declarations"
import { Facts } from "../facts/facts"
import {
  Timings, deleteFile, environment, execute, fileExists, fileStamp, fingerprint, fullPath, listFiles, makeDirectory, readFile, resource, resourceDirectory, writeIfChanged,
} from "../host/host"
import { LayoutOptions, LayoutStore } from "../layout/layout"
import { compareText, parseLayoutStore, renderLayoutStore } from "../layout/layout-file"
import { ModuleResolver, STANDARD, locate } from "../syntax/resolver"
import { Diagnostic, SourceFile } from "../syntax/semantic"
import { FACT, FinishedUnit, Reuse, SavedSource, SavedState, forgetState, readState, writeState } from "./state"

export class BuildOptions {
  // Holds everything generated, including the layout record.
  directory: string
  release: bool = false
  // Forget earlier layouts and start again without gaps.
  compact: bool = false
  // Ignore what earlier builds found out, but not their layouts.
  full: bool = false
  timings: Timings = Timings {}
}

export class BuildReport {
  ok: bool
  // Names of the C files that were compiled.
  compiled: string[] = []
  // Modules and generic instances that were checked, not reused.
  checked: string[] = []
  executable: string = ""
}

// Not valid as a module's file name, so neither can clash.
readonly ENTRY = "program_"
readonly RUNTIME = "runtime_"

// A program being built, with the state of each source when it was read.
class Loaded { program: Program; stamps: Map<string, string> }

// Module paths are relative to the entry file's directory, and those outside it
// start with "/..".
export function load(entry: string): Program => loadWith(entry, none).program

// With a saved state, unchanged files are loaded without function bodies.
function loadWith(entry: string, saved: SavedState | none): Loaded {
  slash := lastSlash(entry)
  root := fullPath(if slash < 0 then "." else entry.substring(0, slash))
  name := entry.substring(slash + 1)
  stamps: Map<string, string> := {}
  library := resourceDirectory() + "/std"
  loader := (path: string): Result<SourceFile | none, Diagnostic> => {
    physicalPath := if path.startsWith(STANDARD) then "${library}/${path.substring(STANDARD.length)}" else locate(root, path)
    // Taken before reading, so a change after it shows next time.
    stamp := fileStamp(physicalPath)
    if stamp == "" { return Success(none) }
    stamps.set(path, stamp)
    if state := saved {
      if known := state.sources.get(path) && known.stamp == stamp {
        return Success(SourceFile { path, source: known.text, physicalPath, stub: true })
      }
    }
    text := readFile(physicalPath) else { return Success(none) }
    return Success(SourceFile { path, source: text, physicalPath })
  }
  program := loadProgram(ModuleResolver { sources: [], loader, root, complete: (source) => readFile(source.physicalPath) }, "/" + name)
  program.root = root
  program.library = library
  return Loaded { program, stamps }
}

export function printDiagnostics(program: Program): none {
  for item of program.diagnostics {
    println("${item.module.substring(1)}:${item.span.start.line}:${item.span.start.column}: ${item.severity}: ${item.message}")
  }
}

class Emitted {
  // C files, without extension.
  names: string[]
  // Units that were checked and emitted, not reused.
  checked: string[]
}

// Writes C for the whole program. `none` means it had errors.
export function emitProgram(entry: string, options: BuildOptions): Emitted | none {
  if !options.full {
    if saved := readState(options.directory) {
      if emitted := emitWith(entry, saved, options) { return emitted }
      // Something is wrong, or changed in a way that needs a fresh look. A
      // full build also has every position it needs for messages.
      options.timings.mark("retry")
    }
  }
  return emitWith(entry, none, options)
}

// With a saved state, `none` can also mean that it was of no use.
function emitWith(entry: string, saved: SavedState | none, options: BuildOptions): Emitted | none {
  loaded := loadWith(entry, saved)
  program := loaded.program
  options.timings.mark("parse")
  code := options.directory + "/c"
  makeDirectory(code)
  existing: Set<string> := []
  for name of listFiles(code) { existing.add(name) }
  answers: Map<string, long> := {}

  if saved != none && program.diagnostics.length > 0 { return none }
  reuse: Reuse | none := if state := saved then Reuse { program, saved: state, files: existing, fileName, answers } else none
  session := Session { program, isCurrent: (unit) => reuse?.isCurrent(unit) ?? false }
  session.checkAll()
  if (reuse?.abandoned ?? false) || (saved != none && !succeeded(program)) { return none }
  session.finish()
  if !succeeded(program) {
    if saved == none { printDiagnostics(program) }
    return none
  }
  options.timings.mark("check")

  layoutFile := options.directory + "/layout.txt"
  // Release layouts must not depend on the history of edits.
  store := if options.release || options.compact then LayoutStore {} else earlierLayouts(layoutFile)
  declarations := buildDeclarations(program)
  placeDeclarations(declarations, store, LayoutOptions { spareRoom: !options.release })
  options.timings.mark("layout")

  if plan := reuse {
    current := Facts { declarations, store }
    for key of plan.outdated(current) { if !session.recheck(key) { return none } }
    session.finish()
    if !succeeded(program) { return none }
    options.timings.mark("recheck")
  }

  // From here on files change, so nothing may give up.
  let unchanged = true
  save := (name: string, source: string, header: string): none => {
    if isWritten(code, name, source, header) { return }
    if unchanged { forgetState(options.directory); unchanged = false }
    write(code, name, source, header)
  }
  let names = [RUNTIME, ENTRY]
  if writeIfChanged(code + "/inca.h", resource("runtime/inca.h")) { discardObjects(code) }
  save(RUNTIME, resource("runtime/inca.c"), "")
  save(ENTRY, emitMain(program, declarations), "")
  let checked: string[] = []
  let units: FinishedUnit[] = []
  for module of session.modules {
    // Those come with the other C functions, below.
    if !module.native_ { names.push(fileName(module.path)) }
    if module.reused {
      known := saved!.units.get(module.path)!
      units.push(FinishedUnit { key: module.path, questions: known.questions.map((id): string => saved!.questions[id]), needs: known.needs.cloneMutable() })
      continue
    }
    checked.push(module.path)
    if module.native_ { units.push(finishUnit(program, module.unit, Facts { declarations, store }, answers)); continue }
    program.log.resume(module.unit)
    output := emitModule(program, declarations, store, module)
    program.log.resume(none)
    save(output.name, output.source, output.header)
    units.push(finishUnit(program, module.unit, output.facts, answers))
  }
  // Modules that import from the same header share the C file beside it.
  natives: Set<string> := []
  for module of program.modules {
    for output of emitNative(program, declarations, store, module, readFile) {
      if natives.has(output.name) { continue }
      natives.add(output.name)
      save(output.name, output.source, output.header)
      names.push(output.name)
    }
  }
  for _, interface_ of program.interfaces {
    output := emitInterface(program, declarations, store, interface_)
    save(output.name, output.source, output.header)
    names.push(output.name)
  }
  removeOthers(code, names)
  // The order units are found in depends on what was reused.
  names.sort((a, b) => compareText(a, b))
  pendingLayout := options.directory + "/layout.next"
  _ := writeIfChanged(pendingLayout, renderLayoutStore(store))
  options.timings.mark("emit")

  if saved == none || checked.length > 0 || saved!.units.size != units.length || saved!.sources.size != program.modules.length {
    let sources: SavedSource[] = []
    for module of program.modules { sources.push(SavedSource { file: module.file, stamp: loaded.stamps.get(module.file)!, text: module.declarations }) }
    writeState(options.directory, sources, units, answers)
  }
  options.timings.mark("save")
  return Emitted { names, checked }
}

// Everything a unit asked, with this build's answers.
function finishUnit(program: Program, unit: Unit, facts: Facts, answers: Map<string, long>): FinishedUnit {
  let questions: string[] = []
  if unit.file != "" { questions = [declaredQuestion(unit.file), importsQuestion(unit.file)] }
  for question of unit.questions { questions.push(question) }
  for question of questions {
    if answers.has(question) { continue }
    text := if question.startsWith("implementors") then facts.ask("implementors " + question.substring(question.indexOf(SEPARATOR) + 1)) else answer(program, question)!
    answers.set(question, fingerprint(text))
  }
  for fact, text of facts.recorded {
    questions.push(FACT + fact)
    answers.set(FACT + fact, fingerprint(text))
  }
  let needs: string[] = []
  for need of unit.needs { needs.push(need) }
  return FinishedUnit { key: unit.key, questions, needs }
}

function earlierLayouts(path: string): LayoutStore {
  text := readFile(path) else { return LayoutStore {} }
  store := parseLayoutStore(text) else error {
    println("${path} is damaged (${error}); laying out every type again")
    return LayoutStore {}
  }
  return store
}

function isWritten(directory: string, name: string, source: string, header: string): bool {
  base := "${directory}/${name}"
  return (readFile(base + ".c") ?? "") == source && (header == "" || (readFile(base + ".h") ?? "") == header)
}

function write(directory: string, name: string, source: string, header: string): none {
  base := "${directory}/${name}"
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

export function build(entry: string, options: BuildOptions): BuildReport {
  emitted := emitProgram(entry, options) else { return BuildReport { ok: false } }
  names := emitted.names
  checked := emitted.checked
  code := options.directory + "/c"
  given := environment("CC")
  compiler := if given == "" then "cc" else given
  let flags = "-std=c11 -I . -fwrapv -fno-strict-aliasing ${if options.release then "-O2" else "-O0"}"
  extra := environment("INCA_CFLAGS")
  if extra != "" { flags += " " + extra }
  if writeIfChanged(options.directory + "/flags.txt", "${compiler} ${flags}\n") { discardObjects(code) }

  let pending = ""
  let compiled: string[] = []
  let objects = ""
  existing: Set<string> := []
  for name of listFiles(code) { existing.add(name) }
  for name of names {
    objects += "c/${name}.o\n"
    if !existing.has(name + ".o") {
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
    if execute("/bin/sh", ["-c", script], code) != 0 { return BuildReport { ok: false, compiled, checked } }
    deleteFile(executable)
  }
  options.timings.mark("compile")
  objectsChanged := writeIfChanged(options.directory + "/objects.txt", objects)
  if objectsChanged || !fileExists(executable) {
    deleteFile(executable)
    script := "${compiler} ${extra} -o program @objects.txt ${environment("INCA_LDFLAGS")} -lm"
    if execute("/bin/sh", ["-c", script], options.directory) != 0 { return BuildReport { ok: false, compiled, checked } }
  }
  options.timings.mark("link")
  // Only a finished build decides which layouts later builds must respect.
  _ := writeIfChanged(options.directory + "/layout.txt", readFile(options.directory + "/layout.next")!)
  deleteFile(options.directory + "/layout.next")
  return BuildReport { ok: true, compiled, checked, executable }
}

function lastSlash(path: string): int {
  let index = path.length - 1
  while index >= 0 && path[index] != '/' { index -= 1 }
  return index
}
