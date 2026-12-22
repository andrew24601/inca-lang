#!/bin/sh
# Runs every sample under doof and under Inca, and compares output and exit
# code. Inca runs use sanitizers and must leave no object alive.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
[ "${INCA_SKIP_BUILD:-}" ] || doof build . >/dev/null
work="$root/build/samples"
mkdir -p "$work"
export INCA_CHECK_LEAKS=1
export INCA_CFLAGS="-g -Wall -Wextra -Werror -Wno-unused -Wno-unused-parameter -fsanitize=address,undefined -fno-sanitize-recover=undefined"

one() {
  name=$1
  source="tests/samples/$name/main.do"
  if [ -f "tests/samples/$name/expected.txt" ]; then
    cp "tests/samples/$name/expected.txt" "$work/$name.expected"
  else
    expect_doof
  fi
  status=0
  build/inca run "$source" -o "$work/inca-$name" >"$work/$name.actual" 2>"$work/$name.errors" || status=$?
  echo "exit $status" >>"$work/$name.actual"
  if cmp -s "$work/$name.expected" "$work/$name.actual"; then echo "same output: $name"; else
    echo "DIFFERENT: $name"
    diff "$work/$name.expected" "$work/$name.actual" | head -20
    head -20 "$work/$name.errors"
    return 1
  fi
}

# A failing program must print what came before, name its message, and abort.
panic() {
  name=$1
  message=$(sed -n '1s|^// ||p' "tests/panics/$name.do")
  if build/inca run "tests/panics/$name.do" -o "$work/panic-$name" >"$work/$name.out" 2>"$work/$name.err"; then
    echo "NO PANIC: $name"; return 1
  fi
  if [ "$(cat "$work/$name.out")" = before ] && grep -qF "panic: $name.do:" "$work/$name.err" && grep -qF "$message" "$work/$name.err"; then
    echo "panics: $name"; else echo "WRONG PANIC: $name"; cat "$work/$name.out" "$work/$name.err"; return 1
  fi
}

expect_doof() {
  # doof's answer only changes with the sample or with doof itself.
  key=$(cat "$(command -v doof)" tests/samples/"$name"/*.do $(find "tests/samples/$name" -mindepth 2 -name '*.do') | shasum | cut -c1-40)
  if [ "$(cat "$work/$name.key" 2>/dev/null)" != "$key" ]; then
    status=0
    doof run "$source" -o "$work/doof-$name" >"$work/$name.expected" 2>"$work/$name.doof-errors" || status=$?
    grep -v '^Waiting for project build lock' "$work/$name.expected" >"$work/$name.lines" || true
    mv "$work/$name.lines" "$work/$name.expected"
    echo "exit $status" >>"$work/$name.expected"
    echo "$key" >"$work/$name.key"
  fi
}

case "${1:-}" in
  "") ;;
  *.do) panic "$(basename "$1" .do)"; exit ;;
  *) one "$1"; exit ;;
esac
{ ls tests/samples; ls tests/panics; } | INCA_SKIP_BUILD=1 xargs -P "${INCA_TEST_JOBS:-6}" -n 1 "$0"
