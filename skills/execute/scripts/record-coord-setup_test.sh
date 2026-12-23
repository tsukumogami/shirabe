#!/usr/bin/env bash
# record-coord-setup_test.sh — coord_setup's record: the write set, the home
# repository, the coordination branch, the PLAN's absolute path, and the run
# record it seals
# Part of the execute skill
#
# Each case runs record-coord-setup.sh in a real coordination checkout (a
# local bare origin, so the owner/repo comes from the eval gh shim's
# `gh repo view`) with the koto stub (see coord-test-helpers.sh). Every case's
# GitHub model holds the coordination PR, #10 on the coordination branch.
#
# Each case starts from a fresh session.
#
# Cases:
#   one repository, two groups     repos=acme/repo-a (one entry), home_repo,
#                                  coord_branch, plan_abs; repos written last
#   a new run                      run/setup sealed: the node list in PLAN
#                                  order, store github, coordination_pr 10,
#                                  repos, mode, empty run lines (the body's
#                                  old record lines are not read); no run_id
#   nothing started                record=new on both stores, no stop
#   session-absent                 on session, an owned PR on a PLAN node's
#                                  branch stops naming the import, with no
#                                  GitHub write; an old-shape body's run=,
#                                  store=session and index lines start no
#                                  run and name no store
#   a started run, no record       a PR on a node branch with no record stops
#                                  recovery-unproven with a next= line, naming
#                                  the nodes, nothing written, --adopt-run or
#                                  not; --adopt-run on a new run stops
#                                  adopt-run-refused; the PLAN gone with no
#                                  record is the usage error; a held record
#                                  with the PLAN (and its directory) gone
#                                  passes, repos from run/setup
#   --store session                sealed as session; a later --store github
#                                  stops store-mismatch with the store's
#                                  bytes unchanged; a later invocation with no
#                                  --store reads the sealed value
#   the ownership lookup           no coordination PR: coordination-pr-missing;
#                                  two: coordination-pr-ambiguous; nothing
#                                  written either way; one already MERGED is
#                                  accepted (and on a later invocation); one
#                                  closed unmerged, handed, stops
#                                  coordination-pr-closed (the lookup alone
#                                  drops it: coordination-pr-missing)
#   --coordination-pr              #10 recorded; a PR by another author, on
#                                  another branch, or other than the
#                                  lookup's: coordination-pr-mismatch, nothing
#                                  written; one with a plain body is recorded
#   a later invocation             no ownership lookup (no pr list, no api
#                                  user); the recorded PR closed unmerged:
#                                  coordination-pr-closed; a --coordination-pr
#                                  other than the recorded one: mismatch
#   empty optional values          the same as leaving the flags out
#   held pull requests on          the held coordination PR starts a new run
#                                  and its plan entry is created empty, then
#                                  kept; released, the lookup misses it; an
#                                  entry naming another plan, a handed PR
#                                  other than the held one, or a recorded PR
#                                  the record no longer holds stops
#                                  coordination-pr-mismatch after a next=
#                                  line naming the held PR; off, the record
#                                  is untouched; a started run with no record
#                                  is rebuilt from the plan entry (source
#                                  record) when it lists every owned node PR,
#                                  else recovery-unproven
#   two repositories               repos sorted and comma-joined
#   isolated in one worktree       a linked worktree of repo-a with a node in
#                                  repo-b stops worktree-isolated before any
#                                  PR read, its message naming both and what
#                                  to do; a single-repo PLAN there records
#   home_repo outside repos        recorded: a coordination PR whose
#                                  repository holds no node (repos names only
#                                  the node repositories, home_repo the
#                                  checkout's), and a re-run is a no-op
#   an invalid home_repo           exit 66, nothing written
#   a detached HEAD                exit 65
#   the default branch             exit 67
#   a re-run with the same values  a no-op
#   a different recorded value     exit 68, the record unchanged
#   --reroot-plan                  a moved checkout of home_repo on
#                                  coord_branch, the recorded PLAN gone:
#                                  plan_abs re-rooted, both paths on stderr,
#                                  a second call and a later setup keep it;
#                                  the recorded PLAN still there, another
#                                  branch, another repository, or no PLAN
#                                  here: kept, nothing written; another flag
#                                  beside it exits 64
#   --reroot-plan, old checkout    the session rebound to a clone at the same
#   kept                           commit, the old PLAN still there and the
#                                  same file: plan_abs re-rooted, both paths on
#                                  stderr; not rebound here, a failed session
#                                  listing, another commit, or an edited old
#                                  PLAN: kept, nothing written
#   usage                          exit 64
#
# Usage: record-coord-setup_test.sh
# Exit codes: 0 all pass, 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
SETUP="$SCRIPT_DIR/record-coord-setup.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "FAIL: git is required" >&2; exit 1; }

# shellcheck source=coord-test-helpers.sh
. "$SCRIPT_DIR/coord-test-helpers.sh"
# Held pull requests read as off unless a case turns them on.
export SHIRABE_HELD_PR=off

S=execute-t
URL10="https://github.com/acme/repo-a/pull/10"
SEEDED_ID=00112233445566778899aabbccddeeff
val() { cat "$CASE/ctx/$S/$1" 2>/dev/null; }
setup_val() { val run/setup | jq -c "$1"; }
db_edit() { jq "$1" "$CASE/scenario/gh/db.json" > "$CASE/db" && mv "$CASE/db" "$CASE/scenario/gh/db.json"; }
store_sum() {
    (cd "$CASE/ctx" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do
        printf '%s\n' "$f"; cat "$f"; printf '\n'
    done) | cksum
}
written() { ls "$CASE/ctx/$S" 2>/dev/null | grep -vxE 'run_id|fleet_id'; }

