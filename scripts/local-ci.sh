#!/usr/bin/env bash
#
# local-ci.sh - run a repository's declared checks on a pushed commit, the
# way a hosted pull-request run does
#
# Tests one commit, never a working directory. It clones the repository into
# a throwaway directory, fetches the default branch's current head from
# GitHub, merges the two as a hosted pull-request run does, and runs each
# selected coverage unit of the verification map from that clean copy. It
# needs no workflow session, no token for a public repository, and no
# repository setting, and it posts nothing.
#
# It runs the tested commit's scripts as you, with network access. Each unit
# sees a stated environment and none of your shell's variables, which keeps
# results repeatable and tokens out of a unit's variables. It is not a
# sandbox: a unit can still read your files by path. Run it on your own
# commits, or on commits whose scripts you have read. It refuses to run as
# root and never calls for more privilege.
#
# Usage:
#   scripts/local-ci.sh [--ref <branch>] [--commit <id> --unpushed]
#                       [--unit <id>]... [--list]
#                       [--shared-build <dir>] [--wait-secs <n>]
#
# Options:
#   (none)                    test the pushed head of the current branch; it
#                             refuses when the branch has no pushed head or
#                             the local head is another commit
#   --ref <branch>            test that branch's head on the remote, with no
#                             comparison with the local head
#   --commit <id> --unpushed  test a commit of the local repository; the
#                             report says it is unpushed
#   --unit <id>               run only this unit, whatever the change's paths
#                             select; may be given more than once
#   --list                    print the selected units, each one's class and
#                             whether this platform covers it (covered or
#                             not-covered, in the outcome's place), and run
#                             none
#   --shared-build <dir>      let units share build output in this existing
#                             directory: each unit sees its path in
#                             LOCAL_CI_SHARED_BUILD, and the report and the
#                             record say it was used. It is the one place
#                             outside the throwaway directory a run writes
#   --wait-secs <n>           how long to wait for a slot when the machine is
#                             already running its limit of runs (default 900)
#   -h, --help                this message
#
# Units:
#   The map is .claude/shirabe-extensions/verification-map.json. Its
#   `local_ci.repository` (owner/name), read from the invoking checkout, names
#   the GitHub repository whose default branch the commit is merged with; the
#   run stops when that branch's own map names another repository. Its
#   `coverage` section declares the units: each an `id`, a `run` argument
#   array, a `class`, and optionally `paths`, `timeout_secs`, `max_procs`,
#   `reason` (why the class is right), `tools`, `env` and `container`.
#   The units are those the default branch's map declares, together with any
#   the tested commit adds. A unit both sides declare is taken from the
#   default branch's side, so a commit can't remove or weaken the unit that
#   would fail it. A unit with `paths` runs when the change touches a path
#   one of its globs matches; a unit without runs always.
#
#   A unit's class says which platform covers it: `neutral` on any,
#   `linux-bound` (also the class of a unit that declares none) on Linux
#   only, and `per-platform` one leg per platform, each covered only by a run
#   there. A unit or leg this platform can't cover is listed as not covered,
#   with the reason, and doesn't fail the run.
#
#   The map's `local_ci`, `tools` and units are read from the default
#   branch's side of the merge. What that side doesn't have yet (a new unit,
#   a new tool, the `local_ci` section itself) comes from the tested commit.
#
# A unit's environment:
#   Each unit starts through `env -i` with the set local-ci/env.sh declares:
#   CI=true; HOME, TMPDIR, XDG_CONFIG_HOME and GH_CONFIG_DIR inside the
#   throwaway directory; a PATH of the pinned tools' directories and the
#   system directories; the toolchain manager's home variables; LANG and
#   LC_ALL C.UTF-8; TERM=dumb; then the map's `local_ci.env`, then the unit's
#   own `env`. The file-creation mask is 022. A map may not set PATH, HOME,
#   TMPDIR, BASH_ENV, ENV or any name starting LD_ or DYLD_.
#
#   A unit's `tools` names entries of the map's `tools` section, each a
#   pinned `version` and the `probe` that prints the installed one. A unit
#   whose tool is missing or at another version is not run; nothing is
#   installed or put in its place. A unit with a `container` (an image named
#   by digest) runs in a disposable container from docker or podman, with the
#   throwaway directory mounted, not privileged and with no runtime socket;
#   without a runtime it is not run.
#
# Workstation:
#   One run at a time per machine unless LOCAL_CI_SLOTS says more; a run
#   beyond that waits (--wait-secs), then exits 14. A run needs the free disk
#   the map's `local_ci.min_free_gb` names (5 GB when it names none), read
#   from the invoking checkout before anything is cloned, or it exits 15.
#   Those defaults are defined in local-ci/slots.sh. Slots and records are
#   kept under $XDG_STATE_HOME/shirabe/local-ci (default ~/.local/state) and
#   the throwaway directory under $XDG_CACHE_HOME/shirabe/local-ci/runs
#   (default ~/.cache), all mode 0700; a directory there that is a symbolic
#   link or another user's is refused, and no other place is used instead.
#   What a killed run left is removed at the next start.
#
# Report:
#   The environment set; the tested commit, the default branch's commit, the
#   merge commit and the platform; then one line per unit with its id, class,
#   outcome (passed, failed, not-run, not-covered), duration and, for not-run
#   and not-covered, the reason; then whether shared build output was used,
#   the record's path and the total wall time. The last 200 lines a failed
#   unit printed go to stderr. The record is one JSON file per run, mode
#   0600: the commits, the platform, the variable names, the tool versions
#   found, each unit's outcome and duration, the shared-build flag and the
#   total time. It holds no unit output.
#
# Environment:
#   LOCAL_CI_PLATFORM     linux or macos: the platform to answer for, in
#                         place of the one uname reports; it is for tests
#   LOCAL_CI_GITHUB_URL   the URL the repository name is appended to, in
#                         place of https://github.com; it is for tests
#   LOCAL_CI_SLOTS        how many runs this machine holds at once
#   LOCAL_CI_UID          the user id to answer for, in place of the real
#                         one; it is for tests
#   LOCAL_CI_FREE_GB      the free disk to answer with, in whole gigabytes,
#                         in place of the measured figure; it is for tests
#   XDG_CACHE_HOME        the throwaway directory is made under
#                         $XDG_CACHE_HOME/shirabe/local-ci/runs (default
#                         ~/.cache) and removed when the run ends
#   XDG_STATE_HOME        slots and records are kept under
#                         $XDG_STATE_HOME/shirabe/local-ci (default
#                         ~/.local/state)
#
# Exit codes:
#   0  - every selected unit passed or is not covered on this platform
#   1  - a unit failed
#   2  - usage error, or no usable map; also a run that can't be set up
#        (started as root, a directory of the runner's that is a symbolic
#        link or another user's, a git too old to build the merge, a remote
#        or URL that doesn't answer, a commit with no history in common with
#        the default branch)
#   10 - the branch has no pushed head
#   11 - the local head differs from the pushed head
#   12 - the commit conflicts with the default branch
#   13 - a unit was not run (a pinned tool is missing or at another
#        version, a container unit has no runtime, or its program can't be
#        started)
#   14 - no slot became free within the wait
#   15 - free disk is below the threshold
#
# Signals:
#   Interrupted by SIGINT or SIGTERM, it stops the running unit and
#   everything the unit started, removes the throwaway directory, gives its
#   slot back, writes no record, and exits with the shell's status for the
#   signal, 130 or 143.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

