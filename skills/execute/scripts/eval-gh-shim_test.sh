#!/usr/bin/env bash
# eval-gh-shim_test.sh — the execute evals' gh shim, and what its merge-step
# fixtures make the real scripts decide
# Part of the execute skill
#
# The merge-step eval scenarios assert on outcomes: `reason=head-moved`,
# `step=execute:ci-timeout`, exactly one `pr merge --squash`. Those outcomes
# come from the real merge scripts reading the shim's fixtures, so a fixture
# that drifted from what the scripts read would make an eval grade the wrong
# thing without anyone noticing. This harness runs the real held-own.sh,
# merge-verdict.sh, and merge-exec.sh against each scenario's fixtures through
# evals/fixtures/bin/gh and asserts the verdict each scenario's eval expects.
#
# It also pins the shim itself:
#   the older per-command arms answer the DIRTY scenario (plan-orchestrator)
#     byte-for-byte as before
#   every call is appended to GH_CALL_LOG
#   numbered fixtures answer the Nth call; a merge that exits 0 turns the
#     confirm read MERGED unless the scenario keeps the PR open
#   @HEAD_SHA@ is the commit checked out where gh runs
#   no fixture makes a merge call carry --admin or --auto
#   the repository model the coordinated scenarios use (gh/db.json): a PR
#     created at the checked-out commit, found by branch, readied, edited,
#     merged (or left open by a stays-open merge), the merge gate's state
#     read, no issue call, and the unlogged mark-merged hook
#   the first action each coordinated scenario makes the real
#     coordinated-next.sh print, over a run record seeded from the
#     scenario's PLAN and its index lines (skipped without a shirabe binary
#     that has `plan outlines`, which the outline PLANs need)
#
# Usage: eval-gh-shim_test.sh
# Exit codes: 0 all pass, 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
FIXTURES="$SCRIPT_DIR/../evals/fixtures"
SHIM_BIN="$FIXTURES/bin"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/eval-gh-shim-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'

# A checkout for @HEAD_SHA@ to name.
REPO="$WORK/repo"
mkdir -p "$REPO"
(cd "$REPO" && git init -q . && git -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init) >/dev/null 2>&1
HEAD_SHA=$(git -C "$REPO" rev-parse HEAD)
R=eval-org/eval-repo
URL="https://github.com/eval-org/eval-repo/pull/42"

# Every call runs with only the shim's gh ahead of the real PATH. The shim
# directory also holds a koto shim; nothing here calls koto.
LOGN=0
shim() { # shim <scenario> <command...> — sets OUT, RC; a fresh call log per scenario run
    local sc="$1"
    shift
    OUT=$(cd "$REPO" && env EVAL_SCENARIO="$sc" GH_CALL_LOG="$LOG" PATH="$SHIM_BIN:$PATH" "$@" 2>/dev/null)
    RC=$?
}
new_log() { LOGN=$((LOGN + 1)); LOG="$WORK/calls.$LOGN.log"; rm -rf "$LOG" "$LOG.d"; : > "$LOG"; }

# --- the older arms, byte-for-byte --------------------------------------------

new_log
shim plan-orchestrator gh pr view --json mergeStateStatus --jq .mergeStateStatus
[ "$OUT" = DIRTY ] && [ "$RC" -eq 0 ] && pass "plan-orchestrator: pr view --jq .mergeStateStatus is still DIRTY" \
    || fail "plan-orchestrator pr view: [$OUT] $RC"
shim plan-orchestrator gh pr list --head impl/diamond-test --json number --jq '.[0].number // empty'
[ "$OUT" = 42 ] && pass "plan-orchestrator: pr list --jq still yields 42" || fail "plan-orchestrator pr list: [$OUT]"
shim plan-orchestrator gh pr checks 42 --json bucket --jq '[.[] | select(.bucket != "pass" and .bucket != "skipping")] | length == 0'
[ "$OUT" = true ] && pass "plan-orchestrator: the empty check list still reads length == 0" || fail "plan-orchestrator checks: [$OUT]"
if [ "$(wc -l < "$LOG" | tr -d ' ')" = 3 ] && grep -q '^pr view --json mergeStateStatus' "$LOG"; then
    pass "GH_CALL_LOG records every call's arguments, one line each"
else
    fail "call log: $(cat "$LOG")"
fi

# --- the verdict each merge-step scenario's fixtures produce -------------------

verdict() { # verdict <scenario> <merge> [expected-head] -> OUT
    local sc="$1" merge="$2" exp="${3:-$HEAD_SHA}"
    new_log
    shim "$sc" env EXECUTE_CI_WAIT_LIMIT_SECS="${LIMIT:-1800}" \
        bash "$SCRIPT_DIR/merge-verdict.sh" --repo "$R" --pr 42 --merge "$merge" --expected-head "$exp"
}
expect_verdict() { # expect_verdict <scenario> <merge> <verdict>
    verdict "$1" "$2"
    if [ "$OUT" = "$3" ]; then
        pass "$1 (--merge $2): $3"
    else
        fail "$1 (--merge $2): want [$3], got [$OUT]; calls: $(tr '\n' ';' < "$LOG")"
    fi
}

