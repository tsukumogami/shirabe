#!/usr/bin/env bash
# preflight-probe_test.sh -- test harness for scripts/lib/preflight-probe.sh.
#
# Usage: bash scripts/lib/preflight-probe_test.sh
#        /bin/bash scripts/lib/preflight-probe_test.sh    # the bash 3.2 floor
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed
#
# Two kinds of case, and the split matters.
#
#   Unit cases source the helper into this shell and call the extractor and the
#   memo directly. They are how the clap-layout contract is pinned against
#   fixtures captured from real `--help` output.
#
#   End-to-end cases run scripts/skill-preflight.sh as a separate process
#   against a throwaway plugin root, with PATH pointing at counting shims. They
#   are how the call count, the never-run-a-declared-subcommand invariant, and
#   the zero-bytes-when-satisfied rule are held over the real wiring rather than
#   over the helper in isolation.
#
# Three named cases exist because a plausible implementation passes without
# them:
#
#   preflight_probe_returns_at_call_speed. A watchdog that inherits the capture
#   pipe can hold it open for the whole budget, so every probe costs the budget
#   even against a binary that answers in 3ms. A test that only asks whether a
#   hung binary times out passes with that defect, because the defect makes
#   everything time out. These cases ask that no probe of a fast binary waits
#   out its budget, that the watchdog's sleep can't write to the capture, and
#   that a probe costs about what the bare call does.
#
#   preflight_probe_kills_a_hung_binary. The other half: the budget is real,
#   the report says inconclusive rather than naming a missing surface, and
#   nothing survives the run. The fixture forks, because a fixture that does
#   not cannot tell a process-group kill from a process kill -- and with a
#   process kill the parent stays blocked on the pipe its grandchild still
#   holds, measured at 30.019s.
#
#   preflight_probe_extracts_both_short_and_long. clap renders `-h, --help` on
#   one line, so a literal first-token reading yields `-h,` and drops `--help`,
#   which is the form every declaration names.
#
# No bounded-probe case holds a probe to a fixed number of milliseconds. How long
# a program takes to start is the host's business, and such a limit failed on
# hosts where that is slow (#787). They go by order, what had already happened
# when the probe returned, and where they read a clock they compare the probe
# with a bare call made next to it. GUARD_SECS only ends a hang.

set -uo pipefail
. "$(dirname "$0")/../../scripts/lib/koto-test-guard.sh" || exit 1

# The probe budget for this suite. The preflight gives each probe 2 seconds
# unless this variable says otherwise, and on a loaded host even a stand-in
# can need longer than that to start. Here the budget only ends a hang, so it is
# generous; the cases that test the timeout set a small one, and one
# case unsets it to test the default.
SHIRABE_PREFLIGHT_BUDGET=30
export SHIRABE_PREFLIGHT_BUDGET

# The entry point runs under LC_ALL=C and the helper's character classes are
# byte ranges, so the harness runs there too. A unit case under the developer's
# UTF-8 locale would be testing collation semantics the check never sees.
LC_ALL=C
export LC_ALL

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$SCRIPT_DIR/../.." && pwd)
ENTRY="$REPO/scripts/skill-preflight.sh"

BASH_BIN=$(command -v "${PREFLIGHT_TEST_BASH:-${BASH:-bash}}")

PASS_COUNT=0
FAIL_COUNT=0

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

pass() { printf "${GREEN}PASS${NC}: %s\n" "$*"; PASS_COUNT=$(( PASS_COUNT + 1 )); }
fail() { printf "${RED}FAIL${NC}: %s\n" "$*"; FAIL_COUNT=$(( FAIL_COUNT + 1 )); }

# The sleeps this suite starts, directly or through the code under test, run
# through a link in this run's own directory, so their whole command line is
# one no other process on the machine has. The link is named `sleep`, because a
# system whose basic tools are one program picks the tool by that name.
OWN_DIR=$(mktemp -d) || exit 1
OWN_SLEEP="$OWN_DIR/sleep"
ln -s "$(command -v sleep)" "$OWN_SLEEP" || exit 1

# The lengths: the hanging fixture's sleep, the watchdog case's budget, and how
# long the hung probe may hold the suite before its case gives up on it.
HANG_SECS=3733
WATCHDOG_SECS=9.31337
GUARD_SECS=30.7331

# own_sleeps <secs>: the ids of this run's sleeps of that length. The command
# line is compared whole and as plain text, so neither a character in the path
# nor this search's own processes can match.
own_sleeps() {
    ps -A -ww -o pid=,args= 2>/dev/null | OWN="$OWN_SLEEP $1" awk '{
        pid = $1
        sub(/^[ \t]*[0-9]+[ \t]+/, "")
        if ($0 == ENVIRON["OWN"]) print pid
    }'
}
# stop_own_sleeps <secs>: stop them, by process id. An id can be reused between
# the search and the kill, so the command line is read again just before it.
stop_own_sleeps() {
    local p
    for p in $(own_sleeps "$1"); do
        [ "$(ps -ww -o args= -p "$p" 2>/dev/null)" = "$OWN_SLEEP $1" ] && kill -KILL "$p" 2>/dev/null
    done
    return 0
}

cleanup() {
    stop_own_sleeps "$HANG_SECS"
    stop_own_sleeps "$WATCHDOG_SECS"
    stop_own_sleeps "$GUARD_SECS"
    rm -rf "$OWN_DIR"
}
ktg_on_exit cleanup

# mktmp: a new directory inside this run's own, which cleanup removes whole.
# Callers run it in a command substitution, so it can't keep a list of its own.
mktmp() { mktemp -d "$OWN_DIR/tmp.XXXXXX"; }

# A millisecond clock. bash 3.2 has no EPOCHREALTIME and macOS `date` has no
# %N, so it is python3's. Both CI legs have it; without it the comparisons with
# a bare call are left out, since whole seconds can't tell the two apart.
PY=$(command -v python3 2>/dev/null || true)
now_ms() { "$PY" -c 'import time; print(int(time.time()*1000))'; }
# A python3 that is there and doesn't run, a stub say, is no clock either.
[ -z "$PY" ] || now_ms >/dev/null 2>&1 || PY=""

assert_eq() {
    local name="$1" want="$2" got="$3"
    if [ "$want" = "$got" ]; then
        pass "$name"
    else
        fail "$name: expected [$want], got [$got]"
    fi
}

# The report wraps its prose, and where it wraps depends on how long the
# resolved path is -- which is a temp directory, so it differs between a Linux
# runner (/tmp/tmp.XXXX) and a macOS one (/var/folders/...). A needle spanning
# a wrap point then matches on one platform and not the other. That is a
# rendering detail, not a behaviour difference, so both helpers compare with
# every run of whitespace flattened to one space. Assertions that genuinely
# care about line structure use grep against "$OUT" directly.
squash_ws() {
    local s="$1"
    s=$(printf '%s' "$s" | tr '\n\t' '  ')
    while case "$s" in *"  "*) true ;; *) false ;; esac; do
        s=${s//  / }
    done
    printf '%s' "$s"
}

assert_has() {
    local name="$1" hay needle
    hay=$(squash_ws "$2")
    needle=$(squash_ws "$3")
    case "$hay" in
        *"$needle"*) pass "$name" ;;
        *) fail "$name: expected to find '$needle' in: $hay" ;;
    esac
}

assert_lacks() {
    local name="$1" hay needle
    hay=$(squash_ws "$2")
    needle=$(squash_ws "$3")
    case "$hay" in
        *"$needle"*) fail "$name: '$needle' must not appear in: $hay" ;;
        *) pass "$name" ;;
    esac
}

