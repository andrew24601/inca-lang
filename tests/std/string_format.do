import { Assert } from "std/assert"
import {
  formatFixed,
  formatGrouped,
  formatPercent,
  ordinal,
  plural,
  pluralWord,
  signed,
  zeroPad,
} from "std/string"

export function testPluralCountsRegularAndIrregularWords(): none {
  Assert.equal(plural(1, "card"), "1 card")
  Assert.equal(plural(0, "card"), "0 cards")
  Assert.equal(plural(3, "card"), "3 cards")
  Assert.equal(plural(-1, "point"), "-1 point")
  Assert.equal(plural(2, "die", "dice"), "2 dice")
  Assert.equal(plural(1, "die", "dice"), "1 die")
  Assert.equal(plural(5000000000L, "byte"), "5000000000 bytes")
}

export function testPluralWordOmitsTheCount(): none {
  Assert.equal(pluralWord(1, "book"), "book")
  Assert.equal(pluralWord(4, "book"), "books")
  Assert.equal(pluralWord(4, "mouse", "mice"), "mice")
}

export function testSignedAlwaysShowsTheSign(): none {
  Assert.equal(signed(3), "+3")
  Assert.equal(signed(0), "+0")
  Assert.equal(signed(-2), "-2")
  Assert.equal(signed(9223372036854775807L), "+9223372036854775807")
}

export function testZeroPadKeepsSignInFront(): none {
  Assert.equal(zeroPad(7, 2), "07")
  Assert.equal(zeroPad(123, 2), "123")
  Assert.equal(zeroPad(0, 3), "000")
  Assert.equal(zeroPad(-7, 3), "-007")
  Assert.equal(zeroPad(5, 0), "5")
  Assert.equal(zeroPad(-9223372036854775807L - 1L, 1), "-9223372036854775808")
}

export function testFormatGroupedInsertsSeparators(): none {
  Assert.equal(formatGrouped(0), "0")
  Assert.equal(formatGrouped(999), "999")
  Assert.equal(formatGrouped(1000), "1,000")
  Assert.equal(formatGrouped(1234567), "1,234,567")
  Assert.equal(formatGrouped(-12000), "-12,000")
  Assert.equal(formatGrouped(-123), "-123")
  Assert.equal(formatGrouped(1234567, "."), "1.234.567")
  Assert.equal(formatGrouped(-9223372036854775807L - 1L), "-9,223,372,036,854,775,808")
}

export function testOrdinalHandlesTeensAndNegatives(): none {
  Assert.equal(ordinal(1), "1st")
  Assert.equal(ordinal(2), "2nd")
  Assert.equal(ordinal(3), "3rd")
  Assert.equal(ordinal(4), "4th")
  Assert.equal(ordinal(0), "0th")
  Assert.equal(ordinal(11), "11th")
  Assert.equal(ordinal(12), "12th")
  Assert.equal(ordinal(13), "13th")
  Assert.equal(ordinal(21), "21st")
  Assert.equal(ordinal(112), "112th")
  Assert.equal(ordinal(-1), "-1st")
  Assert.equal(ordinal(-11), "-11th")
}

export function testFormatFixedRoundsHalfAwayFromZero(): none {
  Assert.equal(formatFixed(3.14159, 2), "3.14")
  Assert.equal(formatFixed(2.5, 0), "3")
  Assert.equal(formatFixed(-2.5, 0), "-3")
  Assert.equal(formatFixed(0.125, 2), "0.13")
  Assert.equal(formatFixed(1.0, 3), "1.000")
  Assert.equal(formatFixed(0.05, 1), "0.1")
  Assert.equal(formatFixed(-0.001, 2), "0.00")
  Assert.equal(formatFixed(-0.0, 1), "0.0")
  Assert.equal(formatFixed(-12.345678, 4), "-12.3457")
  Assert.equal(formatFixed(0.000000001, 9), "0.000000001")
}

export function testFormatFixedHandlesNonFiniteAndHugeValues(): none {
  Assert.equal(formatFixed(0.0 / 0.0, 2), "nan")
  Assert.equal(formatFixed(1.0 / 0.0, 2), "inf")
  Assert.equal(formatFixed(-1.0 / 0.0, 2), "-inf")
  Assert.equal(formatFixed(1.0e20, 2), string(1.0e20))
  Assert.equal(formatFixed(123456789.0, 2), "123456789.00")
}

export function testFormatPercentScalesRatios(): none {
  Assert.equal(formatPercent(0.125), "13%")
  Assert.equal(formatPercent(0.125, 1), "12.5%")
  Assert.equal(formatPercent(1.0), "100%")
  Assert.equal(formatPercent(0.0), "0%")
}

export function testInvalidArgumentsPanicWithReasons(): none {
  case catchPanic(=> formatFixed(1.0, 10)) {
    _: Success -> Assert.fail("expected formatFixed to reject 10 decimals")
    f: Failure -> Assert.stringContains(f.error, "between 0 and 9")
  }
  case catchPanic(=> formatFixed(1.0, -1)) {
    _: Success -> Assert.fail("expected formatFixed to reject negative decimals")
    f: Failure -> Assert.stringContains(f.error, "between 0 and 9")
  }
  case catchPanic(=> zeroPad(1, -1)) {
    _: Success -> Assert.fail("expected zeroPad to reject a negative width")
    f: Failure -> Assert.stringContains(f.error, "must not be negative")
  }
}
