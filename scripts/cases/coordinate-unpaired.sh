#!/usr/bin/env bash
# coordinate-unpaired.sh -- the script case for /coordinate's unpaired-unit
# refusal at dispatch.
#
# Usage: scripts/cases/coordinate-unpaired.sh
#
# Runs the one section of skills/coordinate/scripts/dispatch-worker_test.sh
# that holds dispatch-worker.sh to its backstop: a roadmap unit whose pick
# entry carries "issue": null is refused with exit 1 and nothing written,
# naming the roadmap-issues.sh ensure command that pairs it, while a paired
# unit dispatches and its brief names its issue. The suite's own stand-ins
# for koto, niwa and the record run it, so it needs only bash and jq.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment.
#
# Exit codes: 0 pass; 1 a failure, or the section didn't run.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: coordinate-unpaired.sh"; exit 1; }
SUITE="$(dirname "$0")/../../skills/coordinate/scripts/dispatch-worker_test.sh"
TITLE="a unit that records no issue"
OUT=$(HANDOFF_ROUTE=deliver DW_SECTION="$TITLE" bash "$SUITE" 2>&1)
RC=$?
printf '%s\n' "$OUT"
[ "$RC" = 0 ] || exit 1
# A title the suite no longer has would run nothing and pass: hold the case
# to the section running.
grep -qxF "== $TITLE ==" <<<"$OUT" || { echo "FAIL the section [$TITLE] did not run"; exit 1; }
grep -q '^ok   unpaired: a new dispatch of a unit with no issue exits 1$' <<<"$OUT" \
    || { echo "FAIL the refusal's check did not pass"; exit 1; }
