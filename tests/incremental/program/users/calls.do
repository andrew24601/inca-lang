import { Tagged } from "../parts/shapes"
import { Second } from "../parts/nodes"
export function run(): string { value: Tagged := Second {}; return "${value.tag()}" }
