#!/usr/bin/env bash
# park-walk_test.sh -- a parked step walked end to end through real koto.
#
# The parent is execute.md's own batch states, cut from the template as they
# are committed (spawn_and_await, escalate_parked, waiting_record and
# done_waiting), with terminal stand-ins for the states they leave to. Its
# children run a small template holding /work-on's own decide_first,
# waiting_record, resume_waiting and entry gate, cut from work-on.md, around
# one implementation state. Every gate runs the branch's scripts: park.sh,
# parked-state.sh and decide-first-gate.sh. plan-to-tasks.sh and step-group.sh
# are stand-ins (the tasks below; every step landed).
#
# Cases:
#   the walk        tasks a, b and c, c waiting on a. a raises a question and
#                   parks; b runs to done; c is not started. The batch ends
#                   at done_waiting naming a's question. The owner answers it
#                   (a verified answer, from a recorded prompt). The run is
#                   rewound, as execute-open.sh does on re-invocation, and
#                   lands at waiting_record; one tick takes it to
#                   spawn_and_await, where the batch holds (parked_state 4).
#                   retry_failed with include_skipped, then the same tasks
#                   again, takes a back to entry and c's skip marker away.
#                   a goes to resume_waiting and holds there until its
#                   attempt cites the answer; park.sh clear refuses until
#                   then. a goes back to implementation and finishes; clear
#                   removes the key; c runs and finishes; the batch reaches
#                   pr_finalization.
#   the walk again  the same, on a run rewound before its batch and given the
#                   same tasks a second time, whose children koto 0.59.0 and
#                   later name <run>.<step>-2: every step is parked, listed and
#                   cleared under its own name
#   the refusals    a second run with independent steps x and y, each parked.
#                   x's question answered by the run itself and y's by an
#                   unrelated session: koto refuses both (exit 2,
#                   invalid_decision), the run still waits, park.sh list
#                   shows both open and cited answers 1. A third run's step
#                   z links a dispatcher after its raise and passes the
#                   question up to it; koto records that dispatcher's
#                   answer, and park.sh list names it unauthorized, clear
#                   refuses it, cited answers 1 and the batch holds.
#   an anchor's run a run held by one agent session's anchor and dispatched by
#                   another's, both opened with `koto session anchor open`.
#                   The dispatching anchor answers p: park.sh list gives the
#                   answer authority, p resumes on citing it and clear takes
#                   it up. The holding anchor answers q: list names it
#                   unauthorized and clear refuses it.
#   a step's deferral  step r asks at deferral_approval, and the run's own
#                   agent session answers: clear refuses, saying to raise it
#                   again. r is rewound, raises it again and is parked on the
#                   new question; the dispatching anchor answers that one, and
#                   r goes back to deferral_approval, is approved and finishes.
#   no covered exit execute.md's states from worktree_discipline_check to
#                   pr_finalization, cut from the template before decide_first
#                   was added and from the branch's, each driven the same way
#                   (informational, two independent steps, both done): the
#                   state after every tick is the same on both, and a
#                   shirabe that logs its calls, first on PATH, logs no
#                   `question` call
#   an old session  a session opened on the earlier cut reaches done_blocked
#                   on intent-changing, with step execute:re-evaluation, run
#                   against the branch's scripts
#   The earlier template is the parent of the commit that added decide_first
#   to execute.md (git log -S). With no such commit in the clone these two
#   cases skip, saying so, and under CI (GITHUB_ACTIONS) they fail instead.
#
# The owner's answer in both walks comes from a harness record, written where
# scripts/lib/test-account-home.sh says. Where it says nowhere, each walk
# prints a SKIP line at the answer and leaves the rest of that walk out; the
# other cases run to their own result.
#
# Usage: bash skills/execute/scripts/park-walk_test.sh
#   shirabe from SHIRABE_BIN, else the tree's target/release/shirabe, else
#   PATH; it must have `question precedent`. koto on PATH; jq.
#
# Exit codes:
#   0 -- all cases pass, or koto or jq is absent and every case skipped
#   1 -- a case failed, or shirabe has no `question precedent`
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID
unset KOTO_DECIDER KOTO_DECIDER_API_KEY KOTO_DECIDER_ENDPOINT

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P)
REPO=$(cd "$SCRIPT_DIR/../../.." && pwd -P)
FIXTURE="$REPO/scripts/fixtures/question-commands/accepted.jsonl"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
finish() {
    echo
    echo "park-walk_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed, ${RECORD_SKIPS:-0} skipped"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
}
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }

for tool in koto jq; do
    command -v "$tool" > /dev/null || suite_skip "$tool is not on PATH -- no case ran"
done
SHIRABE=""
if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then
    SHIRABE=$SHIRABE_BIN
elif [ -x "$REPO/target/release/shirabe" ]; then
    SHIRABE="$REPO/target/release/shirabe"
else
    SHIRABE=$(command -v shirabe)