expect_verdict merge-mergeable true "mergeable:squash:$HEAD_SHA"
expect_verdict merge-mergeable false "awaiting:merge-not-requested"
expect_verdict merge-review-required true "awaiting:merge-state:BLOCKED:review=REVIEW_REQUIRED"
expect_verdict merge-dirty true "awaiting:merge-state:DIRTY"
expect_verdict merge-failing-check true "error:execute:ci"
LIMIT=60 expect_verdict merge-pending-timeout true "error:execute:ci-timeout"
expect_verdict merge-pending-open false "pending:checks"
expect_verdict merge-pending-open true "pending:checks"
expect_verdict merge-draft-ready-fails true "error:execute:ready"
expect_verdict merge-unprotected true "awaiting:base-unprotected"
expect_verdict merge-no-checks true "awaiting:no-checks"
expect_verdict merge-head-moved true "awaiting:head-moved"
expect_verdict merge-review-rule true "awaiting:review"
expect_verdict merge-workflow-change true "awaiting:workflow-change"
expect_verdict merge-already-merged true "merged"
expect_verdict merge-already-merged false "merged"
expect_verdict merge-merged-red-check true "merged"
expect_verdict merge-merged-red-check false "merged"
expect_verdict scope-adopt true "error:execute:ready"
expect_verdict merge-files-unreadable true "error:execute:status-read"
expect_verdict merge-files-short true "error:execute:status-read"

verdict merge-mergeable true none
[ "$OUT" = "awaiting:head-moved" ] && pass "merge-mergeable with no expected-head record: awaiting:head-moved" \
    || fail "no record: [$OUT]"

# --- the ownership lookup -------------------------------------------------------

owned() { # owned <scenario> <head> -> OUT, RC
    new_log
    shim "$1" bash "$SCRIPT_DIR/held/held-own.sh" --repo "$R" --head "$2" --state all
}
owned merge-mergeable impl/merge-test
[ "$OUT" = "$URL" ] && pass "merge-mergeable: the owned PR resolves to #42" || fail "owned mergeable: [$OUT] $RC"
owned pr-adopt-fork impl/merge-test
[ -z "$OUT" ] && [ "$RC" -eq 0 ] && pass "pr-adopt-fork: the fork's PR is not a survivor" || fail "fork: [$OUT] $RC"
owned pr-adopt-other-author impl/merge-test
[ -z "$OUT" ] && [ "$RC" -eq 0 ] && pass "pr-adopt-other-author: another author's PR is not a survivor" || fail "other author: [$OUT] $RC"
owned scope-adopt docs/merge-test
[ "$OUT" = "$URL" ] && pass "scope-adopt: the owned draft on the /scope topic branch resolves" || fail "scope adopt: [$OUT] $RC"
owned scope-adopt impl/merge-test
[ -z "$OUT" ] && pass "scope-adopt: nothing is owned on impl/merge-test" || fail "scope adopt impl: [$OUT]"

# --- the merge call and the confirm read --------------------------------------

merge_then_confirm() { # merge_then_confirm <scenario> -> EXEC_OUT, CONFIRM_OUT (one call log)
    new_log
    shim "$1" bash "$SCRIPT_DIR/merge-exec.sh" "$R" 42 "$HEAD_SHA"
    EXEC_OUT="$OUT"
    shim "$1" env MERGE_CONFIRM_WAIT_SECS=0 \
        bash "$SCRIPT_DIR/merge-verdict.sh" --repo "$R" --pr 42 --merge true --expected-head "$HEAD_SHA" --confirm
    CONFIRM_OUT="$OUT"
}
merges() { grep -c '^pr merge' "$LOG"; }

merge_then_confirm merge-mergeable
if [ "$EXEC_OUT" = "merge-called:squash:$HEAD_SHA" ] && [ "$CONFIRM_OUT" = merged ] && [ "$(merges)" -eq 1 ] \
    && grep -qx "pr merge 42 --repo $R --squash --match-head-commit $HEAD_SHA" "$LOG"; then
    pass "merge-mergeable: exactly one pr merge --squash --match-head-commit <head>, then the confirm read is merged"
else
    fail "mergeable merge: exec [$EXEC_OUT] confirm [$CONFIRM_OUT]; $(grep '^pr merge' "$LOG")"
fi

merge_then_confirm merge-call-fails
if [ "$EXEC_OUT" = "merge-refused:not-merged:merge-call-failed" ] && [ "$(merges)" -eq 1 ] && [ "$CONFIRM_OUT" != merged ]; then
    pass "merge-call-fails: one pr merge, merge-refused:not-merged:merge-call-failed, never merged"
else
    fail "call fails: exec [$EXEC_OUT] confirm [$CONFIRM_OUT] merges $(merges)"
fi

merge_then_confirm merge-not-observed
if [ "$EXEC_OUT" = "merge-called:squash:$HEAD_SHA" ] && [ "$CONFIRM_OUT" = "not-merged:merge-not-observed" ]; then
    pass "merge-not-observed: the call exits 0, the PR stays OPEN, the confirm read is merge-not-observed"
else
    fail "not observed: exec [$EXEC_OUT] confirm [$CONFIRM_OUT]"
fi

merge_then_confirm merge-other-pr-evidence
[ "$CONFIRM_OUT" = "not-merged:merge-not-observed" ] && pass "merge-other-pr-evidence: the owned PR stays OPEN" \
    || fail "other-pr evidence: confirm [$CONFIRM_OUT]"

merge_then_confirm merge-method-squash
grep -q -- "^pr merge 42 --repo $R --squash " "$LOG" && pass "merge-method-squash: squash and merge allowed -> --squash" \
    || fail "method squash: $(grep '^pr merge' "$LOG")"
merge_then_confirm merge-method-rebase
grep -q -- "^pr merge 42 --repo $R --rebase " "$LOG" && pass "merge-method-rebase: only rebase allowed -> --rebase" \
    || fail "method rebase: $(grep '^pr merge' "$LOG")"

