# shellcheck shell=bash
# suite-start-lib.sh -- whether this host has room for a local test suite, the
# lock that keeps a session to one suite, and the run of one command that ends
# with everything it started. For start-suite.sh and red-first.sh, and for any
# other script that starts a suite.
# Part of the work-on skill
#
# Sourced, never run. Sourcing it defines functions and SS_ variables, sources
# scripts/local-ci/slots.sh for the lock, and does nothing else: it prints
# nothing and changes no shell option.
#
#   suite_start_load
#       Sets SS_LOAD to the host's 1-minute load average, from /proc/loadavg
#       on Linux and `sysctl -n vm.loadavg` anywhere else. Returns 1, with
#       SS_LOAD empty, when it can't be read.
#   suite_start_limit
#       The one reader of SHIRABE_SUITE_LOAD_LIMIT, the load at or above which
#       no suite starts. Sets SS_LIMIT, and SS_LIMIT_FROM to a phrase naming
#       the setting and its present value. Unset or empty, the limit is the
#       number of the machine's cores. Returns 1, with SS_LIMIT empty, when
#       the setting isn't a number or the cores can't be counted.
#   suite_start_room
#       The check alone: 0 when the load is below the limit. Otherwise returns
#       1 with SS_WHY (load, load-unreadable or limit-unreadable) and SS_SAY,
#       a sentence for the person or agent who asked.
#   suite_start_take <state dir> <key> <what>
#       The check and the lock in one step: takes the lock of <key> under
#       <state dir>, then runs suite_start_room, and gives the lock back when
#       there is no room. <what> is what a refused second start says is
#       running. Returns 1 with SS_WHY and SS_SAY as above, or with SS_WHY
#       another-suite or no-lock. A lock whose holder is gone is taken over,
#       and the command that holder left running is stopped first. No-lock is
#       also the answer when the pipe suite_start_run needs can't be made.
#   suite_start_drop
#       Gives the lock back. Nothing when none is held.
#   suite_start_key
#       Prints the lock's key: the agent session's id (CLAUDE_CODE_SESSION_ID),
#       else the checkout's path, made safe for a file name.
#   suite_start_dir
#       Prints the directory the lock and the results are kept under,
#       ${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/suites. Outside every
#       work tree, so removing a worktree doesn't remove them. Returns 1 when
#       neither variable is set.
#   suite_start_run <limit secs> <log> <command> [<arg>...]
#       Runs the command in its own process group, standard input closed and
#       both outputs in <log>, and stops it at <limit secs>. While it runs,
#       the groups of all its descendants are followed once a second, so
#       a process that moved to a group of its own is stopped too. One that
#       detaches from its parent and moves group within that second can
#       be missed. However the command ends, what it started is stopped
#       before this returns. Sets SS_EXIT, SS_TIMED_OUT and SS_SECS.
#       While the lock is held, the command starts only once the lock's
#       `command` file names it. A script killed before that leaves no command
#       running, and one killed later leaves one the next start stops. When
#       the record can't be written, or `ps` gives no start time, the command
#       starts all the same, and the next start can't stop it.
#   suite_start_held <signal>
#       The first thing a caller's signal trap asks: 0 while a lock is being
#       taken or a command launched, when a stop would miss what isn't
#       recorded yet. The trap then returns, and the signal is sent again as
#       soon as the record is there. 1 at any other time.
#   suite_start_ended
#       For the same trap: 0 when the command has ended by itself, with
#       SS_EXIT set, though what it left behind may still be running.
#   suite_start_stop
#       Stops the running command and everything it started: TERM, then KILL.
#       For the caller's signal trap, in the shell that called
#       suite_start_run. Nothing when no command is running.
#
# Bash 3.2: no associative arrays, no mapfile.

SS_LIB_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../scripts/local-ci/slots.sh
. "$SS_LIB_DIR/../../../scripts/local-ci/slots.sh" || return 1

