// Awkward input for the standard packages.
import { BlobBuilder, BlobReader, Endian, TextEncoding, decodeUtf8 } from "std/blob"
import {
  parseBool, parseByte, parseByteRadix, parseDouble, parseFiniteDouble, parseFiniteFloat, parseFloat, parseInt, parseIntRadix, parseLong, parseLongRadix,
} from "std/parse"
import { basename, dirname, extension, isAbsolute, join, normalize, stem } from "std/path"
import { SeededRandom, rollDice, shuffle } from "std/random"
import { StringBuilder, formatFixed, formatIntRadix, formatLongRadix, zeroPad } from "std/string"
import { Date, DateTime, Duration, Instant, Time, TimeZone } from "std/time"
import { atan2, ceil, exp, floor, hypot, log, max, min, mod, pow, round, sin, sqrt, tan, trunc } from "std/math"

function numbers(): none {
  texts := [
    "", "0", "-0", "+0", "+", "-", "+-1", "00012", "127", "128", "255", "256", "-1", "2147483647", "2147483648", "-2147483648", "-2147483649",
    "9223372036854775807", "9223372036854775808", "-9223372036854775808", "-9223372036854775809", "99999999999999999999999", "99999999999999999999x",
    " 1", "1 ", "1_000", "1.5", "1e3", "-1e-3", "1e400", "-1e400", "1e-400", "1e39", "1e-46", "nan", "inf", "-infinity", "0x1p4", "0x", ".5", "5.", ".", "e5",
    "ff", "FF", "zz", "-7f", "1010", "true", "false", "True",
  ]
  for text of texts {
    println("${text}: ${parseBool(text)} ${parseByte(text)} ${parseInt(text)} ${parseLong(text)}")
    println("  ${parseDouble(text)} ${parseFloat(text)} ${parseFiniteDouble(text)} ${parseFiniteFloat(text)}")
    for radix of [1, 2, 8, 16, 36, 37] { println("  ${radix}: ${parseByteRadix(text, radix)} ${parseIntRadix(text, radix)} ${parseLongRadix(text, radix)}") }
  }
  for value of [0.0, 0.5, 1.5, 2.5, -0.5, -1.5, 1234567.891, 0.000123, 999999.9999999, -7.25] {
    println("${floor(value)} ${ceil(value)} ${round(value)} ${trunc(value)} ${mod(value, 3.0)} ${formatFixed(value, 0)} ${formatFixed(value, 3)} ${formatFixed(value, 9)}")
    println("${sin(value)} ${tan(value)} ${exp(value / 1000000.0)} ${sqrt(max(value, 0.0))} ${pow(value, 2.0)} ${atan2(value, 2.0)} ${hypot(value, 1.0)} ${log(min(value, 1.0) + 9.0)}")
  }
  for value of [0, 1, -1, 35, 36, 255, -256, 2147483647, -2147483647 - 1] {
    println("${formatIntRadix(value, 2)} ${formatIntRadix(value, 16)} ${formatLongRadix(long(value) * 4294967296L, 36)} ${zeroPad(long(value), 6)}")
  }
}

function paths(): none {
  parts := ["", ".", "..", "/", "a", "a/", "/a", "a//b", "../a", "a/../..", "a.txt", ".hidden", "x.tar.gz", "/a/./b/../c.d/", "é/ü.ö"]
  for part of parts {
    println("${part}: ${normalize(part)} ${dirname(part)} ${basename(part)} ${stem(part)} ${extension(part)} ${isAbsolute(part)}")
    for other of parts { println("  ${join([part, other])}") }
  }
}

readonly ENCODINGS: readonly TextEncoding[] = [
  .Utf8, .Utf16LE, .Utf16BE, .Latin1, .Windows1252, .CP437, .Ascii,
]

function bytes(): none {
  random := SeededRandom.seeded(42L)
  // Bytes at the edges of what UTF-8 allows turn up often.
  edges := [0, 65, 127, 128, 143, 144, 159, 160, 191, 192, 193, 194, 216, 220, 223, 224, 237, 239, 240, 244, 245, 255]
  for trial of 0..<600 {
    let builder = BlobBuilder()
    for _ of 0..<random.nextInt(9) { builder.writeByte(byte(if random.nextInt(3) == 0 then random.nextInt(256) else edges[random.nextInt(edges.length)])) }
    data := builder.build()
    let line = "${data}"
    for encoding of ENCODINGS {
      reader := BlobReader(data)
      strict := reader.readText(long(data.length), encoding)
      println("${encoding} ${strict.isSuccess()} ${reader.getPosition()}")
      reader.setPosition(0L)
      lossy := reader.readTextLossy(long(data.length), encoding)
      line += " ${lossy.length}"
      for back of ENCODINGS {
        writer := BlobBuilder()
        written := writer.writeText(lossy, back)
        again := writer.writeTextLossy(lossy, back)
        line += " ${written} ${again} ${writer.build()}"
      }
    }
    println(line)
    println("${decodeUtf8(data).isSuccess()}")
  }
  for endianness of [Endian.LittleEndian, Endian.BigEndian] {
    builder := BlobBuilder { size: 1L, endianness }
    builder.writeShort(-2); builder.writeUnsignedShort(65535); builder.writeInt(-123456); builder.align(8L)
    builder.writeUnsignedInt(4294967295L); builder.writeLong(-1234567890123L); builder.writeFloat(1.5f); builder.writeDouble(-2.25)
    builder.writeSignedByte(-128); builder.writeBool(true); builder.writeZeroes(3L); builder.writeString("héy"); builder.setPosition(1L); builder.writeByte(77)
    println("${builder.getPosition()} ${builder.length()}")
    data := builder.build()
    println("${data} ${builder.length()} ${builder.getPosition()}")
    reader := BlobReader { data, endianness }
    println("${reader.readShort()} ${reader.readUnsignedShort()} ${reader.readInt()} ${reader.findNextAny([104])} ${reader.findNextAny([200])}")
    reader.align(8L)
    println("${reader.readUnsignedInt()} ${reader.readLong()} ${reader.readFloat()} ${reader.readDouble()} ${reader.readSignedByte()} ${reader.readBool()}")
    reader.skip(3L)
    println("${reader.remaining()} ${reader.peekByte()} ${reader.readString(4L)}")
  }
}

