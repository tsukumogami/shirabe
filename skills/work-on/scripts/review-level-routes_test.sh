#!/usr/bin/env bash
# review-level-routes_test.sh -- the review level, routed through the shipped
# work-on.md by a real koto
# Part of the work-on skill
#
# review-level_test.sh pins review-level.sh on its own, against a stand-in and
# a scratch template. This suite drives the template that ships: real koto
# sessions of skills/work-on/koto-templates/work-on.md, walked from entry
# through analysis, the fix determination (which records the bound; a gh
# stand-in serves unlabelled issues, so every run is a change),
# implementation and the level check to the panels the level names. Each case
# is one of the routing promises the level makes:
#
#   the declarations    the three variables, their pattern, the rebind flag,
#                       the level check's gates and the one veto criterion no
#                       route reads, and no review_level_choice state; the
#                       pattern is enforced at init
#   no level submitted  plan_ready goes straight to implementation with the
#                       bound recorded, and the run reaches its first panel at
#                       the level the facts set, with nothing submitted and
#                       no stop at the level check
#   a raise at analysis `set full --reason` at analysis is accepted (analysis's
#                       action recorded the bound), survives to the level
#                       check over a light floor, and the run takes QA
#   light               light_review, then verification; never scrutiny,
#                       review or qa_validation
#   standard            scrutiny, review, verification; never qa_validation,
#                       also for a change of only .md files under skills/
#   full                scrutiny, review, qa_validation, verification
#   docs and task       skip the level check and reach verification as before
#   the floor           a light choice below a standard floor is lifted by the
#                       check, naming the rule, and the run enters scrutiny
#   a retry             a blocking light round returns to implementation with
#                       its seat in the verdict ledger; a fix past the light
#                       cap's 200 changed lines then takes the next lap to
#                       scrutiny
#   a hand rebind       made before the check, it can't steer the route: the
#                       check routes on the ledger and rebinds the variable;
#                       made later, in review or light_review, it holds that
#                       state's passed routes until `set` puts the ledger's
#                       level back
#   the fallback        an opted-in user whose decider can't answer: in
#                       shadow the check waits on level_fits_facts, its finding
#                       and the directive give `koto decider answer`, and the
#                       agent's pass lets it into scrutiny; at auto the agent's
#                       fail holds it, a plain raise is asked about afresh, an
#                       unclear lets it on, and the ledger has no veto line;
#                       the log never holds a decider verdict for an answer
#   a person override   the four panel verdict directives name the run's
#                       `koto overrides record --by person:<handle>
#                       --surface ...` (with --link for relay) and keep an
#                       unattended run from recording one; on a fixture
#                       session such an override reads back with person:ada
#                       and its link, and review-level.sh report counts it
#   clearing sites      every retry clearing loop that removes the panels'
#                       results removes light_results.json too, and none
#                       names review_level.jsonl
#   escalate            the light seat's escalate, submitted before the raise,
#                       holds light_review, and so does a passing round whose
#                       seat escalated, ticked with nothing submitted; after `review-level.sh raise ...
#                       --reason escalate` it returns to review_level_check,
#                       which keeps the raise, and the next panel is
#                       scrutiny: the run is standard and skips QA
#   an audited run      a session the audit selects goes from its passed
#                       light panel to scrutiny, review and qa_validation,
#                       then verification, and the QA round's record leaves a
#                       no-miss decision; blocking scrutiny findings leave
#                       one miss, named by the most severe category their
#                       seats gave them
#
# The light retry runs the clearing block shipped in phase-4d-light.md, so an
# edit that breaks it fails here.
#
# Usage: review-level-routes_test.sh
#
# Exit codes:
#   0 -- all cases pass, or koto is absent and the engine cases skipped
#   1 -- one or more cases failed
#
# Without koto the file-only cases (the clearing sites) still run and the
# engine cases skip with a note: the macOS floor leg has no koto, and the Linux
# leg of check-work-on-scripts.yml installs it.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-view.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
TEMPLATE="$SKILL_DIR/koto-templates/work-on.md"
PHASES="$SKILL_DIR/references/phases"
# koto validates a variable value against ^[a-zA-Z0-9._/:@ \-]*$; a checkout
# under a directory outside it is reached through a symlink below.
PLUGIN_ROOT=$(cd "$SKILL_DIR/../.." && pwd)
# Round files name their runs (panel-scope.sh --record refuses one that doesn't).
. "$PLUGIN_ROOT/scripts/lib/panel-round-testlib.sh"

PASS_COUNT=0
FAIL_COUNT=0

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

pass() { echo -e "${GREEN}PASS${NC}: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo -e "${RED}FAIL${NC}: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq  >/dev/null 2>&1 || suite_skip "jq not on PATH -- no case ran"
command -v git >/dev/null 2>&1 || suite_skip "git not on PATH -- no case ran"
[ -f "$TEMPLATE" ] || { echo "FAIL: template not found at $TEMPLATE" >&2; exit 1; }

# ==============================================================================
echo "--- files: every retry clearing site"

# A clearing site is a `for KEY in ...` line that removes a panel's results.
SITES=$(grep -rn --include='*.md' '^for KEY in .*_results\.json' "$SKILL_DIR" 2>/dev/null)
N=$(printf '%s\n' "$SITES" | grep -c . | tr -d ' ')
# Seven blocks the agent runs. The eighth used to be verification's, before
# koto took that state's routing; implementation's clear_on_entry list stands
# in for it now and is checked below with the same rules.
[ "$N" -ge 7 ] && pass "found $N clearing sites" || fail "found only $N clearing sites: $SITES"
MISSING=$(printf '%s\n' "$SITES" | grep 'qa_results\.json' | grep -v 'light_results\.json')
[ -z "$MISSING" ] && pass "every site that clears qa_results.json also clears light_results.json" \
    || fail "sites without light_results.json: $MISSING"
for k in scrutiny_results.json review_results.json qa_results.json light_results.json; do
    WITHOUT=$(printf '%s\n' "$SITES" | grep -v "$k")
    [ -z "$WITHOUT" ] && pass "every site clears $k" || fail "sites without $k: $WITHOUT"
done
LEDGER_HITS=$(grep -rn 'context remove.*review_level\|^for KEY in .*review_level' "$SKILL_DIR" --include='*.md' --include='*.sh' 2>/dev/null \
    | grep -v '_test\.sh:')
[ -z "$LEDGER_HITS" ] && pass "no clearing site names review_level.jsonl" || fail "a clearing site names the ledger: $LEDGER_HITS"
grep -q 'phase-4d-light\.md' <<<"$SITES" && pass "the light panel has its own clearing block" \
    || fail "phase-4d-light.md has no clearing block"
# implementation's clear_on_entry: koto clears these whenever the run comes
# back to implementation, which is the only clearing on verification's exit-1
# edge, since koto takes that edge itself.
CLEAR_ON_ENTRY=$(awk '$0 == "  implementation:" { f = 1; next } f && /^  [a-z_]+:$/ { exit } f && /^    clear_on_entry:/ { print; exit }' "$TEMPLATE")
for k in scrutiny_results.json review_results.json qa_results.json light_results.json summary.md \
         scrutiny_scope.json review_scope.json qa_scope.json light_scope.json; do
    grep -q "$k" <<<"$CLEAR_ON_ENTRY" && pass "implementation's clear_on_entry clears $k" \
        || fail "implementation's clear_on_entry does not clear $k: [$CLEAR_ON_ENTRY]"
done
grep -q 'review_level' <<<"$CLEAR_ON_ENTRY" && fail "implementation's clear_on_entry names the ledger" \
    || pass "implementation's clear_on_entry leaves review_level.jsonl alone"

# ==============================================================================
command -v koto >/dev/null 2>&1 || {
    echo "SKIP: koto not on PATH -- engine cases did not run"
    echo
    echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
}

WORKDIR=$(mktemp -d) || exit 1
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
mkdir -p "$HOME"
# No decider unless a case opts in: the level check then behaves as if its
# decider check weren't declared, which every case but the fallback ones relies on.
unset KOTO_DECIDER KOTO_DECIDER_API_KEY KOTO_DECIDER_ENDPOINT
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t

case "$PLUGIN_ROOT" in
    *[!a-zA-Z0-9._/:@\ -]*)
        ln -s "$PLUGIN_ROOT" "$WORKDIR/plugin"
        PLUGIN_ROOT="$WORKDIR/plugin"
        ;;
