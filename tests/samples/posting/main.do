// Values that work on other threads posts to the main thread.
import { retainMainEventLoop, runMainEventLoop, setTimeout } from "std/event"
import { Duration } from "std/time"

class End { let reached: bool = false }
class State { end: End; let sum: int = 0; destructor { println("state gone"); end.reached = true } }
struct Step { done: int; of_: int }
class Quiet { n: int }

function crunch(progress: MainHandler<Step>, n: int): none { for i of 1..n { progress.post(Step { done: i, of_: n }) } }
function adder(state: State): MainHandler<Step> => onMain((step: Step): none => { state.sum += step.done })

function wait(): none {
  _ := setTimeout(Duration.ofMillis(1L), (): none => { })
  runMainEventLoop()
}

function addOnThreads(end: End): none {
  state := State { end }
  // The work holds the only reference to each handler.
  for i of 0..<10 { _ := async crunch(adder(state), 100) }
  println("sum before ${state.sum}")
  while state.sum < 50500 { wait() }
  println("sum ${state.sum}")
}

function main(): none {
  end := End { }
  addOnThreads(end)
  // A worker may let go of its handler only after its last post was delivered.
  while !end.reached { wait() }
  seen: int[] := []
  progress := onMain((n: int): none => { seen.push(n) })
  hold := retainMainEventLoop()
  said := onMain((word: string): none => { println("got ${word}"); _ := hold.release() })
  onMain((names: readonly string[]): none => println("${names}")).post(["a", "b"])
  onMain((quiet: Quiet | none): none => println("${quiet?.n ?? -1}")).post(Quiet { n: 8 })
  work := async { for i of 0..<5 { progress.post(i) } said.post("end") yield 7 }
  work.onComplete((result) => println("result ${result!}, ${seen}"))
  runMainEventLoop()
  tell := async { said.post("a block without yield") }
  _ := tell.get()
  runMainEventLoop()
  // Never delivered, as nothing runs the loop again.
  said.post("too late")
}
