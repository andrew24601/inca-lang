#!/bin/sh
# Runs the compiler's own unit tests as an Inca program, under sanitizers.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
export INCA_CFLAGS="${INCA_CFLAGS--g -fsanitize=address,undefined -fno-sanitize-recover=undefined}"
exec "${INCA_COMPILER:-$root/build/inca}" test src -o build/self-tests
