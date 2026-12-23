#!/usr/bin/env bash
# publish-scoping-pr.sh -- /scope's one push and one pull request, on intent runs.
#
# With --intent set, /scope pushes its branch and opens one PR at exit, once the
# PLAN's mode is known (R9). This script is that step. The publish states in
# skills/scope/koto-templates/scope.md (publish_full_run, publish_re_evaluation,
# publish_abandonment) and `republish` have the agent run it, because a push and
# `gh pr create` are externally visible events and never a default action
# (references/default-action-conversion.md). Each of those states then gates on
# this script's --verify mode, which makes no GitHub or git write, so a run
# cannot claim a PR it did not open.
#
# Publish, in order; any failure stops with its step and no later write:
#
#   1. validate --topic against the slug pattern; read the mode from the PLAN's
#      frontmatter (never from evidence) -- required on a full-run exit
#   2. refuse a detached HEAD, a branch failing `git check-ref-format --branch`,
#      a missing `origin`, and the remote's default branch (or main/master);
#      name the branch to push from the work (held-lib.sh held_branch_name,
#      then held_branch_check): a niwa worktree's local `session/<hex>`
#      branch is pushed as `docs/<topic>`, with the setting on or off, and
#      the local branch stays as niwa made it. Any other name the check
#      refuses stops here with held-lib.sh's next= line on stdout
#                                                            -> scope:push
#   3. push with held-lib.sh held_push, `git push origin
#      HEAD:refs/heads/<branch>` -- never a force option, never a `+`
#      refspec. A branch origin already has that the fleet's record doesn't
#      hold (with the setting on, or a record entry the fleet let go), or a
#      push origin rejects on such a branch, is contested: result=contested,
#      contested=<branch> and a next= line on stdout, exit 12, nothing
#      written to the branch. A rejected push on a branch the record holds is
#      behind: result=behind and a next= line, exit 10       -> scope:push
#
# From step 2 on, <branch> is the pushed name: the PR lookup, `gh pr create
# --head`, the record write and --verify all use it, never `session/`.
#   4. look the PR up through skills/execute/scripts/held/held-own.sh, with
#      --state open, --base <default>, and --session when given:
#        one survivor   reused; with --session, its body is rewritten with
#                       `gh pr edit --body-file` unless the session's
#                       published_intent key already equals --intent,
#                       keeping the live body's Part 1 and the Part 2
#                       sections the template doesn't write (keep_live,
#                       below), and with every piece of the toolkit's old
#                       content dropped (pb_strip, scripts/lib/plain-body.sh)
#        zero           one `gh pr create --head <branch> --base <default>
#                       --title <title> --body-file <file>`, whose printed URL
#                       is the PR; with --session it is then written to the
#                       fleet's record (held/held-record.sh)
#        several (3), or one the fleet can't tell is its own (5)
#                       scope:pr-create, no write; on 5, held-own's next=
#                       line goes to stderr
#        read fails (2) scope:pr-create, no write
#
# Ownership. The fleet's record decides which PR is the run's, through
# held-own.sh --session; no body is read for it and none carries a marker.
# With no --session (a hand run) the lookup has no record, and the setting
# decides: off matches by login and branch, on can't tell. --run-id is
# accepted on --verify for one release and not read.
#
# Held mode. With the setting on and a session whose held_issue
# (scripts/held-issue.sh) is in this repository, /scope's setup already took
# the unit and opened its draft on <branch> (held-take.sh). Before the push:
# the lookup runs, and finding none is scope:pr-create with a next= line and
# nothing pushed or created; held-check.sh --pr re-reads the issue, and a
# lower-numbered claim makes the pull request withdraw (state=withdrawn,
# yielded_to= and next= on stdout, scope:pr-create, nothing pushed); origin's
# <branch> is fetched and HEAD rebased onto it unless it already contains it
# (a conflict is undone, scope:push with a next= line). Then the push as in
# step 3, and step 4 always reuses: the body, whose Part 1 ends with
# `Closes #<n>.`, is written with `gh pr edit --body-file`, a multi-pr
# full-run is marked ready with `gh pr ready`, and `gh pr create` never runs.
# --verify needs nothing of its own: the held pull request is the one owned
# open PR on <branch>.
#
# Draft or ready (R9): a draft for a single-pr or coordinated full-run and for
# the re-evaluation and abandonment-forced exits; ready for a multi-pr
# full-run, which is meant to merge and land the Active PLAN.
#
# The body is a fixed template over validated fields only: the slug, the
# docs/ artifact paths that exist, and the PLAN's work-item IDs. No free-text state field reaches it. The one text read from a
# document is a plan/v2 step plan's step headings, which the body lists as
# `### Step <N>: <title>` lines (a step has no ID beyond its number). They go
# inside a fenced code block, with every control character made a space and a
# fence longer than any backtick run in them, so a title stays literal text:
# no heading, link, mention or closing keyword in it is live. A coordinated
# body is plain like every other, and is checked with `shirabe validate
# --coordination-body` before it is posted.
#
# No body carries a record line (topic=, exit=, outcome=, intent=, mode=), a
# declaration, a PR Index or a Merge Order: those values live in the scope
# session's work/state.md and published_intent. The PLAN's own path is listed
# only when scripts/pr-workflow-content.sh prints include for the repository.
# By default the body is one sentence naming the topic, the durable documents
# under `## Documents`, and the work items.
#
# Every body has two parts (references/pr-body-conformance.md, PB2 and PB4):
# Part 1, one plain sentence naming the topic with no heading, then a bare
# `---` line, then everything else as Part 2. The squash message is the
# title and Part 1 (scripts/lib/squash-message.sh), so the sections never
# reach it. A rewrite of a reused PR whose live body has a
# top-level `---` keeps that body's Part 1 byte for byte in place of the
# sentence, and carries every `## ` section of its Part 2 whose heading the
# template never writes (KEEP_OWNED), unchanged, after the template's
# sections, naming each on stderr. A live Part 1 with no text is not kept.
# A rewrite drops the toolkit's old content from a body written before
# bodies were plain: a run marker, record lines, the coordination
# declaration, the PR Index and the Merge Order (pb_strip).
#
# The intent last published. No body carries it. With --session, a successful publish writes the intent
# it published to the session's context key published_intent, and that key is
# what both modes compare against:
#
#   publish   rewrites a reused PR's body when the key is absent or differs
#             from --intent. A session without the key (a new run
#             republishing, or one from before the key existed) always
#             rewrites: the body is a fixed template, so a rewrite that
#             changes nothing is harmless. With no
#             --session (a hand run) there is no run state to compare, so a
#             reused PR's body is left as it is.
#   verify    --expect-intent <v> passes only when the key equals <v>. It
#             needs --session; an absent key is "not verified" (exit 1).
#
# --verify exits 0 only when `git ls-remote origin refs/heads/<branch>` equals
# `git rev-parse HEAD`, exactly one owned open PR exists on the branch, and,
# with --expect-intent, the session's published_intent equals <value>. It
# makes no GitHub or git write, and no koto context write: given --session, it
# only reads the session's fleet (through held-own.sh) and published_intent.
#
# Usage:
#   publish-scoping-pr.sh --topic <slug> --exit <full-run|re-evaluation|abandonment-forced>
#                         --intent <continue|stop> [--session <name>]
#   publish-scoping-pr.sh --topic <slug> --verify [--session <name> [--expect-intent <continue|stop>]
#                         | --run-id <id>]
#
# With --session in publish mode, the script clears the context key
# publish_step when it starts and writes it (scope:push or scope:pr-create)
# with `koto context add` when it fails. The publish states route on
# publish_step through non-overridable context-matches gates. In either mode,
# --session is also the session held-own.sh reads the fleet from.
#
# Output (stdout, key=value lines):
#   publish:  mode=<mode>, pr=<url> on success; step=<scope:push|scope:pr-create> on failure
#   verify:   pr=<url> on success
#
# Exit codes:
#   publish:  0 published; 10 scope:push; 11 scope:pr-create; 12 scope:push,
#             contested (the branch is one this fleet can't tell is its own);
#             64 usage; 66 a koto context call failed
#   verify:   0 verified; 1 not verified; 2 could not read (published_intent
#             included); 64 usage
#
# Requires: bash 3.2+, git, gh, jq; shirabe for a coordinated body; koto with
# --session.
set -uo pipefail

