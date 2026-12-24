#!/usr/bin/env bash
# successor-handover_engine_test.sh -- a roadmap run hands
# over to a successor with dispatch-worker.sh --successor, against real koto,
# the shipped coordinate.md and a niwa stand-in.
#
# Proves, on manager runs of a milestone roadmap opened by one Claude session
# (a synthetic CLAUDE_CODE_SESSION_ID per session):
#   1. a run at wait whose only open milestone owes its verdict, its role row
#      written with state-stored-set.sh --run role and its
#      successor_input.json naming no role, entry_args or repo: the mode exits
#      0 and prints session=<name>; the brief's Goal line and the prompt niwa
#      was given both read
#      Run `/shirabe:coordinate <ROADMAP> --role manager` in <owner/repo>.
#      with <ROADMAP> the run's ROADMAP variable and <owner/repo> its host;
#      the Run section niwa found at its call holds one successor row reading
#      `dispatching <topic> <date>` set by the run, and the record afterwards
#      reads `dispatched <topic> <date>`, with an entry naming the topic, the
#      brief's path and the role; the invocation line is the brief's only
#      line naming manager or director, and its keep-alive line names niwa;
#      `--run successor` is still a usage error that leaves the Run section
#      as it was, and the record holding the row reads back; the run's compat
#      reads the compat table's current value;
#   2. the successor's opener, started from another Claude session with the
#      brief's tokens in its args file and --dispatched-by naming the
#      predecessor, prints outcome=continued and predecessor=<run>, only
#      key=value lines on stdout, and on stderr the takeover's guidance block
#      once, its line telling the successor to start `wait-watch.sh
#      --session <its run>` before the first tick naming
#      its own run, before the last `coordinate-open:` line; its Run
#      section holds its own coordinator row, role manager and no successor
#      row; both runs' chain-start reads the same; and its first reconcile's
#      record line ends `Role: manager.`;
#   3. the same mode exits 0 with a dispatched row and one niwa launch on a
#      run whose roadmap lists no open milestone, on one whose only open
#      milestone a pause holds, and on one whose only open milestone is
#      parked on a decision;
#   4. a worker dispatch of each of those milestones (the owed verdict, the
#      pause, the decision) still exits 10 naming what holds it, and leaves
#      the Run section, the Holdings, the legs/ keys, the brief directory and
#      niwa's call log as they were;
#   5. a run with no role row refuses the mode with exit 1 naming
#      state-stored-set.sh --session <run> --run role, and leaves the same
#      five things as they were;
#   6. a takeover that doesn't name the run that set the row keeps it: one
#      from a third Claude session with no --dispatched-by, and one naming
#      another run, each against its own predecessor, both continue it and
#      leave the new run's successor row with its value and Set by.
#  14. one pending successor at a time: a second topic is refused with exit
#      12, the first topic again launches nothing more, and a launch left
#      unconfirmed is finished by its own topic;
#  15. (disabled until shirabe#2546 is fixed) a reconcile pass settles a
#      pending successor row and names it.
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
# Usage: bash skills/coordinate/scripts/successor-handover_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/case-disabled.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/test-day.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/successor-handover-lib.sh"

