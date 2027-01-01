#!/usr/bin/env bash
# thrash-check.sh -- whether a session can still continue, from the report its
# own context-size.sh printed. It reads that report and never a transcript, so
# a supervisor on another host runs it on what the session sent.
#
# Usage:
#   scripts/thrash-check.sh [<report-file>]     the report on stdin when no
#                                               file is named, or with `-`
#
# The report is context-size.sh's output: the lines context_tokens,
# boundaries, boundary_turns and window, plus hard_stop when the window is an
# integer, and turns and after_tokens, both or neither, each once, in any
# order. Empty lines are skipped.
#
# Stopping a session helps only when a replacement would gain enough room to be
# worth the handover: it has to start at least an eighth of the window smaller
# than the session's own compactions leave it. A replacement starts at about 3/8
# of a 280000 window, so the limit is half the window (140000 of 280000), or
# 140000 when the window isn't an integer. A compaction that left more than the
# limit counts as near the window, and so does one with no turn before the next
# (`noturn` before the last entry of after_tokens).
#
# While turns equals the newest boundary, what that compaction left isn't known,
# and that never stops a session on its pace. The transcript shows no new
# message yet (context-size.sh's header says which messages it takes for new),
# and context-size.sh prints `noturn` as the last entry. An older one prints the
# size from before the compaction there, which this check doesn't use.
#
# A session can't continue when:
#   - its newest compaction is at most 30 turns old, and its last three fall
#     within 30 assistant turns and all left it near the window, or its last
#     five fall within 240 and all did (reason: thrash, with those three or
#     five turns);
#   - context_tokens is above hard_stop (reason: hard_stop, with both figures).
# Both reasons print when both hold. With no hard_stop line only the first
# applies.
#
# A session whose last three fall within 30 turns, the newest at most 30 turns
# old, but that came back at or below the limit from any of them goes on: its
# compaction works and it refills fast, so the advice line tells it how to read
# less. Five within 240 with any at or below the limit, but not three within
# 30, goes on with no advice. While what the newest left isn't known, three
# within 30 get that advice too, and five within 240 go on without it.
#
# A report with no turns and after_tokens lines comes from an older
# context-size.sh. Its newest compaction counts as recent, and three within 30
# turns gives the advice, never a stop, since nothing says what they left.
#
# Output, on stdout:
#   status: continue                                    exit 0
#   advice: three compactions within 30 turns (<turn> <turn> <turn>); ...
#   status: cant_continue                               exit 1
#   reason: thrash <turn> <turn> <turn> [<turn> <turn>]
#   reason: hard_stop <context_tokens> <hard_stop>
# The advice line prints only when it applies, and never beside a stop.
#
# It parses integers only: every figure is 0 or a positive whole number of at
# most fifteen digits with no sign or leading zero, boundary_turns is `none`
# or such numbers separated by single spaces, and after_tokens is the same for
# the latest five boundaries at most, where any can be `noturn`, the last only
# while turns equals the newest boundary.
# A report line it can't use is refused with its line number and cause, never
# its text.
#
# Exit codes:
#   0  the session can continue, with or without advice
#   1  the session can't continue, with each reason named
#   2  the report is refused, with no status printed. That is never a stop:
#      this check knows nothing about the session. An older copy of it
#      refuses a newer report this way (an unknown key). The causes: an
#      unreadable or missing file, a line not of the form `key: value`, an
#      unknown or repeated key, a missing key, a figure that isn't an integer,
#      a boundaries count that differs from the number of boundary_turns,
#      turns out of order, a hard_stop with a window that isn't an integer or
#      none with one that is, turns without after_tokens or the reverse, a
#      turns figure below the newest boundary, an after_tokens line with the
#      wrong number of entries, or one that ends in `noturn` with turns above
#      the newest boundary, a report over 65,536 bytes or holding a NUL byte,
#      or an empty path argument
#
# bash 3.2.

set -uo pipefail
# Byte lengths and ASCII-only patterns.
export LC_ALL=C

PROG=thrash-check.sh
MAX_BYTES=65536
# Three compactions within SPAN turns are a fast refill, and nothing counts
# once the newest is more than SPAN turns old. LONG compactions within
# LONG_SPAN turns are the longer stretch. context-size.sh reports the sizes of
# the latest five boundaries at most, so a change to LONG changes it there too.
SPAN=30
LONG=5
LONG_SPAN=240
# The limit without an integer window: half of 280000.
DEFAULT_LIMIT=140000

