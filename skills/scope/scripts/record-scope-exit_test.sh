#!/usr/bin/env bash
# record-scope-exit_test.sh -- the result facts /scope's record states write.
#
# Usage: bash skills/scope/scripts/record-scope-exit_test.sh
#
# A koto stand-in stores each context key as a file; a gh stub serves canned
# JSON per case and logs every call. Asserts the PLAN facts per mode (the next
# command R10 and R23 name, and the PLAN path for a multi-pr plan/v2 step
# plan), the startable list on multi-pr, the PR on intent
# runs through held-own.sh, no gh call at all on a no-intent run, exit_record
# error when the lookup cannot name exactly one owned PR, and stale keys
# cleared. Needs bash, git and jq.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE="$(cd "$(dirname "$0")" && pwd)"
S="$HERE/record-scope-exit.sh"

for bin in git jq; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH"
done

T="$(mktemp -d "${TMPDIR:-/tmp}/scope-exit-test.XXXXXX")" || exit 1
T="$(cd -P "$T" && pwd -P)" || exit 1
ktg_on_exit 'case "$T" in */scope-exit-test.*) rm -rf "$T" ;; esac'
export GIT_CEILING_DIRECTORIES="$T"

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

SHIM="$T/shim"
STORE="$T/store"
mkdir -p "$SHIM" "$STORE"
export STORE
cat >"$SHIM/koto" <<'STUB'
#!/usr/bin/env bash
[ "$1" = context ] || exit 2
d="$STORE/$3"
printf '%s %s\n' "$2" "$4" >>"$STORE/.calls"
[ "$2" = add ] && [ -n "${FAIL_ADD_KEY-}" ] && [ "$4" = "$FAIL_ADD_KEY" ] && exit 1
case "$2" in
    add) mkdir -p "$d"; cat >"$d/$4" ;;
    remove) rm -f "$d/$4" ;;
    exists) [ -f "$d/$4" ] ;;
    get) cat "$d/$4" 2>/dev/null || exit 1 ;;
    *) exit 2 ;;
esac
STUB
cat >"$SHIM/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$GHF/calls"
case "$1 $2" in
    "api user") key=user ;;
    "api repos/"*) key=repo ;;
    "repo view") key=repo-view ;;
    "pr list") key=pr-list ;;
    *) echo "gh stub: unexpected: $*" >&2; exit 9 ;;
esac
rc=0; [ -f "$GHF/$key.rc" ] && rc=$(cat "$GHF/$key.rc")
[ "$rc" = 0 ] || exit "$rc"
jqf=""; prev=""
for a in "$@"; do [ "$prev" = "--jq" ] && jqf="$a"; prev="$a"; done
if [ "$key" = pr-list ]; then
    # Only the PRs on --head, as GitHub answers: a lookup under the wrong
    # branch name finds none.
    head=""; prev=""
    for a in "$@"; do [ "$prev" = "--head" ] && head="$a"; prev="$a"; done
    jq -c --arg h "$head" '[.[] | select(.headRefName == $h)]' "$GHF/pr-list.json" >"$GHF/pr-list-head.json"
    key=pr-list-head
fi
if [ -n "$jqf" ]; then jq -r "$jqf" "$GHF/$key.json"; else cat "$GHF/$key.json"; fi
STUB
chmod +x "$SHIM/koto" "$SHIM/gh"

R="$T/repo"
git -C "$T" init -q repo
git -C "$R" checkout -q -b docs/topic
mkdir -p "$R/docs/plans"

