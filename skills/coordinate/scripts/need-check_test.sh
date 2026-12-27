#!/usr/bin/env bash
# need-check_test.sh -- need-check.sh over prepared session logs: each need
# kind accepted and worded, every other need refused (a free-text decision
# above all), the need read only from the latest surface evidence, the stored
# need checked against its seal, and a reserved step routed by the session's
# grant: refused when the grant holds it, to the escalation target when it
# doesn't, dropped when its condition is already met.
#
# Usage: bash skills/coordinate/scripts/need-check_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
CL="$HERE/coord-log.sh"
N=0

# A shirabe stand-in that logs its arguments: a raise names a question, a
# `question recheck --need` finds the need met only when SHIRABE_MET is set
# (saying SHIRABE_SAID when that is set), and SHIRABE_FAIL makes every call
# fail.
cat > "$T/shirabe" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SHIRABE_LOG"
[ -z "${SHIRABE_FAIL:-}" ] || { echo '{"error":{"code":"refused","field":"in","message":"koto is down"}}'; exit 1; }
if [ "${1-} ${2-} ${3-}" = "question recheck --need" ]; then
    if [ -n "${SHIRABE_MET:-}" ]; then jq -nc --arg s "${SHIRABE_SAID:-acme/widgets#12 is merged}" '{result: "met", said: $s}'; else echo '{"result":"needed"}'; fi
    exit 0
fi
echo '{"identity":"coord-sid/000000000007"}'
EOS
# The fresh posture read's stand-in: with FRESH_DETAIL it writes that file as
# the detail (after FRESH_SLEEP seconds, when set) and prints a token; without
# it the read fails, as one that can't run does. Asked with --teardown-of, it
# writes TEARDOWN_DETAIL instead when that is set, as posture-read.sh's
# own-worker rule reads only for the worker that flag names. Each call's
# arguments go to POSTURE_LOG.
cat > "$T/posture" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$POSTURE_LOG"
[ -z "${FRESH_SLEEP:-}" ] || sleep "$FRESH_SLEEP"
[ -n "${FRESH_DETAIL:-}" ] || { echo "posture-read: no fresh read here" >&2; exit 2; }
d=$FRESH_DETAIL out=
while [ $# -gt 0 ]; do
    case "$1" in
        --detail) out=$2; shift 2 ;;
        --teardown-of) [ -z "${TEARDOWN_DETAIL:-}" ] || d=$TEARDOWN_DETAIL; shift 2 ;;
        *) shift ;;
    esac
done
[ -z "$out" ] || cp "$d" "$out"
echo "readable merge:confirm close:confirm teardown:confirm release:confirm"
EOS
# The sealed teardown verdict's stand-in (teardown-handoff.sh read): prints
# HANDOFF_VERDICT (after HANDOFF_SLEEP seconds, when set) and exits
# HANDOFF_RC (0 by default); with no HANDOFF_VERDICT there is no verdict to
# read (exit 3, as the real reader answers for a capture holding none).
cat > "$T/handoff" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$POSTURE_LOG.handoff"
[ -z "${HANDOFF_SLEEP:-}" ] || sleep "$HANDOFF_SLEEP"
[ -n "${HANDOFF_VERDICT:-}" ] || { echo "teardown-handoff: the TEARDOWN_HANDOFF capture holds no verdict" >&2; exit 3; }
printf '%s\n' "$HANDOFF_VERDICT"
exit "${HANDOFF_RC:-0}"
EOS
chmod +x "$T/shirabe" "$T/posture" "$T/handoff"
export SHIRABE_BIN="$T/shirabe" SHIRABE_LOG="$T/shirabe.log" NEED_CHECK_POSTURE_READ="$T/posture" \
    NEED_CHECK_HANDOFF_READ="$T/handoff" POSTURE_LOG="$T/posture.log"
: > "$SHIRABE_LOG"; : > "$POSTURE_LOG"
unset FRESH_DETAIL FRESH_SLEEP SHIRABE_MET SHIRABE_FAIL TEARDOWN_DETAIL HANDOFF_VERDICT HANDOFF_SLEEP HANDOFF_RC
# fresh <detail json>: the fresh read gives this detail for the next checks.
fresh() { printf '%s' "$1" > "$T/fresh.json"; export FRESH_DETAIL="$T/fresh.json"; }

# check <need>: a session whose latest surface evidence names it, then the check
check() {
    N=$((N + 1))
    S="coordinate-roadmap-feat-n$N-20260926T080000Z"
    log_new "$S" "$(roadmap_vars feat)"
    log_to "$S" start surface
    log_evidence "$S" surface "$(jq -nc --arg n "$1" '{surfaced: "blocker", need: $n}')"
    log_to "$S" surface surface_check
    OUT=$(bash "$HERE/need-check.sh" --session "$S" 2>"$T/err"); RC=$?
    seen "$OUT" >/dev/null
}
w() { printf '%s' "$OUT" | cut -d' ' -f1-2; }
cell() { koto context get "$S" coord/need.json | jq -r .cell; }
items() { bash "$HERE/report-item.sh" list --session "$S" 2>/dev/null; }

check "credential NPM_TOKEN"
eq "a credential is accepted" "0 accepted credential" "$RC $(w)"
eq "a credential's cell" "credential: NPM_TOKEN" "$(cell)"
eq "the stored need checks against its seal" "$(koto context get "$S" coord/need.json)" \
    "$(bash "$CL" check --session "$S" --state surface_check --sealed "$(printf '%s' "$OUT" | tr ' ' '\n' | sed -n 's/^keyseal:/sealed:/p')" --key coord/need.json)"
check "reserved-step release https://github.com/acme/widgets/issues/40"
eq "a reserved step on an issue link is accepted" "accepted reserved-step" "$(w)"
eq "a reserved step's cell, in a run with no baseline" "release https://github.com/acme/widgets/issues/40, reserved for a person (no authority baseline is recorded yet)" "$(cell)"
check "reserved-step merge acme/widgets#12"
eq "a reserved step on owner/repo#n is accepted" "accepted reserved-step" "$(w)"
check "access acme/secret"
eq "access to a repository is accepted" "accepted access" "$(w)"
check "access acme/.github"
eq "a repository whose name starts with a dot is accepted" "accepted access" "$(w)"
check "credential decide-whether-to-ship"
eq "a decision hidden in one hyphenated token is refused" "refused" "$(w | cut -d' ' -f1)"
check "access ../.."
eq "a repository path of dots is refused" "refused" "$(w | cut -d' ' -f1)"

for bad in "decide whether to ship" "please decide whether to ship" "credential" "credential two words" \
    "reserved-step deploy #12" "reserved-step merge somewhere" "access not-a-repo" "access acme/widgets extra" \
    "your call on the pin" "" "reserved-step release"; do
    check "$bad"
    eq "refused: [$bad]" "0 refused" "$RC $(w | cut -d' ' -f1)"
done
check "$(printf 'credential A\nB')"
eq "refused: a need over two lines" "refused" "$(w | cut -d' ' -f1)"

# Only the latest surface evidence counts.
N=$((N + 1)); S="coordinate-roadmap-feat-n$N-20260926T080000Z"
log_new "$S" "$(roadmap_vars feat)"
log_to "$S" start surface
log_evidence "$S" surface '{"surfaced":"blocker","need":"credential OLD"}'
log_evidence "$S" surface '{"surfaced":"blocker","need":"decide whether to ship"}'
log_to "$S" surface surface_check
OUT=$(bash "$HERE/need-check.sh" --session "$S" 2>/dev/null)
eq "the latest surface evidence is the one read" "refused" "$(w | cut -d' ' -f1)"
bash "$HERE/need-check.sh" >/dev/null 2>&1; eq "no session is usage" 64 "$?"

