// Makes, signs and archives a macOS application bundle, and signs programs.

import { parseJsonValue } from "std/json"
import { App, Signing } from "../build/manifest"
import { copyFile, deleteFile, executeCaptured, fileExists, makeDirectory, removeTree, writeIfChanged } from "../host/host"
import { Copy, copyResources } from "./resources"

// Info.plist has these for every application, so a manifest cannot set them.
readonly OWN = [
  "CFBundleDevelopmentRegion", "CFBundleDisplayName", "CFBundleExecutable", "CFBundleIconFile", "CFBundleIdentifier",
  "CFBundleInfoDictionaryVersion", "CFBundleName", "CFBundlePackageType", "CFBundleShortVersionString", "CFBundleVersion",
  "LSApplicationCategoryType", "LSMinimumSystemVersion", "NSHighResolutionCapable", "NSPrincipalClass",
]

// Dots separate keys here, unless escaped.
readonly SANDBOX = "com\\.apple\\.security\\.app-sandbox"

// What is wrong with the settings, before anything is built.
export function appProblem(app: App, own: readonly string[] = OWN): string | none {
  if app.executable == "" || app.executable.contains("/") { return "\"executable\" in doof.json must be a file name" }
  if app.icon != "" && !app.icon.toLowerCase().endsWith(".png") { return "The icon \"${app.icon}\" must be a PNG file" }
  if app.embedsLibraries { return "\"embeddedLibraries\" are not supported" }
  for key, _ of app.information { if own.contains(key) { return "\"infoPlist\" in doof.json cannot set ${key}" } }
  return none
}

export function signingProblem(signing: Signing): string | none {
  if !["developer-id", "ad-hoc"].contains(signing.kind) { return "Signing must be \"developer-id\" or \"ad-hoc\", not \"${signing.kind}\"" }
  if signing.kind == "ad-hoc" && signing.notaryProfile != "" { return "An application that is signed ad hoc cannot be notarized" }
  return none
}

// Makes `<directory>/<executable>.app`, and returns its path.
export function assemble(directory: string, program: string, icon: string, app: App, resources: Copy[]): Result<string, string> {
  bundle := "${directory}/${app.executable}.app"
  try removeTree(bundle)
  contents := bundle + "/Contents"
  try copyFile(program, "${contents}/MacOS/${app.executable}")
  makeDirectory(contents + "/Resources")
  _ := writeIfChanged(contents + "/Info.plist", information(app))
  _ := writeIfChanged(contents + "/PkgInfo", "APPL????")
  try copyResources(resources, contents + "/Resources")
  if icon != "" { try makeIcon(icon, "${contents}/Resources/${app.executable}.icns", directory + "/icon.iconset") }
  return Success(bundle)
}

export function makeIcon(icon: string, to: string, work: string): Result<none, string> {
  try removeTree(work)
  makeDirectory(work)
  for size of [16, 32, 128, 256, 512] {
    for scale of [1, 2] {
      pixels := "${size * scale}"
      name := "icon_${size}x${size}${if scale == 2 then "@2x" else ""}.png"
      try run("sips", ["-z", pixels, pixels, icon, "--out", "${work}/${name}"])
    }
  }
  try run("iconutil", ["-c", "icns", work, "-o", to])
  return removeTree(work)
}

readonly NOT_NOTARIZED = "To notarize it, name a profile from \"xcrun notarytool store-credentials\" with --macos-notary-profile, or as \"notaryProfile\" in doof.json."

