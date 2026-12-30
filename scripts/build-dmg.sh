#!/bin/bash
# Builds Fakeflix for the Mac and packages it as Fakeflix.dmg in the Fakeflix folder. It is signed to run locally
# (ad hoc), so it doesn't expire, but it isn't notarised: see "Fakeflix for Mac" in README.md for the first launch.
set -euo pipefail
. "$(dirname "$0")/common.sh"

scripts/generate.sh
say "Building Fakeflix for the Mac (Release)... this takes a few minutes."
xcodebuild -project Fakeflix.xcodeproj -scheme FakeflixMac -configuration Release \
  -destination 'generic/platform=macOS,variant=Mac Catalyst' -derivedDataPath .macbuild \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO build > mac-build.log 2>&1 || {
  grep -E 'error:' mac-build.log | sort -u | head -n 200 || tail -n 60 mac-build.log
  fail "the Mac build failed. The whole log is in mac-build.log."
}

app=$(find .macbuild/Build/Products -maxdepth 2 -name Fakeflix.app | head -n 1)
[ -n "$app" ] || fail "the build finished without making Fakeflix.app."
codesign --verify --deep --strict "$app"

rm -rf .macbuild/dmg Fakeflix.dmg
mkdir -p .macbuild/dmg
cp -R "$app" .macbuild/dmg/
ln -s /Applications .macbuild/dmg/Applications
hdiutil create -quiet -volname Fakeflix -srcfolder .macbuild/dmg -format UDZO Fakeflix.dmg
say "Done: $PWD/Fakeflix.dmg ($(du -h Fakeflix.dmg | cut -f1 | tr -d ' '))"
