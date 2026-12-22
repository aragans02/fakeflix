#!/bin/bash
# Checks that Fakeflix compiles for iPhone (unsigned) each time .build-request is touched, so Claude can check its
# changes without Xcode. Output goes to build.log, and build-status says when it finished and how.
#
#   scripts/autobuild.sh          start the watcher; it keeps going after the Terminal tab closes, until a restart
#   scripts/autobuild.sh status   is it running, and how did the last build go?
#   scripts/autobuild.sh stop     stop it
#   scripts/autobuild.sh once     build once, now, and show any errors
set -euo pipefail
. "$(dirname "$0")/common.sh"

pid_file=.autobuild-pid

# The watcher's process ID, if it is running. The name is checked too, because process IDs get used again.
watcher() {
  local pid
  pid=$(cat "$pid_file" 2> /dev/null) || return 1
  ps -p "$pid" -o command= 2> /dev/null | grep -q 'autobuild.sh watch' || return 1
  printf '%s' "$pid"
}

build_once() {
  say "building $(date '+%H:%M:%S')" > build-status
  local result=0
  {
    scripts/generate.sh && xcodebuild -project "$project" -scheme Fakeflix -destination 'generic/platform=iOS' \
      -derivedDataPath .autobuild CODE_SIGNING_ALLOWED=NO build
  } > build.log 2>&1 || result=$?
  say "done $result $(date '+%H:%M:%S')" > build-status
  return "$result"
}

modified() { stat -f %m .build-request 2> /dev/null || stat -c %Y .build-request; }

case "${1:-start}" in
  start)
    if pid=$(watcher); then
      say "The build watcher is already running."
    else
      nohup "$PWD/scripts/autobuild.sh" watch > autobuild-watcher.log 2>&1 < /dev/null &
      say $! > "$pid_file"
      say "The build watcher is running. You can close this tab."
    fi
    ;;
  watch)
    trap 'say "stopped $(date "+%H:%M:%S")" > build-status; exit 0' TERM INT
    touch .build-request
    last=
    while true; do
      current=$(modified || true)
      if [ -n "$current" ] && [ "$current" != "$last" ]; then
        last=$current
        build_once || true
      fi
      sleep 3
    done
    ;;
  status)
    if watcher > /dev/null; then say "The build watcher is running."; else say "The build watcher isn't running."; fi
    if [ -f build-status ]; then say "Last build: $(cat build-status)"; fi
    ;;
  stop)
    if pid=$(watcher); then
      pkill -P "$pid" || true
      kill "$pid"
      say "Stopped the build watcher."
    else
      say "The build watcher isn't running."
    fi
    rm -f "$pid_file"
    ;;
  once)
    say "Building..."
    if build_once; then
      say "It compiles."
    else
      show_errors build.log
      fail "the build failed. The errors are above, and everything is in build.log."
    fi
    ;;
  *) fail "I don't know '$1'. Use start, status, stop or once." ;;
esac