fi
case "$SHIRABE" in /*) ;; *) SHIRABE="" ;; esac
if [ -z "$SHIRABE" ] || ! "$SHIRABE" question precedent --help > /dev/null; then
    fail "no shirabe with \`question precedent\` (SHIRABE_BIN, target/release/shirabe or PATH); build the branch's (cargo build --release -p shirabe)"
    finish
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/park-walk-test.XXXXXX") || { fail "mktemp failed"; finish; }
. "$REPO/scripts/lib/test-account-home.sh"
cleanup() {
    [ -n "${T:-}" ] && rm -rf "$T"
    [ -n "$RECORDS" ] && rm -rf "$RECORDS"
    return 0
}
ktg_on_exit cleanup
cd "$T" || { fail "cd $T"; finish; }
records_home_choose "$T" "$(command -v koto)" "$SHIRABE"
case $? in
    0) ;;
    1) fail "$RECORDS_WHY" ;;
    *) fail "$RECORDS_WHY"; finish ;;
esac

mkdir -p "$T/bin"
ln -s "$SHIRABE" "$T/bin/shirabe"
export PATH="$T/bin:$PATH"

# --- the plugin tree: the branch's scripts, and two stand-ins ---------------------

P="$T/plugin"
mkdir -p "$P/skills/execute/scripts" "$P/skills/work-on/scripts" "$P/skills/plan/scripts"
for f in park.sh park-lib.sh step-child.sh parked-state.sh claim-check.sh; do
    ln -s "$REPO/skills/execute/scripts/$f" "$P/skills/execute/scripts/$f"
done
ln -s "$REPO/skills/work-on/scripts/decide-first-gate.sh" "$P/skills/work-on/scripts/decide-first-gate.sh"
ln -s "$REPO/scripts" "$P/scripts"
# plan-to-tasks.sh prints the tasks file named beside the PLAN.
cat > "$P/skills/plan/scripts/plan-to-tasks.sh" <<'EOF'
#!/usr/bin/env bash
cat "$1.tasks"
EOF
cat > "$P/skills/execute/scripts/step-group.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$P/skills/plan/scripts/plan-to-tasks.sh" "$P/skills/execute/scripts/step-group.sh"

# --- the templates ------------------------------------------------------------------

# cut <template> <first state> <state after the last>: the frontmatter lines
# from the first state up to the next, as committed.
cut_states() {
    awk -v a="  $2:" -v b="  $3:" '$0 == a { f = 1 } $0 == b { f = 0 } f' "$1"
}
EXEC_MD="$REPO/skills/execute/koto-templates/execute.md"
WORKON_MD="$REPO/skills/work-on/koto-templates/work-on.md"
cut_states "$EXEC_MD" spawn_and_await pr_finalization > "$T/parent-states.yaml"
grep -q '^  done_waiting:' "$T/parent-states.yaml" || { fail "execute.md's batch states could not be cut from $EXEC_MD"; finish; }
grep -q 'default_template: ../../work-on/koto-templates/work-on.md' "$T/parent-states.yaml" \
    || { fail "spawn_and_await's default_template is not work-on.md: the walk would not stand in for it"; finish; }
sed 's|default_template: ../../work-on/koto-templates/work-on.md|default_template: child.md|' "$T/parent-states.yaml" > "$T/parent-states.cut"
{
    cat <<'EOF'
---
name: execute
version: "1.0"
initial_state: spawn_and_await
variables:
  PLAN_DOC:
    required: true
  PLAN_SLUG:
    required: true
  PLUGIN_ROOT:
    required: true
states:
EOF
    cat "$T/parent-states.cut"
    # claim_check stands in for the claim read: waiting_record goes back to
    # spawn_and_await through it, and these plans name no GitHub issue.
    cat <<'EOF'
  claim_check:
    transitions:
      - target: spawn_and_await
  pr_finalization:
    terminal: true
  escalate:
    terminal: true
    failure: true
  escalate_upstream_drift:
    terminal: true
    failure: true
---
EOF
    for s in spawn_and_await escalate_parked waiting_record done_waiting claim_check pr_finalization escalate escalate_upstream_drift; do
        printf '\n## %s\n\nThe %s state.\n' "$s" "$s"
    done
} > "$T/execute.md"

# The child: work-on.md's decide_first, waiting_record and resume_waiting as
# committed, with the edges to states this child lacks taken out and the
# plugin root written in (a batch child gets no variables here), around one
# implementation state; its entry routes on work-on.md's continues_waiting
# gate as work-on.md's entry does.
for s in decide_first:waiting_record waiting_record:done_waiting resume_waiting:context_injection; do
    cut_states "$WORKON_MD" "${s%%:*}" "${s#*:}"
done > "$T/child-cut.yaml"
for s in decide_first waiting_record resume_waiting; do
    grep -q "^  $s:" "$T/child-cut.yaml" || { fail "work-on.md's $s could not be cut from $WORKON_MD"; finish; }
done
# Keep, of each transition list, the edges whose target the child holds.
awk '
    /^      - target: / { keep = ($3 == "implementation" || $3 == "waiting_record" || $3 == "done_waiting" || $3 == "decide_first" || $3 == "deferral_approval") }
    /^  [a-z_]+:$/ { keep = 1 }
    /^    [a-z_]+:/ { keep = 1 }
    keep
' "$T/child-cut.yaml" > "$T/child-states.yaml"
{
    cat <<'EOF'
---
name: child
version: "1.0"
initial_state: entry
states:
  entry:
    gates:
      continues_waiting:
        type: context-exists
        key: decide_question
        overridable: false
    transitions:
      - target: implementation
        when:
          gates.continues_waiting.exists: false
      - target: resume_waiting
        when:
          gates.continues_waiting.exists: true
  implementation:
    accepts:
      impl:
        type: enum
        values: [done, ask, defer]
        required: true
    transitions:
      - target: done
        when:
          impl: done
      - target: decide_first
        when:
          impl: ask
        context_assignments:
          decide_origin: implementation
      - target: deferral_approval
        when:
          impl: defer
  deferral_approval:
    gates:
      answer_cited:
        type: command
        command: '"{{PLUGIN_ROOT}}/skills/work-on/scripts/decide-first-gate.sh" --approval "{{SESSION_NAME}}"'
        overridable: false
    accepts:
      approval:
        type: enum
        values: [approved, needs_answer]
        required: true
    transitions:
      - target: done
        when:
          approval: approved
          gates.answer_cited.exit_code: 0
      - target: decide_first
        when:
          approval: needs_answer
        context_assignments:
          decide_origin: deferral_approval
EOF
    cat "$T/child-states.yaml"
    cat <<'EOF'
  done_waiting:
    terminal: true
    failure: true
    result:
      question: "${context.decide_question}"
  done:
    terminal: true
  skipped_due_to_dep_failure:
    terminal: true
    skipped_marker: true
---
EOF
    for s in entry implementation deferral_approval decide_first waiting_record resume_waiting done_waiting done skipped_due_to_dep_failure; do
        printf '\n## %s\n\nThe %s state.\n' "$s" "$s"
    done
} | sed "s|{{PLUGIN_ROOT}}|$P|g" > "$T/child.md"
for t in execute.md child.md; do
    koto template compile "$T/$t" > /dev/null 2> "$T/compile.err" \
        || { fail "the walk's $t does not compile: $(cat "$T/compile.err")"; finish; }
done

# --- helpers ------------------------------------------------------------------------

# state <session>
state() { koto status "$1" 2> "$T/status.err" | jq -r '.current_state // empty'; }
# tick <session> [evidence file]
tick() {
    if [ -n "${2:-}" ]; then
        koto next "$1" --no-cleanup --with-data "@$2" > "$T/tick.out" 2> "$T/tick.err"
    else
        koto next "$1" --no-cleanup > "$T/tick.out" 2> "$T/tick.err"
    fi
    TICK_RC=$?
}
# submit <session> <json>
submit() {
    printf '%s\n' "$2" > "$T/ev.json"
    tick "$1" "$T/ev.json"
}
content() {
    jq -n --arg label "$2" '{
        context: "The build cache is lost on every runner restart.",
        problem: "Two stores fit, and they differ in what an operator has to run.",
        question: "Which store should the build cache use?",
        options: [
            {label: "SQLite", reason: "One file beside the runner, no server to run."},
            {label: "Postgres", reason: "Shared across runners, but a server to keep up."}
        ],
        ground: "Picking a server changes what the team operates.",
        waiting: ["the step that needs the store"],
        label: $label
    }' > "$1"
}
content "$T/q.json" "build cache store"
# ask <child>: the child reaches decide_first from implementation, records an
# undecided attempt, raises its question and submits raised; the question's
# identity lands in $Q.
ask() {
    submit "$1" '{"impl":"ask"}'
    [ "$(state "$1")" = decide_first ] || { fail "$1 did not reach decide_first: $(cat "$T/tick.out" "$T/tick.err")"; return 1; }
    "$SHIRABE" question attempt --in "$1" --what "cache store" --result undecided --state implementation:1 > "$T/att.out" 2> "$T/att.err" \
        || { fail "attempt in $1: $(cat "$T/att.out" "$T/att.err")"; return 1; }
    "$SHIRABE" question raise --in "$1" --content "$T/q.json" --attempt "$(jq -r '.id' "$T/att.out")" --state implementation:1 > "$T/raise.out" 2> "$T/raise.err" \
        || { fail "raise in $1: $(cat "$T/raise.out" "$T/raise.err")"; return 1; }
    Q=$(jq -r '.identity // empty' "$T/raise.out")
    submit "$1" '{"decide_outcome":"raised"}'
    eq "$1 waits at done_waiting on its question" done_waiting "$(state "$1")"
}
# finish_child <child>: the child at implementation submits done.
finish_child() {
    submit "$1" '{"impl":"done"}'
    eq "$1 finishes" done "$(state "$1")"
}

# The owner's verified answer, from a recorded prompt, as the gate's suite
# makes one.
if [ -n "$RECORDS_HOME" ]; then
    records_dir_make shirabe-park-walk-test || { fail "$RECORDS_WHY"; finish; }
fi
harness_id() {
    od -An -N16 -tx1 /dev/urandom | tr -d ' \n' \
        | sed 's/^\(........\)\(....\)\(....\)\(....\)\(............\)$/\1-\2-\3-\4-\5/'
}
# owner_answers <identity>: the owner's answer to it, in $OWNER_ANS.
owner_answers() {
    local h
    "$SHIRABE" question render "$1" > "$T/render.out" 2> "$T/render.err" || { fail "render $1: $(cat "$T/render.err")"; return 1; }
    sleep 1
    h=$(harness_id)
    jq -c --slurpfile r "$T/render.out" --arg h "$h" --arg pick SQLite \
        --arg now "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" '
        ($r[0].prompts[0].questions) as $qs
        | if .type == "assistant" then
              .message.content[0].input.questions = $qs
              | .wireToolInputs["toolu_ZQXMARKERcall000000000001"].questions = $qs
          else
              .toolUseResult.questions = $qs
              | .toolUseResult.answers = {($qs[0].question): $pick}
          end
        | .timestamp = $now | .session_id = $h | .sessionId = $h' "$FIXTURE" > "$RECORDS/$h.jsonl"
    CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question answer "$1" --in desk > "$T/answer.out" 2> "$T/answer.err"
    OWNER_ANS="$(jq -r '.session // empty' "$T/answer.out"):$(jq -r '.id // empty' "$T/answer.out")"
    [ "$(jq -r '.reading // empty' "$T/answer.out")" = verified ] || fail "the owner's answer to $1 does not read verified: $(cat "$T/answer.out" "$T/answer.err")"
}
park() { bash "$P/skills/execute/scripts/park.sh" "$@" > "$T/park.out" 2> "$T/park.err"; PARK_RC=$?; }

cat > "$T/desk.md" <<'EOF'
---
name: desk
version: "1.0"
initial_state: open
states:
  open:
    terminal: true
---

## open

The owner's desk.
EOF
koto init desk --template "$T/desk.md" > "$T/init.out" 2> "$T/init.err" || { fail "koto init desk: $(cat "$T/init.out" "$T/init.err")"; finish; }
koto init stranger --template "$T/desk.md" > "$T/init.out" 2> "$T/init.err" || { fail "koto init stranger: $(cat "$T/init.out" "$T/init.err")"; finish; }

# --- runs that reach no covered exit ---------------------------------------------------

# wd_template <execute.md> <out>: its states from worktree_discipline_check up
# to pr_finalization, as committed, children on child.md, the states it
# leaves to as terminal stand-ins. A first state, facts, gates on the two keys
# worktree_discipline_check's decider reads, as drift_facts does in the
# template, which koto requires of a decider's inputs.
wd_template() {
    cut_states "$1" worktree_discipline_check pr_finalization \
        | sed 's|default_template: ../../work-on/koto-templates/work-on.md|default_template: child.md|' > "$2.states"
    {
        printf '%s\n' '---' 'name: execute' 'version: "1.0"' 'initial_state: facts' 'variables:' \
            '  PLAN_DOC:' '    required: true' '  PLAN_SLUG:' '    required: true' '  PLUGIN_ROOT:' '    required: true' 'states:' \
            '  facts:' '    gates:' '      drift:' '        type: context-exists' '        key: drift_facts.json' \
            '      intent:' '        type: context-exists' '        key: plan_intent.md' '    transitions:' \
            '      - target: worktree_discipline_check' '        when:' '          gates.drift.exists: true' \
            '          gates.intent.exists: true'
        cat "$2.states"
        printf '%s\n' '  pr_finalization:' '    terminal: true' '  escalate:' '    terminal: true' '    failure: true' \
            '  done_blocked:' '    terminal: true' '    failure: true' '    result:' '      outcome: "${context.outcome}"' \
            '      step: "${context.step}"' '---'
        for s in facts $(sed -n 's/^  \([a-z_]*\):$/\1/p' "$2.states") pr_finalization escalate done_blocked; do
            printf '\n## %s\n\nThe %s state.\n' "$s" "$s"
        done
    } > "$2"
}
PRE_WHY=""
if ! command -v git > /dev/null; then
    PRE_WHY="git is not on PATH"
elif ! git -C "$REPO" log --format=%H -S'  decide_first:' -- skills/execute/koto-templates/execute.md > "$T/pin.log" 2> "$T/pin.err"; then
    PRE_WHY="git log failed: $(cat "$T/pin.err")"
elif [ -z "$(sed -n '$p' "$T/pin.log")" ]; then
    PRE_WHY="no commit in this clone adds decide_first to execute.md"
elif ! git -C "$REPO" show "$(sed -n '$p' "$T/pin.log")^:skills/execute/koto-templates/execute.md" > "$T/execute-pre.md" 2> "$T/pin.err"; then
    PRE_WHY="execute.md before decide_first is not readable: $(cat "$T/pin.err")"
elif grep -q '^  decide_first:' "$T/execute-pre.md"; then
    PRE_WHY="the template before the commit that added decide_first already holds it"
fi

if [ -n "$PRE_WHY" ]; then
    if [ -n "${GITHUB_ACTIONS:-}" ]; then
        fail "no covered exit and an old session: $PRE_WHY"
    else
        echo "SKIP: no covered exit and an old session: $PRE_WHY"
    fi
else
    wd_template "$T/execute-pre.md" "$T/wd-pre.md"
    wd_template "$EXEC_MD" "$T/wd-head.md"
    for t in wd-pre.md wd-head.md; do
        koto template compile "$T/$t" > /dev/null 2> "$T/compile.err" || fail "$t does not compile: $(cat "$T/compile.err")"
    done
    # A shirabe that logs each call, first on PATH for these runs only.
    mkdir -p "$T/logbin"
    printf '%s\n' '#!/usr/bin/env bash' "printf '%s\\n' \"\$*\" >> \"$T/shirabe.log\"" "exec \"$SHIRABE\" \"\$@\"" > "$T/logbin/shirabe"
    chmod +x "$T/logbin/shirabe"
    : > "$T/shirabe.log"
    SAVED_PATH=$PATH
    export PATH="$T/logbin:$PATH"
    printf '%s\n' '[{"name":"a","waits_on":[]},{"name":"b","waits_on":[]}]' > "$T/PLAN-seq.md.tasks"
    : > "$T/PLAN-seq.md"
    jq -n --slurpfile t "$T/PLAN-seq.md.tasks" '{tasks: $t[0]}' > "$T/seq-tasks.json"
    # facts <session>: the two keys drift_facts writes in the template.
    facts() {
        printf '{"changed":["src/api.go"]}\n' | koto context add "$1" drift_facts.json > /dev/null 2> "$T/ctx.err" \
            && printf 'Build the cache on the existing API.\n' | koto context add "$1" plan_intent.md > /dev/null 2> "$T/ctx.err" \
            || fail "koto context add in $1: $(cat "$T/ctx.err")"
    }
    # seq_walk <session> <template>: the state after each tick, in $SEQ.
    seq_walk() {
        SEQ=""
        koto init "$1" --template "$2" --var "PLAN_DOC=$T/PLAN-seq.md" --var PLAN_SLUG=seq --var "PLUGIN_ROOT=$P" > "$T/init.out" 2> "$T/init.err" \
            || { fail "koto init $1: $(cat "$T/init.out" "$T/init.err")"; return 1; }
        facts "$1"
        tick "$1"; SEQ="$SEQ $(state "$1")"
        submit "$1" '{"impact":"informational"}'; SEQ="$SEQ $(state "$1")"
        tick "$1" "$T/seq-tasks.json"; SEQ="$SEQ $(state "$1")"
        for c in a b; do
            tick "$1.$c"; SEQ="$SEQ $c:$(state "$1.$c")"
            submit "$1.$c" '{"impl":"done"}'; SEQ="$SEQ $c:$(state "$1.$c")"
        done
        tick "$1"; SEQ="$SEQ $(state "$1")"
    }
    if seq_walk seq-pre "$T/wd-pre.md"; then
        SEQ_PRE=$SEQ
        if seq_walk seq-head "$T/wd-head.md"; then
            echo "states, tick by tick:$SEQ_PRE"
            eq "a run with no covered exit lands in the same state at every tick before and after decide_first" "$SEQ_PRE" "$SEQ"
            case "$SEQ" in *" pr_finalization") pass "and reaches pr_finalization" ;; *) fail "the walk ended at [$SEQ]" ;; esac
        fi
    fi
    if grep -q '^question' "$T/shirabe.log"; then
        fail "a run with no covered exit called shirabe question: $(grep '^question' "$T/shirabe.log")"
    else
        pass "a run with no covered exit makes no shirabe question call"
    fi

    # An old session: opened on the earlier template, ticked with the
    # branch's scripts, it stops where it did.
    if koto init old --template "$T/wd-pre.md" --var "PLAN_DOC=$T/PLAN-seq.md" --var PLAN_SLUG=seq --var "PLUGIN_ROOT=$P" > "$T/init.out" 2> "$T/init.err"; then
        facts old
        tick old
        submit old '{"impact":"intent-changing","rationale":"main removed the interface the PLAN builds on"}'
        eq "a session on the earlier template reaches done_blocked on intent-changing" done_blocked "$(state old)"
        eq "with step execute:re-evaluation" execute:re-evaluation "$(koto context get old step 2> "$T/ctx.err")"
        koto context exists old decide_origin > /dev/null 2>&1 && fail "the old session arrived at decide_first" || pass "and never arrives at decide_first"
    else
        fail "koto init old from the earlier template: $(cat "$T/init.out" "$T/init.err")"
    fi
    export PATH=$SAVED_PATH
fi

# --- the walk -------------------------------------------------------------------------

# kid <step>: the child koto's own list names for the step, read here without
# the scripts' help.
kid() {
    koto workflows --children "$RUN" 2> "$T/kid.err" | jq -r --arg s "$1" '.[] | select(.task_name == $s) | .name'
}

# walk <slug> <template> <suffix>: the walk on a run opened from <template>,
# where a's child is named <run>.a<suffix>. A template with a state before the
# batch is rewound to it and given the same tasks again first.
walk() {
    RUN="execute-$1"
    printf '%s\n' '[{"name":"a","waits_on":[]},{"name":"b","waits_on":[]},{"name":"c","waits_on":["a"]}]' > "$T/PLAN-$1.md.tasks"
    : > "$T/PLAN-$1.md"
    jq -n --slurpfile t "$T/PLAN-$1.md.tasks" '{tasks: $t[0]}' > "$T/walk-tasks.json"
    koto init "$RUN" --template "$2" --var "PLAN_DOC=$T/PLAN-$1.md" --var "PLAN_SLUG=$1" --var "PLUGIN_ROOT=$P" > "$T/init.out" 2> "$T/init.err" \
        || { fail "koto init $RUN: $(cat "$T/init.out" "$T/init.err")"; finish; }
    if [ "$2" != "$T/execute.md" ]; then
        submit "$RUN" '{"ready":"yes"}'
        tick "$RUN" "$T/walk-tasks.json"
        koto rewind "$RUN" > "$T/rewind.out" 2> "$T/rewind.err" || fail "koto rewind $RUN: $(cat "$T/rewind.out" "$T/rewind.err")"
        eq "the run is back before its batch" before "$(state "$RUN")"
        submit "$RUN" '{"ready":"yes"}'
    fi
    tick "$RUN" "$T/walk-tasks.json"
    eq "the batch is spawned and waits on its children" spawn_and_await "$(state "$RUN")"
    A=$(kid a)
    B=$(kid b)
    eq "a's child has the name this koto gives it" "$RUN.a$3" "$A"

    tick "$A"
    eq "a starts at implementation" implementation "$(state "$A")"
    ask "$A"
    QA=$Q
    tick "$B"
    finish_child "$B"
    park mark "$RUN" --child "$A"
    eq "park.sh mark parks a's step on its question" "0:$QA" "$PARK_RC:$(cat "$T/park.out")"
    eq "under the step's own name" "$QA" "$(koto context get "$RUN" parked/a 2> "$T/ctx.err" || cat "$T/ctx.err")"
    park list "$RUN"
    eq "park.sh list names the step, once" "a $QA open" "$(awk '{ print $1, $2, $3 }' "$T/park.out")"

    tick "$RUN"
    eq "with a parked and c waiting on it, the run ends at done_waiting" done_waiting "$(state "$RUN")"
    eq "done_waiting's result names a's question" "$QA" "$(koto status "$RUN" | jq -r '.result.payload.question // empty')"
    C=$(kid c)
    c_state=""
    [ -z "$C" ] || c_state=$(state "$C")
    case "$c_state" in
        ''|skipped_due_to_dep_failure) pass "c never started while a was parked ($c_state)" ;;
        *) fail "c stands at $c_state while a is parked" ;;
    esac

    if [ -z "$RECORDS" ]; then
        if [ "$1" = walk ]; then w="the walk"; else w="the walk again"; fi
        skip_record "$w: the owner's answer to a's question, and the rest of the walk from it"
        return 0
    fi
    owner_answers "$QA"

    # Re-invocation: execute-open.sh rewinds a run at done_waiting once its
    # questions are closed.
    koto rewind "$RUN" > "$T/rewind.out" 2> "$T/rewind.err" || fail "koto rewind $RUN: $(cat "$T/rewind.out" "$T/rewind.err")"
    eq "the rewind lands at waiting_record, the state the last tick chained through" waiting_record "$(state "$RUN")"
    tick "$RUN"
    eq "waiting_record finds no open question and returns to spawn_and_await" spawn_and_await "$(state "$RUN")"
    eq "waiting_questions reads none" none "$(koto context get "$RUN" waiting_questions)"
    eq "the batch holds while a's key stands on an answered question" spawn_and_await "$(state "$RUN")"

    park clear "$RUN" a
    [ "$PARK_RC" -eq 1 ] && pass "park.sh clear refuses before any decision cites the answer" \
        || fail "park.sh clear before a citation: exit $PARK_RC: $(cat "$T/park.out" "$T/park.err")"

    jq -n '{retry_failed: {children: ["a"], include_skipped: true}}' > "$T/retry.json"
    tick "$RUN" "$T/retry.json"
    [ "$TICK_RC" -eq 0 ] && pass "retry_failed with include_skipped is accepted at the batch" \
        || fail "retry_failed: exit $TICK_RC: $(cat "$T/tick.out" "$T/tick.err")"
    tick "$RUN" "$T/walk-tasks.json"
    [ "$TICK_RC" -eq 0 ] && pass "the same tasks are submitted again" \
        || fail "the tasks again: exit $TICK_RC: $(cat "$T/tick.out" "$T/tick.err")"
    eq "a is back at its first state" entry "$(state "$A")"
    eq "a keeps its decide_question" "$QA" "$(koto context get "$A" decide_question)"

    tick "$A"
    eq "a resumes at resume_waiting and holds until its attempt cites the answer" resume_waiting "$(state "$A")"
    "$SHIRABE" question attempt --in "$A" --what "cache store" --result decided --chosen SQLite --basis "$OWNER_ANS" --state implementation:1 > "$T/att.out" 2> "$T/att.err" \
        || fail "a's deciding attempt: $(cat "$T/att.out" "$T/att.err")"
    tick "$A"
    eq "once cited, a goes back to implementation" implementation "$(state "$A")"
    finish_child "$A"

    park clear "$RUN" a
    eq "park.sh clear removes a's key once a cites the answer" 0 "$PARK_RC"
    koto context exists "$RUN" parked/a > /dev/null 2>&1
    eq "parked/a is gone" 1 "$?"

    tick "$RUN"
    C=$(kid c)
    tick "$C"
    eq "c starts once a is done" implementation "$(state "$C")"
    finish_child "$C"
    tick "$RUN"
    eq "every step landed: the batch reaches pr_finalization" pr_finalization "$(state "$RUN")"
}
walk walk "$T/execute.md" ""

# The same walk when koto has named the steps' children otherwise: the batch
# is given its tasks twice, and from 0.59.0 the second children are
# <run>.<step>-2, the first ones keeping the plain names. An older koto uses
# the plain names again.
KOTO_VERSION=$(koto version | head -n 1 | sed -n 's/^koto v\{0,1\}\([0-9][0-9.]*\).*$/\1/p')
KOTO_MINOR=${KOTO_VERSION#*.}
KOTO_MINOR=${KOTO_MINOR%%.*}
if [ "${KOTO_VERSION%%.*}" -gt 0 ] || [ "$KOTO_MINOR" -ge 59 ]; then SECOND=-2; else SECOND=""; fi
awk '
    $0 == "initial_state: spawn_and_await" { print "initial_state: before"; next }
    $0 == "states:" { print; print "  before:"; print "    accepts:"; print "      ready:"; print "        type: enum"
                      print "        values: [\"yes\"]"; print "        required: true"; print "    transitions:"
                      print "      - target: spawn_and_await"; print "        when:"; print "          ready: \"yes\""; next }
    $0 == "## spawn_and_await" { print "## before"; print ""; print "The before state."; print "" }
    { print }
' "$T/execute.md" > "$T/execute-twice.md"
echo "# koto ${KOTO_VERSION:-unknown}: a's second child is named <run>.a$SECOND"
walk again "$T/execute-twice.md" "$SECOND"

# A child koto doesn't list under the run is refused, whatever its name says.
koto init execute-again.zz --template "$T/desk.md" > "$T/init.out" 2> "$T/init.err" || fail "koto init execute-again.zz: $(cat "$T/init.out" "$T/init.err")"
park mark "$RUN" --child execute-again.zz
if [ "$PARK_RC" -eq 1 ] && grep -q "is not a child of execute-again that koto lists" "$T/park.err" "$T/park.out"; then
    pass "park.sh mark refuses a session that is only named like a child"
else
    fail "park.sh mark of an unlisted child: exit $PARK_RC: $(cat "$T/park.out" "$T/park.err")"
fi

# --- the refusals ---------------------------------------------------------------------

RUN=execute-refuse
printf '%s\n' '[{"name":"x","waits_on":[]},{"name":"y","waits_on":[]}]' > "$T/PLAN-refuse.md.tasks"
: > "$T/PLAN-refuse.md"
jq -n --slurpfile t "$T/PLAN-refuse.md.tasks" '{tasks: $t[0]}' > "$T/refuse-tasks.json"
koto init "$RUN" --template "$T/execute.md" --var "PLAN_DOC=$T/PLAN-refuse.md" --var PLAN_SLUG=refuse --var "PLUGIN_ROOT=$P" > "$T/init.out" 2> "$T/init.err" \
    || { fail "koto init $RUN: $(cat "$T/init.out" "$T/init.err")"; finish; }
tick "$RUN" "$T/refuse-tasks.json"
for s in x y; do
    tick "$RUN.$s"
    ask "$RUN.$s"
    eval "Q_$s=\$Q"
    park mark "$RUN" --child "$RUN.$s"
done
tick "$RUN"
eq "with both parked, the run ends at done_waiting" done_waiting "$(state "$RUN")"

# refused_by <answerer> <child> <identity> <label>: koto refuses the answer
# itself, exit 2 with invalid_decision on field `in` (not the addressee) or
# `by` (the question waits on a person), and records nothing.
refused_by() {
    local rc code field
    koto decisions answer --in="$1" --text=SQLite --by=session -- "$2" "${3##*/}" > "$T/ans.out" 2> "$T/ans.err"
    rc=$?
    code=$(jq -r '.code // empty' "$T/ans.out" 2> /dev/null)
    field=$(jq -r '.field // empty' "$T/ans.out" 2> /dev/null)
    if [ "$rc" = 2 ] && [ "$code" = invalid_decision ] && { [ "$field" = in ] || [ "$field" = by ]; }; then
        pass "$4: koto refuses it, invalid_decision on --$field"
    else
        fail "$4: want exit 2, invalid_decision on --in or --by; got exit $rc: $(cat "$T/ans.out" "$T/ans.err")"
    fi
}
refused_by "$RUN" "$RUN.x" "$Q_x" "the run's own answer to its step's question"
refused_by stranger "$RUN.y" "$Q_y" "an unrelated session's answer"
eq "with both answers refused, the run still waits" done_waiting "$(state "$RUN")"
park list "$RUN"
for s in x y; do
    grep -q "^$s .* open\$" "$T/park.out" && pass "park.sh list: $s stays parked, its question open" \
        || fail "park.sh list, $s: $(cat "$T/park.out" "$T/park.err")"
