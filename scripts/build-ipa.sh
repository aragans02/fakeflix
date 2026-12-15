#!/bin/zsh
# Builds a Release Fakeflix.ipa for sideloading (Sideloadly, AltStore and the like re-sign it with your Apple ID).
# The .ipa is unsigned and lands in the Fakeflix folder as Fakeflix.ipa.
set -e
cd "${0:A:h}/.."
echo "Building Fakeflix (Release)... this takes a few minutes."
xcodebuild -project Fakeflix.xcodeproj -scheme Fakeflix -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath .ipabuild CODE_SIGNING_ALLOWED=NO build > ipa-build.log 2>&1 || { echo "Build failed, see ipa-build.log"; tail -20 ipa-build.log; exit 1; }
rm -rf .ipabuild/Payload Fakeflix.ipa
mkdir -p .ipabuild/Payload
cp -R .ipabuild/Build/Products/Release-iphoneos/Fakeflix.app .ipabuild/Payload/
(cd .ipabuild && zip -qr ../Fakeflix.ipa Payload)
echo "Done: $(pwd)/Fakeflix.ipa ($(du -h Fakeflix.ipa | cut -f1))"
