#!/usr/bin/env bash
# pick-facts.sh -- the check action of state pick_facts: the facts pick
# decides on, and whether the scope is over.
#
# Where this header names a lister (state-holding.sh --list, state-stored-set.sh,
# state-decision.sh --list, roadmap-status.sh --list), the rows are that
# lister's --list projection in state-schema.jq, taken from the one read and
# parse of the record this script makes; the listers themselves aren't run.
#
# Units, in order. Roadmap scope: the items under the items section of the
# roadmap on the host's default branch (`## Milestones` on a roadmap/v3
# roadmap, `## Features` otherwise), in the roadmap's order, as
# state-common.sh lib_roadmap_features reads them: `### Feature N: title`
# (`### Milestone N: title` on v3) or `### <PREFIX><N>[a-z]: title`, the
# `**Status:**` value, and the dependencies
# its `**Dependencies:**` paragraph names, soft mentions and parenthesised
# text aside. Every Status is read through the milestone status table
# (state-common.sh lib_status), never compared as a word here. A dependency
# is satisfied only when the feature it names satisfies (Done, Shipped or
# Closed on v1 to v3; Completed or Verified on roadmap/v4); a Dropped one
# never satisfies it. A unit is done when its status takes no work (those,
# and Dropped): it is never blocked, and never offered. Any other unit
# is blocked while a dependency is unsatisfied, and blocked_by lists those
# features' positions (1-based, in heading order, which differ from the N of
# `Feature N` only when headings are out of order), ascending. blocker_landed is true when it has dependencies
# and none is unsatisfied. On a roadmap/v4 roadmap each roadmap unit also
# carries takes_work, so a Completed milestone, done for the pick but owing
# its verdict, reads as one that takes no work; on v1 to v3 the field is
# absent, which leaves their facts as they were.
# Each roadmap unit also carries `issue`, the milestone's recorded issue
# (`<owner>/<repo>#<n>`, its `**Issue:**` line as lib_roadmap_features reads
# it, written by skills/roadmap/scripts/roadmap-issues.sh), or null when the
# roadmap records none. A discipline or assigned unit has no `issue` key.
# A roadmap unit with an issue also carries its claim, as
# scripts/lib/claim-state.sh's classify reads that issue against the session's
# login: `claim` (done, own, contested, held or free), `holders`, `claim_via`
# (assignee, pr, roadmap, closed, merged-pr or none), `pr_open`,
# `last_activity`, `age_hours` and `silent`. The roadmap's own issue (its
# frontmatter `issue:`) is every milestone's `parent`, so a roadmap held
# elsewhere holds its unclaimed milestones and one the login holds makes them
# `own`. Every unit's issue, the roadmap's issue and the login (`viewer`) come
# from one GraphQL read (query pickClaims). A unit that read can't answer for
# (the read failed, its issue didn't come back, a list was truncated, a login
# doesn't match the login pattern, or its claim falls to a roadmap issue that
# didn't read) is `claim: "unreadable"` with `claim_reason`, never free. A
# unit whose take the login would write in a repository where it can't assign
# issues (the read's viewerPermission there is READ) is
# `claim: "needs-assignment"` with `claim_reason`, never offered: a person
# gets it assigned the repository's way. Either way the facts still print. The facts carry `login`, the viewer's, or "" when no
# claim read ran. UNIT_CLAIM_NOW (epoch seconds) stands in for the clock.
# At roadmap scope the facts also carry `unpaired`, the tags of the roadmap
# units that take work (done false) and record no issue, in the roadmap's
# order: such a unit is never offered, and dispatch-worker.sh refuses it,
# naming the roadmap-issues.sh ensure command that pairs it. Every unit
# paired gives []. A discipline scope's facts have no `unpaired` key.
# Discipline scope: the host's open issues labelled with the discipline's name
# (gh issue list --label, never a search), in issue-number order, none blocked.
# A roadmap unit carries `landed`, the pull request link of its pending
# roadmap pull request (roadmap-status.sh --list), or null: a landed unit is
# never dispatched, and once the roadmap reads it Done its row is confirmed
# with roadmap-status.sh --confirm. A discipline's units carry null.
# Each unit carries the holding that covers it, {worker, phase}, or null: a
# holding covers a roadmap unit when its Unit cell is the feature's heading tag
# ("Feature 2", "ED1") or "<tag>: <title>", and an issue when it is "#<n>" or
# "<owner/repo>#<n>". A tag and a unit compare by state-common.sh tag_key,
# here and for landed rows and Work rows, so a holding or a row written under
# `Feature 2` still covers the heading `Milestone 2` of a v3 roadmap, and one
# naming `Milestone 2` covers a v2 `Feature 2`. dispatch-common.sh
# dc_unit_forms lists, from coord/pick.json, the forms the dispatch path
# accepts for a brief's unit: the unit's own tag and `<tag>: <title>`, never
# its Feature/Milestone twin. Each is one this rule reads as covering, so a
# holding written through dispatch is never invisible here, while this rule
# also reads the twin a record written before a rename names.
# pick-facts_test.sh holds dispatch's forms to this rule.
#
# Then, at either scope, the units a person assigned outside it: one per
# Standing row of kind assignment (state-stored-set.sh), its On the unit's id
# (`#<n>` or `<owner/repo>#<n>`, an issue or a pull request, read for its
# title and state and done once closed or merged; or `release <owner/repo>
# <tag>`, done when its row ends), each carrying `assigned`, the row's id.
# One the scope already lists isn't added again, and while any is open the
# roadmap isn't complete. A holding covers one when its Unit cell is the id,
# or `<host><id>` for `#<n>`.
#
# Holdings come from the record (state-holding.sh --list), each marked
# parked (a Verified head, and its pull request open and not a draft), merged
# (a Verified head and its Pull request cell cleared by a confirmed merge,
# waiting for its worker's teardown; or a linked pull request GitHub reads
# merged, when state-common.sh lib_link_merge_frees says its worker has
# nothing left), stopped (the Claude jobs on this host paired with its worker,
# by its kept session name or id or else its full topic, are all finished,
# worker-join.sh wj_jobs_finished: kept until its pull request merges, draft
# or not, with nothing running for it) or active; only active
# ones count against the cap (shirabe#1419). Stopped is a mark beside the
# others, not an exclusive class: it takes a row out of the active count
# only, so a stopped row that is also parked still counts as parked toward
# PARKED_BOUND. Each holding also carries its worker's liveness (live, gone
# or unknown) and its reason, from niwa's listing (worker-join.sh
# wj_liveness, read once for the visit): a gone worker, one a good listing no
# longer shows, holds no slot, and one whose listing couldn't be read keeps
# its slot. A holding with no kept identity pairs by its topic, the rows
# other holdings' identities pair with left out; when it pairs with one row
# worker-join.sh wj_storable takes, that row's identity is kept beside it
# (state-holding.sh --identity), the visit's one write to the record, so the
# next visit pairs it by dispatch id. Local agents have no holding and
# are never counted. The counts sit beside CAP and
# PARKED_BOUND from the session's variables, each from the record's Run
# section when it has a `cap` or `parked-bound` row.
#
# The record's pauses (Standing rows of kind pause, evaluated by
# pause-read.sh): each unit and holding carries `paused`, the id of the pause
# that holds it, or null; the facts carry every pause with its state
# (in-force, met, unreadable), the go-aheads, and `paused_all`, the id of the
# pause on `all` that holds the whole coordinator, or null. A paused unit is
# never chosen, and while `paused_all` is set pick holds
# (docs/designs/current/DESIGN-coordinate-paused-state.md, Decision 1).
#
# The record's Work rows that keep a unit's later work (state-stored-set.sh):
# each unit carries `awaiting`, the number of the unsettled decision entry a
# `decision` row parks it on (pick's await_decision), or null; `answered`,
# {decision, outcome} once that entry is settled or gone, when the unit is
# dispatchable again with the answer; and `follow_up`, {after, next} from a
# `follow-up` row (the pull request that landed its scoping alone, and its
# execution), or null. A Work row matches a unit by its Item, compared by
# tag key (`Feature 2` covers `Milestone 2`), or as `<host><unit>` for an
# issue; a pause's On (pause-read.sh) matches by the same key, so a pause
# written on `Feature 3` holds a v3 roadmap's `Milestone 3`. None
# of the three holds a slot. Each unit also carries `verdict_owed`, true while
# a `verdict-owed` row names it (a milestone whose work the coordinator
# judged finished and whose verdict's roadmap edit isn't confirmed yet,
# roadmap-status.sh), with or without its holding: such a unit is never
# dispatched (docs/designs/DESIGN-milestone-verdicts.md, Decision 1). On a
# roadmap/v4 roadmap the row also satisfies the milestone's dependents,
# whatever its Status reads, and the milestone itself reads done with
# takes_work false; on v1 to v3 it blocks them until the roadmap reads the
# milestone Done. And
# each carries `rework`, the Next step of a `rework` row that names it (the
# not-held clauses and Changes needed line a confirmed changes-needed verdict
# left, or the failed clause and what was seen a confirmed reopen left,
# roadmap-status.sh --confirm), or null: such a milestone reads In
# progress and is offered like any other once no holding covers it, and its
# next brief quotes the text (render-brief.sh), which dispatch clears.
#
# Verdict tokens:
#   decisions        decision-next.sh --owed pick names a rule: an unrecorded
#                    write, an owed message, a carry, a proposed entry or one
#                    waiting for a verdict (a held entry and an escalation that
#                    owes nothing never count). It comes first, so owed work
#                    is done before a close is attempted. Needs the session
#   scope-complete   roadmap: the roadmap lists features and every one's
#                    status closes (Done, Shipped, Closed or Dropped on v1
#                    to v3; Verified or Dropped on roadmap/v4, so a
#                    Completed milestone keeps the scope open)
#   rotation-over    discipline: today UTC is after the rotation's end date
#                    (record/rotation's), or the rotation's reasoning is written
#   release-owed <owner/repo/n>
#                    roadmap: a milestone this run took or adopted
#                    (coord/takes.json) is still assigned to the login, has
#                    no holding and is paused: release_milestone hands it back
#   nothing-free     roadmap: every unit left (not done, no holding) is held,
#                    contested, raced, needs-assignment or unreadable, at
#                    least one not unreadable: nothing can be taken now
#   pick-unread <n> <part>
#                    the background runs of this visit are spent, see "The
#                    runs that failed" below: nothing was read and no key
#                    written; n is their number (or `uncounted`), part what
#                    the last one stopped at (or `unnamed`)
#   pick             anything else
# The facts go to context key coord/pick.json as data (what the agent reads at
# pick):
#   {scope, name, host (the repository an issue's `<host>#<n>` names), login,
#    units: [{unit, number, title, status, done, takes_work (roadmap/v4 only), blocked,
#    blocked_by, blocker_landed, holding, landed, paused, awaiting, answered,
#    follow_up, verdict_owed, rework, assigned?, issue?, claim?, holders?,
#    claim_via?, pr_open?, last_activity?, age_hours?, silent?, claim_reason?}],
#    unpaired (roadmap only), holdings: [{worker, unit, phase,
#    dispatch_status, parked, merged, stopped, liveness, reason, session_name,
#    branch, pull_request, merged_pull_request?, pr_state, is_draft, stale,
#    conflict, route, paused}],
#    decisions: [{decision, question,
#    state, round, verdict, reason, recommendation, target, owed, identity}], active,
#    parked, cap, parked_bound, pauses, go_aheads, paused_all, orphans?}
# A holding's session_name is its worker's kept niwa session name (the one
# this visit stored, for a holding paired by its topic), or null when none is
# kept. orphans is the manager's own workers that no holding names
# (worker-join.sh wj_orphans: listing rows whose parent fields name
# NIWA_DISPATCH_ID or CLAUDE_CODE_SESSION_ID), each {dispatch_id?,
# session_name?, instance_name?}, taken from the listing the visit already
# read; the key is absent when that listing isn't good or neither id is set.
# A holding's GitHub fields come from the refresh (worker-join.sh
# wj_pr_refresh, run by lib_parked): pull_request is the cell after any link
# or replace this visit wrote, pr_state OPEN, MERGED, CLOSED or "" (none
# read), is_draft its draft flag or null, stale true when a read it needed
# failed, was late or wasn't made (its stored values kept), conflict the
# "#n" of every candidate when two or more could be linked (else null), and
# route "off-path" when the unit's pull request merged outside the run, or
# closed unmerged with no replacement while its worker reads gone (else
# null): the loop sends such a unit through the off-path event.
# The refresh writes only on drift. link (nothing linked, one open pull
# request from the holding's branch) and replace (the linked one closed
# unmerged, one open candidate) write the row's Pull request, Branch and
# Pushed head through state-holding.sh --row-file after holding-link.sh's
# checks, with one `entry` entry (state-entry.sh) naming the unit, the field,
# the old and new values and why, written before the row, since the row is what
# stops a later visit seeing the drift. A visit that finds that entry already
# the holding's latest of its kind writes only the row, so one cut between the
# two, or one whose row write failed, neither loses the entry nor repeats it.
# merged-outside writes only its entry, once per unit and pull request, unless
# a Side effects merge row says the run merged it. A row write that fails is
# said on stderr and leaves the facts on the stored cell. Entries that can't be
# listed leave both unwritten for the next visit. An entry write that fails is
# said on stderr and the row is written all the same. Nothing else about the
# visit changes.
# Which merged-outside entries exist is kept in coord/merged_told.json, an
# array of {unit, pull_request}, so a holding that waits for its off-path
# exit costs one read a visit and not one per entry of the record
# (shirabe#3007). The entries stay the truth and the key only points at them:
# a pair goes in after its entry was written or found, never before. A pair
# the key doesn't hold, or a key that is missing or can't be read, sends the
# visit to the entries: one that is there is added to the key, and only one
# that isn't is written. So a visit cut between the two writes neither loses
# the entry nor repeats it, and a record from before the key gets no second
# entry. It isn't a record key, so a carry leaves it and the successor
# lists its entries once.
#
# The open pull requests. What the refresh listed also goes in the context key
# coord/open_prs.json, for wait-watch.sh --check, which names a pull request a
# worker's message named until a list read after that message leaves it out
# (shirabe#3452): {"<owner>/<repo>" in lower case: {at, open}}, `open` the
# numbers and `at` the run's log's last sequence number just before the lists
# were read. A repository of the run the refresh had no reason to list gets one
# list of its own (worker-join.sh wj_open_prs), after every other read of the
# visit and only in what is left of the step's read budget. A repository with
# no good list this visit keeps the entry it had. None of this reaches the
# facts or the verdict: a read or a write that fails is at most one line on
# stderr. Like the slice, a value equal to the stored one isn't written again.
# It isn't a record key, so a carry leaves it.
#
# The runs that failed. koto runs this in the background with a limit of 300
# seconds and starts it again on the tick after a run that ended badly. With
# --give-up, which the template passes, the run after MAX_TRIES of them in one
# visit (background-lib.sh bg_tries; a later visit counts from none) reads
# nothing but the run's own log, writes no key and seals `pick-unread`, which
# leads back to wait: a worker's report isn't kept from its coordinator by a
# read that can't finish (shirabe#3041). Each failed run's stderr, its reason,
# is in koto's log (coord-log.sh action-runs). A template that doesn't pass
# --give-up has no arm for that verdict, so there every tick tries again.
# decisions is the record's unsettled entries (state-decision.sh --list),
# the rows the progress table renders.
# Their slice goes to context key coord/pick_slice.json, pick's decider input:
# pick-slice.jq's pick_slice of the facts this visit built, done units
# collapsed to their tags and null, false and empty-list fields left out. The
# slice is stored first and the facts second (lib_emit), and only then is the
# verdict sealed, so a sealed `pick` means both keys hold what this visit
# read; the context-exists gates on them can't tell a stale key from a fresh
# one, and the seal can. A slice equal to the stored one isn't written again,
# since a write can take seconds on a shared store; the facts always are,
# because progress-view.sh dates them by their last write. Under --no-seal
# neither key is stored.
#
# Usage:
#   pick-facts.sh --session S [--give-up]
#   pick-facts.sh --hold --session S [--at-most SECS]
#   pick-facts.sh [--session S] --scope roadmap|discipline --name N --repo O/R
#                 [--roadmap PATH] [--today YYYY-MM-DD] [--no-seal]   (tests)
#
# --hold waits for the run koto started in the background, SECS (310, ten more
# than the run's own limit) at most, and changes nothing (background-lib.sh
# bg_hold).
#
# Exit codes: 0 a verdict was printed; 2 a read failed (the roadmap missing
# from the default branch included); 64 usage.
#
# The record is read once, through state-read.sh's rs_record.
# GitHub reads: gh api --method GET repos/R --jq .default_branch;
# gh api --method GET "repos/R/contents/<roadmap>?ref=<default>";
# gh issue list --repo R --state open --label <name> --json number,title --limit 200;
# one gh api graphql (query pickClaims) for every roadmap unit's issue, the
# roadmap's issue and the login, when a unit names an issue;
# one gh api graphql (query pickAssigned) for every assigned issue's number,
# title and state; and the refresh's, under the step's read budget: one
# gh pr list --repo <repo> --state open --limit 1000 per repository the
# holdings with a branch name, and gh pr view <n> --repo <repo> per linked
# pull request those lists leave out. A refresh read that fails is never a
# failed visit: the holdings it covers read stale. Last, one such list for each
# of the host and the holdings' repositories the refresh didn't list.
set -uo pipefail

