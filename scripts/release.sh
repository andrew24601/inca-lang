#!/bin/sh
# Makes the archive that install.sh installs: an optimized compiler with its
# standard library and runtime, in build/inca-release/inca-<version>-macos-arm64.tar.gz,
# with a .sha256 file beside it. The version is the one in doof.json.
#   scripts/release.sh                 signed ad hoc, for trying out
#   scripts/release.sh --sign [--macos-sign-identity <name>] [--macos-notary-profile <profile>]
#                                      signed with a Developer ID, and notarized
#                                      if there is a profile; see `inca package`
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
fail() { echo "release: $1" >&2; exit 1; }

[ "$(uname -s)/$(uname -m)" = Darwin/arm64 ] || fail "only macOS on arm64 is released so far"
version=$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' doof.json)
echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || fail "doof.json has no version like 1.2.3"
grep -q "^readonly VERSION = \"$version\"\$" src/cli.do || fail "VERSION in src/cli.do is not $version, as in doof.json"

[ "${INCA_SKIP_BUILD:-}" ] || scripts/bootstrap.sh
name="inca-$version-macos-arm64"
out="$root/build/inca-release"
mkdir -p "$out"
work=$(mktemp -d "$out/work.XXXXXX")
trap 'rm -rf "$work"' EXIT

# It follows a program's structure with recursion; see DEEPEST in the parser.
export INCA_LDFLAGS="${INCA_LDFLAGS:-} -Wl,-stack_size,0x10000000"
# The packaged compiler is built by Inca, so it finds its resources through links.
if ! "${INCA_COMPILER:-build/inca}" package --distdir "$work/$name" "$@" >"$work/said" 2>&1; then
  cat "$work/said" >&2; fail "inca package failed"
fi
grep -v '^Package: ' "$work/said" || true
cp README.md LICENSE THIRD_PARTY.md install.sh "$work/$name/"
chmod 755 "$work/$name/inca" "$work/$name/install.sh"

# It must work from elsewhere, before anything is published.
said=$(cd / && "$work/$name/inca" --version)
[ "$said" = "inca $version" ] || fail "the packaged compiler says \"$said\""
mkdir "$work/hello"
printf 'function main(): none { println("hello") }\n' >"$work/hello/main.inca"
[ "$(cd / && "$work/$name/inca" run "$work/hello/main.inca")" = hello ] || fail "the packaged compiler cannot run a program"

archive="$name.tar.gz"
rm -f "$out/$archive" "$out/$archive.sha256"
COPYFILE_DISABLE=1 tar -C "$work" -czf "$out/$archive" "$name"
(cd "$out" && shasum -a 256 "$archive" >"$archive.sha256")
echo "$out/$archive"
