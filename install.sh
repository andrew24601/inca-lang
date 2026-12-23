#!/bin/sh
# Installs Inca into ~/.inca, or $INCA_HOME:
#
#   ~/.inca/versions/<version>/   the compiler, std/ and runtime/
#   ~/.inca/current               link to the version in use
#   ~/.inca/bin/inca              link to current/inca; put ~/.inca/bin on PATH
#
#   ./install.sh                          from an unpacked release, install it
#                                         from the source, build and install it
#   install.sh inca-0.0.2-macos-arm64.tar.gz
#                                         install an archive; a .sha256 file
#                                         beside it is checked if there is one
#
# Installing a version again replaces it. Older versions are kept; switch back
# by running install.sh from one, or delete them from ~/.inca/versions.
set -eu
fail() { echo "install: $1" >&2; exit 1; }

home=${INCA_HOME:-$HOME/.inca}
case "$home" in /*) ;; *) fail "INCA_HOME must be an absolute path" ;; esac
home=${home%/}
[ -n "$home" ] || fail "refusing to install into /"
[ "$(uname -s)/$(uname -m)" = Darwin/arm64 ] || echo "install: warning: Inca is only released for macOS on arm64" >&2

mkdir -p "$home/versions" "$home/bin"
work=$(mktemp -d "$home/versions/.install.XXXXXX")
trap 'rm -rf "$work"' EXIT

# Where the release to install is.
if [ $# -gt 1 ]; then fail "usage: install.sh [archive.tar.gz]"; fi
if [ $# -eq 1 ]; then
  archive=$1
  [ -f "$archive" ] || fail "cannot find $archive"
  if [ -f "$archive.sha256" ]; then
    expected=$(cut -d ' ' -f 1 <"$archive.sha256")
    actual=$(shasum -a 256 "$archive" | cut -d ' ' -f 1)
    [ "$expected" = "$actual" ] || fail "$archive does not match $archive.sha256"
  fi
  tar -C "$work" -xzf "$archive"
  set -- "$work"/inca-*
  [ $# -eq 1 ] && [ -d "$1" ] || fail "$archive is not an Inca release"
  source=$1
else
  source=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
  # This is the source and not a release, so there is no compiler yet. It is
  # packaged apart from build/inca-release, where a signed release may be.
  if [ ! -e "$source/inca" ] && [ -f "$source/scripts/bootstrap.sh" ]; then
    echo "Building Inca from source"
    "$source/scripts/bootstrap.sh" || fail "cannot build Inca"
    stack=; [ "$(uname -s)" != Darwin ] || stack=-Wl,-stack_size,0x10000000
    # It follows a program's structure with recursion; see DEEPEST in the parser.
    INCA_LDFLAGS="${INCA_LDFLAGS:-} $stack" "$source/build/inca" package "$source" --distdir "$work/built" >"$work/said" 2>&1 ||
      { cat "$work/said" >&2; fail "cannot package Inca"; }
    for part in README.md LICENSE THIRD_PARTY.md install.sh; do cp "$source/$part" "$work/built/"; done
    source="$work/built"
  fi
fi
for part in inca std runtime; do [ -e "$source/$part" ] || fail "$source has no $part"; done

# Copy it in whole. A browser marks what it downloads, and macOS would stop the
# unsigned compiler with a prompt, so the copy loses that mark before it runs.
cp -R "$source" "$work/new"
xattr -dr com.apple.quarantine "$work/new" 2>/dev/null || true

# The compiler names its own version.
said=$("$work/new/inca" --version 2>/dev/null) || fail "$source/inca does not run here"
version=${said#inca }
case "$version" in ''|.|..|*[!A-Za-z0-9._-]*) fail "unexpected version \"$said\"" ;; esac

# Switch to it with links that are each replaced at once. Without its option, mv
# would follow the old link and put the new one in the directory it leads to.
replace() { if [ "$(uname -s)" = Darwin ]; then mv -fh "$1" "$2"; else mv -fT "$1" "$2"; fi; }
target="$home/versions/$version"
rm -rf "$work/old"
[ ! -e "$target" ] || mv "$target" "$work/old"
mv "$work/new" "$target"
ln -s "versions/$version" "$work/current"
replace "$work/current" "$home/current"
ln -s ../current/inca "$work/inca"
replace "$work/inca" "$home/bin/inca"

[ "$("$home/bin/inca" --version)" = "$said" ] || fail "$home/bin/inca does not run"
echo "Installed inca $version in $target"
case ":$PATH:" in
  *":$home/bin:"*) ;;
  *) echo "Add it to PATH, for example in ~/.zshrc:"
     echo "  export PATH=\"$home/bin:\$PATH\"" ;;
esac
