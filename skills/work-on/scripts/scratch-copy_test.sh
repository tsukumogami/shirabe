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
#            the folder whole; and what it finishes after a removal was cut off
#   SKILL.md the section that tells workers about the script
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
C=$("$SCRATCH" make HEAD 2> "$W/said"); RC=$?
eq "make: exit 0" 0 "$RC"
eq "make: stdout is the copy's path and nothing else" "$(find "$TMPDIR" -mindepth 2 -maxdepth 2 -name copy)" "$C"
has "make: says on stderr where other files go" "keep other files somewhere else, not beside the copy" "$(cat "$W/said")"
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

# The worktree is at the older commit and has a change in its index.
git -C "$R" worktree add -q --detach "$W/linked" "$OLD"
echo staged > "$W/linked/file" && git -C "$W/linked" add file
INDEX="$(git -C "$W/linked" rev-parse --absolute-git-dir)/index"
BEFORE=$(cksum < "$INDEX")
C=$(cd "$W/linked" && "$SCRATCH" make HEAD)
eq "make: from a linked worktree" "file old $BEFORE" "$(files "$C") $(cat "$C/file") $(cksum < "$INDEX")"
run remove "$C"
git -C "$R" worktree remove --force "$W/linked"

C=$(GIT_LITERAL_PATHSPECS=1 "$SCRATCH" make HEAD)
eq "make: a setting for how git reads paths doesn't empty the copy" "$(tracked HEAD)" "$(files "$C")"
run remove "$C"
printf '#!/bin/sh\ntouch "%s/hook-ran"\n' "$W" > .git/hooks/post-index-change
chmod +x .git/hooks/post-index-change
copy
run remove "$C"
rm .git/hooks/post-index-change
if [ -e "$W/hook-ran" ]; then no "make: the repository's hooks don't run"; else ok "make: the repository's hooks don't run"; fi

mkdir "$W/stand-in"
printf '#!/bin/sh\necho "$*" >> "%s/git-calls"\nexec "%s" "$@"\n' "$W" "$(command -v git)" > "$W/stand-in/git"
chmod +x "$W/stand-in/git"
C=$(PATH="$W/stand-in:$PATH" "$SCRATCH" make HEAD)
eq "make: every git call has the file watcher switched off" "new 0" \
    "$(cat "$C/file") $(grep -vc -e '-c core.fsmonitor=false' "$W/git-calls")"
run remove "$C"

# Line endings follow the commit's .gitattributes, not the checked-out one.
git init -q -b main "$W/endings"
printf 'a\n' > "$W/endings/a.txt"
echo '*.txt -text' > "$W/endings/.gitattributes"
git -C "$W/endings" add .
git -C "$W/endings" -c user.name=t -c user.email=t@example.com commit -q -m one
echo '*.txt text eol=crlf' > "$W/endings/.gitattributes"
git -C "$W/endings" -c user.name=t -c user.email=t@example.com commit -q -a -m two
C=$("$SCRATCH" make --repo "$W/endings" HEAD~1)
eq "make: an older commit's own line endings" 2 "$(wc -c < "$C/a.txt" | tr -d ' ')"
run remove "$C"
C=$("$SCRATCH" make --repo "$W/endings" HEAD a.txt)
eq "make: the commit's line endings for a single file" 3 "$(wc -c < "$C/a.txt" | tr -d ' ')"
run remove "$C"

NOTHING=$(git commit-tree -m nothing "$(git mktree < /dev/null)")
C=$("$SCRATCH" make "$NOTHING"); RC=$?
eq "make: a commit without files gives an empty copy" "0 " "$RC $(files "$C")"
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
OUT=$(env -u HOME -u XDG_STATE_HOME "$SCRATCH" 2>&1); RC=$?
eq "usage without a HOME" 64 "$RC"
has "usage without a HOME: the text is there" "usage: scratch-copy.sh make" "$OUT"
has "usage: what to do when remove refuses" "do what the refusal says; if it names no step, leave the folder and report the" "$OUT"
OUT=$(env -u HOME -u XDG_STATE_HOME "$SCRATCH" make HEAD 2>&1); RC=$?
eq "make: without a HOME for the record it is refused" 2 "$RC"
mkdir "$R/tmp-inside"
OUT=$(TMPDIR="$R/tmp-inside" "$SCRATCH" make HEAD 2>&1); RC=$?
eq "make: a TMPDIR inside a repository is refused" 2 "$RC"
OUT=$(GIT_CEILING_DIRECTORIES="$R" TMPDIR="$R/tmp-inside" "$SCRATCH" make HEAD 2>&1); RC=$?
eq "make: a TMPDIR inside a repository is refused, whatever GIT_CEILING_DIRECTORIES says" 2 "$RC"
rmdir "$R/tmp-inside"
OUT=$(TMPDIR=/ "$SCRATCH" make HEAD 2>&1); RC=$?
eq "make: a TMPDIR of / is refused" 2 "$RC"
eq "make: what failed or was refused left nothing" "" "$(left)"

