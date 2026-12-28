#!/usr/bin/env bash
# reconcile-report_test.sh -- reconcile-report.sh builds the reconcile report
# from a facts document and renders it, with no I/O but stdin and stdout.
#
# Each case builds a facts document with jq and checks the report JSON or its
# rendering: the section order, the change entries, the seven next-line cases
# and the waiting list, the grades, the phase mark and its flag, the line
# bound, and that no raw read output, absolute path, session id or instance
# name reaches the report; an imported run's facts (record.import) reach the
# header and one sentence naming the source session, workspace and template
# hash (PRD R14 names them in every report up), and a malformed one is dropped.
# The facts' chain ({start, back_to}) reaches the report unrendered, only
# when well formed, and facts without one give a report without the key.
# The record line (docs/designs/DESIGN-coordinator-named-roles.md, Decision 3):
# the line mode prints it from {session, host, address, role}, with the
# address clause only for an address that differs from the session, matching
# the line's pattern, and refuses values the line can't hold; md
# --record-line puts it third and the Scope line fifth, as given, and refuses
# a value that isn't a record line.
# One case runs the script with a PATH holding only jq. Needs bash and jq only.
#
# Usage: bash skills/coordinate/scripts/reconcile-report_test.sh
# Exit codes: 0 all pass; 1 a failure.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
S="$HERE/reconcile-report.sh"
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n%s\n' "$1" "${2-}"; }

W=2026-09-26T10:00:00Z
NOW=2026-09-27T10:00:00Z
VH=1111111111111111111111111111111111111111
LH=2222222222222222222222222222222222222222

# facts <holdings-json> [side-effects-json] [deferrals-json] [reasoning-json] [unparseable-json] [kind]
facts() {
    jq -nc --argjson h "$1" --argjson s "${2:-[]}" --argjson d "${3:-[]}" \
        --argjson r "${4:-null}" --argjson u "${5:-[]}" --arg k "${6:-roadmap}" \
        --arg w "$W" --arg now "$NOW" '
      {schema: "coordinate-reconcile-facts/v1",
       scope: {kind: $k, name: "demo", repo: "acme/widgets"},
       record: {written: $w, source: (if $k == "discipline" then "handoff" else "record" end),
                handoff_date: (if $k == "discipline" then "2026-09-20" else null end)},
       reconciled_at: $now, holdings: $h, side_effects: $s, deferrals: $d,
       reasoning: $r, unparseable: $u}'
}

# holding <topic> <facts-json> [row-overrides-json]
holding() {
    # bash 3.2 expands "${3:-{\}}" differently from bash 4+, so the default
    # object is spelled out.
    local o=${3-}
    [ -n "$o" ] || o='{}'
    jq -nc --arg t "$1" --argjson f "$2" --argjson o "$o" --arg vh "$VH" '
      {row: ({unit: ("unit " + $t), entry_point: "/shirabe:deliver", mode: "--auto", phase: "",
              dispatch_status: "dispatched", return_path: "message", worker: $t,
              repo: "acme/widgets", branch: ("feat/" + $t), verified_head: $vh,
              dispatched: "2026-09-25", pull_request: "#1"} + $o),
       refused: null, facts: $f}'
}

pr()    { jq -nc --arg s "$1" --arg h "$2" --argjson d "${3:-false}" '{kind: "pr", status: "ok", state: $s, head: $h, draft: $d, read_at: "2026-09-27T09:59:00Z"}'; }
board() { jq -nc --arg v "$1" --arg at "$2" --arg d "${3:-}" '{kind: "board", status: "ok", at: $at, verdict: $v, detail: $d, read_at: "2026-09-27T09:59:10Z"}'; }
host()  { jq -nc --arg s "$1" '{kind: "host", status: "ok", state: $s, reads: 2, instance: ("cfg+t-" + ("d" * 8)), session_name: ("t-" + ("d" * 8)), read_at: "2026-09-27T09:58:00Z"}'; }

report() { "$BASH" "$S" json; }
render() { "$BASH" "$S" md; }

echo "== schema =="
grep -q 'coordinate-reconcile-facts/v1' "$S" && grep -q 'coordinate-reconcile-report/v1' "$S" \
  && grep -q 'verified_head, dispatched, pull_request' "$S" \
  && ok "the header documents both schemas and the row keys" \
  || bad "the header documents both schemas and the row keys"

echo '{"schema":"other"}' | bash "$S" json >/dev/null 2>&1; rc=$?
[ "$rc" = 65 ] && ok "a non-facts document exits 65" || bad "a non-facts document exits 65" "rc=$rc"
bash "$S" 2>/dev/null </dev/null; rc=$?
[ "$rc" = 64 ] && ok "no subcommand exits 64" || bad "no subcommand exits 64" "rc=$rc"

echo "== sections =="
EMPTY=$(facts '[]' '[]' '[]' '"absent"' '[]' discipline)
out=$(echo "$EMPTY" | render)
order=$(printf '%s\n' "$out" | grep '^## ' | tr '\n' '|')
want='## Changed since then|## Where things stand|## Exists nowhere else|## Side effects|## Undisposed deferrals|## Disposed deferrals|## Predecessor'"'"'s reasoning|## Not verified|'
[ "$order" = "$want" ] && ok "sections render in R16's order" || bad "sections render in R16's order" "$order"
nones=$(printf '%s\n' "$out" | grep -c '^None\.$')
[ "$nones" = 6 ] && ok "every empty section reads None." || bad "every empty section reads None." "count=$nones"
grep -q 'No reasoning was received' <<<"$out" && ok "absent reasoning says none was received" || bad "absent reasoning says none was received"
out=$(facts '[]' | render)
grep -q "Predecessor" <<<"$out" && bad "roadmap scope has no reasoning section" || ok "roadmap scope has no reasoning section"

echo "== changes =="
H=$(holding merged "[$(pr MERGED "$VH")]")
out=$(facts "[$H]" | report)
c=$(printf '%s' "$out" | jq -c '.changes[0]')
if printf '%s' "$c" | jq -e --arg w "$W" '.topic == "merged" and .recorded == "open" and .live == "merged" and .written == $w' >/dev/null; then
    ok "a change names the holding, both values and the Written time"
else bad "a change names the holding, both values and the Written time" "$c"; fi
line=$(facts "[$H]" | render | grep '^- `merged`: pull request')
case "$line" in *"record said open, now merged (written $W"*) ok "the rendered change carries all four" ;; *) bad "the rendered change carries all four" "$line" ;; esac

H=$(holding moved "[$(pr OPEN "$LH")]")
out=$(facts "[$H]" | report)
printf '%s' "$out" | jq -e --arg vh "$VH" --arg lh "$LH" '.changes | any(.what == "head moved" and .recorded == $vh and .live == $lh)' >/dev/null \
  && ok "a moved head is a change with both shas" || bad "a moved head is a change with both shas" "$out"

H=$(holding parked "[$(pr OPEN "$VH" true)]")
facts "[$H]" | report | jq -e '.changes | any(.what == "draft")' >/dev/null \
  && ok "a parked holding back in draft is a change" || bad "a parked holding back in draft is a change"

# The pass's settle: a row left dispatching, its worker live, now dispatched.
SETTLED='{"kind":"settle","status":"ok","settled":true,"reason":"","read_at":"2026-09-27T09:58:30Z"}'
H=$(holding stuck "[$(host found), $SETTLED]" '{"dispatch_status": "dispatching", "pull_request": "", "verified_head": ""}')
out=$(facts "[$H]" | report)
printf '%s' "$out" | jq -e '.changes | any(.what == "dispatch status" and .recorded == "dispatching" and .live == "dispatched" and .grade == "measured")' >/dev/null \
  && ok "a settled holding is a change, measured" || bad "a settled holding is a change, measured" "$out"
r=$(printf '%s' "$out" | "$BASH" "$S" md | sed -n '/^## Changed since then/,/^## /p')
grep -q '`stuck`: settled: record said dispatching, the worker is live, and the record now says dispatched' <<<"$r" \
  && ok "the rendered report says the row was settled" || bad "the rendered report says the row was settled" "$(printf '%s' "$out" | "$BASH" "$S" md)"
H=$(holding stuck "[$(host found), $(jq -nc '{kind: "settle", status: "ok", settled: false, reason: "the holding is dispatched now", read_at: "t"}')]" '{"dispatch_status": "dispatching", "pull_request": ""}')
facts "[$H]" | report | jq -e '.changes | any(.what == "dispatch status") | not' >/dev/null \
  && ok "a settle that found nothing to write is no change" || bad "a settle that found nothing to write is no change"
# An earlier pass in this visit wrote the row but was stopped before its fact
# was kept: the row already says dispatched, and that is still the change.
H=$(holding stuck "[$(host found), $(jq -nc '{kind: "settle", status: "ok", settled: false, now: "dispatched", reason: "the holding is dispatched now", read_at: "t"}')]" '{"dispatch_status": "dispatching", "pull_request": ""}')
facts "[$H]" | report | jq -e '.changes | any(.what == "dispatch status")' >/dev/null \
  && ok "a row already dispatched by an earlier pass is still reported as changed" || bad "a row already dispatched by an earlier pass is still reported as changed"
H=$(holding stuck "[$(host found), $(jq -nc '{kind: "settle", status: "ok", settled: false, now: "dispatch-failed", reason: "the holding is dispatch-failed now", read_at: "t"}')]" '{"dispatch_status": "dispatching", "pull_request": ""}')
facts "[$H]" | report | jq -e '.changes | any(.what == "dispatch status") | not' >/dev/null \
  && ok "a row now at another status is not reported as settled" || bad "a row now at another status is not reported as settled"
H=$(holding stuck "[$(host found), $(jq -nc '{kind: "settle", status: "not_verified", reason: "the record refused the write", read_at: "t"}')]" '{"dispatch_status": "dispatching", "pull_request": ""}')
facts "[$H]" | report | jq -e '(.changes | any(.what == "dispatch status") | not) and (.not_verified | any(.what == "stuck: settle" and .reason == "the record refused the write"))' >/dev/null \
  && ok "a failed settle is not verified, and no change" || bad "a failed settle is not verified, and no change" "$(facts "[$H]" | report | jq -c '.not_verified')"

# A pull request link naming a repository other than the holding's repo
# (shirabe#1581): the report says so, from the record.
H=$(holding elsewhere "[$(pr OPEN "$VH")]" '{"pull_request": "[#7](https://github.com/acme/gadgets/pull/7)"}')
out=$(facts "[$H]" | report)
printf '%s' "$out" | jq -e '.changes | any(.what == "pull request repository" and .recorded == "acme/widgets" and .live == "acme/gadgets" and .grade == "verified by reading")' >/dev/null \
  && ok "a link naming another repository is a change, verified by reading" || bad "a link naming another repository is a change, verified by reading" "$out"
r=$(printf '%s' "$out" | "$BASH" "$S" md | sed -n '/^## Changed since then/,/^## /p')
grep -q '^- `elsewhere`: pull request is in `acme/gadgets`, not the holding'"'"'s repository `acme/widgets`; it was read there (written '"$W"'; verified by reading)\.$' <<<"$r" \
  && ok "the rendered report names both repositories" || bad "the rendered report names both repositories" "$r"
for p in '[#7](https://github.com/acme/widgets/pull/7)' '[#7]' '#7' 'acme/gadgets#7' ''; do
    H=$(holding plain "[$(pr OPEN "$VH")]" "$(jq -nc --arg p "$p" '{pull_request: $p}')")
    facts "[$H]" | report | jq -e '.changes | any(.what == "pull request repository") | not' >/dev/null \
      && ok "a pull request cell [$p] is no repository change" || bad "a pull request cell [$p] is no repository change"
done

