#!/usr/bin/env bash
# release-floor-check.sh -- run the macOS floor on the commit a release is cut
# from, and stop the release when a suite failed there.
#
# Pull requests merge without waiting for their macOS legs, so a commit on
# main may never have run every suite on the bash 3.2 floor. This is the
# release's own read of it, declared as a release check in
# .claude/shirabe-extensions/release.md.
#
# The commit is RELEASE_COMMIT when /release was given --commit, else HEAD,
# the commit /release cuts the release from, by its full sha. The release
# workflow's required-checks gate reads the floor jobs' results on that exact
# commit, so the check's job is to put a green floor there.
#
# The run is the newest run of macos-floor.yml recorded on the commit (its
# head_sha, where its jobs record their check runs) that tested the commit: a
# scheduled run, which checks out its head_sha, or a dispatch titled
# "macOS floor on <full sha>", the run-name macos-floor.yml gives a dispatch
# with that ref. A dispatch titled "macOS floor on main" or for another sha
# doesn't count, whatever commit it is recorded on. When the commit has no
# such run the check dispatches one, once, and only while the commit is
# origin/main's head after a fetch: a dispatch runs main's workflow and
# records its jobs on main's head, so for any other commit its results would
# never reach the commit, and the check exits 1 instead. It never dispatches
# for a commit that has a run: a red run stays red until a person re-runs its
# failed jobs, and the check then reads that run's newest attempt.
#
# It waits for the run by polling and reads it with
# scripts/macos-floor-verdict.sh, the rule the floor's own report and the
# watchdog read a run by. failed= is tested before verdict=, since a failed
# suite beside suites that were not run is verdict=none and still stops the
# release:
#
#   a suite failed                          exit 1, naming each; no variable
#                                           changes this
#   every suite passed                      the run's floor job names go
#                                           through skills/release/scripts/
#                                           required-checks.sh on the commit,
#                                           the gate's own read: exit 0 when
#                                           each one's newest result there is
#                                           green, else exit 1 naming the job
#                                           a newer result replaced
#   no suite failed and none is not run,    exit 1: the suites could not be
#   and the run is not green                listed, so no suite ran
#   suites not run, none failed, attempt 1  asks GitHub once to re-run the
#                                           run's failed jobs, waits, and
#                                           reads the run again
#   suites still not run after that, or     exit 1, listing them; no variable
#   the run was already on a later attempt  changes this
#
# The watchdog neither counts nor re-runs this run, since its title is never
# "macOS floor on main"; the one re-run here is this check's own.
#
# Each wait for a run is capped at RELEASE_FLOOR_MAX_WAIT_SECONDS, five hours
# by default. A suite job's own timeout in macos-floor.yml starts only once the
# job has a runner, so a run that stays queued, whatever holds it (a GitHub
# outage, every macOS runner the account may use in parallel busy), is bounded
# by nothing else; a release's floor once waited more than seven hours that
# way. The check doesn't cancel other runs to make room: the cap is what keeps
# a stuck queue from holding a release without end, so it stays. A normal
# floor run's first attempt takes up to about four hours,
# queue included. Each wait has its own budget, since each is a fresh trip
# through the macOS queue: the wait for another commit's run, the wait for the
# run it dispatched (counted from the dispatch, so the wait for GitHub to list
# that run is in it) and the wait after the re-run of failed jobs. While it
# waits it prints the run's status every 10 minutes. At the cap it exits 1,
# naming the run, its status and how long it waited: running the check again
# finds the same run and waits for it again, and a larger
# RELEASE_FLOOR_MAX_WAIT_SECONDS gives it longer. A person watching a release
# can still stop the check.
#
# It never dispatches while any dispatched floor run for another commit (a
# run titled "macOS floor on <another full sha>", the title this check's own
# dispatches get) is unfinished, as when main moved since an earlier pass. It
# waits for that run to finish, then dispatches for the commit.
#
# With RELEASE_DRY_RUN=1 it starts nothing: no dispatch, no re-run and no
# wait. It prints the commit and the run it found with its verdict (or its
# status when the run is unfinished), or that it found none, and exits 0. A
# read that fails still exits 1, since there is then nothing to print.
#
# Usage: scripts/release-floor-check.sh
#
# Run it from the repository root, as /shirabe:release runs a declared check;
# git reads the repository of the current directory.
#
# Environment:
#   RELEASE_COMMIT              the full 40-hex sha of the commit the release is
#                               cut from, when /release got --commit. Empty or
#                               unset: HEAD. origin/main's head is read only to
#                               decide whether a dispatch may run, since one
#                               records on main's tip. Anything else is refused
#   RELEASE_DRY_RUN             1 to read and print without starting anything;
#                               default 0
#   GITHUB_REPOSITORY           owner/repo; default `gh repo view`'s
#   RELEASE_FLOOR_POLL_SECONDS  seconds between two reads while waiting;
#                               default 60
#   RELEASE_FLOOR_MAX_WAIT_SECONDS
#                               the longest each wait for a run lasts before
#                               the check fails; default 18000 (five hours)
#
# Requires git, gh (logged in: the dispatch and the re-run are the releaser's
# own), jq, and scripts/macos-floor-verdict.sh beside this script.
#
# Exit codes:
#   0 -- every suite passed on the commit; or a dry run
#   1 -- a suite failed, suites were still not run after the one re-run, the
#        suites could not be listed, a wait for a run reached its cap, or the
#        floor could not be read: a failed fetch, a refused gh call, the
#        verdict script's exit 2
#   2 -- the environment is incomplete
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

