#!/bin/sh
# Runs the compiler's own unit tests as an Inca program, under sanitizers and
# with a check that no object is left alive.
set -eu
export INCA_CHECK_LEAKS=1
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
export INCA_CFLAGS="${INCA_CFLAGS--g -fsanitize=address,undefined -fno-sanitize-recover=undefined}"
[ "$(uname)" != Darwin ] || export INCA_LDFLAGS="${INCA_LDFLAGS:-} -Wl,-stack_size,0x10000000"
# Elsewhere the stack is not the linker's to set, and sanitizers need a deep one.
[ "$(uname)" = Darwin ] || ulimit -s 262144
exec "${INCA_COMPILER:-$root/build/inca}" test src -o build/self-tests
