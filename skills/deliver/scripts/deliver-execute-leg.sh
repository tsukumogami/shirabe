#!/usr/bin/env bash
# deliver-execute-leg.sh -- /deliver's two reads around the execute leg, run
# as default actions.
#
# koto substitutes only {{VAR}} values and captures into a command or a
# directive, never ${context.<key>}, so a value this run holds in context
# reaches /execute's arguments only through a capture, and a value a lost leg
# should name reaches the result only through a context key a script writes.
# This script is both of those, and nothing else: it makes no GitHub call and
# no repository write.
#
# Modes:
#
#   handover   mode_route's default action, captured as EXEC_HANDOVER, which
#              execute_run's directive appends to /execute's arguments. It
#              runs scripts/plan-mode.sh on docs/plans/PLAN-<topic>.md. On a
#              coordinated PLAN (plan-mode.sh exit 10) it reads `checked_pr`,
#              the PR scoped_check verified (the one /scope published), from
#              this session's context and prints exactly
#                --coordination-pr <url>
#              followed by ` --store <value>` when --store is not empty, so
#              /execute's setup checks the coordination PR and the store it
#              was handed (a single-pr /execute refuses both flags, which is
#              why nothing else gets them). On any other PLAN it prints
#                none
#              which the directive reads as "append nothing".
#              With held pull requests on (scripts/held-setting.sh), the
#              flags end with ` --fleet <id>`, this session's fleet_id, and a
#              single-pr PLAN prints `--fleet <id>` in place of `none`: the
#              pull request /scope published is in this fleet's record, and
#              /execute adopts it only as a session of the same fleet. With
#              the setting off no line names a fleet. The id is its own word
#              because koto refuses a captured value holding `=`.
#   lost       execute_lost's default action, on the way to done_error when
#              the execute leg was refused or its request isn't in this host's
#              request store. It reads `koto status execute-<topic>` (read
#              only) and writes the execute session's state to this session's
#              `execute_state` key, which the terminals' result maps carry:
#              its current_state when that matches ^[a-z][a-z0-9_]*$ (a
#              session koto removed at its terminal still reports its state),
#              `absent` when koto answers that no such session exists here,
#              or without asking when no session can have that name, and
#              `unreadable` for anything else. It prints
#                execute_state=<value>
#   waiting    execute_returned's default action, when /execute returned and
#              the execute leg is still open and unbound. /execute invoked on
#              a run at done_waiting whose questions are still open opens
#              nothing (execute-open.sh exits 3), and koto can't bind a leg
#              to a session at a terminal (session_terminal), so the leg stays
#              open. This mode reads `koto status execute-<topic>` and each
#              question in its result (`koto decisions history`), all read
#              only. When the session stands at done_waiting with outcome
#              waiting and at least one of its questions is still open, it
#              writes those questions to this session's `question` key,
#              space-separated, and `execute_waiting` = yes, and prints
#                execute_waiting=yes
#                question=<identity>   (one line each)
#              Anything else (another state, no open question, a question
#              outside the identity pattern, a read that fails) writes
#              `execute_waiting` = no and prints execute_waiting=no: the run
#              then records the child-absent result as before.
#
# Usage:
#   deliver-execute-leg.sh handover --topic <slug> [--session <name>] [--store github|session|""]
#   deliver-execute-leg.sh lost --topic <slug> [--session <name>]
#   deliver-execute-leg.sh waiting --topic <slug> [--session <name>]
#
# The session is koto's $KOTO_TICK_SESSION when koto set it, else --session,
# as deliver-probe.sh takes it.
#
# Exit codes:
#   0   handover: a line was printed; lost: execute_state was written;
#       waiting: execute_waiting (and on yes, question) was written
#   64  usage error (a topic, session or store outside its pattern); nothing
#       read or written
#   66  handover: a `koto context` read failed, or on a coordinated PLAN the
#       session holds no checked_pr or one outside the PR-URL pattern
#       (scoped_check's gate guarantees one, so this is a broken run, stopped
#       loudly rather than handed to /execute without its PR), or the held
#       setting is neither on nor off, or it is on and the session has no
#       fleet_id (a next= line on stderr says how to set it); lost: the
#       `koto context add` failed; waiting: a `koto context add` failed
#
# Reads koto's context, status and decision history, the held setting and the
# PLAN's frontmatter; writes only this session's execute_state, execute_waiting and
# question. bash 3.2.
set -uo pipefail

