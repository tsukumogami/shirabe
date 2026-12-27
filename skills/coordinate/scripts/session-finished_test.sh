#!/usr/bin/env bash
# session-finished_test.sh -- session-finished.sh against a stand-in koto and a
# stand-in listing: every refusal by its exit code and key, and by a piece of
# its text where refusals share a key, both repeated runs, and what is written
# (nothing, on a refusal).
# session-finished_engine_test.sh makes the cases that rest on koto's own
# answers with the real koto.
#
# The stand-in koto answers from files under $F: `origin`, `list`, `judg` (the
# dispatcher's judgments) and store/<session>/, which holds a session's
# `status`, `open` (its open questions), `keys/` (its context), `rows` (its
# Holdings) and log; `fail` there breaks its context, `listing` is what koto
# says its keys are, `migrated` moves it to
# another host (with anything in it, that is koto's answer), and `detail-fails`
# holds what koto says when it can't tell. `agents` is Claude Code's listing, and
# agents.fail breaks it. A file fail-<command>-<subcommand> makes that command
# fail,
# no-<command>-<subcommand> makes koto lack it, `hook` is run by `decisions
# open`, `late` by `decisions record` once it has written, and `listed` by
# `session list` once it has answered; with `lost`,
# that write is lost, with `nodir`, `session dir` prints nothing, and `dir` is
# another path to the store for it to print. `list.err` is what `session list`
# says on stderr, and `written` logs the writes.
#
# Usage: bash skills/coordinate/scripts/session-finished_test.sh
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P) || exit 1
unset DC_CLAUDE_HOME DC_CLAUDE_CLI CLAUDE_CLI KOTO_BIN SESSION_FINISHED_SEARCH_SECS
SCRIPT=${SESSION_FINISHED_SCRIPT:-$HERE/session-finished.sh}
export F="$T/f" TZ=UTC

W=$(printf '%s-0000-4000-8000-%012d' aaaaaaaa 1)
ME=$(printf '%s-0000-4000-8000-%012d' bbbbbbbb 2)
OTHER=$(printf '%s-0000-4000-8000-%012d' cccccccc 3)
RUN=coordinate-alpha-20260101T000000Z
RUN2=coordinate-beta-20260101T000000Z
JOB=${W:0:8}
export CLAUDE_CODE_SESSION_ID=$ME

mkdir -p "$T/bin"
cat >"$T/bin/koto" <<'EOF'
#!/usr/bin/env bash
c="$1-${2:-}"
case "$1" in status | dashboard) c=$1 ;; esac
for a in "$@"; do
    [ "$a" != --help ] || { [ ! -e "$F/no-$c" ] || { echo "no such command" >&2; exit 2; }; exit 0; }
done
[ ! -e "$F/fail-$c" ] || { echo '{"error":"the stand-in fails"}'; exit 1; }
s="$F/store/${3:-none}"
case "$c" in
    session-origin) cat "$F/origin" ;;
    session-list) cat "$F/list"; [ ! -e "$F/list.err" ] || cat "$F/list.err" >&2; [ ! -e "$F/listed" ] || bash "$F/listed" ;;
    session-dir) if [ -e "$F/dir" ]; then echo "$(cat "$F/dir")/$3"; elif [ ! -e "$F/nodir" ]; then echo "$s"; fi ;;
    status) cat "$F/store/$2/status"; ! grep -q '"error"' "$F/store/$2/status" ;;
    dashboard)
        if [ -e "$F/store/$2/detail-fails" ]; then cat "$F/store/$2/detail-fails"; exit 1
        elif [ -s "$F/store/$2/migrated" ]; then cat "$F/store/$2/migrated"
        elif [ -e "$F/store/$2/migrated" ]; then echo '{"migrated":{}}'; else echo '{}'; fi ;;
    context-list)
        [ ! -e "$s/fail" ] || exit 1
        [ ! -e "$s/listing" ] || { cat "$s/listing"; exit 0; }
        [ -d "$s/keys" ] || { echo '[]'; exit 0; }
        (cd "$s/keys" && find . -type f | sed 's|^\./||' | jq -Rn --arg p "$5" '[inputs | select(startswith($p))]') ;;
    context-get) cat "$s/keys/$4" ;;
    decisions-list) cat "$F/judg" ;;
    decisions-open)
        [ ! -e "$F/hook" ] || bash "$F/hook"
        if [ -e "$F/store/$4/open" ]; then cat "$F/store/$4/open"; else jq -nc --arg a "$4" '{at: $a, questions: [], v: 1}'; fi ;;
    decisions-record)
        what=
        for a in "$@"; do case "$a" in what=*) what=${a#what=} ;; esac; done
        echo "$*" >>"$F/written"
        id=$(printf '%012d' "$(($(jq '.decisions | length' "$F/judg") + 1))")
        [ -e "$F/lost" ] || jq -c --arg i "$id" --arg w "$what" '.decisions += [{id: $i, status: "in-effect", decision:
            {kind: "judgment", outcome: "settled", subject: {what: $w}, time: (now | todate), decider: {harness: {value: "x"}}}}]' "$F/judg" >"$F/judg.new"
        [ -e "$F/lost" ] || mv "$F/judg.new" "$F/judg"
        [ ! -e "$F/late" ] || bash "$F/late"
        jq -nc --arg i "$id" '{id: $i}' ;;
    *) echo "stand-in koto: $*" >&2; exit 9 ;;
esac
EOF
cat >"$T/bin/listing" <<'EOF'
#!/usr/bin/env bash
[ ! -e "$F/agents.fail" ] || exit 1
cat "$F/agents"
EOF
cat >"$T/bin/rows" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null # takes any input it is given, which mustn't be the list of runs
cat "$F/store/$3/rows"
EOF
chmod +x "$T/bin/koto" "$T/bin/listing" "$T/bin/rows"
export KOTO_BIN="$T/bin/koto" DC_CLAUDE_CLI="$T/bin/listing" DC_RECORD_HOLDING="$T/bin/rows" DC_CLAUDE_HOME="$T/claude"

ago() { jq -rn --argjson n "$1" 'now - $n | todate'; }
# aged <seconds> <file>...: the files as last changed that long ago.
aged() { local at; at=$(jq -rn --argjson n "$1" 'now - $n | strftime("%Y%m%d%H%M.%S")'); shift; touch -t "$at" "$@"; }
origin() { jq -nc --arg s "anchor-$W" --arg d "anchor-${1:-$ME}" '{session: $s, via: "x", origin: {state: "dispatched", dispatcher: $d, dispatcher_kind: "anchor"}}' >"$F/origin"
    jq -nc --arg d "anchor-${1:-$ME}" '{session: $d, v: 1, decisions: []}' >"$F/judg"; }
