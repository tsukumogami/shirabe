#!/usr/bin/env bash
# successor-handover-end_engine_test.sh -- how a discipline
# rotation that handed over ends, and what its successor's start finds,
# against real koto, the shipped coordinate.md and a niwa stand-in.
#
# Proves, on a director's rotation:
#  17. a hand-over from wait, from wait with `end` ticked anyway, past the end
#      date, at rotation_end, and with the successor started before the run
#      ended: each is a takeover or the next rotation, and cancels nothing.
#
# The suite is one of four that share their setup and helpers
# (testdata/successor-handover-lib.sh) and run side by side under
# scripts/check-skill.sh. The case numbers run across all four:
#   successor-handover_engine_test.sh             1 to 6, 14, 15 (a roadmap)
#   successor-handover-discipline_engine_test.sh  7 to 9, 13 (a discipline)
#   successor-handover-scopes_engine_test.sh      10 to 12, 16 (both scopes)
#   successor-handover-end_engine_test.sh         17 (how the predecessor ends)
# A case that names another case's run stays in that case's suite.
#
# Every koto call runs under koto-test-guard.sh: a scratch HOME, every
# KOTO_SESSION_* name, KOTO_SESSIONS_BASE and KOTO_HOME unset, and the store
# asserted under the scratch directory before any case runs. Needs koto, jq
# and git; skips itself (exit 87) without one, which run-tests.sh --engine turns into
# a failure. On a koto without init --supersede the takeover cases are left
# out.
#
# Usage: bash skills/coordinate/scripts/successor-handover-end_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/test-day.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/successor-handover-lib.sh"

# ---- 17. a discipline hand-over is a takeover, and the predecessor ends cleanly -----------
# From wait the predecessor ticks nothing after the dispatch: the successor
# takes the open rotation over (the takeover is what carries a lane), and the
# predecessor's next tick is refused as superseded. One that ticks `end`
# anyway lands at rotation_end still open and is taken over the same way. A
# successor that starts after the rotation's end date still takes the
# rotation it was dispatched for over, so the reasoning that rotation owes
# isn't lost. At rotation_end: --successor refuses until the reasoning is
# written, which closes the rotation, and the confirmed dispatch then submits
# the run's `reasoning: written` itself; a successor's start that finds the
# run still at rotation_end waits for that end instead of cancelling it.
ns_reset
if drun ci-mid director open; then
    D=$S
    NS_HID=$B_ID successor ci-mid-successor-1
    eq "17 wait: --successor exits 0, keeping the successor's harness id" "0 $B_ID" \
        "$SRC $( (cd "$WD" && koto context get "$D" coord/successor_id) 2>/dev/null)"
    succeeds "17 wait" ci-mid-successor-1 "$D" director
    S=$D WD=$T/work
    eq "17 wait: the predecessor's next tick is refused as superseded" session_superseded \
        "$(tick --with-data '{"event":"end"}' | jq -r '.error.code // .state // empty')"
fi
ns_reset
if drun ci-endfirst director open; then
    D=$S
    NS_HID=$B_ID successor ci-endfirst-successor-1
    eq "17 wait, end ticked anyway: it lands at rotation_end, still open" rotation_end "$(at --with-data '{"event":"end"}')"
    succeeds "17 wait, end ticked anyway" ci-endfirst-successor-1 "$D" director
fi
ns_reset
if drun ci-dated director open; then
    D=$S
    NS_HID=$B_ID successor ci-dated-successor-1
    end_window "$D"
    eq "17 past the end date: the rotation's window ended yesterday" "0 $(day -1)" "$? $( (cd "$T/work" && koto context get "$D" record/rotation) | jq -r .end)"
    succeeds "17 past the end date" ci-dated-successor-1 "$D" director
fi
ns_reset
if drun ci-late director open; then
    D=$S
    eq "17 rotation_end: end with no successor goes to rotation_end" rotation_end "$(at --with-data '{"event":"end"}')"
    NS_HID=$B_ID successor ci-late-successor-1
    eq "17 rotation_end: --successor before the reasoning is refused, 14, launching nothing" "14 0" \
        "$SRC $(grep -c 'niwa dispatch' "$NS/calls.log")"
    printf 'The deploy job flakes on Mondays; watch it.\n' > "$T/why17.txt"
    write_as_agent state-stored-set.sh --reasoning-file "$T/why17.txt"
    eq "17 rotation_end: the reasoning is written before the dispatch" 0 $?
    NS_HID=$B_ID successor ci-late-successor-1
    eq "17 rotation_end: --successor then exits 0, ending the run itself" "0 done_succeeded" \
        "$SRC $(printf '%s\n' "$SO" | sed -n 's/^ended=//p')"
    eq "17 rotation_end: ... handed over" "done_succeeded handed_over" \
        "$(now_at) $(cd "$WD" && koto context get "$D" outcome 2>/dev/null)"
    eq "17 rotation_end: the predecessor's own tick finds the run already ended" terminal_state \
        "$(tick --with-data '{"reasoning":"written"}' | jq -r '.error.code // .state // empty')"
    opener_from ci-late-successor-1 "$B_ID" --dispatched-by "$D"
    SB=$(line session)
    eq "17 rotation_end: the successor opens the next rotation, taking over and cancelling nothing" "0  " \
        "$ORC $(line predecessor) $(line cancelled)"
    eq "17 rotation_end: ... joined to the predecessor" "$D" \
        "$( (cd "$T/work2" && koto context get "$SB" coord/predecessor) 2>/dev/null)"
fi
ns_reset
if drun ci-race director open; then
    D=$S
    eq "17 rotation_end, successor first: end goes to rotation_end" rotation_end "$(at --with-data '{"event":"end"}')"
    write_as_agent state-stored-set.sh --reasoning-file "$T/why17.txt"
    # The launch kept, but the dispatch's own tick never lands (a koto that
    # refuses `next` stands in for the cut), so the successor's start finds
    # the run still at rotation_end; the predecessor's tick lands while the
    # start waits.
    printf '#!/usr/bin/env bash\n[ "$1" = next ] && { echo '"'"'{"error":{"code":"cut"}}'"'"'; exit 1; }\nexec koto "$@"\n' > "$T/koto-no-next"
    chmod +x "$T/koto-no-next"
    KOTO=$T/koto-no-next NS_HID=$B_ID successor ci-race-successor-1
    eq "17 rotation_end, successor first: the dispatch's own tick didn't land" "0 rotation_end" "$SRC $(now_at)"
    ( sleep 3; cd "$WD" && koto next "$D" --with-data '{"reasoning":"written"}' --no-cleanup > /dev/null 2>&1 ) &
    RACE=$!
    opener_from ci-race-successor-1 "$B_ID" --dispatched-by "$D"
    wait "$RACE"
    eq "17 rotation_end, successor first: the start waits for the run to end, cancelling nothing" "0 $D " \
        "$ORC $(line ended) $(line cancelled)"
    S=$D WD=$T/work
    eq "17 rotation_end, successor first: the predecessor ends handed over" "done_succeeded handed_over" \
        "$(now_at) $(cd "$WD" && koto context get "$D" outcome 2>/dev/null)"
fi

echo; echo "successor-handover-end engine: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
