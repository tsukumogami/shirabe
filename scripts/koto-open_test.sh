#!/usr/bin/env bash
# koto-open_test.sh -- test harness for scripts/koto-open.sh, the shared koto
# entry every koto-backed skill in the tactical chain goes through.
#
# Usage: bash scripts/koto-open_test.sh
#        /bin/bash scripts/koto-open_test.sh     # the bash 3.2 floor
#
# Exit codes:
#   0 -- all cases pass, or koto is absent and the engine-backed cases skipped
#   1 -- one or more cases failed
#
# Two groups, in execution order:
#
#   stand-in cases, which need jq and git but no koto. A stub koto records its
#   argv and a byte copy of the vars file it was handed, and can be told to
#   print a canned response, crash, or hang. These pin what the script does
#   around the one koto call: argument checking, the location rule, removal on
#   every exit path (signals included), what reaches koto, and rendering.
#
#   engine-backed cases, which drive the real koto: the four outcomes and each
#   refusal kind, the request leg recording a refusal, and a no-origin-record
#   session. Without koto the suite skips itself through suite_skip (exit
#   87), like the other engine-backed suites; the CI job that runs this
#   asserts koto is present first, and an undeclared skip under CI fails.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../scripts/lib/process-running-testlib.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
OPEN="$SCRIPT_DIR/koto-open.sh"
BASH_BIN=$(command -v "${BASH:-bash}")

PASS_COUNT=0
FAIL_COUNT=0

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

pass() { printf "${GREEN}PASS${NC}: %s\n" "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf "${RED}FAIL${NC}: %s\n" "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

[ -f "$OPEN" ] || { echo "FAIL: koto-open.sh not found at $OPEN" >&2; exit 1; }

command -v jq >/dev/null 2>&1 || {
    suite_skip "jq not on PATH -- koto-open.sh needs it, no case ran"
}
command -v git >/dev/null 2>&1 || {
    suite_skip "git not on PATH -- the location cases need it, no case ran"
}

# The system tools the stub and the script need, without the developer's koto.
# PATH for stand-in runs is this directory plus the system dirs, so a koto on
# the developer's PATH can never answer a stand-in case.
REAL_JQ=$(command -v jq)
REAL_GIT=$(command -v git)

T=$(mktemp -d "${TMPDIR:-/tmp}/koto-open-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
cleanup() { case "${T:-}" in */koto-open-test.*) rm -rf "$T" ;; esac; return 0; }
ktg_on_exit cleanup

export HOME="$T/home"
# The engine cases create, replace and move sessions, so they must never reach
# the caller's own store. HOME alone doesn't redirect koto: KOTO_SESSIONS_BASE
# names a store outright, a run under a koto session inherits it and
# KOTO_TICK_SESSION, and the KOTO_SESSION_* settings can point koto at a cloud
# bucket. All of them are cleared, and the engine cases check below that koto's
# session directory lies under this suite's tmp before they run.
unset KOTO_SESSIONS_BASE KOTO_TICK_SESSION
for v in $(env | sed -n 's/^\(KOTO_SESSION_[A-Za-z0-9_]*\)=.*/\1/p'); do
    unset "$v"
done
# The argv cases below pin koto-open.sh's call with the legacy-environment knob
# off unless a case turns it on; a knob exported by the caller would change it.
# Temporary, #483.
unset SHIRABE_KOTO_LEGACY_ENVIRONMENT
mkdir -p "$HOME"

TOOLS="$T/tools"
mkdir -p "$TOOLS"
ln -s "$REAL_JQ" "$TOOLS/jq"
ln -s "$REAL_GIT" "$TOOLS/git"

# The work tree the location rule is measured against, and the directory every
# run starts in.
REPO="$T/repo"
mkdir -p "$REPO/sub"
git -C "$REPO" init -q
printf 'tracked\n' >"$REPO/tracked.json"
git -C "$REPO" add tracked.json
git -C "$REPO" -c user.name=t -c user.email=t@example.invalid commit -q -m init

OUTSIDE="$T/outside"
mkdir -p "$OUTSIDE"

# --- the stand-in koto -------------------------------------------------------
#
# STUB_MODE: ok (default, prints a created outcome), canned (prints
# $STUB_RESPONSE, exits $STUB_RC), crash (kills itself with SIGSEGV), hang
# (records its pid and sleeps).
STUB_DIR="$T/stubbin"
mkdir -p "$STUB_DIR"
STUB_LOG="$T/stub-argv"
STUB_VARS="$T/stub-vars"
cat >"$STUB_DIR/koto" <<'STUB'
#!/bin/bash
: >"$STUB_LOG"
for a in "$@"; do printf '%s\n' "$a" >>"$STUB_LOG"; done
prev=""
for a in "$@"; do
    if [ "$prev" = "--vars-file" ]; then cat "$a" >"$STUB_VARS" 2>/dev/null; fi
    prev="$a"
done
case "${STUB_MODE:-ok}" in
    ok) printf '{"name":"x","outcome":"created","state":"work"}\n' ;;
    canned) printf '%s\n' "$STUB_RESPONSE"; exit "${STUB_RC:-0}" ;;
    crash) kill -SEGV $$ ;;
    hang) printf '%s\n' "$$" >"$STUB_LOG.pid"; exec sleep 30 ;;
esac
STUB
chmod +x "$STUB_DIR/koto"
export STUB_LOG STUB_VARS

SYS_PATH="/usr/bin:/bin"

RC=0
STDOUT=""
STDERR=""

# run_stub <args...> -- run koto-open.sh from $REPO against the stand-in.
run_stub() {
    rm -f "$STUB_LOG" "$STUB_VARS"
    RC=0
    (cd "$REPO" && PATH="$STUB_DIR:$TOOLS:$SYS_PATH" "$BASH_BIN" "$OPEN" "$@") \
        >"$T/stdout" 2>"$T/stderr" || RC=$?
    STDOUT=$(cat "$T/stdout")
    STDERR=$(cat "$T/stderr")
}

assert_eq() {
    if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: expected [$2], got [$3]"; fi
}

assert_gone() {
    if [ -e "$2" ] || [ -L "$2" ]; then fail "$1: $2 still exists"; else pass "$1"; fi
}

assert_contains() {
    case "$3" in
        *"$2"*) pass "$1" ;;
        *) fail "$1: expected to contain [$2], got [$3]" ;;
    esac
}

stub_called() { [ -f "$STUB_LOG" ]; }

# new_args <dir> <jq-program> [--arg ...] -- write an args file with jq, the way
# a thin wrapper builds one. Prints its path.
N=0
new_args() {
    local dir="$1" prog="$2"
    shift 2
    N=$((N + 1))
    mkdir -p "$dir"
    jq -n -c "$@" "$prog" >"$dir/args-$N.json"
    printf '%s' "$dir/args-$N.json"
}

