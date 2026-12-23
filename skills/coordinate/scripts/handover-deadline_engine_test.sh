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
#   6. a listing that fails, or hangs, leaves the row dispatched and keeps the
#      id as coord/successor_late, as does a successor still listed; the run
#      drives on, and the late successor then takes it over, after which the
#      predecessor's next tick and its worker dispatch are refused, niwa never
#      called;
#   7. a template that requires a variable the run has none of is refused
#      before the fence: the run isn't superseded and still ticks;
#   8. a run whose hand-over expired and which then ended by its own close,
#      stopped or with its scope complete: the late successor is refused
#      run-finished, with no run opened and nothing written;
#   9. the successor's start run twice: the second resumes the run the first
#      made, its record, entries, legs and question as they were;
#  10. a run at another compat number whose record and keys differ in shape
#      from this version's (a row with an unknown column, an unknown section,
#      a leg and a wait target of another shape, a write cut short): it is
#      taken over, the question carried, each thing that doesn't read named in
#      set_aside= and kept in coord/set-aside.json, and the rest kept; the old
#      run's authority entries come over, and the new run reads its own grant;
#  11. that run handed on again before every item is settled: the reconcile
#      report names what is left, one item settled with set-aside.sh leaves
#      it, and the second successor is told the rest, and only the rest, and
#      names it in its own report;
#  12. a key that says who a run was handed to, or that it ended, can't be
#      read: the start stops, saying so, with no run opened and nothing
#      written, for a run that ended handed over and for a finished one whose
#      successor is late; once the key reads again each is answered as before;
#  13. a run that ends by its own close while its late successor is taking it
#      over, after the start chose it and before the fence: refused
#      run-finished, with nothing written;
#  14. a dispatch killed during the launch, its lock left behind: the settle
#      after the deadline takes the lock over and ends the wait, and the
#      successor, whose id was never kept, still takes the live run over; and
#      one that comes after the run has finished is refused run-finished;
#  15. the dispatch run again after the deadline passed with the successor
#      still listed: it launches nothing and sets a new deadline, which the
#      check counts down.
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
. "$(dirname "$0")/../../../scripts/lib/test-day.sh" || exit 1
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
TODAY=$SHIRABE_TEST_DAY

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
    # The fresh grant read a hand-over makes (posture-read.sh finds niwa on
    # PATH): a coordinator niwa didn't dispatch, so no authority is passed on.
    authority) printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}' ;;
    dispatch)
        if [ "${2-}" = --help ]; then
            printf 'Flags:\n      --brief string\n      --detach\n      --grant strings\n      --name string\n      --parent-from string\n      --skill string\n'
            exit 0
        fi
        echo dispatch >> "$NS/calls.log"
        while [ $# -gt 0 ]; do [ "$1" = --name ] && name=$2; shift; done
        n="$(printf '%s' "$name" | tr 'A-Z-' 'a-z_' | cut -c1-40)-1a2b3c4d"
        jq -nc --arg n "$n" '[{name: "x", path: "/p", session_name: $n}]' > "$NS/sessions.json"
        # A launch that never returns, for a dispatch killed during it.
        if [ -f "$NS/hang-launch" ]; then echo $$ > "$NS/launch.pid"; exec sleep 60; fi
        if [ -f "$NS/on-launch" ]; then bash "$NS/on-launch" < /dev/null > /dev/null 2>&1 & sleep 3; fi
        printf 'Dispatched session %s\n  instance: /p\n  session name: %s\n' "$NS_HID" "$n" ;;
    *) exit 64 ;;
