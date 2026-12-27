#!/usr/bin/env bash
# leg-result_test.sh -- does a /work-on run bound to a caller's leg
# (--koto-leg) resolve that leg with its named result fields? (#995, #2677)
# Part of the work-on skill
#
# koto builds a bound leg's promoted payload from a `result:` map on the
# terminal the run lands in. A root run reaches `done` or
# `done_already_complete` through `result_report`, whose evidence schema
# requires `outcome`, `step` and `reason`, and `result_check`, whose
# result-fields.sh gate caps `step`, `reason`, `artifact` and `record` and
# requires the pull request on a run that opened one. `pr_creation` writes
# `pr_url` on its created edge. A child's fields are written on its edge
# into done, and the failure terminals fill `outcome`, `step` and `reason`
# from literals and the failure reason. A coordinator reads `pr` with
# state-common.sh's lib_report_pr.
#
# This file checks two things:
#
#   1. Static, no engine: the shipped template carries the assignment on the
#      created edge, both success terminals and done_blocked declare the
#      fields, result_report requires outcome, step and reason, and
#      result_check runs result-fields.sh.
#   2. Engine: a fixture built from the SHIPPED state blocks (pr_creation,
#      ci_monitor, ci_pass_counting, cascade_entry, closing_check,
#      result_report, result_check and the three terminals, extracted from the
#      template at run time, with the real result-fields.sh and a run-close.sh
#      that passes) is opened on a `work-on` leg
#      and driven to each terminal, and koto's record of the leg is read:
#        - root, created + pr_url, CI green, fields stated: done, with
#          outcome, step, reason and pr non-empty and the other seven fields
#          empty;
#        - a result_report submission without step is refused by koto;
#        - a reason over 500 characters, a step over 120 and an artifact
#          over 300 hold at result_check with a finding each, and a resubmit
#          with valid fields reaches done;
#        - the same as a child (ci_pass_counting straight to done): the
#          literal fields and the URL;
#        - created with no pr_url: held at pr_creation with pr_url_exact's
#          finding, and a resubmit with the URL goes on;
#        - a run held at result_check that submits result_status blocked ends
#          at done_blocked with the stated reason;
#        - done_already_complete with and without pr_url in context, and an
#          outcome that doesn't match the route held;
#        - done_blocked (no closing keyword): status failure, outcome
#          blocked, a non-empty reason, no pr.
#      The gh one-liners are replaced by fixed exits and the other gate
#      scripts by fakes under a fake PLUGIN_ROOT, as in
#      output-gates-routing_test.sh.
#
# Part 2 skips, loudly, when no koto with --koto-leg is on PATH (the bash 3.2
# floor leg has no koto).
#
# Usage: leg-result_test.sh
# Exit codes: 0 all pass (or the engine part skipped), 1 any failed, 2 the
# harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-fixture.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
TEMPLATE="$SKILL_DIR/koto-templates/work-on.md"
REAL_ROOT=$(cd "$SKILL_DIR/../.." && pwd)
COORD_SCRIPTS="$REAL_ROOT/skills/coordinate/scripts"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }

[ -f "$TEMPLATE" ] || { echo "template not found: $TEMPLATE" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "jq is required to run this suite" >&2; exit 2; }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/leg-result.XXXXXX") || exit 1
WORKDIR=$(cd -P "$WORKDIR" && pwd -P) || exit 1
cleanup() { case "${WORKDIR:-}" in */leg-result.*) rm -rf "$WORKDIR" ;; esac; return 0; }
ktg_on_exit cleanup

# extract_state <name>: the state's block from the template's frontmatter.
extract_state() {
    awk -v want="  $1:" '
        $0 == want { found = 1; print; next }
        found && /^  [a-zA-Z_][a-zA-Z0-9_]*:$/ { exit }
        found && /^---$/ { exit }
        found { print }
    ' "$TEMPLATE"
}

# --- 1. static -----------------------------------------------------------------------

echo "--- the shipped template"

