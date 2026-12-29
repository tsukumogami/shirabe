#!/usr/bin/env bash
# state-holding.sh -- add, update or read one Holdings row by its dispatch
# topic. Agent-run; the dispatch path and reconcile change holding rows only
# through this script, so a row is never hand-edited into the record.
#
# Usage:
#   state-holding.sh --session S --topic T --row-file F    write the row
#   state-holding.sh --session S --topic T --pushed-head SHA
#                                                           set its pushed head
#   state-holding.sh --session S --topic T --identity F    set its worker identity
#   state-holding.sh --session S --topic T --result-kind pr|report
#                                                           set its result kind
#   state-holding.sh --session S --topic T --read          print the row
#   state-holding.sh --session S --topic T --check-row     exit 0 when no row
#                                                           stands for T, 1 while
#                                                           one does
#   state-holding.sh --session S --list                    print every row
#   state-holding.sh --session S --by-session NAME         print the Worker of
#                                                           the holding whose
#                                                           kept session name
#                                                           is NAME
#   state-holding.sh --session S --topic T --strand        mark it stranded
#   state-holding.sh --session S --topic T --retire        remove a stranded row,
#                                                           a merged one whose
#                                                           teardown is confirmed,
#                                                           one torn down outside
#                                                           the run whose removed
#                                                           teardown is confirmed,
#                                                           or a dispatch-failed
#                                                           one with no worker
#   state-holding.sh --session S --topic T --off-path      write the outcome
#                                                           off_path_facts read
#   state-holding.sh --session S --topic T --off-path --withdraw
#                                                           undo that write
#   state-holding.sh --session S --topic T --merge-row SHA print the Side effects
#                                                           merge row the merged
#                                                           pair at SHA drops
#   state-holding.sh --session S --topic T --not-its PR    PR, which T's messages
#                                                           name, isn't T's own
#   ... [--scope roadmap|discipline --name N --repo O/R
#        --skip-session-checks]                             (tests)
#
# The session gives the scope, name and host (coord-log.sh vars), and must
# have a found record (coord-log.sh run-facts); the override flags exist for
# tests only, with RS_SESSION naming the session that holds the record.
#
# Every mode reads the live record through state-read.sh. --read prints the
# row whose Worker equals T as one compact JSON
# object. --list prints every Holdings row as a JSON array in record order
# ([] when Holdings is None.). A write takes F holding the Holdings keys
# (unit, entry_point, mode, phase, dispatch_status, return_path, worker, repo,
# branch, verified_head, dispatched, pull_request) with worker equal to T,
# replaces the row whose Worker is T or appends it, drops deferrals already
# filed or closed when the run has dispatched, and writes the whole state
# through state-write.sh, which re-reads the target and checks provenance,
# directed transitions and repository visibility first.
#
# A row with a Verified head and a blank Pull request cell reads as merged and
# waiting for teardown (state-common.sh lib_row_merged): only the cleared
# cell after a confirmed merge writes that pair, so no other write may.
# That write, the one that turns a row linking o/r#n merged, also drops the
# Side effects merge row for o/r#n at the row's Verified head (a merge not
# confirmed added it, here or in a run this one took over), since the merge
# it waited on is now confirmed (shirabe#1824). Any other write leaves Side
# effects as it was.
#
# The same write keeps the link it clears beside the row, in
# `merged_pull_request` (shirabe#3457), so the holding still says which pull
# request it merged with. This write can't tell from the row that the merge was
# confirmed: a cell cleared by mistake for a pull request closed unmerged gives
# the same pair. So the link is kept only when this run's log holds a
# sealed MERGE_CONFIRM or MERGED_FACTS capture reading merged for that pull
# request at the row's Verified head; without one the row is written all the
# same, the key as it was, and one line on stderr says so, or says that the
# log couldn't be read. --off-path sets it to the latest merge it read when it
# writes the row (one that is the merged pair already isn't written again, so
# its key stays as it is), and --withdraw puts back what stood before.
# Only these writes change it: any other keeps it, whatever its row file says,
# so a worker that goes on to a second pull request keeps the first until the
# second one's merge is confirmed. --read and --list print it with the row.
#
# A holding also keeps its last pushed head, the pull request's head as a
# report or a link last read it (PRD R17): 40 hex, never in the row.
# --pushed-head sets it, or clears it with an empty SHA, and changes nothing
# else; a row file may carry it as `pushed_head`. --pushed-head reads no state:
# the state doesn't change, so state-write.sh --pushed-head with no state file
# rewrites only the session key that keeps the head (shirabe#1094), and refuses
# it for a topic no holding has. --read and --list print it.
#
# A holding keeps its worker's identity beside its row the same way: niwa's
# dispatch id, session name and instance name, the Claude session id and the
# workspace root it was dispatched from (state-schema.jq identity_shapes),
# which worker-join.sh pairs the holding with niwa's listing by. --identity
# sets it from F, a JSON object whose members that hold their shape replace
# the kept identity whole ({} clears it), and changes nothing else, through
# state-write.sh --identity; a row file may carry it as `identity`. --read and
# --list print it.
#
# --by-session NAME names the holding a message report came from by its
# sender's niwa session name: it prints the Worker of the one holding whose
# kept identity's `session_name` is NAME (exit 0). None is exit 1, which
# includes a holding that keeps no identity yet: the manager then names the
# topic the report itself names. Two or more is exit 3, and nothing is
# printed. NAME is compared as data (jq --arg, ==), never as a pattern, so a
# name holding regex characters matches only itself. It reads only Holdings
# and writes nothing.
# A holding also carries a result kind, `pr` (the default, never written) or
# `report` (docs/designs/current/DESIGN-coordinator-teardown-question.md, Decision 4,
# shirabe#1270): a `report` unit is one that ends with a handoff comment and no
# pull request, a spike or a survey. --result-kind sets it, or clears it back
# to `pr`, and changes nothing else; a row file may carry it as `result_kind`.
# --read and --list print it only for a `report` row. A report row's Pull
# request and Verified head cells stay blank, so it never reads as merged, and
# its teardown seals on the handoff comment alone (teardown-handoff.sh): the
# check --retire asks then confirms a `pr none` verdict, so --retire and the
# --check-row gate treat it as they treat any unit that ended with no pull
# request. A report row that gains a Pull request or a Verified head is no
# longer a report: --retire refuses it (65) until the kind is put back to `pr`.
#
# --strand marks a holding `stranded`: the coordinator's choice to dispatch its
# unit again when the worker reports by message and the quiet checks reached
# the failure branch (PRD R15; shirabe#732). Only a `dispatched` holding may be
# stranded, one whose Return path is `message` or one whose leg has ended with
# no success; any other is refused (65), since a leg-bound worker's end still
# arrives on its leg. koto says whether the leg ended: its request is closed,
# or the leg is resolved, and its result isn't a success. A success counts as
# ended once `wait` took it in (taken_legs), since it is never offered again,
# and only while GitHub doesn't read the unit's pull request merged. A request
# koto can't show refuses too. dispatch-worker.sh ends the leg and strands the row
# when it hands a stopped worker's unit on (shirabe#3259), and it treats a
# stranded topic as it treats a failed one: the unit goes out again under a
# new topic whose brief input names this topic in `continues`; its brief names
# this row's branch and last pushed head, and --retire removes this row once
# the new worker is dispatched. A dispatch that doesn't name it in `continues`
# leaves it, even on the same unit (shirabe#1588). A report
# that later arrives from the retired topic matches no holding and is refused.
#
# --retire also removes a merged holding (lib_row_merged) at destroy, once
# `teardown-pass.sh check --session S --topic T` confirms the run's done
# teardown pass for T: one the pass tore down itself (shirabe#1148) or one torn
# down outside it, `removed yes` (shirabe#1593). Stranding isn't the way for
# one, since nothing would take its row over. The check is read-only;
# STATE_HOLDING_TEARDOWN_PASS names a stand-in for it (tests).
#
# A unit torn down outside the run's land path keeps a row that may never read
# as merged: a person who merged its pull request by hand left the row
# `dispatched`, with no Verified head (shirabe#1196). So --retire asks the
# check of every row that isn't stranded or dispatch-failed, merged or not, and
# when it confirms a removed teardown (its reason starts `removed outside the
# run: `, the marker teardown-pass.sh check prints only for a `removed yes`
# verdict) the row goes whatever its cells say. The record keeps no history of
# a removed row, and nothing else says the teardown wasn't the run's own, so
# that retirement is also told as an `entry` entry naming the topic. Without
# the marker only a merged row goes. --retire refuses (65) a row the check
# doesn't confirm, and an unmerged one whose confirmed teardown isn't a
# removed one, with the check's reason. Before it retires a row through the
# marker it reads the unit's pull requests through unit-prs.sh (the row's own
# and every one from its branch in its repository): one still open or a draft
# is refused (65), naming it, since a unit with open work isn't finished
# whatever happened to its worker; a read that can't rule one out exits 2.
#
# A leg-bound holding retired through that marker (Return path `leg
# <req>:<leg>`), its worker removed outside the run before or after anything
# merged (shirabe#1833), also has its leg released: once the write succeeds,
# `koto request abandon-request <req>` (KOTO_BIN names koto, as for every
# koto call here). A refused write abandons nothing. The entry adds that the
# pull request had not merged, when the check's reason ends `no pull request
# of it merged` (a `pr none` verdict), and that the retirement released its
# leg. An abandon that fails doesn't undo the
# retirement: it is said on stderr and in the entry, with the command to
# finish it, and the exit is still 0.
#
# --retire also removes a holding whose unit ended with no pull request
# (shirabe#1075): a report-only unit, or a worker stopped before it pushed.
# The check confirms its teardown with a reason that ends `; no pull request
# of it merged` (a `pr none` verdict), and the row goes, merged or not, with an
# entry saying the unit ended with no pull request merged and its handoff
# comment is on its issue. A leg-bound one has its leg released as above.
# Whenever the check's reason carries `; handoff <url>`, the abandon's
# rationale names that link.
#
# --retire also removes a `dispatch-failed` holding (shirabe#1612): a launch
# that failed leaves its row, and once the run has moved past the dispatch state
# for that topic (a run continued by a takeover, say) nothing else removes it,
# while pick still counts it against the cap. It goes only when no worker exists
# for its topic: niwa's listing reads its worker gone (worker-join.sh
# wj_liveness, the holding paired by its kept identity, the cap count's
# reading), and no
# Claude job under DC_CLAUDE_HOME (default $HOME/.claude) whose name is the
# topic's session name is unfinished (dc_job_finished). A job state file with
# no string name is ruled out only by what it carries itself (shirabe#1937):
# it has finished (dc_job_finished, with the file's own pid checked), or its
# cwd lies in an instance niwa lists for a session other than the topic's. One
# that isn't JSON, or that neither fact places, refuses too, since it can't be
# ruled out. Either one found refuses the retire (65) with what was found; a
# listing that can't be read (failed, invalid, timed out, or two rows pairing),
# or no workspace root to read it from, exits 2 with nothing written: the
# worker can't be ruled out. Both checks
# see only this host: the niwa listing of the workspace the current directory
# is in, and the jobs under DC_CLAUDE_HOME. NIWA names a stand-in for niwa
# (tests).
# Its removal is also told as an `entry` entry naming the topic; when the row
# was removed but the entry wasn't written, it exits 14 with the entry's text,
# as it does for a holding torn down outside the run.
#
# A retirement can be cut after the row is gone and before its leg is released
# or its entry written. So --retire first keeps what is still owed, in context
# key coord/retired/<topic>.json ({owed, at, row, check, outside_text,
# nopr_end, offpath_end, entry}), and sets its `owed` to false at the end. A
# retirement with nothing to do after the row (no leg to release, no entry)
# writes `owed` false at once, and nothing at the end. Run again with no row
# for T: `owed` true finishes what is left (the request is abandoned only
# while it is still open, the entry written only when it isn't there), and
# `owed` false, a unit this run already retired, exits 0 and writes nothing,
# unless a cut inside the record's write left its mark, which it writes again
# to clear. With no trace T was never retired here, and is refused (65).
#
# --off-path is the manager's one write at `record` after off_path_facts
# (docs/designs/current/DESIGN-cf2-off-path-exit.md). It reads the facts the latest
# visit to off_path_facts stored, only through their key seal (unit-prs.sh
# up_sealed_facts), and refuses (65) a capture from an earlier visit, one
# whose unit isn't T, or a T that isn't teardown_topic. It re-reads the unit's
# pull requests through unit-prs.sh, from the repository, branch and cell the
# facts name, and refuses (65) without writing anything when GitHub no longer
# gives the captured outcome or any pull request it rests on changed (a new
# one, a state, a draft flag, a merge commit, or whether that is on the
# default branch), or when the row's Pull request and Verified head cells are
# no longer the ones the check read, or when a decision the facts cite no
# longer holds (unit-prs.sh up_decision_check). Then, for
# `landed`, it writes the row's merged pair, the pair a merge_confirm landing
# writes: the Pull request cell blank and the Verified head the head GitHub
# merged, of the latest merge by merge time (dropping the Side effects merge
# row at that head, as that write does); for `ended` and `handled`, nothing
# merged onto the default branch, the row keeps its cells. And it writes the
# `off-path` entry,
#
#   off-path <unit>: <landed|ended|handled>; merged: <repo>#<n> <sha> by
#   <login>[, ...]|none; closed: <repo>#<n>[ into <base>][, ...]|none;
#   instance: <present|gone>; reason: <text>[; decided by ...]
#
# the one kind state-entry.sh takes only from here. --retire takes a row
# that isn't merged once its unit's latest off-path entry closed it as ended
# or handled, re-reading its pull requests and refusing (65) one open or one
# merged onto the default branch since. The row and the entry are
# two keys: when the row was written and the entry wasn't, it exits 14, and a
# run again finds the row already written, writes only the entry, and prints
# nothing new when the entry is there too. That run re-reads GitHub first, as
# the first one did, so a pull request that changed in between leaves no
# entry (65). --off-path needs --session. It also refuses (65) a capture
# already withdrawn (below), and, for `landed`, a Side effects merge row at
# the merged head that is no longer the one the check read
# (prior.merge_row), so a withdrawal can always put back what it dropped.
#
# --off-path --withdraw undoes that write when record's check then found it
# stale (a pull request changed between the write and the check, so the run
# went to record_conflict; docs/designs/current/DESIGN-cf2-off-path-exit.md). It reads
# the same key-sealed capture, refusing (65) one from an earlier visit or one
# whose unit isn't T, but reads neither GitHub (GitHub is what changed) nor
# teardown_topic (record's conflict arm has just cleared it). When T's row
# holds the pair the write put there, it puts back the Pull request and
# Verified head cells the check read (prior.pr_cell, prior.verified_head), the
# merged pull request the row kept then (prior.merged_pull_request) and
# the Side effects merge row the write dropped (prior.merge_row, at its old
# position), and appends one entry, `off-path <unit>: withdrawn`, written
# like the off-path entry; for `ended` and `handled` the cells never moved,
# so only the entry is appended. A row that is neither the cells the check
# read nor the written pair is refused (65) with nothing written. A capture
# with nothing written for it (no off-path entry and the cells as read), or
# one already withdrawn, changes nothing and exits 0, so it can be run again.
# It removes no entry. A row put back whose entry wasn't written exits 14;
# running it again writes only the entry.
#
# --merge-row SHA prints, as one compact JSON value, the Side effects merge
# row the merged pair at SHA would drop for T (LIB_MERGE_ROW_JQ, the pull
# request T's cell links): {at: <its index in Side effects>, row: {...}}, or
# null when there is none or the cell links no pull request. It writes
# nothing; off-path-facts.sh keeps it as prior.merge_row. Two such rows
# refuse (65): no write could tell which one to put back.
#
# --not-its sets aside a pull request (or an issue) T's worker named that isn't
# its own, so wait-watch.sh --check stops naming it for T (shirabe#3452). PR is
# its URL, `owner/repo#n` or a Markdown link (state-common.sh lib_pr_ref). It
# adds {worker, repo, number} to the context key coord/not_its.json, an array,
# and changes nothing in the record. It hides the name for T alone, and a
# pull request passed as `pull_request` is linked all the same. A pair already
# there writes nothing. Refused (65): a PR of another shape, and a T no holding
# has.
#
# --check-row is the gate on destroy's `destroyed` evidence
# (docs/designs/current/DESIGN-coordinator-teardown-question.md, shirabe#2209): it
# prints `no holding row for T` and exits 0 once the unit's row is gone, and
# prints `the holding row for T still stands` and exits 1 while it stands, so
# `destroyed` is accepted only after `--retire`. A record that can't be read
# is exit 2 and never reads as gone.
#
# Exit codes: 0 written (prints the session holding the record) or printed; 1
# no row for the topic (--read and --merge-row only; --check-row: the row
# stands), or no holding keeps the session name (--by-session); 3 two or more
# holdings keep it (--by-session); 2 a read failed, --retire's teardown
# check couldn't run, its worker listing couldn't be read, or its trace
# (coord/retired/<topic>.json) couldn't be kept or isn't one it wrote; 10 refused (no found
# record, the session holds no record of this scope, provenance, a directed
# transition, or a writing session that isn't the record's driver); 12 the record changed
# between this script's read and its write (record-changed: run it again); 11
# the write failed; 14 a dispatch-failed row, or one torn down outside the run,
# was removed but its entry wasn't written, or an --off-path row was written,
# or a --withdraw row put back, but its entry wasn't; 64 usage; 65 the row was refused
# (the reason on stderr).
#
# The record is read through state-read.sh; the record is written only in
# state-write.sh. The two other context keys here, coord/retired/<topic>.json
# and coord/not_its.json, aren't part of it.
set -uo pipefail

