import { Color, Label } from "./kinds"
export class Loaded { kind: "Loaded"; value: int; note: string = "" }
export class Missing { kind: "Missing"; reason: string; color: Color = .Blue }
export class Plain { first: int = 1; second: int = 2 }
export type Event = Loaded | Missing
export function load(id: int): Event => if id > 2 then Missing { reason: "no ${id}" } else Loaded { value: id }
export function labelOf(event: Event): Label => case event { loaded: Loaded -> loaded.note, _: Missing -> none }
export function parse(text: string): Result<int, string> {
  if text.length > 3 { return Failure("long") }
  return Success(text.length)
}
