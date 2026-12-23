#!/usr/bin/env bash
# cancel-closed-pr-runs_test.sh -- test harness for
# scripts/cancel-closed-pr-runs.sh.
#
# Usage: bash scripts/cancel-closed-pr-runs_test.sh
#
# Each case runs the script against a stub gh, first on PATH, that serves the
# PR's state (closed unless a case says otherwise), the runs a case writes for
# each status and the PR's commits, and records every run it is asked to
# cancel. The floor workflows come from
# scripts/check-macos-floor-setup.sh over its own clean fixtures, where
# floor-a.yml and floor-b.yml are the floor workflows. Every guard has a case
# with one run the guard must keep and one run that must still be cancelled,
# so a guard that dropped everything would fail too. Every run is created
# before the PR closed unless a case gives it a later time. Requires jq, mikefarah
# yq v4 and python3, like the script.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$SCRIPT_DIR/cancel-closed-pr-runs.sh"
FIXTURES="$SCRIPT_DIR/check-macos-floor-setup/fixtures/clean"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/cancel-closed-pr-runs-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
trap cleanup EXIT

mkdir "$T/bin" || exit 1
cat >"$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
# The stub gh: answers the four calls cancel-closed-pr-runs.sh makes from
# the files under $STUB_DIR.
printf '%s\n' "$*" >>"$STUB_DIR/calls"
case "$*" in
    *"/pulls/"*"/commits"*)
        if [ -n "${STUB_COMMITS_FAIL:-}" ]; then
            echo "gh: stub refusal (HTTP $STUB_COMMITS_FAIL)" >&2; exit 1
        fi
        cat "$STUB_DIR/commits"
        ;;
    *"/pulls/"*)
        if [ -n "${STUB_PR_FAIL:-}" ]; then
            echo "gh: stub refusal (HTTP $STUB_PR_FAIL)" >&2; exit 1
        fi
        if [ -f "$STUB_DIR/pr-state" ]; then cat "$STUB_DIR/pr-state"; else echo closed; fi
        ;;
    *"/actions/runs/"*"/cancel"*)
        id="$*"
        id=${id##*actions/runs/}
        id=${id%%/cancel*}
        if [ -f "$STUB_DIR/cancel-fails-$id" ]; then
            echo "gh: stub refusal (HTTP $(cat "$STUB_DIR/cancel-fails-$id"))" >&2; exit 1
        fi
        echo "$id" >>"$STUB_DIR/cancelled"
        ;;
    *"/actions/runs"*)
        if [ -n "${STUB_LIST_FAIL:-}" ]; then
            echo "gh: stub refusal (HTTP $STUB_LIST_FAIL)" >&2; exit 1
        fi
        status=""
        for a in "$@"; do
            case "$a" in status=*) status=${a#status=} ;; esac
        done
        [ -f "$STUB_DIR/runs-$status" ] && cat "$STUB_DIR/runs-$status"
        ;;
    *) echo "gh stub: unhandled: $*" >&2; exit 1 ;;
esac
exit 0
EOF
chmod +x "$T/bin/gh" || exit 1

PR_SHA=1111111111111111111111111111111111111111
OLD_SHA=2222222222222222222222222222222222222222
OTHER_SHA=3333333333333333333333333333333333333333
# The PR's head when it closed, which its commits list leaves out (as it does
# past 250 commits).
HEAD_SHA=4444444444444444444444444444444444444444
# When the PR closed, as the event gives it, and when a run is created unless
# a case says otherwise: before the close.
CLOSED_AT=2026-12-01T12:00:00Z
CREATED_AT=2026-12-01T11:00:00Z

N=0
CASE=""
fresh() { # a new stub directory in $CASE, holding the PR's two commits
    N=$((N + 1))
    CASE="$T/case$N"
    mkdir "$CASE" && printf '%s\n%s\n' "$OLD_SHA" "$PR_SHA" >"$CASE/commits"
}

