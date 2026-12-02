#!/usr/bin/env bash
# release-floor-check.sh -- run the macOS floor on the commit a release is cut
# from, and stop the release when a suite failed there.
#
# Pull requests merge without waiting for their macOS legs, so a commit on
# main may never have run every suite on the bash 3.2 floor. This is the
# release's own read of it, declared as a release check in
# .claude/shirabe-extensions/release.md.
#
# The commit is origin/main's head after a fetch, by its full sha. The run is
# the newest run of macos-floor.yml whose event is workflow_dispatch and whose
# title is "macOS floor on <full sha>", the run-name macos-floor.yml gives a
# dispatch with that ref. A run titled "macOS floor on main", a run titled for
# another commit and a scheduled run don't count: none of them says which
# commit it read. When the commit has no such run the check dispatches one,
# once, and it never dispatches for a commit that has one: a red run stays red
# until a person re-runs its failed jobs, and the check then reads that run's
# newest attempt.
#
# It waits for the run by polling and reads it with
# scripts/macos-floor-verdict.sh, the rule the floor's own report and the
# watchdog read a run by. failed= is tested before verdict=, since a failed
# suite beside suites that were not run is verdict=none and still stops the
# release:
#
#   a suite failed                          exit 1, naming each; no variable
#                                           changes this
#   every suite passed                      exit 0
#   no suite failed and none is not run,    exit 1: the suites could not be
#   and the run is not green                listed, so no suite ran
#   suites not run, none failed, attempt 1  asks GitHub once to re-run the
#                                           run's failed jobs, waits, and
#                                           reads the run again
#   suites still not run after that, or     exit 5, listing them, with the last
#   the run was already on a later attempt  line of output
#                                           confirm: RELEASE_CONFIRMED_FLOOR=<first 12 of the sha>
#   the same, with RELEASE_CONFIRMED_FLOOR  exit 0
#   set to that value
#
# The watchdog neither counts nor re-runs this run, since its title is never
# "macOS floor on main"; the one re-run here is this check's own.
#
# The wait has no cap: each suite job is bounded by its own timeout in
# macos-floor.yml, and a person watching a release can stop the check.
#
# With RELEASE_DRY_RUN=1 it starts nothing: no dispatch, no re-run and no
# wait. It prints the commit and the run it found with its verdict (or its
# status when the run is unfinished), or that it found none, and exits 0. A
# read that fails still exits 1, since there is then nothing to print.
#
# Usage: scripts/release-floor-check.sh
#
# Run it from the repository root, as /shirabe:release runs a declared check;
# git reads the repository of the current directory.
#
# Environment:
#   RELEASE_DRY_RUN             1 to read and print without starting anything;
#                               default 0
#   RELEASE_CONFIRMED_FLOOR     the first 12 characters of the commit a person
#                               confirmed an incomplete run for; it passes
#                               nothing else
#   GITHUB_REPOSITORY           owner/repo; default `gh repo view`'s
#   RELEASE_FLOOR_POLL_SECONDS  seconds between two reads while waiting;
#                               default 60
#
# Requires git, gh (logged in: the dispatch and the re-run are the releaser's
# own), jq, and scripts/macos-floor-verdict.sh beside this script.
#
# Exit codes:
#   0 -- every suite passed on the commit; or a person confirmed an incomplete
#        run for it; or a dry run
#   1 -- a suite failed, the suites could not be listed, or the floor could
#        not be read: a failed fetch, a refused gh call, the verdict script's
#        exit 2
#   2 -- the environment is incomplete
#   5 -- the run is incomplete after its one re-run; the last line names the
#        confirmation
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

die() { echo "release-floor-check: $*" >&2; exit 2; }
fail() { echo "release-floor-check: $*" >&2; exit 1; }

FLOOR_WORKFLOW=macos-floor.yml
# macos-floor.yml's run-name is "macOS floor on <ref>". Rewording it without
# this would leave the check finding no run: it would dispatch one at every
# release and then wait for a title that never appears.
# scripts/macos-floor-verdict_test.sh fails when the two differ.
TITLE_PREFIX="macOS floor on "
DRY_RUN=${RELEASE_DRY_RUN:-0}
CONFIRMED=${RELEASE_CONFIRMED_FLOOR:-}
POLL=${RELEASE_FLOOR_POLL_SECONDS:-60}

