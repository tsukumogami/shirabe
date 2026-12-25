#!/usr/bin/env bash
# emit-event_test.sh -- scripts/emit-event.sh sends nothing before the cutoff,
# with the off switch set, or to a sender that fails a discovery check; sends
# only the allowed fields, mapped and shape-checked, under a scrubbed
# environment; and never holds its caller past its deadline or leaves anything
# running.
#
# The cases source the helper and call ee_run with chosen times, against a
# scratch HOME holding a fake sender that records its arguments and its
# environment. The scratch HOME has to pass the same discovery checks a real
# one does, so it is made under the first of $TMPDIR and this checkout's git
# directory whose every directory up to / passes the helper's own check: owned
# by this user or root, not writable by others (which rules out a shared /tmp,
# sticky or not), and writable by its group only when that is the user's
# private group, as every directory is on a host whose default umask is 0002.
# The choice uses the host's real id and getent; every case after it uses
# stand-ins for the two, so the cases read the same on any host.
#
# Usage: bash scripts/emit-event_test.sh
#        /bin/bash scripts/emit-event_test.sh     # the bash 3.2 floor
set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd -P)
HELPER="$HERE/emit-event.sh"
BASH_BIN=$(command -v "${BASH:-bash}")
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
umask 022

PASS=0
FAIL=0
ok() { echo "ok   $1"; PASS=$((PASS + 1)); }
bad() { echo "FAIL $1${2:+: $2}"; FAIL=$((FAIL + 1)); }

# shellcheck source=emit-event.sh
. "$HELPER"

# The deadline cases run with the shipped bound. Every other case is about
# what is sent, not when, so it gets room to spare: on a loaded host the
# stand-in sender can take longer than the bound to start, and a case whose
# sender the bound killed would read as "not sent".
SHIPPED_BOUND=$EE_BOUND
EE_BOUND=10

CUT=1794189600
AFTER=$((CUT + 60))

