#!/usr/bin/env bash
# macos-floor-verdict.sh -- say what one macOS floor run found: which suites
# passed, which failed and which were never run.
#
# A floor run's job ends without `success` for two different reasons. The
# suite failed, or GitHub never gave the job a runner: the job then ends
# `cancelled` with an empty runner_name and no step started. Only the first
# is a break on the bash 3.2 floor. This is the one place that tells them
# apart, so the floor's own report (scripts/macos-floor-report.sh) and every
# other reader of a floor run judge it by the same rule.
#
# It reads the run's jobs with the jobs endpoint's filter=all, every page, and
# keeps each job name's entry from its highest run_attempt, which is what
# filter=latest lists: a job that passed in an earlier attempt is still
# listed after a re-run of the failed ones. It doesn't ask for filter=latest
# itself because GitHub answers that view with HTTP 502 often; any jobs
# listing can 502 now and then, so a 5xx is retried (gh_retry below). Each
# job named "macOS floor: <suite>" gets one result:
#
#   passed   conclusion success
#   failed   conclusion failure with a runner_name, or timed_out; or cancelled
#            with a runner_name and at least 90 minutes between started_at
#            and completed_at. GitHub can end a job it never gave a runner as
#            failure, so a failure with an empty runner_name is not run.
#            90 minutes is the lowest timeout-minutes a floor job has in
#            macos-floor.yml (coordinate has 120), so a job GitHub stopped at
#            its timeout ran at least that long; change the two together.
#   not run  anything else: never given a runner, cancelled before the
#            timeout, skipped or unfinished
#
# The suites that take under two minutes run together in one job, named
# "macOS floor (folded)". Its suites are the ones the suites job's notice
# annotation titled "macOS floor: folded" lists, and the job's result, by the
# same rule, is each one's: passed, or not run. When the job failed, a suite
# is failed when the job's error annotation titled
# "bash 3.2 floor: failed suites" names it (scripts/check-bash-floor.sh
# writes that one annotation, naming every failed suite, so GitHub's ten
# error annotations per step never crowd one out) and passed otherwise; a
# failed job whose annotation names none of its suites, or that has none (its
# setup failed, or it timed out), fails them all.
# When the suites job left no list, the folded job counts as one suite named
# `folded`, unless it was skipped, which folds nothing.
#
# It prints four lines and nothing else on stdout:
#
#   verdict=<green|red|none>
#   failed=<suites, space-separated, sorted>
#   not_run=<suites, space-separated, sorted>
#   attempt=<the run's attempt number>
#
# green: the suites job succeeded, at least one suite is listed and every
# suite passed. red: no suite is not run and at least one failed. Anything
# else is none, and a failed suite is still listed under failed= beside the
# suites not run. A suite that was not run is never listed under failed=.
#
# Read-only: it makes two GET calls, and up to two more for the annotations
# of the suites job and the folded job when the run has a folded job, and
# writes nothing.
#
# Usage: scripts/macos-floor-verdict.sh <run-id>
#
# Environment:
#   GITHUB_REPOSITORY   owner/repo (the runner sets it)
#   GH_TOKEN            a token that can read the run (actions: read)
#
# Requires gh and jq.
#
# Exit codes:
#   0 -- the four lines were printed, whatever the verdict
#   2 -- a call failed, the answer could not be read, or the usage or the
#        environment is wrong; nothing is printed on stdout

set -uo pipefail

die() { echo "macos-floor-verdict: $*" >&2; exit 2; }

JOB_PREFIX="macOS floor: "
TIMEOUT_SECONDS=5400
# The folded job, the suites job's annotation listing its suites, and the
# title of the annotation scripts/check-bash-floor.sh writes naming the
# failed suites. macos-floor.yml writes the first two.
FOLDED_JOB="macOS floor (folded)"
FOLD_TITLE="macOS floor: folded"
FAILED_TITLE="bash 3.2 floor: failed suites"

[ "$#" -eq 1 ] || die "usage: macos-floor-verdict.sh <run-id>"
RUN=$1
case "$RUN" in ''|*[!0-9]*) die "the run id is not a number: $RUN" ;; esac
[ -n "${GITHUB_REPOSITORY:-}" ] || die "GITHUB_REPOSITORY is not set"
command -v gh >/dev/null 2>&1 || die "gh is required"
command -v jq >/dev/null 2>&1 || die "jq is required"

T=$(mktemp -d "${TMPDIR:-/tmp}/macos-floor-verdict.XXXXXX") || die "mktemp failed"
trap 'rm -rf "$T"' EXIT

R=$GITHUB_REPOSITORY

# gh_retry <out> <err> <gh args...>: gh into <out>, its stderr into <err>.
# GitHub's jobs listings fail with a 5xx now and then, on every form of the
# call, so a 5xx is tried again after 2, 5 and 10 seconds (GH_RETRY_DELAYS
# overrides the waits). Any other failure, a 4xx included, returns at once.
gh_retry() {
    local out=$1 err=$2 d; shift 2
    for d in ${GH_RETRY_DELAYS:-2 5 10} last; do
        gh "$@" >"$out" 2>"$err" && return 0
        if [ "$d" = last ] || ! grep -qE 'HTTP 5[0-9][0-9]' "$err"; then return 1; fi
        sleep "$d"
    done
}

