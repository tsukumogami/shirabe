#!/usr/bin/env bash
# claim-check_test.sh: tests for skills/execute/scripts/claim-check.sh, the
# claim read /execute's claim_check state runs before spawn_and_await and the
# filter its spawn passes the tasks through. It runs the real
# scripts/unit-claim.sh against the gh stand-in of
# scripts/lib/gh-issue-testlib.sh, which answers each read in turn and logs
# every call, and a koto stand-in that keeps context keys in files.
#
#   read: one unit-claim.sh read per GitHub issue, in the repository the
#   `repos` key names, and exec/claims.json with one {task, issue, claim,
#   holders, next} entry per issue: free, own, held (with its holder and
#   next=), contested, done and unreadable; exit 2 when a read failed, with
#   that read's next= on stderr, and exit 0 when every read decided
#   needs-assignment: a free issue where the login can't assign issues is
#   recorded so and left out, the read still exiting 0
#   spawn: a held, contested, done, unreadable or needs-assignment issue is left out, each named
#   on stderr with its holder and next=; the free and own issues are kept; a
#   task waiting on a held issue is left out too, and one waiting on a done
#   issue is kept with that wait dropped
#   a plan-outline run (no GitHub issue) reads nothing, writes [] and keeps
#   every task as it was
#   no GitHub write: the gh call log holds no issue edit, comment or mutating
#   api call
#   spawn with no exec/claims.json exits 3; usage errors exit 64
#
# Usage: bash skills/execute/scripts/claim-check_test.sh
# Needs jq; no network, no koto. The `plan outline --plan` case also needs a
# shirabe binary, where plan-to-tasks.sh looks for one ($SHIRABE_BIN, PATH,
# then target/). Without one the case is skipped, on a SKIP line and in the
# last line's count; with CLAIM_CHECK_REQUIRE_SHIRABE=1, which the claim-check
# entry of scripts/ci/build-and-test.list sets, that is a failure. Any other
# failure of plan-to-tasks.sh on the fixture fails the suite everywhere.
set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
CC="$HERE/claim-check.sh"
# shellcheck source=../../../scripts/lib/gh-issue-testlib.sh
. "$ROOT/scripts/lib/gh-issue-testlib.sh"

PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
ok() { PASS_COUNT=$((PASS_COUNT + 1)); echo "PASS: $1"; }
bad() { FAIL_COUNT=$((FAIL_COUNT + 1)); echo "FAIL: $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) ok "$1" ;; *) bad "$1: [$2] not in [$3]" ;; esac; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required"; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/claim-check-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
GHD="$T/gh"
gh_issue_stand_in "$GHD"
export UNIT_CLAIM_NOW=1796688000

# The koto stand-in: context exists/get/add on files under $T/ctx.
mkdir -p "$T/bin" "$T/ctx"
cat > "$T/bin/koto" <<'EOF'
#!/bin/sh
d="$KOTO_STUB_DIR"
[ "$1" = context ] || { echo "koto stand-in: unsupported: $*" >&2; exit 1; }
f="$d/$3/$(printf '%s' "$4" | tr '/' '_')"
case "$2" in
    exists) [ -f "$f" ] ;;
    get) [ -f "$f" ] && cat "$f" ;;
    add) [ "$5" = --from-file ] || exit 1; mkdir -p "$d/$3" && cp "$6" "$f" ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$T/bin/koto"
export KOTO="$T/bin/koto" KOTO_STUB_DIR="$T/ctx"

S=execute-t
mkdir -p "$T/ctx/$S"
printf 'acme/widgets\n' > "$T/ctx/$S/repos"
claims() { cat "$T/ctx/$S/exec_claims.json"; }

# Tasks as plan-to-tasks.sh prints them for GitHub issues.
task() { jq -nc --arg n "$1" --arg i "$2" --argjson w "$3" '{name: $n, vars: {ISSUE_SOURCE: "github", ISSUE_NUMBER: $i}, waits_on: $w}'; }
{
    task issue-1 1 '[]'
    task issue-2 2 '[]'
    task issue-3 3 '[]'
    task issue-4 4 '[]'
    task issue-5 5 '[]'
    task issue-6 6 '[]'
    task issue-7 7 '["issue-2"]'
    task issue-8 8 '["issue-4","issue-1"]'
} | jq -s . > "$T/tasks.json"

# One answer per read, in task order: free, held, contested, done,
# unreadable (GitHub returns no issue), own, free, free.
gh_issue_claim_seq "$GHD" \
    '{"assignees":[]}' \
    '{"assignees":["someone-else"]}' \
    '{"assignees":["me","someone-else"]}' \
    '{"state":"CLOSED","assignees":["someone-else"]}' \
    '{"assignees":[]}' \
    '{"assignees":["me"]}' \
    '{"assignees":[]}' \
    '{"assignees":[]}'
