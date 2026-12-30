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
#   outdated: an auto run, with the shipped verification_plan in front, whose
#          branch moves while it waits at verification_ready (a merge of main,
#          a commit that changes nothing in the decision, one that does, one
#          that leaves nothing here). The go must start nothing, take the run
#          back through verification_plan and name both commits; the next go
#          runs only what the new plan leaves here. A plan that fits goes on as
#          before, and one that can't be read holds. These need mikefarah yq
#          v4, without which no plan leaves a command to a hosted job: they skip
#          without it, and fail when CI is set.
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

# no_test_due: the block with verification_ready's tests_due gate passing. The
# sessions here have no test-change ledger; late-test-rounds-routes_test.sh
# drives that gate with the real script.
no_test_due() {
    awk '
        /^      [a-z_]+:$/ { gate = $1 }
        gate == "tests_due:" && /^        command:/ { print "        command: \"exit 0\""; next }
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

# write_fixture <file> <first state> <state>...: a template that starts at
# `start`, goes to <first state>, holds each <state> as shipped (poll timings
# shortened), and has a stub terminal for every other target they name.
write_fixture() {
    local out=$1 first=$2 st t blocks="" targets shipped=" "
    shift 2
    for st in "$@"; do
        t=$(extract_state "$st" | short_poll | no_test_due)
        [ -n "$t" ] || { echo "$st not found in $TEMPLATE" >&2; return 1; }
        blocks="$blocks$t
"
        shipped="$shipped$st "
    done
    # release_issue, the hand-back, passes straight to done_blocked.
    targets=$(printf '%s' "$blocks" | awk '/^      - target:/ && $3 != "unit_ended" { print $3; if ($3 == "release_issue") print "done_blocked" }' | sort -u)
    {
        printf '%s\n' '---' 'name: verification-stale-run-fixture' 'version: "1.0"' \
            'description: Fixture driving the shipped verification states.' 'initial_state: start' \
            'variables:' \
            '  ISSUE_NUMBER:' '    description: issue' '    required: false' \
            '  ISSUE_REPO:' '    description: issue repository' '    required: false' \
            '  PLUGIN_ROOT:' '    description: plugin root' '    required: false' \
            '  SHARED_BRANCH:' '    description: shared branch' '    required: false' \
            '  REVIEW_LEVEL:' '    description: review level' '    required: false' \
            '  VERIFICATION:' '    description: verification' '    required: false' \
            '    default: auto' '    values: [auto, local, hosted-ci]' \
            '  VERIFICATION_DEFERRAL_REASON:' '    description: deferral reason' '    required: false' \
            'states:' '  start:' '    transitions:' "      - target: $first"
        printf '%s' "$blocks"
        for t in $targets; do
            case "$shipped" in *" $t "*) continue ;; esac
            if [ "$t" = release_issue ]; then
                printf '%s\n' "  $t:" '    transitions:' '      - target: done_blocked'; continue
            fi
            printf '%s\n' "  $t:" '    terminal: true'
            if [ "$t" = done_blocked ]; then
                printf '%s\n' '    failure: true' '    accepts:' '      failure_reason:' '        type: string'
            fi
        done
        printf '%s\n' '---' '' '## start' '' 'Start.'
        for t in "$@"; do printf '%s\n' '' "## $t" '' 'A state under test.'; done
        for t in $targets; do
            case "$shipped" in *" $t "*) continue ;; esac
            printf '%s\n' '' "## $t" '' 'Stub.'
        done
    } > "$out"
    # The cut-out states name unit_ended: its shipped declarations.
    unit_ended_fixture "$TEMPLATE" "$out"
}

# Exit 6 goes to verification_ready, the go point (shirabe#2485).
FIX="$WORKDIR/fixture.md"
write_fixture "$FIX" verification verification verification_ready || exit 2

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

# --- outdated: a plan made for another commit ------------------------------------------

