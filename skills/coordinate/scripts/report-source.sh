#!/usr/bin/env bash
# report-source.sh -- take_report's gate: may this report stand for its worker?
#
# A worker bound to a request leg reports through the leg, where only its own
# session's terminal tick can promote a result. A message is text anyone can
# send and the coordinator relays, so a message must never stand in for a
# leg-bound worker's result, and a report claimed to come from a leg must be
# the leg the record names. The gate reads the reporting topic's holding from
# the record: a message report is admitted for a holding whose return path is
# `message`. For a leg-bound holding a message is never the worker's result,
# since no result lands on a message's word (shirabe#2683): while the leg is
# open it goes back to the hub, since the result is still coming on the leg;
# once the leg is spent (its key reads taken or unwatchable, or koto's record
# of the leg is no longer open: promoted, explicit or refused, abandoned, or
# gone), it is recorded as progress, linking nothing; and when this host's
# request store doesn't hold the leg's request (the coordinator moved here and
# hasn't reconciled), it is held for the owner at origin_hold, and admitted
# only once an answer that counts as the owner's (origin-hold.sh, which
# settles it, says which do) accepted it. An earlier leg of the same unit admits nothing (a continuation answers
# its own leg), and nothing is admitted for a stranded holding. A leg
# report is admitted only when the holding's return path is the
# leg the wait state read (wait_target), which wait_leg's gate admitted on a
# promoted result, and only when koto's own record of the leg holds a
# promoted result whose text is exactly worker_report.
#
# A progress report (report_source `progress`, a checkpoint message from the
# hub's `progress` event) is admitted for any worker with a holding, on
# either return path: it is never a result, so it can't stand in for a
# leg-bound worker's, and report_facts sends it back to the hub without a
# classification (shirabe#491).
#
# Inputs, from the session's context: report_topic (whose report it is) and
# report_source (`leg`, `message` or `progress`), both written by the
# transitions into take_report, never by the report.
#
# Usage:
#   report-source.sh --session <koto-session>
#
# Exit codes (overridable: false on the gate). These are this script's own;
# leg-origin.sh and origin-hold.sh give 3 and 4 other meanings, and take_report
# reads only these:
#   0  the report may stand for its worker
#   1  refused message: a message for a leg-bound worker whose leg is still
#      open, a stranded holding, or no holding for the topic (a progress
#      report with no holding, or a stranded one, too). Back to the hub.
#   2  a read failed, the record refused the read, or an input is malformed
#   3  refused leg report: no holding for the topic, a leg other than the
#      one the record names, or a report that isn't the promoted result koto
#      holds for the leg. The leg is spent, so it goes to the human rather
#      than back to the hub, where nothing would bring it back.
#   4  a message for a leg-bound worker whose leg is spent: it is not the
#      worker's result, and take_report records it as progress, linking
#      nothing (report_facts with report_source progress).
#   5  a message for a leg-bound worker whose request this host's store
#      doesn't hold, and no settled owner's accept for it: take_report holds
#      it at origin_hold, reason request_not_on_host. koto can't read a
#      request another host's store holds (tsukumogami/koto#970).
#
# Read-only. bash 3.2; needs jq.
set -uo pipefail

PROG=report-source
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"

KOTO="${KOTO:-koto}"

SESSION=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || { printf 'usage: %s --session <s>\n' "$PROG" >&2; exit 2; }; SESSION="$2"; shift 2 ;;
        *) printf 'usage: %s --session <s>\n' "$PROG" >&2; exit 2 ;;
    esac
done
[ -n "$SESSION" ] || { printf 'usage: %s --session <s>\n' "$PROG" >&2; exit 2; }

TOPIC=$("$KOTO" context get "$SESSION" report_topic) || { printf '%s: cannot read report_topic\n' "$PROG" >&2; exit 2; }
SOURCE=$("$KOTO" context get "$SESSION" report_source) || { printf '%s: cannot read report_source\n' "$PROG" >&2; exit 2; }
dc_valid_topic "$TOPIC" || { printf '%s: report_topic is not a valid topic\n' "$PROG" >&2; exit 2; }

