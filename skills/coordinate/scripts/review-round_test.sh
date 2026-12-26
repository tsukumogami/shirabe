#!/usr/bin/env bash
# review-round_test.sh -- review-round.sh records a worker's review round in
# its own session: a well-formed round is stored as review_round.json, a
# malformed one is refused with its rule and nothing is written, and a koto
# that can't store it is exit 2.
#
# Covers: a round stored and replaced; a failing seat still stored; a
# document jury's round stored with its level, and an unknown jury refused; a
# malformed round refused; stdin; an unreadable file; a failed add; usage. The
# unit it adds from the checkout (origin's repository, the branch, the
# session's issue), in place of any the round came with; and a checkout that
# doesn't settle it (another branch, a detached head, no origin, no checkout):
# stored without one, with a notice.
#
# Usage: bash skills/coordinate/scripts/review-round_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/review-round-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
RR="$HERE/review-round.sh"
export KOTO_STORE="$T/store" PATH="$HERE/testdata:$PATH"
mkdir -p "$KOTO_STORE"
# The worker's checkout: branch feat/x of acme/widgets, holding both heads.
git init -q "$T/work" && cd "$T/work" || exit 1
git config user.name t && git config user.email t@example.com && git config commit.gpgsign false || exit 1
git remote add origin git@github.com:acme/widgets.git
git checkout -q -b feat/x && git commit -q --allow-empty -m one && G=$(git rev-parse HEAD) \
    && git commit -q --allow-empty -m two && H=$(git rev-parse HEAD) || exit 1
UNIT='{"repo":"acme/widgets","branch":"feat/x"}'
# with_unit <file>: the round in it as it is stored from that checkout.
with_unit() { jq -c --argjson u "$UNIT" '. + {unit: $u}' "$1"; }
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

round() {
    jq -nc --arg h "$1" --arg v "${2:-pass}" '{reviewed_head: $h, seats: [
        {seat: "architect", model: "sonnet", run: "agent-a1", verdict: "pass"},
        {seat: "maintainer", model: "sonnet", run: "agent-a2", verdict: "pass"},
        {seat: "adversarial", model: "opus", run: "agent-a3", verdict: $v}]}'
}
stored() { cat "$KOTO_STORE/context/issue_7/review_round.json" 2>/dev/null; }

round "$H" > "$T/r1"
OUT=$(bash "$RR" record --session issue_7 "$T/r1" 2>&1); RC=$?
eq "a well-formed round: exit 0" 0 "$RC"
eq "  ... says what it recorded" "recorded 3 seats at $H" "$OUT"
eq "  ... stored as review_round.json, compacted, with its unit" "$(with_unit "$T/r1")" "$(stored)"

round "$G" > "$T/r2"
bash "$RR" record --session issue_7 "$T/r2" >/dev/null 2>&1
eq "a later round replaces the earlier one" "$G" "$(stored | jq -r .reviewed_head)"

round "$H" fail | bash "$RR" record --session issue_7 - >/dev/null 2>&1; RC=$?
eq "a round with a failing seat, from stdin: stored" "0 fail" "$RC $(stored | jq -r '.seats[2].verdict')"

jq -nc --arg h "$H" '{reviewed_head: $h, seats: [
    {seat: "architect", model: "sonnet", run: "agent-a1", verdict: "pass"},
    {seat: "maintainer", model: "sonnet", run: "agent-a1", verdict: "pass"}]}' > "$T/dup"
BEFORE=$(stored)
ERR=$(bash "$RR" record --session issue_7 "$T/dup" 2>&1 >/dev/null); RC=$?
eq "a repeated Run: exit 1" 1 "$RC"
eq "  ... naming the rule" "review-round: malformed run-repeated row 0" "$ERR"
eq "  ... and nothing is written" "$BEFORE" "$(stored)"

jq -nc --arg h "$H" '{reviewed_head: $h, level: "jury:design", seats: [
    {seat: "architecture", model: "opus", run: "agent-j1", verdict: "pass"},
    {seat: "security", model: "opus", run: "agent-j2", verdict: "pass"}]}' > "$T/jury"
OUT=$(bash "$RR" record --session issue_7 "$T/jury" 2>&1); RC=$?
eq "a two-seat jury:design round: stored" "0 recorded 2 seats at $H" "$RC $OUT"
eq "  ... with its level in review_round.json" jury:design "$(stored | jq -r '.level // ""')"
BEFORE=$(stored)
jq -c '.level = "jury:plan"' "$T/jury" | bash "$RR" record --session issue_7 - >/dev/null 2>&1
eq "a round naming a jury the table doesn't: exit 1, nothing written" "1 $BEFORE" "$? $(stored)"

