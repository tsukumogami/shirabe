#!/usr/bin/env bash
# scope-template_test.sh -- static properties of skills/scope/koto-templates/scope.md
# that koto's compiler does not check for us.
#
#   - no transition assignment reads ${gates.<g>.<path>} over a command gate:
#     a command gate exposes only exit_code and error, so such a value can
#     never carry what a script printed (script output reaches a result only
#     through a default action writing context);
#   - every gate and default-action command quotes each {{VAR}} it uses;
#   - `intake` is the initial state, and its routing gates refuse overrides;
#   - the argument variables carry the constraints scope-open.sh relies on;
#   - done_refused and done_error are failure terminals whose result maps carry
#     the keys a coordinator reads;
#   - every terminal declares a result with `outcome`, and a walk of every edge
#     into every terminal finds `outcome` assigned from the closed set (and a
#     closed-set `step` on the error and refusal edges);
#   - resume_route runs resume-probe.sh as its one non-overridable gate and
#     sends each row code to the target Key Interfaces names;
#   - every edge into a cleanup state requires intent_declared to fail, beside
#     a parallel edge into the matching publish state, and each publish state
#     verifies with --verify --expect-intent and routes the failed step on a
#     non-overridable publish_step gate;
#   - exit_abandonment's gate matches the session key forced_artifact against
#     the four upstream paths (never the PLAN's), the abandonment and error
#     terminals carry that key, and no /scope script or gate greps the
#     abandonment marker or reads a PR body for its intent;
#   - executed_report takes no evidence and routes on non-overridable
#     context-matches gates; /scope ships no owned-pr script of its own;
#   - the frontmatter description's state count matches the states declared.
#   - the child-dispatch reference keeps a child's verdict and lists the
#     publishing and routing steps a child skips under the dispatch key.
#   - the /brief and /plan hops give whole invocations, with --upstream's path
#     right after the flag, and /charter's SKILL.md and both parents'
#     phase-resume.md say the same of the invocations they feed.
#
# Usage: bash skills/scope/scripts/scope-template_test.sh
# Exit 0 when every case holds. The compiled-template cases need koto and jq and
# are skipped with a message without them; the text cases need only bash and awk.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-view.sh" || exit 1

HERE="$(cd "$(dirname "$0")" && pwd)"
TEMPLATE="$HERE/../koto-templates/scope.md"

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

FRONT=$(awk 'NR == 1 && $0 == "---" { inside = 1; next } inside && $0 == "---" { exit } inside { print }' "$TEMPLATE")

# --- command gates never feed an assignment ------------------------------------------

# Every gate name whose declaration carries `type: command`.
COMMAND_GATES=$(printf '%s\n' "$FRONT" | awk '
    /^      [A-Za-z_][A-Za-z0-9_]*:[[:space:]]*$/ { name = $1; sub(/:$/, "", name); next }
    /^        type:[[:space:]]*command[[:space:]]*$/ && name != "" { print name }
' | sort -u)
if [ -z "$COMMAND_GATES" ]; then
    bad "command gates are found" "the parser found none; the template's shape changed"
else
    ok "command gates are found ($(printf '%s\n' "$COMMAND_GATES" | wc -l | tr -d ' '))"
fi
OFFENDERS=""
for g in $COMMAND_GATES; do
    hits=$(printf '%s\n' "$FRONT" | grep -n "\${gates\.$g\." || true)
    [ -n "$hits" ] && OFFENDERS="$OFFENDERS $g"
done
if [ -z "$OFFENDERS" ]; then
    ok "no assignment reads \${gates.<g>.<path>} over a command gate"
else
    bad "no assignment reads \${gates.<g>.<path>} over a command gate" "offending gates:$OFFENDERS"
fi

# --- every {{VAR}} in a command is quoted -----------------------------------------------

unquoted_commands() {
    local line stripped
    printf '%s\n' "$FRONT" | grep -E '^[[:space:]]+command:' | while IFS= read -r line; do
        # The YAML single quotes around the value are not shell quoting; drop
        # them, then every double-quoted segment. A {{ left over is unquoted.
        stripped=$(printf '%s' "${line#*command:}" | sed -e "s/^ *'//" -e "s/' *\$//" -e 's/"[^"]*"//g')
        case "$stripped" in
            *'{{'*) printf '%s\n' "$line" ;;
        esac
    done
}
UNQUOTED=$(unquoted_commands)
if [ -z "$UNQUOTED" ]; then
    ok "every gate and action command quotes each {{VAR}} it uses"
else
    bad "every gate and action command quotes each {{VAR}} it uses" "$UNQUOTED"
fi

# --- the description's state count ------------------------------------------------------

