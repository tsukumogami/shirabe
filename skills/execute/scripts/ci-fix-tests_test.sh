#!/usr/bin/env bash
# ci-fix-tests_test.sh -- ci-fix-tests.sh against a git fixture and a koto
# stand-in.
# Part of the execute skill
#
# Covers:
#   0  every commit that changes a test is in a child's stretch; a
#      production-only commit outside one; a child's own rules copy decides
#      what is a test; a fix round's stretch counts too; no child, and no test
#      changed
#   1  a test edited or added outside every stretch, named: after the last
#      count, between two children's stretches, with a sibling's later count
#      over it, and with no child counted at all
#   the way back: restoring the file clears it; restoring it and changing it in
#      a round clears it; a round that starts from the unjudged content clears
#      it only by ending at the judged content, not by passing through it
#   merges of the default branch: tests they bring in don't count, one the
#      merge's author changed does, resolved to either side included; a round
#      that then changes it clears it; a merge of another branch counts whole
#   2  a start or head that is missing, isn't 40 hex, names no commit or isn't
#      an ancestor of HEAD, no default branch, a failed children listing
#   concurrent steps: a landed step's rebased start and head stand in for its
#      child's own, a landed record with no start exits 2, a stopped step's
#      child is skipped, a staged one is not mapped, an unreadable
#      step_group.jsonl exits 2
#   it writes nothing: the stand-in logs every koto write and the log stays
#   empty; the work tree and refs are unchanged
#
# Usage: bash skills/execute/scripts/ci-fix-tests_test.sh
set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/ci-fix-tests.sh"
RULES="$HERE/../../work-on/references/review-level-rules.tsv"
command -v jq  >/dev/null 2>&1 || suite_skip "jq not on PATH"
command -v git >/dev/null 2>&1 || suite_skip "git not on PATH"

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) ok "$1" ;; *) bad "$1" "[$3] lacks [$2]" ;; esac; }

W=$(mktemp -d "${TMPDIR:-/tmp}/ci-fix-tests-test.XXXXXX") || { echo "FAIL: no temporary directory"; exit 1; }
ktg_on_exit 'rm -rf "$W"'
export HOME="$W/home"
mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t

