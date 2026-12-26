#!/usr/bin/env bash
# run-tests.sh -- run /coordinate's script tests offline.
#
# Every *_test.sh beside this script runs with the GitHub tokens unset and
# with a PATH built from nothing but the tools skills/coordinate/requires.tsv
# declares and the POSIX utilities every script assumes (the COMMON list
# below). `koto` on that PATH is a stub that refuses to run, and `gh` is the
# recorder of the suite runners' gh guard (scripts/lib/suite-run.sh), which
# refuses and records the call: a suite that reached it fails, naming the call,
# even when the program under test took the refusal and carried on. So a test
# that reached the real GitHub or the real koto instead of its own stand-ins
# doesn't pass on a network read, and a script that calls an undeclared tool
# fails with "command not found". Engine suites
# (*_engine_test.sh), which drive real koto on purpose, get the real koto,
# python3, which runs the fake S3 server (testdata/fake-s3.py) the cloud
# suites share a bucket through, and flock or perl, whichever is installed,
# for the outcome suite's lock case; they are selected with --engine. A suite
# whose output says "command not found" fails. A suite that skips itself
# (scripts/lib/suite-skip.sh: exit 87 after a `SUITE-SKIPPED: <reason>` line)
# reads `self-skipped`; a whole run takes check-skill:coordinate as its
# scope in scripts/ci/declared-skips.tsv, so a declared skip reads
# `self-skipped (declared)`, and with CI set and not empty an undeclared one
# fails the run. The suites run through scripts/lib/suite-run.sh, SUITE_JOBS
# of them at once (default 1).
#
# With SUITE_SLICE=i/n set (a CI matrix job), only slice i of the selected
# suites runs, chosen by scripts/lib/suite-slice.sh and balanced by the cost
# table SUITE_SLICE_COSTS names (a path from the caller's directory; CI runs
# from the repository root with skills/coordinate/check-skill.tsv); the n
# slices together run every suite once, and the closing count line names the
# slice. Unset or empty, every suite runs. --list prints the suites this run
# would run, one per line, and runs none.
#
# --suite <file> runs one suite, a *_test.sh beside this script, in the
# environment its name selects (an *_engine_test.sh gets the engine one), with
# no slice. scripts/check-skill.sh starts each of coordinate's suites this
# way (the coordinate row of scripts/ci/skill-paths.tsv), so the skill gate
# runs a suite as this runner does. Under --suite a suite that skipped
# itself is passed up, not judged: the run ends with the suite's
# `SUITE-SKIPPED:` line and exits 87, and check-skill.sh applies the
# declarations and the CI rule with its own scope.
#
# Usage: bash skills/coordinate/scripts/run-tests.sh [--engine] [--list]
#        bash skills/coordinate/scripts/run-tests.sh --suite <file>
# Exit codes: 0 every suite passed, or skipped itself where that is allowed;
# 1 a suite failed, an undeclared skip under CI, or the suite list is empty;
# 2 a bad argument, a malformed row of scripts/ci/declared-skips.tsv, or a
# SUITE_SLICE, cost table or SUITE_JOBS the runner refuses; 87 the --suite
# suite skipped itself.
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ENGINE=0
LIST=0
ONE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --engine) ENGINE=1 ;;
        --list) LIST=1 ;;
        --suite)
            [ $# -ge 2 ] || { echo "run-tests: --suite needs a suite file" >&2; exit 2; }
            ONE=$2
            shift
            ;;
        *) echo "run-tests: unknown argument: $1" >&2; exit 2 ;;
    esac
    shift
done
# --suite <file>: that one suite, which must be a *_test.sh beside this
# script, whatever directory the path was written from. Its name says which
# environment it gets, and no slice applies: the caller chose the suite.
if [ -n "$ONE" ]; then
    if [ "$ENGINE" = 1 ] || [ "$LIST" = 1 ]; then
        echo "run-tests: --suite takes no other argument" >&2
        exit 2
    fi
    ONE_NAME=$(basename "$ONE")
    case "$ONE_NAME" in
        *_test.sh) ;;
        *) echo "run-tests: --suite $ONE is not a *_test.sh" >&2; exit 2 ;;
    esac
    if [ ! -f "$ONE" ] || [ ! -f "$HERE/$ONE_NAME" ] \
        || [ "$(cd "$(dirname "$ONE")" && pwd -P)" != "$(cd "$HERE" && pwd -P)" ]; then
        echo "run-tests: --suite $ONE is not a suite beside run-tests.sh" >&2
        exit 2
    fi
    case "$ONE_NAME" in
        *_engine_test.sh) ENGINE=1 ;;
    esac
    unset SUITE_SLICE SUITE_SLICE_COSTS
fi