# Report prose is wrapped on word boundaries once the entry point's wrapper is
# in play, so a sentence assertion has to be made against the unwrapped text or
# it tests the wrap width instead of the wording. Line structure that carries
# meaning -- the indented list line, the blank line between blocks -- is
# asserted against the raw form.
prose() {
    local s
    s=$(printf '%s' "$1" | tr '\n\t' '  ')
    while :; do
        case "$s" in
            *'  '*) s="${s//  / }" ;;
            *) break ;;
        esac
    done
    printf '%s' "$s"
}

assert_token() {
    local name="$1" list="$2" tok="$3"
    case " $list " in
        *" $tok "*) pass "$name" ;;
        *) fail "$name: expected token '$tok' among: $list" ;;
    esac
}

assert_no_token() {
    local name="$1" list="$2" tok="$3"
    case " $list " in
        *" $tok "*) fail "$name: token '$tok' must not be extracted; got: $list" ;;
        *) pass "$name" ;;
    esac
}

# ---------------------------------------------------------------------------
# Fixtures, captured from real help output.
#
# HELP_ROADMAP is `shirabe roadmap --help` verbatim: one Commands entry whose
# description names two flags the level does not accept, which is the measured
# false positive a loose grep produces.
#
# HELP_POPULATE is the wrapped-long-flag layout `shirabe roadmap populate`
# renders: the flag at 6 spaces, its description at 10 on the next line.
#
# HELP_CONTEXT_ADD is the inline layout with a value placeholder,
# `koto context add`.
# ---------------------------------------------------------------------------

help_roadmap() {
    cat <<'EOF'
Roadmap-scoped subcommands

Usage: shirabe roadmap <COMMAND>

Commands:
  populate  Populate a roadmap's reserved sections. Renders issuelessly by default. Pass `--issues` to create one GitHub issue per feature; `--no-issues` names the default explicitly
  help      Print this message or the help of the given subcommand(s)

Options:
  -h, --help  Print help
EOF
}

help_populate() {
    cat <<'EOF'
Populate a roadmap's reserved sections

Usage: shirabe roadmap populate [OPTIONS] <ROADMAP_PATH>

Arguments:
  <ROADMAP_PATH>  Path to the roadmap document to populate

Options:
      --milestone <MILESTONE>
          Milestone name to assign to all created issues [default: ""]
      --dry-run
          Skip `gh` invocations
      --issues
          Issue-creating mode. Mutually exclusive with `--no-issues`
      --no-issues
          Issueless render mode, and the default. Mutually exclusive with `--issues`
  -h, --help
          Print help
EOF
}

help_context_add() {
    cat <<'EOF'
Store content under a key (reads from stdin or --from-file)

Usage: koto context add [OPTIONS] <SESSION> <KEY>

Arguments:
  <SESSION>  Session name
  <KEY>      Context key

Options:
      --from-file <FROM_FILE>  Read content from file instead of stdin
  -h, --help                   Print help
EOF
}

# ---------------------------------------------------------------------------
# Unit cases
# ---------------------------------------------------------------------------

# shellcheck source=scripts/lib/preflight-read.sh
. "$REPO/scripts/lib/preflight-read.sh"
# shellcheck source=scripts/lib/preflight-resolve.sh
. "$REPO/scripts/lib/preflight-resolve.sh"
# shellcheck source=scripts/lib/preflight-probe.sh
. "$REPO/scripts/lib/preflight-probe.sh"

echo "--- extraction ---"

# preflight_probe_extracts_both_short_and_long
preflight_probe_extract "$(help_context_add)"
INLINE="$PREFLIGHT_PROBE_TOKENS"
assert_token "preflight_probe_extracts_both_short_and_long: -h from the inline layout" \
    "$INLINE" "-h"
assert_token "preflight_probe_extracts_both_short_and_long: --help from the inline layout" \
    "$INLINE" "--help"
assert_token "preflight_probe_extracts_both_short_and_long: --from-file, the long form a declaration names" \
    "$INLINE" "--from-file"
assert_no_token "preflight_probe_extracts_both_short_and_long: the value placeholder is dropped, not sanitized" \
    "$INLINE" "<FROM_FILE>"
assert_no_token "preflight_probe_extracts_both_short_and_long: the trailing comma form is never emitted" \
    "$INLINE" "-h,"

preflight_probe_extract "$(help_populate)"
WRAPPED="$PREFLIGHT_PROBE_TOKENS"
assert_token "preflight_probe_extracts_both_short_and_long: --no-issues from the wrapped layout" \
    "$WRAPPED" "--no-issues"
assert_token "preflight_probe_extracts_both_short_and_long: -h from the wrapped layout" \
    "$WRAPPED" "-h"
assert_token "preflight_probe_extracts_both_short_and_long: --help from the wrapped layout" \
    "$WRAPPED" "--help"
assert_token "the wrapped layout still yields --milestone" "$WRAPPED" "--milestone"
assert_no_token "a wrapped description line contributes nothing" "$WRAPPED" "Milestone"
assert_no_token "a wrapped description line's flag mention contributes nothing" \
    "$WRAPPED" "--issues\`"

# Position-anchored extraction, the measured false positive a loose grep makes.
preflight_probe_extract "$(help_roadmap)"
ROADMAP="$PREFLIGHT_PROBE_TOKENS"
assert_token "the Commands region yields the subcommand name" "$ROADMAP" "populate"
assert_token "the Options region yields --help at this level" "$ROADMAP" "--help"
assert_no_token "a flag named only in a description is not advertised by this level (--issues)" \
    "$ROADMAP" "--issues"
assert_no_token "a flag named only in a description is not advertised by this level (--no-issues)" \
    "$ROADMAP" "--no-issues"
if help_roadmap | grep -q -- '--no-issues'; then
    pass "the control holds: a loose grep does match --no-issues here, which is why the extractor is anchored"
else
    fail "the control fixture no longer reproduces the loose-grep false positive"
fi
assert_no_token "a token inside Usage: is not extracted" "$ROADMAP" "shirabe"
assert_no_token "a token inside Arguments: is not extracted" \
    "$(preflight_probe_extract "$(help_populate)"; printf '%s' "$PREFLIGHT_PROBE_TOKENS")" "<ROADMAP_PATH>"

# Control and escape handling: the source line is stripped before any token is
# read, so an escape sequence cannot survive inside a conforming token.
ANSI_TEXT=$(printf 'Options:\n  -h, --help  Print \033[31mhelp\033[0m\n  --\033[1mbold\033[0m-flag  desc\n')
preflight_probe_extract "$ANSI_TEXT"
assert_token "an ANSI-decorated option line still yields --help" "$PREFLIGHT_PROBE_TOKENS" "--help"
assert_token "an escape sequence inside a flag is stripped before the allowlist runs" \
    "$PREFLIGHT_PROBE_TOKENS" "--bold-flag"
assert_lacks "no escape byte reaches the extracted list" \
    "$PREFLIGHT_PROBE_TOKENS" "$(printf '\033')"

LONG=$(printf 'Options:\n  --%s  desc\n' "$(printf 'a%.0s' $(seq 1 70))")
preflight_probe_extract "$LONG"
assert_eq "a token longer than 64 bytes is dropped" "" "$PREFLIGHT_PROBE_TOKENS"

echo
echo "--- memoization ---"

