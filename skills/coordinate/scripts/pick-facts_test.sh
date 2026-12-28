#!/usr/bin/env bash
# pick-facts_test.sh -- pick-facts.sh, the facts pick decides on.
#
# Covers: `pick` with coord/pick.json for two executing holdings, one parked
# worker and one local agent (which has no holding) reading active 2 and
# parked 1; each unit's blocked, blocked_by and blocker_landed flags as the
# fixture roadmap's Dependencies and Status lines say, in the roadmap's
# order, with the holding that covers it; the prefix heading form; the
# roadmap read from the host's default branch; `scope-complete` when every
# feature is done (a Status opening Done or Dropped, a note after it
# allowed), and not for `Doneness` or a roadmap with no features; a
# missing roadmap (2, naming its done/ path too); a roadmap moved to
# docs/roadmaps/done/ read there, the opening path winning while it is there;
# discipline units from the host's open issues with the
# discipline's label in issue-number order (never a search); `rotation-over`
# only after record/rotation's end date, or once the rotation's reasoning is
# written, a session with no record/rotation refused (2), and no carry owed
# (a rotation carries its predecessor's decisions when it opens); CAP and PARKED_BOUND from the session; the
# sealed token; every token in koto's capture alphabet; pick.json's host; every
# Unit cell form dispatch-common.sh dc_unit_forms lists from pick.json is one
# this script reads as covering its unit, and the old template's form isn't;
# units a person assigned (Standing assignment rows: issues or pull requests
# read in their own repositories in one GraphQL read, a closed or merged one
# done, a failed, partial or unknown-state answer refused; a release open
# until its row ends) listed
# after the roadmap's, covered by a holding, their forms the dispatch path
# takes, and an open one keeping the roadmap from completing; a unit's
# awaiting, answered and follow_up from the record's Work rows and Decisions
# entries, none of them holding a slot; a unit's verdict_owed from a
# verdict-owed Work row, with and without its holding, and no brief form for
# it; a unit's rework text from a rework Work row, the unit offered and
# briefable. On a roadmap/v3 roadmap (`## Milestones`, `### Milestone N:`)
# the facts are the v2 roadmap's (units, dependencies, blocked flags and
# statuses, holdings, landed and Work rows), the Dependencies prose still
# saying `Feature N` naming the item tagged `Milestone N`; holdings, a landed
# row and verdict-owed and follow-up rows written under `Feature N` cover
# `Milestone N`, a holding naming `Milestone 2` covers a v2 `Feature 2`, and
# `Milestone 03`, `feature 2` and `#2` cover nothing; a pause written on
# `Feature 3` marks the v3 unit `Milestone 3` paused and no other, a go-ahead
# on `Feature 4` lets `Milestone 4` through a pause on all, and a pause on
# `Milestone 2` holds a v2 `Feature 2`. The decider's slice,
# coord/pick_slice.json: on a roadmap of 200 Done features and 3 open ones the
# facts are over the 12,000-byte cap and the slice under it, the Done units
# collapsed to a done list, a blocker named by its tag, null, false and
# empty-list fields left out of units and holdings, the counts, bounds,
# pauses and decisions the facts', and its key set pinned; a done unit owed a verdict, with rework or
# covered by a holding keeps its row; a second visit rewrites the slice; every
# coordinate.pick.choice fixture's input is a slice, and some carry a long
# done list. The record is the run's session's; no record issue or pull request
# is read.
# A visit with a replaced pull request, cut after each write it makes to the
# record and run again, leaves the drift's entry once and the row written.
# A holding whose worker's Claude jobs here are all finished is stopped and
# holds no slot, draft or waiting on its merge; a live one counts.
# A holding whose worker a good niwa listing no longer shows is gone and holds
# no slot; a failed listing, a manager outside the workspace and a dispatching
# holding read unknown and keep it; a kept dispatch id pairs the holding with
# its row; the listing is read once a run; and the skeleton case carries a
# --json launch through state-holding.sh --identity, pick-facts.sh and
# deferral-check.sh while niwa lists the worker, after it is removed, and
# with a listing that fails.
# A roadmap unit's issue is its recorded `**Issue:**` pointer, read from the
# roadmap roadmap-issues_test.sh holds `ensure --no-pr` to, in the facts and
# the slice, and null on a roadmap that records none.
# A roadmap unit's claim (scripts/lib/claim-state.sh): every unit's issue and
# the roadmap's own issue in one GraphQL read; held through an assignee, a
# collaborator's pull request or the roadmap issue, contested by the login
# and another account or by another author's (or a deleted account's) pull
# request, own through a roadmap issue the login holds, free with the login's
# own pull request or no claim; silent at 168 hours and not at 167, never
# through the roadmap or when contested; a failed read, a missing or
# truncated issue, an unreadable roadmap issue or login leaving the affected
# units unreadable with a reason while the facts print; no claim on a
# discipline unit or a unit with no issue; held, contested and unreadable
# units never offered by the slice and listed in its held list; nothing
# written. The GitHub refresh: link and replace written to the row with an
# entry each, merged-outside an entry once and routed off-path, closed,
# conflict, a fork and another holding's pull request writing nothing, the
# slice leaving the refresh's fields out, and a failed, empty, late or
# thousand-row list reading stale with the visit exiting 0 and nothing
# written. coord/open_prs.json: the open numbers of the host and of every
# holding's repository with where the log stood before the lists, the extra
# list made after every other read, a repository with no good list keeping its
# earlier entry, and a key that can't be read or written, a slow or failed
# extra list and a log that can't be read each leaving the facts, the slice
# and the verdict as they are. Each holding's facts carry the session name its worker kept, and
# the facts list the manager's own workers no holding names as orphans, from
# the one listing read, with no orphans key when no manager id is known or
# the listing failed; the slice carries neither.
#
# Usage: bash skills/coordinate/scripts/pick-facts_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
# pick-facts.sh reads Claude jobs under DC_CLAUDE_HOME (default $HOME/.claude) to
# mark a stopped worker. Point it at an empty fixture home so no block reads
# the host's real jobs; the stopped-worker block swaps in its own jobs.
EMPTY_CLAUDE_HOME="$T/claude-empty"
mkdir -p "$EMPTY_CLAUDE_HOME/jobs"
export DC_CLAUDE_HOME="$EMPTY_CLAUDE_HOME"
# A seeded job's listing row (dispatch-common.sh dc_job_row) comes from a
# stub `claude agents --json --all` that lists nothing, never the host's real
# CLI.
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/claude-cli"
chmod +x "$T/claude-cli"
export DC_CLAUDE_CLI="$T/claude-cli"
# The manager's own ids decide its orphans; only the block that tests them
# sets them, so no other block reads this session's.
unset NIWA_DISPATCH_ID CLAUDE_CODE_SESSION_ID
PF="$HERE/pick-facts.sh"
CL="$HERE/coord-log.sh"
tok_shape() {
    local re='^[A-Za-z0-9 :/_.@-]*$'
    if [[ ${2% sealed:*} =~ $re ]]; then ok "$1"; else bad "$1" "[$2]"; fi
}
RP=docs/roadmaps/ROADMAP-plugin-system.md
roadmap() { # roadmap <s1> <s2> <s3> <s4> <s5>
    printf -- '---\nstatus: Active\n---\n\n# ROADMAP\n\n## Features\n\n'
    printf '### Feature 1: Loader\n**Dependencies:** None\n**Status:** %s\n\n' "$1"
    printf '### Feature 2: Registry\n**Needs:** `needs-design`\n**Dependencies:** Feature 1\n**Status:** %s\n\n' "$2"
    printf '### Feature 3: Sandbox\n**Dependencies:** Features 1 and 2\n**Status:** %s\n\n' "$3"
    printf '### Feature 4: Docs\n**Dependencies:** None\n**Status:** %s\n\n' "$4"
    printf '### Feature 5: Telemetry\n**Dependencies:** Feature 4\n**Status:** %s\n\n' "$5"
    printf '## Sequencing Rationale\n\nNone.\n'
}
pr() { # pr <n> <state> <draft>
    db '.prs += [{repo: "acme/widgets", number: $n, title: "w", body: "", state: $s, isDraft: ($d == "true"), isCrossRepository: false,
        baseRefName: "main", headRefName: "feat/\($n)", headRefOid: $h, author: "alice", editor: null}]' \
        --argjson n "$1" --arg s "$2" --arg d "$3" --arg h "$SHA_HEAD"
}
link() { printf '[#%s](https://github.com/acme/widgets/pull/%s)' "$1" "$1"; }
seed() { # seed <record-json>: the record the next session() holds
    db_init
    SEED=$1 ROT=
}
# Built with --arg: bash 3.2 misreads escaped quotes nested in "$(...)".
X_A=$(jq -nc --arg p "$(link 21)" '{unit: "Feature 2", pull_request: $p}')
X_C=$(jq -nc --arg p "$(link 23)" --arg h "$SHA_HEAD" '{unit: "Feature 3: Sandbox", phase: "scoping-ahead", pull_request: $p, verified_head: $h}')
HOLDINGS=$(jq -nc --argjson a "$(holding alpha "$X_A")" \
    --argjson b "$(holding beta '{"unit": "Feature 4", "pull_request": ""}')" \
    --argjson c "$(holding gamma "$X_C")" \
    '[$a, $b, $c]')
REC=$(record_json roadmap plugin-system | jq -c --argjson h "$HOLDINGS" '.holdings = $h')
N=0
session() { # session <vars-json> <name>: a run at pick_facts, holding the seeded record (and a rotation's window)
    N=$((N + 1))
    # The count runs into the hour, so the stamp stays a time past 59 runs.
    S="coordinate-$2-20260926T$(printf '%02d%02d' $((8 + N / 60)) $((N % 60)))00Z"
    found_session "$S" "$1"
    seed_session "$S" "$SEED"
    [ -z "$ROT" ] || printf '%s' "$ROT" | koto context add "$S" record/rotation
    log_to "$S" reconcile pick_facts
}
facts() { cat "$KOTO_STORE/context/$S/coord/pick.json"; }

echo "== roadmap: pick =="
seed "$REC"; pr 21 OPEN true; pr 23 OPEN false
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
# The local agent is a subagent in the coordinator's own session: it never has
# a Holdings row, so the fixture's local agent is visible only as its absence.
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
OUT=$(bash "$PF" --session "$S" 2>"$T/err")
eq "features left to do is pick" "pick" "${OUT% sealed:*}"
tok_shape "pick is in koto's capture alphabet" "$OUT"
bash "$CL" check --session "$S" --state pick_facts --sealed "$OUT" && ok "the token is sealed to pick_facts" || bad "the token is sealed to pick_facts"
eq "two executing holdings, one parked worker and a local agent read active 2 and parked 1" "2 1" "$(facts | jq -r '"\(.active) \(.parked)"')"
eq "the cap and parked bound are the session's" "5 3" "$(facts | jq -r '"\(.cap) \(.parked_bound)"')"
# A Run parked-bound row, written as a person's change, wins over PARKED_BOUND
# (shirabe#2106), in the facts and in the slice the decider reads.
bash "$HERE/state-stored-set.sh" --session "$S" --run parked-bound 5 --by "the human" >/dev/null 2>"$T/err"
eq "a parked-bound row is written" 0 $?
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "  ... and pick.json reports the row's bound, the cap still the session's" "5 5" "$(facts | jq -r '"\(.cap) \(.parked_bound)"')"
eq "  ... and so does the pick slice" "5" "$(jq -r '.parked_bound' "$KOTO_STORE/context/$S/coord/pick_slice.json")"
eq "units come in the roadmap's order" "Feature 1,Feature 2,Feature 3,Feature 4,Feature 5" "$(facts | jq -r '[.units[].unit] | join(",")')"
eq "Feature 2 depends on a Done feature: unblocked, blocker landed" "false [] true" "$(facts | jq -c -r '.units[1] | "\(.blocked) \(.blocked_by | tojson) \(.blocker_landed)"')"
eq "Feature 3 waits on Feature 2: blocked by 2, blocker not landed" "true [2] false" "$(facts | jq -c -r '.units[2] | "\(.blocked) \(.blocked_by | tojson) \(.blocker_landed)"')"
eq "Feature 4 has no dependency: unblocked, nothing to land" "false [] false" "$(facts | jq -c -r '.units[3] | "\(.blocked) \(.blocked_by | tojson) \(.blocker_landed)"')"
eq "Feature 5 is Dropped: never blocked, though its dependency isn't Done" "false []" "$(facts | jq -c -r '.units[4] | "\(.blocked) \(.blocked_by | tojson)"')"
eq "Done and Dropped read done" "true true false" "$(facts | jq -r '[.units[0].done, .units[4].done, .units[1].done] | map(tostring) | join(" ")')"
eq "each unit carries the holding that covers it" '{"worker":"alpha","phase":"executing"}|{"worker":"gamma","phase":"scoping-ahead"}|{"worker":"beta","phase":"executing"}|null' \
    "$(facts | jq -c -r '[.units[1].holding, .units[2].holding, .units[3].holding, .units[0].holding] | map(tojson) | join("|")')"
