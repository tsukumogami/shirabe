#!/usr/bin/env bash
# check-tsuku-install-token_test.sh -- tests for
# scripts/check-tsuku-install-token.sh, the check that every workflow step
# running `tsuku install` has GITHUB_TOKEN in its step, job or workflow env.
#
# Each case writes a throwaway workflow and expects the check to pass it or to
# fail it naming the file, job and step; the last case runs the check over
# this repository's own workflows.
#
# Usage: bash scripts/check-tsuku-install-token_test.sh
# Needs mikefarah yq v4 and jq.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
CHECK="$HERE/check-tsuku-install-token.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v yq >/dev/null 2>&1 || { echo "check-tsuku-install-token_test: yq (mikefarah v4) is required" >&2; exit 1; }
command -v jq >/dev/null || { echo "check-tsuku-install-token_test: jq is required" >&2; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-tsuku-install-token-test.XXXXXX") || { echo "check-tsuku-install-token_test: no temporary directory" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

# expect <label> <want exit> <text the output must name, or ""> [<text it must not name>] -- <file>...
expect() {
    local label=$1 want=$2 text=$3 absent="" out st
    shift 3
    if [ "$1" != "--" ]; then
        absent=$1
        shift
    fi
    shift
    out=$(bash "$CHECK" "$@" 2>&1)
    st=$?
    if [ "$st" -ne "$want" ]; then
        fail "$label: exit $st, want $want; output: $out"
    elif [ -n "$text" ] && ! grep -qF -- "$text" <<< "$out"; then
        fail "$label: output does not name '$text': $out"
    elif [ -n "$absent" ] && grep -qF -- "$absent" <<< "$out"; then
        fail "$label: output names '$absent': $out"
    else
        pass "$label"
    fi
}

TOKEN='${{ secrets.GITHUB_TOKEN }}'

cat > "$T/step.yml" <<EOF
name: fixture
on: pull_request
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Install tools
        env:
          GITHUB_TOKEN: $TOKEN
        run: tsuku install -y
EOF
expect "token in the step env passes" 0 "" -- "$T/step.yml"

cat > "$T/job.yml" <<EOF
name: fixture
on: pull_request
jobs:
  build:
    runs-on: ubuntu-latest
    env:
      GITHUB_TOKEN: $TOKEN
    steps:
      - name: Install tools
        run: tsuku install -y
EOF
expect "token in the job env passes" 0 "" -- "$T/job.yml"

cat > "$T/workflow.yml" <<EOF
name: fixture
on: pull_request
env:
  GITHUB_TOKEN: $TOKEN
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - name: Install tools
        run: |
          set -euo pipefail
          tsuku install -y "tsukumogami/niwa@\$v"
EOF
expect "token in the workflow env passes" 0 "" -- "$T/workflow.yml"

cat > "$T/missing.yml" <<'EOF'
name: fixture
on: pull_request
jobs:
  build:
    runs-on: ubuntu-latest
    env:
      OTHER: x
    steps:
      - name: Install tools
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
        run: tsuku install -y
EOF
expect "no token in any scope fails, naming file, job and step" 1 'missing.yml: job build: step "Install tools"' -- "$T/missing.yml"

cat > "$T/noinstall.yml" <<'EOF'
name: fixture
on: pull_request
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Test
        run: bash scripts/run-tests.sh
      - uses: some/action@v1
        with:
          run: tsuku install -y
EOF
expect "a file with no tsuku install step passes" 0 "" -- "$T/noinstall.yml"

cat > "$T/otherjob.yml" <<EOF
name: fixture
on: pull_request
jobs:
  covered:
    runs-on: ubuntu-latest
    env:
      GITHUB_TOKEN: $TOKEN
    steps:
      - name: Install covered
        run: tsuku install -y
  uncovered:
    runs-on: ubuntu-latest
    steps:
      - name: Install uncovered
        run: tsuku install -y
EOF
expect "a token in another job does not cover the step" 1 'job uncovered: step "Install uncovered"' 'job covered:' -- "$T/otherjob.yml"

cat > "$T/comment.yml" <<'EOF'
name: fixture
on: pull_request
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - name: Check the tool
        run: |
          # fails here if tsuku install picked an old release
          niwa version
EOF
expect "a shell comment naming tsuku install is not an install" 0 "" -- "$T/comment.yml"

cat > "$T/empty.yml" <<'EOF'
name: fixture
on: pull_request
jobs:
  build:
    runs-on: ubuntu-latest
    env:
      GITHUB_TOKEN: ""
    steps:
      - name: Install tools
        run: tsuku install -y
EOF
expect "an empty GITHUB_TOKEN does not count" 1 'job build: step "Install tools"' -- "$T/empty.yml"

cat > "$T/expr.yml" <<'EOF'
name: fixture
on: pull_request
jobs:
  build:
    runs-on: ubuntu-latest
    env: ${{ fromJSON(vars.JOB_ENV) }}
    steps:
      - name: Install tools
        run: tsuku install -y
EOF
expect "an expression env is not read as setting the token" 1 'job build: step "Install tools"' -- "$T/expr.yml"

cat > "$T/unnamed.yml" <<'EOF'
name: fixture
on: pull_request
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: tsuku install -y
      - id: second
        run: ~/.tsuku/bin/tsuku install -y tsukumogami/niwa
EOF
expect "an unnamed step is named by its position" 1 'job build: step "step 2"' -- "$T/unnamed.yml"
expect "a step with only an id is named by it" 1 'job build: step "second"' -- "$T/unnamed.yml"

expect "of two files only the bad one is named" 1 'missing.yml: job build' 'step.yml' -- "$T/step.yml" "$T/missing.yml"

printf 'jobs: [unclosed\n' > "$T/broken.yml"
expect "an unreadable workflow exits 2" 2 "could not read" -- "$T/broken.yml"

# The default run reads every workflow under the root's .github/workflows.
mkdir -p "$T/tree/.github/workflows"
cp "$T/job.yml" "$T/tree/.github/workflows/good.yml"
cp "$T/missing.yml" "$T/tree/.github/workflows/bad.yaml"
out=$(CHECK_TSUKU_INSTALL_TOKEN_ROOT="$T/tree" bash "$CHECK" 2>&1)
st=$?
if [ "$st" -eq 1 ] && grep -qF '.github/workflows/bad.yaml: job build' <<< "$out" && ! grep -qF 'good.yml' <<< "$out"; then
    pass "the default run reads .yml and .yaml under the root"
else
    fail "the default run reads .yml and .yaml under the root: exit $st; output: $out"
fi

expect "this repository's workflows pass" 0 "" -- "$HERE"/../.github/workflows/*.yml

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