done
park cited "$RUN"
eq "park.sh cited finds no answer with authority" 1 "$PARK_RC"

# The route koto allows: the step's run links a dispatcher only after the
# raise and passes the question up to it, so the dispatcher is the addressee
# and koto records its answer. It carries no authority over the batch: the
# dispatcher was not one the step answered to when it asked.
RUN=execute-latelink
printf '%s\n' '[{"name":"z","waits_on":[]}]' > "$T/PLAN-latelink.md.tasks"
: > "$T/PLAN-latelink.md"
jq -n --slurpfile t "$T/PLAN-latelink.md.tasks" '{tasks: $t[0]}' > "$T/latelink-tasks.json"
koto init "$RUN" --template "$T/execute.md" --var "PLAN_DOC=$T/PLAN-latelink.md" --var PLAN_SLUG=latelink --var "PLUGIN_ROOT=$P" > "$T/init.out" 2> "$T/init.err" \
    || { fail "koto init $RUN: $(cat "$T/init.out" "$T/init.err")"; finish; }
koto init manager --template "$T/desk.md" > "$T/init.out" 2> "$T/init.err" || { fail "koto init manager: $(cat "$T/init.out" "$T/init.err")"; finish; }
tick "$RUN" "$T/latelink-tasks.json"
tick "$RUN.z"
ask "$RUN.z"
Q_z=$Q
park mark "$RUN" --child "$RUN.z"
tick "$RUN"
eq "with z parked, the run ends at done_waiting" done_waiting "$(state "$RUN")"
koto session link "$RUN.z" --dispatched-by manager > "$T/link.out" 2> "$T/link.err" \
    || fail "link $RUN.z to manager after the raise: $(cat "$T/link.out" "$T/link.err")"
