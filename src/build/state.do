// What a build remembers so that the next one can leave most work out.
//
// `units.txt` lists the sources, the questions that units asked with
// fingerprints of the answers, and the units with what their functions reach.
// `sources.txt` holds the
// sources without their function bodies. The first is deleted before any
// generated file changes and written last, so if it exists, it describes the
// C files that are there.

import { parseInt, parseLong } from "std/parse"
import { FunctionInfo, Program, SEPARATOR } from "../check/program"
import { Unit } from "../check/units"
import { answer } from "../check/answers"
import { Type, TypeReader } from "../check/types"
import { ClassInfo, InterfaceInfo } from "../check/program"
import { Facts } from "../facts/facts"
import { compilerStamp, deleteFile, fingerprint, readFile, writeIfChanged } from "../host/host"

readonly HEADER = "inca-units 2 "

export class SavedSource {
  file: string
  stamp: string
  // Without function bodies.
  text: string
}

export class SavedUnit {
  key: string
  // Indexes into the saved questions.
  questions: int[]
  needs: readonly string[]
  // What its functions reach; see `effects.do`.
  effects: readonly string[]
}

export class SavedState {
  sources: Map<string, SavedSource> = {}
  questions: string[] = []
  // Fingerprints of the answers.
  answers: long[] = []
  units: Map<string, SavedUnit> = {}
}

// `none` if there is no usable record.
export function readState(directory: string): SavedState | none {
  text := readFile(directory + "/units.txt") else { return none }
  sources := readFile(directory + "/sources.txt") else { return none }
  lines := text.split("\n")
  if lines[0] != HEADER + compilerStamp() || lines[lines.length - 2] != "end" { return none }
  state := SavedState {}
  counts := lines[1].split(" ")
  sourceCount := parseInt(counts[0])!
  questionCount := parseInt(counts[1])!
  let at = 2
  let start = 0
  for _ of 0..<sourceCount {
    words := lines[at].split(SEPARATOR)
    end := start + parseInt(words[2])!
    state.sources.set(words[0], SavedSource { file: words[0], stamp: words[1], text: sources.substring(start, end) })
    start = end
    at += 1
  }
  if start != sources.length { return none }
  for _ of 0..<questionCount {
    // The answer has no separator in it, and the question may.
    line := lines[at]
    cut := line.indexOf(SEPARATOR)
    state.answers.push(parseLong(line.substring(0, cut))!)
    state.questions.push(line.substring(cut + 1))
    at += 1
  }
  while lines[at] != "end" {
    words := lines[at].split(SEPARATOR)
    needCount := parseInt(words[1])!
    let questions: int[] = []
    if words[2] != "" { for word of words[2].split(" ") { questions.push(parseInt(word)!) } }
    effectCount := parseInt(words[3])!
    middle := at + 1 + needCount
    state.units.set(words[0], SavedUnit {
      key: words[0], questions, needs: lines.slice(at + 1, middle), effects: lines.slice(middle, middle + effectCount),
    })
    at = middle + effectCount
  }
  return state
}

export function forgetState(directory: string): none { deleteFile(directory + "/units.txt") }

export class FinishedUnit {
  key: string
  questions: string[]
  needs: string[]
  effects: readonly string[]
}

export function writeState(directory: string, sources: SavedSource[], units: FinishedUnit[], answers: Map<string, long>): none {
  // The two files must never be from different builds.
  forgetState(directory)
  // A name with a separator in it could not be read back.
  for source of sources { if source.file.contains(SEPARATOR) || source.file.contains("\n") || source.file.contains(" ") { return } }
  let list: string[] = []
  let texts: string[] = []
  for source of sources {
    list.push("${source.file}${SEPARATOR}${source.stamp}${SEPARATOR}${source.text.length}\n")
    texts.push(source.text)
  }
  ids: Map<string, int> := {}
  let questions: string[] = []
  let unitLines: string[] = []
  for unit of units {
    let line = "${unit.key}${SEPARATOR}${unit.needs.length}${SEPARATOR}"
    let first = true
    for question of unit.questions {
      let id = ids.get(question) ?? -1
      if id < 0 {
        id = ids.size
        ids.set(question, id)
        questions.push("${answers.get(question)!}${SEPARATOR}${question}\n")
      }
      line += if first then "${id}" else " ${id}"
      first = false
    }
    unitLines.push("${line}${SEPARATOR}${unit.effects.length}\n")
    for need of unit.needs { unitLines.push(need + "\n") }
    for effect of unit.effects { unitLines.push(effect + "\n") }
  }
  let text = HEADER + compilerStamp() + "\n${sources.length} ${questions.length}\n"
  for part of [list, questions, unitLines] { for line of part { text += line } }
  let all = ""
  for item of texts { all += item }
  _ := writeIfChanged(directory + "/sources.txt", all)
  _ := writeIfChanged(directory + "/units.txt", text + "end\n")
}