STATES=$(printf '%s\n' "$FRONT" | awk '/^states:/ { s = 1; next } s && /^  [a-z_][a-z_0-9]*:[[:space:]]*$/ { n++ } END { print n + 0 }')
WORD_HITS=$(grep -oE '(Twenty|Thirty|Forty)(-[a-z]+)? states' <<<"$FRONT")
WORD=$(sed 's/ states//' <<<"${WORD_HITS%%$'\n'*}")
num() {
    local tens=0 unit=0 w
    w=$(printf '%s' "$1" | tr 'A-Z' 'a-z')
    case "${w%%-*}" in twenty) tens=20 ;; thirty) tens=30 ;; forty) tens=40 ;; esac
    case "$w" in
        *-one) unit=1 ;; *-two) unit=2 ;; *-three) unit=3 ;; *-four) unit=4 ;; *-five) unit=5 ;;
        *-six) unit=6 ;; *-seven) unit=7 ;; *-eight) unit=8 ;; *-nine) unit=9 ;;
    esac
    printf '%s' $((tens + unit))
}
eq "the description's state count matches the states declared" "$STATES" "$(num "$WORD")"

# --- the compiled template --------------------------------------------------------------

if ! command -v koto >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    echo "SKIP: koto or jq not on PATH -- the compiled-template cases did not run"
    echo "passed: $PASS   failed: $FAIL"
    [ "$FAIL" -eq 0 ]
    exit $?
fi

OUT=$(koto template compile "$TEMPLATE" 2>/dev/null) || { bad "koto template compile passes" "$(koto template compile "$TEMPLATE" 2>&1 | tail -3)"; echo "passed: $PASS   failed: $FAIL"; exit 1; }
ok "koto template compile passes"
# The cases read the template without its edges to unit_ended.
J=$(unit_ended_view "$OUT") || { bad "the compiled template has a view without the unit_ended edges" "$OUT"; echo "passed: $PASS   failed: $FAIL"; exit 1; }
q() { printf '%s' "$J" | jq -c "$1"; }

eq "intake is the initial state" '"intake"' "$(q '.initial_state')"
eq "intake's gates are context-matches over intake_verdict, not overridable" \
    '[["context-matches","intake_verdict",false],["context-matches","intake_verdict",false]]' \
    "$(q '[.states.intake.gates[] | [.type, .key, .overridable]]')"
eq "intake's action captures RUN_INTENT" '"RUN_INTENT"' "$(q '.states.intake.default_action.capture_stdout_as')"
eq "intake routes to branch_check, done_refused, done_error" '["branch_check","done_refused","done_error"]' \
    "$(q '[.states.intake.transitions[] | .target]')"

eq "TOPIC: pattern, required, not rebindable" '["^[a-z0-9][a-z0-9-]*$",true,null]' \
    "$(q '.variables.TOPIC | [.pattern, .required, .rebind]')"
eq "INTENT_FLAG: pattern, empty default, not rebindable" '["^(continue|stop)?$",null,null]' \
    "$(q '.variables.INTENT_FLAG | [.pattern, (.default | if . == "" then null else . end), .rebind]')"
eq "PLUGIN_ROOT_PLACEMENT: only outside, required, rebindable" '["^outside$",true,true]' \
    "$(q '.variables.PLUGIN_ROOT_PLACEMENT | [.pattern, .required, .rebind]')"
eq "PLUGIN_ROOT: required and rebindable" '[true,true]' "$(q '.variables.PLUGIN_ROOT | [.required, .rebind]')"
eq "COORDINATION: closed values, default none" '[["none","coordinated","no-coordinated"],"none",null]' \
    "$(q '.variables.COORDINATION | [.values, .default, .rebind]')"
eq "EXEC_MODE: closed values, default interactive, rebindable" '[["auto","interactive","default"],"interactive",true]' \
    "$(q '.variables.EXEC_MODE | [.values, .default, .rebind]')"
eq "MAX_ROUNDS: 1 to 50 or empty, rebindable" '["^([1-9]|[1-4][0-9]|50)?$",true]' \
    "$(q '.variables.MAX_ROUNDS | [.pattern, .rebind]')"
eq "UPSTREAM: patterned, not rebindable" 'true' "$(q '.variables.UPSTREAM | (.pattern != null) and (.rebind != true)')"
eq "no user-settable INTENT variable" 'null' "$(q '.variables.INTENT')"

for t in done_refused done_error; do
    eq "$t is a failure terminal" '[true,true]' "$(q ".states.$t | [.terminal, .failure]")"
done
eq "done_refused's result carries the coordinator's keys" \
    '["intent","next","outcome","plan_execution_mode","plan_path","reason","recorded","requested","step"]' \
    "$(q '.states.done_refused.result | keys')"
eq "done_error's result carries the coordinator's keys" \
    '["exit","forced_artifact","intent","outcome","reason","recorded","requested","step"]' \
    "$(q '.states.done_error.result | keys')"

# --- terminals and their results -----------------------------------------------------

TERMINALS='["done_abandonment","done_cancelled","done_error","done_executed","done_full_run","done_re_evaluation","done_refused","done_republished","done_waiting","unit_ended"]'
eq "the ten terminals" "$TERMINALS" "$(q '[.states | to_entries[] | select(.value.terminal == true) | .key] | sort')"
eq "unit_ended is a failure terminal with its three fixed result keys" \
    '[true,true,{"outcome":"unit-ended","reason":"the unit this run was working on is over","step":"unit_ended"}]' \
    "$(q '.states.unit_ended | [.terminal, .failure, .result]' | jq -cS .)"
