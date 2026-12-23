// Turns a checked program into C files, objects and an executable, redoing
// only what changed.
//
// An object file exists only if it matches the C beside it: rewriting a C file
// or header deletes its object first. A build that stops halfway therefore
// never leaves a stale object behind.

import { answer, declaredQuestion, importsQuestion } from "../check/answers"
import { Session, succeeded } from "../check/check"
import { CheckedModule } from "../check/tree"
import { ClassInfo, FunctionInfo, Module, Program, SEPARATOR, loadProgram } from "../check/program"
import { ModuleOutput, emitInterface, emitMain, emitModule, fileName } from "../emit/module"
import { emitNative, importsC, importsCxx } from "../emit/native"
import { buildDeclarations } from "../emit/values"
import { placeDeclarations } from "../facts/declarations"
import { Facts } from "../facts/facts"
import {
  Timings, complain, deleteFile, environment, executeCaptured, fileExists, fileStamp, fingerprint, fullPath, invalidUtf8, listFiles, makeDirectory, readFile, replaceLink, resource, resourceDirectory, writeIfChanged,
} from "../host/host"
import { LayoutOptions, LayoutStore } from "../layout/layout"
import { compareText, parseLayoutStore, renderLayoutStore } from "../layout/layout-file"
import { planLinks, placeLinks } from "../package/resources"
import { SourceSpan } from "../syntax/ast"
import { ModuleResolver, STANDARD, locate, relativeBase } from "../syntax/resolver"
import { Diagnostic, SemanticLocation, SemanticSpan, SourceFile } from "../syntax/semantic"
import { Compiling, NOT_FOUND, noCompiler } from "./compile"
import { Package, Packages } from "./packages"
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
  // More for the C and C++ compilers, and for linking.
  flags: string = ""
  // For linking alone.
  linkFlags: string = ""
  // The text of the entry file, if it is not a file but made up. It stands for
  // the project in whose directory it seems to be.
  generated: string | none = none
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
export function load(entry: string): Program => loadWith(entry, none, none).program

// With a saved state, unchanged files are loaded without function bodies.
function loadWith(entry: string, generated: string | none, saved: SavedState | none): Loaded {
  slash := lastSlash(entry)
  root := fullPath(if slash < 0 then "." else entry.substring(0, slash))
  name := entry.substring(slash + 1)
  stamps: Map<string, string> := {}
  library := resourceDirectory() + "/std"
  loader := (path: string): Result<SourceFile | none, Diagnostic> => {
    physicalPath := if path.startsWith(STANDARD) then "${library}/${path.substring(STANDARD.length)}" else locate(root, path)
    // Taken before reading, so a change after it shows next time.
    given := if path == "/" + name then generated else none
    stamp := if given != none then "${fingerprint(given!)}" else fileStamp(physicalPath)
    if stamp == "" { return Success(none) }
    stamps.set(path, stamp)
    if state := saved {
      if known := state.sources.get(path) && known.stamp == stamp {
        return Success(SourceFile { path, source: known.text, physicalPath, stub: true })
      }
    }
    text := given ?? readFile(physicalPath) else { return Failure(unreadable(path, 1, "This file cannot be read")) }
    invalid := invalidUtf8(text)
    if invalid >= 0 {
      let line = 1
      for index of 0..<invalid { if text[index] == '\n' { line += 1 } }
      return Failure(unreadable(path, line, "This file is not valid UTF-8"))
    }
    return Success(SourceFile { path, source: text, physicalPath })
  }
  complete := (source: SourceFile): string | none => if generated != none && source.path == "/" + name then generated else readFile(source.physicalPath)
  program := loadProgram(ModuleResolver { sources: [], loader, root, complete }, "/" + name)
  program.root = root
  program.library = library
  checkHeaders(program)
  if environment("INCA_CHECK_LEAKS") == "" { program.keep() }
  return Loaded { program, stamps }
}

function unreadable(path: string, line: int, message: string): Diagnostic {
  at := SemanticLocation { line, column: 1, offset: 0 }
  return Diagnostic { severity: "error", message, module: path, span: SemanticSpan { start: at, end: at } }
}

// The C compiler would only find out after `check` said that all is well.
function checkHeaders(program: Program): none {
  for module of program.modules {
    seen: Set<string> := []
    for import_ of nativeImports(module) {
      if import_.header == "" || import_.header.startsWith("<") || seen.has(import_.header) { continue }
      seen.add(import_.header)
      if fileStamp(program.physical(relativeBase(module.file, import_.header, program.root))) != "" { continue }
      program.error(module, import_.span, "Cannot find the header \"${import_.header}\"")
    }
  }
}

// Something that a module imports from C or C++, and its name there.
class NativeImport { name: string; header: string; span: SourceSpan }

