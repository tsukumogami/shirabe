#!/usr/bin/env bash
# handover-settle.sh -- ends a hand-over whose successor didn't take the run
# over in time, so the coordinator that dispatched it goes back to driving.
#
# `dispatch-worker.sh --successor` keeps a deadline in the run's context
# (coord/handover_by) and the coordinator waits for the takeover until then.
# wait-watch.sh ends the wait at the deadline (cause=handover), and its
# --check says an expired one on every visit to `wait`, so a session that was
# restarted while it waited still gets here. The coordinator then runs this,
# once, and does what its `next:` line says.
#
# Usage:
#   handover-settle.sh --session S
#
# It reads the run's fence first: a run already taken over is never settled.
# Then it settles the Run `successor` row through reconcile-settle.sh
# --successor, the one settling rule: the row is `stranded` only when niwa's
# listing was read and doesn't name the successor, and what the run's context
# kept about that successor is dropped with it. A successor niwa still lists,
# or a listing that can't be read, leaves the row as it is and moves the
# successor's id to coord/successor_late (dc_successor_late), so it can still
# take the run over while the run is live, and koto refuses this run's every
# tick from then on; a run that finishes first answers closed or stopped, and
# the late successor is refused rather than starting it again. Either way the
# deadline is dropped, so the wait ends once.
#
# Output, key=value lines on stdout, exit 0. `handover=` is one of:
#   none          no hand-over is waiting; nothing written
#   waiting       left=<seconds> until the deadline; nothing written
#   taken_over    by=<run> holds the run; nothing written
#   ended         state=<state>: the run has ended; nothing written
#   stranded      topic=<topic>: niwa doesn't list the successor
#   still_listed  topic=<topic> session=<name>: niwa lists it
#   unread        topic=<topic>: niwa's listing couldn't be read in time, so
#                 the successor counts as still listed
#   unlaunched    topic=<topic>: the launch was never confirmed, and niwa
#                 doesn't list it
# then `report: <sentence>` (what to say up) where there is something to
# report, and `next: <what to do>`.
#
# Exit codes: 0 above; 2 a read failed, a live process holds the run's
# successor lock (a dispatch still running; one that was killed doesn't), or
# the record refused the settle: the deadline stays, so the next visit to
# `wait` says it again; 64 usage.
#
# Requires: bash 3.2+, jq, koto, niwa.
set -uo pipefail

PROG=handover-settle
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"
KOTO=${KOTO:-${KOTO_BIN:-koto}}

usage() { echo "$PROG: usage: $PROG --session S" >&2; exit 64; }
[ $# -eq 2 ] && [ "$1" = --session ] && [[ $2 =~ $DC_RE_SESSION ]] || usage
S=$2
die2() { echo "$PROG: $1" >&2; exit 2; }
# why: what the last call said on stderr, for the message that stops on it.
# fenced writes the same file, so a stop that reads the fence first keeps the
# reason in W before it does.
E=$(mktemp "${TMPDIR:-/tmp}/handover-settle.XXXXXX") || die2 "could not make a scratch file"
trap 'rm -f "$E"' EXIT
why() { tr -s '\t\n' '  ' < "$E" | head -c 400; }

# fenced: prints the taken_over answer and exits when another session holds
# the run; returns when none does.
fenced() {
    local f by
    f=$(bash "$DC_COORD_LOG" fence --session "$S" </dev/null 2>"$E")
    case $? in 0) ;; 1) return 0 ;; *) die2 "$S's log couldn't be read for a takeover ($(why)); run this again" ;; esac
    by=$(jq -r '.by // "" | strings' <<<"$f")
    [[ $by =~ $DC_RE_SESSION ]] || die2 "$S's fence names no run"
    printf 'handover=taken_over by=%s\nnext: stop: tick nothing more on %s, write nothing, arm no watch, and report %s to whoever launched this session\n' "$by" "$S" "$by"
    exit 0
}
fenced
STATE=$("$KOTO" status "$S" </dev/null 2>"$E") || die2 "$S's state couldn't be read ($(why))"
if jq -e '.is_terminal == true' <<<"$STATE" >/dev/null; then
    printf 'handover=ended state=%s\nnext: nothing is left to drive; stop\n' "$(jq -r '.current_state' <<<"$STATE")"
    exit 0
