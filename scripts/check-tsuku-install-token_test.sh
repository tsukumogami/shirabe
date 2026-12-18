#!/usr/bin/env bash
# check-tsuku-install-token_test.sh -- tests for
# scripts/check-tsuku-install-token.sh, the check that keeps CI tool
# downloads on the retrying path: no setup-tsuku use outside the two shared
# actions, no `tsuku install` outside retry-download.sh, and GITHUB_TOKEN in
# scope for every `tsuku install`.
#
# Each case writes a throwaway workflow or action and expects the check to
# pass it or to fail it naming the file and line. The three drift fixtures (a
# bare `tsuku install` in a workflow, a bare setup-tsuku use in a workflow, a
# composite action's `tsuku install` without the token) each fail, then pass
# once reverted. A PATH without yq or jq, and a file that can't be parsed,
# exit 2. The last case runs the check over this repository's own tree.
#
# Usage: bash scripts/check-tsuku-install-token_test.sh
# Needs mikefarah yq v4 and jq.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
# The fixtures name koto as a tool to install; nothing here runs it, but the
# guard keeps any later case that does off the caller's koto store.
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
CHECK="$HERE/check-tsuku-install-token.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v yq >/dev/null 2>&1 || { echo "check-tsuku-install-token_test: yq (mikefarah v4) is required" >&2; exit 1; }
command -v jq >/dev/null || { echo "check-tsuku-install-token_test: jq is required" >&2; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-tsuku-install-token-test.XXXXXX") || { echo "check-tsuku-install-token_test: no temporary directory" >&2; exit 1; }
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
ktg_on_exit cleanup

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

# expect_tree <label> <tree> <want exit> <text>: the default run on a tree.
expect_tree() {
    local label=$1 tree=$2 want=$3 text=$4 out st
    out=$(CHECK_TSUKU_INSTALL_TOKEN_ROOT="$tree" bash "$CHECK" 2>&1)
    st=$?
    if [ "$st" -ne "$want" ]; then
        fail "$label: exit $st, want $want; output: $out"
    elif [ -n "$text" ] && ! grep -qF -- "$text" <<< "$out"; then
        fail "$label: output does not name '$text': $out"
    elif [ -z "$text" ] && [ -n "$out" ]; then
        fail "$label: printed: $out"
    else
        pass "$label"
    fi
}

TOKEN='${{ github.token }}'
HELPER='$GITHUB_WORKSPACE/.github/actions/setup-suites/retry-download.sh --tool koto --version latest --'
SETUP_TSUKU='tsukumogami/tsuku/.github/actions/setup-tsuku@2e84519be265180b1fb32493e31915cdfcae73fc'

# -- the token ---------------------------------------------------------------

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
        run: $HELPER tsuku install -y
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
        run: $HELPER tsuku install -y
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
          . .github/actions/setup-suites/retry-download.sh
          retry_download niwa "\$v" tsuku install -y "tsukumogami/niwa@\$v"
EOF
expect "token in the workflow env passes" 0 "" -- "$T/workflow.yml"

cat > "$T/missing.yml" <<EOF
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
          GH_TOKEN: $TOKEN
        run: $HELPER tsuku install -y
EOF
expect "no token in any scope fails, naming file and line" 1 'missing.yml:12: tsuku install with no GITHUB_TOKEN in its step, job or workflow env (job build, step "Install tools")' -- "$T/missing.yml"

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
        run: $HELPER tsuku install -y
  uncovered:
    runs-on: ubuntu-latest
    steps:
      - name: Install uncovered
        run: $HELPER tsuku install -y
EOF
expect "a token in another job does not cover the step" 1 'job uncovered, step "Install uncovered"' 'job covered,' -- "$T/otherjob.yml"

cat > "$T/empty.yml" <<EOF
name: fixture
on: pull_request
jobs:
  build:
    runs-on: ubuntu-latest
    env:
      GITHUB_TOKEN: ""
    steps:
      - name: Install tools
        run: $HELPER tsuku install -y
EOF
expect "an empty GITHUB_TOKEN does not count" 1 'no GITHUB_TOKEN' -- "$T/empty.yml"

cat > "$T/expr.yml" <<EOF
name: fixture
on: pull_request
jobs:
  build:
    runs-on: ubuntu-latest
    env: \${{ fromJSON(vars.JOB_ENV) }}
    steps:
      - name: Install tools
        run: $HELPER tsuku install -y
EOF
expect "an expression env is not read as setting the token" 1 'no GITHUB_TOKEN' -- "$T/expr.yml"

# -- what is not an install ----------------------------------------------------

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

# -- the helper ----------------------------------------------------------------

cat > "$T/unnamed.yml" <<EOF
name: fixture
on: pull_request
env:
  GITHUB_TOKEN: $TOKEN
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: tsuku install -y
      - id: second
        run: ~/.tsuku/bin/tsuku install -y tsukumogami/niwa
EOF
expect "an unnamed step is named by its position" 1 'unnamed.yml:10: tsuku install not run through retry-download.sh (job build, step "step 2")' -- "$T/unnamed.yml"
expect "a step with only an id is named by it" 1 'unnamed.yml:12: tsuku install not run through retry-download.sh (job build, step "second")' -- "$T/unnamed.yml"

expect "of two files only the bad one is named" 1 'missing.yml:12' 'step.yml' -- "$T/step.yml" "$T/missing.yml"

# -- the three drift fixtures, each failing and then passing once reverted -----

new_tree() {
    local t="$T/$1"
    mkdir -p "$t/.github/workflows" "$t/.github/actions/setup-suites" "$t/.github/actions/setup-floor-koto"
    cat > "$t/.github/actions/setup-suites/action.yml" <<EOF
name: Set up the suite tools
runs:
  using: composite
  steps:
    - name: Install tsuku
      uses: $SETUP_TSUKU
      env:
        GITHUB_TOKEN: $TOKEN
    - name: Install the newest koto
      shell: bash
      env:
        GITHUB_TOKEN: $TOKEN
      run: |
        . "\$GITHUB_ACTION_PATH/retry-download.sh"
        retry_download koto latest tsuku install -y
EOF
    cat > "$t/.github/actions/setup-floor-koto/action.yml" <<EOF
name: Set up koto at the floor
runs:
  using: composite
  steps:
    - name: Install tsuku
      uses: $SETUP_TSUKU
EOF
    cat > "$t/.github/workflows/ci.yml" <<EOF
name: CI
on: pull_request
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Set up
        uses: ./.github/actions/setup-suites
        with:
          koto: 'true'
EOF
    printf '%s\n' "$t"
}

t=$(new_tree clean)
expect_tree "a clean tree passes and prints nothing" "$t" 0 ""

# A bare tsuku install step in a workflow, with the token: only the helper is missing.
t=$(new_tree bare-install)
cat > "$t/.github/workflows/bare.yml" <<EOF
name: Bare
on: pull_request
env:
  GITHUB_TOKEN: $TOKEN
jobs:
  b:
    runs-on: ubuntu-latest
    steps:
      - name: Install niwa
        run: |
          set -e
          tsuku   install -y tsukumogami/niwa
EOF
expect_tree "a bare tsuku install in a workflow fails with its file and line" "$t" 1 \
    ".github/workflows/bare.yml:12: tsuku install not run through retry-download.sh"
sed 's|tsuku   install -y tsukumogami/niwa|"$GITHUB_WORKSPACE/.github/actions/setup-suites/retry-download.sh" --tool tsukumogami/niwa --version latest -- tsuku install -y tsukumogami/niwa|' \
    "$t/.github/workflows/bare.yml" > "$T/bare.yml" && mv "$T/bare.yml" "$t/.github/workflows/bare.yml"
expect_tree "the bare tsuku install, routed through the helper, passes" "$t" 0 ""

# A bare setup-tsuku use in a workflow.
t=$(new_tree bare-setup)
cat > "$t/.github/workflows/setup.yml" <<EOF
name: Setup
on: pull_request
jobs:
  s:
    runs-on: ubuntu-latest
    steps:
      - name: Install tsuku
        uses: $SETUP_TSUKU
EOF
expect_tree "a bare setup-tsuku use in a workflow fails with its file and line" "$t" 1 \
    ".github/workflows/setup.yml:8: setup-tsuku used outside the setup-suites and setup-floor-koto actions"
cat > "$t/.github/workflows/setup.yml" <<'EOF'
name: Setup
on: pull_request
jobs:
  s:
    runs-on: ubuntu-latest
    steps:
      - name: Install tsuku
        uses: ./.github/actions/setup-suites
        with:
          tsuku: 'true'
EOF
expect_tree "the setup-tsuku use, moved into setup-suites, passes" "$t" 0 ""

# A tsuku install without GITHUB_TOKEN inside a composite action. A workflow's
# token doesn't reach an action's step, so the step must carry its own.
t=$(new_tree action-no-token)
cat > "$t/.github/actions/setup-suites/action.yml" <<'EOF'
name: Set up the suite tools
runs:
  using: composite
  steps:
    - name: Install the newest koto
      shell: bash
      run: |
        . "$GITHUB_ACTION_PATH/retry-download.sh"
        retry_download koto latest tsuku install -y
EOF
expect_tree "a composite action's tsuku install without the token fails with its file and line" "$t" 1 \
    ".github/actions/setup-suites/action.yml:9: tsuku install with no GITHUB_TOKEN in its step, job or workflow env"
cat > "$t/.github/actions/setup-suites/action.yml" <<EOF
name: Set up the suite tools
runs:
  using: composite
  steps:
    - name: Install the newest koto
      shell: bash
      env:
        GITHUB_TOKEN: $TOKEN
      run: |
        . "\$GITHUB_ACTION_PATH/retry-download.sh"
        retry_download koto latest tsuku install -y
EOF
expect_tree "the composite action's step, given the token, passes" "$t" 0 ""

# setup-tsuku in another composite action is outside the two shared ones.
t=$(new_tree other-action)
mkdir -p "$t/.github/actions/other"
cat > "$t/.github/actions/other/action.yml" <<EOF
name: Other
runs:
  using: composite
  steps:
    - uses: $SETUP_TSUKU
EOF
expect_tree "setup-tsuku in any other action fails" "$t" 1 \
    ".github/actions/other/action.yml:5: setup-tsuku used outside the setup-suites and setup-floor-koto actions"

# -- the allowlist -------------------------------------------------------------

if awk '/^ALLOWLIST=\($/ { open = 1; next } open && /^\)$/ { exit found ? 1 : 0 } open { found = 1 }' "$CHECK"; then
    pass "the allowlist exists and is empty"
else
    fail "the allowlist in $CHECK is missing or holds an entry"
fi

# An allowlisted triple is skipped. The allowlist is in the script, so the
# case runs a copy with one entry added.
t=$(new_tree allowlisted)
cp "$T/bare-install/.github/workflows/bare.yml" "$t/.github/workflows/bare.yml"
sed 's|"$GITHUB_WORKSPACE/.github/actions/setup-suites/retry-download.sh" --tool tsukumogami/niwa --version latest -- ||' \
    "$t/.github/workflows/bare.yml" > "$T/bare.yml" && mv "$T/bare.yml" "$t/.github/workflows/bare.yml"
mkdir -p "$T/allow/scripts"
awk '{ print } /^ALLOWLIST=\($/ { print "    \".github/workflows/bare.yml b Install niwa\"" }' "$CHECK" > "$T/allow/scripts/check-tsuku-install-token.sh"
out=$(CHECK_TSUKU_INSTALL_TOKEN_ROOT="$t" bash "$T/allow/scripts/check-tsuku-install-token.sh" 2>&1)
st=$?
if [ "$st" -eq 0 ] && [ -z "$out" ]; then
    pass "an allowlisted triple is skipped"
else
    fail "an allowlisted triple is skipped: exit $st; output: $out"
fi

# -- exit 2 ------------------------------------------------------------------

printf 'jobs: [unclosed\n' > "$T/broken.yml"
expect "an unreadable workflow exits 2" 2 "could not read" -- "$T/broken.yml"

# yq or jq missing exits 2. The PATH holds links to every program the check
# needs except the one taken away.
make_path() {
    local dir="$T/path-$1" prog
    mkdir -p "$dir"
    for prog in bash mktemp rm find sort head grep dirname yq jq; do
        [ "$prog" = "$1" ] && continue
        ln -sf "$(command -v "$prog")" "$dir/$prog"
    done
    printf '%s\n' "$dir"
}
t=$(new_tree no-tools)
for missing in yq jq; do
    dir=$(make_path "$missing")
    out=$(CHECK_TSUKU_INSTALL_TOKEN_ROOT="$t" PATH="$dir" "$dir/bash" "$CHECK" 2>&1)
    st=$?
    if [ "$st" -eq 2 ] && grep -qF "$missing" <<< "$out"; then
        pass "a missing $missing exits 2, naming it"
    else
        fail "a missing $missing exits 2: exit $st; output: $out"
    fi
done

# -- the default run -----------------------------------------------------------

# It reads every workflow, .yml and .yaml, and every action under the root.
t=$(new_tree default-run)
cp "$T/job.yml" "$t/.github/workflows/good.yml"
cp "$T/missing.yml" "$t/.github/workflows/bad.yaml"
expect_tree "the default run reads .yml and .yaml under the root" "$t" 1 ".github/workflows/bad.yaml:12"

out=$(bash "$CHECK" 2>&1)
st=$?
if [ "$st" -eq 0 ] && [ -z "$out" ]; then
    pass "this repository's workflows and actions pass"
else
    fail "this repository's workflows and actions pass: exit $st; output: $out"
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