eq "every terminal declares a result with outcome" '[]' \
    "$(q '[.states | to_entries[] | select(.value.terminal == true) | select((.value.result.outcome // "") == "") | .key]')"
eq "every result key is drawn from the documented set" '[]' \
    "$(q '[.states[] | select(.terminal == true) | .result | keys[]] | unique
          - ["outcome","exit","intent","next","pr","pr_state","plan_path","plan_execution_mode","startable","boundary","via","reason","recorded","requested","step","forced_artifact","question"]')"

# Walk every edge into every terminal. A terminal whose result reads
# ${context.outcome} needs every edge landing there to assign outcome, from the
# closed set, and the error edges to assign a step from the closed set.
EDGES=$(q '[.states | to_entries[] | .key as $from | (.value.transitions // [])[]
            | select(.target | startswith("done_"))
            | {from: $from, to: .target, outcome: (.context_assignments.outcome // ""), step: (.context_assignments.step // "")}]')
eq "every edge into a terminal assigns outcome" '[]' \
    "$(printf '%s' "$EDGES" | jq -c '[.[] | select(.outcome == "") | "\(.from)->\(.to)"]')"
eq "every assigned outcome is in the closed set" '[]' \
    "$(printf '%s' "$EDGES" | jq -c '[.[] | select(.outcome | IN("scoped","handed-off-multi-pr","executed","re-evaluation","abandonment","cancelled","refused","error","waiting") | not) | "\(.from)->\(.to)=\(.outcome)"]')"
eq "each terminal receives only its own outcome" '[]' \
    "$(printf '%s' "$EDGES" | jq -c '[.[] | select(
        (.to == "done_full_run" and (.outcome | IN("scoped","handed-off-multi-pr") | not))
        or (.to == "done_republished" and (.outcome | IN("scoped","handed-off-multi-pr") | not))
        or (.to == "done_executed" and .outcome != "executed")
        or (.to == "done_re_evaluation" and .outcome != "re-evaluation")
        or (.to == "done_abandonment" and .outcome != "abandonment")
        or (.to == "done_cancelled" and .outcome != "cancelled")
        or (.to == "done_refused" and .outcome != "refused")
        or (.to == "done_error" and .outcome != "error")
        or (.to == "done_waiting" and .outcome != "waiting")) | "\(.from)->\(.to)"]')"
eq "every edge into done_error and done_refused assigns a step from the closed set" '[]' \
    "$(printf '%s' "$EDGES" | jq -c '[.[] | select(.to == "done_error" or .to == "done_refused")
        | select(.step | IN("scope:push","scope:pr-create","scope:intake","scope:resume-probe","scope:refused") | not) | "\(.from)->\(.to)"]')"
eq "done_executed reports the owned PR the script recorded" '["${context.executed_pr}","${context.executed_pr_state}"]' \
    "$(q '.states.done_executed.result | [.pr, .pr_state]')"

# --- resume_route ----------------------------------------------------------------------

eq "branch_check's success edges go to resume_route" '["resume_route","resume_route","bail"]' \
    "$(q '[.states.branch_check.transitions[] | .target]')"
eq "resume_route has one gate, running resume-probe.sh, not overridable" '[["ladder","command",true,false]]' \
    "$(q '[.states.resume_route.gates | to_entries[] | [.key, .value.type, (.value.command | test("scripts/resume-probe\\.sh")), .value.overridable]]')"
eq "resume_route routes each probe code to its row's target" \
    '{"10":"setup","11":"setup","12":"setup","2":"done_error","20":"discovery","21":"hop_select","22":"finalize","24":"resume_stale","25":"resume_malformed","26":"resume_exit_set","27":"publish_full_run","28":"publish_re_evaluation","29":"publish_abandonment","40":"republish","41":"done_refused","42":"done_refused","43":"resume_draft","44":"executed_report","45":"resume_boundary","46":"resume_draft","47":"resume_boundary","48":"resume_draft","49":"setup","50":"resume_draft","60":"setup","61":"setup","62":"setup","63":"setup"}' \
    "$(q '[.states.resume_route.transitions[] | {key: (.when["gates.ladder.exit_code"] | tostring), value: .target}] | from_entries' | jq -cS .)"
eq "row 41 refuses as plan-active and row 42 as plan-done with next=/release" '[["plan-active",null],["plan-done","/release {{TOPIC}}"]]' \
    "$(q '[.states.resume_route.transitions[] | select(.target == "done_refused") | [.context_assignments.reason, .context_assignments.next]]')"
eq "row 2 ends scope:resume-probe" '"scope:resume-probe"' \
    "$(q '.states.resume_route.transitions[] | select(.when["gates.ladder.exit_code"] == 2) | .context_assignments.step')"

# --- publish ---------------------------------------------------------------------------

