import { applyTwice, greet, lookup, sum } from "./lib/native"
import function hypotenuse(a: double, b: double): double from "<math.h>" as hypot
import function getenv(name: string): string | none from "<stdlib.h>"
// The same C file as in lib/native, reached from another directory.
import function greetFromHere(name: string, times: int): string from "lib/greet.h" as greet
import function abs(value: int): int

function main(): none {
  println(hypotenuse(3.0, 4.0))
  println(getenv("INCA_SURELY_NOT_SET") == none)
  println(abs(-4))
  println(greet("w" + "orld", 2))
  println(greetFromHere("again", 1))
  println(lookup("missing") ?? "none")
  println(lookup("key") ?? "none")
  println(sum([1, 2, 3]))
  println(applyTwice((x) => x * 3, 2))
  f := hypotenuse
  println(f(6.0, 8.0))
}
