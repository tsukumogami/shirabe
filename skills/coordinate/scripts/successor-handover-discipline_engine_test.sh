#!/usr/bin/env bash
# successor-handover-discipline_engine_test.sh -- a discipline
# rotation hands over to a successor with dispatch-worker.sh --successor,
# against real koto, the shipped coordinate.md and a niwa stand-in.
#
# Proves, on rotations opened as --discipline <name> --host acme/widgets
# inside their window:
#   7. a director's run: the mode exits 0 though its input gave no
#      entry_args or repo; the brief's Goal line and niwa's prompt carry
#      `/shirabe:coordinate --discipline ci-health --host acme/widgets --role
#      director`, the brief's one line naming a role, and the row reads
#      dispatched; the successor started from the brief's tokens with
#      --dispatched-by prints outcome=continued and predecessor=<run>, shares
#      the chain start, holds role director and no successor row, and its
#      Record: line names acme/widgets and ends `Role: director.`;
#   8. the mode exits 0 with a dispatched row when pick lists no open issue,
#      when the only one is paused, and when it is parked on a decision; a
#      worker dispatch of the paused issue still exits 10, leaving the
#      record, legs/, briefs and niwa's log as they were;
#   9. no role row, a log run-facts can't read (exit 2) and a run with no
#      found record yet (exit 1) each exit 1 and leave the same as they were;
#  13. a director's rotation dispatches its successor and its window then ends:
#      the start from the brief's tokens opens the next rotation, and the
#      carried successor row is cleared only when the start named the run
#      that set it with --dispatched-by, and kept otherwise;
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
# Usage: bash skills/coordinate/scripts/successor-handover-discipline_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/test-day.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/successor-handover-lib.sh"

# ---- 7. a discipline director hands over inside its rotation's window ---------------------
ns_reset
if drun ci-health director open; then
    D=$S
    eq "7: run-facts reads the discipline and host" "discipline ci-health acme/widgets" \
        "$(cd "$WD" && bash "$PS/coord-log.sh" run-facts --session "$D" | jq -r '"\(.scope) \(.name) \(.repo)"')"
    eq "7: the run's compat reads the table's current compat" "$(jq -r .compat "$PR/skills/coordinate/koto-templates/coordinate.compat.json")" \
        "$(cd "$WD" && bash "$PS/coord-log.sh" compat --session "$D" 2>/dev/null | cut -d' ' -f1)"
    successor ci-health-successor-1
    eq "7: --successor exits 0" 0 "$SRC"
    eq "7: ... and prints session=<name>" "session=ci_health_successor_1-""1a2b3c4d" "$SO"
    WANT=$(dgoal ci-health director)
    eq "7: the brief's Goal line" "$WANT" "$(goal_line ci-health-successor-1)"
    eq "7: the prompt niwa was given starts with the invocation" \
        '/shirabe:coordinate --discipline ci-health --host acme/widgets --role director' "$(head -1 "$NS/prompt" 2>/dev/null)"
    eq "7: the successor row reads dispatched" "dispatched ci-health-successor-1 $TODAY" "$(succ_value)"
    eq "7: the invocation line is the brief's only line naming manager or director" "$WANT" \
        "$(grep -inwE 'managers?|directors?' "$BRIEFS/ci-health-successor-1.md" | sed 's/^[0-9]*://')"
    if needs_takeover "7: the discipline successor takes the rotation over"; then
        succeeds "7" ci-health-successor-1 "$D" director
        eq "7: the successor's Run section holds role director and no successor row" "director []" \
            "$(run_rows "$SB" "$T/work2" | jq -r '[([.[] | select(.key == "role") | .value][0]), ([.[] | select(.key == "successor")] | tojson)] | join(" ")')"
        CA=$(cd "$T/work" && bash "$PS/coord-log.sh" chain-start --session "$D")
        CB=$(cd "$T/work2" && bash "$PS/coord-log.sh" chain-start --session "$SB")
        if [ -n "$CA" ] && [ "$CA" = "$CB" ]; then ok "7: both runs' chain-start reads the same ($CA)"; else bad "7: both runs' chain-start reads the same" "[$CA] [$CB]"; fi
    fi
fi

