#!/usr/bin/env bash
# board-lib_test.sh -- bl_gh's deadline: a quick read leaves nothing of its
# deadline running, a TERM dropped as the deadline's watcher installs its
# trap doesn't hold the read until the deadline, and a read past the deadline
# fails as `deadline`. bl_posture_merge reads the merge step of a token that
# ends with a release step.
#
# gh is a shell function here, so nothing leaves the host.
#
# Each of these checks waits for something to happen (a sleep to start, a
# watcher to reach its trap), and each has a control beside it that plants the
# fault: the thing never happens, and the check has to notice.
#
# Usage: bash skills/coordinate/scripts/board-lib_test.sh
# Exit codes: 0 all pass; 1 a failure. bash 3.2.
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PROG=board-lib-test
# shellcheck source=board-lib.sh
. "$HERE/board-lib.sh"

T=$(mktemp -d "${TMPDIR:-/tmp}/board-lib-test.XXXXXX") || exit 1
trap 'case "$T" in */board-lib-test.*) rm -rf "$T" ;; esac' EXIT

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

# The stand-ins below run in the background, where bash 3.2 ends a function at
# `command <program>` with that program's status: nothing after the call runs,
# and a wait loop reads as a success at its first turn. So they call sleep by
# its path.
SLEEP=$(type -P sleep) || { echo "board-lib_test: no sleep on PATH" >&2; exit 1; }
# gh_until <test> <file>: gh's stand-in body. It ends 0 once `[ <test> <file> ]`
# holds, and 1, noting it in $T/gave_up, after GH_TURNS turns 0.1 s apart.
GH_TURNS=50
gh_until() {
    local i=0
    until [ "$1" "$2" ]; do
        if [ "$i" -ge "$GH_TURNS" ]; then echo "$2" >>"$T/gave_up"; return 1; fi
        "$SLEEP" 0.1
        i=$((i + 1))
    done
}
# no_pause <seconds>: the pauses a control skips, since nothing in it happens
# while they last: bl_gh's second before its retry, and the 0.05 s between
# the TERMs of dc_with_deadline.
no_pause() { case "$1" in 1 | 0.05) return 0 ;; esac; return 1; }
# gave_up <case> <file>: the read before it failed, and because gh waited for
# <file> in vain, on both of bl_gh's attempts.
gave_up() {
    eq "$1" "1 read $2 $2" "$RC $(cat "$T/out.fail" 2>/dev/null) $(tr '\n' ' ' <"$T/gave_up" | sed 's/ $//')"
}

# --- a quick read leaves no sleep behind ----------------------------------------------

# Every sleep the deadline starts for a read runs for the seconds left of 23
# here: 23, or less when SECONDS ticks over between BL_START and the read, or
# the host is slow. This stand-in records that sleep's pid before it execs
# sleep (keeping that pid), so the check needs no ps: each recorded pid must
# be gone the moment bl_gh returns. The deadline runs the sleep in the
# background, where the exec replaces only that background process. A sleep
# stopped before it records anything is gone too, so a read may record none.
export BOARD_DEADLINE_SECS=23
BL_DEADLINE=23
# is_deadline_sleep <arg>: a whole number of seconds from 10 to 23, which no
# other sleep here uses (the deadline's own checks sleep 0.05, a retry 1).
is_deadline_sleep() { case "$1" in 1[0-9] | 2[0-3]) return 0 ;; esac; return 1; }
# sleeps_left <case>: fails the case for each recorded sleep still running,
# and kills it, since one that ignores TERM would outlive the suite.
sleeps_left() {
    local p left=""
    while read -r p; do
        kill -0 "$p" 2>/dev/null && left="$left $p"
    done <"$T/sleeps"
    if [ -n "$left" ]; then
        bad "$1" "still running:$left"
        for p in $left; do kill -KILL "$p" 2>/dev/null; done
    else
        ok "$1"
    fi
}
# bash drops a TERM that reaches the sleep before it execs (the forked child
# still runs its parent's trap). A sleep that ignores TERM stands in for that
# one, and gh ends only once the sleep is running, so the deadline has to stop
# it after the read; gh fails the case if the sleep never starts.
sleep() {
    if is_deadline_sleep "$1"; then exec sh -c 'trap "" TERM; echo $$ >>"$0"; exec sleep "$1"' "$T/sleeps" "$1"; fi
    "$SLEEP" "$@"
}
gh() { gh_until -s "$T/sleeps"; }
: >"$T/sleeps"
BL_START=$SECONDS
bl_gh "$T/out" api x
eq "a read whose deadline sleep ignores TERM returns 0" 0 "$?"
sleeps_left "no deadline sleep left running when it ignores TERM"
# The control: the recording sleep never starts (a plain one runs in its
# place, for longer than gh waits), so gh waits in vain and gives up.
sleep() {
    if is_deadline_sleep "$1"; then exec "$SLEEP" 5; fi
    no_pause "$1" || "$SLEEP" "$@"
}
: >"$T/sleeps"
: >"$T/gave_up"
GH_TURNS=3
BL_START=$SECONDS
bl_gh "$T/out" api x 2>/dev/null
RC=$?
GH_TURNS=50
gave_up "control: the read fails when its deadline sleep never starts" "$T/sleeps"
# A gh that returns at once is the case that left the old watchdog's sleep
# running most often: its TERM landed before the watchdog had the sleep's pid.
sleep() {
    if is_deadline_sleep "$1"; then exec sh -c 'echo $$ >>"$0"; exec sleep "$1"' "$T/sleeps" "$1"; fi
    "$SLEEP" "$@"
}
gh() { :; }
: >"$T/sleeps"
RCS=""
i=0
while [ "$i" -lt 30 ]; do
    BL_START=$SECONDS
    bl_gh "$T/out" api x || RCS="$RCS $i"
    i=$((i + 1))
