#!/usr/bin/env bash
# state-handover_test.sh -- the handover gate's told rule with pending rows
# (state-handover.sh --check), read from records seeded straight into the
# session store; state-stored-set_test.sh covers the writes that make them.
#
# Covers, with each gate result printed: a record written before pending rows
# existed reads and checks exactly as it did (no pending field anywhere, the
# same gaps); a pending worker passes the gate while a live worker neither told
# nor pending holds it with not-told; told passes; a cleared address holds on
# every live worker again; a merged holding whose worker has finished (its
# Claude jobs stopped, or its leg resolved) needs neither, while one with a
# Verified head and no pull request whose worker is live, or not seen to have
# finished, is a live holding held by not-told and no-next-step (shirabe#2080);
# a missing worker
# (niwa listed no instance for it) passes the gate too, the read naming it
# missing, and a record with no missing row printing no missing field; and
# state-schema.jq refusing a record that holds one worker as both told and
# pending, or as pending twice, or as missing and told or pending, so a
# reader stops on it (10); the Run `role` row printed as
# role, manager, director or null, --check listing the gap no-role with its
# fix when the record holds none and no such gap when it holds either; a
# record with no reports-to row listing no-reports-to alone, and the gap
# reports-to-unsourced: none for a reports-to naming a person, listed for one
# naming a session with its fix, cleared by a dispatched-by link to that
# session (not one to another) and by a rule row's What or an event row's
# Relayed by naming it as a whole word (not a longer name holding it).
# And the gap brief-unread <label>: listed, its fix exactly the intake, when
# record/host names a readable brief no Run briefs row carries the digest of,
# and for a stale digest; not listed for a matching row, nor when record/host
# names no brief (the read's fields as before) or a file that can't be read;
# one gap of two briefs when one is taken; the brief never edited.
# And the report brief-unrecorded, which holds nothing: a run a dispatcher
# started whose record/host names no brief passes the gate with no gap and
# prints the report, its fix naming the --host write and the intake, how to
# find the path when the opener line carried no --brief, and that it is a
# report; a briefs: key clears it, and a run with no dispatched-by link, or
# reporting to a person, gets none.
# And unseen owner answers, from a shirabe stand-in printing a `question
# pending` listing (testdata/handover-unseen/): none listed, the read's fields
# are as before; one listed, the read prints it under unseen with the
# question's identity and the answer to mark seen, and nothing else changes;
# --check never runs the listing and exits as it does without the answer; a
# listing that fails, or prints no unseen list, gives unseen_error and no
# unseen, and holds nothing. A partly read listing hands on what was read, what
# wasn't and the error; one that names nothing as missing says it wasn't read;
# and plugin 0.75.0's copy of the script reports the error and prints no list.
# And the questions open at the run (koto decisions open --at, through
# state-decision.sh --open-questions): none open, the read's fields are as
# before and the gate passes; one addressed here with no entry is printed
# under open_questions with its raiser and age (one the run raised to a person
# is not), holds the gate as question-unhandled, and --check lists it with its
# age; a listing koto can't read stops the gate (2).
# And the misbehavior findings this run opened (misbehavior.sh read --owed, one
# search of the host's issues): none found, no findings field and no gap; a
# search that fails holds the gate as findings-unread, its fix naming the
# error. The owed steps themselves are covered in findings-owed_test.sh.
#
# Usage: bash skills/coordinate/scripts/state-handover_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
RH="$HERE/state-handover.sh"
# shirabe question pending is a stand-in printing UNSEEN_FIXTURE, logging each
# call; UNSEEN_EXIT makes it fail. Every read in this suite goes through it, so
# no case depends on the host's shirabe.
UNSEEN_DIR="$HERE/testdata/handover-unseen"
export UNSEEN_FIXTURE="$UNSEEN_DIR/none.json" UNSEEN_EXIT=0 UNSEEN_CALLS="$T/shirabe.calls"
cat > "$T/shirabe-stand-in" <<'STANDIN'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$UNSEEN_CALLS"
case "$1 $2" in
    "question pending") ;;
    *) echo "shirabe stand-in: unexpected call: $*" >&2; exit 2 ;;
esac
if [ "$UNSEEN_EXIT" != 0 ]; then echo "koto refused: store locked" >&2; exit "$UNSEEN_EXIT"; fi
cat "$UNSEEN_FIXTURE"
STANDIN
chmod +x "$T/shirabe-stand-in"
export SHIRABE_BIN="$T/shirabe-stand-in"

SR=coordinate-roadmap-plugin-system-20260926T070000Z
export RS_SESSION=$SR
RM=(--scope roadmap --name plugin-system --repo "$REPO")
# Claude jobs are read under DC_CLAUDE_HOME (dispatch-common.sh), never the
# host's real ones; a case that needs a worker's job seeds its own.
EMPTY_CLAUDE_HOME="$T/claude-empty"
mkdir -p "$EMPTY_CLAUDE_HOME/jobs"
export DC_CLAUDE_HOME="$EMPTY_CLAUDE_HOME"
# A seeded job's listing row comes from a stub `claude agents --json --all`
# that lists nothing, never the host's real CLI.
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/claude-cli"
chmod +x "$T/claude-cli"
export DC_CLAUDE_CLI="$T/claude-cli"
job() { # job <id> <session name> <state>: a Claude job under DC_CLAUDE_HOME
    mkdir -p "$DC_CLAUDE_HOME/jobs/$1"
    jq -nc --arg n "$2" --arg s "$3" '{name: $n, state: $s}' > "$DC_CLAUDE_HOME/jobs/$1/state.json"
}

