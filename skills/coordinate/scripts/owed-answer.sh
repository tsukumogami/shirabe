#!/usr/bin/env bash
# owed-answer.sh -- keep an owner's answer koto hasn't recorded, and record it
# once koto answers (shirabe#2306).
#
# When `shirabe question answer` or `settle` exits 10 (`not_recorded`), the
# owner's answer is owed to koto, not lost: the error carries the exact
# command that records it (`retry`) and who may run it (`retry_from`). This
# script is the only writer of what keeps it:
#
#   - a Work row of kind `owed-answer` in the run's record: Item the
#     question's identity, Who the koto session holding the retry, Next one
#     line for the person reading the reconcile report, saying what waits on
#     them. A whole-record write can't drop or change it (state-write-core.sh
#     lets the Work section change only through state-stored-set.sh).
#   - the context key coord/owed-answer/<identity>.json on that session: the
#     not_recorded error as printed, the owner's label, when it was added, and
#     the tries so far with the last cause. The retry stays out of the record
#     because a settle's free-text reason needn't pass its text checks.
#
# An attempt on one question holds a lock of its own (a directory made with
# mkdir under $HOME/.cache/shirabe/owed-answer/, holding its pid; one whose
# process is gone is taken over, a live one never is), so the agent's turn
# and a reconcile pass that try the same question close together make one
# write: the second waits for nothing and reports it busy, or, once the
# first is done, finds the question closed and writes nothing.
#
# Inside the lock an attempt is:
#   1. one bounded `koto decisions history <identity>` read. Read failing or
#      timing out: unknown, nothing is written, the row stays. Closed with an
#      answer: koto holds it, the row leaves Work, no retry runs. Closed as
#      withdrawn: the row stays, its Next saying so, and a person ends it.
#   2. an answer's retry (`retry_from: harness_session`) runs only in that
#      harness session (CLAUDE_CODE_SESSION_ID); elsewhere it isn't run and
#      the row says it waits on the session the owner answered in. A
#      settle's (`retry_from: any`) runs anywhere.
#   3. the retry, bounded: by --retry-deadline when given, else 30 seconds
#      for a settle, and for an answer the time its combined read may take
#      (its --read-timeout, else SHIRABE_KOTO_READ_TIMEOUT, else the 80 that
#      `shirabe question answer` gives it) plus 35 for its other reads and
#      its write, 575 at most: the flag's own limit is 540, and a larger
#      SHIRABE_KOTO_READ_TIMEOUT is held to it here. A whole --retry pass is
#      held to PASS_SECS, half a minute under the ten minutes a caller's tool
#      call can have, which leaves time to start up, stop a late retry and
#      write the record. A retry that doesn't fit in what is left isn't
#      started, a question whose history read doesn't fit isn't looked at,
#      and the next pass takes them first. Nothing waits this long unless an answer is
#      owed. The try is stored before it runs, so a pass killed partway
#      leaves the answer owed with the same retry, behind the others in the
#      next pass. Only the question command's own exits are read, never
#      koto's: 0 written, 7 already recorded, 10 still not recorded
#      (its cause kept, and a longer --read-timeout its new retry carries, so
#      the next attempt has it), 6 the write's outcome unknown, anything else a
#      failure. Every one but 0 and 7 keeps the row as owed, but for two
#      that repeating can't be counted on to get past, where the row turns
#      needs_person and its Next asks the owner to act:
#        - the combined read fell short and a longer one wouldn't help (the
#          error's combined_read, or a retry stopped here after the longest
#          time an answer's can have). It is still retried.
#        - the pick can't be recorded any more: `answer` takes one only in
#          the turn it was made in (exit 1, field turn), with a person there
#          (exit 9). It isn't run again (shirabe#2601).
#   4. after 0 or 7, the same bounded history read must show the question
#      closed with an answer before the row leaves; a read that fails leaves
#      it `unconfirmed`, and the next attempt starts again at 1. If koto
#      still shows it open there, step 3 writes again, which is safe: a
#      question already recorded answers 7, and nothing is recorded twice.
# Nothing here drops an owed answer or withdraws its question. The row
# leaves Work only on koto's word that the question is answered, or by
# --end, a person's end with a reason (the withdrawn case, or a harness
# session that is gone, where the owner is asked again through
# /shirabe:pending).
#
# Usage:
#   owed-answer.sh --session S --add FILE [--label TEXT]
#   owed-answer.sh --session S --retry [--identity I [--holder H]] [--json]
#                  [--read-deadline SECS] [--retry-deadline SECS]
#   owed-answer.sh --session S --list
#   owed-answer.sh --session S --end I --reason TEXT
#
# --add takes the not_recorded error as `shirabe question answer|settle`
# printed it (the {"v": 1, "error": {...}} line, or the error object alone),
# keeps it on S, and writes the Work row; --label is the option the owner
# chose, in the words they saw it in (default: the error's `chosen`). --retry
# attempts every owed-answer row of S's record, the one tried longest ago
# first, or the one
# --identity names, whose retry H holds (default: the row's Who, else S);
# --json prints one fact per question in reconcile-report.sh's shape,
# {kind: owed, status: ok|not_verified, state, tries, cause, reason,
# read_at}, state one of recorded, already_answered, owed, unconfirmed,
# waiting_session, withdrawn, needs_person. --list prints the rows with what each stored
# retry holds. --end removes a row and its key, keeping the reason in
# coord/owed-answer-ended/<identity>.json.
#
# Exit codes: 0 done (an attempt that leaves the answer owed is still 0: the
# row says so); 1 --add or --end refused; 64 usage; 66 a koto context or
# record read or write failed outside an attempt.
#
# Environment: KOTO_BIN (default koto), SHIRABE_BIN (default shirabe),
# OWED_ANSWER_STORED_SET (default state-stored-set.sh beside this script),
# CLAUDE_CODE_SESSION_ID (the harness session this runs in), HOME, and
# OWED_ANSWER_PASS_SECS (the suite's, for a shorter pass).
#
# Requires: bash 3.2+, jq, koto, shirabe (for a retry).
set -uo pipefail

