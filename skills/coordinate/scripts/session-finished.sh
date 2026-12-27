#!/usr/bin/env bash
# session-finished.sh -- record in koto that the session of a unit this
# session dispatched, or drives, is finished.
#
# Usage:
#   session-finished.sh <session id>
#
# Before the call: Read everything the worker wrote since you last answered it,
# and compare the questions it mentions with those koto lists. Stop the
# session, look once more, and only then record 'finished' or close its request.
# The comparison is for a question koto lost although it said it was recorded;
# looking once more is for something the worker wrote between the reading and
# the stop.
#
# <session id> is the worker's Claude session id. The record is a settled
# judgment with the subject `what=finished:<session id>`, written into the
# anchor of the dispatcher koto names for the worker, whoever writes it: after
# a takeover the successor's record goes there too, since that is where a
# reader starting from the worker looks. The script only records. It stops
# nothing and removes nothing.
#
# The record counts until the session gets something new to do: its time has to
# be at least two seconds later than the session's last prompt or message, the
# end of its last turn and the last change of its job record (updatedAt).
# Lines the harness adds to the transcript afterwards don't count, unless one
# is of the type `user`: that may have begun a turn, so it refuses. Run again
# while the record counts, the script writes nothing and exits 0; the checks on
# the session itself come first, all but the settling time and the times of its
# job's files, so a question opened since then refuses.
#
# Who may record. When exactly one live coordinator run holds the worker, that
# is the run's driver (lib_driver_check, plus cases that check lets pass: no
# record, no caller id, and, with no driver stored, a caller with no readable
# name or a run with no coordinator row). An empty row file refuses only when
# the run stores no driver, since only then is it read. A run holds the worker
# when a Holdings row keeps the session id, or the leg that row returns on
# does; either is enough, and both have to agree when both are there. When no
# live run holds it, only the worker's own dispatcher may record, and not while
# it drives a live run (its row for the worker is missing or keeps no id) or
# drove a run here that was taken over or moved to another host. A run that
# can't be read is a warning on stderr when another run holds the worker, and a
# refusal otherwise. koto's folder of sessions is looked through for runs its
# list leaves out; a link there by a run's name isn't followed and counts as a
# run that can't be read. So does a run with the file of a record or leg key
# that koto doesn't list for it.
#
# Limits. A question raised from a koto run opened with neither the worker's
# anchor nor a session id in its environment can't be tied to the worker, so
# it isn't found.
#
# Output: on stdout one line when it exits 0,
#   session-finished: recorded: <anchor> <decision id> <time>
#   session-finished: counts: <anchor> <decision id> <time>
# and on stderr one line for a refusal, with a fixed key,
#   session-finished: refused: <key>: <text>
# and one per run it couldn't read but didn't need,
#   session-finished: warning: run-unreadable: <text>
#
# Exit codes, with their keys:
#   0   recorded, or an earlier record still counts
#   1   refused, nothing written:
#         caller-id        this session has no Claude session id
#         no-dispatcher    koto names no dispatcher for the worker
#         several-runs     more than one live run holds the worker
#         no-record        the run whose leg is the worker's has no record
#         row-ids          the row and its leg keep different session ids
#         caller-name      no driver stored, and the caller's name is unknown
#         coordinator-row  no driver stored, and no coordinator row either
#         no-row           the caller drives a run with no row for the worker
#         run-taken-over   the caller drove a run that was taken over
#         run-moved        the caller drove a run that moved to another host
#         not-dispatcher   no run holds the worker, and another session
#                          dispatched it
#         keep             a judgment asks for the session to be kept; the text
#                          names who, when and the command that takes it back
#         other-id         the job went on under another session id
#         listing-empty    Claude Code lists no job, though this one's folder exists
#         not-listed       Claude Code's listing doesn't name the job
#         running          the program runs, or its state isn't a finished one,
#                          for the job or any other entry with the session's id
#         turn             the last turn didn't end normally
#         open-for-person  the job record shows something open for a person
#         blocked          the timeline ends blocked, or was since the last turn
#         waiting          a message to the worker was never read, or was taken
#                          up after its last turn and no turn followed; for the
#                          second, the text names the time and what to do
#         question         a question it raised, or one waiting on it, is open
#         settling         something changed in the last 10 seconds: try again
#         changed          its files changed during the checks: try again
#   2   something couldn't be read, nothing written:
#         tools, koto-missing, origin, runs, run-unreadable, decisions,
#         job-files, listing, transcript, times, question-records,
#         question-list, question-search (names the record's path when it is
#         about one; it covers any session's records, the dispatcher's too)
#       or koto refused the write: record
#   3   read-back: recorded, but the record doesn't read back as counting
#   10  driver: lib_driver_check's refusal, nothing written; also when that
#       check can't read who drives the run
#   64  usage
#
# Environment: KOTO_BIN names koto; DC_CLAUDE_HOME is Claude Code's folder
# (default .claude in the home folder) and DC_CLAUDE_CLI (else CLAUDE_CLI,
# else claude) its program; SESSION_FINISHED_SEARCH_SECS (default 30) bounds
# the search of the question records. Requires bash 3.2+, jq, koto.
set -uo pipefail

PROG=session-finished
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/state-common.sh"
. "$HERE/dispatch-common.sh"

SETTLE_SECS=10
SEARCH_SECS=${SESSION_FINISHED_SEARCH_SECS:-30}
CLAUDE_HOME=${DC_CLAUDE_HOME:-$HOME/.claude}

