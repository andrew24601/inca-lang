import { Assert } from "std/assert"
import {
  RandomSource,
  ScriptedRandom,
  SecureRandom,
  SeededRandom,
  chance,
  pick,
  rollDice,
  rollDie,
  shuffle,
} from "std/random"

export function testSeededRandomMatchesSplitMix64ReferenceOutput(): none {
  rng := SeededRandom.seeded(0L)
  Assert.equal(rng.nextLong(), -2152535657050944081L) // 0xe220a8397b1dcdaf
  Assert.equal(rng.nextLong(), 7960286522194355700L)  // 0x6e789e6aa1b965f4
  Assert.equal(rng.nextLong(), 487617019471545679L)   // 0x06c45d188009454f
}

export function testSeededDiceArePinnedForASeed(): none {
  rng := SeededRandom.seeded(42L)
  rolls: int[] := []
  for i of 0..<5 {
    rolls.push(rollDie(rng))
  }
  Assert.mutableArrayEqual(rolls, [1, 6, 2, 6, 1])
}

export function testSameSeedGivesSameSequence(): none {
  a := SeededRandom.seeded(12345L)
  b := SeededRandom.seeded(12345L)
  for i of 0..<100 {
    Assert.equal(a.nextInt(1000), b.nextInt(1000))
  }
}

export function testSavedStateResumesTheSequence(): none {
  rng := SeededRandom.seeded(7L)
  rng.nextLong()
  saved := rng.state
  expected := rng.nextLong()
  Assert.equal(SeededRandom { state: saved }.nextLong(), expected)
}

export function testNextIntAndNextDoubleStayInRange(): none {
  rng := SeededRandom.seeded(-99L)
  seen: bool[] := [false, false, false, false, false, false]
  for i of 0..<600 {
    face := rollDie(rng)
    Assert.isTrue(face >= 1 && face <= 6)
    seen[face - 1] = true
    unit := rng.nextDouble()
    Assert.isTrue(unit >= 0.0 && unit < 1.0)
  }
  Assert.mutableArrayEqual(seen, [true, true, true, true, true, true])
  Assert.equal(rng.nextInt(1), 0)
}

export function testSplitGivesAnIndependentStream(): none {
  rng := SeededRandom.seeded(5L)
  child := rng.split()
  Assert.notEqual(child.nextLong(), rng.nextLong())
}

export function testScriptedValuesComeBackInOrder(): none {
  script := ScriptedRandom.values([2, 0, 4])
  Assert.equal(script.nextInt(3), 2)
  Assert.equal(script.nextInt(1), 0)
  Assert.equal(script.remaining(), 1)
  Assert.equal(script.nextInt(10), 4)
  Assert.equal(script.remaining(), 0)
}

export function testScriptedRollsAreDieFaces(): none {
  dice := ScriptedRandom.rolls([6, 1])
  Assert.equal(rollDie(dice), 6)
  Assert.equal(rollDie(dice), 1)
  dice.queue([3, 4])
  Assert.equal(rollDice(dice, 2), 7)
}

export function testScriptFallsBackWhenUsedUp(): none {
  dice := ScriptedRandom.rolls([6], SeededRandom.seeded(42L))
  Assert.equal(rollDie(dice), 6)
  Assert.equal(rollDie(dice), 1) // first d6 of seed 42
}

export function testShuffleIsAPermutationAndReproducible(): none {
  let a = [1, 2, 3, 4, 5, 6, 7, 8]
  let b = [1, 2, 3, 4, 5, 6, 7, 8]
  shuffle(a, SeededRandom.seeded(3L))
  shuffle(b, SeededRandom.seeded(3L))
  Assert.mutableArrayEqual(a, b.cloneReadonly())
  let sorted = a.cloneMutable()
  sorted.sort((x: int, y: int): int => x - y)
  Assert.mutableArrayEqual(sorted, [1, 2, 3, 4, 5, 6, 7, 8])
}

export function testScriptedShuffleIsExact(): none {
  // Fisher–Yates from the end: swap 2 with index 0, then 1 with index 1.
  let items = ["a", "b", "c"]
  shuffle(items, ScriptedRandom.values([0, 1]))
  Assert.mutableArrayEqual(items, ["c", "b", "a"])
}

export function testPickAndChance(): none {
  Assert.equal(pick(["x", "y", "z"], ScriptedRandom.values([1])), "y")
  Assert.isTrue(chance(ScriptedRandom.values([0]), 1, 6))
  Assert.isFalse(chance(ScriptedRandom.values([1]), 1, 6))
}

export function testSecureRandomIsASource(): none {
  source: RandomSource := SecureRandom {}
  for i of 0..<64 {
    face := rollDie(source, 20)
    Assert.isTrue(face >= 1 && face <= 20)
  }
}
