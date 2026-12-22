import { Adding, Order, Rule, Wrapped, each, extra, plan, sure, twice } from "../parts/alone"
isolated function run(rule: Rule, n: int): int => rule.apply(twice(n)) + sure(n) + each([n])
isolated function made(): int => run(Adding { }, 5)
export function alone(): string {
  work := async twice(made())
  wrapped := Wrapped { order: Order { } }
  other := async plan(wrapped, (x) => extra(x) + wrapped.marks[0])
  shown := onMain((n: int): none => println("${n}"))
  block := async { shown.post(3); yield sure(4) + extra(5) }
  return "${block.get()!} ${made()} ${work.get()!} ${other.get()!} ${plan(wrapped, extra)}"
}
