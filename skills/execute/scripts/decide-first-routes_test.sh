#!/usr/bin/env bash
# decide-first-routes_test.sh -- /execute's covered exit and its parked steps: the shape of
# execute.md's decide_first, park_own, spawn_and_await's parked edges,
# waiting_record and done_waiting, read from the compiled template; and
# park.sh and parked-state.sh run against a koto stand-in serving recorded
# records.
#
# The scripts run from a copy of their own layout under a scratch directory,
# beside a plan-to-tasks.sh that prints fixtures/park/tasks.json: three steps,
# step-3 waiting on step-1. The koto stand-in (fixtures/park/koto) answers from
# files each case writes; every question's history, content and decision list
# is a recorded fixture, never a live answer.
#
# Cases:
#   the table      fixtures/park/exits.json, /execute's one covered exit, is
#                  exactly the set of edges into decide_first
#   as before      every edge into escalate_upstream_drift and done_blocked
#                  other than decide_first's stop and spawn_and_await's
#                  parked stop is as it was at the merge-base, with its
#                  source, condition and assignments; every state but the
#                  named ones is identical to the merge-base's, the result
#                  maps of merged, ready_awaiting_merge, paused_for_review,
#                  done and done_blocked are equal, and execute-coordinated.md
#                  compiles to the same JSON
#   the template   the intent-changing edge out of worktree_discipline_check
#                  goes to decide_first, keeping failure_reason and assigning
#                  decide_origin and no decide_fresh; decide_first's three edges
#                  (raised to park_own on attempt_recorded 3 and waiting_steps
#                  0, decided resume and stop on decide_from 20) and its
#                  non-overridable gates, resume held by decide_laps;
#                  park_own records the question, then parks, and goes back
#                  to worktree_discipline_check when it closed first;
#                  escalate_parked has no gate; spawn_and_await's pr_finalization
#                  and escalate edges need parked_state 0, its parked edges
#                  route 1 to escalate_parked, 3 to waiting_record, a cited
#                  stop on 4 to escalate_upstream_drift; waiting_record goes
#                  to done_waiting or, on `none`, back to spawn_and_await;
#                  done_waiting is a failure terminal whose result is outcome
#                  waiting and the questions; decide-first-gate.sh maps
#                  worktree_discipline_check to 20
#   parked-state   0 with nothing ever parked, without reading the PLAN; 3
#                  when every step not landed is parked or waits on one, with
#                  a question= line; 1 with a step still running; 1 with a
#                  child failed outright; 4 with a closed question still
#                  parked; 3 for an unmarked child at done_waiting; after a
#                  clear, 1 until every step has a child, then 0
#   decide-first   --from maps worktree_discipline_check to 20; --laps
#                  refuses the fourth arrival from it
#   park.sh        mark --own parks the steps `waiting` names, or every step;
#                  mark --child refuses a child not at done_waiting and parks
#                  one that is; clear refuses an open question and an
#                  uncited answer, clears once the child cites it, and clears
#                  a withdrawn one at once; questions writes the identities,
#                  or `none`; reason appends once; cited answers 0 and 1;
#                  check refuses a step the PLAN does not hold; each
#                  fails on an empty answer to a read it makes, and an empty
#                  stored value isn't one
#   retire-batch   retire fails on an empty answer to a read it makes before
#                  the snapshot, with no snapshot, pin or cancel; on one for a
#                  question's history the batch stays live and the next run
#                  finishes; a list with no questions retires the batch
#
# Usage: bash skills/execute/scripts/decide-first-routes_test.sh
#   The merge-base is taken with DECIDE_FIRST_BASE, else origin/$GITHUB_BASE_REF,
#   else origin/main; the comparisons are skipped, saying so, when it or
#   execute.md at it can't be read. Under CI a shallow clone, or one with no
#   merge-base, is first fetched with the base ref's full history, so the pin
#   to the commit that added decide_first can read it on a push to main.
#
# Exit codes: 0 all cases pass (or jq is absent, every case skipped); 1 a
# case failed.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-view.sh" || exit 1
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
SRC_ROOT=$(cd "$SKILL_DIR/../.." && pwd)
FIX="$SCRIPT_DIR/fixtures/park"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }

command -v jq > /dev/null || suite_skip "jq is not on PATH -- no case ran"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/park-test.XXXXXX") || { echo "FAIL: mktemp"; exit 1; }
ktg_on_exit 'rm -rf "$WORK"'

# The merge-base's templates, read before any case runs.
BASE_REF="${DECIDE_FIRST_BASE:-}"
[ -n "$BASE_REF" ] || { [ -n "${GITHUB_BASE_REF:-}" ] && BASE_REF="origin/$GITHUB_BASE_REF"; }
[ -n "$BASE_REF" ] || BASE_REF=origin/main
BASE_DIR="$WORK/base"
BASE_WHY=""
# Under CI the checkout is one commit deep. On a pull request it has no
# merge-base with anything; on a push to main HEAD is origin/main, so the
# merge-base exists but the pin below needs the commits before it. The suite
# fetches the one ref it compares against, with its whole history, whenever
# the clone is shallow or has no merge-base, before looking; nowhere else
# does it fetch. A fetch that fails is named in BASE_WHY if a case then
# can't run.
FETCH_WHY=""
if [ "${GITHUB_ACTIONS:-}" = true ] && [ -z "${DECIDE_FIRST_BASE:-}" ] && command -v git > /dev/null; then
    SHALLOW=$(git -C "$SRC_ROOT" rev-parse --is-shallow-repository 2> /dev/null)
    if [ "$SHALLOW" = true ] || ! git -C "$SRC_ROOT" merge-base HEAD "$BASE_REF" > /dev/null 2>&1; then
        FETCH_REF="${BASE_REF#origin/}"
        if [ "$SHALLOW" = true ]; then
            git -C "$SRC_ROOT" fetch --no-tags --unshallow origin "+refs/heads/$FETCH_REF:refs/remotes/origin/$FETCH_REF" > "$WORK/fetch.out" 2>&1
        else
            git -C "$SRC_ROOT" fetch --no-tags origin "+refs/heads/$FETCH_REF:refs/remotes/origin/$FETCH_REF" > "$WORK/fetch.out" 2>&1
        fi || FETCH_WHY="fetching $BASE_REF failed: $(tail -2 "$WORK/fetch.out")"
        [ -z "$FETCH_WHY" ] || echo "note: $FETCH_WHY"
    fi
fi
if ! command -v git > /dev/null; then
    BASE_WHY="git is not on PATH"
elif ! BASE_SHA=$(git -C "$SRC_ROOT" merge-base HEAD "$BASE_REF" 2> "$WORK/base.err"); then
    BASE_WHY="no merge-base with $BASE_REF in this clone: $(cat "$WORK/base.err")"
