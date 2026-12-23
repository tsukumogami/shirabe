#!/usr/bin/env bash
# execute-claim-check.sh -- the script case for /execute leaving issues held
# elsewhere out of the spawn it hands to /work-on.
#
# Usage: scripts/cases/execute-claim-check.sh
#
# Runs skills/execute/scripts/claim-check_test.sh: claim_check's read calls
# unit-claim.sh once per plan issue and records free, own, held, contested,
# done and unreadable issues in exec/claims.json, each with its holders and
# next=; the spawn's filter keeps the free and own issues and leaves out the
# rest, naming each with its holder and next=, along with the tasks that wait
# on a held one; a plan-outline run reads nothing and spawns as before; and no
# GitHub write is made.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. gh and koto are the suite's own stand-ins.
#
# Exit codes: the suite's (0 pass, 1 fail), 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: execute-claim-check.sh"; exit 2; }
exec bash "$(dirname "$0")/../../skills/execute/scripts/claim-check_test.sh"
