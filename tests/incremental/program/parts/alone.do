// Reached from isolated functions in users/alone.do.
let turns = 0
limits := [3, 4]
export function step(by: int): int => by + 1
export function twice(by: int): int => step(step(by))
export isolated function sure(by: int): int => by * 2
export interface Rule { apply(to: int): int }
export class Adding implements Rule { by: int = 1; apply(to: int): int => to + by }
export class Halving implements Rule { let used: int = 0; apply(to: int): int => to \ 2 }
export function each<T>(items: T[]): int => items.length
export function turn(): int { turns += 1; return turns }
export class Order { size: int = 2; tags: readonly string[] = [] }
export class Wrapped { order: Order; marks: readonly int[] = [1] }
export function plan(wrapped: Wrapped, change: isolated (x: int): int): int => change(wrapped.order.size)
export function extra(x: int): int => x + 3
