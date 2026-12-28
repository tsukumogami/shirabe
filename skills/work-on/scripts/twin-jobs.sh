#!/usr/bin/env bash
# twin-jobs.sh -- did the hosted jobs a run left its checks to report at the
# pull request's head, and pass?
# Part of the work-on skill
#
# Usage: twin-jobs.sh [--cancelled <file>] [--any-event] <twins.json>
#
# <twins.json> is an array of {key, workflow, job, checks, many, names, legs,
# others}: a workflow file, a job of it as the verification map or a placement
# names it, `checks`, a regular expression over the names GitHub reports that
# job's checks by, `many`, whether those may be more than one, `names`, every
# name its own checks can have, `legs`, how many checks it reports at least,
# and `others`, a regular expression over the names the other jobs of its
# workflow can report (all from ci-argv-jobs.sh twins). Without `checks` the
# job is matched by `job` itself; with `checks` and no `many`, it counts as
# many. Without `names` no check is set aside, without `legs` one check is
# enough, and without `others` every matching check is the job's own. The
# current branch's pull request is read.
#
# A matching check is one of three things:
#
#   its own      no other job can report the name, and `names`, when it is
#                known, holds it.
#   set aside    another job can, and `names` is known and doesn't hold it. It
#                decides nothing.
#   unclear      any other: both can report it, or neither is known to. It
#                has to have passed, and it never shows by itself that the
#                job ran, or that it failed.
#
# Prints {"head": <sha>, "twins": [<the twin> + {state, why, ended}]}, `ended`
# the conclusions of the completed runs of its workflow that were read, and
# `state` one of:
#
#   passed    the job reported and every leg of it the twin names succeeded: at
#             least one check is its own, at least `legs` are listed in one
#             run, and all that aren't set aside succeeded. When `names`
#             is known, only a check whose name it holds counts as a leg.
#   waiting   nothing says so yet and a run of the workflow at the head is not
#             completed. GitHub lists a job only once the jobs it needs are
#             done, so a job that isn't listed may still be on its way.
#   failed    a check of its own failed, timed out or was cancelled.
#   absent    every run of the workflow at the head is completed, or there is
#             none, and the job isn't in the newest one, or was skipped or
#             ended neutral there. Neither ran the check, so neither is a
#             pass, and nothing at the head can report it any more. So is a
#             job with fewer checks than legs, one with no check of its own,
#             and one with an unclear check that didn't pass.
#
# What is read, and why that is enough:
#
#   - The workflow's runs at the head that pull_request started. The newest,
#     by creation time and then id, decides: marking a draft ready starts a
#     second run at the same head, which may list legs the draft's run left
#     out. A pull_request_target run never counts, whether it passed or is
#     still going: it usually checks out the base branch, so its pass says
#     nothing about the change. With --any-event the newest run of each event
#     is read, whatever the event, and the job is judged over all of them: a
#     caller asks this way whether a check may still show up on the pull
#     request, and a push run that skipped the job says nothing about the
#     pull request's run that failed it.
#   - The jobs of that run's current attempt. A partial re-run copies the jobs
#     it kept into the new attempt, so one attempt is the whole run, and a job
#     an earlier attempt skipped under its bare name, before its matrix was
#     read, is not mistaken for the legs that ran later. Every attempt is
#     fetched and the current one picked here: GitHub's latest-attempt filter
#     often answers HTTP 502.
#   - While the newest run is still going, a twin counts as passed only when
#     it names one check. A name that may cover several (a bare matrix job, a
#     reusable call, a name with an expression) waits for the run to complete,
#     since a leg that isn't listed yet is one it relies on.
#
# --cancelled names ci_cancelled_after_merge.txt, the checks
# ci-cancel-after-merge.sh accepted on a MERGED pull request, one
# `<name>\t<workflow>\t<link>` line each: a cancelled leg whose link is listed
# there counts as passed, as it does for ci_passing.
#
# Exit codes: 0 the states were printed, whatever they are; 2 usage, or
# GitHub could not be read, the reason on stderr. A caller holds on 2: it is
# never "not reported".
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