# --- koto stand-in: `workflows --children <s>` lists the directories under
# $SHIM_STORE/<s>/ as children (exit 1 when $SHIM_STORE/<s>.fail exists), each
# with the step its `task` file names as task_name, as koto does, and with no
# task_name when it has no such file;
# `context exists|get <child> <key>` reads $SHIM_STORE/children/<child>/<key>.
# Every other call is logged to $SHIM_LOG as a write and fails.
BIN="$W/bin"
STORE="$W/store"
export SHIM_STORE="$STORE" SHIM_LOG="$W/koto.writes"
mkdir -p "$BIN" "$STORE/children"
: > "$SHIM_LOG"
cat > "$BIN/koto" <<'SHIM'
#!/usr/bin/env bash
if [ "$1 ${2-}" = "workflows --children" ]; then
    [ ! -e "$SHIM_STORE/$3.fail" ] || { echo "shim: listing failed" >&2; exit 1; }
    for d in "$SHIM_STORE/$3"/*/; do
        [ -d "$d" ] || continue
        t=""
        [ ! -f "$d/task" ] || t=$(cat "$d/task")
        jq -nc --arg n "$(basename "$d")" --arg p "$3" --arg t "$t" \
            '{name: $n, parent_workflow: $p} + (if $t == "" then {} else {task_name: $t} end)'
    done | jq -s .
    exit 0
fi
if [ "$1" = context ]; then
    f="$SHIM_STORE/children/$3/$4"
    case "$2" in
        exists) [ -f "$f" ]; exit $? ;;
        get) [ -f "$f" ] || exit 1; cat "$f"; exit 0 ;;
    esac
fi
printf '%s\n' "$*" >> "$SHIM_LOG"
exit 2
SHIM
chmod +x "$BIN/koto"

# child <parent> <child> [<counted head> [<rules file>]]: a child session,
# with the keys given, and START (else C0, the commit the shared branch left
# main at) as its impl_base. It belongs to the step TASK names, else the one
# its name says; a fix round belongs to none.
child() {
    mkdir -p "$STORE/$1/$2" "$STORE/children/$2"
    case "$2" in
        *-fix-*) ;;
        *) printf '%s' "${TASK:-${2#"$1".}}" > "$STORE/$1/$2/task" ;;
    esac
    [ "${START-$C0}" = "" ] || printf '%s\n' "${START-$C0}" > "$STORE/children/$2/impl_base"
    [ -z "${3:-}" ] || printf '%s\n' "$3" > "$STORE/children/$2/counted_head"
    [ -z "${4:-}" ] || cp "$4" "$STORE/children/$2/review_level_rules.tsv"
}

R="$W/repo"
mkdir -p "$R/tests"
cd "$R" || exit 1
git init -q -b main .
printf '#!/bin/sh\necho "Hello, $1!"\n' > greet.sh
printf '#!/bin/sh\n[ "$(./greet.sh World)" = "Hello, World!" ]\n' > tests/greet_test.sh
git add -A && git commit -q -m base
C0=$(git rev-parse HEAD)
git checkout -q -b shared

OUT="" ERR="" RC=0
run() {
    OUT=$(cd "$R" && PATH="$BIN:$PATH" bash "$SCRIPT" "$@" 2>"$W/err")
    RC=$?
    ERR=$(cat "$W/err")
}

echo "--- 0: nothing to judge"
child p0 p0.step-1 "$C0"
run p0
eq "the counted head is HEAD: exit 0" 0 "$RC"
has "says nothing changed" "judged: the shared branch changes no test file" "$OUT"

printf 'echo more\n' >> greet.sh
git commit -q -am "fix: a production-only CI fix"
C1=$(git rev-parse HEAD)
run p0
eq "a production-only commit after the counted head: exit 0" 0 "$RC"

echo "--- 1: a test changed after the counted head"
sed -i.bak 's/World!/World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git commit -q -am "fix: a CI fix that edits a test"
C2=$(git rev-parse HEAD)
run p0
eq "an edited test after the counted head: exit 1" 1 "$RC"
has "the edited test is named" "untested: tests/greet_test.sh" "$OUT"
has "stderr says to start a fix round" "start a fix round" "$ERR"

printf '#!/bin/sh\ntrue\n' > tests/new_test.sh
git add -A && git commit -q -m "test: a new test"
C3=$(git rev-parse HEAD)
run p0
eq "a new test too: exit 1" 1 "$RC"
has "the new test is named" "untested: tests/new_test.sh" "$OUT"

echo "--- the stretches"
child p1 p1.step-1 "$C1"
START=$C1 child p1 p1.step-1-fix-1 "$C3"
run p1
eq "a fix round's stretch counts: exit 0" 0 "$RC"
has "says every test is judged" "judged: every test file" "$OUT"
child p3 p3.step-1 "$C1"
START=$C1 child p3 p3.step-2 "$C2"
run p3
eq "a test added after the last count: exit 1" 1 "$RC"
eq "only the test added since is named" "untested: tests/new_test.sh" "$OUT"
# step-1 edits a test after its last count, then step-2 starts and counts.
child p2 p2.step-1 "$C1"
START=$C2 child p2 p2.step-2 "$C3"
run p2
eq "an edit between two stretches, with a later count: exit 1" 1 "$RC"
eq "only the test edited between them is named" "untested: tests/greet_test.sh" "$OUT"

# at <name> <commit>: a branch of its own at <commit>, for one scenario.
at() { git checkout -q -b "$1" "$2"; }
# edit <file> <line>: adds the line, and commits.
edit() { printf '%s\n' "$2" >> "$1"; git add "$1" && git commit -q -m "$1: $2"; git rev-parse HEAD; }
# restore <commit> <file>
restore() { git checkout -q "$1" -- "$2" && git commit -q -m "restore $2"; git rev-parse HEAD; }

at sibling "$C1"
S1=$(edit tests/greet_test.sh 'echo judged')
S2=$(edit tests/greet_test.sh 'echo late, only adds')
S3=$(edit greet.sh 'echo sibling')
START=$C1 child s1 s1.step-1 "$S1"
START=$S2 child s1 s1.step-2 "$S3"
run s1
eq "a late edit that only adds lines, a sibling counted after it: exit 1" 1 "$RC"
eq "the file is named" "untested: tests/greet_test.sh" "$OUT"
S4=$(restore "$S1" tests/greet_test.sh)
run s1
eq "the judged content put back: exit 0" 0 "$RC"
S5=$(edit tests/greet_test.sh 'echo wanted')
run s1
eq "changed again outside a stretch: exit 1" 1 "$RC"
START=$S4 child s1 s1.step-1-fix-1 "$S5"
run s1
eq "restored, then changed inside a fix round: exit 0" 0 "$RC"
at unrestored "$S2"
U1=$(edit tests/greet_test.sh 'echo round')
START=$C1 child s2 s2.step-1 "$S1"
START=$S2 child s2 s2.step-1-fix-1 "$U1"
run s2
eq "a round that starts from the unjudged content doesn't clear it: exit 1" 1 "$RC"
at round-restores "$S2"
START=$C1 child s4 s4.step-1 "$S1"
V1=$(restore "$S1" tests/greet_test.sh)
START=$S2 child s4 s4.step-1-fix-1 "$V1"
run s4
eq "a round that starts from it and ends at the judged content: exit 0" 0 "$RC"
V2=$(restore "$S2" tests/greet_test.sh)
START=$S2 child s4 s4.step-1-fix-1 "$V2"
run s4
eq "a round that starts from it, restores it and commits it again: exit 1" 1 "$RC"
eq "the test it put back is named" "untested: tests/greet_test.sh" "$OUT"
V3=$(restore "$S1" tests/greet_test.sh)
V4=$(restore "$S2" tests/greet_test.sh)
START=$V3 child s4 s4.step-1-fix-2 "$V4"
run s4
eq "a second round, started once it is restored, clears it: exit 0" 0 "$RC"
at late-new "$S1"
N1=$(edit tests/late_test.sh 'echo late')
START=$C1 child s5 s5.step-1 "$S1"
run s5
eq "a test added after the count: exit 1" 1 "$RC"
N2=$(git rm -q tests/late_test.sh && git commit -q -m "take it out" && git rev-parse HEAD)
N3=$(restore "$N1" tests/late_test.sh)
START=$N2 child s5 s5.step-1-fix-1 "$N3"
run s5
eq "taken out, then added again inside a fix round: exit 0" 0 "$RC"
at deleted "$S1"
git rm -q tests/greet_test.sh && git commit -q -m "drop a test"
START=$C1 child s3 s3.step-1 "$S1"
run s3
eq "a test deleted after the count: exit 1" 1 "$RC"
at renamed "$S1"
git mv tests/greet_test.sh tests/hello_test.sh && git commit -q -m "rename a test"
run s3
eq "a test renamed after the count: exit 1" 1 "$RC"
has "its new path is named" "untested: tests/hello_test.sh" "$OUT"

echo "--- merges"
git checkout -q main
printf 'main\n' > tests/main_test.sh
printf '#!/bin/sh\n[ "$(./greet.sh Main)" = "Hello, Main!" ]\n' > tests/greet_test.sh
git add tests && git commit -q -m "main moves on"
M1=$(git rev-parse HEAD)
at clean-merge "$C1"
git merge -q -m "take main in" main
START=$C0 child m1 m1.step-1 "$C1"
run m1
eq "tests a merge of main brings in don't count: exit 0" 0 "$RC"
edit tests/main_test.sh late > "$W/null"
run m1
eq "a late edit to one of them does: exit 1" 1 "$RC"
eq "and it alone is named" "untested: tests/main_test.sh" "$OUT"

# conflict <branch> <how>: the shared branch at S1, whose greet_test.sh
# conflicts with main's, merged and resolved <how>. S1 is the last count.
conflict() {
    at "$1" "$S1"
    git merge -q -m "take main in" main > "$W/null" 2>&1
    case "$2" in
        ours) git checkout -q --ours tests/greet_test.sh ;;
        theirs) git checkout -q --theirs tests/greet_test.sh ;;
        both) printf '#!/bin/sh\ntrue\n' > tests/greet_test.sh ;;
    esac
    git add tests && git commit -q -m "take main in"
    X=$(git rev-parse HEAD)
    START=$C1 child "$1" "$1.step-1" "$S1"
    run "$1"
    eq "a test changed while resolving a merge ($2): exit 1" 1 "$RC"
    eq "it alone is named ($2)" "untested: tests/greet_test.sh" "$OUT"
}
for how in ours theirs; do
    conflict "res-$how" "$how"
    Y=$(edit tests/greet_test.sh 'echo round')
    START=$X child "res-$how" "res-$how.step-1-fix-1" "$Y"
    run "res-$how"
    eq "resolved to one side ($how), then changed in a fix round: exit 0" 0 "$RC"
done
conflict res-both both
Y=$(edit tests/greet_test.sh 'echo round')
START=$X child res-both res-both.step-1-fix-1 "$Y"
run res-both
eq "a round from the resolved content doesn't clear it: exit 1" 1 "$RC"
at res-again "$X"
restore "$M1" tests/greet_test.sh > "$W/null"
Y=$(restore "$X" tests/greet_test.sh)
START=$C1 child res-again res-again.step-1 "$S1"
START=$X child res-again res-again.step-1-fix-1 "$Y"
run res-again
eq "a round that passes through one side and ends at the resolved content: exit 1" 1 "$RC"
git checkout -q res-both
Y=$(restore "$M1" tests/greet_test.sh)
rm -r "$STORE/res-both/res-both.step-1-fix-1"
run res-both
eq "main's content put back, not judged yet: exit 1" 1 "$RC"
Z=$(edit tests/greet_test.sh 'echo again')
START=$Y child res-both res-both.step-1-fix-2 "$Z"
run res-both
eq "main's content put back, then changed in a fix round: exit 0" 0 "$RC"
conflict in-stretch both
START=$C1 child in-stretch in-stretch.step-1 "$X"
run in-stretch
eq "a merge resolved inside a stretch is judged with it: exit 0" 0 "$RC"

at topic "$C1"
edit tests/topic_test.sh topic > "$W/null"
at other-merge "$C1"
git merge -q --no-ff -m "take a topic branch in" topic
run m1
eq "a merge of another branch brings in unjudged tests: exit 1" 1 "$RC"
eq "they are named" "untested: tests/topic_test.sh" "$OUT"
git checkout -q shared

echo "--- no child counted"
mkdir -p "$STORE/p5"
run p5
eq "no child: every test the branch changed is unjudged: exit 1" 1 "$RC"
has "the edited test is named" "untested: tests/greet_test.sh" "$OUT"
has "the added test is named" "untested: tests/new_test.sh" "$OUT"
child p6 p6.step-1
run p6
eq "a child with no counted head covers nothing: exit 1" 1 "$RC"
at untouched "$C1"
run p6
eq "no counted head and no test changed: exit 0" 0 "$RC"
git checkout -q shared

echo "--- the child's rules copy"
printf 'class\ttest\t**/spec/**\n' > "$W/narrow.tsv"
child p4 p4.step-1 "$C1" "$W/narrow.tsv"
run p4
eq "a rules copy whose test class has no tests/: exit 0" 0 "$RC"

echo "--- 2: could not decide"
child p7a p7a.step-1 "$C3"
START="" child p7a p7a.step-2 "$C3"
run p7a
eq "a counted child with no start: exit 2" 2 "$RC"
has "names the child and the key" "p7a.step-2 recorded no impl_base" "$ERR"
START=nope child p7b p7b.step-1 "$C3"
run p7b
eq "a start that isn't hex: exit 2" 2 "$RC"
child p7 p7.step-1 "$C3"
child p7 p7.step-2 "not-a-head"
run p7
eq "a head that isn't hex: exit 2" 2 "$RC"
has "names the child" "p7.step-2" "$ERR"
child p8 p8.step-1 "${C3:0:12}"
run p8
eq "a short head: exit 2" 2 "$RC"
child p9 p9.step-1 0123456789abcdef0123456789abcdef01234567
run p9
eq "a head that names no commit: exit 2" 2 "$RC"
git checkout -q -b side "$C0"
printf 'side\n' > SIDE.md && git add SIDE.md && git commit -q -m side
SIDE=$(git rev-parse HEAD)
git checkout -q shared
child p10 p10.step-1 "$C3"
child p10 p10.step-2 "$SIDE"
run p10
eq "a head that isn't an ancestor of HEAD: exit 2" 2 "$RC"
has "says it isn't an ancestor" "not an ancestor of HEAD" "$ERR"
git clone -q "$R" "$W/bare" && git -C "$W/bare" remote remove origin
OUT=$(cd "$W/bare" && git branch -q -D main 2>/dev/null; PATH="$BIN:$PATH" bash "$SCRIPT" p0 2>"$W/err")
eq "no default branch resolves: exit 2" 2 "$?"

echo "--- concurrent steps: a step rebased when it landed"
# step-2 counted on its step branch (SIDE, off the shared branch); its
# landed record names where the rebase put its commits on the shared branch.
child p12 p12.step-1 "$C1"
child p12 p12.step-2 "$SIDE"
mkdir -p "$STORE/children/p12"
printf '%s\n' '{"event":"cut","step":"step-2","branch":"main--step-2"}' \
    "{\"event\":\"landed\",\"step\":\"step-2\",\"base\":\"$C1\",\"counted\":\"$C3\",\"head\":\"$C3\"}" > "$STORE/children/p12/step_group.jsonl"
run p12
eq "a landed step's start and head stand in for its child's: exit 0" 0 "$RC"
printf '%s\n' "{\"event\":\"landed\",\"step\":\"step-2\",\"base\":\"$C2\",\"counted\":\"$C3\",\"head\":\"$C3\"}" > "$STORE/children/p12/step_group.jsonl"
run p12
eq "a commit before the landed start is outside it: exit 1" 1 "$RC"
eq "the test it edits is named" "untested: tests/greet_test.sh" "$OUT"
printf '%s\n' "{\"event\":\"landed\",\"step\":\"step-2\",\"counted\":\"$C3\",\"head\":\"$C3\"}" > "$STORE/children/p12/step_group.jsonl"
run p12
eq "a landed record with no start: exit 2" 2 "$RC"
has "says which start is missing" "p12.step-2 recorded no landed base" "$ERR"
# The step's child counted at C1 and committed C2 and C3 after it.
printf '%s\n' "{\"event\":\"landed\",\"step\":\"step-2\",\"base\":\"$C0\",\"counted\":\"$C1\",\"head\":\"$C3\"}" > "$STORE/children/p12/step_group.jsonl"
run p12
eq "a commit the landed step made after its counted one is outside it: exit 1" 1 "$RC"
has "the test it edits is named" "untested: tests/greet_test.sh" "$OUT"
printf '%s\n' "{\"event\":\"landed\",\"step\":\"step-2\",\"base\":\"$C1\",\"counted\":\"\",\"head\":\"$C3\"}" > "$STORE/children/p12/step_group.jsonl"
run p12
eq "a landed step whose counted commit isn't known: exit 2" 2 "$RC"
has "says so in plain words" "step step-2 landed with no record of which commits p12.step-2 counted, and no fix round covers them" "$ERR"
START=$C2 child p12 p12.step-2-fix-1 "$C3"
run p12
eq "a round over some of its commits doesn't settle it: exit 2" 2 "$RC"
START=$C1 child p12 p12.step-2-fix-1 "$C3"
run p12
eq "the round it landed through covers them all: exit 0" 0 "$RC"
rm -r "$STORE/p12/p12.step-2-fix-1"
# The same, with step-2's child named step-2-2 because step-2 was taken, and a
# step of its own called step-2-2: the record is found by the step koto's list
# gives, never by the child's name.
child p16 p16.step-1 "$C1"
TASK=step-2 child p16 p16.step-2-2 "$SIDE"
mkdir -p "$STORE/children/p16"
printf '%s\n' "{\"event\":\"landed\",\"step\":\"step-2\",\"base\":\"$C1\",\"counted\":\"$C3\",\"head\":\"$C3\"}" > "$STORE/children/p16/step_group.jsonl"
run p16
eq "a child named <step>-2 is read under its step: exit 0" 0 "$RC"
child p17 p17.step-1 "$C3"
TASK=step-2 child p17 p17.step-2-2 "$SIDE"
mkdir -p "$STORE/children/p17"
printf '%s\n' "{\"event\":\"landed\",\"step\":\"step-2-2\",\"base\":\"$C1\",\"counted\":\"$C3\",\"head\":\"$C3\"}" > "$STORE/children/p17/step_group.jsonl"
run p17
eq "another step's record of that name isn't read for it: exit 2" 2 "$RC"
child p13 p13.step-1 "$C2"
child p13 p13.step-2 "$SIDE"
mkdir -p "$STORE/children/p13"
printf '%s\n' '{"event":"stopped","step":"step-2","child_state":"done_blocked"}' > "$STORE/children/p13/step_group.jsonl"
run p13
eq "a stopped step's child is skipped: the other head decides, exit 1" 1 "$RC"
has "the test added after the other head is named" "untested: tests/new_test.sh" "$OUT"
child p14 p14.step-1 "$C3"
child p14 p14.step-2 "$SIDE"
mkdir -p "$STORE/children/p14"
printf '%s\n' '{"event":"staged","step":"step-2","head":"'"$C3"'"}' > "$STORE/children/p14/step_group.jsonl"
run p14
eq "a step not yet landed keeps its off-branch head: exit 2" 2 "$RC"
mkdir -p "$STORE/children/p15"
child p15 p15.step-1 "$C3"
printf 'not json\n' > "$STORE/children/p15/step_group.jsonl"
run p15
eq "an unreadable step_group.jsonl: exit 2" 2 "$RC"
child p11 p11.step-1 "$C3"
: > "$STORE/p11.fail"
run p11
eq "a failed children listing: exit 2" 2 "$RC"
run
eq "no argument: exit 64" 64 "$RC"
run "../x"
eq "a bad session name: exit 64" 64 "$RC"

echo "--- --child-for"
# step-1 changed the test, step-2 only production code, and step-2 counted last.
# step-1's stored list is an earlier lap's: it doesn't name the test.
git checkout -q -b picks "$C0"
echo one >> tests/greet_test.sh && git commit -q -am "test: step 1"
P1=$(git rev-parse HEAD)
echo two >> greet.sh && git commit -q -am "feat: step 2"
P2=$(git rev-parse HEAD)
echo three >> tests/greet_test.sh && git commit -q -am "fix: a late edit"
child p20 p20.step-1 "$P1"
START=$P1 child p20 p20.step-2 "$P2"
printf 'README.md\n' > "$STORE/children/p20.step-1/changed_paths.txt"
printf 'tests/greet_test.sh\n' > "$STORE/children/p20.step-2/changed_paths.txt"
run p20 --child-for tests/greet_test.sh
eq "the child whose commits changed the test, whatever the stored lists say" "0 p20.step-1" "$RC $OUT"
run p20 --child-for tests/none_test.sh
eq "a test no child changed: the child counted last" "0 p20.step-2" "$RC $OUT"
P3=$(git rev-parse HEAD)
echo four >> greet.sh && git commit -q -am "feat: step 4"
P4=$(git rev-parse HEAD)
START=$P2 child p20 p20.step-3 "$P3"
START=$P3 child p20 p20.step-4 "$P4"
run p20 --child-for tests/greet_test.sh
eq "a test two children changed: the one that changed it last" "0 p20.step-3" "$RC $OUT"
echo five >> tests/greet_test.sh && git commit -q -am "fix: a round"
START=$P4 child p20 p20.step-1-fix-1 "$(git rev-parse HEAD)"
run p20 --child-for tests/greet_test.sh
eq "a fix round that changed it since is the newest" "0 p20.step-1-fix-1" "$RC $OUT"
mkdir -p "$STORE/p21"
run p21 --child-for tests/greet_test.sh
eq "no counted child: exit 2" "2 " "$RC $OUT"
run p20 --child-for ""
eq "an empty path: exit 64" 64 "$RC"
git checkout -q shared

echo "--- it writes nothing"
eq "no koto write was attempted" "" "$(cat "$SHIM_LOG")"
eq "HEAD unchanged" "$C3" "$(git rev-parse HEAD)"
eq "the work tree is clean" "" "$(git status --porcelain)"

echo
echo "ci-fix-tests_test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
