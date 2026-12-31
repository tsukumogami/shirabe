#!/usr/bin/env bash
# state-stored-set_test.sh -- state-stored-set.sh, the one way the stored set's
# sections (Run, Standing, Work) change, and state-handover.sh, which reads
# them and names the gaps.
#
# Covers: --list on a record with none of the sections; Run's keys, a cap and
# arguments, a new coordinator clearing every told row; --run store refused
# as no Run key (65); --told needing a coordinator and refusing a second time;
# a Standing row with owner and relayer, its id, --end removing it, an id never
# reused, and an unreadable entry stream refusing a new id; a person's event
# relayed, owner and relayer named; Work rows for a holding (which also
# records its worker as told on its first row only, not on a later update
# after an address change) and for a local agent, upserted, --done, and a
# holding's row dropped once its holding is gone; a decision row parking a
# unit on an open entry and a follow-up row naming a scoping's pull request,
# their refusals, and a new holding taking both over while the scoping holding
# doesn't; each change told as an
# entry after the write; refusals (a holding row for no holding, a malformed
# cap, a session-shaped address, a private repository on a public host); the
# one-writer rule (state-write.sh changing a section refused); a failed entry
# post after a written state (14); a temporary file that can't be made (2,
# nothing written, the caller's .one left); an assignment (an issue or a release a
# person assigned) and its refusals; a verdict-owed row (a milestone's
# verdict owed) listed and kept by every write, --done leaving it and
# --done --kind verdict-owed and --work --kind verdict-owed refused; a rework
# row kept by other writes, --work --kind rework refused, state-write.sh
# changing or removing it refused, --done --kind rework removing it;
# state-handover.sh's report and gaps (a holding with no next step among
# them); the crash set's rows written in a fresh session with no store row, and
# --host; --pending (its refusals, its row and entry, the gate passing a pending
# worker while holding on an untold one, --told turning it told, a new address
# clearing told and pending, a holding's first Work row never leaving both);
# --missing (its refusals, its row and entry, the gate passing a missing
# worker, --pending refusing one, --told turning it told, a new address
# clearing it, a holding's first Work row dropping it),
# with each gate result printed; the Run `role` row (--run role): written once,
# the same value again exiting 0 with the record byte-identical, a different
# value refused (65) naming both and the row unchanged, a --by over 80
# characters or holding a line break refused, --intervention dispatcher and
# person replacing it (the row's set_by and set, and the entry naming the old
# role, the new one and the source), --intervention with another source or on
# another key a usage error (64) writing nothing, --intervention on no row or
# the same value writing as without it, and a record of about 60,000 bytes
# taking the row. --standing rule: --source with any other kind, a rule with
# no --source or with an --on or --until (64); --owner or --relayed-by on a
# rule, each Source grammar refusal, a What over 400 bytes and a pinned Source
# no Run row holds (65), each writing nothing; a 400-byte What, a pinned
# Source a Run rules row holds and an inferred brief row with no briefs row
# written, with the rule entry. --inferred: with any Run key but reports-to
# and cap, with another mode, twice, empty or with no sentence, a usage error
# (64) that reads and writes nothing; --run reports-to and --run cap without
# it writing as before; with it, the Run row and an inferred rule row in one
# write, told by the run entry and then the rule entry, and a bad cap or a
# What over 400 bytes writing neither. Every record is the session's; nothing
# is written on GitHub.
# --run reports-to's seat: a person's row rewritten to a seat, plain or
# --inferred, a seat's row to another seat or to a person's, and a first row
# naming a seat while an entry went to another, each refused (65) writing
# nothing; a person's row renamed and a new address for the same seat
# written; --intervention person and dispatcher moving the seat, the entry
# naming old, new, source and seat; --intervention with another source or on
# --run cap a usage error (64).
# --intake: without --by, with --what, with --source, with no label or a
# label `-x`, a usage error (64) that reads and writes nothing; a record/host
# with no briefs:<label>, or one naming a relative path, refused (65), and a
# key naming a missing file exiting 2 without naming the path, each writing
# nothing.
#
# Usage: bash skills/coordinate/scripts/state-stored-set_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/test-day.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
RS="$HERE/state-stored-set.sh"
RH="$HERE/state-handover.sh"
RA="$HERE/state-entry.sh"
# --rules may read the session's grant from niwa. A fake niwa goes first on
# PATH, logging its arguments to $T/niwa.calls and printing $T/niwa.answer,
# and no session id is set unless a case sets one, so no niwa on this host is
# ever asked.
mkdir -p "$T/fake-niwa"
cat > "$T/fake-niwa/niwa" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$T/niwa.calls"
cat "$T/niwa.answer"
EOF
chmod +x "$T/fake-niwa/niwa"
printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}' > "$T/niwa.answer"
PATH="$T/fake-niwa:$PATH"
export PATH
# A seeded job's listing row (dispatch-common.sh dc_job_row) comes from a
# stub `claude agents --json --all` that lists nothing, never the host's real
# CLI.
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/claude-cli"
chmod +x "$T/claude-cli"
export DC_CLAUDE_CLI="$T/claude-cli"
unset CLAUDE_CODE_SESSION_ID NIWA_BIN
# Run from the scratch directory, outside any niwa workspace: a record read
# opens worker-join.sh's step, which takes the workspace root above the
# current directory, and a checkout inside a real workspace would have it list
# that workspace through the fake niwa above.
cd "$T" || exit 1

SR=coordinate-roadmap-plugin-system-20260926T070000Z
export RS_SESSION=$SR
RM=(--scope roadmap --name plugin-system --repo "$REPO")
W=("${RM[@]}" --skip-session-checks)
seed() { db_init; seed_session "$SR" "$1"; } # seed <record-json>
live() { session_state "$SR"; }
entries() { bash "$RA" "${RM[@]}" --list; }
gh_writes() { grep -E 'issue (create|edit|close)|pr (create|edit)|comment|--method (POST|PUT|PATCH|DELETE)' "$GH_DB.calls"; }
TWO=$(record_json roadmap plugin-system | jq -c --argjson a "$(holding worker-f2)" \
    --argjson b "$(holding worker-f3 '{"unit": "Feature 3", "pull_request": ""}')" '.holdings = [$a, $b]')

echo "== list =="
seed "$TWO"
eq "--list with none of the sections" '{"run":[],"standing":[],"work":[]}' "$(bash "$RS" "${RM[@]}" --list 2>&1)"
eq "a read writes nothing, and reads nothing on GitHub" "" "$(calls)"
# A Standing row of a kind this plugin doesn't know, as a newer plugin's row
# looks to it: --list passes the schema's refusal on (65), not the missing
# record's 10, so a reader can tell the two apart; a write still refuses 10.
printf '%s' '[{"standing":"s1","kind":"later-kind","on":"","until":"","what":"a row from a later plugin","owner":"the human","relayed_by":"","set":"2026-09-26T09:00Z"}]' \
    | koto context add "$SR" record/standing
SNAP=$(session_snapshot "$SR")
LIST_OUT=$(bash "$RS" "${RM[@]}" --list 2>"$T/err"); rc=$?
eq "--list on a record the schema refuses exits 65" 65 "$rc"
eq "  ... printing nothing on stdout" "" "$LIST_OUT"
grep -q "doesn't read back" "$T/err" && grep -q 'standing.kind: not one of' "$T/err" \
    && ok "  ... with the schema's reason on stderr" || bad "  ... with the schema's reason on stderr" "$(cat "$T/err")"
bash "$RS" "${W[@]}" --run cap 3 --by "the human" >/dev/null 2>"$T/err"
eq "a write (--run cap) against the refused record still exits 10" 10 $?
eq "  ... writing nothing" "$SNAP" "$(session_snapshot "$SR")"
LIST_OUT=$(RS_SESSION=coordinate-roadmap-plugin-system-20260926T060000Z bash "$RS" "${RM[@]}" --list 2>"$T/err"); rc=$?
eq "--list on a session with no record still exits 10" "10 " "$rc $LIST_OUT"
seed "$TWO"

echo "== Run =="
bash "$RS" "${W[@]}" --run arguments "--roadmap docs/roadmaps/ROADMAP-plugin-system.md --cap 2" --by "the human" >/dev/null 2>"$T/err"
eq "arguments are set" 0 $?
bash "$RS" "${W[@]}" --run cap 2 --by "the human" >/dev/null 2>"$T/err"; eq "a cap is set" 0 $?
bash "$RS" "${W[@]}" --run cap 1 --by "the human, via the process owner" >/dev/null 2>"$T/err"; eq "a cap is changed" 0 $?
cap_rows=$(live | jq -r '[.run[] | select(.key == "cap")] | "\(.[0].value) \(.[0].set_by)", length')
eq "  ... one cap row, the new one" "1 the human, via the process owner" "${cap_rows%%$'\n'*}"
eq "  ... and only one" 1 "$(live | jq '[.run[] | select(.key == "cap")] | length')"
bash "$RS" "${W[@]}" --run cap two --by x >/dev/null 2>"$T/err"; eq "a cap that isn't a number is refused" 65 $?
bash "$RS" "${W[@]}" --run told worker-f2 --by x >/dev/null 2>"$T/err"; eq "--run doesn't take told" 64 $?
SNAP=$(session_snapshot "$SR")
bash "$RS" "${W[@]}" --run store session --by "the human" >/dev/null 2>"$T/err"; eq "--run store session is refused as no Run key" 65 $?
grep -q 'store is not a Run key' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
bash "$RS" "${W[@]}" --run store github --by "the human" >/dev/null 2>"$T/err"; eq "  ... and store github" 65 $?
bash "$RS" "${W[@]}" --run store session >/dev/null 2>"$T/err"; eq "  ... even without --by" 65 $?
eq "  ... writing nothing" "$SNAP" "$(session_snapshot "$SR")"
bash "$RS" "${W[@]}" --told worker-f2 --by lane-v1 >/dev/null 2>"$T/err"; eq "--told without a coordinator address is refused" 65 $?
bash "$RS" "${W[@]}" --run coordinator lane-v1 --by lane-v1 >/dev/null 2>"$T/err"; eq "a coordinator address is set" 0 $?
bash "$RS" "${W[@]}" --run coordinator session_0123abcd --by lane-v1 >/dev/null 2>"$T/err"; eq "a session-shaped address is refused" 65 $?
bash "$RS" "${W[@]}" --told worker-f2 --by lane-v1 >/dev/null 2>"$T/err"; eq "a worker is told" 0 $?
bash "$RS" "${W[@]}" --told worker-f2 --by lane-v1 >/dev/null 2>"$T/err"; eq "  ... not twice" 65 $?
bash "$RS" "${W[@]}" --run coordinator lane-v2 --by lane-v2 >/dev/null 2>"$T/err"; eq "a new address is set" 0 $?
eq "  ... and clears every told row" 0 "$(live | jq '[.run[] | select(.key == "told")] | length')"

echo "== Standing =="
bash "$RS" "${W[@]}" --standing answer --what "panels at the head are the cost to cut" --owner "the human" --relayed-by "the process owner" >/dev/null 2>"$T/err"
eq "a standing answer is recorded" 0 $?
eq "  ... with its id, owner and relayer" "s1 answer the human the process owner" \
    "$(live | jq -r '.standing[0] | "\(.standing) \(.kind) \(.owner) \(.relayed_by)"')"
bash "$RS" "${W[@]}" --standing pause --on all --until lifted --what "all lanes, until a resume" --owner "the human" >/dev/null 2>"$T/err"
eq "a pause told directly has no relayer" "s2 []" "$(live | jq -r '.standing[1] | "\(.standing) [\(.relayed_by)]"')"
eq "  ... and keeps its scope and condition" "all lifted" "$(live | jq -r '.standing[1] | "\(.on) \(.until)"')"
bash "$RS" "${W[@]}" --standing pause --what x --owner y >/dev/null 2>"$T/err"; eq "a pause with no --on or --until is usage" 64 $?
bash "$RS" "${W[@]}" --standing pause --on everything --until lifted --what x --owner y >/dev/null 2>"$T/err"; eq "a scope that is no unit is refused by state-schema.jq" 65 $?
bash "$RS" "${W[@]}" --standing pause --on all --until "tomorrow at ten" --what x --owner y >/dev/null 2>"$T/err"; eq "a condition outside the grammar is refused by state-schema.jq" 65 $?
bash "$RS" "${W[@]}" --standing pause --on "acme/secret#4" --until lifted --what x --owner y >/dev/null 2>"$T/err"; eq "a scope naming a private repository is refused" 65 $?
bash "$RS" "${W[@]}" --standing go-ahead --on "Feature 2" --until lifted --what x --owner y >/dev/null 2>"$T/err"; eq "a go-ahead with an --until is usage" 64 $?
bash "$RS" "${W[@]}" --standing answer --on "Feature 2" --what x --owner y >/dev/null 2>"$T/err"; eq "an answer with an --on is usage" 64 $?
bash "$RS" "${W[@]}" --standing rumour --what x --owner y >/dev/null 2>"$T/err"; eq "an unknown kind is refused" 64 $?
bash "$RS" "${W[@]}" --end s2 --by "the human" >/dev/null 2>"$T/err"; eq "a resume ends the pause" 0 $?
eq "  ... the row is gone" "s1" "$(live | jq -r '[.standing[].standing] | join(" ")')"
bash "$RS" "${W[@]}" --standing go-ahead --what "release v0.25.0" --owner "the human" --relayed-by "the process owner" >/dev/null 2>"$T/err"
eq "an ended id is never reused" "s1 s3" "$(live | jq -r '[.standing[].standing] | join(" ")')"
bash "$RS" "${W[@]}" --end s9 --by x >/dev/null 2>"$T/err"; eq "ending an unknown row is refused" 65 $?
# The entries are read to choose the next id; a koto that can't list them by
# prefix refuses (2) rather than risk reusing one.
KOTO_NO_LIST_PREFIX=1 bash "$RS" "${W[@]}" --standing approval --what x --owner y >/dev/null 2>"$T/err"; eq "an unreadable entry stream refuses a new Standing id (2) rather than risk reusing one" 2 $?
eq "  ... and writes nothing" "s1 s3" "$(live | jq -r '[.standing[].standing] | join(" ")')"

echo "== the relay duty: a person's event, relayed =="
bash "$RS" "${W[@]}" --standing answer --what "hold the koto release until the other lane lands" --owner alice --relayed-by lane-v2 >/dev/null 2>"$T/err"
eq "the coordinator relays it, the person as owner and itself as relayer" "answer alice lane-v2" \
    "$(live | jq -r '.standing[-1] | "\(.kind) \(.owner) \(.relayed_by)"')"
entries | jq -e 'any(.[]; .kind == "answer" and (.text | test("Owner: alice\\. Relayed by lane-v2\\.")))' >/dev/null \
    && ok "  ... and its entry says so" || bad "  ... and its entry says so" "$(entries | jq -c 'map(.text)')"

echo "== Work =="
bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next "waiting on the panel at the head" >/dev/null 2>"$T/err"
eq "a holding's next step is recorded" 0 $?
eq "  ... and its worker is recorded as told the current address" "worker-f2 lane-v2" \
    "$(live | jq -r '.run[] | select(.key == "told") | "\(.value) \(.set_by)"')"
bash "$RS" "${W[@]}" --work "Feature 9" --kind holding --who worker-f9 --next x >/dev/null 2>"$T/err"; eq "a holding row for no holding is refused" 65 $?
bash "$RS" "${W[@]}" --work "fix for the ablation check" --kind local-agent --who "local agent" --next "ready report, then the merge" >/dev/null 2>"$T/err"
eq "local-agent work gets a row" 0 $?
bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next "fix round on the panel's finding" >/dev/null 2>"$T/err"
eq "a next step is replaced, not added" "fix round on the panel's finding 2" "$(live | jq -r '"\(.work[] | select(.item == "Feature 2") | .next) \(.work | length)"')"
bash "$RS" "${W[@]}" --done "fix for the ablation check" >/dev/null 2>"$T/err"; eq "--done removes a row" 1 "$(live | jq '.work | length')"
bash "$RS" "${W[@]}" --done nothing >/dev/null 2>"$T/err"; eq "--done on no row is refused" 65 $?
# The holding goes (a teardown, through the holdings writer); the next write drops its row.
live > "$T/now.json"
jq -c 'del(.written) | .holdings = [.holdings[] | select(.worker != "worker-f2")]' "$T/now.json" > "$T/gone.json"
state_json "$(cat "$T/gone.json")" "$(jq -r .written "$T/now.json")" > "$T/gone.state"
bash "$HERE/state-write.sh" "${W[@]}" --state-file "$T/gone.state" >/dev/null 2>"$T/err"; eq "the holding is torn down" 0 $?
bash "$RS" "${W[@]}" --run cap 2 --by "the human" >/dev/null 2>"$T/err"
eq "  ... and the next write drops its Work row" 0 "$(live | jq '(.work // []) | length')"

echo "== entries =="
eq "every change was told as an entry, kinds in order, a torn-down holding's final count last" "run run run run told run answer pause end go-ahead answer work work work work run work" \
    "$(entries | jq -r 'map(.kind) | join(" ")')"
entries | jq -e 'any(.[]; .kind == "pause" and (.text | test("^s2 \\(pause on all, until lifted\\): all lanes")))' >/dev/null \
    && ok "  ... a pause's entry names its scope and condition" || bad "  ... a pause's entry names its scope and condition" "$(entries | jq -c 'map(.text)')"
entries | jq -e '.[0].text | test("^Run arguments set to --roadmap .* by the human\\.$")' >/dev/null && ok "  ... each naming who" || bad "  ... each naming who" "$(entries | jq -r '.[0].text')"
eq "  ... the holding's row left Work with its count" "Feature 2 (worker-f2) left Work after 0 wakes." "$(entries | jq -r '.[-1].text')"
eq "  ... and a holding's row carries a Wakes count, a local agent's 0" "0" "$(live | jq -r '[(.work // [])[] | .wakes] | unique | join(",") | if . == "" then "0" else . end')"

# The parked bound has a Run row like the cap's (shirabe#2106).
bash "$RS" "${W[@]}" --run parked-bound 5 --by "the human" >/dev/null 2>"$T/err"; eq "a parked bound is set" 0 $?
bash "$RS" "${W[@]}" --run parked-bound 4 --by "the human" >/dev/null 2>"$T/err"; eq "a parked bound is changed" 0 $?
eq "  ... one parked-bound row, the new one" "4 1" "$(live | jq -r '[.run[] | select(.key == "parked-bound")] | "\(.[0].value) \(length)"')"
bash "$RS" "${W[@]}" --run parked-bound 0 --by x >/dev/null 2>"$T/err"; eq "a parked bound that isn't a number from 1 to 99 is refused" 65 $?
bash "$RS" "${W[@]}" --run parked-bound 4 --inferred "" --by x >/dev/null 2>"$T/err"; eq "--inferred with --run parked-bound still takes a sentence" 64 $?
# The silence threshold is a Run row too; the pick reads it over 168.
bash "$RS" "${W[@]}" --run silent-hours 2 --by "the human" >/dev/null 2>"$T/err"; eq "a silence threshold is set" 0 $?
bash "$RS" "${W[@]}" --run silent-hours 0 --by "the human" >/dev/null 2>"$T/err"; eq "a silence threshold of 0 is set" 0 $?
eq "  ... one silent-hours row, the new one" "0 1" "$(live | jq -r '[.run[] | select(.key == "silent-hours")] | "\(.[0].value) \(length)"')"
bash "$RS" "${W[@]}" --run silent-hours 1.5 --by x >/dev/null 2>"$T/err"; eq "a silence threshold that isn't a whole number is refused" 65 $?

echo "== a unit parked on a decision, and a follow-up =="
# Entry 4 is open, entry 5 settled; Feature 3 is held by worker-f3.
OPEN4=$(jq -nc '{decision: "4", round: "1", question: "Feature 4: keep the registry?",
    options: "keep -- the sandbox needs it\ndrop -- a static list will do", state: "escalated", verdict: "escalate",
    recommendation: "keep", reason: "the sandbox design assumes it", context: "The context.", problem: "The problem.",
    grounds: "scope", target: "a person", asked: "2026-09-26T07:30Z",
    source: "self [20260925T080000Z raise 3]", updated: "2026-09-26T07:00Z"}')