PROG=publish-scoping-pr
HERE=$(cd "$(dirname "$0")" && pwd)
OWNED="$HERE/../../execute/scripts/held/held-own.sh"
HELD_RECORD="$HERE/../../execute/scripts/held/held-record.sh"
HELD_CHECK=${HELD_CHECK_BIN:-"$HERE/../../execute/scripts/held/held-check.sh"}
HELD_ISSUE_SH="$HERE/../../../scripts/held-issue.sh"
FLEET_ID_SH="$HERE/../../../scripts/fleet-id.sh"
# held_branch_name, held_branch_check and held_push: the branch named from the
# work, and the push that never forces.
. "$HERE/../../execute/scripts/held/held-lib.sh"

RE_TOPIC='^[a-z0-9][a-z0-9-]*$'
RE_REPO='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
RE_PR_URL='^https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/pull/[1-9][0-9]*$'
RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'
RE_RUN_ID='^[0-9a-f]{32}$'
# cb_part1, the Part 1 reader squash-message.sh's separator rule is written once for.
. "$HERE/../../../scripts/lib/coordination-body.sh"
# pb_strip, which takes the toolkit's old content out of a body on rewrite.
. "$HERE/../../../scripts/lib/plain-body.sh"
# The `## ` headings the template writes; a rewrite replaces these and keeps any other.
KEEP_OWNED='|## Documents|## Artifact Chain|## Work Items|## PR Index|## Merge Order|'

usage() {
    printf '%s: %s\n' "$PROG" "$1" >&2
    printf 'usage: publish-scoping-pr.sh --topic <slug> --exit <exit> --intent <continue|stop> [--session <name>]\n' >&2
    printf '       publish-scoping-pr.sh --topic <slug> --verify [--session <name> [--expect-intent <continue|stop>] | --run-id <id>]\n' >&2
    exit 64
}

