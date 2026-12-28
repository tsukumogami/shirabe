#!/usr/bin/env bash
# child-open_test.sh -- a coordinated run's step agent opens its /work-on
# child through child-open.sh, and the open sends one session_opened event.
# Part of the execute skill
#
# Every case runs a copy of the scripts in a plugin tree of its own, beside a
# stand-in scripts/emit-event.sh, so no case can reach a real event sender.
#
# Stand-in koto (needs jq and git):
#   the hand-off   the open line of step-agent-handoff.md's coordinated
#                  template, taken from the file and filled in, is run as a
#                  shell reads it: one event with unit.mode=plan_backed, and
#                  the variables and dispatcher the template names reach koto;
#   arguments      an unknown option, a --var without `=`, a bad variable
#                  name, a missing value and a missing required argument are
#                  refused before koto runs, and so is a host without jq;
#   values         a value with spaces, quotes, `$(...)`, `=` or a newline
#                  reaches koto unchanged and is never run;
#   refusals       var_mismatch on PLAN_DOC ends with recorded=<path>; on any
#                  other variable, and for any other code, koto's own message
#                  comes through with koto's exit code and no recorded= line,
#                  and nothing is sent;
#   a report       with ISSUE_SOURCE=github an issue that is a fault report
#                  nobody accepted, or can't be told, is refused before koto
#                  runs, and the same call opens it later; an ordinary or
#                  accepted one opens, and an outline item asks GitHub nothing;
#   the event      a helper that is missing, fails or is noisy changes neither
#                  the output nor the exit code, and one that hangs is still
#                  running when the result line is out.
#
# Real koto, in a throwaway home:
#   the same child a child opened here has the variables, template and origin
#                  of one opened with a plain `koto init`;
#   attach         a second open with --attach-live attaches and sends one
#                  event with outcome attached; without it koto refuses, and
#                  nothing is sent;
#   moved plan     the two steps of the hand-off's moved-plan route: the open
#                  line with --attach-live is refused and its last line names
#                  the recorded plan, and the open with that plan and
#                  PLAN_DOC_MOVED attaches with both recorded;
#   a slow helper  the child is open and usable while the helper still runs.
#
# Usage: child-open_test.sh
# Exit codes: 0 all pass, 1 a failure, 87 skipped itself (no koto, jq or git)

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../../.." && pwd)
HANDOFF="$REPO_ROOT/skills/execute/references/step-agent-handoff.md"
BASH_BIN=$(command -v "${BASH:-bash}")

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
check() { # check <label> <expected> <actual>
    if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: expected [$2], got [$3]"; fi
}

for tool in koto git jq; do
    command -v "$tool" >/dev/null 2>&1 || suite_skip "$tool not on PATH -- no case ran"
done

T=$(mktemp -d "${TMPDIR:-/tmp}/child-open-test.XXXXXX") || exit 1
T=$(CDPATH='' cd "$T" && pwd -P)
ktg_on_exit 'cd / && rm -rf "$T"'

# --- the plugin tree -------------------------------------------------------------

PLUGIN="$T/plugin"
mkdir -p "$PLUGIN/scripts/lib" "$PLUGIN/scripts/fault-report" "$PLUGIN/skills/execute/scripts" "$PLUGIN/skills/work-on/koto-templates"
cp "$REPO_ROOT/scripts/koto-open.sh" "$PLUGIN/scripts/"
cp "$REPO_ROOT/scripts/lib/fault-marking.sh" "$PLUGIN/scripts/lib/"
cp "$REPO_ROOT/scripts/fault-report/opening-line.txt" "$PLUGIN/scripts/fault-report/"
for f in child-open.sh child-open-wording.tsv; do
    [ ! -f "$SCRIPT_DIR/$f" ] || cp "$SCRIPT_DIR/$f" "$PLUGIN/skills/execute/scripts/"
done
cp "$REPO_ROOT/skills/work-on/koto-templates/work-on.md" "$PLUGIN/skills/work-on/koto-templates/"
CO="$PLUGIN/skills/execute/scripts/child-open.sh"
TEMPLATE="$PLUGIN/skills/work-on/koto-templates/work-on.md"

