#!/usr/bin/env bash
# cut-capture.sh -- find a coordinator session's context cuts and send each
# one once, as a coordinator-cut / cut event, through scripts/emit-event.sh.
# docs/designs/DESIGN-coordinator-succession-context-breakdown.md is the
# design; cut-breakdown.jq turns a transcript into the records.
#
# Usage:
#   cut-capture.sh compute --transcript <file> --events <file>
#                  --capture <loop|takeover|close|reap|stale> [--session <id>]
#                  [--after <file>] [--successor <id>] [--lineage <id>]
#                  [--workspace <file>] [--home <dir>] [--tmpdir <dir>] [--cut <n>]
#   cut-capture.sh compute --no-transcript --events <file> --capture <reap|stale>
#                  --session <id> [--ledger <file>] [--lineage <id>]
#   cut-capture.sh repos --from <dir>
#   cut-capture.sh gate --session <koto session> [--capture <loop|takeover|close>]
#   cut-capture.sh reap
#
# --after is the successor's transcript, which gives a takeover's handover
# cut its context_after and, without --successor, its successor. --successor
# and --lineage are Claude session ids; a value of any other shape is left
# out. --lineage, when given, is every record's cut.lineage in place of the
# event log header's session_id.
#
# compute is offline: it reads a saved transcript and a koto state file (its
# header line, then its events) and prints one NDJSON line per finished cut,
# keys sorted, so the same input always prints the same bytes. It sends
# nothing and writes nothing. --session names the agent session the
# transcript belongs to; without it the transcript's file name gives it when
# that name is a session id, and the boundary entry's sessionId otherwise.
# Exit 0 on success (no cut prints nothing), 64 on a usage error, 2 when an
# input can't be read. --capture reap and stale print the session-end cut as
# a crash (cause crash, form end).
#
# --cut <n> (a positive integer) prints cut n's record alone, or nothing when
# the transcript has no such finished cut, reading only that cut's window:
# the lines after boundary n - 1 up to the first turn after boundary n, or,
# for the session-end cut, after the last boundary to the end, plus the few
# earlier lines the window's results and its first tick depend on. Its
# record is byte for byte the one compute prints for that cut without
# --cut. --after is read only up to its first turn, with or without it.
#
# --no-transcript is the crash of a session whose transcript is gone: one
# record from the events file and --ledger (the run's telemetry/cuts-sent
# text) alone, cut-breakdown.jq's transcript-less crash. It needs --session
# and a --capture of reap or stale, and refuses --transcript and --cut (exit
# 64).
# --ledger is read only with it.
#
# The item labels need to know where each file tool's path lands, which jq
# can't find out, so compute resolves them here first. --workspace is the
# repository set, one `<visibility><TAB><absolute clone path>` line per clone
# (what `repos` prints; none by default). --home and --tmpdir default to
# $HOME and ${TMPDIR:-/tmp}. The home, the temporary directory and each clone
# path are resolved physically, then every distinct (calling entry's cwd,
# tool path) pair in the transcript: `~` against the home, a relative path
# against the cwd, physically up to the deepest part that exists and
# lexically after it, a symbolic link on the last part followed up to 8
# levels. A relative path with no absolute cwd resolves to nothing. All of
# it reaches cut-breakdown.jq as --rawfile and --arg values, never as code.
#
# repos walks up from <dir> to the nearest directory holding a niwa
# instance's workspace-context.md and prints one workspace line per clone it
# lists, sorted by path. A clone is public only when it is listed under
# `### public/` and its CLAUDE.md, when readable, doesn't declare
# `## Repo Visibility: Private`; every other clone is private, so one whose
# visibility can't be read never has its paths sent. An entry holding a
# control character or `..` is skipped. No workspace-context.md above <dir>
# prints nothing; repos always exits 0 once its arguments parse.
#
# gate is the cut_capture_loop, cut_capture_takeover and cut_capture_close
# gate, one name per --capture. It always exits 0 and prints nothing, so the
# capture never decides where a run goes: only roadmap_close_step reads it,
# with each step's transition listed once per code the gate can end with (0,
# -1, 1, 126, 127, 137, 143), all to the same target, since koto refuses a
# state none of whose gates a transition routes on. Every step
# that can't go on stops quietly; a --capture outside loop, takeover and close
# does nothing. --capture loop,
# the default, is the gate on the loop read states (pick_facts and
# take_report), and runs as below. --capture close, on rotation_end and
# roadmap_close_step, runs the same steps with compute's --capture close, so
# the caller's last compactions and its finish cut are sent. --capture
# takeover, on reconcile_pass, sends the predecessor's last cuts from the
# successor: the caller must be the run's recorded driver; the predecessor is
# the run coord-log.sh predecessor names; its session is the last of its
# record/meta.sessions that isn't the caller (none, no gate); compute runs
# --capture takeover over that session's transcript and the predecessor's
# koto state file, with the caller's transcript as --after, the caller as
# --successor and this run's record/meta.lineage as --lineage. The cuts go on
# this run's ledger alone; the predecessor's is never written. Every mode
# passes the run's record/meta.lineage, when it holds one, as --lineage. The
# loop steps:
#
#   1. The caller is CLAUDE_CODE_SESSION_ID, a Claude session id. The run's
#      driver is record/meta's `driver`, the session koto recorded at the
#      run's latest takeover or creation; a caller that isn't it sends
#      nothing. A run with no recorded driver (a fresh start that was never
#      taken over) is driven by whoever ticks it, as the record writers'
#      driver check treats it.
#   2. The caller's transcript is the one `<id>.jsonl` under
#      $HOME/.claude/projects (directly or one directory down). None, no
#      gate.
#   3. The pending cuts are found before any is computed: the boundaries,
#      from the lines holding one, give cut ids `<session>:1` up to one per
#      boundary (plus the session-end cut for every capture but loop), and a
#      cut is pending unless its id is on the run's `telemetry/cuts-sent`
#      ledger or given up in its `telemetry/cut-retries` record. Each is
#      computed oldest first, as compute --cut computes it, over the run's
#      koto state file with `repos --from "$PWD"` as its workspace, and sent
#      at once with emit-event.sh --status; a cut the sender didn't run for
#      (the off switch, no sender, the date gate) stays pending.
#   4. After each send the ledger is rewritten whole, one line per sent cut:
#      `<cut id> <cut.at>`, with `koto context add --from-file`. A crash's
#      line is `<cut id> <cut.at> crash`, and a crash whose session already
#      has such a line isn't sent, whatever its id, so a session gets one
#      crash. A line is matched on its first field alone, so a crash line
#      reads as sent like any other.
#
# Every pass sends a cut or counts a try toward that cut's give-up, however
# slow the host. The pass's first compute always starts, whatever time is
# left, under the full bound of 3 seconds. Each later compute starts only
# while the pass's deadline of 5 seconds leaves 2 seconds, its bound cut
# short to what the deadline leaves after a second kept for the send. Each
# compute runs in a process group of its own. The whole pass is killed at a
# hard cap of 20 seconds, well inside koto's 30-second gate limit, so a
# hung step can't get the gate killed. A compute that overruns the full
# bound adds a try to the retry record of the run the cut is for
# (`<cut id> <tries>` lines, rewritten whole; a line that isn't an id and a
# count of 1 to 3 is ignored, as if absent) and ends that run's capture for
# the pass, so a session's cuts go out in order; a later compute killed
# under a shortened bound adds no try and stays pending. At 3 tries the cut
# is given up, never computed again, and later cuts go on without it. A
# cut's retry line is removed with the ledger write that records its send.
# CUT_CAPTURE_DEADLINE and CUT_CAPTURE_BOUND can only shorten the two
# limits: an integer from 0 up to 5, and from 1 up to 3, else ignored.
#
# The loop capture also runs the stale-run check, after the caller's own
# cuts, whether or not the caller had anything to send, and only when the
# caller computed nothing or 2 seconds of the deadline are left (else not,
# and unstamped, so the next pass runs it). It runs at most once every
# 600 seconds per run: the caller's run keeps the time of its last check in
# telemetry/stale-check, written before any other run is read (a value that
# isn't an integer counts as absent). Its scope is the directory holding the
# nearest workspace-context.md at or above $PWD; none, no check. A candidate
# is another live run (coord-log.sh live-runs) whose log header's
# execution_dir is that directory or under it, and whose recorded driver is a
# Claude session id that isn't the caller. It is stale when its driver's
# transcript has no user or assistant entry stamped in the last 6000 seconds,
# or, with no transcript, when its log's newest event is older than that.
# Each stale run is sent for as reap sends, with --capture stale, on its own
# ledger.
#
# reap is niwa's on-reap step for a coordinator session, run by
# unit-removed.sh record. It reads NIWA_SESSION_ID (a Claude session id) and
# NIWA_INSTANCE_PATH (an absolute plain path), takes no arguments, always
# exits 0 and prints nothing. Its run is the one live run whose recorded
# driver is that session and whose execution_dir is the instance path or
# under it; none or several, nothing. compute runs with --capture reap over
# the driver's transcript, or in the --no-transcript form with the run's
# ledger when it's gone, and every cut not on the run's ledger is sent and
# recorded there as the loop sends. A path is under another only at a
# component boundary: /x/inst2 isn't under /x/inst. It looks only at the runs
# koto lists under the instance path (cc_reap_runs), so a reap with none there
# is one koto call, and it stops at its own cap, CC_REAP_CAP.
#
# Requires: bash 3.2+, jq, koto.

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd -P)
ROOT=$(cd "$HERE/../../.." && pwd -P)
PROG_JQ="$HERE/cut-breakdown.jq"
CLASSES_TSV="$HERE/cut-classes.tsv"
EMIT="$ROOT/scripts/emit-event.sh"
KOTO=${KOTO_BIN:-koto}
LEDGER_KEY=telemetry/cuts-sent
STALE_KEY=telemetry/stale-check
STALE_EVERY=600
STALE_AFTER=6000
RETRY_KEY=telemetry/cut-retries
# The capture's limits, in seconds: the deadline after which a pass starts
# no compute but its first, one cut's compute, and the hard cap at which the
# whole pass is killed. koto kills a gate at 30 seconds, so the cap ends a
# pass well inside that. A cut whose compute overran three times is given
# up. The environment can only shorten the deadline and the bound, never
# lengthen them; a deadline of 0 has passed before the pass begins.
CC_DEADLINE=5
CC_BOUND=3
CC_CAP=20
# The reap's own cap. niwa gives the whole on-reap command 20 seconds, and a
# `koto session anchor close` runs ahead of the reap in that command, so the
# reap stops at 12 and leaves 8 for the close and for starting the processes.
CC_REAP_CAP=12
CC_GIVE_UP=3
case ${CUT_CAPTURE_DEADLINE:-} in [0-5]) CC_DEADLINE=$CUT_CAPTURE_DEADLINE ;; esac
case ${CUT_CAPTURE_BOUND:-} in [1-3]) CC_BOUND=$CUT_CAPTURE_BOUND ;; esac
CC_T0=""
CC_COMPUTED=0

