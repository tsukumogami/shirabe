#!/usr/bin/env bash
#
# check-bash-floor.sh - run a shell suite against the bash 3.2 floor
#
# The scripts under skills/ and scripts/ target bash 3.2, because that is what
# macOS ships as /bin/bash and always will. This runs a named suite on that
# floor so a portability regression is caught before a push rather than by CI,
# or by main.
#
# The failure mode this exists for is silent. Given IFS=$'\001' and the record
# "1\001foo\001bar", bash 3.2's `read` does not split it: the whole record
# lands in the first variable and the rest come back empty. No error, no
# diagnostic, and the next thing that breaks is three functions away.
# scripts/bash-floor-canary.sh is that case, kept as a fixture.
#
# Usage:
#   scripts/check-bash-floor.sh [options] <suite>...
#   scripts/check-bash-floor.sh --list
#
# Options:
#   --backend docker|system|auto   how to reach a bash 3.2 (default: auto)
#   --list                         list the suites and what each one runs
#   --suites                       the CI suite names, one per line
#   --scripts <suite>              that suite's scripts, one per line
#   --require-rootless             docker backend: refuse a rootful daemon
#   -h, --help                     this message
#
# Backends:
#   system   /bin/bash is already 3.2 (macOS). Runs the suite directly, with a
#            shim directory ahead of PATH so a nested `bash` stays on the floor.
#   docker   builds a bash:3.2 image carrying the tools the suites shell out to
#            and runs the suite inside it. Every bash in that container is 3.2.
#   auto     system when /bin/bash is 3.2, otherwise docker.
#
# The docker backend's container:
#   - sees the checkout read-only, at the same path it has on the host, so a
#     suite cannot change a file in it; suites write under the container's
#     /tmp, and HOME is a tmpfs.
#   - resolves a linked worktree: the git directories its .git file points to
#     are mounted read-only at their host paths too. A .git file whose git
#     directory the host cannot resolve is refused before anything runs.
#   - runs on whatever daemon docker reaches (DOCKER_HOST's choice). On a
#     rootless daemon the container's root is the invoking user. On a rootful
#     one the container runs as --user "$(id -u):$(id -g)", which with the
#     read-only mount keeps a suite from changing the checkout; a notice
#     recommends a rootless daemon, which also keeps the daemon's own work
#     off the host's root. --require-rootless refuses a rootful daemon, for
#     hosts that allow only rootless containers. CI's hosted runners have a
#     rootful daemon, so CI exercises the --user path; a rootless host
#     exercises the other.
#   - has GNU coreutils, grep, sed, findutils, gawk, diffutils and procps next
#     to bash 3.2, so its userland matches a Linux host's. It still does not
#     match macOS, whose tools are BSD: a GNU-only flag passes here and fails
#     there, which only the system backend on macOS catches.
#   - ends with the run: each harness's container has a name of its own, and a
#     run stopped by INT, TERM or HUP ends that one, and no other, before it
#     exits by the same signal. When docker can't end it, or doesn't answer in
#     10 seconds, the run says so with the container's name and exits anyway.
#     Nothing ends it after a KILL, which no script can catch.
#
# Slicing:
#   With SUITE_SLICE=i/n set (a CI matrix job), a suite runs only slice i of
#   its list's harnesses, chosen by scripts/lib/suite-slice.sh; the n slices
#   together run every harness once, and the "ran X of Y listed" line counts
#   the slice and names it. The selector balances the slices on the list's
#   `cost: <script> <seconds>` lines, then on the rows of the file
#   SUITE_SLICE_COSTS names for scripts the list gives no cost. The harnesses
#   of a sliced list run with SUITE_SLICE and SUITE_SLICE_COSTS unset, so
#   nothing is sliced twice. A list carrying `slice: pass` is not sliced: every
#   harness runs and keeps both variables, for a harness that slices its own
#   work.
#
# Environment:
#   SUITE_SLICE                     i/n: run slice i of n (see Slicing)
#   SUITE_SLICE_COSTS               a cost table for the slices (see Slicing)
#   GITHUB_STEP_SUMMARY             a CI step's summary file: when set, the run
#                                   ends by appending the table every suite
#                                   runner writes (scripts/lib/suite-run.sh),
#                                   one row per harness with its result
#                                   (passed, failed, self-skipped,
#                                   self-skipped (declared), or not run),
#                                   seconds and DISABLED count.
#                                   No harness sees the variable. A run of
#                                   more than one suite adds a table of the
#                                   suites, one row each with its result.
#   GITHUB_ACTIONS                  true under GitHub Actions: a run with a
#                                   failed suite also gets one error
#                                   annotation, titled "bash 3.2 floor: failed
#                                   suites", naming them
#   SHIRABE_FLOOR_IMAGE             override the container image tag that gets
#                                   built
#   SHIRABE_BIN                     a shirabe binary to inject instead of
#                                   building one (docker backend only; must be
#                                   static/musl)
#   SHIRABE_FLOOR_REQUIRE_ROOTLESS  any value but empty or 0 is the same as
#                                   --require-rootless (docker backend only)
#
# A harness that skips itself (scripts/lib/suite-skip.sh: exit 87 after a
# `SUITE-SKIPPED: <reason>` line) reads self-skipped. Its scope in
# scripts/ci/declared-skips.tsv is its list's path,
# scripts/bash-floor/<suite>.list: a declared skip reads
# `self-skipped (declared)`, and with CI set and not empty an undeclared one
# fails the suite. Each harness's stderr is merged into its output.
#
# A harness that reaches the real gh fails, whatever it exits with, and the
# report names the call (scripts/lib/suite-run.sh, "The gh guard"): on either
# backend it starts with the GitHub tokens unset and a `gh` first on PATH that
# records and refuses. Without that library there is no guard, and the run says
# so.
#
# Exit codes:
#   0 - the suite passed on the floor
#   1 - the suite failed on the floor
#   2 - usage error, a malformed row of scripts/ci/declared-skips.tsv, or the
#       floor could not be reached

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# A CI step's summary file (see Environment). Taken and unset so no harness
# that drives a runner of its own writes into this step's summary.
STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-}"
unset GITHUB_STEP_SUMMARY
# Rows for that table, `<suite>: <script><TAB><result><TAB><seconds><TAB><disabled><TAB><reason>`; made on
# the first harness when a summary was asked for.
SUMMARY_ROWS=""

FLOOR_IMAGE="${SHIRABE_FLOOR_IMAGE:-shirabe-bash-floor:3.2}"
BASE_IMAGE="bash:3.2"

# Mount points inside the container. The checkout is mounted at $REPO_ROOT,
# its own host path, and must stay there: the gitdir link in a linked
# worktree's .git file only resolves at that path. /floor holds what the floor
# run injects and the checkout must not see; HOME is a tmpfs, since the
# checkout is read-only and on a rootful daemon the container user has no home
# of its own.
INJECT_DIR=/floor
FLOOR_HOME=/home/floor

BACKEND=auto
# A policy switch fails closed: anything but empty or 0 turns it on.
case "${SHIRABE_FLOOR_REQUIRE_ROOTLESS:-0}" in
    ""|0) REQUIRE_ROOTLESS=0 ;;
    *)    REQUIRE_ROOTLESS=1 ;;
