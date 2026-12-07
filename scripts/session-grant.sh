#!/usr/bin/env bash
# session-grant.sh -- may the session running this merge, or close, right now?
#
# A workspace that dispatches sessions through niwa gives each one a grant:
# the named authorities it holds, such as merge-pr and close-issue. A hook
# that reads command text can't see a merge or a close made inside a script,
# so every shirabe script that merges a pull request or closes an issue asks
# this first, and makes no merge or close call when it refuses:
#
#   skills/execute/scripts/merge-exec.sh   merge-pr
#   scripts/misbehavior.sh                  close-issue (close, dismiss)
#   scripts/macos-floor-watchdog.sh         close-issue
#
# It makes one bounded lookup (SHIRABE_GRANT_LOOKUP_SECONDS, default 5):
#
#   niwa authority check --json --session <CLAUDE_CODE_SESSION_ID> -C <cwd> --point <need>
#
# The bound is longer than posture-read.sh's 3 seconds because a lookup that
# runs past it refuses a dispatched session's merge, where posture-read only
# falls back to a cautious posture; 5 seconds leaves a slow niwa room while
# still keeping a hung one from holding the merge.
#
# niwa is the one on PATH, else an executable $NIWA_BIN. The answer counts
# only when niwa exits 0 and prints a niwa.authority.check/v1 document whose
# state, level, decider and author exclusion are inside niwa's vocabularies
# and whose grant entries each name an authority as a string, the check
# skills/coordinate/scripts/posture-read.sh makes. Authority names aren't
# checked against a list: an unknown name simply isn't the one needed.
# A session is dispatched when NIWA_DISPATCH_MODE is set, which niwa does for
# every session it launches. Then:
#
#   bound, <need> held, decider session, author exclusion off    allow
#   bound, anything else (not held, decided by the dispatcher
#     or a person, author exclusion on)                          refuse
#   record-unusable (marker or not: niwa found a dispatch
#     record for this session and can't read it)                 refuse
#   not-dispatched, or no usable answer, in a dispatched session refuse
#   not-dispatched, or no usable answer, in any other session    allow
#
# "No usable answer" is no niwa, no CLAUDE_CODE_SESSION_ID, a non-zero exit,
# a lookup past its bound, or a document outside the vocabulary. So a
# dispatched session fails closed, and a person's own session, a CI runner
# or any host without niwa behaves as it did before the check existed. It
# never prompts: a prompt would hang a detached session.
#
# This is a guard against a session merging or closing by mistake or on an
# injected instruction, not a security boundary: a session runs as its
# operator and could unset the variables it reads.
#
# Usage: session-grant.sh --need merge-pr|close-issue [--as <name>]
#
# --as names the calling script in the refusal message (default: the script).
#
# Output: one line on stdout, `grant=allow <why>` or `grant=refuse <why>`.
# A refusal also writes, on stderr, a message naming the authority the
# session needs and what it holds, and sending it back to its coordinator.
#
# Exit codes: 0 allow, 1 refuse, 64 usage.
set -uo pipefail

PROG=session-grant
HERE=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64

usage() {
    echo "$PROG: $*" >&2
    echo "usage: session-grant.sh --need merge-pr|close-issue [--as <name>]" >&2
    exit 64
}

NEED=
AS=
while [ $# -gt 0 ]; do
    case "$1" in
        --need) [ $# -ge 2 ] || usage "--need takes a value"; NEED=$2; shift 2 ;;
        --as) [ $# -ge 2 ] || usage "--as takes a value"; AS=$2; shift 2 ;;
        *) usage "unknown argument [$1]" ;;
    esac
done
case "$NEED" in
    merge-pr|close-issue) ;;
    "") usage "--need is required" ;;
    *) usage "[$NEED] is not merge-pr or close-issue" ;;
esac
case "$AS" in
    "") AS=$PROG ;;
    *[!A-Za-z0-9._-]*) usage "[$AS] is not a script name" ;;
esac
case "$NEED" in merge-pr) ACT=merge ;; *) ACT=close ;; esac

DISPATCHED=
[ -n "${NIWA_DISPATCH_MODE:-}" ] && DISPATCHED=1

allow() {
    printf 'grant=allow %s\n' "$1"
    exit 0
}