fi
BY=$(dc_handover_by "$S") || die2 "$S's hand-over deadline couldn't be read"
if [ -z "$BY" ]; then printf 'handover=none\nnext: go on at wait\n'; exit 0; fi
LEFT=$((BY - $(date +%s)))
if [ "$LEFT" -gt 0 ]; then
    printf 'handover=waiting left=%s\nnext: tick nothing; run wait-watch.sh --check --session %s and arm what it says\n' "$LEFT" "$S"
    exit 0
fi

FACT=$(bash "$HERE/reconcile-settle.sh" --successor --session "$S" </dev/null 2>"$E")
jq -e '.kind == "successor"' <<<"$FACT" >/dev/null || { W=$(why); fenced; die2 "the successor row couldn't be settled ($W)"; }
NOW=$(jq -r '.now' <<<"$FACT")
LISTING=$(jq -r '.listing' <<<"$FACT")
NAME=$(jq -r '.session' <<<"$FACT")
REST=${NOW#* }
TOPIC=${REST%% *}
case "$(jq -r '.status' <<<"$FACT"):$LISTING:${NOW%% *}" in
    ok:*:stranded) KIND=stranded ;;
    ok:listed:dispatched) KIND=still_listed ;;
    ok:unlisted:dispatching) KIND=unlaunched ;;
    not_verified:unread:*) KIND=unread ;;
    ok:*) KIND=none ;;
    *) fenced; die2 "$(jq -r '.reason' <<<"$FACT"); run this again" ;;
esac
# The settle above is refused once the run is fenced, but a settle that had
# nothing to write isn't, so the fence is read again before the wait ends.
fenced
case $KIND in
    still_listed | unread)
        dc_successor_late "$S" || { fenced; die2 "the successor's id couldn't be moved to coord/successor_late; run this again"; } ;;
esac
# The deadline is dropped once it is settled. A read of it that fails is no
# absent deadline: the wait would come back expired, so it stops here instead.
"$KOTO" context exists "$S" "$DC_HANDOVER_KEY" </dev/null >/dev/null 2>"$E"
case $? in
    0) "$KOTO" context remove "$S" "$DC_HANDOVER_KEY" </dev/null >/dev/null 2>"$E" \
           || { W=$(why); fenced; die2 "the hand-over's deadline couldn't be dropped ($W); run this again"; } ;;
    1) ;;
    *) W=$(why); fenced; die2 "whether the hand-over's deadline is still kept couldn't be read ($W); run this again" ;;
esac
DRIVE="report that up, then drive $S again from wait: tick the events you held while you waited, then quiet, and arm the watcher"
LATE="If koto answers session_superseded on a later tick, the successor has taken the run over: stop there."
case $KIND in
    none)
        printf 'handover=none\nnext: no successor is pending (the row reads %s); drive %s again from wait\n' "${NOW:-nothing}" "$S" ;;
    stranded)
        printf 'handover=stranded topic=%s\nreport: the successor %s never took %s over and its session is gone; this session still drives the run\n' "$TOPIC" "$TOPIC" "$S"
        printf 'next: %s. If this session still has to hand over, dispatch a successor under a new topic\n' "$DRIVE" ;;
    still_listed)
        printf 'handover=still_listed topic=%s session=%s\nreport: the successor %s (session %s) has not taken %s over in time; its session is still listed, and this session drives the run until it does\n' "$TOPIC" "$NAME" "$TOPIC" "$NAME" "$S"
        printf 'next: %s. %s\n' "$DRIVE" "$LATE" ;;
    unread)
        printf 'handover=unread topic=%s\nreport: the successor %s has not taken %s over in time, and whether its session is live is not known because niwa list could not be read; this session drives the run until it does\n' "$TOPIC" "$TOPIC" "$S"
        printf 'next: %s. %s\n' "$DRIVE" "$LATE" ;;
    unlaunched)
        printf 'handover=unlaunched topic=%s\nreport: the launch of the successor %s was never confirmed, so %s was not handed over; this session still drives the run\n' "$TOPIC" "$TOPIC" "$S"
        printf 'next: %s. To hand over after all, run dispatch-worker.sh --session %s --successor again with the same input\n' "$DRIVE" "$S" ;;
esac
