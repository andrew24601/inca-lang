// C++ classes and functions, imported as doof packages do.
import { Item, Shop, joined, openCount, reversed, shout, sum } from "./native"

interface Named { name(): string }
class Label implements Named { item: Item; name(): string => item.name() }
class Shelf { item: Item; let spare: Item | none = none }

function describe(named: Named): string => "<${named.name()}>"

function visit(): none {
  shop := Shop("Ann")
  let log = ""
  shop.onAdd((item, count) => { log += "${item.name()}${count} " })
  apple := Item.create("äpple", 5)
  shop.add(apple)
  shop.add(Item.create("pear", 3))
  apple.setPrice(9)
  println("${shop.owner()} ${log}${shop.names()} ${shop.total((name, price) => price * 2 + name.length)}")
  for item of shop.items() { println("${item.name()} ${item.price()} ${describe(Label { item })}") }
  shelf := Shelf { item: apple }
  println(shelf.spare?.name() ?? "empty")
  shelf.spare = Item.create("plum", 1)
  println("${shelf.spare!.name()} ${openCount()}")
  for name of ["pear", "fig"] {
    case shop.remove(name) { _: Success -> println("removed ${name}"), failure: Failure -> println(failure.error) }
  }
}

function main(): none {
  visit()
  println("left ${openCount()}")
  for shelves of [1, -1] {
    shop := Shop.open(shelves) else error { println(error); continue }
    println("${shop.owner()} ${shop.names().length} ${shop.items().length}")
  }
  bytes: readonly byte[] := [1, 2, 200]
  println("${reversed(bytes)} ${reversed([])} ${sum([1.5, 2.25])} ${joined(["a", "", "c"])}")
  println(shout((word) => word.toUpperCase()))
}
