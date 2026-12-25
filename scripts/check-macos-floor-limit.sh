#!/usr/bin/env bash
# check-macos-floor-limit.sh -- fail when a macOS floor run could take more
# macOS runners at once than macos-floor.yml says it may.
#
# The organization's repositories share one limit on concurrent macOS jobs, so
# a floor run that starts every job at once leaves the others that many fewer.
# macos-floor.yml therefore names the most macOS jobs one run may have running
# at once, FLOOR_MAX_MACOS_JOBS in its env, and shares that number out among
# its jobs with `strategy.max-parallel`. GitHub applies each max-parallel to
# its own job only and knows nothing of the total, so this check adds them up:
#
#   - FLOOR_MAX_MACOS_JOBS is a whole number from 1 up;
#   - every job with a matrix that can run on macOS sets
#     `strategy.max-parallel` to a whole number from 1 up;
#   - those limits, plus one for each macOS job without a matrix, come to
#     FLOOR_MAX_MACOS_JOBS or less.
#
# A job can run on macOS when its runs-on or its matrix names a macOS runner.
# A runs-on that is an expression counts too, whatever it resolves to, since
# this check can't tell. All jobs are counted as running at the same time,
# whatever their `needs`. A job that calls another workflow fails: how many
# macOS jobs that one starts isn't written here.
#
# Usage:
#   scripts/check-macos-floor-limit.sh          this repository's macos-floor.yml
#   scripts/check-macos-floor-limit.sh FILE     that workflow instead (the tests)
#
# Requires mikefarah yq v4.
#
# Exit codes:
#   0 -- every limit is there and the total fits
#   1 -- one or more violations, each printed with its job
#   2 -- the workflow could not be read, yq is missing, or the usage is wrong
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

[ "$#" -le 1 ] || { echo "usage: check-macos-floor-limit.sh [FILE]" >&2; exit 2; }
F=${1:-$(cd "$(dirname "$0")/.." && pwd)/.github/workflows/macos-floor.yml}
NAME=$(basename "$F")

command -v yq >/dev/null 2>&1 || { echo "check-macos-floor-limit: yq (mikefarah v4) is required" >&2; exit 2; }

rc=0
violation() {
    echo "check-macos-floor-limit: $NAME: $1"
    rc=1
}

# whole <value>: a whole number from 1 up, of at most four digits.
whole() {
    case "$1" in
        ''|0*|*[!0-9]*|?????*) return 1 ;;
    esac
}

if ! jobs=$(yq -r '.jobs | keys | .[]' "$F" 2>/dev/null) || [ -z "$jobs" ]; then
    echo "check-macos-floor-limit: cannot read any job in $F" >&2
    exit 2
fi

max=$(yq -r '.env.FLOOR_MAX_MACOS_JOBS // ""' "$F")
if ! whole "$max"; then
    violation "FLOOR_MAX_MACOS_JOBS is '$max', not a whole number from 1 up; set it in the workflow's env to the most macOS jobs one run may have running at once"
fi

total=0
counted=""
for j in $jobs; do
    if [ "$(J=$j yq -r '.jobs[strenv(J)] | has("uses")' "$F")" = true ]; then
        violation "job $j calls another workflow, whose macOS jobs this check can't count"
        continue
    fi
    # The runner and the matrix as JSON on one line each: an expression shows
    # as `${{` in the first, a macOS runner by name in either.
    runs_on=$(J=$j yq -o=json -I=0 '.jobs[strenv(J)]."runs-on"' "$F")
    matrix=$(J=$j yq -o=json -I=0 '.jobs[strenv(J)].strategy.matrix // null' "$F")
    case $(printf '%s %s' "$runs_on" "$matrix" | tr '[:upper:]' '[:lower:]') in
        *macos*) ;;
        *) case "$runs_on" in *'${{'*) ;; *) continue ;; esac ;;
    esac
    n=1
    if [ "$matrix" != null ]; then
        n=$(J=$j yq -r '.jobs[strenv(J)].strategy."max-parallel" // ""' "$F")
        if ! whole "$n"; then
            violation "job $j runs a matrix on macOS with max-parallel '$n', not a whole number from 1 up, so nothing limits how many of its jobs run at once"
            continue
        fi
    fi
    total=$((total + n))
    counted="$counted${counted:+, }$j $n"
done

if [ "$total" -eq 0 ] && [ "$rc" -eq 0 ]; then
    violation "no job runs on macOS, so there is nothing to limit"
fi
if whole "$max" && [ "$total" -gt "$max" ]; then
    violation "one run could have $total macOS jobs running at once ($counted), over FLOOR_MAX_MACOS_JOBS, $max; lower a max-parallel"
fi

[ "$rc" -ne 0 ] || echo "check-macos-floor-limit: at most $total macOS jobs of one $NAME run at once ($counted); the limit is $max"
exit "$rc"
