#!/usr/bin/env bash
# daily-script-cases_test.sh -- test harness for scripts/daily-script-cases.sh
# and the two workflows that run it.
#
# Usage: bash scripts/daily-script-cases_test.sh
#
# Each case runs the script against a stub gh, first on PATH, that serves the
# runs, jobs, issues and commits the case writes and records every write asked
# for. Nothing reaches GitHub.
#
# Some cases plant a fault in a copy of the script and check that the copy
# gives the wrong answer where the script gives the right one, so the case
# beside each is known to catch it. The rule cases give the same jobs to the
# real scripts/macos-floor-verdict.sh and fail when the two scripts disagree.
#
# Requires jq, git, python3 and mikefarah yq v4 (for the workflow cases).
#
# Exit codes: 0 all cases pass, 1 one or more failed.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
SCRIPT="$HERE/daily-script-cases.sh"
FLOOR="$HERE/macos-floor-verdict.sh"
DAILY="$ROOT/.github/workflows/daily-script-cases.yml"
WATCH="$ROOT/.github/workflows/daily-script-cases-watch.yml"
RELEASE_MD="$ROOT/.claude/shirabe-extensions/release.md"
for tool in jq git yq python3; do
    command -v "$tool" >/dev/null 2>&1 || { echo "daily-script-cases_test: $tool is required" >&2; exit 1; }
done