eq "the holdings list which is parked" "alpha:false beta:false gamma:true" "$(facts | jq -r '[.holdings[] | "\(.worker):\(.parked)"] | join(" ")')"
eq "no holding is merged" "alpha:false beta:false gamma:false" "$(facts | jq -r '[.holdings[] | "\(.worker):\(.merged)"] | join(" ")')"
grep -q "contents/$RP?ref=main" "$GH_DB.calls" && ok "the roadmap is read from the default branch" || bad "the roadmap is read from the default branch" "$(calls)"
# A confirmed merge clears a row's Pull request cell and keeps its Verified
# head until teardown: the row is merged and holds no slot under the cap.
X_M=$(jq -nc --arg h "$SHA_HEAD" '{unit: "Feature 2", pull_request: "", verified_head: $h}')
seed "$(record_json roadmap plugin-system | jq -c --argjson m "$(holding alpha "$X_M")" --argjson b "$(holding beta '{"unit": "Feature 4", "pull_request": ""}')" '.holdings = [$m, $b]')"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "a merged row reads merged, neither active nor parked" "alpha:true:false 1 0" "$(facts | jq -r '([.holdings[] | select(.worker == "alpha") | "\(.worker):\(.merged):\(.parked)"] | join(" ")) + " \(.active) \(.parked)"')"
grep -qE 'search|PUT|POST|DELETE|edit|ready' "$GH_DB.calls" && bad "it only reads" "$(calls)" || ok "it only reads"
# The pull request the row merged with reaches the facts; a row without the key names none (shirabe#3457).
kept_seen() { facts | jq -c '[.holdings[] | {worker, pull_request, merged, kept: (if has("merged_pull_request") then .merged_pull_request else "no key" end)}]'; }
seed "$(record_json roadmap plugin-system | jq -c --argjson m "$(holding alpha "$X_M")" --argjson b "$(holding beta '{"unit": "Feature 4", "pull_request": ""}')" \
    '.holdings = [$m + {merged_pull_request: "[#12](https://github.com/acme/widgets/pull/12)"}, $b]')"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "a merged row's own pull request is in the facts beside its empty cell, and a row without one has no key" \
    '[{"worker":"alpha","pull_request":"","merged":true,"kept":"[#12](https://github.com/acme/widgets/pull/12)"},{"worker":"beta","pull_request":"","merged":false,"kept":"no key"}]' "$(kept_seen)"
# A pull request GitHub reads MERGED frees its holding's slot before the
# record confirms the merge (shirabe#1385), when the worker has nothing left:
# a Verified head, or the work-on entry point, which lands one pull request.
# A /deliver row without a Verified head may be on a multi-pr plan whose first
# pull request merged, and a scoping-ahead row still waits for its execution:
# both keep their slot.
lk() { jq -nc --arg p "$(link "$1")" '{pull_request: $p}'; }
vh() { jq -c --arg h "$SHA_HEAD" '. + {verified_head: $h}'; }
MERGED_HOLDINGS=$(jq -nc \
    --argjson a "$(holding alpha "$(lk 31 | vh | jq -c '. + {unit: "Feature 2"}')")" \
    --argjson b "$(holding beta "$(lk 32 | jq -c '. + {unit: "Feature 4", entry_point: "/shirabe:work-on"}')")" \
    --argjson c "$(holding gamma "$(lk 33 | jq -c '. + {unit: "Feature 5"}')")" \
    --argjson d "$(holding delta "$(lk 34 | vh | jq -c '. + {unit: "Feature 3", phase: "scoping-ahead"}')")" \
    --argjson e "$(holding epsilon "$(lk 35 | jq -c '. + {unit: "#7", entry_point: "work-on"}')")" \
    --argjson f "$(holding zeta "$(lk 36 | jq -c '. + {unit: "#8", entry_point: "work-on"}')")" \
    --argjson g "$(holding eta "$(lk 37 | vh | jq -c '. + {unit: "#9"}')")" \
    --argjson h "$(holding theta "$(jq -nc --arg h "$SHA_HEAD" '{unit: "#10", pull_request: "", verified_head: $h}')")" \
    --argjson i "$(holding iota "$(lk 38 | vh | jq -c '. + {unit: "#11", entry_point: "/shirabe:execute"}')")" \
    '[$a, $b, $c, $d, $e, $f, $g, $h, $i]')
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$MERGED_HOLDINGS" '.holdings = $h')"
pr 31 MERGED false; pr 32 MERGED false; pr 33 MERGED false; pr 34 MERGED false; pr 38 MERGED false
pr 35 OPEN true; pr 36 OPEN false; pr 37 OPEN false
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
row_of() { facts | jq -r --arg w "$1" '.holdings[] | select(.worker == $w) | "merged \(.merged), parked \(.parked)"'; }
eq "a merged pull request behind a Verified head, unconfirmed, no longer counts against the run's worker cap" "merged true, parked false" "$(row_of alpha)"
eq "a merged work-on pull request with no Verified head no longer counts against the run's worker cap" "merged true, parked false" "$(row_of beta)"
eq "a /deliver row with no Verified head whose pull request merged keeps its slot (a multi-pr plan's first)" "merged false, parked false" "$(row_of gamma)"
eq "a scoping-ahead row whose pull request merged keeps its slot (its execution is still to come)" "merged false, parked false" "$(row_of delta)"
eq "a work-on row whose pull request is an open draft is active" "merged false, parked false" "$(row_of epsilon)"
eq "a work-on row whose pull request is open and ready, with no Verified head, is active" "merged false, parked false" "$(row_of zeta)"
eq "a Verified head and an open, ready pull request is still parked" "merged false, parked true" "$(row_of eta)"
eq "a confirmed merge's blank cell is still merged" "merged true, parked false" "$(row_of theta)"
# send_execution moves a scoping-ahead row on to executing with the execution's
# entry point, keeping the scoping's Verified head and its merged link.
eq "an execute row sent on from scoping ahead keeps its slot, its scoping's Verified head and merged link notwithstanding" "merged false, parked false" "$(row_of iota)"
eq "gamma, delta, epsilon, zeta and iota are active, eta parked" "5 1" "$(facts | jq -r '"\(.active) \(.parked)"')"
grep -qE 'search|PUT|POST|DELETE|edit|ready' "$GH_DB.calls" && bad "  ... it only reads" "$(calls)" || ok "  ... it only reads"

# The workspace the liveness cases run from (a niwa workspace made here, its
# listing the testdata/niwa stand-in's), and the helpers they share.
WS="$T/ws-live"
mkdir -p "$WS/.niwa" && : > "$WS/.niwa/workspace.toml"
WS=$(cd -P "$WS" && pwd -P)
# only_live <session>: cancel every other live run of this scope, so a write
# into <session> finds one live run, as state-write.sh requires.
only_live() {
    local d n
    for d in "$KOTO_STORE"/sessions/coordinate-roadmap-plugin-system-*; do
        n=${d##*/}
        [ "$n" = "$1" ] || grep -q workflow_cancelled "$d/koto-$n.state.jsonl" 2>/dev/null || log_end "$n"
    done
}
export NIWA_CALLS="$T/niwa.calls"
lrow() { jq -nc --arg s "$1" --arg d "${2:-}" '{name: ("ws+" + $s), session_name: $s, path: "/p"} + (if $d == "" then {} else {dispatch_id: $d} end)'; }

echo "== roadmap: a stopped worker holds no slot (shirabe#1419) =="
# A worker whose Claude job on this host is finished (its state file reads
# done, stopped or failed) is kept in the record until its pull request
# merges, but nothing runs for it: it doesn't count against the cap, whether
# its pull request is a draft or open and waiting on its merge. A live job, a
# topic with any unfinished job, and a topic with no job seen here still
# count. The jobs are DC_CLAUDE_HOME's, as dispatch-common.sh reads them.
export DC_CLAUDE_HOME="$T/claude-1419"
job() { # job <id> <session name> <state>
    mkdir -p "$DC_CLAUDE_HOME/jobs/$1"
    jq -nc --arg n "$2" --arg s "$3" '{name: $n, state: $s}' > "$DC_CLAUDE_HOME/jobs/$1/state.json"
}
job a1a1a1a1 liveone-0000aaa1 working
job a2a2a2a2 livetwo-0000aaa2 working
job b1b1b1b1 goneone-0000bbb1 done
job b2b2b2b2 gonetwo-0000bbb2 stopped
job b3b3b3b3 goneready-0000bbb3 failed
job b4b4b4b4 goneparked-0000bbb4 done
job c1c1c1c1 mixed-0000ccc1 done
job c2c2c2c2 mixed-0000ccc2 working
dr() { lk "$1" | jq -c --arg u "$2" '. + {unit: $u, entry_point: "work-on"}'; }
STOPPED_HOLDINGS=$(jq -nc \
    --argjson a "$(holding liveone "$(dr 51 '#51')")" \
    --argjson b "$(holding livetwo "$(dr 52 '#52')")" \
    --argjson c "$(holding goneone "$(dr 53 '#53')")" \
    --argjson d "$(holding gonetwo "$(dr 54 '#54')")" \
    --argjson e "$(holding goneready "$(dr 55 '#55')")" \
    --argjson f "$(holding mixed "$(dr 56 '#56')")" \
    --argjson g "$(holding unseen "$(dr 57 '#57')")" \
    --argjson i "$(holding goneparked "$(dr 58 '#58' | vh)")" \
    '[$a, $b, $c, $d, $e, $f, $g, $i]')
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$STOPPED_HOLDINGS" '.holdings = $h')"
for n in 51 52 53 54 56 57; do pr $n OPEN true; done; pr 55 OPEN false; pr 58 OPEN false
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
# Run from the test's own workspace with the listing failing, so every host
# reads listing-failed: from the caller's directory a host outside any niwa
# workspace would read workspace-unreadable instead.
(cd "$WS" && NIWA_LIST_MODE=fail bash "$PF" --session "$S" >/dev/null 2>"$T/err")
st_of() { facts | jq -r --arg w "$1" '.holdings[] | select(.worker == $w) | "stopped \(.stopped), parked \(.parked)"'; }
eq "a live worker with a draft pull request counts as active" "stopped false, parked false" "$(st_of liveone)"
eq "a stopped worker with a draft pull request holds no slot" "stopped true, parked false" "$(st_of goneone)"
eq "a worker whose job reads stopped holds no slot" "stopped true, parked false" "$(st_of gonetwo)"
eq "a stopped worker whose ready pull request waits on its merge holds no slot" "stopped true, parked false" "$(st_of goneready)"
eq "a topic with one finished job and one running is live" "stopped false, parked false" "$(st_of mixed)"
eq "a topic with no job seen on this host, its listing failed, still counts as active" "stopped false, parked false, unknown listing-failed" \
    "$(st_of unseen), $(facts | jq -r '.holdings[] | select(.worker == "unseen") | "\(.liveness) \(.reason)"')"
eq "a stopped worker with a Verified head and a ready pull request still counts as parked" "stopped true, parked true" "$(st_of goneparked)"
eq "stopped workers hold no slot: pick no longer counts the stopped holding as active" "4 1" "$(facts | jq -r '"\(.active) \(.parked)"')"
eq "  ... the slice carries the stopped mark" "goneone,goneparked,goneready,gonetwo" \
    "$(jq -r '[.holdings[] | select(.stopped == true) | .worker] | sort | join(",")' "$KOTO_STORE/context/$S/coord/pick_slice.json")"
# The same holdings read against a good listing that shows every worker but
# the unseen one: it is gone and leaves the active count.
printf '%s\n' "$(lrow liveone-0000aaa1)" "$(lrow livetwo-0000aaa2)" "$(lrow mixed-0000ccc2)" "$(lrow goneparked-0000bbb4)" \
    | jq -sc . > "$T/listing-1419.json"
: > "$NIWA_CALLS"
(cd "$WS" && NIWA_LISTING="$T/listing-1419.json" bash "$PF" --session "$S" >/dev/null 2>"$T/err")
eq "a topic with no job seen on this host, missing from a good listing, is gone and leaves active" "gone not-listed 3 1" \
    "$(facts | jq -r '(.holdings[] | select(.worker == "unseen") | "\(.liveness) \(.reason)") + " \(.active) \(.parked)"')"
eq "  ... the run read the listing once" 1 "$(grep -c '^list --json$' "$NIWA_CALLS")"
export DC_CLAUDE_HOME="$EMPTY_CLAUDE_HOME"

echo "== roadmap: a worker niwa no longer lists holds no slot =="
# Each holding's worker is live, gone or unknown by niwa's listing of the
# manager's own workspace (worker-join.sh wj_liveness), read once a run. A
# good listing without the worker reads gone, and a gone worker holds no slot,
# draft or waiting on its merge; one it shows reads live. A listing that fails
# reads every worker unknown, and an unknown worker keeps its slot, as does a
# dispatching holding, which no listing is asked about. A kept identity pairs
# by its dispatch id, whatever the row's name. The slice carries neither the
# liveness nor its reason. Run from a workspace made here, the listing the
# testdata/niwa stand-in's.
LDID=5d0c1a2b-''3c4d-4e5f-8a6b-7c8d9e0f1a2b
printf '%s\n' "$(lrow livew-0000abcd)" "$(lrow renamed-0000abcd "$LDID")" | jq -sc . > "$T/listing.json"
LIVE_HOLDINGS=$(jq -nc \
    --argjson a "$(holding livew "$(dr 61 '#61')")" \
    --argjson b "$(holding gonew "$(dr 62 '#62')")" \
    --argjson c "$(holding idw "$(dr 63 '#63')")" \
    --argjson d "$(holding pending "$(dr 64 '#64' | jq -c '. + {dispatch_status: "dispatching"}')")" \
    '[$a, $b, $c, $d]')
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$LIVE_HOLDINGS" '.holdings = $h')"
for n in 61 62 63 64; do pr $n OPEN true; done
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
only_live "$S"
jq -nc --arg d "$LDID" '{dispatch_id: $d}' > "$T/idw.json"
bash "$HERE/state-holding.sh" --session "$S" --topic idw --identity "$T/idw.json" >/dev/null 2>"$T/err"; RC=$?; cat "$T/err" >&2; (exit $RC)
eq "idw's identity is kept beside its holding" 0 $?
: > "$NIWA_CALLS"
(cd "$WS" && NIWA_LISTING="$T/listing.json" bash "$PF" --session "$S" >/dev/null 2>"$T/err")
lv_of() { facts | jq -r --arg w "$1" '.holdings[] | select(.worker == $w) | "\(.liveness) \(.reason)"'; }
eq "a worker the listing shows is live" "live listed" "$(lv_of livew)"
eq "a worker the listing doesn't show is gone" "gone not-listed" "$(lv_of gonew)"
eq "a kept dispatch id pairs with the row that holds it, whatever its name" "live listed" "$(lv_of idw)"
eq "a dispatching holding is unknown, never asked about" "unknown dispatching" "$(lv_of pending)"
eq "the gone worker holds no slot" "3 0" "$(facts | jq -r '"\(.active) \(.parked)"')"
eq "  ... from one listing read for the run" 1 "$(grep -c '^list --json$' "$NIWA_CALLS")"
eq "  ... and the slice carries neither liveness nor reason" "0" \
    "$(jq '[.holdings[] | select(has("liveness") or has("reason"))] | length' "$KOTO_STORE/context/$S/coord/pick_slice.json")"
(cd "$WS" && NIWA_LIST_MODE=fail NIWA_LISTING="$T/listing.json" bash "$PF" --session "$S" >/dev/null 2>"$T/err")
eq "a listing that fails reads every worker unknown" "unknown listing-failed|unknown listing-failed|unknown listing-failed|unknown dispatching" \
    "$(facts | jq -r '[.holdings[] | "\(.liveness) \(.reason)"] | join("|")')"
eq "  ... and every one keeps its slot" "4 0" "$(facts | jq -r '"\(.active) \(.parked)"')"
(cd "$WS" && NIWA_LIST_MODE=invalid NIWA_LISTING="$T/listing.json" bash "$PF" --session "$S" >/dev/null 2>"$T/err")
eq "a listing that prints no array reads unknown, every slot kept" "unknown listing-invalid 4" \
    "$(facts | jq -r '(.holdings[] | select(.worker == "gonew") | "\(.liveness) \(.reason)") + " \(.active)"')"
(cd "$WS" && COORD_READ_DEADLINE=1 NIWA_LIST_MODE=sleep NIWA_LIST_SLEEP=20 NIWA_LISTING="$T/listing.json" bash "$PF" --session "$S" >/dev/null 2>"$T/err")
eq "a listing past COORD_READ_DEADLINE reads unknown, every slot kept" "unknown listing-timeout 4" \
    "$(facts | jq -r '(.holdings[] | select(.worker == "gonew") | "\(.liveness) \(.reason)") + " \(.active)"')"
(cd "$T" && bash "$PF" --session "$S" >/dev/null 2>"$T/err")
eq "a manager outside the workspace reads every worker unknown, keeping its slot" "workspace-unreadable 4" \
    "$(facts | jq -r '"\(.holdings[0].reason) \(.active)"')"

echo "== roadmap: each holding pairs with its own worker =="
# Two topics that agree in their first 40 characters but reduce to different
# slugs each pair with their own row, and both count active. A holding paired
# by its topic alone with one row that has a top-level dispatch id and session
# name and no parent naming another session keeps that row's identity; a row
# with a foreign parent, or whose dispatch id is only its authority's, is
# still live but nothing is kept. Two rows matching one holding's full topic
# read unknown (ambiguous) and keep the slot, with nothing kept. Once kept,
# an identity pairs its holding with its own row even where two siblings'
# topics reduce to one slug. deferral-check.sh counts what pick counts.
P40=shared----------------------------------
DA=1a2b3c4d-''5e6f-4a7b-8c9d-0e1f2a3b4c5d
DB=2b3c4d5e-''6f70-4b8c-9dae-1f2a3b4c5d6e
DF=3c4d5e6f-''7081-4c9d-8ebf-2a3b4c5d6e7f
DU=4d5e6f70-''8192-4dae-9fc0-3b4c5d6e7f80
FOREIGN=0f0e0d0c-''0b0a-4909-8807-060504030201
printf '%s\n' "$(lrow shared_alpha-''0000aaaa "$DA")" "$(lrow shared_beta-''0000bbbb "$DB")" \
    "$(lrow foreign-0000cccc "$DF" | jq -c --arg p "$FOREIGN" '. + {parent_session_id: $p}')" \
    "$(lrow authonly-0000dddd | jq -c --arg d "$DU" '. + {authority: {dispatch_id: $d}}')" \
    "$(lrow dup-0000eeee)" "$(lrow dup-0000ffff)" | jq -sc . > "$T/own-listing.json"
OWN_HOLDINGS=$(jq -nc \
    --argjson a "$(holding "${P40}alpha" "$(dr 81 '#81')")" \
    --argjson b "$(holding "${P40}beta" "$(dr 82 '#82')")" \
    --argjson c "$(holding foreign "$(dr 83 '#83')")" \
    --argjson d "$(holding authonly "$(dr 84 '#84')")" \
    --argjson e "$(holding dup "$(dr 85 '#85')")" \
    '[$a, $b, $c, $d, $e]')
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$OWN_HOLDINGS" '.holdings = $h')"
for n in 81 82 83 84 85; do pr $n OPEN true; done
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
only_live "$S"
(cd "$WS" && NIWA_LISTING="$T/own-listing.json" bash "$PF" --session "$S" >/dev/null 2>"$T/err")
own() { facts | jq -r --arg w "$1" '.holdings[] | select(.worker == $w) | "\(.liveness) \(.reason)"'; }
kept() { bash "$HERE/state-holding.sh" --session "$S" --topic "$1" --read 2>/dev/null | jq -c '.identity // {} | [.dispatch_id, .session_name] | map(. // "-") | join(" ")'; }
eq "two topics sharing their first 40 characters each read live" "live listed|live listed" "$(own "${P40}alpha")|$(own "${P40}beta")"
eq "  ... each keeps its own worker's identity" "\"$DA shared_alpha-""0000aaaa\"|\"$DB shared_beta-""0000bbbb\"" "$(kept "${P40}alpha")|$(kept "${P40}beta")"
eq "a row whose parent is another session reads live, nothing kept" "live listed|\"- -\"" "$(own foreign)|$(kept foreign)"
eq "a row with only its authority's dispatch id reads live, nothing kept" "live listed|\"- -\"" "$(own authonly)|$(kept authonly)"
eq "two rows matching one holding's full topic read ambiguous, nothing kept" "unknown ambiguous|\"- -\"" "$(own dup)|$(kept dup)"
eq "  ... and every holding counts active" 5 "$(facts | jq -r .active)"
log_to "$S" pick_facts pick
log_evidence "$S" pick '{"choice":"dispatch","unit":"beta"}'
log_to "$S" pick dispatch_check
(cd "$WS" && NIWA_LISTING="$T/own-listing.json" bash "$HERE/deferral-check.sh" --session "$S" >/dev/null 2>"$T/err")
eq "deferral-check counts the same holdings active" "$(facts | jq -r .active)" "$(jq -r .active "$KOTO_STORE/context/$S/coord/dispatch_check.json")"
# The next visit: the two siblings' workers renamed to one 40-character
# slug, as a pair of topics reducing to the same slug would be. Their kept
# identities still tell them apart.
jq -c 'map(if .session_name == "shared_alpha-''0000aaaa" then .session_name = "shared-0000aaaa" | .name = "ws+shared-''0000aaaa"
           elif .session_name == "shared_beta-''0000bbbb" then .session_name = "shared-0000bbbb" | .name = "ws+shared-''0000bbbb" else . end)' \
    "$T/own-listing.json" > "$T/own-listing2.json"
log_to "$S" dispatch_check reconcile; log_to "$S" reconcile pick_facts
(cd "$WS" && NIWA_LISTING="$T/own-listing2.json" bash "$PF" --session "$S" >/dev/null 2>"$T/err")
eq "kept identities pair two siblings with one slug, each with its own row" "live listed|live listed" "$(own "${P40}alpha")|$(own "${P40}beta")"
eq "  ... and each holding's facts carry the session name it kept" "shared_alpha-""0000aaaa|shared_beta-""0000bbbb|null" \
    "$(facts | jq -r --arg a "${P40}alpha" --arg b "${P40}beta" '[(.holdings[] | select(.worker == $a or .worker == $b or .worker == "dup") | .session_name // "null")] | join("|")')"
eq "  ... which the slice leaves out" 0 \
    "$(jq '[.holdings[] | select(has("session_name"))] | length' "$KOTO_STORE/context/$S/coord/pick_slice.json")"
# The manager's own workers no holding names: rows whose parent fields name
# the manager's dispatch id or Claude session id, from the listing already
# read. The foreign holding's row pairs by its topic; a stray row with the
# same parent pairs with nothing. No manager id, or a listing that fails,
# gives no orphans key at all.
MGR_SID=$FOREIGN
MGR_DID=5e6f7081-''92a3-4b4c-8d6e-7f8091a2b3c4
jq -c --arg p "$MGR_SID" --arg d "$MGR_DID" '. + [
    ({name: "ws+stray_s-''0000a0a1", session_name: "stray_s-''0000a0a1", path: "/p", parent_session_id: $p}),
    ({name: "ws+stray_d-''0000a0a2", session_name: "stray_d-''0000a0a2", path: "/p", authority: {parent_dispatch_id: $d}}),
    ({name: "ws+other-''0000a0a3", session_name: "other-0000a0a3", path: "/p", parent_session_id: "0a0b0c0d-''0e0f-4a1b-8c2d-3e4f5a6b7c8d"})]' \
    "$T/own-listing2.json" > "$T/orphan-listing.json"
: > "$NIWA_CALLS"
(cd "$WS" && CLAUDE_CODE_SESSION_ID=$MGR_SID NIWA_DISPATCH_ID=$MGR_DID NIWA_LISTING="$T/orphan-listing.json" bash "$PF" --session "$S" >/dev/null 2>"$T/err")
eq "the manager's workers no holding names are its orphans" "stray_s-""0000a0a1,stray_d-""0000a0a2" \
    "$(facts | jq -r '[.orphans[]? | .session_name] | join(",")')"
eq "  ... from the one listing read" 1 "$(grep -c '^list --json$' "$NIWA_CALLS")"
eq "  ... and the slice carries no orphans" false "$(jq 'has("orphans")' "$KOTO_STORE/context/$S/coord/pick_slice.json")"
(cd "$WS" && NIWA_LISTING="$T/orphan-listing.json" bash "$PF" --session "$S" >/dev/null 2>"$T/err")
eq "with no manager id the facts carry no orphans key" false "$(facts | jq 'has("orphans")')"
(cd "$WS" && CLAUDE_CODE_SESSION_ID=$MGR_SID NIWA_LIST_MODE=fail NIWA_LISTING="$T/orphan-listing.json" bash "$PF" --session "$S" >/dev/null 2>"$T/err")
eq "a listing that fails gives no orphans key rather than an empty list" false "$(facts | jq 'has("orphans")')"

echo "== roadmap: a holding is stopped by its own worker's Claude jobs =="
# A holding is stopped when the Claude jobs paired with its worker are all
# finished (worker-join.sh wj_jobs_finished): by the kept session name, by
# the kept Claude session id, else by the full topic. A finished job whose
# name only shares a sibling's 40-character slug decides nothing for this
# holding, two finished jobs of different names matching one topic leave it
# active, and a failed read of `claude agents --json --all` (testdata/claude)
# leaves every holding not stopped. deferral-check.sh counts what pick counts.
export DC_CLAUDE_HOME="$T/claude-pair" DC_CLAUDE_CLI="$HERE/testdata/claude"
unset CLAUDE_AGENTS CLAUDE_AGENTS_MODE
mkdir -p "$DC_CLAUDE_HOME/jobs"
pjob() { # pjob <id> <session name> <state> [session id]
    mkdir -p "$DC_CLAUDE_HOME/jobs/$1"
    jq -nc --arg n "$2" --arg s "$3" --arg i "${4:-}" '{name: $n, state: $s} + (if $i == "" then {} else {sessionId: $i} end)' \
        > "$DC_CLAUDE_HOME/jobs/$1/state.json"
}
PSID=7a6b5c4d-''3e2f-4a1b-9c8d-7e6f5a4b3c2d
pjob e1e1e1e1 sname-0000a001 done
pjob e2e2e2e2 swork-0000a002 working
pjob e3e3e3e3 shared-0000a003 done
pjob e4e4e4e4 shared-0000a004 working
pjob e5e5e5e5 renamed-0000a005 stopped "$PSID"
pjob e6e6e6e6 amb-0000a006 done
pjob e7e7e7e7 amb-0000a007 done
PAIR_HOLDINGS=$(jq -nc \
    --argjson a "$(holding sname "$(dr 91 '#91')")" \
    --argjson b "$(holding swork "$(dr 92 '#92')")" \
    --argjson c "$(holding "${P40}gamma" "$(dr 93 '#93')")" \
    --argjson d "$(holding "${P40}delta" "$(dr 94 '#94')")" \
    --argjson e "$(holding sid "$(dr 95 '#95')")" \
    --argjson f "$(holding amb "$(dr 96 '#96')")" \
    '[$a, $b, $c, $d, $e, $f]')
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$PAIR_HOLDINGS" '.holdings = $h')"
for n in 91 92 93 94 95 96; do pr $n OPEN true; done
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
only_live "$S"
keep_id() { # keep_id <topic> <identity-json>
    printf '%s' "$2" > "$T/pair-id.json"
    bash "$HERE/state-holding.sh" --session "$S" --topic "$1" --identity "$T/pair-id.json" >/dev/null 2>"$T/err" || cat "$T/err" >&2
}
keep_id sname '{"session_name": "sname-0000a001"}'
keep_id swork '{"session_name": "swork-0000a002"}'
keep_id "${P40}gamma" '{"session_name": "shared-0000a003"}'
keep_id "${P40}delta" '{"session_name": "shared-0000a004"}'
keep_id sid "$(jq -nc --arg i "$PSID" '{session_id: $i}')"
(cd "$WS" && bash "$PF" --session "$S" >/dev/null 2>"$T/err")
sp_of() { facts | jq -r --arg w "$1" '.holdings[] | select(.worker == $w) | "stopped \(.stopped)"'; }
eq "a kept session name whose job finished is stopped" "stopped true" "$(sp_of sname)"
eq "a kept session name whose job is working is not" "stopped false" "$(sp_of swork)"
eq "two topics sharing 40 characters are each decided by their own job" "stopped true|stopped false" \
    "$(sp_of "${P40}gamma")|$(sp_of "${P40}delta")"
