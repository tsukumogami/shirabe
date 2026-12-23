#!/usr/bin/env bash
# teardown-questions.sh -- carry the open questions of a retired unit's koto
# sessions to the session that dispatched the unit, before the unit is torn
# down.
#
# Usage:
#   teardown-questions.sh --to <dispatcher> --reason <text> <session>...
#
# <dispatcher> is the session outside the unit that dispatched it: for the
# coordinator's teardown pass, the coordinator's own session. Each <session>
# is one of the unit's koto sessions.
#
# For each session, one `koto decisions open --at <session>` read lists the
# open questions raised at it, waiting on it or raised below it. Each question
# is taken once, by identity. Its raiser is the listing's `session` field and
# its holder the listing's `addressee`.
#
# A question the unit's sessions raised, or one waiting on one of them, is
# the unit's. "Waiting on one of them" holds for an addressee of kind
# `session` or `anchor`: a question raised below an anchor that is one of
# the unit's sessions waits on `anchor:<name>`, and that anchor is in the
# unit as much as a named session is. Each is carried to the dispatcher with
# one koto write recorded in the dispatcher's session:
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
# The carry answers nothing and chooses no option. Afterwards `shirabe question
# pending` at the dispatcher (or above it) lists the question waiting on the
# dispatcher, still raised by the unit's session, and the dispatcher can
# answer it or settle it there. koto keeps the raiser's session while the
# question is open, since the question lives in it; the teardown pass only
# archives that session, it never removes it from koto's store.
#
# Any other question listed (raised below one of the sessions by a session
# outside the unit, and waiting on a session outside it too) is not the
# unit's to carry. It is left open and named, and the script refuses before
# any carry is written.
#
# A carry koto refuses stops the script there: the question's line names it
# and koto's reason (koto exits 2 and writes nothing for a destination outside
# the raiser's fleet tree, `recipient_outside_tree`), each question not yet
# tried is named as left, and the last line says which were carried before
# it. Those carries stand: the questions wait on the dispatcher, which is
# where they would go anyway.
#
# Output: one line per question, `carried <identity> to <kind>:<dispatcher>`
# or `left <identity> waiting on <kind>:<name>: <why>`, then the last line
# `teardown-questions: done <n> carried` or `teardown-questions: refused:
# <why>`. A read that fails refuses, naming the session, since an unread
# session may hold a question.
#
# Exit codes: 0 every open question of the unit carried or already waiting on
# the dispatcher (or none open); 1 refused: a read failed, a question isn't
# the unit's, or a carry failed (the carries before it stand); 64 usage.
#
# Environment: KOTO names the tool (tests). The open read takes no
# --deadline-secs: koto 0.42.0, the minimum when this was written, didn't
# have it.
# bash 3.2.
set -uo pipefail

PROG=teardown-questions
KOTO="${KOTO:-koto}"