RE_CLAUDE_ID='^[0-9a-f][0-9a-f-]{7,63}$'
RE_KOTO_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$'
RE_ID='^[A-Za-z0-9._:-]{1,128}$'

usage() {
    echo "usage: cut-capture.sh compute --transcript <file> --events <file> --capture <loop|takeover|close|reap|stale> [--session <id>] [--after <file>] [--successor <id>] [--lineage <id>] [--workspace <file>] [--home <dir>] [--tmpdir <dir>] [--cut <n>]" >&2
    echo "       cut-capture.sh compute --no-transcript --events <file> --capture <reap|stale> --session <id> [--ledger <file>] [--lineage <id>]" >&2
    echo "       cut-capture.sh repos --from <dir>" >&2
    echo "       cut-capture.sh gate --session <koto session> [--capture <loop|takeover|close>]" >&2
    echo "       cut-capture.sh reap" >&2
    exit 64
}

# The tools whose path a label is built from. cut-breakdown.jq holds the
# same list; a pair this script didn't resolve is labelled system-file.
FILE_TOOLS='["Read","Write","Edit","MultiEdit","NotebookEdit","Grep","Glob"]'

# cc_resolve <absolute path> [<links followed>]: the path resolved physically
# up to its deepest existing part and lexically after it, a symbolic link on
# its last part followed up to 8 levels. A path that isn't absolute prints
# nothing and fails. Only a part that is a link costs a `cd -P`: a real
# directory under a physical path is already physical.
cc_resolve() {
    cc_resolve_to "$@" || return
    printf '%s' "$CC_R"
}

