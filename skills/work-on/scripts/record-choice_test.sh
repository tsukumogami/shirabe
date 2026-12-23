#!/usr/bin/env bash
# record-choice_test.sh -- record-choice.sh against the real koto and
# shirabe, in a scratch koto store.
#
# Sessions come from a one-state template whose state is named `analysis`:
# `step: stay` re-enters it (a second visit), `step: arrive` re-enters it and
# assigns decide_origin: analysis, as work-on.md's edges into decide_first do,
# so decide-first-gate.sh reads an arrival `analysis:<n>` from it.
#
# Cases:
#   usage       no arguments, --provisional with no --undo-reason, and
#               --undo-reason with no --provisional (64, nothing recorded)
#   unattended  a choice with alternatives and --provisional, in a session
#               that reads unattended: the state-choice decision is in the
#               log, the attempt is provisional at analysis.choice:1, and
#               `shirabe question provisional --in <run>` lists it
#   attended    in a session that reads attended, a choice records a decided
#               attempt only; --provisional there records the decision, says
#               the attempt was not recorded, exits 0, and the provisional
#               listing stays empty
#   none        a choice with no alternatives records the decision and no
#               attempt
#   visit       a second visit to the state records at analysis.choice:2
#   order       koto refusing the state-choice decision (a session that
#               doesn't exist): the script exits with koto's code and
#               attempts nothing
#   failure     a shirabe whose `attempt` times out (exit 6, koto_timeout):
#               the script exits 0, names the attempt that was not recorded
#               and why, prints the command to run again, and the decision
#               is recorded
#   arrival     an in-state provisional attempt does not satisfy
#               decide_first's attempt_recorded gate for arrival analysis:1
#               (exit 1); an attempt recorded for that arrival does (exit 0)
#   text        SKILL.md and work-on.md's analysis and implementation
#               directives point at record-choice.sh, and the question
#               commands guide names the state form and the run-mode variables
#
# Usage: bash skills/work-on/scripts/record-choice_test.sh
#   shirabe from SHIRABE_BIN, else the tree's target/release/shirabe, else
#   PATH; it must have `question precedent`. koto 0.59.1 or later on PATH; jq.
#
# Exit codes:
#   0 -- all cases pass
#   0 -- also when koto or jq is absent, every engine case skipped
#   1 -- one or more cases failed, or shirabe has no `question precedent`
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID
unset KOTO_DECIDER KOTO_DECIDER_API_KEY KOTO_DECIDER_ENDPOINT

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$SCRIPT_DIR/../../.." && pwd)
RC="$SCRIPT_DIR/record-choice.sh"
GATE="$SCRIPT_DIR/decide-first-gate.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
finish() {
    echo
    echo "record-choice_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
}

# --- text: no koto needed ---------------------------------------------------

SKILL="$REPO/skills/work-on/SKILL.md"
TPL="$REPO/skills/work-on/koto-templates/work-on.md"
GUIDE="$REPO/docs/guides/question-commands.md"

# section <file> <heading>: the lines from the heading to the next heading of
# the same or a higher level.
section() {
    awk -v h="$2" '
        $0 == h { on = 1; n = index(h, " "); print; next }
        on && /^#+ / { m = index($0, " "); if (m <= n) exit }
        on { print }
    ' "$1"
}

cap=$(section "$SKILL" "### Decision Capture")
if grep -q 'record-choice.sh' <<< "$cap"; then
    pass "text: SKILL.md Decision Capture records a choice through record-choice.sh"
else
    fail "text: SKILL.md Decision Capture does not name record-choice.sh"
fi
for st in analysis implementation; do
    d=$(section "$TPL" "## $st")
    if grep -q 'record-choice.sh' <<< "$d"; then
        pass "text: the $st directive records a choice through record-choice.sh"
    else
        fail "text: the $st directive does not name record-choice.sh"
    fi
    if grep -E -q 'Record non-obvious [a-z ]*with `koto decisions record' <<< "$d"; then
        fail "text: the $st directive still records a choice with a bare koto decisions record"
    else
        pass "text: the $st directive has no bare koto decisions record for a choice"
    fi
