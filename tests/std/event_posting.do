// What other threads have for the event loop. Doof has no MainHandler, so this
// does not run there.
import { Assert } from "std/assert"
import { drainMainEventLoop, retainMainEventLoop, runMainEventLoop } from "std/event"
import { Duration, Thread } from "std/time"

export function testAHoldLastsUntilWorkReleasesIt(): none {
  hold := retainMainEventLoop()
  let got: int[] = []
  progress := onMain((n: int): none => { got.push(n); if n == 3 { _ := hold.release() } })
  _ := async { for n of 1..3 { Thread.sleep(Duration.ofMillis(2L)); progress.post(n) } }
  runMainEventLoop()
  Assert.equal("${got}", "[1, 2, 3]")
}

export function testTheLoopWaitsForCompletions(): none {
  let result = 0
  work := async { Thread.sleep(Duration.ofMillis(5L)) yield 7 }
  work.onComplete((value) => { result = value! })
  Assert.equal(drainMainEventLoop(), 0)
  runMainEventLoop()
  Assert.equal(result, 7)
}

export function testWhatAHandlerPostsWaitsForTheNextDrain(): none {
  handlers: MainHandler<int>[] := []
  let count = 0
  handlers.push(onMain((n: int): none => { count += 1; if n > 0 { handlers[0].post(n - 1) } }))
  handlers[0].post(2)
  Assert.equal(drainMainEventLoop(), 1)
  Assert.equal(drainMainEventLoop(), 1)
  Assert.equal(drainMainEventLoop(), 1)
  Assert.equal(drainMainEventLoop(), 0)
  Assert.equal(count, 3)
  // The function refers to the handlers, and they to it.
  _ := handlers.pop()
}