# ---- 1. a manager whose only open milestone owes its verdict hands over ------------------
ns_reset
if mrun handover owed; then
    A=$S
    eq "1: pick reads MV1, the only milestone, verdict_owed" "MV1 true" "$(pickf | jq -r '.units | map("\(.unit) \(.verdict_owed)") | join(",")')"
    eq "1: the run's compat reads the table's current compat" "$(jq -r .compat "$PR/skills/coordinate/koto-templates/coordinate.compat.json")" \
        "$(cd "$WD" && bash "$PS/coord-log.sh" compat --session "$A" 2>/dev/null | cut -d' ' -f1)"
    BEFORE=$(shape)
    worker MV1
    eq "4 verdict: a worker dispatch of MV1 exits 10" 10 "$WRC"
    case "$WE" in *"a verdict is owed on this milestone"*) ok "4 verdict: ... naming the owed verdict" ;; *) bad "4 verdict: ... naming the owed verdict" "$WE" ;; esac
    unchanged "4 verdict" "$BEFORE"
    ROADMAP=$(cd "$WD" && bash "$PS/coord-log.sh" vars --session "$A" | jq -r .ROADMAP)
    HOST=$(cd "$WD" && bash "$PS/coord-log.sh" run-facts --session "$A" | jq -r .repo)
    eq "1: the run's ROADMAP and host" "docs/roadmaps/ROADMAP-handover.md acme/widgets" "$ROADMAP $HOST"
    successor handover-successor-1
    eq "1: --successor exits 0" 0 "$SRC"
    eq "1: ... and prints session=<name>" "session=handover_successor_1-""1a2b3c4d" "$SO"
    WANT="Run \`/shirabe:coordinate $ROADMAP --role manager\` in $HOST."
    eq "1: the brief's Goal line" "$WANT" "$(goal_line handover-successor-1)"
    eq "1: the prompt niwa was given starts with the same invocation" "/shirabe:coordinate $ROADMAP --role manager" "$(head -1 "$NS/prompt" 2>/dev/null)"
    eq "1: niwa was called once" 1 "$(grep -c '^niwa dispatch' "$NS/calls.log")"
    eq "1: at the call, the Run section holds one successor row, dispatching, set by the run" \
        "[{\"value\":\"dispatching handover-successor-1 $TODAY\",\"set_by\":\"$A\"}]" \
        "$(jq -c '[.[] | select(.key == "successor") | {value, set_by}]' "$NS/run-at-call.json" 2>/dev/null | day_fold)"
    eq "1: afterwards it reads dispatched" "[{\"value\":\"dispatched handover-successor-1 $TODAY\",\"set_by\":\"$A\"}]" \
        "$(run_rows | jq -c '[.[] | select(.key == "successor") | {value, set_by}]')"
    ENTRIES=$(cd "$WD" && bash "$PS/state-entry.sh" --session "$A" --list 2>/dev/null)
    eq "1: an entry names the topic, the brief's path and the role" 1 \
        "$(jq '[.[] | select((.text | contains("handover-successor-1")) and (.text | contains(".niwa/dispatch-briefs/handover-successor-1.md")) and (.text | test("\\bmanager\\b")))] | length | if . > 0 then 1 else 0 end' <<< "$ENTRIES")"
    eq "1: the invocation line is the brief's only line naming manager or director" "$WANT" \
        "$(grep -inwE 'managers?|directors?' "$BRIEFS/handover-successor-1.md" | sed 's/^[0-9]*://')"
    has_line "1: its keep-alive line names niwa" "$(cat "$BRIEFS/handover-successor-1.md")" "niwa schedules your keep-alive at dispatch. Don't schedule one."
    RUN_NOW=$(run_rows)
    (cd "$WD" && bash "$PS/state-stored-set.sh" --session "$A" --run successor "dispatched handover-successor-2 $TODAY" --by "$A" > /dev/null 2>&1)
    eq "1: --run successor is still a usage error" 64 "$?"
    eq "1: ... and the Run section is as it was" "$RUN_NOW" "$(run_rows)"
    (cd "$WD" && bash "$PS/state-read.sh" --session "$A" --run > /dev/null 2>&1)
    eq "1: a record holding the successor row reads back" 0 "$?"

    if needs_takeover "2: the successor takes the run over"; then
        opener_from handover-successor-1 "$B_ID" --dispatched-by "$A"
        eq "2: the successor's opener prints outcome=continued" "0 continued" "$ORC $(line outcome)"
        eq "2: ... and predecessor= names the run" "$A" "$(line predecessor)"
        SB=$(line session)
        # The takeover's guidance, once: its line telling the successor to
        # start the watch on its own run before the first tick, named from
        # session=, comes before the last coordinate-open: line when there is
        # one, and stdout holds only key=value lines.
        WATCH="start one background \`wait-watch.sh --session $SB\`"
        GN=$(grep '^coordinate-open guide: ' "$T/open.err" | grep -cF -- "$WATCH")
        GL=$(grep -n '^coordinate-open guide: ' "$T/open.err" | tail -1 | cut -d: -f1)
        GM=$(grep -n '^coordinate-open: ' "$T/open.err" | tail -1 | cut -d: -f1)
        if [ "$GN" = 1 ] && [ -n "$GL" ] && { [ -z "$GM" ] || [ "$GL" -lt "$GM" ]; }; then
            ok "2: ... its stderr carrying the takeover's block once, its watch line naming the successor's run"
        else
            bad "2: ... its stderr carrying the takeover's block once, its watch line naming the successor's run" "$(cat "$T/open.err")"
        fi
        eq "2: ... and its stdout only key=value lines" "" "$(printf '%s\n' "$OUT" | grep -v '^$' | grep -vE '^[a-z][a-z_-]*=')"
        eq "2: its Run section holds its own coordinator row, role manager and no successor row" "coord-b manager []" \
            "$(run_rows "$SB" "$T/work2" | jq -r '[([.[] | select(.key == "coordinator") | .value][0]), ([.[] | select(.key == "role") | .value][0]), ([.[] | select(.key == "successor")] | tojson)] | join(" ")')"
        CA=$(cd "$WD" && bash "$PS/coord-log.sh" chain-start --session "$A")
        CB=$(cd "$T/work2" && bash "$PS/coord-log.sh" chain-start --session "$SB")
        [ -n "$CA" ] && [ "$CA" = "$CB" ] && ok "2: both runs' chain-start reads the same ($CA)" || bad "2: both runs' chain-start reads the same" "[$CA] [$CB]"
        S=$SB WD=$T/work2
        N=0; ST=$(at)
        while [ "$ST" != reconcile ] && [ $N -lt 6 ]; do ST=$(at); N=$((N + 1)); done
        REPORT=$(cd "$WD" && bash "$PS/reconcile-report-get.sh" --session "$SB" --md 2>&1)
        case "$(printf '%s\n' "$REPORT" | grep '^Record: ')" in
            *"Role: manager.") ok "2: the successor's first reconcile's record line ends Role: manager." ;;
            *) bad "2: the successor's first reconcile's record line ends Role: manager." "$REPORT" ;;
        esac
    fi
