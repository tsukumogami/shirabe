#!/usr/bin/env bash
# merge-verdict_test.sh — the merge decision table, one case per row
# Part of the execute skill
#
# merge-verdict.sh reads one snapshot of a PR and its base branch and prints one
# verdict. This harness drives it through a test-local `gh` stub on PATH that
# serves per-case JSON fixtures and appends every invocation to a call log, so
# no case touches GitHub. Cases are table-driven: each one starts from a
# mergeable fixture, changes the fields its row is about, and asserts the exact
# verdict string.
#
# It asserts:
#
#   argument handling and the closed patterns     (usage cases)
#   the bounded environment knobs                 (limit and confirm cases)
#   rows 1-16 of the decision table               (row cases)
#   bounded retries on a failing read             (retry cases)
#   confirm mode, rows 17, 19 and 20              (confirm cases)
#   no stdin, no workflow-engine dependency       (isolation cases)
#   every verdict produced matches the grammar in the script's header
#
# Timestamps are generated from the harness's own clock through jq (`now`,
# `todate`), and the script does its date arithmetic in jq too, so no case
# depends on wall time or on a platform `date`.
#
# Usage: merge-verdict_test.sh
#
# Exit codes:
#   0 — all cases pass
#   1 — one or more cases failed, or jq is missing

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
VERDICT="$SCRIPT_DIR/merge-verdict.sh"
EXEC="$SCRIPT_DIR/merge-exec.sh"

PASS_COUNT=0
FAIL_COUNT=0

pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }
[ -f "$VERDICT" ] || { echo "FAIL: $VERDICT not found" >&2; exit 1; }

WORK=$(mktemp -d) || exit 1
ktg_on_exit 'rm -rf "$WORK"'

BIN="$WORK/bin"
mkdir -p "$BIN" "$WORK/cases"
VERDICT_LOG="$WORK/verdicts.log"
: > "$VERDICT_LOG"

HEAD=1111111111111111111111111111111111111111
OTHER=2222222222222222222222222222222222222222

# ---------------------------------------------------------------------------
# The gh stub
# ---------------------------------------------------------------------------
#
# Routes each invocation to a fixture key, logs the arguments, and serves
# $GH_FIX/<key>.out / .err / .rc. A numbered file (<key>.out.2) wins for the
# Nth call to that key, which is how a sequence of reads is served. A key with
# neither an .out nor an .rc file fails like a read error, and so does a call
# this stub doesn't know.
#
# pr-checks.sh judges its list by the newest run of each workflow
# (checks-newest.sh), which makes reads of its own, each under its own key so
# that no count of the script's own reads includes them:
#
#   pr       the pull request's URL and head, the head taken from view.out
#   facts    whether it was marked ready, from view.out and ready.out, after a
#            Date header with the time now
#   wfiles   the workflow files, read only after a ready event
#   runs, jobs, jobs-<id>   the runs at the head and a run's jobs (72 is `jobs`)
#
# checks-superseded.sh reads the runs after it. late-runs answers that second
# read, for a case in which GitHub's answer changed in between.
cat > "$BIN/gh" <<'STUB'
#!/usr/bin/env bash
fix="${GH_FIX:?GH_FIX is not set}"
printf '%s\n' "$*" >> "$fix/calls.log"
args="$*"
# The fixtures hold one pull request, o/r#7: a call that names no pull request,
# another one, another repository or another head is refused, never answered.
refuse() { echo "gh stub: refused, $1: $args" >&2; exit 1; }
is_pr() {
    case "$1 $args " in
        "https://github.com/o/r/pull/7 "*) ;;
        "7 "*" --repo "[oO]/[rR]" "*) ;;
        *) refuse "not pull request 7 of o/r" ;;
    esac
}
is_facts() {
    case " $args " in *" -f owner="[oO]" "*) ;; *) refuse "not owner o" ;; esac
    case " $args " in *" -f name="[rR]" "*) ;; *) refuse "not repository r" ;; esac
    case " $args " in *" -F pr=7 "*) ;; *) refuse "not pull request 7" ;; esac
}
is_head() { [ -n "$1" ] && [ "$1" = "$(jq -r .headRefOid "$fix/view.out" 2>/dev/null)" ] || refuse "not the pull request's head"; }
key=unknown
case "$1 ${2:-}" in
    "pr view"|"pr checks"|"pr merge") is_pr "${3:-}" ;;
esac
case "$1 ${2:-}" in
    "pr view")
        case " $* " in
            *" --json state "*) key=confirm ;;
            *" --json url,headRefOid --jq "*) key=pr ;;
            *) key=view ;;
        esac
        ;;
    "pr checks") key=checks ;;
    "pr merge") key=merge ;;
    "api "*)
        path=$2 late=late-
        if [ "$path" = --method ]; then
            [ "$3" = GET ] || { echo "gh stub: not a read: $*" >&2; exit 1; }
            path=$4 late=""
        fi
        case "$path" in
            graphql)
                case "$args" in
                    *" -f merge="*)
                        case "$args" in *" -f owner=o -f name=r -f merge=refs/pull/7/merge:.github/workflows "*) ;; *) refuse "not pull request 7 of o/r" ;; esac
                        key=wfiles ;;
                    *" --include "*READY_FOR_REVIEW_EVENT*) is_facts; key=facts ;;
                    *READY_FOR_REVIEW_EVENT*) is_facts; key=ready ;;
                esac ;;
            repos/[oO]/[rR]/rules/branches/main) key=rules ;;
            repos/[oO]/[rR]/pulls/7/files) key=files ;;
            repos/[oO]/[rR]/actions/runs\?*)
                case "$path" in *head_sha=*) ;; *) refuse "no head_sha" ;; esac
                sha=${path#*head_sha=}; is_head "${sha%%&*}"
                key=runs ;;
            repos/[oO]/[rR]/actions/runs/72/jobs\?*) key=jobs ;;
            repos/[oO]/[rR]/actions/runs/*/jobs\?*) key=${path#*/actions/runs/}; key=jobs-${key%%/*} ;;
            repos/[oO]/[rR]/commits/*) sha=${path#*/commits/}; is_head "${sha%%/*}"; key=commit ;;
            repos/[oO]/[rR]/branches/main) key=branch ;;
            repos/[oO]/[rR]) key=repo ;;
        esac
        if [ "$key" = runs ] && { [ -f "$fix/${late}runs.out" ] || [ -f "$fix/${late}runs.rc" ]; }; then key=${late}runs; fi
        ;;
esac
case "$key" in
    pr) jq -r '["https://github.com/o/r/pull/7", .headRefOid] | @tsv' "$fix/view.out"; exit ;;
    facts)
        printf 'HTTP/2.0 200 OK\r\nDate: %s\r\n\r\n' "$(jq -nr 'now | strftime("%a, %d %b %Y %H:%M:%S GMT")')"
        jq --slurpfile ready "$fix/ready.out" '{data: {repository: {pullRequest: {
            state, isDraft, mergeable: "MERGEABLE", updatedAt: "2020-01-01T00:00:00Z",
            timelineItems: $ready[0].data.repository.pullRequest.timelineItems}}}}' "$fix/view.out"
        exit ;;
esac
n=0
[ -f "$fix/$key.count" ] && n=$(cat "$fix/$key.count")
n=$((n + 1))
echo "$n" > "$fix/$key.count"
pick() {
    if [ -f "$fix/$key.$1.$n" ]; then echo "$fix/$key.$1.$n"; else echo "$fix/$key.$1"; fi
}
out=$(pick out); err=$(pick err); rcf=$(pick rc)
if [ ! -f "$out" ] && [ ! -f "$rcf" ]; then
    echo "gh stub: no fixture for [$key] ($*)" >&2
    exit 1
fi
[ -f "$out" ] && cat "$out"
[ -f "$err" ] && cat "$err" >&2
rc=0
[ -f "$rcf" ] && rc=$(cat "$rcf")
exit "$rc"
STUB
chmod +x "$BIN/gh"
# No case may reach GitHub: stop here unless gh is the stand-in written above.
[ "$(PATH="$BIN:$PATH" command -v gh)" = "$BIN/gh" ] || { echo "merge-verdict_test: the gh stand-in is not in place" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

# new_case <name> — a fresh fixture directory holding a PR that is mergeable
# with squash: open, clean, one passing required check, a base whose ruleset
# requires that check, one ordinary changed file, every method allowed.
new_case() {
    CASE="$WORK/cases/$1"
    rm -rf "$CASE"
    mkdir -p "$CASE"
    : > "$CASE/calls.log"
    jq -n --arg head "$HEAD" '{
        state: "OPEN", isDraft: false, mergeStateStatus: "CLEAN",
        reviewDecision: "", headRefOid: $head, baseRefName: "main",
        changedFiles: 1,
        commits: [{oid: $head, committedDate: ((now - 600) | todate)}]
    }' > "$CASE/view.out"
    echo '[{"name":"build","bucket":"pass"}]' > "$CASE/checks.out"
    echo '{"name":"main","protected":false}' > "$CASE/branch.out"
    echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"build"}]}}]' > "$CASE/rules.out"
    echo '[{"filename":"src/main.go"}]' > "$CASE/files.out"
    echo '{"allow_squash_merge":true,"allow_merge_commit":true,"allow_rebase_merge":true}' > "$CASE/repo.out"
    echo '{"state":"MERGED"}' > "$CASE/confirm.out"
    : > "$CASE/merge.out"
    # No ready_for_review event: a PR opened ready keeps the head-commit anchor.
    echo '{"data":{"repository":{"pullRequest":{"timelineItems":{"nodes":[]}}}}}' > "$CASE/ready.out"
    # No run at the head and no workflow file.
    echo '{"total_count":0,"workflow_runs":[]}' > "$CASE/runs.out"
    echo '{"data":{"repository":{"merge":{"entries":[]},"head":{"entries":[]},"base":{"entries":[]}}}}' > "$CASE/wfiles.out"
}

