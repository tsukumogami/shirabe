#!/usr/bin/env bash
# verification-lib_test.sh -- does verification-lib.sh load, validate and
# select on a map, and bound one command, with nothing but itself?
#
# run-verification.sh's own suites drive the library through the supervisor.
# This one sources the library alone, as another runner of the map would, and
# calls each function by name: the loader, the selector, and the execution of
# one argument array under a deadline. It also holds what a second caller
# relies on and the supervisor never shows: that sourcing is silent and sets
# no option, that the library needs no session, no koto and no repository,
# and that a command past its deadline takes its children with it.
#
# Usage: verification-lib_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail
# The last section puts a stand-in koto on PATH to show the library never
# calls it. The guard keeps a real koto, were one reached, off the caller's
# store.
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
LIB="$SCRIPT_DIR/verification-lib.sh"

for tool in jq ps awk; do
    command -v "$tool" >/dev/null 2>&1 || { echo "verification-lib_test: $tool is not on PATH" >&2; exit 2; }
done

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/verification-lib-test.XXXXXX") || exit 2
# Anything a failed case left running goes with the directory.
LEFT_PIDS=""
cleanup() {
    local p
    for p in $LEFT_PIDS; do kill -KILL "$p" 2>/dev/null; done
    rm -rf "$WORKDIR"
}
ktg_on_exit cleanup

# alive <pid>: 0 while the process exists.
alive() { kill -0 "$1" 2>/dev/null; }

# gone <pid>: 0 once the process is gone, waiting up to three seconds for a
# killed one to leave the table.
gone() {
    local i=0
    while alive "$1" && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
    ! alive "$1"
}

# recorded_ids <file> <count>: prints the <count> process ids a command wrote
# to <file> as one line. Returns 1, printing nothing, while the line isn't
# whole: no file yet, no newline at its end, anything but digits and spaces,
# or not exactly that many ids. A partly written id can be another process's,
# so no id read from a file is signalled unless it came through this. 1 and an
# id starting with 0 are refused too: to kill, 0 is the caller's own group and
# -1 is every process.
recorded_ids() {
    local line id n=0
    [ -f "$1" ] || return 1
    IFS= read -r line < "$1" || return 1
    case "$line" in ''|*[!0-9\ ]*) return 1 ;; esac
    for id in $line; do
        case "$id" in 0*|1) return 1 ;; esac
        n=$((n + 1))
    done
    [ "$n" -eq "$2" ] || return 1
    printf '%s\n' "$line"
}

echo "--- sourcing"
# A fresh shell with no supervisor variable set: nothing on either output.
# --norc and the closed standard input keep the fresh shell from reading a
# system startup file, which bash does for a command string when its input
# is a network connection, as a remote run's is.
SOURCED=$(env -i PATH="$PATH" bash --norc -c '. "$1"' _ "$LIB" 2>&1 </dev/null)
RC=$?
if [ "$RC" -eq 0 ] && [ -z "$SOURCED" ]; then pass "sourcing alone in a fresh shell exits 0 and prints nothing"
else fail "sourcing alone: rc $RC, output [$SOURCED]"; fi
SOURCED=$(env -i PATH="$PATH" bash --norc -uc '. "$1"' _ "$LIB" 2>&1 </dev/null)
RC=$?
if [ "$RC" -eq 0 ] && [ -z "$SOURCED" ]; then pass "sourcing under set -u exits 0 and prints nothing"
else fail "sourcing under set -u: rc $RC, output [$SOURCED]"; fi

OPTS_BEFORE="$-:$(set -o | tr -s ' \t' ' ' | tr '\n' ',')"
# shellcheck source=verification-lib.sh
. "$LIB" || { echo "verification-lib_test: could not source verification-lib.sh" >&2; exit 1; }
OPTS_AFTER="$-:$(set -o | tr -s ' \t' ' ' | tr '\n' ',')"
if [ "$OPTS_BEFORE" = "$OPTS_AFTER" ]; then pass "sourcing changes no shell option"
else fail "sourcing changed the shell options"; fi

for fn in verification_map_load verification_map_validate verification_map_select \
    verification_exec verification_exec_stop verification_exec_resolve verification_exec_probe_scope; do
    if [ "$(type -t "$fn")" = function ]; then pass "the library defines $fn"
    else fail "the library does not define $fn"; fi
