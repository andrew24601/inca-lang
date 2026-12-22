// Loops, labels, case and enums.

enum Suit { Clubs, Diamonds, Hearts, Spades }
enum Level { Low = 1, High = 10 }
enum Colour { Red = "#f00", Blue = "#00f" }

function name(suit: Suit): string => case suit {
  .Clubs | .Spades -> "black ${suit}"
  .Diamonds -> "red diamonds"
  .Hearts -> "red hearts"
}

function size(n: int): string => case n {
  0 -> "none"
  1 | 2 -> "few"
  3..9 -> "some"
  10.. -> "many"
  _ -> "negative"
}

function firstDivisor(n: int): int {
  for i of 2..<n { if n % i == 0 { return i } }
  return n
}

function forever(): int {
  let count = 0
  while true {
    count += 1
    if count > 5 { return count }
  }
}

function label(text: string): int {
  case text {
    "a" | "b" -> { return 1 }
    "c" -> { println("see") }
    _ -> { return 3 }
  }
  return 2
}

function main(): int {
  println(name(.Clubs))
  println(name(Suit.Hearts))
  suit := Suit.Diamonds
  println(suit.name)
  println(suit == .Diamonds)
  println(Level.High.value)
  println(Colour.Blue.value)
  println(Colour.Blue)
  for n of [0, 1, 5, 9, 10, 99, -4] { println(size(n)) }
  println(firstDivisor(91))
  println(forever())
  println(label("a") + label("c") * 10 + label("z") * 100)

  let total = 0
  outer: for i of 0..5 {
    for j of 0..5 {
      if j == 3 { continue outer }
      if i == 4 { break outer }
      total += i * j
    }
  }
  println(total)

  for let i = 0; i < 10; i += 3 { println(i); println(" ") }
  println("")
  let k = 5
  while k > 0 {
    k -= 1
    if k == 2 { continue }
    println("${k} ")
  } then { println("done") }
  for x of [1, 2, 3] { if x == 2 { break } } then { println("not printed") }
  for x of [1, 2, 3] { if x == 7 { break } } then { println("printed") }

  let queue = [1, 2, 3]
  for item of queue { queue.push(item * 10) }
  println(queue)
  range := 2..4
  for i of range { println(i) }
  println(range.upperBound)
  for _ of 0..<2 { println("tick ") }
  println("")
  grade := if total > 100 then "A" else if total > 10 then "B" else "C"
  println(grade)
  return 3
}
