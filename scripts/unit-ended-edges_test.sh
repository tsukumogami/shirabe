#!/usr/bin/env bash
# unit-ended-edges_test.sh -- every state of the five worker templates can be
# ended from outside, and no run ends that way by itself.
#
# work-on, scope, execute, execute-coordinated and deliver each carry a
# failure terminal `unit_ended`, for a run whose unit is over while the run is
# still open. scripts/end-unit-run.sh takes a run there with one directed
# transition, `koto next <run> --to unit_ended`, and koto takes a directed
# transition only along an edge the current state has. So a state added to a
# template without the edge is a state no run can be ended in, and this suite
# names it.
#
# For each template:
#   - the ending: `unit_ended` is a failure terminal whose result says
#     `outcome: unit-ended`, and no other terminal says it;
#   - every non-terminal state: a run started there (a copy of the template
#     with its `initial_state` changed, so no walk is needed) ends at
#     `unit_ended` on one directed transition. PLUGIN_ROOT names a directory
#     that doesn't exist, so a state's own checks fail while it is ended;
#   - by itself: the edge asks for UNIT_ENDED to be set and nothing else, every
#     other conditional edge asks for it to be unset, a state's only edge does
#     too, and koto refuses a value for it;
#   - a request leg: the promoted result is a failure that says
#     `outcome: unit-ended`.
#
# koto lists the edge among a state's options, so the SKILL.md of each skill
# that drives one of these templates has to tell its agent to leave it alone.
#
# The script that writes the edges, scripts/add-unit-ended-edges.py, runs on a
# small template with comments and a fallback, and once more on every template,
# where it must change nothing.
#
# The controls are deliver.md with the edge taken out of two states, and with
# edges a run could take by itself: the same checks have to name them.
#
# A template's runs go one after another and the five templates side by side.
#
# Needs koto, jq and python3; skips itself (exit 87, scripts/lib/suite-skip.sh)
# without them.
# Usage: bash scripts/unit-ended-edges_test.sh
# Exit codes: 0 all pass; 1 a failure; 87 skipped.
set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

for bin in koto jq python3; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin is not on PATH; the engine cases did not run"
done

REPO=$(cd "$(dirname "$0")/.." && pwd -P) || exit 1
TEMPLATES="skills/work-on/koto-templates/work-on.md
skills/scope/koto-templates/scope.md
skills/execute/koto-templates/execute.md
skills/execute/koto-templates/execute-coordinated.md
skills/deliver/koto-templates/deliver.md"

T=$(mktemp -d "${TMPDIR:-/tmp}/unit-ended-edges.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */unit-ended-edges.*) rm -rf "$T" ;; esac'

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()   { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "want [$2], got [$3]"; fi; }

# compiled <template>: the path of its compiled JSON.
compiled() { koto template compile "$1" 2>/dev/null | tail -1; }

# var_args <compiled json>: a --var for each required variable, one word a line.
var_args() {
    jq -r '.variables | to_entries[] | select(.value.required == true) | .key' "$1" |
        while IFS= read -r v; do
            case "$v" in
                PLUGIN_ROOT) echo "--var"; echo "PLUGIN_ROOT=/nonexistent/plugin" ;;
                PLUGIN_ROOT_PLACEMENT) echo "--var"; echo "PLUGIN_ROOT_PLACEMENT=outside" ;;
                PLAN_DOC) echo "--var"; echo "PLAN_DOC=docs/plans/PLAN-t1.md" ;;
                *) echo "--var"; echo "$v=t1" ;;
            esac
        done
}

# open_run <session> <template> <compiled json> [<koto init flag>...]
open_run() {
    local s="$1" template="$2" json="$3" line
    shift 3
    while IFS= read -r line; do set -- "$@" "$line"; done <<EOF
$(var_args "$json")
EOF
    koto init "$s" --template "$template" "$@"
}

# ended <koto next's JSON>: did that tick end the run at unit_ended?
ended() {
    jq -e '.action == "done" and .state == "unit_ended"
        and .result.status == "failure"
        and .result.payload.outcome == "unit-ended"' "$1" >/dev/null 2>&1
}

# why <stdout file> <stderr file>: koto's message, or the end of its stderr.
why() {
    local m
    m=$(jq -r '.error.message? // .error? // empty' "$1" 2>/dev/null)
    [ -n "$m" ] || m=$(tail -1 "$2")
    printf '%s' "${m:0:300}"
}

