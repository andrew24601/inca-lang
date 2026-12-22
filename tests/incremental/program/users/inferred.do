import { wrap } from "../parts/boxes"
export function run(): string { box := wrap("w"); return box.get() + box.label }
