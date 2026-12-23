#!/usr/bin/env bash
# thin-skill_test.sh -- /pending's SKILL.md points at the question procedure
# and restates none of its rules.
#
# Cases:
#   each phrase in testdata/procedure-phrases.txt appears in
#     references/question-procedure.md (so the list tracks the reference)
#   none of them appears in SKILL.md (the skill points, it does not restate)
#   SKILL.md points at references/question-procedure.md
#   SKILL.md names each command the pass runs: shirabe question pending,
#     settle, attempt, pass-up, render, answer, seen and provisional
#   SKILL.md never says "escalat"
#   SKILL.md says the question tool blocks the session and the pass is
#     bounded, and never says to render until nothing is left
#   the frontmatter has a name, a description with a "Do NOT use" clause, an
#     argument-hint, allowed-tools and the preflight line, and does not turn
#     off model invocation
#
# Usage: bash skills/pending/scripts/thin-skill_test.sh
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$SCRIPT_DIR/../../.." && pwd)
SKILL="$REPO/skills/pending/SKILL.md"
REF="$REPO/references/question-procedure.md"
PHRASES="$SCRIPT_DIR/testdata/procedure-phrases.txt"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
finish() {
    echo
    echo "thin-skill_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
}

for f in "$SKILL" "$REF" "$PHRASES"; do
    [ -f "$f" ] || { fail "missing $f"; finish; }
done

# One line, spaces folded, so a phrase broken across lines still matches.
flat() { tr '\n' ' ' < "$1" | tr -s ' '; }
lower() { tr '[:upper:]' '[:lower:]'; }
REF_FLAT=$(flat "$REF")
SKILL_LOWER=$(flat "$SKILL" | lower)

n=0
while IFS= read -r phrase || [ -n "$phrase" ]; do
    case "$phrase" in ''|'#'*) continue ;; esac
    n=$((n + 1))
    case "$REF_FLAT" in
        *"$phrase"*) pass "the reference holds: $phrase" ;;
        *) fail "the reference no longer holds \"$phrase\": update testdata/procedure-phrases.txt" ;;
    esac
    lp=$(printf '%s' "$phrase" | lower)
    case "$SKILL_LOWER" in
        *"$lp"*) fail "SKILL.md restates \"$phrase\" instead of pointing at the reference" ;;
        *) pass "SKILL.md does not restate: $phrase" ;;
    esac
done < "$PHRASES"
[ "$n" -ge 7 ] && pass "the phrase list holds $n rules" || fail "the phrase list holds $n rules, fewer than 7"

if grep -qF 'references/question-procedure.md' "$SKILL"; then
    pass "SKILL.md points at references/question-procedure.md"
else
    fail "SKILL.md does not point at references/question-procedure.md"
fi

for sub in pending settle attempt pass-up render answer seen provisional; do
    if grep -qE "shirabe question $sub( |\$|\`)" "$SKILL"; then
        pass "SKILL.md names shirabe question $sub"
    else
        fail "SKILL.md does not name shirabe question $sub"
    fi
done

c=$(grep -ci 'escalat' "$SKILL")
[ "$c" = 0 ] && pass "SKILL.md never says escalat" || fail "SKILL.md says escalat $c time(s)"

# The pass is bounded: SKILL.md says the question tool blocks the session,
# that a coordinator never runs the pass as a standing wait, and that what is
# left stays on the record; it never sends the agent back to render until
# nothing is left.
SKILL_FLAT=$(flat "$SKILL")
for phrase in "The question tool blocks this session" "one bounded pass" \
    "never as a standing wait" "stay open on the record"; do
    case "$SKILL_FLAT" in
        *"$phrase"*) pass "SKILL.md says: $phrase" ;;
        *) fail "SKILL.md no longer says \"$phrase\"" ;;
    esac
done
for phrase in "stop when it prints no prompt" "until no prompt is left" "until nothing is left"; do
    case "$SKILL_FLAT" in
        *"$phrase"*) fail "SKILL.md sends the agent round until the queue is empty: \"$phrase\"" ;;
        *) pass "SKILL.md has no unbounded loop: $phrase" ;;
    esac
done

# The frontmatter: the block between the first two --- lines, in a file of
# its own so each check reads it whole.
T=$(mktemp -d "${TMPDIR:-/tmp}/thin-skill-test.XXXXXX") || { fail "mktemp failed"; finish; }
cleanup() { rm -rf "$T"; }
trap cleanup EXIT
FM="$T/frontmatter"
awk 'NR==1 && $0=="---" {on=1; next} on && $0=="---" {exit} on {print}' "$SKILL" > "$FM"
for key in name description argument-hint allowed-tools; do
    if grep -q "^$key:" "$FM"; then
        pass "the frontmatter has $key"
    else
        fail "the frontmatter has no $key"
    fi
done
grep -q '^name: pending$' "$FM" && pass "the skill is named pending" || fail "the frontmatter name is not pending"
grep -q 'Do NOT use' "$FM" && pass "the description says when not to use it" || fail "the description has no Do NOT use clause"
if grep -q '^disable-model-invocation: *true' "$FM"; then
    fail "model invocation is turned off; an agent must be able to run /pending"
else
    pass "an agent can invoke the skill"
fi
if grep -qF '!`${CLAUDE_PLUGIN_ROOT}/scripts/skill-preflight.sh pending 2>&1 || true`' "$SKILL"; then
    pass "SKILL.md carries the preflight line"
else
    fail "SKILL.md has no preflight line for pending"
fi

finish
