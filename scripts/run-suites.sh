#!/usr/bin/env bash
# run-suites.sh -- run shell suites and fail when any of them failed.
#
# The suite form and the list form (with or without --only). Each runs every
# suite whatever the ones before it did, so one run reports every failing
# suite, and each runs through scripts/lib/suite-run.sh,
# which holds the rules: a suite fails when it exits non-zero, or when its
# output says "command not found" (shirabe#1330); each suite's output is
# printed whole in its own `::group::`; each failed suite gets one
# `::error title=<suite>::` line; and the run ends with a table of suite,
# result and seconds, appended to GITHUB_STEP_SUMMARY's file or printed.
# skills/coordinate/scripts/run-tests.sh holds /coordinate's suites to the
# same rules through the same library.
#
# run-suites.sh <suite>...
#   Runs each named suite with `bash`, from the caller's directory. The plain
#   steps of .github/workflows/check-koto-entry-floor.yml call this with
#   their suite lists. With SUITE_SLICE=i/n set (a CI matrix job), only slice
#   i of the named suites runs, chosen by scripts/lib/suite-slice.sh and
#   balanced by the cost table SUITE_SLICE_COSTS names, if any; the n slices
#   together run every suite once, and the closing count line names the
#   slice. Unset or empty, every suite runs.
#
# run-suites.sh --list <file>
#   Runs the entries of a suite list, `name | events | paths | flags |
#   command` per line, each command with `bash -o pipefail -c` from the
#   repository root.
#   The library's header has the format and the runner environment:
#   SUITE_EVENT leaves out entries for other events, SUITE_READY other than 1
#   skips `ready-only` entries, SUITE_BASE skips entries no changed path
#   reaches, and SUITE_SLICE takes a slice of the entries. A malformed line
#   or a repeated name is refused before anything runs.
#
# run-suites.sh --list <file> --only <entry name>
#   Runs exactly the named entry, one name per run, whatever its events, its
#   paths, its `ready-only` flag and SUITE_SLICE say; the whole list is still
#   checked first. A name the list doesn't hold exits 2, so a typo never
#   passes having run nothing. A local run of one entry
#   (scripts/local-ci.sh) runs the line from the tree under test this way.
#   With --report-not-run it reports just that entry as not run. `--only`
#   without `--list` is a usage error.
#
# run-suites.sh --list <file> --report-not-run
#   Runs nothing. For a job whose setup step failed before the runner step:
#   writes the table with every suite the run would have had as `not run`,
#   prints `::error title=setup::`, and exits 1.
#
# The suite form and the list form (with or without --only) take SUITE_JOBS,
# the number of suites run at once (default 1, which keeps list order). In a
# list, an entry flagged `alone` runs after the others with nothing else
# running.
#
# Exit codes: 0 every suite passed or was skipped; 1 a suite failed (or
# --report-not-run); 2 usage, a list the runner refuses, an --only name the
# list doesn't hold, or a SUITE_SLICE, cost table, SUITE_EVENT or SUITE_JOBS
# it refuses.
set -uo pipefail

usage() {
    echo "usage: run-suites.sh <suite>..." >&2
    echo "       run-suites.sh --list <file> [--only <entry name>] [--report-not-run]" >&2
    exit 2
}

[ "$#" -gt 0 ] || usage

HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=scripts/lib/suite-run.sh
. "$HERE/lib/suite-run.sh"
SUITE_RUN_LABEL=run-suites
# A stopped run (a job that hit its time limit, a cancelled one) still writes
# its table, so the job's summary says which suites ended and which did not
# run. Nothing is written when the signal comes before a suite is queued.
stopped() {
    suite_run_stop
    [ "$SR_COUNT" -eq 0 ] || suite_run_summary
}
trap 'stopped; exit 143' TERM
trap 'stopped; exit 130' INT

