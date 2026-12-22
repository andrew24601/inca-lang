import { EntryKind, IoError, copy, exchange, exists, metadata, mkdir, readBlob, readBlockStream, readDir, readLineStream, readText, remove, rename, writeBlob, writeBlobResults, writeBlobStream, writeLineResults, writeLineStream, writeText } from "std/fs"
import { Chain, blobStreamToLineStream, transformSuccesses } from "std/stream"
import { GzipStream, gunzip } from "std/gzip"
import { BlobBuilder, BlobReader } from "std/blob"
import { platform, run } from "std/os"

import function makeUnreadable(): none from "./unreadable.h" as make_unreadable

function artifactPath(name: string): string {
  return "build/tests/${name}"
}

function assertBlobContents(path: string, expected: readonly byte[]): none {
  actual := readBlob(path)!
  assert(actual.length == expected.length, "expected blob length to match")

  for index of 0..<expected.length {
    assert(actual[index] == expected[index], "expected blob byte to match")
  }
}

function collectLines(path: string, blockSize: int): string[] {
  lines: string[] := []
  stream := readLineStream(path, blockSize)!
  for line of stream {
    lines.push(line!)
  }
  return lines
}

function assertCollectedLines(path: string, blockSize: int, expected: string[]): none {
  actual := collectLines(path, blockSize)
  assert(actual.length == expected.length, "expected line count to match")

  for index of 0..<expected.length {
    assert(actual[index] == expected[index], "expected collected line to match")
  }
}

// The blocks of a file that can be read.
class PlainBlocks implements Stream<readonly byte[]> {
  source: Stream<Result<readonly byte[], IoError>>
  next(): bool => source.next()
  value(): readonly byte[] => source.value()!
}

function collectDecodedLines(path: string, blockSize: int): string[] {
  lines: string[] := []
  blocks := readBlockStream(path, blockSize)!
  let stream: Stream<string> = blobStreamToLineStream(PlainBlocks { source: blocks })
  for line of stream {
    lines.push(line)
  }
  return lines
}

function assertDecodedLines(path: string, blockSize: int, expected: string[]): none {
  actual := collectDecodedLines(path, blockSize)
  assert(actual.length == expected.length, "expected decoded line count to match")

  for index of 0..<expected.length {
    assert(actual[index] == expected[index], "expected decoded line to match")
  }
}

function assertDirContainsFile(path: string, name: string): none {
  entries := readDir(path)!
  for entry of entries {
    if entry.name == name {
      assert(entry.kind == EntryKind.File, "expected directory entry kind to be file")
      assert(entry.modifiedAt.toEpochSeconds() > 0L, "expected directory entry modified timestamp")
      return
    }
  }

  assert(false, "expected directory to contain file")
}

