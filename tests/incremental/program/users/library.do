import { colorAt } from "../parts/makers"
import { abs, floor } from "std/math"
import { join } from "std/path"
export function library(): string => "${abs(-3)} ${abs(-2.5)} ${floor(1.5)} ${join(["a", "../b"])} ${colorAt(1)?.name ?? "none"}"
