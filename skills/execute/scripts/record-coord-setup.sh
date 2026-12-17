#!/usr/bin/env bash
# record-coord-setup.sh — for /execute: fix a coordinated run's write set and
# coordination home at start, and seal its run record, or rebuild one a run
# lost, and record a follow-up PR against one of its nodes.
#
# execute-coordinated.md's `coord_setup` state is agent-run: the agent runs
# this script in the coordination checkout (the checkout holding the
# coordination branch and the PLAN), then ticks. The state's non-overridable
# context-matches gates read back what it wrote, so a run that could not
# record its write set never reaches the loop.
#
# What it writes. Four fixed context keys:
#
#   repos         the write set: every PR node's REPO as plan-to-tasks.sh
#                 emits it, sorted, de-duplicated, comma-joined. Every node PR
#                 the run opens, edits, readies, or merges must be in one of
#                 these repositories, and a recorded node naming any other is
#                 refused. The coordination PR is the one exception: it lives
#                 in home_repo.
#   home_repo     the one repository holding the coordination branch, read
#                 from the origin remote the way record-write-set.sh reads it.
#                 It must match ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$. It need not
#                 be one of the repos entries: a PLAN whose nodes all land in
#                 other repositories (a private planning repository over
#                 public ones, say) keeps its coordination PR here. The run
#                 writes to it only through the coordination PR's own paths:
#                 the body edits, marking it ready, and its merge, which take
#                 home_repo explicitly, and the coordination branch's push,
#                 which goes to this checkout's origin, the remote home_repo
#                 is read from.
#   coord_branch  the checked-out branch: the coordination branch. A detached
#                 HEAD and the remote's default branch are refused.
#   plan_abs      the PLAN's absolute path in this checkout, which outline
#                 children receive as PLAN_DOC (node branches don't carry it).
#                 work-on's fix-round.sh reads it too, as a round's PLAN_DOC.
#
# All four are fixed for the run: a re-run that computes the same values is a
# no-op, and one that computes a different value refuses rather than moving
# the write set mid-run. The one exception is plan_abs on a moved attach:
# when the run's checkout moved (re-cloned elsewhere, the session rebound to
# the new one), execute-open.sh runs --reroot-plan on attaching the
# coordinated session, and plan_abs is re-rooted to the PLAN in this
# checkout. That happens only when this checkout is on the recorded
# coord_branch, its origin (read as record-write-set.sh reads it) is the
# recorded home_repo, --plan names an existing file at another path than the
# recorded one, and either the recorded file doesn't exist (the old directory
# removed) or the old checkout was kept and the run really moved: the
# session's execution_dir in `koto session list` is in this checkout, and the
# recorded PLAN is in another checkout, at the same path in it, at the same
# HEAD commit as this one, with the same bytes. It then writes plan_abs and
# nothing else, prints `plan_abs=rerooted`, and names both paths in one stderr
# line; in any other case it writes nothing and prints `plan_abs=kept`, with
# one stderr line saying why when the session is bound here but the kept
# checkout's PLAN doesn't match. It makes no GitHub read and no isolation
# check, and takes no other flag.
#
# Besides them: the run record's `run/` keys, only through run-record.sh
# (`setup` on a new run, `follow-up` for --follow-up). It mints, reads and
# stamps no run identity, and reads no body. On GitHub it makes one write at
# most: the coordination PR's plain body, rendered by coord-render.sh after a
# follow-up is recorded or removed.
#
# A session that holds its record (run/setup present) makes no lookup: it
# compares --store with the sealed store, a --coordination-pr with the
# recorded number, and reads the recorded PR's state, refusing one closed
# unmerged. With the PLAN gone (the cascade deleted it) `repos` comes from
# run/setup and plan_abs is still computed from --plan; with the PLAN there,
# a PLAN whose nodes now name other repositories exits 68. --adopt-run is
# refused here (`adopt-run-refused`), before any GitHub read.
#
# A session with no record finds the coordination PR through the ownership
# lookup (held/held-own.sh --session on home_repo and the coordination
# branch, in any state), checks a --coordination-pr against it, and refuses a
# PR closed unmerged (an already-merged one is accepted: the loop ends it
# done:merged). The fleet's record decides the PR is the run's, never its
# body: a PR there the fleet can't tell is its own stops
# coordination-pr-missing, with held-own's next= line on stderr. With the
# PLAN on the branch, each PR node's branch impl/<slug>-<node> gets one
# lookup too. A PR on any of them means a run had started.
#
#   Nothing started: a new run. It seals run/setup through `run-record.sh
#   setup` (the store, --store or github; the coordination PR's number;
#   repos; mode `coordinated`; the node list from the PLAN ({name, kind,
#   repo, waits_on}, in plan-to-tasks.sh's order); and empty run lines, which
#   /scope keeps in its own session). With no PLAN this is the usage error it
#   always was. --adopt-run stops adopt-run-refused.
#
#   Started, store session: the record lived in the run's execute session,
#   which is not here. It stops session-absent, naming the import.
#
#   Started, store github: the record is gone, and a run is not rebuilt from
#   GitHub, since nothing there carries it. With the PLAN gone it stops
#   recovery-plan-gone; otherwise it prints a `next=` line (import the run's
#   session, or close or adopt the node PRs by hand) and stops
#   recovery-unproven, naming the nodes whose branches hold a PR.
#
# --follow-up "<node> <url>" records a follow-up PR against a node, after the
# record is loaded and before any write. The space form is the
# only form: the template sends it from execute-open.sh's FOLLOW_UP, which
# turns the <node>=<url> the user types into it because koto's value
# allowlist has no `=`, so a `<node>=<url>` here is a usage error. The node
# must be a PR node of the run with a recorded node PR, and the URL none of the run's node
# PRs, not the coordination PR and not a follow-up recorded under another
# node (else follow-up-node; a new run has no node PR, so it is always
# follow-up-node there); the PR must be in the node's repository
# (follow-up-repo), based on its default branch (follow-up-base), opened by
# the authenticated login from this repository, not a fork (follow-up-author),
# and not closed unmerged (follow-up-closed). An open or MERGED PR is recorded
# through `run-record.sh follow-up` as run/follow-up/<node>/<n> {repo, pr,
# head: its live headRefOid, removed false}; recording it again updates the
# head. With --follow-up-remove true it is marked removed instead: the key
# must exist (else follow-up-node), and no live check runs, since a closed
# follow-up is the one a person removes. Either way it prints
# `follow-up=recorded:<url>` or `follow-up=removed:<url>`, then renders the
# coordination PR's body (coord-render.sh) and prints its lines; the render's
# result never changes this script's exit (a refusal prints
# `body=refused:execute:visibility`, any other failure `body=stale`, and the
# next transition renders again).
#
# Every check runs before any write, so a stop changes no key and nothing
# on GitHub. The first comes right after the argument
# checks, before any GitHub read or koto call, and only while the PLAN is
# present: worktree-isolation.sh stops worktree-isolated when this
# session is isolated in one repository's worktree and the PLAN has PR nodes
# in other repositories, which it couldn't build; its message names both and
# what to do.
#
# Usage: record-coord-setup.sh --session <koto-session> --plan <path>
#            [--store <github|session>] [--coordination-pr <url>]
#            [--follow-up "<node> <url>" [--follow-up-remove true]]
#            [--adopt-run <id>]
#        record-coord-setup.sh --reroot-plan --session <koto-session> --plan <path>
#
# Each optional value may be empty (the template passes its rebind variables
# verbatim), which is the same as leaving the flag out. --follow-up-remove
# true with no --follow-up is a usage error.
#
# Output: `repos=`, `home_repo=`, `coord_branch=`, `plan_abs=`, `store=`,
# `coordination_pr=<url>`, `record=new|existing` lines on stdout, and with
# --follow-up the
# `follow-up=recorded:<url>` or `follow-up=removed:<url>` line and the
# render's `observed=` and `body=` lines. A typed stop prints only
# `stop=<code>`, after a `next=` line on recovery-unproven: store-mismatch, coordination-pr-missing,
# coordination-pr-ambiguous, coordination-pr-mismatch,
# coordination-pr-closed, session-absent, recovery-unproven,
# recovery-plan-gone, coordination-index-missing, coordination-body-full,
# adopt-run-refused, follow-up-node, follow-up-repo, follow-up-base,
# follow-up-author, follow-up-closed, worktree-isolated.
#
# Exit codes:
#   0   recorded (or already recorded with the same values); with
#       --reroot-plan, plan_abs re-rooted or kept
#   64  usage error
#   65  HEAD is detached
#   66  a value is outside its pattern, this checkout's owner/repo could
#       not be read, or worktree-isolation.sh could not decide whether this
#       session is isolated
#   67  the checked-out branch is the remote's default branch
#   68  a different value is already recorded for this session
#   69  the PLAN could not be read into nodes
#   70  a koto context read or write failed, the run record write was
#       refused, or no run identity could be minted
#   71  a typed stop (stdout `stop=<code>`); nothing was written
#   72  a GitHub read failed; nothing was written
#
# Requires: bash 3.2+, git, jq, gh, koto.
set -uo pipefail