else
    for t in execute/koto-templates/execute.md execute/koto-templates/execute-coordinated.md work-on/koto-templates/work-on.md; do
        mkdir -p "$BASE_DIR/skills/$(dirname "$t")"
        if ! git -C "$SRC_ROOT" show "$BASE_SHA:skills/$t" > "$BASE_DIR/skills/$t" 2> "$WORK/base.err"; then
            BASE_WHY="skills/$t is not readable at $BASE_SHA: $(cat "$WORK/base.err")"
            break
        fi
    done
    [ -z "$BASE_WHY" ] && grep -q '^  decide_first:' "$BASE_DIR/skills/execute/koto-templates/execute.md" \
        && BASE_WHY="the base $BASE_REF already holds /execute's decide_first"
fi
HEAD_SKILLS="$SRC_ROOT/skills"
BASE_SKILLS="$BASE_DIR/skills"
CMP_WHAT="$BASE_REF's merge-base"
PIN_SHA=""

# Once the base holds decide_first, the comparison is pinned to history, as
# /work-on's routes suite does: the commit that added decide_first to
# execute.md, against its parent. With neither in the clone the comparison is
# skipped, saying so, and under CI (GITHUB_ACTIONS) it fails instead.
if [ -n "$BASE_WHY" ] && command -v git > /dev/null; then
    PIN="$WORK/pin"
    mkdir -p "$PIN"
    if git -C "$SRC_ROOT" log --format=%H -S'  decide_first:' -- skills/execute/koto-templates/execute.md > "$PIN/log" 2> "$PIN/err"; then
        PIN_SHA=$(sed -n '$p' "$PIN/log")
        PIN_OK=yes
        if [ -z "$PIN_SHA" ]; then
            PIN_OK=""
            BASE_WHY="$BASE_WHY, and no commit in this clone adds decide_first to execute.md"
        else
            for side in pre post; do
                rev=$PIN_SHA
                [ "$side" = pre ] && rev="$PIN_SHA^"
                for t in execute/koto-templates/execute.md execute/koto-templates/execute-coordinated.md work-on/koto-templates/work-on.md; do
                    mkdir -p "$PIN/$side/skills/$(dirname "$t")"
                    if ! git -C "$SRC_ROOT" show "$rev:skills/$t" > "$PIN/$side/skills/$t" 2> "$PIN/err"; then
                        PIN_OK=""
                        BASE_WHY="$BASE_WHY, and skills/$t is not readable at $rev: $(cat "$PIN/err")"
                        break 2
                    fi
                done
            done
        fi
        if [ -n "$PIN_OK" ]; then
            HEAD_SKILLS="$PIN/post/skills"
            BASE_SKILLS="$PIN/pre/skills"
            CMP_WHAT="the parent of $PIN_SHA, the commit that added decide_first"
            BASE_SHA="$PIN_SHA^"
            BASE_WHY=""
        else
            PIN_SHA=""
        fi
    else
        BASE_WHY="$BASE_WHY, and git log failed: $(cat "$PIN/err")"
    fi
fi
[ -z "$BASE_WHY" ] || [ -z "$FETCH_WHY" ] || BASE_WHY="$BASE_WHY ($FETCH_WHY)"

# --- the template --------------------------------------------------------------------

