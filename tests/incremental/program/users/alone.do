import { Adding, Rule, each, sure, twice } from "../parts/alone"
isolated function run(rule: Rule, n: int): int => rule.apply(twice(n)) + sure(n) + each([n])
isolated function made(): int => run(Adding { }, 5)
export function alone(): string {
  work := async twice(made())
  return "${made()} ${work.get()!}"
}