# judged <what> <seconds ago> [status]: one more judgment in the dispatcher's anchor.
judged() {
    jq -c --arg w "$1" --arg t "$(ago "$2")" --arg s "${3:-in-effect}" --arg who "$OTHER" '.decisions += [{id: "0000000000\(.decisions | length + 10)",
        status: $s, decision: {kind: "judgment", outcome: "settled", subject: {what: $w}, time: $t, decider: {harness: {value: $who}}}}]' "$F/judg" >"$F/j" && mv "$F/j" "$F/judg"
}
# state <jq program>, turns <line>..., stands <state> <seconds ago>: the job's
# record, more lines of the transcript, one more timeline entry. The first and
# last leave the job's files as last changed a minute ago (settle).
settle() { aged 60 "$DIR/state.json" "$DIR/timeline.jsonl"; }
state() { jq -c "$1" "$DIR/state.json" >"$F/s" && mv "$F/s" "$DIR/state.json" && settle; }
turns() { printf '%s\n' "$@" >>"$LOG"; }
stands() { jq -nc --arg s "$1" --arg t "$(ago "$2")" '{state: $s, at: $t}' >>"$DIR/timeline.jsonl"; settle; }
says() { jq -nc --arg t "$(ago "$1")" --arg r "${2:-end_turn}" '{type: "assistant", timestamp: $t, message: {stop_reason: $r, content: []}}'; }
asks() { jq -nc --arg t "$(ago "$1")" '{type: "user", timestamp: $t, message: {content: "go on"}}'; }
queued() { jq -nc --arg t "$(ago 80)" --arg o "$1" '{type: "queue-operation", operation: $o, timestamp: $t}'; }
# run_of <run> [driver] [row object]...: a live coordinator run and its rows.
run_of() {
    local r=$1 s="$F/store/$1"
    mkdir -p "$s/keys/record"
    echo '{"is_terminal":false}' >"$s/status"
    echo '{"schema_version":1}' >"$s/koto-$r.state.jsonl"
    if [ -n "${2:-}" ]; then jq -nc --arg d "$2" '{driver: $d}'; else echo '{}'; fi >"$s/keys/record/meta"
    shift; [ $# -eq 0 ] || shift
    printf '%s\n' "$@" | jq -cs . >"$s/rows"
    jq -c --arg r "$r" '. + [{id: $r, parent_workflow: null}]' "$F/list" >"$F/l" && mv "$F/l" "$F/list"
}
row() { jq -nc --arg i "${1:-}" --arg p "${2:-message}" '{worker: "w", return_path: $p} + (if $i == "" then {} else {identity: {session_id: $i}} end)'; }
leg() { mkdir -p "$F/store/$1/keys/legs/req"; jq -nc --arg h "$2" '{request: "req", leg: "l", topic: "w", harness_id: $h}' >"$F/store/$1/keys/legs/req/l"; }
coordinator() { jq -nc --arg v "$2" '[{key: "coordinator", value: $v}]' >"$F/store/$1/keys/record/run"; }
name_me() { mkdir -p "$DC_CLAUDE_HOME/jobs/${ME:0:8}"; jq -nc --arg s "$ME" --arg n "$1" '{sessionId: $s, name: $n, state: "working"}' >"$DC_CLAUDE_HOME/jobs/${ME:0:8}/state.json"; }
# broken <program> <pattern> <exit>: that program, failing when its arguments
# match the pattern. It names the real one by its path.
broken() { printf '#!/usr/bin/env bash\ncase "$*" in %s) exit %s ;; esac\nexec "%s" "$@"\n' "$2" "$3" "$(command -v "$1")" >"$T/bin/$1.new"; mv "$T/bin/$1.new" "$T/bin/$1"; chmod +x "$T/bin/$1"; }
# question <session> <harness id> [open]: a question's record in that session.
question() {
    mkdir -p "$F/store/$1/ctx/koto/decisions"
    jq -n --arg h "$2" '{kind: "escalate", decider: {harness: {value: $h}}}' >"$F/store/$1/ctx/koto/decisions/000000000007"
    [ -z "${3:-}" ] || jq -nc --arg a "$1" '{at: $a, v: 1, questions: [{id: "000000000007", session: $a, identity: "q7"}]}' >"$F/store/$1/open"
}

# fresh: a worker this session dispatched, stopped a minute ago with nothing
# open: the case in which the script records.
fresh() {
    chmod -R u+rwx "$F" "$DC_CLAUDE_HOME" 2>/dev/null
    rm -rf "${F:?}" "${DC_CLAUDE_HOME:?}"
    DIR=$DC_CLAUDE_HOME/jobs/$JOB
    LOG=$DC_CLAUDE_HOME/projects/p/$W.jsonl
    mkdir -p "$F/store/anchor-$W" "$DIR" "${LOG%/*}"
    echo '[]' >"$F/list"
    origin
    jq -nc --arg j "$JOB" '[{id: "00000000"}, {id: $j}]' >"$F/agents"
    jq -nc --arg s "$W" --arg t "$(ago 60)" '{state: "done", tempo: "idle", updatedAt: $t, sessionId: $s, needs: null}' >"$DIR/state.json"
    : >"$DIR/timeline.jsonl"
    stands working 90
    stands done 60
    turns "$(asks 90)" "$(says 61)"
}
OUT= ERR= RC=
call() { OUT=$(bash "$SCRIPT" "${1-$W}" 2>"$T/stderr"); RC=$?; ERR=$(cat "$T/stderr"); }
writes() { if [ -e "$F/written" ]; then wc -l <"$F/written" | tr -d ' '; else echo 0; fi; }
# refused <name> <exit> <key> [text]: the call refuses so and writes nothing.
refused() {
    call
    if [ "$RC" = "$2" ] && [ "$(writes)" = 0 ] && case "$ERR" in *"session-finished: refused: $3: "*"${4:-}"*) true ;; *) false ;; esac; then ok "$1"
    else bad "$1" "want exit $2, $3 [${4:-}], no write; got exit $RC, $(writes) write(s), [$OUT] [$ERR]"; fi
}
# recorded <name> [text on stderr]: the call records once, into that anchor.
recorded() {
    call
    if [ "$RC" = 0 ] && [ "$(writes)" = 1 ] && case "$OUT" in "session-finished: recorded: anchor-"*) true ;; *) false ;; esac \
        && case "$ERR" in *"${2:-}"*) true ;; *) false ;; esac; then ok "$1"
    else bad "$1" "want one record, [${2:-}]; got exit $RC, $(writes) write(s), [$OUT] [$ERR]"; fi
}

# ---- the call itself --------------------------------------------------------
fresh; recorded "a worker this session dispatched, stopped with nothing open, is recorded"
eq "the record is a settled judgment in the dispatcher's anchor" \
    "decisions record anchor-$ME --kind judgment --outcome settled --subject what=finished:$W" "$(cat "$F/written")"
eq "a record that counts prints nothing on stderr" "" "$ERR"
fresh; call not-an-id; eq "an argument that isn't a session id is a usage error" 64 "$RC"
bash "$SCRIPT" >/dev/null 2>&1; eq "no argument is a usage error" 64 "$?"
bash "$SCRIPT" "$W" "$W" >/dev/null 2>&1; eq "two arguments are a usage error" 64 "$?"
fresh; KOTO_BIN=$T/none refused "without koto" 2 koto-missing "not on PATH"
for c in status dashboard session-origin session-list session-dir context-list context-get decisions-list decisions-open decisions-record; do
    fresh; touch "$F/no-$c"; refused "a koto without ${c/-/ }" 2 koto-missing "${c/-/ }\`: no such command"
done
mkdir -p "$T/nojq"
for b in bash dirname readlink sed cat; do ln -sf "$(command -v $b)" "$T/nojq/$b"; done
fresh; call_path=$PATH; PATH=$T/nojq; bash "$SCRIPT" "$W" >/dev/null 2>"$T/nojq.err"; RC=$?; PATH=$call_path
eq "without jq" "2 jq is not on PATH" "$RC $(sed -n 's/.*refused: tools: \(jq is not on PATH\).*/\1/p' "$T/nojq.err")"
fresh; TMPDIR=$T/none refused "without a place for temporary files" 2 tools "mktemp failed"
fresh; CLAUDE_CODE_SESSION_ID='' refused "a caller with no session id" 1 caller-id
fresh; CLAUDE_CODE_SESSION_ID='a b' refused "a caller whose session id isn't one" 1 caller-id

# ---- the dispatcher ---------------------------------------------------------
fresh; touch "$F/fail-session-origin"; refused "koto can't say who dispatched it" 2 origin "can't say"
fresh; echo '{"session":"x"}' >"$F/origin"; refused "an answer on the dispatcher about another session" 2 origin "isn't one"
fresh; jq -c '.origin.dispatcher_kind = "session"' "$F/origin" >"$F/o"; mv "$F/o" "$F/origin"; refused "a dispatcher that isn't an anchor" 2 origin "isn't one"
for s in none unrecorded; do
    fresh; jq -nc --arg s "anchor-$W" --arg o $s '{session: $s, origin: {state: $o}}' >"$F/origin"; refused "no dispatcher ($s)" 1 no-dispatcher
done

# ---- who may record ---------------------------------------------------------
fresh; origin "$OTHER"; refused "another session dispatched it, and no run holds it" 1 not-dispatcher
fresh; touch "$F/fail-session-list"; refused "koto can't list its sessions" 2 runs "can't list"
fresh; echo '{}' >"$F/list"; refused "a list of sessions that isn't one" 2 runs "isn't one"