done

echo "--- the map loader"
MAPS="$WORKDIR/maps"
mkdir -p "$MAPS"
cat > "$MAPS/good.json" <<'EOF'
{
  "schema": "shirabe-verification-map/v1",
  "commands": {
    "unit": {"run": ["bin/unit.sh", "--all"], "timeout_secs": 60},
    "each-skill": {"run": ["bin/skill.sh"], "each": "skills/*", "max_procs": 8,
                   "hosted": [{"workflow": ".github/workflows/gate.yml", "job": "gate", "runs": "skill {skill}"}]},
    "fallback": {"run": ["bin/fallback.sh"]}
  },
  "entries": [
    {"paths": ["src/**"], "commands": ["unit"]},
    {"paths": ["skills/**"], "commands": ["each-skill"]}
  ],
  "default": ["fallback"]
}
EOF
OUT=$(verification_map_load "$MAPS/good.json" 2>"$WORKDIR/load.err")
RC=$?
if [ "$RC" -eq 0 ] && [ ! -s "$WORKDIR/load.err" ] \
    && [ "$(printf '%s' "$OUT" | wc -l | tr -d ' ')" = 0 ] \
    && printf '%s' "$OUT" | jq -e '.schema == "shirabe-verification-map/v1" and (.commands | length) == 3' >/dev/null; then
    pass "the loader prints a valid map, compact, on one line"
else
    fail "loading a valid map: rc $RC, out [$OUT], stderr [$(cat "$WORKDIR/load.err")]"
fi

# refused <label> <file> <text the reason must hold>
refused() {
    local out rc
    out=$(verification_map_load "$2" 2>"$WORKDIR/load.err")
    rc=$?
    if [ "$rc" -eq 1 ] && [ -z "$out" ] && grep -qF -- "$3" "$WORKDIR/load.err"; then
        pass "the loader refuses $1"
    else
        fail "$1: rc $rc, out [$out], stderr [$(cat "$WORKDIR/load.err")]; wanted rc 1 naming [$3]"
    fi
}
jq '.schema = "shirabe-verification-map/v0"' "$MAPS/good.json" > "$MAPS/other.json"
refused "another schema string" "$MAPS/other.json" "schema is not shirabe-verification-map/v1"
jq 'del(.schema)' "$MAPS/good.json" > "$MAPS/noschema.json"
refused "a map with no schema" "$MAPS/noschema.json" "schema is not shirabe-verification-map/v1"
jq '.entries[0].commands = ["nope"]' "$MAPS/good.json" > "$MAPS/undefined.json"
refused "an entry naming an undefined command" "$MAPS/undefined.json" "names undefined command ids: nope"
jq '.commands.unit.run = "bin/unit.sh --all"' "$MAPS/good.json" > "$MAPS/runstring.json"
refused "a run that is a string, not an array" "$MAPS/runstring.json" "run is not a non-empty array of strings"
jq '.commands.unit.signoff_only = "yes"' "$MAPS/good.json" > "$MAPS/signoffstring.json"
refused "a signoff_only that is not a boolean" "$MAPS/signoffstring.json" "command unit: signoff_only is not a boolean"
printf '{"schema": ' > "$MAPS/cut.json"
refused "a file that is not JSON" "$MAPS/cut.json" "not one valid JSON value"
cat "$MAPS/good.json" "$MAPS/good.json" > "$MAPS/two.json"
refused "a file holding two JSON values" "$MAPS/two.json" "not one valid JSON value"
refused "a file that does not exist" "$MAPS/absent.json" "no readable map"

WHY=$(verification_map_validate "$(cat "$MAPS/good.json")")
RC=$?
if [ "$RC" -eq 0 ] && [ -z "$WHY" ]; then pass "validating a good map returns 0 and prints nothing"
else fail "validating a good map: rc $RC, [$WHY]"; fi
WHY=$(verification_map_validate "$(cat "$MAPS/other.json")")
RC=$?
if [ "$RC" -eq 1 ] && [ "$WHY" = "schema is not shirabe-verification-map/v1" ]; then
    pass "validating another schema returns 1 with the reason alone"
