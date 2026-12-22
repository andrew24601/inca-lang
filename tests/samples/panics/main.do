// Panics that are caught, and failures that are bound or ignored.
class Noisy {
  name: string
  destructor { println("dropped ${name}") }
}

class Counter { let n: int = 0 }

function risky(n: int): string {
  if n == 0 { panic("zero") }
  return "fine ${n}"
}

function nested(counter: Counter): Result<int, string> => catchPanic(=> {
  inner := catchPanic(=> risky(0))
  counter.n += 1
  println("inner ${inner}")
  if inner.isFailure() { panic("outer") }
  return 5
})

function stop(): never { panic("stopped") }

function lookup(key: int): Result<string | none, int> {
  if key == 0 { return Failure(7) }
  if key == 1 { return Success(none) }
  return Success("found")
}

function report(key: int): string {
  value := lookup(key) else error {
    if code := error { return "failed ${code}" }
    return "nothing"
  }
  return value
}

function named(key: int): Result<string | none, string> {
  if key == 0 { return Failure("no") }
  return Success(none)
}

function reportNamed(key: int): string {
  value := named(key) else error { return error ?? "nothing" }
  return value
}

function main(): none {
  counter := Counter {}
  println(catchPanic(=> risky(0)))
  println(catchPanic(=> risky(3)))
  println(nested(counter))
  println(counter.n)
  nothing := catchPanic(=> println("in a callback"))
  println(nothing.isSuccess())
  println(catchPanic(=> stop()).isFailure())
  for index of 0..<3 {
    result := catchPanic(=> { [1, 2][index + 0]; return Noisy { name: "n${index}" } })
    case result { s: Success -> println("made ${s.value.name}"), _: Failure -> println("out of range") }
  }
  let discarded = 0
  _ := catchPanic(=> risky(0)) else { discarded += 1 }
  _ := catchPanic(=> risky(1)) else { discarded += 1 }
  println(discarded)
  for key of 0..<3 { println(report(key)) }
  for key of 0..<2 { println(reportNamed(key)) }
}