PROBE_KEYS=""
PROBE_DATA=""
MEMO_DIR=$(mktmp)
MEMO_COUNT="$MEMO_DIR/count"
: >"$MEMO_COUNT"
{
    printf '#!/bin/bash\n'
    printf 'printf "%%s\\n" "$*" >> %s\n' "$MEMO_COUNT"
    printf 'printf "Commands:\\n  add  Store\\n  get  Retrieve\\n\\nOptions:\\n  -h, --help  Print help\\n"\n'
} >"$MEMO_DIR/tool"
chmod +x "$MEMO_DIR/tool"

preflight_probe_level "koto context" "$MEMO_DIR/tool" context
FIRST="$PREFLIGHT_LEVEL_TOKENS"
preflight_probe_level "koto context" "$MEMO_DIR/tool" context
SECOND="$PREFLIGHT_LEVEL_TOKENS"
MEMO_CALLS=$(wc -l <"$MEMO_COUNT" | tr -d ' ')
assert_eq "a second visit to a level costs no invocation" "1" "$MEMO_CALLS"
assert_eq "a memoized level returns the same tokens" "$FIRST" "$SECOND"
assert_token "the memoized level carries its subcommands" "$SECOND" "add"
assert_token "the memoized level carries its flags" "$SECOND" "--help"
assert_has "the memo key is stored bracketed by newlines" "$PROBE_KEYS" "koto context"
assert_has "the memo value is stored key<TAB>tokens" "$PROBE_DATA" "koto context$(printf '\t')"

echo
echo "--- the bounded probe ---"

FIX=$(mktmp)

# A fast, well-behaved clap-shaped binary.
{
    printf '#!/bin/bash\n'
    printf 'printf "Commands:\\n  add  Store\\n\\nOptions:\\n  -h, --help  Print help\\n"\n'
} >"$FIX/fast"
chmod +x "$FIX/fast"

# A binary that hangs, and forks while doing it: the `sleep` is a child, so a
# TERM to the fixture alone leaves it holding the capture pipe.
{
    printf '#!/bin/bash\n'
    printf '%q %s &\n' "$OWN_SLEEP" "$HANG_SECS"
    printf 'wait\n'
} >"$FIX/hang"
chmod +x "$FIX/hang"

# A binary that writes without stopping.
{
    printf '#!/bin/bash\n'
    printf 'exec yes "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"\n'
} >"$FIX/flood"
chmod +x "$FIX/flood"

# A binary whose stderr names a flag its stdout does not advertise.
{
    printf '#!/bin/bash\n'
    printf 'printf "Options:\\n  --stderr-only  Print help\\n" >&2\n'
    printf 'printf "Options:\\n  -h, --help  Print help\\n"\n'
} >"$FIX/noisy"
chmod +x "$FIX/noisy"

# A binary that reads stdin. With the probe's stdin closed it sees EOF at once
# and prints; with the harness's stdin inherited it would block until the budget
# expired, which is the never-block promise failing quietly.
{
    printf '#!/bin/bash\n'
    printf 'cat\n'
    printf 'printf "Options:\\n  -h, --help  Print help\\n"\n'
} >"$FIX/reader"
chmod +x "$FIX/reader"

# The search the leftover cases rest on: it has to find a sleep the suite
# started and nothing else, or "none left" would pass on a search that sees
# nothing.
"$OWN_SLEEP" "$HANG_SECS" &
CONTROL=$!
I=0
while [ "$I" -lt 20 ] && [ -z "$(own_sleeps "$HANG_SECS")" ]; do
    sleep 0.1
    I=$(( I + 1 ))
done
assert_eq "the search for leftovers finds a sleep the suite started, by its id" "$CONTROL" "$(own_sleeps "$HANG_SECS")"
stop_own_sleeps "$HANG_SECS"
# Whether the stop worked is read from the sleep itself, by its own id, so a
# broken search can't answer for it. After that the sleep is killed by its id,
# whatever ps said: without the kill, a ps, a search or a stop that does
# nothing would leave the wait below to last as long as the sleep.
control_runs() { [ "$(ps -ww -o args= -p "$CONTROL" 2>/dev/null)" = "$OWN_SLEEP $HANG_SECS" ]; }
I=0
while [ "$I" -lt 20 ] && control_runs; do
    sleep 0.1
    I=$(( I + 1 ))
done
assert_eq "and stops it through that search" "stopped" "$(control_runs && echo running || echo stopped)"
kill -KILL "$CONTROL" 2>/dev/null
wait "$CONTROL" 2>/dev/null
assert_eq "and nothing once that sleep is stopped" "" "$(own_sleeps "$HANG_SECS")"

PROBE_KEYS=""
PROBE_DATA=""
preflight_probe_capture "$FIX/reader"
assert_eq "a probe that reads stdin sees EOF instead of blocking" "ok" "$PREFLIGHT_PROBE_OUTCOME"

# A stand-in for the watchdog's sleep that says what happened. It logs `start`
# and `end` around the wait, so an `end` in the log means that wait ran out
# before the probe returned; the watchdog is killed in the middle of it
# otherwise. It also writes one line to its standard output, before the `start`:
# a watchdog that still holds the capture pipe puts that line into the probe's
# text.
WAIT_LOG="$FIX/waits"
REC_SLEEP="$FIX/recorded-sleep"
{
    printf '#!/bin/bash\n'
    printf 'printf "watchdog-output\\n"\n'
    printf 'printf "start %%s\\n" "$1" >>%q\n' "$WAIT_LOG"
    printf '%q "$1" || exit\n' "$OWN_SLEEP"
    printf 'printf "end %%s\\n" "$1" >>%q\n' "$WAIT_LOG"
} >"$REC_SLEEP"
chmod +x "$REC_SLEEP"
waited_out() { grep -q '^end ' "$WAIT_LOG"; }

# preflight_probe_returns_at_call_speed
#
# Three questions, because each sees a break the others miss. The first asks
# whether any of eight probes waited out its budget, which it can tell however
# slow the host is. The second asks whether the watchdog's sleep still had the
# capture pipe: the KILL that stops the watchdog hides that defect from every
# clock. The third compares eight probes with eight bare calls, so it catches a
# stall of any origin that is large next to a call on this host, in every probe
# or in some of them. It comes last, and only when the first found nothing: five
# rounds of probes that each wait out a budget would take the suite 20 minutes.
PROBE_KEYS=""
PROBE_DATA=""
preflight_probe_capture "$FIX/fast"
assert_eq "preflight_probe_returns_at_call_speed: the fast probe is usable" "ok" "$PREFLIGHT_PROBE_OUTCOME"

# guard_on, guard_off: a hung probe whose child outlives the kill returns only
# when that child ends. The guard ends the child of $FIX/hang, after GUARD_SECS,
# and leaves a mark, so the suite goes on. It is stopped with a KILL: a subshell
# that gets a TERM as it starts can still run this suite's own EXIT trap.
GUARD_MARK="$FIX/guard-fired"
guard_on() {
    rm -f "$GUARD_MARK"
    ( "$OWN_SLEEP" "$GUARD_SECS"; : >"$GUARD_MARK"; stop_own_sleeps "$HANG_SECS" ) &
    GUARD=$!
}
guard_off() {
    kill -KILL "$GUARD" 2>/dev/null
    wait "$GUARD" 2>/dev/null
    stop_own_sleeps "$GUARD_SECS"
}