echo "koto-open_test.sh: running under $BASH_BIN ($("$BASH_BIN" -c 'echo $BASH_VERSION'))"
echo

# --- the script never evaluates anything --------------------------------------

OPEN_CODE=$(grep -v '^[[:space:]]*#' "$OPEN")
if grep -qE '(^|[^A-Za-z_])eval([^A-Za-z_]|$)' <<<"$OPEN_CODE"; then
    fail "koto-open.sh contains eval"
else
    pass "koto-open.sh contains no eval"
fi

# --- usage errors: exit 64, no koto call, file removed -------------------------

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_stub s1 "$T/t.md"
assert_eq "a missing args-file argument is a usage error (exit 64)" "64" "$RC"
assert_eq "a usage error prints error=usage" "error=usage" "$STDOUT"
stub_called && fail "a usage error called koto" || pass "a usage error makes no koto call"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_stub s1 "$T/t.md" "$A" --bogus
assert_eq "an unknown option is a usage error" "64" "$RC"
assert_gone "the args file is removed on a usage error" "$A"

for bad in "BAD:scope" "req-1:" ":scope" "nocolon" "-req:scope" "req-1:-leg" "req-1:le.g" "req-1:a:b"; do
    A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
    run_stub s1 "$T/t.md" "$A" --koto-leg "$bad"
    if [ "$RC" -eq 64 ] && ! stub_called && [ ! -e "$A" ]; then
        pass "a malformed --koto-leg '$bad' is a usage error with no koto call, and the file is removed"
    else
        fail "--koto-leg '$bad': rc=$RC, koto called: $(stub_called && echo yes || echo no), file left: $([ -e "$A" ] && echo yes || echo no)"
    fi
done

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_stub -s1 "$T/t.md" "$A"
assert_eq "a session name that reads as an option is a usage error" "64" "$RC"

# --- what reaches koto ---------------------------------------------------------

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_stub s1 "$T/t.md" "$A"
EXPECTED_ARGV=$(printf '%s\n' init s1 --template "$T/t.md" --vars-file "$A")
assert_eq "no entry flag given: exactly init <session> --template <path> --vars-file <file>" \
    "$EXPECTED_ARGV" "$(cat "$STUB_LOG" 2>/dev/null)"
assert_eq "a created outcome prints opened=new" "opened=new" "$STDOUT"
assert_eq "an opened session exits 0" "0" "$RC"
assert_gone "the args file is removed on success" "$A"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_stub s1 "$T/t.md" "$A" --attach-live --replace-terminal --koto-leg req-abc_1:execute
EXPECTED_ARGV=$(printf '%s\n' init s1 --template "$T/t.md" --vars-file "$A" --attach-live --replace-terminal --koto-leg req-abc_1:execute)
assert_eq "each entry flag is passed through when given" "$EXPECTED_ARGV" "$(cat "$STUB_LOG" 2>/dev/null)"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_stub s1 "$T/t.md" "$A" --attach-live
EXPECTED_ARGV=$(printf '%s\n' init s1 --template "$T/t.md" --vars-file "$A" --attach-live)
assert_eq "only the flags given are passed" "$EXPECTED_ARGV" "$(cat "$STUB_LOG" 2>/dev/null)"

# The harness-only legacy-environment knob (temporary, #483). Unset, empty,
# `0` or `false`, the call is byte-identical to the one above; any other value
# appends exactly one --legacy-environment, after every other argument.
for off in unset "" 0 false; do
    A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
    if [ "$off" = unset ]; then
        (unset SHIRABE_KOTO_LEGACY_ENVIRONMENT; run_stub s1 "$T/t.md" "$A" --attach-live; cp "$STUB_LOG" "$T/knob-argv" 2>/dev/null)
    else
        (SHIRABE_KOTO_LEGACY_ENVIRONMENT="$off"; export SHIRABE_KOTO_LEGACY_ENVIRONMENT; run_stub s1 "$T/t.md" "$A" --attach-live; cp "$STUB_LOG" "$T/knob-argv" 2>/dev/null)
    fi
    EXPECTED_ARGV=$(printf '%s\n' init s1 --template "$T/t.md" --vars-file "$A" --attach-live)
    assert_eq "legacy-environment knob '$off': no flag is added" "$EXPECTED_ARGV" "$(cat "$T/knob-argv" 2>/dev/null)"
done

for on in 1 yes; do
    A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
    (SHIRABE_KOTO_LEGACY_ENVIRONMENT="$on"; export SHIRABE_KOTO_LEGACY_ENVIRONMENT; run_stub s1 "$T/t.md" "$A" --attach-live --koto-leg req-1:scope; cp "$STUB_LOG" "$T/knob-argv" 2>/dev/null)
    EXPECTED_ARGV=$(printf '%s\n' init s1 --template "$T/t.md" --vars-file "$A" --attach-live --koto-leg req-1:scope --legacy-environment)
    assert_eq "legacy-environment knob '$on': exactly one --legacy-environment, last" "$EXPECTED_ARGV" "$(cat "$T/knob-argv" 2>/dev/null)"
done

# The transport. The value holds a command substitution, backticks, a
# semicolon, a newline, and a leading dash; the thin wrapper maps it with jq,
# and koto must be handed exactly the bytes jq wrote.
HOSTILE='-$(touch pwned) `touch pwned2`; rm -rf x
second line'
A=$(new_args "$OUTSIDE" '[["TOPIC",$v],["TOPIC",$v]]' --arg v "$HOSTILE")
cp "$A" "$T/expected-vars"
run_stub s1 "$T/t.md" "$A"
if cmp -s "$T/expected-vars" "$STUB_VARS"; then
    pass "koto receives the args file byte-for-byte, hostile value and duplicate pair included"
else
    fail "the vars file koto read differs from the one jq built"
fi
if [ -e "$REPO/pwned" ] || [ -e "$REPO/pwned2" ] || [ -e "$OUTSIDE/pwned" ]; then
    fail "a token in the args file was executed"
else
    pass "no token in the args file was executed"
fi

# --- location: never inside the work tree ---------------------------------------

A=$(new_args "$REPO/sub" '[["TOPIC","t1"]]')
run_stub s1 "$T/t.md" "$A"
assert_eq "an args file inside the work tree is refused with exit 2" "2" "$RC"
assert_eq "the refusal names the rule" "refused=args_file_in_work_tree" "$STDOUT"
stub_called && fail "the work-tree refusal called koto" || pass "the work-tree refusal makes no koto call"
assert_gone "an args file inside the work tree is removed" "$A"

