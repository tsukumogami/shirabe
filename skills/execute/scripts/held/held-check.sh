#!/usr/bin/env bash
# held-check.sh -- re-read the issue a held pull request closes, and yield
# when it no longer holds the unit.
#
# A take runs it before the unit's first work push, and held-open.sh runs it
# right after opening. It reads the record's entry for --pr (which names the
# issue), then held-read.sh on that issue. The pull request keeps the unit
# unless another open closing pull request outranks it:
#
#   - one in the same repository with a lower number, of class other,
#     cant-tell or mine (two of the fleet's own sessions settle the same
#     way), or
#   - one in another repository of the issue's owner, of class other or
#     cant-tell: the unit is held there.
#
# Fork and foreign-owner pull requests hold nothing and outrank nothing.
# Outranked, it runs held-withdraw.sh --to the winner (the lowest-numbered one
# in the same repository, else the first one elsewhere) and passes its output
# and exit code through.
#
# Usage:
#   held-check.sh --pr <owner/repo#n> (--fleet <id> | --session <name>)
#
# Output and exit codes:
#   0   state=held (or state=merged once the record says it merged)
#   4   withdrew: state=withdrawn and yielded_to=<owner/repo#m>, with
#       login=keep when the winner is the login's own pull request (class
#       mine or cant-tell): the caller leaves the assignment on the issue
#   2   a bad value, a failed read, or a failed close: one next= line
#   3   the record doesn't hold the pull request, or it was closed: one
#       next= line, no write
#   64  usage (one next= line)
#
# Test hook: HELD_READ_BIN names held-read.sh.
#
# Requires: bash 3.2+, gh, jq, koto.
set -uo pipefail

PROG=held-check
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh"
READ_BIN=${HELD_READ_BIN:-"$SELF_DIR/held-read.sh"}

say() { printf '%s: %s\n' "$PROG" "$1" >&2; }
usage() {
    say "$1"
    echo "usage: held-check.sh --pr <owner/repo#n> (--fleet <id> | --session <name>)" >&2
    printf 'next=run held-check.sh --pr <owner/repo#n> --fleet <id>\n'
    exit 64
}
fail() { say "$1"; printf 'next=%s\n' "$3"; exit "$2"; }

PR="" FLEET="" SESSION="" SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --pr|--fleet|--session)
            [ $# -ge 2 ] || usage "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --pr) PR="$2" ;;
                --fleet) FLEET="$2" ;;
                --session) SESSION="$2" ;;
            esac
            shift 2
            ;;
        *) usage "unexpected argument" ;;
    esac
done
[ -n "$PR" ] || usage "--pr is required"
[ -z "$FLEET" ] || [ -z "$SESSION" ] || usage "--fleet and --session name the fleet two ways; give one"
hl_valid_ref "$PR" || fail "--pr is not owner/repo#n" 2 "pass --pr as owner/repo#n"

RC=0
FLEET=$(hl_resolve_fleet "$FLEET" "$SESSION") || RC=$?
[ "$RC" -eq 0 ] || fail "the fleet can't be read" 2 "pass --fleet <id> or a --session with a fleet_id"
[ -n "$FLEET" ] || fail "no fleet is named, so no record holds $PR" 3 "run held-check.sh with the fleet that opened $PR"

SLUG=${PR%%#*} N=${PR##*#}
KEY=$(hl_key_held "${SLUG%%/*}" "${SLUG#*/}" "$N") || fail "--pr is not a key the record can hold" 2 "pass --pr as owner/repo#n"

# entry_state: the record's state for the pull request, or exit.
entry() {
    local rc=0
    ENTRY=$(hl_read "$FLEET" "$KEY") || rc=$?
    case "$rc" in
        0) ;;
        1) fail "the record doesn't hold $PR" 3 "$PR is not this fleet's; take another unit" ;;
        *) fail "the record can't be read" 2 "check that the session store can read the fleet's record session, then run held-check.sh --pr $PR again" ;;
    esac
}
entry
case "$(printf '%s' "$ENTRY" | jq -r '.state')" in
    held|pending) ;;
    merged) printf 'state=merged\n'; exit 0 ;;
    *) fail "the record no longer holds $PR" 3 "$PR is not held by this fleet; take another unit" ;;
esac
ISSUE=$(printf '%s' "$ENTRY" | jq -r '.issue // ""')
if [ -z "$ISSUE" ]; then
    # A pull request that closes no issue holds no unit a race could take.
    printf 'state=held\n'
    exit 0
fi

RC=0
OUT=$(bash "$READ_BIN" --issue "$ISSUE" --fleet "$FLEET") || RC=$?
[ "$RC" -eq 0 ] || fail "the re-read of $ISSUE failed" 2 "check gh auth status and the network, then run held-check.sh --pr $PR again"

# The read reconciled the record: a pull request merged or closed since.
entry
case "$(printf '%s' "$ENTRY" | jq -r '.state')" in
    held|pending) ;;
    merged) printf 'state=merged\n'; exit 0 ;;
    *) fail "$PR was closed" 3 "$PR no longer holds $ISSUE; take another unit" ;;
esac

# The winner, when something outranks this pull request.
WIN=$(awk -v slug="$SLUG" -v n="$N" '
    /^pr=/ && !/ via=roadmap/ {
        ref = $1; sub(/^pr=/, "", ref); cls = $2; sub(/^class=/, "", cls)
        r = ref; sub(/#.*/, "", r); m = ref; sub(/.*#/, "", m)
        if (tolower(r) == tolower(slug)) {
            if (m + 0 < n + 0 && (cls == "other" || cls == "cant-tell" || cls == "mine"))
                if (best == "" || m + 0 < bestn + 0) { best = ref; bestn = m }
        } else if ((cls == "other" || cls == "cant-tell") && away == "") away = ref
    }
    END { if (best != "") print best; else if (away != "") print away }' <<<"$OUT")
if [ -n "$WIN" ]; then
    hl_valid_ref "$WIN" || fail "the re-read named an unusable pull request" 2 "run held-check.sh --pr $PR again"
    awk -v p="pr=$WIN" '$1 == p && ($2 == "class=mine" || $2 == "class=cant-tell") { f = 1 } END { if (f) print "login=keep" }' <<<"$OUT"
    exec bash "$SELF_DIR/held-withdraw.sh" --pr "$PR" --to "$WIN" --fleet "$FLEET"
fi
printf 'state=held\n'
exit 0
