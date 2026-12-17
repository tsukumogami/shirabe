#!/usr/bin/env bash
# held-adopt.sh -- adopt, once, a pull request this run opened before the
# fleet record existed.
#
# Before the record, a run stamped every pull request it opened with one
# hidden line, `<!-- shirabe-run: <id> -->`, and decided ownership by reading
# it back. Nothing writes that line any more, and held-own.sh never reads a
# body. A run that is resumed with such a pull request still open adopts it
# here, at its entry, while its session still holds the run_id it stamped
# with: the pull request goes into the fleet's record as `held`, and from
# then on held-own.sh finds it like any other.
#
# It adopts only a live, open pull request on --head in --repo that:
#   - isn't from a fork (isCrossRepository == false),
#   - was authored by the login `gh api user` reports, and
#   - carries exactly the session's own marker (run-id.sh marker prints the
#     session's run_id): a foreign id, a malformed marker or no marker is
#     never adopted.
# When more than one pull request qualifies, none is adopted.
#
# For an adopted coordination pull request (its body carries the old
# coordination declaration), it reads the old PR index once with the codec,
# scripts/lib/coordination-body.sh's cb_parse -- the one place an old body is
# still parsed -- and writes the node pull requests (repository, number, head
# branch from gh) into the record's plan entry.
#
# It runs once per run: it records context key `held_adopted` in --session
# (the adopted URL, or `none`), and a later call finds that key and prints
# adopted=none with no gh call.
#
# Usage:
#   held-adopt.sh --repo <owner/repo> --head <branch> --session <name>
#   held-adopt.sh --here --session <name>
#
# --here is how execute-open.sh and deliver-open.sh call it on a resumed
# session: the repository is read from the checkout's origin remote (a
# github.com URL) and the head is the checked-out branch. When either can't
# be read, it prints adopted=none and records nothing, with no gh call, so a
# later entry from a checkout that can tries again.
#
# Output and exit codes:
#   0   adopted=<url>, or adopted=none
#   2   a read or a write failed: one next= line; held_adopted is not
#       recorded, so the next entry tries again
#   64  usage error
#
# Exact gh invocations:
#   gh api user
#   gh pr list --repo <repo> --head <branch> --state open
#       --json number,url,isCrossRepository,author,headRefName,body --limit 100
#   gh pr view <n> --repo <node-repo> --json headRefName   (per indexed node)
#
# Requires: bash 3.2+, jq, koto, gh.
set -uo pipefail

PROG=held-adopt
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
ROOT_DIR="$SELF_DIR/../../../.."
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh" || exit 64

RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'
RE_LOGIN='^[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?$'
RE_URL='^https://[A-Za-z0-9.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[1-9][0-9]*$'

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: held-adopt.sh --repo <owner/repo> --head <branch> --session <name> | --here --session <name>" >&2
    exit 64
}

REPO=""; HEAD=""; SESSION=""; HERE_MODE=0
SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --here)
            case "$SEEN" in *" --here "*) usage_error "--here given more than once" ;; esac
            SEEN="$SEEN--here "; HERE_MODE=1; shift
            ;;
        --repo|--head|--session)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage_error "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --repo) REPO="$2" ;;
                --head) HEAD="$2" ;;
                --session) SESSION="$2" ;;
            esac
            shift 2
            ;;
        *) usage_error "unexpected argument [$1]" ;;
    esac
done
[[ $SESSION =~ $RE_SESSION ]] || usage_error "--session is not a koto session name"
if [ "$HERE_MODE" -eq 1 ]; then
    [ -z "$REPO$HEAD" ] || usage_error "--here reads the repository and the head from the checkout; give neither"
    ORIGIN=$(git remote get-url origin 2>/dev/null) || ORIGIN=""
    REPO=$(sed -n -E 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$#\2#p' <<<"$ORIGIN")
    REPO="${REPO%.git}"
    HEAD=$(git symbolic-ref --quiet --short HEAD 2>/dev/null) || HEAD=""
    if ! hl_valid_slug "$REPO" || ! hl_valid_branch "$HEAD"; then
        printf 'adopted=none\n'
        exit 0
    fi
fi
hl_valid_slug "$REPO" || usage_error "--repo is not owner/repo"
hl_valid_branch "$HEAD" || usage_error "--head is not a branch name"
OWNER="${REPO%%/*}"; NAME="${REPO#*/}"

KOTO="${KOTO_BIN:-koto}"
NEXT="check gh auth status and that koto can read session $SESSION, then run held-adopt.sh --repo $REPO --head $HEAD --session $SESSION again"
failed() {
    echo "$PROG: $1" >&2
    printf 'next=%s\n' "$NEXT"
    exit 2
}

# Once per run.
"$KOTO" context exists "$SESSION" held_adopted </dev/null >/dev/null 2>&1
case "$?" in
    0) printf 'adopted=none\n'; exit 0 ;;
    1) ;;
    *) failed "could not check held_adopted in session $SESSION" ;;
esac

