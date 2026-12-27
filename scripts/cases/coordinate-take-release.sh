#!/usr/bin/env bash
# coordinate-take-release.sh -- the script cases for /coordinate taking the
# roadmap's issue and each milestone's issue before it works on them, and
# handing back what it took.
#
# Usage: scripts/cases/coordinate-take-release.sh takes | held | held-own
#
# Each part runs its share of skills/coordinate/scripts/take-release_engine_test.sh
# and is an eval case of its own, so each has the whole time limit to itself.
#
#   takes     held pull requests off. A free roadmap issue gets exactly one
#             --add-assignee for the login and the run reaches start_posture
#             only after verify-take confirms; a milestone take reads the
#             issue with the roadmap's issue as its parent before dispatch; an
#             issue held by another account ends the run at done_declined with
#             no write; a crowded take removes only the login; a dropped write
#             stops with the permission next=; a stopped run removes the login
#             from the roadmap issue it took.
#   held      held pull requests on, a milestone the run takes itself: its
#             draft is opened at the take, and one held elsewhere, silent,
#             contested or yielded is left or handed back.
#   held-own  held pull requests on, a milestone already the login's: its
#             draft is opened, reused, lost or retried, and a hand-back closes
#             the held pull request.
#
# In every part the only writes are the login's own assignee edits. A part
# added to the suite needs an arm and a case here.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. gh is the suite's own stand-in; the suite skips itself (87)
# when koto is absent, which fails its case.
#
# Exit codes: the suite's (0 pass, 1 fail, 87 skipped), 2 usage.

set -uo pipefail
usage() { echo "usage: coordinate-take-release.sh takes | held | held-own"; exit 2; }
[ "$#" -eq 1 ] || usage
SUITE="$(dirname "$0")/../../skills/coordinate/scripts/take-release_engine_test.sh"
case "$1" in
    takes) exec bash "$SUITE" takes ;;
    held) exec bash "$SUITE" held ;;
    held-own) exec bash "$SUITE" held-own ;;
    *) usage ;;
esac