if [ "$1" = "--list" ]; then
    [ "$#" -ge 2 ] || usage
    LIST=$2
    shift 2
    NOT_RUN=0
    ONLY=""
    ONLY_SET=0
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --report-not-run) NOT_RUN=1 ;;
            --only)
                [ "$#" -ge 2 ] && [ -n "$2" ] && [ "$ONLY_SET" = 0 ] || usage
                ONLY=$2
                ONLY_SET=1
                shift
                ;;
            *) usage ;;
        esac
        shift
    done
    # The whole list is loaded first, so a malformed line or a repeated name
    # anywhere in it is refused before the one entry is picked.
    suite_run_load_list "$LIST" || exit 2
    if [ "$ONLY_SET" = 1 ]; then
        ONLY_AT=""
        i=0
        while [ "$i" -lt "$SR_COUNT" ]; do
            [ "${SR_NAME[$i]}" = "$ONLY" ] && ONLY_AT=$i
            i=$((i + 1))
        done
        if [ -z "$ONLY_AT" ]; then
            echo "run-suites: $LIST has no entry named $ONLY" >&2
            exit 2
        fi
        # The named entry runs whatever its events, its paths, its
        # ready-only flag and the slice say.
        unset SUITE_EVENT SUITE_BASE SUITE_SLICE
        SUITE_READY=1
    fi
    # only_drop: leave out every entry but the --only one.
    only_drop() {
        [ "$ONLY_SET" = 1 ] || return 0
        local j=0
        while [ "$j" -lt "$SR_COUNT" ]; do
            [ "$j" = "$ONLY_AT" ] || SR_STATE[$j]=dropped
            j=$((j + 1))
        done
    }
    # The list's path from the repository root, as a diff names it: a change
    # to the list itself has to run every entry.
    ROOT=$(cd "$HERE/.." && pwd -P)
    LIST_DIR=$(cd "$(dirname "$LIST")" && pwd -P) || exit 2
    LIST_REL=""
    case "$LIST_DIR/" in
        "$ROOT"/*) LIST_REL="${LIST_DIR#"$ROOT"}/$(basename "$LIST")"; LIST_REL=${LIST_REL#/} ;;
    esac
    cd "$ROOT" || exit 2
    if [ "$NOT_RUN" = 1 ]; then
        # Neither the base nor the draft state is read here: a suite that
        # would have been skipped did not run either, and `not run` is the
        # honest result for both. The event and the slice still pick the
        # entries, since those are the suites this job would have had.
        SUITE_BASE=""
        SUITE_READY=1
        suite_run_select "$ROOT" "$LIST_REL" >/dev/null || exit 2
        only_drop
        suite_run_mark_not_run
        suite_run_summary
        echo "::error title=setup::a setup step failed, so none of the $SR_TOTAL suites of $LIST ran"
        exit 1
    fi
    suite_run_select "$ROOT" "$LIST_REL" || exit 2
    only_drop
    rc=0
    suite_run_execute || rc=$?
    [ "$rc" -le 1 ] || exit 2
    suite_run_summary
    echo "run-suites: $SR_RAN of $SR_TOTAL suites ran, $SR_SKIPPED skipped${SUITE_SLICE:+ (slice $SUITE_SLICE)}"
    if [ -n "$SR_FAILED" ]; then
        echo "run-suites: failed: $SR_FAILED"
        exit 1
    fi
    exit 0
fi

for arg in "$@"; do
    [ "$arg" != "--only" ] || usage
done

TOTAL=$#
# This job's slice of the named suites, one per line; the whole list when no
# slice is set.
SELECTED=$(printf '%s\n' "$@" | bash "$HERE/lib/suite-slice.sh" run-suites.sh) || exit $?

# One suite path per line; split on newlines only, with globbing off for the
# split so a path is taken as written.
OLD_IFS=$IFS
IFS='
'
set -f
for t in $SELECTED; do
    suite_run_add "$t" - "$t"
done
IFS=$OLD_IFS
set +f

# The slice is this runner's: a suite that is itself a runner sees none, so
# nothing is sliced twice.
run_suite() {
    suite_run_direct env -u SUITE_SLICE -u SUITE_SLICE_COSTS bash "$2"
}
SUITE_RUN_EXEC=run_suite

rc=0
suite_run_execute || rc=$?
[ "$rc" -le 1 ] || exit 2
suite_run_summary
if [ -n "${SUITE_SLICE:-}" ]; then
    echo "run-suites: $SR_RAN of $TOTAL suites (slice $SUITE_SLICE)"
else
    echo "run-suites: $SR_RAN suites"
fi
if [ -n "$SR_FAILED" ]; then
    echo "run-suites: failed: $SR_FAILED"
    exit 1
fi