// Signs the bundle and puts it into an archive. The result says who can open it.
export function release(bundle: string, archive: string, entitlements: string, signing: Signing): Result<string, string> {
  // An archive that is there afterwards is of this bundle.
  deleteFile(archive)
  try sign(bundle, "", entitlements, signing)
  try run("codesign", ["--verify", "--deep", "--strict", bundle])
  try zip(bundle, archive)
  if signing.kind == "ad-hoc" { return Success("It is signed for this Mac only. Others will refuse to open it.") }
  if signing.notaryProfile == "" {
    return Success("It is signed but not notarized, so Macs that download it will refuse to open it. ${NOT_NOTARIZED}")
  }
  notarized := notarize(archive, signing.notaryProfile)
  // Nobody should take one that was refused for the real thing.
  deleteFile(archive)
  try notarized
  // The bundle now carries Apple's approval, so it is archived again.
  try run("xcrun", ["stapler", "staple", bundle])
  try run("xcrun", ["stapler", "validate", bundle])
  try run("spctl", ["--assess", "--type", "execute", "--verbose=2", bundle])
  try zip(bundle, archive)
  return Success("It is notarized. Any Mac will open it.")
}

// Signs a program that is not in a bundle, under an identifier such as
// "dev.doof.tool". The result says who can run it, or is "" if it was only
// signed ad hoc, as every program is.
export function signProgram(program: string, identifier: string, work: string, entitlements: string, signing: Signing): Result<string, string> {
  try sign(program, identifier, entitlements, signing)
  try run("codesign", ["--verify", "--strict", program])
  if signing.kind == "ad-hoc" { return Success("") }
  if signing.notaryProfile == "" {
    return Success("It is signed but not notarized, so Macs refuse it if it was downloaded with a browser. ${NOT_NOTARIZED}")
  }
  // Apple takes programs in an archive. A program outside a bundle cannot carry
  // the approval, so there is nothing to staple.
  archive := work + "/notarize.zip"
  deleteFile(archive)
  try run("ditto", ["-c", "-k", "--keepParent", program, archive])
  notarized := notarize(archive, signing.notaryProfile)
  deleteFile(archive)
  try notarized
  return Success("It is notarized. A Mac checks that with Apple the first time it runs the program.")
}

// A bundle's identifier is in its Info.plist, so it is given as "".
function sign(path: string, identifier: string, entitlements: string, signing: Signing): Result<none, string> {
  let options: string[] = []
  if signing.kind == "ad-hoc" { options = ["--force", "--sign", "-", "--timestamp=none"] }
  else {
    let identity = signing.identity
    if identity == "" { try found := onlyIdentity(); identity = found }
    options = ["--force", "--sign", identity, "--options", "runtime", "--timestamp"]
  }
  if identifier != "" { options.push("--identifier"); options.push(identifier) }
  if entitlements != "" { options.push("--entitlements"); options.push(entitlements) }
  options.push(path)
  return run("codesign", options)
}

function zip(bundle: string, archive: string): Result<none, string> =>
  run("ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", bundle, archive])

// Sends an archive to Apple's notary service, and waits for its answer.
function notarize(archive: string, profile: string): Result<none, string> {
  submitted := executeCaptured("xcrun", ["notarytool", "submit", archive, "--keychain-profile", profile, "--wait", "--output-format", "json"], "/")
  // Progress may come before the answer.
  start := submitted.output.indexOf("{")
  answer := if start < 0 then none else object(submitted.output.substring(start))
  if answer == none { return Failure("Apple's notary service gave no answer:\n${submitted.output.trim()}") }
  status := text(answer!, "status")
  if status != "Accepted" {
    return Failure("Apple's notary service did not accept it: ${status} ${text(answer!, "message")}\nTo see why: xcrun notarytool log ${text(answer!, "id")} --keychain-profile ${profile}")
  }
  return Success()
}

function object(json: string): SerialObject | none {
  value := parseJsonValue(json) else { return none }
  fields := value as SerialObject else { return none }
  return fields
}

function text(fields: SerialObject, key: string): string {
  value := fields.get(key) else { return "" }
  found := value as string else { return "" }
  return found
}

