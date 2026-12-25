#!/bin/sh
# Runs `inca run`, `build`, `check` and `emit` on files, directories and nothing.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
inca=${INCA_COMPILER:-$root/build/inca}
work=$(mktemp -d "${TMPDIR:-/tmp}/inca-project.XXXXXX")
trap 'rm -rf "$work"' EXIT
work=$(cd "$work" && pwd -P)
fail() { echo "FAILED: $1"; exit 1; }
# gives <what> <exit code> <output> <argument>...
gives() {
  what=$1 code=$2 text=$3; shift 3
  got=0; said=$("$inca" "$@" 2>&1) || got=$?
  [ "$got $said" = "$code $text" ] || fail "$what: exit code $got, and it said: $said"
}
# refuses <what> <text> <argument>...
refuses() {
  what=$1 text=$2; shift 2
  if said=$("$inca" "$@" 2>&1); then fail "$what was accepted"; fi
  case $said in *"$text"*) ;; *) fail "$what: it said: $said" ;; esac
}

mkdir -p "$work/app/src/deep" "$work/app/data" "$work/plain" "$work/none"
cd "$work/app"
echo '{ "name": "app", "build": { "entry": "src/main.do" }, "resources": ["data"] }' >doof.json
echo word >data/word.txt
cat >src/main.do <<'DO'
import { readTextResource } from "std/fs"
import { currentWorkingDirectory } from "std/path"
function main(arguments: string[]): int {
  println("${arguments} ${readTextResource("data/word.txt")!.trim()} ${currentWorkingDirectory()!}")
  return 3
}
DO
gives "a directory" 3 "[a, --release, --] word $work/app" run . -- a --release --
gives "nothing" 3 "[] word $work/app" run
gives "nothing but arguments" 3 "[b] word $work/app" run -- b
gives "an option first" 3 "[] word $work/app" run --release .
cd src/deep
gives "from within the project" 3 "[] word $work/app/src/deep" run
gives "a directory within" 3 "[] word $work/app/src/deep" run ../
cd /
gives "from elsewhere" 3 "[] word /" run "$work/app/"
[ ! -e "$work/app/src/build" ] && [ -x "$work/app/build/inca-program/dev/program" ] && [ -x "$work/app/build/inca-program/release/program" ] || fail "where a project is built"
gives "a file" 3 "[c] word /" run "$work/app/src/main.do" -- c
[ -x "$work/app/src/build/dev/program" ] || fail "where a file is built"
gives "a build" 0 "" build "$work/app" -o "$work/out"
[ -x "$work/out/dev/program" ] || fail "-o"
gives "a check" 0 "" check "$work/app"
gives "writing C" 0 "" emit "$work/app"

