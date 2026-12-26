#!/usr/bin/env bash
# checks-read.sh -- sourced, not run: the one read of a pull request's checks
# that the manager's watcher (wait-watch.sh) and checks_facts
# (checks-facts.sh) share, so both read a finish the same way and write the
# same signature. docs/designs/current/DESIGN-cf1-manager-wait.md.
#
# The read goes through four REST routes, never GraphQL: a token that can
# read pull requests can be refused the GraphQL statusCheckRollup ("Resource
# not accessible by personal access token") while it reads these.
#
#   GET repos/<owner>/<repo>/pulls/<n>                       state, merged_at, head.sha
#   GET repos/<owner>/<repo>/commits/<head>/check-runs?per_page=100   every page
#   GET repos/<owner>/<repo>/commits/<head>/status?per_page=100       every page, .statuses
#   GET repos/<owner>/<repo>/actions/runs?head_sha=<head>&per_page=100       every page,
#       only for a finished head that lists a red GitHub Actions check (A
#       replaced run, below)
#
# A pull request whose merged_at is set reads MERGED, one GitHub calls closed
# reads CLOSED, and neither has its checks read. An open one's checks are
# final when the head has at least one check and every check run's status is
# completed and every status's state is success, failure or error. The result
# is failed when any check run concluded failure, timed_out, cancelled,
# action_required or startup_failure, or any status is failure or error,
# replaced runs left out, and passed otherwise. The latest completion time is
# the latest completed_at (a status's created_at) among the head's checks. No
# check runs beside a status is a whole answer when GitHub counts none
# (total_count 0), since a repository may report through statuses alone: the
# statuses decide it. A head pushed seconds ago can look the same before its
# workflows start, which is why a finish is a signal and a merge reads the
# checks again. That gives the signature
#
#   <owner>/<repo>#<number> <head> <passed|failed> <latest completion time>
#
# with the same words the earlier GraphQL read gave, so lines already in
# wait/checks_seen still match.
#
# A replaced run. An edit of a pull request, or its ready mark, starts a new
# run of a workflow at the same head and may cancel the one in flight, whose
# checks stay listed at the head. When every check is finished and one that
# looks failed is a GitHub Actions one, the head's workflow runs are read too,
# a check run belonging to the run of its check suite, and what a later run of
# the same workflow and event superseded is left out: the board's own rule
# (board-verdict.sh's header, "A later run supersedes an earlier one"), run
# from the one program both use, runs-superseded.jq. With the replaced checks
# left out:
#   - a later run still going, of the workflow and event of a check that
#     looked failed, leaves the head open, and so does any run still going when
#     no failed check is left;
#   - a run that ended red, wasn't replaced and lists no red check is a failed
#     check itself, under the run's name (the board's run-conclusion). At a
#     head with no failed check at all the runs aren't read, so it isn't seen;
#   - runs that can't be read now, or a list cut short, are a failed read like
#     any other. Runs GitHub refuses this token are none: nothing says a check
#     was replaced, so the head stays failed;
#   - the latest completion time is still the latest among all the head's
#     checks, so leaving a run out never moves it. A result it changes is a new
#     signature, as any change of result is.
# A finished head that lists a red GitHub Actions check, replaced or not, costs
# a fourth call at each read of it. Every other head costs three.
# Which runs count as replaced is the board's answer but for what a check run
# doesn't say: whether any of its steps ran, and which attempt it is from.
# Where that leaves a doubt the failure stays, since a wrong pass is worse than
# a second look:
#   - a check that was cancelled, or that failed or timed out in a cancelled
#     run, never answers for an earlier failure here. The board lets one whose
#     steps ran do so (#3392), so a head whose job failed, was cancelled midway
#     and then skipped is failed here and verified there. A cancelled run still
#     drops out once replaced, and a later run of the job that wasn't cut short
#     still clears the failure;
#   - a red check left by an earlier attempt of the same run counts here for
#     as long as GitHub lists it;
#   - a check something else put in a run's suite through the API, a test
#     report say, is no job of that run and never drops out with it. A job's
#     link ends in /job/<id>.
# The board also judges what this read doesn't: a job that never ran, one with
# no step that succeeded, one that ended stale or neutral, a required check
# that is missing. And a definite failure is unverified there at once, where
# this read leaves the head open while any check is unfinished, or while a
# later run of the workflow and event of another failed check is going. The
# result here is a signal, and the board is read before any merge.
#
# cr_read <repo> <num> <dir>
#   Reads the pull request. On 0 it writes <dir>/cr.row, one tab-separated
#   line `<OPEN|MERGED|CLOSED> <head> <final|open> <passed|failed> <latest>`,
#   and <dir>/cr.failed.json, the failed checks as [{name, link}] (a check
#   run's details_url, a status's target_url; both raw, for the caller to
#   clean). Returns 1 on a failure a later read may get past: a rate limit
#   (cr_quota, below), HTTP 5xx, no HTTP status at all (the network, a
#   deadline), or an answer of another shape or cut short: every page has to
#   list what it should, and the check runs, the statuses and the workflow
#   runs read have to number the total_count GitHub gives, or one left out
#   could hide a failure.
#   CR_DETAIL is then `shape`. Returns 2 when GitHub refused the read: HTTP
#   401, 404, a 403 that is no rate limit, or any other 4xx, but for the
#   workflow runs: the head then stays failed and it returns 0. On any other 1
#   and on 2 CR_DETAIL is set to `gh-exit-<n>[,http-<code>]` (exit `x` when
#   the runner doesn't record it), CR_HTTP to the HTTP status or empty, and
#   CR_HEAD to the head when the pull request read had answered one before a
#   checks read failed (empty otherwise). gh's stderr is never relayed beyond
#   that.
#
# cr_quota <outfile>
#   Whether a failed call was refused because the account's quota is used up,
#   and until when: the one place that decides it for the watcher and
#   checks_facts. It goes by CR_HTTP, so cr_fail runs it once that is set.
#   cr_read runs cr_fail on every failed call, so after it returns 1 CR_QUOTA
#   is 1 when that was why, else
#   empty, and CR_QUOTA_UNTIL is the epoch second GitHub named, or empty when
#   it named none. A used-up quota is HTTP 429, or a 403 whose message names
#   a rate limit, that carries retry-after, or whose x-ratelimit-remaining is
#   0. The time is retry-after's, else x-ratelimit-reset's when none remain.
#   `gh api rate_limit` is never asked: it doesn't cover every limit GitHub
#   applies.
#
# The runner. Each call is `"$CR_GH" <outfile> api --method GET [--paginate]
# <route>`; the runner must write gh's stdout to <outfile> and its stderr to
# <outfile>.err, may write gh's exit status to <outfile>.rc and the last
# page's response headers to <outfile>.head, and returns non-zero on a failed
# call. The default, cr_gh, runs gh once and writes both; checks-facts.sh sets
# CR_GH to its deadline-bound runner, which writes no headers, so there
# cr_quota goes by the status and the message alone. A 403 that only its
# headers show to be a used-up quota is then a refused read to checks_facts,
# and on the workflow runs a head left failed.
#
# CR_BOUND, empty by default, names a function cr_gh runs gh through, as
# `"$CR_BOUND" gh <args>`: wait-watch.sh's puts a deadline on the call. A call
# it cuts short returns 124, which is a failure with no HTTP status, like a
# lost connection.
#
# HERE, the scripts directory, is the sourcing script's.
#
# The repository and number are checked against their patterns (no `.` or
# `..` component in the repository), and the head against 40 hex before it
# goes into a route; a value that fails is return 2 with CR_DETAIL `pattern`.

