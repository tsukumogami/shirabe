#!/usr/bin/env bash
# release-required-checks.sh -- the script case for /release's gate on the
# release commit's required checks.
#
# Usage: scripts/cases/release-required-checks.sh
#
# Runs skills/release/scripts/required-checks_test.sh: the gate against a
# stubbed gh behind the real scripts/signoff-read.sh (pass, missing, pending,
# failed, and results on another commit), and the repository's own
# release.yml and prepare-release.yml wiring. Its repo-file cases skip
# without mikefarah yq and python3. Then
# skills/release/scripts/required-checks-run_test.sh: the release's run of
# what the commit lacks (nothing when all is green, a re-run of failed jobs,
# a dispatch of a missing check's workflow, a refusal when the ref moved).
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment.
#
# Exit codes: the suites' (0 both pass, 1 either fails), 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: release-required-checks.sh"; exit 2; }
HERE=$(dirname "$0")
RC=0
bash "$HERE/../../skills/release/scripts/required-checks_test.sh" || RC=1
bash "$HERE/../../skills/release/scripts/required-checks-run_test.sh" || RC=1
exit "$RC"
