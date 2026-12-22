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

cd "$work/plain"
echo '{ "resources": ["note.txt"] }' >doof.json; echo note >note.txt
echo 'import { readTextResource } from "std/fs"
function main(): none { println(readTextResource("note.txt")!.trim()) }' >main.do
gives "a project without an entry" 0 note run
rm main.do; refuses "a project without a program" 'names no entry' run
echo '{ "build": { "entry": "gone.do" } }' >doof.json; refuses "an entry that is missing" 'the entry in doof.json' check
echo '{' >doof.json; refuses "a damaged manifest" 'doof.json' build
refuses "no project" 'There is no doof.json' run "$work/none"
refuses "a missing path" 'Cannot find gone' run gone
refuses "two paths" 'one argument too many: b' run . b
refuses "an unknown option" 'Unknown option --fast' run . --fast

# Resources that go into the same directory, which must not reach the project.
mkdir -p "$work/mixed/data" "$work/mixed/more"; cd "$work/mixed"
echo one >data/one.txt; echo two >more/two.txt
echo '{ "resources": ["data", { "from": "more", "to": "data" }] }' >doof.json
echo 'import { readTextResource } from "std/fs"
function main(): none { println(readTextResource("data/one.txt")!.trim() + readTextResource("data/two.txt")!.trim()) }' >main.do
gives "resources for one directory" 0 onetwo run
[ "$(ls data)" = one.txt ] || fail "a build wrote into the project's resources"

[ "$(uname)" = Darwin ] || { echo "passed: files and projects"; exit 0; }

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
