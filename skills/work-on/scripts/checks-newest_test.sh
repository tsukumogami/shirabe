#!/usr/bin/env bash
# checks-newest_test.sh -- are a pull request's checks judged by the newest run
# of each workflow at its head (#3588)?
#
# Every case drives a reader, never checks-newest.sh alone: pr-checks.sh,
# /work-on's wait (ci-relevant.sh over pr-checks.sh) or the verdict before a
# merge (merge-verdict.sh). gh is a stub on PATH that answers from the case's
# fixture, so nothing reaches GitHub. Times are offsets in seconds from the
# moment the pull request was marked ready.
#
# Usage: checks-newest_test.sh
# Exit codes: 0 all pass, 1 any failed.
#
# Bash 3.2: no associative arrays, no mapfile.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../../.." && pwd)
VERDICT="$REPO_ROOT/skills/execute/scripts/merge-verdict.sh"
# shellcheck source=../../../scripts/lib/koto-gates.sh
. "$REPO_ROOT/scripts/lib/koto-gates.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/checks-newest-test.XXXXXX") || exit 1
cleanup() { rm -rf "$T"; return 0; }
ktg_on_exit cleanup

R=acme/widgets
H=1111111111111111111111111111111111111111
FIX="$T/fixture"
WF=.github/workflows

# ---------------------------------------------------------------------------
# Stubs
# ---------------------------------------------------------------------------

