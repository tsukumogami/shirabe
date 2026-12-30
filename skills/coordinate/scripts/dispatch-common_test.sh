#!/usr/bin/env bash
# dispatch-common_test.sh -- the dispatch helpers: topic validation, niwa's
# session-name slug and exact match, the guarded workspace-root lookup, and
# the entry-point table reader, a repository's visibility read, the
# invocation and mode builders with a review-level bound, and whether a
# Claude Code job is finished.
#
# The workspace-root cases build real directory layouts: a root, an instance
# under it, a clone inside the instance carrying its own .niwa/workspace.toml
# (a workspace's config clone does), the root itself (which carries
# .niwa/instance.json too), and a directory outside any workspace.
#
# Usage: bash skills/coordinate/scripts/dispatch-common_test.sh
# Exit codes: 0 all pass; 1 a failure. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"

T=$(mktemp -d "${TMPDIR:-/tmp}/dispatch-common-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */dispatch-common-test.*) rm -rf "$T" ;; esac'

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
# Stand-ins that run in the background call sleep by its path: there, bash 3.2
# ends a function at `command <program>` with that program's status, so nothing
# after the call runs and a wait loop reads as a success at its first turn.
SLEEP=$(type -P sleep) || { echo "dispatch-common_test: no sleep on PATH" >&2; exit 1; }
yes() { if "${@:2}"; then ok "$1"; else bad "$1" "expected success"; fi; }
no()  { if "${@:2}"; then bad "$1" "expected failure"; else ok "$1"; fi; }

# a_times <n>: n letter a's, without seq (not on run-tests.sh's PATH).
a_times() { local i=0 out=""; while [ "$i" -lt "$1" ]; do out="${out}a"; i=$((i + 1)); done; printf '%s' "$out"; }

# --- topics -----------------------------------------------------------------------

yes "topic: plain"               dc_valid_topic coordinate-dispatch-path
yes "topic: digits"              dc_valid_topic f3-2
no  "topic: empty"               dc_valid_topic ""
no  "topic: leading dash"        dc_valid_topic -x
no  "topic: uppercase"           dc_valid_topic Foo
no  "topic: underscore"          dc_valid_topic foo_bar
no  "topic: slash"               dc_valid_topic ../x
no  "topic: dot"                 dc_valid_topic a.b
no  "topic: 65 characters"       dc_valid_topic "$(a_times 65)"

# --- niwa's slug and the exact session match ---------------------------------------

eq  "slug: dashes to underscores" coordinate_dispatch_path "$(dc_niwa_slug coordinate-dispatch-path)"
eq  "slug: runs collapse"         a_b "$(dc_niwa_slug 'a--b')"
eq  "slug: capped at 40"          "$(a_times 40)" "$(dc_niwa_slug "$(a_times 45)")"
eq  "slug: cap re-trims _"        "$(a_times 39)" "$(dc_niwa_slug "$(a_times 39)-bbb")"

yes "match: slug and token"       dc_session_matches api api-1a2b3c4d
yes "match: dashed topic"         dc_session_matches api-v2 api_v2-1a2b3c4d
no  "match: never a prefix"       dc_session_matches api api_v2-1a2b3c4d
no  "match: token too short"      dc_session_matches api api-1a2b3c4
no  "match: token not hex"        dc_session_matches api api-1a2b3c4z
no  "match: token uppercase"      dc_session_matches api api-1A2B3C4D
no  "match: trailing text"        dc_session_matches api api-1a2b3c4d-x

# --- the workspace root -------------------------------------------------------------

W="$T/ws"
mkdir -p "$W/.niwa" "$W/inst/.niwa" "$W/inst/public/config/.niwa" "$W/inst/public/app/src" "$T/elsewhere"
: >"$W/.niwa/workspace.toml"
: >"$W/.niwa/instance.json"
: >"$W/inst/.niwa/instance.json"
: >"$W/inst/public/config/.niwa/workspace.toml"

eq  "root: from inside an instance"     "$W" "$(dc_workspace_root "$W/inst/public/app/src")"
eq  "root: from the instance itself"    "$W" "$(dc_workspace_root "$W/inst")"
eq  "root: a clone's workspace.toml is never taken" "$W" "$(dc_workspace_root "$W/inst/public/config")"
eq  "root: at the root, which also has instance.json" "$W" "$(dc_workspace_root "$W")"
no  "root: outside any workspace"       dc_workspace_root "$T/elsewhere"

O="$T/orphan"
mkdir -p "$O/inst/.niwa"
: >"$O/inst/.niwa/instance.json"
no  "root: an instance whose parent isn't a root" dc_workspace_root "$O/inst"

N="$T/noinst"
mkdir -p "$N/.niwa" "$N/sub"
: >"$N/.niwa/workspace.toml"
eq  "root: a root with no instance marker, from itself" "$N" "$(dc_workspace_root "$N")"
no  "root: below a markerless root, no walk-up to a lone workspace.toml" dc_workspace_root "$N/sub"

# --- the entry-point table -----------------------------------------------------------

eq  "entry: scope's leg"            scope "$(dc_entry_field scope 2)"
eq  "entry: execute's templates"    execute.md,execute-coordinated.md "$(dc_entry_field execute 3)"
eq  "entry: deliver answers its leg" deliver "$(dc_entry_field deliver 2)"
eq  "entry: work-on pins nothing" - "$(dc_entry_field work-on 4)"
eq  "entry: explore answers its leg" explore "$(dc_entry_field explore 2)"
eq  "entry: explore admits the shared skill-session.md" skill-session.md "$(dc_entry_field explore 3)"
eq  "entry: charter has no leg" - "$(dc_entry_field charter 2)"
no  "entry: unknown skill"          dc_entry_row nope
yes "flag: exact"                   dc_flag_allowed deliver --no-merge
yes "flag: wildcard value"          dc_flag_allowed scope --max-rounds=3
no  "flag: wildcard needs a value"  dc_flag_allowed scope --max-rounds=
no  "flag: not listed"              dc_flag_allowed deliver --merge
no  "flag: --koto-leg never listed" dc_flag_allowed scope --koto-leg=r:scope
no  "flag: --upstream never listed" dc_flag_allowed scope --upstream
no  "flag: coordinate allows none"  dc_flag_allowed coordinate --auto
no  "flag: with whitespace"         dc_flag_allowed deliver '--auto x'
yes "flag: work-on takes a partial delivery" dc_flag_allowed work-on --delivery=partial
yes "flag: work-on takes a one-token reason" dc_flag_allowed work-on --delivery-reason=step-1-of-2:validator-side
no  "flag: work-on takes no other delivery"  dc_flag_allowed work-on --delivery=closes
no  "flag: a reason needs a value"           dc_flag_allowed work-on --delivery-reason=
no  "flag: a reason holding whitespace"      dc_flag_allowed work-on '--delivery-reason=step 1 of 2'

# The target visibility an entry point requires, from a stand-in table: a
# row without the field reads as any, and a value outside the three is an
# error rather than a pass.
VT="$T/vis-entry-points.tsv"
printf 'a\t-\t-\t-\t-\n' >"$VT"
printf 'b\t-\t-\t-\t-\tpublic\twork-on\n' >>"$VT"
printf 'c\t-\t-\t-\t-\tsecret\t-\n' >>"$VT"
SAVED="$DC_ENTRY_POINTS"
DC_ENTRY_POINTS="$VT"
eq  "visibility: a row without the field is any" any "$(dc_entry_target_visibility a)"
eq  "visibility: a restricted row reads its value" public "$(dc_entry_target_visibility b)"
eq  "visibility: the alternative is field 7" work-on "$(dc_entry_field b "$DC_F_INSTEAD")"
dc_entry_target_visibility c >/dev/null; eq "visibility: an unknown value is an error (2)" 2 "$?"
dc_entry_target_visibility nope >/dev/null; eq "visibility: no row is 1" 1 "$?"
DC_ENTRY_POINTS="$SAVED"

# dc_repo_visibility reads gh api repos/<r>, through a gh stand-in.
GHB="$T/ghvis"
mkdir -p "$GHB"
cat >"$GHB/gh" <<'EOF'
#!/usr/bin/env bash
case "${@: -1}" in
    repos/o/pub) printf '{"visibility":"public"}\n' ;;
    repos/o/priv) printf '{"visibility":"private"}\n' ;;
    repos/o/int) printf '{"visibility":"internal"}\n' ;;
    repos/o/none) printf '{}\n' ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$GHB/gh"
eq  "repo visibility: public" public "$(PATH="$GHB:$PATH" dc_repo_visibility o/pub)"
eq  "repo visibility: private" private "$(PATH="$GHB:$PATH" dc_repo_visibility o/priv)"
eq  "repo visibility: internal reads as private" private "$(PATH="$GHB:$PATH" dc_repo_visibility o/int)"
OUT=$(PATH="$GHB:$PATH" dc_repo_visibility o/none); RC=$?
eq  "repo visibility: no visibility field is 2, nothing printed" "2:" "$RC:$OUT"
OUT=$(PATH="$GHB:$PATH" dc_repo_visibility o/gone); RC=$?
eq  "repo visibility: a failed read is 2, nothing printed" "2:" "$RC:$OUT"

# --- the deadline ----------------------------------------------------------------------

