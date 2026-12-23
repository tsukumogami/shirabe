#!/usr/bin/env bash
# work-on-claim-decline.sh -- the script case for /work-on declining an issue
# that is held by another account.
#
# Usage: scripts/cases/work-on-claim-decline.sh
#
# Runs skills/work-on/scripts/work-on-open_test.sh: an issue-backed open reads
# the issue's claim before any koto call; an issue assigned to another
# account, to the login and another, or with a non-collaborator's open closing
# pull request prints refused=held with holder=, issue= and next=; a closed or
# merged one refused=done; an unreadable claim refused=unreadable; each exits 2
# with no session and no GitHub write, while a free or own issue opens as
# before.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. gh is the suite's own stand-in; the suite skips its engine
# cases when koto is absent.
#
# Exit codes: the suite's (0 pass, 1 fail), 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: work-on-claim-decline.sh"; exit 2; }
exec bash "$(dirname "$0")/../../skills/work-on/scripts/work-on-open_test.sh"