else fail "validating another schema: rc $RC, [$WHY]"; fi

echo "--- the path selector"
MAP=$(verification_map_load "$MAPS/good.json")
# selects <label> <changed json> <jq filter over the selection>
selects() {
    local sel rc
    sel=$(verification_map_select "$MAP" "$2")
    rc=$?
    if [ "$rc" -eq 0 ] && printf '%s' "$sel" | jq -e "$3" >/dev/null; then pass "the selector $1"
    else fail "$1: rc $rc, selection [$sel]"; fi
}
selects "picks an entry's command for a path its glob matches" '["src/a/b.c"]' \
    '[.invocations[].check] == ["unit"] and .invocations[0].argv == ["bin/unit.sh", "--all"]
     and .invocations[0].timeout_secs == 60 and .invocations[0].max_procs == 256 and .unmatched == []'
selects "runs an each row once per changed directory, with its leaf" '["skills/alpha/x.md", "skills/beta/y/z.sh"]' \
    '[.invocations[].check] == ["each-skill:alpha", "each-skill:beta"]
     and .invocations[1].argv == ["bin/skill.sh", "beta"] and .invocations[0].max_procs == 8
     and .invocations[0].hosted[0].job == "gate"'
selects "falls through to the default for a path no entry matches" '["README.md"]' \
    '[.invocations[].check] == ["fallback"] and .unmatched == ["README.md"]
     and .invocations[0].timeout_secs == 1800 and .invocations[0].hosted == []'
selects "adds the default beside an entry when one path matches nothing" '["src/a.c", "README.md"]' \
    '[.invocations[].check] == ["unit", "fallback"]'
selects "selects nothing for no changed path" '[]' '.invocations == [] and .attended == []'
selects "marks every invocation signoff_only false when its row does not set it" '["src/a.c", "README.md"]' \
    '[.invocations[].signoff_only] == [false, false]'
MAP_PLAIN=$MAP
MAP=$(printf '%s' "$MAP_PLAIN" | jq -c '.commands.unit.signoff_only = true')
selects "carries a row's signoff_only: true onto its invocation" '["src/a.c", "README.md"]' \
    '[.invocations[] | {check, signoff_only}] == [{"check": "unit", "signoff_only": true}, {"check": "fallback", "signoff_only": false}]'
MAP=$MAP_PLAIN
SEL=$(verification_map_select "$(cat "$MAPS/other.json")" '["src/a.c"]')
RC=$?
if [ "$RC" -eq 0 ] && [ "$(printf '%s' "$SEL" | jq -r '.error')" = "schema is not shirabe-verification-map/v1" ]; then
    pass "the selector answers a refused map with its error, exit 0"
else fail "the selector on another schema: rc $RC, [$SEL]"; fi