PROG=pick-facts
HERE=$(cd "$(dirname "$0")" && pwd)
SESSION= SCOPE= NAME= REPO= TODAY= ARG_ROADMAP=
NO_SEAL=0 HOLD=0 AT_MOST=310 GIVE_UP=0

usage() { sed -n '/^# Usage:/,/^# Exit codes:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --scope) [ $# -ge 2 ] || usage; SCOPE=$2; shift 2 ;;
        --name) [ $# -ge 2 ] || usage; NAME=$2; shift 2 ;;
        --repo) [ $# -ge 2 ] || usage; REPO=$2; shift 2 ;;
        --roadmap) [ $# -ge 2 ] || usage; ARG_ROADMAP=$2; shift 2 ;;
        --today) [ $# -ge 2 ] || usage; TODAY=$2; shift 2 ;;
        --no-seal) NO_SEAL=1; shift ;;
        --give-up) GIVE_UP=1; shift ;;
        --hold) HOLD=1; shift ;;
        --at-most) [ $# -ge 2 ] || usage; AT_MOST=$2; shift 2 ;;
        *) usage ;;
    esac
done
. "$HERE/state-common.sh"
. "$HERE/background-lib.sh"
case "$AT_MOST" in '' | *[!0-9]*) usage ;; esac
[ "$HOLD$GIVE_UP" = 00 ] || [ -n "$SESSION" ] || usage
# The script itself, or a write to the record it had started.
[ "$HOLD" = 0 ] || bg_hold pick_facts "$AT_MOST" 'pick-facts[.]sh|state-entry[.]sh .*--kind entry|state-holding[.]sh .*--(identity|row-file)'
if [ "$GIVE_UP" = 1 ]; then
    bg_tries pick_facts
    if [ "$SPENT" = 1 ]; then
        lib_emit pick_facts "pick-unread ${TRIES:-uncounted} ${STOPPED:-unnamed}" "" ""
    fi