export readonly FACT = "fact\t"

// Decides which units of an earlier build still hold.
export class Reuse {
  program: Program
  saved: SavedState
  // Generated files that exist.
  files: Set<string>
  fileName: (key: string): string
  // Fingerprints of the answers in this build.
  answers: Map<string, long>
  current: SavedUnit[] = []
  // Set when something turned out differently after it was relied on. The
  // caller must start again without the saved state.
  let abandoned: bool = false
  private verdicts: Map<int, bool> = {}

  isCurrent(unit: Unit): bool {
    if abandoned { return false }
    known := saved.units.get(unit.key) else { return false }
    name := fileName(unit.key)
    if !files.has(name + ".c") || !files.has(name + ".h") { return false }
    if unit.file != "" && !program.byFile.get(unit.file)!.stub { return false }
    let postponed: int[] = []
    for id of known.questions {
      if isLate(saved.questions[id]) { continue }
      if answered(id) { if !verdicts.get(id)! { return false } }
      else { postponed.push(id) }
    }
    for need of known.needs { if !create(need) { abandoned = true; return false } }
    // These were about instances that the unit itself brings about.
    for id of postponed { if !answered(id) || !verdicts.get(id)! { abandoned = true; return false } }
    current.push(known)
    return true
  }

  // Units whose layouts or closed sets changed, once those are known.
  outdated(facts: Facts): string[] {
    let keys: string[] = []
    for unit of current {
      if unit.questions.some((id): bool => isLate(saved.questions[id]) && !sameFact(id, facts)) { keys.push(unit.key) }
    }
    return keys
  }

  private isLate(question: string): bool => question.startsWith(FACT) || question.startsWith("implementors")

  private sameFact(id: int, facts: Facts): bool {
    if known := verdicts.get(id) { return known }
    question := saved.questions[id]
    given := if question.startsWith(FACT) then facts.ask(question.substring(FACT.length)) else facts.ask("implementors " + question.substring(question.indexOf(SEPARATOR) + 1))
    return decide(id, given)
  }

  // Answers a question if that is possible yet.
  private answered(id: int): bool {
    if verdicts.has(id) { return true }
    text := answer(program, saved.questions[id]) else { return false }
    _ := decide(id, text)
    return true
  }

  private decide(id: int, text: string): bool {
    value := fingerprint(text)
    answers.set(saved.questions[id], value)
    same := value == saved.answers[id]
    verdicts.set(id, same)
    return same
  }

  // Makes an instance that a reused unit needs.
  private create(need: string): bool {
    words := need.split(SEPARATOR)
    isTuple := words[0] == "tuple"
    reader := TypeReader { words, at: if isTuple then 1 else 4 }
    let args: Type[] = []
    while reader.at < words.length { args.push(reader.type_()) }
    if !args.every(=> exists(it)) { return false }
    if isTuple { _ := program.tupleOf(args, program.entry!); return true }
    module := program.byFile.get(words[1]) else { return false }
    span := module.syntax.span
    if words[2] != "" {
      owner := program.classes.get(words[2]) else { return false }
      method := owner.methods.find(=> it.name == words[3]) else { return false }
      if !method.generic { return false }
      _ := program.instantiateFunction(method, args, span, module)
      return true
    }
    entity := module.own.get(words[3]) else { return false }
    case entity {
      class_: ClassInfo -> { if class_.generic { _ := program.instantiateClass(class_, args, span, module); return true } }
      interface_: InterfaceInfo -> { if interface_.generic { _ := program.instantiateInterface(interface_, args); return true } }
      function_: FunctionInfo -> { if function_.generic { _ := program.instantiateFunction(function_, args, span, module); return true } }
      _ -> { }
    }
    return false
  }

  private exists(type_: Type): bool {
    case type_.kind {
      .Class | .Struct -> { if !program.classes.has(type_.key) { return false } }
      .Interface -> { if !program.interfaces.has(type_.key) { return false } }
      .Enum -> { if !program.enums.has(type_.key) { return false } }
      _ -> { }
    }
    return type_.args.every(=> exists(it))
  }
}
