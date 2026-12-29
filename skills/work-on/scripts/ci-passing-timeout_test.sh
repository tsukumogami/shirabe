#!/usr/bin/env bash
# ci-passing-timeout_test.sh -- does ci_passing read green on a passing pull
# request whose check reads take pr-checks.sh's REST fallback and run longer
# than koto's 30-second command-gate default (#1809)?
#
# A command gate with no `timeout:` of its own runs under koto's 30 s
# default, and koto reads a gate it killed as exit -1, which no ci_monitor
# edge matches: the run holds at ci_monitor however green its checks are.
# The REST fallback (GitHub refusing the check read, #1132) is several reads
# in a row, and on a loaded host one pass took about 28 s, so the gate's whole
# command didn't fit.
#
# Two parts:
#
#   declared  koto's own compile of work-on.md and execute.md gives ci_passing
#             and owned_ci_passing a timeout of at least MIN_TIMEOUT seconds.
#             Read from the compiled template, so it is the value koto runs.
#             The gates that count a unit's edited tests are checked too, each
#             in its own state, for at least MIN_COUNTING_TIMEOUT seconds
#             (#3061): counting 228 edited tests outran the default.
#   slow      the SHIPPED ci_monitor block, with ci_passing's command and
#             timeout unchanged (merge_state_clean and probe_value_absent
#             stubbed to pass, ci_pass_counting a stub terminal), run under
#             real koto against a stub gh that refuses the check read and
#             answers the fallback green, slowly. One tick must reach
#             ci_pass_counting.
#
# Why the slow case sleeps: the only way to show the gate no longer runs
# under the 30 s default is to make its command take longer than that. The
# stub sleeps SLEEP_PER_READ seconds on each of the fallback's five REST
# reads and on the two checks-newest.sh makes to judge its list, about 49 s in
# all, so this file takes that long. It is one case on purpose. skills/work-on/scripts/pr-checks_test.sh covers what the fallback
# lists and how the gate filter reads it; this file covers only the time limit.
#
# Usage: ci-passing-timeout_test.sh
# Exit codes: 0 all pass, 1 any failed, 0 with a skip notice when koto is absent.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-fixture.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../../.." && pwd)
WORK_ON="$REPO_ROOT/skills/work-on/koto-templates/work-on.md"
EXECUTE="$REPO_ROOT/skills/execute/koto-templates/execute.md"

# The fallback's five reads took about 28 s by hand on a loaded host, so about
# 39 s with the two that judge its list, and the not-green path can make up to
# three passes, about 118 s; a limit under 120 s has no room for them.
MIN_TIMEOUT=120
SLEEP_PER_READ=7

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }
skip() { echo "SKIP: $*"; }

command -v jq >/dev/null || { echo "ci-passing-timeout_test: jq is required" >&2; exit 1; }
command -v git >/dev/null || { echo "ci-passing-timeout_test: git is required" >&2; exit 1; }
if ! command -v koto >/dev/null 2>&1; then
    skip "koto not on PATH; the gate's time limit can't be read or run without the engine"
    exit 0
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/ci-passing-timeout-test.XXXXXX") || exit 1
cleanup() { rm -rf "$T"; return 0; }
ktg_on_exit cleanup

# ---------------------------------------------------------------------------
# Declared: the limit koto compiles for each CI-green gate
# ---------------------------------------------------------------------------

# compiled_timeout <template> <gate>: the gate's timeout in koto's compiled
# template, in whichever state carries it; 0 when it sets none (koto's
# default), empty when the template doesn't compile or has no such gate.
compiled_timeout() {
    local json
    json=$(koto template compile "$1" 2>/dev/null | tail -n 1) || return 1
    [ -f "$json" ] || return 1
    jq -r --arg g "$2" '[.states[] | .gates[$g]? // empty | .timeout // 0] | first // empty' "$json"
}

