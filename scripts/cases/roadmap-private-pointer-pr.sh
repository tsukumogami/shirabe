#!/usr/bin/env bash
# roadmap-private-pointer-pr.sh -- the script case for /roadmap's pointer pull
# request on a private roadmap whose milestone line names another repository.
#
# Usage: scripts/cases/roadmap-private-pointer-pr.sh
#
# Runs skills/roadmap/scripts/roadmap-issues_test.sh, whose "the pointer pull
# request on the private roadmap" section runs roadmap-issues.sh ensure
# without --no-pr on the private fixture (M2's line names acme/pub) in a git
# fixture repository, against the suite's gh stand-in. M2's issue lands in
# the roadmap's own repository, and the section checks that the pull
# request's title, body and commit message name neither acme/pub nor M2's
# issue. It needs bash, jq and git.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment.
#
# Exit codes: 0 pass; 1 a failure, or the section didn't run.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: roadmap-private-pointer-pr.sh"; exit 1; }
SUITE="$(dirname "$0")/../../skills/roadmap/scripts/roadmap-issues_test.sh"
TITLE="the pointer pull request on the private roadmap"
OUT=$(bash "$SUITE" 2>&1)
RC=$?
printf '%s\n' "$OUT"
[ "$RC" = 0 ] || exit 1
# A title the suite no longer has would check nothing and pass: hold the case
# to the section running and its check passing.
grep -qxF "== $TITLE ==" <<<"$OUT" || { echo "FAIL the section [$TITLE] did not run"; exit 1; }
grep -qxF "ok   the title, body and commit message name neither acme/pub nor M2's issue" <<<"$OUT" \
    || { echo "FAIL the pull request text's check did not pass"; exit 1; }
