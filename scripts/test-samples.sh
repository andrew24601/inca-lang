#!/bin/sh
# Runs every sample under doof and under Inca, and compares output and exit
# code. Inca runs use sanitizers and must leave no object alive. The samples with
# threads also run under the thread sanitizer.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
[ "${INCA_SKIP_BUILD:-}" ] || doof build . >/dev/null
# INCA_COMPILER names another one to test, such as the self-built.
compiler=${INCA_COMPILER:-$root/build/inca}
work=${INCA_WORK:-$root/build/samples}
mkdir -p "$work"
export INCA_CFLAGS="-g -Wall -Wextra -Werror -Wno-unused -Wno-unused-parameter -fsanitize=address,undefined -fno-sanitize-recover=undefined"

# Builds a program and runs it, checking it for leaks. The compiler itself is
# not checked: its declarations refer to each other, and it frees none of that.
run_checked() {
  "$compiler" build "$1" -o "$2" >&2 && INCA_CHECK_LEAKS=1 "$2/dev/program"
}

one() {
  name=$1
  source="tests/samples/$name/main.do"
  if [ -f "tests/samples/$name/expected.txt" ]; then
    cp "tests/samples/$name/expected.txt" "$work/$name.expected"
  else
    expect_doof
  fi
  status=0
  run_checked "$source" "$work/inca-$name" >"$work/$name.actual" 2>"$work/$name.errors" || status=$?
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
  if run_checked "tests/panics/$name.do" "$work/panic-$name" >"$work/$name.out" 2>"$work/$name.err"; then
    echo "NO PANIC: $name"; return 1
  fi
  if [ "$(cat "$work/$name.out")" = before ] && grep -qF "panic: $name.do:" "$work/$name.err" && grep -qF "$message" "$work/$name.err"; then
    echo "panics: $name"; else echo "WRONG PANIC: $name"; cat "$work/$name.out" "$work/$name.err"; return 1
  fi
}

threads() {
  export INCA_CFLAGS="-g -fsanitize=thread" TSAN_OPTIONS=halt_on_error=1
  for name in async completion posting; do
    built=$work/threads-$name
    "$compiler" build "tests/samples/$name/main.do" -o "$built" >"$built.log" 2>&1 || { cat "$built.log"; return 1; }
    for count in 1 2 3 8 32; do
      status=0
      INCA_THREADS=$count "$built/dev/program" >"$built.out" 2>"$built.err" || status=$?
      # The first run has one thread. Later ones must do the same.
      [ "$count" = 1 ] && { cp "$built.out" "$built.expected"; first=$status; }
      if [ "$status" != "$first" ] || [ -s "$built.err" ] || ! cmp "$built.expected" "$built.out"; then
        echo "FAILED: $name with $count threads"; tail -40 "$built.err"; return 1; fi
    done
  done
  echo "same output: async, completion and posting with 1 to 32 threads"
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
  --threads) threads; exit ;;
  *.do) panic "$(basename "$1" .do)"; exit ;;
  *) one "$1"; exit ;;
esac
{ echo --threads; ls tests/samples; ls tests/panics; } | INCA_SKIP_BUILD=1 xargs -P "${INCA_TEST_JOBS:-6}" -n 1 "$0"
