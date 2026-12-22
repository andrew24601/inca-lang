// Struct values: copying, nesting, methods and arrays.

struct Point {
  let x: int
  let y: int = 7

  sum(): int => x + y
  move(dx: int): none { x += dx }
  moved(dx: int): Point => Point { x: x + dx, y }
}

struct Label {
  let text: string
  let at: Point = Point { x: 1 }
  let tags: string[] = []
}

struct Pair { let first: Label; let second: Label }

class Sprite {
  let position: Point = Point(0, 0)
  let label: Label
  shift(): none { position.move(3); label.at.x += 1 }
}

function change(p: Point): int {
  return p.moved(5).sum()
}

function make(text: string): Label => Label { text }

function swap(pair: Pair): Pair => Pair { first: pair.second, second: pair.first }

function pick(p: Point, q: Point, first: bool): Point => if first then p else q

function main(): none {
  let a = Point { x: 3 }
  let b = a
  b.x = 10
  println("${a.x} ${b.x} ${a.y}")
  b.move(5)
  println(b.x)
  println(a.moved(1).x)
  println(change(a))
  println(a == Point(3, 7))
  println(a != b)

  let l = make("one")
  let m = l
  m.text += "!"
  m.at.y = 99
  println("${l.text} ${l.at.y} ${m.text} ${m.at.y}")
  println(l == m)
  println(l == make("one"))
  l.tags.push("shared")
  println(m.tags)

  s := Sprite { label: l }
  s.shift()
  println("${s.position.x} ${s.label.at.x} ${l.at.x}")

  let points = [Point(1, 1), Point(2, 2)]
  points[0].x = 50
  points[1].move(8)
  points.push(points[0])
  points[0].y = 0
  println("${points[0].x} ${points[0].y} ${points[1].x} ${points[2].x} ${points[2].y}")
  println(points.contains(Point(10, 2)))
  println(points.indexOf(Point(9, 9)))
  let total = 0
  for p of points { total += p.x + p.y }
  println(total)

  pair := swap(Pair { first: make("f"), second: m })
  println(pair.first.text + pair.second.text)
  println(pick(a, b, false).x)
  labels := [make("p"), make("q")]
  labels[0].text = labels[1].text + labels[0].text
  println(labels[0].text)
  for label of labels { println(label.text + " ") }
  println("")
}