PROG=state-holding
HERE=$(cd "$(dirname "$0")" && pwd)
SESSION= SCOPE= NAME= REPO= TOPIC= ROWFILE= MODE= PUSHED= IDFILE= ROW_IDENTITY=0 OUTSIDE_TEXT= MERGED=0 NOPR_END=0 OFFPATH_END=
SKIP_CHECKS=0 WITHDRAW=0 MR_SHA= BYSESSION= KIND= NOT_ITS=

usage() { sed -n '/^# Usage:/,/^# The session gives/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }

# sh_strip_path <path>: the path without trailing slashes, when it is
# absolute, isn't the root, and has no . or .. component; else it fails.
sh_strip_path() {
    local p=$1
    p=${p%"${p##*[!/]}"}
    case "$p" in /?*) ;; *) return 1 ;; esac
    case "$p/" in */./* | */../*) return 1 ;; esac
    printf '%s\n' "$p"
}

# sh_other_roots <ws-root> <topic>: the root path of every instance niwa lists
# whose session name is a string that isn't the topic's, one per line. An
# instance with no session name could be the topic's half-built one, so it
# isn't listed. Fails when the listing can't be read.
sh_other_roots() {
    local list name path
    list=$(cd "$1" && "${NIWA:-niwa}" list --json) || return 1
    printf '%s' "$list" | jq -e 'type == "array"' > /dev/null 2>&1 || return 1
    printf '%s' "$list" | jq -r '.[] | select(type == "object" and (.session_name | type) == "string" and (.path | type) == "string") | [.session_name, .path] | @tsv' |
        while IFS='	' read -r name path; do
            dc_session_matches "$2" "$name" && continue
            sh_strip_path "$path" || true
        done
}

# sh_in_roots <cwd> <roots>: the cwd is one of the roots, or lies below one.
sh_in_roots() {
    local cwd root
    cwd=$(sh_strip_path "$1") || return 1
    while IFS= read -r root; do
        [ -n "$root" ] || continue
        [ "$cwd" = "$root" ] && return 0
        case "$cwd" in "$root"/*) return 0 ;; esac
    done <<< "$2"
    return 1
}

# sh_since <time>: an hour before it, to list the entries from; the time itself
# when it can't be reckoned with.
sh_since() { lib_before 3600 "$1" || printf '%s\n' "$1"; }
# sh_entries <out>: the run's entries written since an hour before the
# OFF_PATH_FACTS capture (UP_CAP_TIME), as state-entry.sh --list prints them.
# sh_have_entry takes none stamped before the capture, and an entry is stamped
# before it is written, so the ones left out unread can't be what it looks for.
# This keeps the read, which runs before the GitHub reads and under their
# limit, from growing with the record.
sh_entries() {
    bash "$HERE/state-entry.sh" --session "$SESSION" --list --written-since "$(sh_since "$UP_CAP_TIME")" > "$1" \
        || lib_die2 "the entries can't be listed"
}
# sh_have_entry <entries-file> <text>: an `off-path` entry with exactly this
# text stamped at or after the OFF_PATH_FACTS capture (UP_CAP_TIME, cut to
# the second the stamp keeps), so one written for an earlier capture of the
# same unit never counts for this one.
sh_have_entry() {
    jq -e --arg x "$2" --arg c "${UP_CAP_TIME:0:19}Z" \
        'any(.[]; .kind == "off-path" and .text == $x and (.stamp // "") >= $c)' "$1" > /dev/null
}

# sh_offpath_end <entries-file>: the outcome in the latest `off-path` entry for
# $TOPIC there, "" with none.
sh_offpath_end() {
    jq -r --arg p "off-path $TOPIC: " \
        '[.[] | select(.kind == "off-path" and (.text | type) == "string" and (.text | startswith($p)))]
         | last // {} | .text // "" | ltrimstr($p) | split(";")[0]' "$1"
}
# sh_offpath_checked: when this session's log shows off_path_facts last read
# $TOPIC, "" when it doesn't show it.
sh_offpath_checked() {
    [ -n "$RETIRE_S" ] || return 0
    bash "$HERE/coord-log.sh" captures --session "$RETIRE_S" --name OFF_PATH_FACTS 2> /dev/null \
        | jq -rs --arg t "$TOPIC" '[.[] | select(((.value // "") | tostring | split(" "))[1] == $t) | .timestamp | strings] | last // ""' 2> /dev/null
}

# sh_merge_confirmed <number> <sha>: whether this run confirmed that pull
# request merged from that head, by a capture the engine wrote and its own
# seal holds (at any visit: a confirmed merge stays one). Returns 0 confirmed;
# 1 the log was read and holds no such capture; 2 the log couldn't be read, so
# a confirmation in it can't be ruled out.
sh_merge_confirmed() {
    local s=${SESSION:-${RS_SESSION-}} pair all vals v rc failed=0
    [ -n "$s" ] || return 2
    for pair in "merge_confirm MERGE_CONFIRM" "merged_facts MERGED_FACTS"; do
        all=$(bash "$HERE/coord-log.sh" captures --session "$s" --name "${pair#* }" 2> /dev/null)
        rc=$?
        [ "$rc" -ne 1 ] || continue
        [ "$rc" -eq 0 ] || { failed=1; continue; }
        vals=$(printf '%s\n' "$all" | jq -r --arg t "merged $1 $2 sealed:" '.value | strings | select(startswith($t))') \
            || { failed=1; continue; }
        while IFS= read -r v; do
            [ -n "$v" ] || continue
            bash "$HERE/coord-log.sh" check --session "$s" --state "${pair% *}" --sealed "$v" --any-visit > /dev/null 2>&1
            rc=$?
            [ "$rc" -ne 0 ] || return 0
            [ "$rc" -eq 1 ] || failed=1
        done <<< "$vals"
    done
    [ "$failed" -eq 0 ] || return 2
    return 1
}

while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --scope) [ $# -ge 2 ] || usage; SCOPE=$2; shift 2 ;;
        --name) [ $# -ge 2 ] || usage; NAME=$2; shift 2 ;;
        --repo) [ $# -ge 2 ] || usage; REPO=$2; shift 2 ;;
        --topic) [ $# -ge 2 ] || usage; TOPIC=$2; shift 2 ;;
        --row-file) [ $# -ge 2 ] || usage; [ -z "$MODE" ] || usage; MODE=write; ROWFILE=$2; shift 2 ;;
        --pushed-head) [ $# -ge 2 ] || usage; [ -z "$MODE" ] || usage; MODE=pushed; PUSHED=$2; shift 2 ;;
        --identity) [ $# -ge 2 ] || usage; [ -z "$MODE" ] || usage; MODE=identity; IDFILE=$2; shift 2 ;;
        --read) [ -z "$MODE" ] || usage; MODE=read; shift ;;
        --check-row) [ -z "$MODE" ] || usage; MODE=checkrow; shift ;;
        --result-kind) [ $# -ge 2 ] || usage; [ -z "$MODE" ] || usage; MODE=kind; KIND=$2; shift 2 ;;
        --list) [ -z "$MODE" ] || usage; MODE=list; shift ;;
        --by-session) [ $# -ge 2 ] || usage; [ -z "$MODE" ] || usage; MODE=bysession; BYSESSION=$2; shift 2 ;;
        --strand) [ -z "$MODE" ] || usage; MODE=strand; shift ;;
        --retire) [ -z "$MODE" ] || usage; MODE=retire; shift ;;
        --off-path) [ -z "$MODE" ] || usage; MODE=offpath; shift ;;
        --withdraw) WITHDRAW=1; shift ;;
        --merge-row) [ $# -ge 2 ] || usage; [ -z "$MODE" ] || usage; MODE=mergerow; MR_SHA=$2; shift 2 ;;
        --not-its) [ $# -ge 2 ] || usage; [ -z "$MODE" ] || usage; MODE=notits; NOT_ITS=$2; shift 2 ;;
        --skip-session-checks) SKIP_CHECKS=1; shift ;;
        *) usage ;;
    esac
done
# --withdraw qualifies --off-path only: the undo of that one write.
if [ "$WITHDRAW" = 1 ]; then
    [ "$MODE" = offpath ] || usage
    MODE=withdraw
fi
case "$MODE" in
    write) [ -n "$TOPIC" ] && [ -r "$ROWFILE" ] || usage ;;
    identity) [ -n "$TOPIC" ] && [ -r "$IDFILE" ] || usage ;;
    pushed|read|checkrow|strand|retire|notits) [ -n "$TOPIC" ] || usage ;;
    kind) [ -n "$TOPIC" ] && [[ $KIND =~ ^(pr|report)$ ]] || usage ;;
    mergerow) [ -n "$TOPIC" ] && [[ $MR_SHA =~ ^[0-9a-f]{40}$ ]] || usage ;;
    offpath|withdraw) [ -n "$TOPIC" ] && [ -n "$SESSION" ] && [ -z "$SCOPE$NAME$REPO" ] || usage ;;
    list) [ -z "$TOPIC" ] || usage ;;
    bysession) [ -z "$TOPIC" ] && [ -n "$BYSESSION" ] || usage ;;
    *) usage ;;
esac
if [ "$MODE" = offpath ] || [ "$MODE" = withdraw ] || [ "$MODE" = retire ]; then
    # board-lib.sh sources state-common.sh, and adds the bounded GitHub read
    # unit-prs.sh reads the unit's pull requests with (--off-path's re-read,
    # and --retire's check for an open one). --withdraw reads no GitHub, but
    # takes the sealed facts and the entry text through unit-prs.sh.
    . "$HERE/board-lib.sh"
    . "$HERE/unit-prs.sh"
else
    . "$HERE/state-common.sh"
fi
# The topic is a Worker cell: the dispatch-topic shape.
if [ -n "$TOPIC" ] && ! [[ $TOPIC =~ $RE_TOPIC ]]; then usage; fi
lib_facts
lib_run_found || { echo "$PROG: refused: the run has no found record" >&2; exit 10; }

if [ "$MODE" = notits ]; then
    lib_pr_ref "$NOT_ITS" || { echo "$PROG: refused: --not-its takes a pull request as its URL, owner/repo#n or a Markdown link to it, not $(lib_scrub <<< "$NOT_ITS")" >&2; exit 65; }
    # For core_lock. Only in this mode, since the check scripts run --list and
    # nothing they run may source the write core.
    . "$HERE/state-write-core.sh"
fi

if [ "$MODE" = pushed ] || [ "$MODE" = identity ]; then
    if [ "$MODE" = pushed ]; then set -- --pushed-head "$TOPIC" "$PUSHED"; else set -- --identity "$TOPIC" "$IDFILE"; fi
    [ -n "$SESSION" ] && set -- "$@" --session "$SESSION"
    if [ "$OVERRIDE" = 1 ]; then
        set -- "$@" --scope "$SCOPE" --name "$NAME" --repo "$REPO"
        [ "$SKIP_CHECKS" = 1 ] && set -- "$@" --skip-session-checks
    fi
    exec bash "$HERE/state-write.sh" "$@"
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/state-holding.XXXXXX") || lib_die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT

# A retirement's trace, one context key per topic: written before the row goes,
# with what is still owed after it, and marked paid once nothing is.
RETIRE_S=${RS_SESSION:-$SESSION} RETIRE_KEY="coord/retired/$TOPIC.json" RETIRE_RESUMED=0 RETIRE_ROW_GONE=0
# strand_leg_ended <return path> <row>: 0 when koto shows the leg
# `leg <request>:<leg>` ended and nothing can arrive on it any more: with no
# success, or with one `wait` already took in (taken_legs, wait-target.sh)
# while the unit's pull request isn't merged. STRAND_WHY says why not, when
# there's more to say than that.
STRAND_WHY=""
strand_leg_ended() {
    local rp=${1#leg } view
    case "$rp" in "$1" | -* | *[!a-z0-9_:-]*) return 1 ;; ?*:?*) ;; *) return 1 ;; esac
    view=$("$KOTO" request get "${rp%%:*}" < /dev/null 2> /dev/null) || return 1
    jq -e --arg l "${rp#*:}" '(.request // .) as $r | $r.legs[$l] as $g
        | $g != null and (($r.request_state // "open") != "open" or $g.disposition == "resolved")' <<< "$view" > /dev/null 2>&1 || return 1
    jq -e --arg l "${rp#*:}" '(.request // .).legs[$l].result.status == "success"' <<< "$view" > /dev/null 2>&1 || return 0
    "$KOTO" context get "$RETIRE_S" taken_legs < /dev/null > "$T/taken" 2> /dev/null && grep -Fqx -- "$rp" "$T/taken" || return 1
    STRAND_WHY=$(. "$HERE/board-lib.sh"; . "$HERE/unit-prs.sh"; up_merged_now "$2"; rc=$?; printf '%s' "$UP_WHY"; exit "$rc")
    case $? in
        1) STRAND_WHY=""; return 0 ;;
        0) STRAND_WHY="its pull request $STRAND_WHY is merged" ;;
        *) STRAND_WHY="whether its pull request is merged can't be told: $STRAND_WHY" ;;
    esac
    return 1
}
retire_keep() { "$KOTO" context add "$RETIRE_S" "$RETIRE_KEY" --from-file "$T/retired.json" < /dev/null > /dev/null; }
# retire_done: nothing is owed. A trace that can't be marked is said and
# changes nothing else: the next run finds each step done and marks it. A
# trace that already says so is left as it is.
retire_done() {
    jq -e '.owed == true' "$T/retired.json" > /dev/null 2>&1 || return 0
    { jq -c '.owed = false' "$T/retired.json" > "$T/retired.next" && mv "$T/retired.next" "$T/retired.json" && retire_keep; } \
        || echo "$PROG: the holding was retired, but $RETIRE_KEY couldn't be marked so" >&2
}
# retire_leg_closed <request>: whether this host's open requests no longer hold
# it. A list that can't be read says no, and the abandon is asked.
retire_leg_closed() {
    "$KOTO" request list --state open < /dev/null > "$T/open-requests.json" || return 1
    jq -e --arg r "$1" '(.requests | type) == "array" and all(.requests[]; .request_id != $r)' "$T/open-requests.json" > /dev/null
}

# --read and --list print Holdings alone, so they read that one section; a
# write's mode reads the whole record it writes back (shirabe#1315).
case "$MODE" in read|list|bysession|checkrow|notits) FIELDS=holdings ;; mergerow) FIELDS="holdings side_effects" ;; *) FIELDS= ;; esac
rs_record "$T/parsed.json" "$FIELDS"
case $? in
    0) ;;
    65) echo "$PROG: refused: $(lib_record_name) doesn't read back as a $SCOPE record for $NAME:" >&2; lib_scrub < "$T/parsed.json.err" >&2; echo >&2; exit 10 ;;
    4) lib_scrub < "$T/parsed.json.err" >&2; exit 10 ;;
    12) lib_scrub < "$T/parsed.json.err" >&2; exit 12 ;;
    *) lib_die2 "cannot read the record: $(lib_scrub < "$T/parsed.json.err" | head -1)" ;;
esac

# Each holding's pushed head, {worker: sha}, kept beside the row (the seam's
# <out>.pushed); {} when none is kept.
[ -s "$T/parsed.json.pushed" ] || echo '{}' > "$T/parsed.json.pushed"
# And each holding's worker identity, {worker: identity}, the same way.
[ -s "$T/parsed.json.identity" ] || echo '{}' > "$T/parsed.json.identity"
case "$MODE" in
read)
    ROW=$(jq -c --arg t "$TOPIC" --slurpfile p "$T/parsed.json.pushed" --slurpfile i "$T/parsed.json.identity" \
        '[.holdings[] | select(.worker == $t) | if $p[0][$t] then . + {pushed_head: $p[0][$t]} else . end
          | if $i[0][$t] then . + {identity: $i[0][$t]} else . end][0] // empty' "$T/parsed.json")
    [ -n "$ROW" ] || exit 1
    printf '%s\n' "$ROW"
    exit 0
    ;;
checkrow)
    if jq -e --arg t "$TOPIC" 'any(.holdings[]; .worker == $t)' "$T/parsed.json" >/dev/null 2>&1; then
        echo "the holding row for $TOPIC still stands"
        exit 1
    fi
    jq -e '.holdings | type == "array"' "$T/parsed.json" >/dev/null 2>&1 || lib_die2 "the record's Holdings can't be read"
    echo "no holding row for $TOPIC"
    exit 0
    ;;
list)
    jq -c -L "$HERE" --slurpfile p "$T/parsed.json.pushed" --slurpfile i "$T/parsed.json.identity" \
        'include "state-schema"; holdings_list | map(.worker as $w | if $p[0][$w] then . + {pushed_head: $p[0][$w]} else . end
            | if $i[0][$w] then . + {identity: $i[0][$w]} else . end)' "$T/parsed.json"
    exit 0
    ;;
bysession)
    # The Workers whose kept session name is NAME, compared as data.
    jq -c -L "$HERE" --arg n "$BYSESSION" --slurpfile i "$T/parsed.json.identity" \
        'include "state-schema"; [(.holdings // [])[] | objects | .worker // empty | strings
            | select((($i[0][.] // {}) | identity_clean | .session_name) == $n)] | unique' \
        "$T/parsed.json" > "$T/by.json" || lib_die2 "jq failed"
    case "$(jq length "$T/by.json")" in
        0) exit 1 ;;
        1) jq -r '.[0]' "$T/by.json" ;;
        *) echo "$PROG: $(jq length "$T/by.json") holdings keep that session name: $(jq -r 'join(", ")' "$T/by.json")" >&2; exit 3 ;;
    esac
    exit 0
    ;;
mergerow)
    # The row the merged pair at MR_SHA would drop, with its index, so a
    # withdrawal can put it back where it stood (off-path-facts.sh keeps it
    # as prior.merge_row). The same match the drop uses (LIB_MERGE_ROW_JQ).
    ROW=$(jq -c --arg t "$TOPIC" '[.holdings[] | select(.worker == $t)][0] // empty' "$T/parsed.json")
    [ -n "$ROW" ] || exit 1
    if ! lib_pr_link "$(jq -r '.pull_request // ""' <<< "$ROW")"; then
        echo null
        exit 0
    fi
    jq -c --arg re "$(lib_re_repo "$LINK_REPO")" --arg pr "$LINK_NUM" --arg sha "$MR_SHA" \
        "$LIB_MERGE_ROW_JQ"' [(.side_effects // []) | to_entries[] | select(.value | merge_row($re; $pr; $sha)) | {at: .key, row: .value}]' \
        "$T/parsed.json" > "$T/mr.json" || lib_die2 "jq failed"
    case "$(jq length "$T/mr.json")" in
        0) echo null ;;
        1) jq -c '.[0]' "$T/mr.json" ;;
        *) echo "$PROG: refused: Side effects holds $(jq length "$T/mr.json") merge rows for $LINK_REPO#$LINK_NUM at $MR_SHA (rows $(jq -r 'map(.at) | join(", ")' "$T/mr.json")); repair the record to one" >&2
           exit 65 ;;
    esac
    exit 0
    ;;
notits)
    jq -e --arg t "$TOPIC" 'any((.holdings // [])[]; .worker == $t)' "$T/parsed.json" > /dev/null \
        || { echo "$PROG: refused: no holding's Worker is $TOPIC" >&2; exit 65; }
    lib_write_guard
    NI_S=${RS_SESSION:-$SESSION} NI_KEY=coord/not_its.json
    core_lock "$NI_S"
    rs_key "$NI_S" "$NI_KEY" "$T/not-its.json"
    case $? in
        0) jq -e 'type == "array"' "$T/not-its.json" > /dev/null 2>&1 || lib_die2 "$NI_S's $NI_KEY isn't a list; read it with koto context get" ;;
        1) echo '[]' > "$T/not-its.json" ;;
        *) lib_die2 "cannot read $NI_S's $NI_KEY: $(lib_scrub < "$T/not-its.json.err" | head -1)" ;;
    esac
    jq -c --arg t "$TOPIC" --arg r "$LINK_REPO" --argjson n "$LINK_NUM" '{worker: $t, repo: ($r | ascii_downcase), number: $n} as $new
        | if any(.[]; . == $new) then empty else . + [$new] end' "$T/not-its.json" > "$T/not-its.new" || lib_die2 "jq failed"
    if [ -s "$T/not-its.new" ]; then
        "$KOTO" context add "$NI_S" "$NI_KEY" --from-file "$T/not-its.new" < /dev/null > /dev/null 2> "$T/not-its.err" \
            || { echo "$PROG: the $NI_KEY write failed: $(lib_scrub < "$T/not-its.err" | head -1)" >&2; exit 11; }
    fi
    printf '%s\n' "$NI_S"
    exit 0
    ;;
kind)
    ROW=$(jq -c --arg t "$TOPIC" '[.holdings[] | select(.worker == $t)][0] // empty' "$T/parsed.json")
    [ -n "$ROW" ] || { echo "$PROG: refused: no holding's Worker is $TOPIC" >&2; exit 65; }
    if [ "$KIND" = report ]; then
        # A unit with a pull request or a verified head expects one: it can't
        # be turned into a report.
        jq -e '((.pull_request // "") == "") and ((.verified_head // "") == "")' <<< "$ROW" > /dev/null \
            || { echo "$PROG: refused: $TOPIC's row links a pull request or holds a verified head, so the unit isn't a report" >&2; exit 65; }
    fi
    jq --arg t "$TOPIC" --arg k "$KIND" '.holdings |= map(if .worker == $t then (if $k == "pr" then del(.result_kind) else . + {result_kind: $k} end) else . end)' \
        "$T/parsed.json" > "$T/next.json" || lib_die2 "jq failed"
    ;;
strand|retire)
    ROW=$(jq -c --arg t "$TOPIC" '[.holdings[] | select(.worker == $t)][0] // empty' "$T/parsed.json")
    if [ -z "$ROW" ] && [ "$MODE" = retire ]; then
        # No row: a unit this run already retired, one whose retirement was
        # cut after its row went, or one that was never held (no trace).
        rs_key "$RETIRE_S" "$RETIRE_KEY" "$T/retired.json"
        case $? in
            0) RETIRE_OWED=$(jq -r '.owed | if type == "boolean" then . else error("owed") end' "$T/retired.json" 2> /dev/null) \
                   || lib_die2 "$RETIRE_KEY isn't the retirement trace this script writes" ;;
            1) RETIRE_OWED= ;;
            *) lib_die2 "cannot read $RETIRE_KEY: $(lib_scrub < "$T/retired.json.err" | head -1)" ;;
        esac
        if [ "$RETIRE_OWED" = false ]; then
            rs_key "$RETIRE_S" record/meta "$T/retired.meta" || lib_die2 "cannot read record/meta"
            if ! jq -e '.pending == true' "$T/retired.meta" > /dev/null; then
                printf '%s\n' "$RETIRE_S"
                exit 0
            fi
            # Cut inside the record's write: written again below, as an owed
            # retirement is; the leg and entry steps after it find what is
            # already done.
            RETIRE_OWED=true
        fi
        if [ "$RETIRE_OWED" = true ]; then
            lib_write_guard
            [ "$OVERRIDE" = 1 ] || lib_driver_check
            ROW=$(jq -c '.row' "$T/retired.json") && CHECK_OUT=$(jq -r '.check' "$T/retired.json") \
                && OUTSIDE_TEXT=$(jq -r '.outside_text' "$T/retired.json") && NOPR_END=$(jq -r '.nopr_end' "$T/retired.json") \
                && OFFPATH_END=$(jq -r '.offpath_end' "$T/retired.json") && RETIRE_AT=$(jq -r '.at' "$T/retired.json") \
                && jq -j '.entry' "$T/retired.json" > "$T/retire-entry" || lib_die2 "cannot read $RETIRE_KEY"
            RETIRE_RESUMED=1
            cp "$T/parsed.json" "$T/next.json" || lib_die2 "cannot copy the record"
            # A cut inside the record's write left its mark: this run writes
            # the same state again, which clears it. Otherwise the row's
            # removal is whole, and only what follows it is left to do.
            rs_key "$RETIRE_S" record/meta "$T/retired.meta" || lib_die2 "cannot read record/meta"
            jq -e '.pending == true' "$T/retired.meta" > /dev/null || RETIRE_ROW_GONE=1
        fi
    fi
    [ -n "$ROW" ] || { echo "$PROG: refused: no holding's Worker is $TOPIC" >&2; exit 65; }
    ST=$(jq -r '.dispatch_status' <<< "$ROW")
    if [ "$RETIRE_RESUMED" = 1 ]; then
        :
    elif [ "$MODE" = strand ]; then
        [ "$ST" = dispatched ] || { echo "$PROG: refused: only a dispatched holding is stranded; $TOPIC is $ST" >&2; exit 65; }
        STRAND_RP=$(jq -r '.return_path' <<< "$ROW")
        [ "$STRAND_RP" = message ] || strand_leg_ended "$STRAND_RP" "$ROW" \
            || { echo "$PROG: refused: only a holding on the message path is stranded, or one whose leg has ended with no success still to take in; $TOPIC reports on $STRAND_RP${STRAND_WHY:+, and $STRAND_WHY}" >&2; exit 65; }
        jq --arg t "$TOPIC" '.holdings |= map(if .worker == $t then .dispatch_status = "stranded" else . end)' \
            "$T/parsed.json" > "$T/next.json" || lib_die2 "jq failed"
    else
        if [ "$ST" = dispatch-failed ]; then
            # A failed launch's row goes only once no worker exists for its
            # topic (shirabe#1612): niwa's listing reads its worker gone
            # (worker-join.sh wj_liveness, the holding paired by its kept
            # identity, the other holdings' claimed), then no unfinished job.
            . "$HERE/dispatch-common.sh" || lib_die2 "cannot source dispatch-common.sh"
            WS_ROOT=$(dc_workspace_root) || lib_die2 "no workspace root to look for $TOPIC's instance from"
            declare -F wj_open > /dev/null || . "$HERE/worker-join.sh" || lib_die2 "worker-join.sh could not be loaded"
            wj_open "$T" || lib_die2 "cannot open the worker-join step"
            WJ_H=$(jq -c --arg t "$TOPIC" --slurpfile i "$T/parsed.json.identity" \
                '{worker: $t} + (if ($i[0][$t] | type) == "object" then {identity: $i[0][$t]} else {} end)' -n) \
                || lib_die2 "jq failed"
            WJ_C=$(jq -c --arg t "$TOPIC" '[to_entries[] | select(.key != $t) | .value | objects]' "$T/parsed.json.identity") \
                || lib_die2 "jq failed"
            WJ_A=$(wj_liveness "$WJ_H" "$WJ_C") || lib_die2 "cannot read $TOPIC's worker from niwa's listing"
            case "$(jq -r '.liveness' <<< "$WJ_A")" in
                live)
                    echo "$PROG: refused: niwa lists $TOPIC's session $(jq -r '.row | .session_name // .name // "" | strings' <<< "$WJ_A" | lib_scrub) at $(jq -r '.row.path // "" | strings' <<< "$WJ_A" | lib_scrub); a dispatch-failed holding is retired only when no worker exists for it" >&2
                    exit 65 ;;
                gone) ;;
                *)
                    [ "$(jq -r '.reason' <<< "$WJ_A")" != being-made ] ||
                        lib_die2 "niwa is still making an instance for $TOPIC, so its worker can't be ruled out; run this again once it's done"
                    lib_die2 "niwa's listing can't be read ($(jq -r '.reason' <<< "$WJ_A" | lib_scrub)), so $TOPIC's worker can't be ruled out" ;;
            esac
            JOBS_HOME=${DC_CLAUDE_HOME:-$HOME/.claude}
            OTHER_ROOTS=
            for JF in "$JOBS_HOME"/jobs/*/state.json; do
                [ -f "$JF" ] || continue
                JOB=${JF%/state.json} JOB=${JOB##*/}
                if ! JNAME=$(jq -er '.name | strings' "$JF" 2>/dev/null); then
                    # No name to match on (shirabe#1937). A job that finished
                    # by its own state and pid isn't anyone's live worker, and
                    # one whose cwd is in another session's listed instance is
                    # that session's: niwa lists none for this topic. Any
                    # other could be this topic's worker, so it refuses.
                    if JROW=$(jq -ce 'select(type == "object") | {pid}' "$JF" 2>/dev/null) \
                        && dc_job_finished "$JOBS_HOME" "$JOB" "$JROW" > /dev/null; then
                        continue
                    fi
                    if JCWD=$(jq -er 'select(type == "object") | .cwd | strings' "$JF" 2>/dev/null); then
                        if [ -z "$OTHER_ROOTS" ]; then
                            OTHER_ROOTS=$(sh_other_roots "$WS_ROOT" "$TOPIC") \
                                || lib_die2 "niwa's listing can't be read, so Claude job $(printf '%s' "$JOB" | lib_scrub) can't be ruled out as $TOPIC's worker"
                            OTHER_ROOTS=$'\n'$OTHER_ROOTS
                        fi
                        sh_in_roots "$JCWD" "$OTHER_ROOTS" && continue
                    fi
                    echo "$PROG: refused: Claude job $(printf '%s' "$JOB" | lib_scrub) has no readable name in its state file, isn't finished by its own state and pid, and has no cwd in an instance niwa lists for another session, so it can't be ruled out as $TOPIC's worker; a dispatch-failed holding is retired only when no worker exists for it" >&2
                    exit 65
                fi
                dc_session_matches "$TOPIC" "$JNAME" || continue
                if ! WHY=$(dc_job_finished "$JOBS_HOME" "$JOB" '{}'); then
                    echo "$PROG: refused: Claude job $(printf '%s' "$JOB" | lib_scrub) carries $TOPIC's session and isn't finished ($(printf '%s' "$WHY" | lib_scrub)); a dispatch-failed holding is retired only when no worker exists for it" >&2
                    exit 65
                fi
            done
            jq -r '"Holding \(.worker) (unit \(.unit)) retired: its dispatch failed, and no niwa session or unfinished Claude job exists for it."' \
                <<< "$ROW" > "$T/retire-entry" || lib_die2 "jq failed"
        elif [ "$ST" != stranded ]; then
            # A merged holding goes once teardown-pass.sh check confirms its
            # done teardown pass, removed or not (shirabe#1593, shirabe#1148).
            # One torn down outside the run goes once the check confirms its
            # removed pass, merged-shaped or not: its pull request may have
            # merged outside the run's land path, which never marks the row
            # merged (shirabe#1196). The check is asked of an unmerged row too,
            # since only its marker tells the two apart; a live one is never
            # confirmed, so it never goes.
            MERGED=0
            lib_row_merged "$ROW" && MERGED=1
            NOT_RETIRED="$PROG: refused: only a stranded holding, a merged one whose teardown is confirmed, a dispatch-failed one with no worker, or one torn down outside the run whose removed teardown is confirmed, is retired"
            CHECK_OUT=$(bash "${STATE_HOLDING_TEARDOWN_PASS:-$HERE/teardown-pass.sh}" check \
                --session "${RS_SESSION:-${SESSION:-}}" --topic "$TOPIC" 2>&1)
            case $? in
                0)
                    case "$CHECK_OUT" in
                        *"teardown-confirmed: removed outside the run: "*)
                            # A unit whose pull request is still open isn't
                            # finished, whatever happened to its worker: the
                            # row stays, naming it. A read that can't rule
                            # one out retires nothing either.
                            up_unit_prs "$(jq -r '.repo // "" | tostring' <<< "$ROW")" "$(jq -r '.branch // "" | tostring' <<< "$ROW")" \
                                "$(jq -r '.pull_request // "" | tostring' <<< "$ROW")" "$T/prs.json" \
                                || lib_die2 "$TOPIC's pull requests can't be read, so an open one can't be ruled out: $UP_WHY"
                            OPEN=$(up_open_list "$T/prs.json")
                            [ -z "$OPEN" ] || { echo "$PROG: refused: $TOPIC's pull request $OPEN is still open; a holding torn down outside the run is retired only once none of its pull requests is open" >&2; exit 65; }
                            # Nothing else in the record says the teardown
                            # wasn't the run's own, so the retirement says it.
                            # The entry is finished after the write, once the
                            # leg's release is known (shirabe#1833).
                            OUTSIDE_TEXT=$(jq -r '"Holding \(.worker) (unit \(.unit)) retired after a teardown that was not this run'"'"'s own: its instance and job were removed outside the run'"'"'s teardown pass, which archived only what survived and removed nothing."' \
                                <<< "$ROW") || lib_die2 "jq failed"
                            ;;
                        *"teardown-confirmed: "*"; no pull request of it merged"*)
                            # A unit that ended with no pull request, its
                            # teardown pass confirmed (shirabe#1075): the
                            # check's reason ends saying nothing of it merged,
                            # which only a `pr none` verdict gives. It goes
                            # merged or not, its leg released after the write.
                            NOPR_END=1
                            if jq -e '(.result_kind // "pr") == "report"' <<< "$ROW" > /dev/null; then
                                # A report unit ends on its handoff comment
                                # alone; one whose row has since linked a pull
                                # request or kept a verified head isn't one.
                                jq -e '((.pull_request // "") == "") and ((.verified_head // "") == "")' <<< "$ROW" > /dev/null \
                                    || { echo "$NOT_RETIRED; $TOPIC's row is a report but links a pull request or holds a verified head; put its result kind back to pr (--result-kind pr) first" >&2; exit 65; }
                                OUTSIDE_TEXT=$(jq -r '"Holding \(.worker) (unit \(.unit)) retired after its teardown pass: the unit ended as a report, and its handoff comment is on GitHub."' \
                                    <<< "$ROW") || lib_die2 "jq failed"
                            else
                                OUTSIDE_TEXT=$(jq -r '"Holding \(.worker) (unit \(.unit)) retired after its teardown pass: the unit ended with no pull request merged, and its handoff comment is on its issue."' \
                                    <<< "$ROW") || lib_die2 "jq failed"
                            fi
                            ;;
                        *)
                            # An unmerged row whose unit closed through the
                            # off-path exit as ended or handled: its latest
                            # off-path entry says so, and nothing merged
                            # onto the default branch to mark the row. Its
                            # pull requests are read again first: one now
                            # open, or now merged onto the default branch,
                            # isn't the outcome the entry recorded.
                            if [ "$MERGED" = 0 ]; then
                                if [ "$OVERRIDE" = 1 ]; then
                                    set -- --scope "$SCOPE" --name "$NAME" --repo "$REPO"
                                else
                                    set -- --session "$SESSION"
                                fi
                                # An entry written since the unit's latest
                                # check is its latest. One from before it, or
                                # that a takeover carried, needs the whole
                                # list. Its time isn't the GitHub reads', so
                                # the start bl_left counts from moves by it.
                                OFFPATH_SINCE=$(sh_offpath_checked)
                                if [ -n "$OFFPATH_SINCE" ]; then
                                    bash "$HERE/state-entry.sh" "$@" --list --written-since "$OFFPATH_SINCE" > "$T/entries.json" 2> /dev/null \
                                        && OFFPATH_END=$(sh_offpath_end "$T/entries.json")
                                fi
                                if [ -z "$OFFPATH_END" ]; then
                                    LIST_START=$SECONDS
                                    bash "$HERE/state-entry.sh" "$@" --list > "$T/entries.json" || lib_die2 "the entries can't be listed"
                                    BL_START=$((BL_START + SECONDS - LIST_START))
                                    OFFPATH_END=$(sh_offpath_end "$T/entries.json")
                                fi
                                case "$OFFPATH_END" in
                                    ended|handled) ;;
                                    *) echo "$NOT_RETIRED; $TOPIC is $ST, its teardown check confirms no removed teardown, and no off-path entry closed it as ended or handled" >&2; exit 65 ;;
                                esac
                                up_read "$(jq -r '.repo // "" | tostring' <<< "$ROW")" "$(jq -r '.branch // "" | tostring' <<< "$ROW")" \
                                    "$(jq -r '.pull_request // "" | tostring' <<< "$ROW")" "$T/prs.json" \
                                    || lib_die2 "$TOPIC's pull requests can't be read, so an open one can't be ruled out: $UP_WHY"
                                OPEN=$(up_open_list "$T/prs.json")
                                [ -z "$OPEN" ] || { echo "$PROG: refused: $TOPIC's pull request $OPEN is open; its off-path entry closed it as $OFFPATH_END, which no longer holds" >&2; exit 65; }
                                MERGES=$(up_merged_list "$T/prs.json")
                                [ "$MERGES" = none ] || { echo "$PROG: refused: $TOPIC's pull request $MERGES merged onto the default branch; its off-path entry closed it as $OFFPATH_END, which no longer holds" >&2; exit 65; }
                                OUTSIDE_TEXT=$(jq -r --arg o "$OFFPATH_END" '"Holding \(.worker) (unit \(.unit)) retired after its teardown pass: the unit closed through the off-path exit as \($o), with nothing merged onto its default branch."' \
                                    <<< "$ROW") || lib_die2 "jq failed"
                            fi
                            ;;
                    esac
                    ;;
                1)
                    if [ "$MERGED" = 1 ]; then
                        echo "$PROG: refused: $TOPIC's teardown is not confirmed: $CHECK_OUT" >&2
                    else
                        echo "$NOT_RETIRED; $TOPIC is $ST: $CHECK_OUT" >&2
                    fi
                    exit 65 ;;
                *) lib_die2 "the teardown check could not run: $(printf '%s\n' "$CHECK_OUT" | tail -1)" ;;
            esac
        fi
        jq --arg t "$TOPIC" '.holdings |= map(select(.worker != $t))' "$T/parsed.json" > "$T/next.json" || lib_die2 "jq failed"
        # What follows the row's removal (the leg's release, the entry) can't
        # be read back from a record that no longer has the row, so it is kept
        # first; a run cut after the row went finishes from it.
        [ "$OVERRIDE" = 1 ] || lib_driver_check
        RETIRE_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
        [ -e "$T/retire-entry" ] || : > "$T/retire-entry"
        jq -nc --argjson row "$ROW" --arg at "$RETIRE_AT" --arg check "${CHECK_OUT:-}" --arg ot "$OUTSIDE_TEXT" \
            --argjson np "$NOPR_END" --arg oe "$OFFPATH_END" --rawfile entry "$T/retire-entry" \
            '{owed: ($ot != "" or $entry != ""), at: $at, row: $row, check: $check, outside_text: $ot, nopr_end: $np, offpath_end: $oe, entry: $entry}' \
            > "$T/retired.json" || lib_die2 "jq failed"
        retire_keep || lib_die2 "cannot keep what $TOPIC's retirement owes in $RETIRE_KEY; nothing was retired"
    fi
    ;;
