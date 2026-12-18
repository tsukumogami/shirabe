#!/usr/bin/env bash
# work-on-take-release.sh -- the script case for /work-on taking a free issue
# before its branch and handing it back when it stops without a pull request.
#
# Usage: scripts/cases/work-on-take-release.sh
#
# Runs skills/work-on/scripts/take-release_engine_test.sh: a free issue gets
# exactly one --add-assignee for the login and reaches setup_issue_backed only
# after verify-take confirms; an issue already the login's own takes no write;
# a crowded take removes only the login and stops naming the other account; a
# dropped write stops with the permission next=; a run that took the issue and
# stops blocked without a pull request removes its login and verify-release
# confirms, leaving the issue free for a second login; a run that found the
# issue its own, or opened a pull request, keeps the assignment.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. gh is the suite's own stand-in; the suite skips its engine
# cases when koto is absent.
#
# Exit codes: the suite's (0 pass, 1 fail), 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: work-on-take-release.sh"; exit 2; }
exec bash "$(dirname "$0")/../../skills/work-on/scripts/take-release_engine_test.sh"
