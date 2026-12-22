// Small, deterministic module-path resolver for the compiler.
// Sources already present in memory are preferred, then the resolver asks its
// loader for a logical path and caches the answer. This keeps filesystem I/O
// outside the compiler while allowing analysis to discover only transitive
// dependencies.

import { Diagnostic, SourceFile } from "./semantic"

// A successful null means absence; filesystem and acquisition failures remain
// structured diagnostics rather than being collapsed into a missing module.
export type SourceLoader = (path: string): Result<SourceFile | none, Diagnostic>

export function noSourceLoader(path: string): Result<SourceFile | none, Diagnostic> => Success(none)

// Where the modules of `std/...` appear, whatever the program is. No path that
// a program can import from its own files starts like this.
export readonly STANDARD = "/@std/"

export class ModuleResolver {
  sources: SourceFile[]
  loader: SourceLoader
  // The full path of the directory that module paths start from. Without it,
  // nothing above that directory can be imported.
  root: string = ""
  complete: (source: SourceFile): string | none = (source: SourceFile): string | none => none
  private byPath: Map<string, SourceFile> = {}
  // How many of `sources` are in `byPath`; callers may add more.
  private let indexed: int = 0
  private loadedPaths: Set<string> = []
  let failedPaths: string[] = []
  let diagnostics: Diagnostic[] = []

  find(path: string): SourceFile | none {
    while indexed < sources.length {
      if !byPath.has(sources[indexed].path) { byPath.set(sources[indexed].path, sources[indexed]) }
      indexed += 1
    }
    if source := byPath.get(path) { return source }
    if loadedPaths.has(path) { return none }
    loadedPaths.add(path)
    // A missing source is none; a Failure is a load error.
    loaded := loader(path) else diagnostic {
      if failure := diagnostic {
        failedPaths.push(path)
        diagnostics.push(failure)
      }
      return none
    }
    sources.push(loaded)
    return loaded
  }

  // The complete text of a file that `find` returned as a stub.
  reread(path: string): string | none {
    source := byPath.get(path) else { return none }
    return if source.stub then complete(source) else source.source
  }

  // Why a file that is there could not be loaded.
  failure(path: string): Diagnostic | none {
    for index of 0..<failedPaths.length { if failedPaths[index] == path { return diagnostics[index] } }
    return none
  }

  failed(path: string): bool {
    for failed of failedPaths { if failed == path { return true } }
    return false
  }

  resolve(importer: string, specifier: string): string {
    base := if specifier.startsWith(".")
      then relativeBase(importer, specifier, root)
      else if specifier.startsWith("std/") then STANDARD + specifier.substring(4)
      else "/${specifier}"
    if base.endsWith(".do") || base.endsWith(".inca") { return base }
    // Prefer the importer's own extension, so mixed projects stay predictable.
    extensions := if importer.endsWith(".inca") then [".inca", ".do"] else [".do", ".inca"]
    for extension of extensions { if find(base + extension) != none || failed(base + extension) { return base + extension } }
    for extension of extensions { if find("${base}/index${extension}") != none || failed("${base}/index${extension}") { return "${base}/index${extension}" } }
    return base + extensions[0]
  }
}

// The module path that a relative import means. It is normalized, so that each
// file has one path: files above the root start with "/..", and leaving the
// root and coming back into it is the same as staying.
export function relativeBase(importer: string, specifier: string, root: string): string {
  above := segmentsOf(root)
  let up = 0
  let down: string[] = []
  steps := segmentsOf(importer)
  _ := steps.pop()
  for segment of segmentsOf(specifier) { steps.push(segment) }
  for segment of steps {
    if segment == "." { continue }
    if segment == ".." {
      if down.length > 0 { _ := down.pop() }
      else if up < above.length { up += 1 }
    } else if down.length == 0 && up > 0 && above[above.length - up] == segment { up -= 1 }
    else { down.push(segment) }
  }
  let path = ""
  for _ of 0..<up { path += "/.." }
  for segment of down { path += "/${segment}" }
  return path
}

function segmentsOf(path: string): string[] {
  let segments: string[] = []
  for segment of path.split("/") { if segment != "" { segments.push(segment) } }
  return segments
}

// Where a module path is on disk, for a root given as a full path. The steps up
// are taken by name here, because the system would follow symbolic links first.
export function locate(root: string, path: string): string {
  let directory = root
  let rest = path
  while rest == "/.." || rest.startsWith("/../") {
    let end = directory.length - 1
    while end > 0 && directory[end] != '/' { end -= 1 }
    directory = directory.substring(0, end)
    rest = rest.substring(3)
  }
  return directory + rest
}