PROG=owed-answer
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=reconcile-deps.sh
. "$HERE/reconcile-deps.sh"
KOTO=${KOTO_BIN:-koto}
SHIRABE=${SHIRABE_BIN:-shirabe}
STORED_SET=${OWED_ANSWER_STORED_SET:-$HERE/state-stored-set.sh}
# A question identity as shirabe question prints it. reconcile-check.sh and
# reconcile-read.sh write the same pattern; a change to it goes in all three.
RE_IDENTITY='^[A-Za-z0-9][A-Za-z0-9._-]{0,127}/[0-9]{12}$'
RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$'

usage() { awk '/^# Usage:/{on=1} on&&/^# --add takes/{exit} on' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
die() { echo "$PROG: $*" >&2; exit 66; }
refuse() { echo "$PROG: $*" >&2; exit 1; }

MODE="" SESSION="" FILE="" LABEL="" IDENTITY="" HOLDER="" JSON=0 REASON=""
READ_SECS=10 RETRY_SECS=""
# When one --retry pass's last read has to be over, and whether the pass has
# run a retry yet.
PASS_SECS=${OWED_ANSWER_PASS_SECS:-570} RAN=0
setmode() { [ -z "$MODE" ] || usage; MODE=$1; }
while [ $# -gt 0 ]; do
    case "$1" in
        --retry) setmode retry; shift; continue ;;
        --list) setmode list; shift; continue ;;
        --json) JSON=1; shift; continue ;;
    esac
    [ $# -ge 2 ] || usage
    case "$1" in
        --session) SESSION=$2 ;;
        --add) setmode add; FILE=$2 ;;
        --end) setmode end; IDENTITY=$2 ;;
        --label) LABEL=$2 ;;
        --identity) IDENTITY=$2 ;;
        --holder) HOLDER=$2 ;;
        --reason) REASON=$2 ;;
        --read-deadline) READ_SECS=$2 ;;
        --retry-deadline) RETRY_SECS=$2 ;;
        *) usage ;;
    esac
    shift 2
done
[ -n "$MODE" ] && [[ $SESSION =~ $RE_SESSION ]] || usage
rd_valid_secs "$READ_SECS" && rd_valid_secs "$PASS_SECS" && { [ -z "$RETRY_SECS" ] || rd_valid_secs "$RETRY_SECS"; } || usage
[ -z "$IDENTITY" ] || [[ $IDENTITY =~ $RE_IDENTITY ]] || usage
[ -z "$HOLDER" ] || [[ $HOLDER =~ $RE_SESSION ]] || usage
case "$MODE" in
    add) [ -z "$IDENTITY$HOLDER$REASON" ] && [ "$JSON" = 0 ] || usage ;;
    end) [ -n "$REASON" ] && [ -z "$HOLDER$LABEL" ] || usage ;;
    retry) [ -z "$LABEL$REASON" ] && { [ -z "$HOLDER" ] || [ -n "$IDENTITY" ]; } || usage ;;
    list) [ -z "$IDENTITY$HOLDER$LABEL$REASON" ] || usage ;;
