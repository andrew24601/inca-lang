import { BlobBuilder, BlobReader } from "std/blob"
import { tempDirectory } from "std/path"
import { Duration } from "std/time"
import { Exec, ExecOptions, ExecResult, ProcessGroupMode, architecture, env, pid, platform, run } from "std/os"

import function makeUnreadable(): none from "./unreadable.h" as make_unreadable

function bytesToString(data: readonly byte[]): string {
  return BlobReader(data).readString(long(data.length))
}

function collectStream(stream: Stream<Result<readonly byte[], string>>): readonly byte[] {
  builder := BlobBuilder()
  for chunk of stream {
    builder.writeBytes(chunk!)
  }
  return builder.build()
}

function assertSuccessVoid(result: Result<none, string>, context: string): none {
  case result {
    _: Success -> {}
    f: Failure -> {
      assert(false, "${context}: ${f.error}")
    }
  }
}

export function testEnvReadsKnownVariable(): none {
  home := env("HOME")
  let value = ""
  case home {
    s: Success -> {
      value = s.value
    }
    f: Failure -> {
      assert(false, "expected HOME to be present and non-empty: ${f.error}")
    }
  }
  assert(value.length > 0, "expected HOME to be present and non-empty")
}

export function testPidPlatformArchitectureLookReasonable(): none {
  assert(pid() > 0, "expected pid to be positive")
  runtimePlatform := platform()
  runtimeArchitecture := architecture()
  assert(
    runtimePlatform == "darwin" || runtimePlatform == "linux" || runtimePlatform == "windows",
    "expected platform to identify a supported host",
  )
  assert(runtimeArchitecture != "unknown", "expected architecture to identify the host CPU")
}

export function testRunCapturesStdoutAndStderr(): none {
  defaultOptions := ExecOptions {}
  result := run(
    "/bin/sh",
    ["-c", "printf 'out'; printf 'err' 1>&2"],
    defaultOptions
  ) else error {
    panic("expected run() to succeed: ${error}")
  }

  assert(result.exitCode == 0, "expected shell command to exit successfully")
  assert(bytesToString(result.stdout) == "out", "expected stdout to be captured")
  assert(bytesToString(result.stderr) == "err", "expected stderr to be captured")
}

export function testRunBoundsCapturedOutputWhileDrainingToCompletion(): none {
  result := run(
    "/bin/sh",
    ["-c", "printf 'abcdef'; printf 'ghijkl' 1>&2"],
    ExecOptions { mergeStderrIntoStdout: true, maxOutputBytes: 5L },
  )!

  assert(result.exitCode == 0, "expected bounded command to complete")
  assert(bytesToString(result.stdout) == "abcde", "expected capture to stop at the configured byte limit")
  assert(result.stdoutTruncated, "expected bounded stdout to report truncation")
  assert(result.stderr.length == 0, "expected merged stderr to leave the stderr capture empty")
  assert(!result.stderrTruncated, "expected the unused stderr capture not to report truncation")
}

class ConcurrentCommandRunner {
  command: string

  execute(): int {
    return (run("/bin/sh", ["-c", this.command], ExecOptions { withStdin: false })!).exitCode
  }
}

function processGroupId(processId: int): string {
  result := run(
    "/bin/ps",
    ["-o", "pgid=", "-p", string(processId)],
    ExecOptions { withStdin: false },
  )!
  assert(result.exitCode == 0, "expected ps to report the process group")
  return bytesToString(result.stdout).trim()
}

function childProcessGroupId(mode: ProcessGroupMode): string {
  result := run(
    "/bin/sh",
    ["-c", "ps -o pgid= -p $$"],
    ExecOptions { withStdin: false, processGroupMode: mode },
  )!
  assert(result.exitCode == 0, "expected child shell to report its process group")
  return bytesToString(result.stdout).trim()
}

function defaultChildProcessGroupId(): string {
  result := run(
    "/bin/sh",
    ["-c", "ps -o pgid= -p $$"],
    ExecOptions { withStdin: false },
  )!
  assert(result.exitCode == 0, "expected child shell to report its process group")
  return bytesToString(result.stdout).trim()
}

export function testProcessGroupModeControlsChildMembership(): none {
  parentGroup := processGroupId(pid())
  assert(defaultChildProcessGroupId() != parentGroup, "expected the default isolated child process group")
  assert(childProcessGroupId(.Isolated) != parentGroup, "expected the explicit isolated child process group")
  assert(childProcessGroupId(.Inherited) == parentGroup, "expected the child to inherit the caller process group")
}

