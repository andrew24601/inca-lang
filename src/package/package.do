// `inca package`: an optimized program with its resources, ready to give away.

import { platform } from "std/os"
import { BuildOptions, build } from "../build/build"
import { Manifest, Signing } from "../build/manifest"
import { findProject } from "../build/project"
import { copyFile, deleteFile, executeCaptured, fileExists, fullPath, isDirectory, makeDirectory, readFile, writeIfChanged } from "../host/host"
import { IosBuild, archiveIos, iosApp, iosProblem } from "./ios"
import { appProblem, assemble, entitlementsFor, release, signProgram, signingProblem } from "./app"
import { Copy, copyResources, planResources, within } from "./resources"

export class PackageOptions {
  // A directory in a project, or the file to build in place of the manifest's.
  path: string = ""
  // Where packages go, or "" for where the manifest says.
  distribution: string = ""
  // Where the program is built, or "" for a directory in the project's own.
  directory: string = ""
  full: bool = false
  timings: bool = false
  // These take the place of what the manifest says, unless they are "".
  signing: string = ""
  identity: string = ""
  sandbox: bool = false
  entitlements: string = ""
  notaryProfile: string = ""
  // Sign a program that is not an application with a Developer ID, and
  // notarize it if there is a profile. Otherwise it is signed ad hoc.
  sign: bool = false
  iosIdentity: string = ""
  iosProfile: string = ""
  // "wasm", "ios-app", "native", or "" for what the manifest says.
  target: string = ""
}

// Returns the exit code.
export function makePackage(options: PackageOptions): int {
  _ := packageProject(options) else problem {
    if problem != "" { println("error: ${problem}") }
    return 1
  }
  return 0
}

// A failure is "" if it was already reported.
function packageProject(options: PackageOptions): Result<none, string> {
  try found := findProject(options.path)
  project := found.directory
  manifest := found.manifest
  entry := found.entry
  try resources := planResources(project, manifest.resources)
  wasm := found.isWasm(options.target)
  ios := found.isIos(options.target)
  isApp := manifest.target == "macos-app" && !wasm && !ios
  signing := signingFor(manifest, options)
  // An option is worth a complaint even where it makes no difference.
  if options.signing != "" { if problem := signingProblem(Signing { kind: options.signing }) { return Failure(problem) } }
  let name = manifest.name.replaceAll("/", "-")
  if name == "" { name = project.substring(lastSlash(project) + 1) }
  if name == "." || name == ".." { return Failure("\"${name}\" in doof.json cannot name a program") }
  // Several programs of a project must not take each other's place.
  if !isApp && options.path != "" && !isDirectory(options.path) && entry != project + "/" + manifest.entry { name = withoutExtension(entry.substring(lastSlash(entry) + 1)) }
  if wasm {
    if options.sign { return Failure("WebAssembly cannot be signed") }
    return packageWasm(options, project, entry, name, manifest, resources)
  }
  if ios { return packageIos(options, project, entry, manifest) }
  let icon = ""
  let entitlements = ""
  output := if options.directory == "" then project + "/build/inca-package" else fullPath(options.directory)
  onMac := platform() == "darwin"
  if isApp || options.sign {
    if problem := signingProblem(signing) { return Failure(problem) }
    if options.entitlements != "" { entitlements = fullPath(options.entitlements) }
    else if signing.entitlements != "" { try inside := within(signing.entitlements); entitlements = "${project}/${inside}" }
  }
  if isApp {
    if problem := appProblem(manifest.app) { return Failure(problem) }
    if manifest.app.icon != "" {
      try inside := within(manifest.app.icon)
      icon = "${project}/${inside}"
      if !fileExists(icon) { return Failure("Cannot find the icon ${icon}") }
    }
  } else {
    if options.sign && !onMac { return Failure("Only programs for macOS can be signed") }
    if options.sign && signing.sandbox { return Failure("Only an application can have the App Sandbox") }
    for resource_ of resources { if resource_.to == name { return Failure("The resource \"${name}\" would take the place of the program") } }
  }
  try distribution := distributionFor(options, project, manifest)

  buildOptions := BuildOptions {
    directory: output + "/release", release: true, full: options.full,
    // Without this it may run on no older system than this one.
    flags: if isApp then "-mmacosx-version-min=${manifest.app.system}" else if onMac then "" else "-ffunction-sections -fdata-sections",
    // Leaves out what nothing uses.
    linkFlags: if onMac then "-Wl,-dead_strip" else "-Wl,--gc-sections",
  }
  report := build(entry, buildOptions)
  if options.timings { println("timings ${buildOptions.timings.text}") }
  if !report.ok { return Failure("") }
  // The names of local functions are only of use for reading crash reports. The
  // program that still has them stays where it was built.
  program := output + "/stripped"
  stripped := executeCaptured("strip", ["-x", report.executable, "-o", program], "/")
  if stripped.exitCode != 0 { return Failure("strip failed: ${stripped.output.trim()}") }

  makeDirectory(distribution)
  if !isApp {
    // Stripping spoils the signature that the linker gave it.
    let outcome = ""
    if onMac {
      if !options.sign { signing.kind = "ad-hoc"; signing.notaryProfile = "" }
      if entitlements != "" && !fileExists(entitlements) { return Failure("Cannot find ${entitlements}") }
      try said := signProgram(program, manifest.app.identifier, output, entitlements, signing)
      outcome = said
    }
    try copyFile(program, "${distribution}/${name}")
    try placeCopies("${output}/${name}.txt", distribution, resources)
    println("Package: ${distribution}/${name}")
    if outcome != "" { println(outcome) }
    return Success()
  }
  try signWith := entitlementsFor(entitlements, signing.sandbox, output + "/entitlements.plist")
  try bundle := assemble(output, program, icon, manifest.app, resources)
  archive := "${distribution}/${manifest.app.executable}-${fileVersion(manifest.app.version)}-macos.zip"
  try outcome := release(bundle, archive, signWith, signing)
  println("Application: ${bundle}")
  println("Package: ${archive}")
  println(outcome)
  return Success()
}

