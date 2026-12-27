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
#                the command moved to a group of its own; a signal to the
#                script; a script that was killed. The lock is free after each
#   the result   what it holds, and that the repository's index and objects
#                are left as they were
#   check        what counts as passed at HEAD, and every way not to
#
# Usage: start-suite_test.sh
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail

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
trap 'rm -rf "$W"' EXIT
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
# gone_soon <pid>: 0 once the process is over, within three seconds.
gone_soon() {
    local n=0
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

"$SUITE" run --run held -- sh -c 'echo up > "$0/up"; sleep 30' "$W" > "$W/held.out" 2>&1 &
holder=$!
wait_for "$W/up" || no "the holder's command started"
run second -- sh -c 'echo ran > ignored'
eq "a second start in the session starts nothing" "75|no" "$RC|$([ -e ignored ] && echo yes || echo no)"
has "a second start: the last line" "suite=not-started reason=another-suite" "$LAST"
has "a second start says what is running" 'another suite of this session is running: sh -c echo up' "$OUT"
check held
eq "check, a suite that is still running: holds" 1 "$RC"
has "check, a suite that is still running: says so" "is still running" "$OUT"
CLAUDE_CODE_SESSION_ID=session-b run other -- true
eq "another session isn't held by this one's lock" 0 "$RC"

# --- the end --------------------------------------------------------------------
kill -TERM "$holder"
wait "$holder"
eq "a signal ends the script with the signal's code" 143 "$?"
has "a signal: the last line says stopped" "suite=stopped reason=signal" "$(tail -n 1 "$W/held.out")"
eq "a signal: the result says stopped" stopped "$(field held .outcome)"
run after -- true
eq "a signal: the lock is free afterwards" 0 "$RC"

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
run limit --timeout 2 -- bash "$W/tree.sh" "$W"
eq "at the time limit: a code of its own" 124 "$RC"
has "at the time limit: the last line says stopped" "suite=stopped reason=timeout" "$LAST"
eq "at the time limit: the result says stopped and has no exit code" "stopped|null" "$(field limit .outcome)|$(field limit .exit)"
for p in leader same moved; do
    if gone_soon "$(cat "$W/$p")"; then ok "at the time limit: the $p process is over"; else no "at the time limit: the $p process is over"; fi
done
run after -- true
eq "at the time limit: the lock is free afterwards" 0 "$RC"

# A command that ends and leaves a process behind.
run left -- bash -c 'sleep 60 & echo $! > "$0/left"' "$W"
if gone_soon "$(cat "$W/left")"; then ok "a process left behind is over once the command ended"; else no "a process left behind is over once the command ended"; fi

rm -f "$W/up"
"$SUITE" run --run killed -- sh -c 'echo $$ > "$0/up"; sleep 60' "$W" > /dev/null 2>&1 &
holder=$!
wait_for "$W/up" || no "the killed script's command started"
kill -KILL "$holder"
wait "$holder" 2>/dev/null
eq "a killed script leaves a result that says started" started "$(field killed .outcome)"
check killed
eq "check, a killed script: not passed" 4 "$RC"
run after -- true
eq "a killed script: the lock is free for the next start" 0 "$RC"
if gone_soon "$(cat "$W/up")"; then ok "a killed script: the next start stops the command it left"; else no "a killed script: the next start stops the command it left"; fi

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

printf '{"created_at":"2001-01-01T00:00:00.000Z"}\n' > "$W/old.log"
printf '{"created_at":"2999-01-01T00:00:00Z"}\n' > "$W/new.log"
check c1 "$W/old.log"
eq "check, a session older than its results: they count" 0 "$RC"
check c1 "$W/new.log"
eq "check, results older than the session: left out" 3 "$RC"
check c1 "$W/no-such.log"
eq "check, no session log: undecided" 2 "$RC"
echo '{' > "$(result c1)/result.json"
check c1
eq "check, a result that can't be read: undecided" 2 "$RC"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
