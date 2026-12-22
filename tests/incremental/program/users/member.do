import { Quad } from "../parts"
export function side(quad: Quad): int => quad.side
export function run(): string => "${side(Quad.unit(1))}"
