#!/usr/bin/env bash
# need-check.sh -- the check action of state surface_check: what a blocked
# worker needs from a person, in one of the closed need kinds, never a
# decision in free text.
#
# Usage: need-check.sh --session S
#
# Reads the `need` field of the latest evidence submitted at surface
# (coord-log.sh evidence), never an argument. A need is one of the closed
# kinds need-lib.sh reads: credential <name>, access <owner>/<repo>, or
# reserved-step <merge|release|close|teardown> <link>, reserved-step
# transition <session> (a forced `koto next --to`) or reserved-step host
# <absolute path> (a host change teardown refused).
# It is refused when it is none of these, when its argument is anything but
# what the kind takes, or when its argument matches the decision phrasing
# list (phrasing-lib.sh): a choice goes to decision_raise, never into a need.
# An accepted need is worded for the progress table's cell and stored in the
# context key coord/need.json ({kind, argument, cell, routed_by?, question? or
# unbacked?}) with coord-log.sh seal --file --key.
#
# A need a person is asked to act on (every need but a step routed to a
# dispatcher or by reports-to, below) is raised in the question queue with
# need-raise.sh, under the need's own key, so /shirabe:pending lists what the
# progress table's row says, and raising it again reuses its question. The
# stored need names it as `question`. A raise that fails doesn't refuse the
# need: it is stored with `unbacked` saying why, and the table marks the row.
#
# Who a reserved merge, close or release goes to follows the coordinator's own
# grant, as posture-read.sh stored its `niwa authority check` answer in
# coord/posture.json (grant_check). A coordinator bound to its dispatch hands
# the step to the coordinator that dispatched it: the cell names that
# dispatcher's instance (grant_check.parent.instance, `<step> <link>, for
# dispatcher <instance>`), or `for the dispatcher` when the answer names no
# instance. When the lookup didn't answer (skipped, niwa absent included,
# failed, or no grant_check or coord/posture.json at all; shirabe#1744), the
# record's Run `reports-to` row
# says whom the coordinator reports to: the step goes to the name it holds
# (`<step> <link>, for <name> (reports-to)`), and the stored need carries
# `routed_by: reports-to` to say the fallback was taken. A lookup that
# answered anything but bound (not dispatched), or no reports-to row with a
# name, is a root coordinator, and the step is reserved for a person as
# before; when the lookup was skipped or failed with niwa present, the cell
# says so (`..., reserved for a person (the grant lookup was skipped)`).
# A teardown, a forced transition and a host change are the workspace's, not
# the grant's, and stay reserved for a person.
#
# Verdicts (sealed to this visit): `accepted <kind> keyseal:<seq>:<sha256>`,
# or `refused`. Exit codes: 0 a verdict was printed; 2 a read failed; 64 usage.
set -uo pipefail

