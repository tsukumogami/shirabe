#!/usr/bin/env bash
# red-first-routes_test.sh -- a fix run starts red, routed through the shipped
# work-on.md by a real koto
# Part of the work-on skill
#
# fix-kind_test.sh and red-first_test.sh pin the two scripts against a koto
# stand-in. This suite drives the template that ships, in the design's
# walkthrough repository: greet.sh prints `Hello, <name>!`, tests/run.sh runs
# every tests/*_test.sh, the verification map's default runs tests/run.sh, and
# issue 1, labelled `bug`, says `./greet.sh ''` should print
# `error: name required`. gh is a stand-in that serves the fixture's issues.
#
#   the declarations  UNIT_KIND (rebindable, change or fix) and FIX_REPORT;
#                     the probe's states go to fix_determination, which
#                     routes on its kind_route gate: exit 0 (a change) to
#                     implementation, exit 3 (a fix) to reproduce; reproduce
#                     leaves only on red_recorded; verification's
#                     exit 0 and verification_deferred go to pass_counting,
#                     which reaches finalization only on fix_green and
#                     tests_counted
#   a fix             issue 1: recorded as a fix from label:bug, and out of
#                     fix_determination to reproduce in the tick that entered
#                     it; held at reproduce with no red, never reaching
#                     implementation;
#                     after `red-first.sh red` the red's base is impl_base and
#                     its output tail holds the marker; after implementing and
#                     passing local verification it is held at pass_counting
#                     until `red-first.sh green` records exit 0 at HEAD, then
#                     reaches finalization
#   a change          issue 2, labelled `enhancement`: through
#                     fix_determination to implementation in the tick that
#                     entered it, never reproduce, no red or
#                     green record, and through pass_counting (by a deferral
#                     to hosted CI) to finalization with nothing to record
#   no withdrawal     fix-kind.sh withdraw on the fix exits 1 naming label:bug
#   a hand rebind     UNIT_KIND rebound to change at analysis, before the run
#                     enters fix_determination, holds it there, kind_unchanged naming
#                     both; `fix-kind.sh declare` puts it back
#   blocked           an issue that became a fault report nobody accepted, or
#                     can't be read, after a kind was recorded: held at
#                     fix_determination, and blocked ends the run instead of
#                     routing on the recorded kind; a plan's child too
#   a step's report   issue 3 has no label and FIX_REPORT set: a fix from the
#                     step, whose red is refused for a passage from the issue
#                     body and recorded for one from the Fixes line
#   observations      a fix recorded by a before- and after-observation stays
#                     held at pass_counting, the gate saying the pair is not
#                     counted (no panel judged it)
#
# The runs that answer issue_type with task start with ISSUE_TYPE=task, the
# hint that answer goes with: a code hint over a diff that touches greet.sh
# takes the code route on entry (code_route), with nothing asked.
#
# Usage: red-first-routes_test.sh
#
# Exit codes:
#   0 -- all cases pass, or koto is absent and the engine cases skipped
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-view.sh" || exit 1
# verification's launcher is a koto background action: one tick starts it and
# a later one reads it. The cases here ask where a tick leads, so koto next
# settles a running action before it answers (the guard's header).
ktg_settle_background

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
TEMPLATE="$SKILL_DIR/koto-templates/work-on.md"
PLUGIN_ROOT=$(cd "$SKILL_DIR/../.." && pwd)

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq  >/dev/null 2>&1 || suite_skip "jq not on PATH -- no case ran"
command -v git >/dev/null 2>&1 || suite_skip "git not on PATH -- no case ran"
command -v koto >/dev/null 2>&1 || suite_skip "koto not on PATH -- engine cases did not run"
[ -f "$TEMPLATE" ] || { echo "FAIL: template not found at $TEMPLATE" >&2; exit 1; }

WORKDIR=$(mktemp -d) || exit 1
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
mkdir -p "$HOME"
unset KOTO_DECIDER KOTO_DECIDER_API_KEY KOTO_DECIDER_ENDPOINT
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
# koto validates a variable value against ^[a-zA-Z0-9._/:@+ \-]*$; a checkout
# under a directory outside it is reached through a symlink.
case "$PLUGIN_ROOT" in
    *[!a-zA-Z0-9._/:@+\ -]*)
        ln -s "$PLUGIN_ROOT" "$WORKDIR/plugin"
        PLUGIN_ROOT="$WORKDIR/plugin"
        ;;