eq "a kept Claude session id pairs the job whose name differs" "stopped true" "$(sp_of sid)"
eq "two finished jobs of different names matching one topic leave it not stopped" "stopped false" "$(sp_of amb)"
eq "  ... and the stopped holdings leave the active count" 3 "$(facts | jq -r .active)"
PAIR_ACTIVE=$(facts | jq -r .active)
log_to "$S" pick_facts pick
log_evidence "$S" pick '{"choice":"dispatch","unit":"beta"}'
log_to "$S" pick dispatch_check
(cd "$WS" && bash "$HERE/deferral-check.sh" --session "$S" >/dev/null 2>"$T/err")
eq "deferral-check counts the stopped, shared-prefix and ambiguous cases as pick does" "$PAIR_ACTIVE" \
    "$(jq -r .active "$KOTO_STORE/context/$S/coord/dispatch_check.json")"
log_to "$S" dispatch_check reconcile; log_to "$S" reconcile pick_facts
(cd "$WS" && CLAUDE_AGENTS_MODE=fail bash "$PF" --session "$S" >/dev/null 2>"$T/err")
eq "a failed read of Claude's agent listing leaves every holding not stopped" "0 6" \
    "$(facts | jq -r '"\([.holdings[] | select(.stopped == true)] | length) \(.active)"')"
log_to "$S" pick_facts pick
log_evidence "$S" pick '{"choice":"dispatch","unit":"beta"}'
log_to "$S" pick dispatch_check
(cd "$WS" && CLAUDE_AGENTS_MODE=fail bash "$HERE/deferral-check.sh" --session "$S" >/dev/null 2>"$T/err")
eq "  ... and deferral-check counts the same" 6 "$(jq -r .active "$KOTO_STORE/context/$S/coord/dispatch_check.json")"
export DC_CLAUDE_HOME="$EMPTY_CLAUDE_HOME" DC_CLAUDE_CLI="$T/claude-cli"

echo "== skeleton: a worker removed with niwa frees its slot =="
# End to end on one input. dispatch-worker.sh dispatches one unit on the leg
# path, passing --json to the testdata niwa stand-in, whose niwa.dispatch/v1
# document names the worker; the run keeps that identity beside the holding.
# Then, three times in the same run, pick-facts.sh and deferral-check.sh read
# niwa's listing: with the worker listed it is live and fills the cap; removed
# from niwa it is gone and its slot is free; with a listing that fails it is
# unknown and keeps its slot. Each time the check's active count is pick's.
printf '%s\n' "$(lrow k1-0000abcd)" "$(lrow k2-0000abcd)" "$(lrow k3-0000abcd)" "$(lrow k4-0000abcd)" | jq -sc . > "$T/sk-listing.json"
SK_HOLDINGS=$(jq -nc \
    --argjson a "$(holding k1 "$(dr 71 '#71')")" --argjson b "$(holding k2 "$(dr 72 '#72')")" \
    --argjson c "$(holding k3 "$(dr 73 '#73')")" --argjson d "$(holding k4 "$(dr 74 '#74')")" \
    '[$a, $b, $c, $d]')
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$SK_HOLDINGS" '.holdings = $h
    | .run = [{key: "coordinator", value: "lane-coord", set_by: "lane-coord", set: "2026-09-26T08:00Z"}]')"
for n in 71 72 73 74; do pr $n OPEN true; done
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
only_live "$S"
log_to "$S" pick_facts pick
log_evidence "$S" pick '{"choice":"dispatch","unit":"feat-x"}'
log_to "$S" pick dispatch_check; log_to "$S" dispatch_check dispatch
jq -nc '{topic: "feat-x", repo: "acme/widgets", entry_point: "deliver", entry_args: ["feat-x", "--no-merge"],
    run_mode: "--auto", phase: "executing", authority: "You are working for the owner on acme/widgets.",
    goal: "The registry ships.", unit: "Feature 2: Registry", checkpoints: ["The PR is ready."],
    acceptance: ["It registers a plugin."], dispatcher_session: "coord-alpha"}' | koto context add "$S" brief_input.json
printf 'feat-x' | koto context add "$S" dispatch_topic
printf '{"verdict":"ok","topic":"feat-x"}' | koto context add "$S" coord/dispatch_check.json
jq -nc '{scope: "roadmap", name: "plugin-system", units: [{unit: "Feature 2", number: 2, title: "Registry"}]}' | koto context add "$S" coord/pick.json
: > "$NIWA_CALLS"
OUT=$(cd "$WS" && NIWA_LISTING="$T/sk-listing.json" NIWA_HEX=1a2b3c4d bash "$HERE/dispatch-worker.sh" --session "$S" 2>"$T/sk-dw.err")
eq "skeleton: dispatch-worker.sh dispatches the unit on the leg path" "session=feat_x-""1a2b3c4d" "$OUT"
eq "  ... passing niwa --json" 1 "$(grep -c '^dispatch .*--json' "$NIWA_CALLS")"
eq "  ... and the holding reads back with niwa's identity" "leg req_1:deliver ws+feat_x-""1a2b3c4d" \
    "$(bash "$HERE/state-holding.sh" --session "$S" --topic feat-x --read | jq -r '"\(.return_path) \(.identity.instance_name)"')"
: > "$NIWA_CALLS"
SK_AT=dispatch
# sk_visit <listing file> [list mode]: the run's next visit, from the
# workspace: pick-facts.sh, then deferral-check.sh on pick's choice to
# dispatch Feature 4 (topic beta); prints the check's verdict.
sk_visit() {
    log_to "$S" "$SK_AT" reconcile; log_to "$S" reconcile pick_facts
    (cd "$WS" && NIWA_LISTING=$1 NIWA_LIST_MODE=${2:-} bash "$PF" --session "$S" >/dev/null 2>"$T/err")
    log_to "$S" pick_facts pick
    log_evidence "$S" pick '{"choice":"dispatch","unit":"beta"}'
    log_to "$S" pick dispatch_check
    SK_AT=dispatch_check
    (cd "$WS" && NIWA_LISTING=$1 NIWA_LIST_MODE=${2:-} bash "$HERE/deferral-check.sh" --session "$S" 2>"$T/err" | sed 's/ sealed:.*//')
}
# sk_counts: feat-x's liveness and reason, then pick's active count and the
# check's, each against the cap.
sk_counts() {
    printf '%s %s/%s %s/%s' "$(facts | jq -r '.holdings[] | select(.worker == "feat-x") | "\(.liveness) \(.reason)"')" \
        "$(facts | jq -r .active)" "$(facts | jq -r .cap)" \
        "$(jq -r .active "$KOTO_STORE/context/$S/coord/dispatch_check.json")" "$(jq -r .cap "$KOTO_STORE/context/$S/coord/dispatch_check.json")"
}
sk_visit "$T/sk-listing.json" > "$T/sk.out"; OUT=$(cat "$T/sk.out")
eq "skeleton: listed, the worker is live and fills the cap" "at-cap 5/5 0/3|live listed 5/5 5/5" "$OUT|$(sk_counts)"
jq -c '[.[] | select(.session_name != "feat_x-''1a2b3c4d")]' "$T/sk-listing.json" > "$T/sk-removed.json"
REC_BEFORE=$(koto context get "$S" record/holdings)
sk_visit "$T/sk-removed.json" > "$T/sk.out"; OUT=$(cat "$T/sk.out")
SK_GONE="$OUT|$(sk_counts)"
eq "  ... the gone read writes nothing to the record" "$REC_BEFORE" "$(koto context get "$S" record/holdings)"
sk_visit "$T/sk-removed.json" fail > "$T/sk.out"; OUT=$(cat "$T/sk.out")
eq "skeleton: with a listing that fails, it is unknown and keeps its slot" "at-cap 5/5 0/3|unknown listing-failed 5/5 5/5" "$OUT|$(sk_counts)"
eq "  ... each visit read the listing once for pick and once for the check" 6 "$(grep -c '^list --json$' "$NIWA_CALLS")"
eq "skeleton: a worker removed with niwa frees its slot" "ok beta|gone not-listed 4/5 4/5" "$SK_GONE"
unset NIWA_CALLS

echo "== roadmap: owed decision work, the DESIGN's blocking table's third column =="
ESC='"round": "1", "verdict": "escalate", "recommendation": "wait", "reason": "r", "context": "c", "problem": "p", "grounds": "scope", "target": "a person"'
dentry() { # dentry <n> <state> [extra JSON members]
    printf '{"decision": "%s", "round": "0", "question": "Q%s?", "options": "ship -- now\\nwait -- later", "state": "%s", "source": "self [20260925T080000Z raise %s]", "updated": "2026-09-26T07:00Z"%s}' \
        "$1" "$1" "$2" "$1" "${3:+, $3}"
}
# picked <label> <verdict> <entries...>: the record with those entries, then pick_facts
picked() {
    local label=$1 want=$2; shift 2
    seed "$(printf '%s' "$REC" | jq -c --argjson e "[$(IFS=,; echo "$*")]" '.decisions = {next: 20, entries: $e}')"; pr 21 OPEN true; pr 23 OPEN false
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$RMTEXT"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    OUT=$(bash "$PF" --session "$S" 2>"$T/err")
    eq "$label" "$want" "${OUT% sealed:*}"
}
RMTEXT=$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)
# An unrecorded write: a visit to decision_raise that left no entry stamped for it.
seed "$REC"; pr 21 OPEN true; pr 23 OPEN false
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$RMTEXT"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
log_to "$S" pick_facts decision_raise; log_to "$S" decision_raise decision_next; log_to "$S" decision_next pick_facts
OUT=$(bash "$PF" --session "$S" 2>"$T/err")
eq "an unrecorded write is decisions" "decisions unrecorded-raise" "${OUT% sealed:*}"
picked "an owed withdrawal is decisions" "decisions withdraw" "$(dentry 2 coordinator-verdict '"owed": "withdrawal"')"
picked "an owed reply is decisions" "decisions reply" \
    "$(dentry 3 settled '"owed": "reply", "outcome": "wait; reason: r", "decided_by": "a person", "source": "worker w1 [20260925T080000Z report 1.1]"')"
picked "an owed escalation is decisions" "decisions escalate" "$(dentry 5 escalated "$ESC, \"owed\": \"escalation\"")"
picked "a proposed entry is decisions" "decisions take" "$(dentry 6 proposed)"
tok_shape "decisions is in koto's capture alphabet" "$OUT"
picked "an unjudged entry is decisions" "decisions verdict" "$(dentry 7 coordinator-verdict)"
picked "a held entry is not" "pick" "$(dentry 7 coordinator-verdict '"verdict": "hold", "reason": "waits on the benchmark"')"
picked "an escalated entry that owes nothing is not" "pick" "$(dentry 5 escalated "$ESC")" "$(dentry 8 settled '"outcome": "ship; reason: r", "decided_by": "the coordinator"')"
eq "pick.json carries the unsettled entries, not the settled one" "5:escalated:wait:a person" \
    "$(facts | jq -r '[.decisions[] | "\(.decision):\(.state):\(.recommendation):\(.target)"] | join(" ")')"
RMTEXT=$(roadmap Done Done Dropped Done Dropped)
picked "owed decision work comes before scope-complete" "decisions take" "$(dentry 6 proposed)"
picked "an escalation that owes nothing lets the scope complete, for the close to report" "scope-complete" "$(dentry 5 escalated "$ESC")"

echo "== roadmap: units a person assigned outside the roadmap (shirabe#607) =="
STAND=$(jq -nc '[{standing: "s3", kind: "assignment", on: "acme/widgets#591", until: "", what: "pick the review level up front", owner: "the human", relayed_by: "", set: "2026-10-06T15:00Z"},
    {standing: "s4", kind: "assignment", on: "#592", until: "", what: "a second fix", owner: "the human", relayed_by: "", set: "2026-10-06T15:00Z"},
    {standing: "s5", kind: "assignment", on: "release acme/widgets v0.25.0", until: "", what: "cut v0.25.0 once #591 lands", owner: "the human", relayed_by: "", set: "2026-10-06T15:00Z"}]')
seed "$(record_json roadmap plugin-system | jq -c --argjson s "$STAND" --argjson h "$(holding w591 '{"unit": "acme/widgets#591", "pull_request": ""}')" '.standing = $s | .holdings = [$h]')"
db '.issues += [{repo: "acme/widgets", number: 591, title: "pick the review level up front", body: "", state: "open", author: "alice", editor: null},
    {repo: "acme/widgets", number: 592, title: "a second fix", body: "", state: "closed", author: "alice", editor: null}]'
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done Done Done Done Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
reset_calls
OUT=$(bash "$PF" --session "$S" 2>"$T/err")
eq "an open assigned unit keeps the roadmap from completing" pick "${OUT% sealed:*}"
eq "the assigned units follow the roadmap's, each with its row" "acme/widgets#591:s3 #592:s4 release acme/widgets v0.25.0:s5" \
    "$(facts | jq -r '[.units[] | select(.assigned != null) | "\(.unit):\(.assigned)"] | join(" ")')"
eq "an issue is read for its title and state; a closed one is done" "pick the review level up front:false a second fix:true" \
    "$(facts | jq -r '[.units[] | select(.number == 591 or .number == 592) | "\(.title):\(.done)"] | join(" ")')"
eq "a release is open until its row ends" "to release false" "$(facts | jq -r '.units[] | select(.unit | startswith("release")) | "\(.status) \(.done)"')"
eq "a holding covers an assigned unit by its id" '{"worker":"w591","phase":"executing"}' "$(facts | jq -c '.units[] | select(.unit == "acme/widgets#591") | .holding')"
facts > "$T/assigned-pick.json"
eq "the dispatch path takes the assigned units' ids, and host#n for #n" "acme/widgets#591 #592 acme/widgets#592 release acme/widgets v0.25.0" \
    "$(. "$HERE/dispatch-common.sh"; dc_unit_forms "$T/assigned-pick.json" | grep -v '^Feature' | tr '\n' ' ' | sed 's/ $//')"
eq "every assigned issue comes from one GraphQL read, none from gh issue view (shirabe#840)" "1 0" \
    "$(grep -c 'query pickAssigned(' "$GH_DB.calls") $(grep -c 'issue view 59[12]' "$GH_DB.calls")"
grep -q -- "-f o0=acme -f r0=widgets -F n0=591 -f o1=acme -f r1=widgets -F n1=592" "$GH_DB.calls" \
    && ok "each assigned issue is read in its own repository" || bad "each assigned issue is read in its own repository" "$(calls)"
eq "the record is read from the session, never from GitHub" 0 "$(grep -cE '^(issue|pr) view 7 ' "$GH_DB.calls")"
eq "the holdings are state-holding.sh --list's" "$(bash "$HERE/state-holding.sh" --list --session "$S" | jq -c '[.[].worker]')" \
    "$(facts | jq -c '[.holdings[].worker]')"
# refused <label> <db change>: the assigned issues' read fails or comes back
# short, and pick-facts fails the read (exit 2) rather than drop the unit or
# read it closed, writing no facts.
refused() {
    seed "$(record_json roadmap plugin-system | jq -c --argjson s "$STAND" '.standing = $s')"
    db '.issues += [{repo: "acme/widgets", number: 591, title: "t", body: "", state: "open", author: "alice", editor: null},
        {repo: "acme/widgets", number: 592, title: "a second fix", body: "", state: "closed", author: "alice", editor: null}]'
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done Done Done Done Dropped)"
    db "$2"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    bash "$PF" --session "$S" > /dev/null 2> "$T/err"
    eq "$1: exit 2" 2 $?
    grep -q "cannot read the assigned units" "$T/err" && ok "$1: and says the assigned units couldn't be read" || bad "$1: and says the assigned units couldn't be read" "$(cat "$T/err")"
    if [ -e "$KOTO_STORE/context/$S/coord/pick.json" ]; then bad "$1: no facts are written" "$(facts)"; else ok "$1: no facts are written"; fi
}
refused "a failed read (rate limited)" '.graphql_fail = true'
refused "a partial answer, the last issue null with no error" '.graphql_partial = true'
refused "an issue GitHub can't resolve" '.issues |= map(select(.number != 592))'
refused "a state other than OPEN, CLOSED or MERGED" '(.issues[] | select(.number == 592)).state = "op"'
# A row may name a pull request: it reads like an issue, open while OPEN and
# done once MERGED (or CLOSED).
PRSTAND=$(jq -nc '[{standing: "s6", kind: "assignment", on: "#30", until: "", what: "land the fix", owner: "the human", relayed_by: "", set: "2026-10-06T15:00Z"},
    {standing: "s7", kind: "assignment", on: "#31", until: "", what: "land the next", owner: "the human", relayed_by: "", set: "2026-10-06T15:00Z"}]')
seed "$(record_json roadmap plugin-system | jq -c --argjson s "$PRSTAND" '.standing = $s')"
pr 30 MERGED false; pr 31 OPEN false
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done Done Done Done Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
OUT=$(bash "$PF" --session "$S" 2>"$T/err"); rc=$?
eq "a pull request named by an assignment reads: exit 0" 0 "$rc"
eq "  ... merged is done, open isn't" "#30:merged:true #31:open:false" \
    "$(facts | jq -r '[.units[] | select(.assigned != null) | "\(.unit):\(.status):\(.done)"] | join(" ")')"
eq "  ... and the open one keeps the roadmap from completing" pick "${OUT% sealed:*}"
seed "$(record_json roadmap plugin-system | jq -c --argjson s "$(printf '%s' "$STAND" | jq -c '[.[1]]')" '.standing = $s')"
db '.issues += [{repo: "acme/widgets", number: 592, title: "a second fix", body: "", state: "closed", author: "alice", editor: null}]'
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done Done Done Done Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
OUT=$(bash "$PF" --session "$S" 2>"$T/err")
eq "with every assigned unit done, the roadmap completes" scope-complete "${OUT% sealed:*}"
echo "== roadmap: a unit parked on a decision, one answered, and a follow-up =="
WORK=$(jq -nc '[{item: "Feature 2", kind: "decision", who: "decision 5", next: "dispatch once decided", wakes: "0", updated: "2026-09-26T07:00Z"},
    {item: "Feature 4", kind: "decision", who: "decision 8", next: "dispatch once decided", wakes: "0", updated: "2026-09-26T07:00Z"},
    {item: "Feature 3", kind: "decision", who: "decision 9", next: "an entry no longer in the record", wakes: "0", updated: "2026-09-26T07:00Z"},
    {item: "Feature 5", kind: "follow-up", who: "acme/widgets#41", next: "/shirabe:execute docs/plans/PLAN-telemetry.md", wakes: "0", updated: "2026-09-26T07:00Z"}]')
seed "$(record_json roadmap plugin-system | jq -c --argjson w "$WORK" --argjson a "$(dentry 5 escalated "$ESC")" \
    --argjson b "$(dentry 8 settled '"outcome": "keep it; reason: the sandbox needs it", "decided_by": "a person"')" \
    '.work = $w | .decisions = {next: 20, entries: [$a, $b]}')"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'Not started' 'Not started' 'Not started' 'Not started')"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