printf '%s\n' '{"data":{"viewer":{"login":"me"},"repository":{"nameWithOwner":"acme/widgets","issue":null}}}' > "$GHD/claim.seq.5.json"
: > "$GHD/calls.log"

bash "$CC" read --session "$S" --tasks "$T/tasks.json" > "$T/out" 2> "$T/err"
RC=$?
eq "read: a failed read exits 2" 2 "$RC"
eq "read: one claim read per GitHub issue" 8 "$(grep -c '^api graphql' "$GHD/calls.log")"
has "read: the issue is read in the repository the repos key names" "owner=acme" "$(sed -n 1p "$GHD/calls.log")"
eq "read: exec/claims.json has one entry per issue" 8 "$(claims | jq length)"
eq "read: every entry carries task, issue, claim, holders and next" true \
    "$(claims | jq 'all(.[]; has("task") and has("issue") and has("claim") and has("holders") and has("next"))')"
eq "read: the claims in order" "free held contested done unreadable own free free" "$(claims | jq -r '[.[].claim] | join(" ")')"
eq "read: free names its issue owner/repo#n" "acme/widgets#1" "$(claims | jq -r '.[0].issue')"
eq "read: free has no next" "" "$(claims | jq -r '.[0].next')"
eq "read: held names its holder" '["someone-else"]' "$(claims | jq -c '.[1].holders')"
has "read: held keeps unit-claim.sh's next=" "ask @someone-else to unassign acme/widgets#2" "$(claims | jq -r '.[1].next')"
has "read: the unreadable read's next= is kept" "check the issue reference" "$(claims | jq -r '.[4].next')"
has "read: the unreadable read's next= is on stderr" "next=check the issue reference" "$(cat "$T/err")"
eq "read: own is own" "own" "$(claims | jq -r '.[5].claim')"
has "read: one line per issue on stdout" "issue=acme/widgets#2 claim=held holders=someone-else" "$(cat "$T/out")"
eq "read: no GitHub write" "" "$(gh_issue_writes "$GHD")"

CALLS=$(grep -c . "$GHD/calls.log")
bash "$CC" spawn --session "$S" --tasks "$T/tasks.json" > "$T/kept" 2> "$T/left"
RC=$?
eq "spawn: exits 0" 0 "$RC"
eq "spawn: the free and own issues are kept, and the task after a done one" "issue-1 issue-6 issue-8" "$(jq -r '[.[].name] | join(" ")' "$T/kept")"
eq "spawn: a wait on a done issue is dropped" '["issue-1"]' "$(jq -c '.[] | select(.name == "issue-8") | .waits_on' "$T/kept")"
eq "spawn: a kept task keeps its vars" '{"ISSUE_SOURCE":"github","ISSUE_NUMBER":"6"}' "$(jq -c '.[] | select(.name == "issue-6") | .vars' "$T/kept")"
LEFT=$(cat "$T/left")
has "spawn: the held issue is named with its holder and next=" "left-out issue=acme/widgets#2 claim=held holders=someone-else next=ask @someone-else" "$LEFT"
has "spawn: the contested issue is left out" "left-out issue=acme/widgets#3 claim=contested holders=someone-else next=" "$LEFT"
has "spawn: the done issue is left out" "left-out issue=acme/widgets#4 claim=done" "$LEFT"
has "spawn: the unreadable issue is left out" "left-out issue=acme/widgets#5 claim=unreadable holders= next=check the issue reference" "$LEFT"
has "spawn: a task waiting on the held issue is left out" "left-out task=issue-7 waits-on=issue-2" "$LEFT"
eq "spawn: five left-out lines" 5 "$(grep -c '^left-out' "$T/left")"
eq "spawn: no GitHub call at all" "$CALLS" "$(grep -c . "$GHD/calls.log")"

# A free issue where the login can't assign issues: needs-assignment, left out,
# and the read still decided (exit 0).
jq '[.[0], .[5]]' "$T/tasks.json" > "$T/two.json"
gh_issue_claim_seq "$GHD" '{"assignees":[],"permission":"READ"}' '{"assignees":["me"],"permission":"READ"}'
: > "$GHD/calls.log"
bash "$CC" read --session "$S" --tasks "$T/two.json" > "$T/out" 2> "$T/err"
eq "read: a free issue the login can't assign reads needs-assignment, exit 0" "0 needs-assignment own" \
    "$? $(claims | jq -r '[.[].claim] | join(" ")')"