case "${1:-}" in
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
esac

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
MAP_PATH=.claude/shirabe-extensions/verification-map.json
# How many lines of a failed unit's output the report shows.
FAILED_LOG_LINES=200

# The map's reading and a command's bounded execution are the work-on
# supervisor's, sourced from the library it sources, so the two runners of
# the map can't come to read it differently.
# shellcheck source=../skills/work-on/scripts/verification-lib.sh
. "$SCRIPT_DIR/../skills/work-on/scripts/verification-lib.sh" \
    || { echo "local-ci: cannot load verification-lib.sh from $SCRIPT_DIR/../skills/work-on/scripts" >&2; exit 2; }
# shellcheck source=local-ci/tree.sh
. "$SCRIPT_DIR/local-ci/tree.sh" \
    || { echo "local-ci: cannot load local-ci/tree.sh from $SCRIPT_DIR" >&2; exit 2; }
# shellcheck source=local-ci/env.sh
. "$SCRIPT_DIR/local-ci/env.sh" \
    || { echo "local-ci: cannot load local-ci/env.sh from $SCRIPT_DIR" >&2; exit 2; }
# shellcheck source=local-ci/tools.sh
. "$SCRIPT_DIR/local-ci/tools.sh" \
    || { echo "local-ci: cannot load local-ci/tools.sh from $SCRIPT_DIR" >&2; exit 2; }
# shellcheck source=local-ci/slots.sh
. "$SCRIPT_DIR/local-ci/slots.sh" \
    || { echo "local-ci: cannot load local-ci/slots.sh from $SCRIPT_DIR" >&2; exit 2; }

# Before anything is made: a unit is a commit's own script, and as root it
# could change the whole machine.
if [ "$(lci_uid)" = 0 ]; then
    echo "local-ci: refusing to run as root: a unit is the tested commit's own script and would run as root too. Run it as yourself; a unit that needs root declares a container" >&2
    exit 2
fi

usage_error() {
    echo "local-ci: $*" >&2
    echo "usage: local-ci.sh [--ref <branch>] [--commit <id> --unpushed] [--unit <id>]... [--list] [--shared-build <dir>] [--wait-secs <n>]" >&2
    exit 2
}

# --- options ----------------------------------------------------------------------

REF=""
COMMIT=""
UNPUSHED=0
LIST=0
# The ids --unit named, one per line.
ONLY=""
SHARED_BUILD=""
WAIT_SECS=$LCI_WAIT_SECS_DEFAULT
while [ "$#" -gt 0 ]; do
    case "$1" in
        --ref)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--ref needs a branch name"
            REF=$2; shift 2 ;;
        --commit)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--commit needs a commit id"
            COMMIT=$2; shift 2 ;;
        --unpushed) UNPUSHED=1; shift ;;
        --unit)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--unit needs a unit id"
            ONLY="$ONLY$2"$'\n'; shift 2 ;;
        --list) LIST=1; shift ;;
        --shared-build)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--shared-build needs a directory"
            SHARED_BUILD=$2; shift 2 ;;
        --wait-secs)
            [ "$#" -ge 2 ] || usage_error "--wait-secs needs a number of seconds"
            case "$2" in
                ""|*[!0-9]*) usage_error "--wait-secs is $2, not a whole number of seconds" ;;
            esac
            [ "${#2}" -le 6 ] || usage_error "--wait-secs is $2, longer than a wait can be"
            WAIT_SECS=$((10#$2)); shift 2 ;;
        -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
        *) usage_error "unknown argument: $1" ;;
    esac
done
if [ -n "$COMMIT" ] && [ "$UNPUSHED" -eq 0 ]; then
    usage_error "--commit tests a commit that may not be pushed, and needs --unpushed to say so"
fi
if [ -z "$COMMIT" ] && [ "$UNPUSHED" -eq 1 ]; then
    usage_error "--unpushed goes with --commit <id>"
fi
if [ -n "$COMMIT" ] && [ -n "$REF" ]; then
    usage_error "--ref and --commit name two different commits; give one"
fi

if [ -n "$SHARED_BUILD" ]; then
    if [ ! -d "$SHARED_BUILD" ]; then
        usage_error "--shared-build $SHARED_BUILD is not an existing directory; the runner makes nothing outside its own directories"
    fi
    SHARED_BUILD=$(CDPATH='' cd "$SHARED_BUILD" && pwd -P) || usage_error "--shared-build: could not enter the directory"
fi
SLOTS=${LOCAL_CI_SLOTS:-$LCI_SLOTS_DEFAULT}
case "$SLOTS" in
    ""|*[!0-9]*|0*|????*) echo "local-ci: LOCAL_CI_SLOTS is $SLOTS, not a number of runs from 1 to 999" >&2; exit 2 ;;
