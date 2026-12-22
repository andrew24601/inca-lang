// Generates a program shaped like a large game: a few wide state classes and
// enums used everywhere, and many small modules that each touch a little.
//
// The generator knows what each module uses, so it can say exactly which C
// files an edit should recompile.

export class Generated {
  files: Map<string, string> = {}
  // C file names, by what they depend on.
  states: string[] = []
  specialUsers: string[] = []
  cellUsers: string[] = []
  kindReports: string[] = []
  leafCallers: string[] = []
  features: int
}

// The feature whose `leaf` gains a parameter in one edit.
export readonly TARGET = 5
readonly FIELDS = 50
readonly VARIANTS = 60
readonly EFFECTS = 20

export function generate(modules: int): Generated {
  stateCount := if modules \ 50 < 4 then 4 else modules \ 50
  reports := 3
  groupSize := 40
  // Whatever the shared modules leave over becomes features and their groups.
  others := stateCount * (2 + reports) + 3 + EFFECTS + 3 + 2
  features := (modules - others) * groupSize \ (groupSize + 1)
  result := Generated { features }
  files := result.files

  files.set("shared.do", `export struct Cell {
  let x: int = 0
  let y: int = 0
  sum(): int => x + y
}
`)
  for s of 0..<stateCount {
    files.set("kinds/kind${s}.do", kind(s))
    files.set("state/state${s}.do", state(s))
    result.states.push("state_0state${s}")
    for r of 0..<reports {
      files.set("reports/kind${s}_${r}.do", report(s, r))
      if s == 0 { result.kindReports.push("reports_0kind0_2${r}") }
    }
  }
  for i of 0..<features { files.set("features/f${i}.do", feature(i, stateCount, result)) }
  let groups = 0
  while groups * groupSize < features {
    files.set("groups/g${groups}.do", group(groups, groupSize, features, stateCount))
    groups += 1
  }
  effects(files)
  saves(files)
  files.set("world.do", world(stateCount))
  files.set("main.do", main_(groups, stateCount, reports))
  return result
}

function kind(s: int): string {
  let text = "export enum Kind${s} {\n"
  for v of 0..<VARIANTS { text += "  V${v},\n" }
  return text + "}\n"
}

function state(s: int): string {
  let text = "import { Cell } from \"../shared\"\nimport { Kind${s} } from \"../kinds/kind${s}\"\n\nexport class State${s} {\n"
  for f of 0..<FIELDS {
    if f == FIELDS \ 2 { text += "  unused: int = 5\n  let special: int = 3\n  let cell: Cell = Cell { x: ${s} }\n" }
    text += "  let field${f}: int = ${f + s}\n"
  }
  return text + "  let kind: Kind${s} = .V1\n  let label: string = \"state${s}\"\n  let items: int[] = []\n\n  reset(): none { field0 = 0; items.push(field1) }\n}\n"
}

function report(s: int, r: int): string {
  let text = "import { Kind${s} } from \"../kinds/kind${s}\"\n\nexport function report${s}_${r}(kind: Kind${s}): string => case kind {\n"
  for v of 0..<VARIANTS { text += "  .V${v} -> \"${r} ${v}\"\n" }
  return text + "}\n"
}

export function statesOf(i: int, stateCount: int): int[] {
  first := i % stateCount
  second := (i * 7 + 1) % stateCount
  return if first == second then [first, (first + 1) % stateCount] else [first, second]
}

function feature(i: int, stateCount: int, result: Generated): string {
  states := statesOf(i, stateCount)
  a := states[0]
  b := states[1]
  name := "features_0f${i}"
  let text = "import { State${a} } from \"../state/state${a}\"\nimport { State${b} } from \"../state/state${b}\"\nimport { Kind${a} } from \"../kinds/kind${a}\"\n"
  let calls = ""
  let previous = -1
  let extra = ""
  if i % 20 == 5 {
    text += "import { Effect, pick } from \"../effects/effect\"\n"
  }
  for other of [i \ 2, i \ 3] {
    if other == i || other == previous { continue }
    previous = other
    text += "import { leaf${other} } from \"./f${other}\"\n"
    calls += "  total += leaf${other}(limit, total % 7)\n"
    if other == TARGET { result.leafCallers.push(name) }
  }
  if a == 0 && i % (stateCount * 5) == 0 {
    extra += "  total += int(a.special)\n"
    result.specialUsers.push(name)
  }
  if i % 10 == 3 {
    extra += "  cell := a.cell\n  a.cell.x += 1\n  total += cell.x + cell.y\n"
    result.cellUsers.push(name)
  }
  if i % 20 == 5 {
    text += "\nexport function weigh${i}(effect: Effect, limit: int): int {\n  effect.power += 1\n"
    text += "  return pick([1, 2, 3].map(=> it * limit), ${i}) + effect.apply(${i})\n}\n"
  }
  f := (n: int): string => "field${(i * n + n) % FIELDS}"
  return text + `
class Entry${i} {
  name: string
  let score: int = 0
  let next: Entry${i} | none = none
}

export function leaf${i}(limit: int, seed: int): int {
  let value = seed
  for step of 0..<limit {
    if step % 3 == 0 { value += step * ${i % 9 + 1} } else { value -= step }
    if value > 100000 { break }
  }
  return value % 1000
}

function best(entries: Entry${i}[]): Entry${i} | none {
  let found: Entry${i} | none = none
  for entry of entries {
    if current := found {
      if entry.score > current.score { found = entry }
    } else { found = entry }
  }
  return found
}

function parse(text: string): Result<int, string> {
  if text.length > ${i % 5 + 5} { return Failure("too long: \${text}") }
  return Success(text.length)
}

function describe(entry: Entry${i} | none): string {
  value := entry else { return "nobody" }
  return "\${value.name} (\${value.score}) before \${value.next?.name ?? "nothing"}"
}

export function step${i}(a: State${a}, b: State${b}, limit: int): int {
  let total = a.${f(1)} + b.${f(3)}
  a.${f(7)} += b.${f(11)} % 5
` + calls + extra + `  let entries: Entry${i}[] = []
  for n of 0..<4 { entries.push(Entry${i} { name: "e\${n}", score: (total + n * 7) % 13 }) }
  entries[0].next = entries[1]
  if a.kind == .V${i % VARIANTS} { a.kind = .V${(i + 1) % VARIANTS} }
  text := describe(best(entries))
  length := parse(text) else error { return total + error.length }
  if length > limit { b.label = text }
  return total + length
}
`
}

