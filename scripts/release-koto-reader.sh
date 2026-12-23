#!/usr/bin/env bash
#
# release-koto-reader.sh - name the koto release the shirabe binary's session
# reader comes from
#
# The shirabe binary compiles in koto's read-only session reader, the
# koto-session-reader crate, from a koto release tag pinned in
# crates/shirabe/Cargo.toml. The pin names the release tag's commit, since a
# tag can move and a commit can't, and names the tag in a comment beside it,
# since Cargo takes a tag or a rev but not both. This check reads that pin and
# the lock file's entry for the crate, and fails unless both name the same
# commit:
#
#   - crates/shirabe/Cargo.toml has one koto-session-reader line, an inline
#     git dependency on https://github.com/tsukumogami/koto with
#     rev = "<full commit hash>", no tag, branch or path, and the comment
#     # vX.Y.Z after the table;
#   - scripts/koto-release-tags.txt lists that tag once, with the commit the
#     published tag points at, and that commit is the rev: an untagged rev,
#     or a rev whose comment names another tag, is refused;
#   - Cargo.lock has one [[package]] named koto-session-reader, whose source
#     is git+https://github.com/tsukumogami/koto?rev=<commit>#<commit>, both
#     the pinned commit.
#
# The tags file is the record that the commit is the published tag's, read
# without the network; the change that moves the pin adds the tag's row,
# checked against koto's published tag.
#
# On success it prints the one line the release notes carry, the tag taken
# from the comment:
#
#   koto session reader: koto vX.Y.Z (<first 8 characters of the commit>)
#
# Declared as a release check in .claude/shirabe-extensions/release.md. It
# reads the three files and nothing else: no network, no cargo, no koto.
#
# Usage:
#   scripts/release-koto-reader.sh [<repository root>]
#
# The root defaults to the repository this script is in.
#
# Exit codes:
#   0 -- the pin and the lock agree; the line is printed
#   1 -- a file is missing, or the pin or the lock isn't in the form above;
#        the reason is on stderr
#   2 -- a usage error
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -euo pipefail

KOTO_REPO="https://github.com/tsukumogami/koto"
CRATE="koto-session-reader"

die() {
    echo "release-koto-reader: $*" >&2
    exit 1
}

case "$#" in
    0) ROOT=$(cd "$(dirname "$0")/.." && pwd) ;;
    1) ROOT=$1 ;;
    *)
        echo "usage: scripts/release-koto-reader.sh [<repository root>]" >&2
        exit 2
        ;;
esac

MANIFEST="$ROOT/crates/shirabe/Cargo.toml"
LOCK="$ROOT/Cargo.lock"
TAGS="$ROOT/scripts/koto-release-tags.txt"
[ -f "$MANIFEST" ] || die "no manifest at $MANIFEST"
[ -f "$LOCK" ] || die "no lock file at $LOCK"

# -- the pin --------------------------------------------------------------------

dep=$(grep -E "^[[:space:]]*${CRATE}[[:space:]]*=" "$MANIFEST" || true)
count=$(grep -c . <<<"$dep" || true)
[ "$count" = 1 ] || die "crates/shirabe/Cargo.toml has $count $CRATE dependency lines, not one"

# field <key>: the quoted value of <key> in the dependency's inline table.
field() {
    sed -nE "s/.*[{,][[:space:]]*$1[[:space:]]*=[[:space:]]*\"([^\"]*)\".*/\\1/p" <<<"$dep"
}

for key in branch tag path; do
    if grep -Eq "[{,][[:space:]]*${key}[[:space:]]*=" <<<"$dep"; then
        die "$CRATE is pinned by $key in crates/shirabe/Cargo.toml; pin it by a koto release tag's commit (rev)"
    fi
done
git_url=$(field git)
[ "$git_url" = "$KOTO_REPO" ] ||
    die "$CRATE in crates/shirabe/Cargo.toml isn't a git dependency on $KOTO_REPO: $dep"
rev=$(field rev)
grep -Eq '^[0-9a-f]{40}$' <<<"$rev" ||
    die "$CRATE in crates/shirabe/Cargo.toml has no rev = \"<full commit hash>\": $dep"
# The tag the commit is, from the comment after the inline table.
tag=$(sed -nE 's/^[^#]*\}[[:space:]]*#[[:space:]]*(v[0-9]+\.[0-9]+\.[0-9]+)[[:space:]]*$/\1/p' <<<"$dep")
[ -n "$tag" ] ||
    die "$CRATE in crates/shirabe/Cargo.toml has no # vX.Y.Z comment naming the release tag: $dep"

# -- the tag --------------------------------------------------------------------

# The rev must be the commit the named release tag points at, as the tags
# file records it: an untagged commit, or one whose comment names another
# tag, is refused.
[ -f "$TAGS" ] || die "no release tags file at $TAGS"
tagged=$(awk -v want="$tag" '$1 == want { print $2 }' "$TAGS")
[ -n "$tagged" ] ||
    die "crates/shirabe/Cargo.toml names $tag, which scripts/koto-release-tags.txt doesn't list"
[ "$(grep -c . <<<"$tagged")" = 1 ] ||
    die "scripts/koto-release-tags.txt lists $tag more than once"
grep -Eq '^[0-9a-f]{40}$' <<<"$tagged" ||
    die "scripts/koto-release-tags.txt has no full commit hash for $tag"
[ "$tagged" = "$rev" ] ||
    die "crates/shirabe/Cargo.toml pins $rev, but $tag points at $tagged"

# -- the lock -------------------------------------------------------------------

# The source of every [[package]] named after the crate, one per line.
sources=$(awk -v want="\"$CRATE\"" '
    /^\[\[package\]\]/ { in_pkg = 1; name = ""; next }
    /^\[/ { in_pkg = 0; next }
    in_pkg && $1 == "name" && $2 == "=" { name = $3; next }
    in_pkg && name == want && $1 == "source" && $2 == "=" { gsub(/"/, "", $3); print $3 }
' "$LOCK")
count=$(grep -c . <<<"$sources" || true)
[ "$count" = 1 ] || die "Cargo.lock has $count $CRATE sources, not one"

expected="git+$KOTO_REPO?rev=$rev#$rev"
[ "$sources" = "$expected" ] ||
    die "Cargo.lock's $CRATE source is $sources; crates/shirabe/Cargo.toml pins $KOTO_REPO at $rev"
sha=$rev

printf 'koto session reader: koto %s (%s)\n' "$tag" "${sha:0:8}"
