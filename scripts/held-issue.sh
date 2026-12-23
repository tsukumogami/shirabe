#!/usr/bin/env bash
# held-issue.sh -- the issue a session holds its unit by, as `--issue=` on an
# entry script's invocation and as the session's context key `held_issue`.
#
# A coordinator hands a unit to /scope or /deliver as `--issue=<owner/repo#N>`.
# The entry script takes the token out of the invocation before its own token
# mapping sees it, checks it against GitHub's grammar, and records it in the
# session once the session is open. The skill's first step reads it back to
# take the unit by its held pull request (skills/execute/scripts/held/
# held-take.sh). It never reaches GitHub as anything but the issue reference it
# is.
#
# Usage:
#   held-issue.sh take <args-file>
#       Read and remove the `--issue=<owner/repo#N>` token from an entry
#       script's args file (a JSON array of strings), rewriting the file in
#       place without it. Prints issue=<owner/repo#N> when the token was there
#       and nothing when it wasn't. A malformed value, a bare `--issue`, or the
#       token given twice exits 2 with the file untouched.
#   held-issue.sh get <session>
#       Print issue=<owner/repo#N>. With no held_issue in <session>, exit 3.
#   held-issue.sh set <session> <owner/repo#N>
#       Store the reference as <session>'s held_issue, print issue=<ref>.
#   held-issue.sh check <owner/repo#N>
#       Exit 0 when the reference matches the grammar below, 2 otherwise.
#
# Grammar (GitHub's owner, repository and number):
#   owner   ^[A-Za-z0-9]([A-Za-z0-9-]{0,38})$
#   repo    ^[A-Za-z0-9._-]{1,100}$, and not `.` or `..`
#   number  ^[1-9][0-9]{0,9}$
#
# <session>  ^[A-Za-z0-9][A-Za-z0-9._-]*$
#
# Every non-zero exit prints one `next=` line on stdout; messages go to stderr.
# A rejected value is never printed.
#
# Exit codes:
#   0   done
#   2   a malformed or repeated --issue, refused before anything is written
#   3   get: the session has no held_issue
#   4   a koto context call failed, or scripts/lib/session-name.sh is missing
#   64  usage error
#
# koto is `${KOTO_BIN:-koto}`, as the entry scripts run it.
#
# Requires: bash 3.2+, jq (take), koto (get, set).
set -uo pipefail

PROG=held-issue
KOTO_CMD="${KOTO_BIN:-koto}"
# shellcheck source=lib/session-name.sh
. "$(CDPATH='' cd "$(dirname "$0")" && pwd)/lib/session-name.sh" || {
    printf 'next=reinstall the shirabe plugin: scripts/lib/session-name.sh is missing beside held-issue.sh\n'
    exit 4
}

RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'
RE_OWNER='^[A-Za-z0-9]([A-Za-z0-9-]{0,38})$'
RE_REPO='^[A-Za-z0-9._-]{1,100}$'
RE_NUMBER='^[1-9][0-9]{0,9}$'
NEXT_FORM="give --issue=<owner>/<repo>#<number> at most once, naming the issue the unit is held by, such as --issue=acme/widgets#12"

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: held-issue.sh take <args-file> | get <session> | set <session> <owner/repo#N> | check <owner/repo#N>" >&2
    printf 'next=run held-issue.sh with one of: take <args-file>, get <session>, set <session> <owner/repo#N>, check <owner/repo#N>\n'
    exit 64
}

check_session() {
    [[ $1 =~ $RE_SESSION ]] && session_name_ok "$1" || usage_error "the session name is not a koto session name"
}

# valid_ref <ref> -- rc 0 for owner/repo#N in the grammar above.
valid_ref() {
    local r="${1-}" owner rest repo number
    case "$r" in */*'#'*) ;; *) return 1 ;; esac
    owner=${r%%/*}
    rest=${r#*/}
    repo=${rest%%#*}
    number=${rest#*#}
    [[ $owner =~ $RE_OWNER ]] && [[ $repo =~ $RE_REPO ]] && [[ $number =~ $RE_NUMBER ]] || return 1
    case "$repo" in .|..) return 1 ;; esac
    return 0
}