# The stand-in helper logs its arguments, one line a call. EMIT_MODE: ok,
# fail, noisy, or hang (it waits for $T/release, 20 seconds at most, and then
# says it ended).
EMIT="$PLUGIN/scripts/emit-event.sh"
EMIT_LOG="$T/events"
cat > "$EMIT" <<'EOF'
#!/bin/bash
echo "$*" >> "$EMIT_LOG"
case "${EMIT_MODE:-ok}" in
    fail) exit 1 ;;
    noisy) echo "opened=forged"; echo noise >&2 ;;
    hang)
        n=0
        while [ ! -e "$EMIT_LOG.release" ] && [ "$n" -lt 200 ]; do
            /bin/sleep 0.1
            n=$((n + 1))
        done
        echo ended >> "$EMIT_LOG.ended"
        ;;
esac
EOF
export EMIT_LOG
events() { if [ -f "$EMIT_LOG" ]; then grep -c . "$EMIT_LOG"; else echo 0; fi; }

# --- the stand-in koto -------------------------------------------------------------

STUB_BIN="$T/stubbin"
mkdir -p "$STUB_BIN"
STUB_ARGS="$T/koto-args"
STUB_VARS="$T/koto-vars"
cat > "$STUB_BIN/koto" <<'EOF'
#!/bin/bash
prev=""
for a in "$@"; do
    printf '%s\n' "$a" >> "$STUB_ARGS"
    [ "$prev" != "--vars-file" ] || /bin/cat "$a" > "$STUB_VARS"
    prev="$a"
done
if [ -n "${STUB_RESPONSE:-}" ]; then
    printf '%s\n' "$STUB_RESPONSE"
    exit "${STUB_RC:-0}"
fi
echo '{"name":"x","outcome":"created","state":"entry"}'
EOF
chmod +x "$STUB_BIN/koto"
export STUB_ARGS STUB_VARS

REPO="$T/repo"
mkdir -p "$REPO"
git -C "$REPO" init -q
cd "$REPO" || exit 1

RC=0
OUT=""
ERR=""
reset_logs() { rm -f "$EMIT_LOG" "$EMIT_LOG.release" "$EMIT_LOG.ended" "$STUB_ARGS" "$STUB_VARS"; }
# stub <args>: child-open.sh against the stand-in koto.
stub() {
    reset_logs
    RC=0
    PATH="$STUB_BIN:$PATH" "$BASH_BIN" "$CO" "$@" > "$T/out" 2> "$T/err" || RC=$?
    OUT=$(cat "$T/out")
    ERR=$(cat "$T/err")
}

# --- the hand-off's own open line ----------------------------------------------------

# open_line: the command in the coordinated template's block, on one line,
# with every substitution filled the way the owning session fills it.
open_line() {
    awk '/^## /{ on = ($0 == "## The coordinated template") } on' "$HANDOFF" \
        | awk '/^```/ { n++; next } n == 1' \
        | awk '/^  and submit the entry evidence/ { exit } on { print } /open it in the checkout with exactly these variables:$/ { on = 1 }' \
        | tr '\n' ' ' | sed \
        -e 's|{{CHILD}}|work-on-my-plan-n1-3|g' -e "s|{{PLUGIN_ROOT}}|$PLUGIN|g" \
        -e 's|{{ISSUE_SOURCE}}|plan_outline|g' -e 's|{{ISSUE_NUMBER}}|3|g' \
        -e 's|{{PLAN_DOC}}|/coord/docs/plans/PLAN-my-plan.md|g' -e 's|{{SHARED_BRANCH}}|impl/my-plan-n1|g' \
        -e 's|{{PLAN_SLUG}}|my-plan|g' -e 's|{{BOUND_VARS}}|--var REVIEW_FLOOR=standard|g' \
        -e "s|{{DEFERRAL_VARS}}|--var VERIFICATION=hosted-ci --var 'VERIFICATION_DEFERRAL_REASON=host is busy until 02:40Z'|g"
}
reset_logs
open_line > "$T/open-line"
if [ ! -s "$T/open-line" ] || grep -q '{{' "$T/open-line"; then
    fail "the hand-off's open line was not found, or has a substitution this test does not fill: [$(cat "$T/open-line")]"
