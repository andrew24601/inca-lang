#!/bin/sh
# Runs the compiler's own unit tests as an Inca program.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
compiler=${INCA_COMPILER:-$root/build/inca}
work="$root/build/self-tests"
mkdir -p "$work"
main="$work/main.do"
total=0
: >"$work/imports"; : >"$work/calls"
for file in $(cd src && find . -name '*.test.do' | sed 's|^\./||' | sort); do
  names=$(sed -n 's/^export function \(test[A-Za-z0-9_]*\)(.*/\1/p' "src/$file")
  for name in $names; do
    total=$((total + 1))
    echo "import { $name as t$total } from \"../../src/${file%.do}\"" >>"$work/imports"
    echo "  println(\"$file $name\"); t$total()" >>"$work/calls"
  done
done
{ cat "$work/imports"; echo "function main(): none {"; cat "$work/calls"; echo "}"; } >"$main"
export INCA_CFLAGS="${INCA_CFLAGS--g -fsanitize=address,undefined -fno-sanitize-recover=undefined}"
if "$compiler" run "$main" -o "$work/program" >"$work/out" 2>"$work/errors" && [ "$(wc -l <"$work/out" | tr -d ' ')" = "$total" ]; then
  echo "self-compiled unit tests: $total passed"
else
  echo "FAILED:"; grep -E "error:" "$work/out" | head -5; tail -1 "$work/out"; head -${INCA_LINES:-40} "$work/errors"; exit 1
fi