# cc_resolve_to: as cc_resolve, the result left in CC_R instead of printed,
# so a caller resolving many paths forks no subshell for each.
CC_R=""
cc_resolve_to() {
    local p=$1 n=${2:-0} cur=/ live=1 i=0 cnt part next tgt
    CC_R=""
    local -a raw parts
    case "$p" in /*) ;; *) return 1 ;; esac
    IFS=/ read -r -a raw <<EOF
$p
EOF
    parts=()
    for part in ${raw[@]+"${raw[@]}"}; do
        case "$part" in '' | .) ;; *) parts+=("$part") ;; esac
    done
    cnt=${#parts[@]}
    while [ "$i" -lt "$cnt" ]; do
        part=${parts[$i]}
        i=$((i + 1))
        if [ "$part" = .. ]; then
            # cur is physical while live, so its parent is too.
            cur=${cur%/*}
            [ -n "$cur" ] || cur=/
            continue
        fi
        if [ "$cur" = / ]; then next=/$part; else next=$cur/$part; fi
        if [ "$live" = 1 ] && [ -L "$next" ]; then
            if [ "$i" -eq "$cnt" ] && [ "$n" -lt 8 ]; then
                tgt=$(readlink -- "$next" 2>/dev/null) || tgt=""
                case "$tgt" in *$'\n'* | *$'\t'*) tgt="" ;; esac
                if [ -n "$tgt" ]; then
                    case "$tgt" in /*) ;; *) tgt=$cur/$tgt ;; esac
                    cc_resolve_to "$tgt" $((n + 1))
                    return
                fi
            fi
            if [ -d "$next" ]; then
                cur=$(cd -P -- "$next" 2>/dev/null && pwd -P) || { cur=$next; live=0; }
            else
                cur=$next
                live=0
            fi
        elif [ "$live" = 1 ] && [ -d "$next" ]; then
            cur=$next
        else
            # A file, or a part that doesn't exist: lexical from here on.
            cur=$next
            live=0
        fi
    done
    CC_R=$cur
}

# cc_dir <dir>: the directory resolved physically, or nothing when it isn't
# an absolute path.
cc_dir() {
    [ -n "$1" ] || return 0
    cc_resolve "$1" 2>/dev/null || :
}

# cc_clones <workspace file>: each workspace line with its clone path
# resolved physically, so a clone reached through a link still matches.
cc_clones() {
    local vis path r
    [ -n "$1" ] || return 0
    while IFS=$'\t' read -r vis path || [ -n "$vis" ]; do
        case "$path" in /*) ;; *) continue ;; esac
        [[ "$vis$path" =~ [[:cntrl:]] ]] && continue
        r=$(cc_resolve "$path") || continue
        printf '%s\t%s\n' "$vis" "$r"
    done <"$1"
}

# cc_pairs <transcript> <home>: one `<cwd><TAB><path><TAB><resolved>` line
# per distinct (calling entry's cwd, path) pair of a file tool call. A pair
# holding a control character is left out, so every line splits cleanly.
cc_pairs() {
    local cwd path abs r
    # Only a line holding a tool call can hold a pair, and every such line
    # holds the quoted string "tool_use", so the rest is never parsed.
    grep -F '"tool_use"' "$1" 2>/dev/null | jq -r -n --rawfile t /dev/stdin --argjson ft "$FILE_TOOLS" '
        [$t | split("\n")[] | select(length > 0) | (fromjson? // empty)
         | select(type == "object" and .type == "assistant" and (.isSidechain // false) != true)
         | (if (.cwd | type) == "string" then .cwd else "" end) as $c
         | (.message.content? // [] | if type == "array" then .[] else empty end)
         | select(type == "object" and .type == "tool_use"
                  and (.name as $n | any($ft[]; . == $n)))
         | ((.input.file_path? // .input.notebook_path? // .input.path? // null) | strings? // null) as $p
         | select($p != null)
         | [$c, $p]]
        | unique[]
        | select(all(.[]; explode | all(. >= 32 and . != 127)))
        | "x\(.[0])\t\(.[1])"' 2>/dev/null \
    | while IFS=$'\t' read -r cwd path; do
        # The leading x keeps an empty cwd from being read as whitespace.
        cwd=${cwd#x}
        case "$path" in
            '~' | '~/'*)
                if [ -n "$2" ]; then abs=$2/${path#'~'}; else abs=""; fi ;;
            /*) abs=$path ;;
            *) case "$cwd" in /*) abs=$cwd/$path ;; *) abs="" ;; esac ;;
        esac
        r=""
        if [ -n "$abs" ] && cc_resolve_to "$abs"; then r=$CC_R; fi
        printf '%s\t%s\t%s\n' "$cwd" "$path" "$r"
    done
}

# CC_INPUT: the jq that builds cut-breakdown.jq's input from cc_compute's
# --rawfile and --arg values. It runs in the program's own jq, ahead of the
# program, so the transcript is parsed once and never written out and read
# back between two jq runs.
CC_INPUT='{
    transcript: [$in_t | split("\n")[] | select(length > 0) | (fromjson? // empty)],
    events: [$in_e | split("\n")[] | select(length > 0) | (fromjson? // empty)],
    after: [$in_a | split("\n")[] | select(length > 0) | (fromjson? // empty)],
    pre: [$in_pre | split("\n")[] | select(length > 0) | (fromjson? // empty)],
    capture: $in_cap, session: $in_s, rules: $in_r, successor: $in_succ, lineage: $in_lin,
    no_transcript: ($in_nt == "1"), ledger: $in_l, win: $in_win,
    workspace: $in_w, resolved: $in_p, home: $in_home, tmpdir: $in_tmp}'

# cc_turn_after <file> <line>: the number of the first line after <line>
# that is a turn (an assistant entry with usage and a message id, not a
# sidechain's); nothing when none is. It reads only up to that line.
cc_turn_after() {
    # A jq whose program runs over several lines takes its stderr redirect on
    # the line that names it, here and below: the discards scan judges a call
    # on the line holding the redirect and doesn't see a later one.
    tail -n "+$(($2 + 1))" "$1" 2>/dev/null | jq -R -n -r --argjson b "$2" 2>/dev/null '
        first(foreach inputs as $l (0; . + 1; [., $l])
          | select(.[1] | (fromjson? // null)
                   | type == "object" and .type == "assistant" and (.isSidechain // false) != true
                     and (.message.usage | type) == "object" and (.message.id | type) == "string")
          | .[0] + $b) // empty'
}

# cc_after_head <file>: the successor's transcript up to its first turn, all
# that a handover reads of it; nothing when it has no turn.
cc_after_head() {
    local n
    [ -n "$1" ] || return 0
    n=$(cc_turn_after "$1" 0)
    [ -n "$n" ] || return 0
    head -n "$n" "$1"
}

# cc_compute <transcript> <events> <capture> <session> <workspace> <home>
# <tmpdir> [<after> <successor> <lineage> <no transcript: 1> <ledger> <win>
# <pre>]: the NDJSON records. <win> is cut-breakdown.jq's win object, as
# JSON, when <transcript> is one cut's window, and <pre> the entries from
# before it (cc_cut).
cc_compute() {
    local t=$1 e=$2 cap=$3 sess=$4 ws=$5 home tmp after=${8:-} succ=${9:-} lin=${10:-} nt=${11:-} led=${12:-}
    local win=${13:-null} pre=${14:-}
    [ -r "$t" ] || return 2
    [ -r "$e" ] || return 2
    [ -z "$ws" ] || [ -r "$ws" ] || return 2
    [ -z "$after" ] || [ -r "$after" ] || return 2
    [ -z "$led" ] || [ -r "$led" ] || return 2
    [ -z "$pre" ] || [ -r "$pre" ] || return 2
    home=$(cc_dir "$6")
    tmp=$(cc_dir "$7")
    jq -n -c -S --rawfile in_t "$t" --rawfile in_e "$e" --rawfile in_r "$CLASSES_TSV" \
        --arg in_cap "$cap" --arg in_s "$sess" \
        --rawfile in_w <(cc_clones "$ws") --rawfile in_p <(cat ${pre:+"$pre"} "$t" | cc_pairs /dev/stdin "$home") \
        --rawfile in_a <(cc_after_head "$after") --arg in_succ "$succ" --arg in_lin "$lin" \
        --arg in_nt "$nt" --rawfile in_l "${led:-/dev/null}" \
        --argjson in_win "$win" --rawfile in_pre "${pre:-/dev/null}" \
        --arg in_home "$home" --arg in_tmp "$tmp" \
        -f <(printf '%s\n| ' "$CC_INPUT"; cat "$PROG_JQ")
}

# cc_bounds <transcript> <events>: the line numbers of the boundaries the
# whole breakdown counts, one per line. Every boundary line holds the quoted
# string "compact_boundary", so only those lines are parsed; a line merely
# mentioning it holds it escaped, and the parse drops any other.
cc_bounds() {
    grep -n -F '"compact_boundary"' "$1" 2>/dev/null \
        | jq -R -n -c --rawfile e "$2" 2>/dev/null '{mode: "bounds",
            events: [$e | split("\n")[] | select(length > 0) | (fromjson? // empty)],
            lines: [inputs | capture("^(?<n>[0-9]+):(?<j>.*)$")
                    | {n: (.n | tonumber), e: (.j | fromjson? // null)}]}' \
        | jq -r -f "$PROG_JQ"
}

# cc_pre <transcript> <window start> <window file> <events> <scratch dir>:
# the lines before the window that its breakdown reads, in file order: the
# calls whose results the window holds (found by their ids, which a result
# names in tool_use_id and a call in id), and the call and result of the
# last koto next tick before it (the calls found by a scan for the literal
# command, their results by their ids). The tick's result is looked for among
# the last 50 lines naming a tick's id that carry a tool_use_id key.
cc_pre() {
    local t=$1 s=$2 w=$3 e=$4 d=$5 wf rid uline n tab=$'\t'
    [ "$s" -gt 1 ] || return 0
    : >"$d/pre.n"
    # Result ids come only from lines holding a result, and calls only from
    # lines holding one: other entries (a data-flow record, say) list
    # earlier tool ids by the hundred, and taking those would pull most of
    # the file into the window. Every id taken is still one a result names.
    grep -F '"tool_result"' "$w" 2>/dev/null | grep -o -E '"tool_use_id" *: *"[^"]*"' \
        | sed -E 's/.*"([^"]*)"$/\1/' | sort -u >"$d/rids"
    grep -o -E '"id" *: *"[^"]*"' "$w" 2>/dev/null | sed -E 's/.*"([^"]*)"$/\1/' | sort -u >"$d/wids"
    # The result ids no window line names. grep, not comm: comm is neither a
    # POSIX utility the suites' PATH carries nor a tool requires.tsv declares.
    grep -v -x -F -f "$d/wids" "$d/rids" >"$d/mids"
    if [ -s "$d/mids" ]; then
        head -n "$((s - 1))" "$t" | grep -n -F -f "$d/mids" | grep -F '"tool_use"' >>"$d/pre.n"
    fi
    wf=$(jq -R -n -r 'first(inputs | select(length > 0) | (fromjson? // empty)) | .workflow // "" | strings' 2>/dev/null \
        "$e") || wf=""
    if [ -n "$wf" ]; then
        head -n "$((s - 1))" "$t" | grep -n -F 'koto next' \
            | jq -R -r --arg wf "$wf" 2>/dev/null '($wf | gsub("\\."; "\\.")) as $re
                | capture("^(?<n>[0-9]+):(?<j>.*)$") as $c
                | ($c.j | fromjson? // null)
                | select(type == "object" and .type == "assistant" and (.isSidechain // false) != true)
                | (.message.content | if type == "array" then .[] else empty end)
                | select(type == "object" and .type == "tool_use" and (.id | type) == "string"
                         and (.input.command | type) == "string"
                         and (.input.command | test("(^|[ ;&|(])koto next " + $re + "( |$)")))
                | "\(.id)\t\($c.n)"' >"$d/kids"
        if [ -s "$d/kids" ]; then
            cut -f 1 "$d/kids" >"$d/kpat"
            rid=$(head -n "$((s - 1))" "$t" | grep -n -F -f "$d/kpat" | grep -F '"tool_use_id"' | tail -n 50 \
                | jq -R -r -n --rawfile k "$d/kpat" 2>/dev/null '($k | split("\n") | map(select(length > 0))) as $ids
                    | [inputs | capture("^(?<n>[0-9]+):(?<j>.*)$") as $c
                       | ($c.j | fromjson? // null)
                       | select(type == "object" and .type == "user" and (.isSidechain // false) != true)
                       | (.message.content | if type == "array" then .[] else empty end)
                       | select(type == "object" and .type == "tool_result")
                       | .tool_use_id as $u | select(any($ids[]; . == $u))
                       | "\($c.n)\t\($u)"] | last // empty') || rid=""
            if [ -n "$rid" ]; then
                uline=$(awk -F '\t' -v id="${rid#*"$tab"}" '$1 == id { n = $2 } END { if (n) print n }' "$d/kids")
                for n in ${uline:+"$uline"} "${rid%%"$tab"*}"; do
                    printf '%s:' "$n" >>"$d/pre.n"
                    sed -n "${n}p;${n}q" "$t" >>"$d/pre.n"
                done
            fi
        fi
    fi
    sort -t : -k 1,1n -u "$d/pre.n" | cut -d : -f 2-
}

# cc_cut <transcript> <events> <n> <bounds file> <scratch dir> <capture>
# <session> <workspace> <home> <tmpdir> <after> <successor> <lineage>: the
# record of the session's cut n, or nothing, read from that cut's window
# alone. Cut n of a session with k boundaries is a compaction cut when n is
# at most k, its window the lines after boundary n - 1 up to the first turn
# after boundary n (none, the cut isn't finished); n = k + 1 is the
# session-end cut, its window the lines after boundary k to the end. The
# window's record is byte for byte the one the whole transcript gives.
cc_cut() {
    local t=$1 e=$2 n=$3 bf=$4 d=$5 cap=$6 sess=$7 ws=$8 home=$9 tmp=${10} after=${11} succ=${12} lin=${13}
    local k b lo=0 end="" kind s fu=true win
    k=$(wc -l <"$bf" | tr -d ' ')
    if [ "$n" -le "$k" ]; then
        b=$(sed -n "${n}p" "$bf")
        [ "$n" = 1 ] || lo=$(sed -n "$((n - 1))p" "$bf")
        end=$(cc_turn_after "$t" "$b")
        [ -n "$end" ] || return 0
        kind=compaction
    elif [ "$n" = $((k + 1)) ]; then
        [ "$k" = 0 ] || lo=$(sed -n "${k}p" "$bf")
        kind=end
    else
        return 0
    fi
    s=$((lo + 1))
    if [ -n "$end" ]; then
        sed -n "${s},${end}p;${end}q" "$t" >"$d/win" || return 2
    else
        tail -n "+$s" "$t" >"$d/win" || return 2
    fi
    # The file's first user line is in the window when no line before it is
    # one.
    if [ "$s" -gt 1 ] && [ -n "$(head -n "$((s - 1))" "$t" | jq -R -n 2>/dev/null 'first(inputs | (fromjson? // null)
            | select(type == "object" and .type == "user" and (.isSidechain // false) != true
                     and (.message.content | type) == "string")) | true')" ]; then
        fu=false
    fi
    cc_pre "$t" "$s" "$d/win" "$e" "$d" >"$d/pre" || return 2
    win=$(jq -n -c --argjson b "$((n - 1))" --arg k "$kind" --argjson f "$fu" \
        '{base: $b, kind: $k, first_user: $f}') || return 2
    cc_compute "$d/win" "$e" "$cap" "$sess" "$ws" "$home" "$tmp" "$after" "$succ" "$lin" "" "" "$win" "$d/pre"
}

cmd_compute() {
    local t="" e="" cap="" sess="" ws="" home=${HOME:-} tmp=${TMPDIR:-/tmp} after="" succ="" lin="" nt="" led="" cut="" d rc
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --transcript) [ "$#" -ge 2 ] || usage; t=$2; shift ;;
            --no-transcript) nt=1 ;;
            --cut) [ "$#" -ge 2 ] && [ -n "$2" ] || usage; cut=$2; shift ;;
            --ledger) [ "$#" -ge 2 ] || usage; led=$2; shift ;;
            --after) [ "$#" -ge 2 ] || usage; after=$2; shift ;;
            --successor) [ "$#" -ge 2 ] || usage; succ=$2; shift ;;
            --lineage) [ "$#" -ge 2 ] || usage; lin=$2; shift ;;
            --events) [ "$#" -ge 2 ] || usage; e=$2; shift ;;
            --capture) [ "$#" -ge 2 ] || usage; cap=$2; shift ;;
            --session) [ "$#" -ge 2 ] || usage; sess=$2; shift ;;
            --workspace) [ "$#" -ge 2 ] || usage; ws=$2; shift ;;
            --home) [ "$#" -ge 2 ] || usage; home=$2; shift ;;
            --tmpdir) [ "$#" -ge 2 ] || usage; tmp=$2; shift ;;
            *) usage ;;
        esac
        shift
    done
    [ -n "$e" ] || usage
    [ -z "$cut" ] || [[ "$cut" =~ ^[1-9][0-9]{0,8}$ ]] || usage
    case "$cap" in loop | takeover | close | reap | stale) ;; *) usage ;; esac
    if [ "$nt" = 1 ]; then
        # The transcript-less crash: a dead session's, named, with no
        # transcript to read, and so no window.
        [ -z "$t" ] && [ -z "$cut" ] || usage
        case "$cap" in reap | stale) ;; *) usage ;; esac
        [[ "$sess" =~ $RE_ID ]] || usage
        [[ "$lin" =~ $RE_CLAUDE_ID ]] || lin=""
        cc_compute /dev/null "$e" "$cap" "$sess" "" "$home" "$tmp" "" "" "$lin" 1 "$led" || { echo "cut-capture: compute: an input could not be read" >&2; exit 2; }
        return 0
    fi
    [ -n "$t" ] || usage
    if [ -z "$sess" ]; then
        sess=$(basename -- "$t")
        sess=${sess%.jsonl}
        # A file not named after a session id (a fixture's transcript.jsonl)
        # leaves the session to the boundary entry's own sessionId.
        [[ "$sess" =~ $RE_CLAUDE_ID ]] || sess=""
    fi
    [[ "$sess" =~ $RE_ID ]] || sess=""
    # A successor or lineage that isn't a Claude session id is left out, so
    # the successor's own first turn, or the event log's header, names it.
    [[ "$succ" =~ $RE_CLAUDE_ID ]] || succ=""
    [[ "$lin" =~ $RE_CLAUDE_ID ]] || lin=""
    if [ -n "$cut" ]; then
        # One cut, read from its window; the scratch files go again.
        [ -r "$t" ] && [ -r "$e" ] || { echo "cut-capture: compute: an input could not be read" >&2; exit 2; }
        d=$(mktemp -d "${TMPDIR:-/tmp}/cut-compute.XXXXXX") || exit 2
        cc_bounds "$t" "$e" >"$d/bounds"
        cc_cut "$t" "$e" "$cut" "$d/bounds" "$d" "$cap" "$sess" "$ws" "$home" "$tmp" "$after" "$succ" "$lin"
        rc=$?
        rm -rf "$d"
        [ "$rc" = 0 ] || { echo "cut-capture: compute: an input could not be read" >&2; exit 2; }
        return 0
    fi
    cc_compute "$t" "$e" "$cap" "$sess" "$ws" "$home" "$tmp" "$after" "$succ" "$lin" || { echo "cut-capture: compute: an input could not be read" >&2; exit 2; }
}

# cc_repos <dir>: the workspace lines of the nearest workspace-context.md at
# or above <dir>, sorted by clone path. niwa writes the file: a `## Repos`
# section whose `### <group>/` headings each list their clones as
# `` - `<group>/<repo>/` `` lines, relative to the file's directory.
cc_repos() {
    local d f line group="" inrepos=0 entry path vis
    local re_entry='^- `([^`]+)`[[:space:]]*$'
    d=$(cd -P -- "$1" 2>/dev/null && pwd -P) || return 0
    while [ ! -f "$d/workspace-context.md" ]; do
        [ "$d" = / ] && return 0
        d=${d%/*}
        [ -n "$d" ] || d=/
    done
    f="$d/workspace-context.md"
    [ -r "$f" ] || return 0
    [ "$d" != / ] || d=""
    while IFS= read -r line || [ -n "$line" ]; do
        line=${line%$'\r'}
        case "$line" in
            '### '*) group=${line#'### '}; continue ;;
            '## Repos' | '## Repos '*) inrepos=1; group=""; continue ;;
            '#'*) inrepos=0; group=""; continue ;;
        esac
        [ "$inrepos" = 1 ] && [ -n "$group" ] || continue
        [[ "$line" =~ $re_entry ]] || continue
        entry=${BASH_REMATCH[1]}
        [[ "$entry" =~ [[:cntrl:]] ]] && continue
        case "$entry" in *..*) continue ;; esac
        path=$(cc_resolve "$d/$entry") || continue
        vis=private
        # Only niwa's exact `### public/` heading makes a clone public. A
        # malformed one, `### public` included, could be anything, so it
        # counts as private like every other heading.
        case "$group" in
            public/)
                vis=public
                # A clone that declares itself private stays private, whatever
                # heading lists it. An unreadable CLAUDE.md declares nothing.
                if [ -r "$path/CLAUDE.md" ] \
                    && grep -q '^## Repo Visibility: Private[[:space:]]*$' "$path/CLAUDE.md" 2>/dev/null; then
                    vis=private
                fi
                ;;
        esac
        printf '%s\t%s\n' "$path" "$vis"
    done <"$f" | LC_ALL=C sort | while IFS=$'\t' read -r path vis; do
        printf '%s\t%s\n' "$vis" "$path"
    done
    return 0
}

cmd_repos() {
    local from=""
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --from) [ "$#" -ge 2 ] || usage; from=$2; shift ;;
            *) usage ;;
        esac
        shift
    done
    [ -n "$from" ] || usage
    cc_repos "$from"
    exit 0
}

# cc_driver <koto session> <file>: the run's recorded driver into <file>,
# empty when none is recorded. record/meta is read through the record's seam
# (state-read.sh --meta, which prints {} when the run holds none), so this
# script reads no record/ key itself. Fails when record/meta exists but can't
# be read, so an unreadable record sends nothing.
cc_driver() {
    bash "$HERE/state-read.sh" --session "$1" --meta </dev/null >"$2.meta" 2>/dev/null || return 1
    jq -r 'if type != "object" then error("meta")
        elif (.driver // "") == "" then ""
        elif (.driver | type) == "string" then .driver
        else error("driver") end' "$2.meta" >"$2" 2>/dev/null
}

# cc_transcript <id>: the path of the session's transcript, if there is one.
cc_transcript() {
    local base="$HOME/.claude/projects" f
    [ -d "$base" ] || return 1
    if [ -f "$base/$1.jsonl" ]; then printf '%s' "$base/$1.jsonl"; return 0; fi
    for f in "$base"/*/"$1.jsonl"; do
        [ -f "$f" ] && { printf '%s' "$f"; return 0; }
    done
    return 1
}