REAL_KOTO=$(command -v koto || true)
if [ -n "$REAL_KOTO" ]; then
    JSON=$("$REAL_KOTO" template compile "$SKILL_DIR/koto-templates/execute.md" 2> "$WORK/compile.err" | tail -1)
    if [ -z "$JSON" ] || [ ! -f "$JSON" ]; then
        fail "execute.md does not compile: $(tail -3 "$WORK/compile.err")"
    else
        # The checks below read it without its edges to unit_ended.
        unit_ended_view "$JSON" > "$WORK/view.json" || fail "execute.md has no view without its unit_ended edges"
        JSON="$WORK/view.json"
        holds() { if jq -e "$2" "$JSON" > /dev/null; then pass "$1"; else fail "$1"; fi; }
        # The table: exactly the committed covered exits enter decide_first.
        got=$(jq -c '[.states | to_entries[] | .key as $s | .value.transitions[]? | select(.target == "decide_first")
            | {origin: $s, when: (.when // {})}] | sort_by(.origin)' "$JSON")
        want=$(jq -c '[.[] | {origin, when: {(.field): .value}}] | sort_by(.origin)' "$FIX/exits.json")
        echo "edges into decide_first: $got"
        eq "the edges into decide_first are exactly fixtures/park/exits.json" "$want" "$got"

        # As before: the edges into the two exits, and every untouched state.
        stop_edges() {
            jq -r '.states | to_entries[] | .key as $s | .value.transitions[]?
                | select(.target == "escalate_upstream_drift" or .target == "done_blocked")
                | select($s != "decide_first")
                | select(($s == "spawn_and_await" and .when["gates.parked_stop.exit_code"] != null) | not)
                | "\(.target) <- \($s)|\(.when // {} | tojson)|\(.context_assignments // {} | tojson)"' "$1" | sort
        }
        HJSON=$JSON
        if [ -z "$BASE_WHY" ] && [ -n "$PIN_SHA" ]; then
            HJSON=$("$REAL_KOTO" template compile "$HEAD_SKILLS/execute/koto-templates/execute.md" 2> "$WORK/pin-compile.err" | tail -1)
            if [ -z "$HJSON" ] || [ ! -f "$HJSON" ]; then
                BASE_WHY="execute.md at $PIN_SHA does not compile: $(tail -3 "$WORK/pin-compile.err")"
            fi
        fi
        if [ -n "$BASE_WHY" ]; then
            if [ -n "${GITHUB_ACTIONS:-}" ]; then
                fail "as before: $BASE_WHY; under CI the comparison must run"
            else
                echo "SKIP: as before: $BASE_WHY"
            fi
        else
            echo "as before: compared with $CMP_WHAT"
            BASE_JSON=$("$REAL_KOTO" template compile "$BASE_SKILLS/execute/koto-templates/execute.md" 2> "$WORK/base-compile.err" | tail -1)
            if [ -z "$BASE_JSON" ] || [ ! -f "$BASE_JSON" ]; then
                fail "execute.md at $BASE_SHA does not compile: $(tail -3 "$WORK/base-compile.err")"
            else
                stop_edges "$HJSON" > "$WORK/edges-branch.txt"
                stop_edges "$BASE_JSON" | grep -v '^escalate_upstream_drift <- worktree_discipline_check|' > "$WORK/edges-base.txt"
                echo "edges into escalate_upstream_drift and done_blocked, the new ones left out:"
                sed 's/^/  /' "$WORK/edges-branch.txt"
                echo "the same at $CMP_WHAT, the covered exit left out:"
                sed 's/^/  /' "$WORK/edges-base.txt"
                if diff "$WORK/edges-base.txt" "$WORK/edges-branch.txt" > "$WORK/edges.diff"; then
                    pass "every other edge into escalate_upstream_drift and done_blocked is as it was at the merge-base"
                else
                    fail "the edges into the two exits changed: $(cat "$WORK/edges.diff")"
                fi
                NAMED='["decide_first","park_own","escalate_parked","waiting_record","done_waiting","worktree_discipline_check","spawn_and_await"]'
                jq -S --argjson n "$NAMED" '.states | with_entries(select(.key as $k | $n | index($k) | not))' "$HJSON" > "$WORK/states-branch.json"
                jq -S --argjson n "$NAMED" '.states | with_entries(select(.key as $k | $n | index($k) | not))' "$BASE_JSON" > "$WORK/states-base.json"
                if diff "$WORK/states-base.json" "$WORK/states-branch.json" > "$WORK/states.diff"; then
                    pass "every state but the named ones is identical to the merge-base's"
                else
                    fail "a state outside the named ones changed: $(sed -n 1,40p "$WORK/states.diff")"
                fi
                for t in merged ready_awaiting_merge paused_for_review done done_blocked; do
                    eq "the result map of $t is unchanged" "$(jq -cS --arg t "$t" '.states[$t].result' "$BASE_JSON")" "$(jq -cS --arg t "$t" '.states[$t].result' "$HJSON")"
                done
                # worktree_discipline_check differs by its one retargeted edge.
                retarget='.states.worktree_discipline_check | .transitions |= map(select(.when.impact != "intent-changing"))'
                eq "worktree_discipline_check differs only in its intent-changing edge" \
                    "$(jq -cS "$retarget" "$BASE_JSON")" "$(jq -cS "$retarget" "$HJSON")"
                C_HEAD=$("$REAL_KOTO" template compile "$HEAD_SKILLS/execute/koto-templates/execute-coordinated.md" 2> "$WORK/c.err" | tail -1)
                C_BASE=$("$REAL_KOTO" template compile "$BASE_SKILLS/execute/koto-templates/execute-coordinated.md" 2>> "$WORK/c.err" | tail -1)
                if [ -f "$C_HEAD" ] && [ -f "$C_BASE" ] && cmp -s "$C_HEAD" "$C_BASE"; then
                    pass "execute-coordinated.md compiles to the same JSON as at the merge-base"
                else
                    fail "execute-coordinated.md's compiled JSON differs from the merge-base's: $(tail -3 "$WORK/c.err")"
                fi
            fi
        fi

        holds "the intent-changing edge goes to decide_first, keeping failure_reason and assigning the origin" \
            '[.states.worktree_discipline_check.transitions[] | select(.when.impact == "intent-changing")]
             | length == 1 and .[0].target == "decide_first"
               and .[0].context_assignments.decide_origin == "worktree_discipline_check"
               and (.[0].context_assignments | has("decide_fresh") | not)
               and (.[0].context_assignments.failure_reason | startswith("worktree_discipline_check: upstream-drift detected (intent-changing): "))'
        holds "nothing else enters escalate_upstream_drift from worktree_discipline_check" \
            '[.states.worktree_discipline_check.transitions[] | select(.target == "escalate_upstream_drift")] | length == 0'
        holds "decide_first: raised goes to park_own on attempt_recorded 3 and waiting_steps 0" \
            '[.states.decide_first.transitions[] | select(.when.decide_outcome == "raised")]
             | length == 1 and .[0].target == "park_own"
               and .[0].when["gates.attempt_recorded.exit_code"] == 3 and .[0].when["gates.waiting_steps.exit_code"] == 0'
        holds "decide_first: decided resume and stop need attempt_recorded 0 and decide_from 20" \
            '[.states.decide_first.transitions[] | select(.when.decide_outcome == "decided")]
             | length == 2
               and (map({(.when.decided_next): .target}) | add) == {"resume": "worktree_discipline_check", "stop": "escalate_upstream_drift"}
               and all(.[]; .when["gates.attempt_recorded.exit_code"] == 0 and .when["gates.decide_from.exit_code"] == 20)'
        holds "decide_first: resume needs decide_laps 0, stop does not" \
            '[.states.decide_first.transitions[] | select(.when.decide_outcome == "decided")] | map({(.when.decided_next): .when["gates.decide_laps.exit_code"]}) | add
             == {"resume": 0, "stop": null}'
        holds "decide_first's four gates cannot be overridden" \
            '[.states.decide_first.gates[] | .overridable] | length == 4 and all(. == false)'
        holds "park_own goes on (through claim_check) once the question is recorded and the steps parked, and back to the check when the question closed first" \
            '(.states.park_own.transitions | map({(.target): .when}) | add) as $p
             | $p.claim_check == {"gates.question_recorded.exit_code": 0, "gates.own_parked.exists": true}
               and $p.worktree_discipline_check == {"gates.question_recorded.exit_code": 1}'
        holds "escalate_parked escalates whether or not the questions could be read" \
            '.states.escalate_parked.transitions == [{"target": "escalate"}] or (.states.escalate_parked.transitions | length == 1 and .[0].target == "escalate" and ((.[0].when // {}) == {}))'
        holds "park_own reads its question with the gate's --recorded, which never writes" \
            '.states.park_own.gates.question_recorded | .type == "command" and (.command | test("decide-first-gate.sh\" --recorded ")) and .overridable == false'
        holds "park_own records the question before it parks" \
            '.states.park_own.default_action.command | test("decide-first-gate.sh\" --record-question .*&& .*park.sh\" mark ")'
        holds "spawn_and_await: pr_finalization and escalate need parked_state 0" \
            '[.states.spawn_and_await.transitions[] | select(.target == "pr_finalization" or .target == "escalate")]
             | length >= 2 and all(.[]; .when["gates.parked_state.exit_code"] == 0)'
        holds "spawn_and_await: 1 with a failed child to escalate_parked, 3 to waiting_record" \
            '[.states.spawn_and_await.transitions[] | select(.when["gates.parked_state.exit_code"] != null) | {t: .target, c: .when["gates.parked_state.exit_code"]}]
             | (map(select(.t == "escalate_parked")) | .[0].c == 1) and (map(select(.t == "waiting_record")) | .[0].c == 3)'
        holds "spawn_and_await: a cited stop on 4 takes escalate_upstream_drift" \
            '[.states.spawn_and_await.transitions[] | select(.target == "escalate_upstream_drift")]
             | length == 1 and .[0].when.parked_next == "stop" and .[0].when["gates.parked_stop.exit_code"] == 0
               and .[0].when["gates.parked_state.exit_code"] == 4'
        holds "waiting_record: questions to done_waiting, none back to spawn_and_await through claim_check" \
            '(.states.waiting_record.transitions | map({(.target): .when}) | add) as $w
             | $w.done_waiting["gates.none_open.matches"] == false and $w.done_waiting["gates.questions_written.exists"] == true
               and $w.claim_check["gates.none_open.matches"] == true'
        holds "claim_check goes on to spawn_and_await on a decided read (0) and a failed one (2) alone" \
            '[.states.claim_check.transitions[] | select(.target == "spawn_and_await") | .when["gates.claims_read.exit_code"]] | sort == [0, 2]'
        holds "done_waiting is a failure terminal whose result is outcome waiting and the questions" \
            '.states.done_waiting.terminal == true and .states.done_waiting.failure == true
             and .states.done_waiting.result.question == "${context.waiting_questions}"
             and ([.states.waiting_record.transitions[] | select(.target == "done_waiting") | .context_assignments.outcome] == ["waiting"])'
        holds "no state but waiting_record enters done_waiting" \
            '[.states | to_entries[] | select(any(.value.transitions[]?; .target == "done_waiting")) | .key] == ["waiting_record"]'
    fi
else
    echo "SKIP: koto is not on PATH -- the template cases did not run"
fi

# --- the scripts, against the stand-in -----------------------------------------------

mkdir -p "$WORK/tree/skills/execute/scripts" "$WORK/tree/skills/plan/scripts" "$WORK/tree/skills/work-on/scripts" "$WORK/bin"
for f in park.sh park-lib.sh step-child.sh parked-state.sh retire-batch.sh; do cp "$SCRIPT_DIR/$f" "$WORK/tree/skills/execute/scripts/"; done
# The authority rule is /work-on's decide-first-gate.sh --answer, which reads
# koto's decision records this stand-in koto does not keep; its stand-in prints
# what the case wrote to authority/<identity>. The rule itself is walked with
# the real koto in skills/work-on/scripts/decide-first-gate_test.sh, and
# park.sh against it in park-walk_test.sh.
cat > "$WORK/tree/skills/work-on/scripts/decide-first-gate.sh" <<'GATE'
#!/usr/bin/env bash
[ "${1:-}" = --answer ] || { echo "gate stand-in: no answer for: $*" >&2; exit 70; }
printf '%s %s\n' "$2" "$3" >> "$KOTO_STUB_DIR/answer-calls"
f="$KOTO_STUB_DIR/authority/$(printf '%s' "$3" | sed 's|/|%2F|g')"
[ -f "$f" ] && cat "$f"
exit 0
GATE
printf '#!/usr/bin/env bash\ncat "%s"\n' "$FIX/tasks.json" > "$WORK/tree/skills/plan/scripts/plan-to-tasks.sh"
cp "$FIX/koto" "$WORK/bin/koto"
printf '#!/usr/bin/env bash\necho "shirabe stand-in: not called by these cases" >&2\nexit 70\n' > "$WORK/bin/shirabe"
chmod +x "$WORK/bin/koto" "$WORK/bin/shirabe" "$WORK/tree/skills/plan/scripts/plan-to-tasks.sh"
PATH="$WORK/bin:$PATH"
export KOTO_STUB_DIR="$WORK/k" KOTO_STUB_LOG="$WORK/koto.log"
PARK="$WORK/tree/skills/execute/scripts/park.sh"
STATE="$WORK/tree/skills/execute/scripts/parked-state.sh"
PLAN="$WORK/PLAN-park.md"
printf 'stand-in PLAN; plan-to-tasks.sh is the fixture\n' > "$PLAN"
RUN=execute-park
Q1=11111111-aaaa/000000000001
Q2=22222222-bbbb/000000000002
enc() { printf '%s' "$1" | sed 's|/|%2F|g'; }

reset() { rm -rf "$KOTO_STUB_DIR"; mkdir -p "$KOTO_STUB_DIR"/{ctx,children,status,history,content,list,attempts,authority}; : > "$KOTO_STUB_LOG"; }
key() { mkdir -p "$KOTO_STUB_DIR/ctx/$1"; printf '%s' "$3" > "$KOTO_STUB_DIR/ctx/$1/$(enc "$2")"; }
has_key() { [ -f "$KOTO_STUB_DIR/ctx/$1/$(enc "$2")" ]; }
getkey() { cat "$KOTO_STUB_DIR/ctx/$1/$(enc "$2")"; }
# question <id> open|answered|withdrawn [<answer session:id> [unauthorized]]
# An answered question's answer carries authority (the gate stand-in prints
# it) unless the case says unauthorized.
question() {
    local h
    rm -f "$KOTO_STUB_DIR/authority/$(enc "$1")"
    case "$2" in
        open) h='{"open":true,"raiser":{"name":"execute-park.step-2"},"question":{"state":"worktree_discipline_check:1"},"answer":null}' ;;
        answered)
            h=$(jq -cn --arg s "${3%%:*}" --arg i "${3##*:}" '{open:false,raiser:{name:"execute-park.step-2"},question:{state:"worktree_discipline_check:1"},answer:{session:$s,id:$i,outcome:"answered"}}')
            [ "${4:-}" = unauthorized ] || printf '%s\n' "$3" > "$KOTO_STUB_DIR/authority/$(enc "$1")"
            ;;
        withdrawn) h='{"open":false,"raiser":{"name":"execute-park.step-2"},"question":{"state":"worktree_discipline_check:1"},"answer":null}' ;;
    esac
    printf '%s\n' "$h" > "$KOTO_STUB_DIR/history/$(enc "$1").json"
}
# children <step>=<state>:<terminal>:<status>[:<question>] ...
children() {
    local c name st term rs q list="[]"
    for c in "$@"; do
        name="$RUN.${c%%=*}"
        IFS=: read -r st term rs q <<EOF
${c#*=}
EOF
        # koto's own list carries each child's step and outcome;
        # parked-state.sh reads both.
        list=$(printf '%s' "$list" | jq -c --arg n "$name" --arg s "${c%%=*}" --arg r "$rs" --argjson t "$term" \
            '. + [{name: $n, task_name: $s, outcome: (if $t | not then "running" elif $r == "failure" then "failure" elif $r == "success" then "success" else "skipped" end)}]')
        jq -cn --arg s "$st" --argjson t "$term" --arg r "$rs" --arg q "${q:-}" \
            '{current_state: $s, is_terminal: $t}
             + (if $r == "none" then {} else {result: ({status: $r} + (if $q == "" then {} else {payload: {outcome: "waiting", question: $q}} end))} end)' \
            > "$KOTO_STUB_DIR/status/$name.json"
    done
    printf '%s\n' "$list" > "$KOTO_STUB_DIR/children/$RUN.json"
}
cites() { # cites <session> <answer session:id>
    jq -cn --arg s "${2%%:*}" --arg i "${2##*:}" '{decisions: [{decision: {basis: [{session: $s, id: $i}]}}]}' \
        > "$KOTO_STUB_DIR/list/$1.json"
}
run_state() { OUT=$(bash "$STATE" "$RUN" "$PLAN" 2> "$WORK/err"); RC=$?; }

# 0: nothing ever parked, and the PLAN is never read.
reset
children step-1=done:true:success
run_state
eq "parked-state: nothing parked exits 0" 0 "$RC"
rm -f "$PLAN"
: > "$KOTO_STUB_LOG"
run_state
eq "parked-state: nothing parked exits 0 without reading the PLAN" 0 "$RC"
eq "parked-state: nothing parked makes two list reads and nothing else" "context list $RUN|workflows --children $RUN" "$(paste -sd'|' "$KOTO_STUB_LOG")"
: > "$KOTO_STUB_LOG"
children step-1=done_blocked:true:failure
run_state
eq "parked-state: a failed child with nothing parked still exits 0, after the full read" 0 "$RC"
grep -q "^status $RUN.step-1" "$KOTO_STUB_LOG" && pass "parked-state: a failed child sends the run on to the per-child read" \
    || fail "parked-state: a failed child was not read: $(cat "$KOTO_STUB_LOG")"
reset
mkdir -p "$KOTO_STUB_DIR/ctx/$RUN"
printf '{not json' > "$KOTO_STUB_DIR/children/$RUN.json"
run_state
eq "parked-state: a children list jq can't read is exit 2, never nothing parked" 2 "$RC"
printf 'stand-in PLAN\n' > "$PLAN"

# 3: step-1 parked on an open question, step-2 landed, step-3 waits on step-1.
reset
key "$RUN" parked/step-1 "$Q1"; key "$RUN" parked_ever yes
question "$Q1" open
children step-1=initial:false:none step-2=done:true:success
run_state
eq "parked-state: every step not landed is parked or waits on one: 3" 3 "$RC"
eq "parked-state: names the open question" "question=$Q1" "$OUT"

# 1: step-2 still running.
children step-1=initial:false:none step-2=implementation:false:none
run_state
eq "parked-state: a step still running: 1" 1 "$RC"

# 1: step-2 failed outright.
children step-1=initial:false:none step-2=done_blocked:true:failure
run_state
eq "parked-state: a child failed outright: 1" 1 "$RC"

# 4: the question closed, the key not cleared.
children step-1=initial:false:none step-2=done:true:success
question "$Q1" answered manager:000000000009
run_state
eq "parked-state: a closed question still parked holds at 4" 4 "$RC"

# 3: an unmarked child at done_waiting.
reset
question "$Q2" open
children step-1=done_waiting:true:failure:"$Q2" step-2=done:true:success
run_state
eq "parked-state: an unmarked child at done_waiting: 3" 3 "$RC"

# After a clear: 1 until every step has a child, then 0.
reset
key "$RUN" parked_ever yes
children step-1=done:true:success step-2=done:true:success
run_state
eq "parked-state: cleared, a step with no child yet: 1" 1 "$RC"
children step-1=done:true:success step-2=done:true:success step-3=done:true:success
run_state
eq "parked-state: cleared, every step has a child: 0" 0 "$RC"

# park.sh mark --own.
reset
key "$RUN" decide_question "$Q1"
printf '{"waiting":["step-1"]}\n' > "$KOTO_STUB_DIR/content/$(enc "$Q1").json"
bash "$PARK" mark "$RUN" --own --plan "$PLAN" > /dev/null; RC=$?
eq "park.sh mark --own exits 0" 0 "$RC"
if has_key "$RUN" parked/step-1 && ! has_key "$RUN" parked/step-2 && [ "$(getkey "$RUN" parked_ever)" = yes ]; then
    pass "park.sh mark --own parks only the step waiting names"
else
    fail "park.sh mark --own parks only the step waiting names"
fi
reset
key "$RUN" decide_question "$Q1"
printf '{"waiting":[]}\n' > "$KOTO_STUB_DIR/content/$(enc "$Q1").json"
bash "$PARK" mark "$RUN" --own --plan "$PLAN" > /dev/null
if has_key "$RUN" parked/step-1 && has_key "$RUN" parked/step-2 && has_key "$RUN" parked/step-3; then
    pass "park.sh mark --own with no waiting parks every step"
else
    fail "park.sh mark --own with no waiting parks every step"
fi
# refuse_content <id>: koto refuses the question's stored content as incomplete.
refuse_content() {
    rm -f "$KOTO_STUB_DIR/content/$(enc "$1").json"
    echo '{"code":"invalid_decision","command":"decisions content read","field":"identity","reason":"content_mismatch"}' > "$KOTO_STUB_DIR/content/$(enc "$1").refused"
}
reset
key "$RUN" decide_question "$Q1"
refuse_content "$Q1"
bash "$PARK" mark "$RUN" --own --plan "$PLAN" > /dev/null 2> "$WORK/own.err"; RC=$?
if [ "$RC" = 0 ] && has_key "$RUN" parked/step-1 && has_key "$RUN" parked/step-2 && has_key "$RUN" parked/step-3 \
    && grep -q "content of $Q1 is incomplete" "$WORK/own.err"; then
    pass "park.sh mark --own on a question with incomplete content parks every step and says why"
else
    fail "park.sh mark --own on a question with incomplete content: exit $RC: $(cat "$WORK/own.err")"
fi
reset
key "$RUN" decide_question "$Q1"
bash "$PARK" mark "$RUN" --own --plan "$PLAN" > /dev/null 2> "$WORK/own.err"; RC=$?
eq "park.sh mark --own when koto can't read the content otherwise: 2" 2 "$RC"
has_key "$RUN" parked/step-1 && fail "park.sh mark --own parked a step on an unread content" || pass "park.sh mark --own then parks nothing"
echo '{"code":"invalid_decision","command":"decisions content read","field":"identity","reason":"another_reason"}' > "$KOTO_STUB_DIR/content/$(enc "$Q1").refused"
bash "$PARK" mark "$RUN" --own --plan "$PLAN" > /dev/null 2> "$WORK/own.err"; RC=$?
eq "park.sh mark --own on the same refusal for another reason: 2" 2 "$RC"
has_key "$RUN" parked/step-1 && fail "park.sh mark --own parked a step on a refusal for another reason" || pass "park.sh mark --own parks nothing for that either"
# An empty answer for the content is a failed read, one of white space alone included.
for blank in '' ' \n'; do
    reset
    key "$RUN" decide_question "$Q1"
    printf "$blank" > "$KOTO_STUB_DIR/content/$(enc "$Q1").json"
    bash "$PARK" mark "$RUN" --own --plan "$PLAN" > /dev/null 2> "$WORK/own.err"; RC=$?
    eq "park.sh mark --own on the content answer '$blank': 2" 2 "$RC"
    if grep -q "koto gave an empty answer for the content of $Q1" "$WORK/own.err"; then
        pass "park.sh mark --own says the answer '$blank' was empty"
    else
        fail "park.sh mark --own on the content answer '$blank': $(cat "$WORK/own.err")"
    fi
    if has_key "$RUN" parked/step-1 || has_key "$RUN" parked_ever; then
        fail "park.sh mark --own parked a step on the content answer '$blank'"
    else
        pass "park.sh mark --own parks nothing on the content answer '$blank'"
    fi
done
reset
OUT=$(bash "$PARK" mark "$RUN" --own --plan "$PLAN" 2>> "$WORK/err"); RC=$?
eq "park.sh mark --own with no decide_question parks nothing and says none" "0 none" "$RC $OUT"
has_key "$RUN" parked_ever && fail "park.sh mark --own with no decide_question wrote parked_ever" || pass "park.sh mark --own with no decide_question writes nothing"

# park.sh mark --child.
reset
question "$Q2" open
children step-2=implementation:false:none
bash "$PARK" mark "$RUN" --child "$RUN.step-2" > /dev/null 2>> "$WORK/err"; RC=$?
eq "park.sh mark --child refuses a child not at done_waiting" 1 "$RC"
has_key "$RUN" parked/step-2 && fail "park.sh mark --child wrote a key it refused" || pass "park.sh mark --child writes nothing on a refusal"
children step-2=done_waiting:true:failure:"$Q2"
OUT=$(bash "$PARK" mark "$RUN" --child "$RUN.step-2"); RC=$?
eq "park.sh mark --child parks a waiting child and prints its question" "0 $Q2" "$RC $OUT"

# park.sh clear.
reset
key "$RUN" parked/step-2 "$Q2"
question "$Q2" open
children step-2=done_waiting:true:failure:"$Q2"
bash "$PARK" clear "$RUN" step-2 2>> "$WORK/err"; RC=$?
eq "park.sh clear refuses while the question is open" 1 "$RC"
question "$Q2" answered manager:000000000007 unauthorized
cites "$RUN.step-2" manager:000000000007
ERR=$(bash "$PARK" clear "$RUN" step-2 2>&1 >/dev/null); RC=$?
eq "park.sh clear refuses a cited answer without authority" 1 "$RC"
case "$ERR" in *"carries no authority"*) pass "park.sh clear says the answer carries no authority" ;; *) fail "park.sh clear's refusal: [$ERR]" ;; esac
eq "park.sh clear asks the gate's --answer for the run and the question" "$RUN $Q2" "$(tail -n 1 "$KOTO_STUB_DIR/answer-calls")"
OUT=$(bash "$PARK" list "$RUN"); RC=$?
eq "park.sh list names an answer without authority" "0 step-2 $Q2 unauthorized manager:000000000007" "$RC $OUT"
rm -f "$KOTO_STUB_DIR/list/$RUN.step-2.json"
# The run's own answer to its child's question: the gate never counts the
# run (its stand-in here prints nothing, as for any answer without authority).
question "$Q2" answered "$RUN:000000000008" unauthorized
cites "$RUN.step-2" "$RUN:000000000008"
bash "$PARK" clear "$RUN" step-2 2>> "$WORK/err"; RC=$?
eq "park.sh clear refuses the run's own answer to its child's question" 1 "$RC"
rm -f "$KOTO_STUB_DIR/list/$RUN.step-2.json"
question "$Q2" answered manager:000000000007
bash "$PARK" clear "$RUN" step-2 2>> "$WORK/err"; RC=$?
eq "park.sh clear refuses an answer nothing cites" 1 "$RC"
has_key "$RUN" parked/step-2 && pass "park.sh clear keeps the key on a refusal" || fail "park.sh clear keeps the key on a refusal"
cites "$RUN.step-2" manager:000000000007
bash "$PARK" clear "$RUN" step-2; RC=$?
eq "park.sh clear clears once the child cites the answer" 0 "$RC"
has_key "$RUN" parked/step-2 && fail "park.sh clear left the key" || pass "park.sh clear removed the key"
key "$RUN" parked/step-2 "$Q2"
question "$Q2" withdrawn
OUT=$(bash "$PARK" clear "$RUN" step-2); RC=$?
eq "park.sh clear clears a withdrawn question at once" "0 withdrawn" "$RC $OUT"