# The suites this run selects, in glob order, then this job's slice of them.
# A function, not a loop written inside $(...): bash 3.2 can't parse a case
# pattern without its opening parenthesis inside a command substitution.
list_suites() {
    local t
    for t in "$HERE"/*_test.sh; do
        [ -e "$t" ] || continue
        case "$t" in
            *_engine_test.sh) [ "$ENGINE" = 1 ] || continue ;;
            *) [ "$ENGINE" = 1 ] && continue ;;
        esac
        printf '%s\n' "$t"
    done
}
if [ -n "$ONE" ]; then
    ALL="$HERE/$ONE_NAME"
else
    ALL=$(list_suites)
fi
TOTAL=$(printf '%s\n' "$ALL" | awk 'NF > 0' | wc -l | tr -d ' ')
SELECTED=$(printf '%s\n' "$ALL" | bash "$HERE/../../../scripts/lib/suite-slice.sh" run-tests.sh) || exit $?
if [ "$LIST" = 1 ]; then
    [ -z "$SELECTED" ] || printf '%s\n' "$SELECTED"
    exit 0
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/coordinate-tests.XXXXXX") || { echo "run-tests: no temporary directory" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/stubs"
# The one koto call the stub answers is scripts/lib/koto-test-guard.sh's probe,
# which every suite makes before its first case: with no real koto on this
# PATH, nothing can reach a store, so it gets a session directory under the
# guard's scratch HOME. Every other koto call still refuses.
printf '#!/bin/sh\n[ "$*" = "session dir koto-test-guard-probe" ] && { echo "$HOME/.koto/sessions/koto-test-guard-probe"; exit 0; }\necho "offline: a test reached the real koto; use a stand-in" >&2\nexit 97\n' > "$T/stubs/koto"
chmod +x "$T/stubs/koto"
[ "$ENGINE" = 1 ] && rm -f "$T/stubs/koto"

# The restricted PATH: declared tools plus the POSIX utilities.
COMMON="bash sh env cat sed awk grep head tail tr cut wc sort uniq diff cmp mktemp rm
mkdir cp mv ln chmod date basename dirname printf test true false dd od xargs tee
touch ls base64 sha256sum shasum sleep find expr id uname readlink realpath mkfifo
getent"
# getent is here for the host, not for a script that needs it: unit-removed.sh
# asks it whether a file's group is the user's own before it reads a
# group-writable file as writable by others, and takes a missing getent as
# "not private". On a host whose umask is 0002 every file of the checkout is
# group-writable, so without getent on this PATH that script refuses to run
# and its suite fails there, though nothing is wrong with it. A CI checkout is
# not group-writable, so the suite passes there either way.
mkdir -p "$T/path"
DECLARED=$(awk -F'\t' '!/^#/ && NF > 1 { print $1 }' "$HERE/../requires.tsv" | sort -u)
# Engine suites need the real koto even when requires.tsv doesn't name it,
# python3 for the fake S3 server, and flock or perl for the outcome suite's
# hold on koto's append lock; no shipped script uses python3, flock or perl.
EXTRA=
[ "$ENGINE" = 1 ] && EXTRA="koto python3 flock perl"
for tool in $COMMON $DECLARED $EXTRA; do
    [ -e "$T/stubs/$tool" ] && continue
    # The gh guard's recorder is the only gh a suite gets (run_suite).
    [ "$tool" = gh ] && continue
    p=$(command -v "$tool" 2>/dev/null) || continue
    case "$p" in /*) ln -sf "$p" "$T/path/$tool" ;; esac
done

# The suites run through scripts/lib/suite-run.sh, which holds the rules this
# runner shares with scripts/run-suites.sh: each suite's output printed whole
# in its own `::group::`, one `::error title=<suite>::` line per failed
# suite, a suite failed by a "command not found" line (a command missing from
# this PATH prints that and the suite carries on, so a case built on it can
# pass having compared nothing, shirabe#1324), up to SUITE_JOBS suites at once
# (default 1), and a closing table of suite, result and seconds.
# shellcheck source=scripts/lib/suite-run.sh
. "$HERE/../../../scripts/lib/suite-run.sh"
SUITE_RUN_LABEL=run-tests
# A stopped run still writes its table, as in scripts/run-suites.sh: the
# suites that ended keep their results and the rest are `not run`.
stopped() {
    suite_run_stop
    [ "$SR_COUNT" -eq 0 ] || suite_run_summary
    rm -rf "$T"
}
trap 'stopped; exit 143' TERM
trap 'stopped; exit 130' INT

# One suite, on the restricted PATH behind the gh guard's recorder, which the
# library made and named in SR_GH_DIR, with the tokens unset, started through
# the library's suite_run_direct so it has SIGINT and SIGQUIT at their
# defaults, as when it is run by hand.
run_suite() {
    suite_run_direct env -u GH_TOKEN -u GITHUB_TOKEN -u GH_ENTERPRISE_TOKEN \
        PATH="$SR_GH_DIR:$T/stubs:$T/path" "$T/path/bash" "$2"
}
SUITE_RUN_EXEC=run_suite
# A malformed row of the declared skips stops the run before any suite runs.
suite_run_declarations_load || exit 2

# One suite path per line; split on newlines only, with globbing off for the
# split so a path is taken as written.
OLD_IFS=$IFS
IFS='
'
set -f
for t in $SELECTED; do
    suite_run_add "$(basename "$t")" - "$t"
done
IFS=$OLD_IFS
set +f

rc=0
suite_run_execute || rc=$?
[ "$rc" -le 1 ] || exit 2
# A whole run judges its skips under coordinate's scope, each suite's id its
# path from the repository root. --suite judges nothing: it passes the skip
# up to the launcher that chose the suite.
if [ -z "$ONE" ]; then
    suite_run_skip_policy check-skill:coordinate skills/coordinate/scripts/ || exit 2
fi
suite_run_summary
if [ -n "${SUITE_SLICE:-}" ]; then
    echo "run-tests: $SR_RAN of $TOTAL suites (slice $SUITE_SLICE)"
else
    echo "run-tests: $SR_RAN suites"
fi
if [ -n "$SR_FAILED" ]; then
    echo "run-tests: failed: $SR_FAILED"
    exit 1
fi
if [ -n "$ONE" ] && suite_run_pass_up; then
    exit "$SUITE_SKIP_CODE"
fi
exit 0