# run_json <id> [key=value...]: one run as the API lists it, a run the script
# should cancel unless a key=value overrides one of its fields. prs is a JSON
# array of PR numbers; created=none leaves created_at out, and
# created=json:<value> gives it a JSON value of any type.
run_json() {
    local id=$1; shift
    local event=pull_request branch=feature/x path=.github/workflows/floor-a.yml
    local sha=$PR_SHA prs='[7]' status=queued repo=owner/repo created=$CREATED_AT kv
    for kv in "$@"; do
        case "$kv" in
            created=*) created=${kv#created=} ;;
            event=*) event=${kv#event=} ;;
            branch=*) branch=${kv#branch=} ;;
            path=*) path=${kv#path=} ;;
            sha=*) sha=${kv#sha=} ;;
            prs=*) prs=${kv#prs=} ;;
            status=*) status=${kv#status=} ;;
            repo=*) repo=${kv#repo=} ;;
        esac
    done
    jq -n -c --argjson id "$id" --arg event "$event" --arg branch "$branch" \
        --arg path "$path" --arg sha "$sha" --argjson prs "$prs" \
        --arg status "$status" --arg repo "$repo" --arg created "$created" \
        '{id: $id, event: $event, head_branch: $branch, path: $path, head_sha: $sha,
          status: $status, head_repository: {full_name: $repo},
          pull_requests: [$prs[] | {number: .}],
          html_url: "https://github.com/\($repo)/actions/runs/\($id)"}
         + (if $created == "none" then {}
            elif ($created | startswith("json:")) then {created_at: ($created[5:] | fromjson)}
            else {created_at: $created} end)'
}

# add <status> <run_json args...>: list a run under the status it is queried by.
add() {
    local status=$1; shift
    run_json "$@" >>"$CASE/runs-$status"
}

RC=0
OUT=""
run() { # run [VAR=value...]: the script, over $CASE, with the PR's environment
    RC=0
    OUT=$(env PATH="$T/bin:$PATH" STUB_DIR="$CASE" \
        CHECK_MACOS_FLOOR_SETUP_DIR="$FIXTURES" \
        GITHUB_REPOSITORY=owner/repo GITHUB_RUN_ID=999 PR_NUMBER=7 \
        PR_HEAD_REF=feature/x PR_HEAD_SHA=$HEAD_SHA PR_HEAD_REPO=owner/repo DEFAULT_BRANCH=main \
        PR_CLOSED_AT=$CLOSED_AT \
        "$@" bash "$SCRIPT" 2>&1) || RC=$?
}
has() { grep -qF -- "$1" <<<"$OUT"; }
cancelled() { # the ids cancelled, sorted, on one line
    if [ -f "$CASE/cancelled" ]; then sort -n "$CASE/cancelled" | tr '\n' ' ' | sed 's/ $//'; fi
}

# guard <description> <run_json args for the run the guard keeps...>: run 1
# must be cancelled and run 2, the one the guard is about, must not be.
guard() {
    local what=$1; shift
    fresh
    add queued 1
    add queued 2 "$@"
    run
    if [ "$RC" -eq 0 ] && [ "$(cancelled)" = "1" ]; then
        pass "$what"
    else
        fail "$what (rc=$RC, cancelled: $(cancelled)): $OUT"
    fi
}

fresh
add queued 1
add in_progress 2 path=.github/workflows/floor-b.yml
add waiting 3 sha=$OLD_SHA
add pending 4
add requested 5
run
if [ "$RC" -eq 0 ] && [ "$(cancelled)" = "1 2 3 4 5" ] \
    && has "cancelled 5 run(s), 0 not cancelled, 0 failed, 0 left alone" \
    && has "PR #7 is still closed; cancelling its floor runs" \
    && has "created before the close at $CLOSED_AT." \
    && has 'Floor workflows: ["floor-a.yml", "floor-b.yml"]'; then
    pass "a PR still closed has its queued, in-progress, waiting, pending and requested runs" \
        "of every floor workflow cancelled"
else
    fail "clean (rc=$RC, cancelled: $(cancelled)): $OUT"
fi

fresh
add queued 1 sha=$HEAD_SHA
run
if [ "$RC" -eq 0 ] && [ "$(cancelled)" = "1" ]; then
    pass "a run at the PR's closing head is cancelled even when the commits list leaves it out"
else
    fail "closing head (rc=$RC, cancelled: $(cancelled)): $OUT"
fi

fresh
add queued 1
run
if [ "$RC" -eq 0 ] && [ "$(grep -c -- '--paginate' "$CASE/calls")" -eq 6 ] \
    && [ "$(grep -c '/actions/runs ' "$CASE/calls")" -eq 5 ]; then
    pass "the commits listing and all five status listings are paginated"
else
    fail "pagination (rc=$RC, calls: $(cat "$CASE/calls")): $OUT"
fi

fresh
add queued 1 prs='[]'
run
if [ "$RC" -eq 0 ] && [ "$(cancelled)" = "1" ]; then
    pass "a merged PR's run, whose pull_requests list is empty, is cancelled"