fresh; origin "$OTHER"; run_of $RUN "$ME" "$(row "$W")"; recorded "the driver of the run whose row keeps the id"
eq "it goes into the dispatcher's anchor, not the driver's" 1 "$(grep -c "record anchor-$OTHER " "$F/written")"
fresh; run_of $RUN "$ME" "$(row "" "leg req:l")"; leg $RUN "$W"; recorded "the id is kept by the leg alone"
fresh; run_of $RUN "$ME" "$(row "$W" "leg req:l")"; leg $RUN "$W"; recorded "the row and its leg agree"
fresh; run_of $RUN "$ME" "$(row "$W" "leg req:l")"; leg $RUN "$OTHER"; refused "the row and its leg differ" 1 row-ids
fresh; run_of $RUN "$ME" "$(row "$OTHER" "leg req:l")"; leg $RUN "$W"; refused "the leg and its row differ" 1 row-ids
fresh; run_of $RUN "$ME" "$(row)"; refused "the caller's run has a row that keeps no id" 1 no-row
fresh; run_of $RUN "$ME" "$(row "$OTHER")"; refused "the caller's run has only another worker's row" 1 no-row
fresh; run_of $RUN "" "$(row "$OTHER")"; name_me me; coordinator $RUN me; refused "the caller drives a run by its coordinator row" 1 no-row
fresh; run_of $RUN "$OTHER" "$(row "$W")"; refused "the run has another driver" 10 driver "$RUN is driven by"
fresh; run_of $RUN "$ME" "$(row "$W")"; run_of $RUN2 "$ME" "$(row "$W")"; refused "two live runs hold it" 1 several-runs "$RUN $RUN2"

# The cases the driver check lets pass (no caller id is above).
fresh; run_of $RUN "$ME"; rm "$F/store/$RUN/keys/record/meta"; leg $RUN "$W"; refused "the run has no record" 1 no-record
eq "and that is all it prints" 1 "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')"
fresh; run_of $RUN "" "$(row "$W")"; coordinator $RUN me; refused "no driver, and the caller's name can't be read" 1 caller-name
fresh; run_of $RUN "" "$(row "$W")"; name_me me; refused "no driver, and no coordinator row" 1 coordinator-row
fresh; run_of $RUN "" "$(row "$W")"; name_me me; coordinator $RUN ""; refused "no driver, and an empty coordinator row" 1 coordinator-row
fresh; run_of $RUN "" "$(row "$W")"; name_me me; coordinator $RUN other; refused "no driver, and a coordinator row naming another" 10 driver "row names other"
fresh; run_of $RUN "" "$(row "$W")"; name_me me; coordinator $RUN me; recorded "no driver, and a coordinator row naming the caller"

# Runs that ended speak for nobody; one that was taken over or moved to another
# host stops the driver it had here.
ends() { jq -nc --arg t "$2" '{type: $t}' >>"$F/store/$1/koto-$1.state.jsonl"; }
fresh; run_of $RUN "$ME" "$(row "$W")"; ends $RUN session_superseded; refused "the former driver of a run that was taken over" 1 run-taken-over "$RUN"
fresh; run_of $RUN "$OTHER" "$(row "$W")"; ends $RUN session_superseded; run_of $RUN2 "$ME" "$(row "$W")"; recorded "the successor's run counts, not the one it took over"
fresh; run_of $RUN "$OTHER" "$(row "$W")"; ends $RUN workflow_cancelled; recorded "a cancelled run holds nobody"
fresh; run_of $RUN "$OTHER" "$(row "$W")"; echo '{"is_terminal":true}' >"$F/store/$RUN/status"; recorded "a finished run holds nobody"
fresh; run_of $RUN "$OTHER" "$(row "$W")"; touch "$F/store/$RUN/migrated"; recorded "a run moved to another host holds nobody"
fresh; run_of $RUN "$OTHER" "$(row "$W")"; touch "$F/store/$RUN/migrated"; echo '{"error":"session_migrated"}' >"$F/store/$RUN/status"; recorded "so does a run whose status names the move"
fresh; run_of $RUN "$ME" "$(row "$W")"; touch "$F/store/$RUN/migrated"; refused "the driver of a run moved to another host" 1 run-moved "$RUN"
fresh; run_of $RUN "$ME"; echo '{"error":"session_migrated"}' >"$F/store/$RUN/status"; refused "the same when the run's status names the move" 1 run-moved "$RUN"
fresh; run_of $RUN "$ME"; touch "$F/store/$RUN/migrated"; run_of $RUN2 "$ME" "$(row "$W")"; recorded "a live run that holds the worker counts, whatever run moved"
fresh; run_of $RUN "$OTHER"; touch "$F/store/$RUN/migrated"; : >"$F/store/$RUN/keys/record/meta"; refused "who drove a run that moved can't be read" 2 run-unreadable "who drives the coordinator run $RUN can't be read"
fresh; run_of $RUN "$OTHER"; touch "$F/store/$RUN/migrated" "$F/store/$RUN/fail"; refused "the keys of a run that moved can't be listed" 2 run-unreadable "one of these may: the coordinator run $RUN can't be read"

# A run that can't be read, with and without another that holds the worker.
unreadable() {
    case "$1" in
        status) rm "$F/store/$RUN2/status" ;;
        move) echo '{"error":"no detail"}' >"$F/store/$RUN2/detail-fails" ;;
        detail) echo '{"migrated":true}' >"$F/store/$RUN2/migrated" ;;
        log) echo '{"type":' >>"$F/store/$RUN2/koto-$RUN2.state.jsonl" ;;
        keys) touch "$F/store/$RUN2/fail" ;;
        rows) rm "$F/store/$RUN2/rows" ;;
        two-lists) echo '[] []' >"$F/store/$RUN2/rows" ;;
        leg) row "" "leg req:l" | jq -cs . >"$F/store/$RUN2/rows"; mkdir -p "$F/store/$RUN2/keys/legs/req"; echo x >"$F/store/$RUN2/keys/legs/req/l" ;;
        listed) echo "warning: the header of session $RUN2 can't be read, so it isn't listed" >"$F/list.err"
            jq -c --arg r $RUN2 'map(select(.id != $r))' "$F/list" >"$F/l" && mv "$F/l" "$F/list" ;;
    esac
}
for how in status move detail log keys rows two-lists leg listed; do
    fresh; run_of $RUN2 "$OTHER"; unreadable $how; refused "a run that can't be read ($how), and none holds the worker" 2 run-unreadable "$RUN2"
    fresh; run_of $RUN "$ME" "$(row "$W")"; run_of $RUN2 "$OTHER"; unreadable $how
    recorded "a run that can't be read ($how), and another holds the worker" "session-finished: warning: run-unreadable: the coordinator run $RUN2 can't be read"
done
fresh; run_of $RUN "$OTHER" "$(row "$W")"; run_of $RUN2 "$OTHER"; unreadable status; refused "an unreadable run opens nothing for a caller who isn't the driver" 10 driver "$RUN is driven by"
fresh; for r in $RUN $RUN2; do run_of $r "$OTHER"; rm "$F/store/$r/status"; done; refused "two runs that can't be read are both named" 2 run-unreadable "one of these may: the coordinator run $RUN can't be read: "
eq "each with what was wrong" 2 "$(printf '%s\n' "$ERR" | grep -oE "coordinate-(alpha|beta)-[0-9TZ]* can't be read: [^;]*not in a form" | wc -l | tr -d ' ')"
eq "and the line has no empty part" 0 "$(printf '%s\n' "$ERR" | grep -c '; ;')"
fresh; run_of $RUN ""; coordinator $RUN someone; refused "who drives a run can't be read" 2 run-unreadable "who drives"
for m in '{"driver":""}' '{"driver":null}' '[]' '{} {}' ''; do
    fresh; run_of $RUN "$OTHER"; printf '%s' "$m" >"$F/store/$RUN/keys/record/meta"; refused "a run whose record is ${m:-an empty file}" 2 run-unreadable "one of these may"
