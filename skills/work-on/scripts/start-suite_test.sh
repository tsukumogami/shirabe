#!/usr/bin/env bash
# start-suite_test.sh -- start-suite.sh: when a suite starts, how it ends, what
# the result says, and which results count at HEAD
# Part of the work-on skill
#
# The load and the cores come from suite-load-testlib.sh, never from the
# machine, and the state directory is this test's own. The load is read both
# ways, as on Linux and as on macOS, whatever system the test runs on.
#
#   the start    below, at and above the limit; an unreadable load, limit or
#                number of cores; two commands in a row, each checked right
#                before its own start; a second start in the same session
#   the end      the command's own exit code; the time limit, with a process
#                the command moved to a group of its own and with processes
#                that ignore TERM; each signal to the script, also while it
#                launches the command and after the command failed; a script
#                that was killed, also before it recorded its command. The
#                lock is free after each. What a command left behind, also when
#                a list of processes missed it, and what isn't the command's
#   the command  what it is given: its input, its group and its descriptors
#   the result   what it holds, and that the repository's index and objects
#                are left as they were
#   check        what counts as passed at HEAD, and every way not to: a failure
#                that a stop, a cut-off or a deleted script must not hide, a
#                write that was cut off, and a suite that fails on the base
#                commit too. koto is a stand-in that knows only impl_base
#
# Usage: start-suite_test.sh
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
SUITE="$HERE/start-suite.sh"
# shellcheck source=suite-load-testlib.sh
. "$HERE/suite-load-testlib.sh" || exit 1

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS: $1"; }
no() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; [ $# -lt 2 ] || printf '  %s\n' "$2"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) ok "$1" ;; *) no "$1" "no [$2] in: $3" ;; esac; }
hasnt() { case "$3" in *"$2"*) no "$1" "[$2] is in: $3" ;; *) ok "$1" ;; esac; }

W=$(mktemp -d) || { echo "FAIL: could not create a temporary directory"; exit 1; }
W=$(cd "$W" && pwd -P)
ktg_on_exit 'cd "$HERE" && rm -rf "$W"'
export HOME="$W/home" XDG_STATE_HOME="$W/state" GIT_CONFIG_NOSYSTEM=1
export CLAUDE_CODE_SESSION_ID=session-a
unset SHIRABE_SUITE_LOAD_LIMIT
mkdir -p "$HOME"
suite_load_stand_in "$W/bin"
export PATH="$W/bin:$PATH"

R="$W/repo"
mkdir -p "$R" && cd "$R" || exit 1
git init -q -b main .
git config user.email t@example.com
git config user.name t
echo one > file
printf 'ignored\n' > .gitignore
printf '#!/bin/sh\nexit 0\n' > good_test.sh
printf '#!/bin/sh\necho broken\nexit 3\n' > bad_test.sh
git add . && git commit -q -m one

