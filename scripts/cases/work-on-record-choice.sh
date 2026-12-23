#!/usr/bin/env bash
# work-on-record-choice.sh -- the script case for /work-on's record-choice.sh.
#
# Usage: scripts/cases/work-on-record-choice.sh
#
# Runs skills/work-on/scripts/record-choice_test.sh: a choice the run makes
# inside a state is written to the state-choice log first and, with
# alternatives, recorded as a ladder attempt; an unattended provisional one is
# listed by `shirabe question provisional`, an attended run records decided
# only, a failed attempt never blocks the run, and an in-state attempt never
# satisfies decide_first's gate for an arrival.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. The suite finds shirabe as SHIRABE_BIN, the tree's
# target/release/shirabe (scripts/check-skill.sh builds it) or PATH, and skips
# its engine cases when koto is absent.
#
# Exit codes: the suite's (0 pass, 1 fail), 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: work-on-record-choice.sh"; exit 2; }
exec bash "$(dirname "$0")/../../skills/work-on/scripts/record-choice_test.sh"
