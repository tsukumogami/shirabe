#!/usr/bin/env bash
# required-checks-run_test.sh -- does the release reuse every required check
# already green on its commit, run only the ones it lacks, and refuse when
# one can't be run, fails again, or would record on another commit?
#
# required-checks-run.sh runs through the real gate (required-checks.sh) and
# the real reader (scripts/signoff-read.sh), behind a gh stub on PATH. The
# stub serves a commit's check runs in phases: the Nth read of the commit's
# check runs gets the newest phase file numbered N or lower, so a case writes
# phase 1 (what the commit has before the release starts anything; reads 1
# and 2 are the gate's and the baseline's) and phase 3 (what it has once the
# release's re-run or dispatch has run). Writes are logged and answered; a
# case can refuse them. Nothing reaches GitHub.
#
# Usage: required-checks-run_test.sh
# Exit codes: 0 all pass, 1 any failed.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
RUN="$SCRIPT_DIR/required-checks-run.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

command -v jq >/dev/null || { echo "required-checks-run_test: jq is required" >&2; exit 1; }
if [ ! -f "$RUN" ]; then
    echo "FAIL: $RUN does not exist"
    echo "required-checks-run_test: 0 passed, 1 failed"
    exit 1
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/required-checks-run-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" || exit 1

SHA=1111111111111111111111111111111111111111
OTHER=2222222222222222222222222222222222222222
REPO=acme/widget

# The stub. Every call is one line of $FIX/gh.log.
#   GET  .../commits/<sha>/statuses       []
#   GET  .../commits/<sha>/check-runs     with check_name=<n>: that name's
#                                         runs in the current phase; else the
#                                         next read's phase, counted in
#                                         $FIX/reads
#   GET  .../git/ref/heads/<ref>          the sha in $FIX/tip
#   GET  .../actions/workflows/<f>/runs   $FIX/runs.json, or after any write
#                                         $FIX/runs.after.json
#   POST anything                         fails when $FIX/deny exists; else
#                                         marks $FIX/posted
cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
FIX="${GH_FIXTURE:?}"
echo "$*" >>"$FIX/gh.log"
path=""; method=GET; name=""
prev=""
for a in "$@"; do
    case "$a" in repos/*) path=$a ;; esac
    [ "$prev" = "-X" ] && method=$a
    case "$a" in check_name=*) name=${a#check_name=} ;; esac
    prev=$a
done
phase_file() {
    local n=$1 k=$1
    while [ "$k" -ge 1 ]; do
        if [ -f "$FIX/$SHA_ARG.checks.$k.json" ]; then echo "$FIX/$SHA_ARG.checks.$k.json"; return; fi
        k=$((k - 1))
    done
}
if [ "$method" = POST ]; then
    if [ -f "$FIX/deny" ]; then echo "HTTP 403: Resource not accessible by integration" >&2; exit 1; fi
    : >"$FIX/posted"
    exit 0
fi
SHA_ARG=$(printf '%s\n' "$path" | sed -n 's|^repos/[^/]*/[^/]*/commits/\([0-9a-f]*\)/.*|\1|p')
case "$path" in
    */statuses*)
        # The reader asks for statuses before check runs, so this read's
        # phase is one past the reads counted so far.
        sf="$FIX/$SHA_ARG.statuses.$(( $(cat "$FIX/reads" 2>/dev/null || echo 0) + 1 )).json"
        if [ -f "$sf" ]; then cat "$sf"; else echo '[]'; fi ;;
    */check-runs*)
        if [ -n "$name" ]; then
            f=$(phase_file "$(cat "$FIX/reads" 2>/dev/null || echo 1)")
            [ -n "$f" ] || f=/dev/null
            jq -c --arg n "$name" '{check_runs: [ (. // [])[] | select(.name == $n) ]}' "$f" 2>/dev/null \
                || echo '{"check_runs":[]}'
        else
            n=$(( $(cat "$FIX/reads" 2>/dev/null || echo 0) + 1 ))
            echo "$n" >"$FIX/reads"
            f=$(phase_file "$n")
            if [ -n "$f" ]; then jq -c '{total_count: length, check_runs: .}' "$f"
            else echo '{"total_count":0,"check_runs":[]}'; fi
        fi ;;
    */git/ref/heads/*) jq -cn --arg s "$(cat "$FIX/tip")" '{object: {sha: $s}}' ;;
    */actions/workflows/*/runs*)
        if [ -f "$FIX/posted" ] && [ -f "$FIX/runs.after.json" ]; then cat "$FIX/runs.after.json"
        elif [ -f "$FIX/runs.json" ]; then cat "$FIX/runs.json"
        else echo '{"workflow_runs":[]}'; fi ;;
    */actions/runs/*)
        id=${path##*/}
        st=in_progress
        [ -f "$FIX/run.$id.status" ] && st=$(cat "$FIX/run.$id.status")
        jq -cn --arg s "$st" '{status: $s}' ;;
    *) echo "stub gh: unexpected call: $*" >&2; exit 9 ;;