echo "== next lines and waiting =="
nx() { facts "[$1]" | report | jq -r '.holdings[0].next'; }
check_next() { local got; got=$(nx "$2"); [ "$got" = "$3" ] && ok "$1" || bad "$1" "want '$3' got '$got'"; }
check_next "merged -> drop"              "$(holding a "[$(pr MERGED "$VH")]")" "merged; tear down its worker, which removes the row"
# A confirmed merge clears the Pull request cell and keeps the row and its
# Verified head until teardown (the shirabe#490 comment): a restart reads it
# as merged and waiting for teardown, not as a pull request that appeared.
# Its worker has finished: every Claude job of it on this host has stopped
# (the host fact's stopped) or, for a leg-bound holding, its leg is resolved.
APM=$(jq -nc '{kind: "appeared", status: "ok", prs: [{number: 12, url: "https://github.com/acme/widgets/pull/12", state: "MERGED"}], read_at: "t"}')
MAT=$(holding mt "[$APM,$(host found | jq -c '.stopped = true')]" '{"pull_request": ""}')
check_next "a merged row awaiting teardown -> tear down" "$MAT" "merged; tear down its worker, which removes the row"
facts "[$MAT]" | report | jq -e '.holdings[0].state == "merged" and (.changes == []) and ([.table[] | select(.session == "mt")] == [])' >/dev/null \
  && ok "a merged row awaiting teardown is no change and has no table row" || bad "a merged row awaiting teardown is no change and has no table row" "$(facts "[$MAT]" | report | jq -c '{h: .holdings[0], changes, table}')"
# shirabe#2080: the same pair on a holding whose worker is live (it goes on to
# its unit's next pull request) is not waiting for teardown. It is listed in
# Where things stand, waited on, and its merged pull request is no news.
MLV=$(holding ml "[$APM,$(host found | jq -c '.stopped = false')]" '{"pull_request": ""}')
check_next "a merged row whose worker is live -> wait on it" "$MLV" "wait on worker"
facts "[$MLV]" | report | jq -e '.holdings[0].state == "merged; worker still live" and (.changes == [])
    and ([.table[] | select(.session == "ml") | .kind] == ["Ongoing"])' >/dev/null \
  && ok "a merged row whose worker is live is listed as Ongoing and is no change" || bad "a merged row whose worker is live is listed as Ongoing and is no change" "$(facts "[$MLV]" | report | jq -c '{h: .holdings[0], changes, table}')"
MLW=$(facts "[$MLV]" | render | sed -n '/^## Where things stand$/,/^$/p')
case "$(grep 'unit ml' <<<"$MLW")" in
    *'wait on worker'*) ok "  ... and the rendered Where things stand table has its row" ;;
    *) bad "  ... and the rendered Where things stand table has its row" "$(facts "[$MLV]" | render)" ;;
