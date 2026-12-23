#!/usr/bin/env bash
#
# create-issue_test.sh - Tests for create-issue.sh's --repo option
#
# Runs create-issue.sh against a stubbed `gh` on PATH that records its argv
# and answers `issue create` with an issue URL. No GitHub call is made.
#
# Usage:
#   bash create-issue_test.sh
#
# Exit codes:
#   0 - All tests passed
#   1 - One or more tests failed

set -euo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CREATE="$SCRIPT_DIR/create-issue.sh"
PASS_COUNT=0
FAIL_COUNT=0

TEST_DIR=$(mktemp -d)
ktg_on_exit 'rm -rf "$TEST_DIR"'

STUB_DIR="$TEST_DIR/bin"
mkdir -p "$STUB_DIR"
cat > "$STUB_DIR/gh" <<'EOF'
#!/usr/bin/env bash
# One line per call: the argv joined by tabs, then GH_REPO as the stub saw it.
{ printf '%s\t' "$@"; printf 'GH_REPO=%s\n' "${GH_REPO:-}"; } >> "$GH_LOG"
if [[ "${1:-} ${2:-}" == "issue create" ]]; then
    echo "https://github.com/acme/widgets/issues/17"
fi
exit 0
EOF
chmod +x "$STUB_DIR/gh"

BODY="$TEST_DIR/body.md"
printf 'The task text.\n' > "$BODY"

pass() { echo "PASS: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

# run <log> <args...>: run create-issue.sh with the stub first on PATH; the
# exit code lands in RC, stdout in OUT, stderr in ERR_FILE.
ERR_FILE="$TEST_DIR/stderr"
run() {
    local log="$1"
    shift
    : > "$log"
    RC=0
    OUT=$(GH_LOG="$log" PATH="$STUB_DIR:$PATH" bash "$CREATE" "$@" 2> "$ERR_FILE") || RC=$?
}

# --- --repo is passed through to gh issue create ---
LOG="$TEST_DIR/repo.log"
run "$LOG" --file "$BODY" --title "feat: a task" --repo acme/widgets
create_line=$(grep -m1 $'^issue\tcreate\t' "$LOG" || true)
if [[ "$RC" -eq 0 && "$OUT" == "17" ]] && [[ "$create_line" == *$'\t--repo\tacme/widgets\t'* ]]; then
    pass "--repo acme/widgets reaches gh issue create"
else
    fail "--repo acme/widgets reaches gh issue create (rc=$RC out=$OUT call=$create_line)"
fi

# --- without --repo the call is unchanged ---
LOG="$TEST_DIR/norepo.log"
run "$LOG" --file "$BODY" --title "feat: a task"
create_line=$(grep -m1 $'^issue\tcreate\t' "$LOG" || true)
expected=$'issue\tcreate\t--title\tfeat: a task\t--body\tThe task text.\tGH_REPO='
if [[ "$RC" -eq 0 && "$create_line" == "$expected" ]]; then
    pass "without --repo the gh issue create call is unchanged"
else
    fail "without --repo the gh issue create call is unchanged (rc=$RC call=$create_line)"
fi

# --- a malformed --repo is a usage error with no gh call ---
for bad in widgets "acme/widgets/extra" "acme/.." "-acme/widgets" "acme/wid gets" ""; do
    LOG="$TEST_DIR/bad.log"
    run "$LOG" --file "$BODY" --title "feat: a task" --repo "$bad"
    if [[ "$RC" -eq 2 && ! -s "$LOG" ]]; then
        pass "--repo '$bad' is a usage error with no gh call"
    else
        fail "--repo '$bad' is a usage error with no gh call (rc=$RC, gh calls: $(wc -l < "$LOG" | tr -d ' '))"
    fi
done

# --- --repo with no value is a usage error with no gh call ---
LOG="$TEST_DIR/novalue.log"
run "$LOG" --file "$BODY" --title "feat: a task" --repo
if [[ "$RC" -eq 2 && ! -s "$LOG" ]]; then
    pass "--repo with no value is a usage error with no gh call"
else
    fail "--repo with no value is a usage error with no gh call (rc=$RC)"
fi

# --- the complexity label follows --repo ---
LOG="$TEST_DIR/label.log"
run "$LOG" --file "$BODY" --title "feat: a task" --repo acme/widgets --complexity testable
label_line=$(grep -m1 $'^issue\tedit\t' "$LOG" || true)
if [[ "$RC" -eq 0 && "$label_line" == *"GH_REPO=acme/widgets" ]]; then
    pass "the complexity label is applied in --repo's repository"
else
    fail "the complexity label is applied in --repo's repository (rc=$RC call=$label_line)"
fi

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[[ "$FAIL_COUNT" -eq 0 ]]
