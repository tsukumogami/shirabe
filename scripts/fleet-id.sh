#!/usr/bin/env bash
# fleet-id.sh -- the id a fleet of sessions shares, and the name of the koto
# session that keeps the fleet's record.
#
# A fleet is a root session and every session it dispatches. The root mints
# the id: the coordinator's own session for a coordinated fleet, or the
# workflow session (scope-, deliver-, execute-, or work-on's) of a session
# working on its own. It is 32 lowercase hexadecimal characters from
# /dev/urandom and says nothing about where the fleet runs. It lives in three
# places only, all local: the context key `fleet_id` of each of the fleet's
# workflow sessions, the record session's name (fleet-<id>,
# skills/execute/scripts/held/held-lib.sh), and the `--fleet=<id>` token a
# coordinator puts on the invocation of a session it dispatches. It never
# reaches GitHub: no title, body, comment or branch name carries it.
#
# Usage:
#   fleet-id.sh mint <session>
#       Mint a new id, store it as <session>'s fleet_id, print fleet_id=<id>.
#       Every call mints a fresh id: a caller that wants to keep an existing
#       one reads it with `get` first, or calls `ensure`.
#   fleet-id.sh get <session>
#       Print fleet_id=<id>. With no fleet_id in <session>, exit 3 and name
#       `fleet-id.sh mint <session>`. Never mints.
#   fleet-id.sh set <session> <id>
#       Store <id> as <session>'s fleet_id, print fleet_id=<id>. An <id> that
#       isn't exactly 32 lowercase hexadecimal characters exits 2 and writes
#       nothing; the value is not echoed.
#   fleet-id.sh session <id>
#       Print session=fleet-<id>, the fleet's record session. An invalid <id>
#       exits 2.
#   fleet-id.sh ensure <session> [<id>]
#       What a skill's entry script runs once its session is open: with <id>,
#       `set` it; without, keep the session's fleet_id when it has one (an
#       attached run), else mint one (the session is the fleet's root).
#       Prints fleet_id=<id>.
#   fleet-id.sh take <args-file>
#       Read and remove `--fleet=<id>`, or the two tokens `--fleet <id>`,
#       from an entry script's args file (a JSON array of strings), rewriting
#       the file in place without it, so the script's own token mapping never
#       sees it. The two-token form is the one /deliver hands /execute: koto
#       refuses a captured value holding `=`. Prints fleet=<id> when the flag
#       was there and nothing when it wasn't. A malformed value, a `--fleet`
#       with no id after it, or the flag given twice exits 2 with the file
#       untouched.
#
#   <session>  ^[A-Za-z0-9][A-Za-z0-9._-]*$
#   <id>       ^[0-9a-f]{32}$
#
# Every non-zero exit prints one `next=` line on stdout naming what to run or
# do; messages go to stderr. A rejected id or token value is never printed.
#
# Exit codes:
#   0   done
#   2   an invalid <id> or --fleet value, refused before anything is written
#   3   get: the session has no fleet_id
#   4   a koto context call failed, no id could be minted, or
#       scripts/lib/session-name.sh is missing
#   64  usage error
#
# koto is `${KOTO_BIN:-koto}`, as the entry scripts run it.
#
# Requires: bash 3.2+, koto (mint, get, set, ensure), jq (take), od.
set -uo pipefail

PROG=fleet-id
KOTO_CMD="${KOTO_BIN:-koto}"
# shellcheck source=lib/session-name.sh
. "$(CDPATH='' cd "$(dirname "$0")" && pwd)/lib/session-name.sh" || {
    printf 'next=reinstall the shirabe plugin: scripts/lib/session-name.sh is missing beside fleet-id.sh\n'
    exit 4
}

RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'
RE_ID='^[0-9a-f]{32}$'

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: fleet-id.sh mint <session> | get <session> | set <session> <id> | session <id> | ensure <session> [<id>] | take <args-file>" >&2
    printf 'next=run fleet-id.sh with one of: mint <session>, get <session>, set <session> <id>, session <id>, ensure <session> [<id>], take <args-file>\n'
    exit 64
}

check_session() {
    [[ $1 =~ $RE_SESSION ]] && session_name_ok "$1" || usage_error "the session name is not a koto session name"
}

invalid_id() {
    echo "$PROG: the fleet id is not 32 lowercase hexadecimal characters" >&2
    printf 'next=%s\n' "$1"
    exit 2
}

koto_failed() {
    echo "$PROG: $1" >&2
    printf 'next=%s\n' "$2"
    exit 4
}

# stored <session> -- print the session's fleet_id, empty when it has none.
# Only `exists` answering 1 means "none"; any other failure exits 4.
stored() {
    local v rc
    "$KOTO_CMD" context exists "$1" fleet_id </dev/null >/dev/null 2>&1
    rc=$?
    case "$rc" in
        0) ;;
        1) return 0 ;;
        *) koto_failed "could not check fleet_id in session $1 (koto exit $rc)" "check that the session store can read session $1, then run fleet-id.sh get $1 again" ;;
    esac
    v=$("$KOTO_CMD" context get "$1" fleet_id </dev/null 2>/dev/null) \
        || koto_failed "could not read fleet_id from session $1" "check that the session store can read session $1, then run fleet-id.sh get $1 again"
    [[ $v =~ $RE_ID ]] \
        || koto_failed "session $1 holds an unusable fleet_id" "record the fleet's id with fleet-id.sh set $1 <id>, or a new one with fleet-id.sh mint $1"
    printf '%s' "$v"
}

