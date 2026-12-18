#!/usr/bin/env bash
# take-check.sh -- the manager's take and hand-back of GitHub issues: the
# roadmap's own issue at the run's start, each milestone's issue before its
# worker is dispatched, and the hand-back when the run stops, hands over, or
# drops a milestone (docs/designs/DESIGN-assignment-take-release.md).
#
# The reading is scripts/unit-claim.sh's. This script turns what it prints
# into one sealed verdict token, records each take and hand-back in the
# session key coord/takes.json, and makes no GitHub write: the writes are the
# coordinator's, the one command each directive names, which this script
# stores in coord/take.json (take) or coord/release.json (hand-back).
#
# Usage:
#   take-check.sh roadmap   --session S          take_roadmap's action
#   take-check.sh milestone --session S          take_milestone's gate
#   take-check.sh write     --session S --state take_roadmap_write|take_milestone_write
#                                                the write states' gate
#   take-check.sh release   --session S --state release_roadmap_stopped|release_roadmap_handed_over|release_roadmap_declined|release_milestone
#                                                the release states' action
#
# roadmap and release are check actions: they print the sealed token, which
# the engine captures and coord-verdict.sh routes. milestone and write are
# gates of states that take evidence (take_milestone's `unit`, the write
# states' `write: ran`), so they seal their own token and exit with
# coord-verdict.sh's code for it.
#
# Verdict tokens (<issue> written owner/repo/n, as a koto capture can't hold
# `#`):
#   take-free <issue>        free, or own only through the roadmap: the
#                            assignment is owed (coord/take.json `add`)
#   take-own <issue>|none    the login is already assigned (recorded as
#                            `adopted`), or nothing to take: no roadmap issue,
#                            discipline scope, a unit with no issue, or no
#                            unit in coord/pick.json a take could apply to
#   take-held <issue>        held or contested elsewhere, or a unit this run
#                            saw crowded twice (raced); failure_reason names
#                            the holder and the way forward
#   take-done <issue>        closed, or a merged pull request closes it
#   take-confirmed <issue>   the write's read-back shows the login alone
#   take-crowded <issue>     another account is assigned beside the login
#   take-dropped <issue>     the login is still missing after the write
#   released <issue>|none    the login is gone, or nothing is owed back
#   release-pending <issue>  the login is still assigned; the state holds
#   unknown-topic            take_milestone's unit is not a unit pick listed
#   waiting                  the state holds for its evidence
#
# coord/takes.json is a JSON array of {issue, action, login, time}, action one
# of took, adopted, crowded, released. A release acts only on an issue whose
# latest took, adopted or released entry is took or adopted, so a run that
# never reached a take releases nothing.
#
# Exit codes: 0 a verdict was printed (roadmap, release); the verdict's code
# (milestone, write); 2 a read failed, with next= on stderr; 64 usage.
#
# Test hook: UNIT_CLAIM_BIN names the claim reader (scripts/unit-claim.sh).
set -uo pipefail

PROG=take-check
HERE=$(cd "$(dirname "$0")" && pwd)
UC=${UNIT_CLAIM_BIN:-"$HERE/../../../scripts/unit-claim.sh"}
# NAME, REPO and NO_SEAL look unused here, but state-common.sh's lib_facts
# and lib_emit read them under set -u: they must be set before it is sourced.
SESSION= SCOPE= NAME= REPO= STATE=
NO_SEAL=0
MODE=${1-}
[ $# -gt 0 ] && shift

usage() { sed -n '/^# Usage:/,/^# roadmap and release/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --state) [ $# -ge 2 ] || usage; STATE=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
case "$MODE" in
    roadmap) STATE=take_roadmap ;;
    milestone) STATE=take_milestone ;;
    write) case "$STATE" in take_roadmap_write|take_milestone_write) ;; *) usage ;; esac ;;
    release) case "$STATE" in release_roadmap_stopped|release_roadmap_handed_over|release_roadmap_declined|release_milestone) ;; *) usage ;; esac ;;
    *) usage ;;
esac
. "$HERE/state-common.sh"
lib_facts

