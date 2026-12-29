#!/bin/bash
# Moves this folder to a branch of the fork, whatever state git thinks the folder is in:
#
#   scripts/update.sh [branch]      main if no branch is given
#
# - Everything is first saved in a local backup branch, backup/<date>, so any file can be brought back.
# - If a file holds an edit that isn't on GitHub, it lists those files and changes nothing.
# - Files the project has never had, such as notes and recordings, are left where they are.
#
# Files that Xcode and XcodeGen rewrite on their own (string catalogs, Info.plist, Package.resolved) don't count as
# edits; the branch's version wins, and yours is in the backup.
#
# It needs nothing else from this folder, so a copy that predates it can run it straight from GitHub.
set -euo pipefail

say() { printf '%s\n' "$*"; }
fail() { printf '\nStopped: %s\n' "$*" >&2; exit 1; }

main() {
  local branch=${1:-main}
  local url=${FAKEFLIX_REMOTE:-https://github.com/aragans02/fakeflix.git}
  local work
  work=$(mktemp -d)
  # shellcheck disable=SC2064 # the folder's name is wanted now
  trap "rm -rf '$work'" EXIT

  if [ -f "$(dirname "$0")/../project.yml" ]; then cd "$(dirname "$0")/.."; fi
  cd "$(git rev-parse --show-toplevel)" || fail "run this from the Fakeflix folder."
  grep -qs '^name: Fakeflix$' project.yml || fail "this isn't the Fakeflix folder."
  if [ -e "$(git rev-parse --git-path MERGE_HEAD)" ] || [ -d "$(git rev-parse --git-path rebase-merge)" ] \
    || [ -d "$(git rev-parse --git-path rebase-apply)" ]; then
    fail "a merge or rebase is in progress here. Finish or cancel it first."
  fi

  say "Fetching $branch..."
  git fetch --quiet --no-tags "$url" '+refs/heads/*:refs/remotes/fakeflix/*' || fail "couldn't fetch from GitHub."
  local target
  target=$(git rev-parse --verify --quiet "refs/remotes/fakeflix/$branch^{commit}") \
    || fail "there's no branch called $branch on GitHub."

  # Every version of every file the fork has ever had, and those of the branch this script last moved to, in case that
  # branch has since been rewritten. A file here that matches one of them holds nothing new.
  git rev-list --objects --remotes=fakeflix --glob=refs/fakeflix/* | cut -c1-40 | sort -u > "$work/known"

  # A picture of the folder as it is now, made in a separate index so that nothing here changes. It takes in the files
  # git tracks and any others at a path the fork has ever used, and leaves out everything else.
  export GIT_INDEX_FILE="$work/index"
  git read-tree HEAD
  git add --update .
  git -c core.quotePath=false log --remotes=fakeflix -m --format= --name-only --no-renames --diff-filter=A \
    | sort -u > "$work/fork-paths"
  local path
  while IFS= read -r path; do
    if [ -f "$path" ] || [ -L "$path" ]; then printf '%s\0' "$path"; fi
  done < "$work/fork-paths" > "$work/present-paths"
  if [ -s "$work/present-paths" ]; then
    git add --force --pathspec-from-file="$work/present-paths" --pathspec-file-nul
  fi
  local tree
  tree=$(git write-tree)
  unset GIT_INDEX_FILE

  # What differs from the branch and isn't a version GitHub has.
  local change blob
  : > "$work/edited"
  while IFS= read -r -d '' change && IFS= read -r -d '' path; do
    case "$path" in
      *.xcstrings | App/Info.plist | */Package.resolved) continue ;;
    esac
    # change is ":<old mode> <new mode> <old blob> <new blob> <status>".
    blob=$(printf '%s' "$change" | cut -d' ' -f4)
    if ! grep -qx "$blob" "$work/known"; then printf '  %s\n' "$path" >> "$work/edited"; fi
  done < <(git diff-tree -r -z --no-renames --diff-filter=d "$target" "$tree")
  if [ -s "$work/edited" ]; then
    say "These files hold edits that aren't on GitHub:"
    cat "$work/edited"
    fail "nothing was changed. Send this list to Claude to have the edits kept."
  fi

  if [ "$tree" = "$(git rev-parse "$target^{tree}")" ] && [ "$(git rev-parse HEAD)" = "$target" ]; then
    say "Already up to date: $(git log -1 --format='%h %s')"
    return
  fi

  local backup
  backup=backup/$(date '+%Y-%m-%d-%H%M%S')
  while git rev-parse --verify --quiet "refs/heads/$backup" > /dev/null; do backup=$backup-2; done
  git branch "$backup" "$(git commit-tree "$tree" -p HEAD -m "Backup before moving to $branch")"

  # With the backup checked out, the folder is clean as far as git is concerned, so an ordinary switch works and git's
  # own protection against overwriting files stays on.
  local before
  before=$(git symbolic-ref --quiet HEAD || git rev-parse HEAD)
  git symbolic-ref HEAD "refs/heads/$backup"
  git read-tree "$backup"
  if ! git switch --quiet --no-track -C "$branch" "$target"; then
    case "$before" in
      refs/*) git symbolic-ref HEAD "$before" ;;
      *) git update-ref --no-deref HEAD "$before" ;;
    esac
    git read-tree HEAD
    fail "git couldn't switch, for the reason above. The files are as they were."
  fi
  say "Now on $branch: $(git log -1 --format='%h %s')"
  git update-ref refs/fakeflix/last "$target"
  say "The folder as it was is saved in $backup."

  # Files in App may have come or gone, and only a new project knows about them.
  if command -v xcodegen > /dev/null && [ -x scripts/generate.sh ]; then scripts/generate.sh; fi
}

# In a function, so that bash has read the whole script before the switch replaces this file.
main "$@"
exit
