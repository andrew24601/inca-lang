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

export class ModuleResolver {
  sources: SourceFile[]
  loader: SourceLoader
  let loadedPaths: string[] = []
  let failedPaths: string[] = []
  let diagnostics: Diagnostic[] = []

  find(path: string): SourceFile | none {
    for source of sources { if source.path == path { return source } }
    for loaded of loadedPaths { if loaded == path { return none } }
    loadedPaths.push(path)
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

  failed(path: string): bool {
    for failed of failedPaths { if failed == path { return true } }
    return false
  }

  resolve(importer: string, specifier: string): string {
    base := if specifier.startsWith(".")
      then relativeBase(importer, specifier)
      else "/${specifier}"
    if base.endsWith(".do") || base.endsWith(".inca") { return base }
    // Prefer the importer's own extension, so mixed projects stay predictable.
    extensions := if importer.endsWith(".inca") then [".inca", ".do"] else [".do", ".inca"]
    for extension of extensions { if find(base + extension) != none { return base + extension } }
    for extension of extensions { if find("${base}/index${extension}") != none { return "${base}/index${extension}" } }
    return base + extensions[0]
  }
}

function relativeBase(importer: string, specifier: string): string {
  let directory = parentDirectory(importer)
  let remaining = specifier
  while remaining.startsWith("../") {
    directory = parentDirectory(directory)
    remaining = remaining.substring(3, remaining.length)
  }
  while remaining.startsWith("./") {
    remaining = remaining.substring(2, remaining.length)
  }
  if directory == "/" { return "/" + remaining }
  return "${directory}/${remaining}"
}

function parentDirectory(path: string): string {
  let end = path.length - 1
  while end >= 0 && path[end] == '/' { end = end - 1 }
  while end >= 0 && path[end] != '/' { end = end - 1 }
  if end <= 0 { return "/" }
  return path.substring(0, end)
}
