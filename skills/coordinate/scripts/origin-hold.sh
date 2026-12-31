#!/usr/bin/env bash
# origin-hold.sh -- coordinate.md's origin_hold: a leg result the coordinator
# can't confirm came from the worker it dispatched waits on the owner
# (shirabe#2682).
#
# wait_leg runs leg-origin.sh --gate on a promoted result. Only `confirmed`
# goes on to take_report; `unchecked`, `not_confirmed` and a read that failed
# come here. The hold raises one question to the run's owner, which names the
# unit by its dispatch topic, never an id, and says in plain words what
# couldn't be told, and lands nothing until the owner answers: `accept` lands
# the result and records that the owner accepted it; `refuse` leaves the
# result on koto's record, abandons the leg's request, and sends the unit back
# to dispatch on a new leg (dispatch-worker.sh --releg, which admits a
# promoted leg only when its key says the owner refused its origin). Neither
# answer erases the status.
#
# Context keys (the coordinator's own session; state-keys.md):
#   origin_hold      {topic, request, leg, status, reason, phrase, answer}
#                    written by `enter` once per leg; `settle` adds answer.
#                    status is unchecked, not_confirmed or unreadable;
#                    phrase is the wording every output but the question
#                    uses: "origin unchecked" or "not confirmed as the
#                    delegate's".
#   origin_question  the raised question's identity, written by the
#                    template's `raised` edge, never by this script.
# The leg key legs/<request>/<leg> gets origin_answer (accept or refuse)
# from `settle`, which dispatch-worker.sh --releg reads.
#
# Usage:
#   origin-hold.sh enter   --session S          origin_hold's default action
#   origin-hold.sh content --session S --out F  the owner question's content
#   origin-hold.sh answer  --session S          the origin_answer gate
#   origin-hold.sh settle  --session S          act on the owner's answer
#
# enter reads wait_target (the leg wait_leg read), runs leg-origin.sh, and,
# when origin_hold doesn't already name this leg, writes origin_hold and one
# record entry (state-entry.sh) naming the topic and the phrase. A message
# take_report held (report_source message; shirabe#2683: this host's store
# doesn't hold the leg's request) names the holding's own leg from the
# record instead, with status not_confirmed and reason request_not_on_host,
# since nothing can be compared; leg-origin.sh isn't run. A re-entry
# on the same leg keeps the first status and writes no second entry. Exit 0
# done; 2 wait_target or the context can't be read or written (the action's
# fallback says tick again). A failed entry write is said on stderr and is not
# fatal: the hold holds either way.
#
# content writes the question content file shirabe question raise takes:
# context, problem and question, which name the topic and say why its origin is
# in doubt in words `raise` takes, the options refuse and accept, the ground, waiting (the topic) and the label. Exit 0
# written; 2 origin_hold unreadable or the file can't be written.
#
# answer exits:
#   0  the owner answered accept and settle recorded it
#   3  the owner answered refuse and settle recorded it
#   1  waiting: no question raised yet, the question still open, or an
#      answer settle hasn't recorded yet (stderr says which)
#   4  the question closed with no usable answer: withdrawn, answered by
#      someone other than a person, or by one koto doesn't count here (a
#      settle counts when its basis holds a person's answer that counts), no
#      longer in effect, or text that is neither accept nor refuse. Raise it
#      again.
#   2  origin_hold, the question or the answer can't be read
#
# settle reads the answer the way `answer` does. accept: writes origin_answer
# accept on the leg key and on origin_hold, and a record entry saying the
# owner accepted the result, the phrase kept. refuse: abandons the leg's
# request (koto request abandon-request; a closed request is fine), writes
# origin_answer refuse on the key and on origin_hold, and a record entry
# saying the owner refused it, the result kept on koto's record and the unit
# going out on a new leg. Either entry says so when the answer was given
# through an app, naming the app. Running it again after it settled writes nothing.
# A held message (reason request_not_on_host) settles the same way, except
# that its accept leaves the leg key alone: --releg reads origin_answer
# accept there as the owner's accept of the leg result's origin, and this
# accept is of the worker's messages. Its entries say message.
# Exit 0 settled; 1 no usable answer yet; 2 a read or write failed.
#
# No output, entry, content or key this script writes carries a harness id
# or a dispatch id. What it writes to the record and prints goes no further
# than "not confirmed as the delegate's" or "origin unchecked"; the question
# to the owner says the same in plain words, and no more than the reason shows.
#
# bash 3.2; needs jq.
set -uo pipefail

PROG=origin-hold
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"

