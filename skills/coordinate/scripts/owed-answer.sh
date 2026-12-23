#!/usr/bin/env bash
# owed-answer.sh -- keep an owner's answer koto hasn't recorded (shirabe#2306):
# a settle is recorded once koto answers, and a choice the owner made in a
# prompt waits for the question to be put again (shirabe#2941).
#
# When `shirabe question answer` or `settle` exits 10 (`not_recorded`), koto
# holds nothing of what the owner decided. The error carries the command to
# run again (`retry`) and who may run it (`retry_from`): a settle's records it
# at any time, an answer's only in the turn it was made in. This script is the
# only writer of what keeps it:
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
#      timing out: a settle is unknown, nothing is written, the row stays
#      (for an answer, see below). Closed with an
#      answer: koto holds it, the row leaves Work, no retry runs. Closed as
#      withdrawn: the row stays, its Next saying so, and a person ends it.
#   2. a retry with `retry_from: any` runs anywhere; one with
#      `harness_session` runs only in that harness session
#      (CLAUDE_CODE_SESSION_ID), and elsewhere the row says it waits on it:
#      a settle that stopped before it knew which koto session to write to.
#   3. the retry, bounded. Only the question command's own exits are read,
#      never koto's: 0 written, 7 already recorded, 10 still not recorded
#      (its cause kept), 6 the write's outcome unknown, anything else a
#      failure. The row stays owed after every one but 0 and 7.
#   4. after 0 or 7, the same bounded history read must show the question
#      closed with an answer before the row leaves; a read that fails leaves
#      it `unconfirmed`, and the next attempt starts again at 1. If koto
#      still shows it open there, step 3 writes again, which is safe: a
#      question already recorded answers 7, and nothing is recorded twice.
# Steps 2 to 4 are a settle's only. `shirabe question answer` records a choice
# only in the turn it was made in (shirabe#2601), and a kept one has already
# failed its retry in that turn, so its command is never run here. --add writes
# its row `needs_person`: its Next says the question has to be asked again, and
# an attempt does step 1 alone, which still ends the row when koto turns out to
# hold the answer. A read that fails there changes nothing about that: the
# question has to be asked again either way.
#
# Nothing here drops an owed answer or withdraws its question. The row
# leaves Work only on koto's word that the question is answered, or by
# --end, a person's end with a reason (the withdrawn case, or a harness
# session that is gone or an answer that needs a person, where the owner is
# asked again).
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
# attempts every owed-answer row of S's record, oldest first, or the one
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
# CLAUDE_CODE_SESSION_ID (the harness session this runs in), and HOME.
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
READ_SECS=10 RETRY_SECS=30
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
rd_valid_secs "$READ_SECS" && rd_valid_secs "$RETRY_SECS" || usage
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
next_line() { # next_line <state> <label>
    case "$1" in
        waiting_session)
            printf 'nothing to do while the session that settled this question is open: its answer (%s) is kept and that session records it; if that session has ended, tell the coordinator' "$2" ;;
        withdrawn)
            printf 'koto shows this question withdrawn while your answer (%s) was owed: tell the coordinator whether your answer still stands' "$2" ;;
        needs_person)
            printf 'your answer (%s) is not recorded, and a choice can only be recorded in the turn you make it: tell the coordinator to ask you this question again' "$2" ;;
        *)
            printf 'nothing to do: your answer (%s) is kept and will be recorded when koto answers' "$2" ;;
    esac
}