esac
RL="$PLUGIN_ROOT/skills/work-on/scripts/review-level.sh"
PS="$PLUGIN_ROOT/skills/work-on/scripts/panel-scope.sh"
# fix_determination reads the issue's labels with gh; the stand-in serves an
# unlabelled issue, so these runs are changes.
. "$PLUGIN_ROOT/scripts/lib/gh-issue-testlib.sh"
gh_issue_stand_in "$WORKDIR/gh-bin"

# ==============================================================================
echo "--- engine: the declarations"

COMPILED=$(koto template compile "$TEMPLATE" 2>"$WORKDIR/compile.err" | tail -n 1)
if [ -f "$COMPILED" ]; then
    pass "work-on.md compiles on $(koto version 2>/dev/null | head -n 1)"
else
    fail "work-on.md does not compile: $(cat "$WORKDIR/compile.err")"
    COMPILED=/dev/null
fi
# The checks below read it without its edges to unit_ended.
unit_ended_view "$COMPILED" > "$WORKDIR/view.json" || fail "work-on.md has no view without its unit_ended edges"
COMPILED="$WORKDIR/view.json"
for v in REVIEW_LEVEL REVIEW_FLOOR REVIEW_CEILING; do
    GOT=$(jq -r --arg v "$v" '.variables[$v] | "\(.required // false)|\(.pattern // "")"' "$COMPILED" 2>/dev/null)
    [ "$GOT" = 'false|^(light|standard|full)?$' ] && pass "$v is optional with the level pattern" \
        || fail "$v is declared [$GOT]"
done
GOT=$(jq -r '[.variables.REVIEW_LEVEL.rebind, .variables.REVIEW_FLOOR.rebind, .variables.REVIEW_CEILING.rebind]
             | map(. // false) | map(tostring) | join(",")' "$COMPILED" 2>/dev/null)
[ "$GOT" = "true,false,false" ] && pass "only REVIEW_LEVEL is rebindable" || fail "rebind flags are [$GOT]"
# plan_ready passes through the live offload canary's states and then the
# rule-distance probe's, none of which take evidence, on its way to
# fix_determination.
GOT=$(jq -r '.states.analysis.transitions[] | select(.when.plan_outcome == "plan_ready") | .target' "$COMPILED" 2>/dev/null)
[ "$GOT" = offload_canary ] && pass "plan_ready targets offload_canary" || fail "plan_ready targets [$GOT]"
GOT=$(jq -r '[.states.offload_canary.transitions[].target, .states.offload_arm_withheld.transitions[].target,
              .states.offload_arm_preloaded.transitions[].target]
             | map(select(. != "offload_arm_withheld" and . != "offload_arm_preloaded")) | unique | join(",")' \
      "$COMPILED" 2>/dev/null)
[ "$GOT" = probe_draw ] && pass "every route out of the canary states reaches probe_draw" \
    || fail "the canary states route to [$GOT]"
GOT=$(jq -r '[.states.probe_draw.transitions[].target, .states.probe_arm_near.transitions[].target,
              .states.probe_arm_far.transitions[].target, .states.probe_arm_far_redeliver.transitions[].target]
             | map(select(startswith("probe_arm_") | not)) | unique | join(",")' "$COMPILED" 2>/dev/null)
[ "$GOT" = fix_determination ] && pass "every route out of the probe's states reaches fix_determination" \
    || fail "the probe's states route to [$GOT]"
GOT=$(jq -r '[(.states | has("review_level_choice")), any(.states[].transitions[]?; .target == "review_level_choice")] | map(tostring) | join(",")' "$COMPILED" 2>/dev/null)
[ "$GOT" = "false,false" ] && pass "there is no review_level_choice state and no edge into one" \
    || fail "review_level_choice: [state, edge] is [$GOT]"
GOT=$(jq -r '.states.issue_type_routing.transitions[] | select(.when.issue_type == "code") | .target' "$COMPILED" 2>/dev/null)
[ "$GOT" = review_level_check ] && pass "the code route targets review_level_check" || fail "the code route targets [$GOT]"
GOT=$(jq -r '.states.review_level_check.gates | [.level_route.type, .level_floor.type, .level_fits_facts.type] | join(",")' "$COMPILED" 2>/dev/null)
[ "$GOT" = "command,command,decider-check" ] && pass "review_level_check has the level_route and level_floor command gates and the decider check" \
    || fail "review_level_check's gates are [$GOT]"
GOT=$(jq -r '.states.review_level_check.gates | [.level_route.command, .level_floor.command] | join("|")' "$COMPILED" 2>/dev/null)
case "$GOT" in
    *"level "*"--exit|"*"check "*"--ledger") pass "level_route reads the ledger's level and level_floor judges it" ;;
    *) fail "level_route|level_floor commands are [$GOT]" ;;
esac
GOT=$(jq -r '[.states.review_level_check.transitions[] | select(.target != "done_blocked" and .target != "release_issue")
              | "\(.target):\(.when["gates.level_route.exit_code"]):\(.when["gates.level_floor.exit_code"])"] | join(",")' "$COMPILED" 2>/dev/null)
[ "$GOT" = "light_review:11:0,scrutiny:12:0,scrutiny:13:0" ] \
    && pass "the level check routes 11 to light_review and 12 and 13 to scrutiny, each behind level_floor" \
    || fail "the level check's routes are [$GOT]"
GOT=$(jq -r '[.states.review_level_check.transitions[].when // {} | keys[] | select(startswith("vars."))] | length' "$COMPILED" 2>/dev/null)
[ "$GOT" = 0 ] && pass "no route out of the level check reads a variable" || fail "$GOT when clauses there read a variable"
GOT=$(jq -r '.states.review_level_check.gates.level_fits_facts.decider_check
             | "\(.max_bytes)|\([.criteria[] | "\(.rule_id):\(.mode)"] | join(","))"' "$COMPILED" 2>/dev/null)
[ "$GOT" = "2048|level_fits_facts:veto" ] && pass "the decider check has one criterion, in veto, under a 2048-byte budget" \
    || fail "the decider check is [$GOT]"
GOT=$(jq -r '[.states[].transitions[]?.when // {} | keys[] | select(startswith("gates.level_fits_facts"))] | length' "$COMPILED" 2>/dev/null)
[ "$GOT" = 0 ] && pass "no route reads the decider check" || fail "$GOT when clauses read level_fits_facts"
GOT=$(jq -r '.states.light_review.gates | [.light_level.type, .light_level.command, .audited.type, .audited.command] | join("|")' "$COMPILED" 2>/dev/null)
case "$GOT" in
    "command|"*'review-level.sh" level '*"--exit|command|"*'review-level.sh" audit '*) pass "light_review reads the ledger's level and the audit as command gates" ;;
    *) fail "light_review's light_level and audited gates are [$GOT]" ;;
