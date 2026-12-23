#!/bin/sh
# Builds for WebAssembly and runs the result in Node.js: every sample, doof's
# tests of the standard library, `inca test`, and a library that JavaScript
# calls. Without Emscripten and Node.js there is nothing to run.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
inca=${INCA_COMPILER:-$root/build/inca}
work=${INCA_WORK:-$root/build/wasm-tests}

# Every sample does what it does as a native program.
sample() {
  source=tests/samples/$1; built=$work/sample-$1
  "$inca" build "$source/main.do" -o "$built" --target wasm >"$built.log" 2>&1 || { echo "FAILED: $1"; head -20 "$built.log"; return 1; }
  if [ -f "$source/expected.txt.gz" ]; then gzip -dc <"$source/expected.txt.gz"; else cat "$source/expected.txt"; fi >"$built.expected"
  status=0
  INCA_CHECK_LEAKS=1 "$built/wasm/dev/program.js" >"$built.actual" 2>"$built.errors" || status=$?
  echo "exit $status" >>"$built.actual"
  # JavaScript does not call the war time of 1942 to 1945 summer time.
  if [ "$1" = std ]; then for file in "$built.expected" "$built.actual"; do sed -E '/^194[2-5]-/s/-04:00 (true|false)/-04:00 ?/' "$file" >"$file.same"; mv "$file.same" "$file"; done; fi
  if cmp -s "$built.expected" "$built.actual"; then echo "same output: $1"; else
    echo "DIFFERENT: $1"; diff "$built.expected" "$built.actual" | head -20; head -20 "$built.errors"; return 1; fi
}

std() {
  place=$work/std-$1
  mkdir -p "$place/build/tests"
  cp -R tests/std/files/. "$place"
  # File locks and other processes do not exist there.
  case $1 in
    fs_file) skipped='^test(FileCursorAndLifetime|FileLockAndAccessModes|FileTypedBlobCompatibility)$' ;;
    *) skipped='^$' ;;
  esac
  cp "tests/std/$1.do" "$place/tests.do"
  sed -n 's/^export function \(test[A-Za-z0-9_]*\).*/\1/p' "$place/tests.do" | grep -vE "$skipped" |
    sed 's/.*/import { & as run_& } from ".\/tests"; export function &(): none { run_&() }/' >"$place/$1.test.do"
  echo '{}' >"$place/doof.json"
  if (cd "$place" && "$inca" test --target wasm) >"$place.log" 2>&1; then echo "passed: std $1 ($(tail -1 "$place.log"))"; else
    echo "FAILED: std $1"; grep -v '^    at ' "$place.log" | head -20; return 1; fi
}

library() {
  rm -rf "$work/library"; cp -R tests/wasm "$work/library"
  cd "$work/library"
  export INCA_LDFLAGS=-sMAXIMUM_MEMORY=64MB
  "$inca" check >said 2>&1 && "$inca" build >>said 2>&1 && "$inca" package >>said 2>&1 || { echo "FAILED: library"; cat said; return 1; }
  for built in build/inca-program/wasm/dev/program.js dist/marks.js; do
    node use.js "./$built" >said 2>&1 && cmp -s expected.txt said || { echo "FAILED: library ($built)"; diff expected.txt said; return 1; }
  done
  # refuses <text> <source>: the library must not build, and say why.
  refuses() {
    printf '%s\n' "$2" >refused.inca
    if "$inca" build refused.inca --target wasm >said 2>&1; then echo "FAILED: this was accepted: $2"; return 1; fi
    grep -qF -- "$1" said || { echo "FAILED: it did not say \"$1\""; cat said; return 1; }
  }
  refuses 'refused.inca:2:8: error: "g" cannot be called from JavaScript: Set<int> has no JSON form' 'export function f(): int => 1
export function g(): Set<int> => [1]' || return 1
  refuses 'refused.inca:1:1: error: No C code that is part of the program defines "nope"' 'import function nope(): int
export function f(): int => nope()' || return 1
  refuses 'needs a main() function' 'function f(): int => 1' || return 1
  if "$inca" run >said 2>&1 || ! grep -q 'has no main() to run' said; then echo "FAILED: a library was run"; return 1; fi
  if EMCC=no-such "$inca" build --full -o other >said 2>&1 || ! grep -q no-such said; then echo "FAILED: no compiler"; return 1; fi
  echo "passed: library"
}

# A library that waits for JavaScript.
waiting() {
  node -e 'process.exit(WebAssembly.Suspending ? 0 : 1)' || { echo "skipped: waiting for JavaScript needs a newer Node.js"; return 0; }
  rm -rf "$work/waiting"; cp -R tests/wasm-waiting "$work/waiting"
  cd "$work/waiting"
  export INCA_LDFLAGS=-sMAXIMUM_MEMORY=64MB
  "$inca" build >said 2>&1 && "$inca" package >>said 2>&1 || { echo "FAILED: waiting"; cat said; return 1; }
  for built in build/inca-program/wasm/dev/program.js dist/waiting.js; do
    node use.js "./$built" 2>/dev/null >said && cmp -s expected.txt said || { echo "FAILED: waiting ($built)"; diff expected.txt said; return 1; }
  done
  # A header decides whether a function returns a promise, also in a later build.
  cat >hidden.c <<'C'
#include "hidden.h"
int32_t hidden(void) { return host_ask(); }
C
  cat >one.inca <<'INCA'
import function ask(): int from "hidden.h" as host_ask
export function f(): int => ask()
INCA
  cat >two.inca <<'INCA'
import function hidden(): int from "hidden.h"
export function f(): int => hidden()
INCA
  tell() { "$inca" build "$1" -o "$2" --target wasm >said 2>&1 && node -e "require('./$2/wasm/dev/program.js')({ ask: $3 }).then(async (l) => { const r = l.f(); console.log(r instanceof Promise, await r) }).catch((e) => console.log(e.message))" >said 2>&1; cat said; }
  header() { printf '#include "inca.h"\n%s(ask) int32_t host_ask(void);\nint32_t hidden(void);\n' "$1" >hidden.h; }
  header INCA_HOST
  [ "$(tell one.inca one '() => 5')" = "false 5" ] || { echo "FAILED: a function that does not wait"; cat said; return 1; }
  header INCA_HOST_ASYNC
  [ "$(tell one.inca one 'async () => 6')" = "true 6" ] || { echo "FAILED: one that now waits"; cat said; return 1; }
  # The compiler cannot see into C, so this fails, but with a reason.
  tell two.inca two 'async () => 6' | grep -q '"f" got to a function of INCA_HOST_ASYNC in a way that Inca did not see' || { echo "FAILED: waiting in C"; cat said; return 1; }
  echo "passed: waiting"
}

case "${1:-}" in
  "") ;;
  library|waiting) "$1"; exit ;;
  *) "$1" "$2"; exit ;;
esac
command -v "${EMCC:-emcc}" >/dev/null && command -v node >/dev/null || { echo "skipped: WebAssembly needs Emscripten and Node.js"; exit 0; }
[ "${INCA_SKIP_BUILD:-}" ] || scripts/bootstrap.sh
mkdir -p "$work"
{
  echo library; echo waiting
  for name in $(ls tests/samples); do echo "sample $name"; done
  # These need macOS, or other processes.
  for name in $(cd tests/std && ls *.do | grep -v -e '^game' -e '^http' -e '^image' -e '^os\.do' | sed 's/\.do$//'); do echo "std $name"; done
} | xargs -P "${INCA_TEST_JOBS:-6}" -L 1 "$0"
