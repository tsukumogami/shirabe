#!/usr/bin/env bash
# start-suite.sh -- for /work-on and the workers it runs in: the one way a
# session starts a local test suite. The check, the lock, the time limit and
# the result are one step with the start, so no suite starts after a check
# that said no.
# Part of the work-on skill
#
# Usage:
#   start-suite.sh run [--run <koto session>] [--timeout <secs>] -- <command> [<arg>...]
#   start-suite.sh check <koto session> [<session log>]
#
#   run    starts <command> only when this machine's 1-minute load is below the
#          limit and no other suite of this session runs. The limit is
#          SHIRABE_SUITE_LOAD_LIMIT, or the number of cores when that is unset
#          (suite-start-lib.sh reads both). A load that can't be read counts
#          as too high. The command runs in the current directory and is
#          stopped, with every process it started, at --timeout seconds
#          (default 600, at most 3600). For several commands, call this once
#          for each: every start is checked right before it.
#          Each call writes a result, also when it starts nothing. The last
#          line printed says what happened:
#            suite=ended exit=<n> ...
#            suite=stopped reason=<timeout|signal> ...
#            suite=not-started reason=<load|load-unreadable|limit-unreadable|
#                                      another-suite|no-lock|no-result> ...
#          --run names the koto run the result is for, whose implementation
#          state reads it through check.
#   check  run by koto, as the local_suites_passed gate of /work-on's
#          implementation state. Takes the latest result of each command recorded for the run
#          and compares it with HEAD. A result passes only when its command
#          ended with 0 on exactly the content HEAD holds. With <session log>,
#          results older than the session are left out. A start that was
#          refused says nothing about a command that has another result, and a
#          failed command that can't be run again, because its program or
#          script is gone, is left out.
#
# A result is ${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/suites/results/
# <run or session>/<number>/result.json, with the command's output beside it
# in `log`. It holds the command, the directory, the load and the limit at the
# start, the head, the tree id of what the work tree held at the start
# (uncommitted and new files included, ignored ones not), the outcome
# (`started` until the command is over), the exit code and the seconds. A
# script that was killed leaves `started` behind, which never counts as passed.
#
# Exit codes of run:
#   the command's own when it ended
#   64   usage, or no such command; nothing was started or recorded
#   75   not started
#   124  stopped at the time limit
#   129, 130, 143  stopped because this script got HUP, INT or TERM
# A command may exit with one of these itself, so read the last line.
# Exit codes of check:
#   0    every recorded suite passed at HEAD, and there is at least one
#   1    a suite failed, or is still running
#   2    could not decide
#   3    no suite was started or asked for
#   4    a suite was stopped, not started, or ran on other content than HEAD's,
#        and none failed
#
# Bash 3.2; needs git and jq.
set -uo pipefail

PROG=start-suite
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=suite-start-lib.sh
. "$HERE/suite-start-lib.sh" || { echo "$PROG: could not load suite-start-lib.sh" >&2; exit 2; }

TIMEOUT_DEFAULT=600
TIMEOUT_MAX=3600
RESULT="" TMP=""

usage() {
    [ $# -eq 0 ] || echo "$PROG: $1" >&2
    cat >&2 <<'EOF'
usage: start-suite.sh run [--run <koto session>] [--timeout <secs>] -- <command> [<arg>...]
       start-suite.sh check <koto session> [<session log>]
EOF
    exit 64
}

valid_name() {
    case "$1" in ""|.*|-*|*[!A-Za-z0-9._-]*) return 1 ;; esac
}

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

cleanup() {
    suite_start_drop
    [ -z "$TMP" ] || rm -rf "$TMP"
}

# content_tree: the tree id of what the work tree holds now. A scratch index
# and a scratch object directory take the writes, so the repository's own
# index and objects are left as they are.
content_tree() {
    local index objects
    index=$(git rev-parse --git-path index 2>/dev/null) || return 1
    objects=$(cd "$(git rev-parse --git-path objects)" 2>/dev/null && pwd) || return 1
    mkdir -p "$TMP/objects" || return 1
    if [ -f "$index" ]; then cp "$index" "$TMP/index" || return 1; fi
    (
        cd "$(git rev-parse --show-toplevel)" || exit 1
        export GIT_INDEX_FILE="$TMP/index" GIT_OBJECT_DIRECTORY="$TMP/objects"
        export GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects"
        git add -A . >/dev/null 2>&1 && git write-tree 2>/dev/null
    )
}

