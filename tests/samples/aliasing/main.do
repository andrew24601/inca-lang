// Values whose owner changes while they are in use.

class Holder {
  let name: string
  let items: string[] = []
  let other: Holder | none = none

  rename(to: string): string { old := name; name = to; return old }
  drop(): int { other = none; return 1 }
  touch(n: int): string => "${name}${n}"
}

struct Named { let name: string; let count: int = 0; bump(): int { count += 1; name += "+"; return count } }
class Owner { let named: Named; let list: Named[] = [] 
  clearAndUse(n: Named): string { named = Named { name: "new" }; list.push(n); list.push(n); return n.name }
}

function grow(owner: Owner, n: Named): string {
  for i of 0..<50 { owner.list.push(Named { name: string(i) }) }
  return n.name
}

function early(flag: int): string {
  a := "a" + string(flag)
  for i of 0..<3 {
    b := a + string(i)
    if flag == i { return b }
    c := b + "c"
    if flag == 10 { break }
    if c == "never" { continue }
  }
  return a
}

function sum(a: int, b: int, c: int): int => a * 100 + b * 10 + c

function main(): none {
  h := Holder { name: "na" + "me" }
  println(h.rename("second"))
  h.other = Holder { name: "ot" + "her" }
  println("${h.other!.name}${h.drop()}")
  h.other = Holder { name: "th" + "ird" }
  println(h.other!.touch(h.drop()))
  h.name = h.name
  println(h.name)
  h.name += h.name
  println(h.name)
  h.items.push(h.name)
  h.items.push(h.items[0])
  h.items[0] = h.items[1] + h.items[0]
  println(h.items)

  let x = "p" + "q"
  y := x
  x = x + x
  println(x + y)

  owner := Owner { named: Named { name: "o" + "ld" } }
  println(owner.clearAndUse(owner.named))
  println(owner.named.name)
  println(grow(owner, owner.list[0]))
  println(owner.named.bump() + owner.named.bump() * 10)
  println(owner.named.name)
  println(owner.list[0].bump())
  println(owner.list[0].name + owner.list[1].name)

  let n = Named { name: "n" }
  println(sum(n.count, n.bump(), n.count))
  if inner := owner.list.pop() { println(inner.name) }
  let maybe: Named | none = n
  if value := maybe { maybe = none; println(value.name) }
  println(early(1) + early(10) + early(7))
  let holder: Holder | none = h
  if current := holder { holder = none; println(current.items.length) }
  words := ["q" + "1", "q" + "2"]
  for w of words { words[1] = "changed" + w; println(w + " ") }
  println(words[1])
}
