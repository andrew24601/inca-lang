// Makes random edits to a program, and checks after each one that building on
// the previous result gives exactly what building from nothing gives: the
// same messages, and the same bytes in every generated file.
//
//   fuzz <compiler> <program directory> <work directory> <seed> <edits>

import { deleteFile, fingerprint, listFiles, makeDirectory, readFile, writeIfChanged } from "../../src/host/host"
import { parseInt } from "std/parse"
import { decodeUtf8 } from "std/blob"
import { ExecOptions, run } from "std/os"

class Random {
  let state: long
  below(limit: int): int {
    state = (state * 48271L) % 2147483647L
    return int(state % long(limit))
  }
  pick(items: string[]): string => items[below(items.length)]
}

class Outcome { ok: bool; text: string; checked: int }

class Fuzz {
  compiler: string
  work: string
  files: string[]
  // "file ~ text ~ replacement"
  prepared: string[]
  random: Random
  // What is in the source directory now.
  texts: Map<string, string> = {}

  put(file: string, text: string): none {
    texts.set(file, text)
    _ := writeIfChanged("${work}/source/${file}", text)
  }

  emit(output: string, options: string[]): Outcome {
    args := ["emit", work + "/source/main.do", "-o", "${work}/${output}", "--verbose"]
    for option of options { args.push(option) }
    result := run(compiler, args, ExecOptions { mergeStderrIntoStdout: true }) else error { panic("Cannot run ${compiler}: ${error}") }
    let checked = 0
    let text = ""
    for line of decodeUtf8(result.stdout)!.split("\n") {
      if line.startsWith("checked ") { checked += 1 } else { text += line + "\n" }
    }
    return Outcome { ok: result.exitCode == 0, text, checked }
  }

  // Kills a build part of the way through. Returns whether it had begun to
  // change files, which is when it matters.
  interrupt(): bool {
    // The record disappears when writing starts, so wait for that, then a
    // little longer so that kills land at different points.
    script := "\"$0\" emit \"$1/source/main.do\" -o \"$1/a\" >/dev/null 2>&1 & p=$!; while [ -e \"$1/a/dev/units.txt\" ] && kill -0 $p 2>/dev/null; do :; done; n=${random.below(400)}; while [ $n -gt 0 ]; do n=$((n-1)); done; kill -9 $p 2>/dev/null; wait; true"
    _ := run("/bin/sh", ["-c", script, compiler, work], ExecOptions { mergeStderrIntoStdout: true }) else error { panic("Cannot run sh: ${error}") }
    return readFile(work + "/a/dev/units.txt") == none
  }

  // The first difference between the two results, or "".
  difference(): string {
    first := listFiles(work + "/a/dev/c")
    second := listFiles(work + "/b/dev/c")
    for name of second { if !first.contains(name) { return "${name} is missing" } }
    for name of first {
      if !second.contains(name) { return "${name} should not be there" }
      if readFile("${work}/a/dev/c/${name}")! != readFile("${work}/b/dev/c/${name}")! { return "${name} differs" }
    }
    if readFile(work + "/a/dev/layout.next")! != readFile(work + "/b/dev/layout.next")! { return "the layouts differ" }
    return ""
  }

  // Later layouts then depend on this edit, as they would after a whole build.
  keepLayout(): none {
    for output of ["a", "b"] { _ := writeIfChanged("${work}/${output}/dev/layout.txt", readFile("${work}/${output}/dev/layout.next")!) }
  }

  // Makes one of the prepared edits, or undoes it. These are aimed at things
  // that other modules depend on, which random ones rarely hit.
  toggle(): none {
    parts := random.pick(prepared).split(" ~ ")
    file := parts[0]
    text := texts.get(file)!
    from := parts[1]
    to := parts[2].replaceAll("\\n", "\n")
    if text.contains(from) { put(file, text.replace(from, to)) }
    else if to != "" && text.contains(to) { put(file, text.replace(to, from)) }
  }

  mutate(text: string): string {
    lines := text.split("\n").cloneMutable()
    at := random.below(lines.length)
    line := lines[at]
    case random.below(14) {
      0 -> { lines[at] = "" }
      1 -> { lines[at] = line + "\n" + line }
      2 -> {
        other := random.below(lines.length)
        lines[at] = lines[other]
        lines[other] = line
      }
      3 -> { lines[at] = "\n" + line }
      4 -> { lines[at] = if line.contains("let ") then line.replace("let ", "") else line.replace("  ", "  let ") }
      5 | 6 -> {
        // Another name from the same file, once or everywhere.
        words := wordsIn(text)
        from := random.pick(words)
        to := random.pick(words)
        return if random.below(2) == 0 then replaceWord(text, from, to, random.below(4)) else replaceWord(text, from, from + "2", -1)
      }
      7 | 8 -> {
        types := ["int", "long", "double", "string", "bool", "float", "Id", "Point", "Shape", "int | none", "int[]"]
        return replaceWord(text, random.pick(["int", "string", "Id", "long", "double", "Point", "Shape", "Named", "T"]), random.pick(types), random.below(6))
      }
      9 -> { return replaceWord(text, random.pick(["0", "1", "2", "3", "4", "5"]), "${random.below(9)}", random.below(5)) }
      10 -> { lines[at] = replaceFirst(line, random.pick([": int)", ": int,", ": string)", ": T)"]), random.pick([": int = 3)", ": int = 3,", ": long)", ", more: int = 1)"])) }
      11 -> {
        added := random.pick(["  let extra: int = 1", "  extra: string = \"e\"", "  extra(): int => 7", "  let big: double = 1.5", "  needed: bool", "  static also: int = 2"])
        if line.contains("class ") || line.contains("struct ") || line.contains("interface ") { lines[at] = replaceFirst(line, "{", "{\n${added}\n") }
        else { lines[at] = line + "\n" + added }
      }
      12 -> { lines[at] = random.pick([replaceFirst(line, "class ", "struct "), replaceFirst(line, "struct ", "class "), replaceFirst(line, "  ", "  private "), replaceFirst(line, "export ", ""), replaceFirst(line, "Fast", "Faster"), replaceFirst(line, ", Green", ", Extra, Green"), replaceFirst(line, "Red, ", "")]) }
      _ -> { lines[at] = random.pick([replaceFirst(line, "\"", "\"x"), replaceFirst(line, "+", "*"), replaceFirst(line, "string", "int"), replaceFirst(line, "level", "depth"), replaceFirst(line, "msg", "message"), replaceFirst(line, " | none", "")]) }
    }
    let result = ""
    for index of 0..<lines.length { result += (if index == 0 then "" else "\n") + lines[index] }
    return result
  }
}