# row <key> <value>: a Run row.
row() { jq -nc --arg k "$1" --arg v "$2" '{key: $k, value: $v, set_by: "lane-v1", set: "2026-09-26T08:00Z"}'; }
# record <run-rows-json>: two live holdings, each with a next step, and the Run
# rows given beside the arguments, cap, reports-to, coordinator and role rows.
record() {
    record_json roadmap plugin-system | jq -c --argjson a "$(holding worker-f2)" \
        --argjson b "$(holding worker-f3 '{"unit": "Feature 3", "pull_request": ""}')" \
        --argjson base "[$(row arguments "--roadmap x"),$(row cap 2),$(row reports-to "the human"),$(row coordinator lane-v1),$(row role manager)]" \
        --argjson extra "$1" '.holdings = [$a, $b] | .run = ($base + $extra)
        | .work = [{item: "Feature 2", kind: "holding", who: "worker-f2", next: "x", wakes: "0", updated: "2026-09-26T08:00Z"},
                   {item: "Feature 3", kind: "holding", who: "worker-f3", next: "y", wakes: "0", updated: "2026-09-26T08:00Z"}]'
}
seed() { db_init; seed_session "$SR" "$1"; }
# gate: the handover gate's result, printed and kept in G as "<exit> <gaps>".
gate() {
    bash "$RH" "${RM[@]}" --check >/dev/null 2>"$T/gate"
    G="$? $(awk '/^  [^:]*: / { sub(/^  /, ""); sub(/: .*/, ""); printf "%s%s", s, $0; s = "," }' "$T/gate")"
    echo "     gate: $G"
}

echo "== a record with no pending rows =="
seed "$(record "[$(row told worker-f2)]")"
H=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "the read prints" 0 $?
eq "it reads as before pending rows existed: the same top-level fields" \
    "arguments briefs cap coordinator friction gaps holds host reports_to role rules standing told work workers" \
    "$(printf '%s' "$H" | jq -r 'keys | join(" ")')"
eq "  ... each worker with the same fields" "next phase told unit worker|next phase told unit worker" \
    "$(printf '%s' "$H" | jq -r '[.workers[] | keys | join(" ")] | join("|")')"
gate; eq "  ... and the gate holds on the untold live worker, as before" "1 not-told worker-f3" "$G"
grep -q 'state-stored-set.sh --told worker-f3' "$T/gate" && ok "  ... its fix naming --told" || bad "  ... its fix naming --told" "$(cat "$T/gate")"
grep -q 'state-stored-set.sh --pending worker-f3' "$T/gate" && ok "  ... and --pending" || bad "  ... and --pending" "$(cat "$T/gate")"
grep -q 'state-stored-set.sh --missing worker-f3' "$T/gate" && ok "  ... and --missing" || bad "  ... and --missing" "$(cat "$T/gate")"

