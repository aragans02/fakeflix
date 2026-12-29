#!/bin/bash
# Generates Fakeflix.xcodeproj from project.yml, and keeps the signing team chosen in Xcode.
# Run it after any change to project.yml or to the files in App; the other scripts run it for you.
set -euo pipefail
. "$(dirname "$0")/common.sh"

command -v xcodegen > /dev/null || fail "XcodeGen isn't installed. Run: brew install xcodegen"

# Generating replaces the project, and with it the team picked under Signing & Capabilities, so save the team first.
if [ -f "$project/project.pbxproj" ]; then
  team=$(sed -nE 's/.*DEVELOPMENT_TEAM = "?([A-Z0-9]{10})"?;.*/\1/p' "$project/project.pbxproj" | sort -u)
  if [ "$(printf '%s' "$team" | grep -c .)" -gt 1 ]; then
    fail "the Xcode project has more than one signing team. Choose the same one for every target, then try again."
  elif [ -n "$team" ]; then
    printf '// Written by scripts/generate.sh. Not in git.\nDEVELOPMENT_TEAM = %s\n' "$team" > Config/Local.xcconfig
  fi
fi

# With the cache, a project that is already right isn't rewritten under an open Xcode.
xcodegen generate --quiet --use-cache