esac

for tool in git jq awk sed tr ps df find; do
    command -v "$tool" >/dev/null 2>&1 || { echo "local-ci: $tool is not on PATH" >&2; exit 2; }
done

# --- the invoking checkout --------------------------------------------------------

# A caller inside a git hook has these set; they would point every git call
# below at the caller's repository, the clone's included.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX

if ! SRC=$(git rev-parse --show-toplevel 2>/dev/null) || [ -z "$SRC" ]; then
    echo "local-ci: not inside a git checkout" >&2
    exit 2
fi

case "${LOCAL_CI_PLATFORM:-}" in
    linux|macos) PLATFORM=$LOCAL_CI_PLATFORM ;;
    "")
        case "$(uname -s)" in
            Linux) PLATFORM=linux ;;
            Darwin) PLATFORM=macos ;;
            *) echo "local-ci: unsupported platform $(uname -s): the runner answers for Linux and macOS" >&2; exit 2 ;;
        esac
        ;;
    *) echo "local-ci: LOCAL_CI_PLATFORM is $LOCAL_CI_PLATFORM, not linux or macos" >&2; exit 2 ;;
esac
if [ "$PLATFORM" = linux ]; then OTHER_PLATFORM=macos; else OTHER_PLATFORM=linux; fi

# The invoking checkout's map says one thing only: which repository's default
# branch to merge with. Everything a unit runs from is read after the merge.
if ! HERE_MAP=$(verification_map_load "$SRC/$MAP_PATH" 2>&1); then
    echo "local-ci: no usable map in this checkout: ${HERE_MAP#verification-lib: }" >&2
    exit 2