esac
# Set by check_docker_daemon: 1 when the daemon is rootless, 0 when rootful.
DAEMON_ROOTLESS=""
TMP_DIRS=""
# The name of the container a harness is running in, empty between containers,
# and the temp directory run_in_container uses for it.
FLOOR_CONTAINER=""
FLOOR_CONTAINER_DIR=""

cleanup() {
    local d
    # `$!` is this container's docker client: run_in_container starts nothing
    # after it but, once it has gone, the calls that end the container. Before
    # docker starts it is tee, which on_stop would end anyway.
    [ -z "$FLOOR_CONTAINER" ] || end_container "$!"
    FLOOR_CONTAINER=""
    for d in $TMP_DIRS; do
        [ -n "$d" ] && rm -rf "$d"
    done
}
trap cleanup EXIT

die() {
    echo "check-bash-floor: $*" >&2
    exit 2
}

# Sets MKTEMP_RESULT rather than echoing it. A command substitution runs in a
# subshell, so a function that echoes its result cannot also register the
# directory for cleanup, or exit the script when something goes wrong - both
# would be swallowed with the subshell.
MKTEMP_RESULT=""
mktempdir() {
    MKTEMP_RESULT=$(mktemp -d) || die "could not create a temporary directory"
    TMP_DIRS="$TMP_DIRS $MKTEMP_RESULT"
}

# -- Suite registry -----------------------------------------------------------
#
# One list per shell suite CI runs, scripts/bash-floor/<suite>.list, naming
# the same scripts the workflow runs so the local check and the CI check cannot
# drift apart. A list is one entry per line: `workflow: <path>`, the workflow
# whose macOS leg runs the suite; `needs: shirabe` when the suite runs the
# shirabe binary; `cost: <script> <seconds>`, a script's cost for slicing;
# `slice: pass`, when the list's harnesses slice their own work (see Slicing
# above); a `#` comment; or a script's path from the repository root.
# Any other line is an error check-bash-floor_test.sh reports, rather than a
# script the floor silently never runs. The lists live outside this script so
# that adding a script to a suite edits only that suite's list, and each
# workflow's path filter names its own list, which the test also checks: a
# change to one list re-runs one floor, not all of them (shirabe#907).
#
# Exemptions - shell that CI runs and this deliberately does not floor-check:
#
#   scripts/run-evals.sh (run-evals.yml)
#       Parses its arguments and hands the selection to
#       scripts/lib/script-cases.py, or a --withhold run to the ablation
#       harness. It runs from the maintainer's /shirabe:release session,
#       through scripts/release-eval-check.sh as declared in
#       .claude/shirabe-extensions/release.md, and on workflow_dispatch. Its
#       own suite runs it under /bin/bash, so it holds to bash 3.2, but no
#       skill runs it on an adopter's machine, so it stays off the floor.
#   scripts/run-evals_test.sh, scripts/run-evals/fixtures/ (build-and-test.yml)
#       The runner's own suite, run offline on ubuntu runners with a failing
#       stub claude first on PATH, which shows no run starts one. It tests an
#       operator tool, so it stays off the floor with the runner.
#   scripts/ablation/ (build-and-test.yml and ci-static.yml)
#       The runner's ablation mode and its checks: an operator tool that
#       starts model sessions, plus repository lint over pull requests. No
#       skill invokes any of it, so it stays off the floor with the runner.
#   .release/set-version.sh, .release/post-release.sh (release.yml,
#   finalize-release.yml)
#       Release automation. Runs only on ubuntu runners, from a workflow,
#       against a checkout it mutates. Not shipped to adopters.
#   scripts/release-workflow-inputs_test.sh, scripts/release-named-commit_test.sh
#   (ci-static.yml)
#       Runs the step scripts of release.yml and finalize-release.yml, which
#       only ever run under an ubuntu runner's bash, so it runs them there.
#   scripts/check-evals-exist.sh, scripts/check-no-duplicate-rule-list.sh,
#   scripts/check-no-fixture-design-leak.sh, scripts/check-sentinel.sh,
#   scripts/check-macos-floor-legs.sh, scripts/check-macos-floor-legs_test.sh
#   (ci-static.yml)
#       Repository lint over this repository's own tree, on ubuntu runners
#       only. None of them belongs to a skill, so none reaches a macOS
#       /bin/bash. Three also shell out to python3, so a floor run would
#       mostly exercise that rather than bash.
#   scripts/cancel-closed-pr-runs.sh (cancel-closed-pr-macos-runs.yml),
#   scripts/cancel-closed-pr-runs_test.sh (ci-static.yml)
#       CI automation that cancels a closed pull request's floor runs through
#       gh, on ubuntu runners only. No skill invokes it, so it never reaches
#       a macOS /bin/bash.
#   scripts/macos-floor-watchdog.sh (macos-floor-watchdog.yml),
#   scripts/macos-floor-watchdog_test.sh (ci-static.yml)
#       CI automation that flags and replaces a missing daily floor run
#       through gh, on ubuntu runners only. No skill invokes it, so it never
#       reaches a macOS /bin/bash.
#   scripts/check-koto-release.sh (check-koto-entry-floor.yml)
#       The decider check on the koto minimum. It runs for real only on the
#       ubuntu runner that installs exactly that release, and no skill invokes
#       it, so it never reaches a macOS /bin/bash on a user's machine. Its
#       test, scripts/check-koto-release_test.sh, drives it against a stand-in
#       koto in the koto-open suite, wherever yq is present.
#
# Backend limit, not an exemption: the `preflight` suite fails one case on the
# docker backend for a non-bash reason (the image has no koto, gh or shirabe,
# so the shipped declarations are not silent there, as they are on a
# provisioned host), so `all` on Linux reports it red; its floor run is the
# macOS leg, on the system backend.

FLOOR_DIR="$SCRIPT_DIR/bash-floor"

# The suites: one per scripts/bash-floor/<suite>.list, in name order.
# Empty, not an exit under set -e, when the directory is missing: the canary
# runs without it, and need_suites refuses a use of the whole registry.
SUITES=$(cd "$FLOOR_DIR" 2>/dev/null && for f in *.list; do [ -f "$f" ] && echo "${f%.list}"; done | LC_ALL=C sort | tr '\n' ' ') || SUITES=""
# need_suites: refuse a use of the whole registry when it reads as empty (a
# checkout without scripts/bash-floor/). The canary needs no list.
need_suites() {
    [ -n "$SUITES" ] || die "no suite lists under $FLOOR_DIR"
}

# suite_list <suite>: the suite's list file, or exit 1 when there is none. A
# name is a list's name only when it is a plain word, so a suite argument can
# never reach a path outside the directory.
suite_list() {
    case "$1" in
        ''|*[!a-z0-9-]*) return 1 ;;
    esac
    [ -f "$FLOOR_DIR/$1.list" ] || return 1
    echo "$FLOOR_DIR/$1.list"
}

suite_scripts() {
    local list
    if [ "$1" = canary ]; then
        # Not a suite: the #283 regression kept as a fixture. It is expected
        # to FAIL on the floor and to pass under bash 4+, which is what
        # check-bash-floor_test.sh asserts. Listing it here runs the self-test
        # through the same code path as a real suite.
        echo "scripts/bash-floor-canary.sh"
        return 0
    fi
    list=$(suite_list "$1") || return 1
    sed -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*workflow:/d' -e '/^[[:space:]]*needs:/d' \
        -e '/^[[:space:]]*cost:/d' -e '/^[[:space:]]*slice:/d' \
        -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$list"
}