refuse() {
    printf '%s: %s\n' "$PROG" "$1" >&2
    printf '%s: no status: a refused report is not a stop\n' "$PROG" >&2
    exit 2
}

is_int() {
    [[ $1 =~ ^(0|[1-9][0-9]{0,14})$ ]]
}

if [ "$#" -gt 1 ]; then
    refuse "usage: thrash-check.sh [<report-file>]"
fi
if [ "$#" -eq 1 ] && [ -z "$1" ]; then
    refuse "an empty report path"
fi
src=${1:--}

# At most MAX_BYTES + 1 bytes go to a private copy first. Command
# substitution drops trailing newlines and NUL bytes, so the size and the NUL
# test are taken on the copy's bytes, before anything is parsed.
COPY=$(mktemp "${TMPDIR:-/tmp}/thrash-check.XXXXXX") || refuse "could not make a temporary file"
trap 'case "$COPY" in */thrash-check.*) rm -f "$COPY" ;; esac' EXIT
if [ "$src" != "-" ]; then
    [ -e "$src" ] || refuse "no such report file"
    [ -f "$src" ] || refuse "the report is not a regular file"
    [ -r "$src" ] || refuse "the report file is not readable"
    head -c "$((MAX_BYTES + 1))" -- "$src" >"$COPY" || refuse "the report file could not be read"
else
    head -c "$((MAX_BYTES + 1))" >"$COPY" || refuse "the report could not be read from stdin"
fi
size=$(wc -c <"$COPY") || refuse "the report copy could not be measured"
size=${size//[!0-9]/}
if [ "$size" -gt "$MAX_BYTES" ]; then
    refuse "the report is over $MAX_BYTES bytes"
fi
kept=$(tr -d '\000' <"$COPY" | wc -c) || refuse "the report copy could not be measured"
kept=${kept//[!0-9]/}
if [ "$kept" -ne "$size" ]; then
    refuse "the report holds a NUL byte"
fi
report=$(cat -- "$COPY") || refuse "the report copy could not be read"

ctx="" nb="" turns="" window="" hard="" now="" after=""
# The lines these keys sit on, for the refusals made after the loop.
nb_line="" turns_line="" now_line="" after_line=""
seen=" "
n=0
while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    [ -n "$line" ] || continue
    if [[ ! $line =~ ^([a-z_]+):\ (.*)$ ]]; then
        refuse "line $n: not a key: value line"
    fi
    key=${BASH_REMATCH[1]}
    val=${BASH_REMATCH[2]}
    case "$key" in
    context_tokens | boundaries | boundary_turns | window | hard_stop | turns | after_tokens) ;;
    *) refuse "line $n: unknown key" ;;
    esac
    case "$seen" in
    *" $key "*) refuse "line $n: $key appears twice" ;;
    esac
    seen="$seen$key "
    case "$key" in
    context_tokens)
        is_int "$val" || refuse "line $n: context_tokens is not an integer"
        ctx=$val
        ;;
    boundaries)
        is_int "$val" || refuse "line $n: boundaries is not an integer"
        nb=$val
        nb_line=$n
        ;;
    boundary_turns)
        if [ "$val" != "none" ] && [[ ! $val =~ ^(0|[1-9][0-9]{0,14})(\ (0|[1-9][0-9]{0,14}))*$ ]]; then
            refuse "line $n: boundary_turns is not none or integers separated by single spaces"
        fi
        turns=$val
        turns_line=$n
        ;;
    window)
        if [ "$val" != "invalid" ] && [ "$val" != "unset" ] && ! is_int "$val"; then
            refuse "line $n: window is not an integer, invalid or unset"
        fi
        window=$val
        ;;
    hard_stop)
        is_int "$val" || refuse "line $n: hard_stop is not an integer"
        hard=$val
        ;;
    turns)
        is_int "$val" || refuse "line $n: turns is not an integer"
        now=$val
        now_line=$n
        ;;
    after_tokens)
        if [ "$val" != "none" ] && [[ ! $val =~ ^(noturn|0|[1-9][0-9]{0,14})(\ (noturn|0|[1-9][0-9]{0,14}))*$ ]]; then
            refuse "line $n: after_tokens is not none or integers and noturn separated by single spaces"
        fi
        after=$val
        after_line=$n
        ;;
    esac