die() { echo "release-floor-check: $*" >&2; exit 2; }
fail() { echo "release-floor-check: $*" >&2; exit 1; }

FLOOR_WORKFLOW=macos-floor.yml
# macos-floor.yml's run-name is "macOS floor on <ref>". Rewording it without
# this would leave the check finding no run: it would dispatch one at every
# release and then wait for a title that never appears.
# scripts/macos-floor-verdict_test.sh fails when the two differ.
TITLE_PREFIX="macOS floor on "
DRY_RUN=${RELEASE_DRY_RUN:-0}
POLL=${RELEASE_FLOOR_POLL_SECONDS:-60}
MAX_WAIT=${RELEASE_FLOOR_MAX_WAIT_SECONDS:-18000}
STATUS_EVERY=600 # seconds between two status lines while a run is waited for

case "$DRY_RUN" in 0|1) ;; *) die "RELEASE_DRY_RUN is not 0 or 1: $DRY_RUN" ;; esac
case "$POLL" in ''|*[!0-9]*) die "RELEASE_FLOOR_POLL_SECONDS is not a number: $POLL" ;; esac
case "$MAX_WAIT" in ''|*[!0-9]*) die "RELEASE_FLOOR_MAX_WAIT_SECONDS is not a number: $MAX_WAIT" ;; esac
# Base 10, so a leading zero is not read as octal: 0900 is 900 seconds.
MAX_WAIT=$((10#$MAX_WAIT))
command -v git >/dev/null 2>&1 || die "git is required"
command -v gh >/dev/null 2>&1 || die "gh is required"
command -v jq >/dev/null 2>&1 || die "jq is required"

HERE="$(cd "$(dirname "$0")" && pwd)"
VERDICT="$HERE/macos-floor-verdict.sh"
[ -f "$VERDICT" ] || die "macos-floor-verdict.sh is not beside this script"

T=$(mktemp -d "${TMPDIR:-/tmp}/release-floor-check.XXXXXX") || die "mktemp failed"
trap 'rm -rf "$T"' EXIT

# -- the commit -----------------------------------------------------------------

if [ -n "${RELEASE_COMMIT:-}" ]; then
    # A release cut from a named commit: /shirabe:release checked that it is on
    # origin/main and passes its full sha here.
    SHA=$RELEASE_COMMIT
    case "$SHA" in *[!0-9a-f]*|"") fail "RELEASE_COMMIT is not a full sha: $SHA" ;; esac
    [ "${#SHA}" -eq 40 ] || fail "RELEASE_COMMIT is not a full sha: $SHA"
    SHA_FROM="RELEASE_COMMIT"
else
    # Without --commit, /shirabe:release cuts the release from HEAD, so HEAD is
    # the release commit. origin/main's head is read only to decide whether a
    # dispatch would record on this commit (main_tip, below).
    SHA=$(git rev-parse --verify --quiet 'HEAD^{commit}') \
        || fail "could not read HEAD"
    case "$SHA" in *[!0-9a-f]*|"") fail "HEAD is not a full sha: $SHA" ;; esac
    [ "${#SHA}" -eq 40 ] || fail "HEAD is not a full sha: $SHA"
    SHA_FROM="HEAD"
fi
TITLE="$TITLE_PREFIX$SHA"
echo "Release commit: $SHA ($SHA_FROM)"

