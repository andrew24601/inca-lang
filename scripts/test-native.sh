#!/bin/sh
# Edits a program with C code, and checks which files each edit recompiles.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/inca-native.XXXXXX")
trap 'rm -rf "$work"' EXIT
cp -R "$root"/tests/samples/native/. "$work"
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
says() { grep -qx "$1" said || { echo "FAILED: $edit did not reach the program"; cat said; exit 1; }; }
"$root/build/inca" build main.do -o out >/dev/null
expect "no edit"
perl -0pi -e 's/println\(abs\(-4\)\)/println(abs(-5))/' main.do
expect "a function body" main
says 5
perl -pi -e 's/hello/goodbye/' lib/greet.c
expect "the C file" native_1lib_0greet_3c
says "goodbye again x1"
echo '// changed' >>lib/greet.h
expect "the C header" native_1lib_0greet_3c lib_0native_1native main_1native
echo '// changed' >>lib/native.do
expect "a comment beside the imports"
echo "passed: edits around C"