PROG=need-check
HERE=$(cd "$(dirname "$0")" && pwd)
KOTO=${KOTO_BIN:-koto}
SESSION=
usage() { sed -n '/^# Usage:/,/^# Reads the/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
. "$HERE/phrasing-lib.sh"
die2() { echo "$PROG: $*" >&2; exit 2; }
T=$(mktemp -d "${TMPDIR:-/tmp}/need-check.XXXXXX") || die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT
seal() { bash "$HERE/coord-log.sh" seal --session "$SESSION" --state surface_check --token "$1" || die2 "cannot seal the verdict"; exit 0; }
refuse() { echo "$PROG: refused: $*" >&2; seal refused; }
# reports_to_name: the name in the record's Run reports-to row (`<name> at
# <address>`, or the name alone), read in a subshell so the record reader's
# globals stay out of this script; empty, or non-zero, when it can't be read.
reports_to_name() {
    (
        # shellcheck source=state-common.sh
        . "$HERE/state-common.sh" > /dev/null 2>&1 || exit 2
        rs_record_api "$T/rec.json" "$SESSION" run 2> /dev/null || exit 2
        row=$(jq -r '[(.run // [])[] | select(.key == "reports-to") | .value][0] // "" | strings' "$T/rec.json") || exit 2
        printf '%s\n' "${row%% at *}"
    )
}

EV=$(bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state surface)
case $? in 0) ;; 1) refuse "no evidence was submitted at surface" ;; *) die2 "cannot read the session log" ;; esac
NEED=$(printf '%s' "$EV" | jq -r '.fields.need // ""') || die2 "the surface evidence is not JSON"
. "$HERE/need-lib.sh"
need_parse "$NEED" || refuse "$NERR"
KIND=$NK ARG=$NARG CELL=$NCELL ADDRESSEE=
if [ "$KIND" = reserved-step ] && ! need_person_step "$NSTEP"; then
    set -- "$KIND" "$NSTEP" "$NTARGET"
    # A missing or unreadable posture leaves koto's or jq's own
    # message on stderr and the step a person's, as before.
    GC=$("$KOTO" context get "$SESSION" coord/posture.json | jq -c '.grant_check | objects') || GC=""
    if [ "$(printf '%s' "$GC" | jq -r '.state // "" | strings')" = bound ]; then
        DISP=$(printf '%s' "$GC" | jq -r '(.parent | objects | .instance) // "" | strings') || DISP=""
        if [[ $DISP =~ ^[A-Za-z0-9][A-Za-z0-9+_.-]{0,127}$ ]]; then
            CELL="$2 $3, for dispatcher $DISP"
        else
            CELL="$2 $3, for the dispatcher"
        fi
        # A step routed to the dispatcher is the dispatcher's to take, so no
        # person is asked and nothing is raised; routed_by stays empty for it.
        ADDRESSEE=dispatcher
    elif [ "$(printf '%s' "$GC" | jq -r '.lookup // "" | strings')" != answered ]; then
        RT=$(reports_to_name) || RT=""
        if [[ $RT =~ ^[A-Za-z0-9][A-Za-z0-9+_.-]{0,127}$ ]]; then
            CELL="$2 $3, for $RT (reports-to)" ADDRESSEE=reports-to
        else
            # Still a person's, but say the grant was never read, so a
            # reservation can be told from a lookup that didn't run.
            # niwa absent took the reports-to fallback above when a row
            # names one; here, with none, there is no grant to miss, so
            # the cell adds nothing. posture-read.sh marks
            # it `niwa: absent`; a posture sealed by an older reader
            # has only its "no niwa ..." why, so both are read (the
            # same test as land-check.sh's posture_lookup).
            case "$(printf '%s' "$GC" | jq -r 'if .niwa == "absent" or ((.why // "") | tostring | startswith("no niwa")) then "" else (.lookup // "" | strings) end')" in
                skipped) CELL="$CELL (the grant lookup was skipped)" ;;
                failed) CELL="$CELL (the grant lookup failed)" ;;
            esac
        fi
    fi
fi
# The argument is a token by now, but the list is the backstop behind that.
# Its patterns are phrases, so the token is read with its separators as
# spaces: `should-we-ship` is checked as `should we ship`.
phrase_match decision "$(printf '%s' "$ARG" | tr '_.-' '   ')"
case $? in 0) refuse "the need reads as a decision; raise it instead" ;; 1) ;; *) die2 "the phrasing list can't be read" ;; esac

# A need a person is asked to act on is put in the question queue, so
# /shirabe:pending lists what the progress table's row says (need-raise.sh,
# keyed by the need, so a need raised again reuses its question). A raise
# that fails doesn't refuse the need: it is stored with `unbacked` saying
# why, and the progress table marks the row not yet backed.
QUESTION= UNBACKED=
if [ -z "$ADDRESSEE" ]; then
    RAISED=$(bash "$HERE/need-raise.sh" --session "$SESSION" --need "$NEED" --cell "$CELL" 2> "$T/raise.err")
    case "$RAISED" in
        "raised "*|"reused "*) QUESTION=${RAISED#* } ;;
        "met "*) UNBACKED="already met when raised (${RAISED#met }); nothing was put to a person: tell the worker to go on" ;;
        *) UNBACKED="the need could not be raised: $(head -c 300 "$T/raise.err" | tr '\n' ' ')" ;;
    esac
fi
jq -nc --arg k "$KIND" --arg a "$ARG" --arg c "$CELL" --arg r "$([ "$ADDRESSEE" = dispatcher ] || printf '%s' "$ADDRESSEE")" \
    --arg q "$QUESTION" --arg u "$UNBACKED" '
    {kind: $k, argument: $a, cell: $c} + (if $r == "" then {} else {routed_by: $r} end)
    + (if $q != "" then {question: $q} elif $u != "" then {unbacked: $u} else {} end)' > "$T/need.json" || die2 "cannot build the need"
KS=$(bash "$HERE/coord-log.sh" seal --session "$SESSION" --state surface_check --file "$T/need.json" --key coord/need.json) || die2 "cannot store the need"
[[ $KS =~ ^sealed:[0-9]+:[0-9a-f]{64}$ ]] || die2 "the need's seal is malformed"
seal "accepted $KIND keyseal:${KS#sealed:}"
