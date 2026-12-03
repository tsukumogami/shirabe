#!/usr/bin/env bash
# scope-path-shape.sh -- fail when the document path shape in
# skills/scope/scripts/check-citations.sh drifts from its owner in
# crates/shirabe-validate/src/formats.rs.
#
# The shape has one owner and two readers: check-citations.sh (the gate, the
# only site that can stop a deletion) and the validator's FC18 (the backstop).
# Neither substitutes for the other, so the string is shared rather than the
# behaviour, and this comparison keeps the copies honest. The script's copy
# admits PLAN as well, because the survivor at the terminal hop is one;
# everything else must match character for character.
#
# The test-scope-scripts@path-shape entry of scripts/ci/static-checks.list
# runs it. It needs only a checkout and sed.
#
# Usage: bash scripts/ci/scope-path-shape.sh
#
# Environment:
#   SCOPE_PATH_SHAPE_ROOT   the tree to read (the tests); default this
#                           repository
#
# Exit codes: 0 the two agree; 1 they differ, or one can't be read.
set -euo pipefail

ROOT=${SCOPE_PATH_SHAPE_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}
cd "$ROOT"

owner=$(sed -n 's/.*r"\(\^docs\/(briefs|prds|designs)[^"]*\)".*/\1/p' \
    crates/shirabe-validate/src/formats.rs | head -1)
if [ -z "$owner" ]; then
    echo "could not read ABSORBED_ENTRY_PATTERN from formats.rs" >&2
    exit 1
fi
expected="${owner/(briefs|prds|designs)/(briefs|prds|designs|plans)}"
expected="${expected/(BRIEF|PRD|DESIGN)/(BRIEF|PRD|DESIGN|PLAN)}"
actual=$(sed -n "s/^readonly DOC_PATH_RE='\(.*\)'$/\1/p" \
    skills/scope/scripts/check-citations.sh)
if [ "$actual" != "$expected" ]; then
    echo "path shape drifted between formats.rs and check-citations.sh" >&2
    echo "  formats.rs (widened): $expected" >&2
    echo "  check-citations.sh:   $actual" >&2
    exit 1
fi
echo "path shape agrees"
