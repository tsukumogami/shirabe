#!/usr/bin/env bash
# teardown-questions.sh -- carry the open questions of a retired unit's koto
# sessions to the session that dispatched the unit, before the unit is torn
# down. A question that waits on a person stays with that person.
#
# Usage:
#   teardown-questions.sh [--check] [--no-person] --to <dispatcher> --reason <text> <session>...
#
# --check does every read and refusal below and stops before the first write:
# each open question prints `open <identity> waiting on <kind>:<name>`, one
# that already waits on the dispatcher too, and the last line is `teardown-questions: check <n> to
# carry`. A refusal over some of the questions still prints the others' `open`
# lines and the `answered` ones first. --no-person refuses, naming each, while a question the unit's
# sessions raised waits on a person. dispatch-worker.sh passes both when it
# hands a stopped worker's unit to a new worker (shirabe#3259): the new worker
# couldn't act on an answer that comes back to the old one's session.
#
# <dispatcher> is the session outside the unit that dispatched it: for the
# coordinator's teardown pass, the coordinator's own session. Each <session>
# is one of the unit's koto sessions.
#
# For each session, one `koto decisions open --at <session>` read lists the
# open questions raised at it, waiting on it or raised below it. Each question
# is taken once, by identity. Its raiser is the listing's `session` field and
# its holder the listing's `addressee`, whose `kind` decides what happens.
#
# A question the unit's sessions raised that waits on a person (kind
# `person`) is left where it is: nothing is written to it, it stays on that
# person's list, and its line says so. That isn't a refusal, and the rest of
# the unit's questions are carried. First the script checks that the question
# is on the list the person answers from, `koto decisions open
# --person=<handle>`. One that isn't there, or a list that can't be read
# whole, refuses before any carry is written.
#
# The dispatcher acts on the answer, so koto has to list the question there
# too (`koto decisions open --at <dispatcher>`): `shirabe question pending`
# at the dispatcher shows the answer only then. koto lists it for a run that
# <dispatcher> dispatched, at any depth. For any other run of the unit the
# script records the dispatcher before the first carry:
#
#   koto session link <run> --dispatched-by <dispatcher>
#
# <run> is the one that asked, or, when another run of the unit dispatched
# that one, the topmost of them. koto keeps a run's first link, so a run that
# a run outside the unit dispatched can't be linked, and neither can the
# question of an anchor. Those refuse before anything is linked or carried:
# the question's line says to wait for the answer, act on it and run the
# teardown again, since an answered question is no longer open. A link that
# fails, or one after which the dispatcher's list lacks the question, refuses
# before any carry. A later run finds the question listed and links nothing.
#
# A question the unit's sessions raised that a person has already answered is
# no longer open, so `koto decisions raised <session>` finds it. Its line
# names it and that person while no decision of any run cites the answer
# (`koto decisions history`): the session that asked is over, so somebody else
# has to act on it.
#
# A kind other than `session`, `anchor` and `person`, or an addressee with no
# kind or no name, refuses before any carry too, naming the question: the
# script can't tell who it waits on. So does one that two sessions' listings
# give two addressees.
#
# Any other question the unit's sessions raised, or one waiting on one of
# them, is the unit's to carry. "Waiting on one of them" holds for an
# addressee of kind `session` or `anchor`: a question raised below an anchor
# that is one of the unit's sessions waits on `anchor:<name>`, and that
# anchor is in the unit as much as a named session is. Each is carried to the
# dispatcher with one koto write recorded in the dispatcher's session:
#
#   koto decisions carry --in <dispatcher> --to <kind>:<dispatcher>
#       --reason <text> --by=session -- <raiser> <decision id>
#
# <kind> is `anchor` when a unit session's `koto session origin` names the
# dispatcher with dispatcher_kind `anchor`, else `session`. koto judges the
# writer on read: the raiser, a session continuing it, or one on its
# dispatcher chain, and the dispatcher is on the chain of every session it
# dispatched. A write koto stores without counting (its `counts` false, with
# an anomaly naming why) moved nothing, so it is a failed carry too. A question
# already waiting on the dispatcher needs no carry and is named as such.
#
# A question can be passed up to a person while the script runs. Right before
# each carry it reads the question's history again, and one that no longer
# waits on what the listing said stops the script there, not carried. koto can
# still take a question from a person when it's passed up between that read
# and the carry. The history shows that afterwards, so the script reads it
# once more after the carry and refuses, naming the question and the person.
# Every later run refuses too, before it carries anything and also when
# another carry has moved the question on since, until it's passed back up to
# a person.
#
# The carry answers nothing and chooses no option. Afterwards `shirabe question
# pending` at the dispatcher (or above it) lists the question waiting on the
# dispatcher, still raised by the unit's session, and the dispatcher can
# answer it or settle it there. koto keeps the raiser's session while the
# question is open, since the question lives in it; the teardown pass only
# archives that session, it never removes it from koto's store.
#
# Any other question listed (raised by a session outside the unit, below one
# of its sessions or continued by one, and waiting outside it too) is not the
# unit's to carry. It is left open and named, and the script refuses before
# any carry is written.
#
# A carry koto refuses stops the script there: the question's line names it
# and koto's reason (koto exits 2 and writes nothing for a destination outside
# the raiser's fleet tree, `recipient_outside_tree`; when the run that asked
# is the unit's and nothing dispatched it or the topmost run above it, the
# script links that run to the dispatcher, as above, and carries once more; a
# link that names somebody else stays, and the refusal stands), each question not yet
# tried is named as left, and the last line says which were carried before
# it. Those carries stand: the questions wait on the dispatcher, which is
# where they would go anyway.
#
# koto leaves a decision file it can't read out of the lists above and says
# nothing there, so a question can be missing from all of them. Before the
# first write the script therefore asks koto for every decision of the
# sessions involved:
#
#   koto decisions list <session> --format v1
#
# They are the unit's own sessions, the raisers of the questions to carry or
# leave, and every session a question was raised in, passed up in or carried
# in, as its history says. It refuses, naming the session, when that listing
# names a decision koto can't read, or a question or pass-up with no
# recipient (koto reads that one, and it waits on nobody); when koto doesn't
# know --format v1; when the listing fails, is killed or isn't whole; and when
# it takes longer than TEARDOWN_LIST_SECS or that limit can't be set. A line
# on stderr refuses too: koto exits 0 with a warning when it goes on without
# something it couldn't reach, and this can't tell which warnings leave a
# decision out. Its two hints about how it searched leave nothing out and
# don't refuse. What `koto session replace` leaves in a replaced session isn't
# damage, and is passed over.
#
# Two losses stay unseen. A recipient koto can't sort, with no kind (`owner`
# for `person:owner`), a kind it doesn't know or a name it doesn't take
# (`session:a/b`), puts the question on no list; koto writes the first two
# itself when it's told to. And any other session isn't
# listed, not even one that a session of the unit dispatched when it isn't
# named here: the question a damaged file held can't be found through that
# file, and listing the whole store would take a koto call per session. For
# those the teardown pass has only its own check that each file is one JSON
# object (archive-common.sh, ac_koto_unread).
#
# Output: one line per question, `carried <identity> to <kind>:<dispatcher>`
# or `left <identity> waiting on <kind>:<name>: <why>`, one line `answered
# <identity> by person:<handle>: no run has used the answer` per question a
# person answered and nobody used, then the last line
# `teardown-questions: done <n> carried` or `teardown-questions: refused:
# <why>` (--check has its own lines, above). A read that fails refuses, naming the session, the person or the
# question it was for, since what wasn't read may hold a question. The one
# exception is a `session origin` that fails by itself: the carry then goes to
# session:<dispatcher>, and koto refuses that if it's wrong.
# teardown-pass.sh (person_entries) cuts the person out of two of these lines:
# `left <identity> waiting on person:<handle>: it stays there, for that person
# to answer, so it isn't carried` and the `answered` line. A change to their
# wording goes there too.
#
# Exit codes: 0 with --check, nothing below refuses; else 0 every open question of the unit carried, already waiting on
# the dispatcher or left with the person it waits on (or none open); 1
# refused: a read failed or a list of its own can't be written, a question
# isn't the unit's, its addressee can't be told, koto can't read an entry of
# its history or a decision of a session involved, a person's question isn't on
# that person's list or that list can't be read, one can't be brought to the
# dispatcher's list, a question moved while the script ran, a carry took one
# from a person, or a carry failed (the carries before it stand); 64 usage; 74 a
# line above can't be written (the links and carries before it stand).
#
# Environment: KOTO names the tool (tests). TEARDOWN_LIST_SECS bounds each read
# of koto, in seconds (default 60, at most 110: koto gives up by itself on a
# listing after 120, with exit 4). TEARDOWN_READS_SECS bounds all the reads
# before the first write together (default 300, at most 540, below the ten
# minutes the pass may have): many slow ones could each keep their own limit
# and still outlast the caller, which then stops the pass without a last line.
# After the first write only the limit of each read holds, and the links and
# carries made before a refusal stand. A read over either limit, or killed,
# refuses and says which. `koto session origin` is never
# stopped (see ask), so one that never ends hangs the script; one that ends
# after the limit for all reads refuses. The writes, `session link` and
# `decisions carry`, have no limit: one stopped halfway wouldn't say whether
# it was made.
# bash 3.2.
set -uo pipefail