# end_every_state <template> <name> <dir>: one line for each non-terminal state
# that a directed transition doesn't end, `<name>: <state>: <why>`, and the
# number of states tried in <dir>/count.
end_every_state() {
    local template="$1" name="$2" dir="$3" json s n=0
    # execute.md names its child template as ../../work-on/koto-templates/, so
    # the copies sit where that path still leads to it.
    mkdir -p "$dir/run/koto-templates" || return 1
    ln -s "$REPO/skills/work-on" "$dir/work-on" || return 1
    json=$(compiled "$template")
    [ -f "$json" ] || { echo "$name: does not compile"; return 1; }
    for s in $(jq -r '.states | to_entries[] | select(.value.terminal != true) | .key' "$json"); do
        n=$((n + 1))
        awk -v s="$s" '
            !done && /^initial_state:/ { print "initial_state: " s; done = 1; next }
            { print }' "$template" >"$dir/run/koto-templates/$name.md"
        if ! open_run "$name-$s" "$dir/run/koto-templates/$name.md" "$json" >"$dir/out" 2>"$dir/err"; then
            echo "$name: $s: the run did not start: $(why "$dir/out" "$dir/err")"
            continue
        fi
        koto next "$name-$s" --no-cleanup --to unit_ended >"$dir/out" 2>"$dir/err"
        ended "$dir/out" || echo "$name: $s: no way to unit_ended (scripts/add-unit-ended-edges.py adds a missing edge): $(why "$dir/out" "$dir/err")"
    done
    echo "$n" >"$dir/count"
}

# self_reach <compiled json> <name>: one line for each edge that would let a
# run reach unit_ended by itself, or leave a state two ways once it is asked to.
self_reach() {
    jq -r --arg t "$2" '
        .states | to_entries[] | select(.value.terminal != true) | .key as $s
        | [.value.transitions[]] as $edges
        | ($edges | map(select(.target != "unit_ended"))) as $others
        | ($edges[] | select(.target == "unit_ended")
            | select(.when != {"vars.UNIT_ENDED": {"is_set": true}})
            | "\($t): \($s): the edge to unit_ended asks for \(.when | tojson)"),
          ($others[]
            # A fallback beside conditional edges is taken only when none of
            # them match, so it needs no condition.
            | select(.when != null or ($others | all(.when == null)))
            | select(.when["vars.UNIT_ENDED"] != {"is_set": false})
            | "\($t): \($s): the edge to \(.target) does not ask for UNIT_ENDED to be unset")
    ' "$1"
}

# says_unit_ended: read a compiled template and name each state but unit_ended
# that says that outcome: in its own result, or on an edge that goes anywhere else.
says_unit_ended() {
    jq -r '.states | to_entries[] | select(.key != "unit_ended")
        | select(.value.result.outcome == "unit-ended"
            or any(.value.transitions[]?; .target != "unit_ended" and .context_assignments.outcome == "unit-ended"))
        | .key'
}

# gate_passed_by: read a compiled template and name each state with a gate whose
# only way on is an edge that asks for nothing but UNIT_ENDED to be unset.
gate_passed_by() {
    jq -r '.states | to_entries[] | select(.value.gates // {} | length > 0)
        | select([.value.transitions[]? | select(.target != "unit_ended") | .when] == [{"vars.UNIT_ENDED": {"is_set": false}}])
        | .key'
}

# lines <text>: how many lines it holds, 0 for none.
lines() { if [ -z "$1" ]; then echo 0; else printf '%s\n' "$1" | wc -l | tr -d ' '; fi; }

# --- every state of every template -------------------------------------------

pids=""
for rel in $TEMPLATES; do
    name=$(basename "$rel" .md)
    [ -f "$REPO/$rel" ] || { echo "FAIL: no template at $rel"; exit 1; }
    end_every_state "$REPO/$rel" "$name" "$T/$name" >"$T/$name.missed" 2>&1 &
    pids="$pids $!"
done
for pid in $pids; do wait "$pid"; done

