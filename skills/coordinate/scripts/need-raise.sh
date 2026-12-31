#!/usr/bin/env bash
# need-raise.sh -- put a need that blocks coordinated work on the owner in
# the question queue, so `/shirabe:pending` lists what the progress table's
# "Blocked on you" row says. The row and the queue come from this one raise.
#
# Usage: need-raise.sh --session S (--need "<need>" | --need-file PATH) [--cell TEXT] [--waiting ITEM]
#
#   --session S   the coordinator's koto session, which raises the need
#   --need NEED   the need, in the closed grammar of need-lib.sh
#   --need-file PATH
#                 the need read from a regular file under TMPDIR
#                 (scripts/lib/tmp-input.sh), in place of --need: a need a
#                 worker reported goes in a file the coordinator writes, so
#                 nothing in it runs in the coordinator's shell
#   --cell TEXT   the words the progress table's row gives the need (the
#                 need's `needed`); need-lib.sh's wording when left out
#   --waiting I   the work item waiting on it (the blocked holding's session)
#
# The need is raised with `shirabe question raise --in S --key <need_key>`
# (need-lib.sh): the key is the need's own, so the same need raised twice,
# from surface_check and again from a later pass, reuses the question already
# open, and two different needs never share one. Its content is a full
# question: context, problem and question, and options naming the real ways
# the step can go, the step done first, each with why to choose it (its
# `reason`) and what happens next (its `next`).
# A secret never goes into it: a credential is supplied outside the prompt.
#
# Before it raises, the need's check runs (`shirabe question recheck --need`,
# a read-only check chosen from the need's words, never a command the caller
# gives): a need already met is not raised. After it raises or reuses, the
# question is re-checked once (`shirabe question recheck <identity>`), which
# stamps it as confirmed open on this machine, so pending and render show
# when it was last found still needed. Its ground names the rule that sends
# the step to a person, for its kind, so the owner can push back on it.
#
# Output, one line: `raised <identity>` for a new question, `reused
# <identity>` when the key was already open (raise refuses it and names the
# open question), `met <what the check found>` when the need is already met
# and nothing was raised. An open question under the key that was raised before
# needs carried options (pending lists it `unanswerable`, since koto would
# refuse any answer to it) is withdrawn and raised again with its options:
# `raised <the new identity>`, with the withdrawal said on stderr. A question
# raised with its content not confirmed (raise exits 11, naming it) is open, so
# it is `raised <identity>` too, and stderr says it isn't confirmed.
# Exit codes: 0 one of those; 1 the need is not in the grammar, or reads as a
# decision; 2 the raise failed, its message on stderr; 64 usage. shirabe is SHIRABE_BIN when set, the one on PATH else.
set -uo pipefail

PROG=need-raise
HERE=$(cd "$(dirname "$0")" && pwd)
SHIRABE=${SHIRABE_BIN:-shirabe}
SESSION= NEED= NEED_FILE= NEED_GIVEN=0 CELL= WAITING=
usage() { sed -n '/^# Usage:/,/^# The need is raised/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --need) [ $# -ge 2 ] && [ "$NEED_GIVEN" = 0 ] || usage; NEED=$2; NEED_GIVEN=1; shift 2 ;;
        --need-file) [ $# -ge 2 ] && [ "$NEED_GIVEN" = 0 ] && [ -n "$2" ] || usage; NEED_FILE=$2; NEED_GIVEN=1; shift 2 ;;
        --cell) [ $# -ge 2 ] || usage; CELL=$2; shift 2 ;;
        --waiting) [ $# -ge 2 ] || usage; WAITING=$2; shift 2 ;;
        *) usage ;;
    esac
done
if [ -n "$NEED_FILE" ]; then
    # shellcheck source=../../../scripts/lib/tmp-input.sh
    . "$HERE/../../../scripts/lib/tmp-input.sh" || exit 64
    NEED=$(tmp_input_read "$PROG" --need-file "$NEED_FILE") || exit 64
fi
[ -n "$SESSION" ] && [ -n "$NEED" ] || usage
. "$HERE/need-lib.sh"
. "$HERE/phrasing-lib.sh"
need_parse "$NEED" || { echo "$PROG: refused: $NERR" >&2; exit 1; }
phrase_match decision "$(printf '%s' "$NARG" | tr '_.-' '   ')"
case $? in 0) echo "$PROG: refused: the need reads as a decision; raise it as a decision instead" >&2; exit 1 ;; 1) ;; *) echo "$PROG: the phrasing list can't be read" >&2; exit 2 ;; esac
[ -n "$CELL" ] || CELL=$NCELL
KEY=$(need_key "$NEED")