# park.sh questions, reason, cited.
reset
key "$RUN" parked/step-1 "$Q1"
question "$Q1" open
bash "$PARK" questions "$RUN"; RC=$?
eq "park.sh questions writes the open identities" "0 $Q1" "$RC $(getkey "$RUN" waiting_questions)"
question "$Q1" answered manager:000000000003
bash "$PARK" questions "$RUN"
eq "park.sh questions writes none when nothing is open" none "$(getkey "$RUN" waiting_questions)"
question "$Q1" open
key "$RUN" failure_reason "spawn_and_await: 1 failed"
bash "$PARK" reason "$RUN"; bash "$PARK" reason "$RUN"
eq "park.sh reason appends the open questions once" "spawn_and_await: 1 failed; open questions: $Q1" "$(getkey "$RUN" failure_reason)"
question "$Q1" answered manager:000000000003
bash "$PARK" cited "$RUN"; RC=$?
eq "park.sh cited: 1 before the run cites the answer" 1 "$RC"
cites "$RUN" manager:000000000003
bash "$PARK" cited "$RUN"; RC=$?
eq "park.sh cited: 0 once the run cites it" 0 "$RC"
question "$Q1" answered manager:000000000003 unauthorized
bash "$PARK" cited "$RUN"; RC=$?
eq "park.sh cited: 1 for a cited answer without authority" 1 "$RC"
question "$Q1" answered "$RUN:000000000004" unauthorized
cites "$RUN" "$RUN:000000000004"
bash "$PARK" cited "$RUN"; RC=$?
eq "park.sh cited: 1 for the run's own answer" 1 "$RC"

