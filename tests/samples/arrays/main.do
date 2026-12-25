// The methods of arrays, maps and sets that doof does not have.
class Player { name: string }
struct Card { rank: int; note: string }
class Note {
  text: string
  home: Note[] | none = none
  destructor {
    println("free ${text}")
    if notes := home { notes.push(Note { text: "after ${text}, ${notes.length}" }) }
  }
}
class Shelf { let books: Book[] = [] }
class Book {
  shelf: Shelf
  destructor { println("closed"); shelf.books = [] }
}
class Entry {
  name: string
  home: Map<string, Entry> | none = none
  destructor {
    println("free ${name}")
    if entries := home { entries.set("${name}2", Entry { name: "${name}2" }) }
  }
}
class Hand {
  let cards: Card[] = []
  names: string[] = []
}

function said<T>(what: string, value: T): T {
  println(what)
  return value
}

function top<T>(items: readonly T[]): T | none => items.last()

function takeFirst<T>(items: T[]): T => items.removeAt(0)

function pushingAll(): none {
  numbers := [1, 2]
  numbers.pushAll([3, 4])
  frozen: readonly int[] := [5, 6]
  numbers.pushAll(frozen)
  numbers.pushAll(numbers)
  numbers.pushAll([])
  println(numbers)
  words: string[] := []
  words.pushAll(["a" + "b", "c"])
  words.pushAll(words)
  words.pushAll(words.map(=> it + "!"))
  println(words)
  mixed: (int | string)[] := []
  mixed.pushAll([1, "x" + "y"])
  println(mixed)
  many: int[] := []
  for i of 0..<1000 { many.pushAll([i, i]) }
  println("${many.length} ${many[1999]} ${many.reduce(0, => acc + it)}")
  hand := Hand { }
  hand.cards.pushAll([Card(1, "o" + "ne"), Card(2, "two")])
  hand.names.pushAll(hand.cards.map(=> it.note))
  println("${hand.cards.length} ${hand.names}")
}

function inserting(): none {
  words: string[] := []
  words.insert(0, "m" + "iddle")
  words.insert(0, "first")
  words.insert(words.length, "last" + "!")
  words.insert(1, words[0] + "?")
  println(words)
  // The value may be one of the array's own.
  words.insert(0, words[3])
  println(words)
  cards := [Card(1, "a" + "b")]
  for i of 2..5 { cards.insert(0, Card(i, "n${i}")) }
  println(cards.map(=> it.note))
  maybe: (string | none)[] := [none]
  maybe.insert(0, "x")
  maybe.insert(1, none)
  println(maybe)
  order := [0]
  order.insert(said("index", 1), said("value", 7))
  println(order)
}

function removing(): none {
  words := ["a" + "1", "b" + "2", "c" + "3", "d" + "4"]
  println(words.removeAt(1))
  println(words.removeAt(words.length - 1))
  _ := words.removeAt(0)
  println(words)
  println(takeFirst(words) + "${words.length}")
  players := [Player { name: "Ann" }, Player { name: "Bo" }]
  gone := players.removeAt(0)
  println("${gone.name} ${players[0].name}")
  // Moves an element.
  numbers := [1, 2, 3, 4]
  numbers.insert(0, numbers.removeAt(3))
  println(numbers)
  grid := [[1], [2, 3]]
  println("${grid.removeAt(1).length} ${grid}")
}

function finding(): none {
  words := ["a", "bb", "cc"]
  println(words.findIndex(=> it.length == 2))
  println(words.findIndex((it, index) => index > 1))
  println(words.findIndex((it) => it == "zz"))
  empty: readonly int[] := []
  println(empty.findIndex(=> true))
  // It stops at the first one.
  println([1, 2, 3].findIndex(=> said("asked ${it}", it == 2)))
}

function lasts(): none {
  numbers := [1, 2, 3]
  println(numbers.last() ?? -1)
  println(top([4, 5]) ?? -1)
  empty: string[] := []
  println(empty.last() ?? "nothing")
  if player := [Player { name: "A" + "nn" }].last() { println(player.name) }
  println([Card(1, "x" + "y")].last()?.note ?? "none")
  println(empty.last() == none)
  // An absent element is like no element.
  maybe: (int | none)[] := [1, none]
  println(maybe.last() == none)
  println(said("once", numbers).last()!)
  // What it gave stays when the array changes.
  words := ["k" + "ept"]
  kept := words.last()!
  words.removeAt(0)
  println("${kept} ${words.length}")
}

function clearing(): none {
  numbers := [1, 2, 3]
  same := numbers
  numbers.clear()
  numbers.clear()
  println("${numbers} ${same.length}")
  numbers.push(4)
  println(same)
  words := ["a" + "b", "c"]
  first := words[0]
  words.clear()
  words.pushAll([first, "d"])
  println(words)
  // What destructors add while it is cleared stays.
  notes: Note[] := []
  notes.push(Note { text: "a", home: notes })
  notes.push(Note { text: "b", home: notes })
  notes.clear()
  println(notes.map(=> it.text))
  notes.clear()
  println(notes.length)
  // The array itself is replaced while it is cleared.
  shelf := Shelf { }
  shelf.books.push(Book { shelf })
  shelf.books.push(Book { shelf })
  shelf.books.clear()
  println(shelf.books.length)
}

function clearingMaps(): none {
  scores: Map<string, int[]> := { "a": [1], "b": [2] }
  same := scores
  scores.clear()
  scores.clear()
  println("${scores} ${same.size} ${same.has("a")}")
  scores["b" + ""] = [3]
  println("${same} ${same.has("a")}")
  seen: Set<string> := ["x" + "y", "z"]
  seen.clear()
  seen.add("z")
  println("${seen} ${seen.has("xy")}")
  entries: Map<string, Entry> := {}
  entries.set("p", Entry { name: "p", home: entries })
  entries.set("q", Entry { name: "q", home: entries })
  entries.clear()
  println(entries.keys())
  entries.clear()
  println(entries.size)
}

function main(): none {
  pushingAll()
  inserting()
  removing()
  finding()
  lasts()
  clearing()
  clearingMaps()
}