echo "--- list"
eq "list: neither folder in the commit" "$(tracked HEAD)" "$("$SCRATCH" make --list HEAD 2> "$W/said" | sort)"
eq "list: nothing on stderr, since there is no copy" "" "$(cat "$W/said")"
# A commit with the folders, in the index and objects only.
ODD="odd/[x] 'é\""
SETTINGS=$(
    export GIT_INDEX_FILE="$W/settings-index"
    git read-tree HEAD
    blob=$(echo x | git hash-object -w --stdin)
    for p in .claude/settings.json .niwa/a dir/.claude/deep/b dir/deep/.niwa/c dir/.Claude/d other/.NIWA \
        .claude-plugin/e dir/x.claude dir/claude/f niwa "$ODD/-f" "odd/x 'é\"/-f"; do
        git update-index --add --cacheinfo "100644,$blob,$p"
    done
    git update-index --add --cacheinfo "120000,$blob,other/deep/.claude"
    git commit-tree -m settings "$(git write-tree)"
)
run make --list "$SETTINGS"
eq "list: both folders are left out at any depth, in any letter case, as folder, file or link; lookalikes stay" \
    "$( (tracked HEAD; printf '%s\n' .claude-plugin/e dir/x.claude dir/claude/f niwa "$ODD/-f" "odd/x 'é\"/-f") | sort)" \
    "$(printf '%s\n' "$OUT" | sort)"
BEFORE=$OUT
OUT=$(GIT_LITERAL_PATHSPECS=1 "$SCRATCH" make --list "$SETTINGS")
eq "list: a setting for how git reads paths lets nothing through" "$BEFORE" "$OUT"
run make --list "$SETTINGS" dir
eq "list: left out below a path too" "dir/claude/f dir/deep/a name dir/run.sh dir/x.claude " \
    "$(printf '%s\n' "$OUT" | sort | line)"
run make --list "$SETTINGS" dir/deep
eq "list: left out below a path further down" "dir/deep/a name" "$OUT"
run make --list "$SETTINGS" "dir/deep/a name"
eq "list: a single file further down" "dir/deep/a name" "$OUT"
run make --list "$SETTINGS" .claude/settings.json
eq "list: a path inside a folder that is left out" 1 "$RC"
run make --list "$SETTINGS" "$ODD/-f"
eq "list: a path is taken as it is written" "$ODD/-f" "$OUT"
run make --list "$SETTINGS" .claude
eq "list: a path that is left out" 1 "$RC"
has "list: and the way for a test that needs it" "git worktree add" "$OUT"
git config core.splitIndex true
BEFORE=$(find .git | sort)
run make --list "$SETTINGS"
eq "list: nothing is written into the repository's git folder" "0 $BEFORE" "$RC $(find .git | sort)"
git config --unset core.splitIndex
ONLY=$(
    export GIT_INDEX_FILE="$W/only-index"
    blob=$(echo x | git hash-object -w --stdin)
    git update-index --add --cacheinfo "100644,$blob,.claude/settings.json"
    git commit-tree -m only "$(git write-tree)"
)
run make --list "$ONLY"
eq "list: a commit with nothing else fails" 1 "$RC"
has "list: and says what is left out" ".claude and .niwa are left out" "$OUT"
OUT=$(env -u HOME -u XDG_STATE_HOME "$SCRATCH" make --list HEAD | sort)
eq "list: works without a HOME" "$(tracked HEAD)" "$OUT"
eq "list: leaves nothing" "" "$(left)"

echo "--- remove refuses"
# These cases share one copy, and each puts right what it broke, so the first
# failure names the cause.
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
mv "$C" "$W/own" && mkdir "$C" && echo theirs > "$C/file"
refused "somebody else's folder in the copy's place" "$C" "$BOX" "isn't the folder"
mv "$C" "$W/theirs" && mv "$W/own" "$C"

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