# Who a reserved step goes to follows the coordinator's own grant answer. The
# fresh read fails here, so the latest read the baseline records
# (coord/authority_read.json) routes it. as_base: a posture detail on stdin
# as the baseline authority-refresh.sh writes for that read; input that isn't
# a detail is passed through as it is.
as_base() {
    local d
    d=$(cat)
    jq -ce '(.grant_check // {}) as $g | "2026-09-26T07:00:00Z" as $at
        | if $g.lookup == "answered" and $g.state == "bound" then
            {accepted: ({read_at: $at, state: "bound", held: [($g.grant // [])[] | {authority: .}], level: ($g.level // "")}
                        + (if $g.parent then {parent: $g.parent} else {} end)),
             latest: {read_at: $at, lookup: "answered", state: "bound"}}
          elif $g.lookup == "answered" then {latest: {read_at: $at, lookup: "answered", state: $g.state}}
          elif $g.lookup == "failed" or $g.lookup == "skipped" then {latest: {read_at: $at, lookup: $g.lookup, how: $g.why}}
          else null end' <<<"$d" 2>/dev/null || printf '%s' "$d"
}
# checkp <posture detail or -> <need>: check with that read as the baseline's
# latest; - is a run with no baseline.
checkp() {
    N=$((N + 1))
    S="coordinate-roadmap-feat-n$N-20260926T080000Z"
    log_new "$S" "$(roadmap_vars feat)"
    [ "$1" = - ] || printf '%s' "$1" | as_base | koto context add "$S" coord/authority_read.json
    log_to "$S" start surface
    log_evidence "$S" surface "$(jq -nc --arg n "$2" '{surfaced: "blocker", need: $n}')"
    log_to "$S" surface surface_check
    OUT=$(bash "$HERE/need-check.sh" --session "$S" 2>"$T/err"); RC=$?
}
BOUND='{"grant_check":{"lookup":"answered","state":"bound","binding":"mapping","level":"autonomous","grant":["merge-pr"],"parent":{"dispatch_id":"x","instance":"ws+lead-coord"}}}'
ROOT='{"grant_check":{"lookup":"answered","state":"not-dispatched","reason":"no-mapping","grant":[]}}'
checkp "$BOUND" "reserved-step close acme/widgets#34"
eq "bound, lacking close: accepted" "0 accepted reserved-step" "$RC $(w)"
eq "bound, lacking close: the need names the dispatcher's instance" "close acme/widgets#34, for dispatcher ws+lead-coord" "$(cell)"
case "$(cell)" in *"reserved for a person"*) bad "bound: never reserved for a person" "$(cell)" ;; *) ok "bound: never reserved for a person" ;; esac
checkp "$BOUND" "reserved-step release #40"
eq "bound: a release goes to the dispatcher too" "release #40, for dispatcher ws+lead-coord" "$(cell)"
checkp "$(jq -c '.grant_check.parent = {"dispatch_id": "x"}' <<<"$BOUND")" "reserved-step merge #12"
eq "bound, the dispatcher's instance unknown: still the dispatcher's" "merge #12, for the dispatcher" "$(cell)"
checkp "$(jq -c '.grant_check.parent.instance = "../etc; rm"' <<<"$BOUND")" "reserved-step merge #12"
eq "bound, an instance name that isn't one: the dispatcher, unnamed" "merge #12, for the dispatcher" "$(cell)"
checkp '{"grant_check":{"lookup":"answered","state":"record-unusable","grant":[]}}' "reserved-step close acme/widgets#34"
eq "an unusable dispatch record: a person's, as before" "close acme/widgets#34, reserved for a person" "$(cell)"
checkp '{"grant_check":{"lookup":"skipped","why":"no niwa on PATH or in NIWA_BIN"}}' "reserved-step close #34"
eq "no lookup: a person's, as before" "close #34, reserved for a person" "$(cell)"
checkp - "reserved-step close #34"
eq "no baseline: a person's, naming the missing baseline" "close #34, reserved for a person (no authority baseline is recorded yet)" "$(cell)"
checkp 'not json' "reserved-step close #34"
eq "an unreadable baseline: a person's, saying so" "0 close #34, reserved for a person (the authority baseline can't be read)" "$RC $(cell)"
checkp '{"accepted":{"state":"bound"}}' "reserved-step close #34"
eq "a baseline with no latest read: a person's, as unreadable" "close #34, reserved for a person (the authority baseline can't be read)" "$(cell)"

# When the grant lookup couldn't run, the record's Run reports-to row names
# whom the step goes to. checkr <posture.json or -> <reports-to value or -> <need>
# [<holdings json array>]
checkr() {
    N=$((N + 1))
    S="coordinate-roadmap-feat-n$N-20260926T080000Z"
    found_session "$S" "$(roadmap_vars feat)"
    [ "$1" = - ] || printf '%s' "$1" | as_base | koto context add "$S" coord/authority_read.json
    if [ "$2" = - ]; then
        seed_session "$S" "$(record_json roadmap feat | jq -c --argjson h "${4:-[]}" '.holdings = $h')"
    else
        seed_session "$S" "$(record_json roadmap feat | jq -c --arg v "$2" --argjson h "${4:-[]}" '.holdings = $h | .run = [{key: "reports-to", value: $v, set_by: "alice", set: "2026-09-26T08:00Z"}]')"
    fi
    log_to "$S" reconcile surface
    log_evidence "$S" surface "$(jq -nc --arg n "$3" '{surfaced: "blocker", need: $n}')"
    log_to "$S" surface surface_check
    OUT=$(bash "$HERE/need-check.sh" --session "$S" 2>"$T/err"); RC=$?
}
SKIPPED='{"grant_check":{"lookup":"skipped","why":"CLAUDE_CODE_SESSION_ID is not set"}}'
checkr "$SKIPPED" "director at director-a" "reserved-step merge acme/widgets#12"
eq "lookup skipped, a reports-to row: the step goes to the coordinator it names" \
    "0 merge acme/widgets#12, for director (reports-to)" "$RC $(cell)"
eq "  ... and the stored need says it was routed by reports-to" "reports-to" \
    "$(koto context get "$S" coord/need.json | jq -r '.routed_by // ""')"
checkr '{"grant_check":{"lookup":"failed","why":"niwa authority check exited non-zero or ran past its bound"}}' "director at director-a" "reserved-step release #40"
eq "lookup failed, a reports-to row: the release goes there too" "release #40, for director (reports-to)" "$(cell)"
checkr - "director at director-a" "reserved-step close #34"
eq "no baseline, a reports-to row: still a person's, naming the missing baseline" \
    "close #34, reserved for a person (no authority baseline is recorded yet)" "$(cell)"
checkr "$SKIPPED" - "reserved-step merge #12"
eq "lookup skipped, no reports-to row: a person's, saying the lookup was skipped" \
    "merge #12, reserved for a person (the grant lookup was skipped)" "$(cell)"
checkr '{"grant_check":{"lookup":"failed","why":"niwa authority check exited non-zero or ran past its bound"}}' - "reserved-step close #34"
eq "lookup failed, no reports-to row: a person's, saying the lookup failed" \
    "close #34, reserved for a person (the grant lookup failed)" "$(cell)"
checkr '{"grant_check":{"lookup":"skipped","why":"no niwa on PATH or in NIWA_BIN","niwa":"absent"}}' - "reserved-step close #34"
eq "niwa absent, no reports-to row: a person's, with nothing about a lookup" "close #34, reserved for a person" "$(cell)"
# niwa absent is a lookup that can't run (#1744): with a reports-to row the
# step goes to the session it names, as for any other skipped lookup.
checkr '{"grant_check":{"lookup":"skipped","why":"no niwa on PATH or in NIWA_BIN","niwa":"absent"}}' "director at director-a" "reserved-step merge acme/widgets#12"
eq "niwa absent, a reports-to row: the merge goes to the coordinator it names" \
    "0 merge acme/widgets#12, for director (reports-to)" "$RC $(cell)"
eq "  ... and the stored need says it was routed by reports-to" "reports-to" \
    "$(koto context get "$S" coord/need.json | jq -r '.routed_by // ""')"
checkr '{"grant_check":{"lookup":"skipped","why":"no niwa on PATH or in NIWA_BIN"}}' "director at director-a" "reserved-step close #34"
eq "niwa absent under an older reader (its why alone), a reports-to row: the close goes there" \
    "close #34, for director (reports-to)" "$(cell)"
checkr "$SKIPPED" "director at director-a" "reserved-step teardown #12"
eq "lookup skipped: a teardown stays a person's" "teardown #12, reserved for a person" "$(cell)"
checkr "$SKIPPED" "../x; rm at y" "reserved-step merge #12"
eq "a reports-to name that isn't one: a person's" "merge #12, reserved for a person (the grant lookup was skipped)" "$(cell)"

# A need a person is asked to act on goes into the question queue
# (need-raise.sh, through the shirabe stand-in), and the stored need names
# the question; one routed to a dispatcher or by reports-to raises nothing.
q_of() { koto context get "$S" coord/need.json | jq -r '.question // .unbacked // "none"'; }
raised() { grep -c '^question raise ' "$SHIRABE_LOG" | tr -d ' '; }
: > "$SHIRABE_LOG"; check "credential NPM_TOKEN"
eq "a credential is raised as a need and the stored need names its question" "accepted credential coord-sid/000000000007" "$(w) $(q_of)"
grep -q -- "question raise --in $S --content .* --key need/credential-[0-9a-f]\{32\}$" "$SHIRABE_LOG" \
    && ok "  ... raised in the coordinator's session under the need's own key" || bad "  ... raised under the need's key" "$(cat "$SHIRABE_LOG")"
: > "$SHIRABE_LOG"; check "reserved-step teardown https://github.com/acme/widgets/pull/12"
eq "a teardown (the #2667 row) is raised as a need" "accepted reserved-step coord-sid/000000000007" "$(w) $(q_of)"
: > "$SHIRABE_LOG"; check "reserved-step transition coordinate-manager-a-20260926T080000Z verification"
eq "a wedged run's way forward (#2633), naming the state it skips, is a reserved step, raised as a need" "accepted reserved-step coord-sid/000000000007" "$(w) $(q_of)"
eq "  ... worded for its row with the state it skips" "transition coordinate-manager-a-20260926T080000Z past verification, reserved for a person" "$(cell)"
check "reserved-step transition coordinate-manager-a-20260926T080000Z"
eq "a way forward that doesn't name the state it skips is refused" "refused" "$(w | cut -d' ' -f1)"
grep -qF "the state its way forward skips" "$T/err" && ok "  ... saying it must name the state it skips" || bad "  ... saying it must name the state it skips" "$(cat "$T/err")"
check "reserved-step transition coordinate-manager-a-20260926T080000Z Not-A-State"
eq "a skipped state that isn't a state name is refused" "refused" "$(w | cut -d' ' -f1)"
: > "$SHIRABE_LOG"; check "reserved-step host /srv/ws/instance-3"
eq "a host change teardown refused (#2633) is a reserved step, raised as a need" "accepted reserved-step coord-sid/000000000007" "$(w) $(q_of)"
for bad in "reserved-step host relative/path" "reserved-step host /a/../b" "reserved-step transition 'x y'" "reserved-step transition"; do
    check "$bad"
    eq "refused: [$bad]" "refused" "$(w | cut -d' ' -f1)"
done
: > "$SHIRABE_LOG"; checkp "$BOUND" "reserved-step merge acme/widgets#12"
eq "a merge routed to the dispatcher raises nothing" "0 none" "$(raised) $(q_of)"
: > "$SHIRABE_LOG"; checkp "$BOUND" "reserved-step transition coordinate-manager-a-20260926T080000Z verification"
eq "a wedged run's way forward goes to the dispatcher under a bound grant, nothing raised" "transition coordinate-manager-a-20260926T080000Z past verification, for dispatcher ws+lead-coord 0 none" "$(cell) $(raised) $(q_of)"
eq "  ... and a report item names it for the dispatcher" "transition coordinate-manager-a-20260926T080000Z dispatcher ws+lead-coord" \
    "$(items | jq -r '.[0] | "\(.step) \(.target) \(.for)"')"
: > "$SHIRABE_LOG"; checkp "$ROOT" "reserved-step transition coordinate-manager-a-20260926T080000Z verification"
eq "  ... and to the person who started the run when nothing dispatched it, raised" "transition coordinate-manager-a-20260926T080000Z past verification, for the person who started this run coord-sid/000000000007" "$(cell) $(q_of)"
SHIRABE_FAIL=1; export SHIRABE_FAIL
check "credential NPM_TOKEN"
eq "a raise that fails doesn't refuse the need" "0 accepted credential" "$RC $(w)"
case "$(q_of)" in "the need could not be raised: "*"koto is down"*) ok "  ... the stored need says why it is unbacked" ;; *) bad "  ... the stored need says why it is unbacked" "$(q_of)" ;; esac
unset SHIRABE_FAIL

