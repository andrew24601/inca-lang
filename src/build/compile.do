// Runs the C compiler on other threads, while this one still writes C.

import { Outcome, complain, deleteFile, execute, executeCaptured, fileExists } from "../host/host"

// Files are compiled one by one up to here. Beyond it, start-up costs matter.
readonly FEW = 64

// What the shell returns if there is no such program.
export readonly NOT_FOUND = 127

class Job { compiler: string; result: Promise<Outcome> }

export class Compiling {
  // Where the C files are.
  directory: string
  // The compiler for C and Objective-C, with its flags.
  let command: string
  // Every file it was given that had no object yet.
  taken: Set<string> = []
  private let waiting: string[] = []
  private let jobs: Job[] = []
  // The command once there are many files, or "" until then.
  private let prepared: string = ""
  // What was said about files that did not compile.
  let problems: string = ""

  // A file that is written, as is all it includes. None may change after this.
  add(name: string, extension: string): none {
    if taken.has(name) || fileExists("${directory}/${name}.o") { return }
    taken.add(name)
    if extension != "c" {
      jobs.push(Job { compiler: command.split(" ")[0], result: async compile(directory, "${command} -c ${name}.${extension}") })
      return
    }
    waiting.push(name)
    if waiting.length >= (if taken.size > FEW then 16 else 1) { start() }
  }

  // Another flag for every file still to come.
  addFlag(flag: string): none { command += " " + flag }

  // Compiles what still waits for more files to go with.
  start(): none {
    if waiting.length == 0 { return }
    if taken.size > FEW && prepared == "" { prepare() }
    let line = "${if prepared == "" then command else prepared} -c"
    for name of waiting { line += " ${name}.c" }
    waiting = []
    jobs.push(Job { compiler: command.split(" ")[0], result: async compile(directory, line) })
  }

  // Every file begins with the runtime's header, which Clang can load faster
  // than read. It is made again each time, as it fits only the same compiler.
  private prepare(): none {
    script := "${command.split(" ")[0]} --version 2>/dev/null | grep -q clang && exec ${command} -x c-header inca.h -o inca.h.pch"
    prepared = command
    if execute("/bin/sh", ["-c", script], directory) == 0 { prepared += " -include-pch inca.h.pch" }
  }

  // Whether everything compiled. Returns once nothing runs any more.
  finish(): bool {
    start()
    let ok = true
    // Each file can have the same to say, such as that there is no compiler.
    said: Set<string> := []
    for job of jobs {
      outcome := job.result.get()!
      let text = outcome.output.trimEnd()
      if outcome.exitCode == NOT_FOUND { text = noCompiler(job.compiler) }
      if outcome.exitCode != 0 { ok = false; problems += text + "\n" }
      if text == "" || said.has(text) { continue }
      said.add(text)
      complain(text)
    }
    jobs = []
    if prepared != "" { deleteFile(directory + "/inca.h.pch") }
    return ok
  }
}

// The threads that wait here do nothing else, and what is left to write holds
// up everything, so compilers give way to it.
isolated function compile(directory: string, command: string): Outcome =>
  executeCaptured("/bin/sh", ["-c", "exec nice -n 5 ${command}"], directory)

export function noCompiler(name: string): string => if name == "emcc"
  then "error: Cannot run \"${name}\"; WebAssembly needs Emscripten, on a Mac from \"brew install emscripten\", or name its compiler in EMCC"
  else
  "error: Cannot run the compiler \"${name}\"; install one, on a Mac with \"xcode-select --install\", or name another in CC"
