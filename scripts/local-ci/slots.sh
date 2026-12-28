# shellcheck shell=bash
# slots.sh -- what scripts/local-ci.sh may use of the workstation: how many
# runs at once, how little free disk, and which directories are its own.
# skills/work-on/scripts/suite-start-lib.sh keeps its lock with the slots and
# the owner files here too.
#
# Sourced, never run. Sourcing it defines functions and variables and does
# nothing else. Every function prints its refusal on stderr with a
# `local-ci:` prefix and returns the runner's exit code for it.
#
# The defaults, each defined here and nowhere else:
#
#   LCI_SLOTS_DEFAULT        how many runs one machine holds at once. The
#                            contributor changes it with LOCAL_CI_SLOTS.
#   LCI_WAIT_SECS_DEFAULT    how long a run waits for a slot before it gives
#                            up; --wait-secs changes it.
#   LCI_MIN_FREE_GB_DEFAULT  the free disk a run needs when the map's
#                            `local_ci.min_free_gb` says nothing.
#
#   lci_uid
#       Prints the user id the runner answers for: LOCAL_CI_UID when a test
#       set it to a number, else the effective user id.
#
#   lci_dir_private <base> <component>...
#       Makes <base>/<component>/... one component at a time, each mode 0700.
#       <base> is the user's cache or state directory and is made when
#       missing. Each component is refused, returning 2, when it is a
#       symbolic link, is not a directory, or belongs to another user. There
#       is no other place the runner uses instead.
#
#   lci_owner_write <file>
#       Records this process in <file>: its id, then its start time.
#   lci_owner_live <file>
#       0 when the process <file> records is running, 1 when it isn't or the
#       file can't be read. A process id that has been reused by a later
#       process doesn't count: another start time means the recorded one is
#       gone. When ps gives no start time, now or when the record was written,
#       any process with that id counts as running.
#
#   lci_slot_acquire <slots dir> <limit> <wait secs>
#       Takes one of <limit> slots, a directory made in one step so two runs
#       can't both take it. A slot whose owner is dead is reclaimed. With
#       every slot held by a live run it looks again each second, and returns
#       14 once <wait secs> have passed. On 0 it leaves the slot's path in
#       LCI_SLOT.
#   lci_slot_release
#       Gives the slot back. Safe to call without one.
#
#   lci_free_gb <dir>
#       Prints the whole gigabytes free on the filesystem holding <dir>:
#       LOCAL_CI_FREE_GB when a test set it to a number.
#   lci_disk_check <dir> <minimum gb>
#       Returns 15, naming both figures, when less than the minimum is free.
#
#   lci_remove_tree <path>
#       Removes a directory of the runner's and everything in it. Some of
#       what a run makes is read-only: the repository each unit's tree is
#       cloned from is kept that way, and a unit can leave a directory it
#       made read-only, as a module cache does. A removal that fails is tried
#       once more with the directories opened. This is the one place that
#       does it; the run's cleanup, the removal of a unit's directory and the
#       sweep below all call it. Returns non-zero when something is left,
#       which is a file this user can't remove; LCI_UNREMOVABLE is the
#       sentence a caller's message ends with, saying what to do then.
#
#   lci_run_mark <run dir>
#       Marks a throwaway directory as this run's, with its owner record.
#   lci_runs_sweep <runs dir>
#       Removes what a killed run left: each `run.*` directory of <runs dir>
#       that holds the marker file and whose owner is dead. It touches
#       nothing without the marker, and does nothing at all when <runs dir>
#       isn't a runner's own `shirabe/local-ci/runs`.
#
# Written for the bash 3.2 floor, without `set -e`.