esac
MNS=$(holding mn "[$APM,$(host found)]" '{"pull_request": ""}')
check_next "a merged row whose worker isn't known to have stopped -> wait on it" "$MNS" "wait on worker"
LEGR=$(jq -nc '{kind: "leg", status: "ok", disposition: "resolved", source: "promoted", result: "success at done", read_at: "t"}')
MLG=$(holding mg "[$APM,$(host found),$LEGR]" '{"pull_request": "", "return_path": "leg req-1:deliver"}')
check_next "a merged leg-bound row whose leg is resolved -> tear down" "$MLG" "merged; tear down its worker, which removes the row"
LEGO=$(jq -nc '{kind: "leg", status: "ok", disposition: "bound", source: null, result: "", read_at: "t"}')
MLO=$(holding mo "[$APM,$(host found | jq -c '.stopped = true'),$LEGO]" '{"pull_request": "", "return_path": "leg req-1:deliver"}')
check_next "a merged leg-bound row whose leg is still open -> wait on it" "$MLO" "wait on worker"
OPN=$(holding op "[$(jq -nc '{kind: "appeared", status: "ok", prs: [{number: 12, url: "https://github.com/acme/widgets/pull/12", state: "OPEN"}], read_at: "t"}'),$(host found)]" '{"pull_request": "", "verified_head": ""}')
facts "[$OPN]" | report | jq -e '.changes | any(.what == "pull request appeared")' >/dev/null \
  && ok "an open pull request on a row with none is still reported as appeared" || bad "an open pull request on a row with none is still reported as appeared" "$(facts "[$OPN]" | report | jq -c '.changes')"
check_next "closed -> the coordinator's call" "$(holding a "[$(pr CLOSED "$VH")]")" "with me: re-dispatch or drop"
check_next "failing board -> worker fixes CI" "$(holding a "[$(pr OPEN "$VH"),$(board fails "$VH" "build: no runner")]")" "worker fixes CI"
# A board whose job GitHub never started (shirabe#564) is not the worker's.
NR=$(holding a "[$(pr OPEN "$LH"),$(board not-run "$LH" "Validate PR body (The job was not started because recent account payments have failed)")]")
check_next "a board that never ran -> a person, not the worker" "$NR" "CI never ran; a person clears the cause and re-runs it, not the worker"
facts "[$NR]" | report | jq -e '.holdings[0].next_code == "not_run" and (.holdings[0].board | startswith("not run: Validate PR body"))
    and ([.table[] | select(.kind == "Blocked on you") | .session] == ["a"]) and ([.table[] | select(.kind == "Ongoing")] == [])' >/dev/null \
  && ok "a board that never ran is blocked on a person in the table, with its reason" || bad "a board that never ran is blocked on a person in the table" "$(facts "[$NR]" | report | jq -c '{h: .holdings[0], table}')"
NRF=$(holding a "[$(pr OPEN "$LH"),$(board not-run "$LH" "x"),$(board fails "$VH" "lint")]")
check_next "a failing board still wins over one that never ran" "$NRF" "worker fixes CI"
check_next "holding board at verified head -> ready to land" "$(holding a "[$(pr OPEN "$VH"),$(board holds "$VH")]")" "ready to land"
check_next "a pending board at the verified head -> wait, not land" "$(holding a "[$(pr OPEN "$VH"),$(board pending "$VH")]")" "wait on worker"
check_next "open otherwise -> wait on worker" "$(holding a "[$(pr OPEN "$LH"),$(board holds "$LH")]")" "wait on worker"
check_next "no PR, found -> wait on worker" "$(holding a "[$(host found)]" '{"pull_request":"none yet"}')" "wait on worker"
check_next "no PR, not found -> read again" "$(holding a "[$(host missed)]" '{"pull_request":"none yet"}')" "read again, then decide"

MIX="[$(holding ready "[$(pr OPEN "$VH"),$(board holds "$VH")]"),$(holding closed "[$(pr CLOSED "$VH")]"),$(holding busy "[$(pr OPEN "$LH")]")]"
SE='[{"row":{"action":"merge","target":"acme/widgets#7","verified_head":"'$VH'","attempted":"2026-09-26T09:00Z"},"fact":{"kind":"merge","verdict":"not_confirmed","reason":"file differs","status":"ok"}},{"row":{"action":"merge","target":"acme/widgets#8"},"fact":{"kind":"merge","verdict":"confirmed","status":"ok"}}]'
w=$(facts "$MIX" "$SE" | report | jq -c '[.waiting[] | .topic] | sort')
[ "$w" = '["acme/widgets#7","ready"]' ] && ok "waiting lists ready-to-land and unconfirmed merges only, not a closed pull request" || bad "waiting lists ready-to-land and unconfirmed merges only" "$w"

echo "== grades =="
out=$(facts "$MIX" "$SE" '[{"row":{"deferral":"d1","reason":"r","raised":"2026-09-20"},"disposed":false}]' | report)
printf '%s' "$out" | jq -e '
  (.holdings | all(.grade.state == "measured" and (.grade.board == "verified by reading" or (.board == null and .grade.board == null)) and .grade.phase == "inferred" and .grade.next == "inferred"))
  and (.waiting | all(.grade == "inferred"))
  and (.deferrals | all(.grade == "verified by reading"))
  and (.changes | all(.grade == "measured"))
  and (.side_effects | all(.grade == "verified by reading"))' >/dev/null \
  && ok "each claim kind carries its grade" || bad "each claim kind carries its grade" "$out"
facts '[]' '[{"row":{"action":"reboot","target":"x"},"fact":{"kind":"other","verdict":"not_rechecked","status":"ok"}}]' | report \
  | jq -e '.side_effects[0].verdict == "not rechecked" and .side_effects[0].grade == "inferred"' >/dev/null \
  && ok "an unknown side effect is not re-checked and inferred" || bad "an unknown side effect is not re-checked and inferred"

echo "== phase =="
ph() { facts "[$1]" | report | jq -r '.holdings[0] | "\(.phase)|\(.phase_flag)"'; }
got=$(ph "$(holding a "[]" '{"phase":"scoping","entry_point":"/shirabe:deliver"}')")
[ "$got" = "scoping ahead|false" ] && ok "the phase key wins over the entry point" || bad "the phase key wins over the entry point" "$got"
got=$(ph "$(holding a "[]" '{"phase":"executing","entry_point":"/shirabe:scope"}')")
[ "$got" = "executing|false" ] && ok "an executing phase key wins over a scoping entry point" || bad "an executing phase key wins over a scoping entry point" "$got"
got=$(ph "$(holding a "[]" '{"phase":"","entry_point":"/shirabe:scope"}')")
[ "$got" = "scoping ahead|false" ] && ok "no phase key falls back to the entry point" || bad "no phase key falls back to the entry point" "$got"
got=$(ph "$(holding a "[]" '{"phase":"","mode":"--auto --intent=stop"}')")
[ "$got" = "scoping ahead|false" ] && ok "no phase key falls back to a scoping mode" || bad "no phase key falls back to a scoping mode" "$got"
got=$(ph "$(holding a '[{"kind":"files","status":"ok","paths":["docs/x/y.md","src/x"]}]' '{"phase":"scoping"}')")
[ "$got" = "scoping ahead|true" ] && ok "a scoping holding changing src/x is flagged" || bad "a scoping holding changing src/x is flagged" "$got"
got=$(ph "$(holding a '[{"kind":"files","status":"ok","paths":["docs/x/y.md","docs/plans/PLAN-a.md"]}]' '{"phase":"scoping"}')")
[ "$got" = "scoping ahead|false" ] && ok "a scoping holding changing only docs/ is not flagged" || bad "a scoping holding changing only docs/ is not flagged" "$got"
out=$(facts "[$(holding tr '[{"kind":"files","status":"ok","paths":["docs/a.md"],"truncated":true}]' '{"phase":"scoping"}')]" | report)
printf '%s' "$out" | jq -e '.holdings[0].phase_flag == false and (.not_verified | any(.what == "holding tr: files"))' >/dev/null \
  && ok "a truncated all-docs list is unsettled, not consistent" || bad "a truncated all-docs list is unsettled, not consistent" "$out"
got=$(ph "$(holding a '[{"kind":"files","status":"ok","paths":["docsx/a"]}]' '{"phase":"scoping"}')")
[ "$got" = "scoping ahead|true" ] && ok "docsx/a is outside docs/" || bad "docsx/a is outside docs/" "$got"
got=$(ph "$(holding a '[{"kind":"files","status":"ok","paths":["src/x"]}]' '{"phase":"executing"}')")
[ "$got" = "executing|false" ] && ok "an executing holding is never flagged" || bad "an executing holding is never flagged" "$got"
got=$(ph "$(holding a "[]" '{"phase":"Scoping-Ahead"}')")
[ "$got" = "scoping ahead|false" ] && ok "phase values match whole, ignoring case" || bad "phase values match whole, ignoring case" "$got"
out=$(facts "[$(holding a "[]" '{"phase":"scoped"}')]" | report)
printf '%s' "$out" | jq -e '.holdings[0].phase == "executing" and (.not_verified | any(.what == "holding a: phase"))' >/dev/null \
  && ok "an unrecognised phase value is marked executing and listed as not verified" || bad "an unrecognised phase value is marked executing and listed as not verified" "$out"
got=$(ph "$(holding a "[]" '{"phase":"","mode":"--auto --intent stop"}')")
[ "$got" = "scoping ahead|false" ] && ok "the mode fallback accepts --intent stop" || bad "the mode fallback accepts --intent stop" "$got"
got=$(ph "$(holding a "[]" '{"phase":"","mode":"--intent=stopper"}')")
[ "$got" = "executing|false" ] && ok "the mode fallback doesn't match --intent=stopper" || bad "the mode fallback doesn't match --intent=stopper" "$got"

echo "== grades follow the read =="
out=$(facts "[$(holding a '[{"kind":"pr","status":"not_verified","reason":"timeout"}]')]" | report)
printf '%s' "$out" | jq -e '.holdings[0].grade.state == "not verified" and .holdings[0].grade.board == null' >/dev/null \
  && ok "a failed pull request read is graded not verified, with no board grade" || bad "a failed pull request read is graded not verified, with no board grade" "$out"
out=$(facts "[$(holding a "[$(pr OPEN "$VH")]")]" | render)
grep -q 'open (measured)' <<<"$out" && ok "the rendered holding shows its state grade" || bad "the rendered holding shows its state grade" "$out"

echo "== merge state and legs =="
P=$(jq -nc --arg h "$VH" '{kind: "pr", status: "ok", state: "OPEN", head: $h, draft: false, merge_state: "BLOCKED", read_at: "2026-09-27T09:59:00Z"}')
L='{"kind":"leg","status":"ok","disposition":"resolved","result":"merged","read_at":"2026-09-27T09:58:30Z"}'
out=$(facts "[$(holding a "[$P,$L]" '{"return_path":"leg req1:deliver"}')]" | render)
grep -q 'open (measured), merge state BLOCKED; leg resolved: merged (measured)' <<<"$out" \
  && ok "the holding line carries the merge state and the leg's result beside the pull request state" || bad "merge state and leg beside the pull request state" "$out"
# A leg spent before its worker reported, with the worker found and no pull
# request: recoverable by replacing the leg, never a worker gone (shirabe#506).
HF='{"kind":"host","status":"ok","state":"found","reads":1,"read_at":"2026-09-27T09:58:00Z"}'
for spent in '{"kind":"leg","status":"ok","disposition":"resolved","source":"refused","result":"refused:private-repo","read_at":"t"}' \
             '{"kind":"leg","status":"ok","disposition":"resolved","source":"explicit","result":"cancelled","read_at":"t"}' \
             '{"kind":"leg","status":"ok","disposition":"abandoned","source":null,"result":"","read_at":"t"}'; do
    SP=$(facts "[$(holding sp "[$HF,$spent]" '{"return_path":"leg req1:deliver","pull_request":"","verified_head":""}')]" | report)
    printf '%s' "$SP" | jq -e '.holdings[0].next_code == "replace_leg" and ([.table[] | select(.session == "sp") | .kind] == ["Ongoing"])' >/dev/null \
      && ok "a leg spent early ($(printf '%s' "$spent" | jq -r '.source // .disposition')) is recoverable: replace the leg" \
      || bad "a leg spent early is recoverable" "$(printf '%s' "$SP" | jq -c '.holdings[0]')"
done
PROM='{"kind":"leg","status":"ok","disposition":"resolved","source":"promoted","result":"blocked","read_at":"t"}'
facts "[$(holding pm "[$HF,$PROM]" '{"return_path":"leg req1:deliver","pull_request":"","verified_head":""}')]" | report \
  | jq -e '.holdings[0].next_code == "wait"' >/dev/null && ok "a promoted result is the worker's report, not a leg spent early" || bad "a promoted result is not a leg spent early"
HM='{"kind":"host","status":"ok","state":"missed","reads":2,"read_at":"2026-09-27T09:58:00Z"}'
facts "[$(holding gone "[$HM,$(printf '%s' "$PROM" | jq -c '.source = "refused"')]" '{"return_path":"leg req1:deliver","pull_request":"","verified_head":""}')]" | report \
  | jq -e '.holdings[0].next_code == "read_again"' >/dev/null && ok "a spent leg whose worker wasn't found is read again, not replaced" || bad "a spent leg with no worker found"
# The same with a linked open pull request (shirabe#2759): a leg resolved by
# a refused koto init, or by a retired batch's cancellation promoted as a
# failure, is replaced while the worker reads live; gone or unread is not.
PO=$(jq -nc --arg h "$VH" '{kind: "pr", status: "ok", state: "OPEN", head: $h, draft: false, read_at: "t"}')
LREF='{"kind":"leg","status":"ok","disposition":"resolved","source":"refused","result":"refused:origin-mismatch","read_at":"t"}'
LCAN='{"kind":"leg","status":"ok","disposition":"resolved","source":"explicit","result":"failure","read_at":"t"}'
HNV='{"kind":"host","status":"not_verified","reason":"listing-failed","read_at":"t"}'
LROW='{"return_path":"leg req1:deliver","pull_request":"[#9](https://github.com/o/r/pull/9)","verified_head":""}'
for lg in "$LREF" "$LCAN"; do
    nm=$(printf '%s' "$lg" | jq -r .source)
    facts "[$(holding lk "[$PO,$HF,$lg]" "$LROW")]" | report \
      | jq -e '.holdings[0].next_code == "replace_leg" and ([.table[] | select(.session == "lk") | .kind] == ["Ongoing"])' >/dev/null \
      && ok "a linked holding whose leg was spent early ($nm) and whose worker reads live: replace the leg" \
      || bad "a linked holding whose leg was spent early ($nm) and whose worker reads live: replace the leg"
    facts "[$(holding lk "[$PO,$HM,$lg]" "$LROW")]" | report \
      | jq -e '.holdings[0].next_code == "wait"' >/dev/null \
      && ok "a linked holding whose leg was spent early ($nm), worker gone: no replace_leg" \
      || bad "a linked holding whose leg was spent early ($nm), worker gone: no replace_leg"
    facts "[$(holding lk "[$PO,$HNV,$lg]" "$LROW")]" | report \
      | jq -e '.holdings[0].next_code == "wait"' >/dev/null \
      && ok "a linked holding whose leg was spent early ($nm), worker unread: no replace_leg" \
      || bad "a linked holding whose leg was spent early ($nm), worker unread: no replace_leg"
    facts "[$(holding lk "[$PO,$lg]" "$LROW")]" | report \
      | jq -e '.holdings[0].next_code == "wait"' >/dev/null \
      && ok "a linked holding whose leg was spent early ($nm), no host read: no replace_leg" \
      || bad "a linked holding whose leg was spent early ($nm), no host read: no replace_leg"
done
facts "[$(holding lk "[$PO,$HF,$PROM]" "$LROW")]" | report \
  | jq -e '.holdings[0].next_code == "wait"' >/dev/null \
  && ok "a linked holding with a promoted result and a live worker waits" || bad "a linked holding with a promoted result and a live worker waits"
PM=$(printf '%s' "$PO" | jq -c '.state = "MERGED"'); PC=$(printf '%s' "$PO" | jq -c '.state = "CLOSED"')
facts "[$(holding lk "[$PM,$HF,$LREF]" "$LROW")]" | report | jq -e '.holdings[0].next_code == "teardown"' >/dev/null \
  && ok "a merged pull request is torn down, not re-legged" || bad "a merged pull request is torn down, not re-legged"
facts "[$(holding lk "[$PC,$HF,$LREF]" "$LROW")]" | report | jq -e '.holdings[0].next_code == "decide"' >/dev/null \
  && ok "a closed pull request is decided, not re-legged" || bad "a closed pull request is decided, not re-legged"
PNV='{"kind":"pr","status":"not_verified","reason":"timeout"}'
facts "[$(holding lk "[$PNV,$HF,$LREF]" "$LROW")]" | report \
  | jq -e '.holdings[0].next_code == "read_again"' >/dev/null \
  && ok "an unread linked pull request is read again, not re-legged" || bad "an unread linked pull request is read again, not re-legged"
LBAD='{"kind":"leg","status":"not_verified","reason":"request store not on this host"}'
out=$(facts "[$(holding a "[$P,$LBAD]")]" | report)
printf '%s' "$out" | jq -e '.holdings[0].leg == null and (.not_verified | any(.what == "a: leg" and .reason == "request store not on this host"))' >/dev/null \
  && ok "an unreadable leg is not verified" || bad "an unreadable leg is not verified" "$out"

echo "== deferrals =="
D='[{"row":{"deferral":"d1","reason":"r1","raised":"2026-09-20"},"disposed":false,"status":"ok"},{"row":{"deferral":"d2","reason":"r2","raised":"2026-09-21"},"disposed":true,"how":"filed #5","status":"ok"},{"row":{"deferral":"d3","reason":"r3","raised":"2026-09-22"},"status":"not_verified","reason":"issue read timed out"}]'
out=$(facts '[]' '[]' "$D" | report)
printf '%s' "$out" | jq -e '([.deferrals[].deferral] == ["d1"]) and (.not_verified | any(.what == "deferral d3" and .reason == "issue read timed out"))' >/dev/null \
  && ok "a deferral whose check failed is not verified, not disposed or undisposed" || bad "deferral disposal failures" "$out"
printf '%s' "$out" | jq -e '[.deferrals_disposed[] | {deferral, how}] == [{deferral: "d2", how: "filed #5"}]' >/dev/null \
  && ok "a disposed deferral is reported with how it was disposed of (shirabe#552)" || bad "a disposed deferral is reported with how it was disposed of (shirabe#552)" "$out"
D2='[{"row":{"deferral":"d1","reason":"r1","raised":"2026-09-20","disposition":""},"disposed":false,"how":"empty","status":"ok"},{"row":{"deferral":"d2","reason":"r2","raised":"2026-09-21","disposition":"closed: done"},"disposed":true,"how":"closed","status":"ok"},{"row":{"deferral":"d4","reason":"r4","raised":"2026-09-23","disposition":""},"disposed":true,"how":"raised this run","status":"ok"},{"row":{"deferral":"d3","reason":"r3","raised":"2026-09-22"},"status":"not_verified","reason":"the run start is not a time this check reads"}]'
md=$(facts '[]' '[]' "$D2" | render)
grep -qx -- '- d1 (raised 2026-09-20): r1; open because it has no disposition (verified by reading).' <<<"$md" \
  && ok "an undisposed deferral says why it is open" || bad "an undisposed deferral says why it is open" "$md"
grep -qx -- '- d2 (raised 2026-09-21): closed (verified by reading).' <<<"$md" \
  && ok "a disposed deferral renders under Disposed deferrals with its disposition" || bad "a disposed deferral renders with its disposition" "$md"
grep -q -- "^- d4 (raised 2026-09-23): raised in this run" <<<"$md" \
  && ok "a deferral raised this run says so" || bad "a deferral raised this run says so" "$md"
grep -q -- '^- deferral d3: the run start is not a time this check reads' <<<"$md" \
  && ok "a deferral the check couldn't read says what it couldn't read" || bad "a deferral the check couldn't read says what it couldn't read" "$md"

echo "== bound, raw output, identifiers =="
HS=""
for i in 0 1 2 3 4 5 6 7 8 9; do
    f="[$(pr OPEN "$LH"),$(board fails "$LH" "job $i"),$(host found),{\"kind\":\"inventory\",\"status\":\"ok\",\"taken\":true,\"items\":[{\"clone\":\"repo\",\"kind\":\"file\",\"path\":\"/home/u/ws/cfg+t$i-deadbeef/repo/x.go\"}],\"stdout\":\"RAW-GH-OUTPUT\"}]"
    HS="$HS${HS:+,}$(holding "t$i" "$f")"
done
out=$(facts "[$HS]" | render)
lines=$(printf '%s\n' "$out" | wc -l | tr -d ' ')
[ "$lines" -le 100 ] && ok "10 holdings render within 40 + 6 per holding ($lines lines)" || bad "10 holdings render within the bound" "$lines"
SES=$(jq -nc '[range(10) | {row: {action: "merge", target: "acme/widgets#\(.)"}, fact: {kind: "merge", verdict: "not_confirmed", reason: "file differs", status: "ok"}}]')
DES=$(jq -nc '[range(10) | {row: {deferral: "d\(.)", reason: "later", raised: "2026-09-20"}, disposed: false, status: "ok"}]')
lines=$(facts "[$HS]" "$SES" "$DES" | render | wc -l | tr -d ' ')
[ "$lines" -le 220 ] && ok "10 holdings, 10 side effects and 10 deferrals render within the bound ($lines lines)" || bad "30 items render within the bound" "$lines"
grep -q 'RAW-GH-OUTPUT' <<<"$out" && bad "raw read output never reaches the report" || ok "raw read output never reaches the report"
grep -qE '/home/|deadbeef|cfg\+' <<<"$out" && bad "no absolute path, session id or instance name reaches the report" "$(printf '%s' "$out" | grep -E '/home/|deadbeef|cfg\+')" \
  || ok "no absolute path, session id or instance name reaches the report"
grep -q '(absolute path withheld)' <<<"$out" && ok "an absolute inventory path is withheld" || bad "an absolute inventory path is withheld"

echo "== not verified, refused, nowhere else =="
U='[{"raw":"| a | b | c","reason":"too few cells"}]'
R=$(jq -nc --argjson h "$(holding outside '[]')" '$h + {refused: "pull request outside the scope repositories", facts: []}')
out=$(facts "[$R]" '[]' '[]' null "$U" | render)
grep -q '```' <<<"$out" && grep -q '| a | b | c' <<<"$out" \
  && ok "an unparseable row is fenced under Not verified" || bad "an unparseable row is fenced under Not verified" "$out"
grep -q 'holding `outside`: refused: pull request outside' <<<"$out" \
  && ok "a refused holding is reported, not re-checked" || bad "a refused holding is reported, not re-checked" "$out"
H=$(holding w1 "[$(host missed),{\"kind\":\"inventory\",\"status\":\"not_verified\",\"reason\":\"instance not found\"}]" '{"pull_request":"none yet"}')
out=$(facts "[$H]" | render)
grep -q '`w1`: no pull request; worker not found on this read; inventory could not be taken' <<<"$out" \
  && ok "a missing worker is not found on this read, with no inventory" || bad "a missing worker is not found on this read, with no inventory" "$out"
grep -qiE '\b(gone|dead|lost)\b[^:]' <<<"$out" && bad "no gone/dead/lost wording about the worker" "$(printf '%s\n' "$out" | grep -iE 'gone|dead')" \
  || ok "no gone/dead/lost wording about the worker"

echo "== review fixes =="
H=$(holding t1 '[{"kind":"pr","status":"not_verified","reason":"timeout"}]')
out=$(facts "[$H]" | report)
printf '%s' "$out" | jq -e '(.nowhere_else | length) == 0 and (.not_verified | any(.what == "t1: pr"))' >/dev/null \
  && ok "a pull request whose read failed is not reported as having none" || bad "a pull request whose read failed is not reported as having none" "$out"
H=$(holding t2 "[$(host ambiguous)]" '{"pull_request":"none yet"}')
r=$(facts "[$H]" | render)
grep -q '`t2`: no pull request; worker ambiguous in the listing' <<<"$r" \
  && ok "an ambiguous listing is worded as ambiguous" || bad "an ambiguous listing is worded as ambiguous"
SEF='[{"row":{"action":"merge","target":"acme/widgets#9"},"fact":{"kind":"merge","verdict":"not_confirmed","status":"not_verified","reason":"contents read timed out"}}]'
out=$(facts '[]' "$SEF" | report)
printf '%s' "$out" | jq -e '.side_effects[0].code == "not_verified" and .side_effects[0].grade == "not verified" and (.waiting | length) == 0' >/dev/null \
  && ok "a failed side-effect re-check keeps no success grade and waits on nobody" || bad "a failed side-effect re-check" "$out"
out=$(facts "$MIX" | report)
printf '%s' "$out" | jq -e '[.holdings[].next_code] == ["land","decide","wait"]' >/dev/null \
  && ok "every holding carries a next_code token" || bad "every holding carries a next_code token" "$(printf '%s' "$out" | jq -c '[.holdings[].next_code]')"
# A held holding (the record feature's `held` phase, 3891bf4): verified, with
# the merge stopped by a hold in the record. It waits on the hold, not on
# its worker, and it is neither executing nor stale.
HELD=$(holding th "[$(pr OPEN "$VH"),$(board holds "$VH")]" '{"phase":"held"}')
out=$(facts "[$HELD]" | report)
printf '%s' "$out" | jq -e '.holdings[0].phase == "held" and .holdings[0].next_code == "held" and ([.waiting[].topic] == ["th"]) and ([.not_verified[] | select(.what | test("phase"))] | length) == 0' >/dev/null \
  && ok "a held holding is verified and waits on the human, not on its worker" || bad "a held holding is verified and waits on the human" "$out"
r=$(facts "[$HELD]" | render)
grep -q "| Ready to merge | unit th | \`th\` | \\[#1\\](https://github.com/acme/widgets/pull/1) | held; .*| checks passed; merge stopped by a hold in the record (the land check names it)" <<<"$r" \
  && ok "the held line says a hold in the record stops the merge" || bad "the held line says the merge is withheld" "$(facts "[$HELD]" | render | grep th)"
HELDM=$(holding tm "[$(pr MERGED "$VH")]" '{"phase":"held"}')
facts "[$HELDM]" | report | jq -e '.holdings[0].next_code == "teardown" and (.waiting | length) == 0' >/dev/null \
  && ok "a held holding whose pull request merged since goes to teardown, not waited on" || bad "a held holding whose pull request merged since goes to teardown"
HELDF=$(holding tf "[$(pr OPEN "$VH"),$(board fails "$VH" "job lint")]" '{"phase":"HELD"}')
facts "[$HELDF]" | report | jq -e '.holdings[0].next_code == "held"' >/dev/null \
  && ok "held is matched ignoring case, and the human's hold stands over the board" || bad "held is matched ignoring case"
echo "== the one table =="
# Holdings given out of order: the table puts ready-to-merge first (in the
# record's order), then what's blocked on the person, then what's ongoing,
# then the waiting-to-be-assigned row; a merged holding has no row.
T1=$(holding tw "[$(pr OPEN "$VH")]")
T2=$(holding tl1 "[$(pr OPEN "$VH"),$(board holds "$VH")]")
T3=$(holding td "[$(pr CLOSED "$VH")]")
T4=$(holding th2 "[$(pr OPEN "$VH")]" '{"phase":"held"}')
T5=$(holding tm2 "[$(pr MERGED "$VH")]")
T6=$(holding tl2 "[$(pr OPEN "$VH"),$(board holds "$VH")]")
tbl=$(facts "[$T1,$T2,$T3,$T4,$T5,$T6]" | render | sed -n '/^## Where things stand$/,/^$/p')
kinds=$(printf '%s\n' "$tbl" | awk -F' [|] ' '/^[|] [A-Z]/ && !/^[|] Kind/ {sub(/^[|] /, "", $1); print $1 ":" $3}' | tr '\n' ',')
[ "$kinds" = 'Ready to merge:`tl1`,Ready to merge:`th2`,Ready to merge:`tl2`,Ongoing:`tw`,Ongoing:`td`,Waiting to be assigned:N/A,' ] \
  && ok "one table: ready to merge in record order, then ongoing (a closed pull request included), waiting to be assigned" || bad "one table in the four kinds' order" "$kinds"
grep -q '^| Kind | Unit | Session | PR | Status | Next or needs |$' <<<"$tbl" && ok "the table's columns are Kind, Unit, Session, PR, Status, Next or needs" || bad "the table's columns" "$tbl"
grep -q 'tm2' <<<"$tbl" && bad "a merged holding has no row" "$tbl" || ok "a merged holding has no row"
[ "$(printf '%s\n' "$tbl" | grep -c '^[|]')" = 8 ] && ok "every row is a table row, header and separator included" || bad "every row is a table row" "$tbl"
NY=$(holding tn "[$(host found)]" '{"pull_request":"none yet"}')
r=$(facts "[$NY]" | render)
grep -q '^| Ongoing | unit tn | `tn` | none yet | ' <<<"$r" && ok "a holding with no pull request yet reads none yet, not N/A" || bad "a holding with no pull request yet reads none yet" "$(facts "[$NY]" | render | grep tn)"
grep -q '^| Waiting to be assigned | N/A | N/A | N/A | ' <<<"$tbl" && ok "N/A is kept for cells that cannot apply" || bad "N/A is kept for cells that cannot apply" "$tbl"
PIPE=$(holding tp "[$(pr OPEN "$VH")]" '{"unit":"a | b"}')
r=$(facts "[$PIPE]" | render)
grep -q '| a \\| b |' <<<"$r" && ok "a pipe inside a cell is escaped" || bad "a pipe inside a cell is escaped" "$(facts "[$PIPE]" | render | grep tp)"

# Blocked on you holds only escalated decision entries and reserved steps.
DEC='[{"decision":"4","question":"Ship without the arm64 build?","recommendation":"wait","reason":"the release requires it","target":"a person"},
      {"decision":"5","question":"Adopt the new schema?","recommendation":"adopt","reason":"r","target":"coordinator schema-rr"}]'