OUT=$(bash "$PF" --session "$S" 2>"$T/err")
eq "an escalated entry that owes nothing doesn't stop pick" pick "${OUT% sealed:*}"
eq "a unit parked on an open entry is awaiting it" "5 null" "$(facts | jq -r '.units[] | select(.unit == "Feature 2") | "\(.awaiting) \(.answered)"')"
eq "one whose entry is settled is answered, with the outcome" 'null {"decision":"8","outcome":"keep it; reason: the sandbox needs it"}' \
    "$(facts | jq -c -r '.units[] | select(.unit == "Feature 4") | "\(.awaiting) \(.answered | tojson)"')"
eq "one whose entry is gone is answered with no outcome" 'null {"decision":"9","outcome":""}' \
    "$(facts | jq -c -r '.units[] | select(.unit == "Feature 3") | "\(.awaiting) \(.answered | tojson)"')"
eq "a follow-up names its scoping pull request and its execution" '{"after":"acme/widgets#41","next":"/shirabe:execute docs/plans/PLAN-telemetry.md"}' \
    "$(facts | jq -c '.units[] | select(.unit == "Feature 5") | .follow_up')"
eq "a unit with no such row carries none of the three" "null null null" "$(facts | jq -r '.units[0] | "\(.awaiting) \(.answered) \(.follow_up)"')"
eq "none of them holds a slot" "0 0" "$(facts | jq -r '"\(.active) \(.parked)"')"

echo "== roadmap: a landed unit, its roadmap pull request pending =="
RS='{"action":"roadmap-status","target":"Feature 4 [#30](https://github.com/acme/widgets/pull/30)","verified_head":"","attempted":"2026-09-26T09:00Z","how_to_confirm":"the roadmap on main reads Feature 4 Done"}'
seed "$(printf '%s' "$REC" | jq -c --argjson r "$RS" '.side_effects = [$r]')"; pr 21 OPEN true; pr 23 OPEN false
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' 'Not started')"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; eq "the facts are read" 0 $?
eq "the unit the record holds a roadmap pull request for is landed, with its link" "[#30](https://github.com/acme/widgets/pull/30)" \
    "$(facts | jq -r '.units[] | select(.unit == "Feature 4") | .landed')"
eq "  ... no other unit is" "null null null null" "$(facts | jq -r '[.units[] | select(.unit != "Feature 4") | .landed | tostring] | join(" ")')"
eq "  ... and it isn't Done for its dependent until the roadmap says so" "true [4]" \
    "$(facts | jq -r '.units[] | select(.unit == "Feature 5") | "\(.blocked) \(.blocked_by | tostring)"')"
. "$HERE/dispatch-common.sh"
facts > "$T/pick.json"
dc_unit_forms "$T/pick.json" | grep -qx 'Feature 4' && bad "  ... and the dispatch path renders no brief for it" "$(dc_unit_forms "$T/pick.json")" \
    || ok "  ... and the dispatch path renders no brief for it"
dc_unit_forms "$T/pick.json" | grep -qx 'Feature 5' && ok "  ... while other units keep their forms" || bad "  ... while other units keep their forms"

echo "== roadmap: a milestone whose verdict is owed =="
# A verdict-owed Work row (docs/designs/DESIGN-milestone-verdicts.md) marks
# its unit with and without the holding that did the work.
OWED=$(jq -nc '[{item: "Feature 2", kind: "verdict-owed", who: "alpha", next: "verdict owed since 2026-09-26", wakes: "0", updated: "2026-09-26T07:00Z"},
    {item: "Feature 5", kind: "verdict-owed", who: "none", next: "verdict owed since 2026-09-26", wakes: "0", updated: "2026-09-26T07:00Z"}]')
seed "$(printf '%s' "$REC" | jq -c --argjson w "$OWED" '.work = $w')"; pr 21 OPEN true; pr 23 OPEN false
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'In progress' 'Not started' 'Not started')"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; eq "the facts are read with verdicts owed" 0 $?
eq "a unit with a verdict-owed row and its holding reads verdict_owed" "true alpha" \
    "$(facts | jq -r '.units[] | select(.unit == "Feature 2") | "\(.verdict_owed) \(.holding.worker)"')"
eq "  ... and one whose holding is gone too" "true null" \
    "$(facts | jq -r '.units[] | select(.unit == "Feature 5") | "\(.verdict_owed) \(.holding)"')"
eq "  ... no other unit does" "false false false" "$(facts | jq -r '[.units[] | select(.unit != "Feature 2" and .unit != "Feature 5") | .verdict_owed | tostring] | join(" ")')"
facts > "$T/owed-pick.json"
dc_unit_forms "$T/owed-pick.json" | grep -qx 'Feature 5' && bad "  ... and the dispatch path renders no brief for it" "$(dc_unit_forms "$T/owed-pick.json")" \
    || ok "  ... and the dispatch path renders no brief for it"

echo "== roadmap: a milestone a changes-needed verdict sent back =="
# A rework row (roadmap-status.sh --confirm of a changes-needed verdict)
# carries its text to the unit, which is offered like any other.
REWORK=$(jq -nc '[{item: "Feature 5", kind: "rework", who: "verdict 1001", next: "Evidence clauses not held: 2. Changes needed: name the skipped plugin", wakes: "0", updated: "2026-09-26T07:00Z"}]')
seed "$(printf '%s' "$REC" | jq -c --argjson w "$REWORK" '.work = $w')"; pr 21 OPEN true; pr 23 OPEN false
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'In progress' 'Not started' 'In progress')"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; eq "the facts are read with a rework row" 0 $?
eq "the unit carries its rework text, not verdict_owed, no holding, not done" \
    "Evidence clauses not held: 2. Changes needed: name the skipped plugin|false|null|false" \
    "$(facts | jq -r '.units[] | select(.unit == "Feature 5") | "\(.rework)|\(.verdict_owed)|\(.holding)|\(.done)"')"
eq "  ... no other unit carries one" "null null null null" "$(facts | jq -r '[.units[] | select(.unit != "Feature 5") | .rework | tostring] | join(" ")')"
facts > "$T/rework-pick.json"
dc_unit_forms "$T/rework-pick.json" | grep -qx 'Feature 5' && ok "  ... and the dispatch path can brief it" || bad "  ... and the dispatch path can brief it" "$(dc_unit_forms "$T/rework-pick.json")"

echo "== roadmap: pauses =="
pause_row() { # pause_row <id> <kind> <on> <until>
    jq -nc --arg s "$1" --arg k "$2" --arg o "$3" --arg u "$4" \
        '{standing: $s, kind: $k, on: $o, until: $u, what: "x", owner: "the human", relayed_by: "", set: "2026-10-01T19:37Z"}'
}
seed "$(printf '%s' "$REC" | jq -c --argjson a "$(pause_row s1 pause "Feature 2" lifted)" '.standing = [$a]')"; pr 21 OPEN true; pr 23 OPEN false
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' 'Not started')"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; eq "the facts are read with a pause standing" 0 $?
eq "a unit's pause marks that unit and the holding covering it, and nothing else" "s1 s1 null null" \
    "$(facts | jq -r '[(.units[] | select(.unit == "Feature 2") | .paused), (.holdings[] | select(.worker == "alpha") | .paused), (.units[] | select(.unit == "Feature 4") | .paused), (.holdings[] | select(.worker == "beta") | .paused)] | map(tostring) | join(" ")')"
eq "  ... the facts list it in force, and the whole coordinator isn't paused" "s1 in-force null" "$(facts | jq -r '"\(.pauses[0].standing) \(.pauses[0].state) \(.paused_all)"')"
seed "$(printf '%s' "$REC" | jq -c --argjson a "$(pause_row s1 pause all "time 2099-01-01T00:00Z")" --argjson g "$(pause_row s2 go-ahead "Feature 4" "")" '.standing = [$a, $g]')"; pr 21 OPEN true; pr 23 OPEN false
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' 'Not started')"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "an all pause holds the coordinator and every unit but the one a go-ahead names" "s1 s1 null s2" \
    "$(facts | jq -r '[.paused_all, (.units[] | select(.unit == "Feature 3") | .paused), (.units[] | select(.unit == "Feature 4") | .paused), .go_aheads[0].standing] | map(tostring) | join(" ")')"
seed "$(printf '%s' "$REC" | jq -c --argjson a "$(pause_row s1 pause all "time 2000-01-01T00:00Z")" '.standing = [$a]')"; pr 21 OPEN true; pr 23 OPEN false
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' 'Not started')"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "a pause whose minute has passed is met and holds nothing" "met null null" \
    "$(facts | jq -r '[.pauses[0].state, .paused_all, (.units[] | select(.unit == "Feature 3") | .paused)] | map(tostring) | join(" ")')"

echo "== roadmap: scope-complete =="
RM=(--scope roadmap --name plugin-system --repo "$REPO" --no-seal)
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done Done. Dropped Done Dropped)"
OUT=$(RS_SESSION="$S" bash "$PF" "${RM[@]}" 2>"$T/err"); eq "every feature Done or Dropped is scope-complete" scope-complete "$OUT"
tok_shape "scope-complete is in koto's capture alphabet" "$OUT"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done Done Dropped Done 'Done (mostly)')"
eq "a Status opening Done and a note reads done" scope-complete "$(RS_SESSION="$S" bash "$PF" "${RM[@]}" 2>/dev/null)"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done Done Dropped Done Doneness)"
eq "one feature not quite Done is pick" pick "$(RS_SESSION="$S" bash "$PF" "${RM[@]}" 2>/dev/null)"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(printf '# ROADMAP\n\n## Features\n\nTBD.\n')"
eq "a roadmap with no features is not complete" pick "$(RS_SESSION="$S" bash "$PF" "${RM[@]}" 2>/dev/null)"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(printf '## Features\n\n### ED1: Loader\n**Status:** Done\n\n### ED2: Registry\n**Dependencies:** F1\n**Status:** Dropped\n')"
eq "the prefix heading form reads the same" scope-complete "$(RS_SESSION="$S" bash "$PF" "${RM[@]}" 2>/dev/null)"
db '.files["acme/widgets"] |= del(.["main:" + $p])' --arg p "$RP"
RS_SESSION="$S" bash "$PF" "${RM[@]}" 2>"$T/err" >/dev/null; eq "a roadmap missing from the default branch exits 2" 2 $?
grep -q "docs/roadmaps/done/ROADMAP-plugin-system.md" "$T/err" \
    && ok "the missing roadmap's diagnostic names its done/ path too" || bad "the missing roadmap's diagnostic names its done/ path too" "$(cat "$T/err")"
# The pull request that sets the roadmap Done may move it to docs/roadmaps/done/
# (shirabe#1512): the run still reads it there, and the scope completes.
RPD=docs/roadmaps/done/ROADMAP-plugin-system.md
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RPD" --arg t "$(roadmap Done Done Dropped Done Done)"
OUT=$(RS_SESSION="$S" bash "$PF" "${RM[@]}" 2>"$T/err"); eq "a roadmap moved to docs/roadmaps/done/ is read there and completes" scope-complete "$OUT"
grep -q "contents/$RPD?ref=main" "$GH_DB.calls" && ok "the moved roadmap is read at its done/ path" || bad "the moved roadmap is read at its done/ path" "$(calls)"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' Dropped Done Done)"
eq "the opening path, while it is there, wins over the done/ path" pick "$(RS_SESSION="$S" bash "$PF" "${RM[@]}" 2>/dev/null)"
db '.files["acme/widgets"] |= del(.["main:" + $p])' --arg p "$RPD"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done Done Done Done Done)"
db '.fail = [{match: "pr list --repo acme/widgets", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
RS_SESSION="$S" bash "$PF" "${RM[@]}" >/dev/null 2>&1; eq "a failed pull request list is no failed visit" 0 $?

echo "== roadmap: the GitHub refresh =="
# pr_on <n> <state> <branch> [jq object to merge]: a pull request from <branch>.
pr_on() {
    db '.prs += [{repo: "acme/widgets", number: $n, title: "w", body: "", state: $s, isDraft: false, isCrossRepository: false,
        baseRefName: "main", headRefName: $b, headRefOid: $h, author: "alice", editor: null} + ($x // {})]' \
        --argjson n "$1" --arg s "$2" --arg b "$3" --arg h "$SHA_HEAD" --argjson x "${4:-null}"
}
# rh <worker> <unit> <branch> <cell>: a work-on holding on <branch>.
rh() { holding "$1" "$(jq -nc --arg u "$2" --arg b "$3" --arg p "$4" '{unit: $u, entry_point: "work-on", branch: $b, pull_request: $p}')"; }
RF_HOLDINGS=$(jq -nc \
    --argjson a "$(rh lnk '#41' feat/lnk '')" \
    --argjson b "$(rh rep '#42' feat/rep "$(link 42)")" \
    --argjson c "$(rh mrg '#44' feat/mrg "$(link 44)")" \
    --argjson d "$(rh cls '#45' feat/cls "$(link 45)")" \
    --argjson e "$(rh cfl '#46' feat/cfl '')" \
    --argjson f "$(rh frk '#48' feat/frk '')" \
    --argjson g "$(rh own '#49' feat/own "$(link 49)")" \
    --argjson h "$(rh oth '#50' feat/own '')" \
    --argjson i "$(rh nob '#51' '' '')" \
    '[$a, $b, $c, $d, $e, $f, $g, $h, $i]')
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$RF_HOLDINGS" '.holdings = $h')"
pr_on 41 OPEN feat/lnk; pr_on 42 CLOSED feat/rep; pr_on 43 OPEN feat/rep; pr_on 44 MERGED feat/mrg
pr_on 45 CLOSED feat/cls; pr_on 46 OPEN feat/cfl; pr_on 47 OPEN feat/cfl
pr_on 48 OPEN feat/frk '{"isCrossRepository": true}'; pr_on 49 OPEN feat/own
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
only_live "$S"
reset_calls
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; eq "a visit with drift exits 0" 0 $?
stored() { bash "$HERE/state-holding.sh" --session "$S" --topic "$1" --read 2>/dev/null | jq -r ".$2"; }
entries() { bash "$HERE/state-entry.sh" --session "$S" --list 2>/dev/null | jq '[.[] | select(.kind == "entry")] | length'; }
hf() { facts | jq -c --arg w "$1" ".holdings[] | select(.worker == \$w) | $2"; }
eq "one list for the repository, a view for each linked pull request it leaves out" "1 3" \
    "$(grep -c 'pr list' "$GH_DB.calls") $(grep -c 'pr view' "$GH_DB.calls")"
grep -q 'pr list --repo acme/widgets --state open --limit 1000' "$GH_DB.calls" \
    && ok "  ... the list asks for every open pull request, a thousand at most" || bad "  ... the list asks for every open pull request, a thousand at most" "$(calls)"
eq "link: the one open pull request from the branch is written to the row" "$(link 41) $SHA_HEAD" "$(stored lnk pull_request) $(stored lnk pushed_head)"
eq "replace: a closed link gives way to the branch's one open pull request" "$(link 43)" "$(stored rep pull_request)"
eq "merged-outside: the cell stays, the unit routed off-path" "$(link 44) \"off-path\"" "$(stored mrg pull_request) $(hf mrg .route)"
eq "closed with no candidate: the cell stays, read CLOSED" "$(link 45) \"CLOSED\"" "$(stored cls pull_request) $(hf cls .pr_state)"
eq "conflict: two candidates, nothing written, both named" "'' [\"#46\",\"#47\"]" "'$(stored cfl pull_request)' $(hf cfl .conflict)"
eq "a fork's pull request from the same branch name is no candidate" "''" "'$(stored frk pull_request)'"
eq "a pull request another holding links is no candidate" "'' $(link 49)" "'$(stored oth pull_request)' $(stored own pull_request)"
eq "a holding with no branch is never read" '"" false null' "$(hf nob .pr_state) $(hf nob .stale) $(hf nob .route)"
eq "the facts carry the written cell and its state" "\"$(link 41)\" \"OPEN\" false" "$(hf lnk .pull_request) $(hf lnk .pr_state) $(hf lnk .stale)"
eq "an entry for each link, replace and merged-outside" 3 "$(entries)"
ENTRY_TEXTS=$(bash "$HERE/state-entry.sh" --session "$S" --list 2>/dev/null | jq -r '.[] | select(.kind == "entry") | .text')
grep -qF "Holding rep (unit #42): Pull request $(link 42) -> $(link 43)" <<<"$ENTRY_TEXTS" \
    && ok "  ... naming the unit, the field, the old and the new value" || bad "  ... naming the unit, the field, the old and the new value" "$(bash "$HERE/state-entry.sh" --session "$S" --list 2>&1)"
jq -e '.holdings | all(has("route") | not) and all(has("pr_state") | not)' "$KOTO_STORE/context/$S/coord/pick_slice.json" > /dev/null \
    && ok "the decider's slice leaves the refresh's fields out" || bad "the decider's slice leaves the refresh's fields out" "$(cat "$KOTO_STORE/context/$S/coord/pick_slice.json")"
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "a second visit writes no entry again" 3 "$(entries)"
eq "  ... and reads the written link as same" "\"$(link 43)\" \"OPEN\"" "$(hf rep .pull_request) $(hf rep .pr_state)"
eq "closed with its worker not read gone carries no route" "null" "$(hf cls .route)"
echo '[]' > "$T/rf-listing.json"
(cd "$WS" && NIWA_LISTING="$T/rf-listing.json" bash "$PF" --session "$S" >/dev/null 2>"$T/err")
eq "closed with its worker gone is routed off-path" '"gone" "off-path"' "$(hf cls .liveness) $(hf cls .route)"
eq "  ... and the visit closes and retires nothing" "9 $(link 45)" \
    "$(bash "$HERE/state-holding.sh" --session "$S" --list 2>/dev/null | jq length) $(stored cls pull_request)"
# deferral-check.sh counts active from the same refresh, listing and jobs.
PICK_ACTIVE=$(facts | jq -r '"\(.active) \(.parked)"')
log_to "$S" pick_facts pick
log_evidence "$S" pick '{"choice": "dispatch", "unit": "Feature 1"}'
log_to "$S" pick dispatch_check
(cd "$WS" && NIWA_LISTING="$T/rf-listing.json" bash "$HERE/deferral-check.sh" --session "$S" >/dev/null 2>"$T/err")
eq "deferral-check.sh reads the same active and parked counts" "$PICK_ACTIVE" \
    "$(jq -r '"\(.active) \(.parked)"' "$KOTO_STORE/context/$S/coord/dispatch_check.json" 2>/dev/null)"
# A read that fails, comes late or can't be trusted leaves the holdings stale:
# nothing written, the visit not failed.
db '.fail = [{match: "pr list --repo acme/widgets", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; eq "a failed list exits 0" 0 $?
eq "  ... and every holding it covers reads stale" "true true" "$(hf lnk .stale) $(hf mrg .stale)"
eq "  ... writing nothing" "3 $(link 41)" "$(entries) $(stored lnk pull_request)"
eq "  ... and routing nothing" "null" "$(hf mrg .route)"
db '.fail = [{match: "pr list --repo acme/widgets", rc: 0, stderr: ""}]'
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "a list that prints no array reads stale" "true" "$(hf lnk .stale)"
db '.fail = []'
GH_SLEEP_MATCH="pr list" GH_SLEEP_SECS=4 COORD_READ_DEADLINE=1 bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "a list past its deadline reads stale, the visit exits 0" "0 true" "$? $(hf lnk .stale)"
db '.prs += [range(1000) | {repo: "acme/widgets", number: (2000 + .), title: "w", body: "", state: "OPEN", isDraft: false,
    isCrossRepository: false, baseRefName: "main", headRefName: "other/\(.)", headRefOid: $h, author: "alice", editor: null}]' --arg h "$SHA_HEAD"
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "a list of a thousand may be cut short: stale" "true" "$(hf lnk .stale)"