dc_with_deadline 5 true; eq "deadline: a quick command's status" 0 "$?"
dc_with_deadline 5 false; eq "deadline: a failing command's status" 1 "$?"
# A caller's EXIT and TERM traps run in the caller alone. bash 5 ran them in
# the watcher when the TERM that stops it landed before the watcher had run
# its first command, which a quick command makes likely: in about one call in
# a hundred, the caller's EXIT trap ran in the watcher. Each trap appends a
# line, so over 1000 quick calls the file must end up with the caller's one
# EXIT line and nothing else; at that rate the old code fails the case nearly
# every run. bash 3.2 never showed it, so on the macOS floor the case passes
# either way; Linux CI's bash 5 is what checks it.
TRAPS="$T/caller-traps"
: >"$TRAPS"
(
    trap 'echo exit >>"$TRAPS"' EXIT
    trap 'echo term >>"$TRAPS"; exit 143' TERM
    i=0
    while [ "$i" -lt 1000 ]; do
        dc_with_deadline 30 true
        i=$((i + 1))
    done
)
eq "deadline: a caller's EXIT and TERM traps never run in the watcher" "exit" "$(cat "$TRAPS")"
START=$(date +%s)
dc_with_deadline 1 sleep 20; RC=$?
eq  "deadline: a command past it is 124" 124 "$RC"
if [ $(( $(date +%s) - START )) -lt 10 ]; then ok "deadline: returns at the deadline"; else bad "deadline: returns at the deadline" ""; fi
# No watcher sleep outlives a quick command: its sleep length is unique to
# this run, so any process still running it afterwards is this run's leak. The
# fraction holds the whole process id, padded to a fixed width, which no other
# running copy has, and then the start second, for a sleep an earlier run with
# a reused id left behind (it would run for 11 hours).
# The length is what marks the sleep, not a link to sleep in this run's own
# directory as in scripts/lib/preflight-probe_test.sh: the watcher runs plain
# `sleep`, so a link would need a `sleep` function that execs it, and exec
# would hide a watcher that runs its sleep in the foreground, since the TERM
# that stops the watcher would then stop the sleep too.
# The check runs the moment the call returns, with no pause: the watcher
# waits on its sleep before it exits, so a sleep still listed here is a leak,
# not a slow exit.
LEN="40000.$(printf '%07d' "$$")$(date +%s)"
# own_sleeps: the ids of the processes running that sleep. The command line is
# compared whole and as plain text, so a zombie (<defunct> or [sleep]
# <defunct>) and this search's own processes don't match. awk reads all of
# ps's output, so ps never dies of SIGPIPE under pipefail.
own_sleeps() {
    ps -A -ww -o pid= -o args= | OWN="sleep $LEN" awk '{
        pid = $1
        sub(/^[ \t]*[0-9]+[ \t]+/, "")
        if ($0 == ENVIRON["OWN"]) print pid
    }'
}
# no_watcher_left <case>: the check, run right after a call. A sleep it finds
# is reported, then stopped by its id, so it neither outlives the suite nor
# counts again in the next case. An id can be reused between the search and
# the kill, so the command line is read again just before it.
no_watcher_left() {
    local left p
    left=$(own_sleeps)
    if [ -z "$left" ]; then ok "$1"; return; fi
    bad "$1" "still running sleep $LEN: $left"
    for p in $left; do
        [ "$(ps -ww -o args= -p "$p")" = "sleep $LEN" ] && kill -KILL "$p" 2>/dev/null
    done
}
# watcher_sleeping: waits WATCH_TURNS turns of 0.1 s for the watcher's sleep to
# run; 1 when it never does. The same search as no_watcher_left, so a search
# that finds nothing fails here rather than passing there.
WATCH_TURNS=50
watcher_sleeping() {
    local i=0
    until [ -n "$(own_sleeps)" ]; do [ "$i" -ge "$WATCH_TURNS" ] && return 1; "$SLEEP" 0.1; i=$((i + 1)); done
}
# ps isn't on run-tests.sh's PATH, so the check takes the system's and puts it
# on PATH for this block alone, keeping it out of the cases that read
# dispatch-common.sh's own ps fallback. With no ps to check with, the case
# fails rather than passing unchecked.
PS_BIN=$(command -v ps 2>/dev/null)
for p in /bin/ps /usr/bin/ps; do [ -n "$PS_BIN" ] && break; [ -x "$p" ] && PS_BIN=$p; done
if [ -z "$PS_BIN" ]; then
    bad "deadline: no watcher left behind" "no ps on PATH, at /bin/ps or at /usr/bin/ps to check it with"
else
    mkdir -p "$T/ps-bin" && ln -sf "$PS_BIN" "$T/ps-bin/ps"
    SAVED_PATH=$PATH
    PATH="$T/ps-bin:$PATH"
    dc_with_deadline "$LEN" true
    no_watcher_left "deadline: no watcher left behind"
    # bash drops a TERM that reaches the watcher's sleep before it execs (the
    # forked child still runs the watcher's trap). A sleep that ignores TERM
    # stands in for that one, and the command ends only once the sleep is
    # running, so the watcher has to stop it from its trap. The command fails
    # if it never sees the sleep, so the case can't pass without testing it.
    sleep() { if [ "$1" = "$LEN" ]; then trap '' TERM; exec sleep "$@"; fi; "$SLEEP" "$@"; }
    dc_with_deadline "$LEN" watcher_sleeping
    RC=$?
    unset -f sleep
    if [ "$RC" -ne 0 ]; then
        bad "deadline: no watcher left behind when its sleep ignores TERM" "the watcher's sleep was never seen running (status $RC)"
    else
        no_watcher_left "deadline: no watcher left behind when its sleep ignores TERM"
    fi
    # The control: that sleep never starts (one of another length runs in its
    # place), so watcher_sleeping waits in vain and the command fails.
    sleep() { if [ "$1" = "$LEN" ]; then exec "$SLEEP" 5; fi; "$SLEEP" "$@"; }
    WATCH_TURNS=3
    dc_with_deadline "$LEN" watcher_sleeping
    eq "control: the command fails when the watcher's sleep never starts" 1 "$?"
    WATCH_TURNS=50
    unset -f sleep
    PATH=$SAVED_PATH
fi
# bash also drops a TERM that reaches the watcher while `trap` installs its
# handler. A watcher that ignores TERM until the caller has sent one stands in
# for that, and the command ends once the watcher ignores it, so the caller's
# first TERM is always the one dropped. The caller has to send another: the
# handler notes in $T/termed that one arrived. A caller that sends no second
# one still returns, once it kills the watcher some five seconds later, so the
# time the call took wouldn't tell the two apart. As in the case above, the
# command fails if the watcher never gets there.
# Only the watcher's first trap is held back. Its handler's own `trap "" TERM`
# goes straight in.
trap() {
    local i=0 handler=$1
    if [ -z "$handler" ]; then builtin trap "$@"; return; fi
    shift
    builtin trap '' TERM
    : >"$T/ignoring"
    until [ -s "$T/terms" ] || [ "$i" -ge 100 ]; do "$SLEEP" 0.1; i=$((i + 1)); done
    builtin trap ": >'$T/termed'; $handler" "$@"
}
# kill: logs each TERM in $T/terms once it is sent. With TERMS=once only the
# first is sent, and each later one is logged as held.
kill() {
    if [ "$1" != -TERM ]; then builtin kill "$@"; return; fi
    if [ "$TERMS" = once ] && [ -s "$T/terms" ]; then echo held >>"$T/terms"; return 0; fi
    builtin kill "$@"
    echo sent >>"$T/terms"
}
# dropped_term <TERMS>: one call whose watcher drops the first TERM. Sets RC,
# TOOK and TERMED.
dropped_term() {
    local start
    TERMS=$1
    rm -f "$T/ignoring" "$T/termed"
    : >"$T/terms"
    start=$(date +%s)
    dc_with_deadline 20 sh -c 'i=0; until [ -e "$1" ]; do [ "$i" -ge 50 ] && exit 1; sleep 0.1; i=$((i + 1)); done' _ "$T/ignoring"
    RC=$?
    TOOK=$(( $(date +%s) - start ))
    if [ -e "$T/termed" ]; then TERMED=arrived; else TERMED="no TERM arrived"; fi
}
dropped_term all
if [ "$RC $TERMED" = "0 arrived" ] && [ "$TOOK" -lt 10 ]; then
    ok "deadline: a TERM the watcher drops as its trap goes in still stops it"
else
    bad "deadline: a TERM the watcher drops as its trap goes in still stops it" "status $RC after ${TOOK}s, $TERMED"
fi
# The control: a caller that sends TERM once. The TERMs held back reach no one,
# so it skips the 0.05 s between them.
sleep() { [ "$1" = 0.05 ] || "$SLEEP" "$@"; }
dropped_term once
eq "control: no TERM arrives when the caller sends only one" "0 no TERM arrived, 1 sent, some held" \
    "$RC $TERMED, $(grep -c sent "$T/terms") sent, $(grep -q held "$T/terms" && echo some || echo none) held"
unset -f trap kill sleep
# A watcher that never installs its trap ignores every TERM, and stands in for
# one that won't stop: after about five seconds of TERMs the caller kills it
# and returns the command's own status, well before the deadline. The
# watcher's sleep is left to run out its 30 seconds.
trap() { builtin trap '' TERM; : >"$T/deaf"; }
START=$(date +%s)
dc_with_deadline 30 sh -c 'i=0; until [ -e "$1" ]; do [ "$i" -ge 50 ] && exit 1; sleep 0.1; i=$((i + 1)); done' _ "$T/deaf"
RC=$?
unset -f trap
if [ "$RC" -eq 0 ] && [ $(( $(date +%s) - START )) -lt 20 ]; then
    ok "deadline: a watcher that won't stop is killed and the call returns"
else
    bad "deadline: a watcher that won't stop is killed and the call returns" "status $RC after $(( $(date +%s) - START ))s"
