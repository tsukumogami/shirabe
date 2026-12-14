#!/usr/bin/env bash
# coordinate-held-elsewhere.sh -- the script case for the /coordinate manager
# showing milestones held elsewhere.
#
# Usage: scripts/cases/coordinate-held-elsewhere.sh
#
# Runs skills/coordinate/scripts/progress-view_test.sh: a unit whose issue
# reads held or contested (pick-facts.sh, through scripts/lib/claim-state.sh)
# is named on one `Held elsewhere:` line above the progress table, after
# `Paused:`, as `#n by @holder (Nd)`, `#n by @holder, silent (Nd)`,
# `#n contested by @a and @b` or `#n by @holder with the roadmap, no pull
# request`, and is not queued; with nothing held there is no such line. The
# pick facts and slice cases (held units never offered, one GraphQL read) are
# in pick-facts_test.sh, which CI runs.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment.
#
# Exit codes: the suite's (0 pass, 1 fail), 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: coordinate-held-elsewhere.sh"; exit 2; }
exec bash "$(dirname "$0")/../../skills/coordinate/scripts/progress-view_test.sh"