esac
GOT=$(jq -r '[.states.light_review.transitions[] | select(.when.light_outcome == "escalate")
              | "\(.target):\(.when["gates.light_level.exit_code"])"] | join(",")' "$COMPILED" 2>/dev/null)
[ "$GOT" = "review_level_check:12,review_level_check:13" ] \
    && pass "escalate goes back to the level check, only with the ledger at standard or full" || fail "escalate routes are [$GOT]"
GOT=$(jq -r '[.states.light_review.transitions[] | select(.when.light_outcome == null)
              | "\(.target):\(.when["gates.audited.exit_code"]):\(.when["gates.light_level.exit_code"])"] | unique | join(",")' "$COMPILED" 2>/dev/null)
[ "$GOT" = "scrutiny:0:11,verification_deferred:1:11,verification_plan:1:11,verification_ready:1:11" ] \
    && pass "a passed light panel goes to verification_ready (local), verification_deferred (hosted-ci) or verification_plan (auto), or to scrutiny when audited, only at light" || fail "light_review's passed routes are [$GOT]"
GOT=$(jq -r '[.states.light_review.transitions[] | select(.when.light_outcome == null) | .when["gates.light_escalate.exit_code"]] | unique | map(tostring) | join(",")' "$COMPILED" 2>/dev/null)
[ "$GOT" = 1 ] && pass "every passed light route needs light_escalate at 1 (the seat didn't escalate)" \
    || fail "light_review's passed routes read light_escalate as [$GOT]"
GOT=$(jq -r '.states.light_review.gates.light_escalate | "\(.type)|\(.command)"' "$COMPILED" 2>/dev/null)
case "$GOT" in 'command|'*'panel-scope.sh" --escalated light '*) pass "light_escalate runs panel-scope.sh --escalated light" ;;
    *) fail "light_escalate is [$GOT]" ;; esac
GOT=$(jq -r '[.states.review.transitions[] | select(.when["vars.REVIEW_LEVEL"] == "light") | .target] | unique | join(",")' "$COMPILED" 2>/dev/null)
[ "$GOT" = qa_validation ] && pass "review sends a light run (an audited one) to qa_validation" || fail "review's light routes go to [$GOT]"
GOT=$(jq -r '.states.review_level_check.default_action.command // ""' "$COMPILED" 2>/dev/null)
case "$GOT" in *"review-level.sh\" facts"*"--no-check-line && "*"review-level.sh\" set-from-facts"*)
    pass "the level check's action gathers the facts, then sets the level from them" ;;
    *) fail "the level check's action is [$GOT]" ;; esac
GOT=$(jq -r '.states.analysis.default_action.command // ""' "$COMPILED" 2>/dev/null)
case "$GOT" in *"record-changed-paths.sh --base "*"&& "*"review-level.sh\" init "*'"{{REVIEW_FLOOR}}" "{{REVIEW_CEILING}}"')
    pass "analysis's action records impl_base, then the review-level bound" ;;
    *) fail "analysis's action is [$GOT]" ;; esac
GOT=$(jq -r '.states.fix_determination.default_action.command // ""' "$COMPILED" 2>/dev/null)
case "$GOT" in *"review-level.sh\" init "*"&& "*"test-change.sh\" init "*)
    pass "fix_determination's action runs init again, as a safety net, before the test-change header" ;;
    *) fail "fix_determination's action is [$GOT]" ;; esac

# --- the repository the gates and actions read ---------------------------------

REPO="$WORKDIR/repo"
mkdir -p "$REPO"
(
    cd "$REPO" || exit 1
    git init -q -b main .
    mkdir -p docs skills/demo
    seq 1 60 > docs/notes.md
    seq 1 20 > skills/demo/SKILL.md
    git add -A
    # A fixed author, committer and date make main the same commit on every
    # host, so each session's rules_commit, and with it the audit's pick for
    # each name below, is the same on every run.
    GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' \
        GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' \
        git -c commit.gpgsign=false commit -q -m init
) >/dev/null 2>&1
cd "$REPO" || exit 1
MAIN=$(git rev-parse main)
# audit_at_main <session>: review-level.sh audit's answer for a session whose
# rules_commit is main, before the session exists (0 audited, 1 not).
audit_at_main() {
    local hex
    hex=$(printf '%s\n%s' "$1" "$MAIN" | shasum -a 256 | cut -c1-64)
    printf '%s\n' "$hex" | awk '{ r = 0; for (i = 1; i <= length($0); i++) r = (r * 16 + index("0123456789abcdef", substr($0, i, 1)) - 1) % 5; exit (r == 0 ? 0 : 1) }'
}

