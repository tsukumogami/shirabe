#!/usr/bin/env bash
# checks-newest.sh -- judge a pull request's checks by the newest run of each
# workflow at its head.
# Part of the work-on skill
#
# Until a new run lists a job, GitHub still shows that job's result from the
# older run. pr-checks.sh passes every --json list through here, so all its
# readers get one answer.
#
# Usage: checks-newest.sh [<number> | <url> | <branch>] [--repo <owner/repo>]
#                         [--workflows-out <file>] < list.json
#
# The list on stdin is pr-checks.sh's, with every field it knows, and each
# job's `attempt` where that script built the list itself. The judged
# list goes to stdout, and one line per check that doesn't stand to stderr.
# --workflows-out gets one object per workflow at the head, for a relevant
# check the list doesn't have.
#
# The rules:
#   - Runs are keyed by workflow and event, and the newest is the one created
#     last, then the one with the highest id. A run GitHub ties only to other
#     pull requests doesn't count; one it ties to none does.
#   - A run that skipped every job doesn't replace the earlier run of its
#     workflow and event: below, the newest run is the newest one that didn't,
#     or the newest of all when every run did. So a failure stays until that run
#     is repeated and passes, or until a new push, even when what it complained
#     of is gone. A run from before the ready event is replaced all the same when
#     that event starts the workflow. When that can't be told, waiting can't
#     settle it, whatever the earlier run ended as.
#   - Beside checks whose links name runs, one whose link names none, as one a
#     job writes through the API, is from its workflow's only run at the head, in
#     its first attempt. When there is no such run, a pass or a skip doesn't
#     count. One without a workflow name never has such a run, even when no
#     check's link names one.
#   - A result from the newest run stands. One from an older run is pending
#     while the newest is going, and so is a pass or a skip from before that
#     run's latest attempt started. Once that has ended, its own job of the same
#     name decides for a passed or skipped check. A plain name the newest run
#     skipped answers for its matrix names, as skipped. A passed check the
#     newest run doesn't list hasn't passed, and a skipped one is dropped. A
#     failed check stays, and so does a cancelled one: merge-verdict.sh and
#     /coordinate's roadmap-held.sh then ask checks-superseded.sh whether a newer
#     run answers for it. Both also stay where waiting can't settle another
#     answer, since they can still be fixed.
#   - A repeat lists the jobs it keeps under its own attempt. So once a run's
#     latest attempt has ended, a job only an earlier one lists isn't part of
#     it: a pass doesn't count, and a skip is dropped, or hasn't passed when
#     the run ended badly.
#   - Where a listed check links to a run of a workflow, the newest run of that
#     workflow that didn't skip every job leaves a pending entry while it is
#     going, and an entry that hasn't passed when it ended badly with nothing to
#     show for it.
#   - A check skipped before the pull request was marked ready doesn't count
#     when its workflow's file has an `if:` with `draft` anywhere in its value,
#     or one that can't be read for certain, or it is a job of a called workflow
#     in this repository whose file has one. A condition in another repository's
#     workflow, or one passed on through an input, a job's output or an `env:`
#     whose name doesn't say so, isn't seen. A condition is looked for only in
#     runs that `pull_request` or `pull_request_target` started: a skip in any
#     other run counts. A step skipped inside a job that passed isn't seen
#     either, so that job counts as passed. A skipped job of a called workflow is
#     named on stderr when the skip counts and its workflow calls another
#     repository's.
#   - Such a check skipped by a run created in the first 60 seconds after the
#     ready event may still have seen the draft, and so may any check it skipped
#     when the workflow files can't be read. It counts when that run is the only
#     one since the event, the event starts the workflow, and either a run from
#     before the event is there or `types` has ready_for_review alone. When only
#     that last part is missing, a second run is waited for. In every other case
#     the check doesn't count, and the message names the runs.
#   - A commit status stands as it is: it belongs to no run.
#   - Once the pull request is marked ready, a workflow whose `types` name
#     ready_for_review is judged by a run created from that moment on. A run
#     right after a push can look like that one, so nothing of it is judged in
#     the first 60 seconds, counted on GitHub's clock.
#   - Triggers that can't be told are needed only while the workflow has no run
#     from after that moment. Until 60 seconds have passed it's pending, and
#     then waiting can't settle it. With such a run, its result counts, unless
#     it skipped every job. A run whose file isn't among the workflow files read
#     is one whose triggers can't be told, except GitHub's own, under dynamic/.
#   - An open pull request that isn't a draft and changed in the last 60 seconds,
#     with no ready event as new as that change, may just have been marked ready.
#     Until the 60 seconds are over, whatever the wait limit says, what counts as
#     passed or skipped, or can't be settled, is pending. That holds only where
#     it can matter: a workflow file starts on ready, has a condition on drafts,
#     or can't be read. A comment or a push is such a change too.
#   - Such a workflow with no run at the head is pending too, unless it doesn't
#     run for this change: a push starts it as well, the pull request merges
#     without a conflict, another workflow has a run at the head, and 60
#     seconds have passed since the head's first run. A workflow isn't waited
#     for either when GitHub's list of workflows gives it a state that starts
#     `disabled_`; one that list doesn't name is waited for, and a list that
#     can't be read fails the read. A disabled workflow that has a run at the
#     head is judged by it like any other.
#   - The wait for something that isn't listed ends after
#     SHIRABE_CHECKS_WAIT_LIMIT seconds (7200), counted from the later of the
#     ready event and the newest run's start. A job listed as queued or running
#     stays pending.
#
# What waiting can't settle has the bucket `unreadable` and the state
# UNSETTLED: the wait ran out, the newest run ended without the check, or a
# workflow's triggers can't be told: its file is cut short, can't be read or
# writes them in a form this script doesn't know. When that newest run ended in
# any other way than success, skipped or neutral the state is MISSING, since the
# run can still be fixed, approved or repeated.
#
# A read GitHub refuses (no permission, not found) gives the same answer next
# time, so the checks that rest on it are UNSETTLED too. Any other failed read,
# a rate limit included, is read again on the next call. For the workflow files
# that ends with the limit above: from then on they count as unreadable.
#
# `pull_request` triggers are read at the merge commit GitHub runs them from,
# or at the head when there is none, and `pull_request_target` ones on the
# default branch. They are read only after a ready event, or in those 60 seconds
# after a change.
#
# Exit codes: 0 the judged list is printed; 1 a read failed and may pass next
# time, reason on stderr and no list; 2 usage. When a read failed and the list
# on stdin has a failed check, a line starting "checks-newest: failed at this
# head" names it too: merge-verdict.sh then still answers with the failed check.
#
# Bash 3.2: no associative arrays, no mapfile.
set -uo pipefail

