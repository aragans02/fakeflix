#!/bin/bash
# Puts Fakeflix on the iPhone, without opening Xcode, and says when it will stop working:
#
#   scripts/iphone.sh            build what is in this folder and install it
#   scripts/iphone.sh <branch>   first move the folder to that branch of the fork (see update.sh)
#
# If the Mac knows more than one iPhone and it isn't clear which to use, it asks once and remembers. To change it later:
#
#   FAKEFLIX_IPHONE='its name' scripts/iphone.sh
#
# The iPhone must be unlocked, and on the same Wi-Fi as the Mac or plugged in. It builds Release, the way the app is
# meant to run; the Debug build that Xcode's Run button installs is slower.
#
# Apps signed with a free Apple ID stop opening 7 days after their signing profile was made, not 7 days after they were
# installed, and Xcode reuses a profile until it runs out. So when the profile is more than a day old, this sets it
# aside and Xcode makes a new one.
set -euo pipefail

main() {
  if [ $# -gt 0 ]; then
    "$(dirname "$0")/update.sh" "$1"
    exec "$(dirname "$0")/iphone.sh"
  fi
  . "$(dirname "$0")/common.sh"

  scripts/generate.sh
  grep -qs '^DEVELOPMENT_TEAM = ' Config/Local.xcconfig || fail "no signing team yet. Open Fakeflix.xcodeproj, choose \
your Apple ID under Signing & Capabilities for the Fakeflix target, then run this again."

  # Look for the iPhone first, so a missing one doesn't cost a build.
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  xcrun devicectl list devices --quiet --json-output "$work/devices.json" > /dev/null \
    || fail "couldn't look for iPhones. Open Xcode once, let it finish setting up, and try again."
  local phone
  phone=$(python3 scripts/find_iphone.py "$work/devices.json" .iphone) || exit 1

  retire_old_profiles
  say "Building Fakeflix for ${phone#* }... this takes a few minutes."
  build_app iphone-build.log -configuration Release -derivedDataPath .iphonebuild \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration
  local app=.iphonebuild/Build/Products/Release-iphoneos/Fakeflix.app

  say "Installing..."
  xcrun devicectl device install app --device "${phone%% *}" "$app" > "$work/install.log" 2>&1 \
    || { cat "$work/install.log"; fail "couldn't install it. Unlock the iPhone, keep it near the Mac and try again."; }
  say "Installed. It works until $(expiry "$app/embedded.mobileprovision" '%A %-d %B at %H:%M')."

  xcrun devicectl device process launch --terminate-existing --device "${phone%% *}" "$bundle_id" > /dev/null 2>&1 \
    || say "Open it from the Home Screen; it couldn't be opened from here, probably because the iPhone is locked."
}

# When a provisioning profile runs out, in the given date format and the Mac's time zone.
expiry() {
  security cms -D -i "$1" 2> /dev/null | python3 -c '
import datetime, plistlib, sys
date = plistlib.loads(sys.stdin.buffer.read())["ExpirationDate"]
print(date.replace(tzinfo=datetime.timezone.utc).astimezone().strftime(sys.argv[1]))' "$2"
}

# Moves Fakeflix's profiles that have less than 6 days left out of Xcode's folder, so that it asks Apple for a new one.
retire_old_profiles() {
  local folder="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  local kept=.iphonebuild/old-profiles
  local profile until
  mkdir -p "$kept"
  for profile in "$folder"/*.mobileprovision; do
    [ -f "$profile" ] || continue
    security cms -D -i "$profile" 2> /dev/null | grep -q "\.$bundle_id</string>" || continue
    until=$(expiry "$profile" '%s') || continue
    if [ "$until" -lt $(($(date '+%s') + 6 * 86400)) ]; then mv "$profile" "$kept/"; fi
  done
}

# In a function, so that bash has read the whole script before update.sh replaces this file.
main "$@"
exit