CR_GH=${CR_GH:-cr_gh}
CR_BOUND=${CR_BOUND:-}
# A refusal's detail as the watcher's checks-error line carries it.
RE_CHECKS_DETAIL='^(gh-exit-([0-9]{1,3}|x)(,http-[0-9]{3})?|pattern)$'

# With --include gh prints each page's status line and headers, an empty line,
# then the page and a newline, so the next page's status line starts a line of
# its own. A JSON answer has no raw newline inside a string, so a line
# starting `HTTP/` outside the headers can only be that. When gh answered and
# the split fails (a full disk), the call failed with no exit status of gh's.
cr_gh() {
    local out=$1 rc
    shift
    rm -f "$out.head"
    ${CR_BOUND:+"$CR_BOUND"} gh "$@" --include < /dev/null > "$out.raw" 2> "$out.err"; rc=$?
    echo "$rc" > "$out.rc"
    awk -v head="$out.head" '
        !inhead && /^HTTP\// { inhead = 1; lines = ""; next }
        inhead { sub(/\r$/, ""); if ($0 == "") inhead = 0; else lines = lines $0 "\n"; next }
        { print }
        END { if (lines != "") printf "%s", lines > head }' "$out.raw" > "$out" \
        || { [ "$rc" -ne 0 ] || { rc=1; echo x > "$out.rc"; }; }
    return "$rc"
}

