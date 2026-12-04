#!/usr/bin/env bash
# release-koto-reader_test.sh -- test harness for scripts/release-koto-reader.sh.
#
# Each case writes a throwaway repository root holding a
# crates/shirabe/Cargo.toml, a Cargo.lock and a scripts/koto-release-tags.txt,
# runs the check against it, and reads its exit code and output:
#
#   a rev that is its tag's commit, the lock agreeing -> exit 0, the release line
#   a tag pin, a branch pin, a path dependency        -> exit 1
#   a rev that isn't a full commit hash               -> exit 1
#   a rev pin with no # vX.Y.Z comment                -> exit 1
#   an untagged rev (its tag not in the tags file)    -> exit 1
#   a rev whose comment names another tag             -> exit 1
#   a lock at another commit than the manifest pins   -> exit 1
#   a lock still at a tag source                      -> exit 1
#   the repository's own files                        -> exit 0, the release line
#
# Usage: bash scripts/release-koto-reader_test.sh
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CHECK="$SCRIPT_DIR/release-koto-reader.sh"
BASH_BIN=$(command -v "${BASH:-bash}")

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/release-koto-reader-test.XXXXXX") || exit 1
T=$(cd "$T" && pwd -P) || exit 1
cleanup() { case "${T:-}" in */release-koto-reader-test.*) rm -rf "$T" ;; esac; return 0; }
ktg_on_exit cleanup

REPO="https://github.com/tsukumogami/koto"
SHA="0123456789abcdef0123456789abcdef01234567"
OTHER="fedcba9876543210fedcba9876543210fedcba98"
# The tags file every fixture gets unless a case writes its own: v0.47.0 at
# $SHA, v0.46.0 at $OTHER.
TAGS_BODY="# <tag> <commit>
v0.46.0 $OTHER
v0.47.0 $SHA"

# fixture <dependency line> <lock source> [<tags file body>]: writes the
# manifest, the lock and the tags file under $T/root.
fixture() {
    rm -rf "$T/root"
    mkdir -p "$T/root/crates/shirabe" "$T/root/scripts" || exit 1
    printf '%s\n' "${3-$TAGS_BODY}" >"$T/root/scripts/koto-release-tags.txt"
    cat >"$T/root/crates/shirabe/Cargo.toml" <<EOF
[package]
name = "shirabe"

[dependencies]
libc = "0.2"
$1
EOF
    cat >"$T/root/Cargo.lock" <<EOF
version = 4

[[package]]
name = "koto-session-reader"
version = "0.42.0"
source = "$2"
dependencies = [
 "anyhow",
]

[[package]]
name = "shirabe"
version = "0.0.0"
dependencies = [
 "koto-session-reader",
]
EOF
}

run() {
    OUT=$("$BASH_BIN" "$CHECK" "$@" 2>&1)
    RC=$?
}

PINNED="koto-session-reader = { git = \"$REPO\", rev = \"$SHA\" } # v0.47.0"
LOCKED="git+$REPO?rev=$SHA#$SHA"

fixture "$PINNED" "$LOCKED"
run "$T/root"
if [ "$RC" -eq 0 ] && [ "$OUT" = "koto session reader: koto v0.47.0 (01234567)" ]; then
    pass "a rev that is its tag's commit, the lock agreeing, passes and names the release"
else
    fail "a rev that is its tag's commit did not pass (rc=$RC): $OUT"
fi

# refused <what> <dependency line> <lock source> <text the reason holds>
#   [<tags file body>]
refused() {
    if [ "$#" -ge 5 ]; then fixture "$2" "$3" "$5"; else fixture "$2" "$3"; fi
    run "$T/root"
    if [ "$RC" -eq 1 ] && grep -qF -- "$4" <<<"$OUT"; then
        pass "$1 is refused"
    else
        fail "$1 was not refused (rc=$RC): $OUT"
    fi
}

refused "a tag pin" \
    "koto-session-reader = { git = \"$REPO\", tag = \"v0.47.0\" } # v0.47.0" \
    "git+$REPO?tag=v0.47.0#$SHA" "pinned by tag"
refused "a branch pin" \
    "koto-session-reader = { git = \"$REPO\", branch = \"main\" } # v0.47.0" \
    "git+$REPO?branch=main#$SHA" "pinned by branch"
