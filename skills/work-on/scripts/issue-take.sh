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
#       done: failure_reason names the holder and the next= way forward; or
#       free where the login can't assign issues, unit-claim.sh's exit 14:
#       failure_reason says to get the issue assigned first) or
#       `unreadable` (the read failed; work/take_read has reason= and next=).
#       A free or own issue that is a fault report nobody accepted is
#       `declined` too, and one whose acceptance can't be told is
#       `unreadable` (scripts/lib/fault-marking.sh).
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
#       With the setting on it is kept too when the run yielded to another
#       session of the same login (held-take.sh's work/held_keep): the login
#       is assigned once, so removing it would unassign that session.
#       Otherwise it runs `unit-claim.sh verify-release` and exits with its
#       code: 0 the login is gone, 13 still assigned, 2 the read failed.
#
# With the setting on, read also runs held-read.sh after a free or own claim:
# holder=other or assigned-elsewhere, or a silent claim of another's, is
# `declined`, failure_reason naming the pull request (a silent one with a
# next= for a person); nothing is taken, closed or edited. held-read.sh is
# given the owner/repo#n unit-claim.sh resolved. release, once the unassign
# is confirmed (or at once, when the run assigned nothing), closes the held
# pull request the run's setup opened and stored as work/held_pr
# (held-release.sh); a run that opened its work pull request keeps it.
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
# shellcheck source=../../../scripts/lib/fault-marking.sh
. "$HERE/../../../scripts/lib/fault-marking.sh"
HELD_DIR=${HELD_SCRIPTS_DIR:-"$HERE/../../execute/scripts/held"}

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

# held_on: the held pull request setting is on. An install without
# held-setting.sh has no held pull requests; a setting that can't be read
# stops the caller with exit 2.
held_on() {
    local s hs="$HERE/../../../scripts/held-setting.sh"
    [ -f "$hs" ] || return 1
    s=$(bash "$hs" </dev/null) \
        || { echo "the held pull request setting can't be read; next=set SHIRABE_HELD_PR to on or off" >&2; exit 2; }
    [ "$s" = held=on ]
}
# cant_tell <owner/repo#n>: when the held read classed that pull request
# cant-tell, the words that say the run can't tell whether it is its own.
cant_tell() {
    grep -qF -- "pr=$1 class=cant-tell " <<< "$HOUT" \
        && printf '%s' ", and this run can't tell whether that pull request is its own: the run's login opened it, and the run's record doesn't list it"
    return 0
}
# release_held: close $HELD_PR (held-release.sh) once nothing else is owed.
# 0 or 3 (released, or no longer held) pass; anything else stops the gate.
release_held() {
    local rc=0 out
    out=$(bash "$HELD_DIR/held-release.sh" --pr "$HELD_PR" --session "$S") || rc=$?
    printf '%s\n' "$out"
    case "$rc" in
        0|3) return 0 ;;
    esac
    printf 'next=%s\n' "$(line next "$out")" >&2
    exit 2
}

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
            14)
                put failure_reason "take_issue: $REF is free, and @$LOGIN can't assign issues in ${REF%#*}; next: $(line next "$OUT")" \
                    || { echo "could not store failure_reason" >&2; exit 1; }
                WORD=declined
                ;;
            10|11|12)
                HOLDERS=$(line holders "$OUT")
                put failure_reason "take_issue: $REF is $(line claim "$OUT")${HOLDERS:+ by $HOLDERS}; next: $(line next "$OUT")" \
                    || { echo "could not store failure_reason" >&2; exit 1; }
                WORD=declined
                ;;
            *) WORD=unreadable ;;
        esac
        if [ "$WORD" = free ] || [ "$WORD" = own ]; then
            MAY=0
            fault_may_start "$REF" || MAY=$?
            case "$MAY" in
                0) ;;
                1)
                    put failure_reason "take_issue: $(fault_refusal 1 "$REF")" \
                        || { echo "could not store failure_reason" >&2; exit 1; }
                    WORD=declined
                    ;;
                *)
                    put work/take_read "$OUT
reason=whether $REF may start work can't be told
next=$(fault_refusal "$MAY" "$REF")" || { echo "could not store work/take_read" >&2; exit 1; }
                    WORD=unreadable
                    ;;
            esac
        fi
        if { [ "$WORD" = free ] || [ "$WORD" = own ]; } && held_on; then
            HRC=0
            HOUT=$(bash "$HELD_DIR/held-read.sh" --issue "$REF" --session "$S" 2>&1) || HRC=$?
            put work/held_read "$HOUT" || { echo "could not store work/held_read" >&2; exit 1; }
            if [ "$HRC" -ne 0 ]; then
                WORD=unreadable
            else
                BY=$(sed -En 's/^pr=([^ ]*) class=(other|cant-tell) silent=yes.*/\1/p' <<< "$HOUT" | sed -n 1p)
                REASON=""
                if [ -n "$BY" ]; then
                    REASON="take_issue: $REF is held by $BY, which is silent$(cant_tell "$BY"); next: a person checks $BY, and nothing is taken, closed or edited"
                else
                    case "$(line holder "$HOUT")" in
                        other)
                            BY=$(sed -En 's/^pr=([^ ]*) class=(other|cant-tell) .*/\1/p' <<< "$HOUT" | sed -n 1p)
                            REASON="take_issue: $REF is held by $BY$(cant_tell "$BY"); next: take another issue, or a person checks $BY"
                            ;;
                        assigned-elsewhere) REASON="take_issue: $REF is assigned to another account; next: take another issue" ;;
                        mine|free) ;;
                        *) WORD=unreadable ;;
                    esac
                fi
                if [ -n "$REASON" ]; then
                    put failure_reason "$REASON" || { echo "could not store failure_reason" >&2; exit 1; }
                    WORD=declined
                fi
            fi
        fi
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
                koto context remove "$S" failure_reason >/dev/null || true
                ;;
        esac
        [ "$RC" -eq 0 ] || printf 'next=%s\n' "$(line next "$OUT")" >&2
        exit "$RC"
        ;;
    release)
        # With the setting on, the held pull request this run opened is
        # closed once nothing else is owed (release_held, below).
        HELD_PR=""
        if held_on && koto context exists "$S" work/held_pr >/dev/null; then
            HELD_PR=$(koto context get "$S" work/held_pr) || { echo "could not read work/held_pr" >&2; exit 2; }
        fi
        koto context exists "$S" work/took_issue >/dev/null || {
            [ -z "$HELD_PR" ] || release_held
            echo "this run did not assign the issue; nothing to hand back"; exit 0; }
        koto context exists "$S" pr_url >/dev/null && { echo "this run opened a pull request; the assignment stays"; exit 0; }
        if held_on && koto context exists "$S" work/held_keep >/dev/null; then
            [ -z "$HELD_PR" ] || release_held
            echo "another session of this login holds the issue; the assignment stays"; exit 0
        fi
        need_uc
        OUT=$(bash "$UC" verify-release --issue "$ISSUE" 2>&1)
        RC=$?
        printf '%s\n' "$OUT"
        [ "$RC" -eq 0 ] || printf 'next=%s\n' "$(line next "$OUT")" >&2
        [ "$RC" -eq 0 ] && [ -n "$HELD_PR" ] && release_held
        exit "$RC"
        ;;
    *) usage ;;
esac