esac
EOF
chmod +x "$NS/niwa"
export NIWA="$NS/niwa" NS_HID="$B_ID" PATH="$NS:$PATH"
ns_reset() { echo '[]' > "$NS/sessions.json"; : > "$NS/calls.log"; rm -f "$NS/on-launch" "$NS/hang-launch" "$NS/launch.pid" "$NS/list-fail" "$NS/list-hang"; }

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
# PR. With HRUN_CLEAR set the milestone owes no verdict, and with HRUN_QUIET
# set no worker asks the lane a question. Sets S and WD.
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
        { [ -n "${HRUN_CLEAR-}" ] || write_as_agent roadmap-status.sh --unit MV1; } &&
        [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] &&
        [ "$(at --with-data '{"choice":"hold"}')" = wait ] && { [ -n "${HRUN_QUIET-}" ] || lane_ask "$1"; return 0; }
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
# lane_follows: koto lists a question to the old run's anchor at the new run,
# so the opener can carry it, only after 0.54.1 (coordinate-open.sh,
# carry_questions); koto's minimum, 0.59.1, does, so only an older koto run
# locally takes the other branch below.
lane_follows() {
    koto version 2>/dev/null | awk '{ split($2, v, "."); exit !(v[1] > 0 || v[2] > 54 || (v[2] == 54 && v[3] > 1)) }'
}
lane_carried() {
    if [ -z "$LQ" ]; then echo "left out $1: the lane's question (no shirabe with the question commands)"; return; fi
    if ! lane_follows; then
        # Older koto can't list the anchor's questions at the new run: the
        # opener says the question stayed behind instead of carrying it.
        eq "$1: with koto 0.54.1 or older the lane's question isn't carried, and the start says so" "0 unknown" "$(line questions_carried) $(line questions_left)"
        grep -q "were not moved to $SB: koto lists them at a new run only from 0.54.2" "$T/open.err" \
            && ok "$1: ... naming the anchor's questions and the koto they need" || bad "$1: ... naming the anchor's questions and the koto they need" "$(cat "$T/open.err")"
        echo "left out $1: shirabe question pending at the successor (koto 0.54.1 and older carry no question from the old run's anchor)"; return
    fi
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
succ_value() { (cd "$WD" && bash "$PS/state-read.sh" --session "$1" --run) | jq -r '[.[] | select(.key == "successor") | .value] | join(",")' | day_fold; }
check() { (cd "$WD" && bash "$PS/wait-watch.sh" --check --session "$1"); }
settle() { (cd "$WD" && bash "$PS/handover-settle.sh" --session "$1") 2> "$T/settle.err"; }
expire() { printf 1 | (cd "$WD" && koto context add "$1" coord/handover_by > /dev/null); }
superseded_by() { (cd "$WD" && bash "$PS/coord-log.sh" fence --session "$1") 2>/dev/null | jq -r .by; }
# to_reconcile <run>: the run, opened in work2, ticked to its first reconcile;
# prints the state it reached.
to_reconcile() {
    local S=$1 WD=$T/work2 st n=0
    st=$(at)
    while [ "$st" != reconcile ] && [ $n -lt 6 ]; do st=$(at); n=$((n + 1)); done
    echo "$st"
}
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
    eq "3: ... and drives on the shipped template" reconcile "$(to_reconcile "$SB")"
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
    # A watcher that knows no deadline waits for good, so it gets 90 seconds.
    (cd "$WD" && WAIT_WATCH_BOUND_SECS=60 exec bash "$T/other/skills/coordinate/scripts/wait-watch.sh" --session "$A") > "$T/watch.out" 2> "$T/watch.err" &
    WP=$!
    while kill -0 "$WP" 2>/dev/null && [ "$SECONDS" -lt 90 ]; do sleep 0.5; done
    kill "$WP" 2>/dev/null; wait "$WP" 2>/dev/null
    W=$(cat "$T/watch.out"); WS=$SECONDS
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

# A koto that can't drop RK_RUN's hand-over deadline, saying why on stderr.
mkdir -p "$T/rk"
cat > "$T/rk/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1-}" = context ] && [ "\${2-}" = remove ] && [ "\${3-}" = "\${RK_RUN-}" ] && [ "\${4-}" = coord/handover_by ]; then
    echo 'error: the bucket could not be reached' >&2; exit 1
fi
exec "$(command -v koto)" "\$@"
EOF
chmod +x "$T/rk/koto"

