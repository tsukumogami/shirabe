#!/usr/bin/env bash
# design-decision-prompt.sh -- the script case for the prompt /design starts
# /decision with, checked against what /decision reads from it.
#
# Usage: scripts/cases/design-decision-prompt.sh
#
# Nothing here restates the hand-off: both sides are read from the skills' own
# files, so a change to one side alone fails, and the same change made to both
# sides passes.
#
#   fields   the names under "Decision context:" in the prompt of /design's
#            Phase 2 are the ones /decision's Phase 0 extracts from the prompt
#            and its Sub-Operation Interface lists. One Phase 0 marks as
#            passed only in some cases ("if ...") may be left out.
#   values   the session, key_dir and report_key the prompt gives are the ones
#            /decision's Session and Keys table says a parent gives; the
#            prompt's closing sentences and the places where /design looks for
#            the report use the same two names; and the complexity is one of
#            the two /decision tells apart.
#   keys     with a real koto, /decision's first key under key_dir and its
#            report are written into the session the prompt names, and
#            /design's own `koto context get` returns the report.
#
# scripts/cases/decision-handoff.sh covers what comes back when a decision
# ends undecided.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. It calls no model. A missing tool is a failure, never a skip.
#
# Exit codes: 0 pass; 1 the hand-off is broken, a passage it reads is gone from
# the skill files, or a tool is missing; 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: design-decision-prompt.sh"; exit 2; }
HANDOFF="hand-off /design -> /decision"
TOPIC=payment-retries

# shellcheck source=../lib/koto-test-guard.sh
. "$(dirname "$0")/../lib/koto-test-guard.sh" || exit 1
# shellcheck source=../lib/handoff-case.sh
. "$(dirname "$0")/../lib/handoff-case.sh" || exit 1

DISPATCH=skills/design/references/phases/phase-2-execution.md
COLLECT=skills/design/references/phases/phase-3-cross-validation.md
READER=skills/decision/SKILL.md
CONTEXT=skills/decision/references/phases/phase-0-context.md

# context_fields: the `name: value` lines one level under the line that opens
# a decision context, on stdin, as `name: value`.
context_fields() {
    awk '
        !on && /^ *(Decision context|decision_context): *$/ { on = 1; next }
        !on { next }
        /^ *$/ { exit }
        {
            match($0, /^ */)
            if (!depth) depth = RLENGTH
            if (RLENGTH < depth) exit
            if (RLENGTH == depth && $0 ~ /^ *[a-z_]+:/) { sub(/^ */, ""); print }
        }'
}
names() { sed 's/:.*//' | sort; }

PROMPT=$(section "$DISPATCH" '^### 2\.3 Spawn Decider Agents$' '^### ' | fenced)
GIVEN=$(context_fields <<<"$PROMPT")
[ -n "$GIVEN" ] || die "$DISPATCH no longer gives a decision context"
# given <field>: the value the prompt gives it, without quotes.
given() { sed -n "s/^$1: *//p" <<<"$GIVEN" | sed -e 's/^"//' -e 's/"$//'; }

# ------------------------------------------------------------------- the skill

only "the skill the agent is told to read" "$DISPATCH" "$(grep -oE 'skills/[a-z-]+/SKILL\.md' <<<"$PROMPT")"
[ "$ONLY" = "$READER" ] && ok "the prompt points at $READER" \
    || bad "$DISPATCH points the agent at $ONLY, not $READER"

# ------------------------------------------------------------------ the fields

EXTRACT=$(section "$CONTEXT" '^\*\*Sub-operation invocation\*\*' '^### ' | items | sed -n 's/^- Extract: //p')
[ -n "$EXTRACT" ] || die "$CONTEXT no longer lists what it extracts from the prompt"
# One field to a line; a bracketed "(if ...)" marks the ones that may be left out.
EXTRACT=$(tr ',' '\n' <<<"$EXTRACT" | sed 's/^ *//')
required=$(grep -v '(if ' <<<"$EXTRACT" | sort)
all=$(sed 's/ *(if .*//' <<<"$EXTRACT" | sort)
interface=$(section "$READER" '^## Sub-Operation Interface$' '^And produces' | fenced | context_fields | names)
[ "$interface" = "$all" ] && ok "/decision's interface and its Phase 0 read the same fields: $(flat <<<"$all")" \
    || bad "$READER lists the fields [$(flat <<<"$interface")], $CONTEXT extracts [$(flat <<<"$all")]"

passed=$(names <<<"$GIVEN")
missing=$(grep -vxF -e "$passed" <<<"$required")
unread=$(grep -vxF -e "$all" <<<"$passed")
[ -z "$missing" ] && ok "the prompt passes every field /decision needs" \
    || bad "$DISPATCH doesn't pass [$(flat <<<"$missing")], which /decision reads ($CONTEXT)"
