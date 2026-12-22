#!/bin/sh
# Builds the compiler with itself. The one that the seed built builds a second,
# and that builds a third from the same source. Both must be made of the same C, to
# the byte, and so must the samples whichever compiler generates them. The
# result, with its resources, is in build/self/compiler.
#   scripts/self-host.sh [--release]
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
[ "${INCA_SKIP_BUILD:-}" ] || scripts/bootstrap.sh
out="$root/build/self"
mkdir -p "$out"
work=$(mktemp -d "$out/work.XXXXXX")
trap 'rm -rf "$work"' EXIT
# Compilers need a deep stack; see DEEPEST in the parser. What they compile here
# is not linked, so the samples do without.
[ "$(uname)" != Darwin ] || export INCA_LDFLAGS="${INCA_LDFLAGS:-} -Wl,-stack_size,0x10000000"
option=${1:-}
mode=dev
[ "$option" != --release ] || mode=release

# Puts a compiler where its resources are, and lets it build the next one.
place="$work/compiler"
mkdir "$place"
cp -R runtime std "$place"
cp "${INCA_FIRST:-build/inca}" "$place/inca"
"$place/inca" build src/cli.do -o "$work/second" $option
programs="tests/samples/*/main.do tests/incremental/program/main.do bench/main.do"
generate() {
  for file in $programs; do
    "$place/inca" emit "$file" -o "$work/$1/$file"
    # The first line names the compiler that wrote it, by its file's times.
    state="$work/$1/$file/dev/units.txt"
    tail -n +2 "$state" >"$state.rest"
    rm "$state"
  done
}
generate first
rm "$place/inca"
cp "$work/second/$mode/program" "$place/inca"
"$place/inca" build src/cli.do -o "$work/third" $option
if ! diff -r -q "$work/second/$mode/c" "$work/third/$mode/c" -x '*.o' -x '*.d' >"$work/differences"; then
  echo "The self-built compiler generates different C:"; head -20 "$work/differences"; exit 1
fi
count=$(find "$work/third/$mode/c" -name '*.c' | wc -l | tr -d ' ')
rm "$place/inca"
cp "$work/third/$mode/program" "$place/inca"
generate self
samples=0
for file in $programs; do
  [ -n "$(ls "$work/self/$file/dev/c")" ] || { echo "Nothing was generated for $file"; exit 1; }
  samples=$((samples + 1))
done
diff -r -q "$work/first" "$work/self" || { echo "The compilers disagree about these programs"; exit 1; }
mkdir -p "$out/compiler"
cp -R "$place/." "$out/compiler"
echo "self-hosted: $count C files, identical when built by itself; $samples programs compile the same"
