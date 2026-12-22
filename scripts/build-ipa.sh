#!/bin/bash
# Builds a Release Fakeflix.ipa for sideloading (Sideloadly, AltStore and the like re-sign it with your Apple ID).
# The .ipa is unsigned and lands in the Fakeflix folder as Fakeflix.ipa. GitHub builds the same file for every push.
set -euo pipefail
. "$(dirname "$0")/common.sh"

scripts/generate.sh
say "Building Fakeflix (Release)... this takes a few minutes."
build_app ipa-build.log -configuration Release -derivedDataPath .ipabuild CODE_SIGNING_ALLOWED=NO

rm -rf .ipabuild/Payload Fakeflix.ipa
mkdir -p .ipabuild/Payload
cp -R .ipabuild/Build/Products/Release-iphoneos/Fakeflix.app .ipabuild/Payload/
(cd .ipabuild && zip -qr ../Fakeflix.ipa Payload)
say "Done: $PWD/Fakeflix.ipa ($(du -h Fakeflix.ipa | cut -f1 | tr -d ' '))"
