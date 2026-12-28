#!/usr/bin/env bash
# teardown-defect.sh -- the teardown's fail-closed path: a defect on the record,
# never a question (docs/designs/current/DESIGN-coordinator-teardown-question.md).
#
# The `teardown_defect` state runs this as its action. The teardown states that
# can't name a safe next step (a refused handoff verdict, a confirm that finds
# the unit still there, a pass exit the destroy step has no name for) end here.
# It reads where the latest entry into teardown_defect came from and the cause
# from that state's own output, writes one `Teardown defect:` entry per unit and
# cause (the key `<topic>|<cause>`, kept in coord/teardown_defect/unit-<topic>.json
# so a second visit adds no second entry), and seals `defect-recorded`. The entry
# is written before the row, so a run cut between the two says nothing false and
# the next run adds only the row. The unit stays on disk and its row stays in the
# record. teardown_topic is cleared by the state's edge, not here.
#
# Usage: teardown-defect.sh --session <s> [--entry <n>]
# Prints `defect-recorded sealed:<seq>:<sha256>`. Exit 0 sealed, or with --entry
# the row stored; 2 a read, the row's write or the seal failed; 64 usage; 65
# --entry names no entry of this defect. bash 3.2.
#
# --entry is run by hand, when an entry that keeps reading back empty stops the
# step: it takes the number of this defect's entry (or its record/entries/ key),
# checks that the entry is there with a text and is this defect's, and stores
# only the row. The next tick then seals. The step's own refusal gives the
# commands.
set -uo pipefail

PROG=teardown-defect
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"
KOTO="${KOTO:-koto}"

SESSION="" ENTRY=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || exit 64; SESSION=$2; shift 2 ;;
        --entry) [ $# -ge 2 ] && [[ ${2#record/entries/} =~ ^[0-9]{1,6}$ ]] || exit 64; ENTRY=${2#record/entries/}; shift 2 ;;
        *) exit 64 ;;
    esac
done
[ -n "$SESSION" ] || exit 64

T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-defect.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
die2() { printf '%s: %s\n' "$PROG" "$*" >&2; exit 2; }
clean() { LC_ALL=C tr -d '\000-\037\177' | cut -c1-"${1:-200}"; }

TOPIC=$("$KOTO" context get "$SESSION" teardown_topic 2>/dev/null) || TOPIC=""
dc_valid_topic "$TOPIC" || TOPIC=unknown

E=$(bash "$HERE/coord-log.sh" entry --session "$SESSION" --state teardown_defect --with-time 2>/dev/null)
[ $? -ne 2 ] || die2 "cannot read the session log"
[ -n "$E" ] || die2 "the log has no entry into teardown_defect"
# <seq> <from> <timestamp>; ARRIVED is when this visit began.
FROM=${E#* } ARRIVED=${E##* }
FROM=${FROM% *}

CAUSE="" WHY=""
case "$FROM" in
    teardown_handoff)
        CAUSE=handoff-refused
        WHY=$("$KOTO" context get "$SESSION" teardown_handoff 2>/dev/null | sed -n '/^reason /{s///p;q;}' | clean 300)
        [ -n "$WHY" ] || WHY="the handoff verdict was refused" ;;
    teardown_confirm)
        CAUSE=confirm-incomplete
        WHY=$("$KOTO" context get "$SESSION" coord/teardown_confirm.json 2>/dev/null | jq -r '.reason // ""' 2>/dev/null | clean 300)
        [ -n "$WHY" ] || WHY="the confirm found the teardown incomplete" ;;
    destroy)
        EV=$(bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state destroy --before "${E%% *}" 2>/dev/null)
        PX=$(printf '%s' "$EV" | jq -r '.fields.pass_exit // ""' 2>/dev/null | tr -cd 'A-Za-z0-9_-' | cut -c1-12)
        CAUSE="pass-exit-${PX:-unnamed}"
        WHY=$(printf '%s' "$EV" | jq -r '.fields.pass_last // ""' 2>/dev/null | clean 300)
        [ -n "$WHY" ] || WHY="the teardown pass ended in a way the destroy step has no name for" ;;
    *)
        CAUSE="from-${FROM:-unknown}"
        WHY="teardown_defect was entered from $FROM" ;;
esac