echo "== a step the session's grant holds is refused =="
# The fresh posture read decides: a step it reads permit from the grant is the
# session's own, refused with the grant named, and shown to nobody.
HELD_MERGE=$(jq -c '. + {steps: {merge: {verdict: "permit", why: "niwa authority check: merge-pr held", source: "grant"},
    close: {verdict: "deny", why: "niwa authority check: close-issue not held", source: "grant"},
    teardown: {verdict: "confirm", why: "no rule; defaultMode default", source: "workspace"},
    release: {verdict: "confirm", why: "no rule; defaultMode default", source: "workspace"}}}' <<<"$BOUND")
fresh "$HELD_MERGE"
: > "$SHIRABE_LOG"; checkp "$BOUND" "reserved-step merge acme/widgets#12"
eq "bound, the grant holds merge: refused as the session's own step" "0 own-step" "$RC $(w | cut -d' ' -f1)"
grep -q "refused: merge acme/widgets#12 is this session's own step: its grant holds it (merge-pr)" "$T/err" \
    && ok "  ... with a reason naming merge-pr" || bad "  ... with a reason naming merge-pr" "$(cat "$T/err")"
eq "  ... nothing raised, no report item, no stored need" "0 [] absent" \
    "$(raised) $(items) $(koto context get "$S" coord/need.json >/dev/null 2>&1 && echo stored || echo absent)"
# A blocked report resolved within the grant (classify_report's own_grant)
# comes here straight from classify_report, naming its step there: the need
# is read from that evidence, never from an older visit to surface, and the
# fresh read decides it.
# checkc <need>: a session entered from classify_report with that need.
checkc() {
    N=$((N + 1))
    S="coordinate-roadmap-feat-n$N-20260926T080000Z"
    log_new "$S" "$(roadmap_vars feat)"
    printf '%s' "$BOUND" | koto context add "$S" coord/posture.json
    log_to "$S" start surface
    log_evidence "$S" surface '{"surfaced":"blocker","need":"credential STALE"}'
    log_to "$S" surface classify_report
    log_evidence "$S" classify_report "$(jq -nc --arg n "$1" '{classification: "blocked", resolve: "own_grant", need: $n}')"
    log_to "$S" classify_report surface_check
    OUT=$(bash "$HERE/need-check.sh" --session "$S" 2>"$T/err"); RC=$?
}
: > "$SHIRABE_LOG"; checkc "reserved-step merge acme/widgets#12"
eq "own_grant: the step classify_report named, held by the grant, is the session's own" "0 own-step" "$RC $(w | cut -d' ' -f1)"
eq "  ... nothing raised, no stored need" "0 absent" \
    "$(raised) $(koto context get "$S" coord/need.json >/dev/null 2>&1 && echo stored || echo absent)"
: > "$SHIRABE_LOG"; checkc "reserved-step close acme/widgets#34"
eq "own_grant: a step the grant doesn't hold is routed to the dispatcher, not taken" "0 close acme/widgets#34, for dispatcher ws+lead-coord" "$RC $(cell)"
: > "$SHIRABE_LOG"; checkp "$BOUND" "reserved-step close acme/widgets#34"
eq "bound, the grant doesn't hold close: to the dispatcher" "0 close acme/widgets#34, for dispatcher ws+lead-coord" "$RC $(cell)"
eq "  ... and a report item for the dispatcher it was routed to, nothing raised" '0 [{"kind":"need","step":"close","target":"acme/widgets#34","message":"close acme/widgets#34, for dispatcher ws+lead-coord; held by the grant: niwa authority check: close-issue not held","for":"dispatcher ws+lead-coord"}]' \
    "$(raised) $(items | jq -c 'map(del(.at))')"
# A permit that isn't the grant's (a settings allow) doesn't make the step held.
fresh "$(jq -c '.steps.merge.source = "workspace"' <<<"$HELD_MERGE")"
checkp "$BOUND" "reserved-step merge #12"
eq "bound, merge permitted by settings alone: not held, to the dispatcher" "0 merge #12, for dispatcher ws+lead-coord" "$RC $(cell)"
# The fresh read is what counts: a baseline that said bound is overruled by
# a fresh read that says not held. The baseline routes and never refuses: a
# narrowing since its read isn't in it, so a merge goes to the dispatcher
# rather than being refused and lost.
unset FRESH_DETAIL
: > "$SHIRABE_LOG"; checkp "$HELD_MERGE" "reserved-step merge #12"
eq "the fresh read failed: the baseline's bound read doesn't refuse a merge, it routes it" \
    "0 accepted reserved-step|merge #12, for dispatcher ws+lead-coord" "$RC $(w)|$(cell)"
