#!/usr/bin/env bash
# start-suite.sh -- for /work-on and the workers it runs in: the one way a
# session starts a local test suite. The check, the lock, the time limit and
# the result are one step with the start, so no suite starts after a check
# that said no.
# Part of the work-on skill
#
# Usage:
#   start-suite.sh run [--run <koto session> [--base]] [--timeout <secs>] -- <command> [<arg>...]
#   start-suite.sh check <koto session> [<session log>]
#
#   run    starts <command> only when this machine's 1-minute load is below the
#          limit and no other suite of this session runs. The limit is
#          SHIRABE_SUITE_LOAD_LIMIT, or the number of cores when that is unset
#          (suite-start-lib.sh reads both). A load that can't be read counts
#          as too high. The command runs in the current directory and is
#          stopped, with every process it started, at --timeout seconds
#          (default 570, at most 3600). For several commands, call this once
#          for each: every start is checked right before it.
#          Each call writes a result, also when it starts nothing, except at
#          exit 64 and reason=no-result. The last line printed says what
#          happened:
#            suite=ended exit=<n> ...
#            suite=stopped reason=<timeout|signal> ...
#            suite=not-started reason=<load|load-unreadable|limit-unreadable|
#                                      another-suite|no-lock|no-result> ...
#          It ends with result=<file>, or result=not-written when how the
#          command ended couldn't be written: check then takes it as cut off.
#          With no-result there is no file, and the line ends at the reason.
#          --run names the koto run the result is for, whose implementation
#          state reads it through check. --base marks a run on the base
#          commit's content, made to show that a suite fails without the
#          change too. It never counts as a pass or as a failure of the change.
#          On any other content it counts too, but never as a pass.
#   check  run by koto, as the local_suites_passed gate of /work-on's
#          implementation state. Takes the results recorded for the run, a
#          command in one directory of the checkout at a time, and compares
#          them with HEAD. A result passes only when its command ended with 0
#          on exactly the content HEAD holds, and the files that were there at
#          the start hold the same content at the end (ignored files aren't
#          looked at). A failure stands until the same command ends with 0: a
#          stop, a cut-off or a refused start after it changes nothing. A
#          refused start says nothing about a command that has another result.
#          A failed command that can't be run again,
#          because its script is gone from the checkout and from HEAD, is left
#          out once another suite passed at HEAD. A program given by name alone
#          is never taken as gone, since this shell's PATH may not be the one
#          it was started with, and neither is a script outside the checkout,
#          one that ran outside this repository or one git ignores. With
#          <session log>, results older than the session are left out.
#
# A result is ${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/suites/results/
# <run or session>/<number>/result.json, with the command's output beside it
# in `log`. It holds the command, the directory, the repository, the load and
# the limit at the start, the head, the tree id of what the work tree held at
# the start (uncommitted and new files included, ignored ones not), whether any
# of that changed before the command ended (looked at only when it ended by
# itself), the outcome (`started` until the command is over), the exit code and
# the seconds. A script that was killed leaves `started` behind, which never
# counts as passed.
#
# Exit codes of run:
#   the command's own when it ended
#   64   usage, or no such command; nothing was started or recorded
#   75   not started
#   124  stopped at the time limit
#   129, 130, 143  stopped because this script got HUP, INT or TERM. A command
#        that had ended by then keeps its own exit code, unless the same signal
#        ended it: then it counts as stopped too
# A command may exit with one of these itself, so read the last line.
# Exit codes of check:
#   0    every recorded suite passed at HEAD, and there is at least one
#   1    a suite failed, or is still running
#   2    could not decide
#   3    no suite was started or asked for
#   4    a suite was stopped, cut off or not started, or passed on content that
#        isn't HEAD's, isn't known or changed while it ran, and none failed; or
#        one failed, its script is gone and nothing passed
#   5    suites failed, and each of them has a --base run of the same command
#        that ended with the same exit code on the content of the run's base
#        commit (impl_base in its koto context). What 4 covers may be there
#        beside them, and the message names it
#
# Bash 3.2; needs git and jq.
set -uo pipefail