function nativeImports(module: Module): NativeImport[] {
  let found: NativeImport[] = []
  for _, entity of module.own {
    case entity {
      class_: ClassInfo -> {
        given := class_.declaration
        if given.native_ { found.push(NativeImport { name: if given.nativeCppName == "" then given.name else given.nativeCppName, header: given.nativeHeader, span: given.span }) }
      }
      function_: FunctionInfo -> {
        given := function_.declaration
        if given.native_ { found.push(NativeImport { name: if given.nativeCppName == "" then given.name else given.nativeCppName, header: given.nativeHeader, span: given.span }) }
      }
      _ -> { }
    }
  }
  return found
}

// Compilers and linkers speak of generated files. This says which imports they
// mean, going by the names they mention.
function blameImports(program: Program, said: string, linking: bool): none {
  for module of program.modules {
    for import_ of nativeImports(module) {
      if !mentions(said, import_.name) { continue }
      problem := if linking then "No C or C++ code that is part of the program defines \"${import_.name}\""
        else "\"${import_.name}\" cannot be used as it is imported${if import_.header == "" then "" else " from ${import_.header}"}; the compiler says why above"
      complain("${module.file.substring(1)}:${import_.span.start.line}:${import_.span.start.column}: error: ${problem}")
    }
  }
}

// Whether a message has a name in quotes. Linkers may put a "_" before it, and
// C++ has parameters or members after it.
function mentions(said: string, name: string): bool {
  for start of ["'", "\"", "`", "'_", "\"_", "`_"] {
    for end of ["'", "\"", "(", "::"] { if said.contains(start + name + end) { return true } }
  }
  return false
}

export function printDiagnostics(program: Program): none {
  for item of program.diagnostics {
    println("${item.module.substring(1)}:${item.span.start.line}:${item.span.start.column}: ${item.severity}: ${item.message}")
  }
}

class Emitted {
  // C files, without extension.
  names: string[]
  program: Program
  // Units that were checked and emitted, not reused.
  checked: string[]
  // The extensions of those of the names that are not C.
  others: Map<string, string>
  packages: Package[]
}

// Writes C for the whole program. `none` means it had errors.
// Files are given to `compiling` as soon as they are written.
export function emitProgram(entry: string, options: BuildOptions, compiling: Compiling | none = none): Emitted | none {
  if !options.full {
    if saved := readState(options.directory) {
      if emitted := emitWith(entry, saved, options, compiling) { return emitted }
      // Something is wrong, or changed in a way that needs a fresh look. A
      // full build also has every position it needs for messages.
      options.timings.mark("retry")
    }
  }
  return emitWith(entry, none, options, compiling)
}

