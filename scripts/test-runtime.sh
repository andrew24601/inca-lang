#!/bin/sh
# Tests the C runtime directly, under sanitizers.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/inca-runtime.XXXXXX")
trap 'rm -rf "$work"' EXIT
${CC:-clang} -std=c11 -g -Wall -Wextra -Werror -fwrapv -fno-strict-aliasing -fsanitize=address,undefined \
  -I"$root/runtime" "$root/tests/runtime_test.c" "$root/runtime/inca.c" -o "$work/runtime"
"$work/runtime"
