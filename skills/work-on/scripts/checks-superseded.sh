#!/usr/bin/env bash
# checks-superseded.sh -- a pull request's checks, less each cancelled check a
# newer run answers for. Part of the work-on skill.
#
# Usage: checks-superseded.sh --repo <owner/repo> --head <sha> < <checks>
#
# Input: a `pr-checks.sh --json name,bucket,startedAt,workflow,link` list.
# Output: the same list on one line, reduced by two rules, in order:
#
#   1. checks-superseded.jq, by name: a cancelled check goes when another
#      check of its workflow and name is pending or started later.
#   2. By run, only for a cancelled check rule 1 left that links to an Actions
#      run. A run cancelled before its matrix expanded lists the job under its
#      plain name (`gate`), and the run that replaced it lists the expanded
#      one (`gate (ubuntu-latest)`), so no name matches (shirabe#2972). The
#      runs at the head are read once:
#        gh api repos/<repo>/actions/runs?head_sha=<head>&per_page=100 --paginate
#      and the newest later run of the same workflow and event that wasn't
#      skipped decides. It is still going: the check reads pending, timed from
#      that run's start. It finished success: its own jobs are read, once per
#      run,
#        gh api repos/<repo>/actions/runs/<id>/jobs?filter=all&per_page=100 --paginate
#      and the check X is dropped when the run has a job named X or `X (...)`
#      and every one of them passed. Anything else: it stays.
#
# The event has to match because a workflow can run other jobs, or the same
# ones on other code, for another event. A run that passed isn't enough:
# GitHub reports a job that hit its timeout as cancelled, so a cancelled job
# may be one that hung, and a run that skipped it, or doesn't list it, says
# nothing about it. Every job of those names has to have passed because
# `build` and `build (release)` can be two jobs, so a `gate (...)` can also
# answer for a cancelled `gate` that the newer run no longer lists. The check
# list can't show all this: for each name, workflow and event, `gh pr checks`
# lists only the entry that started last, so a cancelled check can hide the
# newer run's job of its name, passed or skipped.
#
# A job passed when it is completed with success in the run's latest attempt.
# A repeat of the failed jobs lists the jobs it keeps under its own attempt, so
# a pass only an earlier one lists isn't part of it. Three limits, all towards
# refusing: a job only an earlier attempt lists (`gate`, cancelled before a
# re-run expanded it) keeps the check cancelled, and so does a job whose
# expanded names don't start with its plain one (a matrix job with a `name:` of
# its own, a reusable workflow's jobs), and so does a cancelled run that was
# re-run after the newer one was created.
#
# Runs are ordered by created_at, then id, as pr-checks.sh and coordinate's
# board-verdict.sh order them. A check's own startedAt can't stand in: a
# cancelled check can start after the run that replaced it was created. A
# cancelled run that was re-run after the newer run was created, or in the same
# second, has no settled order, so its check stays, even when the newer run is
# re-run later still: a re-run of some jobs keeps the others' earlier passes,
# and a pass from before the cancelled run's latest attempt started says
# nothing about it. Every job of a run is later than its creation, so the newer
# run's creation is compared with the start of that attempt. The
# board differs twice: a later completed run that wasn't skipped replaces a
# cancelled one there, where this needs the job to have passed in it; and it
# never looks at run_started_at, so it has no such unsettled re-run.
#
# Only a `cancel` entry is ever changed. When the runs or the jobs can't be
# read, are short of their count, list one twice (another may be missing) or
# lack a field the rule needs, the jobs' last attempt isn't the run's (one of
# the two reads is behind), or the check's run isn't among them or is another
# repository's, the cancelled check stays, with a line on stderr for a failed
# read: the caller then refuses, as it would for a real failure. Only a 5xx is
# tried again (three tries); a refused or rate-limited read is not.
#
# Exit codes: 0 the list is on stdout; 1 the input isn't a list of checks;
# 2 usage.
#
# Used by skills/execute/scripts/merge-verdict.sh (every merge verdict) and
# skills/coordinate/scripts/roadmap-held.sh (the checks failing on its pull
# request); merge-verdict_test.sh holds each case. Bash 3.2 and jq.
set -uo pipefail

PROG=checks-superseded
HERE=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 1
usage() { echo "usage: $PROG.sh --repo <owner/repo> --head <sha> < <checks>" >&2; exit 2; }

REPO='' HEAD=''
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) [ $# -ge 2 ] || usage; REPO=$2; shift 2 ;;
        --head) [ $# -ge 2 ] || usage; HEAD=$2; shift 2 ;;
        *) usage ;;
    esac
done
[[ $REPO =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ && $HEAD =~ ^[0-9a-f]{40}$ ]] || usage

CHECKS=$(jq -c -f "$HERE/checks-superseded.jq") || exit 1
[ -n "$CHECKS" ] || exit 1

# The id of the run of $repo a check links to, or null.
RUN_ID='def run_id: [ (.link // "") | strings
    | capture("^https?://[^/]+/(?<repo>[^/]+/[^/]+)/actions/runs/(?<id>[0-9]+)(/|$)")
    | select((.repo | ascii_downcase) == ($repo | ascii_downcase)) | .id | tonumber ][0];'
if ! jq -e --arg repo "$REPO" "$RUN_ID"' any(.[]; .bucket == "cancel" and run_id != null)' >/dev/null <<<"$CHECKS"; then
    printf '%s\n' "$CHECKS"
    exit 0