esac

T=$(mktemp -d "${TMPDIR:-/tmp}/owed-answer.XXXXXX") || die "cannot make a temporary directory"
LOCKS=()
LOCKED=""
cleanup() {
    local l
    for l in ${LOCKS[@]+"${LOCKS[@]}"}; do rm -rf "$l"; done
    rm -rf "$T"
}
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
rd_idle "$T" || die "cannot open the read deadline's pipe"

# retry_secs answer|settle ARG... -- how long this retry may run (step 3).
retry_secs() {
    [ "$1" = answer ] || { echo 30; return; }
    local cap="" prev="" a
    for a in "$@"; do
        [ "$prev" != --read-timeout ] || cap=$a
        prev=$a
    done
    [ -n "$cap" ] || cap=${SHIRABE_KOTO_READ_TIMEOUT:-80}
    rd_valid_secs "$cap" || cap=80
    [ "$cap" -le 540 ] || cap=540
    echo $((cap + 35))
}

key_of() { printf 'coord/owed-answer/%s.json' "$1"; }
ctx_get() { # ctx_get <session> <key> <out>: 0 got, 1 absent, 2 failed
    "$KOTO" context exists "$1" "$2" > /dev/null 2>&1
    case $? in 0) ;; 1) return 1 ;; *) return 2 ;; esac
    "$KOTO" context get "$1" "$2" > "$3" 2> /dev/null || return 2
}
ctx_put() { "$KOTO" context add "$1" "$2" --from-file "$3" > /dev/null 2>&1; }

# The record's owed-answer rows, oldest first: {item, who, next, updated}.
rows() {
    bash "$STORED_SET" --session "$SESSION" --list > "$T/stored.json" 2> "$T/stored.err" \
        || { cat "$T/stored.err" >&2; return 1; }
    jq -c '[(.work // [])[] | select(.kind == "owed-answer")] | sort_by(.updated // "") | .[]' "$T/stored.json"
}

# The Next line a person reads in the reconcile report, by state.
next_line() { # next_line <state> <label> [turn]
    case "$1" in
        waiting_session)
            printf 'nothing to do while the session you answered in is open: your answer (%s) is kept and that session records it; if that session has ended, you are asked again through /shirabe:pending' "$2" ;;
        withdrawn)
            printf 'koto shows this question withdrawn while your answer (%s) was owed: tell the coordinator whether your answer still stands' "$2" ;;
        needs_person)
            if [ "${3:-}" = turn ]; then
                printf 'your answer (%s) is kept but can no longer be recorded, because a choice is recorded only in the turn you make it: ask the coordinator to put the question to you again' "$2"
            else
                printf 'your answer (%s) is kept but could not be recorded: koto first has to confirm that the question was asked on this computer, and that check does not finish. Ask the coordinator to set up a signing key here: it asks you to approve the key, which proves your answers come from you and makes the check unnecessary, and then may have to ask you this question once more' "$2"
            fi ;;
        *)
            printf 'nothing to do: your answer (%s) is kept and will be recorded when koto answers' "$2" ;;
    esac
}

write_row() { # write_row <identity> <who> <state> <label> [turn]
    OWED_ANSWER_WRITER=1 bash "$STORED_SET" --session "$SESSION" --work "$1" --kind owed-answer --who "$2" \
        --next "$(next_line "$3" "$4" "${5:-}")" > /dev/null
}
drop_row() { # drop_row <identity>: 0 gone (or never there), else failed
    OWED_ANSWER_WRITER=1 bash "$STORED_SET" --session "$SESSION" --done "$1" --kind owed-answer > /dev/null 2> "$T/drop.err" && return 0
    grep -q 'no Work row for' "$T/drop.err" && return 0
    cat "$T/drop.err" >&2
    return 1
}