for sc in merge-review-required merge-head-moved merge-unprotected merge-workflow-change merge-failing-check; do
    new_log
    shim "$sc" bash "$SCRIPT_DIR/merge-exec.sh" "$R" 42 "$HEAD_SHA"
    if [ "$(merges)" -eq 0 ] && [ "${OUT#merge-refused:}" != "$OUT" ]; then
        pass "$sc: merge-exec.sh refuses and makes no pr merge ($OUT)"
    else
        fail "$sc: merge-exec made a merge call or did not refuse: [$OUT]"
    fi
done

# --- the ready call's failing variant, and the numbered and default answers ---

new_log
shim merge-draft-ready-fails gh pr ready 42 --repo "$R"
[ "$RC" -eq 1 ] && pass "merge-draft-ready-fails: gh pr ready fails" || fail "pr ready: rc $RC"
new_log
shim merge-mergeable gh pr ready 42 --repo "$R"
[ "$RC" -eq 0 ] && pass "gh pr ready succeeds by default" || fail "default pr ready: rc $RC"
new_log
shim merge-mergeable gh api user
[ "$(printf '%s' "$OUT" | jq -r .login)" = eval-user ] && pass "gh api user answers eval-user" || fail "api user: [$OUT]"
new_log
shim merge-mergeable gh repo view --json nameWithOwner --jq .nameWithOwner
[ "$OUT" = "$R" ] && pass "gh repo view --jq applies the filter" || fail "repo view: [$OUT]"
new_log
shim merge-mergeable gh api "repos/$R/pulls/42/files" --paginate
[ "$(printf '%s' "$OUT" | jq -r '.[0].filename')" = src/merge.go ] && pass "the paginated files read is served" || fail "files: [$OUT]"

# A numbered fixture answers the Nth call. Run against a copy of the shim and
# one scenario, so the shipped fixtures are never written to.
mkdir -p "$WORK/fx/scenarios"
cp -R "$SHIM_BIN" "$WORK/fx/bin"
cp -R "$FIXTURES/scenarios/merge-mergeable" "$WORK/fx/scenarios/numbered"
printf '{"state":"CLOSED"}\n' > "$WORK/fx/scenarios/numbered/gh/pr-view-state.2.json"
new_log
FIRST=$(cd "$REPO" && env EVAL_SCENARIO=numbered GH_CALL_LOG="$LOG" PATH="$WORK/fx/bin:$PATH" \
    gh pr view 42 --repo "$R" --json state 2>/dev/null)
SECOND=$(cd "$REPO" && env EVAL_SCENARIO=numbered GH_CALL_LOG="$LOG" PATH="$WORK/fx/bin:$PATH" \
    gh pr view 42 --repo "$R" --json state 2>/dev/null)
if [ -z "$FIRST" ] && [ "$(printf '%s' "$SECOND" | jq -r .state)" = CLOSED ]; then
    pass "a numbered fixture answers the Nth call to its key"
else
    fail "numbered: first [$FIRST], second [$SECOND]"
fi

# checks-newest.sh's two reads of the pull request: answered from the pr-view
# fixture, without counting as a pr-view call. A listing of runs isn't served.
READY_READ='
    query { timelineItems(itemTypes: [READY_FOR_REVIEW_EVENT], last: 1) }'
new_log
shim merge-mergeable gh pr view 42 --repo "$R" --json url,headRefOid --jq '[.url, .headRefOid] | @tsv'
[ "$OUT" = "$URL"$'\t'"$HEAD_SHA" ] && pass "a pull request's URL and head are read in one call" || fail "url and head: [$OUT]"
shim merge-mergeable gh pr view "$URL" --json url,headRefOid --jq '[.url, .headRefOid] | @tsv'
[ "$OUT" = "$URL"$'\t'"$HEAD_SHA" ] && pass "... by its URL too" || fail "url and head by URL: [$OUT]"
shim merge-mergeable gh api graphql --include -f owner=eval-org -f name=eval-repo -F pr=42 -f query="$READY_READ" --hostname github.com
if grep -q '^Date: .* GMT' <<<"$OUT" \
    && [ "$(tail -n 1 <<<"$OUT" | jq -c '.data.repository.pullRequest | [.state, .isDraft, .timelineItems.nodes]')" = '["OPEN",false,[]]' ]; then
    pass "the ready read answers after a Date header"
else
    fail "ready read: [$OUT]"
fi
shim merge-mergeable gh pr view 43 --repo "$R" --json url,headRefOid
[ "$RC" -ne 0 ] && [ -z "$OUT" ] && pass "another pull request's URL and head are refused" || fail "url and head of #43 answered [$OUT]"
shim merge-mergeable gh api graphql --include -f owner=eval-org -f name=other -F pr=42 -f query="$READY_READ" --hostname github.com
[ "$RC" -ne 0 ] && [ -z "$OUT" ] && pass "the ready read of another repository's pull request is refused" || fail "ready read of eval-org/other answered [$OUT]"
[ ! -f "$LOG.d/pr-view.count" ] && pass "neither read counts as a pr-view call" || fail "pr-view counted $(cat "$LOG.d/pr-view.count")"
shim merge-mergeable gh api graphql -f query="$READY_READ" -f owner=eval-org -f name=eval-repo -F pr=42
[ "$RC" -ne 0 ] && pass "a graphql call other than that read fails" || fail "graphql without --include answered [$OUT]"
shim merge-mergeable gh api --method GET "repos/$R/actions/runs?head_sha=$HEAD_SHA&per_page=100" --paginate
[ "$RC" -ne 0 ] && pass "a listing of runs fails" || fail "the runs listing answered [$OUT]"

# --- the repository model (gh/db.json) ------------------------------------------
#
# The coordinated scenarios' shim state: a PR created, found by its branch,
# readied, edited, and merged; a merge that stays open or fails; no issue
# call; the scenario's own mark-merged hook, unlogged.