fi
PATH="$STUB_BIN:$PATH" "$BASH_BIN" "$T/open-line" > "$T/out" 2> "$T/err"
if [ "$(events)" = 1 ] && grep -q 'kind session_opened .*unit\.koto_session=work-on-my-plan-n1-3 .*unit\.outcome=new .*unit\.mode=plan_backed' "$EMIT_LOG"; then
    pass "the hand-off's open sends one session_opened event with unit.mode=plan_backed"
else
    fail "a session /execute opens for a plan step never sends the \`session_opened\` unit-cost event with unit.mode=plan_backed: $(events) sent by [$(cat "$T/open-line")]"
fi

if [ ! -f "$CO" ]; then
    echo "FAIL: child-open.sh is missing; no other case ran"
    exit 1
fi

check "the hand-off's open prints opened=new" "opened=new" "$(cat "$T/out")"
check "every variable the hand-off names reaches koto, in order" \
    '[["ARTIFACT_PREFIX","work-on-my-plan-n1-3"],["ISSUE_SOURCE","plan_outline"],["ISSUE_NUMBER","3"],["PLAN_DOC","/coord/docs/plans/PLAN-my-plan.md"],["SHARED_BRANCH","impl/my-plan-n1"],["PLUGIN_ROOT","'"$PLUGIN"'"],["REVIEW_FLOOR","standard"],["VERIFICATION","hosted-ci"],["VERIFICATION_DEFERRAL_REASON","host is busy until 02:40Z"]]' \
    "$(jq -c . "$STUB_VARS" 2>/dev/null)"
check "one koto init, with the session, the template and the dispatcher" \
    "init work-on-my-plan-n1-3 --template $TEMPLATE --vars-file --dispatched-by execute-my-plan" \
    "$(grep -v '/args\.json$' "$STUB_ARGS" | tr '\n' ' ' | sed 's/ $//')"

# --- arguments -----------------------------------------------------------------------

GOOD=(c1 --template "$TEMPLATE" --var A=1 --dispatched-by execute-p)
stub "${GOOD[@]}"
check "a plain open succeeds" "0|opened=new|1" "$RC|$OUT|$(events)"

# refused <label> <args>: a usage error, with no koto call and no event.
refused() {
    local label=$1
    shift
    stub "$@"
    check "refused before koto runs: $label" "64|error=usage|no koto|0" \
        "$RC|$OUT|$([ -f "$STUB_ARGS" ] && echo koto || echo no koto)|$(events)"
}
refused "an unknown option" "${GOOD[@]}" --replace-terminal
refused "a --var without =" "${GOOD[@]}" --var PLAN_DOC
refused "a --var with no name" "${GOOD[@]}" --var =x
refused "a --var whose name is not a variable name" "${GOOD[@]}" --var 'A B=x'
refused "a --var with nothing after it" "${GOOD[@]}" --var
refused "a second session name" "${GOOD[@]}" c2
refused "no session name" --template "$TEMPLATE" --var A=1 --dispatched-by execute-p
refused "a session name with a space" 'c 1' --template "$TEMPLATE" --var A=1 --dispatched-by execute-p
refused "no --template" c1 --var A=1 --dispatched-by execute-p
refused "no --dispatched-by" c1 --template "$TEMPLATE" --var A=1
refused "a dispatcher with a space" c1 --template "$TEMPLATE" --var A=1 --dispatched-by 'a b'

# A PATH with the stand-in koto and the system tools the scripts use, and no jq.
NOJQ="$T/nojq"
mkdir -p "$NOJQ"
for tool in bash dirname basename mktemp chmod rm rmdir git cat; do
    ln -s "$(command -v "$tool")" "$NOJQ/$tool"
done
reset_logs
RC=0
OUT=$(PATH="$STUB_BIN:$NOJQ" "$BASH_BIN" "$CO" "${GOOD[@]}" 2> "$T/err") || RC=$?
check "without jq it says so and opens nothing" "127|failed=jq_missing|no koto|0" \
    "$RC|$OUT|$([ -f "$STUB_ARGS" ] && echo koto || echo no koto)|$(events)"
