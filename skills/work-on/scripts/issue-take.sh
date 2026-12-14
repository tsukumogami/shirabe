#!/usr/bin/env bash
# issue-take.sh -- the koto side of an issue-backed /work-on run's take and
# hand-back: the take_issue action, take_issue_write's gate and
# release_issue's gate (koto-templates/work-on.md). The reading itself is
# scripts/unit-claim.sh's; this script stores what it printed in the session,
# where a gate's own output can't go, and makes no GitHub write. The writes
# are the agent's, the one command each directive names.
#
#   issue-take.sh read <session> <issue>
#       take_issue's default_action. Runs `unit-claim.sh read --issue <issue>`
#       and stores its lines under the context key work/take_read, and one
#       word under work/take_claim, which take_issue's claim gate routes on:
#       `own` (assigned to the login alone: no
#       write), `free` (the write is owed), `declined` (held, contested or
#       done: failure_reason names the holder and the next= way forward) or
#       `unreadable` (the read failed; work/take_read has reason= and next=).
#       On `free` and `own` it also stores the two commands the run may owe,
#       work/take_write (`gh issue edit <n> --repo <owner/repo> --add-assignee
#       <login>`) and work/release_write (the same with --remove-assignee),
#       which take_issue_write's and release_issue's directives print; on
#       `declined` and `unreadable` neither is stored, and neither state is
#       reached.
#       Exits 0 once the result is stored, 1 when the store failed. It prints
#       the word too.
#
#   issue-take.sh verify-take <session> <issue>
#       take_issue_write's gate. Runs `unit-claim.sh verify-take` and exits
#       with its code: 0 the take is confirmed, 10 another account is
#       assigned, 13 the login is missing, 2 the read failed. On 10 and 13 it
#       writes failure_reason, with the other account or the permission next=.
#       koto also runs the gate as the run enters the state, before the
#       write, when a free issue reads as 13; on 0 it removes failure_reason,
#       so the reason that pre-write read stored doesn't outlive the take.
#
#   issue-take.sh release <session> <issue>
#       release_issue's gate. Exits 0 with no read when this run did not
#       assign the issue itself (no work/took_issue key: a free-form or
#       plan-backed run, or one that found the issue already its own) or when
#       it opened a pull request (pr_url is set): the assignment is kept.
#       Otherwise it runs `unit-claim.sh verify-release` and exits with its
#       code: 0 the login is gone, 13 still assigned, 2 the read failed.
#
# <issue> is `owner/repo#n`, or `#n` for an issue in the current directory's
# repository: work-on.md passes "{{ISSUE_REPO}}#{{ISSUE_NUMBER}}".
# A finding's message is the last stderr line, so each refusal ends with the
# next= way forward there.
#
# Requires: bash 3.2+, koto, and what unit-claim.sh requires (gh, jq).

set -u

HERE=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 2
UC="$HERE/../../../scripts/unit-claim.sh"

usage() { echo "usage: issue-take.sh read|verify-take|release <session> <issue>" >&2; exit 64; }
[ "$#" -eq 3 ] || usage
MODE=$1 S=$2 ISSUE=$3
[ -n "$S" ] && [ -n "$ISSUE" ] || usage
# need_uc: the claim read is there. release asks only once it owes a read,
# so a run that assigned nothing passes without it.
need_uc() { [ -f "$UC" ] || { echo "unit-claim.sh not found at $UC" >&2; exit 2; }; }

# line <key> <text>: the value of the first <key>= line.
line() { sed -n "s/^$1=//p" <<< "$2" | sed -n 1p; }
put() { printf '%s\n' "$2" | koto context add "$S" "$1" >/dev/null; }

case "$MODE" in
    read)
        need_uc
        OUT=$(bash "$UC" read --issue "$ISSUE" 2>&1)
        RC=$?
        put work/take_read "$OUT" || { echo "could not store work/take_read" >&2; exit 1; }
        REF=$(line issue "$OUT")
        LOGIN=$(line login "$OUT")
        case "$RC" in
            0)
                NUM=${REF##*#} REPO=${REF%#*}
                put work/take_write "gh issue edit $NUM --repo $REPO --add-assignee $LOGIN" \
                    && put work/release_write "gh issue edit $NUM --repo $REPO --remove-assignee $LOGIN" \
                    || { echo "could not store the take commands" >&2; exit 1; }
                case "$(line claim "$OUT")" in
                    own) WORD=own ;;
                    *) WORD=free ;;
                esac
                ;;
            10|11|12)
                HOLDERS=$(line holders "$OUT")
                put failure_reason "take_issue: $REF is $(line claim "$OUT")${HOLDERS:+ by $HOLDERS}; next: $(line next "$OUT")" \
                    || { echo "could not store failure_reason" >&2; exit 1; }
                WORD=declined
                ;;
            *) WORD=unreadable ;;
        esac
        put work/take_claim "$WORD" || { echo "could not store work/take_claim" >&2; exit 1; }
        echo "$WORD"
        exit 0
        ;;
    verify-take)
        need_uc
        OUT=$(bash "$UC" verify-take --issue "$ISSUE" 2>&1)
        RC=$?
        printf '%s\n' "$OUT"
        case "$RC" in
            10|13)
                put failure_reason "take_issue_write: $(line reason "$OUT"); next: $(line next "$OUT")" \
                    || { echo "could not store failure_reason" >&2; exit 2; }
                ;;
            0)
                koto context remove "$S" failure_reason >/dev/null 2>&1 || true
                ;;
        esac
        [ "$RC" -eq 0 ] || printf 'next=%s\n' "$(line next "$OUT")" >&2
        exit "$RC"
        ;;
    release)
        koto context exists "$S" work/took_issue >/dev/null 2>&1 || { echo "this run did not assign the issue; nothing to hand back"; exit 0; }
        koto context exists "$S" pr_url >/dev/null 2>&1 && { echo "this run opened a pull request; the assignment stays"; exit 0; }
        need_uc
        OUT=$(bash "$UC" verify-release --issue "$ISSUE" 2>&1)
        RC=$?
        printf '%s\n' "$OUT"
        [ "$RC" -eq 0 ] || printf 'next=%s\n' "$(line next "$OUT")" >&2
        exit "$RC"
        ;;
    *) usage ;;
esac