PROG=record-coord-setup

COORD_SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
# shellcheck source=coord-common.sh
. "$COORD_SELF_DIR/coord-common.sh"
# shellcheck source=../../../scripts/lib/coordination-body.sh
. "$COORD_SELF_DIR/../../../scripts/lib/coordination-body.sh" || exit 64
# shellcheck source=held/held-lib.sh
. "$COORD_SELF_DIR/held/held-lib.sh" || exit 64
HELD_PLAN="$COORD_SELF_DIR/held/held-plan.sh"

RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'
RE_STORE='^(github|session)?$'
RE_URL_OPT='^(https://[A-Za-z0-9.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[1-9][0-9]*)?$'
RE_FOLLOW_UP='^([a-z][a-z0-9-]* https://[A-Za-z0-9.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[1-9][0-9]*)?$'
RE_REMOVE='^(true)?$'
RE_ADOPT='^([0-9a-f]{32})?$'
RE_LOGIN='^[A-Za-z0-9](-?[A-Za-z0-9]){0,38}$'

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: record-coord-setup.sh --session <koto-session> --plan <path> [--store <github|session>] [--coordination-pr <url>] [--follow-up \"<node> <url>\" [--follow-up-remove true]] [--adopt-run <id>]" >&2
    echo "       record-coord-setup.sh --reroot-plan --session <koto-session> --plan <path>" >&2
    exit 64
}

stop() { # stop <code> <why> -- a typed stop: nothing has been written
    printf 'stop=%s\n' "$1"
    echo "$PROG: stopped ($1): $2. Nothing was written." >&2
    exit 71
}

SESSION=""; PLAN=""; STORE=""; CPR=""; FOLLOW_UP=""; REMOVE=""; ADOPT=""; REROOT=0
SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --reroot-plan)
            [ "$REROOT" -eq 0 ] || usage_error "--reroot-plan given more than once"
            REROOT=1
            shift
            ;;
        --session|--plan|--store|--coordination-pr|--follow-up|--follow-up-remove|--adopt-run)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage_error "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --session) SESSION="$2" ;;
                --plan) PLAN="$2" ;;
                --store) STORE="$2" ;;
                --coordination-pr) CPR="$2" ;;
                --follow-up) FOLLOW_UP="$2" ;;
                --follow-up-remove) REMOVE="$2" ;;
                --adopt-run) ADOPT="$2" ;;
            esac
            shift 2
            ;;
        *) usage_error "unexpected argument [$1]" ;;
    esac
done
[[ $SESSION =~ $RE_SESSION ]] || usage_error "session [$SESSION] is not a koto session name"
[ -n "$PLAN" ] || usage_error "--plan is required"
case "$PLAN" in *"
"*) usage_error "the PLAN path holds a newline" ;; esac
[[ $STORE =~ $RE_STORE ]] || usage_error "--store [$STORE] is not github or session"
[[ $CPR =~ $RE_URL_OPT ]] || usage_error "--coordination-pr [$CPR] is not a pull request URL"
[[ $FOLLOW_UP =~ $RE_FOLLOW_UP ]] || usage_error "--follow-up [$FOLLOW_UP] is not \"<node> <pull request URL>\""
[[ $REMOVE =~ $RE_REMOVE ]] || usage_error "--follow-up-remove [$REMOVE] is not true"
[[ $ADOPT =~ $RE_ADOPT ]] || usage_error "--adopt-run [$ADOPT] is not a run id"
# The opener refuses --remove without --follow-up too; this script doesn't
# rely on it.
[ -n "$REMOVE" ] && [ -z "$FOLLOW_UP" ] && usage_error "--follow-up-remove true needs --follow-up \"<node> <url>\""

