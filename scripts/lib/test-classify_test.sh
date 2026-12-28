#!/usr/bin/env bash
# test-classify_test.sh -- test-classify.sh labels each test file a unit's
# committed diff touched by the shape of its change.
#
# Covers: one diff that adds a test file, appends lines to another, removes a
# line from a third, deletes a fourth and renames a fifth unchanged, labelled
# added, added, edited, edited and unchanged; the head's blob id as the digest
# and `deleted` for a deleted file; a non-test path left out; an uncommitted
# change left out; a test renamed out of the class with an edit still edited;
# a binary test file that changed is edited; the class read from the rules
# file given, so a narrower copy drops a path; a base that names no commit and
# a rules file with no test class (exit 2). test_classify_unit gives the same
# rows with no record, and with a red's record labels a reproducing test or
# harness file changed since the red edited, even one that only gained lines;
# a record that doesn't parse is exit 2.
# After a merge of main, the unit's rows leave out main's tests, also when the
# base is a commit only on the branch; a test both sides edited and a revert to
# main's content stay.
# Names with spaces, quotes, glob characters, a backslash and a non-ASCII
# letter; a diff whose two lists don't agree is no answer; each git call
# test_classify_unit makes failing in turn leaves every row or exit 2.
#
# Usage: bash scripts/lib/test-classify_test.sh
set -uo pipefail
. "$(dirname "$0")/../../scripts/lib/suite-skip.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
command -v git >/dev/null 2>&1 || suite_skip "git not on PATH"
# shellcheck source=test-classify.sh
. "$HERE/test-classify.sh"
RULES="$ROOT/skills/work-on/references/review-level-rules.tsv"

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

W=$(mktemp -d) || { echo "FAIL: could not create a temporary directory"; exit 1; }
trap 'rm -rf "$W"' EXIT
R="$W/repo"
mkdir -p "$R"
cd "$R" || exit 1
git init -q -b main .
git config user.email t@example.com
git config user.name t
mkdir -p tests src
printf 'a1\na2\n' > tests/append_test.sh
printf 'r1\nr2\nr3\n' > tests/remove_test.sh
printf 'd1\n' > tests/delete_test.sh
printf 'm1\nm2\nm3\nm4\nm5\n' > tests/move_test.sh
printf 'o1\no2\no3\no4\no5\no6\n' > tests/out_test.sh
printf 'bin\000ary\n' > tests/fixture_test.bin
printf 'code\n' > src/main.sh
git add -A
git commit -q -m base
BASE=$(git rev-parse HEAD)

printf 'n1\n' > tests/new_test.sh
printf 'a3\n' >> tests/append_test.sh
printf 'r1\nr3\n' > tests/remove_test.sh
git rm -q tests/delete_test.sh
git mv tests/move_test.sh tests/moved_test.sh
mkdir -p docs
git mv tests/out_test.sh docs/out.txt
printf 'o1\no2\no3\no4\no5\n' > docs/out.txt
printf 'bin\000ary2\n' > tests/fixture_test.bin
printf 'more code\n' >> src/main.sh
git add -A
git commit -q -m change
HEAD_SHA=$(git rev-parse HEAD)
# Uncommitted: never part of the diff.
printf 'dirty\n' >> tests/new_test.sh
printf 'u\n' > tests/untracked_test.sh

OUT=$(test_classify "$BASE" "$HEAD_SHA" "$RULES")
eq "test_classify exits 0" 0 $?
label() { printf '%s\n' "$OUT" | awk -F '\t' -v p="$1" '$2 == p { print $1 }'; }
digest() { printf '%s\n' "$OUT" | awk -F '\t' -v p="$1" '$2 == p { print $3 }'; }

