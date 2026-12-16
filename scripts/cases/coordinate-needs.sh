#!/usr/bin/env bash
# coordinate-needs.sh -- the script case for /coordinate's "Blocked on you"
# rows: each is backed by a need `/shirabe:pending` lists.
#
# Usage: scripts/cases/coordinate-needs.sh
#
# Runs skills/coordinate/scripts/need-raise_engine_test.sh against the real koto and
# shirabe: need-raise.sh's question and options, its stable key (the same
# blocker reuses one question, two blockers never share one), the teardown
# row and the forced --to and refused host change each raised and named in
# the table, and a row the queue read can't confirm printed and marked, never
# a refused table. scripts/lib/script-cases.py runs it from the repository
# root in a closed environment; the suite finds shirabe as SHIRABE_BIN, the
# tree's target/release/shirabe (scripts/check-skill.sh builds it) or PATH.
#
# Exit codes: the suite's (0 pass, 1 fail), 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: coordinate-needs.sh"; exit 2; }
exec bash "$(dirname "$0")/../../skills/coordinate/scripts/need-raise_engine_test.sh"
