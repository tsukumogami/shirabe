#!/usr/bin/env bash
# release-floor-check_test.sh -- test harness for
# scripts/release-floor-check.sh.
#
# Usage: bash scripts/release-floor-check_test.sh
#
# Each case runs the check in a throwaway clone whose origin/main head is a
# known commit, against a stub gh, first on PATH. The stub serves the floor
# runs a case writes, each run's status and attempt, and its jobs, and records
# every dispatch and every re-run asked for. A dispatch makes the run the case
# prepared show up in the listing, and a re-run swaps in the next attempt's
# jobs, so the check's waits are exercised; the poll interval is 0, and a stub
# date lets a case move the clock on at each read to reach the wait's cap.
#
# The check runs the real scripts/macos-floor-verdict.sh behind the stub, so
# the job records a case writes are what decides each verdict here. This
# harness is in scripts/bash-floor/release.list, which is what runs the
# verdict script on the bash 3.2 floor.
#
# The last cases read back .claude/shirabe-extensions/release.md,
# scripts/bash-floor/release.list and check-release-scripts.yml.
#
# Requires git and jq, like the check.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
# RELEASE_FLOOR_CHECK_UNDER_TEST runs the cases against another copy of the
# check, as when a new case is seen failing against the one before it.
SCRIPT=${RELEASE_FLOOR_CHECK_UNDER_TEST:-"$SCRIPT_DIR/release-floor-check.sh"}
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/release-floor-check-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
trap cleanup EXIT

# The scripts wait 2, 5 and 10 seconds between retries of a 5xx; not here.
export GH_RETRY_DELAYS="0 0 0"

mkdir "$T/bin" || exit 1
cat >"$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
# The stub gh: answers the calls release-floor-check.sh and
# macos-floor-verdict.sh make from the files under $STUB_DIR, and records each
# write. --jq is applied with the real jq.
printf '%s\n' "$*" >>"$STUB_DIR/calls"
jqf=""
prev=""
for a in "$@"; do
    [ "$prev" = "--jq" ] && jqf=$a
    prev=$a
