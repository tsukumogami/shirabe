#!/usr/bin/env bash
# run-verification_test.sh -- the bounded verification runner and its verdict.
#
# Builds throwaway repositories whose verification map, committed on main,
# names small fixture commands, then runs run-verification.sh --start and
# check-verification.sh --verdict against them and asserts the verdict exit,
# the finding's rule_id, what was started (each fixture command records its
# argv to a file outside the repository), and that nothing a command started
# is left running.
#
# The runaway case is bounded on purpose: its command starts twelve sleeping
# children under a max_procs of 4, never an unbounded fork. Every fixture path
# lives under a mktemp directory whose name carries a unique marker, so the
# leak check (`pgrep -f <marker>`) and the cleanup can only ever see this
# run's processes.
#
# koto: the verdict records a settled result in koto context, so most cases
# run against a stand-in on PATH that logs the write. One case runs a real
# koto: a fixture template whose state runs --start as its default_action and
# --verdict as a poll: gate, ticked until it routes. It skips when koto is
# absent; CI's Linux leg installs koto, so it runs there.
#
# Usage: run-verification_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
unset SHIRABE_VERIFICATION_TEST_PAUSE

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
START="$SCRIPT_DIR/run-verification.sh"
VERDICT="$SCRIPT_DIR/check-verification.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
[ -x "$START" ] && [ -x "$VERDICT" ] || { echo "the scripts under test are missing or not executable" >&2; exit 2; }
REAL_KOTO=$(command -v koto 2>/dev/null || true)

MARK="rvtest$$x$RANDOM"
WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/$MARK.XXXXXX") || exit 2
WORKDIR=$(cd "$WORKDIR" && pwd -P)

# Stop only this run's processes: everything that could be left carries the
# marker in its command line, and the marker is unique to this run.
reap_ours() {
    command -v pgrep >/dev/null 2>&1 || return 0
    for p in $(pgrep -f "$MARK" 2>/dev/null); do
        [ "$p" = "$$" ] && continue
        kill -KILL "$p" 2>/dev/null
    done
    return 0
}
WATCH_PID=""
# watch_stop: end the watcher (see "how long --start may take").
watch_stop() {
    [ -n "$WATCH_PID" ] || return 0
    kill -KILL "$WATCH_PID" 2>/dev/null
    wait "$WATCH_PID" 2>/dev/null
    WATCH_PID=""
}
# A timed --start and its timer (timed_start), each a process group. The
# marker isn't in every command line of theirs.
START_PID=""
TIMER_PID=""
cleanup() {
    watch_stop
    [ -z "$TIMER_PID" ] || kill -KILL -- "-$TIMER_PID" 2>/dev/null
    [ -z "$START_PID" ] || kill -KILL -- "-$START_PID" 2>/dev/null
    reap_ours
    [ -n "${WORKDIR:-}" ] && chmod -R u+rwX "$WORKDIR" 2>/dev/null
    [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"
    return 0
}
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
export XDG_STATE_HOME="$WORKDIR/state"
# A fix round's switches, from whatever ran this suite, would change what the
# fix-round cases carry.
unset SHIRABE_VERIFY_FULL SHIRABE_VERIFY_BASE
mkdir -p "$HOME" "$WORKDIR/bin"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main

# The koto stand-in: `koto context add <s> <key> --from-file <f>` copies the
# file to $WORKDIR/kotostore/<s>/<key> and logs the call; `context exists`,
# `get` and `remove` test, print and delete that file (get exits 1 when it is
# absent), and `session list` prints $KOTO_STUB_STORE/sessions.json, or exits
# 9 when there is none (session-role.sh then answers child). Every call is
# logged to $KOTO_STUB_STORE/calls. KOTO_STUB_FAIL=<subcommand> makes that
# subcommand exit 7.
# `status` answers as koto does for a session in the store it reads.
# KOTO_STUB_LOCK=<path> also logs each call to $KOTO_STUB_STORE/lockcalls as
# `lock[<the path's symlink target>] <args>`, so a case can see which process
# held a lock at each call; KOTO_STUB_FAIL_KEY=<key> makes any `context` call
# on that key exit 7, after the first KOTO_STUB_FAIL_AFTER of them when that is
# set (they are counted in $KOTO_STUB_STORE/keycalls, which the case removes).
cat > "$WORKDIR/bin/koto" <<'EOF'
#!/bin/sh
echo "$*" >> "$KOTO_STUB_STORE/calls"
[ -n "${KOTO_STUB_FAIL-}" ] && [ "${2-}" = "$KOTO_STUB_FAIL" ] && exit 7
[ -n "${KOTO_STUB_LOCK-}" ] && printf 'lock[%s] %s\n' "$(readlink "$KOTO_STUB_LOCK" 2>/dev/null)" "$*" >> "$KOTO_STUB_STORE/lockcalls"
if [ -n "${KOTO_STUB_FAIL_KEY-}" ] && [ "${1-}" = context ] && [ "${4-}" = "$KOTO_STUB_FAIL_KEY" ]; then
    echo x >> "$KOTO_STUB_STORE/keycalls"
    [ "$(grep -c x "$KOTO_STUB_STORE/keycalls")" -le "${KOTO_STUB_FAIL_AFTER:-0}" ] || exit 7
fi
case "$1 ${2-}" in
    "context add")
        mkdir -p "$KOTO_STUB_STORE/$3"
        [ "${5-}" = --from-file ] && cp "$6" "$KOTO_STUB_STORE/$3/$4" || cat > "$KOTO_STUB_STORE/$3/$4"
        echo "add $3 $4" >> "$KOTO_STUB_STORE/log" ;;
    "context exists") [ -f "$KOTO_STUB_STORE/$3/$4" ] ;;
    "context get") [ -f "$KOTO_STUB_STORE/$3/$4" ] || exit 1; cat "$KOTO_STUB_STORE/$3/$4" ;;
    "context remove") rm -f "$KOTO_STUB_STORE/$3/$4"; echo "remove $3 $4" >> "$KOTO_STUB_STORE/log" ;;
    "status "*) echo '{}' ;;
    "session list") [ -f "$KOTO_STUB_STORE/sessions.json" ] || exit 9; cat "$KOTO_STUB_STORE/sessions.json" ;;
    *) exit 9 ;;
esac
EOF
chmod +x "$WORKDIR/bin/koto"
export KOTO_STUB_STORE="$WORKDIR/kotostore"
mkdir -p "$KOTO_STUB_STORE"
STUB_PATH="$WORKDIR/bin:$PATH"
export PATH="$STUB_PATH"

# Every finding the verdicts below print is logged and verified against the
# rule registry at the end.
# shellcheck source=../../../scripts/lib/rule-findings-testlib.sh
. "$SCRIPT_DIR/../../../scripts/lib/rule-findings-testlib.sh"
rf_test_setup "$WORKDIR"

# --- fixtures ------------------------------------------------------------------------

# mkrepo <name> <map json | NONE>: a repository on branch `work`, one commit
# past main, whose main carries the map and the fixture commands. Leaves the
# shell in the repository.
mkrepo() {
    local dir="$WORKDIR/r-$1"
    mkdir -p "$dir/bin" "$dir/src/x" "$dir/skills/a" "$dir/skills/b" "$dir/docs"
    cd "$dir" || exit 2
    git init -q -b main .
    cat > bin/rec.sh <<'EOF'
#!/bin/sh
rec=$1; shift
printf '%s\n' "$*" >> "$rec"
EOF
    printf '#!/bin/sh\nexit 3\n' > bin/fail.sh
    printf '#!/bin/sh\nsleep 30\n' > bin/slow.sh
    printf '#!/bin/sh\nsleep 30\n' > bin/child.sh
    printf '#!/bin/sh\nsleep "${NAP_SECS:-1}"\n' > bin/nap.sh
    cat > bin/forker.sh <<'EOF'
#!/bin/sh
here=$(dirname "$0")
n=0
while [ "$n" -lt 12 ]; do
    "$here/child.sh" &
    n=$((n + 1))
done
wait
EOF
    chmod +x bin/*.sh
    echo base > top.txt
    echo base > src/x/f.txt
    echo base > skills/a/f.txt
    echo base > skills/b/f.txt
    echo base > docs/d.md
    if [ "$2" != NONE ]; then
        mkdir -p .claude/shirabe-extensions
        printf '%s\n' "$2" > .claude/shirabe-extensions/verification-map.json
    fi
    git add -A && git commit -q -m init
    git checkout -q -b work
}

# change <path>...: append to each path and commit.
change() {
    local p
    for p in "$@"; do
        mkdir -p "$(dirname "$p")"
        echo "change $RANDOM" >> "$p"
    done
    git add -A && git commit -q -m "change $*"
}

# map <commands json> <entries json> [<default json>]
map() {
    if [ $# -ge 3 ]; then
        jq -cn --argjson c "$1" --argjson e "$2" --argjson d "$3" \
            '{schema: "shirabe-verification-map/v1", commands: $c, entries: $e, default: $d}'
    else
        jq -cn --argjson c "$1" --argjson e "$2" \
            '{schema: "shirabe-verification-map/v1", commands: $c, entries: $e}'
    fi
}

# rec <file> <label>: a command that records its argv to <file>.
rec() { jq -cn --arg f "$1" --arg l "$2" '{run: ["bin/rec.sh", $f, $l]}'; }

# --- how long --start may take ------------------------------------------------------
#
# --start must return without waiting for the commands it starts. That is
# checked by order (returns_first, below), not by time: one slow file operation
# inside --start takes as long as a short wait and can't be told from it. Time
# is used for three things:
#   the bound   a start past it says where its time went (explain_start) and is
#               repeated once (late_again). Late both times, it fails: a delay
#               built into --start comes back, a stall of the machine rarely. A
#               delay that comes only now and then passes: no time tells it
#               from a stall.
#   the share   more than half of the suite's starts past their bounds fail it
#               at the end (mostly_late). The repeat stops before --start
#               releases its supervisor, so it can't see a delay after that.
#               Every start that launches takes those few lines, and most
#               starts here launch (171 of 201 when this was written), so a
#               delay there makes most of them late.
#               The gate case, which goes past the release, is held to the
#               bound too, and repeated whole when it is late.
#   the limit   START_LIMIT_MS. A start still running then is stopped, with
#               its supervisor, and fails.
#
# The bound is measured against a reference workload timed just before each
# start, in the same repository, since a fixed one would only measure host load:
# --locate, which is the same script's startup and resolve, then the git and
# jq calls --start makes after it (status, ls-tree, show, diff, and the map's
# jq passes). That is about the same number of git and jq processes --start
# runs, so load slows both alike. --start may take START_MULT times the
# reference, never less than START_FLOOR_MS, which keeps a quiet host's check
# as loose as the two seconds it replaced, and never more than
# START_CEILING_MS, half the limit, so that a start which hangs is listed well
# before it is stopped. On a machine that slow, a start between the two is late,
# which alone fails nothing.
START_MULT=4
START_FLOOR_MS=2000
START_CEILING_MS=15000
START_LIMIT_MS=30000

# A millisecond clock. bash 3.2 has no EPOCHREALTIME and macOS `date` has no
# %N, so python3 is used when it is there -- both CI legs have it -- and whole
# seconds otherwise, which the floor absorbs. python3's monotonic clock is the
# same for every process and doesn't move when the time of day is set; `date`
# does.
PY=$(command -v python3 2>/dev/null || true)
now_ms() {
    if [ -n "$PY" ]; then
        "$PY" -c 'import time; print(int(time.monotonic()*1000))'
    else
        printf '%s\n' "$(( $(date +%s) * 1000 ))"
    fi
}

# reference_work <session>: the reference workload, run in the current
# repository. Read-only: it starts nothing and writes no state.
reference_work() {
    local mb mp=.claude/shirabe-extensions/verification-map.json json
    mb=$("$START" --locate --session "$1" 2>/dev/null | sed -n 2p)
    [ -n "$mb" ] || mb=HEAD
    git status --porcelain --untracked-files=no >/dev/null 2>&1
    git ls-tree "$mb" -- "$mp" >/dev/null 2>&1
    json=$(git show "$mb:$mp" 2>/dev/null) || json='{}'
    git diff --name-only -z "$mb..HEAD" 2>/dev/null | jq -Rs 'split("\u0000")' >/dev/null 2>&1
    printf '%s' "$json" | jq -se 'length == 1' >/dev/null 2>&1
    printf '%s' "$json" | jq -c '.commands // {} | to_entries' >/dev/null 2>&1
    printf '%s' "$json" | jq -r '.error // empty' >/dev/null 2>&1
    printf '%s' "$json" | jq '.entries // [] | length' >/dev/null 2>&1
    printf '%s' "$json" | jq -r '.default // [] | join(", ")' >/dev/null 2>&1
    jq -cn --arg mb "$mb" --argjson sel "$json" '{merge_base: $mb, sel: $sel}' >/dev/null 2>&1
    # --start's stale-record step asks koto whether the session holds one.
    koto context exists "$1" hosted_of_record >/dev/null 2>&1
    # With none, it asks whose store the session belongs to.
    koto status "$1" 2>/dev/null | jq -r '.store // empty' >/dev/null 2>&1
    return 0
}

# start_bound_ms <reference ms>: how long --start may take before it has to say
# why.
start_bound_ms() {
    local b=$(( START_MULT * $1 ))
    [ "$b" -ge "$START_FLOOR_MS" ] || b=$START_FLOOR_MS
    [ "$b" -le "$START_CEILING_MS" ] || b=$START_CEILING_MS
    printf '%s\n' "$b"
}

# The watcher: one process for the whole suite that looks on while --start is
# timed, so that a start past its bound can say why. It wakes every 100ms and
# keeps two facts, in $WORKDIR:
#   ticks.log  the times it was not run for more than half a second, as
#              `<from ms> <to ms>`. It waits for nothing but its own sleep, so
#              such a gap is the machine's.
#   at-limit   the processes of this suite when a timed start passed its
#              bound: the start's t0 on the first line, then one line each.
# timed_start writes `window` (t0, the time the bound passes, and the pid of its
# own timer, which is left out of the list) and empties it after. The watcher
# removes `ask` when it sees it, which tells explain_start that every gap before
# then is written down. A case writes seconds to `stall` to have the watcher miss
# that long, as it does on a machine that stands still. It ends when this suite
# is gone, killed or not. Its command line does
# not carry the marker, so the leak check below doesn't count it.
WATCH_PY='
import os, subprocess, time
d, suite = os.environ["WATCH_DIR"], int(os.environ["WATCH_SUITE"])
os.chdir(d)

def now():
    return int(time.monotonic() * 1000)

def read(name):
    try:
        with open(name) as f:
            return f.read().split()
    except OSError:
        return []

def processes(skip):
    out = subprocess.run(["ps", "-A", "-ww", "-o", "pid=", "-o", "ppid=", "-o", "stat=", "-o", "command="],
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout.decode("utf-8", "replace")
    procs = [l.split(None, 3) for l in out.splitlines()]
    ours = {f[0] for f in procs if len(f) == 4 and d in f[3]}
    procs = [f for f in procs if len(f) == 4 and int(f[0]) not in (os.getpid(), suite)
             and int(f[1]) != os.getpid() and f[0] not in skip and f[1] not in skip]
    lines, shown = [], set()
    def under(pid, depth):
        for f in procs:
            if f[1] == pid and f[0] not in shown:
                shown.add(f[0])
                lines.append("%s%s  %s" % ("  " * depth, f[2], f[3].replace(d + "/", "")[:200]))
                under(f[0], depth + 1)
    under(str(suite), 0)
    # A supervisor whose --start is gone is no longer under this suite.
    for f in procs:
        if f[0] not in shown and f[0] in ours:
            shown.add(f[0])
            lines.append("(detached) %s  %s" % (f[2], f[3].replace(d + "/", "")[:200]))
            under(f[0], 1)
    return lines

last, seen = now(), None
while os.getppid() == suite:
    stall = read("stall")
    time.sleep(float(stall[0]) if stall else 0.1)
    t = now()
    try:
        if t - last > 500:
            with open("ticks.log", "a") as f:
                f.write("%d %d\n" % (last, t))
        win = read("window")
        if len(win) >= 2 and win != seen and t > int(win[1]):
            seen = win
            with open("at-limit.new", "w") as f:
                f.write("\n".join([win[0]] + processes(win[2:])) + "\n")
            os.rename("at-limit.new", "at-limit")
        if os.path.exists("ask"):
            os.remove("ask")
        # Last, so that the case waiting on it finds all of this done.
        if stall:
            os.remove("stall")
    except OSError:
        pass
    # Only the sleep is measured: a slow ps above is no pause.
    last = now()
'
: > "$WORKDIR/window"
: > "$WORKDIR/ticks.log"
if [ -n "$PY" ]; then
    WATCH_DIR="$WORKDIR" WATCH_SUITE=$$ "$PY" -I -c "$WATCH_PY" >/dev/null 2>&1 &
    WATCH_PID=$!
fi

# paused_ms <from> <to> <ticks file>: how much of that time its gaps cover.
paused_ms() {
    awk -v a="$1" -v b="$2" '{ s = $1 > a ? $1 : a; e = $2 < b ? $2 : b; if (e > s) t += e - s }
        END { printf "%d\n", t }' "$3"
}

# reads_as <start ms> <paused ms> <bound ms>: `pause` when the start would have
# been within its bound without the time the machine stood still, `wait` when
# it would not.
reads_as() {
    if [ $(($1 - $2)) -le "$3" ]; then echo pause; else echo wait; fi
}

# explain_start: where the time of the last timed start went, for one past its
# bound. Sets PAUSED_MS, empty when nothing was watching.
explain_start() {
    local n=0
    PAUSED_MS=""
    : > "$WORKDIR/ask"
    while [ -n "$WATCH_PID" ] && [ -e "$WORKDIR/ask" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    if [ -e "$WORKDIR/ask" ]; then
        echo "  where the time went is not known: no watcher answered (it needs python3)"
        return 0
    fi
    PAUSED_MS=$(paused_ms "$START_T0" "$((START_T0 + START_MS))" "$WORKDIR/ticks.log")
    if [ "$(reads_as "$START_MS" "$PAUSED_MS" "$BOUND_MS")" = pause ]; then
        echo "  reads as a pause of the machine: the watcher beside --start was not run either for ${PAUSED_MS}ms of the ${START_MS}ms"
    else
        echo "  does not read as a pause of the machine: the watcher beside --start missed only ${PAUSED_MS}ms of the ${START_MS}ms"
    fi
    if [ "$(sed -n 1p "$WORKDIR/at-limit" 2>/dev/null)" = "$START_T0" ] && [ -n "$(sed 1d "$WORKDIR/at-limit")" ]; then
        echo "  this suite's processes as the bound passed (state, command):"
        sed '1d; s/^/    /' "$WORKDIR/at-limit"
        echo "  a slow disk, a starved process and a wait inside --start can look alike here: the innermost process is where to look"
    else
        echo "  --start ended before the watcher could list its processes"
    fi
}

# A pipe nobody writes to, on descriptor 9: a read from it with a time limit waits
# without a sleep. It is opened to write as well, since opening it only to read
# would block. Its name goes at once, since macOS's grep -r blocks on a pipe.
mkfifo "$WORKDIR/silent" && exec 9<>"$WORKDIR/silent" && rm -f "$WORKDIR/silent" || exit 2

# stop_after <ms> <pid> <file> <start>: a timer, in a process group of its own.
# Once <ms> have passed since <start>, a now_ms reading, it creates <file> and
# kills the process group <pid>. Sets TIMER_PID. It needs no python3.
#
# A sleep that has ended doesn't show that its time has passed: it may have been
# stopped, or never have started. So the timer reads the clock after each sleep
# and sleeps again for what is left. Without python3 the clock can be set
# meanwhile. So it sleeps for five seconds at most and counts no more than it
# meant to sleep, and never less than nothing: a clock set back adds at most one
# such sleep to the limit, and one set forward takes off at most one, and only
# when that sleep was cut short too. A clock that can't be read would leave a
# hang without a limit, so a sleep that succeeded then counts as slept. After one
# that failed, the timer waits a second on that silent pipe, so that it
# doesn't run without a pause, and without a clock that second counts too.
stop_after() {
    set -m
    (
        last=$4
        passed=0
        while [ "$passed" -lt "$1" ]; do
            step=$(($1 - passed))
            [ "$step" -le 5000 ] || step=5000
            if sleep "$((step / 1000)).$(printf '%03d' "$((step % 1000))")"; then
                slept=$step
            else
                read -r -t 1 _ <&9
                slept=1000
            fi
            now=$(now_ms)
            [ -n "$now" ] || now=$((last + slept))
            took=$((now - last))
            last=$now
            [ "$took" -ge 0 ] || took=0
            [ "$took" -le "$step" ] || took=$step
            passed=$((passed + took))
        done
        : > "$3"
        kill -KILL -- "-$2"
    ) </dev/null >/dev/null 2>&1 &
    TIMER_PID=$!
    set +m
}

# timer_stop: end that timer, and its sleep with it.
timer_stop() {
    kill -KILL -- "-$TIMER_PID" 2>/dev/null
    wait "$TIMER_PID" 2>/dev/null
    TIMER_PID=""
}

# time_reference <session>: time the reference workload. Sets REF_MS and
# BOUND_MS, the bound it gives.
time_reference() {
    local t0
    t0=$(now_ms)
    reference_work "$1"
    REF_MS=$(($(now_ms) - t0))
    BOUND_MS=$(start_bound_ms "$REF_MS")
}

# timed_start <launcher> <session>: time the reference, then the launcher's
# --start, whose output goes to the file START_OUT. Sets START_RC, REF_MS,
# START_MS and BOUND_MS, and START_HUNG to 1
# when the start was still running at START_LIMIT_MS and was stopped, else 0.
# START_T0, when --start began, is for explain_start. The launcher gets its own
# process group, as koto gives it, so that a stop reaches whatever it waits on.
START_OUT="$WORKDIR/start.out"
timed_start() {
    local t0 t1
    time_reference "$2"
    rm -f "$WORKDIR/hung"
    t0=$(now_ms)
    START_T0=$t0
    set -m
    START_BOUND_MS=$BOUND_MS "$1" --start --session "$2" </dev/null >"$START_OUT" 2>&1 &
    START_PID=$!
    set +m
    stop_after "$START_LIMIT_MS" "$START_PID" "$WORKDIR/hung" "$t0"
    printf '%s %s %s\n' "$t0" "$((t0 + BOUND_MS))" "$TIMER_PID" > "$WORKDIR/window"
    wait "$START_PID" 2>/dev/null
    START_RC=$?
    START_PID=""
    t1=$(now_ms)
    timer_stop
    : > "$WORKDIR/window"
    START_MS=$((t1 - t0))
    START_HUNG=0
    [ ! -e "$WORKDIR/hung" ] || START_HUNG=1
}

# end_supervisor <session>: end the supervisor of the current head, which ends
# its command first (its TERM trap). It has a group of its own, so stopping
# --start leaves it running. Its lock is a symlink whose target is its pid. Only
# a pid that is a supervisor of this suite's is signalled.
end_supervisor() {
    local sup n=0
    sup=$(readlink "$XDG_STATE_HOME/shirabe/verification/$1/$(git rev-parse HEAD)/lock" 2>/dev/null)
    case "$sup" in ''|*[!0-9]*) return 0 ;; esac
    case "$(ps -ww -p "$sup" -o command= 2>/dev/null)" in *"--supervise $WORKDIR/"*) ;; *) return 0 ;; esac
    kill -TERM "$sup" 2>/dev/null
    while kill -0 "$sup" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    kill -KILL "$sup" 2>/dev/null
    return 0
}

# again.sh --start --session <session>: the launcher in $AGAIN_START, stopped
# where it holds its supervisor (the test hook's point `held`). The supervisor
# then reads end of file and runs nothing. A --start that launches nothing
# just ends, and its exit is this one's.
AGAIN="$WORKDIR/again.sh"
cat > "$AGAIN" <<'EOF'
#!/usr/bin/env bash
"$AGAIN_START" "$@" &
while [ ! -e "$SHIRABE_VERIFICATION_TEST_PAUSE/held.reached" ]; do
    kill -0 $! 2>/dev/null || { wait $!; exit $?; }
    sleep 0.05
done
kill -KILL $! 2>/dev/null
exit 0
EOF
chmod +x "$AGAIN"

# late_again <session>: repeat the last start from the state it found (`start`
# kept a copy), under the same session name, up to where it would release its
# supervisor, so that no command runs twice. True when it is late again, or when
# it fails, since a repeat that breaks off early shows nothing. Prints what it
# saw.
late_again() (
    export XDG_STATE_HOME="$WORKDIR/before/state" KOTO_STUB_STORE="$WORKDIR/before/kotostore"
    export AGAIN_START=$START SHIRABE_VERIFICATION_TEST_PAUSE="$WORKDIR/before"
    START_OUT="$WORKDIR/again.out" # start.out stays what the first one said
    : > "$WORKDIR/before/held.wait"
    timed_start "$AGAIN" "$1"
    echo "  repeated from the same state, up to the release of its supervisor: ${START_MS}ms, bound ${BOUND_MS}ms (reference ${REF_MS}ms)"
    [ "$START_RC" -eq 0 ] || { echo "  the repeat exited $START_RC: $(cat "$START_OUT")"; exit 0; }
    [ "$START_MS" -gt "$BOUND_MS" ]
)

# mostly_late <late> <all>: true when more than half of the starts were late.
mostly_late() { [ $(($1 * 2)) -gt "$2" ]; }

# start <session>: run --start and assert that it returned, and that it isn't
# late twice. A late one is counted in STARTS_LATE, of STARTS_ALL. One that had
# to be stopped ends the suite, since each later one could take as long.
STARTS_ALL=0
STARTS_LATE=0
start() {
    local first
    rm -rf "$WORKDIR/before"
    mkdir -p "$WORKDIR/before" "$XDG_STATE_HOME"
    # All of it, not only this session's: a --start in a fix round reads the state
    # of the session it follows. A supervisor may be writing beside this; what it
    # removes meanwhile is no loss.
    cp -Rp "$XDG_STATE_HOME" "$WORKDIR/before/state" 2>/dev/null
    cp -Rp "$KOTO_STUB_STORE" "$WORKDIR/before/kotostore" 2>/dev/null
    timed_start "$START" "$1"
    STARTS_ALL=$((STARTS_ALL + 1))
    if [ "$START_HUNG" -eq 1 ]; then
        fail "$1: --start had not returned after ${START_MS}ms and was stopped, past its limit of ${START_LIMIT_MS}ms (reference ${REF_MS}ms)"
        explain_start
        end_supervisor "$1"
        echo "run-verification_test: $PASS_COUNT passed, $FAIL_COUNT failed, the rest not run: --start hangs"
        exit 1
    fi
    [ "$START_RC" -eq 0 ] || fail "$1: --start exited $START_RC: $(cat "$WORKDIR/start.out")"
    if [ "$START_MS" -le "$BOUND_MS" ]; then
        pass "$1: --start returned in ${START_MS}ms, within its bound of ${BOUND_MS}ms (reference ${REF_MS}ms)"
        return 0
    fi
    STARTS_LATE=$((STARTS_LATE + 1))
    first="${START_MS}ms, past its bound of ${BOUND_MS}ms (reference ${REF_MS}ms)"
    explain_start > "$WORKDIR/late.out"
    if late_again "$1" >> "$WORKDIR/late.out"; then
        fail "$1: --start took $first, and was late again when repeated"
    else
        pass "$1: --start returned late, once: $first"
    fi
    cat "$WORKDIR/late.out"
}

# --- --start returns before its commands end ------------------------------------------
#
# What --start must do, checked by order instead of by time: the
# command can't end until this suite opens its gate, and the gate stays shut
# until --start has returned. A slow machine makes that late, never wrong.

# gate.sh <record> <gate> <suite pid> [<command>...]: record the start, wait
# until <gate> exists, then run the command, if any. It has no time limit of
# its own; without the gate it ends only when the suite is gone.
GATE_CMD="$WORKDIR/gate.sh"
cat > "$GATE_CMD" <<'EOF'
#!/bin/sh
printf 'started\n' >> "$1"
while [ ! -e "$2" ]; do
    kill -0 "$3" 2>/dev/null || exit 1
    sleep 0.1
done
shift 3
[ $# -eq 0 ] || exec "$@"
EOF
chmod +x "$GATE_CMD"

# gate_map <record> <gate>: a map whose one command waits at the gate.
gate_map() {
    map "$(jq -cn --arg c "$GATE_CMD" --arg r "$1" --arg g "$2" --arg p "$$" \
        '{gate: {run: [$c, $r, $g, $p], timeout_secs: 600}}')" '[]' '["gate"]'
}

# returns_first <launcher> <session> <gate> <limit ms>: run the launcher's
# --start with the gate shut, and open it once --start has returned or the
# limit has passed. True when it returned first. The limit only ends a hang:
# a launcher that waits for the command can't return before the gate opens,
# whatever the limit is. --start is read through a pipe, as koto reads it, so
# a command that keeps its output open holds it too. A launcher that still
# isn't back START_LIMIT_MS after the gate opened waits for something else, and
# is stopped with its supervisor. Sets RF_RC, its exit, or `stopped`, and RF_MS,
# how long it took to come back, or to be given up on, with BOUND_MS, the bound
# a reference timed just before gives it.
returns_first() {
    local t0 pid first=1 back="$WORKDIR/back-$2"
    time_reference "$2"
    set -m
    {
        START_BOUND_MS=0 "$1" --start --session "$2" 2>&1 | cat > "$WORKDIR/start.out"
        echo "${PIPESTATUS[0]}" > "$back.new"
        mv "$back.new" "$back"
    } </dev/null &
    pid=$!
    set +m
    t0=$(now_ms)
    while [ ! -e "$back" ] && [ $(($(now_ms) - t0)) -lt "$4" ]; do sleep 0.05; done
    [ -e "$back" ] && first=0
    RF_MS=$(($(now_ms) - t0))
    : > "$3"
    # That it was stopped shows in the missing $back; the timer's file isn't read.
    stop_after "$START_LIMIT_MS" "$pid" "$WORKDIR/hung" "$(now_ms)"
    wait "$pid" 2>/dev/null
    timer_stop
    RF_RC=stopped
    if [ -e "$back" ]; then RF_RC=$(cat "$back"); else end_supervisor "$2"; fi
    return "$first"
}

# verdict <session>: one --verdict run; sets RC and OUT.
verdict() {
    OUT=$("$VERDICT" --verdict --session "$1" 2>"$WORKDIR/verdict.err")
    RC=$?
}

# same_laddered_verdict <label> <session>: --verdict with the escalation
# ladder's context (a session log where koto recorded verification_verdict
# failing once on verification/command-failed) exits and prints on standard
# output exactly what it does without, and adds no ::shirabe- line to stderr
# when it printed no finding.
same_laddered_verdict() {
    local plain_out plain_rc log="$WORKDIR/ladder-same.jsonl"
    verdict "$2"; plain_out=$OUT; plain_rc=$RC
    rf_test_ladder_log "$log" verification verification_verdict verification/command-failed 1
    OUT=$(SHIRABE_GATE_LOG="$log" SHIRABE_GATE_NAME=verification_verdict \
        SHIRABE_GATE_EXITS="pr_creation:pr_status finalization:finalization_status pr_precheck:precheck_status" \
        "$VERDICT" --verdict --session "$2" 2>"$WORKDIR/verdict.err")
    RC=$?
    if [ "$RC" -eq "$plain_rc" ] && [ "$OUT" = "$plain_out" ] \
        && { case "$OUT" in *::koto-finding::*) true ;; *) ! grep -q '^::shirabe-' "$WORKDIR/verdict.err" ;; esac; }; then
        pass "$1: exits and prints the same with the ladder's context"
    else
        fail "$1: differs with the ladder's context: rc $RC vs $plain_rc, stderr $(cat "$WORKDIR/verdict.err")"
    fi
}

# settle <session>: --verdict until it stops saying pending, for at most 40s.
settle() {
    local n=0
    while :; do
        verdict "$1"
        [ "$RC" -ne 75 ] && return 0
        n=$((n + 1))
        [ "$n" -ge 160 ] && return 0
        sleep 0.25
    done
}

expect_rc() {
    if [ "$RC" -eq "$2" ]; then pass "$1: verdict exit $2"
    else fail "$1: verdict exit $RC, expected $2 (stderr: $(cat "$WORKDIR/verdict.err"); out: $OUT)"; fi
}

# expect_rule <label> <rule_id>: a finding with that rule_id, and every finding
# line parses as koto's finding shape.
expect_rule() {
    local line bad=0 found=0
    while IFS= read -r line; do
        case "$line" in
            ::koto-finding::*)
                printf '%s' "${line#::koto-finding::}" | jq -e '.rule_id and .level and .message and .rule_ref' >/dev/null 2>&1 || bad=1
                [ "$(printf '%s' "${line#::koto-finding::}" | jq -r .rule_id 2>/dev/null)" = "$2" ] && found=1 ;;
        esac
    done <<EOF
$OUT
EOF
    [ "$found" -eq 1 ] && pass "$1: finding $2" || fail "$1: no $2 finding in [$OUT]"
    [ "$bad" -eq 0 ] && pass "$1: every finding parses as koto's finding shape" || fail "$1: a finding line does not parse: [$OUT]"
}

expect_no_finding() {
    case "$OUT" in *::koto-finding::*) fail "$1: unexpected finding [$OUT]" ;; *) pass "$1: no finding" ;; esac
}

result_of() { sed -n 3p <<EOF
$("$START" --locate --session "$1")
EOF
}

# expect_record <label> <session> <command id> <jq condition>: the result's
# record for <command id> (the first, for an each command) meets <condition>.
expect_record() {
    local res
    res=$(result_of "$2")
    if jq -e --arg id "$3" "[.commands[] | select(.id == \$id)][0] | $4" "$res" >/dev/null 2>&1; then
        pass "$1: the $3 record has $4"
    else
        fail "$1: the $3 record fails $4: $(jq -c --arg id "$3" '[.commands[] | select(.id == $id)][0]' "$res" 2>&1 | head -c 600)"
    fi
}

group_alive() {
    ps -A -o pgid= 2>/dev/null | awk -v g="$1" '$1 == g { c++ } END { print c + 0 }'
}

# --- verdicts ---------------------------------------------------------------------------

echo "--- pass, pending, an older head"
mkrepo pass "$(map "{\"ok\": $(rec "$WORKDIR/pass.rec" ok)}" '[]' '["ok"]')"
change top.txt
verdict s-pass
expect_rc "no result yet and no run in flight" 6
"$START" --in-flight --session s-pass >/dev/null 2>&1
[ $? -eq 1 ] && pass "--in-flight: no supervisor for this head exits 1" \
    || fail "--in-flight with no supervisor did not exit 1"
start s-pass
settle s-pass
expect_rc "every command passes" 0
expect_no_finding "a pass"
expect_record "a pass" s-pass ok '.outcome == "passed" and .suites == null'
same_laddered_verdict "a pass, laddered" s-pass
[ -f "$KOTO_STUB_STORE/s-pass/verification_results.json" ] \
    && pass "a settled verdict records verification_results.json in koto context" \
    || fail "verification_results.json was not recorded"
change top.txt
verdict s-pass
expect_rc "a result for an older head only, no run in flight" 6

# --launch: the action counts each launch attempt per head, before --start. An
# attempt whose --start never releases a supervisor (a failing launcher) is
# simulated by a --launch with no --start after it. At the cap of 3, --launch
# counts nothing and exits 1, the action starts nothing, and the verdict is 7;
# a released supervisor clears the count, and a new head starts at 0.
launch() {
    "$START" "${2:---launch}" --session "$1" >/dev/null 2>"$WORKDIR/launch.err"
    RC=$?
}
LC="$(dirname "$("$START" --locate --session s-pass | sed -n 3p)")/launches"
launch s-pass
expect_rc "launch: a first attempt at the head is counted" 0
[ "$(grep -c . "$LC" 2>/dev/null)" = 1 ] && pass "launch: the count, in the head's directory, is 1" \
    || fail "launch: the count at $LC is [$(cat "$LC" 2>&1)], want one line"
verdict s-pass
expect_rc "launch: under the cap, no result and nothing in flight is still 6" 6
launch s-pass
launch s-pass
expect_rc "launch: the third attempt is counted" 0
launch s-pass
expect_rc "launch: at the cap, --launch exits 1 so the action starts nothing" 1
[ "$(grep -c . "$LC")" = 3 ] && pass "launch: at the cap the count stays at 3" \
    || fail "launch: the count at the cap is $(grep -c . "$LC"), want 3"
launch s-pass --launch-check
expect_rc "launch: --launch-check reads the cap without counting" 1
verdict s-pass
expect_rc "launch: at the cap the verdict is 7 (the launcher is failing)" 7
grep -q "launched no supervisor" "$WORKDIR/verdict.err" \
    && pass "launch: 7 says the launcher is failing on stderr" \
    || fail "launch: 7's stderr is [$(cat "$WORKDIR/verdict.err")]"
verdict s-pass
expect_rc "launch: reading the verdict again counts nothing and stays 7" 7
start s-pass
[ ! -e "$LC" ] && pass "launch: --start clears the count once it releases a supervisor" \
    || fail "launch: $LC is still there after --start released a supervisor"
settle s-pass
expect_rc "launch: the released run settles as usual" 0
change top.txt
launch s-pass --launch-check
expect_rc "launch: a new head starts its own count at 0" 0
verdict s-pass
expect_rc "launch: a new head with nothing launched is 6" 6

echo "--- a failing command"
mkrepo fail "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-fail
settle s-fail
expect_rc "a failing command" 1
expect_rule "a failing command" verification/command-failed
REF=$(printf '%s\n' "$OUT" | sed -n 's/^::koto-finding:://p' | jq -r 'select(.rule_id == "verification/command-failed") | .rule_ref')
REF=${REF%%$'\n'*}
WANT_RANGE=$(rf_test_expected_range verification/command-failed)
[ "${REF%@*}" = "$WANT_RANGE" ] && pass "a failing command: verification/command-failed's range is $WANT_RANGE, found from its anchors with grep" \
    || fail "a failing command: range [${REF%@*}], want [$WANT_RANGE]"
# The escalation ladder: koto already recorded the verdict gate failing once on
# the rule, so the template's context releases its text, adds its full delivery
# marker on stdout, and changes nothing else.
PLAIN_OUT=$OUT; PLAIN_RC=$RC
LADDER_LOG="$WORKDIR/ladder.jsonl"
rf_test_ladder_log "$LADDER_LOG" verification verification_verdict verification/command-failed 1
OUT=$(SHIRABE_GATE_LOG="$LADDER_LOG" SHIRABE_GATE_NAME=verification_verdict \
    SHIRABE_GATE_EXITS="pr_creation:pr_status finalization:finalization_status pr_precheck:precheck_status" \
    "$VERDICT" --verdict --session s-fail 2>"$WORKDIR/verdict.err")
RC=$?
WANT_OUT="$PLAIN_OUT
::koto-rule-delivered::{\"rule_id\":\"verification/command-failed\",\"extent\":\"full\",\"delivery\":\"printed\"}"
if [ "$RC" -eq "$PLAIN_RC" ] && [ "$OUT" = "$WANT_OUT" ] \
    && [ "$(grep -c '^::shirabe-rule::{"rule_id":"verification/command-failed"' "$WORKDIR/verdict.err")" -eq 1 ] \
    && ! grep -q '^::shirabe-check-exit::' "$WORKDIR/verdict.err"; then
    pass "a failing command, laddered: a second failure releases the rule's text and changes nothing else"
else
    fail "a failing command, laddered: rc $RC, stderr $(cat "$WORKDIR/verdict.err")"
fi
rf_test_refusals "--verdict" skills/work-on/scripts/check-verification.sh verification/command-failed --verdict --session s-fail

# The same result against plugin copies with verification/command-failed at
# each stage: its finding prints at the stage's level, and only at block does
# it route the run back (1).
# check-verification.sh sources verification-route.sh, which runs
# session-role.sh, so a stage copy carries both.
VERDICT_PATHS="skills/work-on/scripts/check-verification.sh skills/work-on/scripts/run-verification.sh skills/work-on/scripts/verification-eligibility.sh skills/work-on/scripts/verification-route.sh skills/work-on/scripts/session-role.sh"
verdict_in_copy() { # <copy>
    cd "$WORKDIR/r-fail" && "$1/skills/work-on/scripts/check-verification.sh" --verdict --session s-fail
}
# shellcheck disable=SC2086 # the two paths, split on purpose
rf_test_stages "--verdict" verification/command-failed 1 "" verdict_in_copy $VERDICT_PATHS

echo "--- a command that forks past max_procs"
mkrepo fork "$(map '{"forker": {"run": ["bin/forker.sh"], "max_procs": 4}}' '[]' '["forker"]')"
change top.txt
start s-fork
settle s-fork
expect_rc "forking past max_procs" 4
expect_rule "forking past max_procs" verification/runaway
expect_record "a runaway" s-fork forker '.runaway == true and .outcome == "failed"'
PGID=$(jq -r '.commands[0].pgid' "$(result_of s-fork)")
case "$PGID" in
    ''|null) fail "the runaway result records no process group" ;;
    *) [ "$(group_alive "$PGID")" -eq 0 ] && pass "no process of the runaway's group ($PGID) is alive" \
           || fail "the runaway's group $PGID still has $(group_alive "$PGID") processes" ;;
esac

echo "--- a command past its timeout_secs"
mkrepo slow "$(map '{"slow": {"run": ["bin/slow.sh"], "timeout_secs": 1}}' '[]' '["slow"]')"
change top.txt
start s-slow
settle s-slow
expect_rc "past timeout_secs" 4
expect_rule "past timeout_secs" verification/timed-out
expect_record "stopped at its limit with no summary" s-slow slow \
    '.timed_out == true and .outcome == "timed-out-limit" and .suites == null'
PGID=$(jq -r '.commands[0].pgid' "$(result_of s-slow)")
[ "$(group_alive "$PGID")" -eq 0 ] && pass "no process of the timed-out group is alive" \
    || fail "the timed-out group $PGID is still alive"

echo "--- a run past its total budget"
# Two commands, each well inside its own timeout_secs, under a 5-second budget
# for the whole run: the first is stopped at the budget, the second never starts.
# The budget's clock starts with the supervisor, so its setup before the first
# command counts against it; 5 seconds leaves a loaded host room for that and
# is still far short of bin/slow.sh's 30-second sleep. The time the case checks
# is the supervisor's own record of the stopped command, not this harness's
# wall clock, which also counts starting the supervisor and settling (#1063).
mkrepo budget "$(map '{"a": {"run": ["bin/slow.sh"], "timeout_secs": 60}, "b": {"run": ["bin/slow.sh"], "timeout_secs": 60}}' '[]' '["a", "b"]')"
change top.txt
BUDGET_S=5
SHIRABE_VERIFICATION_BUDGET_SECS=$BUDGET_S start s-budget
settle s-budget
expect_rc "past the total budget" 4
expect_rule "past the total budget" verification/timed-out
BRES=$(result_of s-budget)
if jq -e '.status == "timed-out" and (.commands | length) == 1 and .commands[0].timed_out == true
          and (.detail | test("not started: b"))' "$BRES" >/dev/null 2>&1; then
    pass "the budget stops the running command and starts no other (status timed-out)"
else
    fail "the budget result is wrong: $(head -c 400 "$BRES" 2>&1)"
fi
# A stop at the budget lands a poll after it, plus the 1-second grace between
# TERM and KILL. 20 seconds leaves a loaded host 15 seconds for that and still
# fails a command stopped late or left to bin/slow.sh's own 30-second end.
BDUR=$(jq -r '.commands[0].duration_secs' "$BRES" 2>/dev/null)
case "$BDUR" in
    ''|*[!0-9]*) fail "the budget result records no duration for the stopped command: [$BDUR]" ;;
    *) [ "$BDUR" -lt 20 ] && pass "the command was stopped at the budget (${BDUR}s), not at bin/slow.sh's own 30s end" \
           || fail "the stopped command ran ${BDUR}s under a ${BUDGET_S}-second budget" ;;
esac
PGID=$(jq -r '.commands[0].pgid' "$BRES")
[ "$(group_alive "$PGID")" -eq 0 ] && pass "no process of the group stopped at the budget is alive" \
    || fail "the group $PGID stopped at the budget is still alive"

echo "--- a supervisor stopped by TERM"
# The command runs in its own process group, so a TERM to the supervisor never
# reaches it: the supervisor has to stop the group itself before it exits. The
# command records its pid, which is its group's id, and starts a child sleep,
# so the group holds two processes when the TERM lands.
HELD_CMD=$(jq -cn --arg f "$WORKDIR/held.pid" '{held: {run: ["bin/held.sh", $f], timeout_secs: 60}}')
mkrepo stopped "$(map "$HELD_CMD" '[]' '["held"]')"
printf '#!/bin/sh\necho $$ > "$1"\nsleep 30 &\nwait\n' > bin/held.sh
chmod +x bin/held.sh
change top.txt
start s-stopped
n=0
while [ ! -s "$WORKDIR/held.pid" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
HELD=$(cat "$WORKDIR/held.pid" 2>/dev/null)
SRES=$(result_of s-stopped)
SUP=$(readlink "$(dirname "$SRES")/lock" 2>/dev/null)
if [ -n "$HELD" ] && [ -n "$SUP" ] && [ "$(group_alive "$HELD")" -ge 2 ]; then
    kill -TERM "$SUP"
    n=0
    while kill -0 "$SUP" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    jq -e '.status == "supervisor-error"' "$SRES" >/dev/null 2>&1 \
        && pass "a supervisor stopped by TERM still writes a result (supervisor-error)" \
        || fail "a supervisor stopped by TERM wrote no supervisor-error result: $(head -c 300 "$SRES" 2>&1)"
    [ "$(group_alive "$HELD")" -eq 0 ] && pass "a supervisor stopped by TERM stops the running command's group" \
        || fail "a supervisor stopped by TERM left the command's group $HELD running"
    kill -KILL -- "-$HELD" 2>/dev/null
else
    fail "the held command never started (pid [$HELD], supervisor [$SUP])"
fi

echo "--- a stopped supervisor's result holds the gate"
# The TERM above is what a memory guard does to a suite mid-run. Its result
# says nothing about the change, so the verdict holds (2) instead of routing it
# as a failure (4) that would end the run: no finding, nothing recorded in koto
# context, and a message naming the result and how to go on. A second --start
# keeps the result and starts nothing, so a held tick never launches a suite on
# its own; moving the result aside is what starts a fresh run.
if jq -e '.status == "supervisor-error"' "$SRES" >/dev/null 2>&1; then
    verdict s-stopped
    expect_rc "a guard abort's stopped-supervisor result" 2
    expect_no_finding "a guard abort's stopped-supervisor result"
    [ ! -e "$KOTO_STUB_STORE/s-stopped/verification_results.json" ] \
        && pass "a stopped supervisor's result is not recorded in koto context" \
        || fail "a stopped supervisor's result was recorded in koto context as a verdict"
    if grep -q -F -- "$SRES" "$WORKDIR/verdict.err" && grep -q 'verification_status: blocked' "$WORKDIR/verdict.err"; then
        pass "the hold names the stopped result and how to stop the run"
    else
        fail "the hold's message: $(cat "$WORKDIR/verdict.err")"
    fi

    rm -f "$WORKDIR/held.pid"
    start s-stopped
    sleep 1
    if [ ! -s "$WORKDIR/held.pid" ] && [ ! -e "$(dirname "$SRES")/lock" ] \
        && jq -e '.status == "supervisor-error"' "$SRES" >/dev/null 2>&1; then
        pass "a second --start keeps the stopped result and starts no supervisor"
    else
        fail "a second --start replaced the stopped result or started a run (pid [$(cat "$WORKDIR/held.pid" 2>/dev/null)])"
    fi
    verdict s-stopped
    expect_rc "a guard abort's stopped-supervisor result, after a second --start" 2

    mv "$SRES" "$SRES.aside"
    start s-stopped
    n=0
    while [ ! -s "$WORKDIR/held.pid" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    HELD=$(cat "$WORKDIR/held.pid" 2>/dev/null)
    SUP=$(readlink "$(dirname "$SRES")/lock" 2>/dev/null)
    [ -n "$HELD" ] && pass "moving the stopped result aside lets --start begin a fresh run" \
        || fail "--start began no run after the stopped result was moved aside"
    [ -n "$SUP" ] && kill -TERM "$SUP" 2>/dev/null
    n=0
    while [ -n "$SUP" ] && kill -0 "$SUP" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    [ -n "$HELD" ] && kill -KILL -- "-$HELD" 2>/dev/null
else
    fail "no supervisor-error result to hold on: $(head -c 300 "$SRES" 2>&1)"
fi

# --- a build-output removal still running ------------------------------------------------
#
# clean-build-output.sh records each removal as removal-<stamp>.json in the
# work tree's git directory, and deletes in the background. The supervisor
# waits on a record that reads live before its first command, inside the
# run's budget. A stand-in deleter, named and called as the real one is
# (`clean-build-output.sh --delete <stamp>`), so bo_record_live reads its
# record live, waits for <records dir>/go-<stamp>, rewrites the record as done
# with ended_at, and exits. It lives under the suite's marker directory, so
# the leak check and the cleanup see it.
FAKE_DELETER="$WORKDIR/fake/clean-build-output.sh"
mkdir -p "$WORKDIR/fake"
cat > "$FAKE_DELETER" <<'EOF'
#!/bin/sh
stamp=$2 dir=$3
rec="$dir/removal-$stamp.json"
while [ ! -e "$dir/go-$stamp" ]; do sleep 0.1; done
jq -c --arg e "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '.status = "done" | .ended_at = $e' "$rec" > "$rec.tmp" \
    && mv -f "$rec.tmp" "$rec"
EOF
chmod +x "$FAKE_DELETER"
RM_N=0

# bo_records: the current repository's records directory, created.
bo_records() { mkdir -p "$(pwd -P)/.git/shirabe-build-output" && printf '%s\n' "$(pwd -P)/.git/shirabe-build-output"; }
# record_json <status> [<pid>]: a removal record's text.
record_json() {
    jq -cn --arg s "$1" --argjson pid "${2:-1}" '{schema: "shirabe-build-output-removal/v1",
        started_at: "2026-11-16T08:04:12Z", pid: $pid, paths: {"1": "target"}, reaped: [], status: $s}
        | if $s == "running" then . else . + {ended_at: "2026-11-16T08:05:00Z"} end'
}
# live_record: a running record in the current repository, its stand-in
# deleter started and waiting. Sets RM_STAMP, RM_REC and RM_DIR.
live_record() {
    RM_N=$((RM_N + 1))
    RM_DIR=$(bo_records)
    RM_STAMP="20261116T0804$(printf '%02d' "$RM_N")Z-$$"
    RM_REC="$RM_DIR/removal-$RM_STAMP.json"
    "$FAKE_DELETER" --delete "$RM_STAMP" "$RM_DIR" </dev/null >/dev/null 2>&1 &
    record_json running "$!" > "$RM_REC"
}
# release_record: let the stand-in go, and wait until the record reads done.
release_record() {
    local n=0
    : > "$RM_DIR/go-$RM_STAMP"
    while ! jq -e '.status == "done"' "$RM_REC" >/dev/null 2>&1 && [ "$n" -lt 100 ]; do
        sleep 0.1; n=$((n + 1))
    done
}
# snapshot <dir>: every entry under <dir> with its checksum, for a before
# and after comparison.
snapshot() {
    (cd "$1" && find . -print | LC_ALL=C sort | while IFS= read -r p; do
        if [ -L "$p" ]; then printf '%s -> %s\n' "$p" "$(readlink "$p")"
        elif [ -f "$p" ]; then printf '%s %s\n' "$p" "$(cksum < "$p")"
        else printf '%s/\n' "$p"; fi
    done)
}
# A command that writes the UTC second it started.
STAMP_CMD() { jq -cn --arg f "$1" '{run: ["bin/stamp.sh", $f], timeout_secs: 60}'; }
stamp_script() {
    printf '#!/bin/sh\ndate -u +%%Y-%%m-%%dT%%H:%%M:%%SZ > "$1"\n' > bin/stamp.sh
    chmod +x bin/stamp.sh
}

echo "--- a removal still running: the supervisor waits for it"
mkrepo rmwait "$(map "{\"st\": $(STAMP_CMD "$WORKDIR/rmwait.start")}" '[]' '["st"]')"
stamp_script
git add -A && git commit -q -m stamp
change top.txt
live_record
printf 'not json\n' > "$RM_DIR/removal-20261116T080400Z-1.json"
start s-rmwait
sleep 3
RMRES=$(result_of s-rmwait)
if [ ! -e "$WORKDIR/rmwait.start" ] && [ ! -e "$RMRES" ]; then
    pass "while the record reads live, no command starts and no result is written"
else
    fail "a command started or a result was written while the record read live: $(cat "$WORKDIR/rmwait.start" 2>&1)"
fi
release_record
settle s-rmwait
expect_rc "a run that waited on a removal" 0
ENDED=$(jq -r '.ended_at' "$RM_REC")
STARTED=$(cat "$WORKDIR/rmwait.start" 2>/dev/null)
if [ -n "$STARTED" ] && [ -n "$ENDED" ] && [ "$ENDED" != null ] && ! [ "$STARTED" \< "$ENDED" ]; then
    pass "the first command started at $STARTED, at or after the record's ended_at $ENDED"
else
    fail "the first command started at [$STARTED], the record ended at [$ENDED]"
fi
SUPLOG="$(dirname "$RMRES")/supervisor.log"
c=$(grep -c 'removal-20261116T080400Z-1.json does not parse' "$SUPLOG" 2>/dev/null)
[ "$c" = 1 ] && pass "an unparsable record beside the live one is named once on stderr, across the wait's polls" \
    || fail "the unparsable record was named $c times: $(head -c 600 "$SUPLOG" 2>&1)"

echo "--- a running record that reads ended: the supervisor starts at once"
mkrepo rmended "$(map "{\"st\": $(STAMP_CMD "$WORKDIR/rmended.start")}" '[]' '["st"]')"
stamp_script
git add -A && git commit -q -m stamp
change top.txt
RMD=$(bo_records)
sh -c 'exit 0' &
DEAD=$!
wait "$DEAD"
record_json running "$DEAD" > "$RMD/removal-20261116T080401Z-$DEAD.json"
mkdir -p "$RMD/trash-20261116T080401Z-$DEAD/1"
echo x > "$RMD/trash-20261116T080401Z-$DEAD/1/f"
"$WORKDIR/r-rmended/bin/slow.sh" </dev/null >/dev/null 2>&1 &
OTHER=$!
record_json running "$OTHER" > "$RMD/removal-20261116T080402Z-$OTHER.json"
mkdir -p "$RMD/trash-20261116T080402Z-$OTHER"
BEFORE=$(snapshot "$RMD")
start s-rmended
settle s-rmended
expect_rc "only ended records (a dead pid, a pid running another program)" 0
[ -s "$WORKDIR/rmended.start" ] && pass "the command ran" || fail "the command did not run"
[ "$(snapshot "$RMD")" = "$BEFORE" ] \
    && pass "the records and their trash are left as they were, for the script's next call" \
    || fail "the runner changed the records directory"
kill -KILL "$OTHER" 2>/dev/null

echo "--- a removal that outlasts the run's budget"
# file_mtime <path>: the file's modification time in epoch seconds.
file_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }
# budget_wait_ok <run epoch> <finished epoch> <budget>: whether a wait bounded
# by the budget ended where it should, read from the supervisor's own times
# rather than the harness's clock. The run epoch is run.json's mtime: --start
# writes run.json before it releases the supervisor, which only then reads the
# clock it counts the budget from. The finished epoch is the result's
# finished_at. Both are whole seconds from the same clock, so a wait that
# honours the budget reads at least <budget>, and one that runs a full wait
# past it, ending no earlier than twice the budget, reads at least twice the
# budget.
budget_wait_ok() {
    local t
    for t in "$1" "$2" "$3"; do
        case "$t" in ''|*[!0-9]*) return 1 ;; esac
    done
    [ $(($2 - $1)) -ge "$3" ] && [ $(($2 - $1)) -lt $(($3 * 2)) ]
}
budget_wait_ok 1000 1005 5 && pass "budget_wait_ok: a wait ending at the budget is in bounds" \
    || fail "budget_wait_ok: a wait ending at the budget read as out of bounds"
budget_wait_ok 1000 1009 5 && pass "budget_wait_ok: a slow but correct wait, under twice the budget, is in bounds" \
    || fail "budget_wait_ok: a slow but correct wait read as out of bounds"
budget_wait_ok 1000 1010 5 && fail "budget_wait_ok: a full wait past the budget read as in bounds" \
    || pass "budget_wait_ok: a full wait past the budget is out of bounds"
budget_wait_ok 1000 1030 5 && fail "budget_wait_ok: a wait far past the budget read as in bounds" \
    || pass "budget_wait_ok: a wait far past the budget is out of bounds"
budget_wait_ok 1000 1004 5 && fail "budget_wait_ok: a wait that ended before the budget read as in bounds" \
    || pass "budget_wait_ok: a wait that ended before the budget is out of bounds"
budget_wait_ok '' 1005 5 && fail "budget_wait_ok: an unreadable time read as in bounds" \
    || pass "budget_wait_ok: an unreadable time is out of bounds"
mkrepo rmbudget "$(map "{\"st\": $(STAMP_CMD "$WORKDIR/rmbudget.start")}" '[]' '["st"]')"
stamp_script
git add -A && git commit -q -m stamp
change top.txt
live_record
BEFORE=$(snapshot "$RM_DIR")
RB_BUDGET=5
T0=$(now_ms)
SHIRABE_VERIFICATION_BUDGET_SECS=$RB_BUDGET start s-rmbudget
settle s-rmbudget
T1=$(now_ms)
RBRES=$(result_of s-rmbudget)
if jq -e --arg rec "$RM_REC" '.status == "removal-running" and .commands == [] and (.detail | contains($rec))' \
        "$RBRES" >/dev/null 2>&1 && [ ! -e "$WORKDIR/rmbudget.start" ]; then
    pass "out of budget with the record live: no command, a removal-running result naming the record"
else
    fail "the out-of-budget result: $(head -c 400 "$RBRES" 2>&1); started [$(cat "$WORKDIR/rmbudget.start" 2>&1)]"
fi
# The wait stops at the budget, never a full wait past it, read from the
# supervisor's own times (see budget_wait_ok). The harness's wall clock, which
# also counts --start and settle's polling, is reported only.
RB_RUN_AT=$(file_mtime "$(dirname "$RBRES")/run.json")
RB_FIN_AT=$(jq -r '.finished_at | fromdateiso8601' "$RBRES" 2>/dev/null)
budget_wait_ok "$RB_RUN_AT" "$RB_FIN_AT" "$RB_BUDGET" \
    && pass "the wait ended at the run's budget ($((RB_FIN_AT - RB_RUN_AT))s by the supervisor for a ${RB_BUDGET}s budget; $((T1 - T0))ms by the harness)" \
    || fail "the wait ended outside the run's budget: run.json at [$RB_RUN_AT], finished at [$RB_FIN_AT], for a ${RB_BUDGET}s budget; $((T1 - T0))ms by the harness"
expect_rc "a removal-running result" 2
expect_no_finding "a removal-running result"
[ ! -e "$KOTO_STUB_STORE/s-rmbudget/verification_results.json" ] \
    && pass "a removal-running result is not recorded in koto context" \
    || fail "a removal-running result was recorded in koto context"
if grep -q -F -- "$RM_REC" "$WORKDIR/verdict.err" && grep -q -F -- "$RBRES" "$WORKDIR/verdict.err" \
    && grep -q 'move the result aside' "$WORKDIR/verdict.err" \
    && grep -q 'verification_status: blocked' "$WORKDIR/verdict.err"; then
    pass "the hold names the record and the result, and the two ways on"
else
    fail "the removal-running hold's message: $(cat "$WORKDIR/verdict.err")"
fi
RBBEFORE=$(cat "$RBRES")
SHIRABE_VERIFICATION_BUDGET_SECS=$RB_BUDGET start s-rmbudget
sleep 1
if [ "$(cat "$RBRES" 2>/dev/null)" = "$RBBEFORE" ] && [ ! -e "$(dirname "$RBRES")/lock" ] \
    && jq -e '.status == "removal-running"' "$RBRES" >/dev/null 2>&1; then
    pass "a later --start keeps the removal-running result and starts no supervisor"
else
    fail "a later --start replaced the removal-running result or started a run"
fi
GOT=$(. "$SCRIPT_DIR/verification-eligibility.sh" && : > "$WORKDIR/rb.ledger" \
    && verification_eligibility "$RBRES" "$WORKDIR/rb.ledger")
[ "$GOT" = "ineligible removal-running" ] && pass "verification_eligibility: a removal-running result is ineligible" \
    || fail "verification_eligibility on a removal-running result: [$GOT]"
"$START" --archive --session s-rmbudget --reason "removal ended" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -ne 0 ] && grep -q -F 'ineligible removal-running' "$WORKDIR/archive.err" \
    && [ "$(cat "$RBRES")" = "$RBBEFORE" ] && [ ! -e "$KOTO_STUB_STORE/s-rmbudget/verification_attempts" ]; then
    pass "--archive refuses a removal-running result and moves and records nothing"
else
    fail "--archive on a removal-running result: exit $RC, stderr $(cat "$WORKDIR/archive.err")"
fi
[ "$(snapshot "$RM_DIR")" = "$BEFORE" ] && pass "the runner changed nothing in the records directory" \
    || fail "the runner changed the records directory"
release_record

echo "--- the wait spends the run's budget"
# A removal that ends after about three seconds, then a command that would run
# 30: under a 7-second budget the command gets what the wait left, not 7.
mkrepo rmspend "$(map '{"slow": {"run": ["bin/slow.sh"], "timeout_secs": 60}}' '[]' '["slow"]')"
change top.txt
live_record
SHIRABE_VERIFICATION_BUDGET_SECS=7 start s-rmspend
sleep 3
release_record
settle s-rmspend
SPRES=$(result_of s-rmspend)
SPDUR=$(jq -r '.commands[0].duration_secs' "$SPRES" 2>/dev/null)
if jq -e '.status == "timed-out"' "$SPRES" >/dev/null 2>&1 && [ -n "$SPDUR" ] && [ "$SPDUR" -le 5 ]; then
    pass "the command ran ${SPDUR}s of a 7-second budget the wait had spent part of"
else
    fail "the command after the wait: $(head -c 400 "$SPRES" 2>&1)"
fi

echo "--- no records, or only ended ones: the run is unchanged"
NOREC_CMDS=$(jq -cn --arg f "$WORKDIR/norec.rec" '{ok: {run: ["bin/rec.sh", $f, "ok"]}}')
mkrepo norec "$(map "$NOREC_CMDS" '[]' '["ok"]')"
change top.txt
start s-norec
settle s-norec
expect_rc "no records directory" 0
NOREC=$(jq -c '[.status, .detail, [.commands[] | {id, check, argv, exit_status, outcome}]]' "$(result_of s-norec)")
NORUN=$(jq -c '.invocations' "$(dirname "$(result_of s-norec)")/run.json")
mkrepo oldrec "$(map "$NOREC_CMDS" '[]' '["ok"]')"
change top.txt
RMD=$(bo_records)
record_json done > "$RMD/removal-20261116T080403Z-1.json"
record_json failed > "$RMD/removal-20261116T080404Z-2.json"
start s-oldrec
settle s-oldrec
expect_rc "only done and failed records" 0
OLDREC=$(jq -c '[.status, .detail, [.commands[] | {id, check, argv, exit_status, outcome}]]' "$(result_of s-oldrec)")
OLDRUN=$(jq -c '.invocations' "$(dirname "$(result_of s-oldrec)")/run.json")
[ "$OLDREC" = "$NOREC" ] && [ "$OLDRUN" = "$NORUN" ] \
    && pass "done and failed records change neither the invocations nor the result" \
    || fail "with ended records: $OLDREC / $OLDRUN; without: $NOREC / $NORUN"

echo "--- --await-removals"
# await <dir> [args...]: run --await-removals from <dir> with a state
# directory of its own; sets RC.
await() {
    local d=$1; shift
    rm -rf "$WORKDIR/await-state"
    (cd "$d" && XDG_STATE_HOME="$WORKDIR/await-state" "$START" --await-removals "$@") \
        >"$WORKDIR/await.out" 2>"$WORKDIR/await.err"
    RC=$?
}
mkdir -p "$WORKDIR/notgit"
await "$WORKDIR/notgit"
[ "$RC" -eq 0 ] && pass "--await-removals outside a repository: exit 0" || fail "outside a repository: exit $RC"
mkrepo awnone NONE
await "$(pwd -P)"
[ "$RC" -eq 0 ] && pass "--await-removals with no records directory: exit 0" || fail "no records directory: exit $RC"
await "$(pwd -P)/src/x"
[ "$RC" -eq 0 ] && pass "--await-removals from a subdirectory: exit 0" || fail "from a subdirectory: exit $RC"
RMD=$(bo_records)
await "$(pwd -P)"
[ "$RC" -eq 0 ] && pass "--await-removals with an empty records directory: exit 0" || fail "an empty directory: exit $RC"
record_json done > "$RMD/removal-20261116T080405Z-1.json"
record_json failed > "$RMD/removal-20261116T080406Z-2.json"
sh -c 'exit 0' &
DEAD=$!
wait "$DEAD"
record_json running "$DEAD" > "$RMD/removal-20261116T080407Z-$DEAD.json"
printf 'not json\n' > "$RMD/removal-20261116T080408Z-3.json"
await "$(pwd -P)"
if [ "$RC" -eq 0 ] && grep -q 'removal-20261116T080408Z-3.json does not parse' "$WORKDIR/await.err"; then
    pass "--await-removals with only ended and unparsable records: exit 0, the unparsable one named"
else
    fail "ended and unparsable records: exit $RC, stderr $(cat "$WORKDIR/await.err")"
fi
live_record
await "$(pwd -P)/src"
if [ "$RC" -eq 1 ] && grep -q -F -- "$RM_REC" "$WORKDIR/await.err"; then
    pass "--await-removals while a record reads live: exit 1, naming it"
else
    fail "a live record: exit $RC, stderr $(cat "$WORKDIR/await.err")"
fi
[ ! -e "$WORKDIR/await-state" ] && [ -z "$(cat "$WORKDIR/await.out")" ] \
    && pass "--await-removals starts nothing and writes no state" \
    || fail "--await-removals wrote [$(cat "$WORKDIR/await.out")] or a state directory"
release_record
await "$(pwd -P)"
[ "$RC" -eq 0 ] && pass "--await-removals once the record reads done: exit 0" || fail "after done: exit $RC"
await "$(pwd -P)" --session s-x
[ "$RC" -eq 2 ] && pass "--await-removals --session is a usage error: exit 2" || fail "--session: exit $RC"
await "$(pwd -P)" extra
[ "$RC" -eq 2 ] && pass "--await-removals with an argument is a usage error: exit 2" || fail "an argument: exit $RC"
# A repository whose default branch resolves to nothing: no main, no origin.
mkdir -p "$WORKDIR/r-trunk"
git -C "$WORKDIR/r-trunk" init -q -b trunk
git -C "$WORKDIR/r-trunk" commit -q --allow-empty -m init
await "$WORKDIR/r-trunk"
[ "$RC" -eq 0 ] && pass "--await-removals where the default branch doesn't resolve: exit 0" \
    || fail "an unresolvable default branch: exit $RC, stderr $(cat "$WORKDIR/await.err")"

echo "--- a command that cannot start"
mkrepo nostart "$(map '{"gone": {"run": ["bin/missing.sh"]}}' '[]' '["gone"]')"
change top.txt
start s-nostart
settle s-nostart
expect_rc "run[0] does not exist" 4
expect_rule "run[0] does not exist" verification/not-started
expect_record "a command that never started" s-nostart gone \
    '.not_started == true and .outcome == "failed" and .suites == null'

echo "--- no map, a bad map, a map that selects nothing"
mkrepo nomap NONE
change top.txt
start s-nomap
settle s-nomap
expect_rc "no map at the merge-base" 3
expect_rule "no map at the merge-base" verification/no-map

mkrepo badmap '{"schema": "shirabe-verification-map/v1", "commands": {'
change top.txt
start s-badmap
settle s-badmap
expect_rc "a map that is not JSON" 3
expect_rule "a map that is not JSON" verification/bad-map

mkrepo badnet "$(map '{"net": {"run": ["bin/fail.sh"], "network": true}}' '[]' '["net"]')"
change top.txt
start s-badnet
settle s-badnet
expect_rc "a network command without unattended" 3
expect_rule "a network command without unattended" verification/bad-map

mkrepo nothing "$(map "{\"d\": $(rec "$WORKDIR/nothing.rec" d)}" '[{"paths": ["docs/**"], "commands": ["d"]}]')"
change top.txt
start s-nothing
settle s-nothing
expect_rc "a map that selects nothing" 3
expect_rule "a map that selects nothing" verification/no-map

echo "--- no map, and the repository's own test entry point runs in its place"
mkrepo entry NONE
mkdir -p scripts
printf '#!/bin/sh\nprintf "%%s\\n" "entry $*" >> "%s"\n' "$WORKDIR/entry.rec" > scripts/test.sh
chmod +x scripts/test.sh
git add -A && git commit -q -m "a test entry point" && git branch -f main HEAD
change top.txt
start s-entry
settle s-entry
expect_rc "no map, scripts/test.sh at the merge-base" 0
expect_record "no map, scripts/test.sh" s-entry entry-point '.outcome == "passed" and .argv == ["scripts/test.sh"]'
[ "$(cat "$WORKDIR/entry.rec" 2>/dev/null)" = "entry " ] && pass "no map: scripts/test.sh ran once" \
    || fail "no map: scripts/test.sh ran [$(cat "$WORKDIR/entry.rec" 2>/dev/null)]"

mkrepo entryfail NONE
printf 'test:\n\t@exit 3\n' > Makefile
git add -A && git commit -q -m "a failing make test" && git branch -f main HEAD
change top.txt
start s-entryfail
settle s-entryfail
expect_rc "no map, a Makefile test target that fails" 1
expect_record "no map, a failing make test" s-entryfail entry-point '.outcome == "failed" and .argv == ["make", "test"]'

mkrepo entrynothing "$(map "{\"d\": $(rec "$WORKDIR/entrynothing.rec" d)}" '[{"paths": ["docs/**"], "commands": ["d"]}]')"
printf 'test:\n\t@true\n' > Makefile
git add -A && git commit -q -m "make test" && git branch -f main HEAD
change top.txt
start s-entrynothing
settle s-entrynothing
expect_rc "a map that selects nothing, and a Makefile test target" 0
expect_record "a map that selects nothing, make test" s-entrynothing entry-point '.outcome == "passed"'
[ ! -e "$WORKDIR/entrynothing.rec" ] && pass "a map that selects nothing: the map's own command never ran" \
    || fail "a map that selects nothing: the map's command ran"

echo "--- a map edited only on the branch"
mkrepo edited "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
printf '%s\n' "$(map "{\"bad\": $(rec "$WORKDIR/edited.rec" ok)}" '[]' '["bad"]')" > .claude/shirabe-extensions/verification-map.json
git commit -q -am "branch edits the map"
start s-edited
settle s-edited
expect_rc "the branch's own map is not used" 1
[ ! -e "$WORKDIR/edited.rec" ] && pass "the branch's map command never ran" || fail "the branch's map command ran"

echo "--- a dirty tracked file"
mkrepo dirty "$(map "{\"ok\": $(rec "$WORKDIR/dirty.rec" ok)}" '[]' '["ok"]')"
change top.txt
echo uncommitted >> src/x/f.txt
start s-dirty
settle s-dirty
expect_rc "a dirty tracked file" 4
expect_rule "a dirty tracked file" verification/dirty-tree
[ ! -e "$WORKDIR/dirty.rec" ] && pass "nothing ran on a dirty tree" || fail "a command ran on a dirty tree"

echo "--- an attended command"
CMDS=$(jq -cn --arg f "$WORKDIR/attended.rec" '{a: {run: ["bin/rec.sh", $f, "a"], unattended: false}}')
mkrepo attended "$(map "$CMDS" '[]' '["a"]')"
change top.txt
start s-attended
settle s-attended
expect_rc "an unattended: false command" 4
expect_rule "an unattended: false command" verification/needs-person
[ ! -e "$WORKDIR/attended.rec" ] && pass "the attended command was never started" || fail "the attended command ran"
expect_record "an unattended: false command" s-attended a '.not_started == true and .outcome == "failed" and .suites == null'

echo "--- the route ranks only the causes at block"
# verdict_at_warn <session> <rule at warn> <label> <exit> <levels>: the verdict
# from a plugin copy with <rule> at warn; <levels> is the sorted
# `<rule>=<level>` list the findings must print, space-terminated.
STAGE_COPY="$RF_TEST_DIR/stage-copy"
STAGE_LOG="$RF_TEST_DIR/stage-copy.log"
verdict_at_warn() {
    local got hints
    # shellcheck disable=SC2086 # the two paths, split on purpose
    if ! rf_test_stage_copy "$STAGE_COPY" "$2" warn $VERDICT_PATHS 2>"$WORKDIR/verdict.err"; then
        fail "$3: could not make a plugin copy with $2 at warn: $(cat "$WORKDIR/verdict.err")"
        return
    fi
    : > "$STAGE_LOG"
    # Session s-<name> belongs to the repository r-<name>.
    OUT=$(cd "$WORKDIR/r-${1#s-}" && SHIRABE_FINDINGS_LOG="$STAGE_LOG" \
        "$STAGE_COPY/skills/work-on/scripts/check-verification.sh" --verdict --session "$1" 2>"$WORKDIR/verdict.err")
    RC=$?
    expect_rc "$3" "$4"
    got=$(printf '%s\n' "$OUT" | sed -n 's/^::koto-finding:://p' | jq -r '"\(.rule_id)=\(.level)"' | sort -u | tr '\n' ' ')
    [ "$got" = "$5" ] && pass "$3: findings $5" || fail "$3: findings [$got], want [$5]"
    hints=$(grep -c -F -- "$RF_TEST_HINT" "$WORKDIR/verdict.err")
    if [ "$4" -eq 0 ]; then
        [ "$hints" -eq 0 ] && pass "$3: a passing verdict prints no dispute hint" || fail "$3: dispute hint printed on a pass"
    else
        [ "$hints" -eq 1 ] && pass "$3: the route prints the dispute hint once" || fail "$3: dispute hint printed $hints times"
    fi
    rf_test_verify_copy "$3" "$STAGE_COPY" "$STAGE_LOG"
}

# The mixed result is a failed command beside one past its timeout. A failed
# check outranks a timeout, so both at block route back to implementation (1);
# with the failure at warn, the timeout chooses, and the failed record keeps
# the hosted-of-record route closed (4).
mkrepo mixed "$(map '{"bad": {"run": ["bin/fail.sh"]}, "slow": {"run": ["bin/slow.sh"], "timeout_secs": 1}}' '[]' '["bad", "slow"]')"
change top.txt
start s-mixed
settle s-mixed
expect_rc "a failed command beside a timed-out one, both at block" 1
verdict_at_warn s-mixed verification/timed-out "timed-out at warn beside command-failed at block" 1 \
    "verification/command-failed=error verification/timed-out=warning "
verdict_at_warn s-mixed verification/command-failed "command-failed at warn beside timed-out at block" 4 \
    "verification/command-failed=warning verification/timed-out=error "
verdict_at_warn s-attended verification/needs-person "needs-person at warn alone" 0 \
    "verification/needs-person=warning "
rm -rf "$STAGE_COPY" "$STAGE_LOG"

echo "--- an unreadable result"
mkrepo unread "$(map "{\"ok\": $(rec "$WORKDIR/unread.rec" ok)}" '[]' '["ok"]')"
change top.txt
start s-unread
settle s-unread
RES=$(result_of s-unread)
if [ "$(id -u)" -ne 0 ]; then
    chmod 000 "$RES"
    verdict s-unread
    expect_rc "a result file with no read permission" 2
    chmod 600 "$RES"
fi
echo '{"schema": "shirabe-verification-result/v1", "head": ' > "$RES"
verdict s-unread
expect_rc "a result file that does not parse" 2
same_laddered_verdict "a result file that does not parse (undecided), laddered" s-unread

# --- outcomes and suite summaries ---------------------------------------------------------
#
# Each record's outcome: passed, failed, timed-out-limit or timed-out-inside.
# The fixtures:
#   faillike.sh        prints a FAIL line about a timeout and exits 1;
#   sumslow.sh <kind>  writes a suite summary to $SHIRABE_SUITE_SUMMARY, with
#                      no failed suite (clean), one (failed) or one that
#                      skipped itself (skipped), then sleeps past its limit;
#   inner.sh <kind>    exits 1 after printing failure lines that all read as
#                      a timeout (match), the same plus an assertion failure
#                      (mixed), or no failure line at all (none).
FORM='timed out after [0-9]+s'
add_outcome_fixtures() {
    printf '#!/bin/sh\necho "ok 1 - setup"\necho "FAIL: case b: timed out waiting for the lock"\nexit 1\n' > bin/faillike.sh
    cat > bin/sumslow.sh <<'EOF'
#!/bin/sh
case "$1" in
    clean) printf '{"passed":["s/a_test.sh"],"failed":[],"running":["s/b_test.sh"],"not_started":["s/c_test.sh"]}\n' ;;
    failed) printf '{"passed":["s/a_test.sh"],"failed":["s/x_test.sh"],"running":["s/b_test.sh"],"not_started":[]}\n' ;;
    skipped) printf '{"passed":["s/a_test.sh"],"failed":[],"self_skipped":["s/k_test.sh"],"running":["s/b_test.sh"],"not_started":[]}\n' ;;
esac > "$SHIRABE_SUITE_SUMMARY"
sleep 30
EOF
    cat > bin/inner.sh <<'EOF'
#!/bin/sh
echo "ok 1 - setup"
case "$1" in
    match|mixed)
        echo "FAIL: case b: timed out after 30s"
        echo "    waited for the koto lock"
        printf '\033[31mFAIL\033[0m: case c: timed out after 45s\n' ;;
    none) echo "something went wrong" ;;
esac
[ "$1" = mixed ] && echo "FAIL: case d: expected 3, got 4"
exit 1
EOF
    chmod +x bin/faillike.sh bin/sumslow.sh bin/inner.sh
}

echo "--- outcome: a failure that prints a timeout, from a row with no timeout_form"
mkrepo faillike "$(map '{"bad": {"run": ["bin/faillike.sh"]}}' '[]' '["bad"]')"
add_outcome_fixtures
change top.txt
start s-faillike
settle s-faillike
expect_rc "a timeout-looking failure with no timeout_form" 1
expect_record "a timeout-looking failure with no timeout_form" s-faillike bad \
    '.outcome == "failed" and .timed_out == false and .suites == null'

# A limit of 3, not 1: the supervisor's clock reads whole seconds, so a limit of 1 can stop the fixture before it writes its summary.
echo "--- outcome: stopped at the limit, with a suite summary"
mkrepo sumclean "$(map '{"chk": {"run": ["bin/sumslow.sh", "clean"], "timeout_secs": 3}}' '[]' '["chk"]')"
add_outcome_fixtures
change top.txt
start s-sumclean
settle s-sumclean
expect_rc "stopped at the limit, no failed suite" 4
expect_rule "stopped at the limit, no failed suite" verification/timed-out
expect_record "stopped at the limit, no failed suite" s-sumclean chk \
    '.timed_out == true and .outcome == "timed-out-limit"
     and .suites == {"passed": ["s/a_test.sh"], "failed": [], "running": ["s/b_test.sh"], "not_started": ["s/c_test.sh"]}'

# check-skill.sh's summary lists the suites that skipped themselves under
# self_skipped; the record keeps the list.
mkrepo sumskipped "$(map '{"chk": {"run": ["bin/sumslow.sh", "skipped"], "timeout_secs": 3}}' '[]' '["chk"]')"
add_outcome_fixtures
change top.txt
start s-sumskipped
settle s-sumskipped
expect_rc "stopped at the limit, a suite that skipped itself" 4
expect_record "stopped at the limit, a suite that skipped itself" s-sumskipped chk \
    '.timed_out == true and .outcome == "timed-out-limit"
     and .suites.self_skipped == ["s/k_test.sh"] and .suites.failed == []'

mkrepo sumfailed "$(map '{"chk": {"run": ["bin/sumslow.sh", "failed"], "timeout_secs": 3}}' '[]' '["chk"]')"
add_outcome_fixtures
change top.txt
start s-sumfailed
settle s-sumfailed
expect_rc "stopped at the limit with a finished-failed suite" 1
expect_rule "stopped at the limit with a finished-failed suite" verification/command-failed
expect_record "stopped at the limit with a finished-failed suite" s-sumfailed chk \
    '.timed_out == true and .outcome == "failed" and .suites.failed == ["s/x_test.sh"]'

# A stopped command's log can hold a failure its summary doesn't: a command
# that writes no summary, or a suite that failed and was still running. The
# failure decides, and a stop with none stays a timeout whose record says how
# far the command got, or that it can't tell.
#   stoplog.sh <kind>  prints a failure line in one runner's form (shell, go,
#                      cargo), a line the row's timeout_form matches (inner)
#                      or no failure (clean), leaves a summary with no failed
#                      suite when the kind is summary, then sleeps past its
#                      limit.
echo "--- outcome: stopped at the limit, with a failure in the log"
STOP_CMDS=$(jq -cn --arg form "$FORM" '{
    shell: {run: ["bin/stoplog.sh", "shell"], timeout_secs: 3},
    summary: {run: ["bin/stoplog.sh", "summary"], timeout_secs: 3},
    go: {run: ["bin/stoplog.sh", "go"], timeout_secs: 3},
    cargo: {run: ["bin/stoplog.sh", "cargo"], timeout_secs: 3},
    inner: {run: ["bin/stoplog.sh", "inner"], timeout_secs: 3, timeout_form: $form},
    clean: {run: ["bin/stoplog.sh", "clean"], timeout_secs: 3}}')
add_stoplog() {
    cat > bin/stoplog.sh <<'EOF'
#!/bin/sh
echo "ok 1 - setup"
case "$1" in
    shell) echo "FAIL: case b: expected 3, got 4" ;;
    summary)
        echo "FAIL: case b: expected 3, got 4"
        printf '{"passed":["s/a_test.sh"],"failed":[],"running":["s/b_test.sh"],"not_started":[]}\n' > "$SHIRABE_SUITE_SUMMARY" ;;
    go) printf '=== RUN   TestA/sub\n    --- FAIL: TestA/sub (0.00s)\n' ;;
    cargo) echo "test parse::empty ... FAILED" ;;
    inner) echo "FAIL: case b: timed out after 30s" ;;
    clean) echo "0 failed so far; no test FAILED yet" ;;
esac
sleep 30
EOF
    chmod +x bin/stoplog.sh
}
mkrepo stoplog "$(map "$STOP_CMDS" '[]' '["shell", "summary", "go", "cargo", "inner", "clean"]')"
add_stoplog
change top.txt
start s-stoplog
settle s-stoplog
expect_rc "stopped at the limit, failures in the logs" 1
expect_rule "stopped at the limit, failures in the logs" verification/command-failed
case "$OUT" in
    *'command shell '*'its log has a failure line'*) pass "the verdict says the log has the failure" ;;
    *) fail "the verdict doesn't say where the failure is: [$OUT]" ;;
esac
expect_record "a shell suite's failure, no summary" s-stoplog shell '.timed_out == true and .outcome == "failed"'
expect_record "a failure beside a summary that lists none" s-stoplog summary \
    '.timed_out == true and .outcome == "failed" and .suites.failed == []'
expect_record "a failure line go test indents" s-stoplog go '.timed_out == true and .outcome == "failed"'
expect_record "a cargo test failure" s-stoplog cargo '.timed_out == true and .outcome == "failed"'
expect_record "a failure the row's timeout_form declares a timeout" s-stoplog inner \
    '.timed_out == true and .outcome == "timed-out-limit"'
expect_record "a stop with no failure" s-stoplog clean \
    '.timed_out == true and .outcome == "timed-out-limit" and .progress.known == false
     and (.progress.note | contains("may be missing"))'

# With a summary, the record says how far the check got.
mkrepo sumfar "$(map '{"chk": {"run": ["bin/sumslow.sh", "clean"], "timeout_secs": 3}}' '[]' '["chk"]')"
add_outcome_fixtures
change top.txt
start s-sumfar
settle s-sumfar
expect_record "a stop with a summary says how far it got" s-sumfar chk \
    '.outcome == "timed-out-limit" and .progress.known == true
     and .progress.passed == ["s/a_test.sh"] and .progress.failed == []
     and .progress.cut_off == ["s/b_test.sh"] and .progress.not_started == ["s/c_test.sh"]'
case "$OUT" in
    *'cut off: s/b_test.sh'*'never started: s/c_test.sh'*) pass "the verdict says what was cut off and what never started" ;;
    *) fail "the verdict doesn't say what was cut off or never started: [$OUT]" ;;
esac

echo "--- outcome: timeout_form"
CMDS=$(jq -cn --arg form "$FORM" '{
    inside: {run: ["bin/inner.sh", "match"], timeout_form: $form},
    mixed: {run: ["bin/inner.sh", "mixed"], timeout_form: $form},
    noform: {run: ["bin/inner.sh", "match"]},
    nolines: {run: ["bin/inner.sh", "none"], timeout_form: $form}}')
mkrepo forms "$(map "$CMDS" '[]' '["inside", "mixed", "noform", "nolines"]')"
add_outcome_fixtures
change top.txt
start s-forms
settle s-forms
expect_rc "four timeout_form cases in one result" 1
expect_record "every failure line matches the form" s-forms inside \
    '.outcome == "timed-out-inside" and .timed_out == false and .exit_status == 1'
expect_record "one failure line doesn't match the form" s-forms mixed '.outcome == "failed"'
expect_record "the same log from a row with no timeout_form" s-forms noform '.outcome == "failed"'
expect_record "a form, a nonzero exit and no failure line" s-forms nolines '.outcome == "failed"'
RUNJSON="$(dirname "$(result_of s-forms)")/run.json"
jq -e --arg form "$FORM" '[.invocations[] | select(.id == "inside")][0].timeout_form == $form
                          and ([.invocations[] | select(.id == "noform")][0].timeout_form == null)' "$RUNJSON" >/dev/null 2>&1 \
    && pass "the loader carries a row's timeout_form on its invocations, null where the row has none" \
    || fail "run.json's invocations don't carry timeout_form: $(head -c 600 "$RUNJSON" 2>&1)"

CMDS=$(jq -cn --arg form "$FORM" '{inside: {run: ["bin/inner.sh", "match"], timeout_form: $form}}')
mkrepo inside "$(map "$CMDS" '[]' '["inside"]')"
add_outcome_fixtures
change top.txt
start s-inside
settle s-inside
expect_rc "a timed-out-inside record alone, its row declaring no hosted jobs" 4
expect_rule "a timed-out-inside record alone" verification/timed-out
expect_record "a timed-out-inside record alone" s-inside inside '.outcome == "timed-out-inside"'

echo "--- a summary left by an earlier run"
mkrepo stalesum "$(map "{\"ok\": $(rec "$WORKDIR/stalesum.rec" ok)}" '[]' '["ok"]')"
change top.txt
STALE_DIR=$(dirname "$(result_of s-stalesum)")
mkdir -p "$STALE_DIR"
printf '{"passed":["old_test.sh"],"failed":[],"running":[],"not_started":[]}\n' > "$STALE_DIR/0-ok.suites.json"
start s-stalesum
settle s-stalesum
expect_rc "a command that writes no summary" 0
expect_record "a summary file an earlier run left at the path" s-stalesum ok '.outcome == "passed" and .suites == null'

echo "--- a bad timeout_form"
mkrepo badform "$(map '{"inside": {"run": ["bin/fail.sh"], "timeout_form": 5}}' '[]' '["inside"]')"
change top.txt
start s-badform
settle s-badform
expect_rc "a timeout_form that is not a string" 3
expect_rule "a timeout_form that is not a string" verification/bad-map
jq -e '.status == "bad-map" and (.detail | test("command inside: timeout_form"))' "$(result_of s-badform)" >/dev/null 2>&1 \
    && pass "a non-string timeout_form's bad-map names the command" \
    || fail "a non-string timeout_form's result: $(head -c 400 "$(result_of s-badform)" 2>&1)"

mkrepo badre "$(map '{"inside": {"run": ["bin/fail.sh"], "timeout_form": "timed out ("}}' '[]' '["inside"]')"
change top.txt
start s-badre
settle s-badre
expect_rc "a timeout_form that does not compile" 3
expect_rule "a timeout_form that does not compile" verification/bad-map
jq -e '.status == "bad-map" and (.detail | test("command inside: timeout_form"))' "$(result_of s-badre)" >/dev/null 2>&1 \
    && pass "an uncompilable timeout_form's bad-map names the command" \
    || fail "an uncompilable timeout_form's result: $(head -c 400 "$(result_of s-badre)" 2>&1)"

# --- the hosted declaration ---------------------------------------------------------------
#
# A row may declare the hosted jobs that run its suites. A well-formed
# declaration changes nothing about what runs: the same map with and without it
# selects the same invocations (once their hosted key is set aside), exits the
# same and settles the same status. Each invocation carries the row's hosted,
# [] where the row declares none.

echo "--- hosted: a well-formed declaration runs the row as the map without it does"
HOSTED='[{"workflow": ".github/workflows/check-skill-gate.yml", "job": "skill-gate (ubuntu-latest)", "runs": "check-skill {skill}"}]'
HR="$WORKDIR/hosted.rec"
CMDS=$(jq -cn --arg f "$HR" --arg form "$FORM" '{
    chk: {run: ["bin/rec.sh", $f, "chk"], each: "skills/*", timeout_secs: 600, timeout_form: $form},
    plain: {run: ["bin/rec.sh", $f, "plain"]}}')
ENTRIES='[{"paths": ["skills/**"], "commands": ["chk"]}]'
mkrepo nohosted "$(map "$CMDS" "$ENTRIES" '["plain"]')"
change skills/a/f.txt top.txt
start s-nohosted
settle s-nohosted
NOHOSTED_RC=$RC
NOHOSTED_RUN="$(dirname "$(result_of s-nohosted)")/run.json"
NOHOSTED_STATUS=$(jq -r .status "$(result_of s-nohosted)" 2>/dev/null)
CMDS_H=$(printf '%s' "$CMDS" | jq -c --argjson h "$HOSTED" '.chk.hosted = $h')
mkrepo hosted "$(map "$CMDS_H" "$ENTRIES" '["plain"]')"
change skills/a/f.txt top.txt
start s-hosted
settle s-hosted
expect_rc "a row declaring hosted" 0
HOSTED_RUN="$(dirname "$(result_of s-hosted)")/run.json"
[ "$RC" -eq "$NOHOSTED_RC" ] && pass "hosted: the same verdict exit with and without the declaration ($RC)" \
    || fail "hosted: verdict exit $RC with the declaration, $NOHOSTED_RC without"
HOSTED_STATUS=$(jq -r .status "$(result_of s-hosted)" 2>/dev/null)
[ "$HOSTED_STATUS" = "$NOHOSTED_STATUS" ] && [ "$HOSTED_STATUS" = done ] \
    && pass "hosted: the same result status with and without the declaration ($HOSTED_STATUS)" \
    || fail "hosted: result status [$HOSTED_STATUS] with the declaration, [$NOHOSTED_STATUS] without"
if [ -n "$(jq -c '.invocations' "$HOSTED_RUN" 2>/dev/null)" ] \
    && [ "$(jq -c '[.invocations[] | del(.hosted)]' "$HOSTED_RUN" 2>/dev/null)" \
        = "$(jq -c '[.invocations[] | del(.hosted)]' "$NOHOSTED_RUN" 2>/dev/null)" ]; then
    pass "hosted: the same invocations (id, argv, limits, timeout_form) once hosted is set aside"
else
    fail "hosted: the invocations differ: [$(jq -c '.invocations' "$HOSTED_RUN" 2>&1 | head -c 600)] vs [$(jq -c '.invocations' "$NOHOSTED_RUN" 2>&1 | head -c 600)]"
fi
jq -e --argjson h "$HOSTED" --arg form "$FORM" '
    ([.invocations[] | select(.id == "chk")] | length == 1 and all(.hosted == $h and .timeout_form == $form and .argv[-1] == "a"))
    and ([.invocations[] | select(.id == "plain")] | length == 1 and all(.hosted == [] and .timeout_form == null))' \
    "$HOSTED_RUN" >/dev/null 2>&1 \
    && pass "hosted: each invocation carries its row's hosted, [] where the row declares none, beside timeout_form" \
    || fail "hosted: run.json's invocations don't carry hosted: $(head -c 600 "$HOSTED_RUN" 2>&1)"
jq -e '[.invocations[].hosted] == [[], []]' "$NOHOSTED_RUN" >/dev/null 2>&1 \
    && pass "hosted: a map with no declaration carries [] on every invocation" \
    || fail "hosted: a map with no declaration: $(head -c 600 "$NOHOSTED_RUN" 2>&1)"

# bad_hosted <n> <label> <hosted json> <detail fragment>: a row whose hosted is
# malformed settles bad-map (verdict exit 3, verification/bad-map), starts no
# command, and the detail begins `command hrow:` and holds the fragment.
bad_hosted() {
    local rec="$WORKDIR/badhosted$1.rec" cmds
    cmds=$(jq -cn --arg f "$rec" --argjson h "$3" '{hrow: {run: ["bin/rec.sh", $f, "hrow"], hosted: $h}}')
    mkrepo "badhosted$1" "$(map "$cmds" '[]' '["hrow"]')"
    change top.txt
    start "s-badhosted$1"
    settle "s-badhosted$1"
    expect_rc "hosted: $2" 3
    expect_rule "hosted: $2" verification/bad-map
    if jq -e --arg frag "$4" '.status == "bad-map" and (.detail | startswith("command hrow:")) and (.detail | contains($frag))' \
            "$(result_of "s-badhosted$1")" >/dev/null 2>&1; then
        pass "hosted: $2: the bad-map detail begins with the command and says what is wrong"
    else
        fail "hosted: $2: result $(head -c 400 "$(result_of "s-badhosted$1")" 2>&1)"
    fi
    [ ! -e "$rec" ] && pass "hosted: $2: no command started" || fail "hosted: $2: a command started"
}

echo "--- hosted: a malformed declaration is a bad map"
NOT_ARRAY='hosted is not a non-empty array'
BAD_ENTRY='hosted has an entry that is not an object'
OUTSIDE='hosted names a workflow outside .github/workflows/'
W='.github/workflows/check-skill-gate.yml'
n=0
while IFS='|' read -r label h frag; do
    [ -n "$label" ] || continue
    n=$((n + 1))
    bad_hosted "$n" "$label" "$h" "$frag"
done <<EOF
hosted that is not an array|{"workflow": "$W", "job": "j", "runs": "r"}|$NOT_ARRAY
an empty hosted array|[]|$NOT_ARRAY
an entry that is not an object|["$W"]|$BAD_ENTRY
an entry missing workflow|[{"job": "j", "runs": "r"}]|$BAD_ENTRY
an entry missing job|[{"workflow": "$W", "runs": "r"}]|$BAD_ENTRY
an entry missing runs|[{"workflow": "$W", "job": "j"}]|$BAD_ENTRY
an empty workflow|[{"workflow": "", "job": "j", "runs": "r"}]|$BAD_ENTRY
an empty job|[{"workflow": "$W", "job": "", "runs": "r"}]|$BAD_ENTRY
an empty runs|[{"workflow": "$W", "job": "j", "runs": ""}]|$BAD_ENTRY
a workflow that is not a string|[{"workflow": 5, "job": "j", "runs": "r"}]|$BAD_ENTRY
a job that is not a string|[{"workflow": "$W", "job": ["j"], "runs": "r"}]|$BAD_ENTRY
a runs that is not a string|[{"workflow": "$W", "job": "j", "runs": null}]|$BAD_ENTRY
a workflow outside .github/workflows/|[{"workflow": "ci/check.yml", "job": "j", "runs": "r"}]|$OUTSIDE
a workflow that climbs out of .github/workflows/|[{"workflow": ".github/workflows/../x.yml", "job": "j", "runs": "r"}]|$OUTSIDE
EOF

echo "--- hosted: the other row checks still hold beside it"
CMDS=$(jq -cn --argjson h "$HOSTED" '{hrow: {run: ["bin/fail.sh"], timeout_secs: 3601, hosted: $h}}')
mkrepo hostedcap "$(map "$CMDS" '[]' '["hrow"]')"
change top.txt
start s-hostedcap
settle s-hostedcap
expect_rc "a timeout_secs above 3600 beside a well-formed hosted" 3
jq -e '.status == "bad-map" and (.detail | test("command hrow: timeout_secs"))' "$(result_of s-hostedcap)" >/dev/null 2>&1 \
    && pass "hosted: a timeout_secs above 3600 is still refused on a row that declares hosted" \
    || fail "hosted: a timeout_secs above 3600 with hosted: $(head -c 400 "$(result_of s-hostedcap)" 2>&1)"
CMDS=$(jq -cn --argjson h "$HOSTED" '{hrow: {run: ["bin/fail.sh"], timeout_form: "timed out (", hosted: $h}}')
mkrepo hostedform "$(map "$CMDS" '[]' '["hrow"]')"
change top.txt
start s-hostedform
settle s-hostedform
expect_rc "an uncompilable timeout_form beside a well-formed hosted" 3
jq -e '.status == "bad-map" and (.detail | test("command hrow: timeout_form"))' "$(result_of s-hostedform)" >/dev/null 2>&1 \
    && pass "hosted: timeout_form still validates on a row that declares hosted" \
    || fail "hosted: an uncompilable timeout_form with hosted: $(head -c 400 "$(result_of s-hostedform)" 2>&1)"

# --- the hold at 5 ---------------------------------------------------------------------
#
# A timed-out check with no failed one exits 5 when the hosted-of-record route
# is open, which takes a root session (session-role.sh asks the stand-in's
# session list) and a row that declares hosted jobs; 4 otherwise.

echo "--- the hold: a timed-out check whose row declares hosted jobs"
# root_sessions <s>...: the stand-in's session list names each as a root.
root_sessions() {
    jq -cn '$ARGS.positional | map({id: .})' --args "$@" > "$KOTO_STUB_STORE/sessions.json"
}
add_recslow() {
    printf '#!/bin/sh\nprintf "start\\n" >> "$1"\nexec "$(dirname "$0")/sumslow.sh" clean\n' > bin/recslow.sh
    chmod +x bin/recslow.sh
}
HOLD_REC="$WORKDIR/hold.rec"
CMDS=$(jq -cn --arg f "$HOLD_REC" --argjson h "$HOSTED" '{chk: {run: ["bin/recslow.sh", $f], timeout_secs: 5, hosted: $h}}')
mkrepo hold "$(map "$CMDS" '[]' '["chk"]')"
add_outcome_fixtures
add_recslow
change top.txt
root_sessions s-hold s-holdbare
start s-hold
settle s-hold
expect_rc "a timed-out check, none failed, the route open" 5
expect_rule "a timed-out check, none failed, the route open" verification/timed-out
grep -qF 'verification_status: hosted_of_record' "$WORKDIR/verdict.err" \
    && pass "the hold says what it offers: hosted_of_record with a reason, fix, blocked" \
    || fail "the hold's stderr: $(cat "$WORKDIR/verdict.err")"
[ "$(grep -c '^start$' "$HOLD_REC" 2>/dev/null)" = 1 ] && pass "the hold: the check started once" \
    || fail "the hold: the check started $(grep -c '^start$' "$HOLD_REC" 2>/dev/null) times"
start s-hold
verdict s-hold
expect_rc "re-entering verification at the same head and merge-base holds at 5 again" 5
[ "$(grep -c '^start$' "$HOLD_REC" 2>/dev/null)" = 1 ] \
    && pass "re-entry reuses the stored timed-out result and starts no check" \
    || fail "re-entry started the check again: $(grep -c '^start$' "$HOLD_REC" 2>/dev/null) starts"
OUT=$("$VERDICT" --verdict --session s-hold --shared-branch docs/x 2>"$WORKDIR/verdict.err")
RC=$?
expect_rc "the same result for a SHARED_BRANCH run of /execute: the hold, as for any run" 5
grep -q 'child of /execute' "$WORKDIR/verdict.err" \
    && fail "a SHARED_BRANCH run's verdict still names /execute as a closing cause: $(cat "$WORKDIR/verdict.err")" \
    || pass "a SHARED_BRANCH run's verdict names no /execute refusal"
OUT=$("$VERDICT" --verdict --session s-hold --shared-branch "" 2>"$WORKDIR/verdict.err")
RC=$?
expect_rc "an empty --shared-branch, as a run not under /execute passes it" 5
root_sessions s-holdbare
verdict s-hold
expect_rc "the same result when the session is not listed as a root (a child /execute started): the hold" 5

CMDS=$(jq -cn --arg f "$WORKDIR/holdbare.rec" '{chk: {run: ["bin/recslow.sh", $f], timeout_secs: 1}}')
mkrepo holdbare "$(map "$CMDS" '[]' '["chk"]')"
add_outcome_fixtures
add_recslow
change top.txt
start s-holdbare
settle s-holdbare
expect_rc "a timed-out check whose row declares no hosted jobs, the route closed" 4
grep -qF 'declares no hosted jobs' "$WORKDIR/verdict.err" \
    && pass "the closed route's cause is on stderr" || fail "the closed verdict's stderr: $(cat "$WORKDIR/verdict.err")"
rm -f "$KOTO_STUB_STORE/sessions.json"

echo "--- the route's check runs in this process"
if grep -q '^\. "\$HERE/verification-route.sh" ||' "$VERDICT" \
    && ! grep -v '^[[:space:]]*#' "$VERDICT" | grep -q '"\$HERE/verification-route.sh" -'; then
    pass "check-verification.sh sources verification-route.sh and never runs it as a second process"
else
    fail "check-verification.sh does not source verification-route.sh, or runs it"
fi
if grep -q '^\. "\$HERE/verification-eligibility.sh" ||' "$VERDICT" \
    && grep -q '^\. "\$HERE/verification-eligibility.sh" ||' "$START"; then
    pass "check-verification.sh sources verification-eligibility.sh, as run-verification.sh does"
else
    fail "check-verification.sh or run-verification.sh does not source verification-eligibility.sh"
fi

# --- the check id, finished_at and a stale hosted_of_record key -----------------------

echo "--- the check id and finished_at"
# result_of reads the repository the shell is in, so each lookup runs in its own.
HRES=$(cd "$WORKDIR/r-hosted" && result_of s-hosted)
NRES=$(cd "$WORKDIR/r-nomap" && result_of s-nomap)
jq -e '[.commands[] | select(.id == "chk")] | length == 1 and all(.check == "chk:a")' "$HRES" >/dev/null 2>&1 \
    && pass "check: an each row's record names its check <row>:<last argv> (chk:a)" \
    || fail "check: the each row's record: $(jq -c '[.commands[] | {id, check}]' "$HRES" 2>&1 | head -c 400)"
jq -e '[.commands[] | select(.id == "plain")] | length == 1 and all(.check == "plain")' "$HRES" >/dev/null 2>&1 \
    && pass "check: a plain row's record names its check by the row id" \
    || fail "check: the plain row's record: $(jq -c '[.commands[] | {id, check}]' "$HRES" 2>&1 | head -c 400)"
jq -e '[.invocations[] | {id, check}] == [{id: "chk", check: "chk:a"}, {id: "plain", check: "plain"}]' "$HOSTED_RUN" >/dev/null 2>&1 \
    && pass "check: run.json's invocations carry the check id" \
    || fail "check: run.json's invocations: $(jq -c '[.invocations[] | {id, check}]' "$HOSTED_RUN" 2>&1 | head -c 400)"
jq -e '.finished_at | fromdateiso8601 | . > 0' "$HRES" >/dev/null 2>&1 \
    && pass "finished_at: a supervised result records when it was written" \
    || fail "finished_at: the supervised result has none: $(head -c 400 "$HRES" 2>&1)"
jq -e '.status == "no-map" and (.finished_at | fromdateiso8601 | . > 0)' "$NRES" >/dev/null 2>&1 \
    && pass "finished_at: a result that needs no run records it too" \
    || fail "finished_at: the no-map result: $(head -c 400 "$NRES" 2>&1)"

echo "--- a hosted_of_record key from another head"
mkrepo stalekey "$(map "{\"ok\": $(rec "$WORKDIR/stalekey.rec" ok)}" '[]' '["ok"]')"
change top.txt
SK="$KOTO_STUB_STORE/s-stalekey/hosted_of_record"
OLD_HEAD=$(git rev-parse HEAD~1)
# seed_key <head>: a hosted_of_record key for <head> in the stand-in's store.
seed_key() {
    mkdir -p "$(dirname "$SK")"
    jq -cn --arg h "$1" '{head: $h, taken_at: "2026-01-01T00:00:00Z", reason: "x", checks: []}' > "$SK"
}
seed_key "$OLD_HEAD"
start s-stalekey
[ ! -e "$SK" ] && grep -qx "remove s-stalekey hosted_of_record" "$KOTO_STUB_STORE/log" \
    && pass "stale key: --start removes a hosted_of_record key recorded for another head" \
    || fail "stale key: the key for $OLD_HEAD is still there: $(cat "$SK" 2>&1)"
settle s-stalekey
expect_rc "stale key: the run at the new head" 0
# The result now stands, so this --start returns at the reuse step; the key
# goes all the same, since the step comes first.
seed_key "$OLD_HEAD"
start s-stalekey
[ ! -e "$SK" ] && pass "stale key: removed before a stored result is reused" \
    || fail "stale key: a reused result kept the key for $OLD_HEAD"
seed_key "$(git rev-parse HEAD)"
start s-stalekey
[ -e "$SK" ] && pass "stale key: a key at the current head is kept" || fail "stale key: the current head's key was removed"
mkdir -p "$(dirname "$SK")" && printf 'not json\n' > "$SK"
start s-stalekey
[ ! -e "$SK" ] && pass "stale key: a key that doesn't parse names no head and is removed" \
    || fail "stale key: an unparsable key was kept"
seed_key "$OLD_HEAD"
KOTO_STUB_FAIL=exists "$START" --start --session s-stalekey >"$WORKDIR/start.out" 2>&1
RC=$?
[ "$RC" -eq 2 ] && pass "stale key: koto failing to answer exists is exit 2" \
    || fail "stale key: koto failing on exists: --start exited $RC: $(cat "$WORKDIR/start.out")"
KOTO_STUB_FAIL=remove "$START" --start --session s-stalekey >"$WORKDIR/start.out" 2>&1
RC=$?
[ "$RC" -eq 2 ] && pass "stale key: koto failing to remove the key is exit 2" \
    || fail "stale key: koto failing on remove: --start exited $RC: $(cat "$WORKDIR/start.out")"
# A key at this head was written for the result that stood here. Once a new
# run replaces that result, no --settled could accept the key again.
rm -f "$SK"
seed_key "$(git rev-parse HEAD)"
mv "$(result_of s-stalekey)" "$WORKDIR/stalekey.json"
# The stale-key step reads the key first, with one `exists` and one `get`: a
# failure on its third use is the later step's own `exists`.
for how in exists remove; do
    rm -f "$KOTO_STUB_STORE/keycalls"
    if [ "$how" = exists ]; then
        KOTO_STUB_FAIL_KEY=hosted_of_record KOTO_STUB_FAIL_AFTER=2 \
            "$START" --start --session s-stalekey >"$WORKDIR/start.out" 2>&1
    else
        KOTO_STUB_FAIL=remove "$START" --start --session s-stalekey >"$WORKDIR/start.out" 2>&1
    fi
    RC=$?
    grep -qF "could not remove the hosted_of_record key" "$WORKDIR/start.out" \
        && pass "spent key: koto failing on $how is said" \
        || fail "spent key: koto failing on $how said [$(cat "$WORKDIR/start.out")]"
    [ "$RC" -eq 2 ] && [ -e "$SK" ] && [ ! -e "$(result_of s-stalekey)" ] && [ ! -L "$(dirname "$(result_of s-stalekey)")/lock" ] \
        && pass "spent key: koto failing on $how is exit 2, and nothing is started" \
        || fail "spent key: koto failing on $how: --start exited $RC: $(cat "$WORKDIR/start.out")"
done
rm -f "$KOTO_STUB_STORE/keycalls"
start s-stalekey
[ ! -e "$SK" ] && pass "spent key: --start removes the key at this head when it replaces the result" \
    || fail "spent key: the key outlived the result it was recorded for"
grep -qF "mark it ready" "$WORKDIR/start.out" && pass "spent key: it says what to do with a draft pull request" \
    || fail "spent key: --start said [$(cat "$WORKDIR/start.out")]"
settle s-stalekey
expect_rc "spent key: the new run" 0

# --- selection --------------------------------------------------------------------------

echo "--- selection"
R="$WORKDIR/sel.rec"
# Built in steps: bash 3.2 misparses a quoted jq filter nested two command
# substitutions deep.
CMDS=$(jq -cn --arg f "$R" '{A: {run: ["bin/rec.sh", $f, "A"]}, B: {run: ["bin/rec.sh", $f, "B"]},
    E: {run: ["bin/rec.sh", $f, "E"], each: "skills/*"}, D: {run: ["bin/rec.sh", $f, "D"]}}')
ENTRIES='[{"paths": ["src/**"], "commands": ["A"]}, {"paths": ["src/x/**"], "commands": ["B", "A"]}, {"paths": ["skills/**"], "commands": ["E"]}]'
MAP=$(map "$CMDS" "$ENTRIES" '["D"]')
mkrepo sel "$MAP"
change src/x/f.txt
start s-sel1
settle s-sel1
expect_rc "two matching entries" 0
[ "$(sort "$R" | tr '\n' ' ')" = "A B " ] && pass "a change matching two entries runs both entries' commands, A once" \
    || fail "two entries ran [$(tr '\n' ' ' < "$R")], expected A and B once each"

rm -f "$R"
change skills/a/f.txt skills/b/f.txt
start s-sel2
settle s-sel2
expect_rc "each over two skills" 0
# The branch now changes src/x and skills; only E's lines are about each.
[ "$(grep '^E' "$R" | tr '\n' ' ')" = "E a E b " ] && pass "an each command runs once per changed skill, a and b as the last argument" \
    || fail "each ran [$(tr '\n' ' ' < "$R")]"
jq -e '[.commands[] | select(.id == "E") | .argv[-1]] == ["a", "b"]' "$(result_of s-sel2)" >/dev/null \
    && pass "the result records each run's argv ending in a, then b" || fail "the result's argv for E is wrong"
grep -q '^D' "$R" && fail "the default ran though every changed path matches an entry" \
    || pass "the default does not run when every changed path matches an entry"

R2="$WORKDIR/sel2.rec"
CMDS=$(jq -cn --arg f "$R2" '{E: {run: ["bin/rec.sh", $f, "E"], each: "skills/*"}, D: {run: ["bin/rec.sh", $f, "D"]}}')
MAP=$(map "$CMDS" '[{"paths": ["skills/**"], "commands": ["E"]}]' '["D"]')
mkrepo seld "$MAP"
change top.txt
start s-seld
settle s-seld
expect_rc "an unmatched path" 0
[ "$(tr '\n' ' ' < "$R2")" = "D " ] && pass "the default runs for a path no entry matches, and the each command with no matching directory does not" \
    || fail "an unmatched path ran [$(tr '\n' ' ' < "$R2")]"

# build_output belongs to the build-output cleanup, and selection never reads
# it: the same map without the field, with it, with it as a string, and with a
# list holding a number and an empty string beside "target/" all parse and
# select the same invocations for the same change.
R3="$WORKDIR/selbo.rec"
CMDS=$(jq -cn --arg f "$R3" '{A: {run: ["bin/rec.sh", $f, "A"]}, D: {run: ["bin/rec.sh", $f, "D"]}}')
BO_BASE=$(map "$CMDS" '[{"paths": ["src/**"], "commands": ["A"]}]' '["D"]')
# bo_case <n> <label> <build_output json | NONE>: settles a change to an
# entry's path and an unmatched path under that map, and leaves the selected
# invocations (id and argv, in run order) in BO_SEL.
bo_case() {
    local m=$BO_BASE
    [ "$3" = NONE ] || m=$(printf '%s' "$BO_BASE" | jq -c --argjson b "$3" '.build_output = $b')
    mkrepo "selbo$1" "$m"
    change src/x/f.txt top.txt
    start "s-selbo$1"
    settle "s-selbo$1"
    expect_rc "$2" 0
    BO_SEL=$(jq -c '[.commands[] | {id, argv}]' "$(result_of "s-selbo$1")")
}
bo_case 1 "a map without build_output" NONE
BO_NONE=$BO_SEL
[ "$(printf '%s' "$BO_NONE" | jq -c '[.[].id]')" = '["A","D"]' ] \
    && pass "the map without build_output selects A and the default D" \
    || fail "the map without build_output selected $BO_NONE, expected A and D"
bo_case 2 'build_output ["target/"]' '["target/"]'
[ "$BO_SEL" = "$BO_NONE" ] && pass 'build_output ["target/"] selects the same invocations as the map without it' \
    || fail "build_output [\"target/\"] selected $BO_SEL, without it $BO_NONE"
bo_case 3 'build_output as a string (not invalid)' '"target/"'
[ "$BO_SEL" = "$BO_NONE" ] && pass 'build_output as a string selects the same invocations as the map without it' \
    || fail "build_output as a string selected $BO_SEL, without it $BO_NONE"
bo_case 4 'build_output with a number and an empty string (not invalid)' '["target/", 1, ""]'
[ "$BO_SEL" = "$BO_NONE" ] && pass 'build_output holding a number and an empty string selects the same invocations as the map without it' \
    || fail "build_output with a number and an empty string selected $BO_SEL, without it $BO_NONE"

# --- a fix round's carry ------------------------------------------------------------------
#
# A session whose context holds fix_round.json ({from, round, base}) carries
# the checks the run it follows passed at the round's base and that the
# round's own diff doesn't select. The fixtures:
#   recenv.sh <rec> <label> [<leaf>]  records its argv and SHIRABE_VERIFY_BASE;
#   flaky.sh <mode file> <rec>        records itself and SHIRABE_VERIFY_BASE,
#                                     and passes when the file says pass.
# The map: an each row over skills/*, and two plain rows for top.txt.

# fix_round <session> <from> <round> <base> [<extra json>]: the session's
# fix_round.json in the stand-in's store.
fix_round() {
    local x=${5:-}
    [ -n "$x" ] || x='{}'
    mkdir -p "$KOTO_STUB_STORE/$1"
    jq -cn --arg from "$2" --argjson round "$3" --arg base "$4" --argjson x "$x" \
        '{from: $from, round: $round, base: $base} + $x' > "$KOTO_STUB_STORE/$1/fix_round.json"
}

# expect_check <label> <session> <check> <jq condition>: the result's record
# for <check> meets <condition>.
expect_check() {
    local res
    res=$(result_of "$2")
    if jq -e --arg c "$3" "[.commands[] | select(.check == \$c)] | length == 1 and (.[0] | $4)" "$res" >/dev/null 2>&1; then
        pass "$1: the $3 record has $4"
    else
        fail "$1: the $3 record fails $4: $(jq -c --arg c "$3" '[.commands[] | select(.check == $c)]' "$res" 2>&1 | head -c 600)"
    fi
}

# ran <label> <want>: what the fixture commands recorded since the last
# reset, sorted and space-joined, is <want>.
ran() {
    local got
    got=$(LC_ALL=C sort "$CR" 2>/dev/null | tr '\n' ' ')
    [ "$got" = "$2" ] && pass "$1: ran [$2]" || fail "$1: ran [$got], want [$2]"
}

echo "--- fix round: the run the round follows"
CR="$WORKDIR/carry.rec"
FLAKY="$WORKDIR/flaky.mode"
CMDS=$(jq -cn --arg f "$CR" --arg m "$FLAKY" '{
    chk: {run: ["bin/recenv.sh", $f, "chk"], each: "skills/*"},
    plain: {run: ["bin/recenv.sh", $f, "plain"]},
    flaky: {run: ["bin/flaky.sh", $m, $f]}}')
CARRY_ENTRIES='[{"paths": ["skills/**"], "commands": ["chk"]}, {"paths": ["top.txt"], "commands": ["plain", "flaky"]}]'
# carry_repo <name>: a repository with the carry map and its two fixtures,
# uncommitted, so the branch's first change commits them.
carry_repo() {
    mkrepo "$1" "$(map "$CMDS" "$CARRY_ENTRIES")"
    printf '#!/bin/sh\nrec=$1; shift\nprintf "%%s base=%%s\\n" "$*" "${SHIRABE_VERIFY_BASE-}" >> "$rec"\n' > bin/recenv.sh
    printf '#!/bin/sh\nprintf "flaky base=%%s\\n" "${SHIRABE_VERIFY_BASE-}" >> "$2"\n[ "$(cat "$1")" = pass ]\n' > bin/flaky.sh
    chmod +x bin/recenv.sh bin/flaky.sh
}
carry_repo carry
echo fail > "$FLAKY"
change skills/a/f.txt skills/b/f.txt top.txt
start s-orig
settle s-orig
expect_rc "the run a fix round follows, flaky failing" 1
ran "the run a fix round follows" "chk a base= chk b base= flaky base= plain base= "
DONE_HEAD=$(git rev-parse HEAD)

echo "--- fix round: a fix touching one skill"
rm -f "$CR"
echo pass > "$FLAKY"
fix_round s-orig-fix-1 s-orig 1 "$DONE_HEAD"
change skills/a/f.txt
start s-orig-fix-1
grep -q 'fix round: carried 2 check(s) s-orig passed' "$WORKDIR/start.out" \
    && pass "fix round: --start says what it carried" || fail "fix round: --start's stderr: $(cat "$WORKDIR/start.out")"
settle s-orig-fix-1
expect_rc "a fix round whose carried checks stand beside passed ones" 0
expect_no_finding "a fix round whose carried checks stand beside passed ones"
ran "a fix round touching skills/a runs that skill's check with the round's base, and the check the run failed" \
    "chk a base=$DONE_HEAD flaky base= "
expect_check "a fix round touching skills/a" s-orig-fix-1 chk:a '.outcome == "passed" and (has("carried_from") | not)'
expect_check "a fix round touching skills/a" s-orig-fix-1 chk:b \
    ".outcome == \"carried\" and .carried_from == {session: \"s-orig\", head: \"$DONE_HEAD\"}
     and .exit_status == 0 and .duration_secs == 0 and .not_started == false and .argv[-1] == \"b\" and .id == \"chk\""
expect_check "a fix round touching skills/a" s-orig-fix-1 plain \
    ".outcome == \"carried\" and .carried_from == {session: \"s-orig\", head: \"$DONE_HEAD\"}"
expect_check "a check the run failed runs again" s-orig-fix-1 flaky '.outcome == "passed"'
jq -e '[.commands[].check] == ["chk:a", "chk:b", "plain", "flaky"]' "$(result_of s-orig-fix-1)" >/dev/null 2>&1 \
    && pass "fix round: the result holds the full run's checks, in the map's order" \
    || fail "fix round: the result's checks: $(jq -c '[.commands[].check]' "$(result_of s-orig-fix-1)" 2>&1)"
FIX1_HEAD=$(git rev-parse HEAD)

echo "--- fix round: a second skill touched"
rm -f "$CR"
change skills/b/f.txt
start s-orig-fix-1
settle s-orig-fix-1
expect_rc "a fix round touching two skills" 0
ran "a fix round touching skills/a and skills/b runs both skills' checks" \
    "chk a base=$DONE_HEAD chk b base=$DONE_HEAD flaky base= "
expect_check "a fix round touching two skills" s-orig-fix-1 plain '.outcome == "carried"'
FIX1_HEAD2=$(git rev-parse HEAD)

echo "--- fix round: a second round follows the first"
# Round 2's base is the head round 1 left; the original's fix_rounds.jsonl
# names round 1, so that is the run round 2 follows.
rm -f "$CR"
printf '%s\n%s\n' \
    "$(jq -cn --arg h "$DONE_HEAD" '{round: 1, session: "s-orig-fix-1", base: $h, ts: "t"}')" \
    "$(jq -cn --arg h "$FIX1_HEAD2" '{round: 2, session: "s-orig-fix-2", base: $h, ts: "t"}')" \
    > "$KOTO_STUB_STORE/s-orig/fix_rounds.jsonl"
fix_round s-orig-fix-2 s-orig 2 "$FIX1_HEAD2"
start s-orig-fix-2
settle s-orig-fix-2
expect_rc "a second round with no change of its own" 0
ran "a second round with no change of its own runs nothing" ""
for c in chk:a chk:b plain flaky; do
    expect_check "a second round" s-orig-fix-2 "$c" \
        ".outcome == \"carried\" and .carried_from == {session: \"s-orig-fix-1\", head: \"$FIX1_HEAD2\"}"
done

echo "--- fix round: a run with no result at all"
# s-ghost never verified, so it has no result at the round's base or before.
rm -f "$CR"
fix_round s-nobase s-ghost 1 "$FIX1_HEAD"
start s-nobase
grep -q 'has no verification result at the round' "$WORKDIR/start.out" \
    && pass "no parent result: --start says nothing is carried" || fail "no parent result: --start's stderr: $(cat "$WORKDIR/start.out")"
settle s-nobase
expect_rc "a fix round with no parent result at its base" 0
ran "a fix round with no parent result at its base runs everything" "chk a base= chk b base= flaky base= plain base= "
jq -e '[.commands[] | select(.outcome == "carried" or has("carried_from"))] | length == 0' "$(result_of s-nobase)" >/dev/null 2>&1 \
    && pass "no parent result: no record is carried" || fail "no parent result: a record was carried"

echo "--- fix round: --fresh and SHIRABE_VERIFY_FULL=1 carry nothing"
rm -f "$CR"
fix_round s-fresh s-orig 1 "$DONE_HEAD" '{"fresh": true}'
start s-fresh
grep -q 'fresh: true' "$WORKDIR/start.out" \
    && pass "fresh: --start says why nothing is carried" || fail "fresh: --start's stderr: $(cat "$WORKDIR/start.out")"
settle s-fresh
expect_rc "a fresh fix round" 0
ran "a fresh fix round runs everything, with no base" "chk a base= chk b base= flaky base= plain base= "
jq -e '[.commands[] | select(.outcome == "carried")] | length == 0' "$(result_of s-fresh)" >/dev/null 2>&1 \
    && pass "fresh: no record is carried" || fail "fresh: a record was carried"

rm -f "$CR"
fix_round s-full s-orig 1 "$DONE_HEAD"
SHIRABE_VERIFY_FULL=1 start s-full
grep -q 'SHIRABE_VERIFY_FULL=1' "$WORKDIR/start.out" \
    && pass "SHIRABE_VERIFY_FULL=1: --start says why nothing is carried" || fail "full: --start's stderr: $(cat "$WORKDIR/start.out")"
settle s-full
expect_rc "a fix round under SHIRABE_VERIFY_FULL=1" 0
ran "a fix round under SHIRABE_VERIFY_FULL=1 runs everything, with no base" "chk a base= chk b base= flaky base= plain base= "
jq -e '[.commands[] | select(.outcome == "carried")] | length == 0' "$(result_of s-full)" >/dev/null 2>&1 \
    && pass "SHIRABE_VERIFY_FULL=1: no record is carried" || fail "SHIRABE_VERIFY_FULL=1: a record was carried"

echo "--- the verdict on carried records"
# Results written by hand at this head, from the second round's: every record
# carried, passed and carried mixed, and a carried record beside a failed one.
CARRY_RES=$(result_of s-orig-fix-2)
# verdict_on <session> <jq edit>: write the edited result as <session>'s and
# take its verdict.
verdict_on() {
    local res
    res=$(result_of "$1")
    mkdir -p "$(dirname "$res")"
    jq "$2" "$CARRY_RES" > "$res"
    verdict "$1"
}
verdict_on s-cv-carried '.'
expect_rc "every record carried" 0
expect_no_finding "every record carried"
verdict_on s-cv-mixed '.commands |= map(if .check == "chk:a" then .outcome = "passed" | del(.carried_from) else . end)'
expect_rc "passed and carried records" 0
verdict_on s-cv-failed '.commands |= map(if .check == "flaky" then .outcome = "failed" | .exit_status = 3 | del(.carried_from) else . end)'
expect_rc "a carried record beside a failed one" 1
expect_rule "a carried record beside a failed one" verification/command-failed

echo "--- fix round: shared code reruns the full selection"
# s-orig-fix-2 passed or carried everything at this head. A round whose diff
# touches scripts/lib/x.sh (outside every skill, and matched by no entry)
# carries nothing.
rm -f "$CR"
SHARED_BASE=$(git rev-parse HEAD)
fix_round s-shared s-orig 3 "$SHARED_BASE"
printf '%s\n' "$(jq -cn --arg h "$SHARED_BASE" '{round: 3, session: "s-shared", base: $h, ts: "t"}')" \
    >> "$KOTO_STUB_STORE/s-orig/fix_rounds.jsonl"
change scripts/lib/x.sh
start s-shared
grep -qF 'touches shared code (scripts/lib/x.sh)' "$WORKDIR/start.out" \
    && pass "shared code: --start says the round reruns the full selection" \
    || fail "shared code: --start's stderr: $(cat "$WORKDIR/start.out")"
settle s-shared
expect_rc "a fix round touching scripts/lib/x.sh" 0
ran "a fix round touching scripts/lib/x.sh runs everything, with no base" "chk a base= chk b base= flaky base= plain base= "
jq -e '[.commands[] | select(.outcome == "carried")] | length == 0' "$(result_of s-shared)" >/dev/null 2>&1 \
    && pass "shared code: no record is carried" || fail "shared code: a record was carried"

# The next round touches only one skill's files, so it still carries the rest.
rm -f "$CR"
SKILL_BASE=$(git rev-parse HEAD)
fix_round s-skillonly s-shared 1 "$SKILL_BASE"
change skills/a/g.txt
start s-skillonly
settle s-skillonly
expect_rc "a fix round touching only skills/a after the shared round" 0
ran "a fix round touching only skills/a runs that skill's check and carries the other skills" "chk a base=$SKILL_BASE "
expect_check "a fix round touching only skills/a" s-skillonly chk:b \
    ".outcome == \"carried\" and .carried_from == {session: \"s-shared\", head: \"$SKILL_BASE\"}"

echo "--- fix round: shared code in a list of paths too long for one argument"
# 2,500 paths of about 80 characters in skills/a, past the 128 KiB Linux allows
# one argument, and one path outside it, which still means nothing is carried.
rm -f "$CR"
LONG_BASE=$(git rev-parse HEAD)
fix_round s-long s-skillonly 1 "$LONG_BASE"
mkdir -p skills/a/a-directory-with-a-name-that-is-long-enough-to-matter
(cd skills/a/a-directory-with-a-name-that-is-long-enough-to-matter \
    && awk 'BEGIN { for (i = 1; i <= 2500; i++) { f = sprintf("a-file-%05d.txt", i); print i > f; close(f) } }')
change scripts/lib/y.sh
start s-long
grep -qF 'touches shared code (scripts/lib/y.sh)' "$WORKDIR/start.out" \
    && pass "a long list with shared code: --start says the round reruns the full selection" \
    || fail "a long list with shared code: --start's stderr: $(head -c 600 "$WORKDIR/start.out")"
settle s-long
expect_rc "a fix round of 2,500 files and scripts/lib/y.sh" 0
ran "a fix round of 2,500 files and scripts/lib/y.sh runs everything, with no base" "chk a base= chk b base= flaky base= plain base= "
jq -e '[.commands[] | select(.outcome == "carried")] | length == 0' "$(result_of s-long)" >/dev/null 2>&1 \
    && pass "a long list with shared code: no record is carried" || fail "a long list with shared code: a record was carried"

echo "--- fix round: the parent verified an earlier head"
# s-anc verified at ANC1; a later commit touching skills/b is the head the
# round starts from. The round finds the result at ANC1, an ancestor of its
# base, and the commit after it is the round's own change: chk:b runs with
# ANC1 as its base, the rest carry from ANC1.
rm -f "$CR"
echo pass > "$FLAKY"
carry_repo anc
change skills/a/f.txt skills/b/f.txt top.txt
start s-anc
settle s-anc
expect_rc "the run verified at its earlier head" 0
ANC1=$(git rev-parse HEAD)
change skills/b/f.txt
ANC_BASE=$(git rev-parse HEAD)
rm -f "$CR"
fix_round s-anc-fix-1 s-anc 1 "$ANC_BASE"
start s-anc-fix-1
grep -qF "carrying from its result at $ANC1, an ancestor of it" "$WORKDIR/start.out" \
    && pass "an earlier verified head: --start names the result it carries from" \
    || fail "an earlier verified head: --start's stderr: $(cat "$WORKDIR/start.out")"
settle s-anc-fix-1
expect_rc "a fix round whose parent verified an earlier head" 0
ran "a commit after the parent's verified head runs that skill's check from that head" "chk b base=$ANC1 "
for c in chk:a plain flaky; do
    expect_check "an earlier verified head" s-anc-fix-1 "$c" \
        ".outcome == \"carried\" and .carried_from == {session: \"s-anc\", head: \"$ANC1\"}"
done

echo "--- fix round: no result at an ancestor of the base"
# The base is main's commit, which the parent's verified head descends from,
# not the other way round: no result counts, and everything runs.
rm -f "$CR"
fix_round s-anc-fix-old s-anc 1 "$(git rev-parse main)"
start s-anc-fix-old
grep -qF 'or at a done head before it' "$WORKDIR/start.out" \
    && pass "no ancestor result: --start says nothing is carried" \
    || fail "no ancestor result: --start's stderr: $(cat "$WORKDIR/start.out")"
settle s-anc-fix-old
expect_rc "a fix round with no ancestor result" 0
ran "a fix round with no ancestor result runs everything" "chk a base= chk b base= flaky base= plain base= "

echo "--- fix round: a check that did not pass at this commit is not carried"
# s-again passed everything at AGAIN_BASE, and the rounds below touch skills/a
# alone, so their diff carries chk:b, plain and flaky. The full run by hand at
# the round's head is what finds flaky failing there.
echo pass > "$FLAKY"
carry_repo again
change skills/a/f.txt skills/b/f.txt top.txt
start s-again
settle s-again
expect_rc "the run the next rounds follow" 0
AGAIN_BASE=$(git rev-parse HEAD)
change skills/a/f.txt
RAN_CARRY="chk a base=$AGAIN_BASE flaky base= "
RAN_FULL="chk a base= chk b base= flaky base= plain base= "

# by_hand <session>: a round of s-again whose first run at this head is a full
# one started by hand, flaky failing.
by_hand() {
    echo fail > "$FLAKY"
    rm -f "$CR"
    fix_round "$1" s-again 1 "$AGAIN_BASE"
    SHIRABE_VERIFY_FULL=1 start "$1"
    settle "$1"
    expect_rc "$1: the full run by hand" 1
    rm -f "$CR"
}
# again_start <session> <mode>: the next start, flaky in <mode>, settled.
again_start() {
    echo "$2" > "$FLAKY"
    rm -f "$CR"
    start "$1"
    settle "$1"
}
# rerun_asked <session>: the request that archives the result on that start.
rerun_asked() { printf 'a flake' > "$KOTO_STUB_STORE/$1/verification_rerun_request"; }
# ag_dir <session>: the head directory of its result.
ag_dir() { dirname "$(result_of "$1")"; }
# says <label> <text>: the last --start's stderr holds <text>.
says() {
    if grep -qF -- "$2" "$WORKDIR/start.out"; then pass "$1: --start says [$2]"
    else fail "$1: --start doesn't say [$2]: $(head -c 800 "$WORKDIR/start.out")"; fi
}

by_hand s-ag-fail
rerun_asked s-ag-fail
again_start s-ag-fail fail
expect_rc "failed at this commit, still failing" 1
expect_rule "failed at this commit, still failing" verification/command-failed
ran "failed at this commit" "$RAN_CARRY"
says "failed at this commit" "not carried: flaky (it failed in attempt 1 at this commit)"
says "failed at this commit" "(it failed in attempt 1 at this commit); to be run in full"
expect_check "failed at this commit" s-ag-fail flaky '.outcome == "failed"'
expect_check "a check that passed in the failed attempt" s-ag-fail plain '.outcome == "carried"'
rerun_asked s-ag-fail
again_start s-ag-fail pass
expect_rc "failed twice at this commit, now passing" 0
ran "failed twice at this commit" "$RAN_CARRY"
says "failed twice at this commit" "it failed in attempt 2 at this commit"
expect_check "failed twice at this commit, now passing" s-ag-fail flaky '.outcome == "passed"'

echo "--- fix round: a newer attempt that passed the check"
# Attempt 3 passed flaky, so once its result is archived too the round carries
# it again. The archive takes only a result that isn't a pass, so chk:a's
# record is made one.
jq '.commands |= map(if .check == "chk:a" then .outcome = "failed" | .exit_status = 3 else . end)' \
    "$(result_of s-ag-fail)" > "$WORKDIR/again.json"
AG_HD=$(ag_dir s-ag-fail)
mv "$WORKDIR/again.json" "$AG_HD/attempts/3/result.json"
rm -f "$AG_HD/result.json"
jq -c '{attempt: 3, folder: 3, head, merge_base, status, reason: "again", exit: 1, archived_at: "2026-01-01T00:00:00Z",
        commands: [.commands[] | {id, exit_status, timed_out, duration_secs, log: null}]}' \
    "$AG_HD/attempts/3/result.json" >> "$KOTO_STUB_STORE/s-ag-fail/verification_attempts"
again_start s-ag-fail fail
expect_check "failed, then passed at this commit" s-ag-fail flaky '.outcome == "carried"'
ran "failed, then passed at this commit" "chk a base=$AGAIN_BASE "

echo "--- fix round: the failed result moved aside"
by_hand s-ag-moved
mv "$(result_of s-ag-moved)" "$WORKDIR/aside.json"
again_start s-ag-moved fail
expect_rc "the failed result moved aside" 1
ran "the failed result moved aside: nothing says what passed, so everything runs" "$RAN_FULL"
says "the failed result moved aside" "attempt 1 at this commit was to run it and has no result: it was stopped, or its result is gone"
says "a check that would have run on the round's base" "not narrowed to the round's changes: chk:a (attempt 1"

echo "--- fix round: a check no attempt at this commit ran is carried"
# The first attempt is the round's own, so it carried plain and flaky. Its
# result moved aside says nothing against them.
echo pass > "$FLAKY"
rm -f "$CR"
fix_round s-ag-own s-again 1 "$AGAIN_BASE"
start s-ag-own
settle s-ag-own
expect_rc "the round's own first run" 0
ran "the round's own first run" "chk a base=$AGAIN_BASE "
rm -f "$(result_of s-ag-own)"
again_start s-ag-own fail
expect_rc "an attempt that only carried the check" 0
ran "an attempt that only carried the check: chk:a alone, on the round's base" "chk a base=$AGAIN_BASE "
expect_check "an attempt that only carried the check" s-ag-own flaky '.outcome == "carried"'

echo "--- fix round: an attempt from before each kept its own run.json"
# Attempts made by an earlier version have no copy of run.json in their folder.
# The start goes on: what the attempt ran can't be told, so each check runs.
by_hand s-ag-old
AG_HD=$(ag_dir s-ag-old)
rm -f "$AG_HD/attempts/1/run.json" "$AG_HD/run.json" "$(result_of s-ag-old)"
again_start s-ag-old fail
expect_rc "an older attempt with no result" 1
ran "an older attempt with no result" "$RAN_FULL"
says "an older attempt with no result" "nothing left of it says which checks it ran"
# One that was archived is read from its result and ledger line.
by_hand s-ag-oldarc
rerun_asked s-ag-oldarc
rm -f "$(ag_dir s-ag-oldarc)/attempts/1/run.json"
again_start s-ag-oldarc fail
expect_rc "an older attempt that was archived" 1
ran "an older attempt that was archived" "$RAN_CARRY"

echo "--- fix round: a history that can't be read runs the checks"
# hist_bad <session> <text>: the next start runs everything, says <text>, and
# the verdict is flaky's failure.
hist_bad() {
    again_start "$1" fail
    expect_rc "$1" 1
    ran "$1" "$RAN_FULL"
    says "$1" "$2"
}
# archived_by_hand <session>: by_hand, then its result archived.
archived_by_hand() {
    by_hand "$1"
    "$START" --archive --session "$1" --reason "a flake" >"$WORKDIR/archive.out" 2>&1 \
        || fail "$1: the attempt did not archive: $(cat "$WORKDIR/archive.out")"
}
archived_by_hand s-ag-cut
printf '{"commands": [' > "$(ag_dir s-ag-cut)/attempts/1/result.json"
hist_bad s-ag-cut "the result of attempt 1 at this commit can not be read"
archived_by_hand s-ag-differs
AG_HD=$(ag_dir s-ag-differs)
jq '.commands |= map(.exit_status = 0 | .outcome = "passed")' "$AG_HD/attempts/1/result.json" > "$WORKDIR/again.json"
mv "$WORKDIR/again.json" "$AG_HD/attempts/1/result.json"
hist_bad s-ag-differs "the ledger and the result of attempt 1 at this commit disagree"
archived_by_hand s-ag-gone
AG_HD=$(ag_dir s-ag-gone)
rm -rf "${AG_HD:?}/attempts/1"
hist_bad s-ag-gone "nothing left of it says which checks it ran"

echo "--- fix round: a failure, then an attempt cut off"
# Attempt 2 was stopped before its first command, so attempt 1's failure is
# still flaky's newest result.
archived_by_hand s-ag-stop
start s-ag-stop
settle s-ag-stop
AG_HD=$(ag_dir s-ag-stop)
rm -f "$AG_HD/result.json"
jq -c '.state = "waiting" | .commands = []' "$AG_HD/attempts/2/units.json" > "$WORKDIR/again.json"
mv "$WORKDIR/again.json" "$AG_HD/attempts/2/units.json"
again_start s-ag-stop fail
expect_rc "failed, then cut off before anything ran" 1
ran "failed, then cut off before anything ran" "$RAN_CARRY"
says "failed, then cut off before anything ran" "it failed in attempt 1 at this commit"

echo "--- fix round: an attempt stopped by TERM while it waited to start"
# stopped_waiting <session>: the next start, whose supervisor waits on a live
# removal and is stopped there by TERM. What it leaves counts only while its
# result is in place, so the result is moved aside after the next --start has
# been seen to reuse it. .entries is the last file the supervisor makes before
# it sets its traps.
stopped_waiting() {
    local n=0 sup hd res left
    res=$(result_of "$1")
    hd=$(ag_dir "$1")
    live_record
    rm -f "$CR"
    start "$1"
    sup=$(readlink "$hd/lock")
    while [ ! -e "$hd/.entries" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    sleep 1
    if [ -z "$sup" ] || ! kill -TERM "$sup"; then
        fail "$1: no supervisor to stop (lock [$sup])"
    fi
    n=0
    while kill -0 "$sup" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    release_record
    if jq -e '.status == "supervisor-error" and .commands == []' "$res" >/dev/null \
        && jq -e '.state == "waiting"' "$hd/attempts/$2/units.json" >/dev/null; then
        pass "$1: stopped while it waited: a result with no commands, and a note that says waiting"
    else
        left=$(cat "$res" "$hd/attempts/$2/units.json" 2>&1)
        fail "$1: stopped while it waited: ${left:0:600}"
    fi
    cp "$res" "$WORKDIR/stopped.json"
    start "$1"
    if cmp -s "$res" "$WORKDIR/stopped.json" && [ ! -e "$CR" ]; then
        pass "$1: the next --start reuses that result and runs nothing"
    else fail "$1: the next --start didn't reuse the result: $(head -c 300 "$res")"; fi
    if "$START" --archive --session "$1" --reason "a flake" >"$WORKDIR/archive.out" 2>&1; then
        fail "$1: a result with no commands was archived"
    else pass "$1: that result can't be archived for a re-run"; fi
    rm -f "$res"
}
echo pass > "$FLAKY"
fix_round s-ag-wait s-again 1 "$AGAIN_BASE"
stopped_waiting s-ag-wait 1
again_start s-ag-wait fail
expect_rc "stopped while it waited, no older attempt" 0
ran "stopped while it waited, no older attempt: flaky is carried" "chk a base=$AGAIN_BASE "
expect_check "stopped while it waited, no older attempt" s-ag-wait flaky '.outcome == "carried"'
archived_by_hand s-ag-waitold
stopped_waiting s-ag-waitold 2
again_start s-ag-waitold fail
expect_rc "stopped while it waited, after a failure" 1
ran "stopped while it waited, after a failure" "$RAN_CARRY"
says "stopped while it waited, after a failure" "it failed in attempt 1 at this commit"

echo "--- fix round: a plan that took the check for carried"
# The plan was made before the full run by hand, so it places chk:a alone. No
# hosted job was asked for flaky, and it still runs here.
by_hand s-ag-plan
rerun_asked s-ag-plan
jq -cn --arg h "$(git rev-parse HEAD)" --arg mb "$(git merge-base main HEAD)" \
    '{resolution: "hosted-ci", head: $h, merge_base: $mb, placements: [{check: "chk:a", place: "local_only"}]}' \
    > "$KOTO_STUB_STORE/s-ag-plan/verification_plan"
again_start s-ag-plan fail
expect_rc "a plan that took the check for carried" 1
ran "a plan that took the check for carried" "$RAN_CARRY"
says "a plan that took the check for carried" \
    "starting only the local-only commands: chk:a; and, since the plan took them for carried: flaky"

# A plan whose one local check is carried leaves only the check it missed.
jq -cn --arg h "$(git rev-parse HEAD)" --arg mb "$(git merge-base main HEAD)" \
    '{resolution: "hosted-ci", head: $h, merge_base: $mb, placements: [{check: "plain", place: "local_only"}]}' \
    > "$KOTO_STUB_STORE/s-ag-plan/verification_plan"
rerun_asked s-ag-plan
again_start s-ag-plan fail
says "a plan whose local checks are all carried" \
    "starting only the checks the plan took for carried: flaky"

echo "--- fix round: a plan that leaves the check to a hosted job"
# This plan was made after the full run by hand, so it placed flaky too.
by_hand s-ag-hosted
rerun_asked s-ag-hosted
jq -cn --arg h "$(git rev-parse HEAD)" --arg mb "$(git merge-base main HEAD)" \
    '{resolution: "hosted-ci", head: $h, merge_base: $mb,
      placements: [{check: "chk:a", place: "local_only"}, {check: "flaky", place: "hosted"}]}' \
    > "$KOTO_STUB_STORE/s-ag-hosted/verification_plan"
again_start s-ag-hosted fail
ran "a check the plan leaves to a hosted job" "chk a base=$AGAIN_BASE "
if jq -e 'any(.commands[]; .check == "flaky") | not' "$(result_of s-ag-hosted)" >/dev/null; then
    pass "a check the plan leaves to a hosted job: it isn't recorded as carried"
else fail "a check the plan leaves to a hosted job: $(jq -c .commands "$(result_of s-ag-hosted)")"; fi

echo "--- fix round: --plan after the full run by hand"
by_hand s-ag-planned
"$START" --plan --session s-ag-planned > "$WORKDIR/plan.out" 2>&1
if jq -e '([.started[].check] | sort) == ["chk:a", "flaky"]
          and ([.carried[].check] | sort) == ["chk:b", "plain"]' \
    "$KOTO_STUB_STORE/s-ag-planned/verification_plan" >/dev/null; then
    pass "--plan after a failed full run: the failed check counts as started, the rest as carried"
else fail "--plan after a failed full run: $(cat "$KOTO_STUB_STORE/s-ag-planned/verification_plan" "$WORKDIR/plan.out")"; fi

# --- the lock, the state directories ------------------------------------------------------

echo "--- a stale lock"
mkrepo lock "$(map "{\"ok\": $(rec "$WORKDIR/lock.rec" ok)}" '[]' '["ok"]')"
change top.txt
RES=$(result_of s-lock)
mkdir -p "$(dirname "$RES")"
sh -c 'exit 0' &
DEAD=$!
wait "$DEAD"
ln -s "$DEAD" "$(dirname "$RES")/lock"
start s-lock
settle s-lock
expect_rc "a stale lock whose process is gone" 0
[ -e "$WORKDIR/lock.rec" ] && pass "a stale lock does not block a new start" || fail "the stale lock blocked the start"

# --start stopped partway: SHIRABE_VERIFICATION_TEST_PAUSE stops it at a named
# point, the case kills it there with KILL (what koto does to an action's
# process group past its limit) and checks what the next --start does. The
# command waits for a marker file, so a supervisor lives as long as the case
# needs it to.
GATED="$WORKDIR/gated.sh"
cat > "$GATED" <<'EOF'
#!/bin/sh
# Record the start, then wait for the marker, for at most 60 seconds.
printf 'started\n' >> "$1"
n=0
while [ ! -e "$2" ] && [ "$n" -lt 600 ]; do
    sleep 0.1
    n=$((n + 1))
done
EOF
chmod +x "$GATED"

# gated_map <rec> <marker>: a map whose one command is the gated fixture.
gated_map() {
    map "$(jq -cn --arg c "$GATED" --arg r "$1" --arg m "$2" '{gated: {run: [$c, $r, $m], timeout_secs: 120}}')" '[]' '["gated"]'
}

# wait_file <path>: true once <path> exists, waiting at most 10 seconds.
wait_file() {
    local n=0
    while [ ! -e "$1" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    [ -e "$1" ]
}

# paused_start <session> <point>: --start in the background, armed to stop at
# <point>; sets PS_PID and PS_DIR. False when it doesn't reach the point.
paused_start() {
    PS_DIR="$WORKDIR/pause-$1"
    mkdir -p "$PS_DIR"
    : > "$PS_DIR/$2.wait"
    SHIRABE_VERIFICATION_TEST_PAUSE="$PS_DIR" "$START" --start --session "$1" >"$WORKDIR/ps-$1.out" 2>&1 &
    PS_PID=$!
    wait_file "$PS_DIR/$2.reached"
}

# rec_count <rec>: how many times the gated command started.
rec_count() { grep -c . "$1" 2>/dev/null || true; }

echo "--- a --start killed after its supervisor started"
SK_REC="$WORKDIR/sk.rec"
SK_GO="$WORKDIR/sk.go"
mkrepo startkill "$(gated_map "$SK_REC" "$SK_GO")"
change top.txt
HD=$(dirname "$(result_of s-startkill)")
if paused_start s-startkill started && wait_file "$SK_REC"; then
    kill -KILL "$PS_PID" 2>/dev/null
    wait "$PS_PID" 2>/dev/null
    "$START" --start --session s-startkill >"$WORKDIR/sk2.out" 2>&1
    SK_RC=$?
    SK_LOCK=$(readlink "$HD/lock" 2>/dev/null)
    SK_CMD=""
    case "$SK_LOCK" in ''|*[!0-9]*) ;; *) SK_CMD=$(ps -p "$SK_LOCK" -o command= 2>/dev/null) ;; esac
    if [ "$SK_RC" -eq 0 ] && [ ! -e "$HD/attempts/2" ] && jq -e '.attempt == 1' "$HD/run.json" >/dev/null 2>&1 \
        && case "$SK_CMD" in *run-verification.sh*) true ;; *) false ;; esac; then
        pass "startkill: the lock names the live supervisor, and the next --start starts no second attempt"
    else
        fail "startkill: the next --start exited $SK_RC; lock [$SK_LOCK] is [$SK_CMD]; run.json attempt [$(jq -c .attempt "$HD/run.json" 2>&1)]; attempts/ holds [$(ls "$HD/attempts" 2>/dev/null | tr '\n' ' ')]"
    fi
else
    fail "startkill: --start never stopped after its supervisor started, or the command never ran"
fi
: > "$SK_GO"
settle s-startkill
expect_rc "startkill: the suite finishes" 0
[ "$(rec_count "$SK_REC")" = 1 ] && pass "startkill: the command ran once" \
    || fail "startkill: the command ran $(rec_count "$SK_REC") times"

echo "--- a --start killed while its supervisor is held"
HE_REC="$WORKDIR/he.rec"
HE_GO="$WORKDIR/he.go"
mkrepo held "$(gated_map "$HE_REC" "$HE_GO")"
change top.txt
HD=$(dirname "$(result_of s-held)")
if paused_start s-held held; then
    # The lock names the held supervisor, and attempts/1 and run.json exist.
    HE_SUP=$(readlink "$HD/lock" 2>/dev/null)
    HE_CMD=""
    case "$HE_SUP" in ''|*[!0-9]*) ;; *) HE_CMD=$(ps -p "$HE_SUP" -o command= 2>/dev/null) ;; esac
    kill -KILL "$PS_PID" 2>/dev/null
    wait "$PS_PID" 2>/dev/null
    n=0
    while [ -n "$HE_CMD" ] && kill -0 "$HE_SUP" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    if case "$HE_CMD" in *run-verification.sh*) true ;; *) false ;; esac \
        && ! kill -0 "$HE_SUP" 2>/dev/null && [ ! -e "$HD/lock" ] && [ ! -e "$HD/result.json" ] && [ ! -e "$HE_REC" ]; then
        pass "held: the held supervisor reads end of file, removes its lock and exits, and nothing runs"
    else
        fail "held: lock [$HE_SUP] was [$HE_CMD]; after the kill the lock is [$(readlink "$HD/lock" 2>/dev/null)], result.json $( [ -e "$HD/result.json" ] && echo present || echo absent), the command ran $(rec_count "$HE_REC") times"
    fi
else
    fail "held: --start never stopped with its supervisor held"
fi
: > "$HE_GO"
start s-held
settle s-held
expect_rc "held: the next --start runs the suite" 0
if jq -e '.attempt == 2' "$HD/run.json" >/dev/null 2>&1 && [ -d "$HD/attempts/1" ] && [ "$(rec_count "$HE_REC")" = 1 ]; then
    pass "held: it runs in the next attempt folder, attempt 2, and the command ran once"
else
    fail "held: run.json attempt [$(jq -c .attempt "$HD/run.json" 2>&1)]; attempts/ holds [$(ls "$HD/attempts" 2>/dev/null | tr '\n' ' ')]; the command ran $(rec_count "$HE_REC") times"
fi

echo "--- a supervisor that finishes while another --start is on its way to the lock"
FL_REC="$WORKDIR/fl.rec"
FL_GO="$WORKDIR/fl.go"
mkrepo finlock "$(gated_map "$FL_REC" "$FL_GO")"
change top.txt
HD=$(dirname "$(result_of s-finlock)")
start s-finlock
if wait_file "$FL_REC" && paused_start s-finlock lock; then
    # The first supervisor writes its result, then removes its lock, while
    # the second --start has read no result and not yet looked at the lock.
    : > "$FL_GO"
    n=0
    while { [ ! -f "$HD/result.json" ] || [ -e "$HD/lock" ]; } && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    : > "$PS_DIR/lock.go"
    wait "$PS_PID"
    FL_RC=$?
    if [ "$FL_RC" -eq 0 ] && [ ! -e "$HD/attempts/2" ] && jq -e '.attempt == 1' "$HD/run.json" >/dev/null 2>&1 \
        && [ "$(rec_count "$FL_REC")" = 1 ]; then
        pass "finlock: the second --start finds the result under the lock and starts no second attempt"
    else
        fail "finlock: the second --start exited $FL_RC; run.json attempt [$(jq -c .attempt "$HD/run.json" 2>&1)]; attempts/ holds [$(ls "$HD/attempts" 2>/dev/null | tr '\n' ' ')]; the command ran $(rec_count "$FL_REC") times"
    fi
else
    fail "finlock: the first command never ran, or the second --start never stopped before the lock"
fi
settle s-finlock
expect_rc "finlock: the result stands" 0

echo "--- directory modes and pruning"
mkrepo prune "$(map "{\"ok\": $(rec "$WORKDIR/prune.rec" ok)}" '[]' '["ok"]')"
n=0
while [ "$n" -lt 12 ]; do
    change top.txt
    "$START" --start --session s-prune >/dev/null 2>&1
    settle s-prune
    n=$((n + 1))
done
mode_of() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
SDIR="$XDG_STATE_HOME/shirabe/verification/s-prune"
BAD=""
for d in "$XDG_STATE_HOME/shirabe" "$XDG_STATE_HOME/shirabe/verification" "$SDIR" "$SDIR"/*; do
    [ "$(mode_of "$d")" = 700 ] || BAD="$BAD $d=$(mode_of "$d")"
done
[ -z "$BAD" ] && pass "every state directory has mode 0700" || fail "directories not 0700:$BAD"
COUNT=$(ls "$SDIR" | wc -l | tr -d ' ')
[ "$COUNT" -eq 10 ] && pass "twelve heads leave ten head directories" || fail "twelve heads left $COUNT directories"
[ -d "$SDIR/$(git rev-parse HEAD)" ] && pass "the current head's directory is kept" || fail "the current head's directory was pruned"

# --- the bound on --start ------------------------------------------------------------------

echo "--- the bound on --start"
[ "$(start_bound_ms 100)" -eq "$START_FLOOR_MS" ] && pass "a quick reference bounds --start at the floor" \
    || fail "a 100ms reference gives a bound of $(start_bound_ms 100)ms, want ${START_FLOOR_MS}ms"
[ "$(start_bound_ms 1000)" -eq $((START_MULT * 1000)) ] && pass "a slower reference scales the bound" \
    || fail "a 1000ms reference gives a bound of $(start_bound_ms 1000)ms, want $((START_MULT * 1000))ms"
[ "$(start_bound_ms 60000)" -eq "$START_CEILING_MS" ] && pass "however slow the reference, the bound stops at the ceiling" \
    || fail "a 60000ms reference gives a bound of $(start_bound_ms 60000)ms, want ${START_CEILING_MS}ms"

# A --start that waits for the commands it starts. Its command naps a second
# past the bound timed_start hands it, so it is late however loaded the host
# is. That it waited is for the check by order, below, to say.
SLOW_START="$WORKDIR/slow-start.sh"
cat > "$SLOW_START" <<EOF
#!/bin/sh
NAP_SECS=\$(( START_BOUND_MS / 1000 + 1 ))
export NAP_SECS
"$START" "\$@" || exit \$?
n=0
while [ "\$n" -lt 240 ]; do
    "$VERDICT" --verdict --session "\$3" >/dev/null 2>&1
    [ \$? -ne 75 ] && exit 0
    n=\$((n + 1))
    sleep 0.25
done
exit 0
EOF
chmod +x "$SLOW_START"
mkrepo slowstart "$(map '{"nap": {"run": ["bin/nap.sh"], "timeout_secs": 60}}' '[]' '["nap"]')"
change top.txt
timed_start "$SLOW_START" s-slowstart
[ "$START_RC" -eq 0 ] || fail "the slow --start exited $START_RC: $(cat "$WORKDIR/start.out")"
if [ "$START_MS" -gt "$BOUND_MS" ]; then
    pass "a --start that waits for its commands trips the bound (${START_MS}ms against ${BOUND_MS}ms)"
else
    fail "a --start that waits for its commands took ${START_MS}ms, within its bound of ${BOUND_MS}ms"
fi

echo "--- a --start that is late once, late again, or hangs"
# start's own verdict on each, in a subshell, so that its counts and its exit
# stay there. The launchers act on --start alone, since the reference calls the
# same script. The bound is one second, to save time, only where the launcher
# makes the start late anyway. Where a start has to be on time, which is
# stall-start's repeat, it gets half the limit: a stall of this machine during
# these cases must not fail them.
#   stall-start.sh  one slow file operation: the first --start only
#   delay-start.sh  a delay built in: every --start
#   hang-start.sh   never returns, though its command runs
#
# The slow operation goes on until the watcher has made its list, so that a
# stall can't let it end unseen. The cap is for a watcher that is gone.
cat > "$WORKDIR/slow-touch.sh" <<EOF
#!/bin/sh
sleep 2
n=0
while [ -n "$WATCH_PID" ] && [ ! -e "$WORKDIR/at-limit" ] && [ "\$n" -lt 200 ]; do sleep 0.1; n=\$((n + 1)); done
touch "\$1"
EOF
cat > "$WORKDIR/stall-start.sh" <<EOF
#!/bin/sh
[ "\$1" != --start ] || [ -e "$WORKDIR/stalled" ] || "$WORKDIR/slow-touch.sh" "$WORKDIR/stalled"
exec "$START" "\$@"
EOF
cat > "$WORKDIR/delay-start.sh" <<EOF
#!/bin/sh
[ "\$1" != --start ] || sleep 2
exec "$START" "\$@"
EOF
cat > "$WORKDIR/hang-start.sh" <<EOF
#!/bin/sh
[ "\$1" = --start ] || exec "$START" "\$@"
"$START" "\$@" || exit \$?
while :; do sleep 1; done
EOF
chmod +x "$WORKDIR/slow-touch.sh" "$WORKDIR/stall-start.sh" "$WORKDIR/delay-start.sh" "$WORKDIR/hang-start.sh"

# start_says <launcher> <session> <limit ms>: what `start` prints for it, then
# its counts, in OUT, shown indented; its exit in RC.
start_says() {
    OUT=$(START="$WORKDIR/$1"; START_LIMIT_MS=$3; FAIL_COUNT=0; STARTS_LATE=0
        start_bound_ms() { if [ -e "$WORKDIR/stalled" ]; then echo "$START_CEILING_MS"; else echo 1000; fi; }
        start "$2"; echo "failed $FAIL_COUNT, late $STARTS_LATE")
    RC=$?
    printf '%s\n' "$OUT" | sed 's/^/  | /'
}
mkrepo late "$(map "{\"ok\": $(rec "$WORKDIR/late.rec" ok)}" '[]' '["ok"]')"
change top.txt
rm -f "$WORKDIR/at-limit"
start_says stall-start.sh s-stallstart "$START_LIMIT_MS"
case "$OUT" in
    *"returned late, once"*"failed 0, late 1") pass "one slow file operation inside --start fails nothing, and is counted" ;;
    *) fail "one slow file operation inside --start: $OUT" ;;
esac
[ -z "$WATCH_PID" ] || case "$OUT" in
    *"processes as the bound passed"*) pass "a start that is late once still says where its time went" ;;
    *) fail "a start that is late once does not say where its time went: $OUT" ;;
esac
settle s-stallstart
expect_rc "stallstart: the suite ran" 0
[ "$(grep -c . "$WORKDIR/late.rec")" = 1 ] && pass "stallstart: the repeat ran no command" \
    || fail "stallstart: the command ran $(grep -c . "$WORKDIR/late.rec") times"
rm -f "$WORKDIR/stalled"
start_says delay-start.sh s-delaystart "$START_LIMIT_MS"
case "$OUT" in
    *"was late again when repeated"*"failed 1, late 1") pass "a delay built into --start is late again, and fails" ;;
    *) fail "a delay built into --start: $OUT" ;;
esac
settle s-delaystart
mostly_late 47 93 && pass "47 late starts of 93 are most of them" || fail "47 late starts of 93 read as few"
mostly_late 46 93 && fail "46 late starts of 93 read as most of them" || pass "46 late starts of 93 are not most of them"
mkrepo hang "$(gate_map "$WORKDIR/hang.rec" "$WORKDIR/hang.go")"
change top.txt
# Four seconds are enough for the command to start and for the watcher to list
# the start, unless the machine stalls; then it is done again with the suite's
# own limit.
for LIMIT in 4000 "$START_LIMIT_MS"; do
    T0=$(now_ms)
    start_says hang-start.sh "s-hangstart-$LIMIT" "$LIMIT"
    T1=$(now_ms)
    [ -s "$WORKDIR/hang.rec" ] || continue
    [ -n "$WATCH_PID" ] || break
    case "$OUT" in *hang-start.sh*) break ;; esac
done
case "$RC $OUT" in
    *"failed 1, late"*) fail "a --start that hangs did not end the suite: $OUT" ;;
    "1 "*"ms and was stopped, past its limit of ${LIMIT}ms"*) pass "a --start that hangs is stopped at its limit and ends the suite ($((T1 - T0))ms for a limit of ${LIMIT}ms)" ;;
    *) fail "a --start that hangs: exit $RC, $OUT" ;;
esac
MS=${OUT#*"had not returned after "}
MS=${MS%%ms*}
[ "$MS" -ge "$LIMIT" ] 2>/dev/null && [ "$MS" -le $((T1 - T0)) ] \
    && pass "the message for a --start that hangs gives the time that was measured (${MS}ms)" \
    || fail "a --start that hangs, stopped at ${LIMIT}ms and over in $((T1 - T0))ms, is reported with [$MS]ms"
# There the limit itself would do too; a time far from the limit tells them apart.
MEASURED=$(timed_start() { START_RC=137 START_HUNG=1 START_MS=98765 REF_MS=1 BOUND_MS=1; }
    explain_start() { :; }
    start s-measured)
case "$MEASURED" in
    *"had not returned after 98765ms and was stopped, past its limit of ${START_LIMIT_MS}ms"*) pass "that message gives the measured time, not the limit" ;;
    *) fail "a --start stopped after 98765ms, with a limit of ${START_LIMIT_MS}ms: $MEASURED" ;;
esac
[ -z "$WATCH_PID" ] || case "$OUT" in
    *hang-start.sh*) pass "a --start that hangs is listed before it is stopped" ;;
    *) fail "a --start that hangs is not listed: $OUT" ;;
esac
LEFT=$(ps -A -ww -o pid= -o command= | grep -F -e "$WORKDIR/hang" -e "$WORKDIR/state/shirabe/verification/s-hangstart-" | grep -v grep)
[ -s "$WORKDIR/hang.rec" ] && [ -z "$LEFT" ] && pass "a stopped --start leaves neither its supervisor nor its command running" \
    || fail "after a stopped --start (its command started: $(cat "$WORKDIR/hang.rec" 2>&1)): still running [$LEFT]"

echo "--- the timer that stops a --start that hangs"
# early_sleep: a sleep that ends early and fails, for this shell and its timers.
# The scripts it starts keep the real one.
early_sleep() { sleep() { echo >> "$WORKDIR/sleeps"; command sleep 0.1; return 1; }; }
# With it, a --start that takes two seconds must still return by itself.
mkrepo earlysleep "$(map "{\"ok\": $(rec "$WORKDIR/earlysleep.rec" ok)}" '[]' '["ok"]')"
change top.txt
: > "$WORKDIR/stalled" # start_says then bounds it at the ceiling
early_sleep
start_says delay-start.sh s-earlysleep "$START_LIMIT_MS"
unset -f sleep
rm -f "$WORKDIR/stalled"
case "$OUT" in
    *"returned in"*"failed 0, late 0") pass "a timer whose sleep ends early doesn't stop --start" ;;
    *) fail "a timer whose sleep ends early: $OUT" ;;
esac
settle s-earlysleep
# timer_case <label> <ms> [<limit ms> [unreadable]]: a process that would run for
# 20 seconds is stopped by a timer with that limit, 2000 if none is given, and
# not in its first two seconds, on a clock that moves by <ms> once the timer runs:
# the timer is given a start that lies <ms> further back. With `unreadable`, the
# timer's clock prints nothing.
NOW_MS=$(declare -f now_ms)
timer_case() {
    local t0 ms rc limit=${3:-2000}
    rm -f "$WORKDIR/hung"
    set -m
    (exec sleep 20) & # exec, for the real sleep under early_sleep too
    START_PID=$!
    set +m
    t0=$(now_ms)
    [ "${4-}" != unreadable ] || now_ms() { :; }
    stop_after "$limit" "$START_PID" "$WORKDIR/hung" "$((t0 - $2))"
    eval "$NOW_MS"
    wait "$START_PID" 2>/dev/null
    rc=$?
    START_PID=""
    ms=$(($(now_ms) - t0))
    timer_stop
    if [ "$rc" -eq 137 ] && [ -e "$WORKDIR/hung" ] && [ "$ms" -ge 2000 ]; then
        pass "$1: with a limit of ${limit}ms, a process that hangs is stopped after ${ms}ms"
    else
        fail "$1: with a limit of ${limit}ms, a process that hangs ended after ${ms}ms with exit $rc"
    fi
}
timer_case "a sleep that runs to its end" 0
early_sleep
rm -f "$WORKDIR/sleeps"
timer_case "a sleep that ends early" 0
N=$(grep -c '' "$WORKDIR/sleeps")
[ "$N" -le 4 ] && pass "a sleep that ends early: the timer pauses before it sleeps again ($N sleeps)" \
    || fail "a sleep that ends early: the timer slept $N times in two seconds"
# The hour counts as one sleep of five seconds, and the sixth is still waited for.
timer_case "a clock set forward an hour, and a sleep that ends early" 3600000 6000
timer_case "a clock that can't be read, and a sleep that ends early" 0 2000 unreadable
unset -f sleep
timer_case "a clock set back an hour" -3600000
timer_case "a clock that can't be read" 0 2000 unreadable

# What --start must do, checked by order (returns_first).
echo "--- --start returns before its command ends"
mkrepo gate "$(gate_map "$WORKDIR/gate.rec" "$WORKDIR/gate.go")"
change top.txt
if returns_first "$START" s-gate "$WORKDIR/gate.go" "$START_LIMIT_MS"; then
    pass "gate: --start returned while its command could not end"
else
    fail "gate: --start had not returned after ${START_LIMIT_MS}ms, with its command held at the gate"
fi
[ "$RF_RC" = 0 ] || fail "gate: --start exited $RF_RC: $(cat "$WORKDIR/start.out")"
settle s-gate
expect_rc "gate: the command ends once the gate is open" 0
[ "$(grep -c . "$WORKDIR/gate.rec")" = 1 ] && pass "gate: the command ran once" \
    || fail "gate: the command ran $(grep -c . "$WORKDIR/gate.rec") times"
# A --start that waits a while for its command and then gives up is back before
# the gate opens, so only time shows it. `start` can't: its repeat runs no
# command. So a late one is repeated here, whole, in a session of its own. One
# at the limit has failed above.
if [ "$RF_MS" -gt "$BOUND_MS" ] && [ "$RF_MS" -lt "$START_LIMIT_MS" ]; then
    GATE_MS="${RF_MS}ms (bound ${BOUND_MS}ms)"
    rm -f "$WORKDIR/gate.go"
    returns_first "$START" s-gate-again "$WORKDIR/gate.go" "$START_LIMIT_MS"
    if [ "$RF_MS" -gt "$BOUND_MS" ]; then
        fail "gate: --start took $GATE_MS, and ${RF_MS}ms (bound ${BOUND_MS}ms) when repeated, with its command held at the gate"
    else
        pass "gate: --start was late once, $GATE_MS, and took ${RF_MS}ms when repeated"
    fi
    settle s-gate-again
fi
# The regression: this launcher can't be back before the gate opens, so a
# second is long enough to see it, on any machine.
mkrepo gatewait "$(gate_map "$WORKDIR/gatewait.rec" "$WORKDIR/gatewait.go")"
change top.txt
if returns_first "$SLOW_START" s-gatewait "$WORKDIR/gatewait.go" 1000; then
    fail "gate: a --start that waits for its command read as returning first (exit $RF_RC: $(cat "$WORKDIR/start.out"))"
else
    pass "gate: a --start that waits for its command is not back when the gate opens"
fi

echo "--- where the time of a slow --start went"
[ "$(reads_as 3042 2900 2000)" = pause ] && pass "a start within its bound but for a pause reads as a pause" \
    || fail "3042ms with a 2900ms pause reads as $(reads_as 3042 2900 2000)"
[ "$(reads_as 3042 0 2000)" = wait ] && pass "a slow start with no pause reads as a wait" \
    || fail "3042ms with no pause reads as $(reads_as 3042 0 2000)"
[ "$(reads_as 3042 600 2000)" = wait ] && pass "a pause too short to explain it reads as a wait" \
    || fail "3042ms with a 600ms pause reads as $(reads_as 3042 600 2000)"
printf '100 1100\n5000 6000\n' > "$WORKDIR/ticks.fixture"
PAUSED_MS=$(paused_ms 600 5200 "$WORKDIR/ticks.fixture")
[ "$PAUSED_MS" = 700 ] && pass "only the part of a pause inside the start counts" \
    || fail "pauses 100-1100 and 5000-6000 count as ${PAUSED_MS}ms of 600-5200, want 700ms"
if [ -z "$WATCH_PID" ]; then
    echo "SKIP: the watcher needs python3, which is not here"
else
    # A real wait, all by order. The bound passes once the command has recorded
    # its start, however late the launcher gets to it, and the command's gate is
    # the list the watcher makes then. So both are alive when it is made.
    rm -f "$WORKDIR/at-limit"
    mkrepo slowwait "$(gate_map "$WORKDIR/slowwait.rec" "$WORKDIR/at-limit")"
    change top.txt
    START_T0=$(now_ms)
    { START_BOUND_MS=0 "$SLOW_START" --start --session s-slowwait >"$WORKDIR/start.out" 2>&1; : > "$WORKDIR/slowwait.back"; } &
    SW_PID=$!
    while [ ! -e "$WORKDIR/slowwait.rec" ] && [ ! -e "$WORKDIR/slowwait.back" ]; do sleep 0.05; done
    BOUND_MS=$(($(now_ms) - START_T0))
    printf '%s %s\n' "$START_T0" "$((START_T0 + BOUND_MS))" > "$WORKDIR/window"
    # The limit only ends a hang, when the watcher is gone: it opens the gate.
    while [ ! -e "$WORKDIR/slowwait.back" ]; do
        [ $(($(now_ms) - START_T0 - BOUND_MS)) -lt "$START_LIMIT_MS" ] || : >> "$WORKDIR/at-limit"
        sleep 0.05
    done
    wait "$SW_PID"
    START_MS=$(($(now_ms) - START_T0))
    : > "$WORKDIR/window"
    explain_start > "$WORKDIR/explain.out"
    cat "$WORKDIR/explain.out"
    if grep -q 'slow-start.sh --start' "$WORKDIR/explain.out" && grep -q 'gate.sh' "$WORKDIR/explain.out"; then
        pass "a --start that waits is listed with the command it waits for (${START_MS}ms against ${BOUND_MS}ms)"
    else
        fail "a --start that waits is not listed with its command: $(cat "$WORKDIR/at-limit" "$WORKDIR/start.out" 2>&1)"
    fi
    # A pause: the launcher has the watcher miss longer than the bound, and is
    # back only once it has, and has listed it. A small bound saves time.
    PAUSE_START="$WORKDIR/pause-start.sh"
    cat > "$PAUSE_START" <<EOF
#!/bin/sh
"$START" "\$@" || exit \$?
echo \$(( START_BOUND_MS / 1000 + 1 )) > "$WORKDIR/stall.new"
mv "$WORKDIR/stall.new" "$WORKDIR/stall"
while [ -e "$WORKDIR/stall" ]; do
    kill -0 $WATCH_PID 2>/dev/null || exit 1
    sleep 0.1
done
EOF
    chmod +x "$PAUSE_START"
    mkrepo pausestart "$(map "{\"ok\": $(rec "$WORKDIR/pausestart.rec" ok)}" '[]' '["ok"]')"
    change top.txt
    START_FLOOR_MS=500 timed_start "$PAUSE_START" s-pausestart
    PAUSE_SECS=$((BOUND_MS / 1000 + 1))
    explain_start > "$WORKDIR/explain.out"
    cat "$WORKDIR/explain.out"
    grep -q 'pause-start.sh --start' "$WORKDIR/explain.out" && pass "a timed start past its bound is listed" \
        || fail "a timed start past its bound is not listed: $(cat "$WORKDIR/at-limit" 2>&1)"
    [ "${PAUSED_MS:-0}" -ge $((PAUSE_SECS * 1000)) ] && pass "a pause of the machine is measured (${PAUSED_MS}ms of ${START_MS}ms)" \
        || fail "a pause of ${PAUSE_SECS}s was measured as [$PAUSED_MS]ms of ${START_MS}ms"
    settle s-pausestart
fi

# --- what the scripts must not use -----------------------------------------------------------

echo "--- portability"
for f in "$START" "$VERDICT"; do
    c=$(grep -c -E '\bsetsid\b|\btimeout ' "$f")
    [ "$c" -eq 0 ] && pass "$(basename "$f") uses neither setsid nor GNU timeout" || fail "$(basename "$f"): $c matches"
done

# --- attempt folders, the archive, a re-run request ------------------------------------------

echo "--- attempt folders, --archive and verification_rerun_request"

# head_dir <session>: the head directory --locate names, in the current repository.
head_dir() { dirname "$(result_of "$1")"; }
# locate_line <session> <n>: line <n> of --locate (1 the head, 2 the merge-base).
locate_line() { "$START" --locate --session "$1" | sed -n "$2p"; }
# archived_count <head dir>: how many attempt folders hold a result.json.
archived_count() { ls "$1"/attempts/*/result.json 2>/dev/null | wc -l | tr -d ' '; }

# A first suite's logs: attempts/1/<index>-<id>.log, the id made safe.
CMDS=$(jq -cn --arg f "$WORKDIR/att.rec" '{ok: {run: ["bin/rec.sh", $f, "ok"]}, "a b/c": {run: ["bin/rec.sh", $f, "abc"]}}')
mkrepo att "$(map "$CMDS" '[]' '["ok", "a b/c"]')"
change top.txt
start s-att
settle s-att
expect_rc "two passing commands, one with an unsafe id" 0
HD=$(head_dir s-att)
if [ -f "$HD/attempts/1/0-ok.log" ] && [ -f "$HD/attempts/1/1-a_b_c.log" ] \
    && [ ! -e "$HD/0-ok.log" ] && [ ! -e "$HD/1-a_b_c.log" ]; then
    pass "a first suite writes its logs under attempts/1/ as <index>-<id>.log, the id's unsafe characters replaced by _"
else
    fail "the first suite's logs: $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi
jq -e --arg a "$HD/attempts/1/0-ok.log" --arg b "$HD/attempts/1/1-a_b_c.log" \
    '[.commands[].log] == [$a, $b]' "$HD/result.json" >/dev/null 2>&1 \
    && pass "the result records each log's path under attempts/1/" \
    || fail "the result's log paths: $(jq -c '[.commands[].log]' "$HD/result.json" 2>&1)"
[ "$(mode_of "$HD/attempts")" = 700 ] && [ "$(mode_of "$HD/attempts/1")" = 700 ] \
    && pass "attempts/ and attempts/1/ have mode 0700" \
    || fail "attempts/ is $(mode_of "$HD/attempts"), attempts/1/ is $(mode_of "$HD/attempts/1")"
BAD=""
for f in "$HD/attempts/1/0-ok.log" "$HD/attempts/1/1-a_b_c.log"; do
    [ "$(mode_of "$f")" = 600 ] || BAD="$BAD $f=$(mode_of "$f")"
done
[ -z "$BAD" ] && pass "every command log has mode 0600" || fail "logs not 0600:$BAD"
if [ -f "$HD/result.json" ] && [ -f "$HD/run.json" ] && [ ! -e "$HD/attempts/1/result.json" ] \
    && jq -e '.attempt == 1' "$HD/run.json" >/dev/null 2>&1; then
    pass "result.json and run.json sit at the head directory, run.json recording attempt 1"
else
    fail "the head directory: $(ls "$HD" | tr '\n' ' '); run.json $(head -c 300 "$HD/run.json" 2>&1)"
fi

# expect_archive_refused <label> <session> <reason> <message>: --archive exits
# non-zero, says <message> on stderr, leaves result.json and run.json where
# they were, archives no result and writes no ledger.
expect_archive_refused() {
    local hd before rc
    hd=$(head_dir "$2")
    before=$(cat "$hd/result.json" 2>/dev/null)
    "$START" --archive --session "$2" --reason "$3" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
    rc=$?
    if [ "$rc" -ne 0 ] && grep -q -F -- "$4" "$WORKDIR/archive.err" \
        && [ -f "$hd/result.json" ] && [ "$(cat "$hd/result.json")" = "$before" ] && [ -f "$hd/run.json" ] \
        && [ "$(archived_count "$hd")" -eq 0 ] && [ ! -e "$KOTO_STUB_STORE/$2/verification_attempts" ]; then
        pass "$1: --archive refuses (exit $rc) and moves and records nothing"
    else
        fail "$1: --archive exit $rc, stderr $(cat "$WORKDIR/archive.err"), head dir $(ls -R "$hd" 2>&1 | tr '\n' ' ')"
    fi
}

# Refusals: an empty or blank reason, a passing result, a running suite.
mkrepo arcfail "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-arcfail
settle s-arcfail
expect_rc "a failed command to archive" 1
expect_archive_refused "an empty reason" s-arcfail "" "the reason is empty"
expect_archive_refused "a blank reason" s-arcfail "   " "the reason is empty"

cd "$WORKDIR/r-att" || exit 2
start s-arcpass
settle s-arcpass
expect_rc "a passing result to archive" 0
expect_archive_refused "a passing result" s-arcpass "flaky" "ineligible passed"

mkrepo arclock "$(map '{"slow": {"run": ["bin/slow.sh"], "timeout_secs": 60}}' '[]' '["slow"]')"
change top.txt
start s-arclock
HD=$(head_dir s-arclock)
n=0
while [ ! -e "$HD/attempts/1/0-slow.log" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
SUP=$(readlink "$HD/lock" 2>/dev/null)
SLOWPID=""
command -v pgrep >/dev/null 2>&1 && SLOWPID=$(pgrep -f "$WORKDIR/r-arclock/bin/slow.sh" 2>/dev/null | head -n 1)
if [ -n "$SUP" ] && kill -0 "$SUP" 2>/dev/null; then
    # An eligible result for this head beside the live lock, so the lock is
    # the only thing that can refuse the archive.
    jq -cn --arg h "$(locate_line s-arclock 1)" --arg mb "$(locate_line s-arclock 2)" \
        '{schema: "shirabe-verification-result/v1", head: $h, merge_base: $mb, status: "done", detail: "",
          commands: [{id: "slow", argv: ["bin/slow.sh"], exit_status: 1, duration_secs: 1, timed_out: false,
                      runaway: false, not_started: false, pgid: 1, log: null}]}' > "$HD/result.json"
    expect_archive_refused "a running suite" s-arclock "flaky" "still running"
    kill -TERM "$SUP" 2>/dev/null
    n=0
    while kill -0 "$SUP" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
else
    fail "a running suite: the slow suite never started (supervisor [$SUP])"
fi
[ -n "$SLOWPID" ] && kill -KILL -- "-$SLOWPID" 2>/dev/null

# A successful archive of a failed command's result.
cd "$WORKDIR/r-arcfail" || exit 2
HD=$(head_dir s-arcfail)
AH=$(locate_line s-arcfail 1)
AMB=$(jq -r .merge_base "$HD/result.json")
REASON='flaky "net" test'
LEDGER="$KOTO_STUB_STORE/s-arcfail/verification_attempts"
"$START" --archive --session s-arcfail --reason "$REASON" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
[ "$RC" -eq 0 ] && pass "an eligible failed result archives (exit 0)" \
    || fail "an eligible failed result: --archive exit $RC, stderr $(cat "$WORKDIR/archive.err")"
if [ -f "$LEDGER" ] && [ "$(wc -l < "$LEDGER" | tr -d ' ')" -eq 1 ] \
    && head -n 1 "$LEDGER" | jq -e --arg h "$AH" --arg mb "$AMB" --arg r "$REASON" \
        '.attempt == 1 and .folder == 1 and .head == $h and .merge_base == $mb and .reason == $r' >/dev/null 2>&1; then
    pass "the archive writes one parseable ledger line: attempt 1, folder 1, the head, the merge-base, the reason as given"
else
    fail "the ledger after the archive: $(cat "$LEDGER" 2>&1)"
fi
if [ -f "$HD/attempts/1/result.json" ] && [ -f "$HD/attempts/1/run.json" ] \
    && [ ! -e "$HD/result.json" ] && [ ! -e "$HD/run.json" ]; then
    pass "the archive moves result.json and run.json into attempts/1/"
else
    fail "after the archive, the head directory holds: $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi

# A re-run request beside a passing result: dropped, the pass reused.
mkrepo rrpass "$(map "{\"ok\": $(rec "$WORKDIR/rrpass.rec" ok)}" '[]' '["ok"]')"
change top.txt
start s-rrpass
settle s-rrpass
expect_rc "a passing result before a re-run request" 0
HD=$(head_dir s-rrpass)
cp "$HD/result.json" "$WORKDIR/rrpass.before"
mkdir -p "$KOTO_STUB_STORE/s-rrpass"
printf 'please run it again\n' > "$KOTO_STUB_STORE/s-rrpass/verification_rerun_request"
"$START" --start --session s-rrpass >"$WORKDIR/rr.out" 2>"$WORKDIR/rr.err"
RC=$?
[ "$RC" -eq 0 ] && pass "a re-run request beside a pass: --start exits 0" \
    || fail "a re-run request beside a pass: --start exit $RC, stderr $(cat "$WORKDIR/rr.err")"
[ ! -e "$KOTO_STUB_STORE/s-rrpass/verification_rerun_request" ] \
    && grep -q -F 'remove s-rrpass verification_rerun_request' "$KOTO_STUB_STORE/log" \
    && pass "a re-run request beside a pass is removed" \
    || fail "the re-run request beside a pass is still there"
grep -q -F 'rerun request dropped' "$WORKDIR/rr.err" \
    && pass "a dropped re-run request says why on stderr" \
    || fail "a dropped re-run request printed no reason: $(cat "$WORKDIR/rr.err")"
if cmp -s "$HD/result.json" "$WORKDIR/rrpass.before" && [ ! -e "$HD/attempts/2" ] \
    && [ ! -e "$HD/lock" ] && [ ! -e "$KOTO_STUB_STORE/s-rrpass/verification_attempts" ]; then
    pass "the pass is reused: result.json unchanged, no attempts/2, no supervisor, no ledger"
else
    fail "a re-run request beside a pass changed something: $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi

# A re-run request beside an eligible failed result: archived, run again.
mkrepo rrfail "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-rrfail
settle s-rrfail
expect_rc "a failed command before a re-run request" 1
HD=$(head_dir s-rrfail)
LEDGER="$KOTO_STUB_STORE/s-rrfail/verification_attempts"
mkdir -p "$KOTO_STUB_STORE/s-rrfail"
printf 'flaky once\n' > "$KOTO_STUB_STORE/s-rrfail/verification_rerun_request"
"$START" --start --session s-rrfail >"$WORKDIR/rr.out" 2>"$WORKDIR/rr.err"
RC=$?
[ "$RC" -eq 0 ] && pass "a re-run request beside a failure: --start exits 0" \
    || fail "a re-run request beside a failure: --start exit $RC, stderr $(cat "$WORKDIR/rr.err")"
[ ! -e "$KOTO_STUB_STORE/s-rrfail/verification_rerun_request" ] \
    && pass "a re-run request beside a failure is removed" \
    || fail "the re-run request beside a failure is still there"
if [ -f "$LEDGER" ] && [ "$(wc -l < "$LEDGER" | tr -d ' ')" -eq 1 ] \
    && head -n 1 "$LEDGER" | jq -e '.attempt == 1 and .folder == 1 and .reason == "flaky once"' >/dev/null 2>&1; then
    pass "the re-run request's archive writes one parseable ledger line: attempt 1, folder 1, the reason"
else
    fail "the ledger after the re-run request: $(cat "$LEDGER" 2>&1)"
fi
[ -f "$HD/attempts/1/result.json" ] && [ -f "$HD/attempts/1/run.json" ] \
    && pass "the re-run request archives result.json and run.json into attempts/1/" \
    || fail "attempts/1/ after the re-run request: $(ls "$HD/attempts/1" 2>&1 | tr '\n' ' ')"
settle s-rrfail
expect_rc "the re-run's failed command" 1
if [ -f "$HD/attempts/2/0-bad.log" ] && [ -f "$HD/result.json" ] \
    && jq -e --arg l "$HD/attempts/2/0-bad.log" '.commands[0].log == $l' "$HD/result.json" >/dev/null 2>&1 \
    && jq -e '.attempt == 2' "$HD/run.json" >/dev/null 2>&1; then
    pass "a new supervisor runs the suite again, its logs under attempts/2/ and its result at the head directory"
else
    fail "after the re-run: $(ls -R "$HD" 2>&1 | tr '\n' ' '); result $(head -c 300 "$HD/result.json" 2>&1)"
fi

# A second lap at the same head: attempt 2 of this head and merge-base.
"$START" --archive --session s-rrfail --reason "flaky twice" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
[ "$RC" -eq 0 ] && pass "a second failure at the same head archives (exit 0)" \
    || fail "a second failure at the same head: --archive exit $RC, stderr $(cat "$WORKDIR/archive.err")"
FIRST_HEAD=$(head -n 1 "$LEDGER" | jq -r .head 2>/dev/null)
if [ -f "$LEDGER" ] && [ "$(wc -l < "$LEDGER" | tr -d ' ')" -eq 2 ] && [ -n "$FIRST_HEAD" ] \
    && tail -n 1 "$LEDGER" | jq -e --arg h "$FIRST_HEAD" \
        '.attempt == 2 and .folder == 2 and .head == $h' >/dev/null 2>&1; then
    pass "the second archive at a head adds a second ledger line: attempt 2, folder 2, the same head"
else
    fail "the ledger after the second archive: $(cat "$LEDGER" 2>&1)"
fi
[ -f "$HD/attempts/2/result.json" ] \
    && pass "the second archive moves result.json into attempts/2/" \
    || fail "attempts/2/ after the second archive: $(ls "$HD/attempts/2" 2>&1 | tr '\n' ' ')"

# The launch count across --start exits that need no launch. The action runs
# --launch before every --start. A visit whose --start reuses the head's
# result, or finds a live supervisor holding its lock, launched nothing
# because nothing was needed, and clears the count: three such visits must
# not leave the next --launch at its cap, which would skip the --start that
# consumes a pending re-run request.
echo "--- the launch count after a reused result or a live lock"
mkrepo lcreuse "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-lcreuse
settle s-lcreuse
expect_rc "launch count: a failed result to reuse" 1
HD=$(head_dir s-lcreuse)
BAD=""
for i in 1 2 3; do
    launch s-lcreuse
    [ "$RC" -eq 0 ] || BAD="$BAD visit$i:launch=$RC"
    "$START" --start --session s-lcreuse >/dev/null 2>"$WORKDIR/lc.err" || BAD="$BAD visit$i:start=$?"
    [ ! -e "$HD/launches" ] || BAD="$BAD visit$i:count=$(grep -c . "$HD/launches")"
done
[ -z "$BAD" ] && pass "launch count: each --start that reuses the head's result clears the count" \
    || fail "launch count: visits that reused the result:$BAD"
mkdir -p "$KOTO_STUB_STORE/s-lcreuse"
printf 'flaky after reuse\n' > "$KOTO_STUB_STORE/s-lcreuse/verification_rerun_request"
launch s-lcreuse
expect_rc "launch count: after three reused visits, the next --launch is under the cap" 0
"$START" --start --session s-lcreuse >/dev/null 2>"$WORKDIR/lc.err"
RC=$?
[ "$RC" -eq 0 ] && [ ! -e "$KOTO_STUB_STORE/s-lcreuse/verification_rerun_request" ] \
    && [ -f "$HD/attempts/1/result.json" ] \
    && pass "launch count: the re-run request after reused visits is consumed and the failure archived" \
    || fail "launch count: the re-run request after reused visits: --start exit $RC, request $(cat "$KOTO_STUB_STORE/s-lcreuse/verification_rerun_request" 2>&1), $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
settle s-lcreuse
expect_rc "launch count: the re-run's suite ran and settled" 1
[ -f "$HD/attempts/2/0-bad.log" ] && pass "launch count: the re-run's logs are under attempts/2/" \
    || fail "launch count: no attempts/2/ after the re-run: $(ls -R "$HD" 2>&1 | tr '\n' ' ')"

mkrepo lclock "$(map '{"slow": {"run": ["bin/slow.sh"], "timeout_secs": 60}}' '[]' '["slow"]')"
change top.txt
start s-lclock
HD=$(head_dir s-lclock)
n=0
while [ ! -e "$HD/attempts/1/0-slow.log" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
SUP=$(readlink "$HD/lock" 2>/dev/null)
SLOWPID=""
command -v pgrep >/dev/null 2>&1 && SLOWPID=$(pgrep -f "$WORKDIR/r-lclock/bin/slow.sh" 2>/dev/null | head -n 1)
if [ -n "$SUP" ] && kill -0 "$SUP" 2>/dev/null; then
    BAD=""
    for i in 1 2 3; do
        launch s-lclock
        [ "$RC" -eq 0 ] || BAD="$BAD visit$i:launch=$RC"
        "$START" --start --session s-lclock >/dev/null 2>"$WORKDIR/lc.err" || BAD="$BAD visit$i:start=$?"
        [ ! -e "$HD/launches" ] || BAD="$BAD visit$i:count=$(grep -c . "$HD/launches")"
    done
    [ "$(readlink "$HD/lock" 2>/dev/null)" = "$SUP" ] || BAD="$BAD lock=$(readlink "$HD/lock" 2>&1)"
    [ -z "$BAD" ] && pass "launch count: each --start that finds a live supervisor clears the count and leaves its lock" \
        || fail "launch count: visits during a live run:$BAD"
    mkdir -p "$KOTO_STUB_STORE/s-lclock"
    printf 'rerun while running\n' > "$KOTO_STUB_STORE/s-lclock/verification_rerun_request"
    launch s-lclock
    expect_rc "launch count: after three visits during a live run, the next --launch is under the cap" 0
    "$START" --start --session s-lclock >/dev/null 2>"$WORKDIR/lc.err"
    RC=$?
    [ "$RC" -eq 0 ] && [ ! -e "$KOTO_STUB_STORE/s-lclock/verification_rerun_request" ] \
        && grep -q -F 'rerun request dropped' "$WORKDIR/lc.err" \
        && pass "launch count: the re-run request during a live run reaches --start, which drops it as the live run requires" \
        || fail "launch count: the re-run request during a live run: --start exit $RC, stderr $(cat "$WORKDIR/lc.err")"
    kill -TERM "$SUP" 2>/dev/null
    n=0
    while kill -0 "$SUP" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
else
    fail "launch count: the slow suite never started (supervisor [$SUP])"
fi
[ -n "$SLOWPID" ] && kill -KILL -- "-$SLOWPID" 2>/dev/null

# A real failure streak is never cleared by the no-launch exits above: a
# --start that fails leaves neither a result nor a live lock behind, so the
# next visit takes the launch path again, counts, and the cap trips. The
# failure here is a real one taken after the lock (attempts/ is a symlink,
# which --start refuses once it holds the lock for its supervisor).
mkrepo lcfail "$(map "{\"ok\": $(rec "$WORKDIR/lcfail.rec" ok)}" '[]' '["ok"]')"
change top.txt
HD=$(head_dir s-lcfail)
(umask 077 && mkdir -p "$HD" "$WORKDIR/lcfail-elsewhere")
ln -s "$WORKDIR/lcfail-elsewhere" "$HD/attempts"
BAD=""
for i in 1 2 3; do
    launch s-lcfail
    [ "$RC" -eq 0 ] || BAD="$BAD try$i:launch=$RC"
    "$START" --start --session s-lcfail >/dev/null 2>"$WORKDIR/lc.err" && BAD="$BAD try$i:start-succeeded"
    [ ! -e "$HD/lock" ] && [ ! -L "$HD/lock" ] || BAD="$BAD try$i:lock-left"
    [ ! -e "$HD/result.json" ] || BAD="$BAD try$i:result-left"
    [ "$(grep -c . "$HD/launches" 2>/dev/null)" = "$i" ] || BAD="$BAD try$i:count=$(grep -c . "$HD/launches" 2>&1)"
done
[ -z "$BAD" ] && pass "launch count: each failed --start leaves no lock and no result, so the count goes on to 3" \
    || fail "launch count: a failure streak:$BAD (stderr $(cat "$WORKDIR/lc.err"))"
launch s-lcfail
expect_rc "launch count: after three real failures the cap trips" 1
verdict s-lcfail
expect_rc "launch count: after three real failures the verdict is 7" 7
rm -f "$HD/attempts"

# Ledger lines for another head or another merge-base do not count toward
# this head's attempt number.
mkrepo arcother "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-arcother
settle s-arcother
expect_rc "a failed command beside other heads' ledger lines" 1
HD=$(head_dir s-arcother)
AH=$(locate_line s-arcother 1)
AMB=$(jq -r .merge_base "$HD/result.json")
OTHER_SHA=0123456789abcdef0123456789abcdef01234567
LEDGER="$KOTO_STUB_STORE/s-arcother/verification_attempts"
mkdir -p "$KOTO_STUB_STORE/s-arcother"
{
    jq -nc --arg h "$OTHER_SHA" --arg mb "$AMB" '{attempt: 1, folder: 1, head: $h, merge_base: $mb, reason: "another head"}'
    jq -nc --arg h "$AH" --arg mb "$OTHER_SHA" '{attempt: 1, folder: 1, head: $h, merge_base: $mb, reason: "another merge-base"}'
} > "$WORKDIR/arcother.seed"
cp "$WORKDIR/arcother.seed" "$LEDGER"
"$START" --archive --session s-arcother --reason "flaky" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
[ "$RC" -eq 0 ] && pass "a failure beside other heads' ledger lines archives (exit 0)" \
    || fail "a failure beside other heads' ledger lines: --archive exit $RC, stderr $(cat "$WORKDIR/archive.err")"
if [ -f "$LEDGER" ] && [ "$(wc -l < "$LEDGER" | tr -d ' ')" -eq 3 ] \
    && tail -n 1 "$LEDGER" | jq -e --arg h "$AH" --arg mb "$AMB" \
        '.attempt == 1 and .folder == 1 and .head == $h and .merge_base == $mb' >/dev/null 2>&1; then
    pass "lines for another head or merge-base do not count: the new line is attempt 1, folder 1, this head and merge-base"
else
    fail "the ledger beside other heads' lines: $(cat "$LEDGER" 2>&1)"
fi
head -n 2 "$LEDGER" > "$WORKDIR/arcother.head2"
cmp -s "$WORKDIR/arcother.head2" "$WORKDIR/arcother.seed" \
    && pass "the archive keeps the earlier ledger lines byte for byte" \
    || fail "the earlier ledger lines changed: $(cat "$LEDGER" 2>&1)"

# A ledger line that will not parse refuses the archive before anything is
# written or moved.
mkrepo arcbad "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-arcbad
settle s-arcbad
expect_rc "a failed command beside a ledger line that will not parse" 1
HD=$(head_dir s-arcbad)
LEDGER="$KOTO_STUB_STORE/s-arcbad/verification_attempts"
mkdir -p "$KOTO_STUB_STORE/s-arcbad"
{
    jq -nc --arg h "$OTHER_SHA" --arg mb "$OTHER_SHA" '{attempt: 1, folder: 1, head: $h, merge_base: $mb, reason: "another head"}'
    printf 'not json\n'
} > "$LEDGER"
cp "$LEDGER" "$WORKDIR/arcbad.before"
"$START" --archive --session s-arcbad --reason "flaky" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -ne 0 ] && grep -q -F 'could not count the attempts' "$WORKDIR/archive.err" \
    && cmp -s "$LEDGER" "$WORKDIR/arcbad.before" \
    && [ -f "$HD/result.json" ] && [ -f "$HD/run.json" ] && [ "$(archived_count "$HD")" -eq 0 ]; then
    pass "a ledger line that will not parse: --archive refuses (exit $RC), the ledger unchanged and nothing moved"
else
    fail "a ledger line that will not parse: --archive exit $RC, stderr $(cat "$WORKDIR/archive.err"), ledger $(cat "$LEDGER" 2>&1), head dir $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi

# --- the cap, the ledger's integrity and the gate's ledger read -----------------------------

echo "--- verification_eligibility and the ledger"
VE_DIR="$WORKDIR/ve"
mkdir -p "$VE_DIR"
VE_H=1111111111111111111111111111111111111111
VE_M=2222222222222222222222222222222222222222
VE_O=3333333333333333333333333333333333333333
# ve_result <file> <commands json> [<status>]: a result at VE_H and VE_M,
# `done` unless a status is given.
ve_result() {
    jq -cn --arg h "$VE_H" --arg mb "$VE_M" --argjson c "$2" --arg st "${3:-done}" \
        '{schema: "shirabe-verification-result/v1", head: $h, merge_base: $mb, status: $st, detail: "", commands: $c}' > "$1"
}
ve_result "$VE_DIR/fail.json" '[{"id": "bad", "exit_status": 3, "timed_out": false, "runaway": false, "not_started": false}]'
ve_result "$VE_DIR/pass.json" '[{"id": "ok", "exit_status": 0, "timed_out": false, "runaway": false, "not_started": false}]'
ve_result "$VE_DIR/mixed.json" '[{"id": "bad", "exit_status": 3, "timed_out": false, "runaway": false, "not_started": false},
    {"id": "slow", "exit_status": 143, "timed_out": true, "runaway": false, "not_started": false}]'
# ledger_line <head> <merge-base> <attempt> <folder> <reason>: one ledger line
# whose only command, bad, failed.
ledger_line() {
    jq -cn --arg h "$1" --arg mb "$2" --argjson a "$3" --argjson f "$4" --arg r "$5" \
        '{attempt: $a, folder: $f, head: $h, merge_base: $mb, exit: 1, status: "done", reason: $r,
          commands: [{id: "bad", exit_status: 3, timed_out: false, duration_secs: 0, log: null}]}'
}
: > "$VE_DIR/empty.ledger"
{
    ledger_line "$VE_H" "$VE_M" 1 1 one
    ledger_line "$VE_H" "$VE_M" 2 2 two
} > "$VE_DIR/two.ledger"
{
    ledger_line "$VE_H" "$VE_O" 1 1 one
    ledger_line "$VE_H" "$VE_O" 2 2 two
    ledger_line "$VE_H" "$VE_M" 1 3 three
} > "$VE_DIR/other.ledger"
{
    ledger_line "$VE_H" "$VE_M" 1 1 one
    printf 'not json\n'
} > "$VE_DIR/bad.ledger"
# ve_case <label> <result file> <ledger file> <want>: the line the sourced
# function prints.
ve_case() {
    local got
    got=$(. "$SCRIPT_DIR/verification-eligibility.sh" && verification_eligibility "$2" "$3")
    if [ "$got" = "$4" ]; then
        pass "verification_eligibility: $1: $4"
    else
        fail "verification_eligibility: $1: [$got], want [$4]"
    fi
}
ve_case "an eligible result and an empty ledger" "$VE_DIR/fail.json" "$VE_DIR/empty.ledger" eligible
ve_case "two lines at the result's head and merge-base" "$VE_DIR/fail.json" "$VE_DIR/two.ledger" over-cap
ve_case "two lines at another merge-base, one at the pair" "$VE_DIR/fail.json" "$VE_DIR/other.ledger" eligible
ve_case "a ledger line that does not parse" "$VE_DIR/fail.json" "$VE_DIR/bad.ledger" "ineligible unreadable"
ve_case "no ledger file" "$VE_DIR/fail.json" "$VE_DIR/none.ledger" "ineligible unreadable"
ve_case "a passing result beside two lines at the pair" "$VE_DIR/pass.json" "$VE_DIR/two.ledger" "ineligible passed"
ve_case "a failed and a timed-out command beside two lines at the pair" "$VE_DIR/mixed.json" "$VE_DIR/two.ledger" \
    over-cap
ve_case "a failed and a timed-out command and an empty ledger" "$VE_DIR/mixed.json" "$VE_DIR/empty.ledger" eligible

# Every result the gate holds at exit 5 is eligible under the cap and over-cap
# at two lines: a command stopped at its timeout, one that timed out inside
# itself, and a stop at the total budget that left nothing unstarted (its
# run.json lists as many invocations as the result has records). A budget
# stop that left a command unstarted, and a runaway beside a timeout, are not.
ve_result "$VE_DIR/limit.json" '[{"id": "slow", "exit_status": 143, "timed_out": true, "runaway": false,
    "not_started": false, "outcome": "timed-out-limit"}]'
ve_result "$VE_DIR/inside.json" '[{"id": "form", "exit_status": 1, "timed_out": false, "runaway": false,
    "not_started": false, "outcome": "timed-out-inside"}]'
mkdir -p "$VE_DIR/budget" "$VE_DIR/budget-unstarted"
VE_BUDGET_CMDS='[{"id": "ok", "exit_status": 0, "timed_out": false, "runaway": false, "not_started": false, "outcome": "passed"},
    {"id": "slow", "exit_status": 143, "timed_out": true, "runaway": false, "not_started": false, "outcome": "timed-out-limit"}]'
ve_result "$VE_DIR/budget/result.json" "$VE_BUDGET_CMDS" timed-out
jq -cn '{invocations: [{id: "ok"}, {id: "slow"}]}' > "$VE_DIR/budget/run.json"
ve_result "$VE_DIR/budget-unstarted/result.json" "$VE_BUDGET_CMDS" timed-out
jq -cn '{invocations: [{id: "ok"}, {id: "slow"}, {id: "later"}]}' > "$VE_DIR/budget-unstarted/run.json"
ve_result "$VE_DIR/runaway-timeout.json" '[{"id": "slow", "exit_status": 143, "timed_out": true, "runaway": false,
    "not_started": false}, {"id": "storm", "exit_status": 137, "timed_out": false, "runaway": true, "not_started": false}]'
ve_case "a command stopped at its timeout and an empty ledger" "$VE_DIR/limit.json" "$VE_DIR/empty.ledger" eligible
ve_case "a command stopped at its timeout beside two lines at the pair" "$VE_DIR/limit.json" "$VE_DIR/two.ledger" over-cap
ve_case "a command that timed out inside itself and an empty ledger" "$VE_DIR/inside.json" "$VE_DIR/empty.ledger" eligible
ve_case "a command that timed out inside itself beside two lines at the pair" "$VE_DIR/inside.json" "$VE_DIR/two.ledger" \
    over-cap
ve_case "a whole-budget stop with nothing unstarted and an empty ledger" "$VE_DIR/budget/result.json" \
    "$VE_DIR/empty.ledger" eligible
ve_case "a whole-budget stop with nothing unstarted beside two lines at the pair" "$VE_DIR/budget/result.json" \
    "$VE_DIR/two.ledger" over-cap
ve_case "a whole-budget stop that left a command unstarted" "$VE_DIR/budget-unstarted/result.json" \
    "$VE_DIR/empty.ledger" "ineligible not-started"
ve_case "a runaway beside a timed-out command" "$VE_DIR/runaway-timeout.json" "$VE_DIR/empty.ledger" \
    "ineligible runaway"

# verification_gate_exit: the exit an eligible result came through.
ve_exit_case() {
    local got
    got=$(. "$SCRIPT_DIR/verification-eligibility.sh" && verification_gate_exit "$2")
    if [ "$got" = "$3" ]; then
        pass "verification_gate_exit: $1: $3"
    else
        fail "verification_gate_exit: $1: [$got], want [$3]"
    fi
}
ve_exit_case "a failed command" "$VE_DIR/fail.json" 1
ve_exit_case "a failed and a timed-out command" "$VE_DIR/mixed.json" 1
ve_exit_case "a command stopped at its timeout" "$VE_DIR/limit.json" 5
ve_exit_case "a command that timed out inside itself" "$VE_DIR/inside.json" 5
ve_exit_case "a whole-budget stop" "$VE_DIR/budget/result.json" 5

# lock_pids <keys>: the distinct lock targets lockcalls logged for the context
# calls on the keys <keys> names (an extended regular expression), one per
# line; a call made with no lock in place logs an empty target.
lock_pids() {
    grep -E " ($1)( |\$)" "$KOTO_STUB_STORE/lockcalls" 2>/dev/null | sed -n 's/^lock\[\([^]]*\)\].*/\1/p' | sort -u
}

echo "--- the cap: two re-runs per head and merge-base, and the gate's message"
mkrepo cap "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-cap
settle s-cap
expect_rc "cap: the first attempt fails" 1
HD=$(head_dir s-cap)
CAP_STORE="$KOTO_STUB_STORE/s-cap"
CAP_LEDGER="$CAP_STORE/verification_attempts"
CAP_REQ="$CAP_STORE/verification_rerun_request"
if grep -q -F 'this is attempt' "$WORKDIR/verdict.err" || grep -q -F 'earlier attempts' "$WORKDIR/verdict.err"; then
    fail "cap: with no verification_attempts key the exit-1 message changed: $(cat "$WORKDIR/verdict.err")"
else
    pass "cap: with no verification_attempts key the exit-1 message lists no attempts"
fi

# A request, consumed by --start under the lock.
mkdir -p "$CAP_STORE"
printf 'first flake\n' > "$CAP_REQ"
rm -f "$KOTO_STUB_STORE/lockcalls"
KOTO_STUB_LOCK="$HD/lock" "$START" --start --session s-cap >"$WORKDIR/cap.out" 2>"$WORKDIR/cap.err"
RC=$?
CAP_SUP=$(readlink "$HD/lock" 2>/dev/null)
if [ "$RC" -eq 0 ] && [ ! -e "$CAP_REQ" ] && [ -f "$HD/attempts/1/result.json" ] \
    && [ "$(wc -l < "$CAP_LEDGER" | tr -d ' ')" -eq 1 ]; then
    pass "cap: --start archives attempt 1 for the request and removes the key"
else
    fail "cap: --start with a request: exit $RC, stderr $(cat "$WORKDIR/cap.err"), head dir $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi
CAP_P=$(lock_pids 'verification_rerun_request|verification_attempts')
case "$CAP_P" in
    ''|*[!0-9]*) fail "cap: --start's request and ledger calls ran under the locks [$CAP_P]: $(cat "$KOTO_STUB_STORE/lockcalls" 2>&1)" ;;
    *)
        if grep -q -F "lock[$CAP_P] context remove s-cap verification_rerun_request" "$KOTO_STUB_STORE/lockcalls" \
            && grep -q -F "lock[$CAP_P] context add s-cap verification_attempts" "$KOTO_STUB_STORE/lockcalls" \
            && { [ -z "$CAP_SUP" ] || [ "$CAP_SUP" != "$CAP_P" ]; }; then
            pass "cap: --start reads the request, writes the ledger and removes the key under one lock (pid $CAP_P), not the supervisor's"
        else
            fail "cap: the lock at each call: $(cat "$KOTO_STUB_STORE/lockcalls" 2>&1); supervisor [$CAP_SUP]"
        fi
        ;;
esac

# One earlier attempt.
settle s-cap
expect_rc "cap: attempt 2 fails too" 1
if grep -q -F 'this is attempt 2 at head' "$WORKDIR/verdict.err" \
    && grep -q -F 'attempt 1: bad failed; reason [first flake]' "$WORKDIR/verdict.err" \
    && grep -q -F 'data recorded by earlier runs' "$WORKDIR/verdict.err" \
    && grep -q -F "$HD/attempts/2/" "$WORKDIR/verdict.err" \
    && ! grep -q -F 're-run cap is spent' "$WORKDIR/verdict.err"; then
    pass "cap: the exit-1 message gives attempt 2, attempt 1's failed id and reason as data, and attempt 2's log folder"
else
    fail "cap: the message after one earlier attempt: $(cat "$WORKDIR/verdict.err")"
fi

# A second archive by hand, under the lock.
rm -f "$KOTO_STUB_STORE/lockcalls"
KOTO_STUB_LOCK="$HD/lock" "$START" --archive --session s-cap --reason "second flake" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -eq 0 ] && [ "$(wc -l < "$CAP_LEDGER" | tr -d ' ')" -eq 2 ] \
    && tail -n 1 "$CAP_LEDGER" | jq -e '.attempt == 2 and .folder == 2 and .reason == "second flake"' >/dev/null 2>&1 \
    && [ -f "$HD/attempts/2/result.json" ]; then
    pass "cap: a second archive adds attempt 2, folder 2"
else
    fail "cap: the second archive: exit $RC, stderr $(cat "$WORKDIR/archive.err"), ledger $(cat "$CAP_LEDGER" 2>&1)"
fi
CAP_P=$(lock_pids verification_attempts)
case "$CAP_P" in
    ''|*[!0-9]*) fail "cap: --archive's ledger calls ran under the locks [$CAP_P]: $(cat "$KOTO_STUB_STORE/lockcalls" 2>&1)" ;;
    *)
        [ ! -e "$HD/lock" ] && pass "cap: --archive reads and writes the ledger under one lock (pid $CAP_P) and releases it" \
            || fail "cap: --archive left the lock [$(readlink "$HD/lock" 2>/dev/null)]"
        ;;
esac

# Two earlier attempts: the cap is spent.
start s-cap
settle s-cap
expect_rc "cap: attempt 3 fails" 1
CAP_L1=$(grep -n -F 'attempt 1: bad failed; reason [first flake]' "$WORKDIR/verdict.err" | head -n 1 | cut -d: -f1)
CAP_L2=$(grep -n -F 'attempt 2: bad failed; reason [second flake]' "$WORKDIR/verdict.err" | head -n 1 | cut -d: -f1)
if grep -q -F 'this is attempt 3 at head' "$WORKDIR/verdict.err" \
    && [ -n "$CAP_L1" ] && [ -n "$CAP_L2" ] && [ "$CAP_L1" -lt "$CAP_L2" ] \
    && grep -q -F 're-run cap is spent' "$WORKDIR/verdict.err" \
    && grep -q -F 'a new head' "$WORKDIR/verdict.err" \
    && grep -q -F 'implementation_status: blocked' "$WORKDIR/verdict.err"; then
    pass "cap: the exit-1 message lists attempts 1 and 2 oldest first and names the ways out"
else
    fail "cap: the message after two earlier attempts: $(cat "$WORKDIR/verdict.err")"
fi

# Over the cap, by hand: refused, nothing moved, the ledger byte for byte.
cp "$CAP_LEDGER" "$WORKDIR/cap.ledger"
cp "$HD/result.json" "$WORKDIR/cap.result"
"$START" --archive --session s-cap --reason "third flake" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -eq 1 ] && grep -q -F 'cap is spent' "$WORKDIR/archive.err" \
    && cmp -s "$CAP_LEDGER" "$WORKDIR/cap.ledger" && cmp -s "$HD/result.json" "$WORKDIR/cap.result" \
    && [ -f "$HD/run.json" ] && [ ! -e "$HD/attempts/3/result.json" ] && [ ! -e "$HD/lock" ]; then
    pass "cap: a third --archive refuses (exit 1), naming the cap, and moves and writes nothing"
else
    fail "cap: the third --archive: exit $RC, stderr $(cat "$WORKDIR/archive.err"), head dir $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi

# Over the cap, through a request: the key goes, nothing else changes.
printf 'third flake\n' > "$CAP_REQ"
"$START" --start --session s-cap >"$WORKDIR/rr.out" 2>"$WORKDIR/rr.err"
RC=$?
if [ "$RC" -eq 0 ] && [ ! -e "$CAP_REQ" ] && grep -q -F 'cap is spent' "$WORKDIR/rr.err" \
    && cmp -s "$CAP_LEDGER" "$WORKDIR/cap.ledger" && cmp -s "$HD/result.json" "$WORKDIR/cap.result" \
    && [ ! -e "$HD/attempts/4" ] && [ ! -e "$HD/attempts/3/result.json" ] && [ ! -e "$HD/lock" ]; then
    pass "cap: a third request is removed, says the cap is spent, and starts no attempt"
else
    fail "cap: the third request: exit $RC, stderr $(cat "$WORKDIR/rr.err"), head dir $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi

# A failed ledger read at the gate holds it and records nothing.
rm -f "$CAP_STORE/verification_results.json"
OUT=$(KOTO_STUB_FAIL_KEY=verification_attempts "$VERDICT" --verdict --session s-cap 2>"$WORKDIR/verdict.err")
RC=$?
expect_rc "cap: a failed read of verification_attempts holds the gate" 2
if grep -q -F 'could not read verification_attempts' "$WORKDIR/verdict.err" \
    && [ ! -e "$CAP_STORE/verification_results.json" ]; then
    pass "cap: a failed ledger read says so and records no verification_results.json"
else
    fail "cap: a failed ledger read: stderr $(cat "$WORKDIR/verdict.err"); results $(ls "$CAP_STORE" | tr '\n' ' ')"
fi

# A ledger that reads but doesn't parse keeps exit 1 with its own line.
printf 'not json\n' >> "$CAP_LEDGER"
verdict s-cap
expect_rc "cap: a ledger that does not parse keeps the failed route" 1
if grep -q -F "re-run history can't be read" "$WORKDIR/verdict.err" \
    && grep -q -F 'no re-run is offered' "$WORKDIR/verdict.err" \
    && ! grep -q -F 'this is attempt' "$WORKDIR/verdict.err"; then
    pass "cap: a ledger that does not parse says the re-run history can't be read and offers no re-run"
else
    fail "cap: a ledger that does not parse: stderr $(cat "$WORKDIR/verdict.err")"
fi
cp "$WORKDIR/cap.ledger" "$CAP_LEDGER"

echo "--- the gate's message for a failed command beside a timed-out one"
# The mixed result exits 1 and is eligible for a re-run as a plain failure is,
# so with two lines at the pair it gets the listing of earlier attempts and the
# ways-out line. The lines are seeded newest first; the message sorts them.
cd "$WORKDIR/r-mixed" || exit 2
MX_H=$(locate_line s-mixed 1)
MX_M=$(locate_line s-mixed 2)
mkdir -p "$KOTO_STUB_STORE/s-mixed"
{
    jq -cn --arg h "$MX_H" --arg mb "$MX_M" '{attempt: 2, folder: 2, head: $h, merge_base: $mb, reason: "seeded two",
        commands: [{id: "bad", exit_status: 3, timed_out: false}, {id: "slow", exit_status: 143, timed_out: true}]}'
    jq -cn --arg h "$MX_H" --arg mb "$MX_M" '{attempt: 1, folder: 1, head: $h, merge_base: $mb, reason: "seeded one",
        commands: [{id: "bad", exit_status: 3, timed_out: false}, {id: "slow", exit_status: 143, timed_out: true}]}'
} > "$KOTO_STUB_STORE/s-mixed/verification_attempts"
verdict s-mixed
expect_rc "mixed: a failed command beside a timed-out one, two lines at the pair" 1
MX_L1=$(grep -n -F 'attempt 1: bad failed, slow timed out; reason [seeded one]' "$WORKDIR/verdict.err" | head -n 1 | cut -d: -f1)
MX_L2=$(grep -n -F 'attempt 2: bad failed, slow timed out; reason [seeded two]' "$WORKDIR/verdict.err" | head -n 1 | cut -d: -f1)
if grep -q -F 'this is attempt 3 at head' "$WORKDIR/verdict.err" \
    && [ -n "$MX_L1" ] && [ -n "$MX_L2" ] && [ "$MX_L1" -lt "$MX_L2" ] \
    && grep -q -F 're-run cap is spent' "$WORKDIR/verdict.err" \
    && grep -q -F 'a new head' "$WORKDIR/verdict.err" \
    && grep -q -F 'implementation_status: blocked' "$WORKDIR/verdict.err"; then
    pass "mixed: the message lists both attempts oldest first, failed and timed-out ids named, and names the ways out"
else
    fail "mixed: the message: $(cat "$WORKDIR/verdict.err")"
fi
# Under the cap the mixed result archives as a failure: one line, exit 1.
rm -f "$KOTO_STUB_STORE/s-mixed/verification_attempts"
MX_HD=$(head_dir s-mixed)
"$START" --archive --session s-mixed --reason "flaky beside a slow check" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -eq 0 ] && [ "$(grep -c . "$KOTO_STUB_STORE/s-mixed/verification_attempts" 2>/dev/null)" = 1 ] \
    && jq -e '.attempt == 1 and .exit == 1 and .status == "done"
              and ([.commands[] | select(.timed_out == true)] | length) == 1' \
        "$KOTO_STUB_STORE/s-mixed/verification_attempts" >/dev/null \
    && [ -f "$MX_HD/attempts/1/result.json" ]; then
    pass "mixed: --archive archives a failed command beside a timed-out one, its ledger line at exit 1"
else
    fail "mixed: --archive: exit $RC, stderr $(cat "$WORKDIR/archive.err"), ledger $(cat "$KOTO_STUB_STORE/s-mixed/verification_attempts" 2>&1)"
fi

echo "--- the hold: a re-run at exit 5"
# A timed-out check with nothing failed holds at 5 with the route open. A
# rerun there is a self-loop whose request --start reads; the cases below run
# that half of the lap, the order where --archive runs first (the gate then
# reads 75), a request beside a running suite, and the cap, which the hold
# shares with the failed route.
HR_REC="$WORKDIR/holdrr.rec"
CMDS=$(jq -cn --arg f "$HR_REC" --argjson h "$HOSTED" '{chk: {run: ["bin/recslow.sh", $f], timeout_secs: 3, hosted: $h}}')
mkrepo holdrr "$(map "$CMDS" '[]' '["chk"]')"
add_outcome_fixtures
add_recslow
change top.txt
start s-holdrr
settle s-holdrr
expect_rc "holdrr: a timed-out check, none failed, the route open" 5
HR_HD=$(head_dir s-holdrr)
HR_STORE="$KOTO_STUB_STORE/s-holdrr"
HR_LEDGER="$HR_STORE/verification_attempts"
HR_REQ="$HR_STORE/verification_rerun_request"
mkdir -p "$HR_STORE"
if grep -q -F 'verification_status: rerun with the reason in detail' "$WORKDIR/verdict.err" \
    && grep -q -F 'verification_status: hosted_of_record' "$WORKDIR/verdict.err" \
    && ! grep -q -F 'this is attempt' "$WORKDIR/verdict.err"; then
    pass "holdrr: with no verification_attempts key the hold offers rerun beside hosted_of_record, fix and blocked, and lists no attempt"
else
    fail "holdrr: the hold's message with no ledger key: $(cat "$WORKDIR/verdict.err")"
fi

# A failed ledger read at the hold holds the gate, records nothing, and leaves
# no temporary file behind.
rm -f "$HR_STORE/verification_results.json"
mkdir -p "$WORKDIR/cvtmp-fail"
OUT=$(TMPDIR="$WORKDIR/cvtmp-fail" KOTO_STUB_FAIL_KEY=verification_attempts "$VERDICT" --verdict --session s-holdrr \
    2>"$WORKDIR/verdict.err")
RC=$?
expect_rc "holdrr: a failed read of verification_attempts at the hold holds the gate" 2
if grep -q -F 'could not read verification_attempts' "$WORKDIR/verdict.err" \
    && [ ! -e "$HR_STORE/verification_results.json" ] && [ -z "$(ls -A "$WORKDIR/cvtmp-fail")" ]; then
    pass "holdrr: a failed ledger read at exit 5 says so, records no verification_results.json and leaves no temporary file"
else
    fail "holdrr: a failed ledger read at exit 5: stderr $(cat "$WORKDIR/verdict.err"); results $(ls "$HR_STORE" | tr '\n' ' '); tmp $(ls -A "$WORKDIR/cvtmp-fail" | tr '\n' ' ')"
fi

# The rerun lap's launcher half: --start archives the timed-out attempt, its
# ledger line at exit 5, and starts attempt 2.
printf 'the host was loaded\n' > "$HR_REQ"
"$START" --start --session s-holdrr >"$WORKDIR/hr.out" 2>"$WORKDIR/hr.err"
RC=$?
if [ "$RC" -eq 0 ] && [ ! -e "$HR_REQ" ] && [ -f "$HR_HD/attempts/1/result.json" ] \
    && [ "$(grep -c . "$HR_LEDGER" 2>/dev/null)" = 1 ] \
    && jq -e '.attempt == 1 and .folder == 1 and .exit == 5 and .status == "done" and .reason == "the host was loaded"
              and .commands[0].id == "chk" and .commands[0].timed_out == true' "$HR_LEDGER" >/dev/null; then
    pass "holdrr: a request at the hold archives the timed-out attempt with exit 5 in its ledger line and removes the key"
else
    fail "holdrr: a request at the hold: exit $RC, stderr $(cat "$WORKDIR/hr.err"), ledger $(cat "$HR_LEDGER" 2>&1)"
fi

# One earlier attempt: the hold lists it and still offers rerun. This gate
# run reads the ledger and leaves none of its temporary files behind.
settle s-holdrr
mkdir -p "$WORKDIR/cvtmp"
OUT=$(TMPDIR="$WORKDIR/cvtmp" "$VERDICT" --verdict --session s-holdrr 2>"$WORKDIR/verdict.err")
RC=$?
expect_rc "holdrr: attempt 2 times out too: the hold again" 5
if grep -q -F 'this is attempt 2 at head' "$WORKDIR/verdict.err" \
    && grep -q -F 'attempt 1: chk timed out; reason [the host was loaded]' "$WORKDIR/verdict.err" \
    && grep -q -F 'data recorded by earlier runs' "$WORKDIR/verdict.err" \
    && grep -q -F "$HR_HD/attempts/2/" "$WORKDIR/verdict.err" \
    && grep -q -F 'verification_status: rerun with the reason in detail' "$WORKDIR/verdict.err" \
    && ! grep -q -F 're-run cap is spent' "$WORKDIR/verdict.err"; then
    pass "holdrr: the exit-5 message gives attempt 2, attempt 1's timed-out id and reason as data, and offers rerun"
else
    fail "holdrr: the exit-5 message after one earlier attempt: $(cat "$WORKDIR/verdict.err")"
fi
[ -z "$(ls -A "$WORKDIR/cvtmp")" ] \
    && pass "holdrr: a gate run that reads the ledger leaves none of its temporary files behind" \
    || fail "holdrr: the gate run left $(ls -A "$WORKDIR/cvtmp" | tr '\n' ' ')"
n=$(grep -c '^[[:space:]]*trap ' "$VERDICT")
[ "$n" -eq 1 ] && pass "check-verification.sh sets one EXIT trap" \
    || fail "check-verification.sh sets $n traps"

# The archive-first order: --archive at the hold, the gate reads 6 (no result
# and no run in flight, so the run goes back to verification_ready, whose go
# starts one), and the request that follows starts the next attempt with one ledger line for the
# archived attempt.
"$START" --archive --session s-holdrr --reason "the host was loaded again" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -eq 0 ] && [ "$(grep -c . "$HR_LEDGER" 2>/dev/null)" = 2 ] \
    && tail -n 1 "$HR_LEDGER" | jq -e '.attempt == 2 and .folder == 2 and .exit == 5' >/dev/null \
    && [ -f "$HR_HD/attempts/2/result.json" ]; then
    pass "holdrr: --archive at the hold archives attempt 2, its ledger line at exit 5"
else
    fail "holdrr: --archive at the hold: exit $RC, stderr $(cat "$WORKDIR/archive.err"), ledger $(cat "$HR_LEDGER" 2>&1)"
fi
verdict s-holdrr
expect_rc "holdrr: after --archive at the hold, nothing in flight" 6
cp "$HR_LEDGER" "$WORKDIR/holdrr.ledger"
printf 'the host was loaded again\n' > "$HR_REQ"
"$START" --start --session s-holdrr >"$WORKDIR/hr.out" 2>"$WORKDIR/hr.err"
RC=$?
HR_SUP=$(readlink "$HR_HD/lock" 2>/dev/null)
if [ "$RC" -eq 0 ] && [ ! -e "$HR_REQ" ] && grep -q -F 'rerun request dropped' "$WORKDIR/hr.err" \
    && cmp -s "$HR_LEDGER" "$WORKDIR/holdrr.ledger" && [ -n "$HR_SUP" ]; then
    pass "holdrr: a request at 75 after --archive starts the next attempt, the ledger still one line per archived attempt"
else
    fail "holdrr: a request at 75: exit $RC, stderr $(cat "$WORKDIR/hr.err"), lock [$HR_SUP], ledger $(cat "$HR_LEDGER" 2>&1)"
fi
# Attempt 3 logs to attempts/3/. Its supervisor creates that log as it starts
# the command, so the wait below is for that file, and the snapshots that
# follow are of what an archive changes: the archived results and the attempt
# folders, not the running attempt's log.
n=0
while [ ! -e "$HR_HD/attempts/3/0-chk.log" ] && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
[ -e "$HR_HD/attempts/3/0-chk.log" ] && pass "holdrr: attempt 3 logs to attempts/3/" \
    || fail "holdrr: attempts/3/ holds [$(ls "$HR_HD/attempts/3" 2>/dev/null | tr '\n' ' ')]"
# Attempt 3 is still running: another request is dropped and archives nothing.
if [ -n "$HR_SUP" ] && kill -0 "$HR_SUP" 2>/dev/null; then
    ls "$HR_HD/attempts" > "$WORKDIR/holdrr.before" 2>&1
    HR_ARCHIVED=$(archived_count "$HR_HD")
    printf 'while running\n' > "$HR_REQ"
    "$START" --start --session s-holdrr >"$WORKDIR/hr.out" 2>"$WORKDIR/hr.err"
    RC=$?
    ls "$HR_HD/attempts" > "$WORKDIR/holdrr.after" 2>&1
    if [ "$RC" -eq 0 ] && [ ! -e "$HR_REQ" ] && grep -q -F 'no longer current' "$WORKDIR/hr.err" \
        && cmp -s "$HR_LEDGER" "$WORKDIR/holdrr.ledger" && cmp -s "$WORKDIR/holdrr.before" "$WORKDIR/holdrr.after" \
        && [ "$(archived_count "$HR_HD")" = "$HR_ARCHIVED" ] && [ ! -e "$HR_HD/attempts/3/result.json" ]; then
        pass "holdrr: a request at 75 beside a running suite is removed and archives nothing"
    else
        fail "holdrr: a request beside the running attempt 3: exit $RC, stderr $(cat "$WORKDIR/hr.err"), ledger $(cat "$HR_LEDGER" 2>&1), attempts $(tr '\n' ' ' < "$WORKDIR/holdrr.before") then $(tr '\n' ' ' < "$WORKDIR/holdrr.after")"
    fi
else
    fail "holdrr: attempt 3's supervisor [$HR_SUP] was not running after the request at 75"
fi

# Two earlier attempts: the cap is spent, and the hold says so and offers only
# the other three values.
settle s-holdrr
expect_rc "holdrr: attempt 3 times out: the hold again" 5
HR_L1=$(grep -n -m 1 -F 'attempt 1: chk timed out; reason [the host was loaded]' "$WORKDIR/verdict.err" | cut -d: -f1)
HR_L2=$(grep -n -m 1 -F 'attempt 2: chk timed out; reason [the host was loaded again]' "$WORKDIR/verdict.err" | cut -d: -f1)
if grep -q -F 'this is attempt 3 at head' "$WORKDIR/verdict.err" \
    && [ -n "$HR_L1" ] && [ -n "$HR_L2" ] && [ "$HR_L1" -lt "$HR_L2" ] \
    && grep -q -F 're-run cap is spent' "$WORKDIR/verdict.err" \
    && grep -q -F 'verification_status: hosted_of_record' "$WORKDIR/verdict.err" \
    && ! grep -q -F 'verification_status: rerun' "$WORKDIR/verdict.err"; then
    pass "holdrr: over the cap the exit-5 message lists attempts 1 and 2 oldest first, says the cap is spent and offers no rerun"
else
    fail "holdrr: the exit-5 message after two earlier attempts: $(cat "$WORKDIR/verdict.err")"
fi

# A rerun over the cap: the key goes, the ledger and the attempt folders stay
# as they were, nothing starts, and the gate holds at 5 again.
cp "$HR_LEDGER" "$WORKDIR/holdrr.ledger"
cp "$HR_HD/result.json" "$WORKDIR/holdrr.result"
ls -R "$HR_HD/attempts" > "$WORKDIR/holdrr.before" 2>&1
printf 'a third time\n' > "$HR_REQ"
"$START" --start --session s-holdrr >"$WORKDIR/hr.out" 2>"$WORKDIR/hr.err"
RC=$?
ls -R "$HR_HD/attempts" > "$WORKDIR/holdrr.after" 2>&1
if [ "$RC" -eq 0 ] && [ ! -e "$HR_REQ" ] && grep -q -F 'cap is spent' "$WORKDIR/hr.err" \
    && cmp -s "$HR_LEDGER" "$WORKDIR/holdrr.ledger" && cmp -s "$HR_HD/result.json" "$WORKDIR/holdrr.result" \
    && cmp -s "$WORKDIR/holdrr.before" "$WORKDIR/holdrr.after" && [ ! -e "$HR_HD/attempts/4" ] \
    && [ ! -e "$HR_HD/lock" ]; then
    pass "holdrr: a rerun over the cap removes the key, says the cap is spent, and leaves the ledger and attempt folders unchanged"
else
    fail "holdrr: a rerun over the cap: exit $RC, stderr $(cat "$WORKDIR/hr.err"), head dir $(ls -R "$HR_HD" 2>&1 | tr '\n' ' ')"
fi
verdict s-holdrr
expect_rc "holdrr: after a rerun over the cap the gate holds at 5 again" 5

echo "--- a re-run request while a suite is running"
mkrepo rrlive "$(map '{"slow": {"run": ["bin/slow.sh"], "timeout_secs": 60}}' '[]' '["slow"]')"
change top.txt
start s-rrlive
HD=$(head_dir s-rrlive)
n=0
while [ ! -e "$HD/attempts/1/0-slow.log" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
SUP=$(readlink "$HD/lock" 2>/dev/null)
SLOWPID=""
command -v pgrep >/dev/null 2>&1 && SLOWPID=$(pgrep -f "$WORKDIR/r-rrlive/bin/slow.sh" 2>/dev/null | head -n 1)
if [ -n "$SUP" ] && kill -0 "$SUP" 2>/dev/null; then
    LIVE_STORE="$KOTO_STUB_STORE/s-rrlive"
    mkdir -p "$LIVE_STORE"
    ledger_line "$OTHER_SHA" "$OTHER_SHA" 1 1 "another head" > "$LIVE_STORE/verification_attempts"
    cp "$LIVE_STORE/verification_attempts" "$WORKDIR/rrlive.ledger"
    ls -R "$HD/attempts" > "$WORKDIR/rrlive.before" 2>&1
    printf 'flaky while running\n' > "$LIVE_STORE/verification_rerun_request"
    "$START" --start --session s-rrlive >"$WORKDIR/rr.out" 2>"$WORKDIR/rr.err"
    RC=$?
    ls -R "$HD/attempts" > "$WORKDIR/rrlive.after" 2>&1
    if [ "$RC" -eq 0 ] && [ ! -e "$LIVE_STORE/verification_rerun_request" ] \
        && grep -q -F 'rerun request dropped' "$WORKDIR/rr.err" && grep -q -F 'no longer current' "$WORKDIR/rr.err" \
        && cmp -s "$LIVE_STORE/verification_attempts" "$WORKDIR/rrlive.ledger" \
        && cmp -s "$WORKDIR/rrlive.before" "$WORKDIR/rrlive.after" \
        && [ "$(archived_count "$HD")" -eq 0 ] && [ "$(readlink "$HD/lock" 2>/dev/null)" = "$SUP" ]; then
        pass "a request beside a running suite is removed, says the result it named is no longer current, and archives nothing"
    else
        fail "a request beside a running suite: exit $RC, stderr $(cat "$WORKDIR/rr.err"), ledger $(cat "$LIVE_STORE/verification_attempts" 2>&1), attempts $(tr '\n' ' ' < "$WORKDIR/rrlive.after")"
    fi
    kill -TERM "$SUP" 2>/dev/null
    n=0
    while kill -0 "$SUP" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
else
    fail "a request beside a running suite: the slow suite never started (supervisor [$SUP])"
fi
[ -n "$SLOWPID" ] && kill -KILL -- "-$SLOWPID" 2>/dev/null

echo "--- an earlier merge-base's attempts don't count"
mkrepo mbmove "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
change top.txt
start s-mbmove
settle s-mbmove
expect_rc "mbmove: the first attempt fails" 1
HD=$(head_dir s-mbmove)
MB_LEDGER="$KOTO_STUB_STORE/s-mbmove/verification_attempts"
MB0=$(locate_line s-mbmove 2)
"$START" --archive --session s-mbmove --reason "flaky at the first merge-base" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
[ "$RC" -eq 0 ] && pass "mbmove: the first merge-base's failure archives" \
    || fail "mbmove: the first archive: exit $RC, stderr $(cat "$WORKDIR/archive.err")"
git branch -f main HEAD~1
MB1=$(locate_line s-mbmove 2)
[ -n "$MB1" ] && [ "$MB1" != "$MB0" ] && pass "mbmove: moving main moves the merge-base at the same head" \
    || fail "mbmove: the merge-base is still [$MB1]"
start s-mbmove
settle s-mbmove
expect_rc "mbmove: the first attempt at the new merge-base fails" 1
! grep -q -F 'this is attempt' "$WORKDIR/verdict.err" \
    && pass "mbmove: the gate lists no attempt from the earlier merge-base" \
    || fail "mbmove: the gate counted the earlier merge-base: $(cat "$WORKDIR/verdict.err")"
"$START" --archive --session s-mbmove --reason "flaky at the second merge-base" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -eq 0 ] && [ "$(wc -l < "$MB_LEDGER" | tr -d ' ')" -eq 2 ] \
    && tail -n 1 "$MB_LEDGER" | jq -e --arg mb "$MB1" '.attempt == 1 and .folder == 2 and .merge_base == $mb' >/dev/null 2>&1 \
    && [ -f "$HD/attempts/2/result.json" ]; then
    pass "mbmove: the earlier merge-base's line and folder don't count: attempt 1, folder 2, the new merge-base"
else
    fail "mbmove: the second archive: exit $RC, stderr $(cat "$WORKDIR/archive.err"), ledger $(cat "$MB_LEDGER" 2>&1)"
fi

echo "--- the ledger and the disk disagree"
mkrepo disagree "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-disagree
settle s-disagree
expect_rc "disagree: the first attempt fails" 1
HD=$(head_dir s-disagree)
DG_LEDGER="$KOTO_STUB_STORE/s-disagree/verification_attempts"
"$START" --archive --session s-disagree --reason "flaky" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
[ "$RC" -eq 0 ] && pass "disagree: attempt 1 archives" \
    || fail "disagree: the first archive: exit $RC, stderr $(cat "$WORKDIR/archive.err")"
start s-disagree
settle s-disagree
expect_rc "disagree: attempt 2 fails" 1
cp "$DG_LEDGER" "$WORKDIR/disagree.ledger"
cp "$HD/result.json" "$WORKDIR/disagree.result"
rm -f "$DG_LEDGER"
"$START" --archive --session s-disagree --reason "flaky again" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -eq 1 ] && grep -q -F 'disagree' "$WORKDIR/archive.err" && [ ! -e "$DG_LEDGER" ] \
    && cmp -s "$HD/result.json" "$WORKDIR/disagree.result" && [ -f "$HD/run.json" ] \
    && [ "$(archived_count "$HD")" -eq 1 ] && [ ! -e "$HD/attempts/2/result.json" ]; then
    pass "disagree: a removed ledger key beside an archived attempt refuses, moving and writing nothing"
else
    fail "disagree: a removed key: exit $RC, stderr $(cat "$WORKDIR/archive.err"), head dir $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi
cp "$WORKDIR/disagree.ledger" "$DG_LEDGER"
rm -rf "$HD/attempts/1"
"$START" --archive --session s-disagree --reason "flaky again" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -eq 1 ] && grep -q -F 'disagree' "$WORKDIR/archive.err" \
    && cmp -s "$DG_LEDGER" "$WORKDIR/disagree.ledger" && cmp -s "$HD/result.json" "$WORKDIR/disagree.result" \
    && [ -f "$HD/run.json" ] && [ "$(archived_count "$HD")" -eq 0 ]; then
    pass "disagree: a ledger line whose folder was pruned refuses, the ledger unchanged and nothing moved"
else
    fail "disagree: a pruned folder: exit $RC, stderr $(cat "$WORKDIR/archive.err"), head dir $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi

echo "--- an archive stopped between its ledger write and its move"
mkrepo recover "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-recover
settle s-recover
expect_rc "recover: the first attempt fails" 1
HD=$(head_dir s-recover)
RV_H=$(locate_line s-recover 1)
RV_M=$(jq -r .merge_base "$HD/result.json")
RV_LEDGER="$KOTO_STUB_STORE/s-recover/verification_attempts"
mkdir -p "$KOTO_STUB_STORE/s-recover"
# recover_refused <label>: --archive refuses beside the seeded ledger, which
# stays byte for byte, and nothing moves.
recover_refused() {
    local rc
    cp "$RV_LEDGER" "$WORKDIR/recover.ledger"
    "$START" --archive --session s-recover --reason "flaky" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
    rc=$?
    if [ "$rc" -eq 1 ] && cmp -s "$RV_LEDGER" "$WORKDIR/recover.ledger" \
        && [ -f "$HD/result.json" ] && [ -f "$HD/run.json" ] && [ "$(archived_count "$HD")" -eq 0 ]; then
        pass "recover: $1: --archive refuses, moving and writing nothing"
    else
        fail "recover: $1: --archive exit $rc, stderr $(cat "$WORKDIR/archive.err"), head dir $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
    fi
}
{
    ledger_line "$RV_H" "$RV_M" 1 1 "stopped"
    ledger_line "$RV_H" "$OTHER_SHA" 1 1 "another merge-base"
} > "$RV_LEDGER"
recover_refused "the last line is at another merge-base"
ledger_line "$RV_H" "$RV_M" 1 2 "stopped" > "$RV_LEDGER"
recover_refused "the last line names another folder"
ledger_line "$RV_H" "$RV_M" 1 1 "stopped" > "$RV_LEDGER"
cp "$RV_LEDGER" "$WORKDIR/recover.ledger"
"$START" --archive --session s-recover --reason "flaky" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -eq 0 ] && cmp -s "$RV_LEDGER" "$WORKDIR/recover.ledger" \
    && [ -f "$HD/attempts/1/result.json" ] && [ -f "$HD/attempts/1/run.json" ] \
    && [ ! -e "$HD/result.json" ] && [ ! -e "$HD/run.json" ] \
    && grep -q -F 'its ledger line was already written' "$WORKDIR/archive.out"; then
    pass "recover: a last line naming this attempt's empty folder finishes the move and writes no second line"
else
    fail "recover: exit $RC, stdout $(cat "$WORKDIR/archive.out"), stderr $(cat "$WORKDIR/archive.err"), ledger $(cat "$RV_LEDGER" 2>&1)"
fi

# The same ledger shape beside a passing result: still refused.
cd "$WORKDIR/r-att" || exit 2
start s-recpass
settle s-recpass
expect_rc "recpass: a passing result" 0
HD=$(head_dir s-recpass)
mkdir -p "$KOTO_STUB_STORE/s-recpass"
ledger_line "$(locate_line s-recpass 1)" "$(locate_line s-recpass 2)" 1 1 "stopped" > "$KOTO_STUB_STORE/s-recpass/verification_attempts"
cp "$KOTO_STUB_STORE/s-recpass/verification_attempts" "$WORKDIR/recpass.ledger"
"$START" --archive --session s-recpass --reason "flaky" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -eq 1 ] && grep -q -F 'ineligible passed' "$WORKDIR/archive.err" \
    && cmp -s "$KOTO_STUB_STORE/s-recpass/verification_attempts" "$WORKDIR/recpass.ledger" \
    && [ -f "$HD/result.json" ] && [ "$(archived_count "$HD")" -eq 0 ]; then
    pass "recpass: recovery still refuses a passing result, moving and writing nothing"
else
    fail "recpass: exit $RC, stderr $(cat "$WORKDIR/archive.err"), head dir $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi

echo "--- run.json's attempt"
mkrepo runbad "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-runbad
settle s-runbad
expect_rc "runbad: a failed command" 1
HD=$(head_dir s-runbad)
jq '.attempt = 1.5' "$HD/run.json" > "$WORKDIR/runbad.json"
mv "$WORKDIR/runbad.json" "$HD/run.json"
expect_archive_refused "a run.json attempt of 1.5" s-runbad "flaky" "not a whole number"
jq '.attempt = "1/../x"' "$HD/run.json" > "$WORKDIR/runbad.json"
mv "$WORKDIR/runbad.json" "$HD/run.json"
expect_archive_refused "a run.json attempt that is a path" s-runbad "flaky" "not a whole number"
# No attempt key at all: a run.json from before attempt folders, archived into
# the next free folder (attempts/1 already holds this run's logs).
jq 'del(.attempt)' "$HD/run.json" > "$WORKDIR/runbad.json"
mv "$WORKDIR/runbad.json" "$HD/run.json"
"$START" --archive --session s-runbad --reason "flaky" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
if [ "$RC" -eq 0 ] && [ -f "$HD/attempts/2/result.json" ] && [ -f "$HD/attempts/2/run.json" ] \
    && head -n 1 "$KOTO_STUB_STORE/s-runbad/verification_attempts" | jq -e '.attempt == 1 and .folder == 2' >/dev/null 2>&1; then
    pass "runbad: a run.json with no attempt key archives into the next free folder"
else
    fail "runbad: no attempt key: exit $RC, stderr $(cat "$WORKDIR/archive.err"), head dir $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi

echo "--- cleaning the reason and the command ids"
mkrepo clean "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-clean
settle s-clean
expect_rc "clean: a failed command" 1
HD=$(head_dir s-clean)
# Built with jq: bash 3.2 has no \u escapes in $'...'. The code points past
# ASCII come from implode, so this file stays ASCII: 8203 is U+200B (zero-width
# space), 65279 U+FEFF (byte-order mark), 8238 U+202E (right-to-left override).
EMPTY_DIRTY=$(jq -rn '"\u001b]0;title\u0007" + ([8203] | implode) + "\n" + ([65279] | implode)')
expect_archive_refused "a reason empty after cleaning" s-clean "$EMPTY_DIRTY" "the reason is empty"
DIRTY=$(jq -rn '"flaky\nnet \u001b[31mred\u001b[0m " + ([8238] | implode) + "evil" + ([range(600) | "x"] | add)')
WANT=$(jq -rn '"flaky net red evil" + ([range(482) | "x"] | add)')
jq -c --arg id "$DIRTY" --arg legacy "$HD/0-legacy.log" --arg out "$WORKDIR/elsewhere/0-outside.log" '
    .commands[0].id = $id
    | .commands += [
        {id: "legacy", check: "legacy", argv: ["bin/fail.sh"], exit_status: 3, duration_secs: 0, timed_out: false,
         runaway: false, not_started: false, pgid: 1, log: $legacy, outcome: "failed", suites: null},
        {id: "outside", check: "outside", argv: ["bin/fail.sh"], exit_status: 3, duration_secs: 0, timed_out: false,
         runaway: false, not_started: false, pgid: 1, log: $out, outcome: "failed", suites: null}]' \
    "$HD/result.json" > "$WORKDIR/clean.result"
mv "$WORKDIR/clean.result" "$HD/result.json"
"$START" --archive --session s-clean --reason "$DIRTY" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err"
RC=$?
CL_LEDGER="$KOTO_STUB_STORE/s-clean/verification_attempts"
if [ "$RC" -eq 0 ] && [ "$(wc -l < "$CL_LEDGER" | tr -d ' ')" -eq 1 ] \
    && head -n 1 "$CL_LEDGER" | jq -e --arg w "$WANT" '.reason == $w and (.reason | length) == 500
        and .commands[0].id == $w and [.commands[].log] == ["attempts/1/0-bad.log", null, null]' >/dev/null 2>&1; then
    pass "clean: a reason and an id holding a newline, ANSI escapes, U+202E and 600 characters are stored cleaned and capped at 500 as one line; only attempts/<n>/ log paths are kept"
else
    fail "clean: exit $RC, stderr $(cat "$WORKDIR/archive.err"), ledger $(head -c 1200 "$CL_LEDGER" 2>&1)"
fi

echo "--- a failed ledger read at --start"
mkrepo ledfail "$(map '{"bad": {"run": ["bin/fail.sh"]}}' '[]' '["bad"]')"
change top.txt
start s-ledfail
settle s-ledfail
expect_rc "ledfail: a failed command" 1
HD=$(head_dir s-ledfail)
LF_STORE="$KOTO_STUB_STORE/s-ledfail"
mkdir -p "$LF_STORE"
printf 'flaky\n' > "$LF_STORE/verification_rerun_request"
KOTO_STUB_FAIL_KEY=verification_attempts "$START" --start --session s-ledfail >"$WORKDIR/rr.out" 2>"$WORKDIR/rr.err"
RC=$?
if [ "$RC" -eq 0 ] && [ -e "$LF_STORE/verification_rerun_request" ] && grep -q -F 'is kept' "$WORKDIR/rr.err" \
    && [ -f "$HD/result.json" ] && [ ! -e "$HD/attempts/1/result.json" ] \
    && [ ! -e "$LF_STORE/verification_attempts" ] && [ ! -e "$HD/lock" ]; then
    pass "ledfail: a failed ledger read keeps the request and re-runs nothing"
else
    fail "ledfail: exit $RC, stderr $(cat "$WORKDIR/rr.err"), head dir $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi

# --- coverage units through the local runner -------------------------------------------------
#
# A selected command whose id is a unit of the map's `coverage` section runs
# through scripts/local-ci.sh, once for all such units, and not in the working
# tree. The runner is a stand-in named by SHIRABE_LOCAL_CI_RUNNER: it logs its
# arguments to $LCI_STUB_CALLS, writes a record whose `units` are
# $LCI_STUB_UNITS (none when that is empty), prints the record line the real
# runner prints, and exits $LCI_STUB_EXIT. With LCI_STUB_SAYS it prints that
# first and then runs on until $LCI_STUB_HOLD.go exists, its pid in
# $LCI_STUB_HOLD.

LCI_STUB="$WORKDIR/bin/local-ci-stub.sh"
cat > "$LCI_STUB" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$LCI_STUB_CALLS"
echo "local-ci: a stand-in report"
if [ -n "${LCI_STUB_SAYS-}" ] && [ ! -e "$LCI_STUB_HOLD.go" ]; then
    printf '%s\n' "$LCI_STUB_SAYS"
    echo $$ > "$LCI_STUB_HOLD"
    # A loop, so that it ends soon after the file appears.
    while [ ! -e "$LCI_STUB_HOLD.go" ]; do sleep 0.1; done
fi
if [ -n "${LCI_STUB_UNITS-}" ]; then
    rec="$LCI_STUB_DIR/record-$$.json"
    printf '{"schema":"shirabe-local-ci-record/v1","exit_code":%s,"units":%s}\n' "$LCI_STUB_EXIT" "$LCI_STUB_UNITS" > "$rec"
    echo "local-ci: record $rec"
fi
echo "local-ci: the stand-in exits $LCI_STUB_EXIT" >&2
exit "$LCI_STUB_EXIT"
EOF
chmod +x "$LCI_STUB"
export LCI_STUB_DIR="$WORKDIR/lci"
mkdir -p "$LCI_STUB_DIR"

# lci_case <session> <exit> <units json or empty>: a new head, then --start
# with the stand-in answering <exit> and <units>, settled.
lci_case() {
    change top.txt
    rm -f "$WORKDIR/cov.rec" "$WORKDIR/other.rec" "$WORKDIR/sig.rec"
    export LCI_STUB_CALLS="$WORKDIR/lci-$1.calls" LCI_STUB_EXIT="$2" LCI_STUB_UNITS="$3"
    : > "$LCI_STUB_CALLS"
    SHIRABE_LOCAL_CI_RUNNER=$LCI_STUB start "$1"
    settle "$1"
}

LCI_MAP=$(jq -cn --arg c "$WORKDIR/cov.rec" --arg o "$WORKDIR/other.rec" '{
    schema: "shirabe-verification-map/v1",
    commands: {cov: {run: ["bin/rec.sh", $c, "cov"]}, other: {run: ["bin/rec.sh", $o, "other"]}},
    entries: [], default: ["cov", "other"],
    coverage: [{id: "cov", run: ["bin/rec.sh", $c, "cov"], class: "neutral"}]}')
mkrepo lci "$LCI_MAP"

echo "--- coverage units: --start returns before the runner ends"
change top.txt
LCI_GATED="$WORKDIR/lci-gated.sh"
cat > "$LCI_GATED" <<EOF
#!/bin/sh
exec "$GATE_CMD" "$WORKDIR/lci-gate.rec" "$WORKDIR/lci-gate.go" $$ "$LCI_STUB" "\$@"
EOF
chmod +x "$LCI_GATED"
export LCI_STUB_CALLS="$WORKDIR/lci-gate.calls" LCI_STUB_EXIT=0 LCI_STUB_UNITS='[{"id":"cov","outcome":"passed","reason":null}]'
if SHIRABE_LOCAL_CI_RUNNER=$LCI_GATED returns_first "$START" s-lci-gate "$WORKDIR/lci-gate.go" "$START_LIMIT_MS"; then
    pass "lci gate: --start returned while the runner could not end"
else
    fail "lci gate: --start had not returned after ${START_LIMIT_MS}ms, with the runner held at the gate"
fi
[ "$RF_RC" = 0 ] || fail "lci gate: --start exited $RF_RC: $(cat "$WORKDIR/start.out")"
settle s-lci-gate
expect_rc "lci gate: the runner ends once the gate is open" 0
[ -s "$WORKDIR/lci-gate.rec" ] && pass "lci gate: the runner was the one held" || fail "lci gate: the runner never ran"

echo "--- coverage units: a unit the runner passes"
lci_case s-lci-pass 0 '[{"id":"cov","outcome":"passed","reason":null}]'
expect_rc "lci pass" 0
HEAD_NOW=$(git rev-parse HEAD)
[ "$(cat "$LCI_STUB_CALLS")" = "--commit $HEAD_NOW --unpushed --unit cov" ] \
    && pass "lci pass: the runner ran once, on the head, unpushed, for the unit" \
    || fail "lci pass: the runner was called with [$(cat "$LCI_STUB_CALLS")]"
[ ! -e "$WORKDIR/cov.rec" ] && pass "lci pass: the unit did not also run in the working tree" \
    || fail "lci pass: the unit ran in the working tree too"
[ -s "$WORKDIR/other.rec" ] && pass "lci pass: the other command ran in the working tree as before" \
    || fail "lci pass: the other command did not run"
expect_record "lci pass" s-lci-pass cov '.outcome == "passed" and .exit_status == 0 and .local_ci.exit == 0'
LCI_HD=$(dirname "$(result_of s-lci-pass)")
jq -e '.schema == "shirabe-local-ci-record/v1"' "$LCI_HD/local-ci.json" >/dev/null 2>&1 \
    && pass "lci pass: the runner's record is kept in the head's directory" \
    || fail "lci pass: no runner record at $LCI_HD/local-ci.json"
SHIRABE_LOCAL_CI_RUNNER=$LCI_STUB start s-lci-pass
settle s-lci-pass
[ "$(grep -c . "$LCI_STUB_CALLS")" = 1 ] && pass "lci pass: a second --start reuses the result and runs the runner no more" \
    || fail "lci pass: the runner ran $(grep -c . "$LCI_STUB_CALLS") times"

echo "--- coverage units: a unit the runner fails"
lci_case s-lci-fail 1 '[{"id":"cov","outcome":"failed","reason":"exit 3"}]'
expect_rc "lci fail" 1
expect_rule "lci fail" verification/command-failed
expect_record "lci fail" s-lci-fail cov '.outcome == "failed" and (.log | endswith("/local-ci.log")) and .local_ci.outcome == "failed"'
expect_record "lci fail: the log" s-lci-fail cov '.log as $l | ($l | type) == "string"'
LCI_LOG=$(jq -r '.commands[] | select(.id == "cov") | .log' "$(result_of s-lci-fail)")
grep -q "the stand-in exits 1" "$LCI_LOG" 2>/dev/null \
    && pass "lci fail: the command's log is the runner's output" \
    || fail "lci fail: the log [$LCI_LOG] does not hold the runner's output"
[ ! -e "$WORKDIR/cov.rec" ] && pass "lci fail: the unit did not also run in the working tree" \
    || fail "lci fail: the unit ran in the working tree too"

echo "--- coverage units: not run by the runner because of this host"
# The runner can't run the unit here, so it runs in the working tree as it
# did before units went through the runner, and the agent keeps that check.
lci_case s-lci-pin 13 '[{"id":"cov","outcome":"not-run","reason":"jq: pinned 1.7, found 1.6"}]'
expect_rc "lci pin" 0
expect_no_finding "lci pin"
expect_record "lci pin" s-lci-pin cov '.outcome == "passed" and (.local_ci.fallback | contains("pinned 1.7"))'
[ -e "$WORKDIR/cov.rec" ] && pass "lci pin: a unit the runner did not run here runs in the working tree" \
    || fail "lci pin: the unit did not run in the working tree"
lci_case s-lci-plat 0 '[{"id":"cov","outcome":"not-covered","reason":"linux-bound: this run is on macos"}]'
expect_rc "lci not covered" 0
expect_record "lci not covered" s-lci-plat cov '.outcome == "passed" and (.local_ci.fallback | contains("macos"))'
[ -e "$WORKDIR/cov.rec" ] && pass "lci not covered: the unit runs in the working tree" \
    || fail "lci not covered: the unit did not run in the working tree"

echo "--- coverage units: a runner failure about the change"
for lci_code in 12 16 17; do
    lci_case "s-lci-x$lci_code" "$lci_code" ''
    expect_rc "lci exit $lci_code" 1
    expect_rule "lci exit $lci_code" verification/command-failed
    expect_record "lci exit $lci_code" "s-lci-x$lci_code" cov ".outcome == \"failed\" and .exit_status == $lci_code"
    [ ! -e "$WORKDIR/cov.rec" ] && pass "lci exit $lci_code: no fallback to the working tree" \
        || fail "lci exit $lci_code: the unit ran in the working tree"
done

echo "--- coverage units: the runner refuses, and the unit runs in the working tree"
lci_case s-lci-refuse 2 ''
expect_rc "lci refuse" 0
[ -s "$WORKDIR/cov.rec" ] && pass "lci refuse: the unit ran in the working tree" \
    || fail "lci refuse: the unit did not run after the runner refused"
expect_record "lci refuse" s-lci-refuse cov '.outcome == "passed" and (.local_ci.fallback | contains("exited 2"))'
change top.txt
rm -f "$WORKDIR/cov.rec"
SHIRABE_LOCAL_CI_RUNNER="$WORKDIR/no-such-runner" start s-lci-none
settle s-lci-none
expect_rc "lci no runner" 0
[ -s "$WORKDIR/cov.rec" ] && pass "lci no runner: the unit ran in the working tree" \
    || fail "lci no runner: the unit did not run"
expect_record "lci no runner" s-lci-none cov '(.local_ci.fallback | type) == "string"'

echo "--- coverage units: a command that fell back has no GitHub sign-in"
# cov falls back and other is a plain command that runs after it, in the same
# supervisor, so what other sees is the supervisor's environment once cov has
# ended. Each writes which variables are set, never a value. The token is made
# up, in the four variables and in the caller's gh config directory. The caller's
# BASH_ENV file sets GH_TOKEN again in every bash that reads it.
SO_TOKEN="made-up-token-$RANDOM$RANDOM"
SO_CONF="$WORKDIR/caller-gh"
mkdir -p "$SO_CONF"
printf 'github.com:\n    oauth_token: %s\n    user: nobody\n' "$SO_TOKEN" > "$SO_CONF/hosts.yml"
printf 'export GH_TOKEN="${GITHUB_TOKEN:-}"\n' > "$WORKDIR/so-bashenv"
SO_MAP=$(jq -cn --arg c "$WORKDIR/so-cov.rec" --arg o "$WORKDIR/so-other.rec" '{
    schema: "shirabe-verification-map/v1",
    commands: {cov: {run: ["bin/signin.sh", $c, "as-told"], timeout_secs: 5},
               other: {run: ["bin/signin.sh", $o, "0"]}},
    entries: [], default: ["cov", "other"],
    coverage: [{id: "cov", run: ["bin/signin.sh", $c, "as-told"], class: "neutral"}]}')
mkrepo "lci=so" "$SO_MAP"
cat > bin/signin.sh <<'EOF'
#!/usr/bin/env bash
{
    for v in GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN GH_HOST BASH_ENV ENV SO_MODE; do
        eval "s=\${$v+set}"
        echo "$v=${s:-unset}"
    done
    echo "dir=$GH_CONFIG_DIR"
    if [ -d "$GH_CONFIG_DIR" ]; then echo "entries=$(ls -A "$GH_CONFIG_DIR" | wc -l | tr -d ' ')"; else echo "entries=no-dir"; fi
} > "$1"
mode=$2
[ "$mode" != as-told ] || mode=$SO_MODE
[ "$mode" != hang ] || { sleep 30; mode=9; }
exit "$mode"
EOF
chmod +x bin/signin.sh
git add -A && git commit -q -m "the sign-in probe"

# so_case <session> <mode> <runner exit> <units>: a new head, then --start with a
# signed-in caller and cov ending as <mode> says: an exit status, or hang.
so_case() {
    change top.txt
    rm -f "$WORKDIR/so-cov.rec" "$WORKDIR/so-other.rec"
    export LCI_STUB_CALLS="$WORKDIR/lci-$1.calls" LCI_STUB_EXIT="$3" LCI_STUB_UNITS="$4"
    GH_TOKEN=$SO_TOKEN GITHUB_TOKEN=$SO_TOKEN GH_ENTERPRISE_TOKEN=$SO_TOKEN GITHUB_ENTERPRISE_TOKEN=$SO_TOKEN \
        GH_HOST=github.example GH_CONFIG_DIR=$SO_CONF BASH_ENV=$WORKDIR/so-bashenv ENV=$WORKDIR/so-bashenv SO_MODE=$2 SHIRABE_LOCAL_CI_RUNNER=$LCI_STUB start "$1"
    settle "$1"
    SO_HD=$(dirname "$(result_of "$1")")
}
# so_signed_out <label> <entries>: cov saw no sign-in and kept the rest of its
# environment, and other saw the caller's sign-in, whole.
so_signed_out() {
    local want
    want=$(printf '%s=unset\n' GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN GH_HOST BASH_ENV ENV; echo "SO_MODE=set"; echo "entries=$2")
    if [ "$(grep -v '^dir=' "$WORKDIR/so-cov.rec" 2>/dev/null)" = "$want" ] && ! grep -q -x -F "dir=$SO_CONF" "$WORKDIR/so-cov.rec"; then
        pass "$1: the command that fell back had no token variable and no signed-in config directory"
    else
        fail "$1: a command that falls back runs signed in; it saw: $(tr '\n' ' ' < "$WORKDIR/so-cov.rec" 2>&1)"
    fi
    want=$(printf '%s=set\n' GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN GH_HOST BASH_ENV ENV SO_MODE; echo "dir=$SO_CONF"; echo "entries=1")
    [ "$(cat "$WORKDIR/so-other.rec" 2>/dev/null)" = "$want" ] \
        && pass "$1: the supervisor's environment is unchanged after it" \
        || fail "$1: the command after it saw: $(tr '\n' ' ' < "$WORKDIR/so-other.rec" 2>&1)"
    [ -z "$(find "$SO_HD" -name '.unit-*')" ] && pass "$1: nothing made for the command is left" \
        || fail "$1: left behind: $(find "$SO_HD" -name '.unit-*')"
}
# so_says <label> <reason text>: the supervisor's log and the verdict each name
# the command and the reason in one line.
so_says() {
    local f
    for f in "$SO_HD/supervisor.log" "$WORKDIR/verdict.err"; do
        if [ "$(grep -c 'cov fell back from the local runner' "$f")" = 1 ] \
            && grep 'cov fell back from the local runner' "$f" | grep -q -F "$2"; then
            pass "$1: ${f##*/} names the command and why it fell back"
        else
            fail "$1: ${f##*/} has no single line naming cov and [$2]: $(head -c 600 "$f" 2>&1)"
        fi
    done
}

so_case s-so-pass 0 2 ''
expect_rc "signed out" 0
so_signed_out "signed out" 0
so_says "signed out" "the local runner exited 2"
expect_record "signed out" s-so-pass cov '.outcome == "passed" and .argv[0] == "bin/signin.sh" and (.local_ci | keys) == ["fallback"]'
so_case s-so-host 0 13 '[{"id":"cov","outcome":"not-run","reason":"jq: pinned 1.7, found 1.6"}]'
expect_rc "signed out, a tool off its pin" 0
so_signed_out "signed out, a tool off its pin" 0
so_says "signed out, a tool off its pin" "jq: pinned 1.7, found 1.6"
so_case s-so-fail 3 2 ''
expect_rc "signed out, the command fails" 1
so_signed_out "signed out, the command fails" 0
so_says "signed out, the command fails" "the local runner exited 2"
expect_record "signed out, the command fails" s-so-fail cov '.outcome == "failed" and .exit_status == 3'
so_case s-so-hang hang 2 ''
so_signed_out "signed out, the command times out" 0
so_says "signed out, the command times out" "the local runner exited 2"
expect_record "signed out, the command times out" s-so-hang cov '.outcome == "timed-out-limit" and .timed_out'

# With no directory for it, the command still doesn't get the caller's.
mkdir -p "$WORKDIR/nomkdir"
printf '#!/bin/sh\ncase "$*" in *.gh) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v mkdir)" > "$WORKDIR/nomkdir/mkdir"
chmod +x "$WORKDIR/nomkdir/mkdir"
export PATH="$WORKDIR/nomkdir:$STUB_PATH"
so_case s-so-nodir 0 2 ''
export PATH="$STUB_PATH"
expect_rc "signed out, no directory" 0
so_signed_out "signed out, no directory" no-dir

# A unit the runner answers for doesn't run here, and nothing says it fell back.
so_case s-so-answered 0 0 '[{"id":"cov","outcome":"passed","reason":null}]'
expect_rc "answered" 0
[ ! -e "$WORKDIR/so-cov.rec" ] && ! grep -q 'fell back' "$SO_HD/supervisor.log" "$WORKDIR/verdict.err" \
    && pass "answered: the command didn't run here and no line says it fell back" \
    || fail "answered: it ran here, or a line says it fell back: $(cat "$SO_HD/supervisor.log" "$WORKDIR/verdict.err")"

# One that fell back and can't start is named too, and nothing says it ran.
mkrepo "lci=so-gone" '{"schema":"shirabe-verification-map/v1","commands":{"cov":{"run":["bin/gone.sh"]}},"entries":[],"default":["cov"],"coverage":[{"id":"cov","run":["bin/gone.sh"],"class":"neutral"}]}'
so_case s-so-gone 0 2 ''
expect_rc "signed out, no program" 4
so_says "signed out, no program" "the local runner exited 2"
grep -q 'ran here' "$WORKDIR/verdict.err" && fail "signed out, no program: the verdict says it ran: $(cat "$WORKDIR/verdict.err")" \
    || pass "signed out, no program: the verdict doesn't say it ran"

SO_FOUND=$(grep -rlF "$SO_TOKEN" "$WORKDIR" 2>/dev/null | grep -v -x -F "$SO_CONF/hosts.yml")
[ -z "$SO_FOUND" ] && pass "signed out: the token is in no output, log or record" \
    || fail "signed out: the token is in $SO_FOUND"

echo "--- coverage units: the runner is stopped at its bound"
# A stopped runner leaves no record, and its log says how each unit stood. The
# stand-in prints what the real runner prints, then sleeps past the budget.
# The failed unit's tail holds a line that reads as another unit's failure.
LCI_STOP="$WORKDIR/bin/local-ci-stop.sh"
cat > "$LCI_STOP" <<'EOF'
#!/bin/sh
trap '[ "$LCI_STOP_LAST" = none ] || echo "local-ci: stopped while running ur: its output $LCI_STOP_LAST" >&2; exit 143' TERM
echo "local-ci: running up" >&2
printf 'unit %-32s %-12s %-11s %6s\n' up neutral passed 1s
echo "local-ci: running uf@linux" >&2
printf 'unit %-32s %-12s %-11s %6s  %s\n' uf@linux per-platform failed 1s "exit status 1"
echo "--- uf@linux: the last 40 lines of its output" >&2
printf 'unit %-32s %-12s %-11s %6s\n' un neutral failed 1s
echo "--- uf@linux: end of output" >&2
echo "local-ci: running ur" >&2
sleep 30 &
wait
EOF
chmod +x "$LCI_STOP"
mkrepo lcistop "$(jq -cn '
    [("up", "uf", "ur", "un") | {id: ., run: ["bin/rec.sh", "/dev/null", .], class: "neutral"}] as $units
    | {schema: "shirabe-verification-map/v1", entries: [], default: [$units[].id],
       commands: ([$units[] | {key: .id, value: {run: .run}}] | from_entries), coverage: $units}')"
for lci_last in "shows no failure so far" "already shows a failure" none; do
    lci_s="s-lcistop-$(printf '%s' "$lci_last" | cut -d' ' -f1)"
    change top.txt
    SHIRABE_LOCAL_CI_RUNNER=$LCI_STOP LCI_STOP_LAST=$lci_last SHIRABE_VERIFICATION_BUDGET_SECS=4 start "$lci_s"
    settle "$lci_s"
    expect_rc "runner stopped, $lci_last" 1
    expect_record "runner stopped, $lci_last: a unit it had failed" "$lci_s" uf \
        '.timed_out == true and .outcome == "failed" and .progress.failed == ["uf"]'
    expect_record "runner stopped, $lci_last: a unit it had passed" "$lci_s" up \
        '.outcome == "timed-out-limit" and .progress.known == true and .progress.passed == ["up"]'
    expect_record "runner stopped, $lci_last: a unit it never started" "$lci_s" un \
        '.outcome == "timed-out-limit" and .progress.not_started == ["un"]'
    if [ "$lci_last" = "already shows a failure" ]; then
        expect_record "runner stopped while a unit that had failed was running" "$lci_s" ur \
            '.outcome == "failed" and .progress.failed == ["ur"]'
    else
        expect_record "runner stopped, $lci_last: the unit it was running" "$lci_s" ur \
            '.outcome == "timed-out-limit" and .progress.cut_off == ["ur"] and (.progress.note | contains("may be missing"))'
    fi
done

# A quoted log with no final newline runs into its end line, and the units
# after it still count. A unit with one leg not run hasn't passed, and one the
# runner says nothing about is not said to show no failure.
LCI_CUT="$WORKDIR/bin/local-ci-cut.sh"
cat > "$LCI_CUT" <<'EOF'
#!/bin/sh
[ "$LCI_CUT_DRIFT" != yes ] || echo "local-ci: drift check: 1 finding(s): the hosted workflows of the merged tree and its map disagree, so a hosted run starts something this run does not"
echo "local-ci: running the setup of up@linux: ci/setup.sh" >&2
printf 'unit %-32s %-12s %-11s %6s  %s\n' up@linux per-platform not-run - "its setup failed"
echo "--- up@linux: the last 40 lines its setup printed" >&2
printf 'local-ci: drift check: 1 finding(s): quoted--- up@linux: end of output\n' >&2
printf 'unit %-32s %-12s %-11s %6s\n' up@any per-platform passed 1s
echo "local-ci: running uf" >&2
printf 'unit %-32s %-12s %-11s %6s  %s\n' uf neutral failed 1s "exit status 1"
echo "local-ci: running ur" >&2
sleep 30
EOF
chmod +x "$LCI_CUT"
for lci_drift in no yes; do
    lci_s="s-lcicut-$lci_drift"
    change top.txt
    SHIRABE_LOCAL_CI_RUNNER=$LCI_CUT LCI_CUT_DRIFT=$lci_drift SHIRABE_VERIFICATION_BUDGET_SECS=4 start "$lci_s"
    settle "$lci_s"
    expect_record "runner stopped after a log with no final newline, drift $lci_drift: a later failed unit" "$lci_s" uf \
        '.outcome == "failed" and .progress.failed == ["uf"]'
    if [ "$lci_drift" = yes ]; then
        expect_record "runner stopped after a drift finding: a unit it never started" "$lci_s" un \
            '.outcome == "failed" and (.local_ci.reason | contains("drift check"))'
    else
        expect_record "runner stopped: a unit with one leg not run" "$lci_s" up \
            '.outcome == "timed-out-limit" and .progress.passed == []'
        expect_record "runner stopped: a unit it said nothing about" "$lci_s" ur \
            '.outcome == "timed-out-limit" and .progress.cut_off == ["ur"] and (.local_ci.reason | contains("did not say"))'
        expect_record "runner stopped with no drift finding: a unit it never started" "$lci_s" un \
            '.outcome == "timed-out-limit" and .progress.not_started == ["un"]'
    fi
done

# A sign-off-only command (`signoff_only: true`) exists only so its unit can
# be signed off on this host. When the runner says it can't run the unit here,
# for any host reason, the command is skipped with outcome skipped-no-signoff
# and one line in the supervisor's log, and never runs in the working tree. A
# command without the flag in the same run still falls back. A runner that is
# missing or refuses still falls back, flag or not.
SIG_MAP=$(jq -cn --arg c "$WORKDIR/cov.rec" --arg s "$WORKDIR/sig.rec" --arg o "$WORKDIR/other.rec" '{
    schema: "shirabe-verification-map/v1",
    commands: {sig: {run: ["bin/rec.sh", $s, "sig"], signoff_only: true},
               cov: {run: ["bin/rec.sh", $c, "cov"]}, other: {run: ["bin/rec.sh", $o, "other"]}},
    entries: [], default: ["sig", "cov", "other"],
    coverage: [{id: "sig", run: ["bin/rec.sh", $s, "sig"], class: "linux-bound"},
               {id: "cov", run: ["bin/rec.sh", $c, "cov"], class: "linux-bound"}]}')
mkrepo lcisig "$SIG_MAP"

# sig_skipped <label> <session> <reason text>: the sign-off-only command was
# skipped, never ran here, and said so in one line naming the reason.
sig_skipped() {
    local sup
    sup="$(dirname "$(result_of "$2")")/supervisor.log"
    expect_record "$1" "$2" sig '.outcome == "skipped-no-signoff" and .exit_status == null and .not_started == false
        and (.local_ci.fallback == null) and (.local_ci.reason | contains("'"$3"'"))'
    [ ! -e "$WORKDIR/sig.rec" ] && pass "$1: the sign-off-only command did not run in the working tree" \
        || fail "$1: the sign-off-only command ran in the working tree"
    if [ "$(grep -c 'sig skipped: sign-off only' "$sup" 2>/dev/null)" = 1 ] && grep 'sig skipped: sign-off only' "$sup" | grep -q -F "$3"; then
        pass "$1: one line says the command was skipped and why"
    else
        fail "$1: no single skip line naming [$3] in $sup: $(head -c 600 "$sup" 2>&1)"
    fi
}

echo "--- coverage units: a sign-off-only command this host can't sign off"
lci_case s-sig-plat 0 '[{"id":"sig","outcome":"not-covered","reason":"linux-bound: this run is on macos"},{"id":"cov","outcome":"not-covered","reason":"linux-bound: this run is on macos"}]'
expect_rc "sig platform" 0
expect_no_finding "sig platform"
sig_skipped "sig platform" s-sig-plat "this run is on macos"
expect_record "sig platform: the unflagged unit" s-sig-plat cov '.outcome == "passed" and (.local_ci.fallback | contains("macos"))'
[ -e "$WORKDIR/cov.rec" ] && pass "sig platform: the unflagged unit falls back to the working tree" \
    || fail "sig platform: the unflagged unit did not run in the working tree"
lci_case s-sig-pin 13 '[{"id":"sig","outcome":"not-run","reason":"jq: pinned 1.7, found 1.6"},{"id":"cov","outcome":"not-run","reason":"jq: pinned 1.7, found 1.6"}]'
expect_rc "sig pin" 0
expect_no_finding "sig pin"
sig_skipped "sig pin" s-sig-pin "pinned 1.7"
[ -e "$WORKDIR/cov.rec" ] && pass "sig pin: the unflagged unit falls back to the working tree" \
    || fail "sig pin: the unflagged unit did not run in the working tree"

echo "--- coverage units: a sign-off-only command the runner runs, or can't answer for"
lci_case s-sig-pass 0 '[{"id":"sig","outcome":"passed","reason":null},{"id":"cov","outcome":"passed","reason":null}]'
expect_rc "sig pass" 0
expect_record "sig pass" s-sig-pass sig '.outcome == "passed" and .exit_status == 0 and .local_ci.exit == 0'
[ ! -e "$WORKDIR/sig.rec" ] && pass "sig pass: the unit did not also run in the working tree" \
    || fail "sig pass: the unit ran in the working tree too"
lci_case s-sig-refuse 2 ''
expect_rc "sig refuse" 0
expect_record "sig refuse" s-sig-refuse sig '.outcome == "passed" and (.local_ci.fallback | contains("exited 2"))'
[ -s "$WORKDIR/sig.rec" ] && pass "sig refuse: a refused runner still falls back for a sign-off-only command" \
    || fail "sig refuse: the sign-off-only command did not run after the runner refused"
change top.txt
rm -f "$WORKDIR/sig.rec"
SHIRABE_LOCAL_CI_RUNNER="$WORKDIR/no-such-runner" start s-sig-none
settle s-sig-none
expect_rc "sig no runner" 0
expect_record "sig no runner" s-sig-none sig '.outcome == "passed" and (.local_ci.fallback | type) == "string"'
[ -s "$WORKDIR/sig.rec" ] && pass "sig no runner: a missing runner still falls back for a sign-off-only command" \
    || fail "sig no runner: the sign-off-only command did not run"
echo "--- coverage units: a re-run beside a skipped sign-off-only command"
# A skipped command is neither a pass nor a failure, so it doesn't keep a
# failure beside it from being run again, and the fresh suite asks the runner
# about it again: it is skipped again, never carried over as a pass. A result
# where nothing failed and something was skipped has nothing to run again.
lci_case s-sig-only 13 '[{"id":"sig","outcome":"not-run","reason":"jq: pinned 1.7, found 1.6"},{"id":"cov","outcome":"passed","reason":null}]'
expect_archive_refused "a result whose only command that did not pass was skipped" s-sig-only "flaky" "ineligible skipped-no-signoff"
SIG_MODE="$WORKDIR/sigrr.mode"
mkrepo sigrr "$(jq -cn --arg s "$WORKDIR/sig.rec" --arg m "$SIG_MODE" --arg f "$WORKDIR/sigrr.rec" '{
    schema: "shirabe-verification-map/v1",
    commands: {sig: {run: ["bin/rec.sh", $s, "sig"], signoff_only: true}, flaky: {run: ["bin/flaky.sh", $m, $f]}},
    entries: [], default: ["sig", "flaky"],
    coverage: [{id: "sig", run: ["bin/rec.sh", $s, "sig"], class: "linux-bound"}]}')"
printf '#!/bin/sh\necho flaky >> "$2"\n[ "$(cat "$1")" = pass ]\n' > bin/flaky.sh
chmod +x bin/flaky.sh
echo fail > "$SIG_MODE"
lci_case s-sig-rerun 13 '[{"id":"sig","outcome":"not-run","reason":"jq: pinned 1.7, found 1.6"}]'
expect_rc "sig rerun: the first attempt" 1
sig_skipped "sig rerun: the first attempt" s-sig-rerun "pinned 1.7"
HD=$(head_dir s-sig-rerun)
SIG_HEAD=$(git rev-parse HEAD)
SIG_REQ="$KOTO_STUB_STORE/s-sig-rerun/verification_rerun_request"
SIG_LEDGER="$KOTO_STUB_STORE/s-sig-rerun/verification_attempts"
mkdir -p "$KOTO_STUB_STORE/s-sig-rerun"
printf 'flaky once\n' > "$SIG_REQ"
echo pass > "$SIG_MODE"
SHIRABE_LOCAL_CI_RUNNER=$LCI_STUB "$START" --start --session s-sig-rerun >"$WORKDIR/rr.out" 2>"$WORKDIR/rr.err"
RC=$?
if [ "$RC" -eq 0 ] && [ ! -e "$SIG_REQ" ] && [ -f "$HD/attempts/1/result.json" ] \
    && jq -se 'length == 1 and .[0].attempt == 1
        and ([.[0].commands[] | select(.id == "sig")] | length == 1 and .[0].exit_status == null)' "$SIG_LEDGER" >/dev/null 2>&1; then
    pass "sig rerun: the request archives the failed attempt, the skipped command recorded with no exit status"
else
    fail "sig rerun: --start exit $RC, stderr $(cat "$WORKDIR/rr.err"), ledger $(cat "$SIG_LEDGER" 2>&1), head dir $(ls -R "$HD" 2>&1 | tr '\n' ' ')"
fi
settle s-sig-rerun
expect_rc "sig rerun: the second attempt" 0
expect_record "sig rerun: the second attempt" s-sig-rerun flaky '.outcome == "passed" and .exit_status == 0'
expect_record "sig rerun: the second attempt" s-sig-rerun sig '.outcome == "skipped-no-signoff" and .exit_status == null and .not_started == false'
[ ! -e "$WORKDIR/sig.rec" ] && pass "sig rerun: the sign-off-only command ran in the working tree in neither attempt" \
    || fail "sig rerun: the sign-off-only command ran in the working tree"
# Both attempts at a head append to one supervisor log.
[ "$(grep -c 'sig skipped: sign-off only' "$HD/supervisor.log" 2>/dev/null)" = 2 ] \
    && pass "sig rerun: the log has one skip line for each attempt" \
    || fail "sig rerun: the skip lines after two attempts: $(head -c 600 "$HD/supervisor.log" 2>&1)"
[ "$(git rev-parse HEAD)" = "$SIG_HEAD" ] && [ "$(grep -c . "$WORKDIR/sigrr.rec")" = 2 ] && [ "$(grep -c . "$LCI_STUB_CALLS")" = 2 ] \
    && pass "sig rerun: the failed command and the runner each ran twice at one head" \
    || fail "sig rerun: the command ran $(grep -c . "$WORKDIR/sigrr.rec") times, the runner $(grep -c . "$LCI_STUB_CALLS")"

# The cases below use the sign-off map again.
cd "$WORKDIR/r-lcisig" || exit 2

# --- a check skipped now that an earlier attempt failed ---------------------------------
#
# A sign-off-only command that failed or timed out, then is skipped in a later
# attempt at the same head and merge-base, has not passed: the newest attempt
# that ran it decides, past any that skipped it too. A history that can't be
# read, or whose ledger and files disagree, holds at 2.

# not_a_pass <label>: the last verdict is anything but 0.
not_a_pass() {
    if [ "$RC" -ne 0 ]; then pass "$1: not a pass"
    else fail "$1: the verdict is 0 (stderr: $(cat "$WORKDIR/verdict.err"); out: $OUT)"; fi
}

# err_has <label> <fragment>, err_lacks <label> <fragment>: the last verdict's
# stderr holds it, or doesn't.
err_has() {
    grep -qF -- "$2" "$WORKDIR/verdict.err" && pass "$1: stderr says [$2]" \
        || fail "$1: no [$2] on stderr: $(cat "$WORKDIR/verdict.err")"
}
err_lacks() {
    grep -qF -- "$2" "$WORKDIR/verdict.err" \
        && fail "$1: [$2] is on stderr: $(cat "$WORKDIR/verdict.err")" || pass "$1: stderr does not say [$2]"
}

# finding_says <label> <rule_id> <fragment>...: one finding of that rule holds
# every fragment.
finding_says() {
    local label="$1" rule="$2" msg f missing found=0
    shift 2
    while IFS= read -r msg; do
        [ -n "$msg" ] || continue
        missing=0
        for f in "$@"; do
            case "$msg" in *"$f"*) ;; *) missing=1 ;; esac
        done
        [ "$missing" -eq 1 ] || found=1
    done <<EOF
$(printf '%s\n' "$OUT" | sed -n 's/^::koto-finding:://p' | jq -r --arg r "$rule" 'select(.rule_id == $r) | .message')
EOF
    [ "$found" -eq 1 ] && pass "$label: one $rule finding says $*" \
        || fail "$label: no $rule finding says $*: [$OUT]"
}

SIG_FAILS='[{"id":"sig","outcome":"failed","reason":"exit 3"},{"id":"cov","outcome":"passed","reason":null}]'
SIG_OFF='[{"id":"sig","outcome":"not-run","reason":"jq: pinned 1.7, found 1.6"},{"id":"cov","outcome":"passed","reason":null}]'

# lci_again <session> <exit> <units json>: lci_case without the new commit, so
# the attempt is at the same head.
lci_again() {
    rm -f "$WORKDIR/cov.rec" "$WORKDIR/other.rec" "$WORKDIR/sig.rec"
    export LCI_STUB_EXIT="$2" LCI_STUB_UNITS="$3"
    SHIRABE_LOCAL_CI_RUNNER=$LCI_STUB start "$1"
    settle "$1"
}

# write_history <session> <outcome>...: earlier attempts, oldest first: a
# ledger line each and attempts/<n>/result.json, in the shapes --archive writes,
# with sig's record given that outcome (`gone` drops it) and the rest of the
# current result kept. --archive itself takes a result with a skipped check only
# when something else in it failed or timed out (verification_eligibility), so a
# history whose attempts skipped one and are clean otherwise is only ever
# written here. It replaces the session's earlier history, attempt folders included.
write_history() {
    local s="$1" hd res n=0 o
    shift
    hd=$(head_dir "$s")
    res=$(result_of "$s")
    rm -rf "$hd/attempts"
    mkdir -p "$KOTO_STUB_STORE/$s"
    : > "$WORKDIR/history.ledger"
    for o in "$@"; do
        n=$((n + 1))
        mkdir -p "$hd/attempts/$n"
        jq --arg o "$o" '
            {"passed": [0, false], "failed": [3, false], "timed-out-limit": [143, true],
             "timed-out-inside": [1, false], "skipped-no-signoff": [null, false], "odd": [0, false]} as $was
            | .commands |= [.[] | if .id != "sig" then .
                elif $o == "gone" then empty
                elif $o == "no-outcome" then del(.outcome) | .exit_status = 3 | .timed_out = false
                else .outcome = $o | .exit_status = $was[$o][0] | .timed_out = $was[$o][1] end]' \
            "$res" > "$hd/attempts/$n/result.json" || fail "$s: could not write attempt $n"
        jq -c --argjson n "$n" '{attempt: $n, folder: $n, head, merge_base, status, reason: "again",
            exit: (.commands | map(select(.exit_status != null and .exit_status != 0)
                                   | (.outcome // "") | startswith("timed-out"))
                   | if length > 0 and all then 5 else 1 end),
            archived_at: "2026-01-01T00:00:00Z",
            commands: [.commands[] | {id, exit_status, timed_out, duration_secs, log: null}]}' \
            "$hd/attempts/$n/result.json" >> "$WORKDIR/history.ledger"
    done
    cp "$WORKDIR/history.ledger" "$KOTO_STUB_STORE/$s/verification_attempts"
    [ ! -f "$hd/run.json" ] || { jq --argjson n "$((n + 1))" '.attempt = $n' "$hd/run.json" > "$WORKDIR/run.new" \
        && cp "$WORKDIR/run.new" "$hd/run.json"; }
}

echo "--- a failed check, skipped when the suite runs again"
lci_case s-skh 1 "$SIG_FAILS"
expect_rc "the unit fails" 1
"$START" --archive --session s-skh --reason "the pin was off" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err" \
    || fail "the failed attempt did not archive: $(cat "$WORKDIR/archive.err")"
lci_again s-skh 13 "$SIG_OFF"
sig_skipped "failed, then skipped" s-skh "pinned 1.7"
not_a_pass "failed, then skipped"
expect_rc "failed, then skipped, no hosted job declared" 1
finding_says "failed, then skipped" verification/command-failed "command sig" "attempt 1"
err_has "failed, then skipped" "a real fix, committed as a new head, or implementation_status: blocked"

echo "--- which earlier attempt decides"
# history_case <label> <exit> <outcome>...: the verdict on s-skh's skipped
# result after that history.
history_case() {
    local label="$1" want="$2"
    shift 2
    write_history s-skh "$@"
    verdict s-skh
    expect_rc "$label" "$want"
}
history_case "no earlier attempt" 0
expect_no_finding "no earlier attempt"
history_case "skipped in every attempt" 0 skipped-no-signoff skipped-no-signoff
expect_no_finding "skipped in every attempt"
history_case "failed, skipped, then skipped" 1 failed skipped-no-signoff
finding_says "failed, skipped, then skipped" verification/command-failed "command sig" "attempt 1"
history_case "passed, failed, then skipped" 1 passed failed
finding_says "passed, failed, then skipped" verification/command-failed "command sig" "attempt 2"
history_case "failed, passed, then skipped" 0 failed passed
expect_no_finding "failed, passed, then skipped"
history_case "timed out at its limit, then skipped" 4 timed-out-limit
finding_says "timed out at its limit, then skipped" verification/timed-out "command sig" "attempt 1"
err_has "timed out at its limit, then skipped" "the hosted-of-record route is closed"
err_has "timed out at its limit, then skipped" "A fix committed as a new head"
history_case "timed out inside, then skipped" 4 timed-out-inside
finding_says "timed out inside, then skipped" verification/timed-out "command sig" "attempt 1"
history_case "failed in a result without outcomes, then skipped" 1 no-outcome

echo "--- another head or merge-base is no history"
# at_other <label> <field>: the failed attempt is for another <field>.
at_other() {
    local hd
    write_history s-skh failed
    hd=$(head_dir s-skh)
    jq --arg f "$2" '.[$f] = "0000000000000000000000000000000000000000"' "$hd/attempts/1/result.json" > "$WORKDIR/other.json"
    cp "$WORKDIR/other.json" "$hd/attempts/1/result.json"
    jq -c --arg f "$2" '.[$f] = "0000000000000000000000000000000000000000"' "$WORKDIR/history.ledger" \
        > "$KOTO_STUB_STORE/s-skh/verification_attempts"
    verdict s-skh
    expect_rc "$1" 0
    expect_no_finding "$1"
}
at_other "a failure at another merge-base" merge_base
at_other "a failure at another head" head

echo "--- a history that can't be read is never clean"
SKH_LEDGER="$KOTO_STUB_STORE/s-skh/verification_attempts"
SKH_DIR=$(head_dir s-skh)
# unreadable_case <label>: the verdict holds at 2 with nothing recorded.
unreadable_case() {
    rm -f "$KOTO_STUB_STORE/s-skh/verification_results.json"
    verdict s-skh
    expect_rc "$1" 2
    [ ! -e "$KOTO_STUB_STORE/s-skh/verification_results.json" ] && pass "$1: nothing was recorded" \
        || fail "$1: the result was recorded"
    err_has "$1" "sig"
}
write_history s-skh passed; rm -f "$SKH_DIR/attempts/1/result.json"
unreadable_case "an archived result is missing"
write_history s-skh passed; echo '{"head": ' > "$SKH_DIR/attempts/1/result.json"
unreadable_case "an archived result does not parse"
write_history s-skh passed; echo '{"head": ' > "$SKH_LEDGER"
unreadable_case "the ledger does not parse"
write_history s-skh passed; rm -f "$SKH_LEDGER"
unreadable_case "archived results with no ledger"
write_history s-skh passed passed; sed 1d "$WORKDIR/history.ledger" > "$SKH_LEDGER"
unreadable_case "the ledger lost a line"
write_history s-skh passed; jq -c '.commands |= map(select(.id != "sig"))' "$WORKDIR/history.ledger" > "$SKH_LEDGER"
unreadable_case "the ledger does not name the command and the file does"
write_history s-skh passed; jq -c '.commands |= map(if .id == "sig" then .exit_status = 3 else . end)' "$WORKDIR/history.ledger" > "$SKH_LEDGER"
unreadable_case "the ledger says it failed and the file says it passed"
write_history s-skh gone
unreadable_case "the earlier attempt has no record of the command"
write_history s-skh odd
unreadable_case "the earlier attempt has an outcome the script doesn't know"
write_history s-skh passed
export KOTO_STUB_FAIL_KEY=verification_attempts
unreadable_case "the ledger can't be read from koto"
err_has "the ledger can't be read from koto" "tick again"
err_lacks "the ledger can't be read from koto" "The ways out are a real fix"
edited_odd=$(jq '.commands |= map(if .id == "cov" then .outcome = "odd" else . end)' "$(result_of s-skh)")
cp "$(result_of s-skh)" "$WORKDIR/skh-read.json"
printf '%s\n' "$edited_odd" > "$(result_of s-skh)"
unreadable_case "the ledger can't be read, beside an unknown outcome"
err_has "the ledger can't be read, beside an unknown outcome" "The ways out are a real fix"
cp "$WORKDIR/skh-read.json" "$(result_of s-skh)"
unset KOTO_STUB_FAIL_KEY
write_history s-skh passed; echo '{"head": ' > "$SKH_LEDGER"
verdict s-skh
err_lacks "a ledger that does not parse" "tick again"

echo "--- the other verdicts are as they were"
# edited <jq filter>: s-skh's current result edited in place, from the copy
# saved here.
cp "$(result_of s-skh)" "$WORKDIR/skh.json"
edited() { jq "$1" "$WORKDIR/skh.json" > "$(result_of s-skh)"; }
COV_FAILED='.commands |= map(if .id == "cov" then .outcome = "failed" | .exit_status = 3 else . end)'
write_history s-skh failed
edited "$COV_FAILED"
verdict s-skh
expect_rc "another check fails beside the held one" 1
finding_says "another check fails beside the held one" verification/command-failed "command cov"
finding_says "another check fails beside the held one" verification/command-failed "command sig" "attempt 1"
echo '{"head": ' > "$SKH_LEDGER"
verdict s-skh
expect_rc "a failed check, the history unreadable" 1
err_has "a failed check, the history unreadable" "sig"
edited '.commands |= map(if .id == "cov" then .not_started = true else . end)'
verdict s-skh
expect_rc "a command that did not start, the history unreadable" 4
edited '.commands |= map(if .id == "cov" then .outcome = "timed-out-limit" | .timed_out = true | .exit_status = 143 else . end)'
verdict s-skh
expect_rc "a timeout with the route closed, the history unreadable" 4
edited '.commands |= map(if .id == "sig" then .outcome = "passed" | .exit_status = 0 else . end)'
verdict s-skh
expect_rc "nothing skipped, so the unreadable history is not read" 0
expect_no_finding "nothing skipped, so the unreadable history is not read"
cp "$WORKDIR/skh.json" "$(result_of s-skh)"

echo "--- an outcome the script doesn't know is never a pass"
rm -rf "$SKH_LEDGER" "$SKH_DIR/attempts"
for odd in '"odd"' null 5 '["passed"]'; do
    edited ".commands |= map(if .id == \"cov\" then .outcome = $odd else . end)"
    rm -f "$KOTO_STUB_STORE/s-skh/verification_results.json"
    verdict s-skh
    not_a_pass "an outcome of $odd"
    expect_rc "an outcome of $odd" 2
    err_has "an outcome of $odd" "command cov"
    err_has "an outcome of $odd" "a real fix (a new head)"
    err_has "an outcome of $odd" "verification_status: blocked with the reason in detail"
    [ ! -e "$KOTO_STUB_STORE/s-skh/verification_results.json" ] && pass "an outcome of $odd: nothing was recorded" \
        || fail "an outcome of $odd: the result was recorded"
done
edited "$COV_FAILED"' | .commands |= map(if .id == "other" then .outcome = "odd" else . end)'
verdict s-skh
expect_rc "an unknown outcome beside a failed check" 1
SIG_FAILED='.commands |= map(if .id == "sig" then .outcome = "failed" | .exit_status = 3 else . end)'
edited "$SIG_FAILED"' | .status = "supervisor-error"'
verdict s-skh
expect_rc "a stopped supervisor whose result holds a sign-off-only failure" 2
err_has "a stopped supervisor whose result holds a sign-off-only failure" "Don't move it aside"
err_has "a stopped supervisor whose result holds a sign-off-only failure" "sig"
err_lacks "a stopped supervisor whose result holds a sign-off-only failure" "move that file aside and tick"
mv "$SKH_DIR/run.json" "$WORKDIR/skh-run.json"
verdict s-skh
err_has "a stopped supervisor's failure with no run.json to say what it is" "Don't move it aside"
cp "$WORKDIR/skh-run.json" "$SKH_DIR/run.json"
edited "$COV_FAILED"' | .status = "supervisor-error"'
verdict s-skh
expect_rc "a stopped supervisor whose result holds a failure no attempt can skip" 2
err_has "a stopped supervisor whose result holds a failure no attempt can skip" "move that file aside and tick"
err_lacks "a stopped supervisor whose result holds a failure no attempt can skip" "Don't move it aside"
edited '.status = "supervisor-error"'
verdict s-skh
expect_rc "a stopped supervisor whose result holds none" 2
err_has "a stopped supervisor whose result holds none" "move that file aside and tick"
cp "$WORKDIR/skh.json" "$(result_of s-skh)"

echo "--- a timed-out check, archived by --archive itself, then skipped"
# timed_out <session> <id>: the current result with that command timed out.
timed_out() {
    jq --arg id "$2" '.commands |= map(if .id == $id then .outcome = "timed-out-limit" | .timed_out = true | .exit_status = 143 else . end)' \
        "$(result_of "$1")" > "$WORKDIR/timed-out.json" && cp "$WORKDIR/timed-out.json" "$(result_of "$1")"
}
lci_case s-arcto 0 '[{"id":"sig","outcome":"passed","reason":null},{"id":"cov","outcome":"passed","reason":null}]'
timed_out s-arcto sig
"$START" --archive --session s-arcto --reason "the host was loaded" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err" \
    || fail "a timed-out sign-off-only check: --archive refused it: $(cat "$WORKDIR/archive.err")"
lci_again s-arcto 13 "$SIG_OFF"
expect_rc "timed out and archived, then skipped" 4
finding_says "timed out and archived, then skipped" verification/timed-out "command sig" "attempt 1"
# The second attempt skipped sig beside a timeout, so it can be archived too,
# and says nothing about sig: the first attempt still decides.
timed_out s-arcto cov
"$START" --archive --session s-arcto --reason "the host was loaded again" >"$WORKDIR/archive.out" 2>"$WORKDIR/archive.err" \
    || fail "a skip beside a timeout: --archive refused it: $(cat "$WORKDIR/archive.err")"
[ "$(archived_count "$(head_dir s-arcto)")" = 2 ] && pass "both attempts are archived" \
    || fail "archived attempts: $(ls "$(head_dir s-arcto)/attempts")"
lci_again s-arcto 13 "$SIG_OFF"
expect_rc "timed out and archived, then skipped twice" 4
finding_says "timed out and archived, then skipped twice" verification/timed-out "command sig" "attempt 1"

echo "--- a sign-off-only failure, and the supervisor stopped before it wrote its result"
# The runner answers for sig first, then slow runs. The supervisor is stopped
# while slow runs, and the next attempt skips sig.
SLOW_PID="$WORKDIR/sslow.pid"
mkrepo lcistopped "$(jq -c --arg p "$SLOW_PID" '.commands = {sig: .commands.sig, slow: {run: ["bin/sslow.sh", $p], timeout_secs: 60}}
    | .default = ["slow", "sig"] | .coverage |= map(select(.id == "sig"))' <<<"$SIG_MAP")"
# It runs on until <pid file>.go exists, so only the first attempt is held.
printf '#!/bin/sh\n[ ! -e "$1.go" ] || exit 0\necho $$ > "$1"\nsleep 30 &\nwait\n' > bin/sslow.sh
chmod +x bin/sslow.sh
SIG_ONLY_FAILS='[{"id":"sig","outcome":"failed","reason":"exit 3"}]'
SIG_ONLY_OFF='[{"id":"sig","outcome":"not-run","reason":"jq: pinned 1.7, found 1.6"}]'

# stop_slow <session> <signal> <exit> <units json>: a new head, whose first
# attempt has the runner's answer for sig and is stopped by <signal> while slow
# runs. Leaves slow free to finish. With STOP_RUNNER_ENDS only the supervisor
# is stopped, and the command it was running goes on to its own end.
stop_slow() {
    local n=0 sup pid
    change top.txt
    rm -f "$SLOW_PID" "$SLOW_PID.go" "$WORKDIR/sig.rec"
    export LCI_STUB_CALLS="$WORKDIR/lci-$1.calls" LCI_STUB_EXIT="$3" LCI_STUB_UNITS="$4"
    SHIRABE_LOCAL_CI_RUNNER=$LCI_STUB start "$1"
    while [ ! -s "$SLOW_PID" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    pid=$(cat "$SLOW_PID" 2>/dev/null)
    sup=$(readlink "$(head_dir "$1")/lock" 2>/dev/null)
    if [ -z "$pid" ] || [ -z "$sup" ]; then
        fail "$1: the slow command never started (pid [$pid], supervisor [$sup])"
        return
    fi
    kill "-$2" "$sup"
    n=0
    while kill -0 "$sup" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    [ "${STOP_RUNNER_ENDS-}" ] || kill -KILL -- "-$pid" 2>/dev/null
    : > "$SLOW_PID.go"
    n=0
    while kill -0 "$pid" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
}

# next_skips <session>: the next attempt at the head, which skips sig.
next_skips() {
    lci_again "$1" 13 "$SIG_ONLY_OFF"
    expect_record "$1: the next attempt" "$1" sig '.outcome == "skipped-no-signoff"'
    expect_record "$1: the next attempt" "$1" slow '.outcome == "passed"'
}

stop_slow s-stop-term TERM 1 "$SIG_ONLY_FAILS"
expect_record "TERM after the unit failed: the result keeps its record" s-stop-term sig '.outcome == "failed"'
verdict s-stop-term
expect_rc "TERM after the unit failed" 2
err_has "TERM after the unit failed" "Don't move it aside"
err_lacks "TERM after the unit failed" "move that file aside and tick"
mv "$(result_of s-stop-term)" "$WORKDIR/stop-term.json"
next_skips s-stop-term
not_a_pass "TERM after the unit failed, the result moved aside anyway"
expect_rc "TERM after the unit failed, the result moved aside anyway" 2
err_has "TERM after the unit failed, the result moved aside anyway" "attempts/1"
err_has "TERM after the unit failed, the result moved aside anyway" "sig"

stop_slow s-stop-kill KILL 1 "$SIG_ONLY_FAILS"
[ ! -e "$(result_of s-stop-kill)" ] && pass "KILL after the unit failed: no result was written" \
    || fail "KILL after the unit failed: a result was written"
verdict s-stop-kill
expect_rc "KILL after the unit failed" 6
next_skips s-stop-kill
not_a_pass "KILL after the unit failed, then skipped"
expect_rc "KILL after the unit failed, then skipped" 2
err_has "KILL after the unit failed, then skipped" "attempts/1"
[ ! -e "$KOTO_STUB_STORE/s-stop-kill/verification_results.json" ] \
    && pass "KILL after the unit failed, then skipped: nothing was recorded" \
    || fail "KILL after the unit failed, then skipped: the result was recorded"
# What the stopped attempt left decides, and no trace of the check is no pass.
NOTE="$(head_dir s-stop-kill)/attempts/1/units.json"
cp "$NOTE" "$WORKDIR/note.json" || fail "the stopped attempt left no note of the runner's answers"
note_case() {
    verdict s-stop-kill
    expect_rc "the stopped attempt's note: $1" "$2"
}
jq '.merge_base = "0000000000000000000000000000000000000000"' "$WORKDIR/note.json" > "$NOTE"
note_case "it is for another merge-base" 0
jq '.state = "waiting" | .commands = []' "$WORKDIR/note.json" > "$NOTE"
note_case "nothing had started" 0
jq '.state = "running" | .commands = []' "$WORKDIR/note.json" > "$NOTE"
note_case "the runner had not answered" 2
jq '.commands = []' "$WORKDIR/note.json" > "$NOTE"
note_case "the runner answered nothing for the check" 2
jq '.commands[0].outcome = "passed" | .commands[0].exit_status = 0' "$WORKDIR/note.json" > "$NOTE"
note_case "the check had passed" 0
jq '.commands[0].outcome = "odd"' "$WORKDIR/note.json" > "$NOTE"
note_case "an outcome the script doesn't know" 2
jq '.state = "odd"' "$WORKDIR/note.json" > "$NOTE"
note_case "a state the script doesn't know" 2
echo '{"head": ' > "$NOTE"
note_case "it does not parse" 2
rm -f "$NOTE"
note_case "there is none" 2

echo "--- an ordinary restart is not held"
stop_slow s-stop-off KILL 13 "$SIG_ONLY_OFF"
next_skips s-stop-off
expect_rc "KILL after a skip, then skipped" 0
stop_slow s-stop-offt TERM 13 "$SIG_ONLY_OFF"
verdict s-stop-offt
expect_rc "TERM after a skip" 2
err_has "TERM after a skip" "move that file aside and tick"
mv "$(result_of s-stop-offt)" "$WORKDIR/stop-offt.json"
next_skips s-stop-offt
expect_rc "TERM after a skip, the result moved aside, then skipped" 0
stop_slow s-stop-run KILL 1 "$SIG_ONLY_FAILS"
lci_again s-stop-run 0 '[{"id":"sig","outcome":"passed","reason":null}]'
expect_rc "KILL after the unit failed, then passed" 0
# Stopped attempts aren't ranked by order, so the failure still holds a skip
# after the attempt that passed.
mv "$(result_of s-stop-run)" "$WORKDIR/stop-run.json"
next_skips s-stop-run
not_a_pass "KILL after the unit failed, then passed, then skipped"
expect_rc "KILL after the unit failed, then passed, then skipped" 2
err_has "KILL after the unit failed, then passed, then skipped" "attempts/1"
# A killed run's records are never the next run's: here the runner answers
# nothing the second time, so sig runs in the working tree.
stop_slow s-stop-stale KILL 1 "$SIG_ONLY_FAILS"
lci_again s-stop-stale 2 ''
expect_record "KILL after the unit failed, then run in the working tree" s-stop-stale sig \
    '.outcome == "passed" and (.log | endswith("/local-ci.log") | not)'

echo "--- the supervisor stopped while the local runner was still running"
# stop_mid <session> <signal> <what the runner had printed>: as stop_slow, with
# the runner itself the command that is cut off.
export LCI_STUB_HOLD="$SLOW_PID"
stop_mid() {
    export LCI_STUB_SAYS="$3"
    stop_slow "$1" "$2" 1 "$SIG_ONLY_FAILS"
    unset LCI_STUB_SAYS
    expect_rc_note "$1" running
}
# expect_rc_note <session> <state>: the state of the first attempt's note.
expect_rc_note() {
    local got
    got=$(jq -r .state "$(head_dir "$1")/attempts/1/units.json" 2>/dev/null)
    [ "$got" = "$2" ] && pass "$1: the note says $2" || fail "$1: the note says [$got], expected $2"
}
MID_OFF="unit sig                              linux        not-covered      -  (linux-bound): this run is on macos"
MID_PASSED="local-ci: running sig
unit sig                              linux        passed          2s"
MID_FAILED="local-ci: running sig
unit sig                              linux        failed          2s  exit 3"
MID_OTHER="local-ci: running cov"
MID_DRIFT="local-ci: drift check: 1 finding(s): the hosted workflows of the merged tree and its map disagree"
# mid_case <session> <what> <exit> <what the runner had printed>
mid_case() {
    stop_mid "$1" KILL "$4"
    next_skips "$1"
    expect_rc "stopped mid-runner, $2, then skipped" "$3"
}
mid_case s-mid-off "the check not covered" 0 "$MID_OFF
$MID_OTHER"
mid_case s-mid-none "the check not reached" 0 "$MID_OTHER"
mid_case s-mid-pass "the check passed" 0 "$MID_PASSED
$MID_OTHER"
mid_case s-mid-fail "the check failed" 2 "$MID_FAILED
$MID_OTHER"
err_has "stopped mid-runner, the check failed, then skipped" "attempts/1"
rm -f "$(head_dir s-mid-fail)/attempts/1/local-ci.log"
verdict s-mid-fail
expect_rc "stopped mid-runner, the runner's log gone" 2
mid_case s-mid-run "the check running" 2 "local-ci: running sig"
mid_case s-mid-drift "a drift finding" 2 "$MID_DRIFT
$MID_OFF
$MID_OTHER"
# A line the check itself printed, quoted by the runner, is not an answer.
mid_case s-mid-quote "the check failed, its output quoted" 2 "$MID_FAILED
--- sig: the last 40 lines of its output
unit sig                              linux        passed          2s
--- sig: end of output
$MID_OTHER"
mid_case s-mid-open "the check failed behind an unclosed quote" 2 "--- cov: the last 40 lines of its output
$MID_FAILED"
# A killed supervisor doesn't stop the runner, which goes on to its record.
STOP_RUNNER_ENDS=1
mid_case s-end-off "the runner ending by itself, the check not covered" 0 "$MID_OFF
$MID_OTHER"
grep -q '^local-ci: record ' "$(head_dir s-end-off)/attempts/1/local-ci.log" \
    && pass "stopped mid-runner: the runner went on to its record" \
    || fail "stopped mid-runner: the runner's log has no record line"
mid_case s-end-pass "the runner ending by itself, the check passed" 0 "$MID_PASSED
$MID_OTHER"
mid_case s-end-fail "the runner ending by itself, the check failed" 2 "$MID_FAILED
$MID_OTHER"
mid_case s-end-none "the runner ending by itself, no line for the check" 2 "$MID_OTHER"
STOP_RUNNER_ENDS=""
stop_mid s-mid-term TERM "$MID_OFF
$MID_OTHER"
verdict s-mid-term
expect_rc "TERM mid-runner, the check not covered" 2
err_has "TERM mid-runner, the check not covered" "move that file aside and tick"
err_has "TERM mid-runner, the check not covered" "holds here"
mv "$(result_of s-mid-term)" "$WORKDIR/mid-term.json"
next_skips s-mid-term
expect_rc "TERM mid-runner, the check not covered, moved aside, then skipped" 0
stop_mid s-mid-termf TERM "$MID_FAILED
$MID_OTHER"
verdict s-mid-termf
expect_rc "TERM mid-runner, the check failed" 2
err_has "TERM mid-runner, the check failed" "Don't move it aside"
err_has "TERM mid-runner, the check failed" "sig"
rm -f "$SLOW_PID" "$SLOW_PID.go"
unset LCI_STUB_HOLD

echo "--- a stopped run's result holds each record once"
mkrepo lcionce "$(jq -c --arg p "$SLOW_PID" '.commands = {sig: .commands.sig, slow: {run: ["bin/sslow.sh", $p], timeout_secs: 60}}
    | .default = ["sig", "slow"] | .coverage |= map(select(.id == "sig"))' <<<"$SIG_MAP")"
printf '#!/bin/sh\n[ ! -e "$1.go" ] || exit 0\necho $$ > "$1"\nsleep 30 &\nwait\n' > bin/sslow.sh
chmod +x bin/sslow.sh
stop_slow s-stop-once TERM 1 "$SIG_ONLY_FAILS"
jq -e '[.commands[] | select(.id == "sig")] | length == 1' "$(result_of s-stop-once)" >/dev/null 2>&1 \
    && pass "TERM after the loop took the record: it is there once" \
    || fail "TERM after the loop took the record: $(jq -c '[.commands[].id]' "$(result_of s-stop-once)" 2>&1)"
rm -f "$SLOW_PID" "$SLOW_PID.go"

echo "--- a fix round and a check skipped for want of a sign-off"
# The run the round follows passed sig, and the round touches skills/a alone,
# so sig would be carried. A full run by hand at the round's head skips it.
SIGFR_MODE="$WORKDIR/sigfr.mode"
mkrepo lcisigfr "$(jq -c --arg f "$SIGFR_MODE" --arg r "$WORKDIR/sigfr.rec" '
    .commands.fl = {run: ["bin/flaky.sh", $f, $r]} | .default = []
    | .entries = [{paths: ["skills/**"], commands: ["other"]}, {paths: ["top.txt"], commands: ["sig", "cov", "fl"]}]' <<<"$SIG_MAP")"
printf '#!/bin/sh\necho flaky >> "$2"\n[ "$(cat "$1")" = pass ]\n' > bin/flaky.sh
chmod +x bin/flaky.sh
echo pass > "$SIGFR_MODE"
SIG_SIGNED='[{"id":"sig","outcome":"passed","reason":null},{"id":"cov","outcome":"passed","reason":null}]'
lci_case s-sfr 0 "$SIG_SIGNED"
expect_rc "the run the round follows, sig signed off" 0
SFR_BASE=$(git rev-parse HEAD)
change skills/a/f.txt
# sfr_round <session> <exit> <units json> <mode>: a full run by hand in a new
# round, then its result archived.
sfr_round() {
    echo "$4" > "$SIGFR_MODE"
    export LCI_STUB_CALLS="$WORKDIR/lci-$1.calls"
    : > "$LCI_STUB_CALLS"
    fix_round "$1" s-sfr 1 "$SFR_BASE"
    SHIRABE_VERIFY_FULL=1 lci_again "$1" "$2" "$3"
    expect_rc "$1: the full run by hand" 1
    "$START" --archive --session "$1" --reason "a flake" >"$WORKDIR/archive.out" 2>&1 \
        || fail "$1: the attempt did not archive: $(cat "$WORKDIR/archive.out")"
    echo pass > "$SIGFR_MODE"
}
SFR_SAYS="not carried: sig (attempt 1 at this commit skipped it for want of a sign-off)"
sfr_round s-sfr-on 13 "$SIG_OFF" fail
lci_again s-sfr-on 0 "$SIG_SIGNED"
grep -qF "$SFR_SAYS" "$WORKDIR/start.out" && pass "skipped, then signed off: --start says why sig runs" \
    || fail "skipped, then signed off: --start's stderr: $(head -c 800 "$WORKDIR/start.out")"
expect_rc "skipped, then signed off" 0
expect_record "skipped, then signed off" s-sfr-on sig '.outcome == "passed" and .local_ci.exit == 0'
expect_record "skipped, then signed off: a unit that passed there" s-sfr-on cov '.outcome == "carried"'

sfr_round s-sfr-off 13 "$SIG_OFF" fail
rm -f "$(head_dir s-sfr-off)/supervisor.log"
lci_again s-sfr-off 13 "$SIG_OFF"
expect_rc "skipped, and skipped again" 0
sig_skipped "skipped, and skipped again" s-sfr-off "pinned 1.7"

# A failure is not lifted by a skip: the verdict names it and the ways out, the
# next start repeats nothing, and a sign-off gets the run past it.
sfr_round s-sfr-fail 1 "$SIG_FAILS" pass
lci_again s-sfr-fail 13 "$SIG_OFF"
expect_rc "failed, then skipped in a fix round" 1
finding_says "failed, then skipped in a fix round" verification/command-failed "command sig" "attempt 1"
err_has "failed, then skipped in a fix round" "a real fix, committed as a new head, or implementation_status: blocked"
lci_again s-sfr-fail 13 "$SIG_OFF"
[ "$(grep -c . "$LCI_STUB_CALLS")" = 2 ] && pass "failed, then skipped: another start runs nothing more" \
    || fail "failed, then skipped: the runner was called $(grep -c . "$LCI_STUB_CALLS") times, want 2"
rm -f "$(result_of s-sfr-fail)"
lci_again s-sfr-fail 0 "$SIG_SIGNED"
expect_rc "failed, skipped, then signed off" 0
expect_record "failed, skipped, then signed off" s-sfr-fail sig '.outcome == "passed"'

echo "--- the way out: the held check's row declares a hosted job"
mkrepo lcisighosted "$(jq -c --argjson h "$HOSTED" '.commands.sig.hosted = $h' <<<"$SIG_MAP")"
root_sessions s-skw
lci_case s-skw 13 "$SIG_OFF"
expect_rc "hosted: skipped with no earlier attempt" 0
SKW_ROUTE="verification_status: hosted_of_record"
for was in failed timed-out-limit timed-out-inside; do
    write_history s-skw "$was"
    verdict s-skw
    expect_rc "hosted: $was, then skipped" 5
    err_has "hosted: $was, then skipped" "$SKW_ROUTE"
    err_has "hosted: $was, then skipped" "blocked with the reason in detail"
    err_lacks "hosted: $was, then skipped" "verification_status: rerun"
    err_lacks "hosted: $was, then skipped" "a check timed out, none failed"
    if [ "$was" = failed ]; then err_has "hosted: $was, then skipped" "attempt 1: sig failed; reason"
    else err_has "hosted: $was, then skipped" "attempt 1: sig timed out; reason"; fi
done
cp "$(result_of s-skw)" "$WORKDIR/skw.json"
write_history s-skw failed
jq "$COV_FAILED" "$WORKDIR/skw.json" > "$(result_of s-skw)"
verdict s-skw
expect_rc "hosted: a failure in this attempt closes the route" 1
err_lacks "hosted: a failure in this attempt closes the route" "$SKW_ROUTE"
# The check itself failing now is a failure of this attempt, not a held skip.
jq '.commands |= map(if .id == "sig" then .outcome = "failed" | .exit_status = 3 else . end)' "$WORKDIR/skw.json" > "$(result_of s-skw)"
verdict s-skw
expect_rc "hosted: the same check failing again" 1
err_lacks "hosted: the same check failing again" "$SKW_ROUTE"
# A plain timeout of a sign-off-only row takes the route its hosted job opens.
jq '.commands |= map(if .id == "sig" then .outcome = "timed-out-limit" | .timed_out = true | .exit_status = 143 else . end)' "$WORKDIR/skw.json" > "$(result_of s-skw)"
rm -rf "$KOTO_STUB_STORE/s-skw/verification_attempts" "$(head_dir s-skw)/attempts"
verdict s-skw
expect_rc "hosted: a sign-off-only check times out" 5
# An unknown outcome can't ride the open route to a pass.
jq '.commands |= map(if .id == "other" then .outcome = "odd" else . end)' "$(result_of s-skw)" > "$WORKDIR/skw-odd.json"
cp "$WORKDIR/skw-odd.json" "$(result_of s-skw)"
verdict s-skw
expect_rc "hosted: an unknown outcome beside a timeout with the route open" 2

echo "--- a held skip beside a timeout of this attempt"
# mixed_case <label> <exit> <map edit>: sig failed in attempt 1 and is skipped
# now, and cov times out now, under the map that edit makes.
MIXED=0
mixed_case() {
    MIXED=$((MIXED + 1))
    mkrepo "lcimixed$MIXED" "$(jq -c --argjson h "$HOSTED" "$3" <<<"$SIG_MAP")"
    root_sessions "s-mix$MIXED"
    lci_case "s-mix$MIXED" 13 "$SIG_OFF"
    jq '.commands |= map(if .id == "cov" then .outcome = "timed-out-limit" | .timed_out = true | .exit_status = 143 else . end)' \
        "$(result_of "s-mix$MIXED")" > "$WORKDIR/mixed.json" && cp "$WORKDIR/mixed.json" "$(result_of "s-mix$MIXED")"
    write_history "s-mix$MIXED" failed
    verdict "s-mix$MIXED"
    expect_rc "$1" "$2"
}
mixed_case "both rows declare a hosted job" 5 '.commands.sig.hosted = $h | .commands.cov.hosted = $h'
finding_says "both rows declare a hosted job" verification/command-failed "command sig" "attempt 1"
finding_says "both rows declare a hosted job" verification/timed-out "cov"
mixed_case "only the timed-out row declares one" 1 '.commands.cov.hosted = $h'
# The timed-out check makes this result eligible for a re-run, so the message
# offers one, until two attempts are archived.
err_has "only the timed-out row declares one" "sig, which did not pass when last run"
err_has "only the timed-out row declares one" "implementation_status: verification_rerun"
err_lacks "only the timed-out row declares one" "request is refused"
# The verdict's own read of the ledger is one `exists` and one `get`. When only
# the message's read after it fails, the exit stands and the offer above goes.
rm -f "$KOTO_STUB_STORE/keycalls"
export KOTO_STUB_FAIL_KEY=verification_attempts KOTO_STUB_FAIL_AFTER=2
verdict "s-mix$MIXED"
unset KOTO_STUB_FAIL_KEY KOTO_STUB_FAIL_AFTER
expect_rc "a held skip, the ledger unreadable for the message" 1
[ "$(grep -c x "$KOTO_STUB_STORE/keycalls")" -eq 3 ] \
    && pass "a held skip, the ledger unreadable for the message: the third call is the one refused" \
    || fail "the ledger was asked for $(grep -c x "$KOTO_STUB_STORE/keycalls") times, expected 3"
err_has "a held skip, the ledger unreadable for the message" "so the skip is no pass. The ways out are a real fix"
err_lacks "a held skip, the ledger unreadable for the message" "verification_rerun"
err_lacks "a held skip, the ledger unreadable for the message" "request is refused"
write_history "s-mix$MIXED" failed failed
verdict "s-mix$MIXED"
expect_rc "only the timed-out row declares one, the cap spent" 1
err_has "only the timed-out row declares one, the cap spent" "the re-run cap is spent: 2 attempts"
err_has "only the timed-out row declares one, the cap spent" "implementation_status: blocked"
err_lacks "only the timed-out row declares one, the cap spent" "verification_rerun"
# With nothing timed out either, a re-run is refused whatever the count.
jq '.commands |= map(if .id == "cov" then .outcome = "passed" | .timed_out = false | .exit_status = 0 else . end)' \
    "$(result_of "s-mix$MIXED")" > "$WORKDIR/mixed.json" && cp "$WORKDIR/mixed.json" "$(result_of "s-mix$MIXED")"
write_history "s-mix$MIXED" failed
verdict "s-mix$MIXED"
expect_rc "a held skip and nothing timed out" 1
err_has "a held skip and nothing timed out" "nothing failed or timed out in this attempt, so a re-run request is refused"
err_lacks "a held skip and nothing timed out" "verification_rerun"
mixed_case "only the held row declares one" 4 '.commands.sig.hosted = $h'
rm -f "$KOTO_STUB_STORE/sessions.json"
unset LCI_STUB_CALLS LCI_STUB_EXIT LCI_STUB_UNITS

# --- a partial result dropped, and a later skip ---------------------------------------------
#
# Under a hosted plan --start runs only the commands placed here, sig among
# them. When the plan changes (a twin gone, or no hosted checks) that partial
# result is removed, not archived, so the ledger has no line for it. The note
# in its attempt folder is what a later skip of sig is held by.

echo "--- a partial result dropped, and a later skip"
mkrepo lcipartial "$(jq -c --argjson h "$HOSTED" '.commands.sig.hosted = $h' <<<"$SIG_MAP")"
PARTIAL_IDS='[.commands[].id] | sort | join(" ")'
SIG_FAILED='[{"id":"sig","outcome":"failed","reason":"exit 3"}]'
SIG_PASSED='[{"id":"sig","outcome":"passed","reason":null}]'

# partial <session> <exit> <units json>: a new head whose recorded plan leaves
# cov and other to hosted jobs, started and settled: the result holds sig alone.
partial() {
    local ids
    change top.txt
    mkdir -p "$KOTO_STUB_STORE/$1"
    jq -cn --arg h "$(git rev-parse HEAD)" --arg mb "$(git merge-base main HEAD)" \
        '{resolution: "hosted-ci", head: $h, merge_base: $mb,
          placements: [{check: "sig", place: "local_only"}, {check: "cov", place: "hosted"}, {check: "other", place: "hosted"}]}' \
        > "$KOTO_STUB_STORE/$1/verification_plan"
    export LCI_STUB_CALLS="$WORKDIR/lci-$1.calls"
    : > "$LCI_STUB_CALLS"
    lci_again "$1" "$2" "$3"
    ids=$(jq -r "$PARTIAL_IDS" "$(result_of "$1")" 2>/dev/null)
    [ "$ids" = sig ] && pass "$1: the hosted plan ran sig alone" || fail "$1: the hosted plan ran [$ids]"
}
# whole_skips <session> <key>: the plan changes, as <key> records it, and the
# next start runs everything here and skips sig.
whole_skips() {
    local ids
    echo "changed" > "$KOTO_STUB_STORE/$1/$2"
    lci_again "$1" 13 "$SIG_OFF"
    ids=$(jq -r "$PARTIAL_IDS" "$(result_of "$1")" 2>/dev/null)
    [ "$ids" = "cov other sig" ] && [ ! -e "$(head_dir "$1")/attempts/1/result.json" ] \
        && pass "$1: everything ran here, and the partial result was not archived" \
        || fail "$1: the result holds [$ids]; attempts/1 has $(ls "$(head_dir "$1")/attempts/1")"
    expect_record "$1: everything here" "$1" sig '.outcome == "skipped-no-signoff"'
}
partial_held() {
    not_a_pass "$1"
    expect_rc "$1" 2
    err_has "$1" "attempts/1"
    err_has "$1" "sig"
}

partial s-part-fail 1 "$SIG_FAILED"
expect_rc "a partial result with a failure" 1
whole_skips s-part-fail verification_twin_gone
partial_held "failed in a partial result, a twin gone, then skipped"

# No hosted checks: --plan resolves local and records it, which is what --start
# reads.
partial s-part-zero 1 "$SIG_FAILED"
jq '.resolution = "local" | del(.placements)' "$KOTO_STUB_STORE/s-part-zero/verification_plan" > "$WORKDIR/part-plan.json" \
    && cp "$WORKDIR/part-plan.json" "$KOTO_STUB_STORE/s-part-zero/verification_plan"
whole_skips s-part-zero zero_checks
partial_held "failed in a partial result, no hosted checks, then skipped"

# The runner is stopped at the suite's bound while it runs sig, so it leaves no
# record of its own.
LCI_STUB_HOLD="$WORKDIR/part-cut.hold" LCI_STUB_SAYS="local-ci: running sig" SHIRABE_VERIFICATION_BUDGET_SECS=4 \
    partial s-part-cut 0 ''
expect_record "a partial result with a check cut off" s-part-cut sig '.outcome == "timed-out-limit"'
expect_rc "a partial result with a check cut off" 5
whole_skips s-part-cut verification_twin_gone
partial_held "cut off in a partial result, a twin gone, then skipped"

# The runner answered nothing, so sig ran in the working tree: the note has no
# record of how that ended, whatever it was.
partial s-part-tree 2 ''
expect_record "a partial result from the working tree" s-part-tree sig '.outcome == "passed" and (.local_ci.fallback | type) == "string"'
whole_skips s-part-tree verification_twin_gone
partial_held "run in the working tree for a partial result, then skipped"

partial s-part-off 13 "$SIG_ONLY_OFF"
expect_rc "a partial result with a skip" 0
whole_skips s-part-off verification_twin_gone
expect_rc "skipped in a partial result and skipped again" 0
partial s-part-ok 0 "$SIG_PASSED"
whole_skips s-part-ok verification_twin_gone
expect_rc "passed in a partial result, then skipped" 0

echo "--- a failure archived before a partial result skips the check"
partial s-part-arch 13 "$SIG_ONLY_OFF"
write_history s-part-arch failed
verdict s-part-arch
expect_rc "failed and archived, then skipped in a partial result" 5
finding_says "failed and archived, then skipped in a partial result" verification/command-failed "command sig" "attempt 1"

echo "--- the partial result dropped at the launch cap"
partial s-part-cap 1 "$SIG_FAILED"
printf 'launch\nlaunch\nlaunch\n' > "$(head_dir s-part-cap)/launches"
"$START" --launch --session s-part-cap 2>/dev/null
[ ! -e "$(result_of s-part-cap)" ] && pass "launch cap: the partial result is gone" \
    || fail "launch cap: the partial result is still there"
verdict s-part-cap
not_a_pass "launch cap: the failure's result gone, nothing started"
expect_rc "launch cap: the failure's result gone, nothing started" 7
rm -f "$(head_dir s-part-cap)/launches"
whole_skips s-part-cap verification_twin_gone
partial_held "launch cap: failed, its result dropped, then skipped"

echo "--- a hosted-of-record route taken on a partial result"
# The record is for the partial result. When a twin of another row goes and
# everything runs here, the record goes with the result it was taken for, or
# the pass would wait at ci_monitor on a record that can never settle.
partial s-part-route 13 "$SIG_ONLY_OFF"
write_history s-part-route failed
root_sessions s-part-route
"$SCRIPT_DIR/verification-route.sh" --record --session s-part-route --reason "this host cannot run sig" >"$WORKDIR/route.out" 2>&1
RC=$?
PART_KEY="$KOTO_STUB_STORE/s-part-route/hosted_of_record"
[ "$RC" -eq 0 ] && [ -e "$PART_KEY" ] && pass "partial route: the route is recorded" \
    || fail "partial route: --record exited $RC: $(cat "$WORKDIR/route.out")"
echo gone > "$KOTO_STUB_STORE/s-part-route/verification_twin_gone"
lci_again s-part-route 0 '[{"id":"sig","outcome":"passed","reason":null},{"id":"cov","outcome":"passed","reason":null}]'
expect_rc "partial route: everything passes here after a twin is gone" 0
[ ! -e "$PART_KEY" ] && pass "partial route: the record went with the result it was taken for" \
    || fail "partial route: the old record is still there"
rm -f "$KOTO_STUB_STORE/sessions.json"
unset LCI_STUB_CALLS LCI_STUB_EXIT LCI_STUB_UNITS

# --- a real koto ---------------------------------------------------------------------------

echo "--- engine: the launcher as a default_action, the verdict as a poll: gate"
if [ -z "$REAL_KOTO" ]; then
    echo "SKIP: koto not on PATH -- the engine case did not run"
else
    export PATH="${PATH#"$WORKDIR/bin:"}"
    mkrepo engine "$(map "{\"ok\": $(rec "$WORKDIR/engine.rec" ok)}" '[]' '["ok"]')"
    change top.txt
    TPL="$WORKDIR/rv-fixture.md"
    cat > "$TPL" <<EOF
---
name: rv-fixture
version: "1.0"
description: the verification state's launcher and verdict, alone
initial_state: verification
states:
  verification:
    default_action:
      command: '"$START" --start --session "{{SESSION_NAME}}"'
    gates:
      verdict:
        type: command
        command: '"$VERDICT" --verdict --session "{{SESSION_NAME}}"'
        poll:
          interval_secs: 1
          timeout_secs: 120
          hold_secs: 20
    transitions:
      - target: passed
        when:
          gates.verdict.exit_code: 0
      - target: implementation
        when:
          gates.verdict.exit_code: 1
  passed:
    terminal: true
  implementation:
    terminal: true
---

## verification

Verify.

## passed

Passed.

## implementation

Fix.
EOF
    S=rv-engine
    if ! koto init "$S" --template "$TPL" >"$WORKDIR/init.out" 2>&1; then
        fail "engine: koto init failed: $(cat "$WORKDIR/init.out")"
    else
        STATE=""
        n=0
        while [ "$n" -lt 6 ]; do
            koto next "$S" --no-cleanup >"$WORKDIR/next.out" 2>&1
            STATE=$(koto status "$S" 2>/dev/null | jq -r '.current_state // empty')
            [ "$STATE" = verification ] || break
            n=$((n + 1))
        done
        [ "$STATE" = passed ] && pass "engine: koto routed the verdict to [passed]" \
            || fail "engine: the session is at [$STATE]: $(head -c 600 "$WORKDIR/next.out")"
        koto context get "$S" verification_results.json 2>/dev/null | jq -e '.status == "done"' >/dev/null \
            && pass "engine: the verdict recorded verification_results.json in the session" \
            || fail "engine: no verification_results.json in the session"
    fi
    export PATH="$STUB_PATH"
fi

# --- nothing left behind --------------------------------------------------------------------

if mostly_late "$STARTS_LATE" "$STARTS_ALL"; then
    fail "$STARTS_LATE of $STARTS_ALL starts were past their bound: a delay built into --start, or a machine slow throughout"
else
    pass "$STARTS_LATE of $STARTS_ALL starts were past their bound, not most of them"
fi

watch_stop
sleep 1
LEFT=""
command -v pgrep >/dev/null 2>&1 && LEFT=$(pgrep -f "$MARK" 2>/dev/null | grep -v "^$$\$" | tr '\n' ' ')
[ -z "$LEFT" ] && pass "no process this suite started is still running" || fail "left running: $LEFT"

rf_test_verify "check-verification"

echo
echo "run-verification_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
