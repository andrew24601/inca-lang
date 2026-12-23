#!/bin/sh
# Builds for iOS. Runs every sample and an application on a simulator, and signs
# and packages an application with stand-ins for Apple's certificates. Without
# Xcode there is nothing to run.
#   INCA_SIMULATOR=<identifier>    uses this simulator, which must be running
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
inca=${INCA_COMPILER:-$root/build/inca}
work=${INCA_WORK:-$root/build/ios-tests}

sample() {
  source=tests/samples/$1; built=$work/sample-$1
  "$inca" build "$source/main.do" -o "$built" --target ios-app >"$built.log" 2>&1 || { echo "FAILED: $1"; head -20 "$built.log"; return 1; }
  if [ -f "$source/expected.txt.gz" ]; then gzip -dc <"$source/expected.txt.gz"; else cat "$source/expected.txt"; fi >"$built.expected"
  status=0
  SIMCTL_CHILD_INCA_CHECK_LEAKS=1 xcrun simctl spawn "$INCA_SIMULATOR" "$built/ios-simulator/dev/program" >"$built.actual" 2>"$built.errors" || status=$?
  echo "exit $status" >>"$built.actual"
  if cmp -s "$built.expected" "$built.actual"; then echo "same output: $1"; else
    echo "DIFFERENT: $1"; diff "$built.expected" "$built.actual" | head -20; head -20 "$built.errors"; return 1; fi
}

application() {
  rm -rf "$work/app"; cp -R tests/ios "$work/app"
  cd "$work/app"
  "$inca" run --ios-device "$INCA_SIMULATOR" -- one "two words" >said 2>errors || { echo "FAILED: application"; cat said errors; return 1; }
  # Apple's tool adds a line with the process.
  tr -d '\r' <said | grep -v '^dev\.doof\.touch: ' >actual || true
  cmp -s expected.txt actual || { echo "FAILED: application"; diff expected.txt actual; cat errors; return 1; }
  bundle=build/inca-program/ios-simulator/dev/touch.app
  [ -f "$bundle/Assets.car" ] && [ "$(plutil -extract MinimumOSVersion raw "$bundle/Info.plist")" = 16.0 ] || { echo "FAILED: the bundle"; return 1; }
  echo "passed: application"
}

# The tests of std/http, as Foundation is not the same there.
http() {
  mkdir -p "$work/http"; cp -R tests/std/files/http_server.* "$work/http"; cp tests/std/http.do "$work/http/tests.do"
  tests=$(sed -n 's/^export function \(test[A-Za-z0-9_]*\).*/\1/p' tests/std/http.do)
  {
    echo "import { $(echo $tests | sed 's/ /, /g') } from \"./tests\""
    echo "function main(): none {"
    for test in $tests; do echo "  $test()"; done
    echo "  println(\"done\")"; echo "}"
  } >"$work/http/main.do"
  cd "$work/http"
  "$inca" build main.do -o built --target ios-app >log 2>&1 || { echo "FAILED: http"; head -20 log; return 1; }
  SIMCTL_CHILD_INCA_CHECK_LEAKS=1 xcrun simctl spawn "$INCA_SIMULATOR" "$PWD/built/ios-simulator/dev/program" >out 2>errors && grep -q '^done' out || {
    echo "FAILED: http"; tail -3 out; head -20 errors; return 1; }
  echo "passed: http"
}