# cr_header <out> <name>: that header's value in <out>.head, or nothing.
cr_header() {
    [ -f "$1.head" ] || return 0
    awk -v name="$2" '{ i = index($0, ":") }
        i && tolower(substr($0, 1, i - 1)) == name { v = substr($0, i + 1); gsub(/[ \t]/, "", v); print v; exit }' "$1.head"
}

cr_quota() {
    local out=$1 after left reset
    CR_QUOTA= CR_QUOTA_UNTIL=
    case "$CR_HTTP" in 403 | 429) ;; *) return 0 ;; esac
    after=$(cr_header "$out" retry-after)
    left=$(cr_header "$out" x-ratelimit-remaining)
    reset=$(cr_header "$out" x-ratelimit-reset)
    if [ "$CR_HTTP" = 429 ] || [ -n "$after" ] || [ "$left" = 0 ] \
        || grep -qiE 'rate limit|abuse detection' "$out.err" 2> /dev/null; then
        CR_QUOTA=1
    fi
    # At most ten digits, so the sums below stay inside bash's arithmetic.
    if [[ $after =~ ^[0-9]{1,10}$ ]]; then
        CR_QUOTA_UNTIL=$(($(date +%s) + 10#$after))
    elif [ "$left" = 0 ] && [[ $reset =~ ^[0-9]{1,10}$ ]]; then
        CR_QUOTA_UNTIL=$((10#$reset))
    fi
}

# cr_fail <out>: classify the failed call whose files are <out>*; sets
# CR_DETAIL, CR_HTTP and, through cr_quota, CR_QUOTA and CR_QUOTA_UNTIL, and
# returns 1 (transient) or 2 (refused).
cr_fail() {
    local out=$1 rc=x
    CR_HTTP=$(grep -oE 'HTTP [0-9]{3}' "$out.err" 2> /dev/null | head -1 | sed 's/^HTTP //')
    [ -s "$out.rc" ] && rc=$(head -1 "$out.rc" | tr -cd '0-9') && [ -n "$rc" ] || rc=x
    CR_DETAIL="gh-exit-$rc${CR_HTTP:+,http-$CR_HTTP}"
    cr_quota "$out"
    [ -z "$CR_QUOTA" ] || return 1
    case "$CR_HTTP" in
        "" | 5[0-9][0-9]) return 1 ;;
        4[0-9][0-9]) return 2 ;;
        *) return 1 ;;
    esac
}

