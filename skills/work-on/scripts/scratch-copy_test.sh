#!/usr/bin/env bash
# scratch-copy_test.sh -- scratch-copy.sh: what a copy holds, and that remove
# deletes only a folder the script made
# Part of the work-on skill
#
# Every case works in this test's own temporary and state directory. A commit
# that holds .claude or .niwa exists only in git's index and objects here, and
# is only listed, never written out: scratch-copy-settings_test.sh writes one.
#
#   make     the commit's files, whole or by path; the repository is left as it
#            was; what it refuses, and that a failed make leaves nothing
#   --list   what is left out, at any depth, and what only looks like it
#   remove   a copy goes with its mark and record; every refusal, each leaving
#            the folder whole
#
# Usage: scratch-copy_test.sh
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
SCRATCH="$HERE/scratch-copy.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS: $1"; }
no() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; [ $# -lt 2 ] || printf '  %s\n' "$2"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) ok "$1" ;; *) no "$1" "no [$2] in: $3" ;; esac; }

W=$(mktemp -d) || { echo "FAIL: could not create a temporary directory"; exit 1; }
W=$(cd "$W" && pwd -P)
ktg_on_exit 'cd "$HERE" && rm -rf "$W"'
export HOME="$W/home" XDG_STATE_HOME="$W/state" GIT_CONFIG_NOSYSTEM=1 TMPDIR="$W/tmp"
RECORDS="$XDG_STATE_HOME/shirabe/scratch-copies"
mkdir -p "$HOME" "$TMPDIR"

# A repository with neither folder, and two commits.
R="$W/repo"
mkdir -p "$R/dir/deep" "$R/other" && cd "$R" || exit 1
git init -q -b main .
git config user.email t@example.com
git config user.name t
echo old > file
git add . && git commit -q -m one
OLD=$(git rev-parse HEAD)
echo new > file
printf '#!/bin/sh\nexit 0\n' > dir/run.sh && chmod +x dir/run.sh
echo deep > "dir/deep/a name"
ln -s ../file other/link
echo kept > other/unexported
echo 'other/unexported export-ignore' > .gitattributes
git add . && git commit -q -m two

run() { OUT=$("$SCRATCH" "$@" 2>&1); RC=$?; }
# copy: makes a copy of HEAD, its path in C.
copy() { C=$("$SCRATCH" make HEAD) || { no "make a copy for the next case"; exit 1; }; }
# left: what is in the temporary directory and among the records.
left() {
    find "$TMPDIR" -mindepth 1
    [ ! -d "$RECORDS" ] || find "$RECORDS" -mindepth 1
}
# files <folder>: its files and links, by path from there.
files() { (cd "$1" && find . ! -type d | cut -c3- | sort); }
tracked() { git ls-tree -r --name-only -z "$1" | tr '\0' '\n' | sort; }
line() { tr '\n' ' '; }

echo "--- make"
BEFORE=$(cksum < .git/index)
run make HEAD
C=$OUT
eq "make: exit 0" 0 "$RC"
has "make: the copy is under TMPDIR" "$TMPDIR/shirabe-scratch-copy." "$C"
[ -d "$C" ] || { no "make: the copy is a folder"; exit 1; }
eq "make: the files of the commit, export-ignore or not" "$(tracked HEAD)" "$(files "$C")"
eq "make: a file's content" new "$(cat "$C/file")"
if [ -x "$C/dir/run.sh" ]; then ok "make: the executable bit"; else no "make: the executable bit"; fi
eq "make: a symbolic link stays one" ../file "$(readlink "$C/other/link")"
eq "make: the repository's index is as it was" "$BEFORE" "$(cksum < .git/index)"
eq "make: the repository's work tree is as it was" "" "$(git status --porcelain)"
run remove "$C"
eq "remove: exit 0" 0 "$RC"
eq "remove: says what it deleted" "removed=$C" "$OUT"
eq "remove: copy, mark and record are gone" "" "$(left)"
run remove "$C"
eq "remove: the same path again is refused" 2 "$RC"

C=$("$SCRATCH" make "$OLD")
eq "make: another commit" old "$(cat "$C/file")"
run remove "$C"
C=$(cd dir && "$SCRATCH" make HEAD dir/deep/ file)
eq "make: only the paths given, from the repository's root" "dir/deep/a name file " "$(files "$C" | line)"
run remove "$C"
C=$(cd "$W" && "$SCRATCH" make --repo "$R" HEAD)
eq "make: --repo from elsewhere" new "$(cat "$C/file")"
run remove "$C"
C=$(GIT_DIR="$W/none" GIT_INDEX_FILE="$W/none" "$SCRATCH" make HEAD)
eq "make: a git hook's variables don't change the repository" new "$(cat "$C/file")"
run remove "$C"

ln -s "$TMPDIR" "$W/tmplink"
C=$(TMPDIR="$W/tmplink/" "$SCRATCH" make HEAD)
has "make: TMPDIR behind a link, as on macOS: the resolved path is printed" "$TMPDIR/shirabe-scratch-copy." "$C"
run remove "$C"
eq "remove: that copy, by the path printed" 0 "$RC"

run make HEAD nothing/here
eq "make: a path with no files" 1 "$RC"
run make no-such-commit
eq "make: no such commit" 1 "$RC"
run make
eq "make: no commit given" 64 "$RC"
run
eq "neither make nor remove" 64 "$RC"
mkdir "$R/tmp-inside"
OUT=$(TMPDIR="$R/tmp-inside" "$SCRATCH" make HEAD 2>&1); RC=$?
eq "make: a TMPDIR inside a repository is refused" 2 "$RC"
rmdir "$R/tmp-inside"
OUT=$(TMPDIR=/ "$SCRATCH" make HEAD 2>&1); RC=$?
eq "make: a TMPDIR of / is refused" 2 "$RC"
eq "make: what failed or was refused left nothing" "" "$(left)"

echo "--- list"
eq "list: neither folder in the commit" "$(tracked HEAD)" "$("$SCRATCH" make --list HEAD | sort)"
# A commit with the folders, in the index and objects only.
SETTINGS=$(
    export GIT_INDEX_FILE="$W/settings-index"
    git read-tree HEAD
    blob=$(echo x | git hash-object -w --stdin)
    for p in .claude/settings.json .niwa/a dir/.claude/deep/b dir/deep/.niwa/c dir/.Claude/d other/.NIWA \
        .claude-plugin/e dir/x.claude dir/claude/f niwa; do
        git update-index --add --cacheinfo "100644,$blob,$p"
    done
    git update-index --add --cacheinfo "120000,$blob,other/deep/.claude"
    git commit-tree -m settings "$(git write-tree)"
)
run make --list "$SETTINGS"
eq "list: both folders are left out at any depth, in any letter case, as folder, file or link; lookalikes stay" \
    "$( (tracked HEAD; printf '%s\n' .claude-plugin/e dir/x.claude dir/claude/f niwa) | sort)" \
    "$(printf '%s\n' "$OUT" | sort)"
run make --list "$SETTINGS" dir
eq "list: left out below a path too" "dir/claude/f dir/deep/a name dir/run.sh dir/x.claude " \
    "$(printf '%s\n' "$OUT" | sort | line)"
run make --list "$SETTINGS" .claude
eq "list: a path that is left out" 1 "$RC"
has "list: and the way for a test that needs it" "git worktree add" "$OUT"
eq "list: leaves nothing" "" "$(left)"

echo "--- remove refuses"
# refused <name> <path> <folder that must stay whole> [<words>]
refused() {
    local before after
    before=$(files "$3")
    run remove "$2"
    after=$(files "$3")
    eq "$1: refused" 2 "$RC"
    eq "$1: nothing is deleted" "$before" "$after"
    [ $# -lt 4 ] || has "$1: says why" "$4" "$OUT"
}
copy
BOX=${C%/copy}
NAME=${BOX##*/}
refused "an empty path" "" "$BOX"
refused "/" / "$BOX"
refused "a path directly under /" /scratch-copy-test "$BOX" "directly under /"
refused "a folder in a folder directly under /" /scratch-copy-test/copy "$BOX" "directly under /"
refused "a relative path" copy "$BOX" "full path"
refused "a path with .. in it" "$C/../copy" "$BOX" "'..'"
refused "a path with . in it" "$BOX/./copy" "$BOX" "'..'"
refused "the folder around the copy" "$BOX" "$BOX"
refused "a folder inside the copy" "$C/dir" "$BOX"
ln -s "$C" "$W/link"
refused "a symbolic link to the copy" "$W/link" "$BOX" "symbolic link"
refused "a symbolic link to the copy, with a slash" "$W/link/" "$BOX" "symbolic link"
refused "a symbolic link on the way" "$W/tmplink/$NAME/copy" "$BOX" "symbolic link"
mkdir "$W/mine" && echo x > "$W/mine/file"
refused "a folder somebody else made" "$W/mine" "$W/mine" "no record"
git -C "$R" worktree add -q --detach "$W/worktree" HEAD
refused "a worktree of a real repository" "$W/worktree" "$W/worktree" "no record"

cp -R "$BOX" "$W/copied"
refused "a copy of the copy" "$W/copied/copy" "$W/copied" "no record"
mkdir "$W/elsewhere" && cp -R "$BOX" "$W/elsewhere/$NAME"
refused "a copy of the copy, under the same name" "$W/elsewhere/$NAME/copy" "$W/elsewhere" "isn't the path in its record"
mv "$BOX" "$W/moved"
refused "a copy that was moved" "$W/moved/copy" "$W/moved" "no record"
mv "$W/copied" "$BOX"
refused "a copy of the copy, put in its place" "$C" "$BOX" "isn't the folder"
mv "$BOX" "$W/copied" && mv "$W/moved" "$BOX"

cp "$BOX/mark" "$W/mark"
echo 0123456789abcdef0123456789abcdef > "$BOX/mark"
refused "a mark somebody else wrote" "$C" "$BOX" "the mark"
rm "$BOX/mark"
refused "no mark" "$C" "$BOX" "no mark"
ln -s "$W/mark" "$BOX/mark"
refused "a mark that is a link" "$C" "$BOX" "no mark"
rm "$BOX/mark" && cp "$W/mark" "$BOX/mark"
cp "$RECORDS/$NAME" "$W/record"
head -n 2 "$W/record" > "$RECORDS/$NAME"
refused "a record cut short" "$C" "$BOX" "can't be read"
rm "$RECORDS/$NAME"
refused "no record" "$C" "$BOX" "no record"
cp "$W/record" "$RECORDS/$NAME"
echo x > "$BOX/theirs"
refused "something beside the copy" "$C" "$BOX" "$BOX/theirs"
rm "$BOX/theirs"
git init -q "$C/dir/new"
refused "a repository inside the copy" "$C" "$BOX" "$C/dir/new/.git"
mv "$C/dir/new" "$W/new"
git -C "$R" worktree add -q --detach "$C/wt" HEAD
refused "a worktree inside the copy" "$C" "$BOX" "$C/wt/.git"
git -C "$R" worktree remove "$C/wt"
if [ "$(id -u)" = 0 ]; then
    echo "SKIP: a folder that can't be read: root reads every folder"
else
    mkdir "$C/closed" && chmod 000 "$C/closed"
    run remove "$C"
    chmod 700 "$C/closed"
    eq "a folder that can't be read: refused" 2 "$RC"
    eq "a folder that can't be read: the copy is still there" new "$(cat "$C/file")"
fi
echo mine > "$C/added"
run remove "$C"
eq "with all of that put right the copy goes, files added since included" "0 removed=$C" "$RC $OUT"
eq "and leaves nothing" "" "$(left)"

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