T=$(mktemp -d "${TMPDIR:-/tmp}/take-check.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
RE_REF='^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#([1-9][0-9]*)$'

# line <key> <file>: the value of the first <key>= line.
line() { sed -n "s/^$1=//p" "$2" | sed -n 1p; }

# ctx_get <key> <out>: a context key's bytes; returns 1 when the key is absent.
ctx_get() {
    "$KOTO" context exists "$SESSION" "$1" > /dev/null || return 1
    "$KOTO" context get "$SESSION" "$1" > "$2" || lib_die2 "koto context get $1 failed"
}
ctx_put() { "$KOTO" context add "$SESSION" "$1" --from-file "$2" > /dev/null || lib_die2 "koto context add $1 failed"; }

# The roadmap's own issue, its frontmatter `issue:`, which start-check.sh
# stored at start as coord/roadmap_issue; "" when it names none.
roadmap_issue() {
    RMI=
    ctx_get coord/roadmap_issue "$T/rmi" && RMI=$(tr -d '\n\r' < "$T/rmi")
    [ "$RMI" = none ] && RMI=
    [ -z "$RMI" ] || [[ $RMI =~ $RE_REF ]] || lib_die2 "the roadmap's frontmatter issue [$RMI] is not owner/repo#n"
}

takes_load() { ctx_get coord/takes.json "$T/takes.json" || echo '[]' > "$T/takes.json"; }
# takes_add <issue> <action> <login>: append an entry, unless the issue's
# latest entry already records the same action.
takes_add() {
    takes_load
    jq -c --arg i "$1" --arg a "$2" --arg l "$3" --arg t "$(lib_now)" '
        if ([.[] | select(.issue == $i)] | last | .action) == $a then .
        else . + [{issue: $i, action: $a, login: $l, time: $t}] end' "$T/takes.json" > "$T/takes.new" \
        || lib_die2 "coord/takes.json is not a JSON array"
    ctx_put coord/takes.json "$T/takes.new"
}
# owed <issue>: the login this run took or adopted <issue> under, when no
# later entry released it; prints nothing otherwise.
owed() {
    takes_load
    jq -r --arg i "$1" '[.[] | select(.issue == $i and (.action == "took" or .action == "adopted" or .action == "released"))] | last
        | if . != null and .action != "released" then .login else empty end' "$T/takes.json" || lib_die2 "coord/takes.json is not a JSON array"
}

# tok <token>: the token with each issue written owner/repo/n, since koto's
# capture allowlist has no `#`.
tok() { printf '%s' "${1//\#//}"; }
# finish <token>: the action modes print the sealed token; the gate modes seal
# it and exit with coord-verdict.sh's code.
finish() {
    local t sealed
    t=$(tok "$1")
    case "$MODE" in
        roadmap|release) lib_emit "$STATE" "$t" "" "" ;;
    esac
    sealed=$(bash "$HERE/coord-log.sh" seal --session "$SESSION" --state "$STATE" --token "$t") || lib_die2 "cannot seal the verdict"
    bash "$HERE/coord-verdict.sh" --session "$SESSION" --state "$STATE" --capture "$sealed"
    exit $?
}

