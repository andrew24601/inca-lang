import { Assert } from "std/assert"
import {
    E,
    PI,
    TAU,
    abs,
    acos,
    approxEqual,
    asin,
    atan,
    atan2,
    cbrt,
    ceil,
    clamp,
    copysign,
    cos,
    degrees,
    exp,
    expm1,
    fmod,
    floor,
    hypot,
    isnan,
    isfinite,
    isinf,
    lerp,
    log,
    log1p,
    log2,
    log10,
    max,
    min,
    mod,
    pow,
    radians,
    round,
    sin,
    sqrt,
    tan,
    trunc,
    wrapRadians,
} from "std/math"

export function testConstants(): none {
    Assert.isTrue(approxEqual(TAU, PI * 2.0))
    Assert.isTrue(approxEqual(E, exp(1.0)))
}

export function testIntegerAndFloatAbs(): none {
    Assert.equal(abs(-7), 7)
    Assert.isTrue(approxEqual(abs(-3.25), 3.25))
}

export function testClampMinAndMax(): none {
    Assert.equal(min(4, 9), 4)
    Assert.equal(max(4, 9), 9)
    Assert.equal(clamp(15, 0, 10), 10)
    Assert.equal(clamp(-3, 0, 10), 0)
    Assert.equal(clamp(0, 0, 10), 0)
    Assert.equal(clamp(10, 0, 10), 10)
    Assert.equal(clamp(15L, 0L, 10L), 10L)
    Assert.isTrue(approxEqual(clamp(1.5f, 0.0f, 1.0f), 1.0f))
}

export function testClampRejectsReversedBounds(): none {
    result := catchPanic(=> clamp(5, 10, 0))
    case result {
        _: Success -> Assert.fail("expected clamp to reject reversed bounds")
        f: Failure -> Assert.stringContains(f.error, "lower bound")
    }
}

export function testTrigAndRoots(): none {
    Assert.isTrue(approxEqual(cos(0.0), 1.0))
    Assert.isTrue(approxEqual(sin(PI / 2.0), 1.0))
    Assert.isTrue(approxEqual(sqrt(9.0), 3.0))
    Assert.isTrue(approxEqual(pow(3.0, 2.0), 9.0))
    Assert.isTrue(approxEqual(cbrt(27.0), 3.0))
}

export function testTrigComplementsAndInverses(): none {
    Assert.isTrue(approxEqual(tan(PI / 4.0), 1.0))
    Assert.isTrue(approxEqual(asin(1.0), PI / 2.0))
    Assert.isTrue(approxEqual(acos(0.0), PI / 2.0))
    Assert.isTrue(approxEqual(atan(1.0), PI / 4.0))
    Assert.isTrue(approxEqual(atan2(1.0, -1.0), 3.0 * PI / 4.0))
}

export function testAngleHelpers(): none {
    sixty := radians(60.0)
    Assert.isTrue(approxEqual(degrees(sixty), 60.0))
    Assert.isTrue(approxEqual(wrapRadians(3.5), -2.783185307179586))
    Assert.isTrue(approxEqual(wrapRadians(PI), -PI))
    Assert.isTrue(approxEqual(wrapRadians(-PI), -PI))
}

export function testConvenienceHelpers(): none {
    Assert.isTrue(approxEqual(lerp(10.0, 20.0, 0.25), 12.5))
    Assert.isTrue(approxEqual(floor(3.9), 3.0))
    Assert.isTrue(approxEqual(ceil(3.1), 4.0))
    Assert.isTrue(approxEqual(round(3.6), 4.0))
    Assert.isTrue(approxEqual(trunc(3.9), 3.0))
    Assert.isTrue(approxEqual(trunc(-3.9), -3.0))
}

export function testLogsAndStableExponentials(): none {
    Assert.isTrue(approxEqual(log10(1000.0), 3.0))
    Assert.isTrue(approxEqual(log1p(0.00000001), log(1.00000001), 0.000000000001))
    Assert.isTrue(approxEqual(expm1(0.00000001), exp(0.00000001) - 1.0, 0.000000000001))
}

export function testCopySign(): none {
    Assert.isTrue(approxEqual(copysign(2.0, -0.0), -2.0))
    Assert.isTrue(approxEqual(copysign(-2.0, 1.0), 2.0))
}

export function testNewFunctionsPreserveFloat(): none {
    Assert.isTrue(approxEqual(cbrt(27.0f), 3.0f))
    Assert.isTrue(approxEqual(trunc(-3.9f), -3.0f))
    Assert.isTrue(approxEqual(copysign(2.0f, -1.0f), -2.0f))
    Assert.isTrue(approxEqual(log1p(1.0f), log(2.0f)))
    Assert.isTrue(approxEqual(expm1(1.0f), exp(1.0f) - 1.0f))
}

