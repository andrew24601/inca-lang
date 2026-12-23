// Application bundles for iOS: making them, signing them, putting them into an
// .ipa file, and running them on simulated and real devices.

import { Instant } from "std/time"
import { Device, findDevice, findSimulator } from "../build/ios"
import { App, IosSigning, Manifest } from "../build/manifest"
import { complain, copyFile, deleteFile, environment, execute, executeCaptured, fileExists, fileStamp, fullPath, listFiles, makeDirectory, readFile, removeTree, writeIfChanged } from "../host/host"
import { appProblem, informationOf, run } from "./app"
import { Copy, copyResources, planResources, within } from "./resources"

export class IosBuild {
  // "simulator" or "device".
  destination: string
  // Without a slash at the end.
  project: string
  manifest: Manifest
  // Where the bundle goes.
  directory: string
  // For an .ipa file, and not for trying the program.
  distributed: bool = false
}

// Info.plist has these for every application, so a manifest cannot set them.
readonly OWN = [
  "CFBundleDevelopmentRegion", "CFBundleDisplayName", "CFBundleExecutable", "CFBundleIcons", "CFBundleIcons~ipad", "CFBundleIdentifier",
  "CFBundleInfoDictionaryVersion", "CFBundleName", "CFBundlePackageType", "CFBundleShortVersionString", "CFBundleSupportedPlatforms",
  "CFBundleVersion", "LSRequiresIPhoneOS", "MinimumOSVersion", "UIApplicationSceneManifest",
]

