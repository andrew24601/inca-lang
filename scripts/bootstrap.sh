#!/bin/sh
# Builds build/inca from the source, with nothing but a C compiler. The C code
# of an earlier Inca is in bootstrap/seed.tar.xz; it is compiled once, and that
# compiler then builds the present one.
#   INCA_BOOTSTRAP=<inca> scripts/bootstrap.sh    begins with another compiler
# The source may use only what the seed understands. scripts/update-seed.sh
# replaces the seed when it needs more.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
mkdir -p build

first=${INCA_BOOTSTRAP:-}
if [ -z "$first" ]; then
  # Each seed has its own directory, which appears only when it is complete.
  seed="$root/build/seed-$(cksum <bootstrap/seed.tar.xz | tr ' ' '-')"
  if [ ! -x "$seed/inca" ]; then
    work=$(mktemp -d "$root/build/seed.XXXXXX")
    trap 'rm -rf "$work"' EXIT
    tar -C "$work" -xJf bootstrap/seed.tar.xz
    # The options of src/build/build.do, but for the optimization.
    (cd "$work/seed/c" && ls ./*.c | xargs -P 8 -n 8 "${CC:-cc}" -std=c11 -I . -I .. -fwrapv -fno-strict-aliasing -O1 -c)
    stack=; [ "$(uname)" != Darwin ] || stack=-Wl,-stack_size,0x10000000
    (cd "$work/seed" && "${CC:-cc}" $stack -o inca c/*.o -lm -pthread && rm c/*.o)
    rm -rf "$seed"
    mv "$work/seed" "$seed"
  fi
  first="$seed/inca"
fi

# It follows a program's structure with recursion; see DEEPEST in the parser.
[ "$(uname)" != Darwin ] || export INCA_LDFLAGS="${INCA_LDFLAGS:-} -Wl,-stack_size,0x10000000"
"$first" build src/cli.do -o build/compiler

# The compiler finds its resources beside it. What is the same stays as it is,
# so that builds that used it stay up to date.
for part in runtime std; do
  diff -r -q "$part" "build/$part" >/dev/null 2>&1 || { rm -rf "build/$part"; cp -R "$part" "build/$part"; }
done
if ! cmp -s build/compiler/dev/program build/inca; then
  cp build/compiler/dev/program build/inca.new
  mv -f build/inca.new build/inca
fi
