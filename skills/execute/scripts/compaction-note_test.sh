#!/usr/bin/env bash
# compaction-note_test.sh -- SKILL.md tells the agent when to write the
# orchestrator run's compaction note
# Part of the execute skill
#
# A session compacted in place comes back through two hooks that read the
# note named by the session's ledger entry, and nothing writes the note for
# `execute-<plan-slug>` but the agent running `handoff-brief.sh note`. A
# `/work-on` child writes its own note too, and that call points the same
# session's entry at the child's run. This harness pins Step 3's paragraph
# that says when the owning session writes its own: on landing at each state
# where the run waits (on step agents, on CI, on a person) or stops, and as
# its first action when a step agent returns, before it reads the child's
# result or ticks, so the entry names the orchestrator run again. It checks
# that each named state is still one of the template's, so a rename fails
# here; that the paragraph names no other template state; that the command
# writes under `execute-<plan-slug>`; and that a refused or failed note
# doesn't stop the run.
#
# Usage: compaction-note_test.sh
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed
#
# Needs no engine. bash 3.2 floor: no associative arrays, no namerefs, no
# mapfile.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
TEMPLATE="$SKILL_DIR/koto-templates/execute.md"
SKILL_MD="$SKILL_DIR/SKILL.md"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

[ -f "$TEMPLATE" ] || { echo "FAIL: template not found at $TEMPLATE" >&2; exit 1; }
[ -f "$SKILL_MD" ] || { echo "FAIL: SKILL.md not found at $SKILL_MD" >&2; exit 1; }

# The states the run waits or stops at, as issue #2461 lists them.
CHECKPOINTS="spawn_and_await ci_monitor park_own escalate_parked waiting_record escalate escalate_upstream_drift escalate_dirty_merge_state paused_for_review ready_awaiting_merge"

# The paragraph: from its bold lead to the line naming this harness.
PARA=$(awk '
    /^\*\*Compaction note:/ { on = 1 }
    on { print }
    on && /compaction-note_test\.sh` pins this paragraph\./ { exit }
' "$SKILL_MD")

# Step 3 of the single-pr path, up to the next level-3 heading.
STEP3=$(awk '
    /^### Step 3 / { on = 1; next }
    on && /^### / { exit }
    on { print }
' "$SKILL_MD")

# The paragraph on one line, so a phrase wrapped across lines still matches.
# Every check below reads a here-string, not a pipe: under pipefail an early
# `grep -q` exit can fail the writer and turn a match into a miss.
FLAT=$(tr '\n' ' ' <<< "$PARA")

if [ "$(grep -c '^\*\*Compaction note:' "$SKILL_MD")" -eq 1 ]; then
    pass "SKILL.md states the compaction-note step once"
else
    fail "SKILL.md states the compaction-note step once"
fi

if [ -n "$PARA" ] && grep -q '^\*\*Compaction note:' <<< "$STEP3"; then
    pass "the step sits in Step 3, the orchestrator loop"
else
    fail "the step sits in Step 3, the orchestrator loop"
fi

if grep -qF 'handoff-brief.sh" note --koto-session execute-<plan-slug>' <<< "$PARA"; then
    pass "the note is written under the orchestrator run (--koto-session execute-<plan-slug>)"
else
    fail "the note is written under the orchestrator run (--koto-session execute-<plan-slug>)"
fi

if grep -qF -- '--skill "shirabe:execute ' <<< "$PARA"; then
    pass "the note names /execute as the skill to reload"
else
    fail "the note names /execute as the skill to reload"
fi

if grep -qF 'not on every tick' <<< "$FLAT"; then
    pass "the step says it is not run on every tick"
else
    fail "the step says it is not run on every tick"
fi

for s in $CHECKPOINTS; do
    if grep -qF "\`$s\`" <<< "$PARA"; then
        pass "the step names \`$s\`"
    else
        fail "the step names \`$s\`"
    fi
    if grep -qx "  $s:" "$TEMPLATE"; then
        pass "\`$s\` is a state of execute.md"
    else
        fail "\`$s\` is a state of execute.md"
    fi
done

# Every backticked word in the paragraph that is a template state must be a
# checkpoint: a new checkpoint changes CHECKPOINTS above too.
EXTRA=""
for w in $(printf '%s\n' "$PARA" | grep -oE '`[a-z_]+`' | tr -d '`' | sort -u); do
    grep -qx "  $w:" "$TEMPLATE" || continue
    case " $CHECKPOINTS " in
        *" $w "*) ;;
        *) EXTRA="$EXTRA $w" ;;
    esac
done
if [ -z "$EXTRA" ]; then
    pass "the step names no template state beyond the checkpoints"
else
    fail "the step names template states beyond the checkpoints:$EXTRA"
fi

# Each checkpoint is a landing: a pass-through state counts only when the
# tick stops there.
if grep -qF 'on landing at `spawn_and_await`' <<< "$FLAT"; then
    pass "the checkpoints are landings"
else
    fail "the checkpoints are landings"
fi

# A child's note moves the session's entry; the owner's own note, written
# first on return, moves it back before anything else happens.
if grep -qF 'points this session'"'"'s ledger entry at the child'"'"'s run' <<< "$FLAT"; then
    pass "the step says a child's note moves the session's ledger entry"
else
    fail "the step says a child's note moves the session's ledger entry"
fi

if grep -qF 'When a step agent returns, your first action is this run'"'"'s note' <<< "$FLAT" \
    && grep -qF 'before you read the child'"'"'s result or run `koto next`' <<< "$FLAT"; then
    pass "on a step agent's return the owner's note comes first, before the result is read or a tick"
else
    fail "on a step agent's return the owner's note comes first, before the result is read or a tick"
fi

if grep -qF 'Under `/deliver`, pass its `--skill` line first' <<< "$FLAT"; then
    pass "under /deliver the outer skill's line comes first"
else
    fail "under /deliver the outer skill's line comes first"
fi

if grep -qF 'secret scan' <<< "$FLAT" \
    && grep -qF 'once more' <<< "$FLAT" \
    && grep -qF 'carry on without a note' <<< "$FLAT"; then
    pass "a refused note is rewritten once, then the run carries on without one"
else
    fail "a refused note is rewritten once, then the run carries on without one"
fi

echo
echo "compaction-note_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