fi
OUT=$(dc_with_deadline 30 echo hi); eq "deadline: output passes through a \$(...) promptly" hi "$OUT"
# deadline_when_ready <file> <command...>: the command under a one-second
# deadline that starts to run only once the command has written <file>, so a
# slow start holds the deadline back instead of racing it. The watcher's sleep
# does the waiting (its subshell inherits the function). A command that never
# writes the file gets the deadline after 600 rounds, a minute or more. The real
# sleep is called by its path, never as `command sleep`: in a background
# function, bash 3.2 (macOS) lets that program replace the shell, so the stand-in
# ended with its first sleep and the deadline came at once.
# A command that writes <file>.started first has its start noted too, in rounds
# of 0.1 s. Every round starts a program, as the command's start does, so a slow
# host makes the rounds longer rather than more.
# Each step leaves a line in $T/deadline, in the order they happen, timed by
# the test's own $SECONDS. The lines are written and read by builtins alone, so
# a program that fails to run on a busy host can't lose one.
deadline_when_ready() {
    local ready="$1" rc start=$SECONDS
    shift
    rm -f "$ready" "$ready.started"
    echo "called at $start" >"$T/deadline"
    sleep() {
        local i=0 up="" seen=""
        [ "$1" = 1 ] || { "$SLEEP" "$@"; return; }
        echo "sleep entered at $SECONDS" >>"$T/deadline"
        while :; do
            # Looked at before the start mark, which is written first: once the
            # file is seen, the mark is there too, however slow this shell is.
            [ ! -s "$ready" ] || seen=yes
            if [ -z "$up" ] && [ -e "$ready.started" ]; then up=yes; echo "command started after $i rounds" >>"$T/deadline"; fi
            if [ -n "$seen" ] || [ "$i" -ge 600 ]; then break; fi
            "$SLEEP" 0.1
            i=$((i + 1))
        done
        if [ -n "$seen" ]; then echo "file seen after $i rounds" >>"$T/deadline"; else echo "file not seen in $i rounds" >>"$T/deadline"; fi
        echo "second started at $SECONDS" >>"$T/deadline"
        "$SLEEP" 1 || return
        echo "second over at $SECONDS" >>"$T/deadline"
        return 0
    }
    dc_with_deadline 1 "$@"
    rc=$?
    echo "status $rc after $((SECONDS - start)) s, returned at $SECONDS" >>"$T/deadline"
    unset -f sleep
    return "$rc"
}
# deadline_notes: reads those lines right after a call. NOTES is all of them,
# for a failure. AFTER is the seconds from the start of the deadline's second
# until the test has the call back, so a process that holds a $(...) open counts.
# It is empty unless that second was over when the function returned. ROUNDS is
# the rounds until the command started, and empty when no start was noted.
deadline_notes() {
    local line started="" over="" returned=""
    ROUNDS=""
    echo "back in the test at $SECONDS" >>"$T/deadline"
    NOTES=""
    AFTER=""
    while read -r line; do
        NOTES="$NOTES${NOTES:+; }$line"
        case "$line" in
            "command started after "*) ROUNDS=${line#command started after }; ROUNDS=${ROUNDS% rounds} ;;
            "second started at "*) started=${line##* } ;;
            "second over at "*) over=yes ;;
            *", returned at "*) returned=$over ;;
            "back in the test at "*) [ -z "$returned" ] || AFTER=$((${line##* } - started)) ;;
        esac
    done <"$T/deadline"
}
# The deadline's TERM reaches only the command's own pid; under dc_tree it
# reaches the command's children too. The child's stdout goes nowhere, as a
# git remote helper's goes to git, so nothing holds the $(...) open.
cat >"$T/forks.sh" <<EOF
#!/usr/bin/env bash
: >"$T/child.started"
sleep 120 >/dev/null & echo \$! >"$T/child"; wait
EOF
chmod +x "$T/forks.sh"
OUT=$(deadline_when_ready "$T/child" dc_tree "$T/forks.sh"); RC=$?
deadline_notes
if [ "$RC" -eq 124 ]; then ok "deadline under dc_tree: a command past it is 124"; else bad "deadline under dc_tree: a command past it is 124" "$NOTES"; fi
if [ -z "$AFTER" ]; then
    bad "deadline under dc_tree: returns at the deadline" "the deadline's second wasn't seen to end before the return: $NOTES"
elif [ "$AFTER" -lt 10 ]; then
    ok "deadline under dc_tree: returns at the deadline"
else
    bad "deadline under dc_tree: returns at the deadline" "it returned $AFTER s after the deadline started: $NOTES"
fi
# dc_tree must not hold the command back. On a busy macOS host the command had
# started after 1 round in 200 of 200 runs, and with a planted 1.5 s delay after
# 10 to 12, so 8 leaves room on both sides.
if [ -n "$ROUNDS" ] && [ "$ROUNDS" -le 8 ]; then
    ok "deadline under dc_tree: the command starts at once"
else
    bad "deadline under dc_tree: the command starts at once" "rounds until its start: ${ROUNDS:-none noted}, limit 8: $NOTES"
fi
CHILD=
[ ! -s "$T/child" ] || read -r CHILD <"$T/child"
# A child the TERM reached may take a while to end and be reaped, so it gets
# up to 30 seconds. One the TERM missed runs its whole 120, so it is still
# there after them.
END=$((SECONDS + 30))
while [ -n "$CHILD" ] && [ "$SECONDS" -lt "$END" ] && kill -0 "$CHILD" 2>/dev/null; do sleep 0.05; done
if [ -z "$CHILD" ]; then
    bad "deadline under dc_tree: the command's child is stopped too" "the command never started its child: $NOTES"
elif kill -0 "$CHILD" 2>/dev/null; then
    kill -KILL "$CHILD" 2>/dev/null
    bad "deadline under dc_tree: the command's child is stopped too" "pid $CHILD still running: $NOTES"
else
    ok "deadline under dc_tree: the command's child is stopped too"
fi
( dc_tree sh -c 'exit 3' ); eq "dc_tree: the command's own status" 3 "$?"

# A line bash prints about its own job control while dc_tree starts the command
# stays out of the command's stderr (shirabe#3546). bash's new child prints it
# when it can't set its process group, before it applies the command's
# redirections. Only Linux lets a test bring that about (the case after these),
# so here bash prints another message of its own there: its trace, with the
# line as PS4. The `set` below turns the trace on for just the time that
# dc_tree has `set -m` on, and marks that it did.
#
# What this can't show: the shell that starts the command traces too, so a
# line here needn't be the child's, and for a { } group bash traces after the
# group's redirections, where the real line comes before them.
# teardown-questions_engine_test.sh has a copy of this `set`.
BASH_LINE="dispatch-common.sh: child setpgid (52793 to 52793): Operation not permitted"
traced() { # traced <command...>: runs it with bash's line in place; in a subshell
    PS4="$BASH_LINE "
    set() {
        case "$1" in
            -m) : >"$T/traced"; builtin set -m; builtin set -x ;;
            +m) builtin set +x; builtin set +m ;;
            *) builtin set "$@" ;;
        esac
    }
    "$@"
}
# What the command prints is its own, a line that reads like bash's included.
cat >"$T/speaks.sh" <<EOF
#!/usr/bin/env bash
read -r line
echo "read \$line, given \$*"
echo "$BASH_LINE" >&2
echo "a word of its own" >&2
exit 3
EOF
chmod +x "$T/speaks.sh"
speaks() { { builtin set +x; } 2>/dev/null; "$T/speaks.sh" "$@"; }
OWN="$BASH_LINE
a word of its own"
echo in >"$T/tree.in"
# The check itself: started without dc_tree, the command gets bash's line too,
# so it's there more often than the once that speaks.sh prints it.
plain_start() { set -m 2>/dev/null; "$@" & set +m 2>/dev/null; wait "$!"; }
( traced plain_start "$T/speaks.sh" a "b c" ) <"$T/tree.in" >"$T/tree.out" 2>"$T/tree.err"
if [ "$(grep -cF "$BASH_LINE" "$T/tree.err")" -gt 1 ]; then
    ok "bash's own line: a plain start lets it through"
else
    bad "bash's own line: a plain start lets it through" "$(cat "$T/tree.err")"
fi
for how in "$T/speaks.sh" speaks; do
    rm -f "$T/traced"
    ( traced dc_tree "$how" a "b c" ) <"$T/tree.in" >"$T/tree.out" 2>"$T/tree.err"
    eq "dc_tree, ${how##*/}: the status, with bash's own line in place" 3 "$?"
    [ -e "$T/traced" ] && ok "dc_tree, ${how##*/}: bash's own line was in place" || bad "dc_tree, ${how##*/}: bash's own line was in place" "dc_tree never called the set above with -m"
    eq "dc_tree, ${how##*/}: no job-control line from bash, and all of the command's own" "$OWN" "$(cat "$T/tree.err")"
    eq "dc_tree, ${how##*/}: stdin and stdout are the command's own" "read in, given a b c" "$(cat "$T/tree.out")"
done
# The line itself: on Linux a filter makes every setpgid fail, so bash's new
# child prints it as it does on macOS. A host that can't show it says so.
cat >"$T/no-setpgid.py" <<'EOF'
import ctypes, os, platform, struct, sys
nr = {"x86_64": 109, "aarch64": 154}[platform.machine()]
rows = [(0x20, 0, 0, 0), (0x15, 0, 1, nr), (6, 0, 0, 0x00050001), (6, 0, 0, 0x7FFF0000)]
code = ctypes.create_string_buffer(b"".join(struct.pack("HBBI", *r) for r in rows))
class Prog(ctypes.Structure):
    _fields_ = [("n", ctypes.c_ushort), ("p", ctypes.c_void_p)]
libc = ctypes.CDLL(None, use_errno=True)
if libc.prctl(38, 1, 0, 0, 0) or libc.prctl(22, 2, ctypes.byref(Prog(4, ctypes.addressof(code))), 0, 0):
    sys.exit("no filter")
os.execvp(sys.argv[1], sys.argv[1:])
EOF
# run-tests.sh puts only a shipped script's declared tools on PATH. python3 is
# this test's own tool, so without one there it's taken by its full path.
PYTHON3=$(command -v python3) || { PYTHON3=; [ ! -x /usr/bin/python3 ] || PYTHON3=/usr/bin/python3; }
no_setpgid() { "${PYTHON3:-python3}" "$T/no-setpgid.py" "$BASH" -c '. "$1"; shift; "$@"' _ "$HERE/dispatch-common.sh" "$@"; }
# shellcheck disable=SC2016 # the inner bash expands it
REAL=$(no_setpgid eval 'set -m; true & wait' 2>&1)
case "$REAL" in
    *"child setpgid ("*"Operation not permitted"*)
        no_setpgid dc_tree "$T/speaks.sh" a "b c" <"$T/tree.in" >"$T/tree.out" 2>"$T/tree.err"
        eq "dc_tree, bash's real job-control line: the command's status" 3 "$?"
        eq "dc_tree, bash's real job-control line: it's gone, and the command's lookalike arrives" "$OWN" "$(cat "$T/tree.err")" ;;
    *)
        echo "SKIP: bash's setpgid can't be made to fail here; hosted Linux has to run the two cases with bash's real job-control line"
        if [ -n "${CI:-}" ] && [ "$(uname -s)" = Linux ]; then bad "dc_tree, bash's real job-control line: hosted Linux runs the cases" "$REAL"; fi ;;