TOPIC=""; EXIT=""; INTENT=""; SESSION=""; VERIFY=0; EXPECT=""; RUN_ID=""
SEEN=" "
while [ "$#" -gt 0 ]; do
    case "$1" in
        --topic|--exit|--intent|--session|--expect-intent|--run-id)
            [ "$#" -ge 2 ] || usage "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --topic) TOPIC="$2" ;;
                --exit) EXIT="$2" ;;
                --intent) INTENT="$2" ;;
                --session) SESSION="$2" ;;
                --expect-intent) EXPECT="$2" ;;
                --run-id) RUN_ID="$2" ;;
            esac
            shift ;;
        --verify)
            case "$SEEN" in *" --verify "*) usage "--verify given more than once" ;; esac
            SEEN="$SEEN--verify "; VERIFY=1 ;;
        *) usage "unknown argument: $1" ;;
    esac
    shift
done

[[ "$TOPIC" =~ $RE_TOPIC ]] || usage "--topic [$TOPIC] does not match $RE_TOPIC"
if [ "$VERIFY" -eq 1 ]; then
    [ -z "$EXIT$INTENT" ] || usage "--verify takes only --topic, --expect-intent, and --session or --run-id"
    case "$SEEN" in
        *" --expect-intent "*)
            case "$EXPECT" in continue|stop) ;; *) usage "--expect-intent must be continue or stop" ;; esac
            case "$SEEN" in *" --session "*) ;; *) usage "--expect-intent reads the session's published_intent; give --session" ;; esac ;;
    esac
    case "$SEEN" in *" --session "*) case "$SEEN" in *" --run-id "*) usage "--session and --run-id are exclusive" ;; esac ;; esac
    if [ -n "$SESSION" ] && ! [[ "$SESSION" =~ $RE_SESSION ]]; then
        usage "--session [$SESSION] is not a koto session name"
    fi
    case "$SEEN" in
        *" --run-id "*) [[ "$RUN_ID" =~ $RE_RUN_ID ]] || usage "--run-id [$RUN_ID] is not a run id" ;;
    esac
else
    case "$SEEN" in *" --expect-intent "*) usage "--expect-intent goes with --verify" ;; esac
    case "$SEEN" in *" --run-id "*) usage "--run-id goes with --verify; publish reads it from --session" ;; esac
    case "$EXIT" in full-run|re-evaluation|abandonment-forced) ;; *) usage "--exit must be full-run, re-evaluation or abandonment-forced" ;; esac
    case "$INTENT" in continue|stop) ;; *) usage "--intent must be continue or stop" ;; esac
    if [ -n "$SESSION" ] && ! [[ "$SESSION" =~ $RE_SESSION ]]; then
        usage "--session [$SESSION] is not a koto session name"
    fi
fi

# OWNED_RUN -- the held-own.sh arguments that name the run: --session when
# given. --run-id is accepted and not read.
OWNED_RUN=()
[ -z "$SESSION" ] || OWNED_RUN=(--session "${KOTO_TICK_SESSION:-$SESSION}")

PLAN="docs/plans/PLAN-${TOPIC}.md"
SCRATCH=""
cleanup() { [ -n "$SCRATCH" ] && rm -rf -- "$SCRATCH"; return 0; }
trap cleanup EXIT

# --- shared reads -----------------------------------------------------------------

frontmatter_field() { # frontmatter_field <file> <key>
    awk -v k="$2" '
        NR == 1 { if ($0 !~ /^---[[:space:]]*$/) exit; inside = 1; next }
        inside && /^---[[:space:]]*$/ { exit }
        inside && index($0, k ":") == 1 {
            v = substr($0, length(k) + 2)
            sub(/[[:space:]]+#.*$/, "", v)
            sub(/^[[:space:]]+/, "", v); sub(/[[:space:]]+$/, "", v)
            if (v ~ /^".*"$/ || v ~ /^'"'"'.*'"'"'$/) v = substr(v, 2, length(v) - 2)
            print v; exit
        }
    ' "$1"
}

# default_branch -- the remote's default branch: origin's HEAD symref, else
# what GitHub reports. Empty when neither can be read.
default_branch() {
    local d
    d=$(git ls-remote --symref origin HEAD | awk '$1 == "ref:" && $3 == "HEAD" { sub(/^refs\/heads\//, "", $2); print $2; exit }')
    if [ -z "$d" ]; then
        d=$(gh repo view --json defaultBranchRef --jq .defaultBranchRef.name </dev/null) || d=""
    fi
    printf '%s' "$d"
}

repo_name() {
    local r
    r=$(gh repo view --json nameWithOwner --jq .nameWithOwner </dev/null) || r=""
    [[ "$r" =~ $RE_REPO ]] || return 1
    printf '%s' "$r"
}

# published_intent -- the session's published_intent key, empty when the key is
# absent or there is no --session. Only `exists` answering 1 means "absent";
# any other failure returns 1.
published_intent() {
    local sess rc
    [ -n "$SESSION" ] || return 0
    sess="${KOTO_TICK_SESSION:-$SESSION}"
    koto context exists "$sess" published_intent </dev/null >/dev/null
    rc=$?
    case "$rc" in
        0) koto context get "$sess" published_intent </dev/null || return 1 ;;
        1) return 0 ;;
        *) return 1 ;;
    esac
}

