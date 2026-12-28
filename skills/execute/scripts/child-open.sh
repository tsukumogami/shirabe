#!/usr/bin/env bash
# child-open.sh -- the one open of a coordinated run's /work-on child.
#
# The step agent runs this from the hand-off (references/step-agent-handoff.md,
# "The coordinated template") where it would run `koto init`: the arguments
# are the same. It opens the child through scripts/koto-open.sh, which sends
# the unit-cost `session_opened` event once the child is open
# (docs/designs/DESIGN-fleet-cost-emit.md), and adds unit.mode=plan_backed to
# that event. The child itself is the one `koto init` would open: the same
# template, variables, directory and dispatcher.
#
# A work item that is a GitHub issue (ISSUE_SOURCE=github) is asked about
# first, for a new child and an attached one: no child opens on a fault report
# nobody accepted (scripts/lib/fault-marking.sh). gh reads ISSUE_NUMBER in the
# repository of the directory this runs in, as the child does.
#
# Usage:
#   child-open.sh <session> --template <path> [--var <NAME>=<value>]...
#                 [--attach-live] --dispatched-by <session>
#
# Every option takes its value as the next argument. A variable given twice
# goes to koto as it is, which refuses it (duplicate_var).
#
# Output and exit codes are koto-open.sh's: `opened=new` or `opened=attached`
# (then `rebound=`) and exit 0; `refused=<code>` with koto's own message on
# stderr and koto's exit code; `failed=<kind>`. This script adds:
#   recorded=<path>   the last line of stderr after refused=var_mismatch on
#                     PLAN_DOC, and only then: the PLAN path the child was
#                     opened with (child-open-wording.tsv);
#   refused=not-accepted
#                     exit 2: the issue is a fault report nobody accepted;
#                     `issue=` and `next=` follow;
#   refused=unreadable
#                     exit 2: whether it is one can't be told; `issue=`,
#                     `reason=` and `next=` follow. Neither refusal writes
#                     anything, so the same call can be made again;
#   error=usage       exit 64: an unknown option, a --var that isn't
#                     <NAME>=<value>, an argument missing, or a GitHub item
#                     whose ISSUE_NUMBER is no number. Nothing is opened;
#   failed=jq_missing exit 127: jq isn't on PATH. Nothing is opened.
#
# The values reach koto in a private file koto-open.sh removes; none is ever
# run or put on another command line.
#
# Requires: bash 3.2+, jq, koto, and gh for a GitHub item.
set -uo pipefail

PROG=child-open
RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'
RE_VAR='^[A-Za-z_][A-Za-z0-9_]*='

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd) || exit 1
KOTO_OPEN="$HERE/../../../scripts/koto-open.sh"

usage_error() {
    printf 'error=usage\n'
    printf '%s: %s\n' "$PROG" "$1" >&2
    printf 'usage: child-open.sh <session> --template <path> [--var <NAME>=<value>]... [--attach-live] --dispatched-by <session>\n' >&2
    exit 64
}

SESSION=""
TEMPLATE=""
DISPATCHER=""
ATTACH=""
PAIRS=()
GITHUB=""
NUMBER=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --template|--dispatched-by|--var)
            [ "$#" -ge 2 ] || usage_error "$1 needs a value"
            case "$1" in
                --template) TEMPLATE="$2" ;;
                --dispatched-by) DISPATCHER="$2" ;;
                --var)
                    [[ "$2" =~ $RE_VAR ]] || usage_error "--var needs <NAME>=<value>, got: $2"
                    PAIRS+=("${2%%=*}" "${2#*=}")
                    case "$2" in
                        ISSUE_SOURCE=github) GITHUB=1 ;;
                        ISSUE_NUMBER=*) NUMBER="${2#*=}" ;;
                    esac
                    ;;
            esac
            shift ;;
        --attach-live) ATTACH=--attach-live ;;
        -*) usage_error "unknown option: $1" ;;
        *)
            [ -z "$SESSION" ] || usage_error "unexpected argument: $1"
            SESSION="$1" ;;
    esac
    shift
done

[[ "$SESSION" =~ $RE_SESSION ]] || usage_error "the session name must match $RE_SESSION"
[ -n "$TEMPLATE" ] || usage_error "--template is required"
[[ "$DISPATCHER" =~ $RE_SESSION ]] || usage_error "--dispatched-by is required and must match $RE_SESSION"
[ -z "$GITHUB" ] || [[ "$NUMBER" =~ ^[1-9][0-9]*$ ]] \
    || usage_error "ISSUE_SOURCE=github needs an ISSUE_NUMBER that is a number"

if ! command -v jq >/dev/null 2>&1; then
    printf 'failed=jq_missing\n'
    printf '%s: jq is not on PATH; nothing was opened\n' "$PROG" >&2
    exit 127
fi

if [ -n "$GITHUB" ]; then
    MAY=2
    REFUSAL="run child-open.sh again from a whole plugin folder"
    # shellcheck source=../../../scripts/lib/fault-marking.sh
    if . "$HERE/../../../scripts/lib/fault-marking.sh"; then
        MAY=0
        fault_may_start "$NUMBER" || MAY=$?
        REFUSAL=$(fault_refusal "$MAY" "$NUMBER")
    fi
    if [ "$MAY" -ne 0 ]; then
        if [ "$MAY" -eq 1 ]; then
            printf 'refused=not-accepted\nissue=%s\n' "$NUMBER"
        else
            printf "refused=unreadable\nissue=%s\nreason=whether %s may start work can't be told\n" "$NUMBER" "$NUMBER"
        fi
        printf 'next=%s\n' "$REFUSAL"
        printf '%s: %s; nothing was opened\n' "$PROG" "$REFUSAL" >&2
        exit 2
    fi
fi

ARGS_DIR=$(bash "$KOTO_OPEN" --alloc-dir) || {
    printf 'failed=args_file\n'
    printf '%s: could not make a private directory; nothing was opened\n' "$PROG" >&2
    exit 1
}
# koto-open.sh removes the directory with the file. This covers the exits
# before it runs.
trap 'rm -rf -- "$ARGS_DIR"' EXIT

if ! jq -nc '[$ARGS.positional as $p | range(0; $p | length; 2) | [$p[.], $p[. + 1]]]' \
    --args -- ${PAIRS[@]+"${PAIRS[@]}"} >"$ARGS_DIR/args.json"; then
    printf 'failed=args_file\n'
    printf '%s: could not write the variables; nothing was opened\n' "$PROG" >&2
    exit 1
fi

bash "$KOTO_OPEN" "$SESSION" "$TEMPLATE" "$ARGS_DIR/args.json" ${ATTACH:+"$ATTACH"} \
    --dispatched-by "$DISPATCHER" --wording "$HERE/child-open-wording.tsv" \
    --event-field unit.mode=plan_backed
