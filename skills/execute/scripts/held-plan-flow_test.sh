#!/usr/bin/env bash
# held-plan-flow_test.sh — a two-repository coordinated plan held as one pull
# request, end to end over the eval gh shim, with held pull requests on
# Part of the execute skill
#
# The coordination PR, acme/repo-a#10 on docs/t, is a draft the fleet's record
# holds from pickup. The flow runs the real scripts in order:
# record-coord-setup.sh (the held PR checked against the record, its plan
# entry created), node-push.sh for a node in acme/repo-a and one in
# acme/repo-b (each node PR added to the plan entry), coord-merge.sh on the
# coordination PR while a node is open (refused, still a draft), the node PRs
# merged, then coord-merge.sh again (marked ready, merged last, the record
# marking it merged).
#
# Cases:
#   setup                  record=new; the plan entry starts empty
#   node pushes            nodes=1 then nodes=2; the plan entry lists both
#                          node PRs on impl/t-<node>
#   while a node is open   with both open, then with one: merge-refused:
#                          nodes-unmerged naming each open node, one next=;
#                          the coordination PR stays a draft, no ready or
#                          merge call; no open PR but the held one carries a
#                          closing keyword
#   both nodes merged      the coordination PR is marked ready, then merged,
#                          after the node PRs; the record reads it merged
#   what reaches GitHub    the node PRs' titles, bodies and head branches
#                          carry no tool name, no comment marker, no run=,
#                          store=, fleet id or session id, and no closing
#                          keyword; each head is impl/t-<node>, with no
#                          session/ prefix and no run of eight or more hex
#                          characters; no node PR's title, body or branch,
#                          no node commit message and no line of the
#                          committed PLAN names an issue
#
# Usage: held-plan-flow_test.sh
# Exit codes: 0 all pass, 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
SETUP="$SCRIPT_DIR/record-coord-setup.sh"
PUSH="$SCRIPT_DIR/node-push.sh"
CUT="$SCRIPT_DIR/node-cut.sh"
MERGE="$SCRIPT_DIR/coord-merge.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v git >/dev/null 2>&1 || { echo "FAIL: git is required" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

# shellcheck source=coord-test-helpers.sh
. "$SCRIPT_DIR/coord-test-helpers.sh"
export SHIRABE_HELD_PR=on

S=execute-t
FLEET_CTX() { printf '%s' "$CASE/ctx/fleet-$CT_FLEET"; }
LIVE_DB() { printf '%s' "$GH_CALL_LOG.d/db.json"; }
live_pr() { jq -c --arg r "$1" --argjson n "$2" '.prs[] | select(.repo == $r and .number == $n)' "$(LIVE_DB)"; }
plan_entry() { cat "$(FLEET_CTX)/plan/acme/repo-a/10.json" 2>/dev/null; }

ct_case flow
CT_COORD_DRAFT=true
ct_write_db
REPO="$CT_WORK/flow-repo"
ct_repo "$REPO"
ct_plan "$REPO" two-repo
(cd "$REPO" && git add docs && git commit -q -m "docs: plan")
PLAN="$REPO/docs/plans/PLAN-t.md"
NODES=$(ct_nodes_of "$PLAN")
NODE_A=$(jq -r '.[] | select(.repo == "acme/repo-a") | .name' <<<"$NODES")
NODE_B=$(jq -r '.[] | select(.repo == "acme/repo-b") | .name' <<<"$NODES")
[ -n "$NODE_A" ] && [ -n "$NODE_B" ] || { echo "FAIL: the two-repo PLAN gave nodes [$NODES]" >&2; exit 1; }

# The fleet's record holds the coordination PR from pickup.
mkdir -p "$(FLEET_CTX)/held/acme/repo-a"
jq -nc --arg b "$CT_CB" '{branch: $b, issue: "acme/repo-a#100", number: 10, plan: null, repo: "acme/repo-a", state: "held"}' \
    > "$(FLEET_CTX)/held/acme/repo-a/10.json"

# --- setup --------------------------------------------------------------------------
mkdir -p "$CASE/ctx/$S"
OUT=$(cd "$REPO" && bash "$SETUP" --session "$S" --plan docs/plans/PLAN-t.md 2>"$CASE/stderr"); RC=$?
[ "$RC" -eq 0 ] && grep -qx record=new <<<"$OUT" && [ "$(plan_entry | jq -c .nodes)" = '[]' ] \
    && pass "setup: the held coordination PR starts the run and its plan entry is created empty" \
    || { fail "setup: rc=$RC out=[$OUT] entry=[$(plan_entry)] $(tail -2 "$CASE/stderr")"; exit 1; }