# suite_cost_rows <suite>: the list's `cost: <script> <seconds>` lines as the
# selector's cost rows, `cost<TAB><script file name><TAB><seconds>`. A line
# with no seconds, or a value that is not a whole number, is passed on as it
# stands for the selector to refuse.
suite_cost_rows() {
    local list
    list=$(suite_list "$1") || return 0
    awk '$1 == "cost:" { n = split($2, p, "/"); printf "cost\t%s\t%s\n", p[n], $3 }' "$list"
}

# A list whose harnesses slice their own work says so with `slice: pass`.
suite_slice_pass() {
    local list
    list=$(suite_list "$1") || return 1
    grep -Eq '^[[:space:]]*slice:[[:space:]]*pass[[:space:]]*$' "$list"
}

# Whether this run slices the suite's harness list: SUITE_SLICE is set and the
# list doesn't pass it through.
suite_is_sliced() {
    [ -n "${SUITE_SLICE:-}" ] || return 1
    ! suite_slice_pass "$1"
}

# slice_scripts <suite> <scripts> <costs file>: prints this run's slice of the
# scripts. The selector reads the list's cost rows first and
# SUITE_SLICE_COSTS's after them, both written to <costs file>, so a list's
# own cost wins. Returns the selector's status when it refuses. The caller
# makes the costs file's directory: this runs in a command substitution,
# where mktempdir couldn't register it for cleanup.
slice_scripts() {
    local suite="$1" scripts="$2" costs="$3"
    suite_cost_rows "$suite" >"$costs"
    if [ -n "${SUITE_SLICE_COSTS:-}" ]; then
        if [ ! -r "$SUITE_SLICE_COSTS" ] || [ -d "$SUITE_SLICE_COSTS" ]; then
            echo "check-bash-floor: SUITE_SLICE_COSTS=$SUITE_SLICE_COSTS is not a readable file" >&2
            return 2
        fi
        cat "$SUITE_SLICE_COSTS" >>"$costs"
    fi
    printf '%s\n' "$scripts" | SUITE_SLICE_COSTS="$costs" bash "$SCRIPT_DIR/lib/suite-slice.sh" "check-bash-floor.sh $suite"
}

suite_workflow() {
    local list
    if [ "$1" = canary ]; then
        echo "(fixture, not a CI suite)"
        return 0
    fi
    list=$(suite_list "$1") || return 0
    awk 'sub(/^[[:space:]]*workflow:[[:space:]]*/, "") { sub(/[[:space:]]*$/, ""); print; exit }' "$list"
}

# A suite whose harnesses run `shirabe` for real rather than emulating it says
# so in its list with `needs: shirabe`, and a floor run hands it a binary the
# floor container can execute.
suite_needs_shirabe() {
    local list
    list=$(suite_list "$1") || return 1
    grep -Eq '^[[:space:]]*needs:[[:space:]]*shirabe[[:space:]]*$' "$list"
}

# The library shared with the other suite runners (scripts/lib/suite-run.sh):
# the verdict on a harness that skipped itself, the declared skips, the
# DISABLED count and the table's writer. This script keeps its own loop, since
# a harness runs in a container or under /bin/bash with its output streamed.
# Without the library the floor still runs, judging each harness on its exit
# status alone, so a harness that skipped itself reads failed; the step
# summary then gets no table, and says so.
FLOOR_LIB=0
if [ -f "$SCRIPT_DIR/lib/suite-run.sh" ]; then
    # shellcheck source=scripts/lib/suite-run.sh
    . "$SCRIPT_DIR/lib/suite-run.sh"
    FLOOR_LIB=1
    SUITE_RUN_LABEL=check-bash-floor
fi

# summary_row <name> <result> <seconds> [<disabled> [<reason>]]: one row for
# the step summary's table, when one was asked for.
summary_row() {
    [ -n "$STEP_SUMMARY" ] || return 0
    if [ -z "$SUMMARY_ROWS" ]; then
        if [ "$FLOOR_LIB" != 1 ]; then
            echo "check-bash-floor: no $SCRIPT_DIR/lib/suite-run.sh; the step summary gets no table" >&2
            STEP_SUMMARY=""
            return 0
        fi
        mktempdir
        SUMMARY_ROWS="$MKTEMP_RESULT/rows.tsv"
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "${4:-}" "$(printf '%s' "${5:-}" | tr '\t' ' ')" >> "$SUMMARY_ROWS"
}

# harness_verdict <suite> <script> <rc> <log>: how one harness ended, as
# HV_RESULT (passed, failed, self-skipped or `self-skipped (declared)`),
# HV_FAIL (1 when it fails the suite: a failure, or a skip CI fails),
# HV_REASON (a skip's reason) and HV_DISABLED (its DISABLED count). A skip's
# scope is the suite's list path, scripts/bash-floor/<suite>.list; the canary
# has no list and so no declarations.
harness_verdict() {
    local suite=$1 script=$2 rc=$3 log=$4 scope="" why drc=0
    HV_RESULT=failed HV_FAIL=1 HV_REASON="" HV_DISABLED=0
    if [ "$FLOOR_LIB" != 1 ]; then
        [ "$rc" != 0 ] || { HV_RESULT=passed; HV_FAIL=0; }
        return 0
    fi
    HV_DISABLED=$(suite_run_disabled "$log" | awk 'END { print NR }')
    suite_run_disabled "$log" | while IFS='	' read -r id ref; do
        echo "check-bash-floor: $suite: $script: disabled $(suite_run_clean "$id") ($(suite_run_clean "$ref"))"
    done
    suite_skip_verdict "$rc" "$log"
    case "$SUITE_SKIP_RESULT" in
        passed) HV_RESULT=passed; HV_FAIL=0; return 0 ;;
        failed)
            [ "$rc" != "$SUITE_SKIP_CODE" ] \
                || echo "check-bash-floor: $suite: $script exited $SUITE_SKIP_CODE with no SUITE-SKIPPED: line"
            return 0
            ;;
    esac
    HV_REASON=$SUITE_SKIP_REASON
    why=$(suite_run_clean "$HV_REASON")
    [ "$suite" = canary ] || scope="scripts/bash-floor/$suite.list"
    suite_run_skip_decide "$scope" "$script" "$HV_REASON" || drc=$?
    [ "$drc" = 0 ] || return 0
    case "$SR_DECIDE" in
        declared)
            HV_RESULT="self-skipped (declared)" HV_FAIL=0
            echo "check-bash-floor: $suite: $script: self-skipped (declared): $why"
            ;;
        fail)
            HV_RESULT=self-skipped
            echo "check-bash-floor: $suite: $script skipped itself, CI is set, and no row of scripts/ci/declared-skips.tsv declares it${scope:+ for $scope}"
            suite_run_route_line "check-bash-floor: $suite" "$scope" "$script"
            echo "::error title=bash 3.2 floor: $suite: $script::$script skipped itself under CI with no declaration: ${why//%/%25}"
            ;;
        *)
            HV_RESULT=self-skipped HV_FAIL=0
            echo "check-bash-floor: $suite: $script skipped itself (reported, not failed: CI is unset or empty): $why"
            ;;
    esac
}