done
fresh; run_of $RUN "$ME" "$(row "$W")"; : >"$F/store/$RUN/keys/record/meta"; refused "the record of the run that would hold it is an empty file" 2 run-unreadable "$RUN can't be read: jq: error"
fresh; run_of $RUN "$OTHER"; ends $RUN session_superseded; : >"$F/store/$RUN/keys/record/meta"; refused "the record of a run that was taken over is an empty file" 2 run-unreadable "who drives"
fresh; run_of $RUN ""; name_me me; : >"$F/store/$RUN/keys/record/run"; refused "a run whose row file is an empty file" 2 run-unreadable "who drives"
fresh; run_of $RUN "" "$(row "$W")"; name_me me; : >"$F/store/$RUN/keys/record/run"; refused "the same in the run that holds it" 10 driver "record/run isn't exactly one JSON document"
fresh; run_of $RUN "$ME" "$(row "$W")"; : >"$F/store/$RUN/keys/record/run"; recorded "with a driver stored an empty row file isn't read"
fresh; echo '{' >"$F/list"; refused "koto's list of sessions is cut short" 2 runs "script knows: jq: "
fresh; : >"$F/list"; refused "koto's list of sessions is empty text" 2 runs "isn't one"
fresh; run_of $RUN ""; name_me me; echo '{}' >"$F/store/$RUN/keys/record/run"; refused "a run whose coordinator row can't be read" 2 run-unreadable "who drives"
fresh; run_of $RUN "not-an-id"; refused "a run whose driver isn't a session id" 2 run-unreadable "its driver isn't a Claude session id"
fresh; run_of $RUN ""; coordinator $RUN me; refused "a run by its coordinator row, and the caller's name can't be read" 2 run-unreadable "this session's name can't be read"
fresh; echo "warning: something else" >"$F/list.err"; refused "a warning that names no session" 2 run-unreadable "something else"
fresh; echo "warning: the header of session other can't be read, so it isn't listed" >"$F/list.err"; recorded "a session that isn't a coordinator run can't hold a worker"
fresh; run_of $RUN "$ME" "$(row "$W")"; echo '{"error":"no detail"}' >"$F/store/$RUN/detail-fails"; refused "whether the caller's own run has moved can't be read" 2 run-unreadable "no detail"
fresh; echo "warning: the header of session $RUN can't be read" >"$F/w"; printf '%s' "$(cat "$F/w")" >"$F/list.err"; refused "a warning without a line end" 2 run-unreadable "$RUN"

# A key that isn't exactly one JSON document can't be read. The refusal says
# which key it is.
fresh; run_of $RUN "$OTHER"; printf '{} {}' >"$F/store/$RUN/keys/record/meta"; refused "a record of two documents is named" 2 run-unreadable "its record is not one JSON object"
for how in doubled empty; do
    for held in row alone; do
        fresh; run_of $RUN "$OTHER" "$(row "" "leg req:l")"; leg $RUN "$W"
        [ $held = row ] || rm "$F/store/$RUN/keys/record/meta"
        l="$F/store/$RUN/keys/legs/req/l"; cp "$l" "$F/leg"
        case $how in doubled) cat "$F/leg" "$F/leg" >"$l" ;; empty) : >"$l" ;; esac
        refused "a leg key that is $how ($held), and none holds the worker" 2 run-unreadable "legs/req/l isn't exactly one JSON object"
        run_of $RUN2 "$ME" "$(row "$W")"; recorded "a leg key that is $how ($held), and another holds the worker" "warning: run-unreadable: the coordinator run $RUN can't be read"
    done
done

# A run whose list of stored keys is lost: koto answers with none, though the
# keys' files are still there. koto's own files there are no keys.
# lost_list <run> <key>: the list is lost, and the file of that key is left.
lost_list() { rm -rf "$F/store/$1/keys"; mkdir -p "$F/store/$1/ctx/koto/links/dispatched-by" "$F/store/$1/ctx/$(dirname "$2")"; echo '{}' >"$F/store/$1/ctx/$2"; }
for k in record/meta record/holdings legs/req/l; do
    fresh; run_of $RUN "$OTHER" "$(row "$W")"; lost_list $RUN $k; refused "a run whose list of keys is lost ($k), and none holds the worker" 2 run-unreadable "the coordinator run $RUN can't be read: its list of stored keys is lost"
done
fresh; run_of $RUN2 "$OTHER"; lost_list $RUN2 record/meta; run_of $RUN "$ME" "$(row "$W")"; recorded "a run whose list of keys is lost, and another holds the worker" "warning: run-unreadable: the coordinator run $RUN2 can't be read: its list"
fresh; run_of $RUN "$ME"; ends $RUN session_superseded; lost_list $RUN record/meta; refused "the same for a run that was taken over" 2 run-unreadable "its list of stored keys is lost"
fresh; run_of $RUN "$OTHER"; lost_list $RUN record/meta; ends $RUN workflow_cancelled; recorded "a run that ended is passed over, its list lost or not"
fresh; run_of $RUN "$OTHER"; lost_list $RUN koto/links/dispatched-by/x; mkdir "$F/store/$RUN/ctx/record"; for f in manifest.json record/meta.lock record/.meta.tmp plan.md; do : >"$F/store/$RUN/ctx/$f"; done
recorded "a run that never stored a key is as before"
eq "and gives no warning" "" "$ERR"
fresh; run_of $RUN "$OTHER"; mkdir -p "$F/store/$RUN/ctx/record"; echo '{}' >"$F/store/$RUN/ctx/record/meta"; recorded "a run whose list names its keys is as before"
fresh; run_of $RUN "$OTHER"; rm "$F/store/$RUN/keys/record/meta"; coordinator $RUN x; mkdir -p "$F/store/$RUN/ctx/record"; echo '{}' >"$F/store/$RUN/ctx/record/meta"; refused "a list begun again after it was lost, without the record" 2 run-unreadable "it has a file for record/meta"
fresh; run_of $RUN "$OTHER"; touch "$F/fail-context-list"; refused "koto can't list a run's keys" 2 run-unreadable "$RUN can't be read: {\"error\":\"the stand-in fails"
for l in '{"record/meta":1}' '[] ["record/meta"]' ''; do
    fresh; run_of $RUN "$OTHER"; printf '%s' "$l" >"$F/store/$RUN/listing"; refused "a list of keys that is '$l'" 2 run-unreadable "its list of stored keys is not one JSON array"
done
broken find '"record ! -type d"*' 1
fresh; run_of $RUN "$OTHER"; mkdir -p "$F/store/$RUN/ctx/record"; echo '{}' >"$F/store/$RUN/ctx/record/meta"; PATH="$T/bin:$PATH" refused "find fails on the files of a run's keys" 2 run-unreadable "$RUN"
rm "$T/bin/find"

# A run koto leaves out of its list without a word, as 0.59.1 does.
# left_out <run>: it is in koto's folder and not in the list.
left_out() { run_of "$1" "${2:-$OTHER}"; jq -c --arg r "$1" 'map(select(.id != $r))' "$F/list" >"$F/l" && mv "$F/l" "$F/list"; }
CUT='{"error":"state file corrupted"}'
fresh; left_out $RUN2; echo "$CUT" >"$F/store/$RUN2/status"; refused "a damaged run missing from the list, and none holds the worker" 2 run-unreadable "the coordinator run $RUN2 can't be read: {\"error\":\"state file corrupted"
fresh; run_of $RUN "$ME" "$(row "$W")"; left_out $RUN2; echo "$CUT" >"$F/store/$RUN2/status"
recorded "a damaged run missing from the list, and another holds the worker" "warning: run-unreadable: the coordinator run $RUN2 can't be read"
fresh; left_out $RUN2; echo "$CUT" >"$F/store/$RUN2/status"; echo "warning: the header of session $RUN2 can't be read, so it isn't listed" >"$F/list.err"
refused "a damaged run koto warns of" 2 run-unreadable "$RUN2"
eq "is named once" 1 "$(printf '%s\n' "$ERR" | grep -o "$RUN2" | wc -l | tr -d ' ')"
fresh; left_out $RUN2; rm "$F/store/$RUN2/koto-$RUN2.state.jsonl"; echo '{"error":"not found"}' >"$F/store/$RUN2/status"; recorded "a folder without a log is no run"
eq "and gives no warning" "" "$ERR"
fresh; left_out ${RUN2}x; echo "$CUT" >"$F/store/${RUN2}x/status"; recorded "a folder whose name isn't a coordinator run's is passed over"
fresh; left_out $RUN2; mv "$F/store/$RUN2" "$F/away"; ln -s "$F/away" "$F/store/$RUN2"; refused "a link by a run's name isn't followed" 2 run-unreadable "$RUN2 can't be read: it is a link"
fresh; left_out $RUN2; refused "a run koto can read and never lists" 2 run-unreadable "$RUN2 can be read, but isn't in koto's list"
fresh; run_of $RUN2 "$ME"; jq -c 'map(.parent_workflow = "x")' "$F/list" >"$F/l"; mv "$F/l" "$F/list"; recorded "a child in the list is still passed over"
# late_run <driver>: a run that holds the worker and is listed only from the second list on.
late_run() {
    run_of $RUN2 "$1" "$(row "$W")"; cp "$F/list" "$F/list2"; echo '[]' >"$F/list"
    # shellcheck disable=SC2016
    echo 'cp "$F/list2" "$F/list"' >"$F/listed"
}
fresh; late_run "$OTHER"; refused "a run that began after the list was made is judged as any other" 10 driver "$RUN2 is driven by"
fresh; late_run "$ME"; recorded "and its driver may record"
eq "without a warning" "" "$ERR"
fresh; run_of $RUN "$OTHER" "$(row "$W")"; left_out $RUN2; echo "$CUT" >"$F/cut"
jq -c --arg a "$RUN" --arg b "$RUN2" 'map(if .id == $a then .id = $b else . end)' "$F/list" >"$F/list2"
# shellcheck disable=SC2016
echo 'cp "$F/list2" "$F/list"; cp "$F/cut" "$F/store/'"$RUN"'/status"' >"$F/listed"
refused "a run damaged between the two lists isn't forgotten" 2 run-unreadable "the coordinator run $RUN can't be read"
broken cp '*/first' 1
fresh; late_run "$ME"; PATH="$T/bin:$PATH" refused "the first list can't be kept for the second" 2 runs "first list of runs can't be kept"
rm "$T/bin/cp"
fresh; left_out $RUN2; printf 'echo x >>"%s"; [ "$(wc -l <"%s")" -lt 2 ] || rm -r "%s"\n' "$F/lists" "$F/lists" "$F/store/$RUN2" >"$F/listed"; recorded "a run that is gone by the second list is passed over"