gh_retry "$T/all-jobs" "$T/gh-err" api --paginate -X GET "repos/$R/actions/runs/$RUN/jobs" \
    -f filter=all -f per_page=100 --jq '.jobs[]' \
    || { cat "$T/gh-err" >&2; die "could not list the jobs of run $RUN"; }
# Each job name's latest attempt, in the order GitHub listed them.
jq -c -s '(group_by(.name) | map(max_by(.run_attempt // 1) | .id)) as $keep
          | .[] | select(.id | IN($keep[]))' "$T/all-jobs" >"$T/jobs" \
    || die "the jobs of run $RUN did not parse"

attempt=$(gh api -X GET "repos/$R/actions/runs/$RUN" --jq '.run_attempt') \
    || die "could not read run $RUN"
case "$attempt" in ''|*[!0-9]*) die "run $RUN has no attempt number: $attempt" ;; esac

# The rule for one job's result, shared by the folded job's read and the
# verdict below.
RESULT_DEFS='
    def ts: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
    def ran_seconds:
      if ((.started_at // "") == "") or ((.completed_at // "") == "") then 0
      else (.completed_at | ts) - (.started_at | ts) end;
    def result:
      if .conclusion == "success" then "passed"
      elif .conclusion == "failure" and ((.runner_name // "") == "") then "not_run"
      elif .conclusion == "failure" or .conclusion == "timed_out" then "failed"
      elif .conclusion == "cancelled" and ((.runner_name // "") != "")
           and ran_seconds >= $timeout then "failed"
      else "not_run" end;'

# annotations <job id> <jq filter> <out>: the job's check-run annotations,
# every page, through the filter.
annotations() {
    gh api --paginate -X GET "repos/$R/check-runs/$1/annotations" -f per_page=100 \
        --jq ".[] | $2" >"$3"
}

# The folded job's suites, one {suite, result} per line.
: >"$T/fold"
folded_job=$(jq -c -s --arg name "$FOLDED_JOB" --argjson timeout "$TIMEOUT_SECONDS" "$RESULT_DEFS"'
    [.[] | select(.name == $name)] | last
    | if . == null then empty else {id, conclusion, result: result} end
    ' "$T/jobs") || die "could not read the jobs listed for run $RUN"
if [ -n "$folded_job" ]; then
    fold_result=$(jq -r '.result' <<<"$folded_job")
    suites_id=$(jq -r -s '[.[] | select(.name == "suites")] | last | .id // empty' "$T/jobs") \
        || die "could not read the jobs listed for run $RUN"
    fold_list=""
    if [ -n "$suites_id" ]; then
        annotations "$suites_id" \
            "select(.annotation_level == \"notice\" and .title == \"$FOLD_TITLE\") | .message" \
            "$T/fold-list" || die "could not read the annotations of run $RUN's suites job"
        fold_list=$(tail -n 1 "$T/fold-list")
    fi
    if [ -z "$fold_list" ]; then
        # A job skipped with no list folded nothing: the run has no short
        # suites, or its suites job failed, which the verdict reads apart.
        if [ "$(jq -r '.conclusion' <<<"$folded_job")" = skipped ]; then
            fold_list=""
        else
            fold_list=folded
        fi
    fi
    : >"$T/fold-failed"
    if [ "$fold_result" = failed ] && [ -n "$fold_list" ]; then
        # The failed suites the annotation names, one per line.
        annotations "$(jq -r '.id' <<<"$folded_job")" \
            "select(.annotation_level == \"failure\" and .title == \"$FAILED_TITLE\") | .message | split(\" \")[] | select(. != \"\")" \
            "$T/fold-failed" || die "could not read the annotations of run $RUN's folded job"
    fi
    named=0
    for s in $fold_list; do
        grep -qxF "$s" "$T/fold-failed" && named=1
    done
    for s in $fold_list; do
        r=$fold_result
        if [ "$fold_result" = failed ] && [ "$named" = 1 ] \
            && ! grep -qxF "$s" "$T/fold-failed"; then
            r=passed
        fi
        jq -n -c --arg s "$s" --arg r "$r" '{suite: $s, result: $r}' >>"$T/fold"
    done
fi

if ! jq -r -s --arg prefix "$JOB_PREFIX" --argjson timeout "$TIMEOUT_SECONDS" \
    --slurpfile fold "$T/fold" "$RESULT_DEFS"'
    ([.[] | select(.name == "suites") | .conclusion] | any(. == "success")) as $listed
    | [(.[] | select(.name | startswith($prefix))
        | {suite: (.name | ltrimstr($prefix)), result: result}), $fold[]] as $suites
    | ([$suites[] | select(.result == "failed") | .suite] | unique) as $failed
    | ([$suites[] | select(.result == "not_run") | .suite] | unique) as $not_run
    | (if ($not_run | length) > 0 then "none"
       elif ($failed | length) > 0 then "red"
       elif $listed and ($suites | length) > 0 then "green"
       else "none" end) as $verdict
    | "verdict=\($verdict)", "failed=\($failed | join(" "))", "not_run=\($not_run | join(" "))"
    ' "$T/jobs" >"$T/out"; then
    die "could not read the jobs listed for run $RUN"
fi

cat "$T/out"
echo "attempt=$attempt"
exit 0
