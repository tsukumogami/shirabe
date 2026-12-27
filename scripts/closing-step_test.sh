#!/usr/bin/env bash
# closing-step_test.sh -- scripts/closing-step.sh against a throwaway instance:
# a clone pushed to a local bare remote, plus a linked worktree of it.
#
# Covers: a stray untracked file, one in a new directory, and an ignored one
# (not stray); names and commit subjects that end in half a UTF-8 character; an
# unpushed commit; a branch with no upstream; a detached HEAD; the pass once
# both are resolved, with the instance root, the worktree still there at the
# pushed head, and done=yes only from outside the worktree; the instance root of
# a linked worktree and from --instance; a repository's core.fsmonitor and hooks
# never running, nor its gpg.program under log.showSignature; and exit 2 with
# git off PATH or a directory that is no work tree.
#
# Usage: bash scripts/closing-step_test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/closing-step.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/closing-step-test.XXXXXX") || exit 1
trap 'case "$T" in */closing-step-test.*) rm -rf "$T" ;; esac' EXIT
T=$(cd "$T" && pwd -P) || exit 1
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
check() { if eval "$2"; then ok "$1"; else bad "$1" "$2 :: rc=${rc-} out=${OUT-}"; fi; }

export HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com \
    GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
unset GIT_DIR GIT_WORK_TREE
mkdir -p "$HOME" "$T/inst" "$T/bin-nogit" || exit 1
INST="$T/inst"
REPO="$INST/repo"
git init -q --bare -b main "$T/remote.git" || exit 1
git init -q -b main "$REPO" || exit 1
git -C "$REPO" remote add origin "$T/remote.git" || exit 1
printf 'ignored.log\n' >"$REPO/.gitignore"
printf 'one\n' >"$REPO/a.txt"
git -C "$REPO" add -A || exit 1
git -C "$REPO" commit -q -m first || exit 1
git -C "$REPO" push -q -u origin main || exit 1

run() { (cd "${RUN_CWD:-$T}" && bash "$SCRIPT" "$@"); }

echo "== a clean, pushed worktree passes =="
OUT=$(run "$REPO" 2>&1); rc=$?
check "exit 0" '[ "$rc" -eq 0 ]'
check "closing=pass" 'grep -qx "closing=pass" <<<"$OUT"'
check "instance root is the directory above the repository" 'grep -qx "instance=$INST" <<<"$OUT"'
check "done=yes from outside the worktree" 'grep -qx "done=yes" <<<"$OUT"'

echo "== an ignored file is not stray =="
: >"$REPO/ignored.log"
OUT=$(run "$REPO" 2>&1); rc=$?
check "exit 0 with an ignored file" '[ "$rc" -eq 0 ]'

echo "== a stray file blocks =="
printf 'stray\n' >"$REPO/stray.txt"
mkdir -p "$REPO/newdir"
printf 'deep\n' >"$REPO/newdir/deep file.txt"
OUT=$(run "$REPO" 2>&1); rc=$?
check "exit 1" '[ "$rc" -eq 1 ]'
check "closing=blocked first" '[ "${OUT%%$'"'"'\n'"'"'*}" = closing=blocked ]'
check "names the stray file" 'grep -qx "stray: stray.txt" <<<"$OUT"'
check "names a file in a new directory by its full path" 'grep -qx "stray: newdir/deep file.txt" <<<"$OUT"'
check "does not name the ignored file" '! grep -q "ignored.log" <<<"$OUT"'
rm -rf "$REPO/stray.txt" "$REPO/newdir"

