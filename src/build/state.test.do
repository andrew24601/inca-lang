import { Assert } from "std/assert"
import { environment, makeDirectory, readFile, writeIfChanged } from "../host/host"
import { FinishedUnit, SavedSource, forgetState, readState, writeState } from "./state"

function directory(name: string): string {
  // Linux seldom sets it.
  temporary := environment("TMPDIR")
  path := "${if temporary == "" then "/tmp" else temporary}/inca-state-test-${name}"
  makeDirectory(path)
  return path
}

function save(path: string): none {
  sources := [SavedSource { file: "/a.do", stamp: "1.2", text: "let a = 1\n" }, SavedSource { file: "/b.do", stamp: "3.4", text: "" }]
  units := [
    FinishedUnit { key: "a", questions: ["member\tb.C\tx", "shape\tb.C\t"], needs: ["tuple\tint\tstring"], effects: ["a:f\tc3 b:g", "!4:2\tc4 b:g"] },
    FinishedUnit { key: "b", questions: [], needs: [], effects: [] },
    FinishedUnit { key: "c", questions: ["shape\tb.C\t"], needs: [], effects: [] },
  ]
  writeState(path, sources, units, { "member\tb.C\tx": 5L, "shape\tb.C\t": -6L })
}

export function testReadsWhatItWrote(): none {
  path := directory("round")
  save(path)
  state := readState(path)!
  Assert.equal(state.sources.size, 2)
  Assert.equal(state.sources.get("/a.do")!.text, "let a = 1\n")
  Assert.equal(state.sources.get("/b.do")!.stamp, "3.4")
  a := state.units.get("a")!
  Assert.equal(state.questions[a.questions[0]], "member\tb.C\tx")
  Assert.equal(state.answers[a.questions[1]], -6L)
  Assert.equal(a.needs[0], "tuple\tint\tstring")
  Assert.equal(a.effects.length, 2)
  Assert.equal(a.effects[1], "!4:2\tc4 b:g")
  Assert.equal(state.units.get("b")!.questions.length, 0)
  Assert.equal(state.units.get("b")!.effects.length, 0)
  // Questions are stored once.
  Assert.equal(state.questions.length, 2)
  Assert.equal(state.units.get("c")!.questions[0], a.questions[1])
}

export function testIgnoresIncompleteRecords(): none {
  path := directory("damaged")
  save(path)
  whole := readFile(path + "/units.txt")!
  _ := writeIfChanged(path + "/units.txt", whole.substring(0, whole.length - 5))
  Assert.equal(readState(path) == none, true)
  _ := writeIfChanged(path + "/units.txt", whole.replace("inca-units 2", "inca-units 0"))
  Assert.equal(readState(path) == none, true)
  _ := writeIfChanged(path + "/units.txt", whole)
  _ := writeIfChanged(path + "/sources.txt", "short")
  Assert.equal(readState(path) == none, true)
  save(path)
  Assert.equal(readState(path) != none, true)
  forgetState(path)
  Assert.equal(readState(path) == none, true)
}
