#!/usr/bin/env bash
# slots_test.sh -- does scripts/local-ci/slots.sh bound the runs on one
# machine, check free disk, and keep the runner to directories of its own?
#
# Sources the library and calls its functions in a scratch directory; no
# repository and no network.
#
# Usage: slots_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
LIB="$SCRIPT_DIR/slots.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/local-ci-slots-test.XXXXXX") || exit 2
WORKDIR=$(CDPATH='' cd "$WORKDIR" && pwd -P) || exit 2
HOLDER=""
trap '[ -n "$HOLDER" ] && kill "$HOLDER" 2>/dev/null; rm -rf "$WORKDIR"' EXIT
unset LOCAL_CI_UID LOCAL_CI_FREE_GB

echo "--- sourcing"
SOURCED=$(env -i PATH="$PATH" bash --norc -uc '. "$1"' _ "$LIB" 2>&1 </dev/null)
RC=$?
if [ "$RC" -eq 0 ] && [ -z "$SOURCED" ]; then pass "sourcing alone, under set -u, exits 0 and prints nothing"
else fail "sourcing alone: rc $RC, output [$SOURCED]"; fi
# shellcheck source=slots.sh
. "$LIB" || { echo "slots_test: could not source slots.sh" >&2; exit 1; }

# mode <path>: the permission string ls prints, such as drwx------.
mode() {
    # shellcheck disable=SC2012 # one named path, read for its mode
    LC_ALL=C ls -ld "$1" | cut -c1-10
}

echo "--- the defaults"
if [ "$LCI_SLOTS_DEFAULT" = 1 ]; then pass "one run at a time by default"
else fail "the default slot limit is $LCI_SLOTS_DEFAULT"; fi
case "$LCI_WAIT_SECS_DEFAULT:$LCI_MIN_FREE_GB_DEFAULT" in
    *[!0-9:]*|:*|*:) fail "the wait and threshold defaults are not numbers" ;;
    *) pass "the default wait and the default threshold are numbers" ;;
esac

echo "--- the user id"
if [ "$(lci_uid)" = "$(id -u)" ]; then pass "the user id is the effective one"
else fail "lci_uid printed $(lci_uid)"; fi
if [ "$(LOCAL_CI_UID=0 lci_uid)" = 0 ] && [ "$(LOCAL_CI_UID=4242 lci_uid)" = 4242 ]; then
    pass "a test can answer for another user id"
else fail "LOCAL_CI_UID is not read"; fi
if [ "$(LOCAL_CI_UID=root lci_uid)" = "$(id -u)" ]; then pass "a stub that isn't a number is ignored"
else fail "a non-numeric LOCAL_CI_UID was used"; fi

echo "--- private directories"
BASE="$WORKDIR/state"
if lci_dir_private "$BASE" shirabe local-ci slots 2>"$WORKDIR/err" && [ -d "$BASE/shirabe/local-ci/slots" ]; then
    pass "the directories are made, the base included"
else fail "could not make the directories: $(cat "$WORKDIR/err")"; fi
if [ "$(mode "$BASE/shirabe")" = drwx------ ] && [ "$(mode "$BASE/shirabe/local-ci")" = drwx------ ] \
    && [ "$(mode "$BASE/shirabe/local-ci/slots")" = drwx------ ]; then
    pass "each directory is made mode 0700"
else fail "modes: $(mode "$BASE/shirabe") $(mode "$BASE/shirabe/local-ci") $(mode "$BASE/shirabe/local-ci/slots")"; fi
chmod 755 "$BASE/shirabe/local-ci"
if lci_dir_private "$BASE" shirabe local-ci slots 2>/dev/null && [ "$(mode "$BASE/shirabe/local-ci")" = drwx------ ]; then
    pass "an existing directory of the user's that was wider is made private"
else fail "a wider directory stayed $(mode "$BASE/shirabe/local-ci")"; fi

