// Isolated function types, which doof does not have: see expected.txt.
class Word { text: string; next: Word | none = none }
class Task { name: string; run: isolated (word: Word): string; destructor { println("done with ${name}") } }

isolated function shout(word: Word): string => word.text.toUpperCase()
function twice(word: Word): string => word.text + word.text
isolated function perform(task: Task, word: Word): string => "${task.name}: ${task.run(word)}"
function plain(f: (word: Word): string, word: Word): string => "plain " + f(word)
function choose(loud: bool): isolated (word: Word): string => if loud then shout else twice

function mapped<T, U>(items: readonly T[], change: isolated (item: T): U): U[] {
  let work: Promise<U>[] = []
  for item of items { work.push(async one(item, change)) }
  let results: U[] = []
  for promise of work { results.push(promise.get()!) }
  return results
}
function one<T, U>(item: T, change: isolated (item: T): U): U => change(item)

function main(): none {
  word := Word { text: "ab", next: Word { text: "cd" } }
  suffix := "!"
  tasks := [Task { name: "shout", run: shout }, Task { name: "twice", run: twice }, Task { name: "add", run: (w) => w.text + suffix + (w.next?.text ?? "") }]
  for task of tasks { println((async perform(task, word)).get()!) }
  println(plain(choose(true), word) + " " + plain(choose(false), word))
  let kept: (isolated (word: Word): string) | none = none
  kept = tasks[2].run
  if f := kept { println(f(word)) }
  println("${mapped([1, 2, 3], (n) => n * 10)} ${mapped(["x"], (s) => s + suffix)}")
}