# park.sh check.
reset
key "$RUN" decide_arrival worktree_discipline_check:1
question "$Q1" open
jq -cn --arg s "$RUN" --arg q "$Q1" '{attempts: [{session: $s, status: "in-effect", state: "worktree_discipline_check:1", result: "undecided", questions: [$q]}]}' \
    > "$KOTO_STUB_DIR/attempts/$RUN.json"
printf '{"waiting":["step-9"]}\n' > "$KOTO_STUB_DIR/content/$(enc "$Q1").json"
OUT=$(bash "$PARK" check "$RUN" --plan "$PLAN"); RC=$?
eq "park.sh check refuses a step the PLAN does not hold" 1 "$RC"
case "$OUT" in *'"rule_id":"execute/park"'*step-9*) pass "park.sh check's finding names the step" ;; *) fail "park.sh check's finding: [$OUT]" ;; esac
printf '{"waiting":["step-3"]}\n' > "$KOTO_STUB_DIR/content/$(enc "$Q1").json"
bash "$PARK" check "$RUN" --plan "$PLAN" > /dev/null; RC=$?
eq "park.sh check passes a step the PLAN holds" 0 "$RC"
refuse_content "$Q1"
OUT=$(bash "$PARK" check "$RUN" --plan "$PLAN"); RC=$?
eq "park.sh check refuses a question with incomplete content" 1 "$RC"
case "$OUT" in *'"rule_id":"execute/park"'*"$Q1 is incomplete"*"raise it again"*) pass "park.sh check's finding says to withdraw it and raise it again" ;; *) fail "park.sh check's finding: [$OUT]" ;; esac
echo '{"code":"invalid_decision","command":"decisions content read","field":"identity","reason":"another_reason"}' > "$KOTO_STUB_DIR/content/$(enc "$Q1").refused"
OUT=$(bash "$PARK" check "$RUN" --plan "$PLAN" 2> "$WORK/check.err"); RC=$?
eq "park.sh check on the same refusal for another reason: 2, with no finding" "2|" "$RC|$OUT"
if grep -q "could not read the content of $Q1" "$WORK/check.err"; then
    pass "park.sh check says it could not read the content"
