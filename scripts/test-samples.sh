#!/bin/sh
# Runs every sample, and compares its output and exit code with its expected.txt.
# They run under sanitizers and must leave no object alive. The samples with
# threads also run under the thread sanitizer.
#   scripts/test-samples.sh --doof    compares what an installed doof does with
#                                     them instead, but for deliberate differences
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
[ "${INCA_SKIP_BUILD:-}" ] || [ "${1:-}" = --doof ] || scripts/bootstrap.sh
# INCA_COMPILER names another one to test, such as the self-built.
compiler=${INCA_COMPILER:-$root/build/inca}
work=${INCA_WORK:-$root/build/samples}
mkdir -p "$work"
export INCA_CFLAGS="-g -Wall -Wextra -Werror -Wno-unused -Wno-unused-parameter -fsanitize=address,undefined -fno-sanitize-recover=undefined"

# Builds a program and runs it, checking it and the compiler for leaks.
run_checked() {
  INCA_CHECK_LEAKS=1 "$compiler" build "$1" -o "$2" >&2 && INCA_CHECK_LEAKS=1 "$2/dev/program"
}

one() {
  name=$1
  source="tests/samples/$name/main.do"
  expected "$name" >"$work/$name.expected"
  # Caught panics abandon objects, which the leak sanitizer that Linux has reports.
  case $name in async|completion|panics) export ASAN_OPTIONS="${ASAN_OPTIONS:+$ASAN_OPTIONS:}detect_leaks=0" ;; esac
  status=0
  run_checked "$source" "$work/inca-$name" >"$work/$name.actual" 2>"$work/$name.errors" || status=$?
  echo "exit $status" >>"$work/$name.actual"
  # Its caught panics leave objects behind, which must not go unsaid.
  if [ "$name" = panics ] && ! grep -q '^leak check skipped: ' "$work/$name.errors"; then
    echo "FAILED: panics: the leak check did not say that it was skipped"; return 1; fi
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

# The output, and then the exit code. That of std is long, and compressed.
expected() {
  if [ -f "tests/samples/$1/expected.txt.gz" ]; then gzip -dc <"tests/samples/$1/expected.txt.gz"; else cat "tests/samples/$1/expected.txt"; fi
}

with_doof() {
  wrong=0
  for name in $(ls tests/samples); do
    # These have what doof does not, or does otherwise; see spec/differences.md.
    case $name in arrays|isolated|limits|native|order|posting) continue ;; esac
    status=0
    doof run "tests/samples/$name/main.do" -o "$work/doof-$name" >"$work/$name.said" 2>"$work/$name.errors" || status=$?
    { grep -v '^Waiting for project build lock' "$work/$name.said" || true; echo "exit $status"; } >"$work/$name.doof"
    # Inca says more precisely what a "char" needs.
    expected "$name" | sed 's/expected a single character but/expected string but/' >"$work/$name.expected"
    if cmp -s "$work/$name.expected" "$work/$name.doof"; then echo "same output: $name"; else
      echo "DIFFERENT: $name"; diff "$work/$name.expected" "$work/$name.doof" | head -20; wrong=1; fi
  done
  return "$wrong"
}

case "${1:-}" in
  "") ;;
  --threads) threads; exit ;;
  --doof) with_doof; exit ;;
  *.do) panic "$(basename "$1" .do)"; exit ;;
  *) one "$1"; exit ;;
esac
{ echo --threads; ls tests/samples; ls tests/panics; } | INCA_SKIP_BUILD=1 xargs -P "${INCA_TEST_JOBS:-6}" -n 1 "$0"