# ---- 6. niwa can't answer, then still lists the successor, which comes late ---------------
if wanted 6 && hrun late; then
    A=$S
    successor late-successor-1
    expire "$A"; : > "$NS/list-fail"
    eq "6: a listing that fails strands nothing" "handover=unread topic=late-successor-1 dispatched late-successor-1 $TODAY $B_ID" \
        "$(settle "$A" | head -1) $(succ_value "$A") $(kctx "$A" coord/successor_late)"
    eq "6: ... and the run no longer reads as handed over" "" "$(kctx "$A" coord/successor_id)$(kctx "$A" coord/successor)"
    expire "$A"; : > "$NS/list-fail"
    PATH="$T/rk:$PATH" RK_RUN=$A settle "$A" > /dev/null; rc=$?
    grep -q "deadline couldn't be dropped (error: the bucket could not be reached *)" "$T/settle.err" \
        && [ "$rc" = 2 ] && ok "6: a deadline koto can't drop stops the settle with koto's reason" \
        || bad "6: a deadline koto can't drop stops the settle with koto's reason" "rc=$rc $(cat "$T/settle.err")"
    expire "$A"; rm -f "$NS/list-fail"; : > "$NS/list-hang"
    SECONDS=0
    eq "6: a listing that hangs strands nothing" "handover=unread topic=late-successor-1 dispatched late-successor-1 $TODAY $B_ID" \
        "$(DC_LIST_SECS=2 settle "$A" | head -1) $(succ_value "$A") $(kctx "$A" coord/successor_late)"
    [ "$SECONDS" -lt 45 ] && ok "6: ... and is given up on" || bad "6: ... and is given up on" "${SECONDS}s"
    expire "$A"; rm -f "$NS/list-hang"
    eq "6: a successor still listed is named, and keeps its claim" \
        "handover=still_listed topic=late-successor-1 session=late_successor_1-""1a2b3c4d dispatched late-successor-1 $TODAY $B_ID" \
        "$(settle "$A" | head -1) $(succ_value "$A") $(kctx "$A" coord/successor_late)"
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

# ---- 8. the run finishes after its deadline, then the late successor comes ----------------
# late_claim <run>: its hand-over expires with the successor still listed.
late_claim() { expire "$1"; settle "$1" | head -1 | cut -d' ' -f1; }
runs_of() { (cd "$WD" && koto session list 2>/dev/null) | grep -o "coordinate-roadmap-$1-[0-9TZ]*" | sort -u; }
# finished_refused <label> <name> <run>: the late successor is refused, with
# no run opened, the finished one not fenced, and its context as it was.
finished_refused() {
    local before ctx
    before=$(runs_of "$2"); ctx=$(cd "$WD" && koto context list "$3" 2>/dev/null)
    opener_from "$2" "$B_ID" --dispatched-by "$3"
    eq "$1: the late successor is refused, the run finished" "1 run-finished " "$((ORC != 0)) $(line reason) $SB"
    eq "$1: ... with no run opened, and the finished one neither fenced nor written" "$before||$ctx" \
        "$(runs_of "$2")|$(superseded_by "$3")|$(cd "$WD" && koto context list "$3" 2>/dev/null)"
    opener_from "$2" "$B_ID"
    eq "$1: ... and so it is without --dispatched-by" "1 run-finished " "$((ORC != 0)) $(line reason) $SB"
}
if wanted 8 && hrun finished; then
    A=$S
    successor finished-successor-1
    eq "8: the hand-over expires with its successor still listed" "handover=still_listed" "$(late_claim "$A")"
    at --with-data '{"event":"end"}' > /dev/null
    eq "8: the run's own end is a stop, not a hand-over" stopped "$(kctx "$A" outcome)"
    finished_refused 8 finished "$A"
fi
if wanted 8 && HRUN_CLEAR=1 hrun complete; then
    A=$S
    successor complete-successor-1
    late_claim "$A" > /dev/null
    # Every milestone done: the run closes its roadmap, its scope complete.
    db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-complete.md"] |= sub("\\*\\*Status:\\*\\* In progress"; "**Status:** Done")'
    st=$(at --with-data '{"event":"resume"}'); n=0
    while [ $n -lt 8 ]; do
        case "$st" in
            reconcile) st=$(at --with-data '{"reconciled":"reported"}') ;;
            roadmap_close_step) st=$(at --with-data '{"step":"closed"}') ;;
            done_*) break ;;
            *) st=$(at) ;;
        esac
        n=$((n + 1))
    done
    eq "8: a run whose roadmap is done ends closed" closed "$(kctx "$A" outcome)"
    [ "$(kctx "$A" outcome)" = closed ] || echo "     at $(now_at) $(kctx "$A" coord/closeout.json) $(cat "$T/tick.err")"
    finished_refused 8 complete "$A"