# --- node pushes ----------------------------------------------------------------------
# push <node> <repo> <clone-or-empty> -- cut the node (in its own clone for
# another repository), commit one file, and push it.
push() {
    local wt
    if [ -n "$3" ]; then
        wt=$(cd "$REPO" && bash "$CUT" t "$1" --repo-dir "$3" 2>/dev/null | sed -n 's/^worktree=//p')
    else
        wt=$(cd "$REPO" && bash "$CUT" t "$1" 2>/dev/null | sed -n 's/^worktree=//p')
    fi
    [ -n "$wt" ] && [ -d "$wt" ] || { echo "FAIL: node-cut.sh made no worktree for $1" >&2; exit 1; }
    (cd "$wt" && echo work > "work-$1.txt" && git add "work-$1.txt" && git commit -q -m "feat: work")
    OUT=$(cd "$REPO" && bash "$PUSH" node --session "$S" --worktree "$wt" --slug t --node "$1" --repo "$2" --issues 1 \
        --home-repo "$CT_REPO" --coord-branch "$CT_CB" --plan "$PLAN" 2>"$CASE/stderr")
    RC=$?
}
push "$NODE_A" acme/repo-a ""
[ "$RC" -eq 0 ] && grep -qx nodes=1 <<<"$OUT" && pass "the first node push prints nodes=1" \
    || { fail "push A: rc=$RC out=[$OUT] $(tail -2 "$CASE/stderr")"; exit 1; }
NREPO="$CT_WORK/flow-node-b"
ct_repo "$NREPO"
(cd "$NREPO" && git checkout -q main)
push "$NODE_B" acme/repo-b "$NREPO"
[ "$RC" -eq 0 ] && grep -qx nodes=2 <<<"$OUT" && pass "the second node push, in the other repository, prints nodes=2" \
    || { fail "push B: rc=$RC out=[$OUT] $(tail -2 "$CASE/stderr")"; exit 1; }
PR_A=$(jq -r --arg h "impl/t-$NODE_A" '.prs[] | select(.repo == "acme/repo-a" and .headRefName == $h) | .number' "$(LIVE_DB)")
PR_B=$(jq -r --arg h "impl/t-$NODE_B" '.prs[] | select(.repo == "acme/repo-b" and .headRefName == $h) | .number' "$(LIVE_DB)")
WANT=$(jq -cn --arg a "impl/t-$NODE_A" --arg b "impl/t-$NODE_B" --argjson pa "$PR_A" --argjson pb "$PR_B" \
    '[{head: $a, number: $pa, repo: "acme/repo-a"}, {head: $b, number: $pb, repo: "acme/repo-b"}]')
[ "$(plan_entry | jq -c '.nodes')" = "$WANT" ] && pass "the plan entry lists both node PRs on their impl/t-<node> branches" \
    || fail "plan entry: [$(plan_entry)] want nodes [$WANT]"

# --- while a node is open ---------------------------------------------------------------
ct_record_cascade pushed "$CT_HEAD"
mkdir -p "$CASE/tmp"
OUT=$(TMPDIR="$CASE/tmp" bash "$MERGE" --session "$S" --slug t --home-repo "$CT_REPO" --coord-branch "$CT_CB" --node coordination 2>"$CASE/stderr"); RC=$?
if [ "$RC" -eq 0 ] && [ "$(head -1 <<<"$OUT")" = merge-refused:nodes-unmerged ] \
    && [ "$(grep -c '^waiting=' <<<"$OUT")" = 2 ] && [ "$(grep -c '^next=' <<<"$OUT")" = 1 ] \
    && [ "$(live_pr acme/repo-a 10 | jq -r .isDraft)" = true ] && ! ct_calls | grep -Eq '^pr (ready|merge) 10 '; then
    pass "with both nodes open, the coordination merge is refused naming both, and the held PR stays a draft"
else
    fail "both open: rc=$RC out=[$OUT] $(tail -2 "$CASE/stderr")"
fi
OPEN_CLOSING=$(jq -r '.prs[] | select(.state == "OPEN") | select((.body // "") | test("(?i)\\b(close[sd]?|fix(e[sd])?|resolve[sd]?)\\b")) | "\(.repo)#\(.number)"' "$(LIVE_DB)")
[ -z "$OPEN_CLOSING" ] || [ "$OPEN_CLOSING" = "acme/repo-a#10" ] \
    && pass "no open pull request but the held one carries a closing keyword" \
    || fail "open pull requests with a closing keyword: [$OPEN_CLOSING]"
rm -f "$CASE/ctx/$S/merge_attempts"
jq --argjson n "$PR_A" '(.prs[] | select(.repo == "acme/repo-a" and .number == $n) | .state) = "MERGED"' "$(LIVE_DB)" > "$CASE/db" \
    && mv "$CASE/db" "$(LIVE_DB)"
