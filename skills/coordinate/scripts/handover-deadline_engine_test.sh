#!/usr/bin/env bash
# handover-deadline_engine_test.sh -- a roadmap run handed to a successor is
# taken over with its lane's questions, and a hand-over nobody takes up ends,
# against real koto, the shipped coordinate.md and a niwa stand-in.
#
# Proves, on manager runs of a milestone roadmap held at wait, each handed
# over with dispatch-worker.sh --successor:
#   1. from wait: the dispatch keeps the successor's id and a deadline in the
#      run, and with no holding in flight `wait-watch.sh --check` still says a
#      watcher is needed and how long is left; the successor takes the live
#      run over, the question a worker asked the old lane's anchor is carried,
#      and `shirabe question pending` at the successor lists it; from then on
#      the predecessor's tick is refused as superseded, its worker dispatch is
#      refused with niwa never called, and handover-settle.sh says
#      taken_over and changes nothing;
#   2. a run that ticked `end` after the dispatch, as a run opened by an older
#      shirabe does, with no deadline in it: the successor still takes it over
#      and carries the question;
#   3. a run on another template, at another compat number: the session it was
#      handed to takes it over while its driver runs, carries the question and
#      says which variable it left out; any other session is refused
#      template-incompatible with the run unchanged;
#   4. a successor that starts while `niwa dispatch` is still running, before
#      the run keeps its id, at another compat number: it waits for the id and
#      takes the run over;
#   5. a successor that never comes and that niwa doesn't list: the watcher
#      prints cause=handover at the deadline, the next --check says it expired
#      and names the settle, which writes the row stranded, drops the
#      successor's id, and says what to report; the run ticks on; the stranded
#      successor turning up at another compat number is refused with nothing
#      written;
#   6. a listing that fails, or hangs, leaves the row dispatched and the id in
#      place, as does a successor still listed; the run drives on, and the
#      late successor then takes it over, after which the predecessor's next
#      tick and its worker dispatch are refused, niwa never called;
#   7. a template that requires a variable the run has none of is refused
#      before the fence: the run isn't superseded and still ticks.
#
# Every koto call runs under koto-test-guard.sh: a scratch HOME, every
# KOTO_SESSION_* name, KOTO_SESSIONS_BASE and KOTO_HOME unset, and the store
# asserted under the scratch directory before any case runs. Needs koto, jq
# and git; skips itself (exit 87) without one. The question checks are left
# out, with a line saying so, without a shirabe that has the question commands
# or on a koto whose read doesn't follow a lane to its successor.
#
# Usage: bash skills/coordinate/scripts/handover-deadline_engine_test.sh [case...]
# With case numbers, only those run.
set -uo pipefail
ONLY=" $* "
wanted() { [ "$ONLY" = "  " ] || case "$ONLY" in *" $1 "*) ;; *) return 1 ;; esac; }
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"
. "$HERE/testdata/takeover-flags.sh"
case "$(koto session dir probe)" in "$T"/*|"$KOTO_TEST_GUARD_DIR"/*) ;; *) echo "FAIL: the koto store is outside the scratch directory"; exit 1 ;; esac

# Synthetic Claude session ids: A drives every predecessor, B is the
# successor, C a third session.
A_ID=$(printf '%s-0000-4000-8000-%012d' aaaaaaaa 1)
B_ID=$(printf '%s-0000-4000-8000-%012d' bbbbbbbb 2)
C_ID=$(printf '%s-0000-4000-8000-%012d' cccccccc 3)
export DC_CLAUDE_HOME="$T/claude"
for j in b:"$B_ID" c:"$C_ID"; do
    mkdir -p "$DC_CLAUDE_HOME/jobs/job-${j%%:*}"
    jq -n --arg s "${j#*:}" --arg n "coord-${j%%:*}" '{sessionId: $s, name: $n, state: "working"}' > "$DC_CLAUDE_HOME/jobs/job-${j%%:*}/state.json"
done
mkdir -p "$T/work2/.niwa" "$T/work2/.claude"
(cd "$T/work2" && git init -q && git remote add origin https://github.com/acme/widgets.git)
cp "$T/work/.niwa/instance.json" "$T/work2/.niwa/"; cp "$T/work/.claude/settings.json" "$T/work2/.claude/"
# The workspace root holds both directories, as niwa's instances sit under one.
mkdir -p "$T/.niwa" && : > "$T/.niwa/workspace.toml"
TODAY=$(date -u +%Y-%m-%d)

# The niwa stand-in: `list --json` fails with NS/list-fail and hangs with
# NS/list-hang; a launch logs itself, lists its session, and runs NS/on-launch
# in the background, when a case leaves one, for three seconds before it
# returns and names the harness id NS_HID.
export NS="$T/ns"
mkdir -p "$NS"
cat > "$NS/niwa" <<'EOF'
#!/usr/bin/env bash
case "${1-}" in
    list) [ ! -f "$NS/list-fail" ] || exit 1
          [ ! -f "$NS/list-hang" ] || exec sleep 60
          cat "$NS/sessions.json" ;;
    dispatch)
        if [ "${2-}" = --help ]; then
            printf 'Flags:\n      --brief string\n      --detach\n      --grant strings\n      --name string\n      --parent-from string\n      --skill string\n'
            exit 0
        fi
        echo dispatch >> "$NS/calls.log"
        while [ $# -gt 0 ]; do [ "$1" = --name ] && name=$2; shift; done
        n="$(printf '%s' "$name" | tr 'A-Z-' 'a-z_' | cut -c1-40)-1a2b3c4d"
        jq -nc --arg n "$n" '[{name: "x", path: "/p", session_name: $n}]' > "$NS/sessions.json"
        if [ -f "$NS/on-launch" ]; then bash "$NS/on-launch" < /dev/null > /dev/null 2>&1 & sleep 3; fi
        printf 'Dispatched session %s\n  instance: /p\n  session name: %s\n' "$NS_HID" "$n" ;;
    *) exit 64 ;;
esac
EOF
chmod +x "$NS/niwa"
export NIWA="$NS/niwa" NS_HID="$B_ID"
ns_reset() { echo '[]' > "$NS/sessions.json"; : > "$NS/calls.log"; rm -f "$NS/on-launch" "$NS/list-fail" "$NS/list-hang"; }

# copy_plugin <dir> <awk line>...: a plugin copy whose template declares
# COMPAT_PROBE with those lines, so its structure differs, at the next compat
# number.
copy_plugin() {
    local d=$1 pt fp
    shift
    mkdir -p "$d" && cp -R "$REPO_ROOT/skills" "$REPO_ROOT/scripts" "$d/"
    pt=$d/skills/coordinate/koto-templates
    printf '%s\n' "$@" > "$d/probe"
    awk -v f="$d/probe" '{ print } /^variables:$/ && !d { while ((getline l < f) > 0) print l; d = 1 }' "$pt/coordinate.md" > "$d/t.md" && mv "$d/t.md" "$pt/coordinate.md"
    fp=$(bash "$d/skills/coordinate/scripts/template-fingerprint.sh" "$(koto template compile "$pt/coordinate.md" 2>/dev/null)")
    jq --arg f "$fp" '.compat += 1 | .fingerprints[$f] = .compat' "$pt/coordinate.compat.json" > "$d/c.json" && mv "$d/c.json" "$pt/coordinate.compat.json"
}
copy_plugin "$T/other" '  COMPAT_PROBE:' '    description: A variable only this copy declares.' '    default: ""'

milestone_roadmap() {
    local t
    t=$(printf -- '---\nschema: roadmap/v2\nstatus: Active\n---\n\n# ROADMAP: %s\n\n## Features\n\n### MV1: the plugin list\n\n**Outcome:** A maintainer lists the plugins they installed.\n\n**Evidence:**\n- A reviewer runs `widgets list` and sees three names.\n\n**Left open:** None\n\n**Issue:** acme/widgets#101\n**Dependencies:** None\n**Status:** In progress\n\n## Progress\n\n- 2026-10-01: MV1 started\n' "$1")
    db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-\($n).md"] = $t' --arg n "$1" --arg t "$t"
    mkdir -p "$T/work/docs/roadmaps" "$T/work2/docs/roadmaps"
    printf '%s' "$t" > "$T/work/docs/roadmaps/ROADMAP-$1.md"
    printf '%s' "$t" > "$T/work2/docs/roadmaps/ROADMAP-$1.md"
}
RUN_ROWS='[{"key":"arguments","value":"--roadmap","set_by":"the human","set":"2026-10-07T10:00Z"},
 {"key":"cap","value":"2","set_by":"the human","set":"2026-10-07T10:00Z"},
 {"key":"coordinator","value":"coord-a","set_by":"coord-a","set":"2026-10-07T10:00Z"},
 {"key":"reports-to","value":"the human","set_by":"the human","set":"2026-10-07T10:00Z"}]'
# hrun <name>: a manager run of a one-milestone roadmap, opened by A under a
# lane's own anchor, held at wait with nothing in flight, its scripts those of
# PR. Sets S and WD.
hrun() {
    export CLAUDE_CODE_SESSION_ID=$A_ID
    WD=$T/work
    ns_reset
    milestone_roadmap "$1"
    RAW_RECORD=1 seed_record "$1" "$(record_json roadmap "$1" | jq -c --argjson r "$RUN_ROWS" '.run = $r')"
    lane_open "$1"
    KOTO_ANCHOR=$L_OLD OPEN_ROLE=manager open_run "$1" &&
        [ "$(at)" = reconcile ] &&
        write_as_agent state-stored-set.sh --run role manager --by "the human" &&
        write_as_agent roadmap-status.sh --unit MV1 &&
        [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] &&
        [ "$(at --with-data '{"choice":"hold"}')" = wait ] && { lane_ask "$1"; return 0; }
    bad "$1: the run reaches wait" "$(cat "$T/open.err" "$T/tick.err" "$T/w.err" 2>/dev/null)"
    return 1
}
# from_other <command...>: the command with the other plugin copy's scripts.
from_other() { local PR=$T/other PS=$T/other/skills/coordinate/scripts; "$@"; }

# The lane as an agent harness lays it out (coordinate-takeover_engine_test.sh
# case 15): a top anchor, the lane's own under it, and a worker's anchor under
# that, whose session asks the lane's anchor a question. Each anchor
# opens in its own session's directory: koto links a run only to an anchor
# whose directory holds the run's.
lane_anchor() { # lane_anchor <harness> [dispatcher anchor] [directory]
    (cd "${3:-$T/work}" && KOTO_DISPATCHER_ANCHOR=${2-} koto session anchor open --harness-session="$1" --source=startup) 2>"$T/q.err" | sed -n 's/^anchor=//p'
}
lane_open() {
    L_OLD= L_NEW= LQ=
    q_have || return 0
    L_TOP=$(lane_anchor "$1-top"); L_OLD=$(lane_anchor "$1-old" "$L_TOP"); L_NEW=$(lane_anchor "$1-new" "$L_TOP" "$T/work2")
}
lane_ask() {
    [ -n "$L_OLD" ] || return 0
    mkdir -p "$T/w-$1"
    L_W=$(lane_anchor "$1-worker" "$L_OLD" "$T/w-$1")
    KOTO_ANCHOR=$L_W q_session "$T/w-$1" "w-$1" && KOTO_ANCHOR=$L_W q_raise "$T/w-$1" "w-$1" "anchor:$L_OLD" "Which retry budget should $1 keep?" retry-budget "three" "five" \
        && LQ=$QI || bad "$1: a worker asks the lane's anchor a question" "$(cat "$T/q.err")"
}
# lane_carried <label>: the question waits on the successor SB, and shirabe
# lists it there.
lane_carried() {
    if [ -z "$LQ" ]; then echo "left out $1: the lane's question (no shirabe with the question commands)"; return; fi
    eq "$1: the lane's question is carried, none left" "1 " "$(line questions_carried) $(line questions_left)"
    (cd "$T/work2" && "$SHIRABE_BIN" question pending --in "$SB") > "$T/qp.json" 2>"$T/q.err"
    eq "$1: shirabe question pending at the successor lists it, waiting on it" "1 session:$SB" \
        "$(jq -r --arg q "$LQ" '[.questions[]? | select(.identity == $q)] | "\(length) \(.[0].waiting_on_now // .[0].waiting_on)"' "$T/qp.json")"
}

# successor <topic>: the hand-over, as the coordinator runs it from wait.
successor() {
    jq -nc --arg t "$1" '{topic: $t, authority: "You are working for the owner on acme/widgets.",
        goal: "Continue this roadmap from where its record stands.",
        checkpoints: ["The run is taken over and its first reconcile is reported."],
        acceptance: ["The first report names this run."]}' > "$T/succ.json"
    (cd "$WD" && koto context add "$S" successor_input.json --from-file "$T/succ.json" > /dev/null)
    SO=$(cd "$WD" && bash "$PS/dispatch-worker.sh" --session "$S" --successor 2> "$T/succ.err"); SRC=$?
}
line() { printf '%s\n' "$OUT" | sed -n "s/^$1=//p"; }
# opener_from <name> <session id> [flags...]: the opener as <session id> runs
# it from work2; OUT, ORC, SB.
opener_from() {
    local n=$1 id=$2
    shift 2
    jq -nc --arg r "docs/roadmaps/ROADMAP-$n.md" '[$r, "--role", "manager"]' > "$T/args-$n.json"
    OUT=$(cd "$T/work2" && KOTO_ANCHOR=$L_NEW CLAUDE_CODE_SESSION_ID=$id bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$@" "$T/args-$n.json" 2> "$T/open.err"); ORC=$?
    SB=$(line session)
}
# kctx <run> <key>: the key's value, empty when the run has none (koto puts
# its error on stdout).
kctx() { local v; v=$(cd "$WD" && koto context get "$1" "$2" 2>/dev/null) && printf '%s\n' "$v"; }
succ_value() { (cd "$WD" && bash "$PS/state-read.sh" --session "$1" --run) | jq -r '[.[] | select(.key == "successor") | .value] | join(",")'; }
check() { (cd "$WD" && bash "$PS/wait-watch.sh" --check --session "$1"); }
settle() { (cd "$WD" && bash "$PS/handover-settle.sh" --session "$1") 2> "$T/settle.err"; }
expire() { printf 1 | (cd "$WD" && koto context add "$1" coord/handover_by > /dev/null); }
superseded_by() { (cd "$WD" && bash "$PS/coord-log.sh" fence --session "$1") 2>/dev/null | jq -r .by; }
# drives_no_more <label> <predecessor>: its next tick is refused as
# superseded, and so is a worker dispatch, with niwa never called.
drives_no_more() {
    local rc before
    S=$2 WD=$T/work
    eq "$1: the predecessor's next tick is refused as superseded" session_superseded \
        "$(tick --with-data '{"event":"quiet"}' | jq -r '.error.code // .state // empty')"
    before=$(wc -l < "$NS/calls.log")
    brief mv9 "#9" deliver mv9 executing > "$T/wb.json"
    printf 'mv9' > "$T/topic"
    (cd "$WD" && koto context add "$S" brief_input.json --from-file "$T/wb.json") > "$T/wk.out" 2>&1
    eq "$1: ... it can't even write a worker's brief input" 1 "$(($? != 0))"
    (cd "$WD" && bash "$PS/dispatch-worker.sh" --session "$S") > "$T/wk.out" 2>&1; rc=$?
    if [ $rc -ne 0 ] && [ "$(wc -l < "$NS/calls.log")" = "$before" ]; then ok "$1: ... and its worker dispatch is refused, niwa never called"
    else bad "$1: ... and its worker dispatch is refused, niwa never called" "rc=$rc $(cat "$T/wk.out")"; fi
}

# ---- 1. a live roadmap run is taken over with its lane -----------------------------------
if wanted 1 && hrun live; then
    A=$S
    successor live-successor-1
    eq "1: the hand-over is dispatched, keeping the successor's id" "0 $B_ID dispatched live-successor-1 $TODAY" "$SRC $(kctx "$A" coord/successor_id) $(succ_value "$A")"
    LEFT=$(( $(kctx "$A" coord/handover_by) - $(date +%s) ))
    if [ "$LEFT" -gt 1700 ] && [ "$LEFT" -le 1800 ]; then ok "1: ... and a deadline half an hour away"; else bad "1: ... and a deadline half an hour away" "left=$LEFT"; fi
    grep -q "wait-watch.sh --check --session $A" "$T/succ.err" && ok "1: ... saying how to arm the watcher" || bad "1: ... saying how to arm the watcher" "$(cat "$T/succ.err")"
    # A restart kills the watcher and nothing else: the check reads the run.
    CHK=$(check "$A")
    eq "1: with nothing in flight the check still wants a watcher" "armed=no 1 1" \
        "$(head -1 <<< "$CHK") $(grep -c '^arm: ' <<< "$CHK") $(grep -c '^handover=waiting left=1[0-9]*$' <<< "$CHK")"
    eq "1: a settle before the deadline changes nothing" "handover=waiting" "$(settle "$A" | head -1 | cut -d' ' -f1)"
    opener_from live "$B_ID" --dispatched-by "$A"
    eq "1: the successor takes the run over" "0 continued $A" "$ORC $(line outcome) $(line predecessor)"
    lane_carried 1
    eq "1: a settle after the takeover says who holds the run" "handover=taken_over by=$SB" "$(settle "$A" | head -1)"
    drives_no_more 1 "$A"
fi

# ---- 2. a run that ended handed over before its successor started ------------------------
if wanted 2 && hrun ended; then
    A=$S
    successor ended-successor-1
    (cd "$WD" && koto context remove "$A" coord/handover_by > /dev/null 2>&1)
    at --with-data '{"event":"end"}' > /dev/null
    eq "2: the run ended, handed over" "done_succeeded handed_over" "$(now_at) $(kctx "$A" outcome)"
    opener_from ended "$B_ID" --dispatched-by "$A"
    eq "2: the successor takes it over, carrying nothing the old way" "0 continued $A " "$ORC $(line outcome) $(line predecessor) $(line carried)"
    lane_carried 2
fi

# ---- 3. another compat number -------------------------------------------------------------
if wanted 3 && from_other hrun bump; then
    A=$S
    from_other successor bump-successor-1
    eq "3: the run at another compat number is handed over" "0 $B_ID" "$SRC $(kctx "$A" coord/successor_id)"
    opener_from bump "$C_ID"
    eq "3: a session it wasn't handed to is refused, the run not fenced" "template-incompatible " "$(line reason) $(superseded_by "$A")"
    opener_from bump "$B_ID" --dispatched-by "$A"
    eq "3: the successor takes it over" "0 continued $A" "$ORC $(line outcome) $(line predecessor)"
    grep -q 'sets COMPAT_PROBE, which' "$T/open.err" && ok "3: ... saying which variable it leaves out" || bad "3: ... saying which variable it leaves out" "$(cat "$T/open.err")"
    lane_carried 3
    eq "3: ... and drives on the shipped template" reconcile "$(S=$SB WD=$T/work2; st=$(at); n=0; while [ "$st" != reconcile ] && [ $n -lt 6 ]; do st=$(at); n=$((n + 1)); done; echo "$st")"
fi

# ---- 4. the successor starts before the run keeps its id ----------------------------------
if wanted 4 && from_other hrun race; then
    A=$S
    jq -nc '["docs/roadmaps/ROADMAP-race.md", "--role", "manager"]' > "$T/args-race.json"
    cat > "$NS/on-launch" <<EOF
cd "$T/work2" || exit 1
KOTO_ANCHOR="$L_NEW" CLAUDE_CODE_SESSION_ID=$B_ID koto context exists $A coord/successor_id; echo \$? > "$T/race.id"
KOTO_ANCHOR="$L_NEW" CLAUDE_CODE_SESSION_ID=$B_ID bash "$PS/coordinate-open.sh" --plugin-root "$PR" --dispatched-by $A "$T/args-race.json" > "$T/race.out" 2> "$T/open.err"
echo \$? > "$T/race.rc"
EOF
    from_other successor race-successor-1
    n=0; while [ ! -f "$T/race.rc" ] && [ $n -lt 300 ]; do sleep 0.2; n=$((n + 1)); done
    OUT=$(cat "$T/race.out"); SB=$(line session)
    eq "4: the successor started before its id was kept" 1 "$(cat "$T/race.id")"
    eq "4: ... waited for it and took the run over" "0 continued $A" "$(cat "$T/race.rc" 2>/dev/null) $(line outcome) $(line predecessor)"
    eq "4: ... and the dispatch that launched it succeeded" "0 session=race_successor_1-""1a2b3c4d" "$SRC $(head -1 <<< "$SO")"
fi

# ---- 5. a successor that never comes, and that niwa doesn't list --------------------------
if wanted 5 && from_other hrun gone; then
    A=$S
    SHIRABE_HANDOVER_BOUND_SECS=4 from_other successor gone-successor-1
    echo '[]' > "$NS/sessions.json"
    SECONDS=0
    W=$(cd "$WD" && WAIT_WATCH_BOUND_SECS=60 bash "$T/other/skills/coordinate/scripts/wait-watch.sh" --session "$A" 2> "$T/watch.err"); WS=$SECONDS
    case "$W" in "cause=handover cursor="*) ok "5: a watcher started after the dispatch ends at the deadline (${WS}s)" ;; *) bad "5: a watcher started after the dispatch ends at the deadline" "${WS}s [$W] $(cat "$T/watch.err")" ;; esac
    eq "5: the check says it expired, with the settle to run" \
        "armed=not-needed|handover=expired|settle: bash $T/other/skills/coordinate/scripts/handover-settle.sh --session $A" "$(from_other check "$A" | tr '\n' '|' | sed 's/|$//')"
    OUT5=$(from_other settle "$A")
    eq "5: the settle strands the row and drops what the run kept" "handover=stranded topic=gone-successor-1 stranded gone-successor-1 $TODAY   " \
        "$(head -1 <<< "$OUT5") $(succ_value "$A") $(kctx "$A" coord/successor_id) $(kctx "$A" coord/successor) $(kctx "$A" coord/handover_by)"
    eq "5: ... and says what to report and do" "1 1" "$(grep -c '^report: .*never took' <<< "$OUT5") $(grep -c '^next: report that up, then drive' <<< "$OUT5")"
    eq "5: the next check has nothing waiting" "armed=not-needed" "$(from_other check "$A")"
    st=$(at --with-data '{"event":"quiet"}')
    [ -n "$st" ] && ok "5: the run ticks on (quiet, to $st)" || bad "5: the run ticks on" "$(cat "$T/tick.err")"
    opener_from gone "$B_ID" --dispatched-by "$A"
    eq "5: the stranded successor turning up at another compat number is refused, the run not fenced" "1 " "$((ORC != 0)) $(superseded_by "$A")"
fi

# ---- 6. niwa can't answer, then still lists the successor, which comes late ---------------
if wanted 6 && hrun late; then
    A=$S
    successor late-successor-1
    expire "$A"; : > "$NS/list-fail"
    eq "6: a listing that fails strands nothing" "handover=unread topic=late-successor-1 dispatched late-successor-1 $TODAY $B_ID" \
        "$(settle "$A" | head -1) $(succ_value "$A") $(kctx "$A" coord/successor_id)"
    expire "$A"; rm -f "$NS/list-fail"; : > "$NS/list-hang"
    SECONDS=0
    eq "6: a listing that hangs strands nothing" "handover=unread topic=late-successor-1 dispatched late-successor-1 $TODAY $B_ID" \
        "$(DC_LIST_SECS=2 settle "$A" | head -1) $(succ_value "$A") $(kctx "$A" coord/successor_id)"
    [ "$SECONDS" -lt 45 ] && ok "6: ... and is given up on" || bad "6: ... and is given up on" "${SECONDS}s"
    expire "$A"; rm -f "$NS/list-hang"
    eq "6: a successor still listed is named, and keeps its claim" \
        "handover=still_listed topic=late-successor-1 session=late_successor_1-""1a2b3c4d dispatched late-successor-1 $TODAY $B_ID" \
        "$(settle "$A" | head -1) $(succ_value "$A") $(kctx "$A" coord/successor_id)"
    st=$(at --with-data '{"event":"quiet"}')
    [ -n "$st" ] && ok "6: the predecessor drives on (quiet, to $st)" || bad "6: the predecessor drives on" "$(cat "$T/tick.err")"
    opener_from late "$B_ID" --dispatched-by "$A"
    eq "6: the late successor takes the run over" "0 continued $A" "$ORC $(line outcome) $(line predecessor)"
    drives_no_more 6 "$A"
fi

# ---- 7. a required variable nobody sets ---------------------------------------------------
if wanted 7 && hrun needs; then
    A=$S
    successor needs-successor-1
    copy_plugin "$T/strict" '  COMPAT_PROBE:' '    description: A variable only this copy declares.' '    required: true'
    PR=$T/strict PS=$T/strict/skills/coordinate/scripts opener_from needs "$B_ID" --dispatched-by "$A"
    eq "7: the takeover is refused before the fence" "variables-incompatible " "$(line reason) $(superseded_by "$A")"
    S=$A WD=$T/work
    st=$(at --with-data '{"event":"quiet"}')
    [ -n "$st" ] && ok "7: ... and the run still ticks (quiet, to $st)" || bad "7: ... and the run still ticks" "$(cat "$T/tick.err")"
fi

echo; echo "handover-deadline engine: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