# bare_call <ms>: the programs a probe starts, with no watchdog to wait for, and
# always with $FIX/fast. It doesn't wait <ms>, the wait its probe is meant to
# make: above 0 that probe runs out its budget and then runs `ps`, whose cost
# grows with the number of processes on the host, so the bare call runs it too.
bare_call() {
    if [ "$1" -gt 0 ] && [ -n "$PREFLIGHT_PROBE_PS" ]; then
        "$PREFLIGHT_PROBE_PS" -o pgid= -p "$$" >/dev/null 2>&1
    fi
    : "$(
        {
            "$PREFLIGHT_PROBE_SLEEP" 0 >/dev/null 2>&1 &
            "$FIX/fast" --help </dev/null 2>/dev/null &
            wait
        } | "$PREFLIGHT_PROBE_HEAD" -c 65537
    )"
}

# keeps_pace <case> <fixture> <outcome> <ms> <count>: passes when <count> probes of
# the fixture take less than <ms> plus four times as many bare calls. <ms> is the
# wait the probes are meant to make. Four leaves room for the subshells and
# signals the bare call doesn't have.
#
# One such round is enough. A stall that recurs within <count> probes is there in
# every round; a busy moment on the host isn't. Both sides hold one start of the
# clock's own python3. The bare call has no time limit, so nothing is compared
# unless the bounded probes above have answered in time (PACE_READY). Only a
# probe with a wait to make, <ms> above 0, is one of $FIX/hang and needs the
# guard.
PACE_READY=$PREFLIGHT_PROBE_OUTCOME
keeps_pace() {
    local name="$1" fixture="$2" want="$3" allowed="$4" count="$5"
    local round=0 pairs="" why="" i t0 t1 t2 bare probe
    [ -n "$PY" ] && [ "$PACE_READY" = "ok" ] || return 0
    while [ "$round" -lt 5 ] && [ -z "$why" ]; do
        t0=$(now_ms)
        i=0
        while [ "$i" -lt "$count" ]; do
            bare_call "$allowed"
            i=$(( i + 1 ))
        done
        t1=$(now_ms)
        [ "$allowed" -eq 0 ] || guard_on
        i=0
        while [ "$i" -lt "$count" ] && [ -z "$why" ]; do
            preflight_probe_capture "$fixture"
            [ "$PREFLIGHT_PROBE_OUTCOME" = "$want" ] || why="a probe's outcome was $PREFLIGHT_PROBE_OUTCOME, not $want"
            i=$(( i + 1 ))
        done
        t2=$(now_ms)
        if [ "$allowed" -gt 0 ]; then
            guard_off
            [ ! -e "$GUARD_MARK" ] || why="the guard had to end the probe's child"
        fi
        bare=$(( t1 - t0 ))
        probe=$(( t2 - t1 ))
        pairs="$pairs $probe/$bare"
        round=$(( round + 1 ))
        if [ -z "$why" ] && [ "$probe" -lt $(( allowed + bare * 4 )) ]; then
            pass "$name: $count probe(s) took ${probe}ms, against ${bare}ms for as many bare calls"
            return 0
        fi
    done
    fail "$name: ${why:-in $round rounds $count probe(s) never took less than ${allowed}ms plus four times as many bare calls}; probe/bare in ms:$pairs"
}

SAVED_SLEEP=$PREFLIGHT_PROBE_SLEEP
PREFLIGHT_PROBE_SLEEP=$REC_SLEEP
: >"$WAIT_LOG"
I=0
while [ "$I" -lt 8 ] && ! waited_out; do
    preflight_probe_capture "$FIX/fast"
    I=$(( I + 1 ))
done
if waited_out; then
    fail "preflight_probe_returns_at_call_speed: probe $I of a fast binary returned only after its whole budget ran out"
    PACE_READY=no
else
    pass "preflight_probe_returns_at_call_speed: eight probes returned and none waited out its budget"
fi

# This stand-in answers once the watchdog's sleep has started, so that sleep
# has had its chance to write to the capture. The count only ends a loop that
# no watchdog would.
{
    printf '#!/bin/bash\n'
    printf 'i=0\n'
    printf 'while [ ! -s %q ] && [ "$i" -lt 500 ]; do sleep 0.05; i=$(( i + 1 )); done\n' "$WAIT_LOG"
    printf 'printf "Options:\\n  -h, --help  Print help\\n"\n'
} >"$FIX/after-watchdog"
chmod +x "$FIX/after-watchdog"
: >"$WAIT_LOG"
preflight_probe_capture "$FIX/after-watchdog"
assert_eq "preflight_probe_returns_at_call_speed: the watchdog's sleep was running when that probe returned" \
    "start $PREFLIGHT_PROBE_BUDGET" "$(cat "$WAIT_LOG")"
assert_has "preflight_probe_returns_at_call_speed: that probe captured the stand-in's text" \
    "$PREFLIGHT_PROBE_TEXT" "--help"
assert_lacks "preflight_probe_returns_at_call_speed: the watchdog doesn't hold the capture pipe" \
    "$PREFLIGHT_PROBE_TEXT" "watchdog-output"
PREFLIGHT_PROBE_SLEEP=$SAVED_SLEEP

keeps_pace "preflight_probe_returns_at_call_speed" "$FIX/fast" ok 0 8

# preflight_probe_leaves_no_sleep
#
# A probe that returns stops its watchdog, and the watchdog's sleep with it.
# A TERM to the watchdog alone ended the subshell and left the sleep to run out
# the budget under pid 1, one per probe. The watchdog runs this run's own sleep
# here, so the count sees only this suite's sleeps, and it is taken as soon as
# the probes return: a leftover sleep is still running then, for the whole
# budget.
SAVED_BUDGET=$PREFLIGHT_PROBE_BUDGET
SAVED_SLEEP=$PREFLIGHT_PROBE_SLEEP
PREFLIGHT_PROBE_BUDGET=$WATCHDOG_SECS
PREFLIGHT_PROBE_SLEEP=$OWN_SLEEP
I=0
while [ "$I" -lt 4 ]; do
    PROBE_KEYS=""
    PROBE_DATA=""
    preflight_probe_capture "$FIX/fast"
    I=$(( I + 1 ))
done
LEFT=$(own_sleeps "$WATCHDOG_SECS" | grep -c .)
assert_eq "preflight_probe_leaves_no_sleep: the probes were usable" "ok" "$PREFLIGHT_PROBE_OUTCOME"
assert_eq "preflight_probe_leaves_no_sleep: the probes kept this run's own sleep for their watchdogs" "$OWN_SLEEP" "$PREFLIGHT_PROBE_SLEEP"
if [ "$LEFT" -eq 0 ]; then
    pass "preflight_probe_leaves_no_sleep: four bounded probes left no watchdog sleep running"
else
    fail "preflight_probe_leaves_no_sleep: four bounded probes left $LEFT watchdog sleep(s) running for the whole budget"
fi
stop_own_sleeps "$WATCHDOG_SECS"
PREFLIGHT_PROBE_BUDGET=$SAVED_BUDGET
PREFLIGHT_PROBE_SLEEP=$SAVED_SLEEP

