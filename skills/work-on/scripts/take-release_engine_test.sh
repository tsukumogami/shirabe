#!/usr/bin/env bash
# take-release_engine_test.sh -- does an issue-backed /work-on run take a free
# issue before its branch and hand it back when it stops without a pull
# request, driven through real `koto next` calls?
#
# The shipped work-on.md, against a scratch plugin root holding the real
# scripts (issue-take.sh, unit-claim.sh and the claim library), with the gh
# stand-in of scripts/lib/gh-issue-testlib.sh on the session's PATH. The
# stand-in logs every call and applies an assignee write to the issue it
# answers reads from, so the read-back sees what the run wrote. The agent's
# part is played here: it runs the command the run stored, exactly.
#
#   a free issue: one `--add-assignee me`, then setup_issue_backed
#   an issue already assigned to the login: setup_issue_backed, no edit
#   a crowded take (a second account assigned at once): only the login is
#   removed, verify-release confirms, done_blocked names the other account
#   an issue held since the open: done_blocked naming the holder and next=,
#   no write and no release
#   a fault report nobody accepted: done_blocked with no write; one whose
#   verdict can't be told: the run holds at take_issue, and goes on once it is
#   accepted
#   a dropped write: done_blocked with the permission next=, through
#     release_issue, which passes at once with the login absent
#   a read-back that keeps failing: status blocked, handed back, done_blocked
#   a run that took the issue and stops blocked with no pull request: it
#   holds at release_issue until the login is removed, then done_blocked;
#   a second login's read prints claim=free and its take confirms
#   a run that found the issue its own and stops blocked: no removal
#   a run with a pull request that stops blocked: no removal
#   every case: issue edits name only the login, and nothing else is written
#   held pull requests (held-read.sh and held-release.sh stand-ins): off, no
#   held script runs; on, a free read goes on to the write, another's pull
#   request, another account or a silent claim stops at take_issue naming
#   it with no write, and a blocked run that holds a pull request closes it
#   once its login is removed
#
# The engine cases skip, loudly, when koto is absent (the bash 3.2 floor leg
# has no koto).
#
# Usage: take-release_engine_test.sh
# Exit codes: 0 all pass (or skipped), 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
REPO_ROOT=$(cd "$SKILL_DIR/../.." && pwd)
TEMPLATE="$SKILL_DIR/koto-templates/work-on.md"
. "$REPO_ROOT/scripts/lib/gh-issue-testlib.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }
finish() {
    echo
    echo "take-release_engine_test: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
}

[ -f "$TEMPLATE" ] || { echo "template not found: $TEMPLATE" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "jq is required to run this suite" >&2; exit 2; }
command -v git >/dev/null 2>&1 || { echo "git is required to run this suite" >&2; exit 2; }
if ! command -v koto >/dev/null 2>&1; then
    suite_skip "koto is not on PATH; the engine cases did not run"
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/take-release.XXXXXX") || exit 2
T=$(cd -P "$T" && pwd -P) || exit 2
cleanup() { rm -rf "$T"; return 0; }
ktg_on_exit cleanup

export KOTO_SESSIONS_BASE="$T/sessions"
mkdir -p "$KOTO_SESSIONS_BASE"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t

# The plugin root: a copy, since koto refuses a variable value with a
# character outside its allowlist, which a checkout path may hold.
ROOT="$T/root"
mkdir -p "$ROOT/skills/work-on" "$ROOT/scripts"
cp -R "$SCRIPT_DIR" "$ROOT/skills/work-on/scripts"
cp "$REPO_ROOT/scripts/unit-claim.sh" "$ROOT/scripts/"
cp -R "$REPO_ROOT/scripts/lib" "$REPO_ROOT/scripts/fault-report" "$ROOT/scripts/"

# The gh stand-in, first on PATH before any koto init: koto keeps the PATH a
# session was created with for the commands it runs.
GHD="$T/gh"
gh_issue_stand_in "$GHD"

REPO="$T/repo"
mkdir -p "$REPO"
git -C "$REPO" init -q
git -C "$REPO" commit -q --allow-empty -m init