# view <jq filter> — edit the PR snapshot fixture.
view() {
    jq "$1" "$CASE/view.out" > "$CASE/view.tmp" && mv "$CASE/view.tmp" "$CASE/view.out"
}

# age <seconds> — set the head commit's committedDate that many seconds ago.
age() {
    view ".commits[0].committedDate = ((now - $1) | todate)"
}

# ready_ago <seconds> — the PR's latest ready_for_review event, that many
# seconds ago.
ready_ago() {
    jq -n --argjson s "$1" '{data: {repository: {pullRequest: {timelineItems: {nodes: [
        {createdAt: ((now - $s) | todate)}]}}}}}' > "$CASE/ready.out"
}

# fixture <key> <json> — replace one fixture's stdout.
fixture() {
    printf '%s\n' "$2" > "$CASE/$1.out"
}

# failing <key> [stderr] — make every read of <key> fail. late-runs is
# checks-superseded.sh's read of the runs, after checks-newest.sh's.
failing() {
    rm -f "$CASE/$1.out"
    echo 1 > "$CASE/$1.rc"
    printf '%s\n' "${2:-HTTP 502: Bad Gateway}" > "$CASE/$1.err"
}

calls() {
    grep -c -e "$1" "$CASE/calls.log"
}

# superseded_calls <pattern> — checks-superseded.sh's reads: checks-newest.sh
# makes its own with --method GET.
superseded_calls() {
    grep -e "$1" "$CASE/calls.log" | grep -vc -e '--method GET'
}

# ---------------------------------------------------------------------------
# Running
# ---------------------------------------------------------------------------

EXTRA_ENV=""

# run_verdict [args...] — runs the script against $CASE, stdin closed. With no
# arguments it passes the default merge-requested invocation.
run_verdict() {
    if [ $# -eq 0 ]; then
        set -- --repo o/r --pr 7 --merge true --expected-head "$HEAD"
    fi
    # shellcheck disable=SC2086
    OUT=$(env GH_RETRY_DELAYS="0 0" $EXTRA_ENV GH_FIX="$CASE" PATH="$BIN:$PATH" bash "$VERDICT" "$@" </dev/null 2>"$CASE/stderr")
    RC=$?
    ERR=$(cat "$CASE/stderr")
    [ -n "$OUT" ] && printf '%s\n' "$OUT" >> "$VERDICT_LOG"
    return 0
}

# expect <label> <verdict> [args...]
expect() {
    local label="$1" want="$2"
    shift 2
    run_verdict "$@"
    if [ "$RC" -eq 0 ] && [ "$OUT" = "$want" ]; then
        pass "$label -> $want"
    else
        fail "$label: want [$want] exit 0, got [$OUT] exit $RC; stderr: $ERR"
    fi
}

# expect_usage <label> [args...] — non-zero, empty stdout, usage on stderr,
# no gh call.
expect_usage() {
    local label="$1"
    shift
    new_case "usage"
    run_verdict "$@"
    if [ "$RC" -ne 0 ] && [ -z "$OUT" ] && [ ! -s "$CASE/calls.log" ] \
        && grep -q 'usage:' <<<"$ERR"; then
        pass "usage: $label"
    else
        fail "usage: $label: exit $RC, stdout [$OUT], calls [$(cat "$CASE/calls.log")], stderr [$ERR]"
    fi
}

# ---------------------------------------------------------------------------
# Usage and closed patterns
# ---------------------------------------------------------------------------

M=(--merge true --expected-head "$HEAD")
expect_usage "only --confirm" --confirm
expect_usage "missing --repo" --pr 7 "${M[@]}"
expect_usage "missing --pr" --repo o/r "${M[@]}"
expect_usage "missing --merge" --repo o/r --pr 7 --expected-head "$HEAD"
expect_usage "missing --expected-head" --repo o/r --pr 7 --merge true
expect_usage "unknown flag" --repo o/r --pr 7 "${M[@]}" --admin
expect_usage "flag=value form" --repo=o/r --pr 7 "${M[@]}"
expect_usage "repeated --pr" --repo o/r --pr 7 --pr 8 "${M[@]}"
expect_usage "repeated --confirm" --repo o/r --pr 7 "${M[@]}" --confirm --confirm
expect_usage "flag without a value" --repo o/r "${M[@]}" --pr
expect_usage "pr 0" --repo o/r --pr 0 "${M[@]}"
expect_usage "pr 012" --repo o/r --pr 012 "${M[@]}"
expect_usage "pr 1;rm" --repo o/r --pr '1;rm' "${M[@]}"
expect_usage "39-character sha" --repo o/r --pr 7 --merge true --expected-head "${HEAD%1}"
expect_usage "uppercase sha" --repo o/r --pr 7 --merge true --expected-head ABCDEF1111111111111111111111111111111111
expect_usage "repo owner/repo/extra" --repo o/r/extra --pr 7 "${M[@]}"
expect_usage "repo without owner" --repo r --pr 7 "${M[@]}"
expect_usage "repo dot segment" --repo ../r --pr 7 "${M[@]}"
expect_usage "merge yes" --repo o/r --pr 7 --merge yes --expected-head "$HEAD"
expect_usage "merge TRUE" --repo o/r --pr 7 --merge TRUE --expected-head "$HEAD"

new_case "any-order"
expect "flags in any order" "mergeable:squash:$HEAD" --expected-head "$HEAD" --merge true --pr 7 --repo o/r

# ---------------------------------------------------------------------------
# Decision table
# ---------------------------------------------------------------------------

new_case r1; view '.state = "MERGED"'
expect "row 1 MERGED" "merged"

new_case r2; view '.state = "CLOSED"'
expect "row 2 CLOSED" "error:execute:pr-closed"

new_case r3; view '.isDraft = true'
expect "row 3 draft" "error:execute:ready"

new_case r4; view '.mergeStateStatus = "DIRTY"'; fixture checks '[{"name":"build","bucket":"fail"}]'
expect "row 4 DIRTY outranks a failing check" "awaiting:merge-state:DIRTY"

new_case r5; fixture checks '[{"name":"build","bucket":"fail"}]'
expect "row 5 fail, merge true" "error:execute:ci"
expect "row 5 fail, merge false" "error:execute:ci" --repo o/r --pr 7 --merge false --expected-head "$HEAD"
new_case r5c; fixture checks '[{"name":"build","bucket":"pass"},{"name":"lint","bucket":"cancel"}]'
expect "row 5 cancel" "error:execute:ci"
new_case r5u; fixture checks '[{"name":"build","bucket":"pass"},{"name":"codecov","bucket":"unreadable"}]'
expect "row 5 a required check pr-checks.sh couldn't see (unreadable)" "error:execute:ci"

# Edits to a pull request's title and body start a new run of a workflow that
# listens for `edited`, at the same head, and cancel the run it replaces. The
# live sequence: two cancelled runs of pr-body, then one in progress, then a
# pass. The cancelled runs are not the check's answer; the newest run is.
PRB='{"name":"pr-body","workflow":"PR body","bucket":"cancel","startedAt":"2026-12-20T21:20:01Z"},{"name":"pr-body","workflow":"PR body","bucket":"cancel","startedAt":"2026-12-20T21:21:30Z"}'
new_case r5-superseded-running
fixture checks "[{\"name\":\"build\",\"workflow\":\"CI\",\"bucket\":\"pass\"},{\"name\":\"lint\",\"workflow\":\"CI\",\"bucket\":\"pass\"},$PRB,{\"name\":\"pr-body\",\"workflow\":\"PR body\",\"bucket\":\"pending\",\"startedAt\":$(jq -cn '(now - 30) | todate')}]"
expect "row 5 cancelled runs a running one replaced: pending, not ci" "pending:checks"
if [ "$(calls 'pr checks .*--json bucket,completedAt,description,event,link,name,startedAt,state,workflow')" -eq 1 ]; then
    pass "row 5 the check read asks for each check's workflow and link"
else
    fail "row 5 the check read does not ask for workflow and link: $(grep 'pr checks' "$CASE/calls.log")"
fi
new_case r5-superseded-passed
fixture checks "[{\"name\":\"build\",\"workflow\":\"CI\",\"bucket\":\"pass\"},{\"name\":\"lint\",\"workflow\":\"CI\",\"bucket\":\"pass\"},$PRB,{\"name\":\"pr-body\",\"workflow\":\"PR body\",\"bucket\":\"pass\",\"startedAt\":\"2026-12-20T21:23:00Z\"}]"
expect "row 5 ... then the newest run passes: mergeable" "mergeable:squash:$HEAD"
new_case r5-cancel-newest
fixture checks "[{\"name\":\"build\",\"workflow\":\"CI\",\"bucket\":\"pass\"},{\"name\":\"pr-body\",\"workflow\":\"PR body\",\"bucket\":\"pass\",\"startedAt\":\"2026-12-20T21:19:00Z\"},$PRB]"
expect "row 5 a cancelled run with no newer run of its check still fails" "error:execute:ci"
new_case r5-cancel-other-workflow
fixture checks "[{\"name\":\"build\",\"workflow\":\"CI\",\"bucket\":\"pass\"},{\"name\":\"pr-body\",\"workflow\":\"Other\",\"bucket\":\"pass\",\"startedAt\":\"2026-12-20T21:23:00Z\"},$PRB]"
expect "row 5 a newer run of another workflow's same-named check hides nothing" "error:execute:ci"

# A run cancelled before its matrix expanded lists its job under the plain
# name (gate); the run that replaced it lists the expanded one
# (gate (ubuntu-latest)), so no name matches (shirabe#2972). The runs at the
# head say which run is newer. As live, the cancelled check started after the
# newer run was created, so the checks' own times can't order the two.
wf_run() { # <id> <workflow id> <event> <status> <conclusion|null> <created> [started] [head]
    jq -nc --argjson id "$1" --argjson w "$2" --arg e "$3" --arg s "$4" --arg c "$5" --arg at "$6" \
        --arg st "${7:-$6}" --arg h "${8:-$HEAD}" \
        '{id: $id, workflow_id: $w, event: $e, status: $s, conclusion: (if $c == "null" then null else $c end),
          created_at: $at, run_started_at: $st, head_sha: $h, run_attempt: 1}'
}
# matrix_case <name> <run>...: the cancelled check of run 71 beside the green
# checks, the runs GitHub lists at the head, and the job of run 72.
matrix_case() {
    new_case "$1"; shift
    fixture checks '[{"name":"build","bucket":"pass"},
        {"name":"gate","workflow":"Gate","state":"CANCELLED","bucket":"cancel","startedAt":"2026-12-23T06:33:31Z","link":"https://github.com/o/r/actions/runs/71/job/710"},
        {"name":"gate (ubuntu-latest)","workflow":"Gate","state":"SUCCESS","bucket":"pass","startedAt":"2026-12-23T06:33:20Z","link":"https://github.com/o/r/actions/runs/72/job/720"}]'
    fixture runs "$(printf '%s\n' "$@" | jq -sc '{total_count: length, workflow_runs: .}')"
    fixture jobs '{"total_count":1,"jobs":[{"id":720,"name":"gate (ubuntu-latest)","status":"completed","conclusion":"success","run_attempt":1}]}'
    # Run 73, where a case has it, failed before it listed a job.
    fixture jobs-73 '{"total_count":0,"jobs":[]}'
}
OLD=$(wf_run 71 9 pull_request completed cancelled 2026-12-23T06:31:42Z)
NEW=$(wf_run 72 9 pull_request completed success 2026-12-23T06:33:13Z)
matrix_case r5-matrix "$OLD" "$NEW"
expect "row 5 shirabe#2972: a matrix job cancelled before it expanded, replaced by a passing run: mergeable" "mergeable:squash:$HEAD"
if [ "$(calls "api repos/o/r/actions/runs.head_sha=$HEAD&per_page=100 --paginate")" -eq 1 ]; then
    pass "row 5 shirabe#2972: the runs at the head are read once"