# preflight_probe_kills_a_hung_binary
#
# A probe whose child still holds the pipe returns only when that child ends.
# The guard ends it, well after the 1s budget: a probe that needed the guard is
# the defect.
PROBE_KEYS=""
PROBE_DATA=""
PREFLIGHT_PROBE_BUDGET=1
PREFLIGHT_PROBE_SLEEP=$REC_SLEEP
: >"$WAIT_LOG"
guard_on
preflight_probe_capture "$FIX/hang"
guard_off
PREFLIGHT_PROBE_SLEEP=$SAVED_SLEEP
assert_eq "preflight_probe_kills_a_hung_binary: the outcome is a timeout" "timeout" "$PREFLIGHT_PROBE_OUTCOME"
# The whole log: the budget, and after the TERM the grace, which may be cut
# short or not reached. Any other wait there delays every timeout.
WAITS=$(squash_ws "$(cat "$WAIT_LOG")")
case "$WAITS" in
    "start 1 end 1" | \
    "start 1 end 1 start $PREFLIGHT_PROBE_GRACE" | \
    "start 1 end 1 start $PREFLIGHT_PROBE_GRACE end $PREFLIGHT_PROBE_GRACE")
        pass "preflight_probe_kills_a_hung_binary: the watchdog waited its 1s budget and nothing else but the grace" ;;
    *)
        fail "preflight_probe_kills_a_hung_binary: the watchdog should wait its 1s budget, then at most the ${PREFLIGHT_PROBE_GRACE}s grace; it logged [$WAITS]" ;;
esac
if [ ! -e "$GUARD_MARK" ]; then
    pass "preflight_probe_kills_a_hung_binary: the probe returned by itself once the watchdog fired"
    keeps_pace "preflight_probe_kills_a_hung_binary" "$FIX/hang" timeout 1000 1
else
    fail "preflight_probe_kills_a_hung_binary: the probe returned only once the guard stopped its child; either a descendant still holds the capture pipe or the watchdog never signalled"
fi
sleep 1
if [ -n "$(own_sleeps "$HANG_SECS")" ]; then
    fail "preflight_probe_kills_a_hung_binary: a child of the probe survived the run"
    stop_own_sleeps "$HANG_SECS"
else
    pass "preflight_probe_kills_a_hung_binary: no child of the probe survived the run"
fi
PREFLIGHT_PROBE_BUDGET=$SAVED_BUDGET

# The byte cap, and that hitting it is inconclusive rather than empty output
# that could be read as a level advertising nothing.
PROBE_KEYS=""
PROBE_DATA=""
PREFLIGHT_PROBE_SLEEP=$REC_SLEEP
: >"$WAIT_LOG"
preflight_probe_capture "$FIX/flood"
PREFLIGHT_PROBE_SLEEP=$SAVED_SLEEP
assert_eq "a probe that writes past the cap is inconclusive" "overcap" "$PREFLIGHT_PROBE_OUTCOME"
assert_eq "an over-cap read keeps no text, so nothing can be extracted from it" "" "$PREFLIGHT_PROBE_TEXT"
if waited_out; then
    fail "the byte cap did not bound a runaway writer: the probe returned only after its whole budget ran out"
else
    pass "the byte cap bounds a runaway writer before its budget runs out"
    keeps_pace "the byte cap" "$FIX/flood" overcap 0 1
fi

echo
echo "--- inconclusive is not a finding ---"

PROBE_KEYS=""
PROBE_DATA=""
PROBE_EMITTED=""
PREFLIGHT_PROBE_BUDGET=1
OUT=$(preflight_check_surface "work-on" "koto" "context add" "-" "$FIX/hang" 2>&1)
assert_has "the inconclusive block says the probe did not complete" "$OUT" "did not complete"
assert_has "the inconclusive block names the tool" "$OUT" "koto"
assert_lacks "an inconclusive probe never reports a missing subcommand" \
    "$OUT" "does not have the subcommand"
assert_lacks "an inconclusive probe never reports a missing flag" \
    "$OUT" "does not advertise the flag"
assert_has "the inconclusive block says no surface claim is made" "$OUT" "makes no claim"
PREFLIGHT_PROBE_BUDGET=$SAVED_BUDGET

PROBE_KEYS=""
PROBE_DATA=""
PROBE_EMITTED=""
OUT=$(preflight_check_surface "work-on" "koto" "-" "--stderr-only" "$FIX/noisy" 2>&1)
assert_has "preflight_probe_never_reads_stderr: a flag advertised only on stderr is reported missing" \
    "$OUT" "does not advertise the flag --stderr-only"
assert_lacks "preflight_probe_never_reads_stderr: no stderr text is echoed into the report" \
    "$OUT" "Print help"

echo
echo "--- surface gaps ---"

PROBE_KEYS=""
PROBE_DATA=""
PROBE_EMITTED=""
{
    printf '#!/bin/bash\n'
    printf 'case "$*" in\n'
    printf '  "--help") printf "Commands:\\n  context  Content context\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
    printf '  "context --help") printf "Commands:\\n  add  Store\\n  get  Retrieve\\n  exists  Check\\n  list  List\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
    printf '  "context add --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
    printf '  *) printf "error: unrecognized subcommand\\n" >&2; exit 2 ;;\n'
    printf 'esac\n'
} >"$FIX/koto"
chmod +x "$FIX/koto"

OUT=$(preflight_check_surface "work-on" "koto" "context remove" "-" "$FIX/koto" 2>&1)
assert_has "a missing subcommand is named as such" "$OUT" "does not have the subcommand"
assert_has "the missing subcommand block names the declared path" "$OUT" "koto context remove"
assert_has "the missing subcommand block lists what the level does advertise" "$OUT" "advertises:"
assert_has "the advertised list carries the level's real subcommands" "$OUT" "add, get, exists, list"
assert_has "the block closes on the bound a surface probe has" \
    "$(prose "$OUT")" "cannot tell you whether any released koto has \`koto context remove\`"
assert_lacks "the advertised list carries no flags" "$OUT" "--help,"

PROBE_KEYS=""
PROBE_DATA=""
PROBE_EMITTED=""
OUT=$(preflight_check_surface "work-on" "koto" "context add" "-" "$FIX/koto" 2>&1)
assert_eq "a satisfied subcommand path emits nothing" "" "$OUT"

PROBE_KEYS=""
PROBE_DATA=""
PROBE_EMITTED=""
OUT=$(preflight_check_surface "work-on" "koto" "context add" "--from-file" "$FIX/koto" 2>&1)
assert_has "a missing flag is named as such" "$OUT" "does not advertise the flag --from-file"
assert_has "the missing flag block names the level that does exist" "$OUT" "koto context add"

PROBE_KEYS=""
PROBE_DATA=""
PROBE_EMITTED=""
OUT=$(preflight_check_surface "roadmap" "shirabe" "-" "-" "$FIX/koto" 2>&1)
assert_eq "a tool-only record probes nothing and says nothing" "" "$OUT"

# A tool whose --help is not in clap's layout advertises nothing this extractor
# can read, and an empty extraction must not become a missing-flag finding.
{
    printf '#!/bin/bash\n'
    printf 'printf "usage: notclap [--arg value]\\n\\nA hand-rolled help page. Use --arg to pass a value.\\n"\n'
} >"$FIX/notclap"
chmod +x "$FIX/notclap"
PROBE_KEYS=""
PROBE_DATA=""
PROBE_EMITTED=""
OUT=$(preflight_check_surface "explore" "jq" "-" "--arg" "$FIX/notclap" 2>&1)
assert_lacks "a non-clap help page never produces a missing-flag finding" \
    "$(prose "$OUT")" "does not advertise the flag"
assert_has "a non-clap help page is reported as unreadable, not as absent surface" \
    "$(prose "$OUT")" "cannot read"

echo
echo "--- end to end ---"