done
for want in '<state>.choice:<visit>' 'KOTO_RUN_MODE' 'CLAUDE_CODE_SESSION_ATTENDED' 'record-choice.sh' 'fix-kind.sh' '--auto'; do
    if grep -q -F -e "$want" "$GUIDE"; then
        pass "text: the question commands guide names $want"
    else
        fail "text: the question commands guide does not name $want"
    fi
done

# --- a session name koto refuses --------------------------------------------

NKD=$(mktemp -d "${TMPDIR:-/tmp}/record-choice-names.XXXXXX") || { fail "mktemp failed"; finish; }
echo '{"choice":"c","rationale":"r"}' > "$NKD/d.json"

# A name no koto session can have is refused before koto runs, so every koto
# gives the same answer (tsukumogami/shirabe#2953). The stand-in logs each call.
NK="$NKD/no-koto"
mkdir -p "$NK"
printf '#!/bin/sh\necho "$*" >> "%s/calls"\nexit 1\n' "$NK" > "$NK/koto"
chmod +x "$NK/koto"
for n in .x _x a/b "$(printf '%0256d' 0)"; do
    rm -f "$NK/calls"
    NK_OUT=$(PATH="$NK:$PATH" bash "$RC" "$n" "$NKD/d.json" 2>&1)
    NK_RC=$?
    if [ "$NK_RC" -eq 64 ] && [ ! -e "$NK/calls" ] && grep -qF -- "usage: record-choice.sh" <<<"$NK_OUT"; then
        pass "a choice on the name [${n:0:8}] (${#n} bytes): exit 64, no koto call"
    else
        fail "a choice on the name [${n:0:8}] (${#n} bytes): exit $NK_RC (want 64), koto calls [$(cat "$NK/calls" 2>/dev/null)]: ${NK_OUT:0:300}"
    fi
done
rm -rf "$NKD"

# --- engine cases -----------------------------------------------------------

for tool in koto jq; do
    command -v "$tool" > /dev/null || { echo "SKIP: $tool is not on PATH -- no engine case ran"; finish; }
done
SHIRABE=""
if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then
    SHIRABE=$SHIRABE_BIN
elif [ -x "$REPO/target/release/shirabe" ]; then
    SHIRABE="$REPO/target/release/shirabe"
else
    SHIRABE=$(command -v shirabe)
