# shellcheck shell=bash
# Shared by the scripts in this folder. Source it; it moves to the project's root.
# Written for the bash 3.2 that macOS ships.

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

# shellcheck disable=SC2034 # the scripts that source this use them
project=Fakeflix.xcodeproj
# shellcheck disable=SC2034
bundle_id=uk.aragan.fakeflix

say() { printf '%s\n' "$*"; }
fail() { printf '\nStopped: %s\n' "$*" >&2; exit 1; }

# The errors from an xcodebuild log, each once, with paths from the project's root.
show_errors() {
  local found
  found=$(grep -E '(^|[^a-zA-Z])(fatal )?error: ' "$1" | sed "s|$PWD/||" | awk '!seen[$0]++' | head -n 30)
  if [ -n "$found" ]; then printf '%s\n' "$found"; else tail -n 30 "$1"; fi
}

# Runs xcodebuild with its output in a log file, and shows only the errors if it fails.
build_app() {
  local log=$1 app
  shift
  # Siri's phrases moved inside the app, and Xcode leaves the old ones in an app it builds over. Without the app it
  # puts a new one together from what it has already compiled.
  for app in .iphonebuild .ipabuild .autobuild; do
    app=$app/Build/Products/Release-iphoneos/Fakeflix.app
    if [ -d "$app/Metadata.appintents/nlu" ]; then rm -rf "$app"; fi
  done
  if ! xcodebuild -project "$project" -scheme Fakeflix -destination 'generic/platform=iOS' "$@" build > "$log" 2>&1; then
    show_errors "$log"
    fail "the build failed. The errors are above, and everything is in $log."
  fi
}