esac
FK="$PLUGIN_ROOT/skills/work-on/scripts/fix-kind.sh"
RF="$PLUGIN_ROOT/skills/work-on/scripts/red-first.sh"

# gh: `issue view <n> ... --json ...` prints <issues>/<n>.json. The directory
# is written into the stand-in, since koto passes a gate or action command only
# an allowlisted environment.
GH_ISSUES="$WORKDIR/issues"
mkdir -p "$WORKDIR/bin" "$GH_ISSUES"
# take_issue's claim read (`gh api ...`) goes to the shared stand-in, which
# answers with an issue the login `me` already holds, so the walk takes it
# with no write.
. "$PLUGIN_ROOT/scripts/lib/gh-issue-testlib.sh"
# red-first.sh starts nothing on a busy machine: a limit no load reaches, and
# a lock of this suite's own.
export SHIRABE_SUITE_LOAD_LIMIT=100000 XDG_STATE_HOME="$WORKDIR/state"
_path=$PATH
gh_issue_stand_in "$WORKDIR/claimgh"
PATH=$_path
{
    echo '#!/usr/bin/env bash'
    printf '[ "$1" = api ] && exec "%s/gh" "$@"\n' "$WORKDIR/claimgh"
    echo '[ "$1 $2" = "issue view" ] || { echo "gh stand-in: unsupported $*" >&2; exit 1; }'
    printf 'f="%s/$3.json"\n' "$GH_ISSUES"
    echo '[ -f "$f" ] || { echo "gh stand-in: no issue $3" >&2; exit 1; }'
    echo 'cat "$f"'
} > "$WORKDIR/bin/gh"
chmod +x "$WORKDIR/bin/gh"
export PATH="$WORKDIR/bin:$PATH"

REPORT="Running \`./greet.sh ''\` prints \`Hello, !\` instead of \`error: name required\`."
MARKER="error: name required"
jq -n --arg b "$REPORT" '{title: "An issue", body: $b, comments: [], labels: [{name: "bug"}]}' > "$GH_ISSUES/1.json"
jq -n '{title: "An issue", body: "Add a --shout flag that prints the greeting in capitals.", comments: [], labels: [{name: "enhancement"}]}' > "$GH_ISSUES/2.json"
jq -n '{title: "An issue", body: "Tidy up greet.sh.", comments: [], labels: []}' > "$GH_ISSUES/3.json"
FIXES="greet.sh prints Hello for an empty name instead of error: name required"

# ==============================================================================
echo "--- the declarations"

COMPILED=$(koto template compile "$TEMPLATE" 2>"$WORKDIR/compile.err" | tail -n 1)
[ -f "$COMPILED" ] && pass "work-on.md compiles" || { fail "work-on.md does not compile: $(cat "$WORKDIR/compile.err")"; COMPILED=/dev/null; }
# The checks below read it without its edges to unit_ended.
unit_ended_view "$COMPILED" > "$WORKDIR/view.json" || fail "work-on.md has no view without its unit_ended edges"
COMPILED="$WORKDIR/view.json"
q() { jq -r "$1" "$COMPILED" 2>/dev/null; }
[ "$(q '"\(.variables.UNIT_KIND.rebind)|\(.variables.UNIT_KIND.pattern)"')" = 'true|^(change|fix)?$' ] \
    && pass "UNIT_KIND is rebindable, change or fix" || fail "UNIT_KIND is [$(q '.variables.UNIT_KIND')]"
[ "$(q '.variables.FIX_REPORT.rebind // false')" = false ] && pass "FIX_REPORT is not rebindable" || fail "FIX_REPORT is rebindable"
[ "$(q '[.states.probe_draw.transitions[], .states.probe_arm_near.transitions[], .states.probe_arm_far.transitions[], .states.probe_arm_far_redeliver.transitions[] | .target | select(startswith("probe_arm_") | not)] | unique | join(",")')" = fix_determination ] \
    && pass "the probe's states go to fix_determination" || fail "the probe's states go to [$(q '[.states.probe_draw.transitions[].target] | join(",")')]"
[ "$(q '[.states.fix_determination.transitions[] | select(.target != "release_issue") | "\(.when | to_entries | map("\(.key)=\(.value)") | join("+"))>\(.target)"] | join(",")')" = "gates.kind_route.exit_code=0>implementation,gates.kind_route.exit_code=3>reproduce" ] \
    && pass "fix_determination: kind_route 0 (a change) to implementation, 3 (a fix) to reproduce" || fail "fix_determination routes [$(q '.states.fix_determination.transitions')]"