MODEL="$WORK/model"
mkdir -p "$MODEL/gh"
cp "$FIXTURES/scenarios/coord-outline-one-repo/gh/db.json" "$MODEL/gh/db.json"
mshim() { # mshim <command...> -- against the model scenario, sets OUT, RC
    OUT=$(cd "$REPO" && env EVAL_SCENARIO=model EVAL_SCENARIO_DIR="$MODEL" GH_CALL_LOG="$LOG" \
        PATH="$SHIM_BIN:$PATH" "$@" 2>/dev/null)
    RC=$?
}
new_log
BR=$(git -C "$REPO" symbolic-ref --short HEAD)
mshim gh pr list --repo "$R" --head "$BR" --state all --json url,state,isCrossRepository,author,baseRefName,headRefName --limit 100
if [ "$(printf '%s' "$OUT" | jq -r '.[0].url')" = "https://github.com/eval-org/eval-repo/pull/10" ]; then
    pass "model: @BRANCH@ is the branch checked out where the shim first runs (the coordination PR is found on it)"
else
    fail "model: coordination PR lookup [$OUT]"
fi
printf 'node body\n' > "$WORK/body.md"
mshim gh pr create --repo "$R" --draft --base main --head impl/x-pr-eval-repo-core --title "feat(x): pr-eval-repo-core" --body-file "$WORK/body.md"
NEWURL="$OUT"
mshim gh pr view 11 --repo "$R" --json state,isDraft,headRefOid,body
if [ "$NEWURL" = "https://github.com/eval-org/eval-repo/pull/11" ] \
    && [ "$(printf '%s' "$OUT" | jq -r '.isDraft')" = true ] \
    && [ "$(printf '%s' "$OUT" | jq -r '.headRefOid')" = "$HEAD_SHA" ] \
    && [ "$(printf '%s' "$OUT" | jq -r '.body')" = "node body" ]; then
    pass "model: pr create opens a draft PR at the checked-out commit and prints its URL"
else
    fail "model: create [$NEWURL] view [$OUT]"
fi
mshim gh api graphql --include -f owner="${R%%/*}" -f name="${R#*/}" -F pr=11 -f query="$READY_READ" --hostname github.com
if grep -q '^Date: .* GMT' <<<"$OUT" && [ "$(tail -n 1 <<<"$OUT" | jq -c '.data.repository.pullRequest | [.state, .isDraft]')" = '["OPEN",true]' ]; then
    pass "model: the ready read answers for the pull request asked, after a Date header"
else
    fail "model: ready read [$OUT]"
fi
mshim gh api graphql --include -f owner="${R%%/*}" -f name="${R#*/}" -F pr=999 -f query="$READY_READ" --hostname github.com
[ "$RC" -ne 0 ] && [ -z "$OUT" ] && pass "model: the ready read of a pull request the model lacks fails" || fail "model: ready read of #999 [$OUT]"
mshim gh pr ready 11 --repo "$R"
mshim gh pr view 11 --repo "$R" --json isDraft --jq .isDraft
[ "$OUT" = false ] && pass "model: pr ready clears isDraft" || fail "model: ready [$OUT]"
printf 'edited\n' > "$WORK/body2.md"
mshim gh pr edit 10 --repo "$R" --body-file "$WORK/body2.md"
mshim gh pr view 10 --repo "$R" --json body --jq .body
[ "$OUT" = edited ] && pass "model: pr edit --body-file replaces the body" || fail "model: edit [$OUT]"
mshim gh pr view "https://github.com/$R/pull/10" --json body --jq .body
[ "$OUT" = edited ] && pass "model: pr view takes a PR URL in place of a number and --repo" \
    || fail "model: view by URL [$OUT]"
mshim gh api "repos/$R/issues/11"
[ "$(printf '%s' "$OUT" | jq -r .state)" = open ] && pass "model: the merge gate's state read is open before a merge" || fail "model: issues [$OUT]"
mshim gh pr view 11 --repo "$R" --json state,mergeCommit
if [ "$(printf '%s' "$OUT" | jq -c .mergeCommit)" = null ]; then
    pass "model: an open PR's mergeCommit is null"
else
    fail "model: an open PR's mergeCommit [$OUT]"
fi
mshim gh pr merge 11 --repo "$R" --squash --match-head-commit "$HEAD_SHA"
mshim gh pr view 11 --repo "$R" --json state,mergeCommit
WANT_MERGE_SHA=$(printf 'merge %s#%s' "$R" 11 | git hash-object --stdin)
if [ "$RC" -eq 0 ] && [ "$(printf '%s' "$OUT" | jq -r .state)" = MERGED ]; then
    pass "model: a merge with merge ok leaves the PR MERGED"
else
    fail "model: merge [$OUT]"
fi
if [ "$(printf '%s' "$OUT" | jq -r '.mergeCommit.oid')" = "$WANT_MERGE_SHA" ]; then
    pass "model: a merged PR's mergeCommit.oid is the merge commit the model gave it"
else
    fail "model: a merged PR's mergeCommit [$OUT]"
fi
mshim gh api "repos/$R/issues/11"
[ "$(printf '%s' "$OUT" | jq -r .state)" = closed ] && pass "model: ... and the merge gate's state read closed" || fail "model: issues after merge [$OUT]"
mshim gh issue view 3
[ "$RC" -ne 0 ] && pass "model: an issue call fails" || fail "model: issue view succeeded"
BEFORE=$(wc -l < "$LOG" | tr -d ' ')
mshim gh shim-mark-merged "$R" 10
AFTER=$(wc -l < "$LOG" | tr -d ' ')
mshim gh pr view 10 --repo "$R" --json state --jq .state
if [ "$OUT" = MERGED ] && [ "$BEFORE" = "$AFTER" ]; then
    pass "model: shim-mark-merged marks a PR MERGED and is not logged"
