// Patterns whose values are made while the case looks for its arm.

struct Name { text: string }

function make(text: string): string { println("make ${text}"); return text + "!" }

function returns(text: string): int {
  case text {
    make("a") -> { return 1 }
    make("b") | make("c") -> { return 2 }
    _ -> { return 3 }
  }
}

function mixed(value: int | string | none): string => case value {
  none -> "none",
  0 -> "zero",
  "s1" | 2 -> "one or two",
  "s" + "3" -> "three",
  _ -> "other"
}

function loops(): none {
  for i of 0..5 {
    x: int | string := if i % 2 == 0 then i else "s${i}"
    case x {
      0 -> { continue }
      "s1" -> { println("one") }
      2 | "s3" -> { println("more") }
      4 -> { println("four") }
      _ -> { break }
    }
  }
}

// None of these arms is without use, though some overlap.
function overlapping(n: int): string => case n {
  0..5 -> "a",
  4..8 -> "b",
  8 | 9 -> "c",
  10.. -> "d",
  _ -> "e"
}

enum Side { Left, Right }
function guarded(side: Side): int => case side { .Left -> 1, .Right -> 2, _ -> 3 }

// The same type twice is only so for some type arguments.
function either<T, U>(value: T | U): string => case value { _: T -> "first", _: U -> "second" }

function main(): none {
  for text of ["a!", "c!", "d"] { println(returns(text)) }
  values: (int | string | none)[] := [none, 0, "s1", 2, "s3", 7]
  for value of values { println(mixed(value)) }
  name := Name { text: "a" + "b" }
  println(case name { Name("q" + "r") -> 1, Name("ab") -> 2, _ -> 3 })
  loops()
  for n of [-1, 5, 6, 8, 9, 10] { println(overlapping(n)) }
  println("${guarded(.Right)} ${either<int, string>("a")} ${either<int, int>(1)}")
}