# shellcheck disable=SC2034 # the three defaults are read by the runner
LCI_SLOTS_DEFAULT=1
# shellcheck disable=SC2034
LCI_WAIT_SECS_DEFAULT=900
# shellcheck disable=SC2034
LCI_MIN_FREE_GB_DEFAULT=5
# The file that marks a directory under runs/ as a run's own.
LCI_RUN_MARKER=.local-ci-run
# How long a slot with no owner record yet is taken to be one being made.
LCI_SLOT_YOUNG_MINS=1
# What a message says after naming a directory lci_remove_tree could not
# remove: why that happens and what to do about it.
# shellcheck disable=SC2034 # read by the runner as well as below
LCI_UNREMOVABLE="it holds files this user can't remove, as a unit leaves when its container ran as another user. Remove the directory as an administrator, then run again"

LCI_SLOT=""

lci_uid() {
    case "${LOCAL_CI_UID:-}" in
        ""|*[!0-9]*) id -u ;;
        *) printf '%s\n' "$LOCAL_CI_UID" ;;
    esac
}

lci_dir_private() {
    local path=$1 uid owner c
    shift
    uid=$(lci_uid)
    if [ ! -d "$path" ] && ! (umask 077 && mkdir -p "$path") 2>/dev/null; then
        echo "local-ci: could not make $path" >&2
        return 2
    fi
    for c in "$@"; do
        path="$path/$c"
        if [ -L "$path" ]; then
            echo "local-ci: $path is a symbolic link. The runner keeps its files only in directories of its own and uses no other place instead; remove the link and run again" >&2
            return 2
        fi
        if [ ! -e "$path" ]; then
            # Another run may make it between the test and here; what counts
            # is what is there afterwards.
            (umask 077 && mkdir "$path") 2>/dev/null
        fi
        if [ -L "$path" ] || [ ! -d "$path" ]; then
            echo "local-ci: $path is not a directory the runner could make. It uses no other place instead" >&2
            return 2
        fi
        # shellcheck disable=SC2012 # one named directory, read for its owner's number
        owner=$(LC_ALL=C ls -ldn "$path" 2>/dev/null | awk '{ print $3 }')
        if [ "$owner" != "$uid" ]; then
            echo "local-ci: $path is owned by another user (uid ${owner:-unknown}, and this run is uid $uid). The runner uses no other place instead" >&2
            return 2
        fi
        if ! chmod 700 "$path" 2>/dev/null; then
            echo "local-ci: could not make $path private (mode 0700)" >&2
            return 2
        fi
    done
    return 0
}

# lci_proc_start <pid>: prints when the process started, as ps writes it, or
# nothing when there is no such process or ps doesn't answer.
lci_proc_start() {
    LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | sed 's/^ *//; s/ *$//'
}

lci_owner_write() {
    printf '%s\n%s\n' "$$" "$(lci_proc_start "$$")" > "$1"
}

lci_owner_live() {
    local pid="" start="" now why
    [ -f "$1" ] || return 1
    { IFS= read -r pid; IFS= read -r start; } < "$1" 2>/dev/null
    case "$pid" in ""|*[!0-9]*) return 1 ;; esac
    # ps first: a process that ends between the two looks is then gone, not
    # one ps said nothing about.
    now=$(lci_proc_start "$pid")
    if ! why=$( (LC_ALL=C; kill -0 "$pid") 2>&1 ); then
        # A process this one may not signal is there all the same.
        case "$why" in *"not permitted"*) ;; *) return 1 ;; esac
    fi
    [ -z "$start" ] || [ -z "$now" ] || [ "$now" = "$start" ]
}

# lci_slot_held <slot dir>: 0 when a live run holds it, or it is so new that
# its owner may not have written its record yet.
lci_slot_held() {
    if [ -f "$1/owner" ]; then
        lci_owner_live "$1/owner"
        return $?
    fi
    [ -z "$(find "$1" -maxdepth 0 -mmin "+$LCI_SLOT_YOUNG_MINS" 2>/dev/null)" ]
}

