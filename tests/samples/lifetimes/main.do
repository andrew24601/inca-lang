interface Closable { close(): none }
class File implements Closable {
  name: string
  static let open = 0
  static LIMIT = 3
  destructor { println("closed ${name}"); open -= 1; if name == "early" { return }; println("left ${open}") }
  close(): none { println("closing ${name}") }
  static make(name: string): File { open += 1; return File { name } }
}
class Node {
  name: string
  children: Node[] = []
  let parent: weak Node | none = none
  destructor { println("free ${name}") }
  path(): string => (parent?.path() ?? "") + "/" + name
}
class Watcher { let shape: weak Closable | none = none; let nodes: (weak Node)[] = [] }
class Child { file: File }

function build(): Node {
  root := Node { name: "root" }
  leaf := Node { name: "leaf", parent: root }
  root.children.push(leaf)
  println(leaf.path())
  return root
}

function early(stop: bool): int {
  file := File.make("early")
  if stop { return 1 }
  later := File.make("later")
  return file.name.length + later.name.length
}

function main(): none {
  println(File.LIMIT)
  println(early(true))
  println(early(false))
  if true {
    a := File.make("a")
    b := File.make("b")
    child := Child { file: a }
    println(File.open)
    println(child.file.name + b.name)
  }
  root := build()
  println(root.children[0].parent!.name)
  watcher := Watcher {}
  watcher.nodes.push(root.children[0])
  println(root.children[0].parent?.path() ?? "none")
  kept := root.children[0]
  lonely := Node { name: "lonely" }
  if true {
    temporary := Node { name: "temporary" }
    lonely.parent = temporary
    println(lonely.path())
  }
  println(lonely.path())
  case lonely.parent { _: Success -> println("alive"), _: Failure -> println("gone") }
  println(kept.path())
  if true {
    file := File.make("weak")
    watcher.shape = file
    watcher.shape?.close()
    println(File.open)
  }
  watcher.shape?.close()
  println(watcher.nodes[0]!.name)
  with scoped := File.make("scoped") { println("in " + scoped.name) }
  println("end")
}