printf 'not json' | bash "$RR" record --session issue_7 - >/dev/null 2>&1
eq "not JSON: exit 1 (shape)" 1 $?

bash "$RR" record --session issue_7 "$T/missing" >/dev/null 2>&1
eq "an unreadable file: exit 2" 2 $?

KOTO_FAIL_ADD=review_round.json bash "$RR" record --session issue_7 "$T/r1" >/dev/null 2>&1
eq "a failed context add: exit 2" 2 $?

bash "$RR" record --session 'bad name' "$T/r1" >/dev/null 2>&1; eq "a session name outside the pattern: exit 64" 64 $?
bash "$RR" record "$T/r1" >/dev/null 2>&1; eq "no --session: exit 64" 64 $?
bash "$RR" store --session issue_7 "$T/r1" >/dev/null 2>&1; eq "another verb: exit 64" 64 $?
bash "$RR" >/dev/null 2>&1; eq "no argument: exit 64" 64 $?

# The round's review telemetry: once stored, the round goes to koto as a code
# review round (`koto review record <session> code-round`), numbered from the
# session's review_round_count, best effort.
review_calls() { grep "^review record $1 " "$KOTO_STORE/calls" 2>/dev/null; }
kept() { cat "$KOTO_STORE/review/$1/round-$2.json" 2>/dev/null; }
count() { cat "$KOTO_STORE/context/$1/review_round_count" 2>/dev/null; }
OUT=$(bash "$RR" record --session issue_8 "$T/r1" 2> "$T/err"); RC=$?
eq "telemetry: a stored round is sent as code-round 1 at its reviewed head" \
    "review record issue_8 code-round --round 1 --head $H --file" "$(review_calls issue_8 | sed 's/ --file .*/ --file/')"
eq "telemetry:   ... its seats as seat, model and verdict" \
    "$(jq -c '[.seats[] | {seat, model, verdict}]' "$T/r1")" "$(kept issue_8 1 | jq -c .)"
eq "telemetry:   ... the session's round count is 1" 1 "$(count issue_8)"
eq "telemetry:   ... exit 0 and the same line" "0 recorded 3 seats at $H" "$RC $OUT"
eq "telemetry:   ... nothing on stderr" "" "$(cat "$T/err")"
bash "$RR" record --session issue_8 "$T/r2" >/dev/null 2>&1
eq "telemetry: the next round is round 2" "2 2" "$(review_calls issue_8 | tail -n 1 | sed 's/.*--round \([0-9]*\) .*/\1/') $(count issue_8)"

OUT=$(KOTO_FAIL_REVIEW=1 bash "$RR" record --session issue_8 "$T/r1" 2> "$T/err"); RC=$?
eq "telemetry: a refused call: exit 0 and the same line" "0 recorded 3 seats at $H" "$RC $OUT"
eq "telemetry:   ... the round still stored" "$(with_unit "$T/r1")" "$(cat "$KOTO_STORE/context/issue_8/review_round.json")"
eq "telemetry:   ... one notice on stderr" "1 review-round:" "$(wc -l < "$T/err" | tr -d ' ') $(cut -d' ' -f1 "$T/err")"
eq "telemetry:   ... and the round count unchanged" 2 "$(count issue_8)"

mkdir -p "$KOTO_STORE/context/issue_9"
printf 'junk\n' > "$KOTO_STORE/context/issue_9/review_round_count"
bash "$RR" record --session issue_9 "$T/r1" >/dev/null 2>&1
eq "telemetry: a round count that isn't a number counts as none: round 1" "1 1" \
    "$(review_calls issue_9 | sed 's/.*--round \([0-9]*\) .*/\1/') $(count issue_9)"

OUT=$(KOTO_FAIL_ADD=review_round_count bash "$RR" record --session issue_10 "$T/r1" 2> "$T/err"); RC=$?
eq "telemetry: a failed round count write: exit 0 and the same line" "0 recorded 3 seats at $H" "$RC $OUT"
eq "telemetry:   ... the call was made" 1 "$(review_calls issue_10 | wc -l | tr -d ' ')"
eq "telemetry:   ... one notice on stderr" "1 review-round:" "$(wc -l < "$T/err" | tr -d ' ') $(cut -d' ' -f1 "$T/err")"

