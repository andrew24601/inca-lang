#!/bin/sh
# Random edits, each built both on the previous result and from nothing.
# Usage: scripts/test-incremental.sh [edits per process] [seed]
# INCA_FUZZ_COMPILER names another compiler, such as a faster optimized one.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
[ "${INCA_SKIP_BUILD:-}" ] || doof build . >/dev/null
doof build tests/incremental/fuzz.do -o "$root/build/fuzz/runner" >/dev/null
edits=${1:-150}
first=${2:-1}
mkdir -p "$root/build/fuzz/work"
work=$(mktemp -d "$root/build/fuzz/work/XXXXXX")
trap 'rm -rf "$work"' EXIT
status=0
for index in 0 1 2 3 4 5; do echo "$work/$index $((first * 100 + index))"; done |
  xargs -P "${INCA_TEST_JOBS:-6}" -L 1 sh -c \
  '"$0" "$1" tests/incremental/program "$3" "$4" "$2"' "$root/build/fuzz/runner/inca" "${INCA_FUZZ_COMPILER:-$root/build/inca}" "$edits" || status=$?
exit "$status"