for s in exit_full_run full_run_blocked exit_re_evaluation exit_abandonment; do
    eq "$s carries intent_declared" '"test \"{{RUN_INTENT}}\" != none"' "$(q ".states.$s.gates.intent_declared.command")"
done
eq "every edge into a cleanup state requires intent_declared to fail" '[]' \
    "$(q '[.states | to_entries[] | .key as $from | (.value.transitions // [])[]
           | select(.target | startswith("cleanup_")) | select($from | startswith("publish_") | not)
           | select(.when["gates.intent_declared.exit_code"] != 1) | "\($from)->\(.target)"]')"
eq "each cleanup edge has a parallel publish edge on exit code 0" '[]' \
    "$(q '[.states | to_entries[] | .key as $from | .value.transitions as $t | ($t // [])[]
           | select(.target | startswith("cleanup_")) | select($from | startswith("publish_") | not)
           | . as $c | ($c.target | sub("^cleanup_"; "publish_")) as $p
           | select([$t[] | select(.target == $p and .when["gates.intent_declared.exit_code"] == 0
                     and ((.when | del(.["gates.intent_declared.exit_code"])) == ($c.when | del(.["gates.intent_declared.exit_code"]))))] | length != 1)
           | "\($from)->\($c.target)"]')"
for s in publish_full_run publish_re_evaluation publish_abandonment republish; do
    eq "$s verifies with --verify --expect-intent RUN_INTENT" 'true' \
        "$(q ".states.$s.gates.published.command | test(\"publish-scoping-pr\\\\.sh\\\" --topic \\\"{{TOPIC}}\\\" --verify --expect-intent \\\"{{RUN_INTENT}}\\\"\")")"
    eq "$s verifies with this run's identity (--session scope-TOPIC)" 'true' \
        "$(q ".states.$s.gates.published.command | test(\"--verify --expect-intent \\\"{{RUN_INTENT}}\\\" --session \\\"scope-{{TOPIC}}\\\"\")")"
    eq "$s routes the failed step on publish_step, not overridable" '["context-matches","publish_step","^scope:push$",false]' \
        "$(q ".states.$s.gates.publish_push | [.type, .key, .pattern, .overridable]")"
    eq "$s: only the push arm assigns scope:push" 'true' \
        "$(q "[.states.$s.transitions[] | select(.target == \"done_error\") | [.when[\"gates.publish_push.matches\"], .context_assignments.step]]
              | all(if .[0] == true then .[1] == \"scope:push\" else .[1] == \"scope:pr-create\" end)")"
done
eq "republish has no default action" 'null' "$(q '.states.republish.default_action')"
eq "republish_record runs record-scope-exit.sh" 'true' \
    "$(q '.states.republish_record.default_action.command | test("scripts/record-scope-exit\\.sh")')"

# --- executed_report ----------------------------------------------------------------------

eq "executed_report's action is record-executed-report.sh" 'true' \
    "$(q '.states.executed_report.default_action.command | test("scripts/record-executed-report\\.sh")')"
eq "executed_report takes no evidence" 'null' "$(q '.states.executed_report.accepts')"
eq "executed_report routes only on non-overridable context-matches gates" '[["context-matches","executed_pr_state",false],["context-matches","executed_verdict",false]]' \
    "$(q '[.states.executed_report.gates[] | [.type, .key, .overridable]]')"

# --- held-own.sh is the shared one ----------------------------------------------------------

REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
if [ -n "$(git -C "$REPO_ROOT" ls-files 'skills/scope/**/owned-pr*' 'skills/scope/**/held-own*' 2>/dev/null)" ]; then
    bad "/scope ships no ownership script of its own" "$(git -C "$REPO_ROOT" ls-files 'skills/scope/**/owned-pr*' 'skills/scope/**/held-own*')"
else
    ok "/scope ships no ownership script of its own"
fi
CALLS=$(grep -rn 'owned-pr\.sh\|/held-own\.sh' "$HERE" --include='*.sh' | grep -v '_test\.sh:' | grep -v ':[[:space:]]*#' | grep -v '/execute/scripts/held/held-own\.sh' || true)
if [ -z "$CALLS" ]; then
    ok "every ownership lookup resolves to skills/execute/scripts/held/held-own.sh"
else
    bad "every ownership lookup resolves to skills/execute/scripts/held/held-own.sh" "$CALLS"
fi
eq "hop_plan's landed edge requires plan_mode_consistent" 'true' \
    "$(q '[.states.hop_plan.transitions[] | select(.target == "fold") | .when["gates.plan_mode_consistent.exit_code"]] | length > 0 and all(. == 0)')"
eq "a plan-mode mismatch routes to bail" 'true' \
    "$(q '[.states.hop_plan.transitions[] | select(.target == "bail" and .when["gates.plan_mode_consistent.exit_code"] == 1)] | length == 1')"

# Filing issues needs an approval on every path: hop_plan reaches fold only when
# the PLAN files nothing, or files with filing permitted and an approval
# recorded; every other filing outcome routes to bail. Both gates refuse
# overrides, and the filing gate reads the PLAN and the run's execution mode.
eq "hop_plan: fold needs filing exit 0, or 3 with a recorded approval" 'true' \
    "$(q '[.states.hop_plan.transitions[] | select(.target == "fold") | [.when["gates.plan_filing.exit_code"], .when["gates.filing_approval.matches"]]] | sort == [[0,null],[3,true]]')"
eq "hop_plan: filing without an approval, or under --auto without a header, bails" 'true' \
    "$(q '[.states.hop_plan.transitions[] | select(.target == "bail" and .when["gates.plan_filing.exit_code"] != null) | [.when["gates.plan_filing.exit_code"], .when["gates.filing_approval.matches"]]] | sort == [[1,null],[3,false]]')"
eq "hop_plan: the filing gates refuse overrides" 'false' \
    "$(q '[.states.hop_plan.gates.plan_filing.overridable, .states.hop_plan.gates.filing_approval.overridable] | any')"
eq "hop_plan: filing_approval reads plan_filing_approval" '"plan_filing_approval"' \
    "$(q '.states.hop_plan.gates.filing_approval.key')"
eq "hop_plan: plan_filing runs check-plan-filing.sh with EXEC_MODE" 'true' \
    "$(q '.states.hop_plan.gates.plan_filing.command | contains("check-plan-filing.sh") and contains("--exec-mode \"{{EXEC_MODE}}\"")')"

# --- the document gate (docs/designs/current/DESIGN-scope-document-gates.md) -----------------
#
# Each hop state and the fold run check-hop-document.sh as a non-overridable gate.
# Only the edges that advance need it: a hop's landed edge (the two fold-bound arms
# of hop_plan) and the fold's keep and absorb arms. skipped, rejected and bail name
# no gate, and the fold's own bail arm is the way out of a fold gate that can't pass.
for pair in hop_brief:brief_document:brief hop_prd:prd_document:prd hop_design:design_document:design hop_plan:plan_document:plan fold:fold_documents:all; do
    st=${pair%%:*}; rest=${pair#*:}; g=${rest%%:*}; hop=${rest#*:}
    eq "$st runs check-hop-document.sh --hop $hop as $g, not overridable" '["command",true,true,false]' \
        "$(q "[.states.$st.gates.$g | .type, (.command | test(\"^test -x \\\"[{][{]PLUGIN_ROOT[}][}]/skills/scope/scripts/check-hop-document\\\\.sh\\\" \\\\|\\\\| exit 2; \")), (.command | endswith(\" --topic \\\"{{TOPIC}}\\\" --hop $hop\")), .overridable]")"
done
for pair in hop_brief:brief_document:hop_prd hop_prd:prd_document:fold hop_design:design_document:fold; do
    st=${pair%%:*}; rest=${pair#*:}; g=${rest%%:*}; tgt=${rest#*:}
    eq "$st's landed edge requires $g" '[0]' \
        "$(q "[.states.$st.transitions[] | select(.when.outcome == \"landed\") | .when[\"gates.$g.exit_code\"]]")"
    eq "$st's skipped, rejected and bail edges name no document gate" 'true' \
        "$(q "[.states.$st.transitions[] | select(.when.outcome != \"landed\" and .when.outcome != \"check_unsatisfiable\") | has(\"when\") and (.when | has(\"gates.$g.exit_code\") | not)] | all")"
done
eq "hop_plan's two fold-bound arms require plan_document" '[0,0]' \
    "$(q '[.states.hop_plan.transitions[] | select(.target == "fold") | .when["gates.plan_document.exit_code"]]')"
eq "hop_plan's bail and skipped arms name no document gate" 'true' \
    "$(q '[.states.hop_plan.transitions[] | select(.target != "fold" and .target != "check_exit") | .when | has("gates.plan_document.exit_code") | not] | all')"
eq "the fold accepts keep, absorb, bail and the named exit" '["keep","absorb","bail","check_unsatisfiable"]' \
    "$(q '.states.fold.accepts.verdict.values')"
eq "all fourteen keep and absorb arms of the fold require fold_documents" '[14,true]' \
    "$(q '[.states.fold.transitions[] | select(.when.verdict == "keep" or .when.verdict == "absorb")] | [length, all(.when["gates.fold_documents.exit_code"] == 0)]')"
eq "the fold's bail arm routes to bail and names no gate" '[{"target":"bail","when":{"verdict":"bail"}}]' \
    "$(q '[.states.fold.transitions[] | select(.when.verdict == "bail") | {target, when}]')"

# The named exit (DESIGN-validate-and-return.md): each gated state takes
# check_unsatisfiable on its status field through exactly one edge, to
# check_exit, open only while its document gate exits 1, carrying the reason
# into context; check_exit's one edge goes to exit_abandonment. Each gate
# command carries the ladder's four variables, and the exit table they share
# names exactly the states that have the edge.
LADDER_EXITS='hop_brief:outcome hop_prd:outcome hop_design:outcome hop_plan:outcome fold:verdict'
for pair in hop_brief:brief_document:outcome hop_prd:prd_document:outcome hop_design:design_document:outcome \
            hop_plan:plan_document:outcome fold:fold_documents:verdict; do
    st=${pair%%:*}; rest=${pair#*:}; g=${rest%%:*}; f=${rest#*:}
    # The filters take the names through --arg: bash 3.2 splits a brace
    # object written inside an escaped-quote filter in a command substitution.
    eq "$st has one check_unsatisfiable edge, to check_exit, on $g at 1, assigning the reason" \
        "$(jq -cn --arg g "gates.$g.exit_code" --arg f "$f" \
            '[{target: "check_exit", when: ({($g): 1, ($f): "check_unsatisfiable"} | to_entries | sort_by(.key) | from_entries),
               assign: {check_exit_reason: "${evidence.check_exit_reason}"}}]')" \
        "$(printf '%s' "$J" | jq -c --arg st "$st" --arg f "$f" \
            '[.states[$st].transitions[] | select(.when[$f] == "check_unsatisfiable")
              | {target, when: (.when | to_entries | sort_by(.key) | from_entries), assign: .context_assignments}]')"
    eq "$st accepts check_exit_reason as an optional string" '["string",false]' \
        "$(printf '%s' "$J" | jq -c --arg st "$st" '[.states[$st].accepts.check_exit_reason | .field_type, .required]')"
    eq "$st's $g command carries the ladder's four variables" 'true' \
        "$(q ".states.$st.gates.$g.command | contains(\"|| exit 2; SHIRABE_GATE_LOG=\\\"{{SESSION_DIR}}/koto-{{SESSION_NAME}}.state.jsonl\\\" SHIRABE_GATE_NAME=$g SHIRABE_GATE_EXITS=\\\"$LADDER_EXITS\\\" SHIRABE_GATE_EXIT_END=exit_abandonment \\\"{{PLUGIN_ROOT}}/skills/scope/scripts/check-hop-document.sh\\\"\")")"
done
eq "check_exit's one edge is unconditional, to exit_abandonment" '[{"target":"exit_abandonment"}]' \
    "$(q '[.states.check_exit.transitions[] | {target} + (if has("when") and (.when | length) > 0 then {when} else {} end)]')"
eq "every check_unsatisfiable edge targets check_exit" '[]' \
    "$(q '[.states | to_entries[] | .key as $s | .value.transitions[]? | select((.when // {}) | to_entries | any(.value == "check_unsatisfiable")) | select(.target != "check_exit") | $s]')"
eq "the exit table names exactly the states with a check_unsatisfiable edge" \
    "$(printf '%s\n' $LADDER_EXITS | sort | tr '\n' ' ')" \
    "$(printf '%s' "$J" | jq -r '.states | to_entries[] | .key as $s | .value.transitions[]? | (.when // {}) | to_entries[] | select(.value == "check_unsatisfiable") | "\($s):\(.key)"' | sort -u | tr '\n' ' ')"
eq "one exit table across the template" 1 \
    "$(grep -o 'SHIRABE_GATE_EXITS="[^"]*"' "$TEMPLATE" | sort -u | wc -l | tr -d ' ')"

# Each gated state's directive says what a hold means.
for pair in hop_brief:brief_document hop_prd:prd_document hop_design:design_document hop_plan:plan_document fold:fold_documents; do
    st=${pair%%:*}; g=${pair#*:}
    # Line breaks folded to spaces, so a phrase the prose wraps still matches.
    sec=$(awk -v h="## $st" '$0 == h { on = 1; next } on && /^## / { exit } on' "$TEMPLATE" | tr '\n' ' ')
    for phrase in "\`$g\`" "never an instruction" "exit 2" "names no gate"; do
        case "$sec" in
            *"$phrase"*) ok "$st's directive names $phrase" ;;
            *) bad "$st's directive names $phrase" "not found in its section" ;;
        esac
    done
done

# The force-materialized artifact is the session key forced_artifact, never the
# marker read back out of a committed document. An abandoned run writes no
# PLAN (a committed Draft PLAN fails the lifecycle check), so neither the gate
# nor the exit block accepts the PLAN's path.
eq "exit_abandonment's gate is context-matches on forced_artifact" '["context-matches","forced_artifact"]' \
    "$(q '.states.exit_abandonment.gates.forced_artifact_present | [.type, .key]')"
FPAT=$(q '.states.exit_abandonment.gates.forced_artifact_present.pattern' | jq -r . | sed 's/{{TOPIC}}/t/g')
for p in docs/briefs/BRIEF-t.md docs/prds/PRD-t.md docs/designs/DESIGN-t.md docs/designs/current/DESIGN-t.md; do
    if grep -Eq -- "$FPAT" <<<"$p"; then ok "forced_artifact_present accepts $p"; else bad "forced_artifact_present accepts $p" "pattern [$FPAT]"; fi
done
for p in docs/plans/PLAN-t.md docs/prds/PRD-tt.md docs/prds/PRD-t.mdx x/docs/prds/PRD-t.md; do
    if grep -Eq -- "$FPAT" <<<"$p"; then bad "forced_artifact_present refuses $p" "pattern [$FPAT]"; else ok "forced_artifact_present refuses $p"; fi
done
eq "exit_abandonment routes on the gate's matches, never an exit code" '[false,true,true]' \
    "$(q '[.states.exit_abandonment.transitions[] | .when["gates.forced_artifact_present.matches"] | select(. != null)] | sort')"
for s in done_abandonment done_error; do
    eq "$s's result carries forced_artifact from context" '"${context.forced_artifact}"' "$(q ".states.$s.result.forced_artifact")"
done
EPAT=$(sed -n 's/^FORCED=\$(get forced_artifact "\(.*\)")$/\1/p' "$HERE/print-scope-exit.sh")
case "$EPAT" in
    "") bad "print-scope-exit.sh takes the abandoned artifact from the result's forced_artifact" "no FORCED=\$(get forced_artifact ...) line" ;;
    *docs/plans/*) bad "print-scope-exit.sh never reports a PLAN as the abandoned artifact" "$EPAT" ;;
    *) ok "print-scope-exit.sh takes the abandoned artifact from the result's forced_artifact, never a PLAN" ;;
esac
# Neither read-back survives in /scope's scripts or gates: nothing greps the
# abandonment marker, and nothing reads the scoping PR's body for its intent.
HITS=$(grep -rn 'scope-status-block' "$HERE"/*.sh 2>/dev/null | grep -v '_test\.sh:' || true)
eq "no /scope script reads the abandonment marker" "" "$HITS"
eq "no gate in scope.md reads the abandonment marker" '[]' \
    "$(q '[.states | to_entries[] | .key as $s | (.value.gates // {}) | to_entries[] | select((.value.command // "") | contains("scope-status-block")) | "\($s).\(.key)"]')"
HITS=$(grep -n -- '--json body' "$HERE/publish-scoping-pr.sh" | grep -v 'live-body' || true)
eq "publish-scoping-pr.sh reads a PR body only to carry its run marker" "" "$HITS"

# An intent-changing upstream change is the running agent's call, recorded as a
# decision, with a concrete escalation target for every way a run is set up.
ESC=$(awk '/^- \*\*Escalation phase\.\*\*/{f=1} f&&/^The check.s recording fields/{exit} f' \
    "$HERE/../references/phases/phase-2-chain-orchestration.md")
for want in 'koto decisions record' '`--koto-leg`' 'coordinator' 'Running solo' 'Under `--auto` with no' 'ends waiting on it' '`decide_first`'; do
    case "$ESC" in
        *"$want"*) ok "Phase 2's escalation names: $want" ;;
        *) bad "Phase 2's escalation names: $want" "Escalation phase text missing it" ;;
    esac
done

# /charter shares /scope's Phase 2 worktree flow, so the two must agree with the
# merge-only reference: no /charter or /scope text tells the agent to rebase,
# and /charter's citation of worktree-discipline.md names phases it has.
WD="$HERE/../../../references/worktree-discipline.md"
CHARTER="$HERE/../../charter"
REBASE=$(grep -rniE '(^|[^_a-z])rebas(e|ing)' "$CHARTER" "$HERE/.." --include='*.md' 2>/dev/null \
    | grep -v '/evals/' | grep -viE 'never (by )?rebas|worktree_rebases|rebased_at|force-push-after-rebase' || true)
if [ -z "$REBASE" ]; then
    ok "no /charter or /scope instruction tells the agent to rebase"
else
    bad "no /charter or /scope instruction tells the agent to rebase" "$REBASE"
fi
for phase in 'Merge phase' 'Impact-analysis phase' 'Escalation phase'; do
    if grep -q "^## $phase\$" "$WD" && grep -F 'worktree-discipline.md' "$CHARTER/SKILL.md" | grep -q "$phase"; then
        ok "/charter cites worktree-discipline.md's $phase, which exists"
    else
        bad "/charter cites worktree-discipline.md's $phase, which exists" "heading or citation missing"
    fi
done

# The child-dispatch contract the hops rely on: under the dispatch key a child keeps
# its verdict and skips every step that publishes or routes, so /scope's one
# push at exit stays true. The dispatch reference once had children leave their
# artifact unapproved for the parent, which /design and /plan cannot start from.
DISPATCH="$HERE/../../../references/fixes/sub-agent-dispatch.md"
PHASE2="$HERE/../references/phases/phase-2-chain-orchestration.md"
SCOPE_ROWS=$(grep -E '^\| `/(brief|prd|design|plan)` \|' "$DISPATCH")
if [ -n "$SCOPE_ROWS" ] && ! grep -q 'Parent-delegated-approval' <<<"$SCOPE_ROWS"; then
    ok "the dispatch reference no longer delegates a /scope child's approval to the parent"
else
    bad "the dispatch reference no longer delegates a /scope child's approval to the parent" "$SCOPE_ROWS"
fi
SKIPS=$(awk '/^## What a child keeps and what it skips under \/scope/{f=1;next} f&&/^## /{exit} f' "$DISPATCH")
for step in '**push**' '**pull request**' '**branch creation**' '**cleanup commit**' '**routing prompts**'; do
    case "$SKIPS" in
        *"$step"*) ok "the dispatch reference's skip list names $step" ;;
        *) bad "the dispatch reference's skip list names $step" "section missing or step absent" ;;
    esac
done
if grep -q 'What a child keeps' "$PHASE2"; then
    ok "Phase 2 cites the dispatch reference's keep-and-skip section"
else
    bad "Phase 2 cites the dispatch reference's keep-and-skip section" ""
fi

# A child takes the token after `--upstream` as the path. /brief and /strategy
# reject one that starts with `--` (their Phase 0), and /plan rejects a flag
# with no path, so no child accepts `--upstream -- <path>`. Each hop that passes
# the flag gives its whole invocation in a form the child accepts, the one
# Phase 2 gives. The "keeps --upstream's path" cases also refuse a sentence that
# says "after `--`" without naming the artifact path, the one thing that goes
# there: next to the flag it reads as that form.
section_text() { awk -v h="## $1" '$0 == h { on = 1; next } on && /^## / { exit } on' "$TEMPLATE" | tr '\n' ' ' | tr -s ' '; }
# calls <child>: the whole invocations of a child among the code spans on stdin.
calls() { grep -oE '`[^`]*`' | tr -d '`' | grep -E "^/$1 " || true; }
CHILD_ARGS=$(awk '/^## Child Invocation$/ { on = 1; next } on && /^## / { exit } on' "$PHASE2" | tr '\n' ' ' | tr -s ' ')
for child in brief plan; do
    sec=$(section_text "hop_$child")
    AFTER=$(grep -oE '[^.]*after `--`[^.]*' <<<"$sec" | grep -vF 'artifact path' || true)
    if [ -n "$AFTER" ]; then
        bad "hop_$child keeps --upstream's path right after the flag" \
            "[$AFTER] reads as \`--upstream -- <path>\`, which /$child doesn't accept"
    else
        ok "hop_$child keeps --upstream's path right after the flag"
    fi
    WITH=$(printf '%s\n' "$sec" | calls "$child" | grep -E -- ' --upstream( |$)' || true)
    if [ -z "$WITH" ]; then
        bad "hop_$child gives the whole /$child invocation with --upstream" "no code span starts \"/$child \" and passes it"
    elif grep -qE -- ' --upstream( --|$)' <<<"$WITH"; then
        bad "hop_$child gives the whole /$child invocation with --upstream" "/$child doesn't accept [$WITH]"
    else
        ok "hop_$child gives the whole /$child invocation with --upstream"
    fi
done

# /brief's two forms are Phase 2's, word for word once the placeholders match.
eq "hop_brief gives the /brief invocations Phase 2 gives" \
    "$(printf '%s\n' "$CHILD_ARGS" | calls brief | sort -u)" \
    "$(section_text hop_brief | calls brief | sed -e 's/{{TOPIC}}/<topic-slug>/' -e 's/<that path>/<roadmap-path>/' | sort -u)"
# /plan's: Phase 2 puts the document first with no intent, and every flag before
# a `--` that precedes the document with one.
PLAN_CALLS=$(section_text hop_plan | calls plan)
eq "hop_plan with no intent passes the document, then --upstream, and no --" \
    "$(printf '%s\n' '/plan <artifact path>' '/plan <artifact path> --upstream <that path>')" \
    "$(grep -v -- '--intent=' <<<"$PLAN_CALLS")"
eq "hop_plan with an intent puts every flag before the -- that precedes the document" \
    '/plan --upstream <that path> --intent=<intent> <coordination flag> <mode flag> -- <artifact path>' \
    "$(grep -- '--intent=' <<<"$PLAN_CALLS")"

# The prose that hands a child the path outside the template: each file has to
# say it comes straight after `--upstream`, and may neither write the refused
# form nor name the child in a sentence that says the path goes after a `--`.
while read -r child file; do
    CASE="$file puts /$child's --upstream path right after the flag"
    TEXT=$(cat "$HERE/../../$file" 2>/dev/null | tr '\n' ' ' | tr -s ' ')
    WRONG=$({ grep -oE '[^.]*after `--`[^.]*' <<<"$TEXT" | grep -F "\`/$child"; grep -oE -- '--upstream -- [^ ]*' <<<"$TEXT"; } || true)
    if [ -n "$WRONG" ]; then
        bad "$CASE" "[$WRONG] gives \`--upstream -- <path>\`, which /$child doesn't accept"
    elif grep -qE "\`/$child[^.]* invocations? it feeds, (it|the path) comes straight after \`--upstream\`, quoted as one argument" <<<"$TEXT"; then
        ok "$CASE"
    else
        bad "$CASE" "$file doesn't say so, or can't be read"
    fi
done <<'EOF'
strategy charter/SKILL.md
strategy charter/references/phases/phase-resume.md
brief scope/references/phases/phase-resume.md
plan scope/references/phases/phase-resume.md
EOF

echo
echo "passed: $PASS   failed: $FAIL"
[ "$FAIL" -eq 0 ]