eq "a new test file is added" added "$(label tests/new_test.sh)"
eq "a test file that only gained lines is added" added "$(label tests/append_test.sh)"
eq "a test file that lost a line is edited" edited "$(label tests/remove_test.sh)"
eq "a deleted test file is edited" edited "$(label tests/delete_test.sh)"
eq "a rename that changes no line is unchanged" unchanged "$(label tests/moved_test.sh)"
eq "a test renamed out of the class with an edit is still edited" edited "$(label docs/out.txt)"
eq "a binary test file that changed is edited" edited "$(label tests/fixture_test.bin)"
eq "a non-test path is left out" "" "$(label src/main.sh)"
eq "an untracked test file is left out" "" "$(label tests/untracked_test.sh)"
eq "the digest is the blob id at the head" "$(git rev-parse "$HEAD_SHA:tests/new_test.sh")" "$(digest tests/new_test.sh)"
eq "an uncommitted change doesn't move the digest" "$(git rev-parse "$HEAD_SHA:tests/new_test.sh")" "$(git rev-parse HEAD:tests/new_test.sh)"
eq "a deleted file's digest is the word deleted" deleted "$(digest tests/delete_test.sh)"
eq "seven rows, one per test path" 7 "$(printf '%s\n' "$OUT" | grep -c .)"

# The class comes from the rules file passed, not the shipped one.
printf 'class\ttest\t**/new_test.*\n' > "$W/narrow.tsv"
eq "a rules copy with one glob keeps one path" "added	tests/new_test.sh" \
    "$(test_classify "$BASE" "$HEAD_SHA" "$W/narrow.tsv" | cut -f 1,2)"

test_classify 0123456789abcdef0123456789abcdef01234567 "$HEAD_SHA" "$RULES" >/dev/null 2>&1
eq "a base that names no commit: exit 2" 2 $?
printf 'class\tdocs\t*.md\n' > "$W/notest.tsv"
test_classify "$BASE" "$HEAD_SHA" "$W/notest.tsv" >/dev/null 2>&1
eq "a rules file with no test class: exit 2" 2 $?
eq "no rows when nothing changed" "" "$(test_classify "$HEAD_SHA" "$HEAD_SHA" "$RULES")"

# test_classify_unit: the same rows, plus a fix's reproducing tests changed
# since the red.
eq "test_classify_unit with no record: test_classify's rows" "$OUT" "$(test_classify_unit "$BASE" "$HEAD_SHA" "$RULES")"
: > "$W/empty.json"
eq "test_classify_unit with an empty record: the same rows" "$OUT" "$(test_classify_unit "$BASE" "$HEAD_SHA" "$RULES" "$W/empty.json")"
command -v jq >/dev/null 2>&1 && {
    printf '{"red":{"tests":[{"path":"tests/new_test.sh","blob":"%s"}],"harness":[{"path":"src/main.sh","blob":"%s"}]}}\n' \
        "$(git rev-parse "$HEAD_SHA:tests/new_test.sh")" "$(git rev-parse "$BASE:src/main.sh")" > "$W/red.json"
    U=$(test_classify_unit "$BASE" "$HEAD_SHA" "$RULES" "$W/red.json")
    eq "a reproducing test unchanged since the red keeps its label" added \
        "$(printf '%s\n' "$U" | awk -F '\t' '$2 == "tests/new_test.sh" { print $1 }')"
    eq "a harness file changed since the red is added as edited" "edited	src/main.sh	$(git rev-parse "$HEAD_SHA:src/main.sh")" \
        "$(printf '%s\n' "$U" | awk -F '\t' '$2 == "src/main.sh"')"
    printf '{"red":{"tests":[{"path":"tests/append_test.sh","blob":"%s"}]}}\n' "$(git rev-parse "$BASE:tests/append_test.sh")" > "$W/red2.json"
    eq "a reproducing test that only gained lines after the red is edited" edited \
        "$(test_classify_unit "$BASE" "$HEAD_SHA" "$RULES" "$W/red2.json" | awk -F '\t' '$2 == "tests/append_test.sh" { print $1 }')"
    printf 'not json\n' > "$W/bad.json"
    test_classify_unit "$BASE" "$HEAD_SHA" "$RULES" "$W/bad.json" >/dev/null 2>&1
    eq "a record that doesn't parse: exit 2" 2 $?
    # test_classify_red_changed, review-level.sh's red_test_edited: only the
    # recorded paths whose blob at the head differs from the red's.
    eq "test_classify_red_changed lists the harness file changed since the red, not the unchanged test" \
        "src/main.sh	$(git rev-parse "$HEAD_SHA:src/main.sh")" "$(test_classify_red_changed "$HEAD_SHA" "$W/red.json")"
    eq "test_classify_red_changed with an empty record: nothing" "" "$(test_classify_red_changed "$HEAD_SHA" "$W/empty.json")"
    test_classify_red_changed "$HEAD_SHA" "$W/bad.json" >/dev/null 2>&1
    eq "test_classify_red_changed on a record that doesn't parse: exit 2" 2 $?
}
test_classify_unit 0123456789abcdef0123456789abcdef01234567 "$HEAD_SHA" "$RULES" >/dev/null 2>&1
eq "test_classify_unit passes test_classify's exit 2 on" 2 $?