k() { (cd "$REPO" && koto "$@"); }
N=0
# open_run [claim-facts]: a fresh issue-backed run on issue 42, its claim set
# from the facts ({} is free), walked through context_injection. SESS names it.
open_run() {
    N=$((N + 1))
    SESS="take-$N"
    rm -f "$GHD/edit.drop" "$GHD/edit.crowd"
    # The default is a variable: bash 3.2 keeps the backslash of a quoted `\}`
    # inside a ${1:-...} default, where later bashes drop it.
    local free='{}'
    gh_issue_claim "$GHD" "${1:-$free}"
    : > "$GHD/calls.log"
    k init "$SESS" --template "$TEMPLATE" --var ARTIFACT_PREFIX="issue_42_$N" --var ISSUE_NUMBER=42 \
        --var PLUGIN_ROOT="$ROOT" >/dev/null 2>"$T/init.err" || { fail "init $SESS: $(cat "$T/init.err")"; return 1; }
    submit '{"mode":"issue_backed","issue_number":"42"}'
    printf '# Issue 42\n' | k context add "$SESS" context.md >/dev/null 2>&1
    submit '{"status":"completed"}'
}
submit() { RESP=$(k next "$SESS" --no-cleanup --with-data "$1" 2>&1); }
tick() { RESP=$(k next "$SESS" --no-cleanup 2>&1); }
state() { k status "$SESS" 2>/dev/null | jq -r '.current_state // empty'; }
ctx() { k context get "$SESS" "$1" 2>/dev/null; }
# agent_runs <key>: run the command the run stored under <key>, as the
# directive says, through the stand-in.
agent_runs() { local c; c=$(ctx "$1"); [ -n "$c" ] || { fail "$SESS: no $1 stored"; return 1; }; (cd "$REPO" && $c); }
edits() { grep -c '^issue edit' "$GHD/calls.log"; }
log_has() { grep -c -- "$1" "$GHD/calls.log"; }
# only_own_writes <label>: every logged write is an issue edit naming the
# login `me`, and none is a comment, a label or another account.
only_own_writes() {
    local w bad
    w=$(gh_issue_writes "$GHD")
    bad=$(printf '%s\n' "$w" | grep -v '^$' | grep -cvE '^issue edit 42 --repo acme/widgets --(add|remove)-assignee me$')
    eq "$1: every write is an issue edit naming only the login" 0 "$bad"
}

echo "== a free issue is taken before setup =="
open_run '{}'
eq "free: the run waits at take_issue_write for the write" take_issue_write "$(state)"
eq "  ... no edit before the agent runs it" 0 "$(edits)"
eq "  ... the stored command" "gh issue edit 42 --repo acme/widgets --add-assignee me" "$(ctx work/take_write)"
agent_runs work/take_write
submit '{"write":"ran"}'
eq "free: setup_issue_backed after verify-take confirms" setup_issue_backed "$(state)"
eq "  ... exactly one --add-assignee me" 1 "$(log_has '^issue edit 42 --repo acme/widgets --add-assignee me$')"
k context exists "$SESS" failure_reason >/dev/null 2>&1
eq "  ... no failure_reason left from the read before the write" 1 $?
only_own_writes "free"

echo "== an issue already the login's own =="
open_run '{"assignees":["me"]}'
eq "own: straight to setup_issue_backed" setup_issue_backed "$(state)"
eq "  ... no gh issue edit" 0 "$(edits)"

echo "== a crowded take =="
open_run '{}'
printf 'someone-else\n' > "$GHD/edit.crowd"
agent_runs work/take_write
submit '{"write":"ran"}'
eq "crowded: the run holds at release_issue" release_issue "$(state)"
agent_runs work/release_write
tick
eq "crowded: done_blocked once the login is removed" done_blocked "$(state)"
case "$(ctx failure_reason)" in *someone-else*) pass "  ... failure_reason names the other account" ;;
    *) fail "  ... failure_reason: [$(ctx failure_reason)]" ;; esac
eq "  ... one --remove-assignee me" 1 "$(log_has '^issue edit 42 --repo acme/widgets --remove-assignee me$')"
eq "  ... someone-else is still assigned" '["someone-else"]' \
    "$(jq -c '[.data.repository.issue.assignees.nodes[].login]' "$GHD/claim.json")"
