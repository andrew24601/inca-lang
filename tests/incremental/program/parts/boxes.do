import { Shape } from "./shapes"
import { Handler } from "./kinds"
export class Box<T> implements Reader<T> {
  let value: T
  let label: string = "box"
  get(): T => value
  map<U>(change: (value: T): U): Box<U> => Box<U> { value: change(value) }
  describe(): string => label + " box"
}
export class Stack<T> {
  items: T[] = []
  push(item: T): Stack<T> { items.push(item); return this }
  top(): T | none => if items.length == 0 then none else items[items.length - 1]
  boxed(): Box<int> => Box { value: items.length }
}
export interface Reader<T> { get(): T }
export class Constant<T> implements Reader<T> { value: T; get(): T => value }
export function wrap<T>(value: T): Box<T> => Box { value }
export function largest<T: Shape>(shapes: T[]): int { let best = 0; for shape of shapes { if shape.area() > best { best = shape.area() } }; return best }
export function twice(handler: Handler): none { handler("one", 1); handler("two", 2) }