eq "  ... with a report item for the dispatcher, nothing raised" "0 dispatcher ws+lead-coord" "$(raised) $(items | jq -r '.[0].for')"
grep -q "fresh posture read failed or timed out" "$T/err" && ok "  ... saying the fresh read failed" || bad "  ... saying the fresh read failed" "$(cat "$T/err")"
fresh "$(jq -c '.steps.merge.verdict = "deny"' <<<"$HELD_MERGE")"
checkp "$HELD_MERGE" "reserved-step merge #12"
eq "a fresh read that no longer holds the merge beats the baseline's" "0 merge #12, for dispatcher ws+lead-coord" "$RC $(cell)"
fresh "$HELD_MERGE"; export FRESH_SLEEP=3 NEED_POSTURE_SECONDS=1
checkp "$BOUND" "reserved-step merge #12"
eq "a fresh read past its time bound: the baseline's latest read routes it" "0 merge #12, for dispatcher ws+lead-coord" "$RC $(cell)"
unset FRESH_SLEEP NEED_POSTURE_SECONDS FRESH_DETAIL
checkp - "reserved-step merge #12"
eq "neither read: nothing is refused on it" "0 merge #12, reserved for a person (no authority baseline is recorded yet)" "$RC $(cell)"
# A held step only counts under a bound answer.
fresh "$(jq -c '.grant_check = {lookup: "skipped", why: "CLAUDE_CODE_SESSION_ID is not set"}' <<<"$HELD_MERGE")"
checkp - "reserved-step merge #12"
eq "a grant permit under a skipped lookup is not a held step" "0 merge #12, reserved for a person (the grant lookup was skipped)" "$RC $(cell)"
unset FRESH_DETAIL

echo "== a step the session doesn't hold goes to its escalation target =="
: > "$SHIRABE_LOG"; checkp "$BOUND" "reserved-step teardown #40"
eq "bound: a teardown the session doesn't hold goes to the dispatcher" "0 teardown #40, for dispatcher ws+lead-coord" "$RC $(cell)"
eq "  ... nothing raised, and a report item names it" '0 teardown #40 teardown #40, for dispatcher ws+lead-coord' \
    "$(raised) $(items | jq -r '.[0] | "\(.step) \(.target) \(.message)"')"
checkr "$BOUND" "director at director-a" "reserved-step merge acme/widgets#12"
eq "bound, a reports-to row: the item is for the dispatcher the need was routed to, not the row's seat" \
    "merge acme/widgets#12, for dispatcher ws+lead-coord|dispatcher ws+lead-coord" \
    "$(cell)|$(items | jq -r '.[0].for')"
checkp "$(jq -c '.grant_check.parent = {"dispatch_id": "x"}' <<<"$BOUND")" "reserved-step close #34"
eq "bound, the dispatcher's instance unknown: the item is for the dispatcher" "the dispatcher" "$(items | jq -r '.[0].for')"
: > "$SHIRABE_LOG"; checkp "$ROOT" "reserved-step merge #12"
eq "nothing dispatched this manager: the merge goes to the person who started it" "0 merge #12, for the person who started this run" "$RC $(cell)"
eq "  ... raised for that person, and in the report to them" "1 coord-sid/000000000007 the person who started this run" \
    "$(raised) $(q_of) $(items | jq -r '.[0].for')"
checkr "$ROOT" "director at director-a" "reserved-step teardown #12"
eq "root: a teardown goes to the person who started it, not reserved" "teardown #12, for the person who started this run" "$(cell)"
checkp "$ROOT" "reserved-step host /srv/ws/instance-3"
eq "root: a host change stays reserved for a person" "host /srv/ws/instance-3, reserved for a person" "$(cell)"

echo "== a need whose condition is met is dropped =="
export SHIRABE_MET=1
: > "$SHIRABE_LOG"; checkp "$BOUND" "reserved-step merge acme/widgets#12"
eq "a routed need found met: accepted, dropped, nothing routed" '0 accepted reserved-step condition met: acme/widgets#12 is merged []' \
    "$RC $(w) $(koto context get "$S" coord/need.json | jq -r '.dropped // "none"') $(items)"
grep -q "^question recheck --need reserved-step merge acme/widgets#12$" "$SHIRABE_LOG" \
    && ok "  ... checked with shirabe question recheck --need" || bad "  ... checked with recheck" "$(cat "$SHIRABE_LOG")"
: > "$SHIRABE_LOG"; checkp "$ROOT" "reserved-step merge acme/widgets#12"
eq "a person's need found met when it would be raised: dropped, not raised" "condition met: acme/widgets#12 is merged 0 []" \
    "$(koto context get "$S" coord/need.json | jq -r '.dropped // "none"') $(raised) $(items)"
checkr "$SKIPPED" "director at director-a" "reserved-step merge acme/widgets#12"
eq "a reports-to need found met: dropped too" "condition met: acme/widgets#12 is merged" "$(koto context get "$S" coord/need.json | jq -r '.dropped // "none"')"
# What a check found is its tool's words: the stored reason is capped at 200
# characters and carries no control or format character, on the raised path
# (need-raise.sh's `met`, passed on as it is) and the routed one alike.
export SHIRABE_SAID="$(printf 'line one\nline two \033[31mred\342\200\256 ')$(printf '%0400d' 0)"
DROP_OK='.dropped | startswith("condition met: line one line two ") and length <= 200 and (test("[\\p{Cc}\\p{Cf}]") | not)'
checkp "$ROOT" "reserved-step merge acme/widgets#12"
koto context get "$S" coord/need.json | jq -e "$DROP_OK" > /dev/null \
    && ok "a raised need's dropped reason: one line, no control or format character, at most 200 characters" \
    || bad "a raised need's dropped reason: one line, no control or format character, at most 200 characters" "$(koto context get "$S" coord/need.json)"
grep "dropped:" "$T/err" | LC_ALL=C grep -q "$(printf '\033')" \
    && bad "  ... and the message on stderr carries no escape" "$(cat "$T/err")" || ok "  ... and the message on stderr carries no escape"
checkp "$BOUND" "reserved-step merge acme/widgets#12"
koto context get "$S" coord/need.json | jq -e "$DROP_OK" > /dev/null \
    && ok "a routed need's dropped reason: at most 200 characters too" \
    || bad "a routed need's dropped reason: at most 200 characters too" "$(koto context get "$S" coord/need.json)"
unset SHIRABE_MET SHIRABE_SAID
: > "$SHIRABE_LOG"; checkp "$BOUND" "reserved-step merge acme/widgets#12"
eq "a routed need whose condition still holds is routed" "none merge acme/widgets#12, for dispatcher ws+lead-coord" \
    "$(koto context get "$S" coord/need.json | jq -r '.dropped // "none"') $(cell)"

echo "== comment links in the run's scope =="
GADGETS=$(jq -nc '[{unit: "Feature 2", entry_point: "/shirabe:deliver", mode: "--auto", phase: "executing", dispatch_status: "dispatched",
    return_path: "message", worker: "gadgets-w", repo: "acme/gadgets", branch: "feat/x", verified_head: "", dispatched: "2026-09-26",
    pull_request: "[#5](https://github.com/acme/gadgets/pull/5)"}]')
