// Classes, references and recursive data.

class Node {
  value: int
  let left: Node | none = none
  let right: Node | none = none

  insert(v: int): none {
    if v < value {
      if l := left { l.insert(v) } else { left = Node { value: v } }
    } else {
      if r := right { r.insert(v) } else { right = Node { value: v } }
    }
  }

  walk(out: int[]): none {
    left?.walk(out)
    out.push(value)
    if r := right { r.walk(out) }
  }

  depth(): int {
    l := left?.depth() ?? 0
    r := right?.depth() ?? 0
    return 1 + (if l > r then l else r)
  }
}

class Link { name: string; let next: Link | none = none }

class Account {
  owner: string
  let balance: int = 100
  let history: string[] = []
  private let secret: string = "s"

  deposit(amount: int): Account {
    balance += amount
    history.push("+${amount}")
    return this
  }
  static open(owner: string): Account => Account { owner }
  reveal(): string => secret + owner
}

function chain(count: int): Link {
  let head = Link { name: "0" }
  for i of 1..<count { head = Link { name: string(i), next: head } }
  return head
}

function length(link: Link | none): int {
  let count = 0
  let current = link
  while item := current {
    count += 1
    current = item.next
  }
  return count
}

function main(): none {
  root := Node(50)
  for v of [30, 70, 20, 40, 60, 80, 10] { root.insert(v) }
  out: int[] := []
  root.walk(out)
  println(out)
  println(root.depth())
  account := Account.open("Ada")
  println(account.deposit(5).deposit(10).balance)
  println(account.history)
  println(account.reveal())
  alias := account
  alias.balance = 1
  println(account.balance)
  println(alias == account)
  println(Account("Bob") == Account("Bob"))
  println(length(chain(1000)))
  list := chain(3)
  println(list.name + list.next!.name + list.next!.next!.name)
  println(list.next!.next!.next == none)
  list.next = none
  println(length(list))
  accounts := [account, Account("Cy", 7)]
  accounts[1] = accounts[0]
  println(accounts[1].owner)
  let who = accounts.pop()!
  who = Account("Di")
  println(who.owner)
}
