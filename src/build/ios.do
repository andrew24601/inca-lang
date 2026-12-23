// Apple's tools for iOS: what the C compiler needs to know, and the simulated
// and real devices to run programs on.

import { parseJsonValue } from "std/json"
import { architecture, platform } from "std/os"
import { deleteFile, executeCaptured, makeDirectory, readFile } from "../host/host"
import { compareText } from "../layout/layout-file"

export class IosTools {
  // For compiling and for linking.
  flags: string
}

// For "simulator" or "device", and the oldest iOS that is to run the program.
export function findIosTools(destination: string, system: string): Result<IosTools, string> {
  if platform() != "darwin" { return Failure("Only a Mac can build for iOS") }
  if !isVersion(system) { return Failure("\"minimumDeploymentTarget\" in doof.json must be a version such as \"16.0\", not \"${system}\"") }
  name := if destination == "device" then "iphoneos" else "iphonesimulator"
  found := executeCaptured("xcrun", ["--sdk", name, "--show-sdk-path"], "/")
  // Other tools may add lines of their own.
  for line of found.output.split("\n") {
    if found.exitCode == 0 && line.startsWith("/") && line.trim().endsWith(".sdk") {
      return Success(IosTools { flags: "-target ${triple(destination, system, architecture())} -isysroot '${line.trim()}'" })
    }
  }
  return Failure("There is no iOS SDK on this Mac. Install Xcode, and choose it with \"sudo xcode-select -s /Applications/Xcode.app\"")
}

export function triple(destination: string, system: string, processor: string): string =>
  if destination == "device" then "arm64-apple-ios${system}" else "${if processor == "x64" then "x86_64" else "arm64"}-apple-ios${system}-simulator"

function isVersion(text: string): bool {
  for index of 0..<text.length { if !"0123456789.".contains(text.substring(index, index + 1)) { return false } }
  return text != "" && !text.startsWith(".") && !text.endsWith(".")
}

export class Device { identifier: string; name: string; running: bool = false }

// The simulator to use: the one that is asked for by name or identifier, or
// else one that runs, or else an iPhone with the newest iOS.
export function findSimulator(wanted: string): Result<Device, string> {
  listed := executeCaptured("xcrun", ["simctl", "list", "devices", "available", "--json"], "/")
  if listed.exitCode != 0 { return Failure("Cannot list the simulators: ${listed.output.trim()}") }
  return chooseSimulator(listed.output, wanted)
}

export function chooseSimulator(listed: string, wanted: string): Result<Device, string> {
  try root := object(listed)
  systems := child(root, "devices")
  let names: string[] = []
  for name, _ of systems { if name.contains(".iOS-") { names.push(name) } }
  names.sort((a, b) => compareText(b, a))
  let first: Device | none = none
  let phone: Device | none = none
  let on: Device | none = none
  for name of names {
    for item of list(systems, name) {
      device := Device { identifier: text(item, "udid"), name: text(item, "name"), running: text(item, "state") == "Booted" }
      if wanted != "" && wanted != device.identifier && wanted != device.name { continue }
      if first == none { first = device }
      if phone == none && device.name.startsWith("iPhone") { phone = device }
      if on == none && device.running { on = device }
    }
  }
  if found := on { return Success(found) }
  if found := phone { return Success(found) }
  if found := first { return Success(found) }
  return Failure(if wanted == "" then "There is no iOS simulator on this Mac. Get one with \"xcodebuild -downloadPlatform iOS\"" else "There is no iOS simulator \"${wanted}\"")
}

// The iPhone or iPad that is asked for, or else the only one that is there.
export function findDevice(wanted: string, work: string): Result<Device, string> {
  file := work + "/devices.json"
  makeDirectory(work)
  deleteFile(file)
  outcome := executeCaptured("xcrun", ["devicectl", "list", "devices", "--json-output", file], "/")
  listed := readFile(file) else { return Failure("Cannot list the devices: ${outcome.output.trim()}") }
  deleteFile(file)
  return chooseDevice(listed, wanted)
}

export function chooseDevice(listed: string, wanted: string): Result<Device, string> {
  try root := object(listed)
  let found: Device[] = []
  for item of list(child(root, "result"), "devices") {
    hardware := child(item, "hardwareProperties")
    connection := child(item, "connectionProperties")
    if text(hardware, "platform") != "iOS" || text(hardware, "reality") == "simulated" { continue }
    device := Device { identifier: text(item, "identifier"), name: text(child(item, "deviceProperties"), "name") }
    if wanted != "" {
      if [device.identifier, device.name, text(hardware, "udid")].contains(wanted) { return Success(device) }
      continue
    }
    // One that is "disconnected" connects when it is needed.
    if text(connection, "tunnelState") != "unavailable" && text(connection, "pairingState") == "paired" { found.push(device) }
  }
  if wanted != "" { return Failure("There is no iPhone or iPad \"${wanted}\"") }
  if found.length == 1 { return Success(found[0]) }
  if found.length == 0 { return Failure("No iPhone or iPad is connected. Connect one, unlock it, and turn on its Developer Mode") }
  let names = ""
  for device of found { names += "${if names == "" then "" else ", "}\"${device.name}\"" }
  return Failure("Several devices are connected: ${names}. Name one with --ios-device")
}

// Other tools may write lines of their own before the answer.
function object(json: string): Result<SerialObject, string> {
  start := json.indexOf("{")
  value := parseJsonValue(if start < 0 then json else json.substring(start)) else { return Failure("Xcode's list of devices makes no sense") }
  fields := value as SerialObject else { return Failure("Xcode's list of devices makes no sense") }
  return Success(fields)
}

function child(fields: SerialObject, key: string): SerialObject {
  value := fields.get(key) else { return {} }
  found := value as SerialObject else { return {} }
  return found
}

function list(fields: SerialObject, key: string): SerialObject[] {
  let found: SerialObject[] = []
  value := fields.get(key) else { return found }
  items := value as readonly SerialValue[] else { return found }
  for item of items { if one := item as SerialObject { found.push(one) } }
  return found
}

function text(fields: SerialObject, key: string): string {
  value := fields.get(key) else { return "" }
  found := value as string else { return "" }
  return found
}