else
    fail "empty pull_requests (rc=$RC, cancelled: $(cancelled)): $OUT"
fi

fresh
add queued 1
add in_progress 1 status=in_progress
run
if [ "$RC" -eq 0 ] && [ "$(cancelled)" = "1" ]; then
    pass "a run listed under two statuses is cancelled once"
else
    fail "duplicate run (rc=$RC, cancelled: $(cancelled)): $OUT"
fi

guard "a push run is never cancelled" event=push
guard "a schedule run is never cancelled" event=schedule
guard "a workflow_dispatch run is never cancelled" event=workflow_dispatch
guard "a run on main is never cancelled" branch=main

fresh
add queued 1 branch=feature/x
add queued 2 branch=trunk
run DEFAULT_BRANCH=trunk
if [ "$RC" -eq 0 ] && [ "$(cancelled)" = "1" ]; then
    pass "a run on a default branch other than main is never cancelled"
else
    fail "default branch trunk (rc=$RC, cancelled: $(cancelled)): $OUT"
fi

fresh
add queued 1 branch=trunk
run DEFAULT_BRANCH=trunk PR_HEAD_REF=trunk
if [ "$RC" -eq 0 ] && has "runs there are never cancelled" && [ ! -f "$CASE/calls" ]; then
    pass "a PR whose head branch is the default branch cancels nothing, before any API call"
else
    fail "head branch is the default branch (rc=$RC): $OUT"
fi
guard "a run on another branch is never cancelled" branch=feature/y
guard "a macos-floor.yml run is never cancelled" path=.github/workflows/macos-floor.yml
guard "a run of a workflow that isn't a floor workflow is never cancelled" path=.github/workflows/lint.yml
guard "a run whose pull_requests names another PR is never cancelled" 'prs=[8]'
guard "a run whose pull_requests names this PR and another is never cancelled" 'prs=[7,8]'
guard "a run at a commit that isn't this PR's (a reused branch name) is never cancelled" sha=$OTHER_SHA
guard "a run from another repository's branch of the same name is never cancelled" repo=fork/repo
guard "a finished run is never cancelled" status=completed

# The close time: a run created before the PR closed is the closed PR's and is
# cancelled; one created after it belongs to the PR reopened since, and is
# left alone.
fresh
add queued 1 created=2026-12-01T11:59:59Z
run
if [ "$RC" -eq 0 ] && [ "$(cancelled)" = "1" ]; then
    pass "a run created before the close is cancelled"
else
    fail "created before the close (rc=$RC, cancelled: $(cancelled)): $OUT"
fi
guard "a run created after the close (a pull request closed and at once reopened) is left alone" \
    created=2026-12-01T12:00:05Z
guard "a run created at the close's own second is left alone" created=$CLOSED_AT

# A late job: the close queued it, and by the time it starts the PR has been
# reopened (shirabe#2433).
fresh
add queued 1
add in_progress 2
echo open >"$CASE/pr-state"
run
if [ "$RC" -eq 0 ] && [ ! -f "$CASE/cancelled" ] \
    && has "PR #7 is open again: it was reopened after the close at $CLOSED_AT" \
    && has "this run is for, so that close is stale; nothing cancelled." \
    && [ "$(wc -l <"$CASE/calls" | tr -d ' ')" -eq 1 ] && grep -q '/pulls/7 ' "$CASE/calls"; then
    pass "a PR open again when the job starts cancels nothing, says why, and lists no runs"
else
    fail "reopened PR (rc=$RC, cancelled: $(cancelled), calls: $(cat "$CASE/calls" 2>/dev/null)): $OUT"
fi

# Reopened and closed again: this job is for the first close, and the PR is
# closed again by the time it starts. The reopen's run is still never
# cancelled.
fresh
add queued 1
add queued 2 created=2026-12-01T12:00:01Z
run
if [ "$RC" -eq 0 ] && [ "$(cancelled)" = "1" ] \
    && has "Left run 2 alone: created at 2026-12-01T12:00:01Z, at or after the close at $CLOSED_AT;" \
    && has "cancelled 1 run(s), 0 not cancelled, 0 failed, 1 left alone"; then
    pass "a run created after the close is never cancelled, even with the PR closed again, and is logged"
else
    fail "run created after the close (rc=$RC, cancelled: $(cancelled)): $OUT"
fi

guard "a run with no created_at is never cancelled" created=none
# Fractional seconds are dropped before the times are compared.
fresh
add queued 1 created=2026-12-01T11:59:59.900Z
run
if [ "$RC" -eq 0 ] && [ "$(cancelled)" = "1" ]; then
    pass "a run created before the close, with fractional seconds, is cancelled"
