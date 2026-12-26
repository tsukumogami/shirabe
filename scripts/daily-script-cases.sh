#!/usr/bin/env bash
# daily-script-cases.sh -- read the daily Linux run of every script case
# (.github/workflows/daily-script-cases.yml): report a red one, notice a
# missing one, and hold a release on the one for its commit.
#
# Usage:
#   daily-script-cases.sh failed-cases <log>   name the failed cases of a script-cases.py log
#   daily-script-cases.sh verdict <run-id>     print a run's result (by hand, and
#                                              the test that holds the rule)
#   daily-script-cases.sh report               report this run when it is red
#   daily-script-cases.sh watch                report a missing run on main
#   daily-script-cases.sh release [--start]    the release check
#
# Which run is which. The workflow's run-name says what a run tested:
#
#   Daily script cases on main              main's head, the run's head_sha: the
#                                           scheduled run, or one started by hand
#                                           on main with no commit
#   Daily script cases at commit <sha>      the commit it was started for, which
#                                           is not its head_sha
#
# The workflow refuses a commit that isn't a full sha, and a checkout that
# isn't at it, before any case runs. So a green script-cases job in a run
# titled for a sha is that sha's result. Only the first kind is main's daily
# run: a run for a commit never opens, comments on or closes main's issues.
# Only a run started on main counts, since another branch can carry another
# version of the workflow.
#
# The result is the script-cases job's, never the run's own conclusion: a run
# whose cases job was skipped ends green and tested nothing.
#
#   green    success
#   red      failure with a runner_name, or timed_out; or cancelled with a
#            runner_name after at least 90 minutes, the job's timeout-minutes
#   not_run  anything else that ended: never given a runner, or cancelled
#            before the limit
#   none     no such job, or it was skipped: the run says nothing
#
# This follows the floor's rule, scripts/macos-floor-verdict.sh's `result`. That
# script can't be called here, since it reads only jobs named "macOS floor: ...";
# scripts/daily-script-cases_test.sh gives both scripts the same jobs and fails
# when they disagree. Change the two together.
#
# report: on red, comments on the open issue titled RED_TITLE, or files it,
# naming the run, the commit and the failed cases. It writes nothing for
# not_run, and nothing (exit 1) when the run can't be read. Closing the issue
# is left to whoever fixes the break.
#
# watch: when no run on main has ended green or red for 36 hours, comments on
# the open issue titled MISSING_TITLE, or files it, at most once a day, and
# closes it when a run has ended since. While the workflow's file has been on
# main for less than 36 hours, a missing run is not due yet and nothing is
# written. It starts no run.
#
# release: exits 0 only when the newest run that tested the release commit is
# green. With no such run it starts one for the commit, whether or not the
# commit is still main's head, and waits for it. Red, not_run, unreadable or
# still unfinished at the cap: exit 1. With --start it doesn't wait: it starts a
# missing run and exits 0, so the run goes on while the macOS floor's check
# waits for its own. On a finished run --start answers as the plain check does:
# 1 when it is red or never got a runner. It starts a run with the caller's own
# gh login; no job of the workflow can start one.
#
# Environment:
#   GITHUB_REPOSITORY   owner/repo; release asks gh when it is unset
#   GITHUB_RUN_ID       report: this run
#   FAILED_CASES        report: what failed-cases printed; may be empty
#   GH_TOKEN            report, watch: actions: read and issues: write
#   RELEASE_COMMIT      release: the full sha; HEAD when unset
#   RELEASE_DRY_RUN     release: 1 prints what it finds and starts nothing. It
#                       exits 0 whatever the run's result, and still 1 when
#                       GitHub can't be read or the commit isn't a full sha
#   DAILY_CASES_MAX_WAIT_SECONDS   release: the longest wait; default 7200
#   DAILY_CASES_POLL_SECONDS       release: between two reads; default 60
#   DAILY_CASES_FIND_SECONDS       release: how long to look for a started run;
#                                  default 120
#   GH_RETRY_DELAYS     the waits before a 5xx is tried again; default "2 5 10"
#   DAILY_CASES_NOW     the time, in epoch seconds (the tests)
#
# Requires gh and jq, and git for release.
#
# Exit codes:
#   0  nothing to report, or it was written; the release may go on
#   1  a read or a write failed; for release, also a result that isn't green, a
#      run unfinished at the cap, or a commit that isn't a full sha
#   2  usage, or the environment is incomplete
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile. A release
# can be cut from macOS.