setup_case() { # setup_case <name> [two-repo|three] -- a checkout on the coordination branch
    ct_case "$1"
    ct_write_db
    REPO="$CT_WORK/$1-repo"
    ct_repo "$REPO"
    ct_plan "$REPO" "${2:-}"
    mkdir -p "$CASE/ctx/$S"
}
seed_id() { printf '%s' "${1:-$SEEDED_ID}" > "$CASE/ctx/$S/run_id"; }
# no_remote_write <label> -- the case's gh log holds no body edit, comment or
# merge.
no_remote_write() {
    if grep -Eq '^pr (edit|comment|merge) ' "$GH_CALL_LOG" 2>/dev/null; then
        fail "$1: a remote write was made: $(grep -E '^pr (edit|comment|merge) ' "$GH_CALL_LOG" | head -1)"
    else
        pass "$1: no body edit, comment or merge"
    fi
}
run_setup() { # run_setup [flags...]
    OUT=$(cd "$REPO" && bash "$SETUP" --session "$S" --plan docs/plans/PLAN-t.md "$@" 2>"$CASE/stderr")
    RC=$?
}
# stopped <label> <code> -- exit 71, stop=<code>, nothing written.
stopped() {
    if [ "$RC" -eq 71 ] && [ "$OUT" = "stop=$2" ] && [ -z "$(written)" ]; then
        pass "$1: stop=$2, nothing written"
    else
        fail "$1: rc=$RC out=[$OUT] written=[$(written | tr '\n' ' ')] stderr=[$(tail -1 "$CASE/stderr")]"
    fi
}

setup_case one-repo
run_setup
PLAN_ABS="$(cd "$REPO/docs/plans" && pwd -P)/PLAN-t.md"
if [ "$RC" -eq 0 ] && [ "$(val repos)" = acme/repo-a ] && [ "$(val home_repo)" = acme/repo-a ] \
    && [ "$(val coord_branch)" = "$CT_CB" ] && [ "$(val plan_abs)" = "$PLAN_ABS" ]; then
    pass "one repository, two groups: repos, home_repo, coord_branch, plan_abs recorded"
else
    fail "one-repo: rc=$RC repos=[$(val repos)] home=[$(val home_repo)] cb=[$(val coord_branch)] abs=[$(val plan_abs)]"
    tail -3 "$CASE/stderr"
fi
LAST=$(grep '^context add' "$CASE/koto-calls.log" | tail -1)
[ "$LAST" = "context add $S repos" ] && pass "repos is written last" || fail "last write [$LAST]"
grep -qx "record=new" <<<"$OUT" && grep -qx "coordination_pr=$URL10" <<<"$OUT" \
    && grep -qx "store=github" <<<"$OUT" \
    && pass "a new run reports record=new, store=github and the coordination PR" || fail "one-repo output: [$OUT]"

run_setup
[ "$RC" -eq 0 ] && grep -qx "record=existing" <<<"$OUT" \
    && pass "a re-run with the same values is a no-op" || fail "re-run: rc=$RC out=[$OUT]"

printf '%s' "acme/repo-a,acme/repo-z" > "$CASE/ctx/$S/repos"
run_setup
if [ "$RC" -eq 68 ] && [ "$(val repos)" = "acme/repo-a,acme/repo-z" ]; then
    pass "a different recorded write set refuses (68) and stays as it was"
else
    fail "changed record: rc=$RC repos=[$(val repos)]"
fi

# --- the seal ------------------------------------------------------------------------

setup_case seal
db_edit '(.prs[] | select(.number == 10) | .body) |= ("topic=t\nintent=deliver\nowner=x\ntopic=other\n\n" + . + "\nexit=late\n")'
run_setup
WANT_NODES=$(ct_nodes_of "$REPO/docs/plans/PLAN-t.md")
if [ "$RC" -eq 0 ] && [ "$(setup_val .nodes)" = "$(printf '%s' "$WANT_NODES" | jq -cS .)" ] \
    && [ "$(setup_val '.nodes | map(.name)')" = '["pr-repo-a-core","pr-repo-a-cli"]' ]; then
    pass "a new run seals the PLAN's node list in plan-to-tasks order"
else
    fail "seal nodes: rc=$RC nodes=[$(setup_val .nodes)] stderr=[$(tail -1 "$CASE/stderr")]"
fi
[ "$(setup_val '[.store, .coordination_pr, .repos, .mode]')" = '["github",10,["acme/repo-a"],"coordinated"]' ] \
    && pass "the seal holds store github, coordination_pr 10, repos, mode coordinated" \
    || fail "seal fields: [$(setup_val '[.store, .coordination_pr, .repos, .mode]')]"
[ "$(setup_val .run_lines)" = '{}' ] \
    && pass "the body's old record lines are not read: the run lines are sealed empty" \
    || fail "run lines: [$(setup_val .run_lines)]"
[ ! -f "$CASE/ctx/$S/run_id" ] && pass "a new run's setup mints no run_id" || fail "run_id: [$(val run_id)]"
ORDER=$(grep '^context add' "$CASE/koto-calls.log" | awk '{print $4}' | tr '\n' ' ')
case "$ORDER" in
    "run/setup plan_abs coord_branch home_repo repos ") pass "run/setup, then the fixed keys, repos last" ;;
    *) fail "the write order was [$ORDER]" ;;
esac
no_remote_write "a new run over an old-shape body"

setup_case seal-fails
export KOTO_FAIL_ADD=run/setup; run_setup
[ "$RC" -eq 70 ] && pass "a seal that fails exits 70" || fail "failed seal: rc=$RC"
unset KOTO_FAIL_ADD
run_setup
[ "$RC" -eq 0 ] && grep -qx record=new <<<"$OUT" && pass "the next start after a failed seal is a new run again" \
    || fail "after a failed seal: rc=$RC out=[$OUT]"

setup_case store
run_setup --store session
[ "$RC" -eq 0 ] && [ "$(setup_val .store)" = '"session"' ] && grep -qx store=session <<<"$OUT" \
    && pass "--store session is sealed as session" || fail "store session: rc=$RC store=[$(setup_val .store)]"
SUM0=$(store_sum)
run_setup --store github
if [ "$RC" -eq 71 ] && [ "$OUT" = "stop=store-mismatch" ] && [ "$(store_sum)" = "$SUM0" ]; then
    pass "a later --store github over a sealed session stops store-mismatch, no key changed"
else
    fail "store-mismatch: rc=$RC out=[$OUT]"