mkdir -p "$WORKDIR/target" "$WORKDIR/linked/shirabe"
ln -s "$WORKDIR/target" "$WORKDIR/linked/shirabe/local-ci"
lci_dir_private "$WORKDIR/linked" shirabe local-ci slots 2>"$WORKDIR/err"
RC=$?
if [ "$RC" -eq 2 ] && grep -q 'symbolic link' "$WORKDIR/err" && [ -z "$(ls -A "$WORKDIR/target")" ]; then
    pass "a directory reached through a symbolic link is refused, and nothing is made behind it"
else fail "symbolic link: rc $RC [$(cat "$WORKDIR/err")] target holds [$(ls -A "$WORKDIR/target")]"; fi
if grep -q "$WORKDIR/linked/shirabe/local-ci" "$WORKDIR/err"; then pass "the refusal names the path"
else fail "the refusal does not name the path: $(cat "$WORKDIR/err")"; fi

mkdir -p "$WORKDIR/filed/shirabe"
: > "$WORKDIR/filed/shirabe/local-ci"
lci_dir_private "$WORKDIR/filed" shirabe local-ci 2>"$WORKDIR/err"
RC=$?
if [ "$RC" -eq 2 ] && grep -q 'not a directory' "$WORKDIR/err"; then pass "a file where a directory belongs is refused"
else fail "file in the way: rc $RC [$(cat "$WORKDIR/err")]"; fi

LOCAL_CI_UID=$(($(id -u) + 1)) lci_dir_private "$BASE" shirabe local-ci slots 2>"$WORKDIR/err"
RC=$?
if [ "$RC" -eq 2 ] && grep -q 'owned by another user' "$WORKDIR/err"; then
    pass "a directory owned by another user is refused"
else fail "another user's directory: rc $RC [$(cat "$WORKDIR/err")]"; fi
if ! grep -q '/tmp' "$LIB"; then pass "the library names no shared temporary directory to fall back to"
else fail "slots.sh mentions /tmp"; fi

echo "--- owner records"
lci_owner_write "$WORKDIR/me"
if [ "$(sed -n '1p' "$WORKDIR/me")" = "$$" ] && [ -n "$(sed -n '2p' "$WORKDIR/me")" ]; then
    pass "an owner record holds the process id and its start time"
else fail "owner record: [$(cat "$WORKDIR/me")]"; fi
if lci_owner_live "$WORKDIR/me"; then pass "a running owner is live"
else fail "this process reads as dead"; fi
sleep 30 &
GONE=$!
printf '%s\n%s\n' "$GONE" "$(lci_proc_start "$GONE")" > "$WORKDIR/gone"
kill "$GONE"; wait "$GONE" 2>/dev/null
if lci_owner_live "$WORKDIR/gone"; then fail "an exited owner reads as live"
else pass "an owner that exited is dead"; fi
printf '%s\n%s\n' "$$" "Thu Jan  1 00:00:00 1970" > "$WORKDIR/reused"
if lci_owner_live "$WORKDIR/reused"; then fail "a process id with another start time reads as live"
else pass "a process id that now belongs to a later process is dead"; fi
printf 'not-a-pid\n' > "$WORKDIR/garbled"
if lci_owner_live "$WORKDIR/garbled" || lci_owner_live "$WORKDIR/no-such-file"; then fail "an unreadable record reads as live"
else pass "a garbled or missing record is dead"; fi
printf '%s\n\n' "$$" > "$WORKDIR/no-start"
if lci_owner_live "$WORKDIR/no-start"; then pass "a running owner recorded without a start time is live"
else fail "a running owner recorded without a start time reads as dead"; fi
printf '%s\n%s\n' 1 "Thu Jan  1 00:00:00 1970" > "$WORKDIR/first"
ps() { return 1; }
if lci_owner_live "$WORKDIR/me"; then pass "a running owner is live when ps doesn't answer"
else fail "a running owner reads as dead when ps doesn't answer"; fi
if lci_owner_live "$WORKDIR/first"; then pass "an owner that may not be signalled is live when ps doesn't answer"
else fail "an owner that may not be signalled reads as dead when ps doesn't answer"; fi
if lci_owner_live "$WORKDIR/gone"; then fail "an exited owner reads as live when ps doesn't answer"
else pass "an owner that exited is dead when ps doesn't answer"; fi
unset -f ps