ln -s "$REPO/sub" "$OUTSIDE/link-into-repo"
A=$(new_args "$REPO/sub" '[["TOPIC","t1"]]')
run_stub s1 "$T/t.md" "$OUTSIDE/link-into-repo/$(basename "$A")"
assert_eq "an args file reached through a symlinked directory is still inside the work tree" \
    "refused=args_file_in_work_tree" "$STDOUT"
stub_called && fail "the symlinked-directory case called koto" || pass "the symlinked-directory case makes no koto call"

A=$(new_args "$REPO/sub" '[["TOPIC","t1"]]')
run_stub s1 "$T/t.md" "$OUTSIDE/../repo/sub/$(basename "$A")"
assert_eq "an args file reached through a .. segment is still inside the work tree" \
    "refused=args_file_in_work_tree" "$STDOUT"

A=$(new_args "$REPO/sub" '[["TOPIC","t1"]]')
ln -s "$A" "$OUTSIDE/file-link.json"
run_stub s1 "$T/t.md" "$OUTSIDE/file-link.json"
assert_eq "an args file that is a symlink into the work tree is refused" \
    "refused=args_file_in_work_tree" "$STDOUT"

run_stub s1 "$T/t.md" "$REPO/tracked.json"
if [ -f "$REPO/tracked.json" ]; then
    pass "a file git tracks is refused but never deleted"
else
    fail "koto-open.sh deleted a tracked file passed as its args file"
fi

SESSION_DIR_LIKE="$HOME/.koto/sessions/s1"
A=$(new_args "$SESSION_DIR_LIKE" '[["TOPIC","t1"]]')
run_stub s1 "$T/t.md" "$A"
assert_eq "an args file under the koto session directory is accepted" "opened=new" "$STDOUT"
assert_gone "the args file under the session directory is removed" "$A"

