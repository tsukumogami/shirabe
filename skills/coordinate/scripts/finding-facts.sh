#!/usr/bin/env bash
# finding-facts.sh -- the check action of state finding_facts: which step a
# misbehavior finding owes, read from its GitHub issue through
# scripts/misbehavior.sh (docs/designs/DESIGN-shirabe-finding-source-fix.md,
# the coordinate template). Read-only: it writes no issue and no record, only
# its own detail key and its sealed verdict.
#
# Usage: finding-facts.sh --session S [--no-seal]
#
# Reads the context keys the misbehavior edge out of `wait` writes, never an
# argument: `finding` (the issue number, empty for a new observation),
# `finding_input` (the one tagged entry the tick handed over), `finding_topic`
# (the misbehaving worker's topic, empty when the subject is this
# coordinator) and `finding_ref` (the 16-hex ref of the misbehaving session's
# name). A key that isn't there reads as empty. The host repository is the
# run's HOST_REPO (coord-log.sh vars). finding_input is one of:
#   observed <text>             an observation of a session's behavior
#   === SOURCE ACCOUNT === ...  the block `misbehavior.sh answer` printed
#   fix <owner/repo>#<n>        a pull request that fixes the finding's source
#   answer <decision id>        a person answered the finding's question
# Anything else matches no row: it is named on stderr and in the detail key
# (`unmatched`) so the sender can resend it, and the verdict is read as if
# no input had come.
#
# The verdict is the first that holds, in the design's order:
#   unreadable    misbehavior.sh read --finding exited 2 (GitHub down or
#                 rate-limited, a short page); any input is named as above
#   refused       no finding named and no observation; a `finding` that isn't
#                 a number; an issue GitHub doesn't have; one whose body isn't
#                 a misbehavior/1 record (edited, foreign, unparsed); or a
#                 block for another finding
#   finding-new   an observation: a new one with `finding` empty, or a
#                 recurrence of the issue `finding` names. An observation this
#                 run already filed (a finding_open `filed` after a misbehavior
#                 tick with the same text, unit and no finding) is not filed
#                 again: the issue it filed is read instead
#   account-in    a block for this finding whose digest isn't in its accounts;
#                 misbehavior.sh check runs on it, against the to_ref of the
#                 ask whose digest the account names, else finding_ref, else
#                 the subject's ref, and its mark goes in the detail key
#   fix-in        a traced or fix-named finding, and a fix pull request not
#                 yet recorded against any of its sources
#   and then the step the issue alone owes (read --finding's `owed`):
#   closable, stopgap-live, ask-expired, ask-owed, judge-owed, person-owed,
#   ask-pending, fix-pending or settled.
#
# Detail key coord/finding.json: {verdict, number, repo, id, state, status,
# owed, person_answer, judged, stopgaps, product_check, input: {kind, text}, mark,
# unmatched, topic, ref, subject_opens, levels, next_level, why}: `ref` is
# finding_ref, or the subject's ref when that is empty (finding_ask's
# --to-ref at level 0; a step up the told-by chain goes to the brief's
# author instead), `levels` the told-by levels asked since the latest reopen and
# `next_level` the one an ask-owed step asks. The write states' directives
# read it. Token: `<verdict> <number>`, or `finding-new` and
# `refused` alone when no issue is named; sealed to the latest entry into
# finding_facts (captured as FINDING_FACTS). --no-seal (tests) prints the bare
# token and writes no key.
#
# Exit codes: 0 a token printed; 2 a read failed before any verdict (the
# session's keys or log), which the next tick may get past; 64 usage.
set -uo pipefail

PROG=finding-facts
HERE=$(cd "$(dirname "$0")" && pwd)
MB="$HERE/../../../scripts/misbehavior.sh"
MB_LIB="$HERE/../../../scripts/lib"
usage() { sed -n '/^# Usage:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
SESSION= NO_SEAL=0 SCOPE= NAME= REPO=
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --no-seal) NO_SEAL=1; shift ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
. "$HERE/state-common.sh"