# make_floor_gh: the gh guard's recorder for one suite's harnesses, in
# FLOOR_GH_DIR, a directory of the host's that the docker backend mounts
# writable. The backend puts it first on the harnesses' PATH; run_harnesses
# empties its record before each harness and reads it after. Empty, with a line
# saying so, without the library.
FLOOR_GH_DIR=""
make_floor_gh() {
    FLOOR_GH_DIR=""
    if [ "$FLOOR_LIB" != 1 ]; then
        echo "check-bash-floor: no $SCRIPT_DIR/lib/suite-run.sh, so no gh guard: a harness that reaches the real gh goes unreported" >&2
        return 0
    fi
    mktempdir
    suite_run_gh_recorder "$MKTEMP_RESULT/gh" || die "could not make the gh guard's recorder"
    FLOOR_GH_DIR="$MKTEMP_RESULT/gh"
}

# run_harnesses <suite> <label> <command>...: runs each of the suite's
# harnesses as `<command>... <script>`, one `--- bash 3.2 (<label>): <script>`
# line before each, and returns 1 if any of them failed.
#
# A harness gets /dev/null for stdin and never sees fd 3, which carries the
# list. When the list was the loop's stdin, every harness inherited it, and
# one that read stdin, even through a command it ran, swallowed the rest:
# the loop ended and the suite passed having run only the harnesses before it
# (shirabe#962; the execute suite's macOS leg ran 1 of its harnesses that
# way). The count check is the backstop for any path to the list this leaves
# open: a suite that starts fewer harnesses than it lists fails, naming the
# ones that never ran.
#
# Under a slice (see Slicing) the listed count is the slice's, the count line
# names the slice and the list's full length, and each harness runs with
# SUITE_SLICE and SUITE_SLICE_COSTS unset.
#
# Under the label docker, <command>... is what follows `docker run`, and
# run_in_container starts it.
run_harnesses() {
    local suite="$1" label="$2"
    shift 2
    local scripts script listed ran=0 status=0 sliced=0 total="" rc started log ran_ids="" stale

    scripts=$(suite_scripts "$suite") || return 1
    if suite_is_sliced "$suite"; then
        sliced=1
        total=$(printf '%s\n' "$scripts" | grep -c .) || total=0
        rc=0
        mktempdir
        scripts=$(slice_scripts "$suite" "$scripts" "$MKTEMP_RESULT/costs.tsv") || rc=$?
        if [ "$rc" -ne 0 ]; then
            echo "check-bash-floor: $suite: cannot take slice $SUITE_SLICE of its list" >&2
            return 1
        fi
    fi
    listed=$(printf '%s\n' "$scripts" | grep -c .) || listed=0
    mktempdir
    log="$MKTEMP_RESULT/harness.log"
    while read -r script <&3; do
        [ -n "$script" ] || continue
        ran=$((ran + 1))
        echo "--- bash 3.2 ($label): $script"
        started=$SECONDS
        # The output still streams, stderr merged into it, and a copy is kept
        # for the verdict: a harness that skipped itself says why in it.
        rc=0
        [ -z "$FLOOR_GH_DIR" ] || : > "$FLOOR_GH_DIR/calls"
        if [ "$label" = docker ]; then
            run_in_container "$log" "$ran" "$@" "$script" || rc=$?
        elif [ "$sliced" = 1 ]; then
            (unset SUITE_SLICE SUITE_SLICE_COSTS; "$@" "$script" </dev/null 3<&- 2>&1) | tee "$log" || rc=$?
        else
            "$@" "$script" </dev/null 3<&- 2>&1 | tee "$log" || rc=$?
        fi
        harness_verdict "$suite" "$script" "$rc" "$log"
        if [ -n "$FLOOR_GH_DIR" ] && [ -s "$FLOOR_GH_DIR/calls" ]; then
            HV_RESULT=failed HV_FAIL=1 HV_REASON=""
            echo "check-bash-floor: $suite: $script exited $rc and reached the real gh; give it a stand-in (the gh guard, scripts/lib/suite-run.sh):"
            suite_run_gh_calls "$FLOOR_GH_DIR" | sed 's/^/    /'
        fi
        [ "$HV_FAIL" = 0 ] || status=1
        case "$HV_RESULT" in
            passed|failed) ran_ids="$ran_ids$script
" ;;
        esac
        summary_row "$suite: $script" "$HV_RESULT" "$((SECONDS - started))" "$HV_DISABLED" "$HV_REASON"
    done 3<<EOF
$scripts
EOF
    # A declaration for this list whose harness ran and didn't skip itself is
    # stale: said, never failed.
    if [ "$FLOOR_LIB" = 1 ] && [ "$suite" != canary ]; then
        stale=$(suite_run_stale_lines "scripts/bash-floor/$suite.list" "$ran_ids")
        if [ -n "$stale" ]; then
            printf 'check-bash-floor: %s\n' "$stale"
            SR_STALE="$SR_STALE${SR_STALE:+
}$stale"
        fi
    fi

    if [ "$sliced" = 1 ]; then
        echo "check-bash-floor: $suite: ran $ran of $listed listed harnesses (slice $SUITE_SLICE of $total)"
    else
        echo "check-bash-floor: $suite: ran $ran of $listed listed harnesses"
    fi
    if [ "$ran" -ne "$listed" ]; then
        echo "check-bash-floor: $suite: never ran:" \
            $(printf '%s\n' "$scripts" | grep . | sed -n "$((ran + 1)),\$p") >&2
        for script in $(printf '%s\n' "$scripts" | grep . | sed -n "$((ran + 1)),\$p"); do
            summary_row "$suite: $script" "not run" ""
        done
        status=1
    fi
    return $status
}

list_suites() {
    local suite script
    echo "Suites (scripts/check-bash-floor.sh <suite>):"
    echo ""
    for suite in $SUITES; do
        echo "  $suite"
        echo "    from $(suite_workflow "$suite")"
        while read -r script; do
            [ -n "$script" ] && echo "      $script"
        done <<EOF
$(suite_scripts "$suite")
EOF
        echo ""
    done
    echo "  all"
    echo "    every suite above, in order"
    echo ""
    echo "  canary"
    echo "    scripts/bash-floor-canary.sh - the #283 regression as a fixture."
    echo "    Expected to FAIL on the floor and to pass under bash 4+."
}

# -- musl shirabe -------------------------------------------------------------

musl_triple() {
    case "$(uname -m)" in
        x86_64|amd64) echo "x86_64-unknown-linux-musl" ;;
        aarch64|arm64) echo "aarch64-unknown-linux-musl" ;;
        *) return 1 ;;
    esac
}