# say prints one line, whatever a record or a file name it quotes holds.
say() { local line="$PROG: refused: $1: $2; ${3:-nothing was written}"; printf '%s\n' "${line//[[:cntrl:]]/ }" >&2; }
refuse() { say "$1" "$2"; exit 1; }
unread() { say "$1" "$2"; exit 2; }
oneline() { cat "$@" 2>/dev/null | lib_scrub | tr -s '\n\t' '  ' | cut -c1-300; }
# because <file>...: ": " and what a tool said there, or nothing.
because() { local said; said=$(oneline "$@"); [[ $said != *[![:space:]]* ]] || printf ': %s' "$said"; }

[ $# -eq 1 ] && [[ $1 =~ $RE_CLAUDE_ID ]] || { echo "usage: $PROG.sh <session id>" >&2; exit 64; }
ID=$1
ANCHOR=anchor-$ID

command -v jq >/dev/null || unread tools "jq is not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/session-finished.XXXXXX") || unread tools "mktemp failed"
trap 'rm -rf "${T:?}"' EXIT
command -v "$KOTO" >/dev/null || unread koto-missing "koto is not on PATH"
for c in status dashboard "session origin" "session list" "session dir" "context list" "context get" "decisions list" "decisions open" "decisions record"; do
    # shellcheck disable=SC2086
    "$KOTO" $c --help >"$T/help" 2>&1 </dev/null || unread koto-missing "this koto has no \`koto $c\`$(because "$T/help")"
done
lib_caller
[ -n "$LIB_CALLER_ID" ] || refuse caller-id "CLAUDE_CODE_SESSION_ID holds no Claude session id, so nothing says who is recording"

# A time as whole seconds. Anything else is an error, never a "no".
JQ_TIME='def t: if type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?Z$")
    then sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 else error("not a time") end;
  def past: t as $t | if $t > now then error("in the future") else $t end;
  def nothing: IN(null, false, 0, "", [], {});'

# ---- the dispatcher ---------------------------------------------------------
"$KOTO" session origin "$ANCHOR" >"$T/origin" 2>"$T/err" </dev/null \
    || unread origin "koto can't say which session dispatched $ID: $(oneline "$T/origin" "$T/err")"
