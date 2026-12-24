#!/usr/bin/env bash
# verification-stale-run_engine_test.sh -- does a tick at verification start a
# run for the current head when the visit still holds an unread, finished run
# of an older head?
# Part of the work-on skill
#
# koto delivers a background action's finished run once per state visit: the
# next tick reports it as the action's outcome, and only the tick after that
# starts a new run (koto's src/engine/background.rs, tick). When the branch
# moves from head A to head B while verification's visit holds A's finished,
# unread run, the next tick delivers A's run and evaluates the verdict gate for
# B. B has no result and no supervisor, so the gate must not wait on it.
#
# Both cases drive the SHIPPED verification state, extracted from work-on.md at
# run time, through a real `koto next`, with the real launcher and verdict
# scripts under a plugin root of symlinks. Only the poll's timings are
# shortened, so a tick that waits on the gate returns in seconds instead of
# eight minutes.
#
#   stale: tick once at A, let A's run finish with no tick reading it, commit
#          B, tick once. That tick must start a run for B (B's head directory
#          gets run.json) and must not leave the state waiting on
#          verification_verdict with no run for B in flight.
#   current: a run finished at the current head is delivered and the verdict
#          routes on it, as before: a passing command reaches pass_counting.
#   never-starts: --start fails on every visit (a wrapper in a second plugin
#          root). Ticked at most 30 times, answering the verdict's 7 with
#          `verification_status: blocked`, the run must reach done_blocked
#          having tried --start exactly 3 times: koto restarts a failed
#          action on every visit, so the attempts are capped by the action
#          itself, and the cap is a hold with a way out, never a loop.
#
# Skips, loudly, when koto is absent (the bash 3.2 floor leg has no koto).
#
# Usage: verification-stale-run_engine_test.sh
# Exit codes: 0 all pass (or skipped), 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-fixture.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
TEMPLATE="$SKILL_DIR/koto-templates/work-on.md"
REAL_ROOT=$(cd "$SKILL_DIR/../.." && pwd)

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

[ -f "$TEMPLATE" ] || { echo "template not found: $TEMPLATE" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "jq is required to run this suite" >&2; exit 2; }
if ! command -v koto >/dev/null 2>&1; then
    suite_skip "koto is not on PATH; the engine cases did not run"
fi

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/verification-stale-run.XXXXXX") || exit 2
WORKDIR=$(cd -P "$WORKDIR" && pwd -P) || exit 2
unset XDG_STATE_HOME
STATE_ROOT="$HOME/.local/state/shirabe/verification"

# reap: stop any supervisor this suite started, then remove the work dir.
reap() {
    local lock pid
    for lock in "$STATE_ROOT"/*/*/lock; do
        [ -L "$lock" ] || continue
        pid=$(readlink "$lock" 2>/dev/null)
        case "$pid" in ''|*[!0-9]*) continue ;; esac
        case "$(ps -p "$pid" -o command= 2>/dev/null)" in
            *run-verification.sh*) kill -KILL -- "-$pid" 2>/dev/null ;;
        esac
    done
    case "${WORKDIR:-}" in */verification-stale-run.*) rm -rf "$WORKDIR" ;; esac
    return 0
}
ktg_on_exit reap

# extract_state <name>: the state's block from the template's frontmatter.
extract_state() {
    awk -v want="  $1:" '
        $0 == want { found = 1; print; next }
        found && /^  [a-zA-Z_][a-zA-Z0-9_]*:$/ { exit }
        found && /^---$/ { exit }
        found { print }
    ' "$TEMPLATE"
}

# short_poll: the block with the poll's timings shortened, nothing else.
short_poll() {
    awk '
        /^          interval_secs:/ { print "          interval_secs: 1"; next }
        /^          timeout_secs:/  { print "          timeout_secs: 60"; next }
        /^          hold_secs:/     { print "          hold_secs: 2"; next }
        { print }'
}