fi

# ---- 3 and 4. no open milestone, a pause, a decision -------------------------------------
for c in noopen:done paused:paused parked:parked; do
    name=${c%%:*} kind=${c#*:}
    ns_reset
    mrun "$name" "$kind" || continue
    BEFORE=$(shape)
    case "$kind" in
        paused)
            worker MV1
            eq "4 pause: a worker dispatch of MV1 exits 10" 10 "$WRC"
            case "$WE" in *"pause s1 holds this unit"*) ok "4 pause: ... naming the pause" ;; *) bad "4 pause: ... naming the pause" "$WE" ;; esac ;;
        parked)
            worker MV1
            eq "4 decision: a worker dispatch of MV1 exits 10" 10 "$WRC"
            case "$WE" in *"decision 1 parks this unit"*) ok "4 decision: ... naming the decision" ;; *) bad "4 decision: ... naming the decision" "$WE" ;; esac ;;
    esac
    [ "$kind" = done ] || unchanged "4 $kind" "$BEFORE"
    successor "$name-successor-1"
    eq "3 $name: --successor exits 0" 0 "$SRC"
    case "$SO" in "session=${name}_successor_1-1a2b3c4d") ok "3 $name: ... and prints session=<name>" ;; *) bad "3 $name: ... and prints session=<name>" "$SO $SE" ;; esac
    case "$(succ_row | jq -r 'map(.value) | join(",")')" in
        "dispatched $name-successor-1 $TODAY") ok "3 $name: one successor row, dispatched" ;;
        *) bad "3 $name: one successor row, dispatched" "$(succ_row)" ;;
    esac
    eq "3 $name: niwa was called once" 1 "$(grep -c '^niwa dispatch' "$NS/calls.log")"
done