function distributionFor(options: PackageOptions, project: string, manifest: Manifest): Result<string, string> {
  if options.distribution != "" { return Success(fullPath(options.distribution)) }
  try inside := within(manifest.distribution)
  return Success(if inside == "" then project else "${project}/${inside}")
}

// Copies resources beside a program, and deletes those that an earlier package
// had and this one has not, going by the record of that one.
function placeCopies(record: string, distribution: string, resources: Copy[]): Result<none, string> {
  let now = distribution + "\n"
  kept: Set<string> := []
  for resource_ of resources { now += resource_.to + "\n"; kept.add(resource_.to) }
  before := (readFile(record) ?? "").split("\n")
  if before[0] == distribution {
    for index of 1..<before.length { if before[index] != "" && !kept.has(before[index]) { deleteFile("${distribution}/${before[index]}") } }
  }
  try copyResources(resources, distribution)
  _ := writeIfChanged(record, now)
  return Success()
}

// A .wasm file, and the .js file that loads it.
function packageWasm(options: PackageOptions, project: string, entry: string, name: string, manifest: Manifest, resources: Copy[]): Result<none, string> {
  for index of 0..<name.length {
    if !"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-".contains(name.substring(index, index + 1)) { return Failure("The name \"${name}\" of a WebAssembly package may only have letters, digits, \".\", \"_\" and \"-\"") }
  }
  output := if options.directory == "" then project + "/build/inca-package" else fullPath(options.directory)
  try distribution := distributionFor(options, project, manifest)
  files := [name + ".js", name + ".wasm"]
  for resource_ of resources { if files.contains(resource_.to) { return Failure("The resource \"${resource_.to}\" would take the place of the program") } }
  buildOptions := BuildOptions { directory: output + "/wasm/release", release: true, wasm: true, full: options.full, name }
  report := build(entry, buildOptions)
  if options.timings { println("timings ${buildOptions.timings.text}") }
  if !report.ok { return Failure("") }
  makeDirectory(distribution)
  for file of files { try copyFile("${buildOptions.directory}/${file}", "${distribution}/${file}") }
  try placeCopies("${output}/${name}.wasm.txt", distribution, resources)
  println("Package: ${distribution}/${name}.js and ${name}.wasm")
  return Success()
}

// An .ipa file for the devices that an Ad Hoc provisioning profile names.
function packageIos(options: PackageOptions, project: string, entry: string, manifest: Manifest): Result<none, string> {
  app := manifest.iosApp
  output := (if options.directory == "" then project + "/build/inca-package" else fullPath(options.directory)) + "/ios"
  try distribution := distributionFor(options, project, manifest)
  given := IosBuild { destination: "device", project, manifest, directory: output, distributed: true }
  if problem := iosProblem(given) { return Failure(problem) }
  signing := manifest.iosSigning
  if options.iosIdentity != "" { signing.identity = options.iosIdentity }
  if options.iosProfile != "" { signing.profile = fullPath(options.iosProfile) }
  else if signing.profile != "" { try inside := within(signing.profile); signing.profile = "${project}/${inside}" }

  buildOptions := BuildOptions { directory: output + "/release", release: true, full: options.full, ios: "device", iosSystem: app.system, linkFlags: "-Wl,-dead_strip" }
  report := build(entry, buildOptions)
  if options.timings { println("timings ${buildOptions.timings.text}") }
  if !report.ok { return Failure("") }
  program := output + "/stripped"
  stripped := executeCaptured("strip", ["-x", report.executable, "-o", program], "/")
  if stripped.exitCode != 0 { return Failure("strip failed: ${stripped.output.trim()}") }
  try bundle := iosApp(given, program, signing)
  makeDirectory(distribution)
  archive := "${distribution}/${app.executable}-${fileVersion(app.version)}-ios.ipa"
  try archiveIos(bundle, archive, output)
  println("Package: ${archive}")
  println("It runs on the devices that its provisioning profile names.")
  return Success()
}

function signingFor(manifest: Manifest, options: PackageOptions): Signing {
  signing := manifest.signing
  if options.signing != "" {
    signing.kind = options.signing
    // The manifest's profile is for its releases.
    if options.signing == "ad-hoc" { signing.notaryProfile = "" }
  }
  if options.identity != "" { signing.identity = options.identity }
  if options.sandbox { signing.sandbox = true }
  if options.notaryProfile != "" { signing.notaryProfile = options.notaryProfile }
  return signing
}

function fileVersion(version: string): string {
  let result = ""
  for index of 0..<version.length {
    character := version.substring(index, index + 1)
    result += if "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-".contains(character) then character else "-"
  }
  return result
}

function withoutExtension(name: string): string =>
  if name.endsWith(".do") then name.substring(0, name.length - 3) else if name.endsWith(".inca") then name.substring(0, name.length - 5) else name

function lastSlash(path: string): int {
  let index = path.length - 1
  while index >= 0 && path[index] != '/' { index -= 1 }
  return index
}