DONE5=$(jq -nc '{decision: "5", round: "1", question: "Feature 5: in scope?", options: "yes\nno", state: "settled",
    outcome: "yes; reason: the human said so", decided_by: "a person", source: "self [20260925T080000Z raise 4]", updated: "2026-09-26T07:00Z"}')
seed "$(printf '%s' "$TWO" | jq -c --argjson a "$OPEN4" --argjson b "$DONE5" '.decisions = {next: 6, entries: [$a, $b]} | .holdings[1].phase = "scoping"')"
bash "$RS" "${W[@]}" --work "Feature 4" --kind decision --who "decision 4" --next "dispatch once decided" >/dev/null 2>"$T/err"
eq "a unit is parked on an open entry" 0 $?
eq "  ... as a decision row" "Feature 4 decision decision 4" "$(live | jq -r '.work[] | "\(.item) \(.kind) \(.who)"')"
bash "$RS" "${W[@]}" --work "Feature 5" --kind decision --who "decision 5" --next x >/dev/null 2>"$T/err"; eq "a park on a settled entry is refused" 65 $?
bash "$RS" "${W[@]}" --work "Feature 6" --kind decision --who "decision 9" --next x >/dev/null 2>"$T/err"; eq "a park on no entry is refused" 65 $?
bash "$RS" "${W[@]}" --work "release acme/widgets v0.25.0" --kind decision --who "decision 4" --next "cut it once decided" >/dev/null 2>"$T/err"
eq "an assigned release can be parked too" 0 $?
bash "$RS" "${W[@]}" --done "release acme/widgets v0.25.0" --kind decision >/dev/null 2>"$T/err"; eq "  ... and its park removed" 0 $?
bash "$RS" "${W[@]}" --work "Feature 6" --kind decision --who "worker-f6" --next x >/dev/null 2>"$T/err"; eq "a decision row's Who that isn't decision <n> is refused" 65 $?
bash "$RS" "${W[@]}" --work "the registry" --kind decision --who "decision 4" --next x >/dev/null 2>"$T/err"; eq "a decision row whose Item isn't a unit is refused" 65 $?
bash "$RS" "${W[@]}" --work "Feature 3" --kind follow-up --who "acme/widgets#41" --next "/shirabe:execute docs/plans/PLAN-sandbox.md" >/dev/null 2>"$T/err"
eq "a follow-up row sits beside its unit's holding row" 0 $?
bash "$RS" "${W[@]}" --work "Feature 3" --kind holding --who worker-f3 --next "teardown after its scoping merged" >/dev/null 2>"$T/err"
eq "  ... and the unit's holding row doesn't replace it while the holding is the scoping's" "follow-up holding" \
    "$(live | jq -r '[.work[] | select(.item == "Feature 3") | .kind] | sort | join(" ")')"
bash "$RS" "${W[@]}" --work "Feature 3" --kind follow-up --who "#41" --next x >/dev/null 2>"$T/err"; eq "a follow-up's Who that isn't owner/repo#n is refused" 65 $?
bash "$RS" "${W[@]}" --done "Feature 3" --kind holding >/dev/null 2>"$T/err"
eq "--done --kind removes only that kind's row" "follow-up" "$(live | jq -r '[.work[] | select(.item == "Feature 3") | .kind] | join(" ")')"
# Its execution, dispatched as a new holding, takes the follow-up over.
live > "$T/now.json"
jq -c 'del(.written) | .holdings[1] |= (.worker = "worker-f3x" | .phase = "executing")' "$T/now.json" > "$T/f3.json"
state_json "$(cat "$T/f3.json")" "$(jq -r .written "$T/now.json")" > "$T/f3.state"
bash "$HERE/state-write.sh" "${W[@]}" --state-file "$T/f3.state" >/dev/null 2>"$T/err"; eq "the follow-up's execution is dispatched" 0 $?
bash "$RS" "${W[@]}" --work "Feature 3" --kind holding --who worker-f3x --next "executing the plan" >/dev/null 2>"$T/err"
eq "  ... and its holding row replaces the follow-up row" "holding worker-f3x" "$(live | jq -r '[.work[] | select(.item == "Feature 3") | "\(.kind) \(.who)"] | join(",")')"
# A new holding for a parked unit takes over its decision row.
live > "$T/now.json"
jq -c --argjson h "$(holding worker-f4 '{"unit": "Feature 4", "pull_request": ""}')" 'del(.written) | .holdings += [$h]' "$T/now.json" > "$T/f4.json"
state_json "$(cat "$T/f4.json")" "$(jq -r .written "$T/now.json")" > "$T/f4.state"
bash "$HERE/state-write.sh" "${W[@]}" --state-file "$T/f4.state" >/dev/null 2>"$T/err"; eq "the parked unit is dispatched" 0 $?
bash "$RS" "${W[@]}" --work "Feature 4" --kind holding --who worker-f4 --next "report at its first checkpoint" >/dev/null 2>"$T/err"
eq "  ... and its holding row replaces the decision row" "holding worker-f4" "$(live | jq -r '[.work[] | select(.item == "Feature 4") | "\(.kind) \(.who)"] | join(",")')"
# A holding whose Unit cell is `<tag>: <title>` takes over the rows its tag names.
bash "$RS" "${W[@]}" --work "Feature 6" --kind follow-up --who "acme/widgets#60" --next "/shirabe:execute docs/plans/PLAN-six.md" >/dev/null 2>"$T/err"
live > "$T/now.json"
jq -c --argjson h "$(holding worker-f6 '{"unit": "Feature 6: the exporter", "pull_request": ""}')" 'del(.written) | .holdings += [$h]' "$T/now.json" > "$T/f6.json"
state_json "$(cat "$T/f6.json")" "$(jq -r .written "$T/now.json")" > "$T/f6.state"
bash "$HERE/state-write.sh" "${W[@]}" --state-file "$T/f6.state" >/dev/null 2>"$T/err"
bash "$RS" "${W[@]}" --work "Feature 6: the exporter" --kind holding --who worker-f6 --next "executing" >/dev/null 2>"$T/err"
eq "a titled holding row takes over its tag's follow-up row" "Feature 6: the exporter:holding" \
    "$(live | jq -r '[.work[] | select(.item | startswith("Feature 6")) | "\(.item):\(.kind)"] | join(",")')"
eq "  ... and the handover reads the holding's own next step" "executing" \
    "$(bash "$RH" "${RM[@]}" | jq -r '.workers[] | select(.worker == "worker-f6") | .next')"

echo "== a verdict-owed row is roadmap-status.sh's =="
# A milestone whose verdict is owed (docs/designs/DESIGN-milestone-verdicts.md):
# listed and kept by every write here, written and removed only by
# roadmap-status.sh.
OWED=$(jq -nc '{item: "Feature 2", kind: "verdict-owed", who: "worker-f2", next: "verdict owed since 2026-09-26", wakes: "0", updated: "2026-09-26T07:00Z"}')
seed "$(printf '%s' "$TWO" | jq -c --argjson o "$OWED" '.work = [$o]')"
eq "--list shows it" "Feature 2 verdict-owed worker-f2" "$(bash "$RS" "${RM[@]}" --list | jq -r '.work[] | "\(.item) \(.kind) \(.who)"')"
bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next "teardown" >/dev/null 2>"$T/err"; eq "a holding row is written beside it" 0 $?
eq "  ... and it stays" "holding verdict-owed" "$(live | jq -r '[.work[] | select(.item == "Feature 2") | .kind] | sort | join(" ")')"
bash "$RS" "${W[@]}" --done "Feature 2" >/dev/null 2>"$T/err"; eq "--done for the unit removes its other rows" 0 $?
eq "  ... and leaves the verdict-owed row" "verdict-owed" "$(live | jq -r '[.work[] | select(.item == "Feature 2") | .kind] | join(" ")')"
bash "$RS" "${W[@]}" --done "Feature 2" >/dev/null 2>"$T/err"; eq "  ... which alone is no row --done can remove" 65 $?
bash "$RS" "${W[@]}" --done "Feature 2" --kind verdict-owed >/dev/null 2>"$T/err"; eq "--done --kind verdict-owed is refused" 65 $?
grep -q 'roadmap-status.sh --confirm' "$T/err" && ok "  ... naming what clears it" || bad "  ... naming what clears it" "$(cat "$T/err")"
bash "$RS" "${W[@]}" --work "Feature 3" --kind verdict-owed --who worker-f3 --next "verdict owed since 2026-09-26" >/dev/null 2>"$T/err"; eq "--work --kind verdict-owed is a usage error" 64 $?
live > "$T/now.json"
jq -c 'del(.written) | .work = [.work[] | select(.kind != "verdict-owed")] | if (.work | length) == 0 then del(.work) else . end' "$T/now.json" > "$T/edit.json"
state_json "$(cat "$T/edit.json")" "$(jq -r .written "$T/now.json")" > "$T/edit.state"
bash "$HERE/state-write.sh" "${W[@]}" --state-file "$T/edit.state" >/dev/null 2>"$T/err"; eq "state-write.sh removing it is refused" 65 $?
grep -q 'only through roadmap-status.sh' "$T/err" && ok "  ... naming its one writer" || bad "  ... naming its one writer" "$(cat "$T/err")"

echo "== a rework row: roadmap-status.sh writes it, --done removes it =="
REWORK=$(jq -nc '{item: "Feature 2", kind: "rework", who: "verdict 1001", next: "Evidence clauses not held: 2. Changes needed: name the skipped plugin", wakes: "0", updated: "2026-09-26T07:00Z"}')
seed "$(printf '%s' "$TWO" | jq -c --argjson r "$REWORK" '.work = [$r]')"
eq "--list shows it" "Feature 2 rework verdict 1001" "$(bash "$RS" "${RM[@]}" --list | jq -r '.work[] | "\(.item) \(.kind) \(.who)"')"
bash "$RS" "${W[@]}" --work "Feature 3" --kind local-agent --who "a local agent" --next "check the docs" >/dev/null 2>"$T/err"; eq "another row is written beside it" 0 $?
eq "  ... and it stays" "rework" "$(live | jq -r '[.work[] | select(.item == "Feature 2") | .kind] | join(" ")')"
bash "$RS" "${W[@]}" --work "Feature 2" --kind rework --who "verdict 1001" --next "Changes needed: x" >/dev/null 2>"$T/err"; eq "--work --kind rework is a usage error" 64 $?
grep -q 'roadmap-status.sh --confirm' "$T/err" && ok "  ... naming its one writer" || bad "  ... naming its one writer" "$(cat "$T/err")"
live > "$T/now.json"
jq -c 'del(.written) | .work = [.work[] | if .kind == "rework" then .next = "Changes needed: nothing" else . end]' "$T/now.json" > "$T/edit.json"
state_json "$(cat "$T/edit.json")" "$(jq -r .written "$T/now.json")" > "$T/edit.state"
bash "$HERE/state-write.sh" "${W[@]}" --state-file "$T/edit.state" >/dev/null 2>"$T/err"; eq "state-write.sh changing its text is refused" 65 $?
grep -q 'written only by roadmap-status.sh --confirm' "$T/err" && ok "  ... naming its one writer" || bad "  ... naming its one writer" "$(cat "$T/err")"
jq -c 'del(.written) | .work = [.work[] | select(.kind != "rework")]' "$T/now.json" > "$T/edit.json"
state_json "$(cat "$T/edit.json")" "$(jq -r .written "$T/now.json")" > "$T/edit.state"
bash "$HERE/state-write.sh" "${W[@]}" --state-file "$T/edit.state" >/dev/null 2>"$T/err"; eq "state-write.sh removing it is refused" 65 $?
bash "$RS" "${W[@]}" --done "Feature 2" --kind rework >/dev/null 2>"$T/err"; eq "--done --kind rework removes it" 0 $?
eq "  ... and only it" "Feature 3 local-agent" "$(live | jq -r '[.work[] | "\(.item) \(.kind)"] | join(",")')"

echo "== one writer =="
seed "$TWO"
bash "$RS" "${W[@]}" --run cap 2 --by "the human" >/dev/null 2>&1
live > "$T/now.json"
jq -c 'del(.written) | .run[0].value = "5"' "$T/now.json" > "$T/edit.json"
state_json "$(cat "$T/edit.json")" "$(jq -r .written "$T/now.json")" > "$T/edit.state"
bash "$HERE/state-write.sh" "${W[@]}" --state-file "$T/edit.state" >/dev/null 2>"$T/err"; eq "another writer changing Run is refused" 65 $?
grep -q 'only through state-stored-set.sh' "$T/err" && ok "  ... naming the one writer" || bad "  ... naming the one writer" "$(cat "$T/err")"

echo "== a public host =="
bash "$RS" "${W[@]}" --standing answer --what "wait for acme/secret#5" --owner "the human" >/dev/null 2>"$T/err"; eq "a private repository in a Standing row is refused" 65 $?
bash "$RS" "${W[@]}" --standing answer --what "wait for acme/gadgets#5" --owner "the human" >/dev/null 2>"$T/err"; eq "a public one is fine" 0 $?

echo "== the entry fails after the write =="
NEXT_ENTRY=$(printf 'record/entries/%06d' $(( $(entries | jq length) + 1 )))
KOTO_FAIL_ADD=$NEXT_ENTRY bash "$RS" "${W[@]}" --run cap 3 --by "the human" >/dev/null 2>"$T/err"; eq "a failed entry write is 14" 14 $?
eq "  ... after the record was written" 3 "$(live | jq -r '.run[] | select(.key == "cap") | .value')"
grep -q 'Run cap set to 3 by the human' "$T/err" && ok "  ... naming the entry to post" || bad "  ... naming the entry to post" "$(cat "$T/err")"

echo "== a temporary file that can't be made (the #922 shape, found in #924's sweep) =="
# The leaving lines' file is the last one made before the write. Unchecked,
# its name was empty: the record was written anyway and the closing
# `rm -f "$LEAVING_FILE" "$LEAVING_FILE.one"` removed .one from the caller's
# directory.
mkdir -p "$T/mkt-bin" "$T/mkt-cwd"
printf '#!/bin/sh\ncase "$*" in *state-stored-set-leaving*) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v mktemp)" > "$T/mkt-bin/mktemp"
chmod +x "$T/mkt-bin/mktemp"
printf 'keep\n' > "$T/mkt-cwd/.one"
BEFORE=$(live | jq -c '.run')
(cd "$T/mkt-cwd" && PATH="$T/mkt-bin:$PATH" bash "$RS" "${W[@]}" --run cap 4 --by "the human" >/dev/null 2>"$T/err")
eq "a temporary file that can't be made is a failed read (2)" 2 $?
eq "  ... before the state is written" "$BEFORE" "$(live | jq -c '.run')"
eq "  ... and the caller's .one is left" keep "$(cat "$T/mkt-cwd/.one" 2>/dev/null)"

echo "== a session name as the address (shirabe#610) =="
seed "$TWO"
bash "$RS" "${W[@]}" --run coordinator lane_owner --by "the human" >/dev/null 2>"$T/err"
eq "an underscored session name is the coordinator's address" 0 $?
bash "$RS" "${W[@]}" --told plugin_api-worker --by lane_owner >/dev/null 2>"$T/err"
eq "  ... and an underscored party is told it" 0 $?
bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next "report at its first checkpoint" >/dev/null 2>"$T/err"
eq "  ... a worker topic's first Work row is still recorded as told" "lane_owner|plugin_api-worker worker-f2" \
    "$(live | jq -r '([.run[] | select(.key == "coordinator") | .value] | join(" ")) + "|" + ([.run[] | select(.key == "told") | .value] | join(" "))')"
bash "$RH" "${RM[@]}" | jq -e '[.gaps[].gap] | index("not-told worker-f2") == null' >/dev/null \
    && ok "  ... and the handover read matches it as told" || bad "  ... and the handover read matches it as told" "$(bash "$RH" "${RM[@]}")"
bash "$RS" "${W[@]}" --run coordinator session_0123abcd --by x >/dev/null 2>"$T/err"; eq "  ... a session_ id is still refused" 65 $?

echo "== an assignment: work a person assigns outside the scope (shirabe#607) =="
seed "$TWO"
bash "$RS" "${W[@]}" --standing assignment --on "acme/widgets#591" --what "pick the review level up front" --owner "the human" >/dev/null 2>"$T/err"
eq "an assigned issue is recorded" 0 $?
eq "  ... with its unit in On" "assignment acme/widgets#591" "$(live | jq -r '.standing[-1] | "\(.kind) \(.on)"')"
bash "$RS" "${W[@]}" --standing assignment --on "release acme/widgets v0.25.0" --what "cut v0.25.0" --owner "the human" >/dev/null 2>"$T/err"
eq "an assigned release is recorded" 0 $?
entries | jq -e 'any(.[]; .kind == "assignment" and (.text | test("\\(assignment on release acme/widgets v0.25.0\\)")))' >/dev/null \
    && ok "  ... and told as an assignment entry" || bad "  ... and told as an assignment entry" "$(entries | jq -c 'map(.text)')"
bash "$RS" "${W[@]}" --standing assignment --what x --owner y >/dev/null 2>"$T/err"; eq "an assignment with no --on is usage" 64 $?
bash "$RS" "${W[@]}" --standing assignment --on "#12" --until lifted --what x --owner y >/dev/null 2>"$T/err"; eq "an assignment with an --until is usage" 64 $?
bash "$RS" "${W[@]}" --standing assignment --on "Feature 2" --what x --owner y >/dev/null 2>"$T/err"; eq "a roadmap feature isn't assigned work: refused by state-schema.jq" 65 $?
bash "$RS" "${W[@]}" --standing assignment --on "acme/secret#4" --what x --owner y >/dev/null 2>"$T/err"; eq "an assignment naming a private repository is refused" 65 $?

echo "== Work: two live holdings on one unit (shirabe#1588) =="
SHARED=$(record_json roadmap plugin-system | jq -c --argjson a "$(holding worker-f2)" \
    --argjson b "$(holding worker-f2b '{"unit": "Feature 2", "pull_request": ""}')" '.holdings = [$a, $b]')
seed "$SHARED"
bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next "build: waiting on the panel" >/dev/null 2>"$T/err"
eq "the first holding's next step is recorded" 0 $?
bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2b --next "design: amend the design" >/dev/null 2>"$T/err"
eq "the second holding's next step is recorded" 0 $?
eq "Work rows for two live holdings on one unit don't overwrite each other" \
    "worker-f2=build: waiting on the panel|worker-f2b=design: amend the design" \
    "$(live | jq -r '[.work[] | select(.item == "Feature 2" and .kind == "holding") | "\(.who)=\(.next)"] | sort | join("|")')"
bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next "build: fix round" >/dev/null 2>"$T/err"
eq "  ... a holding's later write replaces only its own row" \
    "worker-f2=build: fix round|worker-f2b=design: amend the design" \
    "$(live | jq -r '[.work[] | select(.item == "Feature 2" and .kind == "holding") | "\(.who)=\(.next)"] | sort | join("|")')"
H=$(bash "$RH" "${RM[@]}" 2>"$T/err")
eq "  ... and the handover read gives each holding its own next step" "worker-f2=build: fix round|worker-f2b=design: amend the design" \
    "$(printf '%s' "$H" | jq -r '[.workers[] | select(.unit == "Feature 2") | "\(.worker)=\(.next)"] | sort | join("|")')"
printf '%s' "$H" | jq -e '[.gaps[].gap] | all(startswith("no-next-step") | not)' >/dev/null \
    && ok "  ... with no next-step gap" || bad "  ... with no next-step gap" "$(printf '%s' "$H" | jq -c '.gaps')"
bash "$RS" "${W[@]}" --done "Feature 2" --kind holding --who worker-f2b >/dev/null 2>"$T/err"
eq "--done --kind holding --who is taken" 0 $?
eq "  ... and removes only that holding's row" "worker-f2=build: fix round" \
    "$(live | jq -r '[.work[] | select(.item == "Feature 2" and .kind == "holding") | "\(.who)=\(.next)"] | join("|")')"
