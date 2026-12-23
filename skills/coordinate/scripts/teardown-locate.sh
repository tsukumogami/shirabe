#!/usr/bin/env bash
# teardown-locate.sh -- which instance niwa lists for the topic being torn down.
#
# teardown-handoff.sh --seal runs this to find the unit's instance. It is a
# lookup of one fact, not a keep rule: whether the instance may go is niwa's
# answer to teardown-ask.sh and nothing here reads the instance's contents
# (docs/designs/current/DESIGN-coordinator-teardown-question.md, Decision 5).
#
# Usage:
#   teardown-locate.sh --session <s>
#       Reads teardown_topic from the session and the instance niwa lists for
#       it (`niwa list --json` at the workspace root). The holding is paired
#       with the listing by worker-join.sh's wj_liveness, the same pairing the
#       cap count uses: by the holding's kept identity, else by the topic.
#       Prints `found`, `instance <path>`, `topic <t>` and exits 0 for an
#       instance, one niwa lists as half-made or half-removed included: it
#       holds no worker, but it is still the directory to take down.
#       Prints `absent`, `instance -`, `topic <t>` and exits 5 when
#       niwa lists none (a unit torn down outside the pass, or a stop that
#       found nothing). Exit 2 when teardown_topic or the listing can't be
#       read, and when the listing can't say which row is the worker's (two
#       rows match a holding that keeps no identity, or a dispatch is still
#       in flight); the caller reads it again later rather than pick a row.
#       Exit 3 when teardown_topic is not a dispatch topic; 64 usage.
#
# Environment: KOTO and NIWA name the tools (tests). Read-only. bash 3.2.
set -uo pipefail

PROG=teardown-locate
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"
declare -F wj_open >/dev/null || . "$HERE/worker-join.sh"

KOTO="${KOTO:-koto}"

usage() { sed -n '/^# Usage:/,/^# Environment:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
[ "${1:-}" = --session ] && [ $# -eq 2 ] && [ -n "$2" ] || usage
SESSION=$2

TOPIC=$("$KOTO" context get "$SESSION" teardown_topic) || { printf '%s: cannot read teardown_topic\n' "$PROG" >&2; exit 2; }
dc_valid_topic "$TOPIC" || { printf '%s: teardown_topic is not a dispatch topic\n' "$PROG" >&2; exit 3; }
dc_workspace_root >/dev/null || { printf '%s: no workspace root found\n' "$PROG" >&2; exit 2; }
# The worker, as worker-join.sh reads it for the cap count: the holding the
# record keeps for the topic (just the topic when the record can't be read),
# paired with niwa's listing by its kept identity.
T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-locate.XXXXXX") || { printf '%s: cannot make a temporary directory\n' "$PROG" >&2; exit 2; }
trap 'rm -rf "$T"' EXIT
wj_open "$T" || { printf '%s: the niwa listing step could not be opened\n' "$PROG" >&2; exit 2; }
ROWS=$(dc_record_list "$SESSION" 2>/dev/null) || ROWS='[]'
HOLD=$(wj_holding_of "$TOPIC" "$ROWS")
LIVE=$(wj_liveness "$HOLD" "$(wj_claimed_of "$TOPIC" "$ROWS")") || { printf '%s: the holding for %s cannot be read against niwa list\n' "$PROG" "$TOPIC" >&2; exit 2; }
case "$(printf '%s' "$LIVE" | jq -r '.liveness // ""')" in
    live)
        INSTANCE=$(printf '%s' "$LIVE" | jq -r '.row.path // "" | strings')
        [ -n "$INSTANCE" ] || { printf '%s: niwa lists %s with no instance path\n' "$PROG" "$TOPIC" >&2; exit 2; }
        printf 'found\ninstance %s\ntopic %s\n' "$INSTANCE" "$TOPIC"; exit 0 ;;
    gone)
        # An instance niwa didn't finish making or removing has no worker and
        # is still listed, so it is still what this teardown is about.
        LEFT=$(printf '%s' "$LIVE" | jq -r '.left // [] | length')
        INSTANCE=$(printf '%s' "$LIVE" | jq -r '.left // [] | .[0].path // "" | strings')
        if [ "$LEFT" = 1 ] && [ -n "$INSTANCE" ]; then
            printf 'found\ninstance %s\ntopic %s\n' "$INSTANCE" "$TOPIC"; exit 0
        elif [ "$LEFT" != 0 ]; then
            printf '%s: niwa list does not say which unfinished instance is %s'"'"'s\n' "$PROG" "$TOPIC" >&2
            exit 2
        fi
        printf '%s: niwa lists no instance for %s\n' "$PROG" "$TOPIC" >&2
        printf 'absent\ninstance -\ntopic %s\n' "$TOPIC"; exit 5 ;;
    *)
        WHY=$(printf '%s' "$LIVE" | jq -r '.reason // ""')
        case "$WHY" in
            listing-*) printf '%s: niwa list could not be read (%s)\n' "$PROG" "$WHY" >&2 ;;
            *) printf '%s: niwa list does not say which instance is the worker of %s (%s)\n' "$PROG" "$TOPIC" "$WHY" >&2 ;;
        esac
        exit 2 ;;
esac