KOTO="${KOTO:-koto}"
ENTRY="${ORIGIN_HOLD_ENTRY:-$HERE/state-entry.sh}"
LEG_ORIGIN="$HERE/leg-origin.sh"

usage() {
    printf 'usage: %s enter|content|answer|settle --session S [--out F]\n' "$PROG" >&2
    exit 2
}
die() { printf '%s: %s\n' "$PROG" "$2" >&2; exit "$1"; }

[ $# -ge 1 ] || usage
MODE=$1
shift
case "$MODE" in enter | content | answer | settle) ;; *) usage ;; esac
SESSION=""
OUT=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --out) [ $# -ge 2 ] || usage; OUT=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
[[ $SESSION =~ $DC_RE_SESSION ]] || die 2 "the session name is malformed"
[ "$MODE" = content ] && { [ -n "$OUT" ] || usage; }
[ "$MODE" != content ] && [ -n "$OUT" ] && usage

WD=$(mktemp -d "${TMPDIR:-/tmp}/origin-hold.XXXXXX") || die 2 "mktemp failed"
trap 'rm -rf "$WD"' EXIT

# ctx <key>: the context value, or empty when the key isn't there; 2 on a
# failed read.
ctx() {
    local out
    out=$("$KOTO" context list "$SESSION" --prefix "$1" </dev/null) || return 2
    jq -e --arg k "$1" 'type == "array" and index($k) != null' <<<"$out" >/dev/null || { printf ''; return 0; }
    "$KOTO" context get "$SESSION" "$1" </dev/null || return 2
}
put() { printf '%s\n' "$2" | "$KOTO" context add "$SESSION" "$1" >/dev/null; }

# entry <text>: one record entry; a failure is said, never fatal.
entry() {
    printf '%s\n' "$1" >"$WD/entry"
    bash "$ENTRY" --session "$SESSION" --kind entry --text-file "$WD/entry" >/dev/null 2>"$WD/entry.err" ||
        printf '%s: the record entry could not be written (%s); the hold stands\n' "$PROG" "$(head -n 1 "$WD/entry.err")" >&2
}

# hold: origin_hold into HOLD and its fields, or exit 2.
hold() {
    HOLD=$(ctx origin_hold) || die 2 "cannot read origin_hold"
    [ -n "$HOLD" ] || die 2 "origin_hold is not set: the hold has no leg"
    jq -e 'type == "object"' <<<"$HOLD" >/dev/null || die 2 "origin_hold is not a JSON object"
    TOPIC=$(jq -r '.topic // "" | strings' <<<"$HOLD")
    REQ=$(jq -r '.request // "" | strings' <<<"$HOLD")
    LEG=$(jq -r '.leg // "" | strings' <<<"$HOLD")
    PHRASE=$(jq -r '.phrase // "" | strings' <<<"$HOLD")
    SETTLED=$(jq -r '.answer // "" | strings' <<<"$HOLD")
    dc_valid_topic "$TOPIC" || die 2 "origin_hold names no valid topic"
    [[ $REQ =~ $DC_RE_REQ ]] && [[ $LEG =~ $DC_RE_LEG ]] || die 2 "origin_hold names no valid leg"
    case "$PHRASE" in "origin unchecked" | "not confirmed as the delegate's") ;; *) die 2 "origin_hold carries no known phrase" ;; esac
}

# person_answer <shown-json>: the entry is a person's answer in effect that
# counts on this machine.
# An answer counts as the person's when koto reads it verified, or reads it as
# given through an app (`program`) and says it counts on this machine; the
# reading alone is never enough.
person_answer() {
    jq -e '((.reading // .decision.reading) as $r
            | $r == "verified" or ($r == "program" and .counted == true))
        and (.decision.decider.kind == "person")
        and (.status == null or .status == "in-effect")' <<<"$1" >/dev/null
}

