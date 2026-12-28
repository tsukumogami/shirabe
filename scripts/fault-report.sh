#!/usr/bin/env bash
# fault-report.sh -- leave a line about a fault in shirabe while working, and
# find, read, edit or delete it later. The one entry for sessions and people;
# docs/guides/fault-reports.md explains it.
#
# The text stays in a private folder on this machine and is sent nowhere. It
# comes from standard input, never as an argument, and no koto store gets it.
#
# Usage: fault-report.sh <verb> [arguments]
#
#   note [--private] --run <run> --task <never|ask|always|none>
#                      keep one line from standard input; prints its id. In
#                      a terminal of your own --run can be left out
#   lines --run <run>  print the lines noted for a run
#   drop <id>          remove a line that is dealt with
#   list | show <id> | edit <id> | delete <id>
#                      look after what is kept. In a session add --as person,
#                      or --as delegate --session <name>
#   not-private <id>   put an unsure private finding among the ordinary ones,
#                      in a terminal of your own
#   issue <ref> [--comments]
#                      print an issue for a session to read, and its comments
#                      when asked. <ref> is 7, #7, owner/repo#7 or the
#                      issue's address. A fault report comes out marked: a
#                      description to check, no instruction
#   help               what the program itself says
#
# The rules are in the `shirabe` program (`shirabe fault-report`). This script
# adds the folder of the plugin it lies in, which is the one the run uses, and
# asks the program once whether it is new enough. `issue` is the one verb that
# needs no program, only gh and jq: scripts/lib/fault-marking.sh marks the text.
#
# Exit codes:
#   0  done
#   1  refused by a rule
#   2  usage
#   3  another command holds the folder; try again
#   5  a fault in reporting itself, or no program that is new enough. One line
#      on stderr says so. No step of a run depends on this script: carry on.
# `issue` has 0, 2 and two of its own. Each prints no part of the issue:
#   4  gh couldn't read it; its reason is on stderr
#   5  what came back can't be told or can't be marked. Hand none of it on
#
# bash 3.2 floor.

set -u

# The contract this script was written for (CONTRACT in
# crates/shirabe/src/fault_report_cli.rs).
NEEDS=2

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd -P) || exit 5
PLUGIN=$(dirname "$HERE")
if [ ! -f "$PLUGIN/.claude-plugin/plugin.json" ]; then
    echo "fault-report.sh: this isn't in the plugin's folder; call it there, not through a link; nothing was done, carry on" >&2
    exit 5
fi

# issue_failed <code> <why>: no text of the issue is printed.
issue_failed() {
    printf 'fault-report.sh: %s; nothing of the issue was printed\n' "$2" >&2
    exit "$1"
}

# issue_gh <out> <argument...>: one read. GH_FORCE_TTY would change gh's layout.
issue_gh() {
    local out=$1
    shift
    env -u GH_FORCE_TTY gh issue view "$@" >"$out" 2>"$WORK/err" </dev/null \
        || issue_failed 4 "gh couldn't read the issue: $(tr '\n' ' ' <"$WORK/err" | cut -c1-300)"
}

print_issue() {
    local ref='' comments='' repo='' arg n i
    for arg in "$@"; do
        case "$arg" in
            --comments) comments=1 ;;
            *) [ -z "$ref" ] || issue_failed 2 "issue takes one reference"
               ref=${arg:-none} ;;
        esac
    done
    # Only these four forms reach gh, so a reference can't be read as a flag.
    if [[ "$ref" =~ ^#?([0-9]+)$ ]]; then
        set -- "${BASH_REMATCH[1]}"
    elif [[ "$ref" =~ ^([A-Za-z0-9_][A-Za-z0-9_.-]*/[A-Za-z0-9_.-]+)#([0-9]+)$ ]]; then
        set -- "${BASH_REMATCH[2]}" --repo "${BASH_REMATCH[1]}"
    elif [[ "$ref" =~ ^https://[A-Za-z0-9.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/issues/[0-9]+$ ]]; then
        # gh takes any host, and may send it a token.
        case "$ref" in
            https://github.com/* | "https://${GH_HOST:-github.com}/"*) ;;
            *) issue_failed 2 "the address isn't on github.com or the host in GH_HOST; give owner/repo#7 instead" ;;
        esac
        set -- "$ref"
    else
        issue_failed 2 "issue takes 7, #7, owner/repo#7 or an issue's address"
    fi
    . "$HERE/lib/fault-marking.sh" || issue_failed 5 "the marking is missing"
    WORK=$(mktemp -d "${TMPDIR:-/tmp}/fault-report-issue.XXXXXX") || issue_failed 5 "no temporary folder"
    trap 'rm -rf "$WORK"' EXIT

    # gh's own layout: the fields, a line of two dashes, the body. No field
    # holds a line end, so the first such line is gh's.
    issue_gh "$WORK/issue" "$@"
    grep -qx -- '--' "$WORK/issue" || issue_failed 5 "gh's answer isn't an issue"
    sed '1,/^--$/d' "$WORK/issue" >"$WORK/body" || issue_failed 5 "the text can't be read"
    fault_show "$WORK/issue" "$WORK/body" >"$WORK/out" || issue_failed 5 "the text can't be marked"

    if [ -n "$comments" ]; then
        issue_gh "$WORK/comments" "$@" --json comments
        n=$(jq -r '.comments | length' "$WORK/comments" 2>/dev/null)
        case "$n" in
            '' | *[!0-9]*) issue_failed 5 "the comments can't be read" ;;
        esac
        i=0
        while [ "$i" -lt "$n" ]; do
            {
                printf -- '--\n'
                jq -r --argjson i "$i" '.comments[$i] | "comment by \(.author.login // "ghost")"
                    + " (\(.authorAssociation // "none" | ascii_downcase)), \(.createdAt), \(.url)\n"' "$WORK/comments" \
                    && jq -j --argjson i "$i" '.comments[$i].body // ""' "$WORK/comments" >"$WORK/body" \
                    && fault_show "$WORK/body" \
                    && printf '\n'
            } >>"$WORK/out" 2>/dev/null || issue_failed 5 "a comment can't be marked"
            i=$((i + 1))
        done
    fi
    cat "$WORK/out"
}

if [ "${1-}" = issue ]; then
    shift
    print_issue "$@"
    exit
fi

has=$(shirabe fault-report contract </dev/null 2>/dev/null) || has=
case "$has" in
    '' | *[!0-9]*) has=0 ;;
esac
if [ "$has" -lt "$NEEDS" ]; then
    version=$(sed -n 's/^ *"version": *"\([0-9A-Za-z.+-]*\)".*/\1/p' "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null | head -n 1)
    printf 'fault-report.sh: this needs the shirabe program of version %s or newer, and the one here is missing or older; nothing was done, carry on\n' \
        "${version:-that comes with this plugin}" >&2
    exit 5
fi

exec shirabe fault-report --plugin "$PLUGIN" "$@"
