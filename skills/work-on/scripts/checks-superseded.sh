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
#      skipped decides. It finished success: the cancelled check is dropped.
#      It is still going: the check reads pending, timed from that run's
#      start. Anything else: it stays.
#
# The event has to match because a workflow can run other jobs, or the same
# ones on other code, for another event. A passing run answers whole: when it
# skipped the job the cancelled run was on, that check goes too, as it does by
# name.
#
# Runs are ordered by created_at, then id, as pr-checks.sh and coordinate's
# board-verdict.sh order them. A check's own startedAt can't stand in: a
# cancelled check can start after the run that replaced it was created. A
# cancelled run that was re-run after the newer run started, or in the same
# second, has no settled order, so its check stays. The board differs twice:
# it reads each run's own jobs, so a later completed run that wasn't skipped
# replaces a cancelled one, where this needs that run to have passed; and it
# never looks at run_started_at, so it has no such unsettled re-run.
#
# Only a `cancel` entry is ever changed. When the runs can't be read, are
# short of their count, list a run twice (another may be missing) or lack a
# field the rule needs, or the check's run isn't among them or is another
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
TRY=1
until gh api "repos/$REPO/actions/runs?head_sha=$HEAD&per_page=100" --paginate \
    </dev/null >"$TMPD/raw" 2>"$TMPD/err"; do
    if [ "$TRY" -ge 3 ] || ! grep -Eq 'HTTP 5[0-9][0-9]' "$TMPD/err"; then
        keep "the runs at $HEAD could not be read: $(head -n 1 "$TMPD/err")"
    fi
    sleep "$TRY"
    TRY=$((TRY + 1))
done
jq -sc --arg h "$HEAD" '
    (.[0].total_count) as $t | [ .[].workflow_runs[]? ] as $all
    | if ($t | type) != "number" or ($all | length) != $t then error("\($all | length) runs of \($t)")
      elif any($all[]; (.id | type) != "number" or (.workflow_id | type) != "number"
                       or any(.status, .event, .created_at, .run_started_at, .head_sha; type != "string"))
      then error("a run outside its pattern")
      elif ($all | map(.id) | unique | length) != $t then error("a run listed twice")
      else [ $all[] | select(.head_sha == $h) ] end' "$TMPD/raw" >"$TMPD/runs" 2>"$TMPD/err" \
    || keep "the runs at $HEAD could not be read: $(head -n 1 "$TMPD/err")"

jq -c --arg repo "$REPO" --slurpfile runs "$TMPD/runs" "$RUN_ID"'
    # What the newest later run says of a cancelled check of run $id:
    # "passed", {pending: <its start>} or "none".
    def answer($id):
        [ $runs[0][] | select(.id == $id and .status == "completed") ][0] as $r
        | if $r == null then "none" else
            ([ $runs[0][]
               | select(.workflow_id == $r.workflow_id and .event == $r.event
                        and [.created_at, .id] > [$r.created_at, $r.id]
                        and .conclusion != "skipped") ]
             | max_by([.created_at, .id])) as $n
            | if $n == null or $n.run_started_at < $r.run_started_at
                 or ($n.run_started_at == $r.run_started_at and $r.run_attempt != 1) then "none"
              elif $n.status != "completed" then {pending: $n.run_started_at}
              elif $n.conclusion == "success" then "passed"
              else "none" end
          end;
    map(if .bucket != "cancel" then .
        else run_id as $id
          | (if $id == null then "none" else answer($id) end) as $a
          | if $a == "passed" then empty
            elif $a == "none" then .
            else .bucket = "pending" | .startedAt = $a.pending end
        end)' <<<"$CHECKS" >"$TMPD/out" 2>"$TMPD/err" \
    || keep "the runs at $HEAD could not be judged: $(head -n 1 "$TMPD/err")"
cat "$TMPD/out"
