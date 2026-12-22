import { Bag, Meter } from "../parts/makers"
export function constructed(): int => Meter(3).count + Meter { start: 1, step: 5 }.count + Bag("x", 2).items.length + Bag { first: 1 }.items.length
