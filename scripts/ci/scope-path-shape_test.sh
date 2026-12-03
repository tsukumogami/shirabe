#!/usr/bin/env bash
# scope-path-shape_test.sh -- scripts/ci/scope-path-shape.sh on throwaway
# copies of the two files it compares: it passes on the repository's own
# pair, and fails when either side drifts or can't be read.
#
# Usage: bash scripts/ci/scope-path-shape_test.sh
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
CHECK="$HERE/scope-path-shape.sh"

T=$(mktemp -d "${TMPDIR:-/tmp}/scope-path-shape-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

PASSED=0
FAILED=0
pass() { PASSED=$((PASSED + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAILED=$((FAILED + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

FORMATS=crates/shirabe-validate/src/formats.rs
CITATIONS=skills/scope/scripts/check-citations.sh

# tree <name>: a fresh copy of the two files; prints its root.
tree() {
    local root="$T/$1"
    mkdir -p "$root/$(dirname "$FORMATS")" "$root/$(dirname "$CITATIONS")" || exit 1
    cp "$REPO/$FORMATS" "$root/$FORMATS" || exit 1
    cp "$REPO/$CITATIONS" "$root/$CITATIONS" || exit 1
    printf '%s\n' "$root"
}

# run <root>: sets OUT and RC.
run() {
    OUT=$(SCOPE_PATH_SHAPE_ROOT="$1" bash "$CHECK" 2>&1)
    RC=$?
}

root=$(tree same)
run "$root"
if [ "$RC" = 0 ] && [ "$OUT" = "path shape agrees" ]; then
    pass "the repository's own pair agrees"
else
    fail "the repository's own pair agrees" "exit $RC: $OUT"
fi

# The script's copy drifts: one more directory admitted.
root=$(tree script-drift)
line=$(grep -n "^readonly DOC_PATH_RE='" "$root/$CITATIONS" | head -n 1 | cut -d: -f1)
if [ -n "$line" ]; then
    {
        head -n $((line - 1)) "$root/$CITATIONS"
        printf "readonly DOC_PATH_RE='^docs/(notes)/x\$'\n"
        tail -n +$((line + 1)) "$root/$CITATIONS"
    } >"$root/citations.new" && mv "$root/citations.new" "$root/$CITATIONS"
    run "$root"
    case "$RC:$OUT" in
        1:*"path shape drifted between formats.rs and check-citations.sh"*)
            pass "a changed DOC_PATH_RE in check-citations.sh fails, naming the drift" ;;
        *) fail "a changed DOC_PATH_RE in check-citations.sh fails, naming the drift" "exit $RC: $OUT" ;;
    esac
else
    fail "check-citations.sh has a DOC_PATH_RE line to change" "none found"
fi

# The owner drifts: its directory group loses one.
root=$(tree owner-drift)
if grep -q '(briefs|prds|designs)' "$root/$FORMATS"; then
    awk '{ if (!done && sub(/\(briefs\|prds\|designs\)/, "(briefs|prds)")) done = 1; print }' \
        "$root/$FORMATS" >"$root/formats.new" && mv "$root/formats.new" "$root/$FORMATS"
    run "$root"
    case "$RC:$OUT" in
        1:*"could not read ABSORBED_ENTRY_PATTERN"*|1:*"path shape drifted"*)
            pass "a changed pattern in formats.rs fails" ;;
        *) fail "a changed pattern in formats.rs fails" "exit $RC: $OUT" ;;
    esac
else
    fail "formats.rs has the directory group to change" "none found"
fi

# The owner can't be read at all.
root=$(tree owner-gone)
: >"$root/$FORMATS"
run "$root"
case "$RC:$OUT" in
    1:*"could not read ABSORBED_ENTRY_PATTERN from formats.rs"*)
        pass "a formats.rs with no pattern fails, saying it could not be read" ;;
    *) fail "a formats.rs with no pattern fails, saying it could not be read" "exit $RC: $OUT" ;;
esac

echo ""
echo "Results: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