case "$SOURCE" in
    leg | message | progress) ;;
    *) printf '%s: report_source is [%s], not leg, message or progress\n' "$PROG" "$SOURCE" >&2; exit 2 ;;
esac
# A refused message goes back to the hub (1): a leg-bound worker's real result
# is still coming on its leg. A refused leg report goes to the human (3): the
# leg was consumed on the way here and won't come back to the hub.
REFUSED=1
[ "$SOURCE" = leg ] && REFUSED=3

ROW=$(dc_record_read "$SESSION" "$TOPIC")
case "$?" in
    0) ;;
    1) printf '%s: no holding for %s\n' "$PROG" "$TOPIC" >&2; exit "$REFUSED" ;;
    *) printf '%s: the record could not be read for %s\n' "$PROG" "$TOPIC" >&2; exit 2 ;;
esac
RP=$(dc_rp_from_row "$(printf '%s' "$ROW" | jq -r '.return_path // "" | strings')")

# A stranded holding's unit is going out again under a new topic
# (state-holding.sh --strand): nothing its old worker sends stands for it,
# before the row is retired as after.
if [ "$(jq -r '.dispatch_status // "" | strings' <<<"$ROW")" = stranded ]; then
    printf '%s: %s is stranded; its unit is dispatched again under a new topic\n' "$PROG" "$TOPIC" >&2
    exit "$REFUSED"
fi

# Progress is never a result: any holding's worker may send it.
[ "$SOURCE" = progress ] && exit 0

if [ "$SOURCE" = message ]; then
    [ "$RP" = message ] && exit 0
    REQ=${RP%%:*}
    LEG=${RP#*:}
    # A leg read once carries nothing more: its key reads taken (wait-target.sh
    # took its result) or unwatchable. Whatever its worker sends after that is
    # progress, never a second result.
    KEY=$(dc_leg_get "$SESSION" "$REQ" "$LEG")
    case "$?" in
        0) case "$(jq -r '.state // "" | strings' <<<"$KEY")" in
               taken | unwatchable)
                   printf '%s: the leg %s of %s is spent; the message is recorded as progress, not as its result\n' "$PROG" "$RP" "$TOPIC" >&2
                   exit 4 ;;
           esac ;;
        1) ;;
        *) printf '%s: cannot read the leg key for %s\n' "$PROG" "$RP" >&2; exit 2 ;;
    esac
    # koto's own record of the leg settles it too, whether or not
    # wait-target.sh has marked the key yet (an evidence tick at wait_leg
    # doesn't run its action, so a leg that resolved between two ticks is
    # marked at the next pick): a leg that is no longer open (a promoted,
    # explicit or refused result, abandoned, or not on the request at all) is
    # spent. Only its own leg path can carry its result.
    VIEW=$("$KOTO" request get "$REQ" </dev/null)
    case "$?" in
        0) if ! jq -e --arg l "$LEG" '(.request // .) | .legs[$l] // {} | .disposition == "open"' <<<"$VIEW" >/dev/null; then
               printf '%s: the leg %s of %s is spent; the message is recorded as progress, not as its result\n' "$PROG" "$RP" "$TOPIC" >&2
               exit 4
           fi ;;
        # This host's store doesn't hold the request: the coordinator moved
        # here and hasn't reconciled the leg, and koto can't read another
        # host's store (tsukumogami/koto#970). The message is admitted only
        # once origin_hold, for this topic and this leg, recorded the owner's
        # accept (origin-hold.sh settle writes answer accept only on a
        # person's answer that counts on this machine); nothing in the message counts.
        # No hold recorded leaves HOLD empty, so the message is held (exit 5);
        # a hold that can't be read is a read failure (exit 2).
        2) HOLD=""
           if "$KOTO" context exists "$SESSION" origin_hold </dev/null; then
               HOLD=$("$KOTO" context get "$SESSION" origin_hold </dev/null) ||
                   { printf '%s: cannot read origin_hold\n' "$PROG" >&2; exit 2; }
           fi
           if jq -e --arg t "$TOPIC" --arg r "$REQ" --arg l "$LEG" \
                  'type == "object" and .topic == $t and .request == $r and .leg == $l
                   and .reason == "request_not_on_host" and .answer == "accept"' <<<"$HOLD" >/dev/null 2>&1; then
               exit 0
           fi
           printf '%s: request %s of %s is not on this host; the message is held for the owner\n' "$PROG" "$REQ" "$TOPIC" >&2
           exit 5 ;;
        *) printf '%s: cannot read request %s\n' "$PROG" "$REQ" >&2; exit 2 ;;
    esac
    # A unit's run that moved to a continuation answers the continuation's own
    # leg: the dispatch that continues a stranded holding closes the stranded
    # leg as superseded first (dispatch-worker.sh abandon_stranded_legs), and
    # the resumed run then attaches to the new leg and promotes there. An
    # earlier leg of the same unit is never read for a message, so a result
    # promoted to one can't stand on a message's word (shirabe#2683; it was
    # admitted that way for shirabe#2094).
    printf '%s: %s is bound to leg %s; its result comes through the leg, not a message\n' "$PROG" "$TOPIC" "$RP" >&2
    exit 1
