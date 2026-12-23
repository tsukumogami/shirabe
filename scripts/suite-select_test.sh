#!/usr/bin/env bash
# suite-select_test.sh -- does scripts/suite-select.sh say no entry is
# selected only when path skipping worked and left every entry of the list
# skipped, and does every way it can fail say the job runs?
#
# The cases run in a throwaway git repository holding copies of the script,
# the suite runner and its library, and a two-entry list. A pull request is
# a merge commit whose first parent is the base, as the hosted checkout has
# it; a push is a commit and the commit it replaced. A last case reads
# .github/workflows/build-and-test.yml and checks that the hosted job runs
# the script first and gates every later step on its answer.
#
# Usage: suite-select_test.sh
# Exit codes: 0 all pass, 1 any failed. Without mikefarah yq v4 the workflow
# case is skipped, unless SUITE_SELECT_REQUIRE_YQ=1 says it must not be.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail
unset SUITE_JOBS SUITE_BASE SUITE_EVENT SUITE_READY SUITE_SLICE SUITE_SLICE_COSTS
unset SUITE_SIGNOFF SUITE_SIGNOFF_SHA SUITE_SIGNOFF_BASE SUITE_SIGNOFF_TOKEN SUITE_SIGNOFF_REPO
unset GITHUB_STEP_SUMMARY GITHUB_OUTPUT GITHUB_ENV GITHUB_ACTIONS EVENT_NAME PUSH_BEFORE

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/suite-select-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

# --- The fixture repository -------------------------------------------------
# The script is copied when it exists. When it doesn't, every case below runs
# a missing file and fails on its own, so each one shows what it holds.
R="$T/repo"
mkdir -p "$R/scripts/lib" "$R/scripts/ci" "$R/src" "$R/lib" "$R/docs" || exit 1
cp "$SCRIPT_DIR/run-suites.sh" "$R/scripts/" || exit 1
cp "$SCRIPT_DIR/lib/suite-run.sh" "$SCRIPT_DIR/lib/suite-slice.sh" "$SCRIPT_DIR/lib/suite-skip.sh" "$R/scripts/lib/" || exit 1
if [ -f "$SCRIPT_DIR/suite-select.sh" ]; then
    cp "$SCRIPT_DIR/suite-select.sh" "$R/scripts/"
else
    echo "note: $SCRIPT_DIR/suite-select.sh does not exist; every case runs without it"
fi
g() { git -C "$R" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }

