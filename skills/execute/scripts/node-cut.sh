#!/usr/bin/env bash
# node-cut.sh — for /execute: cut a coordinated PR node's branch in its own
# worktree.
#
# The PR node, not the repository, is the unit of branching in a coordinated
# run: each node gets `impl/<slug>-<node-id>`, cut from the tip of the
# repository's default branch, in a dedicated `git worktree`. Never from the
# coordination branch, a predecessor's branch, or HEAD: a node branch must not
# carry the PLAN or the planning chain to the default branch ahead of the
# coordination PR, and a predecessor's work reaches it only by merging first.
#
# Re-running it for a node whose worktree already exists reuses that worktree
# and never re-cuts or rebases the branch. A branch that exists without a
# worktree (locally, or only on the remote after a resume elsewhere) gets a
# worktree on the branch as it stands.
#
# A node whose work items are GitHub issues is asked about before anything is
# made: no branch and no worktree come from a fault report nobody accepted
# (scripts/lib/fault-marking.sh).
#
# Usage: node-cut.sh <slug> <node-id> [--repo-dir <dir>] [--worktree-root <dir>]
#                    [--repo <owner/repo> --github-issues <n>[,<n>...]]
#
#   <slug>           ^[a-z0-9-]+$
#   <node-id>        plan-to-tasks.sh's node-name pattern ^[a-z][a-z0-9-]*$
#   --repo-dir       a local clone of the node's repository; default the
#                    repository of the current directory. A node in another
#                    repository is cut in that repository's clone.
#   --worktree-root  where node worktrees live; default
#                    <top-level>-node-worktrees, next to the checkout this
#                    runs in (or the --repo-dir clone): outside every work
#                    tree and every .git directory. When /execute runs in a
#                    session isolated to its own worktree, the top-level is
#                    that worktree, so its step agents run git next to it
#                    rather than inside the shared checkout's .git, where a
#                    worktree guard refuses them. The worktree is
#                    <root>/<slug>-<node-id>. A node
#                    worktree is found again by its branch (git worktree
#                    list), wherever it lives, so one an earlier version made
#                    under <git-common-dir>/shirabe-node-worktrees is reused.
#   --repo, --github-issues
#                    the node's repository and work items, both together, for a
#                    node whose ISSUE_SOURCE is `github`. Each issue is asked
#                    about, and the first that may not start work stops the
#                    cut, also when the worktree already exists.
#
# Output (stdout), one key=value per line:
#   worktree=<absolute path>
#   branch=impl/<slug>-<node-id>
#   base=<sha>        the default-branch tip the branch was cut from (on a
#                     fresh cut only)
#   cut=new|reused|attached
# With exit 67 instead: refused=not-accepted, or refused=unreadable when it
# can't be told, then issue=<owner/repo>#<n> and next=<what to do>.
#
# Exit codes:
#   0   the worktree is ready
#   64  usage error: a slug or node id outside its pattern, a bad directory
#   65  the default branch could not be fetched
#   66  git worktree add failed
#   67  one of --github-issues is a fault report nobody accepted, or it can't
#       be told; nothing was made, so the same call can be made again
#
# Requires: bash 3.2+, git, and gh and jq for --github-issues.
set -uo pipefail

PROG=node-cut

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: node-cut.sh <slug> <node-id> [--repo-dir <dir>] [--worktree-root <dir>] [--repo <owner/repo> --github-issues <n>[,<n>...]]" >&2
    exit 64
}

[ $# -ge 2 ] || usage_error "expected <slug> <node-id>"
SLUG="$1"; NODE="$2"; shift 2
[[ $SLUG =~ ^[a-z0-9-]+$ ]] || usage_error "slug [$SLUG] is outside ^[a-z0-9-]+\$"
[[ $NODE =~ ^[a-z][a-z0-9-]*$ ]] || usage_error "node id [$NODE] is outside ^[a-z][a-z0-9-]*\$"

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd -P) || exit 64
REPO_DIR=""; WT_ROOT=""; REPO=""; ISSUES=""
SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --repo-dir|--worktree-root|--repo|--github-issues)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage_error "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --repo-dir) REPO_DIR="$2" ;;
                --worktree-root) WT_ROOT="$2" ;;
                --repo) REPO="$2" ;;
                --github-issues) ISSUES="$2" ;;
            esac
            shift 2
            ;;
        *) usage_error "unexpected argument [$1]" ;;
    esac
done