fi
# The parts reading() names are one word each: the last goes in a verdict.
reading the-record
lib_status
ROADMAP=$ARG_ROADMAP
lib_facts
[ -z "$ARG_ROADMAP" ] || [ "$OVERRIDE" = 1 ] || usage
if [ -n "$TODAY" ]; then lib_valid_date "$TODAY" || usage; else TODAY=$(date -u +%Y-%m-%d); fi
lib_run_found || lib_die2 "the run has no found record"
lib_bounds

T=$(mktemp -d "${TMPDIR:-/tmp}/pick-facts.XXXXXX") || lib_die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT

# The record, read and parsed once, as the listers read it (state-read.sh
# rs_record). The holdings, the Run,
# Standing and Work rows, the decision entries and the pending roadmap pull
# requests are the listers' own --list projections (state-schema.jq), taken
# from this one parse: running state-holding.sh, state-stored-set.sh,
# state-decision.sh and roadmap-status.sh would read and parse the record once
# apiece (shirabe#840).
rs_record "$T/rec.json" "holdings side_effects decisions run standing work"
case $? in
    0) ;;
    2) lib_die2 "cannot read the record: $(lib_scrub < "$T/rec.json.err")" ;;
    *) lib_die2 "$(lib_record_name) holds no record pick can read: $(lib_scrub < "$T/rec.json.err")" ;;
esac
jq -c -L "$HERE" --arg s "$SCOPE" 'include "state-schema";
    holdings_list, state_list, decisions_list, (if $s == "roadmap" then pending_list else [] end)' "$T/rec.json" > "$T/lists" \
    || lib_die2 "jq failed"
# One compact line each, in this order: holdings, Run/Standing/Work, decisions,
# pending roadmap pull requests ([] outside roadmap scope).
{ IFS= read -r l1 && IFS= read -r l2 && IFS= read -r l3 && IFS= read -r l4; } < "$T/lists" || lib_die2 "jq failed"
printf '%s\n' "$l1" > "$T/holdings.json"
printf '%s\n' "$l2" > "$T/state.json"
printf '%s\n' "$l3" > "$T/decisions.json"
printf '%s\n' "$l4" > "$T/landed.json"
[ -s "$T/rec.json.identity" ] || echo '{}' > "$T/rec.json.identity"
reading pull-requests-and-workers
# Where the run's log stands before the pull request lists are read: a message
# after this one may name a pull request they are too old to hold. koto numbers
# a log's events from 1 without a gap, so this count is the last one's number,
# which --check compares with a message's. Empty when nothing is kept: no
# session (a test run), --no-seal, no holding, or a log that can't be read.
OPEN_SESSION=${RS_SESSION:-$SESSION} OPEN_AT=
if [ -n "$OPEN_SESSION" ] && [ "$NO_SEAL" != 1 ] && jq -e 'length > 0' "$T/holdings.json" > /dev/null; then
    OPEN_AT=$(bash "$HERE/coord-log.sh" count --session "$OPEN_SESSION" 2> "$T/open.err") && [[ $OPEN_AT =~ ^[0-9]+$ ]] || {
        OPEN_AT=
        printf '%s: the open pull requests are not kept this visit: %s\n' "$PROG" "$(head -1 "$T/open.err" | lib_scrub)" >&2
    }
fi
lib_parked "$T/holdings.json" "$T/counted.json" "$T/rec.json.identity" || lib_die2 "the holdings could not be counted"
# A holding paired by its topic alone with one storable row keeps that row's
# identity from now on (lib_parked's <out>.store), so the next read pairs it
# by dispatch id rather than by a topic a sibling may share. A write that
# fails is said on stderr and changes nothing this visit reports.
[ ! -s "$T/counted.json.store" ] || reading the-writes-about-holdings
while IFS= read -r line; do
    [ -n "$line" ] || continue
    w=$(printf '%s' "$line" | jq -r '.worker')
    printf '%s' "$line" | jq -c '.identity' > "$T/store-identity.json" || continue
    bash "$HERE/state-holding.sh" --session "${RS_SESSION:-$SESSION}" --topic "$w" --identity "$T/store-identity.json" \
        > /dev/null 2> "$T/store.err" \
        || printf '%s: the identity niwa lists for %s was not kept: %s\n' "$PROG" "$w" "$(head -1 "$T/store.err" | lib_scrub)" >&2