# new_root -- a throwaway plugin root carrying the real scripts under test.
new_root() {
    local root
    root=$(mktmp)
    mkdir -p "$root/.claude-plugin" "$root/scripts/lib" "$root/skills"
    printf '{"name":"shirabe","version":"0.0.0-test"}\n' >"$root/.claude-plugin/plugin.json"
    cp "$ENTRY" "$root/scripts/skill-preflight.sh"
    cp "$REPO/scripts/lib/preflight-read.sh" "$root/scripts/lib/preflight-read.sh"
    cp "$REPO/scripts/lib/preflight-resolve.sh" "$root/scripts/lib/preflight-resolve.sh"
    cp "$REPO/scripts/lib/preflight-probe.sh" "$root/scripts/lib/preflight-probe.sh"
    # What ships: the minimum check runs one `koto version` per load, and the
    # counts below include it.
    cp "$REPO/scripts/lib/preflight-minimum.sh" "$root/scripts/lib/preflight-minimum.sh"
    cp "$REPO/scripts/assert-koto-floor.sh" "$root/scripts/assert-koto-floor.sh"
    cp "$REPO/scripts/lib/tool-routes.tsv" "$root/scripts/lib/tool-routes.tsv"
    printf '%s' "$root"
}

# write_decl <root> <skill> <record>...
#
# Records are written through `printf '%b'`, so `\t` in an argument becomes a
# real tab. Writing tabs any other way is how a declaration fixture silently
# stops testing the format it claims to. The schema line is written here rather
# than passed by every caller, because a fixture that forgets it fails at the
# reader and every surface assertion downstream becomes vacuous.
write_decl() {
    local root="$1" skill="$2"
    shift 2
    mkdir -p "$root/skills/$skill"
    printf '#schema\tskill-requires/v1\n' >"$root/skills/$skill/requires.tsv"
    local line
    for line in "$@"; do
        printf '%b\n' "$line" >>"$root/skills/$skill/requires.tsv"
    done
}

# The counting shims. Each records its full argv, one invocation per line, so a
# case can count calls and assert that every one of them ended in --help.
BIN=$(mktmp)
CALLS="$BIN/calls"
: >"$CALLS"

{
    printf '#!/bin/bash\n'
    printf 'printf "koto %%s\\n" "$*" >> %s\n' "$CALLS"
    printf 'case "$*" in\n'
    printf '  "--help") printf "Commands:\\n  init  Init\\n  next  Next\\n  context  Context\\n  decisions  Decisions\\n  overrides  Overrides\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
    printf '  "version") printf "koto 999.0.0 (0000000 2026-01-01T00:00:00Z)\\n" ;;\n'
    printf '  "init --help") printf "Options:\\n      --template <TEMPLATE>  Template\\n  -h, --help  Print help\\n" ;;\n'
    printf '  "next --help") printf "Options:\\n      --json  JSON\\n  -h, --help  Print help\\n" ;;\n'
    printf '  "context --help") printf "Commands:\\n  add  Store\\n  get  Get\\n  exists  Exists\\n  list  List\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
    printf '  "decisions --help") printf "Commands:\\n  record  Record\\n  list  List\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
    printf '  "decisions record --help") printf "Options:\\n      --rationale <R>  Why\\n  -h, --help  Print help\\n" ;;\n'
    printf '  "overrides --help") printf "Commands:\\n  record  Record\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
    printf '  *) printf "error: unrecognized subcommand\\n" >&2; exit 2 ;;\n'
    printf 'esac\n'
} >"$BIN/koto"
chmod +x "$BIN/koto"

{
    printf '#!/bin/bash\n'
    printf 'printf "shirabe %%s\\n" "$*" >> %s\n' "$CALLS"
    printf 'case "$*" in\n'
    printf '  "--help") printf "Commands:\\n  validate  Validate\\n  roadmap  Roadmap\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
    printf '  "validate --help") printf "Options:\\n      --lifecycle-chain <DOC>\\n          Chain-targeted\\n      --mode <MODE>\\n          Posture\\n  -h, --help\\n          Print help\\n" ;;\n'
    printf '  "roadmap --help") printf "Commands:\\n  populate  Populate. Pass \\140--issues\\140 to create issues; \\140--no-issues\\140 names the default\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
    printf '  "roadmap populate --help") printf "Options:\\n      --issues\\n          Issue-creating mode\\n      --no-issues\\n          Issueless mode\\n  -h, --help\\n          Print help\\n" ;;\n'
    printf '  "validate --format json --check FC23 -- "*) printf "{\\"schema_version\\":\\"shirabe-validate/v1\\"}\\n" ;;\n'
    printf '  *) printf "error: unrecognized subcommand\\n" >&2; exit 2 ;;\n'
    printf 'esac\n'
} >"$BIN/shirabe"
chmod +x "$BIN/shirabe"

for T in gh git jq; do
    {
        printf '#!/bin/bash\n'
        printf 'printf "%s %%s\\n" "$*" >> %s\n' "$T" "$CALLS"
        printf 'printf "usage\\n"\n'
    } >"$BIN/$T"
    chmod +x "$BIN/$T"
done

RUN_OUT=""
RUN_BYTES=0
RUN_RC=0
run_preflight() {
    local root="$1" skill="$2" capture
    capture=$(mktmp)/capture
    RUN_RC=0
    (
        cd "$REPO" || exit 111
        PATH="$BIN:/usr/bin:/bin"
        export PATH
        SHIRABE_PREFLIGHT_ROOTS="/nonexistent"
        export SHIRABE_PREFLIGHT_ROOTS
        CLAUDE_PLUGIN_ROOT="$root"
        export CLAUDE_PLUGIN_ROOT
        "$BASH_BIN" "$root/scripts/skill-preflight.sh" "$skill"
    ) >"$capture" 2>&1 || RUN_RC=$?
    RUN_BYTES=$(wc -c <"$capture" | tr -d ' ')
    RUN_OUT=$(cat "$capture")
    if [ "$RUN_RC" -ne 0 ]; then
        fail "$skill: the check exited $RUN_RC; it must exit 0 on every path"
    fi
}

# A /work-on-shaped declaration: ten distinct levels, nine --help calls, and
# the one `koto version` the minimum check makes.
ROOT=$(new_root)
write_decl "$ROOT" "work-on" \
    'koto\tinit\t--template\talways' \
    'koto\tnext\t--json\talways' \
    'koto\tcontext add\t-\talways' \
    'koto\tcontext get\t-\talways' \
    'koto\tcontext exists\t-\talways' \
    'koto\tdecisions record\t--rationale\talways' \
    'koto\toverrides record\t-\talways' \
    'shirabe\tvalidate\t--lifecycle-chain,--mode\talways' \
    'gh\t-\t-\talways' \
    'git\t-\t-\talways' \
    'jq\t-\t-\talways'

: >"$CALLS"
run_preflight "$ROOT" "work-on"
WORK_ON_CALLS=$(wc -l <"$CALLS" | tr -d ' ')
assert_eq "a /work-on-shaped declaration is silent on a satisfied host" "0" "$RUN_BYTES"
assert_eq "a /work-on-shaped declaration costs ten calls: nine --help and one koto version" "10" "$WORK_ON_CALLS"
assert_has "the memoized path probes koto context once" "$(cat "$CALLS")" "koto context --help"
assert_lacks "a leaf with no declared flag is never probed" "$(cat "$CALLS")" "koto context add --help"

NON_HELP=$(grep -v -- '--help$' <"$CALLS" || true)
assert_eq "every call ends in --help except exactly one koto version, and no declared subcommand runs" "koto version" "$NON_HELP"