esac
exit 0
STUB
chmod +x "$T/bin/gh"

new_case() {
    FIX="$T/case-$1"
    rm -rf "$FIX"
    mkdir -p "$FIX"
    : >"$FIX/gh.log"
    echo "$SHA" >"$FIX/tip"
}

# check <phase> <name> <status> <conclusion> <at> [<run id>]: one check run on
# SHA in that phase, from workflow run <run id> (default 77).
check() {
    local f="$FIX/$SHA.checks.$1.json"
    [ -f "$f" ] || echo '[]' >"$f"
    jq -c --arg n "$2" --arg s "$3" --arg c "$4" --arg at "$5" --arg run "${6:-77}" \
        '. + [{name: $n, status: $s, conclusion: (if $c == "" then null else $c end),
               started_at: $at, completed_at: (if $c == "" then null else $at end),
               details_url: ("https://github.com/acme/widget/actions/runs/" + $run + "/job/9"),
               app: {slug: "github-actions"}}]' "$f" >"$f.new" && mv "$f.new" "$f"
}
# carry <from> <to>: phase <to> starts as a copy of phase <from>.
carry() { cp "$FIX/$SHA.checks.$1.json" "$FIX/$SHA.checks.$2.json"; }
# runs <file> <id> <head sha>...: a list of dispatched runs.
runs() {
    local f="$FIX/$1"; shift
    local j='[]'
    while [ "$#" -ge 2 ]; do
        j=$(jq -c --argjson id "$1" --arg h "$2" '. + [{id: $id, head_sha: $h}]' <<<"$j")
        shift 2
    done
    jq -c '{workflow_runs: .}' <<<"$j" >"$f"
}

