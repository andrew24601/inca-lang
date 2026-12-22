import { Color, SCALE } from "./parts/kinds"
import { Named, Shape } from "./parts/shapes"
import { Circle, Quad } from "./parts"
export function total(shapes: Shape[]): int => shapes.reduce(SCALE, => acc + it.area() * it.scale)
export function describe(shape: Shape): string => case shape {
  circle: Circle -> "circle ${circle.name} ${circle.at().sum()}"
  square: Quad -> "square ${square.side} ${square.at().x}"
}
export function colorName(color: Color): string => case color { .Red -> "red", .Green -> "green", .Blue -> color.name }
export function named(shape: Shape): string => (shape as Named)?.name ?? "nobody"
export function grow(shape: Shape): none { shape.scale += 1; if circle := shape as Circle { println(circle.radius) } }
export function make(): Shape[] => [Circle { id: 1, name: "c" }, Quad.unit(2), Circle(3, "d", 4, 5)]