# Each option is three lines: its label, why to choose it, what happens next.
# No part of a need holds a line break (need-lib.sh), so none can move a line.
option() { printf '%s\n%s\n%s' "$1" "$2" "$3"; }
# fits <bytes> <text> <instead>: the text, or what to use instead when it is
# over the bytes `raise` takes there. The names a need holds can be longer.
fits() {
    if [ "$(printf '%s' "$2" | wc -c)" -le "$1" ]; then printf '%s' "$2"; else printf '%s' "$3"; fi
}
# label: the need word for word, which `shirabe question recheck` reads what to
# check from. Over the 128 bytes `raise` takes there: its start, then the first
# 8 hex of its key's checksum, so two needs don't share a label. koto lets an
# answer settle another question with the same label. The short form has too
# many words to read as a need, so the re-check checks nothing for it.
label() {
    local s="$NK $NARG" sum=${KEY##*-}
    if [ -n "$(fits 128 "$NEED" "")" ]; then printf '%s' "$NEED"; return; fi
    if [ -n "$(fits 128 "$s" "")" ]; then printf '%s' "$s"; return; fi
    s=${s:0:115}
    while [ -z "$(fits 128 "$s... ${sum:0:8}" "")" ]; do s=${s%?}; done
    printf '%s... %s' "$s" "${sum:0:8}"
}
O3=$(option "Do it another way" "You know a better way than the two above." \
    "You say how in your own words, and the coordinator follows that instead.")
case "$NK" in
    credential)
        CONTEXT="Coordinated work is held: it needs the credential $NARG, which only you hold."
        PROBLEM="The coordinator never handles a secret, so the work waits until you put $NARG where the worker reads it, outside this prompt."
        QUESTION="Will you supply $NARG?"
        O1=$(option "I supplied it" "The work goes on, and the secret stays out of this prompt." \
            "The coordinator tells the worker to go on with $NARG.")
        O2=$(option "I won't supply it" "You would rather keep $NARG to yourself than have this work done." \
            "The work that needs $NARG stops, and the coordinator reports its unit as blocked.") ;;
    access)
        CONTEXT="Coordinated work is held: it needs access to $NARG, which only you can grant."
        PROBLEM="The worker can't read or push to $NARG until it has access, and the coordinator can't grant it."
        QUESTION="Will you grant access to $NARG?"
        O1=$(option "I granted it" "The worker can then read and push to $NARG, which its unit needs." \
            "The coordinator tells the worker to go on with $NARG.")
        O2=$(option "I won't grant it" "You would rather keep $NARG closed than have this work done." \
            "The work that needs $NARG stops, and the coordinator reports its unit as blocked.") ;;
    reserved-step)
        case "$NSTEP" in
            merge|release|close)
                DONE=${NSTEP}d
                [ "$NSTEP" = merge ] && DONE=merged
                CONTEXT="Coordinated work is held at the $NSTEP of $NTARGET, and the work after it waits too."
                PROBLEM="The workspace reserves the $NSTEP for a person, so the coordinator can't take it."
                QUESTION="Will you $NSTEP $NTARGET?"
                O1=$(option "I $DONE it" "The held unit is finished, and the work after it can start." \
                    "The coordinator sees it at its next pass and goes on with the work after it.")
                O2=$(option "Don't $NSTEP it" "You want $NTARGET left as it is, at the cost of the work after it." \
                    "$NTARGET stays as it is and its unit is held, and the coordinator reports it as held by your direction.") ;;
            teardown)
                CONTEXT="Coordinated work is held at the teardown of $NTARGET's worker, which keeps its slot until then."
                PROBLEM="The workspace reserves a teardown for a person, so the coordinator can't tear the worker down."
                QUESTION="Will you tear down the worker of $NTARGET?"
                O1=$(option "I tore it down" "The worker is no longer needed, and its slot goes to the next unit." \
                    "The coordinator reads the worker as gone at its next pass and frees its slot.")
                O2=$(option "Keep it" "The worker may still be needed, at the cost of the slot it holds." \
                    "The worker stays; the coordinator moves on without tearing it down and reports it as kept.") ;;
            transition)
                # The run and the step are named in `needed` alone, which is
                # shown with the question and isn't held to plain words.
                CONTEXT="Coordinated work is held: one of its runs can't go on, because every next step its workflow offers is refused."
                PROBLEM="The only way forward skips the step it is stuck on, so that step is never done for this run. Skipping a step is not the coordinator's own call."
                QUESTION="Should the run go on without that step, or stop?"
                O1=$(option "Skip the step" "The run can finish, at the cost of never doing that step." \
                    "The run asks the same question on its own. It moves past the step once that one is answered the same way, and the report records that it was skipped and on whose word.")
                O2=$(option "Stop the run" "The step matters more than finishing this run." \
                    "The run stays where it is, and the coordinator reports it as stopped by your direction.") ;;
            host)
                CONTEXT="Coordinated work is held: cleaning up after a finished worker stopped at something on this computer that it may not change by itself."
                PROBLEM="A change like that is a person's to make, so the clean-up waits for it. If the coordinator may make it, say so with Do it another way."
                QUESTION="Will you make that change yourself?"
                O1=$(option "I changed it" "The clean-up can finish once the change is made." \
                    "The coordinator runs the clean-up again at its next pass.")
                O2=$(option "Leave it" "What is there matters more than removing the worker." \
                    "The worker's copy of the work is kept, and the coordinator reports it as not cleaned up.") ;;
        esac ;;
