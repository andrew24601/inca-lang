// What a package's doof.json says about its C++ code and its resources.

import { parseJsonValue } from "std/json"

export class Manifest {
  // Of the program it describes, relative to the manifest.
  entry: string
  sources: string[]
  // Files that the sources include, which have to be watched.
  headers: string[]
  frameworks: string[]
  libraries: string[]
  // Files and directories a program finds beside itself.
  resources: Resource[]
}

// Without `to`, a resource keeps its path. With it, a file goes into that
// directory, and so does what a directory contains.
export class Resource { from: string; to: string | none = none }

export function parseManifest(text: string, platform: string): Result<Manifest, string> {
  try json := parseJsonValue(text)
  manifest := child(json)
  build := child(manifest.get("build") ?? none)
  native := child(build.get("native") ?? none)
  own := child(native.get(platform) ?? none)
  both := (name: string): string[] => {
    let names: string[] = []
    for part of [native, own] { for name_ of texts(part.get(name) ?? none) { names.push(name_) } }
    return names
  }
  let resources: Resource[] = []
  // Doof reads resources from either place.
  for part of [manifest, build] {
    for item of children(part.get("resources") ?? none) {
      if path := item as string { resources.push(Resource { from: path }) }
      else {
        fields := child(item)
        from := text_(fields.get("from") ?? none)
        if from != "" { resources.push(Resource { from, to: text_(fields.get("to") ?? none) }) }
      }
    }
  }
  return Success(Manifest {
    entry: text_(build.get("entry") ?? none), sources: both("sourceFiles"), headers: both("extraCopyPaths"),
    frameworks: both("frameworks"), libraries: both("linkLibraries"), resources,
  })
}

function child(json: SerialValue): SerialObject {
  fields := json as SerialObject else { return {} }
  return fields
}

function children(json: SerialValue): readonly SerialValue[] {
  items := json as readonly SerialValue[] else { return [] }
  return items
}

function texts(json: SerialValue): string[] {
  let result: string[] = []
  for item of children(json) { if text := item as string { result.push(text) } }
  return result
}

function text_(json: SerialValue): string {
  text := json as string else { return "" }
  return text
}