else
    fail "row 5 shirabe#2972: the runs read: $(cat "$CASE/calls.log")"
fi
new_case r5-no-runs-read; fixture checks "[{\"name\":\"build\",\"bucket\":\"pass\"},$PRB,{\"name\":\"pr-body\",\"workflow\":\"PR body\",\"bucket\":\"pass\",\"startedAt\":\"2026-12-20T21:23:00Z\"}]"
expect "row 5 a cancelled check its own name answers" "mergeable:squash:$HEAD"
[ "$(calls 'actions/runs')" -eq 0 ] && pass "row 5 ... reads no runs" || fail "row 5 ... reads no runs: $(cat "$CASE/calls.log")"
matrix_case r5-matrix-alone "$OLD"
expect "row 5 shirabe#2972: a cancelled run with no newer run still fails" "error:execute:ci"
matrix_case r5-matrix-older "$OLD" "$(wf_run 70 9 pull_request completed success 2026-12-23T06:30:00Z)"
expect "row 5 shirabe#2972: an older passing run answers nothing" "error:execute:ci"
matrix_case r5-matrix-older-rerun "$OLD" "$(wf_run 70 9 pull_request completed success 2026-12-23T06:30:00Z 2026-12-23T06:40:00Z)"
expect "row 5 shirabe#2972: nor does an older run re-run after the cancelled one" "error:execute:ci"
matrix_case r5-matrix-same-second "$OLD" "$(wf_run 72 9 pull_request completed success 2026-12-23T06:31:42Z)"
expect "row 5 shirabe#2972: two runs created in one second: the higher id is newer" "mergeable:squash:$HEAD"
matrix_case r5-matrix-pages "$OLD" "$NEW"
fixture runs "$(jq -c '.workflow_runs[] as $r | .workflow_runs = [$r]' "$CASE/runs.out")"
expect "row 5 shirabe#2972: the two runs on different pages: mergeable" "mergeable:squash:$HEAD"
for c in failure cancelled timed_out neutral; do
    matrix_case "r5-matrix-$c" "$OLD" "$(wf_run 72 9 pull_request completed "$c" 2026-12-23T06:33:13Z)"
    expect "row 5 shirabe#2972: a newer run that ended $c answers nothing" "error:execute:ci"
done
matrix_case r5-matrix-newest-failed "$OLD" "$NEW" "$(wf_run 73 9 pull_request completed failure 2026-12-23T06:40:00Z)"
expect "row 5 shirabe#2972: the newest run decides, not an earlier green one" "error:execute:ci"
matrix_case r5-matrix-skipped "$OLD" "$(wf_run 73 9 pull_request completed skipped 2026-12-23T06:40:00Z)"
expect "row 5 shirabe#2972: a newer run that was skipped answers nothing" "error:execute:ci"
matrix_case r5-matrix-then-skipped "$OLD" "$NEW" "$(wf_run 73 9 pull_request completed skipped 2026-12-23T06:40:00Z)"
# GitHub lists a matrix job of a run skipped whole once, by its plain name.
fixture jobs-73 '{"total_count":1,"jobs":[{"id":730,"name":"gate","status":"completed","conclusion":"skipped","run_attempt":1}]}'
expect "row 5 shirabe#2972: a skipped run after the passing one doesn't hide it" "mergeable:squash:$HEAD"
# GitHub reports a job that hit its timeout as cancelled, so a newer run
# answers for a cancelled job only when the job passed there. The jobs come
# from that run, since gh lists, for each name, only the check that started
# last: here the cancelled one, which hides the newer run's job of its name.
# job_case <name> <cancelled check's name> [<name> <conclusion>]...: that check
# of run 71 beside run 72, which passed and has those jobs.
job_case() {
    matrix_case "$1" "$OLD" "$NEW"
    fixture jobs "$(jq -nc '[ $ARGS.positional | range(0; length; 2) as $i
        | {id: (720 + $i), name: .[$i], status: "completed", conclusion: .[$i + 1], run_attempt: 1} ]
        | {total_count: length, jobs: .}' --args "${@:3}")"
    fixture checks "$(jq -c --arg c "$2" '
        [ {name: "build", bucket: "pass"},
          {name: $c, workflow: "Gate", bucket: "cancel", startedAt: "2026-12-23T06:33:31Z", link: "https://github.com/o/r/actions/runs/71/job/710"},
          (.jobs[] | select(.name != $c)
           | {name, workflow: "Gate", startedAt: "2026-12-23T06:33:20Z", link: "https://github.com/o/r/actions/runs/72/job/\(.id)",
              bucket: ({success: "pass", cancelled: "cancel", failure: "fail"}[.conclusion] // "skipping")}) ]' "$CASE/jobs.out")"
}
# jobs <jq filter>: edit the newer run's jobs, leaving the checks as they are.
jobs() { fixture jobs "$(jq -c "$1" "$CASE/jobs.out")"; }
# newer_attempt <n>: the attempt the runs listing gives the newer run.
newer_attempt() {
    fixture runs "$(jq -c --argjson a "$1" '.workflow_runs |= map(if .id == 72 then .run_attempt = $a else . end)' "$CASE/runs.out")"
}
job_case r5-job-legs gate "gate (linux)" success "gate (macos)" success other skipped
expect "row 5 a job cancelled before it expanded is answered once every leg passed" "mergeable:squash:$HEAD"
if [ "$(calls 'api repos/o/r/actions/runs/72/jobs.filter=all&per_page=100 --paginate')" -eq 1 ] && [ "$(calls '/jobs')" -eq 1 ]; then
    pass "row 5 ... from the newer run's jobs, every attempt, read once"
else
    fail "row 5 ... the jobs read: $(cat "$CASE/calls.log")"
fi
job_case r5-job-hidden-pass gate gate success
expect "row 5 a job that passed in the newer run answers for its cancelled check, though gh hides the pass" "mergeable:squash:$HEAD"
job_case r5-job-leg-hidden-pass "gate (linux)" "gate (linux)" success "gate (macos)" success
expect "row 5 ... an expanded name too" "mergeable:squash:$HEAD"
job_case r5-job-hidden-skip gate gate skipped "gate (release)" success
expect "row 5 a skipped job gh hides isn't answered by a passing job named like a leg of it" "error:execute:ci"
job_case r5-job-leg-hidden-skip "gate (linux)" "gate (linux)" skipped other success
expect "row 5 an expanded job the newer run skipped isn't answered" "error:execute:ci"
job_case r5-job-leg-skipped-plain "gate (linux)" gate skipped other success
expect "row 5 nor one it skipped under the plain name" "error:execute:ci"
job_case r5-job-leg-unlisted "gate (linux)" other success
expect "row 5 nor one it doesn't list" "error:execute:ci"
job_case r5-job-other-leg "gate (macos)" "gate (linux)" success
expect "row 5 nor one of which only another leg passed" "error:execute:ci"
job_case r5-job-plain-unlisted gate other success "gateway (linux)" success
expect "row 5 a plain job isn't answered by other jobs, a longer name among them" "error:execute:ci"
for c in skipped neutral; do
    job_case "r5-job-leg-$c" gate "gate (linux)" success "gate (macos)" "$c"
    expect "row 5 a job cancelled before it expanded isn't answered when a leg of it ended $c" "error:execute:ci"
done
job_case r5-job-unfinished gate gate success
jobs '.jobs[0] |= (.status = "in_progress" | .conclusion = null)'
expect "row 5 a job still going in a run that reads finished answers nothing" "error:execute:ci"
job_case r5-job-attempts gate gate success; newer_attempt 2
jobs '.jobs = [(.jobs[0] | .conclusion = "failure"), (.jobs[0] | .id = 730 | .run_attempt = 2)] | .total_count = 2'
expect "row 5 a job's highest attempt decides: passed" "mergeable:squash:$HEAD"
job_case r5-job-attempts-red gate gate success; newer_attempt 2
jobs '.jobs = [.jobs[0], (.jobs[0] | .id = 730 | .run_attempt = 2 | .conclusion = "skipped")] | .total_count = 2'
expect "row 5 a job's highest attempt decides: skipped" "error:execute:ci"
job_case r5-job-attempts-plain gate "gate (linux)" success; newer_attempt 2
jobs '.jobs = [(.jobs[0] | .id = 730 | .run_attempt = 2), (.jobs[0] | .name = "gate" | .conclusion = "cancelled")] | .total_count = 2'
expect "row 5 a plain job only an earlier attempt lists keeps the check cancelled" "error:execute:ci"
for a in 2 null; do
    job_case "r5-job-behind-$a" gate gate success; newer_attempt "$a"
    expect "row 5 a jobs listing that ends at attempt 1 of a run at attempt $a settles nothing" "error:execute:ci"
done
job_case r5-job-ahead gate gate success other success
jobs '.jobs[1].run_attempt = 2'
expect "row 5 a jobs listing ahead of the run's attempt settles nothing" "error:execute:ci"
job_case r5-job-pages gate "gate (linux)" success "gate (macos)" skipped
jobs '.jobs[] as $j | .jobs = [$j]'
expect "row 5 a skipped leg on the listing's second page is seen" "error:execute:ci"
job_case r5-job-short gate gate success
jobs '.total_count = 2'
expect "row 5 a jobs listing short of its count settles nothing" "error:execute:ci"
job_case r5-job-twice gate gate success
jobs '.jobs += .jobs | .total_count = 2'
expect "row 5 a job listed twice may hide another: settles nothing" "error:execute:ci"
for f in id name status run_attempt; do
    job_case "r5-job-no-$f" gate gate success other success
    jobs ".jobs[1].$f = null"
    expect "row 5 a job without its $f makes the listing settle nothing" "error:execute:ci"
done
job_case r5-job-unread gate gate success; failing jobs
expect "row 5 jobs that can't be read settle nothing" "error:execute:ci"
[ "$(calls '/jobs')" -eq 3 ] && pass "row 5 ... a 5xx is tried three times" || fail "row 5 ... a 5xx read $(calls '/jobs') times"
job_case r5-job-limited gate gate success; failing jobs 'gh: API rate limit exceeded (HTTP 403)'
expect "row 5 a rate-limited jobs read settles nothing" "error:execute:ci"
[ "$(calls '/jobs')" -eq 1 ] && pass "row 5 ... and isn't tried again" || fail "row 5 ... a refusal read $(calls '/jobs') times"
matrix_case r5-job-leg-running "$OLD" "$(wf_run 72 9 pull_request in_progress null "$(jq -nr 'now - 30 | todate')")"
fixture checks "$(jq -c 'map(if .name == "gate" then .name = "gate (linux)" else . end)' "$CASE/checks.out")"
expect "row 5 an expanded job's cancelled check is pending while the newer run is still going" "pending:checks"
[ "$(calls '/jobs')" -eq 0 ] && pass "row 5 ... and its jobs aren't read" || fail "row 5 ... its jobs are read"
matrix_case r5-matrix-running "$OLD" "$(wf_run 72 9 pull_request in_progress null "$(jq -nr 'now - 30 | todate')")"
expect "row 5 shirabe#2972: a newer run still going: pending, timed from its own start" "pending:checks"
matrix_case r5-matrix-stuck "$OLD" "$(wf_run 72 9 pull_request in_progress null "$(jq -nr 'now - 3000 | todate')")"
fixture checks "$(jq -c 'map(if .bucket == "cancel" then .startedAt = (now - 30 | todate) else . end)' "$CASE/checks.out")"
expect "row 5 shirabe#2972: a newer run going past the limit times out" "error:execute:ci-timeout"
matrix_case r5-matrix-past-both "$OLD" "$(wf_run 72 9 pull_request in_progress null 2026-12-23T06:33:13Z)"
expect "row 5 a newer run going past pr-checks.sh's own limit too fails" "error:execute:ci"
case "$ERR" in *" s for gate in run 72, longer than the limit of "*) pass "row 5 ... and stderr names the check and the run" ;; *) fail "row 5 ... stderr: $ERR" ;; esac
matrix_case r5-matrix-workflow "$OLD" "$(wf_run 72 8 pull_request completed success 2026-12-23T06:33:13Z)"
expect "row 5 shirabe#2972: a newer run of another workflow answers nothing" "error:execute:ci"
matrix_case r5-matrix-event "$OLD" "$(wf_run 72 9 workflow_dispatch completed success 2026-12-23T06:33:13Z)"
expect "row 5 shirabe#2972: a newer run on another event answers nothing" "error:execute:ci"
matrix_case r5-matrix-head "$OLD" "$(wf_run 72 9 pull_request completed success 2026-12-23T06:33:13Z 2026-12-23T06:33:13Z "$OTHER")"
expect "row 5 shirabe#2972: a newer run at another head answers nothing" "error:execute:ci"
matrix_case r5-matrix-rerun "$(wf_run 71 9 pull_request completed cancelled 2026-12-23T06:31:42Z 2026-12-23T13:19:13Z)" "$NEW"
expect "row 5 shirabe#2972: a cancelled run re-run after the newer one started: order unsettled, still fails" "error:execute:ci"
for a in 1 2; do
    matrix_case "r5-matrix-tie-$a" "$(jq -c --argjson a "$a" '.run_attempt = $a' <<<"$(wf_run 71 9 pull_request completed cancelled 2026-12-23T06:31:42Z 2026-12-23T06:33:13Z)")" "$NEW"
    case "$a" in
        1) expect "row 5 shirabe#2972: two first attempts started in one second: the later run answers" "mergeable:squash:$HEAD" ;;
        2) expect "row 5 shirabe#2972: a cancelled re-run started in the newer run's second: order unsettled, still fails" "error:execute:ci" ;;
    esac
