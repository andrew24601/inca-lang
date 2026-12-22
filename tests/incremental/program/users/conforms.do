import { Circle, Sized } from "../parts/shapes"
function size(value: Sized): int => value.size()
export function run(): string => "${size(Circle { id: 1, name: "q" })}"
