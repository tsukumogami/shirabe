#!/usr/bin/env bash
# context-size.sh -- a session's own context size, read from its transcript
# right after a compaction, with its compaction boundaries and the window in
# force.
#
# Usage:
#   scripts/context-size.sh <transcript.jsonl>
#
# Output, on stdout, one `key: value` line each, so a session can send it to
# a supervisor as text:
#
#   context_tokens: 141822
#   boundaries: 2
#   boundary_turns: 361 742
#   window: 280000
#   hard_stop: 350000
#   turns: 760
#   after_tokens: 61204 58990
#
#   context_tokens  the input total (input_tokens plus cache_read_input_tokens
#                   plus cache_creation_input_tokens) of the newest assistant
#                   message after the latest compact_boundary record, or in
#                   the whole transcript when it has no boundary.
#   boundaries      how many compact_boundary records the transcript holds.
#   boundary_turns  the assistant turn at which each boundary fell: the number
#                   of assistant turns before it. `none` with no boundary.
#   window          CLAUDE_CODE_AUTO_COMPACT_WINDOW when it is a positive
#                   integer of at most nine digits, `invalid` when it is set
#                   to anything else (the empty string included), `unset`
#                   when it isn't set.
#   hard_stop       1.25 times the window, rounded down; printed only when
#                   the window is an integer.
#   turns           the assistant turns so far.
#   after_tokens    what each of the latest five boundaries at most left: the
#                   input total of the first assistant turn that began after
#                   it, in the order of boundary_turns. `none` with no
#                   boundary. `noturn` has two meanings. Before the last entry:
#                   no turn began before the next boundary. As the last entry:
#                   no new message has begun since the newest one, so what
#                   it left isn't known yet. A message that began before the
#                   boundary carries the size from before it, which is not
#                   printed there. turns equals the newest of boundary_turns
#                   until the transcript shows a new message. An earlier entry
#                   can still hold the size from before its boundary, when the
#                   next one came before a new message.
#
# A message began before a boundary when a main-chain record with its id, or the
# main-chain record its first one names as its parent (parentUuid), was written
# before that boundary. Wherever its records stand, it is a turn before that
# boundary, and when it was the first to begin after an earlier one, its size is
# what that earlier one left. One first written after the boundary counts as new
# when it names no such parent.
#
# turns and after_tokens come last, so a report without them is one an older
# context-size.sh printed. An older thrash-check.sh doesn't know them and
# refuses the report with exit 2 and no status, which is not a stop: the
# session's own status lines stand. Don't drop the two lines to get an answer
# from it: the older check stops a session on pace alone. A check that knows the
# lines but not a last `noturn` refuses that report the same way, until the next
# message.
#
# An assistant turn is one message id. Claude Code writes one record per
# content block, so several records can share an id; they count as one turn,
# and the figure comes from that id's last record. A record is a turn only
# when it is the main chain's (isSidechain not true), names a model other
# than `<synthetic>` (a synthetic record has no model call behind it), and
# carries a string message id and usage counts that are whole numbers below
# 10^15 (a missing count reads as 0) whose total is also below 10^15, so the
# report never holds a figure thrash-check.sh would refuse.
# Sidechain records are never boundaries either.
#
# It reads only record types, those flags, the message and record ids and the
# usage integers. It prints no transcript text, not even an id, and its error
# lines name only the path it was given. A line that isn't a JSON object, such
# as a half-written last line, is skipped. It reads nothing from the working
# directory, so it gives the same report from any directory, the workspace
# root included.
#
# Exit codes:
#   0  the report is printed
#   1  refused, with the path and cause named and no figure printed: no
#      argument or more than one, a missing path, a directory, anything other
#      than a regular file (a FIFO, a device), an unreadable or empty file,
#      or no qualifying assistant message after the latest boundary
#   2  an environment fault: jq is not on PATH, or jq failed
#
# bash 3.2.

set -uo pipefail

PROG=context-size.sh

refuse() {
    printf '%s: %s\n' "$PROG" "$1" >&2
    exit 1
}

fault() {
    printf '%s: %s\n' "$PROG" "$1" >&2
    exit 2
}

# Control characters in the path become `?`, so a name can't move the cursor
# or forge a line of its own.
clean() {
    printf '%s' "$1" | LC_ALL=C tr '[:cntrl:]' '?'
}

if [ "$#" -ne 1 ]; then
    refuse "usage: context-size.sh <transcript.jsonl>"
fi
path=$1
shown=$(clean "$path")

[ -n "$path" ] || refuse "no transcript path given"
if [ ! -e "$path" ]; then
    refuse "$shown: no such transcript"
fi
if [ -d "$path" ]; then
    refuse "$shown: is a directory, not a transcript"
fi
if [ ! -f "$path" ]; then
    refuse "$shown: not a regular file"
fi
if [ ! -r "$path" ]; then
    refuse "$shown: not readable"
fi
if [ ! -s "$path" ]; then
    refuse "$shown: empty transcript"
fi

if ! command -v jq >/dev/null 2>&1; then
    fault "no JSON reader: jq is not on PATH"
fi

