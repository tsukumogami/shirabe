# successor-handover-lib.sh -- the shared setup of the four successor-handover
# engine suites: the harness, the synthetic sessions, the successor's own
# directory, the niwa stand-in, and the helpers that open a run and hand it
# over. Not shipped behaviour.
#
# The four run side by side under scripts/check-skill.sh, and the case numbers
# run across all of them:
#   successor-handover_engine_test.sh             1 to 6, 14, 15 (a roadmap)
#   successor-handover-discipline_engine_test.sh  7 to 9, 13 (a discipline)
#   successor-handover-scopes_engine_test.sh      10 to 12, 16 (both scopes)
#   successor-handover-end_engine_test.sh         17 (how the predecessor ends)
# A case that names another case's run stays in that case's suite.
#
# Sourced at a suite's top level, after koto-test-guard.sh and test-day.sh and
# with HERE set to skills/coordinate/scripts. A suite without koto, jq or git
# ends here, as coordinate-engine-lib.sh says.
. "$HERE/testdata/coordinate-engine-lib.sh"
. "$HERE/testdata/takeover-flags.sh"
case "$(koto session dir probe)" in "$T"/*|"$KOTO_TEST_GUARD_DIR"/*) ;; *) echo "FAIL: the koto store is outside the scratch directory"; exit 1 ;; esac

# Synthetic Claude session ids, built here so no id-shaped literal ships: A
# drives every predecessor, B starts the successor, C is a third session.
A_ID=$(printf '%s-0000-4000-8000-%012d' aaaaaaaa 1)
B_ID=$(printf '%s-0000-4000-8000-%012d' bbbbbbbb 2)
C_ID=$(printf '%s-0000-4000-8000-%012d' cccccccc 3)
export DC_CLAUDE_HOME="$T/claude"
for j in b:"$B_ID" c:"$C_ID"; do
    mkdir -p "$DC_CLAUDE_HOME/jobs/job-${j%%:*}"
    jq -n --arg s "${j#*:}" --arg n "coord-${j%%:*}" '{sessionId: $s, name: $n, state: "working"}' > "$DC_CLAUDE_HOME/jobs/job-${j%%:*}/state.json"
done
# The successor starts from a directory of its own, shaped like work/.
mkdir -p "$T/work2/.niwa" "$T/work2/.claude"
(cd "$T/work2" && git init -q && git remote add origin https://github.com/acme/widgets.git)
cp "$T/work/.niwa/instance.json" "$T/work2/.niwa/"; cp "$T/work/.claude/settings.json" "$T/work2/.claude/"
BRIEFS="$T/work/.niwa/dispatch-briefs"
TODAY=$SHIRABE_TEST_DAY

# The niwa stand-in. `dispatch --help` lists the flags the launch reads;
# `list --json` prints the sessions launched so far; a launch logs its
# arguments to calls.log, keeps its prompt, and keeps the Run section the
# predecessor's record holds at that moment (NS_RUN names the run), then
# prints the `session name:` line niwa prints and lists the session. A case
# fails the next launch with NS/fail-next, and with NS/blind-next beside it
# the listing fails from that launch on, while NS/list-fail exists.
NS="$T/niwa-succ"
mkdir -p "$NS"
cat > "$NS/niwa" <<'EOF'
#!/usr/bin/env bash
case "${1-}" in
    list) [ ! -f "$NS/list-fail" ] || exit 1
          cat "$NS/sessions.json" 2>/dev/null || echo '[]' ;;
    # The fresh read a successor's `grant: own` dispatch makes (posture-read.sh
    # finds niwa on PATH, so the dispatch puts $NS first): a coordinator niwa
    # didn't dispatch, so the successor is passed no named authority.
    authority) printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}' ;;
    dispatch)
        if [ "${2-}" = --help ]; then
            printf 'Flags:\n      --brief string\n      --detach\n      --grant strings\n      --name string\n      --parent-from string\n      --skill string\n'
            exit 0
        fi
        shift
        printf 'niwa dispatch' >> "$NS/calls.log"
        for a in "$@"; do printf ' [%s]' "$a" >> "$NS/calls.log"; done
        echo >> "$NS/calls.log"
        printf '%s\n' "$1" > "$NS/prompt"
        # One failed launch, when the case leaves NS/fail-next: nothing listed.
        # With NS/blind-next beside it, the listing fails from then on too,
        # until the case removes NS/list-fail.
        if [ -f "$NS/fail-next" ]; then
            rm -f "$NS/fail-next"
            [ ! -f "$NS/blind-next" ] || mv "$NS/blind-next" "$NS/list-fail"
            echo "niwa: launch failed" >&2; exit 1
        fi
        bash "$PS/state-read.sh" --session "$NS_RUN" --run > "$NS/run-at-call.json" 2> "$NS/run-at-call.err"
        name=""
        while [ $# -gt 0 ]; do [ "$1" = --name ] && name=$2; shift; done
        n="$(printf '%s' "$name" | tr 'A-Z-' 'a-z_' | cut -c1-40)-1a2b3c4d"
        jq -c --arg n "$n" '. + [{name: "x", path: "/p", session_name: $n}]' "$NS/sessions.json" > "$NS/s.tmp" && mv "$NS/s.tmp" "$NS/sessions.json"
        # NS_HID, when a case sets it, is the harness id niwa names, which
        # the dispatch keeps as coord/successor_id; else a `0` it keeps none of.
        printf 'Dispatched session %s\n  instance: /p\n  session name: %s\n' "${NS_HID:-0}" "$n"
        ;;
    *) exit 64 ;;
esac
EOF
chmod +x "$NS/niwa"
export NS PS
ns_reset() { echo '[]' > "$NS/sessions.json"; : > "$NS/calls.log"; rm -f "$NS/prompt" "$NS/run-at-call.json" "$NS/fail-next" "$NS/blind-next" "$NS/list-fail"; }

# milestone_roadmap <name> <status>: a milestone roadmap with one milestone,
# MV1, at <status>, on main and in work/.
milestone_roadmap() {
    local t
    t=$(printf -- '---\nschema: roadmap/v2\nstatus: Active\n---\n\n# ROADMAP: %s\n\n## Features\n\n### MV1: the plugin list\n\n**Outcome:** A maintainer lists the plugins they installed.\n\n**Evidence:**\n- A reviewer runs `widgets list` and sees three names.\n\n**Left open:** None\n\n**Issue:** acme/widgets#101\n**Dependencies:** None\n**Status:** %s\n\n## Progress\n\n- 2026-10-01: MV1 started\n' "$1" "$2")
    db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-\($n).md"] = $t' --arg n "$1" --arg t "$t"
    mkdir -p "$T/work/docs/roadmaps"
    printf '%s' "$t" > "$T/work/docs/roadmaps/ROADMAP-$1.md"
}
# The predecessor's Run rows, its role row left for state-stored-set.sh.
RUN_ROWS='[{"key":"arguments","value":"--roadmap","set_by":"the human","set":"2026-10-07T10:00Z"},
 {"key":"cap","value":"2","set_by":"the human","set":"2026-10-07T10:00Z"},
 {"key":"coordinator","value":"coord-a","set_by":"coord-a","set":"2026-10-07T10:00Z"},
 {"key":"reports-to","value":"the human","set_by":"the human","set":"2026-10-07T10:00Z"}]'

# mrun <name> <owed|done|paused|parked|raising>: a manager run of a
# one-milestone roadmap opened by A, its role row written, MV1 owing its
# verdict (owed), at Done (done), held by a pause (paused) or parked on a
# decision (parked), and held at wait; or (raising) held at decision_raise
# with MV1's entry opened and its park not yet written. Sets S and WD; returns non-zero when it doesn't get there.
mrun() {
    export CLAUDE_CODE_SESSION_ID=$A_ID
    if [ "$2" = done ]; then milestone_roadmap "$1" Done; else milestone_roadmap "$1" "In progress"; fi
    RAW_RECORD=1 seed_record "$1" "$(record_json roadmap "$1" | jq -c --argjson r "$RUN_ROWS" '.run = $r')"
    OPEN_ROLE=${MRUN_ROLE:-manager} open_run "$1" || { bad "$1: the run opens" "$(cat "$T/open.err")"; return 1; }
    [ "$(at)" = reconcile ] || { bad "$1: the run reaches reconcile" "$(cat "$T/tick.err")"; return 1; }
    write_as_agent state-stored-set.sh --run role "${MRUN_ROLE:-manager}" --by "the human" || { bad "$1: the role row is written" "$(cat "$T/w.err")"; return 1; }
    case "$2" in
        owed) write_as_agent roadmap-status.sh --unit MV1 || { bad "$1: MV1's verdict is owed" "$(cat "$T/w.err")"; return 1; } ;;
        paused) write_as_agent state-stored-set.sh --standing pause --on MV1 --until lifted --what "hold MV1" --owner "the human" \
                    || { bad "$1: MV1 is paused" "$(cat "$T/w.err")"; return 1; } ;;
    esac
    if [ "$2" = done ]; then
        # Every milestone done, pick's facts list no open unit and the run
        # goes on to close its roadmap, where it is held.
        [ "$(at --with-data '{"reconciled":"reported"}')" = roadmap_close_step ] \
            || { bad "$1: the run reaches roadmap_close_step" "$(cat "$T/tick.err")"; return 1; }
        eq "3 $1: pick's facts list no open unit" 0 "$(pickf | jq '[.units[] | select(.done | not)] | length')"
        return 0
    fi
    [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] || { bad "$1: the run reaches pick" "$(cat "$T/tick.err")"; return 1; }
    if [ "$2" = raising ]; then
        # Held at decision_raise: the park's entry opened, its Work row not
        # yet written, so the raise is unrecorded.
        [ "$(at --with-data '{"choice":"await_decision","unit":"MV1","rationale":"its framing is the human'"'"'s call"}')" = decision_raise ] &&
            write_as_agent state-decision.sh --open --question "MV1: list installed plugins only, or every known one?" \
                --option "installed -- what the user has" --option "known -- every plugin the registry names" --source self &&
            [ "$(at --with-data '{"raised":"raised"}')" = decision_raise ] \
            || { bad "$1: MV1's park is raised and unrecorded" "$(cat "$T/w.err" "$T/tick.err")"; return 1; }
        return 0
    fi
    if [ "$2" = parked ]; then
        [ "$(at --with-data '{"choice":"await_decision","unit":"MV1","rationale":"its framing is the human'"'"'s call"}')" = decision_raise ] &&
            write_as_agent state-decision.sh --open --question "MV1: list installed plugins only, or every known one?" \
                --option "installed -- what the user has" --option "known -- every plugin the registry names" --source self &&
            [ "$(at --with-data '{"raised":"raised"}')" = decision_raise ] &&
            write_as_agent state-stored-set.sh --work MV1 --kind decision --who "decision 1" --next "dispatch it with the answer" &&
            [ "$(at --with-data '{"raised":"raised"}')" = decision_take ] &&
            write_as_agent state-decision.sh --take &&
            [ "$(at --with-data '{"taken":"taken"}')" = decision_verdict ] &&
            q_own "$WD" "$S" "MV1: list installed plugins only, or every known one?" "mv1-list" \
                "installed -- what the user has" "known -- every plugin the registry names" &&
            write_as_agent state-decision.sh --identity "$QI" &&
            write_as_agent state-decision.sh --escalate --grounds changes-scope --attempt "$QA" --reason "the users asked for their own list" &&
            [ "$(at --with-data '{"verdict":"escalate","rationale":"a scope call"}')" = escalate_send ] &&
            write_as_agent state-decision.sh --sent --route message &&
            [ "$(at --with-data '{"sent":"sent"}')" = pick ] \
            || { bad "$1: MV1 is parked on decision 1" "$(cat "$T/w.err" "$T/tick.err" "$T/q.err")"; return 1; }
    fi
    [ "$(at --with-data '{"choice":"hold"}')" = wait ] || { bad "$1: the run reaches wait" "$(cat "$T/tick.err")"; return 1; }
}

# succ_input <topic>: the successor input a coordinator writes, naming no
# role, entry_args or repo, added to the run's context.
succ_input() {
    jq -nc --arg t "$1" '{topic: $t, authority: "You are working for the owner on acme/widgets.",
        goal: "Continue this roadmap from where its record stands.",
        checkpoints: ["The run is taken over and its first reconcile is reported."],
        acceptance: ["The first report names this run."]}' > "$T/succ.json"
    (cd "$WD" && koto context add "$S" successor_input.json --from-file "$T/succ.json" > /dev/null)
}
# successor <topic>: the mode, as the coordinator runs it from wait; SO its
# stdout, SE its stderr, SRC its exit.
successor() {
    succ_input "$1"
    : > "$T/work/.niwa/workspace.toml"
    SO=$(cd "$WD" && PATH="$NS:$PATH" NIWA="$NS/niwa" NS_RUN="$S" bash "$PS/dispatch-worker.sh" --session "$S" --successor 2> "$T/succ.err"); SRC=$?
    SE=$(cat "$T/succ.err")
    rm -f "$T/work/.niwa/workspace.toml"
}
# worker <unit>: a worker dispatch of <unit>, at dispatch as the agent runs
# it; WO, WE, WRC.
worker() {
    brief mv1 "$1" deliver mv1 executing > "$T/wb.json"
    printf 'mv1' > "$T/topic"
    printf '{"verdict":"ok","topic":"mv1"}' > "$T/sealed"
    (cd "$WD" && koto context add "$S" brief_input.json --from-file "$T/wb.json" > /dev/null &&
        koto context add "$S" dispatch_topic --from-file "$T/topic" > /dev/null &&
        koto context add "$S" coord/dispatch_check.json --from-file "$T/sealed" > /dev/null)
    : > "$T/work/.niwa/workspace.toml"
    WO=$(cd "$WD" && PATH="$NS:$PATH" NIWA="$NS/niwa" NS_RUN="$S" bash "$PS/dispatch-worker.sh" --session "$S" 2> "$T/wk.err"); WRC=$?
    WE=$(cat "$T/wk.err")
    rm -f "$T/work/.niwa/workspace.toml"
}
run_rows() { (cd "${2:-$WD}" && bash "$PS/state-read.sh" --session "${1:-$S}" --run) | day_fold; }
succ_row() { run_rows "$@" | jq -c '[.[] | select(.key == "successor")]'; }
# shape: what a refusal must leave as it was: the Run section, the
# Holdings, the legs/ keys, the brief directory and niwa's call log.
shape() {
    printf 'run %s\n' "$(run_rows)"
    printf 'holdings %s\n' "$(live_body | jq -c '.holdings // []')"
    printf 'legs %s\n' "$( (cd "$WD" && koto context list "$S" --prefix legs/) | jq -c .)"
    printf 'briefs %s\n' "$(ls -A "$BRIEFS" 2>/dev/null | tr '\n' ' ')"
    printf 'niwa %s\n' "$(cat "$NS/calls.log")"
}
unchanged() { # unchanged <label> <shape before>
    local now
    now=$(shape)
    if [ "$now" = "$2" ]; then ok "$1: the Run section, Holdings, legs/, briefs and niwa's log are as they were"
    else bad "$1: the Run section, Holdings, legs/, briefs and niwa's log are as they were" "$(diff <(printf '%s\n' "$2") <(printf '%s\n' "$now"))"; fi
}
goal_line() { grep '^Run `/shirabe:coordinate ' "$BRIEFS/$1.md"; }
# opener_from <brief topic> <session id> [opener flags...]: the opener as the
# successor runs it from work2, its args file the tokens of the brief's
# invocation; OUT, ORC.
opener_from() {
    local topic=$1 id=$2
    shift 2
    goal_line "$topic" | sed -e 's/^Run `\/shirabe:coordinate //' -e 's/` in .*$//' | jq -R -c 'split(" ")' > "$T/args.json"
    OUT=$(cd "$T/work2" && CLAUDE_CODE_SESSION_ID=$id bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$@" "$T/args.json" 2> "$T/open.err"); ORC=$?
}
line() { printf '%s\n' "$OUT" | sed -n "s/^$1=//p"; }


# ---- helpers for the four suites -----------------------------------------------------------
#
# No suite calls all of these, so before changing one, search the
# successor-handover*_engine_test.sh files for the suites that call it, and
# this file for the helpers that do. drun is for a discipline scope, whose
# successor has --discipline <name> --host <owner/repo> from coord-log.sh
# run-facts, with --role after the four tokens.

has_line() { if grep -Fq -- "$3" <<< "$2"; then ok "$1"; else bad "$1" "missing [$3] in [$2]"; fi; }
day() { jq -rn --argjson n "$1" 'now + ($n * 86400) | strftime("%Y-%m-%d")'; }
# drun <name> <role> <open|noopen|paused|parked>: a first rotation of the
# discipline <name> opened by A recorded <role>, its stored set written,
# with one open issue (#12, labelled <name>) at wait (open), none (noopen),
# #12 held by a pause (paused) or parked on a decision (parked). Sets S and
# WD; returns non-zero when it doesn't get there.
drun() {
    local st
    export CLAUDE_CODE_SESSION_ID=$A_ID
    WD=$T/work
    if [ "$3" != noopen ]; then
        db '.issues = ([(.issues // [])[] | select(.labels | index($n) | not)] + [{repo: "acme/widgets", number: 12, title: "the deploy job flakes", state: "open", labels: [$n]}])' --arg n "$1"
    fi
    jq -nc --arg d "$1" --arg r "$2" '["--discipline", $d, "--host", "acme/widgets", "--role", $r]' > "$T/args.json"
    OPEN_OUT=$(cd "$WD" && bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2> "$T/open.err")
    S=$(printf '%s\n' "$OPEN_OUT" | sed -n 's/^session=//p')
    [ -n "$S" ] || { bad "$1: the rotation opens" "$OPEN_OUT $(cat "$T/open.err")"; return 1; }
    [ "$(at)" = record_open ] || { bad "$1: the find reaches record_open" "$(cat "$T/tick.err")"; return 1; }
    write_as_agent state-open.sh --role "$2" --start "$TODAY" --end "$(day 6)" || { bad "$1: the rotation's record opens" "$(cat "$T/w.err")"; return 1; }
    [ "$(at --with-data '{"opened":"opened"}')" = reconcile ] || { bad "$1: the run reaches reconcile" "$(cat "$T/tick.err")"; return 1; }
    { write_as_agent state-stored-set.sh --run arguments "--discipline $1 --host acme/widgets" --by "the human" &&
      write_as_agent state-stored-set.sh --run cap 2 --by "the human" &&
      write_as_agent state-stored-set.sh --run coordinator coord-a --by coord-a &&
      write_as_agent state-stored-set.sh --run reports-to "the human" --by "the human"; } \
        || { bad "$1: the stored set is written" "$(cat "$T/w.err")"; return 1; }
    if [ "$3" = paused ]; then
        write_as_agent state-stored-set.sh --standing pause --on "#12" --until lifted --what "hold #12" --owner "the human" \
            || { bad "$1: #12 is paused" "$(cat "$T/w.err")"; return 1; }
    fi
    st=$(tick --with-data '{"reconciled":"reported"}')
    [ "$(jq -r '.state // empty' <<< "$st")" = pick ] || { bad "$1: the run reaches pick" "${st:0:1500} $(cat "$T/tick.err")"; return 1; }
    if [ "$3" = parked ]; then
        [ "$(at --with-data '{"choice":"await_decision","unit":"#12","rationale":"its fix is the human'"'"'s call"}')" = decision_raise ] &&
            write_as_agent state-decision.sh --open --question "#12: retry the deploy job, or pin its runner?" \
                --option "retry -- run it again on failure" --option "pin -- one runner image" --source self &&
            [ "$(at --with-data '{"raised":"raised"}')" = decision_raise ] &&
            write_as_agent state-stored-set.sh --work "#12" --kind decision --who "decision 1" --next "dispatch it with the answer" &&
            [ "$(at --with-data '{"raised":"raised"}')" = decision_take ] &&
            write_as_agent state-decision.sh --take &&
            [ "$(at --with-data '{"taken":"taken"}')" = decision_verdict ] &&
            q_own "$WD" "$S" "#12: retry the deploy job, or pin its runner?" "deploy-12-fix" \
                "retry -- run it again on failure" "pin -- one runner image" &&
            write_as_agent state-decision.sh --identity "$QI" &&
            write_as_agent state-decision.sh --escalate --grounds changes-scope --attempt "$QA" --reason "a pinned image flakes less" &&
            [ "$(at --with-data '{"verdict":"escalate","rationale":"a scope call"}')" = escalate_send ] &&
            write_as_agent state-decision.sh --sent --route message &&
            [ "$(at --with-data '{"sent":"sent"}')" = pick ] \
            || { bad "$1: #12 is parked on decision 1" "$(cat "$T/w.err" "$T/tick.err" "$T/q.err")"; return 1; }
    fi
    [ "$(at --with-data '{"choice":"hold"}')" = wait ] || { bad "$1: the run reaches wait" "$(cat "$T/tick.err")"; return 1; }
}
dgoal() { printf 'Run `/shirabe:coordinate --discipline %s --host acme/widgets --role %s` in acme/widgets.' "$1" "$2"; }
succ_value() { succ_row | jq -r 'map(.value) | join(",")'; }
# opener_args <args json> <session id> [opener flags...]: the opener from
# work2 with <args json> as its args file; OUT, ORC.
opener_args() {
    local a=$1 id=$2
    shift 2
    printf '%s\n' "$a" > "$T/args.json"
    OUT=$(cd "$T/work2" && CLAUDE_CODE_SESSION_ID=$id bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$@" "$T/args.json" 2> "$T/open.err"); ORC=$?
}
brief_args() { goal_line "$1" | sed -e 's/^Run `\/shirabe:coordinate //' -e 's/` in .*$//' | jq -R -c 'split(" ")'; }
# first_record <session>: the successor's Record: line at its first
# reconcile, driven from work2.
first_record() {
    local n=0 st
    S=$1 WD=$T/work2
    st=$(at)
    while [ "$st" != reconcile ] && [ $n -lt 6 ]; do st=$(at); n=$((n + 1)); done
    (cd "$WD" && bash "$PS/reconcile-report-get.sh" --session "$1" --md 2>&1) | grep '^Record: '
}
# succeeds <label> <brief topic> <predecessor> <role>: the successor started
# from its brief's tokens with --dispatched-by, from B, continues the
# predecessor and reports its role. Sets SB.
succeeds() {
    local rec
    opener_from "$2" "$B_ID" --dispatched-by "$3"
    eq "$1: the successor's opener prints outcome=continued" "0 continued" "$ORC $(line outcome)"
    eq "$1: ... and predecessor= names the run" "$3" "$(line predecessor)"
    SB=$(line session)
    rec=$(first_record "$SB")
    case "$rec" in
        *"\`acme/widgets\`"*"Role: $4.") ok "$1: its first reconcile's Record: line names acme/widgets and ends Role: $4." ;;
        *) bad "$1: its first reconcile's Record: line names acme/widgets and ends Role: $4." "$rec $(cat "$T/open.err")" ;;
    esac
}
# end_window <session>: the rotation's window ended yesterday, as the agent
# writes it. Sets ENDED, the date it wrote, for the check after it, so call it
# directly: in $(...) or a pipe the caller never sees ENDED.
end_window() {
    ENDED=$(day -1)
    (cd "$T/work" && koto context get "$1" record/rotation) | jq -c --arg e "$ENDED" '.end = $e | if .start > $e then .start = $e else . end' > "$T/rot.json" \
        && (cd "$T/work" && bash "$PS/state-stored-set.sh" --session "$1" --rotation "$T/rot.json" > /dev/null 2> "$T/w.err")
}
# entries_with <text>: how many of the run's entries hold <text>.
entries_with() { (cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list) | jq --arg t "$1" '[.[] | select(.text | contains($t))] | length'; }