# lock <identity>: 0 held now, 1 another live attempt holds it.
lock() {
    local base d pid
    base="$HOME/.cache/shirabe/owed-answer/$SESSION"
    mkdir -p "$base" 2> /dev/null || return 1
    d="$base/$(printf '%s' "$1" | tr '/' '_').lock"
    if ! mkdir "$d" 2> /dev/null; then
        pid=$(cat "$d/pid" 2> /dev/null)
        # A lock with no pid yet is being taken: it is held, unless it has
        # had no pid for over a minute, when its taker died between the
        # mkdir and the pid write and would hold the question forever.
        if { [ -n "$pid" ] && ! kill -0 "$pid" 2> /dev/null; } \
            || { [ -z "$pid" ] && [ -n "$(find "$d" -maxdepth 0 -mmin +1 2> /dev/null)" ]; }; then
            # Two waiters can both find it stale: the rename is atomic, so
            # only one moves it aside, and the other finds it held. One that
            # moved a lock another waiter had just taken again puts it back.
            mv "$d" "$d.stale.$$" 2> /dev/null || return 1
            if [ "$(cat "$d.stale.$$/pid" 2> /dev/null)" != "$pid" ]; then
                mv "$d.stale.$$" "$d" 2> /dev/null || rm -rf "$d.stale.$$"
                return 1
            fi
            rm -rf "$d.stale.$$"
            mkdir "$d" 2> /dev/null || return 1
        else
            return 1
        fi
    fi
    printf '%s\n' "$$" > "$d/pid"
    LOCKS+=("$d")
    LOCKED=$d
    return 0
}
unlock() { rm -rf "$LOCKED"; LOCKED=""; }

# history <identity>: H_OK (1 read, 0 not), H_OPEN, H_OUTCOME, H_WHY.
history() {
    local out rc
    H_OK=0 H_OPEN="" H_OUTCOME="" H_WHY=""
    out=$(rd_deadline "$READ_SECS" "$KOTO" decisions history "$1" < /dev/null 2> /dev/null)
    rc=$?
    if [ "$rc" -eq 124 ]; then H_WHY="timed out after ${READ_SECS}s"; return; fi
    if [ "$rc" -ne 0 ]; then H_WHY="koto could not read the question"; return; fi
    H_OPEN=$(printf '%s' "$out" | jq -r 'if (.open | type) == "boolean" then (.open | tostring) else "" end' 2> /dev/null)
    [ -n "$H_OPEN" ] || { H_WHY="koto's answer could not be read"; return; }
    H_OUTCOME=$(printf '%s' "$out" | jq -r '.answer.outcome // ""' 2> /dev/null)
    H_OK=1
}

# fact <state> [reason]: the attempt's result, as --json prints it, kept in
# $T/fact.json.
fact() {
    jq -nc --arg s "$1" --arg r "${2:-}" --argjson tries "${TRIES:-0}" --arg c "${CAUSE:-}" --arg t "$(rd_now)" '
        if $s == "not_verified" then {kind: "owed", status: "not_verified", reason: $r, tries: $tries, cause: $c, read_at: $t}
        else {kind: "owed", status: "ok", state: $s, tries: $tries, cause: $c, reason: $r, read_at: $t} end' > "$T/fact.json"
}

# save_key <identity> <holder> <state>: the stored retry with this attempt's
# tries and cause, and in `needs` why a person is needed (NEEDS).
save_key() {
    jq -c --argjson tries "$TRIES" --arg c "$CAUSE" --arg s "$3" --arg t "$(rd_now)" --arg n "$NEEDS" \
        '.tries = $tries | .cause = $c | .state = $s | .last_try = $t | .needs = $n' "$T/key.json" > "$T/key.next" \
        && ctx_put "$2" "$(key_of "$1")" "$T/key.next"
}

# by_last_try: "<identity> TAB <holder>" lines in, the one tried longest ago
# first (never tried before all), so one slow answer can't keep a pass from
# reaching the others. Each comes out with its stored state as a third field.
by_last_try() {
    local id h at st
    while IFS="$(printf '\t')" read -r id h; do
        at="" st=""
        if [[ $id =~ $RE_IDENTITY ]] && [[ $h =~ $RE_SESSION ]] && ctx_get "$h" "$(key_of "$id")" "$T/key.json"; then
            at=$(jq -r '.last_try // ""' "$T/key.json" 2> /dev/null)
            st=$(jq -r '.state // ""' "$T/key.json" 2> /dev/null)
        fi
        printf '%s\t%s\t%s\t%s\n' "${at:-0}" "$id" "$h" "${st:-owed}"
    done | LC_ALL=C sort -s -t "$(printf '\t')" -k1,1 | cut -f2-
}

