// Runs the C compiler on other threads, while this one still writes C.

import { deleteFile, execute, fileExists } from "../host/host"

// Files are compiled one by one up to here. Beyond it, start-up costs matter.
readonly FEW = 64

class Job { result: Promise<bool> }

export class Compiling {
  // Where the C files are.
  directory: string
  // The compilers for C and for C++, with their flags.
  command: string
  commandCxx: string
  // Every file it was given that had no object yet.
  taken: Set<string> = []
  private let waiting: string[] = []
  private jobs: Job[] = []
  // The command once there are many files, or "" until then.
  private let prepared: string = ""

  // A file that is written, as is all it includes. None may change after this.
  add(name: string, extension: string): none {
    if taken.has(name) || fileExists("${directory}/${name}.o") { return }
    taken.add(name)
    if extension != "c" {
      jobs.push(Job { result: async compile(directory, "${commandCxx} -c ${name}.${extension}") })
      return
    }
    waiting.push(name)
    if waiting.length >= (if taken.size > FEW then 16 else 1) { start() }
  }

  // Compiles what still waits for more files to go with.
  start(): none {
    if waiting.length == 0 { return }
    if taken.size > FEW && prepared == "" { prepare() }
    let line = "${if prepared == "" then command else prepared} -c"
    for name of waiting { line += " ${name}.c" }
    waiting = []
    jobs.push(Job { result: async compile(directory, line) })
  }

  // Every file begins with the runtime's header, which Clang can load faster
  // than read. It is made again each time, as it fits only the same compiler.
  private prepare(): none {
    script := "${command.split(" ")[0]} --version | grep -q clang && exec ${command} -x c-header inca.h -o inca.h.pch"
    prepared = command
    if execute("/bin/sh", ["-c", script], directory) == 0 { prepared += " -include-pch inca.h.pch" }
  }

  // Whether everything compiled. Returns once nothing runs any more.
  finish(): bool {
    start()
    let ok = true
    for job of jobs { if !job.result.get()! { ok = false } }
    if prepared != "" { deleteFile(directory + "/inca.h.pch") }
    return ok
  }
}

// The threads that wait here do nothing else, and what is left to write holds
// up everything, so compilers give way to it.
isolated function compile(directory: string, command: string): bool =>
  execute("/bin/sh", ["-c", "exec nice -n 5 ${command}"], directory) == 0