# app_via <shown-json>: for an answer given through an app, the sentence an
# entry ends with, naming the app; nothing for any other. The name is the
# app's own word, so only plain characters of it are kept.
app_via() {
    jq -r 'if (.reading // .decision.reading) != "program" then "" else
        (.program // "" | strings | gsub("[^A-Za-z0-9 ._-]"; "") | .[0:60]) as $p
        | " The answer came through an app" + (if $p == "" then "." else ", \($p)." end) end' <<<"$1"
}

# owner_answer: sets ANSWER to accept or refuse, and VIA (app_via) for the
# person's answer behind it, and returns 0; otherwise
# returns 1 (waiting), 4 (closed with no usable answer) or 2 (unreadable),
# saying why on stderr.
owner_answer() {
    local q h s id outcome shown shown_b text
    VIA=""
    q=$(ctx origin_question) || { printf '%s: cannot read origin_question\n' "$PROG" >&2; return 2; }
    q=$(printf '%s' "$q" | tr -d '[:space:]')
    if [ -z "$q" ]; then
        printf '%s: no question has been raised for %s yet\n' "$PROG" "$TOPIC" >&2
        return 1
    fi
    [[ $q =~ ^[A-Za-z0-9._-]+/[0-9]+$ ]] || { printf '%s: origin_question is not a question identity\n' "$PROG" >&2; return 2; }
    h=$("$KOTO" decisions history "$q" </dev/null) || { printf '%s: cannot read the question for %s\n' "$PROG" "$TOPIC" >&2; return 2; }
    case "$(jq -r '.open | tostring' <<<"$h")" in
        true) printf '%s: the question for %s is still open\n' "$PROG" "$TOPIC" >&2; return 1 ;;
        false) ;;
        *) printf '%s: the question for %s reads neither open nor closed\n' "$PROG" "$TOPIC" >&2; return 2 ;;
    esac
    s=$(jq -r '.answer.session // "" | strings' <<<"$h")
    id=$(jq -r '.answer.id // "" | strings' <<<"$h")
    outcome=$(jq -r '.answer.outcome // "" | strings' <<<"$h")
    text=$(jq -r '.answer.text // "" | strings' <<<"$h")
    if [ -z "$s" ] || [ -z "$id" ]; then
        printf '%s: the question for %s closed with no answer to act on\n' "$PROG" "$TOPIC" >&2
        return 4
    fi
    shown=$("$KOTO" decisions show "$s" "$id" </dev/null) || { printf '%s: cannot read the answer for %s\n' "$PROG" "$TOPIC" >&2; return 2; }
    # Whose answer counts, as decide-first-gate.sh reads it: a person's
    # answer in effect that counts on this machine, or a settle in effect
    # whose basis holds one (a session relaying the owner's answer).
    if ! jq -e '.status == null or .status == "in-effect"' <<<"$shown" >/dev/null; then
        printf '%s: the answer for %s is no longer in effect\n' "$PROG" "$TOPIC" >&2
        return 4
    fi
    case "$outcome" in
        answered)
            person_answer "$shown" || {
                printf '%s: the answer for %s is not a person'"'"'s answer that counts on this machine\n' "$PROG" "$TOPIC" >&2
                return 4
            }
            VIA=$(app_via "$shown") ;;
        settled)
            local b bs found=""
            bs=$(jq -r '.decision.basis[]? | "\(.session):\(.id)"' <<<"$shown") || bs=""
            for b in $bs; do
                shown_b=$("$KOTO" decisions show "${b%%:*}" "${b#*:}" </dev/null) || { printf '%s: cannot read the basis of the answer for %s\n' "$PROG" "$TOPIC" >&2; return 2; }
                person_answer "$shown_b" && { found=1; VIA=$(app_via "$shown_b"); break; }
            done
            [ -n "$found" ] || {
                printf '%s: the question for %s was settled with no person'"'"'s answer that counts on this machine behind it\n' "$PROG" "$TOPIC" >&2
                return 4
            } ;;
        *)
            printf '%s: the question for %s closed with no answer to act on\n' "$PROG" "$TOPIC" >&2
            return 4 ;;
    esac
    text=$(printf '%s' "$text" | tr '[:upper:]' '[:lower:]' | sed -e 's/^[[:space:]]*//')
    case "$text" in
        accept | accept[!a-z]*) ANSWER=accept ;;
        refuse | refuse[!a-z]*) ANSWER=refuse ;;
        *) printf '%s: the answer for %s is neither accept nor refuse\n' "$PROG" "$TOPIC" >&2; return 4 ;;
    esac
    return 0
}