DISPATCHER=$(jq -rs --arg a "$ANCHOR" 'if length != 1 or .[0].session != $a then error("not in a form this script knows") else .[0].origin end
    | if .state == "dispatched" and .dispatcher_kind == "anchor"
          and (.dispatcher | type == "string" and test("^anchor-[0-9a-z-]+$")) then .dispatcher
      elif .state == "none" or .state == "unrecorded" then ""
      else error("not in a form this script knows") end' "$T/origin" 2>"$T/err") \
    || unread origin "koto's answer on which session dispatched $ID isn't one this script knows$(because "$T/err")"
[ -n "$DISPATCHER" ] || refuse no-dispatcher "koto names no dispatcher for $ID, so there is no anchor to record in"

# ---- may the caller speak for it? -------------------------------------------
# Below, an answer that is empty or missing because a program failed must never
# look like "there is none". A read whose failure wouldn't refuse by itself has
# its exit code checked. A test like [ "" -eq 0 ] or [ "" = true ] is false, and
# where one stands alone, false refuses.
#
# key <run> <key> <file>: rs_key. Its 1, "no such key", is also what it answers
# when its jq fails, so the listing it leaves is asked again the other way round.
key() {
    local rc
    rs_key "$@"
    rc=$?
    [ $rc -ne 1 ] || jq -e --arg k "$2" 'index($k) == null' "$3.keys" >/dev/null || rc=2
    return $rc
}
# run_state <run>: live, over (taken over), moved (to another host), past (ended
# or cancelled) or, returning 2, unreadable, with what koto or jq said on stderr.
run_state() {
    local log kind
    if ! "$KOTO" status "$1" >"$T/st" 2>"$T/st.err" </dev/null; then
        case "$(cat "$T/st" "$T/st.err")" in
            *session_migrated*) echo moved; return 0 ;;
            *session_not_found*) echo past; return 0 ;;
        esac
        cat "$T/st" "$T/st.err" >&2
        return 2
    fi
    log=$("$KOTO" session dir "$1" </dev/null) || return 2
    log=$log/koto-$1.state.jsonl
    # Read whole, so a line that doesn't parse is an error and not a live run.
    # The first line is the log's header.
    kind=$(jq -rn --slurpfile s "$T/st" '[inputs | .type?] as $e
        | if ($e | length) == 0 or ($s[0].is_terminal | type) != "boolean" then error("not in a form this script knows")
          elif $e | index("session_superseded") then "over"
          elif $s[0].is_terminal or ($e | index("workflow_cancelled")) then "past"
          else "live" end' "$log") || return 2
    # Asked here and not through rs_migrated, whose "no" is also its answer when
    # koto fails: a run that moved to another host would pass for a live one, and
    # the word of its driver here would still count.
    if [ "$kind" = live ]; then
        "$KOTO" dashboard "$1" --detail >"$T/dash" </dev/null || { cat "$T/dash" >&2; return 2; }
        kind=$(jq -rs 'if length != 1 or (.[0] | type) != "object" then error("not in a form this script knows") else .[0].migrated end
            | if . == null then "live" elif type == "object" then "moved" else error("not in a form this script knows") end' "$T/dash") || return 2
    fi
    echo "$kind"
}
# keys_listed <run>: 0 when koto lists every record and leg key the run has a
# file for; else 2. koto answers with no keys, and no error, when the list it
# keeps is lost, and then a run that holds the worker would look like one without
# a record. The files are looked at first, so a key stored in between isn't taken
# for a lost one. Lock and temporary files are koto's own.
keys_listed() {
    local dir=$STORE/$1/ctx sub lost
    : >"$T/kept"
    [ ! -d "$dir" ] || [ -x "$dir" ] || { echo "its folder $dir can't be entered" >&2; return 2; }
    for sub in record legs; do
        [ -e "$dir/$sub" ] || [ -L "$dir/$sub" ] || continue
        (cd "$dir" && find "$sub" ! -type d ! -name '.*' ! -name '*.lock') >>"$T/kept" || return 2
    done
    "$KOTO" context list "$1" >"$T/keys" </dev/null || { cat "$T/keys" >&2; return 2; }
    jq -es 'length == 1 and (.[0] | type) == "array" or error("its list of stored keys is not one JSON array")' "$T/keys" >/dev/null || return 2
    lost=$(jq -Rnr --slurpfile l "$T/keys" '[inputs] - $l[0] | .[0] // ""' "$T/kept") || return 2
    [ -z "$lost" ] || { echo "its list of stored keys is lost or incomplete: it has a file for $lost and doesn't list it" >&2; return 2; }
}
# run_driven <run>: 0 when the caller drives it, by the driver its record
# stores or, with none, by its coordinator row; 1 when not; 2 unreadable.
# lib_driver_check exits instead of answering, so it can't be asked in passing,
# and it lets a caller pass when the run names nobody. Here the run has to name
# the caller. A caller whose own name can't be read may be the one the row
# names, so that is unreadable. So is an empty file: without -s, jq prints
# nothing for it and exits 0, which would look like a run that names nobody.
run_driven() {
    local drv row
    key "$1" record/meta "$T/meta"
    case $? in 0) ;; 1) return 1 ;; *) return 2 ;; esac
    drv=$(jq -rs 'if length != 1 or (.[0] | type) != "object" then error("not in a form this script knows") else .[0] end
        | if has("driver") | not then "" elif (.driver | type) == "string" and .driver != "" then .driver else error("not in a form this script knows") end' "$T/meta") || return 2
    if [ -n "$drv" ]; then
        [[ $drv =~ $RE_CLAUDE_ID ]] || { echo "its driver isn't a Claude session id" >&2; return 2; }
        [ "$drv" = "$LIB_CALLER_ID" ]
        return
    fi
    row=$(coordinator_row "$1") || return 2
    [ -n "$row" ] || return 1
    [ -n "$LIB_CALLER_NAME" ] || { echo "its coordinator row names a session, and this session's name can't be read" >&2; return 2; }
    [ "$row" = "$LIB_CALLER_NAME" ]
}
coordinator_row() {
    key "$1" record/run "$T/run"
    case $? in 0) ;; 1) return 0 ;; *) return 2 ;; esac
    jq -rs 'if length != 1 or (.[0] | type) != "array" then error("not in a form this script knows") else .[0] end
        | ([.[] | select(.key == "coordinator") | .value][0] // "") | strings // error("not in a form this script knows")' "$T/run" || return 2
}
# run_holds <run>: prints yes, no, differ (the row and its leg keep different
# ids) or no-record (only a leg names the worker). Returns 2 unreadable. It
# leaves the run's record in $T/meta, unless the run has none.
run_holds() {
    local rows row name rp leg found said=no a b
    key "$1" record/meta "$T/meta"
    case $? in
        0)
            jq -es 'length == 1 and (.[0] | type) == "object" or error("its record is not one JSON object")' "$T/meta" >/dev/null || return 2
            rows=$(dc_record_list "$1") || return 2
            ;;
        1)
            rs_list "$1" legs/ "$T/legs" || return 2
            jq -r '.[]' "$T/legs" >"$T/legnames" || return 2
            while IFS= read -r name; do
                leg=${name#legs/}
                found=$(dc_leg_get "$1" "${leg%%/*}" "${leg#*/}" </dev/null) && b=$(dc_leg_field "$found" harness_id) || return 2
                [ "$b" != "$ID" ] || said=no-record
            done <"$T/legnames"
            echo "$said"
            return 0
            ;;
        *) return 2 ;;
    esac
    printf '%s' "$rows" | jq -cs 'if length == 1 then .[0][] else error("its Holdings are not one JSON array") end' >"$T/rows" || return 2
    while IFS= read -r row; do
        a=$(jq -r '.identity.session_id // ""' <<<"$row") && rp=$(jq -r '.return_path // ""' <<<"$row") \
            && rp=$(dc_rp_from_row "$rp") || return 2
        b=
        case "$rp" in
            *:*)
                leg=$(dc_leg_get "$1" "${rp%%:*}" "${rp#*:}" </dev/null)
                case $? in
                    0) b=$(dc_leg_field "$leg" harness_id) || return 2 ;;
                    1) ;;
                    *) return 2 ;;
                esac
                ;;
        esac
        [ "$a" = "$ID" ] || [ "$b" = "$ID" ] || continue
        if [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ]; then said=differ; break; fi
        said=yes
    done <"$T/rows"
    echo "$said"
}

