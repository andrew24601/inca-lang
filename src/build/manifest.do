// What a package's doof.json says: about its C code, its resources, and
// how it is packaged.

import { parseJsonValue } from "std/json"

export class Manifest {
  // Of the program it describes, relative to the manifest.
  entry: string
  frameworks: string[]
  libraries: string[]
  // Files and directories a program finds beside itself.
  resources: Resource[]
  name: string
  version: string
  // "macos-app", "ios-app", "wasm", or "" for a program without a window.
  target: string
  // Where packages go, relative to the manifest.
  distribution: string
  app: App
  signing: Signing
  // The same for the target "ios-app".
  iosApp: App
  iosSigning: IosSigning
  // What is probably misspelled, for a person to see.
  notes: string[]
}

// The application bundle of the target "macos-app" or "ios-app".
export class App {
  executable: string
  identifier: string
  title: string
  version: string
  // A PNG file, or "".
  icon: string
  category: string
  // The oldest macOS or iOS it runs on.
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

// How an application for an iPhone or iPad is signed. What is "" is found.
export class IosSigning {
  let identity: string = ""
  // A provisioning profile of Apple's, which names the devices it is for.
  let profile: string = ""
}

// Without `to`, a resource keeps its path. With it, a file goes into that
// directory, and so does what a directory contains.
export class Resource { from: string; to: string | none = none }

export function parseManifest(text: string, platform: string): Result<Manifest, string> {
  try json := parseJsonValue(text)
  manifest := json as SerialObject else { return Failure("It must hold an object, {...}") }
  notes: string[] := []
  try checkManifest(manifest, notes)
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
  iosSigning := child(packaging.get("ios") ?? none)
  appFrom := (part: string, oldest: string, system: string): App => {
    app := child(build.get(part) ?? none)
    return App {
      executable, identifier: first([manifest, app, build], ["id", "bundleId", "id"], "dev.doof." + identifierPart(if name == "" then executable else name)),
      title: first([manifest, app, build], ["title", "displayName", "title"], if name == "" then executable else name),
      version: first([app], ["version"], version), icon: first([manifest, app, build], ["icon", "icon", "icon"], ""),
      category: first([app], ["category"], "public.app-category.developer-tools"), system: first([app], [oldest], system),
      information: child(app.get("infoPlist") ?? none), embedsLibraries: children(app.get("embeddedLibraries") ?? none).length > 0,
    }
  }
  return Success(Manifest {
    name, version, target: first([manifest, build], ["target", "target"], ""), distribution: first([packaging], ["distDir"], "dist"),
    app: appFrom("macosApp", "minimumSystemVersion", "11.0"), iosApp: appFrom("iosApp", "minimumDeploymentTarget", "16.0"),
    iosSigning: IosSigning { identity: first([iosSigning], ["identity"], ""), profile: first([iosSigning], ["provisioningProfile"], "") },
    signing: Signing {
      kind: first([signing], ["signing"], "developer-id"), identity: first([signing], ["identity"], ""), sandbox: flag(signing.get("sandbox") ?? none),
      entitlements: first([signing], ["entitlements"], ""), notaryProfile: first([signing], ["notaryProfile"], ""),
    },
    entry: text_(build.get("entry") ?? none),
    frameworks: both("frameworks"), libraries: both("linkLibraries"), resources, notes,
  })
}

// What a part of the manifest can have. Doof reads more of it than Inca does,
// so `others` are known too.
class Part {
  // With a dot at the end, or "" for the manifest itself.
  place: string
  texts: string[] = []
  // Of strings.
  lists: string[] = []
  objects: string[] = []
  others: string[] = []
}

readonly TARGETS = ["macos-app", "ios-app", "wasm"]
readonly NATIVE_LISTS = [
  "sourceFiles", "extraCopyPaths", "frameworks", "linkLibraries", "includePaths", "libraryPaths", "linkerFlags", "compilerFlags", "defines",
  "pkgConfigPackages", "optionalPkgConfigPackages",
]
readonly PLATFORMS = ["macos", "linux", "windows", "iosSimulator", "iosDevice", "wasm"]

function checkManifest(manifest: SerialObject, notes: string[]): Result<none, string> {
  try checkPart(manifest, Part {
    place: "", texts: ["target", "executable", "id", "title", "icon", "name", "version"], objects: ["build", "dependencies"],
    others: ["resources", "description", "license", "author", "observe", "homepage", "repository", "keywords", "private"],
  }, notes)
  build := child(manifest.get("build") ?? none)
  try checkPart(build, Part {
    place: "build.", texts: ["target", "executable", "id", "title", "icon", "entry", "buildDir"], objects: ["native", "package", "macosApp", "iosApp"], others: ["resources"],
  }, notes)
  native := child(build.get("native") ?? none)
  try checkPart(native, Part { place: "build.native.", lists: NATIVE_LISTS.cloneMutable(), objects: PLATFORMS.cloneMutable() }, notes)
  for platform of PLATFORMS {
    try checkPart(child(native.get(platform) ?? none), Part { place: "build.native.${platform}.", lists: NATIVE_LISTS.cloneMutable() }, notes)
  }
  try checkPart(child(build.get("package") ?? none), Part { place: "build.package.", texts: ["distDir"], objects: ["macos", "ios"] }, notes)
  for part of [manifest, build] {
    if target := part.get("target") {
      name := text_(target)
      if name != "" && !TARGETS.contains(name) { return Failure("There is no target \"${name}\"; it can be \"macos-app\", \"ios-app\" or \"wasm\"") }
    }
    resources := part.get("resources") else { continue }
    items := resources as readonly SerialValue[] else { return Failure("\"resources\" must be a list") }
    for item of items {
      if text_(item) == "" && text_(child(item).get("from") ?? none) == "" { return Failure("Each of \"resources\" must be a path, or an object with \"from\"") }
    }
  }
  return Success()
}

function checkPart(fields: SerialObject, part: Part, notes: string[]): Result<none, string> {
  for key, value of fields {
    named := "\"${part.place}${key}\""
    if part.texts.contains(key) { _ := value as string else { return Failure("${named} must be a string") } }
    else if part.objects.contains(key) { _ := value as SerialObject else { return Failure("${named} must be an object, {...}") } }
    else if part.lists.contains(key) {
      items := value as readonly SerialValue[] else { return Failure("${named} must be a list of strings") }
      if texts(value).length != items.length { return Failure("${named} must be a list of strings") }
    } else if !part.others.contains(key) {
      for names of [part.texts, part.objects, part.lists, part.others] {
        if known := names.find(=> isNear(key, it)) { notes.push("${named} is ignored; did you mean \"${known}\"?"); break }
      }
    }
  }
  return Success()
}

// Whether one word is likely to be a slip of the pen for the other.
function isNear(a: string, b: string): bool {
  if a.length < 4 || b.length < 4 { return false }
  return edits(a.toLowerCase(), b.toLowerCase()) <= (if b.length < 6 then 1 else 2)
}

// How many letters to add, leave out, change or swap with the next one.
function edits(a: string, b: string): int {
  let before: int[] = []
  let last: int[] = []
  for index of 0..b.length { last.push(index) }
  for row of 1..a.length {
    next := [row]
    for index of 1..b.length {
      same := a[row - 1] == b[index - 1]
      let least = last[index - 1] + (if same then 0 else 1)
      if last[index] + 1 < least { least = last[index] + 1 }
      if next[index - 1] + 1 < least { least = next[index - 1] + 1 }
      if row > 1 && index > 1 && a[row - 1] == b[index - 2] && a[row - 2] == b[index - 1] && before[index - 2] + 1 < least { least = before[index - 2] + 1 }
      next.push(least)
    }
    before = last
    last = next
  }
  return last[b.length]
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
