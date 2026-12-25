#!/usr/bin/env bash
# successor-handover-scopes_engine_test.sh -- the successor
# hand-over's role rules at both scopes, a roadmap run and a discipline
# rotation, against real koto, the shipped coordinate.md and a niwa stand-in.
#
# Proves:
#  10. the other pairs, a discipline manager and a roadmap director, each
#      render their role on the brief's one role line and report it;
#  11. at each scope, a failed first launch (exit 4, dispatch-failed), the
#      role row changed by a person, and a second dispatch rendering the new
#      role;
#  12. at each scope, a start from the brief's tokens with --role manager
#      against a director's record is refused (role-mismatch, exit 2, the
#      record unchanged), and accepted with --role-change-by the reports-to
#      address and --role-change-source dispatcher.
#  16. at each scope, a brief whose input names a role is refused, and a run
#      with an unrecorded decision arrival refuses its successor (exit 13)
#      until the park is written.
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
# Usage: bash skills/coordinate/scripts/successor-handover-scopes_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/test-day.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/successor-handover-lib.sh"

# ---- 10. the other two pairs: a discipline manager (a roadmap director in 11) ------------
ns_reset
if drun ci-lint manager open; then
    P=$S
    successor ci-lint-successor-1
    eq "10 discipline manager: --successor exits 0" 0 "$SRC"
    WANT=$(dgoal ci-lint manager)
    eq "10 discipline manager: the brief's Goal line" "$WANT" "$(goal_line ci-lint-successor-1)"
    eq "10 discipline manager: the invocation line is the brief's only line naming manager or director" "$WANT" \
        "$(grep -inwE 'managers?|directors?' "$BRIEFS/ci-lint-successor-1.md" | sed 's/^[0-9]*://')"
    if needs_takeover "10 discipline manager: the takeover"; then succeeds "10 discipline manager" ci-lint-successor-1 "$P" manager; fi
fi

# ---- 11. a role row changed between a failed and a second dispatch -----------------------
# At each scope a run recorded manager: the first launch fails (exit 4,
# dispatch-failed), the person changes the role row to director, and a second
# dispatch under a new topic renders --role director. The roadmap run's
# second successor is the roadmap director pair: its brief has one role line,
# and its successor reports director.
for sc in discipline roadmap; do
    ns_reset
    if [ "$sc" = discipline ]; then
        drun ci-rerole manager open || continue
        n=ci-rerole
    else
        mrun rerole owed || continue
        n=rerole
    fi
    P=$S
    : > "$NS/fail-next"
    successor "$n-successor-1"
    eq "11 $sc: a failed launch exits 4" 4 "$SRC"
    eq "11 $sc: ... the successor row reads dispatch-failed" "dispatch-failed $n-successor-1 $TODAY" "$(succ_value)"
    case "$(goal_line "$n-successor-1")" in *"--role manager\` in acme/widgets.") ok "11 $sc: ... its brief rendered --role manager" ;;
        *) bad "11 $sc: ... its brief rendered --role manager" "$(goal_line "$n-successor-1")" ;; esac
    write_as_agent state-stored-set.sh --run role director --by "the human" --intervention person
    eq "11 $sc: the person changes the role row to director" "0 director" "$? $(run_rows | jq -r '[.[] | select(.key == "role") | .value][0]')"
    successor "$n-successor-2"
    eq "11 $sc: a second dispatch under a new topic exits 0" 0 "$SRC"
    case "$(goal_line "$n-successor-2")" in *"--role director\` in acme/widgets.") ok "11 $sc: ... rendering --role director" ;;
        *) bad "11 $sc: ... rendering --role director" "$(goal_line "$n-successor-2")" ;; esac
    eq "11 $sc: ... and the row reads dispatched" "dispatched $n-successor-2 $TODAY" "$(succ_value)"
    if [ "$sc" = roadmap ]; then
        WANT="Run \`/shirabe:coordinate docs/roadmaps/ROADMAP-rerole.md --role director\` in acme/widgets."
        eq "10 roadmap director: the brief's Goal line" "$WANT" "$(goal_line rerole-successor-2)"
        eq "10 roadmap director: the invocation line is the brief's only line naming manager or director" "$WANT" \
            "$(grep -inwE 'managers?|directors?' "$BRIEFS/rerole-successor-2.md" | sed 's/^[0-9]*://')"
        if needs_takeover "10 roadmap director: the takeover"; then succeeds "10 roadmap director" rerole-successor-2 "$P" director; fi
    fi