set -uo pipefail

die() { echo "daily-script-cases: $*" >&2; exit 2; }
fail() { echo "daily-script-cases: $*" >&2; exit 1; }

WORKFLOW=daily-script-cases.yml
JOB=script-cases
MAIN_TITLE="Daily script cases on main"
COMMIT_TITLE="Daily script cases at commit "
RED_TITLE="CI: the daily Linux script cases run is red"
MISSING_TITLE="CI: the daily Linux script cases run is missing"
TIMEOUT_SECONDS=5400
STALE_SECONDS=$((36 * 3600))
REPEAT_SECONDS=$((24 * 3600))
# The finished runs watch reads the jobs of, one call each: it runs on every push,
# and ten daily runs with no result are far past the 36 hours.
LOOK_BACK=10

usage() { die "usage: daily-script-cases.sh failed-cases <log> | verdict <run-id> | report | watch | release [--start]"; }
number() { case "$2" in ''|*[!0-9]*) die "$1 is not a number: $2" ;; esac; }

# gh_read <out> <gh args...>: a read, tried again after a 5xx.
gh_read() {
    local out=$1 d; shift
    for d in ${GH_RETRY_DELAYS:-2 5 10} last; do
        gh "$@" >"$out" 2>"$T/gh-err" && return 0
        if [ "$d" = last ] || ! grep -qE 'HTTP 5[0-9][0-9]' "$T/gh-err"; then
            cat "$T/gh-err" >&2
            return 1
        fi
        sleep "$d"
    done
}

