#!/usr/bin/env bash
# explore-handoff.sh -- the script case for the exploration /explore hands to
# the parent it ends at, checked against how that parent finds it.
#
# Usage: scripts/cases/explore-handoff.sh <scope|charter>
#
# Nothing here restates the hand-off: the commands, the session and the key
# are read from both skills' own files, so a change to one side alone fails,
# and the same change made to both sides passes.
#
#   written  the commands of the parent's binding in /explore's Phase 5 run in
#            a scratch repository with a real koto. The /charter binding states
#            its write as the /scope one with its own file name, session and
#            area, so it runs that way here. The key the binding says it
#            writes must be there afterwards.
#   read     each file of the parent that names the key names the same one,
#            and it returns what was written. The parent's resume ladder must
#            find it: for /scope by running its probe, which must answer with
#            the row Slot 7 documents and must not once the key is consumed;
#            for /charter by the key and session of the ladder's 8.5 line,
#            which is prose an agent follows.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. It calls no model. A missing tool is a failure, never a skip.
#
# Exit codes: 0 pass; 1 the hand-off is broken, a command or passage it reads
# is gone from the skill files, or a tool is missing; 2 usage.

set -uo pipefail

case "${1:-}" in
    scope|charter) ;;
    *) echo "usage: explore-handoff.sh <scope|charter>"; exit 2 ;;
esac
[ "$#" -eq 1 ] || { echo "usage: explore-handoff.sh <scope|charter>"; exit 2; }
PARENT=$1
HANDOFF="hand-off /explore -> /$PARENT"
TOPIC=payment-retries

# shellcheck source=../lib/koto-test-guard.sh
. "$(dirname "$0")/../lib/koto-test-guard.sh" || exit 1
# shellcheck source=../lib/handoff-case.sh
. "$(dirname "$0")/../lib/handoff-case.sh" || exit 1

WRITER=skills/explore/references/phases/phase-5-produce-handoff.md
RESUME="skills/$PARENT/references/phases/phase-resume.md"
DISCOVERY="skills/$PARENT/references/phases/phase-1-discovery.md"

# ------------------------------------------------------- what /explore writes

BINDING=$(section "$WRITER" "^## \`/$PARENT\` Binding\$" '^## ')
[ -n "$BINDING" ] || die "$WRITER has no /$PARENT binding"
only "the key the /$PARENT binding writes" "$WRITER" "$(spans <<<"$BINDING" | grep -E '^handoff/')"
KEY=$ONLY
only "the session the /$PARENT binding writes to" "$WRITER" "$(spans <<<"$BINDING" | grep -E '^explore-<topic>$')"
SESSION=$ONLY

