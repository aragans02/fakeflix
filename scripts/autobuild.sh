#!/bin/zsh
# Builds Fakeflix for iPhone (unsigned, compile check only) whenever .build-request is touched, so Claude can check
# its changes compile without Xcode. Output goes to build.log, and build-status says when it finished and how.
# Leave it running in a Terminal tab; stop it with Ctrl-C.
cd "${0:A:h}/.."
touch .build-request
last=""
while true; do
  current=$(stat -f %m .build-request)
  if [[ "$current" != "$last" ]]; then
    last=$current
    echo "building $(date '+%H:%M:%S')" > build-status
    xcodebuild -project Fakeflix.xcodeproj -scheme Fakeflix -destination 'generic/platform=iOS' \
      -derivedDataPath .autobuild CODE_SIGNING_ALLOWED=NO build > build.log 2>&1
    echo "done $? $(date '+%H:%M:%S')" > build-status
  fi
  sleep 3
done