dt=$(facts "[$(holding tc "[$(pr CLOSED "$VH")]")]" | jq -c --argjson d "$DEC" '.decisions = $d' | render | sed -n '/^## Where things stand$/,/^$/p')
grep -qF '| Blocked on you | Ship without the arm64 build? | N/A | N/A | decide | recommended: wait, because the release requires it |' <<<"$dt" \
  && ok "an escalation to a person is a Blocked on you row with its recommendation and reason" || bad "an escalation to a person is a Blocked on you row" "$dt"
grep -qF '| Ongoing | Adopt the new schema? | N/A | N/A | with `schema-rr` for a decision |' <<<"$dt" \
  && ok "an escalation to a coordinator is Ongoing" || bad "an escalation to a coordinator is Ongoing" "$dt"
grep -q '^| Ongoing | .* | `tc` | .* | with me: re-dispatch or drop |' <<<"$dt" \
  && ok "a closed pull request's holding is Ongoing, with me: re-dispatch or drop" || bad "a closed pull request's holding is Ongoing" "$dt"
[ "$(printf '%s\n' "$dt" | grep -c '^| Blocked on you |')" = 1 ] \
  && ok "Blocked on you holds only the escalation to a person" || bad "Blocked on you holds only the escalation to a person" "$dt"

echo "== koto's view of the owner's questions =="
# An entry held by a question carries no Recommendation (its options are
# koto's), and koto's reads of its question, the owed answers and the
# standing answer rows reach the table (shirabe#2306).
QID=raiser-a/000000000002
qf() { jq -nc --argjson open "$1" --arg o "${2:-}" '{kind: "question", status: "ok", open: $open, outcome: $o, read_at: "2026-09-27T09:59:30Z"}'; }
QNV='{"kind":"question","status":"not_verified","reason":"timed out after 8s","read_at":"2026-09-27T09:59:30Z"}'
qdec() { jq -nc --arg id "$QID" --arg r "${2-}" --arg rs "${3-because}" --argjson k "$1" \
    '[{decision: "6", question: "Keep the old flag?", recommendation: $r, reason: $rs, target: "a person", identity: $id, koto: $k}]'; }
qtable() { facts '[]' | jq -c --argjson d "$1" '.decisions = $d' | render | sed -n '/^## Where things stand$/,/^$/p'; }

t=$(qtable "$(qdec "$(qf true)" "" "")")
grep -qF "| Blocked on you | Keep the old flag? | N/A | N/A | decide | options and recommendation in question \`$QID\` |" <<<"$t" \
  && ok "a held entry with no recommendation names its question, with no empty option" \
  || bad "a held entry with no recommendation names its question, with no empty option" "$t"