done_with() { # done_with <url|none>
    printf '%s' "$1" | "$KOTO" context add "$SESSION" held_adopted >/dev/null 2>&1 \
        || failed "could not record held_adopted in session $SESSION"
    printf 'adopted=%s\n' "$1"
    exit 0
}

OUT=$(bash "$ROOT_DIR/scripts/fleet-id.sh" get "$SESSION" </dev/null 2>/dev/null) \
    || failed "session $SESSION has no fleet id to record an adoption under"
FLEET="${OUT#fleet_id=}"
hl_valid_id "$FLEET" || failed "session $SESSION holds an unusable fleet id"

RUN_ID=$(bash "$SELF_DIR/../run-id.sh" get "$SESSION" </dev/null 2>/dev/null)
case "$?" in
    0) ;;
    67) done_with none ;;   # no run id: this run never stamped anything
    *) failed "could not read the run id of session $SESSION" ;;
esac

USER_JSON=$(gh api user </dev/null 2>/dev/null) || failed "gh api user failed"
LOGIN=$(jq -r 'if type == "object" then (.login // "") else "" end' <<<"$USER_JSON" 2>/dev/null) \
    || failed "gh api user returned something that is not a JSON object"
[[ $LOGIN =~ $RE_LOGIN ]] || failed "gh api user returned an unusable login"

LIST=$(gh pr list --repo "$REPO" --head "$HEAD" --state open \
    --json number,url,isCrossRepository,author,headRefName,body --limit 100 </dev/null 2>/dev/null) \
    || failed "gh pr list failed for $REPO head $HEAD"
CANDS=$(jq -c --arg login "$LOGIN" --arg head "$HEAD" '
    if type != "array" then error("not an array") else . end
    | .[] | select(type == "object" and .isCrossRepository == false
        and (.author.login // "") == $login and .headRefName == $head
        and (.number | type) == "number")' <<<"$LIST" 2>/dev/null) \
    || failed "gh pr list returned something that is not a JSON array of pull requests"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-adopt.XXXXXX") || failed "mktemp failed"
trap 'rm -rf "$WORK"' EXIT

MATCH=""; N=0
while IFS= read -r pr; do
    [ -n "$pr" ] || continue
    jq -r '.body // ""' <<<"$pr" >"$WORK/body.md" || failed "could not read a pull request body"
    ID=$(bash "$SELF_DIR/../run-id.sh" marker "$WORK/body.md" </dev/null 2>/dev/null) || continue
    [ "$ID" = "$RUN_ID" ] || continue
    MATCH="$pr"; N=$((N + 1))
    cp "$WORK/body.md" "$WORK/adopted.md"
done <<EOF
$CANDS
EOF
[ "$N" -eq 1 ] || done_with none

NUM=$(jq -r .number <<<"$MATCH")
URL=$(jq -r '.url // ""' <<<"$MATCH")
[[ $URL =~ $RE_URL ]] || failed "the pull request's URL is unusable"
KEY=$(hl_key_held "$OWNER" "$NAME" "$NUM") || failed "the pull request can't be keyed in the record"
hl_held_json "$REPO" "$NUM" "" "$HEAD" held | hl_write "$FLEET" "$KEY" 2>/dev/null \
    || failed "could not write $KEY to the fleet record"

# A coordination pull request: its old PR index, once, into the plan entry.
if grep -q '^> This is a \*\*coordination PR\*\*' "$WORK/adopted.md"; then
    # shellcheck source=../../../../scripts/lib/coordination-body.sh
    . "$ROOT_DIR/scripts/lib/coordination-body.sh" || failed "the coordination body codec can't be loaded"
    PARSED=$(cb_parse "$WORK/adopted.md" "$REPO" "$NUM" 2>/dev/null) \
        || failed "the adopted coordination pull request's index can't be read"
    REFS=$(jq -r '[.nodes[]?, (.follow_ups[]?[]?)] | .[] | "\(.repo) \(.pr)"' <<<"$PARSED") \
        || failed "the adopted coordination pull request's index can't be read"
    NODES='[]'
    while read -r r n; do
        [ -n "${r:-}" ] || continue
        hl_valid_slug "$r" && hl_valid_number "$n" || failed "the index names a pull request outside the grammar"
        H=$(gh pr view "$n" --repo "$r" --json headRefName </dev/null 2>/dev/null | jq -r '.headRefName // ""') \
            || failed "gh pr view failed for an indexed pull request"
        hl_valid_branch "$H" || failed "an indexed pull request's head branch is unusable"
        NODES=$(jq -c --arg r "$r" --argjson n "$n" --arg h "$H" '. + [{repo: $r, number: $n, head: $h}]' <<<"$NODES")
    done <<EOF
$REFS
EOF
    PKEY=$(hl_key_plan "$OWNER" "$NAME" "$NUM") || failed "the plan entry can't be keyed"
    jq -nc --arg r "$REPO" --argjson n "$NUM" --argjson nodes "$NODES" '{repo: $r, number: $n, nodes: $nodes}' \
        | hl_write "$FLEET" "$PKEY" 2>/dev/null || failed "could not write $PKEY to the fleet record"
fi

done_with "$URL"