else
    fail "park.sh check on a refusal for another reason: $(cat "$WORK/check.err")"
fi
rm -f "$KOTO_STUB_DIR/content/$(enc "$Q1").refused"
for blank in '' ' \n'; do
    printf "$blank" > "$KOTO_STUB_DIR/content/$(enc "$Q1").json"
    OUT=$(bash "$PARK" check "$RUN" --plan "$PLAN" 2> "$WORK/check.err"); RC=$?
    eq "park.sh check on the content answer '$blank': 2, with no finding" "2|" "$RC|$OUT"
    if grep -q "could not read the content of $Q1" "$WORK/check.err"; then
        pass "park.sh check says it could not read the content answer '$blank'"
    else
        fail "park.sh check on the content answer '$blank': $(cat "$WORK/check.err")"
    fi
done

# An empty answer, or white space alone, for any JSON read is a failed read:
# 2, nothing on stdout and no key written.
empty_read() { # empty_read <stand-in file> <read> <park.sh args>...
    local file="$1" read="$2" blank
    shift 2
    for blank in '' ' \n'; do
        reset
        key "$RUN" decide_arrival worktree_discipline_check:1
        key "$RUN" failure_reason "spawn_and_await: 1 failed"
        key "$RUN" parked/step-1 "$Q1"
        question "$Q1" "${Q1_STATE:-open}" ${Q1_ANSWER:-}
        question "$Q2" open
        children step-1=initial:false:none step-2=done_waiting:true:failure:"$Q2"
        jq -cn --arg s "$RUN" --arg q "$Q1" '{attempts: [{session: $s, status: "in-effect", state: "worktree_discipline_check:1", result: "undecided", questions: [$q]}]}' \
            > "$KOTO_STUB_DIR/attempts/$RUN.json"
        printf '{"waiting":["step-3"]}\n' > "$KOTO_STUB_DIR/content/$(enc "$Q1").json"
        printf "$blank" > "$KOTO_STUB_DIR/$file"
        OUT=$(bash "$PARK" "$@" 2> "$WORK/empty.err"); RC=$?
        eq "park.sh $1 on the $read answer '$blank': 2, nothing on stdout, no key written" "2||" \
            "$RC|$OUT|$(grep '^context add ' "$KOTO_STUB_LOG")"
        if grep -q "koto gave an empty answer to: koto" "$WORK/empty.err"; then
            pass "park.sh $1 says the $read answer '$blank' was empty"
        else
            fail "park.sh $1 on the $read answer '$blank': $(cat "$WORK/empty.err")"
        fi
    done
}
H1="history/$(enc "$Q1").json" H2="history/$(enc "$Q2").json"
empty_read "$H1" history list "$RUN"
empty_read "$H1" history questions "$RUN"
empty_read "$H1" history reason "$RUN"
empty_read "$H1" history check "$RUN" --plan "$PLAN"
empty_read "$H2" history mark "$RUN" --child "$RUN.step-2"
empty_read keys context-list list "$RUN"
empty_read keys context-list questions "$RUN"
empty_read "children/$RUN.json" children questions "$RUN"
empty_read "children/$RUN.json" children mark "$RUN" --child "$RUN.step-2"
empty_read "status/$RUN.step-2.json" status questions "$RUN"
empty_read "status/$RUN.step-2.json" status mark "$RUN" --child "$RUN.step-2"
empty_read "attempts/$RUN.json" attempts check "$RUN" --plan "$PLAN"
Q1_STATE=answered Q1_ANSWER=manager:000000000003
empty_read "list/$RUN.json" decisions-list cited "$RUN"
empty_read "list/$RUN.json" decisions-list clear "$RUN" step-1
empty_read "children/$RUN.json" children clear "$RUN" step-1
Q1_STATE= Q1_ANSWER=