// With a saved state, `none` can also mean that it was of no use.
function emitWith(entry: string, saved: SavedState | none, options: BuildOptions, compiling: Compiling | none): Emitted | none {
  loaded := loadWith(entry, options.generated, saved)
  program := loaded.program
  options.timings.mark("parse")
  code := options.directory + "/c"
  makeDirectory(code)
  existing: Set<string> := []
  for name of listFiles(code) { existing.add(name) }
  answers: Map<string, long> := {}

  reuse: Reuse | none := if state := saved then Reuse { program, saved: state, files: existing, fileName, answers } else none
  session := Session { program, isCurrent: (unit) => reuse?.isCurrent(unit) ?? false, savedEffects: (key) => saved!.units.get(key)!.effects }
  if saved != none && program.diagnostics.length > 0 { return none }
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
  save := (name: string, source: string, header: string, extension: string): none => {
    if !isWritten(code, name, source, header, extension) {
      if unchanged { forgetState(options.directory); unchanged = false }
      write(code, name, source, header, extension)
    }
    compiling?.add(name, extension)
  }
  let names = [RUNTIME, ENTRY]
  if writeIfChanged(code + "/inca.h", resource("runtime/inca.h")) { discardObjects(code) }
  // C++ files take longest to compile, so they come first. Modules that import
  // from the same header share the C file beside it.
  natives: Map<string, ModuleOutput> := {}
  others: Map<string, string> := {}
  packages := Packages { library: program.library + "/" }
  addNative := (output: ModuleOutput): none => {
    if natives.has(output.name) { return }
    natives.set(output.name, output)
    names.push(output.name)
    if output.extension != "c" { others.set(output.name, output.extension) }
  }
  for module of program.modules {
    cxx_ := importsCxx(module)
    use := (directory: string): Package | none => {
      package_ := packages.find(directory) else { return none }
      if cxx_ { package_.cxx = true }
      return package_
    }
    if cxx_ || importsC(module) {
      if use(moduleDirectory(program, module)) == none && packages.problem != "" { return giveUp(saved, packages.problem) }
    }
    watched := (path: string): string => "${fileStamp(path)} ${use(path.substring(0, lastSlash(path) + 1))?.state ?? ""}"
    for output of emitNative(program, declarations, store, module, readFile, watched) { addNative(output) }
  }
  for package_ of packages.found {
    if !package_.cxx { continue }
    for source of package_.manifest.sources {
      if fileStamp(package_.directory + source) == "" { return giveUp(saved, "${package_.directory}doof.json: Cannot find \"${source}\", one of the sourceFiles") }
    }
    for source of package_.manifest.sources { addNative(sourceOutput(package_, source, Facts { declarations, store })) }
  }
  if hasCxx(others) {
    for name of ["inca_cxx.hpp", "doof_runtime.hpp"] {
      if !writeIfChanged("${code}/${name}", resource("runtime/" + name)) { continue }
      for user, _ of others { deleteFile("${code}/${user}.o") }
    }
  }
  for _, output of natives { if output.extension != "c" { save(output.name, output.source, output.header, output.extension) } }
  for _, output of natives { if output.extension == "c" { save(output.name, output.source, output.header, output.extension) } }

  save(RUNTIME, resource("runtime/inca.c"), "", "c")
  save(ENTRY, emitMain(program, declarations), "", "c")
  let checked: string[] = []
  let units: FinishedUnit[] = []
  for module of session.modules {
    // Those come with the other C functions, below.
    if !module.native_ { names.push(fileName(module.path)) }
    if module.reused {
      known := saved!.units.get(module.path)!
      units.push(FinishedUnit { key: module.path, questions: known.questions.map((id): string => saved!.questions[id]), needs: known.needs.cloneMutable(), effects: known.effects })
      continue
    }
    checked.push(module.path)
    if module.native_ { units.push(finishUnit(program, module, Facts { declarations, store }, answers)); continue }
    program.log.resume(module.unit)
    output := emitModule(program, declarations, store, module)
    program.log.resume(none)
    save(output.name, output.source, output.header, "c")
    units.push(finishUnit(program, module, output.facts, answers))
  }
  for _, interface_ of program.interfaces {
    output := emitInterface(program, declarations, store, interface_)
    save(output.name, output.source, output.header, "c")
    names.push(output.name)
  }
  compiling?.start()
  removeOthers(code, names, others)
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
  return Emitted { names, program, checked, others, packages: packages.found }
}

// Reports a problem, unless another attempt without the saved state follows.
function giveUp(saved: SavedState | none, problem: string): Emitted | none {
  if saved == none { println("error: ${problem}") }
  return none
}

// Everything a unit asked, with this build's answers.
function finishUnit(program: Program, module: CheckedModule, facts: Facts, answers: Map<string, long>): FinishedUnit {
  unit := module.unit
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
  return FinishedUnit { key: unit.key, questions, needs, effects: module.effects! }
}

function earlierLayouts(path: string): LayoutStore {
  text := readFile(path) else { return LayoutStore {} }
  store := parseLayoutStore(text) else error {
    println("${path} is damaged (${error}); laying out every type again")
    return LayoutStore {}
  }
  return store
}

function isWritten(directory: string, name: string, source: string, header: string, extension: string): bool {
  base := "${directory}/${name}"
  return (readFile("${base}.${extension}") ?? "") == source && (header == "" || (readFile(base + ".h") ?? "") == header)
}

function write(directory: string, name: string, source: string, header: string, extension: string): none {
  base := "${directory}/${name}"
  deleteFile(base + ".o")
  if header != "" { _ := writeIfChanged(base + ".h", header) }
  _ := writeIfChanged("${base}.${extension}", source)
}

function discardObjects(directory: string): none {
  for name of listFiles(directory) { if name.endsWith(".o") { deleteFile("${directory}/${name}") } }
}

// Files of modules that are no longer part of the program.
function removeOthers(directory: string, names: string[], others: Map<string, string>): none {
  let kept: Set<string> = ["inca.h"]
  for name of names { kept.add("${name}.${extensionOf(others, name)}"); kept.add(name + ".h"); kept.add(name + ".o") }
  for name of listFiles(directory) {
    generated := [".c", ".h", ".o", ".m", ".cpp", ".mm"].some((end): bool => name.endsWith(end))
    if generated && !kept.has(name) { deleteFile("${directory}/${name}") }
  }
}

// Whether any of the files needs the C++ compiler, also for linking.
function hasCxx(others: Map<string, string>): bool {
  for _, extension of others { if extension != "m" { return true } }
  return false
}

function extensionOf(others: Map<string, string>, name: string): string {
  extension := others.get(name) else { return "c" }
  return extension
}