# The shipped verification_plan, verification_ready and verification states
# with the real scripts, for an auto run whose plan leaves unit-a to a hosted
# job and `lo` here. The branch moves while the run waits at
# verification_ready, and then the go is given (shirabe#3199).
#
# Placing unit-a on its job reads the workflow with mikefarah yq v4.
OUTDATED=1
case "$(yq --version 2>&1)" in
    *mikefarah/yq*' version v4.'* | *mikefarah/yq*' version 4.'*) ;;
    *)
        OUTDATED=0
        # Every hosted job that runs this suite installs yq, so there its
        # absence is a broken job and not a reason to skip.
        if [ -n "${CI:-}" ]; then
            fail "the outdated-plan cases: mikefarah yq v4 is not on PATH, and CI is meant to run them"
        else
            echo "SKIP: the outdated-plan cases: mikefarah yq v4 is not on PATH, so no plan places a command on a hosted job"
        fi
        ;;
esac

OD_MAP='{"schema": "shirabe-verification-map/v1",
  "commands": {
    "unit-a": {"run": ["bin/unit-a.sh"], "timeout_secs": 60, "max_procs": 16},
    "lo": {"run": ["bin/lo.sh"], "timeout_secs": 60, "max_procs": 16, "local_only": true},
    "lo2": {"run": ["bin/lo2.sh"], "timeout_secs": 60, "max_procs": 16, "local_only": true}},
  "entries": [{"paths": ["a/**"], "commands": ["unit-a"]},
              {"paths": ["lo/**"], "commands": ["lo"]},
              {"paths": ["lo2/**"], "commands": ["lo2"]}],
  "default": ["unit-a"]}'
OD_CI='on:
  pull_request:
jobs:
  checks:
    runs-on: ubuntu-latest
    steps:
      - run: bin/unit-a.sh'

# od_repo <name>: a repository of its own with a bare origin, on a branch
# whose change selects unit-a and lo. Sets OD_REPO and OD_RAN, the file each
# command appends its name to.
od_repo() {
    local c
    OD_REPO="$WORKDIR/od-$1"
    OD_RAN="$WORKDIR/od-$1.ran"
    mkdir -p "$OD_REPO/bin" "$OD_REPO/a" "$OD_REPO/lo" "$OD_REPO/lo2" "$OD_REPO/.github/workflows" \
        "$OD_REPO/.claude/shirabe-extensions" || return 1
    for c in unit-a lo lo2; do
        printf '%s\n' '#!/bin/sh' "echo $c >> '$OD_RAN'" > "$OD_REPO/bin/$c.sh"
        chmod +x "$OD_REPO/bin/$c.sh"
    done
    printf '%s\n' "$OD_MAP" > "$OD_REPO/.claude/shirabe-extensions/verification-map.json"
    printf '%s\n' "$OD_CI" > "$OD_REPO/.github/workflows/ci.yml"
    echo base > "$OD_REPO/a/x.txt"
    echo base > "$OD_REPO/lo/x.txt"
    echo base > "$OD_REPO/lo2/x.txt"
    echo base > "$OD_REPO/top.txt"
    git init -q --bare "$WORKDIR/od-$1.git" || return 1
    (cd "$OD_REPO" && git init -q -b main . && git config user.email t@example.com && git config user.name t \
        && git add -A && git commit -q -m "chore: init" && git remote add origin "$WORKDIR/od-$1.git" \
        && git push -q origin main && git fetch -q origin && git checkout -q -b feature/x \
        && echo one >> a/x.txt && echo one >> lo/x.txt && git commit -q -am "feat: one") >/dev/null 2>&1
}

# od_commit <file> <text>: commit <text> as that file's content.
od_commit() {
    (cd "$OD_REPO" && printf '%s\n' "$2" > "$1" && git add "$1" && git commit -q -m "feat: change $1") >/dev/null 2>&1
}

# od_merge_main: main moves on its own, and the branch takes it.
od_merge_main() {
    (cd "$OD_REPO" && git checkout -q main && echo newer >> top.txt && git commit -q -am "feat: newer main" \
        && git push -q origin main && git checkout -q feature/x && git merge -q --no-edit main) >/dev/null 2>&1
}