fi

# ---- 9. taking over twice ------------------------------------------------------------------
if wanted 9 && hrun twice; then
    A=$S
    successor twice-successor-1
    opener_from twice "$B_ID" --dispatched-by "$A"
    eq "9: the successor takes the run over" "0 continued $A" "$ORC $(line outcome) $(line predecessor)"
    FIRST=$SB
    # rec <run>: what the record holds, the time of its last write aside.
    rec() { (cd "$T/work2" && session_record "$1" | jq -cS 'del(.written)'; koto context list "$1" --prefix record/entries/; koto context list "$1" --prefix legs/) 2>/dev/null; }
    WAS=$(rec "$FIRST"); RUNS=$(runs_of twice)
    opener_from twice "$B_ID" --dispatched-by "$A"
    eq "9: the same start again resumes the run it made" "0 resumed $FIRST" "$ORC $(line outcome) $SB"
    eq "9: ... with the record, its entries and its legs as they were, and no new run" "$WAS|$RUNS" "$(rec "$FIRST")|$(runs_of twice)"
    if [ -n "$LQ" ] && lane_follows; then
        (cd "$T/work2" && "$SHIRABE_BIN" question pending --in "$FIRST") > "$T/qp.json" 2>"$T/q.err"
        eq "9: ... and the question still listed once" 1 "$(jq -r --arg q "$LQ" '[.questions[]? | select(.identity == $q)] | length' "$T/qp.json")"
    fi
fi