esac
# A command bash can't start (shirabe#3546). After a failed fork bash leaves
# the shell inside `set -m`'s stretch, with $! still an older job's. The `set`
# below leaves it there too, on every host and at once.
UNSTARTED="dispatch-common.sh: bash could not start the command, so it never ran"
no_fork() {
    set() { case "$1" in -m) exit 254 ;; *) builtin set "$@" ;; esac; }
    "$@"
}
# older_left <pid>: whether an older job is still there a second later, in
# OLDER; then it's stopped. A job that was sent a TERM can answer for a moment.
older_left() {
    local i=0
    while [ "$i" -lt 20 ] && kill -0 "$1" 2>/dev/null; do "$SLEEP" 0.05; i=$((i + 1)); done
    if kill -KILL "$1" 2>/dev/null; then OLDER=alive; else OLDER=gone; fi
}
# beside_older <command...>: runs it in a shell that has an older job, and
# gives back whether that job outlived it in OLDER.
beside_older() {
    local rc
    ( "$SLEEP" 60 </dev/null >/dev/null 2>&1 & echo "$!" >"$T/older"; "$@" )
    rc=$?
    read -r OLDER <"$T/older"
    older_left "$OLDER"
    return "$rc"
}
beside_older no_fork dc_tree touch "$T/unstarted.ran" >"$T/tree.out" 2>"$T/tree.err"
eq "dc_tree, a start that fails: 123" 123 "$?"
eq "dc_tree, a start that fails: a sentence of its own" "$UNSTARTED" "$(cat "$T/tree.err")"
eq "dc_tree, a start that fails: an older job is left alone" alive "$OLDER"
[ ! -e "$T/unstarted.ran" ] && ok "dc_tree, a start that fails: the command didn't run" || bad "dc_tree, a start that fails: the command didn't run" "it ran"
( no_fork dc_tree true ) 2>&-; eq "dc_tree, a start that fails with stderr closed: 123" 123 "$?"
dc_with_deadline 60 no_fork dc_tree true 2>"$T/tree.err"; eq "dc_tree, a start that fails under a deadline: 123" 123 "$?"
# The same with bash's own failed fork, under a limit on processes. bash 5
# retries for about 14 seconds, so the second, which gets a TERM meanwhile,
# runs beside the first. Its older job sleeps longer than the first call can
# take, so that it isn't gone by itself. root has no such limit.
if [ "$(id -u)" -ne 0 ]; then
    limited() { ulimit -Su 1; dc_tree touch "$T/limited.ran"; }
    ( "$SLEEP" 180 </dev/null >/dev/null 2>&1 & echo "$!" >"$T/older.term"; limited ) >/dev/null 2>&1 &
    TERMED=$!
    ( "$SLEEP" 1; kill -TERM "$TERMED" ) 2>/dev/null &
    START=$SECONDS
    outer() { beside_older limited 2>"$T/tree.err"; }
    outer 2>"$T/outer.err"
    eq "dc_tree, a failed fork: 123" 123 "$?"
    TOOK=$((SECONDS - START))
    eq "dc_tree, a failed fork: a sentence of its own, and nothing of bash's" "$UNSTARTED" "$(cat "$T/tree.err")"
    eq "dc_tree, a failed fork: an older job is left alone" alive "$OLDER"
    eq "dc_tree, a failed fork: nothing of bash's on an outer stderr either" "" "$(cat "$T/outer.err")"
    if [ "$TOOK" -lt 40 ]; then ok "dc_tree, a failed fork: it doesn't wait for the older job"; else bad "dc_tree, a failed fork: it doesn't wait for the older job" "it took $TOOK s"; fi
    wait "$TERMED"; RC=$?
    case "$RC" in # bash 3.2 doesn't retry, so it's over before the TERM
        123|143) ok "dc_tree, a TERM while bash retries the fork: it ends" ;;
        *) bad "dc_tree, a TERM while bash retries the fork: it ends" "status $RC" ;;
    esac
    # Only bash 3.2 gets as far as dc_tree's EXIT trap here, so only there
    # would this see the trap stop the older job.
    read -r OLDER <"$T/older.term"
    older_left "$OLDER"
    eq "dc_tree, a TERM while bash retries the fork: an older job is left alone" alive "$OLDER"
    [ ! -e "$T/limited.ran" ] && ok "dc_tree, a failed fork: the command didn't run" || bad "dc_tree, a failed fork: the command didn't run" "it ran"
else
    echo "SKIP: root has no limit on processes; the cases with bash's own failed fork did not run"
fi
# No descriptor left for the start: bash can't point its stderr elsewhere.
( ulimit -n 3; dc_tree touch "$T/unstarted.ran" ) 2>"$T/tree.err"
eq "dc_tree, no free descriptor: 123" 123 "$?"
if grep -qF "bash could not start the command, so it never ran: no free file descriptor" "$T/tree.err"; then ok "dc_tree, no free descriptor: a sentence of its own"; else bad "dc_tree, no free descriptor: a sentence of its own" "$(cat "$T/tree.err")"; fi
[ ! -e "$T/unstarted.ran" ] && ok "dc_tree, no free descriptor: the command didn't run" || bad "dc_tree, no free descriptor: the command didn't run" "it ran"
# Too few descriptors for bash to keep a stream it redirects: bash 3.2 says so
# in no status, and what the command prints would be lost.
for n in 4 8; do
    ( ulimit -n "$n"; dc_tree echo ran ) >"$T/tree.out" 2>"$T/tree.err"
    eq "dc_tree, a limit of $n descriptors: 123" 123 "$?"
    if grep -qF "bash could not start the command, so it never ran: no free file descriptor" "$T/tree.err"; then ok "dc_tree, a limit of $n descriptors: a sentence of its own"; else bad "dc_tree, a limit of $n descriptors: a sentence of its own" "$(cat "$T/tree.err")"; fi
    eq "dc_tree, a limit of $n descriptors: the command didn't run" "" "$(cat "$T/tree.out")"
done
# As its callers use it: the first job of a new shell under `set -u`, where
# bash 3.2 takes $! for an unbound variable.
fresh() { # fresh <shell text>: runs it in such a shell, with the file sourced
    "$BASH" -c 'set -u; . "$1"; eval "$2"' _ "$HERE/dispatch-common.sh" "$1" 2>&1
}
eq "dc_tree, a new shell under set -u: the command runs" "ran 3" "$(fresh 'dc_with_deadline 60 dc_tree sh -c "printf \"ran \"; exit 3"; echo "$?"')"
eq "dc_tree, a new shell under set -u: a start that fails" "$UNSTARTED
123" "$(fresh "$(declare -f no_fork)"'
dc_with_deadline 60 no_fork dc_tree true; echo "$?"')"
eq "dc_tree, a new shell under set -u: a function runs under it too" yes "$(fresh 'f() { case $- in *u*) echo yes ;; *) echo no ;; esac; }; dc_with_deadline 60 dc_tree f')"
# A TERM once the command has started, before dc_tree knows its number: the
# `set` below sends it at `set +m`, still inside the start.
cat >"$T/stays.sh" <<EOF
#!/usr/bin/env bash
echo \$\$ >"$T/stays"
exec "$SLEEP" 60 </dev/null >/dev/null 2>&1
EOF
chmod +x "$T/stays.sh"
term_in_start() {
    set() {
        case "$1" in
            +m)
                while [ ! -s "$T/stays" ]; do "$SLEEP" 0.05; done
                sh -c 'kill -TERM "$PPID"'
                builtin set +m ;;
            *) builtin set "$@" ;;
        esac
    }
    "$@"
}
beside_older term_in_start dc_tree "$T/stays.sh" 2>"$T/tree.err"
eq "dc_tree, a TERM during the start: 143" 143 "$?"
eq "dc_tree, a TERM during the start: an older job is left alone" alive "$OLDER"
read -r CHILD <"$T/stays"
END=$((SECONDS + 10))
while [ "$SECONDS" -lt "$END" ] && kill -0 "$CHILD" 2>/dev/null; do "$SLEEP" 0.05; done
if ! kill -KILL "$CHILD" 2>/dev/null; then ok "dc_tree, a TERM during the start: the command is stopped"
elif [ "${BASH_VERSINFO[0]}" -lt 4 ]; then echo "SKIP: bash 3.2 runs no EXIT trap at a TERM, so the command that had just started isn't stopped there"
else bad "dc_tree, a TERM during the start: the command is stopped" "pid $CHILD still running"; fi
# The trap that tells a failed start is there for the start alone: gone after
# it, whatever the command's status, and never run by a function started.
for n in 0 3; do
    eq "dc_tree, a command that ends $n: no EXIT trap is left" "$n " "$( ( dc_tree sh -c "exit $n"; printf '%s ' "$?"; trap -p EXIT ) 2>&1)"
done
early() { exit 7; }
eq "dc_tree, a function that exits: its own status and no sentence" "7" "$( ( dc_tree early; echo "$?" ) 2>&1)"
dies() { sh -c 'kill -TERM "$PPID"'; "$SLEEP" 5; }
eq "dc_tree, a function a TERM ends: 143 and no sentence" "143" "$( ( dc_tree dies; echo "$?" ) 2>&1 | grep -v Terminated)"
own_trap() { trap 'echo its own trap' EXIT; exit 4; }
eq "dc_tree, a function with an EXIT trap: that one runs" "its own trap
4" "$( ( dc_tree own_trap; echo "$?" ) 2>&1)"
# The command sees the descriptors its caller has open and no other.
cat >"$T/fds.sh" <<'EOF'
#!/usr/bin/env bash
for n in 3 4 5 6 7 8 9; do if { : >&"$n"; } 2>/dev/null; then printf '%s ' "$n"; fi; done
EOF
chmod +x "$T/fds.sh"
eq "dc_tree: the command sees its caller's descriptors alone" "$("$T/fds.sh" 3</dev/null 5>/dev/null)" "$(dc_tree "$T/fds.sh" 3</dev/null 5>/dev/null)"
eq "dc_tree: a closed stderr stays closed, and the command runs" closed "$(dc_tree bash -c 'if : >&2; then echo open; else echo closed; fi' 2>&-)"
# The shell gets its stderr back: bash's notice that a signal killed the
# command still arrives. The command waits a second, so that it dies once
# dc_tree is waiting for it.
# shellcheck disable=SC2016 # the inner sh expands $1 and $$
OUT=$( ( dc_tree sh -c '"$1" 1; kill -KILL $$' _ "$SLEEP" ) 2>&1 )
if [ -n "$OUT" ]; then ok "dc_tree: bash's notice of a killed command arrives"; else bad "dc_tree: bash's notice of a killed command arrives" "nothing on stderr"; fi
# In POSIX mode a failed redirection on a special builtin ends the shell, so
# looking for a free descriptor mustn't be one.
# shellcheck disable=SC2016 # the inner bash expands $1
eq "dc_tree: a shell in POSIX mode runs the command too" "ran 3" "$(bash --posix -c '. "$1"; ( dc_tree sh -c "printf \"ran \"; exit 3" ); echo "$?"' _ "$HERE/dispatch-common.sh" 2>&1)"
# A process that a function leaves behind, with its own streams elsewhere,
# doesn't hold the caller's stderr open. This one ends once its file is gone.
leaves() { ( i=0; while [ -e "$T/stay" ] && [ "$i" -lt 300 ]; do "$SLEEP" 0.2; i=$((i + 1)); done ) </dev/null >/dev/null 2>&1 & }
: >"$T/stay"
START=$SECONDS
OUT=$(dc_tree leaves 2>&1)
TOOK=$((SECONDS - START))
rm -f "$T/stay"
if [ "$TOOK" -lt 30 ]; then ok "dc_tree: what a function leaves behind holds no stderr"; else bad "dc_tree: what a function leaves behind holds no stderr" "the call came back after $TOOK s"; fi
# The watcher writes its mark before it kills the command. A kill that pauses
# after every TERM (the watcher's subshell inherits the function) holds the
# command's end and the caller's TERM to the watcher wide apart, so with the
# mark moved back after the kill, that TERM would always land first and a
# deadline that passed would read as the killed command's 143.
kill() { builtin kill "$@"; local rc=$?; [ "${1-}" = -TERM ] && sleep 0.5; return $rc; }
dc_with_deadline 1 sleep 20; eq "deadline: still 124 when the caller's TERM reaches the watcher right after its kill" 124 "$?"
# A command that exits 0 from its own TERM trap keeps its 0 (its trap stops
# the sleep it started, so nothing outlives the case). The deadline waits for
# the trap to be in. The trap notes that it ran, since a command no deadline
# stopped would exit 0 too.
rm -f "$T/trapped.ran"
deadline_when_ready "$T/trapped" sh -c 'trap "kill \$!; echo x >\"\$1.ran\"; exit 0" TERM; sleep 20 & echo x >"$1"; wait' _ "$T/trapped"; RC=$?
if [ -s "$T/trapped.ran" ]; then GOT="$RC, stopped"; else GOT="$RC, not stopped"; fi
if [ "$GOT" != "0, stopped" ]; then deadline_notes; GOT="$GOT ($NOTES)"; fi
eq "deadline: a command that exits 0 as the deadline stops it keeps 0" "0, stopped" "$GOT"
unset -f kill