# shellcheck disable=SC2034 # the callers read them
SS_LOAD="" SS_LIMIT="" SS_LIMIT_FROM="" SS_WHY="" SS_SAY=""
SS_PID="" SS_GROUPS="" SS_EXIT=0 SS_TIMED_OUT=false SS_ENDED=false SS_SECS=0
SS_HOLD=false SS_HELD=""
SS_NUMBER='^[0-9]+([.][0-9]+)?$'

suite_start_load() {
    local raw=""
    SS_LOAD=""
    if [ "$(uname -s 2>/dev/null)" = Linux ]; then
        raw=$(cat /proc/loadavg 2>/dev/null) || return 1
    else
        raw=$(sysctl -n vm.loadavg 2>/dev/null) || return 1
        raw=${raw#"{ "}
    fi
    raw=${raw%%[[:space:]]*}
    # Some locales write the decimal point as a comma.
    raw=${raw/,/.}
    [[ $raw =~ $SS_NUMBER ]] || return 1
    SS_LOAD=$raw
}

suite_start_limit() {
    local set="${SHIRABE_SUITE_LOAD_LIMIT:-}" cores
    SS_LIMIT=""
    if [ -n "$set" ]; then
        SS_LIMIT_FROM="SHIRABE_SUITE_LOAD_LIMIT is set to [$(printf '%s' "$set" | LC_ALL=C tr -d '[:cntrl:]' | cut -c 1-40)]"
        [[ $set =~ $SS_NUMBER ]] || return 1
        SS_LIMIT=$set
        return 0
    fi
    SS_LIMIT_FROM="SHIRABE_SUITE_LOAD_LIMIT is not set, so the limit is the number of cores"
    cores=$(getconf _NPROCESSORS_ONLN 2>/dev/null) || return 1
    case "$cores" in ""|0|*[!0-9]*) return 1 ;; esac
    SS_LIMIT=$cores
}

suite_start_room() {
    SS_WHY="" SS_SAY=""
    if ! suite_start_limit; then
        SS_WHY="limit-unreadable"
        SS_SAY="the load limit can't be read: $SS_LIMIT_FROM. Set it to a number"
        return 1
    fi
    if ! suite_start_load; then
        SS_WHY=load-unreadable
        SS_SAY="this machine's load can't be read, which counts as too high (limit $SS_LIMIT; $SS_LIMIT_FROM)"
        return 1
    fi
    if ! LC_ALL=C awk -v l="$SS_LOAD" -v m="$SS_LIMIT" 'BEGIN { exit !(l + 0 < m + 0) }'; then
        SS_WHY=load
        SS_SAY="the 1-minute load is $SS_LOAD and the limit is $SS_LIMIT ($SS_LIMIT_FROM)"
        return 1
    fi
}

suite_start_dir() {
    if [ -n "${XDG_STATE_HOME:-}" ]; then
        printf '%s\n' "$XDG_STATE_HOME/shirabe/suites"
    elif [ -n "${HOME:-}" ]; then
        printf '%s\n' "$HOME/.local/state/shirabe/suites"
    else
        return 1
    fi
}

suite_start_key() {
    local key="${CLAUDE_CODE_SESSION_ID:-}"
    [ -n "$key" ] || key=$(git rev-parse --show-toplevel 2>/dev/null) || key=$PWD
    case "$key" in
        .*|*[!A-Za-z0-9._-]*) key="path-$(printf '%s' "$key" | cksum | tr ' ' '-')" ;;
    esac
    printf '%s\n' "$key"
}

suite_start_held() {
    [ "$SS_HOLD" = true ] || return 1
    SS_HELD=$1
}

# ss_release: ends the hold, and sends the signal that came during it.
ss_release() {
    local held
    # In this order: a signal between the two lines goes to the trap itself.
    SS_HOLD=false
    held=$SS_HELD SS_HELD=""
    [ -z "$held" ] || kill "-$held" "$$"
}

