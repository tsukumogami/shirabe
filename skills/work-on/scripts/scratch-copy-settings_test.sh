#!/usr/bin/env bash
# scratch-copy-settings_test.sh -- scratch-copy.sh on folders that hold .claude
# or .niwa on disk
# Part of the work-on skill
#
# These cases run in hosted CI only. scratch-copy_test.sh has the rest, and
# checks what is left out by listing it.
#
# Usage: scratch-copy-settings_test.sh
#
# Exit codes:
#   0  -- all cases pass
#   1  -- one or more cases failed
#   87 -- skipped: not in CI

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
[ -n "${CI:-}" ] || suite_skip "these cases run in hosted CI only"

HERE=$(cd "$(dirname "$0")" && pwd)
SCRATCH="$HERE/scratch-copy.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS: $1"; }
no() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; [ $# -lt 2 ] || printf '  %s\n' "$2"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) ok "$1" ;; *) no "$1" "no [$2] in: $3" ;; esac; }

W=$(mktemp -d) || { echo "FAIL: could not create a temporary directory"; exit 1; }
W=$(cd "$W" && pwd -P)
ktg_on_exit 'cd "$HERE" && rm -rf "$W"'
export HOME="$W/home" XDG_STATE_HOME="$W/state" GIT_CONFIG_NOSYSTEM=1 TMPDIR="$W/tmp"
mkdir -p "$HOME" "$TMPDIR"

R="$W/repo"
mkdir -p "$R/.claude" "$R/.niwa" "$R/dir/.claude/deep" "$R/dir/deep/.niwa" "$R/.claude-plugin" && cd "$R" || exit 1
git init -q -b main .
git config user.email t@example.com
git config user.name t
for f in file .claude/settings.json .niwa/a dir/.claude/deep/b dir/deep/.niwa/c dir/deep/d .claude-plugin/e; do
    echo x > "$f"
done
ln -s ../.claude dir/deep/.claude
git add -f . && git commit -q -m settings

C=$("$SCRATCH" make HEAD)
[ -d "$C" ] || { no "make: the copy is a folder"; exit 1; }
eq "make: neither folder is written, at any depth" ".claude-plugin/e dir/deep/d file " \
    "$(cd "$C" && find . ! -type d | cut -c3- | sort | tr '\n' ' ')"
eq "make: nor an empty one" "" "$(find "$C" -name .claude -o -name .niwa)"
eq "make: the repository keeps its own" "" "$(git status --porcelain)"

for p in .claude .niwa dir/.claude dir/deep/.niwa dir/.Claude; do
    mkdir "$C/$p" && echo mine > "$C/$p/theirs"
    OUT=$("$SCRATCH" remove "$C" 2>&1); RC=$?
    eq "remove: a copy that got $p since is refused" 2 "$RC"
    has "remove: and $p is named in full" "$C/$p" "$OUT"
    eq "remove: and stays whole" "x mine" "$(cat "$C/file") $(cat "$C/$p/theirs")"
    rm -rf "${C:?}/$p"
done
ln -s "$R/.claude" "$C/.claude"
OUT=$("$SCRATCH" remove "$C" 2>&1); RC=$?
eq "remove: a link named .claude is refused too" 2 "$RC"
rm "$C/.claude"

OUT=$("$SCRATCH" remove "$C" 2>&1); RC=$?
eq "remove: without them the copy goes" "0 removed=$C" "$RC $OUT"
eq "remove: and the repository still has its own" x "$(cat "$R/.claude/settings.json")"

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