# reroot_kept_checkout -- whether a recorded PLAN that still exists, OLD_ABS,
# may be re-rooted to PLAN_ABS: the session's execution_dir (koto session list)
# is in this checkout, so the run was rebound here, and OLD_ABS is in another
# checkout, at the same path in it, at the same HEAD commit, and holds the same
# bytes. Returns 1 to keep. Once the run is known to be bound here, each keep
# prints one stderr line saying why; before that it keeps quietly, except for a
# session listing that fails.
reroot_kept_checkout() {
    local here exec_dir listing old_top here_oid old_oid keep
    here=$(git rev-parse --show-toplevel) || return 1
    here=$(CDPATH='' cd "$here" && pwd -P) || return 1
    listing=$(koto session list </dev/null) || {
        echo "$PROG: koto session list failed, so whether $SESSION was rebound here can't be read; plan_abs [$OLD_ABS] kept" >&2
        return 1
    }
    exec_dir=$(printf '%s' "$listing" | jq -r --arg s "$SESSION" \
        'if type == "array" then [.[] | select(type == "object" and .id == $s) | .execution_dir | strings][0] // "" else "" end' \
        2>/dev/null) || return 1
    [ -n "$exec_dir" ] && [ -d "$exec_dir" ] || return 1
    exec_dir=$(git -C "$exec_dir" rev-parse --show-toplevel 2>/dev/null) || return 1
    exec_dir=$(CDPATH='' cd "$exec_dir" && pwd -P) || return 1
    [ "$exec_dir" = "$here" ] || return 1
    keep="$PROG: plan_abs [$OLD_ABS] still exists"
    case "$PLAN_ABS" in
        "$here"/*) ;;
        *) echo "$keep and --plan [$PLAN_ABS] is outside this checkout; kept" >&2; return 1 ;;
    esac
    old_top=$(git -C "$(dirname -- "$OLD_ABS")" rev-parse --show-toplevel) \
        && old_top=$(CDPATH='' cd "$old_top" && pwd -P) || {
        echo "$keep outside a git checkout; kept" >&2
        return 1
    }
    [ "$old_top" != "$here" ] || { echo "$keep in this checkout; kept" >&2; return 1; }
    [ "${OLD_ABS#"$old_top"/}" = "${PLAN_ABS#"$here"/}" ] || {
        echo "$keep at another path in its checkout than [$PLAN_ABS] here; kept" >&2
        return 1
    }
    here_oid=$(git rev-parse --verify --quiet HEAD) || here_oid=""
    old_oid=$(git -C "$old_top" rev-parse --verify --quiet HEAD) || old_oid=""
    [ -n "$here_oid" ] && [ "$here_oid" = "$old_oid" ] || {
        echo "$keep in a checkout at commit [${old_oid:-none}], not this checkout's [${here_oid:-none}]; kept" >&2
        return 1
    }
    cmp -s -- "$OLD_ABS" "$PLAN_ABS" || { echo "$keep and differs from [$PLAN_ABS]; kept" >&2; return 1; }
    return 0
}

# --reroot-plan: the one change plan_abs takes once recorded (see the header).
# Each condition that fails keeps the recorded path; only a failed write is an
# error.
if [ "$REROOT" -eq 1 ]; then
    [ -z "$STORE$CPR$FOLLOW_UP$REMOVE$ADOPT" ] || usage_error "--reroot-plan takes only --session and --plan"
    kept() { printf 'plan_abs=kept\n'; exit 0; }
    # A session before setup has none of the keys: `exists` answers that
    # quietly, so only a read that really fails reaches stderr.
    koto context exists "$SESSION" plan_abs >/dev/null || kept
    OLD_ABS=$(koto context get "$SESSION" plan_abs) || kept
    [ -n "$OLD_ABS" ] && [ -f "$PLAN" ] || kept
    # --quiet: a detached HEAD fails with no message.
    CB=$(git symbolic-ref --quiet --short HEAD) || kept
    koto context exists "$SESSION" coord_branch >/dev/null || kept
    REC_CB=$(koto context get "$SESSION" coord_branch) || kept
    [ -n "$REC_CB" ] && [ "$CB" = "$REC_CB" ] || kept
    HOME_REPO=$("$BASH" "$COORD_SELF_DIR/record-write-set.sh" --print 2>/dev/null) || kept
    koto context exists "$SESSION" home_repo >/dev/null || kept
    REC_HOME=$(koto context get "$SESSION" home_repo) || kept
    [ -n "$REC_HOME" ] && [ "$HOME_REPO" = "$REC_HOME" ] || kept
    PLAN_DIR=$(CDPATH='' cd "$(dirname -- "$PLAN")" && pwd -P) || kept
    PLAN_ABS="$PLAN_DIR/$(basename -- "$PLAN")"
    [ "$PLAN_ABS" != "$OLD_ABS" ] || kept
    # The old checkout kept: the recorded PLAN still exists. It moves only
    # when the session was rebound here and the old PLAN is the same file at
    # the same commit (reroot_kept_checkout below); otherwise it's kept.
    if [ -e "$OLD_ABS" ]; then
        reroot_kept_checkout || kept
        WHY="is in a kept checkout at the same commit and holds the same PLAN"
    else
        WHY="is gone"
    fi
    printf '%s' "$PLAN_ABS" | koto context add "$SESSION" plan_abs >/dev/null || {
        echo "$PROG: could not write context key plan_abs in session $SESSION" >&2
        exit 70
    }
    echo "$PROG: plan_abs [$OLD_ABS] $WHY; re-rooted to [$PLAN_ABS], the PLAN in this checkout of $HOME_REPO on $CB" >&2
    printf 'plan_abs=rerooted\n'
    exit 0
fi

# The follow-up, split at its first space (a node id holds none):
# its node, the URL as given, its owner/repo and its number.
FU_NODE=""; FU_URL_IN=""; FU_REPO_IN=""; FU_NUM=""
if [ -n "$FOLLOW_UP" ]; then
    FU_NODE="${FOLLOW_UP%% *}"
    FU_URL_IN="${FOLLOW_UP#* }"
    FU_REPO_IN=$(printf '%s' "$FU_URL_IN" | sed -E 's#^https://[^/]+/([^/]+/[^/]+)/pull/[0-9]+$#\1#')
    FU_NUM="${FU_URL_IN##*/}"
    coord_valid_repo "$FU_REPO_IN" || usage_error "--follow-up's URL [$FU_URL_IN] names no usable owner/repo"
fi

