#!/usr/bin/env bash
# need-check_test.sh -- need-check.sh over prepared session logs: each need
# kind accepted and worded, every other need refused (a free-text decision
# above all), the need read only from the latest surface evidence, and the
# stored need checked against its seal.
#
# Usage: bash skills/coordinate/scripts/need-check_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }
. "$HERE/testdata/test-lib.sh"
CL="$HERE/coord-log.sh"
N=0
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

check "credential NPM_TOKEN"
eq "a credential is accepted" "0 accepted credential" "$RC $(w)"
eq "a credential's cell" "credential: NPM_TOKEN" "$(cell)"
eq "the stored need checks against its seal" "$(koto context get "$S" coord/need.json)" \
    "$(bash "$CL" check --session "$S" --state surface_check --sealed "$(printf '%s' "$OUT" | tr ' ' '\n' | sed -n 's/^keyseal:/sealed:/p')" --key coord/need.json)"
check "reserved-step release https://github.com/acme/widgets/issues/40"
eq "a reserved step on an issue link is accepted" "accepted reserved-step" "$(w)"
eq "a reserved step's cell" "release https://github.com/acme/widgets/issues/40, reserved for a person" "$(cell)"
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

# Who a reserved step goes to follows the coordinator's own grant answer, as
# posture-read.sh stored it. checkp <posture.json or -> <need>: check with it.
checkp() {
    N=$((N + 1))
    S="coordinate-roadmap-feat-n$N-20260926T080000Z"
    log_new "$S" "$(roadmap_vars feat)"
    [ "$1" = - ] || printf '%s' "$1" | koto context add "$S" coord/posture.json
    log_to "$S" start surface
    log_evidence "$S" surface "$(jq -nc --arg n "$2" '{surfaced: "blocker", need: $n}')"
    log_to "$S" surface surface_check
    OUT=$(bash "$HERE/need-check.sh" --session "$S" 2>"$T/err"); RC=$?
}
BOUND='{"grant_check":{"lookup":"answered","state":"bound","binding":"mapping","level":"autonomous","grant":["merge-pr"],"parent":{"dispatch_id":"x","instance":"ws+lead-coord"}}}'
checkp "$BOUND" "reserved-step close acme/widgets#34"
eq "bound, lacking close: accepted" "0 accepted reserved-step" "$RC $(w)"
eq "bound, lacking close: the need names the dispatcher's instance" "close acme/widgets#34, for dispatcher ws+lead-coord" "$(cell)"
case "$(cell)" in *"reserved for a person"*) bad "bound: never reserved for a person" "$(cell)" ;; *) ok "bound: never reserved for a person" ;; esac
checkp "$BOUND" "reserved-step release #40"
eq "bound: a release goes to the dispatcher too" "release #40, for dispatcher ws+lead-coord" "$(cell)"
checkp "$BOUND" "reserved-step teardown #40"
eq "bound: a teardown stays a person's" "teardown #40, reserved for a person" "$(cell)"
checkp "$(jq -c '.grant_check.parent = {"dispatch_id": "x"}' <<<"$BOUND")" "reserved-step merge #12"
eq "bound, the dispatcher's instance unknown: still the dispatcher's" "merge #12, for the dispatcher" "$(cell)"
checkp "$(jq -c '.grant_check.parent.instance = "../etc; rm"' <<<"$BOUND")" "reserved-step merge #12"
eq "bound, an instance name that isn't one: the dispatcher, unnamed" "merge #12, for the dispatcher" "$(cell)"
checkp '{"grant_check":{"lookup":"answered","state":"not-dispatched","reason":"no-mapping","grant":[]}}' "reserved-step close acme/widgets#34"
eq "root coordinator: a person's, as before" "close acme/widgets#34, reserved for a person" "$(cell)"
checkp '{"grant_check":{"lookup":"skipped","why":"no niwa on PATH or in NIWA_BIN"}}' "reserved-step close #34"
eq "no lookup: a person's, as before" "close #34, reserved for a person" "$(cell)"
checkp - "reserved-step close #34"
eq "no posture key: a person's, as before" "close #34, reserved for a person" "$(cell)"
checkp 'not json' "reserved-step close #34"
eq "an unreadable posture key: a person's, as before" "0 close #34, reserved for a person" "$RC $(cell)"