T=$(mktemp -d "${TMPDIR:-/tmp}/daily-script-cases-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/planted"

PASSED=0
FAILED=0
pass() { PASSED=$((PASSED + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAILED=$((FAILED + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
D=${STUB_DIR:?}
all="$*"
echo "$all" >>"$D/calls"
jqf="" body="" prev="" url=""
for a in "$@"; do
    [ "$prev" = --jq ] && jqf=$a
    [ "$prev" = --body-file ] && body=$a
    case "$a" in repos/*) url=$a ;; esac
    prev=$a
done
out() { if [ -n "$jqf" ]; then jq -r "$jqf"; else cat; fi; }
fails() { [ ! -f "$D/fail-$1" ] || { echo "gh: refused (HTTP 403)" >&2; exit 1; }; }
id=${url#*/actions/runs/}; id=${id%%/*}
case "$all" in
    "issue "*)
        echo "$all" >>"$D/writes"
        [ -z "$body" ] || cat "$body" >>"$D/body" ;;
    *POST*"/dispatches"*)
        fails dispatch
        echo "$all" >>"$D/dispatched"
        [ ! -f "$D/on-dispatch" ] || cat "$D/on-dispatch" >>"$D/runs" ;;
    *"/actions/runs/"*"/jobs"*)
        fails jobs
        if [ -f "$D/jobs-502" ]; then rm -f "$D/jobs-502"; echo "gh: Server Error (HTTP 502)" >&2; exit 1; fi
        jq -s '{jobs: .}' "$D/jobs-$id" | out ;;
    *"/actions/runs/"*) out <"$D/run-$id" ;;
    *"/runs "*)
        fails runs
        jq -s '{workflow_runs: .}' "$D/runs" | out
        # What the next listing shows, for the cases that wait.
        [ ! -f "$D/runs-next" ] || mv "$D/runs-next" "$D/runs" ;;
    *"/annotations"*) echo '[]' | out ;; # the floor's script reads its suites job's
    *"/commits "*) fails commits; out <"$D/commits" ;;
    *"/issues "*) fails issues; out <"$D/issues" ;;
    *) echo "gh: unexpected call: $all" >&2; exit 9 ;;
esac
STUB
chmod +x "$T/bin/gh"

SHA=1111111111111111111111111111111111111111
OTHER=2222222222222222222222222222222222222222
NOW=1766750400 # 2025-12-26T12:00:00Z
ago() { jq -nr --argjson t "$((NOW - $1 * 3600))" '$t | todate'; }

N=0
new() { # new: an empty repository state
    N=$((N + 1)); D="$T/case-$N"; mkdir -p "$D"
    : >"$D/runs"; : >"$D/writes"; : >"$D/body"; : >"$D/dispatched"; : >"$D/calls"
    echo '[]' >"$D/issues"
    jq -n --arg d "$(ago 1000)" '[{commit: {committer: {date: $d}}}]' >"$D/commits"
}
# run <id> <title> <head_sha> <status> <created, hours ago> [head_branch]
run() {
    jq -nc --argjson id "$1" --arg t "$2" --arg s "$3" --arg st "$4" --arg c "$(ago "$5")" --arg b "${6:-main}" \
        '{id: $id, display_title: $t, head_sha: $s, status: $st, created_at: $c, head_branch: $b,
          html_url: "https://example.invalid/runs/\($id)"}' >"$D/run-$1"
    cat "$D/run-$1" >>"$D/runs"
}
# job <run id> <conclusion> <runner> <ended, hours ago> [seconds] [attempt] [name]
job() {
    jq -nc --arg c "$2" --arg r "$3" --argjson e "$((NOW - $4 * 3600))" --argjson s "${5:-1500}" \
        --argjson a "${6:-1}" --arg n "${7:-script-cases}" \
        '{id: ($a * 10), name: $n, conclusion: $c, runner_name: $r, run_attempt: $a,
          started_at: ($e - $s | todate), completed_at: ($e | todate)}' >>"$D/jobs-$1"
}
issue() { # issue <number> <title> <updated, hours ago>
    jq -n --argjson n "$1" --arg t "$2" --arg u "$(ago "$3")" '[{number: $n, title: $t, updated_at: $u}]' >"$D/issues"
}
go() { # go <args...>: runs the script (or USE, a planted copy); sets OUT and RC
    OUT=$(cd "$ROOT" && env PATH="$T/bin:$PATH" STUB_DIR="$D" GITHUB_REPOSITORY=owner/repo GITHUB_RUN_ID=1 \
        FAILED_CASES="${CASES:-}" DAILY_CASES_NOW=$NOW GH_RETRY_DELAYS="0" RELEASE_COMMIT="${COMMIT-$SHA}" \
        RELEASE_DRY_RUN="${DRY:-0}" DAILY_CASES_POLL_SECONDS=0 DAILY_CASES_MAX_WAIT_SECONDS="${CAP:-30}" \
        DAILY_CASES_FIND_SECONDS="${FIND:-30}" bash "${USE:-$SCRIPT}" "$@" 2>&1)
    RC=$?
}
writes() { grep -c . "$D/writes"; }
dispatches() { grep -c . "$D/dispatched"; }
# want <label> <rc> <writes> <dispatches> [<text in output or body>...]
want() {
    local label=$1 rc=$2 w=$3 d=$4 t; shift 4
    if [ "$RC" != "$rc" ] || [ "$(writes)" != "$w" ] || [ "$(dispatches)" != "$d" ]; then
        fail "$label" "exit $RC want $rc; $(writes) writes want $w; $(dispatches) runs started want $d; output: $OUT"
        return
    fi
    { printf '%s\n' "$OUT"; cat "$D/writes" "$D/body"; } >"$D/said"
    for t in "$@"; do
        grep -qF -- "$t" "$D/said" \
            || { fail "$label" "lacks [$t]; output: $OUT; written: $(cat "$D/writes" "$D/body")"; return; }
    done
    pass "$label"
}
MAIN="Daily script cases on main"
AT="Daily script cases at commit"
RED="CI: the daily Linux script cases run is red"
MISSING="CI: the daily Linux script cases run is missing"

# -- the names of the failed cases ---------------------------------------------

new
cat >"$D/log" <<'LOG'
== scope
PASS 20 one
FAIL 21 planted-failure: exited 1
FAIL no-number: exited 1
    FAIL 99 a-case-output-line: exited 1
== plan
UNCOVERED plan: no script case and no exemption
FAIL 3 bad`name$(x): timed out
script cases: 1 of 4 passed
LOG
go failed-cases "$D/log"
if [ "$OUT" = 'scope 21 planted-failure; scope no-number; plan (no script case); plan 3 badname(x)' ]; then
    pass "the failed cases are named with their skill, a case's own output is not read, and markup is dropped"
else fail "the failed cases are named" "$OUT"; fi

# The real runner over a fixture tree with a case planted to fail, and that log
# through both steps the workflow runs, to the issue it files.
mkdir -p "$T/tree/scripts/lib" "$T/tree/scripts/cases" "$T/tree/skills/demo/evals"
cp "$HERE/lib/script-cases.py" "$T/tree/scripts/lib/"
printf '#!/bin/sh\nexit 0\n' >"$T/tree/scripts/cases/good.sh"
printf '#!/bin/sh\necho planted output\nexit 1\n' >"$T/tree/scripts/cases/bad.sh"
chmod +x "$T/tree/scripts/cases/good.sh" "$T/tree/scripts/cases/bad.sh"
cat >"$T/tree/skills/demo/evals/evals.json" <<'JSON'
{"skill_name": "demo", "evals": [
  {"id": 1, "name": "passes", "grader": "script", "run": "scripts/cases/good.sh"},
  {"id": 2, "name": "planted-failure", "grader": "script", "run": "scripts/cases/bad.sh"}]}
JSON
git init -q "$T/tree" && git -C "$T/tree" add -A
new
(cd "$T/tree" && python3 scripts/lib/script-cases.py --all) >"$D/log" 2>&1
runner_rc=$?
run 1 "Daily script cases on main" "$SHA" in_progress 1; job 1 failure r 0
go failed-cases "$D/log"
named=$OUT
CASES=$named go report
if [ "$runner_rc" -ne 0 ] && [ "$named" = "demo 2 planted-failure" ] \
    && grep -qF -- '- `demo 2 planted-failure`' "$D/body" && grep -qF "$SHA" "$D/body"; then
    pass "a case planted to fail in the real runner is named in the issue"
else fail "a case planted to fail in the real runner is named in the issue" "runner exit $runner_rc; named [$named]; log: $(cat "$D/log")"; fi

# -- the rule, held to the floor's ----------------------------------------------

# same <label> <want> <conclusion> <runner> <seconds>
same() {
    local floor
    new
    job 1 "$3" "$4" 1 "$5"
    go verdict 1
    # The same job under a floor name, beside the suites job the floor needs.
    run 1 floor "$SHA" completed 1
    job 1 success r 1 60 1 suites
    jq -c 'if .name == "script-cases" then .name = "macOS floor: x" else . end' "$D/jobs-1" >"$D/j" && mv "$D/j" "$D/jobs-1"
    jq '. + {run_attempt: 1}' "$D/run-1" >"$D/j" && mv "$D/j" "$D/run-1"
    # Ids must differ: the floor's script keeps a job by its id.
    jq -c -s 'to_entries[] | .value.id = .key + 1 | .value' "$D/jobs-1" >"$D/j" && mv "$D/j" "$D/jobs-1"
    floor=$(env PATH="$T/bin:$PATH" STUB_DIR="$D" GITHUB_REPOSITORY=owner/repo GH_RETRY_DELAYS=0 bash "$FLOOR" 1 2>&1)
    case "$floor" in
        *verdict=green*) floor=green ;;
        *verdict=red*) floor=red ;;
        *not_run=x*) floor=not_run ;;
    esac
    if [ "$OUT" = "$2" ] && [ "$floor" = "$2" ]; then pass "rule: $1 is $2, as the floor's rule says"
    else fail "rule: $1" "want $2; scripts/daily-script-cases.sh (read_verdict) says $OUT, scripts/macos-floor-verdict.sh (result) says $floor; change the two together"; fi
}
same "success" green success r 1500
same "failure on a runner" red failure r 1500
same "failure with no runner" not_run failure "" 1500
same "timed_out" red timed_out r 1500
same "cancelled one second under 90 minutes" not_run cancelled r 5399
same "cancelled at 90 minutes" red cancelled r 5400
same "cancelled one second over 90 minutes" red cancelled r 5401
same "cancelled with no runner" not_run cancelled "" 6000

new
job 1 failure r 2 100 1; job 1 success r 1 100 2
go verdict 1
if [ "$OUT" = green ]; then pass "a re-run's newest attempt is the result"; else fail "newest attempt" "$OUT"; fi

# -- report ---------------------------------------------------------------------

red_run() { new; run 1 "$MAIN" "$SHA" in_progress 1; job 1 failure r 0; }
red_run
CASES="scope 21 planted-failure; plan 3 other" go report
want "a red run files an issue naming the run, the commit and each failed case" 0 1 0 \
    "issue create" "$RED" "https://example.invalid/runs/1" "$SHA" '- `scope 21 planted-failure`' '- `plan 3 other`'
red_run; issue 7 "$RED" 5
CASES="scope 21 planted-failure" go report
want "a second red run comments on the open issue" 0 1 0 "issue comment 7" "planted-failure"
red_run
go report
want "a red run with no named case says so" 0 1 0 "No case was named"
new; run 1 "$MAIN" "$SHA" in_progress 1; job 1 failure "" 0
CASES="scope 21 x" go report
want "a run that lost its job to a missing runner writes nothing" 0 0 0 "not_run"
red_run; touch "$D/fail-jobs"
go report
want "a run that can't be read ends red and writes nothing" 1 0 0 "nothing written"
red_run; touch "$D/fail-issues"
go report
want "issues that can't be listed end red and write nothing" 1 0 0 "nothing written"
red_run; touch "$D/jobs-502"
go report
want "a 502 on the jobs is tried again" 0 1 0 "$RED"
for title in "$AT $SHA" "$AT main" "Daily script cases on topic"; do
    new; run 1 "$title" "$SHA" in_progress 1; job 1 failure r 0
    go report
    want "a red run titled \"$title\" never writes to main's issue" 0 0 0 "not main's daily run"
done

# -- watch ----------------------------------------------------------------------

new; run 1 "$MAIN" "$SHA" completed 30; job 1 failure r 30
go watch
want "a run that ended red 30 hours ago is a finished run" 0 0 0
if [ "$(grep -c . "$D/calls")" -le 3 ]; then pass "  ... read in three calls or fewer"
else fail "  ... read in three calls or fewer" "$(cat "$D/calls")"; fi
new; run 1 "$MAIN" "$SHA" completed 37; job 1 success r 37
go watch
want "no finished run for 36 hours files the missing issue" 0 1 0 "issue create" "$MISSING" "runs/1"
new; run 1 "$MAIN" "$SHA" completed 50; job 1 success r 50; issue 8 "$MISSING" 25
go watch
want "a day later it comments on the open issue" 0 1 0 "issue comment 8"
new; run 1 "$MAIN" "$SHA" completed 50; job 1 success r 50; issue 8 "$MISSING" 2
go watch
want "an issue written to within the day gets nothing more" 0 0 0
new; run 1 "$MAIN" "$SHA" completed 5; job 1 success r 5; issue 8 "$MISSING" 2
go watch
want "a finished run closes the issue" 0 1 0 "issue close 8"
new; run 2 "$MAIN" "$SHA" completed 2; job 2 cancelled "" 2; run 1 "$MAIN" "$SHA" completed 60; job 1 success r 60
go watch
want "a run that never got a runner is not a finished one" 0 1 0 "issue create" "runs/2"
new; run 2 "$AT $SHA" "$OTHER" completed 1; job 2 success r 1; run 1 "$MAIN" "$SHA" completed 60; job 1 success r 60
go watch
want "a run for a commit doesn't count as main's daily run" 0 1 0 "issue create"
new; run 2 "$AT $SHA" "$OTHER" completed 1; job 2 success r 1; run 1 "$MAIN" "$SHA" completed 60; job 1 success r 60; issue 8 "$MISSING" 2
go watch
want "  ... and doesn't close main's issue" 0 0 0
new; touch "$D/fail-runs"
go watch
want "runs that can't be listed end red and write nothing" 1 0 0 "nothing written"
new; touch "$D/fail-commits"
go watch
want "an unreadable first commit ends red and writes nothing" 1 0 0 "nothing written"

skipped_over_old() {
    new; run 2 "$MAIN" "$SHA" completed 1; job 2 skipped "" 1
    run 1 "$MAIN" "$SHA" completed 60; job 1 failure r 60
}
first_day() { new; jq -n --arg d "$(ago 1)" '[{commit: {committer: {date: $d}}}]' >"$D/commits"; }
skipped_over_old; go watch
want "a green run whose cases job was skipped, over an old red one, is no finished run" 0 1 0 "issue create" "runs/1"
new; run 2 "$MAIN" "$SHA" completed 1; job 2 skipped "" 1; go watch
want "  ... nor over none" 0 1 0 "issue create" "Last run to finish: none found"
first_day; go watch
want "the first watch after the merge reports nothing" 0 0 0 "none is due yet"
new; go watch
want "no run at all, with the workflow on main for longer than 36 hours, is missing" 0 1 0 "issue create"

# -- release --------------------------------------------------------------------

new; run 1 "$AT $SHA" "$OTHER" completed 1; job 1 success r 1
go release
want "a green run titled for the release commit passes, whatever its head_sha" 0 0 0 "passed on Linux"
new; run 1 "$MAIN" "$SHA" completed 1; job 1 success r 1
go release
want "the scheduled run on the release commit passes" 0 0 0 "passed on Linux"
red_release() { new; run 1 "$AT $SHA" "$OTHER" completed 1; job 1 failure r 1; }
red_release; go release
want "a red run holds the release" 1 0 0 "red on $SHA"
red_release; go release --start
want "  ... already at the start step" 1 0 0 "red on $SHA"
new; run 1 "$AT $SHA" "$OTHER" completed 5; job 1 success r 5; run 2 "$AT $SHA" "$OTHER" completed 1; job 2 failure r 1
go release
want "a newer red run replaces an older green one" 1 0 0 "runs/2"
new; run 1 "$AT $SHA" "$OTHER" completed 1; job 1 cancelled "" 1
go release
want "a run that never got a runner holds the release and starts no other" 1 0 0 "did not run"
go release --start
want "  ... already at the start step" 1 0 0 "did not run"
new; run 1 "$AT $SHA" "$OTHER" completed 1; job 1 success r 1; touch "$D/fail-jobs"
go release
want "a run that can't be read holds the release" 1 0 0 "could not read"

other_commit() {
    new; run 1 "$AT $OTHER" "$SHA" completed 1; job 1 success r 1; run 2 "$MAIN" "$OTHER" completed 1; job 2 success r 1
    run 3 "$AT $SHA" "$OTHER" completed 1 topic; job 3 success r 1
}
other_commit; FIND=0 go release
want "a green run of another commit, or started on another branch, is refused" 1 0 1 "started a run for $SHA"
new; run 2 "$AT $SHA" "$OTHER" completed 1; job 2 skipped "" 1; run 1 "$AT $SHA" "$OTHER" completed 3; job 1 failure r 3
go release
want "a green run whose cases job was skipped doesn't hide the red one under it" 1 0 0 "runs/1"

arrives() { # arrives <status>: a started run is listed, then has finished green
    jq -nc --arg t "$AT $SHA" --arg s "$OTHER" --arg st "$1" --arg c "$(ago 0)" '{id: 9, display_title: $t, head_sha: $s,
        status: $st, created_at: $c, head_branch: "main", html_url: "https://example.invalid/runs/9"}'
}
new; arrives completed >"$D/on-dispatch"; job 9 success r 0
go release
want "with no run it starts one for the commit, says why, and passes on its green" 0 0 1 \
    "the start step was skipped" "passed on Linux"
if grep -qF "inputs[commit]=$SHA" "$D/dispatched" && grep -qF "ref=main" "$D/dispatched"; then
    pass "  ... on main, with the full sha as its commit"
else fail "  ... on main, with the full sha as its commit" "$(cat "$D/dispatched")"; fi
new; arrives queued >"$D/on-dispatch"
go release --start
want "the start step starts one and doesn't wait" 0 0 1 "the last release check waits"
for st in queued in_progress; do
    new; run 1 "$AT $SHA" "$OTHER" "$st" 1
    go release --start
    want "the start step starts no second run beside one $st" 0 0 0 "the last release check waits"
done
new; run 1 "$AT $SHA" "$OTHER" completed 1; job 1 success r 1
go release --start
want "  ... nor beside a green one" 0 0 0 "passed on Linux"
new; arrives in_progress >"$D/runs"; arrives completed >"$D/runs-next"; job 9 success r 0
go release
want "the last check waits for an unfinished run" 0 0 0 "is in_progress" "passed on Linux"
new; run 1 "$AT $SHA" "$OTHER" queued 1
CAP=0 go release
want "  ... and holds the release at the cap" 1 0 0 "still queued"
new; touch "$D/fail-dispatch"
go release
want "a refused start holds the release" 1 0 0 "could not start"
new
DRY=1 go release
want "a dry run starts nothing" 0 0 0 "Dry run: no run tested"
red_release
DRY=1 go release
want "  ... and exits 0 on a red run" 0 0 0 "Dry run: " "completed, red"
new; touch "$D/fail-runs"
DRY=1 go release
want "  ... but 1 when GitHub can't be read" 1 0 0 "could not list"
new
DRY=1 COMMIT=main go release
want "  ... and 1 when the release commit is not a full sha" 1 0 0 "not a full sha"
for bad in abc "$(printf '%s' "$SHA" | tr 1 A)" main; do
    new; COMMIT=$bad go release
    want "a release commit that is not a full sha is refused: $bad" 1 0 0 "not a full sha"
done

# -- planted faults -------------------------------------------------------------

# planted <name>: the planted copy differs from the script; USE names it.
planted() {
    USE="$T/planted/$1"
    if cmp -s "$SCRIPT" "$USE"; then fail "planted: $1" "the edit changed nothing; its sed expression no longer matches"; fi
}
sed 's/or \$j.conclusion == "skipped" then "none 0"/then "none 0" elif $j.conclusion == "skipped" then "green \\($j.completed_at | ts)"/' \
    "$SCRIPT" >"$T/planted/skipped-is-green"
planted skipped-is-green
skipped_over_old; go watch
want "planted, a skipped cases job read as green: the watch reports nothing, so its case above turns red" 0 0 0
new; run 1 "$AT $SHA" "$OTHER" completed 1; job 1 skipped "" 1; go release
want "  ... and the release check passes a run that tested nothing" 0 0 0 "passed on Linux"
sed 's/if \[ \$((now - since)) -lt "\$STALE_SECONDS" \]; then/if false; then/' "$SCRIPT" >"$T/planted/no-first-day"
planted no-first-day
first_day; go watch
want "planted, no first-day rule: the first watch files an issue, so its case above turns red" 0 1 0 "issue create"
sed 's/select(.display_title == \$title or/select(.id == 1 or .display_title == $title or/' "$SCRIPT" >"$T/planted/any-commit"
planted any-commit
other_commit; go release
want "planted, a run of another commit accepted: the release check passes, so its case above turns red" 0 0 0 "passed on Linux"
USE=""

# -- the workflows --------------------------------------------------------------

# is <label> <file> <yq expression> <want>
is() {
    local got
    got=$(yq -r "$3" "$2") || got="unreadable"
    if [ "$got" = "$4" ]; then pass "$1"; else fail "$1" "$(basename "$2") has [$got], want [$4]"; fi
}
limit=$(sed -n 's/^TIMEOUT_SECONDS=\([0-9]*\)$/\1/p' "$SCRIPT")
is "the cases job's timeout-minutes is the script's TIMEOUT_SECONDS" "$DAILY" \
    '.jobs.script-cases.timeout-minutes' "$((limit / 60))"
is "the cases job has no name of its own, so GitHub lists it by its key" "$DAILY" \
    '.jobs.script-cases | has("name")' false
is "the run's name says what it tested, in the two titles the script reads" "$DAILY" '.run-name' \
    "Daily script cases \${{ inputs.commit && format('at commit {0}', inputs.commit) || format('on {0}', github.ref_name) }}"
is "the daily workflow starts on a schedule or by hand and nothing else" "$DAILY" '.on | keys | join(" ")' \
    "schedule workflow_dispatch"
is "the report job skips a run for a commit and any ref but main" "$DAILY" '.jobs.daily-script-cases-report.if' \
    "always() && needs.script-cases.result != 'success' && inputs.commit == '' && github.ref == 'refs/heads/main'"
is "the cases job may only read the repository" "$DAILY" '.jobs.script-cases.permissions | to_json(0)' '{"contents":"read"}'
is "the report job may read runs and write issues, no more" "$DAILY" '.jobs.daily-script-cases-report.permissions | to_json(0)' \
    '{"actions":"read","issues":"write"}'
is "so may the watch" "$WATCH" '.jobs.daily-script-cases-watch.permissions | to_json(0)' '{"actions":"read","issues":"write"}'
for f in "$DAILY" "$WATCH"; do
    is "$(basename "$f") grants nothing at the workflow level" "$f" '.permissions | to_json(0)' '{}'
    is "$(basename "$f") uses no macOS runner" "$f" '[.jobs[].runs-on] | unique | join(" ")' "ubuntu-latest"
    if grep -v '^ *#' "$f" | grep -q 'secrets'; then fail "$(basename "$f") names no secret"; else pass "$(basename "$f") names no secret"; fi
done
is "watches never overlap, so two can't both file the issue" "$WATCH" '.concurrency | to_json(0)' \
    '{"group":"Daily script cases watch","cancel-in-progress":false}'

is "the cases job has the gate's full history" "$DAILY" \
    '.jobs.script-cases.steps[] | select(.uses == "actions/checkout*") | .with.fetch-depth' 0
# A check on main is read by its job's name, so no other workflow may share one.
names=$(yq -r '.jobs | to_entries | .[] | .value.name // .key' "$ROOT"/.github/workflows/*.yml) || names=""
shared=$(printf '%s\n' "$names" | sort | uniq -d | grep -xF "$(yq -r '.jobs | keys | .[]' "$DAILY" "$WATCH")")
if [ -n "$names" ] && [ -z "$shared" ]; then pass "no other workflow has a job of these names"
else fail "no other workflow has a job of these names" "shared: $shared"; fi

# The two commit steps, run as the job runs them.
step() { yq -r ".jobs.script-cases.steps[] | select(.name == \"$1\") | .run" "$DAILY" >"$T/step.sh"; }
step "Refuse a commit that is not a full sha"
bad=""
for c in main abc "$SHA; echo x" "$(printf '%s\nmain' "$SHA")" "${SHA}1"; do
    COMMIT=$c bash -e "$T/step.sh" >/dev/null 2>&1 && bad="$bad [$c]"
done
if [ -z "$bad" ] && COMMIT=$SHA bash -e "$T/step.sh" >/dev/null 2>&1; then
    pass "the job refuses a commit that is not a full sha, and takes one that is"
else fail "the job refuses a commit that is not a full sha" "accepted:$bad"; fi
step "Check that the checkout is at the commit"
git init -q "$T/repo" && git -C "$T/repo" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false \
    commit -q --allow-empty -m x
head=$(git -C "$T/repo" rev-parse HEAD)
if (cd "$T/repo" && COMMIT=$head bash -e "$T/step.sh") && ! (cd "$T/repo" && COMMIT=$SHA bash -e "$T/step.sh"); then
    pass "the job fails when the checkout is at another commit"
else fail "the job fails when the checkout is at another commit"; fi

# The two steps that make a failing case a red run and name it, run as the job
# runs them: the workflow's own text, with a stand-in script-cases.py.
mkdir -p "$T/job/scripts/lib"
cp "$SCRIPT" "$T/job/scripts/"
stand_in() { # stand_in <PASS|FAIL> <exit status>
    printf 'import sys\nassert sys.argv[1:] == ["--all"]\nprint("== scope\\n%s 21 planted-failure: exited 1")\nsys.exit(%s)\n' \
        "$1" "$2" >"$T/job/scripts/lib/script-cases.py"
}
# last_name <expression> <prefix>: the name after <prefix> in a `${{ ... }}`
# that holds nothing else; empty for any other expression.
last_name() {
    local e=$1
    case "$e" in '${{ '"$2"*' }}') ;; *) return 0 ;; esac
    e=${e#"\${{ $2"}
    e=${e%" }}"}
    case "$e" in ''|*[!a-z_-]*) return 0 ;; esac
    printf '%s\n' "$e"
}
# hand_over <workflow>: STEP_RC, the cases step's exit status, and ISSUE, the
# text of the issue the report job then files. Each name is looked up where the
# workflow says it is, so a link that names something else hands over nothing.
hand_over() {
    local cases='.jobs.script-cases' report='.jobs.daily-script-cases-report.steps[] | select(.run != null)'
    local run='.jobs.script-cases.steps[] | select(.name == "Run every script case")'
    local naming='.jobs.script-cases.steps[] | select(.name == "Name the failed cases")'
    local from out key="" handed=""
    mkdir -p "$T/job/tmp"; rm -f "$T/job/tmp/script-cases.log"; : >"$T/job/output"
    yq -r "$run | .run" "$1" >"$T/step.sh"
    (cd "$T/job" && RUNNER_TEMP="$T/job/tmp" bash -e "$T/step.sh") >"$T/job/log" 2>&1
    STEP_RC=$?
    if [ "$STEP_RC" -ne 0 ] && [ "$(yq -r "$naming | .if" "$1")" = "failure()" ]; then
        yq -r "$naming | .run" "$1" >"$T/step.sh"
        (cd "$T/job" && RUNNER_TEMP="$T/job/tmp" GITHUB_OUTPUT="$T/job/output" bash -e "$T/step.sh") >>"$T/job/log" 2>&1
    fi
    from=$(yq -r "$report | .env.FAILED_CASES" "$1")
    out=$(last_name "$from" needs.script-cases.outputs.)
    if [ -n "$out" ]; then
        from=$(yq -r "$cases.outputs.\"$out\"" "$1")
        key=$(last_name "$from" "steps.$(yq -r "$naming | .id" "$1").outputs.")
    fi
    [ -z "$key" ] || handed=$(awk -v k="$key=" 'index($0, k) == 1 { print substr($0, length(k) + 1) }' "$T/job/output")
    red_run
    yq -r "$report | .run" "$1" >"$T/step.sh"
    (cd "$T/job" && env PATH="$T/bin:$PATH" STUB_DIR="$D" GITHUB_REPOSITORY=owner/repo GITHUB_RUN_ID=1 \
        GH_RETRY_DELAYS=0 FAILED_CASES="$handed" bash -e "$T/step.sh") >>"$T/job/log" 2>&1
    ISSUE=$(cat "$D/body")
}
named() { grep -qF -- '- `scope 21 planted-failure`' <<<"$ISSUE"; }

is "nothing else in the workflow changes how the cases step ends: no shell, continue-on-error or condition" "$DAILY" \
    '[.defaults, .jobs.script-cases.defaults, .jobs.script-cases.continue-on-error,
      (.jobs.script-cases.steps[] | select(.name == "Run every script case") | (.shell, .continue-on-error, .if))]
     | map(select(. != null)) | length' 0
is "the report job waits for the cases job" "$DAILY" '.jobs.daily-script-cases-report.needs' script-cases
stand_in PASS 0
hand_over "$DAILY"
if [ "$STEP_RC" = 0 ]; then pass "the cases step passes when every case does"
else fail "the cases step passes when every case does" "exit $STEP_RC: $(cat "$T/job/log")"; fi
stand_in FAIL 1
hand_over "$DAILY"
if [ "$STEP_RC" != 0 ]; then pass "the cases step fails on a failing case, though its output goes through tee"
else fail "the cases step fails on a failing case, though its output goes through tee" "exit 0: $(cat "$T/job/log")"; fi
if named; then pass "  ... and the failed case's name reaches the report job's issue"
else fail "  ... and the failed case's name reaches the report job's issue" "issue: $ISSUE; log: $(cat "$T/job/log")"; fi

# broken <what> <sed expression>: hand_over on the workflow with a line changed.
broken() {
    sed "$2" "$DAILY" >"$T/planted/daily.yml"
    if cmp -s "$DAILY" "$T/planted/daily.yml"; then
        fail "planted: $1" "the edit changed nothing; its sed expression no longer matches"
    fi
    hand_over "$T/planted/daily.yml"
}
broken "no pipefail" '/^ *set -o pipefail$/d'
if [ "$STEP_RC" = 0 ]; then pass "planted, no pipefail: the step passes over a failing case, so its case above turns red"
else fail "planted, no pipefail" "exit $STEP_RC"; fi
lost() { # lost <what> <sed expression>: the step still fails, and the name is lost
    broken "$1" "$2"
    if [ "$STEP_RC" != 0 ] && [ -n "$ISSUE" ] && ! named; then
        pass "planted, $1: the issue lacks the failed case, so its case above turns red"
    else fail "planted, $1" "exit $STEP_RC; issue: $ISSUE"; fi
}
lost "the log written elsewhere" 's/| tee "$RUNNER_TEMP\/script-cases.log"/| tee "$RUNNER_TEMP\/other.log"/'
lost "the naming step not run on a failure" 's/^        if: failure()$/        if: success()/'
lost "the naming step's id changed" 's/^        id: failed$/        id: names/'
lost "the step's output under another name" 's/echo "failed=/echo "names=/'
lost "the job's output gone" '/^      failed: /d'
lost "the report job given nothing" '/^          FAILED_CASES: /d'

# The release procedure: started before the floor's check, read after it.
order=$(sed -n '/^## Release checks/,/^## Release assets/p' "$RELEASE_MD" \
    | awk -F'`' '/^- `scripts\/(daily-script-cases|release-floor-check)\.sh/ { print $2 }' | tr '\n' '|')
if [ "$order" = "scripts/daily-script-cases.sh release --start|scripts/release-floor-check.sh|scripts/daily-script-cases.sh release|" ]; then
    pass "release.md starts the run before the floor's check and reads it after"
else fail "release.md starts the run before the floor's check and reads it after" "$order"; fi

echo
echo "Results: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