PLAN_PRESENT=0
[ -f "$PLAN" ] && PLAN_PRESENT=1
SLUG=$(basename -- "$PLAN" .md)
SLUG=${SLUG#PLAN-}

# A session isolated in one repository's worktree can't run git in another
# repository's checkout, so a PLAN with nodes there stops here, before any
# GitHub read or koto call and before any node is cut. With the PLAN gone
# (the cascade deleted it) no node is left to cut, so the check is skipped.
if [ "$PLAN_PRESENT" -eq 1 ]; then
    ISOLATION=$(bash "$COORD_SELF_DIR/worktree-isolation.sh" --plan "$PLAN" </dev/null)
    case $? in
        0) ;;
        1)
            ISOLATION_MSG=$(printf '%s\n' "$ISOLATION" | sed -n 's/^message=//p')
            stop worktree-isolated "${ISOLATION_MSG%.}"
            ;;
        64)
            echo "$PROG: worktree-isolation.sh refused its arguments" >&2
            exit 64
            ;;
        *)
            echo "$PROG: could not tell whether this session is isolated in one repository's worktree" >&2
            exit 66
            ;;
    esac
fi

WORK=""
cleanup() { [ -n "$WORK" ] && rm -rf -- "$WORK"; return 0; }
trap cleanup EXIT

# read_plan -- TASKS, REPOS and NODES from the PLAN on the branch.
read_plan() {
    TASKS=$("$BASH" "$COORD_PLAN_TO_TASKS" "$PLAN" </dev/null) || {
        echo "$PROG: plan-to-tasks.sh could not read $PLAN into nodes" >&2
        exit 69
    }
    REPOS=$(printf '%s' "$TASKS" | jq -r '
        if type != "array" then error("not an array") else . end
        | [.[] | select((.vars.NODE_KIND // "pr") == "pr") | .vars.REPO // ""] | unique | join(",")') || {
        echo "$PROG: plan-to-tasks.sh did not emit a node list" >&2
        exit 69
    }
    coord_valid_repo_list "$REPOS" || {
        echo "$PROG: the PLAN's node repositories [$REPOS] are not a list of owner/repo" >&2
        exit 66
    }
    NODES=$(printf '%s' "$TASKS" | jq -c '[.[] | {name, kind: (.vars.NODE_KIND // "pr"), repo: (.vars.REPO // ""), waits_on: (.waits_on // [])}]') || exit 69
}

# read_login -- the authenticated login, read once for the run: adopt records
# it, and a follow-up's author must be it.
read_login() {
    [ -n "$LOGIN" ] && return 0
    coord_gh_read LOGIN api user --jq .login || { echo "$PROG: could not read the authenticated login" >&2; exit 72; }
    [[ $LOGIN =~ $RE_LOGIN ]] || { echo "$PROG: the authenticated login read as [$LOGIN]" >&2; exit 72; }
}

# home_repo, read exactly as record-write-set.sh reads it.
HOME_REPO=$("$BASH" "$COORD_SELF_DIR/record-write-set.sh" --print) || {
    echo "$PROG: could not read this checkout's owner/repo" >&2
    exit 66
}
coord_valid_repo "$HOME_REPO" || { echo "$PROG: home_repo [$HOME_REPO] is not a single owner/repo" >&2; exit 66; }

# coord_branch.
CB=$(git symbolic-ref --quiet --short HEAD) || {
    echo "$PROG: HEAD is detached; check out the coordination branch" >&2
    exit 65
}
coord_valid_branch "$CB" || { echo "$PROG: branch [$CB] is not an allowed branch name" >&2; exit 66; }
DEFAULT=$(git ls-remote --symref origin HEAD </dev/null \
    | sed -n 's#^ref: refs/heads/\([^[:space:]]*\)[[:space:]]*HEAD$#\1#p')
DEFAULT=${DEFAULT%%$'\n'*}
if [ -z "$DEFAULT" ]; then
    DEFAULT=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD || true)
    DEFAULT=${DEFAULT#origin/}
fi
if [ -n "$DEFAULT" ]; then
    [ "$CB" = "$DEFAULT" ] && { echo "$PROG: [$CB] is the default branch, not a coordination branch" >&2; exit 67; }
else
    case "$CB" in main|master) echo "$PROG: [$CB] is a default branch name, not a coordination branch" >&2; exit 67 ;; esac
fi

# plan_abs: the PLAN's directory resolved physically. With the PLAN gone the
# directory may be gone too; then it is the path as given, under this
# checkout (PLAN_DOC's pattern admits no `.` or `..` segment).
PLAN_ABS=""
if [ "$PLAN_PRESENT" -eq 1 ] || [ -d "$(dirname -- "$PLAN")" ]; then
    PLAN_DIR=$(CDPATH='' cd "$(dirname -- "$PLAN")" && pwd -P) || exit 69
    PLAN_ABS="$PLAN_DIR/$(basename -- "$PLAN")"
else
    case "$PLAN" in
        /*) PLAN_ABS="$PLAN" ;;
        *) PLAN_ABS="$(pwd -P)/$PLAN" ;;
    esac
fi
case "$PLAN_ABS" in /*) ;; *) echo "$PROG: [$PLAN_ABS] is not absolute" >&2; exit 66 ;; esac
case "$PLAN_ABS" in *"
"*) echo "$PROG: the PLAN path holds a newline" >&2; exit 66 ;; esac


# The handed coordination PR, split into its repository and number.
CPR_REPO=""; CPR_NUM=""
if [ -n "$CPR" ]; then
    CPR_REPO=$(printf '%s' "$CPR" | sed -E 's#^https://[^/]+/([^/]+/[^/]+)/pull/[0-9]+$#\1#')
    CPR_NUM="${CPR##*/}"
fi
cpr_matches() { # cpr_matches <number> -- the handed PR is #<number> in home_repo
    [ "$(coord_lower "$CPR_REPO")" = "$(coord_lower "$HOME_REPO")" ] && [ "$CPR_NUM" = "$1" ]
}

# The run record. START_KIND is which start this is: existing (the session
# holds run/setup), or, once the record's absence is read below, new.
SETUP=$(rr_setup "$SESSION")
case $? in
    0) START_KIND=existing ;;
    1) START_KIND=none ;;
    *) echo "$PROG: could not read the run record in session $SESSION" >&2; exit 70 ;;
esac