# ---- 5. no role row ----------------------------------------------------------------------
ns_reset
if mrun norole owed; then
    # The record loses its role row, rewritten in place at its written time.
    live_body > "$T/rec.json"
    jq -c 'del(.written) | .run |= map(select(.key != "role"))' "$T/rec.json" > "$T/rec2.json"
    (cd "$WD" && session_seed "$S" "$(cat "$T/rec2.json")" "$(jq -r .written "$T/rec.json")") || bad "5: the role row is dropped" ""
    eq "5: the record holds no role row" 0 "$(run_rows | jq '[.[] | select(.key == "role")] | length')"
    BEFORE=$(shape)
    successor norole-successor-1
    eq "5: --successor exits 1" 1 "$SRC"
    case "$SE" in *"state-stored-set.sh --session $S --run role"*) ok "5: ... naming state-stored-set.sh --session <run> --run role" ;;
        *) bad "5: ... naming state-stored-set.sh --session <run> --run role" "$SE" ;; esac
    unchanged "5" "$BEFORE"
fi

# ---- 6. a takeover that doesn't name the row's run keeps it ------------------------------
if needs_takeover "6: the takeovers that keep the row"; then
    for c in keep-unnamed keep-other; do
        ns_reset
        mrun "$c" owed || continue
        P=$S
        successor "$c-successor-1"
        eq "6 $c: the successor is dispatched" 0 "$SRC"
        WANT_ROW=$(succ_row | jq -c 'map({value, set_by})')
        case "$WANT_ROW" in "[{\"value\":\"dispatched $c-successor-1 $TODAY\",\"set_by\":\"$P\"}]") ok "6 $c: its row reads dispatched, set by the run" ;;
            *) bad "6 $c: its row reads dispatched, set by the run" "$WANT_ROW" ;; esac
        if [ "$c" = keep-unnamed ]; then opener_from "$c-successor-1" "$C_ID"
        elif [ -z "${A:-}" ] || [ "$A" = "$P" ]; then
            bad "6 $c: case 1 opened another run to name" "${A:-none}"; continue
        else opener_from "$c-successor-1" "$C_ID" --dispatched-by "$A"; fi
        eq "6 $c: the takeover prints outcome=continued" "0 continued" "$ORC $(line outcome)"
        eq "6 $c: ... and predecessor= names the run" "$P" "$(line predecessor)"
        eq "6 $c: the new run keeps the successor row, its value and Set by unchanged" \
            "[{\"value\":\"dispatched $c-successor-1 $TODAY\",\"set_by\":\"$P\"}]" \
            "$(succ_row "$(line session)" "$T/work2" | jq -c 'map({value, set_by})')"
    done
fi

# ---- 14. one pending successor at a time, and a same-topic re-run ------------------------
# A manager run dispatches its first successor; a second topic is refused
# with exit 12 and changes nothing; the first topic again confirms with no
# second launch. With the session gone from the listing, a second topic
# settles the row stranded first and then dispatches. A second run whose
# first launch fails with the listing unreadable exits 6 with the row
# dispatching, and its re-run launches once.
ns_reset
if mrun pending owed; then
    successor pending-successor-1
    eq "14: the first successor is dispatched" "0 dispatched pending-successor-1 $TODAY" "$SRC $(succ_value)"
    ROW1=$(succ_row); LOG1=$(cat "$NS/calls.log"); BRIEFS1=$(ls "$BRIEFS" | sort)
    successor pending-successor-2
    eq "14: a second topic while one is pending exits 12" 12 "$SRC"
    case "$SE" in *"dispatched pending-successor-1"*) ok "14: ... naming the row's status and topic" ;; *) bad "14: ... naming the row's status and topic" "$SE" ;; esac
    eq "14: ... the row unchanged" "$ROW1" "$(succ_row)"
    eq "14: ... no launch" "$LOG1" "$(cat "$NS/calls.log")"
    eq "14: ... no brief" "$BRIEFS1" "$(ls "$BRIEFS" | sort)"
    successor pending-successor-1
    eq "14: the first topic again is confirmed" "0 session=pending_successor_1-""1a2b3c4d" "$SRC $SO"
    eq "14: ... with no second launch" "$LOG1" "$(cat "$NS/calls.log")"
    eq "14: ... the row unchanged" "$ROW1" "$(succ_row)"
    echo '[]' > "$NS/sessions.json"
    successor pending-successor-2
    eq "14: with the first session gone, a second topic is dispatched" "0 dispatched pending-successor-2 $TODAY" "$SRC $(succ_value)"
    eq "14: ... the first row settled stranded, told as an entry" 1 "$(entries_with "Run successor stranded pending-successor-1")"
    eq "14: ... and the new one told too" 1 "$(entries_with "Run successor dispatched pending-successor-2")"