PROG=start-suite
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=suite-start-lib.sh
. "$HERE/suite-start-lib.sh" || { echo "$PROG: could not load suite-start-lib.sh" >&2; exit 2; }

# Agent hosts end a command after ten minutes at most. This ends the suite
# before that, so the script is there to write the result.
TIMEOUT_DEFAULT=570
TIMEOUT_MAX=3600
RESULT="" TMP="" TOP="" TREE="" OBJECTS=""

usage() {
    [ $# -eq 0 ] || echo "$PROG: $1" >&2
    cat >&2 <<'EOF'
usage: start-suite.sh run [--run <koto session> [--base]] [--timeout <secs>] -- <command> [<arg>...]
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

# content_tree: the tree id of what the work tree at TOP holds now. A scratch
# index and a scratch object directory take the writes, so the repository's own
# index and objects are left as they are. The copy keeps the index's time: git
# compares it with a file's to notice an edit made in the same second.
content_tree() {
    local index
    [ -n "$TOP" ] && [ -n "$OBJECTS" ] || return 1
    index=$(git rev-parse --git-path index) || return 1
    mkdir -p "$TMP/objects" || return 1
    if [ -f "$index" ]; then cp -p "$index" "$TMP/index" || return 1; fi
    scratch_tree -A
}

# scratch_tree <git add option>: brings the scratch index up to date with the
# work tree and prints its tree id.
scratch_tree() {
    (
        cd "$TOP" || exit 1
        export GIT_INDEX_FILE="$TMP/index" GIT_OBJECT_DIRECTORY="$TMP/objects"
        export GIT_ALTERNATE_OBJECT_DIRECTORIES="$OBJECTS"
        git add "$1" . >&2 && git write-tree
    )
}

# changed_since <tree>: prints false when every file content_tree saw is as it
# was. Files that are new since, such as a suite's own output, don't count.
changed_since() {
    if [ -n "$1" ] && [ "$(scratch_tree -u)" = "$1" ]; then echo false; else echo true; fi
}

# repo_dir: the directory every checkout of this repository shares.
repo_dir() {
    local dir
    dir=$(git rev-parse --git-common-dir) && [ -n "$dir" ] || return 1
    (cd "$dir" && pwd -P)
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

# outside_arg <word>...: the first word that names a path in another checkout
# of this repository. A base run with one would run the change's files.
outside_arg() {
    local own line tree word
    own=$(git rev-parse --show-toplevel) || return 1
    while IFS= read -r line; do
        case "$line" in "worktree "*) tree=${line#worktree } ;; *) continue ;; esac
        [ "$tree" != "$own" ] || continue
        for word in "$@"; do
            case "$word" in
                *"$own/"*) ;;
                *"$tree/"*) printf '%s\n' "$word"; return 0 ;;
            esac
        done
    done <<EOF
$(git worktree list --porcelain)
EOF
    return 1
}

# finish <outcome> <reason> <exit>: writes the end of the result and prints
# the last line.
finish() {
    local line="suite=$1" changed=false where="$RESULT/result.json"
    [ "$1" != ended ] || changed=$(changed_since "$TREE")
    # shellcheck disable=SC2016 # jq's variables
    put_result '.load = $l | .limit = $m | .changed = $c | .outcome = $o | .reason = $r | .exit = $e | .secs = $s | .ended_at = $t' \
        --arg l "$SS_LOAD" --arg m "$SS_LIMIT" --argjson c "$changed" \
        --arg o "$1" --arg r "$2" --argjson e "$3" --argjson s "$SS_SECS" --arg t "$(now)" \
        || { echo "$PROG: could not write the result to $RESULT" >&2; where=not-written; }
    [ -z "$2" ] || line="$line reason=$2"
    [ "$3" = null ] || line="$line exit=$3"
    printf '%s load=%s limit=%s result=%s\n' "$line" "${SS_LOAD:-unreadable}" "${SS_LIMIT:-unreadable}" "$where"
}

# on_signal <signal> <exit code>: the script was told to end. A command that
# had ended by itself keeps its exit code, so a failure isn't lost to a stop.
# One that ended by the same signal was stopped too: a host that ends a session
# signals every process of it.
on_signal() {
    if suite_start_held "$1"; then return; fi
    trap '' HUP INT TERM
    if suite_start_ended && [ "$SS_EXIT" != "$2" ]; then
        suite_start_stop
        finish ended "" "$SS_EXIT"
        exit "$SS_EXIT"
    fi
    suite_start_stop
    echo "$PROG: told to end, so the command was stopped with every process it started" >&2
    finish stopped signal null
    exit "$2"
}

# no_result: there is nowhere to write a result, so nothing starts.
no_result() {
    echo "$PROG: nothing was started: no result can be written (it needs jq and a state directory of its own)" >&2
    echo "suite=not-started reason=no-result"
    exit 75
}

cmd_run() {
    local run="" base=false timeout=$TIMEOUT_DEFAULT state key head="" prefix="" repo="" word
    while [ $# -gt 0 ]; do
        case "$1" in
            --run)
                [ $# -ge 2 ] && valid_name "$2" || usage "--run takes a koto session"
                run=$2
                shift 2 ;;
            --base) base=true; shift ;;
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
    if [ "$base" = true ]; then
        [ -n "$run" ] || usage "--base needs --run"
        if word=$(outside_arg "$@"); then usage "--base: [$word] is in another checkout; name it relative to this one"; fi
    fi

    trap cleanup EXIT
    TMP=$(mktemp -d "${TMPDIR:-/tmp}/start-suite.XXXXXX") || no_result
    key=$(suite_start_key)
    command -v jq >/dev/null || no_result
    state=$(suite_start_dir) || no_result
    lci_dir_private "$state" results "${run:-$key}" || no_result
    new_result "$state/results/${run:-$key}" || no_result
    TOP=$(git rev-parse --show-toplevel 2>/dev/null) || TOP=""
    if [ -n "$TOP" ]; then
        head=$(git rev-parse -q --verify HEAD) || head=""
        # Set here, not in content_tree: that runs in a subshell, and
        # changed_since needs it too.
        OBJECTS=$(cd "$(git rev-parse --git-path objects)" && pwd) || OBJECTS=""
        TREE=$(content_tree) || TREE=""
        prefix=$(git rev-parse --show-prefix) || prefix=""
        repo=$(repo_dir) || repo=""
    fi
    lci_owner_write "$RESULT/owner"
    # shellcheck disable=SC2016 # jq's variables
    jq -n --arg run "$run" --arg cwd "$PWD" --arg head "$head" --arg tree "$TREE" --arg at "$(now)" \
        --argjson timeout "$timeout" --argjson base "$base" --arg prefix "$prefix" --arg repo "$repo" \
        '{schema: "shirabe-suite/v1", run: $run, base: $base, command: $ARGS.positional, cwd: $cwd, prefix: $prefix, repo: $repo, head: $head, tree: $tree,
          started_at: $at, timeout_secs: $timeout, load: "", limit: "", outcome: "started",
          reason: "", exit: null, secs: 0, ended_at: null}' --args -- "$@" > "$RESULT/next.json" \
        && mv "$RESULT/next.json" "$RESULT/result.json" || no_result

    trap 'on_signal HUP 129' HUP
    trap 'on_signal INT 130' INT
    trap 'on_signal TERM 143' TERM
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

# gone <result dir>: the command can't be run again, because the script it
# names, by itself or for a shell, is gone from where it ran and from HEAD. A
# program given by name alone never counts: it may be on another PATH. Neither
# does a script HEAD can't be asked about, or an ignored one, which is a tool
# that can be installed again.
gone() {
    local program script cwd prefix repo top path held
    program=$(jq -r '.command[0]' "$1/result.json") || return 1
    script=$(jq -r '.command[1] // ""' "$1/result.json") || return 1
    cwd=$(jq -r '.cwd' "$1/result.json") || return 1
    prefix=$(jq -r '.prefix // ""' "$1/result.json") || return 1
    # HEAD says nothing about a script that ran outside this repository, as in
    # a copy exported to another folder.
    repo=$(jq -r '.repo // ""' "$1/result.json") || return 1
    [ -n "$repo" ] && [ "$repo" = "$(repo_dir)" ] || return 1
    case "${program##*/}:$script" in
        bash:|sh:|bash:-*|sh:-*) return 1 ;;
        bash:*|sh:*) ;;
        *)
            case "$program" in */*) script=$program ;; *) return 1 ;; esac ;;
    esac
    # The checkout it ran in, which may be another one than this.
    top="$cwd/"
    top=${top%"$prefix"}
    case "$script" in
        "$top"*) path=${script#"$top"} ;;
        /*) return 1 ;;
        *) path="$prefix$script" script="$cwd/$script" ;;
    esac
    if [ -e "$script" ] || [ -L "$script" ]; then return 1; fi
    top=$(git rev-parse --show-toplevel) || return 1
    held=$(cd "$top" && GIT_LITERAL_PATHSPECS=1 git ls-tree HEAD -- "$path") || return 1
    [ -z "$held" ] || return 1
    # 1 is git's answer for a path that isn't ignored.
    (cd "$top" && git check-ignore -q -- "$path")
    [ $? -eq 1 ]
}

# say <message>: the finding koto shows with the gate.
say() {
    # shellcheck disable=SC2016 # jq's variable
    jq -cnr --arg m "$1" '"::koto-finding::" + ({rule_id: "local-suites/not-passed", level: "error", message: $m} | tojson)' || exit 2
}

# undecided <message>: exit 2, with the message where koto shows it.
undecided() {
    if command -v jq >/dev/null; then say "$1"; fi
    echo "$PROG: $1" >&2
    exit 2
}

cmd_check() {
    local since="" state dir head n out outcome code tree cmd excused changed ways and base_tree="" base_at="" failed="" known="" open="" lost="" passed=0 seen=0 cut=0
    [ $# -ge 1 ] && [ $# -le 2 ] && valid_name "$1" || undecided "check takes a koto session and its log"
    command -v jq >/dev/null || undecided "jq is required"
    head=$(git rev-parse -q --verify 'HEAD^{tree}') || undecided "no HEAD to compare with"
    if [ $# -eq 2 ]; then
        since=$(head -n 1 "$2" | jq -r '.created_at // "" | .[0:19]') && [ -n "$since" ] \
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
        # The result is there before its command starts, so in a folder
        # without one nothing ran.
        if [ ! -s "$n/result.json" ]; then cut=$((cut + 1)); continue; fi
        # A result that can't be read could be a failed one.
        # shellcheck disable=SC2016 # jq's variable
        jq -ce --arg d "$n" 'if .outcome then . + {dir: $d} else null end' "$n/result.json" >> "$TMP/all" \
            || undecided "$n/result.json is damaged, so whether its suite failed can't be told. Run that suite again (the log beside it shows which one it was), then delete $n and submit again"
    done
    if grep -q '"base":true' "$TMP/all"; then
        base_at=$(koto context get "$1" impl_base) || base_at=""
        case "$base_at" in
            ""|*[!0-9a-f]*) ;;
            *) base_tree=$(git rev-parse -q --verify "$base_at^{tree}") || base_tree="" ;;
        esac
    fi
    # A suite that still runs holds, whatever ran after it. A --base run too,
    # and one that ended since its result was read above.
    # shellcheck disable=SC2016 # jq's variable
    out=$(jq -r --arg since "$since" '
        select(.outcome == "started" and ($since == "" or .started_at[0:19] >= $since))
        | [.dir, (.command | join(" ") | gsub("[[:cntrl:]]"; " ") | .[0:120])] | join("\t")' "$TMP/all") \
        || undecided "the results in $dir can't be read"
    while IFS=$'\t' read -r n cmd; do
        [ -n "$n" ] || continue
        if lci_owner_live "$n/owner" || ! jq -e '.outcome == "started"' "$n/result.json" >/dev/null; then
            failed="${failed}[$cmd] is still running. "
        fi
    done <<EOF
$out
EOF
    # shellcheck disable=SC2016 # jq's variable
    out=$(jq -r -s --arg since "$since" --arg base "$base_tree" '
        def on_base: .base and $base != "" and .tree == $base;
        map(select($since == "" or .started_at[0:19] >= $since))
        | group_by([.prefix, .command])[]
        | (map(select(on_base and .outcome == "ended" and .changed != true)) | last) as $before
        | map(select((.base and (on_base or (.outcome == "ended" and .exit == 0))) | not)) | select(length > 0)
        | (map(select(.outcome != "not-started")) | last) as $ran
        | (map(select(.outcome == "ended")) | last) as $ended
        | (map(select(.outcome == "ended" and (.base | not))) | last) as $own
        # A failure stands until the command ends with 0. When a --base run on
        # other content failed after it, both need the excuse.
        | (if $ended and $ended.exit != 0
           then [$own, $ended] | map(select(. and .exit != 0)) | (map(select(.exit != $before.exit)) | first) // last
           else $ran // last end)
        | [.outcome, (.exit // "-" | tostring), (if .tree == "" then "-" else .tree end), .dir,
           (if $before and $before.exit != 0 and $before.exit == .exit then "excused" else "-" end),
           (if .changed == true then "changed" else "-" end),
           (.command | join(" ") | gsub("[[:cntrl:]]"; " ") | .[0:120])] | join("\t")' "$TMP/all") \
        || undecided "the results in $dir can't be read"
    while IFS=$'\t' read -r outcome code tree n excused changed cmd; do
        [ -n "$outcome" ] || continue
        seen=$((seen + 1))
        case "$outcome" in
            ended)
                if [ "$code" != 0 ]; then
                    if gone "$n"; then
                        lost="${lost}[$cmd] failed with exit $code and can't be run again, because its script is gone. "
                    elif [ "$excused" = excused ]; then
                        known="${known}[$cmd] failed with exit $code, here and on the base commit. "
                    else
                        failed="${failed}[$cmd] failed with exit $code. "
                    fi
                elif [ "$tree" = - ]; then
                    open="${open}[$cmd] passed, but what it ran on isn't known. "
                elif [ "$changed" = changed ]; then
                    open="${open}[$cmd] passed, but files changed while it ran. "
                elif [ "$tree" = "$head" ]; then
                    passed=$((passed + 1))
                else
                    open="${open}[$cmd] passed, but on other content than HEAD holds (an uncommitted or untracked file counts). "
                fi ;;
            stopped) open="${open}[$cmd] was stopped. " ;;
            not-started) open="${open}[$cmd] was not started. " ;;
            started) open="${open}[$cmd] was cut off. " ;;
            *) undecided "the result in $n has an unknown outcome" ;;
        esac
    done <<EOF
$out
EOF
    if [ -n "$failed" ]; then
        say "${failed}Fix or run again a suite that failed, and wait for one that is running: no value of local_suites covers either. If it fails without the change too, show that: run the same command with --run $1 --base in a git checkout of the base commit (an exported copy doesn't count), the impl_base key of this session. If main brought the failure in, merge main again once it's fixed there, or submit implementation_status: blocked and say so in rationale"
        exit 1
    fi
    [ "$passed" -gt 0 ] || open="$open$lost"
    if [ -n "$known" ]; then
        and=""
        [ -z "$open" ] || and=", and name the other suites above too"
        say "$known${open}Submit implementation_status: complete with local_suites: left_to_verification, and say in rationale which failure it is and that it is the same one$and. Verification or hosted CI still has to pass, and this doesn't count as a pass"
        exit 5
    fi
    if [ "$seen" -eq 0 ] && [ "$cut" -gt 0 ]; then
        seen=$cut
        open="A start was cut off before its command ran. "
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