fi

keep() { echo "$PROG: $*; a cancelled check stays as it is" >&2; printf '%s\n' "$CHECKS"; exit 0; }

TMPD=$(mktemp -d) || keep "no temporary directory"
trap 'rm -rf "$TMPD"' EXIT
# read_pages <what> <path>: every page of a listing, to $TMPD/raw.
read_pages() {
    local try=1
    until gh api "$2" --paginate </dev/null >"$TMPD/raw" 2>"$TMPD/err"; do
        if [ "$try" -ge 3 ] || ! grep -Eq 'HTTP 5[0-9][0-9]' "$TMPD/err"; then
            keep "$1 could not be read: $(head -n 1 "$TMPD/err")"
        fi
        sleep "$try"
        try=$((try + 1))
    done
}
read_pages "the runs at $HEAD" "repos/$REPO/actions/runs?head_sha=$HEAD&per_page=100"
jq -sc --arg h "$HEAD" '
    (.[0].total_count) as $t | [ .[].workflow_runs[]? ] as $all
    | if ($t | type) != "number" or ($all | length) != $t then error("\($all | length) runs of \($t)")
      elif any($all[]; (.id | type) != "number" or (.workflow_id | type) != "number"
                       or any(.status, .event, .created_at, .run_started_at, .head_sha; type != "string"))
      then error("a run outside its pattern")
      elif ($all | map(.id) | unique | length) != $t then error("a run listed twice")
      else [ $all[] | select(.head_sha == $h) ] end' "$TMPD/raw" >"$TMPD/runs" 2>"$TMPD/err" \
    || keep "the runs at $HEAD could not be read: $(head -n 1 "$TMPD/err")"

# What the newest later run says of a cancelled check of run $id: {read: <its
# id>} when it finished success, so its jobs decide, {pending: <its start>}
# while it is going, or {}.
ANSWER='def answer($id):
    [ $runs[0][] | select(.id == $id and .status == "completed") ][0] as $r
    | if $r == null then {} else
        ([ $runs[0][]
           | select(.workflow_id == $r.workflow_id and .event == $r.event
                    and [.created_at, .id] > [$r.created_at, $r.id]
                    and .conclusion != "skipped") ]
         | max_by([.created_at, .id])) as $n
        | if $n == null or $n.created_at < $r.run_started_at
             or ($n.created_at == $r.run_started_at and $r.run_attempt != 1) then {}
          elif $n.status != "completed" then {pending: $n.run_started_at}
          elif $n.conclusion == "success" then {read: $n.id}
          else {} end
      end;'
IDS=$(jq -r --arg repo "$REPO" --slurpfile runs "$TMPD/runs" "$RUN_ID$ANSWER"'
    [ .[] | select(.bucket == "cancel") | run_id | values | answer(.).read | values ] | unique | .[]' \
    <<<"$CHECKS" 2>"$TMPD/err") || keep "the runs at $HEAD could not be judged: $(head -n 1 "$TMPD/err")"

# The deciding runs' jobs, each name at its highest attempt: one
# {run, name, passed} a line.
: >"$TMPD/jobs" || keep "no temporary file"
for id in $IDS; do
    read_pages "the jobs of run $id" "repos/$REPO/actions/runs/$id/jobs?filter=all&per_page=100"
    jq -sc --argjson id "$id" --slurpfile runs "$TMPD/runs" '
        (.[0].total_count) as $t | [ .[].jobs[]? ] as $all
        | ([ $runs[0][] | select(.id == $id) ][0].run_attempt) as $latest
        | if ($t | type) != "number" or ($all | length) != $t then error("\($all | length) jobs of \($t)")
          elif any($all[]; (.id | type) != "number" or (.run_attempt | type) != "number"
                           or any(.status, .name; type != "string"))
          then error("a job outside its pattern")
          elif ($all | map(.id) | unique | length) != $t then error("a job listed twice")
          elif ($all | map(.run_attempt) | max) != $latest then error("its last attempt is not the run\u0027s")
          else $all | group_by(.name)[] | (map(.run_attempt) | max) as $top
            | .[] | select(.run_attempt == $top)
            | {run: $id, name, passed: (.run_attempt == $latest and .status == "completed" and .conclusion == "success")} end' \
        "$TMPD/raw" >>"$TMPD/jobs" 2>"$TMPD/err" \
        || keep "the jobs of run $id could not be read: $(head -n 1 "$TMPD/err")"
done

jq -c --arg repo "$REPO" --slurpfile runs "$TMPD/runs" --slurpfile jobs "$TMPD/jobs" "$RUN_ID$ANSWER"'
    # Whether run $id has job $name, plain or expanded, and all of it passed.
    def job_passed($id; $name):
        [ $jobs[] | select(.run == $id)
          | select(.name == $name or (.name | startswith($name + " (") and endswith(")"))) ]
        | length > 0 and all(.[]; .passed);
    map(if .bucket != "cancel" or run_id == null then .
        else answer(run_id) as $a | (.name // "") as $name
          | if $a.read != null and job_passed($a.read; $name) then empty
            elif $a.pending != null then .bucket = "pending" | .startedAt = $a.pending
            else . end
        end)' <<<"$CHECKS" >"$TMPD/out" 2>"$TMPD/err" \
    || keep "the runs at $HEAD could not be judged: $(head -n 1 "$TMPD/err")"
cat "$TMPD/out"