# A jq that fails must never read as "there is none".
unjq() { broken jq "$1" 5; }
unjq '*"index(\$key)"*'
fresh; run_of $RUN "$OTHER" "$(row "$W")"; PATH="$T/bin:$PATH" refused "jq fails on whether a run has a record" 2 run-unreadable "$RUN"
unjq '*"index(\$key)"*state-driver*'
fresh; run_of $RUN "$OTHER" "$(row "$W")"; PATH="$T/bin:$PATH" refused "the same inside the driver check only" 2 run-unreadable "can't be confirmed"
unjq '-rs*"coordinator"*'
fresh; run_of $RUN "" "$(row "$W")"; name_me me; coordinator $RUN me; PATH="$T/bin:$PATH" refused "jq fails on the coordinator row of the run that holds it" 2 run-unreadable "the coordinator row of $RUN can't be read"
unjq '"-r .[] "*/legs'
fresh; run_of $RUN "$ME"; rm "$F/store/$RUN/keys/record/meta"; leg $RUN "$W"; PATH="$T/bin:$PATH" refused "jq fails on the legs of a run without a record" 2 run-unreadable "$RUN"
unjq '*"[inputs] - "*'
fresh; run_of $RUN "$OTHER" "$(row "$W")"; lost_list $RUN record/meta; PATH="$T/bin:$PATH" refused "jq fails on whether a run's list of keys is lost, and it is" 2 run-unreadable "$RUN can't be read"
unjq '-c*"select(.id == \$j)"*'
fresh; PATH="$T/bin:$PATH" refused "jq fails on the job's entry" 2 listing "can't be looked up"
unjq '*"if . == [] then"*'
fresh; PATH="$T/bin:$PATH" refused "jq fails on how often the job is listed" 2 listing "can't be looked up"
rm "$T/bin/jq"

# ---- the dispatcher's judgments ---------------------------------------------
unjq '*"asked at"*'
fresh; judged "keep:$W" 50; PATH="$T/bin:$PATH" refused "jq fails on who asked to keep it" 2 decisions "asks to keep"
unjq '*"| last | select(. != null"*'
fresh; judged "finished:$W" 50; PATH="$T/bin:$PATH" refused "jq fails on an earlier record" 2 decisions "earlier record"
# after <pattern>: a jq that fails on it only once the record is written.
after() { unjq "$1"; sed 's,^case,[ ! -e "$F/written" ] || case,' "$T/bin/jq" >"$T/bin/jq.new"; mv "$T/bin/jq.new" "$T/bin/jq"; chmod +x "$T/bin/jq"; }
for p in '*"asked at"*' '*"| last | select(. != null"*'; do
    after "$p"
    fresh; PATH="$T/bin:$PATH" call; eq "jq fails once the record is written: $p" "3 1" "$RC $(printf '%s' "$ERR" | grep -c 'refused: read-back: ')"
done
rm "$T/bin/jq"
fresh; touch "$F/fail-decisions-list"; refused "the judgments can't be listed" 2 decisions "can't be fully read"
fresh; judged "other:x" 50 unreadable; refused "one judgment can't be read" 2 decisions "can't be fully read"
fresh; judged "keep:$W" 50; jq -c '.decisions[0].decision = null' "$F/judg" >"$F/j"; mv "$F/j" "$F/judg"; refused "a keep whose content can't be read" 2 decisions "can't be fully read"
fresh; judged "keep:$W" 50; refused "a keep in effect" 1 keep "$OTHER asked at"
case "$ERR" in *"koto decisions reverse --in anchor-$ME anchor-$ME 000000000010 --reason"*) ok "the refusal gives the command that takes it back" ;; *) bad "the refusal gives the command that takes it back" "$ERR" ;; esac
fresh; judged "keep:$W" 50; jq -c '.decisions[0].decision.decider.harness.value = "two\nlines"' "$F/judg" >"$F/j"; mv "$F/j" "$F/judg"; refused "a keep by a name of two lines" 1 keep "two lines asked at"
eq "the refusal is still one line" 1 "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')"
fresh; judged "keep:$W" 50; judged "finished:$W" 40; refused "a keep older than a finished" 1 keep
fresh; judged "keep:$W" 50; mv "$F/judg" "$F/kept"; origin; printf 'cp "%s" "%s"\n' "$F/kept" "$F/judg" >"$F/hook"; refused "a keep recorded during the checks" 1 keep
fresh; judged "keep:$W" 50; mv "$F/judg" "$F/kept"; origin
printf 'jq -cs ".[1].decisions += .[0].decisions | .[1]" "%s" "%s" >"%s" && mv "%s" "%s"\n' "$F/kept" "$F/judg" "$F/j" "$F/j" "$F/judg" >"$F/late"
call; eq "a keep recorded beside the record" "3 1" "$RC $(printf '%s' "$ERR" | grep -c 'refused: read-back: ')"
fresh; judged "keep:$W" 50 reversed; recorded "a keep that was taken back"
fresh; judged "keep:$OTHER" 50; recorded "a keep for another session"
fresh; judged "finished:$W" -100; refused "a record from the future" 2 decisions "can't be fully read"
# koto documents four statuses. Any other may stand for a keep that holds.
for s in paused in_effect ''; do
    fresh; judged "keep:$W" 50; jq -c --arg s "$s" '.decisions[0].status = $s' "$F/judg" >"$F/j"; mv "$F/j" "$F/judg"; refused "a keep with a status koto doesn't document [$s]" 2 decisions "can't be fully read"
done
fresh; judged "keep:$W" 50 refused; recorded "a keep koto refused holds nothing"

