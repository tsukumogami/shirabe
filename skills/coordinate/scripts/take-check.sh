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
#   take-held <issue>        held or contested elsewhere, a unit this run
#                            saw crowded twice (raced), or a free one in a
#                            repository where the login can't assign issues
#                            (unit-claim.sh's exit 14, nothing written);
#                            failure_reason names the holder, or says to get
#                            the issue assigned, and the way forward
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
# of took, adopted, crowded, released, kept. A release acts only on an issue
# whose latest entry, crowded ones aside, is took or adopted, so a run that
# never reached a take releases nothing. `kept` says the login stays assigned
# because another of its sessions holds the issue: a login is assigned once,
# so removing it would unassign that session too.
#
# Held pull requests (scripts/held-setting.sh prints held=on) add three steps
# to the take and the hand-back, and nothing else; with the setting off none
# of them runs and no held script is called:
#
#   - after a free or own read, skills/execute/scripts/held/held-read.sh reads
#     who holds the issue from its closing pull requests and the fleet's
#     record (the coordinator session's fleet_id). holder=other or
#     assigned-elsewhere is take-held, failure_reason naming the pull request;
#     a claim of another's that is silent=yes is take-held too, and its
#     failure_reason asks a person to look at that pull request. Nothing is
#     taken, closed or edited.
#   - take_milestone_write, once the assignment is confirmed, runs
#     held-open.sh on branch docs/milestone-<n>: exit 0 records the pull
#     request in coord/held.json and confirms the take; exit 3 or 4 (another
#     holds the unit, or the branch is contested) is take-crowded, so
#     release_milestone hands the assignment back and the pick moves on. When
#     held-open.sh prints login=keep the assignment is recorded as kept, and
#     release_milestone passes with nothing to hand back.
#   - take_milestone does the same for an issue already assigned to the login
#     that no pull request holds (holder=free), since it skips the write: an
#     assignment alone doesn't hold a unit, and another session of the login
#     would take it too. Exit 3 or 4 is take-held there, and the assignment,
#     which this run didn't make, stays. coord/held_opening names the issue
#     while the open runs, so an attempt that stopped partway is finished by
#     the next tick although the issue then reads holder=mine.
#   - a hand-back confirmed by its read-back runs held-release.sh on the pull
#     request coord/held.json holds for the issue, after the unassign.
#
# Exit codes: 0 a verdict was printed (roadmap, release); the verdict's code
# (milestone, write); 2 a read failed, with next= on stderr; 64 usage.
#
# Test hooks: UNIT_CLAIM_BIN names the claim reader (scripts/unit-claim.sh);
# HELD_SCRIPTS_DIR the directory holding held-read.sh, held-open.sh and
# held-release.sh.
set -uo pipefail

PROG=take-check
HERE=$(cd "$(dirname "$0")" && pwd)
UC=${UNIT_CLAIM_BIN:-"$HERE/../../../scripts/unit-claim.sh"}
HELD_DIR=${HELD_SCRIPTS_DIR:-"$HERE/../../execute/scripts/held"}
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

# held_on: the held pull request setting is on. A setting that can't be read
# is a failed read.
held_on() {
    local s
    s=$(bash "$HERE/../../../scripts/held-setting.sh" < /dev/null) || lib_die2 "the held pull request setting can't be read; next: set SHIRABE_HELD_PR to on or off"
    [ "$s" = held=on ]
}

# cant_tell <owner/repo#n>: when the held read classed that pull request
# cant-tell, the words that say the run can't tell whether it is its own.
cant_tell() {
    grep -qF -- "pr=$1 class=cant-tell " "$T/held" \
        && printf '%s' ", and this run can't tell whether that pull request is its own: the run's login opened it, and the run's record doesn't list it"
    return 0
}

# held_gate <issue>: with the setting on, held-read.sh decides whether the
# take goes on; another's claim, or a silent one, finishes take-held. Leaves
# the holder in HOLDER.
HOLDER=
held_gate() {
    local rc=0 holder by
    bash "$HELD_DIR/held-read.sh" --issue "$1" --session "$SESSION" > "$T/held" 2> "$T/held.err" || rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "$PROG: the held read of $1 failed: $(lib_scrub < "$T/held.err" | tr '\n' ' ')" >&2
        echo "next=$(line next "$T/held")" >&2
        exit 2
    fi
    holder=$(line holder "$T/held")
    by=$(sed -En 's/^pr=([^ ]*) class=(other|cant-tell) silent=yes.*/\1/p' "$T/held" | sed -n 1p)
    if [ -n "$by" ]; then
        printf '%s\n' "$STATE: $1 is held by $by, which is silent$(cant_tell "$by"); next: a person checks $by, and nothing is taken, closed or edited" > "$T/reason"
        ctx_put failure_reason "$T/reason"
        finish "take-held $1"
    fi
    case "$holder" in
        mine|free) HOLDER=$holder; return 0 ;;
        other)
            by=$(sed -En 's/^pr=([^ ]*) class=(other|cant-tell) .*/\1/p' "$T/held" | sed -n 1p)
            printf '%s\n' "$STATE: $1 is held by $by$(cant_tell "$by"); next: take another unit, or a person checks $by" > "$T/reason"
            ;;
        assigned-elsewhere)
            printf '%s\n' "$STATE: $1 is assigned to another account; next: take another unit" > "$T/reason"
            ;;
        *) lib_die2 "held-read.sh printed no holder for $1" ;;
    esac
    ctx_put failure_reason "$T/reason"
    finish "take-held $1"
}