echo "== a name that ends in half a UTF-8 character hides no other =="
# The list comes from a stand-in `git status`: macOS's file system takes no such name.
UTF8=""
for l in C.UTF-8 en_US.UTF-8; do
    # shellcheck disable=SC2016 # expanded by the bash it starts
    [ -n "$UTF8" ] || [ "$(LC_ALL=$l bash -c 's=$(printf "\303\251"); echo "${#s}"' 2>/dev/null)" != 1 ] || UTF8=$l
done
if [ -z "$UTF8" ]; then
    echo "skip names and commit subjects that end in half a UTF-8 character (no UTF-8 locale here)"
else
    mkdir -p "$T/bin-list"
    printf '?? caf\351\0?? next.txt\0?? last\351\0' >"$T/bin-list/list"
    printf '#!/bin/bash\ncase " $* " in *" --untracked-files=all "*) exec /bin/cat %q ;; esac\nexec %q "$@"\n' \
        "$T/bin-list/list" "$(command -v git)" >"$T/bin-list/git"
    chmod +x "$T/bin-list/git"
    OUT=$(LC_ALL=$UTF8 PATH="$T/bin-list:$PATH" run "$REPO" 2>&1); rc=$?
    check "exit 1" '[ "$rc" -eq 1 ]'
    check "the name after it is listed" 'LC_ALL=C grep -qx "stray: next.txt" <<<"$OUT"'
    check "such a name in last place is listed itself" 'LC_ALL=C grep -q "^stray: last" <<<"$OUT"'
    check "three in all" '[ "$(LC_ALL=C grep -c "^stray: " <<<"$OUT")" -eq 3 ]'
    # The same end on the subjects of two commits: git stores them as UTF-8, and
    # prints the last letter as that one byte when its log is set to Latin-1.
    git -C "$REPO" config i18n.logOutputEncoding ISO-8859-1 || exit 1
    git -C "$REPO" commit -q --allow-empty -m "$(printf 'one\303\251')" || exit 1
    git -C "$REPO" commit -q --allow-empty -m "$(printf 'two\303\251')" || exit 1
    OUT=$(LC_ALL=$UTF8 run "$REPO" 2>&1); rc=$?
    check "exit 1 on two commits with such subjects" '[ "$rc" -eq 1 ]'
    check "each is named" '[ "$(LC_ALL=C grep -c "^unpushed: " <<<"$OUT")" -eq 2 ]'
    git -C "$REPO" config --unset i18n.logOutputEncoding || exit 1
    git -C "$REPO" reset -q --hard origin/main || exit 1
fi

echo "== an unpushed commit blocks =="
printf 'two\n' >>"$REPO/a.txt"
git -C "$REPO" commit -q -am second || exit 1
SECOND=$(git -C "$REPO" rev-parse HEAD)
OUT=$(run "$REPO" 2>&1); rc=$?
check "exit 1" '[ "$rc" -eq 1 ]'
check "closing=blocked" 'grep -qx "closing=blocked" <<<"$OUT"'
check "names the unpushed commit" 'grep -qx "unpushed: $SECOND second" <<<"$OUT"'

echo "== stray file and unpushed commit together, then resolved =="
printf 'stray\n' >"$REPO/stray.txt"
OUT=$(run "$REPO" 2>&1); rc=$?
check "exit 1 naming both" '[ "$rc" -eq 1 ] && grep -qx "stray: stray.txt" <<<"$OUT" && grep -q "^unpushed: $SECOND" <<<"$OUT"'
rm -f "$REPO/stray.txt"
git -C "$REPO" push -q origin main || exit 1
OUT=$(run "$REPO" 2>&1); rc=$?
check "exit 0 once both are resolved" '[ "$rc" -eq 0 ] && grep -qx "closing=pass" <<<"$OUT"'
check "the worktree still exists at the pushed head" \
    '[ -d "$REPO" ] && [ "$(git -C "$REPO" rev-parse HEAD)" = "$(git --git-dir="$T/remote.git" rev-parse main)" ]'

echo "== done only from outside the worktree =="
OUT=$(RUN_CWD="$REPO" run "$REPO" 2>"$T/err"); rc=$?
check "exit 0, done=no from inside the worktree" '[ "$rc" -eq 0 ] && grep -qx "done=no" <<<"$OUT" && ! grep -q "done=yes" <<<"$OUT"'
check "says where to move" 'grep -q "cd $INST" "$T/err"'
OUT=$(RUN_CWD="$INST" run "$REPO" 2>&1); rc=$?
check "done=yes from the instance root" '[ "$rc" -eq 0 ] && grep -qx "done=yes" <<<"$OUT"'

echo "== no upstream, detached HEAD =="
git -C "$REPO" checkout -q -b topic || exit 1
OUT=$(run "$REPO" 2>&1); rc=$?
check "a branch with no upstream blocks" '[ "$rc" -eq 1 ] && grep -qx "closing=blocked" <<<"$OUT" && grep -q "^no-upstream: topic" <<<"$OUT"'
git -C "$REPO" checkout -q --detach || exit 1
OUT=$(run "$REPO" 2>&1); rc=$?
check "a detached HEAD blocks" '[ "$rc" -eq 1 ] && grep -q "^detached: " <<<"$OUT"'
git -C "$REPO" checkout -q main || exit 1

echo "== a linked worktree, and --instance =="
git -C "$REPO" worktree add -q -b wt-branch "$INST/.wt/linked" || exit 1
git -C "$INST/.wt/linked" push -q -u origin wt-branch || exit 1
OUT=$(run "$INST/.wt/linked" 2>&1); rc=$?
check "a linked worktree's instance root is above the main checkout" '[ "$rc" -eq 0 ] && grep -qx "instance=$INST" <<<"$OUT"'
mkdir -p "$T/other-root"
OUT=$(run "$REPO" --instance "$T/other-root" 2>&1); rc=$?
check "--instance is the root printed" '[ "$rc" -eq 0 ] && grep -qx "instance=$T/other-root" <<<"$OUT"'
OUT=$(run "$REPO" --instance "$T/nope" 2>&1); rc=$?
check "--instance that is no directory exits 2" '[ "$rc" -eq 2 ]'

echo "== the repository's own configuration runs nothing =="
git -C "$REPO" config core.fsmonitor "$T/fsmonitor.sh"
printf '#!/bin/sh\n: >"%s/fsmonitor-ran"\n' "$T" >"$T/fsmonitor.sh"
chmod +x "$T/fsmonitor.sh"
OUT=$(run "$REPO" 2>&1); rc=$?
check "core.fsmonitor did not run" '[ "$rc" -eq 0 ] && [ ! -e "$T/fsmonitor-ran" ]'
git -C "$REPO" config --unset core.fsmonitor
# With log.showSignature on, git log starts gpg.program for a signed commit and
# prints what it says among the commits. The signature here is no real one, and
# the stand-in only says a line.
printf '#!/bin/sh\n: >"%s/gpg-ran"\nprintf "a line from gpg\\n" >&2\nexit 1\n' "$T" >"$T/gpg.sh"
chmod +x "$T/gpg.sh"
git -C "$REPO" config log.showSignature true
git -C "$REPO" config gpg.program "$T/gpg.sh"
git -C "$REPO" commit -q --allow-empty -m signed || exit 1
SIGNED=$(git -C "$REPO" cat-file commit HEAD | awk '{ print } /^committer / && !d {
    print "gpgsig -----BEGIN PGP SIGNATURE-----"; print " "; print " -----END PGP SIGNATURE-----"; d = 1 }' \
    | git -C "$REPO" hash-object -t commit -w --stdin) || exit 1
git -C "$REPO" reset -q --hard "$SIGNED" || exit 1
git -C "$REPO" log -1 >/dev/null 2>&1
check "the fixture's own log starts the stand-in" '[ -e "$T/gpg-ran" ]'
rm -f "$T/gpg-ran"
OUT=$(run "$REPO" 2>&1); rc=$?
check "log.showSignature adds no line to the unpushed commits" \
    '[ "$rc" -eq 1 ] && [ "$(grep "^unpushed: " <<<"$OUT")" = "unpushed: $SIGNED signed" ]'
check "and gpg.program did not run" '[ ! -e "$T/gpg-ran" ]'
git -C "$REPO" config --unset log.showSignature
git -C "$REPO" config --unset gpg.program
git -C "$REPO" reset -q --hard origin/main || exit 1

echo "== environment faults exit 2 =="
OUT=$(cd "$T" && PATH="$T/bin-nogit" "$BASH" "$SCRIPT" "$REPO" 2>&1); rc=$?
check "git not on PATH exits 2" '[ "$rc" -eq 2 ]'
mkdir -p "$T/plain"
OUT=$(run "$T/plain" 2>&1); rc=$?
check "a directory outside any work tree exits 2" '[ "$rc" -eq 2 ]'
OUT=$(run "$T/missing" 2>&1); rc=$?
check "a missing directory exits 2" '[ "$rc" -eq 2 ]'
OUT=$(run 2>&1); rc=$?
check "no worktree named exits 2" '[ "$rc" -eq 2 ]'

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