# --- the invocation and the holding's mode ---------------------------------------------
#
# A review_level adds its flags after the entry flags and before --koto-leg;
# the mode cell leaves them out, so a re-brief that rebuilds run_mode from it
# and keeps review_level doesn't give them twice.

printf '%s' '{"entry_point":"work-on","entry_args":["#12"],"run_mode":"--auto"}' >"$T/inv.json"
eq  "invocation: without a review level" "/shirabe:work-on #12 --auto" "$(dc_invocation "$T/inv.json")"
eq  "invocation: with a leg" "/shirabe:work-on #12 --auto --koto-leg=r_1:work-on" "$(dc_invocation "$T/inv.json" r_1:work-on)"
jq -c '.review_level = {"ceiling": "standard", "floor": "light"}' "$T/inv.json" >"$T/inv-rl.json"
eq  "invocation: the bound, floor first, before the leg" \
    "/shirabe:work-on #12 --auto --review-floor=light --review-ceiling=standard --koto-leg=r_1:work-on" \
    "$(dc_invocation "$T/inv-rl.json" r_1:work-on)"
jq -c '.review_level = {"ceiling": "standard"}' "$T/inv.json" >"$T/inv-c.json"
eq  "invocation: a ceiling alone" "/shirabe:work-on #12 --auto --review-ceiling=standard" "$(dc_invocation "$T/inv-c.json")"
eq  "mode: leaves the bound out" "--auto" "$(dc_mode "$T/inv-rl.json")"
jq -c --arg m "$(dc_mode "$T/inv-rl.json")" '.run_mode = $m | .entry_args = [.entry_args[0]]' "$T/inv-rl.json" >"$T/inv-re.json"
eq  "mode: a re-brief from the mode cell gives the bound once" \
    "/shirabe:work-on #12 --auto --review-floor=light --review-ceiling=standard" "$(dc_invocation "$T/inv-re.json")"

# The table against the skills it names: every skill exists, every template a
# leg admits exists and declares each pinned variable, and every flag's stem
# is one the skill's own SKILL.md mentions. A skill that renames a flag or a
# template shows up here, not at a worker's attach.
SKILLS="$HERE/../.."
while IFS='	' read -r skill leg tpls pinned flags vis instead; do
    case "$skill" in '' | '#'*) continue ;; esac
    [ -f "$SKILLS/$skill/SKILL.md" ] && ok "table: $skill exists" || bad "table: $skill exists" ""
    case "$vis" in
        any | public | private) [ -n "$instead" ] && ok "table: $skill's target visibility is any, public or private" ||
            bad "table: $skill's row has seven fields" "" ;;
        *) bad "table: $skill's target visibility is any, public or private" "[$vis]" ;;
    esac
    # Every shipped row carries all seven fields: a row cut short would read as
    # unrestricted, so the table itself is held to its full shape.
    if [ "$instead" = - ] || dc_entry_row "$instead" >/dev/null; then
        ok "table: $skill's alternative is - or an entry point"
    else
        bad "table: $skill's alternative is - or an entry point" "[$instead]"
    fi
    if [ "$tpls" != - ]; then
        IFS=, read -r -a TS <<EOF
$tpls
EOF
        for t in "${TS[@]}"; do
            # A skill's own template, or the plugin's shared one that
            # skill-session.sh opens (skill-session.md).
            f="$SKILLS/$skill/koto-templates/$t"
            [ -f "$f" ] || f="$SKILLS/../koto-templates/$t"
            [ -f "$f" ] && ok "table: $skill admits $t, which exists" || bad "table: $skill admits $t, which exists" "$f"
            if [ "$pinned" != - ]; then
                IFS=, read -r -a PS <<EOF
$pinned
EOF
                for p in "${PS[@]}"; do
                    grep -Eq "^  ${p%%=*}:" "$f" && ok "table: $t declares ${p%%=*}" || bad "table: $t declares ${p%%=*}" ""
                done
            fi
        done
    fi
    if [ "$flags" != - ]; then
        IFS=, read -r -a FS <<EOF
$flags
EOF
        for fl in "${FS[@]}"; do
            stem=${fl%%=*}
            grep -Fq -- "$stem" "$SKILLS/$skill/SKILL.md" && ok "table: $skill documents $stem" || bad "table: $skill documents $stem" ""
        done
    fi
done <"$DC_ENTRY_POINTS"

# --- unit matches past a pipe's capacity (shirabe#874) ---------------------------
# A pick.json whose units' forms run well past a pipe's buffer (6,000 issues,
# about 120 KiB of forms), with the unit asked for listed first. Piped into
# an early-exiting grep under pipefail, the writer was cut off once grep had
# matched and the match read as "not pick_facts' JSON" (exit 2); read without
# a pipe it matches every time.
jq -n '{scope: "discipline", host: "acme/widgets", units: [range(1; 6001) | {unit: "#\(.)", title: "t"}]}' > "$T/pick-big.json"
FORMS_BYTES=$(dc_unit_forms "$T/pick-big.json" | wc -c | tr -d ' ')
[ "$FORMS_BYTES" -gt 65536 ] && ok "unit matches: the forms run past a pipe's buffer ($FORMS_BYTES bytes)" \
    || bad "unit matches: the forms run past a pipe's buffer" "$FORMS_BYTES bytes"
um_rc=
for i in 1 2 3; do dc_unit_matches "#1" "$T/pick-big.json"; um_rc="$um_rc$?"; done
eq "unit matches: the first unit of a large pick matches, 3 of 3" 000 "$um_rc"
dc_unit_matches "acme/widgets#1" "$T/pick-big.json"; eq "unit matches: its host form too" 0 $?
dc_unit_matches "#6001" "$T/pick-big.json"; eq "unit matches: a unit pick didn't list doesn't" 1 $?
printf 'not json\n' > "$T/pick-bad.json"
dc_unit_matches "#1" "$T/pick-bad.json"; eq "unit matches: a file that isn't pick_facts' JSON is 2" 2 $?

# --- a roadmap/v4 milestone owed its verdict ----------------------------------------
# pick-facts.sh's facts on a roadmap/v4 roadmap where Milestone 2 depends on
# Milestone 1, whose verdict is owed: Milestone 2 is free and its brief's unit
# matches, while Milestone 1 has no form, so no brief for it renders.
jq -n '{scope: "roadmap", host: "acme/widgets", units: [
    {unit: "Milestone 1", number: 1, title: "Loader", done: true, takes_work: false, blocked: false, verdict_owed: true, landed: null},
    {unit: "Milestone 2", number: 2, title: "Registry", done: false, takes_work: true, blocked: false, verdict_owed: false, landed: null}]}' > "$T/pick-v4.json"
dc_unit_matches "Milestone 2: Registry" "$T/pick-v4.json"; eq "unit matches: v4, the dependent of an owed milestone" 0 $?
dc_unit_matches "Milestone 2" "$T/pick-v4.json"; eq "unit matches: v4, ... by its tag too" 0 $?
dc_unit_matches "Milestone 1" "$T/pick-v4.json"; eq "unit matches: v4, never the milestone owed its verdict" 1 $?
dc_unit_matches "Milestone 1: Loader" "$T/pick-v4.json"; eq "unit matches: v4, ... nor its titled form" 1 $?

# --- a finished job (shirabe#1182) -------------------------------------------------
# Finished means the job's own state file reads done, stopped or failed and
# the listing shows no live pid. The listing's state is never read: Claude
# Code 2.1.309 lists every job as working, a stopped one included. A live pid
# is this shell's; a dead one is a reaped child's.
CH="$T/claude-home"
JF=4b3597d2
mkdir -p "$CH/jobs/$JF"
jstate() { printf '%s\n' "$1" >"$CH/jobs/$JF/state.json"; }
sleep 0 &
DEAD=$!
wait "$DEAD"
LIVE=$$
# The rows are built before any $(...) that passes one: bash 3.2 keeps the
# backslash of a \" inside a double-quoted command substitution.
ROW_DEAD=$(jq -nc --argjson p "$DEAD" '{state: "working", pid: $p}')
ROW_LIVE=$(jq -nc --argjson p "$LIVE" '{state: "done", pid: $p}')
for s in done stopped failed; do
    jstate "{\"state\":\"$s\"}"
    yes "job: state file $s, listed working with no pid" dc_job_finished "$CH" "$JF" '{"state":"working"}'
    yes "job: state file $s, a null pid" dc_job_finished "$CH" "$JF" '{"state":"working","pid":null}'
    yes "job: state file $s, a dead pid" dc_job_finished "$CH" "$JF" "$ROW_DEAD"
    eq  "job: state file $s, a live pid" "job $JF is still running (pid $LIVE)" "$(dc_job_finished "$CH" "$JF" "$ROW_LIVE")"
done
jstate '{"state":"done"}'
yes "job: the listing's state missing" dc_job_finished "$CH" "$JF" '{}'
yes "job: the listing's state unknown" dc_job_finished "$CH" "$JF" '{"state":"waiting"}'
eq  "job: a pid that isn't one" "job $JF lists pid [abc], which is not a pid" \
    "$(dc_job_finished "$CH" "$JF" '{"pid":"abc"}')"