export function testInheritedProcessGroupTimeoutDoesNotSignalCaller(): none {
  result := run(
    "/bin/sh",
    ["-c", "sleep 1"],
    ExecOptions {
      withStdin: false,
      processGroupMode: .Inherited,
      timeout: Duration.ofMillis(50L),
    },
  )
  case result {
    s: Success -> {
      assert(false, "expected inherited-group command to time out with exit code ${s.value.exitCode}")
    }
    f: Failure -> {
      assert(f.error.contains("timed out"), "expected timeout failure without signalling the caller")
    }
  }
}

export function testRunAllowsCommandToCompleteBeforeTimeout(): none {
  options := ExecOptions {
    timeout: Duration.ofSeconds(1L)
  }

  result := run(
    "/bin/sh",
    ["-c", "printf 'done'"],
    options
  ) else error {
    panic("expected run() to complete before timeout: ${error}")
  }
  assert(result.exitCode == 0, "expected shell command to exit successfully")
  assert(bytesToString(result.stdout) == "done", "expected stdout to be captured")
}

export function testRunTimesOutLongCommand(): none {
  options := ExecOptions {
    timeout: Duration.ofMillis(50L)
  }

  case run(
    "/bin/sh",
    ["-c", "sleep 1; printf 'late'"],
    options
  ) {
    s: Success -> {
      assert(false, "expected run() to fail on timeout with exit code ${s.value.exitCode}")
    }
    f: Failure -> {
      assert(f.error.contains("timed out"), "expected timeout failure message")
    }
  }
}

export function testSpawnedProcessWaitUsesTimeout(): none {
  options := ExecOptions {
    timeout: Duration.ofMillis(50L)
  }

  proc := Exec.spawn("/bin/sh", ["-c", "sleep 1"], options) else error {
    panic("expected Exec.spawn to succeed: ${error}")
  }

  case proc.wait() {
    s: Success -> {
      assert(false, "expected wait() to fail on timeout with exit code ${s.value}")
    }
    f: Failure -> {
      assert(f.error.contains("timed out"), "expected timeout failure message")
    }
  }
}

export function testExecSupportsCwdAndEnvOverride(): none {
  options := ExecOptions {
    cwd: tempDirectory(),
    env: {
      "DOOF_OS_TEST": "present"
    }
  }

  result := run(
    "/bin/sh",
    ["-c", "pwd; printf '%s' \"$DOOF_OS_TEST\""],
    options
  ) else error {
    panic("expected run() with cwd/env to succeed: ${error}")
  }

  output := bytesToString(result.stdout)
  lines := output.split("\n")

  assert(lines.length >= 2, "expected cwd and env output lines")
  assert(lines[0].length > 0, "expected cwd line")
  assert(lines[lines.length - 1] == "present", "expected env override to be visible in child process")
}

export function testExecStdinPushAndStreaming(): none {
  defaultOptions := ExecOptions {}
  proc := Exec.spawn("/bin/sh", ["-c", "cat"], defaultOptions) else error {
    panic("expected Exec.spawn to succeed: ${error}")
  }

  assertSuccessVoid(proc.writeStdinText("alpha\\n"), "expected first stdin write to succeed")
  assertSuccessVoid(proc.writeStdinText("beta\\n"), "expected second stdin write to succeed")
  assertSuccessVoid(proc.closeStdin(), "expected stdin close to succeed")

  stdoutBytes := collectStream(proc.stdoutStream())
  stderrBytes := collectStream(proc.stderrStream())

  let exitCode = -1
  case proc.wait() {
    s: Success -> {
      exitCode = s.value
    }
    f: Failure -> {
      assert(false, "expected process wait to succeed: ${f.error}")
    }
  }

  stdoutText := bytesToString(stdoutBytes).replaceAll("\r", "")
  assert(exitCode == 0, "expected cat to exit successfully")
  assert(stdoutText.contains("alpha"), "expected stdout to include the first stdin write")
  assert(stdoutText.contains("beta"), "expected stdout to include the second stdin write")
  assert(stderrBytes.length == 0, "expected no stderr from cat")
}

export function testReadingOutputThatFailsIsNotAPanic(): none {
  proc := Exec.spawn("/bin/sh", ["-c", "echo out; echo err >&2"])!
  makeUnreadable()
  let failures = 0
  for item of proc.stdoutStream() {
    case item {
      _: Success -> assert(false, "expected no output"),
      f: Failure -> { assert(f.error.contains("Failed to read stdout"), f.error); failures += 1 }
    }
  }
  assert(failures == 1, "expected one failure, at the end")
  assert(!proc.stdoutOpen(), "expected the failure to close the output")
  case proc.nextStderrChunk() {
    _: Success -> assert(false, "expected reading stderr to fail"),
    f: Failure -> assert(f.error.contains("Failed to read stderr"), f.error)
  }
  case proc.nextStderrChunk() {
    s: Success -> assert(s.value == none, "expected the end after the failure"),
    f: Failure -> assert(false, f.error)
  }
  _ := proc.wait()
}