echo "--- slots"
SLOTS="$BASE/shirabe/local-ci/slots"
if lci_slot_acquire "$SLOTS" 1 0 2>/dev/null && [ "$LCI_SLOT" = "$SLOTS/slot.1" ] && lci_owner_live "$LCI_SLOT/owner"; then
    pass "a free slot is taken and records its owner"
else fail "could not take a free slot"; fi
if [ "$(mode "$SLOTS/slot.1")" = drwx------ ]; then pass "a slot is made mode 0700"
else fail "slot mode $(mode "$SLOTS/slot.1")"; fi
lci_slot_release
if [ ! -e "$SLOTS/slot.1" ] && [ -z "$LCI_SLOT" ]; then pass "a released slot is gone"
else fail "the slot is still there after release"; fi
if lci_slot_release; then pass "releasing with no slot does nothing"
else fail "a release with no slot failed"; fi

# A live holder that isn't this shell.
sleep 60 &
HOLDER=$!
mkdir "$SLOTS/slot.1"
printf '%s\n%s\n' "$HOLDER" "$(lci_proc_start "$HOLDER")" > "$SLOTS/slot.1/owner"
lci_slot_acquire "$SLOTS" 1 0 2>"$WORKDIR/err"
RC=$?
if [ "$RC" -eq 14 ] && [ -z "$LCI_SLOT" ] && grep -q 'no slot became free' "$WORKDIR/err" && grep -q "$HOLDER" "$WORKDIR/err"; then
    pass "with the one slot held by a live process and no wait, the answer is 14, naming the holder"
else fail "held slot: rc $RC [$(cat "$WORKDIR/err")]"; fi
if [ -f "$SLOTS/slot.1/owner" ] && [ "$(sed -n '1p' "$SLOTS/slot.1/owner")" = "$HOLDER" ]; then
    pass "a refused run leaves the holder's slot as it was"
else fail "the holder's slot changed"; fi
if lci_slot_acquire "$SLOTS" 2 0 2>/dev/null && [ "$LCI_SLOT" = "$SLOTS/slot.2" ]; then
    pass "with a limit of two, a second run takes the second slot"
else fail "the second slot was not taken: [$LCI_SLOT]"; fi
lci_slot_release

START=$(date +%s)
(sleep 2; kill "$HOLDER" 2>/dev/null) &
KILLER=$!
lci_slot_acquire "$SLOTS" 1 30 2>"$WORKDIR/err"
RC=$?
WAITED=$(($(date +%s) - START))
wait "$KILLER" 2>/dev/null
wait "$HOLDER" 2>/dev/null
HOLDER=""
if [ "$RC" -eq 0 ] && [ "$LCI_SLOT" = "$SLOTS/slot.1" ] && [ "$WAITED" -lt 25 ]; then
    pass "a run that waits takes the slot once its holder is gone"
else fail "waiting run: rc $RC after ${WAITED}s [$(cat "$WORKDIR/err")]"; fi
if grep -q 'waiting' "$WORKDIR/err"; then pass "a run that waits says so"
else fail "the wait was silent"; fi
lci_slot_release

mkdir "$SLOTS/slot.1"
printf '%s\n%s\n' 999999999 "Thu Jan  1 00:00:00 1970" > "$SLOTS/slot.1/owner"
if lci_slot_acquire "$SLOTS" 1 0 2>/dev/null && [ "$(sed -n '1p' "$SLOTS/slot.1/owner")" = "$$" ]; then
    pass "a slot whose recorded process is dead is reclaimed"
else fail "the dead owner's slot was not reclaimed"; fi
if [ "$(ls -A "$SLOTS")" = slot.1 ]; then pass "reclaiming leaves nothing beside the slot"
else fail "reclaim left: $(ls -A "$SLOTS")"; fi
lci_slot_release