# A plugin root holding the real scripts; scripts/ is the real one, since
# check-verification.sh sources scripts/lib/rule-findings.sh through it.
ROOT="$WORKDIR/plugin"
mkdir -p "$ROOT/skills/work-on/scripts"
for s in "$SCRIPT_DIR"/*.sh; do
    ln -s "$s" "$ROOT/skills/work-on/scripts/$(basename "$s")"
done
ln -s "$REAL_ROOT/scripts" "$ROOT/scripts"

# The fixture: start -> the shipped verification block, every other target it
# names a stub terminal.
FIX="$WORKDIR/fixture.md"
VER=$(extract_state verification | short_poll)
[ -n "$VER" ] || { echo "verification not found in $TEMPLATE" >&2; exit 2; }
READY=$(extract_state verification_ready)
[ -n "$READY" ] || { echo "verification_ready not found in $TEMPLATE" >&2; exit 2; }
TARGETS=$(printf '%s\n%s\n' "$VER" "$READY" | awk '/^      - target:/ && $3 != "unit_ended" { print $3; if ($3 == "release_issue") print "done_blocked" }' | sort -u)
{
    printf '%s\n' '---' 'name: verification-stale-run-fixture' 'version: "1.0"' \
        'description: Fixture driving the shipped verification state.' 'initial_state: start' \
        'variables:' \
        '  ISSUE_NUMBER:' '    description: issue' '    required: false' \
        '  ISSUE_REPO:' '    description: issue repository' '    required: false' \
        '  PLUGIN_ROOT:' '    description: plugin root' '    required: false' \
        '  SHARED_BRANCH:' '    description: shared branch' '    required: false' \
        '  REVIEW_LEVEL:' '    description: review level' '    required: false' \
        '  VERIFICATION:' '    description: verification' '    required: false' \
        '    default: auto' '    values: [auto, local, hosted-ci]' \
        '  VERIFICATION_DEFERRAL_REASON:' '    description: deferral reason' '    required: false' \
        'states:' '  start:' '    transitions:' '      - target: verification'
    printf '%s\n' "$VER"
    # Exit 6 goes to verification_ready, the go point (shirabe#2485).
    printf '%s\n' "$READY"
    for t in $TARGETS; do
        case "$t" in verification|verification_ready) continue ;; esac
        # release_issue, the hand-back, passes straight to done_blocked.
        if [ "$t" = release_issue ]; then
            printf '%s\n' "  $t:" '    transitions:' '      - target: done_blocked'; continue
        fi
        printf '%s\n' "  $t:" '    terminal: true'
        if [ "$t" = done_blocked ]; then
            printf '%s\n' '    failure: true' '    accepts:' '      failure_reason:' '        type: string'
        fi
    done
    printf '%s\n' '---' '' '## start' '' 'Start.' '' '## verification' '' 'The state under test.' \
        '' '## verification_ready' '' 'The go point.'
    for t in $TARGETS; do
        case "$t" in verification|verification_ready) continue ;; esac
        printf '%s\n' '' "## $t" '' 'Stub.'
    done
} > "$FIX"
# The cut-out states name unit_ended: its shipped declarations.
unit_ended_fixture "$TEMPLATE" "$FIX" || exit 2

# The repository: main carries the map and a command that passes at once;
# feature/x changes a path the map selects. No origin remote: the launcher
# falls back to the local main.
REPO="$WORKDIR/repo"
mkdir -p "$REPO/bin" "$REPO/src" "$REPO/.claude/shirabe-extensions"
printf '%s\n' '#!/bin/sh' 'echo ok' > "$REPO/bin/ok.sh"
chmod +x "$REPO/bin/ok.sh"
jq -cn '{schema: "shirabe-verification-map/v1",
    commands: {ok: {run: ["bin/ok.sh"], timeout_secs: 60, max_procs: 16}},
    entries: [{paths: ["src/**"], commands: ["ok"]}], default: ["ok"]}' \
    > "$REPO/.claude/shirabe-extensions/verification-map.json"
echo base > "$REPO/src/a.txt"
(cd "$REPO" && git init -q -b main . && git config user.email t@example.com && git config user.name t \
    && git add -A && git commit -q -m "chore: init" && git checkout -q -b feature/x \
    && echo a >> src/a.txt && git commit -q -am "feat: head a") >/dev/null 2>&1 \
    || { echo "could not build the repository" >&2; exit 2; }

# tick <session>: one plain tick, never settled, its response on stdout.
tick() {
    (cd "$REPO" && command koto next "$1" --no-cleanup 2>/dev/null)
}

# finished <session> <head>: wait until the launcher's result for <head> is on
# disk, no supervisor of it holds its lock, and koto's runner has written its
# own result, so the run reads as finished and unread. Returns 1 on a timeout.
finished() {
    local s=$1 h=$2 n=0 sdir
    sdir=$(cd "$REPO" && koto session dir "$s" 2>/dev/null)
    while [ "$n" -lt 150 ]; do
        if [ -f "$STATE_ROOT/$s/$h/result.json" ] && [ ! -L "$STATE_ROOT/$s/$h/lock" ] \
                && ls "$sdir"/runs/*/result.json >/dev/null 2>&1; then
            sleep 1
            return 0
        fi
        sleep 0.2; n=$((n + 1))
    done
    return 1
}

