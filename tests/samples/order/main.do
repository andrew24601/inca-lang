// Where Inca deliberately differs from doof, which passes C++ references and
// uses C++'s evaluation order. See spec/differences.md. Compared with
// expected.txt instead of doof.

struct Tag { let text: string; let count: int = 0; add(): int { count += 1; return count } }

enum Tone { Low, High }
// Doof allows only literals here.
readonly TONES = Tone.values()

class Holder {
  let name: string
  let tag: Tag = Tag { text: "tag" }
  let tags: Tag[] = []

  rename(to: string): string { old := name; name = to; return old }
  replaceWith(value: string): string { name = "x" + "y"; return value + name }
  retag(value: Tag): string { tag = Tag { text: "new" }; return value.text + tag.text }
  // Moves the array while one of its elements is the argument.
  crowd(value: Tag): string {
    for i of 0..<20 { tags.push(Tag { text: string(i) }) }
    return value.text
  }
}

function show(a: string, b: string, c: string): string => "${a} ${b} ${c}"

function main(): none {
  h := Holder { name: "na" + "me" }
  println(h.replaceWith(h.name))
  println(h.name + h.rename("second") + h.name)
  println(show(h.name, h.rename("third"), h.name))
  println(h.retag(h.tag))
  h.tags.push(Tag { text: "first" })
  println(h.crowd(h.tags[0]))
  println(h.tag.count + h.tag.add() * 10 + h.tag.count * 100)
  for tag of h.tags.slice(0, 2) { println(tag.add()) }
  println(h.tags[0].count)
  for tone of TONES { println(tone.name) }
}