write_row() { # write_row <identity> <who> <state> <label>
    OWED_ANSWER_WRITER=1 bash "$STORED_SET" --session "$SESSION" --work "$1" --kind owed-answer --who "$2" \
        --next "$(next_line "$3" "$4")" > /dev/null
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
# tries and cause.
save_key() {
    jq -c --argjson tries "$TRIES" --arg c "$CAUSE" --arg s "$3" --arg t "$(rd_now)" \
        '.tries = $tries | .cause = $c | .state = $s | .last_try = $t' "$T/key.json" > "$T/key.next" \
        && ctx_put "$2" "$(key_of "$1")" "$T/key.next"
}
# is_answer: whether the stored command is an answer's, never run here.
is_answer() { [ "$(jq -r '.owed.retry[2] // ""' "$T/key.json")" = answer ]; }
# ask_again <identity> <holder> <label>: an answer koto isn't known to hold.
# Turns a row an older version left owed, the row before the key, so a pass
# stopped between the two gets here again.
ask_again() {
    [ "$(jq -r '.state // ""' "$T/key.json")" = needs_person ] || {
        write_row "$1" "$2" needs_person "$3" && save_key "$1" "$2" needs_person; }
    unlock; fact needs_person "$(next_line needs_person "$3")"
}

# attempt <identity> <holder>: one attempt, its fact in
# $T/fact.json.
attempt() {
    local id=$1 holder=$2 label from hs rc out argv=() a
    TRIES=0 CAUSE=""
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
    label=$(jq -r '.label // ""' "$T/key.json")
    # 1. Does koto hold it already?
    history "$id"
    if [ "$H_OK" = 0 ]; then
        if is_answer && [ "$(jq -r '.state // ""' "$T/key.json")" != withdrawn ]; then
            ask_again "$id" "$holder" "$label"; return
        fi
        unlock; fact not_verified "$H_WHY"; return
    fi
    if [ "$H_OPEN" = false ]; then
        if [ "$H_OUTCOME" = withdrawn ]; then
            [ "$(jq -r '.state // ""' "$T/key.json")" = withdrawn ] || {
                save_key "$id" "$holder" withdrawn && write_row "$id" "$holder" withdrawn "$label"; }
            unlock; fact withdrawn; return
        fi
        local was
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
    # A choice counts only in the turn it was made in: it is never run here.
    if is_answer; then ask_again "$id" "$holder" "$label"; return; fi
    # 2. Who may run it.
    from=$(jq -r '.owed.retry_from // ""' "$T/key.json")
    if [ "$from" != any ]; then
        hs=$(jq -r '.owed.harness_session // ""' "$T/key.json")
        if [ -z "$hs" ] || [ "${CLAUDE_CODE_SESSION_ID:-}" != "$hs" ]; then
            [ "$(jq -r '.state // ""' "$T/key.json")" = waiting_session ] || {
                save_key "$id" "$holder" waiting_session && write_row "$id" "$holder" waiting_session "$label"; }
            unlock; fact waiting_session; return
        fi
    fi
    # 3. The retry: only `shirabe question settle` with this identity.
    while IFS= read -r a; do argv+=("$a"); done < <(jq -r '.owed.retry[]?' "$T/key.json")
    if [ "${#argv[@]}" -lt 4 ] || [ "${argv[0]}" != shirabe ] || [ "${argv[1]}" != question ] \
        || [ "${argv[2]}" != settle ] || [ "${argv[3]}" != "$id" ]; then
        unlock; fact not_verified "its stored retry is not a shirabe question settle of $id"; return
    fi
    TRIES=$((TRIES + 1))
    out=$(rd_deadline "$RETRY_SECS" "$SHIRABE" "${argv[@]:1}" < /dev/null 2> /dev/null)
    rc=$?
    case "$rc" in
        0 | 7) ;;
        10) CAUSE=$(printf '%s' "$out" | jq -r '(.error // .).cause.code // "not_recorded"' 2> /dev/null) || CAUSE=not_recorded
            [ -n "$CAUSE" ] || CAUSE=not_recorded ;;
        6) CAUSE="the write's outcome is unknown" ;;
        124) CAUSE="the retry ran past ${RETRY_SECS}s" ;;
        *) CAUSE="the retry exited $rc" ;;
    esac
    if [ "$rc" != 0 ] && [ "$rc" != 7 ]; then
        save_key "$id" "$holder" owed
        unlock; fact owed; return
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
    STATE=owed
    [ "$(jq -r '.retry[2] // ""' "$T/owed.json")" != answer ] || STATE=needs_person
    jq -c --arg l "$LABEL" --arg t "$(rd_now)" --arg s "$STATE" '{owed: ., label: $l, added: $t, tries: 0, cause: .cause.code, state: $s}' \
        "$T/owed.json" > "$T/key.json" || die "jq failed"
    ctx_put "$SESSION" "$(key_of "$ID")" "$T/key.json" || die "cannot keep the retry on $SESSION"
    write_row "$ID" "$SESSION" "$STATE" "$LABEL" || die "kept the retry on $SESSION, but the Work row wasn't written; run --add again"
    if [ "$STATE" = owed ]; then
        echo "owed: $ID kept; the next turn or reconcile tries it"
    else
        echo "needs_person: $ID: tell the owner: $(next_line needs_person "$LABEL")"
    fi
    ;;
retry)
    : > "$T/targets"
    if [ -n "$IDENTITY" ]; then
        printf '%s\t%s\n' "$IDENTITY" "${HOLDER:-$SESSION}" >> "$T/targets"
    else
        rows > "$T/rows" || die "cannot read the record's Work rows"
        jq -r '"\(.item)\t\(.who)"' "$T/rows" >> "$T/targets" || die "jq failed"
    fi
    while IFS="$(printf '\t')" read -r ID H; do
        [ -n "$ID" ] || continue
        if ! [[ $ID =~ $RE_IDENTITY ]] || ! [[ $H =~ $RE_SESSION ]]; then
            fact not_verified "the row's question or session is unreadable"
        else
            attempt "$ID" "$H"
        fi
        if [ "$JSON" = 1 ]; then
            jq -c --arg id "$ID" '. + {identity: $id}' "$T/fact.json"
        else
            jq -r --arg id "$ID" '"\($id): " + (if .status == "ok" then .state + (if .cause != "" then " (tries \(.tries), last \(.cause))" else "" end) + (if .state == "needs_person" then ": tell the owner: " + .reason else "" end) else "not verified: " + .reason end)' "$T/fact.json"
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
