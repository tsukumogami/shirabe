#!/usr/bin/env bash
#
# validate-changed-docs.sh - run `shirabe validate` on the files a pull
# request adds or changes
#
# The "Validate changed docs" step of .github/workflows/validate-docs.yml as
# one script: the files added, copied, modified or renamed between the base
# and HEAD, fixtures aside, handed to one `shirabe validate` call, whose exit
# status is this script's.
#
# Usage:
#   scripts/ci/validate-changed-docs.sh
#
# Environment:
#   BASE_SHA          the base to compare with (see scripts/ci/diff-base.sh)
#   REPO_VISIBILITY   public or private, passed as --visibility (default
#                     public)
#   CUSTOM_STATUSES   passed as --custom-statuses when not empty
#   SHIRABE_BIN       the shirabe to run (default: target/release/shirabe
#                     when it is there, else the one on PATH)
#
# Exit codes:
#   0 - no file changed, or every changed file is valid
#   2 - no base to compare with
#   otherwise, the exit status of `shirabe validate` (127 with no shirabe to
#   run, as in the step)
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)

BASE=$("$SCRIPT_DIR/diff-base.sh") || exit 2
SHIRABE=${SHIRABE_BIN:-}
if [ -z "$SHIRABE" ]; then
    if [ -x target/release/shirabe ]; then SHIRABE=target/release/shirabe; else SHIRABE=shirabe; fi
fi

FILES=$(git diff --name-only --diff-filter=ACMR "$BASE"...HEAD \
    | grep -vE '(^|/)(evals|tests)/fixtures/' || true)

if [ -z "$FILES" ]; then
    echo "::notice::No doc files changed in this PR"
    exit 0
fi

# One argument per changed file. The step this replaces left $FILES unquoted,
# so a path with a space reached the validator as two; here it stays one.
set --
while IFS= read -r FILE; do
    [ -n "$FILE" ] && set -- "$@" "$FILE"
done <<EOF
$FILES
EOF

if [ -n "${CUSTOM_STATUSES:-}" ]; then
    "$SHIRABE" validate --visibility="${REPO_VISIBILITY:-public}" --custom-statuses="$CUSTOM_STATUSES" "$@"
else
    "$SHIRABE" validate --visibility="${REPO_VISIBILITY:-public}" "$@"
fi