# held_open <issue> <lost verdict>: open the milestone's held pull request once
# the issue is assigned to the login. Returns on exit 0, recording it in
# coord/held.json; finishes with the lost verdict (take-crowded after the
# write, take-held when the login was assigned already) when another holds
# the unit or the branch is contested.
held_open() {
    local rc=0 pr
    bash "$HELD_DIR/held-open.sh" --issue "$1" --branch "docs/milestone-${1##*#}" --next-name --session "$SESSION" \
        > "$T/open" 2> "$T/open.err" || rc=$?
    case "$rc" in
        0)
            pr=$(line pr "$T/open")
            [[ $pr =~ $RE_REF ]] || lib_die2 "held-open.sh printed no pull request for $1"
            ctx_get coord/held.json "$T/held.json" || echo '{}' > "$T/held.json"
            jq -c --arg i "$1" --arg p "$pr" '.[$i] = $p' "$T/held.json" > "$T/held.new" || lib_die2 "coord/held.json is not a JSON object"
            ctx_put coord/held.json "$T/held.new"
            ;;
        3|4)
            if [ "$(line login "$T/open")" = keep ]; then takes_keep "$1"; fi
            printf '%s\n' "$STATE: $1 is not this fleet's to hold$(sed -n 's/^yielded_to=/: it yielded to /p; s/^contested=/: the branch is contested, /p' "$T/open" | sed -n 1p); next: $(line next "$T/open")" > "$T/reason"
            ctx_put failure_reason "$T/reason"
            finish "$2 $1"
            ;;
        *)
            echo "$PROG: held-open.sh failed for $1: $(lib_scrub < "$T/open.err" | tr '\n' ' ')" >&2
            echo "next=$(line next "$T/open")" >&2
            exit 2
            ;;
    esac
}

# held_own <issue>: hold a milestone whose issue was already the login's. One
# this fleet's pull request holds goes on as it is, unless an earlier tick
# stopped inside its open.
held_own() {
    local opening=
    ctx_get coord/held_opening "$T/opening" && opening=$(tr -d '\n\r' < "$T/opening")
    [ "$HOLDER" = free ] || [ "$opening" = "$1" ] || return 0
    printf '%s\n' "$1" > "$T/opening"
    ctx_put coord/held_opening "$T/opening"
    held_open "$1" take-held
    "$KOTO" context remove "$SESSION" coord/held_opening > /dev/null || lib_die2 "koto context remove coord/held_opening failed"
}

# held_release <issue>: close the held pull request coord/held.json names for
# the issue, after its unassign. Nothing held, or nothing the record still
# holds (exit 3), passes.
held_release() {
    local pr rc=0
    ctx_get coord/held.json "$T/held.json" || return 0
    pr=$(jq -r --arg i "$1" '.[$i] // ""' "$T/held.json") || lib_die2 "coord/held.json is not a JSON object"
    [ -n "$pr" ] || return 0
    bash "$HELD_DIR/held-release.sh" --pr "$pr" --session "$SESSION" > "$T/rel" 2> "$T/rel.err" || rc=$?
    case "$rc" in
        0|3) return 0 ;;
        *)
            echo "$PROG: held-release.sh failed for $pr: $(lib_scrub < "$T/rel.err" | tr '\n' ' ')" >&2
            echo "next=$(line next "$T/rel")" >&2
            exit 2
            ;;
    esac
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
            if held_on; then held_gate "$ref"; fi
            [[ $ref =~ $RE_REF ]] # BASH_REMATCH again, for the commands below
            jq -n --arg i "$ref" --arg l "$login" --arg n "${BASH_REMATCH[2]}" --arg r "${BASH_REMATCH[1]}" --arg s "$STATE" '
                {issue: $i, login: $l, state: $s,
                 add: "gh issue edit \($n) --repo \($r) --add-assignee \($l)",
                 remove: "gh issue edit \($n) --repo \($r) --remove-assignee \($l)"}' > "$T/take.json" || lib_die2 "jq failed"
            ctx_put coord/take.json "$T/take.json"
            if [ "$(line verdict "$T/read")" = take-own ]; then
                [ "$STATE" != take_milestone ] || [ -z "$HOLDER" ] || held_own "$ref"
                takes_add "$ref" adopted "$login"
                finish "take-own $ref"
            fi
            finish "take-free $ref"
            ;;
        14)
            # Free, but the login can't assign issues in that repository:
            # nothing is written, and the person gets the issue assigned.
            printf '%s: %s is free, and @%s cannot assign issues in %s; next: %s\n' "$STATE" "$ref" "$login" "${ref%#*}" "$(line next "$T/read")" > "$T/reason"
            ctx_put failure_reason "$T/reason"
            finish "take-held $ref"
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
        0)
            if [ "$STATE" = take_milestone_write ] && held_on; then held_open "$ISSUE" take-crowded; fi
            finish "take-confirmed $ISSUE"
            ;;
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
        0)
            # The held pull request goes first: a failed close re-runs the
            # action, which still owes the issue until `released` is recorded.
            if held_on; then held_release "$ISSUE"; fi
            takes_add "$ISSUE" released "$LOGIN"
            finish "released $ISSUE"
            ;;
        13) finish "release-pending $ISSUE" ;;
        *)
            echo "$PROG: the read-back of $ISSUE failed: $(line reason "$T/read") $(lib_scrub < "$T/read.err" | tr '\n' ' ')" >&2
            echo "next=$(line next "$T/read")" >&2
            exit 2
            ;;
    esac
    ;;
esac
