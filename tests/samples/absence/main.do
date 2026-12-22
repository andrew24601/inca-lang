// Optional values and Results.
import { presence } from "./presence"

struct Size { width: int; let name: string = "size" }
class Box { let content: string | none = none; let size: Size | none = none; let inner: Box | none = none }

function parse(text: string): Result<int, string> {
  if text == "" { return Failure("empty") }
  let value = 0
  for index of 0..<text.length {
    c := text[index]
    if c < '0' || c > '9' { return Failure { error: "bad character ${c}" } }
    value = value * 10 + int(c) - 48
  }
  return Success(value)
}

function add(a: string, b: string): Result<int, string> {
  try x := parse(a)
  try y := parse(b)
  return Success(x + y)
}

function check(n: int): Result<none, string> {
  if n > 3 { return Failure("too big: ${n}") }
  return Success()
}

function checkAll(limit: int): Result<string, string> {
  for n of 0..limit { try check(n) }
  return Success("all fine")
}

function find(items: string[], wanted: string): int | none {
  for i of 0..<items.length { if items[i] == wanted { return i } }
  return none
}

function sizeOf(name: string): Size | none => if name == "none" then none else Size { width: name.length, name }

function show(result: Result<int, string>): string => case result {
  s: Success -> "ok ${s.value}"
  f: Failure -> "failed: ${f.error}"
}

function guarded(text: string): string {
  value := parse(text) else error { return "guard " + error }
  size := sizeOf(text) else { return "no size" }
  return "${value} in ${size.name}"
}

function main(): none {
  presence()
  println(show(parse("123")))
  println(show(parse("12x")))
  println(show(add("20", "22")))
  println(show(add("20", "")))
  println(checkAll(2)!)
  if text := checkAll(9) { println(text) } else error { println(error) }
  names := ["a", "b", "c"]
  println(find(names, "b") ?? -1)
  println(find(names, "z") ?? -1)
  println(find(names, "c") == 2)
  println(find(names, "z") == none)
  println(guarded("42"))
  println(guarded("4!"))

  box := Box {}
  println(box.content ?? "nothing")
  box.content = "text"
  println(box.content?.length ?? 0)
  println(box.inner?.content?.length ?? -1)
  box.inner = Box { content: "deep", size: Size(4) }
  println(box.inner?.content ?? "missing")
  println(box.inner!.size!.width)
  println(box.inner?.size?.name ?? "no name")
  if inner := box.inner && size := inner.size && size.width > 3 { println("wide ${size.name}") }
  else { println("narrow") }
  if inner := box.inner && size := inner.size && size.width > 30 { println("wide") }
  else { println("narrow") }

  let maybe: int | none = none
  println(maybe)
  maybe ??= 5
  maybe ??= 6
  println(maybe)
  case maybe {
    none -> { println("none") }
    5 -> { println("five") }
    _ -> { println("other") }
  }
  numbers: (int | none)[] := [1, none, 3]
  println(numbers)
  let size = sizeOf("none")
  println(size == none)
  size = sizeOf("medium")
  println(size!.width)
  println(sizeOf("ab") == sizeOf("ab"))
  println(names.pop()!)
  let rest = names
  while item := rest.pop() { println(item) }
  println("")
  _ := parse("")
  println(parse("7") ?? parse("8")!)
}