fi
run_setup
[ "$RC" -eq 0 ] && grep -qx store=session <<<"$OUT" \
    && pass "a later invocation with no --store reads the sealed value" || fail "no --store later: rc=$RC out=[$OUT]"
run_setup --store ""
[ "$RC" -eq 0 ] && pass "an empty --store (the template's unset variable) is no --store" || fail "empty --store: rc=$RC"

setup_case store-default
run_setup --store ""
SUM0=$(store_sum)
run_setup --store session
[ "$RC" -eq 71 ] && [ "$OUT" = "stop=store-mismatch" ] && [ "$(store_sum)" = "$SUM0" ] \
    && pass "a run sealed github refuses a later --store session" || fail "github then session: rc=$RC out=[$OUT]"

# --- the ownership lookup ------------------------------------------------------------

setup_case missing
db_edit '(.prs[] | select(.number == 10) | .headRefName) = "docs/elsewhere"'
run_setup
stopped "no coordination PR on the branch" coordination-pr-missing

# held=on, and the coordination PR is the login's but in no fleet's record:
# the fleet can't tell it is its own. coordination-pr-missing, held-own.sh's
# next= line relayed on stderr, nothing written.
setup_case cant-tell
SHIRABE_HELD_PR=on run_setup
stopped "held=on, a coordination PR the fleet can't tell is its own" coordination-pr-missing
grep -q '^next=' "$CASE/stderr" && pass "held=on, can't tell: held-own.sh's next= line is relayed on stderr" \
    || fail "held=on, can't tell: no next= on stderr: [$(cat "$CASE/stderr")]"
no_remote_write "held=on, can't tell"

setup_case ambiguous
ct_pr "$CT_REPO" 13 "$CT_CB" 'body="> This is a **coordination PR** too."'
ct_write_db
run_setup
stopped "two owned coordination PRs on the branch" coordination-pr-ambiguous

setup_case handed
run_setup --coordination-pr "$URL10"
[ "$RC" -eq 0 ] && [ "$(setup_val .coordination_pr)" = 10 ] \
    && pass "--coordination-pr naming the lookup's PR is recorded" || fail "handed: rc=$RC [$(tail -1 "$CASE/stderr")]"

setup_case handed-foreign-author
db_edit '(.prs[] | select(.number == 10) | .author) = "someone-else"'
run_setup --coordination-pr "$URL10"
stopped "a handed PR by another author" coordination-pr-mismatch

setup_case handed-other-branch
db_edit '(.prs[] | select(.number == 10) | .headRefName) = "docs/elsewhere"'
run_setup --coordination-pr "$URL10"
stopped "a handed PR on another branch" coordination-pr-mismatch

setup_case handed-plain
db_edit '(.prs[] | select(.number == 10) | .body) = "a plain body"'
run_setup --coordination-pr "$URL10"
[ "$RC" -eq 0 ] && [ "$(setup_val .coordination_pr)" = 10 ] \
    && pass "a handed PR with a plain body is recorded: the body decides nothing" \
    || fail "handed plain: rc=$RC [$(tail -1 "$CASE/stderr")]"

setup_case handed-differs
ct_pr "$CT_REPO" 14 docs/other
ct_write_db
run_setup --coordination-pr "https://github.com/acme/repo-a/pull/14"
stopped "a handed PR other than the lookup's" coordination-pr-mismatch
run_setup --coordination-pr "https://github.com/acme/repo-b/pull/10"
stopped "a handed PR with the lookup's number in another repository" coordination-pr-mismatch

# --- a later invocation --------------------------------------------------------------

setup_case later
run_setup
: > "$GH_CALL_LOG"
run_setup
if [ "$RC" -eq 0 ] && ! grep -Eq '^(pr list|api user)' "$GH_CALL_LOG"; then
    pass "a later invocation reads the number from the record, with no ownership lookup"
else
    fail "later lookup: rc=$RC calls=[$(tr '\n' ';' < "$GH_CALL_LOG")]"
fi
run_setup --coordination-pr "https://github.com/acme/repo-a/pull/14"
[ "$RC" -eq 71 ] && [ "$OUT" = stop=coordination-pr-mismatch ] \
    && pass "a later --coordination-pr other than the recorded PR stops coordination-pr-mismatch" \
    || fail "later mismatch: rc=$RC out=[$OUT]"
run_setup --coordination-pr "$URL10"
[ "$RC" -eq 0 ] && pass "a later --coordination-pr naming the recorded PR passes" || fail "later same: rc=$RC"

setup_case later-closed
run_setup
SUM0=$(store_sum)
# The shim's live model, seeded on the first call above.
jq '(.prs[] | select(.number == 10) | .state) = "CLOSED"' "$GH_CALL_LOG.d/db.json" > "$CASE/db" \
    && mv "$CASE/db" "$GH_CALL_LOG.d/db.json"
run_setup
[ "$RC" -eq 71 ] && [ "$OUT" = stop=coordination-pr-closed ] && [ "$(store_sum)" = "$SUM0" ] \
    && pass "a recorded coordination PR closed unmerged stops coordination-pr-closed" \
    || fail "closed: rc=$RC out=[$OUT]"

# --- a coordination PR no longer open, at setup ------------------------------------

setup_case setup-merged
CT_COORD_STATE=MERGED
ct_write_db
run_setup --coordination-pr "$URL10"
if [ "$RC" -eq 0 ] && [ "$(setup_val .coordination_pr)" = 10 ] && grep -qx record=new <<<"$OUT"; then
    pass "a coordination PR already MERGED at setup is accepted and recorded (the loop ends it done:merged)"
else
    fail "setup-merged: rc=$RC out=[$OUT] stderr=[$(tail -1 "$CASE/stderr")]"
fi
run_setup
[ "$RC" -eq 0 ] && pass "a later invocation over a MERGED recorded coordination PR is accepted" \
    || fail "later merged: rc=$RC out=[$OUT]"

