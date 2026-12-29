#!/usr/bin/env bash
# late-test-edit-doubts_test.sh -- one judgment in place of the panels for a
# late test edit (references/red-first.md, A late edit, judged once in place):
# what nobody would read, what can't be read, and what a finding says.
#
# Covers:
#   unread     a changed test that is neither to judge nor covered, and a test
#              the unit added, held once a line of it went
#   findings   which blocking findings close it, by where they are
#   failing    a read of koto, git or the pull request that fails or answers
#              nothing
#   bounds     the size limit in bytes, a judged commit gone from the history,
#              and a command that ran out of time
#   planned    a read planned twice is one run, and counted
#
# Usage: bash skills/work-on/scripts/late-test-edit-doubts_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# shellcheck source=testdata/late-edit-testlib.sh
. "$(dirname "$0")/testdata/late-edit-testlib.sh" || exit 1

# asks <name> <exit> [<words>]: --late-open answers with that exit, and its
# line holds the words.
asks() {
    local rc=0
    [ "$FIXTURE_BAD" -eq 0 ] || return
    "$PS" --late-open "$S" >"$W/out" 2>"$W/err" || rc=$?
    if [ "$rc" = "$2" ] && grep -qF -- "${3-}" "$W/out" || { [ "$rc" = 0 ] && [ "$2" = 0 ]; }; then
        ok "$1"
    else
        bad "$1" "exit $rc, want $2 saying [${3-}]: [$(cat "$W/out")] $(cat "$W/err")"
    fi
}

# -------------------------------------------------------------- unread --------

# The unit adds a test of its own, and the panels judge the change with it. A
# test the unit added isn't due while it only gains lines, so that edit of it is
# held for nobody.
N=tests/added_test.sh
case_of unread
printf '#!/bin/sh\nout=$(./greet.sh Bob)\n[ "$out" = "Hello, Bob" ] || exit 1\n' > "$N"
git add -- "$N" && git commit -q -m "test: greet Bob"
jq --arg c "$(git rev-parse HEAD)" '.seats |= map_values(.judged_at = $c) | .judgments |= map_values(map(.judged_at = $c))' \
    "$STORE/$S/verdict_ledger.json" > "$W/l" && cp "$W/l" "$STORE/$S/verdict_ledger.json"
status "$S"
fixture_eq "the panels judged the change with the added test" 0 "$RC"
ADDED=$(git rev-parse HEAD)
cp "$STORE/$S/verdict_ledger.json" "$W/added.json"
printf '[ -n "$out" ] || exit 1\n' >> "$N"
late_edit
git add -- "$N" && git commit -q -m "test: any greeting for Bob"
at_pass_counting
sent_back "an added test that gained a line beside an edited one" "$N changed since qa judged, isn't due for it, and no counted late judgment covers it as it is now"
fixture_eq "the added test itself is held for nobody" "" "$(printf '%s\n' "$OUT" | grep "^held: $N")"

# added_judged <session>: a case that starts where the panels judged the change
# with the added test, which none of them judged by name.
added_judged() {
    case_of "$1"
    git checkout -q -B "b-$S" "$ADDED"
    cp "$W/added.json" "$STORE/$S/verdict_ledger.json"
}
# loosened: the added test's check gives way to a wider one, in a commit of its
# own, and no other test changes.
loosened() {
    printf '#!/bin/sh\nout=$(./greet.sh Bob)\n[ -n "$out" ] || exit 1\n' > "$N"
    git add -- "$N" && git commit -q -m "test: loosen the greeting for Bob"
    at_pass_counting
}

# Once a line of it went, it is due for every panel by name. None had judged it
# by name, so no single judgment stands in for them.
added_judged unread_loosened
loosened
sent_back "an added test loosened" "qa never judged $N"
due_everywhere "$N"
asks "no single judgment stands in for panels that never judged it by name" 1 "qa never judged $N"

# With a judgment of it by every panel on record, the same edit is a late edit
# like any other.
added_judged judged_loosened
rejudged "$N"
loosened
is_open "an added test the panels judged by name, loosened" "$N"
asks "one judgment may stand in for the panels that judged it by name" 0

case_of unread_new
late_edit
printf '#!/bin/sh\n[ -n "$(./greet.sh Eve)" ] || exit 1\n' > "$N"
git add -- "$N" && git commit -q -m "test: greet Eve"
at_pass_counting
asks "a test added after the panels judged" 1 "$N changed since qa judged, isn't due for it, and no counted late judgment covers it as it is now"