if grep -q 'jq is not on PATH' "$T/err"; then pass "the missing jq is named on stderr"; else fail "stderr doesn't name jq: [$(cat "$T/err")]"; fi

# --- values --------------------------------------------------------------------------

NASTY=$(printf 'a "b" '"'"'c'"'"' $(touch %s/ran) `touch %s/ran` ; x=y \\n\nsecond line' "$T" "$T")
stub c1 --template "$TEMPLATE" --dispatched-by execute-p --var "A=$NASTY" --var B= --var C=--attach-live
check "a value reaches koto as it was given" "$NASTY" "$(jq -r '.[0][1]' "$STUB_VARS")"
check "an empty value and one that looks like an option stay values" '[["B",""],["C","--attach-live"]]' "$(jq -c '.[1:]' "$STUB_VARS")"
if [ -e "$T/ran" ]; then fail "a value was run"; else pass "no value is run"; fi
check "the args file and its directory are gone" "gone" \
    "$(f=$(grep '/args\.json$' "$STUB_ARGS"); [ -n "$f" ] && [ ! -e "$(dirname "$f")" ] && echo gone)"

# --- refusals -----------------------------------------------------------------------

STUB_RC=2 STUB_RESPONSE='{"code":"var_mismatch","command":"init","error":"koto words","recorded":"/old/PLAN-x.md","requested":"/new/PLAN-x.md","var":"PLAN_DOC"}' \
    stub "${GOOD[@]}" --attach-live
check "a mismatch on PLAN_DOC: koto's code, message and exit code, and the recorded plan last" \
    "2|refused=var_mismatch|koto words
recorded=/old/PLAN-x.md|0" "$RC|$OUT|$ERR|$(events)"

STUB_RC=2 STUB_RESPONSE='{"code":"var_mismatch","command":"init","error":"koto words","recorded":"/old/PLAN-x.md","requested":"b","var":"SHARED_BRANCH"}' \
    stub "${GOOD[@]}" --attach-live
check "a mismatch on another variable names no recorded plan" \
    "2|refused=var_mismatch|koto words|0" "$RC|$OUT|$ERR|$(events)"

# --- a fault report ------------------------------------------------------------------

# shellcheck source=../../../scripts/lib/gh-issue-testlib.sh
. "$REPO_ROOT/scripts/lib/gh-issue-testlib.sh"
GHD="$T/gh"
OLD_PATH=$PATH
gh_issue_stand_in "$GHD"
GITHUB=(c1 --template "$TEMPLATE" --var ISSUE_SOURCE=github --var ISSUE_NUMBER=7 --dispatched-by execute-p)
koto_ran() { if [ -f "$STUB_ARGS" ]; then echo koto; else echo no koto; fi; }

stub "${GITHUB[@]}"
check "an ordinary GitHub issue opens" "0|opened=new|koto|1" "$RC|$OUT|$(koto_ran)|$(events)"
for status in 1 2 127; do
    for attach in '' --attach-live; do
        gh_issue_report "$GHD" 7 "$status"
        stub "${GITHUB[@]}" ${attach:+"$attach"}
        want=refused=unreadable
        [ "$status" != 1 ] || want=refused=not-accepted
        check "a fault report, verdict $status${attach:+, $attach}: $want before koto runs" "2|$want|no koto|0" \
            "$RC|${OUT%%$'\n'*}|$(koto_ran)|$(events)"
        case "$OUT" in
            *$'\nissue=7\n'*'next='*'pass it to the role that accepts fault reports'*) pass "verdict $status: the issue and the role are named" ;;
            *) fail "verdict $status: the refusal names neither the issue nor the role: [$OUT]" ;;
        esac
        check "verdict $status: nothing of the report is printed" "" "$(printf '%s\n' "$OUT$ERR" | grep REPORT-T)"
    done