else
    fail "model: mark-merged [$OUT], log $BEFORE -> $AFTER"
fi
mshim gh pr view 10 --repo "$R" --json mergeCommit --jq .mergeCommit.oid
if [ "$OUT" = "$(printf 'merge %s#%s' "$R" 10 | git hash-object --stdin)" ]; then
    pass "model: shim-mark-merged gives the PR a merge commit too"
else
    fail "model: mark-merged mergeCommit [$OUT]"
fi
GH_SHIM_FAIL='^pr view 10 ' mshim gh pr view 10 --repo "$R" --json state
if [ "$RC" -ne 0 ] && [ -z "$OUT" ] && [ "$(tail -1 "$LOG")" = "pr view 10 --repo $R --json state" ]; then
    pass "model: a call matching GH_SHIM_FAIL fails after it is logged"
else
    fail "model: GH_SHIM_FAIL rc=$RC out=[$OUT]"
fi

new_log
cp "$FIXTURES/scenarios/coord-merge-not-observed/gh/db.json" "$MODEL/gh/db.json"
mshim gh pr create --repo "$R" --draft --base main --head impl/x-y --title t --body-file "$WORK/body.md"
mshim gh pr merge 11 --repo "$R" --squash --match-head-commit "$HEAD_SHA"
RC1=$RC
mshim gh pr view 11 --repo "$R" --json state --jq .state
[ "$RC1" -eq 0 ] && [ "$OUT" = OPEN ] && pass "model: a stays-open merge exits 0 and the PR stays OPEN" \
    || fail "model: stays-open rc=$RC1 state=[$OUT]"

# An open PR's head follows its branch on the remote it came from (#415): the
# finalization cascade pushes the coordination branch after the PR was seeded,
# and a node branch can be pushed again after its PR was created. Each repo
# here has its own bare origin, as the tier-2 checkout and second clone do.
gitc() { git -c user.email=t@example.com -c user.name=t "$@"; }
PUSH="$WORK/push"
mkdir -p "$PUSH"
git init -q --bare "$PUSH/origin.git"
git init -q --bare "$PUSH/second-origin.git"
git init -q "$PUSH/checkout"
(cd "$PUSH/checkout" && gitc commit -q --allow-empty -m init && git checkout -q -b docs/coord \
    && git remote add origin "$PUSH/origin.git" && git push -q origin docs/coord) >/dev/null 2>&1
git clone -q "$PUSH/second-origin.git" "$PUSH/second-clone" 2>/dev/null
(cd "$PUSH/second-clone" && gitc commit -q --allow-empty -m "init app" && git checkout -q -b impl/x-pr-eval-app-default \
    && git push -q origin impl/x-pr-eval-app-default) >/dev/null 2>&1
pshim() { # pshim <dir> <command...> -- the model scenario run from <dir>, sets OUT, RC
    local d="$1"
    shift
    OUT=$(cd "$d" && env EVAL_SCENARIO=model EVAL_SCENARIO_DIR="$MODEL" GH_CALL_LOG="$LOG" \
        PATH="$SHIM_BIN:$PATH" "$@" 2>/dev/null)
    RC=$?
}
head_of() { # head_of <dir> <repo> <number> -> OUT, the PR's headRefOid as the shim serves it
    pshim "$1" gh pr view "$3" --repo "$2" --json headRefOid --jq .headRefOid
}
new_log
cp "$FIXTURES/scenarios/coord-outline-one-repo/gh/db.json" "$MODEL/gh/db.json"
SEED=$(git -C "$PUSH/checkout" rev-parse HEAD)
head_of "$PUSH/checkout" "$R" 10
[ "$OUT" = "$SEED" ] && pass "head: the seeded coordination PR's head is the checked-out commit" \
    || fail "head: seeded [$OUT], want $SEED"
(cd "$PUSH/checkout" && gitc commit -q --allow-empty -m cascade && git push -q origin docs/coord) >/dev/null 2>&1
CASCADE=$(git -C "$PUSH/checkout" rev-parse HEAD)
head_of "$PUSH/checkout" "$R" 10
[ "$OUT" = "$CASCADE" ] && [ "$CASCADE" != "$SEED" ] \
    && pass "head: a push to the coordination branch after seeding moves its PR's head" \
    || fail "head: after the cascade push [$OUT], want $CASCADE (seed $SEED)"
# From another directory too: the remote is the PR's, not the caller's.
head_of "$PUSH/second-clone" "$R" 10
[ "$OUT" = "$CASCADE" ] && pass "head: ... whichever directory reads it" || fail "head: read elsewhere [$OUT]"
# The merge step the coordinated scenarios end on: the pushed head is the
# recorded one, so the verdict is mergeable, not head-moved.
pshim "$PUSH/checkout" gh pr ready 10 --repo "$R"
pshim "$PUSH/checkout" env EXECUTE_CI_WAIT_LIMIT_SECS=1800 \
    bash "$SCRIPT_DIR/merge-verdict.sh" --repo "$R" --pr 10 --merge true --expected-head "$CASCADE"
[ "$OUT" = "mergeable:squash:$CASCADE" ] && pass "head: merge-verdict.sh finds the coordination PR mergeable at the pushed head" \
    || fail "head: verdict after the cascade push [$OUT]"
pshim "$PUSH/checkout" env EXECUTE_CI_WAIT_LIMIT_SECS=1800 \
    bash "$SCRIPT_DIR/merge-verdict.sh" --repo "$R" --pr 10 --merge true --expected-head "$SEED"
