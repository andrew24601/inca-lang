import { Assert } from "std/assert"
import {
  StringBuilder,
  formatByteRadix,
  formatIntRadix,
  formatLongRadix,
  join,
  splitLines,
} from "std/string"

export function testStringBuilderAppendsAndDrains(): none {
  builder := StringBuilder()
  Assert.equal(builder.length(), 0)

  builder.reserve(64)
  builder.append("large")
  builder.append("-")
  builder.appendLine("header")
  builder.appendLine()

  Assert.equal(builder.length(), 14)
  Assert.equal(builder.drainToString(), "large-header\n\n")
  Assert.equal(builder.length(), 0)
  Assert.equal(builder.drainToString(), "")
}

export function testStringBuilderCanBeClearedAndReused(): none {
  builder := StringBuilder()
  builder.append("discarded")
  builder.clear()
  Assert.equal(builder.length(), 0)

  builder.append("kept")
  Assert.equal(builder.drainToString(), "kept")
}

export function testJoinHandlesEmptySingleAndMultipleValues(): none {
  Assert.equal(join([]), "")
  Assert.equal(join(["one"], ", "), "one")
  Assert.equal(join(["one", "two", "three"], ", "), "one, two, three")
  Assert.equal(join(["a", "b", "c"]), "abc")
}

export function testJoinPreservesEmptyValues(): none {
  Assert.equal(join(["", "middle", ""], "|"), "|middle|")
  Assert.equal(join(["", ""], ""), "")
}

export function testSplitLinesRecognizesCommonLineEndings(): none {
  Assert.arrayEqual(splitLines("alpha\nbeta\r\ngamma\rdelta"), ["alpha", "beta", "gamma", "delta"])
}

export function testSplitLinesHandlesEmptyAndTerminatedInput(): none {
  Assert.arrayEqual(splitLines(""), [])
  Assert.arrayEqual(splitLines("alpha\n"), ["alpha"])
  Assert.arrayEqual(splitLines("alpha\n\nbeta\n"), ["alpha", "", "beta"])
  Assert.arrayEqual(splitLines("\n"), [""])
}

export function testFormatsIntegersInCommonRadices(): none {
  Assert.equal(formatByteRadix(byte(255), 16), "ff")
  Assert.equal(formatIntRadix(-10, 2), "-1010")
  Assert.equal(formatIntRadix(35, 36), "z")
  Assert.equal(formatLongRadix(255L, 10), "255")
  Assert.equal(formatLongRadix(0L, 2), "0")
}

export function testFormatsIntegerBounds(): none {
  Assert.equal(formatIntRadix(-2147483648, 10), "-2147483648")
  Assert.equal(formatLongRadix(9223372036854775807L, 16), "7fffffffffffffff")
  Assert.equal(formatLongRadix(-9223372036854775807L - 1L, 10), "-9223372036854775808")
}

export function testRadixFormattersRejectInvalidRadices(): none {
  belowRange := catchPanic(=> formatIntRadix(10, 1))
  case belowRange {
    _: Success -> Assert.fail("expected radix below 2 to panic")
    failure: Failure -> Assert.stringContains(failure.error, "between 2 and 36")
  }

  aboveRange := catchPanic(=> formatLongRadix(10L, 37))
  case aboveRange {
    _: Success -> Assert.fail("expected radix above 36 to panic")
    failure: Failure -> Assert.stringContains(failure.error, "between 2 and 36")
  }
}
