#!/usr/bin/env bash
# pinned-koto.sh -- run a command with one exact koto release first on PATH.
#
# Some suites of scripts/ci/build-and-test-hosted.list prove something about one koto
# release and no other: the ablation harness on shirabe's koto floor, the
# offload baseline on the release its hashes were computed under. The job
# that runs the list has the newest koto on PATH, so each such entry runs its
# command through this script, which puts the pinned binary first and refuses
# to go on unless `koto version` reports exactly the release asked for. It
# prints the version it found, so the log shows which koto a suite ran on.
#
# Usage: scripts/ci/pinned-koto.sh <key> <version> <command> [<argument>...]
#
#   <key>      the directory under SHIRABE_KOTO_PINS that holds the binary:
#              $SHIRABE_KOTO_PINS/<key>/koto. The job names a release's
#              directory after the release, and the floor's `floor`.
#   <version>  the release the binary must report, MAJOR.MINOR.PATCH
#
# SHIRABE_KOTO_PINS is set by the build-and-test-hosted job, which installs the
# binaries. Without it, a hosted run (GITHUB_ACTIONS=true) fails: a suite
# that needs a pinned koto must not pass on another. A local run uses the
# koto on PATH when it is exactly the release, and otherwise says the
# command was skipped through suite_skip (scripts/lib/suite-skip.sh), so a
# local run of the whole list reports the entry self-skipped rather than
# being stopped by a release the host doesn't have.
#
# Exit codes:
#   the command's own, once it runs
#   87 -- a local run without the release: skipped, with a SUITE-SKIPPED:
#         line saying why
#   1 -- the pinned binary is missing or reports another version
#   2 -- usage

set -uo pipefail
. "$(dirname "$0")/../lib/suite-skip.sh" || exit 1

if [ $# -lt 3 ]; then
    echo "usage: pinned-koto.sh <key> <version> <command> [<argument>...]" >&2
    exit 2
fi
key=$1
want=$2
shift 2
case "$key" in
    ""|*/*|.*) echo "pinned-koto: <key> is one directory name, not [$key]" >&2; exit 2 ;;
esac
case "$want" in
    ""|*[!0-9.]*) echo "pinned-koto: <version> is MAJOR.MINOR.PATCH, not [$want]" >&2; exit 2 ;;
esac

# reported: the release `koto version` prints, or nothing.
reported() {
    koto version 2>/dev/null | head -1 | sed -n 's/^koto v\{0,1\}\([0-9][0-9.]*\).*$/\1/p'
}

if [ -n "${SHIRABE_KOTO_PINS:-}" ]; then
    dir="$SHIRABE_KOTO_PINS/$key"
    if [ ! -x "$dir/koto" ]; then
        echo "pinned-koto: no koto binary at $dir/koto" >&2
        exit 1
    fi
    PATH="$dir:$PATH"
    export PATH
    got=$(reported)
    if [ "$got" != "$want" ]; then
        echo "pinned-koto: $dir/koto is ${got:-unknown}, expected exactly $want" >&2
        exit 1
    fi
elif [ "${GITHUB_ACTIONS:-}" = true ]; then
    echo "pinned-koto: SHIRABE_KOTO_PINS is not set, so koto $want is not provisioned; nothing ran" >&2
    exit 1
else
    got=$(reported)
    if [ "$got" != "$want" ]; then
        suite_skip "this needs koto $want exactly and the koto on PATH is ${got:-absent}; nothing ran"
    fi
fi

echo "koto on PATH: $want ($(command -v koto))"
exec "$@"