# ss_command_file: where the lock's holder records the command it runs. It is
# beside the slot, since taking over a gone holder's slot removes the slot.
ss_command_file() { printf '%s\n' "${LCI_SLOT%/*}/command"; }

# ss_gate_file: the pipe a launched command waits on until it is recorded.
ss_gate_file() { printf '%s\n' "${LCI_SLOT%/*}/gate"; }

# ss_leftover <file>: stops the command a gone holder left running. Its leader
# has to be the process the holder recorded, by id and start time, so a reused
# id is never signalled. Only the lock's holder calls this, so the file is
# never a live holder's.
ss_leftover() {
    local pid="" start=""
    [ -f "$1" ] || return 0
    { IFS= read -r pid; IFS= read -r start; } < "$1" 2>/dev/null
    case "$pid" in ""|0|1|*[!0-9]*) return 0 ;; esac
    [ -n "$start" ] && [ "$(lci_proc_start "$pid")" = "$start" ] || return 0
    SS_PID=$pid SS_GROUPS=$pid
    ss_follow
    suite_start_stop
}

suite_start_take() {
    local rc
    SS_HOLD=true
    ss_take "$@"
    rc=$?
    ss_release
    return "$rc"
}

ss_take() {
    local base="$1" dir="$1/lock/$2" slot
    SS_WHY="" SS_SAY=""
    slot="$dir/slot.1"
    if ! lci_dir_private "$base" lock "$2" 2>/dev/null; then
        SS_WHY=no-lock
        SS_SAY="the lock can't be kept in $dir"
        return 1
    fi
    lci_slot_acquire "$dir" 1 0 2>/dev/null
    case $? in
        0) ;;
        14)
            SS_WHY=another-suite
            SS_SAY="another suite of this session is running: $(ss_holder "$slot")"
            return 1 ;;
        *)
            SS_WHY=no-lock
            SS_SAY="the lock can't be kept in $dir"
            return 1 ;;
    esac
    ss_leftover "$(ss_command_file)"
    if ! suite_start_room; then
        suite_start_drop
        return 1
    fi
    # A new pipe each time: a killed holder may have left its own.
    if ! { rm -f "$(ss_gate_file)" && mkfifo "$(ss_gate_file)"; } 2>/dev/null; then
        suite_start_drop
        SS_WHY=no-lock
        SS_SAY="the pipe a command waits on can't be made in $dir"
        return 1
    fi
    printf '%s\n' "$3" > "$LCI_SLOT/what"
}

# ss_holder <slot>: what the lock's holder says it is running.
ss_holder() {
    local what=""
    what=$(head -c 300 "$1/what" 2>/dev/null | LC_ALL=C tr -d '[:cntrl:]')
    printf '%s (process %s)' "${what:-a command it has not named yet}" "$(sed -n 1p "$1/owner" 2>/dev/null)"
}

suite_start_drop() {
    [ -z "$LCI_SLOT" ] || rm -f "$(ss_command_file)" "$(ss_gate_file)"
    lci_slot_release
}

