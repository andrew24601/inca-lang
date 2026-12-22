import { Color } from "./kinds"
export class Meter {
  let count: int
  let unit: string = "m"
  static constructor(start: int, step: int = 2): Meter => Meter { count: start * step }
}
export class Checked {
  text: string
  static constructor(text: string): Result<Checked, string> {
    if text == "" { return Failure("empty") }
    return Success(Checked { text })
  }
}
export class Bag<T> {
  items: T[]
  static constructor(first: T, copies: int = 1): Bag<T> {
    let items: T[] = []
    for _ of 0..<copies { items.push(first) }
    return Bag<T> { items }
  }
}
export class Counting implements Stream<int> {
  let at: int = 0
  end: int = 4
  next(): bool { at += 1; return at < end }
  value(): int => at
}
export class Note { text: string = "note"; origin: SourceLocation = @caller }
export function where(label: string, place: SourceLocation = @caller): string => "${label} ${place.fileName} ${place.line} ${place.functionName}"
export function colorAt(index: int): Color | none => Color.fromValue(index)