# The first run also compiles, which must not use up the program's input.
mkdir "$work/input"; cd "$work/input"
cat >main.do <<'DO'
import { readLineStream } from "std/fs"
function main(): none { for line of readLineStream("/dev/stdin")! { println("<${line!}>") } }
DO
for time in first second; do
  said=$(printf 'one\ntwo\n' | "$inca" run main.do 2>&1) || fail "input, the $time time: $said"
  [ "$said" = "<one>
<two>" ] || fail "input, the $time time: it said: $said"
done
[ -z "$("$inca" run main.do </dev/null 2>&1)" ] || fail "no input"

cd "$work/plain"
echo '{ "resources": ["note.txt"] }' >doof.json; echo note >note.txt
echo 'import { readTextResource } from "std/fs"
function main(): none { println(readTextResource("note.txt")!.trim()) }' >main.do
gives "a project without an entry" 0 note run
rm main.do; refuses "a project without a program" 'names no entry' run
echo '{ "build": { "entry": "gone.do" } }' >doof.json; refuses "an entry that is missing" 'the entry in doof.json' check
echo '{ "build": { "entry": "." } }' >doof.json; refuses "an entry that is a directory" 'the entry in doof.json, is a directory' check
echo '{' >doof.json; refuses "a damaged manifest" 'doof.json' build
refuses "no project" 'There is no doof.json' run "$work/none"
refuses "a missing path" 'Cannot find gone' run gone
refuses "two paths" 'one argument too many: b' run . b
refuses "an unknown option" 'Unknown option --fast' run . --fast
refuses "an unknown command" 'Unknown command biuld; "inca help" lists them' biuld
refuses "an option without a value" '-o needs a value' build . -o
refuses "an option with an empty value" '-o needs a value' build . -o ""
for word in help --help -h; do "$inca" $word | grep -q '^usage: inca ' || fail "inca $word does not say how to use it"; done

echo '{ "bulid": { } }' >doof.json; echo 'function main(): none { }' >main.do
gives "a misspelled manifest" 0 "warning: $work/plain/doof.json: \"bulid\" is ignored; did you mean \"build\"?" check
rm main.do; echo '{ "name": 5 }' >doof.json; refuses "a name that is a number" '"name" must be a string' check

# What is wrong with files, C code and the machine is said in terms of the program.
mkdir "$work/wrong"; cd "$work/wrong"
printf '\357\273\277function main(): none { println("marked") }' >marked.inca; gives "a byte order mark" 0 marked run marked.inca
printf 'function main(): none {\n  println("\377") }' >bytes.inca; gives "a file that is not UTF-8" 1 "bytes.inca:2:1: error: This file is not valid UTF-8" check bytes.inca
echo 'export function f(): none { }' >closed.inca; echo 'import { f } from "./closed"
function main(): none { f() }' >opens.inca
chmod 000 closed.inca
[ -r closed.inca ] || refuses "a file that is closed to us" "closed.inca:1:1: error: This file cannot be read" check opens.inca
chmod 644 closed.inca
echo 'import function f(): int from "gone.h"
function main(): none { println(f()) }' >header.inca
gives "a header that is missing" 1 'header.inca:1:1: error: Cannot find the header "gone.h"' check header.inca
echo 'import function f(): int from "gone.hpp" as x::f
function main(): none { println(f()) }' >header.inca
gives "a C++ function" 1 'header.inca:1:1: error: C++ cannot be imported; import a C function from a ".h" file, which C++ can define as extern "C"' check header.inca
echo 'import function nowhere(x: int): int from "<math.h>"
function main(): none { println(nowhere(1)) }' >call.inca
for time in first second; do refuses "a C function that is missing, the $time time" 'call.inca:1:1: error: "nowhere" cannot be used as it is imported from <math.h>' build call.inca; done
echo '
import function nowhere(x: int): int
function main(): none { println(nowhere(1)) }' >link.inca
printf 'const char *text(void);\n' >text.h; echo 'import function text(): int from "text.h"
function main(): none { println(text()) }' >text.inca
refuses "a C function with another type" 'text.inca:1:1: error: "text" cannot be used as it is imported from text.h' build text.inca
for time in first second; do refuses "a C function that nothing defines, the $time time" 'link.inca:2:1: error: No C code that is part of the program defines "nowhere"' build link.inca; done
echo 'function main(): none { println("fine") }' >fine.inca
export CC=no-such-cc
gives "a compiler that is missing" 1 'error: Cannot run the compiler "no-such-cc"; install one, on a Mac with "xcode-select --install", or name another in CC' build fine.inca -o none
unset CC
echo taken >taken; refuses "a file for a directory" 'error: Cannot create' build fine.inca -o taken
echo 'function f(n: int): int => f(n + 1) + 1
function main(arguments: string[]): none { if arguments.length > 0 { println(f(0)) } else { p := async f(0); println(p.get()!) } }' >deep.inca
if [ -z "${INCA_CFLAGS:-}" ]; then
  refuses "recursion without end" 'panic: Stack overflow' run deep.inca -- here
  refuses "recursion without end on a thread" 'panic: Stack overflow' run deep.inca
fi

# C code can tell a release build.
mkdir "$work/release"; cd "$work/release"
echo 'int released(void);' >released.h
echo '#include "released.h"
#ifdef NDEBUG
int released(void) { return 1; }
#else
int released(void) { return 0; }
#endif' >released.c
echo 'import function released(): int from "released.h"
function main(): none { println(released()) }' >main.inca
gives "a development build" 0 0 run main.inca
gives "a release build" 0 1 run main.inca --release

# Resources that go into the same directory, which must not reach the project.
mkdir -p "$work/mixed/data" "$work/mixed/more"; cd "$work/mixed"
echo one >data/one.txt; echo two >more/two.txt
echo '{ "resources": ["data", { "from": "more", "to": "data" }] }' >doof.json
echo 'import { readTextResource } from "std/fs"
function main(): none { println(readTextResource("data/one.txt")!.trim() + readTextResource("data/two.txt")!.trim()) }' >main.do
gives "resources for one directory" 0 onetwo run
[ "$(ls data)" = one.txt ] || fail "a build wrote into the project's resources"

[ "$(uname)" = Darwin ] || { echo "passed: files and projects"; exit 0; }

# Objective-C beside a header.
mkdir "$work/objective"; cd "$work/objective"
echo '{ "build": { "entry": "main.inca", "native": { "linkLibraries": ["objc"], "frameworks": ["Foundation"] } } }' >doof.json
echo 'int count(void);' >count.h
echo '#import <Foundation/Foundation.h>
#include "count.h"
int count(void) { @autoreleasepool { return (int)[@"four" length]; } }' >count.m
echo 'import function count(): int from "count.h"
function main(): none { println(count()) }' >main.inca
gives "Objective-C" 0 4 run
sed 's/four/seven/' count.m >edited.m; mv edited.m count.m
gives "Objective-C that was edited" 0 5 run

# ---- An application ----------------------------------------------------------

mkdir -p "$work/window/art" "$work/home"; cd "$work/window"
echo iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAAGUlEQVR42mM4YaPxnxLMMGrAqAGjBgwXAwBVmSsfKvIxsAAAAABJRU5ErkJggg== | base64 -D >icon.png
echo first >art/word.txt
cat >main.do <<'DO'
import { readTextResource } from "std/fs"
import { dataDirectory, resourcesDirectory } from "std/path"
function main(arguments: string[]): int {
  println("${resourcesDirectory()!} ${readTextResource("art/word.txt")!.trim()} ${dataDirectory()!} ${arguments}")
  return 4
}
DO
echo 'function main(): none { println("another") }' >another.do
manifest() { echo "{ \"name\": \"win\", \"version\": \"$1\", \"target\": \"macos-app\", \"icon\": \"icon.png\", \"resources\": [\"art\"], \"build\": { \"entry\": \"main.do\", \"executable\": \"Win\" } }" >doof.json; }
manifest 1.0
export HOME="$work/home"
bundle=$work/window/build/inca-program/dev/Win.app
gives "an application" 4 "$bundle/Contents/Resources first $work/home/Library/Application Support/dev.doof.win [x]" run . -- x
[ -s "$bundle/Contents/Resources/Win.icns" ] || fail "the icon"
before=$(stat -f '%i %m' "$bundle/Contents/Resources/Win.icns" "$bundle/Contents/MacOS/Win")
echo second >art/word.txt
gives "a changed resource" 4 "$bundle/Contents/Resources second $work/home/Library/Application Support/dev.doof.win []" run
[ "$before" = "$(stat -f '%i %m' "$bundle/Contents/Resources/Win.icns" "$bundle/Contents/MacOS/Win")" ] || fail "a bundle was made again for nothing"
sed -i '' 's/return 4/return 5/' main.do
gives "a changed program" 5 "$bundle/Contents/Resources second $work/home/Library/Application Support/dev.doof.win []" run
manifest 2.0; "$inca" build . || fail "a changed manifest"
[ "$(plutil -extract CFBundleVersion raw -o - "$bundle/Contents/Info.plist")" = 2.0 ] || fail "the version"
[ -e art/word.txt ] || fail "making a bundle again deleted resources"
gives "another program" 0 another run another.do
[ ! -e build/dev/Win.app ] || fail "another program got the application's bundle"
gives "a file that is the entry" 5 "$work/window/build/dev/Win.app/Contents/Resources second $work/home/Library/Application Support/dev.doof.win []" run main.do
echo "passed: files and projects"
