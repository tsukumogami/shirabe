#!/usr/bin/env bash
# coordinate-roadmap-held.sh -- the script case for /coordinate holding the
# roadmap's own pull request with held pull requests on: a draft on
# docs/roadmap-<n> that closes the roadmap's issue, opened at the take,
# checked before each dispatch, closed out with the roadmap's move to Done
# and merged under the merge grant, and gated at a hand-back.
#
# Usage: scripts/cases/coordinate-roadmap-held.sh
#
# Runs skills/coordinate/scripts/roadmap-held_test.sh (roadmap-held.sh against
# the gh and koto stand-ins, the held scripts stood in),
# skills/coordinate/scripts/coordinate-fleet_engine_test.sh (a fresh manager
# takes its roadmap through the real held scripts over a local origin, and a
# run that continues another keeps its fleet), then
# skills/coordinate/scripts/coordinate-roadmap-held_engine_test.sh (the
# shipped template through real koto: roadmap_held_take, roadmap_held_check,
# roadmap_held_close and roadmap_hand_back on their routes, and the only
# writes the login's assignee edits and the held pull request's own
# fixed-text ones).
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. gh is the suites' own stand-in; the engine suites skip themselves
# when koto is absent.
#
# Exit codes: 0 every suite passes, 1 one fails, 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: coordinate-roadmap-held.sh"; exit 2; }
D="$(dirname "$0")/../../skills/coordinate/scripts"
bash "$D/roadmap-held_test.sh" || exit 1
# Skipped (87) for the same missing koto the last suite then skips on.
bash "$D/coordinate-fleet_engine_test.sh"
case $? in 0|87) ;; *) exit 1 ;; esac
exec bash "$D/coordinate-roadmap-held_engine_test.sh"