# --- verify ---------------------------------------------------------------------------

if [ "$VERIFY" -eq 1 ]; then
    not_verified() { printf '%s: not verified: %s\n' "$PROG" "$1" >&2; exit 1; }
    unreadable()   { printf '%s: cannot verify: %s\n' "$PROG" "$1" >&2; exit 2; }

    LOCAL=$(git symbolic-ref --quiet --short HEAD) || not_verified "HEAD is detached"
    # The branch the publish pushed: docs/<topic> from a session/ branch.
    BRANCH=$(held_branch_name "$TOPIC" "$LOCAL") || unreadable "the pushed branch cannot be named"
    BRANCH=${BRANCH#branch=}
    git remote get-url origin >/dev/null || not_verified "no origin remote"
    HEAD_SHA=$(git rev-parse HEAD) || unreadable "git rev-parse HEAD failed"
    REMOTE=$(git ls-remote origin "refs/heads/$BRANCH") || unreadable "git ls-remote origin failed"
    REMOTE_SHA=$(printf '%s\n' "$REMOTE" | awk 'NR == 1 { print $1 }')
    [ "$REMOTE_SHA" = "$HEAD_SHA" ] || not_verified "origin's $BRANCH is [$REMOTE_SHA], HEAD is $HEAD_SHA"

    DEFAULT=$(default_branch)
    [ -n "$DEFAULT" ] || unreadable "the default branch cannot be read"
    REPO=$(repo_name) || unreadable "the repository name cannot be read"
    URL=$(bash "$OWNED" --repo "$REPO" --head "$BRANCH" --state open --base "$DEFAULT" ${OWNED_RUN[@]+"${OWNED_RUN[@]}"} </dev/null)
    RC=$?
    case "$RC" in
        0) ;;
        3) not_verified "several owned open PRs on $BRANCH (held-own.sh exit 3)" ;;
        5) sed -n '/^next=/p' <<<"$URL" >&2
           not_verified "a PR on $BRANCH this fleet can't tell is its own" ;;
        *) unreadable "held-own.sh exited $RC" ;;
    esac
    [ -n "$URL" ] || not_verified "no owned open PR on $BRANCH"
    [[ "$URL" =~ $RE_PR_URL ]] || unreadable "held-own.sh printed a URL outside the pattern"
    if [ -n "$EXPECT" ]; then
        GOT=$(published_intent) || unreadable "the session's published_intent cannot be read"
        [ -n "$GOT" ] || not_verified "the session records no published_intent; no publish has succeeded in it"
        [ "$GOT" = "$EXPECT" ] || not_verified "the session's published_intent is [$GOT], expected $EXPECT"
    fi
    printf 'pr=%s\n' "$URL"
    exit 0
fi

# --- publish ----------------------------------------------------------------------------

ctx() { # ctx add|remove <key> [value]
    [ -n "$SESSION" ] || return 0
    local sess="${KOTO_TICK_SESSION:-$SESSION}"
    if [ "$1" = remove ]; then
        koto context remove "$sess" "$2" >/dev/null && return 0
    else
        printf '%s' "$3" | koto context add "$sess" "$2" >/dev/null && return 0
    fi
    printf '%s: koto context %s failed for %s\n' "$PROG" "$1" "$2" >&2
    exit 66
}

fail() { # fail <step> <message> [<exit>]
    printf '%s: %s\n' "$PROG" "$2" >&2
    ctx add publish_step "$1"
    printf 'step=%s\n' "$1"
    [ -z "${3:-}" ] || exit "$3"
    case "$1" in
        scope:push) exit 10 ;;
        *) exit 11 ;;
    esac
}

ctx remove publish_step

SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/publish-scoping-pr.XXXXXX") || fail scope:push "could not make a scratch directory"

git rev-parse --is-inside-work-tree >/dev/null || fail scope:push "not inside a git work tree"
TOP=$(git rev-parse --show-toplevel) || fail scope:push "the work tree root cannot be read"
cd "$TOP" || fail scope:push "cannot enter $TOP"

# 1. the mode, from the PLAN
MODE=""
if [ -f "$PLAN" ]; then
    MODE=$(frontmatter_field "$PLAN" execution_mode)
    case "$MODE" in single-pr|multi-pr|coordinated) ;; *) MODE="" ;; esac
fi
if [ "$EXIT" = full-run ] && [ -z "$MODE" ]; then
    fail scope:push "a full-run exit needs $PLAN with an execution_mode in {single-pr, multi-pr, coordinated}"
fi
printf 'mode=%s\n' "${MODE:-none}"

# 2. the branch
BRANCH=$(git symbolic-ref --quiet --short HEAD) || fail scope:push "HEAD is detached; nothing is pushed from a detached HEAD"
git check-ref-format --branch "$BRANCH" >/dev/null || fail scope:push "[$BRANCH] fails git check-ref-format --branch"
case "$BRANCH" in -*) fail scope:push "[$BRANCH] starts with -" ;; esac
git remote get-url origin >/dev/null || fail scope:push "there is no origin remote"
DEFAULT=$(default_branch)
[ -n "$DEFAULT" ] || fail scope:push "origin's default branch cannot be read"
case "$BRANCH" in
    "$DEFAULT"|main|master) fail scope:push "[$BRANCH] is the default branch; /scope never pushes to it" ;;
