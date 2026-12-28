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
# and, only when GitHub refuses the check runs, a few more (Check runs
# refused, below).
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
# Check runs refused. A fine-grained token can't be given the Checks
# permission, so on a private repository the check-runs route answers it HTTP
# 403 while the same token reads the workflow runs. On a 403 there that is no
# rate limit, and on nothing else, the checks are read from these instead:
#
#   GET repos/<owner>/<repo>/actions/runs?head_sha=<head>&per_page=100       every page
#   GET repos/<owner>/<repo>/commits/<head>/status?per_page=100              every page
#   GET repos/<owner>/<repo>/actions/runs/<id>/jobs?filter=all&per_page=100  every page,
#       a finished head only, one read a run whose jobs the result needs
#   GET repos/<owner>/<repo>/branches/<base>                 a head that would pass,
#   GET repos/<owner>/<repo>/rules/branches/<base>           or an empty one gone quiet (below)
#
# The head is final once it has a run or a status and every one of both has
# finished. A job is then put in the shape of the check run it reports (its id
# is the check run's) and judged by the same program, a replaced run included,
# so both reads of one head reach one result. work-on's pr-checks.sh and
# board-verdict.sh fall back the same way: the attempts of a run (cr_jobs) and
# the required set (cr_required) are read by their rules. Keep the three in
# step. What differs from the check-runs read:
#   - jobs are read in stages, the least first. The runs of each workflow and
#     event that has a red run come first, and when they leave a failure
#     nothing else is read. Else the other runs' jobs are, since a green run
#     can hold a red job (continue-on-error). A cancelled run a later finished
#     one replaced is never read, nor is a startup failure, which has no jobs;
#     a skipped run is read only when a required check has no answer yet;
#   - a red run with no red job is a failed check under the run's name, at
#     every finished head;
#   - a required check can't be read here when no job and no status answers
#     it, or when it is pinned to another app than GitHub Actions. Nor can a
#     ruleset's rule that requires checks without naming them, or any check
#     when the base branch's rules are refused. The head is then no pass:
#     CR_DETAIL is `unreadable`, with return 2. A failure that was read comes
#     first. A red check of another app that isn't required goes unseen, as it
#     does to both other fallbacks;
#   - a finished run that lists no job, or a finished job with no conclusion,
#     is an answer GitHub hasn't completed, so a head that would pass doesn't
#     (cr_holes). For ten minutes after the run's last change (CR_SETTLE) the
#     read is one a later read may get past, CR_DETAIL `shape`; from then on
#     the head is `unreadable`, as for a required check. Neither is kept. A
#     red run fails without it, and a skipped run may list nothing. A list
#     that holds only earlier attempts' jobs is behind a re-run: for the same
#     ten minutes it is `shape`, a failure in it included, and one in a red
#     run not read yet; after them it is judged as it stands;
#   - a head with no run and no status is open, as with no check run. Once the
#     pull request hasn't changed for CR_SETTLE seconds the required checks
#     are read, and one that nothing answers makes it `unreadable`: another
#     app may have reported it as a check run;
#   - the latest completion time is the latest among the jobs that were read
#     and the statuses, so a failure's can be earlier than check runs give. A
#     run that ended red with no job read, a replaced one included, counts
#     with its own time of change, which can be later;
#   - when the runs are refused too, the read is refused, as it was before
#     there was a fallback, with the check runs' own detail. Statuses or jobs
#     refused beside readable runs are a refused read as well, since a token
#     can be given both. The board reads on without the statuses instead.
# What was read is kept for an hour (CR_KEEP) in one file per pull request,
# checks-read/ in the host's shirabe state directory (wait-watch.sh's header
# names it), which the watcher and checks_facts share: that check runs were
# refused, so they aren't asked for again, and a finished head's answer. The
# answer goes by the runs and statuses it was read from, each run with its
# attempt, status, conclusion and time of change, so a re-run, a new run or a
# new status is read afresh. A file that can't be written or read is never
# taken for an answer. It costs calls, and a head with many runs needs it:
# checks_facts has 24 seconds for all of its calls, enough for about 26 runs at
# 0.7 seconds a call, and a read cut short keeps no jobs. The watcher bounds
# each call and not the read, so it reads such a head whole and keeps the
# answer before it wakes the manager. What nothing in that list shows is seen only once
# the hour is over: a required check added to the base branch or dropped from
# it, and a token that can read check runs again. An hour bounds both, and the
# board is read before any merge.
# So an unfinished head costs three calls, and so does a finished one read
# again. The read that finds the check runs refused costs one more, and the
# first read of a finish adds a call for each run it needs, and two when
# nothing failed. An empty head gone quiet costs those two once as well, and a
# head whose jobs stay incomplete, which isn't kept, a call a run every time.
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
#   401, 404, a 403 that is no rate limit, or any other 4xx, but for check
#   runs the fallback answers for, and for the workflow runs read beside check
#   runs: the head then stays failed and it returns 0. It returns 2 too, with
#   CR_DETAIL `unreadable`, when a required check can't be read or a finished
#   run's jobs stay incomplete (Check runs refused, above), and
#   <dir>/cr.unreadable.json then names each. On any
#   other 1 or 2 CR_DETAIL is set to `gh-exit-<n>[,http-<code>]` (exit `x` when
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
# and on the workflow runs a head left failed. On the check runs it takes the
# fallback, whose requests meet the same quota; if they are answered, so is the
# head, and check runs aren't asked for again for an hour.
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
RE_CHECKS_DETAIL='^(gh-exit-([0-9]{1,3}|x)(,http-[0-9]{3})?|pattern|unreadable)$'
# How long, in seconds, what was read without check runs is kept.
CR_KEEP=3600
# How long, in seconds after a run's last change, its jobs may be incomplete,
# and after a pull request's last change, its head may have no run yet.
CR_SETTLE=600
# The GitHub Actions app's id on github.com, which a required check can name.
CR_ACTIONS_APP=15368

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
           failed: $failed,
           names: [$rs[] | select(.id as $i | $gone.jobs | index($i) | not) | .name // ""]}' "$dir/cr.joined" > "$dir/cr.next" 2> /dev/null \
        && mv "$dir/cr.next" "$dir/cr.joined"
}