// Where a module is, with a slash at the end.
function moduleDirectory(program: Program, module: Module): string {
  path := program.physical(module.file)
  return path.substring(0, lastSlash(path) + 1)
}

// A C++ file that belongs to a package, compiled where the rest is.
function sourceOutput(package_: Package, source: string, facts: Facts): ModuleOutput {
  path := package_.directory + source
  let dot = source.length - 1
  while dot > 0 && source[dot] != '.' { dot -= 1 }
  return ModuleOutput {
    name: fileName("cxx:${package_.directory.substring(1)}${source}"), header: "", facts, extension: source.substring(dot + 1),
    source: "#include \"${path}\"\n// ${fileStamp(path)} ${package_.state}\n",
  }
}

// Puts what the program's manifest lists beside the program, as links.
function placeResources(entry: string, options: BuildOptions): bool {
  directory := options.directory
  packages := Packages { library: "" }
  package_ := packages.find(entry.substring(0, lastSlash(entry) + 1)) else {
    if packages.problem != "" { println("error: ${packages.problem}") }
    return packages.problem == ""
  }
  // The manifest may be that of something else around this file.
  let named = package_.manifest.entry
  if named == "" { named = if fileExists(package_.directory + "main.do") then "main.do" else "main.inca" }
  if options.generated == none && fullPath(package_.directory + named) != entry { return true }
  project := package_.directory.substring(0, package_.directory.length - 1)
  links := planLinks(project, package_.manifest.resources) else problem { println("error: ${problem}"); return false }
  placeLinks(links, directory)
  return true
}

export function build(entry: string, options: BuildOptions): BuildReport {
  code := options.directory + "/c"
  given := environment("CC")
  compiler := if given == "" then "cc" else given
  let flags = "-std=c11 -I . -fwrapv -fno-strict-aliasing ${if options.release then "-O2" else "-O0"}"
  extra := (options.flags + " " + environment("INCA_CFLAGS")).trim()
  if extra != "" { flags += " " + extra }
  givenCxx := environment("CXX")
  compilerCxx := if givenCxx == "" then "c++" else givenCxx
  let flagsCxx = "-std=c++17 -I . -fwrapv -fno-strict-aliasing ${if options.release then "-O2 -DNDEBUG" else "-O0"}"
  if extra != "" { flagsCxx += " " + extra }
  makeDirectory(code)
  if writeIfChanged(options.directory + "/flags.txt", "${compiler} ${flags}\n${compilerCxx} ${flagsCxx}\n") { discardObjects(code) }

  compiling := Compiling { directory: code, command: "${compiler} ${flags}", commandCxx: "${compilerCxx} ${flagsCxx}" }
  emitted := emitProgram(entry, options, compiling) else {
    _ := compiling.finish()
    return BuildReport { ok: false }
  }
  names := emitted.names
  checked := emitted.checked

  let compiled: string[] = []
  let objects = ""
  for name of names {
    objects += "c/${name}.o\n"
    // Those of a build that was stopped are still to do.
    compiling.add(name, extensionOf(emitted.others, name))
    if compiling.taken.has(name) { compiled.push(name) }
  }
  executable := options.directory + "/program"
  if !compiling.finish() {
    blameImports(emitted.program, compiling.problems, false)
    return BuildReport { ok: false, compiled, checked }
  }
  if compiled.length > 0 { deleteFile(executable) }
  options.timings.mark("compile")
  let libraries = ""
  for package_ of emitted.packages {
    for name of package_.manifest.libraries { if !libraries.contains(" -l${name} ") { libraries += " -l${name} " } }
    for name of package_.manifest.frameworks { if !libraries.contains("-framework ${name} ") { libraries += " -framework ${name} " } }
  }
  if writeIfChanged(options.directory + "/libraries.txt", libraries) { deleteFile(executable) }
  if !placeResources(entry, options) { return BuildReport { ok: false, compiled, checked } }
  objectsChanged := writeIfChanged(options.directory + "/objects.txt", objects)
  script := "${if hasCxx(emitted.others) then compilerCxx else compiler} ${extra} ${options.linkFlags} -o program @objects.txt ${environment("INCA_LDFLAGS")}${libraries} -lm -pthread"
  scriptChanged := writeIfChanged(options.directory + "/link.txt", script)
  if objectsChanged || scriptChanged || !fileExists(executable) {
    deleteFile(executable)
    linked := executeCaptured("/bin/sh", ["-c", script], options.directory)
    said := if linked.exitCode == NOT_FOUND then noCompiler(script.split(" ")[0]) else linked.output.trimEnd()
    if said != "" { complain(said) }
    if linked.exitCode != 0 {
      blameImports(emitted.program, said, true)
      return BuildReport { ok: false, compiled, checked }
    }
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
