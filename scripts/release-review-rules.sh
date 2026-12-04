#!/usr/bin/env bash
#
# release-review-rules.sh - check that shirabe's own review-level rules still
# hold the engine class before a release
#
# The shipped rules, skills/work-on/references/review-level-rules.tsv, carry
# no engine lines: the scripts shirabe's koto templates run are named in
# shirabe's own local file, .claude/shirabe-extensions/review-level-rules.tsv,
# which review-level.sh reads at the default-branch tip and appends to the
# shipped file. A release cut from a tree that lost that file, or lost lines
# from it, would let a change to one of those scripts take a light review.
# This check reads both files as committed at HEAD, never the working tree,
# and fails unless:
#
#   - the local file is committed at HEAD;
#   - `review-level.sh rules --check` accepts it against HEAD's shipped file;
#   - it holds the rule `rule full class:engine` and at least one
#     `class engine` line;
#   - every `class engine` line, and the step-agent-handoff `class template`
#     line, that the shipped file had at RELEASE_LAST_TAG and no longer has
#     at HEAD is in the local file.
#
# On success it prints one line:
#
#   review-level rules: <n> engine lines in .claude/shirabe-extensions/review-level-rules.tsv
#
# Declared as a release check in .claude/shirabe-extensions/release.md. It
# reads git objects and writes nothing in the repository, so it runs the same
# under RELEASE_DRY_RUN=1. Its scratch copies live in a temporary directory
# removed on exit.
#
# Usage:
#   scripts/release-review-rules.sh [<repository root>]
#
# The root defaults to the repository this script is in.
#
# Environment:
#   RELEASE_LAST_TAG   the previous release's tag (vX.Y.Z), or empty for a
#                      first release, when no line is compared
#
# Exit codes:
#   0 -- the local file holds the engine class; the line is printed
#   1 -- a file isn't committed at HEAD, the local file fails the check, or a
#        line is missing; each reason, and each missing line, is on stderr
#   2 -- a usage error, or a RELEASE_LAST_TAG that isn't vX.Y.Z
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -euo pipefail

SHIPPED=skills/work-on/references/review-level-rules.tsv
LOCAL=.claude/shirabe-extensions/review-level-rules.tsv
HANDOFF_LINE=$(printf 'class\ttemplate\tskills/execute/references/step-agent-handoff.md')

die() {
    echo "release-review-rules: $*" >&2
    exit 1
}

case "$#" in
    0) ROOT=$(cd "$(dirname "$0")/.." && pwd) ;;
    1) ROOT=$1 ;;
    *)
        echo "usage: scripts/release-review-rules.sh [<repository root>]" >&2
        exit 2
        ;;
esac

LAST_TAG=${RELEASE_LAST_TAG:-}
case "$LAST_TAG" in
    "") ;;
    *)
        if ! grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$' <<<"$LAST_TAG"; then
            echo "release-review-rules: RELEASE_LAST_TAG [$LAST_TAG] isn't vX.Y.Z" >&2
            exit 2
        fi
        ;;
esac

[ -d "$ROOT" ] || die "no directory at $ROOT"
git -C "$ROOT" rev-parse --verify -q HEAD >/dev/null || die "$ROOT has no HEAD commit"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/release-review-rules.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

# at <rev> <path> <out>: the file as committed at <rev>; 1 when it isn't there.
at() {
    git -C "$ROOT" cat-file -e "$1:$2" 2>/dev/null || return 1
    git -C "$ROOT" show "$1:$2" > "$3"
}

at HEAD "$SHIPPED" "$TMP/shipped" || die "$SHIPPED isn't committed at HEAD"
at HEAD "$LOCAL" "$TMP/local" || die "$LOCAL isn't committed at HEAD"

# The check runs this tree's review-level.sh against the files as committed:
# REVIEW_LEVEL_RULES points it at HEAD's shipped file.
RL="$ROOT/skills/work-on/scripts/review-level.sh"
[ -f "$RL" ] || die "no review-level.sh at $RL"
if ! REVIEW_LEVEL_RULES="$TMP/shipped" bash "$RL" rules --check "$TMP/local" >"$TMP/check.out" 2>&1; then
    sed 's/^/  /' "$TMP/check.out" >&2
    die "review-level.sh rules --check refuses $LOCAL as committed at HEAD"
fi

# rows <file> <kind> <name>: the file's records of that kind and name, each
# with its fields joined by one tab and comments and blank lines dropped.
rows() {
    awk -F '\t' -v k="$2" -v n="$3" '
        /^[[:space:]]*#/ || NF == 0 { next }
        { sub(/\r$/, "") }
        $1 == k && $2 == n { print }
    ' "$1"
}

failed=0
if ! rows "$TMP/local" rule full | awk -F '\t' '$3 == "class:engine" { found = 1 } END { exit found ? 0 : 1 }'; then
    echo "release-review-rules: $LOCAL has no \`rule full class:engine\`" >&2
    failed=1
fi
rows "$TMP/local" class engine > "$TMP/local_engine"
count=$(grep -c . "$TMP/local_engine" || true)
if [ "$count" = 0 ]; then
    echo "release-review-rules: $LOCAL has no \`class engine\` line" >&2
    failed=1
fi

if [ -n "$LAST_TAG" ]; then
    git -C "$ROOT" rev-parse --verify -q "refs/tags/$LAST_TAG^{commit}" >/dev/null ||
        die "RELEASE_LAST_TAG $LAST_TAG isn't a tag in $ROOT"
    at "$LAST_TAG" "$SHIPPED" "$TMP/tagged" || die "$SHIPPED isn't committed at $LAST_TAG"
    # The lines the tag's shipped file had that must not be lost: its engine
    # lines and the step-agent-handoff template line.
    {
        rows "$TMP/tagged" class engine
        rows "$TMP/tagged" class template | grep -Fx "$HANDOFF_LINE" || true
    } > "$TMP/owed"
    rows "$TMP/shipped" class engine > "$TMP/head_rows"
    rows "$TMP/shipped" class template >> "$TMP/head_rows"
    rows "$TMP/local" class template > "$TMP/local_rows"
    cat "$TMP/local_engine" >> "$TMP/local_rows"
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        grep -Fxq -- "$line" "$TMP/head_rows" && continue
        grep -Fxq -- "$line" "$TMP/local_rows" && continue
        printf 'release-review-rules: %s had this line at %s and neither file has it at HEAD: %s\n' \
            "$SHIPPED" "$LAST_TAG" "$(printf '%s' "$line" | tr '\t' ' ')" >&2
        failed=1
    done < "$TMP/owed"
fi

[ "$failed" -eq 0 ] || exit 1
printf 'review-level rules: %s engine lines in %s\n' "$count" "$LOCAL"
