#!/usr/bin/env bash
# adopt-or-create-pr.sh — for /execute's orchestrator_setup: find the home PR
# this run owns on a branch, open one when the directive says to create it, and
# record it.
#
# The agent runs this script from orchestrator_setup's directive; it is never a
# default action, because `gh pr create`'s success is itself the externally
# visible event (references/default-action-conversion.md). What it records, it
# records from held/held-own.sh's output only: the home PR's URL as the koto
# context key `home_pr`, and `waiting` as `<url>:human`. No transition and no
# agent evidence ever writes `home_pr`.
#
# Every lookup goes through held/held-own.sh with --session, so ownership is
# the fleet's record: a PR this script opens is written to the record right
# after `gh pr create` (held/held-record.sh), with the setting on or off, and
# its body is plain -- a line naming the work and nothing that names a tool,
# a fleet or a run. With the setting off, a PR the record doesn't list (a
# /scope PR from before the record) is still adopted on the login-and-branch
# match.
#
# Usage:
#   adopt-or-create-pr.sh --session <koto-session> --repo <owner/repo>
#                         --head <branch>
#                         [--create --plan-slug <slug> --plan-doc <path>]
#                         [--take-over --plan-slug <slug>]
#
#   --session    ^[A-Za-z0-9][A-Za-z0-9._-]*$
#   --repo       a single owner/repo, the run's recorded write set
#   --head       the branch the PR's head must be, pattern as held-own.sh's
#   --create     when no owned PR exists, open one as a draft:
#                  gh pr create --draft --repo <repo> --head <branch>
#                    --title "impl: <slug>" --body-file <file>
#                where the file is a line naming the work ("Implements
#                <path>." only when scripts/pr-workflow-content.sh prints
#                include for the repository, since the PLAN is deleted when
#                the work completes); then write the new PR to the fleet's
#                record, resolve again, and record what the lookup finds.
#   --take-over  accepted for one release and no longer acted on: no PR is
#                restamped. A PR the fleet can't tell is its own (exit 6) is
#                closed or adopted by a person. It still needs --plan-slug
#                and --head impl/<plan-slug>.
#   --plan-slug  ^[a-z0-9-]+$            (required with --create)
#   --plan-doc   ^[A-Za-z0-9._/+-]+\.md$, no `..` segment   (required with --create)
#
# Each flag appears at most once, as `--flag value`.
#
# Exit codes, mapped to /execute's steps (orchestrator_setup in execute.md):
#   0   one owned PR: recorded, and its URL is on stdout
#   2   a lookup read failed                     -> execute:status-read
#   3   several owned PRs (held-own.sh 3); or,   -> execute:pr-adopt
#       after --create, the lookup still finds
#       none or several
#   4   no owned PR and no --create: nothing     -> the caller's create path
#       recorded (the current-branch check, and
#       the pre-push check on impl/<slug>)
#   5   gh pr create failed, or the new PR       -> orchestrator_setup blocked
#       could not be written to the record
#   6   a PR on the branch the fleet can't tell  -> execute:pr-adopt; a person
#       is its own (held-own.sh 5); nothing         closes it or adopts it
#       recorded, nothing created; its next=
#       line is relayed on stderr
#   64  usage error; no gh or koto call made
#   70  the koto context write failed
#
# Requires: bash 3.2+, jq (through held-own.sh), gh, koto.
set -uo pipefail

PROG=adopt-or-create-pr

RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'
RE_REPO='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
RE_BRANCH='^[A-Za-z0-9._/-]+$'
RE_SLUG='^[a-z0-9-]+$'
# --plan-doc takes a + because a niwa instance directory is named
# <workspace>+<instance>, so an absolute PLAN path under one holds it.
RE_DOC='^[A-Za-z0-9._/+-]+\.md$'
RE_URL='^https://[A-Za-z0-9.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[1-9][0-9]*$'

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: adopt-or-create-pr.sh --session <s> --repo <owner/repo> --head <branch> [--create --plan-slug <slug> --plan-doc <path>] [--take-over --plan-slug <slug>]" >&2
    exit 64
}

SESSION=""; REPO=""; HEAD=""; CREATE=0; SLUG=""; DOC=""; TAKE_OVER=0
SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --take-over)
            case "$SEEN" in *" --take-over "*) usage_error "--take-over given more than once" ;; esac
            SEEN="$SEEN--take-over "
            TAKE_OVER=1
            shift
            ;;
        --session|--repo|--head|--plan-slug|--plan-doc)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage_error "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --session) SESSION="$2" ;;
                --repo) REPO="$2" ;;
                --head) HEAD="$2" ;;
                --plan-slug) SLUG="$2" ;;
                --plan-doc) DOC="$2" ;;
            esac
            shift 2
            ;;
        --create)
            case "$SEEN" in *" --create "*) usage_error "--create given more than once" ;; esac
            SEEN="$SEEN--create "
            CREATE=1
            shift
            ;;
        *) usage_error "unexpected argument [$1]" ;;
    esac
done