URL="https://github.com/acme/widgets/pull/5"
N=0
GHF=""
fixture() { # fixture <pr-list-json>
    N=$((N + 1)); GHF="$T/gh$N"; mkdir -p "$GHF"
    printf '{"login":"me"}' >"$GHF/user.json"
    printf '{"default_branch":"main"}' >"$GHF/repo.json"
    printf '{"nameWithOwner":"acme/widgets"}' >"$GHF/repo-view.json"
    printf '%s' "$1" >"$GHF/pr-list.json"
    : >"$GHF/calls"
}
pr() { # pr <url> <cross> <author>
    printf '{"number":%s,"url":"%s","state":"OPEN","isCrossRepository":%s,"author":{"login":"%s"},"baseRefName":"main","headRefName":"docs/topic"}' "${1##*/}" "$1" "$2" "$3"
}
plan() { # plan <mode>
    cat >"$R/docs/plans/PLAN-topic.md" <<EOF
---
schema: plan/v1
status: Active
execution_mode: $1
---

# PLAN: topic

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#21: feat: b](#issue-21) | [#20](#issue-20) | simple |
| [#20: feat: a](#issue-20) | None | simple |
| [#22: feat: c](#issue-22) | None | simple |
EOF
}
run() { # run <session> <intent> <stage> -- the session names no fleet, so the setting decides
    mkdir -p "$STORE/$1"
    (cd "$R" && PATH="$SHIM:$PATH" GHF="$GHF" bash "$S" --session "$1" --topic topic --intent "$2" --stage "$3" >/dev/null 2>"$T/err")
    RC=$?
}
key() { cat "$STORE/$1/$2" 2>/dev/null; }
has() { [ -f "$STORE/$1/$2" ]; }

echo "== the PLAN facts, by mode =="
for mode in single-pr coordinated; do
    plan "$mode"; fixture "[]"
    run "r-$mode" none resume
    eq "$mode: exit 0" "0" "$RC"
    eq "$mode: plan_path" "docs/plans/PLAN-topic.md" "$(key "r-$mode" plan_path)"
    eq "$mode: plan_execution_mode" "$mode" "$(key "r-$mode" plan_execution_mode)"
    eq "$mode: next is /execute on the PLAN" "/execute docs/plans/PLAN-topic.md" "$(key "r-$mode" next)"
    eq "$mode: no startable list" "" "$(key "r-$mode" startable)"
done
plan multi-pr; fixture "[]"
run r-multi none resume
eq "multi-pr: next is /work-on the first startable item" "/work-on #20" "$(key r-multi next)"
eq "multi-pr: startable lists the roots in PLAN order" "#20 feat: a
#22 feat: c" "$(key r-multi startable)"
if has r-multi pr || has r-multi exit_record; then bad "the resume stage writes no pr or exit_record"; else ok "the resume stage writes no pr or exit_record"; fi
eq "the resume stage makes no gh call" "" "$(cat "$GHF/calls")"

cat >"$R/docs/plans/PLAN-topic.md" <<'EOF'
---
schema: plan/v2
status: Active
execution_mode: multi-pr
step_count: 2
---

# PLAN: topic

## Steps

### Step 1: greet prints a fixed greeting

**Goal**: g.

**Acceptance Criteria**:

- [ ] c.

**Check**: run it.

**Dependencies**: None

### Step 2: greet reads a config file

One line naming the behaviour.
EOF
fixture "[]"
run r-multi-v2 none resume
eq "multi-pr plan/v2: exit 0" "0" "$RC"
eq "multi-pr plan/v2: next is /work-on the PLAN path, not a step number" "/work-on docs/plans/PLAN-topic.md" "$(key r-multi-v2 next)"
eq "multi-pr plan/v2: plan_execution_mode" "multi-pr" "$(key r-multi-v2 plan_execution_mode)"

rm -f "$R/docs/plans/PLAN-topic.md"; fixture "[]"
run r-noplan none resume
eq "no PLAN: plan_path empty but present" "yes|" "$(has r-noplan plan_path && echo yes)|$(key r-noplan plan_path)"
eq "no PLAN: next empty" "" "$(key r-noplan next)"

echo "== exit stage, no intent =="
plan single-pr; fixture "[$(pr "$URL" false me)]"
run x-none none exit
eq "no intent: exit_record ok" "ok" "$(key x-none exit_record)"
eq "no intent: pr empty" "yes|" "$(has x-none pr && echo yes)|$(key x-none pr)"
eq "no intent: no wip_paths key written" "no" "$(has x-none wip_paths && echo yes || echo no)"
eq "no intent: no gh call" "" "$(cat "$GHF/calls")"

echo "== exit stage, intent =="
fixture "[$(pr "$URL" false me)]"
run x-one continue exit
eq "one owned PR: pr" "$URL" "$(key x-one pr)"
eq "one owned PR: exit_record ok" "ok" "$(key x-one exit_record)"
eq "one owned PR: no wip_paths key written" "no" "$(has x-one wip_paths && echo yes || echo no)"
if grep -q -- '--state open' "$GHF/calls"; then ok "the lookup is held-own.sh --state open"; else bad "the lookup is held-own.sh --state open" "$(cat "$GHF/calls")"; fi
if grep -E '^pr (create|edit|merge)' "$GHF/calls" >/dev/null; then bad "no GitHub write"; else ok "no GitHub write"; fi

fixture "[$(pr "https://github.com/fork/widgets/pull/9" true me)]"
run x-foreign stop exit
eq "a foreign-only branch: exit_record error" "error" "$(key x-foreign exit_record)"
eq "a foreign-only branch: no foreign URL" "" "$(key x-foreign pr)"

fixture "[$(pr "$URL" false me),$(pr "https://github.com/acme/widgets/pull/6" false me)]"
run x-several continue exit
eq "several owned PRs: exit_record error" "error" "$(key x-several exit_record)"

# held=on: the login's PR is not in a fleet's record, so the fleet can't tell
# it is its own. No URL is recorded and held-own.sh's next= line is relayed.
fixture "[$(pr "$URL" false me)]"
SHIRABE_HELD_PR=on run x-cant-tell continue exit
eq "held=on, can't tell: exit_record error" "error" "$(key x-cant-tell exit_record)"
eq "held=on, can't tell: no URL recorded" "" "$(key x-cant-tell pr)"
if grep -q '^next=' "$T/err"; then ok "held=on, can't tell: next= relayed on stderr"; else bad "held=on, can't tell: next= relayed on stderr" "$(cat "$T/err")"; fi
if grep -E '^pr (create|edit|merge)' "$GHF/calls" >/dev/null; then bad "held=on, can't tell: no GitHub write"; else ok "held=on, can't tell: no GitHub write"; fi

fixture "[]"; echo 1 >"$GHF/pr-list.rc"
run x-fail continue exit
eq "a failed read: exit_record error" "error" "$(key x-fail exit_record)"
eq "a failed read still exits 0" "0" "$RC"

echo "== a niwa worktree: local session/<hex>, pushed as docs/<topic> =="
# publish-scoping-pr.sh pushes a session/ branch as docs/<topic> and opens the
# PR there, leaving the local name alone, so the lookup is on the pushed name.
git -C "$R" symbolic-ref HEAD refs/heads/session/0a1b2c3d
for intent in continue stop; do
    fixture "[$(pr "$URL" false me)]"
    run "x-session-$intent" "$intent" exit
    if [ "$(key "x-session-$intent" exit_record)" = ok ]; then
        ok "session/ branch, intent $intent: exit_record ok"
    else
        bad "session/ branch, intent $intent: exit_record ok" "$(cat "$T/err")"
    fi
    eq "session/ branch, intent $intent: the PR on the pushed branch" "$URL" "$(key "x-session-$intent" pr)"
    if grep -q -- '--head docs/topic ' "$GHF/calls"; then ok "session/ branch, intent $intent: the lookup names docs/topic"; else bad "session/ branch, intent $intent: the lookup names docs/topic" "$(cat "$GHF/calls")"; fi
done
fixture "[]"
run x-session-none continue exit
eq "session/ branch with no PR: exit_record error" "error" "$(key x-session-none exit_record)"
git -C "$R" symbolic-ref HEAD refs/heads/docs/topic

echo "== stale keys are cleared =="
rm -f "$R/docs/plans/PLAN-topic.md"
mkdir -p "$STORE/x-stale"
printf '/execute docs/plans/PLAN-old.md' >"$STORE/x-stale/next"
printf 'coordinated' >"$STORE/x-stale/plan_execution_mode"
printf '%s' "$URL" >"$STORE/x-stale/pr"
fixture "[]"
run x-stale none exit
eq "a stale next is cleared" "" "$(key x-stale next)"
eq "a stale mode is cleared" "" "$(key x-stale plan_execution_mode)"
eq "a stale pr is cleared" "" "$(key x-stale pr)"

echo "== the record stays inside koto's action limit =="
calls() { # calls <verb-regex> -- koto context calls logged since the last reset
    grep -c -E "^($1) " "$STORE/.calls"
}
plan multi-pr; fixture "[]"; : >"$STORE/.calls"
run c-resume none resume
n=$(calls 'add|remove|exists|get|list')
if [ "$n" -le 4 ]; then ok "the resume stage makes at most four koto context calls"; else bad "the resume stage makes at most four koto context calls" "made $n koto context calls, one after another"; fi
eq "the resume stage makes no remove" "0" "$(calls remove)"

fixture "[]"; : >"$STORE/.calls"
run c-exit none exit
n=$(calls 'add|remove|exists|get|list')
if [ "$n" -le 7 ]; then ok "the no-intent exit stage makes at most seven koto context calls"; else bad "the no-intent exit stage makes at most seven koto context calls" "made $n koto context calls, one after another"; fi
eq "the exit stage removes exit_record and nothing else" "remove exit_record" "$(grep '^remove ' "$STORE/.calls")"

fixture "[$(pr "$URL" false me)]"; : >"$STORE/.calls"
run c-intent continue exit
n=$(calls 'add|remove|exists|get|list')
if [ "$n" -le 9 ]; then ok "the intent exit stage makes at most nine koto context calls"; else bad "the intent exit stage makes at most nine koto context calls" "made $n koto context calls, one after another"; fi
eq "the intent exit stage records the owned PR" "$URL" "$(key c-intent pr)"
eq "the intent exit stage removes exit_record and nothing else" "remove exit_record" "$(grep '^remove ' "$STORE/.calls")"

mkdir -p "$STORE/c-fail"
printf 'ok' >"$STORE/c-fail/exit_record"
fixture "[]"
export FAIL_ADD_KEY=next
run c-fail none exit
unset FAIL_ADD_KEY
eq "an exit run whose add fails exits 66" "66" "$RC"
eq "a failed exit run leaves no earlier exit_record" "no" "$(has c-fail exit_record && echo yes || echo no)"

echo "== usage =="
(cd "$R" && PATH="$SHIM:$PATH" GHF="$GHF" bash "$S" --session u --topic topic --intent maybe --stage exit >/dev/null 2>&1); RC=$?
eq "an intent outside the set is a usage error" "64" "$RC"

echo
echo "passed: $PASS   failed: $FAIL"
[ "$FAIL" -eq 0 ]