refuse() {
    printf 'grant=refuse %s\n' "$1"
    {
        echo "$AS: refused: this session may not $ACT here: $1."
        echo "$AS: a dispatched session needs the $NEED grant to $ACT through this script."
        echo "$AS: hand the $ACT back to the coordinator that dispatched this session, in its report;"
        echo "$AS: don't reach the same result another way."
    } >&2
    exit 1
}

# no_answer <why>: the lookup gave nothing usable.
no_answer() {
    [ -n "$DISPATCHED" ] && refuse "niwa gave no usable grant answer for this dispatched session ($1)"
    allow "not a niwa-dispatched session ($1)"
}

find_niwa() {
    local p
    p=$(command -v niwa 2>/dev/null) && [ -n "$p" ] && { printf '%s\n' "$p"; return 0; }
    [ -n "${NIWA_BIN:-}" ] && [ -f "$NIWA_BIN" ] && [ -x "$NIWA_BIN" ] && { printf '%s\n' "$NIWA_BIN"; return 0; }
    return 1
}

SECS=${SHIRABE_GRANT_LOOKUP_SECONDS:-5}
case "$SECS" in ''|*[!0-9]*|0) SECS=5 ;; esac

NIWA=$(find_niwa) || no_answer "no niwa on PATH or in NIWA_BIN"
SID=${CLAUDE_CODE_SESSION_ID:-}
[ -n "$SID" ] || no_answer "CLAUDE_CODE_SESSION_ID is not set"
DIR=$(pwd -P 2>/dev/null) || no_answer "the working directory can't be read"
command -v jq >/dev/null 2>&1 || no_answer "jq is not installed"

# dc_with_deadline and dc_tree bound the call and stop niwa's whole process
# group past the deadline, as posture-read.sh's lookup does.
# shellcheck source=../skills/coordinate/scripts/dispatch-common.sh
. "$HERE/../skills/coordinate/scripts/dispatch-common.sh" 2>/dev/null \
    || no_answer "dispatch-common.sh could not be loaded"

T=$(mktemp -d "${TMPDIR:-/tmp}/session-grant.XXXXXX") || no_answer "no temporary directory"
trap 'rm -rf "$T"' EXIT

if ! dc_with_deadline "$SECS" dc_tree "$NIWA" authority check --json \
        --session "$SID" -C "$DIR" --point "$NEED" </dev/null >"$T/check.json" 2>/dev/null; then
    no_answer "niwa authority check exited non-zero or ran past ${SECS}s"
fi

if ! jq -e --arg need "$NEED" '
        def in_set($s): . as $v | any($s[]; . == $v);
        type == "object"
        and .schema == "niwa.authority.check/v1"
        and (.state | in_set(["bound", "record-unusable", "not-dispatched"]))
        and (if .state != "bound" then true else
            (.grant | type == "array")
            and all(.grant[]; type == "object" and (.authority | type == "string"))
            and (.level | in_set(["autonomous", "supervised", "strict"]))
            and (.points | type == "array")
            and all(.points[]; type == "object"
                and (.decider | in_set(["session", "dispatcher", "person"]))
                and (.author_exclusion | in_set(["on", "off"])))
            and any(.points[]; .point == $need)
        end)' "$T/check.json" >/dev/null 2>&1; then
    no_answer "niwa authority check printed no document this script knows"
fi

STATE=$(jq -r .state "$T/check.json")
case "$STATE" in
    record-unusable)
        refuse "niwa reads this session's dispatch record as unusable"
        ;;
    not-dispatched)
        [ -n "$DISPATCHED" ] && refuse "niwa doesn't recognise this dispatched session in $DIR"
        allow "niwa answers not-dispatched: a person's session"
        ;;
esac

# bound
VERDICT=$(jq -r --arg need "$NEED" '. as $d
    | ([.grant[].authority] | if length == 0 then "none" else join(",") end) as $holds
    | first(.points[] | select(.point == $need)) as $p
    | if (any($d.grant[]; .authority == $need) | not) then
          "refuse\tits grant holds \($holds), not \($need)"
      elif $p.decider != "session" then
          "refuse\tat level \($d.level), \($need) is settled by the \($p.decider), not the session"
      elif $p.author_exclusion == "on" then
          "refuse\t\($need) carries author exclusion"
      else
          "allow\tits grant holds \($need) at level \($d.level)"
      end' "$T/check.json") || no_answer "the answer could not be read"
WHY=${VERDICT#*	}
case "$VERDICT" in
    allow*) allow "$WHY" ;;
    *) refuse "$WHY" ;;
esac
