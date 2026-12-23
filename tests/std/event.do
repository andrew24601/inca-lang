import { Assert } from "std/assert"
import { Duration, Thread } from "std/time"

import {
  Timer,
  drainMainEventLoop,
  retainMainEventLoop,
  runMainEventLoop,
  setInterval,
  setTimeout,
} from "std/event"

export function testDrainMainEventLoopReturnsZeroWhenNoWorkIsReady(): none {
  Assert.equal(drainMainEventLoop(), 0)
}

export function testMainEventLoopHoldKeepsLoopRunningUntilReleased(): none {
  hold := retainMainEventLoop()
  let fired = false
  timer := setTimeout{
    delay: Duration.ofMillis(5L),
    handler: (): none => {
      fired = true
      hold.release()
    },
    keepsAlive: false,
  }

  runMainEventLoop()

  Assert.isTrue(fired)
  Assert.isFalse(timer.cancel())
}

export function testMainEventLoopHoldReleasesOnlyOnce(): none {
  hold := retainMainEventLoop()

  Assert.isTrue(hold.release())
  Assert.isFalse(hold.release())
  runMainEventLoop()
}

export function testTimeoutFiresOnce(): none {
  let fired = 0
  timer := setTimeout{
    delay: Duration.ofMillis(1L),
    handler: (): none => {
      fired = fired + 1
    },
  }

  runMainEventLoop()

  Assert.equal(fired, 1)
  Assert.isFalse(timer.cancel())
}

export function testZeroDelayTimeoutRunsOnNextDrain(): none {
  let fired = false
  timer := setTimeout{
    delay: Duration.ZERO,
    handler: (): none => {
      fired = true
    },
  }

  Assert.isFalse(fired)
  runMainEventLoop()
  Assert.isTrue(fired)
  Assert.isFalse(timer.cancel())
}

export function testCancelBeforeTimeoutFiresPreventsCallback(): none {
  let fired = false
  timer := setTimeout{
    delay: Duration.ofMillis(50L),
    handler: (): none => {
      fired = true
    },
  }

  Assert.isTrue(timer.cancel())
  runMainEventLoop()

  Assert.isFalse(fired)
}

export function testRepeatedCancelReportsOnlyFirstCancellation(): none {
  timer := setTimeout{
    delay: Duration.ofMillis(50L),
    handler: (): none => {},
  }

  Assert.isTrue(timer.cancel())
  Assert.isFalse(timer.cancel())
  runMainEventLoop()
}

export function testCancelAfterTimeoutFiredReturnsFalse(): none {
  let fired = false
  timer := setTimeout{
    delay: Duration.ZERO,
    handler: (): none => {
      fired = true
    },
  }

  runMainEventLoop()

  Assert.isTrue(fired)
  Assert.isFalse(timer.cancel())
}

export function testIntervalFiresRepeatedlyAndCancelsItself(): none {
  let fired = 0
  let timers: Timer[] = []

  timer := setInterval{
    interval: Duration.ofMillis(1L),
    handler: (): none => {
      fired = fired + 1
      if fired == 3 {
        Assert.isTrue(timers[0].cancel())
      }
    },
  }
  timers.push(timer)

  runMainEventLoop()

  Assert.equal(fired, 3)
  Assert.isFalse(timer.cancel())
}

// ---- Not among doof's tests ----

function after(millis: long, handler: (): none, keepsAlive: bool = true): Timer =>
  setTimeout(Duration.ofMillis(millis), handler, keepsAlive)

export function testTimersRunInTheOrderOfTheirTimes(): none {
  let order: string[] = []
  _ := after(60L, (): none => order.push("c"))
  _ := after(20L, (): none => order.push("a"))
  _ := after(40L, (): none => order.push("b"))
  runMainEventLoop()
  Assert.equal("${order}", "[a, b, c]")
}

export function testTimersFromAHandlerWaitForTheNextTurn(): none {
  let order: string[] = []
  _ := after(0L, (): none => {
    order.push("first")
    _ := after(0L, (): none => order.push("third"))
  })
  _ := after(0L, (): none => order.push("second"))
  while order.length < 2 { _ := drainMainEventLoop() }
  Assert.equal("${order}", "[first, second]")
  runMainEventLoop()
  Assert.equal("${order}", "[first, second, third]")
}

export function testAPassiveTimerDoesNotKeepTheLoopRunning(): none {
  let fired = false
  timer := after(5000L, (): none => { fired = true }, false)
  runMainEventLoop()
  Assert.isFalse(fired)
  Assert.isTrue(timer.cancel())
}

export function testADroppedHoldLetsTheLoopReturn(): none {
  let holds = [retainMainEventLoop()]
  _ := after(1L, (): none => { holds = [] })
  runMainEventLoop()
  Assert.equal(holds.length, 0)
}

export function testAnIntervalWaitsForItsHandler(): none {
  let ticks = 0
  timers: Timer[] := []
  timers.push(setInterval(Duration.ofMillis(1L), (): none => {
    ticks += 1
    Thread.sleep(Duration.ofMillis(5L))
    // The time that passed does not make up for missed ticks.
    Assert.equal(drainMainEventLoop(), 0)
    if ticks == 3 { Assert.isTrue(timers[0].cancel()) }
  }))
  runMainEventLoop()
  Assert.equal(ticks, 3)
}