esac
# The branch pushed, named from the work: a session/ branch maps to
# docs/<topic>, then the name is checked. BRANCH is the pushed name from here
# on; the local branch is never renamed.
BRANCH=$(held_branch_name "$TOPIC" "$BRANCH") || fail scope:push "the branch to push cannot be named"
BRANCH=${BRANCH#branch=}
if ! CHECK=$(held_branch_check "$BRANCH" "$TOPIC"); then
    sed -n '/^next=/p' <<<"$CHECK"
    fail scope:push "[$BRANCH] is not named from the work: it holds a session id or a long hexadecimal run"
fi
case "$BRANCH" in
    "$DEFAULT"|main|master) fail scope:push "[$BRANCH] is the default branch; /scope never pushes to it" ;;
esac

REPO=$(repo_name) || fail scope:push "the repository name cannot be read"
# The fleet whose record says which branches it holds; none for a hand run or
# a session without one.
FLEET_ID=""
if [ -n "$SESSION" ]; then
    FOUT=$(bash "$FLEET_ID_SH" get "${KOTO_TICK_SESSION:-$SESSION}" </dev/null 2>/dev/null)
    case $? in
        0) FLEET_ID=${FOUT#fleet_id=} ;;
        3) ;;
        *) fail scope:push "the session's fleet id cannot be read" ;;
    esac
fi

# Held mode: the setting on, and the session holds an issue in this
# repository. /scope's setup took the unit (held-take.sh), so its pull request
# already exists on BRANCH: it is found, checked, caught up and pushed to, and
# never created.
HELD_N=""
if [ -n "$SESSION" ] && [ "$(bash "$HERE/../../../scripts/held-setting.sh" </dev/null 2>/dev/null)" = held=on ]; then
    IOUT=$(bash "$HELD_ISSUE_SH" get "${KOTO_TICK_SESSION:-$SESSION}" </dev/null 2>/dev/null)
    case $? in
        0) HELD_ISSUE=${IOUT#issue=}
           [ "${HELD_ISSUE%%#*}" = "$REPO" ] && HELD_N=${HELD_ISSUE##*#} ;;
        3) ;;
        *) fail scope:push "the session's held issue cannot be read" ;;
    esac
fi

lookup() {
    URL=$(bash "$OWNED" --repo "$REPO" --head "$BRANCH" --state open --base "$DEFAULT" ${OWNED_RUN[@]+"${OWNED_RUN[@]}"} </dev/null)
    LRC=$?
}

if [ -n "$HELD_N" ]; then
    lookup
    case "$LRC" in
        0) ;;
        3) fail scope:pr-create "several owned open PRs on $BRANCH (held-own.sh exit 3); refusing to pick one" ;;
        5) sed -n '/^next=/p' <<<"$URL" >&2
           fail scope:pr-create "a PR on $BRANCH this fleet can't tell is its own; a person closes or adopts it, and nothing was written" ;;
        *) fail scope:pr-create "the owned-PR lookup failed (held-own.sh exit $LRC)" ;;
    esac
    if [ -z "$URL" ]; then
        printf 'next=take the unit again at /scope'"'"'s setup, so its pull request on %s is in the fleet'"'"'s record, then publish again\n' "$BRANCH"
        fail scope:pr-create "the held pull request on $BRANCH is not in the fleet's record; nothing was pushed or created"
    fi
    [[ "$URL" =~ $RE_PR_URL ]] || fail scope:pr-create "held-own.sh printed a URL outside the pattern"
    HELD_PR="$REPO#${URL##*/}"
    # Still this unit's: a lower-numbered claim makes it withdraw before any push.
    COUT=$(bash "$HELD_CHECK" --pr "$HELD_PR" --session "${KOTO_TICK_SESSION:-$SESSION}" </dev/null)
    case $? in
        0) ;;
        4) sed -n -E '/^(state|yielded_to|next)=/p' <<<"$COUT"
           fail scope:pr-create "$HELD_PR yielded the unit to a lower-numbered claim; nothing was pushed" ;;
        *) sed -n '/^next=/p' <<<"$COUT"
           fail scope:pr-create "the held pull request $HELD_PR could not be checked; nothing was pushed" ;;
    esac
    # Catch up with origin's branch (the start commit, or a push from another
    # session of the fleet) before pushing; a conflict stops with nothing pushed.
    if git fetch -q origin "refs/heads/$BRANCH" </dev/null; then
        if ! git merge-base --is-ancestor FETCH_HEAD HEAD; then
            if ! git rebase -q FETCH_HEAD </dev/null >&2; then
                git rebase --abort >/dev/null 2>&1 || true
                printf 'next=rebase this branch onto origin'"'"'s %s by hand, resolve the conflict, then publish again\n' "$BRANCH"
                fail scope:push "this branch conflicts with origin's $BRANCH; the rebase was undone and nothing was pushed"
            fi
        fi
    else
        fail scope:push "origin's $BRANCH could not be fetched"
    fi