# Held pull requests (scripts/held-setting.sh prints held=on). The
# coordination PR is the plan's held pull request: the fleet's record must
# hold it, and its plan entry lists the node PRs (held/held-plan.sh). Off,
# nothing below runs.
HELD=off; FLEET_ID=""
HELD_LINE=$(bash "$COORD_SELF_DIR/../../../scripts/held-setting.sh" </dev/null 2>/dev/null) || {
    echo "$PROG: the held pull request setting can't be read; set SHIRABE_HELD_PR to on or off" >&2
    exit 70
}
case "$HELD_LINE" in held=on) HELD=on ;; esac
if [ "$HELD" = on ]; then
    rc=0
    FLEET_ID=$(hl_resolve_fleet "" "$SESSION") || rc=$?
    [ "$rc" -eq 0 ] || { echo "$PROG: the fleet id of session $SESSION can't be read" >&2; exit 70; }
fi

# held_recorded -- REC_HELD, the owner/repo#n of the PR the fleet's record
# holds on home_repo's coordination branch (state held, or merged once its
# merge landed), or empty.
held_recorded() {
    local list
    REC_HELD=""
    [ -n "$FLEET_ID" ] || return 0
    list=$(hl_list_held "$FLEET_ID" "${HOME_REPO%%/*}" "${HOME_REPO#*/}") || {
        echo "$PROG: the fleet's record can't be listed" >&2
        exit 70
    }
    REC_HELD=$(printf '%s' "$list" | jq -r --arg b "$CB" \
        'select(.branch == $b and (.state == "held" or .state == "merged")) | "\(.repo)#\(.number)"' | tail -1)
}
# held_mismatch_next -- the next= line of a held coordination-pr-mismatch:
# the PR the record holds for this plan, or that it holds none.
held_mismatch_next() {
    held_recorded
    if [ -n "$REC_HELD" ]; then
        printf 'next=run again with --coordination-pr naming %s, the pull request the record holds for this plan on %s\n' "$REC_HELD" "$CB"
    else
        printf 'next=the record holds no pull request for this plan on %s; /scope opens it, or a person adopts it by hand\n' "$CB"
    fi
}
# held_check <number> -- with the setting on, #<number> in home_repo must be
# a held/ entry in state held (merged, once its merge landed) whose plan, when
# its entry names one, is itself. Otherwise it stops
# coordination-pr-mismatch after one next= line naming the PR the record
# holds. PLAN_ENTRY is set when the record has no plan entry for it yet,
# which the write phase creates.
held_check() {
    [ "$HELD" = on ] || return 0
    local ref="$HOME_REPO#$1" key entry rc=0 state="" plan=""
    if [ -z "$FLEET_ID" ]; then
        printf 'next=run /execute from a session that has a fleet id; with held pull requests on, the coordination pull request is checked against the fleet'"'"'s record\n'
        stop coordination-pr-mismatch "session $SESSION has no fleet id, so $ref can't be checked against a record"
    fi
    key=$(hl_key_held "${HOME_REPO%%/*}" "${HOME_REPO#*/}" "$1") || {
        echo "$PROG: $ref can't be keyed in the fleet's record" >&2
        exit 66
    }
    entry=$(hl_read "$FLEET_ID" "$key") || rc=$?
    case "$rc" in
        0) state=$(printf '%s' "$entry" | jq -r '.state'); plan=$(printf '%s' "$entry" | jq -r '.plan // ""') ;;
        1) ;;
        *) echo "$PROG: could not read $ref in the fleet's record" >&2; exit 70 ;;
    esac
    case "$state" in
        held|merged) ;;
        *)
            held_mismatch_next
            stop coordination-pr-mismatch "$ref is not a pull request the fleet's record holds for this plan${state:+ (its entry reads $state)}"
            ;;
    esac
    if [ -n "$plan" ] && [ "$plan" != "$ref" ]; then
        printf 'next=run again with --coordination-pr naming %s, the pull request the record names as this plan'"'"'s\n' "$plan"
        stop coordination-pr-mismatch "the record's entry for $ref names $plan as the plan's held pull request"
    fi
}

# held_recover -- with the setting on, rebuild a started run whose record is
# gone from the fleet's plan entry for the coordination PR (held-plan.sh
# list): every PR node with an owned PR on impl/<slug>-<node> must be listed
# there with that head, and its PR read live, OPEN or MERGED, for the head
# the run record holds. Sets RECOVER_DOC (run/setup, each node's run/node,
# and run/recovered with source `record`) and returns 0; returns 1, with one
# stderr line, when the entry doesn't account for every owned node, which
# then stops recovery-unproven as before. Reads only.
held_recover() {
    local list n r line m view st sha nodes='{}' merged
    list=$(bash "$HELD_PLAN" list --pr "$HOME_REPO#$C_NUM" --fleet "$FLEET_ID" </dev/null 2>/dev/null) || {
        echo "$PROG: the fleet's plan entry for $HOME_REPO#$C_NUM can't be read" >&2
        exit 70
    }
    while IFS=$'\t' read -r n r; do
        [ -n "$n" ] || continue
        case ", $OWNED_NODES, " in *", $n, "*) ;; *) continue ;; esac
        line=$(printf '%s\n' "$list" | awk -v r="$r" -v h="impl/$SLUG-$n" \
            '{ split($1, a, "="); split($2, b, "="); ref = a[2]; i = index(ref, "#")
               if (tolower(substr(ref, 1, i - 1)) == tolower(r) && b[2] == h) print substr(ref, i + 1) }' | tail -1)
        m="$line"
        [[ $m =~ ^[1-9][0-9]*$ ]] || {
            echo "$PROG: the fleet's plan entry lists no PR for $n on $r impl/$SLUG-$n; the run is not rebuilt from it" >&2
            return 1
        }
        view=""
        coord_gh_read view pr view "$m" --repo "$r" --json state,headRefOid || exit 72
        st=$(printf '%s' "$view" | jq -r '.state // ""')
        sha=$(printf '%s' "$view" | jq -r '.headRefOid // ""')
        case "$st" in OPEN|MERGED) ;; *) echo "$PROG: $r#$m reads $st; the run is not rebuilt from the plan entry" >&2; return 1 ;; esac
        [[ $sha =~ $RE_COORD_SHA ]] || { echo "$PROG: $r#$m's head read as no sha" >&2; exit 72; }
        merged=false
        [ "$st" = MERGED ] && merged=true
        nodes=$(printf '%s' "$nodes" | jq -c --arg k "run/node/$n" --arg r "$r" --argjson p "$m" --arg h "$sha" --argjson mg "$merged" \
            '.[$k] = ({repo: $r, pr: $p, head: $h, deferrals: [], reruns: []} + (if $mg then {merged_head: $h} else {} end))') || exit 70
    done <<<"$PR_NODES"
    RECOVER_DOC=$(jq -cn --arg store "$STORE" --argjson c "$C_NUM" --arg repos "$REPOS" --argjson nodes "$NODES" \
        --argjson lines "$RUN_LINES" --argjson nd "$nodes" --arg url "$C_URL" \
        '{"run/setup": {store: $store, coordination_pr: $c, repos: ($repos | split(",")), mode: "coordinated",
          nodes: $nodes, run_lines: $lines}, "run/recovered": {pr: $url, source: "record"}} + $nd') || exit 70
    return 0
}

