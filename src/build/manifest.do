// What a package's doof.json says: about its C and C++ code, its resources, and
// how it is packaged.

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
  name: string
  version: string
  // "macos-app", or "" for a program without a window.
  target: string
  // Where packages go, relative to the manifest.
  distribution: string
  app: App
  signing: Signing
}

// The application bundle of the target "macos-app".
export class App {
  executable: string
  identifier: string
  title: string
  version: string
  // A PNG file, or "".
  icon: string
  category: string
  // The oldest macOS it runs on.
  system: string
  // More for its Info.plist.
  information: SerialObject
  embedsLibraries: bool
}

// How the bundle is signed. Options of `inca package` change these.
export class Signing {
  let kind: string = "developer-id"
  let identity: string = ""
  let sandbox: bool = false
  // A property list, or "".
  let entitlements: string = ""
  // The name under which notarytool keeps an Apple account, or "" to do without
  // notarization.
  let notaryProfile: string = ""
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
  name := text_(manifest.get("name") ?? none)
  app := child(build.get("macosApp") ?? none)
  // The first of these that is given.
  first := (places: SerialObject[], keys: string[], otherwise: string): string => {
    for index of 0..<places.length {
      given := text_(places[index].get(keys[index]) ?? none)
      if given != "" { return given }
    }
    return otherwise
  }
  executable := first([manifest, build], ["executable", "executable"], name)
  version := first([manifest], ["version"], "1.0")
  packaging := child(build.get("package") ?? none)
  signing := child(packaging.get("macos") ?? none)
  return Success(Manifest {
    name, version, target: first([manifest, build], ["target", "target"], ""), distribution: first([packaging], ["distDir"], "dist"),
    app: App {
      executable, identifier: first([manifest, app, build], ["id", "bundleId", "id"], "dev.doof." + identifierPart(if name == "" then executable else name)),
      title: first([manifest, app, build], ["title", "displayName", "title"], if name == "" then executable else name),
      version: first([app], ["version"], version), icon: first([manifest, app, build], ["icon", "icon", "icon"], ""),
      category: first([app], ["category"], "public.app-category.developer-tools"), system: first([app], ["minimumSystemVersion"], "11.0"),
      information: child(app.get("infoPlist") ?? none), embedsLibraries: children(app.get("embeddedLibraries") ?? none).length > 0,
    },
    signing: Signing {
      kind: first([signing], ["signing"], "developer-id"), identity: first([signing], ["identity"], ""), sandbox: flag(signing.get("sandbox") ?? none),
      entitlements: first([signing], ["entitlements"], ""), notaryProfile: first([signing], ["notaryProfile"], ""),
    },
    entry: text_(build.get("entry") ?? none), sources: both("sourceFiles"), headers: both("extraCopyPaths"),
    frameworks: both("frameworks"), libraries: both("linkLibraries"), resources,
  })
}

// A name as part of a bundle identifier, as doof makes it.
function identifierPart(name: string): string {
  let part = ""
  for index of 0..<name.length {
    character := name.substring(index, index + 1).toLowerCase()
    part += if "abcdefghijklmnopqrstuvwxyz0123456789-".contains(character) then character else "-"
  }
  while part.startsWith("-") { part = part.substring(1) }
  while part.endsWith("-") { part = part.substring(0, part.length - 1) }
  return if part == "" then "app" else part
}

function flag(json: SerialValue): bool {
  value := json as bool else { return false }
  return value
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
