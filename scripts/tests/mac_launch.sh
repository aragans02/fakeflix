#!/bin/bash
# Opens the app from Fakeflix.dmg on a Mac and fails if it doesn't stay open. Leaves a picture of the screen and the
# app's log in mac-check. Run it on a build machine, not on a Mac whose Fakeflix is signed in.
set -euo pipefail
cd "$(dirname "$0")/../.."

mkdir -p mac-check
volume=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$volume" Fakeflix.dmg
cp -R "$volume/Fakeflix.app" mac-check/
hdiutil detach -quiet "$volume"

"$PWD/mac-check/Fakeflix.app/Contents/MacOS/Fakeflix" > mac-check/app.log 2>&1 &
app=$!
sleep 25
screencapture -x mac-check/launch.png || echo "The screen couldn't be captured."
log show --last 1m --predicate 'process == "Fakeflix" AND category == "keychain"' > mac-check/keychain.log 2>&1 || true
if ! kill -0 "$app" 2> /dev/null; then
  cat mac-check/app.log
  cp ~/Library/Logs/DiagnosticReports/Fakeflix* mac-check/ 2> /dev/null || true
  rm -rf mac-check/Fakeflix.app
  echo "Fakeflix closed by itself." >&2
  exit 1
fi
kill "$app"
rm -rf mac-check/Fakeflix.app
cat mac-check/keychain.log