koto decisions readdress --in="$RUN.z" --to=session:manager --by=session --reason "the manager decides" -- "$RUN.z" "${Q_z##*/}" \
    > "$T/readdress.out" 2> "$T/readdress.err" \
    || fail "readdress $Q_z to manager: $(cat "$T/readdress.out" "$T/readdress.err")"
koto decisions answer --in=manager --text=SQLite --by=session -- "$RUN.z" "${Q_z##*/}" > "$T/ans.out" 2> "$T/ans.err" \
    && pass "koto records the answer of a dispatcher linked after the raise" \
    || fail "the late-linked dispatcher's answer: $(cat "$T/ans.out" "$T/ans.err")"
koto rewind "$RUN" > "$T/rewind.out" 2> "$T/rewind.err" || fail "koto rewind $RUN: $(cat "$T/rewind.out" "$T/rewind.err")"
tick "$RUN"
park list "$RUN"
grep -q "^z .* unauthorized " "$T/park.out" && pass "park.sh list names z's answer unauthorized" \
    || fail "park.sh list: $(cat "$T/park.out" "$T/park.err")"
park clear "$RUN" z
if [ "$PARK_RC" -eq 1 ] && grep -q "carries no authority" "$T/park.err" "$T/park.out"; then
    pass "park.sh clear refuses z's answer: no authority"