fi
REPOSITORY=$(printf '%s' "$HERE_MAP" | jq -r '.local_ci.repository? | if type == "string" then . else "" end')
case "$REPOSITORY" in
    ""|*[!A-Za-z0-9._/-]*|/*|*/|*/*/*|.*|*/.*)
        echo "local-ci: the map's local_ci.repository is not an owner/name: it names the GitHub repository whose default branch the commit is merged with" >&2
        exit 2 ;;
    */*) ;;
    *)
        echo "local-ci: the map's local_ci.repository is not an owner/name: it names the GitHub repository whose default branch the commit is merged with" >&2
        exit 2 ;;
esac
DEFAULT_URL="${LOCAL_CI_GITHUB_URL:-https://github.com}/$REPOSITORY.git"
# The free disk a run needs is asked before anything is cloned, so it too is
# read here; the default branch's figure is checked once that is fetched.
MIN_FREE_GB=$(printf '%s' "$HERE_MAP" | jq -r --argjson d "$LCI_MIN_FREE_GB_DEFAULT" '
    .local_ci.min_free_gb? as $g
    | if $g == null then $d
      elif ($g | type) == "number" and $g == ($g | floor) and $g >= 0 and $g <= 100000 then $g
      else "refused" end')
if [ "$MIN_FREE_GB" = refused ]; then
    echo "local-ci: the map's local_ci.min_free_gb is not a whole number of gigabytes from 0 to 100000" >&2
    exit 2
fi

lci_tree_git_ok || exit 2

# --- which commit -----------------------------------------------------------------

if [ -n "$COMMIT" ]; then
    lci_tree_resolve "$SRC" commit "$COMMIT" || exit $?
elif [ -n "$REF" ]; then
    lci_tree_resolve "$SRC" ref "$REF" || exit $?
else
    lci_tree_resolve "$SRC" head || exit $?
fi

# --- the throwaway directory ------------------------------------------------------

START=$(date +%s)
STARTED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
RUN=""
# The container runtime and the name of the container a unit is running in,
# empty between container units.
RUNTIME=""
CONTAINER=""
container_stop() {
    [ -n "$CONTAINER" ] || return 0
    "$RUNTIME" rm -f "$CONTAINER" >/dev/null 2>&1
    CONTAINER=""
}
cleanup() {
    # Out of the tree first: a directory can't be removed from inside it on
    # every platform.
    cd / 2>/dev/null
    if [ -n "$RUN" ] && ! rm -rf "$RUN" 2>/dev/null; then
        echo "local-ci: could not remove the throwaway directory $RUN; a container unit may have left files there that only root can remove" >&2
    fi
    lci_slot_release
}
interrupted() {
    # The unit has its own process group, so the signal that reached this
    # shell never reached it.
    verification_exec_stop
    container_stop
    echo "local-ci: interrupted" >&2
    exit "$1"
}
trap cleanup EXIT
trap 'interrupted 130' INT
trap 'interrupted 143' TERM

CACHE=${XDG_CACHE_HOME:-}
STATE=${XDG_STATE_HOME:-}
if [ -z "$CACHE" ] || [ -z "$STATE" ]; then
    if [ -z "${HOME:-}" ]; then
        echo "local-ci: HOME is not set, and XDG_CACHE_HOME and XDG_STATE_HOME are not both set, so there is nowhere to keep the throwaway directory and the slots" >&2
        exit 2
    fi
    [ -n "$CACHE" ] || CACHE="$HOME/.cache"
    [ -n "$STATE" ] || STATE="$HOME/.local/state"
fi
RUNS="$CACHE/shirabe/local-ci/runs"
SLOTS_DIR="$STATE/shirabe/local-ci/slots"
RECORDS_DIR="$STATE/shirabe/local-ci/records"
lci_dir_private "$CACHE" shirabe local-ci runs || exit $?
lci_dir_private "$STATE" shirabe local-ci slots || exit $?
lci_dir_private "$STATE" shirabe local-ci records || exit $?

lci_runs_sweep "$RUNS"
lci_slot_acquire "$SLOTS_DIR" "$SLOTS" "$WAIT_SECS" || exit $?
lci_disk_check "$RUNS" "$MIN_FREE_GB" || exit $?

RUN=$(umask 077 && mktemp -d "$RUNS/run.XXXXXX") || { RUN=""; echo "local-ci: could not make a throwaway directory under $RUNS" >&2; exit 2; }
lci_run_mark "$RUN" || { echo "local-ci: could not mark $RUN as this run's" >&2; exit 2; }
TREE="$RUN/tree"
mkdir "$RUN/logs" "$RUN/tools" || { echo "local-ci: could not make the run's directories under $RUN" >&2; exit 2; }
: > "$RUN/units.jsonl" || exit 2

# --- the tested tree --------------------------------------------------------------

lci_tree_prepare "$SRC" "$DEFAULT_URL" "$TREE" || exit $?

# --- the units --------------------------------------------------------------------

# side_map <commit> <file>: writes that commit's map to <file> and prints it
# validated. Returns 1, printing nothing, when the commit has no map, and 2
# with a message when it has one the library refuses.
side_map() {
    local why
    git -C "$TREE" cat-file -e "$1:$MAP_PATH" 2>/dev/null || return 1
    if ! git -C "$TREE" show "$1:$MAP_PATH" > "$2" 2>/dev/null; then
        echo "local-ci: could not read the map of $1" >&2
        return 2
    fi
    if ! why=$(verification_map_load "$2" 2>&1); then
        echo "local-ci: no usable map at $1: ${why#verification-lib: }" >&2
        return 2
    fi
    printf '%s' "$why"
}

DEFAULT_MAP=$(side_map "$LCI_DEFAULT_COMMIT" "$RUN/default-map.json")
case $? in
    0) ;;
    1) DEFAULT_MAP=null ;;
    *) exit 2 ;;
esac
MERGED_MAP=$(side_map "$LCI_MERGE_COMMIT" "$RUN/merged-map.json")
case $? in
    0) ;;
    1) MERGED_MAP=null ;;
    *) exit 2 ;;
esac
# The repository was named by the invoking checkout, which in the default
# mode is the tested commit itself. The default branch's own map has the last
# word: when it names another repository, the commit was merged with a branch
# that isn't its repository's, and nothing read from it can be relied on. A
# default branch that names none yet (a repository adopting the runner) has
# nothing to contradict.
if [ "$DEFAULT_MAP" != null ]; then
    DEFAULT_REPOSITORY=$(jq -r '.local_ci.repository? | if type == "string" then . else "" end' <<<"$DEFAULT_MAP")
    if [ -n "$DEFAULT_REPOSITORY" ] && [ "$DEFAULT_REPOSITORY" != "$REPOSITORY" ]; then
        echo "local-ci: this checkout's map names the repository $REPOSITORY, and the map on its default branch $LCI_DEFAULT_BRANCH names $(printf '%s' "$DEFAULT_REPOSITORY" | lci_tree_printable): the two must agree" >&2
        exit 2
    fi
fi
if [ "$DEFAULT_MAP" = null ] && [ "$MERGED_MAP" = null ]; then
    echo "local-ci: no usable map: neither $LCI_DEFAULT_BRANCH nor the tested commit holds $MAP_PATH" >&2
    exit 2
fi

# The units of both sides, validated: the default branch's, then those the
# tested commit adds. $d and $m are the two maps, null for a side with none.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
UNITS_JQ='
def is_int: type == "number" and . == floor;
def need(cond; msg): if cond then . else error(msg) end;
def env_shape:
  type == "object"
  and (to_entries | all((.key | test("^[A-Za-z_][A-Za-z0-9_]*$"))
                        and (.value | type) == "string"
                        and (.value | test("[[:cntrl:]]") | not)));
def unit_ok($side; $n):
  need(type == "object"; "\($side): coverage entry \($n) is not an object")
  | need((.id | type) == "string" and (.id | test("^[A-Za-z0-9][A-Za-z0-9._-]*$"));
         "\($side): coverage entry \($n): id is not a name of letters, digits, dots, underscores and dashes")
  | .id as $id
  | need((.run | type) == "array" and (.run | length) > 0 and (.run | all(type == "string")) and (.run[0] != "");
         "\($side): unit \($id): run is not a non-empty array of strings")
  | need((has("class") | not) or .class == "neutral" or .class == "per-platform" or .class == "linux-bound";
         "\($side): unit \($id): class is not neutral, per-platform or linux-bound")
  | need((has("paths") | not) or ((.paths | type) == "array" and (.paths | length) > 0 and (.paths | all(type == "string")));
         "\($side): unit \($id): paths is not a non-empty array of globs")
  | need((has("timeout_secs") | not) or ((.timeout_secs | is_int) and .timeout_secs >= 1 and .timeout_secs <= 3600);
         "\($side): unit \($id): timeout_secs is not an integer from 1 to 3600")
  | need((has("max_procs") | not) or ((.max_procs | is_int) and .max_procs >= 1);
         "\($side): unit \($id): max_procs is not a positive integer")
  | need((has("reason") | not) or (.reason | type) == "string";
         "\($side): unit \($id): reason is not a string")
  | need((has("tools") | not) or ((.tools | type) == "array" and (.tools | all(type == "string")));
         "\($side): unit \($id): tools is not an array of tool names")
  | need((has("env") | not) or (.env | env_shape);
         "\($side): unit \($id): env is not an object of variable names to one-line strings")
  | need((has("container") | not)
         or ((.container | type) == "string" and (.container | test("^[a-z0-9][a-z0-9._/:-]*@sha256:[0-9a-f]{64}$")));
         "\($side): unit \($id): container is not an image named by digest (<name>@sha256:<64 hex digits>)")
  | need((has("container") and ((.tools // []) | length) > 0) | not;
         "\($side): unit \($id): declares both container and tools; a container unit is pinned by its image digest")
  | need((has("tree_only") | not) or (.tree_only | type) == "boolean";
         "\($side): unit \($id): tree_only is not true or false")
  | need((has("sliced_by") | not) or (.sliced_by | type) == "string";
         "\($side): unit \($id): sliced_by is not a variable name")
  | {id, run, class: (.class // "linux-bound"), paths: (.paths // null),
     tools: (.tools // []), env: (.env // {}), container: (.container // null)}
    + (if has("timeout_secs") then {timeout_secs} else {} end)
    + (if has("max_procs") then {max_procs} else {} end);
def side_units($side):
  if . == null or (has("coverage") | not) then []
  else need((.coverage | type) == "array"; "\($side): coverage is not an array")
    | (.coverage | to_entries | map(.key as $n | .value | unit_ok($side; $n))) as $u
    | need(($u | map(.id) | unique | length) == ($u | length); "\($side): coverage declares one id twice")
    | $u
  end;
def side_tools($side):
  if . == null or (has("tools") | not) then {}
  else need((.tools | type) == "object"; "\($side): tools is not an object")
    | .tools | to_entries
    | map(.key as $k | .value
          | need(($k | test("^[A-Za-z0-9][A-Za-z0-9._-]*$"));
                 "\($side): tools: a name is not letters, digits, dots, underscores and dashes")
          | need(type == "object" and (.version | type) == "string" and .version != "";
                 "\($side): tool \($k): version is not a non-empty string")
          | need((.probe | type) == "array" and (.probe | length) > 0 and (.probe | all(type == "string")) and .probe[0] != "";
                 "\($side): tool \($k): probe is not a non-empty array of strings")
          | need((has("sha256") | not) or ((.sha256 | type) == "string" and (.sha256 | test("^[0-9a-f]{64}$")));
                 "\($side): tool \($k): sha256 is not 64 hex digits")
          | {key: $k, value: {version, probe}})
    | from_entries
  end;
try (
  ($d | side_units("the default branch map")) as $du
  | ($m | side_units("the tested commit map")) as $mu
  | ($du + [$mu[] | select(.id as $i | $du | all(.id != $i))]) as $units
  # The default branch pins a tool; the tested commit adds only new names.
  | (($m | side_tools("the tested commit map")) + ($d | side_tools("the default branch map"))) as $tools
  | ([$units[] | .id as $i | .tools[] | select(. as $t | $tools | has($t) | not)
      | "unit \($i) names the tool \(.), which the tools section does not pin"] | first // null) as $unpinned
  | need($unpinned == null; $unpinned)
  | (if $d != null and ($d | has("local_ci")) then ["the default branch map", $d.local_ci]
     elif $m != null and ($m | has("local_ci")) then ["the tested commit map", $m.local_ci]
     else ["the map", {}] end) as [$lside, $lc]
  | need(($lc | type) == "object"; "\($lside): local_ci is not an object")
  | need(($lc | has("env") | not) or ($lc.env | env_shape);
         "\($lside): local_ci.env is not an object of variable names to one-line strings")
  | need(($lc | has("min_free_gb") | not)
         or (($lc.min_free_gb | is_int) and $lc.min_free_gb >= 0 and $lc.min_free_gb <= 100000);
         "\($lside): local_ci.min_free_gb is not a whole number of gigabytes from 0 to 100000")
  | {declared: (($d != null and ($d | has("coverage"))) or ($m != null and ($m | has("coverage")))),
     schema: (if $d != null then $d.schema else $m.schema end),
     units: $units, tools: $tools, env: ($lc.env // {}), min_free_gb: ($lc.min_free_gb // null)}
) catch {error: (if type == "string" then . else tostring end)}
'
UNITS=$(jq -cn --argjson d "$DEFAULT_MAP" --argjson m "$MERGED_MAP" "$UNITS_JQ") \
    || { echo "local-ci: could not read the coverage units" >&2; exit 2; }
ERR=$(jq -r '.error // empty' <<<"$UNITS")
if [ -n "$ERR" ]; then
    echo "local-ci: no usable map: $ERR" >&2
    exit 2
fi
if [ "$(jq -r '.declared' <<<"$UNITS")" != true ]; then
    echo "local-ci: the map has no coverage section, on $LCI_DEFAULT_BRANCH or in the tested commit, so there is no unit to run" >&2
    exit 2
fi

# A reserved name is refused wherever a map sets it, before any unit starts:
# each one decides which programs a unit runs or where it writes.
RUN_ENV_JSON=$(jq -c '.env' <<<"$UNITS")
if NAME=$(lci_env_refused "$RUN_ENV_JSON"); then
    echo "local-ci: no usable map: local_ci.env sets $NAME, which a map may not set (PATH, HOME, TMPDIR, BASH_ENV, ENV and every name starting LD_ or DYLD_ are the runner's)" >&2
    exit 2
fi
while IFS= read -r ROW; do
    [ -n "$ROW" ] || continue
    if NAME=$(lci_env_refused "$(jq -c '.env' <<<"$ROW")"); then
        echo "local-ci: no usable map: the env of unit $(jq -r '.id' <<<"$ROW") sets $NAME, which a map may not set (PATH, HOME, TMPDIR, BASH_ENV, ENV and every name starting LD_ or DYLD_ are the runner's)" >&2
        exit 2
    fi
done < <(jq -c '.units[] | select(.env != {}) | {id, env}' <<<"$UNITS")

# The default branch's own threshold, now that it is known.
DEFAULT_MIN_FREE_GB=$(jq -r '.min_free_gb // 0' <<<"$UNITS")
if [ "$DEFAULT_MIN_FREE_GB" -gt "$MIN_FREE_GB" ]; then
    MIN_FREE_GB=$DEFAULT_MIN_FREE_GB
    lci_disk_check "$RUNS" "$MIN_FREE_GB" || exit $?
fi

UNKNOWN=$(jq -rn --argjson u "$UNITS" --arg only "$ONLY" \
    '$only | split("\n") | map(select(length > 0)) | map(select(. as $i | $u.units | all(.id != $i))) | join(", ")')
if [ -n "$UNKNOWN" ]; then
    echo "local-ci: --unit names no declared unit: $(printf '%s' "$UNKNOWN" | lci_tree_printable)" >&2
    exit 2
fi

# The paths the change touches, as a hosted path filter sees them: the tested
# commit against its merge base with the default branch, a rename counted on
# both sides.
if ! CHANGED=$(git -C "$TREE" diff --name-only --no-renames -z "$LCI_MERGE_BASE" "$LCI_COMMIT" \
        | jq -Rs 'split("\u0000") | map(select(length > 0))'); then
    echo "local-ci: could not list the paths the commit changes" >&2
    exit 2
fi

# Selection is the library's. The units become the commands of a map in the
# supervisor's schema, each unit with `paths` an entry of its own, and
# verification_map_select answers which of those the changed paths reach. A
# second call, with every unit matching, gives each unit's validated row with
# the library's defaults applied. For the units
#     {"id": "code", "run": ["ci/a.sh"], "paths": ["src/**"]}
#     {"id": "lint", "run": ["ci/b.sh"]}
# the map by path is
#     commands {"code": {"run": ["ci/a.sh"]}, "lint": {"run": ["ci/b.sh"]}}
#     entries  [{"paths": ["src/**"], "commands": ["code"]}]
# and the map of every unit has the entries
#     [{"paths": ["**"], "commands": ["code"]}, {"paths": ["**"], "commands": ["lint"]}]
# selected against the one path ".", which `**` matches. A change to
# docs/x.md reaches no entry of the first, so `lint` runs alone (it has no
# `paths`), with the row the second map gave it.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
AS_MAP_JQ='
{schema: .schema,
 commands: (.units | map({key: .id,
                          value: ({run} + (if has("timeout_secs") then {timeout_secs} else {} end)
                                        + (if has("max_procs") then {max_procs} else {} end))})
            | from_entries),
 entries: [.units[] | select($every or .paths != null) | {paths: (if $every then ["**"] else .paths end), commands: [.id]}]}
'
EVERY_MAP=$(jq -c --argjson every true "$AS_MAP_JQ" <<<"$UNITS") \
    && BY_PATH_MAP=$(jq -c --argjson every false "$AS_MAP_JQ" <<<"$UNITS") \
    || { echo "local-ci: could not read the coverage units" >&2; exit 2; }
if ! ERR=$(verification_map_validate "$EVERY_MAP"); then
    echo "local-ci: no usable map: the coverage units are refused: $ERR" >&2
    exit 2
fi
EVERY=$(verification_map_select "$EVERY_MAP" '["."]') \
    && BY_PATH=$(verification_map_select "$BY_PATH_MAP" "$CHANGED") \
    || { echo "local-ci: the selection program failed" >&2; exit 2; }

# The selected units in declaration order: those --unit named, or else every
# unit without `paths` and every unit the changed paths reach.
SELECTED=$(jq -cn --argjson u "$UNITS" --argjson every "$EVERY" --argjson by "$BY_PATH" --arg only "$ONLY" '
    ($only | split("\n") | map(select(length > 0))) as $named
    | ($by.invocations | map(.id)) as $reached
    | [$u.units[]
       | select(if ($named | length) > 0 then (.id as $i | $named | index($i) != null)
                else (.paths == null or (.id as $i | $reached | index($i) != null)) end)
       | . as $unit
       | ($every.invocations[] | select(.id == $unit.id)) as $row
       | {id: $unit.id, class: $unit.class, argv: $row.argv, timeout_secs: $row.timeout_secs, max_procs: $row.max_procs,
          tools: $unit.tools, env: $unit.env, container: $unit.container}]') \
    || { echo "local-ci: could not select the units" >&2; exit 2; }
COUNT=$(jq -r 'length' <<<"$SELECTED")

# --- the report -------------------------------------------------------------------

TOOLS=$(jq -c '.tools' <<<"$UNITS")
# The set every unit starts with, kept so each unit's own entries are laid
# over a fresh copy of it.
RUN_ENV=()
if [ "$LIST" -eq 0 ]; then
    lci_env_start "$RUN" "$PLATFORM" "$(lci_tools_dirs "$TOOLS")" "$SHARED_BUILD" || exit $?
    lci_env_overlay "$RUN_ENV_JSON"
    RUN_ENV=("${LCI_ENV[@]}")
    lci_env_print
    i=0
    while [ "$i" -lt "$COUNT" ]; do
        LCI_ENV=()
        lci_env_overlay "$(jq -c --argjson i "$i" '.[$i].env' <<<"$SELECTED")"
        if [ "${#LCI_ENV[@]}" -gt 0 ]; then
            lci_env_print " (unit $(jq -r --argjson i "$i" '.[$i].id' <<<"$SELECTED"))"
        fi
        i=$((i + 1))
    done
    echo "local-ci: env umask $LCI_ENV_MASK"
fi

echo "local-ci: commit $LCI_COMMIT ($LCI_COMMIT_FROM)"
echo "local-ci: default branch $LCI_DEFAULT_BRANCH at $LCI_DEFAULT_COMMIT, fetched from $DEFAULT_URL"
echo "local-ci: merge commit $LCI_MERGE_COMMIT"
echo "local-ci: platform $PLATFORM"

# unit_line <id> <class> <outcome> <duration or -> <reason>: prints the
# unit's line, and in a run keeps it for the record.
unit_line() {
    local dur=$4
    if [ "$LIST" -eq 0 ]; then
        jq -cn --arg id "$1" --arg class "$2" --arg outcome "$3" --arg dur "$4" --arg reason "$5" \
            '{id: $id, class: $class, outcome: $outcome,
              duration_secs: (if $dur == "-" then null else ($dur | tonumber) end),
              reason: (if $reason == "" then null else $reason end)}' >> "$RUN/units.jsonl"
    fi
    [ "$dur" = - ] || dur="${dur}s"
    if [ -n "$5" ]; then
        printf 'unit %-32s %-12s %-11s %6s  %s\n' "$1" "$2" "$3" "$dur" "$5"
    else
        printf 'unit %-32s %-12s %-11s %6s\n' "$1" "$2" "$3" "$dur"
    fi
}

PASSED=0
FAILED=0
NOT_RUN=0
NOT_COVERED=0

# not_run <shown id> <class> <reason>
not_run() {
    NOT_RUN=$((NOT_RUN + 1))
    unit_line "$1" "$2" not-run 0 "$3"
}

# run_unit <index> <shown id> <class>: runs the unit from the tested tree
# with exactly its `run` array, under its stated environment, and prints its
# line.
run_unit() {
    local i=$1 shown=$2 class=$3 limit maxp log a reason image tool e was_mask
    local argv cmd
    argv=()
    while IFS= read -r -d '' a; do argv+=("$a"); done \
        < <(jq -j --argjson i "$i" '.[$i].argv[] | (., "\u0000")' <<<"$SELECTED")
    limit=$(jq -r --argjson i "$i" '.[$i].timeout_secs' <<<"$SELECTED")
    maxp=$(jq -r --argjson i "$i" '.[$i].max_procs' <<<"$SELECTED")
    image=$(jq -r --argjson i "$i" '.[$i].container // ""' <<<"$SELECTED")
    log="$RUN/logs/$i.log"
    LCI_ENV=("${RUN_ENV[@]}")
    lci_env_overlay "$(jq -c --argjson i "$i" '.[$i].env' <<<"$SELECTED")"

    if [ -n "$image" ]; then
        # The image is the unit's whole toolchain, so nothing of this host's
        # search path or toolchain goes in with it.
        if [ -z "$RUNTIME" ]; then
            RUNTIME=$(type -P docker 2>/dev/null) || RUNTIME=$(type -P podman 2>/dev/null) || RUNTIME=""
        fi
        if [ -z "$RUNTIME" ]; then
            not_run "$shown" "$class" "needs a container ($(printf '%s' "$image" | lci_tree_printable)), and neither docker nor podman is on PATH"
            return
        fi
        CONTAINER="local-ci-${RUN##*/run.}-$i"
        # Fixed: removed on exit, never privileged, and only the run's own
        # directories mounted, so no runtime socket reaches the unit.
        cmd=("$RUNTIME" run --rm --name "$CONTAINER" --volume "$RUN:$RUN" --workdir "$TREE")
        if [ -n "$SHARED_BUILD" ]; then
            cmd+=(--volume "$SHARED_BUILD:$SHARED_BUILD")
        fi
        for e in "${LCI_ENV[@]}"; do
            case "$e" in
                PATH=*|RUSTUP_HOME=*|CARGO_HOME=*) ;;
                *) cmd+=(--env "$e") ;;
            esac
        done
        cmd+=("$image" "${argv[@]}")
    else
        while IFS= read -r tool; do
            [ -n "$tool" ] || continue
            if ! lci_tools_probe "$TOOLS" "$tool" "$RUN/tools" "$TREE" "$LCI_ENV_PATH" "${RUN_ENV[@]}"; then
                if [ -n "$LCI_TOOL_FOUND" ]; then
                    not_run "$shown" "$class" "tool $tool: pinned $LCI_TOOL_PINNED, found $LCI_TOOL_FOUND"
                else
                    not_run "$shown" "$class" "tool $tool: pinned $LCI_TOOL_PINNED, found none ($LCI_TOOL_WHY)"
                fi
                return
            fi
        done < <(jq -r --argjson i "$i" '.[$i].tools[]' <<<"$SELECTED")
        # `env` reads a first word with an equals sign as a variable and one
        # with a leading dash as an option; neither is a program it can start.
        case "${argv[0]}" in
            -*|*=*)
                not_run "$shown" "$class" "could not start: $(printf '%s' "${argv[0]}" | lci_tree_printable) is not a program name the runner can pass through env"
                return ;;
        esac
        if ! (PATH=$LCI_ENV_PATH; verification_exec_resolve "$TREE" "${argv[0]}") >/dev/null; then
            not_run "$shown" "$class" "could not start: $(printf '%s' "${argv[0]}" | lci_tree_printable) is not an executable program in the tested tree or on the unit's search path"
            return
        fi
        cmd=(/usr/bin/env -i "${LCI_ENV[@]}" "${argv[@]}")
    fi

    echo "local-ci: running $shown" >&2
    # From the tested tree, with the array as the map gives it: a script path
    # stays relative, as the hosted step writes it.
    cd "$TREE" || { echo "local-ci: the tested tree is gone" >&2; exit 2; }
    was_mask=$(umask)
    umask "$LCI_ENV_MASK"
    verification_exec "$limit" "$maxp" "$log" "${cmd[@]}"
    umask "$was_mask"
    cd / || exit 2
    if [ -n "$image" ]; then
        # Stopping the runtime's client doesn't stop the container.
        if [ "$VL_TIMED_OUT" = true ] || [ "$VL_RUNAWAY" = true ]; then
            container_stop
        fi
        CONTAINER=""
    fi
    if [ "$VL_TIMED_OUT" = true ]; then
        reason="timed out after ${limit}s"
    elif [ "$VL_RUNAWAY" = true ]; then
        reason="stopped: more than $maxp processes"
    elif [ "$VL_STATUS" -ne 0 ]; then
        reason="exit status $VL_STATUS"
    else
        PASSED=$((PASSED + 1))
        unit_line "$shown" "$class" passed "$VL_DURATION_SECS" ""
        return
    fi
    FAILED=$((FAILED + 1))
    unit_line "$shown" "$class" failed "$VL_DURATION_SECS" "$reason"
    {
        echo "--- $shown: the last $FAILED_LOG_LINES lines of its output"
        tail -n "$FAILED_LOG_LINES" "$log"
        echo "--- $shown: end of output"
    } >&2
}

