#!/bin/sh
# Runs `inca package` on small projects that it writes, and checks the results.
# Nothing is sent to Apple: a stand-in for xcrun answers instead.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
inca=${INCA_COMPILER:-$root/build/inca}
work=$(mktemp -d "${TMPDIR:-/tmp}/inca-package.XXXXXX")
trap 'rm -rf "$work"' EXIT
work=$(cd "$work" && pwd -P)
fail() { echo "FAILED: $1"; [ ! -f "$work/said" ] || cat "$work/said"; exit 1; }
package() { "$inca" package "$@" >"$work/said" 2>&1; }
# refuses <what> <text> <argument>...
refuses() {
  what=$1 text=$2; shift 2
  if package "$@"; then fail "$what was accepted"; fi
  grep -qF -- "$text" "$work/said" || fail "$what: it did not say \"$text\""
}

# ---- A program ---------------------------------------------------------------

mkdir -p "$work/tool/src" "$work/tool/data/deep" "$work/tool/web"
cd "$work/tool"
cat >src/main.do <<'DO'
import { readTextResource } from "std/fs"
import { workingName } from "./name"
function main(arguments: string[]): none {
  println("${workingName()} ${arguments} ${readTextResource("data/deep/word.txt")!.trim()} ${readTextResource("site/page.html")!.trim()}")
}
DO
echo 'export function workingName(): string => "tool"' >src/name.do
echo hello >data/deep/word.txt; echo page >web/page.html; echo old >data/old.txt; echo no >data/.DS_Store
printf '#!/bin/sh\necho ran\n' >data/run.sh; chmod +x data/run.sh
manifest() { echo "{ \"name\": \"team/tool\", \"build\": { \"entry\": \"src/main.do\" }, \"resources\": [$1] }" >doof.json; }
mkdir "$work/shared"; echo linked >"$work/shared/far.txt"; ln -s "$work/shared" linked
manifest '"data", "linked", { "from": "web", "to": "./site" }'
package || fail "a program"
mv "$work/tool/dist" "$work/elsewhere"
[ "$(cd / && "$work/elsewhere/team-tool" a b)" = "tool [a, b] hello page" ] || fail "the program elsewhere"
[ "$("$work/elsewhere/data/run.sh")" = ran ] || fail "a resource that can be run"
[ "$(cat "$work/elsewhere/linked/far.txt")" = linked ] && [ ! -L "$work/elsewhere/linked" ] || fail "a linked directory"
[ ! -e "$work/elsewhere/data/.DS_Store" ] || fail "a file of Finder's was packaged"

[ "$(wc -c <"$work/elsewhere/team-tool")" -lt "$(wc -c <build/inca-package/release/program)" ] || fail "the program was not stripped"

# What the last package left behind goes, and nothing else does.
package || fail "a second time"
cp doof.json kept.json; echo '{ "name": "..", "build": { "entry": "src/main.do" } }' >doof.json
refuses "a name that is a directory" '".." in doof.json cannot name a program'
mv kept.json doof.json
echo mine >dist/data/mine.txt; rm data/old.txt
package src || fail "from within the project"
[ ! -e dist/data/old.txt ] && [ -e dist/data/mine.txt ] && [ -e dist/data/deep/word.txt ] || fail "what is left in dist"
package --distdir "$work/other" || fail "another place"
[ -x "$work/other/team-tool" ] && [ -e dist/data/deep/word.txt ] || fail "what is in another place"
echo 'function main(): none { println("second") }' >src/second.do
package src/second.do || fail "another program"
[ "$(dist/second)" = second ] && [ -x dist/team-tool ] || fail "two programs in one place"