only_own_writes "crowded"

echo "== an issue held since the open =="
open_run '{"assignees":["someone-else"]}'
eq "held: done_blocked at take_issue" done_blocked "$(state)"
case "$(ctx failure_reason)" in *someone-else*"next: "*) pass "  ... failure_reason names the holder and the next= way forward" ;;
    *) fail "  ... failure_reason: [$(ctx failure_reason)]" ;; esac
eq "  ... no write and no release" "" "$(gh_issue_writes "$GHD")"

echo "== a fault report =="
for spec in '{}' '{"assignees":["me"]}'; do
    gh_issue_report "$GHD" 42 1
    open_run "$spec"
    eq "not accepted, claim $spec: done_blocked at take_issue" done_blocked "$(state)"
    eq "  ... failure_reason says who to pass it to" "take_issue: acme/widgets#42 is a fault report, a session's account of a fault in shirabe, and nobody has accepted it, so no work starts from it; pass it to the role that accepts fault reports" "$(ctx failure_reason)"
    eq "  ... no write" "" "$(gh_issue_writes "$GHD")"
    for verdict in 2 127; do
        gh_issue_report "$GHD" 42 "$verdict"
        open_run "$spec"
        eq "can't be told ($verdict), claim $spec: the run holds at take_issue" take_issue "$(state)"
        eq "  ... work/take_read says why" "next=acme/widgets#42 starts no work now: it could not be told whether it is a fault report that nobody has accepted, because GitHub or the shirabe program gave no answer; try again, and only if that stays so and it is a fault report, a session's account of a fault in shirabe, pass it to the role that accepts fault reports" "$(ctx work/take_read | tail -1)"
        eq "  ... no write" "" "$(gh_issue_writes "$GHD")"
    done
done
gh_issue_report "$GHD" 42 0
tick
eq "accepted since: the held run goes on" setup_issue_backed "$(state)"
gh_issue_text_clear "$GHD"

echo "== a free issue where the login can't assign issues =="
open_run '{"permission":"READ"}'
eq "needs assignment: done_blocked at take_issue" done_blocked "$(state)"
case "$(ctx failure_reason)" in *"can't assign issues in acme/widgets"*"assigned to @me"*) pass "  ... failure_reason says to get the issue assigned first" ;;
    *) fail "  ... failure_reason: [$(ctx failure_reason)]" ;; esac
eq "  ... no write of any kind" "" "$(gh_issue_writes "$GHD")"
open_run '{"permission":"READ","assignees":["me"]}'
eq "already assigned where the login can't assign: straight to setup_issue_backed" setup_issue_backed "$(state)"
eq "  ... no gh issue edit" 0 "$(edits)"

echo "== a dropped write =="
open_run '{}'
: > "$GHD/edit.drop"
agent_runs work/take_write
submit '{"write":"ran"}'
eq "dropped: done_blocked" done_blocked "$(state)"
case "$(ctx failure_reason)" in *collaborator*) pass "  ... failure_reason carries the permission next=" ;;
    *) fail "  ... failure_reason: [$(ctx failure_reason)]" ;; esac
eq "  ... no --remove-assignee" 0 "$(log_has 'remove-assignee')"
only_own_writes "dropped"

echo "== a read-back that keeps failing =="
open_run '{}'
agent_runs work/take_write
gh_issue_claim_fail "$GHD" "HTTP 502"
submit '{"write":"ran"}'
eq "read fails: the run holds at take_issue_write" take_issue_write "$(state)"
submit '{"status":"blocked","detail":"GitHub unreachable"}'
eq "  ... status blocked goes to release_issue, which holds while it can't read" release_issue "$(state)"
rm -f "$GHD/claim.fail"
agent_runs work/release_write
tick
eq "  ... done_blocked once the landed write is handed back" done_blocked "$(state)"
eq "  ... the blocked reason" "take_issue_write blocked: GitHub unreachable" "$(ctx failure_reason)"
eq "  ... one --remove-assignee me" 1 "$(log_has '^issue edit 42 --repo acme/widgets --remove-assignee me$')"
only_own_writes "read fails"