PROG=checks-newest
usage() { echo "$PROG: $*" >&2; echo "usage: checks-newest.sh [<number> | <url> | <branch>] [--repo <owner/repo>] [--workflows-out <file>] < list.json" >&2; exit 2; }
no() {
    echo "$PROG: $*" >&2
    [ -z "${T-}" ] || [ ! -s "$T/list.json" ] || jq -r --arg p "$PROG" '
        [ .[] | select(.bucket == "fail") | "\(.name) (\(.workflow // ""))" | gsub("[[:cntrl:]]"; " ") ] | unique
        | if length > 0 then "\($p): failed at this head: \(join(", "))" else empty end' "$T/list.json" >&2 2>/dev/null
    exit 1
}

SELECTOR="" REPO_ARG="" WF_OUT=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) [ $# -ge 2 ] || usage "--repo needs a value"; REPO_ARG=$2; shift 2 ;;
        --workflows-out) [ $# -ge 2 ] || usage "--workflows-out needs a file"; WF_OUT=$2; shift 2 ;;
        -*) usage "unknown flag [$1]" ;;
        *) [ -z "$SELECTOR" ] || usage "a second pull request [$1]"; SELECTOR=$1; shift ;;
    esac
done

HERE=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 1
# shellcheck source=pr-url.sh
. "$HERE/pr-url.sh" || no "pr-url.sh not found at $HERE/pr-url.sh"

