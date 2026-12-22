export enum Color { Red, Green, Blue }
export enum Mode { Fast = "fast", Slow = "slow" }
export type Id = int
export type Name = string
export type Label = Name | none
export type Handler = (msg: string, level: int): none
export type Pairing<A, B> = Map<A, B[]>
export readonly LIMIT = 10
export readonly SCALE = LIMIT * 2
export readonly TITLE = "title"
let counter = 3
