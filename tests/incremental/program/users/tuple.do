import { Id, Label } from "../parts/kinds"
function both(): Tuple<Id, Label> => (3, "z")
export function run(): string { (id, label) := both(); return "${id} ${label ?? ""}" }