else
    fail "park.sh clear z: exit $PARK_RC: $(cat "$T/park.out" "$T/park.err")"
fi
park cited "$RUN"
eq "park.sh cited finds no answer with authority" 1 "$PARK_RC"
eq "the batch holds on an answer without authority" spawn_and_await "$(state "$RUN")"

# --- a run an anchor dispatched ---------------------------------------------------------

# The run is held by the anchor of the agent session that opened it (worker),
# and that anchor names the coordinator's (lead) as its dispatcher. Step p's
# question goes to lead by default and lead answers; q's is passed to worker,
# which holds the run, and answered there.
koto session anchor open --harness-session lead --source startup > "$T/anchor.out" 2> "$T/anchor.err" \
    && koto session anchor open --harness-session worker --source startup --dispatched-by anchor-lead > "$T/anchor.out" 2> "$T/anchor.err" \
    || { fail "koto session anchor open: $(cat "$T/anchor.out" "$T/anchor.err")"; finish; }
RUN=execute-anchored
printf '%s\n' '[{"name":"p","waits_on":[]},{"name":"q","waits_on":[]}]' > "$T/PLAN-anchored.md.tasks"
: > "$T/PLAN-anchored.md"
jq -n --slurpfile t "$T/PLAN-anchored.md.tasks" '{tasks: $t[0]}' > "$T/anchored-tasks.json"
export KOTO_ANCHOR=anchor-worker
koto init "$RUN" --template "$T/execute.md" --var "PLAN_DOC=$T/PLAN-anchored.md" --var PLAN_SLUG=anchored --var "PLUGIN_ROOT=$P" > "$T/init.out" 2> "$T/init.err" \
    || { fail "koto init $RUN: $(cat "$T/init.out" "$T/init.err")"; finish; }
