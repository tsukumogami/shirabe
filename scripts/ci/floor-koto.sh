#!/usr/bin/env bash
# floor-koto.sh -- run a command, having checked that the koto on PATH is
# shirabe's koto floor and no other release.
#
# The entries of scripts/ci/entry-floor.list prove that shirabe works on the
# oldest koto it supports. They prove it only when the koto they run on is
# that release: a newer koto passes the same suites and proves nothing. The
# job that runs the list installs the floor and asserts it once, before the
# first suite; each entry also runs its command through this script, so an
# entry carries the pin itself and can't pass on another koto whatever job
# ends up running it. It prints the floor and the koto it found, so a suite's
# log shows which koto it ran on.
#
# Usage: scripts/ci/floor-koto.sh [--floor-only] <command> [<argument>...]
#
# The floor is KOTO_FLOOR_RELEASE when the job set it (the setup-floor-koto
# action does), else what scripts/assert-koto-floor.sh --print-floor prints.
#
# A hosted run (GITHUB_ACTIONS=true) whose koto is missing or is any other
# release fails, and the command does not run. A local run says the koto on
# PATH is not the floor and runs the command anyway: the list is then a run
# of the floor's suites on the developer's koto, which is worth having, and
# the line says it is not a floor run.
#
# --floor-only is for a command that itself refuses any koto but the floor
# (scripts/check-koto-release.sh): on another koto a local run says the
# command was skipped through suite_skip (scripts/lib/suite-skip.sh), as
# scripts/ci/pinned-koto.sh does, so a local run of the whole list reports
# the entry self-skipped rather than failed by the release the host has. A
# hosted run is the same with or without the flag.
#
# Exit codes:
#   the command's own, once it runs
#   87 -- a local run of a --floor-only command without the floor: skipped,
#        with a SUITE-SKIPPED: line saying why
#   1 -- a hosted run whose koto is not exactly the floor, or the floor can't
#        be read
#   2 -- usage

set -uo pipefail
. "$(dirname "$0")/../lib/suite-skip.sh" || exit 1

floor_only=0
if [ "${1:-}" = "--floor-only" ]; then
    floor_only=1
    shift
fi
if [ $# -lt 1 ]; then
    echo "usage: floor-koto.sh [--floor-only] <command> [<argument>...]" >&2
    exit 2
fi

HERE=$(cd "$(dirname "$0")" && pwd)

floor=${KOTO_FLOOR_RELEASE:-}
if [ -z "$floor" ]; then
    floor=$(bash "$HERE/../assert-koto-floor.sh" --print-floor 2>/dev/null) || floor=""
fi
case "$floor" in
    ""|*[!0-9.]*)
        echo "floor-koto: cannot read the koto floor (KOTO_FLOOR_RELEASE, or scripts/assert-koto-floor.sh --print-floor): [$floor]" >&2
        exit 1
        ;;
esac

# The release `koto version` prints, or nothing.
got=$(koto version 2>/dev/null | head -1 | sed -n 's/^koto v\{0,1\}\([0-9][0-9.]*\).*$/\1/p')

if [ "$got" = "$floor" ]; then
    echo "koto floor: $floor; koto on PATH: $got ($(command -v koto))"
elif [ "${GITHUB_ACTIONS:-}" = true ]; then
    echo "floor-koto: koto on PATH is ${got:-absent}, expected exactly the floor, $floor; nothing ran" >&2
    exit 1
elif [ "$floor_only" = 1 ]; then
    suite_skip "this needs koto $floor exactly and the koto on PATH is ${got:-absent}; nothing ran"
else
    echo "floor-koto: koto on PATH is ${got:-absent}, not the floor, $floor; this is a local run, so the command runs on it and proves nothing about the floor"
fi

exec "$@"
