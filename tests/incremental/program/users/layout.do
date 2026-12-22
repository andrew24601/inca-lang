import { Wide } from "../parts/points"
export function run(): string { wide := Wide {}; wide.weight.grams += 2; return "${wide.weight.grams} ${wide.last}" }
