import { Shape, area, describe as say, DEFAULT_NAME } from "./shapes"
import { Kind, counter, next } from "./lib/index"
import { TABLE_SCALE, table } from "./table"

readonly greeting = "from " + "here"
class Origin { x: int = 3; names: string[] = ["a", "b"] }
ORIGIN := Origin { names: ["z"] }
let calls = 0

function track(name: string): string { calls += 1; return name }

function main(arguments: string[]): int {
  square := Shape { width: 4 }
  println(area(square))
  println(say(square))
  println(say(Shape { width: 2, height: 3, kind: Kind.Round }, "custom"))
  println(greeting)
  println(next() + next() * 10)
  println(counter())
  println(track("a") + track("b"))
  println(calls)
  println(table()[1].width * TABLE_SCALE)
  println(ORIGIN.x + ORIGIN.names.length)
  println(arguments.length)
  return if calls == 2 then 0 else 1
}
