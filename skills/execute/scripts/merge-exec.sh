#!/usr/bin/env bash
# merge-exec.sh — for /execute: merge one PR, and only when a verdict this
# script computes itself, immediately before the call, says it may.
#
# This is the only place in the repository that calls `gh pr merge`, and a
# test holds it to that by grep. It never trusts a stored verdict, which the
# agent's shell could have written: it runs merge-verdict.sh from its own
# directory (never from PATH) with --merge true and the expected head it was
# given, and it merges only when that fresh verdict is exactly
# `mergeable:<method>:<expected-head>`. The call then carries
# --match-head-commit, so a push landing between the verdict and the merge
# makes GitHub refuse it.
#
# Before any of that, and before any gh call, it asks niwa for the session's
# merge-pr answer, so a renamed copy, or one run through a route the workspace
# hook can't read, still merges only on the session's own grant. niwa is
# found on PATH, then as an executable NIWA_BIN. The instance is the nearest
# ancestor of the working directory holding .niwa/; the session is dispatched
# when NIWA_DISPATCH_MODE is non-empty or any ancestor holds
# .niwa/authority.json. With niwa found it runs, stdin from /dev/null:
#
#   niwa authority check --json --point merge-pr -C <instance> --session <id>
#
# with <id> from CLAUDE_CODE_SESSION_ID, and goes on only when that exits 0
# with a niwa.authority.check/v1 document saying either
#   bound           with merge-pr in the grant and the merge-pr point's
#                   decider `session` and author_exclusion `off`, or
#   not-dispatched  in a session that isn't dispatched (as before this check).
# Everything else is unresolved and refused: CLAUDE_CODE_SESSION_ID unset or
# not a lowercase UUID, no instance, niwa failing or printing anything else,
# record-unusable, bound without that cell, and not-dispatched in a
# dispatched session (an id niwa can't map gains nothing). With no niwa
# found, a dispatched session is refused and any other merges as before, so
# the skill still runs where niwa isn't installed. A refusal prints
# `merge-refused:not-merged:merge-call-failed`, the line every caller already
# routes as nothing merged, and names on stderr the reason and the plain
# `gh pr merge <pr> --repo <repo> --match-head-commit <expected-head>`, which
# the workspace hook decides on the session's grant.
#
# Usage: merge-exec.sh <owner/repo> <pr> <expected-head> [<message-file>]
#
# Three positional arguments and an optional fourth, no flags, and nothing
# passed through. The fourth names a readable regular file holding the commit
# message: its first line is the subject and everything after the blank line
# that follows it is the body. For a squash or merge it is passed as --subject
# and --body-file; a rebase has no message of its own, so it is ignored there.
# /coordinate's land-merge.sh passes the squash message it built from the pull
# request's Part 1. Closed patterns, checked before any gh call:
#   <owner/repo>     ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$  (neither half `.`/`..`)
#   <pr>             ^[1-9][0-9]*$
#   <expected-head>  ^[0-9a-f]{40}$  (`none` is refused: with no recorded head
#                    there is nothing to merge at)
#
# Output: exactly one line on stdout. Diagnostics, including gh's own output
# from the merge call, go to stderr. The grammar, as anchored extended regular
# expressions, where <verdict> is any line of merge-verdict.sh's grammar:
#
#   ^merge-called:(squash|merge|rebase):[0-9a-f]{40}$
#   ^merge-refused:<verdict>$
#
# `merge-called` means the merge call exited 0 and nothing more; it is never
# read as merged. The caller confirms with `merge-verdict.sh --confirm`, and
# only a live read of MERGED there reports `merged`. Refusals:
#   merge-refused:<fresh verdict>             the fresh verdict was not
#                                             mergeable at <expected-head>
#   merge-refused:not-merged:merge-call-failed  the merge call exited
#                                             non-zero, merge-verdict.sh
#                                             itself failed or printed
#                                             something outside its grammar,
#                                             or the session's merge-pr
#                                             answer was unresolved (no gh
#                                             call made)
#
# Exit codes:
#   0 — a line is on stdout (merge-called or merge-refused)
#   2 — usage error: wrong argument count, a value outside its pattern, or a
#       message file that isn't a readable regular file with a non-empty
#       first line. stdout is empty and no gh call was made.
#
# Exact gh invocations, once the session's merge-pr answer allows: those
# merge-verdict.sh makes with
# `--repo <repo> --pr <pr> --merge true --expected-head <expected-head>` (its
# header lists them), then at most one merge call, byte-for-byte:
#
#   gh pr merge <pr> --repo <repo> --<method> --match-head-commit <expected-head>
#
# followed, with a message file and a squash or merge, by
# `--subject <first line> --body-file <a copy of the rest>`,
# with <method> taken from the fresh verdict and stdin from /dev/null. There is
# no --admin, no --auto, no --delete-branch, and no retry with another method
# or option when the call fails.
set -uo pipefail

