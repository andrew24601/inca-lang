#!/bin/sh
# Replaces bootstrap/seed.tar.xz with the C code of the present compiler, its
# standard library and its runtime. Needed before the compiler's source, or
# std/, uses something that the old seed does not understand. The compiler must
# first build itself to the same C code; see scripts/self-host.sh.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
scripts/self-host.sh
work=$(mktemp -d "$root/build/seed.XXXXXX")
trap 'rm -rf "$work"' EXIT
compiler="$root/build/self/compiler"
"$compiler/inca" emit src/cli.do -o "$work/out"

seed="$work/seed"
mkdir -p "$seed/c" "$seed/host" bootstrap
cp "$work"/out/dev/c/*.[ch] "$seed/c"
cp -R std runtime "$seed"
cp src/host/native_host.h "$seed/host"
find "$seed" -name .DS_Store -delete
# The code includes the C files of std/ and src/host by their full paths.
for file in "$seed"/c/*; do
  sed -e "s|^#include \"$compiler/|#include \"|" -e "s|^#include \"$root/src/host/|#include \"host/|" "$file" >"$work/file"
  cat "$work/file" >"$file"
done
if grep -rlF "$root" "$seed"; then echo "update-seed: these files have paths of this computer" >&2; exit 1; fi

# The same content makes the same archive.
find "$seed" -exec touch -h -t 202001010000 {} +
(cd "$work" && find seed -type f | LC_ALL=C sort >files)
COPYFILE_DISABLE=1 tar -C "$work" --format ustar --uid 0 --gid 0 --uname '' --gname '' -cJf "$work/seed.tar.xz" -T "$work/files"
mv "$work/seed.tar.xz" bootstrap/seed.tar.xz
ls -l bootstrap/seed.tar.xz