# When the grant lookup couldn't run, the record's Run reports-to row names
# whom the step goes to. checkr <posture.json or -> <reports-to value or -> <need>
checkr() {
    N=$((N + 1))
    S="coordinate-roadmap-feat-n$N-20260926T080000Z"
    found_session "$S" "$(roadmap_vars feat)"
    [ "$1" = - ] || printf '%s' "$1" | koto context add "$S" coord/posture.json
    if [ "$2" = - ]; then
        seed_session "$S" "$(record_json roadmap feat)"
    else
        seed_session "$S" "$(record_json roadmap feat | jq -c --arg v "$2" '.run = [{key: "reports-to", value: $v, set_by: "alice", set: "2026-09-26T08:00Z"}]')"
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
eq "no posture key, a reports-to row: the close goes there" "close #34, for director (reports-to)" "$(cell)"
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
checkr '{"grant_check":{"lookup":"answered","state":"not-dispatched","reason":"no-mapping","grant":[]}}' "director at director-a" "reserved-step merge #12"
eq "an answered not-dispatched lookup is a root coordinator: a person's" "merge #12, reserved for a person" "$(cell)"
checkr "$SKIPPED" "../x; rm at y" "reserved-step merge #12"
eq "a reports-to name that isn't one: a person's" "merge #12, reserved for a person (the grant lookup was skipped)" "$(cell)"

# A need a person is asked to act on goes into the question queue
# (need-raise.sh, through a shirabe stand-in that logs its arguments), and
# the stored need names the question; one routed to a dispatcher or by
# reports-to raises nothing.
cat > "$T/shirabe" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SHIRABE_LOG"
[ -z "${SHIRABE_FAIL:-}" ] || { echo '{"error":{"code":"refused","field":"in","message":"koto is down"}}'; exit 1; }
echo '{"identity":"coord-sid/000000000007"}'
EOS
chmod +x "$T/shirabe"
export SHIRABE_BIN="$T/shirabe" SHIRABE_LOG="$T/shirabe.log"
q_of() { koto context get "$S" coord/need.json | jq -r '.question // .unbacked // "none"'; }
: > "$SHIRABE_LOG"; check "credential NPM_TOKEN"
eq "a credential is raised as a need and the stored need names its question" "accepted credential coord-sid/000000000007" "$(w) $(q_of)"
grep -q -- "question raise --in $S --content .* --key need/credential-[0-9a-f]\{32\}$" "$SHIRABE_LOG" \
    && ok "  ... raised in the coordinator's session under the need's own key" || bad "  ... raised under the need's key" "$(cat "$SHIRABE_LOG")"
: > "$SHIRABE_LOG"; check "reserved-step teardown https://github.com/acme/widgets/pull/12"
eq "a teardown (the #2667 row) is raised as a need" "accepted reserved-step coord-sid/000000000007" "$(w) $(q_of)"
: > "$SHIRABE_LOG"; check "reserved-step transition coordinate-manager-a-20260926T080000Z"
eq "a forced --to on a run (#2633) is a reserved step, raised as a need" "accepted reserved-step coord-sid/000000000007" "$(w) $(q_of)"
eq "  ... worded for its row" "transition coordinate-manager-a-20260926T080000Z, reserved for a person" "$(cell)"
: > "$SHIRABE_LOG"; check "reserved-step host /Users/me/dev/ws/instance-3"
eq "a host change teardown refused (#2633) is a reserved step, raised as a need" "accepted reserved-step coord-sid/000000000007" "$(w) $(q_of)"
for bad in "reserved-step host relative/path" "reserved-step host /a/../b" "reserved-step transition 'x y'" "reserved-step transition"; do
    check "$bad"
    eq "refused: [$bad]" "refused" "$(w | cut -d' ' -f1)"
done
: > "$SHIRABE_LOG"; checkp "$BOUND" "reserved-step merge acme/widgets#12"
eq "a merge routed to the dispatcher raises nothing" "0 none" "$(wc -l < "$SHIRABE_LOG" | tr -d ' ') $(q_of)"
: > "$SHIRABE_LOG"; checkp "$BOUND" "reserved-step transition coordinate-manager-a-20260926T080000Z"
eq "a forced --to stays a person's under a bound grant, and is raised" "transition coordinate-manager-a-20260926T080000Z, reserved for a person coord-sid/000000000007" "$(cell) $(q_of)"
SHIRABE_FAIL=1; export SHIRABE_FAIL
check "credential NPM_TOKEN"
eq "a raise that fails doesn't refuse the need" "0 accepted credential" "$RC $(w)"
case "$(q_of)" in "the need could not be raised: "*"koto is down"*) ok "  ... the stored need says why it is unbacked" ;; *) bad "  ... the stored need says why it is unbacked" "$(q_of)" ;; esac
unset SHIRABE_FAIL SHIRABE_BIN

tokens_ok need-check
done_tests need-check