// These have a value that a manifest can replace.
export function iosInformation(app: App, destination: string): string {
  let given: Map<string, SerialValue> = {}
  given.set("CFBundleDevelopmentRegion", "en")
  given.set("CFBundleDisplayName", app.title)
  given.set("CFBundleExecutable", app.executable)
  given.set("CFBundleIdentifier", app.identifier)
  given.set("CFBundleInfoDictionaryVersion", "6.0")
  given.set("CFBundleName", app.title)
  given.set("CFBundlePackageType", "APPL")
  given.set("CFBundleShortVersionString", app.version)
  given.set("CFBundleSupportedPlatforms", [if destination == "device" then "iPhoneOS" else "iPhoneSimulator"])
  given.set("CFBundleVersion", app.version)
  given.set("LSRequiresIPhoneOS", true)
  given.set("MinimumOSVersion", app.system)
  given.set("UIApplicationSceneManifest", { "UIApplicationSupportsMultipleScenes": false })
  given.set("UIDeviceFamily", [1, 2])
  // Without a launch screen, iOS runs it at the size of an old iPhone.
  if !app.information.has("UILaunchStoryboardName") { given.set("UILaunchScreen", {}) }
  if !app.information.has("UISupportedInterfaceOrientations") {
    given.set("UISupportedInterfaceOrientations", ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"])
    given.set("UISupportedInterfaceOrientations~ipad", ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown", "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"])
  }
  for key, value of app.information { given.set(key, value) }
  return informationOf(given)
}

// Makes `<directory>/<executable>.app` from a program, or brings it up to date,
// and signs it for a device. Returns its path.
export function iosApp(given: IosBuild, program: string, signing: IosSigning): Result<string, string> {
  app := given.manifest.iosApp
  directory := given.directory
  try resources := planResources(given.project, given.manifest.resources)
  // iOS keeps the program beside its resources.
  for resource_ of resources {
    if [app.executable, "Info.plist", "PkgInfo", "embedded.mobileprovision", "Assets.car", "_CodeSignature"].contains(resource_.to.split("/")[0]) {
      return Failure("The resource \"${resource_.to}\" would take the place of a part of the application")
    }
  }
  icon := iconOf(given) else problem { return Failure(problem) }
  let signer: Signer | none = none
  if given.destination == "device" {
    try found := findSigner(app.identifier, signing, given)
    signer = found
  }

  bundle := "${directory}/${app.executable}.app"
  information := iosInformation(app, given.destination)
  let made = information
  if icon != "" { made += "${icon} ${fileStamp(icon)}\n" }
  for resource_ of resources { made += "${resource_.to} ${resource_.from} ${fileStamp(resource_.from)}\n" }
  // Each is written once what it speaks of is done, so that a bundle that was
  // not finished is made again.
  record := directory + "/bundle.txt"
  finished := directory + "/bundle-program.txt"
  if readFile(record) != made || !fileExists(bundle) {
    deleteFile(record)
    deleteFile(finished)
    try removeTree(bundle)
    makeDirectory(bundle)
    _ := writeIfChanged(bundle + "/Info.plist", information)
    _ := writeIfChanged(bundle + "/PkgInfo", "APPL????")
    try copyResources(resources, bundle)
    if icon != "" { try makeIosIcon(icon, bundle, app.system, given.destination, directory) }
    _ := writeIfChanged(record, made)
  }
  let state = fileStamp(program)
  if by := signer { state += " ${by.identity} ${by.profile.path} ${fileStamp(by.profile.path)}" }
  if readFile(finished) != state {
    deleteFile(finished)
    try copyFile(program, "${bundle}/${app.executable}")
    if by := signer { try signIos(bundle, app.identifier, by, directory) }
    _ := writeIfChanged(finished, state)
  }
  return Success(bundle)
}

// What is wrong with the settings, before anything is built.
export function iosProblem(given: IosBuild): string | none {
  app := given.manifest.iosApp
  if problem := appProblem(app, OWN) { return problem }
  _ := iconOf(given) else problem { return problem }
  _ := planResources(given.project, given.manifest.resources) else problem { return problem }
  return none
}

// Its path, or "".
function iconOf(given: IosBuild): Result<string, string> {
  icon := given.manifest.iosApp.icon
  if icon == "" { return Success("") }
  try inside := within(icon)
  path := "${given.project}/${inside}"
  return if fileExists(path) then Success(path) else Failure("Cannot find the icon ${path}")
}

function makeIosIcon(icon: string, bundle: string, system: string, destination: string, directory: string): Result<none, string> {
  catalog := directory + "/Icon.xcassets"
  set := catalog + "/AppIcon.appiconset"
  try removeTree(catalog)
  makeDirectory(set)
  _ := writeIfChanged(set + "/Contents.json", "{ \"images\": [{ \"idiom\": \"universal\", \"platform\": \"ios\", \"size\": \"1024x1024\", \"filename\": \"icon.png\" }], \"info\": { \"author\": \"inca\", \"version\": 1 } }\n")
  try run("sips", ["-z", "1024", "1024", icon, "--out", set + "/icon.png"])
  more := directory + "/icon.plist"
  deleteFile(more)
  try run("xcrun", [
    "actool", catalog, "--compile", bundle, "--platform", if destination == "device" then "iphoneos" else "iphonesimulator",
    "--minimum-deployment-target", system, "--app-icon", "AppIcon", "--target-device", "iphone", "--target-device", "ipad",
    "--output-partial-info-plist", more,
  ])
  try run("/usr/libexec/PlistBuddy", ["-c", "Merge ${more}", bundle + "/Info.plist"])
  return removeTree(catalog)
}

// ---- Signing ----------------------------------------------------------------

// A provisioning profile, in which Apple says who may sign what for which
// devices.
export class Profile {
  path: string
  // Such as "ABCDE12345.dev.doof.game", or with "*" at its end.
  application: string
  expires: string
  // Fingerprints of who may sign with it.
  signers: string[]
  // For trying programs, and not for giving them away.
  development: bool = false
  // Those of a company work on any device.
  anyDevice: bool = false
  namesDevices: bool = true
}

class Signer { profile: Profile; identity: string }

function findSigner(identifier: string, signing: IosSigning, given: IosBuild): Result<Signer, string> {
  work := given.directory + "/profile"
  makeDirectory(work)
  listed := executeCaptured("security", ["find-identity", "-v", "-p", "codesigning"], "/").output
  now := Instant.now().toISOString()
  let profiles: Profile[] = []
  if signing.profile != "" {
    if !fileExists(signing.profile) { return Failure("Cannot find the provisioning profile ${signing.profile}") }
    try profile := readProfile(signing.profile, work)
    if problem := profileProblem(profile, identifier, given.distributed, now) { return Failure("The provisioning profile ${profile.path} ${problem}") }
    profiles = [profile]
  } else {
    home := environment("HOME")
    for directory of ["${home}/Library/Developer/Xcode/UserData/Provisioning Profiles", "${home}/Library/MobileDevice/Provisioning Profiles"] {
      if !fileExists(directory) { continue }
      for name of listFiles(directory) {
        if !name.endsWith(".mobileprovision") { continue }
        profile := readProfile("${directory}/${name}", work) else { continue }
        if profileProblem(profile, identifier, given.distributed, now) == none { profiles.push(profile) }
      }
    }
    if profiles.length == 0 {
      kind := if given.distributed then "Ad Hoc provisioning profile" else "provisioning profile"
      return Failure("This Mac has no ${kind} for \"${identifier}\". Get one from developer.apple.com or with Xcode, or name its file with --ios-provisioning-profile, or as \"provisioningProfile\" of \"build.package.ios\" in doof.json")
    }
  }
  let best: Signer | none = none
  for profile of profiles {
    identity := identityFor(profile, listed, signing.identity) else { continue }
    if known := best { if !isBetter(profile, known.profile) { continue } }
    best = Signer { profile, identity }
  }
  if found := best { return Success(found) }
  named := if signing.identity == "" then "No signing identity" else "The signing identity \"${signing.identity}\" is not one"
  return Failure("${named} on this Mac${if signing.identity == "" then " is" else " that is"} part of the provisioning profile ${profiles[0].path}")
}

function readProfile(path: string, work: string): Result<Profile, string> {
  plist := work + "/profile.plist"
  deleteFile(plist)
  try run("security", ["cms", "-D", "-i", path, "-o", plist])
  get := (key: string): string => {
    found := executeCaptured("plutil", ["-extract", key, "raw", "-o", "-", plist], "/")
    return if found.exitCode == 0 then found.output.trim() else ""
  }
  let signers: string[] = []
  while true {
    print := executeCaptured("/bin/sh", ["-c", "plutil -extract \"DeveloperCertificates.$1\" raw -o - \"$2\" >\"$3\" 2>/dev/null && base64 -D <\"$3\" | shasum", "sh", "${signers.length}", plist, work + "/certificate"], "/")
    if print.exitCode != 0 { break }
    signers.push(print.output.split(" ")[0].toUpperCase())
  }
  return Success(Profile {
    path, application: get("Entitlements.application-identifier"), expires: get("ExpirationDate"), signers,
    development: get("Entitlements.get-task-allow") == "true", anyDevice: get("ProvisionsAllDevices") == "true", namesDevices: get("ProvisionedDevices") != "",
  })
}

// Why it is of no use, if so. Times are as in "2027-01-31T12:00:00Z".
export function profileProblem(profile: Profile, identifier: string, distributed: bool, now: string): string | none {
  if applicationFor(profile, identifier) == "" { return "is for \"${profile.application}\", and not for \"${identifier}\"" }
  // The seconds of `now` may have decimals, which makes no difference here.
  if profile.expires != "" && compareDates(profile.expires, now) <= 0 { return "has expired" }
  if !profile.namesDevices && !profile.anyDevice { return "is for the App Store, which needs an application that Xcode has archived" }
  if distributed && profile.development { return "is for development; a package needs one for Ad Hoc distribution" }
  return none
}

function compareDates(a: string, b: string): int {
  for index of 0..<19 {
    if index >= a.length || index >= b.length { return a.length - b.length }
    if a[index] != b[index] { return int(a[index]) - int(b[index]) }
  }
  return 0
}

// The full identifier of an application, or "" if the profile is for others.
export function applicationFor(profile: Profile, identifier: string): string {
  dot := profile.application.indexOf(".")
  if dot < 0 { return "" }
  allowed := profile.application.substring(dot + 1)
  fits := allowed == identifier || allowed.endsWith("*") && identifier.startsWith(allowed.substring(0, allowed.length - 1))
  return if fits then "${profile.application.substring(0, dot)}.${identifier}" else ""
}

// One for just this application comes first, then the one that lasts longest.
function isBetter(one: Profile, other: Profile): bool {
  exact := !one.application.endsWith("*")
  if exact != !other.application.endsWith("*") { return exact }
  return compareDates(one.expires, other.expires) > 0
}

// The fingerprint of an identity that the profile has. `listed` is what
// `security find-identity` says.
export function identityFor(profile: Profile, listed: string, wanted: string): string | none {
  for line of listed.split("\n") {
    parts := line.trim().split(" ")
    if parts.length < 3 || !parts[0].endsWith(")") || !profile.signers.contains(parts[1]) { continue }
    if wanted == "" || wanted.toUpperCase() == parts[1] || line.substring(line.indexOf("\"")).contains(wanted) { return parts[1] }
  }
  return none
}

function signIos(bundle: string, identifier: string, by: Signer, directory: string): Result<none, string> {
  work := directory + "/profile"
  // Others may have been read since this one was chosen.
  _ := readProfile(by.profile.path, work) else problem { return Failure(problem) }
  entitlements := work + "/entitlements.plist"
  application := applicationFor(by.profile, identifier)
  try run("plutil", ["-extract", "Entitlements", "xml1", "-o", entitlements, work + "/profile.plist"])
  try run("plutil", ["-replace", "application-identifier", "-string", application, entitlements])
  // Those that end with "*" say what is allowed, and not what is used. In a
  // list, plutil would add one instead of replacing it.
  let index = 0
  while true {
    key := "keychain-access-groups.${index}"
    group := executeCaptured("plutil", ["-extract", key, "raw", "-o", "-", entitlements], "/")
    if group.exitCode != 0 { break }
    if group.output.trim().endsWith("*") { try run("/usr/libexec/PlistBuddy", ["-c", "Set :keychain-access-groups:${index} ${application}", entitlements]) }
    index += 1
  }
  try copyFile(by.profile.path, bundle + "/embedded.mobileprovision")
  try run("codesign", ["--force", "--sign", by.identity, "--entitlements", entitlements, "--generate-entitlement-der", "--timestamp=none", bundle])
  return run("codesign", ["--verify", "--deep", "--strict", bundle])
}

// Puts a signed bundle into an .ipa file.
export function archiveIos(bundle: string, archive: string, directory: string): Result<none, string> {
  payload := directory + "/Payload"
  try removeTree(payload)
  makeDirectory(payload)
  deleteFile(archive)
  try run("ditto", [bundle, payload + bundle.substring(lastSlash(bundle))])
  try run("ditto", ["-c", "-k", "--norsrc", "--keepParent", payload, archive])
  return removeTree(payload)
}

// ---- Running ----------------------------------------------------------------

// Installs the application and runs it until it ends, with its output here.
// Returns the exit code, which is that of Apple's tool.
export function runIos(given: IosBuild, bundle: string, wanted: string, arguments: string[]): Result<int, string> {
  identifier := given.manifest.iosApp.identifier
  if given.destination == "device" {
    try device := findDevice(wanted, given.directory)
    complain("Installing on ${device.name}")
    try run("xcrun", ["devicectl", "device", "install", "app", "--device", device.identifier, bundle])
    let command = ["devicectl", "device", "process", "launch", "--console", "--terminate-existing", "--device", device.identifier, identifier]
    for argument of arguments { command.push(argument) }
    return Success(execute("xcrun", command, given.project))
  }
  try device := findSimulator(wanted)
  if !device.running {
    complain("Starting the simulator ${device.name}")
    try run("xcrun", ["simctl", "bootstatus", device.identifier, "-b"])
    // A Mac without a screen does without its window.
    _ := executeCaptured("open", ["-a", "Simulator", "--args", "-CurrentDeviceUDID", device.identifier], "/")
  }
  try run("xcrun", ["simctl", "install", device.identifier, bundle])
  let command = ["simctl", "launch", "--console-pty", "--terminate-running-process", device.identifier, identifier]
  for argument of arguments { command.push(argument) }
  return Success(execute("xcrun", command, given.project))
}

function lastSlash(path: string): int {
  let index = path.length - 1
  while index >= 0 && path[index] != '/' { index -= 1 }
  return index
}