# A merge of the default branch (#1234): the branch edits one test, main then
# adds a test and edits another, and the branch merges main in. Only the
# branch's own edit is the unit's; main's tests were accepted there.
M="$W/merged"
mkdir -p "$M/tests"
cd "$M" || exit 1
git init -q -b main .
git config user.email t@example.com
git config user.name t
printf 'o1\no2\n' > tests/own_test.sh
printf 'x1\nx2\n' > tests/main_test.sh
git add -A
git commit -q -m base
M_BASE=$(git rev-parse HEAD)
git checkout -q -b work
printf 'o1\n' > tests/own_test.sh
git commit -q -am own
git checkout -q main
printf 'n1\n' > tests/merged_new_test.sh
printf 'x1\n' > tests/main_test.sh
git add -A
git commit -q -m main-moves
git update-ref refs/remotes/origin/main "$(git rev-parse main)"
git checkout -q work
git merge -q --no-edit main
M_HEAD=$(git rev-parse HEAD)
MU=$(test_classify_unit "$M_BASE" "$M_HEAD" "$RULES")
if [ "$MU" = "edited	tests/own_test.sh	$(git rev-parse "$M_HEAD:tests/own_test.sh")" ]; then
    ok "after a merge of main, test_classify_unit lists only the run's own test edit"
else
    bad "after a merge of main, test_classify_unit lists only the run's own test edit" \
        "it counts every test the merge brought in as the run's own edit: [$MU]"
fi
M_MAIN=$(git rev-parse main)
eq "test_classify_base after a merge of main: the merge-base with main" "$M_MAIN" "$(test_classify_base "$M_BASE" "$M_HEAD")"
eq "test_classify_base before any merge: the base itself" "$M_BASE" "$(test_classify_base "$M_BASE" "$(git rev-parse HEAD^1)")"
# A shared branch's base isn't on main: it stays the base.
git checkout -q -b shared "$(git rev-parse HEAD^1)"
printf 's1\n' > tests/shared_test.sh
git add -A
git commit -q -m shared-start
S_BASE=$(git rev-parse HEAD)
git merge -q --no-edit main
eq "test_classify_base for a base not on main: the base itself" "$S_BASE" "$(test_classify_base "$S_BASE" "$(git rev-parse HEAD)")"
# With no default branch to read, the base is kept.
git update-ref -d refs/remotes/origin/main
git branch -q -m main trunk
eq "test_classify_base with no default branch: the base itself" "$M_BASE" "$(test_classify_base "$M_BASE" "$M_HEAD")"
cd "$R" || exit 1
# A head on the default branch itself keeps the base: nothing would be left.
eq "test_classify_base for a head on main: the base itself" "$BASE" "$(test_classify_base "$BASE" "$HEAD_SHA")"