grep -q 'recommended: ,' <<<"$t" && bad "no recommendation cell renders an empty option" "$t" || ok "no recommendation cell renders an empty option"
t=$(qtable "$(qdec "$(qf true)" "  " "")")
grep -qF "| decide | options and recommendation in question \`$QID\` |" <<<"$t" \
  && ok "  ... and so does one whose recommendation is only spaces" \
  || bad "  ... and so does one whose recommendation is only spaces" "$t"
t=$(qtable "$(qdec "$(qf true)" "" "the owner asked for it")")
grep -qF "options and recommendation in question \`$QID\`, because the owner asked for it |" <<<"$t" \
  && ok "  ... and adds its reason when it has one" || bad "  ... and adds its reason when it has one" "$t"
t=$(qtable "$(qdec "$(qf true)" "keep" "it is cheap")")
grep -qF '| decide | recommended: keep, because it is cheap |' <<<"$t" \
  && ok "  ... and an entry with a recommendation keeps it" || bad "  ... and an entry with a recommendation keeps it" "$t"

for o in withdrawn answered settled; do
    t=$(qtable "$(qdec "$(qf false "$o")")")
    if ! grep -q '^| Blocked on you |' <<<"$t" \
        && grep -qF "| Ongoing | Keep the old flag? | N/A | N/A | closed in koto ($o) | the record settles it at its next decision step |" <<<"$t"; then
        ok "a blocked row whose question koto shows $o leaves Blocked on you"
    else
        bad "a blocked row whose question koto shows $o leaves Blocked on you" "$t"
    fi
done

# koto's own wording for an open question escalated to a person
# (reconcile-check.sh escalated, shirabe#2333) takes the pointer's place.
qw() { qf true | jq -c --argjson w "$1" '. + {wording: $w}'; }
t=$(qtable "$(qdec "$(qw '{"recommendation":"keep","reason":"it is cheap"}')" "" "")")
grep -qF '| Blocked on you | Keep the old flag? | N/A | N/A | decide | recommended: keep, because it is cheap |' <<<"$t" \
  && ok "an open question shows koto's recommendation and its reason" || bad "an open question shows koto's recommendation and its reason" "$t"
t=$(qtable "$(qdec "$(qw '{"recommendation":"keep","reason":"it is cheap"}')" "" "the owner asked for it")")
grep -qF '| decide | recommended: keep, because it is cheap |' <<<"$t" \
  && ok "  ... and koto's reason, not the record's" || bad "  ... and koto's reason, not the record's" "$t"
t=$(qtable "$(qdec "$(qw '{"need":"credential","needed":"NPM_TOKEN for the publish job"}')" "" "")")
grep -qF '| Blocked on you | Keep the old flag? | N/A | N/A | decide | needed (credential): NPM_TOKEN for the publish job |' <<<"$t" \
  && ok "a question that states a need shows the need" || bad "a question that states a need shows the need" "$t"
t=$(qtable "$(qdec "$(qw null)" "" "")")
grep -qF "| Blocked on you | Keep the old flag? | N/A | N/A | decide | options and recommendation in question \`$QID\` |" <<<"$t" \
  && ok "no wording (hash-shaped or unread content) falls back to the pointer" || bad "no wording falls back to the pointer" "$t"
t=$(qtable "$(qdec "$(qf false withdrawn | jq -c '. + {wording: {recommendation: "keep", reason: "r"}}')" "" "")")
if ! grep -q '^| Blocked on you |' <<<"$t" && grep -qF '| Ongoing | Keep the old flag? | N/A | N/A | closed in koto (withdrawn) |' <<<"$t"; then
  ok "a withdrawn question with wording still leaves Blocked on you"
else bad "a withdrawn question with wording still leaves Blocked on you" "$t"; fi
t=$(facts '[]' | jq -c --argjson d "$(qdec "$(jq -c '. + {wording: {recommendation: "keep", reason: "r"}}' <<<"$QNV")" "" "")" '.decisions = $d' | render)
grep -qF "| Blocked on you | Keep the old flag? | N/A | N/A | decide; koto not read (timed out after 8s) | options and recommendation in question \`$QID\` |" <<<"$t" \
  && ok "wording on a read that failed is not used" || bad "wording on a read that failed is not used" "$t"

t=$(facts '[]' | jq -c --argjson d "$(qdec "$QNV" keep r)" '.decisions = $d' | render)
grep -qF "| Blocked on you | Keep the old flag? | N/A | N/A | decide; koto not read (timed out after 8s) | recommended: keep, because r |" <<<"$t" \
  && grep -qF -e "- question \`$QID\`: koto not read: timed out after 8s" <<<"$t" \
  && ok "a timed-out koto read leaves the row as it was, marked unknown and not verified" \
  || bad "a timed-out koto read leaves the row as it was, marked unknown and not verified" "$t"

SA=$(jq -nc --arg id "$QID" --argjson k "$(qf true)" '[{identity: $id, what: ("owner chose keep for " + $id), owed: false, koto: $k}]')
t=$(facts '[]' | jq -c --argjson a "$SA" '.answers = $a' | render)
grep -qF "| Ongoing | answer to \`$QID\` | N/A | N/A | answered here, still open in koto; nothing retries it |" <<<"$t" \
  && ok "a standing answer row whose cited question is still open in koto is reported" \
  || bad "a standing answer row whose cited question is still open in koto is reported" "$t"
SA2=$(printf '%s' "$SA" | jq -c '.[0].owed = true')
t=$(facts '[]' | jq -c --argjson a "$SA2" '.answers = $a' | render)
grep -q 'nothing retries it' <<<"$t" && bad "  ... but not when an owed-answer row retries it" "$t" || ok "  ... but not when an owed-answer row retries it"
SA3=$(printf '%s' "$SA" | jq -c --argjson k "$(qf false answered)" '.[0].koto = $k')
t=$(facts '[]' | jq -c --argjson a "$SA3" '.answers = $a' | render)
grep -q "answer to \`$QID\`" <<<"$t" && bad "  ... nor when koto holds the answer" "$t" || ok "  ... nor when koto holds the answer"
SA4=$(printf '%s' "$SA" | jq -c --argjson k "$QNV" '.[0].koto = $k')
t=$(facts '[]' | jq -c --argjson a "$SA4" '.answers = $a' | render)
grep -qF -e "- answer to \`$QID\`: koto not read: timed out after 8s" <<<"$t" \
  && ok "  ... and an unread one is not verified, never read as answered" || bad "  ... and an unread one is not verified" "$t"

OW() { jq -nc --arg id "$QID" --argjson f "$1" '[{identity: $id, row: {item: $id, kind: "owed-answer", who: "coord-x",
        next: "nothing to do: your answer (keep) is kept and will be recorded when koto answers; tries 3, last koto_timeout", updated: "2026-09-27T09:00"}, fact: $f}]'; }
t=$(facts '[]' | jq -c --argjson o "$(OW '{"kind":"owed","status":"ok","state":"owed","tries":4,"cause":"koto_timeout","read_at":"t"}')" '.owed_answers = $o' | render)
grep -qF "| Ongoing | answer to \`$QID\` | N/A | N/A | owner answered; not recorded in koto (tries 4, last koto_timeout) | nothing to do: your answer (keep) is kept and will be recorded when koto answers; tries 3, last koto_timeout |" <<<"$t" \
  && ok "an owed answer whose retry keeps failing stays owed and is shown" \
  || bad "an owed answer whose retry keeps failing stays owed and is shown" "$t"
t=$(facts '[]' | jq -c --argjson o "$(OW '{"kind":"owed","status":"ok","state":"recorded","read_at":"t"}')" '.owed_answers = $o' | render)
grep -q "^| Ongoing | answer to" <<<"$t" && bad "an owed answer recorded by this pass leaves the table" "$t" \
  || { grep -qF -e "- answer to \`$QID\`: recorded in koto by this pass" <<<"$t" \
        && ok "an owed answer recorded by this pass leaves the table and is told" \
        || bad "an owed answer recorded by this pass leaves the table and is told" "$t"; }
t=$(facts '[]' | jq -c --argjson o "$(OW "$QNV")" '.owed_answers = $o' | render)
grep -qF "| Ongoing | answer to \`$QID\` | N/A | N/A | owner answered; not recorded in koto; koto not read (timed out after 8s) |" <<<"$t" \
  && ok "an owed answer whose retry wasn't read stays owed, marked unknown" \
  || bad "an owed answer whose retry wasn't read stays owed, marked unknown" "$t"

AGAIN='answer it again: your earlier choice (keep, 2026-09-27) could not be recorded'
AF=$(jq -nc --arg n "$AGAIN" '{kind: "owed", status: "ok", state: "ask_again", tries: 1, cause: "refused for good (records)", next: $n, read_at: "t"}')
t=$(facts '[]' | jq -c --argjson o "$(OW "$AF")" '.owed_answers = $o' | render)
grep -qF "| Blocked on you | question \`$QID\` | N/A | N/A | decide again | $AGAIN |" <<<"$t" \
  && ok "a question that is asked again is listed under what waits on the person" \
  || bad "a question that is asked again is listed under what waits on the person" "$t"
t=$(facts '[]' | jq -c --argjson o "$(OW "$AF")" --argjson d "$(qdec "$(qf true)" keep r)" '.owed_answers = $o | .decisions = $d' | render)
[ "$(grep -c '^| Blocked on you |' <<<"$t")" = 1 ] && grep -qF "| Blocked on you | Keep the old flag? | N/A | N/A | decide again | $AGAIN |" <<<"$t" \
  && ok "  ... once, in its decision entry's words" || bad "  ... once, in its decision entry's words" "$t"
t=$(facts '[]' | jq -c --argjson o "$(OW "$QNV")" --arg n "$AGAIN" '.owed_answers = ($o | .[0].row.next = $n)' | render)
grep -qF "| Blocked on you | question \`$QID\` | N/A | N/A | decide again; koto not read (timed out after 8s) | $AGAIN |" <<<"$t" \
  && ok "  ... and still when this pass couldn't read it" || bad "  ... and still when this pass couldn't read it" "$t"
t=$(facts '[]' | jq -c --argjson o "$(OW '{"kind":"owed","status":"ok","state":"already_answered","read_at":"t"}')" --arg n "$AGAIN" '.owed_answers = ($o | .[0].row.next = $n)' | render)
grep -q '^| Blocked on you |' <<<"$t" && bad "  ... until koto shows it closed" "$t" || ok "  ... until koto shows it closed"
ELSE="answer this on machine 'desk': your answer (keep) can't be recorded here"
LAST="your answer (keep) couldn't be recorded after 3 tries, and the question is still open: answer it again through /shirabe:pending"
WHY="your answer (keep) can't be recorded here: koto refused: x"
for c in "elsewhere|answer on another machine|$ELSE" "place_unread|answer not recorded|$LAST" "place_unread|answer not recorded|$WHY"; do
  IFS='|' read -r st status n <<<"$c"
  f=$(jq -nc --arg s "$st" --arg n "$n" '{kind: "owed", status: "ok", state: $s, tries: 1, cause: "", next: $n, read_at: "t"}')
  t=$(facts '[]' | jq -c --argjson o "$(OW "$f")" '.owed_answers = $o' | render)
  grep -qF "| Blocked on you | question \`$QID\` | N/A | N/A | $status | $n |" <<<"$t" && ! grep -q 'recorded in koto by this pass' <<<"$t" \
    && ok "an answer koto refused for its place ($status) waits on the person" || bad "an answer koto refused for its place ($status) waits on the person" "$t"
  t=$(facts '[]' | jq -c --argjson o "$(OW "$QNV")" --arg n "$n" '.owed_answers = ($o | .[0].row.next = $n)' | render)
  grep -qF "| Blocked on you | question \`$QID\` | N/A | N/A | $status; koto not read (timed out after 8s) | $n |" <<<"$t" \
    && ok "  ... and still when this pass couldn't read it" || bad "  ... and still when this pass couldn't read it" "$t"
