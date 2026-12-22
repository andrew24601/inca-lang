import { Shape, Tagged } from "./shapes"
export class Node {
  name: string
  children: Node[] = []
  let parent: weak Node | none = none
  let shape: Shape | none = none
  destructor { println("free " + name) }
  add(child: Node): Node { children.push(child); child.parent = this; return this }
  depth(): int => (parent?.depth() ?? 0) + 1
}
export class First implements Tagged { tag(): int => 1 }
export class Second implements Tagged { tag(): int => 2 }
export class Listeners {
  let all: ((node: Node): int)[] = []
  tell(node: Node): int { let total = 0; for listener of all { total += listener(node) }; return total }
}