fi
ns_reset
if mrun relaunch owed; then
    : > "$NS/fail-next"; : > "$NS/blind-next"
    successor relaunch-successor-1
    eq "14 relaunch: a failed launch with the listing unreadable exits 6" 6 "$SRC"
    eq "14 relaunch: ... the row dispatching" "dispatching relaunch-successor-1 $TODAY" "$(succ_value)"
    rm -f "$NS/list-fail"
    successor relaunch-successor-1
    eq "14 relaunch: the re-run with the same topic exits 0" "0 session=relaunch_successor_1-""1a2b3c4d" "$SRC $SO"
    eq "14 relaunch: ... launching once more" 2 "$(grep -c '^niwa dispatch' "$NS/calls.log")"
    eq "14 relaunch: ... the row dispatched" "dispatched relaunch-successor-1 $TODAY" "$(succ_value)"
    eq "14 relaunch: ... one dispatching entry for the topic across both runs" 1 "$(entries_with "Run successor dispatching relaunch-successor-1")"
fi

# ---- 15. reconcile settles a pending successor row and names it -----------------------
# A manager run's successor launch is left dispatching (the launch failed
# with the listing unreadable, exit 6) and its session then shows in the
# stand-in's listing: the run's next reconcile pass settles the row
# dispatched and its report names it on a Successor pending: line. With the
# session gone, the next pass settles it stranded, with no line. A second
# run whose launch was left dispatching with no session listed gets a line
# naming the command to run again; that command with the topic it names
# launches once, exits 0 and leaves the row dispatched.
# rpass: a restart's reconcile, through the template's own path. From pick
# a hold takes the run to wait, and the moved tick takes it into reconcile_pass, a
# new visit (a visit already sealed would only say its report again), whose
# action runs the pass with the niwa stand-in, at most three times until it
# seals. The pass is run once more for its line, which a sealed visit says
# again: PRC its exit, PLINE its line, REP the report. The run is then ticked
# back to pick, so a dispatch after it runs from where the run was.
rpass() {
    local n=0 sd st
    : > "$T/work/.niwa/workspace.toml"
    [ "$(now_at)" = wait ] || [ "$(at --with-data '{"choice":"hold"}')" = wait ] \
        || bad "15: a hold takes the run to wait" "$(now_at) $(cat "$T/tick.err")"
    st=$(NIWA="$NS/niwa" at --with-data '{"event":"moved"}')
    while [ "$st" = reconcile_pass ] && [ $n -lt 3 ]; do st=$(NIWA="$NS/niwa" at); n=$((n + 1)); done
    [ "$st" = reconcile ] || bad "15: the moved tick takes the run through a reconcile" "$st $(cat "$T/tick.err")"
    sd=$(koto session dir "$S")
    PLINE=$(cd "$WD" && NIWA="$NS/niwa" bash "$PS/reconcile-pass.sh" --session "$S" --session-dir "$sd" 2> "$T/rp.err"); PRC=$?
    rm -f "$T/work/.niwa/workspace.toml"
    REP=$(cd "$WD" && bash "$PS/reconcile-report-get.sh" --session "$S" --md 2>&1 | day_fold)
    [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] \
        || bad "15: the run goes back to pick after the pass" "$(now_at) $(cat "$T/tick.err")"
}
pending_line() { printf '%s\n' "$REP" | sed -n 's/^Successor pending: //p'; }
# Case 15 is disabled until shirabe#2546 is fixed: under heavy runner load the
# reconcile pass can settle the row while the report it returns says nothing
# changed, which fails the case on pull requests that don't touch it. Both of
# its runs go through rpass, so both are disabled; every other case still runs.
ns_reset
if case_disabled 15 tsukumogami/shirabe#2546 "settle run: the reconcile pass can settle the row while its report says nothing changed"; then
    :
