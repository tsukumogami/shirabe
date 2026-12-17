#!/usr/bin/env bash
# blocked-report_engine_test.sh -- a blocked report the coordinator can
# resolve within its own grant goes back to its work, and only one it can't
# resolve reaches the person-facing surface, on the compiled template driven
# by real koto:
#
#   1. at classify_report, `blocked` with `resolve: own_grant` goes to wait,
#      never entering surface, with the report's keys cleared;
#   2. `blocked` with `resolve: escalate` goes to surface, as before;
#   3. `blocked` naming no route doesn't advance: the coordinator says which;
#   4. at surface, a need surface_check refused because the grant holds the
#      step is taken as the session's own (`surfaced: own_step`), back to
#      wait, with nothing raised for a person.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"

PRREF=acme/widgets#12

# wait_run <name>: a manager's run with the land_row holding, at wait.
wait_run() {
    db '.prs = [{repo: "acme/widgets", number: 12, title: "feat: the loader", body: $b, state: "OPEN", isDraft: false,
        isCrossRepository: false, baseRefName: "main", headRefName: "feat/x", headRefOid: $h, author: "alice",
        mergeStateStatus: "CLEAN"}]' --arg h "$H" --arg b "$(bt_body)"
    seed_roadmap "$1"
    seed_record "$1" "$(record_json roadmap "$1" | jq -c --argjson h "$(land_row)" '.holdings = [$h]')"
    open_run "$1" || return 1
    [ "$(at)" = reconcile ] || return 1
    [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] || return 1
    [ "$(at --with-data '{"choice":"hold"}')" = wait ]
}
blocked_report() { jq -nc '{event: "report", unit: "feat-1", report: "PR #12 is ready, but my grant has no merge-pr; it needs a merge I can not take."}'; }
# ctx <key>: the key's content, empty when it was never written (koto's
# error for a missing key is on stdout, so a failed read prints nothing).
ctx() { local o; o=$(cd "$WD" && koto context get "$S" "$1" 2> /dev/null) || return 0; printf '%s' "$o"; }

echo "== 1. a blocked report the grant resolves goes back to work =="
if wait_run blockedown; then
    eq "1: the worker's blocked report reaches classify_report" classify_report "$(at --with-data "$(blocked_report)")"
    snap_save at-classify
    eq "1: blocked, resolved within the grant, goes to wait" wait \
        "$(at --with-data '{"classification":"blocked","resolve":"own_grant","rationale":"the merge is ours: merge-pr is in the grant"}')"
    eq "1: surface is never entered" 0 "$(entered surface)"
    eq "1: nothing is stored as a need" "" "$(ctx coord/need.json)"
    eq "1: the report's keys are cleared on the way back" "|" "$(ctx worker_report)|$(ctx report_topic)"

    echo "== 2. one it can't resolve goes to the surface =="
    snap_load at-classify
    eq "2: blocked, escalated, goes to surface" surface "$(at --with-data '{"classification":"blocked","resolve":"escalate"}')"

    echo "== 3. blocked naming no route doesn't advance =="
    snap_load at-classify
    tick --with-data '{"classification":"blocked"}' > /dev/null
    eq "3: blocked with no route stays at classify_report" classify_report "$(now_at)"
    eq "3: surface is never entered" 0 "$(entered surface)"

    echo "== 4. a need refused as the session's own step, taken from surface =="
    snap_load at-classify
    eq "4: escalated to surface" surface "$(at --with-data '{"classification":"blocked","resolve":"escalate"}')"
    eq "4: the step is the session's own: back to wait" wait "$(at --with-data '{"surfaced":"own_step"}')"
    eq "4: surface_check is never entered" 0 "$(entered surface_check)"
    eq "4: the report's keys are cleared on the way back" "|" "$(ctx worker_report)|$(ctx report_topic)"
else
    bad "reach wait as a manager" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo
echo "blocked-report_engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