bash "$RS" "${W[@]}" --done "Feature 2" --kind holding --who worker-f2b >/dev/null 2>"$T/err"
eq "  ... a second time is refused, no row" 65 $?

echo "== the handover read =="
seed "$TWO"
H=$(bash "$RH" "${RM[@]}" 2>"$T/err"); eq "the read prints" 0 $?
eq "an old record has every gap" "no-arguments no-cap no-coordinator no-reports-to no-role no-next-step Feature 2 no-next-step Feature 3" \
    "$(printf '%s' "$H" | jq -r '[.gaps[].gap] | join(" ")')"
eq "  ... a holding with no next step named with its fix" 'state-stored-set.sh --work "Feature 2" --kind holding --who worker-f2 --next "<what happens next>"' \
    "$(printf '%s' "$H" | jq -r '.gaps[] | select(.gap == "no-next-step Feature 2") | .fix')"
bash "$RH" "${RM[@]}" --check >/dev/null 2>"$T/err"; eq "--check fails on gaps" 1 $?
grep -q 'state-stored-set.sh --run cap' "$T/err" && ok "  ... naming the fix" || bad "  ... naming the fix" "$(cat "$T/err")"
bash "$RS" "${W[@]}" --run arguments "--roadmap x --cap 2" --by "the human" >/dev/null 2>&1
bash "$RS" "${W[@]}" --run cap 2 --by "the human" >/dev/null 2>&1
bash "$RS" "${W[@]}" --run reports-to "the human" --by "the human" >/dev/null 2>&1
bash "$RS" "${W[@]}" --run role manager --by "the human" >/dev/null 2>&1
bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next x >/dev/null 2>&1
bash "$RS" "${W[@]}" --run coordinator lane-v2 --by lane-v2 >/dev/null 2>&1
eq "a new address leaves every live worker untold" "no-next-step Feature 3 not-told worker-f2 not-told worker-f3" \
    "$(bash "$RH" "${RM[@]}" | jq -r '[.gaps[].gap] | join(" ")')"
bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next "an update after the new address" >/dev/null 2>&1
eq "a later Work update doesn't mark its worker told the new address" "no-next-step Feature 3 not-told worker-f2 not-told worker-f3" \
    "$(bash "$RH" "${RM[@]}" | jq -r '[.gaps[].gap] | join(" ")')"
bash "$RS" "${W[@]}" --work "Feature 3" --kind holding --who worker-f3 --next y >/dev/null 2>&1
eq "a holding's first Work row does, since its dispatch brief named the address" "not-told worker-f2" \
    "$(bash "$RH" "${RM[@]}" | jq -r '[.gaps[].gap] | join(" ")')"
bash "$RS" "${W[@]}" --told worker-f2 --by lane-v2 >/dev/null 2>&1
bash "$RH" "${RM[@]}" --check >/dev/null 2>"$T/err"; eq "no gaps once each is told and has a next step" 0 $?
# A merged holding (a Verified head, its Pull request cleared) whose worker
# has finished (its Claude job here stopped, shirabe#2080) is exempt.
JD="$T/claude-f3/jobs" H3=0000ccc3
mkdir -p "$JD/c3c3c3c3"
jq -nc --arg n "worker_f3-$H3" '{name: $n, state: "done"}' > "$JD/c3c3c3c3/state.json"
seed "$(printf '%s' "$TWO" | jq -c --arg s "$SHA_HEAD" '.holdings[1].verified_head = $s')"
eq "a merged holding needs no next step" "no-arguments no-cap no-coordinator no-reports-to no-role no-next-step Feature 2" \
    "$(DC_CLAUDE_HOME="$T/claude-f3" bash "$RH" "${RM[@]}" | jq -r '[.gaps[].gap] | join(" ")')"
# PRD R15: a live holding whose leg names a request this host's store doesn't
# hold (the run was imported here) holds the gate until its leg has an end.
seed "$(printf '%s' "$TWO" | jq -c '.holdings[0].return_path = "leg req_1:deliver" | .holdings[1].return_path = "leg req_2:deliver"')"
mkdir -p "$KOTO_STORE/requests"
: > "$KOTO_STORE/requests/req_1.gone"
echo '{"request_id":"req_2","legs":{"deliver":{"disposition":"open"}}}' > "$KOTO_STORE/requests/req_2.json"
eq "a leg whose request isn't here is leg-unclassified; one held here isn't" "leg-unclassified worker-f2" \
    "$(bash "$RH" "${RM[@]}" | jq -r '[.gaps[].gap | select(startswith("leg-"))] | join(" ")')"
fix=$(bash "$RH" "${RM[@]}" | jq -r '.gaps[] | select(.gap == "leg-unclassified worker-f2") | .fix')
grep -q 'reconcile-legs.sh --session <this run> --topic worker-f2 --return-path "leg req_1:deliver"' <<<"$fix" \
    && ok "  ... naming the fix" || bad "  ... naming the fix" "$(bash "$RH" "${RM[@]}" | jq -c .gaps)"
rm -f "$KOTO_STORE/requests/req_1.gone" "$KOTO_STORE/requests/req_2.json"
bash "$RH" "${RM[@]}" >/dev/null 2>&1; eq "a leg whose request can't be read fails the read" 2 $?
rm -rf "$KOTO_STORE/requests"

# A fresh session, as the opener seeds one now: no Run section and no store
# row. Its stored set is read from the run's record/ keys.
SD=coordinate-roadmap-plugin-system-20260926T170000Z
SEN=(env RS_SESSION="$SD")
db_init; seed_session "$SD" "$TWO"
eq "the session holds no store row" "" "$(koto context get "$SD" record/run 2>/dev/null)"
eq "the handover read lists the keys' gaps" "no-arguments no-cap no-coordinator no-reports-to no-role no-next-step Feature 2 no-next-step Feature 3" \
    "$("${SEN[@]}" bash "$RH" "${RM[@]}" | jq -r '[.gaps[].gap] | join(" ")')"
"${SEN[@]}" bash "$RS" "${W[@]}" --run arguments "--roadmap x --cap 2" --by "the human" >/dev/null 2>&1
"${SEN[@]}" bash "$RS" "${W[@]}" --run cap 2 --by "the human" >/dev/null 2>&1
"${SEN[@]}" bash "$RS" "${W[@]}" --run coordinator lane-v2 --by lane-v2 >/dev/null 2>&1
# The lane's log carries REPORTS_TO, empty: the run opened reporting to a person.
log_new "$SD" "$(roadmap_vars plugin-system | jq -c '.REPORTS_TO = ""')"
"${SEN[@]}" bash "$RS" "${W[@]}" --run reports-to "the lane dispatcher at ws-lead" --by "the human" >/dev/null 2>"$T/err"
eq "a reports-to row is written with no store row" 0 $?
rm -f "$KOTO_STORE/sessions/$SD/koto-$SD.state.jsonl" "$KOTO_STORE/sessions/$SD/.seq"
"${SEN[@]}" bash "$RS" "${W[@]}" --run role manager --by "the human" >/dev/null 2>"$T/err"
eq "  ... and a role row" 0 $?
"${SEN[@]}" bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next x >/dev/null 2>&1
"${SEN[@]}" bash "$RS" "${W[@]}" --work "Feature 3" --kind holding --who worker-f3 --next y >/dev/null 2>&1
"${SEN[@]}" bash "$RS" "${W[@]}" --told worker-f2 --by lane-v2 >/dev/null 2>&1
# The reports-to row names ws-lead, the session that dispatched the lane, so
# the run's session holds its dispatched-by link (else reports-to-unsourced).
printf '{}' | koto context add "$SD" koto/links/dispatched-by/ws-lead
"${SEN[@]}" bash "$RH" "${RM[@]}" --check >/dev/null 2>"$T/err" && ok "  ... and the gaps close as state-stored-set.sh writes the keys" \
    || bad "  ... and the gaps close as state-stored-set.sh writes the keys" "$(cat "$T/err")"
"${SEN[@]}" bash "$RS" "${W[@]}" --standing answer --what "panels at the head" --owner "the human" --relayed-by lane-v2 >/dev/null 2>"$T/err"
eq "a Standing row is written" 0 $?
eq "  ... into record/standing" "answer|the human" "$(koto context get "$SD" record/standing | jq -r '.[0] | "\(.kind)|\(.owner)"')"
eq "  ... and read back through the seam" "panels at the head" "$("${SEN[@]}" bash "$RH" "${RM[@]}" | jq -r '.standing[0].what')"

echo "== the crash set (PRD R17) =="
SHA=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
SHB=fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210
"${SEN[@]}" bash "$RS" "${W[@]}" --run rules "skill-rules sha256:$SHA" --by coord >/dev/null 2>"$T/err"; eq "a rules row is written" 0 $?
"${SEN[@]}" bash "$RS" "${W[@]}" --run rules "lane-rules sha256:$SHA" --by coord >/dev/null 2>"$T/err"
"${SEN[@]}" bash "$RS" "${W[@]}" --run rules "skill-rules sha256:$SHB" --by coord >/dev/null 2>"$T/err"
eq "  ... one row per label, a new digest replacing its label's" "lane-rules sha256:$SHA|skill-rules sha256:$SHB" \
    "$("${SEN[@]}" bash "$RH" "${RM[@]}" | jq -r '.rules | sort | join("|")')"
"${SEN[@]}" bash "$RS" "${W[@]}" --run briefs "brief-1 sha256:$SHA" --by coord >/dev/null 2>"$T/err"; eq "a briefs row is written" 0 $?
"${SEN[@]}" bash "$RS" "${W[@]}" --run friction friction-log --by coord >/dev/null 2>"$T/err"; eq "a friction row is written" 0 $?
eq "  ... and the handover read names them" "lane dispatcher at ws-lead|brief-1 sha256:$SHA|friction-log" \
    "$("${SEN[@]}" bash "$RH" "${RM[@]}" | jq -r '"\(.reports_to | sub("^the "; ""))|\(.briefs[0])|\(.friction)"')"
"${SEN[@]}" bash "$RS" "${W[@]}" --run rules "skill-rules sha256:abc" --by coord >/dev/null 2>"$T/err"; eq "a malformed digest is refused" 65 $?
SNAP=$(session_snapshot "$SD")
"${SEN[@]}" bash "$RS" "${W[@]}" --host source_workspace /srv/ws/a --host template_hash "$SHA" --host rules:skill-rules /srv/ws/a/RULES.md > "$T/out" 2>"$T/err"
eq "--host merges into record/host" "0 /srv/ws/a|$SHA|/srv/ws/a/RULES.md" \
    "$? $(koto context get "$SD" record/host | jq -r '"\(.source_workspace)|\(.template_hash)|\(.["rules:skill-rules"])"')"
"${SEN[@]}" bash "$RS" "${W[@]}" --host source_session coordinate-roadmap-plugin-system-20260926T170000Z > /dev/null 2>"$T/err"
eq "  ... keeping what was there" "/srv/ws/a coordinate-roadmap-plugin-system-20260926T170000Z" \
    "$(koto context get "$SD" record/host | jq -r '"\(.source_workspace) \(.source_session)"')"
eq "  ... changing no other key" "$(printf '%s' "$SNAP" | grep -v '^\./host ')" "$(session_snapshot "$SD" | grep -v '^\./host ')"
eq "  ... and the handover read carries it" "/srv/ws/a" "$("${SEN[@]}" bash "$RH" "${RM[@]}" | jq -r '.host.source_workspace')"
eq "  ... and state-read.sh --host prints it" "/srv/ws/a/RULES.md" \
    "$("${SEN[@]}" bash "$HERE/state-read.sh" "${RM[@]}" --host | jq -r '.["rules:skill-rules"]')"
READ=$( ( RS_SESSION=$SD PROG=reader SCOPE=roadmap NAME=plugin-system
    . "$HERE/state-common.sh"; . "$HERE/state-read.sh"; RS_RETRY_PAUSE=0
    rs_record "$T/reader" > /dev/null 2>&1 && jq -cS . "$T/reader" ) )
eq "  ... which the record a reader is handed never holds" "read|" "$([ -n "$READ" ] && echo read)|$(printf '%s' "$READ" | grep -F /srv/ws/a)"
"${SEN[@]}" bash "$RS" "${W[@]}" --host source_workspace relative/path >/dev/null 2>"$T/err"; eq "--host refuses a relative path" 65 $?
"${SEN[@]}" bash "$RS" "${W[@]}" --host template_hash abc >/dev/null 2>"$T/err"; eq "--host refuses a template hash that isn't 64 hex" 65 $?
"${SEN[@]}" bash "$RS" "${W[@]}" --host friction "/srv/gh""p_aaaaaaaaaaaaaaaaaaaaaaaa" >/dev/null 2>"$T/err"; eq "--host refuses a token-shaped string" 65 $?
grep -q 'token-shaped' "$T/err" && ok "  ... naming it" || bad "  ... naming it" "$(cat "$T/err")"
"${SEN[@]}" bash "$RS" "${W[@]}" --host colour blue >/dev/null 2>"$T/err"; eq "--host refuses a key it doesn't know" 64 $?
"${SEN[@]}" bash "$HERE/state-holding.sh" "${W[@]}" --topic worker-f2 --pushed-head "${SHA:0:40}" >/dev/null 2>"$T/err"
eq "the handover read carries a worker's pushed head" "${SHA:0:40}|null" \
    "$("${SEN[@]}" bash "$RH" "${RM[@]}" | jq -r '[.workers[] | .pushed_head | tostring] | join("|")')"
eq "the crash set's rows sit in a Run section with no store row" "" \
    "$(koto context get "$SD" record/run | jq -r '[.[] | select(.key == "store")] | map(.value) | join(" ")')"

echo "== pending: a worker that can't be told yet =="
# gate: the handover gate's result, printed and kept in G as "<exit> <gaps>".
gate() {
    bash "$RH" "${RM[@]}" --check >/dev/null 2>"$T/gate"
    G="$? $(awk '/^  [^:]*: / { sub(/^  /, ""); sub(/: .*/, ""); printf "%s%s", s, $0; s = "," }' "$T/gate")"
    echo "     gate: $G"
}
run_rows() { live | jq -r --arg k "$1" '[.run[] | select(.key == $k) | .value] | join(" ")'; }
seed "$TWO"
bash "$RS" "${W[@]}" --pending worker-f2 --by lane-v3 >/dev/null 2>"$T/err"; eq "--pending without a coordinator address is refused" 65 $?
bash "$RS" "${W[@]}" --pending worker-f2 >/dev/null 2>"$T/err"; eq "--pending without --by is usage" 64 $?
bash "$RS" "${W[@]}" --run arguments "--roadmap x --cap 2" --by "the human" >/dev/null 2>&1
bash "$RS" "${W[@]}" --run cap 2 --by "the human" >/dev/null 2>&1
bash "$RS" "${W[@]}" --run reports-to "the human" --by "the human" >/dev/null 2>&1
bash "$RS" "${W[@]}" --run role manager --by "the human" >/dev/null 2>&1
bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next x >/dev/null 2>&1
bash "$RS" "${W[@]}" --work "Feature 3" --kind holding --who worker-f3 --next y >/dev/null 2>&1
bash "$RS" "${W[@]}" --run coordinator lane-v3 --by lane-v3 >/dev/null 2>&1
gate; eq "a new address: both live workers are not told" "1 not-told worker-f2,not-told worker-f3" "$G"
bash "$RS" "${W[@]}" --pending worker-f2 --by lane-v3 >/dev/null 2>"$T/err"; eq "--pending records a worker" 0 $?
eq "  ... as a pending row for the current address" "worker-f2 lane-v3" \
    "$(live | jq -r '.run[] | select(.key == "pending") | "\(.value) \(.set_by)"')"
eq "  ... told as a pending entry" "pending|worker-f2 can't be told the coordinator's address, lane-v3, yet: it is pending, recorded by lane-v3." \
    "$(entries | jq -r 'last | "\(.kind)|\(.text)"')"