# ---- 10. a run whose state this version can't read whole -----------------------------------
if wanted 10 && from_other hrun shape; then
    A=$S
    from_other successor shape-successor-1
    raw() { (cd "$WD" && koto context add "$A" "$1" > /dev/null); } # raw <key>: stdin as it is
    kctx "$A" record/run | jq -c 'map(if .key == "cap" then . + {unit: "workers"} else . end)' > "$T/rows.json"
    raw record/run < "$T/rows.json"
    jq -nc --argjson a "$(holding kept-1 '{"unit":"MV1"}')" --argjson b "$(holding moved-1 '{"unit":"MV2"}')" \
        '[$a, ($b + {lane: "plugins"}), ($a + {worker: "head-1", unit: "MV3", pushed_head: {sha: "abc"}})]' | raw record/holdings
    printf '[{"note":"from a later version"}]' | raw record/notes
    printf '["req-old","work-on"]' | raw legs/req-old/work-on
    jq -nc '{request: "req-new", leg: "work-on", topic: "kept-1", state: "open"}' | raw legs/req-new/work-on
    printf '{"path":"leg","request":7}' | raw wait_target
    printf '%s\n' '{"read_at":"2026-10-07T10:00:00Z","kind":"start","authority":"merge"}' | raw record/authority.jsonl
    kctx "$A" record/meta | jq -c '.pending = true | del(.standing_used)' > "$T/meta.json"
    raw record/meta < "$T/meta.json"
    (cd "$T/work2" && bash "$PS/state-read.sh" --session "$A" --record > /dev/null 2>&1)
    eq "10: the old run's record doesn't read here" 1 "$(($? != 0))"
    opener_from shape "$B_ID" --dispatched-by "$A"
    eq "10: the successor takes it over all the same" "0 continued $A" "$ORC $(line outcome) $(line predecessor)"
    [ "$ORC" = 0 ] || cat "$T/open.err"
    lane_carried 10
    ASIDE=$(line set_aside | tr ',' '\n' | sort | tr '\n' ' ')
    eq "10: ... naming each thing it couldn't use" \
        "holdings:head-1.pushed_head holdings:moved-1 legs/req-old/work-on:all meta:pending notes:all run:cap wait_target:all " "$ASIDE"
    AS=$(cd "$T/work2" && koto context get "$SB" coord/set-aside.json 2>/dev/null)
    eq "10: ... and keeping each as it was written" "plugins workers req-old" \
        "$(jq -r '[(.[] | select(.name == "moved-1") | .value.lane), (.[] | select(.name == "cap") | .value.unit), (.[] | select(.key | startswith("legs/")) | .value[0])] | join(" ")' <<< "$AS")"
    SR=$(cd "$T/work2" && session_record "$SB")
    eq "10: ... what did read is kept as it was" "kept-1,head-1 the human" \
        "$(jq -r '([.holdings[].worker] | join(",")) + " " + ([.run[] | select(.key == "reports-to") | .value][0])' <<< "$SR")"
    eq "10: ... the leg that reads too, and the one that doesn't is gone" '["legs/req-new/work-on"]' \
        "$(cd "$T/work2" && koto context list "$SB" --prefix legs/ 2>/dev/null | jq -c .)"
    eq "10: the new run's record reads whole" 0 "$(cd "$T/work2" && bash "$PS/state-read.sh" --session "$SB" --record > /dev/null 2>"$T/r.err"; echo $?)"
    grep -q 'coord/set-aside.json' "$T/open.err" <(printf '%s' "$OUT") && ok "10: ... and the start says where they are and what to do" || bad "10: ... and the start says where they are and what to do" "$OUT"
    eq "10: ... the predecessor's own copy untouched" '"plugins"' "$(kctx "$A" record/holdings | jq -c '.[1].lane')"
    eq "10: ... the old run's authority entries come over whole" "$(kctx "$A" record/authority.jsonl)" "$(cd "$T/work2" && koto context get "$SB" record/authority.jsonl 2>/dev/null)"
    eq "10: the run goes on to reconcile" reconcile "$(to_reconcile "$SB")"
    AUTH=$(cd "$T/work2" && koto context get "$SB" record/authority.jsonl 2>/dev/null)
    eq "10: ... and the new run makes a grant read of its own, which adds none here" "$(kctx "$A" record/authority.jsonl)|answered not-dispatched" \
        "$AUTH|$(cd "$T/work2" && koto context get "$SB" coord/authority_read.json 2>/dev/null | jq -r '.latest | "\(.lookup) \(.state)"')"
    opener_from shape "$B_ID" --dispatched-by "$A"
    eq "10: a second start resumes it, setting nothing more aside" "0 resumed $AS" "$ORC $(line outcome) $(cd "$T/work2" && koto context get "$SB" coord/set-aside.json 2>/dev/null)"
fi

# ---- 11. two hand-overs in a row, what was set aside not all settled ----------------------
# aside_of <run>: the set-aside items its last reconcile report names.
aside_of() { kctx "$1" reconcile/report.json | jq -r '(.set_aside // []) | join(" ")'; }
if wanted 11 && HRUN_QUIET=1 from_other hrun again; then
    A=$S
    from_other successor again-successor-1
    raw() { (cd "$WD" && koto context add "$A" "$1" > /dev/null); }
    jq -nc --argjson a "$(holding moved-1 '{"unit":"MV2"}')" '[$a + {lane: "plugins"}]' | raw record/holdings
    printf '[{"note":"from a later version"}]' | raw record/notes
    opener_from again "$B_ID" --dispatched-by "$A"
    B=$SB
    eq "11: the first successor is told both items" "0 continued holdings:moved-1,notes:all" "$ORC $(line outcome) $(line set_aside)"
    # B drives on from its own directory, as a session that forgot the start.
    export CLAUDE_CODE_SESSION_ID=$B_ID
    to_reconcile "$B" > /dev/null
    S=$B WD=$T/work2
    opener_from again "$B_ID" --dispatched-by "$A"
    eq "11: its own start run again names them again" "0 resumed holdings:moved-1,notes:all" "$ORC $(line outcome) $(line set_aside)"
    eq "11: its reconcile report names them" "holdings:moved-1 notes:all" "$(aside_of "$B")"
    # One read, judged as it came back. A read without the line keeps koto's
    # exit code, its stderr and what it printed, so a short or failed read
    # shows what koto returned rather than a second, good read.
    MD=$(cd "$WD" && koto context get "$B" reconcile/report.md 2> "$T/md.err"); MDRC=$?
    if grep -q 'set-aside.sh --session' <<< "$MD"; then ok "11: ... and says how one is settled"
    else bad "11: ... and says how one is settled" "koto exited $MDRC, ${#MD} bytes; stderr: $(head -c 300 "$T/md.err"); read: $(head -c 600 <<< "$MD")"; fi
    eq "11: settling one leaves the other" "0 left=1" "$(OUT=$(cd "$WD" && bash "$PS/set-aside.sh" --session "$B" --settle notes:all 2> "$T/w.err"); echo "$? $(line left | sed 's/^/left=/')")"
    if [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] && [ "$(at --with-data '{"choice":"hold"}')" = wait ]; then ok "11: it drives on to wait"
    else bad "11: it drives on to wait" "$(now_at) $(cat "$T/tick.err")"; fi
    : > "$NS/calls.log"
    NS_HID=$C_ID successor again-successor-2
    eq "11: the first successor hands the run on" "0 $C_ID" "$SRC $(kctx "$B" coord/successor_id)"
    opener_from again "$C_ID" --dispatched-by "$B"
    eq "11: the second successor takes it over, told only what is left" "0 continued $B holdings:moved-1" "$ORC $(line outcome) $(line predecessor) $(line set_aside)"
    eq "11: ... with its value as it was written" "plugins" "$(kctx "$SB" coord/set-aside.json | jq -r '.[0].value.lane')"
    export CLAUDE_CODE_SESSION_ID=$C_ID
    to_reconcile "$SB" > /dev/null
    eq "11: ... and its own report names it" "holdings:moved-1" "$(aside_of "$SB")"
    export CLAUDE_CODE_SESSION_ID=$A_ID