# ---- 8. a discipline run with no open issue, a paused one, a parked one ------------------
for c in ci-noopen:noopen ci-paused:paused ci-parked:parked; do
    name=${c%%:*} kind=${c#*:}
    ns_reset
    drun "$name" director "$kind" || continue
    if [ "$kind" = paused ]; then
        BEFORE=$(shape)
        brief issue-12 "#12" work-on "#12" executing > "$T/wb.json"
        printf 'issue-12' > "$T/topic"
        printf '{"verdict":"ok","topic":"issue-12"}' > "$T/sealed"
        (cd "$WD" && koto context add "$S" brief_input.json --from-file "$T/wb.json" > /dev/null &&
            koto context add "$S" dispatch_topic --from-file "$T/topic" > /dev/null &&
            koto context add "$S" coord/dispatch_check.json --from-file "$T/sealed" > /dev/null)
        : > "$T/work/.niwa/workspace.toml"
        (cd "$WD" && PATH="$NS:$PATH" NIWA="$NS/niwa" NS_RUN="$S" bash "$PS/dispatch-worker.sh" --session "$S" > /dev/null 2> "$T/wk.err"); WRC=$?
        rm -f "$T/work/.niwa/workspace.toml"
        eq "8 pause: a worker dispatch of #12 exits 10" 10 "$WRC"
        case "$(cat "$T/wk.err")" in *"pause s"[0-9]*" holds this unit"*) ok "8 pause: ... naming the pause" ;; *) bad "8 pause: ... naming the pause" "$(cat "$T/wk.err")" ;; esac
        unchanged "8 pause" "$BEFORE"
        eq "8 pause: ... and no successor row" "[]" "$(succ_row)"
    fi
    successor "$name-successor-1"
    eq "8 $name: --successor exits 0" 0 "$SRC"
    case "$SO" in "session=$(printf '%s' "$name" | tr '-' '_')_successor_1-1a2b3c4d") ok "8 $name: ... and prints session=<name>" ;; *) bad "8 $name: ... and prints session=<name>" "$SO $SE" ;; esac
    eq "8 $name: one successor row, dispatched" "dispatched $name-successor-1 $TODAY" "$(succ_value)"
    eq "8 $name: the brief's Goal line" "$(dgoal "$name" director)" "$(goal_line "$name-successor-1")"
done

# ---- 9. a discipline run with no role row, and one whose facts can't be read -------------
ns_reset
if drun ci-norole director open; then
    live_body > "$T/rec.json"
    jq -c 'del(.written) | .run |= map(select(.key != "role"))' "$T/rec.json" > "$T/rec2.json"
    (cd "$WD" && session_seed "$S" "$(cat "$T/rec2.json")" "$(jq -r .written "$T/rec.json")") || bad "9: the role row is dropped" ""
    BEFORE=$(shape)
    successor ci-norole-successor-1
    eq "9 no role: --successor exits 1" 1 "$SRC"
    case "$SE" in *"state-stored-set.sh --session $S --run role"*) ok "9 no role: ... naming state-stored-set.sh --session <run> --run role" ;;
        *) bad "9 no role: ... naming state-stored-set.sh --session <run> --run role" "$SE" ;; esac
    unchanged "9 no role" "$BEFORE"
    eq "9 no role: ... and no successor row" "[]" "$(succ_row)"
    # The run's log can't be read: run-facts exits 2.
    LOGF=$(logf)
    chmod 000 "$LOGF"
    (cd "$WD" && bash "$PS/coord-log.sh" run-facts --session "$S" > /dev/null 2>&1); FRC=$?
    successor ci-norole-successor-2
    chmod 644 "$LOGF"
    eq "9 unreadable: run-facts exits 2" 2 "$FRC"
    eq "9 unreadable: --successor exits 1" 1 "$SRC"
    unchanged "9 unreadable" "$BEFORE"
fi
# A run whose find hasn't run yet holds no found record: run-facts exits 1.
ns_reset
export CLAUDE_CODE_SESSION_ID=$A_ID
WD=$T/work
jq -nc '["--discipline", "ci-unfound", "--host", "acme/widgets", "--role", "director"]' > "$T/args.json"
OPEN_OUT=$(cd "$WD" && bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2> "$T/open.err")
S=$(printf '%s\n' "$OPEN_OUT" | sed -n 's/^session=//p')
if [ -n "$S" ]; then
    (cd "$WD" && bash "$PS/coord-log.sh" run-facts --session "$S" > /dev/null 2>&1)
    eq "9 unfound: run-facts exits 1" 1 "$?"
    BEFORE=$(shape)
    successor ci-unfound-successor-1
    eq "9 unfound: --successor exits 1" 1 "$SRC"
    unchanged "9 unfound" "$BEFORE"
else
    bad "9 unfound: the run opens" "$OPEN_OUT $(cat "$T/open.err")"
fi