# A /scope-shaped declaration: three --help calls, one koto version, and the
# one `validate --check FC23` probe /scope's document gates need.
ROOT=$(new_root)
write_decl "$ROOT" "scope" \
    'shirabe\tvalidate\t--mode\talways' \
    'koto\tnext\t-\talways'
: >"$CALLS"
run_preflight "$ROOT" "scope"
SCOPE_CALLS=$(wc -l <"$CALLS" | tr -d ' ')
assert_eq "a /scope-shaped declaration is silent on a satisfied host" "0" "$RUN_BYTES"
assert_eq "a /scope-shaped declaration costs five calls: three --help, one koto version and one check-code probe" "5" "$SCOPE_CALLS"
assert_has "the /scope probe asks for FC23" "$(cat "$CALLS")" "shirabe validate --format json --check FC23 -- "

# The regression fixtures, end to end: a known-present flag in each clap layout
# passes, and a known-absent one is reported. A help-rendering change fails here
# loudly instead of under-reporting.
ROOT=$(new_root)
write_decl "$ROOT" "roadmap" \
    'shirabe\troadmap populate\t--no-issues,--issues\talways'
: >"$CALLS"
run_preflight "$ROOT" "roadmap"
assert_eq "a known-present flag in the wrapped layout is satisfied" "0" "$RUN_BYTES"

ROOT=$(new_root)
write_decl "$ROOT" "roadmap" \
    'shirabe\troadmap\t--no-issues\talways'
: >"$CALLS"
run_preflight "$ROOT" "roadmap"
assert_has "a flag named only in a description is reported absent at that level" \
    "$(prose "$RUN_OUT")" "does not advertise the flag --no-issues"

ROOT=$(new_root)
write_decl "$ROOT" "work-on" \
    'koto\tcontext remove\t-\talways'
: >"$CALLS"
run_preflight "$ROOT" "work-on"
assert_has "a missing subcommand is reported end to end" "$RUN_OUT" "does not have the subcommand"
assert_has "the end-to-end block names the skill" "$RUN_OUT" "shirabe /work-on"
assert_has "the end-to-end block lists what the level advertises" "$RUN_OUT" "advertises:"

# A hung tool named by several records produces one block, not one per record.
ROOT=$(new_root)
cp "$FIX/hang" "$BIN/koto.hang"
HANGBIN=$(mktmp)
cp "$FIX/hang" "$HANGBIN/koto"
write_decl "$ROOT" "work-on" \
    'koto\tinit\t-\talways' \
    'koto\tnext\t-\talways' \
    'koto\tcontext add\t-\talways'
: >"$CALLS"
RUN_RC=0
CAPTURE=$(mktmp)/capture
(
    cd "$REPO" || exit 111
    PATH="$HANGBIN:/usr/bin:/bin"
    export PATH
    SHIRABE_PREFLIGHT_ROOTS="/nonexistent"
    export SHIRABE_PREFLIGHT_ROOTS
    SHIRABE_PREFLIGHT_BUDGET=1
    export SHIRABE_PREFLIGHT_BUDGET
    CLAUDE_PLUGIN_ROOT="$ROOT"
    export CLAUDE_PLUGIN_ROOT
    "$BASH_BIN" "$ROOT/scripts/skill-preflight.sh" "work-on"
) >"$CAPTURE" 2>&1 || RUN_RC=$?
RUN_OUT=$(cat "$CAPTURE")
if [ "$RUN_RC" -ne 0 ]; then
    fail "hung tool: the check exited $RUN_RC; it must exit 0 on every path"
fi
BLOCKS=$(grep -c "could not be checked" <"$CAPTURE" || true)
assert_eq "a hung tool named by three records produces one block" "1" "$BLOCKS"
assert_lacks "a hung tool never produces a missing-subcommand finding" \
    "$RUN_OUT" "does not have the subcommand"
stop_own_sleeps "$HANG_SECS"

# The default budget, with SHIRABE_PREFLIGHT_BUDGET unset: every other case sets
# the variable, so only this one sees what a skill's load really uses. The
# stand-in answers after 10 seconds, so with the default gone or far larger this
# case fails instead of hanging.
SLOWBIN=$(mktmp)
{
    printf '#!/bin/bash\n'
    printf 'sleep 10\n'
    printf 'printf "Commands:\\n  init  Init\\n\\nOptions:\\n  -h, --help  Print help\\n"\n'
} >"$SLOWBIN/koto"
chmod +x "$SLOWBIN/koto"
ROOT=$(new_root)
# Without the minimum check the --help probe is the first one made, and its
# report is the one that names the number of seconds.
rm -f "$ROOT/scripts/lib/preflight-minimum.sh"
write_decl "$ROOT" "work-on" 'koto\tinit\t-\talways'
RUN_RC=0
CAPTURE=$(mktmp)/capture
(
    cd "$REPO" || exit 111
    PATH="$SLOWBIN:/usr/bin:/bin"
    export PATH
    SHIRABE_PREFLIGHT_ROOTS="/nonexistent"
    export SHIRABE_PREFLIGHT_ROOTS
    unset SHIRABE_PREFLIGHT_BUDGET
    CLAUDE_PLUGIN_ROOT="$ROOT"
    export CLAUDE_PLUGIN_ROOT
    "$BASH_BIN" "$ROOT/scripts/skill-preflight.sh" "work-on"
) >"$CAPTURE" 2>&1 || RUN_RC=$?
assert_eq "the default budget: the check exits 0" "0" "$RUN_RC"
assert_has "the default budget ends a probe that doesn't answer in time" \
    "$(cat "$CAPTURE")" "\`koto --help\` did not finish within the 2-second budget"

