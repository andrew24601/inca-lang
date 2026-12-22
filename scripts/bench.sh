#!/bin/sh
# Incremental build benchmark. Usage: scripts/bench.sh [modules]
# INCA_BENCH_COMPILER names an already built compiler to use instead of an
# optimized one, for checking the recompiled sets and not the times.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
modules=${1:-2000}
[ "${INCA_SKIP_BUILD:-}" ] || scripts/bootstrap.sh
# Measure the optimized compiler, as a user would run it.
inca=${INCA_BENCH_COMPILER:-}
if [ -z "$inca" ]; then
  stack=; [ "$(uname)" != Darwin ] || stack=-Wl,-stack_size,0x10000000
  INCA_LDFLAGS="${INCA_LDFLAGS:-} $stack" build/inca package --distdir "$root/build/bench/compiler" >/dev/null
  inca="$root/build/bench/compiler/inca"
fi
build/inca build bench/main.do -o "$root/build/bench/runner"
work="$root/build/bench/$modules"
rm -rf "$work"
mkdir -p "$work"
"$root/build/bench/runner/dev/program" "$inca" "$work" "$modules"