# cc_log <koto session>: the path of the run's koto state file, when it has
# one. Only cc_gate calls it, whose caller discards every stream.
cc_log() {
    local dir
    dir=$("$KOTO" session dir "$1" </dev/null) || return 1
    [ -n "$dir" ] && [ -f "$dir/koto-$1.state.jsonl" ] || return 1
    printf '%s' "$dir/koto-$1.state.jsonl"
}

# cc_gate <koto session> <scratch dir> <capture>. cmd_gate discards its
# output, so a step here that fails says nothing and sends nothing.
cc_gate() {
    local s=$1 d=$2 cap=$3 caller drv t events pred psess after lin
    caller=${CLAUDE_CODE_SESSION_ID:-}
    [[ "$caller" =~ $RE_CLAUDE_ID ]] || return 0
    [[ "$s" =~ $RE_KOTO_SESSION ]] || return 0
    command -v jq >/dev/null 2>&1 || return 0
    command -v "$KOTO" >/dev/null 2>&1 || return 0
    [ -n "${HOME:-}" ] || return 0

    cc_driver "$s" "$d/driver" || return 0
    drv=$(cat "$d/driver")
    # The run chain's lineage, as record/meta keeps it; none leaves each
    # record to its event log's header.
    lin=$(jq -r '.lineage // "" | strings' "$d/driver.meta") || lin=""
    [[ "$lin" =~ $RE_CLAUDE_ID ]] || lin=""
    cc_repos "$PWD" >"$d/workspace" 2>/dev/null || : >"$d/workspace"

    if [ "$cap" = takeover ]; then
        # The successor's own pass: only the driver the takeover recorded
        # sends the predecessor's last cuts, read from the predecessor's
        # transcript and log; nothing is written to the predecessor.
        [ "$drv" = "$caller" ] || return 0
        pred=$(bash "$HERE/coord-log.sh" predecessor --session "$s" </dev/null) || return 0
        [[ "$pred" =~ $RE_KOTO_SESSION ]] || return 0
        bash "$HERE/state-read.sh" --session "$pred" --meta </dev/null >"$d/pred.meta" || return 0
        psess=$(jq -r --arg c "$caller" 'if type == "object" and (.sessions | type) == "array"
            then [.sessions[] | strings | select(. != $c)] | last // "" else "" end' "$d/pred.meta") || return 0
        [[ "$psess" =~ $RE_CLAUDE_ID ]] || return 0
        t=$(cc_transcript "$psess") || return 0
        events=$(cc_log "$pred") || return 0
        # Either transcript missing sends nothing and writes no ledger, so a
        # later pass, once the caller's transcript exists, still sends the
        # handover with the rest.
        after=$(cc_transcript "$caller") || return 0
        cc_capture "$s" "$t" "$events" takeover "$psess" "$d/workspace" "$lin" "$after" "$caller" "$d/own"
        return 0
    fi
    [ -z "$drv" ] || [ "$drv" = "$caller" ] || return 0
    # The caller's own capture comes first, so a slow stale run can't use up
    # the deadline before it.
    if t=$(cc_transcript "$caller"); then
        events=$(cc_log "$s") || { events="$d/events.jsonl"; : >"$events"; }
        cc_capture "$s" "$t" "$events" "$cap" "$caller" "$d/workspace" "$lin" "" "" "$d/own"
    fi
    # The stale-run check gets what is left, in a subshell. When the caller
    # computed a cut and less than 2 seconds are left it doesn't start, and
    # its time isn't stamped, so the next pass runs it. When the caller
    # computed nothing it always starts, so its first compute is the pass's.
    if [ "$cap" = loop ] && { [ "$CC_COMPUTED" = 0 ] || [ "$(cc_left_ms)" -ge 2000 ]; }; then
        (cc_stale "$s" "$d/stale" "$caller") || :
    fi
    return 0
}

# cc_ledger <koto session> <file>: the run's ledger into <file>, empty when
# the run holds none. Fails when it's there but can't be read.
cc_ledger() {
    if ! "$KOTO" context get "$1" "$LEDGER_KEY" </dev/null >"$2" 2>/dev/null; then
        "$KOTO" context exists "$1" "$LEDGER_KEY" </dev/null >/dev/null 2>&1
        [ "$?" = 1 ] || return 1
        : >"$2"
    fi
}

# cc_send <koto session> <scratch dir>: each cut in <dir>/cuts whose id isn't
# on the run's ledger sent, and the ledger rewritten when one was. A crash
# whose session already has a crash line isn't sent.
cc_send() {
    local s=$1 d=$2 line id at kv cause csess
    local -a args
    [ -s "$d/cuts" ] || return 0

    cc_ledger "$s" "$d/ledger" || return 0
    cp "$d/ledger" "$d/ledger.new" || return 0
    # koto replaces a value in place and reads it back unchecked, so a write
    # cut short can leave a last line with no newline. End it before
    # appending, or the next id joins that line, is never found there, and
    # is sent again.
    if [ -s "$d/ledger.new" ] && [ -n "$(tail -c 1 "$d/ledger.new")" ]; then
        printf '\n' >>"$d/ledger.new" || return 0
    fi

    while IFS= read -r line; do
        id=$(printf '%s' "$line" | jq -r '."cut.id" // ""' 2>/dev/null) || continue
        [[ "$id" =~ $RE_ID ]] || continue
        awk -v id="$id" '$1 == id { found = 1 } END { exit !found }' "$d/ledger.new" && continue
        cause=$(printf '%s' "$line" | jq -r '."cut.cause" // ""' 2>/dev/null) || continue
        if [ "$cause" = crash ]; then
            csess=$(printf '%s' "$line" | jq -r '."cut.session" // ""' 2>/dev/null) || continue
            [[ "$csess" =~ $RE_ID ]] || continue
            awk -v p="$csess:" 'NF == 3 && $3 == "crash" && index($1, p) == 1 { found = 1 } END { exit !found }' \
                "$d/ledger.new" && continue
        fi
        at=$(printf '%s' "$line" | jq -r '."cut.at" // ""' 2>/dev/null) || at=""
        args=()
        while IFS= read -r kv; do
            [ -n "$kv" ] && args+=("$kv")
        done <<EOF
$(printf '%s' "$line" | jq -r 'to_entries[] | "\(.key)=\(.value)"' 2>/dev/null)
EOF
        bash "$EMIT" event --status --scope coordinator-cut --kind cut "${args[@]}" \
            </dev/null >/dev/null 2>&1 || continue
        if [ "$cause" = crash ]; then
            printf '%s %s crash\n' "$id" "${at:-0}" >>"$d/ledger.new"
        else
            printf '%s %s\n' "$id" "${at:-0}" >>"$d/ledger.new"
        fi
        # The ledger is written after each send, so a pass the cap ends
        # keeps every cut it sent; a cut's retry line goes with that write.
        "$KOTO" context add "$s" "$LEDGER_KEY" --from-file "$d/ledger.new" </dev/null >/dev/null 2>&1
        if [ -f "$d/retries" ] && awk -v id="$id" '$1 == id { f = 1 } END { exit !f }' "$d/retries"; then
            awk -v id="$id" '$1 != id' "$d/retries" >"$d/retries.new" && mv "$d/retries.new" "$d/retries" \
                && "$KOTO" context add "$s" "$RETRY_KEY" --from-file "$d/retries" </dev/null >/dev/null 2>&1
        fi
    done <"$d/cuts"
    return 0
}

# cc_now_ms: the time in milliseconds, from EPOCHREALTIME where bash has it
# (5.0 on), else from date to the second.
cc_now_ms() {
    local u
    if [ -n "${EPOCHREALTIME:-}" ]; then
        u=${EPOCHREALTIME//[!0-9]/}
        printf '%s' "$((10#$u / 1000))"
    else
        printf '%s' "$(($(date +%s) * 1000))"
    fi
}

# cc_left_ms: the milliseconds left of the pass's deadline.
cc_left_ms() {
    printf '%s' "$((CC_DEADLINE * 1000 - ($(cc_now_ms) - CC_T0)))"
}

# cc_bounded <seconds> <command...>: the command in a process group of its
# own, the whole group killed when it runs past <seconds>; the command's
# status, 137 when it was killed. As emit-event.sh's ee_bounded, and like it
# each group is listed in $EE_GROUPS when that is set: `+ <group>` once it
# starts, `- <group>` once it has ended, so cc_deadline can kill whatever is
# still running when the pass's hard cap kills it.
cc_bounded() {
    local secs="$1" pid w rc
    shift
    set -m
    "$@" &
    pid=$!
    [ -n "${EE_GROUPS:-}" ] && printf '+ %s\n' "$pid" >>"$EE_GROUPS"
    (exec >/dev/null 2>&1 </dev/null; sleep "$secs"; kill -KILL -- "-$pid") &
    w=$!
    [ -n "${EE_GROUPS:-}" ] && printf '+ %s\n' "$w" >>"$EE_GROUPS"
    set +m
    wait "$pid"
    rc=$?
    kill -KILL -- "-$w" 2>/dev/null
    wait "$w" 2>/dev/null
    [ -n "${EE_GROUPS:-}" ] && printf -- '- %s\n- %s\n' "$pid" "$w" >>"$EE_GROUPS"
    return "$rc"
}

# cc_retries <koto session> <file>: the run's retry record into <file>, one
# `<cut id> <tries>` line per cut whose compute overran; empty when none.
cc_retries() {
    if ! "$KOTO" context get "$1" "$RETRY_KEY" </dev/null >"$2" 2>/dev/null; then
        "$KOTO" context exists "$1" "$RETRY_KEY" </dev/null >/dev/null 2>&1
        [ "$?" = 1 ] || return 1
        : >"$2"
    fi
}

# cc_capture <koto session> <transcript> <events> <capture> <session>
# <workspace> <lineage> <after> <successor> <scratch dir>: the session's
# pending cuts, oldest first, each computed from its own window under the
# per-cut bound and sent at once, on the run's own ledger. A cut is pending
# when its id is on neither the ledger nor given up in the retry record; a
# crash is not pending once its session has a crash line. The pass's first
# compute always starts under the full bound; each later one starts only
# with time left, its bound cut short to what the deadline leaves after a
# second for the send. A compute that overruns the full bound adds a try to
# the run's retry record and ends the pass for this run; a later one killed
# under a shortened bound adds none and ends it too.
cc_capture() {
    local r=$1 t=$2 e=$3 cap=$4 sess=$5 ws=$6 lin=$7 after=$8 succ=$9 d=${10}
    local k n last id tries left secs rc
    mkdir -p "$d/w" || return 0
    cc_ledger "$r" "$d/ledger" || return 0
    cc_retries "$r" "$d/retries" || return 0
    cc_bounds "$t" "$e" >"$d/bounds"
    k=$(wc -l <"$d/bounds" | tr -d ' ')
    last=$((k + 1))
    [ "$cap" = loop ] && last=$k
    n=0
    while [ "$n" -lt "$last" ]; do
        n=$((n + 1))
        id=$sess:$n
        awk -v id="$id" '$1 == id { f = 1 } END { exit !f }' "$d/ledger" && continue
        tries=$(awk -v id="$id" 'NF == 2 && $1 == id && $2 ~ /^[1-3]$/ { n = $2 } END { print n + 0 }' "$d/retries")
        [ "$tries" -ge "$CC_GIVE_UP" ] && continue
        if [ "$n" -gt "$k" ] && { [ "$cap" = reap ] || [ "$cap" = stale ]; }; then
            awk -v p="$sess:" 'NF == 3 && $3 == "crash" && index($1, p) == 1 { f = 1 } END { exit !f }' \
                "$d/ledger" && continue
        fi
        # The pass's first compute always starts, under the full bound, so
        # every pass sends a cut or counts a try toward its give-up however
        # slow the host. A later one gets the bound cut short to what the
        # deadline leaves after a second kept for the send, and with less
        # than 2 seconds of the deadline left it doesn't start.
        secs=$CC_BOUND
        if [ "$CC_COMPUTED" != 0 ]; then
            left=$(cc_left_ms)
            secs=$(((left - 1000) / 1000))
            [ "$secs" -ge 1 ] || return 0
            [ "$secs" -le "$CC_BOUND" ] || secs=$CC_BOUND
        fi
        CC_COMPUTED=1
        [ -z "${CC_MARK:-}" ] || : >"$CC_MARK"
        cc_bounded "$secs" cc_cut "$t" "$e" "$n" "$d/bounds" "$d/w" "$cap" "$sess" "$ws" "$HOME" \
            "${TMPDIR:-/tmp}" "$after" "$succ" "$lin" >"$d/cuts" 2>/dev/null
        rc=$?
        if [ "$rc" -ge 128 ] && [ "$secs" -lt "$CC_BOUND" ]; then
            # Killed under a bound the deadline cut short: not a try. The
            # kill shows only that this pass ran short of time, not that the
            # cut is slow, and counting it would give up healthy cuts on a
            # busy host. The cut stays pending for the next pass, and this
            # one is done.
            return 0
        fi
        if [ "$rc" -ge 128 ]; then
            # An overrun of the full bound: one more try on the run this cut
            # is sent for.
            { awk -v id="$id" '$1 != id' "$d/retries"; printf '%s %s\n' "$id" "$((tries + 1))"; } \
                >"$d/retries.new" && mv "$d/retries.new" "$d/retries" \
                && "$KOTO" context add "$r" "$RETRY_KEY" --from-file "$d/retries" </dev/null >/dev/null 2>&1
            # Later cuts wait until this one is sent or given up, so a
            # session's cuts go out in order.
            return 0
        fi
        [ "$rc" = 0 ] || continue
        cc_send "$r" "$d"
        # cc_send keeps its own copy; reread so the next cut sees this send.
        cp "$d/ledger.new" "$d/ledger" 2>/dev/null || :
    done
    return 0
}

# cc_under <path> <dir>: 0 when <path> is <dir> or under it, at a component
# boundary, so /x/inst2 isn't under /x/inst.
cc_under() {
    [ -n "$1" ] && [ -n "$2" ] || return 1
    if [ "$2" = / ]; then
        case "$1" in /*) return 0 ;; esac
        return 1
    fi
    [ "$1" = "$2" ] && return 0
    case "$1" in "$2"/*) return 0 ;; esac
    return 1
}

# cc_exec_dir <log>: the execution_dir koto recorded in the log's header.
cc_exec_dir() {
    head -n 1 "$1" | jq -r 'if type == "object" then (.execution_dir // "" | strings) else "" end' 2>/dev/null
}

# cc_root: the directory holding the nearest workspace-context.md at or above
# $PWD, as $PWD spells it. None fails.
cc_root() {
    local d=${PWD:-}
    case "$d" in /*) ;; *) return 1 ;; esac
    while [ ! -f "$d/workspace-context.md" ]; do
        [ "$d" = / ] && return 1
        d=${d%/*}
        [ -n "$d" ] || d=/
    done
    printf '%s' "$d"
}

# cc_newest <file> <turns|events>: the Unix seconds of the newest timestamp
# among a transcript's user and assistant entries, or among a log's events;
# empty when there is none.
cc_newest() {
    jq -R -n -r --arg k "$2" '[inputs | fromjson? | select(type == "object")
        | select($k == "events" or .type == "user" or .type == "assistant")
        | .timestamp | strings | sub("\\.[0-9]+Z$"; "Z") | (try fromdateiso8601 catch empty)
        | floor] | max // empty' "$1" 2>/dev/null
}

# cc_dead_send <koto session> <capture> <driver> <scratch dir>: a dead
# session's last cuts, its crash among them, sent and recorded on that run's
# own ledger. The run's lineage is its record/meta's; its workspace is the one
# above its execution_dir, when that is still there (none leaves every path
# private). With the driver's transcript gone, the transcript-less crash is
# computed from the run's log and ledger.
cc_dead_send() {
    local r=$1 cap=$2 drv=$3 d=$4 log ex lin t
    mkdir -p "$d" || return 0
    log=$(cc_log "$r") || return 0
    cc_driver "$r" "$d/driver" || return 0
    lin=$(jq -r '.lineage // "" | strings' "$d/driver.meta" 2>/dev/null) || lin=""
    [[ "$lin" =~ $RE_CLAUDE_ID ]] || lin=""
    ex=$(cc_exec_dir "$log") || ex=""
    : >"$d/workspace"
    case "$ex" in /*) [ -d "$ex" ] && { cc_repos "$ex" >"$d/workspace" 2>/dev/null || : >"$d/workspace"; } ;; esac
    if t=$(cc_transcript "$drv"); then
        cc_capture "$r" "$t" "$log" "$cap" "$drv" "$d/workspace" "$lin" "" "" "$d/cap"
        return 0
    else
        cc_ledger "$r" "$d/ledger.in" || return 0
        cc_compute /dev/null "$log" "$cap" "$drv" "" "$HOME" "${TMPDIR:-/tmp}" \
            "" "" "$lin" 1 "$d/ledger.in" >"$d/cuts" || return 0
    fi
    cc_send "$r" "$d"
}

# cc_stale <koto session> <scratch dir> <caller>: the stale-run check, from
# the caller's run. Its time is written before any other run is read, so a
# check that fails partway waits out its interval like one that finished.
cc_stale() {
    local s=$1 d=$2 caller=$3 root proot now last r log ex drv t newest n=0
    root=$(cc_root) || return 0
    proot=$(cd -P -- "$root" 2>/dev/null && pwd -P) || proot=$root
    now=$(date +%s) || return 0
    [[ "$now" =~ ^[1-9][0-9]{0,17}$ ]] || return 0
    mkdir -p "$d" || return 0
    last=$("$KOTO" context get "$s" "$STALE_KEY" </dev/null 2>/dev/null) || last=""
    if [[ "$last" =~ ^(0|[1-9][0-9]{0,17})$ ]] && [ $((now - last)) -lt "$STALE_EVERY" ]; then
        return 0
    fi
    printf '%s\n' "$now" >"$d/stamp" || return 0
    "$KOTO" context add "$s" "$STALE_KEY" --from-file "$d/stamp" </dev/null >/dev/null 2>&1 || return 0
    bash "$HERE/coord-log.sh" live-runs </dev/null >"$d/runs" 2>/dev/null || return 0
    # Each run's capture is a subshell, so whether it computed comes back
    # through CC_MARK. Once the pass has computed, a run is started only with
    # 2 seconds of the deadline left, as cc_capture starts a later compute;
    # only the pass's first compute ignores the deadline.
    CC_MARK="$d/computed"
    while IFS= read -r r <&3; do
        [ ! -e "$CC_MARK" ] || CC_COMPUTED=1
        [ "$CC_COMPUTED" = 0 ] || [ "$(cc_left_ms)" -ge 2000 ] || break
        n=$((n + 1))
        [[ "$r" =~ $RE_KOTO_SESSION ]] && [ "$r" != "$s" ] || continue
        log=$(cc_log "$r") || continue
        ex=$(cc_exec_dir "$log") || continue
        cc_under "$ex" "$root" || cc_under "$ex" "$proot" || continue
        cc_driver "$r" "$d/driver.$n" || continue
        drv=$(cat "$d/driver.$n")
        [[ "$drv" =~ $RE_CLAUDE_ID ]] && [ "$drv" != "$caller" ] || continue
        if t=$(cc_transcript "$drv"); then
            # A transcript with no stamped turn has none in the window either.
            newest=$(cc_newest "$t" turns)
            [ -z "$newest" ] || [ $((now - newest)) -gt "$STALE_AFTER" ] || continue
        else
            newest=$(cc_newest "$log" events)
            [ -n "$newest" ] && [ $((now - newest)) -gt "$STALE_AFTER" ] || continue
        fi
        (cc_dead_send "$r" stale "$drv" "$d/run.$n") || :
    done 3<"$d/runs"
    return 0
}

# cc_reap_runs <instance path> <file>: the live runs the reap looks at, into
# <file>; fails when there are none. A run the reap handles has its
# execution_dir at or under the instance path, so koto's own list of the
# sessions there (live-runs --execution-dir) holds every one of them, and a
# reap with no run there makes that one koto call and no other. koto resolves
# the path it is given but compares it with each execution_dir as recorded,
# so the narrowed list is asked for only when the path is already its own
# resolved form, or doesn't exist; a path spelled through a symbolic link, and
# a koto that refuses the list, get every live run on the host, as before.
cc_reap_runs() {
    local p rc
    if [ -e "$1" ] || [ -L "$1" ]; then
        p=$(cd -P -- "$1" 2>/dev/null && pwd -P) || p=""
    else
        p=$1
    fi
    if [ "$p" = "$1" ]; then
        bash "$HERE/coord-log.sh" live-runs --execution-dir "$1" </dev/null >"$2" 2>/dev/null
        rc=$?
        [ "$rc" = 4 ] || return "$rc"
    fi
    bash "$HERE/coord-log.sh" live-runs </dev/null >"$2" 2>/dev/null
}

# cc_reap <scratch dir>: niwa's on-reap step, from its environment.
cc_reap() {
    local d=$1 sid=${NIWA_SESSION_ID:-} ip=${NIWA_INSTANCE_PATH:-} r log ex n=0 hit="" hits=0
    [[ "$sid" =~ $RE_CLAUDE_ID ]] || return 0
    case "$ip" in /?*) ;; *) return 0 ;; esac
    case "$ip" in */ | *//* | *..* | *[[:cntrl:]]*) return 0 ;; esac
    command -v jq >/dev/null 2>&1 || return 0
    command -v "$KOTO" >/dev/null 2>&1 || return 0
    [ -n "${HOME:-}" ] || return 0
    cc_reap_runs "$ip" "$d/runs" || return 0
    while IFS= read -r r <&3; do
        n=$((n + 1))
        [[ "$r" =~ $RE_KOTO_SESSION ]] || continue
        cc_driver "$r" "$d/driver.$n" || continue
        [ "$(cat "$d/driver.$n")" = "$sid" ] || continue
        log=$(cc_log "$r") || continue
        ex=$(cc_exec_dir "$log") || continue
        cc_under "$ex" "$ip" || continue
        hit=$r
        hits=$((hits + 1))
    done 3<"$d/runs"
    [ "$hits" = 1 ] || return 0
    cc_dead_send "$hit" reap "$sid" "$d/run"
}

# cc_deadline <groups file> <command...>: the command in a subshell in a
# process group of its own, every stream discarded, the whole group killed
# at the hard cap. The deadline itself only stops later computes starting
# (cc_left_ms in cc_capture); the cap is there so a hung step can't outlast
# koto's gate limit. A compute (cc_bounded) or a send (emit-event.sh's
# ee_bounded) runs in a group of its own that this kill doesn't reach, so
# each lists its groups in <groups file> (as $EE_GROUPS), and every group
# listed as started and not as ended is killed here before the pass returns.
# Nothing the pass started outlives it. A compute killed this way counts no
# try: the shell that would record one was killed first.
cc_deadline() {
    local groups="$1" pid w g
    shift
    : >"$groups" || return 0
    export EE_GROUPS="$groups"
    CC_T0=$(cc_now_ms)
    set -m
    ("$@") </dev/null >/dev/null 2>&1 &
    pid=$!
    (exec >/dev/null 2>&1 </dev/null; sleep "$CC_CAP"; kill -KILL -- "-$pid") &
    w=$!
    set +m
    wait "$pid"
    kill -KILL -- "-$w" 2>/dev/null
    wait "$w" 2>/dev/null
    for g in $(awk '$1 == "+" { s[$2] = 1 } $1 == "-" { delete s[$2] } END { for (g in s) print g }' "$groups"); do
        kill -KILL -- "-$g" 2>/dev/null
    done
    unset EE_GROUPS
    return 0
}

cmd_reap() {
    local d
    d=$(mktemp -d "${TMPDIR:-/tmp}/cut-capture.XXXXXX" 2>/dev/null) || exit 0
    # As the gate: a subshell under the hard cap, here the reap's own, every
    # stream discarded, exit 0 whatever it did.
    CC_CAP=$CC_REAP_CAP
    { cc_deadline "$d/groups" cc_reap "$d"; } 2>/dev/null
    rm -rf "$d"
    exit 0
}

cmd_gate() {
    local s="" cap=loop
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --session) [ "$#" -ge 2 ] || exit 0; s=$2; shift ;;
            --capture) [ "$#" -ge 2 ] || exit 0; cap=$2; shift ;;
            *) exit 0 ;;
        esac
        shift
    done
    case "$cap" in loop | takeover | close) ;; *) exit 0 ;; esac
    local d
    d=$(mktemp -d "${TMPDIR:-/tmp}/cut-capture.XXXXXX" 2>/dev/null) || exit 0
    # A subshell, so that nothing in the capture can end the gate with another
    # code: under set -u an unbound variable ends the whole shell, 127 in
    # bash 5, and roadmap_close_step routes only on the codes koto's runner
    # can return. The outer redirect sends bash's own report of a subshell
    # killed by a signal ("Killed") nowhere, so the gate still prints
    # nothing. The hard cap ends the pass well inside koto's 30-second gate
    # limit, so a long transcript can't get the gate killed with nothing sent.
    { cc_deadline "$d/groups" cc_gate "$s" "$d" "$cap"; } 2>/dev/null
    rm -rf "$d"
    exit 0
}

case "${1:-}" in
    compute) shift; cmd_compute "$@" ;;
    repos) shift; cmd_repos "$@" ;;
    gate) shift; cmd_gate "$@" ;;
    reap) cmd_reap ;;
    *) usage ;;
esac