esac
# The stored need kinds are credential and reserved-step only (NEED_KINDS in
# the question content), so an access need, which a person grants the way
# they supply a credential, is stored as credential; its label keeps the
# words `access <owner/repo>`.
NEED_KIND=credential
[ "$NK" = reserved-step ] && NEED_KIND=reserved-step
# The ground names the rule that sends the step to a person, for its kind.
case "$NK:$NSTEP" in
    credential:*) GROUND="A secret the coordinator never handles: only the person who holds $NARG can supply it." ;;
    access:*) GROUND="Access the coordinator can't grant: only a person with rights on $NARG can." ;;
    *:merge|*:release|*:close) GROUND="The workspace reserves a $NSTEP for a person; the coordinate skill sends it to a person or a dispatcher, never takes it itself." ;;
    *:teardown) GROUND="The coordinate skill sends a worker's teardown to a person; the coordinator doesn't take it on its own." ;;
    *:transition) GROUND="Skipping a step for good is a person's decision, so the coordinator doesn't do it on its own." ;;
    *) GROUND="The coordinate skill sends a host change to a person; the coordinator doesn't make it on its own." ;;
esac

# A need already met is not raised. A check that fails or names nothing
# doesn't stop the raise.
CHECKED=$("$SHIRABE" question recheck --need "$NEED" 2> /dev/null < /dev/null)
if [ "$(printf '%s' "$CHECKED" | jq -r '.result // empty' 2> /dev/null)" = met ]; then
    echo "met $(printf '%s' "$CHECKED" | jq -r '.said // empty')"
    exit 0
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/need-raise.XXXXXX") || { echo "$PROG: cannot make a temporary directory" >&2; exit 2; }
trap 'rm -rf "$T"' EXIT
jq -n --arg context "$CONTEXT" --arg problem "$PROBLEM" --arg question "$QUESTION" \
    --arg kind "$NEED_KIND" --arg needed "$CELL" --arg label "$(label)" --arg waiting "$WAITING" \
    --arg ground "$GROUND" --arg o1 "$O1" --arg o2 "$O2" --arg o3 "$O3" '
    def opt: split("\n") | {label: .[0], reason: .[1], next: .[2]};
    {context: $context, problem: $problem, question: $question,
     need: $kind, needed: $needed,
     options: [($o1 | opt), ($o2 | opt), ($o3 | opt)],
     ground: $ground,
     waiting: (if $waiting == "" then [] else [$waiting] end),
     label: $label}' > "$T/content.json" || { echo "$PROG: cannot build the content" >&2; exit 2; }
