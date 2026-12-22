#!/usr/bin/env bash
# deliver-held-handover_test.sh -- with held pull requests on, one /deliver run
# keeps one pull request across the handover from /scope to /execute.
#
# The real scripts run in the order the two skills run them, over a local bare
# origin and the fleets' own records (a file-backed koto stand-in): the take at
# /scope's setup (held-take.sh), /scope's publish (publish-scoping-pr.sh),
# /deliver's handover read (deliver-execute-leg.sh), the fleet step
# execute-open.sh makes with the tokens it is handed (fleet-id.sh take, then
# ensure), and /execute's setup (held-branch.sh, adopt-or-create-pr.sh). gh is
# skills/execute/scripts/held/testdata/gh. No case touches GitHub.
#
# Covered:
#   single-pr      the handover names the run's fleet, /execute adopts the pull
#                  request /scope published, and none is created after the take
#   session/       the same from a niwa session/ branch, published as
#                  docs/<topic>
#   coordinated    the fleet follows the coordination flags, and held-own.sh
#                  finds the coordination pull request as /execute's session
#   by hand        the command /scope prints names the fleet and /execute
#                  adopts with it; without it /execute refuses the pull request
#   setting off    neither the handover nor the printed command names a fleet
#   no fleet id    the handover stops with the two commands that set it
#
# Usage: bash skills/deliver/scripts/deliver-held-handover_test.sh
# Exit codes: 0 all pass; 1 a failure. Needs git and jq. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
ROOT=$(CDPATH='' cd "$HERE/../../.." && pwd)
HELD="$ROOT/skills/execute/scripts/held"
. "$HELD/held-testlib.sh"

command -v jq >/dev/null 2>&1 || { echo "FAIL jq is required" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "FAIL git is required" >&2; exit 1; }

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3] $(tail -n 3 "$T/err" 2>/dev/null)"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/deliver-held-handover-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'rm -rf "$T"'
BIN="$T/bin"
mkdir -p "$BIN"
held_koto_stub "$BIN"
export PATH="$HELD/testdata:$BIN:$PATH"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_NOSYSTEM=1 HELD_RETRY_DELAY=0 SHIRABE_HELD_PR=on
export HELD_NOW=1767225600 # 2026-01-01T00:00:00Z
FLEET=0123456789abcdef0123456789abcdef
PR=https://github.com/o/r/pull/20

OUT=""; RC=0
run() { OUT=$(cd "$R" && KOTO_TICK_SESSION='' bash "$@" 2>"$T/err" </dev/null); RC=$?; }
ctx() { cat "$KST/sessions/$1/ctx/$2" 2>/dev/null; }
count() { jq --arg s "$1" '[.prs[] | select($s == "ALL" or .state == $s)] | length' "$GH_DB"; }

# scoped <name> <branch> <mode> -- a /deliver run up to /scope's end: the unit
# taken at setup, a PLAN of that mode committed and published. deliver-<topic>
# and scope-<topic> carry the run's fleet id, as their openers record it.
scoped() {
    local case="$T/$1" seed="$T/$1/seed"
    TOPIC=topic
    R="$case/work"
    export KST="$case/koto" GH_DB="$case/gh.json"
    mkdir -p "$case" "$KST/sessions"
    : >"$KST/ops"
    git init -q --bare -b main "$case/origin.git"
    git init -q -b main "$seed"
    printf '# r\n' >"$seed/README.md"
    git -C "$seed" add README.md && git -C "$seed" commit -q -m init
    git -C "$seed" push -q "$case/origin.git" main
    git clone -q "$case/origin.git" "$R"
    git -C "$R" checkout -q -b "$2"
    jq -n --arg o "$case/origin.git" '{login: "octo", now: "2026-01-01T00:00:00Z", here: "o/r", next_pr: 20,
        repos: {"o/r": {default_branch: "main"}}, issues: {"o/r#5": {title: "notes/topic.md exists", assignees: [], parent: null}},
        prs: [], branches: {}, commits: {}, origins: {"o/r": $o}}' >"$GH_DB"
    : >"$GH_DB.calls"
    for s in "deliver-$TOPIC" "scope-$TOPIC"; do
        run "$ROOT/scripts/fleet-id.sh" session "$FLEET"
        mkdir -p "$KST/sessions/$s/ctx"
        held_seed "$s" fleet_id "$FLEET"
    done
    held_seed "scope-$TOPIC" held_issue "o/r#5"
    run "$HELD/held-take.sh" --session "scope-$TOPIC" --topic "$TOPIC"
    eq "$1: the take holds the unit" 0 "$RC"
    mkdir -p "$R/docs/plans"
    printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: %s\n---\n\n# PLAN: topic\n\n## Implementation Issues\n\n### Issue 1: one\n' "$3" \
        >"$R/docs/plans/PLAN-$TOPIC.md"
    git -C "$R" add docs && git -C "$R" commit -q -m "docs: scope topic"
}
# publish <name> -- /scope's publish into the held pull request.
publish() {
    run "$ROOT/skills/scope/scripts/publish-scoping-pr.sh" --topic "$TOPIC" --exit full-run --intent continue --session "scope-$TOPIC"
    eq "$1: /scope publishes into the held pull request" "0 pr=$PR" "$RC $(grep '^pr=' <<<"$OUT")"
}
# handover [args...] -- the arguments /execute is handed.
handover() {
    run "$HERE/deliver-execute-leg.sh" handover --topic "$TOPIC" --session "deliver-$TOPIC" "$@"
    HANDED=$OUT
}
# execute_opens <token>... -- the fleet step of execute-open.sh over its tokens.
execute_opens() {
    local fleet
    mkdir -p "$KST/sessions/execute-$TOPIC/ctx"
    jq -nc '$ARGS.positional' --args -- "$@" >"$T/args.json"
    run "$ROOT/scripts/fleet-id.sh" take "$T/args.json"
    fleet=$(sed -n 's/^fleet=//p' <<<"$OUT")
    run "$ROOT/scripts/fleet-id.sh" ensure "execute-$TOPIC" ${fleet:+"$fleet"}
}
# execute_setup -- /execute's setup steps 0 and 1 on the checked-out branch.
execute_setup() {
    run "$HELD/held-branch.sh" adopt --session "execute-$TOPIC" --plan-slug "$TOPIC" --repo o/r
    eq "$1: held-branch.sh goes on" 0 "$RC"
    run "$ROOT/skills/execute/scripts/adopt-or-create-pr.sh" --session "execute-$TOPIC" --repo o/r \
        --head "$(git -C "$R" rev-parse --abbrev-ref HEAD)"
}