# A merge of the default branch onto a base that is only on the branch (#1603):
# a shared branch edits a test before the unit starts, so impl_base isn't an
# ancestor of the merge-base with main. The unit edits its own test, a test
# main also edits, and reverts the shared branch's edit to main's content; main
# edits a test and adds one; the branch merges main in. The unit's three edits
# are its own; main's two tests are not.
SB="$W/shared-base"
mkdir -p "$SB/tests"
cd "$SB" || exit 1
git init -q -b main .
git config user.email t@example.com
git config user.name t
printf 'o1\no2\n' > tests/own_test.sh
printf 'x1\nx2\n' > tests/main_test.sh
printf 'b1\nb2\nb3\nb4\nb5\nb6\nb7\nb8\n' > tests/both_test.sh
printf 'r1\nr2\n' > tests/revert_test.sh
git add -A
git commit -q -m base
git checkout -q -b shared
printf 'r1\nr2\nr3\n' > tests/revert_test.sh
git commit -q -am shared-edit
SB_BASE=$(git rev-parse HEAD)
printf 'o1\n' > tests/own_test.sh
printf 'b1\nb2\nb3\nb4\nb5\nb6\nb7\n' > tests/both_test.sh
printf 'r1\nr2\n' > tests/revert_test.sh
git commit -q -am unit
git checkout -q main
printf 'x1\n' > tests/main_test.sh
printf 'b2\nb3\nb4\nb5\nb6\nb7\nb8\n' > tests/both_test.sh
printf 'n1\n' > tests/main_new_test.sh
git add -A
git commit -q -m main-moves
git update-ref refs/remotes/origin/main "$(git rev-parse main)"
git checkout -q shared
git merge -q --no-edit main >/dev/null
SB_HEAD=$(git rev-parse HEAD)
eq "test_classify_base for a branch-only base after a merge of main: still the base" "$SB_BASE" "$(test_classify_base "$SB_BASE" "$SB_HEAD")"
SU=$(test_classify_unit "$SB_BASE" "$SB_HEAD" "$RULES")
case "$SU" in
    *tests/main_test.sh*) bad "a merge of main onto a branch-only base: main's test edit doesn't count as the unit's own" "main's edit is in the unit's rows: [$SU]" ;;
    *) ok "a merge of main onto a branch-only base: main's test edit doesn't count as the unit's own" ;;
esac
case "$SU" in
    *tests/main_new_test.sh*) bad "a merge of main onto a branch-only base: main's new test isn't listed" "main's new test is in the unit's rows: [$SU]" ;;
    *) ok "a merge of main onto a branch-only base: main's new test isn't listed" ;;
esac
SB_WANT=$(printf 'edited\ttests/both_test.sh\t%s\nedited\ttests/own_test.sh\t%s\nedited\ttests/revert_test.sh\t%s' \
    "$(git rev-parse "$SB_HEAD:tests/both_test.sh")" "$(git rev-parse "$SB_HEAD:tests/own_test.sh")" \
    "$(git rev-parse "$SB_HEAD:tests/revert_test.sh")")
eq "a merge of main onto a branch-only base: the unit's own edit, a test both sides edited and a revert to main's content stay" "$SB_WANT" "$SU"
cd "$R" || exit 1

# Unusual names, each edited, each with its own digest: the two lists of one
# diff are read side by side, so a name read wrong would shift the rows after.
N="$W/names"
mkdir -p "$N/tests"
cd "$N" || exit 1
git init -q -b main .
git config user.email t@example.com
git config user.name t
NAMES=("tests/a space_test.sh" "tests/a'quote\"_test.sh" 'tests/[a]*?_test.sh' 'tests/back\slash_test.sh' "tests/caf$(printf '\303\251')_test.sh" "tests/z_test.sh")
for f in "${NAMES[@]}"; do printf '%s\nsecond\n' "$f" > "$f"; done
printf 'g1\ng2\n' > "tests/gone one_test.sh"
printf 'v1\nv2\nv3\nv4\n' > "tests/move one_test.sh"
printf 'b\000one' > "tests/bin one_test.sh"
git add -A
git commit -q -m base
N_BASE=$(git rev-parse HEAD)
for f in "${NAMES[@]}"; do printf '%s\n' "$f" > "$f"; done
printf 'b\000two' > "tests/bin one_test.sh"
git rm -q "tests/gone one_test.sh"
git mv "tests/move one_test.sh" "tests/moved one_test.sh"
git add -A
git commit -q -m change
N_HEAD=$(git rev-parse HEAD)
NU=$(test_classify_unit "$N_BASE" "$N_HEAD" "$RULES")
N_WRONG=""
for f in "${NAMES[@]}"; do
    grep -qxF -- "edited	$f	$(git rev-parse "$N_HEAD:$f")" <<< "$NU" || N_WRONG="$N_WRONG [$f]"