no  "job: pid 0 isn't one" dc_job_finished "$CH" "$JF" '{"pid":0}'
no  "job: a negative pid isn't one" dc_job_finished "$CH" "$JF" '{"pid":-1}'
no  "job: a row that isn't an object" dc_job_finished "$CH" "$JF" '[]'
no  "job: a row that isn't JSON" dc_job_finished "$CH" "$JF" 'not json'
no  "job: a job id that isn't one" dc_job_finished "$CH" "../$JF" '{}'
for row in '{"state":"done"}' '{"state":"working"}' '{"state":"done","pid":null}'; do
    jstate '{"state":"working"}'
    eq  "job: state file working, listed $row" "the state file of job $JF reads working" "$(dc_job_finished "$CH" "$JF" "$row")"
done
jstate '{"state":"waiting"}'
eq  "job: state file in an unknown state" "the state file of job $JF reads [waiting], which isn't known to be finished" \
    "$(dc_job_finished "$CH" "$JF" '{}')"
jstate '{"createdAt":"2026-10-01T09:00:00.000Z"}'
no  "job: state file with no state" dc_job_finished "$CH" "$JF" '{}'
jstate 'not json'
eq  "job: state file that isn't JSON" "the state file of job $JF is not readable JSON" "$(dc_job_finished "$CH" "$JF" '{}')"
rm -f "$CH/jobs/$JF/state.json"
eq  "job: no state file" "job $JF has no state file at $CH/jobs/$JF/state.json" "$(dc_job_finished "$CH" "$JF" '{}')"

# --- dc_leg_field: the one accessor for a leg key's child, rebriefed, opened, harness_id and dispatch_id ---
LK='{"request":"req-1","leg":"work-on","topic":"w","state":"open","child":"issue_7"}'
eq  "leg field: reads child" issue_7 "$(dc_leg_field "$LK" child)"
eq  "leg field: a field not set reads empty, exit 0" ":0" "$(dc_leg_field "$LK" rebriefed):$?"
eq  "leg field: sets rebriefed and keeps the rest" '2026-09-26T10:00:00Z issue_7 open' \
    "$(dc_leg_field "$LK" rebriefed 2026-09-26T10:00:00Z | jq -r '"\(.rebriefed) \(.child) \(.state)"')"
eq  "leg field: a set value reads back" 2026-09-26T09:00:00Z "$(dc_leg_field "$(dc_leg_field "$LK" opened 2026-09-26T09:00:00Z)" opened)"
eq  "leg field: the worker's harness id reads back" 0a1b2c3d-4e5f \
    "$(dc_leg_field "$(dc_leg_field "$LK" harness_id 0a1b2c3d-4e5f)" harness_id)"
eq  "leg field: and its dispatch id, the rest kept" "disp.1 issue_7" \
    "$(dc_leg_field "$LK" dispatch_id disp.1 | jq -r '"\(.dispatch_id) \(.child)"')"
for v in 0a1b2c3d4e5f4a6b8c7d9e0f1a2b3c4d 0a1b2c3d; do
    [[ $v =~ $DC_RE_HARNESS_ID ]] && ok "harness id pattern: takes $v" || bad "harness id pattern: takes $v" "refused"
done
for v in "0a1b2c3d;rm" "0a1b2c3d 4e5f" 0a1b Z0a1b2c3d ""; do
    [[ $v =~ $DC_RE_HARNESS_ID ]] && bad "harness id pattern: refuses [$v]" "taken" || ok "harness id pattern: refuses [$v]"
done
for v in "disp 1" "disp;1" "-disp" ""; do
    [[ $v =~ $DC_RE_DISPATCH_ID ]] && bad "dispatch id pattern: refuses [$v]" "taken" || ok "dispatch id pattern: refuses [$v]"
done
OUT=$(dc_leg_field "$LK" bound_child 2>&1); RC=$?
eq  "leg field: a field it doesn't know is refused: exit 2" 2 "$RC"
eq  "  ... and stderr names it" "dispatch-common: dc_leg_field: bound_child is not a leg key field (child, rebriefed, opened, harness_id, dispatch_id, origin_answer)" "$OUT"
dc_leg_field "$LK" child x >/dev/null 2>&1 && dc_leg_field "$LK" rebriefd x >/dev/null 2>&1
eq  "leg field: a misspelled field is refused on write too" 2 "$?"
dc_leg_field '["not","an","object"]' child >/dev/null 2>&1
eq  "leg field: a key that isn't an object: exit 2" 2 "$?"
dc_leg_field '{"child":7}' child >/dev/null 2>&1
eq  "leg field: a field that isn't a string: exit 2" 2 "$?"
# Every other coordinate script reaches those fields through dc_leg_field, so
# a rename here can't leave a writer or a reader on the old name.
DIRECT=$(cd "$HERE" && for f in *.sh *.jq; do
    # No case here: bash 3.2 misreads a case pattern's `)` inside $( ).
    if [[ $f == *_test.sh ]] || [ "$f" = dispatch-common.sh ]; then continue; fi
    grep -nE '\.(child|rebriefed|opened)\b|[{,] *(child|rebriefed|opened) *[,}]' "$f" | grep -vE '^[0-9]+: *#' | sed "s#^#$f:#"
done)
eq  "leg field: no other script reads or writes child, rebriefed or opened directly" "" "$DIRECT"

# --- a live, idle worker whose turn ended (shirabe#1594) ------------------------
# A worker that ends its turn to wait for its coordinator gets a state file
# reading done while its process lives on and `claude agents` lists it idle
# with a pid. The probe reads the job's own listing row, so that live pid makes
# it live; with no live pid listed the state file decides, as before.
LH="$T/live-home"
LJ=5c4608e3
LN=$(printf 'feat_9-%s' 0c9c9c9c)
mkdir -p "$LH/jobs/$LJ"
jq -n --arg n "$LN" '{name: $n, state: "done", pid: null}' >"$LH/jobs/$LJ/state.json"
LCLI="$T/claude-stub"
LROWS="$T/claude-agents.json"
printf '#!/usr/bin/env bash\n[ "$*" = "agents --json --all" ] || exit 1\n[ -f "%s.fail" ] && exit 1\ncat "%s"\n' \
    "$LROWS" "$LROWS" >"$LCLI"
chmod +x "$LCLI"
live() { DC_CLAUDE_HOME="$LH" DC_CLAUDE_CLI="$LCLI" dc_session_live "" "" "$LN"; }
jq -n --arg j "$LJ" --argjson p "$LIVE" '[{id: $j, status: "idle", state: "done", pid: $p}]' >"$LROWS"
eq  "live: a done job listed idle with a live pid is live" \
    "0 $LN is a running Claude job: job $LJ is still running (pid $LIVE)" "$(out=$(live); echo "$? $out")"
jq -n --arg j "$LJ" --argjson p "$LIVE" '[{id: "0000ffff", status: "idle", pid: 1}, {id: $j, status: "busy", state: "working", pid: $p}]' >"$LROWS"
eq  "live: ... found among other rows, busy" \
    "0 $LN is a running Claude job: job $LJ is still running (pid $LIVE)" "$(out=$(live); echo "$? $out")"
jq -n --arg j "$LJ" --argjson p "$DEAD" '[{id: $j, status: "idle", state: "done", pid: $p}]' >"$LROWS"
eq  "live: a done job listed with a dead pid has finished" \
    "1 $LN's Claude job $LJ has finished" "$(out=$(live); echo "$? $out")"
jq -n --arg j "$LJ" '[{id: $j, state: "done"}]' >"$LROWS"
eq  "live: a done job listed with no pid has finished" \
    "1 $LN's Claude job $LJ has finished" "$(out=$(live); echo "$? $out")"
jq -n '[{id: "0000ffff", status: "idle", pid: 1}]' >"$LROWS"
eq  "live: a done job the listing doesn't show has finished" \
    "1 $LN's Claude job $LJ has finished" "$(out=$(live); echo "$? $out")"
printf 'not json' >"$LROWS"
eq  "live: a listing that isn't JSON can't tell a done job finished" \
    "2 $LN's Claude job $LJ reads finished by its state file, but the claude agents listing can't be read to check its pid" \
    "$(out=$(live); echo "$? $out")"
jq -n --arg j "$LJ" --argjson p "$LIVE" '[{id: $j, status: "idle", pid: $p}]' >"$LROWS"
touch "$LROWS.fail"
eq  "live: a listing that can't be read can't tell a done job finished" \
    "2 $LN's Claude job $LJ reads finished by its state file, but the claude agents listing can't be read to check its pid" \
    "$(out=$(live); echo "$? $out")"
rm -f "$LROWS.fail"
jq -n --arg n "$LN" '{name: $n, state: "working"}' >"$LH/jobs/$LJ/state.json"
printf 'not json' >"$LROWS"
eq  "live: a working job is live whatever the listing says" \
    "0 $LN is a running Claude job: the state file of job $LJ reads working" "$(out=$(live); echo "$? $out")"


# --- the successor row settled against niwa's listing --------------------------------
#
# dc_successor_settle reads the Run successor row through DC_RECORD_STATE
# and the listing through NIWA. The stored set's stand-in keeps the row in a
# file, so each --successor write moves it and is logged; STW_RC fails a
# write. The niwa stand-in lists $SS/sessions.json, or fails with
# $SS/list-fail.
SS="$T/settle"
mkdir -p "$SS/root"
cat >"$SS/state.sh" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = --list ]; then
    jq -nc --arg s "$(cat "$SS/row" 2>/dev/null)" '{run: (if $s == "" then [] else [{key: "successor", value: $s, set_by: "coord", set: "2026-09-26T08:00Z"}] end)}'
    exit 0
