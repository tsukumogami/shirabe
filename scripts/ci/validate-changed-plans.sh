#!/usr/bin/env bash
#
# validate-changed-plans.sh - run both `shirabe validate` checks on each PLAN
# document a pull request changes
#
# The "Validate changed PLAN docs" step of
# .github/workflows/check-plan-docs.yml as one script. For each
# docs/plans/PLAN-*.md that differs between the base and HEAD and is still a
# file, it runs `shirabe validate <plan>` and
# `shirabe validate --lifecycle-chain <plan>`, goes on after a failure so
# every changed PLAN is reported, and fails when any call failed.
#
# Usage:
#   scripts/ci/validate-changed-plans.sh
#
# Environment:
#   BASE_SHA          the base to compare with (see scripts/ci/diff-base.sh)
#   REPO_VISIBILITY   public or private, passed as --visibility (default
#                     public)
#   SHIRABE_BIN       the shirabe to run (default: target/release/shirabe
#                     when it is there, else the one on PATH)
#
# Exit codes:
#   0 - no PLAN changed, or every changed PLAN passed both checks
#   1 - a check failed on a changed PLAN, which is also what a missing
#       shirabe ends in, as it did in the step
#   2 - no base to compare with
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)

BASE=$("$SCRIPT_DIR/diff-base.sh") || exit 2
SHIRABE=${SHIRABE_BIN:-}
if [ -z "$SHIRABE" ]; then
    if [ -x target/release/shirabe ]; then SHIRABE=target/release/shirabe; else SHIRABE=shirabe; fi
fi

PLANS=$(git diff --name-only "$BASE"...HEAD -- 'docs/plans/PLAN-*.md') \
    || { echo "validate-changed-plans: could not list the changed PLAN documents" >&2; exit 2; }

FAILED=0
while IFS= read -r PLAN; do
    if [ -n "$PLAN" ] && [ -f "$PLAN" ]; then
        echo "Validating: $PLAN"
        "$SHIRABE" validate "$PLAN" --visibility="${REPO_VISIBILITY:-public}" || FAILED=1
        "$SHIRABE" validate --lifecycle-chain "$PLAN" --visibility="${REPO_VISIBILITY:-public}" || FAILED=1
    fi
done <<EOF
$PLANS
EOF
exit "$FAILED"
