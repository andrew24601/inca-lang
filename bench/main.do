// Measures incremental builds, and checks that each edit recompiles exactly
// the C files it should.
//
//   inca run bench/main.do -- <compiler> <work directory> <modules>

import { makeDirectory, writeIfChanged } from "../src/host/host"
import { fileName } from "../src/emit/module"
import { compareText } from "../src/layout/layout-file"
import { parseInt } from "std/parse"
import { decodeUtf8 } from "std/blob"
import { ExecOptions, run } from "std/os"
import { MonotonicInstant } from "std/time"
import { Generated, TARGET, generate } from "./generate"

class Edit {
  name: string
  // File to replacement text; built from the file's current contents.
  apply: (bench: Bench): none
  // C files that should be compiled.
  expected: string[]
  // Modules and instances that should be checked, if not the ones compiled.
  // Named by their C files.
  checked: string[] | none = none
}

class Outcome { status: int; text: string; millis: long }

class Bench {
  compiler: string
  directory: string
  generated: Generated
  let failures: int = 0

  source(): string => directory + "/source"

  replace(file: string, from: string, to: string): none {
    text := generated.files.get(file)!
    if !text.contains(from) { panic("${file} has no \"${from}\"") }
    write(file, text.replace(from, to))
  }

  write(file: string, text: string): none {
    generated.files.set(file, text)
    path := "${source()}/${file}"
    let slash = path.length - 1
    while path[slash] != '/' { slash -= 1 }
    makeDirectory(path.substring(0, slash))
    _ := writeIfChanged(path, text)
  }

  build(output: string): Outcome => execute(compiler, ["build", source() + "/main.do", "-o", "${directory}/${output}", "--verbose", "--timings"])
  program(output: string): Outcome => execute("${directory}/${output}/dev/program", [], true)

  fail(message: string): none { failures += 1; println("  FAILED: ${message}") }
}

// Only the generated programs are checked for leaks. The compiler never frees
// its declarations, which refer to each other.
function execute(command: string, args: string[], leaks: bool = false): Outcome {
  env: readonly Map<string, string> := { "INCA_CHECK_LEAKS": if leaks then "1" else "" }
  start := MonotonicInstant.now()
  result := run(command, args, ExecOptions { mergeStderrIntoStdout: true, env }) else error { panic("Cannot run ${command}: ${error}") }
  millis := MonotonicInstant.now().durationSince(start).toNanos() \ 1000000L
  return Outcome { status: result.exitCode, text: decodeUtf8(result.stdout)!, millis }
}

function listed(text: string, prefix: string): string[] {
  let names: string[] = []
  for line of text.split("\n") { if line.startsWith(prefix) { names.push(line.substring(prefix.length)) } }
  return names
}

function timingsIn(text: string): string {
  for line of text.split("\n") { if line.startsWith("timings ") { return line.substring(8) } }
  return ""
}

function sortedText(names: string[]): string {
  copy := names.cloneMutable()
  copy.sort((a, b) => compareText(a, b))
  let text = ""
  let last = ""
  for name of copy { if name != last { text += name + " " }; last = name }
  return text
}

function join(parts: string[][]): string[] {
  let all: string[] = []
  for part of parts { for item of part { all.push(item) } }
  return all
}

// The C file of the function that writes or reads one of the saved classes.
function json(what: string, class_: string): string => "_x64_std_0prelude_1${what}_x60_saves_0save_1${class_}_x62_"

