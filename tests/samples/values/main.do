// Enum.values(), blocks as case values, and "as" on a Result.
import { Planet, Size } from "./kinds"

enum Tone { Low = "low", High = "high" }

class Item { name: string }

interface Shape { area(): int }
class Square implements Shape { side: int; area(): int => side * side }
class Line implements Shape { area(): int => 0 }

// ---- Enum.values() ----

function enums(): none {
  for planet of Planet.values() { println("${planet.name} ${planet.value}") }
  println("${Planet.values().length} ${Planet.values()[1].name} ${Tone.values()[1].value}")
  println(Planet.values().map((planet): string => planet.name)[2])
  let mine = Tone.values().cloneMutable()
  mine.push(.Low)
  println("${mine.length} ${Tone.values().length}")
}

// ---- Blocks ----

function describe(n: int): string {
  text := case n {
    0 -> "zero"
    1..9 -> {
      let sum = 0
      for i of 0..<n {
        if i == 5 { break }
        sum += i
      }
      item := Item { name: "small ${sum}" }
      if n % 2 == 0 { yield item.name + " even" }
      yield item.name
    }
    _ -> {
      let left = n
      while true {
        left = left \ 2
        name := "big ${left}"
        if left < 10 { yield name }
      }
    }
  }
  return "<" + text + ">"
}

function wide(n: int): double => case n {
  0 -> { yield 1 }
  1 -> { yield 2.5 }
  _ -> 3
}

function maybe(n: int): string | none => case n {
  0 -> { if n == 0 { yield none }; yield "never" }
  _ -> { yield "some ${n}" }
}

function shapeOf(n: int): Shape => case n {
  0 -> { yield Line {} }
  _ -> { side := n + 1; yield Square { side } }
}

function mixed(n: int): int | string => case n { 0 -> { yield 7 }, _ -> { yield "seven" } }

function nested(a: int, b: int): string {
  return "a" + (case a {
    0 -> {
      inner := case b {
        0 -> { yield Item { name: "x" } }
        _ -> { yield Item { name: "y${b}" } }
      }
      add := (more: string): string => inner.name + more
      yield add("+")
    }
    _ -> { yield case b { 0 -> { yield "p" }, _ -> "q" } }
  }) + "z"
}

function sized(n: int): Size {
  size := Size { width: n, height: 2 }
  return case n {
    0 -> { let other = size; other.width = 9; yield other }
    _ -> { yield size }
  }
}

function loops(): string {
  let text = ""
  let calls = 0
  for i of 0..<4 {
    if i == 2 { continue }
    text += case i { 0 -> { calls += 1; yield "a" }, _ -> { calls += 10; yield string(i) } }
  }
  return "${text} ${calls}"
}

function guarded(result: Result<int, string>): int => case result {
  s: Success -> {
    half := s.value as byte else { yield -1 }
    yield int(half) \ 2
  }
  f: Failure -> { yield f.error.length }
}

// ---- "as" on a Result ----

function parse(n: int): Result<int | string, bool> => case n { 0 -> Failure(true), 1 -> Success(5), _ -> Success("five") }
function said(result: Result<string, bool | string>): string => case result {
  s: Success -> "ok ${s.value}"
  f: Failure -> "failed ${f.error}"
}
function find(n: int): Result<Item | none, string> => case n { 0 -> Failure("gone"), 1 -> Success(none), _ -> Success(Item { name: "found" }) }
function named(n: int): Result<string, string> {
  try item := find(n) as Item
  return Success(item.name)
}

function casts(): none {
  for n of 0..2 { println(said(parse(n) as string)) }
  for n of 0..2 { println(case named(n) { s: Success -> s.value, f: Failure -> f.error }) }
  scores: Map<string, int> := { "a": 1 }
  println("${(scores.get("a") as int) ?? 0}")
  score := scores.get("b") as int else { println("no score"); return }
  println(score)
}

function main(): none {
  enums()
  for n of [0, 1, 4, 7, 100] { println(describe(n)) }
  println("${wide(0)} ${wide(1)} ${wide(2)}")
  println("${maybe(0) ?? "none"} ${maybe(3) ?? "none"}")
  println("${shapeOf(0).area()} ${shapeOf(2).area()}")
  println("${mixed(0)} ${mixed(1)}")
  println("${nested(0, 0)} ${nested(0, 2)} ${nested(1, 0)} ${nested(1, 1)}")
  println("${sized(0).width} ${sized(4).width}")
  println(loops())
  println("${guarded(Success(20))} ${guarded(Success(2000))} ${guarded(Failure("four"))}")
  casts()
}
