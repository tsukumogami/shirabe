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
#                  [--workspace <file>] [--home <dir>] [--tmpdir <dir>]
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
# --no-transcript is the crash of a session whose transcript is gone: one
# record from the events file and --ledger (the run's telemetry/cuts-sent
# text) alone, cut-breakdown.jq's transcript-less crash. It needs --session
# and a --capture of reap or stale, and refuses --transcript (exit 64).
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
#   3. compute runs with --capture loop over it and the run's koto state
#      file, with `repos --from "$PWD"` as its workspace. Each cut whose id isn't on the run's `telemetry/cuts-sent`
#      ledger is sent with emit-event.sh --status; a cut the sender didn't
#      run for (the off switch, no sender, the date gate) stays pending.
#   4. When at least one was sent, the ledger is rewritten whole, one line
#      per sent cut: `<cut id> <cut.at>`, with `koto context add
#      --from-file`. A crash's line is `<cut id> <cut.at> crash`, and a crash
#      whose session already has such a line isn't sent, whatever its id, so
#      a session gets one crash. A line is matched on its first field alone,
#      so a crash line reads as sent like any other.
#
# The loop capture also runs the stale-run check, after step 1 passes and
# whether or not the caller has anything to send. It runs at most once every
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
# component boundary: /x/inst2 isn't under /x/inst.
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

RE_CLAUDE_ID='^[0-9a-f][0-9a-f-]{7,63}$'
RE_KOTO_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$'
RE_ID='^[A-Za-z0-9._:-]{1,128}$'

usage() {
    echo "usage: cut-capture.sh compute --transcript <file> --events <file> --capture <loop|takeover|close|reap|stale> [--session <id>] [--after <file>] [--successor <id>] [--lineage <id>] [--workspace <file>] [--home <dir>] [--tmpdir <dir>]" >&2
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
    local p=$1 n=${2:-0} cur=/ live=1 i=0 cnt part next tgt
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
                    cc_resolve "$tgt" $((n + 1))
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
    printf '%s' "$cur"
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
    jq -r -n --rawfile t "$1" --argjson ft "$FILE_TOOLS" '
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
        [ -z "$abs" ] || r=$(cc_resolve "$abs") || r=""
        printf '%s\t%s\t%s\n' "$cwd" "$path" "$r"
    done
}

# cc_compute <transcript> <events> <capture> <session> <workspace> <home>
# <tmpdir> [<after> <successor> <lineage> <no transcript: 1> <ledger>]: the
# NDJSON records.
cc_compute() {
    local t=$1 e=$2 cap=$3 sess=$4 ws=$5 home tmp after=${8:-} succ=${9:-} lin=${10:-} nt=${11:-} led=${12:-}
    [ -r "$t" ] || return 2
    [ -r "$e" ] || return 2
    [ -z "$ws" ] || [ -r "$ws" ] || return 2
    [ -z "$after" ] || [ -r "$after" ] || return 2
    [ -z "$led" ] || [ -r "$led" ] || return 2
    home=$(cc_dir "$6")
    tmp=$(cc_dir "$7")
    jq -n -c --rawfile t "$t" --rawfile e "$e" --rawfile r "$CLASSES_TSV" --arg cap "$cap" --arg s "$sess" \
        --rawfile w <(cc_clones "$ws") --rawfile p <(cc_pairs "$t" "$home") \
        --rawfile a "${after:-/dev/null}" --arg succ "$succ" --arg lin "$lin" \
        --arg nt "$nt" --rawfile l "${led:-/dev/null}" \
        --arg home "$home" --arg tmp "$tmp" '{
        transcript: [$t | split("\n")[] | select(length > 0) | (fromjson? // empty)],
        events: [$e | split("\n")[] | select(length > 0) | (fromjson? // empty)],
        after: [$a | split("\n")[] | select(length > 0) | (fromjson? // empty)],
        capture: $cap, session: $s, rules: $r, successor: $succ, lineage: $lin,
        no_transcript: ($nt == "1"), ledger: $l,
        workspace: $w, resolved: $p, home: $home, tmpdir: $tmp}' \
        | jq -c -S -f "$PROG_JQ"
}

cmd_compute() {
    local t="" e="" cap="" sess="" ws="" home=${HOME:-} tmp=${TMPDIR:-/tmp} after="" succ="" lin="" nt="" led=""
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --transcript) [ "$#" -ge 2 ] || usage; t=$2; shift ;;
            --no-transcript) nt=1 ;;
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
    case "$cap" in loop | takeover | close | reap | stale) ;; *) usage ;; esac
    if [ "$nt" = 1 ]; then
        # The transcript-less crash: a dead session's, named, with no
        # transcript to read.
        [ -z "$t" ] || usage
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
        cc_compute "$t" "$events" takeover "$psess" "$d/workspace" "$HOME" "${TMPDIR:-/tmp}" \
            "$after" "$caller" "$lin" >"$d/cuts" || return 0
    else
        [ -z "$drv" ] || [ "$drv" = "$caller" ] || return 0
        # The stale-run check, in a subshell: nothing it does can stop the
        # caller's own capture.
        if [ "$cap" = loop ]; then
            (cc_stale "$s" "$d/stale" "$caller") || :
        fi
        t=$(cc_transcript "$caller") || return 0
        events=$(cc_log "$s") || { events="$d/events.jsonl"; : >"$events"; }
        cc_compute "$t" "$events" "$cap" "$caller" "$d/workspace" "$HOME" "${TMPDIR:-/tmp}" \
            "" "" "$lin" >"$d/cuts" || return 0
    fi
    cc_send "$s" "$d"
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
    local s=$1 d=$2 line id at sent=0 kv cause csess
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
        sent=1
    done <"$d/cuts"

    [ "$sent" = 1 ] || return 0
    "$KOTO" context add "$s" "$LEDGER_KEY" --from-file "$d/ledger.new" </dev/null >/dev/null 2>&1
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
        cc_compute "$t" "$log" "$cap" "$drv" "$d/workspace" "$HOME" "${TMPDIR:-/tmp}" \
            "" "" "$lin" >"$d/cuts" || return 0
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
    while IFS= read -r r <&3; do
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

# cc_reap <scratch dir>: niwa's on-reap step, from its environment.
cc_reap() {
    local d=$1 sid=${NIWA_SESSION_ID:-} ip=${NIWA_INSTANCE_PATH:-} r log ex n=0 hit="" hits=0
    [[ "$sid" =~ $RE_CLAUDE_ID ]] || return 0
    case "$ip" in /?*) ;; *) return 0 ;; esac
    case "$ip" in */ | *//* | *..* | *[[:cntrl:]]*) return 0 ;; esac
    command -v jq >/dev/null 2>&1 || return 0
    command -v "$KOTO" >/dev/null 2>&1 || return 0
    [ -n "${HOME:-}" ] || return 0
    bash "$HERE/coord-log.sh" live-runs </dev/null >"$d/runs" 2>/dev/null || return 0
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

cmd_reap() {
    local d
    d=$(mktemp -d "${TMPDIR:-/tmp}/cut-capture.XXXXXX" 2>/dev/null) || exit 0
    # As the gate: a subshell, every stream discarded, exit 0 whatever it did.
    { (cc_reap "$d") </dev/null >/dev/null 2>&1; } 2>/dev/null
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
    # killed by a signal ("Terminated") nowhere, so the gate still prints
    # nothing.
    { (cc_gate "$s" "$d" "$cap") </dev/null >/dev/null 2>&1; } 2>/dev/null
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