for entry in "$WORK_ON:ci_passing" "$EXECUTE:owned_ci_passing"; do
    template="${entry%:*}"
    gate="${entry##*:}"
    got=$(compiled_timeout "$template" "$gate")
    if [ -z "$got" ]; then
        fail "$gate: could not read its compiled timeout from $(basename "$template")"
    elif [ "$got" -ge "$MIN_TIMEOUT" ]; then
        pass "$gate declares a timeout of $got s (at least $MIN_TIMEOUT)"
    else
        fail "$gate declares a timeout of $got s; 0 is koto's 30 s default, and it needs at least $MIN_TIMEOUT"
    fi
done

# The gates that count a unit's edited tests. Two of the names are used in more
# than one state, so each is read from its own state. Counting 228 edited tests
# took about 26 s of processor time, which a busy machine can stretch several
# times over.
MIN_COUNTING_TIMEOUT=180

# state_timeout <template> <state> <gate>: compiled_timeout for one state.
state_timeout() {
    local json
    json=$(koto template compile "$1" 2>/dev/null | tail -n 1) || return 1
    [ -f "$json" ] || return 1
    jq -r --arg s "$2" --arg g "$3" '.states[$s].gates[$g] // empty | .timeout // 0' "$json"
}

for entry in pass_counting:fix_green pass_counting:tests_counted \
    pr_precheck:tests_still_counted \
    ci_pass_counting:fix_green ci_pass_counting:tests_counted; do
    state="${entry%%:*}"
    gate="${entry##*:}"
    got=$(state_timeout "$WORK_ON" "$state" "$gate")
    if [ -z "$got" ]; then
        fail "$state/$gate: could not read its compiled timeout from $(basename "$WORK_ON")"
    elif [ "$got" -ge "$MIN_COUNTING_TIMEOUT" ]; then
        pass "$state/$gate declares a timeout of $got s (at least $MIN_COUNTING_TIMEOUT)"
    elif [ "$got" -eq 0 ]; then
        fail "$state/$gate declares no timeout, so koto stops it after its 30-second default; it needs at least $MIN_COUNTING_TIMEOUT s"
    else
        fail "$state/$gate declares a timeout of $got s; it needs at least $MIN_COUNTING_TIMEOUT"
    fi
done

# ---------------------------------------------------------------------------
# Slow: the shipped ci_monitor, a passing pull request, the fallback past 30 s
# ---------------------------------------------------------------------------

R=acme/widgets
BRANCH=impl/x
H=1111111111111111111111111111111111111111
FIX="$T/fixture"
mkdir -p "$T/bin" "$FIX" || exit 1

# gh, as GitHub answers a fine-grained token that can't read check runs:
#   pr list ...            pull request 7 on the branch
#   pr checks ...          the refusal, exit 1
#   pr view ...            pull request 7 at head $H, base main
#   api --method GET ...   the fallback's five reads: one passing run with one
#                          passing job, no statuses, an unprotected base and no
#                          rules; then the runs again, to judge the list; each
#                          sleeps SLEEP_PER_READ seconds first
#   api graphql ...        when pull request 7 was marked ready: never, after
#                          the same sleep
# A call for another pull request, repository or head is refused.
# koto runs the gate in a cleared environment, so the stub finds its fixture
# beside itself rather than through a variable.
cat > "$T/bin/gh" <<STUB
#!/usr/bin/env bash
FIX="$FIX"
H="$H"
R="$R"
BRANCH="$BRANCH"
SLEEP_PER_READ="$SLEEP_PER_READ"
STUB
cat >> "$T/bin/gh" <<'STUB'
args="$*"
nl='
'
echo "${args//$nl/ }" >> "$FIX/gh.log"
jqf=""
prev=""
for a in "$@"; do
    [ "$prev" = "--jq" ] && jqf="$a"
    prev="$a"