done
eq "a space, quotes, glob characters, a backslash and a non-ASCII name: each edited, with its own digest" "" "$N_WRONG"
eq "beside them, the binary and the deleted test are edited and the renamed one unchanged" \
    "edited	tests/bin one_test.sh	$(git rev-parse "$N_HEAD:tests/bin one_test.sh")
edited	tests/gone one_test.sh	deleted
unchanged	tests/moved one_test.sh	$(git rev-parse "$N_HEAD:tests/moved one_test.sh")" "$(printf '%s\n' "$NU" | grep ' one_test.sh')"
eq "one row per test" 9 "$(printf '%s\n' "$NU" | grep -c .)"
command -v jq >/dev/null 2>&1 && {
    jq -n --arg p 'tests/back\slash_test.sh' '{red: {tests: [{path: $p, blob: "0"}, {path: "tests/gone one_test.sh", blob: "0"}, {path: "tests/never_test.sh", blob: "0"}]}}' > "$W/names.json"
    eq "a red's test with a backslash in its name is listed once" 1 \
        "$(test_classify_unit "$N_BASE" "$N_HEAD" "$RULES" "$W/names.json" | grep -cF 'back\slash_test.sh')"
    eq "a red's tests the head doesn't have read as deleted" "tests/gone one_test.sh	deleted
tests/never_test.sh	deleted" "$(test_classify_red_changed "$N_HEAD" "$W/names.json" | grep -v slash)"
}

# The two lists of a diff must agree: a path only one has, or a record cut
# short, is no answer rather than a test with no changed line.
Z=0000000000000000000000000000000000000000
printf ':100644 100644 %s %s M\0tests/a_test.sh\0:100644 100644 %s %s M\0tests/b_test.sh\0' "$Z" "$Z" "$Z" "$Z" > "$W/raw2"
printf ':100644 100644 %s %s M\0tests/a_test.sh\0' "$Z" "$Z" > "$W/raw1"
printf '1\t1\ttests/a_test.sh\0001\t1\ttests/b_test.sh\000' > "$W/num2"
printf '1\t1\ttests/a_test.sh\000' > "$W/num1"
printf '1\t1\ttests/b_test.sh\0001\t1\ttests/a_test.sh\000' > "$W/num_swapped"
printf '1\t1\ttests/a_test.sh\0001\t1\ttests/b_t' > "$W/num_cut"
GLOBS=$(awk -F '\t' '$1 == "class" && $2 == "test" { print $3 }' "$RULES")
_tc_rows "$W/raw2" "$W/num2" "$GLOBS" >/dev/null
eq "two lists of the same paths are read" 0 $?
for pair in "raw2 num1" "raw1 num2" "raw2 num_swapped" "raw2 num_cut"; do
    # shellcheck disable=SC2086
    set -- $pair
    _tc_rows "$W/$1" "$W/$2" "$GLOBS" >/dev/null
    eq "lists that don't agree ($pair) are no answer" 1 $?
done

# A git call that fails. Each call test_classify_unit makes is failed in turn,
# by a shell function in git's place: the answer is every row there was, or
# exit 2 with nothing printed. The unit is the shared branch's, which reads the
# default branch's side too, with a red's record.
cd "$SB" || exit 1
printf '{"red":{"tests":[{"path":"tests/own_test.sh","blob":"0"},{"path":"tests/gone_test.sh","blob":"0"}]}}\n' > "$W/fail.json"
# failing_unit <k>: the unit's rows with the k-th git call failing, 0 for none.
failing_unit() {
    : > "$W/calls"
    (
        git() {
            local n=0
            printf '%s\n' "$*" >> "$W/calls"
            while read -r _; do n=$((n + 1)); done < "$W/calls"
            [ "$n" != "$FAIL_AT" ] || return 128
            command git "$@"
        }
        FAIL_AT=$1
        test_classify_unit "$SB_BASE" "$SB_HEAD" "$RULES" "$W/fail.json" 2>/dev/null
    )
}
if command -v jq >/dev/null 2>&1; then
    GOOD=$(failing_unit 0)
    CALLS=$(wc -l < "$W/calls" | tr -d ' ')
    eq "with no call failing, the three edits and the red's deleted test" 4 "$(printf '%s\n' "$GOOD" | grep -c '^edited')"
    k=0 WRONG="" STOPPED=0
    while [ "$k" -lt "$CALLS" ]; do
        k=$((k + 1))
        GOT=$(failing_unit "$k")
        rc=$?
        if [ "$rc" = 2 ]; then
            STOPPED=$((STOPPED + 1))
            [ -z "$GOT" ] || WRONG="$WRONG; call $k exits 2 and prints rows"
            continue
        fi
        [ "$rc" = 0 ] || WRONG="$WRONG; call $k exits $rc"
        while IFS= read -r line; do
            grep -qxF -- "$line" <<< "$GOT" || WRONG="$WRONG; call $k lost [$line]"
        done <<< "$GOOD"
    done
    eq "each of the unit's $CALLS git calls failing: every row, or exit 2 and none" "" "$WRONG"
    [ "$STOPPED" -ge 5 ] && ok "the calls that carry the answer stop it ($STOPPED of $CALLS)" \
        || bad "the calls that carry the answer stop it" "$STOPPED of $CALLS exit 2"