PROG=deliver-execute-leg
HERE=$(cd "$(dirname "$0")" && pwd)
PLUGIN=$(cd "$HERE/../../.." && pwd)
PLAN_MODE="$PLUGIN/scripts/plan-mode.sh"
HELD_SETTING="$PLUGIN/scripts/held-setting.sh"
FLEET_ID="$PLUGIN/scripts/fleet-id.sh"
# shellcheck source=../../../scripts/lib/session-name.sh
. "$PLUGIN/scripts/lib/session-name.sh" || exit 64

RE_TOPIC='^[a-z0-9][a-z0-9-]*$'
RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'
RE_STORE='^(github|session)?$'
RE_PR_URL='^https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/pull/[1-9][0-9]*$'
RE_STATE='^[a-z][a-z0-9_]*$'
RE_QUESTION='^[A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9][A-Za-z0-9_.-]*$'

usage() {
    printf '%s: %s\n' "$PROG" "$1" >&2
    printf 'usage: deliver-execute-leg.sh handover --topic <slug> [--session <name>] [--store github|session]\n' >&2
    printf '       deliver-execute-leg.sh lost --topic <slug> [--session <name>]\n' >&2
    printf '       deliver-execute-leg.sh waiting --topic <slug> [--session <name>]\n' >&2
    exit 64
}

MODE="${1:-}"
case "$MODE" in
    handover|lost|waiting) shift ;;
    *) usage "the first argument must be handover, lost or waiting" ;;
esac
TOPIC=""; SESSION_ARG=""; STORE=""; SEEN=" "
while [ "$#" -gt 0 ]; do
    case "$1" in
        --topic|--session|--store)
            [ "$#" -ge 2 ] || usage "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --topic) TOPIC="$2" ;;
                --session) SESSION_ARG="$2" ;;
                --store)
                    [ "$MODE" = handover ] || usage "--store applies only to handover"
                    STORE="$2" ;;
            esac
            shift ;;
        *) usage "unknown argument: $1" ;;
    esac
    shift
done
[[ "$TOPIC" =~ $RE_TOPIC ]] || usage "--topic [$TOPIC] does not match $RE_TOPIC"
[[ "$STORE" =~ $RE_STORE ]] || usage "--store [$STORE] is not github or session"
SESSION="${KOTO_TICK_SESSION:-$SESSION_ARG}"
[[ "$SESSION" =~ $RE_SESSION ]] && session_name_ok "$SESSION" || usage "no usable session: --session is empty or invalid and KOTO_TICK_SESSION is unset"

case "$MODE" in
handover)
    rc=0
    "$BASH" "$PLAN_MODE" "docs/plans/PLAN-$TOPIC.md" </dev/null >/dev/null || rc=$?
    # FLEET_ARG is ` --fleet <id>` with held pull requests on, else empty. A
    # multi-pr PLAN, or one with no mode, never starts /execute.
    FLEET_ARG=""
    if [ "$rc" -eq 0 ] || [ "$rc" -eq 10 ]; then
        HELD=$("$BASH" "$HELD_SETTING" </dev/null) || {
            printf '%s: the held pull request setting could not be read\n%s\n' "$PROG" "$HELD" >&2
            exit 66
        }
        if [ "$HELD" = held=on ]; then
            frc=0
            FOUT=$("$BASH" "$FLEET_ID" get "$SESSION" </dev/null) || frc=$?
            if [ "$frc" -eq 3 ]; then
                printf '%s: held pull requests are on and this session has no fleet id, so /execute could not tell that the pull request /scope published is its own\n' "$PROG" >&2
                printf 'next=print the id /scope used with fleet-id.sh get scope-%s, store it with fleet-id.sh set %s <id>, and tick again\n' "$TOPIC" "$SESSION" >&2
                exit 66
            elif [ "$frc" -ne 0 ]; then
                printf '%s: the session'"'"'s fleet id could not be read\n%s\n' "$PROG" "$FOUT" >&2
                exit 66
            fi
            FLEET_ARG=" --fleet ${FOUT#fleet_id=}"
        fi
    fi
    if [ "$rc" -ne 10 ]; then
        FLEET_ARG=${FLEET_ARG# }
        printf '%s\n' "${FLEET_ARG:-none}"
        exit 0
    fi
    # Only `exists` answering 1 means the key is absent; any other answer is
    # a failed read.
    erc=0
    koto context exists "$SESSION" checked_pr </dev/null >/dev/null || erc=$?
    case "$erc" in
        0) ;;
        1) printf '%s: the session holds no checked_pr on a coordinated PLAN; scoped_check should have written it\n' "$PROG" >&2
           exit 66 ;;
        *) printf '%s: koto context exists failed for checked_pr\n' "$PROG" >&2
           exit 66 ;;
    esac
    PR=$(koto context get "$SESSION" checked_pr </dev/null) || {
        printf '%s: koto context get failed for checked_pr\n' "$PROG" >&2
        exit 66
    }
    [[ "$PR" =~ $RE_PR_URL ]] || {
        printf '%s: checked_pr is not a pull request URL; nothing was handed to /execute\n' "$PROG" >&2
        exit 66
    }
    if [ -n "$STORE" ]; then
        printf -- '--coordination-pr %s --store %s%s\n' "$PR" "$STORE" "$FLEET_ARG"
    else
        printf -- '--coordination-pr %s%s\n' "$PR" "$FLEET_ARG"
    fi
    exit 0
    ;;
