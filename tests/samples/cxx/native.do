export import class Item from "shop.hpp" as shop::Item {
  isolated static create(name: string, price: int): Item
  isolated name(): string
  isolated price(): int
  setPrice(price: int): none
}
export import class Shop from "shop.hpp" as shop::Shop {
  static constructor(owner: string): Shop
  static open(shelves: int): Result<Shop, string>
  owner(): string
  add(item: Item): none
  names(): string[]
  items(): Item[]
  total(change: (name: string, price: int): int): long
  onAdd(listener: (item: Item, count: int): none): none
  remove(name: string): Result<none, string>
}
export import function openCount(): int from "shop.hpp" as shop::openCount
export import isolated function reversed(bytes: readonly byte[]): readonly byte[] from "shop.hpp" as shop::reversed
export import isolated function sum(values: double[]): double from "shop.hpp" as shop::sum
export import isolated function joined(words: string[]): string from "shop.hpp" as shop::joined
export import function shout(change: (word: string): string): string from "shop.hpp" as shop::shout