# The commands are the /scope binding's first fenced block.
BLOCK=$(section "$WRITER" '^## `/scope` Binding$' '^## ' | fenced)
only "the scratch directory's command" "$WRITER" "$(sed -n 's/^dir=\$(\(.* scratch\))$/\1/p' <<<"$BLOCK")"
SCRATCH_CMD=$ONLY
only "the ingest command" "$WRITER" "$(grep -E '^"[^"]*/skill-session\.sh" ingest ' <<<"$BLOCK")"
INGEST=$ONLY
only "the finish-handoff command" "$WRITER" "$(grep -E '^"[^"]*/explore-state\.sh" finish-handoff ' <<<"$BLOCK")"
FINISH=$ONLY
if [ "$PARENT" = scope ]; then
    only "the handoff's file name" "$WRITER" "$(sed -n 's/^# write the handoff to "\$dir\/\([^"]*\)".*/\1/p' <<<"$BLOCK")"
    FILE=$ONLY
else
    only "the handoff's file name" "$WRITER" "$(spans <<<"$BINDING" | grep -E '^[a-z-]+\.md$')"
    FILE=$ONLY
    only "the ingest step of the /charter binding" "$WRITER" "$(spans <<<"$BINDING" | grep '^ingest ')"
    # The /charter binding names its steps without the script or the directory,
    # so both come from the /scope command: its script, this step, its last
    # word. Today that makes
    #   "${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" ingest explore-<topic> handoff "$dir"
    # and finish-handoff below is put together the same way, with no directory.
    INGEST="${INGEST%% ingest *} $ONLY ${INGEST##* }"
    only "the finish-handoff step of the /charter binding" "$WRITER" "$(spans <<<"$BINDING" | grep '^finish-handoff ')"
    FINISH="${FINISH%% finish-handoff *} $ONLY"
fi

scratch_repo
run '"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" open explore <topic>'
[ "$RC" -eq 0 ] || die "explore-$TOPIC did not open: $(why)"

# ladder <found|not found>: whether /scope's probe answers with Slot 7's row.
ladder() {
    local rc=0 out
    out=$(cd "$REPO" && bash "$ROOT/skills/scope/scripts/resume-probe.sh" --topic "$TOPIC" --intent none 2>&1) || rc=$?
    if [ "$1" = found ]; then
        [ "$rc" -eq "$ROW" ] && ok "/scope's resume probe finds the handoff: $out" \
            || bad "/scope's resume probe doesn't find the handoff /explore wrote at $KEY ($WRITER): it answers $rc [$out], not row $ROW"
    else
        [ "$rc" -ne "$ROW" ] && ok "/scope's resume probe finds no handoff $2: $out" \
            || bad "/scope's resume probe answers row $ROW $2 [$out]"
    fi
}
if [ "$PARENT" = scope ]; then
    only "Slot 7's row number" "$RESUME" \
        "$(section "$RESUME" '^## Slot 7 ' '^## ' | sed -n 's/^\*\*Match condition \[\([0-9]*\)\]\.\*\*.*/\1/p')"
    ROW=$ONLY
    ladder "not found" "before /explore writes one"
fi

run "$SCRATCH_CMD"
[ "$RC" -eq 0 ] && [ -d "$OUT" ] || die "/explore's [$SCRATCH_CMD] gave no directory: $(why)"
SCRATCH=$OUT
printf '# Handoff\nwritten by the case\n' >"$SCRATCH/$FILE"
run "$INGEST" "\"\$dir\"=$SCRATCH"
[ "$RC" -eq 0 ] || bad "/explore's [$INGEST] failed: $(why)"
run "$FINISH"
[ "$RC" -eq 0 ] || bad "/explore's [$FINISH] doesn't take the handoff written as $FILE: $(why)"

# holds <who> <file> <session> <key>: the key holds what was written.
holds() {
    run "koto context get $3 $4" </dev/null
    [ "$RC" -eq 0 ] && [ "$OUT" = "$(printf '# Handoff\nwritten by the case')" ] && ok "$1 $4 in $3 ($2)" \
        || bad "$1 $4 in $3 ($2), and /explore's commands leave no handoff there: $(why)"
}
holds "/explore says it writes" "$WRITER" "$SESSION" "$KEY"

# --------------------------------------------------- how the parent finds it

for file in "$RESUME" "$DISCOVERY"; do
    only "the handoff's key" "$file" "$(spans < "$ROOT/$file" | grep -oE '(^| )handoff/[^ ]+' | tr -d ' ')"
    READ_KEY=$ONLY
    only "the handoff's session" "$file" "$(spans < "$ROOT/$file" | grep -E '^explore-')"
    holds "/$PARENT reads" "$file" "$ONLY" "$READ_KEY"
done

if [ "$PARENT" = scope ]; then
    ladder found
    run "koto context remove $SESSION $READ_KEY"
    [ "$RC" -eq 0 ] || bad "/scope can't remove $READ_KEY once consumed: $(why)"
    ladder "not found" "once the key is consumed"
else
    only "row 8.5 of the ladder" "$RESUME" \
        "$(fenced < "$ROOT/$RESUME" | sed -n 's/^8\.5  *key \([^ ]*\) in \([^ ]*\) exists .*/\2 \1/p')"
    holds "/charter's row 8.5 looks for" "$RESUME" "${ONLY% *}" "${ONLY#* }"
fi

exit "$FAILED"