# ---- the job's folder and the program ---------------------------------------
fresh; rm "$DIR/state.json"; refused "no state.json" 2 job-files state.json
fresh; rm "$DIR/timeline.jsonl"; refused "no timeline.jsonl" 2 job-files timeline.jsonl
fresh; mv "$DIR/state.json" "$F/real"; ln -s "$F/real" "$DIR/state.json"; refused "state.json is a link" 2 job-files "isn't a file"
fresh; echo x >"$DIR/state.json"; settle; refused "state.json isn't JSON" 2 job-files "can't be read"
fresh; cat "$DIR/state.json" >"$F/s"; cat "$F/s" >>"$DIR/state.json"; settle; refused "state.json holds two documents" 2 job-files "can't be read"
fresh; state 'del(.tempo)'; refused "state.json without a field the script needs" 2 job-files "isn't as this script knows it"
fresh; state '.sessionId = "x"'; refused "the job is another session's" 1 other-id
fresh; state '.resumeSessionId = "x"'; refused "the job went on under another id" 1 other-id
fresh; state ".resumeSessionId = \"$W\""; recorded "a resume under the same id"
fresh; touch "$F/agents.fail"; refused "the listing fails" 2 listing "can't be read"
fresh; echo '{}' >"$F/agents"; refused "the listing isn't one" 2 listing "can't be read"
fresh; echo '[]' >"$F/agents"; refused "the listing is empty" 1 listing-empty
fresh; echo '[{"id":"00000000"}]' >"$F/agents"; refused "the listing doesn't name the job" 1 not-listed "$JOB"
fresh; jq -nc --arg j "$JOB" --argjson p $$ '[{id: $j, pid: $p}]' >"$F/agents"; refused "the program runs, though the job says done" 1 running "still running"
fresh; state '.state = "working"'; refused "the job says working" 1 running "reads working"
# The session opened again outside its job: another entry of the listing has its
# id, and the job's own entry says nothing of it.
# also <entry>: one more entry in the listing.
also() { jq -c --argjson e "$1" '. + [$e]' "$F/agents" >"$F/a" && mv "$F/a" "$F/agents"; }
sleep 0 & DEAD=$!; wait $DEAD
fresh; also "{\"sessionId\":\"$W\",\"pid\":$$}"; refused "the session was opened again, with no job id" 1 running "names no job, and its program is still running (pid $$)"
fresh; also "{\"id\":null,\"sessionId\":\"$W\",\"pid\":$DEAD}"; also "{\"sessionId\":\"$W\",\"pid\":$$}"; refused "the second of two such entries runs" 1 running "(pid $$)"
fresh; also "{\"sessionId\":\"$W\",\"pid\":\"x\"}"; refused "such an entry whose program can't be told" 1 running "not a pid"
fresh; also "{\"id\":\"dddddddd\",\"sessionId\":\"$W\",\"pid\":$$}"; refused "the session runs under another job" 1 running "job dddddddd is still running"
fresh; also "{\"id\":\"dddddddd\",\"sessionId\":\"$W\"}"; refused "another job has the session, and nothing says it ended" 1 running "job dddddddd has no state file"
fresh; also "{\"sessionId\":\"$W\",\"pid\":$DEAD}"; recorded "such an entry whose program ended"
fresh; also "{\"sessionId\":\"$OTHER\",\"pid\":$$}"; recorded "another session that runs is no reason"
unjq '-c*"select(.sessionId == \$id"*'
fresh; PATH="$T/bin:$PATH" refused "jq fails on the session's other entries" 2 listing "can't be looked up"
rm "$T/bin/jq"

fresh; jq -c '. + [.[1] + {pid: 1}]' "$F/agents" >"$F/a"; mv "$F/a" "$F/agents"; refused "a listing that names the job twice" 2 listing "more than once"

# ---- the last turn ----------------------------------------------------------
fresh; rm "$LOG"; refused "no transcript" 2 transcript "no transcript"
fresh; mv "$LOG" "$F/real"; ln -s "$F/real" "$LOG"; refused "the transcript is a link" 2 transcript "isn't a file"
fresh; turns '{"type":'; refused "a line of the transcript doesn't parse" 2 transcript "can't be read"
if [ "$(id -u)" != 0 ]; then
    fresh; mkdir "$DC_CLAUDE_HOME/projects/q"; chmod 000 "$DC_CLAUDE_HOME/projects/q"; refused "a transcript folder that can't be opened" 2 transcript "/q/"
fi
fresh; turns "$(asks 30)"; refused "a prompt with no answer" 1 turn
fresh; turns "$(says 30 tool_use)"; refused "a turn cut off at a tool" 1 turn
fresh; turns "$(says 30 | jq -c '.isApiErrorMessage = true')"; refused "a turn that ended in an error" 1 turn
fresh; turns '{"type":"system"}' "$(says 5 tool_use | jq -c '.isSidechain = true')"; recorded "lines the harness adds, and a side conversation, aren't turns"
fresh; turns "$(asks 5 | jq -c '.isMeta = true')"; refused "a user line after the last turn, whoever wrote it" 1 turn "a short message to it starts a new turn"
fresh; turns "$(asks 50 | jq -c '.isMeta = true')" "$(asks 40)" "$(says 30)"; recorded "such a line, then a message and a turn that ended normally"
fresh; turns "$(says 50 tool_use)" "$(asks 40)" "$(says 30)"; recorded "a turn that was cut off, then one that ended normally"
fresh; judged "finished:$W" 50; turns '{"type":"system"}'; call; eq "a line the harness adds leaves an earlier record counting" "0 0" "$RC $(writes)"
fresh; judged "finished:$W" 20; turns "$(asks 15 | jq -c '.isMeta = true')"; refused "a user line since an earlier record" 1 turn
fresh; turns "$(says 30 | jq -c 'del(.timestamp)')"; refused "a turn without a time" 2 times "a time in the files"
fresh; turns "$(says -100)"; refused "a turn in the future" 2 times "in the future"
fresh; state '.updatedAt = "yesterday"'; refused "a job record without a real time" 2 times "a time in the files"
fresh; turns "$(queued enqueue)" "$(queued enqueue)" "$(queued dequeue)" "$(says 61)"; refused "a message that was never read" 1 waiting "1 message"
fresh; turns "$(queued enqueue)" "$(queued popAll)" "$(says 61)"; recorded "messages that were all read"
# A message handed to the worker after its last turn that no turn followed: it
# has no answer, however it left the queue.
# handed <seconds ago>: the line that says a queued message was handed over.
handed() { jq -nc --arg t "$(ago "$1")" '{type: "attachment", timestamp: $t, attachment: {type: "queued_command"}}'; }
fresh; m=$(queued remove); turns "$(queued enqueue)" "$m" "$(handed 40)"; refused "a message handed over after the last turn, with no answer" 1 waiting "at $(jq -r .timestamp <<<"$m")"
for way in "wake the session so it answers" "or read that message: if it is dealt with, or if it only concerned a subagent of that session, record it by hand: koto decisions record anchor-$ME --kind judgment --outcome settled --subject what=finished:$W"; do
    case "$ERR" in *"$way"*) ok "the refusal says: ${way:0:30}" ;; *) bad "the refusal says: ${way:0:30}" "$ERR" ;; esac
done
turns "$(says 30)"; recorded "the same once a turn has followed and ended normally"
fresh; turns "$(queued enqueue)" "$(queued dequeue)"; refused "a message taken from the queue after the last turn, with no answer" 1 waiting "no turn followed"
turns "$(asks 40)" "$(says 30)"; recorded "and the same once a turn has followed"
# A message taken up in the middle of a turn leaves the queue by a remove, and the
# line that says it was handed over isn't always there.
fresh; m=$(queued remove); turns "$(queued enqueue)" "$m"; refused "a message removed from the queue after the last turn, with no answer" 1 waiting "at $(jq -r .timestamp <<<"$m")"
turns "$(says 30)"; recorded "and the same once a turn has followed the remove"
fresh; turns "$(queued enqueue)" "$(queued popAll)"; recorded "a message its sender took back after the last turn"
fresh; turns "$(queued enqueue)" "$(queued dequeue | jq -c 'del(.timestamp)')"; refused "such a message without a time" 1 waiting "at an unknown time"
fresh; turns "$(handed 40 | jq -c 'del(.timestamp)')"; refused "one handed over without a time" 2 times "a time in the files"
# The way to record by hand is named only when nothing that lasts speaks against it.
fresh; turns "$(handed 40)"; question lone "$W" open; refused "a message with no answer, and an open question" 1 question "in lone"
fresh; turns "$(handed 40)"; judged "keep:$W" 50; refused "a message with no answer, and a keep" 1 keep
fresh; turns "$(handed 40)"; judged "finished:$W" 30; refused "a message with no answer, recorded by hand since" 1 waiting "record it by hand"
fresh; turns "$(handed 40 | jq -c '.isSidechain = true')"; recorded "a message in a side conversation"
unjq '*.unanswered*'
fresh; turns "$(handed 40)"; PATH="$T/bin:$PATH" refused "jq fails on whether a message has no answer" 2 transcript "can't be read"
rm "$T/bin/jq"
fresh; turns "$(queued shuffle)" "$(says 61)"; refused "a queue operation the script doesn't know" 2 transcript "queue"
broken grep '*queue-operation*' 2
fresh; PATH="$T/bin:$PATH" refused "the search for unread messages fails" 2 transcript "queue"
rm "$T/bin/grep"
fresh; { jq -nc '{type: "system", pad: ("x" * 1100000)}'; cat "$LOG"; } >"$F/big"; mv "$F/big" "$LOG"; recorded "a transcript longer than the part that is read"