case "$MODE" in
enter)
    # report_source names the path that came here: take_report's exit 5 edge
    # leaves it at message, as wait's report edge wrote it, and every
    # wait_leg edge into origin_hold writes leg. A new edge into origin_hold
    # must set it too, or a leg result would be read as a held message.
    SRC=$(ctx report_source) || die 2 "cannot read report_source"
    if [ "$SRC" = message ]; then
        # A message held from take_report: the leg is the holding's own, read
        # from the record, since wait_target names whatever leg the wait last
        # read.
        TOPIC=$(ctx report_topic) || die 2 "cannot read report_topic"
        dc_valid_topic "$TOPIC" || die 2 "report_topic names no valid topic"
        ROW=$(dc_record_read "$SESSION" "$TOPIC") || die 2 "the record could not be read for $TOPIC"
        RP=$(dc_rp_from_row "$(jq -r '.return_path // "" | strings' <<<"$ROW")")
        REQ=${RP%%:*}
        LEG=${RP#*:}
        [ "$RP" != message ] && [[ $REQ =~ $DC_RE_REQ ]] && [[ $LEG =~ $DC_RE_LEG ]] || die 2 "the holding for $TOPIC names no valid leg"
    else
        TARGET=$(ctx wait_target) || die 2 "cannot read wait_target"
        TOPIC=$(jq -r 'select(.path == "leg") | .topic // "" | strings' <<<"$TARGET")
        REQ=$(jq -r 'select(.path == "leg") | .request // "" | strings' <<<"$TARGET")
        LEG=$(jq -r 'select(.path == "leg") | .leg // "" | strings' <<<"$TARGET")
        dc_valid_topic "$TOPIC" || die 2 "wait_target names no leg-bound topic"
        [[ $REQ =~ $DC_RE_REQ ]] && [[ $LEG =~ $DC_RE_LEG ]] || die 2 "wait_target names no valid leg"
    fi
    # A hold already recorded for this leg is kept only when it is the same
    # kind: a held message (reason request_not_on_host) never reuses a leg
    # result's hold on the same leg, nor the other way round, since
    # report-source.sh admits a message only on a request_not_on_host accept.
    OLD=$(ctx origin_hold) || die 2 "cannot read origin_hold"
    MSG=false
    [ "$SRC" = message ] && MSG=true
    if [ -n "$OLD" ] && jq -e --arg r "$REQ" --arg l "$LEG" --argjson m "$MSG" \
        '.request == $r and .leg == $l and ((.reason == "request_not_on_host") == $m)' <<<"$OLD" >/dev/null; then
        exit 0
    fi
    STATUS=unreadable REASON="" PHRASE="origin unchecked"
    if [ "$SRC" = message ]; then
        # This host's store doesn't hold the request, and koto can't read
        # another host's (tsukumogami/koto#970): nothing can be compared.
        STATUS=not_confirmed REASON=request_not_on_host PHRASE="not confirmed as the delegate's"
        RC=1
    else
        LINE=$(bash "$LEG_ORIGIN" "$SESSION" "$REQ:$LEG" 2>/dev/null)
        RC=$?
    fi
    if [ "$RC" -eq 0 ]; then
        case "$LINE" in
            origin=unchecked) STATUS=unchecked ;;
            "origin=not_confirmed reason="*) STATUS=not_confirmed REASON=${LINE#*reason=} PHRASE="not confirmed as the delegate's" ;;
            # A result that reads confirmed now still came here because the
            # gate didn't say so; the hold keeps it, as for a failed read.
            *) STATUS=unreadable ;;
        esac
    fi
    case "$REASON" in '' | id_differs | stamp_unknown | stamp_missing | different_driver | request_not_on_host) ;; *) REASON="" ;; esac
    NEW=$(jq -cn --arg t "$TOPIC" --arg r "$REQ" --arg l "$LEG" --arg s "$STATUS" --arg why "$REASON" --arg p "$PHRASE" \
        '{topic:$t, request:$r, leg:$l, status:$s, reason:$why, phrase:$p, answer:""}')
    put origin_hold "$NEW" || die 2 "cannot write origin_hold"
    case "$STATUS" in
        not_confirmed) DETAIL="reason $REASON" ;;
        unchecked) DETAIL="no identity was kept at launch" ;;
        *) DETAIL="its origin could not be read" ;;
    esac
    entry "Origin: $TOPIC -- the leg result is $PHRASE ($DETAIL); it is held for the owner's answer, accept or refuse."
    printf 'origin_hold=%s\n' "$STATUS"
    exit 0
    ;;
