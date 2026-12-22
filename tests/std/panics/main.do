// Each of these must end the program with its message. Without an argument it
// prints how many there are; with one it runs that case.
import { Assert } from "std/assert"
import { BlobBuilder, BlobReader } from "std/blob"
import { setInterval, setTimeout } from "std/event"
import { approxEqual, clamp, mod } from "std/math"
import { ScriptedRandom, SeededRandom, pick, randomInt } from "std/random"
import { formatFixed, formatIntRadix, formatLongRadix, zeroPad } from "std/string"
import { parseInt } from "std/parse"
import { Duration } from "std/time"

class Case {
  message: string
  run: (): none
}

function reader(): BlobReader => BlobReader([1, 2, 3])

function main(args: string[]): int {
  array: int[] := [1, 9, 3]
  set: Set<int> := [1, 4]
  map: Map<string, int> := { "one": 1, "two": 9 }
  otherMap: Map<string, int> := { "one": 1, "two": 2 }
  cases: Case[] := [
    Case { message: "array result: expected arrays to be equal at index 1", run: => Assert.mutableArrayEqual(array, [1, 2, 3], "array result") },
    Case { message: "expected sets to contain equal values", run: => Assert.mutableSetEqual(set, [1, 2]) },
    Case { message: "expected maps to contain equal entries", run: => Assert.mutableMapEqual(map, otherMap.cloneReadonly()) },
    Case { message: "setTimeout delay must not be negative", run: => { _ := setTimeout(Duration.ofMillis(-1L), (): none => { }) } },
    Case { message: "setInterval interval must be positive", run: => { _ := setInterval(Duration.ZERO, (): none => { }) } },
    Case { message: "main:30", run: => Assert.fail("expected failure") },
    Case { message: "expected failure", run: => Assert.fail("expected failure") },
    Case { message: "lower bound", run: => { _ := clamp(5, 10, 0) } },
    Case { message: "divisor", run: => { _ := mod(1.0, 0.0) } },
    Case { message: "divisor", run: => { _ := mod(1.0, -2.0) } },
    Case { message: "tolerance", run: => { _ := approxEqual(1.0, 1.0, -0.1) } },
    Case { message: "between 0 and 9", run: => { _ := formatFixed(1.0, 10) } },
    Case { message: "between 0 and 9", run: => { _ := formatFixed(1.0, -1) } },
    Case { message: "must not be negative", run: => { _ := zeroPad(1, -1) } },
    Case { message: "between 2 and 36", run: => { _ := formatIntRadix(10, 1) } },
    Case { message: "between 2 and 36", run: => { _ := formatLongRadix(10L, 37) } },
    Case { message: "blob builder size must not be negative", run: => { _ := BlobBuilder(-1L) } },
    Case { message: "blob position must not be negative", run: => BlobBuilder().setPosition(-1L) },
    Case { message: "blob alignment width must be positive", run: => BlobBuilder().align(0L) },
    Case { message: "blob writeShort value is outside the supported range", run: => BlobBuilder().writeShort(32768) },
    Case { message: "blob writeSignedByte value is outside the supported range", run: => BlobBuilder().writeSignedByte(-129) },
    Case { message: "blob writeUnsignedInt value is outside the supported range", run: => BlobBuilder().writeUnsignedInt(4294967296L) },
    Case { message: "blob readInt would read beyond the end of the blob at position 0 (need 4 bytes, length 3)", run: => { _ := reader().readInt() } },
    Case { message: "is outside the blob bounds", run: => reader().setPosition(4L) },
    Case { message: "length must not be negative", run: => { _ := reader().readBytes(-1L) } },
    Case { message: "a random bound must be at least 1, got 0", run: => { _ := SeededRandom.seeded(1L).nextInt(0) } },
    Case { message: "ScriptedRandom ran out after 1 scripted values", run: => { s := ScriptedRandom.values([0]); _ := s.nextInt(2); _ := s.nextInt(2) } },
    Case { message: "ScriptedRandom roll 7 is not a face of a d6", run: => { _ := ScriptedRandom.rolls([7]).nextInt(6) } },
    Case { message: "randomInt range must contain at least one value", run: => { _ := randomInt(0) } },
    Case { message: "pick needs at least one item", run: => { none_: readonly int[] := []; _ := pick(none_, SeededRandom.seeded(1L)) } },
  ]
  if args.length == 0 { println(cases.length); return 0 }
  chosen := cases[parseInt(args[0])!]
  println(chosen.message)
  chosen.run()
  return 0
}
