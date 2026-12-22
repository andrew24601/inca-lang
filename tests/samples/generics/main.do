import { Box, Pair, largest, swapped } from "./boxes"

class Message<T> { payload: T }
class Ready<T> { value: T }
class Closed<T> { reason: string; last: T | none = none }
type Event<T> = Message<T> | Ready<T> | Closed<T>
type Handler<T> = (value: T): string

interface Reader<V> { read(): V }
interface Sized { size(): int }
class Constant<T> implements Reader<T> { value: T; read(): T => value }
class Words implements Reader<string>, Sized { text: string; read(): string => text; size(): int => text.length }

function identity<T>(value: T): T => value
function readOne<T: Reader<int>>(reader: T): int => reader.read()
function sizeOf<T: Sized>(value: T): int => value.size()
function add<T: float | double>(a: T, b: T): T => a + b
function readAll(readers: Reader<string>[]): string { let text = ""; for r of readers { text += r.read() }; return text }
function transform<A, B>(items: A[], change: (item: A): B): B[] => items.map((item) => change(item))
function orElse<T>(value: T | none, fallback: T): T => value ?? fallback
function keep<T: int | string>(key: T): Map<T, int> => { (key): 1 }
function show<T>(event: Event<T>, text: Handler<T>): string => case event {
  m: Message<T> -> "message " + text(m.payload)
  r: Ready<T> -> "ready " + text(r.value)
  c: Closed<T> -> "closed " + c.reason
}

class Stack<T> {
  items: T[] = []
  push(item: T): Stack<T> { items.push(item); return this }
  top(): T | none => if items.length == 0 then none else items[items.length - 1]
  static start(first: T): Stack<T> { stack := Stack<T> {}; return stack.push(first) }
}

class Tree<T> { value: T; children: Tree<T>[] = []; count(): int => children.reduce(1, => acc + it.count()) }

function main(): none {
  println(identity(3) + identity<int>(4))
  println(identity("text"))
  box := Box { value: 5 }
  println(box.value)
  text := box.map((value) => "n${value}")
  println(text.value)
  text.value = "changed"
  println(text.describe())
  println(Box<double> { value: 1.5 }.describe())
  pair := Pair<int, string> { first: 1, second: "s" }
  other := swapped(pair)
  println("${other.first} ${other.second}")
  println(largest([3, 9, 2], (a, b) => a - b))
  println(largest(["a", "cc", "bbb"], (a, b) => a.length - b.length))
  println(readOne(Constant { value: 41 }) + 1)
  println(sizeOf(Words { text: "four" }))
  println(add(1.5, 2.0))
  println(readAll([Constant { value: "x" }, Words { text: "y" }]))
  println(transform([1, 2], (n) => n * 1.5))
  println(orElse(none, 7))
  println(orElse("v", "w"))
  println(keep("k"))
  println(show<int>(Message { payload: 3 }, (n) => "${n + 1}"))
  println(show<string>(Closed<string> { reason: "done" }, (s) => s))
  stack := Stack<int>.start(1).push(2)
  println(stack.top() ?? 0)
  println(Stack<string> {}.top() ?? "empty")
  tree := Tree { value: "root", children: [Tree { value: "leaf" }, Tree { value: "leaf" }] }
  println(tree.count())
  apply: (value: string): string := identity
  println(apply("ref"))
}
