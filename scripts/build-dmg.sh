#!/bin/bash
# Builds Fakeflix for the Mac and packages it as Fakeflix.dmg in the Fakeflix folder. It is signed to run locally
# (ad hoc), so it doesn't expire, but it isn't notarised: see "Fakeflix for Mac" in README.md for the first launch.
#
#   scripts/build-dmg.sh           builds once
#   scripts/build-dmg.sh --watch   builds, and until a build works, builds again each time the branch changes on GitHub
#   scripts/build-dmg.sh --follow  builds and opens the app, and does both again each time the branch changes on GitHub
set -euo pipefail
. "$(dirname "$0")/common.sh"

if [ "${1:-}" = --watch ]; then
  # Read whole before it runs, so a pull that changes this script can't disturb it.
  {
    until scripts/build-dmg.sh; do
      say "Waiting for a fix on GitHub. Leave this open, or press Control-C to stop."
      before=$(git rev-parse HEAD)
      while [ "$(git rev-parse HEAD)" = "$before" ]; do
        sleep 20
        git pull --quiet --ff-only || true
      done
      say "A new version has arrived."
    done
    exit 0
  }
fi

if [ "${1:-}" = --follow ]; then
  {
    while true; do
      before=$(git rev-parse HEAD)
      if scripts/build-dmg.sh; then
        # Only copies built here are closed, never one in Applications.
        running="$PWD/.macbuild/.*/Fakeflix.app/Contents/MacOS/"
        pkill -f "$running" || true
        # An app still quitting doesn't open again.
        for _ in 1 2 3 4 5 6 7 8 9 10; do
          pgrep -f "$running" > /dev/null || break
          sleep 1
        done
        sleep 1
        open .macbuild/dmg/Fakeflix.app || true
      fi
      say "Following the branch. Leave this open, or press Control-C to stop."
      while [ "$(git rev-parse HEAD)" = "$before" ]; do
        sleep 10
        git pull --quiet --ff-only || true
      done
      say "A new version has arrived."
    done
  }
fi

# While the branch is being followed, the Mac stays awake: it goes back to its own settings when that ends.
if ps -o args= -p "$PPID" | grep -q -- --follow && ! pgrep -f "caffeinate -dis -w $PPID" > /dev/null; then
  caffeinate -dis -w "$PPID" &
fi

scripts/generate.sh
say "Building Fakeflix for the Mac (Release)... this takes a few minutes."
# The last app goes first: Xcode would look in it for the empty frameworks that the build takes out.
rm -rf .macbuild/Build/Products/*/Fakeflix.app
xcodebuild -project Fakeflix.xcodeproj -scheme FakeflixMac -configuration Release \
  -destination 'generic/platform=macOS,variant=Mac Catalyst' -derivedDataPath .macbuild \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build > mac-build.log 2>&1 || {
  show_errors mac-build.log
  fail "the Mac build failed. The whole log is in mac-build.log."
}

app=$(find .macbuild/Build/Products -maxdepth 2 -name Fakeflix.app | head -n 1)
[ -n "$app" ] || fail "the build finished without making Fakeflix.app."
# Signed here, once the empty frameworks are out: Xcode would try to sign those as they go. With the Apple ID
# certificate that Xcode made for the iPhone app, macOS knows each build as the same app and asks for the keychain once.
# Without one the app is signed to run locally, and macOS asks again after every build.
identity=$(security find-identity -v -p codesigning | sed -nE 's/.*([0-9A-F]{40}) "Apple Development.*/\1/p' | head -n 1)
if [ -n "$identity" ] && codesign --force --sign "$identity" --timestamp=none "$app" 2>> mac-build.log; then
  say "Signed with your Apple ID certificate."
else
  codesign --force --sign - "$app" 2>> mac-build.log || fail "the app couldn't be signed."
  say "Signed to run locally."
fi
codesign --verify --deep --strict "$app" 2>> mac-build.log || fail "the app's signature isn't right."

rm -rf .macbuild/dmg .macbuild/new.dmg
mkdir -p .macbuild/dmg
# A clone takes no space of its own.
cp -cR "$app" .macbuild/dmg/ 2> /dev/null || cp -R "$app" .macbuild/dmg/
ln -s /Applications .macbuild/dmg/Applications
# The last installer stays until the new one is whole, as when the disk fills up half way.
# macOS sometimes has the disk image it's making busy for a moment, on GitHub's Macs above all, so it gets three tries.
for try in 1 2 3; do
  if hdiutil create -ov -volname Fakeflix -srcfolder .macbuild/dmg -format UDZO .macbuild/new.dmg >> mac-build.log 2>&1; then
    break
  fi
  [ "$try" -lt 3 ] || {
    tail -n 3 mac-build.log >&2
    fail "the installer couldn't be made. Check there's room on the disk: $(df -h . | awk 'NR==2 {print $4}') is free."
  }
  sleep 10
done
mv -f .macbuild/new.dmg Fakeflix.dmg
# A version still open from the last build goes, whichever folder here it was opened from.
if ps -o args= -p "$PPID" | grep -q -- --follow; then
  pkill -f "$PWD/.macbuild/.*/Fakeflix.app/Contents/MacOS/" || true
fi
say "Done: $PWD/Fakeflix.dmg ($(du -h Fakeflix.dmg | cut -f1 | tr -d ' '))"