else
    fail "fractional created_at before the close (rc=$RC, cancelled: $(cancelled)): $OUT"
fi
guard "a run created in the close's second, with fractional seconds, is left alone" \
    created=2026-12-01T12:00:00.500Z
# A created_at of any other shape is left alone, not read as a time, and the
# rest of the runs are still cancelled.
guard "a run whose created_at has a numeric offset is never cancelled" created=2026-12-01T11:00:00+00:00
guard "a run whose created_at is not a time is never cancelled" created=2026
guard "a run whose created_at is null is never cancelled" created=json:null
guard "a run whose created_at is a number is never cancelled" created=json:1764586800
guard "a run whose created_at is an object is never cancelled" 'created=json:{"at":"2026-12-01T11:00:00Z"}'
# Each of these has a time's shape but is no time fromdateiso8601 reads: the
# run is left alone, and the read doesn't fail for the rest.
guard "a run created in month 13 is left alone, and the rest are still cancelled" \
    created=2026-13-01T11:00:00Z
guard "a run whose created_at ends in a newline is left alone, and the rest are still cancelled" \
    'created=json:"2026-12-01T11:00:00Z\n"'

# A run is cancelled only on the exact word "cancel": when reading that word
# fails, the run is left alone. The jq here fails on that one read alone.
REAL_JQ=$(command -v jq)
mkdir "$T/badjq" || exit 1
cat >"$T/badjq/jq" <<EOF
#!/usr/bin/env bash
[ "\$*" = "-er .action" ] && exit 5
exec "$REAL_JQ" "\$@"
EOF
chmod +x "$T/badjq/jq" || exit 1
fresh
add queued 1
run PATH="$T/badjq:$T/bin:$PATH"
if [ "$RC" -eq 0 ] && [ ! -f "$CASE/cancelled" ] \
    && has "Left run 1 alone: its record could not be read;" \
    && has "cancelled 0 run(s), 0 not cancelled, 0 failed, 1 left alone"; then
    pass "a run whose cancel decision can't be read is left alone"
else
    fail "unreadable cancel decision (rc=$RC, cancelled: $(cancelled)): $OUT"
fi

fresh
add queued 1
run STUB_PR_FAIL=403
if [ "$RC" -eq 0 ] && has "::warning::could not read PR #7's state (refused); nothing cancelled" \
    && [ ! -f "$CASE/cancelled" ] && ! grep -q '/actions/runs' "$CASE/calls"; then
    pass "a PR state read answered 403 is a logged warning, green, and cancels nothing"
else
    fail "403 PR read (rc=$RC): $OUT"
fi

fresh
add queued 1
run STUB_PR_FAIL=500
if [ "$RC" -eq 1 ] && has "could not read PR #7's state" && [ ! -f "$CASE/cancelled" ]; then
    pass "a PR state read that fails another way exits 1 and cancels nothing"
else
    fail "500 PR read (rc=$RC): $OUT"
fi

fresh
add queued 1
echo merged >"$CASE/pr-state"
run
if [ "$RC" -eq 1 ] && has "state is 'merged', neither open nor closed" && [ ! -f "$CASE/cancelled" ]; then
    pass "a PR state that is neither open nor closed exits 1 and cancels nothing"
else
    fail "unknown PR state (rc=$RC): $OUT"
fi

fresh
add queued 1
run PR_CLOSED_AT=
if [ "$RC" -eq 2 ] && has "PR_CLOSED_AT is not set" && [ ! -f "$CASE/calls" ]; then
    pass "no close time exits 2 before any API call"
else
    fail "no close time (rc=$RC): $OUT"
fi

fresh
add queued 1
run PR_CLOSED_AT=yesterday
if [ "$RC" -eq 2 ] && has "PR_CLOSED_AT is not a UTC time" && [ ! -f "$CASE/calls" ]; then
    pass "a close time that isn't a UTC timestamp exits 2 before any API call"
else
    fail "bad close time (rc=$RC): $OUT"
fi

fresh
add queued 1
add queued 999
run
if [ "$RC" -eq 0 ] && [ "$(cancelled)" = "1" ]; then
    pass "the script's own run is never cancelled"
else
    fail "own run (rc=$RC, cancelled: $(cancelled)): $OUT"
fi