# ------------------------------------------------------------ findings --------

# finding <location> <open|closed>: a blocking finding of the review panel, on
# top of the panels' own record.
finding() {
    jq --argjson at "$1" --arg is "$2" --arg c "$JUDGED" '
        .findings["0123456789abcdef"] = {id: "0123456789abcdef", panel: "review", severity: "blocking", round: 1,
            raiser: {kind: "reviewer", name: "architect"}, summary: "too narrow", location: $at,
            records: ([{kind: "raised", commit: $c}] + (if $is == "open" then [] else
                [{kind: "reverified", commit: $c, writer: {kind: "reviewer", name: "architect",
                  run: (.judgments.review[0].run)}}] end))}' "$W/clean.json" > "$STORE/$S/verdict_ledger.json"
}
case_of findings
late_edit
at_pass_counting
cp "$STORE/$S/verdict_ledger.json" "$W/clean.json"
finding '{"kind": "file", "path": "greet.sh"}' open
asks "an open finding on another file doesn't close it" 0
finding '{"kind": "none"}' open
asks "an open finding with no location closes it" 1 "review has an open blocking finding with no location"
finding '{"kind": "none"}' closed
asks "a closed finding with no location doesn't" 0
finding "{\"kind\": \"lines\", \"path\": \"$T\", \"lines\": \"3\"}" open
asks "an open finding on the test closes it" 1 "$T has a blocking finding, open or closed"
finding "{\"kind\": \"file\", \"path\": \"./$T\"}" closed
asks "a closed one on the test, its path written another way, does too" 1 "$T has a blocking finding, open or closed"
finding '{"kind": "file", "path": "tests"}' open
asks "a finding on the test's directory closes it" 1 "$T has a blocking finding, open or closed"

# ruled <rule>: the finding just written is of that rule.
ruled() {
    jq --arg r "$1" '.findings["0123456789abcdef"].rule_id = $r' "$STORE/$S/verdict_ledger.json" > "$W/l" \
        && cp "$W/l" "$STORE/$S/verdict_ledger.json"
}
finding "{\"kind\": \"file\", \"path\": \"$U\"}" open
ruled review/test-edit-weakens
sent_back "another test held as weakens" "$U is held under an open weakens finding of review"
finding "{\"kind\": \"file\", \"path\": \"$U\"}" closed
ruled review/test-edit-weakens
asks "a closed weakens finding on another test doesn't close it" 0
finding '{"kind": "file", "path": "greet.sh"}' open
ruled review/observation-not-shown
sent_back "an observation held as not shown, located on another file" "the observation pair is held under an open not-shown finding of review"

# ------------------------------------------------------------- failing --------

cp "$W/clean.json" "$STORE/$S/verdict_ledger.json"
echo '{' > "$STORE/$S/red_first.json"
asks "a refusal while the edited tests are read keeps its reason" 2 "closed: could not decide: red_first.json does not parse"
rm "$STORE/$S/red_first.json"
for k in red_first.json impl_base review_level_rules.tsv verdict_ledger.json; do
    export SHIM_FAIL_KEY=$k
    rc=0
    "$PS" --late-open "$S" >"$W/out" 2>"$W/err" || rc=$?
    if [ "$rc" != 0 ] && grep -q '^closed: ' "$W/out"; then ok "koto failing on $k closes it"; else bad "koto failing on $k closes it" "exit $rc: $(cat "$W/out" "$W/err")"; fi
done
unset SHIM_FAIL_KEY
asks "with koto answering again it is open" 0

# The first difference measured is read, and the same one fails when the
# packet asks for it.
mkdir -p "$W/failbin"
export GIT_DIFFS="$W/gitdiffs"
: > "$GIT_DIFFS"
cat > "$W/failbin/git" <<SHIM
#!/bin/sh
case "\$*" in
    *--unified=3*"$T")
        echo x >> "\$GIT_DIFFS"
        [ "\$(wc -l < "\$GIT_DIFFS" | tr -d ' ')" != 2 ] || exit 128 ;;