RUN_LINES='{}'; NODES='[]'; LOGIN=""
# VIEW: the run record as it will stand once this invocation's own writes
# land (the held one, or a new run's), which a
# --follow-up is checked against before anything is written.
VIEW='{}'

if [ "$START_KIND" = existing ]; then
    if [ -n "$ADOPT" ]; then
        stop adopt-run-refused "this session holds the run's record; --adopt-run no longer applies to any start"
    fi
    SEALED_STORE=$(printf '%s' "$SETUP" | jq -r '.store // ""')
    SEALED_REPOS=$(printf '%s' "$SETUP" | jq -r '(.repos // []) | join(",")')
    C_NUM=$(printf '%s' "$SETUP" | jq -r '.coordination_pr // ""')
    [[ $C_NUM =~ ^[1-9][0-9]*$ ]] || { echo "$PROG: run/setup holds no coordination PR number" >&2; exit 70; }
    if [ -n "$STORE" ] && [ "$STORE" != "$SEALED_STORE" ]; then
        stop store-mismatch "this run's store is sealed as $SEALED_STORE, and this invocation asked for $STORE"
    fi
    STORE="$SEALED_STORE"
    if [ "$PLAN_PRESENT" -eq 1 ]; then
        read_plan
        if [ "$REPOS" != "$SEALED_REPOS" ]; then
            echo "$PROG: the run record's repos are [$SEALED_REPOS]; the PLAN's nodes now name [$REPOS]; refusing to change the write set" >&2
            exit 68
        fi
    else
        # The cascade deleted the PLAN: the write set is the one sealed.
        REPOS="$SEALED_REPOS"
        coord_valid_repo_list "$REPOS" || { echo "$PROG: run/setup's repos [$REPOS] are not a list of owner/repo" >&2; exit 70; }
    fi
    if [ -n "$CPR" ] && ! cpr_matches "$C_NUM"; then
        [ "$HELD" = off ] || held_mismatch_next
        stop coordination-pr-mismatch "the run recorded #$C_NUM in $HOME_REPO as its coordination PR, not $CPR"
    fi
    held_check "$C_NUM"
    # No lookup: the recorded number, read once for its state.
    C_VIEW=""
    coord_gh_read C_VIEW pr view "$C_NUM" --repo "$HOME_REPO" --json state,url || {
        echo "$PROG: could not read the recorded coordination PR #$C_NUM in $HOME_REPO" >&2
        exit 72
    }
    C_STATE=$(printf '%s' "$C_VIEW" | jq -r 'if type == "object" then (.state // "") else "" end')
    C_URL=$(printf '%s' "$C_VIEW" | jq -r 'if type == "object" then (.url // "") else "" end')
    case "$C_STATE" in
        OPEN|MERGED) ;;
        CLOSED) stop coordination-pr-closed "the recorded coordination PR $C_URL is closed unmerged" ;;
        *) echo "$PROG: the recorded coordination PR's state read as [$C_STATE]" >&2; exit 72 ;;
    esac
    [[ $C_URL =~ $RE_COORD_URL ]] || { echo "$PROG: the recorded coordination PR's URL read as [$C_URL]" >&2; exit 72; }
    if [ -n "$FOLLOW_UP" ]; then
        VIEW=$(rr_record "$SESSION") || { echo "$PROG: could not read the run record in session $SESSION" >&2; exit 70; }
    fi
