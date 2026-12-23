#!/usr/bin/env bash
#
# release-plugin-pin-check.sh - after a release, check that the workspace's
# shirabe plugin installs moved to the released version
#
# Sessions run shirabe from a plugin marketplace pinned to a release tag, so
# each release has to re-add the marketplace at the new tag: a pinned ref
# never moves on a refresh. `niwa apply`, the After release command before
# this one, does that for every instance of the workspace: it registers the
# marketplace at `tsukumogami/shirabe#<newest stable tag>` and updates the
# instance's shirabe@shirabe install to it. When Claude Code refuses the pin
# (a user-level declaration of the marketplace with another source, a failed
# clone), niwa only warns and the apply still succeeds, so the release would
# finish with sessions on the previous version. This check is what stops it.
# niwa's side lives in its internal/cli/dispatch_plugins.go (the local-scope
# pin and update) and internal/workspace/workspace_context.go (the newest
# stable tag).
#
# niwa never pins a prerelease, so a prerelease cut leaves every install on
# the last stable release by design: for a prerelease RELEASE_VERSION the
# check prints why and passes without reading anything.
#
# It reads `claude plugin list --json`, which writes nothing, and looks at
# every shirabe@shirabe install that a session in this workspace can load:
# one at user scope, and one at local or project scope whose projectPath is an
# absolute directory under RELEASE_WORKSPACE_ROOT. A projectPath that no longer exists
# (a removed instance) is skipped. It passes only when at least one install
# is found and every one reports RELEASE_VERSION, and prints one line:
#
#   shirabe plugin: <n> installs at <version>
#
# Otherwise it names each install that didn't move, with its scope, version
# and project, and exits 1, which stops the After release list.
#
# Declared under `## After release` in .claude/shirabe-extensions/release.md.
#
# Usage:
#   scripts/release-plugin-pin-check.sh
#
# Environment:
#   RELEASE_VERSION          the version just published, X.Y.Z or X.Y.Z-<pre>
#   RELEASE_WORKSPACE_ROOT   the niwa workspace root the release re-applied
#   RELEASE_DRY_RUN          1 to print what it would read and run nothing
#   RELEASE_CLAUDE_BIN       the claude to run (default: claude on PATH)
#
# Exit codes:
#   0 -- every install found is at RELEASE_VERSION; the line is printed
#   1 -- an install is at another version, none was found, or claude's list
#        couldn't be read; each reason is on stderr
#   2 -- a usage error: an argument, or a missing or malformed variable
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -euo pipefail

PLUGIN=shirabe@shirabe

usage() {
    echo "release-plugin-pin-check: $*" >&2
    exit 2
}

die() {
    echo "release-plugin-pin-check: $*" >&2
    exit 1
}

[ "$#" -eq 0 ] || usage "takes no arguments"

VERSION=${RELEASE_VERSION:-}
ROOT=${RELEASE_WORKSPACE_ROOT:-}
DRY_RUN=${RELEASE_DRY_RUN:-0}
CLAUDE=${RELEASE_CLAUDE_BIN:-claude}

grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$' <<<"$VERSION" ||
    usage "RELEASE_VERSION [$VERSION] isn't X.Y.Z or X.Y.Z-<pre>"
[ -n "$ROOT" ] || usage "RELEASE_WORKSPACE_ROOT is empty: not in a niwa workspace"
[ -d "$ROOT" ] || usage "RELEASE_WORKSPACE_ROOT [$ROOT] isn't a directory"
case "$DRY_RUN" in 0|1) ;; *) usage "RELEASE_DRY_RUN is not 0 or 1: $DRY_RUN" ;; esac
ROOT=$(cd -- "$ROOT" && pwd -P)

case "$VERSION" in
    *-*)
        printf '%s plugin: %s is a prerelease; niwa pins the newest stable tag, so there is nothing to check\n' \
            shirabe "$VERSION"
        exit 0
        ;;
esac

if [ "$DRY_RUN" = 1 ]; then
    printf 'dry run: would read `%s plugin list --json` and require every %s install under %s at %s\n' \
        "$CLAUDE" "$PLUGIN" "$ROOT" "$VERSION"
    exit 0
fi

command -v jq >/dev/null 2>&1 || die "jq isn't on PATH"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/release-plugin-pin-check.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

if ! "$CLAUDE" plugin list --json </dev/null >"$TMP/list.json" 2>"$TMP/list.err"; then
    sed 's/^/  /' "$TMP/list.err" >&2
    die "\`$CLAUDE plugin list --json\` failed, so the plugin version can't be checked"
fi
# One line per install of the plugin: scope, version and projectPath joined by
# the unit separator, which unlike a tab keeps an empty field in `read`.
if ! jq -r --arg id "$PLUGIN" '
        if type != "array" then error("not a list") else . end
        | .[] | select(.id == $id)
        | [(.scope // ""), (.version // ""), (.projectPath // "")]
        | map(tostring | gsub("[\u0000-\u001f]"; "")) | join("\u001f")
    ' "$TMP/list.json" >"$TMP/installs" 2>/dev/null; then
    die "\`$CLAUDE plugin list --json\` didn't print a list of installs"
fi

found=0
lagging=0
user_lagging=0
US=$(printf '\037')
while IFS="$US" read -r scope version project; do
    case "$scope" in
        user) where="user scope" ;;
        local|project)
            # Only an absolute path names an instance: `cd -` would go to
            # OLDPWD and a relative path depends on where the check runs.
            case "$project" in /*) ;; *) continue ;; esac
            [ -d "$project" ] || continue
            real=$(cd -- "$project" && pwd -P)
            case "$real/" in "$ROOT"/*) ;; *) continue ;; esac
            where="$scope scope in $real"
            ;;
        *) continue ;;
    esac
    found=$((found + 1))
    if [ "$version" != "$VERSION" ]; then
        echo "release-plugin-pin-check: $PLUGIN at ${version:-no version} ($where), not $VERSION" >&2
        lagging=$((lagging + 1))
        if [ "$scope" = user ]; then
            user_lagging=$((user_lagging + 1))
        fi
    fi
done <"$TMP/installs"

if [ "$found" -eq 0 ]; then
    die "no $PLUGIN install at user scope or under $ROOT: the marketplace pin to v$VERSION can't be confirmed"
fi
if [ "$lagging" -gt 0 ]; then
    # niwa apply pins and updates local-scope installs only, so it can't move
    # a user-scope one: the retry names whoever can move each kind that lagged.
    # lagging > 0, so at least one of the two branches below sets retry.
    retry=
    if [ "$user_lagging" -lt "$lagging" ]; then
        retry="Read niwa apply's warnings, fix the cause, and run niwa apply and this check again"
    fi
    if [ "$user_lagging" -gt 0 ]; then
        retry="${retry:+$retry. }niwa apply doesn't move a user-scope install: its owner updates it to $VERSION, then run this check again"
    fi
    die "$lagging of $found $PLUGIN installs didn't move to $VERSION: the marketplace wasn't re-added at v$VERSION for them. $retry"
fi
printf 'shirabe plugin: %s installs at %s\n' "$found" "$VERSION"
