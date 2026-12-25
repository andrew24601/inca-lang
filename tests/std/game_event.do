// Timers inside a loop that the operating system owns, as std/game has, and
// in a game without a window. std/game brings the frameworks.
import { Assert } from "std/assert"
import { Timer, clearMainEventWakeHandler, drainMainEventLoop, setInterval, setMainEventWakeHandler, setTimeout } from "std/event"
import { GameApp, GameAppOptions, GameRenderMode, GameWindowMode, initGameApp } from "std/game"
import { Duration, Thread } from "std/time"

import function run(): bool from "main_loop.h" as main_loop_run
import function stop(): none from "main_loop.h" as main_loop_stop

export function testTheHostIsWokenForEachTimer(): none {
  let order: string[] = []
  let wakes = 0
  // This one is waiting before there is a host to wake. It leaves a busy
  // computer the time for two ticks.
  _ := setTimeout(Duration.ofMillis(300L), (): none => { order.push("late"); stop() })
  setMainEventWakeHandler((): none => { wakes += 1; _ := drainMainEventLoop() })
  timers: Timer[] := []
  timers.push(setInterval(Duration.ofMillis(3L), (): none => {
    order.push("tick")
    if order.length == 2 { _ := timers[0].cancel() }
  }))
  Assert.isTrue(run())
  clearMainEventWakeHandler()
  Assert.equal("${order}", "[tick, tick, late]")
  Assert.isTrue(wakes >= 3)
}

export function testACancelledTimerWakesNobody(): none {
  let wakes = 0
  setMainEventWakeHandler((): none => { wakes += 1; stop() })
  early := setTimeout(Duration.ofMillis(1L), (): none => { })
  late := setTimeout(Duration.ofMillis(10L), (): none => { })
  Assert.isTrue(early.cancel())
  Assert.isTrue(run())
  Assert.equal(wakes, 1)
  // Only the late one is ready, so it was not the early one that woke us.
  Assert.equal(drainMainEventLoop(), 1)
  Assert.isFalse(late.cancel())
  clearMainEventWakeHandler()
}

export function testAWindowlessGameRunsTimers(): none {
  app := initGameApp{
    title: "timers",
    renderMode: GameRenderMode.Requested,
    options: GameAppOptions { windowMode: GameWindowMode.Headless, windowWidth: 64, windowHeight: 64 },
  }
  let fired = false
  _ := setTimeout(Duration.ofMillis(1L), (): none => { fired = true })
  Thread.sleep(Duration.ofMillis(2L))
  Assert.isFalse(fired)
  app.step(1)!
  Assert.isTrue(fired)
}
