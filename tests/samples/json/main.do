import { formatJsonValue, parseJsonValue } from "std/json"
import { Shape, Circle, Square, Path } from "./shapes"

enum Color { Red, Green = 5, Blue }
enum Mode { Fast = "fast", Slow = "slow" }

struct Point { x: int; y: double = 1.5 }

class Everything {
  readonly version = "1.0"
  kind: "all"
  flag: bool
  small: byte
  count: int
  big: long
  ratio: float
  precise: double
  letter: char
  name: string
  color: Color
  mode: Mode = Mode.Slow
  where: Point
  maybe: int | none
  absent: Point | none = none
  names: string[]
  grid: int[][] = [[1], []]
  points: Map<string, Point>
  pair: Tuple<int, string>
  choice: string | int | none
  raw: SerialValue
  extra: SerialObject = {}
  readonly fixed: readonly string[] = ["a"]
  private hidden: int = 7
}

class Node { let value: int = 0; let next: Node | none = none; children: Node[] = [] }
class Strict { readonly level = 3; size: 4; on: true; tone: Mode.Fast; rate: 1.5 }
class Holder { shape: Shape; shapes: Map<string, Shape> = {}; either: Circle | string | int[] = "none" }
type Figure = Circle | Square

function failure(text: string, decode: (json: SerialValue): string): none {
  json := parseJsonValue(text) else error { println("bad text ${error}"); return }
  println(decode(json))
}

function everything(json: SerialValue): string {
  value := Everything.fromSerialValue(json)
  return case value { s: Success -> formatJsonValue(s.value.toSerialObject()), f: Failure -> f.error }
}

function lenient(json: SerialValue): string {
  value := Everything.fromSerialValue(json, true)
  return case value { s: Success -> formatJsonValue(s.value.toSerialObject()), f: Failure -> f.error }
}

function node(json: SerialValue): string {
  value := Node.fromSerialValue(json)
  return case value { s: Success -> formatJsonValue(s.value.toSerialObject()), f: Failure -> f.error }
}

function strict(json: SerialValue): string {
  value := Strict.fromSerialValue(json)
  return case value { s: Success -> formatJsonValue(s.value.toSerialObject()), f: Failure -> f.error }
}

function holder(json: SerialValue): string {
  value := Holder.fromSerialValue(json)
  return case value { s: Success -> formatJsonValue(s.value.toSerialObject()) + " ${s.value.shape.area()}", f: Failure -> f.error }
}

function figure(json: SerialValue): string {
  value := Figure.fromSerialValue(json)
  return case value { s: Success -> s.value.kind, f: Failure -> f.error }
}

function shape(json: SerialValue): string {
  value := Shape.fromSerialValue(json)
  return case value { s: Success -> "${s.value.area()}", f: Failure -> f.error }
}

function save<T: Serializable>(value: T): string => formatJsonValue(value.toSerialObject())
function load<T: Serializable>(text: string): Result<T, string> {
  try json := parseJsonValue(text)
  return T.fromSerialValue(json)
}

function describe(value: SerialValue): string => case value {
  none -> "null"
  flag: bool -> "bool ${flag}"
  whole: int -> "int ${whole}"
  large: long -> "long ${large}"
  number: double -> "double ${number}"
  text: string -> "text ${text}"
  items: readonly SerialValue[] -> "array ${items.length}"
  bytes: readonly byte[] -> "bytes ${bytes.length}"
  fields: SerialObject -> "object ${fields.size}"
  _ -> "other"
}

readonly WHOLE = "\"flag\":true,\"small\":200,\"count\":3.0,\"big\":5000000000,\"ratio\":0.5,\"precise\":1e3,\"letter\":\"é\",\"name\":\"a\\\"b\\n\",\"color\":5,\"where\":{\"x\":1},\"maybe\":null,\"names\":[\"p\",\"q\"],\"points\":{\"one\":{\"x\":4,\"y\":2}},\"pair\":[1,\"z\"],\"choice\":9,\"raw\":[1,{\"k\":null}]"

function replaced(from: string, to: string): string => "{" + WHOLE.replace(from, to) + "}"