store() {
    printf '%s' "$2" | "$KOTO_CMD" context add "$1" fleet_id >/dev/null 2>&1 \
        || koto_failed "could not record fleet_id in session $1" "check that session $1 exists and koto can write to it, then run the open again"
}

new_id() {
    local id
    id=$(od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')
    [[ $id =~ $RE_ID ]] || koto_failed "could not mint a fleet id" "check that /dev/urandom and od are available, then run fleet-id.sh mint again"
    printf '%s' "$id"
}

[ $# -ge 1 ] || usage_error "a mode is required"
MODE="$1"; shift

case "$MODE" in
    mint)
        [ $# -eq 1 ] || usage_error "mint takes one session"
        check_session "$1"
        ID=$(new_id) || { RC=$?; printf '%s\n' "$ID"; exit "$RC"; }
        store "$1" "$ID"
        printf 'fleet_id=%s\n' "$ID"
        ;;
    get)
        [ $# -eq 1 ] || usage_error "get takes one session"
        check_session "$1"
        ID=$(stored "$1") || { RC=$?; printf '%s\n' "$ID"; exit "$RC"; }
        if [ -z "$ID" ]; then
            echo "$PROG: session $1 has no fleet_id" >&2
            printf 'next=run fleet-id.sh mint %s, or open the session through its skill'"'"'s entry script\n' "$1"
            exit 3
        fi
        printf 'fleet_id=%s\n' "$ID"
        ;;
    set)
        [ $# -eq 2 ] || usage_error "set takes a session and an id"
        check_session "$1"
        [[ $2 =~ $RE_ID ]] || invalid_id "run fleet-id.sh set $1 <id> with the fleet's 32-character lowercase hexadecimal id"
        store "$1" "$2"
        printf 'fleet_id=%s\n' "$2"
        ;;
    session)
        [ $# -eq 1 ] || usage_error "session takes one id"
        [[ $1 =~ $RE_ID ]] || invalid_id "run fleet-id.sh session <id> with the fleet's 32-character lowercase hexadecimal id"
        printf 'session=fleet-%s\n' "$1"
        ;;
    ensure)
        [ $# -eq 1 ] || [ $# -eq 2 ] || usage_error "ensure takes a session and an optional id"
        check_session "$1"
        if [ $# -eq 2 ]; then
            [[ $2 =~ $RE_ID ]] || invalid_id "run fleet-id.sh ensure $1 <id> with the fleet's 32-character lowercase hexadecimal id"
            store "$1" "$2"
            printf 'fleet_id=%s\n' "$2"
            exit 0
        fi
        ID=$(stored "$1") || { RC=$?; printf '%s\n' "$ID"; exit "$RC"; }
        if [ -z "$ID" ]; then
            ID=$(new_id) || { RC=$?; printf '%s\n' "$ID"; exit "$RC"; }
            store "$1" "$ID"
        fi
        printf 'fleet_id=%s\n' "$ID"
        ;;
    take)
        [ $# -eq 1 ] || usage_error "take takes one args file"
        command -v jq >/dev/null 2>&1 || koto_failed "jq is not on PATH" "install jq, then run the open again"
        [ -f "$1" ] && [ -r "$1" ] || usage_error "the args file cannot be read"
        # Every token naming the flag, in either spelling: --fleet=<v>, or
        # --fleet with its value in the next token. A --fleet with no id after
        # it has no value to take and is refused.
        FOUND=$(jq -r 'if type == "array" and all(.[]; type == "string")
            then [.[] | select(. == "--fleet" or startswith("--fleet="))] | length
            else error("not an array of strings") end' "$1" 2>/dev/null) \
            || usage_error "the args file is not a JSON array of strings"
        [ "$FOUND" -eq 0 ] && exit 0
        NEXT="give --fleet=<id> at most once, with the fleet's 32-character lowercase hexadecimal id, or leave it out so the session mints one"
        if [ "$FOUND" -gt 1 ]; then
            echo "$PROG: --fleet is given more than once" >&2
            printf 'next=%s\n' "$NEXT"
            exit 2
        fi
        VALUE=$(jq -r '. as $t | (map(. == "--fleet" or startswith("--fleet=")) | index(true)) as $i
            | $t[$i] | if startswith("--fleet=") then ltrimstr("--fleet=") else ($t[$i + 1] // "") end' "$1") \
            || usage_error "the args file cannot be read"
        [[ $VALUE =~ $RE_ID ]] || invalid_id "$NEXT"
        TMP=$(mktemp "$(dirname -- "$1")/fleet-id-take.XXXXXX") \
            || koto_failed "could not write beside the args file" "check the args file's directory is writable, then run the open again"
        if ! jq -c '(map(. == "--fleet" or startswith("--fleet=")) | index(true)) as $i
                | del(.[$i:$i + (if .[$i] == "--fleet" then 2 else 1 end)])' "$1" >"$TMP" || ! mv -f -- "$TMP" "$1"; then
            rm -f -- "$TMP"
            koto_failed "could not rewrite the args file" "check the args file's directory is writable, then run the open again"
        fi
        printf 'fleet=%s\n' "$VALUE"
        ;;
    *)
        usage_error "unknown mode"
        ;;
esac
exit 0
