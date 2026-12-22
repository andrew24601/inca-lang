import { Event, Loaded, labelOf, load, parse } from "./parts/events"
import { Node, Listeners } from "./parts/nodes"
import { Quad } from "./parts"
class Log { let last: Event | none = none; let seen: int = 0 }
export function events(): string {
  log := Log {}
  for id of [1, 3] { log.last = load(id); log.seen += 1 }
  let made: Event = { kind: "Missing", reason: "made" }
  println(made.kind)
  made = { kind: "Loaded", value: 3 }
  loaded := made as Loaded else { return "?" }
  size := parse("abc") else error { return error }
  println(labelOf(made) ?? "unlabelled")
  return "${loaded.value} ${log.seen} ${size} ${log.last?.kind ?? "none"}"
}
export function nodes(): int {
  root := Node { name: "root" }
  root.add(Node { name: "leaf" })
  root.shape = Quad { id: 9 }
  listeners := Listeners {}
  listeners.all.push(=> node.depth() * 2)
  listeners.all.push((node) => node.children.length)
  return listeners.tell(root.children[0]) + (root.shape?.area() ?? 0)
}
