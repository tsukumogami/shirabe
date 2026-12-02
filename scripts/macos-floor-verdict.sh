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
# It reads the run's jobs with the jobs endpoint's filter=latest, every page,
# so a job that passed in an earlier attempt is still listed after a re-run
# of the failed ones. Each job named "macOS floor: <suite>" gets one result:
#
#   passed   conclusion success
#   failed   conclusion failure with a runner_name, or timed_out; or cancelled
#            with a runner_name and at least 90 minutes between started_at
#            and completed_at. GitHub can end a job it never gave a runner as
#            failure, so a failure with an empty runner_name is not run.
#            90 minutes is the floor job's own timeout-minutes in
#            macos-floor.yml, so a job GitHub stopped at the timeout ran at
#            least that long; change the two together.
#   not run  anything else: never given a runner, cancelled before the
#            timeout, skipped or unfinished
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
# Read-only: it makes two GET calls and writes nothing.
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

[ "$#" -eq 1 ] || die "usage: macos-floor-verdict.sh <run-id>"
RUN=$1
case "$RUN" in ''|*[!0-9]*) die "the run id is not a number: $RUN" ;; esac
[ -n "${GITHUB_REPOSITORY:-}" ] || die "GITHUB_REPOSITORY is not set"
command -v gh >/dev/null 2>&1 || die "gh is required"
command -v jq >/dev/null 2>&1 || die "jq is required"

T=$(mktemp -d "${TMPDIR:-/tmp}/macos-floor-verdict.XXXXXX") || die "mktemp failed"
trap 'rm -rf "$T"' EXIT

R=$GITHUB_REPOSITORY

gh api --paginate -X GET "repos/$R/actions/runs/$RUN/jobs" \
    -f filter=latest -f per_page=100 --jq '.jobs[]' >"$T/jobs" \
    || die "could not list the jobs of run $RUN"

attempt=$(gh api -X GET "repos/$R/actions/runs/$RUN" --jq '.run_attempt') \
    || die "could not read run $RUN"
case "$attempt" in ''|*[!0-9]*) die "run $RUN has no attempt number: $attempt" ;; esac

if ! jq -r -s --arg prefix "$JOB_PREFIX" --argjson timeout "$TIMEOUT_SECONDS" '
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
      else "not_run" end;
    ([.[] | select(.name == "suites") | .conclusion] | any(. == "success")) as $listed
    | [.[] | select(.name | startswith($prefix))
       | {suite: (.name | ltrimstr($prefix)), result: result}] as $suites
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