esac
exec "$(type -P git)" "\$@"
SHIM
chmod +x "$W/failbin/git"
rm -f "$W/packet"
REC=0
PATH="$W/failbin:$PATH" "$PS" --late-plan "$S" "$W/packet" >"$W/out" 2>"$W/err" || REC=$?
fixture_eq "the test's difference was asked for twice" 2 "$(wc -l < "$GIT_DIFFS" | tr -d ' ')"
if [ "$REC" != 0 ] && [ ! -e "$W/packet" ] && [ ! -e "$STORE/$S/late_edit_scope.json" ]; then
    ok "a difference the packet can't show fails the plan"
else
    bad "a difference the packet can't show fails the plan" "exit $REC: $(cat "$W/out" "$W/err")"
fi

case_of silent_checks
late_edit
at_ci
verified "$S"
: > "$GH_ANSWERS/silent"
asks "a checks read that answers nothing" 3 "the pull request's checks could not be counted"
rm "$GH_ANSWERS/silent"
asks "the same read with the check's answer" 0
rm "$GH_ANSWERS/checks"
asks "a checks read that fails" 3 "the pull request's checks could not be read"
rc=0
"$PS" --late-plan "$S" "$W/packet" >"$W/out" 2>"$W/err" || rc=$?
if [ "$rc" = 1 ] && grep -qF "closed: could not decide: the pull request's checks could not be read" "$W/out" \
    && [ ! -e "$STORE/$S/late_edit_scope.json" ]; then
    ok "a checks read that fails plans no judgment"
else
    bad "a checks read that fails plans no judgment" "exit $rc: $(cat "$W/out" "$W/err")"
fi
echo "GraphQL: a line that holds the words no checks reported" > "$GH_ANSWERS/checks.err"
asks "a failed read whose error text holds the words inside a line isn't no checks" 3 "the pull request's checks could not be read"
echo "no checks reported on the 'x' branch" > "$GH_ANSWERS/checks.err"
asks "gh's own line still reads as no checks, and verification passed here" 0
rm "$GH_ANSWERS/checks.err"

# -------------------------------------------------------------- bounds --------

case_of long_line
printf '# %s\n' "$(head -c 41000 /dev/zero | tr '\0' x)" >> "$T"
commit_all "test: one long line"
at_pass_counting
fixture_eq "the change is one line" 1 "$(git diff --numstat "$JUDGED" HEAD | cut -f 1)"
asks "few lines, too many bytes to show whole" 1 "too large to show a reader whole"

case_of rewritten
git reset -q --soft "$BASE" && git commit -q -m "feat: the change, committed anew"
late_edit
at_pass_counting
fixture_eq "the judged commit is not in the history" 1 "$(git merge-base --is-ancestor "$JUDGED" HEAD; echo $?)"
sent_back "a judged commit gone from HEAD's history" "is no longer in HEAD's history"

# A command that ran out of time, and the record that names the hosted job it
# is settled by. The record is checked against the map at the result's merge
# base, here a commit made for it.
case_of timed_out
export XDG_STATE_HOME="$W/xdg"
git checkout -q -b maps "$BASE"
mkdir -p .claude/shirabe-extensions
JOBS='[{"workflow": ".github/workflows/test.yml", "job": "greet"}]'
jq -n --argjson jobs "$JOBS" '{schema: "shirabe-verification-map/v1", commands: {greet: {hosted: $jobs}}}' \
    > .claude/shirabe-extensions/verification-map.json
git add -- .claude && git commit -q -m "chore: a map"
MAPPED=$(git rev-parse HEAD)
git checkout -q "b-$S"
late_edit
at_pass_counting
HEAD_NOW=$(git rev-parse HEAD)
jq --arg mb "$MAPPED" '.merge_base = $mb | .commands[0] |= (.outcome = "timed-out-limit" | .timed_out = true | .exit_status = null)' \
    "$STORE/$S/verification_results.json" > "$W/l" && cp "$W/l" "$STORE/$S/verification_results.json"