fi
case "$SHIRABE" in /*) ;; *) SHIRABE="" ;; esac
if [ -z "$SHIRABE" ] || ! "$SHIRABE" question precedent --help > /dev/null; then
    fail "no shirabe with \`question precedent\` (SHIRABE_BIN, target/release/shirabe or PATH); build the branch's (cargo build --release -p shirabe)"
    finish
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/record-choice-test.XXXXXX") || { fail "mktemp failed"; finish; }
cleanup() {
    [ -n "${T:-}" ] && rm -rf "$T"
    return 0
}
ktg_on_exit cleanup
cd "$T" || { fail "cd $T"; finish; }

mkdir -p "$T/bin" "$T/stand-in"
ln -s "$SHIRABE" "$T/bin/shirabe"
export PATH="$T/bin:$PATH"

printf -- '---\nname: rc-toy\nversion: "1.0"\ninitial_state: analysis\nstates:\n  analysis:\n    accepts:\n      step:\n        type: enum\n        values: [stay, arrive, done]\n        required: true\n    transitions:\n      - target: end\n        when:\n          step: done\n      - target: analysis\n        when:\n          step: stay\n      - target: analysis\n        when:\n          step: arrive\n        context_assignments:\n          decide_origin: analysis\n  end:\n    terminal: true\n---\n\n## analysis\n\nDo the work.\n\n## end\n\nDone.\n' \
    > "$T/toy.md"

jq -n '{choice: "Parse with the streaming reader", rationale: "The input can be larger than memory.",
        alternatives_considered: ["Load the whole file and parse it"]}' > "$T/alts.json"
jq -n '{choice: "Keep the existing flag name", rationale: "Only one reasonable option.",
        alternatives_considered: []}' > "$T/none.json"

# open <session>
open() {
    koto init "$1" --template "$T/toy.md" > "$T/init.out" 2>&1 \
        || { fail "koto init $1: $(cat "$T/init.out")"; finish; }
}
# tick <session> <step>
tick() {
    printf '{"step": "%s"}' "$2" > "$T/ev.json"
    koto next "$1" --with-data "@$T/ev.json" --no-cleanup > "$T/tick.out" 2>&1 \
        || { fail "koto next $1 step $2: $(cat "$T/tick.out")"; finish; }
}
# decisions <session>: how many state-choice decisions its log holds.
decisions() {
    local d
    d=$(koto session dir "$1") || { echo "x"; return; }
    jq -n '[inputs | select(.type == "decision_recorded")] | length' < "$d/koto-$1.state.jsonl"
}
# attempts <session>: the session's attempts, one JSON object per line.
attempts() {
    koto decisions attempts --in="$1" | jq -c '.attempts[]?'
}
# provisional <session>: how many provisional decisions the listing names.
provisional() {
    shirabe question provisional --in "$1" | jq '.decisions | length'
}

# usage
for args in "" "s0 $T/alts.json --provisional" "s0 $T/alts.json --undo-reason x"; do
    # shellcheck disable=SC2086
    bash "$RC" $args > "$T/u.out" 2>&1
    rc=$?
    if [ "$rc" -eq 64 ]; then
        pass "usage: [$args] exits 64"
    else
        fail "usage: [$args] exited $rc: $(cat "$T/u.out")"
    fi
done

# unattended
open u1
out=$(CLAUDE_CODE_SESSION_ATTENDED=0 bash "$RC" u1 "$T/alts.json" --what "Which reader parses the input?" \
    --provisional --undo-reason "swap the reader in this branch" 2>"$T/err")
rc=$?
if [ "$rc" -eq 0 ] && grep -q '^decision=recorded state=analysis$' <<< "$out" \
    && grep -E -q '^attempt=u1:[^ ]+ result=provisional state=analysis\.choice:1$' <<< "$out"; then
    pass "unattended: the decision and a provisional attempt at analysis.choice:1 are recorded"
else
    fail "unattended: exit $rc, out [$out], err [$(cat "$T/err")]"
fi
[ "$(decisions u1)" = 1 ] && pass "unattended: the state-choice log holds the decision" \
    || fail "unattended: the state-choice log holds $(decisions u1) decisions"
listing=$(shirabe question provisional --in u1)
if printf '%s\n' "$listing" | jq -e '.decisions | length == 1' > /dev/null \
    && printf '%s\n' "$listing" | jq -e '.decisions[0].chosen == "Parse with the streaming reader"' > /dev/null; then
    pass "unattended: shirabe question provisional --in u1 lists the choice"
else
    fail "unattended: the provisional listing is [$listing]"
fi

# attended
open a1
out=$(CLAUDE_CODE_SESSION_ATTENDED=1 bash "$RC" a1 "$T/alts.json" --what "Which reader parses the input?" 2>"$T/err")
rc=$?
if [ "$rc" -eq 0 ] && grep -E -q '^attempt=a1:[^ ]+ result=decided state=analysis\.choice:1$' <<< "$out" \
    && attempts a1 | jq -e -s 'length == 1 and .[0].result == "decided"' > /dev/null; then
    pass "attended: a choice with alternatives records a decided attempt"
else
    fail "attended: exit $rc, out [$out], err [$(cat "$T/err")]"
fi
out=$(CLAUDE_CODE_SESSION_ATTENDED=1 bash "$RC" a1 "$T/alts.json" --what "Which reader parses the input?" \
    --provisional --undo-reason "swap the reader in this branch" 2>"$T/err")
rc=$?
if [ "$rc" -eq 0 ] && grep -q '^attempt=not-recorded reason=.*run_mode' <<< "$out" \
    && [ "$(decisions a1)" = 2 ] && [ "$(provisional a1)" = 0 ]; then
    pass "attended: --provisional records the decision, reports the refused attempt and exits 0"
else
    fail "attended provisional: exit $rc, out [$out], decisions $(decisions a1), provisional $(provisional a1)"
fi

# none
open n1
out=$(CLAUDE_CODE_SESSION_ATTENDED=0 bash "$RC" n1 "$T/none.json" --what "Which flag name?" 2>"$T/err")
rc=$?
if [ "$rc" -eq 0 ] && grep -q '^attempt=none reason=no alternatives considered$' <<< "$out" \
    && [ "$(decisions n1)" = 1 ] && [ -z "$(attempts n1)" ]; then
    pass "none: no alternatives, the decision and no attempt"
else
    fail "none: exit $rc, out [$out], attempts [$(attempts n1)]"
fi

# visit
open v1
tick v1 stay
out=$(CLAUDE_CODE_SESSION_ATTENDED=0 bash "$RC" v1 "$T/alts.json" --what "Which reader parses the input?" 2>"$T/err")
if grep -E -q 'state=analysis\.choice:2$' <<< "$out"; then
    pass "visit: a second visit records at analysis.choice:2"
else
    fail "visit: out [$out], err [$(cat "$T/err")]"
fi

# order: koto refuses the decision for a session that doesn't exist, and the
# script stops there with koto's exit code, before any attempt.
CLAUDE_CODE_SESSION_ATTENDED=0 bash "$RC" o-missing "$T/alts.json" --what "Which reader parses the input?" \
    > "$T/o.out" 2>&1
rc=$?
if [ "$rc" -ne 0 ] && [ "$rc" -ne 64 ] && [ "$rc" -ne 66 ] && ! grep -q '^attempt=' "$T/o.out" \
    && ! grep -q '^decision=recorded' "$T/o.out"; then
    pass "order: koto refusing the state-choice decision (exit $rc) stops the script before any attempt"
else
    fail "order: exit $rc, out [$(cat "$T/o.out")]"
fi

# failure: a shirabe whose attempt times out
printf '#!/usr/bin/env bash\nif [ "$1 $2" = "question attempt" ]; then\n  echo %s\n  echo "shirabe: koto decisions record ran past its 10-second bound and was stopped" >&2\n  exit 6\nfi\nexec %s "$@"\n' \
    "'{\"v\":1,\"error\":{\"exit\":6,\"code\":\"koto_timeout\",\"message\":\"koto decisions record ran past its 10-second bound and was stopped\"}}'" \
    "$SHIRABE" > "$T/stand-in/shirabe"
chmod +x "$T/stand-in/shirabe"
open f1
out=$(PATH="$T/stand-in:$PATH" CLAUDE_CODE_SESSION_ATTENDED=0 bash "$RC" f1 "$T/alts.json" \
    --what "Which reader parses the input?" --provisional --undo-reason "swap the reader" 2>"$T/err")
rc=$?
if [ "$rc" -eq 0 ] && grep -q '^attempt=not-recorded reason=shirabe question attempt exited 6: koto_timeout' <<< "$out" \
    && grep -q '^retry: shirabe question attempt --in f1 ' <<< "$out" \
    && [ "$(decisions f1)" = 1 ] && [ -z "$(attempts f1)" ]; then
    pass "failure: a timed-out attempt exits 0, says what was not recorded and how to retry, and the decision stands"
else
    fail "failure: exit $rc, out [$out], err [$(cat "$T/err")], decisions $(decisions f1)"
fi

# arrival
open g1
CLAUDE_CODE_SESSION_ATTENDED=0 bash "$RC" g1 "$T/alts.json" --what "Which reader parses the input?" \
    --provisional --undo-reason "swap the reader in this branch" > "$T/g.out" 2>&1
tick g1 arrive
arr=$(bash "$GATE" --arrive g1 2>"$T/gate.err")
if [ "$arr" != "analysis:1" ]; then
    fail "arrival: --arrive named [$arr], err [$(cat "$T/gate.err")]"
else
    bash "$GATE" g1 > "$T/gate.out" 2>&1
    rc=$?
    if [ "$rc" -eq 1 ]; then
        pass "arrival: the in-state attempt at analysis.choice:1 does not satisfy attempt_recorded for analysis:1"
    else
        fail "arrival: the gate exited $rc with only the in-state attempt: $(cat "$T/gate.out")"
    fi
    shirabe question attempt --in g1 --state analysis:1 --what "Can the run go on?" \
        --result decided --chosen "Go on" > "$T/att.out" 2>&1 || fail "arrival: attempt for analysis:1: $(cat "$T/att.out")"
    bash "$GATE" g1 > "$T/gate.out" 2>&1
    rc=$?
    if [ "$rc" -eq 0 ]; then
        pass "arrival: an attempt recorded for analysis:1 satisfies the gate"
    else
        fail "arrival: the gate exited $rc with the arrival's attempt: $(cat "$T/gate.out")"
    fi
fi

finish
