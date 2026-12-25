#!/usr/bin/env bash
# verification-lib.sh -- the verification map's validation and selection, and
# the bounded execution of one command, for any script that runs the map.
# Part of the work-on skill
#
# Sourced, not run. run-verification.sh loads it by a path built from its own
# directory, and so can any other runner of the map, so every runner reads a
# map the same way and bounds a command the same way. Sourcing it defines
# variables and functions and does nothing else: it prints nothing, reads no
# file, changes no shell option and needs no variable from its caller.
#
# It knows nothing of a work-on session: no session directory, no koto call
# and no result file. A caller that keeps records writes them itself, from the
# VL_ variables an execution leaves.
#
# The map (its schema is in references/verification-map.md):
#
#   VL_SELECT_JQ  the jq program that validates a map, applies its defaults
#                 and selects commands for a list of changed paths. Input: the
#                 map. $changed: the changed paths, a JSON array of strings.
#                 Output: {"error": "..."} for a map it refuses, or
#                 {"invocations": [...], "attended": [ids], "unmatched":
#                 [paths]}. Globs: `**` matches across path components, `*`
#                 within one; every other character is literal. Each
#                 invocation carries its row's validated `timeout_form` (null
#                 when the row has none) and `hosted` ([] when the row
#                 declares none), so a later reader takes them from the
#                 selection rather than parsing the map again. `hosted` names
#                 nothing that runs here: it is the row's declaration of the
#                 hosted jobs that run its suites. `signoff_only` is the
#                 row's flag, false when the row doesn't set it (a runner
#                 reads it only for a coverage unit). `check` is the
#                 invocation's check id: the command id, or `<id>:<leaf>` for
#                 one instance of an `each` row.
#   verification_map_select <map json> <changed json>
#                 the path selector: prints VL_SELECT_JQ's output, compact, for
#                 that map and those changed paths. Returns jq's status, so
#                 nonzero only when the program could not run (text that is not
#                 JSON, say); a map the program refuses is exit 0 with `error`
#                 in the output.
#   verification_map_validate <map json>
#                 returns 0, printing nothing, for a map the selection
#                 accepts. Otherwise prints the reason on stdout and returns
#                 1: the text is not one JSON value, or the `error` the
#                 program gave.
#   verification_map_load <file>
#                 the map loader: reads the map at <file>, validates it and
#                 prints it compact on stdout. Returns 1, with the reason on
#                 stderr and nothing on stdout, when the file can't be read
#                 or the map isn't valid.
#
# Execution:
#
#   verification_exec <timeout secs> <max procs> <log> <program> [<arg>...]
#                 runs the argument array as given, with no shell between: in
#                 its own process group (job control, not a new-session
#                 command, which the macOS floor lacks), standard input from
#                 /dev/null and both outputs to <log>, in the caller's
#                 directory and environment. It polls four times a second and
#                 stops the whole group with TERM, then KILL a second later,
#                 once <timeout secs> have passed, and with KILL at once when
#                 the group holds more than <max procs> processes. Whatever
#                 the outcome, the group is killed before it returns, so
#                 nothing the command started outlives the call. Job
#                 control is on for the launch alone, and the caller's own
#                 setting is back before the call returns. It leaves:
#                   VL_PID            the command's pid, which is its group
#                   VL_STATUS         the command's wait status
#                   VL_TIMED_OUT      true when it was stopped at the limit
#                   VL_RUNAWAY        true when its group passed <max procs>,
#                                     while it ran or as its leader exited
#                   VL_DURATION_SECS  whole seconds from start to end
#                 and returns 124 for a timeout, 125 for a runaway, and the
#                 command's own status otherwise. A command can exit 124 or
#                 125 itself, so a caller that must tell them apart reads the
#                 variables. With VL_SCOPE=1 the command runs inside a
#                 transient systemd scope whose task limit is twice
#                 <max procs> plus 64, a second bound for a group that grows
#                 between two polls.
#   verification_exec_probe_scope
#                 sets VL_SCOPE to 1 when this host can start a transient
#                 user scope, 0 otherwise. A caller that wants the scope runs
#                 it once; without it VL_SCOPE stays 0.
#   verification_exec_stop [<function>]
#                 stops the group verification_exec is running, with the same
#                 TERM, then KILL, as a command past its limit; nothing when
#                 none is running. It reads the group from this shell's
#                 variables, so it works only in the shell that called
#                 verification_exec, never from a subshell or a command
#                 substitution. For a caller's signal trap: the command has
#                 its own process group, so a signal sent to the caller never
#                 reaches it, and a caller that exits without this leaves the
#                 command and everything it started running. With a function,
#                 it calls it every tenth of a second between the two signals,
#                 so the caller can read what the command writes on its way
#                 out, and the KILL follows after 0.6 seconds, not a second.
#   vl_failure_lines <log>
#                 prints the first 20 lines of <log> that say a test failed
#                 (VL_FAILURE_RE, below), for a command stopped before it
#                 could exit.
#   verification_exec_resolve <root> <program>
#                 prints the file <program> names, the way a map row's first
#                 word is read: an absolute path as it is, a path with a slash
#                 under <root>, a bare name through PATH. Returns 1, printing
#                 nothing, when that is not an executable file.
#
# Written for the bash 3.2 floor, without `set -e`, and without the GNU-only
# time-limit and new-session commands, which the macOS floor lacks.