done
# Both runs re-run: run 72's second attempt starts after run 71's, but only
# another job ran in it, and gate's pass is from before 71's cancelled re-run.
RERUN=$(wf_run 71 9 pull_request completed cancelled 2026-12-23T06:31:42Z 2026-12-23T06:50:00Z | jq -c '.run_attempt = 2')
NEW_RERUN=$(wf_run 72 9 pull_request completed success 2026-12-23T06:33:13Z 2026-12-23T07:30:00Z | jq -c '.run_attempt = 2')
job_case r5-job-old-pass gate gate success lint failure
fixture checks "$(jq -c 'map(if .name == "lint" then .bucket = "pass" | .startedAt = "2026-12-23T07:30:05Z" else . end)' "$CASE/checks.out")"
jobs '.jobs += [.jobs[1] | .id = 740 | .run_attempt = 2 | .conclusion = "success"] | .total_count = 3'
fixture runs "$(printf '%s\n' "$RERUN" "$NEW_RERUN" | jq -sc '{total_count: length, workflow_runs: .}')"
expect "row 5 a pass older than the cancelled re-run answers nothing, though the newer run was re-run since" "error:execute:ci"
matrix_case r5-matrix-both-rerun-tie "$(jq -c '.run_started_at = "2026-12-23T06:33:13Z"' <<<"$RERUN")" "$NEW_RERUN"
jobs '.jobs[0].run_attempt = 2'
expect "row 5 ... nor when the cancelled re-run started in the second the newer run was created" "error:execute:ci"
matrix_case r5-matrix-both-rerun-going "$RERUN" "$(jq -c '.status = "in_progress" | .conclusion = null | .run_started_at = (now - 30 | todate)' <<<"$NEW_RERUN")"
expect "row 5 ... while the newer run's re-run is still going, the check waits for it" "pending:checks"
matrix_case r5-matrix-both-rerun-ended "$RERUN" "$NEW_RERUN"
expect "row 5 ... and once that re-run has ended, the cancelled check still fails" "error:execute:ci"
matrix_case r5-matrix-after-rerun "$RERUN" "$(wf_run 72 9 pull_request completed success 2026-12-23T06:51:00Z)"
expect "row 5 a run created after the cancelled re-run started answers for it" "mergeable:squash:$HEAD"
# Where GitHub refuses the check read, pr-checks.sh builds the list from the
# runs' jobs. lint failed in attempt 1, never started in attempt 2, and attempt
# 3 passed without listing it (shirabe#3103).
refused_case() { # <name> <attempt 1's conclusion> <its steps>
    new_case "$1"; failing checks 'GraphQL: Resource not accessible by personal access token (repository.pullRequest)'
    view '.url = "https://github.com/o/r/pull/7" | .headRefName = "fix/x"'
    fixture commit '{"total_count":0,"state":"pending","statuses":[]}'
    fixture runs "$(wf_run 72 9 pull_request completed success 2026-12-23T06:33:13Z | jq -c '.run_attempt = 3 | .name = "CI" | .html_url = "https://github.com/o/r/actions/runs/72" | {total_count: 1, workflow_runs: [.]}')"
    fixture jobs "$(jq -nc --arg c "$2" --argjson s "$3" '
        def job($id; $n; $a; $c; $s): {id: $id, name: $n, status: "completed", conclusion: $c, run_attempt: $a, steps: $s,
            started_at: "2026-12-23T06:33:20Z", html_url: "https://github.com/o/r/actions/runs/72/job/\($id)"};
        [job(720; "lint"; 1; $c; $s), job(721; "lint"; 2; "cancelled"; []),
         job(722; "build"; 3; "success"; [{name: "step", conclusion: "success"}])] | {total_count: length, jobs: .}')"
}
refused_case r5-refused-never cancelled '[]'
expect "row 5 shirabe#3103: check read refused: a job no attempt ever ran is settled by the passing one" "mergeable:squash:$HEAD"
refused_case r5-refused-failed failure '[{"name":"step","conclusion":"failure"}]'
expect "row 5 shirabe#3103: check read refused: a job that failed, then never ran, still counts" "error:execute:ci"
matrix_case r5-matrix-unlisted "$NEW"
expect "row 5 shirabe#2972: a cancelled run GitHub doesn't list still fails" "error:execute:ci"
for f in event created_at workflow_id status head_sha; do
    BARE=$(wf_run 73 9 pull_request completed failure 2026-12-23T06:40:00Z | jq -c --arg f "$f" '.[$f] = null')
    matrix_case "r5-matrix-no-$f" "$OLD" "$NEW" "$BARE"
    # A run at no head is one at another head to checks-newest.sh; without any
    # other of these fields it can't judge the checks at all.
    case "$f" in
        head_sha) WANT="error:execute:ci" ;;
        *) WANT="error:execute:status-read" ;;
    esac
    expect "row 5 shirabe#2972: a newest failed run without its $f isn't passed over" "$WANT"
    matrix_case "r5-matrix-late-no-$f" "$OLD" "$NEW"
    fixture late-runs "$(printf '%s\n' "$OLD" "$NEW" "$BARE" | jq -sc '{total_count: length, workflow_runs: .}')"
    expect "row 5 shirabe#2972: ... nor when only the second read lists it: still fails" "error:execute:ci"