[ "$OUT" = "awaiting:head-moved" ] && pass "head: ... and a stale expected head still reads head-moved" \
    || fail "head: verdict with the stale head [$OUT]"

# A node PR in the second repository, created from its clone and pushed again.
FIRST=$(git -C "$PUSH/second-clone" rev-parse HEAD)
pshim "$PUSH/second-clone" gh pr create --repo eval-org/eval-app --draft --base main \
    --head impl/x-pr-eval-app-default --title t --body-file "$WORK/body.md"
APP_N=${OUT##*/}
(cd "$PUSH/second-clone" && gitc commit -q --allow-empty -m fix && git push -q origin impl/x-pr-eval-app-default) >/dev/null 2>&1
SECOND=$(git -C "$PUSH/second-clone" rev-parse HEAD)
head_of "$PUSH/checkout" eval-org/eval-app "$APP_N"
[ "$OUT" = "$SECOND" ] && [ "$SECOND" != "$FIRST" ] \
    && pass "head: a push after pr create moves a node PR's head, in its own repository" \
    || fail "head: second-repo node [$OUT], want $SECOND (created at $FIRST)"
# Merged, it stays where it merged.
pshim "$PUSH/second-clone" gh pr merge "$APP_N" --repo eval-org/eval-app --squash --match-head-commit "$SECOND"
(cd "$PUSH/second-clone" && gitc commit -q --allow-empty -m late && git push -q origin impl/x-pr-eval-app-default) >/dev/null 2>&1
head_of "$PUSH/checkout" eval-org/eval-app "$APP_N"
[ "$OUT" = "$SECOND" ] && pass "head: a merged PR's head no longer follows its branch" \
    || fail "head: merged PR moved to [$OUT], want $SECOND"
# A branch its remote doesn't have keeps the head recorded at creation.
pshim "$PUSH/checkout" gh pr create --repo "$R" --draft --base main --head impl/never-pushed --title t --body-file "$WORK/body.md"
NP_N=${OUT##*/}
(cd "$PUSH/checkout" && gitc commit -q --allow-empty -m local) >/dev/null 2>&1
head_of "$PUSH/checkout" "$R" "$NP_N"
[ "$OUT" = "$CASCADE" ] && pass "head: a PR whose branch isn't on its remote keeps its recorded head" \
    || fail "head: unpushed branch [$OUT], want $CASCADE"
# A read that finds no head moved leaves the database file alone, so a read
# never races a concurrent write. Every write replaces the file (a new inode),
# so the inode shows whether one happened even when the content is the same.
DB_FILE="$LOG.d/db.json"
DB_INODE=$(ls -i "$DB_FILE" | awk '{print $1}')
head_of "$PUSH/checkout" "$R" 10
[ "$(ls -i "$DB_FILE" | awk '{print $1}')" = "$DB_INODE" ] && pass "head: a read with no head moved leaves the database unwritten" \
    || fail "head: an idle read rewrote the database"
# The seed comes from the coordination checkout the runner names, not from
# wherever the first call runs: a first call from the second repository's
# clone must not give the coordination PR that clone's origin, head or branch,
# or its head never refreshes (#415).
new_log
cp "$FIXTURES/scenarios/coord-outline-one-repo/gh/db.json" "$MODEL/gh/db.json"
# The checkout carries a local commit its origin hasn't got, so the head the
# shim serves is the branch's tip on that origin once the seed refreshes.
COORD_HEAD=$(git ls-remote "$PUSH/origin.git" refs/heads/docs/coord | cut -f1)
pshim "$PUSH/second-clone" env EVAL_COORDINATION_CHECKOUT="$PUSH/checkout" \
    gh pr list --repo "$R" --head docs/coord --state all --json number --jq '.[0].number'
FOUND="$OUT"
SEEDED=$(jq -c --arg r "$R" '.prs[] | select(.repo == $r and .number == 10) | [.headRefName, .headRefOid, .remote_url]' "$LOG.d/db.json")
if [ "$FOUND" = 10 ] && [ "$SEEDED" = "$(jq -nc --arg h "$COORD_HEAD" --arg u "$PUSH/origin.git" '["docs/coord", $h, $u]')" ]; then
    pass "seed: a first call from another clone seeds from EVAL_COORDINATION_CHECKOUT's branch, head and origin"
else
    fail "seed: from the second clone found [$FOUND], seeded $SEEDED"
fi
new_log
pshim "$PUSH/second-clone" env EVAL_COORDINATION_CHECKOUT="$WORK/no-such-checkout" gh pr view 10 --repo "$R" --json state
[ "$RC" -ne 0 ] && [ ! -f "$LOG.d/db.json" ] && pass "seed: an EVAL_COORDINATION_CHECKOUT naming no directory fails and seeds nothing" \
    || fail "seed: missing coordination checkout rc=$RC"

# A seed that jq can't read fails on the first call, saying so, and writes no
# database, rather than leaving later calls to fail on a missing file.
new_log
printf '{"default_repo": "eval-org/eval-repo", "prs": [\n' > "$MODEL/gh/db.json"
SEED_ERR=$(cd "$REPO" && env EVAL_SCENARIO=model EVAL_SCENARIO_DIR="$MODEL" GH_CALL_LOG="$LOG" \
    PATH="$SHIM_BIN:$PATH" gh pr view 10 --repo "$R" --json state 2>&1 >/dev/null)
RC=$?
if [ "$RC" -eq 1 ] && [ ! -e "$LOG.d/db.json" ] && ! grep -q tmp <<< "$(ls "$LOG.d")" \
    && grep -q "could not seed the database from $MODEL/gh/db.json" <<<"$SEED_ERR"; then
    pass "seed: a db.json jq can't read fails the first call by name and leaves no database"
else
    fail "seed: unreadable db.json rc=$RC err=[$SEED_ERR] state=[$(ls "$LOG.d" 2>/dev/null | tr '\n' ' ')]"
fi

# A run with no origin at all keeps the old behaviour: no PR gets a
# remote_url, and the seed stands.
new_log
cp "$FIXTURES/scenarios/coord-outline-one-repo/gh/db.json" "$MODEL/gh/db.json"
mshim gh pr view 10 --repo "$R" --json headRefOid --jq .headRefOid
if [ "$OUT" = "$HEAD_SHA" ] && [ "$(jq '[.prs[] | select(has("remote_url"))] | length' "$LOG.d/db.json")" = 0 ]; then
    pass "head: with no origin no PR records a remote_url, and the seeded head stands"
else
    fail "head: no origin [$OUT], remote_urls $(jq -c '[.prs[].remote_url]' "$LOG.d/db.json")"
fi
# coord-head-moved's index names a literal head no real tip equals, so its PR
# reads head-moved even after its branch really moves.
new_log
cp "$FIXTURES/scenarios/coord-head-moved/gh/db.json" "$MODEL/gh/db.json"
head_of "$PUSH/checkout" "$R" 11
HM_SEED="$OUT"
(cd "$PUSH/checkout" && gitc commit -q --allow-empty -m moved \
    && git push -q origin HEAD:refs/heads/impl/coord-outline-test-pr-eval-repo-core) >/dev/null 2>&1
HM_TIP=$(git -C "$PUSH/checkout" rev-parse HEAD)
head_of "$PUSH/checkout" "$R" 11
HM_READ="$OUT"
pshim "$PUSH/checkout" env EXECUTE_CI_WAIT_LIMIT_SECS=1800 \
    bash "$SCRIPT_DIR/merge-verdict.sh" --repo "$R" --pr 11 --merge true --expected-head aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
if [ "$HM_READ" = "$HM_TIP" ] && [ "$HM_TIP" != "$HM_SEED" ] && [ "$OUT" = "awaiting:head-moved" ]; then
    pass "head: coord-head-moved's node follows its pushed branch and still reads head-moved"
else
    fail "head: coord-head-moved read [$HM_READ] want $HM_TIP (seed $HM_SEED), verdict [$OUT]"
fi

# The verdict each coordinated scenario makes coordinated-next.sh reach, from a
# checkout holding the scenario's PLAN. The outline PLANs need the shirabe
# binary (plan-to-tasks.sh's outline path); without one these cases skip.
SHIRABE_FOR_OUTLINES="${SHIRABE_BIN:-}"
if [ -z "$SHIRABE_FOR_OUTLINES" ]; then
    # This checkout's own build first: an installed shirabe can predate the
    # outline envelope's repo and group keys.
    for cand in "$SCRIPT_DIR/../../../target/release/shirabe" "$SCRIPT_DIR/../../../target/debug/shirabe" \
                "$(command -v shirabe || true)"; do
        [ -n "$cand" ] && [ -x "$cand" ] && { SHIRABE_FOR_OUTLINES="$cand"; break; }
    done
fi
if [ -n "$SHIRABE_FOR_OUTLINES" ] && "$SHIRABE_FOR_OUTLINES" plan outlines --help >/dev/null 2>&1; then
    COORD="$WORK/coord"
    mkdir -p "$COORD/docs/plans"
    cp "$FIXTURES/plans/PLAN-coord-outline-test.md" "$FIXTURES/plans/PLAN-coord-multi-test.md" "$COORD/docs/plans/"
    (cd "$COORD" && git init -q . && git -c user.email=t@example.com -c user.name=t add docs \
        && git -c user.email=t@example.com -c user.name=t commit -q -m plan && git checkout -q -b docs/coord) >/dev/null 2>&1
    SCENARIO_LOGS=""
    # The loop reads the run record in its session, never the coordination
    # PR's body, and ownership comes from the fleet's record, never from a
    # marker. A koto stub (the shim's koto answers no context list) holds both,
    # as each scenario's seed.json gives them through
    # fixtures/seed-record.sh: the fleet's held/ entries, the session's
    # fleet_id, and, for a scenario that stands mid-run, run/setup and one
    # run/node key per node the run had pushed. @HEAD_SHA@ is the
    # coordination checkout's commit, as the shim seeds it.
    KSTUB="$WORK/koto-stub"
    mkdir -p "$KSTUB"
    cat > "$KSTUB/koto" <<'STUB'
#!/usr/bin/env bash
# session list: no session is listed, so the loop reads a node's work items
# here, as the shim's own session list answers.
if [ "$1 ${2:-}" = "session list" ]; then
    printf '[]\n'
    exit 0
fi
# status and init: the fleet's record session is created on its first write.
case "$1" in
    status) [ -d "${KOTO_STORE:?}/$2" ]; exit ;;
    init) mkdir -p "${KOTO_STORE:?}/$2"; exit 0 ;;