else
    # No record: the ownership lookup, once, over every state. A coordination
    # PR already MERGED is a run the loop ends done:merged; only one CLOSED
    # unmerged stops, below.
    coord_find_pr "$HOME_REPO" "$CB" all
    case $? in
        0) ;;
        2) exit 72 ;;
        *)
            case "$C_WHY" in
                several) stop coordination-pr-ambiguous "several owned coordination PRs on $HOME_REPO $CB, or an ambiguous lookup" ;;
                *)
                    if [ -n "$CPR" ]; then
                        # The lookup never sees a PR closed unmerged
                        # (held-own.sh --state all drops it). A handed one,
                        # in home_repo on this branch, that reads CLOSED is
                        # that stop, not a mismatch.
                        if [ "$C_WHY" = none ] && [ "$(coord_lower "$CPR_REPO")" = "$(coord_lower "$HOME_REPO")" ]; then
                            C_VIEW=""
                            coord_gh_read C_VIEW pr view "$CPR_NUM" --repo "$HOME_REPO" --json state,headRefName || exit 72
                            if printf '%s' "$C_VIEW" | jq -e --arg cb "$CB" \
                                'type == "object" and .state == "CLOSED" and .headRefName == $cb' >/dev/null; then
                                stop coordination-pr-closed "the handed coordination PR $CPR is closed unmerged"
                            fi
                        fi
                        [ "$HELD" = off ] || held_mismatch_next
                        stop coordination-pr-mismatch "$CPR is not the one coordination PR this run owns on $HOME_REPO $CB ($C_WHY)"
                    fi
                    stop coordination-pr-missing "no coordination PR this run owns on $HOME_REPO $CB ($C_WHY); /scope opens it"
                    ;;
            esac
            ;;
    esac
    if [ -n "$CPR" ] && ! cpr_matches "$C_NUM"; then
        [ "$HELD" = off ] || held_mismatch_next
        stop coordination-pr-mismatch "$CPR differs from the coordination PR the lookup found, $C_URL"
    fi
    held_check "$C_NUM"
    case "$(printf '%s' "$C_JSON" | jq -r '.state // ""')" in
        OPEN|MERGED) ;;
        CLOSED) stop coordination-pr-closed "the coordination PR $C_URL is closed unmerged" ;;
        *) echo "$PROG: the coordination PR's state read as [$(printf '%s' "$C_JSON" | jq -r '.state // ""')]" >&2; exit 72 ;;
    esac

    # The PLAN's nodes, and each PR node's branch read through the ownership
    # lookup, as this session: a PR there is the sign a run had started.
    OWNED_NODES=""; CANT_TELL=""
    if [ "$PLAN_PRESENT" -eq 1 ]; then
        read_plan
        [[ $SLUG =~ $RE_COORD_SLUG ]] || { echo "$PROG: the PLAN's slug [$SLUG] is outside ^[a-z0-9-]+\$" >&2; exit 66; }
        PR_NODES=$(printf '%s' "$NODES" | jq -r '.[] | select(.kind == "pr") | [.name, .repo] | @tsv') || exit 69
        while IFS=$'\t' read -r n r; do
            [ -n "$n" ] || continue
            out=$(coord_owned "$r" "impl/$SLUG-$n" all)
            rc=$?
            case "$rc" in
                0) [ -z "$out" ] || OWNED_NODES="$OWNED_NODES${OWNED_NODES:+, }$n" ;;
                3) OWNED_NODES="$OWNED_NODES${OWNED_NODES:+, }$n" ;;
                5) CANT_TELL="$CANT_TELL${CANT_TELL:+, }$n" ;;
                *) echo "$PROG: the owned-PR lookup on $r impl/$SLUG-$n failed (held-own.sh exit $rc)" >&2; exit 72 ;;
            esac
        done <<<"$PR_NODES"
    fi

    # Had a run started here? A PR on a PLAN node's branch is something only
    # a started run leaves behind (node-push.sh opens those). The body is
    # not read: it carries no record.
    STARTED=0
    [ -n "$OWNED_NODES$CANT_TELL" ] && STARTED=1
    if [ "$PLAN_PRESENT" -eq 0 ] && [ "$STARTED" -eq 0 ]; then
        usage_error "no PLAN at [$PLAN]"
    fi

    # The store comes from this invocation or the session, never the body.
    [ -n "$STORE" ] || STORE=github

    if [ "$STARTED" -eq 0 ]; then
        if [ -n "$ADOPT" ]; then
            stop adopt-run-refused "no run had started here (no PR on a PLAN node's branch); --adopt-run no longer applies to any start"
        fi
        START_KIND=new
    elif [ "$STORE" = session ]; then
        stop session-absent "this run keeps its record in its execute session, which isn't in this workspace. Bring it here with skill-session.sh import execute $SLUG --from <workspace>, or run /execute where that session lives"
    else
        # A started run whose record is gone is not rebuilt from GitHub: the
        # body carries no record, and a PR the fleet's record doesn't list is
        # one it can't tell is its own. The fleet's plan entry can rebuild it.
        if [ "$PLAN_PRESENT" -eq 0 ]; then
            stop recovery-plan-gone "the PLAN [$PLAN] was deleted by the cascade; only the coordination merge is left: merge $C_URL by hand, or import the run's session"
        fi
        # With held pull requests on, the plan entry is the record of the
        # node PRs: a run whose every owned node PR it lists is rebuilt from
        # it, never from a body.
        if [ "$HELD" = on ] && [ -z "$CANT_TELL" ] && held_recover; then
            START_KIND=recovered
        fi
    fi
    if [ "$START_KIND" != recovered ] && [ "$STARTED" -eq 1 ] && [ "$STORE" != session ]; then
        printf 'next=import the run'"'"'s session (skill-session.sh import execute %s --from <workspace>), or close or adopt the PRs on the node branches by hand, then run /execute again\n' "$SLUG"
        stop recovery-unproven "this session holds no run record, and PRs on the node branches of ${OWNED_NODES}${OWNED_NODES:+${CANT_TELL:+, }}${CANT_TELL} say a run had started; a run is not rebuilt from GitHub"
    fi
fi

# The records each start writes, built before any write so a --follow-up is
# checked against the record as it will stand.
case "$START_KIND" in
    existing) ;;
    new)
        DOC=$(jq -cn --arg store "$STORE" --argjson c "$C_NUM" --arg repos "$REPOS" --argjson nodes "$NODES" \
            --argjson lines "$RUN_LINES" '{"run/setup": {store: $store, coordination_pr: $c,
                repos: ($repos | split(",")), mode: "coordinated", nodes: $nodes, run_lines: $lines}}') || exit 70
        VIEW="$DOC"
        ;;
    recovered) VIEW="$RECOVER_DOC" ;;
    *) echo "$PROG: no start was decided" >&2; exit 70 ;;
esac