done
matrix_case r5-matrix-no-start "$(jq -c '.run_started_at = null' <<<"$OLD")" "$NEW"
expect "row 5 shirabe#2972: a cancelled run without its start can't be ordered: still fails" "error:execute:ci"
matrix_case r5-matrix-twice "$OLD" "$NEW" "$NEW"
expect "row 5 shirabe#2972: a run listed twice may hide another: still fails" "error:execute:ci"
matrix_case r5-matrix-other-repo "$OLD" "$NEW"
fixture checks "$(jq -c 'map(if .name == "gate" then .link |= sub("/o/r/"; "/o/other/") else . end)' "$CASE/checks.out")"
expect "row 5 shirabe#2972: a cancelled check linking another repository's run still fails" "error:execute:ci"
matrix_case r5-matrix-short "$OLD" "$NEW"
fixture runs "$(jq -c '.total_count = 3' "$CASE/runs.out")"
expect "row 5 shirabe#2972: a runs listing short of its count: the checks can't be judged" "error:execute:status-read"
matrix_case r5-matrix-late-short "$OLD" "$NEW"
fixture late-runs "$(jq -c '.total_count = 3' "$CASE/runs.out")"
expect "row 5 shirabe#2972: a runs listing that comes short at the second read settles nothing" "error:execute:ci"
matrix_case r5-matrix-unread "$OLD" "$NEW"; failing runs
expect "row 5 shirabe#2972: runs that can't be read: the checks can't be judged" "error:execute:status-read"
# with_failed: the case's checks, with lint failed beside the cancelled one.
with_failed() { fixture checks "$(jq -c '. + [{name: "lint", workflow: "CI", bucket: "fail"}]' "$CASE/checks.out")"; }
matrix_case r5-failed-unread "$OLD" "$NEW"; with_failed; failing runs
expect "row 5 a failed check beside a cancelled one, and runs that can't be read: checks failed" "error:execute:ci"
case "$ERR" in *"failed at this head: lint (CI)"*) pass "row 5 ... and stderr names the failed check" ;; *) fail "row 5 ... stderr: $ERR" ;; esac
matrix_case r5-failed-short "$OLD" "$NEW"; with_failed
fixture runs "$(jq -c '.total_count = 3' "$CASE/runs.out")"
expect "row 5 a failed check beside a cancelled one, and a runs listing short of its count: checks failed" "error:execute:ci"
matrix_case r5-matrix-late-unread "$OLD" "$NEW"; failing late-runs
expect "row 5 shirabe#2972: runs that can't be read a second time settle nothing" "error:execute:ci"
[ "$(superseded_calls 'actions/runs')" -eq 3 ] && pass "row 5 shirabe#2972: ... a 5xx is tried three times" || fail "row 5 shirabe#2972: ... a 5xx read $(superseded_calls 'actions/runs') times"
matrix_case r5-matrix-limited "$OLD" "$NEW"; failing late-runs 'gh: API rate limit exceeded (HTTP 403)'
expect "row 5 shirabe#2972: a rate-limited read settles nothing" "error:execute:ci"
[ "$(superseded_calls 'actions/runs')" -eq 1 ] && pass "row 5 shirabe#2972: ... and isn't tried again" || fail "row 5 shirabe#2972: ... a refusal read $(superseded_calls 'actions/runs') times"
matrix_case r5-matrix-no-link "$OLD" "$NEW"
fixture checks "$(jq -c 'map(del(.link))' "$CASE/checks.out")"
expect "row 5 shirabe#2972: a cancelled check that names no run still fails" "error:execute:ci"
matrix_case r5-matrix-red "$OLD" "$NEW"
fixture checks "$(jq -c 'map(if .name == "gate" then .bucket = "fail" else . end)' "$CASE/checks.out")"
expect "row 5 shirabe#2972: a failed check is never dropped" "error:execute:ci"

new_case r6-pass-skip; fixture checks '[{"name":"build","bucket":"pass"},{"name":"docs","bucket":"skipping"}]'
expect "row 6 pass and skipping count as succeeded" "mergeable:squash:$HEAD"
new_case r6-pending; fixture checks '[{"name":"build","bucket":"pass"},{"name":"lint","bucket":"pending"}]'
expect "row 6 pending check" "pending:checks"
new_case r6-weird; fixture checks '[{"name":"build","bucket":"pass"},{"name":"lint","bucket":"weird"}]'
expect "row 6 unrecognized bucket is pending" "pending:checks"
new_case r6-missing-bucket; fixture checks '[{"name":"build","bucket":"pass"},{"name":"lint"}]'
expect "row 6 missing bucket is pending" "pending:checks"

new_case r6-required; fixture checks '[{"name":"lint","bucket":"pass"}]'
expect "row 6 required check not yet reported" "pending:checks"

new_case r6-grace; fixture checks '[]'; fixture rules '[]'; age 60
expect "row 6 zero checks inside the grace window" "pending:checks"

new_case r6-deadline; fixture checks '[{"name":"build","bucket":"pending"}]'; age 2000
expect "row 6 pending past the default deadline" "error:execute:ci-timeout"
new_case r6-limit-400; fixture checks '[{"name":"build","bucket":"pending"}]'; age 400
EXTRA_ENV="EXECUTE_CI_WAIT_LIMIT_SECS=300"
expect "row 6 limit 300, head 400 s old" "error:execute:ci-timeout"
new_case r6-limit-200; fixture checks '[{"name":"build","bucket":"pending"}]'; age 200
expect "row 6 limit 300, head 200 s old" "pending:checks"
EXTRA_ENV=""

# The deadline runs from each pending check's startedAt (#717): a head commit
# older than the deadline whose checks started a minute ago (a re-run, or the
# checks a ready event starts) is still pending. A pending check with no usable
# start time, and a required check not yet reported, fall back to the commit.
started() {
    jq -cn --argjson s "$1" '((now - $s) | todate)'
}
new_case r6-fresh-start; age 2000
fixture checks "[{\"name\":\"build\",\"bucket\":\"pending\",\"startedAt\":$(started 60)}]"
expect "row 6 old head, pending check started 60 s ago" "pending:checks"
if [ "$(calls 'pr checks .*--json bucket,completedAt,description,event,link,name,startedAt,state,workflow')" -eq 1 ]; then
    pass "row 6 the check read asks for startedAt"
else
    fail "row 6 the check read does not ask for startedAt: $(grep 'pr checks' "$CASE/calls.log")"
fi

new_case r6-fresh-fraction; age 2000
fixture checks "[{\"name\":\"build\",\"bucket\":\"pending\",\"startedAt\":$(started 60 | sed 's/Z"$/.123Z"/')}]"
expect "row 6 old head, start time with fractional seconds" "pending:checks"

new_case r6-start-old; age 3000
fixture checks "[{\"name\":\"build\",\"bucket\":\"pending\",\"startedAt\":$(started 60)},{\"name\":\"test\",\"bucket\":\"pending\",\"startedAt\":$(started 2000)}]"
expect "row 6 one pending check started past the deadline" "error:execute:ci-timeout"

new_case r6-start-zero; age 2000
fixture checks '[{"name":"build","bucket":"pending","startedAt":"0001-01-01T00:00:00Z"}]'
expect "row 6 zero start time falls back to the commit" "error:execute:ci-timeout"

new_case r6-start-empty; age 2000
fixture checks '[{"name":"build","bucket":"pending","startedAt":""}]'
expect "row 6 empty start time falls back to the commit" "error:execute:ci-timeout"

new_case r6-start-garbage; age 2000
fixture checks '[{"name":"build","bucket":"pending","startedAt":"not-a-time"}]'
expect "row 6 unreadable start time falls back to the commit" "error:execute:ci-timeout"

new_case r6-start-young-head; age 60
fixture checks '[{"name":"build","bucket":"pending","startedAt":"0001-01-01T00:00:00Z"}]'
expect "row 6 zero start time on a young head is pending" "pending:checks"

# The default fixture has no ready_for_review event, so the head commit is still
# the anchor here; r6-ready-unreported below covers the same check after a
# ready event.
new_case r6-start-unreported; age 2000
fixture checks "[{\"name\":\"lint\",\"bucket\":\"pending\",\"startedAt\":$(started 60)}]"
expect "row 6 unreported required check falls back to the commit" "error:execute:ci-timeout"

new_case r6-start-future; age 2000
fixture checks "[{\"name\":\"build\",\"bucket\":\"pending\",\"startedAt\":$(started -300)}]"
expect "row 6 start time in the future counts as just started" "pending:checks"

# A PR marked ready after its head commit registers its checks after the ready
# event (#2173), so the grace window and the fallbacks for a check with no start
# time or not yet reported run from the later of the head commit and the
# latest ready_for_review event. The ready time is read only when the head
# commit's anchor would have expired.
#
# graphql_calls: the script's own reads of the ready time. checks-newest.sh
# asks for the ready event too, with --include, and for the workflow files.
graphql_calls() {
    grep '^api graphql' "$CASE/calls.log" | grep -vc -e '--include' -e ' -f merge='
}
new_case r6-ready-grace; fixture checks '[]'; fixture rules '[]'; age 600; ready_ago 60
expect "row 6 zero checks, head 600 s old, ready 60 s ago: the grace window runs from the ready event" "pending:checks"
if [ "$(graphql_calls)" -eq 1 ]; then
    pass "row 6 the ready time is read once"