gate; eq "  ... the gate passes the pending worker and still holds on the untold live one" "1 not-told worker-f3" "$G"
eq "  ... and the handover read names it pending" '["worker-f2"]|worker-f2:true worker-f3:false' \
    "$(bash "$RH" "${RM[@]}" | jq -r '"\(.pending | tojson)|" + ([.workers[] | "\(.worker):\(.pending // false)"] | join(" "))')"
bash "$RS" "${W[@]}" --pending worker-f2 --by lane-v3 >/dev/null 2>"$T/err"; eq "  ... not twice" 65 $?
grep -q 'already pending' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
bash "$RS" "${W[@]}" --told worker-f3 --by lane-v3 >/dev/null 2>&1
gate; eq "told: once the other worker is told, the gate passes" "0 " "$G"
bash "$RS" "${W[@]}" --pending worker-f3 --by lane-v3 >/dev/null 2>"$T/err"; eq "--pending refuses a worker already told" 65 $?
bash "$RS" "${W[@]}" --told worker-f2 --by lane-v3 >/dev/null 2>"$T/err"; eq "--told for a pending worker" 0 $?
eq "  ... turns its pending row into a told one" "worker-f3 worker-f2|" "$(run_rows told)|$(run_rows pending)"
gate; eq "  ... and the gate still passes" "0 " "$G"
bash "$RS" "${W[@]}" --pending worker-f4 --by lane-v3 >/dev/null 2>&1
eq "clear: before it, a told and a pending row stand" "worker-f3 worker-f2|worker-f4" "$(run_rows told)|$(run_rows pending)"
bash "$RS" "${W[@]}" --run coordinator lane-v4 --by lane-v4 >/dev/null 2>"$T/err"; eq "  ... a new address is set over them" 0 $?
eq "  ... clearing every told and pending row" "|" "$(run_rows told)|$(run_rows pending)"
gate; eq "  ... so the gate holds on both again" "1 not-told worker-f2,not-told worker-f3" "$G"
bash "$RS" "${W[@]}" --pending worker-f3 --by lane-v4 >/dev/null 2>&1
bash "$RS" "${W[@]}" --done "Feature 3" >/dev/null 2>&1
bash "$RS" "${W[@]}" --work "Feature 3" --kind holding --who worker-f3 --next "dispatched again" >/dev/null 2>"$T/err"
eq "a holding's first Work row for a pending worker records it told, not both" "worker-f3|" "$(run_rows told)|$(run_rows pending)"
gate; eq "  ... and the gate holds only on the untold one" "1 not-told worker-f2" "$G"

echo "== missing: a worker niwa lists no instance for =="
bash "$RS" "${W[@]}" --missing worker-f2 >/dev/null 2>"$T/err"; eq "--missing without --by is usage" 64 $?
bash "$RS" "${W[@]}" --missing worker-f2 --by lane-v4 >/dev/null 2>"$T/err"; eq "--missing records a worker" 0 $?
eq "  ... as a missing row" "worker-f2 lane-v4" \
    "$(live | jq -r '.run[] | select(.key == "missing") | "\(.value) \(.set_by)"')"
eq "  ... told as a missing entry" "missing|niwa on this host listed no instance for worker-f2, so it can't be told the coordinator's address, lane-v4: recorded missing by lane-v4." \
    "$(entries | jq -r 'last | "\(.kind)|\(.text)"')"
gate; eq "  ... the gate passes the missing worker" "0 " "$G"
eq "  ... and the handover read names it missing" '["worker-f2"]|worker-f2:true worker-f3:false' \
    "$(bash "$RH" "${RM[@]}" | jq -r '"\(.missing | tojson)|" + ([.workers[] | "\(.worker):\(.missing // false)"] | join(" "))')"
bash "$RS" "${W[@]}" --missing worker-f2 --by lane-v4 >/dev/null 2>"$T/err"; eq "  ... not twice" 65 $?
grep -q 'already recorded missing' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
bash "$RS" "${W[@]}" --pending worker-f2 --by lane-v4 >/dev/null 2>"$T/err"; eq "--pending refuses a worker already missing" 65 $?
bash "$RS" "${W[@]}" --missing worker-f3 --by lane-v4 >/dev/null 2>"$T/err"; eq "--missing refuses a worker already told" 65 $?
bash "$RS" "${W[@]}" --pending worker-f4 --by lane-v4 >/dev/null 2>&1
bash "$RS" "${W[@]}" --missing worker-f4 --by lane-v4 >/dev/null 2>"$T/err"; eq "--missing refuses a worker already pending" 65 $?
bash "$RS" "${W[@]}" --told worker-f2 --by lane-v4 >/dev/null 2>"$T/err"; eq "--told for a missing worker" 0 $?
eq "  ... turns its missing row into a told one" "worker-f3 worker-f2|" "$(run_rows told)|$(run_rows missing)"
bash "$RS" "${W[@]}" --missing worker-f5 --by lane-v4 >/dev/null 2>&1
bash "$RS" "${W[@]}" --run coordinator lane-v5 --by lane-v5 >/dev/null 2>"$T/err"; eq "clear: a new address is set over a missing row" 0 $?
eq "  ... clearing every told, pending and missing row" "||" "$(run_rows told)|$(run_rows pending)|$(run_rows missing)"
bash "$RS" "${W[@]}" --missing worker-f3 --by lane-v5 >/dev/null 2>&1
bash "$RS" "${W[@]}" --done "Feature 3" >/dev/null 2>&1
bash "$RS" "${W[@]}" --work "Feature 3" --kind holding --who worker-f3 --next "dispatched again" >/dev/null 2>"$T/err"
eq "a holding's first Work row for a missing worker records it told, not both" "worker-f3|" "$(run_rows told)|$(run_rows missing)"
eq "no write in this suite reached GitHub" "" "$(gh_writes)"

echo "== a write's koto calls don't grow with the entries (shirabe#1283) =="
# record/meta keeps standing_used, the highest Standing id the record has
# given out, so no write reads the entries one key at a time: every write mode
# makes the same koto calls on a record with a few entries and with 300 more.
# A record from before standing_used walks its entries once, at its first
# --standing, and records it; a seed and a carry start it.
# filler <session> <first> <count> [<text of the first>]: entries numbered from
# <first>, each plain text unless the first is given.
filler() {
    local d="$KOTO_STORE/context/$1/record/entries" i t
    mkdir -p "$d"
    for ((i = $2; i < $2 + $3; i++)); do
        t="note $i"
        [ "$i" = "$2" ] && [ -n "${4:-}" ] && t=$4
        printf '{"n":%d,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"%s"}' "$i" "$t" > "$d/$(printf '%06d' "$i")"
    done
}
entry_count() { ls "$KOTO_STORE/context/$SR/record/entries" | wc -l | tr -d ' '; }
meta_used() { koto context get "$1" record/meta | jq -c '.standing_used'; }
# fixture <more>: a record with a coordinator, two Standing rows, a holding's
# and a local agent's Work rows and the entries telling them, then <more>
# plain entries.
fixture() {
    seed "$TWO"
    bash "$RS" "${W[@]}" --run coordinator lane-v1 --by lane-v1
    bash "$RS" "${W[@]}" --standing answer --what "panels at the head" --owner "the human"
    bash "$RS" "${W[@]}" --standing approval --what "the release" --owner "the human"
    bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next "the panel"
    bash "$RS" "${W[@]}" --work "docs" --kind local-agent --who "a local agent" --next "the readme"
    filler "$SR" "$(( $(entry_count) + 1 ))" "$1"
}
write_state() { # a state-write.sh write of the live record, one holding's branch changed
    live > "$T/ws-now.json"
    jq -c 'del(.written) | .holdings[0].branch = "feat/y"' "$T/ws-now.json" > "$T/ws-edit.json"
    state_json "$(cat "$T/ws-edit.json")" "$(jq -r .written "$T/ws-now.json")" > "$T/ws.state"
    bash "$HERE/state-write.sh" "${W[@]}" --state-file "$T/ws.state"
}
holding worker-f2 '{"branch": "feat/z"}' > "$T/row.json"
printf 'A note for the record.\n' > "$T/note.txt"
# koto_calls <more> <write...>: the koto calls the write makes on the fixture
# with <more> entries added, or `failed <rc>`.
koto_calls() {
    local more=$1 rc
    shift
    fixture "$more" > /dev/null 2>&1
    : > "$KOTO_STORE/calls"
    "$@" > /dev/null 2> "$T/kc.err"; rc=$?
    [ $rc -eq 0 ] || { echo "failed $rc: $(head -1 "$T/kc.err")"; return; }
    cp "$KOTO_STORE/calls" "$T/kc.calls"
    wc -l < "$KOTO_STORE/calls" | tr -d ' '
}
check_mode() { # check_mode <label> <write...>
    local label=$1 few many
    shift
    few=$(koto_calls 3 "$@")
    many=$(koto_calls 300 "$@")
    case "$few" in ''|*[!0-9]*) bad "$label: the write runs" "$few"; return ;; esac
    eq "$label: the same koto calls with 3 entries more and with 300 ($few)" "$few" "$many"
    eq "  ... reading no entry" 0 "$(grep -c '^context get [^ ]* record/entries/' "$T/kc.calls")"
}
check_mode "--run" bash "$RS" "${W[@]}" --run cap 2 --by "the human"
check_mode "--told" bash "$RS" "${W[@]}" --told worker-f3 --by lane-v1
check_mode "--work" bash "$RS" "${W[@]}" --work "Feature 2" --kind holding --who worker-f2 --next "the fix round"
check_mode "--standing" bash "$RS" "${W[@]}" --standing pause --on all --until lifted --what "a pause" --owner "the human"
check_mode "--end" bash "$RS" "${W[@]}" --end s1 --by "the human"
check_mode "--done" bash "$RS" "${W[@]}" --done docs
check_mode "state-write.sh" write_state
check_mode "state-holding.sh" bash "$HERE/state-holding.sh" "${W[@]}" --topic worker-f2 --row-file "$T/row.json"
check_mode "an entry" bash "$RA" "${RM[@]}" --text-file "$T/note.txt"
fixture 300 > /dev/null 2>&1
bash "$RS" "${W[@]}" --standing pause --on all --until lifted --what "a pause" --owner "the human" >/dev/null 2>&1
eq "the --standing write on 300 entries more gives the next id" "s1 s2 s3" "$(live | jq -r '[.standing[].standing] | join(" ")')"
eq "  ... and raises standing_used to it" 3 "$(meta_used "$SR")"
bash "$RS" "${W[@]}" --end s3 --by "the human" >/dev/null 2>&1
bash "$RS" "${W[@]}" --run cap 2 --by "the human" >/dev/null 2>&1
eq "  ... which --end and every other write keep" 3 "$(meta_used "$SR")"
bash "$RS" "${W[@]}" --standing go-ahead --what "the release" --owner "the human" >/dev/null 2>&1
eq "  ... so the ended s3 is still never reused" "s1 s2 s4" "$(live | jq -r '[.standing[].standing] | join(" ")')"
KOTO_NO_LIST_PREFIX=1 bash "$RS" "${W[@]}" --standing approval --what x --owner y >/dev/null 2>"$T/err"
eq "an entry stream that can't be listed still refuses a new Standing id (2)" 2 $?
eq "  ... and writes nothing" "s1 s2 s4" "$(live | jq -r '[.standing[].standing] | join(" ")')"

# A record from before standing_used: its first --standing reads the entries
# once, then records the id, and the next reads none.
seed "$TWO"
filler "$SR" 1 40 "s7 (pause on all, until lifted): an old pause. Owner: the human."
eq "a record from before standing_used has none" null "$(meta_used "$SR")"
: > "$KOTO_STORE/calls"
bash "$RS" "${W[@]}" --standing answer --what "the scope" --owner "the human" >/dev/null 2>"$T/err"
eq "  ... its first --standing reads every entry once" 40 "$(grep -c '^context get [^ ]* record/entries/' "$KOTO_STORE/calls")"
eq "  ... never reusing an id an entry names" s8 "$(live | jq -r '.standing[-1].standing')"
eq "  ... and records it" 8 "$(meta_used "$SR")"
: > "$KOTO_STORE/calls"
bash "$RS" "${W[@]}" --standing answer --what "the next scope" --owner "the human" >/dev/null 2>"$T/err"
eq "  ... the next --standing reads none" "0 s9" \
    "$(grep -c '^context get [^ ]* record/entries/' "$KOTO_STORE/calls") $(live | jq -r '.standing[-1].standing')"

# A seed into a session with no entry starts it from the seeded rows.
SO=coordinate-roadmap-plugin-system-20260926T180000Z
RS_SESSION=$SO bash "$HERE/state-open.sh" "${RM[@]}" --skip-session-checks --role manager >/dev/null 2>"$T/err"
eq "a record the opener seeds starts standing_used at 0" 0 "$(meta_used "$SO")"

# A carry sets it from the source's entries and rows, as it copies them.
carry() { # carry <from> <to>
    ( PROG=carry SCOPE=roadmap NAME=plugin-system
      . "$HERE/state-common.sh"; . "$HERE/state-read.sh"; . "$HERE/state-write-core.sh"; RS_RETRY_PAUSE=0
      core_carry "$1" "$2" )
}
seed "$TWO"
filler "$SR" 1 30 "s5 (answer): an old answer. Owner: the human."
CT=coordinate-roadmap-plugin-system-20260926T190000Z
carry "$SR" "$CT" > /dev/null 2>"$T/err"
eq "a carry from a record without standing_used sets it from the entries it copies" "0 5" "$? $(meta_used "$CT")"
: > "$KOTO_STORE/calls"
RS_SESSION=$CT bash "$RS" "${W[@]}" --standing answer --what "after the carry" --owner "the human" >/dev/null 2>"$T/err"
eq "  ... so the carried run's first --standing reads no entry" "0 s6" \
    "$(grep -c '^context get [^ ]* record/entries/' "$KOTO_STORE/calls") $(RS_SESSION=$CT bash "$RS" "${RM[@]}" --list | jq -r '.standing[-1].standing')"
CU=coordinate-roadmap-plugin-system-20260926T200000Z
carry "$CT" "$CU" > /dev/null 2>"$T/err"
eq "  ... and a carry keeps the source's own standing_used" "0 6" "$? $(meta_used "$CU")"
printf '{"n":3}' | koto context add "$CU" record/archive/000003
CV=coordinate-roadmap-plugin-system-20260926T210000Z
carry "$CU" "$CV" > /dev/null 2>"$T/err"
eq "a carry copies a decisions entry's archive marker" '0 {"n":3}' "$? $(koto context get "$CV" record/archive/000003)"
printf '{"n":3}' | koto context add "$CV" record/archive/3
carry "$CV" coordinate-roadmap-plugin-system-20260926T220000Z > /dev/null 2>"$T/err"
eq "  ... and refuses a marker misnamed" "65" "$?"
eq "no write in this section reached GitHub" "" "$(gh_writes)"

echo "== rule rows: --rules, the readers, and an unrelated write =="
SD="$HERE/testdata/standing-rules"
SK="$KOTO_STORE/context/$SR/record/standing"
put_standing() { koto context add "$SR" record/standing --from-file "$1"; } # the key, as the file holds it
seed "$TWO"
bash "$RS" "${W[@]}" --standing pause --on "Feature 3" --until lifted --what "hold the third lane" --owner "the human" --relayed-by "the process owner" >/dev/null 2>"$T/err" \
    && bash "$RS" "${W[@]}" --standing approval --what "ship the docs first" --owner "the human" >/dev/null 2>"$T/err"
eq "two event rows are written through --standing" 0 $?
jq -c --slurpfile r "$SD/rule-rows.json" '. + $r[0]' "$SK" > "$T/with-rules.json"
put_standing "$T/with-rules.json"
bash "$RS" "${RM[@]}" --rules > "$T/rules.out" 2>"$T/err"
eq "--rules prints one object per row, in record order" "0 s1 s2 s6 s7 s8 s9" "$? $(jq -r .standing "$T/rules.out" | tr '\n' ' ' | sed 's/ $//')"
eq "  ... each with its class and status" "relayed:in-force relayed:in-force inferred:unconfirmed skill-says:in-force charter:in-force unreadable:unreadable" \
    "$(jq -r '"\(.class):\(.status)"' "$T/rules.out" | tr '\n' ' ' | sed 's/ $//')"
eq "  ... the relayed rows their Owner, the rule rows none" "the human|the human|null|null|null|null" "$(jq -r '.owner // "null"' "$T/rules.out" | tr '\n' '|' | sed 's/|$//')"
eq "  ... and, with no session id, under_session_grant false and session_allows [] on every one, with no read" "false:[] false:[] false:[] false:[] false:[] false:[]|" \
    "$(jq -r '"\(.under_session_grant):\(.session_allows | tojson)"' "$T/rules.out" | tr '\n' ' ' | sed 's/ $//')|$(cat "$T/niwa.calls" 2>/dev/null)"
# From an instance, as this session, under a bound answer granting merge-pr:
# one read, and only the relayed approval (s2) is under the grant; the pause, the
# inferred, pinned and unreadable rows and the skill row citing the host
# rather than the plugin's repository don't.
mkdir -p "$T/inst/.niwa" "$T/inst/repo"; printf '{}' > "$T/inst/.niwa/instance.json"
printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"bound","grant":[{"authority":"merge-pr","sources":["dispatch"]}],"level":"supervised"}' > "$T/niwa.answer"
rm -f "$T/niwa.calls"
GSID=$(printf "%s-%s-%s-%s-%s" 0f1e2d3c 4b5a 6978 8796 a5b4c3d2e1f0)
(cd "$T/inst/repo" && CLAUDE_CODE_SESSION_ID=$GSID bash "$RS" "${RM[@]}" --rules) > "$T/rules.bound" 2>"$T/err"
eq "--rules as a bound session puts the relayed approval alone under the grant" "0 false:[] true:[\"merge-pr\"] false:[] false:[] false:[] false:[]" \
    "$? $(jq -r '"\(.under_session_grant):\(.session_allows | tojson)"' "$T/rules.bound" | tr '\n' ' ' | sed 's/ $//')"
eq "  ... from one read of the session's grant" "authority check -C $(cd "$T/inst" && pwd -P) --session $GSID --json" "$(cat "$T/niwa.calls" 2>/dev/null)"
eq "  ... every other field as without it" "$(jq -c 'del(.under_session_grant, .session_allows)' "$T/rules.out")" "$(jq -c 'del(.under_session_grant, .session_allows)' "$T/rules.bound")"
printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}' > "$T/niwa.answer"
rm -f "$T/niwa.calls"
# Each relayed row names the entry its own --standing wrote: s1's is the
# older of the two, not the newest.
P1=$(jq -r 'select(.standing == "s1") | .pointer.entry' "$T/rules.out")
P2=$(jq -r 'select(.standing == "s2") | .pointer.entry' "$T/rules.out")
eq "a relayed row's pointer names its own entry, in this session" "$SR s1 (pause" "${P1%% *} $(koto context get "$SR" "${P1#* }" | jq -r '.text' | cut -c1-9)"
eq "  ... and the next row its own, a later one" "$SR s2 (approval" "${P2%% *} $(koto context get "$SR" "${P2#* }" | jq -r '.text' | cut -c1-12)"
[ "$P1" != "$P2" ] && ok "  ... two different entries" || bad "  ... two different entries" "$P1 $P2"
bash "$RS" "${RM[@]}" --rules --id s7 --id s2 > "$T/two.out" 2>"$T/err"
eq "--rules --id prints exactly those rows" "0 s2 s7" "$? $(jq -r .standing "$T/two.out" | tr '\n' ' ' | sed 's/ $//')"
bash "$RS" "${RM[@]}" --rules --id s99 > "$T/none.out" 2>"$T/err"; rc=$?
eq "--rules --id of a row the record lacks exits 65 and prints nothing" "65 0" "$rc $(wc -c < "$T/none.out" | tr -d ' ')"
grep -q 's99' "$T/err" && ok "  ... naming it on stderr" || bad "  ... naming it on stderr" "$(cat "$T/err")"
bash "$RS" "${RM[@]}" --rules --id 7 > /dev/null 2>&1; eq "an --id that isn't s<n> is a usage error" 64 $?
bash "$RS" "${RM[@]}" --list --id s7 > /dev/null 2>&1; eq "  ... and --id belongs to --rules alone" 64 $?
bash "$RS" "${RM[@]}" --rules --counts > "$T/counts.out" 2>"$T/err"
eq "--rules --counts prints each class's count, in the fixed order, zeros included" \
    "0 relayed 2|owner-said 0|dispatcher-said 0|inferred 1|skill-says 1|charter 1|unreadable 1" \
    "$? $(tr '\n' '|' < "$T/counts.out" | sed 's/|$//')"
bash "$RS" "${RM[@]}" --rules --counts --id s1 > "$T/counts.out" 2>/dev/null; rc=$?
eq "--rules --counts --id is a usage error, printing nothing on stdout" "64 0" "$rc $(wc -c < "$T/counts.out" | tr -d ' ')"
bash "$RS" "${RM[@]}" --list --counts > /dev/null 2>&1; eq "  ... and --counts belongs to --rules alone" 64 $?
# --rules --kind narrowing: the narrowing rows as --rules prints them, from a
# record that also holds relayed, inferred, skill, pinned and decision rows,
# with no read of an entry, a decision or the grant (shirabe#2987).
jq -c '. + [("merge", "teardown") | {standing: (if . == "merge" then "s10" else "s11" end), kind: "narrowing", on: ., until: "",
    what: "Keep \(.) for the dispatcher.", owner: "", relayed_by: "", set: "2026-10-20T09:04Z", source: ("pinned worker sha256:" + ("3" * 64))}]' \
    "$T/with-rules.json" > "$T/with-narrowing.json"
put_standing "$T/with-narrowing.json"
bash "$RS" "${RM[@]}" --rules > "$T/all.out" 2>"$T/err"
rm -f "$T/niwa.calls"; : > "$KOTO_STORE/calls"
(cd "$T/inst/repo" && CLAUDE_CODE_SESSION_ID=$GSID bash "$RS" "${RM[@]}" --rules --kind narrowing) > "$T/narrowing.out" 2>"$T/err"; rc=$?
eq "--rules --kind narrowing prints the narrowing rows alone" "0 s10 s11" "$rc $(jq -r .standing "$T/narrowing.out" | tr '\n' ' ' | sed 's/ $//')"
eq "  ... each exactly as --rules prints it" "$(jq -c 'select(.kind == "narrowing")' "$T/all.out")" "$(cat "$T/narrowing.out")"
eq "  ... from no read of an entry, a decision or the grant" "0 0 " \
    "$(grep -c 'record/entries' "$KOTO_STORE/calls") $(grep -c '^decisions' "$KOTO_STORE/calls") $(cat "$T/niwa.calls" 2>/dev/null)"
bash "$RS" "${W[@]}" --end s10 --by "the human" > /dev/null 2>"$T/err"
eq "  ... and an ended one is gone" "s11" "$(bash "$RS" "${RM[@]}" --rules --kind narrowing 2>/dev/null | jq -r .standing)"
for f in '(.[] | select(.kind == "narrowing")).source = ""' '(.[] | select(.standing == "s7")).source = ""'; do
    jq -c "$f" "$T/with-narrowing.json" > "$T/broken.json"
    put_standing "$T/broken.json"
    bash "$RS" "${RM[@]}" --rules > /dev/null 2> "$T/full.err"; rc=$?
    bash "$RS" "${RM[@]}" --rules --kind narrowing > "$T/narrowing.out" 2> "$T/err"; rc2=$?
    eq "--rules --kind narrowing refuses a broken row as --rules does ($f)" "65 65 0 $(cat "$T/full.err")" \
        "$rc $rc2 $(wc -c < "$T/narrowing.out" | tr -d ' ') $(cat "$T/err")"
done
put_standing "$T/with-rules.json"
eq "a record with no narrowing row prints nothing, exit 0" "0 " "$(bash "$RS" "${RM[@]}" --rules --kind narrowing 2>/dev/null; echo "$? ")"
for a in "--kind pause" "--kind narrowing --id s1" "--kind narrowing --counts"; do
    # shellcheck disable=SC2086
    bash "$RS" "${RM[@]}" --rules $a > /dev/null 2>&1; eq "--rules $a is a usage error" 64 $?