done
rid="" # the run a call names, in repos/<owner>/<repo>/actions/runs/<id>[/...]
for a in "$@"; do
    case "$a" in repos/*/actions/runs/*) rid=${a#*/actions/runs/}; rid=${rid%%/*} ;; esac
done
out() { if [ -n "$jqf" ]; then jq -r "$jqf"; else cat; fi; }
fails() { # fails <key>: refuse the call when the case asked for it
    if [ -f "$STUB_DIR/fail-$1" ]; then echo "gh: stub refusal (HTTP 500)" >&2; exit 1; fi
}
limit() { # limit: in a case on the stub clock, refuse past 200 reads of a run or
    # the listing, so a cap that never fires fails the case instead of hanging it
    [ -f "$STUB_DIR/clock-step" ] || return 0
    echo x >>"$STUB_DIR/reads"
    if [ "$(grep -c . "$STUB_DIR/reads")" -gt 200 ]; then
        echo "gh: stub refusal: over 200 reads, the wait has no cap" >&2; exit 1
    fi
}
case "$*" in
    "repo view"*)
        fails repo
        jq -n '{nameWithOwner: "owner/repo"}' | out ;;
    *"/actions/runs/"*"/rerun-failed-jobs"*)
        fails rerun
        echo "$rid" >>"$STUB_DIR/reran"
        # The next attempt: the files a case put under after-rerun-<id>
        # replace the run's jobs, attempt and statuses.
        if [ -d "$STUB_DIR/after-rerun-$rid" ]; then
            cp "$STUB_DIR/after-rerun-$rid"/* "$STUB_DIR/"
        fi ;;
    *"/actions/runs/"*"/jobs"*)
        fails jobs
        fails "jobs-$rid"
        # jobs-502 holds how many more jobs reads answer 502 before one answers.
        if [ -f "$STUB_DIR/jobs-502" ] && [ "$(cat "$STUB_DIR/jobs-502")" -gt 0 ]; then
            echo $(( $(cat "$STUB_DIR/jobs-502") - 1 )) >"$STUB_DIR/jobs-502"
            echo "gh: Server Error (HTTP 502)" >&2; exit 1
        fi
        # GitHub answers the latest-attempt view of the jobs with 502 often,
        # so every case here proves the check never asks for it: the jobs
        # below are the filter=all view.
        case " $* " in
            *" filter=all "*) ;;
            *) echo "gh: Server Error (HTTP 502)" >&2; exit 1 ;;
        esac
        # jobs-status-<id>, one status per line, read like status-<id>: what
        # each read gives every job's status.
        js=""
        f="$STUB_DIR/jobs-status-$rid"
        if [ -f "$f" ]; then
            js=$(sed -n 1p "$f")
            if [ "$(grep -c . "$f")" -gt 1 ]; then
                sed 1d "$f" >"$f.next" && mv "$f.next" "$f"
            fi
        fi
        jq -s --arg s "$js" '{jobs: map(if $s == "" then . else .status = $s end)}' "$STUB_DIR/jobs-$rid" | out ;;
    *"/actions/runs/"*)
        # One run: its status and attempt. status-<id> holds one status per
        # line; each read takes the first while more than one is left, so the
        # last one stays. A line "<status> <n>" also moves the run to attempt
        # n from that read on.
        fails run
        limit
        f="$STUB_DIR/status-$rid"
        line=$(sed -n 1p "$f")
        status=${line%% *}
        case "$line" in *" "*) echo "${line##* }" >"$STUB_DIR/attempt-$rid" ;; esac
        if [ "$(grep -c . "$f")" -gt 1 ]; then
            sed 1d "$f" >"$f.next" && mv "$f.next" "$f"
        fi
        jq -n --arg s "$status" --argjson a "$(cat "$STUB_DIR/attempt-$rid")" \
            '{status: $s, run_attempt: $a}' | out ;;
    *"/actions/workflows/macos-floor.yml/dispatches"*)
        fails dispatch
        echo "$*" >>"$STUB_DIR/dispatched"
        # The run a case prepared arrives in the listing, after list-lag
        # more listings.
        if [ -f "$STUB_DIR/on-dispatch" ]; then
            mv "$STUB_DIR/on-dispatch" "$STUB_DIR/arriving"
        fi ;;
    *"/actions/workflows/macos-floor.yml/runs"*)
        fails list
        limit
        if [ -f "$STUB_DIR/arriving" ]; then
            lag=$(cat "$STUB_DIR/list-lag" 2>/dev/null || echo 0)
            if [ "$lag" -gt 0 ]; then
                echo $((lag - 1)) >"$STUB_DIR/list-lag"
            else
                cat "$STUB_DIR/arriving" >>"$STUB_DIR/runs"
                rm "$STUB_DIR/arriving"
            fi
        fi
        # -f head_sha=<sha> lists that commit's runs only, as GitHub does; a
        # case's filter-misses makes that listing leave them all out.
        sha=""
        for a in "$@"; do
            case "$a" in head_sha=*) sha=${a#head_sha=} ;; esac
        done
        # A case's odd-commit or odd-all is the answer to the commit's
        # listing or the whole one: exit 0, whatever it holds.
        odd="$STUB_DIR/odd-all"
        [ -z "$sha" ] || odd="$STUB_DIR/odd-commit"
        if [ -f "$odd" ]; then out <"$odd"; exit 0; fi
        [ -z "$sha" ] || [ ! -f "$STUB_DIR/filter-misses" ] || sha=none
        jq -s --arg sha "$sha" '{workflow_runs: map(select($sha == "" or .head_sha == $sha))}' "$STUB_DIR/runs" | out ;;
    *"/check-runs/"*"/annotations"*)
        # A job's annotations, read for a run whose jobs have ids: none.
        echo '[]' | out ;;
    *"/commits/"*"/statuses"*)
        # The commit's statuses, read by scripts/signoff-read.sh: none.
        fails statuses
        echo '[]' ;;
    *"/commits/"*"/check-runs"*)
        # The commit's check runs, read by scripts/signoff-read.sh, as GitHub
        # records them: every job of every run whose head_sha is the commit,
        # stamped with the run's created_at, plus the check runs a case put
        # in commit-checks (one JSON object per line).
        fails checks
        sha=""
        for a in "$@"; do
            case "$a" in repos/*/commits/*) sha=${a#*/commits/}; sha=${sha%%/*} ;; esac
        done
        {
            jq -r --arg s "$sha" 'select(.head_sha == $s) | "\(.id) \(.created_at)"' "$STUB_DIR/runs" \
                | while read -r id at; do
                    [ -f "$STUB_DIR/jobs-$id" ] || continue
                    jq -c --arg at "$at" '{name, status: "completed", conclusion, started_at: $at,
                        completed_at: $at, app: {slug: "github-actions"}}' "$STUB_DIR/jobs-$id"
                done
            [ ! -f "$STUB_DIR/commit-checks" ] || cat "$STUB_DIR/commit-checks"
        } | jq -s '{total_count: length, check_runs: .}' ;;
    *) echo "gh stub: unhandled: $*" >&2; exit 1 ;;
esac
exit 0
EOF
chmod +x "$T/bin/gh" || exit 1

# The stub date. When a case wrote $STUB_DIR/clock-step, `date +%s` reads a
# clock that starts at 1792670400 and moves on by clock-step seconds at each
# read, so a case can run the check's cap on the wait in no time. Every other
# call, and every call in a case without clock-step, is the real date's.
cat >"$T/bin/date" <<'EOF'
#!/usr/bin/env bash
if [ "$*" = "+%s" ] && [ -n "${STUB_DIR:-}" ] && [ -f "$STUB_DIR/clock-step" ]; then
    now=$(cat "$STUB_DIR/clock" 2>/dev/null || echo 1792670400)
    echo $((now + $(cat "$STUB_DIR/clock-step"))) >"$STUB_DIR/clock"
    echo "$now"
    exit 0
fi
# This stub is first on PATH: the real date is on the rest of it.
PATH=${PATH#*:} exec date "$@"
EOF
chmod +x "$T/bin/date" || exit 1

# -- the repository: an origin whose main has one commit, and a clone of it ------

export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
g() { git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false "$@"; }

commit() { # commit <work tree> <message>: one more commit on main, pushed to origin
    echo "$2" >>"$1/file" && g -C "$1" add file && g -C "$1" commit -q -m "$2" \
        && g -C "$1" push -q origin main
}

{
    g init -q --bare "$T/origin.git" \
        && g --git-dir="$T/origin.git" symbolic-ref HEAD refs/heads/main \
        && g init -q "$T/work" \
        && g -C "$T/work" symbolic-ref HEAD refs/heads/main \
        && g -C "$T/work" remote add origin "$T/origin.git" \
        && commit "$T/work" "first" \
        && g clone -q "$T/origin.git" "$T/clone"
} >"$T/setup.log" 2>&1 || { echo "could not build the test repository:"; cat "$T/setup.log"; exit 1; }

SHA=$(g -C "$T/clone" rev-parse origin/main)
SHORT=${SHA:0:12}
OTHER_SHA=0123456789abcdef0123456789abcdef01234567
CLONE="$T/clone"

# A fixed clock for the runs' created_at: 2026-10-22T12:00:00Z.
NOW=1792670400
iso() { # iso <hours ago>
    jq -n -r --argjson s $((NOW - $1 * 3600)) '$s | todate'
}

N=0
CASE=""
fresh() { # a new stub directory in $CASE, with no runs
    N=$((N + 1))
    CASE="$T/case$N"
    mkdir "$CASE" && : >"$CASE/runs"
}

# suites <dir> <id> [attempt=<n>] [listed=no] <suite>=<passed|failed|lost>...:
# the jobs of one run as scripts/macos-floor-verdict.sh reads them, and the
# run's attempt (1 unless given), written under <dir>. A lost suite is a job
# GitHub never gave a runner: cancelled, with an empty runner_name. listed=no
# is a run whose suites job failed, so no suite job exists.
suites() {
    local dir=$1 id=$2 attempt=1 listed=success kv conclusion runner; shift 2
    for kv in "$@"; do
        case "$kv" in listed=no) listed=failure ;; esac
    done
    jq -n -c --arg c "$listed" '{name: "suites", conclusion: $c, runner_name: "GitHub Actions 1"}' >"$dir/jobs-$id"
    for kv in "$@"; do
        case "$kv" in
            attempt=*) attempt=${kv#attempt=}; continue ;;
            listed=*) continue ;;
        esac
        runner="GitHub Actions 2"
        case "${kv#*=}" in
            passed) conclusion=success ;;
            failed) conclusion=failure ;;
            lost) conclusion=cancelled; runner="" ;;
            *) echo "suites: unknown result: $kv" >&2; exit 1 ;;
        esac
        jq -n -c --arg n "macOS floor: ${kv%%=*}" --arg c "$conclusion" --arg r "$runner" \
            '{name: $n, conclusion: $c, runner_name: $r, started_at: null, completed_at: null}' >>"$dir/jobs-$id"
    done
    echo "$attempt" >"$dir/attempt-$id"
}

# add <id> <created hours ago> [key=value...] [-- <suites arguments>]: one
# floor run as the API lists it, by default a completed dispatch titled for
# the commit, recorded on it (head_sha), with every suite passed.
# into=<file> writes the listing record there, not into the listing;
# statuses=<a,b,c> is what successive reads of the run's status return;
# head=<sha> records the run on another commit.
add() {
    local id=$1 created=$2; shift 2
    local event=workflow_dispatch title="macOS floor on $SHA" statuses=completed into="$CASE/runs" kv
    local head=$SHA
    while [ $# -gt 0 ]; do
        kv=$1; shift
        case "$kv" in
            event=*) event=${kv#event=} ;;
            title=*) title=${kv#title=} ;;
            statuses=*) statuses=${kv#statuses=} ;;
            into=*) into=${kv#into=} ;;
            head=*) head=${kv#head=} ;;
            --) break ;;
        esac
    done
    jq -n -c --argjson id "$id" --arg status "${statuses%%,*}" --arg event "$event" \
        --arg title "$title" --arg created "$(iso "$created")" --arg head "$head" \
        '{id: $id, status: $status, event: $event, display_title: $title, created_at: $created,
          head_sha: $head, html_url: "https://github.com/owner/repo/actions/runs/\($id)"}' >>"$into"
    tr ',' '\n' <<<"$statuses" >"$CASE/status-$id"
    if [ $# -gt 0 ]; then
        suites "$CASE" "$id" "$@"
    else
        suites "$CASE" "$id" plan=passed scope=passed
    fi
}

# after_rerun <id> <suites arguments>: what the run reads once a re-run of its
# failed jobs was asked for: attempt 2, queued, then running, then completed.
after_rerun() {
    local id=$1; shift
    mkdir "$CASE/after-rerun-$id" || exit 1
    suites "$CASE/after-rerun-$id" "$id" attempt=2 "$@"
    printf 'queued\nin_progress\ncompleted\n' >"$CASE/after-rerun-$id/status-$id"
}

RC=0
OUT=""
run() { # run [VAR=value...]: the check over $CASE, in $CLONE
    RC=0
    OUT=$(cd "$CLONE" && env PATH="$T/bin:$PATH" STUB_DIR="$CASE" GITHUB_REPOSITORY=owner/repo \
        RELEASE_FLOOR_POLL_SECONDS=0 RELEASE_DRY_RUN=0 \
        "$@" bash "$SCRIPT" 2>&1) || RC=$?
}
has() { grep -qF -- "$1" <<<"$OUT"; }
did() { [ -f "$CASE/$1" ]; }
none() { # none <file...>: none of the writes happened
    local f
    for f in "$@"; do [ -f "$CASE/$f" ] && return 1; done
    return 0
}
posted() { grep -q -- "-X POST" "$CASE/calls" 2>/dev/null; }
count() { # count <file>: its lines, 0 when it is missing
    if [ -f "$CASE/$1" ]; then grep -c . "$CASE/$1"; else echo 0; fi
}
last_line() { tail -n 1 <<<"$OUT"; }
STOP_LINE="An incomplete floor stops the release; re-run the run's failed jobs on GitHub, then run the check again."
reran_once() { # reran_once <id>: one re-run was asked for, of that run
    [ "$(count reran)" = 1 ] && [ "$(cat "$CASE/reran")" = "$1" ] \
        && [ "$(grep -c -- "-X POST repos/owner/repo/actions/runs/$1/rerun-failed-jobs" "$CASE/calls")" = 1 ]
}

# --- A run on record, or one dispatch ----------------------------------------

fresh
add 7 3
run
if [ "$RC" -eq 0 ] && ! posted && none dispatched reran && has "Release commit: $SHA" \
    && has "The macOS floor is green on $SHA"; then
    pass "a green run on record for the commit exits 0 and starts nothing"
else
    fail "green on record (rc=$RC): $OUT"
fi

fresh
add 7 0 into="$CASE/on-dispatch" statuses=queued,in_progress,completed
echo 2 >"$CASE/list-lag"
run
if [ "$RC" -eq 0 ] && [ "$(count dispatched)" = 1 ] && none reran \
    && grep -qF -- "-f ref=main -f inputs[ref]=$SHA" "$CASE/dispatched" \
    && has "Waiting for floor run 7" && has "The macOS floor is green on $SHA" \
    && [ "$(grep -c "macos-floor.yml/runs" "$CASE/calls")" -ge 4 ]; then
    pass "no run for the commit starts exactly one, with ref=<full sha>, waits for it and exits 0 once it is green"
else
    fail "dispatch and wait (rc=$RC, calls: $(cat "$CASE/calls")): $OUT"
fi

# listings <commit|all>: how many times the check listed the commit's runs, or
# the workflow's whole history.
listings() {
    if [ "$1" = commit ]; then
        grep "macos-floor.yml/runs" "$CASE/calls" | grep -c -- "-f head_sha=$SHA"
    else
        grep "macos-floor.yml/runs" "$CASE/calls" | grep -vc -- "-f head_sha="
    fi
}
if [ "$(listings all)" = 1 ] && [ "$(listings commit)" -ge 4 ]; then
    pass "  ... listing the commit's runs while it waits, and the workflow's whole history once, before the dispatch"
else
    fail "  ... the check lists the workflow's whole history each time ($(listings all) of $(grep -c "macos-floor.yml/runs" "$CASE/calls") listings)"
fi

fresh
add 7 3
add 6 9 head="$OTHER_SHA" title="macOS floor on $OTHER_SHA"
run
if [ "$RC" -eq 0 ] && [ "$(listings all)" = 0 ] && [ "$(listings commit)" = 1 ]; then
    pass "a run on record is found in one listing of the commit's runs"
else
    fail "one listing for a run on record (rc=$RC, whole history $(listings all), commit $(listings commit)): $OUT"
fi

fresh
add 7 3
: >"$CASE/filter-misses"
run
if [ "$RC" -eq 0 ] && none dispatched && [ "$(listings all)" = 1 ] && has "runs/7"; then
    pass "a run the commit's listing leaves out is found in the whole history, and nothing is dispatched"
else
    fail "run the filter missed (rc=$RC, whole history $(listings all)): $OUT"
fi

fresh
add 7 9 -- plan=failed scope=passed
add 8 3
run
if [ "$RC" -eq 0 ] && none dispatched reran && has "runs/8" && ! has "runs/7"; then
    pass "with two runs for the commit the newest is read: an older red run behind a green one passes"
else
    fail "newest of two, green (rc=$RC): $OUT"
fi

fresh
add 8 3 -- plan=failed scope=passed
add 7 9
run
if [ "$RC" -eq 1 ] && none dispatched reran && has "Suites that failed: plan"; then
    pass "with two runs for the commit the newest is read: an older green run doesn't pass a newer red one, and nothing is dispatched"
else
    fail "newest of two, red (rc=$RC): $OUT"
fi

fresh
add 7 3 statuses=in_progress,in_progress,completed
run
if [ "$RC" -eq 0 ] && none dispatched reran && has "Waiting for floor run 7"; then
    pass "a run for the commit that is still running is waited for, not dispatched again"
else
    fail "unfinished run (rc=$RC): $OUT"
fi

# --- Only a dispatched run titled for the full sha counts --------------------

fresh
add 5 3 title="macOS floor on main"
add 7 0 into="$CASE/on-dispatch"
run
if [ "$RC" -eq 0 ] && [ "$(count dispatched)" = 1 ] && has "runs/7"; then
    pass "a green run titled \"macOS floor on main\" doesn't count: the check still dispatches"
else
    fail "titled for main (rc=$RC): $OUT"
fi

fresh
add 5 3 title="macOS floor on $OTHER_SHA"
add 7 0 into="$CASE/on-dispatch"
run
if [ "$RC" -eq 0 ] && [ "$(count dispatched)" = 1 ] && has "runs/7"; then
    pass "a green run titled for another sha doesn't count: the check still dispatches"
else
    fail "titled for another sha (rc=$RC): $OUT"
fi

fresh
add 5 3 title="macOS floor on $SHORT"
add 7 0 into="$CASE/on-dispatch"
run
if [ "$RC" -eq 0 ] && [ "$(count dispatched)" = 1 ]; then
    pass "a green run titled for the sha's first 12 characters doesn't count: the title carries the full sha"
else
    fail "titled for a short sha (rc=$RC): $OUT"
fi

fresh
add 5 3 event=schedule title="macOS floor on main"
add 7 0 into="$CASE/on-dispatch"
run
if [ "$RC" -eq 0 ] && none dispatched reran && ! posted && has "runs/5" \
    && has "The macOS floor is green on $SHA"; then
    pass "a green scheduled run recorded on the commit counts, whatever its title: nothing is dispatched"
else
    fail "scheduled run (rc=$RC): $OUT"
fi

fresh
add 5 3 event=schedule head="$OTHER_SHA"
add 7 0 into="$CASE/on-dispatch"
run
if [ "$RC" -eq 0 ] && [ "$(count dispatched)" = 1 ] && has "runs/7"; then
    pass "a scheduled run recorded on another commit doesn't count: the check still dispatches"
else
    fail "scheduled run on another commit (rc=$RC): $OUT"
fi

fresh
add 5 3 head="$OTHER_SHA"
add 7 0 into="$CASE/on-dispatch"
run
if [ "$RC" -eq 0 ] && [ "$(count dispatched)" = 1 ] && has "runs/7"; then
    pass "a dispatch titled for the commit but recorded on another commit doesn't count: its results never reached the commit"
else
    fail "titled for the commit, recorded elsewhere (rc=$RC): $OUT"
fi

# A newer result on the commit replaces the green run's: the floor job's
# newest check run on the commit failed after the run being read passed.
fresh
add 7 3
jq -n -c --arg at "$(iso 1)" '{name: "macOS floor: plan", status: "completed", conclusion: "failure",
    started_at: $at, completed_at: $at, app: {slug: "github-actions"}}' >"$CASE/commit-checks"
run
if [ "$RC" -eq 1 ] && none dispatched reran && has "failed: macOS floor: plan (failure)" \
    && has "pass: macOS floor: scope" && has "not: a later result on the commit replaced them" \
    && ! has "The macOS floor is green"; then
    pass "a green run whose floor job has a newer red result on the commit exits 1, naming the job"
else
    fail "newer red result on the commit (rc=$RC): $OUT"
fi

# The same through a whole run: a dispatch with no ref input is titled for
# main and tests the commit it records on, and is never the run read here.
fresh
add 7 3
add 8 1 title="macOS floor on main" -- plan=passed scope=failed
run
if [ "$RC" -eq 1 ] && none dispatched reran && has "runs/7: verdict green" \
    && has "failed: macOS floor: scope (failure)" && ! has "The macOS floor is green"; then
    pass "a green run beside a newer run titled for main whose suite failed on the commit exits 1, naming the job"
else
    fail "newer red run titled for main (rc=$RC): $OUT"
fi

# --- A matrix job's unexpanded name, left by an attempt that ended early ---
# When attempt 1 ends before a matrix is expanded, GitHub lists the matrix once
# under its unexpanded name, and a re-run doesn't replace that name. The rule for
# when it counts is the verdict script's, and these cases run the real one.

RAW_FLOOR='macOS floor: ${{ matrix.suite }}'
RAW_SLICES='macOS floor: coordinate (${{ matrix.slice }}/4)'
JOB_N=0
job() { # job <run id> <attempt> <conclusion> <name>...: jobs as the API lists
    # them, with ids and times; only a job that passed or failed got a runner
    local id=$1 attempt=$2 concl=$3 runner="" n; shift 3
    case "$concl" in success|failure) runner="GitHub Actions 2" ;; esac
    for n in "$@"; do
        JOB_N=$((JOB_N + 1))
        jq -n -c --argjson id "$JOB_N" --arg n "$n" --arg c "$concl" --arg r "$runner" \
            --argjson a "$attempt" --argjson now "$NOW" '
            {id: $id, name: $n, conclusion: $c, runner_name: $r, run_attempt: $a,
             started_at: ($now + $a * 600 | todate), completed_at: ($now + $a * 600 + 300 | todate)}' \
            >>"$CASE/jobs-$id"
    done
}
bare() { # bare <id> <created hours ago> <attempt> [add's key=value...]: a run
    # with no job yet
    local id=$1 created=$2 attempt=$3; shift 3
    add "$id" "$created" "$@"
    : >"$CASE/jobs-$id"
    echo "$attempt" >"$CASE/attempt-$id"
}
S1="macOS floor: coordinate (1/4)" S2="macOS floor: coordinate (2/4)"
S3="macOS floor: coordinate (3/4)" S4="macOS floor: coordinate (4/4)"

for left in floor slices both; do
    fresh; bare 7 3 2
    job 7 1 failure suites
    [ "$left" = slices ] || job 7 1 skipped "$RAW_FLOOR"
    [ "$left" = floor ] || job 7 1 skipped "$RAW_SLICES"
    job 7 1 skipped "macOS floor (folded)"
    job 7 2 success suites "macOS floor: plan" "$S1" "$S2" "$S3" "$S4" "macOS floor (folded)"
    run
    if [ "$RC" -eq 0 ] && none dispatched reran && has "verdict green, attempt 2" \
        && has "The macOS floor is green on $SHA"; then
        pass "a green re-run is accepted, though attempt 1 ended before its matrix jobs were expanded: $left"
    else
        fail "leftover of attempt 1, $left (rc=$RC): $OUT"
    fi
done

# The check's own re-run: attempt 1 expanded nothing, and attempt 2 passed.
fresh; bare 7 3 1
job 7 1 failure suites
job 7 1 skipped "$RAW_FLOOR" "$RAW_SLICES"
after_rerun 7 plan=passed
cp "$CASE/jobs-7" "$CASE/attempt-1-jobs"
job 7 2 success suites "macOS floor: plan" "$S1" "$S2" "$S3" "$S4"
mv "$CASE/jobs-7" "$CASE/after-rerun-7/jobs-7"
mv "$CASE/attempt-1-jobs" "$CASE/jobs-7"
run
if [ "$RC" -eq 0 ] && [ "$(count reran)" = 1 ] && has "The macOS floor is green on $SHA"; then
    pass "a run that expanded nothing gets the one re-run, and passes when that did"
else
    fail "expanded nothing, then re-run (rc=$RC): $OUT"
fi

for left in floor slices both; do
    fresh; bare 7 3 2
    for a in 1 2; do
        job 7 "$a" success suites
        [ "$left" = slices ] || job 7 "$a" cancelled "$RAW_FLOOR"
        [ "$left" = floor ] || job 7 "$a" cancelled "$RAW_SLICES"
        [ "$left" = slices ] && job 7 "$a" success "macOS floor: plan"
        [ "$left" = floor ] && job 7 "$a" success "$S1" "$S2" "$S3" "$S4"
    done
    run
    if [ "$RC" -eq 1 ] && has "verdict none, attempt 2" && ! has "The macOS floor is green"; then
        pass "matrix jobs never expanded in any attempt stop the release: $left"
    else
        fail "never expanded, $left (rc=$RC): $OUT"
    fi
done

fresh; bare 7 3 3
job 7 1 failure suites
job 7 1 skipped "$RAW_FLOOR" "$RAW_SLICES"
for a in 2 3; do
    job 7 "$a" success suites "$S1" "$S2" "$S3" "$S4"
    job 7 "$a" failure "macOS floor: plan"
done
run
if [ "$RC" -eq 1 ] && has "Suites that failed: plan" && ! has "The macOS floor is green"; then
    pass "a suite that failed in both attempts that ran it stops the release, leftovers or not"
else
    fail "failed twice beside leftovers (rc=$RC): $OUT"
fi

for left in floor slices; do
    fresh; bare 7 3 2
    job 7 1 success suites "macOS floor: plan" "$S1" "$S2" "$S3" "$S4"
    job 7 2 success suites
    if [ "$left" = floor ]; then
        job 7 2 cancelled "$RAW_FLOOR"; job 7 2 success "$S1" "$S2" "$S3" "$S4"
    else
        job 7 2 cancelled "$RAW_SLICES"; job 7 2 success "macOS floor: plan"
    fi
    run
    if [ "$RC" -eq 1 ] && has "verdict none, attempt 2" && ! has "The macOS floor is green"; then
        pass "results of attempt 1 don't pass a release whose attempt 2 ended before expanding: $left"
    else
        fail "passed, then not expanded, $left (rc=$RC): $OUT"
    fi
done

# A newer run on the commit that this check never reads: a suite that failed
# there stops the release, whether or not that run also left an unexpanded name.
# A run whose suites job failed set up nothing, and its folded job, skipped
# under its own name, stops the release too. An unexpanded name by itself tested
# nothing, so it replaces no result.
for newer in failure unset folded; do
    fresh; bare 7 3 2
    job 7 1 failure suites
    job 7 1 skipped "$RAW_FLOOR" "$RAW_SLICES" "macOS floor (folded)"
    job 7 2 success suites "macOS floor: plan" "$S1" "$S2" "$S3" "$S4" "macOS floor (folded)"
    bare 8 1 1 title="macOS floor on main"
    if [ "$newer" = failure ]; then
        job 8 1 success suites; job 8 1 failure "macOS floor: plan"; job 8 1 cancelled "$RAW_SLICES"
        run
        if [ "$RC" -eq 1 ] && has "failed: macOS floor: plan (failure)" && ! has "The macOS floor is green"; then
            pass "a suite that failed in a newer run titled for main stops the release, though that run left an unexpanded name too"
        else
            fail "newer failure beside a leftover (rc=$RC): $OUT"
        fi
    elif [ "$newer" = unset ]; then
        job 8 1 failure suites; job 8 1 skipped "$RAW_FLOOR" "$RAW_SLICES" "macOS floor (folded)"
        run
        if [ "$RC" -eq 1 ] && has "failed: macOS floor (folded) (skipped)" && ! has "The macOS floor is green"; then
            pass "a newer run that set up none of its jobs still stops the release, by its skipped folded job"
        else
            fail "newer run that set up nothing (rc=$RC): $OUT"
        fi
    else
        job 8 1 success suites "macOS floor (folded)"; job 8 1 cancelled "$RAW_FLOOR" "$RAW_SLICES"
        run
        if [ "$RC" -eq 0 ] && has "The macOS floor is green on $SHA"; then
            pass "a newer run's unexpanded names tested nothing and replace no result"
        else
            fail "newer run whose matrices were never expanded (rc=$RC): $OUT"
        fi
    fi
done

# The names come from the verdict script's --jobs: a check that can't read them,
# or reads none, has confirmed nothing. The check runs in a tree of its own
# beside a stand-in verdict script that says green.
mkdir -p "$T/tree/scripts" "$T/tree/skills/release/scripts" || exit 1
cp "$SCRIPT" "$T/tree/scripts/release-floor-check.sh" || exit 1
cp "$SCRIPT_DIR/signoff-read.sh" "$T/tree/scripts/" || exit 1
cp "$REPO_ROOT/skills/release/scripts/required-checks.sh" "$T/tree/skills/release/scripts/" || exit 1
cat >"$T/tree/scripts/macos-floor-verdict.sh" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = --jobs ]; then exit "$(cat "$STUB_DIR/jobs-mode-rc")"; fi
printf 'verdict=green\nfailed=\nnot_run=\nattempt=1\n'
EOF
REAL_SCRIPT=$SCRIPT
SCRIPT="$T/tree/scripts/release-floor-check.sh"
fresh; add 7 3; echo 2 >"$CASE/jobs-mode-rc"
run
if [ "$RC" -eq 1 ] && has "could not list the jobs of floor run 7" && ! has "The macOS floor is green"; then
    pass "a green verdict whose floor jobs can't be listed stops the release"
else
    fail "--jobs failed (rc=$RC): $OUT"
fi
fresh; add 7 3; echo 0 >"$CASE/jobs-mode-rc"
run
if [ "$RC" -eq 1 ] && has "floor run 7 has no floor jobs to confirm" && ! has "The macOS floor is green"; then
    pass "a green verdict with no floor job listed stops the release"
else
    fail "--jobs printed nothing (rc=$RC): $OUT"
fi
SCRIPT=$REAL_SCRIPT

fresh
add 7 3
: >"$CASE/fail-checks"
run
if [ "$RC" -eq 1 ] && has "could not read the floor's results on $SHA" \
    && ! has "The macOS floor is green"; then
    pass "a failed read of the commit's results after a green verdict exits 1, never green"
else
    fail "failed results read (rc=$RC): $OUT"
fi

# --- A failed suite stops the release -----------------------------------------

for shape in "attempt=1 plan=failed scope=passed" "attempt=1 plan=failed scope=lost review=failed" \
    "attempt=2 plan=failed scope=passed" "attempt=3 plan=failed scope=lost"; do
    ok=1
    detail=""
    fresh
    # shellcheck disable=SC2086
    add 7 3 -- $shape
    run
    if [ "$RC" -ne 1 ] || posted || ! none reran dispatched || ! has "Suites that failed: plan"; then
        ok=""
        detail="$detail [rc=$RC: $OUT]"
    fi
    case "$shape" in
        *review=failed*) has "Suites that failed: plan review" || { ok=""; detail="$detail [review not named]"; } ;;
    esac
    case "$shape" in
        *scope=lost*) has "Suites not run: scope" || { ok=""; detail="$detail [not run not listed]"; } ;;
    esac
    if [ -n "$ok" ]; then
        pass "a failed suite exits 1, names each failed suite and gets no re-run ($shape)"
    else
        fail "failed suite ($shape):$detail"
    fi
done

# --- Lost jobs: one re-run, then a person ------------------------------------

fresh
add 7 3 -- plan=passed scope=lost review=lost
after_rerun 7 plan=passed scope=passed review=passed
run
if [ "$RC" -eq 0 ] && reran_once 7 && none dispatched \
    && has "Asked for a re-run of the failed jobs of floor run 7; not run: review scope" \
    && has "verdict green, attempt 2"; then
    pass "lost jobs on the first attempt get one rerun-failed-jobs call, and a green second read exits 0"
else
    fail "re-run then green (rc=$RC, reran: $(cat "$CASE/reran" 2>/dev/null)): $OUT"
fi

# The run still reads completed, on attempt 1, right after the re-run is
# asked for; the check must not take that for the re-run's result.
fresh
add 7 3 -- plan=passed scope=lost
after_rerun 7 plan=passed scope=passed
printf 'completed 1\ncompleted 1\nqueued 2\ncompleted 2\n' >"$CASE/after-rerun-7/status-7"
echo 1 >"$CASE/after-rerun-7/attempt-7"
run
if [ "$RC" -eq 0 ] && reran_once 7 && has "verdict green, attempt 2" \
    && [ "$(grep -c "verdict " <<<"$OUT")" = 2 ]; then
    pass "after asking for the re-run the check waits for the next attempt: a run still reading completed on attempt 1 is not read again"
else
    fail "re-run, lagging status (rc=$RC, calls: $(cat "$CASE/calls")): $OUT"
fi

fresh
add 7 3 -- plan=passed scope=lost review=lost
after_rerun 7 plan=passed scope=lost review=passed
run
if [ "$RC" -eq 1 ] && reran_once 7 && none dispatched && [ "$(last_line)" = "$STOP_LINE" ] \
    && has "these never ran, on attempt 2: scope" && ! has "confirm:"; then
    pass "a run still incomplete after its one re-run exits 1, lists the suites not run, and offers no confirmation"
else
    fail "still incomplete (rc=$RC, last: $(last_line)): $OUT"
fi
# The same run, read again with the variable an earlier version honoured.
run RELEASE_CONFIRMED_FLOOR="$SHORT"
if [ "$RC" -eq 1 ] && reran_once 7 && none dispatched && [ "$(last_line)" = "$STOP_LINE" ]; then
    pass "run again with RELEASE_CONFIRMED_FLOOR set to the commit, an incomplete floor still exits 1 and asks for no further re-run"
else
    fail "variable set (rc=$RC, reran: $(cat "$CASE/reran" 2>/dev/null)): $OUT"
fi

for attempt in 2 3; do
    fresh
    add 7 3 -- attempt=$attempt plan=passed scope=lost
    run
    if [ "$RC" -eq 1 ] && [ "$(last_line)" = "$STOP_LINE" ] && ! posted && none reran dispatched; then
        pass "a run already on attempt $attempt with suites not run and none failed gets no re-run and exits 1"
    else
        fail "attempt $attempt, not run (rc=$RC, last: $(last_line)): $OUT"
    fi
done

fresh
add 7 3 -- plan=passed scope=lost
after_rerun 7 plan=passed scope=failed
run
if [ "$RC" -eq 1 ] && reran_once 7 && has "Suites that failed: scope"; then
    pass "a suite that fails on the re-run exits 1"
else
    fail "failed on the re-run (rc=$RC): $OUT"
fi

# --- No suite ran, and calls that fail ---------------------------------------

fresh
add 7 3 -- listed=no
run
if [ "$RC" -eq 1 ] && ! posted && none reran dispatched && has "could not be listed"; then
    pass "a run whose suites could not be listed exits 1 with no re-run"
else
    fail "suites not listed (rc=$RC): $OUT"
fi

fresh
add 7 3
: >"$CASE/fail-list"
run
if [ "$RC" -eq 1 ] && ! posted && has "could not list the macos-floor.yml runs"; then
    pass "a refused run listing exits 1"
else
    fail "refused listing (rc=$RC): $OUT"
fi

# An answer that isn't a list of runs on every page is a listing that wasn't
# read, never a commit with no run: nothing is dispatched on it. The commit's
# listing is good and empty where the whole history is the odd one.
for which in commit all; do
    for answer in '' '{}' '{"workflow_runs": null}' '{"workflow_runs": []} {"message": "stub"}'; do
        fresh
        add 7 0 into="$CASE/on-dispatch"
        printf '%s' "$answer" >"$CASE/odd-$which"
        # On the stub clock, so a check that dispatches on it ends at the cap.
        echo 600 >"$CASE/clock-step"
        run RELEASE_FLOOR_MAX_WAIT_SECONDS=3600
        if [ "$RC" -eq 1 ] && ! posted && has "the answer isn't a list of runs"; then
            pass "a listing ($which) answered with [$answer] exits 1 and dispatches nothing"
        else
            fail "odd listing, $which, [$answer] (rc=$RC): $OUT"
        fi
    done
done

fresh
add 7 3 statuses=in_progress,completed
: >"$CASE/fail-run"
run
if [ "$RC" -eq 1 ] && ! posted && has "could not read floor run 7"; then
    pass "a refused read of the run exits 1"
else
    fail "refused run read (rc=$RC): $OUT"
fi

fresh
add 7 3
: >"$CASE/fail-jobs"
run
if [ "$RC" -eq 1 ] && ! posted && has "macos-floor-verdict: could not list the jobs" \
    && has "could not read the verdict of floor run 7"; then
    pass "the verdict script's exit 2 exits 1"
else
    fail "verdict exit 2 (rc=$RC): $OUT"
fi

# Any jobs listing can answer 502 now and then: two 502s and then an answer
# is a read; a 502 on every try refuses.
fresh
add 7 3
echo 2 >"$CASE/jobs-502"
run
if [ "$RC" -eq 0 ] && ! posted && has "The macOS floor is green on $SHA"; then
    pass "a jobs read that answers 502 twice and then answers is read"
else
    fail "jobs 502 twice (rc=$RC): $OUT"
fi

fresh
add 7 3
echo 99 >"$CASE/jobs-502"
run
if [ "$RC" -eq 1 ] && ! posted && has "could not read the verdict of floor run 7" \
    && [ "$(grep -c 'actions/runs/7/jobs' "$CASE/calls")" = 4 ]; then
    pass "a jobs read that answers 502 on every try exits 1 after three retries"
else
    fail "jobs 502 always (rc=$RC, jobs reads: $(grep -c 'actions/runs/7/jobs' "$CASE/calls")): $OUT"
fi

fresh
add 7 0 into="$CASE/on-dispatch"
: >"$CASE/fail-dispatch"
run
if [ "$RC" -eq 1 ] && none dispatched && has "could not dispatch macos-floor.yml"; then
    pass "a refused dispatch exits 1"
else
    fail "refused dispatch (rc=$RC): $OUT"
fi

fresh
add 7 3 -- plan=passed scope=lost
: >"$CASE/fail-rerun"
run
if [ "$RC" -eq 1 ] && none reran && has "was refused"; then
    pass "a refused rerun-failed-jobs call exits 1"
else
    fail "refused re-run (rc=$RC): $OUT"
fi

fresh
add 7 0 into="$CASE/on-dispatch"
{
    g clone -q "$T/origin.git" "$T/orphan" && g -C "$T/orphan" remote set-url origin "$T/no-such-origin.git"
} >>"$T/setup.log" 2>&1 || exit 1
CLONE="$T/orphan"
run
CLONE="$T/clone"
if [ "$RC" -eq 1 ] && none dispatched && ! posted && has "could not fetch origin/main"; then
    pass "with no run on record, a failed git fetch exits 1 before any dispatch: a stale origin/main is never read"
else
    fail "failed fetch (rc=$RC): $OUT"
fi

fresh
add 7 3
run GITHUB_REPOSITORY=
if [ "$RC" -eq 0 ] && grep -q "^repo view --json nameWithOwner" "$CASE/calls" \
    && grep -q "repos/owner/repo/actions/workflows/macos-floor.yml/runs" "$CASE/calls"; then
    pass "without GITHUB_REPOSITORY the repository is gh repo view's"
else
    fail "repo view (rc=$RC): $OUT"
fi

fresh
add 7 3
: >"$CASE/fail-repo"
run GITHUB_REPOSITORY=
if [ "$RC" -eq 1 ] && has "could not read the repository's name"; then
    pass "a refused gh repo view exits 1"
else
    fail "refused repo view (rc=$RC): $OUT"
fi

fresh
run RELEASE_DRY_RUN=yes
if [ "$RC" -eq 2 ] && [ ! -f "$CASE/calls" ]; then
    pass "a RELEASE_DRY_RUN that isn't 0 or 1 exits 2 before any call"
else
    fail "bad RELEASE_DRY_RUN (rc=$RC): $OUT"
fi

# --- A dry run starts nothing ------------------------------------------------

fresh
add 7 3
run RELEASE_DRY_RUN=1
if [ "$RC" -eq 0 ] && ! posted && has "Release commit: $SHA" \
    && has "https://github.com/owner/repo/actions/runs/7: verdict green"; then
    pass "RELEASE_DRY_RUN=1 prints the commit and the run it found with its verdict, exits 0 and records no POST"
else
    fail "dry run, green (rc=$RC): $OUT"
fi

fresh
add 7 0 into="$CASE/on-dispatch"
run RELEASE_DRY_RUN=1
if [ "$RC" -eq 0 ] && ! posted && none dispatched && has "Release commit: $SHA" \
    && has "found no floor run recorded on $SHA; would dispatch one."; then
    pass "RELEASE_DRY_RUN=1 with no run for the commit says it found none and dispatches nothing"
else
    fail "dry run, none (rc=$RC): $OUT"
fi

fresh
add 7 3 -- plan=passed scope=lost
after_rerun 7 plan=passed scope=passed
run RELEASE_DRY_RUN=1
if [ "$RC" -eq 0 ] && ! posted && none reran && has "verdict none, attempt 1" && has "not run: scope"; then
    pass "RELEASE_DRY_RUN=1 on a run with lost jobs prints its verdict and asks for no re-run"
else
    fail "dry run, lost (rc=$RC): $OUT"
fi

fresh
add 7 3 -- plan=failed scope=passed
run RELEASE_DRY_RUN=1
if [ "$RC" -eq 0 ] && ! posted && has "verdict red" && has "failed: plan"; then
    pass "RELEASE_DRY_RUN=1 on a red run prints its verdict and exits 0"
else
    fail "dry run, red (rc=$RC): $OUT"
fi

fresh
add 7 3 statuses=in_progress
run RELEASE_DRY_RUN=1
if [ "$RC" -eq 0 ] && ! posted && has "runs/7, in_progress" && ! grep -q "/actions/runs/7" "$CASE/calls"; then
    pass "RELEASE_DRY_RUN=1 on an unfinished run prints its status and doesn't wait"
else
    fail "dry run, unfinished (rc=$RC): $OUT"
fi

# --- One floor at a time -----------------------------------------------------

calls_line() { # calls_line <first|last> <fixed string>: its line number in calls
    if [ "$1" = first ]; then
        grep -n -F -- "$2" "$CASE/calls" | head -n 1 | cut -d: -f1
    else
        grep -n -F -- "$2" "$CASE/calls" | tail -n 1 | cut -d: -f1
    fi
}

fresh
add 6 1 title="macOS floor on $OTHER_SHA" statuses=in_progress,in_progress,completed
add 7 0 into="$CASE/on-dispatch"
run
last_other=$(calls_line last "actions/runs/6")
dispatch_at=$(calls_line first "/dispatches")
if [ "$RC" -eq 0 ] && [ "$(count dispatched)" = 1 ] && has "is still in_progress; waiting for it to finish" \
    && [ -n "$last_other" ] && [ -n "$dispatch_at" ] && [ "$last_other" -lt "$dispatch_at" ] \
    && has "The macOS floor is green on $SHA"; then
    pass "an unfinished floor run it dispatched for another commit is waited for before it dispatches for this one"
else
    fail "second floor (rc=$RC, calls: $(cat "$CASE/calls")): $OUT"
fi

fresh
add 5 1 title="macOS floor on main" statuses=in_progress
add 7 0 into="$CASE/on-dispatch"
run
if [ "$RC" -eq 0 ] && [ "$(count dispatched)" = 1 ] && ! grep -q "actions/runs/5" "$CASE/calls"; then
    pass "an unfinished run titled \"macOS floor on main\" is not one of its own and doesn't hold the dispatch"
else
    fail "watchdog's run (rc=$RC): $OUT"
fi

fresh
add 6 1 title="macOS floor on $OTHER_SHA" statuses=in_progress
run RELEASE_DRY_RUN=1
if [ "$RC" -eq 0 ] && ! posted && has "runs/6" && has "would wait for that run, then dispatch one"; then
    pass "RELEASE_DRY_RUN=1 with an unfinished floor run for another commit says it would wait for it first"
else
    fail "dry run, other floor (rc=$RC): $OUT"
fi

# --- The cap on the wait -----------------------------------------------------

# Each case below moves the stub clock on 10 minutes at every read, and caps
# the wait at an hour.
CAP=RELEASE_FLOOR_MAX_WAIT_SECONDS=3600

fresh
run RELEASE_FLOOR_MAX_WAIT_SECONDS=5h
if [ "$RC" -eq 2 ] && [ ! -s "$CASE/calls" ] \
    && has "RELEASE_FLOOR_MAX_WAIT_SECONDS is not a number: 5h"; then
    pass "a RELEASE_FLOOR_MAX_WAIT_SECONDS that isn't a number exits 2 before any call"
else
    fail "non-number cap (rc=$RC): $OUT"
fi

# A dispatched run still queued at the cap; then the same stub state, run
# again, once the run has finished.
fresh
add 7 0 into="$CASE/on-dispatch" statuses=queued
echo 600 >"$CASE/clock-step"
run "$CAP"
if [ "$RC" -eq 1 ] && [ "$(count dispatched)" = 1 ] \
    && has "Waiting for floor run 7 (https://github.com/owner/repo/actions/runs/7): queued, attempt 1" \
    && [ "$(grep -c "^Still waiting for floor run 7 (https://github.com/owner/repo/actions/runs/7): queued, attempt 1; waited .h..m of the 1h00m cap$" <<<"$OUT")" -ge 2 ] \
    && has "release-floor-check: floor run 7 (https://github.com/owner/repo/actions/runs/7) is still queued on attempt 1 after waiting 1h00m, the cap set by RELEASE_FLOOR_MAX_WAIT_SECONDS (3600 seconds)." \
    && has "To go on, run the check again: it finds this run and waits for it again, without dispatching another." \
    && has "Or raise the cap, for example RELEASE_FLOOR_MAX_WAIT_SECONDS=7200, and run the check again." \
    && ! has "The macOS floor is"; then
    pass "a run still queued at the cap exits 1, naming the run, its status, the time waited and how to go on, with a status line every 10 minutes"
else
    fail "queued at the cap (rc=$RC): $OUT"
fi
printf 'in_progress\ncompleted\n' >"$CASE/status-7"
run "$CAP"
if [ "$RC" -eq 0 ] && [ "$(count dispatched)" = 1 ] \
    && has "Found floor run https://github.com/owner/repo/actions/runs/7 for the commit; not dispatching." \
    && has "The macOS floor is green on $SHA"; then
    pass "after the cap, the check run again finds the run it dispatched, dispatches nothing and reads it"
else
    fail "run again after the cap (rc=$RC, dispatched: $(count dispatched)): $OUT"
fi

fresh
add 7 3 statuses=queued,in_progress,completed
echo 600 >"$CASE/clock-step"
run "$CAP"
if [ "$RC" -eq 0 ] && none dispatched reran && has "Still waiting for floor run 7" \
    && has "The macOS floor is green on $SHA" && ! has "the cap set by"; then
    pass "a run that completes before the cap is read as before and exits 0"
else
    fail "completes before the cap (rc=$RC): $OUT"
fi

# Each wait has its own budget: 40 minutes for the first attempt and 40 for
# the re-run's are past a 50-minute cap together, not one at a time.
fresh
add 7 3 statuses=queued,queued,queued,in_progress,completed -- plan=passed scope=lost
after_rerun 7 plan=passed scope=passed
printf 'queued 2\nqueued 2\nqueued 2\nin_progress 2\ncompleted 2\n' >"$CASE/after-rerun-7/status-7"
echo 600 >"$CASE/clock-step"
run RELEASE_FLOOR_MAX_WAIT_SECONDS=3000
if [ "$RC" -eq 0 ] && reran_once 7 && has "verdict green, attempt 2" && ! has "the cap set by"; then
    pass "the wait after the re-run of failed jobs has its own cap, not what is left of the first wait's"
else
    fail "re-run wait budget (rc=$RC): $OUT"
fi

fresh
add 7 0 into="$CASE/on-dispatch" statuses=completed
echo 1000 >"$CASE/list-lag"
echo 600 >"$CASE/clock-step"
run "$CAP"
if [ "$RC" -eq 1 ] && [ "$(count dispatched)" = 1 ] \
    && has "release-floor-check: no floor run titled \"macOS floor on $SHA\" on $SHA is listed 1h00m after the dispatch, the cap set by RELEASE_FLOOR_MAX_WAIT_SECONDS (3600 seconds)." \
    && has "dispatches again only when none is"; then
    pass "a dispatched run GitHub never lists fails at the cap, counted from the dispatch"
else
    fail "never listed (rc=$RC): $OUT"
fi

# The same, but the run is there and only the commit's listing leaves it out:
# the last look before giving up is at the whole history.
fresh
add 7 0 into="$CASE/on-dispatch" statuses=completed
: >"$CASE/filter-misses"
echo 600 >"$CASE/clock-step"
run "$CAP"
if [ "$RC" -eq 0 ] && [ "$(count dispatched)" = 1 ] && [ "$(listings all)" = 2 ] && has "The macOS floor is green on $SHA"; then
    pass "a dispatched run the commit's listing leaves out is found at the cap, in the whole history"
else
    fail "dispatched run the filter missed (rc=$RC, whole history $(listings all)): $OUT"
fi

# A cap with a leading zero is read in base 10, not as octal.
fresh
add 7 3 statuses=queued
echo 600 >"$CASE/clock-step"
run RELEASE_FLOOR_MAX_WAIT_SECONDS=0900
if [ "$RC" -eq 1 ] \
    && has "is still queued on attempt 1 after waiting 0h20m, the cap set by RELEASE_FLOOR_MAX_WAIT_SECONDS (900 seconds)." \
    && has "RELEASE_FLOOR_MAX_WAIT_SECONDS=1800, and run the check again." \
    && ! has "value too great"; then
    pass "a RELEASE_FLOOR_MAX_WAIT_SECONDS of 0900 is 900 seconds, not an octal error"
else
    fail "leading-zero cap (rc=$RC): $OUT"
fi

# Another commit's run still queued at the cap: the message says whose run
# it is, and nothing is dispatched.
fresh
add 6 1 title="macOS floor on $OTHER_SHA" statuses=queued
add 7 0 into="$CASE/on-dispatch"
echo 600 >"$CASE/clock-step"
run "$CAP"
if [ "$RC" -eq 1 ] && none dispatched \
    && has "release-floor-check: floor run 6 (https://github.com/owner/repo/actions/runs/6), \"macOS floor on $OTHER_SHA\", is for another commit and is still queued on attempt 1 after waiting 1h00m" \
    && has "The check waits for it before it dispatches a floor run on $SHA." \
    && has "To go on, run the check again: it waits for that run again, and dispatches on $SHA once it has finished." \
    && ! has "it finds this run"; then
    pass "another commit's run still queued at the cap exits 1, naming that run as another commit's, and dispatches nothing"
else
    fail "other commit's run at the cap (rc=$RC): $OUT"
fi

# --- The commit is HEAD; a dispatch only on origin/main's head ----------------

# From here on origin/main has moved past $SHA, and the clone at $T/behind
# still has $SHA checked out.
{
    g clone -q "$T/origin.git" "$T/behind" && commit "$T/work" "second"
} >>"$T/setup.log" 2>&1 || exit 1
NEW_SHA=$(g -C "$T/work" rev-parse HEAD)
fresh
add 5 3
add 7 0 into="$CASE/on-dispatch" title="macOS floor on $NEW_SHA" head="$NEW_SHA"
CLONE="$T/behind"
run
CLONE="$T/clone"
if [ "$RC" -eq 0 ] && [ "$NEW_SHA" != "$SHA" ] && has "Release commit: $SHA (HEAD)" \
    && none dispatched && has "runs/5" && has "The macOS floor is green on $SHA"; then
    pass "the commit is HEAD, the commit the release is cut from: a clone behind origin reads its own commit's green run, not origin's head"
else
    fail "commit is HEAD (rc=$RC): $OUT"
fi

fresh
add 7 0 into="$CASE/on-dispatch"
CLONE="$T/behind"
run
CLONE="$T/clone"
if [ "$RC" -eq 1 ] && none dispatched && ! posted \
    && has "no floor run is recorded on $SHA, and $SHA is not origin/main's head ($NEW_SHA)." \
    && has "would record its results on $NEW_SHA, not on $SHA"; then
    pass "a commit behind origin/main's head with no floor run exits 1 and dispatches nothing: a dispatch would record on the head"
else
    fail "not the head, no run (rc=$RC): $OUT"
fi

fresh
add 7 0 into="$CASE/on-dispatch"
CLONE="$T/behind"
run RELEASE_DRY_RUN=1
CLONE="$T/clone"
if [ "$RC" -eq 0 ] && none dispatched && ! posted \
    && has "found no floor run recorded on $SHA, and it is not origin/main's head ($NEW_SHA); would stop the release"; then
    pass "RELEASE_DRY_RUN=1 on a commit behind origin/main's head with no floor run says the check would stop the release"
else
    fail "dry run, not the head (rc=$RC): $OUT"
fi

# --- RELEASE_COMMIT names the commit instead of origin/main's head ------------

# The orphan clone can't fetch: a named commit reads no origin/main, and the
# run on record for the named commit (an older one than origin's head) counts.
fresh
add 7 3
CLONE="$T/orphan"
run RELEASE_COMMIT="$SHA"
CLONE="$T/clone"
if [ "$RC" -eq 0 ] && none dispatched reran && has "Release commit: $SHA (RELEASE_COMMIT)" \
    && ! has "could not fetch" && has "The macOS floor is green on $SHA"; then
    pass "RELEASE_COMMIT is the release commit: no fetch, and the run on record for that commit is read"
else
    fail "RELEASE_COMMIT named commit (rc=$RC): $OUT"
fi

fresh
add 7 3
run RELEASE_COMMIT="${SHA%?}"
if [ "$RC" -eq 1 ] && [ ! -f "$CASE/calls" ] && has "RELEASE_COMMIT is not a full sha"; then
    pass "a RELEASE_COMMIT that is not a full sha is refused before any gh call"
else
    fail "bad RELEASE_COMMIT (rc=$RC): $OUT"
fi

# --- The files that declare and run it ---------------------------------------

EXTENSION="$REPO_ROOT/.claude/shirabe-extensions/release.md"
checks=$(sed -n '/^## Release checks$/,/^## /p' "$EXTENSION")
section=$(sed -n '/^## The macOS floor run$/,/^## /p' "$EXTENSION")
if grep -qxF -- '- `scripts/release-floor-check.sh`' <<<"$checks" \
    && grep -qF 'scripts/release-floor-check.sh' <<<"$section" \
    && ! grep -qF 'RELEASE_CONFIRMED_FLOOR' <<<"$section" \
    && grep -qF 'RELEASE_DRY_RUN=1' <<<"$section" \
    && ! grep -qF 'gh run watch' <<<"$section" && ! grep -qF 'gh workflow run' <<<"$section"; then
    pass "release.md lists the check under ## Release checks, and its floor section describes the check in place of the manual commands"
else
    fail "release.md doesn't declare or describe the check"
fi

LIST="$REPO_ROOT/scripts/bash-floor/release.list"
if [ "$(grep -cxF 'scripts/release-floor-check_test.sh' "$LIST")" = 1 ]; then
    pass "scripts/bash-floor/release.list has one entry for this harness"
else
    fail "release.list doesn't hold exactly one entry for this harness"
fi

WORKFLOW="$REPO_ROOT/.github/workflows/check-release-scripts.yml"
paths_of() { # paths_of <first line> <last line>: the path entries between them
    sed -n "/^$1\$/,/^$2\$/p" "$WORKFLOW" | grep -E "^      - '" | sort
}
pr_paths=$(paths_of '  pull_request:' '  push:')
push_paths=$(paths_of '  push:' 'env:')
ok=1
for p in scripts/release-floor-check.sh scripts/release-floor-check_test.sh scripts/macos-floor-verdict.sh; do
    grep -qxF "      - '$p'" <<<"$pr_paths" || ok=""
done
if [ -n "$ok" ] && [ -n "$pr_paths" ] && [ "$pr_paths" = "$push_paths" ]; then
    pass "both paths lists of check-release-scripts.yml hold the check, its test and the verdict script, and are equal"
else
    fail "check-release-scripts.yml's paths lists differ or miss a path"
fi

# On Linux the harness is an entry of the static-checks list; the workflow is
# the macOS leg alone and runs it only through the bash 3.2 floor.
STATIC_LIST="$REPO_ROOT/scripts/ci/static-checks.list"
entry=$(grep -E '^test-release-scripts@release-floor-check \|' "$STATIC_LIST")
ok=1
for p in scripts/release-floor-check.sh scripts/release-floor-check_test.sh scripts/macos-floor-verdict.sh; do
    grep -qF ",$p," <<<"$entry" || ok=""
done
if [ -n "$ok" ] && [ "$(grep -c . <<<"$entry")" = 1 ] \
    && grep -qE '\| bash scripts/release-floor-check_test\.sh$' <<<"$entry" \
    && ! grep -F 'run:' "$WORKFLOW" | grep -qF 'release-floor-check_test.sh'; then
    pass "scripts/ci/static-checks.list has one entry that runs this harness on Linux, on the check, its test and the verdict script"
else
    fail "static-checks.list has no entry running this harness on those paths, or check-release-scripts.yml runs it directly"
fi

events=$(sed -n '/^on:$/,/^env:$/p' "$WORKFLOW" | grep -E '^  [a-z_]+:' | tr -d ' \n')
jobs=$(sed -n '/^jobs:$/,$p' "$WORKFLOW" | grep -E '^  [a-z-]+:' | tr -d ' \n')
if [ "$events" = "pull_request:push:" ] && [ "$jobs" = "test-release-scripts:" ] \
    && ! grep -q '^ *permissions:' "$WORKFLOW" \
    && grep -qxF "  group: \${{ github.workflow }}-\${{ github.event.pull_request.number || github.run_id }}" "$WORKFLOW" \
    && grep -qxF "  cancel-in-progress: \${{ github.event_name == 'pull_request' }}" "$WORKFLOW"; then
    pass "check-release-scripts.yml keeps its two events, its one job, no permissions block and its concurrency block"
else
    fail "check-release-scripts.yml's events ($events), jobs ($jobs), permissions or concurrency block changed"
fi

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