# cr_join <dir> <head> [<bare>]: the head as its check runs (<dir>/cr.runs) and
# statuses (<dir>/cr.status) give it, into <dir>/cr.joined. <bare>, from the
# fallback, is the times of the red workflow runs with no job read, or of
# every run when no job was read: a head with one has checks, and its time
# counts.
cr_join() {
    jq -n --arg h "$2" --argjson bare "${3:-[]}" --slurpfile runs "$1/cr.runs" --slurpfile st "$1/cr.status" "$CR_DEFS"'
        ($runs | listed(.check_runs)) as $rs
        | ($st | listed(.statuses)) as $ss
        | ((($rs | length) + ($ss | length) + ($bare | length)) > 0
           and all($rs[]; .status == "completed")
           and all($ss[]; (.state // "") | IN("success", "failure", "error"))) as $final
        | [$rs[] | select(red)] as $red
        | ([$red[] | {name: (.name // ""), link: .details_url}]
           + [$ss[] | select((.state // "") | IN("failure", "error")) | {name: (.context // ""), link: .target_url}]) as $failed
        | ([$rs[] | .completed_at | strings] + [$ss[] | .created_at | strings] + [$bare[] | strings] | max // "") as $latest
        | {row: (["OPEN", $h, (if $final then "final" else "open" end),
                  (if ($failed | length) > 0 then "failed" else "passed" end), $latest] | join("\t")),
           failed: $failed, runs: ($final and any($red[]; actions))}' > "$1/cr.joined" 2> /dev/null
}

# ---- check runs refused: the workflow runs instead ------------------------------

# cr_kept <repo> <num> <dir>: what an earlier read kept for the pull request,
# into <dir>/cr.memo; {} when there is none, or it is over an hour old.
cr_kept() {
    CR_MEMO="${SHIRABE_STATE_DIR:-${XDG_STATE_HOME:-${HOME:-}/.local/state}/shirabe}/checks-read/${1/\//#}#$2.json"
    jq -c -s --arg pr "$1#$2" --argjson now "$(date +%s)" --argjson keep "$CR_KEEP" '
        def fresh: type == "number" and . <= $now and . > $now - $keep;
        def answer: (.at | fresh) and (.key | type) == "string" and (.joined.row | type) == "string"
            and (.joined.failed | type) == "array" and (.unreadable | type) == "array";
        if length != 1 then {} else .[0] | if type == "object" and .pr == $pr and (.refused_at | fresh)
        then if answer then . else {pr, refused_at} end else {} end end' "$CR_MEMO" > "$3/cr.memo" 2> /dev/null \
        && [ -s "$3/cr.memo" ] || echo '{}' > "$3/cr.memo"
}

# cr_keep <dir>: keep <dir>/cr.memo for the next read. The file is replaced
# whole, so a reader never sees half of one.
cr_keep() {
    (umask 077; mkdir -p "$(dirname "$CR_MEMO")" && cp "$1/cr.memo" "$CR_MEMO.$$" && mv "$CR_MEMO.$$" "$CR_MEMO") 2> /dev/null \
        || echo "${PROG:-checks-read}: could not keep what was read in $CR_MEMO; the next read asks again" >&2
}

# cr_jobs <repo> <dir> <now>: read the jobs of each run whose id is in <dir>/cr.ids
# and add them, in the shape of check runs, to <dir>/cr.shaped. Every attempt
# is asked for (GitHub's latest-attempt filter answers HTTP 502 often), and
# each name keeps its entries from its highest attempt. A job no attempt ever
# ran, and the latest doesn't list, is left out once the latest attempt
# passed. board-verdict.sh has the rule in full; it, work-on's pr-checks.sh
# and this one are kept in step, but for the guard on a list behind a re-run,
# which only this read has: it keeps its answer, and they read again. <now>, in
# epoch seconds, is what the guard measures CR_SETTLE from. An HTTP 5xx is
# asked once more.
cr_jobs() {
    local repo=$1 dir=$2 now=$3 id rc
    while read -r id; do
        "$CR_GH" "$dir/cr.jobs" api --method GET --paginate "repos/$repo/actions/runs/$id/jobs?filter=all&per_page=100" || {
            cr_fail "$dir/cr.jobs"; rc=$?
            case "$CR_HTTP" in 5*) ;; *) return "$rc" ;; esac
            "$CR_GH" "$dir/cr.jobs" api --method GET --paginate "repos/$repo/actions/runs/$id/jobs?filter=all&per_page=100" \
                || { cr_fail "$dir/cr.jobs"; return; }
        }
        jq -c -s --argjson id "$id" --argjson now "$now" --argjson settle "$CR_SETTLE" --slurpfile flows "$dir/cr.flows" "$(cat "$HERE/runs-superseded.jq")$CR_DEFS"'
            listed(.jobs) as $all
            | ($flows[0].workflow_runs[] | select(.id == $id)) as $r
            | if all($all[]; (.id | type) == "number" and all(.name, .status; type == "string")
                             and ((.run_attempt // 1) | type) == "number") then . else bad end
            # A re-run whose jobs the list does not hold yet.
            | if ($all | length) > 0 and ([$all[] | .run_attempt // 1] | max) < ($r.run_attempt // 1)
                 and ($r.updated_at | try fromdateiso8601 catch 0) > $now - $settle then bad else . end
            | (reduce $all[] as $j ({}; .[$j.name] = ([(.[$j.name] // 0), ($j.run_attempt // 1)] | max))) as $top
            | ($r.conclusion == "success" and ([$all[] | .run_attempt // 1] | max) == $r.run_attempt
               and any($all[]; (.run_attempt // 1) == $r.run_attempt and .status == "completed" and .conclusion == "success")) as $passed
            | $all[] | select((.run_attempt // 1) == $top[.name])
            | .name as $n
            | select(($passed and not_run and (.run_attempt // 1) < $r.run_attempt
                      and all($all[] | select(.name == $n); not_run)) | not)
            | {id, name, status, conclusion, completed_at, details_url: .html_url,
               app: {slug: "github-actions"}, check_suite: {id: $r.check_suite_id}}' "$dir/cr.jobs" >> "$dir/cr.shaped" 2> /dev/null \
            || { CR_DETAIL=shape; return 1; }
    done < "$dir/cr.ids"
}

# cr_judge <dir> <head>: the head as the jobs read so far give it, into
# <dir>/cr.joined, by the check-runs read's own two steps. The second, which
# leaves out what was replaced, is for a final head alone: it would call a
# head that lists nothing yet final.
cr_judge() {
    local dir=$1 bare
    jq -c -s '{total_count: length, check_runs: .}' "$dir/cr.shaped" > "$dir/cr.runs" 2> /dev/null \
        && bare=$(jq -c --slurpfile runs "$dir/cr.runs" "$CR_DEFS"'
            ([$runs[0].check_runs[].check_suite.id] | unique) as $have
            | [.workflow_runs[] | select(($have | length) == 0 or (red and (.check_suite_id as $s | $have | index($s) | not))) | .updated_at]' \
            "$dir/cr.flows" 2> /dev/null) \
        && cr_join "$dir" "$2" "$bare" || { CR_DETAIL=shape; return 1; }
    [ "$(jq -r '.row | split("\t")[2]' "$dir/cr.joined")" = final ] || return 0
    cr_replaced "$dir" || { CR_DETAIL=shape; return 1; }
}

# cr_required <repo> <base> <dir>: the checks the base branch requires, classic
# protection and rules together, into <dir>/cr.req as [{name, app}]. A plan
# without rulesets answers the rules with a 403 that says so: none apply. A
# rule that names no check (workflows, code_scanning) is one nothing answers.
# Any other refusal leaves the set itself as the one check nobody can read, and
# so does a base branch with no name, or one that isn't safe in a route.
# pr-checks.sh and board-verdict.sh read the set by the same rules; keep the
# three in step.
cr_required() {
    local repo=$1 base=$2 dir=$3 rc
    [[ $base =~ ^[A-Za-z0-9._/-]+$ ]] && [[ $base != *..* ]] || { cr_unknown "$base" "$dir"; return; }
    if ! "$CR_GH" "$dir/cr.branch" api --method GET "repos/$repo/branches/$base"; then
        cr_fail "$dir/cr.branch"; rc=$?
        [ "$rc" -eq 2 ] || return "$rc"
        cr_unknown "$base" "$dir"; return
    fi
    if ! "$CR_GH" "$dir/cr.rules" api --method GET --paginate "repos/$repo/rules/branches/$base"; then
        cr_fail "$dir/cr.rules"; rc=$?
        [ "$rc" -eq 2 ] || return "$rc"
        grep -q 'Upgrade to GitHub Pro or make this repository public to enable this feature' "$dir/cr.rules.err" 2> /dev/null \
            || { cr_unknown "$base" "$dir"; return; }
        echo '[]' > "$dir/cr.rules"
    fi
    jq -n -c --slurpfile b "$dir/cr.branch" --slurpfile r "$dir/cr.rules" '
        def bad: error("not the shape asked for");
        ($b[0] | if .protected == true then
              if (.protection | type) != "object" then bad
              elif .protection.enabled == false or .protection.required_status_checks == null then []
              else .protection.required_status_checks
                | [(.contexts // [])[] | {name: ., app: null}] + [(.checks // [])[] | {name: .context, app: .app_id}] end
          elif .protected == false then [] else bad end) as $classic
        | (if ($r | length) > 0 and all($r[]; type == "array") then $r | add else bad end) as $rules
        | $classic
          + [$rules[] | select(.type == "required_status_checks") | (.parameters.required_status_checks // [])[]
             | {name: .context, app: .integration_id}]
          + [$rules[] | select(.type == "workflows" or .type == "code_scanning") | {name: "the ruleset rule \(.type)", app: -1}]
        | if all(.[]; (.name | type) == "string") then unique else bad end' > "$dir/cr.req" 2> /dev/null \
        || { CR_DETAIL=shape; return 1; }
}
cr_unknown() { jq -nc --arg b "${1:-the base branch}" '[{name: "the required checks of \($b)", app: -1}]' > "$2/cr.req"; }

# cr_unanswered <dir>: the required checks no job left standing and no status
# answers, into <dir>/cr.unreadable.json. A check pinned to GitHub Actions is
# answered by a job alone, one pinned to another app by neither. Every run has
# finished, so none is still to come.
cr_unanswered() {
    jq -c --argjson app "$CR_ACTIONS_APP" --slurpfile j "$1/cr.joined" --slurpfile st "$1/cr.status" '
        ($j[0].names // []) as $jobs | [$st[].statuses[].context] as $ctx
        | [.[] | . as $q | select((($q.app == null or $q.app == $app) and ($jobs | index([$q.name])) != null
                                   or $q.app == null and ($ctx | index([$q.name])) != null) | not) | .name] | unique' \
        "$1/cr.req" > "$1/cr.unreadable.json" 2> /dev/null || { CR_DETAIL=shape; return 1; }
}

# cr_holes <dir> <now>: for a head that would pass, what its finished runs left
# out: a run whose jobs were read and that listed none, a finished job with no
# conclusion. 0 when there is nothing; else 1 while one of the runs changed
# under CR_SETTLE seconds ago, or 2, with each named in <dir>/cr.unreadable.json.
cr_holes() {
    local dir=$1 wait
    wait=$(jq -c -s --argjson now "$2" --argjson settle "$CR_SETTLE" --slurpfile flows "$dir/cr.flows" "$CR_DEFS"'
        . as $jobs
        | [$flows[0].workflow_runs[] | . as $r | [$jobs[] | select(.check_suite.id == $r.check_suite_id)] as $mine
           | (if ($mine | length) == 0 and (red or .conclusion == "skipped" | not) then "the jobs of \($r.name // $r.id)" else empty end),
             ($mine[] | select(.status == "completed" and (.conclusion | type) != "string") | "the result of \(.name)")
           | {name: ., at: ($r.updated_at | try fromdateiso8601 catch 0)}]
        | {wait: any(.[]; .at > $now - $settle), names: (map(.name) | unique)}' "$dir/cr.shaped" 2> /dev/null) \
        && jq -c .names <<< "$wait" > "$dir/cr.unreadable.json" || { CR_DETAIL=shape; return 1; }
    case "$wait" in
        *'"names":[]'*) return 0 ;;
        '{"wait":true'*) CR_DETAIL=shape; return 1 ;;
    esac
    CR_DETAIL=unreadable
    return 2
}

# cr_from_runs <repo> <num> <head> <dir>: cr_read's answer for a head whose
# check runs GitHub refused, into <dir>/cr.joined (the header has the rules).
# CR_DETAIL holds the refusal's detail, or nothing when it was kept.
cr_from_runs() {
    local repo=$1 num=$2 head=$3 dir=$4 was=$CR_DETAIL http=$CR_HTTP base key now stage rc
    base=$(jq -r '.base.ref | strings' "$dir/cr.pr" 2> /dev/null)
    if ! "$CR_GH" "$dir/cr.flows" api --method GET --paginate "repos/$repo/actions/runs?head_sha=$head&per_page=100"; then
        cr_fail "$dir/cr.flows"; rc=$?
        [ "$rc" -ne 2 ] || [ -z "$was" ] || { CR_DETAIL=$was CR_HTTP=$http; }
        return "$rc"
    fi
    CR_DETAIL= CR_HTTP=
    "$CR_GH" "$dir/cr.status" api --method GET --paginate "repos/$repo/commits/$head/status?per_page=100" \
        || { cr_fail "$dir/cr.status"; return; }
    now=$(date +%s)
    [ -n "$was" ] && { jq -nc --arg pr "$repo#$num" --argjson now "$now" '{pr: $pr, refused_at: $now}' > "$dir/cr.memo"; cr_keep "$dir"; }
    # The runs as one page, those of another head left out.
    jq -s -c --arg h "$head" "$CR_DEFS"'
        listed(.workflow_runs)
        | if all(.[]; all(.id, .workflow_id, .check_suite_id; type == "number")
                      and all(.event, .status, .created_at, .updated_at, .head_sha; type == "string")) then . else bad end
        | [.[] | select(.head_sha == $h)] | {total_count: length, workflow_runs: .}' "$dir/cr.flows" > "$dir/cr.next" 2> /dev/null \
        && mv "$dir/cr.next" "$dir/cr.flows" \
        && key=$(jq -c --arg h "$head" --arg b "$base" --slurpfile st "$dir/cr.status" "$CR_DEFS"'
            [$h, $b, ([.workflow_runs[] | [.id, .run_attempt, .status, .conclusion, .updated_at]] | sort),
             ([$st | listed(.statuses)[] | [.context, .state, .created_at]] | sort)] | tojson' "$dir/cr.flows" 2> /dev/null) \
        || { CR_DETAIL=shape; return 1; }
    : > "$dir/cr.shaped"
    # Unfinished: a run or a status still going says so with no job read.
    if ! jq -e --slurpfile st "$dir/cr.status" '
        all(.workflow_runs[]; .status == "completed")
        and all($st[].statuses[]; (.state // "") | IN("success", "failure", "error"))' "$dir/cr.flows" > /dev/null; then
        printf '{"row": "OPEN\\t%s\\topen\\tpassed\\t", "failed": []}\n' "$head" > "$dir/cr.joined"
        return 0
    fi
    if jq -e --argjson key "$key" '.key == $key' "$dir/cr.memo" > /dev/null 2>&1; then
        jq -c .joined "$dir/cr.memo" > "$dir/cr.joined" && jq -c .unreadable "$dir/cr.memo" > "$dir/cr.unreadable.json" \
            || { CR_DETAIL=shape; return 1; }
    else
        # The red keys first, then the rest. A replaced run is left out by the
        # rule for a cancelled run in runs-superseded.jq: keep the two in step.
        for stage in red rest; do
            jq -r --arg stage "$stage" "$CR_DEFS"'
                def key: [.workflow_id, .event];
                [.workflow_runs[] | select(.conclusion != "skipped")] as $live
                | [$live[] | . as $r | select((.conclusion == "cancelled"
                    and any($live[]; key == ($r | key) and [.created_at, .id] > [$r.created_at, $r.id])) | not)] as $stand
                | ([$stand[] | select(red) | key] | unique) as $reds
                | $stand[] | select(.conclusion != "startup_failure")
                | select((key as $k | $reds | index([$k]) != null) == ($stage == "red")) | .id' "$dir/cr.flows" > "$dir/cr.ids" 2> /dev/null \
                || { CR_DETAIL=shape; return 1; }
            cr_jobs "$repo" "$dir" "$now" || return
            cr_judge "$dir" "$head" || return
            [ "$(jq -r '.row | split("\t") | .[2:4] | join(" ")' "$dir/cr.joined")" = "final passed" ] || break
        done
        echo '[]' > "$dir/cr.unreadable.json"
        case "$(jq -r '.row | split("\t") | .[2:4] | join(" ")' "$dir/cr.joined")" in
            open*)
                # Nothing at the head, and nothing new for a while: a check
                # only a check run could answer may be all it has.
                jq -e --argjson now "$now" --argjson settle "$CR_SETTLE" --slurpfile f "$dir/cr.flows" --slurpfile st "$dir/cr.status" '
                    ($f[0].workflow_runs | length) == 0 and all($st[]; .statuses | length == 0)
                    and (.updated_at | try fromdateiso8601 catch $now) <= $now - $settle' "$dir/cr.pr" > /dev/null 2>&1 || return 0
                cr_required "$repo" "$base" "$dir" && cr_unanswered "$dir" || return ;;
            "final passed")
                cr_holes "$dir" "$now" || return
                cr_required "$repo" "$base" "$dir" && cr_unanswered "$dir" || return
                if [ "$(cat "$dir/cr.unreadable.json")" != "[]" ]; then
                    # A skipped run's job answers for a required check too.
                    jq -r '.workflow_runs[] | select(.conclusion == "skipped") | .id' "$dir/cr.flows" > "$dir/cr.ids"
                    if [ -s "$dir/cr.ids" ]; then
                        cr_jobs "$repo" "$dir" "$now" && cr_judge "$dir" "$head" && cr_holes "$dir" "$now" && cr_unanswered "$dir" || return
                    fi
                fi ;;
        esac
        jq -c --argjson key "$key" --argjson now "$now" --slurpfile j "$dir/cr.joined" --slurpfile u "$dir/cr.unreadable.json" \
            '. + {at: $now, key: $key, joined: $j[0], unreadable: $u[0]}' "$dir/cr.memo" > "$dir/cr.next" 2> /dev/null \
            && mv "$dir/cr.next" "$dir/cr.memo" && cr_keep "$dir"
    fi
    CR_DETAIL= CR_HTTP=
    [ "$(cat "$dir/cr.unreadable.json")" = "[]" ] || { CR_DETAIL=unreadable; return 2; }
}

cr_read() {
    local repo=$1 num=$2 dir=$3 merged state head rc LC_ALL=C
    CR_DETAIL= CR_HTTP= CR_HEAD= CR_QUOTA= CR_QUOTA_UNTIL=
    rm -f "$dir/cr.row" "$dir/cr.failed.json" "$dir/cr.unreadable.json"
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
    cr_kept "$repo" "$num" "$dir"
    if [ "$(cat "$dir/cr.memo")" != "{}" ]; then
        cr_from_runs "$repo" "$num" "$head" "$dir" || return
    elif ! "$CR_GH" "$dir/cr.runs" api --method GET --paginate "repos/$repo/commits/$head/check-runs?per_page=100"; then
        cr_fail "$dir/cr.runs"; rc=$?
        [ "$rc" -eq 2 ] && [ "$CR_HTTP" = 403 ] || return "$rc"
        cr_from_runs "$repo" "$num" "$head" "$dir" || return
    else
        "$CR_GH" "$dir/cr.status" api --method GET --paginate "repos/$repo/commits/$head/status?per_page=100" \
            || { cr_fail "$dir/cr.status"; return; }
        cr_join "$dir" "$head" || { CR_DETAIL=shape; return 1; }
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
    fi
    jq -r .row "$dir/cr.joined" > "$dir/cr.row" && jq -c .failed "$dir/cr.joined" > "$dir/cr.failed.json" \
        || { CR_DETAIL=shape; return 1; }
    return 0
}