# read_verdict <run-id>: VERDICT, and ENDED, the job's end in epoch seconds (0
# when it has none). Non-zero when the run can't be read.
read_verdict() {
    local line
    gh_read "$T/jobs" api --paginate -X GET "repos/$R/actions/runs/$1/jobs" \
        -f filter=all -f per_page=100 --jq '.jobs[]' || return 1
    line=$(jq -r -s --arg job "$JOB" --argjson timeout "$TIMEOUT_SECONDS" '
        def ts: if (. // "") == "" then 0 else sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 end;
        ([.[] | select(.name == $job)] | max_by(.run_attempt // 1)) as $j
        | if $j == null or $j.conclusion == "skipped" then "none 0"
          else ($j | (.runner_name // "") != "") as $ran
          | ($j.completed_at | ts) as $end
          | (if $j.conclusion == "success" then "green"
             elif $j.conclusion == "timed_out" then "red"
             elif $j.conclusion == "failure" and $ran then "red"
             elif $j.conclusion == "cancelled" and $ran
                  and ($j.started_at | ts) > 0
                  and $end - ($j.started_at | ts) >= $timeout then "red"
             else "not_run" end) + " \($end)"
          end' "$T/jobs") || return 1
    VERDICT=${line%% *}
    ENDED=${line##* }
    case "$VERDICT:$ENDED" in
        *:*[!0-9]*|*:) return 1 ;;
        green:*|red:*|not_run:*|none:*) return 0 ;;
    esac
    return 1
}

# list_runs: the runs started on main, newest first, one JSON object a line.
# One page, the newest 100, is about three months of daily runs.
list_runs() {
    gh_read "$T/listed" api -X GET "repos/$R/actions/workflows/$WORKFLOW/runs" \
        -f branch=main -f per_page=100 --jq '.workflow_runs[]' || return 1
    jq -c -s '[.[] | select(.head_branch == "main")] | sort_by(.created_at, .id) | reverse | .[]' \
        "$T/listed" >"$T/runs"
}

# open_issue <title>: ISSUE, the open issue's number or empty, and UPDATED, its
# last update in epoch seconds. It reads the issues the workflows' own token
# filed, in one call. Listed, not searched: the search index lags, and a second
# watch would then file the issue again.
open_issue() {
    local line
    gh_read "$T/issues" api -X GET "repos/$R/issues" -f state=open \
        -f "creator=github-actions[bot]" -f per_page=100 || return 1
    line=$(jq -r --arg t "$1" '[.[] | select(.title == $t and .pull_request == null)] | min_by(.number)
        | if . == null then "" else "\(.number) \(.updated_at | fromdateiso8601)" end' "$T/issues") || return 1
    ISSUE=${line%% *}
    UPDATED=${line##* }
}

# write_issue <title>: comments $T/body on the open issue ISSUE names, or files it.
write_issue() {
    if [ -n "$ISSUE" ]; then
        gh issue comment "$ISSUE" --repo "$R" --body-file "$T/body" || fail "could not comment on #$ISSUE"
    else
        gh issue create --repo "$R" --title "$1" --body-file "$T/body" || fail "could not file \"$1\""
    fi
}

failed_cases() {
    [ -f "$1" ] || die "no such log: $1"
    # A case's own output is indented, so it can't pass for one of these lines.
    awk '/^== / { skill = $2 }
         /^FAIL / { sub(/^FAIL /, ""); sub(/: .*$/, ""); print skill " " $0 }
         /^UNCOVERED / { sub(/:.*$/, "", $2); print $2 " (no script case)" }' "$1" \
        | LC_ALL=C tr -cd 'A-Za-z0-9 ._()\n-' | awk 'NR > 1 { printf "; " } { printf "%s", $0 } END { print "" }'
}

report() {
    local run_url title sha
    number GITHUB_RUN_ID "${GITHUB_RUN_ID:-}"
    gh_read "$T/run" api -X GET "repos/$R/actions/runs/$GITHUB_RUN_ID" \
        || fail "could not read run $GITHUB_RUN_ID; nothing written"
    title=$(jq -r '.display_title // ""' "$T/run") && sha=$(jq -r '.head_sha // ""' "$T/run") \
        && run_url=$(jq -r '.html_url // ""' "$T/run") && [ -n "$sha" ] && [ -n "$run_url" ] \
        || fail "could not read run $GITHUB_RUN_ID; nothing written"
    if [ "$title" != "$MAIN_TITLE" ]; then
        echo "\"$title\" is not main's daily run; nothing is reported."
        return 0
    fi
    read_verdict "$GITHUB_RUN_ID" || fail "could not read the jobs of run $GITHUB_RUN_ID; nothing written"
    if [ "$VERDICT" != red ]; then
        echo "The $JOB job's result is $VERDICT; nothing is reported."
        return 0
    fi
    {
        printf 'The daily run of every script case on Linux is red.\n\n- Run: %s\n- Commit: %s\n\n' "$run_url" "$sha"
        if [ -n "${FAILED_CASES:-}" ]; then
            printf 'Failed cases:\n\n'
            printf '%s\n' "$FAILED_CASES" | awk '{ n = split($0, c, "; "); for (i = 1; i <= n; i++) print "- `" c[i] "`" }'
        else
            printf 'No case was named: the setup failed, or the job stopped before the cases ended. The run'\''s log says which.\n'
        fi
        printf '\nRun one skill'\''s cases locally with `scripts/run-evals.sh <skill>`. Later red runs comment here while this issue is open.\n'
    } >"$T/body"
    open_issue "$RED_TITLE" || fail "could not list the open issues; nothing written"
    write_issue "$RED_TITLE"
}

watch() {
    local now id url status since="" last="" newest="" looked=0
    now=${DAILY_CASES_NOW:-$(date -u +%s)}
    number DAILY_CASES_NOW "$now"
    list_runs || fail "could not list the $WORKFLOW runs; nothing written"
    jq -r --arg t "$MAIN_TITLE" 'select(.display_title == $t) | "\(.id) \(.status) \(.html_url)"' \
        "$T/runs" >"$T/main-runs" || fail "could not read the $WORKFLOW runs; nothing written"
    while read -r id status url; do
        [ -n "$newest" ] || newest="$url ($status)"
        [ "$status" = completed ] || continue
        looked=$((looked + 1))
        [ "$looked" -le "$LOOK_BACK" ] || break
        read_verdict "$id" || fail "could not read run $id; nothing written"
        case "$VERDICT" in green|red) last="$url"; since=$ENDED; break ;; esac
    done <"$T/main-runs"

    if [ -n "$last" ] && [ $((now - since)) -lt "$STALE_SECONDS" ]; then
        echo "The last run on main to finish: $last"
        open_issue "$MISSING_TITLE" || fail "could not list the open issues; nothing written"
        [ -n "$ISSUE" ] || return 0
        gh issue close "$ISSUE" --repo "$R" --comment "A run on main has finished: $last" \
            || fail "could not close #$ISSUE"
        return 0
    fi

    if [ -z "$last" ]; then
        # The date the file reached main, from its oldest commit there. The
        # workflow's own created_at is earlier: GitHub sets it when a branch
        # that adds the file is pushed.
        gh_read "$T/commits" api --paginate -X GET "repos/$R/commits" -f sha=main \
            -f "path=.github/workflows/$WORKFLOW" -f per_page=100 --jq '.[].commit.committer.date' \
            || fail "could not read when $WORKFLOW reached main; nothing written"
        since=$(jq -R -s 'split("\n") | map(select(. != "") | fromdateiso8601) | min // empty' "$T/commits") \
            && [ -n "$since" ] || fail "could not read when $WORKFLOW reached main; nothing written"
        if [ $((now - since)) -lt "$STALE_SECONDS" ]; then
            echo "$WORKFLOW reached main less than 36 hours ago and no run has finished; none is due yet."
            return 0
        fi
    fi

    open_issue "$MISSING_TITLE" || fail "could not list the open issues; nothing written"
    if [ -n "$ISSUE" ] && [ $((now - UPDATED)) -lt "$REPEAT_SECONDS" ]; then
        echo "No run on main has finished for 36 hours; #$ISSUE says so already."
        return 0
    fi
    {
        printf 'No daily run of every script case on Linux has finished on main for 36 hours.\n\n'
        printf -- '- Last run to finish: %s\n- Newest run: %s\n\n' "${last:-none found}" "${newest:-none}"
        printf 'A run that never got a runner, or was cancelled early, does not count as finished. '
        printf 'Start one with `gh workflow run %s --ref main`. This issue closes when a run finishes.\n' "$WORKFLOW"
    } >"$T/body"
    write_issue "$MISSING_TITLE"
}

# find_run: the newest run that tested SHA, into RUN, STATUS, URL and, once it
# has completed, VERDICT. A run whose cases job was skipped tested nothing and
# is passed over. RUN is empty when there is none.
find_run() {
    local id status url
    RUN="" STATUS="" URL="" VERDICT=""
    list_runs || fail "could not list the $WORKFLOW runs"
    jq -r --arg main "$MAIN_TITLE" --arg title "$COMMIT_TITLE$SHA" --arg sha "$SHA" '
        select(.display_title == $title or (.display_title == $main and .head_sha == $sha))
        | "\(.id) \(.status) \(.html_url)"' "$T/runs" >"$T/sha-runs" \
        || fail "could not read the $WORKFLOW runs"
    while read -r id status url; do
        if [ "$status" = completed ]; then
            read_verdict "$id" || fail "could not read run $id: $url"
            [ "$VERDICT" != none ] || continue
        fi
        RUN=$id STATUS=$status URL=$url
        return 0
    done <"$T/sha-runs"
    VERDICT=""
}

release() {
    local start=0 dry=${RELEASE_DRY_RUN:-0} began said=0
    local poll=${DAILY_CASES_POLL_SECONDS:-60} cap=${DAILY_CASES_MAX_WAIT_SECONDS:-7200}
    local find=${DAILY_CASES_FIND_SECONDS:-120}
    case "$#:${1:-}" in 0:) ;; 1:--start) start=1 ;; *) usage ;; esac
    case "$dry" in 0|1) ;; *) die "RELEASE_DRY_RUN is not 0 or 1: $dry" ;; esac
    number DAILY_CASES_POLL_SECONDS "$poll"
    number DAILY_CASES_MAX_WAIT_SECONDS "$cap"
    number DAILY_CASES_FIND_SECONDS "$find"
    SHA=${RELEASE_COMMIT:-}
    if [ -z "$SHA" ]; then
        SHA=$(git rev-parse --verify --quiet 'HEAD^{commit}') || fail "could not read HEAD"
    fi
    case "$SHA" in *[!0-9a-f]*) fail "the release commit is not a full sha: $SHA" ;; esac
    [ "${#SHA}" -eq 40 ] || fail "the release commit is not a full sha: $SHA"
    echo "Release commit: $SHA"

    find_run
    if [ "$dry" = 1 ]; then
        if [ -n "$RUN" ]; then echo "Dry run: $URL is $STATUS${VERDICT:+, $VERDICT}"
        else echo "Dry run: no run tested this commit; a release would start one."; fi
        return 0
    fi
    if [ -z "$RUN" ]; then
        if [ "$start" = 0 ]; then
            echo "No run has tested this commit, so the start step was skipped or its run is gone. Nothing to do by hand: starting one now, about 25 minutes."
        fi
        gh api -X POST "repos/$R/actions/workflows/$WORKFLOW/dispatches" \
            -f ref=main -f "inputs[commit]=$SHA" >/dev/null || fail "could not start a run for $SHA"
        began=$SECONDS
        find_run
        while [ -z "$RUN" ]; do
            [ $((SECONDS - began)) -lt "$find" ] || fail "started a run for $SHA, but it isn't listed; run the check again"
            sleep "$poll"
            find_run
        done
        echo "Started $URL"
    fi

    began=$SECONDS
    while [ "$STATUS" != completed ]; do
        if [ "$start" = 1 ]; then
            echo "$URL is $STATUS; the last release check waits for it."
            return 0
        fi
        [ $((SECONDS - began)) -lt "$cap" ] || fail "$URL is still $STATUS after $cap seconds; run the check again to keep waiting"
        if [ $((SECONDS - began)) -ge "$said" ]; then
            echo "$URL is $STATUS"
            said=$((said + 600))
        fi
        sleep "$poll"
        find_run
        [ -n "$RUN" ] || fail "the run for $SHA is no longer listed"
    done
    case "$VERDICT" in
        green) echo "Every script case passed on Linux: $URL" ;;
        red) fail "the Linux script cases are red on $SHA: $URL (its log names the failed cases)" ;;
        *) fail "the Linux script cases did not run on $SHA: $URL; re-run its failed jobs on GitHub, then this check" ;;
    esac
}

CMD=${1:-}
[ "$#" -gt 0 ] && shift
case "$CMD:$#" in
    failed-cases:1) failed_cases "$1"; exit ;;
    verdict:1|report:0|watch:0|release:0|release:1) ;;
    *) usage ;;
esac
command -v gh >/dev/null 2>&1 || die "gh is required"
command -v jq >/dev/null 2>&1 || die "jq is required"
T=$(mktemp -d "${TMPDIR:-/tmp}/daily-script-cases.XXXXXX") || die "mktemp failed"
trap 'rm -rf "$T"' EXIT
R=${GITHUB_REPOSITORY:-}
if [ -z "$R" ] && [ "$CMD" = release ]; then
    R=$(gh repo view --json nameWithOwner --jq .nameWithOwner) || fail "could not read the repository's name"
fi
case "$R" in */*) ;; *) die "GITHUB_REPOSITORY is not an owner/repo name: $R" ;; esac

case "$CMD" in
    verdict)
        number "the run id" "$1"
        read_verdict "$1" || fail "could not read run $1"
        echo "$VERDICT" ;;
    report) report ;;
    watch) watch ;;
    release) release "$@" ;;
esac
