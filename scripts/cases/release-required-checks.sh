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
# without mikefarah yq and python3.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment.
#
# Exit codes: the suite's (0 pass, 1 fail), 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: release-required-checks.sh"; exit 2; }
exec bash "$(dirname "$0")/../../skills/release/scripts/required-checks_test.sh"