echo "== roadmap: the open pull requests kept for wait-watch.sh --check (shirabe#3452) =="
# open_setup: a run with a holding in the host repository that has a branch and
# one in acme/gadgets that has none, so the refresh lists only the first; or a
# run with the holdings the filter $1 makes of those two.
open_setup() {
    seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(rh lnk '#41' feat/lnk "$(link 41)")" \
        --argjson b "$(rh blk '#90' '' '' | jq -c '.repo = "acme/gadgets"')" ".holdings = ([\$a, \$b] | ${1:-.})")"
    pr_on 41 OPEN feat/lnk; pr_on 42 CLOSED feat/rep; pr_on 90 OPEN feat/blk '{"repo": "acme/gadgets"}'
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    only_live "$S"
}
OPEN_KEY() { jq -cS . "$KOTO_STORE/context/$S/coord/open_prs.json" 2>/dev/null; }
at() { bash "$HERE/coord-log.sh" count --session "$S"; }
# visit: the verdict without its seal, the exit status, and the facts and the
# slice without the times and the counts that differ between two visits.
visit() {
    local v rc
    v=$(bash "$PF" --session "$S" 2>"$T/err"); rc=$?
    printf '%s %s %s %s' "$rc" "${v%% sealed:*}" "$(facts | jq -cS 'del(.read_at, .at, .now)')" \
        "$(jq -cS . "$KOTO_STORE/context/$S/coord/pick_slice.json")"
}
told() { grep -c 'coord/open_prs.json was not written\|open pull requests are not kept' "$T/err"; }
open_setup
reset_calls
AT=$(at)
SAME=$(visit)
case "$SAME" in 0*'"holdings"'*) ok "the visits below are compared by their facts" ;; *) bad "the visits below are compared by their facts" "$SAME" ;; esac
eq "a visit keeps the open numbers of the host and of a holding's repository, with where the log stood" \
    "{\"acme/gadgets\":{\"at\":$AT,\"open\":[90]},\"acme/widgets\":{\"at\":$AT,\"open\":[41]}}" "$(OPEN_KEY)"
# wait-watch.sh --check reads an entry by this text, so another field or order
# there would make its lists hide nothing.
grep -qF "\"acme/widgets\":{\"at\":$AT,\"open\":[41]}" "$KOTO_STORE/context/$S/coord/open_prs.json" \
    && ok "  ... in the text wait-watch.sh --check reads" || bad "  ... in the text wait-watch.sh --check reads" "$(cat "$KOTO_STORE/context/$S/coord/open_prs.json")"
eq "  ... with one list for each" "1 1" "$(grep -c 'pr list --repo acme/widgets ' "$GH_DB.calls") $(grep -c 'pr list --repo acme/gadgets ' "$GH_DB.calls")"
grep -q 'pr list --repo acme/gadgets ' <<<"$(tail -n 1 "$GH_DB.calls")" \
    && ok "  ... the one the refresh had no reason for after every other read" || bad "  ... the one the refresh had no reason for after every other read" "$(calls)"
eq "  ... and says nothing on stderr" 0 "$(told)"
[ "${SAME%% *}" = 0 ] && ok "  ... exiting 0" || bad "  ... exiting 0" "$SAME $(cat "$T/err")"
log_evidence "$S" wait '{"event": "progress", "unit": "blk", "report": "still at it"}'
db '.fail = [{match: "pr list --repo acme/gadgets", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]
    | (.prs[] | select(.number == 41)).state = "OPEN"'
eq "an extra list that fails changes neither the facts nor the verdict" "$SAME" "$(visit)"
eq "  ... and that repository keeps its earlier entry, the other's read again" \
    "{\"acme/gadgets\":{\"at\":$AT,\"open\":[90]},\"acme/widgets\":{\"at\":$(at),\"open\":[41]}}" "$(OPEN_KEY)"
[ "$(at)" -gt "$AT" ] && ok "  ... the log having grown in between" || bad "  ... the log having grown in between" "$AT $(at)"
db '.fail = []'
START=$(date +%s)
eq "nor does one past its deadline" "$SAME" "$(GH_SLEEP_MATCH="pr list --repo acme/gadgets" GH_SLEEP_SECS=30 COORD_READ_DEADLINE=2 visit)"
[ $(($(date +%s) - START)) -lt 25 ] && ok "  ... which the deadline stops" || bad "  ... which the deadline stops" "took $(($(date +%s) - START))s"
eq "  ... its repository keeping its earlier entry" "$AT" "$(OPEN_KEY | jq '."acme/gadgets".at')"
ADDS=$(grep -c "context add $S coord/open_prs.json" "$KOTO_STORE/calls")
visit > /dev/null; visit > /dev/null
eq "with the log and the lists as they were, a second visit doesn't write the key again" $((ADDS + 1)) \
    "$(grep -c "context add $S coord/open_prs.json" "$KOTO_STORE/calls")"
log_evidence "$S" wait '{"event": "progress", "unit": "blk", "report": "still at it"}'
eq "a key that can't be written changes neither" "$SAME" "$(KOTO_FAIL_ADD=coord/open_prs.json visit)"
eq "  ... and one line on stderr says so" 1 "$(told)"
for was in 'not json' '[1]' '"x"' ''; do
    printf '%s' "$was" | koto context add "$S" coord/open_prs.json
    eq "an earlier key holding '$was' stops nothing" "$SAME" "$(visit)"
    eq "  ... and is written anew" '["acme/gadgets","acme/widgets"]' "$(OPEN_KEY | jq -c keys)"
done
# Every list failed: nothing new is known, so the key stays as it was. The
# facts differ here, the refresh's own list being one of them.
WAS=$(OPEN_KEY)
db '.fail = [{match: "pr list", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; eq "with every list failed the visit exits 0" 0 $?
eq "  ... and the key stays as it was" "$WAS" "$(OPEN_KEY)"
db '.fail = []'
rm -f "$KOTO_STORE/context/$S/coord/open_prs.json"
bash "$PF" --session "$S" --no-seal >/dev/null 2>"$T/err"
eq "a visit that seals nothing keeps no lists" "" "$(OPEN_KEY)"
open_setup '[]'
reset_calls
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; RC=$?
eq "nor does one with no holding, which asks GitHub for none" "0 0 " "$RC $(grep -c 'pr list' "$GH_DB.calls") $(OPEN_KEY)"

echo "== roadmap: a drift cut at each write to the record and run again =="
. "$HERE/testdata/test_cut.sh"
drift_texts() { bash "$HERE/state-entry.sh" --session "$S" --list 2>/dev/null | jq -r '.[] | select(.kind == "entry") | .text'; }
DRIFT_ENTRY="Holding rep (unit #42): Pull request $(link 42) -> $(link 43); the linked pull request closed without a merge and this is the one open pull request from its branch feat/rep."
n=0
while :; do
    n=$((n + 1))
    seed "$(record_json roadmap plugin-system | jq -c --argjson h "[$(rh rep '#42' feat/rep "$(link 42)")]" '.holdings = $h')"
    pr_on 42 CLOSED feat/rep; pr_on 43 OPEN feat/rep
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    only_live "$S"
    CUT_NTH=$n cut_run after 'koto context add * record/*' bash "$PF" --session "$S"
    cut_hit || break
    bash "$PF" --session "$S" >/dev/null 2>"$T/err"; rc=$?
    eq "cut after record write $n and run again: the entry once, and the row" "0 $DRIFT_ENTRY $(link 43)" "$rc $(drift_texts) $(stored rep pull_request)"
done
[ "$n" -gt 2 ] && ok "the cuts covered the entry's and the row's writes" || bad "the cuts covered the entry's and the row's writes" "$((n - 1)) cut: $(cat "$T/cut/err")"
eq "a visit that isn't cut: the entry once, and the row" "0 $DRIFT_ENTRY $(link 43)" "$CUT_RC $(drift_texts) $(stored rep pull_request)"

# drift_setup: a fresh run whose holding's closed pull request has one successor.
drift_setup() {
    seed "$(record_json roadmap plugin-system | jq -c --argjson h "[$(rh rep '#42' feat/rep "$(link 42)")]" '.holdings = $h')"
    pr_on 42 CLOSED feat/rep; pr_on 43 OPEN feat/rep
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    only_live "$S"
}
echo "== roadmap: a drift whose row write keeps failing is told once =="
drift_setup
for n in 1 2 3; do
    KOTO_FAIL_ADD=record/holdings bash "$PF" --session "$S" >/dev/null 2>"$T/err"; rc=$?
    grep -q 'replace for rep was not written' "$T/err" && ok "visit $n: the row write fails" || bad "visit $n: the row write fails" "$(cat "$T/err")"
    eq "  ... one entry, the row as it was, the facts on the stored cell" "0 $DRIFT_ENTRY $(link 42) \"$(link 42)\"" \
        "$rc $(drift_texts) $(stored rep pull_request) $(hf rep .pull_request)"
done
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; rc=$?
eq "then the write succeeds: the row is written and there is still one entry" "0 $DRIFT_ENTRY $(link 43)" "$rc $(drift_texts) $(stored rep pull_request)"

# Entries that can't be read: whether it was told isn't known, so nothing is.
drift_setup
printf 'not json' | koto context add "$S" record/entries/000001
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; rc=$?
eq "entries that can't be read: neither the entry nor the row is written" "0 [\"record/entries/000001\"] $(link 42)" \
    "$rc $(koto context list "$S" --prefix record/entries/ | jq -c .) $(stored rep pull_request)"
grep -q 'the replace for rep waits for the next visit' "$T/err" && ok "  ... and stderr says so" || bad "  ... and stderr says so" "$(cat "$T/err")"
koto context remove "$S" record/entries/000001
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; rc=$?
eq "  ... and the next visit that can read them writes both" "0 $DRIFT_ENTRY $(link 43)" "$rc $(drift_texts) $(stored rep pull_request)"

echo "== roadmap: a merged-outside holding already told (shirabe#3007) =="
# Its entry is written once, and coord/merged_told.json keeps the visits after
# from reading the entries to know it. told_run <entries before>: a fresh run
# with Feature 2's pull request merged outside, on a record of so many entries.
MT_HOLDINGS=$(jq -nc --argjson a "$(rh mout 'Feature 2' feat/mout "$(link 61)")" '[$a]')
MT_ENTRY="Holding mout (unit Feature 2): Pull request $(link 61) merged on GitHub outside the run; the cell is unchanged and the unit goes to the off-path exit."
MT_KEY() { cat "$KOTO_STORE/context/$S/coord/merged_told.json" 2>/dev/null; }
MT_TOLD=$(jq -nc --arg p "$(link 61)" '[{unit: "Feature 2", pull_request: $p}]')
mt_entry() { # mt_entry <n> <text>: entry n of $S, as state-entry.sh stores it
    jq -nc --argjson n "$1" --arg t "$2" '{n: $n, stamp: "2026-09-26T08:00Z", kind: "entry", text: $t}' \
        | koto context add "$S" "record/entries/$(printf %06d "$1")"
}
told_run() {
    local i
    seed "$(record_json roadmap plugin-system | jq -c --argjson h "${2:-$MT_HOLDINGS}" '.holdings = $h')"
    pr_on 61 MERGED feat/mout; pr_on 62 MERGED feat/mout2
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    only_live "$S"
    i=0
    # Written straight to the store, a process for each being slow at 325.
    mkdir -p "$KOTO_STORE/context/$S/record/entries"
    while [ "$i" -lt "$1" ]; do
        i=$((i + 1))
        printf '{"n":%d,"stamp":"2026-09-26T08:00Z","kind":"entry","text":"Note %d."}' "$i" "$i" \
            > "$KOTO_STORE/context/$S/record/entries/$(printf %06d "$i")"
    done
}
# visit [args...]: one visit of $S; its koto calls go to $T/mt.calls.
visit() {
    : > "$KOTO_STORE/calls"
    OUT=$(bash "$PF" --session "$S" "$@" 2>"$T/err"); RC=$?
    cp "$KOTO_STORE/calls" "$T/mt.calls"
}
told() { entries_like "merged on GitHub outside the run"; }
entries_like() { bash "$HERE/state-entry.sh" --session "$S" --list 2>/dev/null | jq --arg x "$1" '[.[] | select(.text | contains($x))] | length'; }
entry_reads() { grep -c "^context get $S record/entries/" "$T/mt.calls"; }
entry_lists() { grep -c '^context list .*record/entries/' "$T/mt.calls"; }
adds() { sed -n "s|^context add $S \([^ ]*\).*|\1|p" "$T/mt.calls" | tr '\n' ' ' | sed 's/ $//'; }
told_run 325
visit
eq "told: the first visit writes the entry, then the key that points at it" "0 1 $MT_TOLD" "$RC $(told) $(MT_KEY)"
eq "  ... in that order, before the facts" "record/entries/000326 coord/merged_told.json coord/pick_slice.json coord/open_prs.json coord/pick.json" "$(adds)"
UNCUT=$(facts | jq -cS .)
visit
eq "told: the next visit reads and lists no entry" "0 0 0" "$RC $(entry_reads) $(entry_lists)"
eq "  ... writes only the facts, the slice being as it was" "coord/pick.json" "$(adds)"
eq "  ... and tells the merge no second time" 1 "$(told)"
eq "  ... with the unit still routed off-path" '"off-path"' "$(hf mout .route)"

# no_second <label>: the visit after a cut one is as an uncut one: the unit is
# still held, so nothing offers it again, and a dispatch of it is refused.
no_second() {
    eq "$1: the merge is told once, and the key holds it" "1 $MT_TOLD" "$(told) $(MT_KEY)"
    eq "$1: the facts are an uncut visit's, the unit still held" "$UNCUT mout" \
        "$(facts | jq -cS .) $(facts | jq -r '.units[] | select(.unit == "Feature 2") | .holding.worker? // .holding')"
    eq "$1: the run holds the unit once" 1 "$(bash "$HERE/state-holding.sh" --session "$S" --list 2>/dev/null | jq '[.[] | select(.unit == "Feature 2")] | length')"
    log_to "$S" pick_facts pick
    log_evidence "$S" pick '{"choice": "dispatch", "unit": "mout"}'
    log_to "$S" pick dispatch_check
    bash "$HERE/deferral-check.sh" --session "$S" > "$T/dc.out" 2>/dev/null
    eq "$1: a second dispatch of it is refused" "duplicate-topic mout" "$(sed 's/ sealed:.*//' "$T/dc.out")"
}
# stopped <before|after> <key>: a visit killed as it writes that key, just
# before the write or just after it, as koto's limit or a lost host stops one.
STUB=$(command -v koto)
cat > "$T/stop-koto" <<STOP
#!/usr/bin/env bash
if [ "\${1:-} \${2:-} \${4:-}" = "context add \$STOP_KEY" ]; then
    [ "\$STOP_WHEN" = before ] || "$STUB" "\$@"
    kill -9 "\$(cat "$T/visit.pid")"
    exit 1
fi
exec "$STUB" "\$@"
STOP
chmod +x "$T/stop-koto"
stopped() {
    { (export STOP_WHEN=$1 STOP_KEY=$2 KOTO_BIN="$T/stop-koto"
       exec bash -c 'echo $$ > "$1"; exec bash "$2" --session "$3"' - "$T/visit.pid" "$PF" "$S") > "$T/cut.out"; } 2>/dev/null
    eq "stopped $1 $2: the visit was killed with no verdict" "137 " "$? $(cat "$T/cut.out")"
}
# cut <when> <key> <entries told> <key's content>: that visit, what it left,
# and the visit after it.
cut() {
    told_run 3
    stopped "$1" "$2"
    eq "stopped $1 $2: what it leaves" "$3 $4" "$(told) $(MT_KEY)"
    visit
    no_second "after a stop $1 $2"
}
cut before record/entries/000004 0 ""
cut after record/entries/000004 1 ""
cut before coord/merged_told.json 1 ""
cut after coord/merged_told.json 1 "$MT_TOLD"
told_run 3
KOTO_FAIL_ADD=record/entries/000004 visit
eq "an entry that can't be written gets no key, and the visit goes on" "0 0 " "$RC $(told) $(MT_KEY)"
KOTO_FAIL_ADD=coord/merged_told.json visit
eq "a key that can't be written leaves the entry alone, and the visit goes on" "0 1 " "$RC $(told) $(MT_KEY)"
visit
[ "$(entry_reads)" -gt 0 ] && ok "  ... and the next visit reads the entries again" || bad "  ... and the next visit reads the entries again" "$(cat "$T/mt.calls")"
no_second "after a key that couldn't be written"
told_run 3
KOTO_FAIL_ADD=coord/pick.json visit
eq "cut after both, before the facts: the run fails with no verdict" "2 " "$RC $OUT"
visit
eq "  ... and the next writes only what was left" "coord/pick.json" "$(adds)"
no_second "cut after both"

# A key that can't be used sends the visit to the entries, and is put right.
for bad_key in '{' '{}' '[1]' ''; do
    told_run 3; visit
    printf '%s' "$bad_key" > "$KOTO_STORE/context/$S/coord/merged_told.json"
    visit
    eq "a key reading [$bad_key]: the entries answer, and the key is mended" "0 1 $MT_TOLD" "$RC $(told) $(MT_KEY)"
done
# A record from before the key, its entry written for the unit's earlier worker.
told_run 3; mt_entry 4 "${MT_ENTRY/Holding mout /Holding earlier }"
visit
eq "an entry from before the key gets no second one" "1 $MT_TOLD" "$(told) $(MT_KEY)"
# Entries that can't be read: whether it was told isn't known, so nothing is.
told_run 3; printf 'not json' > "$KOTO_STORE/context/$S/record/entries/000002"
visit
eq "entries that can't be read: neither an entry nor its key is written" "0 coord/pick_slice.json coord/open_prs.json coord/pick.json" "$RC $(adds)"
grep -q 'entries could not be listed' "$T/err" && ok "  ... and stderr says so" || bad "  ... and stderr says so" "$(cat "$T/err")"
# Two units: a pair is one unit's and one pull request's.
told_run 3 "$(jq -nc --argjson a "$(rh mout 'Feature 2' feat/mout "$(link 61)")" --argjson b "$(rh mout2 'Feature 4' feat/mout2 "$(link 62)")" '[$a, $b]')"
printf '%s' "$MT_TOLD" | koto context add "$S" coord/merged_told.json
mt_entry 4 "$MT_ENTRY"
visit
eq "a second unit's merge is told beside one the key holds" "2 1 2" "$(told) $(entries_like "(unit Feature 4)") $(MT_KEY | jq length)"
visit
eq "  ... and then neither costs a read of the entries" "0 0" "$(entry_reads) $(entry_lists)"

echo "== roadmap: the first visit after a merge outside the run, on a long record (shirabe#3587) =="
# The entry that tells of a merge is never older than the merge, so the visit
# reads what was written since, less an hour, however long the record is.
# long_run <n> [holdings]: told_run on n entries the log shows are months
# older than the pull requests, all created at 07:00.
long_run() {
    told_run 0 "${2:-$MT_HOLDINGS}"
    db '.prs |= map(.createdAt = "2026-09-26T07:00:00Z" | if .state == "MERGED" then .mergedAt = "2026-09-26T07:30:00Z" else . end)'
    old_entries "$S" "$1"
}
for n in 12 48; do
    long_run "$n"
    visit
    eq "on $n older entries: the merge is told" "0 1 $MT_TOLD" "$RC $(told) $(MT_KEY)"
    entry_reads > "$T/visit-reads-$n"
done
a=$(cat "$T/visit-reads-12") b=$(cat "$T/visit-reads-48")
[ "$a" = "$b" ] && ok "the visit reads as many entries of 48 as of 12" \
    || bad "the visit reads as many entries of 48 as of 12" "$a of 12, $b of 48: its time grows with the number of entries"
# Merged at 07:30: of the day's entries, only those of the hour before are read.
long_run 12
entry_at "$S" 13 2026-09-26T06:20:00; entry_at "$S" 14 2026-09-26T06:40:00
visit
eq "of two entries 70 and 50 minutes older than the merge, the visit reads the second" "0 1 14" \
    "$RC $(told) $(sed -n "s|^context get $S record/entries/0*||p" "$T/mt.calls" | grep -x '1[34]' | sort -u | tr '\n' ' ' | sed 's/ $//')"

# A merge GitHub gives no time for: nothing says how far back its entry may be,
# so every entry is read, and one that already tells of it isn't doubled.
long_run 12
db '.prs |= map(del(.mergedAt))'
mt_entry 13 "$MT_ENTRY"; log_ev "$S" context_added '{"key":"record/entries/000013"}' 2026-01-01T00:00:00.000Z
visit
eq "a merge with no time: every entry is read, and the one there isn't written again" "0 13 1 $MT_TOLD" \
    "$RC $(sed -n "s|^context get $S record/entries/||p" "$T/mt.calls" | sort -u | grep -c .) $(told) $(MT_KEY)"