NEXT_RESPONSE=""
NEXT_STATE=""
# tick <session> [<evidence>]: one `koto next`; NEXT_STATE is where it stopped.
LAST_SESSION=""
tick() {
    LAST_SESSION=$1
    if [ -n "${2:-}" ]; then
        NEXT_RESPONSE=$(koto next "$1" --with-data "$2" --no-cleanup 2>/dev/null)
    else
        NEXT_RESPONSE=$(koto next "$1" --no-cleanup 2>/dev/null)
    fi
    NEXT_STATE=$(koto status "$1" 2>/dev/null | jq -r '.current_state // empty')
}
visits() {
    # $1 session, $2 state: transitions into the state in koto's own log
    jq -s --arg st "$2" '[.[] | select(.type == "transitioned" and .payload.to == $st)] | length' \
        "$HOME/.koto/sessions/$1/koto-$1.state.jsonl" 2>/dev/null
}
ledger() { koto context get "$1" review_level.jsonl 2>/dev/null; }
events() { ledger "$1" | jq -r .event | tr '\n' ' ' | sed 's/ $//'; }
seed() { printf '{"passed": true, "round": 1}\n' | koto context add "$1" "$2" >/dev/null 2>&1; }
setlevel() {
    # $1 session, $2 level, then any set flags
    local s=$1 l=$2
    shift 2
    "$RL" set "$s" "$l" "$@" >/dev/null 2>"$WORKDIR/set.err" \
        || fail "$s: review-level.sh set $l failed: $(cat "$WORKDIR/set.err")"
}
# entered_verification <session>: the run's last move out of the states
# before verification went into the verification path (verification_plan,
# verification_ready, verification or verification_deferred). koto runs the
# plan on entry, in the same tick: these fixtures commit no verification map,
# no pull-request workflow and no test entry point, so an auto run's plan
# resolves to none and goes on through verification_deferred, and a local run
# holds at verification_ready for its go.
entered_verification() {
    [ "$(jq -rs '["verification_plan", "verification_ready", "verification", "verification_deferred"] as $path
                 | [.[] | select(.type == "transitioned")
                        | select(.payload.from as $f
                                 | ($path + ["pass_counting", "finalization", "done_blocked"]) | index($f) | not)]
                 | last | (.payload.to as $t | $path | index($t) != null)' \
        "$HOME/.koto/sessions/$1/koto-$1.state.jsonl" 2>/dev/null)" = true ]
}
expect_state() {
    # $1 label, $2 expected state
    if [ "$NEXT_STATE" = "$2" ]; then
        pass "$1: at $2"
    elif [ "$2" = verification ] && entered_verification "$LAST_SESSION"; then
        pass "$1: reached the verification path (the fixture has nothing to verify with)"
    else
        fail "$1: at [$NEXT_STATE], expected $2"
    fi
}
expect_visits() {
    # $1 session, $2 state, $3 expected count
    local n
    n=$(visits "$1" "$2")
    [ "$n" = "$3" ] && pass "$1: $3 transition(s) into $2" || fail "$1: $n transition(s) into $2, expected $3"
}

# new_case <session> <change> [<type hint>]: a branch off main carrying one
# commit made by <change>, and a session walked through fix_determination to
# implementation with impl_base at main. The hint is ISSUE_TYPE (code when
# omitted): a run that
# answers docs or task starts with that hint, since a code hint over a diff
# with anything but documentation in it takes the code route on entry.
new_case() {
    local s=$1 hint=${3:-code}
    git checkout -q main
    git checkout -q -b "case-$s"
    eval "$2"
    git add -A
    git commit -q -m "work for $s"
    koto init "$s" --template "$TEMPLATE" --var ARTIFACT_PREFIX=issue_42 --var ISSUE_NUMBER=42 \
        --var PLUGIN_ROOT="$PLUGIN_ROOT" --var ISSUE_TYPE="$hint" >/dev/null 2>&1 || { fail "$s: koto init failed"; return 1; }
    tick "$s" '{"mode":"issue_backed","issue_number":"42"}'
    tick "$s" '{"status":"override"}'
    # staleness_check routes on its own gate: no GitHub remote, so exit 3.
    tick "$s" '{"status":"override"}'
    printf '# Issue\n\n## Acceptance Criteria\n\n- [ ] it works\n' | koto context add "$s" context.md >/dev/null 2>&1
    printf 'plan\n' | koto context add "$s" plan.md >/dev/null 2>&1
    # Before plan_ready: fix_determination runs in that tick and reads it.
    printf '%s\n' "$MAIN" | koto context add "$s" impl_base >/dev/null 2>&1
    [ "$NEXT_STATE" = analysis ] || { fail "$s: walked to [$NEXT_STATE], not analysis"; return 1; }
    # AT_ANALYSIS, when set, is a command run while the run sits at analysis.
    if [ -n "${AT_ANALYSIS:-}" ]; then
        eval "$AT_ANALYSIS" || { fail "$s: [$AT_ANALYSIS] failed at analysis"; return 1; }
    fi
    tick "$s" '{"plan_outcome":"plan_ready"}'
    [ "$NEXT_STATE" = implementation ] || { fail "$s: plan_ready stopped at [$NEXT_STATE], not implementation"; return 1; }
    return 0
}

# choose_and_implement <session> <level> <type>: raises the level at
# implementation (`-` leaves it to the facts), finishes implementation and
# answers the type question. A code run whose diff the code_route gate
# decides is not asked, and goes on as a code answer would.
choose_and_implement() {
    [ "$2" = - ] || setlevel "$1" "$2"
    tick "$1" '{"implementation_status":"complete"}'
    if [ "$NEXT_STATE" = issue_type_routing ]; then
        tick "$1" "{\"issue_type\":\"$3\"}"
    elif [ "$3" != code ] || [ "$(visits "$1" review_level_check)" = 0 ]; then
        fail "$1: after implementation, at [$NEXT_STATE]"
        return 1
    fi
    return 0
}

record_round() {
    # $1 session, $2 panel, $3 round JSON
    printf '%s\n' "$3" > "$WORKDIR/round.json"
    panel_round_runs "$1" "$2" "$WORKDIR/round.json"
    "$PS" --record "$2" "$1" "$WORKDIR/round.json" 2>"$WORKDIR/record.err" \
        || fail "$1: panel-scope.sh --record $2 failed: $(cat "$WORKDIR/record.err")"
}

# pass_<panel> <session>: records a clean round and ticks with nothing
# submitted; the panel's <panel>_verdict gate decides the pass.
pass_scrutiny() {
    record_round "$1" scrutiny '[{"seat":"completeness","findings":[]},{"seat":"justification","findings":[]},{"seat":"intent","findings":[]}]'
    tick "$1"
}
pass_review() {
    record_round "$1" review '[{"seat":"architect","findings":[]},{"seat":"maintainer","findings":[]}]'
    tick "$1"
}
pass_qa() {
    record_round "$1" qa '[{"seat":"tester","findings":[]}]'
    tick "$1"
}
pass_light() {
    record_round "$1" light '[{"seat":"reviewer","findings":[]}]'
    tick "$1"
}

SMALL='printf "one more line\n" >> docs/notes.md'

# ==============================================================================
echo "--- engine: the pattern is enforced at init"

OUT=$(koto init bad-level --template "$TEMPLATE" --var ARTIFACT_PREFIX=issue_42 \
    --var PLUGIN_ROOT="$PLUGIN_ROOT" --var REVIEW_LEVEL=heavy 2>&1)
case "$OUT" in *invalid_var*|*pattern*) pass "REVIEW_LEVEL=heavy is refused at init" ;; *) fail "init with REVIEW_LEVEL=heavy said [$OUT]" ;; esac
OUT=$(koto init bad-floor --template "$TEMPLATE" --var ARTIFACT_PREFIX=issue_42 \
    --var PLUGIN_ROOT="$PLUGIN_ROOT" --var REVIEW_FLOOR=medium 2>&1)
case "$OUT" in *invalid_var*|*pattern*) pass "REVIEW_FLOOR=medium is refused at init" ;; *) fail "init with REVIEW_FLOOR=medium said [$OUT]" ;; esac

# ==============================================================================
echo "--- engine: no level submitted"

S=no-level
if new_case "$S" "$SMALL"; then
    expect_state "plan_ready" implementation
    [ "$(events "$S")" = bound ] && pass "fix_determination recorded the bound and no level" \
        || fail "ledger events are [$(events "$S")]"
    tick "$S" '{"implementation_status":"complete"}'
    [ "$NEXT_STATE" = issue_type_routing ] && tick "$S" '{"issue_type":"code"}'
    expect_state "a code run that never submitted a level, in the tick that answers its type" light_review
    expect_visits "$S" review_level_check 1
    [ "$(events "$S")" = "bound from_facts check" ] && pass "the check set the level from the facts" \
        || fail "ledger events are [$(events "$S")]"
    [ "$(ledger "$S" | jq -r 'select(.event == "from_facts") | "\(.to)|\(.source)"')" = "light|facts" ] \
        && pass "the from_facts line names light, from the facts" || fail "ledger is [$(ledger "$S")]"
fi