done
t=$(facts '[]' | jq -c --argjson o "$(OW '{"kind":"owed","status":"ok","state":"ended","tries":1,"cause":"the question closed with another answer (no)","read_at":"t"}')" --arg n "$ELSE" '.owed_answers = ($o | .[0].row.next = $n)' | render)
grep -qF "answer to \`$QID\`: not recorded from here, and the question closed since: the question closed with another answer (no); its Work row left" <<<"$t" && ! grep -q '^| .*answer to' <<<"$t" \
  && ok "  ... until its question closed, which is told once and never as recorded" || bad "  ... until its question closed, which is told once and never as recorded" "$t"
t=$(facts '[]' | jq -c --argjson o "$(OW '{"kind":"owed","status":"ok","state":"needs_reading","tries":1,"cause":"something was typed after it","next":"nothing to do yet: x","read_at":"t"}')" '.owed_answers = $o' | render)
grep -qF "| Ongoing | answer to \`$QID\` | N/A | N/A | owner answered; not recorded in koto (tries 1, last something was typed after it); not retried until the coordinator reads what was typed after it | nothing to do yet: x |" <<<"$t" \
  && ok "an answer the coordinator has to read first is Ongoing and says so" || bad "an answer the coordinator has to read first is Ongoing and says so" "$t"
t=$(facts '[]' | jq -c --argjson o "$(OW '{"kind":"owed","status":"ok","state":"closed","tries":1,"cause":"the question closed with another answer (no)","next":"nothing to do yet: x","read_at":"t"}')" '.owed_answers = $o' | render)
grep -qF "| Ongoing | answer to \`$QID\` | N/A | N/A | owner answered; not recorded in koto (tries 1, last the question closed with another answer (no)); koto shows it closed, not shown to hold this answer | nothing to do yet: x |" <<<"$t" \
  && ok "a closed question's owed answer follows the answer command's rules" || bad "a closed question's owed answer follows the answer command's rules" "$t"
t=$(facts '[]' | jq -c --argjson o "$(OW '{"kind":"owed","status":"ok","state":"no_retry","tries":null,"cause":"","reason":"no retry is stored for it on s","next":"nothing is being retried: x","read_at":"t"}')" '.owed_answers = $o' | render)
grep -qF "| Ongoing | answer to \`$QID\` | N/A | N/A | owner answered; not recorded in koto; nothing is retried, since no retry is stored | nothing is being retried: x |" <<<"$t" \
  && ok "an answer with no stored retry is Ongoing and says that nothing is retried" || bad "an answer with no stored retry is Ongoing and says that nothing is retried" "$t"
t=$(facts '[]' | jq -c --argjson o "$(OW '{"kind":"owed","status":"ok","state":"unconfirmed","tries":1,"cause":"the command says it is recorded, and koto doesn\u0027t show it yet","next":"nothing to do: x","read_at":"t"}')" '.owed_answers = $o' | render)
grep -qF "| Ongoing | answer to \`$QID\` | N/A | N/A | owner answered; not confirmed as recorded in koto, since the write's outcome isn't known (tries 1) | nothing to do: x |" <<<"$t" \
  && ok "an answer koto doesn't show yet is listed as not confirmed, in one statement" || bad "an answer koto doesn't show yet is listed as not confirmed, in one statement" "$t"

echo "== what the human reads =="
# A pull request is a link, a worker is inline code, and no commit hash
# appears anywhere in the rendered report.
LNK='[#7](https://github.com/acme/widgets/pull/7)'
UX1=$(holding ux-open "[$(pr OPEN "$LH"),$(board holds "$VH")]" "{\"pull_request\":\"$LNK\"}")
UX2=$(holding ux-new '[{"kind":"appeared","status":"ok","prs":[{"number":9,"url":"https://github.com/acme/widgets/pull/9","state":"OPEN"}],"read_at":"t"}]' '{"pull_request":"none yet"}')
UXSE='[{"row":{"action":"merge","target":"#7"},"fact":{"kind":"merge","verdict":"not_confirmed","status":"ok","reason":"src/a.go differs"}},{"row":{"action":"close","target":"acme/other#3"},"fact":{"kind":"close","verdict":"confirmed","status":"ok","reason":""}}]'
UXU="[{\"raw\":\"| u | /x | --auto | executing | dispatched | message | w | acme/widgets | feat/w | $VH | 2026-09-25 | #7 |\",\"reason\":\"Holdings: worker: not a dispatch topic\"}]"
uxout=$(facts "[$UX1,$UX2]" "$UXSE" '[]' null "$UXU" | jq -c '.scope.repo = "acme/widgets"' | render)
grep -Eq '[0-9a-f]{40}' <<<"$uxout" && bad "no commit hash appears in the rendered report" "$(printf '%s\n' "$uxout" | grep -E '[0-9a-f]{40}')" || ok "no commit hash appears in the rendered report"
bare=$(printf '%s\n' "$uxout" | grep -v '^  ' | grep -E '(^|[^[])#[0-9]+' || true)
[ -z "$bare" ] && ok "every pull request reference outside a quoted record row is a link" || bad "every pull request reference outside a quoted record row is a link" "$bare"
grep -q -- '| Ongoing | unit ux-open | `ux-open` | \[#7\](https://github.com/acme/widgets/pull/7) |' <<<"$uxout" && ok "a holding shows its worker as code and its pull request as a link" || bad "a holding shows its worker as code and its pull request as a link" "$uxout"
grep -q 'now \[#9\](https://github.com/acme/widgets/pull/9)' <<<"$uxout" && ok "an appeared pull request is a link" || bad "an appeared pull request is a link" "$uxout"
grep -q -- '- merge \[#7\](https://github.com/acme/widgets/pull/7): not confirmed' <<<"$uxout" && grep -q -- '- close \[#3\](https://github.com/acme/other/issues/3): confirmed' <<<"$uxout" \
  && ok "side-effect targets are links, in their own repository" || bad "side-effect targets are links, in their own repository" "$uxout"
grep -q '`ux-open`: head moved past the verified head' <<<"$uxout" && ok "a moved head is named without either hash" || bad "a moved head is named without either hash" "$uxout"
grep -q 'merge not confirmed' <<<"$uxout" && grep -q -- '| Blocked on you | N/A | N/A | \[#7\](https://github.com/acme/widgets/pull/7) | merge not confirmed | confirm the merge: src/a.go differs |' <<<"$uxout" \
  && ok "a waiting line names its pull request as a link" || bad "a waiting line names its pull request as a link" "$uxout"
grep -q '<commit>' <<<"$uxout" && ok "a hash inside a quoted record row is replaced" || bad "a hash inside a quoted record row is replaced" "$uxout"

F=$(facts "$MIX" "$SE")
a=$(printf '%s' "$F" | render)
b=$(printf '%s' "$F" | report | render)
[ "$a" = "$b" ] && ok "md renders a report document exactly as it renders the facts" || bad "md renders a report document exactly as it renders the facts"
printf '%s' "$F" | report | bash "$S" json >/dev/null 2>&1; rc=$?
[ "$rc" = 65 ] && ok "json refuses a report document" || bad "json refuses a report document" "rc=$rc"
HH=$(jq -nc --argjson h "$(holding t3 "[$(pr OPEN "$VH")]")" '$h + {source: "handoff"}')
r=$(facts "[$HH]" | render)
grep -q 'row as written by the previous rotation' <<<"$r" \
  && ok "a handoff row is labelled as the previous rotation's" || bad "a handoff row is labelled as the previous rotation's"
INV='{"kind":"inventory","status":"ok","taken":true,"items":[{"clone":"/home/u/ws/cfg+t-dddd/repo","kind":"commit","path":"abc"}]}'
out=$(facts "[$(holding t4 "[$INV]")]" | render)
grep -qE '/home/|cfg\+t-dddd' <<<"$out" && bad "an absolute clone path is withheld" "$out" || ok "an absolute clone path is withheld"
out=$(facts '[]' '[]' '[]' '"present"' '[]' discipline | render)
grep -q 'reasoning is in reconcile/reasoning.md' <<<"$out" && ok "present reasoning points at its key" || bad "present reasoning points at its key" "$out"

echo "== has a pull request, one test =="
H=$(holding t5 "[{\"kind\":\"pr\",\"status\":\"not_verified\",\"reason\":\"timeout\"},$(host found)]")
out=$(facts "[$H]" | report)
printf '%s' "$out" | jq -e '.holdings[0].state == "pull request not verified" and .holdings[0].grade.state == "not verified" and .holdings[0].next_code == "read_again" and (.nowhere_else | length) == 0' >/dev/null \
  && ok "a recorded pull request whose read failed is not verified in state, next and nowhere-else alike" || bad "failed pr read beside a found worker" "$out"
H=$(holding t6 "[$(host found),{\"kind\":\"appeared\",\"status\":\"not_verified\",\"reason\":\"list failed\"}]" '{"pull_request":"none yet"}')
out=$(facts "[$H]" | report)
printf '%s' "$out" | jq -e '.holdings[0].state == "pull request not verified" and (.nowhere_else | length) == 0' >/dev/null \
  && ok "a failed appeared read never becomes 'no pull request'" || bad "failed appeared read" "$out"
out=$(printf '{"schema":"coordinate-reconcile-report/v1","header":1}' | bash "$S" md 2>/dev/null); rc=$?
[ "$rc" = 65 ] && ok "md refuses a malformed report with 65" || bad "md refuses a malformed report with 65" "rc=$rc"

echo "== inventory not taken, missing facts =="
INV='{"kind":"inventory","status":"ok","taken":false,"reason":"instance directory unreadable"}'
out=$(facts "[$(holding t7 "[$INV]" '{"pull_request":"none yet"}')]")
r=$(printf '%s' "$out" | render)
grep -q 'inventory could not be taken (instance directory unreadable)' <<<"$r" \
  && ok "an inventory not taken carries its reason" || bad "an inventory not taken carries its reason" "$(printf '%s' "$out" | render)"
printf '%s' "$out" | report | jq -e '.not_verified | any(.what == "t7: inventory" and .reason == "instance directory unreadable")' >/dev/null \
  && ok "an inventory not taken is listed as not verified" || bad "an inventory not taken is listed as not verified"
facts '[]' '[{"row":{"action":"merge","target":"acme/widgets#3"}}]' | report | jq -e '.side_effects[0].code == "not_rechecked" and .side_effects[0].grade == "inferred"' >/dev/null \
  && ok "a side effect with no fact is not re-checked" || bad "a side effect with no fact is not re-checked"
check_next "a lowercase merged state still drops" "$(holding a "[$(pr merged "$VH")]")" "merged; tear down its worker, which removes the row"

echo "== an imported run =="
IH=abababababababababababababababababababababababababababababababab  # 64 characters, written out: run-tests.sh's PATH has no seq
IMP=$(facts '[]' | jq -c --arg h "$IH" '.record.import = {source_workspace: "/srv/ws-a", source_session: "coordinate-roadmap-demo-20260901T000000Z", template_hash: $h}')
printf '%s' "$IMP" | report | jq -e --arg h "$IH" '.header.import == {source_session: "coordinate-roadmap-demo-20260901T000000Z", source_workspace: "/srv/ws-a", template_hash: $h}' >/dev/null \
  && ok "the header carries an imported run's facts" || bad "the header carries an imported run's facts" "$(printf '%s' "$IMP" | report | jq -c .header)"
out=$(printf '%s' "$IMP" | render)
grep -qF "This run was imported from session \`coordinate-roadmap-demo-20260901T000000Z\` in workspace \`/srv/ws-a\`, compiled from template \`$IH\`." <<< "$out" \
  && ok "the text names the source session, workspace and template hash in one sentence" || bad "the import sentence" "$out"
