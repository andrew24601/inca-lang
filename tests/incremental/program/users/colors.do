import { Color } from "../parts/kinds"
function show(color: Color): int => case color { .Red -> 1, .Green -> 2, .Blue -> 3 }
export function run(): string => "${show(.Red)}"