case "$(q '.states.fix_determination.gates.kind_route.command')" in *'fix-kind.sh" kind '*'--exit --current "{{UNIT_KIND}}"'*) pass "kind_route runs fix-kind.sh kind --exit --current UNIT_KIND" ;; *) fail "kind_route is [$(q '.states.fix_determination.gates.kind_route')]" ;; esac
[ "$(q '[.states.fix_determination.transitions[] | select(.target == "release_issue") | .when["gates.kind_route.exit_code"]] | sort | map(tostring) | join(",")')" = "1,2,4,5,66" ] \
    && pass "fix_determination stops only when kind_route held (1, 2, 4, 66) or read blocked (5)" || fail "fix_determination's release_issue edges (stops, by way of the hand-back) are [$(q '[.states.fix_determination.transitions[] | select(.target == "release_issue") | .when]')]"
case "$(q '.states.fix_determination.default_action.command')" in *"fix-kind.sh\" resolve"*) pass "fix_determination's action is fix-kind.sh resolve" ;; *) fail "fix_determination's action is [$(q '.states.fix_determination.default_action.command')]" ;; esac
[ "$(q '[.states.reproduce.transitions[] | select(.target == "implementation") | .when | keys | join("+")] | join(",")')" = "gates.red_recorded.exit_code" ] \
    && pass "reproduce reaches implementation only on red_recorded" || fail "reproduce's edges to implementation are [$(q '.states.reproduce.transitions')]"
[ "$(q '[.states.verification.transitions[] | select(.when["gates.verification_verdict.exit_code"] == 0) | .target] | join(",")')" = pass_counting ] \
    && pass "verification's exit 0 goes to pass_counting" || fail "verification's exit 0 goes elsewhere"
[ "$(q '[.states.verification_deferred.transitions[] | select(.when["vars.VERIFICATION_DEFERRAL_REASON"].is_set == true) | .target] | join(",")')" = pass_counting ] \
    && pass "a deferral goes to pass_counting" || fail "a deferral goes elsewhere"
[ "$(q '[.states | to_entries[] | .key as $s | .value.transitions[]? | select(.target == "finalization") | $s] | unique | join(",")')" = pass_counting ] \
    && pass "only pass_counting reaches finalization" || fail "finalization is reached from [$(q '[.states | to_entries[] | .key as $s | .value.transitions[]? | select(.target == "finalization") | $s] | unique | join(",")')]"
[ "$(q '[.states.pass_counting.transitions[] | select(.target == "finalization") | .when | keys | join("+")] | join(",")')" = "gates.fix_green.exit_code+gates.tests_counted.exit_code" ] \
    && pass "pass_counting reaches finalization only on fix_green and tests_counted" || fail "pass_counting's edges are [$(q '.states.pass_counting.transitions')]"

