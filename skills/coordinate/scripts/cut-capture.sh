#!/usr/bin/env bash
# cut-capture.sh -- find a coordinator session's context cuts and send each
# one once, as a coordinator-cut / cut event, through scripts/emit-event.sh.
# docs/designs/DESIGN-coordinator-succession-context-breakdown.md is the
# design; cut-breakdown.jq turns a transcript into the records.
#
# Usage:
#   cut-capture.sh compute --transcript <file> --events <file>
#                  --capture <loop|takeover|close|reap|stale> [--session <id>]
#   cut-capture.sh gate --session <koto session>
#
# compute is offline: it reads a saved transcript and a koto state file (its
# header line, then its events) and prints one NDJSON line per finished cut,
# keys sorted, so the same input always prints the same bytes. It sends
# nothing and writes nothing. --session names the agent session the
# transcript belongs to; without it the transcript's file name gives it when
# that name is a session id, and the boundary entry's sessionId otherwise.
# Exit 0 on success (no cut prints nothing), 64 on a usage error, 2 when an
# input can't be read.
#
# gate is the cut_capture gate on the coordinate template's loop read states
# (pick_facts and take_report). It always exits 0 and prints nothing, so no
# transition can read it, and every step that can't go on stops quietly:
#
#   1. The caller is CLAUDE_CODE_SESSION_ID, a Claude session id. The run's
#      driver is record/meta's `driver`, the session koto recorded at the
#      run's latest takeover or creation; a caller that isn't it sends
#      nothing. A run with no recorded driver (a fresh start that was never
#      taken over) is driven by whoever ticks it, as the record writers'
#      driver check treats it.
#   2. The caller's transcript is the one `<id>.jsonl` under
#      $HOME/.claude/projects (directly or one directory down). None, no
#      gate.
#   3. compute runs with --capture loop over it and the run's koto state
#      file. Each cut whose id isn't on the run's `telemetry/cuts-sent`
#      ledger is sent with emit-event.sh --status; a cut the sender didn't
#      run for (the off switch, no sender, the date gate) stays pending.
#   4. When at least one was sent, the ledger is rewritten whole, one line
#      per sent cut: `<cut id> <cut.at>`, with `koto context add
#      --from-file`.
#
# Requires: bash 3.2+, jq, koto.

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd -P)
ROOT=$(cd "$HERE/../../.." && pwd -P)
PROG_JQ="$HERE/cut-breakdown.jq"
CLASSES_TSV="$HERE/cut-classes.tsv"
EMIT="$ROOT/scripts/emit-event.sh"
KOTO=${KOTO_BIN:-koto}
LEDGER_KEY=telemetry/cuts-sent

RE_CLAUDE_ID='^[0-9a-f][0-9a-f-]{7,63}$'
RE_KOTO_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$'
RE_ID='^[A-Za-z0-9._:-]{1,128}$'

usage() {
    echo "usage: cut-capture.sh compute --transcript <file> --events <file> --capture <loop|takeover|close|reap|stale> [--session <id>]" >&2
    echo "       cut-capture.sh gate --session <koto session>" >&2
    exit 64
}

# cc_compute <transcript> <events> <capture> <session>: the NDJSON records.
cc_compute() {
    local t=$1 e=$2 cap=$3 sess=$4
    [ -r "$t" ] || return 2
    [ -r "$e" ] || return 2
    jq -n -c --rawfile t "$t" --rawfile e "$e" --rawfile r "$CLASSES_TSV" --arg cap "$cap" --arg s "$sess" '{
        transcript: [$t | split("\n")[] | select(length > 0) | (fromjson? // empty)],
        events: [$e | split("\n")[] | select(length > 0) | (fromjson? // empty)],
        capture: $cap, session: $s, rules: $r}' \
        | jq -c -S -f "$PROG_JQ"
}

cmd_compute() {
    local t="" e="" cap="" sess=""
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --transcript) [ "$#" -ge 2 ] || usage; t=$2; shift ;;
            --events) [ "$#" -ge 2 ] || usage; e=$2; shift ;;
            --capture) [ "$#" -ge 2 ] || usage; cap=$2; shift ;;
            --session) [ "$#" -ge 2 ] || usage; sess=$2; shift ;;
            *) usage ;;
        esac
        shift
    done
    [ -n "$t" ] && [ -n "$e" ] || usage
    case "$cap" in loop | takeover | close | reap | stale) ;; *) usage ;; esac
    if [ -z "$sess" ]; then
        sess=$(basename -- "$t")
        sess=${sess%.jsonl}
        # A file not named after a session id (a fixture's transcript.jsonl)
        # leaves the session to the boundary entry's own sessionId.
        [[ "$sess" =~ $RE_CLAUDE_ID ]] || sess=""
    fi
    [[ "$sess" =~ $RE_ID ]] || sess=""
    cc_compute "$t" "$e" "$cap" "$sess" || { echo "cut-capture: compute: an input could not be read" >&2; exit 2; }
}

