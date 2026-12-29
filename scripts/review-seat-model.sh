#!/usr/bin/env bash
# review-seat-model.sh -- the model a review seat has to run on here, or none.
#
# Usage: review-seat-model.sh [--workspace] [<directory>]
#        review-seat-model.sh --text <file>
#
# A workspace, or a repository in it, names the model with one header line in
# its CLAUDE.md:
#
#   ## Review Seat Model: opus
#
# The value is fable, opus, sonnet or haiku, in any case. It names a model
# family: `opus` is met by every Opus version. Without the header no model is
# required. A seat that names its reviewer's agent id is still checked against
# that reviewer's log.
#
# Prints one line: `<model> workspace`, `<model> repository`, or `none`.
# The panel instructions (references/review-seat-commissioning.md),
# review-round.sh and land-check.sh all read the rule here, so a round is
# recorded and landed by one order:
#
#   1. the workspace: CLAUDE.md at the niwa instance root, the nearest
#      directory at or above <directory> (default: the current one) that holds
#      .niwa/instance.json;
#   2. the repository, only when the workspace names no model.
#
# The workspace wins on purpose. The rule says which reviews the workspace
# trusts, so a repository can neither lower it nor raise it; it can set one
# only where the workspace has none.
#
# A pull request can't change its own rule: with a directory, the repository's
# CLAUDE.md is read as it stands at the merge-base of HEAD with origin's
# default branch, not from the working tree. The land step has no checkout: it
# asks with --workspace first, which reads step 1 alone, and then with --text
# for the CLAUDE.md it read from GitHub at the pull request's base branch. A
# workspace's rule the round was recorded under goes before that one.
#
# The repository's CLAUDE.local.md is never read: the land step couldn't see
# a worker's copy, so the two steps would disagree. When that file carries the
# header, a line on stderr says that it has no effect and where it belongs.
# A CLAUDE.md that is a link to another file of the repository is followed,
# since the land step gets that file's content from GitHub, too. A link to a
# second link isn't followed further. One that leads to no file of the
# repository names no model, in both steps. A line on stderr also says when
# origin is there but its default branch, or a merge-base with it, isn't, so
# that the repository's rule couldn't be read.
#
# Exit codes: 0 printed; 2 the header is there with another value, with none,
# or more than once, or a file couldn't be read (a line on stderr says which,
# and nothing is printed: a misspelt rule is never read as no rule); 64 usage.
#
# Written for the bash 3.2 floor.
set -uo pipefail

PROG=review-seat-model
HERE=$(cd "$(dirname "$0")" && pwd)
NAME='Review Seat Model'
# shellcheck source=lib/claude-md-header.sh
. "$HERE/lib/claude-md-header.sh" || exit 2
# shellcheck source=lib/default-remote-ref.sh
. "$HERE/lib/default-remote-ref.sh" || exit 2

usage() { sed -n '/^# Usage:/,/^#$/p' "$0" | sed -e '/^#$/d' -e 's/^# \{0,1\}//' >&2; exit 64; }

# answer <status> <value> <from>: end with the rule when the header was read,
# go on when it isn't there.
answer() {
    local v
    case "$1" in
        0) ;;
        1) return 0 ;;
        *) echo "$PROG: the $3's CLAUDE.md can't be used for the review seats' model" >&2; exit 2 ;;
    esac
    v=$(printf '%s' "$2" | LC_ALL=C tr '[:upper:]' '[:lower:]')
    case "$v" in
        fable|opus|sonnet|haiku) printf '%s %s\n' "$v" "$3"; exit 0 ;;
    esac
    echo "$PROG: the $3's CLAUDE.md says \"## $NAME: $2\"; the model has to be fable, opus, sonnet or haiku" >&2
    exit 2
}

ONLY= TEXT= DIR=
case "${1-}" in
    --text) [ $# -eq 2 ] && [ -n "$2" ] || usage; TEXT=$2 ;;
    --workspace) ONLY=workspace; shift ;;
esac
if [ -n "$TEXT" ]; then
    [ -r "$TEXT" ] || { echo "$PROG: can't read $TEXT" >&2; exit 2; }
    V=$(claude_md_header "$NAME" "$TEXT")
    answer $? "$V" repository
    echo none
    exit 0
fi
[ $# -le 1 ] || usage
case "${1-}" in -*) usage ;; esac
DIR=${1:-$PWD}
DIR=$(cd "$DIR" 2>/dev/null && pwd) || { echo "$PROG: ${1:-$PWD} is not a directory" >&2; exit 2; }

TOP=$(git -C "$DIR" rev-parse --show-toplevel 2>/dev/null) || TOP=
if [ -z "$ONLY" ] && [ -n "$TOP" ]; then
    claude_md_header "$NAME" "$TOP/CLAUDE.local.md" >/dev/null 2>&1
    [ $? -eq 1 ] || echo "$PROG: the \"## $NAME:\" line in this repository's CLAUDE.local.md has no effect; it belongs in the workspace's CLAUDE.md or in the repository's committed CLAUDE.md" >&2
fi

ROOT=$DIR
while [ ! -f "$ROOT/.niwa/instance.json" ] && [ "$ROOT" != / ]; do ROOT=$(dirname "$ROOT"); done
if [ -f "$ROOT/.niwa/instance.json" ]; then
    V=$(claude_md_header "$NAME" "$ROOT/CLAUDE.md")
    answer $? "$V" workspace
fi
[ -z "$ONLY" ] && [ -n "$TOP" ] || { echo none; exit 0; }

if REF=$(default_remote_ref "$DIR") && AT=$(git -C "$DIR" merge-base HEAD "$REF" 2>/dev/null); then
    FILE=CLAUDE.md
    case "$(git -C "$TOP" ls-tree "$AT" CLAUDE.md)" in
        # With ./ in front git resolves a ".." in the path, but it would read
        # an absolute path as one inside the repository.
        120000\ *) FILE=$(git -C "$TOP" show "$AT:CLAUDE.md"); case "$FILE" in /*) ;; *) FILE=./$FILE ;; esac ;;
    esac
    V=$(cd "$TOP" && claude_md_header_at "$AT" "$NAME" "$FILE")
    answer $? "$V" repository
elif git -C "$DIR" remote get-url origin >/dev/null 2>&1; then
    echo "$PROG: this checkout shares no commit with origin's default branch that it knows of, so the repository's rule wasn't read; the land step reads it from GitHub" >&2
fi
echo none