offpath)
    up_sealed_facts "$SESSION" "$T/facts.json"
    case $? in 0) ;; 1) echo "$PROG: refused: $UP_WHY" >&2; exit 65 ;; *) lib_die2 "$UP_WHY" ;; esac
    [ "$UP_UNIT" = "$TOPIC" ] || { echo "$PROG: refused: off_path_facts read $UP_UNIT, not $TOPIC" >&2; exit 65; }
    # A capture already withdrawn is never written again, whatever GitHub
    # now says: the withdrawal answered a conflict, and only a new visit to
    # off_path_facts reads the unit afresh.
    sh_entries "$T/entries.json"
    if sh_have_entry "$T/entries.json" "off-path $TOPIC: withdrawn"; then
        echo "$PROG: refused: the off_path_facts capture for $TOPIC was withdrawn; nothing was written. Tick the off-path event again from wait." >&2
        exit 65
    fi
    NOW_TOPIC=$("$KOTO" context get "$SESSION" teardown_topic) || lib_die2 "cannot read teardown_topic"
    [ "$NOW_TOPIC" = "$TOPIC" ] || { echo "$PROG: refused: teardown_topic is [$NOW_TOPIC], not $TOPIC" >&2; exit 65; }
    case "$UP_WORD" in
        landed|ended|handled) ;;
        *) echo "$PROG: refused: off_path_facts read $UP_WORD, an outcome this write doesn't take" >&2; exit 65 ;;
    esac
    ROW=$(jq -c --arg t "$TOPIC" '[.holdings[] | select(.worker == $t)][0] // empty' "$T/parsed.json")
    [ -n "$ROW" ] || { echo "$PROG: refused: no holding's Worker is $TOPIC; nothing was written. Tick record: its check reads the missing row as a conflict and goes to record_conflict." >&2; exit 65; }
    # GitHub again, from the repository, branch and cell the check read: the
    # outcome and every pull request it rests on must be as the check found
    # them.
    jq -e '(.prior.repo | type) == "string" and (.prior.branch | type) == "string" and (.prior.pr_cell | type) == "string"' \
        "$T/facts.json" >/dev/null || { echo "$PROG: refused: the stored off-path facts name no repository, branch and cell" >&2; exit 65; }
    up_read "$(jq -r '.prior.repo' "$T/facts.json")" "$(jq -r '.prior.branch' "$T/facts.json")" \
        "$(jq -r '.prior.pr_cell' "$T/facts.json")" "$T/prs.json" || lib_die2 "the pull requests could not be read again: $UP_WHY"
    NOW_WORD=$(up_outcome "$T/prs.json") || NOW_WORD=none
    jq '.prs' "$T/facts.json" > "$T/was.json" || lib_die2 "jq failed"
    if [ "$NOW_WORD" != "$(up_base_word "$UP_WORD")" ] || [ "$(up_fingerprint "$T/prs.json")" != "$(up_fingerprint "$T/was.json")" ]; then
        # A row an earlier run of this write left written (its entry failed)
        # stays as it is: record's check reads the same change, sends the run
        # to record_conflict, and --withdraw puts the row back there.
        echo "$PROG: refused: the pull requests changed since off_path_facts read them ($UP_WORD, now $NOW_WORD; merged: $(up_merged_list "$T/prs.json")$(o=$(up_open_list "$T/prs.json"); [ -z "$o" ] || printf '; open: %s' "$o")); nothing was written. Tick record: its check reads GitHub again, reads the conflict and goes to record_conflict, where state-holding.sh --off-path --withdraw puts back a row an earlier run of this write already wrote." >&2
        exit 65
    fi
    # A cited decision, judged again: one reversed, or otherwise no longer
    # holding, since the check doesn't stand.
    up_decision_check "$T/facts.json" "$SESSION"
    case $? in
        0) ;;
        1) echo "$PROG: refused: the cited decision no longer holds: $UP_WHY; nothing was written. Tick record: its check judges the decision again, reads the conflict and goes to record_conflict." >&2; exit 65 ;;
        *) lib_die2 "$UP_WHY" ;;
    esac
    jq -r '.prior.pr_cell' "$T/facts.json" > "$T/prior.cell"
    # The record changed under the run while GitHub didn't: no write here
    # can take it, and record's check reads the same change as a conflict.
    ROW_CHANGED_NEXT="Tick record: its check reads the changed record as a conflict and goes to record_conflict."
    if [ "$UP_WORD" != landed ]; then
        # ended or handled: nothing merged onto the default branch, so the
        # row's cells stay as the check read them and only the entry is
        # written.
        if [ "$(jq -r '.pull_request // ""' <<< "$ROW")" != "$(cat "$T/prior.cell")" ] \
            || [ "$(jq -r '.verified_head // ""' <<< "$ROW")" != "$(jq -r '.prior.verified_head' "$T/facts.json")" ]; then
            echo "$PROG: refused: $TOPIC's row changed since off_path_facts read it; nothing was written. $ROW_CHANGED_NEXT" >&2
            exit 65
        fi
        up_entry_text "$T/facts.json" > "$T/offpath-entry" || lib_die2 "cannot build the off-path entry"
        OFFPATH_ROW_DONE=1
        cp "$T/parsed.json" "$T/next.json" || lib_die2 "cannot copy the record"
    else
        LATEST=$(up_latest_merge "$T/prs.json")
        HEAD=$(printf '%s' "$LATEST" | jq -r '.head_oid // ""')
        [[ $HEAD =~ $RE_SHA ]] || lib_die2 "the latest merge carries no head sha"
        if lib_row_merged "$ROW" && [ "$(jq -r '.verified_head' <<< "$ROW")" = "$HEAD" ]; then
            # The row is already the merged pair: an earlier run of this write
            # wrote it, or it was that pair when off_path_facts read it. Only
            # the entry is owed.
            OFFPATH_ROW_DONE=1
        elif [ "$(jq -r '.pull_request // ""' <<< "$ROW")" != "$(cat "$T/prior.cell")" ] \
            || [ "$(jq -r '.verified_head // ""' <<< "$ROW")" != "$(jq -r '.prior.verified_head' "$T/facts.json")" ]; then
            echo "$PROG: refused: $TOPIC's row changed since off_path_facts read it; nothing was written. $ROW_CHANGED_NEXT" >&2
            exit 65
        fi
        up_entry_text "$T/facts.json" > "$T/offpath-entry" || lib_die2 "cannot build the off-path entry"
        jq --arg t "$TOPIC" --arg h "$HEAD" --argjson l "$LATEST" '
            "[#\($l.number)](https://github.com/\($l.repo)/pull/\($l.number))" as $m
            | .holdings |= map(if .worker == $t then .pull_request = "" | .verified_head = $h | .merged_pull_request = $m else . end)' \
            "$T/parsed.json" > "$T/next.json" || lib_die2 "jq failed"
        # The merged pair settles the merge's Side effects row at that head, as
        # the cleared cell after a confirmed merge does. A blank captured cell
        # links no pull request: the check kept no merge row (prior.merge_row
        # is null), so there is nothing to check or drop, and a withdrawal
        # puts back only the cells and the kept link.
        if [ -n "$(cat "$T/prior.cell")" ]; then
            lib_pr_link "$(cat "$T/prior.cell")" || lib_die2 "the captured Pull request cell is not a link"
            # What the drop removes must be what the check kept (prior.merge_row),
            # row and position, or a withdrawal couldn't put the record back as
            # it was. A row already written dropped it on the earlier run.
            if [ "${OFFPATH_ROW_DONE:-0}" != 1 ]; then
                jq -c --arg re "$(lib_re_repo "$LINK_REPO")" --arg pr "$LINK_NUM" --arg sha "$HEAD" \
                    "$LIB_MERGE_ROW_JQ"' [(.side_effects // []) | to_entries[] | select(.value | merge_row($re; $pr; $sha)) | {at: .key, row: .value}]
                     | if length == 0 then null elif length == 1 then .[0] else . end' \
                    "$T/parsed.json" > "$T/mr-now.json" || lib_die2 "jq failed"
                if ! jq -e --slurpfile n "$T/mr-now.json" '.prior.merge_row == $n[0]' "$T/facts.json" > /dev/null; then
                    echo "$PROG: refused: $TOPIC's Side effects merge row for $LINK_REPO#$LINK_NUM changed since off_path_facts read it; nothing was written. $ROW_CHANGED_NEXT" >&2
                    exit 65
                fi
            fi
            jq --arg re "$(lib_re_repo "$LINK_REPO")" --arg pr "$LINK_NUM" --arg sha "$HEAD" \
                "$LIB_MERGE_ROW_JQ"' .side_effects |= map(select(merge_row($re; $pr; $sha) | not))' \
                "$T/next.json" > "$T/settled.json" || lib_die2 "jq failed"
            mv "$T/settled.json" "$T/next.json"
        fi
    fi
    ;;
