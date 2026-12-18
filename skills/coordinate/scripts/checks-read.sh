#!/usr/bin/env bash
# checks-read.sh -- sourced, not run: the one read of a pull request's checks
# that the manager's watcher (wait-watch.sh) and checks_facts
# (checks-facts.sh) share, so both read a finish the same way and write the
# same signature. docs/designs/current/DESIGN-cf1-manager-wait.md.
#
# The read goes through three REST routes, never GraphQL: a token that can
# read pull requests can be refused the GraphQL statusCheckRollup ("Resource
# not accessible by personal access token") while it reads these.
#
#   GET repos/<owner>/<repo>/pulls/<n>                       state, merged_at, head.sha
#   GET repos/<owner>/<repo>/commits/<head>/check-runs?per_page=100   every page
#   GET repos/<owner>/<repo>/commits/<head>/status?per_page=100       every page, .statuses
#
# A pull request whose merged_at is set reads MERGED, one GitHub calls closed
# reads CLOSED, and neither has its checks read. An open one's checks are
# final when the head has at least one check and every check run's status is
# completed and every status's state is success, failure or error. The result
# is failed when any check run concluded failure, timed_out, cancelled,
# action_required or startup_failure, or any status is failure or error, and
# passed otherwise. The latest completion time is the latest completed_at
# (a status's created_at) among the head's checks. That gives the signature
#
#   <owner>/<repo>#<number> <head> <passed|failed> <latest completion time>
#
# with the same words the earlier GraphQL read gave, so lines already in
# wait/checks_seen still match.
#
# cr_read <repo> <num> <dir>
#   Reads the pull request. On 0 it writes <dir>/cr.row, one tab-separated
#   line `<OPEN|MERGED|CLOSED> <head> <final|open> <passed|failed> <latest>`,
#   and <dir>/cr.failed.json, the failed checks as [{name, link}] (a check
#   run's details_url, a status's target_url; both raw, for the caller to
#   clean). Returns 1 on a failure a later read may get past: a rate limit
#   (HTTP 429, or HTTP 403 whose message names a rate limit), HTTP 5xx, no
#   HTTP status at all (the network, a deadline), or an answer of another
#   shape. Returns 2 when GitHub refused the read: HTTP 401, 404, a 403 that
#   is no rate limit, or any other 4xx. On 1 and 2 CR_DETAIL is set to
#   `gh-exit-<n>[,http-<code>]` (exit `x` when the runner doesn't record it),
#   CR_HTTP to the HTTP status or empty, and CR_HEAD to the head when the
#   pull request read had answered one before a checks read failed (empty
#   otherwise). gh's stderr is never relayed beyond that.
#
# The runner. Each call is `"$CR_GH" <outfile> api --method GET [--paginate]
# <route>`; the runner must write gh's stdout to <outfile> and its stderr to
# <outfile>.err, may write gh's exit status to <outfile>.rc, and returns
# non-zero on a failed call. The default, cr_gh, runs gh once; checks-facts.sh
# sets CR_GH to its deadline-bound runner.
#
# The repository and number are checked against their patterns (no `.` or
# `..` component in the repository), and the head against 40 hex before it
# goes into a route; a value that fails is return 2 with CR_DETAIL `pattern`.

CR_GH=${CR_GH:-cr_gh}
# A refusal's detail as the watcher's checks-error line carries it.
RE_CHECKS_DETAIL='^(gh-exit-([0-9]{1,3}|x)(,http-[0-9]{3})?|pattern)$'

cr_gh() {
    local out=$1 rc
    shift
    gh "$@" < /dev/null > "$out" 2> "$out.err"; rc=$?
    echo "$rc" > "$out.rc"
    return "$rc"
}

