#!/usr/bin/env bash
# head-ci_test.sh -- test harness for head-ci.sh, the job-level read of every
# push run at one commit that /release's CI check and the main job watch use.
#
# Usage: bash skills/release/scripts/head-ci_test.sh
#        /bin/bash skills/release/scripts/head-ci_test.sh   # bash 3.2 floor
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed
#
# Every case runs the script against a stub gh that logs each call and
# answers from a case's fixture directory: runs.json for the push-run list,
# jobs-<id>.json for a run's jobs, status.json for the commit's statuses, and
# <name>.p2.json as a second page of either list. A watch case numbers its
# fixtures by read: the stub counts the push-run reads, and the n-th read (and
# the job reads after it) answers from runs.<n>.json and jobs-<id>.<n>.json
# when they exist. A read with no fixture answers an empty list. STUB_FAIL names a substring of the API path the stub
# fails on. PATH holds the stub and links to the tools the script uses, so no
# real gh runs.
#
# Everything the suite creates lives under one mktemp -d directory, removed on
# exit.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

# The script waits 2, 5 and 10 seconds between retries of a 5xx; not here.
export GH_RETRY_DELAYS="0 0 0"
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd -P "$(dirname "$0")" && pwd -P)
HC="$SCRIPT_DIR/head-ci.sh"
BASH_BIN=$(command -v "${BASH:-bash}")

PASS_COUNT=0
FAIL_COUNT=0

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

pass() { printf "${GREEN}PASS${NC}: %s\n" "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf "${RED}FAIL${NC}: %s\n" "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

[ -f "$HC" ] || { echo "FAIL: head-ci.sh not found at $HC" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH -- no case ran"; exit 0; }

T=$(mktemp -d "${TMPDIR:-/tmp}/head-ci-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
cleanup() { case "${T:-}" in */head-ci-test.*) rm -rf "$T" ;; esac; return 0; }
ktg_on_exit cleanup

SHA=d026bc844e214eae641f4376c18905a5a1e8cedf
OTHER=88dc46958aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa

# --- the tools on PATH ------------------------------------------------------------------

mkdir -p "$T/tools"
for tool in bash jq mktemp rm mv sed head cat printf sleep grep; do
    p=$(command -v "$tool" 2>/dev/null) || continue
    case "$p" in /*) ;; *) continue ;; esac
    ln -s "$p" "$T/tools/$tool"
done

cat >"$T/tools/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB_LOG"
if [ "${1:-}" = repo ] && [ "${2:-}" = view ]; then
    echo "acme/widgets"
    exit 0
fi
[ "${1:-}" = api ] || { echo "stub gh: unexpected call: $*" >&2; exit 64; }
path=""
for a in "$@"; do case "$a" in repos/*) path=$a ;; esac; done
[ -n "$path" ] || { echo "stub gh: no path in: $*" >&2; exit 64; }
if [ -n "${STUB_FAIL:-}" ]; then
    case "$path" in *"$STUB_FAIL"*) echo "HTTP 502: stub failure" >&2; exit 1 ;; esac
fi
# GitHub answers the latest-attempt jobs view with 502 often, so this stub
# always does; the fixtures are the filter=all view, every attempt's jobs.
# jobs-502 holds how many more jobs reads answer 502 before one answers.
case "$path" in */jobs*filter=latest*) echo "HTTP 502: Server Error" >&2; exit 1 ;; esac
case "$path" in */jobs*)
    if [ -f "$FIX/jobs-502" ] && [ "$(cat "$FIX/jobs-502")" -gt 0 ]; then
        echo $(( $(cat "$FIX/jobs-502") - 1 )) >"$FIX/jobs-502"
        echo "HTTP 502: Server Error" >&2; exit 1
    fi ;;