done
gh_issue_report "$GHD" 7 1 judged
stub "${GITHUB[@]}"
check "a judged report without its opening line is refused too" "2|refused=not-accepted|no koto" "$RC|${OUT%%$'\n'*}|$(koto_ran)"
gh_issue_report "$GHD" 7 0
stub "${GITHUB[@]}"
check "an accepted fault report opens" "0|opened=new|koto|1" "$RC|$OUT|$(koto_ran)|$(events)"

# A read that fails says to try again, and a second run goes on.
gh_issue_text_clear "$GHD"
gh_issue_text_fail "$GHD" 7
stub "${GITHUB[@]}"
check "an issue GitHub doesn't answer for is refused, never taken as accepted" "2|refused=unreadable|no koto|0" \
    "$RC|${OUT%%$'\n'*}|$(koto_ran)|$(events)"
case "$OUT" in
    *'next='*'try again'*) pass "and next= says to try again" ;;
    *) fail "next= doesn't say to try again: [$OUT]" ;;
esac
gh_issue_text_clear "$GHD"
stub "${GITHUB[@]}"
check "the same call opens once GitHub answers" "0|opened=new|koto|1" "$RC|$OUT|$(koto_ran)|$(events)"

stub c1 --template "$TEMPLATE" --var ISSUE_SOURCE=github --var ISSUE_NUMBER=--web --dispatched-by execute-p
check "a GitHub item without a number is a usage error" "64|error=usage|no koto" "$RC|$OUT|$(koto_ran)"
stub c1 --template "$TEMPLATE" --var ISSUE_SOURCE=github --dispatched-by execute-p
check "a GitHub item with no ISSUE_NUMBER is a usage error" "64|error=usage|no koto" "$RC|$OUT|$(koto_ran)"
rm -f "$GHD/calls.log"
stub c1 --template "$TEMPLATE" --var ISSUE_SOURCE=plan_outline --var ISSUE_NUMBER=7 --dispatched-by execute-p
check "an outline item opens and asks GitHub nothing" "0|opened=new|no call" \
    "$RC|$OUT|$([ -s "$GHD/calls.log" ] && echo call || echo no call)"
PATH=$OLD_PATH

# --- any other refusal --------------------------------------------------------------

STUB_RC=1 STUB_RESPONSE='{"code":"lock_contention","command":"init","error":"the session is locked"}' \
    stub "${GOOD[@]}"
check "any other refusal comes through with koto's message and exit code" \
    "1|refused=lock_contention|the session is locked|0" "$RC|$OUT|$ERR|$(events)"

# --- the event helper ------------------------------------------------------------------

for mode in fail noisy; do
    EMIT_MODE=$mode stub "${GOOD[@]}"
    check "a helper that is $mode changes nothing about the open" "0|opened=new||1" "$RC|$OUT|$ERR|$(events)"
done
mv "$EMIT" "$EMIT.off"
stub "${GOOD[@]}"
check "a missing helper changes nothing about the open" "0|opened=new|" "$RC|$OUT|$ERR"
mv "$EMIT.off" "$EMIT"

# --- real koto ----------------------------------------------------------------------------