# claim_read <issue> [<parent>]: unit-claim.sh read into $T/read; on a
# taking verdict, the commands into coord/take.json; finishes on any verdict.
claim_read() {
    local rc ref login holders claim next
    [ -f "$UC" ] || lib_die2 "unit-claim.sh not found at $UC"
    bash "$UC" read --issue "$1" ${2:+--parent "$2"} > "$T/read" 2> "$T/read.err"
    rc=$?
    ref=$(line issue "$T/read"); login=$(line login "$T/read")
    case "$rc" in
        0)
            [[ $login =~ $RE_LOGIN ]] && [[ $ref =~ $RE_REF ]] || lib_die2 "unit-claim.sh read printed no issue or login for $1"
            jq -n --arg i "$ref" --arg l "$login" --arg n "${BASH_REMATCH[2]}" --arg r "${BASH_REMATCH[1]}" --arg s "$STATE" '
                {issue: $i, login: $l, state: $s,
                 add: "gh issue edit \($n) --repo \($r) --add-assignee \($l)",
                 remove: "gh issue edit \($n) --repo \($r) --remove-assignee \($l)"}' > "$T/take.json" || lib_die2 "jq failed"
            ctx_put coord/take.json "$T/take.json"
            if [ "$(line verdict "$T/read")" = take-own ]; then
                takes_add "$ref" adopted "$login"
                finish "take-own $ref"
            fi
            finish "take-free $ref"
            ;;
        10|11|12)
            claim=$(line claim "$T/read"); holders=$(line holders "$T/read"); next=$(line next "$T/read")
            printf '%s: %s is %s%s; next: %s\n' "$STATE" "$ref" "$claim" "${holders:+ by $holders}" "$next" > "$T/reason"
            ctx_put failure_reason "$T/reason"
            [ "$rc" = 12 ] && finish "take-done $ref"
            finish "take-held $ref"
            ;;
        *)
            echo "$PROG: the claim read of $1 failed: $(line reason "$T/read") $(lib_scrub < "$T/read.err" | tr '\n' ' ')" >&2
            echo "next=$(line next "$T/read")" >&2
            exit 2
            ;;
    esac
}

# The latest entry into the state, which bounds the evidence this visit counts.
entry_seq() {
    local e
    e=$(bash "$HERE/coord-log.sh" entry --session "$SESSION" --state "$STATE") || lib_die2 "no entry into $STATE in the session log"
    ENTRY=${e%% *}
}

case "$MODE" in
roadmap)
    roadmap_issue
    [ -n "$RMI" ] || lib_emit take_roadmap "take-own none" "" ""
    claim_read "$RMI"
    ;;

milestone)
    [ "$SCOPE" = roadmap ] || finish "take-own none"
    ctx_get coord/pick.json "$T/pick.json" || finish "take-own none"
    entry_seq
    U=
    if bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state take_milestone --after "$ENTRY" --has unit > "$T/ev"; then
        U=$(jq -r '.fields.unit // "" | tostring' "$T/ev") || lib_die2 "jq failed"
    fi
    if [ -z "$U" ]; then
        # Nothing a take could apply to: no unit pick listed with an issue
        # that reads free or own. Otherwise the state waits for the unit.
        jq -e '[.units[]? | select(.issue != null and (.done | not) and ((.claim // "") | IN("free", "own")))] | length > 0' \
            "$T/pick.json" > /dev/null || finish "take-own none"
        finish waiting
    fi
    jq -c --arg u "$U" '[.units[]? | .unit as $x | select($x == $u or ($u | startswith($x + ": ")))][0] // empty' "$T/pick.json" > "$T/unit" \
        || lib_die2 "jq failed"
    if ! [ -s "$T/unit" ]; then
        printf '%s\n' "take_milestone: [${U:0:80}] is no unit pick listed; submit unit as coord/pick.json names it" >&2
        finish unknown-topic
    fi
    ISSUE=$(jq -r '.issue // ""' "$T/unit")
    [ -n "$ISSUE" ] || finish "take-own none"
    takes_load
    RACED=$(jq --arg i "$ISSUE" '[.[] | select(.issue == $i and .action == "crowded")] | length' "$T/takes.json") || lib_die2 "jq failed"
    if [ "$RACED" -ge 2 ]; then
        printf '%s\n' "take_milestone: $ISSUE was crowded twice this run; next: check its assignees on GitHub, then re-run" > "$T/reason"
        ctx_put failure_reason "$T/reason"
        finish "take-held $ISSUE"
    fi
    roadmap_issue
    claim_read "$ISSUE" "$RMI"
    ;;