done

# ---- 12. the opener's role check at both scopes -----------------------------------------
# A start from the successor brief's tokens but --role manager against a
# record holding director is refused, the record unchanged; the same start
# with the change flags naming the record's reports-to address is accepted.
if needs_takeover "12: the role check on a takeover"; then
    for sc in discipline roadmap; do
        ns_reset
        if [ "$sc" = discipline ]; then
            drun ci-mismatch director open || continue
            n=ci-mismatch
        else
            MRUN_ROLE=director mrun mismatch owed || continue
            n=mismatch
        fi
        P=$S
        # The run reports to a session now, the address a change from above
        # names.
        write_as_agent state-stored-set.sh --run reports-to "the human at hub-a" --inferred "Report to hub-a: the human named it, not in a brief" --by "the human"
        eq "12 $sc: the reports-to row names hub-a" "0 the human at hub-a" "$? $(run_rows | jq -r '[.[] | select(.key == "reports-to") | .value][0]')"
        successor "$n-successor-1"
        eq "12 $sc: the successor is dispatched" 0 "$SRC"
        MM=$(brief_args "$n-successor-1" | jq -c 'map(if . == "director" then "manager" else . end)')
        REC_BEFORE=$(live_body)
        opener_args "$MM" "$B_ID" --dispatched-by "$P"
        eq "12 $sc: --role manager against director exits 2" 2 "$ORC"
        eq "12 $sc: ... printing outcome=refused and reason=role-mismatch" "refused role-mismatch" "$(line outcome) $(line reason)"
        S=$P WD=$T/work
        eq "12 $sc: ... the record unchanged" "$REC_BEFORE" "$(live_body)"
        opener_args "$(jq -c '. + ["--role-change-by", "hub-a", "--role-change-source", "dispatcher"]' <<< "$MM")" "$B_ID" --dispatched-by "$P"
        eq "12 $sc: with --role-change-by the reports-to address the start is accepted" "0 continued" "$ORC $(line outcome)"
        eq "12 $sc: ... and prints role_changed_from=director" director "$(line role_changed_from)"
    done
fi

# ---- 16. a successor brief names no role, and waits on an unrecorded arrival --------------
# At each scope a successor input with no role word renders a brief whose
# one line naming a role is its invocation line, and the same input with
# `ask the director first` in its goal is refused, exit 1 naming goal, with
# nothing changed. A manager run held at decision_raise, MV1's entry opened
# and its park not written, refuses its successor with code 13 naming
# --kind decision and changes nothing; once the park is written and the run
# ticks on to wait, the same topic dispatches.
role_lines() { grep -ciwE 'managers?|directors?' "$BRIEFS/$1.md"; }
succ_input_goal() { # succ_input_goal <topic> <goal suffix>: succ_input with the goal extended
    succ_input "$1"
    jq -c --arg g "$2" '.goal += $g' "$T/succ.json" > "$T/succ2.json"
    (cd "$WD" && koto context add "$S" successor_input.json --from-file "$T/succ2.json" > /dev/null)
}
successor_goal() { # successor_goal <topic> <goal suffix>: the mode with that input
    succ_input_goal "$1" "$2"
    : > "$T/work/.niwa/workspace.toml"
    SO=$(cd "$WD" && PATH="$NS:$PATH" NIWA="$NS/niwa" NS_RUN="$S" bash "$PS/dispatch-worker.sh" --session "$S" --successor 2> "$T/succ.err"); SRC=$?
    SE=$(cat "$T/succ.err")
    rm -f "$T/work/.niwa/workspace.toml"
}
ns_reset
if mrun noroles owed; then
    SH0=$(shape)
    successor_goal noroles-successor-1 " ask the director first"
    eq "16 roadmap: ask the director first is refused, exit 1" 1 "$SRC"
    has_line "16 roadmap: ... naming goal" "$SE" "refused: goal: a successor brief names its role only on its invocation line"
    unchanged "16 roadmap" "$SH0"
    successor noroles-successor-1
    eq "16 roadmap: with no role word it dispatches" "0 dispatched noroles-successor-1 $TODAY" "$SRC $(succ_value)"
    eq "16 roadmap: ... its brief has one line naming a role" 1 "$(role_lines noroles-successor-1)"
    has_line "16 roadmap: ... the invocation line" "$(grep -iwE 'managers?|directors?' "$BRIEFS/noroles-successor-1.md")" 'Run `/shirabe:coordinate '