fi

# A leg report is admitted only for the leg the record binds this worker to,
# and only when it is the leg the wait state actually read: report_source is
# context anyone in the session can write, so the claim is checked against the
# record and against wait_target, which wait-target.sh wrote from the record.
TARGET=$("$KOTO" context get "$SESSION" wait_target) || { printf '%s: cannot read wait_target\n' "$PROG" >&2; exit 2; }
READ=$(printf '%s' "$TARGET" | jq -r --arg t "$TOPIC" 'select(.path == "leg" and .topic == $t) | "\(.request):\(.leg)"')
if [ -z "$READ" ] || [ "$RP" != "$READ" ]; then
    printf '%s: a leg report for %s must come from its recorded leg [%s], read by the wait state [%s]\n' "$PROG" "$TOPIC" "$RP" "$READ" >&2
    exit 3
fi

# The context keys above say which leg; they can't say what the leg holds,
# since anyone in the session can rewrite them. So koto's own record of the leg
# is read here: it must have resolved with a result the worker's session
# promoted, and worker_report must be exactly the text wait_leg's edge builds
# from that result, so a rewritten report can't stand for the leg.
REQ=${READ%%:*}
LEG=${READ#*:}
VIEW=$("$KOTO" request get "$REQ" </dev/null) || { printf '%s: cannot read request %s\n' "$PROG" "$REQ" >&2; exit 2; }
WANT=$(printf '%s' "$VIEW" | jq -r --arg l "$LEG" '
    # As koto renders a gate value into an edge: null as empty, a string as
    # itself, anything else as compact JSON; a payload that is not an object
    # reads as empty. Each slot is read from its own payload field, never by
    # splitting a string, and successor_id has no slot.
    def r: if . == null then "" elif type == "string" then . else tojson end;
    (.request // .) | .legs[$l] // empty
    | select(.disposition == "resolved" and .result_source == "promoted")
    | .result as $res | ($res.payload | if type == "object" then . else {} end) as $p
    | "leg result: status \($res.status | r); final state \(.result_final_state | r); outcome \($p.outcome | r); step \($p.step | r); reason \($p.reason | r); pull request \($p.pr | r); artifact \($p.artifact | r); version \($p.version | r); scope \($p.scope | r); host \($p.host | r); record \($p.record | r); successor \($p.successor | r)"')
if [ -z "$WANT" ]; then
    printf '%s: leg %s has no result its worker'"'"'s session promoted\n' "$PROG" "$READ" >&2
    exit 3
fi
GOT=$("$KOTO" context get "$SESSION" worker_report) || { printf '%s: cannot read worker_report\n' "$PROG" >&2; exit 2; }
if [ "$GOT" != "$WANT" ]; then
    printf '%s: worker_report for %s is not the result leg %s holds\n' "$PROG" "$TOPIC" "$READ" >&2
    exit 3
fi
exit 0