# ss_follow: adds to SS_GROUPS the group of every process that is in one of
# them or descends from a process that is, and drops the groups with nobody
# left in them. This shell's own group is never one of them.
ss_follow() {
    local table
    table=$(ps -A -o pid= -o ppid= -o pgid= -o stat=) || return 0
    [ -n "$table" ] || return 0
    SS_GROUPS=$(printf '%s\n' "$table" | awk -v known="$SS_GROUPS" -v self="$$" '
        BEGIN { n = split(known, k, " "); for (i = 1; i <= n; i++) in_g[k[i]] = 1 }
        # A zombie is dead already and waits only for its parent.
        $4 !~ /^Z/ { pid[++count] = $1; parent[$1] = $2; group[$1] = $3 }
        END {
            own = group[self]
            do {
                more = 0
                for (i = 1; i <= count; i++) {
                    p = pid[i]
                    if (p in ours) continue
                    if ((group[p] in in_g) || (parent[p] in ours)) {
                        ours[p] = 1; more = 1
                        if (group[p] > 1 && group[p] != own) in_g[group[p]] = 1
                    }
                }
            } while (more)
            for (p in ours) if (group[p] in in_g) live[group[p]] = 1
            for (g in live) printf "%s ", g
        }')
}

ss_signal() {
    local g
    for g in $SS_GROUPS; do kill "-$1" -- "-$g" 2>/dev/null; done
}

suite_start_stop() {
    local n=0
    [ -n "$SS_PID" ] || return 0
    ss_follow
    ss_signal TERM
    while [ "$n" -lt 8 ]; do
        sleep 0.25
        ss_follow
        [ -n "$SS_GROUPS" ] || break
        n=$((n + 1))
    done
    ss_signal KILL
    SS_PID="" SS_GROUPS=""
}

suite_start_ended() {
    [ "$SS_TIMED_OUT" = false ] || return 1
    [ "$SS_ENDED" = false ] || return 0
    [ -n "$SS_PID" ] || return 1
    if kill -0 "$SS_PID" 2>/dev/null; then
        # Dead already, and waiting only to be asked for its exit code.
        case "$(ps -o stat= -p "$SS_PID")" in *Z*) ;; *) return 1 ;; esac
    fi
    wait "$SS_PID" 2>/dev/null
    SS_EXIT=$? SS_ENDED=true
}

# Prints the command's standard input. While the lock is held, it first waits
# for the line suite_start_run sends once the command is recorded. When the
# pipe closes without one, it prints nothing: the redirection then fails, and
# the command doesn't start.
ss_input() {
    [ -z "$LCI_SLOT" ] || IFS= read -r -u 98 || return
    echo /dev/null
}

suite_start_run() {
    local limit="$1" log="$2" start n=0 record="" gate=""
    shift 2
    SS_TIMED_OUT=false SS_ENDED=false SS_EXIT=0
    start=$(date +%s)
    [ -z "$LCI_SLOT" ] || record=$(ss_command_file) gate=$(ss_gate_file)
    SS_HOLD=true
    # Opened for reading and writing first, since opening one end alone waits
    # for the other. 98 and 99 are out of the way of descriptors a caller uses.
    [ -z "$LCI_SLOT" ] || exec 99<>"$gate" 98<"$gate"
    # Job control gives the command a process group whose id is its pid. It is
    # on for the launch alone.
    set -m
    # The launched process sets up these redirections from left to right before
    # it becomes the command, so ss_input holds it back. It closes its writing
    # end first, or ss_input would never see the pipe close.
    "$@" 99>&- >"$log" 2>&1 <"$(ss_input)" 98<&- &
    SS_PID=$!
    set +m
    local pid=$SS_PID
    SS_GROUPS=$pid
    if [ -n "$LCI_SLOT" ]; then
        # The ps in there may outlive this script, so it gets no end of the pipe.
        (exec 98<&- 99>&-; echo "$pid"; lci_proc_start "$pid") > "$record"
        echo go >&99
        exec 98<&- 99>&-
    fi
    ss_release
    while kill -0 "$pid" 2>/dev/null; do
        [ $((n % 4)) -ne 0 ] || ss_follow
        n=$((n + 1))
        if [ $(($(date +%s) - start)) -ge "$limit" ]; then
            SS_TIMED_OUT=true
            break
        fi
        sleep 0.25
    done
    if [ "$SS_TIMED_OUT" = true ]; then
        suite_start_stop
        wait "$pid" 2>/dev/null
        SS_EXIT=124
    else
        wait "$pid" 2>/dev/null
        SS_EXIT=$? SS_ENDED=true
        ss_follow
        if [ -n "$SS_GROUPS" ]; then suite_start_stop; fi
    fi
    SS_PID="" SS_GROUPS=""
    # shellcheck disable=SC2034 # the caller reads it
    SS_SECS=$(($(date +%s) - start))
}