has "read: needs-assignment keeps the way forward" "get acme/widgets#1 assigned to @me" "$(claims | jq -r '.[0].next')"
bash "$CC" spawn --session "$S" --tasks "$T/two.json" > "$T/kept" 2> "$T/left"
eq "spawn: the needs-assignment issue is left out, the own one kept" "issue-6" "$(jq -r '[.[].name] | join(" ")' "$T/kept")"
has "spawn: the needs-assignment issue is named with its next=" "left-out issue=acme/widgets#1 claim=needs-assignment holders= next=@me can't assign issues in acme/widgets" "$(cat "$T/left")"
eq "read: no GitHub write" "" "$(gh_issue_writes "$GHD")"

# A fault report nobody accepted is left out with the tasks that wait on it,
# free or the login's own, and so is one whose verdict can't be told: 1 not
# accepted, 2 can't tell, 127 no shirabe program.
jq '[.[0], .[5], .[7] | .waits_on -= ["issue-4"]]' "$T/tasks.json" > "$T/three.json"
for own in '[]' '["me"]'; do
    for verdict in 1 2 127; do
        claim=unreadable want=2
        [ "$verdict" != 1 ] || claim=not-accepted want=0
        gh_issue_claim "$GHD" "{\"assignees\":$own}"
        gh_issue_report "$GHD" 1 "$verdict"
        bash "$CC" read --session "$S" --tasks "$T/three.json" > "$T/out" 2> "$T/err"
        RC=$?
        eq "read: a fault report, verdict $verdict, assignees $own: $claim, exit $want" "$want $claim" "$RC $(claims | jq -r '.[0].claim')"
        has "read: verdict $verdict: next= says who to pass it to" "pass it to the role that accepts fault reports" "$(claims | jq -r '.[0].next')"
        eq "read: verdict $verdict: nothing of the report is printed or kept" "" "$(cat "$T/out" "$T/err" "$T/ctx/$S/exec_claims.json" | grep REPORT-T)"
        bash "$CC" spawn --session "$S" --tasks "$T/three.json" > "$T/kept" 2> "$T/left"
        eq "spawn: verdict $verdict: only the other issue is kept" issue-6 "$(jq -r '[.[].name] | join(" ")' "$T/kept")"
        has "spawn: verdict $verdict: the report is named" "left-out issue=acme/widgets#1 claim=$claim holders=" "$(cat "$T/left")"
    done
done
gh_issue_report "$GHD" 1 1 judged
bash "$CC" read --session "$S" --tasks "$T/three.json" > "$T/out" 2> "$T/err"
eq "read: a judged fault report without its opening line: not-accepted" "not-accepted" "$(claims | jq -r '.[0].claim')"
gh_issue_report "$GHD" 1 0
bash "$CC" read --session "$S" --tasks "$T/three.json" > /dev/null 2>&1
eq "read: an accepted fault report keeps its claim, with no next" "own|" "$(claims | jq -r '.[0] | "\(.claim)|\(.next)"')"
gh_issue_text_clear "$GHD"

# Every read decided: exit 0.
jq '[.[0], .[5]]' "$T/tasks.json" > "$T/two.json"
gh_issue_claim_seq "$GHD" '{"assignees":[]}' '{"assignees":["me"]}'
: > "$GHD/calls.log"
bash "$CC" read --session "$S" --tasks "$T/two.json" > "$T/out" 2> "$T/err"
eq "read: free and own exit 0" 0 "$?"
eq "read: free and own recorded" "free own" "$(claims | jq -r '[.[].claim] | join(" ")')"
bash "$CC" spawn --session "$S" --tasks "$T/two.json" > "$T/kept" 2> "$T/left"
eq "spawn: free and own are both spawned" "issue-1 issue-6" "$(jq -r '[.[].name] | join(" ")' "$T/kept")"
eq "spawn: nothing left out" "" "$(cat "$T/left")"
# An issue the claims don't name was never checked: it isn't spawned, and
# neither is a task that waits on it.
jq '[.[0], .[5], (.[7] | .waits_on = ["issue-1"] | .vars.ISSUE_SOURCE = "plan_outline")]' "$T/tasks.json" > "$T/more.json"
jq 'map(select(.task != "issue-1"))' "$T/ctx/$S/exec_claims.json" > "$T/claims.cut" && cp "$T/claims.cut" "$T/ctx/$S/exec_claims.json"
bash "$CC" spawn --session "$S" --tasks "$T/more.json" > "$T/kept" 2> "$T/left"
eq "spawn: an issue the claims don't name is left out, with the task that waits on it" issue-6 "$(jq -r '[.[].name] | join(" ")' "$T/kept")"
has "spawn: it is named with the way forward" "left-out issue=1 claim=unread holders= next=read the claims again: claim-check.sh read --session $S --plan <the PLAN>, then spawn again" "$(cat "$T/left")"
has "spawn: the task that waits on it is named" "left-out task=issue-8 waits-on=issue-1" "$(cat "$T/left")"