setup_case setup-closed
CT_COORD_STATE=CLOSED
ct_write_db
# The ownership lookup drops a PR closed unmerged (held-own.sh --state all),
# so with nothing handed there is no coordination PR to find.
run_setup
stopped "a coordination PR closed unmerged, nothing handed: the lookup finds none" coordination-pr-missing
run_setup --coordination-pr "$URL10"
stopped "the same PR handed with --coordination-pr" coordination-pr-closed
db_edit '(.prs[] | select(.number == 10) | .body) = "a plain body"'
rm -rf "$GH_CALL_LOG.d"
run_setup --coordination-pr "$URL10"
stopped "a handed closed PR with a plain body" coordination-pr-closed

# --- empty optional values ---------------------------------------------------------
#
# The template passes its rebind variables verbatim, so an empty value is a
# flag left out. (The follow-up cases are record-coord-follow-up_test.sh's.)

setup_case empty-control
run_setup
CONTROL_SETUP=$(val run/setup)
setup_case empty-flags
run_setup --follow-up "" --follow-up-remove "" --adopt-run ""
[ "$RC" -eq 0 ] && [ "$(val run/setup)" = "$CONTROL_SETUP" ] && ! grep -q '^follow-up' <<<"$OUT" \
    && pass "empty --follow-up, --follow-up-remove and --adopt-run seal the record a run without them does" \
    || fail "empty flags: rc=$RC out=[$OUT]"

# --- recovery: whether a run had started ------------------------------------------

RID=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
OTHER_ID=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
ADOPT_ID=cccccccccccccccccccccccccccccccc
BR_CORE="impl/$CT_SLUG-$CT_CORE"
BR_CLI="impl/$CT_SLUG-$CT_CLI"
URL11="https://github.com/acme/repo-a/pull/11"
URL12="https://github.com/acme/repo-a/pull/12"
# node_prs <core-body-json> <cli-body-json> -- the two node PRs, #11 and #12,
# on their branches, each with head CT_HEAD.
node_prs() {
    ct_pr "$CT_REPO" 11 "$BR_CORE" "body=$1"
    ct_pr "$CT_REPO" 12 "$BR_CLI" "body=$2"
}
PLAIN_BODY='"Implements the node.\n\n---\n\nCoordinated node.\n"'
# A first start with nothing started seals a new record on both stores.
for st in github session; do
    setup_case "fresh-$st"
    run_setup --store "$st"
    [ "$RC" -eq 0 ] && grep -qx record=new <<<"$OUT" && [ "$(setup_val .store)" = "\"$st\"" ] \
        && ! grep -q '^recovered=' <<<"$OUT" \
        && pass "a first start with nothing started on --store $st seals a new record, no stop" \
        || fail "fresh $st: rc=$RC out=[$OUT]"
done

# On session, each started signal alone stops session-absent, naming the
# import, with no GitHub write.
absent() { # absent <label> [flags...]
    local label="$1"; shift
    run_setup "$@"
    if [ "$RC" -eq 71 ] && [ "$OUT" = stop=session-absent ] && [ -z "$(written)" ] \
        && grep -q 'skill-session.sh import execute' "$CASE/stderr"; then
        pass "$label: stop=session-absent naming the import, nothing written"
    else
        fail "$label: rc=$RC out=[$OUT] written=[$(written | tr '\n' ' ')] stderr=[$(tail -1 "$CASE/stderr")]"
    fi
    no_remote_write "$label"
}
setup_case absent-owned
ct_pr "$CT_REPO" 11 "$BR_CORE"
ct_write_db
absent "session, an owned PR on a PLAN node's branch" --store session

# The body is never read: an old-shape body's run=, store= and index lines
# start no run and name no store.
setup_case old-body
ct_rendered_body "$CASE/body.md" "$RID" session
ct_index_line "$CT_CORE" "$CT_REPO" 11
ct_write_db "$CASE/body.md"
seed_id
run_setup
[ "$RC" -eq 0 ] && grep -qx record=new <<<"$OUT" && [ "$(setup_val .store)" = '"github"' ] \
    && pass "an old-shape body with run=, store=session and an index line: a new run, store github" \
    || fail "old body: rc=$RC out=[$OUT] stderr=[$(tail -1 "$CASE/stderr")]"
no_remote_write "an old-shape body"

# --- a started run with no record ----------------------------------------------------

# A PR on a node branch says a run had started, and the record is gone: it is
# not rebuilt from GitHub. A typed stop with a next= line, nothing written.
setup_case started-no-record
node_prs "$PLAIN_BODY" "$PLAIN_BODY"
ct_write_db
run_setup
if [ "$RC" -eq 71 ] && grep -qx stop=recovery-unproven <<<"$OUT" && grep -q '^next=' <<<"$OUT" \
    && [ -z "$(written)" ] && grep -q "$CT_CORE" "$CASE/stderr" && grep -q "$CT_CLI" "$CASE/stderr"; then
    pass "a started run with no record stops recovery-unproven with a next= line, naming both nodes, nothing written"
else
    fail "started-no-record: rc=$RC out=[$OUT] written=[$(written | tr '\n' ' ')] stderr=[$(tail -1 "$CASE/stderr")]"
fi
no_remote_write "a started run with no record"
run_setup --adopt-run "$ADOPT_ID"
[ "$RC" -eq 71 ] && grep -qx stop=recovery-unproven <<<"$OUT" && [ -z "$(written)" ] \
    && pass "--adopt-run rebuilds nothing either" || fail "adopt over no record: rc=$RC out=[$OUT]"
setup_case adopt-new
run_setup --adopt-run "$ADOPT_ID"
stopped "--adopt-run on a new run" adopt-run-refused

# The PLAN gone, with no record: nothing to tell a started run by.
setup_case plan-gone-new
rm -f "$REPO/docs/plans/PLAN-t.md"
run_setup
[ "$RC" -eq 64 ] && [ -z "$(written)" ] && grep -q 'no PLAN at' "$CASE/stderr" \
    && pass "the PLAN gone with no record is the usage error it always was" || fail "no PLAN, new: rc=$RC"