# A raise made at analysis, before anything is implemented, survives to the
# level check, which keeps it over a lighter facts floor: the run takes the
# full panel set.
S=raise-at-analysis
if AT_ANALYSIS='"$RL" set "$s" full --reason "the plan touches the release path" >"$WORKDIR/set.out" 2>&1' \
    new_case "$S" "$SMALL"; then
    [ "$(ledger "$S" | jq -r 'select(.event == "choose") | "\(.to)|\(.reason)"')" = "full|the plan touches the release path" ] \
        && pass "set at analysis is accepted and recorded with its reason" || fail "ledger is [$(ledger "$S")]: $(cat "$WORKDIR/set.out")"
    expect_state "plan_ready after a raise at analysis" implementation
    tick "$S" '{"implementation_status":"complete"}'
    [ "$NEXT_STATE" = issue_type_routing ] && tick "$S" '{"issue_type":"code"}'
    expect_state "a docs-sized change raised to full at analysis" scrutiny
    [ "$(events "$S")" = "bound choose check" ] && pass "the check kept the raise: no from_facts line" \
        || fail "ledger events are [$(events "$S")]"
    [ "$(ledger "$S" | tail -n 1 | jq -r '"\(.level)|\(.floor)"')" = "full|light" ] \
        && pass "the check line is at full over a light facts floor" || fail "last line: $(ledger "$S" | tail -n 1)"
    pass_scrutiny "$S"
    pass_review "$S"
    expect_state "its passed review at full" qa_validation
fi

# 201 lines of script: past the light cap, so class:executable keeps standard.
S=no-level-standard
if new_case "$S" 'mkdir -p scripts && seq 1 201 > scripts/tool.sh'; then
    tick "$S" '{"implementation_status":"complete"}'
    expect_state "a script change with no level submitted, decided by code_route" scrutiny
    expect_visits "$S" review_level_check 1
    expect_visits "$S" issue_type_routing 1
    GOT=$(ledger "$S" | jq -r 'select(.event == "from_facts") | "\(.to)|\(.rule)"')
    [ "$GOT" = "standard|class:executable" ] && pass "the check set standard, naming the rule" || fail "from_facts is [$GOT]"
fi

# ==============================================================================
echo "--- engine: light"

S=light
if new_case "$S" "$SMALL" && choose_and_implement "$S" - code; then
    expect_state "a light code run under every threshold" light_review
    GOT=$(koto context get "$S" light_scope.json 2>/dev/null | jq -r '[.decisions[] | "\(.seat):\(.decision)"] | join(",")')
    [ "$GOT" = "reviewer:full" ] && pass "the light panel plans its one seat" || fail "light_scope.json decisions are [$GOT]"
    pass_light "$S"
    expect_state "a passed light round" verification
    for st in scrutiny review qa_validation; do expect_visits "$S" "$st" 0; done
    expect_visits "$S" light_review 1
    [ "$(events "$S")" = "bound from_facts check" ] && pass "the ledger reads bound, from_facts, check" \
        || fail "ledger events are [$(events "$S")]"
fi

# ==============================================================================
echo "--- engine: standard"

S=standard
if new_case "$S" "$SMALL" && choose_and_implement "$S" standard code; then
    expect_state "a standard code run" scrutiny
    pass_scrutiny "$S"
    expect_state "a passed scrutiny round" review
    pass_review "$S"
    expect_state "a passed review at standard" verification
    expect_visits "$S" qa_validation 0
    expect_visits "$S" light_review 0
fi

S=standard-md
if new_case "$S" 'printf "more\n" >> skills/demo/SKILL.md' && choose_and_implement "$S" - code; then
    expect_state "a standard run changing only .md under skills/" scrutiny
    pass_scrutiny "$S"
    pass_review "$S"
    expect_state "its passed review" verification
    expect_visits "$S" qa_validation 0
fi

# ==============================================================================
echo "--- engine: full"

S=full
if new_case "$S" "$SMALL" && choose_and_implement "$S" full code; then
    expect_state "a full code run" scrutiny
    pass_scrutiny "$S"
    pass_review "$S"
    expect_state "a passed review at full" qa_validation
    pass_qa "$S"
    expect_state "a passed QA round" verification
    for st in scrutiny review qa_validation; do expect_visits "$S" "$st" 1; done
    expect_visits "$S" light_review 0
fi

# ==============================================================================
echo "--- engine: docs and task"

S=docs
if new_case "$S" "$SMALL" docs && choose_and_implement "$S" - docs; then
    expect_state "a docs run" verification
    expect_visits "$S" review_level_check 0
    [ "$(events "$S")" = bound ] && pass "the docs run recorded the bound and no level" \
        || fail "docs ledger is [$(ledger "$S")]"
fi
S=task
if new_case "$S" "$SMALL" task && choose_and_implement "$S" standard task; then
    expect_state "a task run" verification
    expect_visits "$S" review_level_check 0
    [ "$(ledger "$S" | jq -r 'select(.event == "choose") | .to')" = standard ] && pass "the task run kept the level it set" \
        || fail "task ledger is [$(ledger "$S")]"
fi

# ==============================================================================
echo "--- engine: a decider that can't answer the level check"

# An opted-in user whose decider can't be reached: the endpoint is a port
# nothing listens on, so every consultation fails and level_fits_facts falls
# back to the agent (koto 0.20.0). The routing deciders upstream fail the same
# way and take the agent's evidence, as they always have.
decider_on() {
    export KOTO_DECIDER="$1" KOTO_DECIDER_API_KEY=routes-test-key \
        KOTO_DECIDER_ENDPOINT="http://127.0.0.1:9/v1/systemone"
}
decider_off() { unset KOTO_DECIDER KOTO_DECIDER_API_KEY KOTO_DECIDER_ENDPOINT; }
# fits <field>: the level_fits_facts blocking condition's <field> as a string
fits() {
    printf '%s' "$NEXT_RESPONSE" | jq -r --arg f "$1" \
        '[.blocking_conditions[]? | select(.name == "level_fits_facts")][0] // {} | getpath($f | split(".")) // "" | tostring'
}
# The agent answers under a stand-in session id: from koto 0.37.0 a pass needs
# a decider, and the guard clears the caller's id (shirabe#1733).
answer() {
    env CLAUDE_CODE_SESSION_ID=routes-test-agent \
        koto decider answer "$1" --gate level_fits_facts --criterion level_fits_facts --answer "$2" \
        >/dev/null 2>"$WORKDIR/answer.err" \
        || fail "$1: koto decider answer $2 failed: $(cat "$WORKDIR/answer.err")"
}
slog() { printf '%s' "$HOME/.koto/sessions/$1/koto-$1.state.jsonl"; }