eq "koto records the run's dispatcher as an anchor" "anchor-lead anchor" "$(koto session origin "$RUN" | jq -r '.origin | "\(.dispatcher) \(.dispatcher_kind)"')"
tick "$RUN" "$T/anchored-tasks.json"
for s in p q; do
    tick "$RUN.$s"
    ask "$RUN.$s"
    eval "Q_$s=\$Q"
    park mark "$RUN" --child "$RUN.$s"
done
tick "$RUN"
eq "with p and q parked, the anchored run ends at done_waiting" done_waiting "$(state "$RUN")"
KOTO_ANCHOR=anchor-lead koto decisions answer --in=anchor-lead --text=SQLite --by=session -- "$RUN.p" "${Q_p##*/}" > "$T/ans.out" 2> "$T/ans.err" \
    || fail "anchor-lead's answer to p: $(cat "$T/ans.out" "$T/ans.err")"
LEAD_ANS="anchor-lead:$(jq -r '.decision.id // .id // empty' "$T/ans.out")"
koto decisions readdress --in="$RUN.q" --to=anchor:anchor-worker --by=session --reason "it decides" -- "$RUN.q" "${Q_q##*/}" > "$T/readdress.out" 2> "$T/readdress.err" \
    && koto decisions answer --in=anchor-worker --text=SQLite --by=session -- "$RUN.q" "${Q_q##*/}" > "$T/ans.out" 2> "$T/ans.err" \
    || fail "anchor-worker's answer to q: $(cat "$T/readdress.err" "$T/ans.out" "$T/ans.err")"
