#!/usr/bin/env bash
# handover-classify.sh -- what the handover can observe of each worker the
# current coordinator address hasn't reached, and what it records
# (docs/designs/DESIGN-coordinate-successor-continues.md, Decision 4; PRD R15).
# Agent-run at `reconcile`, before state-handover.sh --check.
#
# Usage: handover-classify.sh --session S
#
# First, a pending or missing worker whose report reached this run turns
# told: a `wait` evidence of event report or progress naming it (coord-log.sh
# evidence), in the minute the Run `coordinator` row was set or later, means
# its message reached the current address, so it is recorded told
# (state-stored-set.sh --told). A worker started again after a takeover finds
# that address itself (resolve-coordinator.sh), so its first report is what
# shows it has it.
#
# Then each live holding's worker with no `told`, `pending` or `missing` row
# (state-handover.sh's workers) is read from niwa's listing as worker-join.sh
# wj_liveness reads it (the holding paired by its kept identity, the other
# holdings' identities claimed), the same reading the cap count makes. A live
# worker is classified by the liveness probe (dispatch-common.sh
# dc_session_live): its Claude session the listing row's session name, and
# its koto session the newest running root session under the row's path
# (koto session list --execution-dir), or none when there is none, which
# leaves the Claude job to decide alone.
# A worker the listing reads gone, or can't read (unknown: a listing that
# failed, timed out or isn't JSON, or two rows pairing), is read again once
# the first pass over every worker is done, after one wait of
# NIWA_REREAD_SECONDS (30) for the whole run, from a fresh listing (wj_fresh).
# On that re-read live classifies it as though the first read had, gone
# records it missing (so only after the listing missed it twice, 30 seconds
# apart), and unknown records it pending: a listing that can't be read never
# reads a worker as gone.
#
# Prints one line per worker it read:
#   told <worker>               a pending or missing worker whose report
#                               reached this run; recorded told
#   live <worker> <address>     its session is live: send it a line naming the
#                               coordinator's address, then record it with
#                               state-stored-set.sh --told; a refused message
#                               records nothing, and the handover gate keeps
#                               its not-told gap
#   pending <worker>            its session isn't live while its instance is
#                               still there, or niwa's listing couldn't be
#                               read for it twice: recorded pending, so the
#                               gate passes; it reaches the run's newest
#                               member on its next start, and its first
#                               report turns it told
#   missing <worker>            niwa's listing named no instance for it
#                               twice, 30 seconds apart, as after a teardown
#                               made outside the run: recorded missing, so the
#                               gate passes; a later report from it turns it
#                               told
#   unknown <worker> <why>      its koto log couldn't be read: nothing is
#                               recorded
# The told lines come first; then the workers the first listing read live,
# in state-handover.sh's order; then the ones it read gone or unknown, in
# that same order, each by what the re-read found.
#
# Exit codes: 0 classified (a listing that can't be read is not a failure:
# its workers end pending after the re-read); 2 a record, log or koto read or
# a write failed, the record names no coordinator address, or there is no
# workspace root to look for instances from; 64 usage.
#
# Writes only through state-stored-set.sh (--told, --pending and --missing). Reads: the
# record (state-stored-set.sh --list, state-handover.sh), the run's log
# (coord-log.sh evidence), niwa list, koto session list and the workers' koto
# logs, and the Claude job directory (DC_CLAUDE_HOME).
set -uo pipefail

PROG=handover-classify
HERE=$(cd "$(dirname "$0")" && pwd)
KOTO=${KOTO_BIN:-koto}
SESSION=
usage() { sed -n '/^# Usage:/,/^# First,/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh" || exit 64
die2() { echo "$PROG: $*" >&2; exit 2; }

# set_row <--told|--pending|--missing> <worker>: the write, again while the record
# changes under it (11, 12); 14 is a state written whose entry is unposted.
set_row() {
    local try rc
    for try in 1 2 3; do
        bash "$HERE/state-stored-set.sh" --session "$SESSION" "$1" "$2" --by "the handover" > /dev/null
        rc=$?
        case $rc in
            0|14) return 0 ;;
            11|12) ;;
            *) die2 "state-stored-set.sh $1 $2 exited $rc" ;;
        esac
    done
    die2 "the record kept changing under state-stored-set.sh $1 $2"
}

LIST=$(bash "$HERE/state-stored-set.sh" --session "$SESSION" --list) || die2 "cannot read the record's stored set"
SINCE=$(jq -r '[.run[] | select(.key == "coordinator") | .set][0] // "" | strings' <<<"$LIST") || die2 "jq failed"
[ -n "$SINCE" ] || die2 "the record names no coordinator address; set it with state-stored-set.sh --run coordinator first"
ADDR=$(jq -r '[.run[] | select(.key == "coordinator") | .value][0]' <<<"$LIST")