# cc_driver <koto session> <file>: the run's recorded driver into <file>,
# empty when none is recorded. record/meta is read through the record's seam
# (state-read.sh --meta, which prints {} when the run holds none), so this
# script reads no record/ key itself. Fails when record/meta exists but can't
# be read, so an unreadable record sends nothing.
cc_driver() {
    bash "$HERE/state-read.sh" --session "$1" --meta </dev/null >"$2.meta" 2>/dev/null || return 1
    jq -r 'if type != "object" then error("meta")
        elif (.driver // "") == "" then ""
        elif (.driver | type) == "string" then .driver
        else error("driver") end' "$2.meta" >"$2" 2>/dev/null
}

# cc_transcript <id>: the path of the session's transcript, if there is one.
cc_transcript() {
    local base="$HOME/.claude/projects" f
    [ -d "$base" ] || return 1
    if [ -f "$base/$1.jsonl" ]; then printf '%s' "$base/$1.jsonl"; return 0; fi
    for f in "$base"/*/"$1.jsonl"; do
        [ -f "$f" ] && { printf '%s' "$f"; return 0; }
    done
    return 1
}

# cc_gate <koto session> <scratch dir>
cc_gate() {
    local s=$1 d=$2 caller drv t dir events line id at sent=0 kv
    local -a args
    caller=${CLAUDE_CODE_SESSION_ID:-}
    [[ "$caller" =~ $RE_CLAUDE_ID ]] || return 0
    [[ "$s" =~ $RE_KOTO_SESSION ]] || return 0
    command -v jq >/dev/null 2>&1 || return 0
    command -v "$KOTO" >/dev/null 2>&1 || return 0
    [ -n "${HOME:-}" ] || return 0

    cc_driver "$s" "$d/driver" || return 0
    drv=$(cat "$d/driver")
    [ -z "$drv" ] || [ "$drv" = "$caller" ] || return 0

    t=$(cc_transcript "$caller") || return 0

    events="$d/events.jsonl"
    : >"$events"
    dir=$("$KOTO" session dir "$s" </dev/null 2>/dev/null) || dir=""
    [ -n "$dir" ] && [ -f "$dir/koto-$s.state.jsonl" ] && events="$dir/koto-$s.state.jsonl"

    cc_compute "$t" "$events" loop "$caller" >"$d/cuts" 2>/dev/null || return 0
    [ -s "$d/cuts" ] || return 0

    if ! "$KOTO" context get "$s" "$LEDGER_KEY" </dev/null >"$d/ledger" 2>/dev/null; then
        "$KOTO" context exists "$s" "$LEDGER_KEY" </dev/null >/dev/null 2>&1
        [ "$?" = 1 ] || return 0
        : >"$d/ledger"
    fi
    cp "$d/ledger" "$d/ledger.new" || return 0

    while IFS= read -r line; do
        id=$(printf '%s' "$line" | jq -r '."cut.id" // ""' 2>/dev/null) || continue
        [[ "$id" =~ $RE_ID ]] || continue
        awk -v id="$id" '$1 == id { found = 1 } END { exit !found }' "$d/ledger.new" && continue
        at=$(printf '%s' "$line" | jq -r '."cut.at" // ""' 2>/dev/null) || at=""
        args=()
        while IFS= read -r kv; do
            [ -n "$kv" ] && args+=("$kv")
        done <<EOF
$(printf '%s' "$line" | jq -r 'to_entries[] | "\(.key)=\(.value)"' 2>/dev/null)
EOF
        bash "$EMIT" event --status --scope coordinator-cut --kind cut "${args[@]}" \
            </dev/null >/dev/null 2>&1 || continue
        printf '%s %s\n' "$id" "${at:-0}" >>"$d/ledger.new"
        sent=1
    done <"$d/cuts"

    [ "$sent" = 1 ] || return 0
    "$KOTO" context add "$s" "$LEDGER_KEY" --from-file "$d/ledger.new" </dev/null >/dev/null 2>&1
    return 0
}

cmd_gate() {
    local s=""
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --session) [ "$#" -ge 2 ] || exit 0; s=$2; shift ;;
            *) exit 0 ;;
        esac
        shift
    done
    local d
    d=$(mktemp -d "${TMPDIR:-/tmp}/cut-capture.XXXXXX" 2>/dev/null) || exit 0
    cc_gate "$s" "$d" </dev/null >/dev/null 2>&1
    rm -rf "$d"
    exit 0
}

case "${1:-}" in
    compute) shift; cmd_compute "$@" ;;
    gate) shift; cmd_gate "$@" ;;
    *) usage ;;
esac
