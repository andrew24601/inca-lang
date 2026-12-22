#!/bin/sh
# Runs `inca test` on small projects that it writes, and checks what it says.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
inca=${INCA_COMPILER:-$root/build/inca}
work=$(mktemp -d "${TMPDIR:-/tmp}/inca-runner.XXXXXX")
trap 'rm -rf "$work"' EXIT
work=$(cd "$work" && pwd -P)
mkdir -p "$work/src/deep" "$work/nested/src" "$work/build" "$work/.hidden" "$work/data"
cd "$work"
echo '{ "name": "runner", "resources": ["data"] }' >doof.json
echo '{ "name": "nested" }' >nested/doof.json
echo hello >data/word.txt
cat >src/add.do <<'DO'
export function add(a: int, b: int): int => a + b
export class Counter { static let count: int = 0 }
DO
cat >src/add.test.do <<'DO'
import { Counter, add } from "./add"
import { exists, readTextResource } from "std/fs"
export function testAdds(): none { Counter.count += 1; assert(add(1, 2) == 3) }
export function testStartsAfresh(): none { Counter.count += 1; assert(Counter.count == 1) }
export function testRunsInTheProject(): none { assert(exists("doof.json")); assert(readTextResource("data/word.txt")!.trim() == "hello") }
export function testFails(): none { println("before it"); assert(add(1, 1) == 3, "one and one") }
DO
cat >src/deep/more.test.inca <<'DO'
export function testDivides(): none { let zero = 0; println("${1 \ zero}") }
export function testNests(): none { }
DO
for place in nested/src build .hidden; do echo 'export function testElsewhere(): none { panic("not of this project") }' >"$place/other.test.do"; done

# expect <what> <exit code> <text> <arguments>...: the text is all it may say.
expect() {
  what=$1 code=$2 text=$3; shift 3
  got=0; "$inca" test "$@" >said 2>&1 || got=$?
  [ "$got" = "$code" ] && [ "$(cat said)" = "$text" ] && return
  echo "FAILED: $what: exit code $got, not $code, or it did not say this:"; echo "$text"; echo "but this:"; cat said; exit 1
}
expect "listing" 0 "src/add.test.do::testAdds
src/add.test.do::testStartsAfresh
src/add.test.do::testRunsInTheProject
src/add.test.do::testFails
src/deep/more.test.inca::testDivides
src/deep/more.test.inca::testNests" --list
expect "everything" 1 "Running 6 tests
before it
panic: src/add.test.do:6: Assertion failed: one and one
FAIL src/add.test.do::testFails
panic: src/deep/more.test.inca:1: Division by zero
FAIL src/deep/more.test.inca::testDivides
Tests finished: 4 passed, 2 failed"
expect "part of a name" 0 "Running 1 test
Tests finished: 1 passed, 0 failed" ADDS
expect "a directory" 0 "src/deep/more.test.inca::testDivides
src/deep/more.test.inca::testNests" src/deep --list
expect "a file and a filter" 0 "src/add.test.do::testAdds" src/add.test.do --filter adds --list
expect "one exact name" 0 "src/add.test.do::testAdds" --exact-filter src/add.test.do::testAdds --list
expect "another project" 0 "src/other.test.do::testElsewhere" nested --list
expect "nothing found" 1 "No tests found in $work with \"zebra\" in the name" zebra
(cd src/deep && "$inca" test nests) >said || { echo "FAILED: from within the project"; cat said; exit 1; }

# Choosing other tests, or none of the code changing, builds nothing.
"$inca" test adds --verbose >said
if grep -q '^compiled\|^checked' said; then echo "FAILED: another choice was built"; cat said; exit 1; fi
sed -i.bak 's/a + b/b + a/' src/add.do; rm src/add.do.bak
"$inca" test adds --verbose >said
[ "$(grep -c '^compiled' said)" = 1 ] || { echo "FAILED: an edit compiled more than its file"; cat said; exit 1; }

# A name must reach the program unharmed.
mkdir 'src/odd ${name}'
echo 'export function testOdd(): none { }' >'src/odd ${name}/a "b".test.do'
expect "an odd path" 0 "Running 1 test
Tests finished: 1 passed, 0 failed" testOdd
rm -r 'src/odd ${name}'

cat >src/mocked.test.do <<'DO'
mock import for "./add" { "./x" => "./y" }
export function testMocked(): none { }
DO
expect "mock import" 1 "src/mocked.test.do:1:1: error: \"mock import\" is not supported; give the code under test its dependency as an interface or a function" mocked
echo 'export function testBroken(n: int): none { }' >src/mocked.test.do
expect "a test with parameters" 1 "src/mocked.test.do:1:8: error: The test \"testBroken\" must not have parameters" adds
echo "passed: inca test"