LIST=scripts/ci/t.list
cat >"$R/$LIST" <<'EOF'
alpha | pr,push | src/** | - | true
beta | pr,push | lib/*.sh | - | true
EOF
echo base >"$R/docs/readme.txt"
echo base >"$R/src/a.c"
echo base >"$R/lib/b.sh"
g init -q
g add -A
g commit -q -m base
B=$(g rev-parse HEAD)

# change <path>...: a commit on B appending a line to each path; prints its
# id. The line is a comment, so a changed list still loads.
change() {
    g checkout -q --detach "$B" || return 1
    local p
    for p in "$@"; do
        mkdir -p "$R/$(dirname "$p")"
        echo "# change" >>"$R/$p"
        g add -- "$p" || return 1
    done
    g commit -q -m "change $*" || return 1
    g rev-parse HEAD
}

# as_pr <path>...: HEAD is the merge commit of a pull request changing the
# paths into B, so HEAD^1 is B.
as_pr() {
    local head
    head=$(change "$@") || return 1
    g checkout -q --detach "$B" || return 1
    g merge -q --no-ff -m "merge pr" "$head" || return 1
}

# as_push <path>...: HEAD is a commit on B changing the paths.
as_push() {
    change "$@" >/dev/null
}

# select_run [VAR=value]...: the script from the repository root, with a
# fresh GITHUB_OUTPUT and GITHUB_STEP_SUMMARY and the job's SUITE_EVENT and
# SUITE_READY unless a case gives its own. OUT is what it printed, RC its exit
# code.
select_run() {
    : >"$T/gh_output"
    : >"$T/gh_summary"
    OUT=$(cd "$R" && env GITHUB_OUTPUT="$T/gh_output" GITHUB_STEP_SUMMARY="$T/gh_summary" \
        SUITE_EVENT=pr SUITE_READY=1 "$@" bash scripts/suite-select.sh "$LIST" 2>&1)
    RC=$?
}
answer() { awk -F= '$1 == "any_selected" { sub(/^[^=]*=/, ""); print }' "$T/gh_output"; }

# --- Pull requests -----------------------------------------------------------
as_pr docs/other.txt
select_run EVENT_NAME=pull_request
if [ "$RC" = 0 ] && [ "$(answer)" = false ] \
    && grep -q 'skipped alpha' <<<"$OUT" && grep -q 'skipped beta' <<<"$OUT" \
    && grep -q 'No changed path reaches an entry' "$T/gh_summary" \
    && grep -q '| alpha | skipped |' "$T/gh_summary"; then
    pass "a change outside every entry's paths: none selected, and the summary says the setup was skipped"
else
    fail "outside: rc=$RC answer=[$(answer)] out=[$OUT] summary=[$(cat "$T/gh_summary")]"
fi

# The runner, on the same checkout, skips both entries too: the script and
# the runner select alike.
RUN_OUT=$(cd "$R" && env SUITE_EVENT=pr SUITE_READY=1 SUITE_BASE="$B" bash scripts/run-suites.sh --list "$LIST" 2>&1)
if grep -q 'run-suites: 0 of 2 suites ran, 2 skipped' <<<"$RUN_OUT"; then
    pass "the runner skips every entry of the same change"
else
    fail "runner agreement: out=[$RUN_OUT]"
fi

as_pr src/new.c
select_run EVENT_NAME=pull_request
if [ "$RC" = 0 ] && [ "$(answer)" = true ] && grep -q 'selected alpha' <<<"$OUT" \
    && [ ! -s "$T/gh_summary" ]; then
    pass "a change under one entry's path: selected, and nothing is written to the summary"
else
    fail "under src: rc=$RC answer=[$(answer)] out=[$OUT] summary=[$(cat "$T/gh_summary")]"
fi

as_pr "$LIST"
select_run EVENT_NAME=pull_request
if [ "$RC" = 0 ] && [ "$(answer)" = true ] \
    && grep -q "nothing is skipped: the change touches $LIST" <<<"$OUT"; then
    pass "a change to the list itself: selected, by the library's rule"
else
    fail "list change: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

as_pr scripts/run-suites.sh
select_run EVENT_NAME=pull_request
if [ "$RC" = 0 ] && [ "$(answer)" = true ] \
    && grep -q 'nothing is skipped: the change touches scripts/run-suites.sh' <<<"$OUT"; then
    pass "a change to the runner: selected, by the library's rule"
else
    fail "runner change: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

as_pr .github/workflows/x.yml
select_run EVENT_NAME=pull_request
if [ "$RC" = 0 ] && [ "$(answer)" = true ]; then
    pass "a change to a workflow file: selected"
else
    fail "workflow change: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

# --- Pushes ------------------------------------------------------------------
as_push docs/other.txt
select_run EVENT_NAME=push SUITE_EVENT=push PUSH_BEFORE="$B"
if [ "$RC" = 0 ] && [ "$(answer)" = false ]; then
    pass "a push outside every entry's paths, against PUSH_BEFORE: none selected"
else
    fail "push outside: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

as_push lib/c.sh
select_run EVENT_NAME=push SUITE_EVENT=push PUSH_BEFORE="$B"
if [ "$RC" = 0 ] && [ "$(answer)" = true ] && grep -q 'selected beta' <<<"$OUT"; then
    pass "a push under one entry's path, against PUSH_BEFORE: selected"
else
    fail "push under lib: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

# --- Nothing to compare with -------------------------------------------------
g checkout -q --detach "$B"
select_run EVENT_NAME=pull_request
if [ "$RC" = 0 ] && [ "$(answer)" = true ]; then
    pass "a pull request checkout with no merge parent: selected"
else
    fail "no merge parent: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

as_push docs/other.txt
select_run EVENT_NAME=push SUITE_EVENT=push
if [ "$RC" = 0 ] && [ "$(answer)" = true ]; then
    pass "a push with no PUSH_BEFORE: selected"
else
    fail "no PUSH_BEFORE: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

select_run EVENT_NAME=push SUITE_EVENT=push PUSH_BEFORE=0123456789abcdef0123456789abcdef01234567
if [ "$RC" = 0 ] && [ "$(answer)" = true ] && grep -q 'this clone has no commit' <<<"$OUT"; then
    pass "a base the clone lacks: selected, by the library's rule"
else
    fail "missing base: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

select_run EVENT_NAME=push SUITE_EVENT=push PUSH_BEFORE=0000000000000000000000000000000000000000
if [ "$RC" = 0 ] && [ "$(answer)" = true ]; then
    pass "a push that created the branch (an all-zero before): selected"
else
    fail "zero base: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

# --- Events path skipping doesn't decide ---------------------------------------
select_run EVENT_NAME=schedule SUITE_EVENT=push PUSH_BEFORE="$B"
if [ "$RC" = 0 ] && [ "$(answer)" = true ]; then
    pass "a scheduled run: selected"
else
    fail "schedule: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

select_run EVENT_NAME=workflow_dispatch SUITE_EVENT=dispatch PUSH_BEFORE="$B"
if [ "$RC" = 0 ] && [ "$(answer)" = true ]; then
    pass "a dispatched run: selected"
else
    fail "dispatch: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

# --- A list it can't read ------------------------------------------------------
as_pr docs/other.txt
LIST=scripts/ci/missing.list
select_run EVENT_NAME=pull_request
if [ "$RC" = 0 ] && [ "$(answer)" = true ]; then
    pass "a list that doesn't exist: selected"
else
    fail "missing list: rc=$RC answer=[$(answer)] out=[$OUT]"
fi

LIST=scripts/ci/bad.list
echo "not an entry" >"$R/$LIST"
select_run EVENT_NAME=pull_request
if [ "$RC" = 0 ] && [ "$(answer)" = true ]; then
    pass "a list the runner refuses: selected"
else
    fail "malformed list: rc=$RC answer=[$(answer)] out=[$OUT]"
fi
rm -f "$R/$LIST"
LIST=scripts/ci/t.list

# --- No GITHUB_OUTPUT ----------------------------------------------------------
OUT=$(cd "$R" && env -u GITHUB_OUTPUT -u GITHUB_STEP_SUMMARY EVENT_NAME=pull_request SUITE_EVENT=pr \
    SUITE_READY=1 bash scripts/suite-select.sh "$LIST" 2>&1)
RC=$?
OUT2=$(cd "$R" && env -u GITHUB_OUTPUT -u GITHUB_STEP_SUMMARY EVENT_NAME=pull_request SUITE_EVENT=pr \
    SUITE_READY=1 bash scripts/suite-select.sh scripts/ci/missing.list 2>&1)
RC2=$?
if [ "$RC" = 0 ] && [ "$RC2" = 0 ] && grep -q 'any_selected=false' <<<"$OUT" \
    && grep -q 'any_selected=true' <<<"$OUT2"; then
    pass "no GITHUB_OUTPUT: it exits 0 either way and prints its answer"
else
    fail "no GITHUB_OUTPUT: rc=$RC rc2=$RC2 out=[$OUT] out2=[$OUT2]"
fi

# --- The hosted job runs it first and gates every later step on it ------------
WF="$SCRIPT_DIR/../.github/workflows/build-and-test.yml"
HAVE_YQ=0
case "$(yq --version 2>/dev/null)" in *mikefarah*) HAVE_YQ=1 ;; esac
if [ "$HAVE_YQ" = 1 ]; then
    J='.jobs["build-and-test-hosted"]'
    # A | between name and condition: yq 4.47.1, the CI pin, keeps \t in a
    # string literal as two characters, and no name or condition here holds |.
    STEPS=$(yq -r "$J.steps[] | ((.name // .uses) + \"|\" + (.if // \"-\"))" "$WF")
    first=$(yq -r "$J.steps[1] | [.id, .run, .env.EVENT_NAME, .env.PUSH_BEFORE, (.if // \"-\")] | join(\"|\")" "$WF")
    perms=$(yq -o=json -I=0 "$J.permissions" "$WF")
    bad=""
    n=0
    while IFS='|' read -r name cond; do
        n=$((n + 1))
        [ "$n" -gt 2 ] || continue
        if [ "$name" = "Report every suite as not run" ]; then
            want="failure() && steps.suites.outcome == 'skipped'"
        else
            want="steps.select.outputs.any_selected != 'false'"
        fi
        [ "$cond" = "$want" ] || bad="$bad [$name: if is '$cond']"
    done <<EOF
$STEPS
EOF
    # shellcheck disable=SC2016 # the workflow's expressions, as written
    want_first='select|bash scripts/suite-select.sh scripts/ci/build-and-test-hosted.list|${{ github.event_name }}|${{ github.event.before }}|-'
    if [ "$first" = "$want_first" ] && [ -z "$bad" ] && [ "$n" -gt 3 ] && [ "$perms" = '{"contents":"read"}' ]; then
        pass "build-and-test-hosted runs the selection right after Checkout and gates every later step on it"
    else
        fail "workflow wiring: first=[$first] steps=$n bad=[$bad] permissions=[$perms]"
    fi
elif [ "${SUITE_SELECT_REQUIRE_YQ-}" = 1 ]; then
    fail "mikefarah yq v4 is not on PATH, and SUITE_SELECT_REQUIRE_YQ=1 requires it"
else
    echo "SKIP: mikefarah yq v4 not on PATH -- the workflow wiring is not checked"
fi

echo
echo "suite-select_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