done
# A rule row whose What reads like a pause holds nothing.
jq '{standing: .}' "$SK" > "$T/st.json"; printf '["Feature 2", "Feature 3"]' > "$T/units.json"
bash "$HERE/pause-read.sh" --standing "$T/st.json" --units "$T/units.json" > "$T/pauses.json" 2>"$T/err"
eq "pause-read.sh lists only the event pause, and none for Feature 2" "s1 null s1" \
    "$(jq -r '"\([.pauses[].standing] | join(",")) \(.covers["Feature 2"]) \(.covers["Feature 3"])"' "$T/pauses.json")"
eq "the handover read lists the event rows and no rule row" "s1 s2" "$(bash "$RH" "${RM[@]}" 2>/dev/null | jq -r '[.standing[].standing] | join(" ")')"
cp "$SK" "$T/before.json"
bash "$RS" "${W[@]}" --run friction friction-log --by "the human" >/dev/null 2>"$T/err"
eq "an unrelated write over rule rows exits 0" 0 $?
cmp -s "$T/before.json" "$SK" && ok "  ... and leaves record/standing byte for byte" || bad "  ... and leaves record/standing byte for byte" "$(cat "$SK")"

# Each malformed rule row is refused by --rules and by the record read,
# naming the row, and changes no key.
for f in owner relayed-by no-source empty-source on decision-11-digits decision-dash-session skill-dotdot skill-39-hex; do
    put_standing "$SD/bad-$f.json"
    SNAP=$(session_snapshot "$SR")
    bash "$RS" "${RM[@]}" --rules > "$T/bad.out" 2> "$T/bad.err"; rc=$?
    bash "$HERE/state-read.sh" "${RM[@]}" --record > "$T/bad2.out" 2> "$T/bad2.err"; rc2=$?
    if [ "$rc $rc2" = "65 65" ] && grep -q 'standing\.s7: ' "$T/bad.err" && grep -q 'standing\.s7: ' "$T/bad2.err" \
        && [ ! -s "$T/bad.out" ] && [ "$SNAP" = "$(session_snapshot "$SR")" ]; then
        ok "a rule row ($f) is refused by --rules and the record read, 65, naming standing.s7, no key changed"
    else
        bad "a rule row ($f) is refused by --rules and the record read, 65, naming standing.s7, no key changed" "$rc $rc2 $(cat "$T/bad.err" "$T/bad2.err")"
    fi
done
put_standing "$SD/standing-today.json"
bash "$HERE/state-read.sh" "${RM[@]}" --record > "$T/rec.out" 2>"$T/err"
eq "the record read prints the record a reader is handed" "0 s1 s2" "$? $(jq -r '[.standing[].standing] | join(" ")' "$T/rec.out")"

# A Standing value as today's release stores it survives an unrelated write
# byte for byte; a blank Source stored as "" is written back without it.
bash "$RS" "${W[@]}" --run friction friction-next --by "the human" >/dev/null 2>"$T/err"
eq "an unrelated write over today's Standing exits 0" 0 $?
cmp -s "$SD/standing-today.json" "$SK" && ok "  ... leaving it byte-identical to the testdata file" || bad "  ... leaving it byte-identical to the testdata file" "$(cat "$SK")"
eq "  ... with no source key" 0 "$(grep -c '"source"' "$SK")"
put_standing "$SD/standing-empty-source.json"
bash "$RS" "${W[@]}" --run friction friction-last --by "the human" >/dev/null 2>"$T/err"
eq "an unrelated write over a row stored with an empty Source exits 0" 0 $?
cmp -s "$SD/standing-today.json" "$SK" && ok "  ... and writes it back with the key left out" || bad "  ... and writes it back with the key left out" "$(cat "$SK")"

echo "== --standing rule: the usage, the Source's grammar, the What's 400 bytes and the Run check =="
# rule_case <label> <exit> <stderr text> <args...>: the write exits so, its
# stderr holding the text, and no key changes.
rule_case() {
    local label=$1 want=$2 msg=$3 snap rc
    shift 3
    snap=$(session_snapshot "$SR")
    bash "$RS" "${W[@]}" "$@" >/dev/null 2>"$T/err"; rc=$?
    if [ "$rc" = "$want" ] && grep -qF -- "$msg" "$T/err" && [ "$snap" = "$(session_snapshot "$SR")" ]; then ok "$label"
    else bad "$label" "exit $rc: $(cat "$T/err")"; fi
}
DA64=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
DB64=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
DC64=cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
C40=0123456789abcdef0123456789abcdef01234567
seed "$(printf '%s' "$TWO" | jq -c --arg v "charter sha256:$DA64" '.run = [{key: "rules", value: $v, set_by: "the human", set: "2026-10-20T08:00Z"}]')"
# R21, R22: --source goes with --standing rule alone.
rule_case "R21. a pause with --source is usage, 64" 64 "--source goes only with --standing rule" \
    --standing pause --on all --until lifted --what x --owner y --source inferred
rule_case "R22. so is a go-ahead with --source" 64 "--source goes only with --standing rule" \
    --standing go-ahead --on "Feature 2" --what x --owner y --source inferred
rule_case "  ... an approval" 64 "--source goes only with --standing rule" --standing approval --what x --owner y --source inferred
rule_case "  ... an answer" 64 "--source goes only with --standing rule" --standing answer --what x --owner y --source inferred
rule_case "  ... and an assignment" 64 "--source goes only with --standing rule" --standing assignment --on "#7" --what x --owner y --source inferred
rule_case "  ... and so is --source on another mode" 64 "--source goes only with --standing rule" --run cap 2 --by x --source inferred
# R29: a rule's own usage.
rule_case "R29. a rule with no --source is usage, 64" 64 "a rule takes --source" --standing rule --what x
rule_case "  ... and one with an empty --source" 64 "a rule takes --source" --standing rule --what x --source ""
rule_case "  ... a rule with an --on" 64 "only a pause, a go-ahead or an assignment takes --on, and only a pause --until" \
    --standing rule --on all --what x --source inferred
rule_case "  ... and one with an --until" 64 "only a pause, a go-ahead or an assignment takes --on, and only a pause --until" \
    --standing rule --until lifted --what x --source inferred
# R30: Owner and Relayed by stay blank on a rule row.
rule_case "R30. a rule with --owner is refused, 65" 65 "a rule row's Owner must be blank, but it reads" \
    --standing rule --what x --owner alice --source inferred
rule_case "  ... and one with --relayed-by" 65 "a rule row's Relayed by must be blank, but it reads" \
    --standing rule --what x --relayed-by bob --source inferred
rule_case "an imported Source is the legacy importer's alone, 64" 64 "an \`imported\` Source is written only by the legacy importer" \
    --standing rule --what x --source "imported acme/widgets#7"
rule_case "a parent Source goes only through --parent-word, 64" 64 "record the parent's word with --parent-word" \
    --standing rule --what x --source "parent sibling-coord"
# R32: the Source's grammar, each refusal naming the row.
for c in "a 39-hex commit|skill acme/widgets docs/x.md ${C40%?}" "a .. segment|doc acme/widgets docs/../x.md $C40" \
    "a path starting with -|skill acme/widgets -x/y.md $C40" "a repository that isn't owner/repo|doc acme docs/x.md $C40" \
    "a bad label|pinned a/b sha256:$DA64" "a digest that isn't sha256|pinned charter md5:$DA64" \
    "inferred brief with no digest|inferred brief x" "an unknown first word|memo from the lead"; do
    rule_case "R32. a Source with ${c%%|*} is refused, 65, naming the row" 65 "refused: standing.s1: the Source " \
        --standing rule --what "Keep one lane per feature." --source "${c#*|}"
done
# R18: the What is measured in bytes.
A400=$(printf '%400s' '' | tr ' ' a)
rule_case "R18. a 401-byte What is refused, 65" 65 "refused: standing.s1: a rule row's What is at most 400 bytes; this one is 401" \
    --standing rule --what "${A400}a" --source inferred
rule_case "  ... and a 400-character one whose last character takes two bytes" 65 \
    "refused: standing.s1: a rule row's What is at most 400 bytes; this one is 401" --standing rule --what "${A400%a}é" --source inferred
bash "$RS" "${W[@]}" --standing rule --what "$A400" --source inferred >/dev/null 2>"$T/err"
eq "  ... while a 400-byte one is written" "0 s1 rule 400" "$? $(live | jq -r '.standing[-1] | "\(.standing) \(.kind) \(.what | utf8bytelength)"')"
# R19, R20: a pinned Source names a Run rules or briefs row; an inferred brief doesn't.
rule_case "R19. a pinned Source no Run row holds is refused, 65" 65 \
    "refused: standing.s2: the Source pins charter sha256:$DB64, which no Run rules or briefs row holds" \
    --standing rule --what "Keep one lane per feature." --source "pinned charter sha256:$DB64"
rule_case "  ... and one naming another label" 65 \
    "refused: standing.s2: the Source pins other sha256:$DA64, which no Run rules or briefs row holds" \
    --standing rule --what "Keep one lane per feature." --source "pinned other sha256:$DA64"
bash "$RS" "${W[@]}" --standing rule --what "Keep one lane per feature." --source "pinned charter sha256:$DA64" >/dev/null 2>"$T/err"
eq "  ... while the Run row's label and digest are written" "0 s2 pinned charter sha256:$DA64" "$? $(live | jq -r '.standing[-1] | "\(.standing) \(.source)"')"
bash "$RS" "${W[@]}" --standing rule --what "Read the brief first." --source "inferred brief worker sha256:$DC64" >/dev/null 2>"$T/err"
eq "R20. an inferred brief row is written on a record with no briefs row" "0 s3 inferred brief worker sha256:$DC64 0" \
    "$? $(live | jq -r '"\(.standing[-1] | "\(.standing) \(.source)") \([.run[] | select(.key == "briefs")] | length)"')"
eq "  ... its row blank in On, Until, Owner and Relayed by, and its entry kind rule" \
    "|||rule s3 (rule): Read the brief first.. Source: inferred brief worker sha256:$DC64." \
    "$(live | jq -r '.standing[-1] | "\(.on)|\(.until)|\(.owner)|\(.relayed_by)"')$(entries | jq -r '.[-1] | "\(.kind) \(.text)"')"
# R25: the event rows' usage is as before.
rule_case "R25. an unknown kind is still usage, 64" 64 "--standing takes pause, go-ahead, approval, answer, assignment or rule" --standing rumour --what x --owner y
rule_case "  ... and an event row with no --owner" 64 "Usage" --standing approval --what x

echo "== a decision Source: the owner's verified standing answer, read through the koto stand-in =="
# testdata/standing-rules/cited/ holds koto's answers for the owner's answers,
# each reading verified: director-a 000000000004 Yes to a question carrying
# the standing mark, whose Yes sets the rule "Merge nothing after Friday
# noon."; manager-a 000000000005 to one carrying none; to the same marked
# question, director-a 000000000006 No (an option setting no rule),
# 000000000007 Yes reversed by a verified reversal, 000000000008 Yes koto
# refused after the fence, 000000000009 Yes koto no longer counts,
# 000000000010 Yes a later answer replaced, 000000000012 Yes an asserted
# reversal names, and manager-a 000000000014 Yes given in a manager;
# director-a 000000000011 Yes to a standing question stored before options
# carried a rule; and director-a 000000000013, a session's settle, which the
# writer ($SR, a session the stand-in lists, with no dispatched-by link and
# no continues link) reaches by no request leg.
mkdir -p "$KOTO_STORE/decisions" && cp -R "$SD/cited/." "$KOTO_STORE/decisions/"
mkdir -p "$KOTO_STORE/sessions/$SR"
RULE_YES="Merge nothing after Friday noon."
rule_case "a decision citing the owner's verified answer to an unmarked question is refused, 65, as inferred" 65 \
    "refused: standing.s4: the Source cites a decision that reads inferred, not owner-said" \
    --standing rule --what "Use SQLite for the build cache." --source "decision manager-a 000000000005"
rule_case "  ... and one citing a decision koto doesn't hold, as unreadable" 65 \
    "refused: standing.s4: the Source cites a decision that reads unreadable, not owner-said" \
    --standing rule --what "Use SQLite for the build cache." --source "decision manager-a 000000000009"
rule_case "  ... naming koto's own why for it" 65 "(koto can't read the decision: koto exited 2 (decisions show))" \
    --standing rule --what "Use SQLite for the build cache." --source "decision manager-a 000000000009"
# Only the chosen option's rule is the owner's word, and only while koto
# reads the answer in effect and governing.
rule_case "the owner's No to the marked question is refused, 65: the option sets no rule" 65 \
    "reads inferred, not owner-said or dispatcher-said (the option the owner chose sets no rule); only the owner's answer that counts on this machine, to a question marked standing, choosing an option whose rule the What says, or a session's decision a request leg of this run reaches, is cited, so write the row as inferred" \
    --standing rule --what "$RULE_YES" --source "decision director-a 000000000006"
rule_case "  ... and so is the owner's Yes to a standing question whose option stores no rule" 65 "(the option the owner chose sets no rule)" \
    --standing rule --what "From now on, the lane that lands a change writes its release note." --source "decision director-a 000000000011"
rule_case "the owner's Yes cited with the question's own text as its What is refused, 65" 65 "(the row's What isn't the rule the chosen option sets)" \
    --standing rule --what "From now on, merge nothing after Friday noon." --source "decision director-a 000000000004"
rule_case "the owner's Yes koto refused after the fence is refused, 65" 65 "(koto reads the answer refused, never in effect)" \
    --standing rule --what "$RULE_YES" --source "decision director-a 000000000008"
rule_case "  ... one koto no longer counts" 65 "(the answer no longer governs its question" \
    --standing rule --what "$RULE_YES" --source "decision director-a 000000000009"
rule_case "  ... one a later answer replaced" 65 "(the answer no longer governs its question" \
    --standing rule --what "$RULE_YES" --source "decision director-a 000000000010"
rule_case "  ... one a verified reversal reversed, as no longer in effect" 65 \
    "the Source cites a decision that reads owner-said, but koto reads it reversed, not in effect" \
    --standing rule --what "$RULE_YES" --source "decision director-a 000000000007"
rule_case "  ... and one an asserted reversal names" 65 "the Source cites a decision that reads owner-said, but koto reads it reversed, not in effect" \
    --standing rule --what "$RULE_YES" --source "decision director-a 000000000012"
rule_case "a session's settle noting the owner is refused, 65, as a session's decision no leg reaches" 65 \
    "reads inferred, not owner-said or dispatcher-said (no request leg of the writer reaches director-a:" \
    --standing rule --what "Use SQLite for the build cache." --source "decision director-a 000000000013"
bash "$RS" "${W[@]}" --standing rule --what "$RULE_YES" --source "decision director-a 000000000004" >/dev/null 2>"$T/err"
eq "a decision citing the owner's verified Yes to a question marked standing, its What the option's rule, is written" "0 s4 decision director-a 000000000004" \
    "$? $(live | jq -r '.standing[-1] | "\(.standing) \(.source)"')"
: > "$KOTO_STORE/calls"
bash "$RS" "${RM[@]}" --rules --id s4 > "$T/cited.out" 2>"$T/err"
eq "  ... and --rules reads it owner-said, in force, nothing to confirm, pointing at the decision" \
    "0 owner-said in-force false director-a 000000000004" "$? $(jq -r '"\(.class) \(.status) \(.confirm) \(.pointer.decision)"' "$T/cited.out")"
eq "  ... through read calls alone: decisions show, then decisions content read of the answer's question" \
    "decisions show director-a 000000000004|decisions content read sid-worker-a/000000000002" \
    "$(grep '^decisions' "$KOTO_STORE/calls" | tr '\n' '|' | sed 's/|$//')"
bash "$RS" "${RM[@]}" --rules --counts > "$T/counts.out" 2>"$T/err"
eq "  ... and --rules --counts counts it under owner-said, the two inferred rows and the Run rules row under inferred" \
    "0 relayed 0|owner-said 1|dispatcher-said 0|inferred 3|skill-says 0|charter 1|unreadable 0" \
    "$? $(tr '\n' '|' < "$T/counts.out" | sed 's/|$//')"
bash "$RS" "${W[@]}" --standing rule --what "merge nothing after friday noon" --source "decision manager-a 000000000014" >/dev/null 2>"$T/err"
eq "the owner's Yes given in a manager is written too, its What the rule under the normalized match" "0 s5 decision manager-a 000000000014" \
    "$? $(live | jq -r '.standing[-1] | "\(.standing) \(.source)"')"

echo "== decision rows read one way everywhere: --rules, --counts, the caps and the handover =="
# Rows citing what the writer refuses, put in the record as a record written
# before these checks could hold them: s6 the owner's No (inferred), s7 the
# reversed Yes (owner-said, superseded), s8 the Yes an asserted reversal
# names, s9 a session's settle (inferred: no leg reaches it), s10 a decision koto doesn't hold
# (unreadable), beside s4 and s5, the owner's Yes in director and in manager.
jq -c --arg w "$RULE_YES" '. + [
    ("director-a 000000000006", "director-a 000000000007", "director-a 000000000012", "director-a 000000000013", "manager-a 000000000099")
    | {standing: "", kind: "rule", on: "", until: "", what: $w, owner: "", relayed_by: "", set: "2026-11-21T10:00Z", source: "decision \(.)"}]
    | to_entries | map(.value + {standing: (if .value.standing == "" then "s\(.key + 1)" else .value.standing end)})' "$SK" > "$T/cited-rows.json"
put_standing "$T/cited-rows.json"
: > "$KOTO_STORE/calls"
bash "$RS" "${RM[@]}" --rules --id s4 --id s5 --id s6 --id s7 --id s8 --id s9 --id s10 > "$T/cited-all.out" 2>"$T/err"
eq "--rules reads each cited decision once, across two sessions" \
    "0 decisions show director-a 000000000004|decisions show director-a 000000000006|decisions show director-a 000000000007|decisions show director-a 000000000012|decisions show director-a 000000000013|decisions show manager-a 000000000014|decisions show manager-a 000000000099" \
    "$? $(grep '^decisions show' "$KOTO_STORE/calls" | LC_ALL=C sort | tr '\n' '|' | sed 's/|$//')"
eq "  ... each row's class, status and confirm" \
    "s4 owner-said in-force false|s5 owner-said in-force false|s6 inferred unconfirmed true|s7 owner-said superseded false|s8 owner-said in-force false|s9 inferred unconfirmed true|s10 unreadable unreadable false" \
    "$(jq -r '"\(.standing) \(.class) \(.status) \(.confirm)"' "$T/cited-all.out" | tr '\n' '|' | sed 's/|$//')"
eq "  ... the superseded and the asserted rows their reversal, the others none" \
    "s4 null|s5 null|s6 null|s7 verified Friday merges are fine again.|s8 asserted A relayed note says Friday merges are fine.|s9 null|s10 null" \
    "$(jq -r '"\(.standing) \(if .reversal == null then "null" else "\(.reversal.standing) \(.reversal.reason)" end)"' "$T/cited-all.out" | tr '\n' '|' | sed 's/|$//')"
eq "  ... and why tells the session's decision no leg reaches from the one koto can't read" \
    "s6 the option the owner chose sets no rule|s9 no request leg of the writer reaches director-a: it is neither a leg's target nor a later member of one's run through koto's supersede fence|s10 koto can't read the decision: koto exited 2 (decisions show)" \
    "$(jq -r 'select(.why != null) | "\(.standing) \(.why)"' "$T/cited-all.out" | tr '\n' '|' | sed 's/|$//')"
printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"bound","grant":[{"authority":"merge-pr","sources":["dispatch"]}],"level":"supervised"}' > "$T/niwa.answer"
(cd "$T/inst/repo" && CLAUDE_CODE_SESSION_ID=$GSID bash "$RS" "${RM[@]}" --rules --id s4 --id s5 --id s6 --id s7 --id s8 --id s9 --id s10) > "$T/cited-bound.out" 2>"$T/err"
eq "under a bound answer, the owner's Yes in director and in manager stand under the grant; the inferred, superseded, asserted and unreadable rows don't" \
    "0 s4:true s5:true s6:false s7:false s8:false s9:false s10:false" \
    "$? $(jq -r '"\(.standing):\(.under_session_grant)"' "$T/cited-bound.out" | tr '\n' ' ' | sed 's/ $//')"
printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}' > "$T/niwa.answer"
rm -f "$T/niwa.calls"
bash "$RS" "${RM[@]}" --rules --counts > "$T/cited-counts.out" 2>"$T/err"
eq "--rules --counts counts each decision row in the class --rules gives it" \
    "0 relayed 0|owner-said 4|dispatcher-said 0|inferred 5|skill-says 0|charter 1|unreadable 1" \
    "$? $(tr '\n' '|' < "$T/cited-counts.out" | sed 's/|$//')"
: > "$KOTO_STORE/calls"
H=$(bash "$RH" "${RM[@]}" 2>"$T/err")
# Reads only: shirabe question pending, which the handover runs, first asks
# `decisions show --help` whether this koto takes the read-deadline flag.
eq "the handover reads the cited decisions as --rules does, once each" 7 "$(grep -c '^decisions show [^-]' "$KOTO_STORE/calls")"
eq "  ... and lists the inferred rows awaiting confirmation, the superseded row and the asserted one, each with its reversal" \
    "awaiting-confirmation:s1,s3,s6,s9 superseded:s7=verified asserted-reversal:s8=asserted authorized-by:" \
    "$(printf '%s' "$H" | jq -r '[.rule_lists[] | "\(.list):\([.rows[] | .standing + (if .reversal then "=\(.reversal.standing)" else "" end)] | join(","))"] | join(" ")')"
# The inferred cap counts a decision row its facts read inferred: 56 bare
# inferred rows beside s1 and s3 make 58, and the No row (s6) and the
# session's settle (s9) make the 60th only when their decisions are read,
# which every write now does.
jq -c '. + [range(56) | {standing: "s\(. + 11)", kind: "rule", on: "", until: "", what: "Keep lane \(.) apart.", owner: "", relayed_by: "",
    set: "2026-11-21T11:00Z", source: "inferred"}]' "$T/cited-rows.json" > "$T/cited-cap.json"
put_standing "$T/cited-cap.json"
bash "$RS" "${RM[@]}" --rules --counts > "$T/cap-counts.out" 2>"$T/err"
eq "with 56 more inferred rows the Standing section reads 60 inferred, the No row and the settle among them, 61 with the Run rules row" "inferred 61" "$(grep '^inferred ' "$T/cap-counts.out")"
rule_case "  ... and a new inferred row is refused at the inferred cap, 65" 65 \
    "the record holds 60 inferred rule rows, the most it keeps; confirm or end one first" \
    --standing rule --what "Keep one more lane apart." --source inferred
rm -rf "$KOTO_STORE/decisions"

echo "== a brief line saying the owner ruled comes in as inferred =="
# A line in a brief that reports an owner's ruling is the brief's text, not
# the owner's answer: the intake takes it as an `inferred brief` row, which
# --rules reads inferred, to confirm, and never under the grant.
seed "$TWO"
mkdir -p "$T/ruled"
printf '## Decisions already made\n\n- The owner ruled: merge nothing after Friday noon.\n' > "$T/ruled/brief.md"
RSUM=$(shasum -a 256 < "$T/ruled/brief.md" | cut -d' ' -f1)
bash "$RS" "${W[@]}" --host briefs:ruled "$T/ruled/brief.md" --host briefs-digest:ruled "sha256:$RSUM" >/dev/null 2>"$T/err" \
    && bash "$RS" "${W[@]}" --intake ruled --by coord >/dev/null 2>"$T/err"
eq "the intake takes the line" "0 s1 inferred brief ruled sha256:$RSUM" "$? $(live | jq -r '.standing[-1] | "\(.standing) \(.source)"')"
printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"bound","grant":[{"authority":"merge-pr","sources":["dispatch"]}],"level":"supervised"}' > "$T/niwa.answer"
(cd "$T/inst/repo" && CLAUDE_CODE_SESSION_ID=$GSID bash "$RS" "${RM[@]}" --rules --id s1) > "$T/ruled.out" 2>"$T/err"
eq "  ... and --rules reads it inferred, to confirm, never under a bound answer's grant" "0 inferred unconfirmed true false []" \
    "$? $(jq -r '"\(.class) \(.status) \(.confirm) \(.under_session_grant) \(.session_allows | tojson)"' "$T/ruled.out")"
printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}' > "$T/niwa.answer"
rm -f "$T/niwa.calls"

echo "== --inferred: a worked-out reports-to or cap and its rule row =="
# The design's Decision 5: --inferred goes only with --run reports-to and
# --run cap, once and not empty, a usage error (64) made before anything is
# read (no koto call, no forge read) or written.
seed "$TWO"
# usage_case <label> <stderr text> <args...>: 64, the text on stderr, no koto
# or gh call, and no key changed.
usage_case() {
    local label=$1 msg=$2 snap rc
    shift 2
    snap=$(session_snapshot "$SR")
    : > "$KOTO_STORE/calls"; reset_calls
    bash "$RS" "${W[@]}" "$@" >/dev/null 2>"$T/err"; rc=$?
    if [ "$rc" = 64 ] && grep -qF -- "$msg" "$T/err" && [ ! -s "$KOTO_STORE/calls" ] && [ ! -s "$GH_DB.calls" ] \
        && [ "$snap" = "$(session_snapshot "$SR")" ]; then ok "$label"
    else bad "$label" "exit $rc: $(cat "$T/err") koto: $(cat "$KOTO_STORE/calls") gh: $(calls)"; fi
}
ONLY="--inferred goes only with --run reports-to or --run cap"
for k in "arguments|--roadmap x" "coordinator|lane-v1" "rules|notes sha256:$DA64" "briefs|worker sha256:$DA64" "friction|rules-friction" "role|manager"; do
    usage_case "--inferred with --run ${k%%|*} is usage, 64, nothing read or written" "$ONLY" --run "${k%%|*}" "${k#*|}" --by x --inferred "Worked out."
