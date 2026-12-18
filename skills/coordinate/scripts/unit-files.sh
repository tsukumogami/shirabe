#!/usr/bin/env bash
# unit-files.sh -- the files a unit's record lists as its own, for the teardown
# act.
#
# teardown-act.sh commits a held unit's uncommitted work before it pushes, and
# adds beyond the tracked files only those the unit's record lists (the context
# key coord/unit_files/<topic>, one `<repo>/<path>` line each, <repo> the
# directory of the repository in the instance). The teardown pass runs this
# before its first ask, so the key is there when an act needs it
# (docs/designs/current/DESIGN-coordinator-teardown-question.md, Decision 3).
#
# Usage:
#   unit-files.sh --session <s> --topic <t>
#       Reads the unit's Holdings row (its repository and branch) and the
#       pull requests GitHub lists from that branch in that repository, merged,
#       open or closed, and adds every file they change to the key as
#       `<repository name>/<path>`. What the key already holds stays, so a list
#       a person or an earlier pass wrote is never narrowed. A row or a read
#       that can't be had writes nothing and exits 2: a unit with no list adds
#       no untracked file, and the held answer is then judged without one.
#       The pass reads an exit 2 as a list it can't trust, so nothing is
#       called scratch on it. That covers a row whose branch is empty or not
#       one this script reads, and a read that may be cut short: GitHub's
#       list stops at the --limit asked for and at 100 files a pull request,
#       so a page that fills either cap is taken as incomplete, never as the
#       whole list.
#       Prints one line, `unit-files: <n> files`. Exit 0 the key is as it should
#       be (also with no pull request); 2 a read failed or may be incomplete;
#       64 usage.
#
# Environment: KOTO and GH name the tools (tests); TEARDOWN_FETCH_SECS bounds
# the GitHub read (default 8). bash 3.2.
set -uo pipefail

PROG=unit-files
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"

KOTO="${KOTO:-koto}"
GH="${GH:-gh}"
FETCH_SECS="${TEARDOWN_FETCH_SECS:-8}"

usage() { sed -n '/^# Usage:/,/^# Environment:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
SESSION="" TOPIC=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION="$2"; shift 2 ;;
        --topic) [ $# -ge 2 ] || usage; TOPIC="$2"; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] && [ -n "$TOPIC" ] || usage
dc_valid_topic "$TOPIC" || usage

T=$(mktemp -d "${TMPDIR:-/tmp}/unit-files.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
fail() { printf '%s: %s\n' "$PROG" "$*" >&2; exit 2; }

ROW=$(dc_record_read "$SESSION" "$TOPIC") || fail "the unit's row can't be read"
REPO=$(printf '%s' "$ROW" | jq -r '.repo // ""')
BRANCH=$(printf '%s' "$ROW" | jq -r '.branch // ""')
grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' <<<"$REPO" || fail "the unit's row names no repository"
if [ -z "$BRANCH" ] || ! dc_valid_branch "$BRANCH"; then
    fail "the unit's row names no branch this script reads"
fi
PR_LIMIT=50
dc_with_deadline "$FETCH_SECS" "$GH" pr list --repo "$REPO" --head "$BRANCH" --state all --limit "$PR_LIMIT" --json files,headRepositoryOwner \
    >"$T/prs" 2>"$T/gh.err" </dev/null || fail "the unit's pull requests can't be read: $(tail -n 1 "$T/gh.err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)"
# A page that fills a cap may have been cut short there.
jq -e --argjson l "$PR_LIMIT" 'type == "array" and length < $l and all(.[]; ((.files // []) | length) < 100)' "$T/prs" >/dev/null 2>&1 \
    || fail "the unit's pull requests may list more than was read (a cap of $PR_LIMIT pull requests or 100 files one was reached), or are not a list"
NAME=${REPO#*/}
jq -r --arg o "${REPO%%/*}" --arg n "$NAME" '
    if type != "array" then error("not a list") else . end
    | .[] | select(type == "object" and ((.headRepositoryOwner.login // "") | ascii_downcase) == ($o | ascii_downcase))
    | (.files // [])[] | .path? // empty | strings
    | select(length > 0 and (startswith("/") | not) and (startswith("-") | not) and (test("(^|/)\\.\\.(/|$)") | not))
    | $n + "/" + .' "$T/prs" >"$T/new" 2>"$T/jq.err" || fail "the pull requests' files are not readable JSON"
: >"$T/old"
RC=0
"$KOTO" context exists "$SESSION" "coord/unit_files/$TOPIC" >/dev/null 2>&1 || RC=$?
case "$RC" in
    0) "$KOTO" context get "$SESSION" "coord/unit_files/$TOPIC" >"$T/old" 2>/dev/null || fail "the unit's file list can't be read" ;;
    1) ;;
    *) fail "the unit's file list can't be checked" ;;
esac
sort -u "$T/old" "$T/new" | sed '/^$/d' >"$T/all" || fail "the unit's file list could not be assembled"
if [ ! -s "$T/all" ] || cmp -s "$T/all" <(sort -u "$T/old" | sed '/^$/d'); then
    printf '%s: %s files\n' "$PROG" "$(grep -c . "$T/all")"
    exit 0
fi
"$KOTO" context add "$SESSION" "coord/unit_files/$TOPIC" --from-file "$T/all" >/dev/null 2>"$T/koto.err" || fail "the unit's file list can't be stored: $(tail -n 1 "$T/koto.err" | cut -c1-200)"
printf '%s: %s files\n' "$PROG" "$(grep -c . "$T/all")"