checkr - - "reserved-step teardown https://github.com/acme/widgets/pull/12#issuecomment-9001"
eq "a comment on a pull request in the host repository is accepted" "0 accepted reserved-step" "$RC $(w)"
checkr - - "reserved-step teardown https://github.com/acme/gadgets/issues/7#issuecomment-42" "$GADGETS"
eq "a comment on an issue in a repository a holding names is accepted" "0 accepted reserved-step" "$RC $(w)"
eq "  ... worded as it was given" "teardown https://github.com/acme/gadgets/issues/7#issuecomment-42, reserved for a person" "$(cell)"
checkr - - "reserved-step teardown https://github.com/elsewhere/tools/pull/3#issuecomment-1" "$GADGETS"
eq "a comment in a repository outside the scope is refused" "0 refused" "$RC $(w | cut -d' ' -f1)"
grep -q "neither the run's host nor the repository of any holding" "$T/err" && ok "  ... saying it is outside the scope" || bad "  ... saying why" "$(cat "$T/err")"
checkr - - "reserved-step teardown https://github.com/acme/gadgets/issues/7#issuecomment-42"
eq "a comment in a repository no holding names any more is refused" "0 refused" "$RC $(w | cut -d' ' -f1)"
for bad in "reserved-step merge https://github.com/acme/widgets/pull/12#issuecomment-9001" \
    "reserved-step teardown https://github.com/acme/widgets/pull/12#issuecomment-" \
    "reserved-step teardown https://github.com/acme/widgets/pull/12#discussion_r1" \
    "reserved-step teardown https://github.com/../x/pull/12#issuecomment-1"; do
    check "$bad"
    eq "refused: [$bad]" "refused" "$(w | cut -d' ' -f1)"
done
# No route is read from a token or an account name: the scripts never name one.
if grep -nE 'GH_TOKEN|GITHUB_TOKEN|gh auth|api user|\.login|whoami' "$HERE/need-check.sh" "$HERE/need-lib.sh" "$HERE/report-item.sh" > "$T/tok"; then
    bad "no script on the route reads a token or an account name" "$(cat "$T/tok")"
else
    ok "no script on the route reads a token or an account name"
fi

echo "== a held teardown is read fresh for the worker it tears down =="
# The fresh read is asked about the worker the sealed teardown verdict names
# (posture-read.sh --teardown-of), so the own-worker rule decides a teardown
# whether or not an earlier read already showed it. NOT_HELD is a bound fresh
# read that holds no teardown; HELD_TD the same read for the named worker.
NOT_HELD=$(jq -c '. + {steps: {teardown: {verdict: "confirm", why: "no rule; defaultMode default", source: "workspace"}}}' <<<"$BOUND")
HELD_TD=$(jq -c '.steps.teardown = {verdict: "permit", why: "the own-worker teardown rule: this session dispatched d-77 and its handoff is written", source: "grant"}' <<<"$NOT_HELD")
printf '%s' "$HELD_TD" > "$T/held-td.json"
VERDICT_OK='topic feat-2
instance ws+feat-2-1a2b3c4d /srv/ws/ws+feat-2-1a2b3c4d
job 0a1b2c3d worker-d-session
transcript /srv/claude/projects/p/worker-d-session.jsonl
pr acme/widgets#12 1111111111111111111111111111111111111111
handoff https://github.com/acme/widgets/pull/12#issuecomment-9001
dispatch d-77
inventory sealed:3:2222222222222222222222222222222222222222222222222222222222222222
keyseal keyseal:4:3333333333333333333333333333333333333333333333333333333333333333'
# tdcheck <need>: a bound teardown need with the fresh reads above.
tdcheck() {
    fresh "$NOT_HELD"; export TEARDOWN_DETAIL="$T/held-td.json"
    : > "$SHIRABE_LOG"; : > "$POSTURE_LOG"
    checkp "$BOUND" "$1"
}
asked_for() { grep -c -- "--teardown-of $1" "$POSTURE_LOG" | tr -d ' '; }
export HANDOFF_VERDICT="$VERDICT_OK"
for link in "https://github.com/acme/widgets/pull/12#issuecomment-9001" "https://github.com/acme/widgets/pull/12" \
    "acme/widgets#12" "#12"; do
    tdcheck "reserved-step teardown $link"
    eq "bound, the verdict's own worker ($link): refused as the session's own step" "0 own-step" "$RC $(w | cut -d' ' -f1)"
    grep -q "refused: teardown $link is this session's own step: its grant holds it (the own-worker teardown rule)" "$T/err" \
        && ok "  ... with a reason naming the own-worker teardown rule" || bad "  ... with a reason naming the own-worker teardown rule" "$(cat "$T/err")"
    eq "  ... the fresh read was asked about worker d-77" 1 "$(asked_for d-77)"
    eq "  ... nothing raised, no report item" "0 []" "$(raised) $(items)"
done
# #n names a pull request in the host repository, read from the run's
# variables under the same budget as every other read: a read that runs long
# is cut, and the teardown is routed, never refused on it.
cat > "$T/coordlog-slow" <<'EOS'
#!/usr/bin/env bash
sleep 20
printf '%s\n' '{"HOST_REPO":"acme/widgets"}'
EOS
chmod +x "$T/coordlog-slow"
export NEED_CHECK_COORD_LOG="$T/coordlog-slow" NEED_CHECK_BUDGET_SECONDS=8 NEED_RECHECK_SECONDS=2
t0=$(date +%s); tdcheck "reserved-step teardown #12"
el=$(( $(date +%s) - t0 ))
[ "$el" -le 10 ] && ok "a host-repository read that runs long is cut to the budget: ${el}s" \
    || bad "a host-repository read that runs long is cut to the budget" "took ${el}s"
eq "  ... and the teardown is routed, not refused" "0 teardown #12, for dispatcher ws+lead-coord" "$RC $(cell)"
unset NEED_CHECK_COORD_LOG NEED_CHECK_BUDGET_SECONDS NEED_RECHECK_SECONDS
tdcheck "reserved-step teardown https://github.com/acme/widgets/pull/99"
eq "bound, a link the verdict doesn't name: routed to the dispatcher, not refused" \
    "0 teardown https://github.com/acme/widgets/pull/99, for dispatcher ws+lead-coord" "$RC $(cell)"
eq "  ... and the fresh read wasn't asked about any worker" 0 "$(grep -c -- --teardown-of "$POSTURE_LOG" | tr -d ' ')"
tdcheck "reserved-step teardown https://github.com/acme/widgets/issues/12#issuecomment-9001"
eq "bound, a comment the verdict doesn't name: routed" "0 accepted reserved-step" "$RC $(w)"
tdcheck "reserved-step teardown other/repo#12"
eq "bound, the same number in another repository: routed" "0 accepted reserved-step" "$RC $(w)"
export HANDOFF_VERDICT="${VERDICT_OK/dispatch d-77/dispatch -}"
tdcheck "reserved-step teardown acme/widgets#12"
eq "a verdict whose worker has no dispatch id: routed, no worker asked about" "0 accepted reserved-step 0" "$RC $(w) $(grep -c -- --teardown-of "$POSTURE_LOG" | tr -d ' ')"
export HANDOFF_VERDICT="${VERDICT_OK/dispatch d-77/dispatch invalid}"
tdcheck "reserved-step teardown acme/widgets#12"
eq "a verdict whose dispatch id was invalid: routed, no worker asked about" "0 accepted reserved-step 0" "$RC $(w) $(grep -c -- --teardown-of "$POSTURE_LOG" | tr -d ' ')"
export HANDOFF_VERDICT="${VERDICT_OK/dispatch d-77/dispatch \$(rm)}"
tdcheck "reserved-step teardown acme/widgets#12"
eq "a verdict whose dispatch id isn't one: routed, no worker asked about" "0 accepted reserved-step 0" "$RC $(w) $(grep -c -- --teardown-of "$POSTURE_LOG" | tr -d ' ')"
export HANDOFF_VERDICT="$VERDICT_OK" HANDOFF_RC=1
tdcheck "reserved-step teardown acme/widgets#12"
eq "a verdict that is a refusal: routed" "0 teardown acme/widgets#12, for dispatcher ws+lead-coord" "$RC $(cell)"
unset HANDOFF_VERDICT HANDOFF_RC
tdcheck "reserved-step teardown acme/widgets#12"
eq "no verdict sealed: routed" "0 teardown acme/widgets#12, for dispatcher ws+lead-coord" "$RC $(cell)"
export HANDOFF_VERDICT="$VERDICT_OK" HANDOFF_SLEEP=4 NEED_TEARDOWN_SECONDS=1
tdcheck "reserved-step teardown acme/widgets#12"
eq "a verdict read past its time bound: routed" "0 teardown acme/widgets#12, for dispatcher ws+lead-coord" "$RC $(cell)"
unset HANDOFF_SLEEP NEED_TEARDOWN_SECONDS
: > "$POSTURE_LOG.handoff"; tdcheck "reserved-step merge acme/widgets#12"
eq "a merge need reads no teardown verdict" "0" "$(wc -l < "$POSTURE_LOG.handoff" | tr -d ' ')"
# Not bound: the own-worker rule doesn't apply, so the read for the worker
# holds nothing and the teardown is today's.
printf '%s' '{"grant_check":{"lookup":"skipped","why":"no niwa on PATH or in NIWA_BIN","niwa":"absent"},"steps":{"teardown":{"verdict":"confirm","why":"no rule; defaultMode default","source":"workspace"}}}' > "$T/absent-td.json"
fresh "$(cat "$T/absent-td.json")"; export TEARDOWN_DETAIL="$T/absent-td.json"
: > "$SHIRABE_LOG"; checkr - - "reserved-step teardown acme/widgets#12"
eq "niwa absent, the verdict's own worker: a person's, as before" "0 teardown acme/widgets#12, reserved for a person" "$RC $(cell)"
eq "  ... the stored need byte for byte" '{"kind":"reserved-step","argument":"teardown acme/widgets#12","cell":"teardown acme/widgets#12, reserved for a person","question":"coord-sid/000000000007"}' "$(koto context get "$S" coord/need.json)"
unset HANDOFF_VERDICT TEARDOWN_DETAIL FRESH_DETAIL