# --- the map: validation, defaults and selection, in one jq program -------------

# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
VL_SELECT_JQ='
def glob_re:
  "^" + (split("**")
         | map(gsub("(?<c>[.+?^$(){}|\\[\\]\\\\])"; "\\\(.c)") | gsub("\\*"; "[^/]*"))
         | join(".*")) + "$";
def is_int: type == "number" and . == floor;
def need(cond; msg): if cond then . else error(msg) end;
def command_ok($id):
  need(type == "object"; "command \($id) is not an object")
  | need((.run | type) == "array" and (.run | length) > 0 and (.run | all(type == "string")) and (.run[0] != "");
         "command \($id): run is not a non-empty array of strings")
  | need((has("each") | not) or ((.each | type) == "string" and .each != ""); "command \($id): each is not a glob string")
  | need((has("timeout_secs") | not) or ((.timeout_secs | is_int) and .timeout_secs >= 1 and .timeout_secs <= 3600);
         "command \($id): timeout_secs is not an integer from 1 to 3600")
  | need((has("network") | not) or (.network | type) == "boolean"; "command \($id): network is not a boolean")
  | need((has("unattended") | not) or (.unattended | type) == "boolean"; "command \($id): unattended is not a boolean")
  | need((has("signoff_only") | not) or (.signoff_only | type) == "boolean"; "command \($id): signoff_only is not a boolean")
  | need((.network != true) or has("unattended"); "command \($id): network is true and unattended is not set")
  | need((has("max_procs") | not) or ((.max_procs | is_int) and .max_procs >= 1); "command \($id): max_procs is not a positive integer")
  | need((has("timeout_form") | not)
         or ((.timeout_form | type) == "string" and .timeout_form != ""
             and (.timeout_form as $f | try ("" | test($f) | true) catch false));
         "command \($id): timeout_form is not a non-empty string that compiles as a regular expression")
  | need((has("hosted") | not) or ((.hosted | type) == "array" and (.hosted | length) > 0);
         "command \($id): hosted is not a non-empty array")
  | need((has("hosted") | not)
         or (.hosted | all(type == "object"
                           and all(.workflow, .job, .runs; type == "string" and . != "")));
         "command \($id): hosted has an entry that is not an object with non-empty string workflow, job and runs")
  | need((has("hosted") | not)
         or (.hosted | all(.workflow | startswith(".github/workflows/")
                                       and (split("/") | all(. != ".." and . != "." and . != ""))));
         "command \($id): hosted names a workflow outside .github/workflows/")
  | {id: $id, run: .run, each: (.each // null), timeout_secs: (.timeout_secs // 1800),
     max_procs: (.max_procs // 256), unattended: (if has("unattended") then .unattended else true end),
     timeout_form: (.timeout_form // null), hosted: (.hosted // []), signoff_only: (.signoff_only == true)};
def ids_ok($where; $defined):
  need(type == "array" and all(type == "string"); "\($where) is not an array of command ids")
  | (map(select(. as $i | $defined | index([$i]) | not))) as $bad
  | need(($bad | length) == 0; "\($where) names undefined command ids: \($bad | join(", "))");
def dedupe: reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end);

try (
  need(type == "object"; "the map is not a JSON object")
  | need(.schema == "shirabe-verification-map/v1"; "schema is not shirabe-verification-map/v1")
  | need((.commands | type) == "object"; "commands is not an object")
  | need((.entries | type) == "array"; "entries is not an array")
  | (.commands | keys) as $defined
  | (.commands | to_entries | map(.key as $k | .value | command_ok($k))) as $cmds
  | (.entries | to_entries | map(
       .key as $n | .value
       | need(type == "object"; "entry \($n) is not an object")
       | need((.paths | type) == "array" and (.paths | length) > 0 and (.paths | all(type == "string"));
              "entry \($n): paths is not a non-empty array of globs")
       | (.commands | ids_ok("entry \($n) commands"; $defined)) as $_
       | {res: (.paths | map(glob_re)), commands: .commands})) as $entries
  | (if has("default") then (.default | ids_ok("default"; $defined)) else [] end) as $default
  | ($entries | map(. as $e | select(any($changed[]; . as $p | any($e.res[]; . as $r | $p | test($r)))))
     | map(.commands[])) as $from_entries
  | [$changed[] | . as $p | select(all($entries[]; all(.res[]; . as $r | $p | test($r) | not)))] as $unmatched_paths
  | ($unmatched_paths | length) as $unmatched
  | ($from_entries + (if $unmatched > 0 then $default else [] end) | dedupe) as $ids
  | ($cmds | map({key: .id, value: .}) | from_entries) as $byid
  | [$changed[] | split("/") as $parts | range(1; $parts | length) | $parts[0:.] | join("/")] | unique as $dirs
  | [$ids[] | $byid[.] as $c
     | if $c.each == null then {id: $c.id, check: $c.id, argv: $c.run, timeout_secs: $c.timeout_secs, max_procs: $c.max_procs, unattended: $c.unattended,
                                timeout_form: $c.timeout_form, hosted: $c.hosted, signoff_only: $c.signoff_only}
       else ($c.each | glob_re) as $er
         | $dirs[] | select(test($er))
         | (split("/") | last) as $leaf
         | {id: $c.id, check: "\($c.id):\($leaf)", argv: ($c.run + [$leaf]), timeout_secs: $c.timeout_secs, max_procs: $c.max_procs, unattended: $c.unattended,
            timeout_form: $c.timeout_form, hosted: $c.hosted, signoff_only: $c.signoff_only}
       end] as $inv
  | {invocations: $inv, attended: ($inv | map(select(.unattended == false) | .id) | dedupe),
     unmatched: $unmatched_paths}
) catch {error: (if type == "string" then . else tostring end)}
'

# The changed list goes in on stdin, before the map: Linux allows one argument
# 128 KiB, which a change of a few thousand files is past.
verification_map_select() {
    printf '%s\n%s\n' "$2" "$1" | jq -cn 'input as $changed | input | '"$VL_SELECT_JQ"
}

verification_map_validate() {
    local sel err
    if ! printf '%s' "$1" | jq -se 'length == 1' >/dev/null; then
        echo "the map is not one valid JSON value"
        return 1
    fi
    # No changed path: every row is still validated, and nothing is selected.
    if ! sel=$(verification_map_select "$1" '[]'); then
        echo "the selection program failed"
        return 1
    fi
    err=$(printf '%s' "$sel" | jq -r '.error // empty')
    if [ -n "$err" ]; then
        printf '%s\n' "$err"
        return 1
    fi
    return 0
}

verification_map_load() {
    local map why
    if [ ! -f "$1" ] || [ ! -r "$1" ]; then
        echo "verification-lib: no readable map at $1" >&2
        return 1
    fi
    map=$(cat "$1") || { echo "verification-lib: could not read the map at $1" >&2; return 1; }
    if ! why=$(verification_map_validate "$map"); then
        echo "verification-lib: the map at $1 is refused: $why" >&2
        return 1
    fi
    printf '%s' "$map" | jq -c .
}

# verification_map_single <id> <argv-json>: a map whose one command, <id>,
# runs <argv-json> as the default for every changed path. The no-map plan
# runs a repository's test entry point through it.
verification_map_single() {
    jq -nc --arg id "$1" --argjson argv "$2" \
        '{schema: "shirabe-verification-map/v1", commands: {($id): {run: $argv}}, entries: [], default: [$id]}'
}

# --- the failure lines of a command stopped partway -------------------------------

# An extended regular expression for the lines that say a test failed, for a
# command that was stopped and so has no exit status to go by: a shell
# suite's `FAIL` and `not ok`; go test's `--- FAIL:`, indented for a subtest,
# and its -json form; cargo test's `test <name> ... FAILED`, its result line
# and its build errors; and the `::error title=` line a suite runner prints
# for a failed suite. SUITE_RUN_FAILURE_RE in scripts/lib/suite-run.sh is the
# same pattern for the suite runners, which don't load this library;
# verification-lib_test.sh fails when the two differ.
VL_FAILURE_RE='^[[:space:]]*('$'\033''\[[0-9;]*m)*(FAIL|not ok)([^A-Za-z]|$)'
VL_FAILURE_RE=$VL_FAILURE_RE'|^[[:space:]]*--- FAIL: |^\{.*"Action":"fail"|^\{.*"Output":"[[:space:]]*--- FAIL: '
VL_FAILURE_RE=$VL_FAILURE_RE'|^test .+ \.\.\. ('$'\033''\[[0-9;]*m)*FAILED|^test result: ('$'\033''\[[0-9;]*m)*FAILED'
VL_FAILURE_RE=$VL_FAILURE_RE'|^error: test failed|^error: could not compile|^::error title='

# A suite runner's own report, as it is stopped, of a suite that had failed
# (check-skill.sh and scripts/lib/suite-run.sh print it). A copy of
# SUITE_RUN_FAILED_BEFORE_STOP_RE, held equal by the same test.
VL_FAILED_BEFORE_STOP_RE='^[[:space:]]*FAIL: .*; had failed before the stop\)$'

# vl_failure_lines <log>: the log's failure lines, the first 20.
vl_failure_lines() {
    LC_ALL=C grep -aE "$VL_FAILURE_RE" "$1" 2>/dev/null | head -n 20
}

# --- execution: one argument array, its own process group, a deadline -----------

# The running command's process group, empty between commands.
VL_PGID=""
VL_SCOPE=0
VL_PID=""
VL_STATUS=""
VL_TIMED_OUT=false
VL_RUNAWAY=false
VL_DURATION_SECS=0

# vl_count_group <pgid>: how many processes the group holds now.
vl_count_group() {
    ps -A -o pgid= 2>/dev/null | awk -v g="$1" '$1 == g { c++ } END { print c + 0 }'
}

# vl_kill_group <signal> <pgid>
vl_kill_group() {
    kill "-$1" -- "-$2" 2>/dev/null
}

verification_exec_probe_scope() {
    VL_SCOPE=0
    if command -v systemd-run >/dev/null 2>&1 \
        && systemd-run --user --scope --quiet -p TasksMax=8 true </dev/null >/dev/null 2>&1; then
        VL_SCOPE=1
    fi
}

verification_exec_stop() {
    local n=0
    [ -n "$VL_PGID" ] || return 0
    vl_kill_group TERM "$VL_PGID"
    if [ -n "${1:-}" ]; then
        # Under the second the supervisor gives its caller, so the KILL below
        # still goes out when the caller is itself being stopped.
        while [ "$n" -lt 6 ]; do sleep 0.1; "$1"; n=$((n + 1)); done
    else
        sleep 1
    fi
    vl_kill_group KILL "$VL_PGID"
    VL_PGID=""
}

verification_exec_resolve() {
    local prog=$2
    case "$prog" in
        /*) ;;
        */*) prog="$1/$prog" ;;
        *) prog=$(type -P "$prog" 2>/dev/null) ;;
    esac
    if [ -z "$prog" ] || [ ! -f "$prog" ] || [ ! -x "$prog" ]; then
        return 1
    fi
    printf '%s\n' "$prog"
}

verification_exec() {
    local limit=$1 maxp=$2 log=$3 start now count monitor=off
    shift 3
    VL_TIMED_OUT=false; VL_RUNAWAY=false; VL_STATUS=""; VL_DURATION_SECS=0
    start=$(date +%s)
    # Job control puts the background job in a process group of its own, whose
    # id is the job's pid. It is on only for the launch, and a caller that had
    # it on keeps it.
    case "$-" in *m*) monitor=on ;; esac
    set -m
    if [ "$VL_SCOPE" -eq 1 ]; then
        systemd-run --user --scope --quiet -p "TasksMax=$((maxp * 2 + 64))" -- "$@" </dev/null >"$log" 2>&1 &
    else
        "$@" </dev/null >"$log" 2>&1 &
    fi
    VL_PID=$!
    VL_PGID=$VL_PID
    [ "$monitor" = on ] || set +m
    while kill -0 "$VL_PID" 2>/dev/null; do
        count=$(vl_count_group "$VL_PID")
        if [ "$count" -gt "$maxp" ]; then
            vl_kill_group KILL "$VL_PID"; VL_RUNAWAY=true; break
        fi
        now=$(date +%s)
        if [ $((now - start)) -ge "$limit" ]; then
            vl_kill_group TERM "$VL_PID"; sleep 1; vl_kill_group KILL "$VL_PID"; VL_TIMED_OUT=true; break
        fi
        sleep 0.25
    done
    # The leader may exit leaving its group behind; a group still past the
    # bound at that point is a runaway too.
    if [ "$VL_RUNAWAY" = false ] && [ "$VL_TIMED_OUT" = false ] && [ "$(vl_count_group "$VL_PID")" -gt "$maxp" ]; then
        VL_RUNAWAY=true
    fi
    wait "$VL_PID" 2>/dev/null
    VL_STATUS=$?
    vl_kill_group KILL "$VL_PID"
    VL_PGID=""
    now=$(date +%s)
    # shellcheck disable=SC2034 # the caller reads it
    VL_DURATION_SECS=$((now - start))
    if [ "$VL_TIMED_OUT" = true ]; then
        return 124
    elif [ "$VL_RUNAWAY" = true ]; then
        return 125
    fi
    return "$VL_STATUS"
}
