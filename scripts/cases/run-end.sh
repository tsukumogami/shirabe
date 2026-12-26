#!/usr/bin/env bash
# run-end.sh -- the script cases for the end of a /work-on or /execute run.
#
# Usage: scripts/cases/run-end.sh work-on | execute | coordinated | shared
#
# Runs one part of scripts/run-close_test.sh: the shipped closing states of
# work-on.md, execute.md and execute-coordinated.md under a real koto, each held
# by a stray file, an uncommitted change and an unpushed commit, let go once
# cleared, and ended with a run-end brief.
#
#   work-on      the endings of a /work-on run
#   execute      the endings of an /execute run on one branch
#   coordinated  the endings of a coordinated /execute run
#   shared       what belongs to no single ending: the templates' routes, files
#                from before the run, children, and the script's own faults
#
# Each part is a case of its own because scripts/lib/script-cases.py stops a case
# after 300 seconds. The suite fails when a part has no case.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. The suite skips every case when koto or jq is absent.
#
# Exit codes: the suite's (0 pass, 1 fail, 87 skipped), 2 usage.

set -uo pipefail
usage() { echo "usage: run-end.sh work-on | execute | coordinated | shared"; exit 2; }
[ "$#" -eq 1 ] || usage
# scripts/lib/check-evals-shape.py --case-parts reads the parts from this case.
case "$1" in
    work-on | execute | coordinated | shared) ;;
    *) usage ;;
esac
# The path is spelled from the root so scripts/check-macos-suites.sh sees the
# suite start here, which is its way onto macOS.
exec bash "$(dirname "$0")/../../scripts/run-close_test.sh" "$1"
