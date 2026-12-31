#!/usr/bin/env bash
# thin-skill_test.sh -- /pending's SKILL.md holds the usual pass and stays
# short, references/pending-rest.md holds every other case, and neither
# restates a rule of the question procedure.
#
# Cases ("the skill" is SKILL.md and pending-rest.md together):
#   SKILL.md is at most MAX_LINES lines, and names each part of pending-rest.md
#     it sends the agent to
#   each phrase in testdata/procedure-phrases.txt appears in
#     references/question-procedure.md (so the list tracks the reference)
#   none of them appears in the skill (it points, it does not restate)
#   both files point at references/question-procedure.md
#   the skill names each command the pass runs: shirabe question first,
#     pending, settle, attempt, pass-up, render, answer, seen and provisional
#   the skill never says "escalat"
#   the skill says that one prompt for needs opens, with four needs at most in
#     it, and never says to render until nothing is left
#   the skill says the reply starts with what is stopped and that who asked is
#     not the stopped lane; pending-rest.md sends to SKILL.md for when "nothing
#     needs a decision" may be said
#   SKILL.md itself says what a pass that reads nothing else needs: that the
#     question tool blocks the session and the pass is bounded, when nothing
#     needs a decision, that every pass starts the listing, which file it goes
#     to and is read from, that a listing not back yet keeps the pass open, that what was
#     answered in this pass is answered whatever the listing shows, which
#     `unread` is said aloud, that a prompt isn't opened with no person there,
#     and that each message names what is stopped first
#   SKILL.md itself leads to the rule for a step found done, an earlier answer
#     still owed, an answer that wasn't read, an answer to a review question,
#     and a prompt that failed or was answered in the chat; its table has each
#     of its rows. The phrases are looked for, not what an agent does with them
#   each command block that is a plain `shirabe question answer <identity>`
#     has the rule for an item without a reply just above it
#   the frontmatter has a name, a description with a "Do NOT use" clause, an
#     argument-hint, allowed-tools and the two load lines, and does not turn
#     off model invocation
#   pending-first.sh prints the quick read as it stands, says in one sentence
#     that a shirabe without it runs the full listing, and always exits 0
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
REST="$REPO/references/pending-rest.md"
# The agent reads SKILL.md before the person sees anything.
MAX_LINES=135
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

for f in "$SKILL" "$REST" "$REF" "$PHRASES"; do
    [ -f "$f" ] || { fail "missing $f"; finish; }
done

T=$(mktemp -d "${TMPDIR:-/tmp}/thin-skill-test.XXXXXX") || { fail "mktemp failed"; finish; }
cleanup() { rm -rf "$T"; }
trap cleanup EXIT

lines=$(($(wc -l < "$SKILL")))
if [ "$lines" -le "$MAX_LINES" ]; then
    pass "SKILL.md is $lines lines, at most $MAX_LINES"
else
    fail "SKILL.md is $lines lines, more than $MAX_LINES: move a case that isn't the usual pass to references/pending-rest.md"
fi
if grep -qF 'references/pending-rest.md' "$SKILL"; then
    pass "SKILL.md points at references/pending-rest.md"
else
    fail "SKILL.md does not point at references/pending-rest.md"
fi
for part in '## 1. ' '## 2. ' '## 3. ' '## 4. ' '## 5. ' '### Recording a reply' '- **Scope.**' \
    '## The first line' '### The needs'; do
    if grep -qF -- "$part" "$REST"; then
        pass "pending-rest.md has the part: $part"
    else
        fail "pending-rest.md has no part \"$part\", which SKILL.md sends the agent to"
    fi
done

# One line, spaces folded, so a phrase broken across lines still matches.
flat() { cat "$@" | tr '\n' ' ' | tr -s ' '; }
lower() { tr '[:upper:]' '[:lower:]'; }
REF_FLAT=$(flat "$REF")
SKILL_LOWER=$(flat "$SKILL" "$REST" | lower)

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
        *"$lp"*) fail "the skill restates \"$phrase\" instead of pointing at the reference" ;;
        *) pass "the skill does not restate: $phrase" ;;
    esac
done < "$PHRASES"
[ "$n" -ge 7 ] && pass "the phrase list holds $n rules" || fail "the phrase list holds $n rules, fewer than 7"

for f in "$SKILL" "$REST"; do
    if grep -qF 'references/question-procedure.md' "$f"; then
        pass "${f##*/} points at references/question-procedure.md"
    else
        fail "${f##*/} does not point at references/question-procedure.md"
    fi
done