# adopt_read_time <identity> <output>: when a retry that exited 10 prints a
# new retry that is the stored one but for --read-timeout, keep it: a stored
# retry repeated as it was would stop at the same place each time. Any other
# difference is left alone, so what the owner answered never changes here.
adopt_read_time() {
    printf '%s' "$2" | jq -c --arg q "$1" --slurpfile k "$T/key.json" '
        def bare: . as $a | [range(0; length) | select($a[.] != "--read-timeout" and (. == 0 or $a[. - 1] != "--read-timeout")) | $a[.]];
        (.error // .) as $e | $k[0] as $key
        | select($e.identity == $q and ($e.retry | type) == "array" and ($e.retry | bare) == ($key.owed.retry | bare))
        | $key | .owed.retry = $e.retry | .owed.retry_command = ($e.retry_command // .owed.retry_command)' \
        > "$T/key.adopted" 2> /dev/null && [ -s "$T/key.adopted" ] && mv "$T/key.adopted" "$T/key.json"
    return 0
}

# person_needed <output> <exit> <seconds asked for>: why repeating this retry
# can't be counted on: `turn`, `read`, or nothing when it can.
person_needed() {
    case "$2" in
        1) printf '%s' "$1" | jq -r 'if (.error // .).field == "turn" then "turn" else empty end' 2> /dev/null ;;
        9) echo turn ;;
        10) printf '%s' "$1" | jq -r '(.error // .).combined_read // empty | select(.retry_secs <= .had_secs) | "read"' 2> /dev/null ;;
        # Stopped here, it says nothing itself. 575 is the most retry_secs gives.
        124) [ -n "$RETRY_SECS" ] || [ "$3" -lt 575 ] || echo read ;;
    esac
}