# listed: every page's entries, held to the total each page gives (each route
# answers one object per page; the pages are slurped and joined). red: a check
# run, or a workflow run, that ended in a failure.
CR_DEFS='
    def bad: error("not the shape asked for");
    def listed(f): if length > 0 and all(.[]; type == "object" and (f | type) == "array") then . else bad end
        | ([.[] | f[]]) as $all
        | if all(.[]; .total_count == ($all | length)) then $all else bad end;
    def red: (.conclusion // "") | IN("failure", "timed_out", "cancelled", "action_required", "startup_failure");
    def actions: .app.slug == "github-actions";
'

# cr_replaced <dir>: leave what a later run superseded out of <dir>/cr.joined,
# by the runs in <dir>/cr.flows (the header has the rule). A job here is a
# check run with a job's link, given one step so a red one counts as run, or
# none when it or its run was cancelled, so a red one doesn't.
cr_replaced() {
    local dir=$1 defs
    defs=$(cat "$HERE/runs-superseded.jq") && [ -n "$defs" ] || return 1
    jq --slurpfile runs "$dir/cr.runs" --slurpfile flows "$dir/cr.flows" "$defs$CR_DEFS"'
        . as $joined
        | ($runs | listed(.check_runs)) as $rs
        | ($flows | listed(.workflow_runs)) as $R
        # The rule names what it drops by id: two checks without one would go together.
        | if all($rs[] | select(actions); (.id | type) == "number") then . else bad end
        | if all($R[]; (.id | type) == "number" and (.workflow_id | type) == "number" and (.check_suite_id | type) == "number"
                       and all(.event, .status, .created_at; type == "string")) then . else bad end
        | (reduce $R[] as $r ({}; .[$r.id | tostring] =
              [$rs[] | select(actions and .check_suite.id == $r.check_suite_id and ((.details_url // "") | test("/job/[0-9]+")))
                     | {id, name, status, conclusion,
                        steps: (if .conclusion == "cancelled" or $r.conclusion == "cancelled" then [] else [{}] end)}])) as $J
        | superseded($R; $J; []) as $gone
        | [$rs[] | select(red) | select(.id as $i | $gone.jobs | index($i) | not) | {name: (.name // ""), link: .details_url}] as $left
        | [$R[] | select(.status == "completed" and red) | select(.id as $i | $gone.runs | index($i) | not)
                | select(any($J[.id | tostring][]; red) | not) | {name: (.name // ""), link: .html_url}] as $bare
        | ($joined.failed[([$rs[] | select(red)] | length):]) as $statuses
        | ($left + $bare + $statuses) as $failed
        | [$R[] | select(.status != "completed")] as $going
        | (any($R[] | select(any($J[.id | tostring][]; red)); . as $r
               | any($going[]; .workflow_id == $r.workflow_id and .event == $r.event and [.created_at, .id] > [$r.created_at, $r.id]))
           or (($failed | length) == 0 and ($going | length) > 0)) as $open
        | ($joined.row | split("\t")) as $row
        | {row: ([$row[0], $row[1], (if $open then "open" else "final" end),
                  (if ($failed | length) > 0 then "failed" else "passed" end), $row[4]] | join("\t")),
           failed: $failed}' "$dir/cr.joined" > "$dir/cr.kept" 2> /dev/null \
        && mv "$dir/cr.kept" "$dir/cr.joined"
}

cr_read() {
    local repo=$1 num=$2 dir=$3 merged state head rc LC_ALL=C
    CR_DETAIL= CR_HTTP= CR_HEAD= CR_QUOTA= CR_QUOTA_UNTIL=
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
    jq -n --arg h "$head" --slurpfile runs "$dir/cr.runs" --slurpfile st "$dir/cr.status" "$CR_DEFS"'
        ($runs | listed(.check_runs)) as $rs
        | ($st | listed(.statuses)) as $ss
        | ((($rs | length) + ($ss | length)) > 0
           and all($rs[]; .status == "completed")
           and all($ss[]; (.state // "") | IN("success", "failure", "error"))) as $final
        | [$rs[] | select(red)] as $red
        | ([$red[] | {name: (.name // ""), link: .details_url}]
           + [$ss[] | select((.state // "") | IN("failure", "error")) | {name: (.context // ""), link: .target_url}]) as $failed
        | ([$rs[] | .completed_at | strings] + [$ss[] | .created_at | strings] | max // "") as $latest
        | {row: (["OPEN", $h, (if $final then "final" else "open" end),
                  (if ($failed | length) > 0 then "failed" else "passed" end), $latest] | join("\t")),
           failed: $failed, runs: ($final and any($red[]; actions))}' > "$dir/cr.joined" 2> /dev/null \
        || { CR_DETAIL=shape; return 1; }
    if [ "$(jq -r .runs "$dir/cr.joined")" = true ]; then
        "$CR_GH" "$dir/cr.flows" api --method GET --paginate "repos/$repo/actions/runs?head_sha=$head&per_page=100"; rc=$?
        if [ "$rc" -eq 0 ]; then
            cr_replaced "$dir" || { CR_DETAIL=shape; return 1; }
        else
            cr_fail "$dir/cr.flows" || rc=$?
            [ "$rc" -eq 2 ] || return 1
            CR_DETAIL= CR_HTTP=
        fi
    fi
    jq -r .row "$dir/cr.joined" > "$dir/cr.row" && jq -c .failed "$dir/cr.joined" > "$dir/cr.failed.json" \
        || { CR_DETAIL=shape; return 1; }
    return 0
}