# A pending or missing worker whose report reached this run since the address
# was set.
for W in $(jq -r '.run[] | select(.key == "pending" or .key == "missing") | .value' <<<"$LIST"); do
    EV=$(bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state wait --where 'event=report|progress' --where "unit=$W")
    case $? in 0) ;; 1) continue ;; *) die2 "cannot read the run's log" ;; esac
    AT=$(jq -r '.timestamp // "" | strings | select(test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}")) | .[0:16] + "Z"' <<<"$EV") \
        || die2 "jq failed"
    [ -n "$AT" ] || continue
    [[ "$AT" > "$SINCE" || "$AT" == "$SINCE" ]] || continue
    set_row --told "$W"
    printf 'told %s\n' "$W"
done

HAND=$(bash "$HERE/state-handover.sh" --session "$SESSION") || die2 "state-handover.sh couldn't read the record"
WORKERS=$(jq -r '.workers[] | select((.told or (.pending // false) or (.missing // false)) | not) | .worker' <<<"$HAND") || die2 "jq failed"
[ -n "$WORKERS" ] || exit 0
dc_workspace_root > /dev/null || die2 "no workspace root to look for the workers' instances from"
# The worker-join step: niwa's listing is read once for the first pass and
# once more, after wj_fresh, for the re-read.
declare -F wj_open > /dev/null || . "$HERE/worker-join.sh" || die2 "worker-join.sh could not be loaded"
T=$(mktemp -d "${TMPDIR:-/tmp}/handover-classify.XXXXXX") || die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT
wj_open "$T" || die2 "cannot open the worker-join step"
HROWS=$(dc_record_list "$SESSION") || die2 "cannot list the record's holdings"

# read_worker <worker>: worker-join.sh wj_liveness on the worker's holding
# (its kept identity, the other holdings' claimed); prints the answer.
read_worker() {
    wj_liveness "$(wj_holding_of "$1" "$HROWS")" "$(wj_claimed_of "$1" "$HROWS")" \
        || die2 "cannot read $1's worker from niwa's listing"
}

# classify <worker> <answer>: the liveness probe on the instance a live
# answer's listing row names; prints its line and records it.
classify() {
    local W=$1 NAME IPATH KS WHY
    NAME=$(jq -r '.row | .session_name // ((.name // "") | sub("^[^+]*[+]"; "")) | strings' <<<"$2") || die2 "jq failed"
    IPATH=$(jq -r '.row.path // "" | strings' <<<"$2") || die2 "jq failed"
    KS=
    if [ -n "$IPATH" ] && [ -d "$IPATH" ]; then
        KS=$("$KOTO" session list --execution-dir "$IPATH" </dev/null 2>/dev/null \
            | jq -r '[(.sessions // [])[] | select(.parent_workflow == null and .status == "running")] | sort_by(.created_at) | last | .id // "" | strings') \
            || die2 "koto session list could not be read for $IPATH"
    fi
    WHY=$(dc_session_live "$KS" "" "$NAME")
    case $? in
        0) printf 'live %s %s\n' "$W" "$ADDR" ;;
        1) set_row --pending "$W"; printf 'pending %s\n' "$W" ;;
        *) printf 'unknown %s %s\n' "$W" "$WHY" ;;
    esac
}

# A single listing read under host load can miss a live worker or fail, so
# every worker the first pass read gone or unknown is read once more, all
# after the same wait.
MISSED=
for W in $WORKERS; do
    A=$(read_worker "$W") || exit 2
    case "$(jq -r '.liveness' <<<"$A")" in
        live) classify "$W" "$A" ;;
        *) MISSED="$MISSED $W" ;;
    esac
done
[ -n "$MISSED" ] || exit 0
sleep "${NIWA_REREAD_SECONDS:-30}" || die2 "cannot wait NIWA_REREAD_SECONDS (${NIWA_REREAD_SECONDS:-30}) before reading niwa's listing again"
wj_fresh
for W in $MISSED; do
    A=$(read_worker "$W") || exit 2
    case "$(jq -r '.liveness' <<<"$A")" in
        live) classify "$W" "$A" ;;
        gone) set_row --missing "$W"; printf 'missing %s\n' "$W" ;;
        *) set_row --pending "$W"; printf 'pending %s\n' "$W" ;;
    esac
done
exit 0
