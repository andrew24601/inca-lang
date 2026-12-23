#!/bin/sh
# Runs doof's own tests of its standard library against Inca's, under
# sanitizers and with a check that no object is left alive. With --doof they
# run under doof instead, which shows that the tests themselves are right. That
# leaves out those of what differs on purpose; see spec/standard-library.md.
#   scripts/test-std.sh [--doof] [name...]
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
with=inca
# Every case must say its message and stop the program.
panics() {
  cp tests/std/panics/main.do "$work"
  cd "$work"
  if [ "$with" = doof ]; then doof build main.do -o doof-main; else "$compiler" build main.do -o inca-main; fi >main.log 2>&1 ||
    { echo "FAILED: panics"; head -25 main.log; return 1; }
  program=$(find "$with-main" -type f -perm -u+x ! -name '*.o' ! -name '*.dylib' | head -1)
  count=$("$program") case=0 wrong=0
  while [ "$case" -lt "$count" ]; do
    if ( "$program" "$case" >said 2>stopped; exit $? ) 2>/dev/null; then echo "NO PANIC: $(cat said)"; wrong=1
    elif ! grep -qF -- "$(head -1 said)" stopped; then echo "WRONG PANIC: $(cat said stopped)"; wrong=1; fi
    case=$((case + 1))
  done
  [ "$wrong" = 0 ] && echo "passed: panics ($count cases)"
}
# Builds a program and runs it, checking it and the compiler for leaks. Tests
# that say "// Cycles:" and why they leave objects behind are not checked.
run_checked() {
  leaks=1; if grep -q '^// Cycles:' tests.do; then leaks=; fi
  INCA_CHECK_LEAKS=1 "$compiler" build "$1" -o "$2" >&2 && INCA_CHECK_LEAKS=$leaks "$2/dev/program"
}
# Two programs that compete for the same file.
locking() {
  cp tests/std/locking/*.do "$work"
  cd "$work"
  for part in worker main; do
    if [ "$with" = doof ]; then doof build $part.do -o "doof-$part"; else "$compiler" build $part.do -o "inca-$part"; fi >"$part.log" 2>&1 ||
      { echo "FAILED: locking"; head -25 "$part.log"; return 1; }
  done
  program() { find "$with-$1" -type f -perm -u+x ! -name '*.o' ! -name '*.dylib' | head -1; }
  if INCA_CHECK_LEAKS=1 "$(program main)" "$work/$(program worker)" >out 2>&1; then echo "passed: locking"; else
    echo "FAILED: locking"; cat out; return 1; fi
}
if [ "${1:-}" = --doof ]; then with=doof; shift; fi
if [ "${1:-}" = --one ]; then
  with=$2; name=$3
  case "$(uname) $name" in
    Darwin*) ;;
    *" image"|*" http"|*" game"*) echo "skipped: $name needs macOS or iOS"; exit ;;
  esac
  work="${INCA_WORK:-$root/build/std-tests}/$name"
  # The tests write into build/tests of the directory they run in.
  mkdir -p "$work/build/tests"
  compiler=${INCA_COMPILER:-$root/build/inca}
  if [ "$name" = locking ] || [ "$name" = panics ]; then "$name"; exit; fi
  cp "tests/std/$name.do" "$work/tests.do"
  # What the tests read, by paths relative to the directory they run in.
  cp -R tests/std/files/. "$work"
  tests=$(sed -n 's/^export function \(test[A-Za-z0-9_]*\).*/\1/p' "tests/std/$name.do")
  {
    echo "import { $(echo $tests | sed 's/ /, /g') } from \"./tests\""
    echo "function main(): none {"
    for test in $tests; do echo "  $test()"; echo "  println(\"$test\")"; done
    echo "}"
  } >"$work/main.do"
  cd "$work"
  export INCA_CFLAGS="-g -Wall -Wextra -Werror -Wno-unused -Wno-unused-parameter -fsanitize=address,undefined -fno-sanitize-recover=undefined"
  # Its caught panics abandon objects, which the leak sanitizer that Linux has reports.
  [ "$name" != assert ] || export ASAN_OPTIONS="${ASAN_OPTIONS:+$ASAN_OPTIONS:}detect_leaks=0"
  status=0
  if [ "$with" = doof ]; then doof run "$work/main.do" -o "$work/doof" >"$work/out" 2>"$work/err" || status=$?
  else run_checked "$work/main.do" "$work/inca" >"$work/out" 2>"$work/err" || status=$?; fi
  count=$(echo $tests | wc -w | tr -d ' ')
  if [ "$status" = 0 ] && [ "$(grep -c '^test' "$work/out")" = "$count" ]; then echo "passed: $name ($count tests)"; else
    echo "FAILED: $name (exit $status after $(grep '^test' "$work/out" | tail -1))"
    grep -v '^test' "$work/out" | head -20 || true
    head -${INCA_LINES:-25} "$work/err"
    exit 1
  fi
  exit
fi
[ "${INCA_SKIP_BUILD:-}" ] || [ "$with" = doof ] || scripts/bootstrap.sh
[ $# -gt 0 ] || [ "$with" = inca ] || set -- $(cd tests/std && ls *.do | grep -v -e before_1901 -e fs_streams -e game_event_early -e '^os\.do' | sed 's/\.do$//') locking panics
[ $# -gt 0 ] || set -- $(cd tests/std && ls *.do | sed 's/\.do$//') locking panics
printf '%s\n' "$@" | xargs -P "${INCA_TEST_JOBS:-6}" -n 1 "$0" --one "$with"