ALLOC=$(cd "$REPO" && PATH="$TOOLS:$SYS_PATH" "$BASH_BIN" "$OPEN" --alloc-dir)
MODE=$(ls -ld "$ALLOC" 2>/dev/null | cut -c1-10)
assert_eq "--alloc-dir creates a private directory (mode 0700)" "drwx------" "$MODE"
case "$ALLOC" in
    "$REPO"/*) fail "--alloc-dir allocated inside the work tree" ;;
    *) pass "--alloc-dir allocates outside the work tree" ;;
esac
A=$(new_args "$ALLOC" '[["TOPIC","t1"]]')
run_stub s1 "$T/t.md" "$A"
assert_eq "an args file in an allocated directory is accepted" "opened=new" "$STDOUT"
assert_gone "the allocated directory is removed with the args file" "$ALLOC"

# --- removal on every exit path -------------------------------------------------

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
RC=0
(cd "$REPO" && PATH="$TOOLS:$SYS_PATH" KOTO_BIN=koto "$BASH_BIN" "$OPEN" s1 "$T/t.md" "$A") >"$T/stdout" 2>"$T/stderr" || RC=$?
assert_eq "no koto on PATH exits 127" "127" "$RC"
assert_eq "no koto on PATH prints failed=koto_missing" "failed=koto_missing" "$(cat "$T/stdout")"
assert_gone "the args file is removed when koto is missing" "$A"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=crash run_stub s1 "$T/t.md" "$A"
assert_eq "a crashing koto prints failed=koto_crashed" "failed=koto_crashed" "$STDOUT"
if [ "$RC" -ne 0 ] && [ "$RC" -ne 2 ]; then pass "a crashing koto exits non-zero, not as a refusal ($RC)"; else fail "a crashing koto exited $RC"; fi
assert_gone "the args file is removed when koto crashes" "$A"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=2 STUB_RESPONSE='{"code":"invalid_var","command":"init","error":"bad","var":"TOPIC","value":"x","constraint":"allowlist"}' \
    run_stub s1 "$T/t.md" "$A"
assert_gone "the args file is removed on a koto refusal" "$A"

# --- when the stand-in koto counts as stopped --------------------------------------
#
# koto-open.sh sends its koto TERM and exits without waiting for it, so a
# signal case can find the stand-in dead and not yet reaped, or still ending.
# process_running (scripts/lib/process-running-testlib.sh) counts the first as
# stopped; the cases below test it for every suite that uses it.

# stub_stopped <pid> [<looks>] -- true once the process isn't running, looked at
# every 0.1 s, 50 times (about 5 s) unless told otherwise. The stand-in sleeps
# for 30 s, so one that was never stopped is still there at the end.
stub_stopped() {
    local i=0
    while process_running "$1"; do
        i=$((i + 1))
        [ "$i" -lt "${2:-50}" ] || return 1
        sleep 0.1
    done
}
stopped_or_running() { if stub_stopped "$@"; then echo stopped; else echo running; fi; }

# A dead process nobody reaps: its parent becomes a sleep, which never does.
# The child is killed only after that, since the shell the parent was before
# would have reaped it.
is_sleep() { case "$(ps -o comm= -p "$1" 2>/dev/null)" in *sleep*) return 0 ;; esac; return 1; }
is_zombie() { case "$(ps -o stat= -p "$1" 2>/dev/null | tr -d ' ')" in Z*) return 0 ;; esac; return 1; }
bash -c 'sleep 30 & echo "$!" >"$1"; exec sleep 30' _ "$T/dead.pid" &
KEEPER=$!
i=0
until [ -s "$T/dead.pid" ] && is_sleep "$KEEPER"; do
    [ "$i" -lt 100 ] || break
    sleep 0.1; i=$((i + 1))
done
DEAD=$(cat "$T/dead.pid")
kill "$DEAD"
i=0
until is_zombie "$DEAD"; do
    [ "$i" -lt 100 ] || break
    sleep 0.1; i=$((i + 1))
done
if is_zombie "$DEAD" && kill -0 "$DEAD" 2>/dev/null; then
    pass "a process that is dead and not reaped was set up"
else
    fail "a process that is dead and not reaped was set up: $(ps -o pid=,ppid=,stat=,comm= -p "$DEAD" 2>&1)"
fi
assert_eq "a dead process nobody has reaped counts as stopped" stopped "$(stopped_or_running "$DEAD" 1)"
assert_eq "a live process counts as running" running "$(stopped_or_running "$KEEPER" 3)"
assert_eq "a live process whose state can't be read counts as running" running \
    "$(ps() { return 1; }; stopped_or_running "$KEEPER" 3)"
assert_eq "a dead process whose state can't be read counts as running" running \
    "$(ps() { return 1; }; stopped_or_running "$DEAD" 3)"
# SIGSTOP suspends a process: it is still there, and can go on.
suspended() { case "$(ps -o stat= -p "$1" 2>/dev/null | tr -d ' ')" in T*) echo suspended ;; esac; }
kill -STOP "$KEEPER"
i=0
until [ -n "$(suspended "$KEEPER")" ] || [ "$i" -ge 100 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "a suspended process counts as running" "suspended running" \
    "$(suspended "$KEEPER") $(stopped_or_running "$KEEPER" 3)"
kill -CONT "$KEEPER"
kill "$KEEPER"
wait "$KEEPER" 2>/dev/null

# A process slow to end after TERM: this one ends only once it's told to.
bash -c 'trap "until [ -e \"$1.end\" ]; do sleep 0.1; done; exit 0" TERM
    : >"$1.ready"; while :; do sleep 0.1; done' _ "$T/slow" &
SLOW=$!
i=0
until [ -e "$T/slow.ready" ] || [ "$i" -ge 100 ]; do sleep 0.1; i=$((i + 1)); done
kill "$SLOW"
assert_eq "a process still ending counts as running at first" running "$(stopped_or_running "$SLOW" 3)"
(sleep 0.5; : >"$T/slow.end") &
assert_eq "  ... and as stopped once it has ended" stopped "$(stopped_or_running "$SLOW")"
kill -KILL "$SLOW" 2>/dev/null
wait "$SLOW" 2>/dev/null

# The signal paths. Job control is on so the backgrounded script keeps its
# default SIGINT disposition: a non-interactive shell starts & jobs with SIGINT
# ignored, and a signal ignored on entry cannot be trapped.
signal_case() {
    local sig="$1" want="$2" A pid i rc
    A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
    rm -f "$STUB_LOG" "$STUB_LOG.pid"
    set -m
    (cd "$REPO" && STUB_MODE=hang PATH="$STUB_DIR:$TOOLS:$SYS_PATH" exec "$BASH_BIN" "$OPEN" s1 "$T/t.md" "$A") >/dev/null 2>&1 &
    pid=$!
    set +m
    i=0
    while [ ! -s "$STUB_LOG.pid" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
    if [ ! -s "$STUB_LOG.pid" ]; then
        fail "SIG$sig: the stand-in koto never started"
        kill -KILL "$pid" 2>/dev/null
        return
    fi
    kill -"$sig" "$pid"
    rc=0
    wait "$pid" || rc=$?
    assert_eq "SIG$sig exits $want" "$want" "$rc"
    assert_gone "the args file is removed on SIG$sig" "$A"
    if stub_stopped "$(cat "$STUB_LOG.pid")"; then
        pass "SIG$sig stops the koto call too"
    else
        fail "SIG$sig left koto running"
        kill -KILL "$(cat "$STUB_LOG.pid")" 2>/dev/null
    fi
}
signal_case INT 130
signal_case TERM 143

# --- rendering --------------------------------------------------------------------

printf '# a per-skill wording table\n' >"$T/wording.tsv"
printf 'invalid_var\tInvalid value "{value}" for {var}; it must satisfy {constraint}.\n' >>"$T/wording.tsv"
printf 'var_mismatch\t%s\n' 'session {session}: {var} was {recorded}, not {requested}.\nRun it again without the flag.' >>"$T/wording.tsv"
printf 'origin_mismatch\tsomeone else owns {session}.\n' >>"$T/wording.tsv"
printf 'already_exists\tA session named {session} already exists.\n' >>"$T/wording.tsv"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=2 STUB_RESPONSE='{"code":"var_mismatch","command":"init","error":"koto words","var":"INTENT_FLAG","recorded":"stop","requested":"continue"}' \
    run_stub s1 "$T/t.md" "$A" --wording "$T/wording.tsv"
assert_eq "a mapped refusal prints refused=<code>" "refused=var_mismatch" "$STDOUT"
assert_eq "a mapped refusal exits 2" "2" "$RC"
assert_eq "a mapped refusal renders the caller's wording byte-for-byte" \
    'session s1: INTENT_FLAG was stop, not continue.
Run it again without the flag.' "$STDERR"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=2 STUB_RESPONSE='{"code":"session_live","command":"init","error":"session is still running","state":"work"}' \
    run_stub s1 "$T/t.md" "$A" --wording "$T/wording.tsv"
assert_eq "an unmapped refusal prints koto's own message, never nothing" "session is still running" "$STDERR"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=2 STUB_RESPONSE='{"code":"invalid_var","command":"init","error":"x","var":"TOPIC","value":"{var} $(id) \\n &","constraint":"pattern:^[a-z]+$"}' \
    run_stub s1 "$T/t.md" "$A" --wording "$T/wording.tsv"
assert_eq "a value is substituted as bytes: its own placeholders, escapes, and \$(...) print literally" \
    'Invalid value "{var} $(id) \n &" for TOPIC; it must satisfy pattern:^[a-z]+$.' "$STDERR"

cp "$T/wording.tsv" "$T/wording-var.tsv"
printf 'invalid_var:INTENT_FLAG\t--intent takes continue or stop, got "{value}".\n' >>"$T/wording-var.tsv"
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=2 STUB_RESPONSE='{"code":"invalid_var","command":"init","error":"x","var":"INTENT_FLAG","value":"bogus","constraint":"pattern:^(continue|stop)?$"}' \
    run_stub s1 "$T/t.md" "$A" --wording "$T/wording-var.tsv"
assert_eq "a <code>:<VAR> line wins over the plain <code> line for that variable" \
    '--intent takes continue or stop, got "bogus".' "$STDERR"
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=2 STUB_RESPONSE='{"code":"invalid_var","command":"init","error":"x","var":"TOPIC","value":"Bad","constraint":"pattern:^[a-z]+$"}' \
    run_stub s1 "$T/t.md" "$A" --wording "$T/wording-var.tsv"
assert_eq "another variable still gets the plain <code> line" \
    'Invalid value "Bad" for TOPIC; it must satisfy pattern:^[a-z]+$.' "$STDERR"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=1 STUB_RESPONSE='{"command":"init","error":"workflow '"'"'s1'"'"' already exists; run `koto session cleanup s1` to reuse the name"}' \
    run_stub s1 "$T/t.md" "$A" --wording "$T/wording.tsv"
assert_eq "koto's untyped already-exists refusal is typed as already_exists" "refused=already_exists" "$STDOUT"
assert_eq "an existing session prints the caller's wording for it" "A session named s1 already exists." "$STDERR"
assert_eq "the already-exists refusal keeps koto's exit code" "1" "$RC"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=3 STUB_RESPONSE='{"command":"init","error":"corrupt state"}' \
    run_stub s1 "$T/t.md" "$A"
assert_eq "an untyped koto failure prints failed=koto_error" "failed=koto_error" "$STDOUT"
assert_eq "an untyped koto failure passes koto's exit code through" "3" "$RC"

# --- a held predecessor: moved aside, or a refused replace --------------------------

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=0 STUB_RESPONSE='{"name":"s1","state":"work","outcome":"replaced","replaced_state":"done","replaced_result":{"status":"success"}}' \
    run_stub s1 "$T/t.md" "$A" --attach-live --replace-terminal
case "$STDOUT" in
    *moved_*) fail "a plain replace printed a moved line: [$STDOUT]" ;;
    *) pass "a replace that removed the old session prints no moved line" ;;
esac
assert_eq "a plain replace says nothing on stderr" "" "$STDERR"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=0 STUB_RESPONSE='{"name":"s1","state":"work","outcome":"replaced","replaced_state":"done","replaced_result":{"status":"success"},"moved_to":"s1_r2","moved_reason":"kept: alive in its\nhierarchy: p (koto_session)","moved":[{"from":"s1","to":"s1_r2"}]}' \
    run_stub s1 "$T/t.md" "$A" --attach-live --replace-terminal
assert_eq "a moved predecessor still opens: exit 0" "0" "$RC"
assert_eq "a moved predecessor: the replaced lines, then moved_to and moved_reason" \
    'opened=replaced
replaced_state=done
replaced_result={"status":"success"}
moved_to=s1_r2
moved_reason=kept: alive in its hierarchy: p (koto_session)' "$STDOUT"
assert_contains "the stderr note names where the old session went" "it is now s1_r2" "$STDERR"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=2 STUB_RESPONSE='{"code":"replace_held_live","command":"init","error":"koto words","live":["s1.a","s1.b"]}' \
    run_stub s1 "$T/t.md" "$A" --attach-live --replace-terminal
assert_eq "replace_held_live: the refusal line, then the live sessions" \
    'refused=replace_held_live
live=["s1.a","s1.b"]' "$STDOUT"
assert_eq "replace_held_live exits 75" "75" "$RC"
assert_contains "replace_held_live with no caller wording gets this script's wording" \
    "its subtree has live work that cannot move: s1.a, s1.b." "$STDERR"
assert_contains "replace_held_live's wording says nothing changed" "Nothing was changed." "$STDERR"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=1 STUB_RESPONSE='{"code":"replace_failed","command":"init","error":"could not move finished session '"'"'s1'"'"' aside: disk full; nothing was replaced"}' \
    run_stub s1 "$T/t.md" "$A" --attach-live --replace-terminal
assert_eq "replace_failed: the refusal line alone when nothing was stranded" "refused=replace_failed" "$STDOUT"
assert_eq "replace_failed exits 74" "74" "$RC"
assert_eq "replace_failed with no caller wording gets this script's wording, koto's reason included" \
    "The finished session s1 could not be replaced, and no new session was made: could not move finished session 's1' aside: disk full; nothing was replaced" "$STDERR"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=1 STUB_RESPONSE='{"code":"replace_failed","command":"init","error":"koto words","stranded":[{"from":"s1.c","to":"s1_r1.c"}]}' \
    run_stub s1 "$T/t.md" "$A" --attach-live --replace-terminal
assert_eq "replace_failed with stranded renames prints them as JSON" \
    'refused=replace_failed
stranded=[{"from":"s1.c","to":"s1_r1.c"}]' "$STDOUT"
assert_contains "the default wording names the stranded renames" "still under their new names: s1.c -> s1_r1.c." "$STDERR"

printf 'replace_held_live\t{session} is busy below: {live}.\n' >"$T/wording-replace.tsv"
printf 'replace_failed\t{session} stays put ({stranded}).\n' >>"$T/wording-replace.tsv"
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=2 STUB_RESPONSE='{"code":"replace_held_live","command":"init","error":"koto words","live":["s1.a"]}' \
    run_stub s1 "$T/t.md" "$A" --attach-live --replace-terminal --wording "$T/wording-replace.tsv"
assert_eq "a caller's replace_held_live line wins, with {live} filled in" "s1 is busy below: s1.a." "$STDERR"
assert_eq "a caller's wording leaves the exit code at 75" "75" "$RC"
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=1 STUB_RESPONSE='{"code":"replace_failed","command":"init","error":"koto words","stranded":[{"from":"a","to":"b"},{"from":"c","to":"d"}]}' \
    run_stub s1 "$T/t.md" "$A" --attach-live --replace-terminal --wording "$T/wording-replace.tsv"
assert_eq "a caller's replace_failed line wins, with {stranded} filled in" "s1 stays put (a -> b, c -> d)." "$STDERR"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RC=2 STUB_RESPONSE='{"code":"var_mismatch","command":"init","error":"koto words","var":"TOPIC","live":["x"]}' \
    run_stub s1 "$T/t.md" "$A" --wording "$T/wording-replace.tsv"
assert_eq "another refusal prints no live line and keeps koto's exit code" "refused=var_mismatch|2" "$STDOUT|$RC"

# --- --dispatched-by: passed through in both spellings, and checked first ------------

for form in "--dispatched-by execute-p" "--dispatched-by=execute-p"; do
    A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
    # shellcheck disable=SC2086  # one spelling is two words
    run_stub s1 "$T/t.md" "$A" --attach-live $form
    assert_eq "[$form] reaches koto as two arguments" \
        "$(printf '%s\n' init s1 --template "$T/t.md" --vars-file "$A" --attach-live --dispatched-by execute-p)" "$(cat "$STUB_LOG")"
done
for bad in "" "-x" "a b" "a/b"; do
    A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
    run_stub s1 "$T/t.md" "$A" --dispatched-by "$bad"
    if [ "$RC" -eq 64 ] && ! stub_called && [ ! -e "$A" ]; then
        pass "a malformed --dispatched-by '$bad' is a usage error with no koto call, and the file is removed"
    else
        fail "--dispatched-by '$bad': rc=$RC, koto called: $(stub_called && echo yes || echo no), file left: $([ -e "$A" ] && echo yes || echo no)"
    fi
done

# --- the session_opened event -------------------------------------------------------
#
# A copy of the script runs beside a stand-in scripts/emit-event.sh that logs
# its arguments one per line, so these pin the helper's call without the real
# helper (whose own suite covers what it sends). EMIT_STUB_MODE: ok, fail (exit
# 1 after logging), noisy (prints to both streams).
EMIT_TREE="$T/emit-tree"
mkdir -p "$EMIT_TREE"
cp "$OPEN" "$EMIT_TREE/koto-open.sh"
EMIT_LOG="$T/emit-argv"
cat >"$EMIT_TREE/emit-event.sh" <<'STUB'
#!/bin/bash
for a in "$@"; do printf '%s\n' "$a"; done >"$EMIT_LOG"
case "${EMIT_STUB_MODE:-ok}" in
    fail) exit 1 ;;
    noisy) echo "opened=forged"; echo "noise" >&2 ;;
esac
STUB
export EMIT_LOG
REPO_P=$(cd -P "$REPO" && pwd -P)

# run_emit <args...> -- run_stub against the copy beside the stand-in helper.
run_emit() {
    rm -f "$EMIT_LOG"
    local saved="$OPEN"
    OPEN="$EMIT_TREE/koto-open.sh"
    run_stub "$@"
    OPEN="$saved"
}
emit_argv() { tr '\n' ' ' <"$EMIT_LOG" 2>/dev/null; }

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_emit s1 "$T/scope.md" "$A"
assert_eq "a new session still prints only opened=new" "opened=new|0" "$STDOUT|$RC"
assert_eq "a new session sends session_opened with its name, template and outcome" \
    "event --scope unit-cost --kind session_opened --koto-dir $REPO_P unit.koto_session=s1 unit.template=scope unit.outcome=new " \
    "$(emit_argv)"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RESPONSE='{"name":"s1","outcome":"attached","rebound":{}}' \
    run_emit s1 "$T/work-on.md" "$A" --attach-live --koto-leg req-1:work-on --event-field unit.mode=issue_backed
assert_eq "an attach sends outcome attached, the leg's request and name, and the caller's fields" \
    "event --scope unit-cost --kind session_opened --koto-dir $REPO_P unit.koto_session=s1 unit.template=work-on unit.outcome=attached unit.request=req-1 unit.leg=work-on unit.mode=issue_backed " \
    "$(emit_argv)"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=canned STUB_RESPONSE='{"name":"s1","outcome":"replaced","replaced_state":"done","replaced_result":null}' \
    run_emit s1 "$T/deliver.md" "$A" --replace-terminal --event-field=unit.topic=my-topic
assert_contains "a replace sends outcome replaced" "unit.outcome=replaced unit.topic=my-topic " "$(emit_argv)"

for code in session_live var_mismatch; do
    A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
    STUB_MODE=canned STUB_RC=2 STUB_RESPONSE="{\"code\":\"$code\",\"command\":\"init\",\"error\":\"no\"}" \
        run_emit s1 "$T/t.md" "$A"
    [ -f "$EMIT_LOG" ] && fail "a refusal ($code) sends nothing" || pass "a refusal ($code) sends nothing"
done
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
STUB_MODE=crash run_emit s1 "$T/t.md" "$A"
[ -f "$EMIT_LOG" ] && fail "a koto crash sends nothing" || pass "a koto crash sends nothing"
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_emit s1 "$T/t.md" "$A" --bogus
[ -f "$EMIT_LOG" ] && fail "a usage error sends nothing" || pass "a usage error sends nothing"

for mode in fail noisy; do
    A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
    EMIT_STUB_MODE=$mode run_emit s1 "$T/t.md" "$A"
    assert_eq "a helper that is $mode changes neither the output nor the exit code" "opened=new||0" "$STDOUT|$STDERR|$RC"
done
mv "$EMIT_TREE/emit-event.sh" "$EMIT_TREE/emit-event.sh.off"
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_emit s1 "$T/t.md" "$A"
assert_eq "a missing helper changes neither the output nor the exit code" "opened=new||0" "$STDOUT|$STDERR|$RC"
mv "$EMIT_TREE/emit-event.sh.off" "$EMIT_TREE/emit-event.sh"

# --- engine-backed ------------------------------------------------------------------

REAL_KOTO=$(command -v koto 2>/dev/null) || REAL_KOTO=""
if [ -z "$REAL_KOTO" ]; then
    echo
    echo "SKIP: koto not on PATH -- the engine-backed cases did not run"
    echo "koto-open_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
fi
if ! "$REAL_KOTO" init --help 2>/dev/null | grep -q -- '--vars-file'; then
    echo
    echo "SKIP: this koto predates --vars-file -- the engine-backed cases did not run"
    echo "koto-open_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
fi
ln -s "$REAL_KOTO" "$TOOLS/koto"
# Before any engine case writes a session: koto must resolve its store under
# this suite's tmp, or the cases would act on someone's real sessions.
SESSION_DIR_PROBE=$(cd "$REPO" && PATH="$TOOLS:$SYS_PATH" koto session dir isolation-probe 2>&1) || SESSION_DIR_PROBE=""
case "$SESSION_DIR_PROBE" in
    "$T"/*) ;;
    *)
        echo "FAIL: koto's session directory is not under this suite's tmp ($T): [$SESSION_DIR_PROBE]; no engine case ran"
        exit 1
        ;;
esac
echo
echo "engine-backed cases against $("$REAL_KOTO" version 2>/dev/null | head -1)"

TPL_DIR="$T/templates"
mkdir -p "$TPL_DIR"
cat >"$TPL_DIR/open.md" <<'TPL'
---
name: koto-open-probe
version: "1.0"
description: Minimal template for koto-open.sh's engine-backed cases.
initial_state: work
variables:
  TOPIC:
    required: true
    pattern: '^[a-z0-9][a-z0-9-]*$'
  MERGE:
    default: "false"
    values: ["true", "false"]
    rebind: true
states:
  work:
    accepts:
      status:
        type: enum
        values: [ok]
        required: true
    transitions:
      - target: done
        when:
          status: ok
  done:
    terminal: true
    result:
      outcome: ok
---

## work

Submit `status: ok`.

## done

Terminal.
TPL
# The same workflow under another file name: koto compares templates by file
# name, which is how execute.md and execute-coordinated.md tell apart.
sed 's/^name: koto-open-probe$/name: koto-open-probe-other/' "$TPL_DIR/open.md" >"$TPL_DIR/other.md"
TPL="$TPL_DIR/open.md"

run_real() {
    RC=0
    (cd "$REPO" && PATH="$TOOLS:$SYS_PATH" "$BASH_BIN" "$OPEN" "$@") >"$T/stdout" 2>"$T/stderr" || RC=$?
    STDOUT=$(cat "$T/stdout")
    STDERR=$(cat "$T/stderr")
}
first_line() { head -1 <<<"$STDOUT"; }
state_file() { printf '%s/.koto/sessions/%s/koto-%s.state.jsonl' "$HOME" "$1" "$1"; }

# new
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"],["MERGE","true"]]')
run_real e1 "$TPL" "$A" --attach-live --replace-terminal
assert_eq "no session: opened=new" "opened=new" "$STDOUT"
assert_eq "no session: exit 0" "0" "$RC"
assert_gone "the args file is gone after a real open" "$A"

# attach, with the rebind variable re-applied
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"],["MERGE","false"]]')
run_real e1 "$TPL" "$A" --attach-live --replace-terminal
assert_eq "a live session with matching variables: opened=attached" "opened=attached" "$(first_line)"
assert_contains "the rebind variable is re-applied and reported" 'rebound={"MERGE":"false"}' "$STDOUT"
if grep -q '"variables_rebound"' "$(state_file e1)"; then
    pass "koto recorded the rebind in the session"
else
    fail "no variables_rebound event in the session after an attach that changed MERGE"
fi

# var_mismatch, with the session left unchanged
cp "$(state_file e1)" "$T/e1-before"
A=$(new_args "$OUTSIDE" '[["TOPIC","t2"],["MERGE","true"]]')
run_real e1 "$TPL" "$A" --attach-live --replace-terminal --wording "$T/wording.tsv"
assert_eq "a differing fixed variable: refused=var_mismatch" "refused=var_mismatch" "$STDOUT"
assert_eq "a koto refusal exits 2" "2" "$RC"
assert_eq "the refusal renders in the caller's wording" \
    'session e1: TOPIC was t1, not t2.
Run it again without the flag.' "$STDERR"
if cmp -s "$T/e1-before" "$(state_file e1)"; then
    pass "a refusal changes nothing on the session, its rebind variable included"
else
    fail "the session's state file changed on a refused attach"
fi

# template_mismatch
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_real e1 "$TPL_DIR/other.md" "$A" --attach-live --replace-terminal
assert_eq "a live session from another template: refused=template_mismatch" "refused=template_mismatch" "$STDOUT"
assert_eq "template_mismatch exits 2" "2" "$RC"

# origin_mismatch: the same name from another worktree
OTHER_TREE="$T/other-tree"
mkdir -p "$OTHER_TREE"
git -C "$OTHER_TREE" init -q
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
RC=0
(cd "$OTHER_TREE" && PATH="$TOOLS:$SYS_PATH" "$BASH_BIN" "$OPEN" e1 "$TPL" "$A" --attach-live --replace-terminal) \
    >"$T/stdout" 2>"$T/stderr" || RC=$?
assert_eq "a same-named session from another worktree: refused=origin_mismatch" "refused=origin_mismatch" "$(cat "$T/stdout")"
assert_eq "origin_mismatch exits 2" "2" "$RC"

# session_live under --replace-terminal alone
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_real e1 "$TPL" "$A" --replace-terminal
assert_eq "a live session under --replace-terminal alone: refused=session_live" "refused=session_live" "$STDOUT"

# replace-terminal, returning the old result
(cd "$REPO" && PATH="$TOOLS:$SYS_PATH" koto next e1 --with-data '{"status":"ok"}' --no-cleanup >/dev/null 2>&1)
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_real e1 "$TPL" "$A" --attach-live
assert_eq "a finished session under --attach-live alone: refused=session_terminal" "refused=session_terminal" "$STDOUT"
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_real e1 "$TPL" "$A" --attach-live --replace-terminal
assert_eq "a finished session: opened=replaced" "opened=replaced" "$(first_line)"
assert_contains "the replaced session's state is reported" "replaced_state=done" "$STDOUT"
RESULT_LINE=$(printf '%s\n' "$STDOUT" | grep '^replaced_result=' | sed 's/^replaced_result=//')
if [ "$(printf '%s' "$RESULT_LINE" | jq -r '.payload.outcome' 2>/dev/null)" = "ok" ]; then
    pass "the replaced session's result is written to stdout as one JSON line"
else
    fail "replaced_result did not carry the old result: [$RESULT_LINE]"
fi

# The finished session of one template, replaced by a run of the other one --
# the execute.md / execute-coordinated.md shape.
(cd "$REPO" && PATH="$TOOLS:$SYS_PATH" koto next e1 --with-data '{"status":"ok"}' --no-cleanup >/dev/null 2>&1)
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_real e1 "$TPL_DIR/other.md" "$A" --attach-live --replace-terminal
assert_eq "a finished session from another template is replaced" "opened=replaced" "$(first_line)"

# the variable refusals
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"],["MERGE","yes"]]')
run_real e2 "$TPL" "$A" --attach-live --replace-terminal
assert_eq "a value outside its constraint: refused=invalid_var" "refused=invalid_var" "$STDOUT"
assert_eq "invalid_var exits 2" "2" "$RC"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"],["MERGE","true"],["MERGE","true"]]')
run_real e2 "$TPL" "$A" --attach-live --replace-terminal
assert_eq "a flag given twice stays two pairs: refused=duplicate_var" "refused=duplicate_var" "$STDOUT"
assert_eq "duplicate_var exits 2" "2" "$RC"

A=$(new_args "$OUTSIDE" '[["TOPIC","t1"],["NOPE","x"]]')
run_real e2 "$TPL" "$A" --attach-live --replace-terminal
assert_eq "an undeclared variable: refused=unknown_var" "refused=unknown_var" "$STDOUT"

if (cd "$REPO" && PATH="$TOOLS:$SYS_PATH" koto status e2 >/dev/null 2>&1); then
    fail "a refused open created a session"
else
    pass "a refused open creates no session"
fi

# koto receives the hostile value as data: it reports back the exact bytes.
A=$(new_args "$OUTSIDE" '[["TOPIC",$v]]' --arg v "$HOSTILE")
run_real e2 "$TPL" "$A" --wording "$T/wording.tsv"
assert_eq "a hostile value is refused as invalid_var, not run" "refused=invalid_var" "$STDOUT"
assert_eq "koto reports the hostile value byte-for-byte" \
    "Invalid value \"$HOSTILE\" for TOPIC; it must satisfy pattern:^[a-z0-9][a-z0-9-]*\$." "$STDERR"
if [ -e "$REPO/pwned" ] || [ -e "$REPO/pwned2" ]; then fail "the hostile value was executed"; else pass "the hostile value was not executed"; fi

# The existing session a direct init refuses today: no entry flag at all.
A=$(new_args "$OUTSIDE" '[["TOPIC","t1"]]')
run_real e1 "$TPL" "$A" --wording "$T/wording.tsv"
assert_eq "an existing session with no entry flag: refused=already_exists" "refused=already_exists" "$STDOUT"
assert_eq "it prints the caller's wording for that condition" "A session named e1 already exists." "$STDERR"

# --- a predecessor its hierarchy holds --------------------------------------------
#
# From koto 0.23.0 a finished session that a live session still names is kept
# at its terminal tick, and --replace-terminal moves it aside instead of
# removing it, or refuses when its subtree has live work. The floor job runs an
# older koto, so these cases run only where koto has the behaviour.
if PATH="$TOOLS:$SYS_PATH" KOTO_FLOOR=0.23.0 "$BASH_BIN" "$SCRIPT_DIR/assert-koto-floor.sh" >/dev/null 2>&1; then
    kt() { (cd "$REPO" && PATH="$TOOLS:$SYS_PATH" koto "$@"); }
    A=$(new_args "$OUTSIDE" '[["TOPIC","h0"]]')
    run_real h0 "$TPL" "$A"
    A=$(new_args "$OUTSIDE" '[["TOPIC","h1"]]')
    run_real h1 "$TPL" "$A"
    kt session link h1 --dispatched-by h0 >/dev/null 2>&1
    kt next h1 --with-data '{"status":"ok"}' --no-cleanup >/dev/null 2>&1
    A=$(new_args "$OUTSIDE" '[["TOPIC","h1"]]')
    run_real h1 "$TPL" "$A" --attach-live --replace-terminal
    assert_eq "a held finished session: opened=replaced" "opened=replaced" "$(first_line)"
    assert_contains "it reports where the old session moved" "moved_to=h1_r1" "$STDOUT"
    assert_contains "it reports why koto kept it" "moved_reason=" "$STDOUT"
    assert_eq "the replace of a held session exits 0" "0" "$RC"
    if [ "$(kt status h1_r1 2>/dev/null | jq -r '.current_state')" = "done" ]; then
        pass "the old run stays readable under its new name"
    else
        fail "no finished h1_r1 after the move"
    fi

    A=$(new_args "$OUTSIDE" '[["TOPIC","h2"]]')
    run_real h2 "$TPL" "$A"
    kt session link h2 --dispatched-by h0 >/dev/null 2>&1
    kt init h2.k --template "$TPL" --var TOPIC=h2 --parent h2 >/dev/null 2>&1
    kt next h2 --with-data '{"status":"ok"}' --no-cleanup >/dev/null 2>&1
    A=$(new_args "$OUTSIDE" '[["TOPIC","h2"]]')
    run_real h2 "$TPL" "$A" --attach-live --replace-terminal --wording "$T/wording.tsv"
    assert_eq "a held session with a live child: refused=replace_held_live, then live=" \
        'refused=replace_held_live
live=["h2.k"]' "$STDOUT"
    assert_eq "replace_held_live from koto exits 75" "75" "$RC"
    assert_contains "it is worded even when the caller's table has no line for it" "Nothing was changed." "$STDERR"
    if [ "$(kt status h2 2>/dev/null | jq -r '.current_state')" = "done" ]; then
        pass "a refused replace leaves the finished session where it was"
    else
        fail "h2 changed on a refused replace"
    fi
else
    echo "SKIP: this koto predates hierarchy retention (0.23.0) -- the held-predecessor cases did not run"
fi

# --- the request leg ------------------------------------------------------------

REQ=$(cd "$REPO" && PATH="$TOOLS:$SYS_PATH" koto request create \
    --with-data '{"legs":[{"name":"execute","role":"execute","template":"open.md","inputs":{}}]}' \
    --requested-by koto-open-test --coordinator-of-record koto-open-test 2>/dev/null | jq -r '.request_id')

A=$(new_args "$OUTSIDE" '[["TOPIC","t3"],["MERGE","false"]]')
run_real e3 "$TPL" "$A" --attach-live --replace-terminal
cp "$(state_file e3)" "$T/e3-before"

# A refused invocation under --koto-leg: the fixed TOPIC differs, and MERGE,
# a rebind variable, asks for a change it must not get.
A=$(new_args "$OUTSIDE" '[["TOPIC","t9"],["MERGE","true"]]')
run_real e3 "$TPL" "$A" --attach-live --replace-terminal --koto-leg "$REQ:execute"
assert_eq "a refusal under --koto-leg: refused=var_mismatch" "refused=var_mismatch" "$STDOUT"
SOURCE=$(cd "$REPO" && PATH="$TOOLS:$SYS_PATH" koto request get "$REQ" 2>/dev/null | jq -r '.legs.execute.result_source')
REASON=$(cd "$REPO" && PATH="$TOOLS:$SYS_PATH" koto request get "$REQ" 2>/dev/null | jq -r '.legs.execute.result.payload.reason')
assert_eq "koto recorded the refusal on the leg (source: refused)" "refused" "$SOURCE"
assert_eq "the leg's refusal names the variable" "var-mismatch:TOPIC" "$REASON"
if cmp -s "$T/e3-before" "$(state_file e3)"; then
    pass "the refused leg invocation left the session's rebind variable unchanged"
else
    fail "the session changed on a refused --koto-leg invocation"
fi

REQ2=$(cd "$REPO" && PATH="$TOOLS:$SYS_PATH" koto request create \
    --with-data '{"legs":[{"name":"execute","role":"execute","template":["open.md","other.md"],"inputs":{}}]}' \
    --requested-by koto-open-test --coordinator-of-record koto-open-test 2>/dev/null | jq -r '.request_id')
A=$(new_args "$OUTSIDE" '[["TOPIC","t3"],["MERGE","true"]]')
run_real e3 "$TPL" "$A" --attach-live --replace-terminal --koto-leg "$REQ2:execute"
assert_eq "an accepted attach under --koto-leg: opened=attached" "opened=attached" "$(first_line)"
assert_contains "the leg binding is reported" '"written":true' "$STDOUT"

# --- a session with no origin record -----------------------------------------------
#
# Sessions made by a koto older than the entry flags carry no origin record,
# and --attach-live refuses them. The rendering must keep koto's instruction to
# finish or clean the session, even when the caller maps origin_mismatch to
# generic wording.
A=$(new_args "$OUTSIDE" '[["TOPIC","t4"]]')
run_real e4 "$TPL" "$A"
SF=$(state_file e4)
{ head -1 "$SF" | jq -c 'del(.origin)'; tail -n +2 "$SF"; } >"$SF.new" && mv "$SF.new" "$SF"
A=$(new_args "$OUTSIDE" '[["TOPIC","t4"]]')
run_real e4 "$TPL" "$A" --attach-live --replace-terminal --wording "$T/wording.tsv"
assert_eq "a session with no origin record: refused=origin_mismatch" "refused=origin_mismatch" "$STDOUT"
assert_contains "the rendering names the missing origin record" "no origin record" "$STDERR"
# koto before 0.27.0 tells the caller to clean the session up; 0.27.0 tells it
# to finish the session with the koto that started it. Either is koto's own
# instruction, and the rendering has to keep it.
case "$STDERR" in
    *"koto session cleanup e4"* | *"finish it with the koto version that started it"*)
        pass "the rendering keeps koto's instruction for the session" ;;
    *) fail "the rendering keeps koto's instruction for the session: got [$STDERR]" ;;
esac
case "$STDERR" in
    *"someone else owns"*) fail "the no-origin refusal was replaced by generic mismatch wording" ;;
    *) pass "the no-origin refusal is not replaced by generic mismatch wording" ;;
esac

echo
echo "koto-open_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
