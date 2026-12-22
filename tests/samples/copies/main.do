// Fields typed by their value, spread, and read-only views.
class Noisy { name: string; destructor { println("dropped ${name}") } }
class Pool { let size: int = 3; static start(): Pool => Pool { size: 4 } }
function fresh(): Pool => Pool { size: 5 }
enum Kind { One, Two }
interface Named { name: string }

class Holder {
  let pool = Pool {}
  let other = fresh()
  let begun = Pool.start()
  let kind = Kind.One
  let title = "untitled"
}

struct Base { left: int; right: int = 2; noisy: Noisy | none = none }
struct Wide { left: int = 10; right: int = 20; far: int = 30; noisy: Noisy | none = none }
class Card implements Named { name: string; rank: int; kind: "card" }
class Box<T> { value: T; label: string = "box" }

function base(): Base { println("base read"); return Base { left: 7, noisy: Noisy { name: "shared" } } }
function noted(n: int): int { println("value ${n}"); return n }
function numbers(): int[] => [1, 2]
function parse(text: string): Result<int, string> => if text == "" then Failure("empty") else Success(text.length)
function twice(text: string): Result<int, string> {
  try let count = parse(text)
  count *= 2
  return Success(count)
}
function some(ready: bool, base_: int): int | none => base_ + (if ready then 1 else 0)

function main(): none {
  h := Holder {}
  h.pool.size += h.other.size + h.begun.size
  h.kind = .Two
  println("${h.pool.size} ${h.kind.name} ${h.title}")
  println(Holder { title: "given" }.title)

  wide := Wide { ...base(), right: noted(8) }
  println("${wide.left} ${wide.right} ${wide.far} ${wide.noisy!.name}")
  again := Wide { ...wide, far: 1 }
  println("${again.left} ${again.far} ${wide.far}")

  card := Card { name: "Ace", rank: 1 }
  copy := Card { ...card, rank: 2 }
  println("${copy.name} ${copy.rank} ${card.rank}")
  named: Named := card
  third := Card { ...named, rank: 3 }
  println("${third.name} ${third.rank}")
  box := Box { value: [1] }
  boxed := Box<int[]> { ...box, label: "again" }
  boxed.value.push(2)
  println("${box.value.length} ${boxed.label}")

  xs := numbers()
  readonly view = xs
  xs.push(3)
  readonly made = numbers()
  println("${view.length} ${made.length} ${view[0]}")
  for text of ["", "abc"] { println(twice(text)) }
  println(some(true, 4) ?? 0)
}