write)
    entry_seq
    bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state "$STATE" --after "$ENTRY" --where write=ran > /dev/null \
        || finish waiting
    ctx_get coord/take.json "$T/take.json" || lib_die2 "coord/take.json is missing: the take's read did not run"
    ISSUE=$(jq -r .issue "$T/take.json") LOGIN=$(jq -r .login "$T/take.json") || lib_die2 "coord/take.json is not the take's"
    [ -f "$UC" ] || lib_die2 "unit-claim.sh not found at $UC"
    # The write ran, whatever the read-back says: a release owes it back.
    takes_add "$ISSUE" took "$LOGIN"
    bash "$UC" verify-take --issue "$ISSUE" --login "$LOGIN" > "$T/read" 2> "$T/read.err"
    case $? in
        0) finish "take-confirmed $ISSUE" ;;
        10)
            takes_add "$ISSUE" crowded "$LOGIN"
            printf '%s: %s; next: %s\n' "$STATE" "$(line reason "$T/read")" "$(line next "$T/read")" > "$T/reason"
            ctx_put failure_reason "$T/reason"
            finish "take-crowded $ISSUE"
            ;;
        13)
            printf '%s: %s; next: %s\n' "$STATE" "$(line reason "$T/read")" "$(line next "$T/read")" > "$T/reason"
            ctx_put failure_reason "$T/reason"
            echo "next=$(line next "$T/read")" >&2
            finish "take-dropped $ISSUE"
            ;;
        *)
            echo "$PROG: the read-back of $ISSUE failed: $(line reason "$T/read") $(lib_scrub < "$T/read.err" | tr '\n' ' ')" >&2
            echo "next=$(line next "$T/read")" >&2
            exit 2
            ;;
    esac
    ;;

release)
    if [ "$STATE" = release_milestone ]; then
        # From pick_facts, the issue its release-owed verdict named; from a
        # crowded milestone write, the issue that take read.
        FROM=$(bash "$HERE/coord-log.sh" entry --session "$SESSION" --state release_milestone) || lib_die2 "no entry into release_milestone in the session log"
        FROM=${FROM#* }
        if [ "$FROM" = pick_facts ]; then
            CAP=$(bash "$HERE/coord-log.sh" capture --session "$SESSION" --name PICK --state pick_facts) || lib_die2 "cannot read pick_facts' verdict"
            ISSUE=${CAP#release-owed }; ISSUE=${ISSUE%% *}
            # The verdict writes the issue owner/repo/n (no `#` in a capture).
            [[ $ISSUE =~ ^[^/]+/[^/]+/[0-9]+$ ]] && ISSUE="${ISSUE%/*}#${ISSUE##*/}"
        else
            ctx_get coord/take.json "$T/take.json" || lib_die2 "coord/take.json is missing"
            ISSUE=$(jq -r .issue "$T/take.json") || lib_die2 "coord/take.json is not the take's"
        fi
    else
        roadmap_issue
        ISSUE=$RMI
    fi
    [ -n "$ISSUE" ] || lib_emit "$STATE" "released none" "" ""
    [[ $ISSUE =~ $RE_REF ]] || lib_die2 "the issue to hand back [$ISSUE] is not owner/repo#n"
    LOGIN=$(owed "$ISSUE")
    [ -n "$LOGIN" ] || lib_emit "$STATE" "released none" "" ""
    jq -n --arg i "$ISSUE" --arg l "$LOGIN" --arg n "${BASH_REMATCH[2]}" --arg r "${BASH_REMATCH[1]}" --arg s "$STATE" '
        {issue: $i, login: $l, state: $s, remove: "gh issue edit \($n) --repo \($r) --remove-assignee \($l)"}' > "$T/release.json" \
        || lib_die2 "jq failed"
    ctx_put coord/release.json "$T/release.json"
    [ -f "$UC" ] || lib_die2 "unit-claim.sh not found at $UC"
    bash "$UC" verify-release --issue "$ISSUE" --login "$LOGIN" > "$T/read" 2> "$T/read.err"
    case $? in
        0) takes_add "$ISSUE" released "$LOGIN"; finish "released $ISSUE" ;;
        13) finish "release-pending $ISSUE" ;;
        *)
            echo "$PROG: the read-back of $ISSUE failed: $(line reason "$T/read") $(lib_scrub < "$T/read.err" | tr '\n' ' ')" >&2
            echo "next=$(line next "$T/read")" >&2
            exit 2
            ;;
    esac
    ;;
esac