# Only free and own are spawned: a claim this script doesn't know isn't.
jq '[.[0], .[5]]' "$T/tasks.json" > "$T/two.json"
printf '%s\n' '[{"task":"issue-1","issue":"acme/widgets#1","claim":"odd","holders":[],"next":"ask"},{"task":"issue-6","issue":"acme/widgets#6","claim":"free","holders":[],"next":""}]' > "$T/ctx/$S/exec_claims.json"
bash "$CC" spawn --session "$S" --tasks "$T/two.json" > "$T/kept" 2> "$T/left"
eq "spawn: a claim it doesn't know is left out" issue-6 "$(jq -r '[.[].name] | join(" ")' "$T/kept")"
has "spawn: that claim is named" "left-out issue=acme/widgets#1 claim=odd holders= next=ask" "$(cat "$T/left")"

# A plan-outline run: tasks with no GitHub issue, as plan-to-tasks.sh prints
# a single-pr PLAN's outlines and a plan/v2 PLAN's steps.
printf '%s\n' '[{"name":"o-a","vars":{"ISSUE_SOURCE":"plan_outline","ARTIFACT_PREFIX":"o-a"},"waits_on":[]},
  {"name":"step-2","vars":{"ISSUE_SOURCE":"plan_outline","ARTIFACT_PREFIX":"step-2"},"waits_on":["o-a"]}]' > "$T/outline.json"
: > "$GHD/calls.log"
bash "$CC" read --session "$S" --tasks "$T/outline.json" > "$T/out" 2> "$T/err"
eq "plan outline: read exits 0" 0 "$?"
eq "plan outline: no claim read" "" "$(cat "$GHD/calls.log")"
eq "plan outline: exec/claims.json is []" "[]" "$(claims | jq -c .)"
bash "$CC" spawn --session "$S" --tasks "$T/outline.json" > "$T/kept" 2> "$T/left"
eq "plan outline: spawn keeps every task as it was" "$(jq -cS . "$T/outline.json")" "$(jq -cS . "$T/kept")"

# The same through --plan, which runs plan-to-tasks.sh on the PLAN. Its
# outline path needs a shirabe binary; only a missing one skips this case.
PLAN="$ROOT/skills/execute/evals/fixtures/plans/PLAN-diamond-test.md"
if bash "$ROOT/skills/plan/scripts/plan-to-tasks.sh" "$PLAN" > "$T/diamond.json" 2> "$T/p2t.err"; then
    echo '"stale"' > "$T/ctx/$S/exec_claims.json"
    : > "$GHD/calls.log"
    bash "$CC" read --session "$S" --plan "$PLAN" > "$T/out" 2> "$T/err"
    eq "plan outline --plan: read exits 0" 0 "$?"
    eq "plan outline --plan: no claim read" "" "$(cat "$GHD/calls.log")"
    eq "plan outline --plan: exec/claims.json is []" "[]" "$(claims | jq -c .)"
elif grep -qF "shirabe binary not found" "$T/p2t.err"; then
    if [ "${CLAIM_CHECK_REQUIRE_SHIRABE:-}" = 1 ]; then
        bad "plan outline --plan: this run must have a shirabe binary: $(tail -1 "$T/p2t.err")"
    else
        SKIP_COUNT=$((SKIP_COUNT + 1))
        echo "SKIP: plan outline --plan: $(tail -1 "$T/p2t.err")"
    fi
else
    bad "plan outline --plan: plan-to-tasks.sh could not read the fixture: $(cat "$T/p2t.err")"
fi
bash "$CC" read --session "$S" --plan "$T/no-such-PLAN.md" > /dev/null 2> "$T/err"
eq "a PLAN plan-to-tasks.sh can't read is exit 3, never a pass" 3 "$?"

# Refusals.
rm -f "$T/ctx/$S/exec_claims.json"
bash "$CC" spawn --session "$S" --tasks "$T/tasks.json" > /dev/null 2> "$T/err"
eq "spawn with no exec/claims.json exits 3" 3 "$?"
bash "$CC" read --session "$S" > /dev/null 2>&1
eq "read with neither --plan nor --tasks is usage" 64 "$?"
bash "$CC" spawn --session "$S" --plan "$PLAN" > /dev/null 2>&1
eq "spawn with --plan is usage" 64 "$?"
bash "$CC" > /dev/null 2>&1
eq "no mode is usage" 64 "$?"

echo
echo "claim-check_test: $PASS_COUNT passed, $FAIL_COUNT failed, $SKIP_COUNT skipped"
[ "$FAIL_COUNT" -eq 0 ]