if [[ $SEEN == *" --repo "* || $SEEN == *" --github-issues "* ]]; then
    [[ $REPO =~ ^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._-]+$ ]] \
        || usage_error "--github-issues needs --repo <owner/repo>"
    [[ $ISSUES =~ ^[1-9][0-9]*(,[1-9][0-9]*)*$ ]] \
        || usage_error "--repo needs --github-issues, issue numbers joined by commas"
    # shellcheck source=../../../scripts/lib/fault-marking.sh
    . "$HERE/../../../scripts/lib/fault-marking.sh" || {
        printf 'refused=unreadable\nissue=%s#%s\nnext=run node-cut.sh again from a whole plugin folder\n' "$REPO" "${ISSUES%%,*}"
        exit 67
    }
    for n in ${ISSUES//,/ }; do
        may=0
        fault_may_start "$REPO#$n" || may=$?
        [ "$may" -ne 0 ] || continue
        refused=unreadable
        [ "$may" -ne 1 ] || refused=not-accepted
        printf 'refused=%s\nissue=%s\nnext=%s\n' "$refused" "$REPO#$n" "$(fault_refusal "$may" "$REPO#$n")"
        echo "$PROG: $REPO#$n may not start work ($refused); nothing was made" >&2
        exit 67
    done
fi

if [ -n "$REPO_DIR" ]; then
    cd -- "$REPO_DIR" || usage_error "no directory [$REPO_DIR]"
fi
TOP=$(git rev-parse --show-toplevel) || usage_error "not inside a git repository"
cd -- "$TOP" || exit 64
TOP=$(pwd -P) || exit 64
[ -n "$WT_ROOT" ] || WT_ROOT="$(dirname -- "$TOP")/$(basename -- "$TOP")-node-worktrees"
mkdir -p -- "$WT_ROOT" || usage_error "cannot create [$WT_ROOT]"
WT_ROOT=$(CDPATH='' cd "$WT_ROOT" && pwd -P) || usage_error "cannot resolve [$WT_ROOT]"

BRANCH="impl/$SLUG-$NODE"
WT="$WT_ROOT/$SLUG-$NODE"

# A worktree already holding the branch is reused as it stands.
EXISTING=$(git worktree list --porcelain | awk -v ref="refs/heads/$BRANCH" '
    /^worktree / { wt = substr($0, 10) }
    /^branch / && substr($0, 8) == ref { print wt; exit }')
if [ -n "$EXISTING" ]; then
    printf 'worktree=%s\nbranch=%s\ncut=reused\n' "$EXISTING" "$BRANCH"
    exit 0
fi

# The remote's default branch: its own answer first, then the local symref.
DEFAULT=$(git ls-remote --symref origin HEAD </dev/null \
    | sed -n 's#^ref: refs/heads/\([^[:space:]]*\)[[:space:]]*HEAD$#\1#p')
DEFAULT=${DEFAULT%%$'\n'*}
if [ -z "$DEFAULT" ]; then
    DEFAULT=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD || true)
    DEFAULT=${DEFAULT#origin/}
fi
[ -n "$DEFAULT" ] || { echo "$PROG: cannot tell origin's default branch" >&2; exit 65; }
[[ $DEFAULT =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "$PROG: unusable default branch [$DEFAULT]" >&2; exit 65; }

if git show-ref --verify --quiet "refs/heads/$BRANCH"; then
    # The branch exists without a worktree: attach one, never re-cut it.
    git worktree add -q -- "$WT" "$BRANCH" >&2 || { echo "$PROG: git worktree add failed" >&2; exit 66; }
    printf 'worktree=%s\nbranch=%s\ncut=attached\n' "$WT" "$BRANCH"
    exit 0
fi

git fetch -q origin "+refs/heads/$DEFAULT:refs/remotes/origin/$DEFAULT" </dev/null >&2 || {
    echo "$PROG: could not fetch origin's $DEFAULT" >&2
    exit 65
}
if git ls-remote --exit-code --heads origin "refs/heads/$BRANCH" </dev/null >/dev/null; then
    git fetch -q origin "+refs/heads/$BRANCH:refs/remotes/origin/$BRANCH" </dev/null >&2 || {
        echo "$PROG: could not fetch origin's $BRANCH" >&2
        exit 65
    }
    # Pushed from another checkout: continue that branch, never re-cut it.
    git worktree add -q -b "$BRANCH" -- "$WT" "refs/remotes/origin/$BRANCH" >&2 \
        || { echo "$PROG: git worktree add failed" >&2; exit 66; }
    printf 'worktree=%s\nbranch=%s\ncut=attached\n' "$WT" "$BRANCH"
    exit 0
fi

TIP=$(git rev-parse --verify "refs/remotes/origin/$DEFAULT^{commit}") || {
    echo "$PROG: origin/$DEFAULT does not resolve" >&2
    exit 65
}
git worktree add -q --no-track -b "$BRANCH" -- "$WT" "$TIP" >&2 || {
    echo "$PROG: git worktree add failed" >&2
    exit 66
}
printf 'worktree=%s\nbranch=%s\nbase=%s\ncut=new\n' "$WT" "$BRANCH" "$TIP"
exit 0