echo "== the checks share one time budget inside koto's action limit =="
# koto runs need-check.sh as surface_check's default action, under its
# 30-second limit for an ordinary action; the budget has to sit under it.
B=$(sed -n 's/.*NEED_CHECK_BUDGET_SECONDS:-\([0-9][0-9]*\).*/\1/p' "$HERE/need-check.sh" | head -1)
[ -n "$B" ] && [ "$B" -lt 30 ] && ok "the default budget ($B s) is under koto's 30-second action limit" \
    || bad "the default budget is under koto's 30-second action limit" "[$B]"
# A fresh read that would run long is cut so the recheck still runs and the
# whole check ends inside the budget.
fresh "$NOT_HELD"; export FRESH_SLEEP=20 NEED_CHECK_BUDGET_SECONDS=8 NEED_RECHECK_SECONDS=2 SHIRABE_MET=1
: > "$SHIRABE_LOG"; t0=$(date +%s)
checkp "$BOUND" "reserved-step close acme/widgets#34"
el=$(( $(date +%s) - t0 ))
[ "$el" -le 10 ] && ok "a slow fresh read is cut to the budget: done in ${el}s" || bad "a slow fresh read is cut to the budget" "took ${el}s"
eq "  ... and the recheck still ran, dropping the met need" "condition met: acme/widgets#12 is merged" \
    "$(koto context get "$S" coord/need.json | jq -r '.dropped // "none"')"
unset FRESH_SLEEP SHIRABE_MET
export HANDOFF_VERDICT="$VERDICT_OK" HANDOFF_SLEEP=20 FRESH_SLEEP=20 NEED_CHECK_BUDGET_SECONDS=8 NEED_RECHECK_SECONDS=2
t0=$(date +%s); checkp "$BOUND" "reserved-step teardown acme/widgets#12"
el=$(( $(date +%s) - t0 ))
[ "$el" -le 10 ] && ok "a slow verdict read and a slow fresh read together stay in the budget: ${el}s" \
    || bad "a slow verdict read and a slow fresh read stay in the budget" "took ${el}s"
eq "  ... and the teardown is routed, not refused" "0 teardown acme/widgets#12, for dispatcher ws+lead-coord" "$RC $(cell)"
unset HANDOFF_VERDICT HANDOFF_SLEEP FRESH_SLEEP NEED_CHECK_BUDGET_SECONDS NEED_RECHECK_SECONDS FRESH_DETAIL

echo "== a lease force push is the session's own step =="
for link in "https://github.com/acme/widgets/pull/12" "acme/widgets#12" "#12"; do
    : > "$SHIRABE_LOG"; checkp "$BOUND" "reserved-step force-push $link"
    eq "a force push need ($link) is refused as the session's own step" "0 own-step" "$RC $(w | cut -d' ' -f1)"
    grep -q "refused: force-push $link is this session's own step" "$T/err" \
        && ok "  ... as the session's own step" || bad "  ... as the session's own step" "$(cat "$T/err")"
    grep -q -- "--message-file <a file holding the hook's message, written with the Write tool>" "$T/err" \
        && ok "  ... passing the hook's message as a file, never as a shell argument" \
        || bad "  ... passing the hook's message as a file, never as a shell argument" "$(cat "$T/err")"
    grep -q "a branch this session created and pushed, in the pull request's own repository, not protected, with --force-with-lease naming the commit this session last pushed" "$T/err" \
        && ok "  ... naming the force push the session takes" || bad "  ... naming the force push the session takes" "$(cat "$T/err")"
    grep -q "report-item.sh add --kind hook-stop --step force-push" "$T/err" \
        && ok "  ... naming the report item a hook stop becomes" || bad "  ... naming the report item a hook stop becomes" "$(cat "$T/err")"
    eq "  ... nothing raised, no report item, no stored need" "0 [] absent" \
        "$(raised) $(items) $(koto context get "$S" coord/need.json >/dev/null 2>&1 && echo stored || echo absent)"
done
: > "$SHIRABE_LOG"; checkp - "reserved-step force-push #12"
eq "niwa absent: a force push need is the session's own step too, never a person's" "0 own-step 0" "$RC $(w | cut -d' ' -f1) $(raised)"
for bad in "reserved-step force-push https://github.com/acme/widgets/issues/12" "reserved-step force-push main" \
    "reserved-step force-push https://github.com/acme/widgets/pull/12#issuecomment-1"; do
    check "$bad"
    eq "refused as malformed: [$bad]" "refused" "$(w | cut -d' ' -f1)"
    grep -q "force-push names a pull request" "$T/err" && ok "  ... saying it names a pull request" || bad "  ... saying it names a pull request" "$(cat "$T/err")"
done

echo "== niwa absent: as before, byte for byte =="
fresh '{"grant_check":{"lookup":"skipped","why":"no niwa on PATH or in NIWA_BIN","niwa":"absent"},"steps":{"merge":{"verdict":"confirm","why":"no rule; defaultMode default","source":"workspace"}}}'
: > "$SHIRABE_LOG"; checkr - - "reserved-step close #34"
eq "niwa absent, no reports-to row: the stored need is today's" \
    '{"kind":"reserved-step","argument":"close #34","cell":"close #34, reserved for a person","question":"coord-sid/000000000007"}' \
    "$(koto context get "$S" coord/need.json)"
eq "  ... and no report item" "[]" "$(items)"
checkr - "director at director-a" "reserved-step merge acme/widgets#12"
eq "niwa absent, a reports-to row: the stored need is today's" \
    '{"kind":"reserved-step","argument":"merge acme/widgets#12","cell":"merge acme/widgets#12, for director (reports-to)","routed_by":"reports-to"}' \
    "$(koto context get "$S" coord/need.json)"
checkr - "director at director-a" "reserved-step teardown #12"
eq "niwa absent: a teardown stays a person's" "teardown #12, reserved for a person []" "$(cell) $(items)"
eq "  ... the stored need byte for byte" '{"kind":"reserved-step","argument":"teardown #12","cell":"teardown #12, reserved for a person","question":"coord-sid/000000000007"}' "$(koto context get "$S" coord/need.json)"
unset FRESH_DETAIL

echo "== the fresh read is recorded, and a failed one routes from the latest read =="
# These sessions hold a record, so authority-refresh.sh can write the run's
# entries. newb [<reports-to value>]: a found session with its record;
# runb <need>: its latest surface evidence names the need, then the check.
newb() {
    N=$((N + 1))
    S="coordinate-roadmap-feat-n$N-20260926T080000Z"
    found_session "$S" "$(roadmap_vars feat)"
    if [ -z "${1:-}" ]; then
        seed_session "$S" "$(record_json roadmap feat)"
    else
        seed_session "$S" "$(record_json roadmap feat | jq -c --arg v "$1" '.run = [{key: "reports-to", value: $v, set_by: "alice", set: "2026-09-26T08:00Z"}]')"
    fi
}
runb() {
    log_to "$S" reconcile surface
    log_evidence "$S" surface "$(jq -nc --arg n "$1" '{surfaced: "blocker", need: $n}')"
    log_to "$S" surface surface_check
    OUT=$(bash "$HERE/need-check.sh" --session "$S" 2>"$T/err"); RC=$?
}
# baseline_from <detail json>: the baseline written by the real writer, from a
# read already made.
baseline_from() {
    printf '%s' "$1" > "$T/seed-read.json"
    bash "$HERE/authority-refresh.sh" --session "$S" --from-detail "$T/seed-read.json" > /dev/null 2>&1
}
entries() { koto context get "$S" record/authority.jsonl 2>/dev/null; }
nentries() { entries | grep -c . | tr -d ' '; }

