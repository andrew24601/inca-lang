#!/bin/sh
# Runs every check. The groups are independent, so they run side by side.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
logs=$(mktemp -d "${TMPDIR:-/tmp}/inca-test.XXXXXX")
trap 'rm -rf "$logs"' EXIT

doof test . >"$logs/unit" 2>&1 & unit=$!
"$root/scripts/test-layouts.sh" >"$logs/layouts" 2>&1 & layouts=$!

status=0
wait "$unit" || status=1
wait "$layouts" || status=1
# Progress bars rewrite one line; keep only real output.
for group in unit layouts; do echo "== $group"; tr '\r' '\n' <"$logs/$group" | grep -v '^\[' || true; done
exit $status