[ "$(printf '%s\n' "$out" | grep -c 'imported from')" = 1 ] && ok "  ... once" || bad "  ... once" "$out"
r=$(facts '[]' | render)
grep -q 'imported from' <<<"$r" && bad "a run never imported has no import sentence" || ok "a run never imported has no import sentence"
facts '[]' | report | jq -e '.header.import == null' >/dev/null && ok "  ... and a null import in the header" || bad "  ... and a null import in the header"
for odd in '7' '{"source_session":""}' '{"source_session":3}' '"coordinate-roadmap-demo-20260901T000000Z"'; do
    o=$(facts '[]' | jq -c --argjson i "$odd" '.record.import = $i')
    r=$(printf '%s' "$o" | render)
    if printf '%s' "$o" | report | jq -e '.header.import == null' >/dev/null && ! grep -q 'imported from' <<<"$r"; then
        ok "an import fact that isn't one is dropped: $odd"
    else bad "an import fact that isn't one is dropped: $odd" "$(printf '%s' "$o" | report | jq -c .header)"; fi
done
o=$(facts '[]' | report | jq -c '.header.import = {source_session: 5}')
printf '%s' "$o" | render > /dev/null 2>&1 && { r=$(printf '%s' "$o" | render); ! grep -q 'imported from' <<<"$r"; } \
  && ok "md renders a report whose import isn't well formed without the sentence" || bad "md and a malformed import" "$(r=$(printf '%s' "$o" | render 2>&1); head -3 <<<"$r")"

echo "== the record line (docs/designs/DESIGN-coordinator-named-roles.md, Decision 3) =="
RL_RE='^Record: session `[^`]+` on `[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+`(, address `[^`]+`)?\. Role: (manager|director)\.$'
SESS=coordinate-roadmap-demo-20261101T090000Z
# rline <session> <host> <address|-> <role>: the line mode's output; RC its exit.
rline() {
    local a=$3
    [ "$a" = - ] && a=null || a=$(jq -nc --arg a "$a" '$a')
    RL=$(jq -nc --arg s "$1" --arg h "$2" --argjson a "$a" --arg r "$4" '{session: $s, host: $h, address: $a, role: $r}' | "$BASH" "$S" line 2>/dev/null); RC=$?
}
rl_eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2] got [$3]"; fi; }
rline "$SESS" acme/widgets lane-plugins manager
rl_eq "an address that differs from the session gets the address clause" "0 Record: session \`$SESS\` on \`acme/widgets\`, address \`lane-plugins\`. Role: manager." "$RC $RL"
[[ $RL =~ $RL_RE ]] && ok "  ... and matches the record line's pattern" || bad "  ... and matches the record line's pattern" "$RL"
rline "$SESS" acme/widgets "$SESS" director
rl_eq "an address equal to the session name gets no address clause" "0 Record: session \`$SESS\` on \`acme/widgets\`. Role: director." "$RC $RL"
[[ $RL =~ $RL_RE ]] && ok "  ... and matches the record line's pattern" || bad "  ... and matches the record line's pattern" "$RL"
rline "$SESS" acme/widgets - manager
rl_eq "no coordinator row gets no address clause" "0 Record: session \`$SESS\` on \`acme/widgets\`. Role: manager." "$RC $RL"
rline "$SESS" acme/widgets "" director
rl_eq "an empty address gets no address clause" "0 Record: session \`$SESS\` on \`acme/widgets\`. Role: director." "$RC $RL"
for odd in "lead|$SESS|acme/widgets|-" "|$SESS|acme/widgets|-" "director (lanes)|$SESS|acme/widgets|-" \
           "manager|a\`b|acme/widgets|-" "manager||acme/widgets|-" "manager|$SESS|acme|-" "manager|$SESS|acme/wid gets|-" \
           "manager|$SESS|acme/widgets|x\`y" "manager|$SESS|acme/widgets|x
y"; do
    IFS='|' read -r r s h a <<<"$odd"
    [ "$odd" = "manager|$SESS|acme/widgets|x
y" ] && { r=manager; s=$SESS; h=acme/widgets; a='x
y'; }
    rline "$s" "$h" "$a" "$r"
    rl_eq "the line mode refuses values a record line can't hold, exit 65: $(printf '%s' "$odd" | tr '\n' ' ')" "65 " "$RC $RL"
done
printf 'not json' | "$BASH" "$S" line >/dev/null 2>&1; rl_eq "  ... and input that isn't JSON" 65 $?
"$BASH" "$S" line extra </dev/null >/dev/null 2>&1; rl_eq "the line mode takes no argument (64)" 64 $?
grep -c '^def record_line:' "$S" | grep -qx 1 && ok "the template is held once, as a jq def record_line" || bad "the template is held once, as a jq def record_line"

LINE3="Record: session \`$SESS\` on \`acme/widgets\`. Role: manager."
REP=$(facts '[]' | report)
md_rl=$(printf '%s' "$REP" | "$BASH" "$S" md --record-line "$LINE3")
rl_eq "md --record-line: the title, a blank line, the record line as line 3, a blank line" "# Reconcile report||$LINE3|" \
    "$(printf '%s\n' "$md_rl" | sed -n '1,4p' | tr '\n' '|' | sed 's/|$//')"
case "$(printf '%s\n' "$md_rl" | sed -n 5p)" in "Scope: roadmap demo. Record written $W; reconciled $NOW."*) ok "  ... and the unchanged Scope line as line 5" ;;
    *) bad "  ... and the unchanged Scope line as line 5" "$md_rl" ;; esac
rl_eq "  ... and below the record line, the text md prints without it" "$(printf '%s' "$REP" | render | sed '1,2d')" "$(printf '%s\n' "$md_rl" | sed '1,4d')"
HEXSESS=coordinate-roadmap-$VH-20261101T090000Z
HEXLINE="Record: session \`$HEXSESS\` on \`acme/widgets\`. Role: director."
rl_eq "the record line is passed on as given, a 40-hex run in it not rewritten" "$HEXLINE" \
    "$(printf '%s' "$REP" | "$BASH" "$S" md --record-line "$HEXLINE" | sed -n 3p)"
for odd in "Record: session \`$SESS\` on \`acme/widgets\`. Role: lead." "Record: session \`$SESS\` on \`acme/widgets\`." \
           "$LINE3 More." "Record: session \`$SESS\` on \`acme/widgets\`. Role: manager.
Scope: injected"; do
    out=$(printf '%s' "$REP" | "$BASH" "$S" md --record-line "$odd" 2>/dev/null); rc=$?
    rl_eq "md refuses a --record-line value that isn't a record line, exit 64, printing nothing: $(head -1 <<<"$odd")" "64 " "$rc $out"
done
printf '%s' "$REP" | "$BASH" "$S" md --record-line >/dev/null 2>&1; rl_eq "  ... and a --record-line with no value" 64 $?
printf '%s' "$REP" | "$BASH" "$S" json --record-line "$LINE3" >/dev/null 2>&1; rl_eq "json takes no --record-line (64)" 64 $?

echo "== the chain facts (shirabe#1548) =="
# chain_report <chain-json>: the report's chain key, or `absent`.
chain_report() { facts '[]' | jq -c --argjson c "$1" '.chain = $c' | report | jq -c 'if has("chain") then .chain else "absent" end'; }
got=$(chain_report '{"start":"2026-09-20T08:00:00Z","back_to":"2026-09-21T07:30"}')
[ "$got" = '{"start":"2026-09-20T08:00:00Z","back_to":"2026-09-21T07:30"}' ] \
  && ok "the facts' chain reaches the report as given" || bad "the facts' chain reaches the report as given" "$got"
got=$(chain_report '{"start":"2026-09-26T08:00:00Z","back_to":null,"extra":1}')
[ "$got" = '{"start":"2026-09-26T08:00:00Z","back_to":null}' ] \
  && ok "  ... a null back_to too, and nothing beyond start and back_to" || bad "  ... a null back_to too, and nothing beyond start and back_to" "$got"
got=$(facts '[]' | report | jq -c 'if has("chain") then .chain else "absent" end')
[ "$got" = '"absent"' ] && ok "facts with no chain give a report with no chain key" || bad "facts with no chain give a report with no chain key" "$got"
for c in '{"start":null,"back_to":null}' '{"start":"2026-09-26T08:00:00Z","back_to":5}' '"2026-09-26T08:00:00Z"'; do
    got=$(chain_report "$c")
    [ "$got" = '"absent"' ] && ok "a malformed chain is dropped: $c" || bad "a malformed chain is dropped: $c" "$got"
done
got=$(facts '[]' | jq -c '.chain = {start: "2026-09-26T08:00:00Z", back_to: null}' | render)
grep -q '2026-09-26T08:00:00Z' <<< "$got" \
  && bad "the chain is not rendered" || ok "the chain is not rendered"

echo "== the Run successor row =="
# succ_facts <read row> <fact-json|null> [pending-json]
succ_facts() {
    facts '[]' | jq -c --arg r "$1" --argjson f "$2" --argjson p "${3:-null}" '.successor = {row: $r, fact: $f, pending: $p}'
}
SFACT() { jq -nc --arg st "$1" --arg b "$2" --arg n "$3" --argjson s "$4" --arg ss "${5:-}" --arg l "${6:-}" --arg r "${7:-}" \
    '{kind: "successor", status: $st, before: $b, now: $n, settled: $s, session: $ss, listing: $l, reason: $r, read_at: "2026-09-27T09:59:30Z"}'; }