# A link or a replacement is bounded by the creation of the pull request it
# names, which the open list alone gives.
# drift_run <link|replace> <n>: a long run whose one holding drifts that way.
drift_run() {
    case "$1" in
        link) long_run "$2" "$(jq -nc --argjson a "$(rh lnk 'Feature 2' feat/lnk '')" '[$a]')" ;;
        replace) long_run "$2" "$(jq -nc --argjson a "$(rh lnk 'Feature 2' feat/lnk "$(link 42)")" '[$a]')" ;;
    esac
    pr_on 42 CLOSED feat/lnk
    pr_on 41 OPEN feat/lnk '{"createdAt": "2026-09-26T07:00:00Z"}'
}
# read_of <first> <last>: how many of those entries the visit read.
read_of() { sed -n "s|^context get $S record/entries/0*||p" "$T/mt.calls" | sort -un | awk -v a="$1" -v b="$2" '$1 >= a && $1 <= b' | grep -c .; }
row_cell() { bash "$HERE/state-holding.sh" --session "$S" --topic lnk --read 2>/dev/null | jq -r .pull_request; }
for kind in link replace; do
    for n in 12 48; do
        drift_run "$kind" "$n"
        visit
        eq "$kind: on $n older entries the row and one entry are written, and none of the $n is read" "0 $(link 41) 1 0" \
            "$RC $(row_cell) $(entries_like "-> $(link 41); ") $(read_of 1 "$n")"
    done
    DRIFT_TEXT=$(bash "$HERE/state-entry.sh" --session "$S" --list 2>/dev/null | jq -r '.[] | select(.text | startswith("Holding lnk ")) | .text')
    # A visit cut after its entry and before its row: the next finds the entry.
    drift_run "$kind" 12
    entry_at "$S" 13 2026-09-26T05:50:00
    mt_entry 14 "$DRIFT_TEXT"; log_ev "$S" context_added '{"key":"record/entries/000014"}' 2026-09-26T07:05:00.000Z
    visit
    eq "$kind: the entry an earlier visit left is found, not repeated, and one 70 minutes older than the pull request isn't read" \
        "0 $(link 41) 1 0 1" "$RC $(row_cell) $(entries_like "-> $(link 41); ") $(read_of 1 13) $(read_of 14 14)"
    # With no creation time every entry is read.
    drift_run "$kind" 12
    db '.prs |= map(del(.createdAt))'
    visit
    eq "$kind: a pull request with no creation time: every entry is read" "0 $(link 41) 12" "$RC $(row_cell) $(read_of 1 12)"
done

echo "== roadmap: runs that ended badly (shirabe#3041) =="
# bad_pick [stderr]: a background run of the state that ended badly, as koto logs it.
bad_pick() { log_ev "$S" default_action_executed "$(jq -nc --arg e "${1-pick-facts: reading pull-requests-and-workers}" '{state: "pick_facts", exit_code: -1, stderr: $e, stdout: ""}')"; }
told_run 3
bad_pick; bad_pick
visit --give-up
eq "after two bad runs the third still reads" "0 pick" "$RC ${OUT% sealed:*}"
bad_pick
: > "$GH_DB.calls"
visit --give-up
eq "after three the next says the pick is unread, and where the last one stopped" "0 pick-unread 3 pull-requests-and-workers" "$RC ${OUT% sealed:*}"
tok_shape "  ... in koto's capture alphabet" "$OUT"
eq "  ... writing no key and asking GitHub nothing" " 0" "$(adds) $(wc -l < "$GH_DB.calls" | tr -d ' ')"
bash "$HERE/coord-verdict.sh" --session "$S" --state pick_facts --capture "$OUT" >/dev/null 2>&1
eq "  ... and it routes on its own code" 35 $?
visit
eq "without --give-up, as an older template runs it, every run reads" "0 pick" "$RC ${OUT% sealed:*}"
bad_pick "background run r3 was lost"
visit --give-up
eq "a last run that named no part reads unnamed" "0 pick-unread 4 unnamed" "$RC ${OUT% sealed:*}"
log_to "$S" pick_facts pick_unread; log_to "$S" pick_unread wait; log_to "$S" wait resume_read; log_to "$S" resume_read pick_facts
visit --give-up
eq "a later visit counts from none and reads again" "0 pick" "$RC ${OUT% sealed:*}"
log_ev "$S" default_action_executed '"not an object"'
visit --give-up
eq "a count that can't be read is taken as spent" "0 pick-unread uncounted unnamed" "$RC ${OUT% sealed:*}"
told_run 3
eq "hold: with no background run in this visit it returns at once" "0 no background run in this visit: tick" \
    "$(bash "$PF" --hold --session "$S" 2>/dev/null > "$T/hold"; echo "$? $(cat "$T/hold")")"
bash "$PF" --hold >/dev/null 2>&1; eq "hold: without a session it is usage" 64 $?
bash "$PF" --hold --session "$S" --at-most soon >/dev/null 2>&1; eq "hold: with a bound that is no number too" 64 $?

echo "== discipline =="
# dseed [end]: the labelled issues, and the rotation's record and window,
# 2026-09-22 to END (2026-09-29 by default), in its record/rotation.
dseed() {
    db_init
    db '.issues += [{repo: "acme/widgets", number: 5, title: "flaky lint", body: "", state: "open", labels: ["ci-health"], author: "a"},
                    {repo: "acme/widgets", number: 3, title: "slow cache", body: "", state: "open", labels: ["ci-health", "perf"], author: "a"},
                    {repo: "acme/widgets", number: 9, title: "unrelated", body: "", state: "open", labels: ["docs"], author: "a"},
                    {repo: "acme/widgets", number: 4, title: "done already", body: "", state: "closed", labels: ["ci-health"], author: "a"}]'
    SEED=$(record_json discipline ci-health | jq -c --argjson h "$(holding alpha '{"unit": "#5", "pull_request": ""}')" '.holdings = [$h]')
    ROT=$(jq -nc --arg e "${1:-2026-09-29}" '{start: "2026-09-22", end: $e, host_repo: "acme/widgets"}')
}
dseed
session "$(discipline_vars ci-health | jq -c '.CAP = "4" | .PARKED_BOUND = "2"')" discipline-ci-health
reset_calls
OUT=$(bash "$PF" --session "$S" --today 2026-09-29 2>"$T/err")
eq "on record/rotation's end date the rotation goes on" pick "${OUT% sealed:*}"
eq "units are the open labelled issues in number order" "#3 #5" "$(facts | jq -r '[.units[].unit] | join(" ")')"
eq "the issue a holding covers carries it" "null alpha" "$(facts | jq -r '[.units[] | .holding.worker // "null"] | join(" ")')"
eq "the session's CAP and PARKED_BOUND" "4 2" "$(facts | jq -r '"\(.cap) \(.parked_bound)"')"
grep -q '^issue list --repo acme/widgets --state open --label ci-health --json number,title --limit 200$' "$GH_DB.calls" \
    && ok "issues are listed by label, never searched" || bad "issues are listed by label, never searched" "$(calls)"
eq "no record pull request or issue is read" 0 "$(grep -cE '^(pr|issue) view' "$GH_DB.calls")"
eq "a discipline unit has no claim fields and no claim read runs" "true 0" \
    "$(facts | jq -r '[all(.units[]; has("claim") | not)] | .[0]') $(grep -c 'query pickClaims(' "$GH_DB.calls")"
OUT=$(RS_SESSION="$S" bash "$PF" --scope discipline --name ci-health --repo "$REPO" --today 2026-09-30 --no-seal 2>"$T/err")
eq "after the end date it is rotation-over" rotation-over "$OUT"
tok_shape "rotation-over is in koto's capture alphabet" "$OUT"
printf '"Lint is flaky."' | koto context add "$S" record/reasoning
eq "with the rotation's reasoning written it is rotation-over before the end date" rotation-over \
    "$(RS_SESSION="$S" bash "$PF" --scope discipline --name ci-health --repo "$REPO" --today 2026-09-25 --no-seal 2>/dev/null)"
rm -f "$KOTO_STORE/context/$S/record/rotation"
RS_SESSION="$S" bash "$PF" --scope discipline --name ci-health --repo "$REPO" --no-seal >/dev/null 2>&1; eq "a session with no record/rotation exits 2" 2 $?
# The predecessor's unsettled decision: carried when the rotation opened, so
# no carry is owed here.
PRED=coordinate-discipline-ci-health-20260919T080000Z
seed_session "$PRED" "$(record_json discipline ci-health | jq -c --argjson e "[$(dentry 5 escalated "$ESC")]" '.decisions = {next: 9, entries: $e}')"
dseed
ROT=$(printf '%s' "$ROT" | jq -c --arg p "$PRED" '.predecessor = $p')
session "$(discipline_vars ci-health)" discipline-ci-health
OUT=$(bash "$PF" --session "$S" --today 2026-09-29 2>"$T/err")
eq "a predecessor's unsettled decision owes no carry" "pick" "${OUT% sealed:*}"

echo "== roadmap/v3: the same facts as v2, the record under Feature N =="
# rmv <schema> <statuses...>: roadmap()'s text with that schema, and on v3
# its items under `## Milestones` headed `### Milestone N:`; the Dependencies
# prose (`Feature 1`, `Features 1 and 2`, `Feature 4`) is left as it is.
rmv() {
    local sch=$1; shift
    roadmap "$@" | awk -v s="$sch" 'NR == 1 { print; print "schema: " s; next } { print }' \
        | if [ "$sch" = roadmap/v3 ]; then sed -e 's/^## Features$/## Milestones/' -e 's/^### Feature \([0-9]\)/### Milestone \1/'; else cat; fi
}
RS4='{"action":"roadmap-status","target":"Feature 4 [#30](https://github.com/acme/widgets/pull/30)","verified_head":"","attempted":"2026-09-26T09:00Z","how_to_confirm":"the roadmap on main reads Feature 4 Done"}'
ROWS=$(jq -nc '[{item: "Feature 5", kind: "verdict-owed", who: "none", next: "verdict owed since 2026-09-26", wakes: "0", updated: "2026-09-26T07:00Z"},
    {item: "Feature 1", kind: "follow-up", who: "acme/widgets#41", next: "/shirabe:execute docs/plans/PLAN-loader.md", wakes: "0", updated: "2026-09-26T07:00Z"}]')
for v in v2 v3; do
    seed "$(printf '%s' "$REC" | jq -c --argjson r "$RS4" --argjson w "$ROWS" '.side_effects = [$r] | .work = $w')"; pr 21 OPEN true; pr 23 OPEN false
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(rmv roadmap/$v Done 'In progress' 'Not started' 'Not started' 'In progress')"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    OUT=$(bash "$PF" --session "$S" 2>"$T/err"); eq "$v: the facts are read" "0 pick" "$? ${OUT% sealed:*}"
    facts > "$T/parity-$v.json"
done
eq "v3 units are the Milestone N headings, in order" "Milestone 1,Milestone 2,Milestone 3,Milestone 4,Milestone 5" "$(jq -r '[.units[].unit] | join(",")' "$T/parity-v3.json")"
eq "v2 and v3 give the same facts, a unit read Milestone N for Feature N" \
    "$(jq -c '.units' "$T/parity-v2.json")" "$(jq -c '.units | map(.unit |= sub("^Milestone "; "Feature "))' "$T/parity-v3.json")"
# unpaired names units by tag, so v3's reads Milestone N for Feature N too.
eq "  ... and the same holdings, counts and decisions" "$(jq -c 'del(.units)' "$T/parity-v2.json")" "$(jq -c 'del(.units) | .unpaired |= map(sub("^Milestone "; "Feature "))' "$T/parity-v3.json")"
eq "v3: Feature 1 in prose blocks Milestone 2 on Milestone 1; Features 1 and 2 block Milestone 3 on Milestone 2" "false [] true|true [2] false" \
    "$(jq -r '[.units[1], .units[2]] | map("\(.blocked) \(.blocked_by | tojson) \(.blocker_landed)") | join("|")' "$T/parity-v3.json")"
eq "v3: holdings naming Feature 2, Feature 4 and Feature 3: Sandbox cover Milestones 2, 4 and 3" "alpha beta gamma" \
    "$(jq -r '[.units[1].holding.worker, .units[3].holding.worker, .units[2].holding.worker] | join(" ")' "$T/parity-v3.json")"
eq "v3: the landed row for Feature 4 marks Milestone 4 landed" "[#30](https://github.com/acme/widgets/pull/30)" "$(jq -r '.units[3].landed' "$T/parity-v3.json")"
eq "v3: the verdict-owed row for Feature 5 and the follow-up row for Feature 1 mark Milestones 5 and 1" "true acme/widgets#41" \
    "$(jq -r '"\(.units[4].verdict_owed) \(.units[0].follow_up.after)"' "$T/parity-v3.json")"
# covered_in <schema> <unit-cell>: the unit pick reads one holding as covering, or none.
covered_in() {
    seed "$(record_json roadmap plugin-system | jq -c --argjson h "$(holding solo "$(jq -nc --arg u "$2" '{unit: $u, pull_request: ""}')")" '.holdings = [$h]')"
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(rmv "$1" Done 'In progress' 'Not started' 'Not started' Dropped)"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    bash "$PF" --session "$S" > /dev/null 2>&1
    facts | jq -r '[.units[] | select(.holding.worker == "solo") | .unit][0] // "none"'
}
eq "v2: a holding naming Milestone 2 covers Feature 2" "Feature 2" "$(covered_in roadmap/v2 "Milestone 2")"
eq "v2: one naming Milestone 3: Sandbox covers Feature 3" "Feature 3" "$(covered_in roadmap/v2 "Milestone 3: Sandbox")"
eq "v3: one naming Feature 3: Registry, another title, covers nothing" none "$(covered_in roadmap/v3 "Feature 3: Registry")"
eq "v3: one naming Feature 03 covers nothing" none "$(covered_in roadmap/v3 "Feature 03")"
eq "v3: one naming feature 2 covers nothing" none "$(covered_in roadmap/v3 "feature 2")"
eq "v3: one naming #2, an issue, covers nothing" none "$(covered_in roadmap/v3 "#2")"
# paused_in <schema> <standing-rows-json>: the facts with those Standing rows
# over the fixture's holdings, on a roadmap of that schema.
paused_in() {
    seed "$(printf '%s' "$REC" | jq -c --argjson s "$2" '.standing = $s')"; pr 21 OPEN true; pr 23 OPEN false
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(rmv "$1" Done 'In progress' 'Not started' 'Not started' 'Not started')"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    bash "$PF" --session "$S" > /dev/null 2>&1
}
paused_in roadmap/v3 "[$(pause_row s1 pause "Feature 3" lifted)]"
eq "v3: a pause written on Feature 3 holds Milestone 3, and not Milestones 2 or 4" "s1 null null" \
    "$(facts | jq -r '. as $f | ["Milestone 3", "Milestone 2", "Milestone 4"] | map(. as $u | $f.units[] | select(.unit == $u) | .paused | tostring) | join(" ")')"
eq "  ... nor the holdings under Feature 2 and Feature 4" "null null" \
    "$(facts | jq -r '[.holdings[] | select(.worker == "alpha" or .worker == "beta") | .paused] | map(tostring) | join(" ")')"
paused_in roadmap/v3 "[$(pause_row s1 pause all "time 2099-01-01T00:00Z"), $(pause_row s2 go-ahead "Feature 4" "")]"
eq "v3: a go-ahead written on Feature 4 lets Milestone 4 through an all pause; Milestone 3 stays held" "null s1" \
    "$(facts | jq -r '[(.units[] | select(.unit == "Milestone 4") | .paused), (.units[] | select(.unit == "Milestone 3") | .paused)] | map(tostring) | join(" ")')"
paused_in roadmap/v2 "[$(pause_row s1 pause "Milestone 2" lifted)]"
eq "v2: a pause on Milestone 2 holds Feature 2 and the holding under it" "s1 s1" \
    "$(facts | jq -r '[(.units[] | select(.unit == "Feature 2") | .paused), (.holdings[] | select(.worker == "alpha") | .paused)] | map(tostring) | join(" ")')"

echo "== the dispatch path's unit forms are the ones pick reads =="
# dispatch-common.sh dc_unit_forms lists, from coord/pick.json, the Unit cells
# the dispatch path accepts for a brief. Each must be one this script reads as
# covering its unit, or the two rules have drifted and a holding can go
# invisible to pick (#493). The converse isn't required: this script also
# reads a unit's Feature/Milestone twin (above), which dispatch never offers
# for a new holding.
. "$HERE/dispatch-common.sh"
covered_by() { # covered_by <scope> <unit-cell>: the unit pick reads the one holding as covering, or none
    if [ "$1" = roadmap ]; then
        seed "$(record_json roadmap plugin-system | jq -c --argjson h "$(holding solo "$(jq -nc --arg u "$2" '{unit: $u, pull_request: ""}')")" '.holdings = [$h]')"
        db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
        session "$(roadmap_vars plugin-system)" roadmap-plugin-system
        bash "$PF" --session "$S" > /dev/null 2>&1
    else
        dseed
        SEED=$(record_json discipline ci-health | jq -c --argjson h "$(holding solo "$(jq -nc --arg u "$2" '{unit: $u, pull_request: ""}')")" '.holdings = [$h]')
        session "$(discipline_vars ci-health)" discipline-ci-health
        bash "$PF" --session "$S" --today 2026-09-29 > /dev/null 2>&1
    fi
    facts | jq -r '[.units[] | select(.holding.worker == "solo") | .unit][0] // "none"'
}
for scope in roadmap discipline; do
    covered_by "$scope" "nothing" > /dev/null
    facts > "$T/forms-pick.json"
    [ "$scope" = discipline ] && eq "discipline: pick.json records the host" acme/widgets "$(jq -r '.host' "$T/forms-pick.json")"
    dc_unit_forms "$T/forms-pick.json" > "$T/forms"
    [ -s "$T/forms" ] && ok "$scope: the dispatch path lists forms" || bad "$scope: the dispatch path lists forms"
    while IFS= read -r form; do
        got=$(covered_by "$scope" "$form")
        [ "$got" != none ] && ok "$scope: pick reads [$form] as covering $got" || bad "$scope: pick reads [$form] as covering a unit"
    done < "$T/forms"
done
eq "roadmap: the old template example covers nothing" none "$(covered_by roadmap "Feature 2 of ROADMAP-plugin-system")"
eq "discipline: another repository's #n covers nothing" none "$(covered_by discipline "acme/gadgets#5")"

echo "== the decider's slice, coord/pick_slice.json (shirabe#1076) =="
slice() { cat "$KOTO_STORE/context/$S/coord/pick_slice.json"; }
# big_roadmap <done>: <done> Done features, then Feature <done+1> Not started,
# Feature <done+2> In progress waiting on it, and Feature <done+3> Not started
# waiting on Feature <done>.
big_roadmap() {
    local i
    printf -- '---\nstatus: Active\n---\n\n# ROADMAP\n\n## Features\n\n'
    for ((i = 1; i <= $1; i++)); do
        printf '### Feature %d: Finished piece %d of the plugin system\n**Dependencies:** None\n**Status:** Done\n\n' "$i" "$i"
    done
    printf '### Feature %d: Open\n**Dependencies:** None\n**Status:** Not started\n\n' $(($1 + 1))
    printf '### Feature %d: Waiting\n**Dependencies:** Feature %d\n**Status:** In progress\n\n' $(($1 + 2)) $(($1 + 1))
    printf '### Feature %d: Landed blocker\n**Dependencies:** Feature %d\n**Status:** Not started\n\n' $(($1 + 3)) "$1"
    printf '## Sequencing Rationale\n\nNone.\n'
}
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$(holding w202 '{"unit": "Feature 202", "pull_request": ""}')" '.holdings = [$h]')"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(big_roadmap 200)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
OUT=$(bash "$PF" --session "$S" 2>"$T/err")
eq "200 Done units and 3 open: pick" pick "${OUT% sealed:*}"
FULL=$(facts | wc -c | tr -d ' ') SLICE=$(slice | wc -c | tr -d ' ')
[ "$FULL" -gt 12000 ] && ok "  ... the full facts are over the decider's 12,000-byte cap ($FULL)" || bad "  ... the full facts are over the decider's 12,000-byte cap" "$FULL"
[ "$SLICE" -lt 12000 ] && ok "  ... the slice is under it ($SLICE)" || bad "  ... the slice is under it" "$SLICE"
eq "  ... the done list is the 200 Done units, in order" "200 Feature 1 Feature 200" "$(slice | jq -r '"\(.done | length) \(.done[0]) \(.done[-1])"')"
eq "  ... the 3 open units keep their rows" "Feature 201,Feature 202,Feature 203" "$(slice | jq -r '[.units[].unit] | join(",")')"
eq "  ... a blocker is named by its tag, not its position" '["Feature 201"]' "$(slice | jq -c '.units[] | select(.unit == "Feature 202") | .blocked_by')"
eq "  ... null, false and empty-list fields are left out of units" 'number,status,title,unit|blocker_landed,number,status,title,unit' \
    "$(slice | jq -r '[.units[] | select(.unit == "Feature 203" or .unit == "Feature 201") | keys | join(",")] | join("|")')"
