#!/usr/bin/env bash
# compaction-note_test.sh -- SKILL.md tells the agent when to write the
# deliver run's compaction note
# Part of the deliver skill
#
# A session compacted in place comes back through two hooks that read the
# note named by the session's ledger entry, and nothing writes the note for
# `deliver-<topic>` but the agent running `handoff-brief.sh note`. The
# `/execute` run it starts writes its own note, and so does each `/work-on`
# child under it, and each of those calls points the same session's entry at
# its own run. This harness pins the Tick step's paragraph that says when
# `/deliver` writes its own: on landing at `scope_run`, `execute_run` and
# `confirm`, and as its first action when a nested skill or the scope agent
# returns, before it reads the result or ticks, so the entry names the
# deliver run again. It checks that each named state is still one of the
# template's, so a rename fails here; that the paragraph names no other
# template state; that the command writes under `deliver-<topic>`; and that a
# refused or failed note doesn't stop the run.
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
TEMPLATE="$SKILL_DIR/koto-templates/deliver.md"
SKILL_MD="$SKILL_DIR/SKILL.md"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

[ -f "$TEMPLATE" ] || { echo "FAIL: template not found at $TEMPLATE" >&2; exit 1; }
[ -f "$SKILL_MD" ] || { echo "FAIL: SKILL.md not found at $SKILL_MD" >&2; exit 1; }

# The states the run waits at, as issue #2461 lists them.
CHECKPOINTS="scope_run execute_run confirm"

# The paragraph sits inside the numbered Tick step, so it is indented.
PARA=$(awk '
    /^ *\*\*Compaction note:/ { on = 1 }
    on { print }
    on && /compaction-note_test\.sh` pins this paragraph\./ { exit }
' "$SKILL_MD")

# The Tick step, up to the Report step.
TICK=$(awk '
    /^3\. \*\*Tick\.\*\*/ { on = 1; next }
    on && /^4\. \*\*Report\.\*\*/ { exit }
    on { print }
' "$SKILL_MD")

# The paragraph on one line with its indentation collapsed, so a phrase
# wrapped across lines still matches. Every check below reads a here-string,
# not a pipe: under pipefail an early `grep -q` exit can fail the writer and
# turn a match into a miss.
FLAT=$(tr '\n' ' ' <<< "$PARA" | tr -s ' ')

if [ "$(grep -c '^ *\*\*Compaction note:' "$SKILL_MD")" -eq 1 ]; then
    pass "SKILL.md states the compaction-note step once"
else
    fail "SKILL.md states the compaction-note step once"
fi

if [ -n "$PARA" ] && grep -q '^ *\*\*Compaction note:' <<< "$TICK"; then
    pass "the step sits in the Tick step"
else
    fail "the step sits in the Tick step"
fi

if grep -qF 'handoff-brief.sh" note --koto-session deliver-<topic>' <<< "$PARA"; then
    pass "the note is written under the deliver run (--koto-session deliver-<topic>)"
else
    fail "the note is written under the deliver run (--koto-session deliver-<topic>)"
fi

if grep -qF -- '--skill "shirabe:deliver ' <<< "$PARA"; then
    pass "the note names /deliver as the skill to reload"
else
    fail "the note names /deliver as the skill to reload"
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
        pass "\`$s\` is a state of deliver.md"
    else
        fail "\`$s\` is a state of deliver.md"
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

if grep -qF 'on landing at `scope_run`, `execute_run` or `confirm`' <<< "$FLAT"; then
    pass "the checkpoints are landings"
else
    fail "the checkpoints are landings"
fi

# A nested run's note moves the session's entry; the deliver run's own note,
# written first on return, moves it back before anything else happens.
if grep -qF 'points this session'"'"'s ledger entry at that run' <<< "$FLAT"; then
    pass "the step says a nested run's note moves the session's ledger entry"
else
    fail "the step says a nested run's note moves the session's ledger entry"
fi

if grep -qF 'returns, your first action is this run'"'"'s note' <<< "$FLAT" \
    && grep -qF 'before you read what it left or run `koto next`' <<< "$FLAT"; then
    pass "on a nested skill's return the deliver note comes first, before the result is read or a tick"
else
    fail "on a nested skill's return the deliver note comes first, before the result is read or a tick"
fi

# /execute under /deliver passes this skill's line first; this paragraph
# says the same so the two stay paired.
if grep -qF '`/execute` passes this `--skill` line first' <<< "$FLAT"; then
    pass "the nested /execute passes the deliver --skill line first"
else
    fail "the nested /execute passes the deliver --skill line first"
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