function dates(): none {
  random := SeededRandom.seeded(7L)
  for _ of 0..<400 {
    date := Date.create(1 + random.nextInt(9999), 1 + random.nextInt(12), 1 + random.nextInt(28))!
    days := random.nextInt(800000) - 400000
    println("${date.toISOString()} ${date.dayOfWeek()} ${date.dayOfYear()} ${date.isLeapYear()} ${date.daysInMonth()} ${date.daysUntil(Date.MIN)}")
    println("  ${date.plusDays(days).toISOString()} ${date.plusMonths(random.nextInt(500) - 250).toISOString()} ${date.plusYears(random.nextInt(9) - 4).toISOString()}")
  }
  println(Date.create(2024, 2, 29)!.plusYears(1).toISOString())
  println(Date.create(2024, 1, 31)!.plusMonths(1).toISOString())
  zones := [TimeZone.UTC, TimeZone.lookup("America/New_York")!, TimeZone.lookup("Australia/Lord_Howe")!, TimeZone.lookup("Asia/Kathmandu")!]
  for _ of 0..<300 {
    // Between 1902 and 2038. Before that, doof gets zones wrong on macOS.
    instant := Instant.ofEpochNanos((random.nextLong() \ 4400000000L) * 1000000000L + long(random.nextInt(3)) * 120340000L)
    let line = "${instant.toISOString()} ${instant.toHttpDate()} ${instant.toEpochMillis()}"
    for zone of zones {
      zoned := instant.toZonedDateTime(zone)
      line += " ${zoned.toISOString()} ${zone.isDSTAt(instant)} ${zoned.toDateTime().toInstant(zone).toEpochSeconds()}"
    }
    println(line)
    time := Time.create(random.nextInt(24), random.nextInt(60), random.nextInt(60), random.nextInt(1000000000))!
    println("${time.toISOString()} ${time.plusNanos(random.nextLong() \ 4096L).toISOString()} ${instant.toDateTime().plusHours(random.nextInt(90) - 45).toISOString()}")
  }
  for text of [
    "", "Z", "2024-02-29", "2023-02-29", "2024-13-01", "0000-01-01", "2024-1-01", "24:00", "23:59", "23:59:60", "12:30:15.5", "12:30:15.", "12:30:15.1234567890",
    "12:30:15.123456789", "12:3", "2024-06-01T12:00:00Z", "2024-06-01T12:00:00+10:00", "2024-06-01T12:00:00-24:00", "2024-06-01T12:00:00", "2024-06-01T12:00Z",
    "2024-06-01 12:00:00Z", "T", "+10:00", "PT5S", "P2DT3H4M", "-PT0.5S", "P", "PT", "P1H", "PT1M1H", "PT1.0000000001S", "Thu, 01 Jan 1970 00:00:00 GMT", "Etc/UTC", "../x", "/etc/passwd", "Nowhere/City", "Europe",
  ] {
    date := case Date.parse(text) { s: Success -> s.value.toISOString(), f: Failure -> f.error }
    time := case Time.parse(text) { s: Success -> s.value.toISOString(), f: Failure -> f.error }
    dateTime := case DateTime.parse(text) { s: Success -> s.value.toISOString(), f: Failure -> f.error }
    instant := case Instant.parse(text) { s: Success -> s.value.toISOString(), f: Failure -> f.error }
    duration := case Duration.parse(text) { s: Success -> s.value.toISOString(), f: Failure -> f.error }
    http := case Instant.parseHttpDate(text) { s: Success -> s.value.toISOString(), f: Failure -> f.error }
    println("${text}: ${date} | ${time} | ${dateTime} | ${instant} | ${duration} | ${http}")
  }
  for id of ["UTC", "Etc/UTC", "Nowhere/City", "../x", "/etc/passwd", ""] {
    println(case TimeZone.lookup(id) { s: Success -> s.value.id, f: Failure -> f.error })
  }
}

function main(): none {
  numbers()
  paths()
  bytes()
  dates()
  random := SeededRandom.seeded(-5L)
  let cards: int[] = []
  for card of 0..<20 { cards.push(card) }
  shuffle(cards, random)
  println("${cards} ${rollDice(random, 5)} ${random.nextDouble()} ${random.split().nextLong()} ${random.nextLong()}")
  builder := StringBuilder()
  builder.append("a"); builder.appendLine("b"); builder.appendLine()
  println("${builder.length()} ${builder.drainToString()}| ${builder.length()}")
}