# A stored value may be empty, and an empty one is no failed read: it reads as
# the absent key does.
for blank in '' '\n'; do
    reset
    key "$RUN" decide_question ""
    printf "$blank" > "$KOTO_STUB_DIR/ctx/$RUN/decide_question"
    OUT=$(bash "$PARK" mark "$RUN" --own --plan "$PLAN" 2>> "$WORK/err"); RC=$?
    eq "park.sh mark --own on an empty stored decide_question ('$blank') parks nothing and says none" "0 none" "$RC $OUT"
done
reset
key "$RUN" parked/step-1 ""
bash "$PARK" clear "$RUN" step-1 > /dev/null 2> "$WORK/empty.err"; RC=$?
eq "park.sh clear on an empty stored parked/step-1: not parked, 1" "1 park.sh: step-1 is not parked" "$RC $(cat "$WORK/empty.err")"
bash "$PARK" questions "$RUN" > /dev/null 2>> "$WORK/err"; RC=$?
eq "park.sh questions on an empty stored parked/step-1 names no question" "0 none" "$RC $(getkey "$RUN" waiting_questions)"
bash "$PARK" cited "$RUN" > /dev/null 2>> "$WORK/err"; RC=$?
eq "park.sh cited on an empty stored parked/step-1: 1, as with nothing parked" 1 "$RC"
key "$RUN" failure_reason ""
bash "$PARK" reason "$RUN" > /dev/null 2>> "$WORK/err"; RC=$?
eq "park.sh reason on an empty stored failure_reason writes the questions after it" "0 ; open questions: none" "$RC $(getkey "$RUN" failure_reason)"