usage() { echo "usage: $PROG --to <dispatcher> --reason <text> <session>..." >&2; exit 64; }
say() { printf '%s\n' "$*"; }
refused() { say "$PROG: refused: $*"; exit 1; }
not_name() { case "$1" in ''|-*|*/*|*[[:space:]]*) return 0 ;; esac; return 1; }

REASON=""
TO=""
while [ $# -gt 0 ]; do
    case "$1" in
        --reason) [ $# -ge 2 ] || usage; REASON=$2; shift 2 ;;
        --to) [ $# -ge 2 ] || usage; TO=$2; shift 2 ;;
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

T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-questions.XXXXXX") || refused "mktemp failed"
trap 'rm -rf "${T:?}"' EXIT

# Every listed question, one JSON object per line: identity, id, raiser,
# holder. A session read that fails refuses before anything is carried.
: >"$T/all"
printf '%s\n' "$@" >"$T/sessions"
for s in "$@"; do
    if ! "$KOTO" decisions open --at "$s" >"$T/open.json" 2>"$T/open.err"; then
        refused "koto decisions open --at $s failed: $(jq -r '.error.code // empty' "$T/open.json" 2>>"$T/jq.err")$(head -c 300 "$T/open.err" | tr '\n' ' ')"
    fi
    jq -e '.questions | arrays' "$T/open.json" >/dev/null 2>"$T/jq.err" \
        || refused "koto decisions open --at $s printed no question list"
    jq -c '.questions[] | {identity, id, raiser: .session,
        addressee: (.addressee | "\(.kind):\(.name // .handle)"), kind: .addressee.kind,
        to: (.addressee.name // .addressee.handle)}' "$T/open.json" >>"$T/all" 2>"$T/jq.err" \
        || refused "koto decisions open --at $s printed no question list"
done
jq -sc 'unique_by(.identity)[]' "$T/all" >"$T/questions" || refused "cannot read the listings"

# The dispatcher's kind, from the unit sessions' own origin: an anchor only
# when one of them names it as its anchor dispatcher. A read that fails says
# nothing, and the carry goes to session:<dispatcher>; koto refuses that if
# it is wrong, and the refusal stops the script.
DKIND=session
for s in "$@"; do
    if "$KOTO" session origin -- "$s" 2>"$T/origin.err" \
        | jq -e --arg d "$TO" '.origin.dispatcher == $d and .origin.dispatcher_kind == "anchor"' >/dev/null 2>>"$T/jq.err"; then
        DKIND=anchor
        break
    fi
done
DEST="$DKIND:$TO"

# First the questions that aren't the unit's: any one refuses before a carry
# is written. The rest go to $T/todo.
: >"$T/todo"
NOT_OURS=""
while IFS= read -r q; do
    [ -n "$q" ] || continue
    id=$(printf '%s' "$q" | jq -r .identity)
    raiser=$(printf '%s' "$q" | jq -r .raiser)
    addr=$(printf '%s' "$q" | jq -r .addressee)
    kind=$(printf '%s' "$q" | jq -r .kind)
    to=$(printf '%s' "$q" | jq -r .to)
    if grep -qxF -- "$raiser" "$T/sessions" \
        || { { [ "$kind" = session ] || [ "$kind" = anchor ]; } && grep -qxF -- "$to" "$T/sessions"; }; then
        printf '%s\n' "$q" >>"$T/todo"
        continue
    fi
    say "left $id waiting on $addr: raised by $raiser, outside the unit, and waiting outside it, so it isn't the unit's to carry"
    NOT_OURS="$NOT_OURS $id"
done <"$T/questions"
[ -z "$NOT_OURS" ] || refused "$(echo "$NOT_OURS" | wc -w | tr -d ' ') open question(s) aren't the unit's, nothing was carried:$NOT_OURS"

N=0
CARRIED=""
FAILED=""
while IFS= read -r q; do
    [ -n "$q" ] || continue
    id=$(printf '%s' "$q" | jq -r .identity)
    did=$(printf '%s' "$q" | jq -r .id)
    raiser=$(printf '%s' "$q" | jq -r .raiser)
    addr=$(printf '%s' "$q" | jq -r .addressee)
    if [ -n "$FAILED" ]; then
        say "left $id waiting on $addr: not tried, since the carry of $FAILED failed"
        continue
    fi
    if [ "$addr" = "$DEST" ]; then
        say "left $id waiting on $addr: it already waits on the dispatcher, so it needs no carry"
        continue
    fi
    if "$KOTO" decisions carry --in "$TO" --to "$DEST" --reason "$REASON" --by=session -- "$raiser" "$did" \
        >"$T/c.out" 2>"$T/c.err" && jq -e '.counts == true' "$T/c.out" >/dev/null 2>>"$T/jq.err"; then
        say "carried $id to $DEST"
        N=$((N + 1))
        CARRIED="$CARRIED $id"
        continue
    fi
    if jq -e '.counts == false' "$T/c.out" >/dev/null 2>>"$T/jq.err"; then
        why="koto stored the carry in $TO without counting it ($(jq -r '.anomaly.reason // "no reason given"' "$T/c.out")), so it still waits on $addr"
    else
        why="koto refused the carry to $DEST: $(jq -r '[.code // .error.code // empty, (.error | strings) // .error.message // empty] | map(select(. != "")) | join(": ")' "$T/c.out" 2>>"$T/jq.err")$(head -c 300 "$T/c.err" | tr '\n' ' ')"
    fi
    say "left $id waiting on $addr: $why"
    FAILED=$id
done <"$T/todo"

[ -z "$FAILED" ] || refused "could not carry $FAILED to $DEST; carried before it:${CARRIED:- none}"
say "$PROG: done $N carried"
exit 0