# run_it <list>
run_it() {
    OUT=$(printf '%s\n' "$1" | env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" GH_TOKEN=test-token \
        REQUIRED_CHECKS_POLL_SECONDS=0 REQUIRED_CHECKS_MAX_WAIT_SECONDS="${MAX_WAIT:-50}" \
        REQUIRED_CHECKS_FIND_SECONDS=5 \
        bash "$RUN" "$REPO" "$SHA" "${REF_ARG:-main}" 2>"$FIX/stderr")
    RC=$?
}
has_line() { grep -qxF -- "$1" <<<"$OUT"; }
out_has() { grep -q -- "$1" <<<"$OUT"; }
posts() { grep -c -- '-X POST' "$FIX/gh.log"; }
reads() { cat "$FIX/reads" 2>/dev/null || echo 0; }

OLD=2026-01-01T10:00:00Z
NEW=2026-01-01T12:00:00Z

# -- every check green: nothing runs, nothing waits ------------------------------

new_case all-green
check 1 build completed success "$OLD"
check 1 "Unit Tests" completed success "$OLD"
run_it "build
test.yml: Unit Tests"
if [ "$RC" -eq 0 ] && has_line "pass: build" && has_line "pass: Unit Tests" \
        && out_has 'nothing was run or waited on'; then
    pass "a release whose required checks are all green on the commit passes"
else
    fail "all green: rc=$RC out=[$OUT] err=[$(cat "$FIX/stderr")]"
fi
if [ "$(posts)" -eq 0 ] && [ "$(reads)" -eq 1 ] \
        && ! grep -q -e 'actions/' -e 'git/ref' "$FIX/gh.log"; then
    pass "all green: one read of the commit, and no re-run, dispatch, run listing or wait"
else
    fail "all green made more than the one read: reads=$(reads) log=[$(cat "$FIX/gh.log")]"
fi

# A branch name the old gate accepted still passes when nothing needs a dispatch.
new_case all-green-plus-ref
check 1 build completed success "$OLD"
REF_ARG='release+1.2' run_it "build"
if [ "$RC" -eq 0 ] && has_line "pass: build" && [ "$(posts)" -eq 0 ]; then
    pass "an all-green release on a branch named with + passes, as before"
else
    fail "all green on release+1.2: rc=$RC out=[$OUT] err=[$(cat "$FIX/stderr")]"
fi

# -- a failed check: only its run's failed jobs re-run ---------------------------

new_case rerun
check 1 build completed success "$OLD" 70
check 1 lint completed failure "$OLD" 77
carry 1 3
check 3 lint completed success "$NEW" 77
run_it "build
lint"
if [ "$RC" -eq 0 ] && has_line "pass: lint" \
        && grep -q -- '-X POST repos/acme/widget/actions/runs/77/rerun-failed-jobs' "$FIX/gh.log" \
        && [ "$(posts)" -eq 1 ]; then
    pass "a failed required check re-runs only the failed jobs of its own workflow run, and passes once green"
else
    fail "rerun: rc=$RC out=[$OUT] log=[$(cat "$FIX/gh.log")]"
fi
if ! grep -q 'runs/70/' "$FIX/gh.log" && ! grep -q 'dispatches' "$FIX/gh.log"; then
    pass "the green check's run is left alone and nothing is dispatched"
else
    fail "rerun touched more than the failed run: $(cat "$FIX/gh.log")"
fi

# A re-run that fails again refuses at once, without waiting out the cap.
new_case rerun-red
check 1 lint completed failure "$OLD" 77
check 3 lint completed failure "$NEW" 77
MAX_WAIT=100000 run_it "lint"
if [ "$RC" -eq 1 ] && out_has 'lint concluded failure on .* while the release waited' \
        && [ "$(reads)" -le 4 ]; then
    pass "a required check that fails again after its re-run refuses at once"
else
    fail "rerun red: rc=$RC reads=$(reads) out=[$OUT]"
fi

# A refused re-run names the permission.
new_case rerun-denied
check 1 lint completed failure "$OLD" 77
: >"$FIX/deny"
run_it "lint"
if [ "$RC" -eq 1 ] && out_has 'actions: write'; then
    pass "a re-run the token may not start refuses the release, naming actions: write"
else
    fail "rerun denied: rc=$RC out=[$OUT]"
fi

# -- a missing check: its workflow is dispatched on the release commit -----------

new_case dispatch
check 1 build completed success "$OLD" 70
runs runs.json 10 "$OTHER"
runs runs.after.json 11 "$SHA" 10 "$OTHER"
carry 1 3
check 3 "Unit Tests" completed success "$NEW" 11
run_it "build
test.yml: Unit Tests"
if [ "$RC" -eq 0 ] && has_line "pass: Unit Tests" \
        && grep -q -- '-X POST repos/acme/widget/actions/workflows/test.yml/dispatches -f ref=main' "$FIX/gh.log" \
        && [ "$(posts)" -eq 1 ] && out_has 'dispatched run 11 of test.yml is on'; then
    pass "a missing check whose line names its workflow dispatches that workflow once and passes when green"
else
    fail "dispatch: rc=$RC out=[$OUT] err=[$(cat "$FIX/stderr")] log=[$(cat "$FIX/gh.log")]"
fi

# The dispatched run finishes without the check (a job condition skips it on
# a dispatch, or the line names the wrong workflow): refused once it ends.
new_case dispatch-no-check
runs runs.after.json 11 "$SHA"
echo completed >"$FIX/run.11.status"
MAX_WAIT=100000 run_it "test.yml: Unit Tests"
if [ "$RC" -eq 1 ] && out_has 'dispatched run 11 of test.yml finished without a Unit Tests check' \
        && [ "$(posts)" -eq 1 ] && [ "$(reads)" -le 5 ]; then
    pass "a dispatched run that finishes without the check refuses at once, not at the wait cap"
else
    fail "dispatch no check: rc=$RC out=[$OUT] err=[$(cat "$FIX/stderr")]"
fi

# A check skipped before the release whose dispatched run finishes without a
# new result (a path filter or a job condition skipped it again on the
# dispatch) keeps its old result, which isn't new red; it refuses once the
# run has finished, not at the wait cap.
new_case dispatch-skipped-again
check 1 "Unit Tests" completed skipped "$OLD" 50
runs runs.after.json 11 "$SHA"
echo completed >"$FIX/run.11.status"
MAX_WAIT=100000 run_it "test.yml: Unit Tests"
if [ "$RC" -eq 1 ] && out_has 'dispatched run 11 of test.yml finished without a new Unit Tests result' \
        && out_has 'still the skipped from before the release' && [ "$(posts)" -eq 1 ] \
        && [ "$(reads)" -le 5 ]; then
    pass "a skipped check its finished dispatch didn't run again refuses at once, not at the wait cap"
else
    fail "dispatch skipped again: rc=$RC reads=$(reads) out=[$OUT] err=[$(cat "$FIX/stderr")]"
fi

# The dispatched run is already complete at the first read that sees its
# check unchanged, and the check's new result lands at the next read: a run
# seen completed for the first time is only noted, so the result counts.
# Reads 1 and 2 are the gate's and the baseline's; read 3, the first poll,
# sees the run completed for the first time; read 4 brings the result.
new_case dispatch-late-result
check 1 "Unit Tests" completed skipped "$OLD" 50
runs runs.after.json 11 "$SHA"
echo completed >"$FIX/run.11.status"
carry 1 3
check 4 "Unit Tests" completed success "$NEW" 11
MAX_WAIT=100000 run_it "test.yml: Unit Tests"
if [ "$RC" -eq 0 ] && has_line "pass: Unit Tests"; then
    pass "a result the dispatched run wrote as it finished still counts"
else
    fail "dispatch late result: rc=$RC reads=$(reads) out=[$OUT] err=[$(cat "$FIX/stderr")]"
fi

# Two checks of one dispatched run, both results landing at the read after
# the run is first seen completed: seeing the run completed for the first
# check doesn't make the second, read in the same poll, look finished.
new_case dispatch-late-two
check 1 "Unit Tests" completed skipped "$OLD" 50
check 1 "Lint Tests" completed skipped "$OLD" 50
runs runs.after.json 11 "$SHA"
echo completed >"$FIX/run.11.status"
carry 1 3
check 4 "Unit Tests" completed success "$NEW" 11
check 4 "Lint Tests" completed success "$NEW" 11
MAX_WAIT=100000 run_it "test.yml: Unit Tests
test.yml: Lint Tests"
if [ "$RC" -eq 0 ] && has_line "pass: Unit Tests" && has_line "pass: Lint Tests" \
        && [ "$(grep -c 'actions/runs/11$' "$FIX/gh.log")" -eq 1 ]; then
    pass "two checks of one finished run both count when their results land a poll late, the run read once"
else
    fail "dispatch late two: rc=$RC reads=$(reads) out=[$OUT] err=[$(cat "$FIX/stderr")] log=[$(cat "$FIX/gh.log")]"
fi

# "test.yml:Unit Tests", no space: neither form, so a usage error before any
# read, never a check named that.
new_case no-space
run_it "test.yml:Unit Tests"
if [ "$RC" -eq 2 ] && grep -q "no space after the colon" "$FIX/stderr" && [ ! -s "$FIX/gh.log" ]; then
    pass "a workflow prefix with no space after its colon is a usage error, read nowhere"
else
    fail "no space: rc=$RC err=[$(cat "$FIX/stderr")] log=[$(cat "$FIX/gh.log")]"
fi

# A dry run reads and names what it would run, and starts nothing.
new_case dry-run
check 1 build completed success "$OLD" 70
check 1 lint completed failure "$OLD" 77
check 1 docs in_progress "" "$OLD" 78
REQUIRED_CHECKS_READ_ONLY=1
export REQUIRED_CHECKS_READ_ONLY
run_it "build
lint
docs
test.yml: Unit Tests"
unset REQUIRED_CHECKS_READ_ONLY
if [ "$RC" -eq 1 ] && out_has 'dry run: would wait for docs' \
        && out_has 'dry run: would re-run the failed jobs behind lint' \
        && out_has 'dry run: would dispatch test.yml on main' \
        && [ "$(posts)" -eq 0 ] && ! grep -q -e 'actions/' -e 'git/ref' "$FIX/gh.log"; then
    pass "a dry run names what it would wait for, re-run and dispatch, and starts nothing"
else
    fail "dry run: rc=$RC out=[$OUT] err=[$(cat "$FIX/stderr")] log=[$(cat "$FIX/gh.log")]"
fi

# Skipped (a path filter or a change-detection job skipped it) is run the same way.
new_case dispatch-skipped
check 1 "Unit Tests" completed skipped "$OLD" 50
runs runs.after.json 11 "$SHA"
check 3 "Unit Tests" completed success "$NEW" 11
run_it "test.yml: Unit Tests"
if [ "$RC" -eq 0 ] && grep -q 'workflows/test.yml/dispatches' "$FIX/gh.log" \
        && ! grep -q 'rerun-failed-jobs' "$FIX/gh.log"; then
    pass "a skipped required check dispatches its workflow, not a re-run"
else
    fail "dispatch skipped: rc=$RC out=[$OUT] log=[$(cat "$FIX/gh.log")]"
fi

# Two missing checks of one workflow dispatch it once.
new_case dispatch-once
runs runs.after.json 11 "$SHA"
check 3 "Unit Tests" completed success "$NEW" 11
check 3 "Lint Tests" completed success "$NEW" 11
run_it "test.yml: Unit Tests
test.yml: Lint Tests"
if [ "$RC" -eq 0 ] && [ "$(grep -c 'dispatches' "$FIX/gh.log")" -eq 1 ]; then
    pass "two missing checks of the same workflow dispatch it once"
else
    fail "dispatch once: rc=$RC log=[$(cat "$FIX/gh.log")]"
fi

# -- the ref is not at the release commit ----------------------------------------

new_case ref-moved
echo "$OTHER" >"$FIX/tip"
run_it "test.yml: Unit Tests"
if [ "$RC" -eq 1 ] && out_has "main is at $OTHER, not the release commit $SHA" \
        && [ "$(posts)" -eq 0 ]; then
    pass "when the ref has moved past the release commit, nothing is dispatched and the release is refused naming both"
else
    fail "ref moved: rc=$RC out=[$OUT] log=[$(cat "$FIX/gh.log")]"
fi

# The ref moves between the check and the dispatch: the run lands on another
# commit and its results never count.
new_case ref-moved-during
runs runs.json 10 "$SHA"
runs runs.after.json 11 "$OTHER" 10 "$SHA"
check 3 "Unit Tests" completed success "$NEW" 11
MAX_WAIT=100000 run_it "test.yml: Unit Tests"
if [ "$RC" -eq 1 ] && out_has "the dispatched run 11 of test.yml is on $OTHER, not the release commit $SHA" \
        && ! out_has '^pass:'; then
    pass "a dispatched run that records on another commit refuses the release at once, naming the run and both commits"
else
    fail "ref moved during: rc=$RC out=[$OUT]"
fi

# A green result on another commit never counts, whatever ran it.
new_case other-commit
f="$FIX/$OTHER.checks.1.json"
echo '[{"name":"Unit Tests","status":"completed","conclusion":"success","started_at":"2026-01-01T12:00:00Z","completed_at":"2026-01-01T12:00:00Z","app":{"slug":"github-actions"}}]' >"$f"
run_it "Unit Tests"
if [ "$RC" -eq 1 ] && out_has '^missing: Unit Tests' && out_has 'names no workflow'; then
    pass "a green result recorded only on another commit leaves the release commit's check missing"
else
    fail "other commit: rc=$RC out=[$OUT]"
fi

# -- what can't be run -----------------------------------------------------------

new_case unsupplied
check 1 lint completed failure "$OLD" 77
check 1 build completed neutral "$OLD" 78
run_it "lint
build
static-checks"
if [ "$RC" -eq 1 ] && out_has 'cannot run: build (neutral)' \
        && out_has 'cannot run: static-checks (missing; its line names no workflow' \
        && [ "$(posts)" -eq 0 ]; then
    pass "a check the release can't run refuses before anything starts, even beside one it could re-run"
else
    fail "unsupplied: rc=$RC out=[$OUT] log=[$(cat "$FIX/gh.log")]"
fi

# -- a check still running is waited for -----------------------------------------

new_case pending
check 1 build in_progress "" "$OLD"
check 3 build completed success "$NEW"
run_it "build"
if [ "$RC" -eq 0 ] && has_line "pass: build" && [ "$(posts)" -eq 0 ]; then
    pass "a required check still running is waited for, not run again"
else
    fail "pending: rc=$RC out=[$OUT] log=[$(cat "$FIX/gh.log")]"
fi

new_case pending-red
check 1 build in_progress "" "$OLD"
check 3 build completed failure "$NEW"
MAX_WAIT=100000 run_it "build"
if [ "$RC" -eq 1 ] && out_has 'build concluded failure' && [ "$(posts)" -eq 0 ]; then
    pass "a check the release waited for that ends red refuses at once"
else
    fail "pending red: rc=$RC out=[$OUT]"
fi

# Pending at the gate's read, already red by the baseline read: the red result
# is the baseline's own, so the wait would never count it.
new_case pending-red-before-baseline
check 1 build in_progress "" "$OLD"
check 2 build completed failure "$NEW"
MAX_WAIT=100000 run_it "build"
if [ "$RC" -eq 1 ] && out_has 'build ended failure' && [ "$(posts)" -eq 0 ] && [ "$(reads)" -eq 2 ]; then
    pass "a check that ends red between the gate's read and the baseline refuses at once"
else
    fail "pending red before baseline: rc=$RC reads=$(reads) out=[$OUT]"
fi

# A commit status that becomes a name's newest result during the wait can't
# be replaced by anything the release started: it refuses at once.
new_case pending-then-status
check 1 build in_progress "" "$OLD"
carry 1 2
carry 1 3
echo '[{"context":"build","state":"success","created_at":"2026-01-01T13:00:00Z","description":"posted","creator":{"login":"someone","type":"User"}}]' >"$FIX/$SHA.statuses.3.json"
MAX_WAIT=100000 run_it "build"
if [ "$RC" -eq 1 ] && out_has 'build is a commit status (success)' && [ "$(posts)" -eq 0 ]; then
    pass "a commit status that becomes a waited check's newest result refuses at once"
else
    fail "pending then status: rc=$RC reads=$(reads) out=[$OUT] err=[$(cat "$FIX/stderr")]"
fi

new_case timeout
check 1 build in_progress "" "$OLD"
MAX_WAIT=0 run_it "build"
if [ "$RC" -eq 1 ] && out_has 'still waiting after 0s for: build'; then
    pass "a wait that reaches its cap refuses, naming what it was waiting for"
else
    fail "timeout: rc=$RC out=[$OUT]"
fi

# -- usage -----------------------------------------------------------------------

new_case usage
OUT=$(printf 'build\n' | env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" bash "$RUN" "$REPO" abc main 2>/dev/null); rc_sha=$?
OUT=$(printf 'build\n' | env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" bash "$RUN" "$REPO" "$SHA" '-x' 2>/dev/null); rc_ref=$?
OUT=$(printf '\n\n' | env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" bash "$RUN" "$REPO" "$SHA" main 2>/dev/null); rc_empty=$?
if [ "$rc_sha" -eq 2 ] && [ "$rc_ref" -eq 2 ] && [ "$rc_empty" -eq 2 ] && [ ! -s "$FIX/gh.log" ]; then
    pass "a short sha, a bad ref or an empty list is usage (exit 2), with no call"
else
    fail "usage: sha=$rc_sha ref=$rc_ref empty=$rc_empty log=[$(cat "$FIX/gh.log")]"
fi

echo
echo "required-checks-run_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