function main(): none {
  failure("{${WHOLE}}", everything)
  failure("{${WHOLE},\"version\":\"1.0\",\"unknown\":[],\"extra\":{\"k\":1.25},\"hidden\":8,\"absent\":{\"x\":2,\"y\":3},\"grid\":[[],[2,3]]}", everything)
  failure("{${WHOLE},\"version\":\"2.0\"}", everything)
  failure("{${WHOLE},\"kind\":1}", everything)
  failure("{${WHOLE},\"grid\":[[1],[2,\"x\"]]}", everything)
  failure("{${WHOLE},\"grid\":[[1],2]}", everything)
  failure("{${WHOLE},\"mode\":\"medium\"}", everything)
  failure("{${WHOLE},\"mode\":4}", everything)
  failure("[1]", everything)
  failure(replaced("\"flag\":true,", ""), everything)
  failure(replaced("200", "256"), everything)
  failure(replaced("3.0", "3.5"), everything)
  failure(replaced("3.0", "\"3\""), everything)
  failure(replaced("\"é\"", "\"ab\""), everything)
  failure(replaced("\"color\":5", "\"color\":3"), everything)
  failure(replaced("\"color\":5", "\"color\":\"Red\""), everything)
  failure(replaced("{\"x\":1}", "{\"x\":\"1\"}"), everything)
  failure(replaced("{\"x\":1}", "4"), everything)
  failure(replaced("\"maybe\":null", "\"maybe\":\"x\""), everything)
  failure(replaced("[\"p\",\"q\"]", "[\"p\",4]"), everything)
  failure(replaced("{\"x\":4,\"y\":2}", "{\"y\":2}"), everything)
  failure(replaced("{\"x\":4,\"y\":2}", "[]"), everything)
  failure(replaced("[1,\"z\"]", "[1,2]"), everything)
  failure(replaced("\"choice\":9", "\"choice\":true"), everything)
  failure(replaced("\"choice\":9", "\"choice\":null"), everything)
  failure("{\"flag\":\"TRUE\",\"small\":true,\"count\":7,\"big\":false,\"ratio\":true,\"precise\":3,\"letter\":5,\"name\":null,\"color\":0,\"where\":{\"x\":true,\"y\":1},\"maybe\":true,\"names\":[1,null,true,2.5],\"points\":{},\"pair\":[true,2],\"choice\":\"s\",\"raw\":null}", lenient)
  failure(replaced("true", "\"maybe\""), lenient)

  failure("{\"value\":1,\"next\":{\"value\":2},\"children\":[{},{\"value\":3,\"children\":[{\"value\":4}]}]}", node)
  failure("{\"next\":{\"children\":[{},{\"value\":true}]}}", node)
  failure("{}", strict)
  failure("{\"level\":3,\"size\":4,\"on\":true,\"tone\":\"fast\",\"rate\":1.5}", strict)
  failure("{\"level\":2}", strict)
  failure("{\"size\":\"4\"}", strict)
  failure("{\"on\":false}", strict)
  failure("{\"tone\":\"slow\"}", strict)
  failure("{\"rate\":2}", strict)

  failure("{\"shape\":{\"kind\":\"circle\",\"radius\":2}}", holder)
  failure("{\"shape\":{\"kind\":\"square\",\"side\":3},\"shapes\":{\"a\":{\"kind\":\"circle\",\"radius\":1},\"b\":{\"kind\":\"path\",\"parts\":[{\"kind\":\"square\",\"side\":1}]}},\"either\":{\"radius\":5}}", holder)
  failure("{\"shape\":{\"kind\":\"path\",\"parts\":[{\"kind\":\"circle\",\"radius\":2},{\"kind\":\"twig\"}]}}", holder)
  failure("{\"shape\":{\"side\":2}}", holder)
  failure("{\"shape\":{\"kind\":\"square\",\"side\":2},\"either\":[1,2]}", holder)
  failure("{\"shape\":{\"kind\":\"square\",\"side\":2},\"either\":[1,\"2\"]}", holder)
  failure("{\"shape\":{\"kind\":\"square\",\"side\":2},\"either\":4}", holder)
  failure("{\"shape\":3}", holder)
  failure("{\"kind\":\"square\",\"side\":2}", figure)
  failure("{\"kind\":\"path\",\"side\":2}", figure)
  failure("4", figure)
  failure("{\"kind\":\"circle\",\"radius\":2}", shape)
  failure("null", shape)

  println(save(Circle { radius: 3 }))
  println(save(Point { x: 1 }))
  println("${(load<Circle>("{\"radius\":4}")!).radius}")
  case load<Circle>("{\"radius\":") { s: Success -> { println("read") }, f: Failure -> { println(f.error) } }
  case load<Circle>("{\"radius\":[]}") { s: Success -> { println("read") }, f: Failure -> { println(f.error) } }

  println(formatJsonValue(Color.Green.toSerialValue()) + formatJsonValue(Mode.Fast.toSerialValue()))
  println("${(Color.fromSerialValue(5)!).name} ${(Mode.fromSerialValue("slow")!).name}")
  case Color.fromSerialValue("Red") { s: Success -> { println("read") }, f: Failure -> { println(f.error) } }

  bytes: readonly byte[] := [1, 2, 3]
  values: SerialValue[] := [none, true, 3, 5000000000L, 2.5, 4.0, "hi", [1, "x", [none]], bytes, { a: 1, b: { c: [] } }]
  for value of values { println(describe(value) + " " + formatJsonValue(value)) }
  first := values[2]
  println("${(first as int)!} ${(first as long)!} ${(first as byte)!} ${(first as double)!}")
  println("${(values[5] as int) ?? -1} ${(values[4] as int) ?? -1} ${(values[3] as int) ?? -1} ${(values[6] as int) ?? -1}")
  println(if values[0] == none then "nothing" else "something")
  println(if values[1] != none then "something" else "nothing")
}
