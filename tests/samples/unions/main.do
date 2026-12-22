struct Point { x: int; y: int; label: string }
class Request { method: string; path: string; size(): int => path.length }
class Upload { method: string; path: string; bytes: int; size(): int => bytes }
class Loaded { kind: "Loaded"; value: int }
class Missing { kind: "Missing"; error: string }
enum Color { Red, Green }

type Lookup = Loaded | Missing
type Http = Request | Upload
type Value = int | string | bool
type Any = int | long | double | string | Point | int[] | string[] | Color | Request

function route(request: Http): string => request.method + " " + request.path + " ${request.size()}"

function find(id: int): Lookup {
  if id > 10 { return Missing { error: "no ${id}" } }
  return Loaded { value: id * 2 }
}

function show(value: Value): string => case value {
  n: int -> "int ${n + 1}"
  s: string -> "string " + s
  b: bool -> if b then "yes" else "no"
}

function describe(value: Any): string => case value {
  n: int -> "int ${n}"
  n: long -> "long ${n}"
  d: double -> "double ${d}"
  s: string -> "string ${s}"
  p: Point -> "point ${p.label} ${p.x + p.y}"
  ns: int[] -> "ints ${ns.length}"
  ss: string[] -> "strings ${ss[0]}"
  c: Color -> "color ${c.name}"
  r: Request -> "request ${r.path}"
}

function pick(n: int): int | string | none {
  if n == 0 { return none }
  if n == 1 { return "one" }
  return n
}

class Holder { let value: Value = 0; let maybe: string | int | none = none }

function main(): none {
  println(route(Request { method: "GET", path: "/a" }))
  println(route(Upload { method: "PUT", path: "/b", bytes: 7 }))
  for id of [3, 12] {
    case find(id) {
      found: Loaded -> println("${found.kind} ${found.value}")
      gone: Missing -> println("${gone.kind} ${gone.error}")
    }
  }
  println(show(4))
  println(show("text" + "!"))
  println(show(true))
  values: Any[] := [1, 2L, 2.5, "s", Point { x: 1, y: 2, label: "p" + "q" }, [1, 2, 3], ["a", "b"], Color.Green, Request { method: "m", path: "p" }]
  for value of values { println(describe(value)) }
  for n of 0..3 {
    picked := pick(n)
    println(picked)
    if present := picked { println(present) }
    case picked {
      none -> println("none")
      s: string -> println("s " + s)
      i: int -> println("i ${i}")
    }
  }
  holder := Holder {}
  println(holder.value)
  holder.value = "changed" + "?"
  println(holder.value)
  println(holder.value == "changed?")
  holder.value = false
  println(holder.value)
  println(holder.maybe == none)
  holder.maybe = 3
  println(holder.maybe ?? "absent")
  v: Value := "hello"
  name := v as string
  println(name!)
  case v as int { s: Success -> println(s.value), f: Failure -> println(f.error) }
  wide: long | string := 42L
  small := wide as int
  println(small!)
  case 300L as byte { s: Success -> println(s.value), f: Failure -> println(f.error) }
  println((7.0 as int)!)
  case 7.5 as int { s: Success -> println(s.value), f: Failure -> println(f.error) }
  println((16777216 as float)!)
  case 16777217 as float { s: Success -> println(s.value), f: Failure -> println(f.error) }
  nothing: int | none := none
  case nothing as int { s: Success -> println(s.value), f: Failure -> println(f.error) }
  let http: Http = Request { method: "GET", path: "/x" }
  request := http as Request else { return }
  println(request.path)
  http = Upload { method: "PUT", path: "/y", bytes: 1 }
  case http as Request { _: Success -> println("?"), f: Failure -> println(f.error) }
  let made: Lookup = { kind: "Missing", error: "made" }
  println(made.kind)
}