init() {
    (cd "$REPO" && koto init "$1" --template "$FIX" --var PLUGIN_ROOT="$ROOT" \
        --var ISSUE_NUMBER=7 --var VERIFICATION=local) >"$WORKDIR/init-$1.out" 2>&1 \
        || { fail "koto init $1 failed: $(head -c 300 "$WORKDIR/init-$1.out")"; return 1; }
}

# --- stale: an unread run of head A, then head B ---------------------------------------

echo "--- stale: the visit holds A's finished, unread run when the branch moves to B"
S="vsr-stale-$$"
A=$(git -C "$REPO" rev-parse HEAD)
OK=1
init "$S" || OK=0
if [ "$OK" -eq 1 ]; then
    tick "$S" >/dev/null
    if finished "$S" "$A"; then
        pass "stale: the run for head A finished with no tick reading it"
    else
        OK=0
        fail "stale: the run for head A never finished (state dir holds [$(ls "$STATE_ROOT/$S" 2>/dev/null | tr '\n' ' ')])"
    fi
fi
if [ "$OK" -eq 1 ]; then
    (cd "$REPO" && echo b >> src/a.txt && git commit -q -am "feat: head b") >/dev/null 2>&1
    B=$(git -C "$REPO" rev-parse HEAD)
    RESP=$(tick "$S")
    # Exit 6 takes the run to verification_ready, which starts nothing for B
    # until the go (shirabe#2485).
    CUR=$(cd "$REPO" && koto status "$S" 2>/dev/null | jq -r '.current_state // empty' 2>/dev/null)
    if [ "$CUR" = verification_ready ] && [ ! -e "$STATE_ROOT/$S/$B" ]; then
        pass "stale: exit 6 holds the run at verification_ready with nothing started for head B"
    else
        fail "stale: after the move the run is at [$CUR] and B's folder is [$(ls "$STATE_ROOT/$S/$B" 2>/dev/null | tr '\n' ' ')], want verification_ready and none"
    fi
    RESP=$(cd "$REPO" && command koto next "$S" --with-data '{"verification_go":"go"}' --no-cleanup 2>/dev/null)
    n=0
    while [ "$n" -lt 50 ] && [ ! -f "$STATE_ROOT/$S/$B/run.json" ] && [ ! -f "$STATE_ROOT/$S/$B/result.json" ]; do
        sleep 0.2; n=$((n + 1))
    done
    if [ -f "$STATE_ROOT/$S/$B/run.json" ] || [ -f "$STATE_ROOT/$S/$B/result.json" ]; then
        pass "stale: the tick after the move started a run for head B"
    else
        fail "stale: no new run directory and no verification directory for head $B: the tick delivered A's run and never ran --start for B ($(head -c 300 <<<"$RESP"))"
    fi
    if printf '%s' "$RESP" | jq -e '[.blocking_conditions[]? | select(.name == "verification_verdict" and .status == "pending")] | length > 0' >/dev/null 2>&1 \
            && [ ! -L "$STATE_ROOT/$S/$B/lock" ] && [ ! -f "$STATE_ROOT/$S/$B/result.json" ]; then
        fail "stale: the tick waited on head B's verdict with no run for B in flight"
    else
        pass "stale: the tick did not wait on head B's verdict with no run for B in flight"
    fi
fi

# --- current: a run finished at the current head routes as before ---------------------