# The floor image is musl-based and a locally built shirabe is glibc-linked, so
# the host binary cannot execute inside it. Build a static musl one, found where
# cargo put it (scripts/lib/tree-shirabe.sh); cargo reuses one that is current.
#
# Sets SHIRABE_FLOOR_BIN. Not being able to produce a binary is an exit 2 - the
# floor was never reached - and must not be reported as the suite failing on
# the floor, which is what echoing the path through a command substitution
# would have made of it.
SHIRABE_FLOOR_BIN=""
resolve_shirabe_bin() {
    local triple

    if [ -n "${SHIRABE_BIN:-}" ]; then
        [ -x "$SHIRABE_BIN" ] || die "SHIRABE_BIN is set but not executable: $SHIRABE_BIN"
        # Absolute, because it becomes a --mount source.
        SHIRABE_FLOOR_BIN="$(CDPATH= cd "$(dirname "$SHIRABE_BIN")" && pwd)/$(basename "$SHIRABE_BIN")"
        return 0
    fi

    triple=$(musl_triple) || die "no musl target known for $(uname -m); build a static shirabe yourself and pass it in SHIRABE_BIN"
    # shellcheck source=scripts/lib/tree-shirabe.sh
    . "$SCRIPT_DIR/lib/tree-shirabe.sh" || die "cannot source $SCRIPT_DIR/lib/tree-shirabe.sh"
    echo "check-bash-floor: building a static shirabe for the floor container, unless its build is current" >&2
    echo "check-bash-floor: cargo build --release --locked --target $triple -p shirabe" >&2
    if ! tree_shirabe "$REPO_ROOT" "$triple"; then
        echo "" >&2
        echo "check-bash-floor: no static shirabe: $TREE_SHIRABE_WHY" >&2
        echo "check-bash-floor: that build is how the plan and execute harnesses get a" >&2
        echo "  binary the musl floor container can run. If the target is missing:" >&2
        echo "" >&2
        echo "    rustup target add $triple" >&2
        echo "" >&2
        echo "  Or pass one in directly: SHIRABE_BIN=/path/to/static/shirabe" >&2
        exit 2
    fi
    SHIRABE_FLOOR_BIN="$TREE_SHIRABE_BIN"
}

# -- docker backend -----------------------------------------------------------

# The base image ships bash 3.2, busybox, and nothing else. jq, git and python3
# are what the suites shell out to; without them a floor run reports
# missing-tool failures that have nothing to do with the bash version.
#
# The GNU packages replace busybox's applets of the same names. No host shirabe
# supports has a busybox userland, so without them a suite using a GNU or BSD
# flag (grep --include, ps -o pgid=) fails here for a reason that says nothing
# about bash 3.2. They go on top of bash:3.2 rather than a rebase onto a glibc
# distribution: that image is the maintained bash 3.2 build, it is Alpine
# only, and the static musl shirabe the plan and execute suites need already
# runs on it. The base image keeps its bash in /usr/local/bin only, while
# every supported host has a /bin/bash that a #!/bin/bash stub or a
# PATH=/usr/bin:/bin run relies on, so the 3.2 binary is linked there too.
# None of the packages pulls in Alpine's own bash, and the last step
# fails the build if any bash on PATH is not 3.2, since a floor image that
# quietly carried a newer one would pass everything.
#
# yq is the mikefarah v4 release binary, the same version
# .github/actions/setup-suites pins, checked against the SHA-256 that
# release's checksums file records.
# Alpine's own package is not used: its name and version move with the base
# image, and the decider-declarations check needs mikefarah's v4 syntax.
FLOOR_YQ_VERSION="v4.47.1"
FLOOR_YQ_SHA256_AMD64="0fb28c6680193c41b364193d0c0fc4a03177aecde51cfc04d506b1517158c2fb"
FLOOR_YQ_SHA256_ARM64="b7f7c991abe262b0c6f96bbcb362f8b35429cefd59c8b4c2daa4811f1e9df599"

FLOOR_PACKAGES="jq git python3 coreutils grep sed findutils gawk diffutils procps-ng"

# The floor runs whatever test code the branch under check carries. On a
# rootful daemon everything the daemon does for a container - creating a
# missing mount point, writing through a mount, the container's own root - is
# done as the host's root, which is how #413's root-owned files got into a
# checkout. The read-only mount and --user close the paths #413 names, so a
# rootful daemon, the one stock Docker installs and CI's hosted runners have,
# is used by default. A rootless daemon closes the class, since nothing it does
# can reach past the invoking user, so a rootful run recommends it, and
# --require-rootless turns the recommendation into a refusal on hosts whose
# rule is rootless containers only.
#
# Which daemon is reached is DOCKER_HOST's (or the docker context's) choice,
# not this script's.
check_docker_daemon() {
    local opts
    command -v docker >/dev/null 2>&1 || die "docker is required for the docker backend (on macOS use --backend system: /bin/bash is already 3.2)"
    opts=$(docker info --format '{{json .SecurityOptions}}' 2>/dev/null) \
        || die "cannot reach a docker daemon (DOCKER_HOST=${DOCKER_HOST:-unset})"
    case "$opts" in
        *name=rootless*)
            DAEMON_ROOTLESS=1
            ;;
        *)
            DAEMON_ROOTLESS=0
            if [ "$REQUIRE_ROOTLESS" = 1 ]; then
                die "refusing a rootful docker daemon (DOCKER_HOST=${DOCKER_HOST:-unset}): --require-rootless (or SHIRABE_FLOOR_REQUIRE_ROOTLESS=1) is set; point DOCKER_HOST at a rootless daemon's socket"
            fi
            echo "check-bash-floor: rootful docker daemon; the container runs as $(id -u):$(id -g) over a read-only checkout (a rootless daemon also keeps the daemon's own work off the host's root)" >&2
            ;;
    esac
}

# Besides building the image, this settles what every run_suite_docker call
# relies on: DAEMON_ROOTLESS (check_docker_daemon) and GIT_MOUNT_DIRS
# (resolve_git_mounts). A change that skips the build, for a cached image say,
# must still run these, or the #413 worktree failure comes back silently.
build_floor_image() {
    check_docker_daemon
    # The container's user is the invoking user on either daemon, and git
    # refuses a repository that user doesn't own, which would fail every git
    # call in the suites or leave a check silently checking nothing. So
    # ownership is checked here, before anything runs.
    [ -O "$REPO_ROOT" ] || die "$REPO_ROOT is not owned by the invoking user ($(id -un)); git inside the floor container would refuse it. Run the floor as the checkout's owner"
    # Before the build, so a checkout the container could not resolve is
    # refused before anything is pulled or built.
    resolve_git_mounts
    # A registry that fails one request doesn't fail the run: the build gets the
    # attempts and pauses of CI's tool downloads. A build that is wrong itself
    # (a checksum that doesn't match) can't be told apart from here, so it is
    # tried again too, about two minutes of pauses, and still ends in the die.
    # RETRY_DOWNLOAD_PAUSES=0 takes the pauses out while editing the recipe.
    . "$REPO_ROOT/.github/actions/setup-suites/retry-download.sh" \
        || die "cannot source $REPO_ROOT/.github/actions/setup-suites/retry-download.sh"
    echo "check-bash-floor: building $FLOOR_IMAGE" >&2
    retry_download "image $FLOOR_IMAGE" "from $BASE_IMAGE" docker_build_floor >&2 \
        || die "could not build $FLOOR_IMAGE from $BASE_IMAGE"
}

# One attempt at the image. The recipe is written here rather than piped in by
# the caller, so a second attempt reads it whole again. retry_download runs this
# in an `if`, where `set -e` is off: end any command added before the build with
# `|| return 1`.
docker_build_floor() {
    docker build -q -t "$FLOOR_IMAGE" - >/dev/null <<EOF
FROM $BASE_IMAGE
RUN apk add --no-cache $FLOOR_PACKAGES
RUN ln -s /usr/local/bin/bash /bin/bash
RUN case "\$(uname -m)" in \\
        x86_64) a=amd64; s=$FLOOR_YQ_SHA256_AMD64 ;; \\
        aarch64) a=arm64; s=$FLOOR_YQ_SHA256_ARM64 ;; \\
        *) echo "no pinned yq for \$(uname -m)" >&2; exit 1 ;; \\
    esac \\
    && wget -qO /usr/local/bin/yq "https://github.com/mikefarah/yq/releases/download/$FLOOR_YQ_VERSION/yq_linux_\$a" \\
    && echo "\$s  /usr/local/bin/yq" | sha256sum -c - \\
    && chmod +x /usr/local/bin/yq \\
    && yq --version
