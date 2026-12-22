export { Kind } from "./kind"
let count = 0
export function next(): int { count += 1; return count }
export function counter(): int => count