KEY="$TOPIC|$CAUSE"
ROWKEY="coord/teardown_defect/unit-$TOPIC.json"
# entry_text <why>: the defect entry's text, with that reason.
entry_text() {
    printf 'Teardown defect: key %s. The teardown of %s ended at a state with no safe next step (%s): %s. The unit stays where it is and its row stays in the record. No question was raised.' \
        "$KEY" "$TOPIC" "$FROM" "$1" | clean 1500
}
# post <why>: writes that entry. Returns state-entry.sh's exit.
post() {
    entry_text "$1" >"$T/entry.txt"
    bash "$HERE/state-entry.sh" --session "$SESSION" --kind entry --text-file "$T/entry.txt" </dev/null >"$T/entry.out" 2>"$T/entry.err"
}
store_row() {
    jq -nc --arg k "$KEY" '{key: $k}' >"$T/row.json"
    "$KOTO" context add "$SESSION" "$ROWKEY" --from-file "$T/row.json" >/dev/null 2>&1 || die2 "cannot store the defect row"
}
# by_hand <key>: the way on when <key> reads back empty, on stderr. The entry's
# text stays in a file for the second command.
by_hand() {
    local f
    f=$(mktemp "${TMPDIR:-/tmp}/teardown-defect-entry.XXXXXX") && entry_text "$WHY" >"$f" || die2 "cannot write the entry's text to a file"
    {
        printf '%s: %s reads back empty and may be this defect, so nothing was written. If it still does at the next tick, go on by hand:\n' "$PROG" "$1"
        printf '1. List the other entries, which leaves %s out: bash %q --session %q --list --written-since %q\n' "$1" "$HERE/state-entry.sh" "$SESSION" "$ARRIVED"
        printf '2. If none starts with "Teardown defect: key %s. ", write it (if its text is refused, take the reason out of the file first): bash %q --session %q --kind entry --text-file %q\n' "$KEY" "$HERE/state-entry.sh" "$SESSION" "$f"
        printf "3. Name that entry, by the list's id or by what the second command printed, then tick again: bash %q --session %q --entry <id>\n" "$HERE/teardown-defect.sh" "$SESSION"
    } >&2
}
if [ -n "$ENTRY" ]; then
    bash "$HERE/state-entry.sh" --session "$SESSION" --list --written-since "$ARRIVED" </dev/null >"$T/entries.json" 2>"$T/entry.err" \
        || die2 "cannot list the record's entries: $(tail -n 1 "$T/entry.err" | clean 200)"
    jq -e --argjson n "$((10#$ENTRY))" --arg k "Teardown defect: key $KEY. " 'any(.[]; .id == $n and (.text | startswith($k)))' "$T/entries.json" >/dev/null 2>"$T/jq.err"
    RC=$?
    # jq -e: 1 is a plain no, anything above is jq's own failure.
    case $RC in
        0) ;;
        1) echo "$PROG: refused: entry $ENTRY isn't this defect's: it has to start with \"Teardown defect: key $KEY. \", not read back empty, and be written since the run came here; no row was stored" >&2; exit 65 ;;
        *) die2 "cannot look for entry $ENTRY in the record's list, so no row was stored: jq exit $RC: $(tail -n 1 "$T/jq.err" | clean 200)" ;;
    esac
    store_row
    exit 0
fi
NEW=1
if ROW=$("$KOTO" context get "$SESSION" "$ROWKEY" 2>/dev/null) && [ "$(jq -r '.key // ""' <<<"$ROW" 2>/dev/null)" = "$KEY" ]; then
    NEW=0
fi
if [ "$NEW" = 1 ]; then
    # The entry first, then the row that says it exists, so a run cut between
    # the two leaves no row for an entry nobody wrote. What such a run leaves is
    # an entry with no row: this unit's latest defect entry already being this
    # one means only the row is owed. The run doesn't leave this state until the
    # row is there, so only an entry written since it arrived can be that one,
    # and a long record on a slow store doesn't take the action past koto's limit.
    # One that reads back empty stops the step: it may be that entry.
    bash "$HERE/state-entry.sh" --session "$SESSION" --list --refuse-empty --written-since "$ARRIVED" </dev/null >"$T/entries.json" 2>"$T/entry.err" || {
        EMPTY=$(sed -n 's/.*\(record\/entries\/[0-9]*\) reads back with no entry in it.*/\1/p' "$T/entry.err" | head -n 1)
        [ -z "$EMPTY" ] || by_hand "$EMPTY"
        # koto's one-line finding is this last line, so it points at the others.
        die2 "cannot list the record's entries: $(tail -n 1 "$T/entry.err" | clean 200)${EMPTY:+; the lines before this one give the commands to go on by hand}"
    }
    HAVE=$(jq -r --arg t "Teardown defect: key $TOPIC|" --arg k "Teardown defect: key $KEY. " \
        '[.[].text | select(startswith($t))] | last // "" | startswith($k)' "$T/entries.json" 2>/dev/null) || die2 "the entry list is not JSON"
    if [ "$HAVE" != true ]; then
        post "$WHY"; RC=$?
        # A reason the record can't hold (it names a private repository on a
        # public host, or one whose visibility can't be read) would stop the
        # step at every visit, so the entry goes without it.
        [ "$RC" != 65 ] || { post "its reason can't be kept in this record"; RC=$?; }
        [ "$RC" = 0 ] || die2 "no record entry: $(tail -n 1 "$T/entry.err" | clean 200)"
    fi
    store_row
fi
bash "$HERE/coord-log.sh" seal --session "$SESSION" --state teardown_defect --token defect-recorded || die2 "cannot seal the verdict"