# knob <name> <default>: a whole number of seconds from the environment.
knob() {
    local v=${!1-}
    if [ -z "$v" ]; then printf '%s' "$2"
    elif [[ $v =~ ^[0-9]{1,7}$ ]]; then printf '%s' "$((10#$v))"
    else echo "$PROG: ignoring $1 [$v] (want a whole number of seconds); using $2" >&2; printf '%s' "$2"; fi
}
SETTLE=60
LIMIT=$(knob SHIRABE_CHECKS_WAIT_LIMIT 7200)

T=$(mktemp -d "${TMPDIR:-/tmp}/checks-newest.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
cat >"$T/list.json"
jq -e 'type == "array" and all(.[]; type == "object")' "$T/list.json" >/dev/null 2>"$T/err" || no "the list is not a list of checks"
[ -z "$WF_OUT" ] || echo '[]' >"$WF_OUT" || no "could not write $WF_OUT"
as_is() { cat "$T/list.json"; exit 0; }
# No check at all is never green, so there is nothing to judge.
[ "$(jq length "$T/list.json")" != 0 ] || as_is
FROM_RUNS=$(jq 'any(.[]; ((.workflow // "") + (.event // "")) != "" and ((.workflow // "") == "" or ((.link // "") | test("/actions/runs/[0-9]+"))))' "$T/list.json")

# api <out> <args...>: one gh api call on the pull request's host; a 5xx is
# tried again after 2 and 5 s (GH_RETRY_DELAYS overrides the waits).
api() {
    local out=$1 d delays=${GH_RETRY_DELAYS:-2 5}
    shift
    [[ $delays =~ ^[0-9]+( [0-9]+)*$ ]] || delays="2 5"
    for d in $delays last; do
        gh api "$@" --hostname "$PR_HOST" </dev/null >"$out" 2>"$T/err" && return 0
        [ "$d" != last ] && grep -Eq 'HTTP 5[0-9][0-9]' "$T/err" || return 1
        sleep "$d"
    done
}
why() { head -n 1 "$T/err"; }
# refused: the read's answer stays the same however often it's asked. A rate
# limit is a 403 too, and passes.
refused() { grep -Eiq 'resource not accessible|HTTP 40[134]' "$T/err" && ! grep -Eiq 'rate limit|abuse' "$T/err"; }
# unread <what>: a read failed. Refused, no passed or skipped check of a run
# counts; otherwise there is no list.
unread() {
    local said
    said="$1: $(why)"
    refused || no "$said"
    [ -z "$WF_OUT" ] || jq -nc --arg w "$said" '[{path: "*", listed: false, state: "UNSETTLED", bucket: "unreadable", startedAt: "", note: $w}]' >"$WF_OUT" \
        || no "could not write $WF_OUT"
    echo "$PROG: $said, so no check of a run counts as passed" >&2
    jq -c '[ .[] | if (.bucket | IN("pass", "skipping")) and ((.workflow // "") + (.event // "")) != ""
                   then . + {state: "UNSETTLED", bucket: "unreadable", startedAt: ""} else . end ]
        | if any(.[]; .bucket | IN("pass", "skipping") | not) then .
          else . + [{name: "GitHub Actions", workflow: "", link: "", event: "", description: "", completedAt: "",
                     state: "UNSETTLED", bucket: "unreadable", startedAt: ""}] end' "$T/list.json"
    exit 0
}

