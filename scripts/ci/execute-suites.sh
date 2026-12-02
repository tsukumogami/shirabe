#!/usr/bin/env bash
#
# execute-suites.sh - run the /execute script suites the Linux leg of
# .github/workflows/check-execute-scripts.yml runs
#
# That job runs each suite in a step of its own, forty-odd `bash <suite>`
# lines and one grouped block, with the project tools installed halfway down.
# This is those steps as one script: the same suites in the same order, each
# started with `bash` as the steps start them, stopping at the first one that
# fails, as a job stops at its first failing step.
#
# The suites from scripts/assert-koto-floor.sh on drive real koto sessions.
# koto is the one on PATH, with the directory the project tools are installed
# to (${TSUKU_HOME:-$HOME/.tsuku}/bin) ahead of it when it is there, so the
# tools are installed before this script and not in the middle of it.
#
# Usage:
#   scripts/ci/execute-suites.sh [--list]
#
# Options:
#   --list   print the suites in the order they run, one path a line, and
#            run none
#
# Exit codes:
#   0 - every suite passed
#   2 - usage error
#   otherwise, the exit status of the first suite that failed
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

SUITES='scripts/check-merged-wording_test.sh
scripts/check-merged-wording.sh
skills/execute/scripts/lead-shape-text_test.sh
skills/work-on/scripts/run-cascade_test.sh
skills/execute/scripts/assert-child-template_test.sh
skills/execute/scripts/merge-verdict_test.sh
skills/execute/scripts/merge-exec_test.sh
skills/execute/scripts/owned-pr_test.sh
skills/execute/scripts/run-id_test.sh
skills/execute/scripts/owned-pr-callers_test.sh
skills/execute/scripts/owned-ci-cancel_test.sh
skills/execute/scripts/push-and-record_test.sh
skills/execute/scripts/start-commit_test.sh
skills/execute/scripts/record-merge-verdict_test.sh
skills/execute/scripts/adopt-or-create-pr_test.sh
skills/execute/scripts/print-exit_test.sh
skills/execute/scripts/eval-gh-shim_test.sh
skills/execute/scripts/eval-koto-shim_test.sh
skills/execute/scripts/run-record_test.sh
skills/execute/scripts/build-output-end_test.sh
skills/execute/scripts/coordinated-next_test.sh
skills/execute/scripts/coordination-verdict_test.sh
skills/execute/scripts/record-coordination-verdict_test.sh
skills/execute/scripts/record-coord-setup_test.sh
skills/execute/scripts/record-coord-follow-up_test.sh
skills/execute/scripts/worktree-isolation_test.sh
skills/execute/scripts/node-cut_test.sh
skills/execute/scripts/node-push_test.sh
skills/execute/scripts/node-push-rerun-adopt_test.sh
skills/execute/scripts/child-read_test.sh
skills/execute/scripts/repo-visibility_test.sh
skills/execute/scripts/coordinated-visibility_test.sh
skills/execute/scripts/coord-merge_test.sh
skills/execute/scripts/coordinated-home-outside_test.sh
skills/execute/scripts/coordination-body_test.sh
skills/execute/scripts/coord-render_test.sh
skills/execute/scripts/merge-message_test.sh
scripts/lib/squash-message_test.sh
scripts/assert-koto-floor.sh
skills/execute/scripts/settled-branch-record_test.sh
skills/execute/scripts/execute-template-structure_test.sh
skills/execute/scripts/decide-first-routes_test.sh
skills/execute/scripts/execute-output-gates-routing_test.sh
skills/execute/scripts/shared-deferral-record_test.sh
skills/execute/scripts/ci-fix-tests_test.sh
skills/execute/scripts/shared-rerun-record_test.sh
skills/execute/scripts/execute-coordinated-structure_test.sh
skills/execute/scripts/execute-coordinated-engine_test.sh
skills/execute/scripts/execute-coordinated-move-engine_test.sh
skills/execute/scripts/execute-open_test.sh
skills/execute/scripts/terminal-retention_test.sh
skills/execute/scripts/drift-facts_test.sh'

case "${1:-}" in
    "") ;;
    --list) printf '%s\n' "$SUITES"; exit 0 ;;
    *) echo "execute-suites: unknown argument: $1" >&2; echo "usage: execute-suites.sh [--list]" >&2; exit 2 ;;
esac

TOOLS_BIN="${TSUKU_HOME:-${HOME:-}/.tsuku}/bin"
[ -d "$TOOLS_BIN" ] && PATH="$TOOLS_BIN:$PATH"

while IFS= read -r SUITE; do
    echo "--- $SUITE"
    # Not from this loop's input: a suite that read it would eat the list.
    bash "$SUITE" </dev/null || exit $?
done <<EOF
$SUITES
EOF
exit 0