refused "a rev pin that also names a tag" \
    "koto-session-reader = { git = \"$REPO\", rev = \"$SHA\", tag = \"v0.47.0\" } # v0.47.0" \
    "$LOCKED" "pinned by tag"
refused "a path dependency" \
    'koto-session-reader = { path = "../koto/koto-session-reader" } # v0.47.0' \
    "$LOCKED" "pinned by path"
refused "a git dependency on another repository" \
    "koto-session-reader = { git = \"https://github.com/someone/koto\", rev = \"$SHA\" } # v0.47.0" \
    "$LOCKED" "isn't a git dependency on $REPO"
refused "a rev that isn't a full commit hash" \
    "koto-session-reader = { git = \"$REPO\", rev = \"0123abc\" } # v0.47.0" \
    "git+$REPO?rev=0123abc#$SHA" 'no rev = "<full commit hash>"'
refused "a rev pin with no tag comment" \
    "koto-session-reader = { git = \"$REPO\", rev = \"$SHA\" }" \
    "$LOCKED" "no # vX.Y.Z comment"
refused "a rev pin whose comment isn't a release tag" \
    "koto-session-reader = { git = \"$REPO\", rev = \"$SHA\" } # latest" \
    "$LOCKED" "no # vX.Y.Z comment"
refused "an untagged rev, its comment naming a tag the tags file lacks" \
    "koto-session-reader = { git = \"$REPO\", rev = \"$SHA\" } # v0.48.0" \
    "$LOCKED" "names v0.48.0, which scripts/koto-release-tags.txt doesn't list"
refused "an untagged rev, its tag at another commit" \
    "$PINNED" "$LOCKED" "but v0.47.0 points at $OTHER" "v0.47.0 $OTHER"
refused "a rev whose comment names another tag" \
    "koto-session-reader = { git = \"$REPO\", rev = \"$SHA\" } # v0.46.0" \
    "$LOCKED" "but v0.46.0 points at $OTHER"
refused "a tags file listing the tag twice" \
    "$PINNED" "$LOCKED" "lists v0.47.0 more than once" "v0.47.0 $SHA
v0.47.0 $SHA"
refused "a tags file with no full commit hash for the tag" \
    "$PINNED" "$LOCKED" "no full commit hash for v0.47.0" "v0.47.0 0123abc"
refused "a lock at another commit than the manifest pins" \
    "$PINNED" "git+$REPO?rev=$OTHER#$OTHER" "pins $REPO at $SHA"
refused "a lock whose resolved commit differs from its rev" \
    "$PINNED" "git+$REPO?rev=$SHA#$OTHER" "pins $REPO at $SHA"
refused "a lock still at a tag source" \
    "$PINNED" "git+$REPO?tag=v0.47.0#$SHA" "pins $REPO at $SHA"

fixture "$PINNED" "$LOCKED"
rm "$T/root/scripts/koto-release-tags.txt"
run "$T/root"
if [ "$RC" -eq 1 ] && grep -qF "no release tags file" <<<"$OUT"; then
    pass "a root without the tags file is refused"
else
    fail "a root without the tags file was not refused (rc=$RC): $OUT"
fi

fixture "" "$LOCKED"
run "$T/root"
if [ "$RC" -eq 1 ] && grep -qF "has 0 koto-session-reader dependency lines" <<<"$OUT"; then
    pass "a manifest without the dependency is refused"
else
    fail "a manifest without the dependency was not refused (rc=$RC): $OUT"
fi

run "$T/root" extra
if [ "$RC" -eq 2 ]; then
    pass "a second argument is a usage error"
else
    fail "a second argument was not a usage error (rc=$RC): $OUT"
fi

# The repository's own pin and lock agree.
run
if [ "$RC" -eq 0 ] && grep -qE '^koto session reader: koto v[0-9]+\.[0-9]+\.[0-9]+ \([0-9a-f]{8}\)$' <<<"$OUT"; then
    pass "the repository's own pin and lock name one release"
else
    fail "the repository's own pin and lock did not pass (rc=$RC): $OUT"
fi

echo
echo "release-koto-reader_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
