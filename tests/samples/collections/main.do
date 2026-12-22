enum Suit { Spades, Hearts }
struct Card { suit: Suit; rank: int; note: string = "" }
class Player { name: string }
class Table { scores: Map<string, int> = {}; seats: Set<int> = [1]; let rows: Map<int, string[]> = {} }
struct Item { name: string; count: int }

function word(it: int): string => "w${it}"

function minMax(items: int[]): Tuple<int, int> {
  let low = items[0]
  let high = items[0]
  for item of items { if item < low { low = item }; if item > high { high = item } }
  return (low, high)
}

function main(): none {
  nums := [1, 2, 3, 4]
  println(nums.some(=> it % 2 == 0))
  println(nums.every((it) => it > 1))
  println(nums.filter(=> it % 2 == 0))
  println(nums.map(=> "#${it}"))
  println(nums.map((it, index) => it * index))
  println(nums.map(word))
  println(nums.find(=> it > 2))
  println(nums.find(=> it > 9) ?? -1)
  println(nums.reduce(0, => acc + it))
  println(nums.reduce("", => acc + "${it}${index} "))
  println(nums.reduceRight("", (acc, value) => acc + "${value}"))
  let order = [5, 3, 9, 1, 3]
  order.sort(=> a - b)
  println(order)
  items := [Item { name: "b", count: 2 }, Item { name: "a", count: 2 }, Item { name: "c", count: 1 }]
  items.sort((a, b) => a.count - b.count)
  println(items.map((item) => item.name))
  let total = 0
  items.forEach() { total += it.count }
  println(total)
  nums.forEach((value) => println(value))
  frozen: readonly int[] := [1, 2]
  println(frozen.map(=> it + 1))
  println(nums.map(=> [it, it]).length)

  let m: Map<string, int> = { "a": 1, "b": 2 }
  m["c"] = 3
  m.set("a", 10)
  m["b"] += 5
  println(m)
  println(m.size)
  println("${m.has("d")} ${m.has("a")}")
  m.delete("b")
  m["b"] = 1
  println(m.keys())
  println(m.values())
  for key, value of m { println("${key}=${value}") }
  case m.get("zz") { s: Success -> println(s.value), f: Failure -> println(f.error) }
  println(m.get("a") ?? 0)
  copy := m.cloneMutable()
  copy.delete("a")
  println("${m.size} ${copy.size}")
  frozenMap := m.drainToReadonly()
  println("${m.size} ${frozenMap.size} ${frozenMap["c"]}")
  let big: Map<int, string> = {}
  for i of 0..<1000 { big[i * 7] = "v${i}" }
  for i of 0..<1000 { if i % 3 != 0 { big.delete(i * 7) } }
  println("${big.size} ${big[21]} ${big.has(7)}")

  seen: Set<Card> := [Card { suit: .Spades, rank: 1 }, Card { suit: .Spades, rank: 1 }, Card { suit: .Hearts, rank: 1, note: "n" }]
  println(seen.size)
  println(seen.has(Card { suit: .Hearts, rank: 1, note: "n" }))
  alice := Player { name: "Alice" }
  scores: Map<Player, int> := { (alice): 10 }
  scores[Player { name: "Alice" }] = 20
  println(scores.size)
  grid: Map<Tuple<int, int>, string> := { (0, 0): "origin" }
  grid[(1, 2)] = "point"
  println(grid)
  maybe: Set<string | none> := ["a", none, "a"]
  println(maybe.has(none))
  ids: Map<int | string, bool> := {}
  ids[7] = true
  ids["seven"] = false
  println(ids)
  inferred: Set := [3, 1, 3]
  println(inferred)
  for value of inferred { println(value) }
  names: Map := { "x": [1], "y": [2, 3] }
  println(names["y"].length)
  names["x"].push(5)
  println(names)
  counts: Map<Suit, long> := { .Spades: 1, .Hearts: 2 }
  println(counts[.Hearts])
  table := Table {}
  table.scores["k"] = 4
  table.scores["k"] += 1
  table.rows[3] = ["r"]
  table.rows[3].push("s")
  table.seats.add(9)
  println("${table.scores} ${table.rows} ${table.seats}")

  (low, high) := minMax([3, 1, 4, 1, 5])
  println("${low} ${high}")
  pair := (1, "two", 2.5)
  println(pair)
  println(pair._2)
  wide: Tuple<int | string, int | none> := ("id", none)
  println(wide._2 == none)
  let (q, w) = (7, "w" + "x")
  q += 1
  println("${q}${w}")
  { name, count as many } := items[0]
  println("${name} ${many}")
  println((1, 2) == (1, 2))
  nested: Map<string, Map<string, int>> := { "o": { "i": 1 } }
  println(nested["o"]["i"])
}