fi

# 3. the push: held_push skips it when origin already holds HEAD (a re-run
# after success), and never forces.
PUSH_OUT=$(held_push "$BRANCH" "$REPO" "$FLEET_ID")
case $? in
    0) ;;
    3) sed -n -E '/^(result|contested|next)=/p' <<<"$PUSH_OUT"
       fail scope:push "origin's $BRANCH is a branch this fleet can't tell is its own; nothing was pushed" 12 ;;
    5) sed -n -E '/^(result|next)=/p' <<<"$PUSH_OUT"
       fail scope:push "origin's $BRANCH has commits HEAD lacks; nothing was forced" ;;
    *) fail scope:push "the push of HEAD to origin's $BRANCH failed" ;;
esac

# 4. the PR

DRAFT=1
[ "$EXIT" = full-run ] && [ "$MODE" = multi-pr ] && DRAFT=0

# Whether the repository opts in to workflow content in its PR bodies.
CONTENT=$(bash "$HERE/../../../scripts/pr-workflow-content.sh" </dev/null) \
    || fail scope:pr-create "scripts/pr-workflow-content.sh could not read the repository's setting"

# The title becomes the squash commit's subject. The skill's name and the
# run's exit value are workflow records, kept for a repository that opts in
# and for a coordination PR, which stays as it was with its body.
if [ "$CONTENT" = include ] || { [ "$MODE" = coordinated ] && [ "$EXIT" = full-run ]; }; then
    TITLE="docs(scope): ${TOPIC} (${EXIT})"
else
    case "$EXIT" in
        full-run) TITLE="docs: add the ${TOPIC} scoping documents" ;;
        re-evaluation) TITLE="docs: ${TOPIC} scoping documents, for re-evaluation" ;;
        *) TITLE="docs: ${TOPIC} scoping documents, abandoned" ;;
    esac
fi