invalid() {
    echo "$PROG: the issue is not <owner>/<repo>#<number>" >&2
    printf 'next=%s\n' "$NEXT_FORM"
    exit 2
}

koto_failed() {
    echo "$PROG: $1" >&2
    printf 'next=%s\n' "$2"
    exit 4
}

[ $# -ge 1 ] || usage_error "a mode is required"
MODE="$1"; shift

case "$MODE" in
    check)
        [ $# -eq 1 ] || usage_error "check takes one reference"
        valid_ref "$1" || invalid
        ;;
    take)
        [ $# -eq 1 ] || usage_error "take takes one args file"
        command -v jq >/dev/null 2>&1 || koto_failed "jq is not on PATH" "install jq, then run the open again"
        [ -f "$1" ] && [ -r "$1" ] || usage_error "the args file cannot be read"
        FOUND=$(jq -r 'if type == "array" and all(.[]; type == "string")
            then [.[] | select(. == "--issue" or startswith("--issue="))] | length
            else error("not an array of strings") end' "$1" 2>/dev/null) \
            || usage_error "the args file is not a JSON array of strings"
        [ "$FOUND" -eq 0 ] && exit 0
        if [ "$FOUND" -gt 1 ]; then
            echo "$PROG: --issue is given more than once" >&2
            printf 'next=%s\n' "$NEXT_FORM"
            exit 2
        fi
        VALUE=$(jq -r '[.[] | select(. == "--issue" or startswith("--issue="))][0]
            | if startswith("--issue=") then ltrimstr("--issue=") else "" end' "$1") \
            || usage_error "the args file cannot be read"
        valid_ref "$VALUE" || invalid
        TMP=$(mktemp "$(dirname -- "$1")/held-issue-take.XXXXXX") \
            || koto_failed "could not write beside the args file" "check the args file's directory is writable, then run the open again"
        if ! jq -c '[.[] | select(startswith("--issue=") | not)]' "$1" >"$TMP" || ! mv -f -- "$TMP" "$1"; then
            rm -f -- "$TMP"
            koto_failed "could not rewrite the args file" "check the args file's directory is writable, then run the open again"
        fi
        printf 'issue=%s\n' "$VALUE"
        ;;
    get)
        [ $# -eq 1 ] || usage_error "get takes one session"
        check_session "$1"
        RC=0
        "$KOTO_CMD" context exists "$1" held_issue </dev/null >/dev/null 2>&1 || RC=$?
        case "$RC" in
            0) ;;
            1)
                echo "$PROG: session $1 holds no issue" >&2
                printf 'next=pass --issue=<owner>/<repo>#<number> to the skill that opens session %s, when a unit is handed to it\n' "$1"
                exit 3
                ;;
            *) koto_failed "could not check held_issue in session $1" "check that koto can read session $1, then run held-issue.sh get $1 again" ;;
        esac
        V=$("$KOTO_CMD" context get "$1" held_issue </dev/null 2>/dev/null) \
            || koto_failed "could not read held_issue from session $1" "check that koto can read session $1, then run held-issue.sh get $1 again"
        valid_ref "$V" || koto_failed "session $1 holds an unusable held_issue" "record the issue again with held-issue.sh set $1 <owner/repo#N>"
        printf 'issue=%s\n' "$V"
        ;;
    set)
        [ $# -eq 2 ] || usage_error "set takes a session and a reference"
        check_session "$1"
        valid_ref "$2" || invalid
        printf '%s' "$2" | "$KOTO_CMD" context add "$1" held_issue >/dev/null 2>&1 \
            || koto_failed "could not record held_issue in session $1" "check that session $1 exists and koto can write to it, then run the open again"
        printf 'issue=%s\n' "$2"
        ;;
    *)
        usage_error "unknown mode"
        ;;
esac
exit 0
