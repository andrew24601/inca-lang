// oops 7
isolated function work(n: int): int => panic("oops ${n}")
function main(): none {
  println("before")
  result := catchPanic((): int => (async work(7)).get()!)
  println("after ${result}")
}