# One pass over the transcript. The program emits integers and two words only:
# the newest figure after the latest boundary (or null when there is none), the
# boundary count, the turns, each boundary's turn, then what each of the latest
# five boundaries left (or noturn). Five is LONG in thrash-check.sh, which
# refuses a report with any other number of them.
# `ids` and `uuids` hold, for each message and each record, how many boundaries
# came before it began: fewer than there are now means before the latest one.
# A record takes its parent's number only for the message it begins, never for
# itself, so one late message can't make the new ones after it look old.
# `counted` holds the messages that are turns; one that began before a boundary
# moves the turn of that boundary and of each later one.
# `firsts` holds, for each boundary, the first turn that began after it, whose
# size is that boundary's entry in `after`. `stale` is the message from before
# the latest boundary whose size stands there until such a turn comes. With none
# at the end, the latest entry is noturn, whatever `stale` says.
# shellcheck disable=SC2016
PROGRAM='
def whole: type == "number" and . >= 0 and . == floor and . < 1e15;
def count: if . == null or . == 0 then 0 elif whole then . else null end;
def usage_total:
  (.input_tokens | count) as $a
  | (.cache_read_input_tokens | count) as $b
  | (.cache_creation_input_tokens | count) as $c
  | if $a == null or $b == null or $c == null then null
    else ($a + $b + $c) | (if . < 1e15 then . else null end) end;
reduce (inputs | fromjson? | select(type == "object")) as $r
  ({turns: 0, ids: {}, uuids: {}, counted: {}, bounds: [], last: null, after: [],
    firsts: [], stale: null};
   if ($r.isSidechain == true) then .
   else
   (if $r.type == "system" and $r.subtype == "compact_boundary" then
      .bounds += [.turns] | .last = null | .after += ["noturn"]
      | .firsts += [null] | .stale = null
    else . end)
   | (.bounds | length) as $now
   | (if ($r.uuid | type) == "string" and .uuids[$r.uuid] == null
      then .uuids[$r.uuid] = $now else . end)
   | if $r.type == "assistant"
        and ($r.message | type) == "object"
        and ($r.message.id | type) == "string" then
     ($r.message.id) as $id
     | (if .ids[$id] == null then
          .ids[$id] = ((if ($r.parentUuid | type) == "string"
                        then .uuids[$r.parentUuid] else null end) // $now)
        else . end)
     | .ids[$id] as $began
     | if ($r.message.model | type) == "string"
        and $r.message.model != "<synthetic>"
        and ($r.message.usage | type) == "object"
        and ($r.message.usage | usage_total) != null then
       (if .counted[$id] then .
        else .counted[$id] = true | .turns += 1
          | (if $began < $now
             then .bounds |= .[:$began] + (.[$began:] | map(. + 1)) else . end)
        end)
       | .last = ($r.message.usage | usage_total)
       | (if $began > 0 then
            (if .firsts[$began - 1] == null then .firsts[$began - 1] = $id else . end)
            | (if .firsts[$began - 1] == $id then .after[$began - 1] = .last else . end)
          else . end)
       | (if $began < $now and .firsts[-1] == null then
            (if .stale == null then .stale = $id else . end)
            | (if .stale == $id then .after[-1] = .last else . end)
          else . end)
     else . end
   else . end
   end)
| (if (.bounds | length) > 0 and .firsts[-1] == null then .after[-1] = "noturn" else . end)
| [(if .last == null then "null" else (.last | tostring) end),
   (.bounds | length | tostring), (.turns | tostring)]
  + (.bounds | map(tostring)) + (.after[-5:] | map(tostring))
| join(" ")
'

if ! out=$(jq -n -R -r "$PROGRAM" <"$path" 2>/dev/null); then
    fault "jq could not read $shown"
fi

# shellcheck disable=SC2086
set -- $out
[ "$#" -ge 3 ] || fault "jq gave no report for $shown"
last=$1
nb=$2
count=$3
shift 3

case "$last" in
null) refuse "$shown: no assistant usage after the latest compaction boundary" ;;
esac
if [[ ! $last =~ ^[0-9]+$ ]] || [[ ! $nb =~ ^[0-9]+$ ]] || [[ ! $count =~ ^[0-9]+$ ]]; then
    fault "jq gave a malformed report for $shown"
fi
sizes=$nb
[ "$sizes" -le 5 ] || sizes=5
[ "$#" -eq "$((nb + sizes))" ] || fault "jq gave a malformed report for $shown"

if [ "$nb" -eq 0 ]; then
    turns=none
    after=none
else
    turns="${*:1:nb}"
    after="${*:nb+1}"
fi

window=unset
hard_stop=""
if [ -n "${CLAUDE_CODE_AUTO_COMPACT_WINDOW+set}" ]; then
    w=$CLAUDE_CODE_AUTO_COMPACT_WINDOW
    if [[ $w =~ ^[1-9][0-9]{0,8}$ ]]; then
        window=$w
        hard_stop=$((w * 5 / 4))
    else
        window=invalid
    fi
fi

printf 'context_tokens: %s\n' "$last"
printf 'boundaries: %s\n' "$nb"
printf 'boundary_turns: %s\n' "$turns"
printf 'window: %s\n' "$window"
if [ -n "$hard_stop" ]; then
    printf 'hard_stop: %s\n' "$hard_stop"
fi
printf 'turns: %s\n' "$count"
printf 'after_tokens: %s\n' "$after"
exit 0