function group(g: int, size: int, features: int, stateCount: int): string {
  let imports = "import { World } from \"../world\"\n"
  let calls = ""
  for i of g * size..<(g + 1) * size {
    if i >= features { break }
    states := statesOf(i, stateCount)
    imports += "import { step${i} } from \"../features/f${i}\"\n"
    calls += "  total += step${i}(world.s${states[0]}, world.s${states[1]}, 9) % 100\n"
  }
  return "${imports}\nexport function group${g}(world: World): int {\n  let total = 0\n${calls}  return total\n}\n"
}

// An interface with many implementors, calls that know only the interface, and
// one `case` that names every implementor.
function effects(files: Map<string, string>): none {
  files.set("effects/effect.do", `export interface Effect {
  name: string
  let power: int
  apply(amount: int): int
}

export function run(effects: Effect[], start: int): int => effects.reduce(start, => it.apply(acc))
export function pick<T>(items: T[], index: int): T => items[index % items.length]
`)
  let imports = "import { Effect } from \"./effect\"\n"
  let list = ""
  let arms = ""
  for e of 0..<EFFECTS {
    files.set("effects/e${e}.do", `import { Effect } from "./effect"

export class Effect${e} implements Effect {
  name: string
  let power: int = ${e}
  let uses: int = 0
  apply(amount: int): int { uses += 1; return (amount * ${e + 2} + power) % 10007 }
}
`)
    imports += "import { Effect${e} } from \"./e${e}\"\n"
    list += "  Effect${e} { name: \"effect${e}\" },\n"
    arms += "  effect: Effect${e} -> \"${e} used \${effect.uses}\"\n"
  }
  files.set("effects/list.do", imports + "\nexport function allEffects(): Effect[] => [\n" + list + "]\n")
  files.set("effects/report.do", imports + "\nexport function reportEffect(effect: Effect): string => case effect {\n" + arms + "}\n")
}

// Classes that are written as JSON and read back.
function saves(files: Map<string, string>): none {
  files.set("saves/save.do", `export interface Card { cost(): int }
export class Potion implements Card { kind: "potion"; price: int = 3; cost(): int => price }
export class Sword implements Card { kind: "sword"; price: int = 9; sharp: bool = true; cost(): int => price * 2 }
export struct Slot { item: int; count: int = 1 }
export class Save { readonly version = 1; name: string; slots: Slot[]; cards: Map<string, Card> = {} }
`)
  files.set("saves/store.do", `import { formatJsonValue, parseJsonValue } from "std/json"
import { Potion, Save, Slot, Sword } from "./save"

export function store(): string {
  save := Save { name: "first", slots: [Slot { item: 4 }], cards: { a: Potion {}, b: Sword { price: 2 } } }
  return formatJsonValue(save.toSerialObject())
}

export function load(text: string): Result<string, string> {
  try json := parseJsonValue(text)
  try save := Save.fromSerialValue(json)
  let total = 0
  for _, card of save.cards { total += card.cost() }
  return Success("\${save.name} \${save.slots.length} \${total}")
}
`)
}

function world(stateCount: int): string {
  let imports = ""
  let fields = ""
  for s of 0..<stateCount {
    imports += "import { State${s} } from \"./state/state${s}\"\n"
    fields += "  s${s}: State${s} = State${s} {}\n"
  }
  return "${imports}\nexport class World {\n${fields}}\n"
}

function main_(groups: int, stateCount: int, reports: int): string {
  let imports = "import { World } from \"./world\"\nimport { run } from \"./effects/effect\"\nimport { allEffects } from \"./effects/list\"\nimport { reportEffect } from \"./effects/report\"\nimport { load, store } from \"./saves/store\"\n"
  let calls = "  effects := allEffects()\n  println(run(effects, 3))\n  println(store())\n  println(load(store())!)\n"
  for i of [5, 25, 45] {
    imports += "import { weigh${i} } from \"./features/f${i}\"\n"
    calls += "  println(effects.reduce(0, => acc + weigh${i}(it, ${i})))\n"
  }
  calls += "  for effect of effects { println(\"\${effect.name} \${effect.power} \${reportEffect(effect)}\") }\n"
  for g of 0..<groups {
    imports += "import { group${g} } from \"./groups/g${g}\"\n"
    calls += "  println(\"group ${g} \${group${g}(world)}\")\n"
  }
  for s of 0..<stateCount {
    for r of 0..<reports {
      imports += "import { report${s}_${r} } from \"./reports/kind${s}_${r}\"\n"
      calls += "  println(report${s}_${r}(world.s${s}.kind))\n"
    }
    calls += "  println(world.s${s}.label + \" \${world.s${s}.cell.sum()}\")\n"
  }
  return "${imports}\nfunction main(): none {\n  world := World {}\n${calls}}\n"
}