fresh
add queued 1
run PR_HEAD_REPO=fork/repo
if [ "$RC" -eq 0 ] && has "is from the fork fork/repo" && [ ! -f "$CASE/calls" ]; then
    pass "a fork PR is skipped with a log line, green, before any API call"
else
    fail "fork PR (rc=$RC, calls: $(cat "$CASE/calls" 2>/dev/null)): $OUT"
fi

fresh
add queued 1
run PR_HEAD_REPO=
if [ "$RC" -eq 0 ] && has "is from the fork (deleted)" && [ ! -f "$CASE/calls" ]; then
    pass "a PR from a deleted fork is skipped as a fork, green"
else
    fail "deleted fork (rc=$RC): $OUT"
fi

fresh
add queued 1 branch=main
run PR_HEAD_REF=main
if [ "$RC" -eq 0 ] && has "runs there are never cancelled" && [ ! -f "$CASE/calls" ]; then
    pass "a PR whose head branch is main cancels nothing, before any API call"
else
    fail "head branch main (rc=$RC): $OUT"
fi

fresh
add queued 1
add queued 2
add queued 3
echo 409 >"$CASE/cancel-fails-1"
echo 403 >"$CASE/cancel-fails-2"
run
if [ "$RC" -eq 0 ] && [ "$(cancelled)" = "3" ] && has "::warning::run 1 was not cancelled" \
    && has "::warning::run 2 was not cancelled" && has "cancelled 1 run(s), 2 not cancelled, 0 failed"; then
    pass "a cancel answered 409 or 403 is a logged warning, not a failure, and the rest still go"
else
    fail "409/403 cancel (rc=$RC, cancelled: $(cancelled)): $OUT"
fi

fresh
add queued 1
add queued 2
echo 500 >"$CASE/cancel-fails-1"
run
if [ "$RC" -eq 1 ] && [ "$(cancelled)" = "2" ] && has "cancelling run 1 failed"; then
    pass "a cancel that fails another way exits 1, after trying the rest"
else
    fail "500 cancel (rc=$RC, cancelled: $(cancelled)): $OUT"
fi

fresh
add queued 1
run STUB_LIST_FAIL=403
if [ "$RC" -eq 0 ] && has "::warning::could not list the queued runs (refused)" && [ ! -f "$CASE/cancelled" ]; then
    pass "a listing answered 403 is a logged warning, green, and cancels nothing"
else
    fail "403 listing (rc=$RC): $OUT"
fi

fresh
add queued 1
run STUB_LIST_FAIL=502
if [ "$RC" -eq 1 ] && has "could not list the queued runs" && [ ! -f "$CASE/cancelled" ]; then
    pass "a listing that fails another way exits 1 and cancels nothing"
else
    fail "502 listing (rc=$RC): $OUT"
fi

fresh
add queued 1
run STUB_COMMITS_FAIL=500
if [ "$RC" -eq 1 ] && has "could not list PR #7's commits" && [ ! -f "$CASE/cancelled" ]; then
    pass "failing to list the PR's commits exits 1 and cancels nothing"
else
    fail "commits listing (rc=$RC): $OUT"
fi

fresh
run
if [ "$RC" -eq 0 ] && has "cancelled 0 run(s)"; then
    pass "nothing unfinished is nothing to cancel, green"
else
    fail "no runs (rc=$RC): $OUT"
fi

fresh
add queued 1
run PR_NUMBER=
if [ "$RC" -eq 2 ] && has "PR_NUMBER is not set" && [ ! -f "$CASE/calls" ]; then
    pass "an incomplete environment exits 2 before any API call"
else
    fail "missing env (rc=$RC): $OUT"
fi

# The script exits 2 without the close time, so the workflow must pass the
# event's own.
WORKFLOW="$SCRIPT_DIR/../.github/workflows/cancel-closed-pr-macos-runs.yml"
# shellcheck disable=SC2016 # the ${{ }} is the workflow's literal text
if grep -qF 'PR_CLOSED_AT: ${{ github.event.pull_request.closed_at }}' "$WORKFLOW"; then
    pass "the workflow passes the close event's closed_at as PR_CLOSED_AT"
else
    fail "the workflow does not pass PR_CLOSED_AT from github.event.pull_request.closed_at"
fi

fresh
add queued 1
run CHECK_MACOS_FLOOR_SETUP_DIR="$T/no-such-dir"
if [ "$RC" -eq 2 ] && has "could not list the floor workflows" && [ ! -f "$CASE/calls" ]; then
    pass "floor workflows that can't be listed exit 2 before any API call"
else
    fail "no workflows (rc=$RC): $OUT"
fi

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