export function testAll() {
  if !exists("build") { mkdir("build")! }
  if !exists("build/tests") { mkdir("build/tests")! }
  emptyPath := artifactPath(".line-streams.empty.txt")
  mixedPath := artifactPath(".line-streams.mixed.txt")
  sourcePath := artifactPath(".line-streams.source.txt")
  outputPath := artifactPath(".line-streams.output.txt")
  blobSourcePath := artifactPath(".line-streams.source.bin")
  blobOutputPath := artifactPath(".line-streams.output.bin")
  unterminatedPath := artifactPath(".line-streams.unterminated.txt")
  trailingCrPath := artifactPath(".line-streams.trailing-cr.txt")
  renameSourcePath := artifactPath(".line-streams.rename-source.txt")
  renameDestinationPath := artifactPath(".line-streams.rename-destination.txt")
  exchangeFirstPath := artifactPath(".line-streams.exchange-first.txt")
  exchangeSecondPath := artifactPath(".line-streams.exchange-second.txt")
  exchangeFirstDirectory := artifactPath(".line-streams.exchange-first")
  exchangeSecondDirectory := artifactPath(".line-streams.exchange-second")
  executableSourcePath := artifactPath(".line-streams.executable-source")
  executableCopyPath := artifactPath(".line-streams.executable-copy")

  writeText(emptyPath, "")!
  emptyMetadata := metadata(emptyPath)!
  assert(emptyMetadata.name == ".line-streams.empty.txt", "expected metadata name")
  assert(emptyMetadata.kind == EntryKind.File, "expected metadata kind to be file")
  assert(emptyMetadata.size == 0L, "expected empty file size")
  assert(emptyMetadata.modifiedAt.toEpochSeconds() > 0L, "expected modified timestamp")
  assertDirContainsFile("build/tests", ".line-streams.empty.txt")

  writeText(mixedPath, "alpha\r\n\rbeta\n")!
  assert(readText(mixedPath)! == "alpha\r\n\rbeta\n", "expected writeText to preserve newline bytes")
  writeText(sourcePath, "alpha\r\n\rbeta\n")!
  writeBlob(blobSourcePath, [0, 1, 2, 3, 254, 255])!
  writeText(unterminatedPath, "alpha\r\nbeta")!
  writeText(trailingCrPath, "alpha\r")!
  writeText(renameSourcePath, "replacement")!
  writeText(renameDestinationPath, "original")!
  writeText(exchangeFirstPath, "first")!
  writeText(exchangeSecondPath, "second")!

  rename(renameSourcePath, renameDestinationPath)!
  assert(!exists(renameSourcePath), "expected rename source to be removed")
  assert(readText(renameDestinationPath)! == "replacement", "expected rename to replace destination")

  exchangeResult := exchange(exchangeFirstPath, exchangeSecondPath)
  if platform() == "darwin" || platform() == "linux" {
    exchangeResult!
    assert(readText(exchangeFirstPath)! == "second", "expected exchange first path to contain second file")
    assert(readText(exchangeSecondPath)! == "first", "expected exchange second path to contain first file")

    mkdir(exchangeFirstDirectory)!
    mkdir(exchangeSecondDirectory)!
    writeText("${exchangeFirstDirectory}/value", "directory-first")!
    writeText("${exchangeSecondDirectory}/value", "directory-second")!
    exchange(exchangeFirstDirectory, exchangeSecondDirectory)!
    assert(readText("${exchangeFirstDirectory}/value")! == "directory-second", "expected non-empty directories to exchange")
    assert(readText("${exchangeSecondDirectory}/value")! == "directory-first", "expected exchanged directory contents")

    missingExchange := exchange(artifactPath(".missing"), exchangeFirstPath)
    case missingExchange {
      _: Failure -> { },
      _: Success -> assert(false, "expected exchange with a missing path to fail"),
    }

    writeText(executableSourcePath, "executable")!
    assert((run("/bin/chmod", ["0555", executableSourcePath])!).exitCode == 0, "expected chmod fixture setup")
    copy(executableSourcePath, executableCopyPath)!
    assert((run("/bin/test", ["-x", executableCopyPath])!).exitCode == 0, "expected copy to preserve executable mode")
  }

  assertCollectedLines(emptyPath, 2, [])
  assertCollectedLines(mixedPath, 2, ["alpha", "", "beta"])
  assertDecodedLines(mixedPath, 2, ["alpha", "", "beta"])
  assertDecodedLines(mixedPath, 1, ["alpha", "", "beta"])
  assertCollectedLines(unterminatedPath, 2, ["alpha", "beta"])
  assertDecodedLines(unterminatedPath, 2, ["alpha", "beta"])
  assertCollectedLines(trailingCrPath, 1, ["alpha"])
  assertDecodedLines(trailingCrPath, 1, ["alpha"])

  sourceLines := readLineStream(sourcePath, 2)!
  writeLineResults(outputPath, sourceLines)!
  assert(readText(outputPath)! == "alpha\n\nbeta\n", "expected writeLineResults to normalize endings to LF")

  sourceBlob := readBlockStream(blobSourcePath, 2)!
  writeBlobResults(blobOutputPath, sourceBlob)!
  assertBlobContents(blobOutputPath, [0, 1, 2, 3, 254, 255])

  remove(emptyPath)!
  remove(mixedPath)!
  remove(sourcePath)!
  remove(outputPath)!
  remove(blobSourcePath)!
  remove(blobOutputPath)!
  remove(unterminatedPath)!
  remove(trailingCrPath)!
  remove(renameDestinationPath)!
  remove(exchangeFirstPath)!
  remove(exchangeSecondPath)!
  if platform() == "darwin" || platform() == "linux" {
    remove("${exchangeFirstDirectory}/value")!
    remove("${exchangeSecondDirectory}/value")!
    remove(exchangeFirstDirectory)!
    remove(exchangeSecondDirectory)!
    remove(executableSourcePath)!
    remove(executableCopyPath)!
  }
}

// Gives some text in blocks, and then fails.
class FailingBlocks implements Stream<Result<readonly byte[], IoError>> {
  blocks: string[]
  let index: int = -1

  next(): bool {
    index += 1
    return index <= blocks.length
  }