echo "== pending =="
seed "$(record "[$(row told worker-f2),$(row pending worker-f3)]")"
gate; eq "a pending worker doesn't hold the gate" "0 " "$G"
eq "  ... and the read names it pending" '["worker-f2"]|["worker-f3"]|worker-f2:false worker-f3:true' \
    "$(bash "$RH" "${RM[@]}" | jq -r '"\(.told | tojson)|\(.pending | tojson)|" + ([.workers[] | "\(.worker):\(.pending // false)"] | join(" "))')"
seed "$(record "[$(row pending worker-f3)]")"
gate; eq "a live worker neither told nor pending still holds it" "1 not-told worker-f2" "$G"

echo "== missing =="
seed "$(record "[$(row told worker-f2),$(row missing worker-f3)]")"
gate; eq "a missing worker doesn't hold the gate" "0 " "$G"
eq "  ... and the read names it missing, with no pending field" '["worker-f3"]|null|worker-f2:false worker-f3:true' \
    "$(bash "$RH" "${RM[@]}" | jq -r '"\(.missing | tojson)|\(.pending | tojson)|" + ([.workers[] | "\(.worker):\(.missing // false)"] | join(" "))')"
seed "$(record "[$(row pending worker-f2),$(row missing worker-f3)]")"
gate; eq "a pending and a missing worker: the gate passes" "0 " "$G"
seed "$(record "[$(row missing worker-f3)]")"
gate; eq "a live worker neither told, pending nor missing still holds it" "1 not-told worker-f2" "$G"

echo "== told =="
seed "$(record "[$(row told worker-f2),$(row told worker-f3)]")"
gate; eq "every live worker told: the gate passes" "0 " "$G"

echo "== clear =="
seed "$(record '[]')"
gate; eq "a new address with no told or pending row holds on every live worker" "1 not-told worker-f2,not-told worker-f3" "$G"
seed "$(record '[]' | jq -c --arg s "$SHA_HEAD" '.holdings[1].verified_head = $s | .holdings[1].pull_request = ""')"
J3=c3c3c3c3 H3=0000ccc3
job "$J3" "worker_f3-$H3" done
gate; eq "a merged holding whose worker has stopped needs neither told nor pending" "1 not-told worker-f2" "$G"
rm -rf "$DC_CLAUDE_HOME/jobs/$J3"

echo "== a verified head and no pull request, its worker live (shirabe#2080) =="
# A worker that continues its unit past a merged pull request keeps the
# Verified head of that merge and a blank Pull request cell until it links
# the next one. Only a worker that has finished makes that pair merged and
# waiting for its teardown.
export DC_CLAUDE_HOME="$T/claude-live"
H3=0000ddd3
job d3d3d3d3 "worker_f3-$H3" working
gate; eq "a live worker with a verified head and no pull request holds the gate with not-told" \
    "1 not-told worker-f2,not-told worker-f3" "$G"
H=$(bash "$RH" "${RM[@]}" 2>"$T/err")
eq "  ... and the read lists it among the live workers" "worker-f2 worker-f3" \
    "$(printf '%s' "$H" | jq -r '[.workers[].worker] | join(" ")')"
seed "$(record '[]' | jq -c --arg s "$SHA_HEAD" '.holdings[1].verified_head = $s | .holdings[1].pull_request = ""
    | .work = [.work[0]]')"
gate; eq "  ... with no Work row it raises no-next-step too" \
    "1 no-next-step Feature 3,not-told worker-f2,not-told worker-f3" "$G"
export DC_CLAUDE_HOME="$T/claude-none"
mkdir -p "$DC_CLAUDE_HOME/jobs"
seed "$(record '[]' | jq -c --arg s "$SHA_HEAD" '.holdings[1].verified_head = $s | .holdings[1].pull_request = ""')"
gate; eq "a worker with no job seen here is not known to have finished: not-told" \
    "1 not-told worker-f2,not-told worker-f3" "$G"
REQ=req-2080
leg_rec() { record '[]' | jq -c --arg s "$SHA_HEAD" --arg r "$REQ" '.holdings[1].verified_head = $s | .holdings[1].pull_request = ""
    | .holdings[1].return_path = "leg \($r):deliver"'; }
mkdir -p "$KOTO_STORE/requests"
jq -nc '{legs: {deliver: {disposition: "open", bound_child: "w"}}}' > "$KOTO_STORE/requests/$REQ.json"
seed "$(leg_rec)"
gate; eq "a leg-bound worker whose leg is still open holds the gate with not-told" \
    "1 not-told worker-f2,not-told worker-f3" "$G"
jq -nc '{legs: {deliver: {disposition: "resolved", result_source: "promoted", result: {status: "success"}}}}' > "$KOTO_STORE/requests/$REQ.json"
seed "$(leg_rec)"
gate; eq "  ... and once its leg is resolved it is merged and waiting for teardown" "1 not-told worker-f2" "$G"
rm -f "$KOTO_STORE/requests/$REQ.json"
export DC_CLAUDE_HOME="$EMPTY_CLAUDE_HOME"


echo "== a message-path worker gone from niwa, or paired by its kept identity =="
# On the message path a merged holding's worker has finished when niwa's
# listing no longer shows it (worker-join.sh wj_liveness reads it gone), or
# when the Claude jobs paired with it by its kept session name are all
# finished, whatever a job matching its topic reads. A listing that shows it,
# or one that can't be read, leaves it live. Run from a niwa workspace made
# here, the listing the testdata/niwa stand-in's.
HWS="$T/ws-handover"
mkdir -p "$HWS/.niwa" && : > "$HWS/.niwa/workspace.toml"
HWS=$(cd -P "$HWS" && pwd -P)
export DC_CLAUDE_HOME="$T/claude-gone"
mkdir -p "$DC_CLAUDE_HOME/jobs"
hrow() { jq -nc --arg s "$1" '{name: ("ws+" + $s), session_name: $s, path: "/p"}'; }
printf '%s\n' "$(hrow worker_f2-''0000aaa2)" | jq -sc . > "$T/h-listing.json"
printf '%s\n' "$(hrow worker_f2-''0000aaa2)" "$(hrow worker_f3-''0000aaa3)" | jq -sc . > "$T/h-listing-both.json"
# keep_f3_id: worker-f3 keeps the session name renamed-0000eee3 beside its
# holding, in the record's holdings key as a write with --identity leaves it.
# The read ends before the write starts: the koto stand-in empties a key's file
# as its add begins, so in one pipeline the add could empty it before the read
# got to it, and the gate then exits 2 on a record it can't read (shirabe#2920).
keep_f3_id() {
    koto context get "$SR" record/holdings > "$T/f3.before" \
        && jq -c 'map(if .worker == "worker-f3" then . + {identity: {session_name: "renamed-0000eee3"}} else . end)' \
            "$T/f3.before" > "$T/f3.after" \
        && koto context add "$SR" record/holdings --from-file "$T/f3.after"
}
merged_rec() { record '[]' | jq -c --arg s "$SHA_HEAD" '.holdings[1].verified_head = $s | .holdings[1].pull_request = ""'; }
# hgate <listing file>: the gate from the workspace, as gate prints it.
hgate() {
    (cd "$HWS" && NIWA_LISTING=$1 bash "$RH" "${RM[@]}" --check >"$T/gate.out" 2>"$T/gate")
    G="$? $(awk '/^  [^:]*: / { sub(/^  /, ""); sub(/: .*/, ""); printf "%s%s", s, $0; s = "," }' "$T/gate")"
    echo "     gate: $G"
}
# heq <case> <want>: eq on the last hgate's result; a failure also prints its
# exit code and everything it wrote, since G holds only the gaps' names.
heq() {
    if [ "$2" = "$G" ]; then ok "$1"; return; fi
    bad "$1" "want [$2], got [$G]
     the gate exited ${G%% *}; its stdout:
$(sed 's/^/       /' "$T/gate.out")
     its stderr:
$(sed 's/^/       /' "$T/gate")"
}
seed "$(merged_rec)"
hgate "$T/h-listing.json"
heq "a merged message-path worker niwa no longer lists has finished" "1 not-told worker-f2"
hgate "$T/h-listing-both.json"
heq "  ... one niwa still lists, with no job seen here, is live" "1 not-told worker-f2,not-told worker-f3"
hgate ""
heq "  ... and one whose listing can't be read is live" "1 not-told worker-f2,not-told worker-f3"
job f3f3f3f3 renamed-0000eee3 done
job f4f4f4f4 worker_f3-''0000eee4 working
seed "$(merged_rec)"
keep_f3_id
hgate "$T/h-listing-both.json"
heq "a merged worker whose job paired by its kept session name finished has finished, a topic match running notwithstanding" \
    "1 not-told worker-f2"
seed "$(merged_rec)"
hgate "$T/h-listing-both.json"
heq "  ... with no kept identity the topic's running job keeps it live" "1 not-told worker-f2,not-told worker-f3"
rm -rf "$DC_CLAUDE_HOME/jobs/""f4f4f4f4"
seed "$(merged_rec | jq -c '.holdings[1].return_path = "leg req-gone:deliver"')"
keep_f3_id
jq -nc '{legs: {deliver: {disposition: "open", bound_child: "w"}}}' > "$KOTO_STORE/requests/req-gone.json"
hgate "$T/h-listing.json"
heq "a leg-bound row still reads its leg: open, it is live whatever niwa and its job say" \
    "1 not-told worker-f2,not-told worker-f3"
rm -f "$KOTO_STORE/requests/req-gone.json"
export DC_CLAUDE_HOME="$EMPTY_CLAUDE_HOME"

echo "== rule rows =="
EVENTS='[{"standing":"s1","kind":"pause","on":"Feature 3","until":"lifted","what":"hold the third lane","owner":"the human","relayed_by":"","set":"2026-09-26T08:00Z"},
 {"standing":"s2","kind":"approval","on":"","until":"","what":"ship the docs first","owner":"the human","relayed_by":"","set":"2026-09-26T08:01Z"}]'
RULE='{"standing":"s3","kind":"rule","on":"","until":"","what":"Read a CI run'"'"'s status at most once a minute.","owner":"","relayed_by":"","set":"2026-09-26T08:02Z","source":"inferred"}'
seed "$(record "[$(row told worker-f2),$(row told worker-f3)]" | jq -c --argjson s "$EVENTS" '.standing = $s')"
H=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "a record whose Standing holds no rule row reads" 0 $?
eq "  ... with no rule_lists key: the same top-level fields as before" \
    "arguments briefs cap coordinator friction gaps holds host reports_to role rules standing told work workers" \
    "$(printf '%s' "$H" | jq -r 'keys | join(" ")')"
seed "$(record "[$(row told worker-f2),$(row told worker-f3)]" | jq -c --argjson s "$EVENTS" --argjson r "$RULE" '.standing = $s + [$r]')"
H2=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "the same record with a rule row reads" 0 $?
eq "  ... with rule_lists, its inferred row awaiting confirmation" "awaiting-confirmation:s3 superseded: asserted-reversal: authorized-by:" \
    "$(printf '%s' "$H2" | jq -r '[.rule_lists[] | "\(.list):\([.rows[].standing] | join(","))"] | join(" ")')"
eq "  ... and everything else as the record without it reads" "$(printf '%s' "$H" | jq -cS .)" "$(printf '%s' "$H2" | jq -cS 'del(.rule_lists)')"

echo "== the role =="
# docs/designs/DESIGN-coordinator-named-roles.md, Decision 1: the role is
# printed, and a record without it holds the gate on no-role.
seed "$(record "[$(row told worker-f2),$(row told worker-f3)]" | jq -c '.run = [.run[] | select(.key != "role")]')"
eq "a record with no role row prints role null" null "$(bash "$RH" "${RM[@]}" 2>"$T/err" | jq -c .role)"
gate; eq "  ... and the gate holds on no-role" "1 no-role" "$G"
grep -qxF '  no-role: state-stored-set.sh --run role <manager|director> --by <who named it>' "$T/gate" \
    && ok "  ... its fix the set-once writer's --run role" || bad "  ... its fix the set-once writer's --run role" "$(cat "$T/gate")"
for r in manager director; do
    seed "$(record "[$(row told worker-f2),$(row told worker-f3)]" | jq -c --arg r "$r" '.run |= map(if .key == "role" then .value = $r else . end)')"
    eq "a record whose role row reads $r prints it" "\"$r\"" "$(bash "$RH" "${RM[@]}" 2>"$T/err" | jq -c .role)"
    gate; eq "  ... and the gate lists no no-role" "0 " "$G"
done
seed "$(record "[$(row told worker-f2),$(row told worker-f3)]" | jq -c '.run = [.run[] | select(.key != "reports-to")]')"
bash "$RH" "${RM[@]}" --check >/dev/null 2>"$T/gate"
grep -qF 'no-reports-to: state-stored-set.sh --run reports-to "<name>[ at <address>]" --by <who>' "$T/gate" \
    && ok "the no-reports-to fix names <name>[ at <address>]" || bad "the no-reports-to fix names <name>[ at <address>]" "$(cat "$T/gate")"
gate; eq "  ... and a record with no reports-to row lists no-reports-to alone" "1 no-reports-to" "$G"

echo "== reports-to-unsourced =="
# The design's Decision 5: a reports-to row naming a session, `<name> at
# <address>`, holds the gate unless the run's session holds a dispatched-by
# link to the address or a Standing row names it; a person's name names no
# session.
told_both="[$(row told worker-f2),$(row told worker-f3)]"
with_rt() { record "$told_both" | jq -c --arg v "$1" '.run |= map(if .key == "reports-to" then .value = $v else . end)'; }
seed "$(record "$told_both")"
gate; eq "a reports-to naming a person, the human, lists neither reports-to gap" "0 " "$G"
seed "$(with_rt "director at coord-lead")"
gate; eq "a reports-to naming a session with no link and no Standing row lists reports-to-unsourced" "1 reports-to-unsourced" "$G"
grep -qF 'reports-to-unsourced: state-stored-set.sh --run reports-to "director at coord-lead" --inferred "Report to coord-lead: worked out from <where>, not given in the brief" --by <you>' "$T/gate" \
    && ok "  ... its fix the --inferred write" || bad "  ... its fix the --inferred write" "$(cat "$T/gate")"
# The address is a Claude session's name, and a dispatched-by link takes a
# koto session's: a link to the address replaces the dispatcher koto records
# itself and can keep the run's questions from it, so the fix never offers one.
if grep -qF 'koto session link' "$T/gate"; then
    bad "  ... and the fix doesn't offer to link the run to the address" "$(cat "$T/gate")"
else
    ok "  ... and the fix doesn't offer to link the run to the address"
fi
# coordinate.md's directives give the same advice.
if grep -qF 'reports-to-unsourced' "$HERE/../koto-templates/coordinate.md" \
    && ! grep -qF 'koto session link' "$HERE/../koto-templates/coordinate.md"; then
    ok "  ... and the coordinate template doesn't offer the link either"
else
    bad "  ... and the coordinate template doesn't offer the link either" \
        "$(grep -nF 'koto session link' "$HERE/../koto-templates/coordinate.md")"
fi
printf '{}' | koto context add "$SR" koto/links/dispatched-by/coord-lead
gate; eq "  ... a dispatched-by link to the address clears it" "0 " "$G"
koto context remove "$SR" koto/links/dispatched-by/coord-lead
printf '{}' | koto context add "$SR" koto/links/dispatched-by/coord-other
gate; eq "  ... a link to another session doesn't" "1 reports-to-unsourced" "$G"
koto context remove "$SR" koto/links/dispatched-by/coord-other
for c in "a rule row's What|{\"standing\":\"s1\",\"kind\":\"rule\",\"on\":\"\",\"until\":\"\",\"what\":\"Report to coord-lead.\",\"owner\":\"\",\"relayed_by\":\"\",\"set\":\"2026-09-26T08:00Z\",\"source\":\"inferred\"}" \
    "an event row's Relayed by|{\"standing\":\"s1\",\"kind\":\"approval\",\"on\":\"\",\"until\":\"\",\"what\":\"ship the docs first\",\"owner\":\"the human\",\"relayed_by\":\"coord-lead\",\"set\":\"2026-09-26T08:00Z\"}"; do
    seed "$(with_rt "director at coord-lead" | jq -c --argjson r "${c#*|}" '.standing = [$r]')"
    gate; eq "  ... $(printf '%s' "${c%%|*}") naming the address clears it" "0 " "$G"
done
seed "$(with_rt "director at coord-lead" | jq -c '.standing = [{standing: "s1", kind: "rule", on: "", until: "", what: "Report to coord-leader.", owner: "", relayed_by: "", set: "2026-09-26T08:00Z", source: "inferred"}]')"
gate; eq "  ... a row naming a longer name holding it doesn't" "1 reports-to-unsourced" "$G"

echo "== brief-unrecorded =="
# A run dispatched by a coordinator (a dispatched-by link to its reports-to
# address) whose record/host names no brief gets a report line, which holds
# nothing: the gate's exit and its gaps are as they were.
seed "$(with_rt "director at coord-lead")"
printf '{}' | koto context add "$SR" koto/links/dispatched-by/coord-lead
gate; eq "a dispatched run with no briefs: host key passes the gate, listing no gap" "0 " "$G"
grep -qF 'state-handover: report, holds nothing: brief-unrecorded: record the brief this run was dispatched with: state-stored-set.sh --host briefs:<label>' "$T/gate" \
    && ok "  ... and prints the brief-unrecorded report with its fix" || bad "  ... and prints the brief-unrecorded report with its fix" "$(cat "$T/gate")"
grep -qF 'when it has none, ask whoever dispatched you for the file' "$T/gate" \
    && ok "  ... its fix covering an opener line with no --brief" || bad "  ... its fix covering an opener line with no --brief" "$(cat "$T/gate")"
grep -qF 'this is a report and holds nothing' "$T/gate" && ! grep -q 'gap.*brief-unrecorded' "$T/gate" \
    && ok "  ... calling itself a report, never a gap" || bad "  ... calling itself a report, never a gap" "$(cat "$T/gate")"
eq "  ... the read carries it as reports" "brief-unrecorded" "$(bash "$RH" "${RM[@]}" 2>/dev/null | jq -r '[(.reports // [])[].report] | join(",")')"
printf '%s' '{"briefs:worker": "/srv/briefs/worker.md"}' | koto context add "$SR" record/host
gate; grep -qF 'brief-unrecorded' "$T/gate" && bad "  ... a briefs: host key clears it" "$(cat "$T/gate")" || ok "  ... a briefs: host key clears it"
koto context remove "$SR" koto/links/dispatched-by/coord-lead
seed "$(with_rt "director at coord-lead")"
bash "$RH" "${RM[@]}" --check >/dev/null 2>"$T/gate"
grep -qF 'brief-unrecorded' "$T/gate" && bad "  ... a run with no dispatched-by link gets none" "$(cat "$T/gate")" || ok "  ... a run with no dispatched-by link gets none"
seed "$(record "$told_both")"
eq "  ... nor does one reporting to a person: the read has no reports field" "null" "$(bash "$RH" "${RM[@]}" 2>/dev/null | jq -c '.reports')"

echo "== brief-unread =="
# The design's Decision 10: a brief record/host names, whose digest no Run
# briefs row carries, holds the gate until the intake takes it.
BRIEF="$T/briefs/worker.md"
mkdir -p "$T/briefs"
printf '# Brief: lane\n\n## Decisions already made\n\n- Keep one lane per feature.\n' > "$BRIEF"
if command -v sha256sum > /dev/null 2>&1; then BD=$(sha256sum < "$BRIEF" | cut -d' ' -f1); else BD=$(shasum -a 256 < "$BRIEF" | cut -d' ' -f1); fi
# host_names <json>: record/host as the --host writes leave it.
host_names() { printf '%s' "$1" | koto context add "$SR" record/host; }
seed "$(record "$told_both")"
host_names "$(jq -nc --arg p "$BRIEF" '{"briefs:worker": $p}')"
gate; eq "brief-unread: listed when no briefs row carries the file's digest" "1 brief-unread worker" "$G"
grep -qxF '  brief-unread worker: state-stored-set.sh --intake worker --by <you>' "$T/gate" \
    && ok "  ... its fix exactly the intake" || bad "  ... its fix exactly the intake" "$(cat "$T/gate")"
seed "$(record "[$(row told worker-f2),$(row told worker-f3),$(row briefs "worker sha256:$BD")]")"
host_names "$(jq -nc --arg p "$BRIEF" '{"briefs:worker": $p}')"
gate; eq "brief-unread: not listed for a matching row" "0 " "$G"
seed "$(record "[$(row told worker-f2),$(row told worker-f3),$(row briefs "worker sha256:$(printf '%064d' 0)")]")"
host_names "$(jq -nc --arg p "$BRIEF" '{"briefs:worker": $p}')"
gate; eq "brief-unread: listed for a stale digest" "1 brief-unread worker" "$G"
seed "$(record "$told_both")"
H=$(bash "$RH" "${RM[@]}" 2>"$T/err")
gate; eq "brief-unread: not listed when record/host names no brief" "0 " "$G"
eq "  ... and the read's top-level fields are as before" \
    "arguments briefs cap coordinator friction gaps holds host reports_to role rules standing told work workers" \
    "$(printf '%s' "$H" | jq -r 'keys | join(" ")')"
printf '# Brief: other\n\n## Out of scope\n\n- Leave the docs alone.\n' > "$T/briefs/other.md"
seed "$(record "[$(row told worker-f2),$(row told worker-f3),$(row briefs "worker sha256:$BD")]")"
host_names "$(jq -nc --arg p "$BRIEF" --arg o "$T/briefs/other.md" '{"briefs:worker": $p, "briefs:other": $o}')"
gate; eq "  ... with two briefs named, one taken, the other is listed" "1 brief-unread other" "$G"
seed "$(record "$told_both")"
host_names "$(jq -nc --arg p "$T/briefs/missing.md" '{"briefs:gone": $p}')"
gate; eq "  ... and a brief whose file can't be read raises no gap" "0 " "$G"
cmp -s <(printf '# Brief: lane\n\n## Decisions already made\n\n- Keep one lane per feature.\n') "$BRIEF" \
    && ok "  ... no read edited the brief" || bad "  ... no read edited the brief" "$(cat "$BRIEF")"

echo "== unseen owner answers =="
OLDKEYS="arguments briefs cap coordinator friction gaps holds host reports_to role rules standing told work workers"
seed "$(record "$told_both")"
: > "$UNSEEN_CALLS"
H0=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "a listing with nothing unseen: the read prints" 0 $?
eq "  ... with the fields as before, no unseen key" "$OLDKEYS" "$(printf '%s' "$H0" | jq -r 'keys | join(" ")')"
eq "  ... the listing read in the run's session" "question pending --in $SR" "$(cat "$UNSEEN_CALLS")"
export UNSEEN_FIXTURE="$UNSEEN_DIR/one.json"
H1=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "one owner answer unseen: the read prints" 0 $?
eq "  ... it in a field of its own, with the question's identity and the answer to mark seen" \
    "dfff1914-r/7 coordinate-roadmap-plugin-system-20260926T070000Z:12 loader-pin Pin v2.1.0." \
    "$(printf '%s' "$H1" | jq -r '.unseen[] | "\(.identity) \(.answer) \(.label) \(.text)"')"
eq "  ... each with the listing's fields" "answer id identity label question reading session text time" \
    "$(printf '%s' "$H1" | jq -r '.unseen[0] | keys | join(" ")')"
export UNSEEN_FIXTURE="$UNSEEN_DIR/one-app.json"
eq "  ... one given through an app also names the app" "desk-app program Pin v2.1.0." \
    "$(bash "$RH" "${RM[@]}" 2>"$T/err" | jq -r '.unseen[0] | "\(.program) \(.reading) \(.text)"')"
export UNSEEN_FIXTURE="$UNSEEN_DIR/one.json"
eq "  ... and everything else as the read without it" "$(printf '%s' "$H0" | jq -cS .)" "$(printf '%s' "$H1" | jq -cS 'del(.unseen)')"
: > "$UNSEEN_CALLS"
gate; eq "  ... the gate exits as it does without it: an unseen answer holds nothing" "0 " "$G"
eq "  ... and --check never runs the listing" "" "$(cat "$UNSEEN_CALLS")"
seed "$(record "[$(row told worker-f2)]")"
gate; eq "  ... a gap still holds the gate beside it, as before" "1 not-told worker-f3" "$G"
seed "$(record "$told_both")"
export UNSEEN_EXIT=4
H2=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "a listing that fails: the read still prints" 0 $?
eq "  ... no unseen key, and unseen_error naming the failure" "null|shirabe question pending failed: koto refused: store locked" \
    "$(printf '%s' "$H2" | jq -r '"\(.unseen)|\(.unseen_error)"')"
eq "  ... and no gap from it" "[]" "$(printf '%s' "$H2" | jq -c .gaps)"
gate; eq "  ... the gate passes as before" "0 " "$G"
export UNSEEN_EXIT=0 UNSEEN_FIXTURE="$UNSEEN_DIR/no-list.json"
H3=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "a listing with no unseen list (an older shirabe): the read prints" 0 $?
eq "  ... unseen_error, never an empty list" "null|shirabe question pending printed no unseen list" \
    "$(printf '%s' "$H3" | jq -r '"\(.unseen)|\(.unseen_error | sub(": .*$"; ""))"')"

# None unseen prints no field. Otherwise the list is whole, partly read or not
# read, and the fields say which.
unseen_keys() { jq -r '[keys[] | select(startswith("unseen"))] | join(" ")'; }
eq "none unseen: no field of the listing" "" "$(printf '%s' "$H0" | unseen_keys)"
eq "whole: the list alone" "unseen" "$(printf '%s' "$H1" | unseen_keys)"
eq "a failed listing is said to be unread" "unseen_error unseen_unread true" "$(printf '%s' "$H2" | unseen_keys) $(printf '%s' "$H2" | jq -r .unseen_unread)"
eq "one with no list too" "unseen_error unseen_unread true" "$(printf '%s' "$H3" | unseen_keys) $(printf '%s' "$H3" | jq -r .unseen_unread)"
export UNSEEN_FIXTURE="$UNSEEN_DIR/partly.json"
H4=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "a partly read listing: the read prints" 0 $?
eq "  ... what was read, what wasn't and the error, and no unseen key" \
    "unseen_error unseen_partly_read unseen_unplaced" "$(printf '%s' "$H4" | unseen_keys)"
eq "  ... the answer that wasn't read is named, in the brief's form, and one missing only from answered isn't" \
    '[{"answer":"worker-f2:9","code":"koto_timeout","identity":"8c41d0aa-w/3","label":"cache-size"}]' \
    "$(printf '%s' "$H4" | jq -cS .unseen_unplaced)"
eq "  ... the one that was read has the fields it has in a whole list" "$(printf '%s' "$H1" | jq -cS .unseen)" \
    "$(printf '%s' "$H4" | jq -cS .unseen_partly_read)"
eq "  ... the error is the listing's own" "yes" \
    "$(printf '%s' "$H4" | jq -r 'if .unseen_error | contains("1 of the 2 owner answers") then "yes" else .unseen_error end')"
gate; eq "  ... and it holds nothing" "0 " "$G"
export UNSEEN_FIXTURE="$T/partly.json"
jq '.partly_read.unseen = []' "$UNSEEN_DIR/partly.json" > "$UNSEEN_FIXTURE"
eq "partly read with none read: only the missing one and the error" "unseen_error unseen_unplaced" \
    "$(bash "$RH" "${RM[@]}" 2>"$T/err" | unseen_keys)"
jq '.unplaced = [] ' "$UNSEEN_DIR/partly.json" > "$UNSEEN_FIXTURE"
eq "an error that names nothing as missing: not read, and what was read is still handed on" \
    "unseen_error unseen_partly_read unseen_unread" "$(bash "$RH" "${RM[@]}" 2>"$T/err" | unseen_keys)"
jq '.unplaced[0].answer = null' "$UNSEEN_DIR/partly.json" > "$UNSEEN_FIXTURE"
eq "one that can't name every missing answer: not read" \
    "unseen_error unseen_partly_read unseen_unread" "$(bash "$RH" "${RM[@]}" 2>"$T/err" | unseen_keys)"
jq '.partly_read = null | .unplaced = null' "$UNSEEN_DIR/partly.json" > "$UNSEEN_FIXTURE"
eq "one that read nothing at all: not read" "unseen_error unseen_unread" \
    "$(bash "$RH" "${RM[@]}" 2>"$T/err" | unseen_keys)"

# A session keeps the plugin it started with while an upgrade replaces the
# shirabe it calls. testdata/state-handover-0.75.0.sh is that plugin's script,
# and 0.79.1 shipped the same bytes: a fixed copy nobody updates. It runs here
# beside the current scripts it calls, since what it does with the listing is
# all its own.
OLDP="$T/plugin-0.75.0/skills/coordinate"
mkdir -p "$OLDP/scripts"
ln -s "$HERE/../../../scripts" "$T/plugin-0.75.0/scripts"
ln -s "$HERE/../references" "$OLDP/references"
for f in "$HERE"/*; do ln -s "$f" "$OLDP/scripts/${f##*/}"; done
rm "$OLDP/scripts/state-handover.sh"
cp "$HERE/testdata/state-handover-0.75.0.sh" "$OLDP/scripts/state-handover.sh"
export UNSEEN_FIXTURE="$UNSEEN_DIR/one.json"
eq "0.75.0's script hands on a whole list" "unseen" \
    "$(bash "$OLDP/scripts/state-handover.sh" "${RM[@]}" 2>"$T/err" | unseen_keys)"
export UNSEEN_FIXTURE="$UNSEEN_DIR/partly.json"
eq "  ... and of a partly read one it reports the error and prints no list" "unseen_error" \
    "$(bash "$OLDP/scripts/state-handover.sh" "${RM[@]}" 2>"$T/err" | unseen_keys)"
export UNSEEN_FIXTURE="$T/no-text.json"
jq '.unseen[0] |= (.question = null | .question_error = {code: "koto_timeout", message: "stopped"})' \
    "$UNSEEN_DIR/one.json" > "$UNSEEN_FIXTURE"
eq "  ... and it hands on an answer whose question couldn't be read" "dfff1914-r/7 null" \
    "$(bash "$OLDP/scripts/state-handover.sh" "${RM[@]}" 2>"$T/err" | jq -r '.unseen[] | "\(.identity) \(.question)"')"
eq "  ... which the current one hands on with the reason" \
    '{"identity":"dfff1914-r/7","question":null,"question_error":{"code":"koto_timeout","message":"stopped"}}' \
    "$(bash "$RH" "${RM[@]}" 2>"$T/err" | jq -cS '.unseen[] | {identity, question, question_error}')"
export UNSEEN_FIXTURE="$UNSEEN_DIR/none.json"

echo "== questions open at the run =="
# open/<SR>.json: what koto decisions open --at <the run's session> lists.
QO=0a1b2c3d-c/000000000004
koto_open() { mkdir -p "$KOTO_STORE/decisions/open"; printf '%s' "$1" > "$KOTO_STORE/decisions/open/$SR.json"; }
seed "$(record "$told_both")"
H=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "no question open: the read prints" 0 $?
eq "  ... with the fields as before, no open_questions key" "$OLDKEYS" "$(printf '%s' "$H" | jq -r 'keys | join(" ")')"
gate; eq "  ... and the gate passes" "0 " "$G"
seed "$(record "$told_both")"
koto_open "{\"at\":\"$SR\",\"questions\":[
  {\"identity\":\"$QO\",\"session\":\"deliver-feat-2\",\"time\":\"2026-09-26T06:30:00Z\",\"addressee\":{\"kind\":\"session\",\"name\":\"$SR\"}},
  {\"identity\":\"w9-0000/000000000009\",\"session\":\"$SR\",\"time\":\"2026-09-26T05:00:00Z\",\"addressee\":{\"kind\":\"person\",\"name\":\"owner\"}}],\"v\":1}"
H=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "a question addressed here with no entry: the read prints" 0 $?
eq "  ... it under open_questions, with its raiser, no entry and an age" "$QO deliver-feat-2 null false yes" \
    "$(printf '%s' "$H" | jq -r '.open_questions[] | "\(.identity) \(.raiser) \(.decision) \(.handled) \(if .age_minutes > 0 then "yes" else "no" end)"')"
eq "  ... not one this run raised to a person" 1 "$(printf '%s' "$H" | jq '.open_questions | length')"
eq "  ... and the gap question-unhandled" "question-unhandled $QO" "$(printf '%s' "$H" | jq -r '[.gaps[].gap] | join(",")')"
gate; eq "the gate holds on it" "1 question-unhandled $QO" "$G"
grep -q "^state-handover: open question $QO from deliver-feat-2, open [0-9]* min: no entry\$" "$T/gate" \
    && ok "  ... and lists it with its age" || bad "  ... and lists it with its age" "$(cat "$T/gate")"
grep -q "question-unhandled $QO: open its entry" "$T/gate" && ok "  ... its fix opening the entry" || bad "  ... its fix opening the entry" "$(cat "$T/gate")"
: > "$KOTO_STORE/decisions/open-fail"
bash "$RH" "${RM[@]}" --check >/dev/null 2>"$T/err"; eq "a listing koto can't read: the gate stops (2), never none open" 2 $?
grep -q "cannot read the questions open at this run" "$T/err" && ok "  ... and says so" || bad "  ... and says so" "$(cat "$T/err")"
rm -f "$KOTO_STORE/decisions/open-fail" "$KOTO_STORE/decisions/open/$SR.json"

echo "== misbehavior findings this run opened =="
# One bounded search of the host's findings (misbehavior.sh read --owed); the
# stand-in's searches find none. A finding that owes a step is tested in
# findings-owed_test.sh.
seed "$(record "$told_both")"
H=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "no finding owed: the read prints" 0 $?
eq "  ... with the fields as before, no findings key" "$OLDKEYS" "$(printf '%s' "$H" | jq -r 'keys | join(" ")')"
grep -q 'search/issues?q=.*misbehavior' "$GH_DB.calls" && ok "  ... after a search of the host's findings" || bad "  ... after a search of the host's findings" "$(calls)"
gate; eq "  ... and the gate passes" "0 " "$G"
seed "$(record "$told_both")"
db '.fail = [{match: "search/issues", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
gate; eq "a findings read that fails holds the gate as findings-unread, never none owed" "1 findings-unread" "$G"
grep -q 'findings-unread: .*HTTP 502' "$T/gate" && ok "  ... its fix naming the read's error" || bad "  ... its fix naming the read's error" "$(cat "$T/gate")"

echo "== the schema =="
state_json "$(record "[$(row told worker-f2),$(row pending worker-f2)]")" >/dev/null 2>"$T/err"
[ $? -ne 0 ] && grep -q 'both told and pending' "$T/err" && ok "state-schema.jq refuses a worker both told and pending" \
    || bad "state-schema.jq refuses a worker both told and pending" "$(cat "$T/err")"
state_json "$(record "[$(row pending worker-f2),$(row pending worker-f2)]")" >/dev/null 2>"$T/err"
[ $? -ne 0 ] && grep -q 'pending twice' "$T/err" && ok "  ... and a worker pending twice" || bad "  ... and a worker pending twice" "$(cat "$T/err")"
state_json "$(record "[$(row pending plugin/worker)]")" >/dev/null 2>"$T/err"
[ $? -ne 0 ] && grep -q "shape of a path" "$T/err" && ok "  ... and a pending value that isn't a messaging address" || bad "  ... and a pending value that isn't a messaging address" "$(cat "$T/err")"
state_json "$(record "[$(row told worker-f2),$(row missing worker-f2)]")" >/dev/null 2>"$T/err"
[ $? -ne 0 ] && grep -q 'both told and missing' "$T/err" && ok "  ... and a worker both told and missing" || bad "  ... and a worker both told and missing" "$(cat "$T/err")"
state_json "$(record "[$(row pending worker-f2),$(row missing worker-f2)]")" >/dev/null 2>"$T/err"
[ $? -ne 0 ] && grep -q 'both pending and missing' "$T/err" && ok "  ... and a worker both pending and missing" || bad "  ... and a worker both pending and missing" "$(cat "$T/err")"
# A record whose Run key was written around the write core: the reader stops.
seed "$(record "[$(row told worker-f2)]")"
jq -c '. + [{key: "pending", value: "worker-f2", set_by: "lane-v1", set: "2026-09-26T08:00Z"}]' "$KOTO_STORE/context/$SR/record/run" > "$T/run.json" \
    && cp "$T/run.json" "$KOTO_STORE/context/$SR/record/run"
gate; eq "a stored record holding a worker both told and pending doesn't read back: the gate stops (10)" "10 " "$G"
eq "nothing but the findings search reached GitHub" "" "$(calls | grep -v 'search/issues?q=.*misbehavior' | grep -v '^api user$')"

done_tests state-handover_test
