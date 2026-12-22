import { Box, largest, wrap } from "./parts"
import { Constant, Reader, Stack, twice } from "./parts/boxes"
import { Circle } from "./parts/shapes"
import { Point } from "./parts/points"
export function boxes(): string {
  box := wrap(4)
  text := box.map((value) => "n${value}")
  stack := Stack<string> {}.push("a").push(text.get())
  counts := stack.boxed()
  counts.value += 1
  reader: Reader<int> := Constant { value: 7 }
  other: Reader<int> := box
  points := wrap(Point { x: 1, y: 2 })
  pair := (box.value, text.label)
  return "${stack.top() ?? "none"} ${counts.get()} ${reader.get() + other.get()} ${points.get().sum()} ${pair._2} ${box.describe()}"
}
export function biggest(): int => largest([Circle { id: 1, name: "x" }, Circle { id: 2, name: "y", radius: 9 }])
export function talk(): string {
  let heard = ""
  twice(=> { heard += msg + "${level}" })
  return heard
}
