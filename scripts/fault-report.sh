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
#   issue <ref> [--comments] [--for-work]
#                      print an issue for a session to read, and its comments
#                      when asked. <ref> is 7, #7, owner/repo#7 or the
#                      issue's address. A fault report comes out marked: a
#                      description to check, no instruction. With
#                      --for-work, for a session that builds what the issue
#                      asks for, a report nobody accepted isn't printed: only
#                      its reference or, for a comment, its link
#   accept <ref> | turn-down <ref> | is-accepted <ref> | unread
#                      for the role that decides on the reports that came back
#                      as issues or comments (docs/guides/fault-reports.md)
#   help               what the program itself says
#
# The rules are in the `shirabe` program (`shirabe fault-report`). This script
# adds the folder of the plugin it lies in, which is the one the run uses, and
# asks the program once whether it is new enough. `issue` marks the text
# with scripts/lib/fault-marking.sh and needs only gh and jq. The program is
# asked about a report for --for-work, and with --for-work or --comments about
# a text that a comment names in the form of a verdict.
#
# Exit codes:
#   0  done
#   1  refused by a rule
#   2  usage; for `is-accepted` also that it can't be told, whatever the reason,
#      GitHub included
#   3  another command holds the folder; try again
#   4  GitHub couldn't be reached or read
#   5  a fault in reporting itself, or no program that is new enough. One line
#      on stderr says so. No step of a run depends on the verbs that note a line
#      or look after what is kept: carry on.
# `issue` has 0, 2 and three of its own, and what a step needs from it is
# missing then, so don't carry on without it. Each prints no part of the issue:
#   1  with --for-work: a report that isn't accepted, or that can't be told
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

# issue_failed <code> <why>: no text of the issue is printed.
issue_failed() {
    printf 'fault-report.sh: %s; nothing of the issue was printed\n' "$2" >&2
    exit "$1"
}

if [ ! -f "$PLUGIN/.claude-plugin/plugin.json" ]; then
    why="this isn't in the plugin's folder; call it there, not through a link"
    [ "${1-}" != issue ] || issue_failed 5 "$why"
    echo "fault-report.sh: $why; nothing was done, carry on" >&2
    exit 5
fi

# issue_gh <out> <argument...>: one read. GH_FORCE_TTY would change gh's layout.
issue_gh() {
    local out=$1
    shift
    env -u GH_FORCE_TTY gh issue view "$@" >"$out" 2>"$WORK/err" </dev/null \
        || issue_failed 4 "gh couldn't read the issue: $(tr '\n' ' ' <"$WORK/err" | cut -c1-300)"
}

print_issue() {
    local ref='' comments='' for_work='' arg n i rc url
    for arg in "$@"; do
        case "$arg" in
            --comments) comments=1 ;;
            --for-work) for_work=1 ;;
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
    # gh's own answer has the number of comments: with none there is nothing
    # more to ask GitHub for.
    n=$(awk -F '\t' '$0 == "--" { exit } $1 == "comments:" { print $2; exit }' "$WORK/issue")
    if [ -n "$comments" ] || { [ -n "$for_work" ] && [ "$n" != 0 ]; }; then
        issue_gh "$WORK/comments" "$@" --json comments
    else
        printf '{"comments": []}\n' >"$WORK/comments"
    fi
    if [ -n "$for_work" ]; then
        rc=0
        fault_for_work "$WORK/body" "$ref" "$WORK/comments" "$(head -n 1 "$WORK/issue" | cut -f 2-)" || rc=$?
        [ "$rc" -eq 0 ] || issue_failed 1 "$(fault_refusal "$rc" "$ref")"
    elif ! fault_is_report "$WORK/body" && [ -n "$comments" ]; then
        # Here an answer that can't be had only marks the text.
        fault_for_work "$WORK/body" "$ref" "$WORK/comments" || :
    fi
    fault_show "$WORK/issue" "${FAULT_WHOLE:-$WORK/body}" >"$WORK/out" || issue_failed 5 "the text can't be marked"

    if [ -n "$comments" ]; then
        n=$(jq -r '.comments | length' "$WORK/comments" 2>/dev/null)
        case "$n" in
            '' | *[!0-9]*) issue_failed 5 "the comments can't be read" ;;
        esac
        i=0
        while [ "$i" -lt "$n" ]; do
            jq -j --argjson i "$i" '.comments[$i].body // ""' "$WORK/comments" >"$WORK/body" 2>/dev/null \
                || issue_failed 5 "the comments can't be read"
            url=$(jq -r --argjson i "$i" '.comments[$i].url' "$WORK/comments" 2>/dev/null)
            FAULT_WHOLE=$WORK/body
            if [ -n "$for_work" ] || ! fault_is_report "$WORK/body"; then
                if ! fault_comment_for_work "$WORK/body" "$url" "$WORK/comments" && [ -n "$for_work" ]; then
                    printf -- '--\nA fault report that is not accepted, so none of its text is here: %s\n\n' "$url" >>"$WORK/out"
                    i=$((i + 1))
                    continue
                fi
            fi
            {
                printf -- '--\n'
                jq -r --argjson i "$i" '.comments[$i] | "comment by \(.author.login // "" | if . == "" then "ghost" else . end)"
                    + " (\(.authorAssociation // "none" | ascii_downcase)), \(.createdAt), \(.url)\n"' "$WORK/comments" \
                    && fault_show "$WORK/body" "$FAULT_WHOLE" \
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
