import { Assert } from "std/assert"
import { random, randomInt } from "std/random"

export function testRandomReturnsUnitDouble(): none {
    for attempt of 0..<64 {
        value := random()
        Assert.isTrue(value >= 0.0)
        Assert.isTrue(value < 1.0)
    }
}

export function testRandomIntWithIntUsesZeroBasedExclusiveRange(): none {
    for attempt of 0..<32 {
        Assert.equal(randomInt(1), 0)
    }
}

export function testRandomIntWithExclusiveRangeStaysWithinBounds(): none {
    for attempt of 0..<64 {
        value := randomInt(1..<7)
        Assert.isTrue(value >= 1)
        Assert.isTrue(value < 7)
    }
}

export function testRandomIntWithInclusiveRangeStaysWithinBounds(): none {
    for attempt of 0..<64 {
        value := randomInt(1..6)
        Assert.isTrue(value >= 1)
        Assert.isTrue(value <= 6)
    }
}

export function testRandomIntSupportsNegativeRanges(): none {
    for attempt of 0..<64 {
        value := randomInt(-5..<5)
        Assert.isTrue(value >= -5)
        Assert.isTrue(value < 5)
    }
}

export function testRandomIntInclusiveSingleValueRange(): none {
    Assert.equal(randomInt(4..4), 4)
}

export function testRandomIntCanProduceMultipleValues(): none {
    first := randomInt(0..<10)
    let foundDifferent = false

    for attempt of 0..<128 {
        if randomInt(0..<10) != first {
            foundDifferent = true
        }
    }

    Assert.isTrue(foundDifferent)
}
