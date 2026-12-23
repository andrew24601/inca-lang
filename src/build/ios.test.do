import { Assert } from "std/assert"
import { chooseDevice, chooseSimulator, triple } from "./ios"

readonly SIMULATORS = `Some tool says this first
{ "devices": {
  "com.apple.CoreSimulator.SimRuntime.iOS-26-0": [{ "udid": "A", "name": "iPhone Old", "state": "Shutdown" }],
  "com.apple.CoreSimulator.SimRuntime.tvOS-27-0": [{ "udid": "T", "name": "Apple TV", "state": "Booted" }],
  "com.apple.CoreSimulator.SimRuntime.iOS-27-0": [{ "udid": "B", "name": "iPad", "state": "Shutdown" }, { "udid": "C", "name": "iPhone New", "state": "Shutdown" }]
} }`

export function testChoosesASimulator(): none {
  Assert.equal(chooseSimulator(SIMULATORS, "")!.identifier, "C")
  Assert.equal(chooseSimulator(SIMULATORS, "iPad")!.identifier, "B")
  Assert.equal(chooseSimulator(SIMULATORS, "A")!.name, "iPhone Old")
  Assert.isTrue(chooseSimulator(SIMULATORS, "Apple TV").isFailure())
  running := chooseSimulator(SIMULATORS.replace("\"iPhone Old\", \"state\": \"Shutdown\"", "\"iPhone Old\", \"state\": \"Booted\""), "")!
  Assert.equal(running.identifier, "A")
  Assert.isTrue(running.running)
}

function phone(name: string, state: string): string =>
  "{ \"identifier\": \"${name}-id\", \"deviceProperties\": { \"name\": \"${name}\" }, \"hardwareProperties\": { \"platform\": \"iOS\", \"reality\": \"physical\", \"udid\": \"${name}-udid\" }, \"connectionProperties\": { \"tunnelState\": \"${state}\", \"pairingState\": \"paired\" } }"

export function testChoosesADevice(): none {
  one := "{ \"result\": { \"devices\": [${phone("a", "disconnected")}, ${phone("b", "unavailable")}] } }"
  Assert.equal(chooseDevice(one, "")!.identifier, "a-id")
  Assert.equal(chooseDevice(one, "b-udid")!.name, "b")
  Assert.isTrue(chooseDevice(one, "c").isFailure())
  Assert.isTrue(chooseDevice("{ \"result\": { \"devices\": [${phone("a", "connected")}, ${phone("b", "connected")}] } }", "").isFailure())
  Assert.isTrue(chooseDevice("{}", "").isFailure())
}

export function testNamesTheTarget(): none {
  Assert.equal(triple("device", "16.0", "x64"), "arm64-apple-ios16.0")
  Assert.equal(triple("simulator", "17.2", "arm64"), "arm64-apple-ios17.2-simulator")
  Assert.equal(triple("simulator", "16.0", "x64"), "x86_64-apple-ios16.0-simulator")
}