[[ $SESSION =~ $RE_SESSION ]] || usage_error "--session [$SESSION] is not a koto session name"
[[ $REPO =~ $RE_REPO ]] || usage_error "--repo [$REPO] is not a single owner/repo"
case "/$REPO/" in */./*|*/../*) usage_error "--repo [$REPO] names a dot path segment" ;; esac
[[ $HEAD =~ $RE_BRANCH ]] || usage_error "--head [$HEAD] is not an allowed branch name"
case "$HEAD" in -*|/*|*..*|*/) usage_error "--head [$HEAD] is not an allowed branch name" ;; esac
if [ "$CREATE" -eq 1 ]; then
    [[ $SLUG =~ $RE_SLUG ]] || usage_error "--plan-slug [$SLUG] must match ^[a-z0-9-]+\$"
    [[ $DOC =~ $RE_DOC ]] || usage_error "--plan-doc [$DOC] must be a plain .md path"
    case "/$DOC/" in */../*) usage_error "--plan-doc [$DOC] names a .. segment" ;; esac
elif [ "$TAKE_OVER" -eq 1 ]; then
    [ -z "$DOC" ] || usage_error "--plan-doc goes with --create"
else
    [ -z "$SLUG$DOC" ] || usage_error "--plan-slug and --plan-doc go with --create or --take-over"
fi
# A takeover is bound to this PLAN's own shared branch. Any other head -- the
# branch the user happens to be on, another PLAN's impl/<slug>, a coordinated
# node branch -- may carry a live run's PR, and restamping it would hand that
# run's PR to this one.
if [ "$TAKE_OVER" -eq 1 ]; then
    [[ $SLUG =~ $RE_SLUG ]] || usage_error "--take-over needs --plan-slug: it only takes over impl/<plan-slug>"
    [ "$HEAD" = "impl/$SLUG" ] \
        || usage_error "--take-over only takes over this PLAN's own branch impl/$SLUG, not [$HEAD]"
fi

SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
OWN="$SELF_DIR/held/held-own.sh"

lookup() {
    URL=$("$BASH" "$OWN" --repo "$REPO" --head "$HEAD" --state open --session "$SESSION" </dev/null)
    LOOKUP_RC=$?
}

record() {
    [[ $URL =~ $RE_URL ]] || { echo "$PROG: held-own.sh printed [$URL], not a PR URL" >&2; exit 2; }
    printf '%s' "$URL" | koto context add "$SESSION" home_pr >/dev/null \
        || { echo "$PROG: could not record home_pr" >&2; exit 70; }
    printf '%s' "$URL:human" | koto context add "$SESSION" waiting >/dev/null \
        || { echo "$PROG: could not record waiting" >&2; exit 70; }
    printf '%s\n' "$URL"
    exit 0
}

lookup
case "$LOOKUP_RC" in
    0) [ -n "$URL" ] && record ;;
    2) exit 2 ;;
    3) exit 3 ;;
    5) echo "$PROG: a PR on $REPO head $HEAD is one this fleet can't tell is its own; nothing recorded" >&2
       sed -n '/^next=/p' <<<"$URL" >&2
       # The takeover decision is the agent's next step, so the rule for it is
       # released into this command's output now (references/rule-registry.md,
       # "Delivering a rule when it applies"). It's a copy: execute.md keeps the
       # text. release prints on stderr and always exits 0. The closed stdin
       # keeps it from reading anything this script's caller piped in, and
       # `|| true` keeps exit 6 even if a broken copy of the reader can't run.
       "$SELF_DIR/../../../scripts/rule-registry.sh" release execute/pr-takeover-needs-signal </dev/null >&2 || true
       exit 6 ;;
    *) echo "$PROG: held-own.sh exited $LOOKUP_RC" >&2; exit 2 ;;
esac

# Zero owned PRs on the branch.
if [ "$CREATE" -eq 0 ]; then
    echo "$PROG: no owned PR on $REPO head $HEAD" >&2
    exit 4
fi

BODY_FILE=$(mktemp "${TMPDIR:-/tmp}/adopt-or-create-pr.XXXXXX") || exit 5
trap 'rm -f "$BODY_FILE"' EXIT
# The draft's first body, replaced at pr_finalization. Its pointer to the PLAN
# file is a workflow record (the PLAN is deleted when the work completes), so
# it is written only for a repository that opts in to workflow content.
CONTENT=$("$BASH" "$SELF_DIR/../../../scripts/pr-workflow-content.sh" </dev/null) \
    || { echo "$PROG: scripts/pr-workflow-content.sh failed; nothing created" >&2; exit 5; }
if [ "$CONTENT" = include ]; then
    printf 'Implements %s.\n' "$DOC" > "$BODY_FILE"
else
    printf 'Draft of the %s work; its description is written when the work is done.\n' "$SLUG" > "$BODY_FILE"
fi
if ! CREATED=$(gh pr create --draft --repo "$REPO" --head "$HEAD" \
        --title "impl: $SLUG" --body-file "$BODY_FILE" </dev/null); then
    echo "$PROG: gh pr create failed; nothing recorded" >&2
    exit 5
fi
CREATED_URL=$(grep -E "$RE_URL" <<<"$CREATED" | tail -n 1)
[ -n "$CREATED_URL" ] || { echo "$PROG: gh pr create printed no PR URL; nothing recorded" >&2; exit 5; }
"$BASH" "$SELF_DIR/held/held-record.sh" --repo "$REPO" --pr "$CREATED_URL" --branch "$HEAD" \
    --session "$SESSION" </dev/null >&2 \
    || { echo "$PROG: the new PR $CREATED_URL could not be written to the fleet's record" >&2; exit 5; }

lookup
case "$LOOKUP_RC" in
    0)
        [ -n "$URL" ] && record
        echo "$PROG: created a PR, but no owned PR is found on $REPO head $HEAD" >&2
        exit 3
        ;;
    2) exit 2 ;;
    *) exit 3 ;;
esac