  value(): Result<readonly byte[], IoError> {
    if index == blocks.length { return Failure(IoError.Interrupted) }
    return Success(bytes(blocks[index]))
  }
}

function bytes(text: string): readonly byte[] {
  builder := BlobBuilder()
  builder.writeString(text)
  return builder.build()
}

function text(data: readonly byte[]): string => BlobReader(data).readString(long(data.length))

// The items of a stream of lines, with failures by name.
function shown(lines: Stream<Result<string, IoError>>): string {
  let result = ""
  for item of lines {
    case item {
      s: Success -> { result += "[${s.value}]" }
      f: Failure -> { result += "!${f.error.name}" }
    }
  }
  assert(!lines.next(), "expected the stream to stay at its end")
  return result
}

function lines(blocks: string[]): Stream<Result<string, IoError>> =>
  transformSuccesses<readonly byte[], string, IoError>(FailingBlocks { blocks }, blobStreamToLineStream)

export function testAFailureIsTheLastItemAndHidesAPartialLine(): none {
  assert(shown(lines(["one\ntw", "o\nthr"])) == "[one][two]!Interrupted", "expected whole lines, then the failure")
  assert(shown(lines(["one\n"])) == "[one]!Interrupted", "expected a failure after a whole line")
  assert(shown(lines([])) == "!Interrupted", "expected a failure at once")
  upper := transformSuccesses<string, string, IoError>(lines(["a\nb\nc\n"]), (it) => Chain<string> { source: it }.filter((line) => line != "b").map<string>((line) => line + line))
  assert(shown(upper) == "[aa][cc]!Interrupted", "expected chains to keep the failure")
  first := transformSuccesses<string, string, IoError>(lines(["a\nb\n"]), (it) => Chain<string> { source: it }.take(1))
  assert(shown(first) == "[a]", "expected no failure from what was not read")
}

export function testReadingThatFailsIsNotAPanic(): none {
  if !exists("build/tests") { mkdir("build/tests")! }
  path := artifactPath(".line-streams.unreadable.txt")
  writeText(path, "one\ntwo\n")!
  blocks := readBlockStream(path, 4)!
  lines := readLineStream(path, 6)!
  assert(blocks.next() && text(blocks.value()!) == "one\n", "expected the first block")
  assert(lines.next() && lines.value()! == "one", "expected the first line")
  makeUnreadable()
  assert(blocks.next(), "expected an item")
  case blocks.value() {
    _: Success -> assert(false, "expected a failure"),
    f: Failure -> assert(f.error == IoError.IsDirectory, "expected IsDirectory, got ${f.error.name}")
  }
  assert(!blocks.next(), "expected the failure to be the last item")
  assert(shown(lines) == "!IsDirectory", "expected the failure instead of half a line")
  remove(path)!
}

export function testWritingAFailedStreamReturnsItsFailure(): none {
  if !exists("build/tests") { mkdir("build/tests")! }
  path := artifactPath(".line-streams.failed.txt")
  case writeLineResults(path, lines(["one\ntw"])) {
    _: Success -> assert(false, "expected writing lines to fail"),
    f: Failure -> assert(f.error == IoError.Interrupted, "expected the failure of the source")
  }
  assert(readText(path)! == "one\n", "expected what came before the failure")
  failing := FailingBlocks { blocks: ["ab"] }
  case writeBlobResults(path, failing) {
    _: Success -> assert(false, "expected writing blocks to fail"),
    f: Failure -> assert(f.error == IoError.Interrupted, "expected the failure of the source")
  }
  remove(path)!
}

export function testCompressesAFileStream(): none {
  if !exists("build/tests") { mkdir("build/tests")! }
  path := artifactPath(".line-streams.plain.txt")
  packed := artifactPath(".line-streams.packed.gz")
  writeText(path, "hello hello hello")!
  writeBlobResults(packed, transformSuccesses<readonly byte[], readonly byte[], IoError>(readBlockStream(path, 4)!, (it) => GzipStream(it)))!
  assert(text(gunzip(readBlob(packed)!)!) == "hello hello hello", "expected the compressed file to hold the text")
  // A cut source must not look like a complete archive.
  let failures = 0
  let after = false
  cut := transformSuccesses<readonly byte[], readonly byte[], IoError>(FailingBlocks { blocks: ["ab"] }, (it) => GzipStream(it))
  for item of cut {
    if failures > 0 { after = true }
    if item.isFailure() { failures += 1 }
  }
  assert(failures == 1 && !after, "expected one failure, at the end")
  remove(path)!
  remove(packed)!
}
