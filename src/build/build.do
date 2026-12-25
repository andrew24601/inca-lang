// Turns a checked program into C files, objects and an executable, redoing
// only what changed.
//
// An object file exists only if it matches the C beside it: rewriting a C file
// or header deletes its object first. A build that stops halfway therefore
// never leaves a stale object behind.

import { answer, declaredQuestion, importsQuestion } from "../check/answers"
import { Session, succeeded } from "../check/check"
import { reaching } from "../check/reach"
import { CheckedModule } from "../check/tree"
import { FunctionInfo, Module, Program, SEPARATOR, isCxx, loadProgram } from "../check/program"
import { ModuleOutput, emitInterface, emitLibrary, emitMain, emitModule, fileName } from "../emit/module"
import { Library, callerName, declaresWaiting, describeFunctions, explained, libraryOf } from "./library"
import { emitNative, importsC } from "../emit/native"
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
import { findIosTools } from "./ios"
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
  // More for the C compiler, and for linking.
  flags: string = ""
  // For linking alone.
  linkFlags: string = ""
  // The text of the entry file, if it is not a file but made up. It stands for
  // the project in whose directory it seems to be.
  generated: string | none = none
  // Compile to WebAssembly, with Emscripten. An entry file without main() is
  // then a library.
  wasm: bool = false
  let library: Library | none = none
  // Compile for iOS: "simulator" or "device", or "" for this computer.
  ios: string = ""
  // The oldest iOS it runs on.
  iosSystem: string = "16.0"
  // The file name of the result, without an extension.
  name: string = "program"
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
export function load(entry: string, library: Library | none = none): Program => loadWith(entry, library?.text, none).program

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

// A function that a module imports from C, and its name there.
class NativeImport { name: string; header: string; span: SourceSpan }

function nativeImports(module: Module): NativeImport[] {
  let found: NativeImport[] = []
  for _, entity of module.own {
    function_ := entity as FunctionInfo else { continue }
    given := function_.declaration
    if !given.native_ || isCxx(function_) { continue }
    found.push(NativeImport { name: if given.nativeCppName == "" then given.name else given.nativeCppName, header: given.nativeHeader, span: given.span })
  }
  return found
}

// Compilers and linkers speak of generated files. This says which imports they
// mean, going by the names they mention.
function blameImports(program: Program, said: string, linking: bool): none {
  for module of program.modules {
    for import_ of nativeImports(module) {
      if !mentions(said, import_.name) { continue }
      problem := if linking then "No C code that is part of the program defines \"${import_.name}\""
        else "\"${import_.name}\" cannot be used as it is imported${if import_.header == "" then "" else " from ${import_.header}"}; the compiler says why above"
      complain("${module.file.substring(1)}:${import_.span.start.line}:${import_.span.start.column}: error: ${problem}")
    }
  }
}

// Whether a message has a name in quotes. Linkers may put a "_" before it.
function mentions(said: string, name: string): bool {
  if "${said}\n".contains("undefined symbol: ${name}\n") || said.contains("undefined symbol: ${name} ") { return true }
  for start of ["'", "\"", "`", "'_", "\"_", "`_"] {
    for end of ["'", "\""] { if said.contains(start + name + end) { return true } }
  }
  // Or a line of C that calls or declares it.
  for before of [" ", "*", "("] { if said.contains(before + name + "(") { return true } }
  return false
}