done
usage_case "  ... with --standing rule" "$ONLY" --standing rule --what "Keep one lane per feature." --source inferred --inferred "Worked out."
usage_case "  ... with --told" "$ONLY" --told worker-f2 --by x --inferred "Worked out."
usage_case "  ... with --rules" "$ONLY" --rules --inferred "Worked out."
usage_case "  ... given twice" "Usage" --run cap 2 --by x --inferred "Worked out." --inferred "Worked out again."
usage_case "  ... empty" "--inferred takes the reading's sentence" --run reports-to "director at coord-lead" --by x --inferred ""
usage_case "  ... or with no sentence" "Usage" --run cap 2 --by x --inferred
# Without --inferred a Run write is as it was: one row, one run entry, no
# Standing row. The run's log carries REPORTS_TO, the seat a bare name or no
# row stands for.
log_new "$SR" "$(roadmap_vars plugin-system | jq -c '.REPORTS_TO = ""')"
seed "$TWO"
N_BEFORE=$(entries | jq length)
bash "$RS" "${W[@]}" --run reports-to "director at coord-lead" --by x >/dev/null 2>"$T/err"
eq "--run reports-to without --inferred writes the Run row alone, told in one run entry" \
    "0 director at coord-lead|0|1|run Run reports-to set to director at coord-lead by x." \
    "$? $(live | jq -r '"\([.run[] | select(.key == "reports-to") | .value][0])|\((.standing // []) | length)"')|$(entries | jq -r --argjson n "$N_BEFORE" '"\(length - $n)|\(.[-1].kind) \(.[-1].text)"')"
bash "$RS" "${W[@]}" --run cap 3 --by x >/dev/null 2>"$T/err"
eq "  ... and so does --run cap" "0 3|0" "$? $(live | jq -r '"\([.run[] | select(.key == "cap") | .value][0])|\((.standing // []) | length)"')"
# With it, one write holds both rows, and two entries tell them.
seed "$TWO"
N_BEFORE=$(entries | jq length)
bash "$RS" "${W[@]}" --run reports-to "director at coord-lead" --inferred "Report to coord-lead: worked out from the session that opened this run." --by x >/dev/null 2>"$T/err"
eq "--run reports-to --inferred writes the Run row and an inferred rule row" \
    '0 director at coord-lead|[{"standing":"s1","kind":"rule","on":"","until":"","what":"Report to coord-lead: worked out from the session that opened this run.","owner":"","relayed_by":"","source":"inferred"}]' \
    "$? $(live | jq -c -r '"\([.run[] | select(.key == "reports-to") | .value][0])|\(.standing | map(del(.set)))"')"
eq "  ... and tells the run entry, then the rule entry" \
    "2|run Run reports-to set to director at coord-lead by x.|rule s1 (rule): Report to coord-lead: worked out from the session that opened this run.. Source: inferred." \
    "$(entries | jq -r --argjson n "$N_BEFORE" '"\(length - $n)|\(.[-2].kind) \(.[-2].text)|\(.[-1].kind) \(.[-1].text)"')"
rule_case "  ... a cap outside 1-99 with --inferred is refused, 65, writing neither" 65 "a cap is a number from 1 to 99" \
    --run cap 100 --inferred "The cap is worked out from the open lanes." --by x
rule_case "  ... and so is a What over 400 bytes" 65 "a rule row's What is at most 400 bytes; this one is 401" \
    --run cap 2 --inferred "$(printf '%401s' '' | tr ' ' a)" --by x

echo "== --run reports-to: the escalation seat changes only through an intervention =="
# shirabe#2726: once the row names a seat, a rewrite that names another seat
# (another name, or a person's row turned into a coordinator's or back) is
# refused, 65, and the record is left as it was; the escalation target
# follows the row, so the coordinator can't move it on its own. A new address
# for the same seat (alignment-call.sh's succession) and a person's row
# renamed still write, and --intervention dispatcher|person takes a change from
# above, its entry naming the old row, the new one and the source.
rt_row() { live | jq -r '[.run[] | select(.key == "reports-to") | .value][0] // ""'; }
seed "$TWO"
bash "$RS" "${W[@]}" --run reports-to "the human" --by "the human" >/dev/null 2>"$T/err"
SNAP=$(session_snapshot "$SR")
rule_case "a person's row rewritten to a seat is refused, 65, nothing written" 65 \
    "names no seat (REPORTS_TO, else a person), and this write names the seat deputy" \
    --run reports-to "deputy at deputy-lead" --by "the coordinator"
rule_case "  ... and so is the same rewrite with --inferred, neither row written" 65 \
    "a recorded escalation seat changes only through --intervention dispatcher|person" \
    --run reports-to "deputy at deputy-lead" --inferred "Report to deputy-lead: worked out from the lane." --by "the coordinator"
eq "  ... the record as it was" "$SNAP" "$(session_snapshot "$SR")"
bash "$RS" "${W[@]}" --run reports-to "the owner" --by "the human" >/dev/null 2>"$T/err"
eq "a person's row renamed to another person still writes" "0 the owner" "$? $(rt_row)"
bash "$RS" "${W[@]}" --run reports-to "director at coord-lead" --by x --intervention person --reason "the owner handed the lane to the director" >/dev/null 2>"$T/err"
eq "--intervention person moves a person's row to a seat" "0 director at coord-lead" "$? $(rt_row)"
eq "  ... its entry naming the old row, the new one, who, the source and why" \
    "run Run reports-to changed from the owner to director at coord-lead by x, an intervention from above; source: person. Reason: the owner handed the lane to the director. Escalations now go to the seat director." \
    "$(entries | jq -r '.[-1] | "\(.kind) \(.text)"')"
bash "$RS" "${W[@]}" --run reports-to "director at coord-lead-2" --by "director at coord-lead-2" >/dev/null 2>"$T/err"
eq "a new address for the same seat (a succession) writes with no intervention" "0 director at coord-lead-2" "$? $(rt_row)"
rule_case "a seat's row rewritten to another seat is refused" 65 \
    "names the seat director, and this write names the seat deputy" --run reports-to "deputy at deputy-lead" --by x
rule_case "  ... and so is a seat's row rewritten to a person's" 65 \
    "names the seat director, and this write names no seat (REPORTS_TO, else a person)" --run reports-to "the human" --by x
bash "$RS" "${W[@]}" --run reports-to "deputy at deputy-lead" --by x --intervention dispatcher --reason "the director retired" >/dev/null 2>"$T/err"
eq "--intervention dispatcher moves a seat to another" "0 deputy at deputy-lead" "$? $(rt_row)"
usage_case "--intervention with another source on reports-to is usage, 64" "--intervention takes dispatcher or person" \
    --run reports-to "the human" --by x --intervention self
usage_case "--intervention on reports-to with no --reason is usage, 64" "takes --reason, why the seat changed" \
    --run reports-to "the human" --by x --intervention person
usage_case "  ... and so is a blank one" "takes --reason, why the seat changed" \
    --run reports-to "the human" --by x --intervention person --reason " "
usage_case "  ... and --reason with no --intervention" "--reason goes only with --run reports-to and --intervention" \
    --run reports-to "the human" --by x --reason "a reason"
rule_case "a --reason with a line break is refused, 65" 65 "--reason is one line" \
    --run reports-to "the human" --by x --intervention person --reason $'one\ntwo'
rule_case "  ... and so is one over 400 bytes" 65 "--reason is at most 400 bytes" \
    --run reports-to "the human" --by x --intervention person --reason "$(printf '%401s' '' | tr ' ' a)"
usage_case "--intervention on --run cap is usage, 64" "--intervention goes only with --run role or --run reports-to" \
    --run cap 2 --by x --intervention person
# A name the target can't hold is refused on every way to the row, since each
# later escalation would fail on it.
BAD_NAME="this write names bad/name, a name no escalation target can hold"
rule_case "a name the target can't hold is refused, 65" 65 "$BAD_NAME" --run reports-to "bad/name at x" --by x
rule_case "  ... and so it is with --inferred, neither row written" 65 "$BAD_NAME" \
    --run reports-to "bad/name at x" --inferred "Report to x: worked out from the lane." --by x
rule_case "  ... and with --intervention" 65 "$BAD_NAME" \
    --run reports-to "bad/name at x" --by x --intervention person --reason "the owner named it"
# Such a row recorded before the check: the coordinator's own correction names
# another seat, so it is refused, and --intervention takes it.
seed "$(printf '%s' "$TWO" | jq -c '.run = [(.run // [])[] | select(.key != "reports-to")] + [{key: "reports-to", value: "bad/name at x", set_by: "x", set: "2026-09-26T07:00Z"}]')"
rule_case "a recorded name the target can't hold isn't corrected by the coordinator's own rewrite" 65 \
    "a recorded escalation seat changes only through --intervention dispatcher|person" --run reports-to "good-name at x" --by x
rule_case "  ... nor turned into a bare name, which would read as no seat at all" 65 \
    "a recorded escalation seat changes only through --intervention dispatcher|person" --run reports-to "the human" --by x
bash "$RS" "${W[@]}" --run reports-to "good-name at x" --by x --intervention person --reason "the name couldn't be sent to" >/dev/null 2>"$T/err"
eq "  ... and --intervention corrects it" "0 good-name at x" "$? $(rt_row)"
# With no row yet, the first row writes as before, unless an entry was
# already escalated to another seat: that entry's target is the run's seat.
ESC_TWO=$(printf '%s' "$TWO" | jq -c '.decisions = {next: 2, entries: [{decision: "1", round: "1", question: "Ship?", options: "ship\nwait", state: "escalated",
    source: "self [20260925T080000Z raise 3]", updated: "2026-09-26T07:00Z", verdict: "escalate", recommendation: "wait", reason: "r",
    context: "c", problem: "p", grounds: "scope", target: "a person", owed: "", asked: "2026-09-26T07:30Z"}]}')
seed "$ESC_TWO"
rule_case "a first row naming a seat while an entry went to a person is refused" 65 \
    "an entry already went to a person, and this write names the seat deputy" --run reports-to "deputy at deputy-lead" --by x
bash "$RS" "${W[@]}" --run reports-to "the human" --by x >/dev/null 2>"$T/err"
eq "  ... a first row naming a person still writes" "0 the human" "$? $(rt_row)"
# An entry settled and compacted by an earlier version has a blank target, and
# its decided_by still names the seat it went to.
seed "$(printf '%s' "$ESC_TWO" | jq -c '.decisions.entries[0] |= (.state = "settled" | .target = "" | .decided_by = "a person" | .outcome = "wait; reason: r"
    | .verdict = "" | .recommendation = "" | .reason = "" | .context = "" | .problem = "" | .grounds = "" | .asked = "")')"
rule_case "  ... and so is one while that entry is settled, its target blanked" 65 \
    "an entry already went to a person, and this write names the seat deputy" --run reports-to "deputy at deputy-lead" --by x
bash "$RS" "${W[@]}" --run reports-to "deputy at deputy-lead" --by x --intervention person --reason "the owner named the deputy." >/dev/null 2>"$T/err"
eq "  ... which --intervention person writes" "0 deputy at deputy-lead" "$? $(rt_row)"
# In a run opened reporting to a person, with nothing escalated yet, the first
# row is the coordinator's own reading, as before.
log_new "$SR" "$(roadmap_vars plugin-system | jq -c '.REPORTS_TO = ""')"
seed "$TWO"
bash "$RS" "${W[@]}" --run reports-to "deputy at deputy-lead" --by "the coordinator" >/dev/null 2>"$T/err"
eq "a first row naming a seat before anything is escalated writes" "0 deputy at deputy-lead" "$? $(rt_row)"
# A run opened with --reports-to keeps its seat when a row gives that seat its
# address, and refuses a row that names another.
log_new "$SR" "$(roadmap_vars plugin-system | jq -c '.REPORTS_TO = "ws"')"
seed "$TWO"
rule_case "opened reporting to ws, a first row naming another seat is refused" 65 \
    "the run opened reporting to the seat ws" --run reports-to "deputy at deputy-lead" --by "the coordinator"
rule_case "  ... and so is it with --inferred, neither row written" 65 \
    "the run opened reporting to the seat ws" --run reports-to "deputy at deputy-lead" --inferred "Report to deputy-lead: named by the lead" --by "the coordinator"
bash "$RS" "${W[@]}" --run reports-to "ws at ws-lead" --by "the coordinator" >/dev/null 2>"$T/err"
eq "  ... a first row giving ws its address writes" "0 ws at ws-lead" "$? $(rt_row)"
rule_case "  ... and that row rewritten to another seat is refused" 65 \
    "names the seat ws, and this write names the seat deputy" --run reports-to "deputy at deputy-lead" --by "the coordinator"
seed "$TWO"
bash "$RS" "${W[@]}" --run reports-to "ws" --by "the coordinator" >/dev/null 2>"$T/err"
bash "$RS" "${W[@]}" --run reports-to "ws at ws-lead" --by "the coordinator" >/dev/null 2>"$T/err"
eq "  ... and a bare ws given its address writes" "0 ws at ws-lead" "$? $(rt_row)"
# The entry names where escalations go once the row is written: a bare name
# leaves them with the seat the run opened with.
bash "$RS" "${W[@]}" --run reports-to "the owner" --by x --intervention person --reason "the owner took the lane" >/dev/null 2>"$T/err"
eq "  ... an intervention naming a person is told as leaving escalations with ws" \
    "0 Run reports-to changed from ws at ws-lead to the owner by x, an intervention from above; source: person. Reason: the owner took the lane. Escalations now go to the seat ws." \
    "$? $(entries | jq -r '.[-1].text')"
bash "$RS" "${W[@]}" --run reports-to "the owner" --by x --intervention person --reason "confirmed again" >/dev/null 2>"$T/err"
eq "  ... and one that keeps the row still tells its source and reason" \
    "0 Run reports-to kept as the owner by x, an intervention from above; source: person. Reason: confirmed again. Escalations now go to the seat ws." \
    "$? $(entries | jq -r '.[-1].text')"
log_new "$SR" "$(roadmap_vars plugin-system | jq -c '.REPORTS_TO = ""')"
bash "$RS" "${W[@]}" --run reports-to "ws at ws-lead" --by x --intervention dispatcher --reason "handed over" >/dev/null 2>"$T/err"
bash "$RS" "${W[@]}" --run reports-to "the owner" --by x --intervention person --reason "taken back" >/dev/null 2>"$T/err"
eq "  ... and in a run opened to a person it names a person" \
    "0 Run reports-to changed from ws at ws-lead to the owner by x, an intervention from above; source: person. Reason: taken back. Escalations now go to a person." \
    "$? $(entries | jq -r '.[-1].text')"
rm -f "$KOTO_STORE/sessions/$SR/koto-$SR.state.jsonl" "$KOTO_STORE/sessions/$SR/.seq"

echo "== --intake usage and refusals =="
# The design's Decision 10: the brief intake's usage is checked before
# anything is read, and a brief record/host doesn't name, or names a file
# that can't be read, writes nothing.
seed "$TWO"
mkdir -p "$T/intake"
printf '## Decisions already made\n\n- Keep one lane per feature.\n' > "$T/intake/brief.md"
printf '%s' "$(jq -nc --arg p "$T/intake/brief.md" --arg m "$T/intake/missing.md" '{"briefs:worker": $p, "briefs:gone": $m, "briefs:rel": "intake/brief.md"}')" \
    | koto context add "$SR" record/host
usage_case "--intake usage and refusals: without --by, 64, nothing read or written" "Usage" --intake worker
usage_case "  ... with --what" "Usage" --intake worker --by x --what "Keep one lane per feature."
usage_case "  ... with --source" "--source goes only with --standing rule" --intake worker --by x --source inferred
usage_case "  ... with a label -x" "--intake takes a brief's label" --intake -x --by x
usage_case "  ... and with no label" "Usage" --intake
rule_case "  ... a record/host with no briefs:<label> is refused, 65" 65 \
    "refused: record/host names no brief briefs:other; name it with --host briefs:other <absolute path>" --intake other --by x
rule_case "  ... and so is one naming a relative path" 65 "record/host names no brief briefs:rel" --intake rel --by x
rule_case "  ... a key naming a missing file exits 2, naming the label alone" 2 "cannot read the brief gone" --intake gone --by x
grep -qF "$T/intake" "$T/err" && bad "  ... its stderr never names the path" "$(cat "$T/err")" || ok "  ... its stderr never names the path"

echo "== briefs-digest:<label>: the digest the opener records beside a brief =="
# coordinate-open.sh --brief writes briefs:<label> and briefs-digest:<label>
# in one --host write; the intake refuses a brief whose contents no longer
# match the recorded digest, and one over 262144 bytes.
BHK="$KOTO_STORE/context/$SR/record/host"
# host_put <jq args...>: record/host as jq makes it from the stored one. Never
# one pipeline: both ends of a pipe start together, so the stand-in's write
# could empty the file before jq has read it (#3133). A record that can't be
# built fails here, and nothing is stored.
host_put() {
    local new
    if new=$(jq -c "$@" "$BHK") && [ -n "$new" ]; then
        printf '%s' "$new" | koto context add "$SR" record/host || bad "record/host is stored for the next case" "koto context add failed"
    else
        bad "record/host is built for the next case" "jq gave [$new] from $BHK"
    fi
}
seed "$TWO"
BSUM=$(shasum -a 256 < "$T/intake/brief.md" | cut -d' ' -f1)
bash "$RS" "${W[@]}" --host briefs:worker "$T/intake/brief.md" --host briefs-digest:worker "sha256:$BSUM" >/dev/null 2>"$T/err"
eq "a brief's path and its digest are written in one --host write" "0 $T/intake/brief.md sha256:$BSUM" \
    "$? $(jq -r '.["briefs:worker"]' "$BHK") $(jq -r '.["briefs-digest:worker"]' "$BHK")"
rule_case "  ... a digest that isn't sha256:<64 hex> is refused, 65" 65 "briefs-digest:worker takes sha256:<64 hex>" \
    --host briefs-digest:worker "sha256:$DA64"0
rule_case "  ... and so is a digest key with a label -x" 65 "refused" --host briefs-digest:-x "sha256:$DA64"
bash "$RS" "${W[@]}" --intake worker --by coord >/dev/null 2>"$T/err"
eq "  ... the intake takes the brief whose digest matches" 0 "$?"
host_put --arg p "$T/intake/brief.md" '.["briefs:moved"] = $p | .["briefs-digest:moved"] = "sha256:'"$DA64"'"'
rule_case "  ... and refuses one whose contents changed after it was recorded, 65" 65 \
    "the brief briefs:moved changed after it was recorded" --intake moved --by coord
grep -qF "$T/intake" "$T/err" && bad "  ... its stderr never names the path" "$(cat "$T/err")" || ok "  ... its stderr never names the path"
head -c 262145 /dev/zero | tr '\0' a > "$T/intake/big.md"
host_put --arg p "$T/intake/big.md" '.["briefs:big"] = $p'
rule_case "  ... a brief over 262144 bytes is refused, 65" 65 "the brief briefs:big is larger than 262144 bytes" --intake big --by coord
bash "$RS" "${W[@]}" --host briefs:worker "$T/intake/brief.md" >/dev/null 2>"$T/err"
eq "  ... a --host briefs:<label> write without its digest drops that label's digest alone" "0 null sha256:$DA64" \
    "$? $(jq -r '.["briefs-digest:worker"] // "null"' "$BHK") $(jq -r '.["briefs-digest:moved"] // "null"' "$BHK")"

echo "== --rule-files: the start's rules rows, and the lists it refuses =="
DA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
DB=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
DC=cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
rf() { jq -nc --arg l "$1" --arg p "$2" --arg d "$3" '{label: $l, path: $p, digest: $d}'; } # rf <label> <path> <digest>: one line of the list
HK="$KOTO_STORE/context/$SR/record/host"
seed "$TWO"
bash "$RS" "${W[@]}" --run rules "notes sha256:$DC" --by "the human" >/dev/null 2>"$T/err" \
    && bash "$RS" "${W[@]}" --run briefs "brief-1 sha256:$DC" --by "the human" >/dev/null 2>"$T/err" \
    && bash "$RS" "${W[@]}" --host rules:notes /srv/notes.md >/dev/null 2>"$T/err"
eq "a person's rules row, a briefs row and its host key are written" 0 $?
{ rf skill-SKILL.md /p/skills/coordinate/SKILL.md "$DA"; rf workspace-0-CLAUDE.md /w/repo/CLAUDE.md "$DA"; } > "$T/rf1"
N0=$(entries | jq length)
bash "$RS" "${W[@]}" --rule-files "$T/rf1" --by coord-run >/dev/null 2>"$T/err"
eq "--rule-files writes a rules row per listed file" "0 notes sha256:$DC|skill-SKILL.md sha256:$DA|workspace-0-CLAUDE.md sha256:$DA" \
    "$? $(live | jq -r '[.run[] | select(.key == "rules") | .value] | join("|")')"
eq "  ... set by its --by" "coord-run coord-run" "$(live | jq -r '[.run[] | select(.key == "rules" and (.value | startswith("notes") | not)) | .set_by] | join(" ")')"
eq "  ... the host keys naming each path, the person's kept" "/p/skills/coordinate/SKILL.md|/w/repo/CLAUDE.md|/srv/notes.md" \
    "$(jq -r '"\(.["rules:skill-SKILL.md"])|\(.["rules:workspace-0-CLAUDE.md"])|\(.["rules:notes"])"' "$HK")"
eq "  ... and one run entry naming both labels as added" "1 run" "$(entries | jq -r --argjson n "$N0" '.[$n:] | "\(length) \(.[0].kind)"')"
entries | jq -e '.[-1].text | test("added skill-SKILL.md sha256:a{64}, workspace-0-CLAUDE.md sha256:a{64}")' >/dev/null \
    && ok "  ... with their digests" || bad "  ... with their digests" "$(entries | jq -r '.[-1].text')"
SNAP=$(session_snapshot "$SR"); N1=$(entries | jq length)
bash "$RS" "${W[@]}" --rule-files "$T/rf1" --by coord-run > "$T/out" 2>"$T/err"
eq "the same list again exits 0 and prints nothing" "0 0" "$? $(wc -c < "$T/out" | tr -d ' ')"
eq "  ... writing no key" "$SNAP" "$(session_snapshot "$SR")"
eq "  ... and no entry" "$N1" "$(entries | jq length)"
bash "$RS" "${RM[@]}" --rules > "$T/rules.out" 2>"$T/err"
eq "--rules lists each Run rules row after the Standing objects, with its kind" \
    "0 other:notes:sha256:$DC skill:skill-SKILL.md:sha256:$DA workspace:workspace-0-CLAUDE.md:sha256:$DA" \
    "$? $(jq -r 'select(.run == "rules") | "\(.kind):\(.label):\(.digest)"' "$T/rules.out" | tr '\n' ' ' | sed 's/ $//')"
{ rf skill-SKILL.md /p/skills/coordinate/SKILL.md "$DB"; } > "$T/rf2"
bash "$RS" "${W[@]}" --rule-files "$T/rf2" --by coord-run >/dev/null 2>"$T/err"
eq "a changed digest replaces its row and an unlisted one goes" "0 notes sha256:$DC|skill-SKILL.md sha256:$DB" \
    "$? $(live | jq -r '[.run[] | select(.key == "rules") | .value] | join("|")')"
eq "  ... its host key with it, the person's and the briefs row kept" "null /srv/notes.md brief-1 sha256:$DC" \
    "$(jq -r '.["rules:workspace-0-CLAUDE.md"] // "null"' "$HK") $(jq -r '.["rules:notes"]' "$HK") $(live | jq -r '.run[] | select(.key == "briefs") | .value')"
entries | jq -e '.[-1].text | test("changed skill-SKILL.md sha256:a{64} to sha256:b{64}; removed workspace-0-CLAUDE.md\\.$")' >/dev/null \
    && ok "  ... and its entry names the old and new digests and the label removed" || bad "  ... and its entry names the old and new digests and the label removed" "$(entries | jq -r '.[-1].text')"
{ rf skill-SKILL.md /q/skills/coordinate/SKILL.md "$DB"; } > "$T/rf3"
N2=$(entries | jq length); RUN_BEFORE=$(koto context get "$SR" record/run)
bash "$RS" "${W[@]}" --rule-files "$T/rf3" --by coord-run >/dev/null 2>"$T/err"
eq "a file that moved with its digest unchanged moves its host key" "0 /q/skills/coordinate/SKILL.md" "$? $(jq -r '.["rules:skill-SKILL.md"]' "$HK")"
eq "  ... leaving the Run section and the entries as they were" "$RUN_BEFORE $N2" "$(koto context get "$SR" record/run) $(entries | jq length)"
# Each list is refused (65) before anything is read or written.
rf_refused() { # rf_refused <what> <list-file>
    local snap n rc
    snap=$(session_snapshot "$SR"); n=$(entries | jq length)
    bash "$RS" "${W[@]}" --rule-files "$2" --by coord-run >/dev/null 2>"$T/err"; rc=$?
    if [ "$rc" = 65 ] && [ "$snap" = "$(session_snapshot "$SR")" ] && [ "$n" = "$(entries | jq length)" ]; then
        ok "--rule-files refuses $1 (65), writing no key and no entry"
    else bad "--rule-files refuses $1 (65), writing no key and no entry" "$rc $(cat "$T/err")"; fi
}
rf notes /p/notes.md "$DA" > "$T/bad"; rf_refused "a label with neither prefix" "$T/bad"
rf "skill-two words.md" /p/x.md "$DA" > "$T/bad"; rf_refused "a label outside the grammar" "$T/bad"
rf skill-SKILL.md skills/coordinate/SKILL.md "$DA" > "$T/bad"; rf_refused "a relative path" "$T/bad"
rf skill-SKILL.md /p/SKILL.md "sha256:$DA" > "$T/bad"; rf_refused "a digest that isn't 64 hex" "$T/bad"
rf skill-SKILL.md "$(printf '/p/a\tb.md')" "$DA" > "$T/bad"; rf_refused "a path holding a control character" "$T/bad"
rf skill-SKILL.md "/p/gh""p_aaaaaaaaaaaaaaaaaaaaaaaa.md" "$DA" > "$T/bad"; rf_refused "a path holding a token-shaped string" "$T/bad"
{ rf skill-SKILL.md /p/a.md "$DA"; rf skill-SKILL.md /p/b.md "$DB"; } > "$T/bad"; rf_refused "one label twice" "$T/bad"
printf 'not json\n' > "$T/bad"; rf_refused "a list that isn't rule-files.sh's" "$T/bad"
bash "$RS" "${W[@]}" --rule-files "$T/rf1" >/dev/null 2>&1; eq "--rule-files without --by is a usage error" 64 $?
eq "no write in this section reached GitHub" "" "$(gh_writes)"

echo "== --run role: set once, replaced only from above =="
# docs/designs/DESIGN-coordinator-named-roles.md, Decision 1; PRD R5.
role_of() { live | jq -r '[(.run // [])[] | select(.key == "role")] | if length == 0 then "none" else (.[0] | "\(.value)|\(.set_by)") end'; }
role_set() { live | jq -r '[(.run // [])[] | select(.key == "role") | .set][0] // ""'; }
seed "$TWO"
N0=$(entries | jq length)
BEFORE=$(date -u +%Y-%m-%dT%H:%MZ)
bash "$RS" "${W[@]}" --run role director --by "the human" >/dev/null 2>"$T/err"
eq "--run role director with no row writes one" "0 director|the human" "$? $(role_of)"
AFTER=$(date -u +%Y-%m-%dT%H:%MZ)
S1=$(role_set)
[[ ! $S1 < $BEFORE ]] && [[ ! $S1 > $AFTER ]] && ok "  ... its Set the write's time" || bad "  ... its Set the write's time" "$BEFORE <= $S1 <= $AFTER"
eq "  ... and one run entry naming it" "1 run|Run role set to director by the human." \
    "$(entries | jq -r --argjson n "$N0" '.[$n:] | "\(length) \(.[0].kind)|\(.[0].text)"')"
SNAP=$(session_snapshot "$SR"); N1=$(entries | jq length)
bash "$RS" "${W[@]}" --run role director --by "someone else" > "$T/out" 2>"$T/err"
eq "the same value again exits 0 and prints nothing" "0 0" "$? $(wc -c < "$T/out" | tr -d ' ')"
eq "  ... the record byte-identical" "$SNAP" "$(session_snapshot "$SR")"
eq "  ... and no entry posted" "$N1" "$(entries | jq length)"
bash "$RS" "${W[@]}" --run role manager --by "someone else" > "$T/out" 2>"$T/err"
eq "a different value is refused (65)" 65 $?
grep -q 'role is director' "$T/err" && grep -q 'names manager' "$T/err" \
    && ok "  ... stderr naming the recorded role and the one asked for" || bad "  ... stderr naming the recorded role and the one asked for" "$(cat "$T/err")"
eq "  ... the row still reading director" "director|the human" "$(role_of)"
eq "  ... and nothing written" "$SNAP $N1" "$(session_snapshot "$SR") $(entries | jq length)"
LONG=$(head -c 81 /dev/zero | tr '\0' 'a')
bash "$RS" "${W[@]}" --run role director --by "$LONG" >/dev/null 2>"$T/err"
eq "a --by over 80 characters is refused" 65 $?
grep -q 'at most 80 characters' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
bash "$RS" "${W[@]}" --run role director --by "${LONG%a}" >/dev/null 2>"$T/err"
eq "  ... and one of exactly 80 is taken (the same value: nothing to write)" 0 $?
bash "$RS" "${W[@]}" --run role director --by "$(printf 'the\nhuman')" >/dev/null 2>"$T/err"
eq "a --by holding a line break is refused" 65 $?
grep -q 'no line break' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
eq "  ... and neither wrote anything" "$SNAP $N1" "$(session_snapshot "$SR") $(entries | jq length)"
bash "$RS" "${W[@]}" --run role lead --by "the human" >/dev/null 2>"$T/err"
eq "a role that isn't manager or director is refused" 65 $?

echo "== --run role --intervention: a change from above =="
BEFORE=$(date -u +%Y-%m-%dT%H:%MZ)
bash "$RS" "${W[@]}" --run role manager --by lane-lead --intervention dispatcher >/dev/null 2>"$T/err"
eq "--intervention dispatcher replaces director" "0 manager|lane-lead" "$? $(role_of)"
AFTER=$(date -u +%Y-%m-%dT%H:%MZ)
S2=$(role_set)
[[ ! $S2 < $BEFORE ]] && [[ ! $S2 > $AFTER ]] && ok "  ... its Set the write's time" || bad "  ... its Set the write's time" "$BEFORE <= $S2 <= $AFTER"
eq "  ... one role row" 1 "$(live | jq '[.run[] | select(.key == "role")] | length')"
eq "  ... and an entry naming the old role, the new one and the source" \
    "run|Run role changed from director to manager by lane-lead, an intervention from above; source: dispatcher." \
    "$(entries | jq -r '.[-1] | "\(.kind)|\(.text)"')"
bash "$RS" "${W[@]}" --run role director --by "the human" --intervention person >/dev/null 2>"$T/err"
eq "--intervention person replaces it back" "0 director|the human" "$? $(role_of)"
eq "  ... its entry naming person" "Run role changed from manager to director by the human, an intervention from above; source: person." \
    "$(entries | jq -r '.[-1].text')"
SNAP=$(session_snapshot "$SR"); N1=$(entries | jq length)
bash "$RS" "${W[@]}" --run role manager --by x --intervention boss >/dev/null 2>"$T/err"
eq "--intervention with another source is a usage error" 64 $?
bash "$RS" "${W[@]}" --run cap 3 --by x --intervention person >/dev/null 2>"$T/err"
eq "--intervention on another Run key is a usage error" 64 $?
bash "$RS" "${W[@]}" --run role manager --by x --intervention >/dev/null 2>"$T/err"
eq "--intervention with no source is a usage error" 64 $?
bash "$RS" "${W[@]}" --run role manager --by x --intervention person --intervention dispatcher >/dev/null 2>"$T/err"
eq "  ... and so is --intervention given twice" 64 $?
bash "$RS" "${W[@]}" --told worker-f2 --by x --intervention person >/dev/null 2>"$T/err"
eq "  ... and --intervention on another mode" 64 $?
eq "  ... none of them writing anything" "$SNAP $N1" "$(session_snapshot "$SR") $(entries | jq length)"
bash "$RS" "${W[@]}" --run role director --by "the human" --intervention dispatcher > "$T/out" 2>"$T/err"
eq "--intervention naming the recorded role writes as without it: nothing" "0 0 $SNAP" "$? $(wc -c < "$T/out" | tr -d ' ') $(session_snapshot "$SR")"
seed "$TWO"
bash "$RS" "${W[@]}" --run role manager --by lane-lead --intervention person >/dev/null 2>"$T/err"
eq "--intervention on a record with no row writes the row as without it" "0 manager|lane-lead" "$? $(role_of)"
eq "  ... and its entry is a plain set" "Run role set to manager by lane-lead." "$(entries | jq -r '.[-1].text')"

echo "== --run role on a record of about 60,000 bytes =="
BIG=$(head -c 61000 /dev/zero | tr '\0' 'x')
seed "$(printf '%s' "$TWO" | jq -c --arg r "$BIG" '.deferrals = [{deferral: "the long one", reason: $r, raised: "2026-09-26T09:00Z", disposition: ""}]')"
[ "$(live | wc -c | tr -d ' ')" -gt 60000 ] && ok "the record is over 60,000 bytes" || bad "the record is over 60,000 bytes" "$(live | wc -c)"
bash "$RS" "${W[@]}" --run role director --by "the human" >/dev/null 2>"$T/err"
eq "  ... and takes the role row" "0 director|the human" "$? $(role_of)"
eq "  ... keeping the long deferral whole" 61000 "$(live | jq -r '.deferrals[0].reason | length')"
bash "$RS" "${RM[@]}" --list > "$T/list" 2>"$T/err"
eq "  ... and --list reads it back" "0 director" "$? $(jq -r '.run[] | select(.key == "role") | .value' "$T/list")"
eq "no role write reached GitHub" "" "$(gh_writes)"

echo "== --successor: the pending successor's Run row =="
# The row a successor dispatch writes (dispatch-worker.sh --successor): its
# value grammar, the moves each status takes from the row as read, the entry
# naming the brief and the role, the clear, and --run successor refused.
DAY=$SHIRABE_TEST_DAY
PRED=coordinate-roadmap-plugin-system-20260925T070000Z
succ_of() { live | jq -c '[(.run // [])[] | select(.key == "successor") | {value, set_by}]' | day_fold; }
seed "$(printf '%s' "$TWO" | jq -c '.run = [{key: "role", value: "manager", set_by: "the human", set: "2026-09-26T08:00Z"}]')"
SNAP=$(session_snapshot "$SR")
bash "$RS" "${W[@]}" --run successor "dispatching plugin-system-successor-1 $DAY" --by "$PRED" >/dev/null 2>"$T/err"
eq "--run successor is a usage error" 64 $?
bash "$RS" "${W[@]}" --successor pending plugin-system-successor-1 --by "$PRED" >/dev/null 2>"$T/err"
eq "--successor with a status it doesn't take is a usage error" 64 $?
bash "$RS" "${W[@]}" --successor dispatching plugin-system-successor-1 >/dev/null 2>"$T/err"
eq "--successor without --by is a usage error" 64 $?
bash "$RS" "${W[@]}" --successor dispatching Plugin_Successor --by "$PRED" >/dev/null 2>"$T/err"
eq "--successor with a topic outside the grammar is refused" 65 $?
bash "$RS" "${W[@]}" --successor dispatching plugin-system-successor-1 --by "the human" >/dev/null 2>"$T/err"
eq "--successor set by something that isn't a run is refused" 65 $?
bash "$RS" "${W[@]}" --successor dispatched plugin-system-successor-1 --by "$PRED" >/dev/null 2>"$T/err"
eq "dispatched with no row is refused" 65 $?
grep -q 'the successor row reads nothing' "$T/err" && ok "  ... naming the row as it stands" || bad "  ... naming the row as it stands" "$(cat "$T/err")"
eq "  ... and none of them writes anything" "$SNAP" "$(session_snapshot "$SR")"
bash "$RS" "${W[@]}" --successor dispatching plugin-system-successor-1 --by "$PRED" >/dev/null 2>"$T/err"
eq "dispatching with no row is written" 0 $?
eq "  ... one row, its value and Set by" "[{\"value\":\"dispatching plugin-system-successor-1 $DAY\",\"set_by\":\"$PRED\"}]" "$(succ_of)"
eq "  ... told as an entry naming the topic, the brief and the role" \
    "Run successor dispatching plugin-system-successor-1 $DAY set by $PRED: the brief .niwa/dispatch-briefs/plugin-system-successor-1.md, role manager." \
    "$(entries | jq -r '.[-1].text' | day_fold)"
bash "$RS" "${RM[@]}" --list > "$T/list" 2>"$T/err"
eq "  ... and --list reads it back" "0 dispatching plugin-system-successor-1 $DAY" "$? $(jq -r '.run[] | select(.key == "successor") | .value' "$T/list" | day_fold)"
SNAP=$(session_snapshot "$SR")
bash "$RS" "${W[@]}" --successor dispatching plugin-system-successor-2 --by "$PRED" >/dev/null 2>"$T/err"
eq "a second dispatching while one is pending is refused" 65 $?
bash "$RS" "${W[@]}" --successor dispatched plugin-system-successor-2 --by "$PRED" >/dev/null 2>"$T/err"
eq "dispatched under another topic is refused" 65 $?
bash "$RS" "${W[@]}" --successor stranded plugin-system-successor-1 --by "$PRED" >/dev/null 2>"$T/err"
eq "stranded from dispatching is refused" 65 $?
eq "  ... and none of them writes anything" "$SNAP" "$(session_snapshot "$SR")"
bash "$RS" "${W[@]}" --successor dispatched plugin-system-successor-1 --by "$PRED" >/dev/null 2>"$T/err"
eq "dispatched from dispatching of the same topic is written" "0 [{\"value\":\"dispatched plugin-system-successor-1 $DAY\",\"set_by\":\"$PRED\"}]" "$? $(succ_of)"
eq "  ... its entry naming the brief and the role" \
    "Run successor dispatched plugin-system-successor-1 $DAY set by $PRED: the brief .niwa/dispatch-briefs/plugin-system-successor-1.md, role manager." \
    "$(entries | jq -r '.[-1].text' | day_fold)"
bash "$RS" "${W[@]}" --successor stranded plugin-system-successor-1 --by "$PRED" >/dev/null 2>"$T/err"
eq "stranded from dispatched is written" "0 [{\"value\":\"stranded plugin-system-successor-1 $DAY\",\"set_by\":\"$PRED\"}]" "$? $(succ_of)"
eq "  ... its entry naming the row" "Run successor stranded plugin-system-successor-1 $DAY set by $PRED." "$(entries | jq -r '.[-1].text' | day_fold)"
bash "$RS" "${W[@]}" --successor dispatching plugin-system-successor-1 --by "$PRED" >/dev/null 2>"$T/err"
eq "a new attempt under the stranded row's topic is refused" 65 $?
bash "$RS" "${W[@]}" --successor dispatching plugin-system-successor-2 --by "$PRED" >/dev/null 2>"$T/err"
eq "a new attempt under a new topic replaces the stranded row" "0 [{\"value\":\"dispatching plugin-system-successor-2 $DAY\",\"set_by\":\"$PRED\"}]" "$? $(succ_of)"
bash "$RS" "${W[@]}" --successor dispatch-failed plugin-system-successor-2 --by "$PRED" >/dev/null 2>"$T/err"
eq "dispatch-failed from dispatching is written" "0 [{\"value\":\"dispatch-failed plugin-system-successor-2 $DAY\",\"set_by\":\"$PRED\"}]" "$? $(succ_of)"
bash "$RS" "${W[@]}" --successor dispatching plugin-system-successor-3 --by "$PRED" >/dev/null 2>"$T/err"
eq "a dispatch-failed row takes a new attempt under a new topic" 0 $?
bash "$RS" "${W[@]}" --successor clear --by "the successor" >/dev/null 2>"$T/err"
eq "clear removes the row" "0 []" "$? $(succ_of)"
eq "  ... told as an entry" "Run successor dispatching plugin-system-successor-3 $DAY cleared by the successor." "$(entries | jq -r '.[-1].text' | day_fold)"
SNAP=$(session_snapshot "$SR")
OUT=$(bash "$RS" "${W[@]}" --successor clear --by "the successor" 2>"$T/err")
eq "clear with no row exits 0, printing nothing" "0 " "$? $OUT"
eq "  ... and writes nothing" "$SNAP" "$(session_snapshot "$SR")"
# Rows no writer here makes, put in the session's key as a newer or broken
# plugin's would be.
seed "$TWO"
jq -nc --arg d "$DAY" '[{key: "successor", value: "dispatched x-successor \($d)", set_by: "a", set: "2026-09-26T08:00Z"},
    {key: "successor", value: "dispatched y-successor \($d)", set_by: "a", set: "2026-09-26T08:00Z"}]' | koto context add "$SR" record/run
