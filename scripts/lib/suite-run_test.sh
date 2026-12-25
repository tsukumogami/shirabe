#!/usr/bin/env bash
# suite-run_test.sh -- scripts/lib/suite-run.sh and the two forms of
# scripts/run-suites.sh that run through it.
#
# Every suite here is a fixture: a one-line command in a list written to a
# scratch directory. The runner under test is a copy of run-suites.sh and the
# library in a throwaway git repository, because `--list` runs its commands
# from the repository root the runner sits in and path skipping reads that
# repository's history. None of this repository's own suites run.
#
# A developer or a CI job may have the runner's variables set in the
# environment that launches this test. Every run below starts from none of
# them; a case that wants one names it.
#
# Usage: bash scripts/lib/suite-run_test.sh
set -uo pipefail
unset SUITE_JOBS SUITE_BASE SUITE_EVENT SUITE_READY SUITE_SLICE SUITE_SLICE_COSTS CI
unset GITHUB_STEP_SUMMARY GITHUB_ACTIONS

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPTS=$(cd "$HERE/.." && pwd)
REPO=$(cd "$SCRIPTS/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/suite-run-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
# The detail is indented, so a workflow command a fixture printed is never at
# the start of a line of this test's own output.
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$1"; printf '%s\n' "${2-}" | sed 's/^/     /'; }

# The fixture repository: the runner, the library and the selector, committed.
FIX="$T/repo"
mkdir -p "$FIX/scripts/lib" "$FIX/scripts/ci" "$FIX/docs" "$FIX/src"
cp "$SCRIPTS/run-suites.sh" "$FIX/scripts/"
cp "$HERE/suite-run.sh" "$HERE/suite-slice.sh" "$HERE/suite-skip.sh" "$FIX/scripts/lib/"
RUNNER="$FIX/scripts/run-suites.sh"
LIST="$FIX/scripts/ci/t.list"
MARKS="$T/marks"
EVENTS="$T/events"
mkdir -p "$MARKS"
g() { git -C "$FIX" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }

# run_list [VAR=value]...: the runner on $LIST, with only the named variables
# of its environment; output in $T/out, exit status in $RC.
run_list() {
    rm -f "$MARKS"/* "$EVENTS"
    : > "$EVENTS"
    env "$@" bash "$RUNNER" --list "$LIST" >"$T/out" 2>&1
    RC=$?
}
marks() { (cd "$MARKS" && ls | LC_ALL=C sort | tr '\n' ' '); }
# rows <file>: the table's body rows, `name result seconds` per line.
rows() {
    awk -F'|' '/^\| / && $2 !~ /^ suite $/ { gsub(/^ +| +$/, "", $2); gsub(/^ +| +$/, "", $3); gsub(/^ +| +$/, "", $4); print $2 "\t" $3 "\t" $4 }' "$1"
}
# result <name>: that suite's result in the table of $T/out.
result() { rows "$T/out" | awk -F'\t' -v n="$1" '$1 == n { print $2 }'; }
# entries: how many entries $LIST holds.
entries() { awk '!/^[[:space:]]*(#|$)/' "$LIST" | wc -l | tr -d ' '; }

echo "== the library is sourced, never run =="
bash "$HERE/suite-run.sh" >"$T/out" 2>&1
RC=$?
if [ $RC -eq 2 ] && grep -q 'source it' "$T/out"; then
    ok "running the library exits 2 and says to source it"
else
    bad "running the library exits 2 and says to source it" "exit $RC; $(cat "$T/out")"
fi
missing=""
for r in scripts/run-suites.sh skills/coordinate/scripts/run-tests.sh scripts/check-skill.sh scripts/check-bash-floor.sh; do
    grep -Eq '^[[:space:]]*\. "[^"]*lib/suite-run\.sh"$' "$REPO/$r" || missing="$missing $r"
    grep -Eq '(bash|sh|exec)[[:space:]]+[^#]*suite-run\.sh' "$REPO/$r" && missing="$missing $r(runs it)"
done
if [ -z "$missing" ]; then
    ok "the four runners source the library and none runs it"
else
    bad "the four runners source the library and none runs it" "$missing"
fi
# Sourced under the strictest caller's options, it changes none and fails
# nothing.
if out=$(bash -c 'set -euo pipefail; . "$1"; case $- in *e*u*|*u*e*) echo kept ;; esac' _ "$HERE/suite-run.sh" 2>&1) && [ "$out" = kept ]; then
    ok "sourcing under set -euo pipefail succeeds and leaves the options"
else
    bad "sourcing under set -euo pipefail succeeds and leaves the options" "$out"
fi

echo "== SUITE_JOBS: concurrency and whole output =="
# Each suite prints five lines slowly. p1 and p2 each mark themselves started
# and then wait for the other's mark, so they pass only when they really run
# at once: one after the other, the first would time out and exit 9.
: > "$LIST"
for n in p1 p2 p3 p4 p5 p6; do
    wait_for=""
    [ "$n" = p1 ] && wait_for=p2
    [ "$n" = p2 ] && wait_for=p1
    printf '%s | pr | * | - | echo "start %s" >> "%s"; touch "%s/%s.started"; w="%s"; i=0; while [ -n "$w" ] && [ ! -e "%s/$w.started" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done; if [ -n "$w" ] && [ ! -e "%s/$w.started" ]; then echo "never saw $w"; exit 9; fi; for i in 1 2 3 4 5; do echo "%s line $i"; sleep 0.05; done; echo "end %s" >> "%s"\n' \
        "$n" "$n" "$EVENTS" "$MARKS" "$n" "$wait_for" "$MARKS" "$MARKS" "$n" "$n" "$EVENTS" >> "$LIST"
done
# max_running: the most suites running at once, from the start and end events.
max_running() { awk '$1 == "start" { n++; if (n > m) m = n } $1 == "end" { n-- } END { print m + 0 }' "$EVENTS"; }
# groups_whole: every group holds its own suite's five lines and nothing else.
groups_whole() {
    awk '
        /^::group::/ { if (in_g) bad = 1; in_g = 1; name = substr($0, 10); seen++; lines = 0; next }
        /^::endgroup::$/ { if (!in_g || lines != 5) bad = 1; in_g = 0; next }
        in_g { if ($0 !~ ("^" name " line [1-5]$")) bad = 1; lines++ }
        END { exit (bad || in_g || seen != 6) ? 1 : 0 }' "$T/out"
}
run_list SUITE_JOBS=4
if [ $RC -eq 0 ] && groups_whole; then
    ok "SUITE_JOBS=4: each suite's output is whole, in its own group, with no other suite's line"
else
    bad "SUITE_JOBS=4: each suite's output is whole, in its own group, with no other suite's line" "exit $RC; $(cat "$T/out")"
fi
m=$(max_running)
if [ $RC -eq 0 ] && [ "$m" -ge 2 ] && [ "$m" -le 4 ]; then
    ok "SUITE_JOBS=4: suites run at once (p1 and p2 each saw the other start), never more than 4"
else
    bad "SUITE_JOBS=4: suites run at once (p1 and p2 each saw the other start), never more than 4" "exit $RC; max running $m; $(cat "$EVENTS")"
fi
run_list SUITE_JOBS=2
m=$(max_running)
if [ "$m" -eq 2 ]; then
    ok "SUITE_JOBS=2 never runs more than 2 at once"
else
    bad "SUITE_JOBS=2 never runs more than 2 at once" "max running $m"
fi
# One at a time in file order, with suites that don't wait on each other.
: > "$LIST"
for n in s1 s2 s3 s4; do
    printf '%s | pr | * | - | echo "start %s" >> "%s"; echo "%s ran"; echo "end %s" >> "%s"\n' "$n" "$n" "$EVENTS" "$n" "$n" "$EVENTS" >> "$LIST"
done
run_list
order=$(grep '^::group::' "$T/out" | sed 's/^::group:://' | tr '\n' ' ')
if [ $RC -eq 0 ] && [ "$order" = "s1 s2 s3 s4 " ] && [ "$(max_running)" -eq 1 ] &&
    [ "$(tr '\n' ' ' < "$EVENTS")" = "start s1 end s1 start s2 end s2 start s3 end s3 start s4 end s4 " ]; then
    ok "SUITE_JOBS unset runs one suite at a time in file order"
else
    bad "SUITE_JOBS unset runs one suite at a time in file order" "exit $RC; order: $order; $(cat "$EVENTS")"
fi
for j in 0 x 1.5 -2; do
    run_list SUITE_JOBS=$j
    [ $RC -eq 2 ] || { bad "SUITE_JOBS=$j is refused with exit 2" "exit $RC"; continue; }
    ok "SUITE_JOBS=$j is refused with exit 2"
done

echo "== failures =="
cat > "$LIST" <<EOF
f1 | pr | * | - | echo "f1 case failed"; exit 3
f2 | pr | * | - | echo "f2 case failed"; exit 7
good | pr | * | - | echo "good ran"; touch "$MARKS/good"
EOF
run_list SUITE_JOBS=2
e1=$(grep -c '^::error title=f1::' "$T/out")
e2=$(grep -c '^::error title=f2::' "$T/out")
eall=$(grep -c '^::error ' "$T/out")
if [ $RC -eq 1 ] && [ "$e1" = 1 ] && [ "$e2" = 1 ] && [ "$eall" = 2 ] &&
    grep -q '^::error title=f1::f1 exited 3$' "$T/out" && grep -q '^::error title=f2::f2 exited 7$' "$T/out"; then
    ok "two failing suites exit 1 with exactly one annotation each, naming the suite and its exit code"
else
    bad "two failing suites exit 1 with exactly one annotation each, naming the suite and its exit code" "exit $RC; $(cat "$T/out")"
fi
if [ -e "$MARKS/good" ] && [ "$(result good)" = passed ] && [ "$(result f1)" = failed ] && [ "$(result f2)" = failed ]; then
    ok "the suite listed after the failures still runs and is reported passed"
else
    bad "the suite listed after the failures still runs and is reported passed" "$(cat "$T/out")"
fi
if grep -q '^run-suites: failed: f1 f2$' "$T/out"; then
    ok "the run's last lines name the failed suites in list order"
else
    bad "the run's last lines name the failed suites in list order" "$(cat "$T/out")"
fi
cat > "$LIST" <<EOF
quiet | pr | * | - | suite-run-test-no-such-command --check; echo "all cases passed"
loud | pr | * | - | echo "a case failed"; exit 5
fine | pr | * | - | echo fine
EOF
run_list
if [ $RC -eq 1 ] && [ "$(result quiet)" = failed ] &&
    grep -q '^::error title=quiet::quiet exited 0; its output says "command not found"$' "$T/out" &&
    grep -q '^    .*suite-run-test-no-such-command: command not found' "$T/out"; then
    ok "a suite whose output says command not found fails though it exited 0"
else
    bad "a suite whose output says command not found fails though it exited 0" "exit $RC; $(cat "$T/out")"
fi
if [ "$(result loud)" = failed ] && [ "$(result fine)" = passed ] && [ "$(grep -c '^::error ' "$T/out")" = 2 ]; then
    ok "a suite that exits non-zero without that line fails too, and a clean one passes"
else
    bad "a suite that exits non-zero without that line fails too, and a clean one passes" "$(cat "$T/out")"
fi
# A log with no final newline must not swallow the group's end marker.
printf 'bare | pr | * | - | printf "no newline"\n' > "$LIST"
run_list
if [ $RC -eq 0 ] && grep -q '^::endgroup::$' "$T/out" && grep -q '^no newline$' "$T/out"; then
    ok "output without a final newline still ends its group on a line of its own"
else
    bad "output without a final newline still ends its group on a line of its own" "$(cat "$T/out")"
fi
# A list's command may hold `|`, and a pipeline exits as its last command
# does unless pipefail is on: a failed suite piped into `cat` or `tee` would
# be reported as passed.
cat > "$LIST" <<EOF
piped | pr | * | - | (echo "a case failed"; exit 3) | cat
clean | pr | * | - | echo "every case passed" | cat
EOF
run_list
if [ $RC -eq 1 ] && [ "$(result piped)" = failed ] && grep -q '^::error title=piped::piped exited 3$' "$T/out" &&
    [ "$(result clean)" = passed ] && [ "$(grep -c '^::error ' "$T/out")" = 1 ]; then
    ok "a list command that pipes a failing suite into another command fails, with the suite's exit code, and a passing pipeline passes"
else
    bad "a list command that pipes a failing suite into another command fails, with the suite's exit code, and a passing pipeline passes" "exit $RC; $(cat "$T/out")"
fi

echo "== start and end lines =="
# events: the start and end lines of $T/out, without the label and the time.
events() { sed -n -E 's/^run-suites: [0-9]{2}:[0-9]{2}:[0-9]{2}Z (start|end) /\1 /p' "$T/out"; }
cat > "$LIST" <<EOF
one | pr | * | - | echo "one ran"
two | pr | * | - | echo "two ran"; exit 3
last | pr | * | alone | echo "last ran"
EOF
run_list
got=$(events | sed 's/ in [0-9][0-9]* s;/ in N s;/')
want='start one; running: one
end one, passed in N s; running: none
start two; running: two
end two, failed in N s; running: none
start last; running: last
end last, passed in N s; running: none'
if [ $RC -eq 1 ] && [ "$got" = "$want" ]; then
    ok "each suite's start and end are printed with the time, its result, its seconds and what is still running"
else
    bad "each suite's start and end are printed with the time, its result, its seconds and what is still running" "exit $RC; $(cat "$T/out")"
fi
# `held` ends only once the end line of `quick` is in the log: the lines come
# as things happen, not when the run is over.
cat > "$LIST" <<EOF
held | pr | * | - | i=0; while ! grep -q ' end quick,' "$T/out" && [ \$i -lt 100 ]; do sleep 0.1; i=\$((i + 1)); done; [ \$i -lt 100 ]
quick | pr | * | - | echo "quick ran"
EOF
run_list SUITE_JOBS=2
if [ $RC -eq 0 ] && events | grep '^start quick; running: held, quick$' >/dev/null &&
    events | grep '^end quick, passed in [0-9]* s; running: held$' >/dev/null; then
    ok "a suite's end is printed while another still runs, and names that one"
else
    bad "a suite's end is printed while another still runs, and names that one" "exit $RC; $(cat "$T/out")"
fi
# check-skill.sh looks for a nested runner's failures with these two
# functions. A suite named like a failure is the hard case.
cat > "$LIST" <<EOF
FAIL | pr | * | - | echo "ran"
not-ok | pr | * | - | echo "ran"; exit 1
EOF
run_list
events_only=$(grep '; running: ' "$T/out")
printf '%s\n' "$events_only" > "$T/events-only"
found=$(. "$HERE/suite-run.sh"; suite_run_failure_lines "$T/events-only"; ! suite_run_failed_before_stop "$T/events-only" || echo "failed before a stop")
if [ "$(printf '%s\n' "$events_only" | wc -l | tr -d ' ')" = 4 ] && [ -z "$found" ]; then
    ok "no start or end line reads as a suite's failure"
else
    bad "no start or end line reads as a suite's failure" "$found; $(cat "$T/out")"
fi

echo "== a stopped run =="
# A job that hits its time limit, or is cancelled, stops the runner with TERM.
# The run still writes its table: the suite that ended keeps its result, and
# the one that was running and the one that had not started are `not run`.
# The running suite is stopped with the runner.
cat > "$LIST" <<EOF
ended | pr | * | - | echo "ended ran"
running | pr | * | - | echo \$\$ > "$MARKS/running.pid"; sleep 30; echo "running ended"
waiting | pr | * | - | echo "waiting ran"; touch "$MARKS/waiting"
EOF
rm -f "$MARKS"/* "$T/stopped.md"
env GITHUB_STEP_SUMMARY="$T/stopped.md" bash "$RUNNER" --list "$LIST" >"$T/out" 2>&1 &
runner=$!
i=0
while [ ! -s "$MARKS/running.pid" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
kill -TERM "$runner" 2>/dev/null
wait "$runner"
RC=$?
got=""
[ ! -f "$T/stopped.md" ] || got=$(rows "$T/stopped.md" | cut -f1,2 | tr '\t\n' ' ,')
if [ -s "$MARKS/running.pid" ] && [ $RC -eq 143 ] && [ "$got" = "ended passed,running not run,waiting not run," ] &&
    [ ! -e "$MARKS/waiting" ] && ! grep -q 'running ended' "$T/out"; then
    ok "a runner stopped by TERM exits 143 and still writes the table: the ended suite passed, the running and the waiting ones not run"
else
    bad "a runner stopped by TERM exits 143 and still writes the table: the ended suite passed, the running and the waiting ones not run" "exit $RC; table: $got; $(cat "$T/out")"
fi
# What a job cut off at its limit leaves is the log up to that moment, so its
# last start or end line has to name the suite that was still running.
last=$(events | tail -n 1)
if [ "$last" = "start running; running: running" ]; then
    ok "the last start or end line of a stopped run names the suite that was running"
else
    bad "the last start or end line of a stopped run names the suite that was running" "last: $last; $(cat "$T/out")"
fi
i=0
pid=$(cat "$MARKS/running.pid" 2>/dev/null)
while [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ $i -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
    ok "the suite that was running is stopped with the runner"
else
    bad "the suite that was running is stopped with the runner" "pid ${pid:-none} is still there"
    [ -z "$pid" ] || kill -KILL "$pid" 2>/dev/null
fi

# A running suite that had already failed is failed, in the table and in the
# output, which is all that is left of its log. An inner runner's suite counts
# too, though the outer runner hears of it only as the inner one stops.
cat > "$T/inner.list" <<EOF
inner | pr | * | - | echo "not ok 3 - inner case"; touch "$MARKS/inner"; sleep 30
EOF
cat > "$LIST" <<EOF
broken | pr | * | - | echo "ok 1"; echo "FAIL: case two"; touch "$MARKS/broken"; sleep 30
nested | pr | * | - | bash "$RUNNER" --list "$T/inner.list"
clean | pr | * | - | echo "0 failed"; touch "$MARKS/clean"; sleep 30
EOF
for name in broken nested clean; do
    case "$name" in nested) mark=inner ;; *) mark=$name ;; esac
    rm -f "$MARKS"/* "$T/stopped.md"
    env GITHUB_STEP_SUMMARY="$T/stopped.md" bash "$RUNNER" --list "$LIST" --only "$name" >"$T/out" 2>&1 &
    runner=$!
    i=0
    while [ ! -e "$MARKS/$mark" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
    kill -TERM "$runner" 2>/dev/null
    wait "$runner"
    got=$(rows "$T/stopped.md" | awk -F'\t' -v n="$name" '$1 == n { print $2 }' | tail -1)
    said=$(grep -c "^FAIL: $name (still running; had failed before the stop)\$" "$T/out")
    case "$name" in
        broken) want=failed; count=1; line='FAIL: case two' ;;
        nested) want=failed; count=1; line='not ok 3 - inner case' ;;
        clean) want="not run"; count=0; line="" ;;
    esac
    if [ "$got" = "$want" ] && [ "$said" = "$count" ] && { [ -z "$line" ] || grep -q "^ .*$line" "$T/out"; }; then
        ok "stopped while $name was running: $want"
    else
        bad "stopped while $name was running: $want" "table: $got; $(cat "$T/out")"
    fi
done

echo "== the summary table =="
cat > "$LIST" <<EOF
# a comment

t-pass | pr | * | - | echo pass
t-fail | pr | * | - | exit 1
t-draft | pr | * | ready-only | echo draft
t-last | pr | * | - | echo last
EOF
rm -f "$T/summary.md"
run_list GITHUB_STEP_SUMMARY="$T/summary.md"
n=$(rows "$T/summary.md" | wc -l | tr -d ' ')
hdr=$(grep -c '^| suite | result | seconds | disabled |$' "$T/summary.md")
odd=$(rows "$T/summary.md" | awk -F'\t' '$2 != "passed" && $2 != "failed" && $2 != "skipped" && $2 != "not run"' | wc -l | tr -d ' ')
if [ "$hdr" = 1 ] && [ "$n" = "$(entries)" ] && [ "$odd" = 0 ]; then
    ok "GITHUB_STEP_SUMMARY gets one table with a row for each of the list's $(entries) entries, each a known result"
else
    bad "GITHUB_STEP_SUMMARY gets one table with a row for each of the list's entries, each a known result" "headers $hdr, rows $n of $(entries), unknown results $odd; $(cat "$T/summary.md")"
fi
got=$(rows "$T/summary.md" | cut -f1,2 | tr '\t\n' '= ')
if [ "$got" = "t-pass=passed t-fail=failed t-draft=skipped t-last=passed " ] &&
    [ "$(rows "$T/summary.md" | awk -F'\t' '$2 != "skipped" && $3 !~ /^[0-9]+$/' | wc -l | tr -d ' ')" = 0 ]; then
    ok "the rows are in list order, with whole seconds for each suite that ran"
else
    bad "the rows are in list order, with whole seconds for each suite that ran" "$got; $(cat "$T/summary.md")"
fi
if ! grep -q '^| suite ' "$T/out"; then
    ok "with a step summary file the table is not printed as well"
else
    bad "with a step summary file the table is not printed as well" "$(cat "$T/out")"
fi
run_list
n=$(rows "$T/out" | wc -l | tr -d ' ')
if [ "$(grep -c '^| suite | result | seconds | disabled |$' "$T/out")" = 1 ] && [ "$n" = "$(entries)" ]; then
    ok "with GITHUB_STEP_SUMMARY unset the same table is printed"
else
    bad "with GITHUB_STEP_SUMMARY unset the same table is printed" "$(cat "$T/out")"
fi
# The row count check above has to be able to fail: a table short one row
# does not match the list.
rows "$T/out" | sed '$d' > "$T/short"
if [ "$(wc -l < "$T/short" | tr -d ' ')" != "$(entries)" ]; then
    ok "a table missing a row does not match the list's entry count"
else
    bad "a table missing a row does not match the list's entry count" ""
fi
# A suite never sees the runner's own variables.
printf 'sees | pr | * | - | echo "child jobs=${SUITE_JOBS:-none} base=${SUITE_BASE:-none} event=${SUITE_EVENT:-none} ready=${SUITE_READY:-none} summary=${GITHUB_STEP_SUMMARY:-none} slice=${SUITE_SLICE:-none}"\n' > "$LIST"
run_list SUITE_JOBS=2 SUITE_EVENT=pr SUITE_READY=1 SUITE_SLICE=1/1 GITHUB_STEP_SUMMARY="$T/summary2.md"
if grep -q '^child jobs=none base=none event=none ready=none summary=none slice=none$' "$T/out"; then
    ok "a suite runs with the runner's variables and the step summary unset"
else
    bad "a suite runs with the runner's variables and the step summary unset" "$(cat "$T/out")"
fi
# The writer the runners with their own launchers call.
printf 'a/b_test.sh\tpassed\t3\nodd|name\tfailed\t0\nc\tnot run\t\n' > "$T/rows.tsv"
out=$(bash -c 'set -euo pipefail; . "$1"; suite_run_write_table "$2"' _ "$HERE/suite-run.sh" "$T/rows.tsv" 2>&1)
if [ "$(printf '%s\n' "$out" | grep -c '^| ')" = 4 ] &&
    grep -Fxq '| a/b_test.sh | passed | 3 | - |' <<<"$out" &&
    grep -Fxq '| odd\|name | failed | 0 | - |' <<<"$out" &&
    grep -Fxq '| c | not run | - | - |' <<<"$out"; then
    ok "suite_run_write_table writes the table from rows, under set -e, escaping a | in a name"
else
    bad "suite_run_write_table writes the table from rows, under set -e, escaping a | in a name" "$out"
fi

echo "== what a suite starts with =="
# A suite has to start as it would run by hand: SIGINT and SIGQUIT at their
# defaults, since a process that starts with a signal ignored can't trap it,
# and in the runner's process group, which is what a caller that stops or
# counts the whole group reaches. A bash without job control ignores both
# signals in a background command, and bash 3.2 and 5.3 pass the ignores on to
# what that command starts, so these cases are the ones that fail there when
# the runner starts a suite that way. The suite signals a child, not itself,
# so it lives to report: 130 and 131 are a child killed by SIGINT and by
# SIGQUIT, and `ignored` is a child the signal left running. The child is a
# `sleep`, because a bash ignores SIGQUIT whatever it started with, and it is
# started under `set -m`, which hands it the suite's own dispositions, and
# signalled only once `ps` shows the sleep in place of the forked shell. The
# suite's stdin is empty whatever the runner's holds.
#
# Every other disposition has to reach the suite as the runner has it, so the
# suite reports two more signals, SIGPIPE and SIGXFSZ, and every case runs
# from two parents: one with both at their defaults and one with both
# ignored, which is how a hosted CI step starts (SIGPIPE ignored). Those two
# are the ones a python3 sets to ignore for itself when it starts, whatever
# it was handed, which is why python3 is not a way the library resets a
# signal: the last case here holds it to that.
mkdir -p "$T/suites"
cat > "$T/suites/starts.sh" <<'EOF'
#!/usr/bin/env bash
ulimit -c 0 2>/dev/null
sent() {
    local p i=0
    set -m
    sleep 30 &
    p=$!
    set +m
    while [ $i -lt 50 ]; do
        case "$(ps -o comm= -p "$p" 2>/dev/null)" in *sleep*) break ;; esac
        sleep 0.1
        i=$((i + 1))
    done
    kill -"$1" "$p"
    i=0
    while kill -0 "$p" 2>/dev/null && [ $i -lt 15 ]; do sleep 0.1; i=$((i + 1)); done
    if kill -0 "$p" 2>/dev/null; then
        kill -KILL "$p"
        wait "$p" 2>/dev/null
        echo "$2=ignored"
    else
        wait "$p" 2>/dev/null
        echo "$2=$?"
    fi
}
sent INT int
sent QUIT quit
sent PIPE pipe
sent XFSZ xfsz
echo "pgid=$(ps -o pgid= -p $$ | tr -d ' ')"
if IFS= read -r line; then echo "stdin=$line"; else echo "stdin=eof"; fi
EOF
printf 'starts | pr | * | - | bash "%s"\n' "$T/suites/starts.sh" > "$LIST"
own_group=$(ps -o pgid= -p $$ | tr -d ' ')
# two <file>: the SIGPIPE and SIGXFSZ lines of a suite's report, on one line.
two() { grep -E '^(pipe|xfsz)=' "$1" | tr '\n' ' '; }

# The two parents. from_ignoring runs a command with SIGPIPE and SIGXFSZ
# ignored. from_default runs it with both at their defaults: as this test has
# them, or, when this test was itself started with one ignored (a hosted CI
# step), through a program that puts them back, since a bash can't.
from_ignoring() { bash -c 'trap "" PIPE XFSZ; exec "$@"' _ "$@"; }
bash "$T/suites/starts.sh" </dev/null >"$T/own" 2>/dev/null
DEFAULT_VIA=""
case "$(two "$T/own")" in
    *ignored*)
        if env --default-signal=PIPE,XFSZ true >/dev/null 2>&1; then
            DEFAULT_VIA="env"
        elif perl -e 'exit 0' >/dev/null 2>&1; then
            DEFAULT_VIA="perl"
        else
            DEFAULT_VIA="none"
        fi
        ;;
esac
from_default() {
    case "$DEFAULT_VIA" in
        env) env --default-signal=PIPE,XFSZ "$@" ;;
        perl) perl -e '$SIG{PIPE} = $SIG{XFSZ} = "DEFAULT"; exec { $ARGV[0] } @ARGV; exit 127' -- "$@" ;;
        *) "$@" ;;
    esac
}

# starts_case <label> <parent> [VAR=value...] <command>...: the runner, from
# that parent, in this test's process group with a line on its stdin, and what
# the suite saw. $want is what it has to have seen.
starts_case() {
    local label=$1 parent=$2 got
    shift 2
    "$parent" env "$@" >"$T/out" 2>&1 <<<"a line on the runner's stdin"
    RC=$?
    got=$(grep -E '^(int|quit|pipe|xfsz|pgid|stdin)=' "$T/out" | tr '\n' ' ')
    if [ $RC -eq 0 ] && [ "$got" = "$want" ]; then
        ok "$label: a suite's child sent SIGINT exits 130 and one sent SIGQUIT exits 131, with SIGPIPE and SIGXFSZ as the runner has them, in the runner's process group, with an empty stdin"
    else
        bad "$label: a suite's child sent SIGINT exits 130 and one sent SIGQUIT exits 131, with SIGPIPE and SIGXFSZ as the runner has them, in the runner's process group, with an empty stdin" "exit $RC; want $want; got $got; $(cat "$T/out")"
    fi
}
for parent in from_default from_ignoring; do
    if [ "$parent" = from_default ]; then
        pname="SIGPIPE and SIGXFSZ at their defaults"
        if [ "$DEFAULT_VIA" = none ]; then
            echo "     (this test started with one of them ignored and no program here puts it back: that parent is not run)"
            continue
        fi
    else
        pname="SIGPIPE and SIGXFSZ ignored"
    fi
    # What a direct run from this parent has for the two signals. It also
    # shows the parent is what its name says, so neither parent can pass by
    # being the other.
    "$parent" bash "$T/suites/starts.sh" </dev/null >"$T/direct" 2>/dev/null
    direct=$(two "$T/direct")
    case "$parent:$direct" in
        "from_ignoring:pipe=ignored xfsz=ignored ") shaped=1 ;;
        from_default:*ignored*) shaped=0 ;;
        from_default:pipe=*xfsz=*) shaped=1 ;;
        *) shaped=0 ;;
    esac
    if [ "$shaped" = 1 ]; then
        ok "a suite run directly from a parent with $pname has them so ($direct)"
    else
        bad "a suite run directly from a parent with $pname has them so" "got $direct"
        continue
    fi
    want="int=130 quit=131 ${direct}pgid=$own_group stdin=eof "
    starts_case "from a parent with $pname, SUITE_JOBS unset" "$parent" bash "$RUNNER" --list "$LIST"
    starts_case "from a parent with $pname, SUITE_JOBS=4" "$parent" SUITE_JOBS=4 bash "$RUNNER" --list "$LIST"
    starts_case "from a parent with $pname, SUITE_JOBS unset, a named suite" "$parent" bash "$RUNNER" "$T/suites/starts.sh"
    starts_case "from a parent with $pname, SUITE_JOBS=4, a named suite" "$parent" SUITE_JOBS=4 bash "$RUNNER" "$T/suites/starts.sh"
    # suite_run_direct resets the two signals through whichever of two
    # programs the host has, so each one this host has is run by name: from a
    # background subshell, as the library starts a suite. It has to pass the
    # command's arguments and exit status through, give back SIGINT and
    # SIGQUIT, and leave the other two as the direct run has them.
    for prog in env perl; do
        case "$prog" in
            env) env --default-signal=INT,QUIT true >/dev/null 2>&1 ;;
            perl) perl -e 'exit 0' >/dev/null 2>&1 ;;
        esac || { echo "     (no $prog that resets a signal here: that way is not run)"; continue; }
        # shellcheck disable=SC2016 # the inner bash expands these
        out=$("$parent" bash -c '. "$1"; SR_DIRECT=$2
            ( suite_run_direct sh -c '\''printf "%s|" "$@"; exit 7'\'' _ "a b" -n ) & wait $!; echo " rc=$?"
            ( suite_run_direct bash "$3" </dev/null 2>/dev/null ) & wait $!' _ "$HERE/suite-run.sh" "$prog" "$T/suites/starts.sh" 2>&1)
        got=$(printf '%s\n' "$out" | grep -E '^(a b|int=|quit=|pipe=|xfsz=)' | tr '\n' ' ')
        if [ "$got" = "a b|-n| rc=7 int=130 quit=131 $direct" ]; then
            ok "from a parent with $pname, suite_run_direct through $prog passes arguments and the exit status, and gives a background suite default SIGINT and SIGQUIT and the parent's SIGPIPE and SIGXFSZ"
        else
            bad "from a parent with $pname, suite_run_direct through $prog passes arguments and the exit status, and gives a background suite default SIGINT and SIGQUIT and the parent's SIGPIPE and SIGXFSZ" "want a b|-n| rc=7 int=130 quit=131 $direct; got $got; $out"
        fi
    done
done
# A host with a python3 and neither of the two programs: the library takes no
# reset path and says so, once. The PATH holds an env that refuses
# --default-signal, a python3, the three commands the library and an empty run
# need, and no perl.
mkdir -p "$T/nopath"
real_env=$(command -v env)
printf '#!/bin/sh\ncase "$1" in --default-signal*) echo "env: unrecognized option" >&2; exit 125 ;; esac\nexec "%s" "$@"\n' "$real_env" > "$T/nopath/env"
printf '#!/bin/sh\nexit 0\n' > "$T/nopath/python3"
chmod +x "$T/nopath/env" "$T/nopath/python3"
for tool in dirname mktemp rm; do
    ln -s "$(command -v "$tool")" "$T/nopath/$tool"
done
# shellcheck disable=SC2016 # the inner bash expands these
out=$(PATH="$T/nopath" "$(command -v bash)" -c '. "$1"; SUITE_RUN_LABEL=t; suite_run_execute; echo "rc=$? path=$SR_DIRECT"' _ "$HERE/suite-run.sh" 2>"$T/err")
if [ "$out" = "rc=0 path=none" ] && [ "$(grep -c 'no env --default-signal or perl here' "$T/err")" = 1 ] && ! grep -q 'command not found' "$T/err"; then
    ok "with a python3 but no env --default-signal and no perl, the library takes no reset path and says so once (a python3 reset path can't keep an inherited SIGPIPE)"
else
    bad "with a python3 but no env --default-signal and no perl, the library takes no reset path and says so once (a python3 reset path can't keep an inherited SIGPIPE)" "got $out; $(cat "$T/err")"
fi

echo "== the gh guard =="
# A suite that reaches the real gh fails even when it takes the refusal and
# exits 0, as a program that reads it as "not signed in" does; a suite with a
# stand-in of its own doesn't. The pretend real gh here records its calls too,
# and must never get one.
mkdir -p "$T/realgh"
printf '#!/bin/sh\necho "$*" >> "%s/realgh/calls"\n' "$T" > "$T/realgh/gh"
chmod +x "$T/realgh/gh"
: > "$T/realgh/calls"
# Under the suite runner this suite has a guard of its own, whose path to the
# real gh a second guard keeps; these cases look for the pretend one's.
unset SHIRABE_TEST_REAL_GH
cat > "$LIST" <<EOF
quiet | pr | * | - | gh auth status >/dev/null 2>&1; echo "quiet went on"
cleared | pr | * | - | env -i PATH="\$PATH" sh -c 'gh api user' >/dev/null 2>&1; true
stands-in | pr | * | - | PATH="$REPO/scripts/lib/stand-in-gh:\$PATH"; if gh auth status 2>/dev/null; then exit 1; fi
no-gh | pr | * | - | echo "tokens=[\${GH_TOKEN-}\${GITHUB_TOKEN-}] real=\$SHIRABE_TEST_REAL_GH elsewhere=\$(export -p | grep -c 't-one\|t-two')"
EOF
for jobs in 1 4; do
    run_list SUITE_JOBS=$jobs PATH="$T/realgh:$PATH" GH_TOKEN=t-one GITHUB_TOKEN=t-two
    got="$(result quiet),$(result cleared),$(result stands-in),$(result no-gh)"
    if [ $RC -eq 1 ] && [ "$got" = "failed,failed,passed,passed" ] &&
        grep -q 'quiet reached the real gh' "$T/out" && grep -q '^    gh auth status$' "$T/out" && grep -q '^    gh api user$' "$T/out"; then
        ok "SUITE_JOBS=$jobs: a suite that calls gh and exits 0 fails, naming the call, with a cleared environment too; one with a stand-in passes"
    else
        bad "SUITE_JOBS=$jobs: a suite that calls gh and exits 0 fails, naming the call, with a cleared environment too; one with a stand-in passes" "exit $RC; $got; $(cat "$T/out")"
    fi
    if grep -qxF "tokens=[] real=$T/realgh/gh elsewhere=0" "$T/out"; then
        ok "SUITE_JOBS=$jobs: a suite starts with no GitHub token under any name, and with the real gh's path"
    else
        bad "SUITE_JOBS=$jobs: a suite starts with no GitHub token under any name, and with the real gh's path" "$(grep 'tokens=' "$T/out")"
    fi
done
if [ ! -s "$T/realgh/calls" ]; then
    ok "no call got past the guard"
else
    bad "no call got past the guard" "$(cat "$T/realgh/calls")"
fi

# cargo's test programs go through the same guard. The runner tells one by the
# hash its name ends in, so fixtures named that way stand in for cargo's.
CTR="$HERE/cargo-test-runner.sh"
mkdir -p "$T/progs"
H=0123456789abcdef
# prog <name> <line>: a program that runs <line>.
prog() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$T/progs/$1"; chmod +x "$T/progs/$1"; }
prog "clean-$H" 'echo "args=$*"; exit 0'
prog "calls-$H" 'gh auth status 2>/dev/null; exit 0'
prog "stands-$H" "PATH=\"$HERE/stand-in-gh:\$PATH\"; gh auth status 2>/dev/null; echo went on; exit 0"
prog "fails-$H" 'exit 101'
prog "dies-$H" 'kill -TERM $$; sleep 5'
prog shirabe 'gh auth status; echo "token=$GH_TOKEN"; exit 7'
# runner_case <label> <want rc> <want text> <program> [<argument>...]
runner_case() {
    local label=$1 want=$2 text=$3 p=$4
    shift 4
    : > "$T/realgh/calls"
    env -u NEXTEST PATH="$T/realgh:$PATH" GH_TOKEN=t-one TMPDIR="$T" "$CTR" "$T/progs/$p" "$@" >"$T/out" 2>&1
    RC=$?
    if [ $RC -eq "$want" ] && { [ -z "$text" ] || grep -qF -- "$text" "$T/out"; }; then
        ok "$label"
    else
        bad "$label" "exit $RC, wanted $want; $(cat "$T/out")"
    fi
}
runner_case "cargo's runner: a test program that makes no call keeps its arguments and passes" 0 "args=a b" "clean-$H" a b
runner_case "cargo's runner: one that calls gh and exits 0 fails, naming the call" 1 "gh auth status" "calls-$H"
runner_case "cargo's runner: one that calls a stand-in passes" 0 "went on" "stands-$H"
runner_case "cargo's runner: a failing test program keeps its exit status" 101 "" "fails-$H"
runner_case "cargo's runner: one a signal ended ends the runner by that signal" 143 "" "dies-$H"
if [ ! -s "$T/realgh/calls" ] && ! ls -d "$T"/cargo-test-gh.* >/dev/null 2>&1; then
    ok "cargo's runner: no call got past the guard, and its scratch directory is gone"
else
    bad "cargo's runner: no call got past the guard, and its scratch directory is gone" "$(cat "$T/realgh/calls"; ls "$T")"
fi
runner_case "cargo's runner: cargo run's program is handed straight over, token and exit status kept" 7 "token=t-one" shirabe
if [ "$(cat "$T/realgh/calls")" = "auth status" ]; then
    ok "cargo's runner: and reaches the real gh"
else
    bad "cargo's runner: and reaches the real gh" "$(cat "$T/realgh/calls")"
fi

# coordinate's runner gives its suites a PATH of its own, and keeps the
# recorder first on it. The fixture is the runner, its library and two suites.
CO="$T/coord/skills/coordinate/scripts"
mkdir -p "$CO" "$T/coord/scripts/lib"
cp "$REPO/skills/coordinate/scripts/run-tests.sh" "$CO/"
cp "$HERE/suite-run.sh" "$HERE/suite-slice.sh" "$HERE/suite-skip.sh" "$T/coord/scripts/lib/"
printf 'gh\t2.0\tpretend\n' > "$T/coord/skills/coordinate/requires.tsv"
echo 'gh auth status >/dev/null 2>&1; echo "quiet went on"' > "$CO/quiet_test.sh"
printf 'PATH="%s/stand-in-gh:$PATH"\nif gh auth status 2>/dev/null; then exit 1; fi\necho "token=${GH_TOKEN-}"\n' "$HERE" > "$CO/stands_test.sh"
: > "$T/realgh/calls"
PATH="$T/realgh:$PATH" GH_TOKEN=t-one bash "$CO/run-tests.sh" >"$T/out" 2>&1
RC=$?
if [ $RC -eq 1 ] && grep -q 'quiet_test.sh reached the real gh' "$T/out" && grep -q '^    gh auth status$' "$T/out" \
    && grep -qx 'run-tests: failed: *quiet_test.sh' "$T/out" && grep -qx 'token=' "$T/out" && [ ! -s "$T/realgh/calls" ]; then
    ok "coordinate's runner: a suite that calls gh and exits 0 fails, naming the call; one with a stand-in passes"
else
    bad "coordinate's runner: a suite that calls gh and exits 0 fails, naming the call; one with a stand-in passes" "exit $RC; $(cat "$T/out"); got past: $(cat "$T/realgh/calls")"
fi

echo "== alone =="
: > "$LIST"
for n in b1 a1 b2 b3 a2 b4 b5; do
    flags=-
    case "$n" in a*) flags=alone ;; esac
    printf '%s | pr | * | %s | echo "start %s" >> "%s"; sleep 0.3; echo "end %s" >> "%s"\n' "$n" "$flags" "$n" "$EVENTS" "$n" "$EVENTS" >> "$LIST"
done
run_list SUITE_JOBS=4
# Every batch suite has ended before a1 starts, and from there the events are
# a1's and a2's alone, in file order.
tail_events=$(sed -n '/^start a1$/,$p' "$EVENTS" | tr '\n' ' ')
before=$(sed '/^start a1$/,$d' "$EVENTS" | awk '$1 == "end"' | wc -l | tr -d ' ')
if [ $RC -eq 0 ] && [ "$tail_events" = "start a1 end a1 start a2 end a2 " ] && [ "$before" = 5 ] && [ "$(max_running)" -ge 2 ]; then
    ok "SUITE_JOBS=4: alone suites run after the batch, in file order, overlapping no other suite"
else
    bad "SUITE_JOBS=4: alone suites run after the batch, in file order, overlapping no other suite" "exit $RC; $(cat "$EVENTS")"
fi

echo "== events, readiness and slices =="
cat > "$LIST" <<EOF
on-pr | pr | * | - | touch "$MARKS/on-pr"
on-push | push | * | - | touch "$MARKS/on-push"
on-both | pr,push | * | - | touch "$MARKS/on-both"
nightly | schedule,dispatch | * | - | touch "$MARKS/nightly"
ready | pr,push | * | ready-only | touch "$MARKS/ready"
EOF
run_list SUITE_EVENT=pr SUITE_READY=1
if [ $RC -eq 0 ] && [ "$(marks)" = "on-both on-pr ready " ] && [ "$(rows "$T/out" | cut -f1 | tr '\n' ' ')" = "on-pr on-both ready " ]; then
    ok "SUITE_EVENT=pr leaves out the entries not listed for pr, from the run and the table"
else
    bad "SUITE_EVENT=pr leaves out the entries not listed for pr, from the run and the table" "exit $RC; ran: $(marks); $(cat "$T/out")"
fi
run_list SUITE_EVENT=schedule SUITE_READY=1
if [ $RC -eq 0 ] && [ "$(marks)" = "nightly " ]; then
    ok "SUITE_EVENT=schedule runs only the scheduled entry"
else
    bad "SUITE_EVENT=schedule runs only the scheduled entry" "exit $RC; ran: $(marks)"
fi
run_list SUITE_READY=1
if [ $RC -eq 0 ] && [ "$(marks)" = "nightly on-both on-pr on-push ready " ]; then
    ok "SUITE_EVENT unset keeps every entry"
else
    bad "SUITE_EVENT unset keeps every entry" "exit $RC; ran: $(marks)"
fi
run_list SUITE_EVENT=merge
if [ $RC -eq 2 ] && [ -z "$(marks)" ]; then
    ok "an unknown SUITE_EVENT exits 2 before anything runs"
else
    bad "an unknown SUITE_EVENT exits 2 before anything runs" "exit $RC; ran: $(marks)"
fi
for ready in 0 true ""; do
    if [ -n "$ready" ]; then run_list SUITE_EVENT=pr SUITE_READY="$ready"; else run_list SUITE_EVENT=pr; fi
    if [ $RC -eq 0 ] && [ "$(marks)" = "on-both on-pr " ] && [ "$(result ready)" = skipped ]; then
        ok "SUITE_READY='$ready' skips the ready-only entry and reports it skipped"
    else
        bad "SUITE_READY='$ready' skips the ready-only entry and reports it skipped" "exit $RC; ran: $(marks); $(cat "$T/out")"
    fi
done
: > "$LIST"
names=""
for n in u1 u2 u3 u4 u5 u6 u7; do
    printf '%s | pr | * | - | touch "%s/%s"\n' "$n" "$MARKS" "$n" >> "$LIST"
    names="$names$n
"
done
all=""
same=1
for i in 1 2 3; do
    run_list SUITE_SLICE=$i/3
    [ $RC -eq 0 ] || same=0
    all="$all$(marks)"
    # The selector every sliced runner shares picks the same suites.
    want=$(printf '%s' "$names" | SUITE_SLICE=$i/3 bash "$HERE/suite-slice.sh" test 2>/dev/null | LC_ALL=C sort | tr '\n' ' ')
    [ "$(marks)" = "$want" ] || same=0
    [ "$(rows "$T/out" | cut -f1 | LC_ALL=C sort | tr '\n' ' ')" = "$want" ] || same=0
done
if [ "$same" = 1 ] && [ "$(printf '%s' "$all" | tr ' ' '\n' | grep . | LC_ALL=C sort | tr '\n' ' ')" = "u1 u2 u3 u4 u5 u6 u7 " ]; then
    ok "SUITE_SLICE=i/3 runs the suites suite-slice.sh selects, and the three slices run each suite once"
else
    bad "SUITE_SLICE=i/3 runs the suites suite-slice.sh selects, and the three slices run each suite once" "ran: $all"
fi
run_list SUITE_SLICE=4/3
if [ $RC -eq 2 ] && [ -z "$(marks)" ]; then
    ok "a malformed SUITE_SLICE exits 2 before anything runs"
else
    bad "a malformed SUITE_SLICE exits 2 before anything runs" "exit $RC; $(cat "$T/out")"
fi

echo "== the list format =="
cat > "$LIST" <<EOF

# a comment
   # an indented comment
piped | pr | * | - | echo "a b c" | tr a-c A-C | grep "A B C" >/dev/null && touch "$MARKS/piped"
  spaced   |  pr , push|docs/**|-|   touch "$MARKS/spaced"
EOF
run_list SUITE_EVENT=push
if [ $RC -eq 2 ]; then
    ok "blanks inside the events field are refused"
else
    bad "blanks inside the events field are refused" "exit $RC; $(cat "$T/out")"
fi
cat > "$LIST" <<EOF

# a comment
   # an indented comment
piped | pr | * | - | echo "a b c" | tr a-c A-C | grep "A B C" >/dev/null && touch "$MARKS/piped"
  spaced   |  pr,push|docs/**|-|   touch "$MARKS/spaced"
EOF
run_list
if [ $RC -eq 0 ] && [ "$(marks)" = "piped spaced " ] && [ "$(rows "$T/out" | wc -l | tr -d ' ')" = 2 ]; then
    ok "five fields are read, blank and # lines ignored, and a command keeps its own pipes"
else
    bad "five fields are read, blank and # lines ignored, and a command keeps its own pipes" "exit $RC; ran: $(marks); $(cat "$T/out")"
fi
# refused <what> <line>...: a list of one good entry and the given lines is
# refused with exit 2 and runs nothing, the good entry included.
refused() {
    local what=$1
    shift
    { printf 'good | pr | * | - | touch "%s/good"\n' "$MARKS"; printf '%s\n' "$@"; } > "$LIST"
    run_list
    if [ $RC -eq 2 ] && [ -z "$(marks)" ] && ! grep -q '^::group::' "$T/out" && grep -q "t.list:[0-9]*: " "$T/out"; then
        ok "$what exits 2 before anything runs, naming the line"
    else
        bad "$what exits 2 before anything runs, naming the line" "exit $RC; ran: $(marks); $(cat "$T/out")"
    fi
}
refused "a line with too few fields" 'short | pr | * | echo no-flags-field'
refused "a line with no separators" 'just some words'
refused "an unknown event" 'x | pr,merge | * | - | true'
refused "an empty events field" 'x |  | * | - | true'
refused "an unknown flag" 'x | pr | * | fast | true'
refused "an empty flags field" 'x | pr | * |  | true'
refused "an empty paths field" 'x | pr |  | - | true'
refused "an empty command" 'x | pr | * | - |   '
refused "an empty name" ' | pr | * | - | true'
refused "a name with a blank in it" 'two words | pr | * | - | true'
refused "a duplicate name" 'x | pr | * | - | true' 'x | push | * | - | true'
refused "a name that repeats the first entry's" 'good | push | * | - | true'
printf '# nothing here\n\n' > "$LIST"
run_list
if [ $RC -eq 2 ]; then
    ok "a list with no entry exits 2"
else
    bad "a list with no entry exits 2" "exit $RC; $(cat "$T/out")"
fi
env bash "$RUNNER" --list "$T/no-such.list" >"$T/out" 2>&1
RC=$?
[ $RC -eq 2 ] && ok "a list that doesn't exist exits 2" || bad "a list that doesn't exist exits 2" "exit $RC"
env bash "$RUNNER" --list >"$T/out" 2>&1
RC=$?
[ $RC -eq 2 ] && ok "--list with no file exits 2" || bad "--list with no file exits 2" "exit $RC"
printf 'x | pr | * | - | true\n' > "$LIST"
env bash "$RUNNER" --list "$LIST" --no-such-flag >"$T/out" 2>&1
RC=$?
[ $RC -eq 2 ] && ok "an unknown flag after the list exits 2" || bad "an unknown flag after the list exits 2" "exit $RC"

echo "== --report-not-run =="
cat > "$LIST" <<EOF
n1 | pr | * | - | touch "$MARKS/ran"
n2 | pr,push | docs/** | alone | touch "$MARKS/ran"
n3 | pr | * | ready-only | touch "$MARKS/ran"
EOF
rm -f "$MARKS"/* "$T/summary3.md"
env GITHUB_STEP_SUMMARY="$T/summary3.md" bash "$RUNNER" --list "$LIST" --report-not-run >"$T/out" 2>&1
RC=$?
if [ $RC -eq 1 ] && [ -z "$(marks)" ] && ! grep -q '^::group::' "$T/out"; then
    ok "--report-not-run exits 1 and runs no suite command: the marker is absent"
else
    bad "--report-not-run exits 1 and runs no suite command: the marker is absent" "exit $RC; ran: $(marks); $(cat "$T/out")"
fi
if [ "$(rows "$T/summary3.md" | cut -f1,2 | tr '\t\n' '= ')" = "n1=not run n2=not run n3=not run " ] &&
    [ "$(grep -c '^::error title=setup::' "$T/out")" = 1 ] && [ "$(grep -c '^::error ' "$T/out")" = 1 ]; then
    ok "it reports every suite of the list as not run and emits one setup annotation"
else
    bad "it reports every suite of the list as not run and emits one setup annotation" "$(cat "$T/out"; cat "$T/summary3.md")"
fi
printf 'x | pr | * | - | true\nbroken line\n' > "$LIST"
env bash "$RUNNER" --list "$LIST" --report-not-run >"$T/out" 2>&1
RC=$?
[ $RC -eq 2 ] && ok "--report-not-run refuses a malformed list with exit 2" || bad "--report-not-run refuses a malformed list with exit 2" "exit $RC"

echo "== path skipping =="
cat > "$LIST" <<EOF
docs | pr | docs/** | - | touch "$MARKS/docs"
src | pr | src/*.sh,lib/** | - | touch "$MARKS/src"
any | pr | * | - | touch "$MARKS/any"
EOF
mkdir -p "$FIX/.github/workflows" "$FIX/.github/actions/setup" "$FIX/lib"
echo one > "$FIX/docs/a.md"
echo one > "$FIX/src/a.sh"
echo one > "$FIX/lib/x"
echo one > "$FIX/scripts/ci/skill-paths.tsv"
echo one > "$FIX/.github/workflows/ci.yml"
echo one > "$FIX/.github/actions/setup/action.yml"
echo one > "$FIX/other.txt"
g init -q -b main . 2>/dev/null || { g init -q . && g checkout -q -b main; }
g add -A && g commit -q -m base
BASE=$(g rev-parse HEAD)
# change <path>...: a branch off the base whose one commit touches the paths.
change() {
    local p
    g checkout -q -B work "$BASE"
    for p in "$@"; do echo "# two" >> "$FIX/$p"; done
    g add -A && g commit -q -m change
}
# skip_case <what> <expected marks> <expected skipped names>
skip_case() {
    local skipped
    skipped=$(rows "$T/out" | awk -F'\t' '$2 == "skipped" { printf "%s ", $1 }')
    if [ $RC -eq 0 ] && [ "$(marks)" = "$2" ] && [ "$skipped" = "$3" ]; then
        ok "$1"
    else
        bad "$1" "exit $RC; ran: $(marks); skipped: $skipped; $(cat "$T/out")"
    fi
}
change docs/a.md
run_list SUITE_BASE="$BASE"
skip_case "a change under docs/ runs the docs and * entries and reports the other skipped" "any docs " "src "
if [ "$(result docs)" = passed ] && [ "$(result any)" = passed ]; then
    ok "the touched entries are reported passed"
else
    bad "the touched entries are reported passed" "$(cat "$T/out")"
fi
change lib/x
run_list SUITE_BASE="$BASE"
skip_case "the second glob of an entry reaches it" "any src " "docs "
change other.txt
run_list SUITE_BASE="$BASE"
skip_case "a change no glob matches still runs the * entry" "any " "docs src "
run_list
skip_case "SUITE_BASE unset runs every suite" "any docs src " ""
run_list SUITE_BASE=
skip_case "an empty SUITE_BASE runs every suite" "any docs src " ""

echo "== path skipping fails closed =="
closed() {
    if [ $RC -eq 0 ] && [ "$(marks)" = "any docs src " ] && grep -q '^run-suites: nothing is skipped: ' "$T/out"; then
        ok "$1: nothing is skipped, and the run says why"
    else
        bad "$1: nothing is skipped, and the run says why" "exit $RC; ran: $(marks); $(cat "$T/out")"
    fi
}
change other.txt
run_list SUITE_BASE=0123456789abcdef0123456789abcdef01234567
closed "a SUITE_BASE this clone doesn't have"
run_list SUITE_BASE=main
closed "a SUITE_BASE that is a branch name, not 40 hex"
run_list SUITE_BASE="$(printf '%s' "$BASE" | cut -c1-12)"
closed "an abbreviated SUITE_BASE"
for p in scripts/ci/t.list scripts/lib/suite-run.sh scripts/lib/suite-slice.sh scripts/run-suites.sh \
    scripts/ci/skill-paths.tsv .github/actions/setup/action.yml .github/workflows/ci.yml; do
    change other.txt "$p"
    run_list SUITE_BASE="$BASE"
    closed "a change that touches $p"
done
# The other runners, which the fixture has no copy of: the rule is on the
# path, so a file at that path is enough.
for p in scripts/check-skill.sh scripts/check-bash-floor.sh skills/coordinate/scripts/run-tests.sh; do
    g checkout -q -B work "$BASE"
    mkdir -p "$FIX/$(dirname "$p")"
    echo new > "$FIX/$p"
    g add -A && g commit -q -m runner
    run_list SUITE_BASE="$BASE"
    closed "a change that touches $p"
    rm -f "$FIX/$p"
done
# A shallow clone has the head and not the base, so the diff can't be made.
change other.txt
rm -rf "$T/shallow"
if git clone -q --depth 1 --branch work "file://$FIX" "$T/shallow" 2>/dev/null; then
    rm -f "$MARKS"/*
    env SUITE_BASE="$BASE" bash "$T/shallow/scripts/run-suites.sh" --list "$T/shallow/scripts/ci/t.list" >"$T/out" 2>&1
    RC=$?
    closed "a shallow clone that can't compute the diff"
else
    bad "a shallow clone that can't compute the diff" "could not make the shallow clone"
fi
g checkout -q -B work "$BASE"

echo "== --only: one entry of the list =="
# The change is committed before the list is rewritten, so the list itself is
# not a changed path and path skipping stays on.
change other.txt
cat > "$LIST" <<EOF
docs | pr | docs/** | - | touch "$MARKS/docs"
src | push | src/*.sh | - | touch "$MARKS/src"
late | pr | docs/** | ready-only | touch "$MARKS/late"
any | pr | * | - | touch "$MARKS/any"
EOF
# only <name> [VAR=value]...: the runner on $LIST with --only <name>.
only() {
    local name=$1
    shift
    rm -f "$MARKS"/*
    env "$@" bash "$RUNNER" --list "$LIST" --only "$name" >"$T/out" 2>&1
    RC=$?
}
run_list SUITE_BASE="$BASE" SUITE_EVENT=pr
if [ $RC -eq 0 ] && [ "$(result docs)" = skipped ]; then
    ok "without --only the docs entry is skipped on this change"
else
    bad "without --only the docs entry is skipped on this change" "exit $RC; ran: $(marks); $(cat "$T/out")"
fi
only docs SUITE_BASE="$BASE" SUITE_EVENT=pr
if [ $RC -eq 0 ] && [ "$(marks)" = "docs " ] && [ "$(result docs)" = passed ] && [ "$(rows "$T/out" | wc -l | tr -d ' ')" = 1 ]; then
    ok "--only runs exactly the named entry, though no changed path reaches it"
else
    bad "--only runs exactly the named entry, though no changed path reaches it" "exit $RC; ran: $(marks); $(cat "$T/out")"
fi
only src SUITE_EVENT=pr
if [ $RC -eq 0 ] && [ "$(marks)" = "src " ]; then
    ok "--only runs the named entry whatever its events"
else
    bad "--only runs the named entry whatever its events" "exit $RC; ran: $(marks); $(cat "$T/out")"
fi
only late SUITE_SLICE=2/2
if [ $RC -eq 0 ] && [ "$(marks)" = "late " ]; then
    ok "--only runs a ready-only entry, and takes no slice"
else
    bad "--only runs a ready-only entry, and takes no slice" "exit $RC; ran: $(marks); $(cat "$T/out")"
fi
only nope
if [ $RC -eq 2 ] && [ -z "$(marks)" ] && grep -q "t.list has no entry named nope" "$T/out"; then
    ok "--only with an unknown name exits 2, naming the list and the name, and runs nothing"
else
    bad "--only with an unknown name exits 2, naming the list and the name, and runs nothing" "exit $RC; ran: $(marks); $(cat "$T/out")"
fi
rm -f "$MARKS"/*
env bash "$RUNNER" --list "$LIST" --only docs --report-not-run >"$T/out" 2>&1
RC=$?
if [ $RC -eq 1 ] && [ -z "$(marks)" ] && [ "$(rows "$T/out" | cut -f1,2 | tr '\t\n' '= ')" = "docs=not run " ]; then
    ok "--only with --report-not-run reports just that entry as not run"
else
    bad "--only with --report-not-run reports just that entry as not run" "exit $RC; ran: $(marks); $(cat "$T/out")"
fi
printf 'docs | pr | * | - | touch "%s/docs"\nbroken line\n' "$MARKS" > "$LIST"
only docs
if [ $RC -eq 2 ] && [ -z "$(marks)" ] && grep -q "t.list:2: " "$T/out"; then
    ok "--only still refuses a malformed line elsewhere in the list"
else
    bad "--only still refuses a malformed line elsewhere in the list" "exit $RC; ran: $(marks); $(cat "$T/out")"
fi
printf 'docs | pr | * | - | touch "%s/docs"\nx | pr | * | - | true\nx | push | * | - | true\n' "$MARKS" > "$LIST"
only docs
if [ $RC -eq 2 ] && [ -z "$(marks)" ]; then
    ok "--only still refuses a repeated name elsewhere in the list"
else
    bad "--only still refuses a repeated name elsewhere in the list" "exit $RC; ran: $(marks); $(cat "$T/out")"
fi
printf 'docs | pr | * | - | touch "%s/docs"\n' "$MARKS" > "$LIST"
rm -f "$MARKS"/*
env bash "$RUNNER" --list "$LIST" --only >"$T/out" 2>&1
RC=$?
[ $RC -eq 2 ] && [ -z "$(marks)" ] && ok "--only with no name exits 2" || bad "--only with no name exits 2" "exit $RC; $(cat "$T/out")"
env bash "$RUNNER" --list "$LIST" --only docs --only docs >"$T/out" 2>&1
RC=$?
[ $RC -eq 2 ] && [ -z "$(marks)" ] && ok "--only given twice exits 2" || bad "--only given twice exits 2" "exit $RC; $(cat "$T/out")"
env bash "$RUNNER" --only docs >"$T/out" 2>&1
RC=$?
[ $RC -eq 2 ] && [ -z "$(marks)" ] && grep -q '^usage:' "$T/out" && ok "--only without --list is a usage error" || bad "--only without --list is a usage error" "exit $RC; $(cat "$T/out")"
env bash "$RUNNER" "$T/no-such-suite.sh" --only docs >"$T/out" 2>&1
RC=$?
[ $RC -eq 2 ] && grep -q '^usage:' "$T/out" && ok "--only after named suites is a usage error" || bad "--only after named suites is a usage error" "exit $RC; $(cat "$T/out")"
g checkout -q -f -B work "$BASE"

echo "== a suite that skips itself: the library =="
SKIPLIB="$HERE/suite-skip.sh"
# verdict <rc> <log text>: suite_skip_verdict's result and reason, `result|reason`.
verdict() {
    printf '%b' "$2" > "$T/v.log"
    bash -c '. "$1"; suite_skip_verdict "$2" "$3"; printf "%s|%s" "$SUITE_SKIP_RESULT" "$SUITE_SKIP_REASON"' \
        _ "$SKIPLIB" "$1" "$T/v.log"
}
check_verdict() { # <name> <rc> <log> <want>
    local got
    got=$(verdict "$2" "$3")
    if [ "$got" = "$4" ]; then ok "verdict: $1"; else bad "verdict: $1" "got '$got', want '$4'"; fi
}
check_verdict "exit 0 is passed" 0 'all good\n' 'passed|'
check_verdict "exit 1 is failed" 1 'a case failed\n' 'failed|'
check_verdict "exit 87 with a reason line is self-skipped with that reason" 87 'SUITE-SKIPPED: jq is not installed\n' 'self-skipped|jq is not installed'
check_verdict "exit 87 with no reason line is failed" 87 'nothing said\n' 'failed|'
check_verdict "exit 87 with a coloured reason line reads the reason without the colour" 87 '\033[33mSUITE-SKIPPED: no node\033[0m\r\n' 'self-skipped|no node'
check_verdict "with several reason lines the last one wins" 87 'SUITE-SKIPPED: first\nmore\nSUITE-SKIPPED: second\n' 'self-skipped|second'
check_verdict "a reason line from a suite that exits 0 is still passed" 0 'SUITE-SKIPPED: x\n' 'passed|'
check_verdict "a reason line from a suite that exits 1 is still failed" 1 'SUITE-SKIPPED: x\n' 'failed|'
out=$(bash -c '. "$1"; suite_skip "no jq here"; echo after' _ "$SKIPLIB" 2>&1)
RC=$?
if [ $RC -eq 87 ] && [ "$out" = "SUITE-SKIPPED: no jq here" ]; then
    ok "suite_skip prints exactly one SUITE-SKIPPED: line and exits 87"
else
    bad "suite_skip prints exactly one SUITE-SKIPPED: line and exits 87" "exit $RC; $out"
fi
out=$(bash -c '. "$1"; suite_skip ""' _ "$SKIPLIB" 2>"$T/err")
RC=$?
if [ $RC -ne 0 ] && [ $RC -ne 87 ] && [ -z "$out" ] && [ -s "$T/err" ]; then
    ok "suite_skip with an empty reason refuses, on stderr, with neither 0 nor 87"
else
    bad "suite_skip with an empty reason refuses, on stderr, with neither 0 nor 87" "exit $RC; $out; $(cat "$T/err")"
fi
out=$(bash -c '. "$1"; ( suite_skip "in a subshell" ); echo "subshell=$?"' _ "$SKIPLIB" 2>"$T/err")
if [ "$out" != "subshell=87" ] && [ "$out" != "subshell=0" ] && ! grep -q SUITE-SKIPPED <<<"$out" && [ -s "$T/err" ]; then
    ok "suite_skip in a subshell refuses, on stderr, with neither 0 nor 87"
else
    bad "suite_skip in a subshell refuses, on stderr, with neither 0 nor 87" "$out; $(cat "$T/err")"
fi
bash "$SKIPLIB" >"$T/out" 2>&1
RC=$?
if [ $RC -eq 2 ] && grep -q 'library' "$T/out"; then
    ok "running suite-skip.sh exits 2 and says it is a library"
else
    bad "running suite-skip.sh exits 2 and says it is a library" "exit $RC; $(cat "$T/out")"
fi
long=$(printf 'x%.0s' $(seq 1 300))
cleaned=$(bash -c '. "$1"; suite_run_clean "$2"' _ "$HERE/suite-run.sh" "$(printf ':: ::error::bad|cell \033[31mred\033[0m\001 %s' "$long")")
esc=$(printf '\033')
case "$cleaned" in
    "error::bad\\|cell red "x*) shape=ok ;;
    *) shape=bad ;;
esac
if [ "$shape" = ok ] && [ "${#cleaned}" -le 201 ] && [ "${#cleaned}" -ge 200 ] \
    && ! grep -q "$esc" <<<"$cleaned" && ! grep -q "$(printf '\001')" <<<"$cleaned"; then
    ok "cleaning drops control characters and escape sequences, the leading ::, escapes a pipe and cuts at 200 characters"
else
    bad "cleaning drops control characters and escape sequences, the leading ::, escapes a pipe and cuts at 200 characters" "${#cleaned}: $cleaned"
fi
printf 'ok 1\nDISABLED case-a: #12 flaky on macOS\n\033[33mDISABLED case-b: owner/repo#7 waits on a fix\033[0m\nDISABLED bad line\n' > "$T/d.log"
got=$(bash -c '. "$1"; suite_run_disabled "$2"' _ "$HERE/suite-run.sh" "$T/d.log" | tr '\t\n' '= ')
if [ "$got" = "case-a=#12 case-b=owner/repo#7 " ]; then
    ok "suite_run_disabled prints the case id and issue of each DISABLED line"
else
    bad "suite_run_disabled prints the case id and issue of each DISABLED line" "$got"
fi

echo "== a suite that skips itself: the list form =="
DECL="$FIX/scripts/ci/declared-skips.tsv"
decl() { printf '%b' "$1" > "$DECL"; }
cat > "$LIST" <<EOF
sk | pr | * | - | echo "SUITE-SKIPPED: no jq here"; exit 87
fine | pr | * | - | echo fine
EOF
rm -f "$DECL"
run_list CI=
if [ $RC -eq 0 ] && [ "$(result sk)" = self-skipped ] && [ "$(result fine)" = passed ] \
    && grep -q '^run-suites: sk skipped itself (reported, not failed: CI is unset or empty): no jq here$' "$T/out" \
    && ! grep -q '^::error' "$T/out"; then
    ok "with CI empty an undeclared self-skip reads self-skipped and the run passes"
else
    bad "with CI empty an undeclared self-skip reads self-skipped and the run passes" "exit $RC; $(cat "$T/out")"
fi
run_list
if [ $RC -eq 0 ] && [ "$(result sk)" = self-skipped ]; then
    ok "with CI unset an undeclared self-skip passes too"
else
    bad "with CI unset an undeclared self-skip passes too" "exit $RC; $(cat "$T/out")"
fi
run_list CI=true
if [ $RC -eq 1 ] && [ "$(result sk)" = self-skipped ] \
    && grep -q '^::error title=sk::sk skipped itself under CI with no declaration: no jq here$' "$T/out" \
    && grep -q '^run-suites: failed: sk$' "$T/out"; then
    ok "with CI=true an undeclared self-skip fails the run"
else
    bad "with CI=true an undeclared self-skip fails the run" "exit $RC; $(cat "$T/out")"
fi
route=$(grep '^run-suites: if CI is expected to skip it, add a row to ' "$T/out")
case "$route" in
    *"scripts/ci/declared-skips.tsv"*"the scope (scripts/ci/t.list)"*"the suite (sk)"*"the expected reason"*"SUITE-SKIPPED:"*"why CI is expected to skip it") ok "the failure names the way past it: a row of declared-skips.tsv with its scope, suite, expected reason and why" ;;
    *) bad "the failure names the way past it: a row of declared-skips.tsv with its scope, suite, expected reason and why" "$(cat "$T/out")" ;;
esac
decl '# a comment\n\nscripts/ci/t.list\tsk\tno jq\tthe image has no jq\n'
run_list CI=true
if [ $RC -eq 0 ] && [ "$(result sk)" = "self-skipped (declared)" ] && ! grep -q '^::error' "$T/out"; then
    ok "with CI=true a declared self-skip reads self-skipped (declared) and the run passes"
else
    bad "with CI=true a declared self-skip reads self-skipped (declared) and the run passes" "exit $RC; $(cat "$T/out")"
fi
decl 'scripts/ci/t.list\tsk\tno node\tthe image has no node\n'
run_list CI=true
if [ $RC -eq 1 ] && [ "$(result sk)" = self-skipped ]; then
    ok "a declaration whose reason the skip doesn't start with leaves it undeclared"
else
    bad "a declaration whose reason the skip doesn't start with leaves it undeclared" "exit $RC; $(cat "$T/out")"
fi
decl 'scripts/ci/other.list\tsk\tno jq\tanother list\n'
touch "$FIX/scripts/ci/other.list"
run_list CI=true
if [ $RC -eq 1 ]; then
    ok "a declaration for another list's scope leaves the skip undeclared"
else
    bad "a declaration for another list's scope leaves the skip undeclared" "exit $RC; $(cat "$T/out")"
fi
rm -f "$FIX/scripts/ci/other.list"
decl 'scripts/ci/t.list\tsk\tno jq\tthe image has no jq\nscripts/ci/t.list\tfine\tnever\tit used to skip\n'
run_list CI=true GITHUB_STEP_SUMMARY="$T/skipsum.md"
if [ $RC -eq 0 ] && grep -q '^stale declaration: scripts/ci/t.list fine$' "$T/out" \
    && grep -q '^stale declaration: scripts/ci/t.list fine$' "$T/skipsum.md" \
    && grep -q '^self-skipped: sk: no jq here$' "$T/skipsum.md" \
    && ! grep -q 'stale declaration: scripts/ci/t.list sk' "$T/out"; then
    ok "a declaration whose suite ran gets a stale line, in the log and the summary, and the result stands"
else
    bad "a declaration whose suite ran gets a stale line, in the log and the summary, and the result stands" "exit $RC; $(cat "$T/out"; cat "$T/skipsum.md")"
fi
for bad_row in 'scripts/ci/t.list\tsk\tno jq\n' 'scripts/ci/t.list\tsk\t\tno reason given\n' \
    'scripts/ci/t.list\tsk\tno jq\twhy\textra\n' 'scripts/ci/none.list\tsk\tno jq\twhy\n' \
    'check-skill:Bad_Name\tsk\tno jq\twhy\n' '../t.list\tsk\tno jq\twhy\n'; do
    decl "$bad_row"
    run_list CI=
    if [ $RC -eq 2 ] && grep -q 'scripts/ci/declared-skips.tsv:1:' "$T/out" && ! grep -q '^::group::' "$T/out"; then
        ok "a malformed row exits 2 naming the row, before any suite runs: $(printf '%b' "$bad_row" | tr '\t' ' ')"
    else
        bad "a malformed row exits 2 naming the row, before any suite runs: $(printf '%b' "$bad_row" | tr '\t' ' ')" "exit $RC; $(cat "$T/out")"
    fi
done
rm -f "$DECL"
cat > "$LIST" <<EOF
dp | pr | * | - | echo "DISABLED case-a: #12 flaky"; echo ok
df | pr | * | - | echo "DISABLED case-b: #13 slow"; exit 1
ds | pr | * | - | echo "DISABLED case-c: #14 racy"; echo "SUITE-SKIPPED: nothing to run"; exit 87
EOF
run_list CI= GITHUB_STEP_SUMMARY="$T/dis.md"
dis=$(awk -F'|' '/^\| d/ { gsub(/ /, "", $2); gsub(/ /, "", $5); print $2 "=" $5 }' "$T/dis.md" | tr '\n' ' ')
if [ "$dis" = "dp=1 df=1 ds=1 " ] && grep -q '^run-suites: dp: disabled case-a (#12)$' "$T/out" \
    && grep -q '^run-suites: ds: disabled case-c (#14)$' "$T/out"; then
    ok "DISABLED lines count on a passed, a failed and a self-skipped suite"
else
    bad "DISABLED lines count on a passed, a failed and a self-skipped suite" "$dis; $(cat "$T/out")"
fi
cat > "$LIST" <<EOF
evil | pr | * | - | printf 'SUITE-SKIPPED: ::error::forged|cell\\n'; exit 87
EOF
run_list CI=true GITHUB_STEP_SUMMARY="$T/evil.md"
if [ $RC -eq 1 ] && ! grep -q '^::error::forged' "$T/out" \
    && grep -q '^::error title=evil::evil skipped itself under CI with no declaration: error::forged\\|cell$' "$T/out" \
    && grep -q '^self-skipped: evil: error::forged\\|cell$' "$T/evil.md"; then
    ok "a reason holding a workflow command and a pipe reaches the annotation and the summary cleaned"
else
    bad "a reason holding a workflow command and a pipe reaches the annotation and the summary cleaned" "exit $RC; $(cat "$T/out"; cat "$T/evil.md")"
fi

echo "== a suite that skips itself: the suite form =="
mkdir -p "$T/suites"
printf '#!/usr/bin/env bash\necho "SUITE-SKIPPED: not on this host"\nexit 87\n' > "$T/suites/sk.sh"
printf '#!/usr/bin/env bash\necho "fine"\n' > "$T/suites/ok.sh"
for ci in "" true; do
    env CI="$ci" bash "$RUNNER" "$T/suites/sk.sh" >"$T/out" 2>&1
    RC=$?
    if [ $RC -eq 87 ] && [ "$(tail -n 1 "$T/out")" = "SUITE-SKIPPED: not on this host" ] && ! grep -q '^::error' "$T/out"; then
        ok "one named suite that skipped itself passes the skip up as exit 87, CI='$ci'"
    else
        bad "one named suite that skipped itself passes the skip up as exit 87, CI='$ci'" "exit $RC; $(cat "$T/out")"
    fi
done
env CI=true bash "$RUNNER" "$T/suites/sk.sh" "$T/suites/ok.sh" >"$T/out" 2>&1
RC=$?
if [ $RC -eq 1 ] && grep -q '^::error title=.*sk.sh::' "$T/out" \
    && grep -q 'this run has no scope, so no row of scripts/ci/declared-skips.tsv can declare it' "$T/out"; then
    ok "several named suites apply the CI rule themselves: with CI=true an undeclared skip fails"
else
    bad "several named suites apply the CI rule themselves: with CI=true an undeclared skip fails" "exit $RC; $(cat "$T/out")"
fi
env CI= bash "$RUNNER" "$T/suites/sk.sh" "$T/suites/ok.sh" >"$T/out" 2>&1
RC=$?
if [ $RC -eq 0 ]; then
    ok "  ... and with CI empty it is reported, not failed"
else
    bad "  ... and with CI empty it is reported, not failed" "exit $RC; $(cat "$T/out")"
fi

echo "== a Python suite that skips itself: suite_skip.py =="
if command -v python3 >/dev/null 2>&1; then
    py_code=$(PYTHONDONTWRITEBYTECODE=1 python3 -c 'import sys; sys.path.append(sys.argv[1]); import suite_skip; print(suite_skip.SUITE_SKIP_CODE)' "$HERE")
    sh_code=$(bash -c '. "$1"; echo "$SUITE_SKIP_CODE"' _ "$HERE/suite-skip.sh")
    if [ -n "$py_code" ] && [ "$py_code" = "$sh_code" ]; then
        ok "suite_skip.py's SUITE_SKIP_CODE equals suite-skip.sh's ($sh_code)"
    else
        bad "suite_skip.py's SUITE_SKIP_CODE equals suite-skip.sh's" "python $py_code, bash $sh_code"
    fi
    # py_suite <name> <test body>: a unittest suite ending through the shim.
    py_suite() {
        printf 'import sys, unittest\nsys.path.append(sys.argv.pop(1))\nimport suite_skip\n%b\nsuite_skip.main()\n' "$2" > "$T/$1.py"
    }
    py_suite allskip '@unittest.skipUnless(False, "no tool here")\nclass T(unittest.TestCase):\n    def test_a(self): pass\n    def test_b(self): pass\n'
    PYTHONDONTWRITEBYTECODE=1 python3 "$T/allskip.py" "$HERE" >"$T/out" 2>&1
    RC=$?
    if [ $RC -eq 87 ] && grep -qx 'SUITE-SKIPPED: no tool here (all 2 tests skipped)' "$T/out"; then
        ok "a Python suite whose every test skipped exits 87 with one SUITE-SKIPPED: line"
    else
        bad "a Python suite whose every test skipped exits 87 with one SUITE-SKIPPED: line" "exit $RC; $(cat "$T/out")"
    fi
    py_suite mixed 'class T(unittest.TestCase):\n    def test_a(self): pass\n    @unittest.skip("not here")\n    def test_b(self): pass\n'
    PYTHONDONTWRITEBYTECODE=1 python3 "$T/mixed.py" "$HERE" >"$T/out" 2>&1
    RC=$?
    if [ $RC -eq 0 ] && ! grep -q 'SUITE-SKIPPED' "$T/out"; then
        ok "a Python suite with a test that ran exits 0 with no SUITE-SKIPPED: line"
    else
        bad "a Python suite with a test that ran exits 0 with no SUITE-SKIPPED: line" "exit $RC; $(cat "$T/out")"
    fi
    py_suite failing 'class T(unittest.TestCase):\n    def test_a(self): self.fail("no")\n    @unittest.skip("not here")\n    def test_b(self): pass\n'
    PYTHONDONTWRITEBYTECODE=1 python3 "$T/failing.py" "$HERE" >"$T/out" 2>&1
    RC=$?
    if [ $RC -eq 1 ] && ! grep -q 'SUITE-SKIPPED' "$T/out"; then
        ok "a Python suite with a failing test exits 1"
    else
        bad "a Python suite with a failing test exits 1" "exit $RC; $(cat "$T/out")"
    fi
else
    echo "SKIP: the suite_skip.py cases need python3"
fi

echo "== the positional form =="
mkdir -p "$T/suites"
printf '#!/usr/bin/env bash\necho "one ran"\n' > "$T/suites/one.sh"
printf '#!/usr/bin/env bash\necho "two failed"\nexit 4\n' > "$T/suites/two.sh"
env SUITE_JOBS=2 bash "$RUNNER" "$T/suites/one.sh" "$T/suites/two.sh" >"$T/out" 2>&1
RC=$?
if [ $RC -eq 1 ] && grep -q "^::group::$T/suites/one.sh$" "$T/out" &&
    grep -q "^::error title=$T/suites/two.sh::$T/suites/two.sh exited 4$" "$T/out" &&
    [ "$(rows "$T/out" | cut -f2 | tr '\n' ' ')" = "passed failed " ] &&
    grep -q '^run-suites: 2 suites$' "$T/out" && grep -q "^run-suites: failed: $T/suites/two.sh$" "$T/out"; then
    ok "named suites get the same groups, annotation and table, and keep their count and failed lines"
else
    bad "named suites get the same groups, annotation and table, and keep their count and failed lines" "exit $RC; $(cat "$T/out")"
fi

echo "== the bash 3.2 floor =="
# Built from pieces so this file doesn't hold the constructs it looks for.
pat="map""file|read""array|wait[[:space:]]+-n|declare[[:space:]]+-A|local[[:space:]]+-A|[\$][{][A-Za-z_]+(,,|\\^\\^)"
hits=$(grep -nE "$pat" "$HERE/suite-run.sh" "$HERE/suite-run_test.sh" "$SCRIPTS/run-suites.sh" | grep -v '^[^:]*:[0-9]*:[[:space:]]*#')
if [ -z "$hits" ]; then
    ok "the library, this test and the runner use no construct bash 3.2 lacks"
else
    bad "the library, this test and the runner use no construct bash 3.2 lacks" "$hits"
fi

echo "$PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
