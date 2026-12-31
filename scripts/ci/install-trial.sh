#!/usr/bin/env bash
# install-trial.sh -- run install.sh against the real releases on GitHub.
#
# Installs one older release by its version, then the newest one with no
# version given, each into a throwaway HOME, and compares the version asked for
# with the one the installed program reports. When none was named, the version
# asked for is the newest release as `gh release view` reads it. A version that
# can't be read never counts as equal.
#
# The newest release is read before and after its install. When the two differ,
# a release came out meanwhile and the comparison means nothing, so the trial
# runs that install once more, and fails if it happens again.
#
# install.sh runs under dash with SHELL unset, as in a container.
#
# It downloads and runs release programs, so it refuses to run anywhere but in
# GitHub Actions. scripts/ci/install-trial_test.sh covers its verdicts, with
# stand-ins for gh and curl.
#
# Usage: scripts/ci/install-trial.sh        (GH_TOKEN set, for gh)
# Exit:  0 both installs gave the version asked for, 1 one didn't or a read
#        failed, 2 not in GitHub Actions
set -uo pipefail

REPO=tsukumogami/shirabe
OLDER=v0.80.0

if [ "${GITHUB_ACTIONS:-}" != true ]; then
    echo "install-trial: runs in GitHub Actions only; nothing was installed" >&2
    exit 2
fi

ROOT=$(cd "$(dirname "$0")/../.." && pwd) || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/install-trial.XXXXXX") || exit 1
trap 'case "$T" in */install-trial.*) rm -rf "$T" ;; esac' EXIT

fail() { echo "install-trial: FAILED: $1" >&2; exit 1; }

command -v dash >/dev/null 2>&1 || fail "there is no dash on PATH"

# newest: sets NEWEST to the tag of the newest release.
newest() {
    NEWEST=$(gh release view --repo "$REPO" --json tagName --jq .tagName </dev/null) \
        || fail "reading the newest release with gh release view failed, so no version was compared"
    [ -n "$NEWEST" ] || fail "gh release view named no newest release, so no version was compared"
}

# install <folder name> [install.sh argument]...: sets INSTALL_RC and REPORTED,
# the version the installed program reports, empty when it can't be read.
install() {
    local home="$T/$1" line
    shift
    mkdir -p "$home" || fail "couldn't make a throwaway HOME"
    env -u SHELL -u INSTALL_DIR -u GH_TOKEN HOME="$home" dash "$ROOT/install.sh" "$@" </dev/null
    INSTALL_RC=$?
    REPORTED=""
    [ "$INSTALL_RC" = 0 ] || return 0
    line=$(env -u GH_TOKEN "$home/.shirabe/bin/shirabe" --version </dev/null) || line=""
    line=${line%%$'\n'*}
    case "$line" in "shirabe "?*) REPORTED=${line#shirabe } ;; esac
}

# compare <what was installed> <version asked for>
compare() {
    [ "$INSTALL_RC" = 0 ] \
        || fail "$1: install.sh stopped with exit $INSTALL_RC (its message is above), so no version was compared"
    [ -n "$REPORTED" ] || fail "$1: asked for $2, and the installed program's version couldn't be read"
    [ "$REPORTED" = "$2" ] || fail "$1: asked for $2, and the installed program reports $REPORTED"
    echo "install-trial: $1: asked for $2, and the installed program reports $REPORTED"
}

install older "--version=${OLDER#v}"
compare "a named release" "$OLDER"

for try in 1 2; do
    newest; before=$NEWEST
    install "newest-$try"
    newest
    if [ "$before" = "$NEWEST" ]; then
        compare "no version named" "$NEWEST"
        exit 0
    fi
    echo "install-trial: $NEWEST came out during try $try (it was $before before)"
done
fail "a release came out during both tries, so no version was compared"
