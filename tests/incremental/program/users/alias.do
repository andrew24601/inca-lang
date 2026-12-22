import { Label, Pairing } from "../parts/kinds"
function first(given: Pairing<string, int>): int => given.size
export function run(): string { label: Label := none; return (label ?? "no") + "${first({ "k": [1] })}" }
