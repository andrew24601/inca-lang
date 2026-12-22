// Arithmetic, conversions and strings.

function gcd(a: int, b: int): int => if b == 0 then a else gcd(b, a % b)

function describe(value: int): string {
  if value < 0 { return "negative" } else if value == 0 { return "zero" }
  return "positive"
}

function join(items: string[], separator: string = ", "): string {
  let text = ""
  for index of 0..<items.length {
    if index > 0 { text += separator }
    text += items[index]
  }
  return text
}

function main(): none {
  println("Hello, \"Inca\"? \\ tab:\t| end")
  println(gcd(48, 36))
  println(7 \ 2)
  println(-7 \ 2)
  println(-7 % 3)
  println(7.0 / 2)
  println(1 + 2 * 3 - 4)
  println((1 + 2) * 3)
  big := 3000000000L
  println(big * 2)
  println(int(3.99))
  println(double(1) / 3)
  println(2 ** 10)
  println(1 << 5 | 3)
  println(~5)
  println(-17 >> 2)
  println(true && !false || false)
  println("${describe(-1)} ${describe(0)} ${describe(5)}")
  b: byte := 200
  println(b)
  println(b + 100)
  c := 'x'
  println(c)
  println(int(c))
  let s = "abc"
  s += "def"
  s += "1"
  s += s
  println(s)
  println(s.length)
  println(s.substring(2, 5) + "|" + s.toUpperCase())
  println(s.indexOf("def"))
  println(s.contains("zzz"))
  println("a-b-c".replaceAll("-", "+"))
  println("  trim ".trim() + ".")
  println("ab" < "b")
  println("x" == "x")
  parts := "one two three".split(" ")
  println(parts.length)
  for part of parts { println(part) }
  println(join(["a", "b", "c"]))
  println(join{ items: ["a", "b"], separator: "/" })
  println("a${1}${true}${2.5}${'c'}")
  println(string(12) + "!")
  println("ha".repeat(3))
  println("7".padStart(3, '0'))
  let n = 10
  n -= 3
  n *= 4
  n %= 5
  println(n)
  let d = 1.5
  d *= 2
  println(d)
  let l: long = 1
  l += 5
  println(l)
}
