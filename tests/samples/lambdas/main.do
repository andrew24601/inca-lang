type Handler = (msg: string): none
type BinaryOp = (a: int, b: int): int
struct Pair { left: string; right: int }

function apply(f: (x: int): int, x: int): int => f(x)
function twice(x: int): int => x * 2
function counter(start: int): (): int {
  let count = start
  return (): int => { count += 1; return count }
}
function swap(change: (pair: Pair): Pair, pair: Pair): Pair => change(pair)
function each(values: int[], start: int, action: (it: int): none): none { for value of values { action(value + start) } }

class Counter {
  let total: int = 0
  let listeners: Handler[] = []
  next(step: int): int { this.total += step; return this.total }
  adder(): (n: int): int => (n: int): int => { total += n; return total }
  static triple(x: int): int => x * 3
  announce(text: string): none { for listener of listeners { listener(text) } }
}

class Button { let clicked: Handler | none = none; label: string }

function main(): none {
  handler: Handler := => println("got " + msg)
  handler("ready")
  add: BinaryOp := => a + b
  println(add(2, 3))
  flipped: BinaryOp := (b, a) => b - a
  println(flipped(10, 3))
  renamed: BinaryOp := (first, second) => first - second
  println(renamed(10, 3))
  only: BinaryOp := (b) => b
  println(only(1, 9))
  println(apply(twice, 4))
  println(apply((x) => x + 100, 4))
  println(apply(Counter.triple, 4))
  a := counter(5)
  b := counter(50)
  println("${a()} ${a()} ${b()} ${a()}")
  object := Counter {}
  step := object.next
  println(step(3))
  println(apply(object.next, 4))
  more := object.adder()
  println(more(10) + object.total)
  let words = ""
  each([1, 2, 3], 10) { words += "${it} " }
  println(words)
  prefix := "p" + "q"
  let seen: string[] = []
  object.listeners.push((msg) => seen.push(prefix + msg))
  object.listeners.push((msg: string): none => { inner := (): string => prefix + msg + words; seen.push(inner()) })
  object.announce("one")
  object.announce("two")
  println(seen)
  println(swap((pair) => Pair { left: pair.left + "!", right: pair.right * 2 }, Pair { left: "l", right: 4 }).left)
  button := Button { label: "ok" }
  button.clicked = (msg) => println("${button.label} ${msg}")
  if clicked := button.clicked { clicked("clicked") }
  button.clicked = none
  let running: (n: int): int = (n: int): int => n
  for i of 1..3 {
    earlier := running
    running = (n: int): int => earlier(n) * i + 1
  }
  println(running(5))
  function local(n: int): int => n + seen.length
  println(local(1))
}