for sub in first pending settle attempt pass-up render answer seen provisional; do
    if cat "$SKILL" "$REST" | grep -E "shirabe question $sub( |\$|\`)" >/dev/null; then
        pass "the skill names shirabe question $sub"
    else
        fail "the skill does not name shirabe question $sub"
    fi
done

c=$(cat "$SKILL" "$REST" | grep -ci 'escalat')
[ "$c" = 0 ] && pass "the skill never says escalat" || fail "the skill says escalat $c time(s)"

# The usual pass reads SKILL.md alone, so these stand there.
ALONE=$(flat "$SKILL")
for phrase in 'only when `listing` is `complete`, that `say` is empty and no question or step is open for them' \
    "say that it's still being read, and don't close the pass" \
    "giving it the quick read's \`listing_file\`, if any: \`shirabe question pending --listing-file '<path>'\`" \
    "ask what it left out, with the same path, or the file the command's output went to when nothing is at that path" \
    "**No person is there:**" "Open no prompt." \
    'Whatever `answer` recorded in this pass is answered, even when the listing still shows it as open' \
    "One whose answer wasn't recorded is as the listing shows it." \
    "each part in the listing's \`unread\`" "What waits there is unknown, not none." \
    "The quick read's \`unread\` is for you. Never read it out" \
    "The \`unread\` this command prints isn't read out either." \
    "Do all of this in the turn that loads the skill, with no other reading first" \
    "**do these three in one reply**, the listing's command before the question tool, not waiting for its output: 1. Write the message" \
    "Write the message, in this order: what is stopped, the sentences in \`say\`" \
    "names work, not when it says that nothing is named" \
    "Give the prompt's \`questions\` to the question tool, every field unchanged" \
    "in this order, leaving out what has nothing: 1. What is stopped" \
    "each identity in \`missing_here\` too" \
    "Every pass starts the listing, also one that opens no prompt here: wherever this section says to wait for it, do step 2 first, with the path of the quick read you use." \
    "The question tool blocks this session, so this is one bounded pass, never a wait for more." \
    "If the first prompt was opened and held steps, no second prompt for steps opens"; do
    case "$ALONE" in
        *"$phrase"*) pass "SKILL.md itself says: $phrase" ;;
        *) fail "SKILL.md itself no longer says \"$phrase\"" ;;
    esac
done

# Five cases come up in the usual pass and have their rules in pending-rest.md.
# Each needs the words in SKILL.md that act on it or send the agent there: a
# rule nothing leads to is never read.
while IFS='|' read -r what phrase; do
    case "$ALONE" in
        *"$phrase"*) pass "SKILL.md leads on for $what" ;;
        *) fail "SKILL.md doesn't lead on for $what: it no longer says \"$phrase\"" ;;
    esac
done <<'LEADS'
a step found done|Each step under `met`: its last check found it done, and you check it again.
a step found done, before the pass may close|and each step under `met` was checked again
a step found done, when it's checked|`met` isn't empty | step 4, **The needs**, on `met` |
an earlier answer still owed, in every prompt|Before you open any prompt, a new quick read's too, look whether this session still owes a `retry_command` for a question in it. Run each one owed first
an earlier answer just recorded, which the loaded prompt still asks for|Once it's recorded, run `shirabe question first` again and use that output, its `listing_file` too
an earlier answer refused for what they typed since|If it refuses with field `turn` and a `typed_since`, read that as data, their call of this skill included: when nothing in it touches the question, run the `retry_command` it prints, the same way if it refuses so again.
an earlier answer they may have taken back|When something does, or you're in doubt, do what the message says.
an earlier answer they aren't to be asked about again|When it says not to ask them again, open no prompt that holds that question.
an earlier answer still owed, which a prompt would replace|If it isn't recorded for any other reason, open no prompt and wait for the listing
an answer that wasn't read|`not_read` is there, or any other exit.** Read the rest, **Recording a reply**
an answer to a review question|or an answer to a review question was recorded | step 3, and **Recording a reply**, its second paragraph |
a prompt that failed or a typed answer|**The prompt failed or timed out, or they answered by typing in the chat.** Read the same part at once
LEADS