eq "  ... and out of holdings" 'dispatch_status,phase,pull_request,unit,worker' "$(slice | jq -r '.holdings[0] | keys | join(",")')"
eq "  ... the counts, bounds, pauses and decisions are the facts'" "$(facts | jq -c '[.scope, .name, .host, .cap, .active, .parked, .parked_bound, .paused_all, .pauses, .go_aheads, .decisions]')" \
    "$(slice | jq -c '[.scope, .name, .host, .cap, .active, .parked, .parked_bound, .paused_all, .pauses, .go_aheads, .decisions]')"
# A key added to the facts fails here until pick-slice.jq says whether the
# decider sees it.
eq "  ... the slice has every key of the facts, and done" \
    "active,cap,decisions,go_aheads,holdings,host,login,name,parked,parked_bound,paused_all,pauses,scope,units,unpaired|active,cap,decisions,done,go_aheads,holdings,host,name,parked,parked_bound,paused_all,pauses,scope,units,unpaired" \
    "$(facts | jq -r 'keys | join(",")')|$(slice | jq -r 'keys | join(",")')"
eq "  ... the slice is pick-slice.jq's of the facts this visit wrote" "$(facts | jq -c -L "$HERE" 'include "pick-slice"; pick_slice')" "$(slice)"

# A done unit keeps its row while a verdict is owed on it, a rework row names
# it, or a holding covers it; one with none of them is collapsed.
KEEP=$(jq -nc '[{item: "Feature 2", kind: "verdict-owed", who: "none", next: "verdict owed since 2026-09-26", wakes: "0", updated: "2026-09-26T07:00Z"},
    {item: "Feature 3", kind: "rework", who: "verdict 1001", next: "Changes needed: name the skipped plugin", wakes: "0", updated: "2026-09-26T07:00Z"}]')
seed "$(record_json roadmap plugin-system | jq -c --argjson w "$KEEP" --argjson h "$(holding delta '{"unit": "Feature 4", "pull_request": ""}')" '.work = $w | .holdings = [$h]')"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done Done Done Done Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; eq "the facts are read with done units owed a verdict, reworked and held" 0 $?
eq "  ... only the done units with none of them are collapsed" "Feature 1,Feature 5" "$(slice | jq -r '.done | join(",")')"
eq "  ... a done unit owed a verdict keeps its row" "true true" "$(slice | jq -r '.units[] | select(.unit == "Feature 2") | "\(.done) \(.verdict_owed)"')"
eq "  ... a done unit with rework keeps its row" "true Changes needed: name the skipped plugin" "$(slice | jq -r '.units[] | select(.unit == "Feature 3") | "\(.done) \(.rework)"')"
eq "  ... a done unit a holding covers keeps its row" 'true {"worker":"delta","phase":"executing"}' "$(slice | jq -c -r '.units[] | select(.unit == "Feature 4") | "\(.done) \(.holding | tojson)"')"
# The slice is rewritten on every visit, from that visit's facts.
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done Done Done Done 'Not started')"
log_to "$S" pick_facts pick; log_to "$S" pick pick_facts
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; eq "a second visit is read" 0 $?
eq "  ... and its slice is that visit's" "Feature 1" "$(slice | jq -r '.done | join(",")')"
eq "  ... with the facts beside it" "Feature 5 false" "$(facts | jq -r '.units[4] | "\(.unit) \(.done)"')"

# The decider's fixtures are slices: each pick_facts input is what
# pick-slice.jq prints for it, and some carry a long done list.
FX="$HERE/../koto-templates/coordinate.pick.choice.decider.jsonl"
eq "every pick fixture's input is a slice" 0 \
    "$(jq -L "$HERE" 'include "pick-slice"; .inputs.pick_facts | fromjson | select(pick_slice != .) | 1' "$FX" | wc -l | tr -d ' ')"
eq "every pick fixture's slice carries the parked bound, the decider's only source for it" 0 \
    "$(jq -r '.inputs.pick_facts | fromjson | select((.parked_bound | type) != "number") | 1' "$FX" | wc -l | tr -d ' ')"
eq "no pick fixture keeps a Done row pick-facts.sh would have collapsed" 0 \
    "$(jq -r '.inputs.pick_facts | fromjson | .units[] | select(.status == "Done" and .done != true and .holding == null) | .unit' "$FX" | wc -l | tr -d ' ')"
eq "every blocker a pick fixture names is a unit it lists or a done one" 0 \
    "$(jq -r '.inputs.pick_facts | fromjson | ([.units[].unit] + .done) as $k | .units[] | select((.blocked_by | type) == "array") | .blocked_by[] | select(IN($k[]) | not)' "$FX" | wc -l | tr -d ' ')"
eq "fixtures cover a slice with a long done list, for every value but scope and await_decision" "ask_up,dispatch,hold,scope_ahead,send_execution" \
    "$(jq -rs '[.[] | select((.inputs.pick_facts | fromjson | .done | length) >= 150) | .expected] | sort | join(",")' "$FX")"

echo "== roadmap/v4: a verdict owed unblocks the milestone's dependents =="
# Milestone 2 depends on Milestone 1, which reads In progress on the roadmap
# while the record holds a verdict-owed row for it (its work finished, its
# roadmap edit not landed): on roadmap/v4 Milestone 2 is pickable, and
# Milestone 1 is owed its verdict and takes no work; the same roadmap
# declared roadmap/v3 holds Milestone 2 behind Milestone 1, as before.
# (docs/designs/DESIGN-completed-verified-states.md, Decision 3)
owed_rm() { # owed_rm <schema>
    printf -- '---\nschema: %s\nstatus: Active\n---\n\n# ROADMAP\n\n## Milestones\n\n' "$1"
    printf '### Milestone 1: Loader\n**Dependencies:** None\n**Status:** In progress\n\n'
    printf '### Milestone 2: Registry\n**Dependencies:** Milestone 1\n**Status:** Not started\n\n'
    printf '## Sequencing Rationale\n\nNone.\n'
}
OWED1=$(jq -nc '[{item: "Milestone 1", kind: "verdict-owed", who: "alpha", next: "verdict owed since 2026-09-26", wakes: "0", updated: "2026-09-26T07:00Z"}]')
pickable_of() { jq -r '[.units[] | select((.done | not) and (.blocked | not) and (.verdict_owed | not) and .holding == null) | .unit] | join(",")' "$1"; }
for v in v4 v3; do
    seed "$(record_json roadmap plugin-system | jq -c --argjson w "$OWED1" '.work = $w')"
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(owed_rm roadmap/$v)"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    OUT=$(bash "$PF" --session "$S" 2>"$T/err"); eq "$v: the facts are read" "0 pick" "$? ${OUT% sealed:*}"
    facts > "$T/owed-$v.json"
done
eq "v4: Milestone 2 is pickable over Milestone 1's owed verdict" "Milestone 2" "$(pickable_of "$T/owed-v4.json")"
eq "  ... Milestone 2 is not blocked" '{"done":false,"takes_work":true,"blocked":false,"blocked_by":[],"blocker_landed":true}' \
    "$(jq -c '.units[] | select(.unit == "Milestone 2") | {done, takes_work, blocked, blocked_by, blocker_landed}' "$T/owed-v4.json")"
eq "  ... Milestone 1 is owed its verdict, takes no work and has no pickable entry" '{"status":"In progress","done":true,"takes_work":false,"verdict_owed":true}' \
    "$(jq -c '.units[] | select(.unit == "Milestone 1") | {status, done, takes_work, verdict_owed}' "$T/owed-v4.json")"
eq "  ... the dispatch path renders a brief for Milestone 2 and none for Milestone 1" "Milestone 2|Milestone 2: Registry" \
    "$(dc_unit_forms "$T/owed-v4.json" | tr '\n' '|' | sed 's/|$//')"
eq "v3: the same roadmap holds Milestone 2 behind Milestone 1" '{"blocked":true,"blocked_by":[1]}' \
    "$(jq -c '.units[] | select(.unit == "Milestone 2") | {blocked, blocked_by}' "$T/owed-v3.json")"
eq "  ... and Milestone 1 reads as it always has: owed, not done" '{"done":false,"verdict_owed":true}' \
    "$(jq -c '.units[] | select(.unit == "Milestone 1") | {done, verdict_owed}' "$T/owed-v3.json")"
eq "  ... and nothing is pickable" "" "$(pickable_of "$T/owed-v3.json")"
# The verdict-owed row matches by tag key, as verdict_owed does: a row written
# under Feature 1 frees a v4 Milestone 1's dependents too.
seed "$(record_json roadmap plugin-system | jq -c --argjson w "$(printf '%s' "$OWED1" | jq -c '.[0].item = "Feature 1"')" '.work = $w')"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(owed_rm roadmap/v4)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "v4: a row under Feature 1 frees Milestone 2 too" "Milestone 2" "$(facts > "$T/owed-f.json"; pickable_of "$T/owed-f.json")"

echo "== a unit's issue, as roadmap-issues.sh ensure records it =="
# The roadmap roadmap-issues_test.sh holds `ensure --no-pr` to, byte for byte:
# M1's `**Issue:** acme/widgets#2` is the unit's issue, in the facts and in
# the slice. A roadmap with no pointer gives every unit a null issue.
ENSURED="$HERE/../../roadmap/scripts/testdata/roadmap-issues/ROADMAP-one.ensured.md"
seed "$(record_json roadmap plugin-system)"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --rawfile t "$ENSURED"
# Its issue, and the roadmap's (#1), are open and unassigned: M1 reads free.
db '.issues += [{repo: "acme/widgets", number: 1, title: "r", body: "", state: "open"},
                {repo: "acme/widgets", number: 2, title: "m", body: "", state: "open"}]'
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
OUT=$(bash "$PF" --session "$S" 2>"$T/err"); eq "the facts are read" "0 pick" "$? ${OUT% sealed:*}"
eq "  ... and unit M1 reports its issue" '{"unit":"M1","issue":"acme/widgets#2"}' "$(facts | jq -c '.units[] | select(.unit == "M1") | {unit, issue}')"
eq "  ... and so does the pick slice" '"acme/widgets#2"' "$(jq -c '.units[] | select(.unit == "M1") | .issue' "$KOTO_STORE/context/$S/coord/pick_slice.json")"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "a roadmap with no pointer gives every unit a null issue" "true" "$(facts | jq -c 'all(.units[]; has("issue") and .issue == null)')"
eq "  ... and lists every unit that takes work as unpaired, a done one never" '["Feature 2","Feature 3","Feature 4"]' "$(facts | jq -c '.unpaired')"

echo "== an unpaired unit: no recorded issue, never offered =="
# M1 records its issue and M2 records none: M2 keeps Step 1's null issue and
# is listed in unpaired, which the slice carries to the decider. A roadmap
# whose every unit records an issue lists none; a discipline has no key.
paired_rm() { # paired_rm <M2's Issue line, or empty>
    printf -- '---\nschema: roadmap/v4\nstatus: Active\nissue: acme/widgets#1\n---\n\n# ROADMAP\n\n## Milestones\n\n'
    printf '### M1: Loader\n**Dependencies:** None\n**Status:** In progress\n**Issue:** acme/widgets#2\n\n'
    printf '### M2: Registry\n**Dependencies:** None\n**Status:** Not started\n%s\n' "$1"
    printf '### M3: Retired\n**Dependencies:** None\n**Status:** Dropped\n\n'
    printf '## Sequencing Rationale\n\nNone.\n'
}
seed "$(record_json roadmap plugin-system)"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(paired_rm '')"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
OUT=$(bash "$PF" --session "$S" 2>"$T/err"); eq "the facts are read" "0 pick" "$? ${OUT% sealed:*}"
eq "  ... M1 carries its issue and M2 a null one" '[{"unit":"M1","issue":"acme/widgets#2"},{"unit":"M2","issue":null}]' \
    "$(facts | jq -c '[.units[] | select(.unit == "M1" or .unit == "M2") | {unit, issue}]')"
eq "  ... unpaired names M2 by tag, never the done M3" '["M2"]' "$(facts | jq -c '.unpaired')"
eq "  ... the slice carries unpaired to the decider" '["M2"]' "$(slice | jq -c '.unpaired')"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(paired_rm '**Issue:** acme/widgets#3')"
log_to "$S" pick_facts pick; log_to "$S" pick pick_facts
bash "$PF" --session "$S" >/dev/null 2>"$T/err"; eq "a roadmap whose every unit records an issue is read" 0 $?
eq "  ... and lists none unpaired" '[]' "$(facts | jq -c '.unpaired')"
eq "  ... nor does its slice" '[]' "$(slice | jq -c '.unpaired')"
dseed
session "$(discipline_vars ci-health)" discipline-ci-health
bash "$PF" --session "$S" --today 2026-09-29 >/dev/null 2>"$T/err"; eq "a discipline's facts are read" 0 $?
eq "  ... and have no unpaired key, in the facts or the slice" "false false" "$(facts | jq -r 'has("unpaired")') $(slice | jq -r 'has("unpaired")')"

echo "== a unit's claim, read through claim-state.sh =="
# Three milestones with recorded issues (#11 to #13) under a roadmap whose own
# issue is #100. The DB's login, coord, is the session's. Every claim comes
# from one GraphQL read, and nothing is written.
claim_rm() { # claim_rm [<roadmap issue>]: frontmatter issue: when given
    printf -- '---\nschema: roadmap/v4\nstatus: Active\n'
    [ -z "${1:-}" ] || printf 'issue: %s\n' "$1"
    printf -- '---\n\n# ROADMAP\n\n## Milestones\n\n'
    local i
    for i in 1 2 3; do
        printf '### M%d: Piece %d\n**Dependencies:** None\n**Status:** Not started\n**Issue:** acme/widgets#1%d\n\n' "$i" "$i" "$i"
    done
    printf '## Sequencing Rationale\n\nNone.\n'
}
CLAIM_NOW=$(jq -n '"2026-09-30T00:00:00Z" | fromdateiso8601')
# cissue <n> <extra-json>: an open issue in acme/widgets with its claim facts
# The defaults are held in variables: bash 3.2 keeps the backslash of a quoted
# `\}` inside a ${2:-...} default, where later bashes drop it.
CISSUE_NONE='{}'
cissue() { db '.issues += [{repo: "acme/widgets", number: $n, title: "i", body: "", state: "open"} + $x]' --argjson n "$1" --argjson x "${2:-$CISSUE_NONE}"; }
# claims [<roadmap issue>]: run pick-facts on claim_rm with the issues seeded
claims() {
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(claim_rm "${1:-}")"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    reset_calls
    OUT=$(UNIT_CLAIM_NOW=$CLAIM_NOW bash "$PF" --session "$S" 2>"$T/err"); RC=$?
}
CF_FIELDS='{claim, holders, claim_via, pr_open}'
cf() { facts | jq -c --arg u "$1" ".units[] | select(.unit == \$u) | ${2:-$CF_FIELDS}"; }
no_writes() { grep -qE '^(issue (edit|comment|close|reopen)|pr (edit|comment|close)|label )|--method (POST|PATCH|PUT|DELETE)|-X (POST|PATCH|PUT|DELETE)' "$GH_DB.calls" \
    && bad "$1" "$(calls)" || ok "$1"; }
seed "$(record_json roadmap plugin-system)"
cissue 100 '{"assignees": ["carol"]}'
cissue 11 '{"assignees": ["bob"]}'
cissue 12 '{"assignees": ["coord", "bob"]}'
cissue 13
claims acme/widgets#100
eq "claims are read; every unit held or contested elsewhere: nothing-free" "0 nothing-free" "$RC ${OUT% sealed:*}"
eq "  ... in one GraphQL call for three milestones and the roadmap issue" 1 "$(grep -c '^api graphql' "$GH_DB.calls")"
grep -q 'query pickClaims(.*parent: repository' "$GH_DB.calls" && ok "  ... the roadmap's issue read in the same call" || bad "  ... the roadmap's issue read in the same call" "$(calls)"
eq "  ... the facts carry the session's login" coord "$(facts | jq -r .login)"
eq "a milestone assigned to another account is held by it" '{"claim":"held","holders":["bob"],"claim_via":"assignee","pr_open":false}' "$(cf M1)"
eq "one assigned to the login and another account is contested" '{"claim":"contested","holders":["bob"],"claim_via":"assignee","pr_open":false}' "$(cf M2)"
eq "an unassigned one under a roadmap issue held elsewhere is held through the roadmap" '{"claim":"held","holders":["carol"],"claim_via":"roadmap","pr_open":false}' "$(cf M3)"
eq "every claim field is there" "age_hours,claim,claim_via,holders,last_activity,pr_open,silent" \
    "$(cf M1 '[keys[] | select(IN("claim","holders","claim_via","pr_open","last_activity","age_hours","silent"))] | join(",")' | tr -d '"')"
eq "  ... last_activity and age_hours from the issue's facts" '{"last_activity":"2026-09-20T00:00:00Z","age_hours":240}' "$(cf M1 '{last_activity, age_hours}')"
no_writes "  ... and nothing is written"
eq "the slice offers none of them" "" "$(slice | jq -r '[.units[].unit] | join(",")')"
eq "  ... and lists each in held, with issue, holders, age, silent, claim_via and pr_open" \
    '[{"unit":"M1","issue":"acme/widgets#11","claim":"held","holders":["bob"],"age_hours":240,"silent":true,"claim_via":"assignee","pr_open":false},{"unit":"M2","issue":"acme/widgets#12","claim":"contested","holders":["bob"],"age_hours":240,"silent":false,"claim_via":"assignee","pr_open":false},{"unit":"M3","issue":"acme/widgets#13","claim":"held","holders":["carol"],"age_hours":240,"silent":false,"claim_via":"roadmap","pr_open":false}]' \
    "$(slice | jq -c .held)"
eq "  ... and the slice of that slice is itself" "$(slice)" "$(slice | jq -c -L "$HERE" 'include "pick-slice"; pick_slice')"
PVO=$(bash "$HERE/progress-view.sh" "$KOTO_STORE/context/$S/coord/pick.json" 2>/dev/null | head -1)
eq "  ... and the progress table names them held elsewhere" "Held elsewhere: #11 by @bob, silent (10d); #12 contested by @coord and @bob; #13 by @carol with the roadmap, no pull request" "$PVO"