esac
n=$(cat "$FIX/.reads" 2>/dev/null || echo 0)
case "$path" in
    */actions/runs\?*)
        n=$((n + 1)); echo "$n" >"$FIX/.reads"; base=runs ;;
    */actions/runs/*/jobs*)
        id=${path#*/actions/runs/}; id=${id%%/*}; base=jobs-$id ;;
    */commits/*/status*)
        base=status ;;
    *) echo "stub gh: unknown path $path" >&2; exit 64 ;;
esac
f="$FIX/$base.$n.json"
[ -f "$f" ] || f="$FIX/$base.json"
if [ ! -f "$f" ]; then
    case "$base" in
        status) echo '{"state":"pending","statuses":[]}'; exit 0 ;;
        runs) echo '{"total_count":0,"workflow_runs":[]}'; exit 0 ;;
        *) echo '{"total_count":0,"jobs":[]}'; exit 0 ;;
    esac
fi
cat "$f"
p2="$FIX/$base.p2.json"
[ -f "$p2" ] && cat "$p2"
exit 0
STUB
chmod +x "$T/tools/gh"

# --- fixture helpers ----------------------------------------------------------------------

# run <id> <name> <status> <conclusion|null> [<sha>] -- one workflow run object
run() {
    jq -cn --argjson id "$1" --arg name "$2" --arg st "$3" --arg c "$4" --arg sha "${5:-$SHA}" \
        '{id: $id, name: $name, status: $st, conclusion: (if $c == "null" then null else $c end),
          head_sha: $sha, event: "push", html_url: "https://example.test/runs/\($id)"}'
}
# job <name> <status> <conclusion|null> <label> -- one job object
job() {
    jq -cn --arg name "$1" --arg st "$2" --arg c "$3" --arg l "$4" \
        '{name: $name, status: $st, conclusion: (if $c == "null" then null else $c end),
          labels: [$l], html_url: "https://example.test/job/\($name | gsub(" "; "_"))"}'
}
# runs_file <file> <run json>... ; jobs_file <file> <job json>...
runs_file() { f=$1; shift; printf '%s\n' "$@" | jq -s '{total_count: length, workflow_runs: .}' >"$f"; }
jobs_file() { f=$1; shift; printf '%s\n' "$@" | jq -s '{total_count: length, jobs: .}' >"$f"; }

CASE=0
newcase() {
    CASE=$((CASE + 1))
    FIX="$T/case$CASE"
    mkdir -p "$FIX"
    STUB_LOG="$FIX/gh.log"
    : >"$STUB_LOG"
}

# hc <args...> -- run the script; sets OUT, ERR, RC
hc() {
    STUB_LOG="$STUB_LOG" FIX="$FIX" STUB_FAIL="${STUB_FAIL:-}" PATH="$T/tools" \
        "$BASH_BIN" "$HC" "$@" >"$FIX/out" 2>"$FIX/err"
    RC=$?
    OUT=$(cat "$FIX/out")
    ERR=$(cat "$FIX/err")
}

expect_rc() { # <want> <label>
    if [ "$RC" -eq "$1" ]; then pass "$2: exit $1"; else fail "$2: exit $RC, want $1 (out: $OUT) (err: $ERR)"; fi
}
expect_out() { # <fixed string> <label>
    case "$OUT" in *"$1"*) pass "$2" ;; *) fail "$2: output lacks '$1' (out: $OUT)" ;; esac
}
expect_no_out() { # <fixed string> <label>
    case "$OUT" in *"$1"*) fail "$2: output holds '$1' (out: $OUT)" ;; *) pass "$2" ;; esac
}
expect_log() { # <fixed string> <label>
    if grep -F -q -- "$1" "$STUB_LOG"; then pass "$2"; else fail "$2: no gh call holds '$1'"; fi
}
expect_no_log() { # <fixed string> <label>
    if grep -F -q -- "$1" "$STUB_LOG"; then fail "$2: a gh call holds '$1'"; else pass "$2"; fi
}

R="--repo acme/widgets"

# --- usage --------------------------------------------------------------------------------

newcase
hc $R
expect_rc 2 "no sha"
hc $R abc123
expect_rc 2 "a short sha"
hc $R "$(printf '%s' "$SHA" | tr 'a-f' 'A-F')"
expect_rc 2 "an upper-case sha"
hc --repo 'acme/widgets/extra' "$SHA"
expect_rc 2 "a repository with two slashes"
hc --repo 'acme;rm' "$SHA"
expect_rc 2 "a repository with no slash"
hc $R --bogus "$SHA"
expect_rc 2 "an unknown flag"
hc $R --watch --interval x "$SHA"
expect_rc 2 "a non-numeric interval"
hc $R "$SHA" "$SHA"
expect_rc 2 "two shas"
[ -s "$STUB_LOG" ] && fail "usage errors made a gh call" || pass "usage errors make no gh call"

# --- one-shot reads -----------------------------------------------------------------------

newcase
runs_file "$FIX/runs.json" "$(run 11 'Build and Test' completed success)" "$(run 12 'Check release scripts' completed success)"
hc $R "$SHA"
expect_rc 0 "every run concluded success"
expect_out "head-ci: $SHA: 2 push runs, 0 jobs read: 0 failed, 0 pending" "the summary counts runs and jobs"
expect_no_log "/jobs" "a run that concluded success has its jobs left unread"
expect_log "api --method GET repos/acme/widgets/actions/runs?head_sha=$SHA&event=push&per_page=100 --paginate" "the runs read names the commit and the push event, paginated"
expect_log "repos/acme/widgets/commits/$SHA/status" "the statuses at the commit are read"

# The shirabe#2366 shape: a Linux leg failed, two macOS legs still queued, so
# the run itself is still queued with no conclusion.
newcase
runs_file "$FIX/runs.json" "$(run 21 'Check coordinate scripts' queued null)" "$(run 22 'Build and Test' completed success)"
jobs_file "$FIX/jobs-21.json" \
    "$(job 'test-coordinate-scripts (ubuntu-latest, 3)' completed success ubuntu-latest)" \
    "$(job 'test-coordinate-scripts (ubuntu-latest, 4)' completed failure ubuntu-latest)" \
    "$(job 'test-coordinate-scripts (macos-latest, 3)' queued null macos-latest)" \
    "$(job 'test-coordinate-scripts (macos-latest, 4)' queued null macos-latest)"
hc $R "$SHA"
expect_rc 1 "a failed job in a run still queued on macOS legs"
expect_out "failed: Check coordinate scripts / test-coordinate-scripts (ubuntu-latest, 4) (failure) https://example.test/job/" "the failed job is named with its workflow"
expect_out "pending: Check coordinate scripts / test-coordinate-scripts (macos-latest, 3) (queued, macos-latest)" "the queued macOS legs are listed as pending"
expect_out "1 failed, 2 pending" "the summary counts the failure and the pending legs"
expect_log "actions/runs/21/jobs?filter=all&per_page=100" "an unfinished run's jobs are read through filter=all"
expect_no_log "filter=latest" "the latest-attempt view, which GitHub can answer with 502, is never asked for"

newcase
runs_file "$FIX/runs.json" "$(run 25 'Check release scripts' in_progress null)"
jobs_file "$FIX/jobs-25.json" \
    "$(job 'test (macos-latest)' completed failure macos-latest | jq -c '. + {id: 1, run_attempt: 1}')" \
    "$(job 'test (ubuntu-latest)' completed success ubuntu-latest | jq -c '. + {id: 2, run_attempt: 1}')" \
    "$(job 'test (macos-latest)' in_progress null macos-latest | jq -c '. + {id: 3, run_attempt: 2}')" \
    "$(job 'test (ubuntu-latest)' completed success ubuntu-latest | jq -c '. + {id: 4, run_attempt: 2}')"
hc $R "$SHA"
expect_rc 3 "a job that failed in attempt 1 and is re-running in attempt 2 is pending, not failed"
expect_no_out "failed:" "an earlier attempt's failure is not counted"
expect_out "pending: Check release scripts / test (macos-latest) (in_progress, macos-latest)" "each job counts by its latest attempt"

# Any jobs listing can answer 502 now and then: two 502s and then an answer
# is a read; a 502 on every try refuses.
newcase
runs_file "$FIX/runs.json" "$(run 26 'Check release scripts' in_progress null)"
jobs_file "$FIX/jobs-26.json" "$(job 'test (macos-latest)' in_progress null macos-latest)"
echo 2 >"$FIX/jobs-502"
hc $R "$SHA"
expect_rc 3 "a jobs read that answers 502 twice and then answers is read"
[ "$(grep -c 'actions/runs/26/jobs' "$STUB_LOG")" = 3 ] && pass "it was read on the third try" || fail "jobs reads: $(grep -c 'actions/runs/26/jobs' "$STUB_LOG"), want 3"

newcase
runs_file "$FIX/runs.json" "$(run 27 'Check release scripts' in_progress null)"
jobs_file "$FIX/jobs-27.json" "$(job 'test (macos-latest)' in_progress null macos-latest)"
echo 99 >"$FIX/jobs-502"
hc $R "$SHA"
expect_rc 2 "a jobs read that answers 502 on every try refuses"
[ "$(grep -c 'actions/runs/27/jobs' "$STUB_LOG")" = 4 ] && pass "it gave up after three retries" || fail "jobs reads: $(grep -c 'actions/runs/27/jobs' "$STUB_LOG"), want 4"

newcase
runs_file "$FIX/runs.json" "$(run 31 'Check skill gate' queued null)"
jobs_file "$FIX/jobs-31.json" \
    "$(job 'skill-gate (ubuntu-latest)' completed success ubuntu-latest)" \
    "$(job 'skill-gate (macos-latest)' queued null macos-latest)"
hc $R "$SHA"
expect_rc 3 "only a queued leg and no failure"
expect_out "pending: Check skill gate / skill-gate (macos-latest) (queued, macos-latest)" "the queued leg is named"
expect_no_out "failed:" "a queued leg is not a failure"

newcase
hc $R "$SHA"
expect_rc 0 "no push run at the commit"
expect_out "head-ci: $SHA: no push run at this commit" "a commit with no push run says so"

newcase
runs_file "$FIX/runs.json" "$(run 41 'Check templates' completed startup_failure)"
jobs_file "$FIX/jobs-41.json"
hc $R "$SHA"
expect_rc 1 "a run that never started"
expect_out "failed: Check templates (run startup_failure, no failed job listed)" "a run-level failure with no job is named"

newcase
runs_file "$FIX/runs.json" "$(run 51 'Check evals' completed failure)"
jobs_file "$FIX/jobs-51.json" "$(job 'evals' completed timed_out ubuntu-latest)"
hc $R "$SHA"
expect_rc 1 "a job that timed out"
expect_out "failed: Check evals / evals (timed_out)" "the timed-out job is named"
expect_no_out "no failed job listed" "a run whose failed job is named is not also listed as a run"

newcase
runs_file "$FIX/runs.json" "$(run 61 'Check work-on scripts' completed cancelled)"
jobs_file "$FIX/jobs-61.json" \
    "$(job 'test (ubuntu-latest)' completed success ubuntu-latest)" \
    "$(job 'test (macos-latest)' completed cancelled macos-latest)"
hc $R "$SHA"
expect_rc 0 "a cancelled leg beside a passing one"
expect_out "cancelled: Check work-on scripts / test (macos-latest) (not counted)" "the cancelled leg is listed and not counted"

newcase
runs_file "$FIX/runs.json" "$(run 71 'Build and Test' completed success)"
printf '%s\n' '{"state":"failure","statuses":[{"context":"deploy/preview","state":"failure","target_url":"https://example.test/s"},{"context":"lint","state":"pending","target_url":null}]}' >"$FIX/status.json"
hc $R "$SHA"
expect_rc 1 "a commit status in failure"
expect_out "failed: status deploy/preview (failure) https://example.test/s" "the failed status is named"
expect_no_out "lint" "a pending status is neither failed nor pending"

newcase
printf '%s\n' '{"state":"error","statuses":[{"context":"ext","state":"error","target_url":null}]}' >"$FIX/status.json"
hc $R "$SHA"
expect_rc 1 "a commit status in error"

newcase
runs_file "$FIX/runs.json" "$(run 81 'Build and Test' completed success)" "$(run 82 'Check evals' completed failure "$OTHER")"
hc $R "$SHA"
expect_rc 0 "a run for another commit in the answer is dropped"
expect_no_log "actions/runs/82/jobs" "the dropped run's jobs are not read"

newcase
runs_file "$FIX/runs.json" "$(run 91 'Main job watch' in_progress null)" "$(run 92 'Build and Test' completed success)"
jobs_file "$FIX/jobs-91.json" "$(job 'watch' in_progress null ubuntu-latest)"
hc $R --exclude-run 91 "$SHA"
expect_rc 0 "--exclude-run leaves the watching run out"
expect_no_log "actions/runs/91/jobs" "the excluded run's jobs are not read"
hc $R --exclude-run x "$SHA"
expect_rc 2 "--exclude-run takes a run id"

newcase
runs_file "$FIX/runs.json" "$(run 101 'Check coordinate scripts' in_progress null)"
jobs_file "$FIX/jobs-101.json" "$(job 'slice (ubuntu-latest, 1)' completed success ubuntu-latest)"
jobs_file "$FIX/jobs-101.p2.json" "$(job 'slice (ubuntu-latest, 9)' completed failure ubuntu-latest)"
runs_file "$FIX/runs.p2.json" "$(run 102 'Check rule registry' completed success)"
hc $R "$SHA"
expect_rc 1 "a failure on the second page of jobs"
expect_out "failed: Check coordinate scripts / slice (ubuntu-latest, 9) (failure)" "the second page's job is read"
expect_out "2 push runs" "the second page of runs is read"

newcase
runs_file "$FIX/runs.json" "$(run 111 'Check evals' queued null)"
hc $R "$SHA"
expect_rc 3 "a run not completed with no job listed yet"
expect_out "pending: Check evals (run queued, no job listed yet)" "the run with no jobs is pending"

newcase
STUB_FAIL="actions/runs?"
hc $R "$SHA"
STUB_FAIL=""
expect_rc 2 "the runs read failing"
[ -z "$OUT" ] && pass "a failed read prints no report" || fail "a failed read printed: $OUT"
case "$ERR" in *"reading the push runs"*) pass "the failed read is named on stderr" ;; *) fail "stderr: $ERR" ;; esac

newcase
runs_file "$FIX/runs.json" "$(run 121 'Check evals' in_progress null)"
STUB_FAIL="/jobs"
hc $R "$SHA"
STUB_FAIL=""
expect_rc 2 "a jobs read failing"

newcase
runs_file "$FIX/runs.json" "$(run 131 'Build and Test' completed success)"
STUB_FAIL="/status"
hc $R "$SHA"
STUB_FAIL=""
expect_rc 2 "the statuses read failing"

newcase
printf 'not json\n' >"$FIX/runs.json"
hc $R "$SHA"
expect_rc 2 "a runs answer that doesn't parse"

newcase
runs_file "$FIX/runs.json" "$(run 141 'Build and Test' completed success)"
hc "$SHA"
expect_rc 0 "no --repo reads the repository from gh"
expect_log "repo view --json nameWithOwner" "the repository comes from gh repo view"
expect_log "repos/acme/widgets/actions/runs" "and is used in the reads"

# --- --watch ------------------------------------------------------------------------------

W="--watch --interval 0 --settle 0"

# The run that would hide it: a Linux leg running beside a queued macOS leg,
# then the Linux leg fails while the macOS leg is still queued.
newcase
runs_file "$FIX/runs.json" "$(run 201 'Check coordinate scripts' queued null)"
jobs_file "$FIX/jobs-201.1.json" \
    "$(job 't (ubuntu-latest)' in_progress null ubuntu-latest)" \
    "$(job 't (macos-latest)' queued null macos-latest)"
jobs_file "$FIX/jobs-201.json" \
    "$(job 't (ubuntu-latest)' completed failure ubuntu-latest)" \
    "$(job 't (macos-latest)' queued null macos-latest)"
hc $R $W --deadline 60 "$SHA"
expect_rc 1 "watch: a Linux leg fails while the macOS leg is queued"
expect_out "failed: Check coordinate scripts / t (ubuntu-latest) (failure)" "watch: the failed job is printed"
[ "$(cat "$FIX/.reads")" = 2 ] && pass "watch: it stopped at the read that saw the failure" || fail "watch: reads $(cat "$FIX/.reads"), want 2"

newcase
runs_file "$FIX/runs.json" "$(run 211 'Check coordinate scripts' queued null)"
jobs_file "$FIX/jobs-211.1.json" \
    "$(job 't (ubuntu-latest)' in_progress null ubuntu-latest)" \
    "$(job 't (macos-latest)' queued null macos-latest)"
jobs_file "$FIX/jobs-211.json" \
    "$(job 't (ubuntu-latest)' completed success ubuntu-latest)" \
    "$(job 't (macos-latest)' queued null macos-latest)"
hc $R $W --deadline 60 "$SHA"
expect_rc 0 "watch: the Linux leg passes and only the macOS leg is left"
expect_out "pending: Check coordinate scripts / t (macos-latest) (queued, macos-latest)" "watch: the queued macOS leg is reported, not waited on"
[ "$(cat "$FIX/.reads")" = 2 ] && pass "watch: it waited on the Linux leg for one more read" || fail "watch: reads $(cat "$FIX/.reads"), want 2"

newcase
runs_file "$FIX/runs.json" "$(run 221 'Build and Test' in_progress null)"
jobs_file "$FIX/jobs-221.json" "$(job 'build' in_progress null ubuntu-latest)"
hc $R $W --deadline 60 "$SHA"
expect_rc 0 "watch: a run with no macOS leg is not waited on"
[ "$(cat "$FIX/.reads")" = 1 ] && pass "watch: one read was enough" || fail "watch: reads $(cat "$FIX/.reads"), want 1"

newcase
runs_file "$FIX/runs.1.json" "$(run 231 'Check skill gate' in_progress null)"
jobs_file "$FIX/jobs-231.1.json" \
    "$(job 'suites (ubuntu-latest, 1)' completed success ubuntu-latest)" \
    "$(job 'suites (macos-latest, 1)' completed success macos-latest)"
runs_file "$FIX/runs.json" "$(run 231 'Check skill gate' completed success)"
hc $R $W --deadline 60 "$SHA"
expect_rc 0 "watch: a run whose listed jobs all finished is waited on until it ends"
[ "$(cat "$FIX/.reads")" = 2 ] && pass "watch: it read again for the jobs listed late" || fail "watch: reads $(cat "$FIX/.reads"), want 2"

newcase
runs_file "$FIX/runs.1.json" "$(run 241 'Check evals' queued null)"
runs_file "$FIX/runs.json" "$(run 241 'Check evals' completed success)"
hc $R $W --deadline 60 "$SHA"
expect_rc 0 "watch: a run with no job listed yet is waited on"
[ "$(cat "$FIX/.reads")" = 2 ] && pass "watch: it read again once the run had jobs" || fail "watch: reads $(cat "$FIX/.reads"), want 2"
case "$ERR" in *failed*) fail "watch: a read failed: $ERR" ;; *) pass "watch: no read failed on the way" ;; esac

# A Linux job that `needs:` the Linux leg is listed only after it finished.
# The read between them finds nothing to wait on; the settle time counts
# from that read, so the watch reads again and sees the late job fail.
newcase
runs_file "$FIX/runs.json" "$(run 301 'Check coordinate scripts' queued null)"
jobs_file "$FIX/jobs-301.1.json" \
    "$(job 't (ubuntu-latest)' in_progress null ubuntu-latest)" \
    "$(job 't (macos-latest)' queued null macos-latest)"
jobs_file "$FIX/jobs-301.2.json" \
    "$(job 't (ubuntu-latest)' completed success ubuntu-latest)" \
    "$(job 't (macos-latest)' queued null macos-latest)"
jobs_file "$FIX/jobs-301.json" \
    "$(job 't (ubuntu-latest)' completed success ubuntu-latest)" \
    "$(job 't (macos-latest)' queued null macos-latest)" \
    "$(job 'summary' completed failure ubuntu-latest)"
hc $R --watch --interval 1 --settle 1 --deadline 60 "$SHA"
expect_rc 1 "watch: a job listed late, after a read with nothing to wait on, still fails it"
expect_out "failed: Check coordinate scripts / summary (failure)" "watch: the late job is printed"
[ "$(cat "$FIX/.reads")" = 3 ] && pass "watch: one quiet read was not enough to stop" || fail "watch: reads $(cat "$FIX/.reads"), want 3"

newcase
runs_file "$FIX/runs.json" "$(run 251 'Check coordinate scripts' queued null)"
jobs_file "$FIX/jobs-251.json" \
    "$(job 't (ubuntu-latest)' queued null ubuntu-latest)" \
    "$(job 't (macos-latest)' queued null macos-latest)"
hc $R --watch --interval 1 --settle 0 --deadline 1 "$SHA"
expect_rc 3 "watch: a Linux leg still queued at the deadline"
case "$ERR" in *"still waiting after 1s"*) pass "watch: the deadline is named on stderr" ;; *) fail "watch: stderr: $ERR" ;; esac

newcase
STUB_FAIL="actions/runs?"
hc $R $W --deadline 60 "$SHA"
STUB_FAIL=""
expect_rc 2 "watch: three failed reads in a row"
[ "$(grep -c 'actions/runs?' "$STUB_LOG")" = 3 ] && pass "watch: it tried three times" || fail "watch: $(grep -c 'actions/runs?' "$STUB_LOG") reads, want 3"

newcase
runs_file "$FIX/runs.json" "$(run 261 'Build and Test' completed success)"
hc $R --watch --interval 1 --settle 1 --deadline 60 "$SHA"
expect_rc 0 "watch: nothing to wait on once settled"
[ "$(cat "$FIX/.reads")" -ge 2 ] && pass "watch: it read again before the settle time passed" || fail "watch: reads $(cat "$FIX/.reads"), want 2 or more"

echo
echo "head-ci_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