export function printDiagnostics(program: Program, library: Library | none = none): none {
  shown := if given := library then explained(given, program.entry?.file ?? "", program.diagnostics) else program.diagnostics
  for item of shown {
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
  if options.wasm && options.generated == none { options.library = libraryOf(readFile(entry) ?? "") }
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
  loaded := loadWith(entry, options.library?.text ?? options.generated, saved)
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
    if saved == none { printDiagnostics(program, options.library) }
    return none
  }
  options.timings.mark("check")

  layoutFile := options.directory + "/layout.txt"
  // Release layouts must not depend on the history of edits.
  store := if options.release || options.compact then LayoutStore {} else earlierLayouts(layoutFile)
  if options.wasm { store.pointerSize = 4 }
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

  if library := options.library { findWaiting(program, session.modules, library) }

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
  // Objective-C files take longest to compile, so they come first. Modules that
  // import from the same header share the C file beside it.
  natives: Map<string, ModuleOutput> := {}
  others: Map<string, string> := {}
  packages := Packages { library: program.library + "/", platform: platformOf(options) }
  addNative := (output: ModuleOutput): none => {
    if natives.has(output.name) { return }
    natives.set(output.name, output)
    names.push(output.name)
    if output.extension != "c" { others.set(output.name, output.extension) }
  }
  for module of program.modules {
    if importsC(module) && packages.find(moduleDirectory(program, module)) == none && packages.problem != "" { return giveUp(saved, packages.problem) }
    for output of emitNative(program, declarations, store, module, readFile) { addNative(output) }
  }
  // Emscripten has a zlib of its own, which it fetches when it is first used.
  if options.wasm && packages.found.some(=> it.manifest.libraries.contains("z")) { compiling?.addFlag("--use-port=zlib") }
  for _, output of natives { if output.extension != "c" { save(output.name, output.source, output.header, output.extension) } }
  for _, output of natives { if output.extension == "c" { save(output.name, output.source, output.header, output.extension) } }

  save(RUNTIME, resource("runtime/inca.c"), "", "c")
  save(ENTRY, if library := options.library then emitLibrary(program, declarations, library.functions.map((function_): string => function_.name), callerName) else emitMain(program, declarations, options.ios != ""), "", "c")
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

// Works out which functions of a library can wait for JavaScript.
function findWaiting(program: Program, modules: CheckedModule[], library: Library): none {
  headers: Map<string, string> := {}
  let goals: string[] = []
  for key, function_ of program.functions {
    given := function_.declaration
    if !given.native_ || given.nativeHeader == "" || given.nativeHeader.startsWith("<") { continue }
    path := program.physical(relativeBase(function_.module.file, given.nativeHeader, program.root))
    if !headers.has(path) { headers.set(path, readFile(path) ?? "") }
    if declaresWaiting(headers.get(path)!, if given.nativeCppName == "" then given.name else given.nativeCppName) { goals.push(key) }
  }
  if goals.length == 0 { return }
  found := reaching(program, modules, goals)
  for function_ of library.functions { function_.waits = found.has("${program.entry!.path}:${callerName(function_.name)}") }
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
    generated := [".c", ".h", ".o", ".m"].some((end): bool => name.endsWith(end))
    if generated && !kept.has(name) { deleteFile("${directory}/${name}") }
  }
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

// Puts what the program's manifest lists beside the program, as links.
function placeResources(entry: string, options: BuildOptions): bool {
  directory := options.directory
  packages := Packages { library: "", platform: platformOf(options) }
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
  given := environment(if options.wasm then "EMCC" else "CC")
  compiler := if given != "" then given else if options.wasm then "emcc" else "cc"
  // Standard C alone hides what Emscripten's C library has from POSIX.
  posix := if options.wasm then " -D_GNU_SOURCE${WASM_JUMPS}" else ""
  let sdk = ""
  if options.ios != "" {
    tools := findIosTools(options.ios, options.iosSystem) else problem {
      println("error: ${problem}")
      return BuildReport { ok: false }
    }
    sdk = " " + tools.flags
  }
  let flags = "-std=c11${posix}${sdk} -I . -fwrapv -fno-strict-aliasing ${if options.release then "-O2 -DNDEBUG" else "-O0"}"
  extra := (options.flags + " " + environment("INCA_CFLAGS")).trim()
  if extra != "" { flags += " " + extra }
  makeDirectory(code)
  if writeIfChanged(options.directory + "/flags.txt", "${compiler} ${flags}\n") { discardObjects(code) }

  compiling := Compiling { directory: code, command: "${compiler} ${flags}" }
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
  output := options.name + (if options.wasm then ".js" else "")
  executable := "${options.directory}/${output}"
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
  script := "${compiler}${sdk} ${extra} ${options.linkFlags} -o ${output} @objects.txt ${wasmFlags(options)}${environment("INCA_LDFLAGS")}${libraries} -lm${if options.wasm then "" else " -pthread"}"
  scriptChanged := writeIfChanged(options.directory + "/link.txt", script)
  loaderChanged := if library := options.library then writeIfChanged(options.directory + "/library.js", loaderText(library, options.name)) else false
  if objectsChanged || scriptChanged || loaderChanged || !fileExists(executable) {
    deleteFile(executable)
    linked := executeCaptured("/bin/sh", ["-c", script], options.directory)
    let said = if linked.exitCode == NOT_FOUND then noCompiler(script.split(" ")[0]) else linked.output.trimEnd()
    if options.library != none { said = withoutHost(said) }
    if said != "" { complain(said) }
    if linked.exitCode != 0 || options.library != none && said.contains("undefined symbol: ") {
      deleteFile(executable)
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

// Panics that are caught must not pass through JavaScript, which could not wait
// then.
readonly WASM_JUMPS = " -sSUPPORT_LONGJMP=wasm"

function platformOf(options: BuildOptions): string =>
  if options.wasm then "wasm" else if options.ios == "device" then "iosDevice" else if options.ios != "" then "iosSimulator" else "macos"

// For linking. A program is a script that Node runs, with the files, variables
// and exit code of any other program. A library also works in browsers, so it
// has only files in memory.
function wasmFlags(options: BuildOptions): string {
  if !options.wasm { return "" }
  let flags = "${WASM_JUMPS.substring(1)} -sALLOW_MEMORY_GROWTH -sSTACK_SIZE=4MB "
  if options.release { flags += "-O2 " }
  if options.library == none { return flags + "-sENVIRONMENT=node -sNODERAWFS -sEXIT_RUNTIME -sEXECUTABLE " }
  return flags + "--no-entry -sENVIRONMENT=node,web,worker -sMODULARIZE -sEXPORT_NAME=incaCreate -sEXPORTED_FUNCTIONS=_malloc,_free " +
    "-sEXPORTED_RUNTIME_METHODS=UTF8ToString,stringToUTF8,lengthBytesUTF8 --extern-post-js library.js " +
    // Those of the host are undefined; `missing` finds the others.
    "-sERROR_ON_UNDEFINED_SYMBOLS=0 -Wno-js-compiler "
}

// What Emscripten says of a library, but for the functions that JavaScript
// will provide; see INCA_HOST in inca.h.
function withoutHost(said: string): string {
  let text = ""
  for line of said.split("\n") { if !line.contains("inca_host_") && !line.contains("inca_wait_") { text += line + "\n" } }
  return text.trimEnd()
}

function loaderText(library: Library, name: string): string =>
  resource("runtime/library.js").replace("INCA_FUNCTIONS", describeFunctions(library)).replace("INCA_WASM", "\"${name}.wasm\"")

function lastSlash(path: string): int {
  let index = path.length - 1
  while index >= 0 && path[index] != '/' { index -= 1 }
  return index
}