done
unset -f sleep gh
eq "30 quick reads return 0" "" "$RCS"
sleeps_left "30 quick reads leave no deadline sleep running"

# --- a TERM dropped as the watcher's trap goes in -------------------------------------

# bash ignores a TERM that reaches a shell while `trap` installs its handler.
# A watcher that ignores TERM until the caller has sent one stands in for that,
# and the read ends once the watcher ignores it, so the first TERM to the
# watcher is always the one dropped. The caller has to send another: the
# handler notes in $T/termed that one arrived. A caller that sends no second
# one still returns, once it kills the watcher some five seconds later, so the
# time the read took wouldn't tell the two apart.
export BOARD_DEADLINE_SECS=20
BL_DEADLINE=20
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
gh() { gh_until -e "$T/ignoring"; }
# dropped_term <TERMS>: one read whose watcher drops the first TERM. Sets RC
# and TOOK, in whole seconds.
dropped_term() {
    local start=$SECONDS
    TERMS=$1
    rm -f "$T/ignoring" "$T/termed"
    : >"$T/terms"
    BL_START=$SECONDS
    bl_gh "$T/out" api x
    RC=$?
    TOOK=$((SECONDS - start))
}
dropped_term all
eq "a TERM the watcher drops as its trap goes in is sent again" "0 arrived" \
    "$RC $([ -e "$T/termed" ] && echo arrived || echo "no TERM arrived")"
# The read's deadline is 20 s off, so one the watcher held to the end is late.
[ "$TOOK" -lt 10 ] && ok "a TERM the watcher drops as its trap goes in doesn't hold the read" \
    || bad "a TERM the watcher drops as its trap goes in doesn't hold the read" "took ${TOOK}s"
# The control: a caller that sends TERM once. The read returns all the same.
# The TERMs held back reach no one, so nothing is lost by not pausing.
sleep() { no_pause "$1" || "$SLEEP" "$@"; }
dropped_term once
eq "control: no TERM arrives when the caller sends only one" "0 no TERM arrived, 1 sent, some held" \
    "$RC $([ -e "$T/termed" ] && echo arrived || echo "no TERM arrived"), $(grep -c sent "$T/terms") sent, $(grep -q held "$T/terms" && echo some || echo none) held"
unset -f trap
# The control: a watcher that never gets to its trap's stand-in.
rm -f "$T/ignoring"
: >"$T/gave_up"
TERMS=all
GH_TURNS=3
BL_START=$SECONDS
bl_gh "$T/out" api x 2>/dev/null
RC=$?
GH_TURNS=50
unset -f gh kill sleep
gave_up "control: the read fails when its watcher never gets there" "$T/ignoring"

# --- a read past the deadline ---------------------------------------------------------

export BOARD_DEADLINE_SECS=2
BL_DEADLINE=2
# The read runs in the background, so exec leaves nothing behind it.
gh() { exec sleep 30; }
BL_START=$SECONDS
START=$(date +%s)
bl_gh "$T/out" api x
RC=$?
unset -f gh
eq "a read past the deadline fails" 1 "$RC"
eq "a read past the deadline is named deadline" deadline "$(cat "$T/out.fail" 2>/dev/null)"
if [ $(( $(date +%s) - START )) -lt 10 ]; then ok "a read past the deadline stops at the deadline"; else bad "a read past the deadline stops at the deadline" ""; fi

# --- the posture token's merge step ---------------------------------------------------

# posture-read.sh's token ends with a release step; the merge step reads the same.
eq "the merge step of a four-step token" deny "$(bl_posture_merge 'readable merge:deny close:permit teardown:permit release:permit')"
eq "the merge step beside an unread release" permit "$(bl_posture_merge 'unread merge:permit close:unread teardown:unread release:unread')"
eq "the merge step with = as the separator" confirm "$(bl_posture_merge 'readable merge=confirm close=permit teardown=permit release=confirm')"

# --- the merge posture at land ----------------------------------------------------------

