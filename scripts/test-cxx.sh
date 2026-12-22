#!/bin/sh
# Edits a program with C++ code, and checks which files each edit recompiles.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/inca-cxx.XXXXXX")
trap 'rm -rf "$work"' EXIT
cp "$root"/tests/samples/cxx/*.* "$work"
cd "$work"
# expect <edit> <file>...: builds, and compares the files it compiled.
expect() {
  edit=$1; shift
  "$root/build/inca" build main.do -o out --verbose >log 2>&1 || { echo "FAILED: $edit"; cat log; exit 1; }
  compiled=$(sed -n 's/^compiled //p' log | sort | tr '\n' ' ')
  wanted=$(for file in "$@"; do echo "$file"; done | sort | tr '\n' ' ')
  [ "$compiled" = "$wanted" ] || { echo "FAILED: $edit compiled $compiled, not $wanted"; exit 1; }
  out/dev/program >said || { echo "FAILED: $edit: the program stopped"; exit 1; }
}
"$root/build/inca" build main.do -o out >/dev/null
expect "no edit"
out/dev/program >before
perl -0pi -e 's/println\("/println("changed /' main.do
expect "a function body" main
echo '// changed' >>shop.hpp
expect "the C++ header" native_1bridge
echo '// changed' >>native.do
expect "a comment beside the imports"
perl -0pi -e 's/import class Item (from "shop.hpp" as shop::Item) /import class Item $1 implements Named /; s/^/import { Named } from ".\/named"\n/' native.do
echo 'export interface Named { name(): string }' >named.do
perl -0pi -e 's/interface Named \{.*?\n/import { Named } from ".\/named"\n/; s/class Label .*?\n//; s/Label \{ item \}/item/' main.do
"$root/build/inca" build main.do -o out >log 2>&1 || { echo "FAILED: a C++ class behind an interface"; cat log; exit 1; }
out/dev/program >implementing
cmp -s said implementing || { echo "FAILED: a C++ class behind an interface prints something else"; diff said implementing; exit 1; }
if cmp -s before said; then echo "FAILED: the edit did not reach the program"; exit 1; fi
echo "passed: edits around C++"