# retire-batch.sh retire, with one read before the snapshot answered by <text>.
# The batch has one open owner question, closed again by the time retire would
# withdraw it, so no case reaches shirabe.
SNAP="$WORK/retire.json"
RQ="$RUN/00000001"
retire_on() { # retire_on <stand-in file> <text>
    local id
    reset
    rm -f "$SNAP"
    id=$(printf '%s' "$RQ" | sed 's|/|%2F|g')
    mkdir -p "$KOTO_STUB_DIR/children" "$KOTO_STUB_DIR/content" "$KOTO_STUB_DIR/history"
    printf '{"questions":[{"identity":"%s","session":"%s","need":"decision"}]}\n' "$RQ" "$RUN" > "$KOTO_STUB_DIR/open"
    printf '{"ask":"Which store?","label":"store"}\n' > "$KOTO_STUB_DIR/content/$id.json"
    printf '{"open":false}\n' > "$KOTO_STUB_DIR/history/$id.json"
    printf '{"decision":{"evidence":[]}}\n' > "$KOTO_STUB_DIR/show"
    printf '[]\n' > "$KOTO_STUB_DIR/keys"
    printf '[]\n' > "$KOTO_STUB_DIR/children/$RUN.json"
    printf "$2" > "$KOTO_STUB_DIR/$1"
    OUT=$(bash "$WORK/tree/skills/execute/scripts/retire-batch.sh" retire "$RUN" "$SNAP" 2> "$WORK/retire.err"); RC=$?
}
retire_stops() { # retire_stops <stand-in file> <read> <message>
    local blank
    for blank in '' ' \n'; do
        retire_on "$1" "$blank"
        eq "retire-batch.sh retire on the $2 answer '$blank': 2, nothing on stdout" "2|" "$RC|$OUT"
        if grep -qF "$3" "$WORK/retire.err" && grep -qF "koto gave an empty answer to: koto" "$WORK/retire.err"; then
            pass "retire-batch.sh retire says the $2 answer '$blank' was empty"
        else
            fail "retire-batch.sh retire on the $2 answer '$blank': $(cat "$WORK/retire.err")"
        fi
        if [ -e "$SNAP" ] || grep -qE '^(session pin|cancel) ' "$KOTO_STUB_LOG"; then
            fail "retire-batch.sh retire wrote, pinned or cancelled on the $2 answer '$blank': $(cat "$KOTO_STUB_LOG")"
        else
            pass "retire-batch.sh retire writes no snapshot, pins and cancels nothing on the $2 answer '$blank'"
        fi
    done
}
retire_stops open open-questions "could not list the owner's open questions"
retire_stops keys context-list "could not read $RUN's parked steps"
retire_stops "children/$RUN.json" children "could not list the children of $RUN"
retire_stops show decisions-show "could not read the record of $RQ"
retire_on keys '[]\n'
eq "retire-batch.sh retire with every read answered retires the batch" "0|retired=$RUN" "$RC|$OUT"
eq "retire-batch.sh retire with every read answered keeps the question in the snapshot" "$RQ" "$(jq -r '.questions[].identity' "$SNAP")"
retire_on open '{"questions":[]}\n'
eq "retire-batch.sh retire on a list with no questions retires the batch" "0|retired=$RUN" "$RC|$OUT"
eq "retire-batch.sh retire on a list with no questions writes a snapshot with none" "$RUN 0" "$(jq -r '"\(.batch) \(.questions | length)"' "$SNAP")"
eq "retire-batch.sh retire on a list with no questions pins, then cancels" "session cancel" "$(grep -E '^(session pin|cancel) ' "$KOTO_STUB_LOG" | cut -d' ' -f1 | tr '\n' ' ' | sed 's/ $//')"

# An empty answer for a question's history, read once the snapshot is there,
# stops retire with the batch live and the snapshot kept; the next run, with a
# readable answer, withdraws the question and finishes. shirabe here answers
# the withdrawal alone, into the same log.
cp "$WORK/bin/shirabe" "$WORK/shirabe.kept"
printf '#!/usr/bin/env bash\n[ "${1:-} ${2:-}" = "question withdraw" ] || exit 70\nprintf "shirabe %%s\\n" "$*" >> "$KOTO_STUB_LOG"\n' > "$WORK/bin/shirabe"
RQ_HISTORY="history/$(printf '%s' "$RQ" | sed 's|/|%2F|g').json"
writes() { grep -oE '^(shirabe question withdraw|session pin|cancel) ' "$KOTO_STUB_LOG" | tr -d '\n'; }
for blank in '' ' \n'; do
    retire_on "$RQ_HISTORY" "$blank"
    eq "retire-batch.sh retire on the history answer '$blank': 2, nothing on stdout" "2|" "$RC|$OUT"
    if grep -qF "could not read the question $RQ" "$WORK/retire.err" \
        && grep -qF "koto gave an empty answer to: koto decisions history" "$WORK/retire.err"; then
        pass "retire-batch.sh retire says the history answer '$blank' was empty"
    else
        fail "retire-batch.sh retire on the history answer '$blank': $(cat "$WORK/retire.err")"
    fi
    eq "retire-batch.sh retire withdraws, pins and cancels nothing on the history answer '$blank'" "" "$(writes)"
    eq "retire-batch.sh retire keeps the snapshot on the history answer '$blank'" "$RQ" "$(jq -r '.questions[].identity' "$SNAP")"
    printf '{"open":true}\n' > "$KOTO_STUB_DIR/$RQ_HISTORY"
    OUT=$(bash "$WORK/tree/skills/execute/scripts/retire-batch.sh" retire "$RUN" "$SNAP" 2> "$WORK/retire.err"); RC=$?
    eq "retire-batch.sh retire run again after the history answer '$blank' retires the batch" "0|retired=$RUN" "$RC|$OUT"
    eq "retire-batch.sh retire run again after the history answer '$blank' withdraws, pins, then cancels" \
        "shirabe question withdraw session pin cancel " "$(writes)"
done
mv "$WORK/shirabe.kept" "$WORK/bin/shirabe"

# decide-first-gate.sh derives /execute's arrivals, --from's 20 and the laps
# from koto's transition writes of decide_origin, which this stand-in koto
# does not keep: skills/work-on/scripts/decide-first-gate_test.sh walks them
# with the real koto, worktree_discipline_check included.

echo
echo "park_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