# The PLAN gone, the record held: repos from run/setup, plan_abs computed.
setup_case plan-gone-record
run_setup
ABS0=$(val plan_abs)
rm -f "$REPO/docs/plans/PLAN-t.md"
run_setup
[ "$RC" -eq 0 ] && grep -qx record=existing <<<"$OUT" && grep -qx "repos=acme/repo-a" <<<"$OUT" \
    && grep -qx "plan_abs=$ABS0" <<<"$OUT" \
    && pass "with the record held and the PLAN gone: exit 0, repos from run/setup, plan_abs computed" \
    || fail "plan gone with a record: rc=$RC out=[$OUT] stderr=[$(tail -1 "$CASE/stderr")]"
rmdir "$REPO/docs/plans"
run_setup
[ "$RC" -eq 0 ] && grep -qx "plan_abs=$ABS0" <<<"$OUT" \
    && pass "and with the PLAN's directory gone too, plan_abs is still the same path" \
    || fail "plan dir gone: rc=$RC out=[$OUT] stderr=[$(tail -1 "$CASE/stderr")]"

# --- held pull requests on: the coordination PR is the plan's held PR --------------

# The fleet's record, in the case's koto store (session fleet-<id>), keyed as
# held-lib.sh keys it.
FLEET_CTX() { printf '%s' "$CASE/ctx/fleet-$CT_FLEET"; }
# held_entry <n> <branch> [state] [plan] -- acme/repo-a#<n> held by the fleet.
held_entry() {
    mkdir -p "$(FLEET_CTX)/held/acme/repo-a"
    jq -nc --argjson n "$1" --arg b "$2" --arg s "${3:-held}" --arg p "${4:-}" \
        '{branch: $b, issue: null, number: $n, plan: (if $p == "" then null else $p end), repo: "acme/repo-a", state: $s}' \
        > "$(FLEET_CTX)/held/acme/repo-a/$1.json"
}
# plan_entry <n> <nodes-json> -- the plan entry for acme/repo-a#<n>.
plan_entry() {
    mkdir -p "$(FLEET_CTX)/plan/acme/repo-a"
    jq -nc --argjson n "$1" --argjson nodes "$2" '{repo: "acme/repo-a", number: $n, nodes: $nodes}' \
        > "$(FLEET_CTX)/plan/acme/repo-a/$1.json"
}
# held_stopped <label> <code> -- exit 71, stop=<code> after a next= line,
# nothing written in the run's session.
held_stopped() {
    if [ "$RC" -eq 71 ] && [ "$(tail -1 <<<"$OUT")" = "stop=$2" ] && grep -q '^next=' <<<"$OUT" && [ -z "$(written)" ]; then
        pass "$1: next= then stop=$2, nothing written"
    else
        fail "$1: rc=$RC out=[$OUT] written=[$(written | tr '\n' ' ')] stderr=[$(tail -1 "$CASE/stderr")]"
    fi
}

# #10 held on the coordination branch: a new run, and its plan entry created
# empty in the fleet's record.
setup_case held-new
held_entry 10 "$CT_CB"
SHIRABE_HELD_PR=on run_setup
[ "$RC" -eq 0 ] && grep -qx record=new <<<"$OUT" \
    && [ "$(jq -c . "$(FLEET_CTX)/plan/acme/repo-a/10.json" 2>/dev/null)" = '{"nodes":[],"number":10,"repo":"acme/repo-a"}' ] \
    && pass "held=on: the held coordination PR starts a new run and its plan entry is created empty" \
    || fail "held-new: rc=$RC out=[$OUT] plan=[$(cat "$(FLEET_CTX)/plan/acme/repo-a/10.json" 2>/dev/null)] stderr=[$(tail -1 "$CASE/stderr")]"
plan_entry 10 '[{"repo":"acme/repo-a","number":11,"head":"impl/t-pr-repo-a-core"}]'
SHIRABE_HELD_PR=on run_setup
[ "$RC" -eq 0 ] && grep -qx record=existing <<<"$OUT" \
    && [ "$(jq -c '.nodes | length' "$(FLEET_CTX)/plan/acme/repo-a/10.json")" = 1 ] \
    && pass "held=on: a later invocation keeps the plan entry as it is" \
    || fail "held-new later: rc=$RC out=[$OUT] plan=[$(cat "$(FLEET_CTX)/plan/acme/repo-a/10.json")]"
no_remote_write "held=on, a new run"

# The record released the coordination PR: the ownership lookup no longer
# finds it (coordination-pr-missing), and no plan entry is written.
setup_case held-released
held_entry 10 "$CT_CB" released
SHIRABE_HELD_PR=on run_setup
stopped "held=on, the coordination PR's entry reads released" coordination-pr-missing
[ ! -e "$(FLEET_CTX)/plan" ] && pass "held=on, released: no plan entry written" || fail "held-released wrote a plan entry"

# The record holds it, but names another plan's held PR:
# coordination-pr-mismatch.
setup_case held-other-plan
held_entry 10 "$CT_CB" held "acme/repo-a#14"
SHIRABE_HELD_PR=on run_setup
held_stopped "held=on, the entry names another plan's held PR" coordination-pr-mismatch
grep -q 'acme/repo-a#14' <<<"$OUT" && pass "held=on, another plan: the next= line names it" \
    || fail "held-other-plan next: [$OUT]"

# A handed --coordination-pr other than the held one: the next= line names
# the PR the record holds for the plan.
setup_case held-handed-differs
held_entry 10 "$CT_CB"
ct_pr "$CT_REPO" 14 docs/other
ct_write_db
SHIRABE_HELD_PR=on run_setup --coordination-pr "https://github.com/acme/repo-a/pull/14"
held_stopped "held=on, a handed PR other than the held one" coordination-pr-mismatch
grep -q 'next=.*acme/repo-a#10' <<<"$OUT" && pass "held=on, handed differs: the next= line names acme/repo-a#10" \
    || fail "held-handed-differs next: [$OUT]"

# A later invocation whose recorded coordination PR the fleet's record no
# longer holds stops the same way.
setup_case held-later
held_entry 10 "$CT_CB"
SHIRABE_HELD_PR=on run_setup
held_entry 10 "$CT_CB" withdrawn
SHIRABE_HELD_PR=on run_setup
[ "$RC" -eq 71 ] && [ "$(tail -1 <<<"$OUT")" = stop=coordination-pr-mismatch ] \
    && pass "held=on, later: a recorded coordination PR the record no longer holds stops mismatch" \
    || fail "held-later: rc=$RC out=[$OUT]"