# cr_fail <out>: classify the failed call whose files are <out>*; sets
# CR_DETAIL and CR_HTTP and returns 1 (transient) or 2 (refused).
cr_fail() {
    local out=$1 rc=x
    CR_HTTP=$(grep -oE 'HTTP [0-9]{3}' "$out.err" 2> /dev/null | head -1 | sed 's/^HTTP //')
    [ -s "$out.rc" ] && rc=$(head -1 "$out.rc" | tr -cd '0-9') && [ -n "$rc" ] || rc=x
    CR_DETAIL="gh-exit-$rc${CR_HTTP:+,http-$CR_HTTP}"
    case "$CR_HTTP" in
        "" | 429 | 5[0-9][0-9]) return 1 ;;
        403) if grep -qiE 'rate limit|abuse detection' "$out.err" 2> /dev/null; then return 1; fi; return 2 ;;
        4[0-9][0-9]) return 2 ;;
        *) return 1 ;;
    esac
}

cr_read() {
    local repo=$1 num=$2 dir=$3 merged state head LC_ALL=C
    CR_DETAIL= CR_HTTP= CR_HEAD=
    rm -f "$dir/cr.row" "$dir/cr.failed.json"
    if ! [[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || ! [[ $num =~ ^[1-9][0-9]*$ ]]; then
        CR_DETAIL=pattern; return 2
    fi
    case "/$repo/" in */./*|*/../*) CR_DETAIL=pattern; return 2 ;; esac
    "$CR_GH" "$dir/cr.pr" api --method GET "repos/$repo/pulls/$num" || { cr_fail "$dir/cr.pr"; return; }
    # Every word is non-empty ("-" for none), so the read never shifts a field.
    read -r state merged head < <(jq -r '[(.state // "-" | tostring | if . == "" then "-" else . end),
        (if .merged_at == null then "no" else "yes" end),
        (.head.sha // "-" | tostring | if . == "" then "-" else . end)] | map(gsub("\\s"; "")) | join(" ")' "$dir/cr.pr" 2> /dev/null)
    case "$state" in
        open) ;;
        closed) printf '%s\t%s\topen\tpassed\t\n' "$([ "$merged" = yes ] && echo MERGED || echo CLOSED)" "$head" > "$dir/cr.row"
                printf '[]' > "$dir/cr.failed.json"
                return 0 ;;
        *) CR_DETAIL=shape; return 1 ;;
    esac
    [[ $head =~ ^[0-9a-f]{40}$ ]] || { CR_DETAIL=shape; return 1; }
    CR_HEAD=$head
    "$CR_GH" "$dir/cr.runs" api --method GET --paginate "repos/$repo/commits/$head/check-runs?per_page=100" \
        || { cr_fail "$dir/cr.runs"; return; }
    "$CR_GH" "$dir/cr.status" api --method GET --paginate "repos/$repo/commits/$head/status?per_page=100" \
        || { cr_fail "$dir/cr.status"; return; }
    # Each route answers one object per page; the pages are slurped and joined.
    jq -n --arg h "$head" --slurpfile runs "$dir/cr.runs" --slurpfile st "$dir/cr.status" --arg dir "$dir" '
        def bad: error("not the shape asked for");
        ([$runs[] | if type == "object" and (.check_runs | type) == "array" then .check_runs[] else bad end]) as $rs
        | ([$st[] | if type == "object" and ((.statuses // []) | type) == "array" then (.statuses // [])[] else bad end]) as $ss
        | ((($rs | length) + ($ss | length)) > 0
           and all($rs[]; .status == "completed")
           and all($ss[]; (.state // "") | IN("success", "failure", "error"))) as $final
        | ([$rs[] | select((.conclusion // "") | IN("failure", "timed_out", "cancelled", "action_required", "startup_failure"))
                  | {name: (.name // ""), link: .details_url}]
           + [$ss[] | select((.state // "") | IN("failure", "error")) | {name: (.context // ""), link: .target_url}]) as $failed
        | ([$rs[] | .completed_at | strings] + [$ss[] | .created_at | strings] | max // "") as $latest
        | {row: (["OPEN", $h, (if $final then "final" else "open" end),
                  (if ($failed | length) > 0 then "failed" else "passed" end), $latest] | join("\t")),
           failed: $failed}' > "$dir/cr.joined" 2> /dev/null \
        || { CR_DETAIL=shape; return 1; }
    jq -r .row "$dir/cr.joined" > "$dir/cr.row" && jq -c .failed "$dir/cr.joined" > "$dir/cr.failed.json" \
        || { CR_DETAIL=shape; return 1; }
    return 0
}