# new_result <dir>: makes the next numbered directory under <dir>, in RESULT.
new_result() {
    local n=0 last d
    for d in "$1"/[0-9]*; do
        [ -d "$d" ] || continue
        last=${d##*/}
        n=$((10#$last))
    done
    while [ "$n" -lt 999999 ]; do
        n=$((n + 1))
        d="$1/$(printf '%06d' "$n")"
        if (umask 077 && mkdir "$d") 2>/dev/null; then RESULT=$d; return 0; fi
        [ -d "$d" ] || return 1
    done
    return 1
}

# put_result <jq filter> [<jq args>...]: applies the filter to the result file.
put_result() {
    local filter="$1"
    shift
    jq "$@" "$filter" "$RESULT/result.json" > "$RESULT/next.json" && mv "$RESULT/next.json" "$RESULT/result.json"
}

# finish <outcome> <reason> <exit>: writes the end of the result and prints
# the last line.
finish() {
    local line="suite=$1"
    # shellcheck disable=SC2016 # jq's variables
    put_result '.load = $l | .limit = $m | .outcome = $o | .reason = $r | .exit = $e | .secs = $s | .ended_at = $t' \
        --arg l "$SS_LOAD" --arg m "$SS_LIMIT" \
        --arg o "$1" --arg r "$2" --argjson e "$3" --argjson s "$SS_SECS" --arg t "$(now)" \
        || echo "$PROG: could not write the result to $RESULT" >&2
    [ -z "$2" ] || line="$line reason=$2"
    [ "$3" = null ] || line="$line exit=$3"
    printf '%s load=%s limit=%s result=%s\n' "$line" "${SS_LOAD:-unreadable}" "${SS_LIMIT:-unreadable}" "$RESULT/result.json"
}

# on_signal <exit code>: the script was told to end.
on_signal() {
    trap '' HUP INT TERM
    suite_start_stop
    echo "$PROG: told to end, so the command was stopped with every process it started" >&2
    finish stopped signal null
    exit "$1"
}

# no_result: there is nowhere to write a result, so nothing starts.
no_result() {
    echo "$PROG: nothing was started: no result can be written (it needs jq and a state directory of its own)" >&2
    echo "suite=not-started reason=no-result"
    exit 75
}

cmd_run() {
    local run="" timeout=$TIMEOUT_DEFAULT state key tree="" head=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --run)
                [ $# -ge 2 ] && valid_name "$2" || usage "--run takes a koto session"
                run=$2
                shift 2 ;;
            --timeout)
                [ $# -ge 2 ] || usage "--timeout takes seconds"
                timeout=$2
                shift 2 ;;
            --) shift; break ;;
            *) usage "unknown argument [$1]; the command goes after --" ;;
        esac
    done
    case "$timeout" in ""|*[!0-9]*|??????*) usage "--timeout is not a number of seconds" ;; esac
    timeout=$((10#$timeout))
    [ "$timeout" -ge 1 ] && [ "$timeout" -le "$TIMEOUT_MAX" ] || usage "--timeout must be 1 to $TIMEOUT_MAX seconds"
    [ $# -ge 1 ] || usage "no command after --"
    [ -n "$(type -P -- "$1")" ] || usage "no such command [$1]; name a program, or bash and a script"

    trap cleanup EXIT
    TMP=$(mktemp -d "${TMPDIR:-/tmp}/start-suite.XXXXXX") || no_result
    key=$(suite_start_key)
    command -v jq >/dev/null || no_result
    state=$(suite_start_dir) || no_result
    lci_dir_private "$state" results "${run:-$key}" || no_result
    new_result "$state/results/${run:-$key}" || no_result
    head=$(git rev-parse -q --verify HEAD 2>/dev/null) || head=""
    tree=$(content_tree) || tree=""
    lci_owner_write "$RESULT/owner"
    # shellcheck disable=SC2016 # jq's variables
    jq -n --arg run "$run" --arg cwd "$PWD" --arg head "$head" --arg tree "$tree" --arg at "$(now)" \
        --argjson timeout "$timeout" \
        '{schema: "shirabe-suite/v1", run: $run, command: $ARGS.positional, cwd: $cwd, head: $head, tree: $tree,
          started_at: $at, timeout_secs: $timeout, load: "", limit: "", outcome: "started",
          reason: "", exit: null, secs: 0, ended_at: null}' --args -- "$@" > "$RESULT/result.json" || no_result

    trap 'on_signal 129' HUP
    trap 'on_signal 130' INT
    trap 'on_signal 143' TERM
    if ! suite_start_take "$state" "$key" "$*"; then
        echo "$PROG: nothing was started: $SS_SAY. Go on with other work and try again later" >&2
        finish not-started "$SS_WHY" null
        exit 75
    fi
    suite_start_run "$timeout" "$RESULT/log" "$@"
    trap '' HUP INT TERM
    if [ "$SS_TIMED_OUT" = true ]; then
        echo "$PROG: the command was still running after ${timeout}s and was stopped with every process it started. That is neither a failure of the suite nor a pass" >&2
        finish stopped timeout null
        exit 124
    fi
    if [ "$SS_EXIT" -ne 0 ]; then
        echo "$PROG: the output's last lines ($RESULT/log):"
        tail -n 20 "$RESULT/log"
    fi
    finish ended "" "$SS_EXIT"
    exit "$SS_EXIT"
}

# gone <result dir>: the command can't be run again, because its program, or
# the script it gives to a shell, isn't there any more.
gone() {
    local program script cwd
    program=$(jq -r '.command[0]' "$1/result.json")
    script=$(jq -r '.command[1] // ""' "$1/result.json")
    cwd=$(jq -r '.cwd' "$1/result.json")
    (
        cd "$cwd" 2>/dev/null || exit 1
        [ -n "$(type -P -- "$program")" ] || exit 0
        case "${program##*/}:$script" in
            bash:|sh:|bash:-*|sh:-*) exit 1 ;;
            bash:*|sh:*) [ ! -e "$script" ] ;;
            *) exit 1 ;;
        esac
    )
}