# od_tick <session> [<evidence>]: one tick; sets RESP and CUR.
od_tick() {
    if [ $# -gt 1 ]; then
        RESP=$(cd "$OD_REPO" && command koto next "$1" --with-data "$2" --no-cleanup 2>/dev/null)
    else
        RESP=$(cd "$OD_REPO" && command koto next "$1" --no-cleanup 2>/dev/null)
    fi
    CUR=$(cd "$OD_REPO" && koto status "$1" 2>/dev/null | jq -r '.current_state // empty' 2>/dev/null)
}

# od_walk <session>: the states it entered, in order, on one line.
od_walk() {
    local d
    d=$(cd "$OD_REPO" && koto session dir "$1" 2>/dev/null)
    jq -r 'select(.type == "transitioned") | .payload.to' "$d/koto-$1.state.jsonl" 2>/dev/null | paste -s -d ' ' -
}

# od_ran: what ran, sorted, on one line.
od_ran() { sort "$OD_RAN" 2>/dev/null | paste -s -d ' ' -; }

# od_wait <session>: until the current head has a result and no supervisor.
od_wait() {
    local d n=0
    d="$STATE_ROOT/$1/$(git -C "$OD_REPO" rev-parse HEAD)"
    while [ "$n" -lt 150 ]; do
        [ -f "$d/result.json" ] && [ ! -L "$d/lock" ] && return 0
        sleep 0.2; n=$((n + 1))
    done
    return 1
}

# od_open <label> <session>: open the run; it must plan and wait for the go.
od_open() {
    if ! (cd "$OD_REPO" && koto init "$2" --template "$OD_FIX" --var PLUGIN_ROOT="$REAL_ROOT" \
            --var ISSUE_NUMBER=7) >"$WORKDIR/init-$2.out" 2>&1; then
        fail "$1: koto init failed: $(head -c 300 "$WORKDIR/init-$2.out")"
        return 1
    fi
    od_tick "$2"
    OD_PLAN=$(cd "$OD_REPO" && koto context get "$2" verification_plan 2>/dev/null)
    if [ "$CUR" = verification_ready ] \
            && [ "$(jq -r '.resolution' <<<"$OD_PLAN" 2>/dev/null)" = hosted-ci ]; then
        pass "$1: the plan resolves hosted-ci with a local-only check, and the run waits for the go"
        return 0
    fi
    fail "$1: the run is at [$CUR] with the plan [$(head -c 300 <<<"$OD_PLAN")]"
    return 1
}

# od_nothing_ran <label>: no command ran, given a moment to show itself.
od_nothing_ran() {
    sleep 2
    if [ ! -e "$OD_RAN" ]; then
        pass "$1: no check started"
    else
        fail "$1: the go started every selected check, not the plan's local-only ones: [$(od_ran)]"
    fi
}

# od_replanned <label> <session> <old head>: the go went back through the plan
# to the go point, the response says the plan was out of date and names both
# commits, and the plan in force is the current commit's.
od_replanned() {
    local now
    now=$(git -C "$OD_REPO" rev-parse HEAD)
    case "$(od_walk "$2")" in
        *"verification_ready verification_plan verification_ready") pass "$1: the go went back to verification_plan and on to the go point" ;;
        *) fail "$1: the run walked [$(od_walk "$2")]" ;;
    esac
    [ "$CUR" = verification_ready ] && pass "$1: the run waits for a new go" || fail "$1: the run is at [$CUR]"
    case "$RESP" in
        *"out of date"*) pass "$1: the response says that the plan was out of date" ;;
        *) fail "$1: nothing says that the plan is out of date ($(head -c 300 <<<"$RESP"))" ;;
    esac
    case "$RESP" in *"$3"*) pass "$1: the response names the plan's commit" ;; *) fail "$1: the response doesn't name $3" ;; esac
    case "$RESP" in *"$now"*) pass "$1: the response names the current commit" ;; *) fail "$1: the response doesn't name $now" ;; esac
    [ "$(cd "$OD_REPO" && koto context get "$2" verification_plan 2>/dev/null | jq -r .head 2>/dev/null)" = "$now" ] \
        && pass "$1: the plan in force was made at the current commit" || fail "$1: the plan in force isn't the current commit's"
}