# list_runs: the names of koto's sessions in $T/listed, and the coordinator
# runs among them, no child of another run, in $T/runs.
list_runs() {
    "$KOTO" session list >"$T/list" 2>"$T/list.err" </dev/null || unread runs "koto can't list its sessions: $(oneline "$T/list" "$T/list.err")"
    jq -rs 'if length == 1 and (.[0] | type) == "array" then .[0][].id else error("not in a form this script knows") end' "$T/list" >"$T/listed" 2>"$T/err" \
        && jq -r --arg re "$DC_RE_COORD_SLUG" '.[] | select(.parent_workflow == null) | .id | select(test($re))' "$T/list" >"$T/runs" 2>"$T/err" \
        || unread runs "koto's list of sessions isn't one this script knows$(because "$T/err")"
}
# Not dirname, which makes the current folder of an empty answer.
STORE=$("$KOTO" session dir "$ANCHOR" 2>"$T/err" </dev/null) && STORE=${STORE%/*} && [ -d "$STORE" ] \
    || unread runs "koto can't say where its sessions are$(because "$T/err")"
[ -r "$STORE" ] && [ -x "$STORE" ] || unread runs "koto's folder of sessions, $STORE, can't be read"
# there <run>: whether koto's folder has a run of that name, readable or not. A
# folder without a log is none. A link counts, and isn't followed.
there() {
    [ -L "$STORE/$1" ] || { [ -d "$STORE/$1" ] \
        && { [ ! -x "$STORE/$1" ] || [ -e "$STORE/$1/koto-$1.state.jsonl" ] || [ -L "$STORE/$1/koto-$1.state.jsonl" ]; }; }
}
list_runs
# An older koto (0.59.1 is one) leaves a run it can't read out of the list without a
# word, so its folder is looked through for runs the list doesn't have. One that
# koto can read may have begun since the list was made, so that is made again.
LEFT=() LEFT_WHY=() AGAIN=
for f in "$STORE"/coordinate-*; do
    name=${f##*/}
    [[ $name =~ $DC_RE_COORD_SLUG ]] && ! grep -qxF -e "$name" "$T/listed" && there "$name" || continue
    LEFT+=("$name")
    if [ -L "$f" ]; then LEFT_WHY+=("can't be read: it is a link")
    elif "$KOTO" status "$name" >"$T/st" 2>&1 </dev/null; then AGAIN=1 LEFT_WHY+=("can be read, but isn't in koto's list")
    else LEFT_WHY+=("can't be read$(because "$T/st")"); fi
done
if [ -n "$AGAIN" ]; then
    cp "$T/runs" "$T/first" || unread runs "the first list of runs can't be kept"
    list_runs
    # A run only the first list has is still looked at below: it may have been
    # damaged since, and an older koto says nothing of that.
    while IFS= read -r run; do
        grep -qxF -e "$run" "$T/runs" || echo "$run" >>"$T/runs"
    done <"$T/first"
fi
# HOW is what run_holds said of the run that holds the worker, and $T/held is
# that run's record, kept because the next run's overwrites $T/meta.
HOLDS=() UNREAD=() DRIVES= FORMER= MOVED= HOW=
i=0
while [ $i -lt ${#LEFT[@]} ]; do
    name=${LEFT[$i]}
    # Not counted as unreadable here: a run that is in the list by now, one koto
    # itself names below, and one that is gone.
    grep -qxF -e "$name" "$T/listed" || grep -qF -e "session $name " "$T/list.err" || ! there "$name" \
        || UNREAD+=("the coordinator run $name ${LEFT_WHY[$i]}")
    i=$((i + 1))
done
# A newer koto names on stderr a session it can't read. A line no name can be
# taken from counts as one that names a coordinator run.
while IFS= read -r line || [ -n "$line" ]; do
    name=$(sed -n 's/.*session \([^ ]*\) .*/\1/p' <<<"$line")
    if [ -z "$name" ]; then UNREAD+=("koto's list of sessions says: $(oneline <<<"$line")")
    elif [[ $name =~ $DC_RE_COORD_SLUG ]]; then UNREAD+=("the coordinator run $name can't be read"); fi
done <"$T/list.err"
# Each read below gets no input, since it would take it from the list of runs,
# and the runs it took would never be looked at.
while IFS= read -r run; do
    kind=$(run_state "$run" 2>"$T/why" </dev/null) || { UNREAD+=("the coordinator run $run can't be read$(because "$T/why")"); continue; }
    [ "$kind" != past ] || continue
    keys_listed "$run" 2>"$T/why" </dev/null || { UNREAD+=("the coordinator run $run can't be read$(because "$T/why")"); continue; }
    if [ "$kind" = live ]; then
        how=$(run_holds "$run" 2>"$T/why" </dev/null) || { UNREAD+=("the coordinator run $run can't be read$(because "$T/why")"); continue; }
        if [ "$how" != no ]; then HOLDS+=("$run"); HOW=$how; [ "$how" = no-record ] || cp "$T/meta" "$T/held"; continue; fi
    fi
    run_driven "$run" 2>"$T/why" </dev/null
    case $? in
        0) case "$kind" in live) DRIVES=$run ;; over) FORMER=$run ;; moved) MOVED=$run ;; esac ;;
        1) ;;
        *) UNREAD+=("who drives the coordinator run $run can't be read$(because "$T/why")") ;;
    esac
done <"$T/runs"