done < "$T/counted.json.store"
[ ! -s "$T/counted.json.store" ] || reading pull-requests-and-workers
# Each holding's session name, {worker: name}: the kept identity's, or the
# one this visit stored for a holding paired by its topic. The progress table
# shows it, and the manager resolves a report's sender with it
# (state-holding.sh --by-session).
jq -c -L "$HERE" -n --slurpfile c "$T/counted.json" --slurpfile s "$T/counted.json.store" 'include "state-schema";
    ([$s[] | objects | {key: (.worker // ""), value: (.identity | identity_clean | .session_name)}]
     | map(select(.value != null)) | from_entries) as $stored
    | [$c[0][] | (.worker // "") as $w
       | {key: $w, value: (((.identity // {}) | identity_clean | .session_name) // $stored[$w])}
       | select(.value != null)] | from_entries' > "$T/sessions.json" || lib_die2 "jq failed"
# The manager's own workers no holding names (worker-join.sh wj_orphans),
# from the listing the step already read: its dispatch id (NIWA_DISPATCH_ID)
# and Claude session id (CLAUDE_CODE_SESSION_ID) are what a worker's parent
# fields name. A listing that isn't good, or no id to know the manager's
# workers by, gives no orphans list (null) rather than an empty one. Display
# only: an orphan changes no count and no record cell.
echo null > "$T/orphans.json"
if [ -n "${NIWA_DISPATCH_ID:-}${CLAUDE_CODE_SESSION_ID:-}" ] && [ -n "${WJ_OWN_ROOT:-}" ]; then
    wj_listing "$WJ_OWN_ROOT" > /dev/null
    if [ "$WJ_OUTCOME" = good ]; then
        wj_orphans "$WJ_LISTING" \
            "$(jq -nc --arg d "${NIWA_DISPATCH_ID:-}" --arg s "${CLAUDE_CODE_SESSION_ID:-}" '{dispatch_id: $d, session_id: $s}')" \
            "$(jq -c --slurpfile s "$T/counted.json.store" '[.[] | {worker} + (if (.identity | type) == "object" then {identity} else {} end)]
                + [$s[] | objects | {worker, identity}]' "$T/counted.json")" > "$T/orphans.json.new" \
            && mv "$T/orphans.json.new" "$T/orphans.json" || echo null > "$T/orphans.json"
    fi
fi

# Drift: where GitHub disagrees with the record (lib_parked's refresh,
# worker-join.sh wj_pr_refresh). A merged-outside verdict the run's own merge
# explains (a Side effects merge row for that pull request at the row's
# Verified head, a merge not confirmed yet) reads same. merged-outside, and
# closed when the worker reads gone, are routed to the off-path exit, which
# closes the unit; nothing here closes or retires one.
jq -c -L "$HERE" --slurpfile r "$T/rec.json" 'include "state-schema"; '"$LIB_MERGE_ROW_JQ"'
    (($r[0].side_effects // []) | map(objects)) as $se
    | map(. as $h
        | ([(.pull_request // "") | pr_link][0]) as $p
        | if .refresh.verdict == "merged-outside" and $p != null
             and any($se[]; merge_row(($p.repo | gsub("\\."; "\\.")); $p.number; ($h.verified_head // "")))
          then .refresh.verdict = "same" else . end
        | .route = (if .refresh.verdict == "merged-outside" or (.refresh.verdict == "closed" and .liveness == "gone")
                    then "off-path" else null end))' "$T/counted.json" > "$T/counted2.json" \
    && mv "$T/counted2.json" "$T/counted.json" || lib_die2 "jq failed"
DRIFT_SESSION=${RS_SESSION:-$SESSION}
# drift_entry <text-file>: one `entry` entry, said on stderr and answered 1
# when it fails.
drift_entry() {
    bash "$HERE/state-entry.sh" --session "$DRIFT_SESSION" --kind entry --text-file "$1" > /dev/null 2> "$T/entry.err" && return
    printf '%s: the entry for a drift was not written: %s\n' "$PROG" "$(head -1 "$T/entry.err" | lib_scrub)" >&2
    return 1
}
# told_holds <unit> <pull request>: whether $T/told.json has the pair.
told_holds() { jq -e --arg u "$1" --arg p "$2" 'any(.[]; .unit == $u and .pull_request == $p)' "$T/told.json" > /dev/null 2>&1; }
# told_add <unit> <pull request>: the pair, once its entry is known to exist.
told_add() {
    jq -c --arg u "$1" --arg p "$2" '. + [{unit: $u, pull_request: $p}]' "$T/told.json" > "$T/told.new" \
        && mv "$T/told.new" "$T/told.json" && TOLD_NEW=1
}
# drift_since: the time to list the entries from. The entry that tells of a
# merge is never older than the merge, nor one that links a pull request older
# than that pull request, so the earliest of those times over the drifted rows
# (a merge the key already holds needs no entry) less an hour is before every
# entry this visit looks for. Prints nothing when any row has no such time.
drift_since() {
    local t times=()
    jq -r -L "$HERE" --slurpfile told "$T/told.json" --slurpfile l "$T/counted.json.refresh.lists" \
        --slurpfile v "$T/counted.json.refresh.views" 'include "state-schema"; . as $d
        | if .refresh.verdict == "merged-outside" then
            select(any($told[0][]; .unit == ($d.unit // "") and .pull_request == ($d.pull_request // "")) | not)
            | ([.pull_request | pr_link][0]) as $p | $v[0]["\($p.repo)#\($p.number)" | ascii_downcase].merged_at // "none"
          else
            ([.refresh.pr | pr_link][0]) as $p
            | [$l[0][$p.repo | ascii_downcase][]? | select((.number | tostring) == $p.number)][0].created // "none"
          end' "$T/drift.lines" > "$T/drift.times" 2> /dev/null || return 0
    while IFS= read -r t; do times+=("$t"); done < "$T/drift.times"
    [ "${#times[@]}" -gt 0 ] && lib_before 3600 "${times[@]}"
}
# drift_list: the record's entries since drift_since, or all of them without
# it, in $T/entries.json, read once a visit, and only by one that drifted;
# null when they can't be read.
HAVE_ENTRIES=
drift_list() {
    local since
    [ -z "$HAVE_ENTRIES" ] || return 0
    reading the-entries
    since=$(drift_since)
    bash "$HERE/state-entry.sh" --session "$DRIFT_SESSION" --list ${since:+--written-since "$since"} > "$T/entries.json" 2> "$T/entries.err" \
        || echo null > "$T/entries.json"
    HAVE_ENTRIES=1
    reading the-writes-about-holdings
}
jq -c '.[] | select(.refresh.verdict | IN("link", "replace", "merged-outside"))' "$T/counted.json" > "$T/drift.lines" \
    || lib_die2 "jq failed"
# With no session (a test run) nothing is written.
[ -n "$DRIFT_SESSION" ] || jq -r '.worker' "$T/drift.lines" > "$T/drift.unwritten" || lib_die2 "jq failed"
if [ -n "$DRIFT_SESSION" ] && [ -s "$T/drift.lines" ]; then
    TOLD_NEW=
    # Read once, and only when a holding is merged outside. A key that is
    # missing, can't be read or isn't such an array tells of no entry.
    if ! grep -q '"verdict":"merged-outside"' "$T/drift.lines" \
        || ! "$KOTO" context get "$DRIFT_SESSION" coord/merged_told.json < /dev/null 2>/dev/null \
            | jq -ce 'select(type == "array" and all(.[]; type == "object"))' > "$T/told.json"; then
        echo '[]' > "$T/told.json"
    fi
    reading the-writes-about-holdings
    while IFS= read -r line; do
        w=$(printf '%s' "$line" | jq -r '.worker')
        vd=$(printf '%s' "$line" | jq -r '.refresh.verdict')
        unit=$(printf '%s' "$line" | jq -r '.unit // ""')
        old=$(printf '%s' "$line" | jq -r '.pull_request // ""')
        if [ "$vd" = merged-outside ]; then
            # Only its entry, and only once: the cell stays for the off-path
            # exit, so every visit until then reads the same drift. The key
            # answers for an entry it holds; the rest are looked up.
            told_holds "$unit" "$old" && continue
            printf 'Holding %s (unit %s): Pull request %s merged on GitHub outside the run; the cell is unchanged and the unit goes to the off-path exit.\n' \
                "$w" "$unit" "$old" > "$T/drift-entry"
            drift_list
            # By the unit and the pull request, whichever worker held it then.
            if jq -e --arg x " (unit $unit): Pull request $old merged on GitHub outside the run; " \
                'type == "array" and any(.[]; .kind == "entry" and (.text | strings | startswith("Holding ") and contains($x)))' \
                "$T/entries.json" > /dev/null 2>&1; then
                told_add "$unit" "$old"
                continue
            fi
            # A list that can't be read writes nothing rather than repeat it.
            jq -e 'type == "array"' "$T/entries.json" > /dev/null 2>&1 || {
                printf '%s: the entries could not be listed; the merged-outside entry for %s waits for the next visit: %s\n' "$PROG" "$w" "$(head -1 "$T/entries.err" | lib_scrub)" >&2
                continue
            }
            drift_entry "$T/drift-entry" && told_add "$unit" "$old"
            continue
        fi
        # link and replace: the candidate checked as holding-link.sh checks a
        # report's pull request, then the row written through state-holding.sh.
        new=$(printf '%s' "$line" | jq -r '.refresh.pr')
        br=$(printf '%s' "$line" | jq -r '.branch // ""')
        cand=$(printf '%s' "$line" | jq -c --arg c "$new" '[.refresh.candidates[] | select(.cell == $c)][0] // empty')
        why=
        if [ -z "$cand" ] || ! lib_pr_link "$new"; then
            why="the candidate is not a pull request link"
        elif ! lib_in_scope "$LINK_REPO" "$T/holdings.json"; then
            why="$LINK_REPO is neither the host nor the repository of any holding"
        elif lib_pr_held "$LINK_REPO" "$LINK_NUM" "$w" "$T/holdings.json"; then
            why="another holding links $LINK_REPO#$LINK_NUM"
        elif [ "$(printf '%s' "$cand" | jq -r '.head_branch')" != "$br" ]; then
            why="$LINK_REPO#$LINK_NUM's head branch is not the holding's Branch"
        elif ! [[ $(printf '%s' "$cand" | jq -r '.head_oid') =~ ^[0-9a-f]{40}$ ]]; then
            why="$LINK_REPO#$LINK_NUM's head commit is not a sha"
        fi
        if [ -n "$why" ]; then
            printf '%s: %s for %s was not written: %s\n' "$PROG" "$vd" "$w" "$why" >&2
            printf "%s\n" "$w" >> "$T/drift.unwritten"
            continue
        fi
        jq -c --arg w "$w" --arg p "$new" --arg b "$(printf '%s' "$cand" | jq -r '.head_branch')" \
            --arg h "$(printf '%s' "$cand" | jq -r '.head_oid')" \
            '[.[] | select(.worker == $w)][0] // empty | .pull_request = $p | .branch = $b | .pushed_head = $h' \
            "$T/holdings.json" > "$T/drift-row.json" || lib_die2 "jq failed"
        [ -s "$T/drift-row.json" ] || { printf '%s\n' "$w" >> "$T/drift.unwritten"; continue; }
        # The entry before the row: once the row names the new pull request no
        # later visit sees the drift, so a run cut between the two would lose
        # the entry. A visit that sees the drift again, after a cut or a row
        # write that failed, finds its entry already the holding's latest of
        # these and writes only the row.
        if [ "$vd" = link ]; then
            printf 'Holding %s (unit %s): Pull request [none] -> %s; GitHub lists it as the one open pull request from its branch %s.\n' \
                "$w" "$unit" "$new" "$br" > "$T/drift-entry"
        else
            printf 'Holding %s (unit %s): Pull request %s -> %s; the linked pull request closed without a merge and this is the one open pull request from its branch %s.\n' \
                "$w" "$unit" "$old" "$new" "$br" > "$T/drift-entry"
        fi
        drift_list
        # A list that can't be read writes nothing rather than repeat it.
        jq -e 'type == "array"' "$T/entries.json" > /dev/null 2>&1 || {
            printf '%s: the entries could not be listed; the %s for %s waits for the next visit: %s\n' "$PROG" "$vd" "$w" "$(head -1 "$T/entries.err" | lib_scrub)" >&2
            printf '%s\n' "$w" >> "$T/drift.unwritten"
            continue
        }
        jq -e --rawfile x "$T/drift-entry" --arg p "Holding $w (unit $unit): Pull request " \
            '([.[] | select(.kind == "entry") | .text | select(startswith($p))] | last) == ($x | rtrimstr("\n"))' \
            "$T/entries.json" > /dev/null 2>&1 || drift_entry "$T/drift-entry"
        if ! bash "$HERE/state-holding.sh" --session "$DRIFT_SESSION" --topic "$w" --row-file "$T/drift-row.json" \
            > /dev/null 2> "$T/drift.err"; then
            printf '%s: %s for %s was not written: %s\n' "$PROG" "$vd" "$w" "$(head -1 "$T/drift.err" | lib_scrub)" >&2
            printf "%s\n" "$w" >> "$T/drift.unwritten"
        fi
    done < "$T/drift.lines"
    # Last, so the key never says more than the entries hold. A write that
    # fails costs the next visit a listing.
    if [ -n "$TOLD_NEW" ]; then
        "$KOTO" context add "$DRIFT_SESSION" coord/merged_told.json --from-file "$T/told.json" > /dev/null 2> "$T/told.err" \
            || printf '%s: coord/merged_told.json was not written, so the next visit lists the entries: %s\n' "$PROG" "$(head -1 "$T/told.err" | lib_scrub)" >&2
    fi
fi
# A link or replace whose row wasn't written leaves the holding row as it was
# (its entry may already be in the record): the facts show the stored cell,
# and the next visit tries again.
if [ -s "$T/drift.unwritten" ]; then
    jq -c --rawfile u "$T/drift.unwritten" '($u | split("\n") | map(select(. != ""))) as $ws
        | map(if (.worker | IN($ws[])) and (.refresh.verdict | IN("link", "replace"))
              then .refresh.verdict = "same" else . end)' "$T/counted.json" > "$T/counted2.json" \
        && mv "$T/counted2.json" "$T/counted.json" || lib_die2 "jq failed"
fi
# The cap and parked bound a person set in the record's Run section win over
# the session's.
lib_bounds "$T/state.json"
# The silence threshold the claim read names a held unit silent at: the Run
# section's `silent-hours` row when it has one, else claim-state.sh's 168.
SH=$(jq -r '[(.run // [])[] | select(.key == "silent-hours") | .value][0] // empty' "$T/state.json") \
    || lib_die2 "cannot read the record's Run section"
[ -z "$SH" ] || cs_set_silent_hours "$SH" || lib_die2 "the Run section's silent-hours is not a whole number from 0 to 999999"
# The test setting SHIRABE_TEST_LOGIN (claim-state.sh cs_test_login): the
# login the claim read compares against in place of the viewer's.
TEST_LOGIN=
reading the-scope-and-its-claims
TL_RC=0
TEST_LOGIN=$(cs_test_login) || TL_RC=$?
[ "$TL_RC" -le 1 ] || lib_die2 "the test setting SHIRABE_TEST_LOGIN does not match the login pattern"

# The session's login, as the claim read's viewer reads it; empty when no
# claim read ran.
LOGIN=
# claims_read <roadmap.md>: every roadmap unit that names an issue gets the
# claim fields scripts/lib/claim-state.sh's classify gives its issue's facts
# and the login, from one GraphQL read of all of them, the roadmap's own issue
# (its frontmatter `issue:`) and the viewer's login together. A read that
# fails, for one unit or for all, leaves the units it covers unreadable with
# a reason; it never stops the facts. No unit with an issue: no read.
claims_read() {
    local q vars fields k=0 ref r num rmi= perr= ok=0 err
    local re_ref='^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#([1-9][0-9]*)$'
    local args=()
    jq -r '.[] | select(.issue != null) | .issue' "$T/units.json" > "$T/claim-issues" || lib_die2 "jq failed"
    [ -s "$T/claim-issues" ] || return 0
    vars= fields='viewer { login }'
    q='state updatedAt assignees(first: 20) { pageInfo { hasNextPage } nodes { login } } closedByPullRequestsReferences(first: 20, includeClosedPrs: true) { pageInfo { hasNextPage } nodes { number url state merged updatedAt authorAssociation author { login } } } timelineItems(last: 100, itemTypes: [CROSS_REFERENCED_EVENT]) { nodes { ... on CrossReferencedEvent { source { ... on PullRequest { state updatedAt } } } } }'
    while IFS= read -r ref; do
        [[ $ref =~ $re_ref ]] || lib_die2 "a unit's issue $ref is not owner/repo#n"
        r=${BASH_REMATCH[1]} num=${BASH_REMATCH[2]}
        vars="$vars, \$o$k: String!, \$r$k: String!, \$n$k: Int!"
        fields="$fields u$k: repository(owner: \$o$k, name: \$r$k) { nameWithOwner viewerPermission issue(number: \$n$k) { $q } }"
        args+=(-f "o$k=${r%%/*}" -f "r$k=${r#*/}" -F "n$k=$num")
        k=$((k + 1))
    done < "$T/claim-issues"
    # The roadmap's own issue, its frontmatter `issue:`, is every milestone's
    # parent; one that isn't owner/repo#n is a parent that can't be read.
    rmi=$(tr -d '\r' < "$1" | awk 'NR == 1 { if ($0 != "---") exit; fm = 1; next }
        fm && $0 == "---" { exit }
        fm && /^issue:/ { s = $0; sub(/^issue:[ \t]*/, "", s); sub(/[ \t]+$/, "", s); gsub(/^["\x27]|["\x27]$/, "", s); print s; exit }')
    if [ -n "$rmi" ]; then
        if [[ $rmi =~ $re_ref ]]; then
            r=${BASH_REMATCH[1]} num=${BASH_REMATCH[2]}
            vars="$vars, \$po: String!, \$pr: String!, \$pn: Int!"
            fields="$fields parent: repository(owner: \$po, name: \$pr) { nameWithOwner issue(number: \$pn) { state assignees(first: 20) { pageInfo { hasNextPage } nodes { login } } } }"
            args+=(-f "po=${r%%/*}" -f "pr=${r#*/}" -F "pn=$num")
        else
            rmi= perr="the roadmap's frontmatter issue is not owner/repo#n"
        fi
    fi
    gh api graphql -f query="query pickClaims(${vars#, }) { $fields }" "${args[@]}" > "$T/claims-read.json" 2> "$T/claims-read.err" < /dev/null && ok=1
    err=
    if ! jq -e 'type == "object"' "$T/claims-read.json" > /dev/null 2>&1; then
        echo '{}' > "$T/claims-read.json"
        if [ "$ok" = 1 ]; then err="GitHub's answer could not be read"; else err="the claim read failed: $(lib_scrub < "$T/claims-read.err" | tr '\n' ' ')"; fi
    elif [ "$ok" != 1 ] && ! jq -e '.data | type == "object"' "$T/claims-read.json" > /dev/null 2>&1; then
        err="the claim read failed: $(lib_scrub < "$T/claims-read.err" | tr '\n' ' ')"
    fi
    jq -c --slurpfile resp "$T/claims-read.json" --arg err "$err" --arg rmi "$rmi" --arg perr "$perr" \
        --arg re "$RE_LOGIN" --arg tl "$TEST_LOGIN" --argjson now "${UNIT_CLAIM_NOW:-$(date +%s)}" "$CS_JQ_DEFS"'
        ($resp[0].data // null) as $d
        | (if $d == null then "" elif $tl != "" then $tl else ($d.viewer.login // "") end) as $vl
        | ($vl | type == "string" and test($re)) as $lok
        | def trunc: (.pageInfo.hasNextPage // false) == true;
          def badlogin: type != "string" or (test($re) | not);
          def unread($why): {claim: "unreadable", claim_reason: $why, holders: [], claim_via: "none",
                             pr_open: false, last_activity: "", age_hours: 0, silent: false};
          # The parent: null with no roadmap issue, else {state, assignees},
          # or {why} when it could not be read.
          (if $perr != "" then {why: $perr}
           elif $rmi == "" then null
           elif $d == null then {why: "the roadmap issue \($rmi) could not be read"}
           elif ($d.parent.issue // null) == null then {why: "GitHub returned no issue for the roadmap issue \($rmi)"}
           elif ($d.parent.issue.assignees | trunc) then {why: "the roadmap issue \($rmi) has more assignees than one read returns"}
           elif any($d.parent.issue.assignees.nodes[]; .login | badlogin) then {why: "GitHub returned a login that does not match the login pattern"}
           else {repo: ($d.parent.nameWithOwner // null), state: $d.parent.issue.state, assignees: [$d.parent.issue.assignees.nodes[].login]} end) as $par
        | {login: (if $lok then $vl else "" end),
           units: (reduce range(0; length) as $i ({k: 0, out: .};
            .out[$i] as $u
            | if ($u.issue // null) == null then .
              else .k as $k
              | .out[$i] += (
                  ($d // {})["u\($k)"].issue as $is
                  | if $d == null then unread(if $err != "" then $err else "the claim read failed" end)
                    elif ($lok | not) then unread("the session'"'"'s login could not be read")
                    elif $is == null then unread("GitHub returned no issue for \($u.issue)")
                    elif ($is.assignees | trunc) or ($is.closedByPullRequestsReferences | trunc)
                    then unread("\($u.issue) has more assignees or pull requests than one read returns")
                    else {repo: (($d // {})["u\($k)"].nameWithOwner // null),
                          permission: (($d // {})["u\($k)"].viewerPermission // null),
                          state: $is.state, updatedAt: $is.updatedAt,
                          assignees: [$is.assignees.nodes[].login],
                          closing: [$is.closedByPullRequestsReferences.nodes[] | {number, url, state, merged, updatedAt,
                                    association: .authorAssociation, author: (.author.login // null)}],
                          referencing: [($is.timelineItems.nodes // [])[] | .source? // empty | select(.state? == "OPEN") | {updatedAt}],
                          parent: (if $par == null or $par.why != null then null else $par end)} as $f
                      | if any(($f.assignees + [$f.closing[] | .author // empty])[]; badlogin)
                        then unread("GitHub returned a login that does not match the login pattern")
                        else ($f | classify($vl; $now) | del(.pr)) as $c
                          | if $c.claim_via == "none" and $par != null and $par.why != null
                            then unread($par.why)
                            # A take the login would write, in a repository
                            # where it cannot assign issues: not offered.
                            elif ($c.claim == "free" or ($c.claim == "own" and $c.claim_via == "roadmap")) and ($c.assignable | not)
                            then $c + {claim: "needs-assignment",
                                       claim_reason: "@\($vl) can'"'"'t assign issues in \($f.repo // ($u.issue | sub("#.*"; ""))); get \($u.issue) assigned to @\($vl) the way that repository assigns issues, then re-run"}
                            else $c end
                          | del(.assignable)
                        end
                    end)
              | .k += 1 end) | .out)}' "$T/units.json" > "$T/claims.json" 2> "$T/claims.err" \
        || lib_die2 "cannot classify the units' claims: $(lib_scrub < "$T/claims.err")"
    LOGIN=$(jq -r .login "$T/claims.json") && jq -c .units "$T/claims.json" > "$T/units.json" || lib_die2 "jq failed"
}

VERDICT=pick
if [ "$SCOPE" = roadmap ]; then
    lib_roadmap_path
    lib_default_branch || lib_die2 "cannot read $REPO's default branch"
    lib_roadmap_at "$DEFAULT_BRANCH" "$T/roadmap.md"
    case $? in
        0) ;;
        1) lib_die2 "$(lib_roadmap_where) is not on $DEFAULT_BRANCH" ;;
        *) lib_die2 "cannot read $ROADMAP_READ: $(lib_scrub < "$T/roadmap.md.err")" ;;
    esac
    lib_roadmap_features "$T/roadmap.md" > "$T/features.json" || lib_die2 "cannot parse the roadmap's features"
    # The roadmap pull requests the record holds as pending (landed.json, as
    # roadmap-status.sh --list reads them): a unit named by one has landed and
    # is never offered again, though it isn't finished for its dependents until
    # the roadmap says so.
    # covers($id; $title): a Unit cell naming the item, as its tag or as
    # `<tag>: <title>`, the tag compared by key.
    # takes_work and satisfies are the status table's (lib_roadmap_features);
    # the unit carries takes_work on roadmap/v4 only.
    # On roadmap/v4 a milestone a verdict-owed Work row names (its work
    # finished, its verdict owed) satisfies its dependents whatever its Status
    # reads, so they are offered in the pass its work finished rather than
    # once its roadmap edit lands; it takes no work itself (takes_work false,
    # done), and pick offers its verdict instead
    # (docs/designs/DESIGN-completed-verified-states.md, Decision 3). The row
    # matches by tag key, as the verdict_owed mark below does. On v1 to v3 the
    # row changes neither.
    jq -c --slurpfile h "$T/counted.json" --slurpfile l "$T/landed.json" --slurpfile st "$T/state.json" \
        --argjson v4 "$([ "$(lib_status_family "$RM_SCHEMA")" = v4 ] && echo true || echo false)" "$JQ_TAG_KEY"'
        def covers($id; $title): (tag_key == ($id | tag_key))
            or (index(": ") as $i | $i != null and (.[0:$i] | tag_key) == ($id | tag_key) and .[$i + 2:] == $title);
        (if $v4 then [($st[0].work // [])[] | select(.kind == "verdict-owed") | .item | tag_key] else [] end) as $owed
        | map(. + (if $v4 and ((.id | tag_key) as $k | $owed | any(. == $k))
                   then {satisfies: true, takes_work: false} else {} end))
        | . as $f | map(. as $u
        | ($u.takes_work | not) as $done
        | (if $done then [] else [$u.dependencies[] as $d | select(([$f[] | select(.number == $d and .satisfies)] | length) == 0) | $d] end) as $by
        | {unit: $u.id, number: $u.number, title: $u.title, status: $u.status, done: $done}
        + (if $v4 then {takes_work: $u.takes_work} else {} end)
        + {blocked: (($by | length) > 0), blocked_by: $by,
           blocker_landed: ((($u.dependencies | length) > 0) and (($by | length) == 0)),
           holding: ([$h[0][] | select(.unit | covers($u.id; $u.title))][0]
                     | if . == null then null else {worker, phase} end),
           landed: ([$l[0][] | select((.unit | tag_key) == ($u.id | tag_key)) | .pull_request][0] // null),
           issue: $u.issue})' "$T/features.json" > "$T/units.json" \
        || lib_die2 "jq failed"
    if [ "$(jq length "$T/features.json")" -gt 0 ] && jq -e 'all(.closes)' "$T/features.json" > /dev/null; then
        VERDICT=scope-complete
    fi
    claims_read "$T/roadmap.md"
    # The run's own takes (take-check.sh's coord/takes.json): a unit whose
    # issue this run saw crowded twice is `raced`, held like a unit held
    # elsewhere and not offered again in this run.
    echo '[]' > "$T/takes.json"
    if [ -n "$SESSION" ] && "$KOTO" context exists "$SESSION" coord/takes.json > /dev/null; then
        "$KOTO" context get "$SESSION" coord/takes.json > "$T/takes.json" || lib_die2 "koto context get coord/takes.json failed"
    fi
    jq -c --slurpfile tk "$T/takes.json" 'map(. as $u
        | if ($u.issue // null) != null and ([$tk[0][] | select(.issue == $u.issue and .action == "crowded")] | length) >= 2
          then . + {claim: "raced", claim_reason: "\($u.issue) was crowded twice this run; check its assignees on GitHub, then re-run"}
          else . end)' "$T/units.json" > "$T/units2.json" && mv "$T/units2.json" "$T/units.json" \
        || lib_die2 "coord/takes.json is not a JSON array"
else
    # A rotation keeps its window in record/rotation and is over by the window
    # rule: past its end date, or closed early (its record/reasoning written).
    rs_rotation_open "${RS_SESSION:-$SESSION}" "$TODAY"
    case $? in
        0) ;;
        1) VERDICT=rotation-over ;;
        3) lib_die2 "the rotation's session holds no record/rotation" ;;
        *) lib_die2 "cannot read the rotation's window (record/rotation)" ;;
    esac
    gh issue list --repo "$REPO" --state open --label "$NAME" --json number,title --limit 200 > "$T/issues.json" 2> "$T/issues.err" < /dev/null \
        || lib_die2 "cannot list $REPO's $NAME issues: $(lib_scrub < "$T/issues.err")"
    jq -c --slurpfile h "$T/counted.json" --arg r "$REPO" 'sort_by(.number) | map(. as $i
        | ("#\($i.number)") as $id
        | {unit: $id, number: $i.number, title: ($i.title | .[0:120]), status: "open", done: false,
           blocked: false, blocked_by: [], blocker_landed: false, landed: null,
           holding: ([$h[0][] | select(.unit == $id or .unit == ($r + $id))][0]
                     | if . == null then null else {worker, phase} end)})' "$T/issues.json" > "$T/units.json" \
        || lib_die2 "jq failed"
fi

# The units a person assigned (Standing rows of kind assignment), after the
# scope's own, each once: an issue is read for its title and state, and is
# done once closed; a release is done when its row ends. An issue is `#<n>`
# in the host or `<owner/repo>#<n>`; issue is {repo, number} for one, null for
# a release.
jq -c --slurpfile u "$T/units.json" --arg h "$REPO" '[(.standing // [])[] | select(.kind == "assignment") | {id: .on, standing}
    | select(.id as $i | any($u[0][]; .unit == $i or ($h + .unit) == $i) | not)
    | . + {issue: (if (.id | startswith("release ")) then null
                   else (.id | capture("^(?<repo>[^#]*)#(?<number>.*)$")) // {repo: "", number: ""}
                        | .repo |= (if . == "" then $h else . end) end)}]' "$T/state.json" > "$T/assigned.json" \
    || lib_die2 "jq failed"
jq -r '.[] | select(.issue != null) | [.id, .issue.repo, .issue.number] | @tsv' "$T/assigned.json" > "$T/assigned.tsv" || lib_die2 "jq failed"
# Every assigned issue in one GraphQL read rather than a gh issue view each
# (shirabe#840): field i<k> is the k-th issue, its owner, name and number
# passed as variables. A failed read, or an answer short of any issue (an
# error, a null node, a number other than the one asked for), fails as a
# failed gh issue view did: no unit is dropped, or read closed, for an issue
# that didn't come back. Only number, title and state are asked for, through
# issueOrPullRequest, so a row naming a pull request reads too: OPEN is open,
# CLOSED or MERGED done.
# k numbers the issues only (releases are skipped here and in assigned.tsv),
# and the jq below advances its own .k on the same rows, so field i<k> is the
# k-th issue on both sides.
GQ=() VARS= FIELDS= k=0
while IFS=$'\t' read -r id r num; do
    [[ $r =~ $RE_REPO ]] && [[ $num =~ $RE_NUM ]] || lib_die2 "cannot read assigned issue $id: it names no issue"
    VARS="$VARS, \$o$k: String!, \$r$k: String!, \$n$k: Int!"
    FIELDS="$FIELDS i$k: repository(owner: \$o$k, name: \$r$k) { issueOrPullRequest(number: \$n$k) { ... on Issue { number title state } ... on PullRequest { number title state } } }"
    GQ+=(-f "o$k=${r%%/*}" -f "r$k=${r#*/}" -F "n$k=$num")
    k=$((k + 1))
done < "$T/assigned.tsv"
if [ "$k" -gt 0 ]; then
    gh api graphql -f query="query pickAssigned(${VARS#, }) {$FIELDS }" "${GQ[@]}" > "$T/issues-read.json" 2> "$T/issues-read.err" < /dev/null \
        || lib_die2 "cannot read the assigned units: $(lib_scrub < "$T/issues-read.err")"
else
    echo '{"data": {}}' > "$T/issues-read.json"
fi
jq -c --slurpfile r "$T/issues-read.json" '
    if (($r[0].errors // []) | length) > 0 then error("the read answered with errors") else . end
    | reduce .[] as $a ({k: 0, out: []};
        if $a.issue == null then
            .out += [{unit: $a.id, number: null, title: "", status: "to release", done: false,
                      blocked: false, blocked_by: [], blocker_landed: false, landed: null, assigned: $a.standing}]
        else (($r[0].data // {})["i\(.k)"].issueOrPullRequest // null) as $n
            | if $n == null or ($n.number | tostring) != $a.issue.number or ($n.title | type) != "string"
                 or (($n.state | IN("OPEN", "CLOSED", "MERGED")) | not)
              then error("assigned unit \($a.id) did not come back") else . end
            | .out += [{unit: $a.id, number: $n.number, title: ($n.title | .[0:120]), status: ($n.state | ascii_downcase),
                        done: ($n.state == "CLOSED" or $n.state == "MERGED"), blocked: false, blocked_by: [], blocker_landed: false,
                        landed: null, assigned: $a.standing}]
            | .k += 1
        end)
    | .out[]' "$T/assigned.json" > "$T/assigned.lines" 2> "$T/assigned.err" \
    || lib_die2 "cannot read the assigned units: $(lib_scrub < "$T/assigned.err")"
jq -c -s --slurpfile u "$T/units.json" --slurpfile h "$T/counted.json" --arg r "$REPO" '$u[0] + map(. as $a
    | . + {holding: ([$h[0][] | select(.unit == $a.unit or .unit == ($r + $a.unit))][0]
                     | if . == null then null else {worker, phase} end)})' "$T/assigned.lines" > "$T/units2.json" \
    && mv "$T/units2.json" "$T/units.json" || lib_die2 "jq failed"
# Assigned work still open keeps a roadmap from reading complete.
[ "$VERDICT" = scope-complete ] && ! jq -e 'all(.done)' "$T/units.json" > /dev/null && VERDICT=pick

# The pauses, read live, for every unit and holding listed.
jq -c --slurpfile h "$T/counted.json" '[.[].unit] + [$h[0][].unit] | unique' "$T/units.json" > "$T/punits.json" || lib_die2 "jq failed"
PR_SESSION=${RS_SESSION:-$SESSION}
bash "$HERE/pause-read.sh" --standing "$T/state.json" --units "$T/punits.json" ${PR_SESSION:+--session "$PR_SESSION"} > "$T/pauses.json" 2> "$T/pauses.err" \
    || lib_die2 "pause-read.sh failed: $(lib_scrub < "$T/pauses.err")"

# Owed decision work comes before any other verdict.
if [ -n "$SESSION" ]; then
    reading the-decisions-owed
    OWED_RULE=$(bash "$HERE/decision-next.sh" --session "$SESSION" --owed pick --parsed "$T/rec.json") || lib_die2 "cannot read what the decisions are owed"
    [ "$OWED_RULE" = none ] || VERDICT="decisions $OWED_RULE"
fi

jq -n --arg scope "$SCOPE" --arg name "$NAME" --arg host "$REPO" --arg login "$LOGIN" --slurpfile u "$T/units.json" --slurpfile h "$T/counted.json" --slurpfile d "$T/decisions.json" \
    --slurpfile pz "$T/pauses.json" --slurpfile st "$T/state.json" --slurpfile sn "$T/sessions.json" --slurpfile orph "$T/orphans.json" \
    --argjson cap "$CAP" --argjson pb "$PARKED_BOUND" "$JQ_TAG_KEY$LIB_JQ_ACTIVE"'
    $pz[0] as $p
    | ($st[0].work // []) as $w
    | def row($k; $x): [$w[] | select(.kind == $k and ((.item | tag_key) == ($x | tag_key) or .item == ($host + $x)))][0];
      def parked_on($x): (row("decision"; $x) | if . == null then null else (.who | ltrimstr("decision ")) end) as $n
        | ([($d[0].entries // [])[] | select(.decision == $n)][0]) as $e
        | if $n == null then {awaiting: null, answered: null}
          elif $e != null and $e.state != "settled" then {awaiting: $n, answered: null}
          else {awaiting: null, answered: {decision: $n, outcome: ($e.outcome // "")}} end;
    {scope: $scope, name: $name, host: $host, login: $login,
     units: [$u[0][] | . + {paused: ($p.covers[.unit] // null)} + parked_on(.unit)
                     + {follow_up: (row("follow-up"; .unit) | if . == null then null else {after: .who, next: .next} end)}
                     + {verdict_owed: (row("verdict-owed"; .unit) != null)}
                     + {rework: (row("rework"; .unit) | if . == null then null else .next end)}],
     holdings: [$h[0][] | {worker, unit, phase, dispatch_status, parked, merged, stopped, liveness, reason,
         session_name: ($sn[0][.worker] // null), branch: (.branch // ""), pull_request: (if .refresh.verdict | IN("link", "replace") then .refresh.pr else .pull_request end),
         pr_state: .refresh.pr_state, is_draft: .refresh.is_draft, stale: .refresh.stale,
         conflict: (if .refresh.verdict == "conflict" then [.refresh.candidates[] | "#\(.number)"] else null end),
         route, paused: ($p.covers[.unit] // null)}
         + (if (.merged_pull_request // "") == "" then {} else {merged_pull_request} end)],
     decisions: [$d[0].entries[] | select(.state != "settled")
                 | {decision, question, state, round, verdict: (.verdict // ""), reason: (.reason // ""),
                    recommendation: (.recommendation // ""), target: (.target // ""), owed: (.owed // ""),
                    identity: ([(.source // "") | capture("^question (?<id>[^ ]+)") | .id][0])}],
     active: ([$h[0][] | select(lib_active)] | length), parked: ([$h[0][] | select(.parked)] | length),
     cap: $cap, parked_bound: $pb, pauses: $p.pauses, go_aheads: $p.go_aheads, paused_all: $p.all}
    + (if $scope == "roadmap"
       then {unpaired: [$u[0][] | select(has("issue") and .issue == null and (.done | not)) | .unit]}
       else {} end)
    + (if $orph[0] == null then {} else {orphans: $orph[0]} end)' > "$T/pick.json" || lib_die2 "jq failed"
# A milestone this run took or adopted, still assigned to the login, with no
# holding and paused in the record, is owed back (release-owed <issue>). A
# unit assigned with no holding and no pause, which a crash leaves, is not:
# it is listed for redispatch. With nothing owed, a roadmap whose every unit
# left (not done, no holding) is held elsewhere, contested, raced or
# unreadable, at least one of them by another account, has nothing free
# (nothing-free): the run waits at the hub.
if [ "$VERDICT" = pick ] && [ "$SCOPE" = roadmap ]; then
    OWED=$(jq -r --slurpfile tk "$T/takes.json" '
        [.units[] | select(.issue != null and .claim == "own" and .claim_via == "assignee" and .holding == null and .paused != null)
         | .issue as $i
         | select(([$tk[0][] | select(.issue == $i and (.action | IN("took", "adopted", "released", "kept")))] | last | .action // "") | IN("took", "adopted"))
         | $i][0] // empty' "$T/pick.json") || lib_die2 "jq failed"
    if [ -n "$OWED" ]; then
        VERDICT="release-owed ${OWED/\#//}"
    elif jq -e '[.units[] | select((.done | not) and .holding == null)] as $l
            | ($l | length) > 0
              and all($l[]; (.claim // "") | IN("held", "contested", "unreadable", "raced", "needs-assignment"))
              and any($l[]; .claim | IN("held", "contested", "raced", "needs-assignment"))' "$T/pick.json" > /dev/null; then
        VERDICT=nothing-free
    fi
fi
jq -c -L "$HERE" 'include "pick-slice"; pick_slice' "$T/pick.json" > "$T/pick_slice.json" || lib_die2 "jq failed"
if [ "$NO_SEAL" != 1 ] && [ -n "$SESSION" ]; then
    reading the-writes-of-the-facts
    "$KOTO" context get "$SESSION" coord/pick_slice.json < /dev/null 2>/dev/null | cmp -s - "$T/pick_slice.json" \
        || "$KOTO" context add "$SESSION" coord/pick_slice.json --from-file "$T/pick_slice.json" >/dev/null \
        || lib_die2 "koto context add coord/pick_slice.json failed"
fi

# open_prs_keep: coord/open_prs.json, from the refresh's lists and one more for
# each repository of the run it didn't list. An earlier value that is missing,
# can't be read or isn't an object is started again: --check then shows a name
# too many, never one too few.
open_prs_keep() {
    wj_open_prs "$T/counted.json.refresh.lists" \
        "$(jq -c --arg h "${REPO:-}" '[$h, (.[] | .repo // empty | strings)] | map(select(. != ""))' "$T/holdings.json")" "$T/open.json" || return 1
    jq -e 'length > 0' "$T/open.json" > /dev/null || return 0
    "$KOTO" context get "$OPEN_SESSION" coord/open_prs.json < /dev/null 2>/dev/null > "$T/open.was" || : > "$T/open.was"
    jq -c -n --rawfile was "$T/open.was" --slurpfile open "$T/open.json" --argjson at "$OPEN_AT" \
        '(try ($was | fromjson) catch null | if type == "object" then . else {} end)
            + ($open[0] | map_values({at: $at, open: .}))' > "$T/open.new" || return 1
    ! cmp -s "$T/open.was" "$T/open.new" || return 0
    "$KOTO" context add "$OPEN_SESSION" coord/open_prs.json --from-file "$T/open.new" < /dev/null > /dev/null
}
# Here, with every other read of the visit made, since a slow list would hold
# those up. The step's read budget counts from the refresh, so what they took
# is gone from it, and on a slow visit no list is read here: the names in those
# repositories then all stay.
if [ -n "$OPEN_AT" ]; then
    reading pull-requests-and-workers
    open_prs_keep 2> "$T/open.err" \
        || printf '%s: coord/open_prs.json was not written, so --check goes by the earlier lists: %s\n' "$PROG" "$(head -1 "$T/open.err" | lib_scrub)" >&2
    reading the-writes-of-the-facts
fi

lib_emit pick_facts "$VERDICT" coord/pick.json "$T/pick.json"
