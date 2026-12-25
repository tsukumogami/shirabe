#!/usr/bin/env bash
# teardown-waiting.sh -- since when each instance niwa hasn't checked yet has
# been waiting, and the line that names one that has waited too long
# (shirabe#3017, docs/designs/current/DESIGN-coordinator-teardown-question.md).
#
# niwa answers a teardown's question with `reached: false` when it ran out of
# time before it checked the instance. That is never a defect, however often it
# happens, so the wait is shown instead: the session's context key
# coord/teardown_waiting.json holds, per instance, {topic, since, out_of_time}.
# `since` is epoch seconds, set by the first such answer and kept by later
# ones, unless it lies in the future, which moves back to now; `out_of_time`
# is niwa's newest word for what ran out, "" for none.
#
# Usage:
#   teardown-waiting.sh note --session <s> --instance <n> [--topic <t>]
#                            [--out-of-time <word>]
#       niwa didn't reach the instance: start its clock, or keep it running.
#       Without --topic, `clear --topic` (a retired row) can't find the entry.
#   teardown-waiting.sh clear --session <s> (--instance <n> | --topic <t>)
#       It was checked, or its teardown was confirmed: drop its entry.
#       Nothing is written when there is none. A stranded unit's row is
#       retired with nobody having checked its instance, so the coordinator
#       runs this by hand once niwa has answered `removed` or `held` for it
#       (not `could-not-check`, and not `reached: false`), or a `niwa list
#       --json` that succeeded at the workspace's root no longer names it and
#       its directory is gone.
#   teardown-waiting.sh overdue --session <s>
#       One line per instance waiting longer than the limit, nothing for none.
#
# A key that can't be read is never written over, so one failed read can't
# drop the other instances' entries. One that reads but holds no JSON object
# names nobody: clear and overdue fail on it, and note says so and starts over.
# Only the run that holds the key ever writes it, so a write takes no lock:
# clear one by hand while no teardown of that run is under way.
#
# Exit codes: 0 done; 2 the key couldn't be read or written; 64 usage.
#
# Environment: KOTO names the tool, TEARDOWN_WAITING_NOW the time in epoch
# seconds (tests). bash 3.2.
set -uo pipefail

PROG=teardown-waiting
KOTO="${KOTO:-koto}"
KEY=coord/teardown_waiting.json
# How long an instance waits before it is named, in seconds: 24 hours. That
# outlasts one busy night on the host, and still names the instance the next
# day. It is elapsed time and not a number of asks, because a coordinator asks
# at no fixed interval.
UNCHECKED_LIMIT_SECS=86400

usage() { sed -n '/^# Usage:/,/^# A key that/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 64; }

[ $# -ge 1 ] || usage
MODE=$1; shift
case "$MODE" in note | clear | overdue) ;; *) usage ;; esac
SESSION="" INSTANCE="" TOPIC="" WORD=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --instance) [ $# -ge 2 ] || usage; INSTANCE=$2; shift 2 ;;
        --topic) [ $# -ge 2 ] || usage; TOPIC=$2; shift 2 ;;
        --out-of-time) [ $# -ge 2 ] || usage; WORD=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
case "$MODE" in
    note) [ -n "$INSTANCE" ] || usage ;;
    clear) [ -n "$INSTANCE$TOPIC" ] || usage ;;
esac
NOW=${TEARDOWN_WAITING_NOW:-$(date +%s)}
case "$NOW" in '' | *[!0-9]*) usage ;; esac

T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-waiting.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
fail() {
    printf '%s: %s: %s\n' "$PROG" "$1" "$(tail -n 1 "$T/err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)" >&2
    exit 2
}

: >"$T/err"
"$KOTO" context exists "$SESSION" "$KEY" </dev/null >"$T/out" 2>"$T/err"
case $? in
    0)
        "$KOTO" context get "$SESSION" "$KEY" </dev/null >"$T/raw" 2>"$T/err" || fail "cannot read $KEY"
        # -e fails on an empty value too, which jq would otherwise pass over.
        # Some jq versions exit 0 on it even so, hence the size check.
        if ! jq -ce 'objects' "$T/raw" >"$T/was" 2>"$T/err" || [ ! -s "$T/was" ]; then
            [ -s "$T/err" ] || echo 'it holds no object' >"$T/err"
            [ "$MODE" = note ] || fail "cannot use $KEY"
            echo "$PROG: $KEY held no object, so the waits it kept are lost and start over" >&2
            echo '{}' >"$T/was"
        fi ;;
    1) echo '{}' >"$T/was" ;;
    *) fail "cannot look up $KEY" ;;
esac

case "$MODE" in
    note)
        jq -c --arg i "$INSTANCE" --arg t "$TOPIC" --arg w "$WORD" --argjson now "$NOW" '
            # A start in the future, from a clock since set back, would hide the wait.
            (.[$i] | if type == "object" and (.since | type) == "number" then ([.since, $now] | min) else $now end) as $since
            | .[$i] = {topic: $t, since: $since, out_of_time: $w}' "$T/was" >"$T/new" 2>"$T/err" || fail "cannot build $KEY" ;;
    clear)
        jq -c --arg i "$INSTANCE" --arg t "$TOPIC" '
            with_entries(select((($i != "" and .key == $i)
                or ($t != "" and (.value | type) == "object" and .value.topic == $t)) | not))' "$T/was" >"$T/new" 2>"$T/err" || fail "cannot build $KEY"
        cmp -s "$T/was" "$T/new" && exit 0 ;;
    overdue)
        jq -r --argjson now "$NOW" --argjson limit "$UNCHECKED_LIMIT_SECS" '
            def clean: tostring | gsub("[[:cntrl:]]"; "") | .[0:300];
            to_entries[] | select((.value | type) == "object" and (.value.since | type) == "number")
            | ($now - .value.since) as $wait | select($wait > $limit)
            | ((.value.out_of_time // "") | clean) as $w
            | "Not checked yet: \(.key | clean), waiting \($wait / 3600 | floor)h; \(if $w == "" then "no reason given" else "\($w) ran out of time" end). The wait itself is not a defect."' \
            "$T/was" 2>"$T/err" || fail "cannot read $KEY"
        exit 0 ;;
esac
"$KOTO" context add "$SESSION" "$KEY" --from-file "$T/new" </dev/null >"$T/out" 2>"$T/err" || fail "cannot store $KEY"