T=$(mktemp -d "${TMPDIR:-/tmp}/finding-facts.XXXXXX") || lib_die2 "no temporary directory"
trap 'rm -rf "$T"' EXIT

# key <name>: the context key's text, empty when the key isn't there (exit 1
# from `context exists`). Any other failure exits 2 from the substitution,
# named on stderr, and the caller stops on it.
key() {
    local rc=0
    "$KOTO" context exists "$SESSION" "$1" </dev/null >/dev/null 2>"$T/koto.err" || rc=$?
    case $rc in
        0) ;;
        1) return 0 ;;
        *) lib_die2 "cannot tell whether context key $1 is there (koto exit $rc): $(lib_scrub <"$T/koto.err")" ;;
    esac
    "$KOTO" context get "$SESSION" "$1" </dev/null 2>"$T/koto.err" || lib_die2 "cannot read context key $1: $(lib_scrub <"$T/koto.err")"
}
FINDING=$(key finding) || exit 2
INPUT=$(key finding_input) || exit 2
TOPIC=$(key finding_topic) || exit 2
FREF=$(key finding_ref) || exit 2
lib_facts

# The input's tag.
KIND=none TEXT= FIX_REPO= FIX_PR= UNMATCHED=
INPUT_TRIM=$(printf '%s' "$INPUT" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
if [ -z "$INPUT_TRIM" ]; then
    KIND=none
elif grep -q '^=== SOURCE ACCOUNT ===\r\{0,1\}$' <<<"$INPUT"; then
    KIND=block TEXT=$INPUT
    printf '%s\n' "$INPUT" >"$T/block"
elif [[ $INPUT_TRIM =~ ^observed[[:space:]]+(.+)$ ]]; then
    KIND=observed TEXT=${BASH_REMATCH[1]}
elif [[ $INPUT_TRIM =~ ^fix[[:space:]]+([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#([1-9][0-9]*)$ ]]; then
    KIND=fix TEXT=$INPUT_TRIM FIX_REPO=${BASH_REMATCH[1]} FIX_PR=${BASH_REMATCH[2]}
elif [[ $INPUT_TRIM =~ ^answer[[:space:]]+(([A-Za-z0-9._-]+/)?[0-9]{12})$ ]]; then
    KIND=answer TEXT=${BASH_REMATCH[1]}
else
    KIND=unmatched TEXT=$INPUT_TRIM UNMATCHED=$INPUT_TRIM
fi
[[ $FREF =~ ^[0-9a-f]{16}$ ]] || FREF=

VERDICT= WHY= MARK=
# emit: the detail key, then the sealed token.
emit() {
    local num=${FINDING:-} token
    token=$VERDICT
    [ -z "$num" ] || token="$VERDICT $num"
    [ -s "$T/read.json" ] || echo null >"$T/read.json"
    if [ -n "$UNMATCHED" ]; then
        echo "$PROG: the input matched no row and was not acted on; resend it if it still holds: ${UNMATCHED:0:300}" >&2
    fi
    if [ "$NO_SEAL" = 1 ]; then
        printf '%s\n' "$token"
        exit 0
    fi
    jq -n --slurpfile r "$T/read.json" -L "$MB_LIB" \
        --arg v "$VERDICT" --arg n "$num" --arg repo "$REPO" --arg kind "$KIND" --arg text "${TEXT:0:2000}" \
        --arg mark "$MARK" --arg un "${UNMATCHED:0:2000}" --arg topic "$TOPIC" --arg fref "$FREF" --arg why "$WHY" '
        include "misbehavior";
        ($r[0]) as $rd
        | ($rd.finding // null) as $f
        | (if $f == null then null else ($f | mb_current) end) as $cur
        | ([($cur // {}).asks // [] | .[] | select(.to != "person") | (.level // 0)] | unique) as $levels
        | {verdict: $v, number: (if $n == "" then null else ($n | tonumber) end), repo: $repo,
           id: ($f.id // null), state: ($rd.state // null), status: ($rd.status // null),
           owed: ($rd.owed // null), person_answer: ($rd.person_answer // null),
           judged: ($rd.judged // null),
           stopgaps: ($rd.stopgaps // null), product_check: ($rd.product_check // null),
           input: {kind: $kind, text: (if $text == "" then null else $text end)},
           mark: (if $mark == "" then null else $mark end),
           unmatched: (if $un == "" then null else $un end),
           topic: (if $topic == "" then null else $topic end),
           ref: (if $fref == "" then ($f.subject.ref // null) else $fref end),
           subject_opens: ($topic == ""),
           levels: $levels,
           next_level: (if ($levels | length) == 0 then 0 else ($levels | max) + 1 end),
           why: (if $why == "" then null else $why end)}' >"$T/detail" || lib_die2 "cannot build the detail key"
    lib_emit finding_facts "$token" coord/finding.json "$T/detail"
}
refuse() { VERDICT=refused WHY=$1; echo "$PROG: refused: $1" >&2; emit; }

# A finding number, when one is named.
if [ -n "$FINDING" ] && ! [[ $FINDING =~ ^[1-9][0-9]*$ ]]; then
    BAD=$FINDING FINDING=
    refuse "the finding field [${BAD:0:40}] is not an issue number"
fi

# already_filed: the issue this run filed for the same observation, from the
# session log: each finding_open `filed`, newest first, and the misbehavior
# tick at wait just before it. Prints the number, or nothing; returns 2 when
# the log can't be read. Run in a subshell, so it never exits for the script.
already_filed() {
    local before= ev q n w
    while :; do
        if [ -n "$before" ]; then
            ev=$(bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state finding_open --where opened=filed --before "$before")
        else
            ev=$(bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state finding_open --where opened=filed)
        fi
        case $? in 0) ;; 1) return 0 ;; *) return 2 ;; esac
        q=$(printf '%s' "$ev" | jq -r '.seq')
        n=$(printf '%s' "$ev" | jq -r '.fields.finding // "" | tostring')
        w=$(bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state wait --where event=misbehavior --before "$q")
        case $? in 0|1) ;; *) return 2 ;; esac
        if [ -n "$w" ] && [[ $n =~ ^[1-9][0-9]*$ ]] \
            && printf '%s' "$w" | jq -e --arg r "$INPUT" --arg u "$TOPIC" \
                '(.fields.report // "") == $r and ((.fields.unit // "") | tostring) == $u
                 and ((.fields.finding // "") | tostring) == ""' >/dev/null; then
            printf '%s\n' "$n"
            return 0
        fi
        before=$q
    done
}

if [ -z "$FINDING" ]; then
    if [ "$KIND" != observed ]; then
        if [ "$KIND" = none ]; then refuse "no finding is named and no observation came with the tick"; fi
        refuse "no finding is named, and the input is not an observation ([${KIND}])"
    fi
    DUP=$(already_filed) || lib_die2 "cannot read the session log"
    if [ -z "$DUP" ]; then
        VERDICT=finding-new WHY="a new observation"
        emit
    fi
    FINDING=$DUP
    WHY="this observation was already filed as #$DUP; read instead of filed again"
    KIND=filed
fi

# The issue, its owed step, a person's answer and its stopgaps.
bash "$MB" read --repo "$REPO" --finding "$FINDING" --json --session "$SESSION" </dev/null >"$T/read.json" 2>"$T/read.err"
RC=$?
if [ $RC -ne 0 ]; then
    : >"$T/read.json"
    if [ $RC -eq 2 ] && grep -q "repos/$REPO/issues/$FINDING: not found" "$T/read.err"; then
        refuse "#$FINDING is not an issue in $REPO"
    fi
    VERDICT=unreadable
    WHY="misbehavior.sh read --finding exited $RC: $(lib_scrub <"$T/read.err")"
    echo "$PROG: $WHY" >&2
    if [ "$KIND" != none ] && [ "$KIND" != filed ]; then
        UNMATCHED=${UNMATCHED:-$INPUT_TRIM}
    fi
    emit
fi
STATUS=$(jq -r '.status // ""' "$T/read.json")
[ "$STATUS" = ok ] || refuse "#$FINDING's record is not readable as misbehavior/1 ($STATUS: $(jq -r '.why // ""' "$T/read.json" | head -c 200))"
STATE=$(jq -r '.state // ""' "$T/read.json")

case "$KIND" in
    observed)
        VERDICT=finding-new WHY="a recurrence of #$FINDING"
        emit ;;
    block)
        BF=$(sed -n 's/^finding=\([0-9a-f]\{16\}\)\r\{0,1\}$/\1/p' "$T/block" | head -1)
        BD=$(sed -n 's/^digest=\(sha256:[0-9a-f]\{64\}\)\r\{0,1\}$/\1/p' "$T/block" | head -1)
        ID=$(jq -r '.finding.id // ""' "$T/read.json")
        [ -n "$BF" ] && [ -n "$BD" ] || refuse "the SOURCE ACCOUNT block is malformed"
        [ "$BF" = "$ID" ] || refuse "the block is for finding $BF, not #$FINDING ($ID)"
        if jq -e --arg d "$BD" 'any((.finding.accounts // [])[]; .witness.digest == $d)' "$T/read.json" >/dev/null; then
            WHY="the block's account is already recorded"
        else
            # The ref the account's session must have: the to_ref of the ask
            # the account names, else finding_ref, else the subject's.
            # An account line that isn't JSON names no ask; the check refuses it.
            ASKD=$(sed -n 's/^account=//p' "$T/block" | head -1 \
                | jq -R -r '(fromjson? // {}) | (.ask // "") | if type == "string" then . else "" end')
            CREF=$(jq -r --arg a "$ASKD" '[(.finding.asks // [])[] | select($a != "" and .ask == $a) | .to_ref // empty] | last // ""' "$T/read.json")
            [ -n "$CREF" ] || CREF=$FREF
            [ -n "$CREF" ] || CREF=$(jq -r '.finding.subject.ref // ""' "$T/read.json")
            CHK=$(bash "$MB" check --session "$SESSION" --block "$T/block" --ref "$CREF" </dev/null 2>"$T/check.err")
            MARK=$(sed -n '/^mark=/{s///p;q;}' <<<"$CHK")
            MARK=${MARK:-unchecked the check printed no mark}
            VERDICT=account-in WHY="a SOURCE ACCOUNT block for #$FINDING not yet recorded"
            emit
        fi ;;
    fix)
        if jq -e --arg r "$FIX_REPO" --argjson p "$FIX_PR" \
            'any((.finding.sources // [])[]; any((.fixes // [])[]; .repository == $r and (.pr | tostring) == ($p | tostring)))' \
            "$T/read.json" >/dev/null; then
            WHY="$FIX_REPO#$FIX_PR is already recorded as a fix"
        elif [ "$STATE" = traced ] || [ "$STATE" = fix-named ]; then
            VERDICT=fix-in WHY="$FIX_REPO#$FIX_PR names a fix not yet recorded"
            emit
        else
            UNMATCHED=$INPUT_TRIM
            WHY="a fix arrived for #$FINDING, which is $STATE and names no source to fix"
        fi ;;
esac

VERDICT=$(jq -r '.owed // ""' "$T/read.json")
case "$VERDICT" in
    closable|stopgap-live|ask-expired|ask-owed|judge-owed|person-owed|ask-pending|fix-pending|settled) ;;
    *) lib_die2 "misbehavior.sh read gave no owed step for #$FINDING" ;;
esac
emit