manifest '"missing"'; refuses "a missing resource" '"missing" does not exist'
manifest '"../elsewhere"'; refuses "a resource outside" 'leads out of the project'
manifest '{ "from": "data", "to": "../x" }'; refuses "a place outside" 'leads out of the project'
manifest '"data", { "from": "data", "to": "data" }'; refuses "two for one place" 'Two resources would both be'
manifest '"web/*.html"'; refuses "a pattern" 'is a pattern'
echo '{' >doof.json; refuses "a damaged manifest" 'doof.json'
mkdir "$work/bare"; echo 'function main(): none { println("bare") }' >"$work/bare/hi.do"
refuses "no manifest" 'There is no doof.json' "$work/bare"
package "$work/bare/hi.do" || fail "a file by itself"
refuses "a kind of signing that makes no difference" 'not "maybe"' "$work/bare/hi.do" --macos-signing maybe
[ "$("$work/bare/dist/hi")" = bare ] || fail "a program without a manifest"
echo 'function main(): none { println(1 + "a" * 2) }' >"$work/bare/hi.do"
if package "$work/bare/hi.do"; then fail "a program with errors was packaged"; fi

[ "$(uname)" = Darwin ] || { echo "passed: inca package (programs)"; exit 0; }

# ---- An application ----------------------------------------------------------

