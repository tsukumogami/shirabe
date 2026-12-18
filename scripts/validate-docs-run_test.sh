#!/usr/bin/env bash
# validate-docs-run_test.sh -- test harness for scripts/validate-docs-run.sh.
#
# Usage: bash scripts/validate-docs-run_test.sh
#
# Each case builds a throwaway git repository in its own temporary directory,
# commits a base and a head, and runs the script there with a stub `shirabe`
# first on PATH. The stub records each argument it gets on its own line and
# exits the code in $STUB_EXIT. The cases cover the annotation title and exit
# for validator codes 1, 2, 3 and one above 4, the notice and exit 0 for 4, a change set with no
# document (or only fixtures) that never calls the validator, a failing
# git diff, and file names that start with `-` or hold a space.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$SCRIPT_DIR/validate-docs-run.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/validate-docs-run-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
trap cleanup EXIT

mkdir "$T/bin" || exit 1
cat >"$T/bin/shirabe" <<'EOF'
#!/usr/bin/env bash
# The stub shirabe: one argument per line, then the chosen exit code.
: >"$STUB_DIR/called"
for arg in "$@"; do
    printf '%s\n' "$arg" >>"$STUB_DIR/args"
done
exit "${STUB_EXIT:-0}"
EOF
chmod +x "$T/bin/shirabe" || exit 1

# new_repo <name> <file>...: a repository whose head commit adds the files.
# Prints nothing; sets REPO, BASE and HEAD.
new_repo() {
    local name=$1
    shift
    REPO="$T/$name"
    mkdir -p "$REPO" || exit 1
    git -C "$REPO" init -q || exit 1
    git -C "$REPO" config user.email test@example.com
    git -C "$REPO" config user.name test
    git -C "$REPO" commit -q --allow-empty -m base || exit 1
    BASE=$(git -C "$REPO" rev-parse HEAD)
    local f
    for f in "$@"; do
        mkdir -p "$REPO/$(dirname -- "$f")" || exit 1
        printf 'content\n' >"$REPO/$f" || exit 1
    done
    git -C "$REPO" add -A || exit 1
    git -C "$REPO" commit -q --allow-empty -m head || exit 1
    HEAD=$(git -C "$REPO" rev-parse HEAD)
}

# run_script <stub exit> [<base> [<head>]]: runs the script in $REPO; sets
# OUT, RC and STUB_DIR.
run_script() {
    local code=$1
    local base=${2:-$BASE}
    local head=${3:-$HEAD}
    STUB_DIR="$REPO.stub"
    rm -rf "$STUB_DIR"
    mkdir -p "$STUB_DIR" || exit 1
    OUT=$(cd "$REPO" && PATH="$T/bin:$PATH" STUB_DIR="$STUB_DIR" STUB_EXIT="$code" \
        SHIRABE_VISIBILITY= CUSTOM_STATUSES= bash "$SCRIPT" "$base" "$head" 2>&1)
    RC=$?
}

# --- exit codes to annotation titles ---
new_repo titles docs/DESIGN-a.md
for pair in "2:Document violations" "3:Unreadable input" \
    "1:Validator could not run" "7:Validator could not run"; do
    code=${pair%%:*}
    title=${pair#*:}
    run_script "$code"
    if [ "$RC" -eq "$code" ] && grep -qxF "::error title=$title::shirabe validate exited $code" <<<"$OUT"; then
        pass "validator exit $code: '$title' and exit $code"
    else
        fail "validator exit $code: want '$title' and exit $code, got rc=$RC out=$OUT"
    fi
done

# Exit 4 (a document skipped, or nothing checked) is advisory.
run_script 4
if [ "$RC" -eq 0 ] && grep -qxF "::notice title=Document not checked::shirabe validate exited 4" <<<"$OUT" \
    && ! grep -q '::error' <<<"$OUT"; then
    pass "validator exit 4: 'Document not checked' notice and exit 0"
else
    fail "validator exit 4: want a 'Document not checked' notice and exit 0, got rc=$RC out=$OUT"
fi

run_script 0
if [ "$RC" -eq 0 ] && [ -e "$STUB_DIR/called" ] && ! grep -q '::error' <<<"$OUT"; then
    pass "validator exit 0: no annotation, exit 0"
else
    fail "validator exit 0: rc=$RC out=$OUT"
fi

# --- no document changed ---
new_repo empty
run_script 3
if [ "$RC" -eq 0 ] && [ ! -e "$STUB_DIR/called" ] \
    && grep -qxF "::notice::No doc files changed in this PR" <<<"$OUT"; then
    pass "empty change set: notice, exit 0, validator not called"
else
    fail "empty change set: rc=$RC called=$([ -e "$STUB_DIR/called" ] && echo yes) out=$OUT"
fi

new_repo fixtures-only skills/x/evals/fixtures/DESIGN-a.md crates/y/tests/fixtures/PLAN-b.md
run_script 3
if [ "$RC" -eq 0 ] && [ ! -e "$STUB_DIR/called" ] \
    && grep -qxF "::notice::No doc files changed in this PR" <<<"$OUT"; then
    pass "fixtures only: notice, exit 0, validator not called"
else
    fail "fixtures only: rc=$RC out=$OUT"
fi

# --- a failing git diff ---
new_repo bad-diff docs/DESIGN-a.md
run_script 0 0000000000000000000000000000000000000000
if [ "$RC" -ne 0 ] && [ ! -e "$STUB_DIR/called" ] && grep -q '^::error title=' <<<"$OUT"; then
    pass "unknown base: error annotation, non-zero exit, validator not called"
else
    fail "unknown base: rc=$RC out=$OUT"
fi

# --- names that look like flags or hold spaces ---
new_repo names "docs/--check=FC01.md" "docs/a b.md" "--check=FC02.md" docs/fixturesque.md \
    "docs/tests/fixtures/x.md"
run_script 0
ARGS=$(cat "$STUB_DIR/args" 2>/dev/null)
expected=$(printf '%s\n' validate -- "--check=FC02.md" "docs/--check=FC01.md" "docs/a b.md" \
    docs/fixturesque.md)
if [ "$ARGS" = "$expected" ]; then
    pass "odd names: each one argument after --, fixtures dropped"
else
    fail "odd names: want [$expected], got [$ARGS]"
fi

# --- visibility and custom statuses pass through ---
new_repo env docs/DESIGN-a.md
STUB_DIR="$REPO.stub"
rm -rf "$STUB_DIR"
mkdir -p "$STUB_DIR" || exit 1
OUT=$(cd "$REPO" && PATH="$T/bin:$PATH" STUB_DIR="$STUB_DIR" STUB_EXIT=0 \
    SHIRABE_VISIBILITY=public CUSTOM_STATUSES="prd/v1: [Draft]" \
    bash "$SCRIPT" "$BASE" "$HEAD" 2>&1)
ARGS=$(cat "$STUB_DIR/args" 2>/dev/null)
expected=$(printf '%s\n' validate --visibility=public "--custom-statuses=prd/v1: [Draft]" -- \
    docs/DESIGN-a.md)
if [ "$ARGS" = "$expected" ]; then
    pass "visibility and custom statuses reach the validator as flags"
else
    fail "flags: want [$expected], got [$ARGS]"
fi

# --- usage ---
OUT=$(bash "$SCRIPT" only-one 2>&1)
RC=$?
if [ "$RC" -eq 64 ]; then
    pass "one argument: usage error"
else
    fail "one argument: rc=$RC out=$OUT"
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