[ -z "$unread" ] && ok "/decision reads every field the prompt passes" \
    || bad "$DISPATCH passes [$(flat <<<"$unread")], which /decision doesn't read ($CONTEXT)"

# ------------------------------------------------------------------ the values

for field in session key_dir report_key; do
    # The table's cell for a run by a parent: `decision_context.<field>` (`<value>`).
    only "what a parent gives as $field" "$READER" \
        "$(section "$READER" '^## Session and Keys$' '^## ' | sed -n "s/.*\`decision_context\.$field\` (\`\([^\`]*\)\`).*/\1/p")"
    [ "$(given "$field")" = "$ONLY" ] && ok "$field is $ONLY on both sides" \
        || bad "$DISPATCH gives $field [$(given "$field")], and /decision expects [$ONLY] ($READER)"
done

closing=$(sed -n '/Run in --auto mode/,/^ *$/p' <<<"$PROMPT" | flat)
[ -n "$closing" ] || die "$DISPATCH no longer tells the agent to run in --auto mode"
for name in "session $(given session)," "as key $(given report_key) "; do
    grep -qF -- "$name" <<<"$closing" && ok "the prompt's closing sentences say \"$name\"" \
        || bad "$DISPATCH: the prompt's closing sentences don't say \"$name\", the name its context gives"
done
section "$READER" '^## Input Detection$' '^## ' | grep -qE '^Check for `--auto` flag' \
    || bad "/decision no longer reads --auto, which $DISPATCH has the agent run in ($READER)"

# The names the prompt's angle brackets offer, against the two words /decision
# opens its Complexity line with: "standard (fast path) or critical (full path)".
offered=$(given complexity | tr -d '<>' | tr '|' '\n' | sort)
told=$(section "$CONTEXT" '^### 0\.2 ' '^### ' | sed -n 's/^- \*\*Complexity\*\*: *//p' | sed 's/([^)]*)//g; s/ or /|/' | tr -d ' ' | tr '|' '\n' | sort)
[ -n "$told" ] && [ "$offered" = "$told" ] && ok "the complexity is one of: $(flat <<<"$told")" \
    || bad "$DISPATCH offers the complexity [$(flat <<<"$offered")], and /decision tells apart [$(flat <<<"$told")] ($CONTEXT)"

# -------------------------------------------------------------------- the keys

only "the report key it records" "$DISPATCH" \
    "$(section "$DISPATCH" '^### 2\.4 Collect Results$' '^### ' | spans | grep -E '^work/')"
[ "$ONLY" = "$(given report_key)" ] && ok "/design records the report key it gave" \
    || bad "$DISPATCH gives report_key [$(given report_key)] and records $ONLY"
only "the check of an undecided report" "$DISPATCH" \
    "$(section "$DISPATCH" '^### 2\.6 ' '^### ' | spans | grep '/check-undecided\.sh" ')"
[ "${ONLY#*\" }" = "$(given session) $(given report_key)" ] && ok "/design checks the report at the names it gave" \
    || bad "$DISPATCH gives [$(given session)] and [$(given report_key)], and checks the report at [${ONLY#*\" }]"

only "the command that reads a decision's report" "$COLLECT" \
    "$(spans < "$ROOT/$COLLECT" | grep -E '^koto context get [^ ]+ [^ ]+report\.md$')"
REPORT_READ=$ONLY
only "the first key it writes" "$CONTEXT" \
    "$(section "$CONTEXT" '^### 0\.3 ' '^### ' | spans | grep '^koto context add ')"
FIRST_KEY=$ONLY

scratch_repo
run '"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" open design <topic>'
[ "$RC" -eq 0 ] || die "design-$TOPIC did not open: $(why)"
# numbered <text>: with decision 1 and the topic filled in.
numbered() { sed -e 's/<N>/1/g' -e "s/<topic>/$TOPIC/g" <<<"$1"; }
session=$(numbered "$(given session)")
first=${FIRST_KEY//<session>/$session}
first=${first//<key_dir>/$(numbered "$(given key_dir)")}
run "$first" <<<"the case's context"
[ "$RC" -eq 0 ] && ok "/decision's [$FIRST_KEY] writes under the key_dir it is given" \
    || bad "/decision's [$FIRST_KEY] fails with the names $DISPATCH gives: $(why)"
run "koto context add $session $(numbered "$(given report_key)")" <<<"the case's report"
[ "$RC" -eq 0 ] || bad "a report can't be written at the key $DISPATCH gives: $(why)"
run "$(numbered "$REPORT_READ")" </dev/null
[ "$RC" -eq 0 ] && [ "$OUT" = "the case's report" ] && ok "/design's [$REPORT_READ] ($COLLECT) returns the report" \
    || bad "/design's [$REPORT_READ] ($COLLECT) doesn't return the report at the key $DISPATCH gives: $(why)"

exit "$FAILED"