else
    fail "row 6 the ready time was read $(graphql_calls) times: $(cat "$CASE/calls.log")"
fi

new_case r6-ready-expired; fixture checks '[]'; fixture rules '[]'; age 600; ready_ago 300
expect "row 9 zero checks, ready 300 s ago" "awaiting:no-checks"

new_case r6-ready-old-head; fixture checks '[]'; fixture rules '[]'; age 2000; ready_ago 60
expect "row 6 zero checks, head 2000 s old, ready 60 s ago" "pending:checks"

new_case r6-ready-before-head; fixture checks '[]'; fixture rules '[]'; age 600; ready_ago 900
expect "row 9 ready event older than the head commit keeps the head anchor" "awaiting:no-checks"

new_case r6-ready-before-young-head; fixture checks '[]'; fixture rules '[]'; age 60; ready_ago 900
expect "row 6 young head after an old ready event" "pending:checks"

new_case r6-ready-future; fixture checks '[]'; fixture rules '[]'; age 600; ready_ago -300
expect "row 6 ready time in the future counts as just ready" "pending:checks"

new_case r6-ready-fails; fixture checks '[]'; fixture rules '[]'; age 600; failing ready
expect "row 9 unreadable ready time keeps the head anchor" "awaiting:no-checks"
if [ "$(graphql_calls)" -eq 3 ]; then
    pass "row 9 the ready read is retried like every other read"
else
    fail "row 9 the ready read was tried $(graphql_calls) times: $(cat "$CASE/calls.log")"
fi

new_case r6-ready-garbage; fixture checks '[]'; fixture rules '[]'; age 600
fixture ready 'not json'
expect "row 9 malformed ready read keeps the head anchor" "awaiting:no-checks"

new_case r6-ready-errors; fixture checks '[]'; fixture rules '[]'; age 600
fixture ready '{"data":null,"errors":[{"message":"Resource not accessible by integration"}]}'
expect "row 9 ready read with GraphQL errors keeps the head anchor" "awaiting:no-checks"

new_case r6-ready-bad-time; fixture checks '[]'; fixture rules '[]'; age 600
fixture ready '{"data":{"repository":{"pullRequest":{"timelineItems":{"nodes":[{"createdAt":"not-a-time"}]}}}}}'
expect "row 9 unreadable ready time value keeps the head anchor" "awaiting:no-checks"

new_case r6-ready-zero-start; age 2000; ready_ago 60
fixture checks '[{"name":"build","bucket":"pending","startedAt":"0001-01-01T00:00:00Z"}]'
expect "row 6 queued check on an old head, ready 60 s ago" "pending:checks"

new_case r6-ready-zero-start-late; age 3000; ready_ago 2000
fixture checks '[{"name":"build","bucket":"pending","startedAt":"0001-01-01T00:00:00Z"}]'
expect "row 6 queued check, ready past the deadline" "error:execute:ci-timeout"

new_case r6-ready-unreported; age 2000; ready_ago 60
fixture checks "[{\"name\":\"lint\",\"bucket\":\"pending\",\"startedAt\":$(started 60)}]"
expect "row 6 unreported required check on an old head, ready 60 s ago" "pending:checks"

new_case r6-ready-started-old; age 3000; ready_ago 60
fixture checks "[{\"name\":\"build\",\"bucket\":\"pending\",\"startedAt\":$(started 2000)}]"
expect "row 6 a check's own start time still sets its deadline" "error:execute:ci-timeout"

new_case r6-ready-unknown; view '.mergeStateStatus = "UNKNOWN"'; age 2000; ready_ago 60
expect "row 10 UNKNOWN stays on the head commit after a ready event" "awaiting:merge-state:UNKNOWN"

for C in r6-ready-none-ok r6-ready-none-grace r6-ready-none-fresh; do
    new_case "$C"; ready_ago 60
    case "$C" in
        r6-ready-none-ok) WANT="mergeable:squash:$HEAD" ;;
        r6-ready-none-grace) fixture checks '[]'; fixture rules '[]'; age 60; WANT="pending:checks" ;;
        r6-ready-none-fresh) age 2000; WANT="pending:checks"
            fixture checks "[{\"name\":\"build\",\"bucket\":\"pending\",\"startedAt\":$(started 60)}]" ;;
    esac
    expect "$C verdict" "$WANT"
    if [ "$(graphql_calls)" -eq 0 ]; then
        pass "$C reads no ready time while the head anchor holds"
    else
        fail "$C read the ready time: $(cat "$CASE/calls.log")"
    fi
done

new_case r7
expect "row 7 merge not requested" "awaiting:merge-not-requested" --repo o/r --pr 7 --merge false --expected-head "$HEAD"
if [ "$(calls 'branches/')" -eq 0 ] && [ "$(grep -cE '^api repos/o/r($| )' "$CASE/calls.log")" -eq 0 ]; then
    pass "row 7 reads no protection, rules, or merge methods"
else
    fail "row 7 read protection or methods: $(cat "$CASE/calls.log")"
fi

new_case r8-none
expect "row 8 expected head none" "awaiting:head-moved" --repo o/r --pr 7 --merge true --expected-head none
new_case r8-differs
expect "row 8 expected head differs" "awaiting:head-moved" --repo o/r --pr 7 --merge true --expected-head "$OTHER"

# The judged head comes before every row that reads checks or merge state, and
# after the ones that say the pull request is over.
new_case judged-same
expect "the judged head is the PR's" "awaiting:merge-not-requested" --repo o/r --pr 7 --merge false --expected-head "$HEAD" --judged-head "$HEAD"
new_case judged-differs; fixture checks '[{"name":"build","bucket":"pending"}]'
expect "the judged head differs, checks pending" "unjudged:head-moved" --repo o/r --pr 7 --merge false --expected-head "$HEAD" --judged-head "$OTHER"
new_case judged-none
expect "no judged head, checks green" "unjudged:head-moved" --repo o/r --pr 7 --merge true --expected-head "$HEAD" --judged-head none
new_case judged-bad
expect_usage "a malformed judged head" --repo o/r --pr 7 --merge true --expected-head "$HEAD" --judged-head abc

new_case r9; fixture checks '[]'; fixture rules '[]'; age 600
expect "row 9 no checks after the grace window" "awaiting:no-checks"

new_case r10; view '.mergeStateStatus = "UNKNOWN"'
expect "row 10 UNKNOWN within the deadline" "pending:merge-state"
new_case r10-late; view '.mergeStateStatus = "UNKNOWN"'; age 2000
expect "row 10 UNKNOWN past the deadline" "awaiting:merge-state:UNKNOWN"

for S in BLOCKED BEHIND UNSTABLE HAS_HOOKS; do
    new_case "r11-$S"; view ".mergeStateStatus = \"$S\""
    expect "row 11 $S" "awaiting:merge-state:$S"
done
new_case r11-rr; view '.mergeStateStatus = "BLOCKED" | .reviewDecision = "REVIEW_REQUIRED"'
expect "row 11 BLOCKED with review required" "awaiting:merge-state:BLOCKED:review=REVIEW_REQUIRED"
new_case r11-cr; view '.reviewDecision = "CHANGES_REQUESTED"'
expect "row 11 CLEAN with changes requested" "awaiting:merge-state:CLEAN:review=CHANGES_REQUESTED"

new_case r12-empty; fixture rules '[]'
expect "row 12 both sources empty" "awaiting:base-unprotected"
new_case r12-unreadable; failing branch "gh: Not Found (HTTP 404)"; failing rules
expect "row 12 classic 404 and rules failing" "awaiting:base-unprotected"

CLASSIC='{"name":"main","protected":true,"protection":{"enabled":true,"required_status_checks":{"enforcement_level":"everyone","contexts":["build"],"checks":[{"context":"build","app_id":null}]}}}'
new_case r12-classic; fixture rules '[]'; fixture branch "$CLASSIC"
expect "row 12 classic protection alone" "mergeable:squash:$HEAD"
new_case r12-classic-off; fixture rules '[]'; fixture branch "$(printf '%s' "$CLASSIC" | jq -c '.protected = false')"
expect "row 12 classic list but protected false" "awaiting:base-unprotected"
new_case r12-rules
expect "row 12 ruleset checks alone, classic protected false" "mergeable:squash:$HEAD"
new_case r12-rules-404; failing branch "gh: Not Found (HTTP 404)"
expect "row 12 ruleset checks alone, classic 404" "mergeable:squash:$HEAD"
new_case r12-rules-empty; fixture rules '[]'
expect "row 12 ruleset empty" "awaiting:base-unprotected"
new_case r12-rules-empty-list; fixture rules '[{"type":"required_status_checks","parameters":{"required_status_checks":[]}}]'
expect "row 12 ruleset check rule with an empty list" "awaiting:base-unprotected"

REVIEW_RULE='{"type":"pull_request","parameters":{"required_approving_review_count":1}}'
new_case r13; fixture rules "[$REVIEW_RULE]"
expect "row 13 rules require a review, none given" "awaiting:review"
new_case r13-approved; fixture rules "[$REVIEW_RULE]"; view '.reviewDecision = "APPROVED"'
expect "row 13 rules require a review, approved" "mergeable:squash:$HEAD"
new_case r13-zero; fixture rules '[{"type":"pull_request","parameters":{"required_approving_review_count":0}}]'
expect "row 13 a zero-review rule is no requirement" "awaiting:base-unprotected"

for P in .github/workflows/ci.yml .github/actions/setup/action.yml CODEOWNERS .github/CODEOWNERS docs/CODEOWNERS; do
    new_case "r14-$(printf '%s' "$P" | tr '/.' '__')"; fixture files "[{\"filename\":\"$P\"}]"
    expect "row 14 touches $P" "awaiting:workflow-change"
    view '.reviewDecision = "APPROVED"'
    expect "row 14 touches $P, approved" "mergeable:squash:$HEAD"
