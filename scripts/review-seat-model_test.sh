#!/usr/bin/env bash
# review-seat-model_test.sh -- review-seat-model.sh prints the model review
# seats have to run on, and where it was set: the workspace's CLAUDE.md first,
# the repository's committed one only when the workspace names none, and never
# the working tree's or CLAUDE.local.md's.
#
# Usage: bash scripts/review-seat-model_test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
RM="$HERE/review-seat-model.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/review-seat-model-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
# has <label> <text> <words>: the text holds the words.
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "no [$3] in [$2]" ;; esac; }
# rule <args>: its exit code and what it printed; stderr in $T/err.
rule() { local out rc; out=$(bash "$RM" "$@" 2> "$T/err"); rc=$?; printf '%s %s' "$rc" "$out"; }

WS="$T/ws" R="$T/ws/repo"
mkdir -p "$WS/.niwa" "$R/sub"
printf '{}' > "$WS/.niwa/instance.json"
git init -q "$R"
git -C "$R" config user.name t; git -C "$R" config user.email t@example.com; git -C "$R" config commit.gpgsign false
git -C "$R" remote add origin git@github.com:acme/widgets.git
# base <text>: the default branch's CLAUDE.md; the branch under test is on it.
base() {
    printf '%s\n' "$1" > "$R/CLAUDE.md"
    git -C "$R" add CLAUDE.md && git -C "$R" commit -q --allow-empty -m base
    git -C "$R" update-ref refs/remotes/origin/main HEAD
}
workspace() { printf '%s\n' "$1" > "$WS/CLAUDE.md"; }

base '# widgets'; workspace '# ws'
eq "no header anywhere: none" "0 none" "$(rule "$R")"
eq "  ... with nothing on stderr" "" "$(cat "$T/err")"
rm "$WS/CLAUDE.md"
eq "no workspace CLAUDE.md: none" "0 none" "$(rule "$R")"

workspace '## Review Seat Model: opus'
eq "the workspace's header" "0 opus workspace" "$(rule "$R")"
eq "  ... from a folder further down" "0 opus workspace" "$(rule "$R/sub")"
eq "  ... from the current directory" "opus workspace" "$(cd "$R" && bash "$RM")"
workspace '## Review Seat Model: Opus'
eq "the value in another case" "0 opus workspace" "$(rule "$R")"

base '## Review Seat Model: sonnet'
eq "the workspace's opus wins over the repository's sonnet" "0 opus workspace" "$(rule "$R")"
workspace '## Review Seat Model: sonnet'; base '## Review Seat Model: opus'
eq "the workspace's sonnet wins over the repository's opus, too" "0 sonnet workspace" "$(rule "$R")"
workspace '# ws'
eq "the repository's counts when the workspace names none" "0 opus repository" "$(rule "$R")"
eq "  ... and --workspace leaves it out" "0 none" "$(rule --workspace "$R")"

printf '## Review Seat Model: haiku\n' > "$R/CLAUDE.md"
eq "an uncommitted edit changes nothing" "0 opus repository" "$(rule "$R")"
git -C "$R" commit -q -am 'edit the rule'
eq "a branch that edits its own rule changes nothing" "0 opus repository" "$(rule "$R")"

base '# widgets'
printf '## Review Seat Model: opus\n' > "$R/CLAUDE.local.md"
eq "CLAUDE.local.md isn't read" "0 none" "$(rule "$R")"
has "  ... and stderr says so" "$(cat "$T/err")" "CLAUDE.local.md has no effect"
workspace '## Review Seat Model: sonnet'
eq "  ... nor when the workspace names a model" "0 sonnet workspace" "$(rule "$R")"
has "  ... which stderr says, too" "$(cat "$T/err")" "CLAUDE.local.md has no effect"
eq "  ... while --workspace reads neither" "0 sonnet workspace " "$(rule --workspace "$R") $(cat "$T/err")"
workspace '# ws'
rm "$R/CLAUDE.local.md"

printf '## Review Seat Model: opus\n' > "$R/AGENTS.md"
rm "$R/CLAUDE.md" && ln -s ./AGENTS.md "$R/CLAUDE.md"
git -C "$R" add AGENTS.md CLAUDE.md && git -C "$R" commit -q -m link && git -C "$R" update-ref refs/remotes/origin/main HEAD
eq "a CLAUDE.md that is a link to another file: that file's header" "0 opus repository" "$(rule "$R")"
rm "$R/CLAUDE.md" && ln -s sub/../AGENTS.md "$R/CLAUDE.md"
git -C "$R" add CLAUDE.md && git -C "$R" commit -q -m link && git -C "$R" update-ref refs/remotes/origin/main HEAD
eq "  ... also with .. in the link" "0 opus repository" "$(rule "$R")"
rm "$R/AGENTS.md" && git -C "$R" rm -q --cached AGENTS.md
printf '## Review Seat Model: opus\n' > "$WS/outside.md"
for to in missing.md ../outside.md "$WS/outside.md"; do
    rm "$R/CLAUDE.md" && ln -s "$to" "$R/CLAUDE.md"
    git -C "$R" add CLAUDE.md && git -C "$R" commit -q -m link && git -C "$R" update-ref refs/remotes/origin/main HEAD
    eq "  ... a link to ${to##*/}, which the repository doesn't hold: none, as at landing" "0 none" "$(rule "$R")"
done
rm "$R/CLAUDE.md"

for v in opsu 'opus 5' ''; do
    workspace "## Review Seat Model: $v"
    eq "the value [$v]: exit 2, nothing printed" "2 " "$(rule "$R")"
    has "  ... naming the workspace" "$(cat "$T/err")" "workspace's CLAUDE.md"
done
workspace '## Review Seat Model: opus
## Review Seat Model: opus'
eq "the header twice: exit 2" "2 " "$(rule "$R")"
workspace '# ws'; base '## Review Seat Model: opsu'
eq "a misspelt repository value: exit 2" "2 " "$(rule "$R")"
has "  ... naming the repository" "$(cat "$T/err")" "repository's CLAUDE.md"

base '## Review Seat Model: opus'
git -C "$R" update-ref -d refs/remotes/origin/main
eq "a checkout without origin's default branch: none" "0 none" "$(rule "$R")"
has "  ... and stderr says the repository's rule wasn't read" "$(cat "$T/err")" "wasn't read"
mkdir "$T/plain"
eq "outside a checkout and a workspace: none" "0 none" "$(rule "$T/plain")"

printf '# x\n## Review Seat Model: opus\n' > "$T/text"
eq "--text reads the file given, as the repository's" "0 opus repository" "$(rule --text "$T/text")"
printf '# x\n' > "$T/text"; eq "  ... none in it" "0 none" "$(rule --text "$T/text")"
printf '## Review Seat Model: x\n' > "$T/text"; eq "  ... another value: exit 2" "2 " "$(rule --text "$T/text")"
eq "  ... no such file: exit 2" "2 " "$(rule --text "$T/missing")"
eq "no such directory: exit 2" "2 " "$(rule "$T/missing")"
eq "an unknown flag: exit 64" "64 " "$(rule --all)"
eq "two directories: exit 64" "64 " "$(rule "$R" "$R")"

echo
echo "review-seat-model: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