# The work-on scripts, with a run-verification.sh that prints the case's
# relevant set.
mkdir -p "$T/bin" "$T/work-on" || exit 1
cp "$SCRIPT_DIR"/*.sh "$SCRIPT_DIR"/*.jq "$T/work-on/" || exit 1
printf '#!/usr/bin/env bash\ncat "${GH_FIXTURE:?}/set"\n' > "$T/work-on/run-verification.sh"

# gh: `pr checks` and `pr view` answer checks.json and view.json with --jq
# applied; `api` answers the runs, a run's jobs, and the two GraphQL reads (the
# workflow files when the call names a merge ref, else the pull request).
# --include puts GitHub's Date header, from $FIX/date, before the body.
# <key>.fail makes that read fail with its text; checks.fail is GitHub's
# refusal of the check list, and pr-checks.sh then builds it from the jobs.
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
FIX="${GH_FIXTURE:?}"
echo "$*" >> "$FIX/gh.log"
jqf="" prev="" include=0
for a in "$@"; do
    [ "$prev" = "--jq" ] && jqf="$a"
    case "$a" in -i|--include) include=1 ;; esac
    prev="$a"
done
out() { if [ -n "$jqf" ]; then jq -r "$jqf"; else cat; fi; }
serve() {
    if [ -f "$FIX/$1.fail" ]; then cat "$FIX/$1.fail" >&2; exit 1; fi
    if [ "$include" = 1 ]; then printf 'HTTP/2.0 200 OK\r\nDate: %s\r\n\r\n' "$(cat "$FIX/date")"; fi
    cat "$2" | out
}
lines() { cat "$2" 2>/dev/null | jq -s "$3" > "$FIX/answer"; serve "$1" "$FIX/answer"; }
case "$*" in
    "pr checks"*) serve checks "$FIX/checks.json" ;;
    "pr list --head impl/x "*) echo 7 ;;
    "pr view"*) out < "$FIX/view.json" ;;
    "pr comment"*) echo "$*" >> "$FIX/comments" ;;
    "api "*"merge="*) serve files "$FIX/files.json" ;;
    "api "*graphql*) serve facts "$FIX/facts.json" ;;
    "api "*"/actions/runs?"*) lines runs "$FIX/runs.list" '{total_count: length, workflow_runs: .}' ;;
    "api "*"/actions/runs/"*"/jobs"*)
        args="$*"; id="${args#*/actions/runs/}"; id="${id%%/*}"
        case "$id" in ""|*[!0-9]*) echo "gh stub: no run id in: $args" >&2; exit 1 ;; esac
        # A run no case gave a job is a 404, never an empty list.
        [ -f "$FIX/jobs-$id.list" ] || [ -f "$FIX/jobs-$id.fail" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
        lines "jobs-$id" "$FIX/jobs-$id.list" '{total_count: length, jobs: .}' ;;
    "api "*"/commits/"*"/status?"*) echo '{"total_count": 0, "statuses": []}' ;;
    "api "*"/rules/branches/main"*) echo '[]' ;;
    "api "*"/branches/main"*) echo '{"protected": false}' ;;
    "api "*"/actions/workflows?"*) touch "$FIX/disabled"
        jq -nR '{workflows: [inputs | {path: ., state: "disabled_manually"}]}' "$FIX/disabled" > "$FIX/answer"; serve workflows "$FIX/answer" ;;
    *) echo "gh stub: unexpected call: $*" >&2; exit 1 ;;
esac
STUB
# koto answers with the pull request /execute's run recorded, and nothing else.
cat > "$T/bin/koto" <<'STUB'
#!/usr/bin/env bash
case "$*" in
    "context get execute-s repos") echo acme/widgets ;;
    "context get execute-s settled_branch") echo impl/x ;;
    *) exit 1 ;;
esac
STUB
# git answers the branch /work-on's gate asks for, and is git otherwise.
REAL_GIT=$(command -v git) || exit 1
cat > "$T/bin/git" <<STUB
#!/usr/bin/env bash
[ "\$*" != "rev-parse --abbrev-ref HEAD" ] || { echo impl/x; exit 0; }
exec "$REAL_GIT" "\$@"
STUB
chmod +x "$T/bin/gh" "$T/bin/koto" "$T/bin/git" "$T/work-on/run-verification.sh" || exit 1
# No case may reach GitHub: the gh every call below finds has to be the stub.
[ -s "$T/bin/gh" ] && [ "$(PATH="$T/bin:$PATH" command -v gh)" = "$T/bin/gh" ] \
    || { echo "the gh stub is not in place" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

LISTENS='on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]'
QUIET='on:
  pull_request:
    branches: [main]'

iso() { jq -nr --argjson t "$1" '$t | todateiso8601'; }
at() { iso $((READY + $1)); }

# fixture [seconds since ready]: an open pull request, marked ready that long
# ago (300 by default), mergeable, with no run, no check and no workflow.
fixture() {
    rm -rf "$FIX" && mkdir -p "$FIX" || exit 1
    READY=$(($(date -u +%s) - ${1:-300}))
    clock "${1:-300}"
    jq -n --arg h "$H" --arg d "$(at -30)" --arg u "https://github.com/$R/pull/7" '{number: 7, url: $u, state: "OPEN",
        isDraft: false, headRefOid: $h, headRefName: "impl/x", baseRefName: "main", mergeStateStatus: "CLEAN",
        reviewDecision: "", changedFiles: 1, commits: [{oid: $h, committedDate: $d}]}' > "$FIX/view.json"
    jq -n --arg h "$H" --arg r "$(at 0)" --arg u "https://github.com/$R/pull/7" '{data: {repository: {pullRequest: {
        url: $u, headRefOid: $h, isDraft: false, mergeable: "MERGEABLE", state: "OPEN", updatedAt: $r,
        timelineItems: {nodes: [{createdAt: $r}]}}}}}' > "$FIX/facts.json"
    echo '{"data": {"repository": {"merge": {"entries": []}, "head": {"entries": []}, "base": {"entries": []}}}}' > "$FIX/files.json"
    echo '[]' > "$FIX/checks.json"
    : > "$FIX/runs.list"; : > "$FIX/set"; : > "$FIX/gh.log"
}
# clock <offset>: the time GitHub answers with.
clock() { jq -nr --argjson t "$((READY + $1))" '$t | strftime("%a, %d %b %Y %H:%M:%S GMT")' > "$FIX/date"; }
edit() { jq "$2" "$FIX/$1.json" > "$FIX/edit" && mv "$FIX/edit" "$FIX/$1.json"; }
never_draft() { edit facts '.data.repository.pullRequest.timelineItems.nodes = []'; }
# workflow <file> <text>: at the merge commit and on the default branch.
workflow() {
    jq --arg n "$1" --arg t "$2" '.data.repository |= map_values(.entries += [{name: $n, type: "blob", object: {text: $t, isTruncated: false}}])' \
        "$FIX/files.json" > "$FIX/edit" && mv "$FIX/edit" "$FIX/files.json"
}
# run_ <id> <file> <created offset> <status> <conclusion|null> [attempt] [pull request]
# A second or later attempt starts 2 s after "ready"; the run keeps its creation time.
run_() {
    local started="$3"
    [ "${6:-1}" = 1 ] || started=2
    jq -nc --argjson id "$1" --arg f "$2" --arg at "$(at "$3")" --arg started "$(at "$started")" --arg s "$4" --arg c "$5" --argjson a "${6:-1}" \
        --argjson pr "${7:-7}" --arg h "$H" --arg r "$R" --arg w "$WF" '{id: $id, name: ($f | rtrimstr(".yml")),
        path: "\($w)/\($f)", workflow_id: ($f | explode | add), event: "pull_request", head_sha: $h, status: $s,
        conclusion: (if $c == "null" then null else $c end), run_attempt: $a, created_at: $at, run_started_at: $started,
        pull_requests: [{number: $pr}], html_url: "https://github.com/\($r)/actions/runs/\($id)"}' >> "$FIX/runs.list"
}
# job_ <run> <name> <status> <conclusion|null> [attempt] [started offset]
job_() {
    jq -nc --argjson run "$1" --arg n "$2" --arg s "$3" --arg c "$4" --argjson a "${5:-1}" --arg at "$(at "${6:-5}")" --arg r "$R" \
        '{id: ($run * 10 + $a), name: $n, status: $s, conclusion: (if $c == "null" then null else $c end), run_attempt: $a,
          started_at: $at, completed_at: null, html_url: "https://github.com/\($r)/actions/runs/\($run)/job/\($run * 10 + $a)"}' \
        >> "$FIX/jobs-$1.list"
}
# check <name> <file> <run> <bucket> [started offset]: one entry of GitHub's list.
check() {
    jq --arg n "$1" --arg w "${2%.yml}" --argjson run "$3" --arg b "$4" --arg at "$(at "${5:-5}")" --arg r "$R" \
        '. + [{name: $n, workflow: $w, link: "https://github.com/\($r)/actions/runs/\($run)/job/\($run)9", bucket: $b,
               state: ({pass: "SUCCESS", skipping: "SKIPPED", fail: "FAILURE", cancel: "CANCELLED", pending: "IN_PROGRESS"}[$b]),
               description: "", event: "pull_request", startedAt: $at, completedAt: ""}]' \
        "$FIX/checks.json" > "$FIX/edit" && mv "$FIX/edit" "$FIX/checks.json"
}
# status_ <name> <link>: a passed commit status, which has no workflow or event.
status_() {
    jq --arg n "$1" --arg l "$2" '. + [{name: $n, workflow: "", link: $l, bucket: "pass", state: "SUCCESS", event: "", startedAt: "", completedAt: "", description: ""}]' \
        "$FIX/checks.json" > "$FIX/edit" && mv "$FIX/edit" "$FIX/checks.json"
}
relevant() { printf '%s/%s\t%s\t%s\n' "$WF" "$1" "$2" "${1%.yml}" >> "$FIX/set"; }

# ---------------------------------------------------------------------------
# Assertions
# ---------------------------------------------------------------------------

sut() { (cd "$T" && env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" GH_RETRY_DELAYS="0" ${LIMIT:+SHIRABE_CHECKS_WAIT_LIMIT="$LIMIT"} "$@") 2>"$T/err"; }
# expect_list <label> <jq filter true of pr-checks.sh's list>
expect_list() {
    OUT=$(sut "$SCRIPT_DIR/pr-checks.sh" 7 --json name,workflow,bucket,state,startedAt)
    if jq -e "$2" >/dev/null 2>&1 <<<"$OUT"; then pass "$1"; else fail "$1: [$2] is not true of [$OUT]; stderr: $(cat "$T/err")"; fi
}
# expect_says <label> <text>: the last call's stderr has it.
expect_says() { if grep -qF -- "$2" "$T/err"; then pass "$1"; else fail "$1: stderr lacks [$2]: $(cat "$T/err")"; fi; }
# expect_wait <label> <answer>: /work-on's wait over the relevant set: 0 passed,
# 1 not yet, 4 waiting can't settle it, which is exit 1 and one line on stdout.
STUCK_LINE="ci-relevant: stuck"
expect_wait() {
    local rc out want="$2 []"
    [ "$2" = 4 ] && want="1 [$STUCK_LINE]"
    out=$(sut "$T/work-on/ci-relevant.sh" --session s 7)
    rc=$?
    if [ "$rc [$out]" = "$want" ]; then pass "$1"; else fail "$1: ci-relevant.sh answered $rc [$out], not $want: $(cat "$T/err")"; fi
}
expect_verdict() {
    OUT=$(sut "$VERDICT" --repo "$R" --pr 7 --merge false --expected-head none)
    if [ "$OUT" = "$2" ]; then pass "$1"; else fail "$1: merge-verdict.sh said [$OUT], not [$2]: $(cat "$T/err")"; fi
}
GREEN='length > 0 and all(.[]; .bucket == "pass" or .bucket == "skipping")'
HELD='any(.[]; .bucket == "pending")'
STUCK='any(.[]; .bucket == "unreadable" and .state == "UNSETTLED")'

# ---------------------------------------------------------------------------
# After "ready": the moments
# ---------------------------------------------------------------------------

# before: gate.yml starts on ready and passed on the draft in run 100.
before() {
    fixture "${1:-300}"
    workflow gate.yml "$LISTENS"
    run_ 100 gate.yml -200 completed success
    check gate gate.yml 100 pass -190
    relevant gate.yml gate
}

before
expect_list "before the new run is listed: the draft's pass is pending" "$HELD"
expect_says "before the new run is listed: the message says what is waited for" "gate: starts when a pull request is marked ready ($(at 0)), and no run from after that is listed yet"
expect_wait "before the new run is listed: /work-on waits" 1
expect_verdict "before the new run is listed: the merge verdict waits" "pending:checks"

before; run_ 101 gate.yml 3 in_progress null
expect_list "listed without the check: nothing shows that job's result from the older run" 'any(.[]; .name == "gate" and .bucket == "pending")'
expect_says "listed without the check: the message names the check and both runs" "gate (gate): the result is from run 100, and the newest run 101 (attempt 1) is still going"
expect_wait "listed without the check: /work-on waits" 1
expect_verdict "listed without the check: the merge verdict waits" "pending:checks"

# nameless <jq filter>: the runs GitHub lists, with their names changed.
nameless() { jq -c "$1" "$FIX/runs.list" > "$FIX/edit" && mv "$FIX/edit" "$FIX/runs.list"; }
fixture; never_draft; run_ 101 gate.yml 3 in_progress null; check other gate.yml 101 pass; nameless '.name = null'
expect_list "a run without a name: pending" "$HELD"
expect_says "a run without a name: the message names the workflow's path" "checks-newest: $WF/gate.yml: the newest run 101 (attempt 1) is still going"
fixture; never_draft; run_ 101 gate.yml 3 in_progress null; check other gate.yml 101 pass; nameless '.name = "" | .path = null'
expect_list "a run without a name or a path: pending" "$HELD"
expect_says "a run without a name or a path: the message says so" "checks-newest: a workflow without a name: the newest run 101 (attempt 1) is still going"

before; run_ 101 gate.yml 3 in_progress null
echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 pending
expect_list "a job still running: pending" "$HELD"
expect_wait "a job still running: /work-on waits" 1

before; run_ 101 gate.yml 3 completed failure
echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 fail
expect_list "a job failed: the failure stands" 'any(.[]; .bucket == "fail")'
expect_wait "a job failed: /work-on doesn't pass" 1
expect_verdict "a job failed: the merge verdict stops" "error:execute:ci"

before; run_ 101 gate.yml 3 completed success
echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 pass
expect_list "everything passed: green" "$GREEN"
expect_wait "everything passed: /work-on goes on" 0

before; run_ 101 gate.yml 3 completed success; job_ 101 other completed success; check other gate.yml 101 pass
expect_list "the newest run ended without the check: not passed" 'any(.[]; .name == "gate" and .bucket == "unreadable" and .state == "UNSETTLED")'
expect_says "the newest run ended without the check: the message names the check and the run" "gate (gate): run 100 passed it, but the newest run 101 ended without it, so it hasn't passed"
expect_wait "the newest run ended without the check: /work-on stops" 4
expect_verdict "the newest run ended without the check: the merge verdict stops" "error:execute:ci"

before; run_ 101 gate.yml 3 completed failure; job_ 101 other completed failure; check other gate.yml 101 fail
expect_list "the newest run failed without the check: not passed" 'any(.[]; .name == "gate" and .bucket == "unreadable")'
expect_wait "the newest run failed without the check: /work-on can still fix it" 1

# The newest run ended before it listed any job.
for c in action_required startup_failure cancelled; do
    before; run_ 101 gate.yml 3 completed "$c"; : > "$FIX/jobs-101.list"
    echo '[]' > "$FIX/checks.json"; check gate gate.yml 100 skipping -190; check lint lint.yml 300 pass
    run_ 300 lint.yml 3 completed success
    expect_list "a skipped check, and the newest run ended as $c with no job: not passed" 'any(.[]; .workflow == "gate" and .state == "MISSING")'
done
expect_says "the newest run ended with no job: the message names the run and how it ended" "gate: the newest run 101 (attempt 1) ended as cancelled, so its checks haven't passed"
expect_verdict "the newest run ended with no job: the merge verdict stops" "error:execute:ci"
: > "$FIX/runs.list"; run_ 101 gate.yml 3 in_progress null 2
expect_list "a run that ended with no job is repeated: pending" "$HELD and all(.[]; .state != \"MISSING\")"
: > "$FIX/runs.list"; run_ 101 gate.yml 3 completed success 2; run_ 300 lint.yml 3 completed success
echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 pass; check lint lint.yml 300 pass
expect_list "a run that ended with no job is repeated and passes: green" "$GREEN"
before; run_ 101 gate.yml 3 completed action_required; : > "$FIX/jobs-101.list"
expect_list "a passed check, and the newest run waits for approval: not passed" 'any(.[]; .name == "gate" and .state == "MISSING")'
expect_says "a passed check, and the newest run waits for approval: the message says so" "gate (gate): run 100 passed it, but the newest run 101 is waiting for approval and doesn't list it, so it hasn't passed"
before; run_ 101 gate.yml 3 completed success; : > "$FIX/jobs-101.list"
echo '[]' > "$FIX/checks.json"; check gate gate.yml 100 skipping -190; check other gate.yml 101 pass
expect_list "a skipped check the newest run passed without: dropped" "$GREEN and all(.[]; .name != \"gate\")"

# ---------------------------------------------------------------------------
# A summary listed under another name
# ---------------------------------------------------------------------------

fixture; never_draft
run_ 100 gate.yml -200 completed success; run_ 101 gate.yml 3 completed failure
check "skill-gate (ubuntu-latest)" gate.yml 100 pass -190
check "part (1)" gate.yml 101 fail; check skill-gate gate.yml 101 skipping
job_ 101 "part (1)" completed failure; job_ 101 skill-gate completed skipped
relevant gate.yml "skill-gate (ubuntu-latest)"
expect_list "a renamed summary: the old pass becomes the newest run's skip" 'all(.[]; .bucket != "pass") and any(.[]; .bucket == "fail")'
expect_wait "a renamed summary: /work-on doesn't pass" 1
expect_verdict "a renamed summary: the merge verdict stops" "error:execute:ci"

fixture; never_draft
run_ 100 gate.yml -200 completed success; run_ 101 gate.yml 3 completed success
check "Test (macOS unit, 1)" gate.yml 100 pass -190; check Test gate.yml 101 pass
job_ 101 Test completed success
expect_list "a plain name that passed doesn't answer for a matrix name" 'any(.[]; .name == "Test (macOS unit, 1)" and .bucket == "unreadable")'

# ---------------------------------------------------------------------------
# The newest run, with no ready event
# ---------------------------------------------------------------------------

fixture; never_draft
run_ 100 one.yml -200 completed success; check one one.yml 100 pass -190; relevant one.yml one
workflow one.yml 'on: {pull_request: {types: [ready_for_review]}}'
expect_list "a workflow with a single run: green" "$GREEN"
expect_wait "a workflow with a single run: /work-on goes on" 0
expect_verdict "a workflow with a single run: goes on to the merge decision, whatever its trigger's form" "awaiting:merge-not-requested"
if grep -q merge= "$FIX/gh.log"; then fail "never a draft: the workflow files were read"; else pass "never a draft: the workflow files aren't read"; fi

fixture; never_draft
run_ 100 one.yml -200 in_progress null 2; check part one.yml 100 pass -190; relevant one.yml summary; relevant one.yml part
expect_list "a second attempt that hasn't listed its summary: pending" "$HELD"
expect_wait "a second attempt that hasn't listed its summary: /work-on waits" 1

# Where GitHub refuses the check read, the list still has the first attempt's
# result of a job the second hasn't reached.
fixture; never_draft
run_ 100 one.yml -200 in_progress null 2; check one one.yml 100 pass -190; check part one.yml 100 pass 5; relevant one.yml one
expect_list "a second attempt still going: the first attempt's pass is pending, its own stands" \
    '(map({(.name): .bucket}) | add) as $b | $b.one == "pending" and $b.part == "pass"'
expect_says "a second attempt still going: the message names the check and the attempt" "one (one): the result is from before run 100 (attempt 2) started, and that is still going"
expect_wait "a second attempt still going: /work-on waits" 1
: > "$FIX/runs.list"; run_ 100 one.yml -200 completed success 2
expect_wait "the failed jobs were repeated and the run passed: an earlier pass of the same run stands" 0
: > "$FIX/runs.list"; run_ 100 one.yml -200 completed failure 2; echo '[]' > "$FIX/checks.json"; check one one.yml 100 pass -190; check part one.yml 100 fail 5
expect_list "the failed jobs were repeated and failed again: the failure stands, and so does the earlier pass" \
    '(map({(.name): .bucket}) | add) == {one: "pass", part: "fail"}'
: > "$FIX/runs.list"; run_ 100 one.yml -200 completed cancelled 2; echo '[]' > "$FIX/checks.json"; check one one.yml 100 pass -190
expect_wait "a second attempt cancelled before it listed a job: the first attempt's pass doesn't count" 1

# Where GitHub refuses the check list, it is built from the jobs of every
# attempt. repeated <status> <conclusion>: run 100 is at its second attempt.
repeated() {
    fixture; never_draft; run_ 100 one.yml -200 "$1" "$2" 2
    echo "GraphQL: Resource not accessible by personal access token" > "$FIX/checks.fail"
}
repeated completed success; relevant one.yml "leg (2)"
job_ 100 "leg (1)" completed success 1 -190; job_ 100 "leg (2)" completed success 1 -190; job_ 100 "leg (1)" completed success 2
expect_list "the whole run was repeated and passed without a job: its earlier pass doesn't count" \
    '(map({(.name): .state}) | add) as $s | $s["leg (2)"] == "UNSETTLED" and $s["leg (1)"] == "SUCCESS"'
expect_says "the whole run was repeated without a job: the message names the check, the run and both attempts" "leg (2) (one): run 100 passed it in attempt 1, but attempt 2 ended without it, so it hasn't passed"
expect_wait "the whole run was repeated and passed without a job: /work-on stops" 4
repeated completed failure
job_ 100 "leg (2)" completed success 1 -190; job_ 100 "leg (1)" completed failure 2
expect_list "the whole run was repeated and failed without a job: its earlier pass doesn't count" 'any(.[]; .name == "leg (2)" and .state == "MISSING")'
repeated in_progress null
job_ 100 "leg (2)" completed success 1 -190; job_ 100 "leg (1)" completed success 2
expect_list "the whole run is being repeated, and a job isn't listed yet: its earlier pass is pending" 'any(.[]; .name == "leg (2)" and .bucket == "pending")'
# A repeat of the failed jobs lists the others again, at the times they had.
repeated completed success; relevant one.yml "leg (2)"
job_ 100 "leg (1)" completed failure 1 -190; job_ 100 "leg (2)" completed success 1 -190
job_ 100 "leg (1)" completed success 2; job_ 100 "leg (2)" completed success 2 -190
expect_list "only the failed jobs were repeated: a kept job stays green" "$GREEN and any(.[]; .name == \"leg (2)\" and .bucket == \"pass\")"
expect_wait "only the failed jobs were repeated: /work-on goes on" 0
# A matrix job skipped under its plain name, and run in the second attempt.
repeated completed success
job_ 100 gate completed skipped 1 -190; job_ 100 "gate (linux)" completed success 2
expect_list "a skip only the first attempt has, and the repeat passed: dropped" "$GREEN and all(.[]; .name != \"gate\")"
repeated completed failure
job_ 100 gate completed skipped 1 -190; job_ 100 "gate (linux)" completed failure 2
expect_list "a skip only the first attempt has, and the repeat failed: not passed" 'any(.[]; .name == "gate" and .state == "MISSING")'

fixture; never_draft
run_ 100 one.yml -200 completed success; run_ 101 one.yml 1 completed success 2
check "leg (2)" one.yml 100 pass -190; check "leg (1)" one.yml 101 pass
job_ 101 "leg (2)" completed success 1 2; job_ 101 "leg (1)" completed success 2
expect_list "an older run's pass, and only the newest run's first attempt has that job: not passed" 'any(.[]; .name == "leg (2)" and .state == "UNSETTLED")'

# checks-superseded.sh, before a merge: the same for a cancelled check.
cancelled_then() {
    fixture; never_draft
    run_ 100 one.yml -200 completed cancelled; run_ 101 one.yml 1 completed success 2
    check part one.yml 100 cancel -190; check other one.yml 101 pass
    job_ 101 part completed success 1 2; job_ 101 other completed success 2
}
cancelled_then
expect_verdict "a cancelled check, and only the newest run's first attempt passed that job: the merge verdict stops" "error:execute:ci"
cancelled_then; job_ 102 part completed success 2 2; cat "$FIX/jobs-102.list" >> "$FIX/jobs-101.list"
expect_verdict "a cancelled check, and the newest run's repeat kept that job's pass: goes on to the merge decision" "awaiting:merge-not-requested"

fixture; never_draft
run_ 100 one.yml -200 completed success; check one one.yml 100 pass; status_ deployed "https://github.com/$R/actions/runs/999"
expect_list "a commit status that links to a run elsewhere stands" "$GREEN"

fixture; never_draft
run_ 100 one.yml -200 completed success; check one one.yml 100 pass; relevant one.yml one
run_ 200 other.yml -200 in_progress null
expect_wait "a workflow outside the relevant set that's still going doesn't hold /work-on" 0

fixture; never_draft
run_ 100 one.yml -200 completed success; run_ 101 one.yml 3 in_progress null 1 8; check one one.yml 100 pass
expect_list "a run of another pull request at the same commit doesn't count" "$GREEN"

fixture; never_draft
check one one.yml 100 pass; echo "HTTP 502: bad gateway" > "$FIX/runs.fail"
OUT=$(sut "$SCRIPT_DIR/pr-checks.sh" 7 --json name,bucket)
if [ -z "$OUT" ] && grep -q "the runs at $H could not be read" "$T/err"; then pass "runs that can't be read: no list, and the message says so"
else fail "runs that can't be read: printed [$OUT], stderr: $(cat "$T/err")"; fi

# refused_read <read>: GitHub refuses it for good, so the wait can't settle.
refused_read() {
    fixture; never_draft; run_ 100 one.yml -200 completed success; check one one.yml 100 pass; relevant one.yml one
    echo "gh: Resource not accessible by personal access token (HTTP 403)" > "$FIX/$1.fail"
    expect_list "the $1 read is refused: not passed" "$STUCK"
    expect_wait "the $1 read is refused: /work-on stops" 4
}
refused_read runs
expect_says "the runs read is refused: the message names the read and the reason" "the runs at $H could not be read: gh: Resource not accessible by personal access token (HTTP 403), so no check of a run counts as passed"
relevant one.yml unlisted
echo '[]' > "$FIX/checks.json"; status_ ci/other https://ci.example.com/1
expect_list "the runs read is refused, with only a commit status listed" "$GREEN"
check two two.yml 100 fail
expect_wait "the runs read is refused: a check nothing lists isn't waited for" 4
refused_read facts

# The other two reads: the list of workflows, and the jobs of a newest run.
# later_read <read> <words> <code> <answer>: the read fails with those words.
later_read() {
    before; echo "$2" > "$FIX/$1.fail"
    case "$1" in
        workflows) echo '[]' > "$FIX/checks.json"; workflow lint.yml "$QUIET"; run_ 300 lint.yml 3 completed success; check gate lint.yml 300 pass
            : > "$FIX/runs.list"; run_ 300 lint.yml 3 completed success; : > "$FIX/set"; relevant lint.yml gate
            edit facts '.data.repository.pullRequest.mergeable = "CONFLICTING"' ;;
        jobs-101) run_ 101 gate.yml 3 completed success; : > "$FIX/jobs-101.list" ;;
        runs|facts) run_ 101 gate.yml 3 completed success ;;
    esac
    expect_wait "$4" "$3"
}
NOT_NOW="gh: API rate limit exceeded (HTTP 429)"
NEVER="gh: Resource not accessible by integration (HTTP 403)"
later_read workflows "$NEVER" 4 "the list of workflows is refused: /work-on stops"
later_read jobs-101 "$NEVER" 4 "the jobs of the newest run are refused: /work-on stops"
for f in facts runs workflows jobs-101; do
    later_read "$f" "$NOT_NOW" 1 "a rate limit on the $f read: /work-on waits"
done

# An older run's result, whatever it says, waits for the newest run.
for b in pass skipping cancel fail; do
    before; run_ 101 gate.yml 3 in_progress null; echo '[]' > "$FIX/checks.json"; check gate gate.yml 100 "$b" -190
    expect_list "an older run's $b, and the newest run is going: pending" "$HELD and all(.[]; .bucket == \"pending\")"
done

fixture; never_draft
run_ 100 one.yml -200 completed success; run_ 101 one.yml 3 completed success; check one one.yml 100 pass -190
job_ 101 one completed success
expect_list "a passed check the newest run passed too: green, from the newest run" "$GREEN and .[0].startedAt == \"$(at 5)\""

# checks-superseded.sh decides whether a newer run answers for these.
for b in cancel fail; do
    fixture; never_draft
    run_ 100 one.yml -200 completed failure; run_ 101 one.yml 3 completed success
    check part one.yml 100 "$b" -190; check other one.yml 101 pass
    job_ 101 part completed success; job_ 101 other completed success
    expect_list "an older run's $b stays as listed when the newest run's job of that name passed" "any(.[]; .name == \"part\" and .bucket == \"$b\")"
done

# ---------------------------------------------------------------------------
# After "ready": which run counts, and what is waited for
# ---------------------------------------------------------------------------

quiet() { workflow lint.yml "$QUIET"; run_ 300 lint.yml -200 completed success; check lint lint.yml 300 pass -190; }

fixture 5; quiet
expect_list "no workflow starts on ready: green at once" "$GREEN"

# A workflow that skips a job of a draft and doesn't start on ready.
DRAFTS='jobs:
  lint:
    if: github.event.pull_request.draft == false'
drafted() { fixture; workflow lint.yml "$QUIET
$1"; run_ 300 lint.yml "${2:--200}" completed success; check lint lint.yml 300 skipping "$((${2:--200} + 1))"; }
drafted "$DRAFTS"
expect_list "a job the draft skipped, and nothing starts it again: not passed" "$STUCK"
expect_says "a job the draft skipped: the message names the check, the run and the file" "lint (lint): run 300 skipped it before the pull request was marked ready, and $WF/lint.yml has a condition on drafts, so it hasn't passed"
drafted 'jobs:
  lint:
    if: >-
      github.event_name == github.event.x &&
      !github.event.pull_request.draft'
expect_list "a job the draft skipped, its condition over several lines: not passed" "$STUCK"
drafted 'env:
  FULL: ${{ github.event.pull_request.draft && 0 || 1 }}'
expect_list "a skipped job in a workflow with no condition on drafts counts" "$GREEN"
drafted "jobs:
  lint:
    if: github.event.pull_request['draft'] != true"
expect_list "a job the draft skipped, its condition in brackets: not passed" "$STUCK"
drafted "$DRAFTS"; : > "$FIX/runs.list"; run_ 300 lint.yml -200 completed success 2
expect_list "a job the draft skipped, kept by a repeat of the failed jobs: not passed" "$STUCK"
# condition <label> <held|counts> <the job's lines>: one form of a job's `if:`.
condition() {
    drafted "jobs:
  lint:
$3"
    if [ "$2" = held ]; then expect_list "condition form: $1: not passed" "$STUCK"; else expect_list "condition form: $1: the skip counts" "$GREEN"; fi
}
condition "plain, over several lines" held '    if: github.event_name == github.event.x &&
      github.event.pull_request.draft == false'
condition "on the next line" held '    if:
      github.event.pull_request.draft == false'
for sign in '>' '>-' '>+' '>2-' '|' '|-' '|+'; do
    condition "a block ($sign) whose first line has a colon" held "    if: $sign
      github.event.x != 'a: b' &&

      !github.event.pull_request.draft"
done
condition "in single quotes, over two lines" held "    if: 'github.event.x == github.event.y &&
      !github.event.pull_request.draft'"
condition "in double quotes" held '    if: "!github.event.pull_request.draft"'
condition "a quoted key" held '    "if": github.event.pull_request.draft == false'
condition "a comment before the value" held '    if:
  # Only once it is ready.
      github.event.pull_request.draft == false'
condition "Windows line ends" held "$(printf '    if:\r\n      !github.event.pull_request.draft\r')"
condition "in capitals" held '    if: github.event.pull_request.Draft == false'
condition "an output named for it" held '    if: needs.facts.outputs.is_draft != github.event.x'
UNSURE="$WF/lint.yml has an \`if:\` that can't be read for certain (to have it read, put \`if:\` on a line of its own with its whole condition after it, in quotes if it has a \` #\`, without a backslash, an anchor or an alias), so it hasn't passed"
condition "on one line with its job" held '    {if: "!github.event.pull_request.draft", runs-on: x}'
expect_says "condition form: on one line with its job: the message says it can't be read" "$UNSURE"
condition "an explicit key" held '    ? if
    : github.event.pull_request.draft == false'
condition "an alias" held '    env: {X: &c "!github.event.pull_request.draft"}
    if: *c'
condition "an escape" held '    if: "!github.event.pull_request.dr\x61ft"'
expect_says "condition form: an escape: the message says it can't be read" "$UNSURE"
condition "an escape in an alias's text" held '    env: {X: &c "!github.event.pull_request.dr\x61ft"}
    if: *c'
condition "an escape in the key" held '    "\x69f": github.event.pull_request.draft == false'
condition "an alias as the key" held '    env: {X: &k if}
    *k : github.event.pull_request.draft == false'
condition "on one line with its job, an escape in its value" held '    {if: "!github.event.pull_request.dr\x61ft", runs-on: x}'
condition "an alias of a block of text" held '    env:
      X: &c |
        github.event.pull_request.draft == false
    if: *c'
condition "in double quotes, the word broken over two lines" held '    if: "!github.event.pull_request.dra\
      ft"'
condition "in double quotes over lines, a # in a text in it" held '    if: "true
      && github.head_ref != '"'b # c'"' && !github.event.pull_request.draft
      "'
condition "in single quotes over lines, a line that starts with a #" held "    if: 'github.head_ref != ''a
      # b'' && !github.event.pull_request.draft
      '"
condition "in double quotes, a line in it that starts with a #" held '    if: "github.head_ref != '"'a
      # b'"' && !github.event.pull_request.draft
      "'
condition "an anchor before its quotes, with a # in it" held '    if: &q "github.head_ref != '"' #'"' && github.event.pull_request.draft
      "'
condition "a tab before its quotes, with a # in it" held '    if:'$'\t''"github.head_ref != '"' #'"' && github.event.pull_request.draft
      "'
condition "a step in braces after a quoted text over two lines with a #" held '    steps:
      - {run: "echo
          a # x", if: github.event.pull_request.draft}'
condition "a step in braces after an anchor and a quoted text with a #" held '    steps:
      - {run: &r "echo # x", if: github.event.pull_request.draft}'
condition "a comment about drafts beside a quoted condition" counts '    if: "github.event.x" # not for a draft'
condition "after a block of text that has an if: of its own" held '    steps:
      - run: |
          if: github.event.x
        if: github.event.pull_request.draft == false'
condition "a block of text on the line after its key" held '    if:
      |
      github.event.pull_request.draft == false'
condition "only in a block of text" counts '    if: github.event.x
    steps:
      - run: |
          if: github.event.pull_request.draft == false
      - run: >-

          if: github.event.pull_request.draft == false
        if: github.event.x'
condition "a quoted text that looks like the start of a block of text" held '    name: "x
  y: |
     z"
    if: github.event.pull_request.draft == false'
condition "after a next-line character in a comment" held "    name: x # y"$'\xc2\x85'"    if: github.event.pull_request.draft == false"
condition "on one line with its job, nothing about drafts" counts '    {if: github.event.x, runs-on: x}'
condition "an alias, nothing about drafts" counts '    env: {X: &c "github.event.x"}
    if: *c'
condition "a comment about drafts" counts '    # A draft runs it too.
    if: github.event.x # not for a draft'
condition "a step's name about drafts" counts '    if: github.event.x
    steps:
      - run: echo draft'

# A called workflow's jobs are listed as "<caller> / <job>".
CALLS='jobs:
  call:
    if: github.ref == github.event.x
    uses: ./.github/workflows/part.yml'
calling() { fixture; workflow lint.yml "$QUIET
$CALLS"; workflow part.yml "on: workflow_call
$1"; run_ 300 lint.yml -200 completed success; check "$2" lint.yml 300 skipping -190; }
calling "$DRAFTS" "call / lint"
expect_list "a job the draft skipped in a called workflow: not passed" "$STUCK"
expect_says "a job the draft skipped in a called workflow: the message names that file" "$WF/part.yml has a condition on drafts"
calling 'jobs:
  deep:
    uses: "./.github/workflows/deep.yml"' "call / deep / lint"
workflow deep.yml "on: workflow_call
$DRAFTS"
expect_list "a job the draft skipped two calls down: not passed" "$STUCK"
edit files '(.data.repository[].entries[] | select(.name == "deep.yml") | .object) |= (.text = null | .isTruncated = true)'
expect_list "a called workflow's file cut short: not passed" "$STUCK"
expect_says "a called workflow's file cut short: the message says so" "GitHub gave $WF/deep.yml cut short or not at all"
calling 'jobs:
  deep: {uses: ./.github/workflows/deep.yml}' "call / deep / lint"
workflow deep.yml "on: workflow_call
$DRAFTS"
expect_list "a job the draft skipped, the call on one line: not passed" "$STUCK"
calling "$DRAFTS" call
expect_list "the call itself skipped, with no condition on drafts: it counts" "$GREEN"
fixture; workflow lint.yml "$QUIET
jobs:
  call:
    uses: acme/shared/.github/workflows/part.yml@main"
run_ 300 lint.yml -200 completed success; check "call / lint" lint.yml 300 skipping -190
expect_list "a job skipped in another repository's workflow: it counts" "$GREEN"
expect_says "a job skipped in another repository's workflow: the message names it" "call / lint (lint): skipped in run 300 before the pull request was marked ready, and it counts; $WF/lint.yml calls a workflow in another repository"
edit checks 'map(.name = "call / li\nnt")'
expect_list "a job name with a line break: it stays in the list" 'any(.[]; .name == "call / li\nnt")'
expect_says "a job name with a line break is printed on one line" "checks-newest: call / li nt (lint): skipped in run 300"

# A run from the first minute after "ready" can be from an event of the draft.
# soon <on:>: lint.yml with a condition on drafts, run 300 created 3 s after
# "ready" and listed as skipping lint.
soon() { fixture; workflow lint.yml "$1
$DRAFTS"; run_ 300 lint.yml 3 completed "${2:-success}"; check lint lint.yml 300 skipping 4; }
soon "$LISTENS"; run_ 299 lint.yml -200 completed success
expect_list "a job skipped after ready counts" "$GREEN"
soon "$QUIET"
expect_list "a job skipped right after ready, which doesn't start the workflow: not passed" "$STUCK"
soon "$QUIET"; run_ 299 lint.yml -200 completed success
expect_list "the same with a run from before ready: not passed" "$STUCK"
drafted "$DRAFTS" 61
expect_list "a job skipped a minute after ready counts" "$GREEN"
soon "$LISTENS"
expect_list "a job skipped right after ready, by the only run: pending" "$HELD"
expect_says "a job skipped right after ready: the message says why" "lint (lint): run 300, created right after the pull request was marked ready, skipped it, and $WF/lint.yml has a condition on drafts, so a second run is waited for"
LIMIT=200
expect_list "a job skipped right after ready, and the wait runs out: not passed" "$STUCK"
LIMIT=""
soon 'on:
  pull_request:
    types: [ready_for_review]'
expect_list "a job skipped right after ready, which alone starts the workflow: it counts" "$GREEN"
soon 'on:
  pull_request:
    types: [opened, ready_for_review]'
expect_list "a job skipped right after ready, and opening starts the workflow too: pending" "$HELD"
soon 'on: {pull_request: {types: [ready_for_review]}}'
expect_list "a job skipped right after ready, and triggers that can't be told: not passed" "$STUCK"
soon "$LISTENS"; : > "$FIX/runs.list"; run_ 299 lint.yml -200 completed success; run_ 300 lint.yml 3 completed success 2
expect_list "a job skipped after ready, in a run that was repeated: it counts" "$GREEN"

soon "$LISTENS"; run_ 299 lint.yml -200 completed success; clock 90
expect_list "one run since ready, and one from before it, at 90 seconds: the skip counts" "$GREEN"
soon "$LISTENS"; clock 90
expect_list "one run since ready, and none from before it, at 90 seconds: pending" "$HELD"
soon "$LISTENS"; run_ 299 lint.yml -200 completed success; run_ 301 lint.yml 5 completed success
jq -c 'if .id == 301 then .event = "pull_request_target" else . end' "$FIX/runs.list" > "$FIX/edit" && mv "$FIX/edit" "$FIX/runs.list"
expect_list "a run of another event isn't a second run since ready: the skip counts" "$GREEN"

# pair <conclusion of 300> <its job's status> <its job's conclusion> [its job]:
# run 301, created 2 s after run 300, skipped the job. two: the same, with a run
# from before "ready" too.
pair() {
    soon "$LISTENS" "$1"; run_ 301 lint.yml 5 completed success
    echo '[]' > "$FIX/checks.json"; check lint lint.yml 301 skipping 6
    job_ 300 "${4:-lint}" "$2" "$3"; job_ 301 lint completed skipped
}
two() { pair "$@"; run_ 299 lint.yml -200 completed success; }
pair success completed skipped
expect_list "two runs right after ready, and both skipped the job: not passed" "$STUCK"
expect_says "two runs right after ready: the message names the runs and the way on" "lint (lint): run 301, created right after the pull request was marked ready, skipped it, and $WF/lint.yml has a condition on drafts, so it hasn't passed (runs since then: 300, 301); push again for a new result, and mark a pull request ready only once a run at its newest commit is listed"
relevant lint.yml lint
expect_wait "two runs right after ready, and both skipped a relevant job: /work-on stops" 4
expect_verdict "two runs right after ready, and both skipped the job: the merge verdict stops" "error:execute:ci"
two success completed skipped
expect_list "two runs right after ready and one from before, and both skipped the job: not passed" "$STUCK"
two success completed success
expect_list "two runs right after ready, the newest skipped the job and the other passed it: not passed" "$STUCK"
echo '[]' > "$FIX/checks.json"; check lint lint.yml 300 pass
expect_list "the same, and GitHub lists the other run's result" "$STUCK"
two failure completed failure
expect_list "two runs right after ready, the newest skipped the job and the other failed it: not passed" "$STUCK"
expect_verdict "two runs right after ready, the newest skipped the job and the other failed it: the merge verdict stops" "error:execute:ci"
two success completed success "lint (x)"
expect_list "two runs right after ready, the newest skipped the job and the other ran the matrix: not passed" "$STUCK"
two cancelled completed cancelled part
expect_list "two runs right after ready, the newest skipped the job and the other was cancelled before it: not passed" "$STUCK"
two failure completed skipped; job_ 300 build completed failure
expect_list "two runs right after ready, the newest skipped the job and the other failed before it: not passed" "$STUCK"
expect_verdict "two runs right after ready, the newest skipped the job and the other failed before it: the merge verdict stops" "error:execute:ci"
two null queued null part
jq -c 'if .id == 300 then .status = "in_progress" else . end' "$FIX/runs.list" > "$FIX/edit" && mv "$FIX/edit" "$FIX/runs.list"
expect_list "two runs right after ready, the newest skipped the job and the other is going: not passed" "$STUCK"
two skipped completed skipped
expect_list "two runs right after ready, the newest skipped the job and the other skipped every job: not passed" "$STUCK"

# ran <conclusion of 301> <its job's conclusion>: run 300 skipped the job, and
# run 301, created 2 s after it, ran it.
ran() {
    soon "$LISTENS"; run_ 301 lint.yml 5 completed "$1"
    echo '[]' > "$FIX/checks.json"; job_ 300 lint completed skipped; job_ 301 lint completed "$2"
}
ran success success; check lint lint.yml 301 pass 6
expect_list "two runs right after ready, and the newest passed the job: green" "$GREEN and .[0].bucket == \"pass\""
ran failure failure; check lint lint.yml 301 fail 6
expect_list "two runs right after ready, and the newest failed the job: it fails" 'any(.[]; .name == "lint" and .bucket == "fail")'
ran cancelled cancelled; check lint lint.yml 301 cancel 6
expect_list "two runs right after ready, and the newest was cancelled: not passed" 'any(.[]; .name == "lint" and .bucket == "cancel")'
# The newest run skipped every job, so the one before it is judged.
soon "$LISTENS"; run_ 301 lint.yml 5 completed skipped; check build lint.yml 300 pass 4
job_ 300 build completed success; job_ 300 lint completed skipped; job_ 301 lint completed skipped; job_ 301 build completed skipped
expect_list "the newest run right after ready skipped every job: the other decides, and a job it skipped hasn't passed" \
    'any(.[]; .name == "build" and .bucket == "pass") and any(.[]; .name == "lint" and .state == "UNSETTLED")'

# In the first 60 seconds nothing of it is judged, however short the wait is.
LIMIT=1
soon "$LISTENS"; clock 30
expect_list "a job skipped right after ready, at 30 seconds with a limit of 1: pending" "$HELD and ($STUCK | not)"
pair success completed skipped; clock 30
expect_list "two runs right after ready, at 30 seconds with a limit of 1: pending" "$HELD and ($STUCK | not)"
clock 90
expect_list "two runs right after ready, at 90 seconds with a limit of 1: not passed" "$STUCK"
before; clock 30
expect_list "no run since ready, at 30 seconds with a limit of 1: pending" "$HELD and ($STUCK | not)"
clock 90
expect_list "no run since ready, at 90 seconds with a limit of 1: not passed" "$STUCK"
LIMIT=""
# The workflow files can't be read: a condition on drafts can't be ruled out.
soon "$QUIET"; relevant lint.yml lint; echo "GraphQL: Resource not accessible by personal access token" > "$FIX/files.fail"
expect_list "a job skipped right after ready, and GitHub refuses the workflow files: not passed" 'any(.[]; .name == "lint" and .state == "UNSETTLED")'
expect_says "GitHub refuses the workflow files: the message says they couldn't be read" "lint (lint): run 300, created right after the pull request was marked ready, skipped it, and the workflow files could not be read"
if grep -qF "lint has a condition on drafts" "$T/err" || grep -qF "lint.yml has a condition on drafts" "$T/err"; then fail "GitHub refuses the workflow files: no message claims a condition on drafts: $(cat "$T/err")"; else pass "GitHub refuses the workflow files: no message claims a condition on drafts"; fi
expect_wait "a job skipped right after ready, and GitHub refuses the workflow files: /work-on stops" 4
echo "HTTP 502: Bad Gateway" > "$FIX/files.fail"
expect_wait "a job skipped right after ready, and the read of the workflow files may pass next time: /work-on reads again" 1
rm "$FIX/files.fail"; soon "$QUIET"; run_ 301 lint.yml 100 completed success; echo '[]' > "$FIX/checks.json"; check lint lint.yml 301 skipping 101
echo "GraphQL: Resource not accessible by personal access token" > "$FIX/files.fail"
expect_list "GitHub refuses the workflow files, and a run from a minute after ready skipped the job: it counts" 'any(.[]; .name == "lint" and .bucket == "skipping")'
calling "$DRAFTS" "call / lint"; : > "$FIX/runs.list"; run_ 300 lint.yml 3 completed success
expect_list "a called workflow's job skipped right after ready: not passed" "$STUCK"

# ---------------------------------------------------------------------------
# A newest run that skipped every job
# ---------------------------------------------------------------------------

# skipped_after <status> <conclusion> [job's conclusion]: run 100, and then run
# 101, which skipped every job. GitHub lists the later run's skip.
skipped_after() {
    fixture; never_draft; run_ 100 one.yml -200 "$1" "$2"; run_ 101 one.yml 3 completed skipped
    check one one.yml 101 skipping 3; relevant one.yml one; : > "$FIX/jobs-100.list"
    [ -z "${3-}" ] || job_ 100 one completed "$3" 1 -190
}
skipped_after in_progress null
expect_list "a later run skipped every job, and the earlier one is going: pending" "$HELD"
expect_wait "a later run skipped every job, and the earlier one is going: /work-on waits" 1
skipped_after completed failure failure
expect_list "a later run skipped every job, and the earlier one failed: it fails" 'any(.[]; .name == "one" and .bucket == "fail")'
expect_says "a later run skipped every job: the message names both runs and the way on" "one (one): failure in run 100; the later run 101 skipped every job, so run 100 still decides; repeat that run, or push again, for a new result"
expect_verdict "a later run skipped every job, and the earlier one failed: the merge verdict stops" "error:execute:ci"
skipped_after completed success success
expect_list "a later run skipped every job, and the earlier one passed: green, from the earlier one" "$GREEN and .[0].bucket == \"pass\""
expect_wait "a later run skipped every job, and the earlier one passed: /work-on goes on" 0
skipped_after completed cancelled cancelled
expect_list "a later run skipped every job, and the earlier one was cancelled: not passed" 'any(.[]; .bucket == "cancel")'
for c in action_required startup_failure; do
    skipped_after completed "$c"
    expect_list "a later run skipped every job, and the earlier one ended as $c: not passed" 'any(.[]; .state == "MISSING")'
done
# repeated_under <status> <conclusion> <bucket>: run 100 failed, run 101 skipped every
# job, and then run 100 was repeated, which GitHub lists.
repeated_under() {
    skipped_after "$1" "$2"; echo '[]' > "$FIX/checks.json"; check one one.yml 100 "$3" 21
    jq -c --arg at "$(at 20)" 'if .id == 100 then .run_attempt = 2 | .run_started_at = $at else . end' "$FIX/runs.list" > "$FIX/edit" && mv "$FIX/edit" "$FIX/runs.list"
    job_ 100 one completed failure 1 -190; job_ 100 one "$1" "$2" 2 21
}
repeated_under in_progress null pending
expect_list "a later run skipped every job, and the failed one is being repeated: pending" "$HELD"
expect_wait "a later run skipped every job, and the failed one is being repeated: /work-on waits" 1
repeated_under completed success pass
expect_list "a later run skipped every job, and the failed one was repeated and passed: green" "$GREEN and .[0].bucket == \"pass\""
expect_wait "a later run skipped every job, and the failed one was repeated and passed: /work-on goes on" 0
repeated_under completed failure fail
expect_list "a later run skipped every job, and the failed one failed again: it fails" 'any(.[]; .name == "one" and .bucket == "fail")'
# GitHub still lists the later run's skip.
repeated_under in_progress null pending; echo '[]' > "$FIX/checks.json"; check one one.yml 101 skipping 3
expect_list "the same, listed by its skip, and the repeat is going: pending" "$HELD"
repeated_under completed success pass; echo '[]' > "$FIX/checks.json"; check one one.yml 101 skipping 3
expect_list "the same, listed by its skip, and the repeat passed: green" "$GREEN and .[0].bucket == \"pass\""
# after_push: run 100 failed and run 101 skipped every job, both at the commit
# before the newest push.
after_push() {
    skipped_after completed failure failure; echo '[]' > "$FIX/checks.json"
    jq -c '.head_sha = "2222222222222222222222222222222222222222"' "$FIX/runs.list" > "$FIX/edit" && mv "$FIX/edit" "$FIX/runs.list"
}
after_push; run_ 102 one.yml 10 completed success; job_ 102 one completed success; check one one.yml 102 pass 12
expect_list "a failed run, and a new push whose run passed: green" "$GREEN"
expect_wait "a failed run, and a new push whose run passed: /work-on goes on" 0
after_push; run_ 102 one.yml 10 completed skipped; check one one.yml 102 skipping 12
expect_list "a failed run, and a new push whose run skipped every job: the failure at the earlier commit doesn't count" "$GREEN and .[0].bucket == \"skipping\""
after_push; run_ 300 lint.yml 10 completed success; job_ 300 lint completed success; check lint lint.yml 300 pass 12
expect_wait "a failed run, and a new push whose run isn't listed yet: /work-on waits" 1
skipped_after completed skipped
expect_list "both runs skipped every job: the newest is judged" "$GREEN"
skipped_after completed failure failure; run_ 102 one.yml 4 completed success; job_ 102 one completed success; run_ 103 one.yml 5 completed skipped
expect_list "several runs: the newest that didn't skip every job decides" "$GREEN and .[0].bucket == \"pass\""
skipped_after completed failure failure; run_ 102 one.yml 4 in_progress null
expect_list "a run that skipped every job, and a newer one is going: pending" "$HELD"
skipped_after completed success; echo '[]' > "$FIX/checks.json"
check "one (x)" one.yml 100 pass -190; check one one.yml 101 skipping 3
job_ 100 "one (x)" completed success 1 -190
expect_list "a later run skipped every job of a matrix: the earlier run's entries stand" "length == 1 and .[0].name == \"one (x)\" and .[0].bucket == \"pass\""
before; run_ 101 gate.yml 3 completed skipped; echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 skipping 4
expect_list "a run from before ready never answers for one that skipped every job after it" "$GREEN and .[0].bucket == \"skipping\""
# Workflows by whether ready starts them: run 100 is from before ready, and run
# 101, from after it, skipped every job.
# across <workflow's on:> <status> <conclusion> [job's conclusion]
across() {
    fixture; workflow one.yml "$1"; run_ 100 one.yml -200 "$2" "$3"; run_ 101 one.yml 100 completed skipped
    check one one.yml 101 skipping 100; : > "$FIX/jobs-100.list"
    [ -z "${4-}" ] || job_ 100 one completed "$4" 1 -190
}
ODD='on: {pull_request: {types: [ready_for_review]}}'
AS_LIST="; to have it read, put each event on a line of its own, its types in a plain list, like \`types: [opened, ready_for_review]\`, and text with special characters in quotes on one line, without a backslash"
across "$QUIET" completed failure failure
expect_list "ready doesn't start the workflow, a later run skipped every job, and the one from before ready failed: it fails" 'any(.[]; .name == "one" and .bucket == "fail")'
expect_says "ready doesn't start the workflow: the message names both runs and the way on" "one (one): failure in run 100; the later run 101 skipped every job, so run 100 still decides; repeat that run, or push again, for a new result"
expect_verdict "ready doesn't start the workflow, and the run from before it failed: the merge verdict stops" "error:execute:ci"
across "$QUIET" in_progress null
expect_list "ready doesn't start the workflow, and the run from before it is going: pending" "$HELD"
across "$QUIET" completed success success
expect_list "ready doesn't start the workflow, and the run from before it passed: green, from that one" "$GREEN and .[0].bucket == \"pass\""
across "$QUIET
$DRAFTS" completed success success; check lint one.yml 101 skipping 100; job_ 100 lint completed skipped 1 -190
expect_list "ready doesn't start the workflow, and the run from before it skipped a job as a draft: not passed" "any(.[]; .name == \"lint\" and .state == \"UNSETTLED\") and any(.[]; .name == \"one\" and .bucket == \"pass\")"
across "$LISTENS" completed failure failure
expect_list "ready starts the workflow, and the run from before it failed: the later one decides" "$GREEN and .[0].bucket == \"skipping\""
for c in failure cancelled success; do
    across "$ODD" completed "$c" "$c"
    expect_list "triggers that can't be told, a later run skipped every job, and the one from before ready ended as $c: not passed" "$STUCK"
done
expect_says "triggers that can't be told: the message names the file, the later run and the way on" "one: its triggers can't be told from the \`on:\` in $WF/one.yml (its \`on:\` isn't in a plain form$AS_LIST), so it isn't known whether marking the pull request ready starts it; the later run 101 skipped every job, so it doesn't settle that; push again for a new result"
expect_verdict "triggers that can't be told, and a later run skipped every job: the merge verdict stops" "error:execute:ci"
across "$ODD" in_progress null
expect_list "triggers that can't be told, a later run skipped every job, and the one from before ready is going: not passed" "$STUCK"

# A run whose workflow file isn't among those read.
# unlisted <created offset> <bucket> [path]
unlisted() {
    fixture; workflow lint.yml "$QUIET"; run_ 300 gone.yml "$1" completed success; check lint gone.yml 300 "$2" "$(($1 + 1))"
    [ -z "${3-}" ] || nameless ".path = \"$3\""
}
unlisted -200 pass
expect_list "a run from before ready whose file isn't among those read: its pass doesn't count" "$STUCK"
expect_says "a run whose file isn't among those read: the message says so" "gone: its triggers can't be told from the \`on:\` in $WF/gone.yml (the file isn't among the workflow files read), so it isn't known whether marking the pull request ready starts it"
unlisted -200 skipping
expect_list "a run from before ready whose file isn't among those read: its skip doesn't count" "$STUCK"
unlisted 3 pass
expect_list "a run from right after ready whose file isn't among those read: its pass counts" "$GREEN"
unlisted 3 skipping
expect_list "a run from right after ready whose file isn't among those read: its skip doesn't count" "$STUCK"
unlisted 100 skipping
expect_list "a run from a minute after ready whose file isn't among those read: its skip counts" "$GREEN"
unlisted -200 pass dynamic/pages/pages-build-deployment
expect_list "a run of GitHub's own workflow has no file: its pass counts" "$GREEN"
before; nameless '.path = null'
expect_wait "a run without a path after ready: /work-on reads again" 1
expect_says "a run without a path after ready: the message names the run" "run 100 doesn't say which workflow file it is from"

# ---------------------------------------------------------------------------
# A pull request that changed in the last minute
# ---------------------------------------------------------------------------

# recent <on:>: never seen to be marked ready, and changed 10 s ago. gate.yml
# passed in run 100, minutes before.
SINCE="and it isn't known yet whether it was marked ready then, so its checks are waited for until 60 s have passed"
changed() { edit facts ".data.repository.pullRequest.updatedAt = \"$(at "$1")\""; }
recent() { fixture; never_draft; changed 290; workflow gate.yml "$1"; run_ 100 gate.yml -200 completed success; check gate gate.yml 100 pass -190; relevant gate.yml gate; }
recent "$LISTENS"
expect_list "changed 10 seconds ago, and a workflow starts on ready: pending" "$HELD"
expect_says "changed 10 seconds ago: the message says what is waited for" "the pull request changed at $(at 290), $SINCE"
expect_wait "changed 10 seconds ago, and a workflow starts on ready: /work-on waits" 1
expect_verdict "changed 10 seconds ago, and a workflow starts on ready: the merge verdict waits" "pending:checks"
LIMIT=1
expect_list "changed 10 seconds ago, with a limit of 1: pending" "$HELD and ($STUCK | not)"
expect_wait "changed 10 seconds ago, with a limit of 1: /work-on waits" 1
LIMIT=""
clock 349
expect_list "changed 59 seconds ago: pending" "$HELD"
clock 350
expect_list "changed 60 seconds ago: green" "$GREEN"
expect_wait "changed 60 seconds ago: /work-on goes on" 0
recent "$QUIET"
expect_list "changed 10 seconds ago, and nothing starts on ready: green at once" "$GREEN"
expect_wait "changed 10 seconds ago, and nothing starts on ready: /work-on goes on" 0
expect_verdict "changed 10 seconds ago, and nothing starts on ready: the merge verdict goes on" "awaiting:merge-not-requested"
recent "$QUIET
$DRAFTS"
expect_list "changed 10 seconds ago, and a job has a condition on drafts: pending" "$HELD"
recent "$ODD"
expect_list "changed 10 seconds ago, and triggers that can't be told: pending" "$HELD"
recent "$QUIET"; edit files '.data.repository.merge.entries[0].object.text = null'
expect_list "changed 10 seconds ago, and a workflow file cut short: pending" "$HELD"
clock 350
expect_list "changed 60 seconds ago, and a workflow file cut short: green" "$GREEN"
recent "$QUIET"; echo "gh: Resource not accessible by personal access token" > "$FIX/files.fail"
expect_list "changed 10 seconds ago, and GitHub refuses the workflow files: pending" "$HELD and ($STUCK | not)"
clock 350
expect_list "changed 60 seconds ago: the workflow files aren't needed" "$GREEN"
recent "$QUIET"; echo "HTTP 502: bad gateway" > "$FIX/files.fail"
expect_wait "changed 10 seconds ago, and a failed read of the workflow files: /work-on waits" 1
recent "$QUIET"; run_ 300 gone.yml -200 completed success; check lint gone.yml 300 pass -190
expect_list "changed 10 seconds ago, and a run's file isn't among those read: pending" "$HELD"
recent "$LISTENS"; echo '[]' > "$FIX/checks.json"; check gate gate.yml 100 fail -190
expect_verdict "changed 10 seconds ago, and a check failed: the merge verdict stops" "error:execute:ci"
recent "$LISTENS"; edit facts '.data.repository.pullRequest.isDraft = true'
expect_list "a draft that changed 10 seconds ago: green" "$GREEN"
recent "$LISTENS"; edit facts '.data.repository.pullRequest.state = "MERGED"'
expect_list "a merged pull request that changed 10 seconds ago: green" "$GREEN"
fixture; never_draft; changed 290; workflow gate.yml "$LISTENS"; status_ ci/other https://ci.example.com/1
expect_list "changed 10 seconds ago, and only a commit status is listed: pending" "$HELD"
clock 350
expect_list "changed 60 seconds ago, and only a commit status is listed: green" "$GREEN"
recent "$LISTENS"; relevant other.yml other; LIMIT=200
expect_wait "changed 10 seconds ago, and a relevant check has no run past the limit: /work-on waits" 1
clock 350
expect_wait "changed 60 seconds ago, and a relevant check has no run past the limit: /work-on stops" 4
LIMIT=""
recent "$LISTENS"; edit facts 'del(.data.repository.pullRequest.updatedAt)'
expect_wait "the answer doesn't say when the pull request changed: /work-on reads again" 1
expect_says "the answer doesn't say when the pull request changed: the message says what couldn't be read" "when the pull request was marked ready could not be read"

# seen <changed offset>: marked ready 10 s ago. lint.yml doesn't start on that,
# and it has a condition on drafts.
seen() { fixture 10; changed "$1"; workflow lint.yml "$QUIET
$DRAFTS"; run_ 300 lint.yml -200 completed success; check build lint.yml 300 pass -190; }
seen 0
expect_list "a ready event in the second of the change explains it: green" "$GREEN"
seen -1
expect_list "a ready event a second newer than the change explains it: green" "$GREEN"
seen 1
expect_list "a ready event a second older than the change doesn't explain it: pending" "$HELD"
before; run_ 101 gate.yml 3 completed success; echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 pass; changed 290
expect_list "marked ready minutes ago, and changed 10 seconds ago: pending" "$HELD"
clock 350
expect_list "marked ready minutes ago, and changed 60 seconds ago: green" "$GREEN"

# A comment 20 s after ready only makes the wait longer.
before; changed 20; clock 30
expect_list "a comment after ready, and no new run yet: pending" "$HELD"
run_ 101 gate.yml 3 completed success; echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 pass
clock 59
expect_list "a comment after ready, at 59 seconds: pending" "$HELD"
clock 79
expect_list "a comment after ready, at 79 seconds: pending" "$HELD"
clock 80
expect_list "a comment after ready, 60 seconds after it: green" "$GREEN"
before; changed 20; clock 90
expect_list "a comment after ready, and the ready run is still to come: pending" "$HELD"
LIMIT=1
expect_list "a comment after ready, and the wait for the ready run runs out: not passed" "$STUCK"
LIMIT=""

before 20; run_ 101 gate.yml 0 completed success; echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 skipping 1
expect_list "a push's run in the same second as the event: pending in the first minute" "$HELD"
before; run_ 101 gate.yml 0 completed success; run_ 102 gate.yml 3 in_progress null
echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 skipping 1
expect_list "a push's run in the same second as the event: the ready run decides" "$HELD"

before 320; clock 20; run_ 101 gate.yml 0 completed success; echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 pass 1
expect_list "this machine's clock is five minutes ahead: GitHub's time counts" "$HELD"
before 10; clock 310; run_ 101 gate.yml 3 completed success; echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 pass 4
expect_list "this machine's clock is five minutes behind: GitHub's time counts" "$GREEN"

fixture; workflow gate.yml "$LISTENS"; run_ 100 gate.yml -200 completed success 2; check gate gate.yml 100 pass 10
expect_list "an older run repeated after ready doesn't count" "$HELD"

# Two events of one workflow: a push's pass doesn't hide the run still to come.
before; echo '[]' > "$FIX/checks.json"; run_ 200 gate.yml -200 completed success; check build gate.yml 200 pass -190
jq -c 'if .id == 200 then .event = "push" else . end' "$FIX/runs.list" > "$FIX/edit" && mv "$FIX/edit" "$FIX/runs.list"
expect_list "another event's pass of the same workflow doesn't hide the run waited for" "$HELD"

# pushed <bucket>: gate.yml's push run 200, which lists gate that way, beside
# what the case has.
pushed() {
    run_ 200 gate.yml -200 completed success
    jq -c 'if .id == 200 then .event = "push" else . end' "$FIX/runs.list" > "$FIX/edit" && mv "$FIX/edit" "$FIX/runs.list"
    check gate gate.yml 200 "$1" -190; edit checks 'map(if .link | test("/runs/200/") then .event = "push" else . end)'
}
listed_by_push() { before; echo '[]' > "$FIX/checks.json"; pushed "${1:-pass}"; }
listed_by_push
expect_wait "a push's pass, and the ready run is still to come: /work-on waits" 1
LIMIT=200
expect_wait "a push's pass, and the wait for the ready run runs out: /work-on stops" 4
LIMIT=""
listed_by_push; run_ 101 gate.yml 3 in_progress null
expect_wait "a push's pass, and the pull request's run is going: /work-on waits" 1
listed_by_push; run_ 101 gate.yml 3 completed success
expect_wait "a push's pass, and the pull request's run ended without the check: /work-on waits" 1
LIMIT=200
expect_wait "a push's pass, and the pull request's run ended without the check past the limit: /work-on stops" 4
LIMIT=""
for b in pass:0 fail:1; do
    listed_by_push; run_ 101 gate.yml 3 completed success; check gate gate.yml 101 "${b%:*}"
    expect_wait "a push's pass beside the pull request's $b" "${b#*:}"
done
for b in fail cancel; do
    listed_by_push "$b"; run_ 101 gate.yml 3 completed success; check gate gate.yml 101 pass
    expect_wait "a push's $b beside the pull request's pass: /work-on doesn't pass" 1
done
fixture; never_draft; pushed pass; relevant gate.yml gate
expect_wait "a push's pass, and no run of the pull request: /work-on goes on" 0
fixture; never_draft; pushed pass; relevant gate.yml gate
jq -c '.status = "in_progress" | .conclusion = null' "$FIX/runs.list" > "$FIX/edit" && mv "$FIX/edit" "$FIX/runs.list"
echo '[]' > "$FIX/checks.json"; run_ 101 gate.yml 3 completed success; check gate gate.yml 101 pass
expect_wait "the pull request's pass, and a push's run is going: /work-on waits" 1

# A relevant check of a workflow with no run at the head.
missing() { fixture; never_draft; run_ 100 one.yml "${1:--200}" completed success; check one one.yml 100 pass; relevant one.yml one; relevant gate.yml gate; }
missing
expect_wait "a relevant check of a workflow with no run: /work-on waits" 1
LIMIT=400
expect_wait "a relevant check of a workflow with no run, and the wait runs out: /work-on stops" 4
expect_says "a relevant check of a workflow with no run: the message says what was waited for" "no run at the head accounts for it: waited 500 s for one, longer than the limit of 400 s"
missing 0
expect_wait "a relevant check of a workflow with no run: a newer run starts the wait again" 1
LIMIT=""

fixture; never_draft; run_ 100 one.yml -200 completed success; run_ 101 two.yml 3 completed success 1 8
check one one.yml 100 pass; check two two.yml 101 pass
expect_list "a result from another pull request's run: pending" "$HELD"
LIMIT=200
expect_list "a result from another pull request's run, and the wait runs out: not passed" "$STUCK"
LIMIT=""

fixture; quiet; workflow gate.yml "$LISTENS"; run_ 100 gate.yml -200 completed success; relevant gate.yml gate
nameless 'if .id == 100 then .name = "ga\nte" else . end'
expect_wait "a relevant check of a workflow whose name has a line break: /work-on waits" 1
expect_says "a workflow name with a line break is printed on one line" "pr-checks: gate isn't listed: ga te: starts when a pull request is marked ready"

# written <bucket>: a check a job wrote through the API, with its own link.
written() { check report one.yml 999 "$1"; edit checks 'map(if .name == "report" then .link = "https://ci.example.com/1" else . end)'; }
alone() { fixture; never_draft; run_ 100 one.yml -200 "${1:-completed}" "${2:-success}" "${3:-1}"; check one one.yml 100 "${4:-pass}" 5; written pass; }
alone
expect_list "a check whose link names no run, from its workflow's only run: it counts" "$GREEN"
alone in_progress null
expect_list "a check whose link names no run, and the only run is going: pending" "$HELD"
alone completed failure 1 fail
expect_verdict "a check whose link names no run, and the only run failed: the merge verdict stops" "error:execute:ci"
alone completed success 2
expect_list "a check whose link names no run, and its run was repeated: not passed" "$STUCK"
expect_says "a check whose link names no run: the message says so" "report (one): its link names no run, so it isn't known which run it is from"
alone; run_ 101 one.yml 3 completed success; job_ 101 one completed success
expect_list "a check whose link names no run, and two runs: not passed" "$STUCK"
fixture; never_draft; run_ 100 two.yml -200 completed success; check two two.yml 100 pass; written pass
expect_list "a check whose link names no run, and its workflow has none: not passed" "$STUCK"
fixture; never_draft; run_ 100 two.yml -200 completed success; check two two.yml 100 pass; written fail
expect_list "a failed check whose link names no run stays failed" 'any(.[]; .name == "report" and .bucket == "fail")'
# Both forms a missing workflow name can take: empty and null.
unnamed() { edit checks 'map(if .name == "report" then (.workflow = ""), (.name = "report 2" | .workflow = null) else . end)'; }
for gone in 'path = null' 'name = ""'; do
    label="a check without a workflow name isn't matched to a run without a ${gone%% *}"
    alone; unnamed; nameless ".$gone"
    expect_list "$label" 'map({name, bucket, state}) | sort_by(.name) == [{name: "one", bucket: "pass", state: "SUCCESS"},
        {name: "report", bucket: "unreadable", state: "UNSETTLED"}, {name: "report 2", bucket: "unreadable", state: "UNSETTLED"}]'
    expect_says "$label: the message names the check" "report (): its link names no run, so it isn't known which run it is from"
    expect_verdict "$label: the merge verdict stops" "error:execute:ci"
done
alone; unnamed; edit checks 'map(select(.name != "one"))'
expect_list "a check without a workflow name, and no check links to a run: not passed" 'length == 2 and all(.[]; .bucket == "unreadable" and .state == "UNSETTLED")'
before; edit checks 'map(.link = "https://ci.example.com/1")'
expect_list "a check whose link names no run, and the only run is from before ready: pending" "$HELD"

before; edit files '.data.repository.merge = null'
expect_list "no merge commit: the triggers are read at the head" "$HELD"
before; edit files '.data.repository.merge.entries = [] | .data.repository.head.entries = []'
expect_list "pull_request triggers aren't read on the default branch" "$STUCK"

# absent: gate.yml starts on ready and has no run at the head; lint.yml has one.
absent() { fixture "${1:-300}"; quiet; workflow gate.yml "${2:-$LISTENS}"; }
absent
expect_list "a workflow that doesn't run for this change isn't waited for" "$GREEN"
absent 30
expect_list "a workflow with no run is pending in the first minute" "$HELD"
OUT=$(sut env CHECKS_READY_SETTLE=0 "$SCRIPT_DIR/pr-checks.sh" 7 --json name,bucket)
if jq -e "$HELD" >/dev/null 2>&1 <<<"$OUT"; then pass "the first minute can't be switched off from the environment"
else fail "the first minute can be switched off from the environment: [$OUT]"; fi
fixture 70; workflow lint.yml "$QUIET"; run_ 300 lint.yml 30 completed success; check lint lint.yml 300 pass 35; workflow gate.yml "$LISTENS"
expect_list "a workflow with no run is pending in the first minute after a push" "$HELD"
absent; edit facts '.data.repository.pullRequest.mergeable = "CONFLICTING"'
expect_list "a conflict with the base: a workflow with no run is pending" "$HELD"
absent; edit facts '.data.repository.pullRequest.mergeable = "UNKNOWN"'
expect_list "GitHub doesn't know yet if it merges: a workflow with no run is pending" "$HELD"
absent 300 'on:
  pull_request:
    types: [ready_for_review]'
expect_list "a workflow that starts only on ready is waited for" "$HELD"
echo "$WF/gate.yml" > "$FIX/disabled"
expect_list "a disabled workflow isn't waited for" "$GREEN"
fixture; workflow gate.yml "$LISTENS"
status_ ci/other https://ci.example.com/1
expect_list "no workflow has a run at the head: a commit status alone doesn't pass" "$HELD"

# ---------------------------------------------------------------------------
# The end of the wait, and triggers that can't be told
# ---------------------------------------------------------------------------

before; LIMIT=200
expect_list "the wait runs out: never a pass" "$STUCK"
expect_says "the wait runs out: the message says what was waited for" "s for a run from after the pull request was marked ready, longer than the limit of 200 s, so it hasn't passed"
expect_wait "the wait runs out: /work-on stops" 4
before; run_ 101 gate.yml 3 in_progress null; job_ 101 part queued null
expect_list "a job GitHub lists as queued isn't cut short" "$HELD and ($STUCK | not)"
LIMIT=""

# An older failure can still be fixed, so an answer waiting can't settle never
# takes its place.
for b in cancel fail; do
    KEPT="any(.[]; .name == \"gate\" and .bucket == \"$b\")"
    before; echo '[]' > "$FIX/checks.json"; check gate gate.yml 100 "$b" -190
    expect_list "an older run's $b, with a run still to come: pending" "$HELD"
    LIMIT=200
    expect_list "an older run's $b, and the wait runs out: it stays" "$KEPT"
    expect_wait "an older run's $b, and the wait runs out: /work-on can still fix it" 1
    LIMIT=""
    edit files '.data.repository.merge.entries[0].object.text = null'
    expect_list "an older run's $b, and triggers that can't be told: it stays" "$KEPT"
    expect_wait "an older run's $b, and triggers that can't be told: /work-on can still fix it" 1
done

before; run_ 101 gate.yml 3 completed success; echo '[]' > "$FIX/checks.json"; check other gate.yml 101 pass
expect_wait "a relevant check no run listed: /work-on waits" 1
LIMIT=200
expect_wait "a relevant check no run listed, and the wait runs out: /work-on stops" 4
expect_says "a relevant check no run listed: the message names the check and the run" "for a check the newest run 101 ended without"
LIMIT=""

before; edit files '.data.repository.merge.entries[0].object.text = null'
expect_list "a workflow file cut short: not passed" "$STUCK"
expect_says "a workflow file cut short: the message names it" "gate: its triggers can't be told from the \`on:\` in $WF/gate.yml (GitHub gave its text cut short or not at all), so it isn't known whether marking the pull request ready starts it"
expect_wait "a workflow file cut short: /work-on stops" 4

before; run_ 101 gate.yml 3 completed success
echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 pass; echo "HTTP 502: bad gateway" > "$FIX/files.fail"
expect_wait "a failed read of the workflow files: /work-on waits" 1
rm "$FIX/files.fail"
expect_wait "the next read answers: /work-on goes on" 0

# GitHub refuses the workflow files: reading again won't help.
REFUSED="gh: Resource not accessible by personal access token"
before; echo "$REFUSED" > "$FIX/files.fail"
expect_list "the workflow files are refused: not passed" "$STUCK"
expect_says "the workflow files are refused: the message names the read and the reason" "gate: its triggers can't be told from the \`on:\` in $WF/gate.yml (the workflow files could not be read: $REFUSED)"
expect_wait "the workflow files are refused: /work-on stops" 4
expect_verdict "the workflow files are refused: the merge verdict stops" "error:execute:ci"
clock 30
expect_wait "the workflow files are refused, in the first minute: /work-on waits" 1
before; echo "gh: API rate limit exceeded (HTTP 403)" > "$FIX/files.fail"
expect_wait "a rate limit on the workflow files: /work-on waits" 1
LIMIT=200
expect_wait "a rate limit on the workflow files, and the wait runs out: /work-on stops" 4
LIMIT=""
before; run_ 101 gate.yml 3 completed success; echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 pass; echo "$REFUSED" > "$FIX/files.fail"
expect_wait "the workflow files are refused, with a run from after ready: /work-on goes on" 0
expect_list "the workflow files are refused, with a run from after ready: another workflow may still start" "$STUCK"
before; edit files '.data.repository = {merge: null, head: null, base: null}'
expect_list "GitHub answers without the workflow files: not passed" "$STUCK"
before; edit files '.data.repository.merge = null | .data.repository.head = null'
expect_list "GitHub answers with the default branch's files only: not passed" "$STUCK"

# trigger <label> <held|green|stuck> <text>: one form of `on:`, with an older run.
trigger() {
    fixture; workflow gate.yml "$3"; run_ 100 gate.yml -200 completed success; check gate gate.yml 100 pass -190
    case "$2" in held) expect_list "trigger form: $1" "$HELD" ;; green) expect_list "trigger form: $1" "$GREEN" ;; *) expect_list "trigger form: $1" "$STUCK" ;; esac
}
trigger "a string" green 'on: pull_request # not ready_for_review
jobs: {}
env: {X: ready_for_review}'
trigger "a list" green 'on: [push, pull_request]
env: {X: ready_for_review}'
trigger "a list over lines" green 'on:
- push
- pull_request
env: {X: ready_for_review}'
trigger "a quoted key and a list of types" held '"on":
  workflow_dispatch: {}
  pull_request:
    branches: ["**"]
    types:
      - opened
      - "ready_for_review"
jobs: {}'
trigger "types over several lines" held 'on:
  pull_request:
    types: [opened,
      ready_for_review]
  push:'
trigger "another event's types" green 'on:
  pull_request:
  pull_request_review:
    types: [ready_for_review]'
trigger "pull_request_target's types, with no run of that event yet" held 'on:
  pull_request:
  pull_request_target:
    types: [ready_for_review]'
trigger "pull_request_target's types, beside a plain list of pull_request's without it" held 'on:
  pull_request:
    types: [opened]
  pull_request_target:
    types: [ready_for_review]'
# Once the run that ready started is listed, pull_request's own result from
# before ready counts.
fixture; workflow gate.yml 'on:
  pull_request:
    types: [opened]
  pull_request_target:
    types: [ready_for_review]'
run_ 100 gate.yml -200 completed success; run_ 101 gate.yml 3 completed success; check gate gate.yml 100 pass -190
jq -c 'if .id == 101 then .event = "pull_request_target" else . end' "$FIX/runs.list" > "$FIX/edit" && mv "$FIX/edit" "$FIX/runs.list"
expect_list "only pull_request_target starts on ready and its run is listed: pull_request's older result counts" "$GREEN"
# odd <label> <part named as odd> <text>: a form the reader doesn't take as
# plain, for each of the two events (EVENT in the text), alone and beside a plain
# list of the other event's. The answer is unknown each time, never no.
odd() {
    local event other text part
    for event in pull_request pull_request_target; do
        other=pull_request_target; [ "$event" = pull_request ] || other=pull_request
        text=${3//EVENT/$event}; part=${2//EVENT/$event}
        trigger "$1, $event" stuck "$text"
        expect_says "$1, $event: the message names the file and what to write" "gate: its triggers can't be told from the \`on:\` in $WF/gate.yml ($part$AS_LIST), so it isn't known"
        trigger "$1, $event, beside a plain list of $other's" stuck "$text
  $other:
    types: [ready_for_review]"
    done
}
ITS="its EVENT isn't in a plain form"
BLOCK="its \`on:\` isn't in a plain form"
odd "a map on the line after on" "$BLOCK" 'on:
  { EVENT: { types: [opened, ready_for_review] } }'
odd "a map on the line after the event" "$ITS" 'on:
  EVENT:
    { types: [opened, ready_for_review] }'
odd "a map on the event's line" "$ITS" 'on:
  EVENT: { types: [opened, ready_for_review] }'
odd "a list that goes on in a less indented line" "$BLOCK" 'on:
  EVENT:
    types: [opened,
  ready_for_review]'
odd "a list cut off after ready_for_review" "$BLOCK" 'on:
  EVENT:
    types: [ready_for_review,
  synchronize]'
odd "a list that goes on at the start of a line" "it has a line that starts with something else than a plain key" 'on:
  EVENT:
    types: [opened,
ready_for_review]'
odd "a map that goes on at the start of a line" "$BLOCK" 'on: {
EVENT: { types: [opened, ready_for_review] }
}'
odd "an alias at the start of a line" "$ITS" 'env:
  R: &r ready_for_review
on:
  EVENT:
    types: [
      opened,
      *r
    ]'
odd "an alias named with a digit" "$ITS" 'env:
  R: &1 ready_for_review
on:
  EVENT:
    types: [opened, *1]'
odd "an alias for the event's settings" "$ITS" 'x: &x {types: [ready_for_review]}
on:
  EVENT: *x'
odd "a merge key" "$ITS" 'x: &x
  types: [ready_for_review]
on:
  EVENT:
    <<: *x'
odd "an anchor" "$ITS" 'on:
  EVENT: &x
    types: [ready_for_review]'
odd "a tag" "$ITS" 'on:
  EVENT:
    types: !!seq [ready_for_review]'
odd "a # in quotes before the types" "$ITS" 'on:
  EVENT: { paths-ignore: ["docs/C #/**"], types: [opened, ready_for_review] }'
odd "an escape in the type" "$ITS" 'on:
  EVENT:
    types: [opened, "ready_for\u005freview"]'
odd "an escape in the event's name" "$BLOCK" 'on:
  "\u0070ull_request":
    types: [ready_for_review]
  workflow_dispatch:'
odd "an explicit key" "$BLOCK" 'on:
  ? EVENT
  : types: [ready_for_review]'
odd "a block of text as the types" "$ITS" 'on:
  EVENT:
    types: |
      ready_for_review'
odd "a quote left open in another event" "its push isn't in a plain form" "on:
  push:
    branches: ['a
      ', b]
  EVENT:
    types: [ready_for_review]"
odd "types twice" "$ITS" 'on:
  EVENT:
    types: [ready_for_review]
    types: [opened]'
odd "a list without a type" "$ITS" 'on:
  EVENT:
    types: []'
odd "a star as the type" "$ITS" 'on:
  EVENT:
    types: ["*"]'
odd "null as the types" "$ITS" 'on:
  EVENT:
    types: null'
odd "a next-line character in a comment" "it has a character that some readers take for a line break" "on:
  EVENT: # a"$'\xc2\x85'"jobs:
    types: [ready_for_review]"
odd "a quote left open in the types" "$ITS" "on:
  EVENT:
    types: [opened, 'a
      ', ready_for_review]"
odd "a no-break space before a #" "$ITS" "on:
  EVENT:
    types: [opened, a"$'\xc2\xa0'"# b, ready_for_review]"
odd "a closing bracket in plain text beside one left open" "its workflow_call isn't in a plain form" "on:
  workflow_call:
    inputs:
      a:
        description: Close it with }
        type: string
    secrets: {x: {description: y},
jobs: {description: z}}
  EVENT:
    types: [opened, ready_for_review]"
odd "a quoted text that ends its line in two quotes" "its workflow_dispatch isn't in a plain form" "on:
  workflow_dispatch:
    inputs:
      a:
        description: 'the users''
jobs:
  list'
  EVENT:
    types: [opened, ready_for_review]"
odd "a quoted type that ends its line in two quotes" "$ITS" "on:
  EVENT:
    types: [opened, 'a''
      # x', ready_for_review
      ]"
odd "a quote after a space and a colon" "its workflow_call isn't in a plain form" "on:
  workflow_call:
    secrets: {\"x\" :{\"description\" :'}}
jobs:
  y'}}
  EVENT:
    types: [ready_for_review]"
odd "a # right after a quote" "its workflow_call isn't in a plain form" "on:
  workflow_call:
    secrets: {x: {description: 'x'#}
      },
jobs: {description: z}}
  EVENT:
    types: [ready_for_review]"
odd "a # right after a bracket" "its workflow_dispatch isn't in a plain form" "on:
  workflow_dispatch:
    inputs: {x: {options: [x]#}
      },
jobs: {description: z}}
  EVENT:
    types: [ready_for_review]"
odd "a quote right after a question mark" "its workflow_call isn't in a plain form" "on:
  workflow_call:
    secrets: {?'x}
jobs:
  y' : {description: z}}
  EVENT:
    types: [ready_for_review]"
trigger "a file written as one map, with a second on in its text" stuck '{on: {pull_request: {types: [ready_for_review]}}, env: {X: "
on: push
"}}'
expect_says "a file written as one map: the message says so" "(it has a line that starts with something else than a plain key$AS_LIST)"
trigger "an event twice" stuck 'on:
  pull_request:
    types: [ready_for_review]
  pull_request:'
expect_says "an event twice: the message says so" "(its \`on:\` names an event more than once$AS_LIST)"
trigger "no on at the start of a line" stuck 'name: x
On:
  pull_request:
    types: [ready_for_review]'
expect_says "no on at the start of a line: the message says so" "(it doesn't have exactly one \`on:\` at the start of a line$AS_LIST)"
# The plain forms, each with the answer it still gives.
trigger "a list on the event's line" held 'on:
  pull_request:
    types: [opened, "ready_for_review"]'
trigger "a list with dashes level with its key" held 'on:
  pull_request:
    types:
    - opened
    - ready_for_review'
trigger "one type without a list" held 'on:
  pull_request:
    types: ready_for_review'
trigger "a list whose bracket closes level with its key" held 'on:
  pull_request:
    types: [
      opened,
      ready_for_review
    ]
  push:'
trigger "a comma at the end of the list" held 'on:
  pull_request:
    types: [
      opened,
      ready_for_review,
    ]'
trigger "comments on every line" held "on: # one
  # two
  pull_request: # don't
    # three
    types: [opened, # four
      ready_for_review] # five"
trigger "a # in quotes in a list of paths" held 'on:
  pull_request:
    paths-ignore: ["docs/C #/**"]
    types: [ready_for_review]'
trigger "a schedule with its dash level with its key" held "on:
  schedule:
  - cron: '0 0 * * *'
  pull_request:
    types: [ready_for_review]"
trigger "text that looks like an event in another event's description" held 'on:
  workflow_call:
    inputs:
      a:
        description: >-
          pull_request: { "x
        type: string
  pull_request:
    types: [ready_for_review]'
# plain <label> <held|green> <text>: a plain form, for each of the two events.
plain() { local event; for event in pull_request pull_request_target; do trigger "$1, $event" "$2" "${3//EVENT/$event}"; done; }
plain "a list of types" held 'on:
  EVENT:
    types: [opened, ready_for_review]'
plain "types without ready_for_review" green 'on:
  EVENT:
    types: [opened, synchronize]'
plain "an apostrophe in another event's text" held "on:
  workflow_dispatch:
    inputs:
      a:
        description: Don't use this # by hand
  EVENT:
    types: [opened, ready_for_review]"
plain "an apostrophe before a comment that names the type" green "on:
  workflow_dispatch:
    inputs:
      a:
        description: Don't use this # ready_for_review
  EVENT:
    types: [opened]"
plain "an apostrophe in a key" held "on:
  workflow_dispatch:
    inputs:
      a:
        it's: [a, b]
  EVENT:
    types: [opened, ready_for_review]"
plain "names with a dash and a star" held 'on:
  push:
    branches: [release-*, v*-*]
  EVENT:
    branches:
      - release-*
    types: [opened, ready_for_review]'
plain "names with a dash and a star, without ready_for_review" green 'on:
  EVENT:
    branches: [main, release-*]'
plain "an arrow in another event's text" held 'on:
  workflow_dispatch:
    inputs:
      a:
        description: staging -> prod
  EVENT:
    types: [opened, ready_for_review]'
trigger "a list of types without ready_for_review" green 'on:
  pull_request:
    types: [opened, synchronize]'
trigger "no types" green 'on:
  pull_request:
  push:
    branches: [main]'
trigger "branches and paths with wildcards" green 'on:
  pull_request:
    branches: ["**", "!old/*", releases/**]
    paths:
      - "**.sh"
      - src/*'
trigger "an empty map" green 'on:
  pull_request: {}
  push: {branches: [main]}'
trigger "a list of events over several lines" green 'on: [push,
  pull_request]'
trigger "a string on the next line" green 'on:
  pull_request'
trigger "inputs with quotes and lists" green "on:
  workflow_dispatch:
    inputs:
      a:
        description: 'Say \"x\" # y'
        options: [a, b]
  pull_request:"
trigger "a branch named ready_for_review" green 'on:
  pull_request:
    branches: [ready_for_review]'
trigger "a form the reader doesn't know" stuck "$ODD"
expect_says "a form the reader doesn't know: the message names the file and the reason" "gate: its triggers can't be told from the \`on:\` in $WF/gate.yml (its \`on:\` isn't in a plain form$AS_LIST), so it isn't known"
fixture; workflow gate.yml "$ODD"; run_ 100 gate.yml -200 completed success; run_ 101 gate.yml 3 completed success; check gate gate.yml 101 pass
expect_list "triggers that can't be told, with a run from after ready: its result counts" "$GREEN"
fixture 30; workflow gate.yml "$ODD"; run_ 100 gate.yml -200 completed success; check gate gate.yml 100 pass -190
expect_list "triggers that can't be told: pending in the first minute" "$HELD and ($STUCK | not)"
# Two events, and only pull_request has a run: the other's may not be listed yet.
fixture 30; workflow gate.yml 'on: {pull_request: {types: [ready_for_review]}, pull_request_target: {types: [ready_for_review]}}'
run_ 101 gate.yml 3 completed success; check gate gate.yml 101 pass
expect_list "triggers that can't be told, a second event with no run: pending at 30 seconds" "any(.[]; .name == \"$WF/gate.yml\" and .bucket == \"pending\")"
clock 90
expect_list "triggers that can't be told, a second event with no run: not waited for at 90 seconds" "$GREEN"

# ---------------------------------------------------------------------------
# The gates in the templates
# ---------------------------------------------------------------------------

# The filter both CI gates apply: true, false, or stuck for a check waiting
# can't settle, unless one failed and can be fixed.
f=$(ci_gate_filter "$SCRIPT_DIR/ci-gate.sh")
got=$(for l in '[{"bucket":"pass","state":"SUCCESS"}]' '[{"bucket":"pending","state":"EXPECTED"},{"bucket":"unreadable","state":"UNSETTLED"}]' \
              '[{"bucket":"fail","state":"FAILURE"},{"bucket":"unreadable","state":"UNSETTLED"}]' '[{"bucket":"unreadable","state":"UNREADABLE"}]'; do
    jq -r "$f" <<<"$l"; done | tr '\n' ' ')
if [ "$got" = "true stuck false false " ]; then pass "the gates' filter tells a check waiting can't settle apart"; else fail "the gates' filter answered [$got]"; fi

# /work-on's gate beside scripts of another version. gate_exit <label> <code>
# <gate> <scripts>: a gate's exit code over the folder of scripts it is given.
NOW=$(koto_unquote_scalar "$(koto_gate_command "$REPO_ROOT/skills/work-on/koto-templates/work-on.md" ci_passing)")
EARLIER='"{{PLUGIN_ROOT}}/skills/work-on/scripts/ci-relevant.sh" --session "{{SESSION_NAME}}" --ci-wait "{{CI_WAIT}}" 7; case $? in 0) exit 0 ;; 1) ;; *) "{{PLUGIN_ROOT}}/skills/work-on/scripts/pr-checks.sh" 7 --json bucket --jq '"'"'length > 0 and ([.[] | select(.bucket != "pass" and .bucket != "skipping")] | length == 0)'"'"' | grep -q true && exit 0 ;; esac; "{{PLUGIN_ROOT}}/skills/work-on/scripts/ci-cancel-after-merge.sh" "{{SESSION_NAME}}" || "{{PLUGIN_ROOT}}/skills/work-on/scripts/ci-none-declared.sh" "{{SESSION_NAME}}" || exit 1'
gate_exit() {
    # Patterns in variables: bash 3.2 misreads a quoted one that holds a brace.
    local cmd="$3" rc dir='{{PLUGIN_ROOT}}/skills/work-on/scripts' name='{{SESSION_NAME}}' wait='{{CI_WAIT}}'
    cmd=${cmd//"$dir"/$4}
    cmd=${cmd//"$name"/s}
    cmd=${cmd//"$wait"/}
    case "$cmd" in *'{{'*) fail "$1: the gate wasn't filled in: $cmd"; return ;; esac
    sut sh -c "$cmd" >/dev/null
    rc=$?
    if [ "$rc" = "$2" ]; then pass "$1"; else fail "$1: the gate exited $rc, not $2: $(cat "$T/err")"; fi
}
before; run_ 101 gate.yml 3 completed success; echo '[]' > "$FIX/checks.json"; check gate gate.yml 101 pass
gate_exit "every check passed: a run opened on the earlier template goes on" 0 "$EARLIER" "$T/work-on"
gate_exit "every check passed: the gate goes on" 0 "$NOW" "$T/work-on"
before; run_ 101 gate.yml 3 completed success; echo '[]' > "$FIX/checks.json"; check other gate.yml 101 pass
LIMIT=200
gate_exit "a relevant check no run listed, and the wait runs out: a run opened on the earlier template waits" 1 "$EARLIER" "$T/work-on"
gate_exit "a relevant check no run listed, and the wait runs out: the gate stops the run" 4 "$NOW" "$T/work-on"
LIMIT=""
# Each gate as koto runs it, in an environment cleared of every name its
# template's pass_env doesn't list. held-own.sh answers with the pull request.
mkdir -p "$T/plugin/skills/execute/scripts/held" "$T/plugin/skills/work-on" && cp -R "$T/work-on" "$T/plugin/skills/work-on/scripts" || exit 1
printf '#!/usr/bin/env bash\necho 7\n' > "$T/plugin/skills/execute/scripts/held/held-own.sh"
chmod +x "$T/plugin/skills/execute/scripts/held/held-own.sh" || exit 1
# cleared <label> <code> <skill> <gate>
cleared() {
    local f="$REPO_ROOT/skills/$3/koto-templates/$3.md" cmd rc n names=() root='{{PLUGIN_ROOT}}' name='{{SESSION_NAME}}' wait='{{CI_WAIT}}' slug='{{PLAN_SLUG}}'
    cmd=$(koto_unquote_scalar "$(koto_gate_command "$f" "$4")")
    cmd=${cmd//"$root"/$T/plugin}; cmd=${cmd//"$name"/s}; cmd=${cmd//"$wait"/}; cmd=${cmd//"$slug"/s}
    case "$cmd" in *'{{'*) fail "$1: the gate wasn't filled in: $cmd"; return ;; esac
    for n in $(sed -n 's/^pass_env: \[\(.*\)\]$/\1/p' "$f" | tr -d ','); do
        [ -z "${!n-}" ] || names+=("$n=${!n}")
    done
    (cd "$T" && env -i PATH="$T/bin:$PATH" HOME="$T" TMPDIR="$T" GH_FIXTURE="$FIX" GH_RETRY_DELAYS=0 ${names[@]+"${names[@]}"} sh -c "$cmd") >/dev/null 2>"$T/err"
    rc=$?
    if [ "$rc" = "$2" ]; then pass "$1"; else fail "$1: the gate exited $rc, not $2: $(cat "$T/err")"; fi
}
for g in work-on:ci_passing execute:owned_ci_passing; do
    before
    cleared "$g with no wait limit set: waits" 1 "${g%%:*}" "${g#*:}"
    export SHIRABE_CHECKS_WAIT_LIMIT=200
    cleared "$g: SHIRABE_CHECKS_WAIT_LIMIT reaches it" 4 "${g%%:*}" "${g#*:}"
    unset SHIRABE_CHECKS_WAIT_LIMIT
done

# A stand-in for ci-relevant.sh that isn't green, over a list that is.
mkdir "$T/other" && cp "$T"/work-on/* "$T/other/" || exit 1
answers() { { echo '#!/usr/bin/env bash'; printf '%s\n' "$1" "exit 1"; } > "$T/other/ci-relevant.sh"; }
answers ":"
gate_exit "a script that prints nothing: the gate waits" 1 "$NOW" "$T/other"
answers "echo '$STUCK_LINE'"
gate_exit "a script that prints the line: the gate stops the run" 4 "$NOW" "$T/other"
answers "echo '$STUCK_LINE'; echo more"
gate_exit "a script that prints more than the line: the gate waits" 1 "$NOW" "$T/other"
# The relevant set can't be read (exit 2): every listed check is read.
printf '#!/usr/bin/env bash\nexit 2\n' > "$T/other/ci-relevant.sh"
for g in "$NOW" "$EARLIER"; do
    label="the gate"; [ "$g" = "$NOW" ] || label="the earlier template's gate"
    fixture; never_draft; run_ 100 one.yml -200 completed success; check one one.yml 100 pass; relevant one.yml one
    gate_exit "the relevant set can't be read, and every check passed: $label goes on" 0 "$g" "$T/other"
    run_ 200 two.yml -200 in_progress null; check two two.yml 200 pending
    gate_exit "the relevant set can't be read, and a check outside it is pending: $label waits" 1 "$g" "$T/other"
done
# A check named like the line, not reported yet.
fixture; never_draft; run_ 100 gate.yml -200 in_progress null
check "$STUCK_LINE" gate.yml 100 pending; relevant gate.yml "$STUCK_LINE"
expect_wait "a pending check named like the line: only stderr has its name" 1
expect_says "a pending check named like the line: stderr names it" "relevant, not passed: $STUCK_LINE (gate): pending"
gate_exit "a pending check named like the line: the gate waits" 1 "$NOW" "$T/work-on"

echo
echo "checks-newest_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
