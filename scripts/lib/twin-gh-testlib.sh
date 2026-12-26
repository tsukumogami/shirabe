# shellcheck shell=bash
# twin-gh-testlib.sh -- a gh stand-in for the suites that run
# skills/work-on/scripts/twin-jobs.sh, alone or behind
# `run-verification.sh --twins`.
#
# Source it, then:
#
#   twin_gh_init <dir>
#       Writes <dir>/bin/gh and exports TWIN_GH=<dir>/state, which it reads.
#       Put <dir>/bin in front of PATH for the calls that should see it.
#   twin_gh_reset [<head sha>]
#       Forgets every run and job. The pull request's head is <head sha>, or
#       the calling directory's HEAD.
#   twin_gh_run <id> <workflow file> [<status> [<conclusion> [<created_at> [<event> [<attempt>]]]]]
#       Adds a run at the head: completed, success, pull_request, attempt 1
#       by default, created at a time that grows with the id.
#   twin_gh_job <run id> <name> [<status> [<conclusion> [<attempt>]]]
#       Adds a job to a run: completed, success, attempt 1 by default. Its
#       link is https://github.com/acme/widgets/job/<n>, <n> counting from 1.
#
# The stand-in answers the three reads twin-jobs.sh makes (the pull request,
# the runs at its head, a run's jobs) and exits 9 on any other call. A file
# named `fail` in TWIN_GH holds a word; a call whose arguments contain it
# answers HTTP 502. A file named `short` makes every listing count one more
# than it lists. Every call is a line of TWIN_GH/calls.
#
# Bash 3.2: no associative arrays, no mapfile.

twin_gh_init() {
    mkdir -p "$1/bin" "$1/state" || return 1
    export TWIN_GH="$1/state"
    cat > "$1/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$TWIN_GH/calls"
if [ -f "$TWIN_GH/fail" ]; then
    case "$*" in *"$(cat "$TWIN_GH/fail")"*) echo "gh: HTTP 502" >&2; exit 1 ;; esac
fi
short=0
[ -f "$TWIN_GH/short" ] && short=1
case "$*" in
    "pr view "*)
        printf '%s\thttps://github.com/acme/widgets/pull/7\n' "$(cat "$TWIN_GH/head")" ;;
    "api --method GET repos/acme/widgets/actions/runs?head_sha="*)
        jq -s --argjson x "$short" '{total_count: (length + $x), workflow_runs: .}' "$TWIN_GH/runs" ;;
    "api --method GET repos/acme/widgets/actions/runs/"*"/jobs?filter=all"*)
        id=${4#*/actions/runs/}
        id=${id%%/*}
        jq -s --argjson id "$id" --argjson x "$short" \
            'map(select(.run_id == $id)) | {total_count: (length + $x), jobs: .}' "$TWIN_GH/jobs" ;;
    *) echo "gh stand-in: unexpected call: $*" >&2; exit 9 ;;
esac
EOF
    chmod +x "$1/bin/gh"
}

twin_gh_reset() {
    local head=${1-}
    [ -n "$head" ] || head=$(git rev-parse HEAD) || return 1
    rm -f "$TWIN_GH/fail" "$TWIN_GH/short" "$TWIN_GH/calls"
    printf '%s\n' "$head" > "$TWIN_GH/head"
    : > "$TWIN_GH/runs"
    : > "$TWIN_GH/jobs"
}

twin_gh_run() {
    jq -cn --argjson id "$1" --arg path "$2" --arg status "${3:-completed}" --arg conclusion "${4-success}" \
        --arg at "${5-}" --arg event "${6:-pull_request}" --argjson attempt "${7:-1}" --arg head "$(cat "$TWIN_GH/head")" '
        {id: $id, path: $path, head_sha: $head, status: $status, event: $event, run_attempt: $attempt,
         conclusion: (if $status == "completed" then $conclusion else null end),
         created_at: (if $at != "" then $at else (1700000000 + $id | todate) end)}' >> "$TWIN_GH/runs"
}

twin_gh_job() {
    local n
    n=$(($(grep -c . "$TWIN_GH/jobs") + 1))
    jq -cn --argjson run "$1" --arg name "$2" --arg status "${3:-completed}" --arg conclusion "${4-success}" \
        --argjson attempt "${5:-1}" --argjson n "$n" '
        {run_id: $run, name: $name, status: $status, run_attempt: $attempt,
         conclusion: (if $status == "completed" then $conclusion else null end),
         html_url: "https://github.com/acme/widgets/job/\($n)"}' >> "$TWIN_GH/jobs"
}
