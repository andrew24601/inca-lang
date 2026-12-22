import { Circle, Label, Named, Shape, Square } from "./shapes"

struct Point { x: int; y: int }

interface Positioned { at: Point; move(by: Point): Point }

class Pin implements Positioned {
  let at: Point
  move(by: Point): Point {
    at = Point { x: at.x + by.x, y: at.y + by.y }
    return at
  }
}

class Group {
  shapes: Shape[] = []
  let first: Shape | none = none
  total(): double {
    let sum = 0.0
    for shape of shapes { sum += shape.area() }
    return sum
  }
}

function kind(shape: Shape): string => case shape {
  circle: Circle -> "round ${circle.radius}"
  _: Square -> "cornered"
}

function both(value: Named): string => case value {
  shape: Shape -> "shape " + shape.describe("")
  _ -> "label"
}

function main(): none {
  circle := Circle { name: "c", radius: 2.0 }
  square := Square { name: "s", side: 3.0 }
  group := Group {}
  group.shapes.push(circle)
  group.shapes.push(square)
  println(group.total())
  for shape of group.shapes {
    shape.grow(3.0)
    shape.scale += 1.0
    shape.scale = shape.scale - 0.5
    println("${shape.name} ${shape.scale} ${shape.area()} ${shape.describe("a ")} ${kind(shape)}")
  }
  println(circle.scale)
  println(group.first?.name ?? "nothing")
  group.first = square
  println(group.first?.name ?? "nothing")
  if first := group.first { println(first.area()) }
  names: Named[] := [circle, Label { name: "l" }, square]
  for named of names { println(named.name + " " + both(named)) }
  println(names[0] == circle)
  println(names[1] == circle)
  back := names[2] as Square else { return }
  println(back.side)
  wrong := names[1] as Shape
  case wrong { _: Success -> println("?"), f: Failure -> println(f.error) }
  positioned: Positioned := Pin { at: Point { x: 1, y: 2 } }
  moved := positioned.move(Point { x: 10, y: 20 })
  println("${moved.x} ${moved.y} ${positioned.at.y}")
}