raise() {
    OUT=$("$SHIRABE" question raise --in "$SESSION" --content "$T/content.json" --key "$KEY" 2> "$T/err" < /dev/null)
    RC=$?
    ID=$(printf '%s' "$OUT" | jq -r '.identity // empty | strings' 2> /dev/null)
    OPEN=$(printf '%s' "$OUT" | jq -r 'select(.error.field == "key") | .error.open // empty | strings' 2> /dev/null)
}
# without_name: put what the name stands for in its place, everywhere but in
# `needed`, which is shown with the need and gives the name, and in `label`,
# the need word for word, which the re-check reads. There is one general phrase
# and no form with blanks ("npm token"): that may not be what the person calls
# it, and the exact name stands right beside the question.
without_name() {
    local said="the repository"
    [ "$NK" = credential ] && said="the credential"
    jq --arg n "$NARG" --arg said "$said" '
        def plain: split($said + " " + $n) | join($said) | split($n) | join($said);
        .context |= plain | .problem |= plain | .question |= plain | .ground |= plain
        | .options |= map(map_values(plain))' "$T/content.json" > "$T/plain.json" \
        && mv "$T/plain.json" "$T/content.json"
}
# was_raised: the last raise left a question open under ID. Exit 11 did too:
# its content couldn't be read back, and raising it again would be a mistake.
was_raised() {
    [ -n "$ID" ] || return 1
    case "$RC" in
        0) return 0 ;;
        11) echo "$PROG: $ID is open, but its content could not be read back, so it isn't confirmed; do not raise it again" >&2 ;;
        *) return 1 ;;
    esac
}
# stamped <identity>: the first re-check, which stamps it confirmed open
# (or withdraws it, met since the check above). Best effort: a failed
# re-check leaves it unstamped, and render checks it before any prompt.
stamped() {
    "$SHIRABE" question recheck "$1" --in "$SESSION" > /dev/null 2>&1 < /dev/null || true
}
raise
case "$NK" in
    credential | access)
        # A name such as `npm_token` or `acme/deploy.sh` can be one of the
        # words `raise` refuses, and the need has to reach the person.
        if printf '%s' "$OUT" | jq -e '.error.words | arrays' > /dev/null 2>&1; then
            without_name || { echo "$PROG: cannot build the content" >&2; exit 2; }
            raise
        fi ;;
esac
if was_raised; then
    stamped "$ID"
    echo "raised $ID"; exit 0
fi
if [ -n "$OPEN" ]; then
    # A need this session raised before needs carried options is open under
    # the same key with none stored, so koto would refuse any answer to it
    # and pending lists it as unanswerable. Withdraw it and raise it again,
    # with its options, under the same key.
    # A failed listing reuses the open question, as before, and says so.
    if "$SHIRABE" question pending --in "$SESSION" > "$T/pending.json" 2> /dev/null < /dev/null; then
        UNA=$(jq -r --arg q "$OPEN" '[(.needs // [])[] | select(.identity == $q) | .unanswerable // empty | strings][0] // empty' "$T/pending.json" 2> /dev/null)
    else
        UNA=''
        echo "$PROG: could not list $SESSION's open needs, so $OPEN is reused without checking that it carries options" >&2
    fi
    if [ -z "$UNA" ]; then
        stamped "$OPEN"
        echo "reused $OPEN"; exit 0
    fi
    if ! "$SHIRABE" question withdraw "$OPEN" --in "$SESSION" \
            --reason "raised before needs carried options; raised again with them" > "$T/wd" 2> "$T/err" < /dev/null; then
        WHY=$( (jq -r '.error.message // empty' "$T/wd" 2> /dev/null; head -c 400 "$T/err") | head -c 400)
        echo "$PROG: $OPEN has no options, so no answer to it can be recorded, and withdrawing it failed: $WHY" >&2
        exit 2
    fi
    WITHDRAWN=$OPEN
    raise
    if was_raised; then
        echo "$PROG: withdrew $WITHDRAWN, raised before needs carried options, and raised it again with them" >&2
        stamped "$ID"
        echo "raised $ID"; exit 0
    fi
    if [ -n "$OPEN" ]; then
        # Another raiser took the key between the withdrawal and this raise.
        echo "$PROG: withdrew $WITHDRAWN, raised before needs carried options; $OPEN was raised under its key meanwhile" >&2
        echo "reused $OPEN"; exit 0
    fi
    echo "$PROG: withdrew $WITHDRAWN, raised before needs carried options, but raising it again failed; the need is not in the queue until it is raised again" >&2
fi
MSG=$(printf '%s' "$OUT" | jq -r '.error.message // empty | strings' 2> /dev/null)
echo "$PROG: shirabe question raise failed (exit $RC): ${MSG:-$(head -c 400 "$T/err")}" >&2
exit 2
