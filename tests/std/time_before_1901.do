// Not one of doof's tests: there, macOS gives these dates an instant in 1970.
import { Assert } from "std/assert"
import { DateTime, TimeZone } from "std/time"

export function testZonesBeforeTheirFirstRule(): none {
    // Local mean time, 4 hours, 56 minutes and 2 seconds behind.
    zone := TimeZone.lookup("America/New_York")!
    local := DateTime.parse("1761-09-30T07:08:33")!
    instant := local.toInstant(zone)
    Assert.equal(instant.toISOString(), "1761-09-30T12:04:35Z")
    Assert.equal(zone.offsetSecondsAt(instant), -17762)
    Assert.equal(instant.toZonedDateTime(zone).toDateTime().toISOString(), "1761-09-30T07:08:33")
}

export function testTheSecondBeforeTheEpoch(): none {
    zone := TimeZone.lookup("Asia/Kathmandu")!
    Assert.equal(DateTime.parse("1970-01-01T05:29:59")!.toInstant(zone).toEpochSeconds(), -1L)
}