echo "--- execution: the argument array, as given"
BIN="$WORKDIR/bin"
mkdir -p "$BIN"
cat > "$BIN/args.sh" <<'EOF'
#!/usr/bin/env bash
echo "count=$#"
for a in "$@"; do printf '[%s]\n' "$a"; done
EOF
cat > "$BIN/exit.sh" <<'EOF'
#!/usr/bin/env bash
echo "to stdout"
echo "to stderr" >&2
if read -r line; then echo "read a line"; else echo "stdin at end of file"; fi
exit "$1"
EOF
# The deadline case: a parent that starts a child, records both pids, and
# sleeps past any limit this suite gives it. It writes the time to <file>.at
# before the ids, so once the ids are there, the time is too.
cat > "$BIN/family.sh" <<'EOF'
#!/usr/bin/env bash
sleep 300 &
date +%s > "$1.at"
echo "$$ $!" > "$1"
wait
EOF
# The process bound: more children than the bound allows. It records its pid
# first, since the bound can stop it before the last child has started.
cat > "$BIN/crowd.sh" <<'EOF'
#!/usr/bin/env bash
echo "$$" > "$1"
i=0
while [ "$i" -lt 12 ]; do sleep 300 & i=$((i + 1)); done
wait
EOF
chmod +x "$BIN"/*.sh

LOG="$WORKDIR/args.log"
# Three arguments: one with spaces, one of shell metacharacters, one a glob
# that matches files in the directory the command runs in.
ARGV=("$BIN/args.sh" "two words" '$(touch '"$WORKDIR"'/expanded); echo `id` > x | y' "*")
(cd "$BIN" && verification_exec 30 64 "$LOG" "${ARGV[@]}")
RC=$?
WANT="count=3
[two words]
[\$(touch $WORKDIR/expanded); echo \`id\` > x | y]
[*]"
if [ "$RC" -eq 0 ] && [ "$(cat "$LOG")" = "$WANT" ] && [ ! -e "$WORKDIR/expanded" ] && [ ! -e "$BIN/x" ]; then
    pass "an argument array with spaces and metacharacters runs as exactly those arguments"
else
    fail "the argument array: rc $RC, log [$(cat "$LOG")]"
fi

LOG="$WORKDIR/exit.log"
verification_exec 30 64 "$LOG" "$BIN/exit.sh" 0
RC=$?
if [ "$RC" -eq 0 ] && [ "$VL_STATUS" -eq 0 ] && [ "$VL_TIMED_OUT" = false ] && [ "$VL_RUNAWAY" = false ] \
    && [ -z "$VL_PGID" ] && grep -q '^to stdout$' "$LOG" && grep -q '^to stderr$' "$LOG" \
    && grep -q '^stdin at end of file$' "$LOG"; then
    pass "a passing command: status 0, both outputs in the log, standard input at end of file"
else
    fail "a passing command: rc $RC, status [$VL_STATUS], log [$(cat "$LOG")]"
fi
case "$VL_PID" in
    ''|*[!0-9]*) fail "VL_PID is not a pid: [$VL_PID]" ;;
    *) pass "VL_PID names the command's process" ;;
esac
verification_exec 30 64 "$LOG" "$BIN/exit.sh" 7
RC=$?
if [ "$RC" -eq 7 ] && [ "$VL_STATUS" -eq 7 ] && [ "$VL_TIMED_OUT" = false ] && [ "$VL_RUNAWAY" = false ]; then
    pass "a failing command returns its own status"
else
    fail "a failing command: rc $RC, status [$VL_STATUS]"
fi
OPTS_EXEC="$-:$(set -o | tr -s ' \t' ' ' | tr '\n' ',')"
if [ "$OPTS_EXEC" = "$OPTS_AFTER" ]; then pass "an execution leaves the shell options as they were"
else fail "an execution changed the shell options"; fi

echo "--- execution: the deadline"
PIDS="$WORKDIR/family.pids"
LOG="$WORKDIR/family.log"
# On a busy machine the command can take longer than its deadline to write its
# ids, and then there's nothing to look for afterwards (shirabe#3566). So the
# deadline doesn't count until they're there: the library reads its clock with
# date, and this one stands still until the ids are whole, then runs on from
# the time the command wrote them, not from the library's next look: time the
# library loses after that still counts. It stands still for HOLD_MAX seconds
# at most, so a command that never writes them is still stopped, and fails the
# case.
HOLD_MAX=60
HOLD_FROM=$(date +%s)
HOLD_END="$WORKDIR/hold.end"
# shellcheck disable=SC2329 # the library calls it
date() {
    local now end
    now=$(command date +%s)
    # The library calls this in subshells, so the end of the hold is a file.
    if [ ! -s "$HOLD_END" ]; then
        if recorded_ids "$PIDS" 2 >/dev/null; then
            cat "$PIDS.at" > "$HOLD_END"
        elif [ $((now - HOLD_FROM)) -ge "$HOLD_MAX" ]; then
            echo "$now" > "$HOLD_END"
        else
            echo "$HOLD_FROM"
            return
        fi
    fi
    read -r end < "$HOLD_END"
    echo $((HOLD_FROM + now - end))
}
verification_exec 1 64 "$LOG" "$BIN/family.sh" "$PIDS"
RC=$?
unset -f date
T1=$(date +%s)
T0=""
[ -s "$HOLD_END" ] && read -r T0 < "$HOLD_END"
PARENT=""; CHILD=""
IDS=$(recorded_ids "$PIDS" 2) && read -r PARENT CHILD <<<"$IDS"
LEFT_PIDS="$LEFT_PIDS $PARENT $CHILD"
if [ "$RC" -eq 124 ] && [ "$VL_TIMED_OUT" = true ] && [ "$VL_RUNAWAY" = false ] && [ "$VL_STATUS" -ne 0 ]; then
    pass "a command past a 1 second deadline returns the timeout status"
else
    fail "past the deadline: rc $RC, timed_out [$VL_TIMED_OUT], status [$VL_STATUS]"
fi
if [ -z "$T0" ]; then fail "the hold on the clock never ended: the command exited before writing its ids, or the library no longer reads its clock with date: [$(cat "$LOG")]"
elif [ $((T1 - T0)) -le 8 ]; then pass "the deadline returns within a few seconds ($((T1 - T0))s)"
else fail "the deadline took $((T1 - T0)) seconds"; fi
if [ -z "$PARENT" ]; then
    fail "the command never got to write its ids, so whether it and its child are gone wasn't checked: [$(cat "$PIDS" 2>/dev/null)]"
else
    if [ "$PARENT" = "$VL_PID" ]; then pass "the command recorded itself and its child, and VL_PID is the command"
    else fail "the command's pids: parent [$PARENT] child [$CHILD] VL_PID [$VL_PID]"; fi
    if gone "$PARENT"; then pass "the command is gone after the deadline"
    else fail "the command [$PARENT] is still alive after the deadline"; fi
    if gone "$CHILD"; then pass "the command's child is gone after the deadline"
    else fail "the command's child [$CHILD] is still alive after the deadline"; fi
fi
if [ "$VL_DURATION_SECS" -ge 1 ] && [ "$VL_DURATION_SECS" -le 8 ]; then pass "the duration covers the deadline"
else fail "the duration is [$VL_DURATION_SECS]"; fi

echo "--- execution: the process bound"
PIDS="$WORKDIR/crowd.pids"
LOG="$WORKDIR/crowd.log"
verification_exec 30 4 "$LOG" "$BIN/crowd.sh" "$PIDS"
RC=$?
LEADER=$(recorded_ids "$PIDS" 1)
if [ "$RC" -eq 125 ] && [ "$VL_RUNAWAY" = true ] && [ "$VL_TIMED_OUT" = false ]; then
    pass "a group past max procs returns the runaway status"
else
    fail "past max procs: rc $RC, runaway [$VL_RUNAWAY], timed_out [$VL_TIMED_OUT]"
fi
# An empty or wrong group id would count as nothing left, so the id has to be
# the one the command recorded. The library collects only the command itself.
# Its children are collected by whatever adopts them, and ps lists a dead one
# until then (shirabe#3373), so the group gets up to 10 seconds to empty. That
# can't pass a child left running: it sleeps 300. The limit is on the clock, not
# on the number of looks as in gone(), since each look runs ps over every process.
if [ -z "$LEADER" ]; then
    fail "the command never got to write its id, so whether its group is gone wasn't checked: [$(cat "$PIDS" 2>/dev/null)]"
elif [ "$LEADER" != "$VL_PID" ]; then
    fail "the runaway group's id: the command recorded [$LEADER], VL_PID is [$VL_PID]"
    kill -KILL -- "-$LEADER" 2>/dev/null
else
    T0=$SECONDS
    HELD=$(vl_count_group "$VL_PID")
    while [ "$HELD" -gt 0 ] && [ $((SECONDS - T0)) -lt 10 ]; do sleep 0.1; HELD=$(vl_count_group "$VL_PID"); done
    if [ "$HELD" -eq 0 ]; then pass "nothing of the runaway group is left"
    else
        fail "the runaway group still holds $HELD processes at the 10-second limit"
        kill -KILL -- "-$VL_PID" 2>/dev/null
    fi
fi
[ -n "$LEADER" ] && LEFT_PIDS="$LEFT_PIDS $LEADER"

echo "--- execution: a caller's signal trap"
# A caller stopped by a signal stops the running command through
# verification_exec_stop, since the signal itself never reaches the group.
PIDS="$WORKDIR/stop.pids"
LOG="$WORKDIR/stop.log"
(
    trap 'verification_exec_stop; exit 1' TERM
    verification_exec 120 64 "$LOG" "$BIN/family.sh" "$PIDS"
) &
CALLER=$!
i=0
while ! recorded_ids "$PIDS" 2 >/dev/null && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
PARENT=""; CHILD=""
IDS=$(recorded_ids "$PIDS" 2) && read -r PARENT CHILD <<<"$IDS"
LEFT_PIDS="$LEFT_PIDS $PARENT $CHILD"
kill -TERM "$CALLER" 2>/dev/null
wait "$CALLER"
RC=$?
if [ -z "$PARENT" ]; then
    fail "a stopped caller: rc $RC, and its command never got to write its ids, so whether they're gone wasn't checked: [$(cat "$PIDS" 2>/dev/null)]"
elif [ "$RC" -eq 1 ] && gone "$PARENT" && gone "$CHILD"; then
    pass "a stopped caller's trap stops the command and its child"
else
    fail "a stopped caller: rc $RC, wanted 1 with command [$PARENT] and child [$CHILD] both gone"
fi
verification_exec_stop
RC=$?
if [ "$RC" -eq 0 ]; then pass "stopping with no command running does nothing"
else fail "stopping with no command running returned $RC"; fi

# With a function, the stop calls it while the command is on its way out.
LOG="$WORKDIR/stop-fn.log"
SEEN="$WORKDIR/stop-fn.seen"
printf '#!/usr/bin/env bash\ntrap '\''echo last words; exit 1'\'' TERM\necho up\nsleep 30 &\nwait\n' > "$BIN/words.sh"
chmod +x "$BIN/words.sh"
see_words() { grep -q 'last words' "$LOG" && : > "$SEEN"; }
(
    trap 'verification_exec_stop see_words; exit 1' TERM
    verification_exec 120 64 "$LOG" "$BIN/words.sh"
) &
CALLER=$!
i=0
while ! grep -q up "$LOG" 2>/dev/null && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
kill -TERM "$CALLER" 2>/dev/null
wait "$CALLER"
if [ -e "$SEEN" ]; then pass "a stop given a function lets it read what the command wrote as it stopped"
else fail "the stop's function never saw the command's last words: [$(cat "$LOG")]"; fi

echo "--- the failure lines of a stopped command"
ESC=$(printf '\033')
# One line per form, then lines that only look like one.
FORMS="FAIL: case b
  FAIL case b
FAIL
${ESC}[31mFAIL${ESC}[0m: colored
not ok 3 - case
--- FAIL: TestTop (0.00s)
    --- FAIL: TestTop/sub (0.00s)
FAIL	example.com/pkg	0.01s
{\"Time\":\"t\",\"Action\":\"fail\",\"Package\":\"p\",\"Test\":\"TestTop\"}
{\"Action\":\"output\",\"Output\":\"    --- FAIL: TestTop/sub (0.00s)\"}
test early ... FAILED
test early ... ${ESC}[31mFAILED${ESC}[0m
test result: FAILED. 1 passed; 1 failed
error: test failed, to rerun pass \`--lib\`
error: could not compile \`x\` (lib) due to 1 previous error
::error title=a_test.sh::a_test.sh exited 1"
OTHERS="ok 3 - not ok is only mentioned
0 failed
FAILED_COUNT=0
FAILURES: none
no test FAILED yet
PASS: FAIL lines are found
--- PASS: TestTop (0.00s)
{\"Action\":\"pass\",\"Test\":\"TestFail\"}
test early ... ok
test result: ok. 2 passed; 0 failed
error: something else
::error::no title"
wrong=""
while IFS= read -r line; do
    printf '%s\n' "$line" > "$WORKDIR/line.log"
    [ "$(vl_failure_lines "$WORKDIR/line.log")" = "$line" ] || wrong="$wrong [$line]"
done <<EOF
$FORMS
EOF
if [ -z "$wrong" ]; then pass "every form of failure line is found"
else fail "failure lines not found:$wrong"; fi
printf '%s\n' "$OTHERS" > "$WORKDIR/line.log"
got=$(vl_failure_lines "$WORKDIR/line.log")
if [ -z "$got" ]; then pass "a line that only mentions a failure isn't one"
else fail "taken for failure lines: [$got]"; fi
got=$( . "$SCRIPT_DIR/../../../scripts/lib/suite-run.sh" && printf '%s' "$SUITE_RUN_FAILURE_RE")
if [ -n "$got" ] && [ "$got" = "$VL_FAILURE_RE" ]; then pass "the suite runners' pattern is the same"
else fail "SUITE_RUN_FAILURE_RE in scripts/lib/suite-run.sh differs from VL_FAILURE_RE"; fi
got=$( . "$SCRIPT_DIR/../../../scripts/lib/suite-run.sh" && printf '%s' "$SUITE_RUN_FAILED_BEFORE_STOP_RE")
if [ -n "$got" ] && [ "$got" = "$VL_FAILED_BEFORE_STOP_RE" ]; then pass "the pattern for a runner's report at a stop is the same"
else fail "SUITE_RUN_FAILED_BEFORE_STOP_RE in scripts/lib/suite-run.sh differs from VL_FAILED_BEFORE_STOP_RE"; fi

echo "--- execution: the program a row names"
ROOTDIR="$WORKDIR/root"
mkdir -p "$ROOTDIR/tools" "$WORKDIR/path"
printf '#!/bin/sh\n' > "$ROOTDIR/tools/run.sh"; chmod +x "$ROOTDIR/tools/run.sh"
printf '#!/bin/sh\n' > "$ROOTDIR/tools/plain.sh"
printf '#!/bin/sh\n' > "$WORKDIR/path/vl-test-tool"; chmod +x "$WORKDIR/path/vl-test-tool"
# resolves <label> <program> <wanted path>
resolves() {
    local got rc
    got=$(PATH="$WORKDIR/path:$PATH" verification_exec_resolve "$ROOTDIR" "$2")
    rc=$?
    if [ "$rc" -eq 0 ] && [ "$got" = "$3" ]; then pass "resolves $1"
    else fail "$1: rc $rc, [$got], wanted [$3]"; fi
}
# unresolved <label> <program>
unresolved() {
    local got rc
    got=$(PATH="$WORKDIR/path:$PATH" verification_exec_resolve "$ROOTDIR" "$2")
    rc=$?
    if [ "$rc" -eq 1 ] && [ -z "$got" ]; then pass "does not resolve $1"
    else fail "$1: rc $rc, [$got], wanted a refusal"; fi
}
resolves "a path with a slash under the root" tools/run.sh "$ROOTDIR/tools/run.sh"
resolves "an absolute path as it is" "$BIN/args.sh" "$BIN/args.sh"
resolves "a bare name through PATH" vl-test-tool "$WORKDIR/path/vl-test-tool"
unresolved "a file that is not executable" tools/plain.sh
unresolved "a directory" tools
unresolved "a path that does not exist" tools/absent.sh
unresolved "a bare name not on PATH" vl-test-no-such-tool

echo "--- no session, no koto, no repository"
# An empty directory outside any git repository, a HOME with nothing in it,
# and a koto that records every call: the library loads and validates a map,
# selects on it and runs a command there, and leaves no file and no call.
BARE="$WORKDIR/bare"
BARE_HOME="$WORKDIR/bare-home"
STUBS="$WORKDIR/stubs"
mkdir -p "$BARE" "$BARE_HOME" "$STUBS"
cat > "$STUBS/koto" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$WORKDIR/koto.calls"
exit 0
EOF
chmod +x "$STUBS/koto"
if (cd "$BARE" && GIT_CEILING_DIRECTORIES="$WORKDIR" git rev-parse --show-toplevel >/dev/null 2>&1); then
    fail "the bare directory is inside a git repository, so the case shows nothing"
else
    pass "the bare directory is outside any git repository"
fi
# shellcheck disable=SC2016 # the script is the inner shell's, read as written
OUT=$(cd "$BARE" && env -i PATH="$STUBS:$PATH" HOME="$BARE_HOME" GIT_CEILING_DIRECTORIES="$WORKDIR" \
    bash --norc -uc '
        . "$1" || exit 90
        map=$(verification_map_load "$2") || exit 91
        sel=$(verification_map_select "$map" "[\"src/a.c\"]") || exit 92
        printf "%s\n" "$sel" | jq -r ".invocations[0].check"
        verification_exec 30 64 "$3" "$4" one || exit 93
        cat "$3"
    ' _ "$LIB" "$MAPS/good.json" "$WORKDIR/bare.log" "$BIN/args.sh" 2>"$WORKDIR/bare.err" </dev/null)
RC=$?
WANT="unit
count=1
[one]"
if [ "$RC" -eq 0 ] && [ "$OUT" = "$WANT" ] && [ ! -s "$WORKDIR/bare.err" ]; then
    pass "the library loads, validates, selects and runs with no repository and no session"
else
    fail "in the bare directory: rc $RC, out [$OUT], stderr [$(cat "$WORKDIR/bare.err")]"
fi
if [ -z "$(ls -A "$BARE")" ] && [ -z "$(ls -A "$BARE_HOME")" ]; then
    pass "it writes no session directory and no result file"
else
    fail "it left files: [$(ls -A "$BARE")] [$(ls -A "$BARE_HOME")]"
fi
if [ ! -e "$WORKDIR/koto.calls" ]; then pass "it makes no koto call"
else fail "it called koto: $(cat "$WORKDIR/koto.calls")"; fi

echo "--- the supervisor reads the map and runs commands through the library"
SUP="$SCRIPT_DIR/run-verification.sh"

# The supervisor finds the library beside itself. A plugin root that links the
# supervisor alone has none, and there it is read from beside the file the
# link names, by an absolute link or a relative one. A root holding a copy of
# the supervisor and no library has nowhere to read it from, and says so.
# No arguments: the supervisor prints its usage and exits 2 once it has
# loaded what it sources, so anything else on stderr is a failed load.
# stand_in <dir>: a plugin scripts directory with the one other file the
# supervisor sources before the library.
stand_in() {
    mkdir -p "$1" && ln -s "$SCRIPT_DIR/verification-eligibility.sh" "$1/verification-eligibility.sh"
}
# loads <label> <supervisor path>
loads() {
    local err rc
    err=$("$2" 2>&1 >/dev/null)
    rc=$?
    case "$rc:$err" in
        2:*verification-lib*) fail "$1: rc $rc, stderr [$err]" ;;
        2:"Usage: run-verification.sh"*) pass "the supervisor loads the library $1" ;;
        *) fail "$1: rc $rc, stderr [$err]" ;;
    esac
}
loads "from beside itself" "$SUP"
stand_in "$WORKDIR/linked"
ln -s "$SUP" "$WORKDIR/linked/run-verification.sh"
loads "through an absolute link, in a root that has none" "$WORKDIR/linked/run-verification.sh"
# A relative link is resolved from the directory the link is in. The work
# directory may sit on another volume than the checkout, where no relative
# path reaches it, so this root links to a second root that holds the library.
stand_in "$WORKDIR/real"
ln -s "$SUP" "$WORKDIR/real/run-verification.sh"
ln -s "$LIB" "$WORKDIR/real/verification-lib.sh"
stand_in "$WORKDIR/relative"
ln -s ../real/run-verification.sh "$WORKDIR/relative/run-verification.sh"
loads "through a relative link" "$WORKDIR/relative/run-verification.sh"
stand_in "$WORKDIR/copied"
cp "$SUP" "$WORKDIR/copied/run-verification.sh"
ERR=$("$WORKDIR/copied/run-verification.sh" 2>&1 >/dev/null)
RC=$?
case "$RC:$ERR" in
    2:*"run-verification: cannot load verification-lib.sh"*)
        pass "a copied supervisor with no library beside it stops, saying so" ;;
    *) fail "a copied supervisor with no library: rc $RC, stderr [$ERR]" ;;
esac

if grep -q '^\. "\$LIB_DIR/verification-lib.sh" ||' "$SUP"; then
    pass "run-verification.sh sources verification-lib.sh"
else
    fail "run-verification.sh does not source verification-lib.sh"
fi
if grep -qF 'shirabe-verification-map/v1' "$LIB" && ! grep -qF 'shirabe-verification-map/v' "$SUP"; then
    pass "the map's validation program is in the library alone"
else
    fail "the map's schema check is not in the library alone"
fi
if grep -q 'set -m' "$LIB" && ! grep -qE 'kill "-\$1" -- "-\$2"|ps -A -o pgid=' "$SUP"; then
    pass "the process-group execution is in the library alone"
else
    fail "run-verification.sh still holds process-group execution code"
fi

echo
echo "verification-lib_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" = 0 ]