withdraw)
    # The undo of a stale --off-path write. It works from the capture alone:
    # GitHub changed (that is why the run is at record_conflict), so the
    # pair the write put there is computed from the captured pull requests,
    # and teardown_topic is already cleared by record's conflict arm.
    up_sealed_facts "$SESSION" "$T/facts.json"
    case $? in 0) ;; 1) echo "$PROG: refused: $UP_WHY; nothing was written" >&2; exit 65 ;; *) lib_die2 "$UP_WHY" ;; esac
    [ "$UP_UNIT" = "$TOPIC" ] || { echo "$PROG: refused: off_path_facts read $UP_UNIT, not $TOPIC; nothing was written" >&2; exit 65; }
    case "$UP_WORD" in
        landed|ended|handled) ;;
        *) echo "$PROG: refused: off_path_facts read $UP_WORD, an outcome no write took; nothing was written" >&2; exit 65 ;;
    esac
    printf 'off-path %s: withdrawn\n' "$TOPIC" > "$T/withdraw-entry"
    sh_entries "$T/entries.json"
    # Already withdrawn: nothing more to do, whatever the row says since (a
    # person may have repaired it at record_conflict).
    if sh_have_entry "$T/entries.json" "off-path $TOPIC: withdrawn"; then
        echo "$PROG: the off_path_facts capture for $TOPIC is already withdrawn; nothing was written" >&2
        exit 0
    fi
    ROW=$(jq -c --arg t "$TOPIC" '[.holdings[] | select(.worker == $t)][0] // empty' "$T/parsed.json")
    [ -n "$ROW" ] || { echo "$PROG: refused: no holding's Worker is $TOPIC; nothing was written" >&2; exit 65; }
    up_entry_text "$T/facts.json" > "$T/offpath-entry" || lib_die2 "cannot build the off-path entry"
    PRIOR_CELL=$(jq -r '.prior.pr_cell' "$T/facts.json") PRIOR_HEAD=$(jq -r '.prior.verified_head' "$T/facts.json")
    CUR_CELL=$(jq -r '.pull_request // ""' <<< "$ROW") CUR_HEAD=$(jq -r '.verified_head // ""' <<< "$ROW")
    # The pair a landed write puts there: the cell blank and the head of the
    # latest merge the check read (its fingerprint held at the write, and a
    # merged pull request's head doesn't move).
    WRITTEN_HEAD=
    if [ "$UP_WORD" = landed ]; then
        jq '.prs' "$T/facts.json" > "$T/was.json" || lib_die2 "jq failed"
        WRITTEN_HEAD=$(up_latest_merge "$T/was.json" | jq -r '.head_oid // ""')
    fi
    if [ "$CUR_CELL" = "$PRIOR_CELL" ] && [ "$CUR_HEAD" = "$PRIOR_HEAD" ]; then
        # The cells are as the check read them: either nothing was written for
        # this capture (no off-path entry), or the write left the cells alone
        # (ended, handled) or was put back by a withdrawal whose entry failed.
        # Only the entry can be owed.
        if ! sh_have_entry "$T/entries.json" "$(cat "$T/offpath-entry")"; then
            echo "$PROG: nothing was written for the off_path_facts capture for $TOPIC, so there is nothing to withdraw" >&2
            exit 0
        fi
        OFFPATH_ROW_DONE=1
        cp "$T/parsed.json" "$T/next.json" || lib_die2 "cannot copy the record"
    elif [ -n "$WRITTEN_HEAD" ] && [ -z "$CUR_CELL" ] && [ "$CUR_HEAD" = "$WRITTEN_HEAD" ]; then
        # The merged pair the write put there: the cells go back, and so do
        # the merged pull request the row kept before (none, when the facts
        # name none) and the Side effects merge row it dropped, at the index
        # it stood at (an identical row already there is not added twice).
        jq --arg t "$TOPIC" --arg c "$PRIOR_CELL" --arg h "$PRIOR_HEAD" --slurpfile f "$T/facts.json" '
            ($f[0].prior.merge_row) as $m
            | .holdings |= map(if .worker == $t then .pull_request = $c | .verified_head = $h
                | .merged_pull_request = ($f[0].prior.merged_pull_request // "") else . end)
            | if $m == null or any((.side_effects // [])[]; . == $m.row) then .
              else .side_effects = ((.side_effects // []) | ([$m.at, length] | min) as $i | .[:$i] + [$m.row] + .[$i:]) end' \
            "$T/parsed.json" > "$T/next.json" || lib_die2 "jq failed"
    else
        echo "$PROG: refused: $TOPIC's row (Pull request [$CUR_CELL], Verified head [$CUR_HEAD]) is neither the cells off_path_facts read nor the pair the write put there; nothing was written" >&2
        exit 65
    fi
    ;;
write)
    jq -e 'type == "object"' "$ROWFILE" > /dev/null 2>&1 || { echo "$PROG: refused: the row file is not a JSON object" >&2; exit 65; }
    W=$(jq -r '.worker // ""' "$ROWFILE")
    [ "$W" = "$TOPIC" ] || { echo "$PROG: refused: the row's worker ($W) is not the topic $TOPIC" >&2; exit 65; }
    # A pushed head in the row goes beside it, through state-write.sh, never
    # into the row.
    if jq -e 'has("pushed_head")' "$ROWFILE" > /dev/null; then
        MODE=pushed PUSHED=$(jq -r '.pushed_head | tostring' "$ROWFILE")
    fi
    # So does a worker identity: state-write.sh --identity keeps it cleaned.
    if jq -e 'has("identity")' "$ROWFILE" > /dev/null; then
        jq -c '.identity' "$ROWFILE" > "$T/identity.json" || lib_die2 "jq failed"
        ROW_IDENTITY=1
    fi
    # The merged pull request is this script's own key, taken from the row the
    # record holds, never from the file.
    jq --slurpfile row "$ROWFILE" --arg t "$TOPIC" '([.holdings[] | select(.worker == $t) | .merged_pull_request // empty][0]) as $m
        | ($row[0] | del(.pushed_head, .identity, .merged_pull_request) + (if $m == null then {} else {merged_pull_request: $m} end)) as $r
        | if any(.holdings[]; .worker == $t)
        then .holdings |= map(if .worker == $t then $r else . end)
        else .holdings += [$r] end' "$T/parsed.json" > "$T/next.json" || lib_die2 "jq failed"
    # The cleared cell after a confirmed merge settles the merge's Side
    # effects row at that head, one a takeover carried included: the same
    # write drops it (shirabe#1824). Only the write that turns a linked row
    # merged does; every other row stays.
    OLD=$(jq -c --arg t "$TOPIC" '[.holdings[] | select(.worker == $t)][0] // empty' "$T/parsed.json") || lib_die2 "jq failed"
    NEW=$(jq -c 'del(.pushed_head, .identity)' "$ROWFILE") || lib_die2 "jq failed"
    if [ -n "$OLD" ] && lib_row_merged "$NEW" \
        && lib_pr_link "$(printf '%s' "$OLD" | jq -r '.pull_request // ""')"; then
        NEW_HEAD=$(printf '%s' "$NEW" | jq -r '.verified_head')
        # The same write keeps the link it clears, once this run confirmed the
        # merge (shirabe#3457).
        sh_merge_confirmed "$LINK_NUM" "$NEW_HEAD"
        CONFIRMED=$?
        if [ "$CONFIRMED" -eq 0 ]; then
            jq --arg t "$TOPIC" --argjson o "$OLD" '.holdings |= map(if .worker == $t then .merged_pull_request = $o.pull_request else . end)' \
                "$T/next.json" > "$T/kept.json" || lib_die2 "jq failed"
            mv "$T/kept.json" "$T/next.json"
        elif [ "$CONFIRMED" -eq 2 ]; then
            echo "$PROG: $TOPIC's Pull request cell is cleared, but this run's log couldn't be read for a confirmed merge of $LINK_REPO#$LINK_NUM, so it is not kept as the merged pull request" >&2
        else
            echo "$PROG: $TOPIC's Pull request cell is cleared, but this run holds no confirmed merge of $LINK_REPO#$LINK_NUM at the row's Verified head, so it is not kept as the merged pull request" >&2
        fi
        jq --arg re "$(lib_re_repo "$LINK_REPO")" --arg pr "$LINK_NUM" \
            --arg sha "$NEW_HEAD" \
            "$LIB_MERGE_ROW_JQ"' .side_effects |= map(select(merge_row($re; $pr; $sha) | not))' \
            "$T/next.json" > "$T/settled.json" || lib_die2 "jq failed"
        mv "$T/settled.json" "$T/next.json"
    fi
    ;;
esac
if lib_dispatched; then
    lib_drop_disposed "$T/next.json" "$T/dropped.json"
    mv "$T/dropped.json" "$T/next.json"
fi
# The state keeps the written time of the version just read: state-write.sh
# compares it with the live record's and refuses when someone wrote in
# between, then stamps its own time. The file stays in this script's private
# directory, readable by its owner only, and goes with it.
chmod 600 "$T/next.json" || lib_die2 "cannot make the state file private"

set -- --state-file "$T/next.json"
[ "$MODE" = pushed ] && set -- "$@" --pushed-head "$TOPIC" "$PUSHED"
[ "$ROW_IDENTITY" = 1 ] && set -- "$@" --identity "$TOPIC" "$T/identity.json"
[ -n "$SESSION" ] && set -- "$@" --session "$SESSION"
if [ "$OVERRIDE" = 1 ]; then
    set -- "$@" --scope "$SCOPE" --name "$NAME" --repo "$REPO"
    [ "$SKIP_CHECKS" = 1 ] && set -- "$@" --skip-session-checks
fi
if [ "${OFFPATH_ROW_DONE:-0}" = 1 ]; then
    RC=0
elif [ "$RETIRE_ROW_GONE" = 1 ]; then
    printf '%s\n' "$RETIRE_S"
    RC=0
else
    bash "$HERE/state-write.sh" "$@"
    RC=$?
fi
[ "$RC" = 0 ] || exit "$RC"
# The off-path entry, the record's marker of the outcome; written once.
if [ "$MODE" = offpath ]; then
    sh_entries "$T/entries.json"
    ! sh_have_entry "$T/entries.json" "$(cat "$T/offpath-entry")" || exit 0
    if ! STATE_ENTRY_OFF_PATH=state-holding bash "$HERE/state-entry.sh" --session "$SESSION" --kind off-path \
        --text-file "$T/offpath-entry" > /dev/null; then
        echo "$PROG: the row was written, but its off-path entry wasn't; run state-holding.sh --off-path --topic $TOPIC again" >&2
        exit 14
    fi
    exit 0
fi
# The withdrawal's entry, appended once; no entry is ever removed, so the
# account keeps both the outcome written and its withdrawal.
if [ "$MODE" = withdraw ]; then
    if ! STATE_ENTRY_OFF_PATH=state-holding bash "$HERE/state-entry.sh" --session "$SESSION" --kind off-path \
        --text-file "$T/withdraw-entry" > /dev/null; then
        echo "$PROG: the row was put back, but its withdrawn entry wasn't written; run state-holding.sh --off-path --withdraw --topic $TOPIC again" >&2
        exit 14
    fi
    exit 0
fi
# A holding torn down outside the run, or one whose unit ended with no pull
# request (shirabe#1075): once the row is gone, a leg-bound one's open
# request is abandoned, as dispatch-worker.sh abandons a spent
# leg, so nothing waits on a worker that is gone (shirabe#1833). Only after
# the write: a refused write leaves the leg alone. A failed abandon doesn't
# undo the retirement; it is said on stderr and in the entry.
if [ -n "$OUTSIDE_TEXT" ]; then
    RP=$(jq -r '.return_path // "" | strings' <<< "$ROW")
    # The Return path shape state-schema.jq's check_cell admits.
    RE_LEG_RP='^leg ([a-z0-9_][a-z0-9_-]{0,63}):([a-z0-9_-]+)$'
    LEG_CLAUSE=
    # The rationale names the handoff link when the check's reason carries
    # one (`; handoff <url>`, a `pr none` verdict with a link; shirabe#1075).
    RATIONALE="$TOPIC was retired after its worker was removed outside the run"
    [ "$NOPR_END" = 1 ] && RATIONALE="$TOPIC was retired after its unit ended with no pull request"
    [ -n "$OFFPATH_END" ] && RATIONALE="$TOPIC was retired after its unit closed through the off-path exit as $OFFPATH_END"
    RE_HANDOFF='; handoff (https://github\.com/[^ ]+#issuecomment-[0-9]+)'
    [[ $CHECK_OUT =~ $RE_HANDOFF ]] && RATIONALE="$RATIONALE; handoff ${BASH_REMATCH[1]}"
    if [[ $RP =~ $RE_LEG_RP ]]; then
        LREQ=${BASH_REMATCH[1]} LLEG="${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"
        if [ "$RETIRE_RESUMED" = 1 ] && retire_leg_closed "$LREQ"; then
            # The run that was cut had released it.
            LEG_CLAUSE="the retirement released its leg $LLEG"
        elif "$KOTO" request abandon-request "$LREQ" \
            --rationale "$RATIONALE" </dev/null >/dev/null; then
            LEG_CLAUSE="the retirement released its leg $LLEG"
        else
            echo "$PROG: could not abandon request $LREQ, the leg $LLEG of retired holding $TOPIC; abandon it with koto request abandon-request $LREQ" >&2
            LEG_CLAUSE="the release of its leg $LLEG failed; abandon it with koto request abandon-request $LREQ"
        fi
    fi
    # Whether anything merged comes from the check, whose reason ends `no pull
    # request of it merged` for a `pr none` verdict; the row can't say, since
    # one merged outside the land path is never marked merged.
    NOMERGE=0
    case "$CHECK_OUT" in *"; no pull request of it merged"*) NOMERGE=1 ;; esac
    # A unit that ended with no pull request already says so.
    [ "$NOPR_END" = 1 ] && NOMERGE=0
    if [ "$NOMERGE" = 1 ] && [ -n "$LEG_CLAUSE" ]; then
        OUTSIDE_TEXT="$OUTSIDE_TEXT Its pull request had not merged, and $LEG_CLAUSE."
    elif [ "$NOMERGE" = 1 ]; then
        OUTSIDE_TEXT="$OUTSIDE_TEXT Its pull request had not merged."
    elif [ -n "$LEG_CLAUSE" ]; then
        # A sentence of its own: both clauses start with "the".
        OUTSIDE_TEXT="$OUTSIDE_TEXT The${LEG_CLAUSE#the}."
    fi
    printf '%s\n' "$OUTSIDE_TEXT" > "$T/retire-entry" || lib_die2 "cannot write the retirement's entry"
fi
# The record keeps no history of a removed row, so a dispatch-failed holding's
# retirement (shirabe#1612), and one torn down outside the run (shirabe#1196),
# is also told as an entry in the account.
[ -s "$T/retire-entry" ] || { retire_done; exit 0; }
if [ "$OVERRIDE" = 1 ]; then
    ADDR_ARGS=(--scope "$SCOPE" --name "$NAME" --repo "$REPO")
else
    ADDR_ARGS=(--session "$SESSION")
fi
# A resumed retirement posts the entry only when the run that was cut hadn't:
# one since the retirement began, starting as this one does (its leg's clause,
# at the end, may have read differently then). When the entries since can't be
# told from the log, every entry is read, so that one is never missed.
if [ "$RETIRE_RESUMED" = 1 ]; then
    HAVE=$(bash "$HERE/state-entry.sh" "${ADDR_ARGS[@]}" --list --written-since "$(sh_since "$RETIRE_AT")" 2> /dev/null) \
        || HAVE=$(bash "$HERE/state-entry.sh" "${ADDR_ARGS[@]}" --list) || lib_die2 "the entries can't be listed"
    BASE=$(jq -r 'if .outside_text != "" then .outside_text else (.entry | rtrimstr("\n")) end' "$T/retired.json") || lib_die2 "jq failed"
    if printf '%s' "$HAVE" | jq -e --arg b "$BASE" --arg at "$RETIRE_AT" \
        'any(.[]; .kind == "entry" and (.text | startswith($b)) and (.stamp // "") >= $at)' > /dev/null; then
        retire_done
        exit 0
    fi
fi
if ! bash "$HERE/state-entry.sh" "${ADDR_ARGS[@]}" --kind entry --text-file "$T/retire-entry" > /dev/null; then
    echo "$PROG: the holding was retired, but its entry wasn't written; post it with state-entry.sh --kind entry: $(cat "$T/retire-entry")" >&2
    exit 14
fi
retire_done