# chain_ok <dir>: every directory from <dir> up to / passes the helper's check.
chain_ok() {
    local d
    d=$(cd -P -- "$1" && pwd -P) || return 1
    while :; do
        ee_mode_ok "$d" dir || return 1
        [ "$d" = / ] && return 0
        d=${d%/*}
        [ -n "$d" ] || d=/
    done
}

T=""
for base in "${TMPDIR:-/tmp}" "$(git -C "$HERE" rev-parse --absolute-git-dir 2>/dev/null)"; do
    [ -n "$base" ] && [ -d "$base" ] || continue
    cand=$(mktemp -d "$base/emit-event-test.XXXXXX") || continue
    cand=$(cd -P -- "$cand" && pwd -P)
    chmod 0755 "$cand"
    if chain_ok "$cand"; then T="$cand"; break; fi
    rm -rf "$cand"
done
if [ -z "$T" ]; then
    echo "FAIL no scratch directory whose path passes the discovery checks"
    exit 1
fi

# The stand-ins below sleep through this link, in this run's own directory, so
# their whole command line is one no other process on the machine has. The link
# is named `sleep`, because a system whose basic tools are one program picks
# the tool by that name.
mkdir -p "$T/own"
OWN_SLEEP="$T/own/sleep"
ln -s "$(command -v sleep)" "$OWN_SLEEP" || exit 1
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
cleanup() { stop_own_sleeps 47; rm -rf "$T"; }
ktg_on_exit cleanup

# Stand-ins for the helper's id and getent. FG is the scratch's group, which
# every file and directory the cases make shares. By default it is the user's
# private group: their primary gid, with no other member and no other account
# using it as primary. A case changes one of the PG_ variables, in a subshell,
# to make it something else.
FG=$(/bin/ls -ldn -- "$T") && read -r _ _ _ FG _ <<EOF
$FG
EOF
ME=$(id -un)
PG_PRIMARY=$FG
PG_MEMBERS=""
PG_OTHER_PRIMARY=0
PG_NO_GETENT=0
ee_id() {
    case "$*" in
        -g) echo "$PG_PRIMARY" ;;
        -un) echo "$ME" ;;
        *) return 1 ;;
    esac
}
ee_getent() {
    [ "$PG_NO_GETENT" = 0 ] || return 127
    case "$1" in
        group) [ "$2" = "$FG" ] && echo "scratch:x:$FG:$PG_MEMBERS" ;;
        passwd)
            echo "$ME:x:$EUID:$PG_PRIMARY::/:/bin/sh"
            [ "$PG_OTHER_PRIMARY" = 0 ] || echo "other:x:4242:$FG::/:/bin/sh"
            ;;
        *) return 2 ;;
    esac
}
# pg_ok <path> <file|dir>: ee_mode_ok under the current stand-ins, with no
# verdict kept from an earlier scenario.
pg_ok() { EE_PG_GID=''; EE_PG_OK=''; ee_mode_ok "$@"; }

# Tools for the cases: jq and the helpers' needs, plus a koto stub. A run with
# NOTIMEOUT=1 gets a PATH without `timeout`. The helper never uses timeout(1):
# its own deadline runs either way, and the deadline cases check that a
# `timeout` on PATH changes nothing.
BIN="$T/bin"
mkdir -p "$BIN"
for tool in jq sleep cat printf env kill timeout; do
    p=$(command -v "$tool" 2>/dev/null) || continue
    case "$p" in /*) ln -s "$p" "$BIN/$tool" ;; esac
done
# KOTO_CALLED exists once the stub has been called.
KOTO_CALLED="$T/koto-called"
printf '#!/bin/sh\nown_sleep=%q\ncalled=%q\n' "$OWN_SLEEP" "$KOTO_CALLED" >"$BIN/koto"
cat >>"$BIN/koto" <<'EOF'
# koto stub: answers `session list --execution-dir <dir>` from $KOTO_STUB_MODE.
: >"$called"
case "${KOTO_STUB_MODE:-ok}" in
    hang) "$own_sleep" 47; exit 0 ;;
    fail) exit 1 ;;
esac
cat <<JSON
{"excluded_remote_only":0,"sessions":[
 {"id":"other","session_id":"0000-other","parent_workflow":null},
 {"id":"issue_7","session_id":"sess.issue7.0001","parent_workflow":"coordinate-x"}]}
JSON
EOF
chmod 0755 "$BIN/koto"
NOTO="$T/bin-notimeout"
mkdir -p "$NOTO"
for f in "$BIN"/*; do
    [ "$(basename "$f")" = timeout ] || ln -s "$f" "$NOTO/$(basename "$f")"
done

# new_home: a fresh scratch HOME with a fake sender that records its argv, one
# argument per line, and its environment's names and values.
new_home() {
    H="$T/home.$RANDOM$RANDOM"
    mkdir -p "$H/.local/libexec/fleet"
    SINK="$H/.local/libexec/fleet/event-sink"
    printf '#!/bin/sh\nown_sleep=%q\n' "$OWN_SLEEP" >"$SINK"
    cat >>"$SINK" <<'EOF'
for a in "$@"; do printf '%s\n' "$a"; done >"$HOME/sent.args"
/usr/bin/env >"$HOME/sent.env"
case "$(cat "$HOME/mode" 2>/dev/null)" in
    slow) "$own_sleep" 47 & "$own_sleep" 47 ;;
    fail) exit 3 ;;
esac
exit 0
EOF
    chmod 0755 "$SINK"
}

# run <now> [args...]: ee_run in a subshell with HOME=$H and the stub PATH.
run() {
    local now="$1"
    shift
    (
        export HOME="$H"
        if [ "${NOTIMEOUT:-0}" = 1 ]; then PATH="$NOTO"; else PATH="$BIN"; fi
        export PATH
        EE_PG_GID=''
        EE_PG_OK=''
        ee_run "$now" "$@"
    )
}
sent() { [ -f "$H/sent.args" ]; }
has_arg() { grep -qxF -- "$1" "$H/sent.args"; }

EV=(event --scope unit-cost --kind landed unit.request=req-1 unit.pr=github.com/acme/widgets#12)

echo "== the date gate =="
new_home
run $((CUT - 1)) "${EV[@]}"
sent && bad "one second before the cutoff sends nothing" || ok "one second before the cutoff sends nothing"
new_home
run "$CUT" "${EV[@]}"
sent && ok "at the cutoff it sends" || bad "at the cutoff it sends"
for clock in "" "abc" "-5" "1794189600.5" "$(printf '1794189700\n1')"; do
    new_home
    run "$clock" "${EV[@]}"
    sent && bad "an unreadable clock [$clock] counts as before" || ok "an unreadable clock [$clock] counts as before"
done

echo "== the command line takes /bin/date's reading =="
new_home
NOW=$(/bin/date -u +%s)
( export HOME="$H" PATH="$BIN"; "$BASH_BIN" "$HELPER" "${EV[@]}" ); rc=$?
[ "$rc" = 0 ] && ok "the command line exits 0" || bad "the command line exits 0" "rc=$rc"
if [ "$NOW" -lt "$CUT" ]; then
    sent && bad "before 2026-11-09T02:00Z the command line sends nothing" || ok "before 2026-11-09T02:00Z the command line sends nothing"
else
    sent && ok "after the cutoff the command line sends" || bad "after the cutoff the command line sends"
fi
new_home
( export HOME="$H" PATH="$BIN" EE_NOT_BEFORE=0; "$BASH_BIN" "$HELPER" "${EV[@]}" )
if [ "$NOW" -lt "$CUT" ]; then
    sent && bad "no variable moves the cutoff" || ok "no variable moves the cutoff"
fi
( export HOME="$H" PATH="$BIN"; "$BASH_BIN" "$HELPER" --now "$AFTER" "${EV[@]}"; "$BASH_BIN" "$HELPER" "$AFTER" "${EV[@]}" )
if [ "$NOW" -lt "$CUT" ]; then
    sent && bad "no argument moves the cutoff" || ok "no argument moves the cutoff"
fi
STUBDATE="$T/datebin"
mkdir -p "$STUBDATE"
printf '#!/bin/sh\necho %s\n' "$AFTER" >"$STUBDATE/date"
chmod 0755 "$STUBDATE/date"
new_home
( export HOME="$H" PATH="$STUBDATE:$BIN"; "$BASH_BIN" "$HELPER" "${EV[@]}" )
if [ "$NOW" -lt "$CUT" ]; then
    sent && bad "a date earlier on PATH does not lift the gate" || ok "a date earlier on PATH does not lift the gate"
fi
( export HOME="$H" PATH="$BIN"; "$BASH_BIN" "$HELPER" ); rc=$?
[ "$rc" = 0 ] && ok "a usage error exits 0" || bad "a usage error exits 0" "rc=$rc"

echo "== the off switch =="
new_home
( export FLEET_EVENT_SINK=off; run "$AFTER" "${EV[@]}" )
sent && bad "FLEET_EVENT_SINK=off sends nothing" || ok "FLEET_EVENT_SINK=off sends nothing"
for v in on OFF 0 "$T/elsewhere" ""; do
    new_home
    ( export FLEET_EVENT_SINK="$v"; run "$AFTER" "${EV[@]}" )
    sent && ok "FLEET_EVENT_SINK=[$v] is not the off switch and points nowhere" || bad "FLEET_EVENT_SINK=[$v] is not the off switch"
done

echo "== discovery =="
new_home
rm -f "$SINK"
run "$AFTER" "${EV[@]}"; rc=$?
[ "$rc" = 0 ] && ok "no sender: nothing runs, exit 0" || bad "no sender: exit 0" "rc=$rc"
new_home
mv "$SINK" "$H/real-sink"
ln -s "$H/real-sink" "$SINK"
run "$AFTER" "${EV[@]}"
sent && bad "a symlinked sender is refused" || ok "a symlinked sender is refused"
new_home
chmod 0644 "$SINK"
run "$AFTER" "${EV[@]}"
sent && bad "a sender that isn't executable is refused" || ok "a sender that isn't executable is refused"
new_home
chmod 0775 "$SINK"
run "$AFTER" "${EV[@]}"
sent && ok "a sender writable by the user's private group is sent" || bad "a sender writable by the user's private group is sent"
new_home
chmod 0757 "$SINK"
run "$AFTER" "${EV[@]}"
sent && bad "an other-writable sender is refused" || ok "an other-writable sender is refused"
# Under a shared group every group-writable directory above the sender
# refuses too, so a run can't tell the sender's own refusal from theirs. These
# ask ee_mode_ok about the one entry.
new_home
chmod 0775 "$SINK"
( PG_MEMBERS="other"; pg_ok "$SINK" file ) && bad "a group-writable sender is refused when the group has another member" || ok "a group-writable sender is refused when the group has another member"
( PG_MEMBERS="$ME,other"; pg_ok "$SINK" file ) && bad "a group-writable sender is refused when the group has the user and another member" || ok "a group-writable sender is refused when the group has the user and another member"
( PG_OTHER_PRIMARY=1; pg_ok "$SINK" file ) && bad "a group-writable sender is refused when another account has the group as primary" || ok "a group-writable sender is refused when another account has the group as primary"
( PG_PRIMARY=4242; pg_ok "$SINK" file ) && bad "a group-writable sender is refused when the group isn't the user's primary" || ok "a group-writable sender is refused when the group isn't the user's primary"
( PG_NO_GETENT=1; pg_ok "$SINK" file ) && bad "a group-writable sender is refused when getent can't answer" || ok "a group-writable sender is refused when getent can't answer"
( PG_MEMBERS="$ME"; pg_ok "$SINK" file ) && ok "a group listing only the user is still private" || bad "a group listing only the user is still private"
pg_ok "$SINK" file && ok "a group-writable sender passes under the user's private group" || bad "a group-writable sender passes under the user's private group"
chmod 0775 "$H/.local/libexec/fleet"
( PG_MEMBERS="other"; pg_ok "$H/.local/libexec/fleet" dir ) && bad "a group-writable directory is refused under a shared group" || ok "a group-writable directory is refused under a shared group"
new_home
chmod 0775 "$SINK"
if command -v setfacl >/dev/null 2>&1 && setfacl -m u:4242:rwx "$SINK" 2>/dev/null \
    && /bin/ls -ldn -- "$SINK" | grep -q '^-.........+'; then
    pg_ok "$SINK" file && bad "a group-writable sender with an ACL is refused" || ok "a group-writable sender with an ACL is refused"
    run "$AFTER" "${EV[@]}"
    sent && bad "a sender with an ACL is not sent" || ok "a sender with an ACL is not sent"
else
    # macOS has no setfacl. Each case left out is named, so a count lower than
    # another host's says what it is missing.
    echo "SKIP: a group-writable sender with an ACL is refused (setfacl can't set one here)"
    echo "SKIP: a sender with an ACL is not sent (setfacl can't set one here)"
fi
for d in .local/libexec/fleet .local/libexec .local ""; do
    new_home
    chmod 0775 "$H/$d"
    run "$AFTER" "${EV[@]}"
    sent && ok "a directory [~/$d] above it writable by the user's private group is sent" || bad "a directory [~/$d] above it writable by the user's private group is sent"
    chmod 0755 "$H/$d"
    new_home
    chmod 0757 "$H/$d"
    run "$AFTER" "${EV[@]}"
    sent && bad "an other-writable directory [~/$d] above it is refused" || ok "an other-writable directory [~/$d] above it is refused"
    chmod 0755 "$H/$d"
done
new_home
mkdir "$SINK.d"
rm -f "$SINK"
mv "$SINK.d" "$SINK"
run "$AFTER" "${EV[@]}"
sent && bad "a directory at the sender's path is refused" || ok "a directory at the sender's path is refused"
new_home
mkdir -p "$T/shared"
chmod 0777 "$T/shared"
mv "$H/.local/libexec/fleet" "$T/shared/fleet"
ln -s "$T/shared/fleet" "$H/.local/libexec/fleet"
run "$AFTER" "${EV[@]}"
sent && bad "a symlinked directory is checked on its physical path" || ok "a symlinked directory is checked on its physical path"
chmod 0755 "$T/shared"
new_home
H_SAVED="$H"
( export HOME="${H#/}"; PATH="$BIN"; ee_run "$AFTER" "${EV[@]}" )
[ -f "$H_SAVED/sent.args" ] && bad "a relative HOME is refused" || ok "a relative HOME is refused"
# Ownership by another uid can't be arranged without root; these pin the two
# owners that pass, read from /bin/ls -ldn as the helper reads them.
ee_mode_ok "$SINK" file && ok "a sender owned by this uid passes" || bad "a sender owned by this uid passes"
ee_mode_ok / dir && ok "/ (owned by root) passes" || bad "/ (owned by root) passes"
ee_mode_ok "$SINK" dir && bad "a file is not taken for a directory" || ok "a file is not taken for a directory"

echo "== the fields =="
new_home
run "$AFTER" event --scope unit-cost --kind dispatched \
    "unit.topic=Fix: the queue's  worker (#12)" "unit.milestone=Feature 4" "unit.leg=work-on" \
    "unit.roadmap=ROADMAP-plugin system" unit.request=req-dddfb324 unit.requested_at=1794189000 \
    unit.repo=acme/widgets unit.entry_point=work-on unit.mode=plan_backed \
    unit.worker_session=0b1c2d3e-aaaa unit.worker_dispatch=d-77 unit.scope_slug=devex
for want in "event" "--scope" "unit-cost" "--kind" "dispatched" \
    "unit.topic=Fix:_the_queue_s__worker___12_" "unit.milestone=Feature_4" "unit.leg=work-on" \
    "unit.roadmap=ROADMAP-plugin_system" "unit.request=req-dddfb324" "unit.requested_at=1794189000" \
    "unit.repo=acme/widgets" "unit.entry_point=work-on" "unit.mode=plan_backed" \
    "unit.worker_session=0b1c2d3e-aaaa" "unit.worker_dispatch=d-77" "unit.scope_slug=devex"; do
    has_arg "$want" && ok "sends [$want]" || bad "sends [$want]" "$(tr '\n' ' ' <"$H/sent.args" 2>/dev/null)"
done
[ "$(wc -l <"$H/sent.args" | tr -d ' ')" = 17 ] && ok "sends nothing else" || bad "sends nothing else" "$(cat "$H/sent.args")"
grep -q -e '^--at' -e '^--carry' "$H/sent.args" && bad "passes no --at or --carry" || ok "passes no --at or --carry"

LONG=$(printf 'x%.0s' $(seq 1 300))
new_home
run "$AFTER" event --scope unit-cost --kind landed "unit.topic=$LONG" "unit.request=$LONG"
has_arg "unit.topic=$(printf 'x%.0s' $(seq 1 128))" && ok "a long topic is cut at 128" || bad "a long topic is cut at 128"
grep -q '^unit.request=' "$H/sent.args" && bad "a long id is dropped, not cut" || ok "a long id is dropped, not cut"

new_home
run "$AFTER" event --scope unit-cost --kind landed \
    "unit.request=$(printf 'req-1\nunit.pr=github.com/evil/x#1')" "unit.koto_session=--kind" \
    "unit.repo=--scope" "unit.pr=https://github.com/acme/widgets/pull/12" "unit.pr=github.com/acme/widgets#0" \
    "unit.requested_at=9223372036854775808" "unit.requested_at=-1" "unit.secret=abc" "GH_TOKEN=abc" \
    "unit.outcome=merged ok" "other.unit=x" "unit.mode=" "plain" "unit.worker_dispatch=d-1"
for gone in "unit.request=" "unit.koto_session=" "unit.repo=" "unit.pr=" "unit.requested_at=" \
    "unit.secret=" "GH_TOKEN=" "unit.outcome=" "other.unit=" "unit.mode=" "plain"; do
    grep -q "^$gone" "$H/sent.args" && bad "drops [$gone...]" "$(cat "$H/sent.args")" || ok "drops [$gone...]"
done
has_arg "unit.worker_dispatch=d-1" && ok "keeps the fields that pass" || bad "keeps the fields that pass"
new_home
run "$AFTER" event --scope unit-cost --kind landed unit.requested_at=9223372036854775807 unit.pr=github.com/acme/widgets#12
has_arg "unit.requested_at=9223372036854775807" && ok "2^63-1 is an int" || bad "2^63-1 is an int"
has_arg "unit.pr=github.com/acme/widgets#12" && ok "a pull request reference passes" || bad "a pull request reference passes"
for k in "unit-cost:merged" "unit_cost:landed" "workflow:landed" "unit-cost:"; do
    new_home
    run "$AFTER" event --scope "${k%%:*}" --kind "${k#*:}" unit.request=req-1
    sent && bad "scope and kind [$k] outside the table send nothing" || ok "scope and kind [$k] outside the table send nothing"
done
new_home
run "$AFTER" send --scope unit-cost unit.request=req-1
sent && bad "only the event form is taken" || ok "only the event form is taken"

echo "== the coordinator-cut scope =="
CUTF=(cut.id=0b1c2d3e-aaaa-4bbb-8ccc-01234567:1 cut.lineage=7f3e9a10-1111-4222-8333-44445555
    cut.session=0b1c2d3e-aaaa-4bbb-8ccc-01234567 cut.cause=compaction cut.form=compaction
    cut.capture=loop cut.at=1794200000 cut.context_before=181234 cut.context_after=24310)
new_home
run "$AFTER" event --scope coordinator-cut --kind cut "${CUTF[@]}"
for want in event --scope coordinator-cut --kind cut "${CUTF[@]}"; do
    has_arg "$want" && ok "coordinator-cut sends [$want]" || bad "coordinator-cut sends [$want]" "$(tr '\n' ' ' <"$H/sent.args" 2>/dev/null)"
done
[ "$(wc -l <"$H/sent.args" | tr -d ' ')" = $((5 + ${#CUTF[@]})) ] && ok "coordinator-cut sends nothing else" || bad "coordinator-cut sends nothing else" "$(cat "$H/sent.args")"
new_home
run "$AFTER" event --scope coordinator-cut --kind cut cut.id=s-1:1 \
    "cut.session=/srv/u/.claude/projects/x y.jsonl" "cut.cause=\"compaction\"" cut.context_before=1.5 \
    cut.secret=abc unit.request=req-1 "cut.at=-1" cut.breakdown=true
for gone in "cut.session=" "cut.cause=" "cut.context_before=" "cut.secret=" "unit.request=" "cut.at="; do
    grep -q "^$gone" "$H/sent.args" && bad "coordinator-cut drops [$gone...]" "$(cat "$H/sent.args")" || ok "coordinator-cut drops [$gone...]"
done
has_arg "cut.id=s-1:1" && has_arg "cut.breakdown=true" && ok "coordinator-cut keeps the fields that pass" || bad "coordinator-cut keeps the fields that pass"
# cut.class.unattributed is signed: a turn whose growth is negative leaves it
# below zero so the classes still sum to cut.context_before. Only that key.
new_home
run "$AFTER" event --scope coordinator-cut --kind cut cut.id=s-1:1 cut.class.unattributed=-1000
has_arg "cut.class.unattributed=-1000" && ok "coordinator-cut keeps a negative cut.class.unattributed" || bad "coordinator-cut keeps a negative cut.class.unattributed" "$(cat "$H/sent.args")"
for v in -0 -01 1.5 --1; do
    new_home
    run "$AFTER" event --scope coordinator-cut --kind cut cut.id=s-1:1 "cut.class.unattributed=$v"
    grep -q "^cut.class.unattributed=" "$H/sent.args" && bad "coordinator-cut drops cut.class.unattributed=[$v]" "$(cat "$H/sent.args")" || ok "coordinator-cut drops cut.class.unattributed=[$v]"
done
for k in cut.class.read_in cut.class.other cut.class.own_writing cut.context_before cut.readin.compaction_carry; do
    new_home
    run "$AFTER" event --scope coordinator-cut --kind cut cut.id=s-1:1 "$k=-1000"
    grep -q "^$k=" "$H/sent.args" && bad "coordinator-cut drops a negative [$k]" "$(cat "$H/sent.args")" || ok "coordinator-cut drops a negative [$k]"
done
new_home
run "$AFTER" event --scope unit-cost --kind cut cut.id=s-1:1
sent && bad "kind cut under unit-cost sends nothing" || ok "kind cut under unit-cost sends nothing"
new_home
run "$AFTER" event --scope coordinator-cut --kind landed cut.id=s-1:1
sent && bad "kind landed under coordinator-cut sends nothing" || ok "kind landed under coordinator-cut sends nothing"
new_home
run "$AFTER" event --scope unit-cost --kind landed unit.request=req-1 cut.id=s-1:1
grep -q '^cut.id=' "$H/sent.args" && bad "a cut.* key under unit-cost is dropped" || ok "a cut.* key under unit-cost is dropped"
new_home
run "$AFTER" event --scope coordinator-cut --kind cut --koto-dir "$T" cut.id=s-1:1 unit.koto_session=issue_7
grep -q '^unit\.' "$H/sent.args" && bad "coordinator-cut makes no koto lookup and sends no unit.* key" "$(cat "$H/sent.args")" || ok "coordinator-cut makes no koto lookup and sends no unit.* key"

# A cut carries item labels, so its sender must be one only the user can
# change: owned by the user, writable by no group, private or not, and by no
# one else. unit-cost keeps the wider discovery rule. The check is
# ee_cut_sender_ok <path>; a case that calls it fails while it is undefined
# rather than reading a missing function's 127 as a refusal.
cut_check() { declare -F ee_cut_sender_ok >/dev/null || return 2; EE_PG_GID=''; EE_PG_OK=''; ee_cut_sender_ok "$@"; }
new_home
chmod 0775 "$SINK"
run "$AFTER" event --status --scope coordinator-cut --kind cut cut.id=s-1:1; rc=$?
! sent && [ "$rc" = 1 ] && ok "coordinator-cut refuses a sender writable by the user's private group" \
    || bad "coordinator-cut refuses a sender writable by the user's private group" "rc=$rc"
new_home
chmod 0775 "$SINK"
run "$AFTER" "${EV[@]}"
sent && ok "unit-cost still sends to a sender writable by the user's private group" \
    || bad "unit-cost still sends to a sender writable by the user's private group"
# Discovery's ee_mode_ok already refuses an other-writable sender, so a 0757
# sender would be refused whether or not the coordinator-cut check looks at
# other-write. run_mode_stub runs ee_run exactly as run does, but with
# ee_mode_ok redefined, inside the subshell, to pass every entry: the sourced
# ee_discover calls it by name, so the stub reaches discovery and leaves the
# coordinator-cut check as the only thing that can refuse the sender. The
# unit-cost send under the same stub shows discovery really passes.
run_mode_stub() {
    local now="$1"
    shift
    (
        export HOME="$H"
        PATH="$BIN"
        export PATH
        EE_PG_GID=''
        EE_PG_OK=''
        ee_mode_ok() { return 0; }
        ee_run "$now" "$@"
    )
}
new_home
chmod 0757 "$SINK"
run_mode_stub "$AFTER" event --status --scope coordinator-cut --kind cut cut.id=s-1:1; rc=$?
! sent && [ "$rc" = 1 ] && ok "coordinator-cut refuses an other-writable sender" \
    || bad "coordinator-cut refuses an other-writable sender" "rc=$rc $(cat "$H/sent.args" 2>/dev/null)"
new_home
chmod 0757 "$SINK"
run_mode_stub "$AFTER" "${EV[@]}"
sent && ok "unit-cost sends to an other-writable sender once ee_mode_ok is stubbed to pass" \
    || bad "unit-cost sends to an other-writable sender once ee_mode_ok is stubbed to pass"
new_home
chmod 0775 "$SINK"
cut_check "$SINK"; rc=$?
[ "$rc" != 0 ] && [ "$rc" != 2 ] && ok "the coordinator-cut check refuses a group-writable file" \
    || bad "the coordinator-cut check refuses a group-writable file" "rc=$rc"
new_home
chmod 0757 "$SINK"
cut_check "$SINK"; rc=$?
[ "$rc" != 0 ] && [ "$rc" != 2 ] && ok "the coordinator-cut check refuses an other-writable file" \
    || bad "the coordinator-cut check refuses an other-writable file" "rc=$rc"
LS=$(cd "$(dirname "$(readlink -f /bin/ls)")" && pwd -P)/$(basename "$(readlink -f /bin/ls)")
if [ "$EUID" = 0 ]; then
    echo "SKIP: the coordinator-cut check refuses a file not owned by the user (running as root)"
elif [ "$(/bin/ls -ldn "$LS" | awk '{print $3}')" != 0 ]; then
    echo "SKIP: the coordinator-cut check refuses a file not owned by the user ($LS isn't owned by uid 0)"
else
    cut_check "$LS"; rc=$?
    pg_ok "$LS" file && [ "$rc" != 0 ] && [ "$rc" != 2 ] \
        && ok "the coordinator-cut check refuses a file not owned by the user" \
        || bad "the coordinator-cut check refuses a file not owned by the user" "rc=$rc on $LS"
fi
new_home
chmod 0755 "$SINK"
run "$AFTER" event --scope coordinator-cut --kind cut cut.id=s-1:1
sent && has_arg "cut.id=s-1:1" && ok "coordinator-cut sends to a sender owned by the user with mode 0755" \
    || bad "coordinator-cut sends to a sender owned by the user with mode 0755"

echo "== --status =="
new_home
run "$AFTER" event --status --scope coordinator-cut --kind cut cut.id=s-1:1; rc=$?
[ "$rc" = 0 ] && sent && ok "--status: 0 once the sender ran" || bad "--status: 0 once the sender ran" "rc=$rc"
grep -qx -- '--status' "$H/sent.args" && bad "--status is not passed to the sender" || ok "--status is not passed to the sender"
new_home
echo fail >"$H/mode"
run "$AFTER" event --status --scope coordinator-cut --kind cut cut.id=s-1:1; rc=$?
[ "$rc" = 0 ] && ok "--status: 0 when the sender ran and failed" || bad "--status: 0 when the sender ran and failed" "rc=$rc"
new_home
( FLEET_EVENT_SINK=off run "$AFTER" event --status --scope coordinator-cut --kind cut cut.id=s-1:1 ); rc=$?
[ "$rc" = 1 ] && ! sent && ok "--status: 1 at the off switch" || bad "--status: 1 at the off switch" "rc=$rc"
new_home
rm -f "$SINK"
run "$AFTER" event --status --scope coordinator-cut --kind cut cut.id=s-1:1; rc=$?
[ "$rc" = 1 ] && ok "--status: 1 with no sender" || bad "--status: 1 with no sender" "rc=$rc"
new_home
run $((CUT - 1)) event --status --scope coordinator-cut --kind cut cut.id=s-1:1; rc=$?
[ "$rc" = 1 ] && ok "--status: 1 before the date gate" || bad "--status: 1 before the date gate" "rc=$rc"
new_home
( FLEET_EVENT_SINK=off run "$AFTER" event --scope coordinator-cut --kind cut cut.id=s-1:1 ); rc=$?
[ "$rc" = 0 ] && ok "without --status a stop still returns 0" || bad "without --status a stop still returns 0" "rc=$rc"
new_home
( export HOME="$H" PATH="$BIN" FLEET_EVENT_SINK=off; "$BASH_BIN" "$HELPER" event --status --scope coordinator-cut --kind cut cut.id=s-1:1 ); rc=$?
[ "$rc" = 1 ] && ok "--status: the command line exits 1 at a stop" || bad "--status: the command line exits 1 at a stop" "rc=$rc"
new_home
( export HOME="$H" PATH="$BIN" FLEET_EVENT_SINK=off; "$BASH_BIN" "$HELPER" event --scope coordinator-cut --kind cut cut.id=s-1:1 ); rc=$?
[ "$rc" = 0 ] && ok "the command line exits 0 at a stop without --status" || bad "the command line exits 0 at a stop without --status" "rc=$rc"

echo "== the scrubbed environment =="
new_home
(
    export GH_TOKEN=ghp_fake GITHUB_TOKEN=x ANTHROPIC_API_KEY=x KOTO_SESSION_CLOUD_SECRET_KEY=x FOO=bar
    export CLAUDE_CODE_SESSION_ID=sess-1 NIWA_DISPATCH_ID=disp-1 NIWA_WORKSPACE=ws-1 NIWA_OTHER=x
    export LANG=en_US.UTF-8 LC_ALL='bad locale;x' FLEET_EVENT_SINK=on
    run "$AFTER" "${EV[@]}"
)
names=$(sed 's/=.*//' "$H/sent.env" | grep -v -x -e PWD -e SHLVL -e _ -e OLDPWD | sort | tr '\n' ' ')
[ "$names" = "CLAUDE_CODE_SESSION_ID HOME LANG NIWA_DISPATCH_ID NIWA_WORKSPACE PATH " ] \
    && ok "the sender gets only the allow-list" || bad "the sender gets only the allow-list" "$names"
grep -qx "PATH=/usr/bin:/bin:/usr/sbin:/sbin" "$H/sent.env" && ok "PATH is the fixed one" || bad "PATH is the fixed one"
grep -qx "HOME=$H" "$H/sent.env" && ok "HOME is passed" || bad "HOME is passed"
grep -qx "LANG=en_US.UTF-8" "$H/sent.env" && ok "a locale name is passed" || bad "a locale name is passed"

echo "== the koto session id =="
new_home
run "$AFTER" event --scope unit-cost --kind session_opened --koto-dir "$T" unit.koto_session=issue_7 unit.outcome=new
has_arg "unit.koto_session_id=sess.issue7.0001" && ok "--koto-dir adds the session's id" || bad "--koto-dir adds the session's id" "$(cat "$H/sent.args" 2>/dev/null)"
has_arg "unit.parent_session=coordinate-x" && ok "and its koto parent" || bad "and its koto parent"
new_home
run "$AFTER" event --scope unit-cost --kind session_opened --koto-dir "$T" unit.koto_session=issue_7 unit.parent_session=given unit.koto_session_id=forged
has_arg "unit.parent_session=given" && ! grep -q '^unit.parent_session=coordinate-x' "$H/sent.args" && ok "a passed parent wins" || bad "a passed parent wins"
grep -q '^unit.koto_session_id=forged' "$H/sent.args" && bad "a passed session id is never sent" || ok "a passed session id is never sent"
new_home
run "$AFTER" event --scope unit-cost --kind session_opened --koto-dir "$T" unit.koto_session=issue_99
grep -q '^unit.koto_session_id=' "$H/sent.args" && bad "an unknown session sends no id" || ok "an unknown session sends no id"
for dir in "relative/dir" "$T/../x" "-x" ""; do
    new_home
    ( export KOTO_STUB_MODE=ok; run "$AFTER" event --scope unit-cost --kind session_opened --koto-dir "$dir" unit.koto_session=issue_7 )
    grep -q '^unit.koto_session_id=' "$H/sent.args" && bad "--koto-dir [$dir] is not read" || ok "--koto-dir [$dir] is not read"
    sent && ok "and the rest is still sent [$dir]" || bad "and the rest is still sent [$dir]"
done
new_home
( export KOTO_STUB_MODE=fail; run "$AFTER" event --scope unit-cost --kind session_opened --koto-dir "$T" unit.koto_session=issue_7 )
sent && ! grep -q '^unit.koto_session_id=' "$H/sent.args" && ok "a failed koto read leaves the id out and sends the rest" || bad "a failed koto read"
new_home
rm -f "$KOTO_CALLED"
start=$(date +%s)
( EE_BOUND=$SHIPPED_BOUND; export KOTO_STUB_MODE=hang; NOTIMEOUT=1 run "$AFTER" event --scope unit-cost --kind session_opened --koto-dir "$T" unit.koto_session=issue_7 )
took=$(( $(date +%s) - start ))
[ "$took" -le 5 ] && ok "a hung koto read is cut at its deadline (${took}s)" || bad "a hung koto read is cut at its deadline" "${took}s"
sent && ok "and the event still goes" || bad "and the event still goes"
# The control for the two cases after it: a koto that is read leaves the file.
[ -e "$KOTO_CALLED" ] && ok "and the stand-in koto recorded the read" || bad "and the stand-in koto recorded the read"
new_home
rm -f "$SINK" "$KOTO_CALLED"
( export KOTO_STUB_MODE=hang; run "$AFTER" event --scope unit-cost --kind session_opened --koto-dir "$T" unit.koto_session=issue_7 ) &
wait $!
[ -e "$KOTO_CALLED" ] && bad "with no sender koto is never read" || ok "with no sender koto is never read"
# The sender is back, so only the date gate can keep koto from being read.
new_home
rm -f "$KOTO_CALLED"
( export KOTO_STUB_MODE=hang; run $((CUT - 1)) event --scope unit-cost --kind session_opened --koto-dir "$T" unit.koto_session=issue_7 )
[ -e "$KOTO_CALLED" ] && bad "before the cutoff koto is never read" || ok "before the cutoff koto is never read"

echo "== the deadline =="
[ "$SHIPPED_BOUND" = 3 ] && ok "the shipped bound is 3 seconds" || bad "the shipped bound is 3 seconds" "$SHIPPED_BOUND"
EE_BOUND=$SHIPPED_BOUND
# The search the leftover cases rest on: it has to find a sleep the suite
# started and nothing else, or "nothing left" would pass on a search that sees
# nothing.
"$OWN_SLEEP" 47 &
control=$!
i=0
while [ "$i" -lt 20 ] && [ -z "$(own_sleeps 47)" ]; do sleep 0.1; i=$((i + 1)); done
found=$(own_sleeps 47)
[ "$found" = "$control" ] && ok "the search for leftovers finds a sleep the suite started, by its id" || bad "the search for leftovers finds a sleep the suite started, by its id" "started $control, found [$found]"
stop_own_sleeps 47
# Whether the stop worked is read from the sleep itself, by its own id, so a
# broken search can't answer for it. After that the sleep is killed by its id,
# whatever ps said: without the kill, a ps, a search or a stop that does
# nothing would leave the wait below to last as long as the sleep.
control_runs() { [ "$(ps -ww -o args= -p "$control" 2>/dev/null)" = "$OWN_SLEEP 47" ]; }
i=0
while [ "$i" -lt 20 ] && control_runs; do sleep 0.1; i=$((i + 1)); done
control_runs && bad "and stops it through that search" "$control still runs" || ok "and stops it through that search"
kill -KILL "$control" 2>/dev/null
wait "$control" 2>/dev/null
for nt in 0 1; do
    if [ "$nt" = 0 ] && [ ! -e "$BIN/timeout" ]; then
        # As on macOS. The three cases of this turn, by name.
        echo "SKIP: timeout on PATH: a hanging sender returns within the bound (no timeout on this host)"
        echo "SKIP: timeout on PATH: nothing the sender started is left running (no timeout on this host)"
        echo "SKIP: timeout on PATH: a failing sender still exits 0 (no timeout on this host)"
        continue
    fi
    label=$([ "$nt" = 1 ] && echo "the helper's own deadline" || echo "timeout on PATH")
    new_home
    echo slow >"$H/mode"
    start=$(date +%s)
    ( NOTIMEOUT=$nt run "$AFTER" "${EV[@]}" ); rc=$?
    took=$(( $(date +%s) - start ))
    [ "$rc" = 0 ] && [ "$took" -le 5 ] && ok "$label: a hanging sender returns within the bound (${took}s), exit 0" || bad "$label: a hanging sender" "rc=$rc took=${took}s"
    sleep 1
    [ -n "$(own_sleeps 47)" ] && bad "$label: nothing the sender started is left running" || ok "$label: nothing the sender started is left running"
    stop_own_sleeps 47
    new_home
    echo fail >"$H/mode"
    ( NOTIMEOUT=$nt run "$AFTER" "${EV[@]}" ); rc=$?
    [ "$rc" = 0 ] && sent && ok "$label: a failing sender still exits 0" || bad "$label: a failing sender" "rc=$rc"
done
new_home
printf 'not a script\n' >"$SINK"
( export HOME="$H" PATH="$BIN"; "$BASH_BIN" "$HELPER" "${EV[@]}" ); rc=$?
[ "$rc" = 0 ] && ok "a broken sender never fails the command line" || bad "a broken sender" "rc=$rc"

echo
echo "emit-event: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