PROG=twin-jobs
die() { echo "$PROG: $*" >&2; exit 2; }

CANCELLED=/dev/null
if [ "${1-}" = --cancelled ]; then
    [ $# -ge 2 ] || die "--cancelled needs a file"
    CANCELLED=$2
    shift 2
fi
ANY=false
if [ "${1-}" = --any-event ]; then
    ANY=true
    shift
fi
[ $# -eq 1 ] || die "usage: twin-jobs.sh [--cancelled <file>] [--any-event] <twins.json>"
TWINS=$1

HERE=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 2
# shellcheck source=SCRIPTDIR/pr-url.sh
. "$HERE/pr-url.sh" || die "cannot load pr-url.sh"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/twin-jobs.XXXXXX") || exit 2
trap 'rm -rf "$TMP"' EXIT

jq -e 'type == "array" and all(.[]; (.workflow | type) == "string" and (.job | type) == "string")' "$TWINS" >/dev/null \
    || die "$TWINS is not a list of twins"

gh pr view --json headRefOid,url --jq '[.headRefOid, .url] | @tsv' </dev/null >"$TMP/pr" \
    || die "the pull request could not be read"
IFS=$'\t' read -r HEAD PR_URL <"$TMP/pr"
[[ ${HEAD:-} =~ ^[0-9a-f]{40}$ ]] || die "the pull request's head [${HEAD:-}] is not a sha"
pr_url_parse "${PR_URL:-}" || die "the pull request's URL [${PR_URL:-}] can't be read"

# read_api <out> <path>: every page of a GitHub listing, a 5xx tried again
# after each of GH_RETRY_DELAYS seconds, as pr-checks.sh does.
read_api() {
    local out=$1 path=$2 d delays=${GH_RETRY_DELAYS:-2 5 10} re='^[0-9]+( [0-9]+)*$'
    [[ $delays =~ $re ]] || delays="2 5 10"
    for d in $delays last; do
        gh api --method GET "$path" --hostname "$PR_HOST" --paginate </dev/null >"$out" 2>"$out.err" && return 0
        if [ "$d" = last ] || ! grep -Eq 'HTTP 5[0-9][0-9]' "$out.err"; then
            die "could not read $path: $(head -n 1 "$out.err")"
        fi
        sleep "$d"
    done
}

# The runs at the head. A listing shorter than its own count is a failed read:
# a run left out of it could be the one that decides.
read_api "$TMP/runs.raw" "repos/$PR_OWNER/$PR_REPO/actions/runs?head_sha=$HEAD&per_page=100"
jq -sc --arg h "$HEAD" --argjson any "$ANY" '
    (.[0].total_count) as $t | [.[].workflow_runs[]?] as $all
    | if ($t | type) != "number" or ($all | length) != $t then error("\($all | length) runs of \($t)")
      elif any($all[]; (.id | type) != "number" or (.status | type) != "string" or (.path | type) != "string"
                       or (.event | type) != "string" or (.created_at | type) != "string") then error("a run outside its pattern")
      else [$all[] | select(.head_sha == $h and ($any or .event == "pull_request"))
            | {id, status, conclusion, created_at, event, group: (if $any then .event else "" end), attempt: (.run_attempt // 1), path: (.path | split("@")[0])}] end' \
    "$TMP/runs.raw" >"$TMP/runs.json" 2>"$TMP/jqerr" \
    || die "the runs at $HEAD could not be read: $(head -n 1 "$TMP/jqerr")"

# The newest run of each twin's workflow (of each event's, with --any-event),
# and those runs' jobs.
jq -c --slurpfile runs "$TMP/runs.json" '
    [.[].workflow | ltrimstr("./")] | unique
    | map(. as $w | [$runs[0][] | select(.path == $w)]
          | group_by(.group)[] | max_by([.created_at, .id]))' \
    "$TWINS" >"$TMP/newest.json" || die "the newest runs could not be picked"
echo '[]' >"$TMP/jobs.json"
for id in $(jq -r '.[].id' "$TMP/newest.json"); do
    read_api "$TMP/jobs.raw" "repos/$PR_OWNER/$PR_REPO/actions/runs/$id/jobs?filter=all&per_page=100"
    jq -sc --argjson id "$id" --slurpfile acc "$TMP/jobs.json" '
        (.[0].total_count) as $t | [.[].jobs[]?] as $all
        | if ($t | type) != "number" or ($all | length) != $t then error("\($all | length) jobs of \($t)")
          elif any($all[]; (.name | type) != "string" or (.status | type) != "string") then error("a job outside its pattern")
          else $acc[0] + [$all[] | {run: $id, attempt: (.run_attempt // 1), name, status, conclusion, link: (.html_url // "")}] end' \
        "$TMP/jobs.raw" >"$TMP/jobs.next" 2>"$TMP/jqerr" \
        || die "the jobs of run $id could not be read: $(head -n 1 "$TMP/jqerr")"
    mv "$TMP/jobs.next" "$TMP/jobs.json"
done

jq -c --arg head "$HEAD" --slurpfile runs "$TMP/runs.json" --slurpfile newest "$TMP/newest.json" \
    --slurpfile jobs "$TMP/jobs.json" --rawfile cancelled "$CANCELLED" '
    ($cancelled | split("\n") | map(split("\t")[2] // empty)) as $let
    | def ok: .conclusion == "success" or (.conclusion == "cancelled" and .link != "" and (.link as $l | any($let[]; . == $l)));
      def words: map("\(.name) \(.conclusion // .status)") | join(", ");
      {head: $head, twins: [.[] | . as $t
        | (.workflow | ltrimstr("./")) as $w
        | ([$runs[0][] | select(.path == $w and .status != "completed")] | length > 0) as $open
        | [$newest[0][] | select(.path == $w)] as $read
        | [$read[] as $run | $jobs[0][] | select(.run == $run.id) | . + {current: $run.attempt}] as $all
        # An attempt newer than the run listing: a re-run began in between.
        | any($all[]; .attempt > .current) as $moved
        | [$all[] | select(.attempt == .current)
           | select(if $t.checks == null then .name == $t.job else (.name | test($t.checks)) end)
           | .name as $n
           | (($t.others // null) != null and ($n | test($t.others))) as $other
           | (($t.names // null) == null or ($t.names | index([$n])) != null) as $mine
           | select($mine or ($other | not))
           | . + {mine: $mine, own: ($mine and ($other | not))}] as $legs
        | ($t.legs // 1) as $want
        | ($t.checks != null and $t.many != false) as $many
        | [$legs[] | select(.status == "completed" and (ok | not))] as $bad
        | [$bad[] | select(.own and .conclusion != "skipped" and .conclusion != "neutral")] as $broke
        | ([$read[] as $run | [$legs[] | select(.mine and .run == $run.id)] | select(any(.[]; .own)) | length] | max // 0) as $most
        | $t + {ended: [$read[] | select(.status == "completed") | .conclusion]} + (
            if $moved then {state: "waiting", why: "its workflow is being run again"}
            elif ($broke | length) > 0 then {state: "failed", why: ($broke | words)}
            elif $most >= $want and all($legs[]; .status == "completed" and ok)
                 and (($many | not) or all($read[]; .status == "completed")) then {state: "passed", why: ($legs | words)}
            elif $open then {state: "waiting", why: "a run of its workflow is not completed"}
            elif ($read | length) == 0 then {state: "absent", why: "its workflow has no pull request run at the head"}
            elif ($bad | length) > 0 then {state: "absent", why: ($bad | words)}
            elif $most > 0 then {state: "absent", why: "\($most) of its \($want) checks are listed: \($legs | words)"}
            elif ($legs | length) > 0 then {state: "absent", why: "only checks another job can report too: \($legs | words)"}
            else {state: "absent", why: "its workflow completed without reporting it"} end)]}' \
    "$TWINS" || die "the jobs could not be compared with the twins"
