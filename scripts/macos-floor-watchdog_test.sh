#!/usr/bin/env bash
# macos-floor-watchdog_test.sh -- test harness for
# scripts/macos-floor-watchdog.sh.
#
# Usage: bash scripts/macos-floor-watchdog_test.sh
#
# Each case runs the script against a stub gh, first on PATH, that serves the
# floor runs and the open issues a case writes, and records every dispatch,
# comment, close and new issue. The clock is fixed with WATCHDOG_NOW, and each
# run is written by its age in hours, so the cases read as the gap they test.
# Requires jq, like the script.
#
# The stub also records each re-run asked for, and serves each failure or cancelled run's
# jobs and attempt to scripts/macos-floor-verdict.sh, which the watchdog runs
# for real. The --push-failures cases run several passes over one stub
# directory, each reading the issue the pass before it wrote. The last three
# cases read macos-floor-watchdog.yml back.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$SCRIPT_DIR/macos-floor-watchdog.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/macos-floor-watchdog-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
trap cleanup EXIT

# The scripts wait 2, 5 and 10 seconds between retries of a 5xx; not here.
export GH_RETRY_DELAYS="0 0 0"
# The watchdog waits between its tries at a run's verdict; not here either.
export WATCHDOG_READ_DELAYS="0 0"

mkdir "$T/bin" || exit 1
# The stub sleep: records the seconds asked for and never waits.
cat >"$T/bin/sleep" <<'SLEEP'
#!/usr/bin/env bash
echo "$1" >>"$STUB_DIR/slept"
SLEEP
chmod +x "$T/bin/sleep" || exit 1
cat >"$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
# The stub gh: answers the calls macos-floor-watchdog.sh makes from the files
# under $STUB_DIR, and records each write. --jq is applied with the real jq.
# The patterns match in order: each write, and the open-issues listing, comes
# before the catch-all read of one issue at the end.
printf '%s\n' "$*" >>"$STUB_DIR/calls"
jqf=""
body=""
filter=""
status=""
since=""
event=""
branch=""
per_page=30
prev=""
for a in "$@"; do
    [ "$prev" = "--jq" ] && jqf=$a
    [ "$prev" = "-f" ] && case "$a" in filter=*) filter=${a#filter=} ;; esac
    case "$a" in body=@*) body=${a#body=@} ;; esac
    case "$a" in
        status=*) status=${a#status=} ;;
        event=*) event=${a#event=} ;;
        branch=*) branch=${a#branch=} ;;
        per_page=*) per_page=${a#per_page=} ;;
        "created=>="*) since=${a#created=>=} ;;
    esac
    prev=$a
done
rid="" # the run a call names, in repos/<owner>/<repo>/actions/runs/<id>[/...]
for a in "$@"; do
    case "$a" in repos/*/actions/runs/*) rid=${a#*/actions/runs/}; rid=${rid%%/*} ;; esac
done
out() { if [ -n "$jqf" ]; then jq -r "$jqf"; else cat; fi; }
fails() { # fails <key>: refuse the call when the case asked for it
    # flaky-<key> holds how many more calls fail, and not with a 5xx.
    if [ -f "$STUB_DIR/flaky-$1" ] && [ "$(cat "$STUB_DIR/flaky-$1")" -gt 0 ]; then
        echo $(( $(cat "$STUB_DIR/flaky-$1") - 1 )) >"$STUB_DIR/flaky-$1"
        echo "gh: connection reset by peer" >&2; exit 1
    fi
    if [ -f "$STUB_DIR/fail-$1" ]; then echo "gh: stub refusal (HTTP 500)" >&2; exit 1; fi
}
case "$*" in
    *"/actions/runs/"*"/rerun-failed-jobs"*)
        fails rerun
        echo "$rid" >>"$STUB_DIR/reran" ;;
    *"/actions/runs/"*"/jobs"*)
        # What macos-floor-verdict.sh reads: one run's jobs, then its attempt.
        # fail-latest refuses the latest-attempt view with a 502, as GitHub
        # does often; jobs-502 holds how many more reads answer 502 before
        # one answers.
        fails jobs
        if [ "$filter" = latest ] && [ -f "$STUB_DIR/fail-latest" ]; then
            echo "gh: Server Error (HTTP 502)" >&2; exit 1
        fi
        if [ -f "$STUB_DIR/jobs-502" ] && [ "$(cat "$STUB_DIR/jobs-502")" -gt 0 ]; then
            echo $(( $(cat "$STUB_DIR/jobs-502") - 1 )) >"$STUB_DIR/jobs-502"
            echo "gh: Server Error (HTTP 502)" >&2; exit 1
        fi
        jq -s '{jobs: .}' "$STUB_DIR/jobs-$rid" | out ;;
    *"/actions/runs/"*)
        fails run
        jq -n --argjson a "$(cat "$STUB_DIR/attempt-$rid")" '{run_attempt: $a}' | out ;;
    *"/actions/runs -f "*)
        # --push-failures: main's push runs by how they ended. $STUB_DIR/push
        # holds every push run, and the created filter is applied as GitHub's.
        fails push-list
        jq -s --arg s "$status" --arg c "$since" \
            '{workflow_runs: map(select(.conclusion == $s and .created_at >= $c))}' "$STUB_DIR/push" | out ;;
    *"/actions/jobs/"*"/logs"*)
        # A job's log. $STUB_DIR/old-gh makes this a gh without the flag, and a
        # log refused by name fails alone.
        if [ -f "$STUB_DIR/old-gh" ]; then
            case "$*" in *--allow-escape-sequences*) echo "unknown flag: --allow-escape-sequences" >&2; exit 1 ;; esac
        fi
        jid=$*; jid=${jid#*/actions/jobs/}; jid=${jid%%/*}
        fails "log-$jid"
        cat "$STUB_DIR/log-$jid" ;;
    *"/compare/"*)
        # The gate's commit against the failing one: ahead, unless the case
        # wrote another answer for that gate run.
        fails compare
        gid=$*; gid=${gid##*...}; gid=${gid%% *}; gid=${gid##*c}
        jq -n --arg s "$(cat "$STUB_DIR/compare-$gid" 2>/dev/null || echo ahead)" '{status: $s}' | out ;;
    *"/check-runs/"*"/annotations"*)
        fails annotations
        jid=$*; jid=${jid#*/check-runs/}; jid=${jid%%/*}
        jq -s '.' "$STUB_DIR/notes-$jid" | out ;;
    *"/actions/workflows/macos-floor.yml/runs"*)
        fails list
        jq -s '{workflow_runs: .}' "$STUB_DIR/runs" | out ;;
    *"/actions/workflows/macos-floor.yml/dispatches"*)
        fails dispatch
        echo dispatched >>"$STUB_DIR/dispatched" ;;
    *"/actions/workflows/check-skill-gate.yml/runs"*)
        # The skill gate's runs, workflow 99 here: event, branch, status,
        # created and per_page are applied as GitHub's, newest first.
        fails gate-runs
        jq -s --arg s "$status" --arg c "$since" --argjson n "$per_page" --arg e "$event" --arg b "$branch" \
            '{workflow_runs: (map(select(.workflow_id == 99 and .conclusion == $s and .created_at >= $c
                and ($e == "" or .event == $e) and ($b == "" or .head_branch == $b)))
              | sort_by(.created_at) | reverse | .[0:$n])}' "$STUB_DIR/push" | out ;;
    *"/actions/workflows/"*"/runs "*)
        fails workflow-runs
        wid=$*; wid=${wid#*/actions/workflows/}; wid=${wid%%/*}
        jq -s --argjson w "$wid" --arg c "$since" \
            '{workflow_runs: map(select(.workflow_id == $w and .created_at >= $c))}' "$STUB_DIR/push" | out ;;
    *"-X GET repos/"*"/issues "*)
        fails issues
        jq -s '.' "$STUB_DIR/issues" | out ;;
    *"-X POST repos/"*"/issues/"*"/comments"*)
        fails comment
        cat "$body" >>"$STUB_DIR/commented" ;;
    *"/issues/"*"/comments"*)
        fails comments
        jq -s '.' "$STUB_DIR/comments" | out ;;
    *"-X PATCH repos/"*"/issues/"*" body=@"*)
        # --push-failures rewrites the issue's body, closing it or not.
        fails close
        cat "$body" >"$STUB_DIR/patched"
        case "$*" in *state=closed*) echo "$*" >>"$STUB_DIR/closed" ;; esac ;;
    *"-X PATCH repos/"*"/issues/"*)
        fails close
        echo "$*" >>"$STUB_DIR/closed" ;;
    *"-X POST repos/"*"/issues "*|*"-X POST repos/"*"/issues")
        fails create
        cat "$body" >>"$STUB_DIR/created"
        echo "https://github.com/owner/repo/issues/50" ;;
    *"repos/"*"/issues/"*)
        jq -n --arg b "$(cat "$STUB_DIR/issue-body" 2>/dev/null)" '{body: $b}' | out ;;
    *) echo "gh stub: unhandled: $*" >&2; exit 1 ;;
esac
exit 0
EOF
chmod +x "$T/bin/gh" || exit 1

# A fixed clock: 2026-10-22T12:00:00Z.
NOW=1792670400

iso() { # iso <hours ago>: the time that many hours before NOW
    jq -n -r --argjson s $((NOW - $1 * 3600)) '$s | todate'
}

N=0
CASE=""
fresh() { # a new stub directory in $CASE, with no runs and no issues
    N=$((N + 1))
    CASE="$T/case$N"
    mkdir "$CASE" && : >"$CASE/runs" && : >"$CASE/issues" && : >"$CASE/comments"
}

# suites <id> [attempt=<n>] <suite>=<passed|failed|lost|limit|stopped>...: the
# jobs of one run as scripts/macos-floor-verdict.sh reads them, and the run's
# attempt (1 unless given). A lost suite is a job GitHub never gave a runner:
# cancelled, with an empty runner_name. The last two were cancelled on a
# runner: limit is a job at its 90-minute time limit, stopped one that ended
# 40 minutes in, as when someone cancels the run. The watchdog runs the real
# verdict script, so these records are what decides a run's verdict here.
suites() {
    local id=$1 attempt=1 kv conclusion runner ended; shift
    jq -n -c '{name: "suites", conclusion: "success", runner_name: "GitHub Actions 1"}' >"$CASE/jobs-$id"
    for kv in "$@"; do
        case "$kv" in attempt=*) attempt=${kv#attempt=}; continue ;; esac
        runner="GitHub Actions 2"
        ended=""
        case "${kv#*=}" in
            passed) conclusion=success ;;
            failed) conclusion=failure ;;
            lost) conclusion=cancelled; runner="" ;;
            limit) conclusion=cancelled; ended=2026-10-22T03:30:12Z ;;
            stopped) conclusion=cancelled; ended=2026-10-22T02:40:00Z ;;
            *) echo "suites: unknown result: $kv" >&2; exit 1 ;;
        esac
        jq -n -c --arg n "macOS floor: ${kv%%=*}" --arg c "$conclusion" --arg r "$runner" --arg e "$ended" \
            '{name: $n, conclusion: $c, runner_name: $r, started_at: null, completed_at: null}
             + (if $e == "" then {} else {started_at: "2026-10-22T02:00:00Z", completed_at: $e} end)' >>"$CASE/jobs-$id"
    done
    echo "$attempt" >"$CASE/attempt-$id"
}

# add <id> <created hours ago> [key=value...]: one floor run as the API lists
# it, by default a scheduled run on main that succeeded an hour after it was
# created. finished=<hours ago> sets when it finished.
# A run that ended failure gets one failed suite and no suite not run, a red
# verdict, and one that ended cancelled two suites that never got a runner; a
# case that wants another verdict calls suites after adding it.
add() {
    local id=$1 created=$2; shift 2
    local status=completed conclusion=success title="macOS floor on main"
    local finished=$((created - 1)) kv
    [ "$finished" -lt 0 ] && finished=0
    for kv in "$@"; do
        case "$kv" in
            status=*) status=${kv#status=} ;;
            conclusion=*) conclusion=${kv#conclusion=} ;;
            title=*) title=${kv#title=} ;;
            finished=*) finished=${kv#finished=} ;;
        esac
    done
    [ "$status" = completed ] || conclusion=null
    jq -n -c --argjson id "$id" --arg status "$status" --arg conclusion "$conclusion" \
        --arg title "$title" --arg created "$(iso "$created")" --arg updated "$(iso "$finished")" \
        '{id: $id, status: $status, conclusion: (if $conclusion == "null" then null else $conclusion end),
          display_title: $title, created_at: $created, updated_at: $updated,
          html_url: "https://github.com/owner/repo/actions/runs/\($id)"}' >>"$CASE/runs"
    if [ "$conclusion" = failure ]; then
        suites "$id" plan=failed scope=passed
    elif [ "$conclusion" = cancelled ]; then
        suites "$id" plan=lost scope=lost
    fi
}

issue() { # issue <number> [title] [pr]: an open issue the listing returns;
    # a third argument makes it a pull request, as the issues API lists them
    jq -n -c --argjson n "$1" --arg t "${2:-CI: the macOS floor run is missing}" --arg pr "${3:-}" \
        '{number: $n, title: $t} + (if $pr == "" then {} else {pull_request: {url: "x"}} end)' >>"$CASE/issues"
}

comment() { # comment <body>: a comment on the open issue
    jq -n -c --arg b "$1" '{body: $b}' >>"$CASE/comments"
}

RC=0
OUT=""
run() { # run [VAR=value...]: the script over $CASE
    RC=0
    OUT=$(env PATH="$T/bin:$PATH" STUB_DIR="$CASE" GITHUB_REPOSITORY=owner/repo \
        WATCHDOG_NOW=$NOW "$@" bash "$SCRIPT" 2>&1) || RC=$?
}
has() { grep -qF -- "$1" <<<"$OUT"; }
did() { [ -f "$CASE/$1" ]; }
none() { # none <file...>: none of the writes happened
    local f
    for f in "$@"; do [ -f "$CASE/$f" ] && return 1; done
    return 0
}

fresh
add 1 11
run
if [ "$RC" -eq 0 ] && has "The floor is current" && none dispatched created commented closed; then
    pass "a run that completed 10h ago is current: nothing dispatched, nothing filed"
else
    fail "current (rc=$RC): $OUT"
fi

fresh
add 1 11 conclusion=failure
run
if [ "$RC" -eq 0 ] && has "The floor is current" && none dispatched created commented; then
    pass "a red run is a verdict too: the red-run issue covers it, the watchdog stays quiet"
else
    fail "red run current (rc=$RC): $OUT"
fi

fresh
add 1 41 finished=40
run
if [ "$RC" -eq 0 ] && did dispatched && did created && none commented \
    && grep -qF "last-completed=1 -->" "$CASE/created" && grep -qF "Dispatched a floor run" "$CASE/created" \
    && grep -q "dispatches -f ref=main -f inputs\[ref\]=main" "$CASE/calls"; then
    pass "a run that completed 40h ago: one floor run dispatched on main and the issue filed"
else
    fail "stale, dispatch (rc=$RC): $OUT"
fi

fresh
add 1 36 finished=35
run
if [ "$RC" -eq 0 ] && has "The floor is current" && none dispatched created; then
    pass "35h since the last completed run is still current under the 36h default"
else
    fail "35h boundary (rc=$RC): $OUT"
fi

fresh
add 1 38 finished=37
run
if [ "$RC" -eq 0 ] && did dispatched && did created; then
    pass "37h since the last completed run is a missed day"
else
    fail "37h boundary (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
add 2 3 status=queued
run
if [ "$RC" -eq 0 ] && none dispatched && did created \
    && has "Not dispatching: a floor run on main is queued or running" \
    && grep -qF "runs/2" "$CASE/created"; then
    pass "never dispatches while a floor run is queued, and the issue names the queued run"
else
    fail "queued guard (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
add 2 3 status=in_progress
run
if [ "$RC" -eq 0 ] && none dispatched && did created; then
    pass "never dispatches while a floor run is in progress"
else
    fail "in-progress guard (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
add 2 20 conclusion=cancelled
run
if [ "$RC" -eq 0 ] && none dispatched && did created \
    && has "Not dispatching: a floor run on main was created in the last 24 hours"; then
    pass "dispatches at most once in 24h: a run created 20h ago and cancelled is not replaced yet"
else
    fail "24h guard (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
add 2 25 conclusion=cancelled
run
if [ "$RC" -eq 0 ] && did dispatched; then
    pass "a cancelled run created 25h ago no longer holds the dispatch back"
else
    fail "24h guard expiry (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
add 2 30 conclusion=cancelled
add 3 29 conclusion=timed_out
add 4 28 conclusion=startup_failure
run
if [ "$RC" -eq 0 ] && did dispatched && grep -qF "last-completed=1 -->" "$CASE/created"; then
    pass "cancelled, timed-out and never-started runs are not a completed floor run"
else
    fail "non-verdicts (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
add 2 30 title="macOS floor on feature/x"
run
if [ "$RC" -eq 0 ] && did created && grep -qF "last-completed=1 -->" "$CASE/created"; then
    pass "a run titled for another ref is not a run on main"
else
    fail "other title (rc=$RC): $OUT"
fi

fresh
run
if [ "$RC" -eq 0 ] && did dispatched && did created && grep -qF "last-completed=none -->" "$CASE/created" \
    && has "Last completed floor run on main: none found"; then
    pass "no floor run at all: dispatched and filed"
else
    fail "no runs (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
add 2 3 status=queued
issue 12
comment "an earlier note"
run
if [ "$RC" -eq 0 ] && did commented && none created dispatched && grep -qF "last-completed=1 -->" "$CASE/commented"; then
    pass "with the issue open, a new gap comments on it rather than filing another"
else
    fail "comment on open (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
add 2 3 status=queued
issue 12
comment "No macOS floor run ... <!-- macos-floor-watchdog: last-completed=1 -->"
run
if [ "$RC" -eq 0 ] && none commented created dispatched && has "#12 already flags this gap"; then
    pass "a gap already flagged on the open issue is not flagged again on the next fire"
else
    fail "dedupe (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
issue 12
printf '%s' "<!-- macos-floor-watchdog: last-completed=1 -->" >"$CASE/issue-body"
run
if [ "$RC" -eq 0 ] && did dispatched && did commented && none created; then
    pass "a dispatch is always reported, even on a gap already flagged"
else
    fail "dispatch comment (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
add 2 3 status=queued
issue 12
printf '%s' "<!-- macos-floor-watchdog: last-completed=1 -->" >"$CASE/issue-body"
run
if [ "$RC" -eq 0 ] && none commented created; then
    pass "the marker in the issue body counts as flagged"
else
    fail "marker in body (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
issue 13 "CI: the macOS floor run is missing again"
run
if [ "$RC" -eq 0 ] && did created && none commented; then
    pass "an open issue with a longer title is not the tracking issue"
else
    fail "title match (rc=$RC): $OUT"
fi

fresh
add 1 5
issue 12
run
if [ "$RC" -eq 0 ] && did commented && did closed && none dispatched created \
    && grep -qF "runs/1" "$CASE/commented" && grep -q "state=closed" "$CASE/closed"; then
    pass "once a floor run on main completes, the open issue gets a comment naming it and is closed"
else
    fail "close on recovery (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
run WATCHDOG_DRY_RUN=1
if [ "$RC" -eq 0 ] && none dispatched created commented closed \
    && has "Dry run: would dispatch" && has "Dry run: would file"; then
    pass "a dry run dispatches nothing and files nothing"
else
    fail "dry run stale (rc=$RC): $OUT"
fi

fresh
add 1 5
issue 12
run WATCHDOG_DRY_RUN=1
if [ "$RC" -eq 0 ] && none commented closed && has "Dry run: would comment on #12 and close it"; then
    pass "a dry run on a current floor closes nothing"
else
    fail "dry run current (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
run STALE_HOURS=60
if [ "$RC" -eq 0 ] && has "The floor is current" && none dispatched created; then
    pass "STALE_HOURS moves the threshold"
else
    fail "STALE_HOURS (rc=$RC): $OUT"
fi

fresh
: >"$CASE/fail-list"
run
if [ "$RC" -eq 1 ] && has "could not list the macos-floor.yml runs" && none dispatched created; then
    pass "a failed run listing exits 1 and writes nothing"
else
    fail "list failure (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
: >"$CASE/fail-issues"
run
if [ "$RC" -eq 1 ] && has "could not list the open issues" && none dispatched created; then
    pass "a failed issue listing exits 1 before any write"
else
    fail "issue listing failure (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
run
if [ "$RC" -eq 0 ] && grep -q -- "--paginate -X GET repos/owner/repo/issues -f state=open" "$CASE/calls" \
    && ! grep -q "search/" "$CASE/calls"; then
    pass "the tracking issue is found by listing open issues, paginated, not through the lagging search"
else
    fail "issue listing (rc=$RC, calls: $(cat "$CASE/calls")): $OUT"
fi

fresh
add 1 50 finished=49
add 2 3 status=queued
issue 14 "CI: the macOS floor run is missing" pr
run
if [ "$RC" -eq 0 ] && did created && none commented; then
    pass "an open pull request with the tracking title is not the tracking issue"
else
    fail "pull request title (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
: >"$CASE/fail-dispatch"
run
if [ "$RC" -eq 1 ] && has "could not dispatch" && none created; then
    pass "a failed dispatch exits 1"
else
    fail "dispatch failure (rc=$RC): $OUT"
fi

fresh
add 1 50 finished=49
: >"$CASE/fail-create"
run
if [ "$RC" -eq 1 ] && has "could not file"; then
    pass "a failed issue creation exits 1"
else
    fail "create failure (rc=$RC): $OUT"
fi

fresh
run GITHUB_REPOSITORY=
if [ "$RC" -eq 2 ] && has "GITHUB_REPOSITORY is not set" && [ ! -f "$CASE/calls" ]; then
    pass "an incomplete environment exits 2 before any API call"
else
    fail "missing env (rc=$RC): $OUT"
fi

fresh
run STALE_HOURS=abc
if [ "$RC" -eq 2 ] && [ ! -f "$CASE/calls" ]; then
    pass "a STALE_HOURS that isn't a number exits 2 before any API call"
else
    fail "bad STALE_HOURS (rc=$RC): $OUT"
fi

# --- A failure run is a verdict only when every suite ran --------------------

last_line() { sed -n 's/^Last completed floor run on main: //p' <<<"$OUT"; }
posted() { grep -q -- "-X POST" "$CASE/calls"; }
wrote_nothing() { ! grep -qE -- "-X (POST|PATCH)" "$CASE/calls"; }
reran_only() { # reran_only <id>: one re-run was asked for, of that run
    [ -f "$CASE/reran" ] && [ "$(cat "$CASE/reran")" = "$1" ] \
        && grep -q -- "-X POST repos/owner/repo/actions/runs/$1/rerun-failed-jobs" "$CASE/calls"
}

fresh
add 1 20
add 2 6 conclusion=failure
suites 2 plan=passed scope=lost
run
case "$(last_line)" in *"/runs/1 (success,"*) named=1 ;; *) named="" ;; esac
if [ "$RC" -eq 0 ] && [ -n "$named" ] && has "The floor is current" \
    && has "Not a verdict on main: https://github.com/owner/repo/actions/runs/2"; then
    pass "a failure run with a not-run suite is skipped as main's current run: the older verdict run is named"
else
    fail "not-run skipped (rc=$RC): $OUT"
fi

fresh
add 2 6 conclusion=failure
suites 2 plan=passed scope=lost
run
if [ "$RC" -eq 0 ] && [ "$(last_line)" = "none found" ] && ! has "The floor is current"; then
    pass "a failure run with a not-run suite and no older verdict: none found"
else
    fail "not-run, none found (rc=$RC): $OUT"
fi

fresh
add 1 20
add 2 6 conclusion=failure
suites 2 plan=failed scope=passed
run
case "$(last_line)" in *"/runs/2 (failure, finished"*", 5h ago)") named=1 ;; *) named="" ;; esac
if [ "$RC" -eq 0 ] && [ -n "$named" ] && has "The floor is current" && none reran dispatched created; then
    pass "the same failure run with a red verdict is named as main's current run"
else
    fail "red named (rc=$RC): $OUT"
fi

fresh
add 1 11
run
if [ "$RC" -eq 0 ] && has "The floor is current" && ! grep -q "/actions/runs/" "$CASE/calls"; then
    pass "a success run still counts as before, without a verdict read"
else
    fail "success, no verdict read (rc=$RC, calls: $(cat "$CASE/calls")): $OUT"
fi

fresh
add 1 20
add 2 6 conclusion=failure
suites 2 plan=failed scope=lost
run
case "$(last_line)" in *"/runs/1 (success,"*) named=1 ;; *) named="" ;; esac
if [ "$RC" -eq 0 ] && [ -n "$named" ] && none reran && has "failed: plan; not run: scope"; then
    pass "a failed suite beside a not-run one: not main's current run, and no re-run"
else
    fail "failed beside lost (rc=$RC): $OUT"
fi

# --- One re-run of the failed jobs, for a run that only lost jobs ------------

fresh
add 1 20
add 2 6 conclusion=failure
suites 2 plan=passed scope=lost review=lost
run
if [ "$RC" -eq 0 ] && reran_only 2 && none dispatched created commented \
    && has "Asked for a re-run of the failed jobs of floor run 2" && has "not run: review scope"; then
    pass "the lost-runner run gets one rerun-failed-jobs call, with the floor still current"
else
    fail "re-run (rc=$RC, reran: $(cat "$CASE/reran" 2>/dev/null)): $OUT"
fi

fresh
add 2 60 finished=59 conclusion=failure
suites 2 plan=passed scope=lost
run
if [ "$RC" -eq 0 ] && reran_only 2 && none dispatched && did created \
    && grep -qF "Not dispatching: asked for a re-run of the failed jobs of https://github.com/owner/repo/actions/runs/2" "$CASE/created" \
    && grep -qF "last-completed=none -->" "$CASE/created"; then
    pass "a lost-runner run 59h old is still re-run, and nothing is dispatched in that pass"
else
    fail "re-run, old run (rc=$RC, reran: $(cat "$CASE/reran" 2>/dev/null)): $OUT"
fi

fresh
add 1 80 finished=79 conclusion=failure
suites 1 plan=passed scope=lost
add 2 60 finished=59 conclusion=failure
suites 2 plan=passed scope=lost
run
if [ "$RC" -eq 0 ] && reran_only 2 && none dispatched; then
    pass "only the newest completed run is re-run: an older lost-runner run gets no call"
else
    fail "re-run, newest only (rc=$RC, reran: $(cat "$CASE/reran" 2>/dev/null)): $OUT"
fi

fresh
add 1 80 finished=79 conclusion=failure
suites 1 plan=passed scope=lost
add 2 60 finished=59 conclusion=cancelled
run
if [ "$RC" -eq 0 ] && none reran && did dispatched; then
    pass "a lost-runner run behind a newer cancelled run is not the newest completed run: no re-run"
else
    fail "re-run, behind a cancelled run (rc=$RC): $OUT"
fi

fresh
add 2 60 finished=59 conclusion=failure
suites 2 plan=failed scope=lost
run
if [ "$RC" -eq 0 ] && none reran && did dispatched; then
    pass "a run with a failed suite gets no re-run, with suites not run beside it"
else
    fail "no re-run, failed suite (rc=$RC): $OUT"
fi

fresh
add 2 60 finished=59 conclusion=failure
run
if [ "$RC" -eq 0 ] && none reran; then
    pass "a red run gets no re-run"
else
    fail "no re-run, red (rc=$RC): $OUT"
fi

fresh
add 2 60 finished=59 conclusion=failure
suites 2 attempt=2 plan=passed scope=lost
run
if [ "$RC" -eq 0 ] && none reran && did dispatched && [ "$(last_line)" = "none found" ]; then
    pass "a run already on attempt 2 gets no re-run and stays uncounted"
else
    fail "no re-run, attempt 2 (rc=$RC): $OUT"
fi

fresh
add 2 60 finished=59 conclusion=failure
suites 2 attempt=3 plan=passed scope=lost
run
if [ "$RC" -eq 0 ] && none reran; then
    pass "a run on a later attempt gets no re-run"
else
    fail "no re-run, attempt 3 (rc=$RC): $OUT"
fi

fresh
add 2 60 finished=59 conclusion=failure
suites 2 plan=passed scope=lost
issue 12
run WATCHDOG_DRY_RUN=1
if [ "$RC" -eq 0 ] && ! posted && none reran dispatched created commented closed \
    && has "Dry run: would ask for a re-run of the failed jobs of floor run 2 (https://github.com/owner/repo/actions/runs/2)" \
    && ! has "would dispatch a floor run"; then
    pass "a dry run names the lost-runner run and the re-run it would ask for, and posts nothing"
else
    fail "dry run, re-run (rc=$RC, calls: $(cat "$CASE/calls")): $OUT"
fi

fresh
add 2 60 finished=59 conclusion=failure
suites 2 plan=passed scope=lost
: >"$CASE/fail-rerun"
run
if [ "$RC" -eq 0 ] && none reran && has "was refused" && has "gh: stub refusal" \
    && [ "$(last_line)" = "none found" ] && did dispatched && did created \
    && grep -qF "last-completed=none -->" "$CASE/created"; then
    pass "a refused re-run is printed, the run stays uncounted, and the existing rules dispatch and file"
else
    fail "refused re-run, stale (rc=$RC): $OUT"
fi

fresh
add 1 20
add 2 6 conclusion=failure
suites 2 plan=passed scope=lost
: >"$CASE/fail-rerun"
run
case "$(last_line)" in *"/runs/1 (success,"*) named=1 ;; *) named="" ;; esac
if [ "$RC" -eq 0 ] && has "was refused" && [ -n "$named" ] && has "The floor is current" && none dispatched created; then
    pass "a refused re-run with an older verdict under 36h: the floor is current, exit 0"
else
    fail "refused re-run, current (rc=$RC): $OUT"
fi

fresh
add 2 60 finished=59 conclusion=failure
suites 2 plan=passed scope=lost
: >"$CASE/fail-rerun"
: >"$CASE/fail-dispatch"
run
if [ "$RC" -eq 1 ] && has "was refused" && has "could not dispatch"; then
    pass "after a refused re-run the exit status is the existing rules' own"
else
    fail "refused re-run, failed dispatch (rc=$RC): $OUT"
fi

fresh
add 2 6 conclusion=failure
add 3 10
: >"$CASE/fail-jobs"
run
if [ "$RC" -eq 1 ] && has "could not read floor run 2 (failure)" \
    && [ "$(grep -c 'actions/runs/2/jobs' "$CASE/calls")" = 12 ] \
    && ! has "The floor is current" && wrote_nothing; then
    pass "a failure run whose jobs can't be read in three tries ends the pass with exit 1: the older run isn't taken for the last verdict"
else
    fail "verdict read failure (rc=$RC): $OUT"
fi

fresh
add 2 6 conclusion=failure
add 3 10
echo 2 >"$CASE/jobs-502"
run
if [ "$RC" -eq 0 ] && ! has "::warning::" && grep -q 'runs/2 (failure' <<<"$(last_line)"; then
    pass "a jobs read that answers 502 twice and then answers counts the run, with no warning"
else
    fail "verdict read retry (rc=$RC): $OUT"
fi

fresh
add 2 6 conclusion=failure
: >"$CASE/fail-latest"
run
if [ "$RC" -eq 0 ] && ! has "::warning::" && grep -q 'runs/2 (failure' <<<"$(last_line)" \
    && grep -q 'actions/runs/2/jobs -f filter=all' "$CASE/calls"; then
    pass "a run whose latest-attempt job view answers 502 is read through filter=all"
else
    fail "latest view 502 (rc=$RC): $OUT"
fi

fresh
add 2 60 finished=59 conclusion=failure
suites 2 plan=passed scope=lost
: >"$CASE/fail-issues"
run
if [ "$RC" -eq 1 ] && ! posted; then
    pass "a failed issue listing exits 1 before the re-run is asked for"
else
    fail "issue listing before re-run (rc=$RC): $OUT"
fi

# A run being re-run is unfinished, so the completed run before it is the
# newest completed one on the next pass. It must not be re-run as well.
fresh
add 1 80 finished=79 conclusion=failure
suites 1 plan=passed scope=lost
add 2 60 status=in_progress
run
if [ "$RC" -eq 0 ] && none reran dispatched && did created \
    && has "Not asking for a re-run of floor run 1: a floor run on main is queued or running."; then
    pass "no re-run while a floor run on main is in progress: the run before the one being re-run is left alone"
else
    fail "no re-run while in progress (rc=$RC, calls: $(cat "$CASE/calls")): $OUT"
fi

fresh
add 1 20
add 2 6 conclusion=failure
suites 2 plan=passed scope=lost
add 3 1 status=queued
run
if [ "$RC" -eq 0 ] && none reran dispatched created && has "The floor is current" \
    && has "Not asking for a re-run of floor run 2"; then
    pass "no re-run while a floor run on main is queued"
else
    fail "no re-run while queued (rc=$RC): $OUT"
fi

fresh
add 1 20
add 2 6 conclusion=failure
suites 2 plan=passed scope=passed
run
case "$(last_line)" in *"/runs/1 (success,"*) named=1 ;; *) named="" ;; esac
if [ "$RC" -eq 0 ] && [ -n "$named" ] && none reran dispatched created \
    && has "Not a verdict on main: https://github.com/owner/repo/actions/runs/2"; then
    pass "a failure run with no failed suite and none not run is neither counted nor re-run"
else
    fail "failure run, nothing failed or lost (rc=$RC): $OUT"
fi

# --- A cancelled run counts only when the verdict script calls it red --------

# GitHub ends a job at its time limit as cancelled, and so its run.
fresh
add 1 20
add 2 6 conclusion=cancelled
suites 2 plan=limit scope=passed
run
if [ "$RC" -eq 0 ] && has "The floor is current" && wrote_nothing \
    && grep -q 'runs/2 (cancelled, but red: plan, finished .*, 5h ago)' <<<"$(last_line)"; then
    pass "a cancelled run whose only problem is a job at its limit is main's current run, by its red verdict"
else
    fail "a cancelled run whose only problem is a job at its limit is passed over (rc=$RC): $OUT"
fi

fresh
add 1 60 finished=59
add 2 6 conclusion=cancelled
suites 2 "coordinate (1/4)=passed" "coordinate (2/4)=passed" "coordinate (3/4)=limit" "coordinate (4/4)=passed" scope=passed
issue 12
run
if [ "$RC" -eq 0 ] && did commented && did closed && none reran dispatched created \
    && grep -qF "runs/2 (cancelled, but red: coordinate, finished" "$CASE/commented"; then
    pass "a slice at its limit makes the run red too, and the missing-run issue closes on it"
else
    fail "slice at its limit (rc=$RC): $OUT"
fi

fresh
add 1 20
add 2 6 conclusion=cancelled
suites 2 plan=failed scope=passed
run
if [ "$RC" -eq 0 ] && wrote_nothing && grep -q 'runs/2 (cancelled, but red: plan' <<<"$(last_line)"; then
    pass "a run cancelled after every suite had answered, one of them failed, is red whoever cancelled it"
else
    fail "cancelled after a failure (rc=$RC): $OUT"
fi

fresh
add 1 60 finished=59
add 2 30 conclusion=cancelled
suites 2 plan=stopped scope=passed
issue 12
run
if [ "$RC" -eq 0 ] && grep -q 'runs/1 (success' <<<"$(last_line)" && did dispatched && none reran closed \
    && has "Not a verdict on main: https://github.com/owner/repo/actions/runs/2 (cancelled, attempt 1; failed: none; not run: plan)"; then
    pass "a run a person cancelled 40 minutes in doesn't count, isn't re-run and closes nothing"
else
    fail "a person's cancel (rc=$RC): $OUT"
fi

fresh
add 1 20
add 2 7 conclusion=cancelled finished=6
suites 2 plan=lost scope=lost
add 3 6 status=in_progress
run
if [ "$RC" -eq 0 ] && grep -q 'runs/1 (success' <<<"$(last_line)" && wrote_nothing \
    && has "Not a verdict on main: https://github.com/owner/repo/actions/runs/2 (cancelled"; then
    pass "a run cancelled before its jobs got a runner, as when a newer run replaces one, doesn't count"
else
    fail "cancelled before a runner (rc=$RC): $OUT"
fi

# No run is unfinished here, so only the rule against re-running a cancelled
# run holds the re-run back.
fresh
add 1 20
add 2 6 conclusion=cancelled
suites 2 plan=lost scope=passed
run
if [ "$RC" -eq 0 ] && grep -q 'runs/1 (success' <<<"$(last_line)" && wrote_nothing; then
    pass "a cancelled run that only lost jobs is not re-run, though a failure run would be"
else
    fail "no re-run of a cancelled run (rc=$RC): $OUT"
fi

fresh
add 1 20
add 2 6 conclusion=cancelled
suites 2 plan=limit scope=lost
run
if [ "$RC" -eq 0 ] && grep -q 'runs/1 (success' <<<"$(last_line)" && wrote_nothing \
    && has "failed: plan; not run: scope"; then
    pass "a job at its limit beside a suite not run: not main's current run, and no re-run"
else
    fail "limit beside lost (rc=$RC): $OUT"
fi

fresh
add 1 20
add 2 6 conclusion=cancelled
suites 2 plan=passed scope=passed
run
if [ "$RC" -eq 0 ] && grep -q 'runs/1 (success' <<<"$(last_line)" && wrote_nothing \
    && has "Not a verdict on main: https://github.com/owner/repo/actions/runs/2 (cancelled"; then
    pass "a cancelled run is never counted as green, though every suite passed"
else
    fail "cancelled, all passed (rc=$RC): $OUT"
fi

fresh
add 1 20
add 2 6 conclusion=cancelled
suites 2 plan=limit scope=passed
issue 12
: >"$CASE/fail-jobs"
run
if [ "$RC" -eq 1 ] && wrote_nothing && ! has "The floor is current" \
    && has "could not list the jobs of run 2" \
    && has "could not read floor run 2 (cancelled), so this check stopped"; then
    pass "a cancelled run whose jobs can't be read: exit 1, both named, and an older green run doesn't close the issue"
else
    fail "cancelled, jobs unreadable (rc=$RC): $OUT"
fi

# The suites job gets an id here, so the verdict script reads its annotations.
fresh
add 1 20
add 2 6 conclusion=cancelled
suites 2 plan=limit scope=passed
jq -c 'if .name == "suites" then . + {id: 21} else . end' "$CASE/jobs-2" >"$CASE/jobs-2.next" \
    && mv "$CASE/jobs-2.next" "$CASE/jobs-2"
: >"$CASE/notes-21"
issue 12
: >"$CASE/fail-annotations"
run
if [ "$RC" -eq 1 ] && wrote_nothing && ! has "The floor is current" \
    && has "could not read the annotations of run 2's suites job" \
    && has "could not read floor run 2 (cancelled), so this check stopped"; then
    pass "a cancelled run whose annotations can't be read: exit 1, both named, nothing closed"
else
    fail "cancelled, annotations unreadable (rc=$RC): $OUT"
fi

# A short failure at GitHub that isn't a 5xx, which the verdict script doesn't
# retry, is waited out here.
fresh
add 1 20
add 2 6 conclusion=cancelled
suites 2 plan=limit scope=passed
echo 1 >"$CASE/flaky-run"
run
if [ "$RC" -eq 0 ] && grep -q 'runs/2 (cancelled, but red: plan' <<<"$(last_line)"; then
    pass "a read of the run's attempt that fails once and then answers: the run counts, exit 0"
else
    fail "attempt read fails once (rc=$RC): $OUT"
fi

fresh
add 1 20
add 2 6 conclusion=failure
suites 2 plan=failed scope=passed
jq -c 'if .name == "suites" then . + {id: 21} else . end' "$CASE/jobs-2" >"$CASE/jobs-2.next" \
    && mv "$CASE/jobs-2.next" "$CASE/jobs-2"
: >"$CASE/notes-21"
echo 2 >"$CASE/flaky-annotations"
run WATCHDOG_READ_DELAYS=
if [ "$RC" -eq 0 ] && grep -q 'runs/2 (failure' <<<"$(last_line)" \
    && [ "$(tr '\n' ' ' <"$CASE/slept")" = "15 45 " ]; then
    pass "a read of the annotations that fails twice and then answers, 15 and 45 seconds apart: the run counts, exit 0"
else
    fail "annotations read fails twice (rc=$RC): $OUT"
fi

fresh
add 1 20
add 2 6 conclusion=failure
suites 2 plan=failed scope=passed
issue 12
echo 99 >"$CASE/flaky-run"
run
if [ "$RC" -eq 1 ] && wrote_nothing && ! has "The floor is current" \
    && [ "$(cat "$CASE/flaky-run")" = 96 ] \
    && has "could not read floor run 2 (failure), so this check stopped and wrote nothing. That doesn't mean the floor failed." \
    && has "re-running this check is enough. Last error: gh: connection reset by peer macos-floor-verdict: could not read run 2" \
    && has "Run: https://github.com/owner/repo/actions/runs/2"; then
    pass "a read that fails in all three tries: exit 1, nothing written, and the message says that doesn't mean the floor failed"
else
    fail "attempt read always fails (rc=$RC): $OUT"
fi

fresh
add 1 11
run WATCHDOG_READ_DELAYS="15 soon"
if [ "$RC" -eq 2 ] && has "WATCHDOG_READ_DELAYS is not a list of seconds"; then
    pass "a delay that isn't a number is refused with exit 2"
else
    fail "bad delays (rc=$RC): $OUT"
fi

# 36 hours after it finished, no answer about a run could make the floor
# current, so one that never becomes readable can't stop the watchdog for good.
fresh
add 1 60 finished=59
add 2 38 finished=36 conclusion=cancelled
suites 2 plan=limit scope=passed
issue 12
: >"$CASE/fail-jobs"
run
if [ "$RC" -eq 0 ] && did dispatched && did commented && none closed reran \
    && [ "$(grep -c 'actions/runs/2/jobs' "$CASE/calls")" = 8 ] \
    && has "::warning::could not read floor run 2 (cancelled); skipping it"; then
    pass "an unreadable run that finished 36h ago is skipped with a warning: the stale rules go on, and nothing is closed"
else
    fail "unreadable, 36h (rc=$RC): $OUT"
fi

fresh
add 1 60 finished=59
add 2 37 finished=35 conclusion=cancelled
suites 2 plan=limit scope=passed
: >"$CASE/fail-jobs"
run
if [ "$RC" -eq 1 ] && wrote_nothing; then
    pass "an unreadable run that finished 35h ago dispatches no replacement"
else
    fail "unreadable, 35h (rc=$RC): $OUT"
fi

# --- --push-failures: the macOS jobs of main's push runs ----------------------

# push <id> <created hours ago> <workflow id> <conclusion> [attempt]: one push
# run on main as the API lists it, replacing the run of that id. The commit is
# the id padded to 40 characters. A conclusion of `running` is a run not ended.
push() {
    local rec
    rec=$(jq -n -c --argjson id "$1" --arg at "$(iso "$2")" --argjson w "$3" --arg c "$4" --argjson a "${5:-1}" \
        --arg e "${PUSH_EVENT:-push}" --arg b "${PUSH_BRANCH:-main}" \
        '{id: $id, event: $e, head_branch: $b, run_attempt: $a, head_sha: ("c" * (40 - ($id | tostring | length)) + ($id | tostring)),
          workflow_id: $w, name: "Workflow \($w)", created_at: $at,
          status: (if $c == "running" then "in_progress" else "completed" end),
          conclusion: (if $c == "running" then null else $c end),
          html_url: "https://github.com/owner/repo/actions/runs/\($id)"}')
    touch "$CASE/push"
    jq -c --argjson id "$1" 'select(.id != $id)' "$CASE/push" >"$CASE/push.next"
    printf '%s\n' "$rec" >>"$CASE/push.next"
    mv "$CASE/push.next" "$CASE/push"
}

# job <run id> <name> <conclusion> [linux|norunner|attempt=<n>|ran=<n>|note=<text>]...:
# one job of a run, macOS and on a runner unless told otherwise. Its id is the
# run's followed by its place in the run, and note= is an annotation on it.
# ran= is the attempt it really ran in, when a re-run left it alone: GitHub
# lists it again under the new attempt, with a new id and its old times.
job() {
    local run=$1 name=$2 conclusion=$3 label=macos-latest runner="GitHub Actions 3" attempt=1 ran="" note="" kv id; shift 3
    for kv in "$@"; do
        case "$kv" in
            linux) label=ubuntu-latest ;;
            norunner) runner="" ;;
            attempt=*) attempt=${kv#attempt=} ;;
            ran=*) ran=${kv#ran=} ;;
            note=*) note=${kv#note=} ;;
        esac
    done
    touch "$CASE/jobs-$run"
    id="$run$(($(wc -l <"$CASE/jobs-$run") + 1))"
    jq -n -c --argjson id "$id" --arg n "$name" --arg c "$conclusion" --arg l "$label" --arg r "$runner" \
        --argjson a "$attempt" --arg run "$run" --arg at "2026-01-01T0${ran:-$attempt}:00:00Z" \
        '{id: $id, name: $n, conclusion: $c, status: "completed", labels: [$l], runner_name: $r, run_attempt: $a,
          started_at: $at, completed_at: $at,
          html_url: "https://github.com/owner/repo/actions/runs/\($run)/job/\($id)"}' >>"$CASE/jobs-$run"
    : >"$CASE/notes-$id"
    if [ -n "$note" ]; then jq -n -c --arg m "$note" '{message: $m}' >"$CASE/notes-$id"; fi
}

pass_over() { # pass_over [VAR=value...]: one --push-failures pass over $CASE
    rm -f "$CASE/created" "$CASE/commented" "$CASE/patched" "$CASE/closed" "$CASE/calls"
    RC=0
    OUT=$(env PATH="$T/bin:$PATH" STUB_DIR="$CASE" GITHUB_REPOSITORY=owner/repo \
        WATCHDOG_NOW=$NOW "$@" bash "$SCRIPT" --push-failures 2>&1) || RC=$?
}
keep() { # keep [open|closed]: the issue the last pass wrote, as the next lists it
    local f="$CASE/patched"
    [ -f "$CASE/created" ] && f="$CASE/created"
    jq -n -c --rawfile b "$f" --arg s "${1:-open}" \
        '{number: 50, title: "CI: a macOS job failed on main", state: $s, body: $b}' >"$CASE/issues"
}
entries() { # entries <file>: how many entries the issue text lists
    grep -c '^- ' "$CASE/$1"
}
quiet() { none created commented patched closed; }

TIMED_OUT="note=The job has exceeded the maximum execution time of 40m0s"
CANCELLED="note=The run was canceled by @someone."

fresh
push 101 5 7 failure
job 101 linux-suite success linux
job 101 "suite (macos-latest)" failure
pass_over
if [ "$RC" -eq 0 ] && did created && [ "$(entries created)" = 1 ] \
    && grep -qF '`Workflow 7` / `suite (macos-latest)` [failed](https://github.com/owner/repo/actions/runs/101/job/1012)' "$CASE/created" \
    && grep -qF "https://github.com/owner/repo/commit/$(printf 'c%.0s' $(seq 37))101)" "$CASE/created"; then
    pass "push failures: a macOS job that failed after every Linux job passed files the issue, with commit, workflow, job and link"
else
    fail "push failures, late failure (rc=$RC): $OUT"
fi

fresh
push 101 5 7 failure
job 101 only-macos failure
pass_over
if [ "$RC" -eq 0 ] && did created && grep -qF '`Workflow 7` / `only-macos`' "$CASE/created"; then
    pass "push failures: a workflow with only macOS jobs is reported the same way"
else
    fail "push failures, macOS-only workflow (rc=$RC): $OUT"
fi

fresh
push 101 5 7 failure
job 101 linux-suite failure linux
job 101 "suite (macos-latest)" success
pass_over
if [ "$RC" -eq 0 ] && quiet && has "0 new failure(s), 0 open"; then
    pass "push failures: a failed Linux job is left to main-job-watch"
else
    fail "push failures, Linux failure (rc=$RC): $OUT"
fi

fresh
push 101 5 7 failure
job 101 suite failure
pass_over
keep
pass_over
if [ "$RC" -eq 0 ] && quiet && has "0 new failure(s), 1 open" && ! grep -q "/actions/runs/101/jobs" "$CASE/calls"; then
    pass "push failures: the next pass neither reports a recorded failure again nor reads its jobs again"
else
    fail "push failures, reported once (rc=$RC, calls: $(cat "$CASE/calls")): $OUT"
fi

fresh
push 101 5 7 failure
job 101 suite failure
job 101 other failure
pass_over
keep
push 101 5 7 failure 2
job 101 suite success attempt=2
job 101 other failure attempt=2
pass_over
if [ "$RC" -eq 0 ] && did patched && none closed && [ "$(entries patched)" = 1 ] \
    && grep -qF '/ `other` [failed]' "$CASE/patched" && grep -qF "attempt 2" "$CASE/patched" \
    && did commented && grep -qE '`suite` passed on a re-run: \[the job that passed\]\(.*runs/101/job/' "$CASE/commented"; then
    pass "push failures: a job a re-run turned green comes off with a link to the pass, and one that failed again stays"
else
    fail "push failures, partial re-run (rc=$RC): $OUT"
fi
keep
push 101 5 7 success 3
job 101 other success attempt=3
pass_over
if [ "$RC" -eq 0 ] && did closed && did commented && [ "$(entries patched)" = 0 ]; then
    pass "push failures: the issue closes once a re-run has turned every job green"
else
    fail "push failures, re-run passes (rc=$RC): $OUT"
fi

fresh
push 101 5 7 failure
job 101 suite failure
pass_over
keep
push 101 5 7 running 2
pass_over
if [ "$RC" -eq 0 ] && quiet && has "0 new failure(s), 1 open"; then
    pass "push failures: an entry stays while its re-run is still going"
else
    fail "push failures, re-run going (rc=$RC): $OUT"
fi

# Someone re-runs only the Linux job, twice, with a pass while each re-run goes.
fresh
push 101 5 7 failure
job 101 linux-suite failure linux
job 101 suite failure
pass_over
keep
again=""
for n in 2 3; do
    push 101 5 7 running "$n"
    pass_over
    { [ "$RC" -eq 0 ] && none created commented closed; } || again="$again going-$n"
    [ -f "$CASE/patched" ] && keep
    push 101 5 7 failure "$n"
    job 101 linux-suite failure linux attempt="$n"
    job 101 suite failure attempt="$n" ran=1
    pass_over
    { [ "$RC" -eq 0 ] && none created commented closed && has "0 new failure(s), 1 open"; } || again="$again ended-$n"
    [ -f "$CASE/patched" ] && keep
done
if [ -z "$again" ]; then
    pass "push failures: a failure the re-runs left alone isn't reported again"
else
    fail "push failures, re-run of another job (again:$again): $OUT"
fi
jq -c '.state = "closed"' "$CASE/issues" >"$CASE/issues.next"
mv "$CASE/issues.next" "$CASE/issues"
push 101 5 7 failure 4
job 101 suite failure attempt=4 ran=1
pass_over
if [ "$RC" -eq 0 ] && quiet; then
    pass "push failures: nor filed again when the issue was closed by hand"
else
    fail "push failures, re-run of another job, closed (rc=$RC): $OUT"
fi

fresh
push 101 5 7 failure 2
job 101 suite failure
job 101 suite failure attempt=2 ran=1
pass_over
if [ "$RC" -eq 0 ] && did created && [ "$(entries created)" = 1 ] && grep -qF "job/1011) at" "$CASE/created" \
    && grep -qF "attempt 1" "$CASE/created"; then
    pass "push failures: a first read after such a re-run reports the failure, with the attempt it ran in"
else
    fail "push failures, first read after a re-run (rc=$RC): $OUT"
fi
keep
push 101 5 7 failure 3
job 101 suite failure attempt=3 ran=1
pass_over
if [ "$RC" -eq 0 ] && none created commented closed && has "0 new failure(s), 1 open"; then
    pass "push failures: and the next such re-run doesn't report it again"
else
    fail "push failures, second read after a re-run (rc=$RC): $OUT"
fi
keep_from=$CASE
fresh
cp "$keep_from/issues" "$CASE/issues"
push 101 5 7 failure 3
job 101 suite failure
job 101 suite failure attempt=3
pass_over
if [ "$RC" -eq 0 ] && did commented && grep -qF "attempt 3" "$CASE/patched"; then
    pass "push failures: a job the re-run did run, and that failed again, is a new failure"
else
    fail "push failures, failed again (rc=$RC): $OUT"
fi

fresh
push 101 9 7 failure
job 101 suite failure
pass_over
keep
push 102 6 7 success
job 102 suite success
pass_over
if [ "$RC" -eq 0 ] && did closed && has '`suite` passed on commit `ccccccccc`' \
    && grep -qE '`ccccccccc`: \[the job that passed\]\(.*runs/102/job/' "$CASE/commented"; then
    pass "push failures: an entry comes off when the job passes at a newer commit, with no re-run"
else
    fail "push failures, newer commit (rc=$RC): $OUT"
fi

fresh
push 100 12 7 success
job 100 suite success
push 101 9 7 failure
job 101 suite failure
push 102 6 7 success
job 102 suite skipped
push 103 5 7 success
job 103 other success
push 104 4 8 success
job 104 suite success
pass_over
keep
pass_over
if [ "$RC" -eq 0 ] && quiet && has "1 open"; then
    pass "push failures: an older commit, a skipped job, a run without the job and another workflow's job of that name don't clear an entry"
else
    fail "push failures, not a pass (rc=$RC): $OUT"
fi

fresh
push 101 5 7 failure
job 101 suite failure
pass_over
keep
pass_over WATCHDOG_NOW=$((NOW + 40 * 86400))
if [ "$RC" -eq 0 ] && quiet && has "0 new failure(s), 1 open"; then
    pass "push failures: 40 days later, with no newer run, the entry is still there: age alone never removes it"
else
    fail "push failures, age (rc=$RC): $OUT"
fi

fresh
push 101 9 7 failure
job 101 suite failure
pass_over
keep
push 102 6 7 failure
job 102 suite failure
pass_over
if [ "$RC" -eq 0 ] && did commented && none created closed && [ "$(entries patched)" = 1 ] \
    && grep -qF "runs/102" "$CASE/patched" && grep -qF "runs/102" "$CASE/commented" \
    && ! grep -qF "runs/101" "$CASE/commented"; then
    pass "push failures: a new failure comments on the open issue, and the job's one entry names the latest"
else
    fail "push failures, second failure (rc=$RC): $OUT"
fi

fresh
push 101 9 7 failure
job 101 suite failure
push 102 6 7 success
job 102 suite success
pass_over
if [ "$RC" -eq 0 ] && did created && [ "$(entries created)" = 1 ]; then
    pass "push failures: a failure found after a newer commit already passed is still reported once"
else
    fail "push failures, already passed (rc=$RC): $OUT"
fi
keep
pass_over
if [ "$RC" -eq 0 ] && did closed; then
    pass "push failures: and the next pass clears it"
else
    fail "push failures, cleared next pass (rc=$RC): $OUT"
fi
keep open
pass_over
if [ "$RC" -eq 0 ] && did closed && did commented && grep -qF "No entry is left. Closing" "$CASE/commented"; then
    pass "push failures: an issue reopened with no entry left is closed again with a comment saying why"
else
    fail "push failures, reopened (rc=$RC): $OUT"
fi

fresh
push 101 9 7 failure
job 101 first failure
job 101 second failure
pass_over
keep
push 102 6 7 success
job 102 first success
pass_over
if [ "$RC" -eq 0 ] && did commented && none created closed && [ "$(entries patched)" = 1 ] \
    && [ "$(entries commented)" = 1 ] && grep -qE '`first` passed on commit .*runs/102/job/1021\)' "$CASE/commented"; then
    pass "push failures: with nothing new, an entry that comes off is commented with its link, and the other stays"
else
    fail "push failures, one of two cleared (rc=$RC): $OUT"
fi

fresh
push 102 6 7 failure
job 102 suite failure
pass_over
keep
push 101 9 7 failure
job 101 suite failure
push 103 3 7 success
job 103 suite success
pass_over
if [ "$RC" -eq 0 ] && did closed && grep -qF "[failed](https://github.com/owner/repo/actions/runs/101/job/" "$CASE/commented" \
    && grep -qE '`suite` passed on commit .*runs/103/job/' "$CASE/commented"; then
    pass "push failures: an older commit's late failure is commented beside the newer pass that closes the issue"
else
    fail "push failures, late and already passed (rc=$RC): $OUT"
fi

fresh
push 101 9 7 failure
job 101 first failure
push 102 6 7 failure
job 102 second failure
pass_over
keep
push 101 9 7 success 2
job 101 first success attempt=2
job 101 second success attempt=2
pass_over
if [ "$RC" -eq 0 ] && none closed && [ "$(entries patched)" = 1 ] && grep -qF '/ `second` [failed]' "$CASE/patched"; then
    pass "push failures: a re-run of an older commit doesn't clear a job that failed at a newer one"
else
    fail "push failures, older re-run (rc=$RC): $OUT"
fi

fresh
push 101 9 7 failure
job 101 first failure
pass_over
keep
push 102 6 7 cancelled
job 102 late failure
push 103 3 7 success
job 103 first success
job 103 late success
pass_over
if [ "$RC" -eq 0 ] && did commented && none closed && [ "$(entries patched)" = 1 ] \
    && grep -qF '/ `late` [failed]' "$CASE/patched" && has '`first` passed on commit' \
    && grep -qE '`first` passed on commit .*runs/103/job/' "$CASE/commented"; then
    pass "push failures: a new failure stays listed for the pass that reports it, beside an entry that comes off"
else
    fail "push failures, new beside cleared (rc=$RC): $OUT"
fi

fresh
push 101 5 7 cancelled
job 101 suite cancelled "$CANCELLED"
job 101 queued cancelled norunner
pass_over
if [ "$RC" -eq 0 ] && quiet && has "Cancelled, or never given a runner; not failures:" \
    && has '`Workflow 7` / `suite`' && has '`Workflow 7` / `queued`'; then
    pass "push failures: cancelled macOS jobs are named apart and file nothing"
else
    fail "push failures, cancelled (rc=$RC): $OUT"
fi

fresh
push 101 5 7 cancelled
job 101 suite cancelled "$TIMED_OUT"
pass_over
if [ "$RC" -eq 0 ] && did created && grep -qF '/ `suite` [hit its time limit]' "$CASE/created"; then
    pass "push failures: a job that hit its time limit is a failure, though GitHub ends it as cancelled"
else
    fail "push failures, time limit (rc=$RC): $OUT"
fi

fresh
push 101 9 7 failure
job 101 suite failure
pass_over
keep
push 102 6 7 failure
job 102 suite cancelled "$CANCELLED"
job 102 other failure
job 102 lost failure norunner
pass_over
if [ "$RC" -eq 0 ] && did commented && [ "$(entries patched)" = 2 ] \
    && [ "$(sed -n '/^Cancelled, or never/,$p' "$CASE/commented" | grep -c '^- ')" = 2 ] \
    && [ "$(sed '/^Cancelled, or never/,$d' "$CASE/commented" | grep -c '^- ')" = 1 ]; then
    pass "push failures: a comment lists the cancelled job, and one that never got a runner, apart from the failed one"
else
    fail "push failures, cancelled beside failed (rc=$RC): $OUT"
fi

fresh
push 101 5 7 failure
job 101 suite failure
pass_over
keep closed
pass_over
if [ "$RC" -eq 0 ] && quiet; then
    pass "push failures: a failure on an issue someone closed isn't filed again"
else
    fail "push failures, closed by hand (rc=$RC): $OUT"
fi
push 102 2 7 failure
job 102 suite failure
pass_over
if [ "$RC" -eq 0 ] && did created && [ "$(entries created)" = 1 ] && grep -qF "runs/102" "$CASE/created"; then
    pass "push failures: a later failure opens a new issue, without the closed one's entries"
else
    fail "push failures, new after closed (rc=$RC): $OUT"
fi

fresh
push 101 5 7 failure
job 101 'a --> b' failure
pass_over
keep
pass_over
if [ "$RC" -eq 0 ] && quiet && has "1 open"; then
    pass "push failures: a job name holding --> doesn't cut the record short"
else
    fail "push failures, job name (rc=$RC): $OUT"
fi

fresh
push 101 5 7 failure
job 101 suite failure
pass_over WATCHDOG_DRY_RUN=1
if [ "$RC" -eq 0 ] && quiet && ! posted && has "Dry run: would write" && has '/ `suite` [failed]'; then
    pass "push failures: a dry run prints the issue and writes nothing"
else
    fail "push failures, dry run (rc=$RC): $OUT"
fi

fresh
push 101 5 7 failure
job 101 suite timed_out
push 102 47 8 failure
job 102 inside failure
push 103 49 8 failure
job 103 outside failure
pass_over
if [ "$RC" -eq 0 ] && did created && [ "$(entries created)" = 2 ] && grep -qF '/ `suite` [hit its time limit]' "$CASE/created" \
    && grep -qF '/ `inside` [failed]' "$CASE/created"; then
    pass "push failures: timed_out is a failure, and a first pass looks back 48 hours"
else
    fail "push failures, look-back (rc=$RC): $OUT"
fi

fresh
push 101 60 7 failure
job 101 suite failure
jq -n -c '{number: 50, title: "CI: a macOS job failed on main", state: "open", body: "edited by hand"}' >"$CASE/issues"
pass_over
if [ "$RC" -eq 0 ] && quiet && has "::warning::could not read the record in #50's body"; then
    pass "push failures: an open issue whose record is gone is left open, with a warning"
else
    fail "push failures, record gone (rc=$RC): $OUT"
fi
push 102 5 7 failure
job 102 suite failure
pass_over
if [ "$RC" -eq 0 ] && did commented && none created closed && [ "$(entries patched)" = 1 ]; then
    pass "push failures: and the next failure is commented there and writes the record again"
else
    fail "push failures, record rewritten (rc=$RC): $OUT"
fi

for call in push-list issues create; do
    fresh
    push 101 5 7 failure
    job 101 suite failure
    : >"$CASE/fail-$call"
    pass_over
    if [ "$RC" -eq 1 ] && quiet; then
        pass "push failures: a refused $call call exits 1"
    else
        fail "push failures, $call refused (rc=$RC): $OUT"
    fi
done

for call in jobs annotations; do
    fresh
    push 101 5 7 cancelled
    job 101 suite cancelled "$TIMED_OUT"
    : >"$CASE/fail-$call"
    pass_over
    first=$RC
    if quiet && has "::warning::could not read the jobs of run 101"; then first="$first quiet"; fi
    rm "$CASE/fail-$call"
    pass_over
    if [ "$first" = "0 quiet" ] && did created; then
        pass "push failures: a run whose $call can't be read is a warning, and the next pass reports it"
    else
        fail "push failures, $call refused (first: $first, rc=$RC): $OUT"
    fi
done

fresh
push 101 9 7 failure
job 101 suite failure
pass_over
keep
push 102 6 7 success
job 102 suite success
: >"$CASE/fail-workflow-runs"
pass_over
if [ "$RC" -eq 0 ] && quiet && has "its entries stay as they are"; then
    pass "push failures: entries stay when the workflow's runs can't be listed"
else
    fail "push failures, workflow runs refused (rc=$RC): $OUT"
fi

# --- The two jobs the skill gate stands in for on main ---

# The lines of a log the watchdog reads, each printed by the statement of the
# script that prints it: a line reworded there turns the cases below red.
FLOOR="$SCRIPT_DIR/check-bash-floor.sh"
CHECK_SKILL="$SCRIPT_DIR/check-skill.sh"
printed() { # printed <file> <text of its echo>: that echo statement, alone
    local line
    line=$(grep -F -- "echo \"$2" "$1")
    if [ "$(printf '%s\n' "$line" | grep -c .)" != 1 ]; then
        echo "FAIL: $1 has no single line that prints: $2" >&2
        exit 1
    fi
    line="echo ${line#*echo }"
    printf '%s\n' "${line%% ;;}"
}
L_START=$(printed "$FLOOR" '--- bash 3.2 (') || exit 1
L_DECLARED=$(printed "$FLOOR" 'check-bash-floor: $suite: $script: self-skipped (declared)') || exit 1
L_GH=$(printed "$FLOOR" 'check-bash-floor: $suite: $script exited $rc and reached the real gh') || exit 1
L_RAN=$(printed "$FLOOR" 'check-bash-floor: $suite: ran $ran of $listed listed harnesses (slice') || exit 1
L_OK=$(printed "$CHECK_SKILL" 'ok: bash ${suites[$NEXT]}') || exit 1
L_SKIP=$(grep -F 'declared) echo "skip: bash' "$CHECK_SKILL") || exit 1
L_SKIP=${L_SKIP#*declared) }
L_SKIP=${L_SKIP%% ;;}
suite_run_clean() { printf '%s' "$1"; }
stamp() { sed 's/^/2026-10-22T01:29:27.8877720Z /'; }

# job_id <run>: the id job() gave the last job of a run
job_id() { echo "$1$(($(wc -l <"$CASE/jobs-$1")))"; }
# floor_log <run> [ran=<n>] [listed=<n>] [noend] [declared:|gh:]<suite>...: the
# log of the run's last job, one of the two on the bash floor
# shellcheck disable=SC2034 # read by the statements above, through eval
floor_log() {
    local run=$1 suite=work-on label=/bin/bash script why="a tool it needs is not on PATH" rc=1 a
    local ran=0 listed="" total=75 SUITE_SLICE=1/2 end=1 forced=""; shift
    {
        for a in "$@"; do
            case "$a" in
                ran=*) forced=${a#ran=}; continue ;;
                listed=*) listed=${a#listed=}; continue ;;
                noend) end=0; continue ;;
            esac
            script=${a#gh:}
            script=${script#declared:}
            ran=$((ran + 1))
            eval "$L_START"
            echo "  FAIL: something in $script"
            case "$a" in declared:*|gh:declared:*) eval "$L_DECLARED" ;; esac
            case "$a" in gh:*) eval "$L_GH" ;; esac
        done
        listed=${listed:-$ran}
        ran=${forced:-$ran}
        [ "$end" = 0 ] || eval "$L_RAN"
    } | stamp >"$CASE/log-$(job_id "$run")"
}
# gate_log <run> [skip:]<suite>...: the log of the run's last job, a gate slice
# shellcheck disable=SC2034
gate_log() {
    local run=$1 suites NEXT=0 reason="yq not on PATH" a; shift
    {
        echo "check-skill: work-on, load 3"
        for a in "$@"; do
            suites=("${a#skip:}")
            case "$a" in skip:*) eval "$L_SKIP" ;; *) eval "$L_OK" ;; esac
        done
    } | stamp >"$CASE/log-$(job_id "$run")"
}
# gate <run> <hours ago> <suite>...: a green gate run on main with one slice on
# macOS that passed the suites, beside a Linux one
gate() {
    local run=$1; push "$run" "$2" 99 success; shift 2
    job "$run" "skill-gate-suites (ubuntu-latest, 1)" success linux
    job "$run" "skill-gate-suites (macos-latest, 1)" success
    gate_log "$run" "$@"
}
A=skills/work-on/scripts/a_test.sh
B=skills/work-on/scripts/b_test.sh
JOB="test-work-on-scripts (1)"
# failed <suite>...: a recorded failure of JOB in run 101, its log as given
failed() {
    fresh
    push 101 9 7 failure
    job 101 "$JOB" failure
    floor_log 101 "$@"
    pass_over
    keep
}
stays() { # stays <what> [text the pass prints]: exit 0, the entry still open
    if [ "$RC" -eq 0 ] && none closed && none commented && has "0 new failure(s), 1 open" \
        && ! grep -q '^Passed since' <<<"$OUT" && has "${2:-1 open}"; then
        pass "skill gate: $1"
    else
        fail "skill gate: $1 (rc=$RC): $OUT"
    fi
}
clears() { # clears <what> <gate run>: the entry comes off, with that run's link
    if [ "$RC" -eq 0 ] && did closed && did commented && [ "$(entries patched)" = 0 ] \
        && grep -qF "passed in the skill gate at commit \`ccccccccc\`: [the run that passed](https://github.com/owner/repo/actions/runs/$2)" "$CASE/commented"; then
        pass "skill gate: $1"
    else
        fail "skill gate: $1 (rc=$RC): $OUT"
    fi
}

failed "$A" "$B"
gate 102 6 "$A" "$B"
pass_over
clears "an entry comes off when a green gate run passed every suite the failed job ran, and the comment links that run" 102

# The gate's run of the failing push: the same suites, failed and passed.
failed "$A" "$B"
gate 102 9 "$A" "$B"
echo identical >"$CASE/compare-102"
pass_over
stays "a gate run at the failing commit itself doesn't clear: nothing was fixed"
if grep -q '/compare/' "$CASE/calls"; then
    pass "  ... and that run was among those the pass compared"
else
    fail "skill gate: the run at the failing commit was never compared: $(cat "$CASE/calls")"
fi
gate 103 5 "$A" "$B"
pass_over
clears "  ... and one at a newer commit does" 103

JOB="test-coordinate-scripts (2)"
WRAPPED=skills/coordinate/legacy-import/legacy-import_test.sh
WRAPPER=skills/coordinate/scripts/legacy-import_test.sh
failed "$WRAPPED"
gate 102 6 "$WRAPPER"
pass_over
clears "  ... and for test-coordinate-scripts, whose legacy-import suite the gate runs through its wrapper" 102
failed "$WRAPPED"
gate 102 6 "$A"
pass_over
stays "  ... but not when the gate ran neither"
if grep -qF "\"wrapped\": {\"$WRAPPED\":" "$SCRIPT_DIR/check-ci-layout.sh" \
    && [ "$(grep -A1 -F '"wrapped": {"' "$SCRIPT_DIR/check-ci-layout.sh" | grep -cF "\"$WRAPPER\"")" = 1 ] \
    && [ "$(grep -cE '"wrapped": \{"|_test\.sh":$' "$SCRIPT_DIR/check-ci-layout.sh")" = 1 ] \
    && grep -qxF "WRAPPED_SUITE=$WRAPPED" "$SCRIPT" && grep -qxF "SUITE_WRAPPER=$WRAPPER" "$SCRIPT"; then
    pass "skill gate: the wrapped suite is the one pair check-ci-layout.sh knows"
else
    fail "skill gate: the wrapped suites in check-ci-layout.sh and the watchdog differ"
fi
failed "$WRAPPED" scripts/lib/squash-message_test.sh
gate 102 6 "$WRAPPER"
pass_over
stays "a slice that ran scripts/lib/squash-message_test.sh, which the gate doesn't run, stays" "squash-message_test.sh; its entry stays"

JOB="test-work-on-scripts (1)"
failed "$A" "$B"
gate 102 6 "$A"
pass_over
stays "an entry stays when the gate didn't run one of the job's suites, and the pass names it" "among them $B"

failed "$A" "$B"
gate 102 6 "$A" "skip:$B"
pass_over
stays "a suite the gate skipped hasn't passed" "among them $B"
failed "$A" "$B"
gate 102 6 "$A" "$B" "skip:$B"
pass_over
stays "  ... nor has one it skipped in one place and passed in another" "among them $B"

failed "$A" "$B"
gate 102 6 "$A"
gate 103 5 "$B"
pass_over
stays "two gate runs with half the suites each don't add up"

failed "$A" "$B"
gate 102 6 "$A"
job 102 "skill-gate-suites (macos-latest, 2)" success
gate_log 102 "$B"
pass_over
clears "the slices of one gate run do" 102

failed "$A" "$B"
gate 102 6 "$A"
job 102 "skill-gate-suites (ubuntu-latest, 2)" success linux
gate_log 102 "$B"
job 102 test-check-skill success
gate_log 102 "$B"
pass_over
stays "a pass on Linux, or printed by another macOS job, doesn't count" "among them $B"

failed "skills/work-on/scripts/a_test.sh"
gate 102 6 skills/other/scripts/a_test.sh
pass_over
stays "a suite of the same name in another folder doesn't count"

for ended in failure cancelled skipped running; do
    failed "$A"
    gate 102 6 "$A"
    push 102 6 99 "$ended"
    # What a red or cancelled run reports about its own macOS jobs isn't
    # this case's subject.
    job 102 "skill-gate (macos-latest)" skipped
    pass_over
    stays "a gate run that ended $ended doesn't clear, whatever its suites did"
done

for ended in failure cancelled skipped; do
    failed "$A"
    push 102 6 99 success
    job 102 "skill-gate-suites (macos-latest, 1)" "$ended"
    gate_log 102 "$A"
    pass_over
    stays "a macOS job of the gate that ended $ended doesn't clear, though its run is green" "among them $A"
done

failed "$A"
PUSH_EVENT=pull_request gate 102 6 "$A"
pass_over
stays "a pull request's gate run doesn't clear, whatever commit it is at"
failed "$A"
PUSH_BRANCH=other gate 102 6 "$A"
pass_over
stays "  ... nor does a push run on another branch"

for how in behind diverged; do
    failed "$A"
    gate 102 6 "$A"
    echo "$how" >"$CASE/compare-102"
    pass_over
    stays "a gate run at a commit that is $how doesn't clear"
done

failed "$A"
gate 100 12 "$A"
pass_over
stays "a gate run from before the failing push doesn't clear"

failed "declared:$B" "$A"
gate 102 6 "$A"
pass_over
clears "a suite the failed job skipped as declared needs no pass" 102
failed "gh:declared:$B" "$A"
gate 102 6 "$A"
pass_over
stays "  ... unless the guard on gh failed it all the same" "among them $B"
failed "declared:$A"
gate 102 6 "$A"
pass_over
stays "a job that only skipped names no suite that failed" "names no suite that can have failed"

failed noend "$A"
gate 102 6 "$A" "$B"
pass_over
stays "a job that stopped before the end of its list stays, and the pass says why" "::warning::can't tell which suites $JOB ran: its log has no line"
failed listed=2 "$A"
gate 102 6 "$A" "$B"
pass_over
stays "  ... and one that ran fewer suites than its list has" "it ran 1 of its 2 listed suites"
failed ran=2 listed=2 "$A"
gate 102 6 "$A" "$B"
pass_over
stays "  ... and one whose log names fewer suites than it says it ran" "names 1 suites and says it ran 2"

failed "$A"
gate 102 6 "$A"
sed 's/ok: bash/passed: bash/' "$CASE/log-1022" >"$CASE/log" && mv "$CASE/log" "$CASE/log-1022"
pass_over
stays "a gate log with its result lines reworded clears nothing, and the pass names the suite it misses" "among them $A"
failed "$A"
gate 102 6 "$A"
sed 's/--- bash 3.2/=== bash 3.2/' "$CASE/log-1011" >"$CASE/log" && mv "$CASE/log" "$CASE/log-1011"
pass_over
stays "  ... and so does a failed job's log" "names 0 suites"

for call in gate-runs compare log-1011 log-1022; do
    failed "$A"
    gate 102 6 "$A"
    : >"$CASE/fail-$call"
    pass_over
    stays "an entry stays when the read of $call fails: a warning, exit 0" "::warning::"
    rm "$CASE/fail-$call"
    pass_over
    clears "  ... and the next pass, which can read it, clears it" 102
done
failed "$A"
gate 102 6 "$A"
echo maybe >"$CASE/compare-102"
pass_over
stays "an answer to the comparison that isn't known is no answer" "::warning::could not tell whether"
failed "$A"
gate 102 6 "$A"
: >"$CASE/fail-jobs"
pass_over
stays "an entry stays when the gate run's jobs can't be read" "::warning::could not read the jobs or logs"
failed "$A"
gate 102 6 "$A"
pass_over WATCHDOG_GATE_SECONDS=0
stays "past its time the pass reads nothing of the gate's, says so and exits 0" "::warning::no time left to read"
if ! has "could not list" && ! grep -q 'check-skill-gate' "$CASE/calls"; then
    pass "  ... and doesn't call it a failed read"
else
    fail "skill gate: past its time (calls: $(cat "$CASE/calls")): $OUT"
fi
# Time that runs out in the middle: the comparison never comes back.
mkdir "$T/late" || exit 1
cat >"$T/late/timeout" <<'TIMEOUT'
#!/usr/bin/env bash
shift
case "$*" in
    */compare/*) /bin/sleep 11; exit 124 ;;
esac
exec "$@"
TIMEOUT
chmod +x "$T/late/timeout" || exit 1
failed "$A"
gate 102 6 "$A"
gate 103 5 "$A"
pass_over PATH="$T/late:$T/bin:$PATH" WATCHDOG_GATE_SECONDS=10
stays "time that runs out between two gate runs keeps the entry" "::warning::no time left to read"
if [ "$(grep -c '::warning::' <<<"$OUT")" = 1 ]; then
    pass "  ... and is said once"
else
    fail "skill gate: time that ran out isn't said once: $OUT"
fi

# Each read of the gate's is cut off by timeout, where the host has it.
mkdir "$T/timed" || exit 1
cat >"$T/timed/timeout" <<'TIMEOUT'
#!/usr/bin/env bash
echo "$*" >>"$STUB_DIR/timed"
shift
exec "$@"
TIMEOUT
chmod +x "$T/timed/timeout" || exit 1
failed "$A"
gate 102 6 "$A"
pass_over PATH="$T/timed:$T/bin:$PATH"
clears "with timeout on the host the pass clears the entry all the same" 102
if grep -E 'check-skill-gate|/compare/|/logs|/runs/102/jobs' "$CASE/calls" | sed 's/^/60 gh /' | cmp -s - "$CASE/timed" \
    && [ "$(wc -l <"$CASE/timed")" -eq 5 ]; then
    pass "skill gate: every read made for the gate is cut off after a minute"
else
    fail "skill gate: reads with no cut-off (calls: $(cat "$CASE/calls")): $(cat "$CASE/timed")"
fi

failed "$A"
: >"$CASE/old-gh"
gate 102 6 "$A"
pass_over
clears "a gh that doesn't know --allow-escape-sequences reads the logs without it" 102

failed "$A" "$B"
gate 102 6 "$A"
pass_over
keep
pass_over
if [ "$RC" -eq 0 ] && quiet && ! grep -qE '/logs|/compare/|/runs/102/jobs' "$CASE/calls"; then
    pass "skill gate: a gate run an entry was held against isn't read again, and nothing is written"
else
    fail "skill gate: a gate run read twice (rc=$RC, calls: $(cat "$CASE/calls")): $OUT"
fi
gate 103 5 "$A" "$B"
pass_over
clears "  ... and a newer one still clears it" 103

# The most calls a pass makes: the bound the script's header states.
failed "$A" "$B"
for id in 102 103 104 105 106 107 108; do gate "$id" 5 "$A"; done
pass_over
if [ "$(grep -c '/actions/workflows/check-skill-gate.yml/runs' "$CASE/calls")" = 1 ] \
    && [ "$(grep -c '/compare/' "$CASE/calls")" = 5 ] && [ "$(grep -c '/logs' "$CASE/calls")" = 6 ]; then
    pass "skill gate: a pass reads the five newest green gate runs, each log once, and the failed job's log once"
else
    fail "skill gate: calls of one pass (rc=$RC): $(cat "$CASE/calls")"
fi

fresh
push 101 9 7 failure
job 101 "$JOB" failure
floor_log 101 "$A"
job 101 "test-execute-scripts (1)" failure
floor_log 101 "$A"
job 101 "test-work-on-scripts-extra" failure
floor_log 101 "$A"
pass_over
keep
gate 102 6 "$A"
pass_over
if [ "$RC" -eq 0 ] && none closed && did patched && [ "$(entries patched)" = 2 ] \
    && ! grep -qF "/ \`$JOB\`" "$CASE/patched" && ! grep -q '/actions/jobs/101[23]/logs' "$CASE/calls"; then
    pass "skill gate: every other job's entry stays, though the gate passed its suites, and its log isn't read"
else
    fail "skill gate: other jobs' entries (rc=$RC): $OUT"
fi
fresh
push 101 9 7 failure
job 101 "test-execute-scripts (1)" failure
pass_over
keep
gate 102 6 "$A"
pass_over
if [ "$RC" -eq 0 ] && quiet && ! grep -qE '/logs|/compare/|check-skill-gate' "$CASE/calls"; then
    pass "skill gate: with no entry of the two jobs, the gate isn't read at all"
else
    fail "skill gate: read for another job (rc=$RC, calls: $(cat "$CASE/calls")): $OUT"
fi

failed "$A"
push 103 5 7 success
job 103 "$JOB" success
pass_over
if [ "$RC" -eq 0 ] && did closed && grep -qF '[the job that passed](' "$CASE/commented" && ! grep -q 'check-skill-gate' "$CASE/calls"; then
    pass "skill gate: an entry of the two still comes off when its own job passes at a newer commit"
else
    fail "skill gate: own job's pass (rc=$RC): $OUT"
fi

fresh
push 101 9 7 failure
job 101 "$JOB" failure
floor_log 101 "$A"
gate 102 6 "$A"
pass_over
if [ "$RC" -eq 0 ] && did created && [ "$(entries created)" = 1 ] \
    && grep -qF 'read in its log which suite failed, and close by hand once that suite has passed on macOS since' "$CASE/created" \
    && grep -qF 'also comes off when a push run of the skill gate, at a newer commit that contains the failing one, passed on macOS every suite the job had started; the comment then links that run' "$CASE/created"; then
    pass "skill gate: a failure this pass found is reported, though the gate has passed it already"
else
    fail "skill gate: a fresh failure (rc=$RC): $OUT"
fi
keep
pass_over
clears "  ... and the next pass clears it" 102

fresh
RC=0
OUT=$(env PATH="$T/bin:$PATH" STUB_DIR="$CASE" GITHUB_REPOSITORY=owner/repo bash "$SCRIPT" --bogus 2>&1) || RC=$?
if [ "$RC" -eq 2 ] && [ ! -f "$CASE/calls" ]; then
    pass "an unknown argument exits 2 before any API call"
else
    fail "unknown argument (rc=$RC): $OUT"
fi

# --- The names it knows other workflows by --------------------------------

# value <name>: what the script sets the variable to
value() { grep "^$1=" "$SCRIPT" | cut -d= -f2- | tr -d "'"; }
FLOWS="$SCRIPT_DIR/../.github/workflows"
GATE_FLOW="$FLOWS/$(value GATE_WORKFLOW)"
if [ -f "$GATE_FLOW" ] && grep -qxF "  skill-gate-suites:" "$GATE_FLOW" \
    && sed -n '/^  skill-gate-suites:$/,/^    steps:$/p' "$GATE_FLOW" | grep -qF '"macos-latest"' \
    && grep -qE "$(value GATE_JOBS)" <<<"skill-gate-suites (macos-latest, 1)" \
    && ! grep -qE "$(value GATE_JOBS)" <<<"skill-gate-suites (ubuntu-latest, 1)"; then
    pass "the skill gate's workflow and macOS jobs have the names the script looks for"
else
    fail "the skill gate's workflow or macOS jobs don't have the names the script looks for"
fi
for name in work-on coordinate; do
    if grep -qxF "  test-$name-scripts:" "$FLOWS/check-$name-scripts.yml" \
        && grep -qE "$(value GATED_JOBS)" <<<"test-$name-scripts (1)"; then
        pass "check-$name-scripts.yml's job has the name the script looks for"
    else
        fail "check-$name-scripts.yml has no job of the name the script looks for"
    fi
done

# --- The workflow that runs it -------------------------------------------

WORKFLOW="$SCRIPT_DIR/../.github/workflows/macos-floor-watchdog.yml"

if grep -qxF "      - 'scripts/macos-floor-verdict.sh'" "$WORKFLOW" \
    && grep -qxF "      - 'scripts/macos-floor-watchdog.sh'" "$WORKFLOW" \
    && grep -qxF "      - '.github/workflows/macos-floor-watchdog.yml'" "$WORKFLOW"; then
    pass "a pull request that changes only the verdict script starts the watchdog's dry run"
else
    fail "the workflow's pull-request paths don't list the verdict script"
fi

events=$(sed -n '/^on:$/,/^[a-z]/p' "$WORKFLOW" | grep -E '^  [a-z_]+:' | tr -d ' \n')
perms=$(sed -n '/^    permissions:$/,/^    steps:$/p' "$WORKFLOW" | grep -E '^      [a-z-]+: ' | tr -d ' \n')
if [ "$events" = "schedule:push:workflow_dispatch:pull_request:" ] \
    && [ "$perms" = "actions:writechecks:readissues:write" ] \
    && grep -qxF "permissions: {}" "$WORKFLOW" \
    && grep -qxF "  group: \${{ github.workflow }}-\${{ github.event_name == 'pull_request' && github.ref || 'main' }}" "$WORKFLOW" \
    && grep -qxF "  cancel-in-progress: \${{ github.event_name == 'pull_request' }}" "$WORKFLOW"; then
    pass "the workflow keeps its four events, its job permissions (checks: read for the folded job's annotations) and its concurrency block"
else
    fail "the workflow's events ($events), permissions ($perms) or concurrency block changed"
fi

if [ "$(grep -cE '^        run: scripts/macos-floor-watchdog\.sh( --push-failures)?$' "$WORKFLOW")" = 2 ] \
    && [ "$(grep -cF "WATCHDOG_DRY_RUN: \${{ github.event_name == 'pull_request' && '1' || '0' }}" "$WORKFLOW")" = 2 ] \
    && grep -A1 -F "name: Report the macOS jobs that failed on a push to main" "$WORKFLOW" \
        | grep -qxF "        if: \${{ !cancelled() }}"; then
    pass "the workflow runs both checks, each as a dry run on a pull request, and the second whatever the first did"
else
    fail "the workflow's two steps changed"
fi

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