# The fresh read here is the real posture-read.sh over a niwa double that
# counts its calls: a session bound with close-issue (niwa's since on it) and
# merge-pr at level autonomous.
GW="$T/gate-ws"; GI="$GW/inst"; ND="$T/niwa-double"
mkdir -p "$GW/.niwa" "$GI/.niwa" "$GI/.claude" "$ND"
: > "$GW/.niwa/workspace.toml"; printf '{}' > "$GI/.niwa/instance.json"
cat > "$ND/niwa" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$ND/calls"
cat "$ND/answer.json"
EOF
jq -nc '{schema: "niwa.authority.check/v1", state: "bound", binding: "mapping", dispatch_id: "dispatch-under-test",
         parent: {dispatch_id: "dispatch-of-lead", instance: "ws+lead-coord"},
         grant: [{authority: "merge-pr", sources: ["dispatch"], since: "2026-09-26T05:00:00Z"},
                 {authority: "close-issue", sources: ["dispatch"], since: "2026-09-26T06:30:00Z"}],
         level: "autonomous", points: [("merge-pr", "close-issue", "cut-release") | {point: ., decider: "session", author_exclusion: "off"}]}' \
    > "$ND/answer.json"
cat > "$T/real-posture" <<EOF
#!/usr/bin/env bash
CLAUDE_CODE_SESSION_ID=session-under-test PATH="$ND:\$PATH" exec bash "$HERE/posture-read.sh" --instance-root "$GI" --workspace-root "$GW" "\$@"
EOF
chmod +x "$ND/niwa" "$T/real-posture"
calls() { [ -f "$ND/calls" ] && grep -c '^authority check' "$ND/calls" | tr -d ' ' || echo 0; }

newb
baseline_from "$(jq -nc '{grant_check: {lookup: "answered", state: "bound", level: "autonomous",
    held: [{authority: "merge-pr", since: "2026-09-26T05:00:00Z"}], parent: {instance: "ws+lead-coord"}}}')"
B0=$(nentries)
rm -f "$ND/calls"
NEED_CHECK_POSTURE_READ="$T/real-posture" runb "reserved-step close acme/widgets#34"
eq "a reserved close the fresh read holds: the session's own step" "0 own-step" "$RC $(w | cut -d' ' -f1)"
echo "recorded fresh read:"; entries | tail -n +$((B0 + 1)) | sed 's/^/    /'
eq "  ... the read is recorded: close-issue gained, with niwa's since" "gained close-issue 2026-09-26T06:30:00Z" \
    "$(entries | tail -n +$((B0 + 1)) | jq -r '"\(.kind) \(.authority) \(.since)"')"
eq "  ... and the baseline accepts it" "merge-pr,close-issue answered" \
    "$(koto context get "$S" coord/authority_read.json | jq -r '"\([.accepted.held[].authority] | join(",")) \(.latest.lookup)"')"
echo "niwa authority check calls for the step: $(calls)"
eq "  ... one niwa authority check for the whole step" 1 "$(calls)"
B1=$(nentries); rm -f "$ND/calls"
NEED_CHECK_POSTURE_READ="$T/real-posture" runb "reserved-step close acme/widgets#34"
eq "the same read again: recorded, no entry appended, one niwa call" "own-step $B1 1" "$(w | cut -d' ' -f1) $(nentries) $(calls)"

# The fresh read fails (the stand-in with no FRESH_DETAIL): the baseline's
# latest read routes the step, and the start read in coord/posture.json, not
# bound, is never read.
unset FRESH_DETAIL
newb
printf '%s' "$ROOT" | koto context add "$S" coord/posture.json
baseline_from "$BOUND"
: > "$SHIRABE_LOG"; runb "reserved-step merge acme/widgets#12"
echo "bound cell: $(cell)"
eq "the fresh read failed, latest bound: the merge goes to the accepted read's dispatcher" \
    "0 merge acme/widgets#12, for dispatcher ws+lead-coord" "$RC $(cell)"
eq "  ... nothing raised, a report item for that dispatcher" "0 dispatcher ws+lead-coord" "$(raised) $(items | jq -r '.[0].for')"
eq "  ... and the failed read is recorded as unreadable, the accepted read kept" "unreadable failed bound" \
    "$(entries | tail -n 1 | jq -r .kind) $(koto context get "$S" coord/authority_read.json | jq -r '"\(.latest.lookup) \(.accepted.state)"')"
grep -q "routing from the latest read in coord/authority_read.json" "$T/err" \
    && ok "  ... saying it routes from the baseline" || bad "  ... saying it routes from the baseline" "$(cat "$T/err")"
# The next step's fresh read fails too: the latest read is now the failed one.
runb "reserved-step merge acme/widgets#13"
echo "failed cell (no reports-to row): $(cell)"
eq "latest failed, no reports-to row: a person's, saying the lookup failed" \
    "0 merge acme/widgets#13, reserved for a person (the grant lookup failed)" "$RC $(cell)"
newb "director at director-a"
baseline_from '{"grant_check":{"lookup":"failed","why":"niwa authority check exited non-zero or ran past its bound"}}'
runb "reserved-step release #40"
echo "failed cell (a reports-to row): $(cell)"
eq "latest failed, a reports-to row: the release goes to the name it holds" "0 release #40, for director (reports-to)" "$RC $(cell)"
eq "  ... the stored need saying the lookup failed" "the grant lookup failed" "$(koto context get "$S" coord/need.json | jq -r .cause)"
newb "director at director-a"
baseline_from '{"grant_check":{"lookup":"skipped","why":"CLAUDE_CODE_SESSION_ID is not set"}}'
runb "reserved-step teardown #12"
eq "latest skipped, a reports-to row: a teardown stays a person's" "teardown #12, reserved for a person" "$(cell)"
newb
baseline_from "$ROOT"
: > "$SHIRABE_LOG"; runb "reserved-step close #34"
echo "not-bound cell: $(cell)"
eq "latest answered, not bound: a root coordinator's, for the person who started it" \
    "0 close #34, for the person who started this run" "$RC $(cell)"
eq "  ... raised for that person" "1" "$(raised)"
newb
baseline_from '{"grant_check":{"lookup":"answered","state":"record-unusable","grant":[]}}'
runb "reserved-step merge #12"
eq "latest answered, an unusable record: a person's" "merge #12, reserved for a person" "$(cell)"
newb "director at director-a"
printf '%s' "$BOUND" | koto context add "$S" coord/posture.json
runb "reserved-step merge #12"
echo "missing-baseline cell: $(cell)"
eq "no baseline, though the start read was bound: a person's, naming the missing baseline" \
    "0 merge #12, reserved for a person (no authority baseline is recorded yet)" "$RC $(cell)"
for need in "reserved-step teardown #12|teardown #12, reserved for a person" \
    "reserved-step transition coordinate-manager-a-20260926T080000Z verification|transition coordinate-manager-a-20260926T080000Z past verification, reserved for a person" \
    "reserved-step host /srv/ws/instance-3|host /srv/ws/instance-3, reserved for a person"; do
    newb "director at director-a"; runb "${need%%|*}"
    eq "no baseline: ${need%%|*} stays a person's, as today" "${need#*|}" "$(cell)"
done
newb
baseline_from "$BOUND"
runb "reserved-step host /srv/ws/instance-3"
eq "latest bound: a host change stays a person's" "host /srv/ws/instance-3, reserved for a person" "$(cell)"

