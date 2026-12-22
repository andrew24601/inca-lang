export class Box<T> {
  let value: T
  map<U>(change: (value: T): U): Box<U> => Box<U> { value: change(value) }
  describe(): string { held := [value]; return "box of ${held.length}" }
}
export struct Pair<A, B> { first: A; second: B }
export function swapped<A, B>(pair: Pair<A, B>): Pair<B, A> => Pair<B, A> { first: pair.second, second: pair.first }
export function largest<T>(items: T[], compare: (a: T, b: T): int): T {
  let best = items[0]
  for item of items { if compare(item, best) > 0 { best = item } }
  return best
}