fi
ns_reset
if drun ci-noroles director open; then
    SH0=$(shape)
    successor_goal ci-noroles-successor-1 " ask the director first"
    eq "16 discipline: ask the director first is refused, exit 1" 1 "$SRC"
    has_line "16 discipline: ... naming goal" "$SE" "refused: goal: a successor brief names its role only on its invocation line"
    unchanged "16 discipline" "$SH0"
    successor ci-noroles-successor-1
    eq "16 discipline: with no role word it dispatches" "0 dispatched ci-noroles-successor-1 $TODAY" "$SRC $(succ_value)"
    eq "16 discipline: ... its brief has one line naming a role" 1 "$(role_lines ci-noroles-successor-1)"
    eq "16 discipline: ... the invocation line" "$(dgoal ci-noroles director)" "$(grep -iwE 'managers?|directors?' "$BRIEFS/ci-noroles-successor-1.md")"
fi
ns_reset
if mrun arrival raising; then
    SH0=$(shape)
    successor arrival-successor-1
    eq "16 arrival: an unrecorded park exits 13" 13 "$SRC"
    has_line "16 arrival: ... naming the rule" "$SE" "a decision arrival is unrecorded (unrecorded-raise)"
    has_line "16 arrival: ... and the park's write" "$SE" "--kind decision"
    unchanged "16 arrival" "$SH0"
    if write_as_agent state-stored-set.sh --work MV1 --kind decision --who "decision 1" --next "dispatch it with the answer" &&
        [ "$(at --with-data '{"raised":"raised"}')" = decision_take ] &&
        write_as_agent state-decision.sh --take &&
        [ "$(at --with-data '{"taken":"taken"}')" = decision_verdict ] &&
        q_own "$WD" "$S" "MV1: list installed plugins only, or every known one?" "mv1-list" \
            "installed -- what the user has" "known -- every plugin the registry names" &&
        write_as_agent state-decision.sh --identity "$QI" &&
        write_as_agent state-decision.sh --escalate --grounds changes-scope --attempt "$QA" --reason "the users asked for their own list" &&
        [ "$(at --with-data '{"verdict":"escalate","rationale":"a scope call"}')" = escalate_send ] &&
        write_as_agent state-decision.sh --sent --route message &&
        [ "$(at --with-data '{"sent":"sent"}')" = pick ] &&
        [ "$(at --with-data '{"choice":"hold"}')" = wait ]; then
        ok "16 arrival: the park is written and the run reaches wait"
        successor arrival-successor-1
        eq "16 arrival: ... then the same topic dispatches" "0 dispatched arrival-successor-1 $TODAY" "$SRC $(succ_value)"
        eq "16 arrival: ... printing its session" "session=arrival_successor_1-""1a2b3c4d" "$SO"
    else
        bad "16 arrival: the park is written and the run reaches wait" "$(cat "$T/w.err" "$T/tick.err" "$T/q.err")"
    fi
fi

echo; echo "successor-handover-scopes engine: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