function replaceFirst(text: string, from: string, to: string): string => text.replace(from, to)

function isWordPart(c: char): bool => (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'

function wordsIn(text: string): string[] {
  let words: string[] = []
  let word = ""
  for index of 0..<text.length {
    if isWordPart(text[index]) { word += string(text[index]) }
    else if word != "" { words.push(word); word = "" }
  }
  return words
}

// Replaces one occurrence of a whole word, or all of them if `which` is -1.
function replaceWord(text: string, from: string, to: string, which: int): string {
  let result = ""
  let word = ""
  let seen = 0
  for index of 0..text.length {
    if index < text.length && isWordPart(text[index]) { word += string(text[index]); continue }
    if word == from {
      result += if which < 0 || seen == which then to else word
      seen += 1
    } else { result += word }
    word = ""
    if index < text.length { result += string(text[index]) }
  }
  return result
}

function filesUnder(directory: string, prefix: string): string[] {
  let files: string[] = []
  for name of listFiles(directory + "/" + prefix) {
    if name.endsWith(".do") { files.push(prefix + name) }
    else { for inner of filesUnder(directory, "${prefix}${name}/") { files.push(inner) } }
  }
  files.sort((a, b) => if a < b then -1 else if a > b then 1 else 0)
  return files
}

function preparedEdits(path: string): string[] {
  let edits: string[] = []
  for line of readFile(path)!.split("\n") { if line != "" { edits.push(line) } }
  return edits
}

function main(arguments: string[]): int {
  original := arguments[1]
  work := arguments[2]
  files := filesUnder(original, "")
  edits := parseInt(arguments[4])!
  fuzz := Fuzz { compiler: arguments[0], work, files, prepared: preparedEdits(original + "/../edits.txt"), random: Random { state: long(parseInt(arguments[3])!) * 7919L + 1L } }
  for directory of ["/source/parts", "/source/users", "/a/dev", "/b/dev"] { makeDirectory(work + directory) }
  reset := (): none => { for file of files { fuzz.put(file, readFile("${original}/${file}")!) } }
  reset()
  if !fuzz.emit("a", []).ok || !fuzz.emit("b", ["--full"]).ok { println("the program itself does not compile"); return 1 }

  let valid = 0
  let interrupted = 0
  let checked = 0
  let total = 0
  for edit of 1..edits {
    before := fuzz.texts.cloneMutable()
    if fuzz.random.below(3) > 0 { for _ of 0..fuzz.random.below(3) { fuzz.toggle() } }
    else {
      file := files[fuzz.random.below(files.length)]
      fuzz.put(file, fuzz.mutate(before.get(file)!))
    }
    if fuzz.random.below(6) == 0 {
      if fuzz.interrupt() { interrupted += 1 }
      if fuzz.random.below(2) == 0 { fuzz.toggle() }
    }
    // Starting the layouts again moves fields that nobody edited.
    compact := fuzz.random.below(12) == 0
    a := fuzz.emit("a", if compact then ["--compact"] else [])
    b := fuzz.emit("b", if compact then ["--full", "--compact"] else ["--full"])
    let problem = ""
    if a.ok != b.ok || a.text != b.text { problem = "messages differ:\n${a.text}--- full build:\n${b.text}" }
    else if a.ok { problem = fuzz.difference() }
    if problem != "" {
      println("seed ${arguments[3]}, edit ${edit}: ${problem}")
      for file, text of before { if fuzz.texts.get(file)! != text { println("--- ${file} was:\n${text}\n--- and is now:\n${fuzz.texts.get(file)!}") } }
      return 1
    }
    if a.ok {
      valid += 1
      checked += a.checked
      total += b.checked
      if fuzz.random.below(3) == 0 { fuzz.keepLayout() }
    }
    if !a.ok || fuzz.random.below(3) == 0 {
      for file, text of before { fuzz.put(file, text) }
    }
    if edit % 60 == 0 { reset() }
  }
  println("seed ${arguments[3]}: ${edits} edits, ${valid} of them valid, ${interrupted} builds killed while writing; checked ${checked} units where full builds check ${total}")
  return 0
}