koto rewind "$RUN" > "$T/rewind.out" 2> "$T/rewind.err" || fail "koto rewind $RUN: $(cat "$T/rewind.out" "$T/rewind.err")"
tick "$RUN"
park list "$RUN"
eq "park.sh list names p's answer, by the anchor that dispatched the run, with authority" "p $Q_p answered $LEAD_ANS" "$(grep '^p ' "$T/park.out")"
grep -q "^q .* unauthorized anchor-worker:" "$T/park.out" && pass "park.sh list names q's answer, by the anchor that holds the run, unauthorized" \
    || fail "park.sh list, q: $(cat "$T/park.out" "$T/park.err")"
jq -n '{retry_failed: {children: ["p"], include_skipped: true}}' > "$T/retry.json"
tick "$RUN" "$T/retry.json"
tick "$RUN" "$T/anchored-tasks.json"
tick "$RUN.p"
eq "p holds at resume_waiting until its attempt cites the anchor's answer" resume_waiting "$(state "$RUN.p")"
"$SHIRABE" question attempt --in "$RUN.p" --what "cache store" --result decided --chosen SQLite --basis "$LEAD_ANS" --state implementation:1 > "$T/att.out" 2> "$T/att.err" \
    || fail "p's deciding attempt: $(cat "$T/att.out" "$T/att.err")"
tick "$RUN.p"
eq "once cited, p goes back to implementation" implementation "$(state "$RUN.p")"
park clear "$RUN" p
eq "park.sh clear takes p up on the dispatching anchor's answer" 0 "$PARK_RC"
park clear "$RUN" q
if [ "$PARK_RC" -eq 1 ] && grep -q "carries no authority" "$T/park.err" "$T/park.out"; then
    pass "park.sh clear refuses q's answer: no authority"
else
    fail "park.sh clear q: exit $PARK_RC: $(cat "$T/park.out" "$T/park.err")"
fi

# --- a step's deferral, answered first by the run's own agent session ---------------------

# as <harness id> <command...>: a call as that agent session makes it.
as() {
    local h=$1
    shift
    CLAUDE_CODE_SESSION_ID="$h" KOTO_ANCHOR="anchor-$h" "$@"
}
RUN=execute-defers
printf '%s\n' '[{"name":"r","waits_on":[]}]' > "$T/PLAN-defers.md.tasks"
: > "$T/PLAN-defers.md"
jq -n --slurpfile t "$T/PLAN-defers.md.tasks" '{tasks: $t[0]}' > "$T/defers-tasks.json"
as worker koto init "$RUN" --template "$T/execute.md" --var "PLAN_DOC=$T/PLAN-defers.md" --var PLAN_SLUG=defers --var "PLUGIN_ROOT=$P" > "$T/init.out" 2> "$T/init.err" \
    || { fail "koto init $RUN: $(cat "$T/init.out" "$T/init.err")"; finish; }