# held=off: the record is not read, so a coordination PR it doesn't hold is
# recorded as before, and no plan entry is written.
setup_case held-off
SHIRABE_HELD_PR=off run_setup
[ "$RC" -eq 0 ] && grep -qx record=new <<<"$OUT" && [ ! -e "$(FLEET_CTX)" ] \
    && pass "held=off: nothing of the fleet's record is read or written" || fail "held-off: rc=$RC out=[$OUT]"

# A started run with no record: rebuilt from the plan entry when it lists
# every owned node PR on its node branch, with each head read live.
setup_case held-recover
held_entry 10 "$CT_CB"
held_entry 11 "$BR_CORE"
held_entry 12 "$BR_CLI"
node_prs "$PLAIN_BODY" "$PLAIN_BODY"
ct_write_db
db_edit '(.prs[] | select(.number == 12) | .state) = "MERGED"'
plan_entry 10 "$(jq -nc --arg a "$BR_CORE" --arg b "$BR_CLI" \
    '[{repo: "acme/repo-a", number: 11, head: $a}, {repo: "acme/repo-a", number: 12, head: $b}]')"
SHIRABE_HELD_PR=on run_setup
if [ "$RC" -eq 0 ] && grep -qx record=recovered <<<"$OUT" \
    && [ "$(val run/recovered | jq -c .)" = "{\"pr\":\"$URL10\",\"source\":\"record\"}" ] \
    && [ "$(val "run/node/$CT_CORE" | jq -c '[.pr, .head, has("merged_head")]')" = "[11,\"$CT_HEAD\",false]" ] \
    && [ "$(val "run/node/$CT_CLI" | jq -c '[.pr, .merged_head]')" = "[12,\"$CT_HEAD\"]" ] \
    && [ "$(setup_val .coordination_pr)" = 10 ]; then
    pass "held=on, a started run with no record is rebuilt from the plan entry (source record, merged node marked)"
else
    fail "held-recover: rc=$RC out=[$OUT] written=[$(written | tr '\n' ' ')] stderr=[$(tail -2 "$CASE/stderr")]"
fi
no_remote_write "held=on, recovered from the plan entry"

# One owned node PR the plan entry doesn't list: not rebuilt.
setup_case held-recover-short
held_entry 10 "$CT_CB"
held_entry 11 "$BR_CORE"
held_entry 12 "$BR_CLI"
node_prs "$PLAIN_BODY" "$PLAIN_BODY"
ct_write_db
plan_entry 10 "$(jq -nc --arg a "$BR_CORE" '[{repo: "acme/repo-a", number: 11, head: $a}]')"
SHIRABE_HELD_PR=on run_setup
[ "$RC" -eq 71 ] && grep -qx stop=recovery-unproven <<<"$OUT" && [ -z "$(written)" ] \
    && grep -q "lists no PR for $CT_CLI" "$CASE/stderr" \
    && pass "held=on, a plan entry missing an owned node PR stops recovery-unproven, nothing written" \
    || fail "held-recover-short: rc=$RC out=[$OUT] stderr=[$(cat "$CASE/stderr")]"

# --- the write set -------------------------------------------------------------------

setup_case two-repo two-repo
run_setup
[ "$RC" -eq 0 ] && [ "$(val repos)" = "acme/repo-a,acme/repo-b" ] \
    && pass "two repositories: repos sorted and comma-joined" || fail "two-repo: rc=$RC repos=[$(val repos)]"

# isolated_checkout -- move REPO to a linked worktree of the checkout on the
# coordination branch, the shape a session isolated in that repository's
# worktree runs in, with the PLAN beside it.
isolated_checkout() {
    local wt="$CT_WORK/$1-wt"
    (cd "$REPO" && git checkout -q main && git worktree add -q "$wt" "$CT_CB" >/dev/null 2>&1)
    mkdir -p "$wt/docs/plans"
    cp "$REPO/docs/plans/PLAN-t.md" "$wt/docs/plans/"
    REPO="$wt"
}

# The checkout is a linked worktree of acme/repo-a and the PLAN has a node in
# acme/repo-b, which this session couldn't build: a typed stop before any PR
# read, naming both repositories and what to do.
setup_case isolated two-repo
isolated_checkout isolated
run_setup
stopped "isolated in repo-a's worktree with a node in repo-b" worktree-isolated
case "$(cat "$CASE/stderr")" in
    *"worktree of acme/repo-a"*"nodes in acme/repo-b"*"isn't isolated in one repository's worktree. Nothing was written."*)
        pass "the stop's message names both repositories and what to do" ;;
    *) fail "isolated message: [$(cat "$CASE/stderr")]" ;;
esac
CALLS=$(ct_calls)
if grep -q '^pr ' <<<"$CALLS"; then
    fail "isolated: a pull request was read before the stop: $(grep -m 1 '^pr ' <<<"$CALLS")"
else
    pass "the isolation stop comes before any pull request read"
fi

setup_case isolated-one
isolated_checkout isolated-one
run_setup
[ "$RC" -eq 0 ] && [ "$(val repos)" = acme/repo-a ] \
    && pass "a single-repo PLAN in that repository's worktree records as before" \
    || fail "isolated-one: rc=$RC out=[$OUT] stderr=[$(tail -1 "$CASE/stderr")]"

# The coordination PR lives in a planning repository that holds none of the
# PLAN's nodes: every node names acme/repo-a, the checkout is acme/plans.
setup_case outside
db_edit '.default_repo = "acme/plans" | .repos["acme/plans"] = .repos["acme/repo-a"]
    | (.prs[] | select(.number == 10) | .repo) = "acme/plans"'
run_setup
if [ "$RC" -eq 0 ] && [ "$(val repos)" = acme/repo-a ] && [ "$(val home_repo)" = acme/plans ] \
    && [ "$(val coord_branch)" = "$CT_CB" ] && [ -n "$(val plan_abs)" ] \
    && grep -qx "coordination_pr=https://github.com/acme/plans/pull/10" <<<"$OUT"; then
    pass "a home repository outside the write set is recorded: repos=acme/repo-a, home_repo=acme/plans"