# ---- 13. a discipline successor started after its rotation's window -----------------------
# A director's rotation dispatches its successor, and its window ends
# yesterday. The successor started from the brief's tokens opens the next
# rotation rather than taking the ended one over, and predecessor_carry's
# state-open.sh --carry carries the record and the role director. The carried
# successor row is cleared only when the new run's koto/links/dispatched-by/
# names the run that set it: a start with --dispatched-by naming the
# predecessor clears it; a start with no --dispatched-by (the next rotation
# opened by hand), or one naming another run, keeps it as it stood.
OTHER=${D:-}
for c in ci-after-clear:clear ci-after-hand:hand ci-after-other:other; do
    name=${c%%:*} kind=${c#*:}
    [ "$kind" != other ] || [ -n "$OTHER" ] || { bad "13 other: an earlier case's run to name" "case 7 opened none"; continue; }
    ns_reset
    drun "$name" director open || continue
    P=$S
    successor "$name-successor-1"
    eq "13 $kind: the successor is dispatched" "0 dispatched $name-successor-1 $TODAY" "$SRC $(succ_value)"
    ROW=$(succ_row | jq -c 'map({value, set_by})')
    end_window "$P"
    eq "13 $kind: the rotation's window ended yesterday" "0 $(day -1)" "$? $( (cd "$T/work" && koto context get "$P" record/rotation) | jq -r .end)"
    case "$kind" in
        clear) opener_from "$name-successor-1" "$B_ID" --dispatched-by "$P"; ID=$B_ID ;;
        hand) opener_from "$name-successor-1" "$C_ID"; ID=$C_ID ;;
        other) opener_from "$name-successor-1" "$C_ID" --dispatched-by "$OTHER"; ID=$C_ID ;;
    esac
    SN=$(line session)
    if [ "$ORC" != 0 ] || [ -z "$SN" ] || [ "$SN" = "$P" ] || [ -n "$(line outcome)" ]; then
        bad "13 $kind: the start opens the next rotation, a new run" "$ORC [$OUT] $(cat "$T/open.err")"
        continue
    fi
    ok "13 $kind: the start opens the next rotation, a new run"
    eq "13 $kind: ... printing role=director" director "$(line role)"
    S=$SN WD=$T/work2
    LINKS=$( (cd "$WD" && koto context list "$SN" --prefix koto/links/dispatched-by/) | jq -r 'map(ltrimstr("koto/links/dispatched-by/")) | join(" ")')
    case "$kind" in
        clear) eq "13 clear: the new run has no dispatched-by link, its predecessor having no route" "" "$LINKS"
               eq "13 clear: ... and is joined to the predecessor through chain/parent" "$P" "$( (cd "$WD" && koto context get "$SN" chain/parent))" ;;
        hand) eq "13 hand: the new run has no dispatched-by link" "" "$LINKS" ;;
        other) eq "13 other: the new run's dispatched-by link names another run" "$OTHER" "$LINKS" ;;
    esac
    eq "13 $kind: its find leads to predecessor_carry" predecessor_carry "$(at)"
    CLAUDE_CODE_SESSION_ID=$ID write_as_agent state-open.sh --carry --role director
    eq "13 $kind: state-open.sh --carry exits 0 printing carried=<predecessor>" "0 $P" "$? $(sed -n 's/^carried=//p' "$T/w.out")"
    if [ "$kind" = clear ]; then
        CLAUDE_CODE_SESSION_ID=$ID write_as_agent state-open.sh --carry --role director
        eq "13 clear: the carry run again reads as carried, the row still gone" "0 $P []" "$? $(sed -n 's/^carried=//p' "$T/w.out") $(succ_row "$SN" "$WD")"
    fi
    eq "13 $kind: ... and the carry reaches reconcile" reconcile "$(at --with-data '{"carry":"carried"}')"
    eq "13 $kind: the next rotation names the predecessor" "$P" "$( (cd "$WD" && koto context get "$SN" record/rotation) | jq -r .predecessor)"
    eq "13 $kind: ... and holds role director" director "$(run_rows "$SN" "$WD" | jq -r '[.[] | select(.key == "role") | .value][0] // "none"')"
    if [ "$kind" = clear ]; then
        eq "13 clear: the carried successor row is cleared" "[]" "$(succ_row "$SN" "$WD")"
        eq "13 clear: ... told as an entry" 1 "$( (cd "$WD" && bash "$PS/state-entry.sh" --session "$SN" --list 2>/dev/null) \
            | day_fold | jq --arg v "dispatched $name-successor-1 $TODAY" '[.[] | select(.text | startswith("Run successor \($v) cleared by"))] | length')"
    else
        eq "13 $kind: the carried successor row is kept, its value and Set by unchanged" "$ROW" "$(succ_row "$SN" "$WD" | jq -c 'map({value, set_by})')"
    fi
    REC=$(first_record "$SN")
    case "$REC" in
        *"\`$SN\`"*"\`acme/widgets\`"*"Role: director.") ok "13 $kind: the next rotation's first Record: line names it and ends Role: director." ;;
        *) bad "13 $kind: the next rotation's first Record: line names it and ends Role: director." "$REC" ;;
    esac
done

echo; echo "successor-handover-discipline engine: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
