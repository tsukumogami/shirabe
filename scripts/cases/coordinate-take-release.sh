#!/usr/bin/env bash
# coordinate-take-release.sh -- the script case for /coordinate taking the
# roadmap's issue and each milestone's issue before it works on them, and
# handing back what it took.
#
# Usage: scripts/cases/coordinate-take-release.sh
#
# Runs skills/coordinate/scripts/take-release_engine_test.sh: a free roadmap
# issue gets exactly one --add-assignee for the login and the run reaches
# start_posture only after verify-take confirms; a milestone take reads the
# issue with the roadmap's issue as its parent before dispatch; an issue held
# by another account ends the run at done_declined with no write; a crowded
# take removes only the login; a dropped write stops with the permission
# next=; a stopped run removes the login from the roadmap issue it took; and
# the only writes are the login's own assignee edits.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. gh is the suite's own stand-in; the suite skips its engine
# cases when koto is absent.
#
# Exit codes: the suite's (0 pass, 1 fail), 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: coordinate-take-release.sh"; exit 2; }
exec bash "$(dirname "$0")/../../skills/coordinate/scripts/take-release_engine_test.sh"
