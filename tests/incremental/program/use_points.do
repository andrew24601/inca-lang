import { Key, Point, Span, Weight, middle, origin } from "./parts/points"
import { Pairing } from "./parts/kinds"
struct Holder { key: Key; let count: int = 0 }
export function points(): string {
  let span = Span { from: origin(), to: origin(4) }
  span.label = "s"
  let center = middle(span)
  center.tag = 5
  { x, y as other } := center
  (first, second) := center
  let text = "${x} ${other} ${first + second} ${center.sum()} ${span.label}"
  for a, b of [Point(1, 2), Point(3, 4)] { text += " ${a * b}" }
  return text
}
export function keyed(): int {
  let byKey: Map<Key, string> = {}
  heavy := Key { id: 1, weight: Weight { grams: 2 } }
  light := Key { id: 1, weight: Weight {} }
  byKey[heavy] = "a"
  byKey[light] = "b"
  holder := Holder { key: light }
  held: Map<Holder, int> := { (holder): 1 }
  groups: Pairing<string, int> := { "a": [1, 2] }
  return byKey.size + held.size + groups["a"].length + (if origin(1) == origin(1) then 1 else 0)
}