# A roadmap issue the login holds makes an unclaimed milestone its own, and
# choosable; a milestone's own claim still wins over it.
seed "$(record_json roadmap plugin-system)"
cissue 100 '{"assignees": ["coord"]}'
cissue 11 '{"assignees": ["bob"]}'
cissue 12
cissue 13 '{"state": "closed"}'
claims acme/widgets#100
eq "under a roadmap issue the login holds, an unclaimed milestone reads own" '{"claim":"own","holders":[],"claim_via":"roadmap","pr_open":false}' "$(cf M2)"
eq "  ... a milestone assigned elsewhere stays held" '{"claim":"held","holders":["bob"],"claim_via":"assignee","pr_open":false}' "$(cf M1)"
eq "  ... a closed one reads done" '{"claim":"done","holders":[],"claim_via":"closed","pr_open":false}' "$(cf M3)"
eq "  ... and the own one stays choosable, with its claim" '{"unit":"M2","claim":"own","claim_via":"roadmap"}' "$(slice | jq -c '.units[] | select(.unit == "M2") | {unit, claim, claim_via}')"
eq "  ... the done-by-claim one is choosable as before, and only M1 is held" "M2,M3|M1" "$(slice | jq -r '([.units[].unit] | join(",")) + "|" + ([.held[].unit] | join(","))')"
# A roadmap issue in another repository holds nothing in the milestones'
# repository: each unclaimed milestone there reads by its own facts alone.
seed "$(record_json roadmap plugin-system)"
db '.issues += [{repo: "acme/roadmaps", number: 100, title: "r", body: "", state: "open", assignees: ["coord"]}]'
cissue 11; cissue 12 '{"assignees": ["bob"]}'; cissue 13
claims acme/roadmaps#100
eq "under a roadmap issue in another repository, an unclaimed milestone reads free" '{"claim":"free","holders":[],"claim_via":"none","pr_open":false}' "$(cf M1)"
eq "  ... and one assigned there stays held by its assignee" '{"claim":"held","holders":["bob"],"claim_via":"assignee","pr_open":false}' "$(cf M2)"
# With no roadmap issue, an unclaimed milestone is free.
seed "$(record_json roadmap plugin-system)"
cissue 11; cissue 12; cissue 13
claims
eq "with no roadmap issue an unclaimed milestone is free, and no parent is read" "free,free,free 0" \
    "$(facts | jq -r '[.units[].claim] | join(",")') $(grep -c 'parent: repository' "$GH_DB.calls")"
eq "  ... the slice keeps every unit and has no held key" "M1,M2,M3 false" "$(slice | jq -r '([.units[].unit] | join(",")) + " \(has("held"))"')"

# Open closing pull requests on an unassigned milestone.
pr_of() { jq -nc --arg a "$1" --arg s "$2" '{closing: [{number: 50, author: (if $a == "null" then null else $a end), association: $s, updatedAt: "2026-09-29T00:00:00Z"}]}'; }
seed "$(record_json roadmap plugin-system)"
cissue 100 '{"assignees": ["carol"]}'
cissue 11 "$(pr_of dave MEMBER)"; cissue 12 "$(pr_of eve CONTRIBUTOR)"; cissue 13 "$(pr_of null NONE)"
claims acme/widgets#100
eq "a collaborator's open closing pull request holds the milestone for its author" '{"claim":"held","holders":["dave"],"claim_via":"pr","pr_open":true}' "$(cf M1)"
eq "  ... its last activity is the pull request's" '{"last_activity":"2026-09-29T00:00:00Z","age_hours":24}' "$(cf M1 '{last_activity, age_hours}')"
eq "another author's contests it" '{"claim":"contested","holders":["eve"],"claim_via":"pr","pr_open":true}' "$(cf M2)"
eq "a deleted account's contests it, as ghost" '{"claim":"contested","holders":["ghost"],"claim_via":"pr","pr_open":true}' "$(cf M3)"
eq "  ... and the slice holds all three, pr_open true" "M1:true,M2:true,M3:true" "$(slice | jq -r '[.held[] | "\(.unit):\(.pr_open)"] | join(",")')"
seed "$(record_json roadmap plugin-system)"
cissue 100 '{"assignees": ["carol"]}'
cissue 11 "$(pr_of coord MEMBER)"; cissue 12 "$(pr_of OWNER-x OWNER)"; cissue 13 "$(pr_of frank COLLABORATOR)"
claims acme/widgets#100
eq "the login's own open pull request reads free, the roadmap issue not consulted" '{"claim":"free","holders":[],"claim_via":"pr","pr_open":true}' "$(cf M1)"
eq "an owner's and a collaborator's hold it" "held:OWNER-x held:frank" "$(facts | jq -r '[.units[1:][] | "\(.claim):\(.holders | join(","))"] | join(" ")')"

# Silence: held through an assignee or a pull request at 168 hours or more.
seed "$(record_json roadmap plugin-system)"
cissue 100 '{"assignees": ["carol"]}'
cissue 11 '{"assignees": ["bob"], "updatedAt": "2026-09-23T00:00:00Z"}'
cissue 12 '{"assignees": ["bob"], "updatedAt": "2026-09-23T01:00:00Z"}'
cissue 13 '{"updatedAt": "2026-08-31T00:00:00Z"}'
claims acme/widgets#100
eq "held through an assignee at 168 hours is silent, at 167 not" "168:true 167:false" "$(facts | jq -r '[.units[0:2][] | "\(.age_hours):\(.silent)"] | join(" ")')"
eq "held through the roadmap at 720 hours is never silent" "roadmap 720 false" "$(cf M3 '"\(.claim_via) \(.age_hours) \(.silent)"' | tr -d '"')"
seed "$(record_json roadmap plugin-system)"
cissue 11 "$(pr_of dave MEMBER | jq -c '.updatedAt = "2026-09-01T00:00:00Z" | .closing[0].updatedAt = "2026-09-23T00:00:00Z"')"
cissue 12 "$(pr_of dave MEMBER | jq -c '.updatedAt = "2026-09-01T00:00:00Z" | .closing[0].updatedAt = "2026-09-23T01:00:00Z"')"
cissue 13 '{"assignees": ["coord", "bob"], "updatedAt": "2026-08-01T00:00:00Z"}'
claims
eq "held through a pull request at 168 hours is silent, at 167 not" "168:true 167:false" "$(facts | jq -r '[.units[0:2][] | "\(.age_hours):\(.silent)"] | join(" ")')"
eq "a contested unit is never silent" "contested false" "$(cf M3 '"\(.claim) \(.silent)"' | tr -d '"')"
# The Run section's silent-hours row sets the threshold in place of 168.
SH_ROW='[{"key": "silent-hours", "value": "167", "set_by": "the human", "set": "2026-09-26T07:00Z"}]'
seed "$(record_json roadmap plugin-system | jq -c --argjson r "$SH_ROW" '.run = ((.run // []) + $r)')"
cissue 11 '{"assignees": ["bob"], "updatedAt": "2026-09-23T01:00:00Z"}'
cissue 12 '{"assignees": ["bob"], "updatedAt": "2026-09-23T02:00:00Z"}'
cissue 13
claims
eq "a silent-hours row of 167: silent at 167 hours, at 166 not" "167:true 166:false" "$(facts | jq -r '[.units[0:2][] | "\(.age_hours):\(.silent)"] | join(" ")')"
PVO=$(bash "$HERE/progress-view.sh" "$KOTO_STORE/context/$S/coord/pick.json" 2>/dev/null | head -1)
case "$PVO" in *"#11 by @bob, silent ("*) ok "  ... and the progress table names it silent" ;;
    *) bad "  ... the progress table does not name #11 silent" "$PVO" ;; esac
no_writes "  ... and the silent unit is left alone: no write"
seed "$(record_json roadmap plugin-system | jq -c '.run = ((.run // []) + [{"key": "silent-hours", "value": "0", "set_by": "the human", "set": "2026-09-26T07:00Z"}])')"
cissue 11 '{"assignees": ["bob"], "updatedAt": "2026-09-30T00:00:00Z"}'; cissue 12; cissue 13
claims
eq "a silent-hours row of 0: a held unit is silent at once" "true" "$(cf M1 .silent)"

# The test setting SHIRABE_TEST_LOGIN stands in for the viewer's login.
seed "$(record_json roadmap plugin-system)"
cissue 11 '{"assignees": ["coord"]}'; cissue 12 '{"assignees": ["tester"]}'; cissue 13
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(claim_rm "")"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
reset_calls
OUT=$(SHIRABE_TEST_LOGIN=tester UNIT_CLAIM_NOW=$CLAIM_NOW bash "$PF" --session "$S" 2>"$T/err"); RC=$?
eq "under SHIRABE_TEST_LOGIN the viewer's own issue reads held by it" '{"claim":"held","holders":["coord"],"claim_via":"assignee","pr_open":false}' "$(cf M1)"
eq "  ... and the test login's reads own" '{"claim":"own","holders":[],"claim_via":"assignee","pr_open":false}' "$(cf M2)"
eq "  ... the facts' login is the test login" tester "$(facts | jq -r .login)"
OUT=$(SHIRABE_TEST_LOGIN='not a login' UNIT_CLAIM_NOW=$CLAIM_NOW bash "$PF" --session "$S" 2>"$T/err"); RC=$?
eq "a SHIRABE_TEST_LOGIN outside the login pattern stops the pick: exit 2" 2 "$RC"

# A read that fails leaves its units unreadable, never free; the facts print.
seed "$(record_json roadmap plugin-system)"
cissue 100; cissue 11; cissue 12; cissue 13
db '.fail = [{match: "query pickClaims(", rc: 1, stderr: "gh: API rate limit exceeded"}]'
claims acme/widgets#100
eq "a failed claim read still prints the facts: pick" "0 pick" "$RC ${OUT% sealed:*}"
eq "  ... every unit with an issue reads unreadable, with the reason" "unreadable,unreadable,unreadable the claim read failed: gh: API rate limit exceeded" \
    "$(facts | jq -r '([.units[].claim] | join(",")) + " " + (.units[0].claim_reason | rtrimstr(" "))')"
eq "  ... and the slice offers none, listing each in held with its reason" "|M1,M2,M3|true" \
    "$(slice | jq -r '([.units[].unit] | join(",")) + "|" + ([.held[].unit] | join(",")) + "|" + (all(.held[]; .claim_reason | startswith("the claim read failed")) | tostring)')"
no_writes "  ... and nothing is written"
seed "$(record_json roadmap plugin-system)"
cissue 100; cissue 11 '{"assignees": ["bob"]}'; cissue 12 '{"truncated": "closing"}'
claims acme/widgets#100
eq "an issue GitHub doesn't return is unreadable; the others still classify" '{"claim":"held"}|{"claim":"unreadable","claim_reason":"acme/widgets#12 has more assignees or pull requests than one read returns"}|{"claim":"unreadable","claim_reason":"GitHub returned no issue for acme/widgets#13"}' \
    "$(facts | jq -c '.units[] | {claim} + (if .claim == "unreadable" then {claim_reason} else {} end)' | jq -rs 'map(tojson) | join("|")')"
seed "$(record_json roadmap plugin-system)"
cissue 11 '{"assignees": ["bob"]}'; cissue 12; cissue 13
claims acme/widgets#999
eq "a roadmap issue that can't be read leaves only the milestones it would decide unreadable" "held unreadable unreadable" "$(facts | jq -r '[.units[].claim] | join(" ")')"
eq "  ... with that reason" "GitHub returned no issue for the roadmap issue acme/widgets#999" "$(cf M2 .claim_reason | tr -d '"')"
seed "$(record_json roadmap plugin-system)"
cissue 11; cissue 12; cissue 13
db '.login = "not a login"'
claims
eq "a login that doesn't match the login pattern leaves every unit unreadable" "unreadable unreadable unreadable|" "$(facts | jq -r '([.units[].claim] | join(" ")) + "|" + .login')"
# A roadmap unit with no recorded issue gets no claim fields and no read.
seed "$(record_json roadmap plugin-system)"
db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
session "$(roadmap_vars plugin-system)" roadmap-plugin-system
reset_calls
bash "$PF" --session "$S" >/dev/null 2>"$T/err"
eq "a roadmap unit with no issue has no claim fields, and no claim read runs" "true 0 " \
    "$(facts | jq -r 'all(.units[]; has("claim") | not)') $(grep -c '^api graphql' "$GH_DB.calls") $(facts | jq -r .login)"

echo "== the run's own takes: raced, release-owed and nothing-free =="
# coord/takes.json, which take-check.sh writes at the take and release states.
takes() { printf '%s' "$1" | koto context add "$S" coord/takes.json; }
claims_takes() { # claims_takes <takes-json> [<roadmap issue>]: claims, with the run's takes stored first
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(claim_rm "${2:-}")"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    takes "$1"
    reset_calls
    OUT=$(UNIT_CLAIM_NOW=$CLAIM_NOW bash "$PF" --session "$S" 2>"$T/err"); RC=$?
}
CROWD='[{"issue":"acme/widgets#11","action":"took","login":"coord","time":"t"},{"issue":"acme/widgets#11","action":"crowded","login":"coord","time":"t"},{"issue":"acme/widgets#11","action":"crowded","login":"coord","time":"t"}]'
seed "$(record_json roadmap plugin-system)"
cissue 11; cissue 12; cissue 13
claims_takes "$CROWD"
eq "a unit this run saw crowded twice reads raced, with the way forward" \
    '{"claim":"raced","claim_reason":"acme/widgets#11 was crowded twice this run; check its assignees on GitHub, then re-run"}' "$(cf M1 '{claim, claim_reason}')"
eq "  ... the others are offered: pick" "0 pick" "$RC ${OUT% sealed:*}"
eq "  ... the slice lists it in held, with its reason, and offers M2 and M3" "M2,M3|M1:raced:true" \
    "$(slice | jq -r '([.units[].unit] | join(",")) + "|" + ([.held[] | "\(.unit):\(.claim):\(has("claim_reason"))"] | join(","))')"
PVO=$(bash "$HERE/progress-view.sh" "$KOTO_STORE/context/$S/coord/pick.json" 2>/dev/null | head -1)
eq "  ... and the progress table names it" "Held elsewhere: #11 raced: crowded twice this run, check its assignees" "$PVO"
seed "$(record_json roadmap plugin-system)"
cissue 11; cissue 12; cissue 13
claims_takes '[{"issue":"acme/widgets#11","action":"crowded","login":"coord","time":"t"}]'
eq "crowded once is not raced" "free" "$(cf M1 .claim | tr -d '"')"
# Every unit left held, contested or raced: nothing-free. Unreadable alone
# never is: a run whose claims can't be read still picks.
seed "$(record_json roadmap plugin-system)"
cissue 11; cissue 12 '{"assignees": ["bob"]}'; cissue 13 '{"truncated": "assignees"}'
claims_takes "$CROWD"
eq "raced, held and unreadable: nothing-free" "0 nothing-free" "$RC ${OUT% sealed:*}"
# A repository where the login can't assign issues: a free unit reads
# needs-assignment and isn't offered; one already the login's is own.
seed "$(record_json roadmap plugin-system)"
cissue 11; cissue 12 '{"assignees": ["coord"]}'; cissue 13
db '.permissions = {"acme/widgets": {"coord": "read"}}'
claims_takes '[]'
eq "a free unit the login can't assign reads needs-assignment, with the way forward" \
    '{"claim":"needs-assignment","claim_reason":"@coord can'"'"'t assign issues in acme/widgets; get acme/widgets#11 assigned to @coord the way that repository assigns issues, then re-run"}' \
    "$(cf M1 '{claim, claim_reason}')"
eq "  ... one already the login's reads own" "own" "$(cf M2 .claim | tr -d '"')"
eq "  ... the facts carry no assignable key" "false" "$(facts | jq '[.units[] | has("assignable")] | any')"
eq "  ... the slice lists the free ones in held and offers M2: pick" "0 pick|M2|M1:needs-assignment:true,M3:needs-assignment:true" \
    "$RC ${OUT% sealed:*}|$(slice | jq -r '([.units[].unit] | join(",")) + "|" + ([.held[] | "\(.unit):\(.claim):\(has("claim_reason"))"] | join(","))')"
PVO=$(bash "$HERE/progress-view.sh" "$KOTO_STORE/context/$S/coord/pick.json" 2>/dev/null | head -1)
eq "  ... and the progress table names them" "Held elsewhere: #11 free, waiting to be assigned to @coord; #13 free, waiting to be assigned to @coord" "$PVO"
eq "  ... and nothing is written" 0 "$(grep -cE '^issue (edit|comment)|--method (POST|PATCH|PUT|DELETE)' "$GH_DB.calls")"
seed "$(record_json roadmap plugin-system)"
cissue 11; cissue 12; cissue 13 '{"assignees": ["bob"]}'
db '.permissions = {"acme/widgets": {"coord": "read"}}'
claims_takes '[]'
eq "every unit left held or waiting to be assigned: nothing-free" "0 nothing-free" "$RC ${OUT% sealed:*}"
seed "$(record_json roadmap plugin-system)"
cissue 11; cissue 12; cissue 13
db '.permissions = {"acme/widgets": {"coord": "triage"}}'
claims_takes '[]'
eq "triage permission is enough: the units read free" "free free free" "$(facts | jq -r '[.units[] | select(.issue != null) | .claim] | join(" ")')"
db 'del(.permissions)'
# A milestone this run took, still the login's, with no holding: paused, it is
# owed back; not paused (a crash leaves that), it is not.
TOOK='[{"issue":"acme/widgets#11","action":"took","login":"coord","time":"t"}]'
PAUSE_M1=$(jq -nc '{standing: "s1", kind: "pause", on: "M1", until: "lifted", what: "x", owner: "the human", relayed_by: "", set: "2026-10-01T19:37Z"}')
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$PAUSE_M1" '.standing = [$a]')"
cissue 11 '{"assignees": ["coord"]}'; cissue 12; cissue 13
claims_takes "$TOOK"
eq "a taken milestone, paused with no holding, is owed back: release-owed <issue>" "0 release-owed acme/widgets/11" "$RC ${OUT% sealed:*}"
seed "$(record_json roadmap plugin-system)"
cissue 11 '{"assignees": ["coord"]}'; cissue 12; cissue 13
claims_takes "$TOOK"
eq "  ... not paused, it is kept for redispatch: pick" "0 pick" "$RC ${OUT% sealed:*}"
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$PAUSE_M1" '.standing = [$a]')"
cissue 11 '{"assignees": ["coord"]}'; cissue 12; cissue 13
claims_takes '[{"issue":"acme/widgets#11","action":"took","login":"coord","time":"t"},{"issue":"acme/widgets#11","action":"released","login":"coord","time":"t"}]'
eq "  ... nor once released" "0 pick" "$RC ${OUT% sealed:*}"
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$PAUSE_M1" '.standing = [$a]')"
cissue 11 '{"assignees": ["coord"]}'; cissue 12; cissue 13
claims_takes '[]'
eq "  ... nor one this run never took" "0 pick" "$RC ${OUT% sealed:*}"

echo "== pick: the koto calls don't grow with the entries (shirabe#1315) =="
# The facts get the sections pick reads, each directly, and never list
# record/, which names every entry: the same pick on a record with 3 entries
# and with 300 makes the same koto calls, and reads no entry.
# filler <session> <count>: plain entries numbered from 1.
filler() {
    local d="$KOTO_STORE/context/$1/record/entries" i
    mkdir -p "$d"
    for ((i = 1; i <= $2; i++)); do
        printf '{"n":%d,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"note %d"}' "$i" "$i" > "$d/$(printf '%06d' "$i")"
    done
}
# koto_calls <entries>: the token pick-facts prints, its seal dropped, and its
# koto calls for the first pick above on a record with <entries> entries, the
# calls kept in $T/kc.calls.
koto_calls() {
    seed "$REC"; pr 21 OPEN true; pr 23 OPEN false
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$(roadmap Done 'In progress' 'Not started' 'Not started' Dropped)"
    session "$(roadmap_vars plugin-system)" roadmap-plugin-system
    filler "$S" "$1"
    # Each a first visit: a slice or a list of open pull requests left by the
    # call before wouldn't be written.
    rm -f "$KOTO_STORE/context/$S/coord/pick_slice.json" "$KOTO_STORE/context/$S/coord/open_prs.json"
    : > "$KOTO_STORE/calls"
    OUT=$(bash "$PF" --session "$S" 2>"$T/err")
    printf '%s %s' "${OUT% sealed:*}" "$(wc -l < "$KOTO_STORE/calls" | tr -d ' ')"
    cp "$KOTO_STORE/calls" "$T/kc.calls"
}
FEW=$(koto_calls 3)
MANY=$(koto_calls 300)
eq "the same token and koto calls with 3 entries and with 300 (${FEW##* } calls)" "$FEW" "$MANY"
eq "  ... the facts read pick" pick "${MANY% *}"
eq "  ... reading no entry and never listing record/" "0 0" \
    "$(grep -c '^context get [^ ]* record/entries/' "$T/kc.calls") $(grep -c '^context list [^ ]* --prefix record/$' "$T/kc.calls")"

done_tests pick-facts