SPEND() { jq -nc --arg r "$1" --arg ss "${2:-}" --arg m "$3" '{row: $r, status: ($r | split(" ")[0]), topic: ($r | split(" ")[1]), session: $ss, sentence: $m}'; }
BASE=$(facts '[]' | report)
eq_s() { [ "$2" = "$3" ] && ok "$1" || bad "$1" "want: $2
got:  $3"; }
eq_s "facts with no successor give the report they gave before" "$BASE" "$(facts '[]' | jq -c 'del(.successor)' | report)"
eq_s "  ... and no successor key" null "$(facts '[]' | report | jq -c '.successor')"

# pmsg <run> <row> <listing> [<session>]: the sentence dispatch-worker.sh's
# exit 12 prints, from dispatch-common.sh itself.
pmsg() { bash -c '. "$1" && shift && dc_successor_pending_msg "$@"' _ "$HERE/dispatch-common.sh" "$@"; }
MSG=$(pmsg coord "dispatched succ-one 2026-09-26" listed succ-one-1a2b)
DMSG=$(pmsg coord "dispatching succ-one 2026-09-26" unlisted)
UMSG=$(pmsg coord "dispatched succ-one 2026-09-26" unread)
eq_s "the listed sentence names the listed session" 1 "$(printf '%s' "$MSG" | grep -cF 'session `succ-one-1a2b` listed')"
eq_s "the unconfirmed sentence names the --successor command and the topic" 1 \
    "$(printf '%s' "$DMSG" | grep -cF 'run `dispatch-worker.sh --session coord --successor` again with successor_input.json naming `succ-one`')"
eq_s "the unread sentence says the listing couldn't be read, never dispatch-failed or stranded" "1 0" \
    "$(printf '%s' "$UMSG" | grep -c "the listing couldn't be read, so whether its session is live isn't known") $(printf '%s' "$UMSG" | grep -c 'dispatch-failed or stranded')"
got=$(succ_facts "dispatching succ-one 2026-09-26" "$(SFACT ok "dispatching succ-one 2026-09-26" "dispatched succ-one 2026-09-26" true succ-one-1a2b listed)" \
    "$(SPEND "dispatched succ-one 2026-09-26" succ-one-1a2b "$MSG")" | report)
eq_s "a settled row is a change, recorded then live" \
    '{"topic":"succ-one","what":"successor row","recorded":"dispatching succ-one 2026-09-26","live":"dispatched succ-one 2026-09-26","grade":"measured"}' \
    "$(printf '%s' "$got" | jq -c '.changes[] | select(.what == "successor row") | del(.written)')"
eq_s "a row still pending gets the successor key" \
    "{\"row\":\"dispatched succ-one 2026-09-26\",\"status\":\"dispatched\",\"topic\":\"succ-one\",\"session\":\"succ-one-1a2b\",\"line\":\"Successor pending: $MSG\"}" \
    "$(printf '%s' "$got" | jq -c '.successor')"
md=$(printf '%s' "$got" | render)
eq_s "the text prints the line right after the Scope line" "Successor pending: $MSG" \
    "$(printf '%s\n' "$md" | grep -A1 '^Scope: ' | sed -n 2p)"
eq_s "  ... and the change under Changed since then" 1 \
    "$(printf '%s\n' "$md" | grep -c 'the Run successor row settled: record said `dispatching succ-one 2026-09-26`, now `dispatched succ-one 2026-09-26`')"

got=$(succ_facts "dispatching succ-one 2026-09-26" "$(SFACT ok "dispatching succ-one 2026-09-26" "dispatching succ-one 2026-09-26" false "" unlisted)" \
    "$(SPEND "dispatching succ-one 2026-09-26" "" "$DMSG")" | report)
eq_s "an unconfirmed dispatching row names the command to run again" "Successor pending: $DMSG" "$(printf '%s' "$got" | jq -r '.successor.line')"
eq_s "  ... and a row left as it was is no change" 0 "$(printf '%s' "$got" | jq '[.changes[] | select(.what == "successor row")] | length')"

got=$(succ_facts "dispatched succ-one 2026-09-26" "$(SFACT ok "dispatched succ-one 2026-09-26" "stranded succ-one 2026-11-25" true "" unlisted)" | report)
eq_s "a row settled stranded is a change and no pending line" "1 null" \
    "$(printf '%s' "$got" | jq -c '"\([.changes[] | select(.what == "successor row")] | length) \(.successor)"' -r)"
eq_s "  ... and the text has no Successor pending line" 0 "$(printf '%s' "$got" | render | grep -c '^Successor pending:')"

got=$(succ_facts "dispatched succ-one 2026-09-26" "$(SFACT not_verified "dispatched succ-one 2026-09-26" "dispatched succ-one 2026-09-26" false "" unread "the listing couldn't be read (niwa list); nothing written")" \
    "$(SPEND "dispatched succ-one 2026-09-26" "" "$UMSG")" | report)
eq_s "a settle that failed is not verified, with its reason" \
    '{"what":"the Run successor row'"'"'s settle","reason":"the listing couldn'"'"'t be read (niwa list); nothing written","raw":null}' \
    "$(printf '%s' "$got" | jq -c '.not_verified[] | select(.what | startswith("the Run successor"))')"
eq_s "  ... and the row still gets its pending line" "Successor pending: $UMSG" "$(printf '%s' "$got" | jq -r '.successor.line')"
eq_s "  ... and it does not block the pass" "$(facts '[]' | report | jq -c '.waiting')" "$(printf '%s' "$got" | jq -c '.waiting')"
got=$(succ_facts "dispatched succ-one 2026-09-26" null "$(SPEND "dispatched succ-one 2026-09-26" "" "$UMSG")" | report)
eq_s "a settle that never ran is no change and no not-verified entry" "0 0" \
    "$(printf '%s' "$got" | jq -r '"\([.changes[] | select(.what == "successor row")] | length) \([.not_verified[] | select(.what | startswith("the Run successor"))] | length)"')"

echo "== the misbehavior findings read =="
# fo_facts <fact-json>: the facts with the pass's findings read.
fo_facts() { facts '[]' | jq -c --argjson f "$1" '.findings = $f'; }
eq_s "facts with no findings read give the report they gave before, with no findings key" "$BASE null" \
    "$(facts '[]' | jq -c 'del(.findings)' | report) $(facts '[]' | report | jq -c '.findings')"
eq_s "  ... and the text has no Misbehavior findings section" 0 "$(facts '[]' | render | grep -c '^## Misbehavior findings')"
got=$(fo_facts '{"kind":"findings","status":"ok","repo":"acme/widgets","lines":["#5 open","#9 fix-named","skipped #11 edited"],"read_at":"2026-09-27T09:59:30Z"}' | report)
eq_s "an ok read reaches the report graded measured, its lines as read" \
    '{"repo":"acme/widgets","lines":["#5 open","#9 fix-named","skipped #11 edited"],"grade":"measured","reason":""}' \
    "$(printf '%s' "$got" | jq -c '.findings')"
eq_s "  ... and adds nothing to not verified" 0 "$(printf '%s' "$got" | jq '.not_verified | length')"
md=$(printf '%s' "$got" | render)
eq_s "  ... the text lists each line under Misbehavior findings, linked and graded" \
    "- [#5](https://github.com/acme/widgets/issues/5) open (measured).|- [#9](https://github.com/acme/widgets/issues/9) fix-named (measured).|- skipped [#11](https://github.com/acme/widgets/issues/11) edited (measured)." \
    "$(printf '%s\n' "$md" | sed -n '/^## Misbehavior findings$/,/^$/p' | grep '^- ' | tr '\n' '|' | sed 's/|$//')"
got=$(fo_facts '{"kind":"findings","status":"ok","repo":"acme/widgets","lines":[],"read_at":"2026-09-27T09:59:30Z"}' | report)
eq_s "an ok read with no finding open reads None., measured" "None." \
    "$(printf '%s' "$got" | render | sed -n '/^## Misbehavior findings$/{n;p;}')"
got=$(fo_facts '{"kind":"findings","status":"not_verified","repo":"acme/widgets","reason":"misbehavior.sh read --open exited 2: gh: Server Error (HTTP 502)","read_at":"2026-09-27T09:59:30Z"}' | report)
eq_s "a failed read is not verified, never none open" \
    '{"repo":"acme/widgets","lines":[],"grade":"not verified","reason":"misbehavior.sh read --open exited 2: gh: Server Error (HTTP 502)"}' \
    "$(printf '%s' "$got" | jq -c '.findings')"
eq_s "  ... and is listed under not verified with its reason" \
    '{"what":"the misbehavior findings of acme/widgets","reason":"misbehavior.sh read --open exited 2: gh: Server Error (HTTP 502)","raw":null}' \
    "$(printf '%s' "$got" | jq -c '.not_verified[] | select(.what | startswith("the misbehavior findings"))')"
eq_s "  ... and the text says it was not read" "- Not read: misbehavior.sh read --open exited 2: gh: Server Error (HTTP 502) (not verified)." \
    "$(printf '%s' "$got" | render | sed -n '/^## Misbehavior findings$/{n;p;}')"

echo "== set aside at a takeover =="
got=$(facts '[]' | jq -c '.set_aside = ["holdings:moved-1", "notes:all"]' | report)
eq_s "the report names what nobody has settled" '["holdings:moved-1","notes:all"]' "$(printf '%s' "$got" | jq -c '.set_aside')"
md=$(printf '%s' "$got" | render)
grep -qx '## Set aside at a takeover, not settled yet' <<<"$md" && grep -qxF -- '- `holdings:moved-1`' <<<"$md" && grep -qF 'set-aside.sh --session <run> --settle <item>' <<<"$md" \
  && ok "  ... and the text lists it with the command that settles one" || bad "  ... and the text lists it with the command that settles one" "$md"
got=$(facts '[]' | report)
eq_s "facts with nothing set aside give no key" "absent" "$(printf '%s' "$got" | jq -r 'if has("set_aside") then "present" else "absent" end')"
grep -q 'Set aside at a takeover' <<<"$(printf '%s' "$got" | render)" && bad "  ... and no heading" || ok "  ... and no heading"

echo "== inferred rules awaiting review =="
# The start report lists the inferred rule rows no person has reviewed, under
# their own heading with the --review command; facts with none give no key
# and no heading, so the report reads as before.
IR='[{"standing":"s2","what":"Keep one lane per feature.","rule_kind":"standing"},{"standing":"s5","what":"Rebase onto main before 2026-12-20.","rule_kind":"snapshot"},{"standing":"bogus","what":"x"}]'
got=$(facts '[]' | jq -c --argjson r "$IR" '.inferred_review = $r' | report)
eq_s "the report carries each unreviewed inferred row, a malformed one dropped" \
    '[{"standing":"s2","what":"Keep one lane per feature.","rule_kind":"standing"},{"standing":"s5","what":"Rebase onto main before 2026-12-20.","rule_kind":"snapshot"}]' \
    "$(printf '%s' "$got" | jq -c '.inferred_review')"
md=$(printf '%s' "$got" | render)
grep -qx '## Inferred rules awaiting review' <<<"$md" \
  && grep -qxF -- '- `s2` (standing): Keep one lane per feature.' <<<"$md" \
  && grep -qxF -- '- `s5` (snapshot): Rebase onto main before 2026-12-20.' <<<"$md" \
  && grep -qF 'state-stored-set.sh --review <id> confirm|change|retire' <<<"$md" \
  && ok "  ... and the text lists them under their heading with the review command" \
  || bad "  ... and the text lists them under their heading with the review command" "$md"
got=$(facts '[]' | report)
eq_s "facts with no inferred_review give no key" "absent" "$(printf '%s' "$got" | jq -r 'if has("inferred_review") then "present" else "absent" end')"
md=$(printf '%s' "$got" | render)
grep -q 'Inferred rules awaiting review' <<<"$md" \
  && bad "  ... and no heading" "$md" || ok "  ... and no heading"

echo "== the Parent line and the parent's word since the last start =="
PL='{"line":"\"lead-coord\" (session parent-session-1, link keyed)","relation":"child","source":"niwa"}'
PW='[{"standing":"s7","on":"lift s1","what":"Go ahead and merge.","source":"parent lead-coord","set":"2026-12-20T09:00Z"}]'
got=$(facts '[]' | jq -c --argjson p "$PL" --argjson w "$PW" '.parent = $p | .parent_words = $w' | report)
eq_s "the report carries the parent" "child" "$(printf '%s' "$got" | jq -r '.parent.relation')"
eq_s "  ... and each parent-word row" '[{"standing":"s7","on":"lift s1","what":"Go ahead and merge.","source":"parent lead-coord","set":"2026-12-20T09:00Z"}]' \
    "$(printf '%s' "$got" | jq -c '.parent_words')"
md=$(printf '%s' "$got" | render)
grep -qxF 'Parent: "lead-coord" (session parent-session-1, link keyed)' <<<"$md" \
  && ok "  ... the text prints the Parent line" || bad "  ... the text prints the Parent line" "$md"
grep -qx "## Parent's word since the last start" <<<"$md" \
  && grep -qxF -- '- `s7` (lift s1), from `lead-coord`, set 2026-12-20T09:00Z: "Go ahead and merge."' <<<"$md" \
  && ok "  ... and lists the parent-word rows, quoted, with the sender" || bad "  ... and lists the parent-word rows, quoted, with the sender" "$md"
got=$(facts '[]' | report)
eq_s "facts with neither give no key" "absent absent" \
    "$(printf '%s' "$got" | jq -r '[(if has("parent") then "present" else "absent" end), (if has("parent_words") then "present" else "absent" end)] | join(" ")')"
eq_s "  ... and no Parent line or section" "0" "$(printf '%s' "$got" | render | grep -c "^Parent: \|^## Parent's word")"

echo "== purity =="
EMPTYBIN=$(mktemp -d) || exit 1
ln -s "$(command -v jq)" "$EMPTYBIN/jq"
got=$(facts "[$(holding a "[$(pr MERGED "$VH")]")]" | env -i PATH="$EMPTYBIN" "$(command -v bash)" "$S" json 2>&1)
rm -rf "$EMPTYBIN"
printf '%s' "$got" | jq -e '.schema == "coordinate-reconcile-report/v1"' >/dev/null 2>&1 \
  && ok "runs with a PATH holding only jq" || bad "runs with a PATH holding only jq" "$got"

echo
echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