# The race in a reclaim: the slot is moved aside, found held after all, and by
# then another run has made the slot again. lci_slot_held is replaced for one
# call so the second run arrives exactly there.
mkdir "$SLOTS/slot.1"
printf '%s\n%s\n' 999999999 "Thu Jan  1 00:00:00 1970" > "$SLOTS/slot.1/owner"
REAL_HELD=$(declare -f lci_slot_held)
lci_slot_held() {
    mkdir "$SLOTS/slot.1"
    echo second > "$SLOTS/slot.1/owner"
    return 0
}
lci_slot_reclaim "$SLOTS/slot.1"
RC=$?
eval "$REAL_HELD"
if [ "$RC" -eq 1 ]; then pass "a reclaim that finds the slot held and made again counts it as busy"
else fail "raced reclaim: rc $RC"; fi
if [ "$(cat "$SLOTS/slot.1/owner")" = second ] && [ -z "$(find "$SLOTS/slot.1" -mindepth 1 -type d)" ]; then
    pass "the slot made in between is left as it is, with nothing moved into it"
else fail "the aside directory was moved into the new slot: $(find "$SLOTS" | sort | tr '\n' ' ')"; fi
if [ -d "$SLOTS/slot.1.stale.$$" ]; then pass "the directory moved aside stays aside"
else fail "the aside directory is gone: $(ls -A "$SLOTS")"; fi
rm -rf "$SLOTS/slot.1" "$SLOTS/slot.1.stale.$$"
# With the name still free, a slot found held is put back.
mkdir "$SLOTS/slot.1"
echo first > "$SLOTS/slot.1/owner"
lci_slot_held() { return 0; }
lci_slot_reclaim "$SLOTS/slot.1"
RC=$?
eval "$REAL_HELD"
if [ "$RC" -eq 1 ] && [ "$(cat "$SLOTS/slot.1/owner" 2>/dev/null)" = first ] && [ "$(ls -A "$SLOTS")" = slot.1 ]; then
    pass "a reclaim that finds the slot held, its name still free, puts it back"
else fail "held reclaim: rc $RC, $(ls -A "$SLOTS")"; fi
rm -rf "$SLOTS/slot.1"

mkdir "$SLOTS/slot.1"
lci_slot_acquire "$SLOTS" 1 0 2>/dev/null
RC=$?
if [ "$RC" -eq 14 ]; then pass "a slot just made, with no owner record yet, is taken to be held"
else fail "an ownerless new slot: rc $RC"; fi
rmdir "$SLOTS/slot.1"

echo "--- free disk"
if LOCAL_CI_FREE_GB=3 lci_disk_check "$WORKDIR" 3 2>/dev/null; then pass "free space equal to the threshold is enough"
else fail "equal free space was refused"; fi
LOCAL_CI_FREE_GB=2 lci_disk_check "$WORKDIR" 25 2>"$WORKDIR/err"
RC=$?
if [ "$RC" -eq 15 ] && grep -q '2 GB free' "$WORKDIR/err" && grep -q '25 GB' "$WORKDIR/err"; then
    pass "less than the threshold is 15, naming the free space and the threshold"
else fail "low disk: rc $RC [$(cat "$WORKDIR/err")]"; fi
REAL=$(lci_free_gb "$WORKDIR")
case "$REAL" in
    ""|*[!0-9]*) fail "the measured free space is [$REAL], not a number" ;;
    *) pass "the free space of a real directory is measured in whole gigabytes" ;;
esac
if lci_disk_check "$WORKDIR" 0 2>/dev/null; then pass "a threshold of zero always passes"
else fail "a zero threshold refused"; fi

echo "--- what a killed run left"
RUNS="$WORKDIR/cache/shirabe/local-ci/runs"
mkdir -p "$RUNS/run.dead" "$RUNS/run.live" "$RUNS/run.unmarked" "$RUNS/other.dead"
printf '%s\n%s\n' 999999999 "Thu Jan  1 00:00:00 1970" > "$RUNS/run.dead/$LCI_RUN_MARKER"
: > "$RUNS/run.dead/file"
lci_run_mark "$RUNS/run.live"
: > "$RUNS/run.unmarked/file"
printf '%s\n%s\n' 999999999 "Thu Jan  1 00:00:00 1970" > "$RUNS/other.dead/$LCI_RUN_MARKER"
if [ -f "$RUNS/run.live/$LCI_RUN_MARKER" ] && lci_owner_live "$RUNS/run.live/$LCI_RUN_MARKER"; then
    pass "a run marks its directory with its owner record"