# The created edge into ci_monitor, from its `- target:` line to the next one.
CREATED_EDGE=$(extract_state pr_creation | awk '
    /^      - target: ci_monitor$/ { on = 1; print; next }
    on && /^      - target:/ { exit }
    on { print }')
# shellcheck disable=SC2016 # the ${...} is koto's, matched literally
if grep -q '^          pr_url: "\${evidence.pr_url}"$' <<<"$CREATED_EDGE"; then
    pass "pr_creation's created edge writes pr_url from the evidence"
else
    fail "pr_creation's created edge does not write pr_url: [$CREATED_EDGE]"
fi
for t in "done" done_already_complete; do
    BLOCK=$(extract_state "$t")
    # shellcheck disable=SC2016 # the ${...} is koto's, matched literally
    if grep -q '^      pr: "\${context.pr_url}"$' <<<"$BLOCK"; then
        pass "$t declares result pr from context.pr_url"
    else
        fail "$t does not declare result pr: [$BLOCK]"
    fi
    for f in outcome step reason artifact record; do
        # shellcheck disable=SC2016 # the ${...} is koto's, matched literally
        if grep -q "^      $f: \"\\\${context.result_$f}\"\$" <<<"$BLOCK"; then
            pass "$t declares result $f from context.result_$f"
        else
            fail "$t does not declare result $f: [$BLOCK]"
        fi
    done
done
BLOCK=$(extract_state done_blocked)
for f in outcome step reason; do
    if grep -q "^      $f: ." <<<"$BLOCK"; then
        pass "done_blocked declares result $f"
    else
        fail "done_blocked does not declare result $f: [$BLOCK]"
    fi
done
BLOCK=$(extract_state result_report)
for f in outcome step reason; do
    if printf '%s\n' "$BLOCK" | awk -v f="      $f:" '$0 == f { on = 1; next } on && /^      [a-z_]+:$/ { exit } on && /required: true/ { found = 1 } END { exit !found }'; then
        pass "result_report requires $f"
    else
        fail "result_report does not require $f: [$BLOCK]"
    fi
done
if extract_state result_check | grep -q 'skills/work-on/scripts/result-fields.sh" check'; then
    pass "result_check runs result-fields.sh check"
else
    fail "result_check does not run result-fields.sh check"
fi
# validation_exit's reason is ${context.failure_reason}, so each validation
# state's exit edge (to decide_first, in front of validation_exit) writes it,
# or the reason is empty or a stale one from an earlier lap.
for s in task_validation post_research_validation plan_validation; do
    # shellcheck disable=SC2016 # the ${...} is koto's, matched literally
    if grep -q "^          failure_reason: \"$s exit: \${evidence.rationale}\"\$" <<<"$(extract_state "$s")"; then
        pass "$s's exit edge writes failure_reason from its rationale"
    else
        fail "$s's exit edge writes no failure_reason"
    fi
done

# --- 2. engine -----------------------------------------------------------------------

if ! command -v koto >/dev/null 2>&1 || ! koto init --help 2>/dev/null | grep -q -- '--koto-leg'; then
    echo
    echo "SKIP: no koto with --koto-leg on PATH -- the engine cases did not run"
    echo
    echo "leg-result_test: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
fi

echo "--- a leg-bound run's result"

# Sessions and requests live under a temporary HOME, out of the developer's
# $HOME/.koto.
export HOME="$WORKDIR/home"
mkdir -p "$HOME"
REPO="$WORKDIR/repo"
mkdir -p "$REPO"
(cd "$REPO" && git init -q . && git config user.email t@example.com && git config user.name t \
    && git commit -q --allow-empty -m "chore: init" && git checkout -q -b feature/x) >/dev/null 2>&1 \
    || { echo "could not create the fixture repository" >&2; exit 2; }

# The fake plugin root. check-pr-output.sh passes, and so do red-first.sh and
# test-change.sh (ci_pass_counting's gates); find-anchor-plan.sh finds no PLAN
# (exit 1); session-role.sh prints the word in $RC_DIR/role (default root).
FAKE_ROOT="$WORKDIR/plugin"
RC_DIR="$WORKDIR/rc"
mkdir -p "$FAKE_ROOT/skills/work-on/scripts" "$RC_DIR"
printf '#!/usr/bin/env bash\nexit 0\n' > "$FAKE_ROOT/skills/work-on/scripts/check-pr-output.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$FAKE_ROOT/skills/work-on/scripts/red-first.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$FAKE_ROOT/skills/work-on/scripts/test-change.sh"
printf '#!/usr/bin/env bash\nexit 1\n' > "$FAKE_ROOT/skills/work-on/scripts/find-anchor-plan.sh"
cat > "$FAKE_ROOT/skills/work-on/scripts/session-role.sh" <<EOF
#!/usr/bin/env bash
if [ -f "$RC_DIR/role" ]; then cat "$RC_DIR/role"; else echo root; fi
EOF
# result_check's gate and pr_creation's pr_url_exact are the real scripts, not
# fakes.
# run-close.sh passes: scripts/run-close_test.sh drives the closing step and the
# brief through the shipped states with the real one. Asked is-child, it says
# no.
mkdir -p "$FAKE_ROOT/scripts"
printf '#!/usr/bin/env bash\n[ "${1:-}" != is-child ]\n' > "$FAKE_ROOT/scripts/run-close.sh"
chmod +x "$FAKE_ROOT/scripts/run-close.sh"
cp "$SCRIPT_DIR/result-fields.sh" "$FAKE_ROOT/skills/work-on/scripts/result-fields.sh"
cp "$SCRIPT_DIR/check-pr-url.sh" "$FAKE_ROOT/skills/work-on/scripts/check-pr-url.sh"
chmod +x "$FAKE_ROOT"/skills/work-on/scripts/*

# stub_block <block> <gate=exit>...: the named gates' commands replaced by
# fixed exits, keyed on the gate name above each command.
stub_block() {
    local block="$1"; shift
    printf '%s\n' "$block" | awk -v stubs="$*" '
        BEGIN { n = split(stubs, a, " "); for (i = 1; i <= n; i++) { split(a[i], kv, "="); ex[kv[1]] = kv[2] } }
        /^      [a-z_]+:$/ { gate = $1; sub(/:$/, "", gate) }
        /^        command:/ { if (gate in ex) { print "        command: \"exit " ex[gate] "\""; next } }
        # The rule-distance probe gates pass, as they do for a run in no arm;
        # probe_test.sh and probe-routes_test.sh exercise them.
        /^        command:/ { if (gate == "probe_ack" || gate == "probe_value_absent") { print "        command: \"exit 0\""; next } }
        { print }'
}

# build <dir> <gate=exit>...: a fixture named work-on.md, since koto admits a
# session to a leg by its template's file name. `start` routes to the shipped
# pr_creation (go: pr) or, as analysis's already-complete edge does, to the
# shipped closing_check with result_route already_complete (go: already); the
# shipped ci_monitor, ci_pass_counting, cascade_entry, result_report,
# result_check, done, done_already_complete, release_issue (the hand-back
# every stop at done_blocked passes; with no issue-take.sh under the fake root
# it passes at once) and done_blocked follow, and any other target is a stub
# terminal.
build() {
    local dir="$1"; shift
    local s blocks="" t stubs="" already=closing_check
    local states="pr_creation ci_monitor ci_pass_counting cascade_entry closing_check result_report result_check"
    # BEFORE_CLOSING=1: the states as a run opened before closing_check has
    # them, with result_report from its fixture.
    [ -z "${BEFORE_CLOSING:-}" ] || states="pr_creation ci_monitor ci_pass_counting cascade_entry result_report result_check"
    local shipped="pr_creation ci_monitor ci_pass_counting cascade_entry closing_check result_report result_check done done_already_complete release_issue done_blocked"
    for s in $states; do
        if [ -n "${BEFORE_CLOSING:-}" ] && [ "$s" = result_report ]; then
            blocks="$blocks$(cat "$SCRIPT_DIR/fixtures/leg-result/result_report.before-closing.txt")
"
            continue
        fi
        blocks="$blocks$(stub_block "$(extract_state "$s")" "$@")
"
    done
    if [ -n "${BEFORE_CLOSING:-}" ]; then
        blocks="$(printf '%s\n' "$blocks" | sed 's/^      - target: closing_check$/      - target: result_report/')
"
        shipped=$(printf '%s' "$shipped" | sed 's/ closing_check / /')
        already=result_report
    fi
    for t in $(printf '%s\n' "$blocks" | awk '/^      - target:/ && $3 != "unit_ended" { print $3 }' | sort -u); do
        case " $shipped " in *" $t "*) ;; *) stubs="$stubs $t" ;; esac
    done
    {
        printf '%s\n' '---' 'name: work-on' 'version: "1.0"' \
            'description: Fixture driving work-on.md to its terminals on a leg.' 'initial_state: start' \
            'variables:' \
            '  ISSUE_NUMBER:' '    description: issue' '    required: false' \
            '  ISSUE_REPO:' '    description: issue repository' '    required: false' \
            '  PLUGIN_ROOT:' '    description: plugin root' '    required: false' \
            '  SHARED_BRANCH:' '    description: shared branch' '    required: false' \
            '  PLAN_DOC:' '    description: plan' '    required: false' \
            '  VERIFICATION:' '    description: verification' '    required: false' \
            '    default: local' '    values: [local, hosted-ci]' \
            '  VERIFICATION_DEFERRAL_REASON:' '    description: deferral reason' '    required: false' \
            '  CI_WAIT:' '    description: what ci_monitor waits on, which the ci_passing command reads' '    required: false' \
            '  DELIVERY:' '    description: delivery, which the closing_keyword command reads' '    required: false' \
            '    default: closes' '    values: [closes, partial]' \
            '  PROBE_NEAR_RULE:' '    description: the probe_near capture pr_creation reads' '    required: false' \
            'states:' '  start:' '    accepts:' '      go:' '        type: enum' \
            '        values: [pr, already]' '        required: true' '    transitions:' \
            '      - target: pr_creation' '        when:' '          go: pr' \
            "      - target: $already" '        when:' '          go: already' \
            '        context_assignments:' '          result_route: already_complete'
        printf '%s' "$blocks"
        for s in "done" done_already_complete release_issue done_blocked; do
            extract_state "$s"
        done
        for t in $stubs; do
            printf '%s\n' "  $t:" '    terminal: true'
        done
        printf '%s\n' '---' '' '## start' '' 'Start.'
        for s in $shipped $stubs; do
            printf '%s\n' '' "## $s" '' 'Stub.'
        done
    } > "$dir/work-on.md"
    # The cut-out states name unit_ended: its shipped declarations.
    unit_ended_fixture "$TEMPLATE" "$dir/work-on.md"
}

N=0
# open_leg <gate=exit>...: builds a fixture, creates a request with a
# `work-on` leg and opens a session bound to it. Sets S, REQ and DIR.
open_leg() {
    N=$((N + 1))
    DIR="$WORKDIR/f$N"
    S="lr-$N"
    mkdir -p "$DIR"
    build "$DIR" "$@"
    REQ=$(cd "$REPO" && koto request create \
        --with-data '{"legs":[{"name":"work-on","role":"work-on","template":"work-on.md","inputs":{}}]}' \
        --requested-by test --coordinator-of-record test 2>"$DIR/req.err" | jq -r '.request_id // empty')
    [ -n "$REQ" ] || { fail "case $N: koto request create: $(head -c 300 "$DIR/req.err")"; return 1; }
    (cd "$REPO" && koto init "$S" --template "$DIR/work-on.md" --var PLUGIN_ROOT="$FAKE_ROOT" \
        --var ISSUE_NUMBER=7 --koto-leg "$REQ:work-on") >"$DIR/init.out" 2>&1 \
        || { fail "case $N: koto init: $(head -c 300 "$DIR/init.out")"; return 1; }
}
tick() { (cd "$REPO" && koto next "$S" --no-cleanup "$@") >"$DIR/tick.out" 2>&1; }
state() { (cd "$REPO" && koto status "$S" 2>/dev/null) | jq -r '.current_state // "none"'; }
leg() { (cd "$REPO" && koto request get "$REQ" 2>/dev/null) | jq -c "(.request // .) | .legs[\"work-on\"]$1"; }

# report_pr: what coordinate's lib_report_pr reads from koto's record of the
# leg, the reader the payload exists for.
report_pr() {
    # HERE, PROG and UNIT_LEG are state-common.sh's inputs.
    # shellcheck disable=SC1091,SC2034
    (
        HERE="$COORD_SCRIPTS" PROG=leg-result_test
        . "$COORD_SCRIPTS/state-common.sh"
        UNIT_LEG="leg $REQ:work-on"
        cd "$REPO" && lib_report_pr && printf '%s' "$REPORT_PR"
    )
}

URL=https://github.com/o/r/pull/7
CREATED="{\"pr_status\":\"created\",\"pr_url\":\"$URL\"}"

PR_FIELDS='{"outcome":"pr_ready","step":"ci_green","reason":"CI passed on the pull request"}'
# long <n>: n characters of x.
long() { printf '%*s' "$1" '' | tr ' ' x; }
# finding <rule>: did the last tick name the result-fields rule?
has_finding() { grep -q "result-fields/$1" "$DIR/tick.out"; }

# 1. A root run: created, CI green, no PLAN behind it, fields stated, done.
if open_leg closing_keyword=0 ci_passing=0 merge_state_clean=0; then
    tick --with-data '{"go":"pr"}'
    tick --with-data "$CREATED"
    eq "root: created with CI green stops at result_report" result_report "$(state)"
    tick --with-data "$PR_FIELDS"
    eq "root: the stated fields end at done" "done" "$(state)"
    eq "root: pr_url is in context" "$URL" "$(cd "$REPO" && koto context get "$S" pr_url 2>/dev/null)"
    eq "root: the leg's result was promoted" '"promoted"' "$(leg .result_source)"
    eq "root: the leg records done" '"done"' "$(leg .result_final_state)"
    eq "root: the leg's status is success" '"success"' "$(leg .result.status)"
    eq "root: the leg's payload carries the pull request" "\"$URL\"" "$(leg .result.payload.pr)"
    eq "root: outcome" '"pr_ready"' "$(leg .result.payload.outcome)"
    eq "root: step" '"ci_green"' "$(leg .result.payload.step)"
    eq "root: reason" '"CI passed on the pull request"' "$(leg .result.payload.reason)"
    for f in artifact version scope host record successor successor_id; do
        eq "root: $f is empty" "" "$(leg ".result.payload.$f // \"\"" | jq -r .)"
    done
    eq "root: the payload lists nothing missing" null "$(leg .result.payload.missing)"
    if [ -f "$COORD_SCRIPTS/state-common.sh" ]; then
        eq "root: lib_report_pr reads the pull request" "$URL" "$(report_pr)"
    fi
fi

# 2. A result_report submission that leaves out step is refused by koto.
if open_leg closing_keyword=0 ci_passing=0 merge_state_clean=0; then
    tick --with-data '{"go":"pr"}'
    tick --with-data "$CREATED"
    tick --with-data '{"outcome":"pr_ready","reason":"CI passed"}'
    RC=$?
    eq "no step: koto refuses the submission" refused "$([ "$RC" -ne 0 ] && echo refused || echo "accepted")"
    grep -q 'required field missing' "$DIR/tick.out" && pass "no step: the refusal names the missing field" ||
        fail "no step: the refusal does not name the missing field: $(head -c 400 "$DIR/tick.out")"
    eq "no step: the run stays at result_report" result_report "$(state)"
    eq "no step: the leg is still open" '"open"' "$(leg .disposition)"
fi

# 3. Fields over their caps hold at result_check with a finding each; a
# resubmit with valid fields goes on to done.
if open_leg closing_keyword=0 ci_passing=0 merge_state_clean=0; then
    tick --with-data '{"go":"pr"}'
    tick --with-data "$CREATED"
    tick --with-data "{\"outcome\":\"pr_ready\",\"step\":\"$(long 121)\",\"reason\":\"$(long 501)\",\"artifact\":\"$(long 301)\"}"
    eq "over the caps: the run holds at result_check" result_check "$(state)"
    has_finding reason-too-long && pass "over the caps: the reason's cap is named" || fail "over the caps: no reason-too-long finding: $(head -c 600 "$DIR/tick.out")"
    has_finding step-too-long && pass "over the caps: the step's cap is named" || fail "over the caps: no step-too-long finding"
    has_finding artifact-too-long && pass "over the caps: the artifact's cap is named" || fail "over the caps: no artifact-too-long finding"
    eq "over the caps: the leg is still open" '"open"' "$(leg .disposition)"
    tick --with-data '{"result_status":"resubmit"}'
    eq "over the caps: resubmit goes back to result_report" result_report "$(state)"
    tick --with-data "{\"outcome\":\"pr_ready\",\"step\":\"$(long 120)\",\"reason\":\"$(long 500)\",\"record\":\"$(long 300)\"}"
    eq "at the caps: the fields end at done" "done" "$(state)"
fi

# 4. A child of /execute: ci_pass_counting goes straight to done with the
# fields its edge writes.
printf 'child\n' > "$RC_DIR/role"
if open_leg closing_keyword=0 ci_passing=0 merge_state_clean=0; then
    tick --with-data '{"go":"pr"}'
    tick --with-data "$CREATED"
    eq "child: created with CI green ends at done" "done" "$(state)"
    eq "child: the leg's payload carries the pull request" "\"$URL\"" "$(leg .result.payload.pr)"
    eq "child: outcome" '"pr_ready"' "$(leg .result.payload.outcome)"
    eq "child: step" '"ci_pass_counting"' "$(leg .result.payload.step)"
    eq "child: reason is set" true "$(leg '.result.payload.reason | length > 0')"
fi
rm -f "$RC_DIR/role"

# 5. created sent without pr_url holds at pr_creation until the URL comes.
# After that, a run held at result_check can still leave as blocked.
if open_leg closing_keyword=0 ci_passing=0 merge_state_clean=0; then
    tick --with-data '{"go":"pr"}'
    tick --with-data '{"pr_status":"created"}'
    eq "no pr_url: the run holds at pr_creation" pr_creation "$(state)"
    grep -q 'pr-url/not-exact' "$DIR/tick.out" && pass "no pr_url: the finding says what to submit" || fail "no pr_url: no pr-url/not-exact finding: $(head -c 600 "$DIR/tick.out")"
    eq "no pr_url: the leg is still open" '"open"' "$(leg .disposition)"
    tick --with-data "$CREATED"
    eq "no pr_url: a resubmit with the URL goes on" result_report "$(state)"
    tick --with-data "{\"outcome\":\"pr_ready\",\"step\":\"$(long 121)\",\"reason\":\"CI passed\"}"
    eq "blocked: the run holds at result_check" result_check "$(state)"
    tick --with-data '{"result_status":"blocked","failure_reason":"the step cannot be stated"}'
    eq "blocked: ends at done_blocked" done_blocked "$(state)"
    eq "blocked: the leg's status is failure" '"failure"' "$(leg .result.status)"
    eq "blocked: reason carries the stated failure" '"result_check blocked: the step cannot be stated"' "$(leg .result.payload.reason)"
fi

ALREADY='{"outcome":"already_complete","step":"analysis","reason":"every criterion was already met"}'
# 6. done_already_complete with a pull request recorded (an earlier lap
# opened one).
if open_leg; then
    printf '%s' "$URL" | (cd "$REPO" && koto context add "$S" pr_url) >/dev/null 2>&1
    tick --with-data '{"go":"already"}'
    tick --with-data "$ALREADY"
    eq "already, with a pull request: the run ends at done_already_complete" done_already_complete "$(state)"
    eq "already, with a pull request: the leg records done_already_complete" '"done_already_complete"' "$(leg .result_final_state)"
    eq "already, with a pull request: the payload carries it" "\"$URL\"" "$(leg .result.payload.pr)"
    eq "already, with a pull request: outcome" '"already_complete"' "$(leg .result.payload.outcome)"
fi

# 7. done_already_complete with none: pr is empty and koto names it missing,
# which a coordinator reads as naming no pull request.
if open_leg; then
    tick --with-data '{"go":"already"}'
    tick --with-data "$ALREADY"
    eq "already, none: the run ends at done_already_complete" done_already_complete "$(state)"
    eq "already, none: the leg's status is success" '"success"' "$(leg .result.status)"
    eq "already, none: pr is empty" '""' "$(leg .result.payload.pr)"
    eq "already, none: koto lists pr as missing" '["pr"]' "$(leg .result.payload.missing)"
    if [ -f "$COORD_SCRIPTS/state-common.sh" ]; then
        eq "already, none: lib_report_pr reads no pull request" "" "$(report_pr)"
    fi
fi

# 8. An outcome that doesn't match how the run got to result_report holds.
if open_leg; then
    tick --with-data '{"go":"already"}'
    tick --with-data "$PR_FIELDS"
    eq "mismatched outcome: the run holds at result_check" result_check "$(state)"
    has_finding outcome-route && pass "mismatched outcome: the route is named" || fail "mismatched outcome: no outcome-route finding"
fi

# 9. done_blocked: a body without the closing keyword. outcome, step and
# reason are filled, with no pr.
if open_leg closing_keyword=1 ci_passing=0 merge_state_clean=0; then
    tick --with-data '{"go":"pr"}'
    tick --with-data "$CREATED"
    eq "blocked: a body without the closing keyword ends at done_blocked" done_blocked "$(state)"
    eq "blocked: the leg records done_blocked" '"done_blocked"' "$(leg .result_final_state)"
    eq "blocked: the leg's status is failure" '"failure"' "$(leg .result.status)"
    eq "blocked: outcome" '"blocked"' "$(leg .result.payload.outcome)"
    eq "blocked: step" '"done_blocked"' "$(leg .result.payload.step)"
    eq "blocked: reason is the failure reason" true "$(leg '.result.payload.reason | startswith("pr_creation:")')"
    eq "blocked: the payload has no pr" false "$(leg '.result.payload // {} | has("pr")')"
fi

# 10. A run opened before closing_check existed keeps its own states and runs
# these scripts after an upgrade. It must still end, on both routes, with
# nothing asking for the new state: run-close.sh fails here if it's called.
BEFORE_CLOSING=1
printf '#!/usr/bin/env bash\necho "$*" >> "%s"\nexit 1\n' "$WORKDIR/run-close.calls" > "$FAKE_ROOT/scripts/run-close.sh"
if open_leg closing_keyword=0 ci_passing=0 merge_state_clean=0; then
    # Outside its comments: cascade_entry's name the state.
    grep -v '^ *#' "$DIR/work-on.md" | grep -c closing_check >/dev/null && fail "before closing_check: the fixture holds the new state" ||
        pass "before closing_check: the fixture holds no closing_check"
    tick --with-data '{"go":"pr"}'
    tick --with-data "$CREATED"
    eq "before closing_check: CI green stops at result_report" result_report "$(state)"
    tick --with-data "$PR_FIELDS"
    eq "before closing_check: the run ends at done" "done" "$(state)"
    eq "before closing_check: the payload carries the pull request" "\"$URL\"" "$(leg .result.payload.pr)"
    eq "before closing_check: outcome" '"pr_ready"' "$(leg .result.payload.outcome)"
fi
if open_leg; then
    tick --with-data '{"go":"already"}'
    tick --with-data "$ALREADY"
    eq "before closing_check: already complete ends at done_already_complete" done_already_complete "$(state)"
fi
[ ! -e "$WORKDIR/run-close.calls" ] && pass "before closing_check: nothing called run-close.sh" ||
    fail "before closing_check: run-close.sh was called: $(cat "$WORKDIR/run-close.calls")"
BEFORE_CLOSING=

echo
echo "leg-result_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
