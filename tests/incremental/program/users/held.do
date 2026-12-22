import { Holder, Kept } from "../parts/copies"
export function held(): string { h := Holder {}; k := Kept { value: "v" }; h.pool.size += 1; return "${h.pool.size} ${h.other.size} ${h.depth} ${h.begun.size} ${h.size} ${h.items.length} ${k.value} ${k.pool.size} ${k.count}" }