# ---- something open for a person --------------------------------------------
for p in '.state = "blocked"' '.tempo = "blocked"' '.needs = "an answer"' '.needsAsk = {a: 1}' '.block = true'; do
    fresh; state "$p"; case "$p" in .state*) refused "the job record: $p" 1 running ;; *) refused "the job record: $p" 1 open-for-person ;; esac
done
fresh; stands blocked 95; stands done 60; recorded "blocked before the last turn"
fresh; stands blocked 61; stands done 60; refused "blocked as the last turn ended" 1 blocked
fresh; stands blocked 95; refused "the timeline ends blocked" 1 blocked
fresh; stands blocked 50; stands done 30; turns "$(asks 40)" "$(says 30)"; recorded "blocked, then answered in a later turn"
fresh; echo x >>"$DIR/timeline.jsonl"; settle; refused "a timeline line that doesn't parse" 2 job-files timeline.jsonl
fresh; : >"$DIR/timeline.jsonl"; settle; refused "an empty timeline" 2 job-files timeline.jsonl

# ---- its questions ----------------------------------------------------------
fresh; question "anchor-$W" "$W" open; refused "a question open at the worker's anchor" 1 question q7
fresh; question "anchor-$W" "$W"; recorded "a question that was answered"
fresh; touch "$F/fail-decisions-open"; refused "the questions can't be listed" 2 question-list "$W"
fresh; jq -nc --arg a "anchor-$W" '{at: $a, v: 1, questions: [], unread: ["x"]}' >"$F/store/anchor-$W/open"; refused "koto couldn't read part of the list" 2 question-list "$W"
fresh; jq -nc --arg a "anchor-$W" '{at: $a, v: 1, questions: [], unread: []}' >"$F/store/anchor-$W/open"; recorded "a list that says nothing was unread"
fresh; jq -nc --arg a "anchor-$W" '{at: $a, v: 1, questions: [], partial: []}' >"$F/store/anchor-$W/open"; refused "a field this doesn't know, though it is empty" 2 question-list "$W"
fresh; question "anchor-$W" "$W"; echo x >"$F/store/anchor-$W/ctx/koto/decisions/000000000008"; refused "a question record that isn't JSON" 2 question-records 000000000008
fresh; question "anchor-$W" "$W"; ln -s /dev/null "$F/store/anchor-$W/ctx/koto/decisions/000000000008"; refused "a question record that is a link" 2 question-records 000000000008
fresh; question "anchor-$W" "$W"; jq -n '{kind: ("x" * 17000)}' >"$F/store/anchor-$W/ctx/koto/decisions/000000000008"; refused "a question record too large for koto" 2 question-records 000000000008

fresh; question lone "$W" open; refused "a question from a run without the anchor" 1 question "in lone"
fresh; question lone "$W" open; touch "$F/nodir"; refused "koto prints no folder for its sessions" 2 runs "where its sessions are"
fresh; question lone "$W"; recorded "one from such a run that was answered"
fresh; question lone "$W" open; mv "$F/store/lone" "$F/moved"; ln -s "$F/moved" "$F/store/lone"; refused "a question from a run whose folder is a link" 1 question "in lone"
fresh; question lone "$W" open; ln -s "$F/store" "$F/a[b]*?\\c"; echo "$F/a[b]*?\\c" >"$F/dir"; refused "the same in a store whose path find would read as a pattern" 1 question "in lone"
fresh; question lone "$OTHER" open; recorded "another session's question"
fresh; question lone "$W"; jq -nc '{at: "lone", v: 1, questions: [{id: "000000000008", session: "lone"}]}' >"$F/store/lone/open"; recorded "an answered one, where another is open"
fresh; question lone "$W"; jq -nc '{at: "lone", v: 1, questions: [{id: "000000000007", session: "below"}]}' >"$F/store/lone/open"; recorded "an answered one, where a session below has an open one with its number"
fresh; question lone "$W"; jq -c '.kind = "judgment"' "$F/store/lone/ctx/koto/decisions/000000000007" >"$F/o"; mv "$F/o" "$F/store/lone/ctx/koto/decisions/000000000007"; echo x >"$F/store/lone/open"; recorded "a record of the worker's that is no question asks koto for nothing"
fresh; question lone "$W" open; jq -c '.unread = ["x"]' "$F/store/lone/open" >"$F/o"; mv "$F/o" "$F/store/lone/open"; refused "that run's questions can't be fully read" 2 question-list lone
fresh; question lone "$W"; jq -c '.kind = 1' "$F/store/lone/ctx/koto/decisions/000000000007" >"$F/o"; mv "$F/o" "$F/store/lone/ctx/koto/decisions/000000000007"; refused "that question's record isn't one" 2 question-search lone/ctx/koto/decisions/000000000007
fresh; question lone "$W"; jq -c --arg w "$W" '.decider.harness = $w' "$F/store/lone/ctx/koto/decisions/000000000007" >"$F/o"; mv "$F/o" "$F/store/lone/ctx/koto/decisions/000000000007"; refused "who raised a question can't be read" 2 question-search "who raised it"
fresh; question "anchor-$ME" "$ME" open; jq -c --arg w "keep:$W" '.subject.what = $w | .also = "'"$W"'"' "$F/store/anchor-$ME/ctx/koto/decisions/000000000007" >"$F/o"; mv "$F/o" "$F/store/anchor-$ME/ctx/koto/decisions/000000000007"
recorded "the dispatcher's own open question that mentions the worker"
if [ "$(id -u)" != 0 ]; then
    fresh; chmod 000 "$F/store"; refused "koto's folder of sessions can't be read" 2 runs "$F/store, can't be read"
    fresh; run_of $RUN "$OTHER" "$(row "$W")"; lost_list $RUN record/meta; chmod 600 "$F/store/$RUN/ctx"; refused "a run whose folder of keys can't be entered, its list lost" 2 run-unreadable "can't be entered"
    fresh; left_out $RUN2; chmod 600 "$F/store/$RUN2"; refused "a run's folder that can't be entered" 2 run-unreadable "$RUN2"
    fresh; question lone "$OTHER"; chmod 000 "$F/store/lone/ctx/koto/decisions/000000000007"; refused "a record that can't be searched" 2 question-search lone/ctx/koto/decisions/000000000007
    fresh; question lone "$OTHER"; chmod 000 "$F/store/lone/ctx/koto/decisions"; refused "a folder of records that can't be searched" 2 question-search lone/ctx/koto/decisions
    fresh; mkdir "$F/store/anchor-$W/ctx" "$F/store/anchor-$W/ctx/koto" "$F/store/anchor-$W/ctx/koto/decisions"; chmod 000 "$F/store/anchor-$W/ctx/koto/decisions"; refused "the worker's own folder of records" 2 question-records decisions
fi
printf '#!/usr/bin/env bash\nexec sleep 5\n' >"$T/bin/find"; chmod +x "$T/bin/find"
fresh; PATH="$T/bin:$PATH" SESSION_FINISHED_SEARCH_SECS=1 refused "a search that runs into its limit" 2 question-search "longer than 1"
rm "$T/bin/find"
broken sed '*\[\]\[*' 1
fresh; question lone "$W" open; PATH="$T/bin:$PATH" refused "the store's path can't be escaped" 2 question-search "made into a pattern"
rm "$T/bin/sed"
broken find '*decisions*' 1
fresh; question lone "$W" open; PATH="$T/bin:$PATH" refused "a find that fails without a word" 2 question-search "find failed"
rm "$T/bin/find"
broken grep '*-lF*' 2
fresh; question lone "$W" open; PATH="$T/bin:$PATH" refused "a grep that fails without a word" 2 question-search "grep failed"
rm "$T/bin/grep"
fresh; touch "$F/fail-session-dir"; refused "koto can't say where its sessions are" 2 runs "where its sessions are"