# ---- the pull request --------------------------------------------------------
gh pr view ${SELECTOR:+"$SELECTOR"} ${REPO_ARG:+--repo "$REPO_ARG"} --json url,headRefOid --jq '[.url, .headRefOid] | @tsv' \
    </dev/null >"$T/pr" 2>"$T/err" || unread "the pull request could not be read"
IFS=$'\t' read -r URL HEAD <"$T/pr"
pr_url_parse "$URL" || no "the pull request's URL can't be read: gh answered [$URL]"
[[ $HEAD =~ ^[0-9a-f]{40}$ ]] || no "the pull request's head [$HEAD] is not a sha"
N=${URL##*/}
[[ $N =~ ^[0-9]+$ ]] || no "the pull request's number can't be read from [$URL]"
REPO="$PR_OWNER/$PR_REPO"

api "$T/facts.raw" graphql --include -f owner="$PR_OWNER" -f name="$PR_REPO" -F pr="$N" -f query='
    query($owner: String!, $name: String!, $pr: Int!) { repository(owner: $owner, name: $name) { pullRequest(number: $pr) {
      state isDraft mergeable updatedAt
      timelineItems(itemTypes: [READY_FOR_REVIEW_EVENT], last: 1) { nodes { ... on ReadyForReviewEvent { createdAt } } } } } }' \
    || unread "when the pull request was marked ready could not be read"
# The answer's own time: this machine's clock can be minutes off GitHub's.
DATE=$(tr -d '\r' <"$T/facts.raw" | awk 'tolower($1) == "date:" { sub(/^[^:]*: */, ""); print; exit } /^$/ { exit }')
FACTS=$(tr -d '\r' <"$T/facts.raw" | awk 'body { print } /^$/ { body = 1 }' | jq -ce --arg d "$DATE" '
    .data.repository.pullRequest
    | if (.timelineItems.nodes | type) != "array" or (.isDraft | type) != "boolean" then error("no pull request in the answer") else . end
    | {now: ($d | strptime("%a, %d %b %Y %H:%M:%S GMT") | mktime), open: (.state == "OPEN"), mergeable: (.mergeable == "MERGEABLE"),
       updated: (.updatedAt | fromdateiso8601), draft: .isDraft,
       ready: (if .isDraft then null else (.timelineItems.nodes[-1].createdAt // null) | if . then fromdateiso8601 else null end end)}' 2>"$T/err") \
    || no "when the pull request was marked ready could not be read: $(why)"
READY=$(jq '.ready' <<<"$FACTS")
# Just changed, and no ready event to explain it: it may have been marked ready.
FRESH=$(jq --argjson s "$SETTLE" '.open and (.draft | not) and .now - .updated < $s and (.ready == null or .ready < .updated)' <<<"$FACTS")
[ "$FROM_RUNS" = true ] || [ "$READY" != null ] || [ "$FRESH" = true ] || as_is

# ---- the runs at the head ---------------------------------------------------
api "$T/runs.raw" --method GET "repos/$REPO/actions/runs?head_sha=$HEAD&per_page=100" --paginate \
    || unread "the runs at $HEAD could not be read"
jq -sc --arg h "$HEAD" --argjson pr "$N" '
    (.[0].total_count) as $t | [ .[].workflow_runs[]? ] as $all
    | if ($t | type) != "number" or ($all | length) != $t then error("\($all | length) runs of \($t)")
      elif any($all[]; (.id | type) != "number" or (.status | type) != "string" or (.workflow_id | type) != "number"
                       or (.event | type) != "string" or ((.created_at | try fromdateiso8601 catch null) == null))
      then error("a run outside its pattern")
      else [ $all[] | select(.head_sha == $h)
             | {id, name, workflow_id, event, status, conclusion, run_attempt, created_at, run_started_at, updated_at, html_url,
                path: ((.path // "") | split("@")[0] // ""),
                ours: (((.pull_requests // []) | length) == 0 or any(.pull_requests[]; .number == $pr))} ] end' \
    "$T/runs.raw" >"$T/runs.json" 2>"$T/err" || no "the runs at $HEAD could not be read: $(why)"

# ---- the workflow files -------------------------------------------------------
echo null >"$T/files.json"
echo '[]' >"$T/off.json"
# A head pushed after the event has only runs from after it.
AFTER_READY=false
if [ "$READY" != null ] && jq -e --argjson r "$READY" --argjson s "$SETTLE" '
        length == 0 or any(.[]; (.created_at | fromdateiso8601) < $r + $s)' "$T/runs.json" >/dev/null; then AFTER_READY=true; fi
if [ "$AFTER_READY" = true ] || [ "$FRESH" = true ]; then
    NAMELESS=$(jq -r 'first(.[] | select(.ours and .path == "" and (.event | IN("pull_request", "pull_request_target"))) | .id) // empty' "$T/runs.json")
    [ -z "$NAMELESS" ] || no "run $NAMELESS doesn't say which workflow file it is from"
    # files_unread: refused, or failed past the limit, they count as unreadable.
    files_unread() {
        refused || jq -e --argjson f "$FACTS" --argjson l "$LIMIT" '
            $f.now - ([ $f.ready, (.[] | .run_started_at // .created_at | fromdateiso8601) ] | max) > $l' "$T/runs.json" >/dev/null \
            || no "the workflow files could not be read: $(why)"
        # In the first minute the runs still to come may make them unneeded.
        jq -e --argjson s "$SETTLE" '.now >= .ready + $s' <<<"$FACTS" >/dev/null || no "the workflow files could not be read: $(why)"
        jq -nc --arg w "the workflow files could not be read: $(why)" '{unread: $w}' >"$T/files.json"
    }
    if api "$T/files.raw" graphql -f owner="$PR_OWNER" -f name="$PR_REPO" \
        -f merge="refs/pull/$N/merge:.github/workflows" -f head="$HEAD:.github/workflows" -f base="HEAD:.github/workflows" -f query='
        query($owner: String!, $name: String!, $merge: String!, $head: String!, $base: String!) { repository(owner: $owner, name: $name) {
          merge: object(expression: $merge) { ...files } head: object(expression: $head) { ...files } base: object(expression: $base) { ...files } } }
        fragment files on Tree { entries { name type object { ... on Blob { text isTruncated } } } }'; then
        # A text GitHub cut short or left out is null, which reads as unknown.
        jq -c --slurpfile runs "$T/runs.json" 'if (.data.repository | type) != "object" then error("no repository in the answer") else .data.repository end
            | def files: [ (.entries // [])[] | select(.type == "blob" and (.name | test("\\.ya?ml$")))
                           | {path: ".github/workflows/\(.name)", text: (if .object.isTruncated == false then .object.text else null end)} ];
              # A run shows that there are files, so no folder at all is no answer.
              def ran($e): any($runs[0][]; .event == $e and (.path | startswith(".github/workflows/")));
              if ((.merge // .head) == null and ran("pull_request")) or (.base == null and ran("pull_request_target"))
              then {unread: "GitHub answered without the workflow files"}
              else {pull_request: ((.merge // .head) | files), pull_request_target: (.base | files)} end' \
            "$T/files.raw" >"$T/files.json" 2>"$T/err" || no "the workflow files could not be read: $(why)"
    else files_unread; fi
fi

# judge <mode>: checks-newest.jq over the list.
echo '{}' >"$T/jobs.json"
judge() {
    jq -c --arg mode "$1" --argjson facts "$FACTS" --argjson settle "$SETTLE" --argjson limit "$LIMIT" \
        --slurpfile runs "$T/runs.json" --slurpfile jobs "$T/jobs.json" --slurpfile files "$T/files.json" --slurpfile off "$T/off.json" \
        -f "$HERE/checks-newest.jq" "$T/list.json" 2>"$T/err" || no "internal: the list could not be judged: $(why)"
}

# hold <filter>: in those 60 seconds, what the filter names of the JSON on stdin
# is pending where it would count or couldn't be settled.
HOLD=false
if [ "$FRESH" = true ]; then
    HOLD=$(judge held) || exit 1
    # The files were read for that question only.
    [ "$AFTER_READY" = true ] || echo null >"$T/files.json"
fi
hold() {
    if [ "$HOLD" != true ]; then cat; return; fi
    jq -c --argjson facts "$FACTS" '
        ($facts.updated | todateiso8601) as $at
        | def wait: . + {state: "EXPECTED", bucket: "pending", startedAt: $at};
          '"$1"
}
HOLD_LIST='[ .[] | if (.bucket | IN("pass", "skipping")) and ((.workflow // "") + (.event // "")) != "" or .state == "UNSETTLED" then wait else . end ]
    | if any(.[]; .bucket | IN("pass", "skipping") | not) then .
      else . + [{name: "GitHub Actions", workflow: "", link: "", event: "", description: "", completedAt: ""} | wait] end'
[ "$HOLD" != true ] || jq -r --arg p "$PROG" --argjson s "$SETTLE" '
    "\($p): the pull request changed at \(.updated | todateiso8601), and it isn\u0027t known yet whether it was marked ready then, so its checks are waited for until \($s) s have passed"' <<<"$FACTS" >&2
if [ "$FROM_RUNS" != true ] && [ "$READY" = null ]; then
    hold "$HOLD_LIST" <"$T/list.json" || no "internal: the list could not be held"
    exit 0
fi

IDLE=$(judge idle) || exit 1
if [ "$IDLE" = true ]; then
    api "$T/wf.raw" --method GET "repos/$REPO/actions/workflows?per_page=100" --paginate \
        || unread "the workflows could not be read"
    jq -sc '[ .[].workflows[] | select(.state | startswith("disabled_")) | .path ]' "$T/wf.raw" >"$T/off.json" 2>"$T/err" \
        || no "the workflows could not be read: $(why)"
fi

NEED=$(judge need) || exit 1
for id in $(jq -r '.[]' <<<"$NEED"); do
    api "$T/job.raw" --method GET "repos/$REPO/actions/runs/$id/jobs?filter=all&per_page=100" --paginate \
        || unread "the jobs of run $id could not be read"
    # Each name's latest attempt, as pr-checks.sh reads it, less the jobs the
    # run's own latest attempt doesn't list.
    jq -sc --arg id "$id" --slurpfile acc "$T/jobs.json" --slurpfile runs "$T/runs.json" '
        (.[0].total_count) as $t | [ .[].jobs[]? ] as $all
        | (first($runs[0][] | select("\(.id)" == $id) | .run_attempt) // 1) as $latest
        | if ($t | type) != "number" or ($all | length) != $t then error("\($all | length) jobs of \($t)")
          else $acc[0] + {($id): [ $all | group_by(.name)[] | (map(.run_attempt // 1) | max) as $m
                                   | .[] | select((.run_attempt // 1) == $m and $m >= $latest) ]} end' "$T/job.raw" >"$T/jobs.next" 2>"$T/err" \
        || no "the jobs of run $id could not be read: $(why)"
    mv "$T/jobs.next" "$T/jobs.json"
done

judge judge >"$T/out.json" || exit 1
jq -r --arg p "$PROG" '.notes[] | "\($p): \(.)" | gsub("[[:cntrl:]]"; " ")' "$T/out.json" >&2
[ -z "$WF_OUT" ] || jq -c '.workflows' "$T/out.json" | hold '[ .[] | if .state == "UNSETTLED" then wait else . end ]' >"$WF_OUT" \
    || no "could not write $WF_OUT"
jq -c '.list' "$T/out.json" | hold "$HOLD_LIST" || no "internal: the list could not be held"