for rel in $TEMPLATES; do
    name=$(basename "$rel" .md)
    echo "== $name =="
    json=$(compiled "$REPO/$rel")

    want=$(jq '[.states[] | select(.terminal != true)] | length' "$json")
    missed=$(cat "$T/$name.missed")
    eq "$name: every non-terminal state was tried" "$want" "$(cat "$T/$name/count" 2>/dev/null)"
    if [ "${want:-0}" -gt 0 ] && [ -z "$missed" ]; then
        pass "$name: a directed transition ends a run in each of its $want states"
    else
        fail "$name: $(lines "$missed") of $want states have no way to unit_ended" "$missed"
    fi

    eq "$name: unit_ended is a failure terminal that says unit-ended" '[true,true,"unit-ended"]' \
        "$(jq -c '.states.unit_ended | [.terminal, .failure, .result.outcome]' "$json")"
    eq "$name: no other terminal says unit-ended" "" "$(says_unit_ended <"$json")"
    eq "$name: and one that did would be found, in its own result or on the edge into it" \
        "planted planted-edge" "$(jq '.states.planted = {terminal: true, result: {outcome: "unit-ended"}}
            | .states["planted-edge"] = {transitions: [{target: "planted", context_assignments: {outcome: "unit-ended"}}]}' \
            "$json" | says_unit_ended | tr '\n' ' ' | sed 's/ $//')"

    # koto skips an unconditional edge while a gate fails, but takes a
    # conditional one that holds, and the generated condition always holds.
    eq "$name: no gated state's only edge rests on the generated condition alone" "" "$(gate_passed_by <"$json")"
    eq "$name: and one that did would be found" "planted" "$(jq '.states.planted = {gates: {g: {type: "command", command: "false"}},
            transitions: [{target: "x", when: {"vars.UNIT_ENDED": {is_set: false}}},
                {target: "unit_ended", when: {"vars.UNIT_ENDED": {is_set: true}}}]}' "$json" | gate_passed_by)"

    reach=$(self_reach "$json" "$name")
    if [ -z "$reach" ]; then
        pass "$name: no edge lets a run reach unit_ended by itself"
    else
        fail "$name: $(lines "$reach") edges are open to a run by itself" "$reach"
    fi
    if ! jq -e '.variables | has("UNIT_ENDED")' "$json" >/dev/null; then
        fail "$name: koto refuses a value for UNIT_ENDED" "the template declares no such variable"
    elif open_run "$name-set" "$REPO/$rel" "$json" --var UNIT_ENDED=yes >"$T/out" 2>"$T/err"; then
        fail "$name: koto refuses a value for UNIT_ENDED" "the run started: $(head -c 300 "$T/out")"
    elif grep -q UNIT_ENDED "$T/out" "$T/err"; then
        pass "$name: koto refuses a value for UNIT_ENDED"
    else
        fail "$name: koto refuses a value for UNIT_ENDED" "refused over something else: $(why "$T/out" "$T/err")"
    fi

    # A run that answers a request leg.
    req=$(koto request create --with-data \
        "{\"legs\":[{\"name\":\"leg\",\"role\":\"leg\",\"template\":\"$name.md\",\"inputs\":{}}]}" \
        --requested-by test --coordinator-of-record test 2>/dev/null | jq -r '.request_id // empty')
    open_run "$name-leg" "$REPO/$rel" "$json" --koto-leg "$req:leg" >"$T/out" 2>"$T/err" \
        || fail "$name: a run binds the leg" "$(why "$T/out" "$T/err")"
    koto next "$name-leg" --no-cleanup --to unit_ended >"$T/out" 2>"$T/err"
    eq "$name: the leg's promoted result is a failure that says unit-ended" \
        '["promoted","unit_ended","failure","unit-ended"]' \
        "$(koto request get "$req" 2>/dev/null \
            | jq -c '(.request // .).legs.leg | [.result_source, .result_final_state, .result.status, .result.payload.outcome]')"
done

# --- a state held by a check nobody can override ------------------------------

echo "== a held state =="
rel=skills/scope/koto-templates/scope.md
json=$(compiled "$REPO/$rel")
mkdir -p "$T/held"
awk '!done && /^initial_state:/ { print "initial_state: fold"; done = 1; next } { print }' \
    "$REPO/$rel" >"$T/held/scope.md"
open_run scope-held "$T/held/scope.md" "$json" >"$T/out" 2>"$T/err" \
    || fail "held: the run starts at fold" "$(why "$T/out" "$T/err")"
koto next scope-held --no-cleanup >"$T/out" 2>"$T/err"
eq "held: fold is held by a check that can't be overridden" '["fold",true]' \
    "$(jq -c '[.state, ([.blocking_conditions[]?.agent_actionable] | any(. == false))]' "$T/out")"
koto next scope-held --no-cleanup --to unit_ended >"$T/out" 2>"$T/err"
if ended "$T/out"; then
    pass "held: the directed transition ends it all the same"
else
    fail "held: the directed transition ends it all the same" "$(head -c 300 "$T/out")"
fi

# --- the script ---------------------------------------------------------------

echo "== the script that writes them =="
cat >"$T/small.md" <<'EOT'
---
name: small
variables:
  A:
    default: ""