# Shadow: the check never fails the run, but a criterion with no verdict now
# waits on the agent instead of passing, so the run holds until it answers.
S=fallback-shadow
if new_case "$S" "$SMALL"; then
    decider_on shadow
    if choose_and_implement "$S" standard code; then
        expect_state "a shadow user whose decider can't answer" review_level_check
        [ "$(fits status)|$(fits category)|$(fits output.awaiting)" = 'pending|corrective|["level_fits_facts"]' ] \
            && pass "the check is pending and corrective, waiting on level_fits_facts" \
            || fail "level_fits_facts is [$(fits status)|$(fits category)|$(fits output.awaiting)]"
        case "$(fits failure.findings)" in
            *"koto decider answer $S --gate level_fits_facts --criterion level_fits_facts"*)
                pass "the warning finding gives the answer command" ;;
            *) fail "findings are [$(fits failure.findings)]" ;;
        esac
        case "$(printf '%s' "$NEXT_RESPONSE" | jq -r '.directive // ""')" in
            *"koto decider answer $S --gate level_fits_facts --criterion level_fits_facts --answer <pass|fail|unclear>"*)
                pass "the directive gives the answer command" ;;
            *) fail "the directive does not give the answer command" ;;
        esac
        tick "$S"
        expect_state "a tick with no answer" review_level_check
        answer "$S" pass
        tick "$S"
        expect_state "the tick after the agent answered pass" scrutiny
        GOT=$(jq -rs '[.[] | select(.type == "decider_checked" and .payload.gate == "level_fits_facts")
                       | .payload.outcome] | unique | join(",")' "$(slog "$S")")
        [ "$GOT" = unanswered ] && pass "the only decider_checked outcome is unanswered: the agent's answer is no decider verdict" \
            || fail "level_fits_facts decider_checked outcomes are [$GOT]"
        GOT=$(jq -rs '[.[] | select(.type == "decider_check_answered" and .payload.gate == "level_fits_facts")
                       | .payload.answer] | join(",")' "$(slog "$S")")
        [ "$GOT" = pass ] && pass "the answer is recorded as the agent's" || fail "decider_check_answered answers are [$GOT]"
    fi
    decider_off
fi

# Veto (a user at auto): the agent's fail holds the run as a decider's would.
# The raise it calls for is a plain one, not a veto, and the raised level is a
# new slice the decider is asked about afresh; an unclear answer lets it on.
S=fallback-veto
if new_case "$S" "$SMALL"; then
    decider_on auto
    if choose_and_implement "$S" standard code; then
        expect_state "an auto user whose decider can't answer" review_level_check
        [ "$(fits status)|$(fits output.awaiting)" = 'pending|["level_fits_facts"]' ] \
            && pass "the veto check is pending on level_fits_facts" \
            || fail "level_fits_facts is [$(fits status)|$(fits output.awaiting)]"
        answer "$S" fail
        tick "$S"
        expect_state "the tick after the agent answered fail" review_level_check
        [ "$(fits status)|$(fits output.failed)|$(fits output.agent_answered)" = 'failed|["level_fits_facts"]|["level_fits_facts"]' ] \
            && pass "the agent's fail fails the veto check, marked as the agent's" \
            || fail "level_fits_facts is [$(fits status)|$(fits output.failed)|$(fits output.agent_answered)]"
        setlevel "$S" full
        tick "$S"
        expect_state "the tick after a plain raise" review_level_check
        [ "$(fits status)|$(fits output.awaiting)" = 'pending|["level_fits_facts"]' ] \
            && pass "the raised level is asked about afresh and falls back again" \
            || fail "level_fits_facts is [$(fits status)|$(fits output.awaiting)]"
        answer "$S" unclear
        tick "$S"
        expect_state "the tick after the agent answered unclear at full" scrutiny
        [ "$(events "$S")" = "bound choose check raise check" ] \
            && pass "the ledger reads bound, choose, check, raise, check: no veto line" \
            || fail "ledger events are [$(events "$S")]"
        GOT=$(jq -rs '[.[] | select(.type == "decider_checked" and .payload.gate == "level_fits_facts")
                       | .payload.outcome] | unique | join(",")' "$(slog "$S")")
        [ "$GOT" = unanswered ] && pass "the only decider_checked outcome is unanswered: neither answer is a decider verdict" \
            || fail "level_fits_facts decider_checked outcomes are [$GOT]"
    fi
    decider_off
fi

# ==============================================================================
echo "--- engine: a light run below a standard floor"

# 201 lines of script, past the light cap.
S=floor
if new_case "$S" 'mkdir -p scripts && seq 1 201 > scripts/tool.sh' && choose_and_implement "$S" light code; then
    expect_state "a light choice that touched an executable path" scrutiny
    expect_visits "$S" light_review 0
    GOT=$(ledger "$S" | jq -r 'select(.event == "from_facts") | "\(.from)|\(.to)|\(.rule)"')
    [ "$GOT" = "light|standard|class:executable" ] && pass "the check lifted light to the standard floor, naming the rule" \
        || fail "from_facts is [$GOT]"
    [ "$(events "$S")" = "bound choose from_facts check" ] && pass "the ledger reads bound, choose, from_facts, check" \
        || fail "ledger events are [$(events "$S")]"
fi

# ==============================================================================
echo "--- engine: a light retry, then a fix past the light cap"

