import { Color, Id } from "./kinds"
import { Point } from "./points"
export interface Shape {
  id: Id
  let scale: int
  area(): int
  at(): Point
}
export interface Named { name: string }
export interface Sized { size(): int }
export interface Tagged { tag(): int }
export class Circle implements Shape, Named, Sized {
  id: Id
  name: string
  let scale: int = 1
  radius: int = 2
  color: Color = .Red
  size(): int => 11
  area(): int => radius * radius * scale
  at(): Point => Point { x: radius, y: id }
}
export class Square implements Shape {
  id: Id
  let scale: int = 1
  side: int = 3
  private secret: int = 4
  area(): int => side * side * scale + secret
  at(): Point => Point { x: side, y: 0, tag: 1 }
  static unit(id: Id): Square => Square { id, side: 1 }
  static let made = 0
  static HEIGHT = 5
  move(by: int, twice: bool = false): int => if twice then by * 2 else by
}