bash "$RR" record --session issue_11 "$T/dup" >/dev/null 2>&1
eq "telemetry: a malformed round is never sent" "" "$(review_calls issue_11)"

OUT=$(KOTO_FAIL_REVIEW=session_terminal bash "$RR" record --session issue_12 "$T/r1" 2>&1); RC=$?
eq "telemetry: a finished session koto takes no review event on: exit 0, the line alone" \
    "0 recorded 3 seats at $H" "$RC $OUT"
eq "telemetry:   ... the round still stored and no round count" "$(with_unit "$T/r1") " \
    "$(cat "$KOTO_STORE/context/issue_12/review_round.json") $(count issue_12)"

# The unit: whose round it is, read from the checkout.
unit() { cat "$KOTO_STORE/context/$1/review_round.json" | jq -c '.unit // "none"'; }
# of_issue <session> <ISSUE_NUMBER> <ISSUE_REPO>: the session's log.
of_issue() {
    mkdir -p "$KOTO_STORE/sessions/$1"
    jq -nc --arg s "$1" '{schema_version: 1, workflow: $s, template_hash: "x", created_at: "2026-09-26T10:00:00.000Z"}' > "$KOTO_STORE/sessions/$1/koto-$1.state.jsonl"
    jq -nc --arg n "$2" --arg r "$3" '{seq: 1, timestamp: "2026-09-26T10:00:00.000Z", type: "workflow_initialized",
        payload: {template_path: "x", variables: {ISSUE_NUMBER: $n, ISSUE_REPO: $r}}}' >> "$KOTO_STORE/sessions/$1/koto-$1.state.jsonl"
}
of_issue issue_20 20 ""
bash "$RR" record --session issue_20 "$T/r1" >/dev/null 2>&1
eq "unit: the session's issue is in it, in the checkout's repository" acme/widgets#20 "$(unit issue_20 | jq -r .issue)"
of_issue issue_21 21 acme/tracker
bash "$RR" record --session issue_21 "$T/r1" >/dev/null 2>&1
eq "unit: an issue in another repository keeps it" "acme/widgets acme/tracker#21" "$(unit issue_21 | jq -r '"\(.repo) \(.issue)"')"
of_issue issue_22 "" ""
bash "$RR" record --session issue_22 "$T/r1" >/dev/null 2>&1
eq "unit: a session with no issue leaves it out" "$UNIT" "$(unit issue_22)"
bash "$RR" record --session issue_23 "$T/r2" >/dev/null 2>&1
eq "unit: a reviewed head the branch has moved past is still that branch's" "$UNIT" "$(unit issue_23)"
jq -c '. + {unit: {repo: "acme/other", branch: "mine"}}' "$T/r1" | bash "$RR" record --session issue_24 - >/dev/null 2>&1
eq "unit: one the round came with is replaced" "$UNIT" "$(unit issue_24)"
jq -c '. + {unit: "x"}' "$T/r1" | bash "$RR" record --session issue_24 - >/dev/null 2>&1
eq "unit:   ... a malformed one included" "0 $UNIT" "$? $(unit issue_24)"
git remote set-url origin https://github.com/acme/widgets.git/
bash "$RR" record --session issue_25 "$T/r1" >/dev/null 2>&1
eq "unit: an https origin reads the same" "$UNIT" "$(unit issue_25)"
# unsettled <name> <session>: from here the round is stored with no unit, one
# notice says so, and the exit code and the line are the same.
unsettled() {
    OUT=$(bash "$RR" record --session "$2" "$T/r1" 2> "$T/err"); RC=$?
    eq "unit: $1: stored without one" "0 recorded 3 seats at $H \"none\"" "$RC $OUT $(unit "$2")"
    eq "unit:   ... one notice on stderr" "1 1" "$(wc -l < "$T/err" | tr -d ' ') $(grep -c 'stored without its unit' "$T/err")"
}
git checkout -q -b feat/other "$G"
unsettled "a branch that doesn't hold the reviewed head" issue_26
git checkout -q --detach "$H"
unsettled "a detached head" issue_27
git checkout -q feat/x && git remote remove origin
unsettled "no origin" issue_28
cd "$T" || exit 1
export GIT_CEILING_DIRECTORIES=$T
unsettled "no checkout" issue_29
cd "$HERE" || exit 1

echo
echo "review-round: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