else fail "the marker was not written"; fi
lci_runs_sweep "$RUNS"
if [ ! -e "$RUNS/run.dead" ]; then pass "a marked directory whose run is dead is removed"
else fail "the dead run's directory is still there"; fi
if [ -d "$RUNS/run.live" ]; then pass "a live run's directory is left"
else fail "a live run's directory was removed"; fi
if [ -f "$RUNS/run.unmarked/file" ]; then pass "a directory with no marker is left untouched"
else fail "an unmarked directory was removed"; fi
if [ -d "$RUNS/other.dead" ]; then pass "a marked directory that isn't named as a run is left"
else fail "a directory outside the run names was removed"; fi
ELSEWHERE="$WORKDIR/elsewhere/runs"
mkdir -p "$ELSEWHERE/run.dead"
printf '%s\n%s\n' 999999999 "Thu Jan  1 00:00:00 1970" > "$ELSEWHERE/run.dead/$LCI_RUN_MARKER"
lci_runs_sweep "$ELSEWHERE"
if [ -d "$ELSEWHERE/run.dead" ]; then pass "nothing is removed outside the runner's own runs directory"
else fail "a marked directory outside shirabe/local-ci/runs was removed"; fi
ln -s "$ELSEWHERE/run.dead" "$RUNS/run.link"
lci_runs_sweep "$RUNS"
if [ -d "$ELSEWHERE/run.dead" ]; then pass "a symbolic link among the runs is not followed"
else fail "a link's target was removed"; fi

echo "--- removing a tree that holds read-only directories"
# A run keeps the repository its trees are cloned from read-only, and a unit
# can leave a directory it made read-only: a plain removal stops at both.
LOCKED="$WORKDIR/locked"
mkdir -p "$LOCKED/pristine/objects" "$LOCKED/cache/mod"
: > "$LOCKED/pristine/objects/pack"
: > "$LOCKED/cache/mod/file"
chmod -R a-w "$LOCKED/pristine" "$LOCKED/cache"
if [ "$(id -u)" = 0 ]; then
    pass "as root no directory is read-only, so a plain removal is not tried first"
elif rm -rf "$LOCKED" 2>/dev/null; then
    fail "the fixture's read-only tree was removed by a plain removal, so the case shows nothing"
else pass "a plain removal stops at a read-only directory"; fi
if lci_remove_tree "$LOCKED" && [ ! -e "$LOCKED" ]; then pass "lci_remove_tree opens read-only directories and removes the tree"
else fail "lci_remove_tree left [$(ls -A "$LOCKED" 2>/dev/null)]"; fi
if lci_remove_tree "$WORKDIR/never-there"; then pass "lci_remove_tree of a path that isn't there succeeds"
else fail "lci_remove_tree failed on a missing path"; fi
mkdir -p "$RUNS/run.locked/runner/pristine.git"
: > "$RUNS/run.locked/runner/pristine.git/HEAD"
chmod -R a-w "$RUNS/run.locked/runner"
printf '%s\n%s\n' 999999999 "Thu Jan  1 00:00:00 1970" > "$RUNS/run.locked/$LCI_RUN_MARKER"
lci_runs_sweep "$RUNS"
if [ ! -e "$RUNS/run.locked" ]; then pass "a dead run's directory is removed with the read-only repository it holds"
else fail "the sweep left a dead run's read-only repository"; fi
case "$LCI_UNREMOVABLE" in
    *"Remove the directory"*) pass "the message for a tree that can't be removed says what to do" ;;
    *) fail "LCI_UNREMOVABLE says nothing to do: [$LCI_UNREMOVABLE]" ;;
esac

echo
echo "slots_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