signing() {
  rm -rf "$work/sign"; cp -R tests/ios "$work/sign"; mkdir -p "$work/sign/tools" "$work/sign/home"
  cd "$work/sign"
  fail() { echo "FAILED: $1"; cat said; exit 1; }
  package() { "$inca" package "$@" >said 2>&1; }
  refuses() { text=$1; shift; if "$@"; then fail "this was accepted: $*"; fi; grep -qF -- "$text" said || fail "it did not say \"$text\""; }
  # A profile here is the property list that a real one has signed. codesign
  # signs ad hoc, which needs no certificate.
  print=$(printf certificate | shasum | cut -d' ' -f1 | tr a-f A-F)
  cat >tools/security <<TOOL
#!/bin/sh
[ "\$1" = cms ] && { cp "\$4" "\$6"; exit; }
echo '  1) 0000000000000000000000000000000000000000 "Apple Development: Other (X)"'
echo '  2) $print "Apple Distribution: Somebody (TEAM)"'
TOOL
  cat >tools/codesign <<'TOOL'
#!/bin/sh
if [ "$1" = --force ]; then echo "$3" >>signers.txt; shift 3; exec /usr/bin/codesign --force --sign - "$@"; fi
exec /usr/bin/codesign "$@"
TOOL
  sed -i '' "s|signers.txt|$PWD/signers.txt|" tools/codesign
  chmod +x tools/*
  export PATH="$PWD/tools:$PATH" HOME="$PWD/home"
  # profile <file> <application> <year it expires> <for development> <what more>
  profile() {
    cat >"$1" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>DeveloperCertificates</key><array><data>$(printf certificate | base64)</data></array>
<key>Entitlements</key><dict><key>application-identifier</key><string>$2</string><key>get-task-allow</key><$4/>
<key>keychain-access-groups</key><array><string>TEAM.*</string></array></dict>
<key>ExpirationDate</key><date>$3-01-01T00:00:00Z</date>$5</dict></plist>
XML
  }
  devices='<key>ProvisionedDevices</key><array><string>1</string></array>'
  refuses 'has no Ad Hoc provisioning profile for "dev.doof.touch"' package
  profile other.mobileprovision TEAM.other 2999 false "$devices"; refuses 'and not for "dev.doof.touch"' package --ios-provisioning-profile other.mobileprovision
  profile old.mobileprovision TEAM.dev.doof.touch 2001 false "$devices"; refuses 'has expired' package --ios-provisioning-profile old.mobileprovision
  profile try.mobileprovision 'TEAM.*' 2999 true "$devices"; refuses 'is for development' package --ios-provisioning-profile try.mobileprovision
  profile store.mobileprovision 'TEAM.*' 2999 false ''; refuses 'is for the App Store' package --ios-provisioning-profile store.mobileprovision
  refuses 'Cannot find the provisioning profile' package --ios-provisioning-profile none.mobileprovision
  profiles="home/Library/MobileDevice/Provisioning Profiles"; mkdir -p "$profiles"
  cp ./*.mobileprovision "$profiles"; profile "$profiles/good.mobileprovision" 'TEAM.dev.doof.*' 2999 false "$devices"
  refuses 'The signing identity "Nobody" is not one' package --ios-sign-identity Nobody
  package || fail "a package"
  unzip -q dist/touch-1.2-ios.ipa -d opened; bundle=opened/Payload/touch.app
  cmp -s "$bundle/embedded.mobileprovision" "$profiles/good.mobileprovision" || fail "the profile in the package"
  [ "$(cat signers.txt)" = "$print" ] || fail "who signed it"
  codesign --verify --deep --strict "$bundle" || fail "the signature"
  codesign -d --entitlements - --xml "$bundle" 2>/dev/null >entitlements.plist
  [ "$(plutil -extract application-identifier raw entitlements.plist) $(plutil -extract keychain-access-groups.0 raw entitlements.plist)" = "TEAM.dev.doof.touch TEAM.dev.doof.touch" ] || fail "the entitlements"
  xcrun vtool -show-build "$bundle/touch" | grep -q 'platform IOS$' || fail "what the program is for"
  # For trying it on a device, a profile for development will do.
  "$inca" build --ios-destination device --ios-provisioning-profile try.mobileprovision >said 2>&1 || fail "a build for a device"
  cmp -s build/inca-program/ios-device/dev/touch.app/embedded.mobileprovision try.mobileprovision || fail "the profile in the build"
  echo "passed: signing"
}

case "${1:-}" in
  "") ;;
  *) "$@"; exit ;;
esac
xcrun --sdk iphonesimulator --show-sdk-path >/dev/null 2>&1 && xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 || { echo "skipped: iOS needs Xcode"; exit 0; }
[ "${INCA_SKIP_BUILD:-}" ] || scripts/bootstrap.sh
mkdir -p "$work"
if [ -z "${INCA_SIMULATOR:-}" ]; then
  # One of its own, so that it disturbs none that is in use.
  INCA_SIMULATOR=$(xcrun simctl create "Inca tests" "iPhone 17" 2>/dev/null | tail -1) || INCA_SIMULATOR=
  if [ -z "$INCA_SIMULATOR" ]; then echo "skipped: running on iOS needs a simulator"; signing; exit; fi
  trap 'xcrun simctl delete "$INCA_SIMULATOR" >/dev/null 2>&1' EXIT
  xcrun simctl bootstatus "$INCA_SIMULATOR" -b >/dev/null 2>&1
fi
export INCA_SIMULATOR
{
  echo signing; echo application; echo http
  for name in $(ls tests/samples); do echo "sample $name"; done
} | xargs -P "${INCA_TEST_JOBS:-6}" -L 1 "$0"