elif mrun settle owed; then
    : > "$NS/fail-next"; : > "$NS/blind-next"
    successor settle-successor-1
    eq "15: a launch left with the listing unreadable leaves the row dispatching" "6 dispatching settle-successor-1 $TODAY" "$SRC $(succ_value)"
    rm -f "$NS/list-fail"
    SN1=settle_successor_1-""1a2b3c4d
    printf '[{"name":"x","path":"/p","session_name":"%s"}]\n' "$SN1" > "$NS/sessions.json"
    rpass
    case "$PLINE" in "reconciled "*) ok "15: the pass seals, exit 0" ;; *) bad "15: the pass seals, exit 0" "$PRC [$PLINE] $(cat "$T/rp.err")" ;; esac
    eq "15: ... the listed dispatching row settled dispatched" "dispatched settle-successor-1 $TODAY" "$(succ_value)"
    eq "15: ... told as an entry" 1 "$(entries_with "Run successor dispatched settle-successor-1")"
    has_line "15: ... the move under Changed since then" "$REP" "the Run successor row settled: record said \`dispatching settle-successor-1 $TODAY\`, now \`dispatched settle-successor-1 $TODAY\`"
    eq "15: ... and a Successor pending: line naming dispatched and the listed session" \
        "the Run successor row reads \`dispatched settle-successor-1 $TODAY\`, session \`$SN1\` listed; a new successor can be dispatched once the row reads dispatch-failed or stranded" \
        "$(pending_line)"
    echo '[]' > "$NS/sessions.json"
    rpass
    case "$PLINE" in "reconciled "*) ok "15: with the session gone, the next pass seals" ;; *) bad "15: with the session gone, the next pass seals" "$PRC [$PLINE] $(cat "$T/rp.err")" ;; esac
    eq "15: ... the row settled stranded" "stranded settle-successor-1 $TODAY" "$(succ_value)"
    eq "15: ... told as an entry" 1 "$(entries_with "Run successor stranded settle-successor-1")"
    has_line "15: ... the move under Changed since then" "$REP" "now \`stranded settle-successor-1 $TODAY\`"
    eq "15: ... and no Successor pending: line" "" "$(pending_line)"
fi
ns_reset
if case_disabled 15 tsukumogami/shirabe#2546 "unconfirmed run: the reconcile pass can settle the row while its report says nothing changed"; then
    :
elif mrun unconfirmed owed; then
    : > "$NS/fail-next"; : > "$NS/blind-next"
    successor unconfirmed-successor-1
    eq "15 unconfirmed: the row is left dispatching" "6 dispatching unconfirmed-successor-1 $TODAY" "$SRC $(succ_value)"
    rm -f "$NS/list-fail"
    rpass
    case "$PLINE" in "reconciled "*) ok "15 unconfirmed: the pass seals" ;; *) bad "15 unconfirmed: the pass seals" "$PRC [$PLINE] $(cat "$T/rp.err")" ;; esac
    eq "15 unconfirmed: ... nothing written" "dispatching unconfirmed-successor-1 $TODAY" "$(succ_value)"
    eq "15 unconfirmed: ... the line names the command to run again" \
        "the Run successor row reads \`dispatching unconfirmed-successor-1 $TODAY\`, its launch unconfirmed; to finish it, run \`dispatch-worker.sh --session $S --successor\` again with successor_input.json naming \`unconfirmed-successor-1\`" \
        "$(pending_line)"
    TOPIC=$(pending_line | sed -n 's/.*successor_input.json naming `\([a-z0-9-]*\)`$/\1/p')
    successor "$TOPIC"
    eq "15 unconfirmed: the command with the topic it names exits 0" "0 session=unconfirmed_successor_1-""1a2b3c4d" "$SRC $SO"
    eq "15 unconfirmed: ... launching once" 2 "$(grep -c '^niwa dispatch' "$NS/calls.log")"
    eq "15 unconfirmed: ... the row dispatched" "dispatched unconfirmed-successor-1 $TODAY" "$(succ_value)"
fi

echo; echo "successor-handover engine: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
