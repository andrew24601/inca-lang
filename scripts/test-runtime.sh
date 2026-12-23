#!/bin/sh
# Tests the C runtime directly, under sanitizers. Those for memory and for
# threads cannot be combined, so there are two programs. The second one uses
# few and many threads, whatever this computer has.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/inca-runtime.XXXXXX")
trap 'rm -rf "$work"' EXIT
compile() {
  ${CC:-clang} -std=c11 -g -Wall -Wextra -Werror -fwrapv -fno-strict-aliasing "-fsanitize=$1" \
    -I"$root/runtime" "$root/tests/runtime_test.c" "$root/runtime/inca.c" -o "$work/$2" -lm -pthread
}
compile address,undefined memory & first=$!
compile thread threads
wait "$first"
"$work/memory"
INCA_THREADS=2 TSAN_OPTIONS=halt_on_error=1 "$work/threads" & first=$!
INCA_THREADS=16 TSAN_OPTIONS=halt_on_error=1 "$work/threads"
wait "$first"
