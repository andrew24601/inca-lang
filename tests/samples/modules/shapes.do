import { Kind } from "./lib/index"

export readonly DEFAULT_NAME = "shape"

export class Shape {
  width: int
  height: int = 5
  kind: Kind = .Square
  names: string[] = [DEFAULT_NAME, "x"]
}

export function area(shape: Shape): int => shape.width * shape.height
export function describe(shape: Shape, name: string = DEFAULT_NAME + "!"): string => "${name} ${shape.kind} ${shape.names[0]}"