# od_second_go <label> <session> <want>: the new go runs exactly <want>.
od_second_go() {
    od_tick "$2" '{"verification_go":"go"}'
    od_wait "$2" || fail "$1: no result after the second go ($(head -c 300 <<<"$RESP"))"
    if [ "$(od_ran)" = "$3" ]; then pass "$1: the new go ran only [$3]"; else fail "$1: the new go ran [$(od_ran)], want [$3]"; fi
}

if [ "$OUTDATED" -eq 1 ]; then
    OD_FIX="$WORKDIR/fixture-od.md"
    write_fixture "$OD_FIX" verification_plan verification_plan verification_ready verification || exit 2

    echo "--- outdated: a newer main is merged while the run waits for the go"
    S="vsr-od-merge-$$"
    if od_repo merge && od_open "merge" "$S"; then
        OLD=$(git -C "$OD_REPO" rev-parse HEAD)
        od_merge_main || fail "merge: could not merge main"
        od_tick "$S" '{"verification_go":"go"}'
        od_nothing_ran "merge"
        od_replanned "merge" "$S" "$OLD"
        od_second_go "merge" "$S" "lo"
    else
        fail "merge: the case did not run"
    fi

    echo "--- outdated: a commit that leaves the decision as it was"
    S="vsr-od-tests-$$"
    if od_repo tests && od_open "tests only" "$S"; then
        OLD=$(git -C "$OD_REPO" rev-parse HEAD)
        od_commit a/x_test.txt "a test"
        od_tick "$S" '{"verification_go":"go"}'
        od_nothing_ran "tests only"
        od_replanned "tests only" "$S" "$OLD"
        od_second_go "tests only" "$S" "lo"
    else
        fail "tests only: the case did not run"
    fi

    echo "--- outdated: a commit that changes what the plan decides"
    # lo's change is taken back and lo2 gains one: the old plan's local-only
    # check isn't selected any more, and the new plan has another.
    S="vsr-od-other-$$"
    if od_repo other && od_open "another decision" "$S"; then
        OLD=$(git -C "$OD_REPO" rev-parse HEAD)
        od_commit lo/x.txt base
        od_commit lo2/x.txt two
        od_tick "$S" '{"verification_go":"go"}'
        od_nothing_ran "another decision"
        od_replanned "another decision" "$S" "$OLD"
        od_second_go "another decision" "$S" "lo2"
    else
        fail "another decision: the case did not run"
    fi

    echo "--- outdated: the new plan leaves nothing here"
    S="vsr-od-hosted-$$"
    if od_repo hosted && od_open "all hosted" "$S"; then
        OLD=$(git -C "$OD_REPO" rev-parse HEAD)
        od_commit lo/x.txt base
        NEW=$(git -C "$OD_REPO" rev-parse HEAD)
        od_tick "$S" '{"verification_go":"go"}'
        od_nothing_ran "all hosted"
        [ "$CUR" = verification_deferred ] && pass "all hosted: the run goes on to hosted CI" \
            || fail "all hosted: the run is at [$CUR], want verification_deferred"
        # No stop at the go point shows the message, so the record keeps it.
        NOTE=$(cd "$OD_REPO" && koto context get "$S" verification_plan_outdated 2>/dev/null)
        [ "$(jq -r '"\(.plan.head) \(.current.head)"' <<<"$NOTE" 2>/dev/null)" = "$OLD $NEW" ] \
            && pass "all hosted: the run's record names both commits" \
            || fail "all hosted: verification_plan_outdated is [$NOTE], want $OLD and $NEW"
    else
        fail "all hosted: the case did not run"
    fi

    echo "--- outdated: the head moves while a finished run waits to be read"
    # verification reads 6 for the new head and sends the run to the go point,
    # which says the plan is the old head's before any go is given. The tick
    # must stop there: on through the plan it would come back to the go point,
    # which koto refuses as a cycle.
    S="vsr-od-unread-$$"
    if od_repo unread && od_open "unread run" "$S"; then
        OLD=$(git -C "$OD_REPO" rev-parse HEAD)
        od_tick "$S" '{"verification_go":"go"}'
        od_wait "$S" || fail "unread run: the first run never finished"
        sleep 2
        rm -f "$OD_RAN"
        od_commit a/x_test.txt "a test"
        od_tick "$S"
        [ "$CUR" = verification_ready ] && pass "unread run: the run stops at the go point" \
            || fail "unread run: the run is at [$CUR] ($(head -c 300 <<<"$RESP"))"
        case "$RESP" in
            *"plan is out of date"*"$OLD"*"$(git -C "$OD_REPO" rev-parse HEAD)"*) pass "unread run: the go point says that the plan is out of date and names both commits" ;;
            *) fail "unread run: the go point doesn't say so ($(head -c 300 <<<"$RESP"))" ;;
        esac
        od_tick "$S" '{"verification_go":"go"}'
        od_nothing_ran "unread run"
        od_replanned "unread run" "$S" "$OLD"
        od_second_go "unread run" "$S" "lo"
    else
        fail "unread run: the case did not run"
    fi

    echo "--- outdated: the run is given up instead"
    S="vsr-od-blocked-$$"
    if od_repo blocked && od_open "given up" "$S"; then
        od_commit a/x_test.txt "a test"
        od_tick "$S" '{"verification_go":"blocked","detail":"no turn on this host"}'
        od_nothing_ran "given up"
        [ "$CUR" = done_blocked ] && pass "given up: blocked ends the run on an old plan too" \
            || fail "given up: blocked left the run at [$CUR]"
    else
        fail "given up: the case did not run"
    fi

    echo "--- a plan that fits: the go starts its local-only checks, as before"
    S="vsr-od-fits-$$"
    if od_repo fits && od_open "fits" "$S"; then
        [ "$(jq -c '.blocking_conditions' <<<"$RESP")" = '[]' ] && pass "fits: nothing blocks at the go point" \
            || fail "fits: the go point reports $(jq -c '.blocking_conditions' <<<"$RESP" | head -c 300)"
        od_second_go "fits" "$S" "lo"
        case "$(od_walk "$S")" in
            "start verification_plan verification_ready verification"*) pass "fits: the go went straight to verification" ;;
            *) fail "fits: the run walked [$(od_walk "$S")]" ;;
        esac
    else
        fail "fits: the case did not run"
    fi

    echo "--- a plan that can't be read holds, and says so"
    S="vsr-od-broken-$$"
    if od_repo broken && od_open "unreadable" "$S"; then
        (cd "$OD_REPO" && printf 'not json\n' | koto context add "$S" verification_plan) >/dev/null 2>&1
        od_tick "$S" '{"verification_go":"go"}'
        od_nothing_ran "unreadable"
        [ "$CUR" = verification_ready ] && pass "unreadable: the run holds at verification_ready" \
            || fail "unreadable: the run is at [$CUR]"
        case "$(od_walk "$S")" in
            "start verification_plan verification_ready") pass "unreadable: it never goes back to verification_plan" ;;
            *) fail "unreadable: the run walked [$(od_walk "$S")]" ;;
        esac
        case "$RESP" in
            *"out of date"*) fail "unreadable: the response calls the plan out of date" ;;
            *"is not one JSON object"*) pass "unreadable: the response says that the plan can't be read" ;;
            *) fail "unreadable: nothing says that the plan can't be read ($(head -c 300 <<<"$RESP"))" ;;
        esac
        od_tick "$S" '{"verification_go":"blocked","detail":"the plan is broken"}'
        [ "$CUR" = done_blocked ] && pass "unreadable: blocked ends the run" || fail "unreadable: blocked left the run at [$CUR]"
    else
        fail "unreadable: the case did not run"
    fi
fi

echo
echo "passed: $PASS_COUNT, failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