fi

# ---- 12. a hand-over key that can't be read ------------------------------------------------
# A koto whose reads of key FK_KEY on run FK_RUN fail as a bucket's do: with
# an exit code that is neither koto's for a missing key nor its `exists` no.
mkdir -p "$T/fk"
cat > "$T/fk/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1-}" = context ] && [ -n "\${FK_KEY-}" ] && [ "\${3-}" = "\${FK_RUN-}" ]; then
    case "\${2-}" in get|exists|list) case " \$* " in *" \$FK_KEY "*) echo '{"error":"the bucket could not be reached"}'; exit 7 ;; esac ;; esac
fi
exec "$(command -v koto)" "\$@"
EOF
chmod +x "$T/fk/koto"
# unread <label> <name> <run> <key> [flags...]: the successor's start with
# that key unreadable: it stops, names the key, opens no run and writes
# nothing. Taken for a missing key, the start without --dispatched-by carries
# a run handed to it, or starts a finished one again.
unread() {
    local before ctx
    before=$(runs_of "$2"); ctx=$(cd "$WD" && koto context list "$3" 2>/dev/null)
    PATH="$T/fk:$PATH" FK_RUN=$3 FK_KEY=$4 opener_from "$2" "$B_ID" "${@:5}"
    eq "$1: with $4 unreadable the start stops" "1 takeover_read " "$((ORC != 0)) $(line failed) $(line outcome)"
    grep -q "$4 couldn't be read.*bucket could not be reached" "$T/open.err" && ok "$1: ... naming the key and koto's reason" || bad "$1: ... naming the key and koto's reason" "$(cat "$T/open.err")"
    eq "$1: ... with no run opened and nothing written" "$before||$ctx" "$(runs_of "$2")|$(superseded_by "$3")|$(cd "$WD" && koto context list "$3" 2>/dev/null)"
}
# A koto whose first get of LK_KEY on LK_RUN answers as for a key the run
# hasn't yet, as when the dispatch writes it just after the opener reads: the
# listing that follows then finds it.
mkdir -p "$T/lk"
cat > "$T/lk/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1-}" = context ] && [ "\${2-}" = get ] && [ "\${3-}" = "\${LK_RUN-}" ] && [ "\${4-}" = "\${LK_KEY-}" ] &&
    [ -n "\${LK_RUN-}" ] && mkdir "$T/lk/done" 2>/dev/null; then
    echo '{"error":"context key not found"}'; exit 3
