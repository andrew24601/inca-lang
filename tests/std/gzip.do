import { crc32, deflateRaw, gunzip, gzip, GzipStream, inflateRaw } from "std/gzip"
import { BlobBuilder } from "std/blob"

class ChunkStream implements Stream<readonly byte[]> {
  chunks: string[]
  let index: int = 0
  let currentValue: readonly byte[] = []

  next(): bool {
    if this.index >= this.chunks.length {
      return false
    }
    this.currentValue = encodeText(this.chunks[this.index])
    this.index += 1
    return true
  }

  value(): readonly byte[] => this.currentValue
}

function assertBytes(actual: readonly byte[], expected: readonly byte[]): none {
  assert(actual.length == expected.length, "expected byte lengths to match")

  for index of 0..<actual.length {
    assert(actual[index] == expected[index], "expected bytes to match")
  }
}

function encodeText(text: string): readonly byte[] {
  builder := BlobBuilder()
  builder.writeString(text)
  return builder.build()
}

function buildPayload(): readonly byte[] {
  builder := BlobBuilder()
  builder.writeString("hello gzip\n")
  builder.writeString("hello gzip\n")
  builder.writeString("hello gzip\n")
  return builder.build()
}

function collect(stream: Stream<readonly byte[]>): readonly byte[] {
  builder := BlobBuilder()
  for chunk of stream {
    builder.writeBytes(chunk)
  }
  return builder.build()
}

function readLittleEndianInt(data: readonly byte[], start: int): long {
  return long(data[start]) |
    (long(data[start + 1]) << 8) |
    (long(data[start + 2]) << 16) |
    (long(data[start + 3]) << 24)
}

export function testGzipProducesGzipContainer(): none {
  input := buildPayload()
  compressed := gzip(input)

  assert(compressed.length > 18, "expected gzip payload to contain header, body, and trailer")
  assert(compressed[0] == 31, "expected gzip magic byte 1")
  assert(compressed[1] == 139, "expected gzip magic byte 2")
  assert(compressed[2] == 8, "expected deflate compression method")
  assert(compressed[3] == 0, "expected no optional gzip flags")

  inputSize := readLittleEndianInt(compressed, compressed.length - 4)
  assert(inputSize == long(input.length), "expected gzip trailer to include the original input size")
}

export function testGzipStreamFromSourceStreamMatchesOneShotGzip(): none {
  input := buildPayload()
  streamed := collect(GzipStream(ChunkStream {
    chunks: [
      "hello ",
      "gzip\nhello ",
      "gzip\nhello gzip\n",
    ],
  }))

  assertBytes(streamed, gzip(input))
}

export function testGunzipRoundTripsOneShotGzip(): none {
  input := buildPayload()
  decompressed := gunzip(gzip(input))!

  assertBytes(decompressed, input)
}

export function testRawDeflateAndCrcInterfaces(): none {
  input := buildPayload()
  assertBytes(inflateRaw(deflateRaw(input))!, input)
  assert(crc32(encodeText("123456789")) == 3421780262L, "expected standard CRC-32 check value")
}

export function testGunzipRejectsInvalidAndTruncatedInput(): none {
  invalid := gunzip(encodeText("not gzip"))
  compressed := gzip(buildPayload())
  truncated := gunzip(compressed.slice(0, compressed.length - 4))

  assert(invalid.isFailure(), "expected invalid gzip input to fail")
  assert(truncated.isFailure(), "expected truncated gzip input to fail")
}
