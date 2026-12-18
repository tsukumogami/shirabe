#!/usr/bin/env bash
# blocked-report_engine_test.sh -- a blocked report the coordinator's grant
# resolves goes back to its work, and only one it can't resolve reaches the
# person-facing surface, on the compiled template driven by real koto. The
# grant decides, read fresh by surface_check, never the coordinator's say-so:
#
#   1. at classify_report, `blocked` with `resolve: own_grant` names the step
#      as a need and goes to surface_check; a fresh posture read that permits
#      the step from the grant makes it the session's own, back to wait,
#      never entering surface, with the report's keys cleared;
#   2. `blocked` with `resolve: escalate` goes to surface, as before;
#   3. `blocked` naming no route doesn't advance: the coordinator says which;
#   4. own_grant on a step the fresh read doesn't permit is no own step: the
#      need is checked and routed like any other, and never taken;
#   5. at surface there is no `own_step` of the coordinator's own saying: a
#      need goes back to wait as the session's own only on surface_check's
#      own-step refusal.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"

PRREF=acme/widgets#12

# The fresh posture read's stand-in: it writes FRESH_DETAIL as the detail and
# prints a token, as posture-read.sh --detail does.
cat > "$T/posture" <<'EOS'
#!/usr/bin/env bash
out=
while [ $# -gt 0 ]; do case "$1" in --detail) out=$2; shift 2 ;; *) shift ;; esac; done
[ -n "${FRESH_DETAIL:-}" ] || exit 2
[ -z "$out" ] || cp "$FRESH_DETAIL" "$out"
echo "readable merge:permit close:confirm teardown:confirm release:confirm"
EOS
cat > "$T/shirabe" <<'EOS'
#!/usr/bin/env bash
if [ "${1-} ${2-} ${3-}" = "question recheck --need" ]; then echo '{"result":"needed"}'; exit 0; fi
echo '{"identity":"coord-sid/000000000007"}'
EOS
chmod +x "$T/posture" "$T/shirabe"
BOUND='{"grant_check":{"lookup":"answered","state":"bound","binding":"mapping","level":"autonomous","grant":["merge-pr"],"parent":{"dispatch_id":"x","instance":"ws+lead-coord"}}}'
jq -c '. + {steps: {merge: {verdict: "permit", why: "niwa authority check: merge-pr held", source: "grant"},
    close: {verdict: "deny", why: "niwa authority check: close-issue not held", source: "grant"}}}' <<<"$BOUND" > "$T/fresh.json"
export NEED_CHECK_POSTURE_READ="$T/posture" FRESH_DETAIL="$T/fresh.json" SHIRABE_BIN="$T/shirabe"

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
    eq "1: blocked, resolved within the grant, the fresh read permitting the merge, goes to wait" wait \
        "$(at --with-data '{"classification":"blocked","resolve":"own_grant","need":"reserved-step merge acme/widgets#12","rationale":"merge-pr is in the grant"}')"
    eq "1: surface_check read the step" 1 "$(entered surface_check)"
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

    echo "== 4. own_grant on a step the grant doesn't hold is routed, not taken =="
    snap_load at-classify
    eq "4: the close goes through surface_check and on to wait, routed" wait \
        "$(at --with-data '{"classification":"blocked","resolve":"own_grant","need":"reserved-step close acme/widgets#34"}')"
    eq "4: ... stored as a need for the dispatcher" "close acme/widgets#34, for dispatcher ws+lead-coord" \
        "$(ctx coord/need.json | jq -r '.cell // ""')"

    echo "== 5. own_step comes only from surface_check's refusal =="
    snap_load at-classify
    eq "5: escalated to surface" surface "$(at --with-data '{"classification":"blocked","resolve":"escalate"}')"
    tick --with-data '{"surfaced":"own_step"}' > /dev/null
    eq "5: the coordinator's own_step is not a value surface takes" surface "$(now_at)"
    eq "5: a held merge named as a blocker, refused as the session's own step, goes to wait" wait \
        "$(at --with-data '{"surfaced":"blocker","need":"reserved-step merge acme/widgets#12"}')"
    eq "5: the report's keys are cleared on the way back" "|" "$(ctx worker_report)|$(ctx report_topic)"
else
    bad "reach wait as a manager" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo
echo "blocked-report_engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