# not_covered <shown id> <class> <reason>
not_covered() {
    NOT_COVERED=$((NOT_COVERED + 1))
    unit_line "$1" "$2" not-covered - "$3"
}

if [ "$COUNT" -eq 0 ]; then
    echo "local-ci: no unit is selected for this change"
fi

i=0
while [ "$i" -lt "$COUNT" ]; do
    ID=$(jq -r --argjson i "$i" '.[$i].id' <<<"$SELECTED")
    CLASS=$(jq -r --argjson i "$i" '.[$i].class' <<<"$SELECTED")
    case "$CLASS" in
        neutral)
            if [ "$LIST" -eq 1 ]; then unit_line "$ID" "$CLASS" covered - ""
            else run_unit "$i" "$ID" "$CLASS"; fi
            ;;
        per-platform)
            # Two legs: this platform's runs here, and the other's is covered
            # only by a run there.
            if [ "$LIST" -eq 1 ]; then unit_line "$ID@$PLATFORM" "$CLASS" covered - ""
            else run_unit "$i" "$ID@$PLATFORM" "$CLASS"; fi
            not_covered "$ID@$OTHER_PLATFORM" "$CLASS" "the $OTHER_PLATFORM leg is covered only by a run on $OTHER_PLATFORM"
            ;;
        *)
            if [ "$PLATFORM" = linux ]; then
                if [ "$LIST" -eq 1 ]; then unit_line "$ID" "$CLASS" covered - ""
                else run_unit "$i" "$ID" "$CLASS"; fi
            else
                not_covered "$ID" "$CLASS" "a linux-bound unit is covered only by a run on Linux"
            fi
            ;;
    esac
    i=$((i + 1))