else
    fail "outside: rc=$RC repos=[$(val repos)] home=[$(val home_repo)] stderr=[$(tail -1 "$CASE/stderr")]"
fi
run_setup
[ "$RC" -eq 0 ] && pass "a re-run with the home outside the write set is a no-op" || fail "outside re-run: rc=$RC"

setup_case bad-home
db_edit '.default_repo = "acme/../x"'
run_setup
if [ "$RC" -eq 66 ] && [ -z "$(written)" ]; then
    pass "a home repository outside owner/repo exits 66 with nothing written"
else
    fail "bad-home: rc=$RC"
fi

setup_case detached
(cd "$REPO" && git checkout -q --detach)
run_setup
[ "$RC" -eq 65 ] && pass "a detached HEAD exits 65" || fail "detached: rc=$RC"

setup_case default-branch
(cd "$REPO" && git checkout -q main)
run_setup
[ "$RC" -eq 67 ] && pass "the default branch exits 67" || fail "default: rc=$RC"

# --reroot-plan: the run's checkout moved (cloned elsewhere, the old directory
# removed, the session rebound). plan_abs is re-rooted only when the recorded
# file is gone, this checkout is on the recorded coord_branch, its origin is
# the recorded home_repo, and --plan names a file here.
run_reroot() { # run_reroot <dir> [<plan>] [flags...]
    local d="$1" p="${2:-docs/plans/PLAN-t.md}"
    shift
    [ $# -eq 0 ] || shift
    OUT=$(cd "$d" && bash "$SETUP" --reroot-plan --session "$S" --plan "$p" "$@" 2>"$CASE/stderr")
    RC=$?
}
moved_clone() { # moved_clone <dir> -- $REPO cloned on the coordination branch, with the PLAN and the same origin
    git clone -q "$REPO" "$1"
    git -C "$1" remote set-url origin "$REPO.origin.git"
    mkdir -p "$1/docs/plans"
    cp "$REPO/docs/plans/PLAN-t.md" "$1/docs/plans/PLAN-t.md"
}
setup_case reroot
run_setup
OLD_ABS=$(val plan_abs)
run_reroot "$REPO"
if [ "$RC" -eq 0 ] && [ "$OUT" = plan_abs=kept ] && [ "$(val plan_abs)" = "$OLD_ABS" ]; then
    pass "--reroot-plan with the recorded PLAN still there keeps plan_abs"
else
    fail "reroot present: rc=$RC out=[$OUT] abs=[$(val plan_abs)]"
fi
MOVED="$CT_WORK/reroot-moved"
OTHER_BRANCH="$CT_WORK/reroot-branch"
OTHER_REPO="$CT_WORK/reroot-other"
moved_clone "$MOVED"
moved_clone "$OTHER_BRANCH"
git -C "$OTHER_BRANCH" checkout -q -b elsewhere
moved_clone "$OTHER_REPO"
git -C "$OTHER_REPO" remote set-url origin https://github.com/acme/other.git
rm -rf "$REPO"
NEW_ABS="$(cd "$MOVED/docs/plans" && pwd -P)/PLAN-t.md"
SUM=$(store_sum)
run_reroot "$OTHER_BRANCH"
if [ "$RC" -eq 0 ] && [ "$OUT" = plan_abs=kept ] && [ "$(store_sum)" = "$SUM" ]; then
    pass "--reroot-plan on a branch other than coord_branch keeps plan_abs, nothing written"
else
    fail "reroot branch: rc=$RC out=[$OUT] abs=[$(val plan_abs)]"
fi
run_reroot "$OTHER_REPO"
if [ "$RC" -eq 0 ] && [ "$OUT" = plan_abs=kept ] && [ "$(store_sum)" = "$SUM" ]; then
    pass "--reroot-plan in a checkout of another repository keeps plan_abs, nothing written"
else
    fail "reroot repo: rc=$RC out=[$OUT] abs=[$(val plan_abs)]"
fi
run_reroot "$MOVED" docs/plans/PLAN-gone.md
if [ "$RC" -eq 0 ] && [ "$OUT" = plan_abs=kept ] && [ "$(store_sum)" = "$SUM" ]; then
    pass "--reroot-plan naming no PLAN here keeps plan_abs, nothing written"
else
    fail "reroot no plan: rc=$RC out=[$OUT] abs=[$(val plan_abs)]"
fi
run_reroot "$MOVED"
if [ "$RC" -eq 0 ] && [ "$OUT" = plan_abs=rerooted ] && [ "$(val plan_abs)" = "$NEW_ABS" ]; then
    pass "--reroot-plan in a moved checkout of home_repo on coord_branch re-roots plan_abs"
else
    fail "reroot moved: rc=$RC out=[$OUT] abs=[$(val plan_abs)] stderr=[$(tail -1 "$CASE/stderr")]"
fi
grep -qF "[$OLD_ABS] is gone; re-rooted to [$NEW_ABS]" "$CASE/stderr" \
    && pass "the re-root names both paths on stderr" || fail "reroot stderr: [$(cat "$CASE/stderr")]"
run_reroot "$MOVED"
[ "$RC" -eq 0 ] && [ "$OUT" = plan_abs=kept ] && [ "$(val plan_abs)" = "$NEW_ABS" ] \
    && pass "a second --reroot-plan keeps the re-rooted path" || fail "reroot again: rc=$RC out=[$OUT]"
REPO="$MOVED"
run_setup
if [ "$RC" -eq 0 ] && grep -qx "record=existing" <<<"$OUT" && grep -qx "plan_abs=$NEW_ABS" <<<"$OUT"; then
    pass "setup in the moved checkout accepts the re-rooted plan_abs"
else
    fail "setup after reroot: rc=$RC out=[$OUT] stderr=[$(tail -1 "$CASE/stderr")]"
fi
(cd "$MOVED" && bash "$SETUP" --reroot-plan --session "$S" --plan docs/plans/PLAN-t.md --store github >/dev/null 2>&1); rc=$?
[ "$rc" -eq 64 ] && pass "--reroot-plan with another flag exits 64" || fail "reroot usage: rc=$rc"

# --reroot-plan with the old checkout kept: the run's sessions were set to run
# (koto session update --execution-dir) in a new clone of the same coordination branch while
# the first checkout stayed on disk, so the recorded PLAN still exists.
# plan_abs moves only when the session's execution_dir is the new checkout and
# the old PLAN is the same file at the same commit; every other case keeps it.
setup_case reroot-kept
run_setup
OLD_ABS=$(val plan_abs)
KEPT_NEW="$CT_WORK/reroot-kept-new"
KEPT_AHEAD="$CT_WORK/reroot-kept-ahead"
moved_clone "$KEPT_NEW"
moved_clone "$KEPT_AHEAD"
git -C "$KEPT_AHEAD" commit -q --allow-empty -m later
KEPT_NEW_ABS="$(cd "$KEPT_NEW/docs/plans" && pwd -P)/PLAN-t.md"
SUM=$(store_sum)
run_reroot "$KEPT_NEW"
if [ "$RC" -eq 0 ] && [ "$OUT" = plan_abs=kept ] && [ "$(store_sum)" = "$SUM" ]; then
    pass "--reroot-plan with the old PLAN kept and the session not rebound here keeps plan_abs, nothing written"
else
    fail "kept, unbound: rc=$RC out=[$OUT] abs=[$(val plan_abs)]"
fi
ct_bind "$S" "$KEPT_AHEAD"
run_reroot "$KEPT_AHEAD"
if [ "$RC" -eq 0 ] && [ "$OUT" = plan_abs=kept ] && [ "$(store_sum)" = "$SUM" ]; then
    pass "--reroot-plan rebound to a checkout at another commit keeps plan_abs, nothing written"
else
    fail "kept, other commit: rc=$RC out=[$OUT] abs=[$(val plan_abs)]"
fi
grep -qF "[$OLD_ABS] still exists" "$CASE/stderr" \
    && pass "keeping a still-existing plan_abs in a rebound checkout says why on stderr" \
    || fail "kept, other commit stderr: [$(cat "$CASE/stderr")]"
ct_bind "$S" "$KEPT_NEW"
export KOTO_FAIL_SESSION_LIST=1
run_reroot "$KEPT_NEW"
unset KOTO_FAIL_SESSION_LIST
if [ "$RC" -eq 0 ] && [ "$OUT" = plan_abs=kept ] && [ "$(store_sum)" = "$SUM" ]; then
    pass "--reroot-plan keeps plan_abs when the session listing fails, nothing written"
else
    fail "kept, listing failed: rc=$RC out=[$OUT] abs=[$(val plan_abs)]"
fi
cp "$REPO/docs/plans/PLAN-t.md" "$CT_WORK/reroot-kept-plan"
printf '\nedited in the old checkout\n' >> "$REPO/docs/plans/PLAN-t.md"
run_reroot "$KEPT_NEW"
if [ "$RC" -eq 0 ] && [ "$OUT" = plan_abs=kept ] && [ "$(store_sum)" = "$SUM" ]; then
    pass "--reroot-plan keeps plan_abs when the old PLAN differs from the one here, nothing written"
else
    fail "kept, edited: rc=$RC out=[$OUT] abs=[$(val plan_abs)]"
fi
cp "$CT_WORK/reroot-kept-plan" "$REPO/docs/plans/PLAN-t.md"
run_reroot "$KEPT_NEW"
if [ "$RC" -eq 0 ] && [ "$OUT" = plan_abs=rerooted ] && [ "$(val plan_abs)" = "$KEPT_NEW_ABS" ]; then
    pass "--reroot-plan in the checkout the session was rebound to re-roots plan_abs though the old checkout is kept"
else
    fail "kept, rebound: --reroot-plan refuses while the old PLAN exists: rc=$RC out=[$OUT] abs=[$(val plan_abs)] stderr=[$(tail -1 "$CASE/stderr")]"
fi
grep -qF "[$OLD_ABS]" "$CASE/stderr" && grep -qF "re-rooted to [$KEPT_NEW_ABS]" "$CASE/stderr" \
    && pass "the kept-checkout re-root names both paths on stderr" || fail "kept re-root stderr: [$(cat "$CASE/stderr")]"
[ -f "$OLD_ABS" ] && pass "the re-root leaves the old checkout's PLAN in place" || fail "the old PLAN was touched"
REPO="$KEPT_NEW"
run_setup
if [ "$RC" -eq 0 ] && grep -qx "record=existing" <<<"$OUT" && grep -qx "plan_abs=$KEPT_NEW_ABS" <<<"$OUT"; then
    pass "setup in the rebound checkout accepts the re-rooted plan_abs"
else
    fail "setup after kept re-root: rc=$RC out=[$OUT] stderr=[$(tail -1 "$CASE/stderr")]"
fi

setup_case usage
(cd "$REPO" && bash "$SETUP" --session "$S" >/dev/null 2>&1); rc=$?
[ "$rc" -eq 64 ] && pass "a missing --plan exits 64" || fail "usage: rc=$rc"
(cd "$REPO" && bash "$SETUP" --session '-x' --plan docs/plans/PLAN-t.md >/dev/null 2>&1); rc=$?
[ "$rc" -eq 64 ] && pass "a bad session name exits 64" || fail "usage session: rc=$rc"
for bad in "--store s3" "--coordination-pr https://x/y" "--follow-up core" "--follow-up-remove yes" "--adopt-run XYZ" \
    "--follow-up-remove true"; do
    # shellcheck disable=SC2086
    (cd "$REPO" && bash "$SETUP" --session "$S" --plan docs/plans/PLAN-t.md $bad >/dev/null 2>&1); rc=$?
    [ "$rc" -eq 64 ] && pass "[$bad] exits 64" || fail "usage [$bad]: rc=$rc"
done
[ -z "$(written)" ] && pass "no usage error wrote anything" || fail "a usage error wrote [$(written)]"

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