case "$DRY_RUN" in 0|1) ;; *) die "RELEASE_DRY_RUN is not 0 or 1: $DRY_RUN" ;; esac
case "$POLL" in ''|*[!0-9]*) die "RELEASE_FLOOR_POLL_SECONDS is not a number: $POLL" ;; esac
command -v git >/dev/null 2>&1 || die "git is required"
command -v gh >/dev/null 2>&1 || die "gh is required"
command -v jq >/dev/null 2>&1 || die "jq is required"

VERDICT="$(cd "$(dirname "$0")" && pwd)/macos-floor-verdict.sh"
[ -f "$VERDICT" ] || die "macos-floor-verdict.sh is not beside this script"

T=$(mktemp -d "${TMPDIR:-/tmp}/release-floor-check.XXXXXX") || die "mktemp failed"
trap 'rm -rf "$T"' EXIT

# -- the commit -----------------------------------------------------------------

git fetch --quiet origin main || fail "could not fetch origin/main"
SHA=$(git rev-parse --verify --quiet 'origin/main^{commit}') \
    || fail "could not read origin/main's head"
case "$SHA" in *[!0-9a-f]*|"") fail "origin/main's head is not a full sha: $SHA" ;; esac
[ "${#SHA}" -eq 40 ] || fail "origin/main's head is not a full sha: $SHA"
SHORT=${SHA:0:12}
TITLE="$TITLE_PREFIX$SHA"
echo "Release commit: $SHA (origin/main)"

R=${GITHUB_REPOSITORY:-}
if [ -z "$R" ]; then
    R=$(gh repo view --json nameWithOwner --jq .nameWithOwner) \
        || fail "could not read the repository's name"