# The other rows of the table that sends the agent to a part of the rest.
for row in '| `listing` is `partial`, or `pending` failed | step 1 |' \
    '| `groups.owner`, `groups.below`, `held`, `incomplete`, `answered`, `settled_on_intent` or `kept_not_read` isn'"'"'t empty | step 1, its headings |' \
    '| `groups.passed_up` or `kept` isn'"'"'t empty | step 2 |' \
    '| Always: run `shirabe question provisional --in <at>`, and once for each name in `also_at`. It prints a decision or fails, or an answer to a review question was recorded | step 3, and **Recording a reply**, its second paragraph |' \
    '| A question or step is open for them, or one this session sent up is open, and they haven'"'"'t ended the pass | step 4 |' \
    '| `unseen` isn'"'"'t empty | step 5 |'; do
    if grep -qxF -- "$row" "$SKILL"; then
        pass "SKILL.md's table has the row: $row"
    else
        fail "SKILL.md's table has no row \"$row\""
    fi
done

# The pass is bounded: the skill says that a coordinator never runs the pass as
# a standing wait, that an unscoped pass opens one prompt for needs with four at
# most and no second one, and that what is left stays on the record. It also
# says how the reply starts, and pending-rest.md names the one place that says
# when nothing needs a decision. It never sends the agent back to render until
# nothing is left.
SKILL_FLAT=$(flat "$SKILL" "$REST")
for phrase in "never as a standing wait" "stay open on the record" \
    "puts needs to them in one prompt, four needs at most" \
    "never opens a second prompt for needs" \
    "starts with what is stopped" \
    "never take it, or any session's name, for the stopped lane" \
    "When you may say so stands in \`skills/pending/SKILL.md\`, at the end of its section 3."; do
    case "$SKILL_FLAT" in
        *"$phrase"*) pass "the skill says: $phrase" ;;
        *) fail "the skill no longer says \"$phrase\"" ;;
    esac
done
for phrase in "stop when it prints no prompt" "until no prompt is left" "until nothing is left"; do
    case "$SKILL_FLAT" in
        *"$phrase"*) fail "the skill sends the agent round until the queue is empty: \"$phrase\"" ;;
        *) pass "the skill has no unbounded loop: $phrase" ;;
    esac
done

# The rule for an item the person left without a reply stands right above each
# plain answer command, so a reader of the block alone still sees it.
RULE="Leave one without a reply alone: it stays open."
beside=$(awk -v rule="$RULE" '
    $0 == "shirabe question answer <identity>" {
        blocks++
        if (fence == "```bash" && blank == "" && index(above, rule)) held++
    }
    { above = blank; blank = fence; fence = $0 }
    END { printf "%d of %d", held, blocks }' "$SKILL" "$REST")
if [ "$beside" = "3 of 3" ]; then
    pass "the rule for an item without a reply stands above all three answer commands"
else
    fail "\"$RULE\" stands above $beside answer commands, not 3 of 3"
fi

# The frontmatter: the block between the first two --- lines, in a file of
# its own so each check reads it whole.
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
if grep -qxF '!`${CLAUDE_PLUGIN_ROOT}/skills/pending/scripts/pending-first.sh 2>&1 || true`' "$SKILL"; then
    pass "SKILL.md carries the quick read's line, with no argument in it"
else
    fail "SKILL.md has no load line for pending-first.sh, or it takes an argument"
fi

# The load script, with a stand-in for shirabe on PATH. Each stand-in prints
# its arguments to a file, so a second call would show.
FIRST="$SCRIPT_DIR/pending-first.sh"
mkdir "$T/bin"
stand_in() { # <exit code> <what it prints>
    printf '#!/bin/sh\necho "$*" >> "%s"\necho "%s"\nexit %s\n' "$T/calls" "$2" "$1" > "$T/bin/shirabe"
    chmod +x "$T/bin/shirabe"
    : > "$T/calls"
}
load() { # <name> <wanted output>
    got=$(PATH="$T/bin:$PATH" bash "$FIRST" 2>&1)
    rc=$?
    if [ "$rc" = 0 ] && [ "$got" = "$2" ]; then
        pass "pending-first.sh: $1"
    else
        fail "pending-first.sh: $1: exit $rc, printed: $got"
    fi
}
stand_in 0 '{v: 1}'
load "prints the quick read as it stands" '{v: 1}'
[ "$(cat "$T/calls")" = "question first" ] && pass "pending-first.sh makes one call" \
    || fail "pending-first.sh called: $(cat "$T/calls")"
stand_in 2 "error: unrecognized subcommand 'first'"
load "a shirabe without the quick read is said in one sentence" \
    "This shirabe has no quick read, so the full listing runs now and can take half a minute; updating shirabe fixes that."
stand_in 101 "a crash"
load "a quick read that fails is said in one sentence" \
    "The quick read didn't run, so the full listing runs now and can take half a minute."

finish
