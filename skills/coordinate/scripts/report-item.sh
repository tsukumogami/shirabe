#!/usr/bin/env bash
# report-item.sh -- the items a coordinator owes its escalation target in its
# next report: a step it can't take that goes up rather than to a person.
#
# Usage:
#   report-item.sh add --session S --kind K --step STEP --target TARGET (--message TEXT | --message-file PATH) [--for SEAT]
#   report-item.sh list --session S
#   report-item.sh clear --session S
#
# The items live in the coordinator's koto session, context key
# coord/report-items.json, as one JSON array of objects:
#
#   {kind, step, target, message, for, at}
#
#   kind     what put the item there, one lowercase word with hyphens (`need`
#            for a reserved-step need need-check.sh routed up; `hook-stop`
#            for a step the session took itself that a workspace hook
#            stopped, such as its own lease force push, carrying the hook's
#            message so the escalation target sees why)
#   step     the step the item is about (merge, close, release, teardown, ...),
#            the same shape
#   target   what the step acts on (a pull request, issue or comment link),
#            one line
#   message  the words the report gives the item (need-check.sh: the need's
#            cell), one line
#   for      the seat the report goes to: --for when it is given (need-check.sh
#            passes the seat it routed the need to, `dispatcher <instance>`,
#            `the dispatcher` or `the person who started this run`), else
#            state-common.sh's lib_escalation_target, `coordinator <name>`
#            or `a person`, from the reports-to row and REPORTS_TO
#   at       when the item was added, UTC (YYYY-MM-DDTHH:MM:SSZ)
#
# add appends one item and prints `added`; an item with the same kind, step,
# target and for already there is kept as it is and `exists` is printed, so
# a check that runs again doesn't add it twice. list prints the array (`[]`
# when no item was added). clear empties it, once the report that carried the
# items has gone, and prints `cleared`. A value (--target, --message, --for)
# that is empty, holds a control or format character (a line break or a
# bidi override among them), or is over 500 characters is a usage error;
# characters are counted as Unicode code points by jq, so the check reads
# the same under any locale. A hook-stop item is the one exception for the
# message: a hook's message is often several lines, so its control, format
# and separator characters and its whitespace runs each become one space,
# its ends are trimmed and it is cut to 500 characters; one left empty is
# still a usage error. Its step is one of force-push, merge, close, release
# and teardown, the steps a workspace hook stops, and its target is a link:
# a pull request, issue, comment or release link on github.com, a comment
# carrying any anchor GitHub gives one, owner/repo#n, or #n.
#
# --message-file PATH reads the message from a regular file instead (its
# first 64 KiB; final line breaks dropped), so text a hook or a worker wrote
# never has to be pasted into a shell argument. It takes the place of
# --message, never both. The file must not be a link, and its directory,
# resolved, must be ${TMPDIR:-/tmp} or under it, where the template has the
# coordinator write it: any other path is a usage error that names TMPDIR,
# so the flag can't be pointed at a file that was never written for it.
#
# A second hook stop with the same kind, step, target and for keeps the first
# item and its message: the report carries the stop as it was first recorded.
# Nothing here reads a token or an account name.
#
# Exit codes: 0 done; 2 a read or write failed; 64 usage.
set -uo pipefail

PROG=report-item
HERE=$(cd "$(dirname "$0")" && pwd)
KEY=coord/report-items.json
# ON holds --target: lib_escalation_target sets TARGET.
MODE= SESSION= KIND= STEP= ON= MESSAGE= FOR= FOR_GIVEN=0 MSG_GIVEN=0 MSG_FILE=
usage() { sed -n '/^# Usage:/,/^# The items live/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 64; }
[ $# -ge 1 ] || usage
case "$1" in add|list|clear) MODE=$1; shift ;; *) usage ;; esac
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --kind) [ $# -ge 2 ] || usage; KIND=$2; shift 2 ;;
        --step) [ $# -ge 2 ] || usage; STEP=$2; shift 2 ;;
        --target) [ $# -ge 2 ] || usage; ON=$2; shift 2 ;;
        --message) [ $# -ge 2 ] && [ "$MSG_GIVEN" = 0 ] || usage; MESSAGE=$2; MSG_GIVEN=1; shift 2 ;;
        --message-file) [ $# -ge 2 ] && [ "$MSG_GIVEN" = 0 ] || usage; MSG_FILE=$2; MSG_GIVEN=1; shift 2 ;;
        --for) [ $# -ge 2 ] || usage; FOR=$2; FOR_GIVEN=1; shift 2 ;;
        *) usage ;;
    esac
