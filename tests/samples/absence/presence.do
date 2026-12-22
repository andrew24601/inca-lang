// References that may be absent sit beside ones that never are, in every kind
// of place that keeps them alive.
// `loud` is for one that nothing else is freed together with, because the order
// in which those go is not the same in doof.
class Leaf { name: string; loud: bool = false; destructor { if loud { println("drop ${name}") } } }
struct Pair { sure: Leaf; maybe: Leaf | none = none; note: string | none = none }
class Node {
  leaf: Leaf
  let other: Leaf | none = none
  let parent: weak Node | none = none
  let run: ((): string) | none = none
  let pair: Pair
}

function pick(give: bool): Leaf | none => if give then Leaf { name: "picked", loud: true } else none
function find(kind: int): Result<Leaf | none, string> =>
  if kind == 0 then Failure("nothing") else if kind == 1 then Success(none) else Success(Leaf { name: "found", loud: true })

export function presence(): none {
  root := Node { leaf: Leaf { name: "root" }, pair: Pair { sure: Leaf { name: "sure" } } }
  child := Node { leaf: Leaf { name: "child" }, pair: root.pair }
  child.parent = root
  println(child.parent?.leaf.name ?? "no parent")
  println(root.parent?.leaf.name ?? "no parent")
  child.other = child.leaf
  child.other = none
  let held: Leaf | none = none
  child.run = => held?.name ?? "empty"
  println(child.run!())
  held = pick(true)
  println(child.run!())
  held = pick(false)
  child.pair = Pair { sure: child.leaf, maybe: root.leaf, note: "n" }
  copy := child.pair
  child.pair = Pair { sure: root.leaf }
  println("${copy.maybe?.name ?? "-"} ${copy.note ?? "-"} ${child.pair.maybe?.name ?? "-"}")
  leaves: (Leaf | none)[] := [none, copy.sure, none]
  for leaf of leaves { println(leaf?.name ?? "gap") }
  for kind of 0..2 { case find(kind) { s: Success -> println(s.value?.name ?? "absent"), f: Failure -> println(f.error) } }
  child.run = none
}