for b in "docs/topic" "session/0123abcd"; do
    n="single-pr on ${b%%/*}/"
    scoped "single-${b%%/*}" "$b" single-pr
    publish "$n"
    handover
    eq "$n: the handover is the run's fleet" "0 --fleet $FLEET" "$RC $HANDED"
    # shellcheck disable=SC2086 # the directive appends the words as written
    execute_opens docs/plans/PLAN-topic.md --auto --koto-leg=req:execute ${HANDED#none}
    execute_setup "$n"
    eq "$n: /execute adopts the pull request /scope published" "0 $PR" "$RC $OUT"
    eq "$n: it is the run's home pull request" "$PR" "$(ctx execute-topic home_pr)"
    eq "$n: one pull request from the take to /execute" 1 "$(count ALL)"
    eq "$n: one pr create in the whole run" 1 "$(grep -c '^pr create' "$GH_DB.calls")"
done

# The coordination body check needs the shirabe binary, and the handover reads
# only what /scope left, so this case publishes nothing and hands over the pull
# request the take opened.
scoped coordinated docs/topic coordinated
held_seed deliver-topic checked_pr "$PR"
handover --store github
eq "coordinated: the fleet follows the coordination flags" "0 --coordination-pr $PR --store github --fleet $FLEET" "$RC $HANDED"
# shellcheck disable=SC2086 # as above
execute_opens docs/plans/PLAN-topic.md --auto ${HANDED#none}
run "$HELD/held-own.sh" --repo o/r --head docs/topic --state open --session execute-topic
eq "coordinated: /execute's session finds the coordination pull request" "0 $PR" "$RC $OUT"

scoped by-hand docs/topic single-pr
publish "by hand"
# koto answers `status` for the finished scope session with its result.
sed 's#^case "\$1 \${2-}" in#[ "$1 ${2-}" != "status scope-topic" ] || { cat "$KST/scope-status.json"; exit 0; }\n&#' "$BIN/koto" >"$T/koto"
chmod +x "$T/koto" && mv "$T/koto" "$BIN/koto"
jq -nc --arg pr "$PR" '{name: "scope-topic", current_state: "done_full_run", is_terminal: true, result: {status: "success",
    payload: {outcome: "scoped", exit: "full-run", intent: "continue", next: "/execute docs/plans/PLAN-topic.md", pr: $pr,
              plan_path: "docs/plans/PLAN-topic.md", plan_execution_mode: "single-pr", startable: ""}}}' >"$KST/scope-status.json"
run "$ROOT/skills/scope/scripts/print-scope-exit.sh" --topic topic --session scope-topic
NEXT=$(sed -n 's/^next=//p' <<<"$OUT")
eq "by hand: /scope prints the command with its fleet" "/execute docs/plans/PLAN-topic.md --fleet=$FLEET" "$NEXT"
execute_opens docs/plans/PLAN-topic.md --auto
execute_setup "by hand without --fleet" >/dev/null
eq "by hand without --fleet: /execute can't tell the pull request is its own" 6 "$RC"
# The same session, started again with the printed command.
# shellcheck disable=SC2086 # the command as a person types it
execute_opens ${NEXT#/execute } --auto
execute_setup "by hand with --fleet"
eq "by hand with --fleet: /execute adopts it" "0 $PR" "$RC $OUT"

export SHIRABE_HELD_PR=off
handover
eq "setting off: the handover reads none" "0 none" "$RC $HANDED"
run "$ROOT/skills/scope/scripts/print-scope-exit.sh" --topic topic --session scope-topic
eq "setting off: the printed command names no fleet" "/execute docs/plans/PLAN-topic.md" "$(sed -n 's/^next=//p' <<<"$OUT")"
export SHIRABE_HELD_PR=on

rm -f "$KST/sessions/deliver-topic/ctx/fleet_id"
handover
eq "no fleet id: exit 66, nothing printed" "66 " "$RC $OUT"
if grep -qxF "next=print the id /scope used with fleet-id.sh get scope-topic, store it with fleet-id.sh set deliver-topic <id>, and tick again" "$T/err"; then
    ok "no fleet id: next= names the two commands"
else
    bad "no fleet id: next= names the two commands" "$(cat "$T/err")"
fi

echo
echo "passed: $PASS   failed: $FAIL"
[ "$FAIL" -eq 0 ]
