#!/usr/bin/env bash
# roadmap-publish-bind.sh -- the script case for /roadmap's publish and bind,
# which move a milestone's issue into a work repository.
#
# Usage: scripts/cases/roadmap-publish-bind.sh
#
# Runs skills/roadmap/scripts/roadmap-issues_test.sh, whose publish and bind
# sections run roadmap-issues.sh publish and bind against the suite's gh
# stand-in and a unit-claim.sh stand-in. It holds the case to the confirmed
# publish writing the create, the one comment and the close in that order,
# the preview writing nothing, and the confirmed bind writing nothing in the
# work repository. It needs bash, jq and git.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment.
#
# Exit codes: 0 pass; 1 a failure, or a section didn't run.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: roadmap-publish-bind.sh"; exit 1; }
SUITE="$(dirname "$0")/../../skills/roadmap/scripts/roadmap-issues_test.sh"
OUT=$(bash "$SUITE" 2>&1)
RC=$?
printf '%s\n' "$OUT"
[ "$RC" = 0 ] || exit 1
# A title the suite no longer has would check nothing and pass: hold the case
# to each section running and its check passing.
for s in "publish: a free milestone, confirmed" "publish: the preview" "bind: an existing issue"; do
    grep -qxF "== $s ==" <<<"$OUT" || { echo "FAIL the section [$s] did not run"; exit 1; }
done
for c in "ok   publish prints published, commented, closed and recorded, in order" \
    "ok     ... with no write and the roadmap unchanged" \
    "ok     ... with no write of any kind to the work repository"; do
    grep -qxF "$c" <<<"$OUT" || { echo "FAIL the check [$c] did not pass"; exit 1; }
done