states:
  one:
    transitions:
      # to two when it holds
      - target: two
        when:
          gates.g.exit_code: 0
          # why g is 0
        context_assignments:
          k: v
          # why k is v

  # about two
  two:
    transitions:
      - target: three
        when:
          x: 1
      # the way out otherwise
      - target: four
  three:
    transitions:
      - target: four
  four:
    terminal: true
---

## one
EOT
if python3 -I "$REPO/scripts/add-unit-ended-edges.py" >"$T/script.out" 2>&1 || ! grep -q '^usage:' "$T/script.out"; then
    fail "the edge script refuses a run with no template named" "$(cat "$T/script.out")"
else
    pass "the edge script refuses a run with no template named"
fi
python3 -I "$REPO/scripts/add-unit-ended-edges.py" "$T/small.md" >"$T/script.out" 2>&1
cat >"$T/want.md" <<'EOT'
  one:
    transitions:
      # to two when it holds
      - target: two
        when:
          gates.g.exit_code: 0
          vars.UNIT_ENDED:
            is_set: false
          # why g is 0
        context_assignments:
          k: v
          # why k is v
      - target: unit_ended
        when:
          vars.UNIT_ENDED:
            is_set: true

  # about two
  two:
    transitions:
      - target: three
        when:
          x: 1
          vars.UNIT_ENDED:
            is_set: false
      - target: unit_ended
        when:
          vars.UNIT_ENDED:
            is_set: true
      # the way out otherwise
      - target: four
  three:
    transitions:
      - target: four
        when:
          vars.UNIT_ENDED:
            is_set: false
      - target: unit_ended
        when:
          vars.UNIT_ENDED:
            is_set: true
  four:
EOT
sed -n '/^  one:$/,/^  four:$/p' "$T/small.md" >"$T/got.md"
eq "an edge keeps its comments, a fallback stays last and unconditional, a lone edge gets the condition" \
    "" "$(diff "$T/want.md" "$T/got.md")"
again=""
for f in "$T/small.md" $TEMPLATES; do
    case "$f" in /*) ;; *) f="$REPO/$f" ;; esac
    cp "$f" "$T/again.md"
    python3 -I "$REPO/scripts/add-unit-ended-edges.py" "$T/again.md" >/dev/null 2>&1
    cmp -s "$f" "$T/again.md" || again="$again ${f##*/}"
done
eq "a rerun changes nothing, on that and on the five templates" "" "$again"

# --- what the agent is told ---------------------------------------------------

echo "== the agent is told to leave it alone =="
for skill in work-on scope execute deliver; do
    told=$(tr -s ' \n' ' ' <"$REPO/skills/$skill/SKILL.md" | grep -o "unit_ended. [^.]*\. It's never yours to choose, or to reach with .--to." | wc -l | tr -d ' ')
    eq "$skill: its SKILL.md says unit_ended is never the agent's to choose or to reach with --to" 1 "$told"
done

# --- controls ----------------------------------------------------------------

echo "== controls =="
mkdir -p "$T/control"
# deliver.md without the edge out of two of its states, one that routes on
# conditions and one with a single edge.
awk '
    /^  [a-z_]+:$/ { state = $1 }
    skip && /^        / { next }
    { skip = 0 }
    (state == "confirm:" || state == "open_request:") && $0 == "      - target: unit_ended" { skip = 1; next }
    { print }' "$REPO/skills/deliver/koto-templates/deliver.md" >"$T/control/no-edge.md"
got=$(end_every_state "$T/control/no-edge.md" no-edge "$T/no-edge" | cut -d: -f1,2,3 | sort | tr '\n' ';')
says="no way to unit_ended (scripts/add-unit-ended-edges.py adds a missing edge)"
eq "control: a state without the edge is named with its template, and so is what adds it" \
    "no-edge: confirm: $says;no-edge: open_request: $says;" "$got"

# koto's compiler refuses most ways to write a loose edge, so this one is made
# in the compiled form: a way into unit_ended on evidence a run submits, and an
# edge that no longer asks for UNIT_ENDED to be unset.
json=$(compiled "$REPO/skills/deliver/koto-templates/deliver.md")
jq '(.states.confirm.transitions[] | select(.target == "unit_ended")).when = {"decision": "stop"}
    | del(.states.mode_route.transitions[0].when["vars.UNIT_ENDED"])' "$json" >"$T/control/loose.json"
eq "control: an edge a run could take by itself is named" "loose: confirm;loose: mode_route;" \
    "$(self_reach "$T/control/loose.json" loose | cut -d: -f1,2 | tr '\n' ';')"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