echo "== a run that took the issue stops blocked with no pull request =="
open_run '{}'
agent_runs work/take_write
submit '{"write":"ran"}'
submit '{"status":"blocked","detail":"cannot build"}'
eq "blocked: the run holds at release_issue while the login is assigned" release_issue "$(state)"
agent_runs work/release_write
tick
eq "blocked: done_blocked once the login is gone" done_blocked "$(state)"
eq "  ... the edge's own failure_reason is kept" "setup_issue_backed blocked: cannot build" "$(ctx failure_reason)"
(cd "$REPO" && bash "$ROOT/scripts/unit-claim.sh" verify-release --issue acme/widgets#42 --login me >/dev/null 2>&1)
eq "  ... verify-release exits 0" 0 $?
only_own_writes "blocked"
OUT=$(cd "$REPO" && bash "$ROOT/scripts/unit-claim.sh" read --issue acme/widgets#42 --login other 2>/dev/null)
eq "a second run's read after the hand-back prints claim=free" "claim=free" "$(printf '%s\n' "$OUT" | grep '^claim=')"
(cd "$REPO" && gh issue edit 42 --repo acme/widgets --add-assignee other \
    && bash "$ROOT/scripts/unit-claim.sh" verify-take --issue acme/widgets#42 --login other >/dev/null 2>&1)
eq "  ... and its take confirms with verify-take exit 0" 0 $?

echo "== a run that found the issue its own stops blocked =="
open_run '{"assignees":["me"]}'
submit '{"status":"blocked","detail":"cannot build"}'
eq "own, blocked: done_blocked with no hold" done_blocked "$(state)"
eq "  ... no --remove-assignee" 0 "$(log_has 'remove-assignee')"

echo "== a run with a pull request stops blocked =="
open_run '{}'
agent_runs work/take_write
submit '{"write":"ran"}'
printf 'https://github.com/acme/widgets/pull/9' | k context add "$SESS" pr_url >/dev/null 2>&1
submit '{"status":"blocked","detail":"ci never settled"}'
eq "with a pull request: done_blocked with no hold" done_blocked "$(state)"
eq "  ... no --remove-assignee" 0 "$(log_has 'remove-assignee')"
eq "  ... the login stays assigned" '["me"]' "$(jq -c '[.data.repository.issue.assignees.nodes[].login]' "$GHD/claim.json")"

# Held pull requests. The plugin root gains held-setting.sh, and stand-ins
# for held-read.sh and held-release.sh: read prints $HS/read.out, and both
# log their arguments to $HS/calls. Every case above ran without the setting
# script, which reads as off.
HS="$T/held"
mkdir -p "$HS" "$ROOT/skills/execute/scripts/held"
cp "$REPO_ROOT/scripts/held-setting.sh" "$ROOT/scripts/"
for s in held-read held-release; do
    printf '#!/usr/bin/env bash\necho "%s $*" >> "%s/calls"\n' "$s" "$HS" > "$ROOT/skills/execute/scripts/held/$s.sh"
done
printf 'cat "%s/read.out"\n' "$HS" >> "$ROOT/skills/execute/scripts/held/held-read.sh"
printf 'echo state=released\n' >> "$ROOT/skills/execute/scripts/held/held-release.sh"
# held_read <lines>: what the held-read stand-in prints next.
held_read() { printf '%s\n' "$@" > "$HS/read.out"; : > "$HS/calls"; }
held_calls() { grep -c -- "$1" "$HS/calls"; }

echo "== held=off: no held script runs =="
export SHIRABE_HELD_PR=off
held_read holder=free
open_run '{}'
eq "held off: the run waits at take_issue_write as before" take_issue_write "$(state)"
eq "  ... no held script ran" 0 "$(grep -c . "$HS/calls")"

export SHIRABE_HELD_PR=on
echo "== held=on: a free issue =="
held_read holder=free
open_run '{}'
eq "held free: the run waits at take_issue_write" take_issue_write "$(state)"
eq "  ... held-read ran once on the resolved issue" 1 "$(held_calls "^held-read --issue acme/widgets#42 --session $SESS$")"

echo "== held=on: another fleet's pull request holds it =="
held_read holder=other "pr=acme/widgets#7 class=cant-tell silent=no"
open_run '{}'
eq "held other: done_blocked at take_issue" done_blocked "$(state)"
case "$(ctx failure_reason)" in *"held by acme/widgets#7, and this run can't tell whether that pull request is its own"*"; next: take another issue, or a person checks acme/widgets#7"*) pass "  ... failure_reason names the pull request, says the run can't tell whose it is, and next=" ;;
    *) fail "  ... failure_reason: [$(ctx failure_reason)]" ;; esac
eq "  ... no write" "" "$(gh_issue_writes "$GHD")"

echo "== held=on: another account's pull request holds it =="
held_read holder=other "pr=acme/widgets#7 class=other silent=no"
open_run '{}'
eq "held by another account: done_blocked" done_blocked "$(state)"
case "$(ctx failure_reason)" in *"held by acme/widgets#7; next: "*) pass "  ... failure_reason doesn't say the run can't tell" ;;
    *) fail "  ... failure_reason: [$(ctx failure_reason)]" ;; esac

