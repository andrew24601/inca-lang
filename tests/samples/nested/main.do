// Results that hold a Result or something that can be absent, and promises.
class Note { text: string }

isolated function run(n: int): Result<Result<int, string>, string> =>
  if n == 0 then Failure("outer") else if n == 1 then Success(Failure("inner")) else Success(Success(n))
function guarded(n: int): Result<int, string> {
  inner := run(n) else error { return Failure("else " + error) }
  return inner
}
function tried(n: int): Result<int, string> { try inner := run(n); return inner }
function show(result: Result<int, string>): string => case result { s: Success -> "ok ${s.value}", f: Failure -> "bad ${f.error}" }

function find(n: int): Result<Note | none, string> =>
  if n == 0 then Failure("no notes") else if n == 1 then Success(none) else Success(Note { text: "note ${n}" })
function count(n: int): Result<int | none, string> => if n == 0 then Failure("no count") else if n == 1 then Success(none) else Success(n)
function read(n: int): Result<string, string> {
  try note := find(n)
  try found := count(n)
  try count(n)
  return Success("${note?.text ?? "nothing"} ${found ?? -1}")
}

function main(): none {
  for n of 0..2 { println("${show(guarded(n))}, ${show(tried(n))}") }
  println("${show(run(1)!)}, ${run(2)!!}, ${show(run(0) ?? Success(9))}")
  if inner := run(1) { println(show(inner)) }
  for n of 0..2 { case read(n) { s: Success -> println(s.value), f: Failure -> println(f.error) } }

  promise := async guarded(1)
  inner := promise.get() else error { println(error); return }
  println(show(inner))

  let text = "a"
  mark := '!'
  text += mark
  println(text)
}