LIGHT_BLOCK=$(awk '
    /^```bash$/  { inblk = 1; buf = ""; next }
    /^```$/ && inblk { if (index(buf, "koto context remove") > 0) { printf "%s", buf; exit } inblk = 0; buf = ""; next }
    inblk { buf = buf $0 "\n" }
' "$PHASES/phase-4d-light.md")
[ -n "$LIGHT_BLOCK" ] || fail "could not extract the retry block from phase-4d-light.md"

S=retry
if new_case "$S" "$SMALL" && choose_and_implement "$S" - code; then
    expect_state "the first light round" light_review
    record_round "$S" light '[{"seat":"reviewer","findings":[{"severity":"blocking","summary":"missing case","path":"docs/notes.md"}]}]'
    seed "$S" light_results.json
    # A tick with nothing submitted: light_verdict reports the block (exit 1)
    # and the state waits for the agent's retry or escalation.
    tick "$S"
    expect_state "a recorded blocking light round" light_review
    printf '%s\n' "$LIGHT_BLOCK" | sed "s|<WF>|$S|g" | bash >/dev/null 2>&1
    NEXT_STATE=$(koto status "$S" 2>/dev/null | jq -r '.current_state // empty')
    expect_state "the shipped light retry block" implementation
    koto context exists "$S" light_results.json 2>/dev/null \
        && fail "the retry left light_results.json in place" || pass "the retry cleared light_results.json"
    GOT=$(koto context get "$S" verdict_ledger.json 2>/dev/null | jq -r '.seats["light/reviewer"].verdict // empty')
    [ "$GOT" = blocking ] && pass "the light seat's blocking verdict is in the verdict ledger" || fail "light/reviewer is [$GOT]"
    koto context exists "$S" review_level.jsonl 2>/dev/null && pass "the retry left the level ledger alone" \
        || fail "the retry removed review_level.jsonl"
    # Past the light cap's 200 lines: 40 would still be capped to light.
    seq 1 200 >> docs/notes.md
    git commit -q -am "fix: a bigger change"
    tick "$S" '{"implementation_status":"complete"}'
    tick "$S" '{"issue_type":"code"}'
    expect_state "the light run whose fix passed the cap's 200 lines" scrutiny
    expect_visits "$S" light_review 1
    GOT=$(ledger "$S" | jq -r 'select(.event == "from_facts") | "\(.to)|\(.rule)"' | tail -n 1)
    [ "$GOT" = "standard|lines>40" ] && pass "the second lap's check raised the level on the lines rule" \
        || fail "the last from_facts is [$GOT]"
fi

# ==============================================================================
echo "--- engine: a hand rebind"

# A hand rebind made before the check can't steer it: the check routes on the
# ledger, in the tick that enters it, and its action rebinds the variable.
S=rebind
if new_case "$S" "$SMALL"; then
    setlevel "$S" standard
    tick "$S" '{"implementation_status":"complete"}'
    koto init "$S" --template "$TEMPLATE" --attach-live --var PLUGIN_ROOT="$PLUGIN_ROOT" \
        --var REVIEW_LEVEL=light >/dev/null 2>&1 || fail "$S: the hand rebind was refused"
    tick "$S" '{"issue_type":"code"}'
    expect_state "a hand rebind to light over a ledger at standard" scrutiny
    expect_visits "$S" light_review 0
    GOT=$(jq -rs '[.[] | select(.type == "variables_rebound") | .payload.variables.REVIEW_LEVEL // empty] | last // ""' \
        "$HOME/.koto/sessions/$S/koto-$S.state.jsonl" 2>/dev/null)
    [ "$GOT" = standard ] && pass "the check rebound REVIEW_LEVEL to the ledger's level" || fail "REVIEW_LEVEL was last rebound to [$GOT]"
fi

# An attach that doesn't pass REVIEW_LEVEL (a resume, say) resets it to empty;
# the check routes on the ledger all the same.
S=reset
if new_case "$S" "$SMALL"; then
    setlevel "$S" standard
    tick "$S" '{"implementation_status":"complete"}'
    koto init "$S" --template "$TEMPLATE" --attach-live --var PLUGIN_ROOT="$PLUGIN_ROOT" >/dev/null 2>&1 \
        || fail "$S: the attach was refused"
    tick "$S" '{"issue_type":"code"}'
    expect_state "an emptied level over a ledger at standard" scrutiny
fi

# ==============================================================================
echo "--- engine: a hand rebind after the level check"

# The level check is passed once; review and light_review route on the level
# again. A hand rebind while the run sits in one of them must hold its passed
# routes (level_unchanged), not route on the new value.
hand_rebind() {
    # $1 session, $2 level
    koto init "$1" --template "$TEMPLATE" --attach-live --var PLUGIN_ROOT="$PLUGIN_ROOT" \
        --var REVIEW_LEVEL="$2" >/dev/null 2>&1 || fail "$1: the hand rebind to $2 was refused"
}

S=rebind-review
if new_case "$S" "$SMALL" && choose_and_implement "$S" full code; then
    expect_state "a full code run" scrutiny
    pass_scrutiny "$S"
    expect_state "its passed scrutiny" review
    hand_rebind "$S" standard
    pass_review "$S"
    expect_state "a passed review after a hand rebind from full to standard" review
    expect_visits "$S" verification 0
    expect_visits "$S" qa_validation 0
    case "$NEXT_RESPONSE" in
        *"REVIEW_LEVEL is standard but the ledger's last level is full"*) pass "the hold names both levels" ;;
        *) fail "the held response doesn't name both levels: $(printf '%s' "$NEXT_RESPONSE" | cut -c1-600)" ;;
    esac
    [ "$(events "$S")" = "bound choose check" ] && pass "the ledger is untouched by the hand rebind" \
        || fail "ledger events are [$(events "$S")]"
    tick "$S"
    expect_state "a tick with the rebind still in place" review
    setlevel "$S" full
    tick "$S"
    expect_state "after set puts the ledger's level back" qa_validation
    expect_visits "$S" verification 0
fi

# Not an audited name (audit_at_main exits 1 for it): a passed light
# panel here goes to verification.
S=rebind-light-3
audit_at_main "$S" && fail "$S is an audited name; pick another"
if new_case "$S" "$SMALL" && choose_and_implement "$S" - code; then
    expect_state "a light code run" light_review
    hand_rebind "$S" standard
    pass_light "$S"
    expect_state "a passed light round after a hand rebind from light to standard" light_review
    expect_visits "$S" verification 0
    case "$NEXT_RESPONSE" in
        *"REVIEW_LEVEL is standard but the ledger's last level is light"*) pass "the hold names both levels" ;;
        *) fail "the held response doesn't name both levels: $(printf '%s' "$NEXT_RESPONSE" | cut -c1-600)" ;;
    esac
    setlevel "$S" light
    tick "$S"
    expect_state "after set puts the ledger's level back" verification
fi

# ==============================================================================
echo "--- engine: the light seat escalates"

# The seat returned escalate. A submission before the raise holds; the raise
# lets the escalate route back to the level check, which keeps it.
S=escalate-1
audit_at_main "$S" && fail "$S is an audited name; pick another"
if new_case "$S" "$SMALL" && choose_and_implement "$S" - code; then
    expect_state "a light code run" light_review
    tick "$S" '{"light_outcome":"escalate"}'
    expect_state "escalate before the raise is recorded" light_review
    expect_visits "$S" review_level_check 1
    "$RL" raise "$S" standard --reason escalate >"$WORKDIR/raise.out" 2>&1 \
        || fail "$S: review-level.sh raise failed: $(cat "$WORKDIR/raise.out")"
    [ "$(ledger "$S" | jq -c 'select(.event == "raise") | {to, reason, source}')" = '{"to":"standard","reason":"escalate","source":"raise"}' ] \
        && pass "the raise is in the ledger with reason escalate" || fail "ledger is [$(ledger "$S")]"
    record_round "$S" light '[{"seat":"reviewer","findings":[],"escalate":true}]'
    tick "$S"
    expect_state "escalate once the raise is recorded, in one tick" scrutiny
    expect_visits "$S" review_level_check 2
    [ "$(ledger "$S" | tail -n 1 | jq -r '"\(.event)|\(.level)|\(.floor)"')" = "check|standard|light" ] \
        && pass "the level check kept the raise over a light facts floor" || fail "last line: $(ledger "$S" | tail -n 1)"
    pass_scrutiny "$S"
    pass_review "$S"
    expect_state "the escalated run's passed review, at standard" verification
    expect_visits "$S" qa_validation 0
fi

# The seat escalated in a passing round, and nobody raised: the recorded flag
# closes the passed routes, so the run holds at light_review instead of
# reaching verification. The raise then lets escalate take it back.
S=escalate-2
audit_at_main "$S" && fail "$S is an audited name; pick another"
if new_case "$S" "$SMALL" && choose_and_implement "$S" - code; then
    expect_state "a light code run" light_review
    record_round "$S" light '[{"seat":"reviewer","findings":[],"escalate":true}]'
    [ "$(koto context get "$S" verdict_ledger.json 2>/dev/null | jq -r '.seats["light/reviewer"].escalate')" = true ] \
        && pass "--record kept the seat's escalate" || fail "the light seat's entry: $(koto context get "$S" verdict_ledger.json 2>/dev/null | jq -c '.seats["light/reviewer"]')"
    tick "$S"
    expect_state "a passing round that escalated, with no raise, ticked with nothing submitted" light_review
    tick "$S"
    expect_state "  ... and again" light_review
    expect_visits "$S" verification 0
    tick "$S" '{"light_outcome":"escalate"}'
    expect_state "escalate submitted before the raise" light_review
    "$RL" raise "$S" standard --reason escalate >"$WORKDIR/raise.out" 2>&1 \
        || fail "$S: review-level.sh raise failed: $(cat "$WORKDIR/raise.out")"
    tick "$S" '{"light_outcome":"escalate"}'
    expect_state "escalate after the raise" scrutiny
    expect_visits "$S" review_level_check 2
    expect_visits "$S" verification 0
fi

# ==============================================================================
echo "--- engine: an audited light run"

