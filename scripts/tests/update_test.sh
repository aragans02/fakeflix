#!/bin/bash
# shellcheck disable=SC2016 # the quoted commands are for the inner bash to expand
# Checks update.sh on throwaway repositories, including one in the state that stopped git on the Mac: all of
# Fakeflix's files in the folder, on top of a commit from before any of them.
set -euo pipefail

# A copy outside this repository: next to a project.yml, the script works on that folder instead of the current one.
work=$(mktemp -d)
script="$work/update.sh"
cp "$(dirname "$0")/../update.sh" "$script"
trap 'rm -rf "$work"' EXIT
export GIT_CONFIG_GLOBAL="$work/config" GIT_CONFIG_NOSYSTEM=1
git config --global user.name Test
git config --global user.email test@example.com
git config --global init.defaultBranch main
export FAKEFLIX_REMOTE="$work/fork"

check() {
  local what=$1
  shift
  if "$@"; then echo "ok    $what"; else echo "FAIL  $what"; exit 1; fi
}
clean() { [ -z "$(git status --porcelain --untracked-files=no)" ]; }
holds() { [ "$(cat "$1")" = "$2" ]; }
update() { bash "$script" "$@" > "$work/output" 2>&1 || { cat "$work/output"; return 1; }; }

# The fork: an upstream commit, then Fakeflix's own, then a branch with a new file and one removed.
git init -q "$work/fork"
cd "$work/fork"
echo 'name: Serafin' > project.yml
echo one > "a file.swift"
echo '{}' > Text.xcstrings
printf 'build.log\n' > .gitignore
git add . && git commit -qm upstream
old=$(git rev-parse HEAD)
echo 'name: Fakeflix' > project.yml
echo two > "a file.swift"
echo music > Music.swift
echo '{"music": 1}' > Text.xcstrings
git add . && git commit -qm fakeflix
git switch -qc feat/jam
echo jam > Jam.swift
git rm -q Music.swift
git add . && git commit -qm jam
git switch -q main

# The Mac's folder: on the old commit, with Fakeflix's files on top, never committed.
fresh() {
  cd "$work"
  rm -rf mac
  git clone -q "$FAKEFLIX_REMOTE" mac
  cd mac
  git switch -qc local "$old"
  git remote remove origin
  git --git-dir="$FAKEFLIX_REMOTE/.git" archive main | tar x
}

fresh
check "git itself refuses this folder" bash -c '! git switch -q -C x "$(git -C "$FAKEFLIX_REMOTE" rev-parse main)" 2> /dev/null'
echo '{"xcode": "wrote this"}' > Text.xcstrings
echo notes > "my notes.txt"
echo log > build.log
check "update moves it to a branch" update feat/jam
check "the branch's files are there" holds Jam.swift jam
check "a file the branch removed is gone" [ ! -e Music.swift ]
check "git sees no changes" clean
check "it is on the branch" [ "$(git branch --show-current)" = feat/jam ]
check "other files are left alone" holds "my notes.txt" notes
check "ignored files are left alone" holds build.log log
backup=$(git branch --list 'backup/*' --format='%(refname:short)')
check "the backup has the old version of a rewritten file" \
  [ "$(git show "$backup:Text.xcstrings")" = '{"xcode": "wrote this"}' ]
check "the backup has the removed file" [ "$(git show "$backup:Music.swift")" = music ]
check "running it again changes nothing" update feat/jam
check "and makes no second backup" [ "$(git branch --list 'backup/*' | wc -l)" -eq 1 ]
check "it moves back to main" update
check "with main's files" holds Music.swift music

fresh
echo "my own edit" > "a file.swift"
before=$(git status --porcelain)
check "an edit that isn't on GitHub stops it" bash -c '! bash "$1" main > "$2" 2>&1' - "$script" "$work/output"
check "and it names the file" grep -q '^  a file.swift$' "$work/output"
check "and the edit is still there" holds "a file.swift" "my own edit"
check "and nothing else changed" [ "$(git status --porcelain)" = "$before" ]

fresh
echo "mine, never on GitHub" > Jam.swift
check "a new file in the branch's way stops it" bash -c '! bash "$1" feat/jam > "$2" 2>&1' - "$script" "$work/output"
check "and is still there" holds Jam.swift "mine, never on GitHub"

fresh
check "a branch that doesn't exist stops it" bash -c '! bash "$1" nope > "$2" 2>&1' - "$script" "$work/output"
check "it runs without being in the folder" bash -c 'bash <(cat "$1") main > /dev/null' - "$script"
check "and works the same" clean

# A branch that is rewritten after the folder moved to it.
git -C "$FAKEFLIX_REMOTE" switch -q feat/jam
check "move to the branch before it is rewritten" update feat/jam
echo "jam, again" > "$FAKEFLIX_REMOTE/Jam.swift"
git -C "$FAKEFLIX_REMOTE" commit -qam jam --amend
check "a rewritten branch isn't taken for an edit" update feat/jam
check "and its new version is there" holds Jam.swift "jam, again"

echo "All passed."
