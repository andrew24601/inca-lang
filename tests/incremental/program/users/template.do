import { Stack } from "../parts/boxes"
export function run(): string => "${Stack<int> {}.push(1).top() ?? 0}"
