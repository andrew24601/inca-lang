#!/bin/sh
# Runs every check. The groups are independent, so they run side by side.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
logs=$(mktemp -d "${TMPDIR:-/tmp}/inca-test.XXXXXX")
trap 'rm -rf "$logs"' EXIT

# The samples and the benchmark both run this compiler.
scripts/bootstrap.sh >"$logs/build" 2>&1 || { cat "$logs/build"; exit 1; }

groups="layouts runtime samples std incremental random native runner package project selfhost selftests wasm ios"
INCA_SKIP_BUILD=1 scripts/test-layouts.sh >"$logs/layouts" 2>&1 & layouts=$!
scripts/test-runtime.sh >"$logs/runtime" 2>&1 & runtime=$!
INCA_SKIP_BUILD=1 scripts/test-samples.sh >"$logs/samples" 2>&1 & samples=$!
INCA_SKIP_BUILD=1 INCA_TEST_JOBS=4 scripts/test-std.sh >"$logs/std" 2>&1 & std=$!
INCA_SKIP_BUILD=1 INCA_BENCH_COMPILER="$root/build/inca" scripts/bench.sh 200 >"$logs/incremental" 2>&1 & incremental=$!
INCA_SKIP_BUILD=1 INCA_TEST_JOBS=4 scripts/test-incremental.sh 60 "$(date +%j)" >"$logs/random" 2>&1 & random=$!
scripts/test-native.sh >"$logs/native" 2>&1 & native=$!
scripts/test-runner.sh >"$logs/runner" 2>&1 & runner=$!
scripts/test-package.sh >"$logs/package" 2>&1 & package=$!
scripts/test-project.sh >"$logs/project" 2>&1 & project=$!
INCA_SKIP_BUILD=1 scripts/self-host.sh >"$logs/selfhost" 2>&1 & selfhost=$!
scripts/test-self.sh >"$logs/selftests" 2>&1 & selftests=$!
INCA_SKIP_BUILD=1 INCA_TEST_JOBS=4 scripts/test-wasm.sh >"$logs/wasm" 2>&1 & wasm=$!
INCA_SKIP_BUILD=1 INCA_TEST_JOBS=4 scripts/test-ios.sh >"$logs/ios" 2>&1 & ios=$!

failed=""
for group in $groups; do
  eval "process=\$$group"
  wait "$process" || failed="$failed $group"
done
# Progress bars rewrite one line; keep only real output.
for group in $groups; do echo "== $group"; tr '\r' '\n' <"$logs/$group" | grep -v '^\[' || true; done
if [ -n "$failed" ]; then echo "FAILED:$failed"; exit 1; fi
echo "all passed"