echo "== held=on: a silent claim of the login's own =="
held_read holder=other "pr=acme/widgets#7 class=cant-tell silent=yes"
open_run '{}'
eq "held silent, can't tell: done_blocked" done_blocked "$(state)"
case "$(ctx failure_reason)" in *"which is silent, and this run can't tell whether that pull request is its own"*"; next: a person checks acme/widgets#7"*) pass "  ... failure_reason says both" ;;
    *) fail "  ... failure_reason: [$(ctx failure_reason)]" ;; esac

echo "== held=on: assigned to another account =="
held_read holder=assigned-elsewhere
open_run '{}'
eq "held assigned elsewhere: done_blocked" done_blocked "$(state)"
case "$(ctx failure_reason)" in *"assigned to another account"*) pass "  ... failure_reason says so" ;;
    *) fail "  ... failure_reason: [$(ctx failure_reason)]" ;; esac
eq "  ... no write" "" "$(gh_issue_writes "$GHD")"

echo "== held=on: a silent claim goes to a person =="
held_read holder=other "pr=acme/widgets#7 class=other silent=yes"
open_run '{}'
eq "held silent: done_blocked" done_blocked "$(state)"
case "$(ctx failure_reason)" in *"acme/widgets#7, which is silent; next: a person checks acme/widgets#7"*) pass "  ... failure_reason names it for a person" ;;
    *) fail "  ... failure_reason: [$(ctx failure_reason)]" ;; esac
eq "  ... no write" "" "$(gh_issue_writes "$GHD")"
eq "  ... and nothing closed" 0 "$(held_calls '^held-release')"

echo "== held=on: a run that holds a pull request stops blocked =="
held_read holder=free
open_run '{}'
agent_runs work/take_write
submit '{"write":"ran"}'
printf 'acme/widgets#9' | k context add "$SESS" work/held_pr >/dev/null 2>&1
submit '{"status":"blocked","detail":"cannot build"}'
eq "held release: the run holds at release_issue" release_issue "$(state)"
eq "  ... no held release while the login is assigned" 0 "$(held_calls '^held-release')"
agent_runs work/release_write
tick
eq "held release: done_blocked once the login is gone" done_blocked "$(state)"
eq "  ... held-release closed the held pull request once" 1 "$(held_calls "^held-release --pr acme/widgets#9 --session $SESS$")"
only_own_writes "held release"

echo "== held=on: a run that yielded to the login's other session stops blocked =="
held_read holder=free
open_run '{}'
agent_runs work/take_write
submit '{"write":"ran"}'
printf yes | k context add "$SESS" work/held_keep >/dev/null 2>&1
submit '{"status":"blocked","detail":"holder=other"}'
eq "held keep: done_blocked with no hold" done_blocked "$(state)"
eq "  ... no --remove-assignee" 0 "$(log_has 'remove-assignee')"
eq "  ... the login stays assigned" '["me"]' "$(jq -c '[.data.repository.issue.assignees.nodes[].login]' "$GHD/claim.json")"
unset SHIRABE_HELD_PR

finish