done
out() { if [ -n "$jqf" ]; then jq -r "$jqf"; else cat; fi; }
case "$1 ${2:-}" in
    "pr checks"|"pr view") [ "${3:-}" = 7 ] || { echo "gh stub: not pull request 7: $args" >&2; exit 1; } ;;
esac
case "$1 ${2:-}" in
    "pr list") echo '[{"number": 7}]' | out ;;
    "pr checks")
        echo "GraphQL: Resource not accessible by personal access token (node.statusCheckRollup)" >&2
        exit 1 ;;
    "pr view")
        jq -n --arg u "https://github.com/$R/pull/7" --arg h "$H" --arg b "$BRANCH" \
            '{url: $u, headRefOid: $h, headRefName: $b, baseRefName: "main"}' | out ;;
    "api graphql")
        case "$args" in
            "api graphql --include -f owner=${R%%/*} -f name=${R#*/} -F pr=7 "*READY_FOR_REVIEW_EVENT*" --hostname github.com") ;;
            *) echo "gh stub: not the ready read of pull request 7: $args" >&2; exit 1 ;;
        esac
        sleep "$SLEEP_PER_READ"
        printf 'HTTP/2.0 200 OK\r\nDate: %s\r\n\r\n' "$(jq -nr 'now | strftime("%a, %d %b %Y %H:%M:%S GMT")')"
        echo '{"data": {"repository": {"pullRequest": {"state": "OPEN", "isDraft": false, "mergeable": "MERGEABLE", "updatedAt": "2020-01-01T00:00:00Z", "timelineItems": {"nodes": []}}}}}' ;;
    "api --method")
        sleep "$SLEEP_PER_READ"
        case "${3:-} ${4:-}" in
            "GET repos/$R/actions/runs?head_sha=$H&per_page=100")
                jq -n --arg h "$H" --arg r "$R" '{total_count: 1, workflow_runs: [{id: 100, name: "CI",
                    workflow_id: 5, event: "pull_request", head_sha: $h, status: "completed",
                    conclusion: "success", run_attempt: 1, created_at: "2026-11-13T07:00:00Z",
                    run_started_at: "2026-11-13T07:00:00Z", html_url: "https://github.com/\($r)/actions/runs/100"}]}' ;;
            "GET repos/$R/actions/runs/100/jobs?"*)
                jq -n --arg r "$R" '{total_count: 1, jobs: [{id: 1001, run_id: 100, name: "test",
                    status: "completed", conclusion: "success", started_at: "2026-11-13T07:01:00Z",
                    completed_at: "2026-11-13T07:02:00Z", run_attempt: 1,
                    steps: [{name: "step", conclusion: "success"}],
                    html_url: "https://github.com/\($r)/actions/runs/100/job/1001"}]}' ;;
            "GET repos/$R/commits/$H/status?"*) echo '{"state": "pending", "total_count": 0, "statuses": []}' ;;
            "GET repos/$R/rules/branches/main"*) echo '[]' ;;
            "GET repos/$R/branches/main") echo '{"protected": false}' ;;
            *) echo "gh stub: unexpected path: $*" >&2; exit 1 ;;
        esac ;;
    *) echo "gh stub: unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$T/bin/gh" || exit 1

# The repository the gate runs in, on the pull request's branch.
REPO="$T/repo"
mkdir -p "$REPO" || exit 1
git -C "$REPO" init -q || exit 1
git -C "$REPO" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init || exit 1
git -C "$REPO" checkout -q -b "$BRANCH" || exit 1