# bl_merge_posture over a stand-in posture-read.sh and a stand-in start
# capture. The stand-in prints $T/now and, given --detail FILE, writes
# $T/now.json there, as posture-read.sh writes its detail.
mkdir -p "$T/pr"
cat > "$T/pr/posture-read.sh" <<EOF
#!/usr/bin/env bash
while [ \$# -gt 0 ]; do
    case "\$1" in --detail) cp "$T/now.json" "\$2"; shift 2 ;; *) shift ;; esac
done
cat "$T/now"
EOF
# merge_posture <start token> <fresh token> <fresh merge source> [holds]:
# holds 1 makes bl_human_holds_merge pass (the human permitted the merge at
# posture_ask, on GitHub now).
merge_posture() {
    printf '%s\n' "$2" > "$T/now"
    jq -nc --arg s "$3" '{steps: {merge: {source: $s}}}' > "$T/now.json"
    (
        HERE="$T/pr"
        bl_capture() { printf '%s\n' "$START_TOKEN"; }
        bl_human_holds_merge() { [ "${HOLDS:-0}" = 1 ]; }
        START_TOKEN=$1 HOLDS=${4:-0} bl_merge_posture s
    )
}
eq "a confirm sealed at start doesn't pin a merge the grant now permits" permit \
    "$(merge_posture 'readable merge:confirm close:confirm teardown:confirm release:confirm sealed:1:x' \
        'readable merge:permit close:permit teardown:confirm release:permit' grant)"
eq "a merge the grant denies now is denied" deny \
    "$(merge_posture 'readable merge:permit close:permit teardown:permit release:permit sealed:1:x' \
        'readable merge:deny close:permit teardown:permit release:permit' grant)"
# The fresh read decides in both directions, whatever decided it.
eq "lifted: a confirm sealed at start is lifted by a fresh workspace permit" permit \
    "$(merge_posture 'readable merge:confirm close:confirm teardown:confirm release:confirm sealed:1:x' \
        'readable merge:permit close:permit teardown:permit release:permit' workspace)"
eq "lifted: a deny sealed at start is lifted by a fresh grant permit (a grant added since)" permit \
    "$(merge_posture 'readable merge:deny close:confirm teardown:confirm release:confirm sealed:1:x' \
        'readable merge:permit close:permit teardown:confirm release:permit' grant)"
eq "narrowed: a permit sealed at start is narrowed by a fresh deny (a grant withdrawn since)" deny \
    "$(merge_posture 'readable merge:permit close:permit teardown:permit release:permit sealed:1:x' \
        'readable merge:deny close:permit teardown:permit release:permit' grant)"
eq "narrowed: a permit sealed at start is narrowed by a fresh confirm (an ask rule added since)" confirm \
    "$(merge_posture 'readable merge:permit close:permit teardown:permit release:permit sealed:1:x' \
        'readable merge:confirm close:permit teardown:permit release:permit' workspace)"
eq "narrowed: a permit sealed at start is narrowed by a narrowing row now" deny \
    "$(merge_posture 'readable merge:permit close:permit teardown:permit release:permit sealed:1:x' \
        'readable merge:deny close:permit teardown:permit release:permit' record)"
# A fresh unread is the posture_ask path: permit only on the start's unread
# and the human's recorded answer, else confirm.
eq "unread now, unread at start and the human's answer holds: permit" permit \
    "$(merge_posture 'unread merge:unread close:unread teardown:unread release:unread sealed:1:x' \
        'unread merge:unread close:unread teardown:unread release:unread' workspace 1)"
eq "unread now, unread at start, no answer: confirm" confirm \
    "$(merge_posture 'unread merge:unread close:unread teardown:unread release:unread sealed:1:x' \
        'unread merge:unread close:unread teardown:unread release:unread' workspace)"
eq "unread now, permit at start: confirm, the start's permit lifting nothing" confirm \
    "$(merge_posture 'readable merge:permit close:permit teardown:permit release:permit sealed:1:x' \
        'unread merge:unread close:unread teardown:unread release:unread' workspace 1)"
eq "unread now, no start capture: confirm" confirm \
    "$(merge_posture '' 'unread merge:unread close:unread teardown:unread release:unread' workspace 1)"
# With a second argument the fresh read's detail is handed back.
eq "the fresh detail is copied to the file given" grant \
    "$( (HERE="$T/pr"; bl_capture() { printf 'readable merge:confirm close:confirm teardown:confirm release:confirm sealed:1:x\n'; }
        bl_human_holds_merge() { return 1; }
        printf 'readable merge:permit close:permit teardown:confirm release:permit\n' > "$T/now"
        jq -nc '{steps: {merge: {source: "grant"}}}' > "$T/now.json"
        bl_merge_posture s "$T/out.json" >/dev/null; jq -r .steps.merge.source "$T/out.json") )"

printf '\nboard-lib: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
