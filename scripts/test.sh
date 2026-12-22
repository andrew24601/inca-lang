#!/bin/sh
# Runs every check. The groups are independent, so they run side by side.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
logs=$(mktemp -d "${TMPDIR:-/tmp}/inca-test.XXXXXX")
trap 'rm -rf "$logs"' EXIT

groups="unit layouts runtime samples"
doof test . >"$logs/unit" 2>&1 & unit=$!
scripts/test-layouts.sh >"$logs/layouts" 2>&1 & layouts=$!
scripts/test-runtime.sh >"$logs/runtime" 2>&1 & runtime=$!
scripts/test-samples.sh >"$logs/samples" 2>&1 & samples=$!

failed=""
for group in $groups; do
  eval "process=\$$group"
  wait "$process" || failed="$failed $group"
done
# Progress bars rewrite one line; keep only real output.
for group in $groups; do echo "== $group"; tr '\r' '\n' <"$logs/$group" | grep -v '^\[' || true; done
if [ -n "$failed" ]; then echo "FAILED:$failed"; exit 1; fi
echo "all passed"