RUN for b in \$(which -a bash) /bin/bash /usr/bin/bash; do \\
        [ -x "\$b" ] || continue; \\
        "\$b" -c 'case "\$BASH_VERSION" in 3.2*) exit 0;; *) exit 1;; esac' \\
            || { echo "\$b is not bash 3.2" >&2; exit 1; }; \\
    done \\
    && for t in ls grep sed find awk diff; do \\
        "\$t" --version 2>&1 | head -n 1 | grep GNU >/dev/null \\
            || { echo "\$t is not the GNU one" >&2; exit 1; }; \\
    done \\
    && ps --version | grep -q procps
EOF
}

# run-cascade_test.sh requires cargo and rebuilds the binary itself instead of
# honouring a pre-set SHIRABE_BIN the way plan-to-tasks_test.sh does. Rather
# than edit a test to suit its runner, the floor run answers that build with a
# stub: the binary is genuinely built, on the host, for the container's libc,
# and mounted where the harness expects to find it.
write_cargo_stub() {
    local path="$1"
    cat > "$path" <<'EOF'
#!/usr/bin/env bash
# Stub written by scripts/check-bash-floor.sh. See write_cargo_stub there.
if [ "${1:-}" = "build" ]; then
    echo "check-bash-floor: not running 'cargo $*' inside the floor container." >&2
    echo "check-bash-floor: shirabe was built on the host for this container's" >&2
    echo "  libc and is mounted at target/release/shirabe." >&2
    exit 0
fi
echo "check-bash-floor: unexpected 'cargo $*' inside the floor container." >&2
echo "  The stub only answers 'cargo build'; teach it this call or drop it." >&2
exit 127
EOF
    chmod +x "$path"
}

