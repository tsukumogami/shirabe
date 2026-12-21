#!/usr/bin/env bash
# set-aside.sh -- what a takeover couldn't read and nobody has settled yet
# (the run's context key coord/set-aside.json, state-write-core.sh's
# core_fit_carried), and the one way an item leaves it.
#
# Every reconcile report names the items still there, and a hand-over carries
# them, so an item is named again until it is settled here.
#
# Usage:
#   set-aside.sh --session S                             list the items
#   set-aside.sh --session S --settle <section>:<name>   drop one, settled
#   add: [--scope roadmap|discipline --name <name> --repo <owner/repo>
#        --skip-session-checks]                            (tests)
#
# The session gives the scope, the name and the host.
#
# Settle an item once GitHub and this host have said what it was and the
# record holds what you confirmed, or once you've reported up that it can't be
# settled. The last one settled removes the key.
#
# Output: an `item=<section>:<name> value=<its value, JSON>` line for each item
# listed, or `settled=` with the same for the one dropped; then `left=<count>`.
#
# Exit codes: 0 done; 2 a read failed; 10 this session doesn't drive the run
# (lib_write_guard), only for --settle; 11 the write failed; 12 another writer
# holds the record; 64 usage; 65 no item has that name, what is there on
# stderr.
#
# Requires: bash 3.2+, jq, koto.
set -uo pipefail

PROG=set-aside
HERE=$(cd "$(dirname "$0")" && pwd)
SESSION= SCOPE= NAME= REPO= ITEM=
usage() { sed -n '/^# Usage:/,/^# The session gives/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --scope) [ $# -ge 2 ] || usage; SCOPE=$2; shift 2 ;;
        --name) [ $# -ge 2 ] || usage; NAME=$2; shift 2 ;;
        --repo) [ $# -ge 2 ] || usage; REPO=$2; shift 2 ;;
        --skip-session-checks) SKIP_CHECKS=1; shift ;;
        --settle) [ $# -ge 2 ] && [ -n "$2" ] && [ -z "$ITEM" ] || usage; ITEM=$2; shift 2 ;;
        *) usage ;;
    esac
done
[[ $SESSION =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || usage

# shellcheck source=state-common.sh
. "$HERE/state-common.sh"
# shellcheck source=state-read.sh
. "$HERE/state-read.sh"
# shellcheck source=state-write-core.sh
. "$HERE/state-write-core.sh"
lib_facts
KEY=coord/set-aside.json

T=$(mktemp -d "${TMPDIR:-/tmp}/set-aside.XXXXXX") || lib_die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT
if [ -n "$ITEM" ]; then
    lib_write_guard
    core_lock "$SESSION"
fi

rs_key "$SESSION" "$KEY" "$T/was"
case $? in
    0) jq -e 'type == "array"' "$T/was" > /dev/null 2>&1 || lib_die2 "$SESSION's $KEY isn't a list; read it with koto context get" ;;
    1) echo '[]' > "$T/was" ;;
    *) lib_die2 "cannot read $SESSION's $KEY: $(lib_scrub < "$T/was.err" | head -3)" ;;
esac
# lines <word> [<item>]: one line per item, or the named one's.
lines() {
    jq -r -L "$HERE" --arg w "$1" --arg i "${2:-}" 'include "state-schema";
        .[] | select($i == "" or aside_label == $i) | "\($w)=\(aside_label) value=\(.value | tojson)"' "$T/was"
}
if [ -z "$ITEM" ]; then
    lines item || lib_die2 "$SESSION's $KEY couldn't be read"
    printf 'left=%s\n' "$(jq length "$T/was")"
    exit 0
fi

jq -c -L "$HERE" --arg i "$ITEM" 'include "state-schema"; map(select(aside_label != $i))' "$T/was" > "$T/left" 2> /dev/null \
    || lib_die2 "$SESSION's $KEY couldn't be read"
LEFT=$(jq length "$T/left")
if [ "$LEFT" = "$(jq length "$T/was")" ]; then
    echo "$PROG: refused: nothing set aside is named $(lib_scrub <<< "$ITEM"); what is there: $(jq -r -L "$HERE" 'include "state-schema"; map(aside_label) | if . == [] then "nothing" else join(", ") end' "$T/was")" >&2
    exit 65
fi
if [ "$LEFT" = 0 ]; then
    "$KOTO" context remove "$SESSION" "$KEY" < /dev/null > /dev/null 2> "$T/k.err"
else
    "$KOTO" context add "$SESSION" "$KEY" --from-file "$T/left" < /dev/null > /dev/null 2> "$T/k.err"
fi || { echo "$PROG: the $KEY write failed: $(lib_scrub < "$T/k.err" | head -3)" >&2; exit 11; }
lines settled "$ITEM"
printf 'left=%s\n' "$LEFT"
