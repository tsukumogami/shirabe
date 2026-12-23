#!/usr/bin/env bash
# template-compat-table.sh -- check the coordinate template's compat table
# against the base branch's copy.
#
# skills/coordinate/koto-templates/coordinate.compat.json decides which runs
# a plugin resumes or imports (coord-log.sh provenance), so a change to the
# template's structure, or to a script its gates reach, must move it.
# scripts/check-template-compat.sh holds the rules. The judge here is the
# base's copy of that script, so a pull request can't loosen the check it is
# judged by; a base with no copy yet (the change that adds it) is judged by
# this change's own, with a notice. The table is compared with the base's
# table when the base has one.
#
# Usage: bash scripts/ci/template-compat-table.sh
#
# The base, read from the environment:
#   CI_BASE_REF  a pull request's base branch; the base is origin/<branch>
#   CI_BASE_SHA  otherwise, the commit a push replaced
# With neither, as in a local run, the base is origin/main.
#
# Needs the base in the clone (a full checkout) and koto on PATH.
#
# Exit codes: scripts/check-template-compat.sh's own (0 the table holds,
# 1 a rule fails), and 1 when no scratch directory can be made.

set -euo pipefail

if [ -n "${CI_BASE_REF:-}" ]; then
    BASE="origin/$CI_BASE_REF"
elif [ -n "${CI_BASE_SHA:-}" ]; then
    BASE=$CI_BASE_SHA
else
    BASE=origin/main
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/template-compat-table.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

JUDGE=scripts/check-template-compat.sh
ARGS=(--template skills/coordinate/koto-templates/coordinate.md)
if git cat-file -e "$BASE:scripts/check-template-compat.sh" 2>/dev/null; then
    git show "$BASE:scripts/check-template-compat.sh" >"$T/judge.sh"
    JUDGE="$T/judge.sh"
else
    echo "::notice::the base ($BASE) has no check-template-compat.sh; this change's copy judges it"
fi
if git cat-file -e "$BASE:skills/coordinate/koto-templates/coordinate.compat.json" 2>/dev/null; then
    git show "$BASE:skills/coordinate/koto-templates/coordinate.compat.json" >"$T/base-table.json"
    ARGS+=(--base-table "$T/base-table.json")
fi
bash "$JUDGE" "${ARGS[@]}"