lost)
    STATE=unreadable
    if ! session_name_ok "execute-$TOPIC"; then
        # Some koto versions refuse such a name (tsukumogami/shirabe#2953).
        STATE=absent
    elif ST=$(koto status "execute-$TOPIC" </dev/null); then
        cur=$(printf '%s' "$ST" | jq -r 'if type == "object" and (.current_state | type) == "string" then .current_state else "" end') || cur=""
        [[ "$cur" =~ $RE_STATE ]] && STATE="$cur"
    elif [ "$?" -eq 2 ]; then # the exit of koto status, just above
        nf=$(printf '%s' "$ST" | jq -r 'if type == "object" and (.error | type) == "string" and (.error | test("not found")) then "yes" else "no" end') || nf=no
        [ "$nf" = yes ] && STATE=absent
    fi
    printf '%s' "$STATE" | koto context add "$SESSION" execute_state >/dev/null || {
        printf '%s: koto context add failed for execute_state\n' "$PROG" >&2
        exit 66
    }
    printf 'execute_state=%s\n' "$STATE"
    exit 0
    ;;
waiting)
    # Every read that fails leaves OPEN empty, which reads as "not waiting":
    # the run then records child-absent, as it did before this read existed.
    # The key is cleared first, so a write that fails below leaves it absent
    # (no edge out) rather than holding an earlier answer.
    erc=0
    koto context exists "$SESSION" execute_waiting </dev/null >/dev/null || erc=$?
    case "$erc" in
        0) koto context remove "$SESSION" execute_waiting </dev/null >/dev/null || {
               printf '%s: koto context remove failed for execute_waiting\n' "$PROG" >&2
               exit 66
           } ;;
        1) ;;
        *) printf '%s: koto context exists failed for execute_waiting\n' "$PROG" >&2
           exit 66 ;;
    esac
    OPEN=""
    src=0
    ST=$(koto status "execute-$TOPIC" </dev/null) || src=$?
    if [ "$src" -eq 0 ]; then
        QS=$(printf '%s' "$ST" | jq -r 'select(.current_state == "done_waiting" and .result.payload.outcome == "waiting")
            | .result.payload.question // "" | strings') || QS=""
        for q in $QS; do
            [[ "$q" =~ $RE_QUESTION ]] || { OPEN=""; break; }
            h=$(koto decisions history -- "$q" </dev/null) || { OPEN=""; break; }
            if printf '%s' "$h" | jq -e '.open == true' >/dev/null; then
                OPEN="${OPEN:+$OPEN }$q"
            fi
        done
    fi
    if [ -n "$OPEN" ]; then
        printf '%s' "$OPEN" | koto context add "$SESSION" question >/dev/null || {
            printf '%s: koto context add failed for question\n' "$PROG" >&2
            exit 66
        }
        W=yes
    else
        W=no
    fi
    printf '%s' "$W" | koto context add "$SESSION" execute_waiting >/dev/null || {
        printf '%s: koto context add failed for execute_waiting\n' "$PROG" >&2
        exit 66
    }
    printf 'execute_waiting=%s\n' "$W"
    for q in $OPEN; do printf 'question=%s\n' "$q"; done
    exit 0
    ;;
esac