done
[[ $SESSION =~ ^[A-Za-z0-9][A-Za-z0-9+_.-]{0,255}$ ]] || usage
# one_line <value>: non-empty, no control or format character (Unicode
# categories Cc and Cf, and the line and paragraph separators), at most 500
# code points. jq reads the value as UTF-8 whatever the locale, so neither
# bash's character classes nor its ${#} count, both locale-bound, decide it.
one_line() {
    jq -en --arg v "$1" '$v | length > 0 and length <= 500 and (test("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]") | not)' > /dev/null 2>&1
}
# under_tmpdir <path>: 0 when the path is a regular, readable file, not a
# symlink, with one link (a hard link from elsewhere has two), and its
# directory, every link in it resolved (pwd -P), is ${TMPDIR:-/tmp} or under
# it, read the same way, TMPDIR resolving to something other than /. A ..
# that climbs out resolves out, so it is refused too; a TMPDIR that is itself
# a symlink (as /tmp is on macOS) is read through.
#
# This stops accidents, not a hostile caller: the caller sets TMPDIR and can
# point it anywhere. It keeps a coordinator from passing a path it didn't
# write for this, such as a file in the work tree or a link to one, so the
# message read is the one it wrote.
under_tmpdir() {
    local base dir links
    [ ! -L "$1" ] && [ -f "$1" ] && [ -r "$1" ] || return 1
    # GNU stat first: its `-f` is filesystem status, so BSD's `-f %l` would
    # succeed there with the wrong number. BSD stat has no -c.
    links=$(stat -c %h "$1" 2> /dev/null || stat -f %l "$1" 2> /dev/null) || return 1
    [ "$links" = 1 ] || return 1
    base=$(cd "${TMPDIR:-/tmp}" 2> /dev/null && pwd -P) || return 1
    dir=$(cd "$(dirname "$1")" 2> /dev/null && pwd -P) || return 1
    [ -n "$base" ] && [ "$base" != / ] || return 1
    case "$dir/" in "${base%/}/"*) return 0 ;; esac
    return 1
}
# A hook stop's target: a link on github.com to a pull request, an issue, a
# comment on either, or a release; owner/repo#n; or #n. A comment link takes
# any anchor GitHub gives a comment: #issuecomment-<n> and, on a pull
# request, #discussion_r<n> (a review comment), #pullrequestreview-<n> (a
# review) and /files#r<n> or /changes#r<n> (a review comment on the files
# view); a discussion's #discussioncomment-<n>; a commit's #commitcomment-<n>.
RE_LINK='^(https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/((pull|issues)/[1-9][0-9]*(#issuecomment-[1-9][0-9]*)?|pull/[1-9][0-9]*(#discussion_r[1-9][0-9]*|#pullrequestreview-[1-9][0-9]*|/(files|changes)#r[1-9][0-9]*)|discussions/[1-9][0-9]*(#discussioncomment-[1-9][0-9]*)?|commit/[0-9a-f]{7,40}#commitcomment-[1-9][0-9]*|releases/tag/[A-Za-z0-9_.+-]+)|[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*|#[1-9][0-9]*)$'
if [ "$MODE" = add ]; then
    if [ -n "$MSG_FILE" ]; then
        [ -e "$MSG_FILE" ] || [ -L "$MSG_FILE" ] || usage
        under_tmpdir "$MSG_FILE" || {
            echo "$PROG: --message-file must be a regular file with one link, not a symlink, FIFO or directory, under TMPDIR (${TMPDIR:-/tmp}, not /), where the message is written for it" >&2
            exit 64
        }
        MESSAGE=$(head -c 65536 "$MSG_FILE") || usage
    fi
    [[ $KIND =~ ^[a-z][a-z-]{0,31}$ ]] && [[ $STEP =~ ^[a-z][a-z-]{0,31}$ ]] || usage
    if [ "$KIND" = hook-stop ]; then
        case "$STEP" in force-push|merge|close|release|teardown) ;; *) usage ;; esac
        [[ $ON =~ $RE_LINK ]] || usage
        # A hook's message as one line: each run of control, format or
        # separator characters and whitespace becomes one space, the ends
        # are trimmed, and it is cut to 500 code points.
        MESSAGE=$(jq -rn --arg v "$MESSAGE" \
            '$v | gsub("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}\\s]+"; " ") | sub("^ +"; "") | sub(" +$"; "") | .[0:500] | sub(" +$"; "")') || usage
    fi
    one_line "$ON" && one_line "$MESSAGE" || usage
    [ "$FOR_GIVEN" = 0 ] || one_line "$FOR" || usage
else
    [ -z "$KIND$STEP$ON$MESSAGE" ] && [ "$FOR_GIVEN" = 0 ] && [ "$MSG_GIVEN" = 0 ] || usage
fi

. "$HERE/state-common.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/report-item.XXXXXX") || lib_die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT

# items: the stored array into $T/items, `[]` when the key is absent.
items() {
    rs_key "$SESSION" "$KEY" "$T/items"
    case $? in
        0) jq -e 'type == "array"' "$T/items" > /dev/null 2>&1 || lib_die2 "$KEY isn't a JSON array" ;;
        1) printf '[]' > "$T/items" ;;
        *) lib_die2 "cannot read $KEY: $(head -c 300 "$T/items.err" | tr '\n' ' ')" ;;
    esac
}
store() {
    "$KOTO" context add "$SESSION" "$KEY" --from-file "$1" < /dev/null > /dev/null 2> "$T/add.err" \
        || lib_die2 "cannot write $KEY: $(head -c 300 "$T/add.err" | tr '\n' ' ')"
}

case "$MODE" in
    list)
        items
        jq -c . "$T/items" || lib_die2 "cannot print $KEY"
        ;;
    clear)
        printf '[]' > "$T/empty"
        store "$T/empty"
        echo cleared
        ;;
    add)
        if [ "$FOR_GIVEN" = 1 ]; then TARGET=$FOR; else lib_escalation_target; fi
        items
        if jq -e --arg k "$KIND" --arg s "$STEP" --arg t "$ON" --arg f "$TARGET" \
            'any(.[]; .kind == $k and .step == $s and .target == $t and .for == $f)' "$T/items" > /dev/null 2>&1; then
            echo exists
            exit 0
        fi
        jq -c --arg k "$KIND" --arg s "$STEP" --arg t "$ON" --arg m "$MESSAGE" --arg f "$TARGET" --arg at "$(lib_now)" \
            '. + [{kind: $k, step: $s, target: $t, message: $m, for: $f, at: $at}]' "$T/items" > "$T/new" \
            || lib_die2 "cannot build $KEY"
        store "$T/new"
        echo added
        ;;
esac