mkdir -p "$work/app/art" "$work/home"
cd "$work/app"
echo iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAAGUlEQVR42mM4YaPxnxLMMGrAqAGjBgwXAwBVmSsfKvIxsAAAAABJRU5ErkJggg== | base64 -D >art/icon.png
echo resource >art/word.txt
cat >main.do <<'DO'
import { readTextResource } from "std/fs"
import { dataDirectory, resourcesDirectory } from "std/path"
function main(): none {
  println(resourcesDirectory()!)
  println(readTextResource("art/word.txt")!.trim())
  println(dataDirectory()!)
  println(dataDirectory("some.other").isFailure())
}
DO
app() { cat >doof.json <<JSON
{ "name": "My App", "version": "1.2 b", "target": "macos-app", "resources": ["art"], "icon": "art/icon.png",
  "build": { "executable": "MyApp", "title": "Me & <You>", "macosApp": { "minimumSystemVersion": "12.0"$1 }, "package": { "macos": { $2 } } } }
JSON
}
app ', "infoPlist": { "NSCameraUsageDescription": "To \"see\" & save", "Deep": { "List": [1, 2.5, true, "x"] } }' '"signing": "ad-hoc"'
package || fail "an application"
mkdir "$work/opened"; ditto -x -k dist/MyApp-1.2-b-macos.zip "$work/opened" || fail "the archive"
bundle="$work/opened/MyApp.app"
codesign --verify --deep --strict "$bundle" || fail "the signature"
get() { plutil -extract "$1" raw -o - "$bundle/Contents/Info.plist"; }
[ "$(get CFBundleIdentifier) $(get CFBundleName) $(get CFBundleShortVersionString) $(get LSMinimumSystemVersion)" = "dev.doof.my-app Me & <You> 1.2 b 12.0" ] || fail "Info.plist"
[ "$(get NSCameraUsageDescription) $(get Deep.List.1) $(get Deep.List.2)" = 'To "see" & save 2.500000 true' ] || fail "what is added to Info.plist"
otool -l "$bundle/Contents/MacOS/MyApp" | grep -q 'minos 12.0' || fail "the oldest system"
[ -s "$bundle/Contents/Resources/MyApp.icns" ] || fail "the icon"
HOME="$work/home" "$bundle/Contents/MacOS/MyApp" >"$work/said"
[ "$(cat "$work/said")" = "$bundle/Contents/Resources
resource
$work/home/Library/Application Support/dev.doof.my-app
true" ] || fail "what the application finds"

package --macos-sandbox || fail "a sandbox"
codesign -d --entitlements - --xml build/inca-package/MyApp.app 2>/dev/null | grep -q app-sandbox || fail "the sandbox is not there"
printf '<plist version="1.0"><dict><key>com.apple.security.network.client</key><true/></dict></plist>' >mine.plist
package --macos-sandbox --macos-entitlements mine.plist || fail "entitlements"
codesign -d --entitlements - --xml build/inca-package/MyApp.app 2>/dev/null >"$work/said"
grep -q app-sandbox "$work/said" && grep -q network.client "$work/said" || fail "entitlements that were given"
printf '<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><false/></dict></plist>' >mine.plist
refuses "a sandbox turned off" 'turns the sandbox off' --macos-sandbox --macos-entitlements mine.plist

app ', "infoPlist": { "CFBundleName": "x" }' ''; refuses "a key of Inca's own" 'cannot set CFBundleName'
app ', "embeddedLibraries": [{ "library": "x" }]' ''; refuses "libraries" 'are not supported'
app '' '"signing": "maybe"'; refuses "a kind of signing" 'not "maybe"'
refuses "ad hoc with a profile" 'cannot be notarized' --macos-signing ad-hoc --macos-notary-profile p

# The identity "-" is that of ad hoc signing, so this needs no certificate.
mkdir "$work/tools"
cat >"$work/tools/xcrun" <<'SH'
#!/bin/sh
echo "$@" >>"$NOTARY_LOG"
[ "$1 $2" = "notarytool submit" ] || exit 0
[ -f "$3" ] || exit 1
echo "working on it"; echo "{ \"id\": \"77\", \"status\": \"$NOTARY_STATUS\", \"message\": \"done\" }"
SH
printf '#!/bin/sh\nexit 0\n' >"$work/tools/spctl"; chmod +x "$work/tools/"*
export PATH="$work/tools:$PATH" NOTARY_LOG="$work/log" NOTARY_STATUS=Accepted
app '' '"identity": "-", "notaryProfile": "mine"'
package || fail "notarizing"
grep -q 'It is notarized' "$work/said" && [ -f dist/MyApp-1.2-b-macos.zip ] || fail "a notarized package"
grep -q -- '--keychain-profile mine --wait' "$work/log" && grep -q 'stapler staple' "$work/log" || fail "what the notary was asked"
NOTARY_STATUS=Invalid; refuses "a package Apple refuses" 'notarytool log 77'
[ ! -e dist/MyApp-1.2-b-macos.zip ] || fail "a refused package was left"
app '' '"identity": "-"'
package || fail "without notarizing"
grep -q 'signed but not notarized' "$work/said" || fail "it did not warn that it is not notarized"

# ---- A program, signed -------------------------------------------------------

mkdir "$work/signed"
cd "$work/signed"
echo 'function main(): none { println("signed") }' >main.do
echo '{ "name": "signed" }' >doof.json
package || fail "a program for signing"
codesign --verify --strict dist/signed && codesign -dv dist/signed 2>&1 | grep -q 'Signature=adhoc' || fail "a program is signed ad hoc"
codesign -dv dist/signed 2>&1 | grep -q 'Identifier=dev.doof.signed$' || fail "the identifier of a program"
[ "$(dist/signed)" = signed ] || fail "the signed program"
grep -q 'notarized' "$work/said" && fail "a program signed ad hoc spoke of notarizing"
: >"$work/log"; NOTARY_STATUS=Accepted
package --sign --macos-sign-identity - --macos-notary-profile mine || fail "notarizing a program"
grep -q 'It is notarized. A Mac checks' "$work/said" || fail "a notarized program"
grep -q -- 'notarytool submit .*notarize.zip --keychain-profile mine' "$work/log" || fail "what the notary was asked for a program"
grep -q 'stapler' "$work/log" && fail "a program cannot be stapled"
codesign -dv dist/signed 2>&1 | grep -q 'adhoc,runtime)' || fail "a program for notarizing has the hardened runtime"
NOTARY_STATUS=Invalid; refuses "a program Apple refuses" 'notarytool log 77' --sign --macos-sign-identity - --macos-notary-profile mine
NOTARY_STATUS=Accepted
package --sign --macos-sign-identity - || fail "signing a program"
grep -q 'signed but not notarized' "$work/said" || fail "it did not warn that a program is not notarized"
refuses "a sandboxed program" 'Only an application' --sign --macos-sandbox
echo "passed: inca package"