mkdir -p "$XDG_STATE_HOME/shirabe/verification/$S/$HEAD_NOW"
cp "$STORE/$S/verification_results.json" "$XDG_STATE_HOME/shirabe/verification/$S/$HEAD_NOW/result.json"
asks "a command that timed out, with no hosted record" 1 "verification did not pass here at HEAD"
# hosted_record <head>: the record of the job CI settles it by.
hosted_record() {
    jq -n --arg h "$1" --argjson jobs "$JOBS" '{head: $h, taken_at: "2026-01-02T00:00:00Z", reason: "slow here",
        checks: [{id: "greet", jobs: ($jobs | map(. + {run_id: null, conclusion: null, attempt: null}))}]}' \
        > "$STORE/$S/hosted_of_record"
}
hosted_record "$JUDGED"
asks "with a hosted record of another head" 1 "verification did not pass here at HEAD"
hosted_record "$HEAD_NOW"
asks "with a hosted record valid at HEAD" 0
stands_at "$S" verification pass_counting '{"SHARED_BRANCH": "feat/x"}'
asks "the same record on a shared branch" 1 "verification did not pass here at HEAD"

# ------------------------------------------------------------- planned --------

case_of planned
late_edit
at_pass_counting
REC=0
SHIM_FAIL_KEY=context.md "$PS" --late-plan "$S" "$W/packet.none" >"$W/out" 2>"$W/err" || REC=$?
if [ "$REC" != 0 ] && [ ! -e "$W/packet.none" ] && [ ! -e "$STORE/$S/late_edit_scope.json" ]; then
    ok "acceptance criteria that can't be read fail the plan"
else
    bad "acceptance criteria that can't be read fail the plan" "exit $REC: $(cat "$W/out" "$W/err")"
fi
# packet_has <name> <words>
packet_has() { if grep -qF -- "$2" "$W/packet"; then ok "$1"; else bad "$1" "no [$2] in: $(cat "$W/packet")"; fi; }
mv "$STORE/$S/context.md" "$W/context.md"
"$PS" --late-plan "$S" "$W/packet" >"$W/out" 2>"$W/err" || fixture_bad "--late-plan" "$(cat "$W/out" "$W/err")"
packet_has "with no criteria recorded, the packet says so" "[no acceptance criteria are recorded]"
printf '## Design excerpt\n\nThe greeting drops its mark.\n' > "$STORE/$S/context.md"
"$PS" --late-plan "$S" "$W/packet" >"$W/out" 2>"$W/err" || fixture_bad "--late-plan" "$(cat "$W/out" "$W/err")"
packet_has "what the change is meant to do has its own section" "## What the change is meant to do"
packet_has "a design excerpt with no criteria is shown" "The greeting drops its mark."
packet_has "and the packet says it holds no criteria" "[no acceptance criteria are recorded]"
rm "$STORE/$S/late_edit_scope.json"
mv "$W/context.md" "$STORE/$S/context.md"
plan_read
packet_has "the packet holds the acceptance criteria" "- [ ] greet prints without the exclamation mark"
if grep -qF "[no acceptance criteria" "$W/packet"; then bad "with criteria recorded, the packet doesn't say none are"; else ok "with criteria recorded, the packet doesn't say none are"; fi
packet_has "the packet states the reason's limit" "of at most 1000 bytes"
packet_has "the packet asks for cases that are gone" "Look for cases that are gone"
packet_has "and to compare each check before and after" "Compare each check before and"
packet_has "and says what one gone without cause is" "doesn't call for it, the answer is \`weakens\`"
fixture_eq "the first plan" "late-r1 1" "$(jq -r '"\(.run) \(.plans)"' "$W/scope.json")"
plan_read
GOT=$(jq -r '"\(.run) \(.plans)"' "$W/scope.json")
[ "$GOT" = "late-r1 2" ] && ok "asked for again, the same read keeps its run and is counted" \
    || bad "asked for again, the same read keeps its run and is counted" "$GOT"
answer corrects
record_read
GOT=$(jq -r '.late_edits | map("\(.run) \(.plans)") | join(",")' "$STORE/$S/verdict_ledger.json")
SHOWN=$(bash "$TC" record "$S" 2>&1)
if [ "$REC" = 0 ] && [ "$GOT" = "late-r1 2" ] && [[ $SHOWN == *"resting on verification), planned 2 times"* ]]; then
    ok "the record keeps the count and shows it"
else
    bad "the record keeps the count and shows it" "exit $REC, [$GOT]: $SHOWN $(cat "$W/err")"
fi
printf '# a remark\n' >> "$T"
commit_all "test: a remark"
verified "$S"
plan_read
GOT=$(jq -r '"\(.run) \(.plans)"' "$W/scope.json")
[ "$GOT" = "late-r2 1" ] && ok "another content is another run" || bad "another content is another run" "$GOT"

echo
echo "late-test-edit-doubts: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