as worker tick "$RUN" "$T/defers-tasks.json"
R="$RUN.r"
# raise_deferral: r's question for its deferral, raised at decide_first.
raise_deferral() {
    as worker "$SHIRABE" question attempt --in "$R" --what "cache store" --result undecided --state deferral_approval:1 > "$T/att.out" 2> "$T/att.err" \
        || fail "attempt in $R: $(cat "$T/att.out" "$T/att.err")"
    as worker "$SHIRABE" question raise --in "$R" --content "$T/q.json" --attempt "$(jq -r '.id' "$T/att.out")" --state deferral_approval:1 > "$T/raise.out" 2> "$T/raise.err" \
        || fail "raise in $R: $(cat "$T/raise.out" "$T/raise.err")"
    Q=$(jq -r '.identity // empty' "$T/raise.out")
    as worker submit "$R" '{"decide_outcome":"raised"}'
    eq "r waits at done_waiting on its deferral" done_waiting "$(state "$R")"
    as worker park mark "$RUN" --child "$R"
    eq "park.sh mark parks r on that question" "$Q" "$(koto context get "$RUN" parked/r)"
}
as worker tick "$R"
as worker submit "$R" '{"impl":"defer"}'
as worker submit "$R" '{"approval":"approved"}'
eq "r's deferral isn't approved with no answer" deferral_approval "$(state "$R")"
as worker submit "$R" '{"approval":"needs_answer"}'
eq "r goes to decide_first with its deferral" decide_first "$(state "$R")"
raise_deferral
Q_r=$Q
as worker koto decisions readdress --in="$R" --to=anchor:anchor-worker --by=session --reason "it decides" -- "$R" "${Q_r##*/}" > "$T/readdress.out" 2> "$T/readdress.err" \
    && as worker koto decisions answer --in=anchor-worker --text=SQLite --by=session -- "$R" "${Q_r##*/}" > "$T/ans.out" 2> "$T/ans.err" \
    || fail "anchor-worker's answer to r: $(cat "$T/readdress.err" "$T/ans.out" "$T/ans.err")"
as worker park clear "$RUN" r
if [ "$PARK_RC" -eq 1 ] && grep -q "raises the question again" "$T/park.err" "$T/park.out" \
    && grep -q "doesn't count for $RUN; who can still answer: a verified person, or the dispatcher the run had when it raised the question, with an answer stamped by an agent session koto connects to it" "$T/park.err"; then
    pass "park.sh clear refuses the run's own answer to r's deferral, says to raise it again, and who can answer"
else
    fail "park.sh clear r: exit $PARK_RC: $(cat "$T/park.out" "$T/park.err")"
fi
as worker koto rewind "$R" > "$T/rewind.out" 2> "$T/rewind.err" || fail "koto rewind $R: $(cat "$T/rewind.out" "$T/rewind.err")"
as worker tick "$R"
eq "r, rewound, is back at decide_first" decide_first "$(state "$R")"
raise_deferral
[ "$Q" != "$Q_r" ] && pass "r's second question is a new one" || fail "r raised $Q twice"
as lead koto decisions answer --in=anchor-lead --text=SQLite --by=session -- "$R" "${Q##*/}" > "$T/ans.out" 2> "$T/ans.err" \
    || fail "anchor-lead's answer to r: $(cat "$T/ans.out" "$T/ans.err")"
LEAD_ANS="anchor-lead:$(jq -r '.decision.id // .id // empty' "$T/ans.out")"
as worker park list "$RUN"
eq "park.sh list names the dispatcher's answer to it, with authority" "r $Q answered $LEAD_ANS" "$(grep '^r ' "$T/park.out")"
[ "$(state "$RUN")" != done_waiting ] || as worker koto rewind "$RUN" > "$T/rewind.out" 2> "$T/rewind.err" || fail "koto rewind $RUN: $(cat "$T/rewind.out" "$T/rewind.err")"
as worker tick "$RUN"
jq -n '{retry_failed: {children: ["r"], include_skipped: true}}' > "$T/retry.json"
as worker tick "$RUN" "$T/retry.json"
as worker tick "$RUN" "$T/defers-tasks.json"
as worker tick "$R"
eq "r holds at resume_waiting until its attempt cites that answer" resume_waiting "$(state "$R")"
as worker "$SHIRABE" question attempt --in "$R" --what "cache store" --result decided --chosen "defer it" --basis "$LEAD_ANS" --state deferral_approval:1 > "$T/att.out" 2> "$T/att.err" \
    || fail "r's deciding attempt: $(cat "$T/att.out" "$T/att.err")"
as worker tick "$R"
eq "once cited, r goes back to deferral_approval" deferral_approval "$(state "$R")"
as worker submit "$R" '{"approval":"approved"}'
eq "r's deferral is approved on the dispatcher's answer, and r finishes" done "$(state "$R")"
as worker park clear "$RUN" r
eq "park.sh clear takes r up" 0 "$PARK_RC"
unset KOTO_ANCHOR

# A history that reads neither open nor closed keeps the step parked: koto,
# wrapped, answers x's history with no `open` field.
REAL_KOTO_BIN=$(command -v koto)
mkdir -p "$T/oddbin"
printf '%s\n' '#!/usr/bin/env bash' \
    "if [ \"\$1 \$2\" = 'decisions history' ]; then echo '{\"events\":[]}'; exit 0; fi" \
    "exec \"$REAL_KOTO_BIN\" \"\$@\"" > "$T/oddbin/koto"
chmod +x "$T/oddbin/koto"
RUN=execute-refuse
PATH="$T/oddbin:$PATH" park clear "$RUN" x
if [ "$PARK_RC" -eq 2 ] && grep -q "reads neither open nor closed" "$T/park.err"; then
    pass "park.sh clear keeps x parked on a history that reads neither open nor closed"
else
    fail "park.sh clear on an odd history: exit $PARK_RC: $(cat "$T/park.out" "$T/park.err")"
fi
eq "x's key is still there" "$Q_x" "$(koto context get "$RUN" parked/x 2> "$T/ctx.err" || cat "$T/ctx.err")"

finish