done
new_case r14-rename; fixture files '[{"filename":"old-ci.yml","previous_filename":".github/workflows/ci.yml"}]'
expect "row 14 renames a workflow away" "awaiting:workflow-change"

new_case r14-paged; view '.changedFiles = 101'
jq -nc '[range(0; 100) | {filename: "src/f\(.).go"}]' > "$CASE/files.out"
echo '[{"filename":".github/workflows/release.yml"}]' >> "$CASE/files.out"
expect "row 14 the 101st file, on the second page" "awaiting:workflow-change"
if grep -q '^api repos/o/r/pulls/7/files --paginate$' "$CASE/calls.log"; then
    pass "row 14 reads the paginated files endpoint"
else
    fail "row 14 did not read the paginated files endpoint: $(cat "$CASE/calls.log")"
fi
new_case r14-failing; failing files
expect "row 14 files read fails" "error:execute:status-read"
new_case r14-short; view '.changedFiles = 3'; fixture files '[{"filename":"a"},{"filename":"b"}]'
expect "row 14 list shorter than changedFiles" "error:execute:status-read"

new_case r15-failing; failing repo
expect "row 15 methods unreadable" "awaiting:merge-method-unresolved"
new_case r15-none; fixture repo '{"allow_squash_merge":false,"allow_merge_commit":false,"allow_rebase_merge":false}'
expect "row 15 no method allowed" "awaiting:merge-method-unresolved"

new_case r16-rebase; fixture repo '{"allow_squash_merge":false,"allow_merge_commit":false,"allow_rebase_merge":true}'
expect "row 16 rebase only" "mergeable:rebase:$HEAD"
new_case r16-merge; fixture repo '{"allow_squash_merge":false,"allow_merge_commit":true,"allow_rebase_merge":false}'
expect "row 16 merge only" "mergeable:merge:$HEAD"
new_case r16-squash-merge; fixture repo '{"allow_squash_merge":true,"allow_merge_commit":true,"allow_rebase_merge":false}'
expect "row 16 squash and merge" "mergeable:squash:$HEAD"
new_case r16-merge-rebase; fixture repo '{"allow_squash_merge":false,"allow_merge_commit":true,"allow_rebase_merge":true}'
expect "row 16 merge and rebase" "mergeable:merge:$HEAD"

new_case head-date-fallback; view '.commits = []'
jq -n '{commit: {committer: {date: ((now - 600) | todate)}}}' > "$CASE/commit.out"
expect "head date read from the commit when the snapshot lacks it" "mergeable:squash:$HEAD"

# ---------------------------------------------------------------------------
# Reads: failures, retries, and gh pr checks exit codes
# ---------------------------------------------------------------------------

new_case view-failing; failing view
START=$SECONDS
expect "PR view fails on every attempt" "error:execute:status-read"
ELAPSED=$((SECONDS - START))
if [ "$(calls '^pr view')" -eq 3 ] && [ "$ELAPSED" -lt 10 ]; then
    pass "PR view retried exactly 3 times inside the budget (${ELAPSED}s)"
else
    fail "PR view: $(calls '^pr view') attempts in ${ELAPSED}s, want 3 in under 10s"
fi

new_case checks-failing; failing checks
START=$SECONDS
expect "checks read fails on every attempt" "error:execute:status-read"
ELAPSED=$((SECONDS - START))
if [ "$(calls '^pr checks')" -eq 3 ] && [ "$ELAPSED" -lt 10 ]; then
    pass "checks read retried exactly 3 times inside the budget (${ELAPSED}s)"
else
    fail "checks read: $(calls '^pr checks') attempts in ${ELAPSED}s, want 3 in under 10s"
fi

new_case checks-recover; echo 1 > "$CASE/checks.rc.1"; echo 'HTTP 502' > "$CASE/checks.err.1"; echo 0 > "$CASE/checks.rc"
rm -f "$CASE/checks.out.1"; : > "$CASE/checks.out.1"
expect "checks read recovers on a retry" "mergeable:squash:$HEAD"

new_case checks-none; failing checks "no checks reported on the 'impl/x' branch"; fixture rules '[]'
expect "no-checks exit read as zero checks" "awaiting:no-checks"
if [ "$(calls '^pr checks')" -eq 1 ]; then
    pass "no-checks exit is not retried"
else
    fail "no-checks exit was retried: $(calls '^pr checks') calls"
fi

new_case checks-words-inside; failing checks "GraphQL: a line that holds the words no checks reported"; fixture rules '[]'
expect "a failed read whose error text holds the words inside a line isn't zero checks" "error:execute:status-read"
new_case checks-words-second; failing checks "HTTP 502: Bad Gateway
no checks reported on the 'impl/x' branch"; fixture rules '[]'
expect "gh's own line below another line still reads as zero checks" "awaiting:no-checks"
new_case checks-failed-and-none; failing checks "no checks reported on the 'impl/x' branch
checks-newest: failed at this head: lint (CI)"; fixture rules '[]'
expect "a check named as failed goes before gh's own line" "error:execute:ci"

new_case checks-exit8; echo 8 > "$CASE/checks.rc"; fixture checks '[{"name":"build","bucket":"pending"}]'
expect "pending exit 8 with JSON read as the JSON says" "pending:checks"
if [ "$(calls '^pr checks')" -eq 1 ]; then
    pass "pending exit 8 is not treated as a read failure"
else
    fail "pending exit 8 was retried: $(calls '^pr checks') calls"
fi
new_case checks-exit1-json; echo 1 > "$CASE/checks.rc"; fixture checks '[{"name":"build","bucket":"fail"}]'
expect "failing-checks exit with JSON read as the JSON says" "error:execute:ci"

new_case view-garbage; fixture view 'not json'
expect "unparseable PR view" "error:execute:status-read"
new_case view-bad-head; view '.headRefOid = "HEAD"'
expect "headRefOid outside its pattern" "error:execute:status-read"
new_case view-bad-base; view '.baseRefName = "main;rm"'
expect "baseRefName outside its pattern" "error:execute:status-read"

# ---------------------------------------------------------------------------
# EXECUTE_CI_WAIT_LIMIT_SECS fallbacks
# ---------------------------------------------------------------------------
#
# A pending check on a head 1000 s old is still waiting under the 1800 s
# fallback and one 1900 s old has timed out, so each bad value shows up as
# exactly 1800: not 0 or -5 (which would time out at 1000 s) and not the huge
# value (which would still be waiting at 1900 s).

for BAD in "" abc -5 0 99999999; do
    EXTRA_ENV="EXECUTE_CI_WAIT_LIMIT_SECS=$BAD"
    new_case "limit-fallback-1000"; fixture checks '[{"name":"build","bucket":"pending"}]'; age 1000
    expect "limit [$BAD] falls back to 1800 (1000 s old)" "pending:checks"
    new_case "limit-fallback-1900"; fixture checks '[{"name":"build","bucket":"pending"}]'; age 1900
    expect "limit [$BAD] falls back to 1800 (1900 s old)" "error:execute:ci-timeout"
done
EXTRA_ENV=""

# ---------------------------------------------------------------------------
# Confirm mode
# ---------------------------------------------------------------------------

CONFIRM_ARGS=(--repo o/r --pr 7 --merge true --expected-head "$HEAD" --confirm)

# The confirm window is counted in bash's SECONDS, which ticks on whole seconds,
# so a one-second window can end right after the first read when that read
# crosses a tick. The cases that need a later read run on a clock of their own:
# bash reads the file BASH_ENV names before it runs the script. `unset SECONDS`
# turns off bash's own counting and leaves an ordinary variable, which only the
# script's own `sleep` moves, so a read takes no time however slow it is and the
# number of reads is exact. The file unsets BASH_ENV, so the clock stays in the
# script under test and never reaches the gh stub. It leaves a `clock` file in
# the case's directory only when SECONDS really is an ordinary variable.
#
# "OPEN, OPEN, then MERGED" and "OPEN throughout" stay on bash's own SECONDS and
# the real sleep on purpose, so those stay tested. Neither depends on where in a
# second it starts: the first has a ten-second window for two sleeps, and the
# second gives the same answer after any number of reads.
CLOCK="$WORK/clock.sh"
cat > "$CLOCK" <<'CLOCK_FILE'
unset BASH_ENV
unset SECONDS
SECONDS=stopped
[ "$SECONDS" = stopped ] && : > "$GH_FIX/clock"
SECONDS=0
sleep() {
    SECONDS=$((SECONDS + $1))
    [ "$SECONDS" -le 60 ] && return 0
    echo "test clock: still reading after 60 seconds" >&2
    exit 1
}
CLOCK_FILE

# expect_clocked <reads> <label> <verdict> [args...] — expect on the test's
# clock, with exactly that many reads. A run the clock didn't reach fails by
# name instead of falling back to bash's own seconds.
expect_clocked() {
    local reads="$1" label="$2"
    shift
    BASH_ENV="$CLOCK" expect "$@"
    if [ ! -f "$CASE/clock" ]; then
        fail "$label: merge-verdict.sh didn't run on the test's clock (BASH_ENV not read, or SECONDS still bash's own)"
    elif [ "$(calls '^pr view')" -eq "$reads" ]; then
        pass "$label: made $reads reads"
    else
        fail "$label: made $(calls '^pr view') reads, want $reads"
    fi
}

new_case confirm-late
echo '{"state":"OPEN"}' > "$CASE/confirm.out.1"
echo '{"state":"OPEN"}' > "$CASE/confirm.out.2"
EXTRA_ENV="MERGE_CONFIRM_WAIT_SECS=10"
expect "confirm: OPEN, OPEN, then MERGED" "merged" "${CONFIRM_ARGS[@]}"
if [ "$(calls '^pr view')" -eq 3 ] && [ "$(wc -l < "$CASE/calls.log" | tr -d ' ')" -eq 3 ]; then
    pass "confirm made three state reads and nothing else"
else
    fail "confirm calls: $(cat "$CASE/calls.log")"
fi