bash "$RS" "${RM[@]}" --list >/dev/null 2>"$T/err"
eq "a record with two successor rows is refused" 65 $?
grep -q 'the successor row is used twice' "$T/err" && ok "  ... naming the row" || bad "  ... naming the row" "$(cat "$T/err")"
seed "$TWO"
printf '%s' '[{"key":"successor","value":"pending x-successor 2026-09-26","set_by":"a","set":"2026-09-26T08:00Z"}]' | koto context add "$SR" record/run
bash "$RS" "${RM[@]}" --list >/dev/null 2>"$T/err"
eq "a successor row outside its grammar is refused" 65 $?
grep -q 'a successor row is' "$T/err" && ok "  ... naming the grammar" || bad "  ... naming the grammar" "$(cat "$T/err")"
eq "no successor write reached GitHub" "" "$(gh_writes)"

echo "== --what-file =="
# A person's relayed words read from a file the coordinator wrote, so they
# never pass through its shell: $(...), backticks, quotes and a backslash are
# stored as written and never run. Only a regular file under TMPDIR is read.
seed "$TWO"
TD="$T/tmpd"
mkdir -p "$TD/adir" "$T/outside" || exit 1
HOSTILE='hold merges: $(touch pwned-sub) `touch pwned-tick` "quoted" \ back'
printf '%s\n' "$HOSTILE" > "$TD/what"
printf '%s' "$HOSTILE" > "$T/outside/what"
ln -s "$TD/what" "$TD/whatlink"
(cd "$T" && TMPDIR="$TD" bash "$RS" "${W[@]}" --standing answer --what-file "$TD/what" --owner "the human" >/dev/null 2>"$T/err")
eq "--what-file records a standing answer" 0 $?
eq "  ... storing the words exactly as written" "$HOSTILE" "$(live | jq -r '.standing[-1].what')"
[ ! -e "$T/pwned-sub" ] && [ ! -e "$T/pwned-tick" ] && ok "  ... and nothing in them ran" || bad "  ... and nothing in them ran"
SNAP=$(session_snapshot "$SR")
TMPDIR="$TD" bash "$RS" "${W[@]}" --standing answer --what-file "$TD/whatlink" --owner "the human" >/dev/null 2>"$T/err"; rc=$?
TMPDIR="$TD" bash "$RS" "${W[@]}" --standing answer --what-file "$TD/adir" --owner "the human" >/dev/null 2>"$T/err"; rc="$rc $?"
TMPDIR="$TD" bash "$RS" "${W[@]}" --standing answer --what-file "$T/outside/what" --owner "the human" >/dev/null 2>"$T/err"; rc="$rc $?"
TMPDIR="$TD" bash "$RS" "${W[@]}" --standing answer --what x --what-file "$TD/what" --owner "the human" >/dev/null 2>"$T/err"; rc="$rc $?"
TMPDIR="$TD" bash "$RS" "${W[@]}" --standing answer --what-file "" --owner "the human" >/dev/null 2>"$T/err"; rc="$rc $?"
eq "--what-file refuses a symlink, a directory, a file outside TMPDIR, --what beside it and an empty path" "64 64 64 64 64" "$rc"
eq "  ... writing nothing" "$SNAP" "$(session_snapshot "$SR")"

echo "== --covers: what a covered question asks, and koto reads that fail =="
# The row holds a person's words, so it is stored whatever that read gives:
# only the withdrawal waits. shirabe is a stand-in that logs its arguments.
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\necho "{\\"entry\\":\\"e\\"}"\n' "$T/shirabe.calls" > "$T/shirabe-stub"
chmod +x "$T/shirabe-stub"
CQ="$SR/000000000001"
covers() { # covers <what> [<flag>...]: a standing approval covering the run's question
    local what=$1
    shift
    : > "$T/shirabe.calls"
    SHIRABE_BIN="$T/shirabe-stub" bash "$RS" --session "$SR" --standing approval --what "$what" --owner "the human" --covers "$CQ" "$@" >"$T/out" 2>"$T/err"
}
# not_for_stuck: the command stderr gives says it isn't for a stuck run's question.
not_for_stuck() {
    grep -qF "unless it is a stuck run's question, one that offers \`go on to\` a state (leave that open for the owner's own answer), withdraw it with: shirabe question withdraw" "$T/err" \
        && ok "  ... and that the command isn't for a stuck run's question" || bad "  ... and that the command isn't for a stuck run's question" "$(cat "$T/err")"
}
last_what() { live | jq -r '.standing[-1].what // ""'; }
unread_case() { # unread_case <label> <what> <reason>
    covers "$2"
    eq "--covers, $1: the row is written, exit 14" "14 $2" "$? $(last_what)"
    grep -qF "open questions couldn't be read ($3" "$T/err" && grep -qF "shirabe question withdraw $CQ --in $SR" "$T/err" \
        && ok "  ... stderr says the read failed and how to finish" || bad "  ... stderr says the read failed and how to finish" "$(cat "$T/err")"
    not_for_stuck
    eq "  ... and nothing is withdrawn" "|" "$(cat "$T/shirabe.calls")|$(grep '^withdrawn=' "$T/out")"
}
seed "$TWO"
found_session "$SR" "$(roadmap_vars plugin-system)"
mkdir -p "$KOTO_STORE/decisions/open"
OPENF="$KOTO_STORE/decisions/open/$SR.json"
: > "$OPENF"
unread_case "an empty answer" "ship the docs first" "koto gave an empty answer for the open questions"
printf ' \n' > "$OPENF"
unread_case "white space alone" "ship the loader next" "koto gave an empty answer for the open questions"
printf 'not json\n' > "$OPENF"
unread_case "an answer that isn't JSON" "ship the site next" "koto's open questions could not be parsed"
: > "$KOTO_STORE/decisions/open-fail"
unread_case "a read koto refuses" "ship the registry last" ""
rm -f "$KOTO_STORE/decisions/open-fail"
printf '{"at":"%s","questions":[],"v":1}\n' "$SR" > "$OPENF"
SNAP=$(session_snapshot "$SR")
covers "ship nothing"
eq "--covers, a list with no questions: still refused (65)" 65 $?
eq "  ... writing nothing" "$SNAP" "$(session_snapshot "$SR")"
CQ2="$SR/000000000002"
printf '{"at":"%s","questions":[{"identity":"%s","relation":"raised"},{"identity":"%s","relation":"raised"}],"v":1}\n' "$SR" "$CQ" "$CQ2" > "$OPENF"
mkdir -p "$KOTO_STORE/decisions/content"
offers() { # offers <identity> <label>...: the question's stored content, offering these labels
    local id=$1
    shift
    jq -nc '{v: 1, options: [$ARGS.positional[] | {label: ., reason: "Why one would choose it."}]}' --args "$@" \
        > "$KOTO_STORE/decisions/content/$(printf '%s' "$id" | tr / _).json"
}
offers "$CQ" "Ship it" "Hold it back"
covers "ship it all"
eq "--covers, a question the run raised: the row is written, exit 0" "0 ship it all" "$? $(last_what)"
eq "  ... and the question withdrawn" "withdrawn=$CQ" "$(grep -o '^withdrawn=[^ ]*' "$T/out")"
# A stuck run's question offers both labels; a question with one of them asks
# something else.
for label in "go on to take report" "go on to take_report"; do
    offers "$CQ" "$label" "stop the run"
    SNAP=$(session_snapshot "$SR")
    covers "let it go on"
    eq "--covers, a stuck run's question offering '$label' is refused (65)" 65 $?
    eq "  ... writing no row and withdrawing nothing" "$SNAP|" "$(session_snapshot "$SR")|$(cat "$T/shirabe.calls")"
    grep -qF -- "--covers $CQ: " "$T/err" && grep -qF "leave it open and put it to the owner in a prompt, and write the row without --covers $CQ" "$T/err" \
        && ok "  ... naming the question and what to do instead" || bad "  ... naming the question and what to do instead" "$(cat "$T/err")"
done
offers "$CQ" "go on to the next release" "Hold it back"
covers "the next release"
eq "--covers, 'go on to' with no 'stop the run' beside it: covered, exit 0" "0 the next release withdrawn=$CQ" "$? $(last_what) $(grep -o '^withdrawn=[^ ]*' "$T/out")"
offers "$CQ" "keep it going" "stop the run"
covers "stop that run"
eq "--covers, 'stop the run' with no 'go on to' beside it: covered, exit 0" "0 stop that run withdrawn=$CQ" "$? $(last_what) $(grep -o '^withdrawn=[^ ]*' "$T/out")"
# Two questions in one call. The stuck run's one is named last, behind one that
# could be covered and then behind one whose content can't be read.
offers "$CQ" "Ship it" "Hold it back"
offers "$CQ2" "go on to take report" "stop the run"
SNAP=$(session_snapshot "$SR")
covers "both at once" --covers "$CQ2"
eq "--covers, one of two is a stuck run's question: refused (65)" 65 $?
eq "  ... writing no row and withdrawing neither" "$SNAP|" "$(session_snapshot "$SR")|$(cat "$T/shirabe.calls")"
rm -f "$KOTO_STORE/decisions/content/"*1.json
covers "both at once" --covers "$CQ2"
eq "--covers, a stuck run's question behind one that can't be read: refused (65)" 65 $?
eq "  ... writing no row and withdrawing neither" "$SNAP|" "$(session_snapshot "$SR")|$(cat "$T/shirabe.calls")"
# Content that can't be read: the row is kept, and only that question waits.
offers "$CQ2" "Ship it" "Hold it back"
unseen_case() { # unseen_case <label> <what> <reason>: CQ can't be read, CQ2 can
    covers "$2" --covers "$CQ2"
    eq "--covers, $1: the row is written, exit 14" "14 $2" "$? $(last_what)"
    grep -qF "what $CQ offers couldn't be read ($3" "$T/err" && grep -qF "shirabe question withdraw $CQ --in $SR" "$T/err" \
        && ok "  ... stderr names the question it couldn't check and how to finish" || bad "  ... stderr names the question it couldn't check and how to finish" "$(cat "$T/err")"
    not_for_stuck
    eq "  ... and only the other question is withdrawn" "withdrawn=$CQ2" "$(grep -o '^withdrawn=[^ ]*' "$T/out")"
    grep -qF "$CQ " "$T/shirabe.calls" && bad "  ... nor is its withdrawal tried" "$(cat "$T/shirabe.calls")" || ok "  ... nor is its withdrawal tried"
}
unseen_case "content koto doesn't give" "ship the first half" ""
mkdir -p "$KOTO_STORE/decisions/content-refused"
: > "$KOTO_STORE/decisions/content-refused/$(printf '%s' "$CQ" | tr / _)"
unseen_case "content koto refuses as incomplete" "ship the second half" "content_mismatch"
rm -rf "$KOTO_STORE/decisions/content-refused"
printf 'not json\n' > "$KOTO_STORE/decisions/content/$(printf '%s' "$CQ" | tr / _).json"
unseen_case "content that isn't JSON" "ship the rest" "koto's answer could not be parsed"
rm -rf "$KOTO_STORE/decisions"

echo "== a row naming a unit, when pick's facts can't be read =="
mkdir -p "$KOTO_STORE/context/$SR/coord"
PICKF="$KOTO_STORE/context/$SR/coord/pick.json"
pick_rows() { # pick_rows <label> <exit> <stderr>: a pause and a follow-up row on "Feature 9"
    local before
    before=$(session_snapshot "$SR")
    bash "$RS" --session "$SR" --standing pause --on "Feature 9" --until lifted --what "hold it" --owner "the human" >/dev/null 2>"$T/err"
    eq "a pause, $1: exit $2" "$2" $?
    grep -qF "$3" "$T/err" && ok "  ... and says why" || bad "  ... and says why" "$(cat "$T/err")"
    bash "$RS" --session "$SR" --work "Feature 9" --kind follow-up --who "the human" --next "look again" >/dev/null 2>"$T/err"
    eq "a follow-up row, $1: exit $2" "$2" $?
    grep -qF "$3" "$T/err" && ok "  ... and says why" || bad "  ... and says why" "$(cat "$T/err")"
    eq "  ... and neither is written" "$before" "$(session_snapshot "$SR")"
}
: > "$PICKF"
pick_rows "an empty answer for pick's facts" 2 "cannot read coord/pick.json: koto gave an empty answer"
printf ' \n' > "$PICKF"
pick_rows "white space alone for pick's facts" 2 "cannot read coord/pick.json: koto gave an empty answer"
printf '{"units":[{"unit":"Feature 2"}]}' > "$PICKF"
pick_rows "a unit pick doesn't list" 65 "is not a unit pick lists"
rm -f "$PICKF"

done_tests state-stored-set_test
