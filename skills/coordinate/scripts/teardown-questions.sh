#!/usr/bin/env bash
# teardown-questions.sh -- close the open questions a retired unit's koto
# sessions raised, before the unit is torn down.
#
# Usage:
#   teardown-questions.sh --reason <text> <session>...
#
# For each session, one `koto decisions open --at <session>` read lists the
# open questions raised at it, waiting on it or raised below it. Each question
# is taken once, by identity. Its raiser is the listing's `session` field.
#
# A question whose raiser is one of the given sessions is withdrawn in it:
# `shirabe question withdraw <identity> --in <raiser> --reason <text>`. koto
# takes that from any process while the raiser's session exists, a cancelled
# one included, for a question waiting on a person and one waiting on a
# session alike. The withdrawal answers nothing and chooses no option, so
# precedent never counts it; afterwards `shirabe question pending` no longer
# lists the question and koto no longer keeps the session for it.
#
# Any other question is left open and named: one whose raiser isn't among the
# sessions (it waits on one of them from outside the unit), and one koto
# refuses to withdraw, such as a question whose raiser a later session
# replaced (`koto init --replaces`), which fences it. For a question waiting on
# a session, the line names that session's moot close, the only record that
# still closes it once the raiser can't withdraw: `shirabe question settle
# <identity> --in <session> --moot --owner-note "<the person's ruling>"
# --reason <why>`. A question waiting on a person closes only by that person's
# answer, so its line says so.
#
# Output: one line per question, `withdrew <identity> in <raiser>` or `left
# <identity> waiting on <kind>:<name>: <why>`, then the last line
# `teardown-questions: done <n> withdrawn` or `teardown-questions: refused:
# <why>`. A read that fails refuses, naming the session, since an unread
# session may hold a question.
#
# Exit codes: 0 every open question withdrawn (or none open); 1 refused, one
# or more questions left open or a read failed (the withdrawals before it
# stand); 64 usage.
#
# Environment: KOTO and SHIRABE name the tools (tests);
# TEARDOWN_QUESTIONS_READ_SECS bounds each open read (default 60; koto's
# --deadline-secs, so a read past it exits non-zero and refuses).
# bash 3.2.
set -uo pipefail

PROG=teardown-questions
KOTO="${KOTO:-koto}"
SHIRABE="${SHIRABE:-shirabe}"
READ_SECS="${TEARDOWN_QUESTIONS_READ_SECS:-60}"

usage() { echo "usage: $PROG --reason <text> <session>..." >&2; exit 64; }
say() { printf '%s\n' "$*"; }
refused() { say "$PROG: refused: $*"; exit 1; }

REASON=""
while [ $# -gt 0 ]; do
    case "$1" in
        --reason) [ $# -ge 2 ] || usage; REASON=$2; shift 2 ;;
        --) shift; break ;;
        -*) usage ;;
        *) break ;;
    esac
done
[ -n "${REASON// /}" ] || usage
[ $# -gt 0 ] || usage
for s in "$@"; do
    case "$s" in ''|-*|*/*|*[[:space:]]*) echo "$PROG: not a session name: $s" >&2; exit 64 ;; esac
done
command -v jq >/dev/null 2>&1 || refused "jq is not on PATH"

T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-questions.XXXXXX") || refused "mktemp failed"
trap 'rm -rf "${T:?}"' EXIT

# Every listed question, one JSON object per line: identity, raiser,
# addressee. A session read that fails refuses before anything is withdrawn.
: >"$T/all"
printf '%s\n' "$@" >"$T/sessions"
for s in "$@"; do
    if ! "$KOTO" decisions open --at "$s" --deadline-secs "$READ_SECS" >"$T/open.json" 2>"$T/open.err"; then
        refused "koto decisions open --at $s failed: $(jq -r '.error.code // empty' "$T/open.json" 2>/dev/null)$(head -c 300 "$T/open.err" | tr '\n' ' ')"
    fi
    jq -c '.questions[]? | {identity, raiser: .session,
        addressee: (.addressee | "\(.kind):\(.name // .handle)"), kind: .addressee.kind,
        to: (.addressee.name // .addressee.handle)}' "$T/open.json" >>"$T/all" 2>"$T/jq.err" \
        || refused "koto decisions open --at $s printed no question list"
done
jq -sc 'unique_by(.identity)[]' "$T/all" >"$T/questions" || refused "cannot read the listings"

N=0
LEFT=""
while IFS= read -r q; do
    [ -n "$q" ] || continue
    id=$(printf '%s' "$q" | jq -r .identity)
    raiser=$(printf '%s' "$q" | jq -r .raiser)
    addr=$(printf '%s' "$q" | jq -r .addressee)
    kind=$(printf '%s' "$q" | jq -r .kind)
    to=$(printf '%s' "$q" | jq -r .to)
    if grep -qxF -- "$raiser" "$T/sessions"; then
        if "$SHIRABE" question withdraw "$id" --in "$raiser" --reason "$REASON" >"$T/w.out" 2>"$T/w.err"; then
            say "withdrew $id in $raiser"
            N=$((N + 1))
            continue
        fi
        why="withdraw in $raiser refused: $(jq -r '.error.code // empty' "$T/w.out" 2>/dev/null)"
    else
        why="raised by $raiser, outside the unit"
    fi
    if [ "$kind" = person ]; then
        why="$why; only $addr's answer closes it now"
    else
        why="$why; $to can close it as moot on the person's ruling: shirabe question settle $id --in $to --moot --owner-note \"<the person's ruling>\" --reason <why>"
    fi
    say "left $id waiting on $addr: $why"
    LEFT="$LEFT $id"
done <"$T/questions"

[ -z "$LEFT" ] || refused "$(echo "$LEFT" | wc -w | tr -d ' ') open question(s) left:$LEFT"
say "$PROG: done $N withdrawn"
exit 0