new_case confirm-never; fixture confirm '{"state":"OPEN"}'
EXTRA_ENV="MERGE_CONFIRM_WAIT_SECS=2"
expect "confirm: OPEN throughout" "not-merged:merge-not-observed" "${CONFIRM_ARGS[@]}"
if grep -qv -- '--json state$' "$CASE/calls.log"; then
    fail "confirm evaluated another row: $(cat "$CASE/calls.log")"
else
    pass "confirm read only the PR state"
fi

new_case confirm-zero; fixture confirm '{"state":"OPEN"}'
EXTRA_ENV="MERGE_CONFIRM_WAIT_SECS=0"
expect "confirm: window 0 reads once" "not-merged:merge-not-observed" "${CONFIRM_ARGS[@]}"
[ "$(calls '^pr view')" -eq 1 ] && pass "confirm window 0 made one read" \
    || fail "confirm window 0 made $(calls '^pr view') reads"

# No answer is not the same as an answer other than MERGED: a window in which
# every read failed says so, and one OPEN or CLOSED in it, in any order, is an
# answer that a failed read doesn't take back.
new_case confirm-unreadable; failing confirm
EXTRA_ENV="MERGE_CONFIRM_WAIT_SECS=1"
expect_clocked 2 "confirm: every read fails" "not-merged:confirm-unreadable" "${CONFIRM_ARGS[@]}"

# A window of 2 has room for a second failed read after the answer, so a script
# that stops at its first failed read comes up one short.
EXTRA_ENV="MERGE_CONFIRM_WAIT_SECS=2"
for state in OPEN CLOSED; do
    new_case "confirm-$state-then-unreadable"; failing confirm
    echo "{\"state\":\"$state\"}" > "$CASE/confirm.out.1"; echo 0 > "$CASE/confirm.rc.1"
    expect_clocked 3 "confirm: $state, then failed reads" "not-merged:merge-not-observed" "${CONFIRM_ARGS[@]}"

    new_case "confirm-unreadable-then-$state"; fixture confirm "{\"state\":\"$state\"}"
    echo 1 > "$CASE/confirm.rc.1"; : > "$CASE/confirm.out.1"
    expect_clocked 3 "confirm: a failed read, then $state" "not-merged:merge-not-observed" "${CONFIRM_ARGS[@]}"
done

new_case confirm-unreadable-then-merged
echo 1 > "$CASE/confirm.rc.1"; : > "$CASE/confirm.out.1"
expect_clocked 2 "confirm: a failed read, then MERGED" "merged" "${CONFIRM_ARGS[@]}"

EXTRA_ENV="MERGE_CONFIRM_WAIT_SECS=0"
new_case confirm-garbled; fixture confirm '{"state":"SOMETHING"}'
expect "confirm: a state GitHub doesn't have is no answer" "not-merged:confirm-unreadable" "${CONFIRM_ARGS[@]}"
new_case confirm-not-json; fixture confirm '<html>'
expect "confirm: a read that isn't JSON is no answer" "not-merged:confirm-unreadable" "${CONFIRM_ARGS[@]}"

new_case confirm-first
EXTRA_ENV=""
expect "confirm: MERGED on the first read" "merged" "${CONFIRM_ARGS[@]}"
[ "$(wc -l < "$CASE/calls.log" | tr -d ' ')" -eq 1 ] && pass "confirm on an already-merged PR made exactly one read" \
    || fail "confirm on an already-merged PR made: $(cat "$CASE/calls.log")"

new_case confirm-wide
EXTRA_ENV="MERGE_CONFIRM_WAIT_SECS=25"
expect "confirm: a wider window is ignored" "merged" "${CONFIRM_ARGS[@]}"
grep -q 'ignoring MERGE_CONFIRM_WAIT_SECS' <<<"$ERR" && pass "confirm window 25 refused with a diagnostic" \
    || fail "confirm window 25 was not refused: $ERR"
EXTRA_ENV=""

new_case confirm-merge-false
expect "confirm with --merge false" "merged" --repo o/r --pr 7 --merge false --expected-head none --confirm

# ---------------------------------------------------------------------------
# Isolation: no stdin, no workflow engine
# ---------------------------------------------------------------------------

TOOLS="$WORK/tools"
mkdir -p "$TOOLS"
ln -s "$(command -v jq)" "$TOOLS/jq"
ln -s "$(command -v bash)" "$TOOLS/bash"
BARE_PATH="$TOOLS:/usr/bin:/bin"
if PATH="$BARE_PATH" command -v koto >/dev/null 2>&1; then
    fail "isolation: koto is reachable from $BARE_PATH, so the absence case proves nothing"
else
    for C in r1 r6-pending r12-empty r14-paged r16-merge; do
        CASE="$WORK/cases/$C"
        rm -f "$CASE"/*.count
        : > "$CASE/calls.log"
        WANT=$(printf 'merge\nyes\n' | GH_FIX="$CASE" PATH="$BIN:$PATH" bash "$VERDICT" --repo o/r --pr 7 --merge true --expected-head "$HEAD" 2>/dev/null)
        rm -f "$CASE"/*.count
        GOT=$(GH_FIX="$CASE" PATH="$BIN:$BARE_PATH" bash "$VERDICT" --repo o/r --pr 7 --merge true --expected-head "$HEAD" </dev/null 2>/dev/null)
        if [ -n "$WANT" ] && [ "$WANT" = "$GOT" ]; then
            pass "isolation: [$C] same verdict with stdin closed and no koto on PATH ($GOT)"
        else
            fail "isolation: [$C] normal [$WANT] vs isolated [$GOT]"
        fi
    done
fi

# ---------------------------------------------------------------------------
# Static checks over both scripts
# ---------------------------------------------------------------------------

non_comment() {
    grep -v -E '^[[:space:]]*#' "$1"
}

for S in "$VERDICT" "$EXEC"; do
    NAME=$(basename "$S")
    HITS=$(non_comment "$S" | grep -nE 'koto|wip/|/dev/stdin')
    if [ -z "$HITS" ]; then
        pass "static: $NAME names no workflow engine, wip/, or /dev/stdin"
    else
        fail "static: $NAME: $HITS"
    fi
done

# bare_reads <file> — prints every non-comment `read` that takes its input from
# neither a here-string, a redirect, nor the redirect on its enclosing loop's
# `done`. A `while ... read` line is resolved by the next `done` line.
bare_reads() {
    awk '
        /^[[:space:]]*#/ { next }
        {
            line = $0
            if (pending != "" && line ~ /^[[:space:]]*done([[:space:]]|;|$)/) {
                if (line !~ /done[[:space:]]*<(<<)?/) print pending
                pending = ""
            }
            if (line ~ /(^|[;&|({[:space:]])read([[:space:]]|$)/) {
                rest = line
                sub(/.*(^|[;&|({[:space:]])read([[:space:]]|$)/, "", rest)
                if (rest ~ /</) next
                if (line ~ /while[[:space:]]/) {
                    if (line ~ /done[[:space:]]*</) next
                    pending = FILENAME ":" NR ": " line
                    next
                }
                print FILENAME ":" NR ": " line
            }
        }
        END { if (pending != "") print pending }
    ' "$1"
}

SAMPLE_OK="$WORK/read-ok.sh"
SAMPLE_BAD="$WORK/read-bad.sh"
cat > "$SAMPLE_OK" <<'EOF'
while IFS= read -r line; do
    echo "$line"
done <<<"$files"
read -r first <<<"$files"
read -r second < "$somefile"
EOF
cat > "$SAMPLE_BAD" <<'EOF'
read -r answer
EOF
if [ -z "$(bare_reads "$SAMPLE_OK")" ] && [ -n "$(bare_reads "$SAMPLE_BAD")" ]; then
    pass "static: the read check passes redirected reads and flags a bare one"
else
    fail "static: the read check misjudged its samples: ok [$(bare_reads "$SAMPLE_OK")] bad [$(bare_reads "$SAMPLE_BAD")]"
fi
for S in "$VERDICT" "$EXEC"; do
    BARE=$(bare_reads "$S")
    if [ -z "$BARE" ]; then
        pass "static: $(basename "$S") has no read from the terminal or caller's stdin"
    else
        fail "static: bare read: $BARE"
    fi
done

for S in "$VERDICT" "$EXEC"; do
    CODE=$(non_comment "$S")
    if grep -q '^set -uo pipefail$' "$S" \
        && ! grep -qE 'declare -A|mapfile|readarray|\$\{[A-Za-z_]+,,\}|\$\{[A-Za-z_]+\^\^\}|\|&' <<<"$CODE"; then
        pass "static: $(basename "$S") uses set -uo pipefail and no bash 4 feature"
    else
        fail "static: $(basename "$S") misses set -uo pipefail or uses a bash 4 feature"
    fi
    if grep -qE 'date -[dj]|date --date' <<<"$CODE"; then
        fail "static: $(basename "$S") uses platform date arithmetic"
    else
        pass "static: $(basename "$S") does no platform date arithmetic"
    fi
done

# ---------------------------------------------------------------------------
# Grammar: every verdict any case produced matches the header's list
# ---------------------------------------------------------------------------

GRAMMAR="$WORK/grammar"
sed -n 's/^#   \(\^.*\$\)$/\1/p' "$VERDICT" > "$GRAMMAR"
if [ "$(wc -l < "$GRAMMAR" | tr -d ' ')" -ge 7 ]; then
    pass "grammar: the header lists $(wc -l < "$GRAMMAR" | tr -d ' ') anchored patterns"
else
    fail "grammar: the header lists too few anchored patterns: $(cat "$GRAMMAR")"
fi
UNMATCHED=$(sort -u "$VERDICT_LOG" | grep -v -E -f "$GRAMMAR")
if [ -s "$VERDICT_LOG" ] && [ -z "$UNMATCHED" ]; then
    pass "grammar: all $(sort -u "$VERDICT_LOG" | wc -l | tr -d ' ') distinct verdicts match the header"
else
    fail "grammar: verdicts outside the header grammar: $UNMATCHED"
fi

echo ""
echo "merge-verdict_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