done <<<"$report"

for key in context_tokens boundaries boundary_turns window; do
    case "$seen" in
    *" $key "*) ;;
    *) refuse "the report has no $key line" ;;
    esac
done
if is_int "$window"; then
    [ -n "$hard" ] || refuse "the window is an integer but the report has no hard_stop line"
elif [ -n "$hard" ]; then
    refuse "the report has a hard_stop line but the window is not an integer"
fi
if [ -n "$now" ] && [ -z "$after" ]; then
    refuse "the report has a turns line but no after_tokens line"
elif [ -z "$now" ] && [ -n "$after" ]; then
    refuse "the report has an after_tokens line but no turns line"
fi

if [ "$turns" = "none" ]; then
    set --
else
    # shellcheck disable=SC2086
    set -- $turns
fi
[ "$#" -eq "$nb" ] || refuse "lines $nb_line and $turns_line: the boundaries count differs from the number of boundary_turns"

prev=""
for t in "$@"; do
    if [ -n "$prev" ] && [ "$t" -lt "$prev" ]; then
        refuse "line $turns_line: boundary_turns is out of order"
    fi
    prev=$t
done
if [ -n "$now" ] && [ -n "$prev" ] && [ "$now" -lt "$prev" ]; then
    refuse "line $now_line: turns is below the newest boundary"
fi

# The turns of the last three and the last LONG boundaries, when there are
# that many and they fall within their span, and only while the newest is
# recent. An older report has no turns line, so its newest counts as recent.
fast="" long=""
if [ -n "$prev" ] && { [ -z "$now" ] || [ $((now - prev)) -le "$SPAN" ]; }; then
    if [ "$nb" -ge 3 ]; then
        first=${*:nb-2:1}
        [ $((prev - first)) -gt "$SPAN" ] || fast="${*:nb-2}"
    fi
    if [ "$nb" -ge "$LONG" ]; then
        first=${*:nb-LONG+1:1}
        [ $((prev - first)) -gt "$LONG_SPAN" ] || long="${*:nb-LONG+1}"
    fi
fi

# How many of the latest compactions in a row, the newest first, left the
# session near its window. An older report doesn't say, so none did.
near=0 size=""
if [ -n "$after" ]; then
    limit=$DEFAULT_LIMIT
    if is_int "$window"; then
        limit=$((window / 2))
    fi
    if [ "$after" = "none" ]; then
        set --
    else
        # shellcheck disable=SC2086
        set -- $after
    fi
    want=$nb
    [ "$want" -le "$LONG" ] || want=$LONG
    [ "$#" -eq "$want" ] || refuse "line $after_line: after_tokens doesn't hold one entry for each of the latest $LONG boundaries at most"
    for size in "$@"; do
        if [ "$size" = "noturn" ] || [ "$size" -gt "$limit" ]; then
            near=$((near + 1))
        else
            near=0
        fi
    done
    # No new message since the newest compaction: what it left isn't known, and
    # a size in its place is from before it. $size still holds the last entry,
    # the newest compaction's, from the loop above.
    if [ -n "$prev" ] && [ "$now" -eq "$prev" ]; then
        near=0
    elif [ "$size" = "noturn" ]; then
        refuse "line $after_line: after_tokens ends in noturn but turns is above the newest boundary"
    fi
fi

thrash="" advice=""
if [ -n "$fast" ] && [ "$near" -ge 3 ]; then
    thrash=$fast
elif [ -n "$long" ] && [ "$near" -ge "$LONG" ]; then
    thrash=$long
elif [ -n "$fast" ]; then
    advice=$fast
fi

over=""
if [ -n "$hard" ] && [ "$ctx" -gt "$hard" ]; then
    over="$ctx $hard"
fi

if [ -z "$thrash" ] && [ -z "$over" ]; then
    printf 'status: continue\n'
    [ -z "$advice" ] || printf 'advice: three compactions within %s turns (%s); do large reads through local agents that return short answers. This ends once the latest three span more than %s turns or the newest is more than %s turns old.\n' "$SPAN" "$advice" "$SPAN" "$SPAN"
    exit 0
fi
printf 'status: cant_continue\n'
[ -z "$thrash" ] || printf 'reason: thrash %s\n' "$thrash"
[ -z "$over" ] || printf 'reason: hard_stop %s\n' "$over"
exit 1
