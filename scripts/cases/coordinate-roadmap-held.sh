#!/usr/bin/env bash
# coordinate-roadmap-held.sh -- the script cases for /coordinate holding the
# roadmap's own pull request with held pull requests on: a draft on
# docs/roadmap-<n> that closes the roadmap's issue, opened at the take,
# checked before each dispatch, closed out with the roadmap's move to Done
# and merged under the merge grant, and gated at a hand-back.
#
# Usage: scripts/cases/coordinate-roadmap-held.sh script | fleet | walk
#
#   script  skills/coordinate/scripts/roadmap-held_test.sh: roadmap-held.sh
#           against the gh and koto stand-ins, the held scripts stood in.
#   fleet   skills/coordinate/scripts/coordinate-fleet_engine_test.sh: a fresh
#           manager takes its roadmap through the real held scripts over a
#           local origin, and a run that continues another keeps its fleet.
#   walk    skills/coordinate/scripts/coordinate-roadmap-held_engine_test.sh:
#           the shipped template through real koto, with roadmap_held_take,
#           roadmap_held_check, roadmap_held_close and roadmap_hand_back on
#           their routes, and the only writes the login's assignee edits and
#           the held pull request's own fixed-text ones.
#
# Each part is an eval case of its own, so each suite has the whole time limit
# to itself. A suite added here needs a part and a case.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. gh is the suites' own stand-in; the engine suites skip
# themselves (87) when koto is absent, which fails their case.
#
# Exit codes: the suite's (0 pass, 1 fail, 87 skipped), 2 usage.

set -uo pipefail
usage() { echo "usage: coordinate-roadmap-held.sh script | fleet | walk"; exit 2; }
[ "$#" -eq 1 ] || usage
D="$(dirname "$0")/../../skills/coordinate/scripts"
case "$1" in
    script) exec bash "$D/roadmap-held_test.sh" ;;
    fleet) exec bash "$D/coordinate-fleet_engine_test.sh" ;;
    walk) exec bash "$D/coordinate-roadmap-held_engine_test.sh" ;;
    *) usage ;;
esac