fi
printf '%s\n' "$*" >>"$SS/writes.log"
[ "${STW_RC:-0}" = 0 ] || { echo "state-stored-set: refused: the row as it stands" >&2; exit "$STW_RC"; }
printf '%s %s 2026-11-25\n' "$4" "$5" >"$SS/row"
EOF
cat >"$SS/niwa" <<'EOF'
#!/usr/bin/env bash
[ "$1" = list ] || exit 64
[ ! -f "$SS/list-fail" ] || exit 1
cat "$SS/sessions.json"
EOF
chmod +x "$SS/state.sh" "$SS/niwa"
export SS
SET_S=succ_one-""1a2b3c4d
# settle <row> <listed: yes|no|fail>: prints "<rc>|<stdout>|<row after>|<writes>"
settle() {
    rm -f "$SS/row" "$SS/writes.log" "$SS/list-fail"
    [ -z "$1" ] || printf '%s\n' "$1" >"$SS/row"
    case "$2" in
        yes) printf '[{"name":"x","path":"/p","session_name":"%s"}]\n' "$SET_S" >"$SS/sessions.json" ;;
        no) printf '[]\n' >"$SS/sessions.json" ;;
        fail) : >"$SS/list-fail" ;;
    esac
    local out rc
    out=$(DC_RECORD_STATE="$SS/state.sh" NIWA="$SS/niwa" dc_successor_settle coord "$SS/root" 2>"$SS/err"); rc=$?
    printf '%s|%s|%s|%s' "$rc" "$out" "$(cat "$SS/row" 2>/dev/null)" "$(cat "$SS/writes.log" 2>/dev/null)"
}
TAB=$(printf '\t')
eq  "settle: no row is left alone" "0|$TAB||" "$(settle "" yes)"
eq  "settle: a dispatch-failed row is left alone" \
    "0|dispatch-failed succ-one 2026-09-26$TAB|dispatch-failed succ-one 2026-09-26|" "$(settle "dispatch-failed succ-one 2026-09-26" no)"
eq  "settle: a stranded row is left alone" \
    "0|stranded succ-one 2026-09-26$TAB|stranded succ-one 2026-09-26|" "$(settle "stranded succ-one 2026-09-26" yes)"
eq  "settle: a listed dispatching row is written dispatched" \
    "0|dispatched succ-one 2026-11-25$TAB$SET_S|dispatched succ-one 2026-11-25|--session coord --successor dispatched succ-one --by coord" \
    "$(settle "dispatching succ-one 2026-09-26" yes)"
eq  "settle: an unlisted dispatching row is left alone" \
    "0|dispatching succ-one 2026-09-26$TAB|dispatching succ-one 2026-09-26|" "$(settle "dispatching succ-one 2026-09-26" no)"
eq  "settle: an unlisted dispatched row is written stranded" \
    "0|stranded succ-one 2026-11-25$TAB|stranded succ-one 2026-11-25|--session coord --successor stranded succ-one --by coord" \
    "$(settle "dispatched succ-one 2026-09-26" no)"
eq  "settle: a listed dispatched row is left alone" \
    "0|dispatched succ-one 2026-09-26$TAB$SET_S|dispatched succ-one 2026-09-26|" "$(settle "dispatched succ-one 2026-09-26" yes)"
eq  "settle: a listing that can't be read writes nothing and returns 3" \
    "3|dispatched succ-one 2026-09-26$TAB|dispatched succ-one 2026-09-26|" "$(settle "dispatched succ-one 2026-09-26" fail)"
eq  "settle: ... for a dispatching row too" \
    "3|dispatching succ-one 2026-09-26$TAB|dispatching succ-one 2026-09-26|" "$(settle "dispatching succ-one 2026-09-26" fail)"
eq  "settle: ... and no row reads no listing" "0|$TAB||" "$(settle "" fail)"
export STW_RC=65
eq  "settle: a write the record refuses returns the writer's code" \
    "65|dispatched succ-one 2026-09-26$TAB|dispatched succ-one 2026-09-26|--session coord --successor stranded succ-one --by coord" \
    "$(settle "dispatched succ-one 2026-09-26" no)"
eq  "settle: ... its reason on stderr" "state-stored-set: refused: the row as it stands" "$(cat "$SS/err")"
export STW_RC=10
eq  "settle: ... a refused confirm too, the row printed as read" \
    "10|dispatching succ-one 2026-09-26$TAB$SET_S|dispatching succ-one 2026-09-26|--session coord --successor dispatched succ-one --by coord" \
    "$(settle "dispatching succ-one 2026-09-26" yes)"
unset STW_RC
# What the run keeps about its successor goes with a stranded row, and only
# with one. $SS/ctx/<key> is the run's context.
cat >"$SS/koto" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SS/koto.calls"
case "$1 $2" in
    # Every key with its value, through the filter in $SS/dash.jq when a case
    # wrote one; $SS/dash-fail makes it fail.
    "dashboard "*)
        [ ! -e "$SS/dash-fail" ] || exit 3
        (cd "$SS/ctx" && find . -type f | sed "s,^./,," | LC_ALL=C sort | while IFS= read -r k; do
            printf '%s\0' "$k"; cat "$k"; printf '\0'
        done) | jq -Rsc '(split("\u0000") | .[:-1]) as $f | {name: "coord", unlistedKeys: 0,
            keys: [range(0; $f | length; 2) as $i | $f[$i + 1] as $v | {key: $f[$i], locality: "local", stale: false,
                content: {type: "text", excerpt: $v[0:4096], truncated: ($v | length > 4096)}}]}' |
            if [ -f "$SS/dash.jq" ]; then jq -cf "$SS/dash.jq"; else cat; fi ;;
    "context exists") [ ! -e "$SS/ctx-fail" ] || exit 3; [ -f "$SS/ctx/$4" ] ;;
    "context get") [ ! -e "$SS/get-fail" ] || exit 3; cat "$SS/ctx/$4" ;;
    "context add") [ ! -e "$SS/ctx-fail" ] || exit 3; mkdir -p "$SS/ctx/${4%/*}" && cat >"$SS/ctx/$4" ;;
    "context remove") rm "$SS/ctx/$4" ;;
    # Sorted, as koto lists them: find's own order differs between file systems.
    "context list") [ ! -e "$SS/list-fail" ] || exit 3; (cd "$SS/ctx" && find . -type f | sed "s,^./,," | LC_ALL=C sort | jq -Rn --arg p "$5" "[inputs | select(startswith(\$p))]") ;;
    *) exit 64 ;;
esac
EOF
chmod +x "$SS/koto"
keep_three() { rm -rf "$SS/ctx"; mkdir -p "$SS/ctx/coord"; for k in successor successor_id successor_late handover_by other; do printf 'x' >"$SS/ctx/coord/$k"; done; }
kept() { ls "$SS/ctx/coord" 2>/dev/null | tr '\n' ' '; }
ksettle() { (export KOTO="$SS/koto"; settle "$@"); }
keep_three; ksettle "dispatched succ-one 2026-09-26" no >/dev/null
eq  "settle: a row written stranded drops what the run kept about its successor" "other " "$(kept)"
keep_three; ksettle "stranded succ-one 2026-09-26" no >/dev/null
eq  "settle: ... and so does a row already stranded, after a settle cut short" "other " "$(kept)"
for how in yes fail; do
    keep_three; ksettle "dispatched succ-one 2026-09-26" $how >/dev/null
    eq "settle: a successor that isn't stranded keeps all of it (listed: $how)" "handover_by other successor successor_id successor_late " "$(kept)"
done
# A listing that never answers is a listing that can't be read.
mv "$SS/niwa" "$SS/niwa.ok"; printf '#!/usr/bin/env bash\nexec sleep 20\n' >"$SS/niwa"; chmod +x "$SS/niwa"
keep_three; T0=$SECONDS
eq  "settle: a listing that hangs is cut off and writes nothing" \
    "3|dispatched succ-one 2026-09-26$TAB|dispatched succ-one 2026-09-26|" "$(DC_LIST_SECS=1; ksettle "dispatched succ-one 2026-09-26" no)"
if [ $((SECONDS - T0)) -lt 12 ]; then ok "settle: ... at its deadline"; else bad "settle: ... at its deadline" "took $((SECONDS - T0))s"; fi
eq  "settle: ... keeping the successor's id" "handover_by other successor successor_id successor_late " "$(kept)"
mv "$SS/niwa.ok" "$SS/niwa"

# --- a hand-over's deadline -----------------------------------------------------------
kdc() { (export KOTO="$SS/koto"; "$@"); }
rm -rf "$SS/ctx"
eq  "handover: none set prints nothing" "0 " "$(out=$(kdc dc_handover_by coord); echo "$? $out")"
NOW0=$(date +%s); kdc dc_handover_arm coord; eq "handover: arm exits 0" 0 $?
BY=$(kdc dc_handover_by coord)
if [ "${BY:-0}" -ge $((NOW0 + 1800)) ] && [ "$BY" -le $((NOW0 + 1860)) ]; then ok "handover: the deadline is half an hour off"; else bad "handover: the deadline is half an hour off" "$NOW0 $BY"; fi
eq  "handover: a bound that isn't a whole number of seconds is the default" "1800 90 " \
    "$(for v in soon 90; do SHIRABE_HANDOVER_BOUND_SECS=$v bash -c '. "$1"; echo "$DC_HANDOVER_SECS"' _ "$HERE/dispatch-common.sh"; done | tr '\n' ' ')"
