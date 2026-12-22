import { Tagged } from "../parts/shapes"
import { First, Second } from "../parts/nodes"
function show(value: Tagged): string => case value { _: First -> "first", _: Second -> "second" }
export function run(): string => show(First {}) + show(Second {})