# The follow-up, checked against VIEW before any write. FU_DOC is its write.
FU_DOC=""; FU_REPORT=""
if [ -n "$FOLLOW_UP" ]; then
    # The node: a PR node of the run with a recorded node PR. cb_render
    # indexes follow-ups only under such a node, so one recorded anywhere
    # else would be invisible to the merge-last gate.
    FU_NODE_REPO=$(printf '%s' "$VIEW" | jq -r --arg n "$FU_NODE" '
        if has("run/node/" + $n) then
            ([(.["run/setup"].nodes // [])[] | select(.name == $n and .kind == "pr") | .repo][0] // "")
        else "" end')
    [ -n "$FU_NODE_REPO" ] || stop follow-up-node "$FU_NODE has no recorded PR in this run (a PR node of it whose PR is open or merged), so $FU_URL_IN can't be recorded against it"
    # The URL is no other PR the run already holds: a node PR, the
    # coordination PR, or a follow-up recorded under another node.
    if printf '%s' "$VIEW" | jq -e --arg r "$(coord_lower "$FU_REPO_IN")" --argjson p "$FU_NUM" --arg n "$FU_NODE" '
        any(to_entries[]; ((.key | startswith("run/node/"))
                or ((.key | startswith("run/follow-up/")) and ((.key | split("/") | .[2]) != $n)))
            and ((.value.repo // "") | ascii_downcase) == $r and .value.pr == $p)' >/dev/null; then
        stop follow-up-node "$FU_URL_IN is already this run's: a node PR, or a follow-up recorded against another node"
    fi
    if [ "$(coord_lower "$FU_REPO_IN")" = "$(coord_lower "$HOME_REPO")" ] && [ "$FU_NUM" = "$C_NUM" ]; then
        stop follow-up-node "$FU_URL_IN is the coordination PR, not a follow-up"
    fi
    if [ "$(coord_lower "$FU_REPO_IN")" != "$(coord_lower "$FU_NODE_REPO")" ]; then
        stop follow-up-repo "$FU_URL_IN is not in $FU_NODE's repository $FU_NODE_REPO"
    fi
    FU_KEY="run/follow-up/$FU_NODE/$FU_NUM"
    if [ "$REMOVE" = true ]; then
        # No live check: a closed follow-up is the one a person removes.
        printf '%s' "$VIEW" | jq -e --arg k "$FU_KEY" 'has($k)' >/dev/null \
            || stop follow-up-node "no follow-up $FU_URL_IN is recorded against $FU_NODE"
        FU_DOC=$(jq -cn --arg k "$FU_KEY" '{($k): {removed: true}}') || exit 70
        FU_REPORT="removed:$FU_URL_IN"
    else
        read_login
        coord_follow_up_check "$FU_NODE_REPO" "$FU_NUM" "$LOGIN" || {
            echo "$PROG: could not read the follow-up $FU_URL_IN; nothing was written" >&2
            exit 72
        }
        case "$FU_FAULT" in
            base) stop follow-up-base "$FU_URL is not based on $FU_NODE_REPO's default branch" ;;
            author) stop follow-up-author "$FU_URL is from a fork, or opened by another author than $LOGIN" ;;
            closed) stop follow-up-closed "$FU_URL is closed unmerged; record its replacement, or remove it with --follow-up $FU_NODE=$FU_URL --remove" ;;
        esac
        # The node's repository as run/setup spells it: run-record.sh's
        # check that the repository is in the write set is exact.
        FU_DOC=$(jq -cn --arg k "$FU_KEY" --arg r "$FU_NODE_REPO" --argjson p "$FU_NUM" --arg h "$FU_OID" \
            '{($k): {repo: $r, pr: $p, head: $h, removed: false}}') || exit 70
        FU_REPORT="recorded:$FU_URL"
    fi
fi

# Every fixed key checked before any write, so a refusal leaves the earlier
# record whole.
for pair in "repos=$REPOS" "home_repo=$HOME_REPO" "coord_branch=$CB" "plan_abs=$PLAN_ABS"; do
    k="${pair%%=*}"; v="${pair#*=}"
    old=$(koto context get "$SESSION" "$k") || old=""
    if [ -n "$old" ] && [ "$old" != "$v" ]; then
        echo "$PROG: $k is already recorded as [$old] for this run; refusing to change it to [$v]" >&2
        exit 68
    fi
done

# rr_write <setup|adopt|recover|follow-up> <json> -- one run-record.sh write,
# from a file. Each verb is called by name (the structure test resolves every
# call's verb to its owner).
rr_write() {
    local doc rc
    doc=$(mktemp "${TMPDIR:-/tmp}/record-coord-setup.XXXXXX") || exit 70
    printf '%s' "$2" > "$doc" || { rm -f "$doc"; exit 70; }
    case "$1" in
        setup) "$BASH" "$COORD_SELF_DIR/run-record.sh" setup --session "$SESSION" --json "$doc" </dev/null >&2 ;;
        adopt) "$BASH" "$COORD_SELF_DIR/run-record.sh" adopt --session "$SESSION" --json "$doc" </dev/null >&2 ;;
        recover) "$BASH" "$COORD_SELF_DIR/run-record.sh" recover --session "$SESSION" --json "$doc" </dev/null >&2 ;;
        follow-up) "$BASH" "$COORD_SELF_DIR/run-record.sh" follow-up --session "$SESSION" --json "$doc" </dev/null >&2 ;;
        *) false ;;
    esac
    rc=$?
    rm -f "$doc"
    if [ "$rc" -ne 0 ]; then
        echo "$PROG: the run record's $1 write exited $rc; the run record was not written" >&2
        exit 70
    fi
}
case "$START_KIND" in
    existing) ;;
    new) rr_write setup "$DOC" ;;
    recovered) rr_write recover "$RECOVER_DOC" ;;
esac
# With held pull requests on, the coordination PR's plan entry in the
# fleet's record, which node-push.sh adds each node PR to: created empty when
# the record holds none, kept as it is otherwise.
if [ "$HELD" = on ]; then
    "$BASH" "$HELD_PLAN" ensure --pr "$HOME_REPO#$C_NUM" --fleet "$FLEET_ID" </dev/null >/dev/null || {
        echo "$PROG: the fleet's plan entry for $HOME_REPO#$C_NUM could not be written" >&2
        exit 70
    }
fi
# The follow-up, once the record it joins exists.
[ -n "$FU_DOC" ] && rr_write follow-up "$FU_DOC"

record_fixed_key() { # record_fixed_key <key> <value>
    local old
    old=$(koto context get "$SESSION" "$1") || old=""
    if [ -n "$old" ]; then
        [ "$old" = "$2" ] && return 0
        echo "$PROG: $1 is already recorded as [$old] for this run; refusing to change it to [$2]" >&2
        exit 68
    fi
    printf '%s' "$2" | koto context add "$SESSION" "$1" >/dev/null || {
        echo "$PROG: could not write context key $1 in session $SESSION" >&2
        exit 70
    }
}
record_fixed_key plan_abs "$PLAN_ABS"
record_fixed_key coord_branch "$CB"
record_fixed_key home_repo "$HOME_REPO"
# Last: coord_setup's gates read repos, so a partial write never passes.
record_fixed_key repos "$REPOS"

printf 'repos=%s\nhome_repo=%s\ncoord_branch=%s\nplan_abs=%s\n' "$REPOS" "$HOME_REPO" "$CB" "$PLAN_ABS"
printf 'store=%s\ncoordination_pr=%s\nrecord=%s\n' "$STORE" "$C_URL" "$START_KIND"
if [ -n "$FU_REPORT" ]; then
    printf 'follow-up=%s\n' "$FU_REPORT"
    # The body shows the follow-up's line, or no longer shows it. The
    # render's result never changes this exit: a body it couldn't post is
    # rendered again at the next transition, and the coordination steps
    # render before they read it.
    RENDER_OUT=$("$BASH" "$COORD_SELF_DIR/coord-render.sh" --session "$SESSION" --slug "$SLUG" \
        --home-repo "$HOME_REPO" --coord-branch "$CB" </dev/null)
    RENDER_RC=$?
    [ -n "$RENDER_OUT" ] && printf '%s\n' "$RENDER_OUT"
    if ! grep -q '^body=' <<<"$RENDER_OUT"; then
        if [ "$RENDER_RC" -eq 77 ]; then
            printf 'body=refused:execute:visibility\n'
        else
            printf 'body=stale\n'
        fi
    fi
fi
exit 0
