export interface Shape { area(): double }
export class Circle implements Shape { kind: "circle"; radius: double; area(): double => 3.0 * radius * radius }
export class Square implements Shape { kind: "square"; side: double; area(): double => side * side }
export class Path implements Shape {
  kind: "path"
  parts: Shape[]
  area(): double {
    let total = 0.0
    for part of parts { total += part.area() }
    return total
  }
}