# attempt <identity> <holder> [state]: one attempt, its fact in
# $T/fact.json. The state is the stored one, for a question this pass has no
# time to look at.
attempt() {
    local id=$1 holder=$2 label from hs rc out secs asked left was argv=() a
    TRIES=0 CAUSE="" NEEDS=""
    if [ $((SECONDS + READ_SECS)) -gt "$PASS_SECS" ]; then
        fact "${3:-owed}" "not tried in this pass, which had no time left for it; the next one takes it first"
        return
    fi
    if ! lock "$id"; then
        fact owed "another attempt on this question is running"
        return
    fi
    ctx_get "$holder" "$(key_of "$id")" "$T/key.json"
    case $? in
        0) ;;
        1)
            # An attempt that recorded it a moment ago removed the key; koto
            # then shows the question answered, and nothing is written.
            history "$id"
            if [ "$H_OK" = 1 ] && [ "$H_OPEN" = false ] && [ "$H_OUTCOME" != withdrawn ] && drop_row "$id"; then
                unlock; fact already_answered; return
            fi
            unlock; fact not_verified "no retry is stored for it on $holder"; return ;;
        *) unlock; fact not_verified "its stored retry could not be read from $holder"; return ;;
    esac
    TRIES=$(jq -r '.tries // 0' "$T/key.json") CAUSE=$(jq -r '.cause // ""' "$T/key.json")
    label=$(jq -r '.label // ""' "$T/key.json") NEEDS=$(jq -r '.needs // ""' "$T/key.json")
    # 1. Does koto hold it already?
    history "$id"
    if [ "$H_OK" = 0 ]; then unlock; fact not_verified "$H_WHY"; return; fi
    if [ "$H_OPEN" = false ]; then
        if [ "$H_OUTCOME" = withdrawn ]; then
            [ "$(jq -r '.state // ""' "$T/key.json")" = withdrawn ] || {
                save_key "$id" "$holder" withdrawn && write_row "$id" "$holder" withdrawn "$label"; }
            unlock; fact withdrawn; return
        fi
        was=$(jq -r '.state // ""' "$T/key.json")
        if drop_row "$id"; then
            "$KOTO" context remove "$holder" "$(key_of "$id")" > /dev/null 2>&1
            unlock
            if [ "$was" = unconfirmed ]; then fact recorded; else fact already_answered; fi
        else
            unlock; fact not_verified "koto holds the answer, but its Work row could not be removed"
        fi
        return
    fi
    was=$(jq -r '.state // "owed"' "$T/key.json")
    [ "$was" = needs_person ] || was=owed
    # A pick that can't be recorded any more isn't run again.
    if [ "$was" = needs_person ] && [ "$NEEDS" = turn ]; then
        unlock; fact needs_person "tell the owner: $(next_line needs_person "$label" turn)"; return
    fi
    # 2. Who may run it.
    from=$(jq -r '.owed.retry_from // ""' "$T/key.json")
    if [ "$from" != any ]; then
        hs=$(jq -r '.owed.harness_session // ""' "$T/key.json")
        if [ -z "$hs" ] || [ "${CLAUDE_CODE_SESSION_ID:-}" != "$hs" ]; then
            # What the owner was asked to do still stands.
            if [ "$was" = needs_person ]; then
                unlock; fact needs_person "its retry waits on the session the owner answered in"; return
            fi
            [ "$(jq -r '.state // ""' "$T/key.json")" = waiting_session ] || {
                save_key "$id" "$holder" waiting_session && write_row "$id" "$holder" waiting_session "$label"; }
            unlock; fact waiting_session; return
        fi
    fi
    # 3. The retry: only `shirabe question answer|settle` with this identity.
    while IFS= read -r a; do argv+=("$a"); done < <(jq -r '.owed.retry[]?' "$T/key.json")
    if [ "${#argv[@]}" -lt 4 ] || [ "${argv[0]}" != shirabe ] || [ "${argv[1]}" != question ] \
        || { [ "${argv[2]}" != answer ] && [ "${argv[2]}" != settle ]; } || [ "${argv[3]}" != "$id" ]; then
        unlock; fact not_verified "its stored retry is not a shirabe question answer or settle of $id"; return
    fi
    secs=${RETRY_SECS:-$(retry_secs "${argv[@]:2}")}
    asked=$secs
    # What the pass has left, less the confirming read.
    left=$((PASS_SECS - READ_SECS - SECONDS))
    if [ "$secs" -gt "$left" ]; then
        if [ "$RAN" = 1 ] || [ "$left" -lt 1 ]; then
            unlock; fact "$was" "not tried in this pass, which had no time left for it; the next one takes it first"; return
        fi
        secs=$left
    fi
    RAN=1
    TRIES=$((TRIES + 1)) CAUSE="the attempt was cut off"
    save_key "$id" "$holder" "$was"
    out=$(rd_deadline "$secs" "$SHIRABE" "${argv[@]:1}" < /dev/null 2> /dev/null)
    rc=$?
    case "$rc" in
        0 | 7) ;;
        10) CAUSE=$(printf '%s' "$out" | jq -r '(.error // .).cause.code // "not_recorded"' 2> /dev/null) || CAUSE=not_recorded
            [ -n "$CAUSE" ] || CAUSE=not_recorded
            adopt_read_time "$id" "$out" ;;
        6) CAUSE="the write's outcome is unknown" ;;
        124) CAUSE="the retry ran past ${secs}s" ;;
        *) CAUSE="the retry exited $rc" ;;
    esac
    if [ "$rc" != 0 ] && [ "$rc" != 7 ]; then
        # Repeating it may never be enough: a person has to know.
        a=$(person_needed "$out" "$rc" "$asked")
        if [ -n "$a" ] && { [ "$was" != needs_person ] || [ "$NEEDS" != "$a" ]; } \
            && write_row "$id" "$holder" needs_person "$label" "$a"; then
            was=needs_person NEEDS=$a
        fi
        save_key "$id" "$holder" "$was"
        unlock
        if [ "$was" = needs_person ]; then
            fact needs_person "tell the owner: $(next_line needs_person "$label" "$NEEDS")"
        else
            fact owed
        fi
        return
    fi
    # 4. Confirm before the row leaves.
    history "$id"
    if [ "$H_OK" = 1 ] && [ "$H_OPEN" = false ] && [ "$H_OUTCOME" != withdrawn ]; then
        if drop_row "$id"; then
            "$KOTO" context remove "$holder" "$(key_of "$id")" > /dev/null 2>&1
            unlock; fact recorded; return
        fi
        CAUSE="recorded in koto, but its Work row could not be removed"
    fi
    save_key "$id" "$holder" unconfirmed
    unlock; fact unconfirmed "${H_WHY:-koto does not show it answered yet}"
}

