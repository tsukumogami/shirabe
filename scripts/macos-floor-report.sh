#!/usr/bin/env bash
# macos-floor-report.sh -- the report step of macos-floor.yml: write to the
# floor's tracking issue when a suite failed, and only then.
#
# macos-floor.yml's report job runs this when the run did not end green. It
# reads its own run with scripts/macos-floor-verdict.sh, the one rule for
# what a suite's result is, and writes only when that script lists a failed
# suite, or when the suites job, the Linux job that lists the suites before
# any macOS job is asked for, did not succeed. In that second case no suite
# ran at all, which is a fault of the run and not of macOS capacity.
#
# A run whose only fault is suites that were not run (their jobs never got a
# runner) writes nothing: no comment, no issue. When a suite did fail, the
# comment names each failed suite and lists the suites not run apart, as not
# run. It comments on the open issue titled TRACKING_TITLE, or files it when
# none is open. Closing the issue is left to whoever fixes the floor.
#
# When the verdict script can't read the run, this writes nothing and exits
# non-zero, so the report job shows as failed in the run; it never comments
# on a run it could not read.
#
# Usage: scripts/macos-floor-report.sh
#
# Environment:
#   GITHUB_REPOSITORY   owner/repo (the runner sets it)
#   GITHUB_RUN_ID       this run (the runner sets it)
#   GITHUB_SERVER_URL   the server, for the run's link; default
#                       https://github.com
#   GITHUB_EVENT_NAME   the event that started the run, named in the comment
#   GH_TOKEN            the job's token: actions: read, issues: write
#   TRACKING_TITLE      the tracking issue's exact title
#   SUITES_RESULT       needs.suites.result
#   RUN_REF             the ref the run was asked for, named in the comment
#   RUN_SHA             the commit the suites ran on; may be empty
#
# Requires gh and jq.
#
# Exit codes:
#   0 -- nothing to report, or the comment or the issue was written
#   1 -- the run could not be read, or a write failed
#   2 -- the environment is incomplete

set -uo pipefail

die() { echo "macos-floor-report: $*" >&2; exit 2; }
fail() { echo "macos-floor-report: $*" >&2; exit 1; }

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

[ -n "${GITHUB_REPOSITORY:-}" ] || die "GITHUB_REPOSITORY is not set"
[ -n "${GITHUB_RUN_ID:-}" ] || die "GITHUB_RUN_ID is not set"
[ -n "${TRACKING_TITLE:-}" ] || die "TRACKING_TITLE is not set"
[ -n "${SUITES_RESULT:-}" ] || die "SUITES_RESULT is not set"
command -v gh >/dev/null 2>&1 || die "gh is required"
command -v jq >/dev/null 2>&1 || die "jq is required"

T=$(mktemp -d "${TMPDIR:-/tmp}/macos-floor-report.XXXXXX") || die "mktemp failed"
trap 'rm -rf "$T"' EXIT

R=$GITHUB_REPOSITORY
run_url="${GITHUB_SERVER_URL:-https://github.com}/$R/actions/runs/$GITHUB_RUN_ID"

"$SCRIPT_DIR/macos-floor-verdict.sh" "$GITHUB_RUN_ID" >"$T/verdict" \
    || fail "could not read run $GITHUB_RUN_ID; nothing written"

failed=$(sed -n 's/^failed=//p' "$T/verdict")
not_run=$(sed -n 's/^not_run=//p' "$T/verdict")

if [ -z "$failed" ] && [ "$SUITES_RESULT" = success ]; then
    if [ -n "$not_run" ]; then
        echo "No suite failed. Not run, so nothing is reported: $not_run"
    else
        echo "No suite failed; nothing to report."
    fi
    exit 0
fi

items() { # items <suites>: one list item per suite
    local s
    for s in $1; do printf -- '- `%s`\n' "$s"; done
}

body="$T/body.md"
{
    printf 'The macOS floor run on `%s` (%s, %s) is red: %s\n\n' \
        "${RUN_REF:-ref unknown}" "${RUN_SHA:-commit unresolved}" "${GITHUB_EVENT_NAME:-event unknown}" "$run_url"
    if [ -n "$failed" ]; then
        printf 'Suites that failed:\n\n'
        items "$failed"
    else
        # A ref older than scripts/check-macos-floor-setup.sh lands here too.
        printf "No suite ran: listing the suites ended %s (see the suites job's log).\n" "$SUITES_RESULT"
    fi
    if [ -n "$not_run" ]; then
        printf '\nSuites not run, which is not a failure (their jobs never got a runner, or stopped before the suite gave an answer):\n\n'
        items "$not_run"
    fi
    printf '\nPull requests merge without waiting for their macOS legs, so this run is where a break on the bash 3.2 floor shows up. '
    printf 'Rerun a suite locally with `scripts/check-bash-floor.sh <suite>`.\n'
} >"$body"

gh issue list --repo "$R" --state open \
    --search "\"$TRACKING_TITLE\" in:title" --json number,title >"$T/issues" \
    || fail "could not list the open issues; nothing written"
number=$(jq -r --arg t "$TRACKING_TITLE" '[.[] | select(.title == $t)][0].number // empty' "$T/issues") \
    || fail "could not read the open issues listed; nothing written"

if [ -n "$number" ]; then
    gh issue comment "$number" --repo "$R" --body-file "$body" \
        || fail "could not comment on #$number"
    echo "Commented on #$number"
else
    printf '\nLater red runs comment here while this issue is open.\n' >>"$body"
    gh issue create --repo "$R" --title "$TRACKING_TITLE" --body-file "$body" \
        || fail "could not file \"$TRACKING_TITLE\""
fi
exit 0
