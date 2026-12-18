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
#       it (`niwa list --json` at the workspace root, matched by the topic's
#       session name). Prints `found`, `instance <path>`, `topic <t>` and exits
#       0 for an instance; prints `absent`, `instance -`, `topic <t>` and exits
#       5 when niwa lists none (a unit torn down outside the pass, or a stop that
#       found nothing). Exit 2 when teardown_topic or the listing can't be
#       read; 3 when teardown_topic is not a dispatch topic; 64 usage.
#
# Environment: KOTO and NIWA name the tools (tests). Read-only. bash 3.2.
set -uo pipefail

PROG=teardown-locate
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"

KOTO="${KOTO:-koto}"

usage() { sed -n '/^# Usage:/,/^# Environment:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
[ "${1:-}" = --session ] && [ $# -eq 2 ] && [ -n "$2" ] || usage
SESSION=$2

TOPIC=$("$KOTO" context get "$SESSION" teardown_topic) || { printf '%s: cannot read teardown_topic\n' "$PROG" >&2; exit 2; }
dc_valid_topic "$TOPIC" || { printf '%s: teardown_topic is not a dispatch topic\n' "$PROG" >&2; exit 3; }
ROOT=$(dc_workspace_root) || { printf '%s: no workspace root found\n' "$PROG" >&2; exit 2; }
FOUND=$(dc_find_session "$ROOT" "$TOPIC")
case $? in
    0) printf 'found\ninstance %s\ntopic %s\n' "${FOUND#*	}" "$TOPIC"; exit 0 ;;
    1) printf '%s: niwa lists no instance for %s\n' "$PROG" "$TOPIC" >&2
       printf 'absent\ninstance -\ntopic %s\n' "$TOPIC"; exit 5 ;;
    *) printf '%s: niwa list could not be read\n' "$PROG" >&2; exit 2 ;;
esac