# ==============================================================================
# The repository.
REPO="$WORKDIR/repo"
mkdir -p "$REPO/tests" "$REPO/.claude/shirabe-extensions"
cd "$REPO" || exit 1
git init -q -b main .
cat > greet.sh <<'EOF'
#!/bin/sh
echo "Hello, $1!"
EOF
cat > tests/run.sh <<'EOF'
#!/bin/sh
# Runs every tests/*_test.sh; non-zero when any fails.
rc=0
for t in tests/*_test.sh; do
    [ -e "$t" ] || continue
    sh "$t" || rc=1
done
exit $rc
EOF
cat > tests/greet_test.sh <<'EOF'
#!/bin/sh
out=$(./greet.sh World)
[ "$out" = "Hello, World!" ] || { echo "expected Hello, World! got $out"; exit 1; }
EOF
printf '# greet\n\n## Repo Visibility: Private\n' > CLAUDE.md
printf '%s\n' '{"schema":"shirabe-verification-map/v1","commands":{"tests":{"run":["sh","tests/run.sh"]}},"entries":[],"default":["tests"]}' \
    > .claude/shirabe-extensions/verification-map.json
chmod +x greet.sh tests/run.sh tests/greet_test.sh
git add -A
git commit -q -m init
MAIN=$(git rev-parse main)

RESP=""
STATE=""
tick() {
    if [ -n "${2:-}" ]; then
        RESP=$(koto next "$1" --with-data "$2" --no-cleanup 2>/dev/null)
    else
        RESP=$(koto next "$1" --no-cleanup 2>/dev/null)
    fi
    STATE=$(koto status "$1" 2>/dev/null | jq -r '.current_state // empty')
}
visits() {
    jq -s --arg st "$2" '[.[] | select(.type == "transitioned" and .payload.to == $st)] | length' \
        "$HOME/.koto/sessions/$1/koto-$1.state.jsonl" 2>/dev/null
}
# left <session> <from> <to>: transitions from <from> to <to>.
left() {
    jq -s --arg f "$2" --arg t "$3" '[.[] | select(.type == "transitioned" and .payload.from == $f and .payload.to == $t)] | length' \
        "$HOME/.koto/sessions/$1/koto-$1.state.jsonl" 2>/dev/null
}
expect_state() { [ "$STATE" = "$2" ] && pass "$1: at $2" || fail "$1: at [$STATE], expected $2"; }
# gate_stdout <gate>: what the gate printed in the last response.
gate_stdout() {
    printf '%s' "$RESP" | jq -r --arg g "$1" '.blocking_conditions[]? | select(.name == $g) | .failure.captured.stdout // ""'
}

# walk_to_analysis <session> <issue> [<more init vars>...]: a branch off main
# and a session walked to analysis, its plan stored but not yet submitted.
walk_to_analysis() {
    local s=$1 n=$2
    shift 2
    git checkout -q main
    git checkout -q -b "case-$s"
    koto init "$s" --template "$TEMPLATE" --var ARTIFACT_PREFIX="issue_$n" --var ISSUE_NUMBER="$n" \
        --var PLUGIN_ROOT="$PLUGIN_ROOT" "$@" >/dev/null 2>"$WORKDIR/init.err" \
        || { fail "$s: koto init failed: $(cat "$WORKDIR/init.err")"; return 1; }
    tick "$s" "{\"mode\":\"issue_backed\",\"issue_number\":\"$n\"}"
    tick "$s" '{"status":"override"}'
    tick "$s" '{"status":"override"}'
    printf '# Issue %s\n\n## Acceptance Criteria\n\n- [ ] it works\n' "$n" | koto context add "$s" context.md >/dev/null 2>&1
    printf 'plan\n' | koto context add "$s" plan.md >/dev/null 2>&1
    [ "$STATE" = analysis ] || { fail "$s: walked to [$STATE], not analysis"; return 1; }
    return 0
}
# walk <session> <issue> [<more init vars>...]: walk_to_analysis, then
# plan_ready, whose tick runs through fix_determination: the run is at
# reproduce or implementation after it, with no level submitted.
walk() {
    walk_to_analysis "$@" || return 1
    tick "$1" '{"plan_outcome":"plan_ready"}'
    return 0
}

# settle_verification <session>: gives the go at verification_ready, then
# ticks while the run waits on verification.
settle_verification() {
    local i=0
    [ "$STATE" = verification_ready ] && tick "$1" '{"verification_go":"go"}'
    while [ "$STATE" = verification ] && [ "$i" -lt 12 ]; do
        tick "$1"
        i=$((i + 1))
    done
}

# ==============================================================================
echo "--- a fix: label:bug, held at reproduce, red on the base, held at pass_counting until green"

S=rf_fix
if walk "$S" 1 --var ISSUE_TYPE=task; then
    expect_state "the plan_ready tick routes the fix" reproduce
    [ "$(visits "$S" fix_determination)|$(left "$S" fix_determination reproduce)" = "1|1" ] \
        && pass "fix_determination was entered and left in that tick" \
        || fail "fix_determination visits [$(visits "$S" fix_determination)], left to reproduce [$(left "$S" fix_determination reproduce)]"
    [ "$(koto context get "$S" fix_kind.jsonl 2>/dev/null | jq -r '"\(.kind)|\(.source)"')" = "fix|label:bug" ] \
        && pass "the unit is recorded as a fix with source label:bug" \
        || fail "fix_kind.jsonl is [$(koto context get "$S" fix_kind.jsonl 2>/dev/null)]"
    [ "$(koto context get "$S" fix_report.txt 2>/dev/null)" = "$REPORT" ] && pass "the issue body is stored as the report" \
        || fail "fix_report.txt is [$(koto context get "$S" fix_report.txt 2>/dev/null)]"
    tick "$S"
    expect_state "with no red recorded, the run is held" reproduce
    case "$(gate_stdout red_recorded)" in *red-first/no-red*) pass "red_recorded holds with finding red-first/no-red" ;; *) fail "red_recorded printed [$(gate_stdout red_recorded)]" ;; esac
    [ "$(visits "$S" implementation)" = 0 ] && pass "implementation is never reached without a red" || fail "implementation was entered"

    "$FK" withdraw "$S" --reason "not a bug" > "$WORKDIR/withdraw.out" 2>&1
    RC=$?
    [ "$RC" = 1 ] && grep -q 'refused: .*(source label:bug)' "$WORKDIR/withdraw.out" \
        && pass "a withdrawal exits 1 with a refused: line naming label:bug" \
        || fail "withdraw exited $RC: $(cat "$WORKDIR/withdraw.out")"
    [ "$("$FK" kind "$S")" = fix ] && pass "after a withdrawal the unit is still a fix" || fail "the unit is [$("$FK" kind "$S")]"

    cat > tests/empty_name_test.sh <<'EOF'
#!/bin/sh
out=$(./greet.sh '' 2>&1)
[ "$out" = "error: name required" ] || { echo "expected error: name required, got $out"; exit 1; }
EOF
    git add tests/empty_name_test.sh
    git commit -q -m "test: reproduce the empty name"
    printf '%s' "Running \`./greet.sh ''\` prints \`Hello, !\` instead of \`error: name required\`" > "$WORKDIR/passage"
    "$RF" red "$S" --marker "$MARKER" --passage-file "$WORKDIR/passage" -- sh tests/run.sh > "$WORKDIR/red.out" 2>&1 \
        && pass "the red is recorded" || fail "red-first.sh red failed: $(cat "$WORKDIR/red.out")"
    REC=$(koto context get "$S" red_first.json 2>/dev/null)
    IMPL_BASE=$(koto context get "$S" impl_base 2>/dev/null | tr -d '[:space:]')
    [ -n "$IMPL_BASE" ] && [ "$(printf '%s' "$REC" | jq -r .red.base)" = "$IMPL_BASE" ] \
        && pass "the red's base equals impl_base" || fail "the red's base is [$(printf '%s' "$REC" | jq -r .red.base)], impl_base [$IMPL_BASE]"
    case "$(printf '%s' "$REC" | jq -r .red.output_tail)" in *"$MARKER"*) pass "the red's output tail holds the marker" ;; *) fail "the red's tail is [$(printf '%s' "$REC" | jq -r .red.output_tail)]" ;; esac
    [ "$(printf '%s' "$REC" | jq -r '.red.exit != 0')" = true ] && pass "the red's exit is non-zero" || fail "the red's exit is 0"
    tick "$S"
    expect_state "with a red recorded" implementation

    cat > greet.sh <<'EOF'
#!/bin/sh
[ -n "$1" ] || { echo "error: name required"; exit 1; }
echo "Hello, $1!"
EOF
    git commit -q -am "fix: refuse an empty name"
    tick "$S" '{"implementation_status":"complete","local_suites":"left_to_verification"}'
    expect_state "after implementation" issue_type_routing
    tick "$S" '{"issue_type":"task"}'
    settle_verification "$S"
    expect_state "after local verification passed, the fix is held" pass_counting
    tick "$S"
    expect_state "with no green, still held" pass_counting
    case "$(gate_stdout fix_green)" in *"no green is recorded"*red-first/no-green*) pass "fix_green holds naming the missing green" ;; *) fail "fix_green printed [$(gate_stdout fix_green)]" ;; esac
    [ "$(visits "$S" finalization)" = 0 ] && pass "finalization is not reached without a green" || fail "finalization was entered"
    "$RF" green "$S" > "$WORKDIR/green.out" 2>&1 && pass "the green is recorded" || fail "red-first.sh green failed: $(cat "$WORKDIR/green.out")"
    [ "$(koto context get "$S" red_first.json 2>/dev/null | jq -r '"\(.green.head)|\(.green.exit)"')" = "$(git rev-parse HEAD)|0" ] \
        && pass "the green ran at HEAD and exited 0" || fail "the green is [$(koto context get "$S" red_first.json | jq -c .green)]"
    tick "$S"
    expect_state "with the green at HEAD" finalization
fi

# ==============================================================================
echo "--- a change: no fix label, straight to implementation, nothing owed"

S=rf_change
if walk "$S" 2 --var VERIFICATION=hosted-ci --var "VERIFICATION_DEFERRAL_REASON=the fixture has no CI" --var ISSUE_TYPE=task; then
    expect_state "the plan_ready tick routes the change" implementation
    [ "$(koto context get "$S" fix_kind.jsonl 2>/dev/null | jq -r .kind)" = change ] && pass "the unit is recorded as a change" \
        || fail "fix_kind.jsonl is [$(koto context get "$S" fix_kind.jsonl 2>/dev/null)]"
    [ "$(visits "$S" fix_determination)|$(left "$S" fix_determination implementation)" = "1|1" ] \
        && pass "fix_determination was entered and left in that tick" \
        || fail "fix_determination visits [$(visits "$S" fix_determination)], left to implementation [$(left "$S" fix_determination implementation)]"
    [ "$(visits "$S" reproduce)" = 0 ] && pass "a change never enters reproduce" || fail "a change entered reproduce"
    printf 'shout\n' > SHOUT.md
    git add SHOUT.md
    git commit -q -m "feat: shout"
    tick "$S" '{"implementation_status":"complete","local_suites":"left_to_verification"}'
    tick "$S" '{"issue_type":"task"}'
    expect_state "a change through a deferral and pass_counting" finalization
    [ "$(visits "$S" pass_counting)" = 1 ] && pass "the change passed through pass_counting" || fail "pass_counting visits: $(visits "$S" pass_counting)"
    koto context exists "$S" red_first.json >/dev/null 2>&1 && fail "a change has a red_first.json" || pass "a change has no red or green record"
fi

# ==============================================================================
echo "--- a hand rebind before fix_determination holds the run there"

# The rebind is made while the run is still at analysis, so the plan_ready
# tick that enters fix_determination starts with UNIT_KIND=change: the action
# records the label's fix and leaves a non-empty variable alone, and
# kind_route, given the variable, exits 1 rather than routing.
S=rf_rebind
if walk_to_analysis "$S" 1; then
    koto init "$S" --template "$TEMPLATE" --attach-live --var UNIT_KIND=change --var PLUGIN_ROOT="$PLUGIN_ROOT" \
        >/dev/null 2>"$WORKDIR/attach.err" || fail "the hand rebind failed: $(cat "$WORKDIR/attach.err")"
    tick "$S" '{"plan_outcome":"plan_ready"}'
    expect_state "after a hand rebind to change" fix_determination
    case "$(gate_stdout kind_unchanged)" in *"UNIT_KIND is change but the ledger records a fix (source label:bug)"*) pass "kind_unchanged names both" ;; *) fail "kind_unchanged printed [$(gate_stdout kind_unchanged)]" ;; esac
    [ "$(visits "$S" implementation)" = 0 ] && pass "the rebind doesn't reach implementation" || fail "implementation was entered"
    "$FK" declare "$S" --reason "put it back" >/dev/null 2>&1
    tick "$S"
    expect_state "after fix-kind.sh declare puts it back" reproduce
fi

# ==============================================================================
echo "--- a run that submits blocked at fix_determination stops, whatever kind is recorded"

# The issue turns into a fault report nobody accepted, or can't be read, after
# the run recorded a kind: fix-kind.sh resolve refuses, and the directive says
# to submit blocked. The recorded kind mustn't send that run on to the work.
SHIRABE=$(command -v shirabe) || SHIRABE=/nonexistent/shirabe
{
    echo '#!/usr/bin/env bash'
    echo '[ "$1 $2" != "fault-report is-accepted" ] || exit 1'
    printf 'exec "%s" "$@"\n' "$SHIRABE"
} > "$WORKDIR/bin/shirabe"
chmod +x "$WORKDIR/bin/shirabe"
# reported <n>: issue <n> as a fault report.
reported() {
    jq --rawfile line "$PLUGIN_ROOT/scripts/fault-report/opening-line.txt" '.body = $line + "\n" + .body' \
        "$WORKDIR/issue-$1.json" > "$GH_ISSUES/$1.json"
}
cp "$GH_ISSUES"/2.json "$WORKDIR/issue-2.json"
cp "$GH_ISSUES"/3.json "$WORKDIR/issue-3.json"

NOT_ACCEPTED="pass it to the role that accepts fault reports"
# worked <session>: how often the run entered a state that does the work.
worked() { echo "$(visits "$1" reproduce)|$(visits "$1" implementation)"; }
# stopped <label> <session> <kind> <worked before> <why>: the run is held at
# fix_determination with <kind> recorded, by a refusal that says <why>; a tick
# with nothing submitted, or with a submission that leaves out kind_status,
# leaves it there, and blocked ends it.
stopped() {
    local l=$1 s=$2 was=$4
    case "$RESP" in *"$5"*) pass "$l: held for that reason" ;; *) fail "$l: the response doesn't say [$5]: $RESP" ;; esac
    [ "$(koto context get "$s" fix_kind.jsonl 2>/dev/null | jq -rs 'last.kind')" = "$3" ] \
        && pass "$l: the ledger records a $3" || fail "$l: fix_kind.jsonl is [$(koto context get "$s" fix_kind.jsonl 2>/dev/null)]"
    expect_state "$l: refused" fix_determination
    tick "$s"
    expect_state "$l: a tick with nothing submitted" fix_determination
    tick "$s" '{"detail":"the report is not accepted"}'
    expect_state "$l: detail submitted alone" fix_determination
    tick "$s" '{}'
    expect_state "$l: an empty object submitted" fix_determination
    tick "$s" '{"kind_status":"blocked","detail":"the report is not accepted"}'
    expect_state "$l: blocked submitted" done_blocked
    [ "$(left "$s" fix_determination release_issue)|$(worked "$s")" = "1|$was" ] \
        && pass "$l: it left for the stop, never for the work" \
        || fail "$l: left for the stop [$(left "$s" fix_determination release_issue)] times, reproduce|implementation entered [$(worked "$s")], before [$was]"
}

S=rf_block_fix
if walk_to_analysis "$S" 3; then
    "$FK" declare "$S" --reason "the report calls it wrong" >/dev/null 2>&1 || fail "$S: declare failed"
    reported 3
    tick "$S" '{"plan_outcome":"plan_ready"}'
    stopped "not accepted, a recorded fix" "$S" fix "0|0" "$NOT_ACCEPTED"
    cp "$WORKDIR/issue-3.json" "$GH_ISSUES/3.json"
fi

S=rf_block_change
if walk "$S" 2; then
    expect_state "a change, before its issue is a report" implementation
    tick "$S" '{"implementation_status":"scope_expanded_retry","rationale":"more to plan"}'
    expect_state "the change goes back to plan" analysis
    reported 2
    tick "$S" '{"plan_outcome":"plan_ready"}'
    stopped "not accepted, a recorded change" "$S" change "0|1" "$NOT_ACCEPTED"
    cp "$WORKDIR/issue-2.json" "$GH_ISSUES/2.json"
fi

S=rf_block_unread
if walk_to_analysis "$S" 3; then
    "$FK" declare "$S" --reason "the report calls it wrong" >/dev/null 2>&1 || fail "$S: declare failed"
    rm "$GH_ISSUES/3.json"
    tick "$S" '{"plan_outcome":"plan_ready"}'
    stopped "a failed read, a recorded kind" "$S" fix "0|0" "could not read issue 3 with gh"
    cp "$WORKDIR/issue-3.json" "$GH_ISSUES/3.json"
fi

# A plan's child whose issue was never asked about on the way in.
S=rf_block_plan
git checkout -q main
git checkout -q -b "case-$S"
if koto init "$S" --template "$TEMPLATE" --var ISSUE_NUMBER=3 --var ARTIFACT_PREFIX="$S" --var ISSUE_SOURCE=github \
    --var SHARED_BRANCH="case-$S" --var PLUGIN_ROOT="$PLUGIN_ROOT" >/dev/null 2>"$WORKDIR/init.err"; then
    reported 3
    tick "$S" '{"mode":"plan_backed","issue_source":"github","issue_number":"3"}'
    tick "$S" '{"status":"override","issue_source":"github"}'
    printf 'plan\n' | koto context add "$S" plan.md >/dev/null 2>&1
    expect_state "a plan's child that overrode the read" analysis
    "$FK" declare "$S" --reason "the report calls it wrong" >/dev/null 2>&1 || fail "$S: declare failed"
    tick "$S" '{"plan_outcome":"plan_ready"}'
    stopped "a plan's child, a recorded fix" "$S" fix "0|0" "$NOT_ACCEPTED"
    cp "$WORKDIR/issue-3.json" "$GH_ISSUES/3.json"
else
    fail "$S: koto init failed: $(cat "$WORKDIR/init.err")"
fi

# With nothing submitted the run goes on as before, once the refusal is gone.
S=rf_block_not
if walk_to_analysis "$S" 3; then
    "$FK" declare "$S" --reason "the report calls it wrong" >/dev/null 2>&1 || fail "$S: declare failed"
    reported 3
    tick "$S" '{"plan_outcome":"plan_ready"}'
    expect_state "refused, nothing submitted" fix_determination
    cp "$WORKDIR/issue-3.json" "$GH_ISSUES/3.json"
    tick "$S"
    expect_state "the refusal gone, nothing submitted" reproduce
fi

# ==============================================================================
echo "--- a plan step's Fixes line is the report"

S=rf_step
if walk "$S" 3 --var "FIX_REPORT=$FIXES"; then
    expect_state "a FIX_REPORT unit" reproduce
    [ "$(koto context get "$S" fix_kind.jsonl 2>/dev/null | jq -r '"\(.kind)|\(.source)"')" = "fix|step" ] \
        && pass "recorded as a fix with source step" || fail "fix_kind.jsonl is [$(koto context get "$S" fix_kind.jsonl 2>/dev/null)]"
    cat > tests/empty_name_test.sh <<'EOF'
#!/bin/sh
out=$(./greet.sh '' 2>&1)
[ "$out" = "error: name required" ] || { echo "expected error: name required, got $out"; exit 1; }
EOF
    git add tests/empty_name_test.sh
    git commit -q -m "test: reproduce the empty name"
    printf 'Tidy up greet.sh and print error: name required' > "$WORKDIR/issue-passage"
    "$RF" red "$S" --marker "$MARKER" --passage-file "$WORKDIR/issue-passage" -- sh tests/run.sh > "$WORKDIR/red.out" 2>&1
    grep -q 'refused: the passage is not verbatim' "$WORKDIR/red.out" \
        && pass "a passage from the issue body is refused" || fail "the issue passage gave: $(cat "$WORKDIR/red.out")"
    printf '%s' "$FIXES" > "$WORKDIR/step-passage"
    "$RF" red "$S" --marker "$MARKER" --passage-file "$WORKDIR/step-passage" -- sh tests/run.sh > "$WORKDIR/red.out" 2>&1 \
        && pass "a passage from the Fixes line is recorded" || fail "the step passage gave: $(cat "$WORKDIR/red.out")"
fi

# ==============================================================================
echo "--- an observation pair no panel judged is held at pass_counting"

S=rf_obs
if walk "$S" 1 --var VERIFICATION=hosted-ci --var "VERIFICATION_DEFERRAL_REASON=the fixture has no CI" --var ISSUE_TYPE=task; then
    expect_state "a fix" reproduce
    cat > "$WORKDIR/before.md" <<EOF
## Produced
Typed ./greet.sh '' at a terminal.

## Environment
The fixture repository.

## Seen
Hello, ! where the report expects error: name required.

## Why no check
Stands in for a terminal-only failure.

## Passage
Running \`./greet.sh ''\` prints \`Hello, !\` instead of \`error: name required\`

## Marker
error: name required
EOF
    "$RF" observe "$S" --phase before --file "$WORKDIR/before.md" >/dev/null 2>&1 && pass "a before-observation is recorded" || fail "observe before failed"
    tick "$S"
    expect_state "with a before-observation" implementation
    printf 'fixed\n' > FIXED.md
    git add FIXED.md
    git commit -q -m "fix: the empty name"
    tick "$S" '{"implementation_status":"complete","local_suites":"left_to_verification"}'
    tick "$S" '{"issue_type":"task"}'
    expect_state "after the deferral" pass_counting
    printf '## Produced\nTyped it again.\n\n## Environment\nThe fixture.\n\n## Seen\nerror: name required\n' > "$WORKDIR/after.md"
    "$RF" observe "$S" --phase after --file "$WORKDIR/after.md" >/dev/null 2>&1 && pass "an after-observation is recorded" || fail "observe after failed"
    tick "$S"
    expect_state "an observation pair stays held" pass_counting
    case "$(gate_stdout fix_green)" in *"refused: the observation pair is not counted"*) pass "fix_green says the observation pair is not counted" ;; *) fail "fix_green printed [$(gate_stdout fix_green)]" ;; esac
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
