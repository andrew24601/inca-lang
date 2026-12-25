// The ends of what numbers, strings and enums can hold.

interface Reader<T> { get(): T }
class Cell<T> implements Reader<T> { value: T; get(): T => value }
function read<T>(from: Reader<T>): T => from.get()
function present<T>(from: Reader<T> | none): bool => from != none

enum Last { Before = 2147483646, Greatest, Least = -2147483648, Next }

LEAST := -9223372036854775808L
SATURATED := int(1.5e300)
class Defaults { least: long = -9223372036854775808L; whole: int = int(2.5) }

function literals(): none {
  println("${LEAST} ${LEAST - 1L} ${-0x8000000000000000L} ${-9_223_372_036_854_775_808L == LEAST}")
  println("${Defaults {}.least} ${Defaults {}.whole} ${SATURATED}")
  println(-2147483648)
  println("${3.4028235e38f} ${1.7976931348623157e308} ${1e-999} ${1e-60f}")
  tiny: float := 1e-60
  println(tiny)
}

function constants(): none {
  println("${- -1} ${- -2.5} ${-(-2147483648)} ${2147483647 + 1} ${9223372036854775807L + 1L} ${1000000 * 1000000}")
  println("${0.1 == 0.1f} ${1 << -1} ${1L << 64} ${-2147483648 \ -1} ${2147483647 % -1}")
  same := 1
  println("${same == same} ${same < same}")
}

function conversions(): none {
  let zero = 0.0
  nan := zero / zero
  println("${int(nan)} ${long(nan)} ${byte(nan)}")
  for value of [1e30, -1e30, 1.0 / zero, 2147483647.9, -2147483648.9, 2147483648.0, -1.9, 300.5, -1.0] {
    println("${value}: ${int(value)} ${long(value)} ${byte(value)}")
  }
  single := float(zero)
  println("${int(1.0f / single)} ${long(-1.0f / single)} ${int(single / single)}")
  println("${nan as int} ${2147483648.0 as int} ${(-2147483648.0) as int} ${9223372036854775808.0 as long}")
}

function strings(): none {
  let count = -1
  println("[${"ab".repeat(count)}] [${"ab".repeat(0)}] [${"ab".repeat(3)}] ${"".repeat(2147483647).length}")
  println("${"abc".repeat(7)} ${"ab".padStart(7, 'é')} ${"ab".padEnd(9, '*')}")
  println("[${"ab".padStart(count)}] [${"ab".substring(5)}] [${"ab".substring(count, 9)}] [${"ab".substring(2, 1)}]")
  println("a\tb\\\"\'\`\$ ${"\0".length}")
}

function enums(): none {
  for value of Last.values() { println("${value.name} ${value.value}") }
}

function generics(): none {
  reader: Reader<string> := Cell<string> { value: "inferred" }
  println("${read(reader)} ${present(reader)}")
}

function main(): none {
  literals()
  constants()
  conversions()
  strings()
  enums()
  generics()
}