R=${GITHUB_REPOSITORY:-}
if [ -z "$R" ]; then
    R=$(gh repo view --json nameWithOwner --jq .nameWithOwner) \
        || fail "could not read the repository's name"
fi
case "$R" in */*) ;; *) fail "not an owner/repo name: $R" ;; esac
# The verdict script reads the run from the repository this names.
export GITHUB_REPOSITORY="$R"

# -- the run --------------------------------------------------------------------

RUN=""
RUN_STATUS=""
RUN_URL=""

# find_run [all]: the newest floor run recorded on the commit that tested it,
# into RUN, RUN_STATUS and RUN_URL; RUN stays empty when there is none. A run's
# jobs record their check runs on its head_sha, so only a run whose head_sha
# is the commit puts results on it. Of those, two kinds tested the commit
# itself: a scheduled run, which checks out its head_sha, and a dispatch
# titled for the commit's full sha, which checks out that sha. A dispatch
# titled for another ref (main, or another sha) tested whatever that ref was
# and never counts, even when its head_sha is the commit.
#
# GitHub is asked for the runs recorded on the commit, which is one page. With
# "all" it is asked for the workflow's whole history, a page per hundred runs.
# The rule is applied here either way, so the filter can only leave a run out,
# never let one in, and look, below, reads the whole history before anything
# rests on there being no run. An answer without a list of runs on every page
# is a failed read, not a commit with no run.
#
# The optional filter goes through the positional parameters because bash 3.2,
# macOS's, fails on an empty array under set -u.
find_run() {
    local line
    set -- "${1:-commit}"
    [ "$1" = all ] || set -- "$1" -f head_sha="$SHA"
    shift
    gh api --paginate -X GET "repos/$R/actions/workflows/$FLOOR_WORKFLOW/runs" \
        -f per_page=100 "$@" --jq '{runs: .workflow_runs}' >"$T/pages" \
        || fail "could not list the $FLOOR_WORKFLOW runs"
    jq -s -e 'length > 0 and all(.[]; .runs | type == "array")' "$T/pages" >/dev/null 2>&1 \
        || fail "could not list the $FLOOR_WORKFLOW runs: the answer isn't a list of runs"
    jq -c '.runs[]' "$T/pages" >"$T/runs" \
        || fail "could not read the $FLOOR_WORKFLOW runs listed"
    line=$(jq -r -s --arg title "$TITLE" --arg sha "$SHA" '
        [.[] | select(.head_sha == $sha
                      and (.event == "schedule"
                           or (.event == "workflow_dispatch" and .display_title == $title)))]
        | sort_by(.created_at, .id) | last // empty
        | [.id, .status, .html_url] | @tsv' "$T/runs") \
        || fail "could not read the $FLOOR_WORKFLOW runs listed"
    RUN=""
    [ -n "$line" ] || return 0
    IFS=$'\t' read -r RUN RUN_STATUS RUN_URL <<<"$line"
    case "$RUN" in ''|*[!0-9]*) fail "a listed run has no id: $line" ;; esac
}

# look: find_run, and when it finds none the whole history once. Every "no run"
# the check acts on before its dispatch comes from here, and other_run reads
# the listing this leaves.
look() {
    find_run
    [ -n "$RUN" ] || find_run all
}

# gh_retry <out> <err> <gh args...>: gh into <out>, its stderr into <err>.
# GitHub's jobs listings fail with a 5xx now and then, on every form of the
# call, so a 5xx is tried again after 2, 5 and 10 seconds (GH_RETRY_DELAYS
# overrides the waits). Any other failure, a 4xx included, returns at once.
gh_retry() {
    local out=$1 err=$2 d; shift 2
    for d in ${GH_RETRY_DELAYS:-2 5 10} last; do
        gh "$@" >"$out" 2>"$err" && return 0
        if [ "$d" = last ] || ! grep -qE 'HTTP 5[0-9][0-9]' "$err"; then return 1; fi
        sleep "$d"
    done
}

# clock: the time now, in seconds since the epoch, into NOW_S.
NOW_S=""
clock() {
    NOW_S=$(date +%s) || fail "could not read the clock"
    case "$NOW_S" in ''|*[!0-9]*) fail "the clock is not a number: $NOW_S" ;; esac
}

# span <seconds>: the seconds as hours and minutes, 1h05m.
span() {
    printf '%dh%02dm' $(($1 / 3600)) $(($1 % 3600 / 60))
}

# cap_hint: how to go on past the cap, printed under each cap message.
cap_hint() {
    local more=$((MAX_WAIT * 2))
    [ "$more" -gt 0 ] || more=18000
    echo "Or raise the cap, for example RELEASE_FLOOR_MAX_WAIT_SECONDS=$more, and run the check again." >&2
}

# wait_for <attempt> [<start> [other]]: poll the run until it is completed on
# that attempt or a later one. The attempt matters after a re-run is asked
# for: until GitHub starts it the run still reads completed, on the attempt
# that lost its jobs. The wait is counted from <start>, the clock when it was called when
# that is empty, prints the run's status every STATUS_EVERY seconds, and fails
# once it has lasted MAX_WAIT seconds; "other" says the run is another
# commit's, titled OTHER_TITLE, for that failure's message.
wait_for() {
    local min=$1 start=${2:-} whose=${3:-} state status attempt said="" waited told=0
    if [ -z "$start" ]; then
        clock
        start=$NOW_S
    fi
    while :; do
        state=$(gh api -X GET "repos/$R/actions/runs/$RUN" --jq '"\(.status) \(.run_attempt)"') \
            || fail "could not read floor run $RUN"
        status=${state%% *}
        attempt=${state##* }
        case "$attempt" in ''|*[!0-9]*) fail "floor run $RUN has no attempt number: $state" ;; esac
        if [ "$status" = completed ] && [ "$attempt" -ge "$min" ]; then
            return 0
        fi
        clock
        waited=$((NOW_S - start))
        if [ -z "$said" ]; then
            echo "Waiting for floor run $RUN ($RUN_URL): $status, attempt $attempt"
            said=1
            told=$waited
        fi
        if [ "$waited" -ge "$MAX_WAIT" ]; then
            if [ "$whose" = other ]; then
                echo "release-floor-check: floor run $RUN ($RUN_URL), \"$OTHER_TITLE\", is for another commit and is still $status on attempt $attempt after waiting $(span "$waited"), the cap set by RELEASE_FLOOR_MAX_WAIT_SECONDS ($MAX_WAIT seconds). The check waits for it before it dispatches a floor run on $SHA." >&2
            else
                echo "release-floor-check: floor run $RUN ($RUN_URL) is still $status on attempt $attempt after waiting $(span "$waited"), the cap set by RELEASE_FLOOR_MAX_WAIT_SECONDS ($MAX_WAIT seconds)." >&2
            fi
            echo "A floor job's own timeout starts only once it has a runner, so a run waiting for a macOS runner is bounded by this cap alone." >&2
            if [ "$whose" = other ]; then
                echo "To go on, run the check again: it waits for that run again, and dispatches on $SHA once it has finished." >&2
            else
                echo "To go on, run the check again: it finds this run and waits for it again, without dispatching another." >&2
            fi
            cap_hint
            exit 1
        fi
        if [ $((waited - told)) -ge "$STATUS_EVERY" ]; then
            echo "Still waiting for floor run $RUN ($RUN_URL): $status, attempt $attempt; waited $(span "$waited") of the $(span "$MAX_WAIT") cap"
            told=$waited
        fi
        sleep "$POLL"
    done
}

# other_run: an unfinished dispatched run titled for another full sha, as this
# check's dispatch for an earlier commit is, into RUN, RUN_STATUS and RUN_URL
# from the whole history look left in $T/runs; RUN stays empty when there is none.
other_run() {
    local line
    line=$(jq -r -s --arg title "$TITLE" --arg prefix "$TITLE_PREFIX" --arg waited "$WAITED" '
        ($waited | split(" ")) as $done
        | [.[] | select(.event == "workflow_dispatch" and .status != "completed"
                      and ((.id | tostring) as $i | $done | index($i) | not)
                      and .display_title != $title
                      and (.display_title | startswith($prefix))
                      and (.display_title | ltrimstr($prefix) | test("^[0-9a-f]{40}$")))]
        | sort_by(.created_at, .id) | last // empty
        | [.id, .status, .html_url, .display_title] | @tsv' "$T/runs") \
        || fail "could not read the $FLOOR_WORKFLOW runs listed"
    RUN=""
    [ -n "$line" ] || return 0
    IFS=$'\t' read -r RUN RUN_STATUS RUN_URL OTHER_TITLE <<<"$line"
    case "$RUN" in ''|*[!0-9]*) fail "a listed run has no id: $line" ;; esac
}

verdict=""
failed=""
not_run=""
attempt=""

# read_verdict: the verdict script's four lines for the run.
read_verdict() {
    bash "$VERDICT" "$RUN" >"$T/verdict" </dev/null \
        || fail "could not read the verdict of floor run $RUN"
    verdict=$(sed -n 's/^verdict=//p' "$T/verdict")
    failed=$(sed -n 's/^failed=//p' "$T/verdict")
    not_run=$(sed -n 's/^not_run=//p' "$T/verdict")
    attempt=$(sed -n 's/^attempt=//p' "$T/verdict")
    case "$verdict" in green|red|none) ;; *) fail "floor run $RUN has no verdict line: $verdict" ;; esac
    case "$attempt" in ''|*[!0-9]*) fail "floor run $RUN has no attempt number: $attempt" ;; esac
    echo "Floor run $RUN_URL: verdict $verdict, attempt $attempt; failed: ${failed:-none}; not run: ${not_run:-none}"
}

# main_tip: 0 when the commit is origin/main's head after a fetch, 1 when it
# isn't, with origin/main's head in TIP. A dispatch runs main's workflow file
# and its jobs record on main's head at that moment, whatever ref they check
# out, so only a dispatch made while the commit is main's head puts the
# floor's results on the commit.
TIP=""
main_tip() {
    git fetch --quiet origin main || fail "could not fetch origin/main"
    TIP=$(git rev-parse --verify --quiet 'origin/main^{commit}') \
        || fail "could not read origin/main's head"
    [ "$TIP" = "$SHA" ]
}

# not_tip_stop: the commit has no floor run and a dispatch can't put one on it.
not_tip_stop() {
    echo "release-floor-check: no floor run is recorded on $SHA, and $SHA is not origin/main's head ($TIP)." >&2
    echo "A floor dispatched now would record its results on $TIP, not on $SHA, so the release's required checks would still miss them." >&2
    echo "Release origin/main's head, or wait for a scheduled floor run on $SHA." >&2
    exit 1
}

GATE="$HERE/../skills/release/scripts/required-checks.sh"
CONFIRM_OUT=""

# confirm: the floor jobs' newest results on the commit, read the way the
# release workflow reads its required checks (skills/release/scripts/
# required-checks.sh, through scripts/signoff-read.sh). The run's verdict says
# its own jobs passed; this says nothing newer on the commit, such as a later
# run that failed, replaced them. 0 when every floor job's newest result is a
# green check run, 1 when one isn't; a read that fails stops the check.
confirm() {
    local names rc
    # filter=all, since GitHub answers the default latest-attempt view with
    # HTTP 502 often, and through gh_retry. Every attempt lists the
    # run's job names, so each name is kept once; the gate reads each one's
    # newest result itself.
    gh_retry "$T/names" "$T/err" api --paginate -X GET "repos/$R/actions/runs/$RUN/jobs" -f filter=all -f per_page=100 \
            --jq '.jobs[].name' \
        || { cat "$T/err" >&2; fail "could not list the jobs of floor run $RUN"; }
    names=$(grep '^macOS floor' "$T/names" | awk '!seen[$0]++' || true)
    [ -n "$names" ] || fail "floor run $RUN has no floor jobs to confirm"
    [ -f "$GATE" ] || die "skills/release/scripts/required-checks.sh is not in this repository"
    CONFIRM_OUT=$(printf '%s\n' "$names" | bash "$GATE" "$R" "$SHA" 2>&1)
    rc=$?
    case "$rc" in
        0) return 0 ;;
        1) return 1 ;;
    esac
    printf '%s\n' "$CONFIRM_OUT" >&2
    fail "could not read the floor's results on $SHA"
}

OTHER_TITLE=""
WAITED="" # the runs waited for, which a listing may still show unfinished

look

if [ "$DRY_RUN" = 1 ]; then
    if [ -z "$RUN" ]; then
        if ! main_tip; then
            echo "Dry run: found no floor run recorded on $SHA, and it is not origin/main's head ($TIP); would stop the release, since a dispatch would record on $TIP."
            exit 0
        fi
        other_run
        if [ -n "$RUN" ]; then
            echo "Dry run: found no floor run recorded on $SHA; floor run $RUN_URL (\"$OTHER_TITLE\") is still $RUN_STATUS, so it would wait for that run, then dispatch one."
        else
            echo "Dry run: found no floor run recorded on $SHA; would dispatch one."
        fi
    elif [ "$RUN_STATUS" != completed ]; then
        echo "Dry run: found floor run $RUN_URL, $RUN_STATUS; would wait for it."
    else
        read_verdict
        if [ "$verdict" = green ]; then
            if confirm; then
                echo "Dry run: the floor jobs' newest results on $SHA are green."
            else
                printf '%s\n' "$CONFIRM_OUT"
                echo "Dry run: the floor jobs' newest results on $SHA are not all green; the check would stop the release."
            fi
        fi
        echo "Dry run: found floor run $RUN_URL; nothing started."
    fi
    exit 0
fi

while [ -z "$RUN" ]; do
    # A dispatched floor run for another commit, still unfinished: wait for
    # it rather than start a second floor beside it.
    other_run
    [ -n "$RUN" ] || break
    echo "Floor run $RUN_URL (\"$OTHER_TITLE\") is still $RUN_STATUS; waiting for it to finish before dispatching on $SHA."
    wait_for 1 "" other
    WAITED="$WAITED $RUN"
    look
done

if [ -z "$RUN" ]; then
    # Read right before the dispatch, so the window in which main can move
    # under it is the dispatch call itself.
    main_tip || not_tip_stop
    # The workflow file is main's; the commit is the run's `ref` input, which
    # macos-floor.yml checks out and names the run after.
    gh api -X POST "repos/$R/actions/workflows/$FLOOR_WORKFLOW/dispatches" \
        -f ref=main -f "inputs[ref]=$SHA" >/dev/null \
        || fail "could not dispatch $FLOOR_WORKFLOW on $SHA"
    # The wait for the run it dispatched is counted from here, so the wait
    # for GitHub to list it is under the same cap.
    clock
    dispatched_at=$NOW_S
    echo "Dispatched a floor run on $SHA; waiting for GitHub to list it."
    while :; do
        find_run
        [ -n "$RUN" ] && break
        clock
        if [ $((NOW_S - dispatched_at)) -ge "$MAX_WAIT" ]; then
            # The last word on it is the whole history, not the filter.
            find_run all
            [ -n "$RUN" ] && break
            echo "release-floor-check: no floor run titled \"$TITLE\" on $SHA is listed $(span $((NOW_S - dispatched_at))) after the dispatch, the cap set by RELEASE_FLOOR_MAX_WAIT_SECONDS ($MAX_WAIT seconds)." >&2
            echo "If origin/main moved during the dispatch, the run recorded on the new head and never counts for $SHA." >&2
            echo "To go on, look for the run on the $FLOOR_WORKFLOW page and run the check again: it waits for that run once it is listed, and dispatches again only when none is." >&2
            cap_hint
            exit 1
        fi
        sleep "$POLL"
    done
    wait_for 1 "$dispatched_at"
else
    echo "Found floor run $RUN_URL for the commit; not dispatching."
    wait_for 1
fi

# The one re-run is asked only on attempt 1, and only once in this pass.
reran=""
outcome=""
while :; do
    read_verdict
    if [ -n "$failed" ]; then
        outcome=failed
    elif [ "$verdict" = green ]; then
        outcome=green
    elif [ -z "$not_run" ]; then
        outcome=unlisted
    elif [ "$attempt" = 1 ] && [ -z "$reran" ]; then
        gh api -X POST "repos/$R/actions/runs/$RUN/rerun-failed-jobs" >/dev/null \
            || fail "the re-run of the failed jobs of floor run $RUN was refused"
        reran=1
        echo "Asked for a re-run of the failed jobs of floor run $RUN; not run: $not_run"
        wait_for 2
        continue
    else
        outcome=incomplete
    fi
    break
done

case "$outcome" in
    failed)
        echo "The macOS floor failed on $SHA. Suites that failed: $failed"
        [ -z "$not_run" ] || echo "Suites not run: $not_run"
        echo "A failed suite stops the release."
        exit 1 ;;
    green)
        if ! confirm; then
            printf '%s\n' "$CONFIRM_OUT"
            echo "Floor run $RUN_URL is green, but the floor jobs' newest results on $SHA are not: a later result on the commit replaced them."
            echo "A floor job that isn't green on the release commit stops the release."
            exit 1
        fi
        echo "The macOS floor is green on $SHA."
        exit 0 ;;
    unlisted)
        echo "The suites of floor run $RUN_URL could not be listed, so no suite ran on $SHA."
        exit 1 ;;
esac

echo "The macOS floor is incomplete on $SHA: no suite failed, and these never ran, on attempt $attempt: $not_run"
echo "Run: $RUN_URL"
echo "An incomplete floor stops the release; re-run the run's failed jobs on GitHub, then run the check again."
exit 1