# The shipped ci_monitor block, as ci-monitor-role_test.sh reads it.
CI_MONITOR=$(awk '
    $0 == "  ci_monitor:" { found = 1; print; next }
    found && /^  [a-zA-Z_][a-zA-Z0-9_]*:$/ { exit }
    found { print }
' "$WORK_ON")
[ -n "$CI_MONITOR" ] || { echo "ci-passing-timeout_test: ci_monitor not found in $WORK_ON" >&2; exit 1; }

# Every gate but ci_passing passes, so the tick routes on ci_passing alone.
STUBBED=$(printf '%s\n' "$CI_MONITOR" | awk '
    /^      [a-z_]+:$/ { gate = $1; sub(/:$/, "", gate) }
    /^        command:/ && gate != "ci_passing" { print "        command: \"exit 0\""; next }
    { print }
')

cat > "$T/fixture.md" <<FIXTURE
---
name: ci-passing-timeout-fixture
version: "1.0"
description: Fixture running the shipped ci_passing gate past koto's default time limit.
initial_state: start
variables:
  PLUGIN_ROOT:
    description: Plugin root ci_passing reaches pr-checks.sh through
    required: false
  CI_WAIT:
    description: ci_passing passes it to ci-relevant.sh; empty here, and the repository has no map, so the gate reads every check
    required: false
states:
  start:
    transitions:
      - target: ci_monitor
$STUBBED
  ci_pass_counting:
    terminal: true
  hosted_record:
    terminal: true
  verification_ready:
    terminal: true
  verification_plan:
    terminal: true
  # The hand-back every stop passes on its way to done_blocked; with
  # nothing taken it passes at once, so the fixture passes straight through.
  release_issue:
    transitions:
      - target: done_blocked
  done_blocked:
    terminal: true
    failure: true
    accepts:
      failure_reason:
        type: string
---

## start
Stand-in for pr_creation.

## ci_monitor
Green CI routes on the gates.

## ci_pass_counting
Stand-in terminal: green CI reached it.

## hosted_record
Stand-in terminal for the hosted-of-record read; a run with no record never reaches it.

## verification_ready
Stand-in terminal for the hosted-twin re-check's way back; its gate is stubbed to pass.

## verification_plan
Stand-in terminal for the zero-checks way back; its gate is stubbed to pass.

## release_issue
Hand-back.

## done_blocked
Blocked.
FIXTURE
# The cut-out states name unit_ended: its shipped declarations.
unit_ended_fixture "$WORK_ON" "$T/fixture.md" || exit 1

SESSION="ci-timeout-$$"
STARTED=$(date +%s)
RESP=$(cd "$REPO" && env PATH="$T/bin:$PATH" koto init "$SESSION" --template "$T/fixture.md" \
    --var PLUGIN_ROOT="$REPO_ROOT" >/dev/null 2>"$T/init.err" \
    && env PATH="$T/bin:$PATH" koto next "$SESSION" --no-cleanup 2>"$T/next.err")
TOOK=$(( $(date +%s) - STARTED ))
STATE=$(printf '%s' "$RESP" | jq -r '.state // empty' 2>/dev/null)

# A run that didn't reach ci_pass_counting always reports the gate's own
# finding: on a 30 s limit koto kills the gate at 30 s, so the tick can take
# exactly 30 s, and the timeout is still the reason. The duration check only
# means something for a run that got through.
if [ "$STATE" != "ci_pass_counting" ]; then
    # The gate's own finding, which on a 30 s limit says the command timed out.
    why=$(printf '%s' "$RESP" | jq -r '[.blocking_conditions[]? | select(.name == "ci_passing") | .failure.findings[]?.message] | join("; ")' 2>/dev/null)
    fail "slow: after $TOOK s the run is at [${STATE:-no state}], not ci_pass_counting: ${why:-$(head -c 400 "$T/init.err" "$T/next.err" 2>/dev/null)}"
elif [ "$TOOK" -le 30 ]; then
    fail "slow: the tick reached ci_pass_counting in $TOOK s; the stub's reads must run past 30 s for this case to mean anything (gh calls: $(wc -l < "$FIX/gh.log" 2>/dev/null))"
else
    pass "slow: a passing pull request read through the fallback in $TOOK s reaches ci_pass_counting"
fi

echo
echo "ci-passing-timeout_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" = 0 ]