function edits(g: Generated): Edit[] {
  return [
    Edit { name: "no change", apply: (b) => { }, expected: [] },
    Edit { name: "add a comment", apply: (b) => { b.write("state/state0.do", b.generated.files.get("state/state0.do")! + "// note\n") }, expected: [], checked: ["state_0state0"] },
    Edit { name: "change a function body", apply: (b) => { b.replace("features/f7.do", "value % 1000", "value % 1001") }, expected: ["features_0f7"] },
    Edit { name: "change a default value", apply: (b) => { b.replace("state/state0.do", "field9: int = 9", "field9: int = 10") }, expected: ["state_0state0"] },
    Edit { name: "add a field to a shared class", apply: (b) => { b.replace("state/state0.do", "  let field2:", "  let added: long = 1L\n  let field2:") }, expected: ["state_0state0"] },
    Edit { name: "remove an unused field", apply: (b) => { b.replace("state/state0.do", "  unused: int = 5\n", "") }, expected: ["state_0state0"] },
    Edit { name: "add an enum variant", apply: (b) => {
      b.replace("kinds/kind0.do", "  V3,\n", "  V3,\n  Extra,\n")
      for r of 0..<3 { b.replace("reports/kind0_${r}.do", "  .V3 ->", "  .Extra -> \"extra\"\n  .V3 ->") }
    }, expected: join([["kinds_0kind0"], g.kindReports]) },
    Edit { name: "change a field's type", apply: (b) => { b.replace("state/state0.do", "special: int = 3", "special: long = 3L") }, expected: join([["state_0state0"], g.specialUsers]) },
    Edit { name: "add a parameter with a default", apply: (b) => { b.replace("features/f${TARGET}.do", "seed: int)", "seed: int, extra: int = 2)") }, expected: join([["features_0f${TARGET}"], g.leafCallers]) },
    Edit { name: "grow a struct within its spare room", apply: (b) => { b.replace("shared.do", "  let y: int = 0\n", "  let y: int = 0\n  let z: int = 0\n") }, expected: ["shared"] },
    Edit { name: "grow a struct beyond it", apply: (b) => { b.replace("shared.do", "  let y: int = 0\n", "  let y: int = 0\n  let a: long = 0L\n  let b: long = 0L\n  let c: long = 0L\n") }, expected: join([["shared", "main"], g.states, g.cellUsers]) },
    Edit { name: "add a class that implements an interface", apply: (b) => {
      b.write("effects/extra.do", "import { Effect } from \"./effect\"\nexport class Extra implements Effect { name: string; let power: int = 9; apply(amount: int): int => amount + power }\n")
      for file of ["effects/list.do", "effects/report.do"] { b.replace(file, "import { Effect0 }", "import { Extra } from \"./extra\"\nimport { Effect0 }") }
      b.replace("effects/list.do", "  Effect0 {", "  Extra { name: \"extra\" },\n  Effect0 {")
      b.replace("effects/report.do", "  effect: Effect0 ->", "  _: Extra -> \"extra\"\n  effect: Effect0 ->")
    }, expected: ["effects_0extra", "effects_0list", "effects_0report", "effects_0effect_1Effect", "program_"], checked: ["effects_0extra", "effects_0list", "effects_0report"] },
    Edit { name: "use a generic with a new type", apply: (b) => { b.replace("features/f5.do", "+ effect.apply(5)", "+ effect.apply(5) + pick([\"a\", \"bc\"], 1).length") }, expected: ["features_0f5", "effects_0effect_1pick_x60_String_x62_"] },
    Edit { name: "change a generic function's body", apply: (b) => { b.replace("effects/effect.do", "items[index % items.length]", "items[(index + 1) % items.length]") }, expected: ["effects_0effect_1pick_x60_Int_x62_", "effects_0effect_1pick_x60_String_x62_"], checked: ["effects_0effect", "effects_0effect_1pick_x60_Int_x62_", "effects_0effect_1pick_x60_String_x62_"] },
    Edit { name: "add a method to an interface's class", apply: (b) => { b.replace("effects/e3.do", "  apply(", "  extra(): int => 1\n  apply(") }, expected: ["effects_0e3"] },
    Edit { name: "add a field to a class kept as JSON", apply: (b) => { b.replace("saves/save.do", "name: string;", "name: string; level: int = 1;") }, expected: ["saves_0save", json("encodeObject", "Save"), json("decodeObject", "Save")] },
    Edit { name: "change a default of one", apply: (b) => { b.replace("saves/save.do", "level: int = 1", "level: int = 2") }, expected: ["saves_0save"] },
    Edit { name: "add a class to its interface", apply: (b) => {
      b.replace("saves/save.do", "export struct Slot", "export class Shield implements Card { kind: \"shield\"; cost(): int => 4 }\nexport struct Slot")
    }, expected: ["saves_0save", "saves_0save_1Card", json("encodeObject", "Card"), json("decodeVariant", "Card"), json("encodeObject", "Shield"), json("decodeObject", "Shield")], checked: ["saves_0save", json("encodeObject", "Card"), json("decodeVariant", "Card"), json("encodeObject", "Shield"), json("decodeObject", "Shield")] },
    Edit { name: "add a module and a call to it", apply: (b) => {
      b.write("features/extra.do", "export function extra(n: int): int => n * 2\n")
      b.write("features/f9.do", "import { extra } from \"./extra\"\n" + b.generated.files.get("features/f9.do")!)
      b.replace("features/f9.do", "return total + length", "return total + extra(length)")
    }, expected: ["features_0extra", "features_0f9", "program_"], checked: ["features_0extra", "features_0f9"] },
  ]
}

function pad(text: string, width: int): string => text.padEnd(width)

function main(arguments: string[]): int {
  if arguments.length != 3 { println("usage: bench <compiler> <work directory> <modules>"); return 2 }
  modules := parseInt(arguments[2])!
  generated := generate(modules)
  bench := Bench { compiler: arguments[0], directory: arguments[1], generated }
  for file, text of generated.files { bench.write(file, text) }

  let lines = 0
  for _, text of generated.files { lines += text.split("\n").length }
  println("${generated.files.size} modules, ${lines} lines")
  first := bench.build("incremental")
  if first.status != 0 { println(first.text); return 1 }
  println("${pad("clean build", 38)} ${first.millis} ms   ${timingsIn(first.text)}")

  for edit of edits(generated) {
    edit.apply(bench)
    outcome := bench.build("incremental")
    compiled := listed(outcome.text, "compiled ")
    checked := listed(outcome.text, "checked ").map((name): string => fileName(name))
    println("${pad(edit.name, 38)} ${outcome.millis} ms   ${checked.length} checked ${compiled.length} compiled   ${timingsIn(outcome.text)}")
    if outcome.status != 0 { bench.fail(outcome.text); return 1 }
    actual := sortedText(compiled)
    expected := sortedText(edit.expected)
    if actual != expected { bench.fail("expected ${expected}\n          got      ${actual}") }
    wanted := edit.checked ?? edit.expected
    if sortedText(checked) != sortedText(wanted) { bench.fail("should check ${sortedText(wanted)}\n          checked      ${sortedText(checked)}") }
  }

  // The edited program must behave like one built from nothing.
  clean := bench.build("clean")
  if clean.status != 0 { bench.fail(clean.text) }
  a := bench.program("incremental")
  b := bench.program("clean")
  if a.status != 0 { bench.fail("the program exits with ${a.status}: ${a.text}") }
  if a.text != b.text || a.status != b.status { bench.fail("incremental and clean builds behave differently") }
  else { println("incremental and clean builds print the same ${a.text.length} bytes") }
  return if bench.failures == 0 then 0 else 1
}
