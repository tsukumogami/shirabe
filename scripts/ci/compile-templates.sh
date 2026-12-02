#!/usr/bin/env bash
#
# compile-templates.sh - compile every koto template in the tree
#
# The "Validate all koto templates" step of
# .github/workflows/validate-templates.yml as one script. It compiles each
# `*.md` under a koto-templates directory, the `*.mermaid.md` diagrams aside,
# goes on after a failure so every template is reported, and fails when any
# did not compile.
#
# Usage:
#   scripts/ci/compile-templates.sh
#
# koto is the one on PATH, with the directory the project tools are installed
# to (${TSUKU_HOME:-$HOME/.tsuku}/bin) ahead of it when it is there.
#
# Exit codes:
#   0 - every template compiled
#   1 - one template or more did not compile, which is also what a missing
#       koto ends in, as it did in the step
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

TOOLS_BIN="${TSUKU_HOME:-${HOME:-}/.tsuku}/bin"
[ -d "$TOOLS_BIN" ] && PATH="$TOOLS_BIN:$PATH"

FAILED=0
while IFS= read -r TEMPLATE; do
    [ -n "$TEMPLATE" ] || continue
    echo "Compiling $TEMPLATE..."
    if koto template compile "$TEMPLATE"; then
        echo "  OK"
    else
        echo "  FAILED"
        FAILED=1
    fi
done <<EOF
$(find . -path '*/koto-templates/*.md' -not -name '*.mermaid.md' -type f)
EOF
exit "$FAILED"