# lci_slot_reclaim <slot dir>: removes a dead run's slot. It is moved aside
# first, in one step, so two runs reclaiming it can't both go on to take it,
# and looked at again there in case a live run took it in between. A slot
# found held there is put back only while its name is free: once another run
# has made the slot again, moving a directory onto it would put the first
# inside the second, so it stays aside and the slot counts as busy.
lci_slot_reclaim() {
    local aside="$1.stale.$$"
    mv "$1" "$aside" 2>/dev/null || return 1
    if lci_slot_held "$aside"; then
        if [ ! -e "$1" ] && [ ! -L "$1" ]; then
            mv "$aside" "$1" 2>/dev/null
        fi
        return 1
    fi
    rm -rf "$aside"
}

lci_slot_acquire() {
    local dir=$1 limit=$2 wait_secs=$3 deadline n slot said=0 holders
    LCI_SLOT=""
    deadline=$(($(date +%s) + wait_secs))
    while :; do
        n=1
        holders=""
        while [ "$n" -le "$limit" ]; do
            slot="$dir/slot.$n"
            if (umask 077 && mkdir "$slot") 2>/dev/null; then
                LCI_SLOT=$slot
                lci_owner_write "$slot/owner"
                return 0
            fi
            if [ -L "$slot" ] || [ ! -d "$slot" ]; then
                echo "local-ci: $slot is not a slot directory, and the runner could not make one there" >&2
                return 2
            fi
            if ! lci_slot_held "$slot" && lci_slot_reclaim "$slot"; then
                continue
            fi
            holders="$holders $(sed -n '1p' "$slot/owner" 2>/dev/null)"
            n=$((n + 1))
        done
        if [ "$(date +%s)" -ge "$deadline" ]; then
            echo "local-ci: no slot became free within ${wait_secs}s: this machine runs $limit at once, held now by process$holders. Wait for it, or allow longer with --wait-secs" >&2
            return 14
        fi
        if [ "$said" -eq 0 ]; then
            echo "local-ci: waiting up to ${wait_secs}s for a slot (this machine runs $limit at once)" >&2
            said=1
        fi
        sleep 1
    done
}

lci_slot_release() {
    [ -n "$LCI_SLOT" ] || return 0
    rm -rf "$LCI_SLOT"
    LCI_SLOT=""
}

lci_free_gb() {
    case "${LOCAL_CI_FREE_GB:-}" in
        ""|*[!0-9]*) LC_ALL=C df -Pk "$1" 2>/dev/null | awk 'NR == 2 { printf "%d\n", $4 / 1048576 }' ;;
        *) printf '%s\n' "$LOCAL_CI_FREE_GB" ;;
    esac
}

lci_disk_check() {
    local free
    free=$(lci_free_gb "$1")
    case "$free" in
        ""|*[!0-9]*)
            echo "local-ci: could not read the free disk space under $1" >&2
            return 2
            ;;
    esac
    if [ "$free" -lt "$2" ]; then
        echo "local-ci: free disk is below the threshold: $free GB free under $1, and a run needs $2 GB (the map's local_ci.min_free_gb). Free some space and run again" >&2
        return 15
    fi
    return 0
}

lci_run_mark() {
    lci_owner_write "$1/$LCI_RUN_MARKER.new" && mv "$1/$LCI_RUN_MARKER.new" "$1/$LCI_RUN_MARKER"
}

lci_remove_tree() {
    [ -e "$1" ] || [ -L "$1" ] || return 0
    rm -rf "${1:?}" 2>/dev/null && return 0
    # Read-only directories stop the removal of what they hold. They are this
    # user's, so they are opened and the removal is tried once more.
    chmod -R u+rwx "$1" 2>/dev/null
    rm -rf "${1:?}" 2>/dev/null
}

lci_runs_sweep() {
    local d
    case "$1" in
        */shirabe/local-ci/runs) ;;
        *) return 0 ;;
    esac
    for d in "$1"/run.*; do
        [ -d "$d" ] && [ ! -L "$d" ] || continue
        [ -f "$d/$LCI_RUN_MARKER" ] || continue
        lci_owner_live "$d/$LCI_RUN_MARKER" && continue
        lci_remove_tree "$d" \
            || echo "local-ci: could not remove what an earlier run left at $d: $LCI_UNREMOVABLE" >&2
    done
    return 0
}