printf 'soon' >"$SS/ctx/coord/handover_by"
eq  "handover: a deadline that isn't one returns 2" "2 " "$(out=$(kdc dc_handover_by coord); echo "$? $out")"
: >"$SS/ctx-fail"
eq  "handover: a context koto can't read returns 2" "2 " "$(out=$(kdc dc_handover_by coord); echo "$? $out")"
eq  "handover: ... and so does one it can't write" 2 "$(kdc dc_handover_arm coord; echo $?)"
rm -f "$SS/ctx-fail"
# --- dc_leg_get: a leg key is exactly one JSON object ---------------------------
LG="$SS/ctx/legs/req-1/work-on"
NL=$(printf "\nx"); NL=${NL%x}
mkdir -p "${LG%/*}"
eq  "leg get: a key that isn't there returns 1" "1 " "$(out=$(kdc dc_leg_get coord req-1 work-on 2>&1); echo "$? $out")"
printf '{"topic":\n"w"}\n' >"$LG"
eq  "leg get: one object, over two lines, is read" "0 w" "$(out=$(kdc dc_leg_get coord req-1 work-on); echo "$? $(jq -r .topic <<<"$out")")"
for v in '{"topic":"w"}{"topic":"x"}' '{} {"topic":"w"}' '' '[]' '{"topic":'; do
    printf '%s' "$v" >"$LG"
    eq  "leg get: [$v] returns 2 and says which key" "2 legs/req-1/work-on isn't exactly one JSON object" \
        "$(out=$(kdc dc_leg_get coord req-1 work-on 2>&1); echo "$? ${out##*$NL}")"
done
# --- dc_rebriefed_leg: the leg a re-brief moved a worker off ---------------------
# leg_key <request> <topic> [<json>]: a leg key as a run keeps it, the fields
# in <json> added.
leg_key() {
    local x=${3:-}
    [ -n "$x" ] || x='{}'
    mkdir -p "$SS/ctx/legs/$1"
    jq -nc --arg r "$1" --arg t "$2" --argjson x "$x" \
        '{request: $r, leg: "work-on", topic: $t, state: "taken", templates: ["work-on.md"], inputs: {}} + $x' >"$SS/ctx/legs/$1/work-on"
}
STAMP='{"child":"issue_1","rebriefed":"2026-09-26T10:00:00Z","opened":"2026-09-26T08:00:00Z"}'
# legs_of <count>: that many legs of other workers, then worker w's stamped one.
legs_of() {
    local i=0
    rm -rf "$SS/ctx" "$SS/dash.jq" "$SS/dash-fail" "$SS/get-fail" "$SS/list-fail"
    while [ "$i" -lt "$1" ]; do i=$((i + 1)); leg_key "req-a$i" "other-$i" "$STAMP"; done
    leg_key req-w w "$STAMP"
}
# scan: worker w's answer, as its exit status, the request of the key printed
# and the last line on stderr.
scan() {
    local out rc
    : >"$SS/koto.calls"
    out=$(kdc dc_rebriefed_leg coord w '{"dispatched":"2026-09-26"}' 2>"$SS/scan.err")
    rc=$?
    echo "$rc $(jq -r '.request' <<<"$out") $(tail -n 1 "$SS/scan.err")"
}
calls_made() { wc -l <"$SS/koto.calls" | tr -d ' '; }
legs_of 2
eq  "rebriefed leg: the topic's stamped key is found" "0 req-w " "$(scan)"
eq  "rebriefed leg: and printed as it is stored" "$(cat "$SS/ctx/legs/req-w/work-on")" "$(kdc dc_rebriefed_leg coord w '{"dispatched":"2026-09-26"}')"
FEW=$(scan >/dev/null; calls_made)
legs_of 15
eq  "rebriefed leg: the same with fifteen old legs" "0 req-w " "$(scan)"
eq  "rebriefed leg: ... with no koto call for each old leg" "$FEW" "$(calls_made)"
rm -r "$SS/ctx/legs/req-w"
eq  "rebriefed leg: no key of the topic among fifteen returns 1" "1  " "$(scan)"
MANY=$(calls_made)
legs_of 2; rm -r "$SS/ctx/legs/req-w"
eq  "rebriefed leg: ... with no koto call for each old leg either" "$(scan >/dev/null; calls_made)" "$MANY"
if [ "$FEW" -le 4 ] && [ "$MANY" -le 4 ]; then ok "rebriefed leg: a handful of calls either way"; else bad "rebriefed leg: a handful of calls either way" "$FEW $MANY"; fi
rm -rf "$SS/ctx/legs"
eq  "rebriefed leg: a run with no leg returns 1" "1  " "$(scan)"
# A key an older version wrote: no opened, no ids.
legs_of 2; leg_key req-w w '{"child":"issue_1","rebriefed":"2026-09-26T10:00:00Z"}'
eq  "rebriefed leg: a key without the later fields is found" "0 req-w " "$(scan)"
legs_of 2; leg_key req-z w '{"opened":"2026-09-26T11:00:00Z"}'
eq  "rebriefed leg: a later leg of the topic supersedes the stamp" "1  " "$(scan)"
# Only a local, not stale, whole value that is one JSON object is taken from the
# view; every other key is read by itself. The view here holds another worker's
# value, and the answer is the stored one.
legs_of 2
OTHER='.content.excerpt = "{\"topic\":\"someone-else\"}"'
for how in "stale|$OTHER | .stale = true" "not local|$OTHER | .locality = \"remote-only\"" \
    "not whole|$OTHER | .content.truncated = true" "without a value|del(.content) | .contentOmitted = \"key-limit\"" \
    "not text|.content = {type: \"binary\"}" 'escaped|.content.excerpt = "{\"topic\":\"\\\\u{5C}\"}"'; do
    printf '.keys |= map(if .key == "legs/req-w/work-on" then %s else . end)' "${how#*|}" >"$SS/dash.jq"
    eq  "rebriefed leg: a key whose value in the view is ${how%%|*} is read by itself" "0 req-w " "$(scan)"
done
printf '.keys |= map(.stale = true)' >"$SS/dash.jq"
eq  "rebriefed leg: ... and so is every one" "0 req-w " "$(scan)"
: >"$SS/get-fail"
eq  "rebriefed leg: ... a failed read of one returns 2, never no leg" "2  dispatch-common: the leg key legs/req-a1/work-on couldn't be read" "$(scan)"
# The view is only a first look; the answer is checked with one read of the key.
rm "$SS/dash.jq"
eq  "rebriefed leg: the key's own read fails: returns 2" \
    "2  dispatch-common: the leg key legs/req-w/work-on couldn't be read" "$(scan)"
rm -r "$SS/ctx/legs/req-w"
eq  "rebriefed leg: ... and so does the first key's with none of the topic" "2  dispatch-common: the leg key legs/req-a1/work-on couldn't be read" "$(scan)"
legs_of 2
printf '.keys |= map(if .key == "legs/req-w/work-on" then .content.excerpt |= sub("issue_1"; "issue_9") else . end)' >"$SS/dash.jq"
eq  "rebriefed leg: the key's own read gives another value: returns 2" "2  dispatch-common: the leg key legs/req-w/work-on changed while it was read" "$(scan)"
# The names come from the listing alone: a key the view leaves out is read by
# itself, and a listing that fails returns 2 whatever the view holds.
for how in fails "migrated|{name, migrated: {to: \"elsewhere\"}}" "empty|empty" "no keys|.keys = []" \
    "one key short|.keys |= map(select(.key != \"legs/req-w/work-on\"))"; do
    legs_of 2
    if [ "$how" = fails ]; then : >"$SS/dash-fail"; else printf '%s' "${how#*|}" >"$SS/dash.jq"; fi
    eq  "rebriefed leg: with a view that is ${how%%|*} the answer is the same" "0 req-w " "$(scan)"
    : >"$SS/list-fail"
    eq  "rebriefed leg: ... and a listing that fails returns 2" "2  dispatch-common: coord's leg keys couldn't be listed" "$(scan)"
done
legs_of 2; : >"$SS/list-fail"
eq  "rebriefed leg: a listing that fails returns 2 with every key in the view" "2  dispatch-common: coord's leg keys couldn't be listed" "$(scan)"
# A key that isn't one JSON object fails whoever it belongs to; a field of the
# wrong type fails on the topic's own keys alone.
for v in '{"topic":"other-1"}{}' '' '[]' '{"topic":'; do
    legs_of 2; printf '%s' "$v" >"$SS/ctx/legs/req-a1/work-on"
    eq  "rebriefed leg: another worker's key [$v] returns 2" "2  dispatch-common: the leg key legs/req-a1/work-on couldn't be read" "$(scan)"
done
legs_of 2; leg_key req-a1 other-1 '{"child":5}'
eq  "rebriefed leg: a malformed field of another worker's key is not read" "0 req-w " "$(scan)"
legs_of 2; leg_key req-w w '{"child":5}'
eq  "rebriefed leg: ... of the topic's own returns 2" "2  dispatch-common: the leg key legs/req-w/work-on is malformed" "$(scan)"
rm -rf "$SS/ctx"
# A successor that is late but not known to be gone.
rm -rf "$SS/ctx"; mkdir -p "$SS/ctx/coord"; printf 'the-id' >"$SS/ctx/coord/successor_id"; printf 'succ-one' >"$SS/ctx/coord/successor"; printf '9' >"$SS/ctx/coord/handover_by"
kdc dc_successor_late coord; eq "late: exits 0" 0 $?
eq  "late: the id moves to coord/successor_late, the deadline left to its caller" "handover_by successor_late the-id" "$(kept)$(cat "$SS/ctx/coord/successor_late")"
kdc dc_successor_late coord; eq "late: ... and again changes nothing" "0 handover_by successor_late the-id" "$? $(kept)$(cat "$SS/ctx/coord/successor_late")"
printf 'new-id' >"$SS/ctx/coord/successor_id"; : >"$SS/ctx-fail"
eq  "late: a context koto can't read returns 2" 2 "$(kdc dc_successor_late coord; echo $?)"
rm -f "$SS/ctx-fail"
eq  "late: ... the id where it was" new-id "$(cat "$SS/ctx/coord/successor_id")"
eq  "settle: a row that can't be read returns 2" "2" "$(DC_RECORD_STATE=/bin/false dc_successor_settle coord "$SS/root" >/dev/null 2>&1; echo $?)"

# --- an unreadable listing is a failed read, not an empty row (shirabe#2134) ----
# A listing call that exits non-zero, runs past its 10-second deadline or
# prints something other than a JSON array can't show the job's pid, so a job
# whose state file reads done can't be called finished: dc_session_live can't
# tell (2).
UCLI="$T/claude-stub-unreadable"
UMODE="$T/claude-stub-mode"
printf '#!/usr/bin/env bash\ncase "$(cat "%s")" in\n  fail) exit 1 ;;\n  slow) exec sleep 30 ;;\n  object) printf "{\\"id\\": \\"x\\"}\\n" ;;\n  *) cat "%s" ;;\nesac\n' \
    "$UMODE" "$LROWS" >"$UCLI"
chmod +x "$UCLI"
jq -n --arg n "$LN" '{name: $n, state: "done", pid: null}' >"$LH/jobs/$LJ/state.json"
ulive() { DC_CLAUDE_HOME="$LH" DC_CLAUDE_CLI="$UCLI" dc_session_live "" "" "$LN"; }
for mode in fail slow object; do
    case "$mode" in
        fail) what="exits non-zero" ;;
        slow) what="runs past its deadline" ;;
        *) what="prints a JSON value that isn't an array" ;;
    esac
    printf '%s\n' "$mode" >"$UMODE"
    eq  "unreadable: a done job whose listing $what can't be told live or finished" \
        "2 $LN's Claude job $LJ reads finished by its state file, but the claude agents listing can't be read to check its pid" \
        "$(out=$(ulive); echo "$? $out")"
done
printf 'rows\n' >"$UMODE"
jq -n --arg j "$LJ" --argjson p "$LIVE" '[{id: $j, status: "idle", pid: $p}]' >"$LROWS"
eq  "unreadable: the same job listed with a live pid is live" \
    "0 $LN is a running Claude job: job $LJ is still running (pid $LIVE)" "$(out=$(ulive); echo "$? $out")"
jq -n --arg n "$LN" '{name: $n, state: "working"}' >"$LH/jobs/$LJ/state.json"
printf 'fail\n' >"$UMODE"
eq  "unreadable: a working job is live with the listing unreadable" \
    "0 $LN is a running Claude job: the state file of job $LJ reads working" "$(out=$(ulive); echo "$? $out")"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