fi
exec "$(command -v koto)" "\$@"
EOF
chmod +x "$T/lk/koto"
if wanted 12 && hrun unread; then
    A=$S
    successor unread-successor-1
    at --with-data '{"event":"end"}' > /dev/null
    eq "12: the run ended, handed over" "done_succeeded handed_over" "$(now_at) $(kctx "$A" outcome)"
    unread "12 named" unread "$A" coord/successor_id --dispatched-by "$A"
    unread 12 unread "$A" coord/successor_id
    unread 12 unread "$A" outcome
    rm -rf "$T/lk/done"
    PATH="$T/lk:$PATH" LK_RUN=$A LK_KEY=coord/successor_id opener_from unread "$B_ID" --dispatched-by "$A"
    eq "12: once it reads, the successor takes the run over, its id read again when it appeared between the read and the listing" \
        "0 continued $A  yes" "$ORC $(line outcome) $(line predecessor) $(line carried) $([ -d "$T/lk/done" ] && echo yes)"
    lane_carried 12
fi
if wanted 12 && hrun unreadlate; then
    A=$S
    successor unreadlate-successor-1
    late_claim "$A" > /dev/null
    at --with-data '{"event":"end"}' > /dev/null
    eq "12: a run whose successor is late ends stopped" stopped "$(kctx "$A" outcome)"
    unread "12 late" unreadlate "$A" coord/successor_late
    unread "12 late" unreadlate "$A" outcome
    finished_refused "12 late" unreadlate "$A"
fi

# ---- 13. the run finishes while its late successor is taking it over -----------------------
# A koto that, once, ends the run as its own driver just before the opener
# itself reads its state, which it does only for the fence (the scripts that
# tell it the run is live read theirs earlier).
mkdir -p "$T/ek"
cat > "$T/ek/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1-}" = status ] && [ "\${2-}" = "\${EK_RUN-}" ] && [ -n "\${EK_RUN-}" ] &&
    case "\$(ps -o command= -p "\$PPID")" in *coordinate-open.sh*) true ;; *) false ;; esac && mkdir "$T/ek/done" 2>/dev/null; then
    (cd "$T/work" && CLAUDE_CODE_SESSION_ID=$A_ID "$(command -v koto)" next "\$EK_RUN" --with-data '{"event":"end"}' --no-cleanup) > "$T/ek/out" 2>&1
fi
exec "$(command -v koto)" "\$@"
EOF
chmod +x "$T/ek/koto"
if wanted 13 && hrun ending; then
    A=$S
    successor ending-successor-1
    late_claim "$A" > /dev/null
    eq "13: the late successor's claim is kept, and the run is live" "$B_ID wait" "$(kctx "$A" coord/successor_late) $(now_at)"
    BEFORE=$(runs_of ending)
    PATH="$T/ek:$PATH" EK_RUN=$A opener_from ending "$B_ID" --dispatched-by "$A"
    eq "13: the run stopped while the start was under way" stopped "$(kctx "$A" outcome)"
    eq "13: ... so the start is refused, the run finished" "1 run-finished " "$((ORC != 0)) $(line reason) $SB"
    eq "13: ... with no run opened, and the finished one not fenced" "$BEFORE|" "$(runs_of ending)|$(superseded_by "$A")"
fi