VARS=(--var ISSUE_SOURCE=plan_outline --var ISSUE_NUMBER=3 --var SHARED_BRANCH=impl/p-n1)
# real <child> <plan> [args]: child-open.sh with real koto, output as the step
# agent reads it, both streams together.
real() {
    local child=$1 plan=$2
    shift 2
    reset_logs
    RC=0
    OUT=$("$BASH_BIN" "$CO" "$child" --template "$TEMPLATE" --var ARTIFACT_PREFIX=c "${VARS[@]}" \
        --var PLUGIN_ROOT="$PLUGIN" --var PLAN_DOC="$plan" --dispatched-by execute-p "$@" 2>&1) || RC=$?
}
# opened_as <child>: what koto recorded at the open, without the name.
opened_as() {
    jq -cS 'select(.type == "workflow_initialized") | .payload | {template_path, variables}' \
        "$(koto session dir "$1")"/*.jsonl
    koto session origin "$1" | jq -cS '.origin'
}

koto init c-plain --template "$TEMPLATE" --var ARTIFACT_PREFIX=c "${VARS[@]}" \
    --var PLUGIN_ROOT="$PLUGIN" --var PLAN_DOC=/old/PLAN-x.md --dispatched-by execute-p > "$T/plain.out" 2>&1 \
    || fail "the plain koto init failed: [$(cat "$T/plain.out")]"
real c-new /old/PLAN-x.md
check "a new child opens" "0|opened=new" "$RC|$OUT"
check "it sends one event with outcome new" "1" "$(grep -c 'unit\.koto_session=c-new .*unit\.outcome=new unit\.mode=plan_backed' "$EMIT_LOG")"
PLAIN=$(opened_as c-plain)
check "it has the template, variables and origin of a plain koto init" "$PLAIN" "$(opened_as c-new)"
case "$PLAIN" in
    *'"PLAN_DOC":"/old/PLAN-x.md"'*'"dispatcher":"execute-p"'*) pass "the comparison reads the variables and the dispatcher" ;;
    *) fail "the comparison read neither the variables nor the dispatcher: [$PLAIN]" ;;
esac

real c-new /old/PLAN-x.md
check "a second open without --attach-live is refused and sends nothing" "refused|0" \
    "$([ "$RC" -ne 0 ] && grep -q '^refused=' <<<"$OUT" && echo refused)|$(events)"
real c-new /old/PLAN-x.md --attach-live
check "a second open with --attach-live attaches and sends one event" "0|opened=attached|1|1" \
    "$RC|${OUT%%$'\n'*}|$(events)|$(grep -c 'unit\.outcome=attached unit\.mode=plan_backed' "$EMIT_LOG")"

# The moved plan: koto's own refusal, then the attach the hand-off tells the
# agent to make with the path it printed.
real c-new /new/PLAN-x.md --attach-live
check "the moved-plan open is refused with the recorded plan on its last line, and sends nothing" \
    "2|recorded=/old/PLAN-x.md|0" "$RC|$(printf '%s\n' "$OUT" | tail -1)|$(events)"
case "$OUT" in
    *'refused=var_mismatch'*'is fixed for this session'*) pass "the refusal carries koto's own message" ;;
    *) fail "the refusal lacks koto's message: [$OUT]" ;;
esac
RECORDED=$(printf '%s\n' "$OUT" | sed -n 's/^recorded=//p')
real c-new "$RECORDED" --var PLAN_DOC_MOVED=/new/PLAN-x.md --attach-live
check "the open with the recorded plan and PLAN_DOC_MOVED attaches and sends one event" "0|opened=attached|1" \
    "$RC|${OUT%%$'\n'*}|$(events)"
check "the attach set PLAN_DOC_MOVED" '/new/PLAN-x.md' \
    "$(printf '%s\n' "$OUT" | sed -n 's/^rebound=//p' | jq -r '.PLAN_DOC_MOVED')"

# A helper that hangs: the result is out and the child ticks before it ends.
reset_logs
EMIT_MODE=hang "$BASH_BIN" "$CO" c-slow --template "$TEMPLATE" --var ARTIFACT_PREFIX=c "${VARS[@]}" \
    --var PLUGIN_ROOT="$PLUGIN" --var PLAN_DOC=/old/PLAN-x.md --dispatched-by execute-p > "$T/slow.out" 2>&1 &
SLOW=$!
n=0
while [ ! -s "$EMIT_LOG" ] && [ "$n" -lt 150 ]; do sleep 0.1; n=$((n + 1)); done
check "with a helper that hangs, the result is already printed" "opened=new" "$(cat "$T/slow.out")"
STATE=$(koto next c-slow --no-cleanup --with-data '{"mode":"plan_backed","issue_source":"plan_outline"}' 2>/dev/null | jq -r '.state // ""')
if [ -n "$STATE" ] && [ "$STATE" != entry ] && [ ! -e "$EMIT_LOG.ended" ]; then
    pass "and the child ticks on to $STATE while the helper still runs"
else
    fail "the child did not tick while the helper ran: state [$STATE], helper ended [$([ -e "$EMIT_LOG.ended" ] && echo yes)]"
fi
: > "$EMIT_LOG.release"
RC=0
wait "$SLOW" || RC=$?
check "and the open exits 0 once the helper is gone" "0" "$RC"

echo ""
echo "child-open_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