# run <name> <args>...: one start for the koto run <name>, into OUT and RC.
run() {
    local name=$1
    shift
    OUT=$("$SUITE" run --run "$name" "$@" 2>&1)
    RC=$?
    LAST=${OUT##*$'\n'}
}
# result <name>: the newest result file of a run.
result() { ls -d "$XDG_STATE_HOME/shirabe/suites/results/$1"/* | tail -n 1; }
field() { jq -r "$2" "$(result "$1")/result.json"; }
check() { OUT=$("$SUITE" check "$@" 2>&1); RC=$?; }
# wait_for <file>: until the file is there, ten seconds at most.
wait_for() {
    local n=0
    while [ ! -s "$1" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    [ -s "$1" ]
}
# gone_soon <pid>: 0 once the process is over, within three seconds. No pid is
# no process seen, so it isn't over either.
gone_soon() {
    local n=0
    case "${1:-}" in ""|*[!0-9]*) return 1 ;; esac
    while kill -0 "$1" 2>/dev/null; do
        [ "$n" -lt 30 ] || return 1
        sleep 0.1
        n=$((n + 1))
    done
}

# --- the start -----------------------------------------------------------------
for system in Darwin Linux; do
    suite_load_system "$system"
    suite_load_set 3.99
    run "below-$system" -- sh -c 'echo ran > ignored'
    eq "$system, below the limit: the command runs" "0|ran" "$RC|$(cat ignored 2>/dev/null)"
    has "$system, below the limit: the last line" "suite=ended exit=0 load=3.99 limit=4 " "$LAST"
    rm -f ignored
    for load in 4.00 17.5 none; do
        suite_load_set "$load"
        run "above-$system" -- sh -c 'echo ran > ignored'
        eq "$system, load $load with a limit of 4: nothing starts, with a code of its own" "75|no" \
            "$RC|$([ -e ignored ] && echo yes || echo no)"
        has "$system, load $load: the last line says not started" "suite=not-started reason=load" "$LAST"
        eq "$system, load $load: the result says not started" not-started "$(field "above-$system" .outcome)"
    done
    has "$system, a load that can't be read: says it counts as too high" "counts as too high" "$OUT"
done
suite_load_system Darwin
# Another script can ask without starting anything.
# shellcheck disable=SC2016 # the inner shell's
room='. "$1/suite-start-lib.sh" || exit 9; suite_start_room; echo "$?|$SS_WHY"'
for want in "3.99 0|" "4.00 1|load" "none 1|load-unreadable"; do
    suite_load_set "${want%% *}"
    eq "the check alone, load ${want%% *} with a limit of 4" "${want#* }" "$(bash -c "$room" bash "$HERE")"
done

suite_load_set 17.5
run above -- true
has "above the limit: prints the load" "load is 17.5" "$OUT"
has "above the limit: prints the limit" "limit is 4" "$OUT"
has "above the limit: names the setting" "SHIRABE_SUITE_LOAD_LIMIT is not set" "$OUT"
SHIRABE_SUITE_LOAD_LIMIT=18 run setting -- true
eq "the setting raises the limit" "0|18" "$RC|$(field setting .limit)"
SHIRABE_SUITE_LOAD_LIMIT=17 run setting -- true
eq "the setting is the limit, not the cores" 75 "$RC"
has "a refusal names the setting's present value" "set to [17]" "$OUT"
suite_load_set 1.00
for bad in high -1 1e3 "4 4"; do
    SHIRABE_SUITE_LOAD_LIMIT=$bad run setting -- true
    eq "a setting of [$bad] starts nothing" 75 "$RC"
    has "a setting of [$bad]: the last line" "reason=limit-unreadable" "$LAST"
done
suite_load_cores none
run cores -- true
eq "cores that can't be counted start nothing" 75 "$RC"
suite_load_cores 4

# The first command raises the load past the limit.
run row -- sh -c "echo 9.00 > '$W/bin/load.value'"
eq "two in a row: the first starts" 0 "$RC"
run row -- sh -c 'echo ran > ignored'
eq "two in a row: the second is checked right before its own start" "75|no" "$RC|$([ -e ignored ] && echo yes || echo no)"
suite_load_set 1.00

"$SUITE" run --run held -- sh -c 'echo up > "$0/up"; [ -e "$0/pass" ] || sleep 300' "$W" > "$W/held.out" 2>&1 &
holder=$!
wait_for "$W/up" || no "the holder's command started"
run second -- sh -c 'echo ran > ignored'
eq "a second start in the session starts nothing" "75|no" "$RC|$([ -e ignored ] && echo yes || echo no)"
has "a second start: the last line" "suite=not-started reason=another-suite" "$LAST"
has "a second start says what is running" 'another suite of this session is running: sh -c echo up' "$OUT"
check held
eq "check, a suite that is still running: holds" 1 "$RC"
has "check, a suite that is still running: says so" "is still running" "$OUT"
mkdir "$W/silent"
printf '#!/bin/sh\nexit 1\n' > "$W/silent/ps"
chmod +x "$W/silent/ps"
PATH="$W/silent:$PATH" run second -- sh -c 'echo ran > ignored'
eq "a second start when ps doesn't answer: starts nothing" "75|no" "$RC|$([ -e ignored ] && echo yes || echo no)"
has "a second start when ps doesn't answer: the last line" "suite=not-started reason=another-suite" "$LAST"
PATH="$W/silent:$PATH" check held
eq "check, a suite that is still running when ps doesn't answer: holds" 1 "$RC"
has "check, a suite that is still running when ps doesn't answer: says so" "is still running" "$OUT"
signalled=$(result held)
: > "$W/pass"
CLAUDE_CODE_SESSION_ID=session-b run held -- sh -c 'echo up > "$0/up"; [ -e "$0/pass" ] || sleep 300' "$W"
eq "the same command passes in another session" 0 "$RC"
check held
eq "check, a suite that still runs while a later start of it passed: holds" 1 "$RC"
CLAUDE_CODE_SESSION_ID=session-b run other -- true
eq "another session isn't held by this one's lock" 0 "$RC"
locks="$XDG_STATE_HOME/shirabe/suites/lock"
: > "$locks/session-b/slot.1"
CLAUDE_CODE_SESSION_ID=session-b run other -- sh -c 'echo ran > ignored'
eq "a lock that can't be made: starts nothing" "75|no" "$RC|$([ -e ignored ] && echo yes || echo no)"
has "a lock that can't be made: the last line" "suite=not-started reason=no-lock" "$LAST"
CLAUDE_CODE_SESSION_ID='' run nosession -- true
eq "without a session id: the lock is the checkout's" "0|1" "$RC|$(ls "$locks" | grep -c '^path-')"

# --- the end --------------------------------------------------------------------
kill -TERM "$holder"
wait "$holder"
eq "a signal ends the script with the signal's code" 143 "$?"
has "a signal: the last line says stopped" "suite=stopped reason=signal" "$(tail -n 1 "$W/held.out")"
eq "a signal: the result says stopped" stopped "$(jq -r .outcome "$signalled/result.json")"
run after -- true
eq "a signal: the lock is free afterwards" 0 "$RC"

# In the background a shell without job control ignores INT, so it is on here.
for signal in HUP:129 INT:130; do
    rm -f "$W/up"
    set -m
    "$SUITE" run --run "sent-${signal%:*}" -- sh -c 'echo $$ > "$0/up"; sleep 300' "$W" > "$W/sent.out" 2>&1 &
    holder=$!
    set +m
    wait_for "$W/up" || no "${signal%:*}: the command started"
    kill "-${signal%:*}" "$holder"
    wait "$holder"
    eq "${signal%:*} ends the script with the signal's code" "${signal#*:}" "$?"
    has "${signal%:*}: the last line says stopped" "suite=stopped reason=signal" "$(tail -n 1 "$W/sent.out")"
    if gone_soon "$(cat "$W/up")"; then ok "${signal%:*}: the command is over"; else no "${signal%:*}: the command is over"; fi
    run after -- true
    eq "${signal%:*}: the lock is free afterwards" 0 "$RC"
done

# A host that ends a session signals the script and its command alike.
rm -f "$W/up"
"$SUITE" run --run both -- sh -c 'echo $$ > "$0/up"; exec sleep 300' "$W" > "$W/both.out" 2>&1 &
holder=$!
wait_for "$W/up" || no "the command to be ended with the script started"
kill -TERM "$holder" "$(cat "$W/up")"
wait "$holder"
eq "a signal to the script and the command: stopped, not failed" "143|stopped" "$?|$(field both .outcome)"

# The signal comes between the launch and the line that records the process.
cat > "$W/launch.sh" <<'EOF'
. "$1/suite-start-lib.sh" || exit 1
trap 'suite_start_held TERM || { echo "$SS_PID"; suite_start_stop; exit 143; }' TERM
set -T
trap 'case "$BASH_COMMAND" in "SS_PID=\$!") kill -TERM $$ ;; esac' DEBUG
suite_start_run 60 "$2" sleep 300
echo "ran to its end"
EOF
OUT=$(bash "$W/launch.sh" "$HERE" "$W/launch.log" 2>&1)
eq "a signal during the launch: ends the script" 143 "$?"
if gone_soon "$OUT"; then ok "a signal during the launch: the command is over"; else no "a signal during the launch: the command is over" "$OUT"; fi

# The command has failed, and a process it left ignores TERM, so stopping that
# one takes the script two seconds. The signal comes in that time.
rm -f "$W/up"
cat > "$W/stubborn.sh" <<'EOF'
(trap '' TERM; echo up > "$1/stubborn"; exec sleep 300) &
while [ ! -s "$1/stubborn" ]; do sleep 0.1; done
echo $$ > "$1/up"
exit 7
EOF
"$SUITE" run --run late -- bash "$W/stubborn.sh" "$W" > "$W/late.out" 2>&1 &
holder=$!
wait_for "$W/up" && gone_soon "$(cat "$W/up")" || no "the command failed before the signal"
kill -TERM "$holder"
wait "$holder"
eq "a signal after the command failed: keeps the command's exit code" "7|ended|7" "$?|$(field late .outcome)|$(field late .exit)"
check late
eq "check, a signal after the command failed: holds" 1 "$RC"

run bad -- sh bad_test.sh
eq "a command that fails keeps its exit code" "3|ended|3" "$RC|$(field bad .outcome)|$(field bad .exit)"
has "a command that fails: its output's last lines are printed" broken "$OUT"

# The command starts one process in its own group and one in a group of its own.
cat > "$W/tree.sh" <<'EOF'
#!/usr/bin/env bash
sleep 60 &
echo $! > "$1/same"
set -m
sleep 60 &
echo $! > "$1/moved"
echo $$ > "$1/leader"
wait
EOF
run limit --timeout 5 -- bash "$W/tree.sh" "$W"
eq "at the time limit: a code of its own" 124 "$RC"
has "at the time limit: the last line says stopped" "suite=stopped reason=timeout" "$LAST"
eq "at the time limit: the result says stopped and has no exit code" "stopped|null" "$(field limit .outcome)|$(field limit .exit)"
for p in leader same moved; do
    if gone_soon "$(cat "$W/$p")"; then ok "at the time limit: the $p process is over"; else no "at the time limit: the $p process is over"; fi
done
run after -- true
eq "at the time limit: the lock is free afterwards" 0 "$RC"

cat > "$W/deaf.sh" <<'EOF'
trap '' TERM
sleep 300 &
echo $! > "$1/deaf-child"
echo $$ > "$1/deaf-leader"
while :; do sleep 1; done
EOF
run deaf --timeout 5 -- bash "$W/deaf.sh" "$W"
for p in leader child; do
    if gone_soon "$(cat "$W/deaf-$p")"; then ok "at the time limit: a $p that ignores TERM is over"; else no "at the time limit: a $p that ignores TERM is over"; fi
done

# A command that ends and leaves a process behind.
run left -- bash -c 'sleep 60 & echo $! > "$0/left"' "$W"
if gone_soon "$(cat "$W/left")"; then ok "a process left behind is over once the command ended"; else no "a process left behind is over once the command ended"; fi

# On Linux ps reads the process ids first and the states afterwards. The first
# list this ps gives once `arm` is there is such a one: its ids are from before
# the command started its last process, its states from after the command ended.
mkdir -p "$W/late-ps"
cat > "$W/late-ps/ps" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -A ] && [ -e "$W/arm" ]; then
    rm "$W/arm"
    : > "$W/asked"
    for ((n = 0; n < 100; n++)); do
        if [ -s "$W/left" ]; then
            case "\$($(type -P ps) -o stat= -p "\$(cat "$W/leader")" || echo Z)" in Z*) break ;; esac
        fi
        sleep 0.1
    done
    $(type -P ps) "\$@" | awk -v left="\$(cat "$W/left")" '\$1 != left'
    echo yes > "$W/late-list"
    exit
fi
exec $(type -P ps) "\$@"
EOF
chmod +x "$W/late-ps/ps"
rm -f "$W/left" "$W/leader"
: > "$W/arm"
# shellcheck disable=SC2016 # the command's shell expands it
PATH="$W/late-ps:$PATH" run late-list -- bash -c '
    echo $$ > "$0/leader"
    while [ ! -e "$0/asked" ]; do sleep 0.1; done
    sleep 60 & echo $! > "$0/left"' "$W"
eq "a list that shows neither the command nor what it left: read, and the exit code is kept" "yes|0" "$(cat "$W/late-list")|$RC"
name="a process that a very short command leaves behind is over once the command ended, also when an earlier list showed neither of them running"
if gone_soon "$(cat "$W/left")"; then ok "$name"; else no "$name"; fi

# With this date, a run's time limit is reached as soon as `due` is there, and
# not before, however slow the machine is. The cases below that stop a command
# at its time limit write `due` once the command is ready to be stopped.
mkdir -p "$W/due-date"
cat > "$W/due-date/date" <<EOF
#!/usr/bin/env bash
if [ "\$1" = +%s ] && [ -e "$W/due" ]; then echo \$((\$($(type -P date) +%s) + 1000)); exit; fi
exec $(type -P date) "\$@"
EOF
chmod +x "$W/due-date/date"

# The command starts its last process when it is told to stop.
cat > "$W/last.sh" <<'EOF'
trap ': > "$1/arm"; while [ ! -e "$1/asked" ]; do sleep 0.1; done; sleep 60 & echo $! > "$1/left"; exit' TERM
echo $$ > "$1/leader"
: > "$1/due"
while :; do sleep 1; done
EOF
rm -f "$W/left" "$W/leader" "$W/asked" "$W/late-list" "$W/due"
PATH="$W/late-ps:$W/due-date:$PATH" run late-limit --timeout 60 -- bash "$W/last.sh" "$W"
eq "at the time limit, a list that shows neither the command nor what it left: read, and the command was stopped" "yes|124" "$(cat "$W/late-list")|$RC"
name="at the time limit: a process the command leaves behind is over, also when a list showed neither of them running"
if gone_soon "$(cat "$W/left")"; then ok "$name"; else no "$name"; fi

# The same in the last list: the command has ended, and a process it left behind
# starts one more and ends while ps reads. No list shows the new one.
mkdir -p "$W/torn-ps"
cat > "$W/torn-ps/ps" <<EOF
#!/usr/bin/env bash
[ "\$1" = -A ] || exec $(type -P ps) "\$@"
over() { case "\$($(type -P ps) -o stat= -p "\$(cat "\$1")" || echo Z)" in Z*) return 0 ;; esac; return 1; }
if [ -s "$W/leader" ] && over "$W/leader"; then
    : > "$W/asked"
    for ((n = 0; n < 100; n++)); do [ ! -s "$W/left" ] || ! over "$W/child" || break; sleep 0.1; done
fi
$(type -P ps) "\$@" | awk -v left="\$(cat "$W/left" 2>/dev/null)" '\$1 != left'
EOF
chmod +x "$W/torn-ps/ps"
cat > "$W/child.sh" <<'EOF'
trap : TERM
echo $$ > "$1/child"
while [ ! -e "$1/asked" ]; do sleep 0.1; done
sleep 60 &
echo $! > "$1/left"
EOF
for how in ended timeout; do
    rm -f "$W/left" "$W/leader" "$W/child" "$W/asked" "$W/due"
    want=0 name="a process that the last list misses is over once the command ended"
    [ "$how" = ended ] || want=124 name="at the time limit: a process that the last list misses is over"
    # shellcheck disable=SC2016 # the command's shell expands it
    PATH="$W/torn-ps:$W/due-date:$PATH" run "torn-$how" --timeout 60 -- bash -c '
        echo $$ > "$0/leader"
        bash "$0/child.sh" "$0" &
        while [ ! -s "$0/child" ]; do sleep 0.1; done
        [ "$1" = ended ] || { : > "$0/due"; wait; }' "$W" "$how"
    eq "$name: the list was read, and the exit code is kept" "yes|$want" "$([ -s "$W/left" ] && echo yes)|$RC"
    if gone_soon "$(cat "$W/left")"; then ok "$name"; else no "$name"; kill -KILL "$(cat "$W/left")"; fi
done

# Once a group is empty, its number may go to somebody else's process. This ps
# is what the script sees after the command ended. With `unseen`, it ends the
# helper, so the command's group holds one process only, which no earlier list
# had. With `again`, the process that leads a group of its own has another start
# time than before.
mkdir -p "$W/other-ps"
cat > "$W/other-ps/ps" <<EOF
#!/usr/bin/env bash
[ "\$1" = -A ] || exec $(type -P ps) "\$@"
for ((n = 0; n < 100; n++)); do [ ! -s "$W/left" ] || break; sleep 0.1; done
over=false
case "\$($(type -P ps) -o stat= -p "\$(cat "$W/leader")" || echo Z)" in Z*) over=true ;; esac
if [ "\$over" = true ] && [ "\$(cat "$W/how")" = unseen ]; then
    helper=\$(cat "$locks/session-a/helper")
    kill -KILL "\$helper" 2>/dev/null
    for ((n = 0; n < 100; n++)); do kill -0 "\$helper" 2>/dev/null || break; sleep 0.1; done
fi
$(type -P ps) "\$@" | awk -v how="\$(cat "$W/how")" -v over="\$over" -v left="\$(cat "$W/left")" '
    how == "unseen" && over == "false" && \$1 == left { next }
    how == "again" && over == "true" && \$1 == left { \$NF = 1999 }
    { print }'
echo "\$over" >> "$W/lists"
EOF
chmod +x "$W/other-ps/ps"
for how in unseen again; do
    rm -f "$W/left" "$W/leader" "$W/lists"
    echo "$how" > "$W/how"
    # shellcheck disable=SC2016 # the command's shell expands it
    PATH="$W/other-ps:$PATH" run "other-$how" -- bash -c '
        echo $$ > "$0/leader"
        [ "$1" = unseen ] || set -m
        sleep 60 & echo $! > "$0/left"
        while [ ! -s "$0/lists" ]; do sleep 0.1; done' "$W" "$how"
    case "$how" in
        unseen) name="a process that nothing shows to be the command's is left alone" ;;
        again) name="a group whose number has gone to another process is left alone" ;;
    esac
    eq "$name: a list was read before the command ended, and one after" "$(printf 'false\ntrue')" "$(sort -u "$W/lists")"
    if kill -0 "$(cat "$W/left")" 2>/dev/null; then ok "$name"; else no "$name"; fi
    kill -KILL "$(cat "$W/left")" 2>/dev/null
done

# The helper that holds the command's group number, seen from outside: a process
# in the command's group beside a command that starts none.
# helper <command pid>: prints its id once it is there.
helper() {
    local n p=""
    for ((n = 0; n < 50; n++)); do
        p=$(ps -A -o pid= -o pgid= | awk -v g="$1" '$2 == g && $1 != g { print $1 }')
        [ -z "$p" ] || break
        sleep 0.1
    done
    printf '%s\n' "$p"
}
# open_files <pid>: the files it has open, by name.
open_files() {
    if [ -d "/proc/$1/fd" ]; then ls -l "/proc/$1/fd"; else lsof -a -p "$1" -d 0-250 -Fn; fi 2>/dev/null
}
mkfifo "$W/hold"
for how in ended TERM KILL timeout; do
    rm -f "$W/up" "$W/due"
    # shellcheck disable=SC2016 # the command's shell expands it
    TMOUT=1 PATH="$W/due-date:$PATH" "$SUITE" run --run "helper-$how" --timeout 60 -- bash -c 'unset TMOUT; echo $$ > "$0/up"; read -r < "$0/hold"' "$W" > "$W/helper.out" 2>&1 &
    holder=$!
    if ! wait_for "$W/up"; then
        # Writing to the pipe would wait for the command without an end.
        no "the command with a helper started ($how)"
        kill -TERM "$holder"
        wait "$holder" 2>/dev/null
        continue
    fi
    held=$(helper "$(cat "$W/up")")
    case "$how" in
        ended)
            files=$(open_files "${held:-none}")
            has "the helper waits on the lock's pipe" /gate "$files"
            hasnt "the helper doesn't keep the command's output open" /log "$files"
            sleep 2
            if kill -0 "$held" 2>/dev/null; then ok "the helper stays, whatever TMOUT says"; else no "the helper stays, whatever TMOUT says"; fi
            echo > "$W/hold" ;;
        TERM|KILL) kill "-$how" "$holder" ;;
        timeout) : > "$W/due" ;;
    esac
    wait "$holder" 2>/dev/null
    if gone_soon "$held"; then ok "the helper is over after the script ($how)"; else no "the helper is over after the script ($how)" "helper: [$held]"; fi
    # Nothing else stops the command then.
    [ "$how" != KILL ] || kill -KILL "$(cat "$W/up")"
done

rm -f "$W/left"
run children -- perl -e 'print wait()'
eq "a command that waits for its children has none it didn't start" "0|-1" "$RC|$(cat "$(result children)/log")"

# shellcheck disable=SC2016 # the command's shell expands it
run outer -- env CLAUDE_CODE_SESSION_ID=session-inner "$SUITE" run --run inner -- bash -c 'sleep 60 & echo $! > "$0/left"' "$W"
eq "a suite that starts a suite: both end" "0|ended|ended" "$RC|$(field outer .outcome)|$(field inner .outcome)"
if gone_soon "$(cat "$W/left")"; then ok "a suite that starts a suite: what the inner one left is over"; else no "a suite that starts a suite: what the inner one left is over"; fi

rm -f "$W/up"
"$SUITE" run --run killed -- sh -c 'echo $$ > "$0/up"; sleep 60' "$W" > /dev/null 2>&1 &
holder=$!
wait_for "$W/up" || no "the killed script's command started"
eq "a command that runs is already recorded" "$(cat "$W/up")" "$(sed -n 1p "$locks/session-a/command" 2>/dev/null)"
kill -KILL "$holder"
wait "$holder" 2>/dev/null
eq "a killed script leaves a result that says started" started "$(field killed .outcome)"
check killed
eq "check, a killed script: not passed" 4 "$RC"
run after -- true
eq "a killed script: the lock is free for the next start" 0 "$RC"
if gone_soon "$(cat "$W/up")"; then ok "a killed script: the next start stops the command it left"; else no "a killed script: the next start stops the command it left"; fi

# This ps holds the read of the command's start time until the test lets it
# go. The script reads it between the launch and the record. The lock's `what`
# is there by then, and not yet at the reads before the launch.
mkdir -p "$W/slow-ps"
cat > "$W/slow-ps/ps" <<EOF
#!/bin/sh
if [ "\$2" = lstart= ] && [ -e "$locks/session-a/slot.1/what" ]; then
    echo "\$4" > "$W/asked.new" && mv "$W/asked.new" "$W/asked"
    n=0
    while [ ! -e "$W/answer" ] && [ "\$n" -lt 300 ]; do sleep 0.1; n=\$((n + 1)); done
fi
exec $(type -P ps) "\$@"
EOF
chmod +x "$W/slow-ps/ps"
# held_start <name>: starts a command whose record waits for that ps. Sets
# holder to the script's id and held to the command's.
held_start() {
    rm -f "$W/up" "$W/asked" "$W/answer"
    PATH="$W/slow-ps:$PATH" "$SUITE" run --run "$1" -- sh -c 'echo $$ > "$0/up"; sleep 60' "$W" > "$W/$1.out" 2>&1 &
    holder=$!
    wait_for "$W/asked" || no "$1: the script asked when the command started"
    held=$(cat "$W/asked")
}

held_start gap
kill -KILL "$holder"
wait "$holder" 2>/dev/null
if gone_soon "$held" && ! kill -0 -- "-$held" 2>/dev/null; then ok "a script killed before the record: the process it launched ends by itself"; else no "a script killed before the record: the process it launched ends by itself"; fi
: > "$W/answer"
eq "a script killed before the record: it leaves its pipe" yes "$([ -p "$locks/session-a/gate" ] && echo yes || echo no)"
run after -- true
eq "a script killed before the record: the next start runs" 0 "$RC"
if gone_soon "$held"; then
    ok "a script killed before the record: nothing is left after the next start"
else
    no "a script killed before the record: nothing is left after the next start" "the command keeps running, and the next start doesn't stop it"
    kill -KILL -- "-$held"
fi
eq "a script killed before the record: its command never ran" no "$([ -e "$W/up" ] && echo yes || echo no)"

# A script killed while it writes the record can leave an id with no start time.
# The id may be somebody else's by the next start.
sleep 60 &
other=$!
echo "$other" > "$locks/session-a/command"
run half -- true
eq "a record without a start time: the next start runs" 0 "$RC"
if kill -0 "$other" 2>/dev/null; then ok "a record without a start time: the process with that id is left alone"; else no "a record without a start time: the process with that id is left alone"; fi
kill -KILL "$other" 2>/dev/null
wait "$other" 2>/dev/null

held_start early
kill -TERM "$holder"
: > "$W/answer"
wait "$holder"
eq "a signal before the record: stopped, not passed or failed" "143|stopped" "$?|$(field early .outcome)"
if gone_soon "$held"; then ok "a signal before the record: the command is over"; else no "a signal before the record: the command is over"; fi
eq "a signal before the record: the command never ran" no "$([ -e "$W/up" ] && echo yes || echo no)"

# A start that is refused removes the lock's files. This start sends itself a
# signal while it names the first of them.
mkdir -p "$W/refused"
cat > "$W/refused/start.sh" <<'EOF'
. "$1/suite-start-lib.sh" || exit 1
traps=$2/traps
trap 'echo trap >> "$traps"; suite_start_held TERM || exit 143' TERM
suite_start_room() { SS_WHY=load; at_drop=true; return 1; }
ss_command_file() {
    if [ "${at_drop:-}" = true ]; then kill -TERM "$$"; sleep 0.2; fi
    printf '%s\n' "${LCI_SLOT%/*}/command"
}
suite_start_take "$2/state" key it
echo "went on" >> "$traps"
EOF
bash "$W/refused/start.sh" "$HERE" "$W/refused" > "$W/refused/out" 2>&1
eq "a signal while a refused start removes the lock's files: remembered, then handled" "143|trap trap" "$?|$(xargs < "$W/refused/traps")"
eq "a signal while a refused start removes the lock's files: nothing is left" "" "$(ls "$W/refused/state/lock/key")"

mkdir "$locks/session-a/gate"
run nopipe -- sh -c 'echo ran > ignored'
eq "a pipe that can't be made: starts nothing" "75|no" "$RC|$([ -e ignored ] && echo yes || echo no)"
has "a pipe that can't be made: the last line" "suite=not-started reason=no-lock" "$LAST"
rmdir "$locks/session-a/gate"

# shellcheck disable=SC2016 # the command's shell expands it
run plain -- bash -c '
    IFS= read -r line; echo "stdin:$?:$line"
    { : <&98; } 2>/dev/null && echo "98 is open"
    { : >&99; } 2>/dev/null && echo "99 is open"
    [ "$(ps -o pgid= -p $$ | tr -d " ")" = "$$" ] && echo "leads its group"'
eq "the command has an empty standard input, no end of the pipe and a group of its own" \
    "$(printf 'stdin:1:\nleads its group')" "$(cat "$(result plain)/log")"
# Three programs that can't start, each run by the shell itself, without the
# lock and with it. The shell's own code for the last one differs by version.
mkdir -p "$W/cannot"
echo true > "$W/cannot/not-executable"
echo '#!/no/such/interpreter' > "$W/cannot/no-interpreter"
chmod +x "$W/cannot/no-interpreter"
cat > "$W/cannot/start.sh" <<'EOF'
. "$1/suite-start-lib.sh" || exit 1
"$2/$3" 2>/dev/null
echo "shell:$?"
suite_start_run 60 "$2/log" "$2/$3"
echo "without the lock:$SS_EXIT"
suite_start_take "$2/state" key it || exit 1
suite_start_run 60 "$2/log" "$2/$3"
echo "with it:$SS_EXIT"
suite_start_drop
EOF
cannot() { bash "$W/cannot/start.sh" "$HERE" "$W/cannot" "$1" 2>&1; }
eq "a program that doesn't exist: 127, with the lock and without it" \
    "$(printf 'shell:127\nwithout the lock:127\nwith it:127')" "$(cannot missing)"
eq "a program that isn't executable: 126, with the lock and without it" \
    "$(printf 'shell:126\nwithout the lock:126\nwith it:126')" "$(cannot not-executable)"
out=$(cannot no-interpreter)
code=$(sed -n 's/^shell://p' <<<"$out")
eq "a program whose interpreter is missing: the shell's own code, with the lock and without it" \
    "$(printf 'shell:%s\nwithout the lock:%s\nwith it:%s' "$code" "$code" "$code")" "$out"

# Between the script and the command there is one more bash. The file BASH_ENV
# names would show in the output and the directory if that bash read it.
mkdir -p "$W/env"
echo 'echo read; cd /' > "$W/env/it's a \$file"
cat > "$W/env/start.sh" <<'EOF'
. "$1/suite-start-lib.sh" || exit 1
cd "$2" || exit 1
a-b() { :; }
export -f a-b
export SHELLOPTS BASH_ENV="$2/it's a \$file"
suite_start_take "$2/state" key it || exit 1
env > "$2/before"
suite_start_run 60 "$2/after" env
suite_start_drop
suite_start_take "$2/state" key it || exit 1
suite_start_run 60 "$2/where" pwd
suite_start_drop
EOF
# A few variables only, since a failing case prints them.
env -i PATH="$PATH" HOME="$W" bash "$W/env/start.sh" "$HERE" "$W/env" > /dev/null 2>&1
# Every bash that starts sets SHLVL and _, and an old one drops OLDPWD. Job
# control, on for the launch, shows in an exported SHELLOPTS. PATH is what the
# test itself was started with.
own_env() { grep -vE '^(SHLVL|_|OLDPWD|PATH)=' "$1" | sed '/^SHELLOPTS=/s/:monitor//' | LC_ALL=C sort; }
has "the environment to compare has a function with a dash in its name" a-b "$(cat "$W/env/before")"
eq "the command gets the script's environment as it is" "$(own_env "$W/env/before")" "$(own_env "$W/env/after")"
eq "the command starts in its own directory, whatever BASH_ENV names" "$W/env" "$(cat "$W/env/where")"

# --- the result ------------------------------------------------------------------
run kept -- sh good_test.sh "two words"
eq "the result holds the command, word by word" '["sh","good_test.sh","two words"]' "$(field kept '.command | tojson')"
eq "the result holds the load and the limit" "1.00|4" "$(field kept '"\(.load)|\(.limit)"')"
eq "the result holds HEAD and its content" "$(git rev-parse HEAD)|$(git rev-parse 'HEAD^{tree}')" "$(field kept '"\(.head)|\(.tree)"')"
index=$(cksum < .git/index)
objects=$(git count-objects)
echo two > file
echo new > new
run dirty -- sh good_test.sh
eq "an uncommitted change runs as other content, with the index and the objects untouched" "yes|$index|$objects" \
    "$([ "$(field dirty .tree)" != "$(git rev-parse 'HEAD^{tree}')" ] && echo yes)|$(cksum < .git/index)|$(git count-objects)"
git checkout -q file
run new-file -- sh good_test.sh
if [ "$(field new-file .tree)" != "$(git rev-parse 'HEAD^{tree}')" ]; then ok "a new file runs as other content"; else no "a new file runs as other content"; fi
rm new
# The index and the file carry the same second, as after an edit right behind a
# commit, and git is told to go by that time alone.
git config core.trustctime false
touch -t 200101010000 file && git add file && touch -t 200101010000 .git/index
echo 111 > racy && touch -t 200101010000 racy && git add racy && git commit -q -m racy
touch -t 200101010000 .git/index
echo 222 > racy && touch -t 200101010000 racy
run racy -- sh good_test.sh
if [ "$(field racy .tree)" != "$(git rev-parse 'HEAD^{tree}')" ]; then ok "an edit in the same second as the index runs as other content"; else no "an edit in the same second as the index runs as other content"; fi
git config --unset core.trustctime
echo 111 > racy && git add racy

for args in "" "--timeout 0 -- true" "--timeout x -- true" "--timeout 3601 -- true" "--run ../x -- true" "true" "--"; do
    # shellcheck disable=SC2086 # the arguments are words
    OUT=$("$SUITE" run $args 2>&1)
    eq "usage: run $args" 64 "$?"
done
run nosuch -- no-such-program-here
eq "a program that isn't there: usage, and no result" "64|no" "$RC|$([ -e "$XDG_STATE_HOME/shirabe/suites/results/nosuch" ] && echo yes || echo no)"
OUT=$(XDG_STATE_HOME=/dev/null "$SUITE" run -- sh -c 'echo ran > ignored' 2>&1)
eq "nowhere to write a result: nothing starts" "75|no" "$?|$([ -e ignored ] && echo yes || echo no)"

# --- check ------------------------------------------------------------------------
check none
eq "check, nothing recorded: not passed" 3 "$RC"
for word in "start-suite.sh run --run none" left_to_verification none_needed; do
    has "check, nothing recorded: names $word" "$word" "$OUT"
done
run c1 -- sh good_test.sh
check c1
eq "check, passed at HEAD: passes and says nothing" "0|" "$RC|$OUT"
suite_load_set 9.00
run c1 -- sh good_test.sh
check c1
eq "check, a refused start after the pass: still passed" 0 "$RC"
run c2 -- sh good_test.sh
check c2
eq "check, not started: not passed" 4 "$RC"
has "check, not started: says so" "[sh good_test.sh] was not started" "$OUT"
run c4 -- sh bad_test.sh
suite_load_set 1.00
run c4 -- true
check c4
eq "check, one passed and another not started: not passed" 4 "$RC"
run c5 -- true
run c5 --timeout 1 -- sleep 30
check c5
eq "check, one passed and another stopped: not passed" 4 "$RC"
suite_load_set 9.00
check c2
hasnt "check, not started: doesn't offer none_needed" none_needed "$OUT"
suite_load_set 1.00
run c2 -- sh good_test.sh
check c2
eq "check, started later and passed: passes" 0 "$RC"
check limit
eq "check, stopped: not passed" 4 "$RC"
check bad
eq "check, failed: holds" 1 "$RC"
hasnt "check, failed: offers no value of local_suites" left_to_verification "$OUT"
run c1 -- sh bad_test.sh
check c1
eq "check, one passed and one failed: holds" 1 "$RC"

run c3 -- sh bad_test.sh
suite_load_set 9.00
run c3 -- sh bad_test.sh
suite_load_set 1.00
check c3
eq "check, a refused start after a failure: still failed" 1 "$RC"
printf '#!/bin/sh\nexit 0\n' > bad_test.sh
run c3 -- sh bad_test.sh
check c3
eq "check, passed on content HEAD doesn't hold: not passed" 4 "$RC"
git commit -q -am fixed
check c3
eq "check, the same content committed: passes" 0 "$RC"
check c1
eq "check, a failure at an older commit: holds until it is run again" 1 "$RC"
git rm -q bad_test.sh && git commit -q -m removed
check c1
eq "check, the failed script is gone, and the pass is on older content: not passed" 4 "$RC"
run c1 -- sh good_test.sh
check c1
eq "check, the failed script is gone and the rest passed: passes" 0 "$RC"

# --- check: a failure stands ---------------------------------------------------------
echo 'exit "$(cat ../code)"' > flip_test.sh
git add flip_test.sh && git commit -q -m flip
code() { echo "$1" > "$W/code"; }
code 1
run f1 -- sh flip_test.sh
run f1 --timeout 1 -- sh -c 'sleep 30'
check f1
eq "check, one failed and another stopped: holds" 1 "$RC"
cat > slow_test.sh <<'EOF'
[ ! -e ../slow ] || sleep 30
exit 1
EOF
git add slow_test.sh && git commit -q -m slow
run f2 -- sh slow_test.sh
: > "$W/slow"
run f2 --timeout 1 -- sh slow_test.sh
eq "a failed suite is stopped at its next start" 124 "$RC"
check f2
eq "check, failed and then stopped: still failed" 1 "$RC"
has "check, failed and then stopped: names the failure" "[sh slow_test.sh] failed with exit 1" "$OUT"
jq '.outcome = "started"' "$(result f2)/result.json" > "$W/cut" && cp "$W/cut" "$(result f2)/result.json"
check f2
eq "check, failed and then cut off: still failed" 1 "$RC"
rm "$W/slow"
mkdir -p sub && cp good_test.sh sub/flip_test.sh && git add sub && git commit -q -m sub
run f1 -- sh good_test.sh
cd sub || exit 1
run f1 -- sh flip_test.sh
cd .. || exit 1
check f1
eq "check, the same words passed in another directory: still failed" 1 "$RC"

run g1 -- sh slow_test.sh
git rm -q slow_test.sh && git commit -q -m gone
check g1
eq "check, the only suite failed and its script is gone: not passed" 4 "$RC"
has "check, a gone script: names the command" "[sh slow_test.sh] failed with exit 1 and can't be run again" "$OUT"
mkdir "$W/away" && printf 'exit 1\n' > "$W/away/away_test.sh"
run g6 -- sh "$W/away/away_test.sh"
run g6 -- sh good_test.sh
rm "$W/away/away_test.sh"
check g6
eq "check, a failed script outside the checkout is gone: still failed" 1 "$RC"
# The same script as in the commit, run in a copy that isn't a checkout.
mkdir -p sub "$W/copy/sub" && printf 'exit 1\n' > sub/copied_test.sh && cp sub/copied_test.sh "$W/copy/sub/"
git add sub && git commit -q -m copied
cd "$W/copy/sub" || exit 1
run g8 -- sh copied_test.sh
cd "$R" || exit 1
run g8 -- sh good_test.sh
rm -r "$W/copy"
check g8
eq "check, a failed script that ran in an exported copy, now gone: still failed" 1 "$RC"
# Every checkout of the repository counts as this one.
git worktree add -q --detach "$W/second" HEAD
cd "$W/second" || exit 1
printf 'exit 1\n' > lost_test.sh
run g9 -- sh lost_test.sh
rm lost_test.sh
run g10 -- sh sub/copied_test.sh
cd "$R" || exit 1
git worktree remove --force "$W/second"
run g9 -- sh good_test.sh
run g10 -- sh good_test.sh
check g9
eq "check, a failed script gone from another worktree and from HEAD: passes" 0 "$RC"
check g10
eq "check, a failed script of the commit, its worktree removed: still failed" 1 "$RC"
# The checkout is entered through a symlink, and the check runs in a folder of it.
ln -s "$R" "$W/link"
cd "$W/link/sub" || exit 1
printf 'exit 1\n' > lost_test.sh
run g11 -- sh lost_test.sh
rm lost_test.sh
run g12 -- sh copied_test.sh
cd "$R" || exit 1
run g11 -- sh good_test.sh
run g12 -- sh good_test.sh
rm sub/copied_test.sh
cd sub || exit 1
check g11
eq "check, a failed script gone from a checkout entered through a symlink: passes" 0 "$RC"
check g12
eq "check, a failed script of the commit deleted there: still failed" 1 "$RC"
cd "$R" || exit 1
git checkout -q -- sub/copied_test.sh
echo 'tools/' >> .gitignore && git add .gitignore && git commit -q -m ignore
mkdir tools && printf '#!/bin/sh\nexit 1\n' > tools/runner && chmod +x tools/runner
run g7 -- tools/runner
run g7 -- sh good_test.sh
rm tools/runner && rmdir tools
check g7
eq "check, a failed tool that git ignores is gone: still failed" 1 "$RC"
cp good_test.sh moved_test.sh && chmod +x moved_test.sh
printf '#!/bin/sh\nexit 1\n' > moved_test.sh
git add moved_test.sh && git commit -q -m moved
run g2 -- sh moved_test.sh
run g2 -- ./moved_test.sh
run g3 -- ./moved_test.sh
mv moved_test.sh "$W/moved_test.sh"
check g2
eq "check, a failed script deleted without a commit: still failed" 1 "$RC"
mv "$W/moved_test.sh" moved_test.sh
run g3 -- sh good_test.sh
chmod -x moved_test.sh
check g3
eq "check, a failed script that lost its executable bit: still failed" 1 "$RC"
chmod +x moved_test.sh
mkdir -p "$W/venv" && printf '#!/bin/sh\nexit 1\n' > "$W/venv/only-there" && chmod +x "$W/venv/only-there"
PATH="$W/venv:$PATH" run g4 -- only-there
run g4 -- sh good_test.sh
check g4
eq "check, a failed program that is on another PATH: still failed" 1 "$RC"
git rm -q moved_test.sh && git commit -q -m "remove moved"
mkdir old && printf 'exit 1\n' > old/x_test.sh && git add old && git commit -q -m old
cd old || exit 1
run g5 -- sh x_test.sh
cd .. || exit 1
git rm -q -r old && git commit -q -m "remove old"
run g5 -- sh good_test.sh
check g5
eq "check, a failed script gone with its directory and the rest passed: passes" 0 "$RC"
check g1
hasnt "check, a gone script: doesn't offer none_needed" none_needed "$OUT"
run g1 -- sh good_test.sh
check g1
eq "check, a gone script and another suite passed at HEAD: passes" 0 "$RC"

# --- check: files git doesn't read again -------------------------------------------------
# These are older than the index, so git takes their ids from it. One file is
# newer, so git has to build the tree from them.
echo settled > settled && touch -t 200101010000 settled good_test.sh
git add settled good_test.sh && git commit -q -m settled
touch file
run old -- sh good_test.sh
eq "a suite that changed nothing: says so" false "$(field old .changed)"
check old
eq "check, a pass with files older than the index: passes" 0 "$RC"

# --- check: files that change while a suite runs ----------------------------------------
echo 1 > version
printf 'echo up > ../up\nn=0\nwhile [ ! -e ../go ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done\n[ "$(cat version)" = 2 ]\n' > version_test.sh
git add version version_test.sh && git commit -q -m version
rm -f "$W/up" "$W/go"
"$SUITE" run --run v1 -- sh version_test.sh > /dev/null 2>&1 &
holder=$!
wait_for "$W/up" || no "the suite that waits for a change started"
echo 2 > version
: > "$W/go"
wait "$holder"
eq "a file changed while the suite ran: the suite passed" 0 "$?"
git checkout -q version
check v1
eq "check, a file changed while the suite ran: not passed" 4 "$RC"
has "check, a file changed while the suite ran: says so" "files changed while it ran" "$OUT"
run v2 -- sh -c 'echo made > made-by-suite'
rm made-by-suite
check v2
eq "check, a suite that only added a file of its own: passes" 0 "$RC"
echo 'echo 3 > version' > writes_test.sh && git add writes_test.sh && git commit -q -m writes
run v4 -- sh writes_test.sh
check v4
eq "check, a suite that rewrote a file of the commit: not passed" 4 "$RC"
git checkout -q version
run v3 -- sh good_test.sh
run v3 --timeout 1 -- sh -c '[ ! -e ../go ] || sleep 30'
rm "$W/go"
check v3
eq "check, one passed and another stopped at the same content: not passed" 4 "$RC"
run v3 -- sh -c '[ ! -e ../go ] || sleep 30'
check v3
eq "check, the stopped one passed at its next start: passes" 0 "$RC"
: > "$W/go"
run v3 --timeout 1 -- sh -c '[ ! -e ../go ] || sleep 30'
check v3
eq "check, passed and then stopped on the same content: not passed" 4 "$RC"

# --- check: a write that was cut off --------------------------------------------------
results="$XDG_STATE_HOME/shirabe/suites/results"
run lost -- sh -c 'mkdir "$0/lost/000001/next.json"; exit 1' "$results"
eq "an end that can't be written: the command's own exit code" 1 "$RC"
has "an end that can't be written: the last line says so" "result=not-written" "$LAST"
check lost
eq "check, an end that couldn't be written: a cut-off" 4 "$RC"
mkdir -p "$results/w1/000001" "$results/w1/000002"
: > "$results/w1/000002/result.json"
check w1
eq "check, folders without a result: cut off, not passed" 4 "$RC"
has "check, folders without a result: says so" "cut off before its command ran" "$OUT"
run w1 -- sh good_test.sh
check w1
eq "check, a cut-off write and a later pass: passes" 0 "$RC"

# --- check: a suite that fails without the change too -----------------------------------
base=$(git rev-parse HEAD)
cat > "$W/bin/koto" <<EOF
#!/bin/sh
[ "\$1 \$2 \$4" = "context get impl_base" ] && echo $base
EOF
chmod +x "$W/bin/koto"
git worktree add -q --detach "$W/basetree" "$base"
echo change > file && git commit -q -am change
# at_base <name> <args>...: a base run in the checkout of the base commit.
at_base() {
    local name=$1
    shift
    cd "$W/basetree" || exit 1
    run "$name" --base "$@"
    cd "$R" || exit 1
}
code 1
at_base b1 -- sh flip_test.sh
check b1
eq "check, a base run alone: nothing recorded for the change" 3 "$RC"
run b1 -- sh flip_test.sh
check b1
eq "check, failed on the base commit too: a code of its own" 5 "$RC"
has "check, failed on the base commit too: asks for the rationale" "say in rationale which failure it is" "$OUT"
run b1 --timeout 1 -- sleep 30
check b1
eq "check, one fails on the base commit too and another was stopped: the same code" 5 "$RC"
has "check, one fails on the base commit too: names the stopped one as well" "[sleep 30] was stopped" "$OUT"
has "check, one fails on the base commit too: asks to name the others" "name the other suites above too" "$OUT"
echo 'exit 1' > brief_test.sh && git add brief_test.sh && git commit -q -m brief
run b9 -- sh brief_test.sh
at_base b9 -- sh flip_test.sh
run b9 -- sh flip_test.sh
git rm -q brief_test.sh && git commit -q -m "remove brief"
check b9
eq "check, one fails on the base commit too and another's script is gone: the same code" 5 "$RC"
has "check, one fails on the base commit too: names the gone script as well" "[sh brief_test.sh] failed with exit 1 and can't be run again" "$OUT"
run b1 -- sh -c 'exit 1'
check b1
eq "check, one of two failures has no base run: holds" 1 "$RC"
has "check, a failure: says what to do when main brought it in" "If main brought the failure in" "$OUT"

code 2
at_base b2 -- sh flip_test.sh
code 1
run b2 -- sh flip_test.sh
check b2
eq "check, another exit code on the base commit: holds" 1 "$RC"
code 0
at_base b3 -- sh flip_test.sh
code 1
run b3 -- sh flip_test.sh
check b3
eq "check, passed on the base commit: holds" 1 "$RC"
suite_load_set 9.00
at_base b4 -- sh flip_test.sh
suite_load_set 1.00
run b4 -- sh flip_test.sh
check b4
eq "check, a base run that was refused: holds" 1 "$RC"
at_base b5 --timeout 1 -- sleep 30
run b5 -- sh flip_test.sh
check b5
eq "check, a base run that was stopped: holds" 1 "$RC"
run b6 --base -- sh flip_test.sh
check b6
eq "check, a failed base run on the change's content alone: holds" 1 "$RC"
run b6 -- sh flip_test.sh
check b6
eq "check, a base run on the change's content: holds" 1 "$RC"
# A pass marked --base says whose failure it is and never clears one.
run b10 -- sh flip_test.sh
code 0
run b10 --base -- sh flip_test.sh
check b10
eq "check, a base run that passed on other content than the base commit's: holds" 1 "$RC"
run b11 --base -- sh flip_test.sh
check b11
eq "check, a base run that passed on the change's content alone: nothing recorded for the change" 3 "$RC"
code 1
run b12 -- sh flip_test.sh
code 0
at_base b12 -- sh flip_test.sh
code 1
run b13 -- sh flip_test.sh
code 2
at_base b13 -- sh flip_test.sh
run b13 --base -- sh flip_test.sh
check b13
eq "check, a failed base run on the change's content doesn't replace the change's own failure: holds" 1 "$RC"
has "check, a failed base run on the change's content: names the change's own failure" "failed with exit 1" "$OUT"
code 1
at_base b7 -- sh flip_test.sh
run b7 -- sh flip_test.sh
printf '#!/bin/sh\nexit 1\n' > "$W/bin/koto"
check b7
eq "check, the base commit can't be read: holds" 1 "$RC"
check b12
eq "check, the base commit can't be read and the base run passed: holds" 1 "$RC"
at_base b8 -- sh "$R/flip_test.sh"
eq "a base run of a script in the change's checkout: refused" 64 "$RC"
OUT=$("$SUITE" run --base -- true 2>&1)
eq "a base run without a run: refused" 64 "$?"

printf '{"created_at":"2001-01-01T00:00:00.000Z"}\n' > "$W/old.log"
printf '{"created_at":"2999-01-01T00:00:00Z"}\n' > "$W/new.log"
run c1 -- sh good_test.sh
check c1 "$W/old.log"
eq "check, a session older than its results: they count" 0 "$RC"
check c1 "$W/new.log"
eq "check, results older than the session: left out" 3 "$RC"
check c1 "$W/no-such.log"
eq "check, no session log: undecided" 2 "$RC"
echo '{' > "$(result c1)/result.json"
check c1
eq "check, a result that can't be read: undecided" 2 "$RC"
has "check, a result that can't be read: koto shows how to go on" '::koto-finding::' "$OUT"
has "check, a result that can't be read: names what to do" "Run that suite again" "$OUT"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
