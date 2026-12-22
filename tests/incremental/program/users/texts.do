import { Mode } from "../parts/kinds"
function show(mode: Mode): string => "${mode.value}"
export function run(): string => show(.Slow)
