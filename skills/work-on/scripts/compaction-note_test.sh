#!/usr/bin/env bash
# compaction-note_test.sh -- SKILL.md tells the agent when to write the
# compaction note
# Part of the work-on skill
#
# A session compacted in place comes back through two hooks that read the
# run's `compaction/note.md`, and nothing writes that note but the agent
# running `handoff-brief.sh note`. This harness pins the Execution Loop's
# paragraph that says when: on landing at `analysis`, after the ticks that
# leave `analysis` and `implementation`, on landing at `verification`,
# `ci_monitor` and `deferral_approval`, and before the first tick on a run the
# agent takes back after parking it, and not on every tick. It checks that
# each named state is still one of the template's, so a rename fails here;
# that the paragraph names no other template state, so a checkpoint isn't
# added without this list changing; that the command writes under the run
# being driven (`--koto-session <WF>`); and that a refused or failed note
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
TEMPLATE="$SKILL_DIR/koto-templates/work-on.md"
SKILL_MD="$SKILL_DIR/SKILL.md"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

[ -f "$TEMPLATE" ] || { echo "FAIL: template not found at $TEMPLATE" >&2; exit 1; }
[ -f "$SKILL_MD" ] || { echo "FAIL: SKILL.md not found at $SKILL_MD" >&2; exit 1; }

CHECKPOINTS="analysis implementation verification ci_monitor deferral_approval"

# The paragraph: from its bold lead to the line naming this harness.
PARA=$(awk '
    /^\*\*Compaction note:/ { on = 1 }
    on { print }
    on && /compaction-note_test\.sh` pins this paragraph\./ { exit }
' "$SKILL_MD")

# The Execution Loop section, up to the next level-3 heading.
LOOP=$(awk '
    /^### Execution Loop$/ { on = 1; next }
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

if [ -n "$PARA" ] && grep -q '^\*\*Compaction note:' <<< "$LOOP"; then
    pass "the step sits in the Execution Loop"
else
    fail "the step sits in the Execution Loop"
fi

if grep -qF 'handoff-brief.sh" note --koto-session <WF>' <<< "$PARA"; then
    pass "the note is written under the run being driven (--koto-session <WF>)"
else
    fail "the note is written under the run being driven (--koto-session <WF>)"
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
        pass "\`$s\` is a state of work-on.md"
    else
        fail "\`$s\` is a state of work-on.md"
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

# Each checkpoint as the paragraph words it: the state alone could be named
# for the wrong moment (landing where leaving was meant).
for phrase in \
    'on landing at `analysis`' \
    'after the tick that leaves `analysis`' \
    'after the tick that leaves `implementation`' \
    'on landing at `verification`, `ci_monitor` or `deferral_approval`'; do
    if grep -qF "$phrase" <<< "$FLAT"; then
        pass "the step says: $phrase"
    else
        fail "the step says: $phrase"
    fi
done

# The landing at analysis comes before anything is committed, so the
# paragraph says what that note holds.
if grep -qF 'context and baseline are stored' <<< "$FLAT" \
    && grep -qF 'nothing is committed yet' <<< "$FLAT"; then
    pass "the note on landing at analysis says what it holds"
else
    fail "the note on landing at analysis says what it holds"
fi

# Taking a parked run back: the write comes before the first tick on it, so
# the ledger entry stops naming the other run.
if grep -qF 'take back a run you parked' <<< "$FLAT" \
    && grep -qF 'before your first `koto next <WF> --no-cleanup` on it' <<< "$FLAT"; then
    pass "taking a parked run back writes its note before the first tick on it"
else
    fail "taking a parked run back writes its note before the first tick on it"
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
