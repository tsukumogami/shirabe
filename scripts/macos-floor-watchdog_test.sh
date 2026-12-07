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
# The stub also records each re-run asked for, and serves each failure run's
# jobs and attempt to scripts/macos-floor-verdict.sh, which the watchdog runs
# for real. The last two cases read macos-floor-watchdog.yml back.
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

# Every case runs as a runner does: no niwa dispatch marker and no agent
# session, so the close's grant check (scripts/session-grant.sh) allows. The
# grant cases set their own.
unset NIWA_DISPATCH_MODE NIWA_BIN CLAUDE_CODE_SESSION_ID

# The scripts wait 2, 5 and 10 seconds between retries of a 5xx; not here.
export GH_RETRY_DELAYS="0 0 0"

mkdir "$T/bin" || exit 1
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
prev=""
for a in "$@"; do
    [ "$prev" = "--jq" ] && jqf=$a
    [ "$prev" = "-f" ] && case "$a" in filter=*) filter=${a#filter=} ;; esac
    case "$a" in body=@*) body=${a#body=@} ;; esac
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
    *"/actions/workflows/macos-floor.yml/runs"*)
        fails list
        jq -s '{workflow_runs: .}' "$STUB_DIR/runs" | out ;;
    *"/actions/workflows/macos-floor.yml/dispatches"*)
        fails dispatch
        echo dispatched >>"$STUB_DIR/dispatched" ;;
    *"-X GET repos/"*"/issues "*)
        fails issues
        jq -s '.' "$STUB_DIR/issues" | out ;;
    *"-X POST repos/"*"/issues/"*"/comments"*)
        fails comment
        cat "$body" >>"$STUB_DIR/commented" ;;
    *"/issues/"*"/comments"*)
        fails comments
        jq -s '.' "$STUB_DIR/comments" | out ;;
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

# suites <id> [attempt=<n>] <suite>=<passed|failed|lost>...: the jobs of one
# run as scripts/macos-floor-verdict.sh reads them, and the run's attempt
# (1 unless given). A lost suite is a job GitHub never gave a runner:
# cancelled, with an empty runner_name. The watchdog runs the real verdict
# script, so these records are what decides a failure run's verdict here.
suites() {
    local id=$1 attempt=1 kv conclusion runner; shift
    jq -n -c '{name: "suites", conclusion: "success", runner_name: "GitHub Actions 1"}' >"$CASE/jobs-$id"
    for kv in "$@"; do
        case "$kv" in attempt=*) attempt=${kv#attempt=}; continue ;; esac
        runner="GitHub Actions 2"
        case "${kv#*=}" in
            passed) conclusion=success ;;
            failed) conclusion=failure ;;
            lost) conclusion=cancelled; runner="" ;;
            *) echo "suites: unknown result: $kv" >&2; exit 1 ;;
        esac
        jq -n -c --arg n "macOS floor: ${kv%%=*}" --arg c "$conclusion" --arg r "$runner" \
            '{name: $n, conclusion: $c, runner_name: $r, started_at: null, completed_at: null}' >>"$CASE/jobs-$id"
    done
    echo "$attempt" >"$CASE/attempt-$id"
}

# add <id> <created hours ago> [key=value...]: one floor run as the API lists
# it, by default a scheduled run on main that succeeded an hour after it was
# created. finished=<hours ago> sets when it finished.
# A run that ended failure gets one failed suite and no suite not run, a red
# verdict; a case that wants another verdict calls suites after adding it.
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

# The close is gated on the session's grant. A stub niwa answers for a
# dispatched session; PATH keeps the host's own niwa out.
mkdir -p "$T/niwa" "$T/tools"
ln -s "$(command -v jq)" "$T/tools/jq"
cat >"$T/niwa/niwa" <<'EOF'
#!/usr/bin/env bash
cat "$STUB_DIR/niwa.out"
EOF
chmod +x "$T/niwa/niwa"
niwa_bound() { # niwa_bound <grant json array>: a bound answer with that grant
    jq -n --argjson g "$1" '{schema: "niwa.authority.check/v1", state: "bound",
        binding: "mapping", grant: $g, level: "autonomous",
        points: [{point: "close-issue", decider: "session", author_exclusion: "off"}]}' >"$CASE/niwa.out"
}
GPATH="$T/bin:$T/tools:/usr/bin:/bin"
SID=5b1e0c9a-2d7f-4e3a-9c41-7a0e8f6d2b13

fresh
add 1 5
issue 12
niwa_bound '[]'
run PATH="$T/niwa:$GPATH" NIWA_DISPATCH_MODE=auto CLAUDE_CODE_SESSION_ID=$SID
if [ "$RC" -eq 1 ] && none commented closed && has "close-issue"; then
    pass "a dispatched session without close-issue neither comments on nor closes the issue"
else
    fail "grant none (rc=$RC): $OUT"
fi

fresh
add 1 5
issue 12
run PATH="$GPATH" NIWA_DISPATCH_MODE=auto CLAUDE_CODE_SESSION_ID=$SID
if [ "$RC" -eq 1 ] && none commented closed && has "close-issue"; then
    pass "a dispatched session with no niwa answer neither comments on nor closes the issue"
else
    fail "grant unreadable (rc=$RC): $OUT"
fi

fresh
add 1 5
issue 12
niwa_bound '[{"authority": "close-issue"}]'
run PATH="$T/niwa:$GPATH" NIWA_DISPATCH_MODE=auto CLAUDE_CODE_SESSION_ID=$SID
if [ "$RC" -eq 0 ] && did commented && did closed; then
    pass "a dispatched session holding close-issue closes the issue"
else
    fail "grant held (rc=$RC): $OUT"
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
if [ "$RC" -eq 0 ] && has "::warning::could not read the verdict of floor run 2 after one retry; skipping it" \
    && [ "$(grep -c 'actions/runs/2/jobs' "$CASE/calls")" = 8 ] \
    && grep -q 'runs/3 (success' <<<"$(last_line)" && ! posted; then
    pass "a failure run whose jobs can't be read after one retry is skipped with a warning: the older run is the last verdict, nothing re-run"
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

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
