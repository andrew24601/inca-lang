import { Assert } from "std/assert"
import { approxEqual } from "std/math"

import { InputAxis, InputStick } from "std/game"

function assertApprox(actual: double, expected: double): none {
  Assert.isTrue(approxEqual(actual, expected))
}

class TestAxisSource {
  let value: double = 0.0

  axis(): InputAxis {
    return InputAxis.source((): double => value)
  }
}

class TestStickSource {
  let x: double = 0.0
  let y: double = 0.0

  stick(): InputStick {
    return InputStick.source((): double => x, (): double => y)
  }
}

export function testInputAxisReadsCurrentValue(): none {
  source := TestAxisSource {}
  axis := source.axis()

  assertApprox(axis.value(), 0.0)
  source.value = 0.5
  assertApprox(axis.value(), 0.5)
}

export function testInputAxisDeadzoneScalesOutsideDeadzone(): none {
  source := TestAxisSource { value: 0.1 }
  axis := source.axis().withDeadzone(0.2)

  assertApprox(axis.value(), 0.0)
  source.value = 0.6
  assertApprox(axis.value(), 0.5)
  source.value = -0.6
  assertApprox(axis.value(), -0.5)
}

export function testInputAxisInvertsAndClamps(): none {
  source := TestAxisSource { value: 0.75 }

  assertApprox(source.axis().inverted().value(), -0.75)
  assertApprox(source.axis().clamped(-0.5, 0.5).value(), 0.5)
}

export function testInputStickReadsLengthAndInvertsY(): none {
  source := TestStickSource { x: 0.3, y: -0.4 }
  stick := source.stick()

  assertApprox(stick.x(), 0.3)
  assertApprox(stick.y(), -0.4)
  assertApprox(stick.length(), 0.5)
  assertApprox(stick.invertedY().y(), 0.4)
}

export function testInputStickDeadzoneUsesRadialLength(): none {
  source := TestStickSource { x: 0.3, y: 0.4 }
  stick := source.stick().withDeadzone(0.2)

  assertApprox(stick.length(), 0.375)

  source.x = 0.06
  source.y = 0.08
  assertApprox(stick.x(), 0.0)
  assertApprox(stick.y(), 0.0)
}
