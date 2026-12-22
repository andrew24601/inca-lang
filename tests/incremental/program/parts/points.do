import { Id } from "./kinds"
export struct Point { x: int; y: int; let tag: Id = 0; sum(): int => x + y + tag }
export struct Span { from: Point; to: Point; let label: string = "span" }
export struct Weight { let grams: int = 0; let mark: long = 0L }
export struct Tone { let level: int = 0 }
export struct Chord { tone: Tone; id: Id }
export class Wide { let first: int = 1; let weight: Weight = Weight {}; let last: int = 2 }
export struct Key { id: Id; weight: Weight }
export function middle(span: Span): Point => Point { x: (span.from.x + span.to.x) \ 2, y: (span.from.y + span.to.y) \ 2 }
export function origin(shift: int = 0): Point => Point { x: shift, y: shift }
