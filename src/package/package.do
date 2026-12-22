// `inca package`: an optimized program with its resources, ready to give away.

import { BuildOptions, build } from "../build/build"
import { Manifest, Signing, parseManifest } from "../build/manifest"
import { copyFile, deleteFile, fileExists, fullPath, isDirectory, makeDirectory, readFile, workingDirectory, writeIfChanged } from "../host/host"
import { appProblem, assemble, entitlementsFor, release } from "./app"
import { copyResources, planResources, within } from "./resources"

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
  let given = fullPath(if options.path == "" then workingDirectory() else options.path)
  if given.length > 1 && given.endsWith("/") { given = given.substring(0, given.length - 1) }
  if !fileExists(given) { return Failure("Cannot find ${options.path}") }
  let start = if isDirectory(given) then given else parent(given)
  let project = start
  while project != "" && !fileExists(project + "/doof.json") { project = parent(project) }
  if project == "" {
    if isDirectory(given) { return Failure("There is no doof.json in or around ${given}") }
    project = start
  }
  try manifest := manifestOf(project)
  try entry := entryOf(project, manifest, given)
  try resources := planResources(project, manifest.resources)
  isApp := manifest.target == "macos-app"
  if manifest.target != "" && !isApp { return Failure("Packages for the target \"${manifest.target}\" are not supported") }
  signing := signingFor(manifest, options)
  let name = manifest.name.replaceAll("/", "-")
  if name == "" { name = project.substring(lastSlash(project) + 1) }
  // Several programs of a project must not take each other's place.
  if !isApp && !isDirectory(given) && entry != project + "/" + manifest.entry { name = withoutExtension(entry.substring(lastSlash(entry) + 1)) }
  let icon = ""
  let entitlements = ""
  output := if options.directory == "" then project + "/build/inca-package" else fullPath(options.directory)
  if isApp {
    if problem := appProblem(manifest.app, signing) { return Failure(problem) }
    if manifest.app.icon != "" {
      try inside := within(manifest.app.icon)
      icon = "${project}/${inside}"
      if !fileExists(icon) { return Failure("Cannot find the icon ${icon}") }
    }
    if options.entitlements != "" { entitlements = fullPath(options.entitlements) }
    else if signing.entitlements != "" { try inside := within(signing.entitlements); entitlements = "${project}/${inside}" }
  } else {
    for resource_ of resources { if resource_.to == name { return Failure("The resource \"${name}\" would take the place of the program") } }
  }
  let distribution = if options.distribution == "" then "" else fullPath(options.distribution)
  if distribution == "" { try inside := within(manifest.distribution); distribution = if inside == "" then project else "${project}/${inside}" }

  buildOptions := BuildOptions {
    directory: output + "/release", release: true, full: options.full,
    // Without this it may run on no older system than this one.
    flags: if isApp then "-mmacosx-version-min=${manifest.app.system}" else "",
  }
  report := build(entry, buildOptions)
  if options.timings { println("timings ${buildOptions.timings.text}") }
  if !report.ok { return Failure("") }

  makeDirectory(distribution)
  if !isApp {
    try copyFile(report.executable, "${distribution}/${name}")
    // What an earlier package had and this one has not.
    record := "${output}/${name}.txt"
    let now = distribution + "\n"
    kept: Set<string> := []
    for resource_ of resources { now += resource_.to + "\n"; kept.add(resource_.to) }
    before := (readFile(record) ?? "").split("\n")
    if before[0] == distribution {
      for index of 1..<before.length { if before[index] != "" && !kept.has(before[index]) { deleteFile("${distribution}/${before[index]}") } }
    }
    try copyResources(resources, distribution)
    _ := writeIfChanged(record, now)
    println("Package: ${distribution}/${name}")
    return Success()
  }
  try signWith := entitlementsFor(entitlements, signing.sandbox, output + "/entitlements.plist")
  try bundle := assemble(output, report.executable, icon, manifest.app, resources)
  archive := "${distribution}/${manifest.app.executable}-${fileVersion(manifest.app.version)}-macos.zip"
  try outcome := release(bundle, archive, signWith, signing)
  println("Application: ${bundle}")
  println("Package: ${archive}")
  println(outcome)
  return Success()
}

function manifestOf(project: string): Result<Manifest, string> {
  path := project + "/doof.json"
  manifest := parseManifest(readFile(path) ?? "{}", "macos") else error { return Failure("${path}: ${error}") }
  return Success(manifest)
}

// The file to build.
function entryOf(project: string, manifest: Manifest, given: string): Result<string, string> {
  if !isDirectory(given) { return Success(given) }
  if manifest.entry != "" {
    entry := fullPath("${project}/${manifest.entry}")
    return if fileExists(entry) then Success(entry) else Failure("Cannot find ${entry}, the entry in doof.json")
  }
  for name of ["main.do", "main.inca"] { if fileExists("${project}/${name}") { return Success("${project}/${name}") } }
  return Failure("${project}/doof.json names no entry, and there is no main.do")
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

function parent(path: string): string {
  slash := lastSlash(path)
  return path.substring(0, if slash < 0 then 0 else slash)
}

function lastSlash(path: string): int {
  let index = path.length - 1
  while index >= 0 && path[index] != '/' { index -= 1 }
  return index
}