PROG=merge-exec

RE_REPO='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
RE_PR='^[1-9][0-9]*$'
RE_SHA='^[0-9a-f]{40}$'
RE_MERGEABLE='^mergeable:(squash|merge|rebase):[0-9a-f]{40}$'

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: merge-exec.sh <owner/repo> <pr> <expected-head> [<message-file>]" >&2
    exit 2
}

[ $# -eq 3 ] || [ $# -eq 4 ] || usage_error "expected 3 or 4 arguments, got $#"

REPO="$1"
PR="$2"
EXPECTED="$3"
MSGFILE="${4-}"
SUBJECT=
if [ $# -eq 4 ]; then
    case "$MSGFILE" in -*|"") usage_error "[$MSGFILE] is not a message file" ;; esac
    [ -f "$MSGFILE" ] && [ -r "$MSGFILE" ] || usage_error "[$MSGFILE] is not a readable regular file"
    SUBJECT=$(head -1 "$MSGFILE")
    [ -n "$SUBJECT" ] || usage_error "the message file's first line, the subject, is empty"
    [ -z "$(sed -n 2p "$MSGFILE")" ] || usage_error "the message file's second line isn't blank"
fi

[[ $REPO =~ $RE_REPO ]] || usage_error "[$REPO] is not owner/repo"
case "/$REPO/" in
    */./*|*/../*) usage_error "[$REPO] names a dot path segment" ;;
esac
[[ $PR =~ $RE_PR ]] || usage_error "[$PR] is not a PR number"
[[ $EXPECTED =~ $RE_SHA ]] || usage_error "[$EXPECTED] is not a 40-character lowercase sha"

refuse() {
    printf 'merge-refused:%s\n' "$1"
    exit 0
}

# authority_refuse <reason> -- the session's merge-pr answer is unresolved.
# Names the plain merge, which the workspace hook decides on the session's own
# grant, and refuses before any gh call.
authority_refuse() {
    printf '%s: refused: %s, so nothing was merged. Run the plain merge instead, which the workspace hook decides: gh pr merge %s --repo %s --match-head-commit %s\n' "$PROG" "$1" "$PR" "$REPO" "$EXPECTED" >&2
    refuse "not-merged:merge-call-failed"
}

# The session's grant, before anything else reaches GitHub. The instance is
# the nearest ancestor of the working directory holding .niwa/; the dispatch
# marker is a non-empty NIWA_DISPATCH_MODE or a .niwa/authority.json in any
# ancestor, so a nested .niwa/ can't hide a record further up.
WD=$(pwd -P) || authority_refuse "the working directory can't be read"
INSTANCE='' RECORD=''
d=$WD
while :; do
    if [ -d "$d/.niwa" ]; then
        [ -n "$INSTANCE" ] || INSTANCE=$d
        [ -e "$d/.niwa/authority.json" ] && RECORD=$d/.niwa/authority.json
    fi
    [ "$d" = / ] && break
    d=$(dirname "$d")
done
DISPATCHED=0
{ [ -n "${NIWA_DISPATCH_MODE:-}" ] || [ -n "$RECORD" ]; } && DISPATCHED=1

# niwa is found the way posture-read.sh finds it: PATH, then an executable
# NIWA_BIN.
NIWA=$(command -v niwa 2>/dev/null) || NIWA=''
if [ -z "$NIWA" ] && [ -n "${NIWA_BIN:-}" ] && [ -f "$NIWA_BIN" ] && [ -x "$NIWA_BIN" ]; then
    NIWA=$NIWA_BIN
fi

RE_SESSION='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
SESSION_ID=${CLAUDE_CODE_SESSION_ID:-}
if [ -z "$NIWA" ]; then
    # Without niwa there is no grant to read: a dispatched session refuses, and
    # anything else merges as it always has.
    [ "$DISPATCHED" -eq 0 ] || authority_refuse "no niwa on PATH or in NIWA_BIN to answer for this dispatched session's merge-pr grant"
else
    [ -n "$SESSION_ID" ] || authority_refuse "CLAUDE_CODE_SESSION_ID is not set, so niwa can't name the session"
    # A Claude Code session id is a lowercase UUID; holding it to that shape
    # keeps a value such as `--json` from reaching niwa as a flag.
    [[ $SESSION_ID =~ $RE_SESSION ]] || authority_refuse "CLAUDE_CODE_SESSION_ID is not a lowercase UUID"
    [ -n "$INSTANCE" ] || authority_refuse "no niwa instance (.niwa/) above $WD"
    command -v jq >/dev/null || authority_refuse "jq is required to parse niwa's answer"
    # --json makes niwa print one niwa.authority.check/v1 document, the only
    # answer this reads. niwa's own stderr passes through, so a failed call
    # says why beside the refusal.
    ANSWER=$("$NIWA" authority check --json --point merge-pr -C "$INSTANCE" --session "$SESSION_ID" </dev/null) \
        || authority_refuse "niwa authority check failed"
    ALLOW=$(jq -r --argjson dispatched "$DISPATCHED" '
        if type != "object" or .schema != "niwa.authority.check/v1" then "unknown-document"
        elif .state == "bound" then
            (first(.points[]? | select(type == "object" and .point == "merge-pr")) // null) as $p
            | if (any(.grant[]?; type == "object" and .authority == "merge-pr") | not) then "bound-without-merge-pr"
              elif $p == null then "bound-without-merge-pr-point"
              elif $p.decider != "session" then "merge-pr-decided-by-\($p.decider)"
              elif $p.author_exclusion != "off" then "author-exclusion-on"
              else "allow" end
        elif .state == "not-dispatched" then
            if $dispatched == 0 then "allow" else "not-dispatched-in-a-dispatched-session" end
        else "state-\(.state)" end' <<<"$ANSWER") || ALLOW=unknown-document
    # Output of more than one line, or none, means niwa printed something
    # other than a single document (several values, or nothing).
    case "$ALLOW" in
        allow) ;;
        *"
"*|"") authority_refuse "niwa's answer is not a niwa.authority.check/v1 document" ;;
        *) authority_refuse "niwa's merge-pr answer for this session is unresolved ($ALLOW)" ;;
    esac
fi

SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || {
    echo "$PROG: cannot locate this script's directory" >&2
    echo "merge-refused:not-merged:merge-call-failed"
    exit 0
}
VERDICT_SCRIPT="$SELF_DIR/merge-verdict.sh"

# Run by the interpreter already running this script, from this directory, so
# neither a merge-verdict.sh nor a bash planted earlier on PATH is ever run.
VERDICT=$("$BASH" "$VERDICT_SCRIPT" --repo "$REPO" --pr "$PR" --merge true --expected-head "$EXPECTED" </dev/null)
RC=$?
if [ "$RC" -ne 0 ]; then
    echo "$PROG: merge-verdict.sh exited $RC" >&2
    refuse "not-merged:merge-call-failed"
fi
case "$VERDICT" in
    *"
"*|"")
        echo "$PROG: merge-verdict.sh printed [$VERDICT], not one verdict line" >&2
        refuse "not-merged:merge-call-failed"
        ;;
esac

[[ $VERDICT =~ $RE_MERGEABLE ]] || refuse "$VERDICT"

METHOD=${VERDICT#mergeable:}
METHOD=${METHOD%%:*}
VERDICT_SHA=${VERDICT##*:}
[ "$VERDICT_SHA" = "$EXPECTED" ] || refuse "$VERDICT"
case "$METHOD" in
    squash|merge|rebase) ;;
    *) refuse "not-merged:merge-call-failed" ;;
esac

# The message, for a method that has one: the subject, and the body after the
# blank line that follows it, copied so the file passed can't change under us.
MSGARGS=()
if [ -n "$SUBJECT" ] && [ "$METHOD" != rebase ]; then
    BODYFILE=$(mktemp "${TMPDIR:-/tmp}/merge-exec-body.XXXXXX") || refuse "not-merged:merge-call-failed"
    trap 'rm -f "$BODYFILE"' EXIT
    tail -n +3 "$MSGFILE" > "$BODYFILE" || refuse "not-merged:merge-call-failed"
    MSGARGS=(--subject "$SUBJECT" --body-file "$BODYFILE")
fi

echo "$PROG: merging $REPO#$PR with --$METHOD at $EXPECTED" >&2
if gh pr merge "$PR" --repo "$REPO" "--$METHOD" --match-head-commit "$EXPECTED" ${MSGARGS[@]+"${MSGARGS[@]}"} </dev/null >&2; then
    printf 'merge-called:%s:%s\n' "$METHOD" "$EXPECTED"
    exit 0
fi
echo "$PROG: the merge call failed; not retrying with another method or option" >&2
refuse "not-merged:merge-call-failed"