content)
    hold
    # The person reads this knowing nothing of legs, hosts or reason codes, so
    # each case says what happened. `raise` refuses the codes themselves.
    case "$(jq -r '"\(.status) \(.reason)"' <<<"$HOLD")" in
        "not_confirmed request_not_on_host") WHY="the coordinator moved to another computer, and the record the worker's result belongs in isn't there" ;;
        "not_confirmed id_differs") WHY="the record names another session than the one the coordinator started" ;;
        not_confirmed*) WHY="the record doesn't show whether the worker the coordinator started wrote it" ;;
        unchecked*) WHY="the coordinator kept no note of which worker it started" ;;
        *) WHY="what it needs for the comparison couldn't be read" ;;
    esac
    jq -n --arg t "$TOPIC" --arg why "$WHY" '{
        context: ("A worker finished \($t) and sent back its result. Before using a result, the coordinator checks that it came from the worker it started."),
        problem: ("For this one it can'"'"'t tell: \($why). Until you answer, the work is held and nothing is merged."),
        question: ("Should the coordinator use this result for \($t)?"),
        options: [
            {label: "refuse", reason: "Nothing is merged that the coordinator couldn'"'"'t confirm, at the cost of doing the work again.",
             next: "The result isn'"'"'t used, and the work has to be done again. The record shows that you refused it."},
            {label: "accept", reason: "The work isn'"'"'t done twice, at the cost of trusting a result whose writer isn'"'"'t confirmed.",
             next: "The result is used as if it were confirmed, and the record shows that you accepted it."}
        ],
        ground: "Whether to use a result that can'"'"'t be traced to its worker is the owner'"'"'s call.",
        waiting: [$t],
        label: "leg result origin"
    }' >"$OUT" || die 2 "cannot write $OUT"
    exit 0
    ;;
answer)
    hold
    owner_answer
    RC=$?
    [ "$RC" -eq 0 ] || exit "$RC"
    if [ "$SETTLED" != "$ANSWER" ]; then
        printf '%s: the owner answered %s for %s; run origin-hold.sh settle\n' "$PROG" "$ANSWER" "$TOPIC" >&2
        exit 1
    fi
    [ "$ANSWER" = accept ] && exit 0
    exit 3
    ;;
settle)
    hold
    owner_answer
    RC=$?
    case "$RC" in
        0) ;;
        2) exit 2 ;;
        *) exit 1 ;;
    esac
    [ "$SETTLED" = "$ANSWER" ] && { printf 'settled=%s\n' "$ANSWER"; exit 0; }
    [ -z "$SETTLED" ] || die 2 "origin_hold already records $SETTLED, not $ANSWER"
    # A held message (reason request_not_on_host) is about the worker's
    # messages, not a leg result: its accept is not written onto the leg key,
    # whose origin_answer accept --releg reads as the owner's accept of the
    # leg result's origin. A refusal is written, since the unit is re-legged
    # as refused either way.
    WHAT="leg result"
    MSGHOLD=$(jq -r '.reason // "" | strings' <<<"$HOLD")
    [ "$MSGHOLD" = request_not_on_host ] && WHAT="message"
    if [ "$ANSWER" = refuse ]; then
        "$KOTO" request abandon-request "$REQ" --rationale "the owner refused the $WHAT for $TOPIC, which is $PHRASE; the unit goes out on a new leg" \
            </dev/null >/dev/null 2>"$WD/abandon.err" ||
            printf '%s: request %s was not abandoned here (%s); dispatch-worker.sh --releg abandons it\n' "$PROG" "$REQ" "$(head -n 1 "$WD/abandon.err")" >&2
    fi
    # A leg with no key (one opened before keys) has nowhere to keep the
    # answer; origin_hold keeps it, and --releg replaces a leg koto no longer
    # holds as a missing one.
    KEY=$(dc_leg_get "$SESSION" "$REQ" "$LEG")
    RCK=$?
    [ "$WHAT" = message ] && [ "$ANSWER" = accept ] && [ "$RCK" = 0 ] && RCK=1
    case "$RCK" in
        0) KEY=$(dc_leg_field "$KEY" origin_answer "$ANSWER") || die 2 "cannot set origin_answer on the leg key"
           dc_leg_put "$SESSION" "$REQ" "$LEG" "$KEY" || die 2 "cannot write the leg key for $REQ:$LEG" ;;
        1) ;;
        *) die 2 "cannot read the leg key for $REQ:$LEG" ;;
    esac
    put origin_hold "$(jq -c --arg a "$ANSWER" '.answer = $a' <<<"$HOLD")" || die 2 "cannot write origin_hold"
    if [ "$ANSWER" = accept ]; then
        entry "Origin: $TOPIC -- the owner accepted the $WHAT, which stays $PHRASE; it lands.$VIA"
    else
        entry "Origin: $TOPIC -- the owner refused the $WHAT, which stays $PHRASE and stays on koto's record; its request is abandoned and the unit goes out on a new leg.$VIA"
    fi
    printf 'settled=%s\n' "$ANSWER"
    exit 0
    ;;
esac
