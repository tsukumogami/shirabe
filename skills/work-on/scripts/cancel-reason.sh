# cancel-reason.sh -- why did GitHub end this job as cancelled: was it stopped
# at its time limit, or called off?
# Part of the work-on skill
#
# Sourced, never run. GitHub ends a job that reached its timeout-minutes as
# cancelled, the same as one that a person or a newer run called off, and
# only the job's annotations tell them apart (shirabe#3211).
# ci-cancel-after-merge.sh and ci-relevant.sh both ask here.
#
# The rule is skills/release/scripts/head-ci.sh's (why_cancelled there), whose
# header quotes the texts GitHub writes. It is a copy, since a release script
# doesn't load work-on's files: change one and change the other.
# cancel-reason_test.sh fails when the lines that match the texts differ; it
# doesn't compare the lookup of the job that ran, or the retries.
#
# Function:
#
#   cancel_reason <dir> <host> <owner/repo> <link>
#
#     <dir>   a scratch directory of the caller's, for the answers
#     <host>, <owner/repo>  the pull request's, as pr-url.sh parses them
#     <link>  the check's link, https://<host>/<owner/repo>/actions/runs/<run>/job/<job>
#
#     Always returns 0, prints nothing, and sets CANCEL_REASON to one of:
#       limit       the job was stopped at its time limit
#       called-off  a newer run, a person or a failed job of its matrix
#       no-reason   no failure annotation: a job it needs was cancelled. A job
#                   that ended moments ago may still be waiting for its own
#       unknown     none of those, or the read failed; CANCEL_WHY says which,
#                   on one line. It never means called off.
#     CANCEL_WHY is empty unless the reason is unknown.
#
# The reads, each `gh api` to <host>:
#   1. repos/R/check-runs/<job>/annotations, every page. The token needs
#      checks: read.
#   2. Only when that shows no failure annotation, repos/R/actions/runs/<run>/
#      jobs?filter=all. A re-run lists the jobs it leaves alone again under new
#      ids with no annotations, so the job that ran is the first attempt with
#      the same name, conclusion and times; if it has another id, its
#      annotations decide.
# A 5xx is tried again after 2, 5 and 10 seconds (GH_RETRY_DELAYS overrides the
# waits). Once one read has used those up, later reads in the same script are
# tried once each: the callers run in a gate with a time limit of its own.
#
# Bash 3.2: no associative arrays, no mapfile.

CANCEL_REASON=""
CANCEL_WHY=""
CANCEL_READS_FAILING=0

# cancel_read <dir> <host> <endpoint>: gh into <dir>/cancel.raw. On a failure
# sets CANCEL_WHY and returns 1.
cancel_read() {
    local delays="${GH_RETRY_DELAYS:-2 5 10}" d
    [ "$CANCEL_READS_FAILING" = 0 ] || delays=""
    for d in $delays last; do
        gh api "$3" --paginate --hostname "$2" </dev/null >"$1/cancel.raw" 2>"$1/cancel.err" && return 0
        grep -qE 'HTTP 5[0-9][0-9]' "$1/cancel.err" || break
        if [ "$d" = last ]; then CANCEL_READS_FAILING=1; else sleep "$d"; fi
    done
    CANCEL_WHY="reading ${3%%\?*} failed: $(head -c 300 "$1/cancel.err" | tr -s '[:space:][:cntrl:]' ' ')"
    CANCEL_WHY="${CANCEL_WHY% }"
    return 1
}

# cancel_notes <dir> <host> <owner/repo> <job id>: sets CANCEL_REASON from the
# annotations of that one job.
cancel_notes() {
    local why
    CANCEL_REASON=unknown
    cancel_read "$1" "$2" "repos/$3/check-runs/$4/annotations?per_page=100" || return 0
    if ! why=$(jq -r -s '
            if length == 0 or any(.[]; type != "array") then error("not a list") else add end
            | map({level: .annotation_level, text: (.message // "")})
            | if any(.[]; .text | contains("exceeded the maximum execution time")) then "limit"
              elif any(.[]; .text | test("^(Canceling since a higher priority waiting request|The run was canceled (forcefully )?by |The strategy configuration was canceled because )")) then "called-off"
              else map(select(.level == "failure") | .text | gsub("[[:space:][:cntrl:]]+"; " "))
                | if length == 0 then "no-reason" else "unknown " + (join(" | ") | .[0:300]) end
              end' "$1/cancel.raw" 2>/dev/null); then
        CANCEL_WHY="its annotations are not a list"
        return 0
    fi
    case "$why" in
        limit|called-off|no-reason) CANCEL_REASON=$why ;;
        *) CANCEL_WHY="its annotations say only: ${why#unknown }" ;;
    esac
}

cancel_reason() {
    local dir=$1 host=$2 repo=$3 link=$4 rest run job ran
    CANCEL_REASON=unknown
    CANCEL_WHY=""
    rest="${link#"https://$host/$repo/actions/runs/"}"
    run="${rest%%/job/*}"
    job="${rest#*/job/}"
    job="${job%%[!0-9]*}"
    case "$rest" in
        "$link"|[!0-9]*) run="" ;;
        */job/*) ;;
        *) run="" ;;
    esac
    case "$run" in *[!0-9]*) run="" ;; esac
    if [ -z "$run" ] || [ -z "$job" ]; then
        CANCEL_WHY="its link names no job of $repo"
        return 0
    fi
    cancel_notes "$dir" "$host" "$repo" "$job"
    [ "$CANCEL_REASON" = no-reason ] || return 0

    CANCEL_REASON=unknown
    cancel_read "$dir" "$host" "repos/$repo/actions/runs/$run/jobs?filter=all&per_page=100" || return 0
    if ! ran=$(jq -r -s --argjson id "$job" '
            [ .[].jobs[]? ] as $all
            | ($all | map(select(.id == $id)) | first // error("not listed")) as $j
            | [ $all[] | select(.name == $j.name and .conclusion == $j.conclusion
                and .started_at == $j.started_at and .completed_at == $j.completed_at) ]
            | min_by(.run_attempt // 1) | .id' "$dir/cancel.raw" 2>/dev/null); then
        CANCEL_WHY="it has no failure annotation, and the jobs of run $run don't list it"
        return 0
    fi
    if [ "$ran" = "$job" ]; then
        CANCEL_REASON=no-reason
    else
        cancel_notes "$dir" "$host" "$repo" "$ran"
    fi
}