copy
BOX=${C%/copy}
echo x > "$BOX/helper.py"
refused "a helper's file beside the copy" "$C" "$BOX" "something else is beside the copy"
has "a helper's file beside the copy: names it" "$BOX/helper.py" "$OUT"
has "a helper's file beside the copy: what to do with one's own" "if you made this file, move it out and run remove again" "$OUT"
has "a helper's file beside the copy: what to do with somebody else's" "if you didn't, leave the folder and report the path" "$OUT"
mv "$BOX/helper.py" "$W/helper.py"
run remove "$C"
eq "a helper's file, moved out: the copy goes" "0 removed=$C" "$RC $OUT"
eq "a helper's file, moved out: nothing is left" "" "$(left)"
eq "a helper's file, moved out: the file is kept" x "$(cat "$W/helper.py")"

echo "--- remove finishes"
copy
BOX=${C%/copy}
cp "$BOX/mark" "$W/mark"
rm -rf "$C"
echo 0123456789abcdef0123456789abcdef > "$BOX/mark"
refused "the copy gone, the mark somebody else's" "$C" "$BOX" "the mark"
cp "$W/mark" "$BOX/mark"
run remove "$C"
eq "a removal cut off after the copy: the next one finishes it" "0 removed=$C" "$RC $OUT"
eq "a removal cut off after the copy: nothing is left" "" "$(left)"
copy
BOX=${C%/copy}
rm -rf "$C" "$BOX/mark"
echo x > "$BOX/theirs"
refused "copy and mark gone, something else left there" "$C" "$BOX" "$BOX/theirs"
rm "$BOX/theirs"
run remove "$C"
eq "once that is gone the next removal finishes" "0 removed=$C" "$RC $OUT"
copy
rm -rf "$C" "${C%/copy}/mark"
run remove "$C"
eq "a removal cut off after the mark: the next one finishes it" "0 removed=$C" "$RC $OUT"
eq "a removal cut off after the mark: nothing is left" "" "$(left)"
copy
rm -rf "${C%/copy}"
run remove "$C"
eq "the folder around the copy gone too: exit 0" 0 "$RC"
has "the folder around the copy gone too: says so" "any more; cleared the record" "$OUT"
eq "the folder around the copy gone too: the record goes" "" "$(left)"
copy
BOX=${C%/copy}
mv "$BOX" "$W/own" && mkdir "$BOX"
refused "an empty folder somebody else put around the copy's place" "$C" "$BOX" "isn't the folder"
rmdir "$BOX"
run remove "$C"
if [ "$(id -u)" = 0 ]; then
    echo "SKIP: folders that can't be searched or written to: root gets into every folder"
else
    copy
    chmod 600 "$TMPDIR"
    run remove "$C"
    chmod 700 "$TMPDIR"
    eq "a temporary folder that can't be searched: refused" 2 "$RC"
    has "a temporary folder that can't be searched: says why" "can't look into" "$OUT"
    run remove "$C"
    eq "a temporary folder that can't be searched: the record is kept" "0 removed=$C" "$RC $OUT"
    rm -rf "${C%/copy}"
    copy
    chmod 500 "$C/dir"
    run remove "$C"
    eq "a folder that can't be written to stops the removal" 1 "$RC"
    has "a folder that can't be written to: says what to do" "run remove again" "$OUT"
    chmod 700 "$C/dir"
    run remove "$C"
    eq "put right, the next removal finishes" "0 removed=$C" "$RC $OUT"
fi
copy
"$SCRATCH" remove "$C" > "$W/first" 2>&1 & FIRST=$!
"$SCRATCH" remove "$C" > "$W/second" 2>&1 & SECOND=$!
wait "$FIRST"; FIRST=$?
wait "$SECOND"; SECOND=$?
if [ "$FIRST" = 0 ] || [ "$SECOND" = 0 ]; then
    ok "two removals at once: one of them deletes the copy"
else
    no "two removals at once: one of them deletes the copy" "$FIRST $SECOND $(cat "$W/first" "$W/second")"
fi
eq "two removals at once: nothing is left" "" "$(left)"

echo "--- the skill"
SECTION=$(sed -n '/^### Scratch Copies/,/^### Scripts/p' "$HERE/../SKILL.md" | line)
has "SKILL.md: the script to make a copy with" "scripts/scratch-copy.sh" "$SECTION"
has "SKILL.md: a test that needs the settings folders" "git worktree add" "$SECTION"
has "SKILL.md: a copy that can't be removed" "do what the refusal says; if it names no step, leave the folder and report the path" "$SECTION"
has "SKILL.md: what a helper is given" "Give a helper you ask to make a copy" "$SECTION"

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