# render_steps -- a plan/v2 PLAN's work items: each `### Step <N>: <title>`
# heading of `## Steps`, in PLAN order, inside one fenced code block. Control
# characters become spaces, so a title cannot start a line of its own or carry
# a terminal escape, and the fence is one backtick longer than the longest run
# in the titles (three at least), so no title can close it.
render_steps() {
    local steps fence
    steps=$(LC_ALL=C awk '
        /^##[[:space:]]+Steps[[:space:]]*$/ { s = 1; next }
        s && /^##[[:space:]]/ { exit }
        s && /^###[[:space:]]+Step[[:space:]]+[1-9][0-9]*:/ {
            line = $0
            sub(/^###[[:space:]]+Step[[:space:]]+/, "", line)
            num = line; sub(/:.*$/, "", num)
            title = substr(line, length(num) + 2)
            gsub(/[[:cntrl:]]/, " ", title)
            gsub(/  +/, " ", title)
            sub(/^ /, "", title); sub(/ $/, "", title)
            printf "### Step %s: %s\n", num, title
        }
    ' "$PLAN")
    [ -n "$steps" ] || return 0
    fence=$(printf '%s\n' "$steps" | awk '
        { line = $0
          while (match(line, /`+/)) { if (RLENGTH > max) max = RLENGTH; line = substr(line, RSTART + RLENGTH) } }
        END { n = (max >= 3) ? max + 1 : 3; f = ""; for (i = 0; i < n; i++) f = f "`"; print f }')
    printf '\n## Work Items\n\n'
    printf '%stext\n%s\n%s\n' "$fence" "$steps" "$fence"
}

# The fixed template. Every value is an enum, the validated slug, or a path
# composed from it; work-item IDs are digits read from the PLAN, and a step
# plan's step headings are listed as literal text (render_steps).
render_body() {
    local f="$1" p ids records=1 coord=0
    [ "$MODE" = coordinated ] && [ "$EXIT" = full-run ] && coord=1
    # The PLAN's path, a file deleted when the work completes, is listed only
    # for a repository that opts in to workflow content. No body carries a
    # record line, a declaration, a PR Index or a Merge Order.
    [ "$CONTENT" = include ] || records=0
    {
        # Part 1, the squash message's body: one plain sentence, no heading.
        if [ "$coord" = 1 ]; then
            printf 'The coordination pull request for %s, which merges after every node pull request.\n\n' "$TOPIC"
        else
            case "$EXIT" in
                full-run) printf 'The scoping documents for %s.\n\n' "$TOPIC" ;;
                re-evaluation) printf 'The scoping documents for %s, sent back for re-evaluation.\n\n' "$TOPIC" ;;
                *) printf 'The scoping documents for %s, which was abandoned.\n\n' "$TOPIC" ;;
            esac
        fi
        # A held pull request closes its issue, so Part 1 ends with the line.
        [ -z "$HELD_N" ] || printf 'Closes #%s.\n\n' "$HELD_N"
        printf -- '---\n\n'
        # The heading goes above the documents the checkout holds. A held pull
        # request leaves it out when there are none (each was folded into
        # another and removed).
        for p in "docs/briefs/BRIEF-${TOPIC}.md" "docs/prds/PRD-${TOPIC}.md" \
                 "docs/designs/DESIGN-${TOPIC}.md" "docs/designs/current/DESIGN-${TOPIC}.md" \
                 "docs/plans/PLAN-${TOPIC}.md"; do
            # An abandoned run writes no PLAN; never list one it left behind.
            [ "$EXIT" = abandonment-forced ] && [ "$p" = "$PLAN" ] && continue
            [ "$records" = 0 ] && [ "$p" = "$PLAN" ] && continue
            [ -f "$p" ] && printf -- '- %s\n' "$p"
        done >"$f.docs"
        for p in docs/decisions/DECISION-*-"${TOPIC}"-*.md; do
            [ -f "$p" ] && printf -- '- %s\n' "$p"
        done >>"$f.docs"
        if [ -s "$f.docs" ] || [ -z "$HELD_N" ]; then
            if [ "$records" = 1 ]; then
                printf '## Artifact Chain\n\n'
            else
                printf '## Documents\n\n'
            fi
            cat "$f.docs"
        fi
        if [ -f "$PLAN" ] && [ "$EXIT" != abandonment-forced ]; then
            # Issue numbers from the Implementation Issues table (the first
            # cell of each row), else the outline IDs.
            ids=$(awk '
                /^##[[:space:]]+Implementation[[:space:]]+Issues/ { t = 1; next }
                t && /^##[[:space:]]/ { t = 0 }
                t && /^\|/ {
                    split($0, cells, "|")
                    if (match(cells[2], /#[0-9]+/)) print substr(cells[2], RSTART, RLENGTH)
                }
            ' "$PLAN" | awk '!seen[$0]++')
            if [ -z "$ids" ]; then
                ids=$(awk '/^###[[:space:]]+Issue[[:space:]]+[0-9]+/ { o = $0; sub(/^###[[:space:]]+Issue[[:space:]]+/, "", o); sub(/[^0-9].*$/, "", o); print "Issue " o }' "$PLAN")
            fi
            if [ "$(frontmatter_field "$PLAN" schema)" = plan/v2 ]; then
                render_steps
            elif [ -n "$ids" ]; then
                printf '\n## Work Items\n\n'
                printf '%s\n' "$ids" | sed 's/^/- /'
            fi
        fi
    } >"$f"
    check_coord_body "$f"
}

# check_coord_body <file> -- a coordination body is checked before it is posted.
check_coord_body() {
    if [ "$MODE" = coordinated ] && [ "$EXIT" = full-run ]; then
        command -v shirabe >/dev/null 2>&1 \
            || fail scope:pr-create "shirabe is not on PATH; a coordination body cannot be validated without it"
        shirabe validate --coordination-body "$1" >&2 \
            || fail scope:pr-create "the coordination body fails shirabe validate --coordination-body"
    fi
}

# keep_live <live> <new> -- when the live body has a top-level `---` (cb_part1:
# squash-message.sh's rule, outside a ``` fence), rewrite <new> as the live
# Part 1 byte for byte, the `---` line, the template's Part 2, then each `## `
# section of the live Part 2 whose heading is not in KEEP_OWNED, unchanged and
# in live order (a heading inside a fence starts nothing), after a blank line.
# A live Part 1 with no text gives way to the template's. Each carried heading
# is named on stderr. A live body with no top-level `---` leaves <new> as it is.
keep_live() {
    local live="$1" new="$2" p1="$2.part1" carried="$2.carried" names="$2.names" n
    cb_part1 "$live" >"$p1" || return 0
    if [ -z "$(tr -d '[:space:]' <"$p1")" ]; then
        cb_part1 "$new" >"$p1" || return 1
    fi
    LC_ALL=C awk -v owned="$KEEP_OWNED" -v names="$names" '
        function flush(   i, last, l) {
            if (keep) {
                last = 0
                for (i = 1; i <= n; i++) { l = buf[i]; if (l ~ /[^ \t\r]/) last = i }
                if (last) { printf "\n"; for (i = 1; i <= last; i++) print buf[i] }
            }
            n = 0
        }
        { line = $0; sub(/\r$/, "", line) }
        !sep {
            if (line ~ /^[ \t]*```/) fence = !fence
            else if (!fence && line ~ /^[ \t]*---[ \t]*$/) { sep = 1; fence = 0 }
            next
        }
        line ~ /^[ \t]*```/ { fence = !fence }
        !fence && line ~ /^## / {
            flush()
            h = line; sub(/[ \t]+$/, "", h)
            keep = (index(owned, "|" h "|") == 0)
            if (keep) print h > names
        }
        keep { buf[++n] = $0 }
        END { flush() }
    ' "$live" >"$carried" || return 1
    # The template's Part 2 starts on the line after its own separator.
    n=$(cb_part1 "$new" | wc -l) || return 1
    {
        cat "$p1"
        printf -- '---\n'
        tail -n "+$((n + 2))" "$new"
        cat "$carried"
    } >"$new.kept" || return 1
    mv -f "$new.kept" "$new" || return 1
    if [ -s "$names" ]; then
        while IFS= read -r n; do
            printf '%s: kept the live body'"'"'s section [%s], after the template'"'"'s sections\n' "$PROG" "$n" >&2
        done <"$names"
    fi
    return 0
}


BODY="$SCRATCH/body.md"
render_body "$BODY"

# Held mode looked its pull request up before the push; any other run looks now.
if [ -z "$HELD_N" ]; then
    lookup
    case "$LRC" in
        0) ;;
        3) fail scope:pr-create "several owned open PRs on $BRANCH (held-own.sh exit 3); refusing to pick one" ;;
        5) sed -n '/^next=/p' <<<"$URL" >&2
           fail scope:pr-create "a PR on $BRANCH this fleet can't tell is its own; a person closes or adopts it, and nothing was written" ;;
        *) fail scope:pr-create "the owned-PR lookup failed (held-own.sh exit $LRC)" ;;
    esac
fi

if [ -n "$URL" ]; then
    [[ "$URL" =~ $RE_PR_URL ]] || fail scope:pr-create "held-own.sh printed a URL outside the pattern"
    LAST=$(published_intent) || fail scope:pr-create "the session's published_intent cannot be read"
    # No --session: no run state to compare against, so the PR is reused as is.
    if [ -n "$SESSION" ] && [ "$LAST" != "$INTENT" ]; then
        # A full-body rewrite keeps the live Part 1 and the Part 2 sections the
        # template doesn't write, and drops the toolkit's old content: a run
        # marker, record lines, a declaration, a PR Index, a Merge Order.
        gh pr view "$URL" --json body --jq .body </dev/null > "$SCRATCH/live-body.md" \
            || fail scope:pr-create "the owned PR's body cannot be read"
        keep_live "$SCRATCH/live-body.md" "$BODY" \
            || fail scope:pr-create "could not keep the PR's Part 1 and sections in the new body"
        pb_strip "$BODY" || fail scope:pr-create "could not take the old record out of the new body"
        check_coord_body "$BODY"
        gh pr edit "$URL" --body-file "$BODY" </dev/null >&2 \
            || fail scope:pr-create "gh pr edit --body-file failed"
    fi
    # A held pull request opens with its issue's title, which can't be the
    # squash commit's subject. It gets this run's, unless the live title is a
    # Conventional Commits one already: /execute's or a person's.
    if [ -n "$HELD_N" ]; then
        LIVE_TITLE=$(gh pr view "$URL" --json title --jq .title </dev/null) \
            || fail scope:pr-create "the held pull request's title cannot be read"
        if ! hl_conventional_title "$LIVE_TITLE"; then
            gh pr edit "$URL" --title "$TITLE" </dev/null >&2 \
                || fail scope:pr-create "gh pr edit --title failed"
        fi
    fi
    # A held pull request opened as a draft; a multi-pr full-run is meant to
    # merge, so it is marked ready.
    if [ -n "$HELD_N" ] && [ "$DRAFT" -eq 0 ]; then
        gh pr ready "$URL" </dev/null >&2 || fail scope:pr-create "gh pr ready failed"
    fi
else
    DRAFT_FLAG=()
    [ "$DRAFT" -eq 1 ] && DRAFT_FLAG=(--draft)
    CREATED=$(gh pr create --repo "$REPO" ${DRAFT_FLAG[@]+"${DRAFT_FLAG[@]}"} --head "$BRANCH" --base "$DEFAULT" \
        --title "$TITLE" --body-file "$BODY" </dev/null) \
        || fail scope:pr-create "gh pr create failed"
    printf '%s\n' "$CREATED" >&2
    URL=$(grep -E "$RE_PR_URL" <<<"$CREATED" | tail -1)
    [[ "$URL" =~ $RE_PR_URL ]] || fail scope:pr-create "gh pr create printed no PR URL"
    # The new PR is the fleet's: written to its record right after the
    # create. A hand run, with no session, has no record to write.
    if [ -n "$SESSION" ]; then
        bash "$HELD_RECORD" --repo "$REPO" --pr "$URL" --branch "$BRANCH" \
            --session "${KOTO_TICK_SESSION:-$SESSION}" </dev/null >&2 \
            || fail scope:pr-create "the new PR $URL could not be written to the fleet's record"
    fi
fi

# The PR now carries this run's intent; record it as the intent last published.
# The publish gates' --verify --expect-intent reads it, so a failed write is
# reported (exit 66) rather than left for the gate to find.
ctx add published_intent "$INTENT"

# A successful publish consumes the prior-run facts: the retry they exist for
# has happened, and leaving the key would let it fire twice. Genuinely
# best-effort, unlike ctx, whose exit 66 would report failure for a publish
# that already succeeded -- the PR exists by this line, and the cleanup phase
# removes the key too.
if [ -n "$SESSION" ]; then
    koto context remove "${KOTO_TICK_SESSION:-$SESSION}" work/prior-run.md >/dev/null 2>&1 \
        || printf '%s: could not remove work/prior-run.md; the cleanup phase removes it too\n' "$PROG" >&2
fi

printf 'pr=%s\n' "$URL"
exit 0
