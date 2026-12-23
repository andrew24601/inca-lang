#!/bin/sh
# Compiles random generated layouts with a real C compiler and runs them.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/inca-layouts.XXXXXX")
trap 'rm -rf "$work"' EXIT
jobs=${INCA_TEST_JOBS:-6}
cc=${CC:-clang}
flags="-std=c11 -Wall -Wextra -Werror -fno-strict-aliasing -I$root/runtime"

cd "$root"
[ "${INCA_SKIP_BUILD:-}" ] || scripts/bootstrap.sh
"${INCA_COMPILER:-build/inca}" run tests/layout-probe/main.do -o "$root/build/layout-probe" -- "$work/c"
cd "$work/c"

# The asserts in each header check offsets and sizes for the target CPU. Only
# macOS has the headers of both; elsewhere it is this computer's.
targets="arm64-apple-macos13 x86_64-apple-macos13"
[ "$(uname)" = Darwin ] || targets=$(uname -m)
for target in $targets; do
  option="-target $target"; [ "$(uname)" = Darwin ] || option=
  ls ./*.c | xargs -P "$jobs" -n 8 "$cc" $flags $option -fsyntax-only
  echo "$target: $(ls ./*.c | wc -l | tr -d ' ') files match their layouts"
done

# Prove the asserts can fail: shift one field and expect a rejection.
sed 's/_gap0\[\([0-9]*\)\]/_gap0[\18]/' p0_consumer0.h > shifted.h
if cmp -s p0_consumer0.h shifted.h; then echo "no gap to shift" >&2; exit 1; fi
if "$cc" $flags -fsyntax-only -x c shifted.h 2>/dev/null; then
  echo "a shifted field was not detected" >&2; exit 1
fi
echo "shifted field: rejected as expected"

ls ./*.c | xargs -P "$jobs" -n 8 "$cc" $flags -g -O1 -fsanitize=address,undefined -c
"$cc" -fsanitize=address,undefined ./*.o -o probe
./probe