PROG=teardown-questions
HERE=$(cd "$(dirname "$0")" && pwd)
# For dc_with_deadline and dc_tree: macOS has no timeout command.
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"
KOTO="${KOTO:-koto}"
LIST_SECS="${TEARDOWN_LIST_SECS:-60}"
READS_SECS="${TEARDOWN_READS_SECS:-300}"
TAB=$(printf '\t')

usage() { echo "usage: $PROG [--check] [--no-person] --to <dispatcher> --reason <text> <session>..." >&2; exit 64; }
# The caller takes these lines for its list of the unit's questions, so one that
# can't be written ends the script.
say() { printf '%s\n' "$*" || { echo "$PROG: can't write what it prints" >&2; exit 74; }; }
refused() { say "$PROG: refused: $*"; exit 1; }
not_name() { case "$1" in ''|-*|*/*|*[[:space:]]*) return 0 ;; esac; return 1; }

REASON=""
TO=""
CHECK=0
NO_PERSON=0
while [ $# -gt 0 ]; do
    case "$1" in
        --reason) [ $# -ge 2 ] || usage; REASON=$2; shift 2 ;;
        --to) [ $# -ge 2 ] || usage; TO=$2; shift 2 ;;
        --check) CHECK=1; shift ;;
        --no-person) NO_PERSON=1; shift ;;
        --) shift; break ;;
        -*) usage ;;
        *) break ;;
    esac
done
[ -n "${REASON// /}" ] || usage
[ -n "$TO" ] || usage
not_name "$TO" && { echo "$PROG: not a session name: $TO" >&2; exit 64; }
[ $# -gt 0 ] || usage
for s in "$@"; do
    not_name "$s" && { echo "$PROG: not a session name: $s" >&2; exit 64; }
    [ "$s" != "$TO" ] || { echo "$PROG: $TO is one of the unit's sessions, so it can't be the unit's dispatcher" >&2; exit 64; }
done
command -v jq >/dev/null || refused "jq is not on PATH"
# dc_with_deadline waits with sleep: without it no limit would hold.
command -v sleep >/dev/null || refused "sleep is not on PATH, so koto's reads can't be given a time limit"
case "$LIST_SECS" in ''|0*|*[!0-9]*|????*) LIST_SECS=0 ;; esac
[ "$LIST_SECS" -ge 1 ] && [ "$LIST_SECS" -le 110 ] || refused "TEARDOWN_LIST_SECS isn't a number of seconds from 1 to 110, so koto's reads can't be given a time limit"
case "$READS_SECS" in ''|0*|*[!0-9]*|????*) READS_SECS=0 ;; esac
[ "$READS_SECS" -ge 1 ] && [ "$READS_SECS" -le 540 ] || refused "TEARDOWN_READS_SECS isn't a number of seconds from 1 to 540, so koto's reads can't be given a time limit together"

T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-questions.XXXXXX") || refused "mktemp failed"
trap 'rm -rf "${T:?}"' EXIT

# A list with a line missing would hide a question or a session, so each write
# of one is checked. All of these come before the first link or carry.
unwritten() { refused "can't write its list $1; nothing was carried"; }
# begin <list>...: each list, empty.
begin() { local l; for l in "$@"; do : >"$T/$l" || unwritten "$l"; done; }
# keep <list> <lines>: one line or more, added to the list.
keep() { printf '%s\n' "$2" >>"$T/$1" || unwritten "$1"; }

# ask <out> <err> <koto arguments>...: one read of koto, under both limits.
# koto's own exit, or 124 when a limit was reached. ASK_WHY says that it was
# stopped or killed or came too late, and is empty when its answer counts.
# `session origin` is never stopped: it may be downloading a context entry,
# koto writes that file in place, and `koto session resolve --keep local`
# would upload a half one. Only the limit for all reads is looked at, before
# it and after it. READS_FROM is when that limit began; the first link or
# carry clears it, so with neither it holds to the end.
READS_FROM=$SECONDS
ask() {
    local out=$1 err=$2 secs=$LIST_SECS left rc over="took longer than $LIST_SECS seconds and was stopped"
    shift 2
    ASK_WHY=""
    if [ -n "$READS_FROM" ]; then
        left=$((READS_SECS - (SECONDS - READS_FROM)))
        if [ "$left" -lt 1 ]; then
            ASK_WHY="wasn't started, since the $READS_SECS seconds for all of koto's reads were over"
            : >"$out"
            : >"$err"
            return 124
        fi
        if [ "$left" -lt "$secs" ]; then
            secs=$left
            over="was stopped when the $READS_SECS seconds for all of koto's reads were over"
        fi
    fi
    if [ "$1 $2" = "session origin" ]; then
        "$KOTO" "$@" </dev/null >"$out" 2>"$err"
        rc=$?
        if [ "$rc" -le 128 ] && [ -n "$READS_FROM" ] && [ $((SECONDS - READS_FROM)) -ge "$READS_SECS" ]; then
            ASK_WHY="ended after the $READS_SECS seconds for all of koto's reads were over"
            return 124
        fi
    else
        dc_with_deadline "$secs" dc_tree "$KOTO" "$@" </dev/null >"$out" 2>"$err"
        rc=$?
    fi
    if [ "$rc" -eq 124 ]; then ASK_WHY=$over
    elif [ "$rc" -gt 128 ]; then ASK_WHY="was killed"; fi
    return "$rc"
}

# said <name>: what koto gave with a failed read of <name>.json, after a colon,
# or nothing.
said() {
    local d
    d="$(jq -r '.error.code // empty' "$T/$1.json" 2>>"$T/jq.err")$(head -c 300 "$T/$1.err" | tr '\n' ' ')"
    [ -z "$d" ] || printf ': %s' "$d"
}

# Every listed question, one JSON object per line: identity, id, raiser,
# holder. `kind` and `to` are empty when the listing doesn't give them. A
# session read that fails refuses before anything is carried.
begin all
printf '%s\n' "$@" >"$T/sessions" || unwritten sessions
for s in "$@"; do
    if ! ask "$T/open.json" "$T/open.err" decisions open --at "$s"; then
        refused "koto decisions open --at $s ${ASK_WHY:-failed}$(said open); nothing was carried"
    fi
    jq -e '.questions | arrays' "$T/open.json" >/dev/null 2>"$T/jq.err" \
        || refused "koto decisions open --at $s printed no question list"
    rows=$(jq -c '.questions[] | . as $q | ((.addressee | objects) // {}) as $a
        | (($a.kind | strings) // "") as $kind
        | ((if $kind == "person" then $a.handle elif $kind == "session" or $kind == "anchor" then $a.name
            else $a.name // $a.handle end | strings) // "") as $to
        | {identity: $q.identity, id: $q.id, raiser: $q.session, kind: $kind, to: $to, addressee: "\($kind):\($to)"}' "$T/open.json" 2>"$T/jq.err") \
        || refused "koto decisions open --at $s printed no question list"
    [ -z "$rows" ] || keep all "$rows"
done
# One line per question, with every holder the listings gave it: two mean it
# moved between the reads, which the loop that sorts the questions refuses.
jq -sc 'group_by(.identity)[] | (map(.addressee) | unique) as $a | .[0] + {holders: $a}' "$T/all" >"$T/questions" \
    || refused "can't write its list questions, or can't read the listings it comes from; nothing was carried"

# The dispatcher's kind, from the unit sessions' own origin: an anchor only
# when one of them names it as its anchor dispatcher. A read that fails says
# nothing, and the carry goes to session:<dispatcher>; koto refuses that if
# it is wrong, and the refusal stops the script. One killed, or not answered
# in the time for all reads, refuses here.
DKIND=session
for s in "$@"; do
    if ask "$T/origin.json" "$T/origin.err" session origin -- "$s" \
        && jq -e --arg d "$TO" '.origin.dispatcher == $d and .origin.dispatcher_kind == "anchor"' "$T/origin.json" >/dev/null 2>>"$T/jq.err"; then
        DKIND=anchor
        break
    fi
    [ -z "$ASK_WHY" ] || refused "koto session origin $s $ASK_WHY, so this can't tell whether $TO is an anchor; nothing was carried"
done
DEST="$DKIND:$TO"

# stays_listed <handle> <identity>: whether the question is on the person's
# list, the read they answer from. 1 with the reason in WHY when it isn't, or
# when the list can't be read whole.
stays_listed() {
    local read="koto decisions open --person=$1"
    if ! ask "$T/person.json" "$T/person.err" decisions open --person="$1" \
        || ! jq -e '(.questions | type) == "array" and ((.unread // []) | length) == 0' "$T/person.json" >/dev/null 2>>"$T/jq.err"; then
        WHY="$read ${ASK_WHY:-failed or gave a partial list}, so this can't tell whether that person could still answer it"
        return 1
    fi
    jq -e --arg q "$2" 'any(.questions[]; .identity == $q)' "$T/person.json" >/dev/null 2>>"$T/jq.err" && return 0
    WHY="it isn't on that person's list ($read), so they couldn't answer it after the teardown"
    return 1
}

# at_dispatcher <identity>: whether koto lists the question at the dispatcher.
# 1 when it doesn't; 2 with the reason in WHY when the list can't be read
# whole.
at_dispatcher() {
    if ! ask "$T/at.json" "$T/at.err" decisions open --at "$TO" \
        || ! jq -e '(.questions | type) == "array" and ((.unread // []) | length) == 0' "$T/at.json" >/dev/null 2>>"$T/jq.err"; then
        WHY="koto decisions open --at $TO ${ASK_WHY:-failed or gave a partial list}, so this can't tell whether the answer would show there"
        return 2
    fi
    jq -e --arg q "$1" 'any(.questions[]; .identity == $q)' "$T/at.json" >/dev/null 2>>"$T/jq.err"
}

# to_link <session> <identity>: the run to link so that koto lists the
# session's question at the dispatcher, in RUN. 1 with the reason in WHY when
# no link can do that.
# RUN is set to that run and TOP to what stands above it: `none`, or
# `run <dispatcher>` when it is linked there already.
to_link() {
    local up seen=" "
    RUN=$1 TOP=""
    while :; do
        if ! ask "$T/origin.json" "$T/origin.err" session origin -- "$RUN" \
            || ! up=$(jq -er 'if (.origin | type) != "object" then empty
                elif .via == .session then "anchor"
                elif .origin.dispatcher_kind == "workflow" then "run \(.origin.dispatcher)"
                else "none" end' "$T/origin.json" 2>>"$T/jq.err"); then
            WHY="koto session origin $RUN ${ASK_WHY:-failed}, so this can't tell which run to link to $TO"
            return 1
        fi
        case "$up" in
            anchor) WHY="it was asked in the anchor $RUN"; break ;;
            none|"run $TO") TOP=$up; return 0 ;;
        esac
        up=${up#run }
        case "$seen" in *" $up "*) WHY="the runs above $1 name each other as dispatcher"; break ;; esac
        if ! grep -qxF -- "$up" "$T/sessions"; then
            WHY="its run $RUN belongs to another run, $up"
            break
        fi
        seen="$seen$RUN "
        RUN=$up
    done
    WHY="koto doesn't list it at $TO, and no link can change that, since $WHY; wait for their answer, read it with koto decisions history $2, act on it, then run the teardown again"
    return 1
}

# read_history <identity>: the question's history into $T/history.json, and
# the sessions it was raised, passed up or carried in added to $T/involved. 1
# with the reason in WHY when it can't be read, when the sessions can't be
# added (it runs after a carry too, so it doesn't refuse by itself), or when
# koto says it couldn't read an entry: with a pass-up unread koto shows the
# question at its first holder. koto names such an entry in the history of
# every question of its raiser, with the session that holds it.
read_history() {
    local bad
    if ! ask "$T/history.json" "$T/history.err" decisions history "$1" \
        || ! jq -e '(.entries | type) == "array"' "$T/history.json" >/dev/null 2>>"$T/jq.err"; then
        WHY="koto decisions history $1 ${ASK_WHY:-failed}, so this can't tell who it waits on now"
        return 1
    fi
    if ! jq -r '.entries[] | select(.entry == "raise" or .entry == "pass-up" or .entry == "carried") | .session | strings' \
        "$T/history.json" >>"$T/involved" 2>>"$T/jq.err"; then
        WHY="this can't write its list involved, or can't read koto decisions history $1, so it can't tell which sessions the question passed through"
        return 1
    fi
    if bad=$(jq -r '[.entries[] | select(.entry == "unreadable") | "\(.session // "a session it does not name")/\(.id // "no id")"]
            | unique | .[:5] | join(", ")' "$T/history.json" 2>>"$T/jq.err"); then
        [ -n "$bad" ] || return 0
    else
        bad="an entry this can't read either"
    fi
    WHY="koto can't read an entry about it, or about another question of the same raiser ($(printf '%s' "$bad" | tr -d '\000-\037\177' | cut -c1-500); koto decisions history $1), so this can't tell who it waits on now"
    return 1
}

# taken_from: the person (`person:<handle>`) a carry in history took the
# question from, or nothing. Only a pass-up to a person after that carry gives
# it back: a later carry, such as the one that moves a replaced coordinator's
# questions to its next run, doesn't. The carry's own `from` says who held it
# when koto read the holder. A question passed up between that read and the
# carry's write leaves `from` at the session before, and only the entries
# before the carry lead to the person, so the holder they give is read as
# well. Fails when the entries can't be read.
taken_from() {
    jq -r 'def holder: "\(.kind):\(.name // .handle)";
        def person: if type == "string" and startswith("person:") then . else null end;
        reduce (.entries[] | select(.counted != false)) as $e ({};
            if $e.entry == "raise" or $e.entry == "pass-up"
            then ($e.recipient | holder) as $to | {to: $to, from: (if ($to | person) then null else .from end)}
            elif $e.entry == "carried" then {to: $e.to, from: (($e.from | person) // (.to | person) // .from)}
            else . end)
        | .from // empty' "$T/history.json" 2>>"$T/jq.err"
}

# listed_whole <session>: refuses unless koto's listing of the session's
# decisions leaves nothing unread and names a recipient for each question and
# pass-up. The limit is below koto's own 120 seconds, so exit 4 is a koto with
# a shorter one.
listed_whole() {
    local rc why="" read="koto decisions list $1 --format v1"
    not_name "$1" && refused "koto names a session this can't list, '$1'; nothing was carried"
    ask "$T/list.json" "$T/list.err" decisions list "$1" --format v1
    rc=$?
    begin list.said
    # With the first hint koto has read every session in place of the index,
    # with the second every prefix of the bucket.
    awk "/^koto: this bucket's index of aimed records isn't marked complete/ { next }
        /^hint: cloud sync: looking this session up listed every workspace prefix/ { next }
        NF" "$T/list.err" >"$T/list.said" 2>>"$T/jq.err" || unwritten list.said
    case "$rc" in
        0) ;;
        4) why="ran into koto's own time limit" ;;
        2)
            # dc_with_deadline's own 2, when it can't make its file, has no answer.
            if [ ! -s "$T/list.json" ]; then why="printed nothing, or could not be given a time limit"
            elif jq -e '.field == "format"' "$T/list.json" >/dev/null 2>>"$T/jq.err"; then why="isn't a command this koto knows"
            else why="failed"; fi ;;
        *) why=${ASK_WHY:-failed} ;;
    esac
    if [ -n "$why" ]; then
        why="$why (exit $rc$(jq -r '(.error | strings) // .error.message // .error.code // empty | ": \(.)"' "$T/list.json" 2>>"$T/jq.err"))"
    elif [ -s "$T/list.said" ]; then
        why="says something may be left out"
    elif ! jq -es 'length == 1 and (.[0] | type == "object" and .v == 1 and (.decisions | type) == "array" and all(.decisions[]; type == "object"))' \
        "$T/list.json" >/dev/null 2>>"$T/jq.err"; then
        why="printed no list of decisions"
    fi
    if [ -n "$why" ]; then
        [ ! -s "$T/list.said" ] || why="$why: $(head -c 300 "$T/list.said" | tr '\n' ' ')"
        refused "$read $why, so this can't tell whether a question is missing from koto's lists; nothing was carried"
    fi
    # Both name up to five decisions, after their number and a tab.
    why=$(jq -r '[.decisions[] | select(.reason != "replaced" and (.status == "unreadable" or (.decision | type) != "object"))
            | "\(.id // "no id"): \(.detail // .reason // "no reason given")"]
        | select(length > 0) | "\(length)\t\(.[:5] | join("; "))"' "$T/list.json" 2>>"$T/jq.err") \
        || refused "$read printed a list this can't read; nothing was carried"
    [ -z "$why" ] || refused "koto can't read ${why%%"$TAB"*} decision(s) of $1 ($(printf '%s' "${why#*"$TAB"}" | tr -d '\000-\037\177' | cut -c1-500)), so a question may be missing from its lists; nothing was carried"
    why=$(jq -r '[.decisions[] | select(.decision.kind == "escalate" or .decision.kind == "readdress")
            | select((.decision.subject.recipient | strings) // "" | test("^([[:space:]]*|(session|anchor|person):)$")) | .id]
        | select(length > 0) | "\(length)\t\(.[:5] | join(", "))"' "$T/list.json" 2>>"$T/jq.err") \
        || refused "$read printed a list this can't read; nothing was carried"
    [ -z "$why" ] || refused "koto has ${why%%"$TAB"*} question(s) or pass-up(s) of $1 (${why#*"$TAB"}) with no recipient, so they wait on nobody and are on no list; nothing was carried"
}

# link_run <session>: records $TO as its dispatcher. On 1, WHY says why koto
# didn't. It and carry are the only writes, and end the limit for all reads.
link_run() {
    READS_FROM=""
    "$KOTO" session link "$1" --dispatched-by "$TO" >"$T/link.out" 2>"$T/link.err" && return 0
    WHY="koto session link $1 --dispatched-by $TO failed: $(jq -r '(.error | strings) // .error.message // empty' "$T/link.out" 2>>"$T/jq.err")$(head -c 300 "$T/link.err" | tr '\n' ' ')"
    return 1
}

# carry <raiser> <decision id>: one carry to $DEST, counted (0) or not.
carry() {
    READS_FROM=""
    "$KOTO" decisions carry --in "$TO" --to "$DEST" --reason "$REASON" --by=session -- "$1" "$2" \
        >"$T/c.out" 2>"$T/c.err" && jq -e '.counts == true' "$T/c.out" >/dev/null 2>>"$T/jq.err"
}

# link_for_carry <raiser> <identity>: after a carry koto refused because $TO
# is outside the raiser's tree, links the unit's run nothing dispatched. 1
# when that wasn't the reason, or no link can help; LINK_WHY says why a link
# that was tried failed.
link_for_carry() {
    LINK_WHY=""
    [ "$(jq -r '.code // .error.code // empty' "$T/c.out" 2>>"$T/jq.err")" = recipient_outside_tree ] || return 1
    grep -qxF -- "$1" "$T/sessions" || return 1
    to_link "$1" "$2" && [ "$TOP" = none ] || return 1
    link_run "$RUN" && return 0
    LINK_WHY="; $WHY"
    return 1
}

# The questions a person has answered and no run has used, to $T/answered.
begin raised
for s in "$@"; do
    if ! ask "$T/raised.json" "$T/raised.err" decisions raised "$s" || ! jq -e '.needs | arrays' "$T/raised.json" >/dev/null 2>>"$T/jq.err"; then
        refused "koto decisions raised $s ${ASK_WHY:-failed}$(said raised); nothing was carried"
    fi
    rows=$(jq -r '.needs[] | select(.state == "settled" and .decider.kind == "person")
        | "\(.identity) person:\(.decider.handle.value // "unknown")"' "$T/raised.json" 2>>"$T/jq.err") \
        || refused "koto decisions raised $s printed no list of questions"
    [ -z "$rows" ] || keep raised "$rows"
done
sort -u "$T/raised" >"$T/raised.once" || unwritten raised.once
cat "$T/sessions" >"$T/involved" || unwritten involved
begin answered
while read -r id who; do
    read_history "$id" || refused "$WHY; nothing was carried"
    jq -e 'any(.entries[]; .entry == "citing")' "$T/history.json" >/dev/null || keep answered "$id $who"
done <"$T/raised.once"

# First the questions that stop the script: any one refuses before a carry is
# written. The rest go to $T/todo, and the runs to link, each with its
# question, to $T/links.
begin todo links
NOT_OURS=""
UNCLEAR=""
while IFS= read -r q; do
    [ -n "$q" ] || continue
    id=$(printf '%s' "$q" | jq -r .identity)
    raiser=$(printf '%s' "$q" | jq -r .raiser)
    addr=$(printf '%s' "$q" | jq -r .addressee)
    kind=$(printf '%s' "$q" | jq -r .kind)
    to=$(printf '%s' "$q" | jq -r .to)
    if [ "$(printf '%s' "$q" | jq '.holders | length')" != 1 ]; then
        say "left $id waiting on $(printf '%s' "$q" | jq -r '.holders | join(" or ")'): koto's listings disagree, so it moved while this pass read them"
        UNCLEAR="$UNCLEAR $id"
        continue
    fi
    if [ -z "$kind" ] || [ -z "$to" ]; then
        say "left $id waiting on an addressee that can't be read: koto's listing gives no kind or no name for it"
        UNCLEAR="$UNCLEAR $id"
        continue
    fi
    case "$kind" in
        session|anchor|person) ;;
        *)
            say "left $id waiting on $addr: this script doesn't know the kind '$kind', so it can't tell whether to carry it"
            UNCLEAR="$UNCLEAR $id"
            continue ;;
    esac
    if [ "$NO_PERSON" = 1 ] && [ "$kind" = person ] && grep -qxF -- "$raiser" "$T/sessions"; then
        say "left $id waiting on $addr: only they can answer it, and the answer would go to $raiser, which has stopped"
        UNCLEAR="$UNCLEAR $id"
        continue
    fi
    if [ "$kind" = person ] && grep -qxF -- "$raiser" "$T/sessions" && ! stays_listed "$to" "$id"; then
        say "left $id waiting on $addr: $WHY"
        UNCLEAR="$UNCLEAR $id"
        continue
    fi
    if [ "$kind" = person ] && grep -qxF -- "$raiser" "$T/sessions"; then
        RUN=""
        at_dispatcher "$id"
        rc=$?
        [ "$rc" != 1 ] || { to_link "$raiser" "$id"; rc=$?; }
        # Read for the sessions the question passed through, which are listed
        # below, and to refuse on an entry koto can't read.
        [ "$rc" != 0 ] || read_history "$id" || rc=1
        if [ "$rc" != 0 ]; then
            say "left $id waiting on $addr: $WHY"
            UNCLEAR="$UNCLEAR $id"
            continue
        fi
        [ -z "$RUN" ] || keep links "$RUN $id"
    fi
    if [ "$kind" != person ] && { [ "$addr" = "$DEST" ] || grep -qxF -- "$raiser" "$T/sessions" || grep -qxF -- "$to" "$T/sessions"; }; then
        from=unread
        if ! read_history "$id"; then
            :
        elif ! from=$(taken_from); then
            from=unread
            WHY="koto's history of it can't be read, so this can't tell whether a person held it"
        elif [ -n "$from" ]; then
            WHY="pass it back up to them, then run the teardown again"
            # koto takes a pass-up only from the raiser or the holder.
            [ "$addr" = "$DEST" ] || WHY="carry it to $DEST with koto decisions carry, $WHY"
            WHY="a carry took it from $from; $WHY"
        fi
        if [ -n "$from" ]; then
            say "left $id waiting on $addr: $WHY"
            UNCLEAR="$UNCLEAR $id"
            continue
        fi
    fi
    if grep -qxF -- "$raiser" "$T/sessions" \
        || { { [ "$kind" = session ] || [ "$kind" = anchor ]; } && grep -qxF -- "$to" "$T/sessions"; }; then
        keep todo "$q"
        keep involved "$raiser"
        continue
    fi
    say "left $id waiting on $addr: raised by $raiser, outside the unit, and waiting outside it, so it isn't the unit's to carry"
    NOT_OURS="$NOT_OURS $id"
done <"$T/questions"
# open_lines: what --check says of the questions nothing stands against.
open_lines() {
    local rows
    while read -r id who; do
        say "answered $id by $who: no run has used the answer"
    done <"$T/answered"
    rows=$(jq -r '"open \(.identity) waiting on \(.addressee)"' "$T/todo" 2>>"$T/jq.err") || refused "can't read its list todo; nothing was carried"
    [ -z "$rows" ] || say "$rows"
}
if [ "$CHECK" = 1 ] && [ -n "$UNCLEAR$NOT_OURS" ]; then open_lines; fi
[ -z "$UNCLEAR" ] || refused "$(echo "$UNCLEAR$NOT_OURS" | wc -w | tr -d ' ') open question(s) can't be carried or safely left, nothing was carried:$UNCLEAR$NOT_OURS"
[ -z "$NOT_OURS" ] || refused "$(echo "$NOT_OURS" | wc -w | tr -d ' ') open question(s) aren't the unit's, nothing was carried:$NOT_OURS"

# What koto left out of the lists above, before the first write.
sort -u "$T/involved" >"$T/involved.once" || unwritten involved.once
while IFS= read -r s; do
    listed_whole "$s"
done <"$T/involved.once"

if [ "$CHECK" = 1 ]; then
    open_lines
    N=$(jq -s --arg d "$DEST" '[.[] | select(.kind != "person" and .addressee != $d)] | length' "$T/todo" 2>>"$T/jq.err") || refused "can't read its list todo; nothing was carried"
    say "$PROG: check $N to carry"
    exit 0
fi

# The links, before any carry, since one that fails refuses.
awk '!seen[$1]++ { print $1 }' "$T/links" >"$T/runs" || unwritten runs
while IFS= read -r RUN; do
    link_run "$RUN" \
        || refused "$WHY, so an answer to $(awk -v r="$RUN" '$1 == r { printf "%s%s", (n++ ? ", " : ""), $2 }' "$T/links") wouldn't show at $TO; nothing was carried"
done <"$T/runs"
while read -r RUN id; do
    at_dispatcher "$id"
    case $? in
        0) ;;
        1) refused "koto still doesn't list it at $TO after koto session link $RUN --dispatched-by $TO: $id; nothing was carried" ;;
        *) refused "$WHY: $id; nothing was carried" ;;
    esac
done <"$T/links"

while read -r id who; do
    say "answered $id by $who: no run has used the answer"
done <"$T/answered"

N=0
TAKEN=""
CARRIED=""
FAILED=""
while IFS= read -r q; do
    [ -n "$q" ] || continue
    id=$(printf '%s' "$q" | jq -r .identity)
    did=$(printf '%s' "$q" | jq -r .id)
    raiser=$(printf '%s' "$q" | jq -r .raiser)
    addr=$(printf '%s' "$q" | jq -r .addressee)
    if [ "$(printf '%s' "$q" | jq -r .kind)" = person ]; then
        say "left $id waiting on $addr: it stays there, for that person to answer, so it isn't carried"
        continue
    fi
    if [ -n "$FAILED" ]; then
        if [ -n "$TAKEN" ]; then why="this stopped at $FAILED"; else why="the carry of $FAILED failed"; fi
        say "left $id waiting on $addr: not tried, since $why"
        continue
    fi
    # Who it waits on now, right before the write or before calling it the
    # dispatcher's.
    now=""
    if read_history "$id"; then
        now=$(jq -r 'if .open then .addressee | "\(.kind):\(.name // .handle)" else "nobody" end' "$T/history.json" 2>>"$T/jq.err")
        WHY="it waited on $addr when this pass read it, so it moved meanwhile and isn't carried"
    fi
    if [ "$now" != "$addr" ]; then
        say "left $id waiting on ${now:-$addr}: $WHY"
        FAILED=$id
        continue
    fi
    if [ "$addr" = "$DEST" ]; then
        say "left $id waiting on $addr: it already waits on the dispatcher, so it needs no carry"
        continue
    fi
    LINK_WHY=""
    if carry "$raiser" "$did" || { link_for_carry "$raiser" "$id" && carry "$raiser" "$did"; }; then
        say "carried $id to $DEST"
        N=$((N + 1))
        CARRIED="$CARRIED $id"
        if ! read_history "$id"; then
            TAKEN="$id was carried to $DEST, and koto's history of it can't be read afterwards, so this can't tell whether a person held it: $WHY"
        elif ! from=$(taken_from); then
            TAKEN="$id was carried to $DEST, and koto's history of it can't be read afterwards, so this can't tell whether a person held it"
        elif [ -n "$from" ]; then
            TAKEN="$id waited on $from when it was carried to $DEST, passed up to them just before; pass it back up to them"
        fi
        [ -z "$TAKEN" ] || FAILED=$id
        continue
    fi
    if jq -e '.counts == false' "$T/c.out" >/dev/null 2>>"$T/jq.err"; then
        why="koto stored the carry in $TO without counting it ($(jq -r '.anomaly.reason // "no reason given"' "$T/c.out")), so it still waits on $addr"
    else
        why="koto refused the carry to $DEST: $(jq -r '[.code // .error.code // empty, (.error | strings) // .error.message // empty] | map(select(. != "")) | join(": ")' "$T/c.out" 2>>"$T/jq.err")$(head -c 300 "$T/c.err" | tr '\n' ' ')$LINK_WHY"
    fi
    say "left $id waiting on $addr: $why"
    FAILED=$id
done <"$T/todo"

[ -z "$TAKEN" ] || refused "$TAKEN; carried:$CARRIED"
[ -z "$FAILED" ] || refused "could not carry $FAILED to $DEST; carried before it:${CARRIED:- none}"
say "$PROG: done $N carried"
exit 0