# audited_name <prefix>: the first <prefix>-<n> the audit selects.
audited_name() {
    local n=0
    while [ "$n" -lt 400 ]; do
        audit_at_main "$1-$n" && { printf '%s-%s\n' "$1" "$n"; return 0; }
        n=$((n + 1))
    done
    return 1
}
light_decisions() {
    koto decisions list "$1" --format v1 2>/dev/null \
        | jq -c '[.decisions[]?.decision | select(.kind == "verdict") | {outcome, what: .subject.what}]'
}

S=$(audited_name audited) || fail "no audited name found"
if [ -n "$S" ] && new_case "$S" "$SMALL" && choose_and_implement "$S" - code; then
    expect_state "an audited light run" light_review
    "$RL" audit "$S" && pass "review-level.sh audit picks $S, whose rules_commit is main" \
        || fail "review-level.sh audit does not pick $S (rules_commit $(koto context get "$S" review_level_bound.json 2>/dev/null | jq -r .rules_commit))"
    pass_light "$S"
    expect_state "its passed light panel" scrutiny
    expect_visits "$S" verification 0
    [ "$(light_decisions "$S")" = '[]' ] && pass "no audit decision before the full panels' verdicts" \
        || fail "decisions are [$(light_decisions "$S")]"
    pass_scrutiny "$S"
    expect_state "its passed scrutiny" review
    pass_review "$S"
    expect_state "its passed review, at light" qa_validation
    [ "$(light_decisions "$S")" = '[]' ] && pass "no decision while QA hasn't run" || fail "decisions are [$(light_decisions "$S")]"
    pass_qa "$S"
    expect_state "its passed QA" verification
    [ "$(light_decisions "$S")" = '[{"outcome":"pass","what":"light-audit/no-miss"}]' ] \
        && pass "the QA round's record left one no-miss decision" || fail "decisions are [$(light_decisions "$S")]"
    expect_visits "$S" light_review 1
    [ "$(ledger "$S" | jq -r 'select(.event == "from_facts") | .to')" = light ] \
        && pass "the audited run stays at light in the ledger" || fail "ledger is [$(ledger "$S")]"
fi

S=$(audited_name audited-miss) || fail "no audited name found"
if [ -n "$S" ] && new_case "$S" "$SMALL" && choose_and_implement "$S" - code; then
    pass_light "$S"
    expect_state "an audited light run's passed light panel" scrutiny
    # Two blocking findings recorded through panel-scope.sh --record, each with
    # the category its seat gave, and an advisory one with none: the miss
    # names the more severe category.
    record_round "$S" scrutiny '[{"seat":"completeness","findings":[{"severity":"blocking","summary":"a criterion has no implementation","category":"correctness"}]},{"seat":"justification","findings":[{"severity":"advisory","summary":"a reason could be clearer"}]},{"seat":"intent","findings":[{"severity":"blocking","summary":"the token is written to the log","category":"security"}]}]'
    GOT=$(koto context get "$S" verdict_ledger.json 2>/dev/null | jq -c '[.findings[] | select(.panel == "scrutiny") | "\(.severity):\(.category // "-")"] | sort')
    [ "$GOT" = '["advisory:-","blocking:correctness","blocking:security"]' ] \
        && pass "--record kept each blocking finding's category, and none on the advisory one" || fail "the ledger's scrutiny findings are $GOT"
    [ "$(light_decisions "$S")" = '[{"outcome":"fail","what":"light-audit/miss/security"}]' ] \
        && pass "the recorded blocking findings at the head the light seat passed left one miss, named by the security category" \
        || fail "decisions are [$(light_decisions "$S")]"
fi

git checkout -q main
cd "$WORKDIR" || exit 1

# ==============================================================================
echo "--- engine: a person override"

# The four panel verdict directives give the run the command that records a
# person's override, naming the person and the surface, and keep an unattended
# run from recording one.
for pg in scrutiny:scrutiny_verdict review:review_verdict qa_validation:qa_verdict light_review:light_verdict; do
    st=${pg%%:*} g=${pg#*:}
    D=$(jq -r --arg s "$st" '.states[$s].directive // ""' "$COMPILED" 2>/dev/null)
    case "$D" in
        *"koto overrides record {{SESSION_NAME}} --gate $g --rationale \"<the person's words>\" --by person:<handle> --surface <terminal|forge|relay>"*) \
            pass "$st's directive names the person override of $g" ;;
        *) fail "$st's directive does not name the person override of $g" ;;
    esac
    case "$D" in *'`--link <url>`'*'`relay`'*) pass "$st's directive adds --link for relay" ;;
        *) fail "$st's directive does not add --link for relay" ;; esac
    case "$D" in *"after the person says so"*) pass "$st's directive runs it after the person says so" ;;
        *) fail "$st's directive does not wait for the person" ;; esac
    case "$D" in *"unattended run"*"records no person override"*) pass "$st's directive records none unattended" ;;
        *) fail "$st's directive does not keep an unattended run from recording one" ;; esac
done

# A fixture session with an overridable level_floor gate: an override recorded
# with a person decider reads back with the person and the link, and
# review-level.sh report still counts it. koto's `overrides list` items carry
# no decider, so the person and the link are read from the decision koto
# recorded with the override.
mkdir -p "$WORKDIR/override-fixture"
cat > "$WORKDIR/override-fixture/t.md" <<'EOF'
---
name: override-fixture
version: "1.0"
initial_state: hold
states:
  hold:
    gates:
      level_floor:
        type: command
        command: 'exit 1'
        override_default:
          exit_code: 0
          error: ""
    transitions:
      - target: done
        when:
          gates.level_floor.exit_code: 0
  done:
    terminal: true
---
## hold

Hold on level_floor.

## done

Done.
EOF
S=person-override
if koto init "$S" --template "$WORKDIR/override-fixture/t.md" >/dev/null 2>&1; then
    if koto overrides record "$S" --gate level_floor --rationale "ada: let it through" \
        --by person:ada --surface relay --link https://example.com/x >/dev/null 2>&1; then
        pass "an override with --by person:ada --surface relay --link is recorded"
    else
        fail "koto refused the person override"
    fi
    GOT=$(koto overrides list "$S" 2>/dev/null | jq -r '[.overrides.items[] | "\(.gate)|\(.rationale)"] | join(",")')
    [ "$GOT" = "level_floor|ada: let it through" ] && pass "koto overrides list lists it" \
        || fail "koto overrides list has [$GOT]"
    GOT=$(koto decisions list "$S" --format v1 --decider person 2>/dev/null \
        | jq -r '[.. | objects | select(.kind? == "gate-pass") | .decider | "\(.kind):\(.handle.value)|\(.surface)|\(.link)"] | unique | join(",")')
    [ "$GOT" = "person:ada|relay|https://example.com/x" ] && pass "the recorded decision names person:ada, relay and the link" \
        || fail "the recorded decision has [$GOT]"
    # The column is found by its header name, `overrides`, not by position.
    GOT=$(bash "$RL" report "$S" 2>/dev/null \
        | awk -F'\t' 'NR == 1 { for (i = 1; i <= NF; i++) if ($i == "overrides") c = i } NR == 2 && c { print $c }')
    [ "$GOT" = 1 ] && pass "review-level.sh report counts the person override" \
        || fail "review-level.sh report counts [$GOT] overrides"
else
    fail "the override fixture session did not open"
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