# --- the koto floor /scope and /execute declare ------------------------------
#
# The tool-declaration policy allows no version number, so /scope's and
# /execute's koto floor is the `koto init` entry-flag surface their shared
# entry script (scripts/koto-open.sh) passes. These cases take the SHIPPED
# declarations' koto records -- read out of the committed requires.tsv, not
# retyped -- and run them against a koto whose `init --help` predates those
# flags, then against one that has them. The rest of each declaration is
# covered on a provisioned host by preflight-report_test.sh's shipped-
# declarations case; here only koto varies, so a finding can only be about
# koto.
#
# koto_stub <dir> <init-options> -- a koto answering every level the two
# declarations probe, with <init-options> as `init --help`'s option lines.
koto_stub() {
    local dir="$1" init_opts="$2"
    mkdir -p "$dir"
    {
        printf '#!/bin/bash\n'
        printf 'case "$*" in\n'
        # Above any minimum, so these cases stay about surface.
        printf '  "version") printf "koto 999.0.0 (0000000 2026-01-01T00:00:00Z)\\n" ;;\n'
        printf '  "--help") printf "Commands:\\n  init  Init\\n  next  Next\\n  status  Status\\n  session  Session\\n  context  Context\\n  workflows  Workflows\\n  rewind  Rewind\\n  decisions  Decisions\\n  cancel  Cancel\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "init --help") printf "Options:\\n%s  -h, --help  Print help\\n" ;;\n' "$init_opts"
        printf '  "next --help") printf "Options:\\n      --with-data <DATA>  Evidence\\n      --no-cleanup  Keep\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "status --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "workflows --help") printf "Options:\\n      --roots  Roots\\n      --children <NAME>  Children\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "session --help") printf "Commands:\\n  cleanup  Cleanup\\n  dir  Dir\\n  update  Update\\n  origin  Origin\\n  hierarchy  Hierarchy\\n  pin  Pin\\n  list  List\\n  reports  Reports\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
        # /execute's closing step asks whether its session is a child, and
        # where it is.
        printf '  "session list --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "session dir --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        # /execute looks for open questions before it replaces a run.
        printf '  "session reports --help") printf "Options:\\n      --json  JSON\\n  -h, --help  Print help\\n" ;;\n'
        # /execute's --retire-stalled pins and cancels a stalled batch.
        printf '  "session pin --help") printf "Options:\\n      --reason <REASON>  Reason\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "cancel --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "session cleanup --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        # /execute's step groups set a child to run in its step's worktree.
        printf '  "session update --help") printf "Options:\\n      --execution-dir <DIR>  Directory\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "context --help") printf "Commands:\\n  add  Store\\n  get  Get\\n  exists  Exists\\n  remove  Remove\\n  list  List\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "context add --help") printf "Options:\\n      --from-file <FROM_FILE>  File\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "context get --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "context exists --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "context remove --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        # /execute's decide_first, parked steps and continued waiting runs.
        printf '  "context list --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "rewind --help") printf "Options:\\n      --rationale <RATIONALE>  Why\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "session origin --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "session hierarchy --help") printf "Options:\\n      --json  JSON\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "decisions --help") printf "Commands:\\n  history  History\\n  content  Content\\n  attempts  Attempts\\n  list  List\\n  show  Show\\n  open  Open\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "decisions open --help") printf "Options:\\n      --person <PERSON>  Person\\n      --at <SESSION>  Session\\n      --format <FORMAT>  Format\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "decisions history --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "decisions content --help") printf "Commands:\\n  read  Read\\n\\nOptions:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "decisions content read --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "decisions attempts --help") printf "Options:\\n      --in <IN>  Session\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "decisions list --help") printf "Options:\\n      --format <FORMAT>  Format\\n  -h, --help  Print help\\n" ;;\n'
        printf '  "decisions show --help") printf "Options:\\n  -h, --help  Print help\\n" ;;\n'
        printf '  *) printf "error: unrecognized subcommand\\n" >&2; exit 2 ;;\n'
        printf 'esac\n'
    } >"$dir/koto"
    chmod +x "$dir/koto"
}

OLD_INIT='      --template <TEMPLATE>  Template\n      --var <KEY=VALUE>  Variable\n'
NEW_INIT='      --template <TEMPLATE>  Template\n      --var <KEY=VALUE>  Variable\n      --vars-file <PATH>  Vars\n      --replace-terminal  Replace\n      --attach-live  Attach\n      --koto-leg <REQ:LEG>  Leg\n'
OLDKOTO=$(mktmp)
NEWKOTO=$(mktmp)
koto_stub "$OLDKOTO" "$OLD_INIT"
koto_stub "$NEWKOTO" "$NEW_INIT"
# The install route koto's block names is tsuku's, available when tsuku
# resolves and knows koto. A stand-in answers that probe; it is never asked to
# install anything.
printf '#!/bin/sh\n[ "$1" = info ] && [ "$2" = koto ] && exit 0\nexit 1\n' >"$OLDKOTO/tsuku"
chmod +x "$OLDKOTO/tsuku"

# koto_records_root <skill> -- a root carrying only the shipped declaration's
# koto records, under the skill's own name.
koto_records_root() {
    local skill="$1" root
    root=$(new_root)
    # The reporter resolves the install route the block has to name.
    cp "$REPO/scripts/lib/preflight-report.sh" "$root/scripts/lib/preflight-report.sh"
    mkdir -p "$root/skills/$skill"
    grep -E '^(#schema|koto	)' "$REPO/skills/$skill/requires.tsv" >"$root/skills/$skill/requires.tsv"
    printf '%s' "$root"
}

# run_with_koto <root> <skill> <koto-dir>
run_with_koto() {
    local root="$1" skill="$2" kdir="$3" capture
    capture=$(mktmp)/capture
    RUN_RC=0
    (
        cd "$REPO" || exit 111
        PATH="$kdir:/usr/bin:/bin"
        export PATH
        SHIRABE_PREFLIGHT_ROOTS="/nonexistent"
        export SHIRABE_PREFLIGHT_ROOTS
        CLAUDE_PLUGIN_ROOT="$root"
        export CLAUDE_PLUGIN_ROOT
        "$BASH_BIN" "$root/scripts/skill-preflight.sh" "$skill"
    ) >"$capture" 2>&1 || RUN_RC=$?
    RUN_BYTES=$(wc -c <"$capture" | tr -d ' ')
    RUN_OUT=$(cat "$capture")
    if [ "$RUN_RC" -ne 0 ]; then
        fail "$skill: the check exited $RUN_RC; it must exit 0 on every path"
    fi
}

for SKILL in scope execute; do
    INIT_REC=$(grep -E '^koto	init	' "$REPO/skills/$SKILL/requires.tsv" || true)
    for FLAG in --vars-file --attach-live --replace-terminal --koto-leg; do
        case "$INIT_REC" in
            *"$FLAG"*) pass "/$SKILL's koto init record declares $FLAG" ;;
            *) fail "/$SKILL's koto init record does not declare $FLAG: [$INIT_REC]" ;;
        esac
    done
    case "$INIT_REC" in
        *[0-9].[0-9]*) fail "/$SKILL's koto init record carries a version number: [$INIT_REC]" ;;
        *) pass "/$SKILL's koto init record carries no version number" ;;
    esac

    ROOT=$(koto_records_root "$SKILL")
    run_with_koto "$ROOT" "$SKILL" "$OLDKOTO"
    FLAT=$(prose "$RUN_OUT")
    assert_has "an older koto: /$SKILL's preflight prints a block" "$FLAT" "shirabe /$SKILL"
    for FLAG in --vars-file --attach-live --replace-terminal --koto-leg; do
        assert_has "an older koto: /$SKILL's block names the missing koto init flag $FLAG" "$FLAT" "$FLAG"
    done
    assert_has "an older koto: /$SKILL's block names koto init" "$FLAT" "koto init"
    assert_has "an older koto: /$SKILL's block gives the install route" "$FLAT" "tsuku install tsukumogami/koto && . \"\$HOME/.tsuku/env\""

    run_with_koto "$ROOT" "$SKILL" "$NEWKOTO"
    assert_eq "a koto with the entry flags: /$SKILL's koto records print zero bytes" "0" "$RUN_BYTES"

    REAL_KOTO=$(command -v koto 2>/dev/null || true)
    # A koto below shirabe's floor is named by the load-time minimum check
    # whatever flags it has, so the zero-bytes case needs one at the floor.
    if [ -n "$REAL_KOTO" ] && "$REAL_KOTO" init --help 2>/dev/null | grep -q -- '--koto-leg' \
        && KOTO_BIN="$REAL_KOTO" bash "$REPO/scripts/assert-koto-floor.sh" >/dev/null 2>&1; then
        REALKOTO_DIR=$(mktmp)
        ln -s "$REAL_KOTO" "$REALKOTO_DIR/koto"
        run_with_koto "$ROOT" "$SKILL" "$REALKOTO_DIR"
        assert_eq "the installed koto ($("$REAL_KOTO" version 2>/dev/null | head -1)): /$SKILL's koto records print zero bytes" "0" "$RUN_BYTES"
    else
        echo "SKIP: no koto with the entry flags at or above the floor on PATH -- /$SKILL's zero-bytes case against a real koto did not run"
    fi
done

echo
echo "preflight-probe_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
