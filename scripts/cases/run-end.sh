#!/usr/bin/env bash
# run-end.sh -- the script case for the end of a /work-on or /execute run.
#
# Usage: scripts/cases/run-end.sh
#
# Runs scripts/run-close_test.sh: the shipped closing states of work-on.md,
# execute.md and execute-coordinated.md under a real koto, each held by a stray
# file, an uncommitted change and an unpushed commit, let go once cleared, and
# ended with a run-end brief.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. The suite skips every case when koto or jq is absent.
#
# Exit codes: the suite's (0 pass, 1 fail, 87 skipped), 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: run-end.sh"; exit 2; }
exec bash "$(dirname "$0")/../run-close_test.sh"
