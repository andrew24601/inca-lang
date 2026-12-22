// Classes that are written to and read from JSON.
export enum Rank { Low = 1, High = 2 }
export interface Beast { legs(): int }
export class Bird implements Beast { kind: "bird"; name: string; legs(): int => 2 }
export class Horse implements Beast { kind: "horse"; rank: Rank = .Low; legs(): int => 4 }
export struct Spot { across: int; down: int = 2 }
export class Save { readonly version = 1; title: string; spot: Spot; beasts: Beast[] = []; marks: Map<string, int> = {}; either: int | string = 0; let note: string | none = none }
export class Unsaved { count: int = 1 }