# ---- settling, the write and what it reads back as ---------------------------
fresh; state ".updatedAt = \"$(ago 4)\""; refused "the job record changed 4 seconds ago" 1 settling "try again shortly"
fresh; aged 4 "$DIR/state.json"; refused "state.json was written 4 seconds ago" 1 settling "state.json changed in the last"
fresh; aged 4 "$DIR/timeline.jsonl"; refused "timeline.jsonl was written 4 seconds ago" 1 settling "timeline.jsonl changed in the last"
fresh; turns "$(asks 5)" "$(says 4)"; refused "the last turn ended 4 seconds ago" 1 settling "something in"
# back <seconds> [now]: a zone that sets its clocks back an hour that far from
# now, so that this moment's local time comes twice: later again, or a second
# time now. A zone's rule holds for every calendar year on its own, so the zone
# lies east of UTC in the morning and west of it later: the change then falls on
# the same day there as in UTC, at New Year too.
back() {
    jq -rn --argjson n "$1" --argjson now "${2:-$(date +%s)}" '($now + $n | gmtime) as $u
        | (if $u[3] < 12 then {zone: "AAA-4BBB-5", h: 5} else {zone: "AAA5BBB4", h: -4} end) as $z
        | "\($z.zone),\(($u[7] + 180) % 365)/0,\($u[7])/\($u[3] + $z.h):\($u[4]):\($u[5] | floor)"'
}
# hours_at <zone> <time>: how far that time's local time is from UTC there. jq
# works it out: date's options for another time differ between BSD and GNU, and
# one date on Linux answers UTC whatever the zone. Before the change it is 5
# or -4, and 4 or -5 after it: east or west by the hour of the change.
hours_at() { TZ=$1 jq -rn --argjson t "$2" '(($t | localtime | mktime) - $t) / 3600'; }
for day in 2026-12-31 2027-01-01 2027-12-31 2028-01-01 2028-02-29 2028-12-31 2029-01-01; do
    GOT=
    for h in 00:10 03:10 11:40 12:10 23:50; do
        AT=$(jq -rn --arg t "${day}T$h:00Z" '$t | fromdateiso8601')
        for n in 1800 -1800; do GOT="$GOT $(hours_at "$(back $n "$AT")" "$AT")"; done
    done
    eq "the zones change their clocks where they should on $day" " 5 -5 5 4 -4 4 -4 4 5 -5" "$GOT"
done
for n in 1800 -1800; do
    AT=$(date +%s)
    Z=$(back $n "$AT")
    eq "the zone sets its clocks back an hour $n seconds from now" 1 "$(($(hours_at "$Z" $((AT + n - 1))) - $(hours_at "$Z" $((AT + n + 1)))))"
    fresh; aged 4 "$DIR/state.json"; TZ=$Z refused "changed 4 seconds ago, $n seconds from a clock change" 1 settling "try again shortly"
    fresh; TZ=$Z recorded "changed a minute ago, $n seconds from a clock change"
    fresh; aged -100 "$DIR/state.json"; TZ=$Z refused "a file from the future, $n seconds from a clock change" 2 times "in the future"
done
fresh; aged -100 "$DIR/state.json"; refused "a file from the future" 2 times "in the future"
fresh; printf 'echo "{}" >>"%s"\n' "$LOG" >"$F/hook"; refused "the transcript grew during the checks" 1 changed
fresh; printf 'echo " " >>"%s"; TZ=UTC touch -t 202601010000 "%s"\n' "$DIR/state.json" "$DIR/state.json" >"$F/hook"; refused "the job record changed during the checks" 1 changed
broken touch '*stamp' 1
fresh; PATH="$T/bin:$PATH" refused "no time to compare a file's with" 2 times "last changed can't be read"
printf '#!/usr/bin/env bash\nexit 0\n' >"$T/bin/touch"
fresh; PATH="$T/bin:$PATH" refused "a touch that makes no file" 2 times "last changed can't be read"
printf '#!/usr/bin/env bash\n[ ! -e "%s" ] || exit 1\n: >"%s"\nexec "%s" "$@"\n' "$T/once" "$T/once" "$(command -v touch)" >"$T/bin/touch"
rm -f "$T/once"; fresh; PATH="$T/bin:$PATH" refused "a touch that fails the second time" 2 times "last changed can't be read"
printf '#!/usr/bin/env bash\n[ ! -e "%s" ] || exit 0\n: >"%s"\nexec "%s" "$@"\n' "$T/once" "$T/once" "$(command -v touch)" >"$T/bin/touch"
rm -f "$T/once"; fresh; PATH="$T/bin:$PATH" refused "a touch that makes no file the second time" 2 times "last changed can't be read"
printf '#!/usr/bin/env bash\nrm -f "%s"\nexec "%s" "$@"\n' "$DIR/timeline.jsonl" "$(command -v touch)" >"$T/bin/touch"
fresh; PATH="$T/bin:$PATH" refused "a file that is gone when its time is read" 2 times "timeline.jsonl last changed can't be read"
rm "$T/bin/touch"

# A file that can't be copied, or compared with its copy, is a refusal and
# never "unchanged".
for f in state.json timeline.jsonl; do
    broken cp "*$f*" 1
    fresh; PATH="$T/bin:$PATH" refused "$f can't be copied" 2 job-files "can't be copied"
    rm "$T/bin/cp"
    broken cmp "*$f*" 2
    fresh; PATH="$T/bin:$PATH" refused "$f can't be compared with its copy" 2 job-files "nothing says whether"
    rm "$T/bin/cmp"
    fresh; printf 'rm "%s"\n' "$DIR/$f" >"$F/hook"; refused "$f is gone after the checks" 2 job-files "nothing says whether"
    fresh; printf 'rm "%s"\n' "$DIR/$f" >"$F/late"; call; eq "$f is gone once the record is written" "3 1" "$RC $(printf '%s' "$ERR" | grep -c 'refused: read-back: ')"
done
fresh; printf 'echo "{}" >>"%s"; TZ=UTC touch -t 202601010000 "%s"\n' "$DIR/timeline.jsonl" "$DIR/timeline.jsonl" >"$F/hook"; refused "the timeline changed during the checks" 1 changed
broken wc -c 1
fresh; PATH="$T/bin:$PATH" refused "the transcript's size can't be read" 2 transcript "can't be read"
rm "$T/bin/wc"
fresh; printf 'rm "%s"\n' "$LOG" >"$F/hook"; refused "the transcript is gone after the checks" 2 job-files "nothing says whether"
fresh; touch "$F/fail-decisions-record"; refused "koto refuses the write" 2 record
fresh; touch "$F/lost"; call; eq "a record that doesn't read back" "3 1" "$RC $(printf '%s' "$ERR" | grep -c 'refused: read-back: ')"
fresh; printf 'echo "{}" >>"%s"\n' "$LOG" >"$F/late"; call; eq "a transcript that grew while the record was written" "3 1" "$RC $(printf '%s' "$ERR" | grep -c 'refused: read-back: ')"

# ---- running it again -------------------------------------------------------
fresh; judged "finished:$W" 50; call
eq "a record that still counts: nothing is written" "0 0 session-finished: counts: anchor-$ME 000000000010" "$RC $(writes) ${OUT% *}"
fresh; judged "finished:$W" 50; aged 4 "$DIR/state.json"; call; eq "a record that still counts, with a file written since: the wait is only for a new one" "0 0" "$RC $(writes)"
fresh; judged "finished:$W" 50; question lone "$W" open; refused "a question opened since the record" 1 question "in lone"
fresh; judged "finished:$W" 70; recorded "a record older than the last change: a new one is written"
call; eq "and the new one counts" "0 1" "$RC $(writes)"
fresh; judged "finished:$W" 59; state ".updatedAt = \"$(ago 60)\""; recorded "a record only one second later doesn't count"
fresh; judged "finished:$W" 50; turns "$(asks 40)" "$(says 30)"; recorded "a turn since the record: a new one is written"
fresh; judged "finished:$W" 50; turns "$(handed 40)"; refused "a message since the record that no turn followed" 1 waiting "no turn followed"
fresh; judged "finished:$W" 50; turns "$(queued enqueue | jq -c --arg t "$(ago 40)" '.timestamp = $t')" "$(queued popAll)"; recorded "a message since the record that its sender took back: a new one is written"; eq "and one was written" 1 "$(writes)"
fresh; judged "finished:$W" 50; printf 'echo "{}" >>"%s"\n' "$LOG" >"$F/hook"; refused "a transcript that grew while an earlier record was checked" 1 changed
fresh; judged "finished:$W" 50 reversed; recorded "a record that was taken back"

chmod -R u+rwx "$F" "$DC_CLAUDE_HOME" 2>/dev/null
done_tests session-finished
