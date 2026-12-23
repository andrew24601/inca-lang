// A clock of the operating system can be a little ahead of the one that timers
// use. Doof has no such function to call, so this is only for Inca. std/game
// brings the frameworks.
import { Assert } from "std/assert"
import { clearMainEventWakeHandler, drainMainEventLoop, setMainEventWakeHandler, setTimeout } from "std/event"
import { GameWindowMode } from "std/game"
import { Duration } from "std/time"

import function run(): bool from "main_loop.h" as main_loop_run
import function stop(): none from "main_loop.h" as main_loop_stop
import function wakeAfter(nanos: long, wake: (): none): none from "early_wake.h" as inca_event_wake_after

export function testAHostWokenTooEarlyIsWokenAgain(): none {
  _ := GameWindowMode.Headless
  let counts: int[] = []
  drain := (): none => { counts.push(drainMainEventLoop()) }
  setMainEventWakeHandler(drain)
  _ := setTimeout(Duration.ofMillis(200L), (): none => { stop() })
  wakeAfter(0L, drain)
  Assert.isTrue(run())
  clearMainEventWakeHandler()
  Assert.equal(counts[0], 0)
  Assert.equal(counts[counts.length - 1], 1)
}