# ---- 14. a dispatch killed during the launch -----------------------------------------------
if wanted 14 && hrun killed; then
    A=$S
    : > "$NS/hang-launch"
    successor killed-successor-1 & DP=$!
    n=0; while [ ! -s "$NS/launch.pid" ] && [ $n -lt 300 ]; do sleep 0.2; n=$((n + 1)); done
    LOCK="$T/.niwa/dispatch-briefs/.successor.$A.lock"
    kill -9 "$(cat "$LOCK")" "$(cat "$NS/launch.pid")" 2>/dev/null
    wait "$DP" 2>/dev/null
    rm -f "$NS/hang-launch"
    eq "14: the killed dispatch left its lock, the row and the deadline, and no id" "yes dispatching killed-successor-1 $TODAY yes " \
        "$([ -f "$LOCK" ] && echo yes) $(succ_value "$A") $([ -n "$(kctx "$A" coord/handover_by)" ] && echo yes) $(kctx "$A" coord/successor_id)"
    expire "$A"
    ST=$(settle "$A"); rc=$?
    eq "14: the settle takes the dead lock over and ends the wait" "0 handover=still_listed topic=killed-successor-1 session=killed_successor_1-""1a2b3c4d" "$rc $(head -1 <<< "$ST")"
    eq "14: ... so the check has nothing waiting, and the lock is gone" "armed=not-needed gone" "$(check "$A") $([ -f "$LOCK" ] || echo gone)"
    printf '%s\n' "$$" > "$LOCK"; expire "$A"
    settle "$A" > /dev/null; eq "14: a lock a live process holds is left to it" "2 $$" "$? $(cat "$LOCK")"
    rm -f "$LOCK"; settle "$A" > /dev/null
    opener_from killed "$B_ID" --dispatched-by "$A"
    eq "14: the successor whose id was never kept still takes the live run over" "0 continued $A" "$ORC $(line outcome) $(line predecessor)"
    lane_carried 14
fi
if wanted 14 && hrun cut; then
    A=$S
    successor cut-successor-1
    # As a dispatch killed before it kept the id leaves it.
    koto context remove "$A" coord/successor_id; koto context remove "$A" coord/successor
    expire "$A"; settle "$A" > /dev/null
    at --with-data '{"event":"end"}' > /dev/null
    BEFORE=$(runs_of cut)
    opener_from cut "$B_ID" --dispatched-by "$A"
    eq "14: a successor with no id kept is refused once the run has finished" "stopped 1 run-finished" "$(kctx "$A" outcome) $((ORC != 0)) $(line reason)"
    eq "14: ... with no run opened" "$BEFORE" "$(runs_of cut)"
fi

# ---- 15. the dispatch run again after the deadline -------------------------------------------
if wanted 15 && hrun redo; then
    A=$S
    successor redo-successor-1
    eq "15: the hand-over expires with its successor still listed" "handover=still_listed" "$(late_claim "$A")"
    N=$(grep -c '^dispatch$' "$NS/calls.log")
    successor redo-successor-1
    eq "15: the same dispatch again launches nothing" "0 session=redo_successor_1-""1a2b3c4d $N" "$SRC $(head -1 <<< "$SO") $(grep -c '^dispatch$' "$NS/calls.log")"
    LEFT=$(( $(kctx "$A" coord/handover_by || echo 0) - $(date +%s) ))
    if [ "$LEFT" -gt 1700 ] && [ "$LEFT" -le 1800 ]; then ok "15: ... and sets a new deadline"; else bad "15: ... and sets a new deadline" "left=$LEFT"; fi
    grep -q "wait-watch.sh --check --session $A" "$T/succ.err" && ok "15: ... saying how to arm the watcher" || bad "15: ... saying how to arm the watcher" "$(cat "$T/succ.err")"
    eq "15: the check counts it down" "armed=no 1" "$(check "$A" | head -1) $(check "$A" | grep -c '^handover=waiting left=')"
    BY=$(kctx "$A" coord/handover_by); successor redo-successor-1
    eq "15: run once more it keeps that deadline" "$BY" "$(kctx "$A" coord/handover_by)"
    eq "15: that deadline expires too, the successor still listed" "handover=still_listed" "$(late_claim "$A")"
    opener_from redo "$B_ID" --dispatched-by "$A"
    eq "15: the successor takes the run over when it comes" "0 continued $A" "$ORC $(line outcome) $(line predecessor)"
    # The run, now taken over, can keep no new deadline: the dispatch run
    # again says who took it over, every time, instead of a deadline error.
    N=$(grep -c '^dispatch$' "$NS/calls.log")
    successor redo-successor-1
    eq "15: the dispatch run again after the takeover names the run that took over" "0 $SB $N" "$SRC $(sed -n 's/^taken_over=//p' <<< "$SO") $(grep -c '^dispatch$' "$NS/calls.log")"
    successor redo-successor-1
    eq "15: ... and again" "0 $SB" "$SRC $(sed -n 's/^taken_over=//p' <<< "$SO")"
fi

echo; echo "handover-deadline engine: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