# A linked worktree's .git is a file naming its git directory, which lives in
# the main checkout's .git and so outside the mount; git inside the container
# then fails with "not a git repository" and a suite that reads the checkout's
# history fails for a reason unrelated to bash. So the directories that file
# leads to are mounted read-only at the paths it names. The paths are taken
# from the files themselves, not from `git rev-parse`, because the container
# has to find exactly what the file says, relative links included. A
# submodule's .git file works the same way, minus the commondir.
#
# Refusing linked worktrees outright (#413's first suggestion) would be
# simpler, but it would put the docker floor out of reach for anyone who works
# in worktrees, which is the usual way to run several changes side by side.
#
# Sets GIT_MOUNT_DIRS, one directory per line. A .git file that does not lead
# to a git directory on the host is refused here: the container could not
# resolve it either.
GIT_MOUNT_DIRS=""
resolve_git_mounts() {
    local dotgit="$REPO_ROOT/.git" link gitdir common d

    GIT_MOUNT_DIRS=""
    # A plain checkout's git directory is inside the mount already.
    [ -f "$dotgit" ] || return 0

    link=$(sed -n 's/^gitdir: //p' "$dotgit" | head -n 1)
    [ -n "$link" ] || die "$dotgit is a file with no 'gitdir:' line, so git inside the container cannot find this checkout's repository"
    case "$link" in
        /*) ;;
        *) link="$REPO_ROOT/$link" ;;
    esac
    gitdir=$(CDPATH= cd "$link" 2>/dev/null && pwd) && [ -f "$gitdir/HEAD" ] \
        || die "$dotgit points at $link, which is not a git directory on this host (a moved or pruned worktree?); run 'git worktree repair' from the main checkout, or run the floor from a checkout whose .git resolves"

    common="$gitdir"
    if [ -f "$gitdir/commondir" ]; then
        link=$(head -n 1 "$gitdir/commondir")
        case "$link" in
            /*) ;;
            *) link="$gitdir/$link" ;;
        esac
        common=$(CDPATH= cd "$link" 2>/dev/null && pwd) && [ -d "$common/objects" ] \
            || die "$gitdir/commondir points at $link, which is not a git directory on this host; run 'git worktree repair' from the main checkout"
    fi

    for d in "$common" "$gitdir"; do
        case "$d/" in
            "$REPO_ROOT"/*) continue ;;
        esac
        if [ "$d" != "$common" ]; then
            case "$d/" in
                "$common"/*) continue ;;
            esac
        fi
        GIT_MOUNT_DIRS="$GIT_MOUNT_DIRS$d
"
    done
}

# bind_ro <source> [<target>]: sets BIND_RO_RESULT to a --mount value binding
# <source> read-only at <target> (default: the same path). The checkout
# sits at its host path, which may hold a colon that -v and --tmpfs would split
# on; --mount only splits on commas, so a comma is refused rather than
# misparsed.
BIND_RO_RESULT=""
bind_ro() {
    local src="$1" dst="${2:-$1}"
    case "$src$dst" in
        *,*) die "cannot mount a path containing a comma into the floor container: $src" ;;
    esac
    BIND_RO_RESULT="type=bind,source=$src,target=$dst,readonly"
}

# How long a stopped run waits for docker to end its container, in seconds.
END_CONTAINER_SECS=10

# end_container <pid>: ends $FLOOR_CONTAINER and nothing else, within
# END_CONTAINER_SECS and three tries, or says that it couldn't, with the name.
# <pid> is its docker client, empty when that one has gone.
#
# The client goes first, by KILL since it passes other signals on to the
# container: left alone, it could still start a container that didn't exist yet
# when docker was asked to end it. The daemon may be making one even so, which
# is why a first "no such container" is asked again two seconds later. A
# container made later than that stays behind, but never starts, since only the
# client starts it.
end_container() {
    local name="$FLOOR_CONTAINER" client="$1" pid said="" try
    local deadline=$((SECONDS + END_CONTAINER_SECS))
    local reply="$FLOOR_CONTAINER_DIR/end-container"

    if [ -n "$client" ]; then
        # Disowned, so bash neither waits for it nor reports it killed.
        disown "$client" 2>/dev/null || true
        kill -KILL "$client" 2>/dev/null || true
    fi
    for try in 1 2 3; do
        if [ "$try" -gt 1 ]; then
            [ "$((SECONDS + try))" -lt "$deadline" ] || break
            sleep "$try"
        fi
        docker rm -f "$name" </dev/null >"$reply" 2>&1 &
        pid=$!
        while kill -0 "$pid" 2>/dev/null; do
            if [ "$SECONDS" -ge "$deadline" ]; then
                disown "$pid" 2>/dev/null || true
                kill -KILL "$pid" 2>/dev/null || true
                said="docker didn't answer in $END_CONTAINER_SECS seconds"
                break 2
            fi
            sleep 0.1
        done
        # The words come before the status: docker exits 0 or 1 when there is
        # no such container, depending on its version.
        if grep -qi 'no such container' "$reply"; then
            [ "$try" -eq 1 ] || return 0
        elif wait "$pid"; then
            return 0
        else
            said=$(tail -n 1 "$reply") || said=""
        fi
    done
    echo "check-bash-floor: could not end the container $name${said:+ ($said)}; end it with: docker rm -f $name" >&2
}

# on_stop <signal>: the run was told to stop while a container is going. More
# signals are ignored while it cleans up, which is bounded, and it then ends by
# the signal it got, as it does without a trap. What is still running then is
# tee, which would wait for ever if docker never opened the fifo.
on_stop() {
    trap '' HUP INT TERM
    cleanup
    # shellcheck disable=SC2046 # one word per process id
    kill -KILL $(jobs -rp) 2>/dev/null || true
    trap - EXIT "$1"
    kill -s "$1" "$$"
}

# run_in_container <log> <n> <docker run argument>...: runs harness <n> of the
# suite in a container named for this run, with its output streamed and copied
# to <log>, and returns what `docker run | tee` would under pipefail.
#
# bash runs a trap only once the command in the foreground has ended, so docker
# runs in the background and is waited for. It is a child of this shell itself,
# with a fifo to tee rather than a pipeline, so that `$!` is the docker client.
# The traps are set only here, so that a signal does elsewhere what it always
# did. HUP is one of them for a run whose terminal is closed; QUIT isn't, since
# bash ignores it and the run goes on.
run_in_container() {
    local log="$1" n="$2" dir="${1%/*}" rc=0 tee_pid docker_pid
    shift 2

    [ -p "$dir/output" ] || mkfifo "$dir/output" || die "could not make a fifo in $dir"
    trap 'on_stop HUP' HUP
    trap 'on_stop INT' INT
    trap 'on_stop TERM' TERM
    tee "$log" <"$dir/output" 3<&- &
    tee_pid=$!
    # The directory is mktemp's, so its name is this run's alone on this host.
    FLOOR_CONTAINER_DIR="$dir"
    FLOOR_CONTAINER="shirabe-bash-floor-$$-${dir##*[!A-Za-z0-9]}-$n"
    docker run --name "$FLOOR_CONTAINER" "$@" </dev/null 3<&- >"$dir/output" 2>&1 &
    docker_pid=$!
    wait "$docker_pid" || rc=$?
    # 125 is docker's own failure, a lost daemon connection among them, and over
    # 128 is an end by a signal, the container's or the client's. The client may
    # have left its container behind in either case.
    if [ "$rc" -eq 125 ] || [ "$rc" -gt 128 ]; then
        end_container ""
    fi
    FLOOR_CONTAINER=""
    wait "$tee_pid" || rc=$?
    trap - HUP INT TERM
    return "$rc"
}

run_suite_docker() {
    local suite="$1"
    local shirabe_bin stub_dir d inject=""
    # Always non-empty, so `set -u` never meets an empty array expansion -
    # which is itself a bash 3.2 trap, and this script runs on the floor too.
    local args

    [ -n "$DAEMON_ROOTLESS" ] || die "internal: run_suite_docker ran before build_floor_image checked the daemon and the git mounts"

    # Read-only: whatever user the container runs as, no suite can change a
    # file in the checkout. They write under /tmp, which is the container's
    # own and goes with it.
    bind_ro "$REPO_ROOT"
    args=(--rm --mount "$BIND_RO_RESULT")
    # GIT_MOUNT_DIRS was resolved by build_floor_image, before the build.
    while read -r d; do
        [ -n "$d" ] || continue
        bind_ro "$d"
        args=("${args[@]}" --mount "$BIND_RO_RESULT")
    done <<EOF
$GIT_MOUNT_DIRS
EOF

    # On a rootless daemon the container's root is the invoking user on the
    # host, and a --user uid would map to one of that user's subordinate ids
    # instead. On a rootful daemon root is the host's root, so the container
    # runs as the invoking user. Either way the checkout's owner is the
    # container's user, so git needs no safe.directory exception to read it.
    if [ "$DAEMON_ROOTLESS" != 1 ]; then
        args=("${args[@]}" --user "$(id -u):$(id -g)")
    fi
    # exec because suites write stand-in binaries under $HOME and run them;
    # 1777 because on a rootful daemon the container user owns nothing here.
    args=("${args[@]}" --tmpfs "$FLOOR_HOME:rw,exec,mode=1777" -e "HOME=$FLOOR_HOME" -e TMPDIR=/tmp)

    # The one writable mount: the record of the harnesses' gh calls, which
    # this script reads on the host. bind_ro writes the mount; taking its
    # `readonly` off the end makes it writable.
    make_floor_gh
    if [ -n "$FLOOR_GH_DIR" ]; then
        bind_ro "$FLOOR_GH_DIR" "$INJECT_DIR/gh"
        args=("${args[@]}" --mount "${BIND_RO_RESULT%,readonly}")
        inject="$INJECT_DIR/gh:"
    fi

    if suite_needs_shirabe "$suite"; then
        resolve_shirabe_bin
        shirabe_bin="$SHIRABE_FLOOR_BIN"
        mktempdir
        stub_dir="$MKTEMP_RESULT"
        write_cargo_stub "$stub_dir/cargo"

        # target/ is masked with a tmpfs so the container can neither read nor
        # write the host's glibc build artifacts, and the musl binary is placed
        # where each harness looks: plan-to-tasks_test.sh honours SHIRABE_BIN,
        # run-cascade_test.sh does not and reads target/release/shirabe.
        #
        # The mkdir is not redundant. The checkout is mounted read-only, so
        # docker cannot create a missing mount point in it; and were it
        # writable, docker would create the directory as the daemon's root
        # on the host, leaving a target/ the next `cargo build` cannot write.
        mkdir -p "$REPO_ROOT/target"
        args=("${args[@]}" --mount "type=tmpfs,target=$REPO_ROOT/target")
        bind_ro "$shirabe_bin" "$INJECT_DIR/shirabe"
        args=("${args[@]}" --mount "$BIND_RO_RESULT")
        bind_ro "$shirabe_bin" "$REPO_ROOT/target/release/shirabe"
        args=("${args[@]}" --mount "$BIND_RO_RESULT")
        bind_ro "$stub_dir" "$INJECT_DIR/bin"
        args=("${args[@]}" --mount "$BIND_RO_RESULT")
        args=("${args[@]}" -e "SHIRABE_BIN=$INJECT_DIR/shirabe")
        inject="$inject$INJECT_DIR/bin:"
    fi
    # The image's own PATH, behind what this run puts in front of it.
    [ -z "$inject" ] \
        || args=("${args[@]}" -e "PATH=$inject/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")

    # A list that passes its slice through hands it to the container, which
    # sees no host variable it isn't given.
    if [ -n "${SUITE_SLICE:-}" ] && suite_slice_pass "$suite"; then
        args=("${args[@]}" -e "SUITE_SLICE=$SUITE_SLICE")
        if [ -n "${SUITE_SLICE_COSTS:-}" ]; then
            args=("${args[@]}" -e "SUITE_SLICE_COSTS=$SUITE_SLICE_COSTS")
        fi
    fi

    args=("${args[@]}" -w "$REPO_ROOT" "$FLOOR_IMAGE")

    # Plain `bash` on purpose: inside this container every bash is 3.2, so a
    # nested `bash` or a /usr/bin/env bash shebang stays on the floor.
    # The label docker makes run_harnesses start each one with run_in_container.
    run_harnesses "$suite" docker "${args[@]}" bash
}

# -- system backend -----------------------------------------------------------

system_bash_is_floor() {
    [ -x /bin/bash ] || return 1
    /bin/bash -c 'case "$BASH_VERSION" in 3.2*) exit 0;; *) exit 1;; esac'
}

run_suite_system() {
    local suite="$1" real_gh
    local shim
    # Always non-empty, for the same reason as run_suite_docker's.
    local launch

    system_bash_is_floor || die "/bin/bash is not 3.2 here ($(/bin/bash -c 'echo $BASH_VERSION' 2>/dev/null || echo absent)); use --backend docker"
    # The full version, once, so a leg that goes red later shows at a glance
    # which bash it actually ran on.
    echo "check-bash-floor: /bin/bash is bash $(/bin/bash -c 'echo "$BASH_VERSION"')"

    # /bin/bash alone only puts the harness on the floor. The execute and
    # template harnesses re-enter through a bare `bash`, and every script here
    # carries a /usr/bin/env bash shebang, so both would resolve to whatever
    # newer bash is on PATH and hide the regression this run exists to catch.
    # The shim makes `bash` mean 3.2 for the whole process tree.
    mktempdir
    shim="$MKTEMP_RESULT"
    ln -s /bin/bash "$shim/bash"

    # The gh guard: its recorder goes behind the shim and in front of the
    # caller's PATH, with the environment suite_run_gh_guard gives.
    make_floor_gh
    launch=(env)
    if [ -n "$FLOOR_GH_DIR" ]; then
        launch=(env -u GH_TOKEN -u GITHUB_TOKEN -u GH_ENTERPRISE_TOKEN -u GITHUB_ENTERPRISE_TOKEN)
        if [ -z "${SHIRABE_TEST_REAL_GH+set}" ]; then
            real_gh=$(type -P gh) || real_gh=""
            launch=("${launch[@]}" "SHIRABE_TEST_REAL_GH=$real_gh")
        fi
    fi

    run_harnesses "$suite" /bin/bash in_repo "${launch[@]}" \
        "PATH=$shim:${FLOOR_GH_DIR:+$FLOOR_GH_DIR:}$PATH" /bin/bash
}

# in_repo <command>...: runs the command from the checkout's root, in a
# subshell, so the runner's own directory is left alone.
in_repo() {
    ( cd "$REPO_ROOT" && "$@" )
}

# -- main ---------------------------------------------------------------------

# The header comment is the help text. Print everything after the shebang up to
# the first line that is not a comment, rather than a line range that goes
# stale the first time someone edits the header.
usage() {
    sed -e '1d' -e '/^[^#]/,$d' "$0" | sed 's/^#\{1,\} \{0,1\}//'
}

REQUESTED=""

while [ $# -gt 0 ]; do
    case "$1" in
        --list)
            need_suites
            list_suites
            exit 0
            ;;
        # Machine-readable forms of --list, for tools that need the registry
        # (scripts/check-macos-floor-legs.sh). --list is for people and may
        # change shape; these print one name per line and nothing else.
        --suites)
            need_suites
            for suite in $SUITES; do echo "$suite"; done
            exit 0
            ;;
        --scripts)
            [ $# -ge 2 ] || die "--scripts needs a suite name (try --suites)"
            suite_scripts "$2" || die "unknown suite: $2 (try --suites)"
            exit 0
            ;;
        --backend)
            [ $# -ge 2 ] || die "--backend needs a value (docker, system or auto)"
            BACKEND="$2"
            shift 2
            ;;
        --backend=*)
            BACKEND="${1#--backend=}"
            shift
            ;;
        --require-rootless)
            REQUIRE_ROOTLESS=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            die "unknown option: $1 (try --help)"
            ;;
        all)
            need_suites
            REQUESTED="$REQUESTED $SUITES"
            shift
            ;;
        *)
            suite_scripts "$1" >/dev/null 2>&1 || die "unknown suite: $1 (try --list)"
            REQUESTED="$REQUESTED $1"
            shift
            ;;
    esac
done

case "$BACKEND" in
    auto)
        if system_bash_is_floor; then
            BACKEND=system
        else
            BACKEND=docker
        fi
        ;;
    docker|system) ;;
    *) die "unknown backend: $BACKEND (docker, system or auto)" ;;
esac

[ -n "$REQUESTED" ] || die "name at least one suite (try --list)"
# A malformed row of the declared skips stops the run before any harness.
if [ "$FLOOR_LIB" = 1 ]; then
    suite_run_declarations_load "$REPO_ROOT" || die "scripts/ci/declared-skips.tsv is malformed"
fi

if [ "$BACKEND" = docker ]; then
    build_floor_image
fi

EXIT_STATUS=0
FAILED=""
# One line per suite, `<suite> <passed|failed> <seconds>`, for the results
# printed after the last suite.
SUITE_RESULTS=""

for suite in $REQUESTED; do
    echo ""
    echo "=== $suite on the bash 3.2 floor ($BACKEND) ==="
    started=$SECONDS
    result=passed
    if [ "$BACKEND" = docker ]; then
        run_suite_docker "$suite" || result=failed
    else
        run_suite_system "$suite" || result=failed
    fi
    if [ "$result" = failed ]; then
        EXIT_STATUS=1
        FAILED="$FAILED $suite"
    fi
    SUITE_RESULTS="$SUITE_RESULTS$suite $result $((SECONDS - started))
"
done

if [ -n "$SUMMARY_ROWS" ]; then
    SUITE_RUN_SUMMARY_FILE="$STEP_SUMMARY" suite_run_write_table "$SUMMARY_ROWS"
fi

# Each suite's result, so a run of several suites in one job (macos-floor.yml's
# folded job) names every suite and how it ended, not only the harnesses. The
# log gets one line per suite. Under GitHub Actions a run with a failed suite
# also gets one error annotation titled "bash 3.2 floor: failed suites" whose
# message is the failed suites, space-separated, which
# scripts/macos-floor-verdict.sh reads to name the failed suites of the folded
# job. One annotation rather than one per suite: GitHub keeps ten error
# annotations per step, and the step's own exit-code error counts among them,
# so per-suite annotations could crowd one out however few suites fail. And
# with a step summary and more than one suite, a table of the suites goes in
# it under the harnesses'.
echo ""
printf '%s' "$SUITE_RESULTS" | while read -r suite result secs; do
    [ -n "$suite" ] || continue
    echo "check-bash-floor: suite $suite: $result (${secs}s)"
done
if [ -n "$FAILED" ] && [ "${GITHUB_ACTIONS:-}" = true ]; then
    echo "::error title=bash 3.2 floor: failed suites::${FAILED# }"
fi
if [ -n "$STEP_SUMMARY" ] && [ "$(printf '%s' "$SUITE_RESULTS" | grep -c .)" -gt 1 ]; then
    {
        echo ""
        echo "| Suite | Result | Seconds |"
        echo "|---|---|---|"
        printf '%s' "$SUITE_RESULTS" | while read -r suite result secs; do
            [ -n "$suite" ] || continue
            echo "| $suite | $result | $secs |"
        done
    } >>"$STEP_SUMMARY"
fi

echo ""
if [ $EXIT_STATUS -eq 0 ]; then
    echo "check-bash-floor: PASS -$REQUESTED"
else
    echo "check-bash-floor: FAIL -$FAILED"
fi

exit $EXIT_STATUS