fi
case "$R" in */*) ;; *) fail "not an owner/repo name: $R" ;; esac
# The verdict script reads the run from the repository this names.
export GITHUB_REPOSITORY="$R"

# -- the run --------------------------------------------------------------------

RUN=""
RUN_STATUS=""
RUN_URL=""

# find_run: the newest dispatched run titled for the commit, into RUN,
# RUN_STATUS and RUN_URL; RUN stays empty when there is none. The event is
# asked of the API and tested again here, so the rule doesn't rest on the
# listing honouring its filter.
find_run() {
    local line
    gh api --paginate -X GET "repos/$R/actions/workflows/$FLOOR_WORKFLOW/runs" \
        -f event=workflow_dispatch -f per_page=100 --jq '.workflow_runs[]' >"$T/runs" \
        || fail "could not list the $FLOOR_WORKFLOW runs"
    line=$(jq -r -s --arg title "$TITLE" '
        [.[] | select(.event == "workflow_dispatch" and .display_title == $title)]
        | sort_by(.created_at, .id) | last // empty
        | [.id, .status, .html_url] | @tsv' "$T/runs") \
        || fail "could not read the $FLOOR_WORKFLOW runs listed"
    RUN=""
    [ -n "$line" ] || return 0
    IFS=$'\t' read -r RUN RUN_STATUS RUN_URL <<<"$line"
    case "$RUN" in ''|*[!0-9]*) fail "a listed run has no id: $line" ;; esac
}

# wait_for <attempt>: poll the run until it is completed on that attempt or a
# later one. The attempt matters after a re-run is asked for: until GitHub
# starts it the run still reads completed, on the attempt that lost its jobs.
wait_for() {
    local min=$1 state status attempt said=""
    while :; do
        state=$(gh api -X GET "repos/$R/actions/runs/$RUN" --jq '"\(.status) \(.run_attempt)"') \
            || fail "could not read floor run $RUN"
        status=${state%% *}
        attempt=${state##* }
        case "$attempt" in ''|*[!0-9]*) fail "floor run $RUN has no attempt number: $state" ;; esac
        if [ "$status" = completed ] && [ "$attempt" -ge "$min" ]; then
            return 0
        fi
        if [ -z "$said" ]; then
            echo "Waiting for floor run $RUN ($RUN_URL): $status, attempt $attempt"
            said=1
        fi
        sleep "$POLL"
    done
}

verdict=""
failed=""
not_run=""
attempt=""

# read_verdict: the verdict script's four lines for the run.
read_verdict() {
    bash "$VERDICT" "$RUN" >"$T/verdict" </dev/null \
        || fail "could not read the verdict of floor run $RUN"
    verdict=$(sed -n 's/^verdict=//p' "$T/verdict")
    failed=$(sed -n 's/^failed=//p' "$T/verdict")
    not_run=$(sed -n 's/^not_run=//p' "$T/verdict")
    attempt=$(sed -n 's/^attempt=//p' "$T/verdict")
    case "$verdict" in green|red|none) ;; *) fail "floor run $RUN has no verdict line: $verdict" ;; esac
    case "$attempt" in ''|*[!0-9]*) fail "floor run $RUN has no attempt number: $attempt" ;; esac
    echo "Floor run $RUN_URL: verdict $verdict, attempt $attempt; failed: ${failed:-none}; not run: ${not_run:-none}"
}

find_run

if [ "$DRY_RUN" = 1 ]; then
    if [ -z "$RUN" ]; then
        echo "Dry run: found no dispatched floor run titled \"$TITLE\"; would dispatch one."
    elif [ "$RUN_STATUS" != completed ]; then
        echo "Dry run: found floor run $RUN_URL, $RUN_STATUS; would wait for it."
    else
        read_verdict
        echo "Dry run: found floor run $RUN_URL; nothing started."
    fi
    exit 0
fi

if [ -z "$RUN" ]; then
    # The workflow file is main's; the commit is the run's `ref` input, which
    # macos-floor.yml checks out and names the run after.
    gh api -X POST "repos/$R/actions/workflows/$FLOOR_WORKFLOW/dispatches" \
        -f ref=main -f "inputs[ref]=$SHA" >/dev/null \
        || fail "could not dispatch $FLOOR_WORKFLOW on $SHA"
    echo "Dispatched a floor run on $SHA; waiting for GitHub to list it."
    while :; do
        find_run
        [ -n "$RUN" ] && break
        sleep "$POLL"
    done
else
    echo "Found floor run $RUN_URL for the commit; not dispatching."
fi

wait_for 1

# The one re-run is asked only on attempt 1, and only once in this pass.
reran=""
while :; do
    read_verdict
    if [ -n "$failed" ]; then
        echo "The macOS floor failed on $SHA. Suites that failed: $failed"
        [ -z "$not_run" ] || echo "Suites not run: $not_run"
        echo "A failed suite stops the release, and no confirmation passes it."
        exit 1
    fi
    if [ "$verdict" = green ]; then
        echo "The macOS floor is green on $SHA."
        exit 0
    fi
    if [ -z "$not_run" ]; then
        echo "The suites of floor run $RUN_URL could not be listed, so no suite ran on $SHA."
        exit 1
    fi
    if [ "$attempt" = 1 ] && [ -z "$reran" ]; then
        gh api -X POST "repos/$R/actions/runs/$RUN/rerun-failed-jobs" >/dev/null \
            || fail "the re-run of the failed jobs of floor run $RUN was refused"
        reran=1
        echo "Asked for a re-run of the failed jobs of floor run $RUN; not run: $not_run"
        wait_for 2
        continue
    fi
    break
done

if [ -n "$CONFIRMED" ] && [ "$CONFIRMED" = "$SHORT" ]; then
    echo "The macOS floor is incomplete on $SHA, and RELEASE_CONFIRMED_FLOOR confirms it for this commit. Suites not run: $not_run"
    exit 0
fi

echo "The macOS floor is incomplete on $SHA: no suite failed, and these never ran, on attempt $attempt: $not_run"
echo "Run: $RUN_URL"
echo "confirm: RELEASE_CONFIRMED_FLOOR=$SHORT"
exit 5
