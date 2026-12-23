#!/usr/bin/env bash
# authority-refresh.sh -- the one writer of what the run holds and since when
# (docs/designs/current/DESIGN-coordinator-authority-on-resume.md, Decision 4).
#
# Every read of niwa's answer the run makes goes through posture-read.sh's
# lookup, whose detail carries the answer under `grant_check`. This script is
# fed that detail and records it twice over:
#   - coord/authority_read.json, the baseline: {accepted, latest}. `accepted`
#     is the last bound read, {read_at, state, held: [{authority, since?,
#     since_at_or_before?}], level, level_since?, level_since_at_or_before?,
#     gate_table?, parent?}; `latest` is the newest read whatever it said,
#     {read_at, lookup: answered|failed|skipped, state?, how?}. Only a bound
#     read replaces `accepted`; every read replaces `latest`. Not carried on
#     a takeover: the successor's own start read begins afresh.
#   - record/authority.jsonl, the entries, one JSON object a line, appended
#     and never rewritten, carried on a takeover with the rest of the record:
#       {read_at, kind: start|gained|lost, authority, since?, since_at_or_before?}
#       {read_at, kind: start|moved, level, since?, since_at_or_before?}
#       {read_at, kind: unreadable, how}
#     The first bound read with no baseline writes `start` for each held
#     authority and for the level. After that a bound read is compared with
#     `accepted`: an authority newly held, or held with a newer `since` (a
#     removal and re-add between two reads), is `gained`; one no longer held
#     is `lost`, dated only by `read_at`, since niwa doesn't date a removal;
#     a new level, or a newer `level_since`, is `moved`. `since` is niwa's
#     own held-since time, never the read's: a grant added at 10:00 and first
#     read at 14:00 is recorded with both. A failed lookup appends
#     `unreadable` with the reader's why as `how`, unless `latest` already
#     failed, and leaves `accepted` as it was. A well-formed answer that
#     isn't bound, or a lookup that never ran (niwa absent, no session id),
#     appends nothing.
# No gate, router or step decides from the entries; progress-view.sh
# reads the baseline, and no step widens on it.
#
# Usage:
#   authority-refresh.sh --session S                  make one read and record it
#   authority-refresh.sh --session S --from-detail F  record a read already made
#   authority-refresh.sh --session S --from-start     record the start read
# --session alone reads once, `posture-read.sh --session S --no-seal --detail`.
# --from-detail records the detail another script's read wrote to F and asks
# niwa nothing: the land check's and the land step's merge reads, the roadmap
# close's read, and the need check's fresh read at each reserved step handed
# back, which is how the close and release reads reach the record.
# --from-start records coord/posture.json, the start read start_posture
# sealed, which reconcile-pass.sh passes on the start's pass, once the run's
# record is found; it too asks niwa nothing.
#
# The record key has one writer: state-write-core.sh's core_write_authority,
# opened by AUTHORITY_WRITER=1, which only this script sets. It appends under
# the record's write lock (waiting at most AUTHORITY_LOCK_WAIT seconds, 5),
# entries first and the baseline after, so a baseline write that fails
# leaves entries a later read may repeat, never a baseline without them.
#
# Prints one line, `authority: <n> entries, latest <answered|failed|skipped>`.
# Exit codes: 0 recorded, whatever the read said; 2 a read of the session
# failed; 10 the session holds no record yet; 11 a write failed; 12 the
# record's write lock wasn't had in time; 64 usage. A caller
# that records as a side effect never fails its own step on this exit.
# resume_read is the exception: this is its own action, so a failure there
# holds the run until a later tick's write succeeds.
set -uo pipefail

PROG=authority-refresh
HERE=$(cd "$(dirname "$0")" && pwd)
SESSION= FROM= START=0
usage() { sed -n '/^# Usage:/,/^# --session alone/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --from-detail) [ $# -ge 2 ] && [ -z "$FROM" ] || usage; FROM=$2; shift 2 ;;
        --from-start) START=1; shift ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
# shellcheck source=../../../scripts/lib/session-name.sh
. "$HERE/../../../scripts/lib/session-name.sh" || exit 2
[[ $SESSION =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] && session_name_ok "$SESSION" || usage
[ -z "$FROM" ] || [ "$START" = 0 ] || usage

. "$HERE/state-common.sh"
# shellcheck source=state-read.sh
. "$HERE/state-read.sh"
# shellcheck source=state-write-core.sh
. "$HERE/state-write-core.sh"
AUTHORITY_WRITER=1
CORE_LOCK_WAIT=${AUTHORITY_LOCK_WAIT:-5}
# The entries go to this run's session, whatever a caller's RS_SESSION says.
RS_SESSION=$SESSION

A=$(mktemp -d "${TMPDIR:-/tmp}/authority-refresh.XXXXXX") || lib_die2 "cannot make a temporary directory"
# core_lock chains its unlock onto this trap.
trap 'rm -rf "$A"' EXIT

# The read: the detail posture-read.sh wrote. A detail that can't be read is
# recorded as a failed lookup, so the reader's own failure still shows.
if [ -n "$FROM" ]; then
    jq -e 'type == "object"' "$FROM" > /dev/null 2>&1 && cp "$FROM" "$A/detail" \
        || echo '{"grant_check": {"lookup": "failed", "why": "the read left no detail to record"}}' > "$A/detail"
elif [ "$START" = 1 ]; then
    rs_key "$SESSION" coord/posture.json "$A/detail"
    case $? in
        0) jq -e 'type == "object"' "$A/detail" > /dev/null 2>&1 \
               || echo '{"grant_check": {"lookup": "failed", "why": "the start read left no detail to record"}}' > "$A/detail" ;;
        1) echo '{"grant_check": {"lookup": "skipped", "why": "the run holds no start read"}}' > "$A/detail" ;;
        *) lib_die2 "cannot read session $SESSION's coord/posture.json: $(lib_scrub < "$A/detail.err" | head -3)" ;;
    esac