case "$MODE" in
add)
    [ -f "$FILE" ] || refuse "no file $FILE"
    jq -c '(.error // .) | select(.code == "not_recorded" and (.retry | type) == "array")' "$FILE" > "$T/owed.json" 2> /dev/null
    [ -s "$T/owed.json" ] || refuse "$FILE is not a not_recorded error from shirabe question answer or settle"
    ID=$(jq -r '.identity // ""' "$T/owed.json")
    [[ $ID =~ $RE_IDENTITY ]] || refuse "the error names no question identity"
    [ -n "$LABEL" ] || LABEL=$(jq -r '.chosen // ""' "$T/owed.json")
    [ -n "$LABEL" ] || LABEL="as recorded in the coordinate record"
    jq -c --arg l "$LABEL" --arg t "$(rd_now)" '{owed: ., label: $l, added: $t, tries: 0, cause: .cause.code, state: "owed"}' \
        "$T/owed.json" > "$T/key.json" || die "jq failed"
    ctx_put "$SESSION" "$(key_of "$ID")" "$T/key.json" || die "cannot keep the retry on $SESSION"
    write_row "$ID" "$SESSION" owed "$LABEL" || die "kept the retry on $SESSION, but the Work row wasn't written; run --add again"
    echo "owed: $ID kept; it is retried at each reconcile and each turn until koto holds it"
    ;;
retry)
    : > "$T/targets"
    if [ -n "$IDENTITY" ]; then
        printf '%s\t%s\n' "$IDENTITY" "${HOLDER:-$SESSION}" >> "$T/targets"
    else
        rows > "$T/rows" || die "cannot read the record's Work rows"
        jq -r '"\(.item)\t\(.who)"' "$T/rows" > "$T/unsorted" || die "jq failed"
        by_last_try < "$T/unsorted" > "$T/targets"
    fi
    while IFS="$(printf '\t')" read -r ID H ST; do
        [ -n "$ID" ] || continue
        if ! [[ $ID =~ $RE_IDENTITY ]] || ! [[ $H =~ $RE_SESSION ]]; then
            fact not_verified "the row's question or session is unreadable"
        else
            attempt "$ID" "$H" "$ST"
        fi
        if [ "$JSON" = 1 ]; then
            jq -c --arg id "$ID" '. + {identity: $id}' "$T/fact.json"
        else
            jq -r --arg id "$ID" '"\($id): " + (if .status == "ok" then .state + (if .cause != "" then " (tries \(.tries), last \(.cause))" else "" end) + (if .reason != "" then ": " + .reason else "" end) else "not verified: " + .reason end)' "$T/fact.json"
        fi
    done < "$T/targets"
    ;;
list)
    rows > "$T/rows" || die "cannot read the record's Work rows"
    while IFS= read -r ROW; do
        ID=$(printf '%s' "$ROW" | jq -r .item) H=$(printf '%s' "$ROW" | jq -r .who)
        if [[ $ID =~ $RE_IDENTITY ]] && [[ $H =~ $RE_SESSION ]] && ctx_get "$H" "$(key_of "$ID")" "$T/key.json"; then
            jq -c --arg id "$ID" --arg h "$H" '{identity: $id, holder: $h, label, added, tries, cause, state,
                retry_from: .owed.retry_from, retry_command: .owed.retry_command}' "$T/key.json"
        else
            jq -nc --arg id "$ID" --arg h "$H" '{identity: $id, holder: $h, retry: null}'
        fi
    done < "$T/rows"
    ;;
end)
    rows > "$T/rows" || die "cannot read the record's Work rows"
    H=$(jq -r --arg id "$IDENTITY" 'select(.item == $id) | .who' "$T/rows" | head -1)
    [ -n "$H" ] || refuse "no owed-answer row for $IDENTITY"
    jq -nc --arg id "$IDENTITY" --arg r "$REASON" --arg t "$(rd_now)" '{identity: $id, reason: $r, ended: $t}' > "$T/ended.json"
    ctx_put "$SESSION" "coord/owed-answer-ended/$IDENTITY.json" "$T/ended.json" || die "cannot keep the reason on $SESSION"
    drop_row "$IDENTITY" || die "the Work row could not be removed"
    [[ $H =~ $RE_SESSION ]] && "$KOTO" context remove "$H" "$(key_of "$IDENTITY")" > /dev/null 2>&1
    echo "ended: $IDENTITY ($REASON)"
    ;;
esac
exit 0
