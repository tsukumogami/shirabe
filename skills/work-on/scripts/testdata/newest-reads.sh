# newest-reads.sh -- the reads checks-newest.sh makes for every list of checks
# pr-checks.sh reads, for the gh stand-ins of the suites. A suite copies it
# beside its stand-in, which sources it and calls:
#
#   newest_reads <fixture folder> "$@"
#
# with gh's own arguments. It answers these two calls and exits:
#
#   api graphql --include ...         when the pull request was marked ready:
#                                     never, and last changed long ago. HTTP
#                                     headers with a Date, then the pull
#                                     request's state from its view.
#   api --method GET repos/<r>/actions/runs?head_sha=<sha>&per_page=100
#                                     the runs at its head: each run a check's
#                                     link names under the pull request's own
#                                     repository, if <folder>/runs has it. Its
#                                     status and conclusion are those of its
#                                     checks, and each is its workflow's only
#                                     run, created ten minutes ago.
#
# The pull request is the view (<folder>/view.json or view-<n>.json: url,
# headRefOid, state) with the number or the head asked for, and its checks are
# in checks.json or checks-<n>.json beside it. <folder>/runs has a line
# `<repo> <id> <path>` for each run GitHub knows.
#
# A call with a missing or another repository, number, head or host is refused
# on stderr with exit 1, and so is any other graphql or --method call. Any
# other call returns, for the stand-in to answer.
#
# Bash 3.2.

newest_refuse() { echo "gh stand-in: refused, $1: $NEWEST_ARGS" >&2; exit 1; }
# newest_need <text>: the call has <text> among its arguments.
newest_need() { case " $NEWEST_ARGS " in *" $1 "*) ;; *) newest_refuse "it lacks [$1]" ;; esac; }

# newest_find <folder> <field> <value>: the view whose field has that value, in
# NEWEST_VIEW, and its url's parts in NEWEST_HOST, NEWEST_REPO and NEWEST_N.
newest_find() {
    local f url rest
    NEWEST_VIEW=""
    for f in "$1"/view.json "$1"/view-*.json; do
        [ -f "$f" ] || continue
        if [ "$(jq -r --arg f "$2" '.[$f] // empty' "$f")" = "$3" ]; then
            NEWEST_VIEW=$f
            url=$(jq -r '.url' "$f")
            rest=${url#https://}
            NEWEST_HOST=${rest%%/*}
            rest=${rest#*/}
            NEWEST_REPO=${rest%/pull/*}
            NEWEST_N=${url##*/}
            return 0
        fi
    done
    newest_refuse "no pull request with $2 [$3]"
}

newest_reads() {
    local dir=$1 value checks
    shift
    NEWEST_ARGS="$*"
    case "${1:-} ${2:-}" in
        "api graphql")
            newest_need --include
            case "$NEWEST_ARGS" in *READY_FOR_REVIEW_EVENT*) ;; *) newest_refuse "not the ready read" ;; esac
            case " $NEWEST_ARGS " in *" -F pr="*) ;; *) newest_refuse "no pull request number" ;; esac
            value=${NEWEST_ARGS#* -F pr=}
            newest_find "$dir" number "${value%% *}"
            newest_need "-f owner=${NEWEST_REPO%%/*}"
            newest_need "-f name=${NEWEST_REPO#*/}"
            newest_need "--hostname $NEWEST_HOST"
            printf 'HTTP/2.0 200 OK\r\nDate: %s\r\n\r\n' "$(jq -nr 'now | strftime("%a, %d %b %Y %H:%M:%S GMT")')"
            jq '{data: {repository: {pullRequest: {state, isDraft: false, mergeable: "MERGEABLE", updatedAt: "2020-01-01T00:00:00Z",
                timelineItems: {nodes: []}}}}}' "$NEWEST_VIEW"
            exit
            ;;
        "api --method")
            [ "${3:-}" = GET ] || newest_refuse "not a read"
            case "${4:-}" in
                repos/*/*/actions/runs\?head_sha=*"&per_page=100") ;;
                *) newest_refuse "not the runs at a head" ;;
            esac
            value=${4#*head_sha=}
            newest_find "$dir" headRefOid "${value%%&*}"
            case "$4" in "repos/$NEWEST_REPO/actions/runs?"*) ;; *) newest_refuse "not repository $NEWEST_REPO" ;; esac
            newest_need --paginate
            newest_need "--hostname $NEWEST_HOST"
            checks=${NEWEST_VIEW##*/view}
            checks="$dir/checks$checks"
            [ -f "$checks" ] || newest_refuse "no checks fixture"
            [ -f "$dir/runs" ] || newest_refuse "no runs fixture"
            jq -n --arg r "$NEWEST_REPO" --arg base "https://$NEWEST_HOST/$NEWEST_REPO/actions/runs/" \
                --argjson pr "$NEWEST_N" --slurpfile view "$NEWEST_VIEW" --slurpfile checks "$checks" --rawfile known "$dir/runs" '
                [ $known | split("\n")[] | split(" ") | select(.[0] == $r) | {id: (.[1] | tonumber), path: .[2]} ] as $known
                | (now - 600 | floor | todate) as $at
                | [ $checks[0][] | {bucket, link: (.link // "")} | select(.link | startswith($base))
                    | (.link | ltrimstr($base) | split("/")[0]) as $id | select($id | test("^[0-9]+$"))
                    | {bucket, id: ($id | tonumber)} ]
                | [ group_by(.id)[] | .[0].id as $id | [.[].bucket] as $b
                    | $known[] | select(.id == $id)
                    | {id, name: "run \($id)", workflow_id: $id, event: "pull_request", head_sha: $view[0].headRefOid,
                       status: (if any($b[]; . == "pending") then "in_progress" else "completed" end),
                       conclusion: (if any($b[]; . == "pending") then null
                                    elif any($b[]; . == "fail") then "failure"
                                    elif any($b[]; . == "cancel") then "cancelled"
                                    else "success" end),
                       run_attempt: 1, created_at: $at, run_started_at: $at, updated_at: $at,
                       html_url: "\($base)\($id)", path, pull_requests: [{number: $pr}]} ]
                | {total_count: length, workflow_runs: .}'
            exit
            ;;
    esac
}