echo "--- current: a run finished at the current head is delivered and routes on its verdict"
S2="vsr-current-$$"
H=$(git -C "$REPO" rev-parse HEAD)
OK=1
init "$S2" || OK=0
if [ "$OK" -eq 1 ]; then
    tick "$S2" >/dev/null
    finished "$S2" "$H" || { OK=0; fail "current: the run for the current head never finished"; }
fi
if [ "$OK" -eq 1 ]; then
    RESP=$(tick "$S2")
    CUR=$(cd "$REPO" && koto status "$S2" 2>/dev/null | jq -r '.current_state // empty' 2>/dev/null)
    [ "$CUR" = pass_counting ] \
        && pass "current: the passing run at the current head routes to pass_counting" \
        || fail "current: current_state is [$CUR], want pass_counting ($(head -c 300 <<<"$RESP"))"
fi

# --- never-starts: a launcher that fails every time is capped, not looped -------------

# A second plugin root whose run-verification.sh fails --start, counting each
# try, and passes every other mode to the real script. check-verification.sh
# finds its sibling through this root, so --in-flight and --locate stay real.
echo "--- never-starts: --start fails on every visit"
ROOT_NS="$WORKDIR/plugin-ns"
STARTS="$WORKDIR/starts"
mkdir -p "$ROOT_NS/skills/work-on/scripts"
for s in "$SCRIPT_DIR"/*.sh; do
    [ "$(basename "$s")" = run-verification.sh ] && continue
    ln -s "$s" "$ROOT_NS/skills/work-on/scripts/$(basename "$s")"
done
ln -s "$REAL_ROOT/scripts" "$ROOT_NS/scripts"
printf '%s\n' '#!/usr/bin/env bash' \
    "case \"\${1:-}\" in --start) echo start >> '$STARTS'; exit 1 ;; esac" \
    "exec '$SCRIPT_DIR/run-verification.sh' \"\$@\"" > "$ROOT_NS/skills/work-on/scripts/run-verification.sh"
chmod +x "$ROOT_NS/skills/work-on/scripts/run-verification.sh"
: > "$STARTS"

# starts: how many times --start ran, after a moment for a background action.
starts() {
    sleep 1
    grep -c . "$STARTS"
}

S3="vsr-never-$$"
OK=1
(cd "$REPO" && koto init "$S3" --template "$FIX" --var PLUGIN_ROOT="$ROOT_NS" \
    --var ISSUE_NUMBER=7 --var VERIFICATION=local) >"$WORKDIR/init-$S3.out" 2>&1 \
    || { OK=0; fail "koto init $S3 failed: $(head -c 300 "$WORKDIR/init-$S3.out")"; }
if [ "$OK" -eq 1 ]; then
    # Tick, at most 30 times, until the session reaches done_blocked. A tick
    # whose verdict reads 7 (the launcher at its cap) is answered with
    # `verification_status: blocked`, which is how a run gets out. The pause
    # lets each failed attempt end, so the count is of attempts, not of ticks.
    EV="$WORKDIR/blocked.json"
    printf '%s\n' '{"verification_status":"blocked","detail":"the launcher never starts"}' > "$EV"
    i=0 CUR="" RESP=""
    while [ "$i" -lt 30 ]; do
        RESP=$(tick "$S3")
        if jq -e 'any(.blocking_conditions[]?; .name == "verification_verdict"
                    and ((.output.exit_code // .exit_code) == 7))' >/dev/null 2>&1 <<<"$RESP"; then
            RESP=$(cd "$REPO" && command koto next "$S3" --with-data @"$EV" --no-cleanup 2>/dev/null)
        fi
        CUR=$(cd "$REPO" && koto status "$S3" 2>/dev/null | jq -r '.current_state // empty' 2>/dev/null)
        [ "$CUR" = done_blocked ] && break
        sleep 0.2
        i=$((i + 1))
    done
    [ "$CUR" = done_blocked ] \
        && pass "never-starts: the run reached done_blocked through verification_status blocked" \
        || fail "never-starts: 30 ticks left current_state [$CUR], want done_blocked: the state keeps relaunching a launcher that never starts ($(head -c 300 <<<"$RESP"))"
    N=$(starts)
    [ "$N" -eq 3 ] \
        && pass "never-starts: --start was tried exactly 3 times, the cap" \
        || fail "never-starts: --start was tried $N times, want exactly 3"
fi

echo
echo "passed: $PASS_COUNT, failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