if [ ${#HOLDS[@]} -gt 1 ]; then
    refuse several-runs "more than one live run holds $ID (${HOLDS[*]}), so nothing says whose word counts"
elif [ ${#HOLDS[@]} -eq 1 ]; then
    SESSION=${HOLDS[0]} # lib_driver_check reads it
    [ "$HOW" != no-record ] || refuse no-record "$SESSION holds a leg of $ID but no record, so nothing says who drives it"
    [ "$HOW" != differ ] || refuse row-ids "in $SESSION the row and the leg of $ID keep different session ids; correct the wrong one first"
    lib_driver_check
    if ! jq -e 'has("driver")' "$T/held" >/dev/null; then
        [ -n "$LIB_CALLER_NAME" ] || refuse caller-name "$SESSION stores no driver, and this session's name can't be read"
        # Read again, since lib_driver_check lets a run with no row pass.
        ROW=$(coordinator_row "$SESSION" 2>"$T/err") || unread run-unreadable "the coordinator row of $SESSION can't be read$(because "$T/err")"
        [ -n "$ROW" ] || refuse coordinator-row "$SESSION stores no driver and has no coordinator row, so nothing says who drives it"
    fi
    # lib_driver_check also passes when its own jq fails and the record seems not
    # to be there, so the caller has to be the driver by this script's reading too.
    run_driven "$SESSION" 2>"$T/err" || unread run-unreadable "that this session drives $SESSION can't be confirmed$(because "$T/err")"
    for line in ${UNREAD[@]+"${UNREAD[@]}"}; do echo "$PROG: warning: run-unreadable: $line" >&2; done
else
    if [ ${#UNREAD[@]} -gt 0 ]; then
        ALL=$(printf '%s; ' "${UNREAD[@]}")
        unread run-unreadable "no readable run holds $ID, and one of these may: ${ALL%; }"
    fi
    [ -z "$DRIVES" ] || refuse no-row "this session drives $DRIVES, whose Holdings have no row that keeps $ID; if it is one of that run's units, put its session id in the row first, and otherwise record it once that run has ended"
    [ -z "$FORMER" ] || refuse run-taken-over "this session drove $FORMER, which was taken over, and a run's former driver records nothing; if $ID is a unit of the run that took over, that run's driver records it once a row there keeps the session id"
    [ -z "$MOVED" ] || refuse run-moved "this session drove $MOVED, which moved to another host, and a run's former driver records nothing; if $ID is a unit of that run, whoever drives it there has the word"
    [ "$DISPATCHER" = "anchor-$LIB_CALLER_ID" ] || refuse not-dispatcher "no coordinator run holds $ID, and $DISPATCHER dispatched it, not this session"
fi

# ---- the session itself -----------------------------------------------------
JOB=${ID:0:8}
FOLDER=$CLAUDE_HOME/jobs/$JOB
for f in "$FOLDER/state.json" "$FOLDER/timeline.jsonl"; do
    [ -f "$f" ] && [ ! -L "$f" ] && [ -r "$f" ] || unread job-files "$f isn't a file that can be read"
done
for f in "$CLAUDE_HOME/projects" "$CLAUDE_HOME"/projects/*/; do
    [ -r "$f" ] && [ -x "$f" ] || unread transcript "$f can't be read, and the transcript may be there"
done
LOG=
for f in "$CLAUDE_HOME"/projects/*/"$ID.jsonl"; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    [ -f "$f" ] && [ ! -L "$f" ] && [ -r "$f" ] || unread transcript "$f isn't a file that can be read"
    if [ -z "$LOG" ] || [ "$f" -nt "$LOG" ]; then LOG=$f; fi
done
[ -n "$LOG" ] || unread transcript "no transcript of $ID was found"
# What the files are now, to tell later that they changed: a copy of the job's
# two, and the size of the transcript, which only grows.
cp "$FOLDER/state.json" "$T/state.json.was" 2>"$T/err" && cp "$FOLDER/timeline.jsonl" "$T/timeline.jsonl.was" 2>"$T/err" \
    || unread job-files "the files in $FOLDER can't be copied$(because "$T/err")"
SIZE=$(wc -c 2>"$T/err" <"$LOG") || unread transcript "$LOG can't be read$(because "$T/err")"
# unchanged: 0 when they are still the same, 1 when not, and 2, with the reason
# in $T/err, when that can't be told, which must never look like "the same".
unchanged() {
    local f size
    for f in state.json timeline.jsonl; do
        cmp "$FOLDER/$f" "$T/$f.was" >/dev/null 2>"$T/err"
        case $? in 0) ;; 1) return 1 ;; *) return 2 ;; esac
    done
    size=$(wc -c 2>"$T/err" <"$LOG") || return 2
    [ "$size" = "$SIZE" ]
}

SAME=$(jq -rs --arg id "$ID" 'if length != 1 then error("not in a form this script knows") else .[0] end
    | .sessionId == $id and (.resumeSessionId // "" | IN("", $id))' "$FOLDER/state.json" 2>"$T/err") \
    || unread job-files "$FOLDER/state.json can't be read$(because "$T/err")"
[ "$SAME" = true ] || refuse other-id "the job's folder names another session id, so the job went on under it"

# The program, by Claude Code's own listing: the job's state alone can say
# done for a session that still runs. dc_job_row prints {} both for a job the
# listing doesn't name and for an empty listing, and dc_job_finished takes
# that {} for a program that ended, so the listing is read here. It would take
# an empty row for one too, so the entry goes to it straight from jq.
dc_with_deadline 10 "${DC_CLAUDE_CLI:-${CLAUDE_CLI:-claude}}" agents --json --all </dev/null >"$T/agents" 2>"$T/err" \
    && jq -es 'length == 1 and (.[0] | type) == "array" and all(.[0][]; type == "object")' "$T/agents" >/dev/null 2>>"$T/err" \
    || unread listing "Claude Code's listing of its jobs can't be read, so nothing says whether $ID still runs$(because "$T/err")"
LISTED=$(jq -r --arg j "$JOB" 'if . == [] then "empty" else map(select(.id == $j)) | length end' "$T/agents" 2>"$T/err") \
    && ENTRY=$(jq -c --arg j "$JOB" '.[] | select(.id == $j)' "$T/agents" 2>"$T/err") \
    || unread listing "job $JOB can't be looked up in Claude Code's listing, so nothing says whether $ID still runs$(because "$T/err")"
case "$LISTED" in
    1) ;;
    0) refuse not-listed "Claude Code's listing doesn't name job $JOB, so nothing says whether $ID still runs" ;;
    empty) refuse listing-empty "Claude Code lists no jobs at all, though $FOLDER exists, so nothing says whether $ID still runs" ;;
    *) unread listing "Claude Code's listing names job $JOB more than once, so nothing says which entry is $ID" ;;
esac
WHY=$(dc_job_finished "$CLAUDE_HOME" "$JOB" "$ENTRY") || refuse running "$WHY"
# Opened again outside its job, the session has another entry with its id, and
# the job's own says nothing of that. An entry without a job id is judged by its
# program and by this job's state.
jq -c --arg id "$ID" --arg j "$JOB" '.[] | select(.sessionId == $id and .id != $j)' "$T/agents" >"$T/also" 2>"$T/err" \
    || unread listing "the other entries of $ID can't be looked up in Claude Code's listing$(because "$T/err")"
while IFS= read -r ENTRY; do
    ALSO=$(jq -r '.id // "" | tostring' <<<"$ENTRY" 2>"$T/err") \
        || unread listing "another entry of $ID in Claude Code's listing can't be read$(because "$T/err")"
    WHY=$(dc_job_finished "$CLAUDE_HOME" "${ALSO:-$JOB}" "$ENTRY" </dev/null) \
        || { [ -n "$ALSO" ] || WHY="names no job, and ${WHY/#job $JOB/its program}"
            refuse running "another entry in Claude Code's listing has the id $ID, and $WHY"; }
done <"$T/also"

# The last turn: how it ended, when, and when the last message came. A prompt
# needs no look of its own: one after the last answer is itself the end.
# Only the first line may be half a one, where the tail begins inside it.
# unanswered: when the first message was taken up after that end. It got no turn,
# so nothing shows it was answered. A remove counts: a message taken up in the
# middle of a turn leaves the queue by one. A popAll doesn't: it gives the
# messages back to their sender.
HALF=false
[ "$SIZE" -le 1048576 ] || HALF=true
tail -c 1048576 "$LOG" | jq -cnR --argjson half "$HALF" '
    [inputs] | [to_entries[] | select(.value != "") | .key as $k | .value
        | if $k == 0 and $half then fromjson? else fromjson end | objects | select(.isSidechain != true)] as $all
    | ([$all[] | select(.type == "user" or .type == "assistant")] | last) as $end
    | [$all[] | select((.type == "attachment" and .attachment.type? == "queued_command")
        or (.type == "queue-operation" and .operation == "enqueue"))] as $prompts
    | ([$all | to_entries[] | select(.value.type == "user" or .value.type == "assistant") | .key] | last // -1) as $at
    | {unanswered: ([$all[$at + 1:][] | select((.type == "attachment" and .attachment.type? == "queued_command")
            or (.type == "queue-operation" and (.operation == "dequeue" or .operation == "remove")))
            | (.timestamp | strings | select(. != "")) // "an unknown time"] | first),
       clean: ($end.type == "assistant" and $end.isApiErrorMessage != true and $end.message.stop_reason == "end_turn"),
       ended: $end.timestamp, told: (($prompts | last) // $end).timestamp}' >"$T/turn" 2>"$T/err" \
    || unread transcript "$LOG can't be read$(because "$T/err")"
jq -e .clean "$T/turn" >/dev/null || refuse turn "the last turn of $ID didn't end normally, or a user line came after it; a short message to it starts a new turn, and once that has ended normally this no longer refuses"
UNANSWERED=$(jq -r '.unanswered // ""' "$T/turn" 2>"$T/err") || unread transcript "whether a message to $ID has no answer can't be read$(because "$T/err")"

jq -cs "$JQ_TIME"'def word: if type == "string" and . != "" then . else error("not in a form this script knows") end;
    if length != 1 then error("not in a form this script knows") else .[0] end
    | {open: ((.state | word) == "blocked" or (.tempo | word) == "blocked" or (any(.needs, .needsAsk, .block; nothing | not))),
       updated: .updatedAt}' "$FOLDER/state.json" >"$T/state" 2>"$T/err" \
    || unread job-files "$FOLDER/state.json isn't as this script knows it$(because "$T/err")"
jq -e '.open | not' "$T/state" >/dev/null || refuse open-for-person "the job record of $ID shows something open for a person; once that is settled and a later turn has ended normally, try again"

# LAST: the latest of the times a record has to be later than.
LAST=$(jq -rn --slurpfile a "$T/turn" --slurpfile b "$T/state" "$JQ_TIME"'[$a[0].ended, $a[0].told, $b[0].updated | t] | max' 2>"$T/err") \
    || unread times "a time in the files of $ID can't be read$(because "$T/err")"

# Both times are cut to whole seconds, so a blocked entry a second before the
# end of the last turn may belong to that end: it counts as not before it.
BLOCKED=$(jq -Rnr --slurpfile a "$T/turn" "$JQ_TIME"'
    [inputs | fromjson | if type == "object" and (.state | type) == "string" and .state != "" then . else error("not in a form this script knows") end]
    | if length == 0 then error("not in a form this script knows") else . end
    | [.[] | select(.state == "blocked") | .at | t] as $at
    | .[-1].state == "blocked" or any($at[]; . + 1 >= ($a[0].ended | t))' "$FOLDER/timeline.jsonl" 2>"$T/err") \
    || unread job-files "$FOLDER/timeline.jsonl isn't as this script knows it$(because "$T/err")"
[ "$BLOCKED" = false ] || refuse blocked "the timeline of $ID ends at a question for a person, or stood at one at or after the end of its last turn; once that is answered and a later turn has ended normally, try again"

# Messages it never read, over the whole transcript. grep's 1 is no such line;
# above that it failed, which mustn't look like a queue with nothing in it.
queue() { grep -F '"queue-operation"' "$LOG" 2>"$T/queue.err"; [ $? -le 1 ]; }
WAITING=$(queue | jq -s 'reduce (.[] | select(.type? == "queue-operation") | .operation) as $o (0;
        if $o == "enqueue" then . + 1 elif $o == "popAll" then 0
        elif $o == "dequeue" or $o == "remove" then ([. - 1, 0] | max) else error("not in a form this script knows") end)' 2>"$T/err") \
    || unread transcript "$LOG has a message queue this script can't follow$(because "$T/queue.err" "$T/err")"
[ "$WAITING" -eq 0 ] || refuse waiting "$WAITING message(s) to $ID were never read; its transcript has to show that they were read or removed before this can record"

# ---- its questions ----------------------------------------------------------
# open_at <session>: koto's open questions there, as a JSON array in $T/open. A
# field this doesn't know may say that something couldn't be read, so it fails
# the read, as `unread` does unless it is empty.
open_at() {
    "$KOTO" decisions open --at "$1" >"$T/asked" 2>"$T/err" </dev/null \
        && jq -cs --arg a "$1" "$JQ_TIME"'if length != 1 or .[0].v != 1 or .[0].at != $a or (.[0].questions | type) != "array"
            or (.[0] | (.unread | nothing | not) or del(.v, .at, .questions, .unread) != {}) then error("not in a form this script knows") else .[0].questions end' \
            "$T/asked" >"$T/open" 2>"$T/err"
}
# sound <record file>: a decision record koto reads: no link, at most 16 KiB.
# What jq says of another is in $T/err.
sound() {
    : >"$T/err"
    [ -f "$1" ] && [ ! -L "$1" ] && [ -r "$1" ] && [ "$(wc -c <"$1")" -le 16384 ] \
        && jq -es 'length == 1 and (.[0] | type == "object" and (.kind | type) == "string")' "$1" >/dev/null 2>"$T/err"
}
OWN=$STORE/$ANCHOR/ctx/koto/decisions
if [ -e "$OWN" ]; then
    [ -r "$OWN" ] && [ -x "$OWN" ] || unread question-records "$OWN can't be read"
    for f in "$OWN"/[0-9]*; do
        [ -e "$f" ] || [ -L "$f" ] || continue
        sound "$f" || unread question-records "$f isn't a record that can be read$(because "$T/err")"
    done
fi
open_at "$ANCHOR" || unread question-list "koto's list of the open questions of $ID can't be fully read: $(oneline "$T/asked" "$T/err")"
[ "$(jq length "$T/open")" -eq 0 ] || refuse question "a question that $ID raised, or one waiting on it, is open: $(jq -r '[.[] | .identity // .id // "unnamed" | tostring] | join(", ")' "$T/open")"

# koto lists nothing at the anchor for a question from a run the worker opened
# without it. That question's own record still names the worker, so the store's
# records are searched for the id, in linked folders too. grep and find name on
# stderr what they couldn't read, and anything there fails the search, as does
# their exit code. xargs doesn't pass grep's on, so the shell between them turns
# its 1, no match, into 0.
# In a session's folder the walk enters only ctx/koto/decisions and the records
# there, so a folder beside that path that can't be read doesn't fail it. find
# reads -path as a pattern, so the store's own path is escaped there: unescaped,
# one with a [ in it would match nothing and look like no question.
STORE_PAT=$(printf '%s\n' "$STORE" | sed 's/[][*?\\]/\\&/g') && [ -n "$STORE_PAT" ] || unread question-search "the path $STORE can't be made into a pattern"
search() {
    find -L "$STORE" -mindepth 2 -maxdepth 5 \( -path "$STORE_PAT/*/ctx" -o -path "$STORE_PAT/*/ctx/koto" -o -path "$STORE_PAT/*/ctx/koto/decisions" \
        -o -path "$STORE_PAT/*/ctx/koto/decisions/[0-9]*" -o -prune \) -path "$STORE_PAT/*/ctx/koto/decisions/[0-9]*" -print0 >"$T/files" 2>"$T/search.err" \
        || echo "find failed" >>"$T/search.err"
    # shellcheck disable=SC2016
    [ ! -s "$T/files" ] || xargs -0 bash -c 'grep -lF -e "$0" "$@"; [ $? -le 1 ]' "\"$ID\"" <"$T/files" >"$T/found" 2>>"$T/search.err" \
        || echo "grep failed" >>"$T/search.err"
    return 0
}
: >"$T/found"
dc_with_deadline "$SEARCH_SECS" search || unread question-search "the search of the question records in $STORE took longer than $SEARCH_SECS seconds"
[ ! -s "$T/search.err" ] || unread question-search "a question record can't be searched: $(oneline "$T/search.err")"
while IFS= read -r f; do
    from=${f#"$STORE/"}
    from=${from%%/*}
    [ "$from" != "$ANCHOR" ] || continue
    sound "$f" || unread question-search "$f names $ID and isn't a record that can be read$(because "$T/err")"
    MINE=$(jq --arg id "$ID" '.kind == "escalate" and .decider.harness.value == $id' "$f" 2>"$T/err") \
        || unread question-search "$f names $ID, and who raised it can't be read$(because "$T/err")"
    [ "$MINE" = true ] || continue
    open_at "$from" || unread question-list "koto's list of the open questions of $from, where $ID raised one, can't be fully read: $(oneline "$T/asked" "$T/err")"
    jq -e --arg s "$from" --arg n "${f##*/}" 'any(.[]; .session == $s and .id == $n) | not' "$T/open" >/dev/null \
        || refuse question "a question that $ID raised in $from is open: ${f##*/}"
done <"$T/found"

# ---- the record -------------------------------------------------------------
# What the dispatcher's anchor says is read last, so a keep recorded during the
# checks above is seen too.
#
# judgments: the settled keep and finished judgments on this session that are
# in effect, as a JSON array in $T/said, oldest first. Any record there that
# can't be read may be one of them, so it fails the read, and so does a status
# koto doesn't document.
judgments() {
    "$KOTO" decisions list "$DISPATCHER" --format v1 --kind judgment >"$T/judg" 2>"$T/err" </dev/null || return 1
    jq -cs --arg d "$DISPATCHER" --arg w "$ID" "$JQ_TIME"'
        if length != 1 or .[0].session != $d or (.[0].decisions | type) != "array" then error("not in a form this script knows") else .[0].decisions end
        | map(if (.status | IN("in-effect", "reversed", "refused") | not) or (.decision | type) != "object" then error("not in a form this script knows") else . end
            | select(.status == "in-effect" and .decision.kind == "judgment" and .decision.outcome == "settled")
            | .id as $id | .decision | select(.subject.what == "finished:" + $w or .subject.what == "keep:" + $w)
            | {what: (.subject.what | split(":")[0]), id: $id, time, t: (.time | past),
               who: ([.decider.harness.value?, .decider.session.value?, "an unknown session"] | map(strings | select(. != ""))[0])})
        | sort_by(.t)' "$T/judg" >"$T/said" 2>>"$T/err"
}
judgments || unread decisions "what $DISPATCHER recorded can't be fully read, and a record there may ask to keep $ID: $(oneline "$T/err")"
# keeps: who asked to keep the session, when, and how to take that back. The
# command names the dispatcher's anchor as the reverser's own session too: koto
# refuses a reversal from a session that isn't on the judgment's chain, and the
# driver of a run that took over isn't.
keeps() {
    jq -r --arg d "$DISPATCHER" '[.[] | select(.what == "keep")
        | "\(.who) asked at \(.time) to keep it; koto decisions reverse --in \($d) \($d) \(.id) --reason \"<why>\" takes that back"] | join("; ")' "$T/said"
}
KEEPS=$(keeps 2>"$T/err") || unread decisions "whether a record in $DISPATCHER asks to keep $ID can't be read$(because "$T/err")"
[ -z "$KEEPS" ] || refuse keep "$KEEPS"
unchanged
case $? in
    0) ;;
    1) refuse changed "the files of $ID changed during the checks; read what is new and try again" ;;
    *) unread job-files "nothing says whether the files of $ID changed during the checks$(because "$T/err")" ;;
esac
# This refusal names a way to record by hand, and nothing checks a record made
# so. It comes after the checks that can find a reason against one that lasts;
# what is left below, files that changed just now or have a time in the future,
# says only that it's too early. It comes before the look for an earlier record,
# so a record made by hand doesn't end this refusal; a later turn does.
[ -z "$UNANSWERED" ] || refuse waiting "a message to $ID was taken up at $UNANSWERED, after its last turn, and no turn followed, so nothing shows it was answered; wake the session so it answers, or read that message: if it is dealt with, or if it only concerned a subagent of that session, record it by hand: koto decisions record $DISPATCHER --kind judgment --outcome settled --subject what=finished:$ID"

# standing: the latest finished judgment that is later than LAST by the rule in
# the header, as "<id> <time>", or nothing.
standing() {
    jq -r --argjson last "$LAST" 'map(select(.what == "finished")) | last | select(. != null and .t > $last + 1) | "\(.id) \(.time)"' "$T/said"
}
OLD=$(standing 2>"$T/err") || unread decisions "whether $DISPATCHER holds an earlier record of $ID that counts can't be read$(because "$T/err")"
if [ -n "$OLD" ]; then
    echo "$PROG: counts: $DISPATCHER $OLD"
    exit 0
fi

# Claude Code still writes to a job's folder for some seconds after a stop, and
# such a write can set updatedAt later than the record. So nothing is recorded
# until the files have been still for a while. Their times decide only that,
# never whether a record counts. The wait can come out up to a second shorter or
# longer: a stamp holds whole seconds, and on some systems so does -nt.
#
# stamp <seconds>: a file as last changed that far from now, for -nt. touch -t
# reads its time in the local zone, so it runs in UTC, as strftime writes it: a
# local hour can come twice when clocks change. It is made anew each time, as
# -nt gives an answer without an error when a file is missing.
stamp() {
    local at
    rm -f "$T/stamp" && at=$(jq -rn --argjson n "$1" 'now + $n | strftime("%Y%m%d%H%M.%S")') \
        && TZ=UTC touch -t "$at" "$T/stamp" && [ -e "$T/stamp" ]
}
for f in "$FOLDER/state.json" "$FOLDER/timeline.jsonl"; do
    # One second past now: a stamp is cut to whole seconds, a file's time isn't.
    stamp 1 2>"$T/err" && [ -e "$f" ] || unread times "when $f last changed can't be read$(because "$T/err")"
    [ ! "$f" -nt "$T/stamp" ] || unread times "$f has a time in the future"
    stamp -$SETTLE_SECS 2>"$T/err" || unread times "when $f last changed can't be read$(because "$T/err")"
    [ ! "$f" -nt "$T/stamp" ] || refuse settling "$f changed in the last $SETTLE_SECS seconds; try again shortly"
done
NOW=$(date +%s)
[ "$LAST" -le "$NOW" ] || unread times "something in $ID has a time in the future"
[ $((NOW - LAST)) -ge $SETTLE_SECS ] || refuse settling "something in $ID changed $((NOW - LAST)) seconds ago; try again shortly"

"$KOTO" decisions record "$DISPATCHER" --kind judgment --outcome settled --subject "what=finished:$ID" >"$T/new" 2>"$T/err" </dev/null \
    || unread record "koto refused the record: $(oneline "$T/new" "$T/err")"
NEW=$(jq -r '.id' "$T/new" 2>"$T/new.err")
judgments && [ -n "$NEW" ] && GOT=$(standing 2>"$T/err") && [ "${GOT%% *}" = "$NEW" ] \
    && KEEPS=$(keeps 2>"$T/err") && [ -z "$KEEPS" ] && unchanged || {
    say read-back "the record ${NEW:-of unknown id} in $DISPATCHER doesn't read back as one that counts$(because "$T/new.err" "$T/err")" "it was written; run this again to see whether it counts"
    exit 3
}
echo "$PROG: recorded: $DISPATCHER $GOT"