# say <message>: the finding koto shows with the gate.
say() {
    # shellcheck disable=SC2016 # jq's variable
    jq -cnr --arg m "$1" '"::koto-finding::" + ({rule_id: "local-suites/not-passed", level: "error", message: $m} | tojson)' || exit 2
}

undecided() {
    echo "$PROG: $1" >&2
    exit 2
}

cmd_check() {
    local since="" state dir head n out outcome code tree cmd ways failed="" open="" passed=0 seen=0
    [ $# -ge 1 ] && [ $# -le 2 ] && valid_name "$1" || undecided "check takes a koto session and its log"
    command -v jq >/dev/null || undecided "jq is required"
    head=$(git rev-parse -q --verify 'HEAD^{tree}' 2>/dev/null) || undecided "no HEAD to compare with"
    if [ $# -eq 2 ]; then
        since=$(head -n 1 "$2" 2>/dev/null | jq -r '.created_at // "" | .[0:19]') && [ -n "$since" ] \
            || undecided "can't read when the session began"
    fi
    state=$(suite_start_dir) || undecided "no state directory"
    dir="$state/results/$1"
    TMP=$(mktemp -d "${TMPDIR:-/tmp}/start-suite.XXXXXX") || undecided "could not create a temporary directory"
    trap cleanup EXIT
    ways="Start one with $HERE/start-suite.sh run --run $1 -- <command>. Or submit implementation_status: complete with local_suites: left_to_verification (a suite was stopped, not started or not run here, and verification or hosted CI has to pass)"
    : > "$TMP/all"
    for n in "$dir"/[0-9]*; do
        [ -d "$n" ] || continue
        # A result that can't be read could be a failed one.
        # shellcheck disable=SC2016 # jq's variable
        jq -ce --arg d "$n" 'if .outcome then . + {dir: $d} else null end' "$n/result.json" >> "$TMP/all" 2>/dev/null \
            || undecided "the result in $n can't be read"
    done
    # shellcheck disable=SC2016 # jq's variable
    out=$(jq -r -s --arg since "$since" '
        map(select($since == "" or .started_at[0:19] >= $since))
        | group_by(.command)[]
        | (map(select(.outcome != "not-started")) | last) // last
        | [.outcome, (.exit // "-" | tostring), (if .tree == "" then "-" else .tree end), .dir,
           (.command | join(" ") | gsub("[[:cntrl:]]"; " ") | .[0:120])] | join("\t")' "$TMP/all") \
        || undecided "the results in $dir can't be read"
    while IFS=$'\t' read -r outcome code tree n cmd; do
        [ -n "$outcome" ] || continue
        case "$outcome" in
            ended)
                if [ "$code" != 0 ]; then
                    gone "$n" && continue
                    failed="${failed}[$cmd] failed with exit $code. "
                elif [ "$tree" = "$head" ]; then
                    passed=$((passed + 1))
                else
                    open="${open}[$cmd] passed, but not on the content HEAD holds. "
                fi ;;
            stopped) open="${open}[$cmd] was stopped. " ;;
            not-started) open="${open}[$cmd] was not started. " ;;
            started)
                if lci_owner_live "$n/owner"; then
                    failed="${failed}[$cmd] is still running. "
                else
                    open="${open}[$cmd] was cut off. "
                fi ;;
            *) undecided "the result in $n has an unknown outcome" ;;
        esac
        seen=$((seen + 1))
    done <<EOF
$out
EOF
    if [ -n "$failed" ]; then
        say "${failed}Fix or run again a suite that failed, and wait for one that is running: no value of local_suites covers either"
        exit 1
    fi
    if [ "$seen" -eq 0 ]; then
        say "No local suite has a result for this run. $ways, or with local_suites: none_needed (the change has no suite to run; say why in rationale). Neither value counts as a pass"
        exit 3
    fi
    if [ -n "$open" ]; then
        say "$open$ways. That value doesn't count as a pass"
        exit 4
    fi
    [ "$passed" -gt 0 ] || undecided "no result was counted"
}

[ $# -ge 1 ] || usage
MODE=$1
shift
case "$MODE" in
    run) cmd_run "$@" ;;
    check) cmd_check "$@" ;;
    *) usage "unknown mode [$MODE]" ;;
esac