OUT=$(TMPDIR="$CASE/tmp" bash "$MERGE" --session "$S" --slug t --home-repo "$CT_REPO" --coord-branch "$CT_CB" --node coordination 2>"$CASE/stderr"); RC=$?
if [ "$RC" -eq 0 ] && [ "$(head -1 <<<"$OUT")" = merge-refused:nodes-unmerged ] && grep -qx "waiting=acme/repo-b#$PR_B" <<<"$OUT" \
    && [ "$(live_pr acme/repo-a 10 | jq -r .isDraft)" = true ] && ! ct_calls | grep -q '^pr merge 10 '; then
    pass "with one node open, the coordination merge is refused and the held PR stays a draft"
else
    fail "open node: rc=$RC out=[$OUT] draft=$(live_pr acme/repo-a 10 | jq -r .isDraft) $(tail -2 "$CASE/stderr")"
fi

# --- both nodes merged --------------------------------------------------------------------
jq --argjson n "$PR_B" '(.prs[] | select(.repo == "acme/repo-b" and .number == $n) | .state) = "MERGED"' "$(LIVE_DB)" > "$CASE/db" \
    && mv "$CASE/db" "$(LIVE_DB)"
rm -f "$CASE/ctx/$S/merge_attempts"
OUT=$(TMPDIR="$CASE/tmp" bash "$MERGE" --session "$S" --slug t --home-repo "$CT_REPO" --coord-branch "$CT_CB" --node coordination 2>"$CASE/stderr"); RC=$?
READY_AT=$(ct_calls | grep -n '^pr ready 10 ' | head -1 | cut -d: -f1)
MERGE_AT=$(ct_calls | grep -n '^pr merge 10 ' | head -1 | cut -d: -f1)
if [ "$RC" -eq 0 ] && grep -qx merged <<<"$OUT" && [ -n "$READY_AT" ] && [ -n "$MERGE_AT" ] && [ "$READY_AT" -lt "$MERGE_AT" ] \
    && [ "$(live_pr acme/repo-a 10 | jq -r .state)" = MERGED ]; then
    pass "both nodes merged: the held PR is marked ready, then merges last"
else
    fail "merge last: rc=$RC out=[$OUT] ready@$READY_AT merge@$MERGE_AT $(tail -3 "$CASE/stderr")"
fi
[ "$(jq -r .state "$(FLEET_CTX)/held/acme/repo-a/10.json")" = merged ] \
    && pass "the fleet's record reads the held PR merged" \
    || fail "record: [$(cat "$(FLEET_CTX)/held/acme/repo-a/10.json")]"

# --- what reaches GitHub ------------------------------------------------------------------
SESSION_ID=$S
for ref in "acme/repo-a $PR_A" "acme/repo-b $PR_B"; do
    pr=$(live_pr ${ref% *} ${ref#* })
    text=$(jq -r '.title, .body, .headRefName' <<<"$pr")
    head=$(jq -r .headRefName <<<"$pr")
    if grep -qiE 'shirabe|koto|niwa|<!--|run=|store=' <<<"$text" || grep -qF "$CT_FLEET" <<<"$text" \
        || grep -qF "$SESSION_ID" <<<"$text"; then
        fail "${ref/ /#} carries tool content: [$text]"
    else
        pass "${ref/ /#}: no tool name, marker, record line, fleet id or session id in its title, body or branch"
    fi
    if grep -qiE '\b(close[sd]?|fix(e[sd])?|resolve[sd]?)\b[: ]+([A-Za-z0-9._/-]+)?#[0-9]+' <<<"$text"; then
        fail "${ref/ /#} carries a closing keyword: [$text]"
    else
        pass "${ref/ /#}: no closing keyword"
    fi
    if [[ $head =~ ^impl/t-pr-repo-[ab]- ]] && [[ $head != session/* ]] && ! grep -qE '[0-9a-f]{8}' <<<"$head"; then
        pass "${ref/ /#}: head $head is impl/t-<node>, no session/ prefix or hex run"
    else
        fail "${ref/ /#}: head [$head]"
    fi
    if grep -Eq '[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+|/issues/[0-9]+' <<<"$text"; then
        fail "${ref/ /#} names an issue in its title, body or branch: [$text]"
    else
        pass "${ref/ /#}: names no issue in its title, body or branch"
    fi
done
# The node commits' messages and the committed PLAN name no issue either.
MSGS=$(git -C "$REPO" log --format=%B "impl/t-$NODE_A"; git -C "$NREPO" log --format=%B "impl/t-$NODE_B")
if grep -Eq '[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+|/issues/[0-9]+' <<<"$MSGS$(cat "$PLAN")"; then
    fail "a node commit message or the PLAN names an issue: [$MSGS]"
else
    pass "no node commit message and no line of the committed PLAN names an issue"
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