echo "== a step the gate table denies is a person's, naming the table =="
# The same real posture-read.sh over the niwa double, the answer now marking
# gate operations. gate <jq patch>: the answer with the patch applied.
cp "$ND/answer.json" "$ND/held.json"
gate() { jq -c "$1" "$ND/held.json" > "$ND/answer.json"; }
# op <authority> <operation> <refused>: a patch adding one listed operation.
op() {
    printf '(.points[] | select(.point == "%s") | .operations) += [{operation: "%s"%s}]' "$1" "$2" \
        "$([ "$3" = true ] && printf ', refused: true, source: "[gate.operations] %s", reason: "%s is mapped to deny"' "$2" "$2" || printf ', decider: "session"')"
}
rung() { newb; : > "$SHIRABE_LOG"; NEED_CHECK_POSTURE_READ="$T/real-posture" runb "$1"; }
I=https://github.com/acme/widgets/issues/34 P=https://github.com/acme/widgets/pull/12
WHY="gate table denies issue-close: [gate.operations] issue-close, issue-close is mapped to deny"
gate "$(op close-issue issue-close true) | $(op close-issue pr-close false)"
rung "reserved-step close $I"
eq "issue-close denied, pr-close not: an issue's close is a person's, naming the deny" \
    "0 accepted close $I, reserved for a person (held by the gate table: $WHY)" "$RC $(w | cut -d' ' -f1) $(cell)"
eq "  ... asked in the question queue, nothing sent to the dispatcher" "1 []" "$(raised) $(items)"
eq "  ... and the stored need carries the cause" "held by the gate table: $WHY" "$(koto context get "$S" coord/need.json | jq -r .cause)"
rung "reserved-step close $P"
eq "  ... while a pull request's close is the session's own" "0 own-step" "$RC $(w | cut -d' ' -f1)"
rung "reserved-step close acme/widgets#34"
eq "  ... and a close that doesn't say which it is gets refused" "0 refused" "$RC $(w | cut -d' ' -f1)"
grep -q "the gate table denies issue-close, and acme/widgets#34 doesn't say whether it is an issue or a pull request" "$T/err" \
    && ok "  ... asking for the full link" || bad "  ... asking for the full link" "$(cat "$T/err")"
gate "$(op close-issue issue-close false) | $(op close-issue pr-close true)"
rung "reserved-step close $P"
eq "pr-close denied, issue-close not: a pull request's close is a person's" \
    "0 close $P, reserved for a person (held by the gate table: gate table denies pr-close: [gate.operations] pr-close, pr-close is mapped to deny)" "$RC $(cell)"
rung "reserved-step close $I"
eq "  ... while an issue's close is the session's own" "0 own-step" "$RC $(w | cut -d' ' -f1)"
gate "$(op close-issue issue-close true) | $(op close-issue pr-close true)"
rung "reserved-step close #34"
[[ $(cell) == "close #34, reserved for a person (held by the gate table: gate table denies "* ]] \
    && ok "both closes denied: a person's, whatever the link" || bad "both closes denied: a person's, whatever the link" "$(cell)"
gate "$(op merge-pr pr-merge true)"
rung "reserved-step merge $P"
eq "pr-merge denied: the merge is a person's, naming the deny" \
    "0 merge $P, reserved for a person (held by the gate table: gate table denies pr-merge: [gate.operations] pr-merge, pr-merge is mapped to deny)" "$RC $(cell)"
gate '.gate_table = "unreadable"'
for need in "close $I" "merge $P" "release acme/widgets#40"; do
    rung "reserved-step $need"
    eq "an unreadable table: ${need%% *} is a person's, naming the table" \
        "0 $need, reserved for a person (held by the gate table: the gate table is unreadable; the gate refuses every operation)" "$RC $(cell)"
done
# Not the table's: the seat stays the dispatcher's, and the report item and
# the stored need say what held the step.
gate '.grant |= map(select(.authority != "close-issue"))'
rung "reserved-step close $I"
eq "the grant doesn't hold the close: still the dispatcher's, the cell as before" \
    "0 close $I, for dispatcher ws+lead-coord 0" "$RC $(cell) $(raised)"
eq "  ... the report item naming the grant" "close $I, for dispatcher ws+lead-coord; held by the grant: the grant holds merge-pr; needs close-issue" \
    "$(items | jq -r '.[0].message')"
cp "$ND/held.json" "$ND/answer.json"

echo "== a session with no parent, and a gate's refusal =="
# A bound answer with no parent: a step its grant doesn't hold goes to the
# person who started the run, raised, never to a dispatcher.
ALONE=$(jq -c 'del(.grant_check.parent)' <<<"$HELD_MERGE")
fresh "$ALONE"
: > "$SHIRABE_LOG"; checkp "$(jq -c '.grant_check | {grant_check: .}' <<<"$ALONE")" "reserved-step close acme/widgets#34"
eq "no parent: a step the grant doesn't hold goes to the person, raised" \
    "0 close acme/widgets#34, for the person who started this run 1" "$RC $(cell) $(raised)"
case "$(cell)" in *dispatcher*) bad "  ... never a dispatcher" "$(cell)" ;; *) ok "  ... never a dispatcher" ;; esac
unset FRESH_DETAIL
: > "$SHIRABE_LOG"; checkp "$(jq -c '.grant_check | {grant_check: .}' <<<"$ALONE")" "reserved-step close acme/widgets#34"
eq "  ... and the same from the baseline when the fresh read fails" \
    "0 close acme/widgets#34, for the person who started this run" "$RC $(cell)"
fresh "$ALONE"
: > "$SHIRABE_LOG"; checkp "$(jq -c '.grant_check | {grant_check: .}' <<<"$ALONE")" "reserved-step merge acme/widgets#12"
eq "  ... while a step its grant holds is still its own" "0 own-step" "$RC $(w | cut -d' ' -f1)"
# A merge a workspace gate refused is in the next report, never a need.
N=$((N + 1)); S="coordinate-roadmap-feat-n$N-20260926T080000Z"
log_new "$S" "$(roadmap_vars feat)"
printf '%s' "$BOUND" | as_base | koto context add "$S" coord/authority_read.json
printf 'gate-online: merges need the owner' > "$T/gmsg"
bash "$HERE/report-item.sh" add --session "$S" --kind gate-refusal --step merge --target acme/widgets#12 --message-file "$T/gmsg" --for "parent lead-coord" > /dev/null 2>&1
log_to "$S" start surface
log_evidence "$S" surface '{"surfaced":"blocker","need":"reserved-step merge acme/widgets#12"}'
log_to "$S" surface surface_check
: > "$SHIRABE_LOG"; OUT=$(bash "$HERE/need-check.sh" --session "$S" 2>"$T/err"); RC=$?
eq "a merge a gate refused is not raised as a need" "0 refused 0" "$RC $(w | cut -d' ' -f1) $(raised)"
grep -q "a workspace gate refused merge acme/widgets#12" <<<"$OUT$(cat "$T/err")" \
    && ok "  ... saying the refusal goes in the report" || bad "  ... saying the refusal goes in the report" "$OUT $(cat "$T/err")"
# However the target is written, in the need or in the item.
for form in https://github.com/acme/widgets/pull/12 '#12'; do
    log_to "$S" surface_check surface
    log_evidence "$S" surface "$(jq -nc --arg n "reserved-step merge $form" '{surfaced: "blocker", need: $n}')"
    log_to "$S" surface surface_check
    OUT=$(bash "$HERE/need-check.sh" --session "$S" 2>"$T/err"); RC=$?
    eq "  ... nor when the need writes it $form" "refused 0" "$(w | cut -d' ' -f1) $(raised)"
done
log_evidence "$S" surface '{"surfaced":"blocker","need":"reserved-step merge acme/widgets#13"}'
log_to "$S" surface_check surface; log_to "$S" surface surface_check
OUT=$(bash "$HERE/need-check.sh" --session "$S" 2>"$T/err"); RC=$?
eq "  ... while another merge is checked as before (here, held by the grant: the session's own)" "own-step" "$(w | cut -d' ' -f1)"
bash "$HERE/report-item.sh" add --session "$S" --kind gate-refusal --step merge --target https://github.com/acme/widgets/pull/13#issuecomment-9 --message-file "$T/gmsg" --for "parent lead-coord" > /dev/null 2>&1
OUT=$(bash "$HERE/need-check.sh" --session "$S" 2>"$T/err"); RC=$?
eq "  ... until its refusal is recorded too, here by a link to a comment" "refused 0" "$(w | cut -d' ' -f1) $(raised)"

tokens_ok need-check
done_tests need-check
