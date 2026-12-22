// Work on other threads. The output must not depend on their timing.
class Leaf { name: string; next: Leaf | none = none; destructor { } }
struct Span { from: int; to: int; label: string }
class Count { let total: long = 0L; seen: string[] = []; peers: Map<string, int> = {} }
enum Way { Up, Down }
interface Shape { area(): int }
class Square implements Shape { side: int; area(): int => side * side }
class Wide implements Shape { a: int; b: int = 3; area(): int => a * b }

function sum(span: Span, step: int = 1): long {
  let total = 0L
  let at = span.from
  while at < span.to { total += long(at); at += step }
  return total
}
function count(text: string, leaf: Leaf): Count {
  result := Count { }
  for word of text.split(" ") {
    result.total += long(word.length)
    result.seen.push(word + leaf.name)
    result.peers.set(word, word.length)
  }
  return result
}
function tree(depth: int, leaf: Leaf): int {
  if depth == 0 { return leaf.name.length }
  left := async tree(depth - 1, leaf)
  right := async tree(depth - 1, leaf)
  return left.get()! + right.get()!
}
function chain(length: int): Leaf {
  let leaf = Leaf { name: "end" }
  for i of 0..<length { leaf = Leaf { name: "n${i}", next: leaf } }
  return leaf
}
function turn(way: Way, by: int | none, factor: double): string => "${way.name} ${by ?? 0} ${factor}"
function halve(n: int): Result<int, string> => if n % 2 == 0 then Success(n \ 2) else Failure("${n} is odd")
function area(shape: Shape): int => shape.area()
function longest(words: readonly string[]): string | none {
  let best: string | none = none
  for word of words { if word.length > (best?.length ?? 0) { best = word } }
  return best
}
function pair(a: int): Tuple<int, string> => (a, "p${a}")
function caught(n: int): string => case catchPanic((): int => if n > 1 then panic("no ${n}") else n) { s: Success -> "${s.value}", f: Failure -> f.error }

function main(): none {
  leaf := Leaf { name: "leaf", next: Leaf { name: "other" } }
  let sums: Promise<long>[] = []
  for i of 0..<40 { sums.push(async sum(Span { from: i * 1000, to: (i + 1) * 1000, label: "s${i}" })) }
  let total = 0L
  for promise of sums { total += promise.get()! }
  println("${total} ${(async sum(Span { from: 0, to: 10, label: "" }, 3)).get()!}")

  counted := (async count("one two three", leaf)).get()!
  counted.seen.push("mine")
  counted.total += 100L
  println("${counted.total} ${counted.seen} ${counted.peers}")
  println("${(async tree(8, leaf)).get()!}")
  long_ := (async chain(1000)).get()!
  println("${long_.name} ${long_.next!.name}")
  println((async turn(.Down, none, 1.5)).get()! + " " + (async turn(Way.Up, 4, 2.0)).get()!)
  for n of [4, 5] { case (async halve(n)).get()! { s: Success -> println("${s.value}"), f: Failure -> println(f.error) } }
  shapes: Shape[] := [Square { side: 3 }, Wide { a: 5 }]
  areas := shapes.map((shape) => async area(shape))
  methods := shapes.map((shape) => async shape.area())
  println("${areas.map((p) => p.get()!)} ${methods.map((p) => p.get()!)}")
  println("${(async longest(["a", "bcd", "ef"])).get()} ${(async longest([])).get()}")
  both := (async pair(6)).get()!
  println("${both._1} ${both._2} ${(async caught(1)).get()!} ${(async caught(2)).get()!}")
  once := async tree(1, leaf)
  _ := once.get()
  println(case catchPanic((): int => once.get()!) { s: Success -> "again", f: Failure -> f.error })
}