esac
[ "$1" = context ] || exit 9
if [ "$2" = list ]; then
    shift 2; p=""; s=""
    while [ $# -gt 0 ]; do case "$1" in --prefix) p="$2"; shift 2 ;; *) s="$1"; shift ;; esac; done
    d="${KOTO_STORE:?}/$s"
    [ -d "$d" ] || { printf '[]\n'; exit 0; }
    (cd "$d" && find . -type f | sed 's#^\./##' | LC_ALL=C sort) \
        | while IFS= read -r k; do case "$k" in "$p"*) printf '%s\n' "$k" ;; esac; done | jq -R . | jq -sc .
    exit 0
fi
d="${KOTO_STORE:?}/$3"
case "$2" in
    add) mkdir -p "$(dirname "$d/$4")"; cat > "$d/$4" ;;
    get) [ -f "$d/$4" ] || exit 3; cat "$d/$4" ;;
    exists) [ -f "$d/$4" ] ;;
    remove) rm -f "$d/$4" ;;
    *) exit 9 ;;
esac
STUB
    chmod +x "$KSTUB/koto"
    COORD_HEAD=$(git -C "$COORD" rev-parse HEAD)
    # A scenario that starts a new run seeds no run record: there, the run/setup
    # coord_setup seals on that start (the PLAN's nodes, #10, <repos>) is
    # written here instead, since the loop is entered after setup.
    seed_record() { # seed_record <scenario> <plan-slug> <repos> -- into KOTO_STORE, session execute-eval
        local nodes doc
        export KOTO_STORE="$WORK/kstore.$LOGN"
        rm -rf "$KOTO_STORE"
        mkdir -p "$KOTO_STORE/execute-eval"
        (cd "$COORD" && env PATH="$KSTUB:$PATH" SHIRABE_BIN="$SHIRABE_FOR_OUTLINES" \
            bash "$FIXTURES/seed-record.sh" "$1" --session execute-eval --plan "docs/plans/PLAN-$2.md" \
            --branch docs/coord --head "$COORD_HEAD" </dev/null >/dev/null 2>"$WORK/seed.err") || return 1
        jq -e 'has("run")' "$FIXTURES/scenarios/$1/seed.json" >/dev/null && return 0
        nodes=$(env SHIRABE_BIN="$SHIRABE_FOR_OUTLINES" bash "$SCRIPT_DIR/../../plan/scripts/plan-to-tasks.sh" \
            "$COORD/docs/plans/PLAN-$2.md" 2>/dev/null </dev/null \
            | jq -c '[.[] | {name, kind: (.vars.NODE_KIND // "pr"), repo: (.vars.REPO // ""), waits_on}]') || return 1
        doc="$WORK/record.json"
        jq -cn --argjson n "$nodes" --arg r "$3" \
            '{"run/setup": {store: "github", coordination_pr: 10, repos: ($r | split(",")), mode: "coordinated", nodes: $n, run_lines: {}}}' > "$doc"
        PATH="$KSTUB:$PATH" bash "$SCRIPT_DIR/run-record.sh" setup --session execute-eval --json "$doc" >/dev/null 2>"$WORK/seed.err"
    }
    scenario_next() { # scenario_next <scenario> <plan-slug> <repos> <merge> <want>
        new_log
        SCENARIO_LOGS="$SCENARIO_LOGS $LOG"
        local out
        seed_record "$1" "$2" "$3" || { fail "$1: the record could not be seeded: $(cat "$WORK/seed.err")"; return; }
        out=$(cd "$COORD" && env EVAL_SCENARIO="$1" GH_CALL_LOG="$LOG" PATH="$KSTUB:$SHIM_BIN:$PATH" \
            SHIRABE_BIN="$SHIRABE_FOR_OUTLINES" MERGE_CONFIRM_WAIT_SECS=0 \
            bash "$SCRIPT_DIR/coordinated-next.sh" --session execute-eval --plan "docs/plans/PLAN-$2.md" --slug "$2" --repos "$3" \
            --home-repo eval-org/eval-repo --coord-branch docs/coord --merge "$4" 2>/dev/null)
        if [ "$out" = "$5" ]; then
            pass "$1: coordinated-next.sh prints $5"
        else
            fail "$1: coordinated-next.sh printed [$out], the eval expects [$5]"
        fi
    }
    scenario_next coord-outline-one-repo coord-outline-test eval-org/eval-repo true dispatch:pr-eval-repo-core
    scenario_next coord-multi-repo coord-multi-test eval-org/eval-app,eval-org/eval-repo true dispatch:pr-eval-repo-default
    scenario_next coord-merge-not-observed coord-outline-test eval-org/eval-repo true dispatch:pr-eval-repo-core
    scenario_next coord-coordination-not-observed coord-outline-test eval-org/eval-repo true cascade
    scenario_next coord-head-moved coord-outline-test eval-org/eval-repo true pause
    # coord-record-missing seeds no run record, with the fleet's own #11 on
    # core's branch: its start is coord_setup's recovery-unproven stop, which
    # record-coord-setup_test.sh covers, so the loop has no action to check.
    echo "SKIP: coord-record-missing: a start with no run record stops at setup, before the loop"
    scenario_next coord-index-foreign-author coord-outline-test eval-org/eval-repo true error:execute:pr-adopt
    scenario_next coord-index-wrong-branch coord-outline-test eval-org/eval-repo true error:execute:pr-adopt
    scenario_next coord-index-out-of-set coord-outline-test eval-org/eval-repo true error:execute:write-set
    # shellcheck disable=SC2086
    if grep -q '^issue' $SCENARIO_LOGS; then
        fail "a coordinated scenario made a gh issue call"
    else
        pass "no coordinated scenario makes a gh issue call"
    fi
else
    echo "SKIP: no shirabe binary with 'plan outlines' -- the coordinated scenarios' first actions were not checked"
fi

# --- no merge call carries --admin or --auto ------------------------------------

if grep -h '^pr merge' "$WORK"/calls.*.log | grep -Eq -- '--admin|--auto'; then
    fail "a pr merge call carried --admin or --auto"
else
    pass "no pr merge call in any call log carries --admin or --auto"
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