fi

# With the panels' ledger: a test the unit added is compared with what a panel
# last recorded, and each git call failing leaves the edit listed or exits 2.
if command -v jq >/dev/null 2>&1; then
    J="$W/judged"
    git init -q -b main "$J" && cd "$J" || exit 1
    git config user.email t@example.com
    git config user.name t
    mkdir tests
    echo base > README
    git add README && git commit -q -m base
    J_BASE=$(git rev-parse HEAD)
    git checkout -q -b unit
    printf 'one\ntwo\n' > tests/own_test.sh
    printf 'one\n' > tests/gone_test.sh
    printf 'one\n' > tests/grows_test.sh
    git add tests && git commit -q -m "add three"
    J_AT=$(git rev-parse HEAD)
    printf 'one\n' > tests/own_test.sh
    printf 'one\ntwo\n' > tests/grows_test.sh
    git rm -q tests/gone_test.sh
    git commit -q -am "change them"
    J_HEAD=$(git rev-parse HEAD)
    printf '{"seats":{"scrutiny/completeness":{"judged_at":"%s"}}}\n' "$J_AT" > "$W/ledger.json"
    printf '{"seats":{"scrutiny/completeness":{"judged_at":"%s"}}}\n' 0123456789abcdef0123456789abcdef01234567 > "$W/ledger_outside.json"
    echo '[' > "$W/ledger_bad.json"
    # judged <ledger-file>: each row's label and path, sorted, on one line.
    judged() { test_classify_unit "$J_BASE" "$J_HEAD" "$RULES" "" "$1" 2>/dev/null | cut -f 1,2 | LC_ALL=C sort | tr '\t\n' ' ;'; }
    eq "no ledger: the unit's own tests are added" "added tests/grows_test.sh;added tests/own_test.sh;" "$(judged "")"
    eq "with one: a lost line and a deletion are edits, a gained line isn't" \
        "added tests/grows_test.sh;edited tests/gone_test.sh;edited tests/own_test.sh;" "$(judged "$W/ledger.json")"
    eq "a recorded commit outside the history says nothing" "added tests/grows_test.sh;added tests/own_test.sh;" "$(judged "$W/ledger_outside.json")"
    # The same for a commit that is there, on another line of history, where git writes to
    # stderr on every call with nothing wrong.
    printf '{"seats":{"scrutiny/completeness":{"judged_at":"%s"}}}\n' \
        "$(git commit-tree -m aside -p "$J_BASE" "$J_BASE^{tree}")" > "$W/ledger_aside.json"
    echo "$W/no-such-objects" > .git/objects/info/alternates
    eq "nor does one aside, with a stale line in alternates" "added tests/grows_test.sh;added tests/own_test.sh;" "$(judged "$W/ledger_aside.json")"
    rm .git/objects/info/alternates
    # A commit between the record and the head isn't in the object store, which git can
    # answer with the exit of its plain no, though the record is still in the history.
    # Another git may fail there, so exit 2 is right too.
    git commit -q --allow-empty -m later
    J_GONE=".git/objects/$(printf '%s' "$J_HEAD" | cut -c1-2)/$(printf '%s' "$J_HEAD" | cut -c3-)"
    mv "$J_GONE" "$W/gone" || exit 1
    GOT=$(test_classify_unit "$J_BASE" HEAD "$RULES" "" "$W/ledger.json" 2>/dev/null)
    rc=$?
    mv "$W/gone" "$J_GONE" || exit 1
    if [ "$rc" = 2 ]; then
        ok "a commit between the record and the head isn't there: exit 2"
    else
        eq "a commit between the record and the head isn't there: both edits stay" \
            "added tests/grows_test.sh;edited tests/gone_test.sh;edited tests/own_test.sh;" \
            "$(printf '%s\n' "$GOT" | cut -f 1,2 | LC_ALL=C sort | tr '\t\n' ' ;')"
    fi
    # The default branch drops one test the unit never touched and renames
    # another; the unit deletes one it had added.
    git checkout -q main
    mkdir -p tests
    printf 'one\ntwo\nthree\nfour\n' > tests/theirs_test.sh
    printf 'five\nsix\nseven\neight\n' > tests/moves_test.sh
    git add tests && git commit -q -m "main: two tests"
    D_BASE=$(git rev-parse HEAD)
    git checkout -q -b drops
    printf 'one\n' > tests/unit_test.sh
    git add tests && git commit -q -m "add one"
    printf '{"seats":{"scrutiny/completeness":{"judged_at":"%s"}}}\n' "$(git rev-parse HEAD)" > "$W/ledger_drops.json"
    git checkout -q main
    git rm -q tests/theirs_test.sh
    git mv tests/moves_test.sh tests/moved_test.sh
    git commit -q -m "main: one gone, one renamed"
    git checkout -q drops && git merge -q --no-edit main
    dropped() { test_classify_unit "$D_BASE" HEAD "$RULES" "" "$W/ledger_drops.json" 2>/dev/null; }
    eq "the fixture: main renamed one of the two tests" "tests/moved_test.sh" \
        "$(git diff --name-only --no-renames --diff-filter=A "$D_BASE" main)"
    eq "a test main deleted is no row" "tests/unit_test.sh" "$(dropped | cut -f 2 | grep -v moves_test)"
    eq "a test main renamed is no row" "tests/unit_test.sh" "$(dropped | cut -f 2 | grep -v theirs_test)"
    git rm -q tests/unit_test.sh && git commit -q -m "drop the unit's own"
    eq "the unit's own deleted test stays one" "edited	tests/unit_test.sh	deleted" "$(dropped)"
    # On a head the default branch has, it holds the test then and not now, which
    # looks as if the default branch had dropped it.
    git branch -q -f main HEAD
    eq "nor does it go when the default branch has the head" "edited	tests/unit_test.sh	deleted" \
        "$(dropped | grep unit_test)"
    git checkout -q unit

    test_classify_unit "$J_BASE" "$J_HEAD" "$RULES" "" "$W/ledger_bad.json" >/dev/null 2>&1
    eq "a ledger that doesn't parse: exit 2" 2 $?
    failing_judged() {
        : > "$W/calls"
        (
            git() {
                local n=0
                printf '%s\n' "$*" >> "$W/calls"
                while read -r _; do n=$((n + 1)); done < "$W/calls"
                [ "$n" != "$FAIL_AT" ] || return 128
                command git "$@"
            }
            FAIL_AT=$1
            test_classify_unit "$J_BASE" "$J_HEAD" "$RULES" "" "$W/ledger.json" 2>/dev/null
        )
    }
    failing_judged 0 >/dev/null
    CALLS=$(wc -l < "$W/calls" | tr -d ' ')
    k=0 WRONG=""
    while [ "$k" -lt "$CALLS" ]; do
        k=$((k + 1))
        GOT=$(failing_judged "$k")
        rc=$?
        [ "$rc" != 2 ] || continue
        [ "$rc" = 0 ] && [ "$(printf '%s\n' "$GOT" | grep -c '^edited')" -ge 2 ] || WRONG="$WRONG; call $k exits $rc without both edits"
    done
    eq "each of the $CALLS git calls failing with a ledger: both edits, or exit 2" "" "$WRONG"
fi
cd "$R" || exit 1

echo
echo "test-classify: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
