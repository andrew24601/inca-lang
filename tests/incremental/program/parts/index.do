export { Circle, Square as Quad } from "./shapes"
export { Box, wrap, largest } from "./boxes"
import { Mode } from "./kinds"
export { Mode }
export function modeName(mode: Mode): string => case mode { .Fast -> "${mode.value}", .Slow -> mode.name }