// The entitlements to sign with, or "". Those of a sandboxed application are a
// copy with the sandbox turned on.
export function entitlementsFor(given: string, sandbox: bool, work: string): Result<string, string> {
  if given != "" && !fileExists(given) { return Failure("Cannot find ${given}") }
  if !sandbox { return Success(given) }
  deleteFile(work)
  if given == "" { _ := writeIfChanged(work, plist("\t<key>com.apple.security.app-sandbox</key>\n\t<true/>\n")) }
  else {
    try copyFile(given, work)
    known := executeCaptured("plutil", ["-extract", SANDBOX, "raw", "-o", "-", work], "/")
    if known.exitCode == 0 && known.output.trim() == "false" { return Failure("${given} turns the sandbox off, but the package is to have one") }
    if known.exitCode != 0 { try run("plutil", ["-insert", SANDBOX, "-bool", "YES", work]) }
  }
  return Success(work)
}

// The one identity for distribution on this Mac.
function onlyIdentity(): Result<string, string> {
  listed := executeCaptured("security", ["find-identity", "-v", "-p", "codesigning"], "/")
  found: Set<string> := []
  for line of listed.output.split("\n") {
    start := line.indexOf("\"Developer ID Application:")
    if start >= 0 { found.add(line.substring(start + 1).split("\"")[0]) }
  }
  for identity of found { if found.size == 1 { return Success(identity) } }
  problem := if found.size == 0 then "There is no Developer ID Application identity on this Mac" else "There are several Developer ID Application identities on this Mac"
  return Failure("${problem}. Name one with --macos-sign-identity, or use --macos-signing ad-hoc")
}

export function run(command: string, arguments: string[]): Result<none, string> {
  outcome := executeCaptured(command, arguments, "/")
  return if outcome.exitCode == 0 then Success() else Failure("${command} failed: ${outcome.output.trim()}")
}

// An Info.plist with these values.
export function informationOf(values: Map<string, SerialValue>): string {
  let body = ""
  for key, value of values { body += "\t<key>${escaped(key)}</key>\n" + property(value, "\t") }
  return plist(body)
}

export function information(app: App): string {
  let body = ""
  add := (key: string, value: SerialValue): none => { body += "\t<key>${escaped(key)}</key>\n" + property(value, "\t") }
  add("CFBundleDevelopmentRegion", "en")
  add("CFBundleDisplayName", app.title)
  add("CFBundleExecutable", app.executable)
  if app.icon != "" { add("CFBundleIconFile", app.executable + ".icns") }
  add("CFBundleIdentifier", app.identifier)
  add("CFBundleInfoDictionaryVersion", "6.0")
  add("CFBundleName", app.title)
  add("CFBundlePackageType", "APPL")
  add("CFBundleShortVersionString", app.version)
  add("CFBundleVersion", app.version)
  add("LSApplicationCategoryType", app.category)
  add("LSMinimumSystemVersion", app.system)
  add("NSHighResolutionCapable", true)
  add("NSPrincipalClass", "NSApplication")
  for key, value of app.information { add(key, value) }
  return plist(body)
}

function plist(body: string): string =>
  "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n<dict>\n${body}</dict>\n</plist>\n"

function property(value: SerialValue, indent: string): string {
  if text_ := value as string { return "${indent}<string>${escaped(text_)}</string>\n" }
  if flag := value as bool { return if flag then indent + "<true/>\n" else indent + "<false/>\n" }
  if whole := value as int { return "${indent}<integer>${whole}</integer>\n" }
  if whole := value as long { return "${indent}<integer>${whole}</integer>\n" }
  if real := value as double { return "${indent}<real>${real}</real>\n" }
  if items := value as readonly SerialValue[] {
    let result = indent + "<array>\n"
    for item of items { result += property(item, indent + "\t") }
    return result + indent + "</array>\n"
  }
  if fields := value as SerialObject {
    let result = indent + "<dict>\n"
    for key, item of fields { result += "${indent}\t<key>${escaped(key)}</key>\n" + property(item, indent + "\t") }
    return result + indent + "</dict>\n"
  }
  return indent + "<string></string>\n"
}

function escaped(text: string): string => text.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;")