done

if [ "$LIST" -eq 1 ]; then
    exit 0
fi

if [ "$FAILED" -gt 0 ]; then
    RC=1
elif [ "$NOT_RUN" -gt 0 ]; then
    RC=13
else
    RC=0
fi
TOTAL=$(($(date +%s) - START))

# The record: what was tested and how each unit ended, and none of what a
# unit printed.
RECORD="$RECORDS_DIR/$(date -u +%Y%m%dT%H%M%SZ)-$(printf '%.12s' "$LCI_COMMIT")-$$.json"
ENV_NAMES=$(for e in "${RUN_ENV[@]}"; do printf '%s\n' "${e%%=*}"; done)
if ! TOOLS_FOUND=$(lci_tools_found "$RUN/tools") \
    || ! (umask 077 && jq -n \
        --arg started "$STARTED_AT" --arg commit "$LCI_COMMIT" --arg pushed "$LCI_PUSHED" \
        --arg default_branch "$LCI_DEFAULT_BRANCH" --arg default_commit "$LCI_DEFAULT_COMMIT" \
        --arg merge_commit "$LCI_MERGE_COMMIT" --arg platform "$PLATFORM" \
        --arg env_names "$ENV_NAMES" --argjson tools "$TOOLS_FOUND" --slurpfile units "$RUN/units.jsonl" \
        --arg shared "$SHARED_BUILD" --argjson exit_code "$RC" --argjson total "$TOTAL" \
        '{schema: "shirabe-local-ci-record/v1",
          started_at: $started,
          commit: $commit,
          commit_pushed: ($pushed == "true"),
          default_branch: $default_branch,
          default_commit: $default_commit,
          merge_commit: $merge_commit,
          platform: $platform,
          env_names: ($env_names | split("\n") | map(select(length > 0))),
          tools: $tools,
          units: $units,
          shared_build: {used: ($shared != ""), path: (if $shared == "" then null else $shared end)},
          exit_code: $exit_code,
          total_secs: $total}' > "$RECORD"); then
    echo "local-ci: could not write the run's record under $RECORDS_DIR" >&2
    exit 2
fi

if [ -n "$SHARED_BUILD" ]; then
    echo "local-ci: shared build output: used, at $SHARED_BUILD"
else
    echo "local-ci: shared build output: none used"
fi
echo "local-ci: record $RECORD"
echo "local-ci: $PASSED passed, $FAILED failed, $NOT_RUN not run, $NOT_COVERED not covered on $PLATFORM"
echo "local-ci: total wall time ${TOTAL}s"

exit "$RC"
