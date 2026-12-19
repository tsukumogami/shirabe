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
# the gh and koto stand-ins, the held scripts stood in), then
# skills/coordinate/scripts/coordinate-roadmap-held_engine_test.sh (the
# shipped template through real koto: roadmap_held_take, roadmap_held_check,
# roadmap_held_close and roadmap_hand_back on their routes, and the only
# writes the login's assignee edits and the held pull request's own
# fixed-text ones).
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. gh is the suites' own stand-in; the engine suite skips itself
# when koto is absent.
#
# Exit codes: 0 both suites pass, 1 one fails, 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: coordinate-roadmap-held.sh"; exit 2; }
D="$(dirname "$0")/../../skills/coordinate/scripts"
bash "$D/roadmap-held_test.sh" || exit 1
exec bash "$D/coordinate-roadmap-held_engine_test.sh"
