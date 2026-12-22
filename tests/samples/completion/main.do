// Async blocks, and results that the main thread is given when they are ready.
class Point { x: int; y: int }
class Log { lines: string[] = [] }

function square(n: int): int => n * n
function label(point: Point): Promise<string> {
  name := "p${point.x}"
  return async { yield name + ":" + string(point.y) }
}

function main(): int {
  input := 21
  values := (async {
    let values = [input * 2]
    values.push(43)
    yield values
  }).get()!
  values.push(44)
  println("${values}")

  point := Point { x: 3, y: 4 }
  far: Promise<Result<int, string>> := async {
    let total = 0
    for i of 0..<1000 { if i % 2 == 0 { total += point.x } else { total += point.y } }
    if total > 3000 { yield Success(total) }
    yield Failure("too near")
  }
  case far.get()! { s: Success -> println("far ${s.value}"), f: Failure -> println(f.error) }
  println(label(point).get()!)
  typed: Promise<int | none> := async { if point.x > 5 { yield point.x } yield none }
  println("${typed.get()}")
  // Work that starts work of its own, and lambdas within.
  nested := async {
    inner := async { yield [1, 2, 3].map((n) => square(n) + point.x) }
    yield inner.get()!
  }
  println("${nested.get()!}")
  recovered := async { yield catchPanic((): int => if point.x == 3 then panic("three") else 1) }
  case recovered.get()! { s: Success -> println("${s.value}"), f: Failure -> println("caught ${f.error}") }

  // These run after main has returned, whichever order they come in.
  log := Log { }
  let left = 20
  for i of 0..<20 {
    work := async { yield square(i) }
    work.onComplete((result) => {
      log.lines.push("${i}:${result!}")
      left -= 1
      if left == 0 {
        log.lines.sort((a, b) => if a < b then -1 else if a > b then 1 else 0)
        println("${log.lines}")
        // One that is asked for only now.
        again := async { yield log2(1024) }
        again.onComplete((result) => println("last ${result!}"))
      }
    })
  }
  once := async { yield 1 }
  once.onComplete((result) => { })
  println(case catchPanic((): int => once.get()!) { s: Success -> "again", f: Failure -> f.error })
  println("main ends, ${left} left")
  return 5
}
function log2(n: int): int => if n <= 1 then 0 else 1 + log2(n \ 2)
