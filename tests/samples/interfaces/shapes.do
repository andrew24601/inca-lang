export interface Shape {
  name: string
  let scale: double
  area(): double
  grow(by: double): none
  describe(prefix: string): string
}

export interface Named { name: string }

export class Circle implements Shape, Named {
  name: string
  radius: double
  let scale: double = 1.0
  area(): double => 3.0 * radius * radius * scale
  grow(by: double): none { scale += by }
  describe(prefix: string): string => "${prefix}circle ${name}"
}

export class Square implements Shape, Named {
  name: string
  side: double
  let scale: double = 2.0
  area(): double => side * side * scale
  grow(by: double): none { scale = scale * by }
  describe(prefix: string): string {
    return prefix + "square " + name
  }
}

export class Label implements Named { name: string }
