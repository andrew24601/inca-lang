#!/bin/sh
# Incremental build benchmark. Usage: scripts/bench.sh [modules]
# INCA_BENCH_COMPILER names an already built compiler to use instead of an
# optimized one, for checking the recompiled sets and not the times.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
modules=${1:-2000}
# Measure the optimized compiler, as a user would run it. The runner is a
# separate build, so both compile at once.
inca=${INCA_BENCH_COMPILER:-$root/dist/inca}
if [ -z "${INCA_BENCH_COMPILER:-}" ]; then doof package . >/dev/null & else true & fi
compiler=$!
doof build bench/main.do -o "$root/build/bench/runner" >/dev/null & runner=$!
wait "$compiler"
wait "$runner"
work="$root/build/bench/$modules"
rm -rf "$work"
mkdir -p "$work"
"$root/build/bench/runner/inca" "$inca" "$work" "$modules"