else
    bash "$HERE/posture-read.sh" --session "$SESSION" --no-seal --detail "$A/detail" > /dev/null 2> /dev/null < /dev/null
    jq -e 'type == "object"' "$A/detail" > /dev/null 2>&1 \
        || echo '{"grant_check": {"lookup": "failed", "why": "the posture read failed"}}' > "$A/detail"
fi
NOW=$(lib_now)

# The baseline as it stands, or null.
rs_key "$SESSION" coord/authority_read.json "$A/base"
case $? in
    0) jq -e 'type == "object"' "$A/base" > /dev/null 2>&1 || echo null > "$A/base" ;;
    1) echo null > "$A/base" ;;
    *) lib_die2 "cannot read session $SESSION's coord/authority_read.json: $(lib_scrub < "$A/base.err" | head -3)" ;;
esac

# {baseline, entries}: the next baseline and the lines to append.
jq -c --slurpfile b "$A/base" --arg now "$NOW" '
    # An RFC 3339 time as epoch seconds; null for anything else.
    def epoch: if type != "string" then null else
        (capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?<f>\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:[0-9]{2})$")? // null)
        | if . == null then null else
            ((.d + "Z") | fromdateiso8601)
            + (if .f then ("0" + .f | tonumber) else 0 end)
            - (if .z == "Z" then 0 else
                (.z[0:1]) as $sg | ((.z[1:3] | tonumber) * 3600 + (.z[4:6] | tonumber) * 60)
                | if $sg == "-" then -. else . end end)
          end end;
    # $a later than $o, both dated.
    def newer($a; $o): ($a | epoch) as $x | ($o | epoch) as $y | $x != null and $y != null and $x > $y;
    def dated($s; $ab): (if $s != null then {since: $s} else {} end) + (if $ab == true then {since_at_or_before: true} else {} end);
    ($b[0]) as $base
    | (.grant_check // {}) as $g
    | if $g.lookup == "answered" and $g.state == "bound" then
        ($g.held // [($g.grant // [])[] | {authority: .}]) as $held
        | ({read_at: $now, state: "bound", held: $held, level: $g.level}
           + ({level_since: $g.level_since, level_since_at_or_before: $g.level_since_at_or_before,
               gate_table: $g.gate_table, parent: $g.parent} | with_entries(select(.value != null)))) as $acc
        | ($base.accepted // null) as $old
        | {baseline: {accepted: $acc, latest: {read_at: $now, lookup: "answered", state: "bound"}},
           entries: (if $old == null then
                [$held[] | {read_at: $now, kind: "start", authority} + dated(.since; .since_at_or_before)]
                + [{read_at: $now, kind: "start", level: $acc.level} + dated($acc.level_since; $acc.level_since_at_or_before)]
              else
                [$held[] | . as $h
                    | (first(($old.held // [])[] | select(.authority == $h.authority)) // null) as $o
                    | select($o == null or newer($h.since; $o.since))
                    | {read_at: $now, kind: "gained", authority} + dated(.since; .since_at_or_before)]
                + [($old.held // [])[] | .authority as $a
                    | select([$held[] | select(.authority == $a)] | length == 0)
                    | {read_at: $now, kind: "lost", authority: $a}]
                + (if $acc.level != $old.level or newer($acc.level_since; $old.level_since)
                   then [{read_at: $now, kind: "moved", level: $acc.level} + dated($acc.level_since; $acc.level_since_at_or_before)]
                   else [] end)
              end)}
      elif $g.lookup == "answered" then
        {baseline: ({latest: {read_at: $now, lookup: "answered", state: ($g.state // "unknown")}}
                    + (if $base.accepted then {accepted: $base.accepted} else {} end)),
         entries: []}
      elif $g.lookup == "failed" then
        (($g.why // "the lookup failed") | tostring) as $how
        | {baseline: ({latest: {read_at: $now, lookup: "failed", how: $how}}
                      + (if $base.accepted then {accepted: $base.accepted} else {} end)),
           entries: (if ($base.latest.lookup // "") == "failed" then [] else [{read_at: $now, kind: "unreadable", how: $how}] end)}
      else
        {baseline: ({latest: {read_at: $now, lookup: "skipped", how: (($g.why // "the read made no lookup") | tostring)}}
                    + (if $base.accepted then {accepted: $base.accepted} else {} end)),
         entries: []}
      end' "$A/detail" > "$A/next" 2> "$A/jq.err" || lib_die2 "the read couldn't be compared: $(lib_scrub < "$A/jq.err" | head -2)"

jq -c '.entries[]' "$A/next" > "$A/lines" || lib_die2 "jq failed"
jq -c '.baseline' "$A/next" > "$A/baseline" || lib_die2 "jq failed"
N=$(grep -c . "$A/lines")

# The entries first, through the record key's one writer, which refuses
# (exit 10) a session holding no record.
core_write_authority "$A/lines"
"$KOTO" context add "$SESSION" coord/authority_read.json --from-file "$A/baseline" < /dev/null > /dev/null 2> "$A/k.err" \
    || { echo "$PROG: the coord/authority_read.json write failed: $(lib_scrub < "$A/k.err" | head -3)" >&2; exit 11; }
printf 'authority: %s entries, latest %s\n' "$N" "$(jq -r '.latest.lookup' "$A/baseline")"
