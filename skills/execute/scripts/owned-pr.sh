#!/usr/bin/env bash
# owned-pr.sh -- the old name of the owned-pull-request lookup, kept for one
# release as a wrapper so a caller not yet moved keeps working.
#
# The lookup is skills/execute/scripts/held/held-own.sh, which decides
# ownership from the fleet's record and never reads a pull request's body.
# This script keeps its own argument list and forwards --repo, --head,
# --state and --base there unchanged. --run-id and --take-over are still
# accepted, so an old command line doesn't fail, but neither is read: no run
# marker decides ownership any more, and no pull request is ever restamped.
#
# Usage:
#   owned-pr.sh --repo <owner/repo> --head <branch>
#               --state open|all|open-else-merged
#               [--base <branch>] [--run-id <id> [--take-over]]
#
# Stdout and the exit code are held-own.sh's (0 one URL or none, 2 a read
# failed, 3 several, 5 can't tell, 64 usage). A usage error here exits 64
# before held-own.sh runs.
#
# Requires: bash 3.2+.
set -uo pipefail

PROG=owned-pr
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: owned-pr.sh --repo <owner/repo> --head <branch> --state open|all|open-else-merged [--base <branch>] [--run-id <id> [--take-over]]" >&2
    exit 64
}

FORWARD=()
SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --take-over)
            case "$SEEN" in *" --take-over "*) usage_error "--take-over given more than once" ;; esac
            SEEN="$SEEN--take-over "
            shift
            ;;
        --repo|--head|--base|--state|--run-id)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage_error "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            [ "$1" = --run-id ] || FORWARD+=("$1" "$2")
            shift 2
            ;;
        *) usage_error "unexpected argument [$1]" ;;
    esac
done
case "$SEEN" in *" --state "*) ;; *) usage_error "--state is required" ;; esac

exec "$BASH" "$SELF_DIR/held/held-own.sh" "${FORWARD[@]}"