export function testFmodAndMod(): none {
    Assert.isTrue(approxEqual(fmod(-5.5, 2.0), -1.5))
    Assert.isTrue(approxEqual(mod(-5.5, 2.0), 0.5))
    Assert.isTrue(approxEqual(mod(5.5, 2.0), 1.5))
}

export function testModRejectsInvalidDivisors(): none {
    zeroResult := catchPanic(=> mod(1.0, 0.0))
    case zeroResult {
        _: Success -> Assert.fail("expected mod to reject zero divisor")
        f: Failure -> Assert.stringContains(f.error, "divisor")
    }

    negativeResult := catchPanic(=> mod(1.0, -2.0))
    case negativeResult {
        _: Success -> Assert.fail("expected mod to reject negative divisor")
        f: Failure -> Assert.stringContains(f.error, "divisor")
    }
}

export function testApproxEqualContract(): none {
    Assert.isTrue(approxEqual(1.0, 1.000001))
    Assert.isFalse(approxEqual(1.0, 1.000002))

    infinity := 1.0 / 0.0
    Assert.isTrue(approxEqual(infinity, infinity))
    Assert.isFalse(approxEqual(infinity, -infinity))

    result := catchPanic(=> approxEqual(1.0, 1.0, -0.1))
    case result {
        _: Success -> Assert.fail("expected approxEqual to reject negative tolerance")
        f: Failure -> Assert.stringContains(f.error, "tolerance")
    }
}

export function testHypotBasic(): none {
    Assert.isTrue(approxEqual(hypot(3.0, 4.0), 5.0))
}

export function testHypotFloat(): none {
    Assert.isTrue(approxEqual(hypot(3.0f, 4.0f), 5.0f))
}

export function testHypotZero(): none {
    Assert.isTrue(approxEqual(hypot(0.0, 0.0), 0.0))
}

export function testHypotSymmetric(): none {
    Assert.isTrue(approxEqual(hypot(3.0, 4.0), hypot(4.0, 3.0)))
}

export function testLog2PowersOfTwo(): none {
    Assert.isTrue(approxEqual(log2(1.0), 0.0))
    Assert.isTrue(approxEqual(log2(2.0), 1.0))
    Assert.isTrue(approxEqual(log2(8.0), 3.0))
    Assert.isTrue(approxEqual(log2(1024.0), 10.0))
}

export function testLog2Float(): none {
    Assert.isTrue(approxEqual(log2(8.0f), 3.0f))
}

export function testIsnanWithNan(): none {
    Assert.isTrue(isnan(0.0 / 0.0))
}

export function testIsnanWithNanFloat(): none {
    Assert.isTrue(isnan(0.0f / 0.0f))
}

export function testIsnanWithNormal(): none {
    Assert.isFalse(isnan(1.0))
    Assert.isFalse(isnan(-1.0))
    Assert.isFalse(isnan(0.0))
}

export function testIsnanSqrtNegative(): none {
    Assert.isTrue(isnan(sqrt(-1.0)))
}

export function testIsnanLogNegative(): none {
    Assert.isTrue(isnan(log(-1.0)))
}

export function testIsinfWithInf(): none {
    Assert.isTrue(isinf(1.0 / 0.0))
    Assert.isTrue(isinf(-1.0 / 0.0))
}

export function testIsinfWithInfFloat(): none {
    Assert.isTrue(isinf(1.0f / 0.0f))
}

export function testIsinfWithNormal(): none {
    Assert.isFalse(isinf(1.0))
    Assert.isFalse(isinf(0.0))
}

export function testIsinfWithNan(): none {
    Assert.isFalse(isinf(0.0 / 0.0))
}

export function testIsfiniteWithNormal(): none {
    Assert.isTrue(isfinite(1.0))
    Assert.isTrue(isfinite(-1.0))
    Assert.isTrue(isfinite(0.0))
}

export function testIsfiniteWithInf(): none {
    Assert.isFalse(isfinite(1.0 / 0.0))
    Assert.isFalse(isfinite(-1.0 / 0.0))
}

export function testIsfiniteWithNan(): none {
    Assert.isFalse(isfinite(0.0 / 0.0))
}

export function testIsfiniteFloat(): none {
    Assert.isTrue(isfinite(1.0f))
    Assert.isFalse(isfinite(1.0f / 0.0f))
}

export function testMutualExclusion(): none {
    let nan = 0.0 / 0.0
    let inf = 1.0 / 0.0
    let normal = 1.0

    // exactly one of these should be true for any value
    Assert.isTrue(isnan(nan) && !isinf(nan) && !isfinite(nan))
    Assert.isTrue(!isnan(inf) && isinf(inf) && !isfinite(inf))
    Assert.isTrue(!isnan(normal) && !isinf(normal) && isfinite(normal))
}
