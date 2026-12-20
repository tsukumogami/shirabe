#!/usr/bin/env bash
# held-open.sh -- take a free unit by opening its pull request early: a draft
# in the issue's own repository whose only commit is an empty start commit and
# whose body closes the issue, recorded in the fleet's record before anything
# else is pushed.
#
# Order of work:
#
#   1. Check every value before any git or gh call: owner and repository
#      against GitHub's name grammar, the number as digits, the branch with
#      `git check-ref-format --branch`. With --topic, the branch is mapped
#      first (held-lib.sh held_branch_name: a session/ branch becomes
#      docs/<topic>); the result must pass held_branch_check, so no session,
#      run or fleet id reaches GitHub in a branch name.
#   2. A pending/ entry for the repository and branch (a session that died
#      between creating the pull request and recording it): the open pull
#      requests on that head, authored by the fleet's login and created after
#      the entry, decide. Exactly one is recorded as held and nothing new is
#      created; none means the create never happened and the open goes on;
#      more than one exits 3 with one pr= line each and no contested= line.
#   3. held-read.sh on the issue. holder=mine on the issue's own pull request
#      (a resumed session) prints that pull request and opens nothing. A
#      holder other than free (or mine through the roadmap) exits 3.
#   4. The branch and its start commit `chore: start work on #N`, added only
#      when the branch has nothing beyond the default branch:
#        - in a checkout of the issue's repository (gh repo view names it),
#          locally: HEAD when the current branch is the target or a session/
#          branch (which stays as niwa made it: HEAD is pushed to the
#          work-named branch), else refs/heads/<branch>, made at the default
#          branch tip when it doesn't exist. The commit is built with
#          `git commit-tree`, so the index and work tree are not touched;
#        - from any other checkout, through GitHub's git data API: one empty
#          commit on the default tip's tree and one ref at it, created
#          without force. The commit request sets no author or committer.
#   5. The pending/ entry, then the push (held-lib.sh held_push_from, never
#      forcing) or the ref creation.
#   6. gh pr create --draft in the issue's repository, the issue's title as
#      one argument and the body exactly
#        Closes #N.
#
#        The description is written when there is work to show.
#   7. The held/ entry (state held), the pending/ entry removed, and
#      held-check.sh: a lower-numbered closing pull request, or one in another
#      repository of the owner, makes it withdraw (exit 4, yielded_to=).
#
# A leftover branch: handing a unit back, or losing a race for it, closes the
# pull request and leaves its branch on origin. Before step 4 the open looks
# at origin's branch. It is proven a leftover when no open pull request of the
# repository has it as head and a closed or merged one ends exactly at its tip;
# a take in progress always has a tip past any closed pull request's head.
# Then:
#
#   - it changes no file against the default branch (its start commit, or
#     work that was undone): it is reused. The new start commit has the old tip
#     as a parent, so the push or the ref update is a plain fast-forward,
#     refused when another take moved the branch first.
#   - it carries changes: it is never written to. With --next-name the open
#     tries <branch>-2, <branch>-3 and so on. Without it, the open goes on only
#     when the local branch already contains the leftover's commits; otherwise
#     it exits 3 with contested=<branch> and the steps to go on.
#
# Nothing is deleted, reset or forced. When two takes reach one branch,
# GitHub accepts one pull request per head, and the other take yields. A take
# that died after its branch was pushed and before its pull request opened has
# a pending/ entry: its next run goes on from the branch as it is, as long as
# it changes no file and no pull request uses it.
#
# A contested branch: origin already has it, it isn't a proven leftover and
# the record doesn't hold it,
# a push refused because it exists, held_push's behind (the branch moved
# under a fresh take), or GitHub's 422 `Reference already exists` on the ref
# creation. Nothing is forced. The issue is re-read: an open closing pull
# request of class other or cant-tell now holds it, so the open yields to it
# (exit 4, yielded_to=, with no pull request of its own to close); otherwise
# it exits 3 with contested=<branch> and a next= line that says what to run
# again and what a person checks.
#
# Usage:
#   held-open.sh --issue <owner/repo#n> --branch <branch> [--topic <topic>]
#                [--next-name] (--fleet <id> | --session <name>)
#
#   --next-name  when the branch is a leftover that carries changes, open on
#                the next free numbered name (a roadmap's or a milestone's
#                take, whose branch name carries no meaning of its own).
#
# Output and exit codes:
#   0   pr=<owner/repo#n>, url=<url>, state=held
#   2   a bad value, or a read or write that failed: one next= line
#   3   the holder isn't free, the branch is contested (contested=<branch>),
#       or several pending matches (pr= lines, no contested=): one next= line
#   4   withdrew or yielded: yielded_to=<owner/repo#m> (state=withdrawn when
#       its own pull request was closed) and one next= line
#   64  usage (one next= line)
#
# On 3 and 4 the output also carries login=keep when the fleet's login goes
# on holding the issue although this open doesn't: the pull request that holds
# it is the login's (class cant-tell), or the branch is contested and the
# login's, or nobody's yet, as when another session of the login is about to
# open. A login is assigned once however many sessions use it, so a caller
# that reads it leaves the assignment on the issue.
#
# Every next= line carries only checked values: repositories, numbers and
# branch names. No title or body is printed.
#
# Test hooks: HELD_READ_BIN and HELD_CHECK_BIN name held-read.sh and
# held-check.sh.
#
# Requires: bash 3.2+, git, gh, jq, koto.
set -uo pipefail

PROG=held-open
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh"
READ_BIN=${HELD_READ_BIN:-"$SELF_DIR/held-read.sh"}
CHECK_BIN=${HELD_CHECK_BIN:-"$SELF_DIR/held-check.sh"}

say() { printf '%s: %s\n' "$PROG" "$1" >&2; }
usage() {
    say "$1"
    echo "usage: held-open.sh --issue <owner/repo#n> --branch <branch> [--topic <topic>] [--next-name] (--fleet <id> | --session <name>)" >&2
    printf 'next=run held-open.sh --issue <owner/repo#n> --branch <branch> --fleet <id>\n'
    exit 64
}
fail() { say "$1"; printf 'next=%s\n' "$3"; exit "$2"; }

ISSUE="" BRANCH="" TOPIC="" FLEET="" SESSION="" NEXT_NAME=0 SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --issue|--branch|--topic|--fleet|--session)
            [ $# -ge 2 ] || usage "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --issue) ISSUE="$2" ;;
                --branch) BRANCH="$2" ;;
                --topic) TOPIC="$2" ;;
                --fleet) FLEET="$2" ;;
                --session) SESSION="$2" ;;
            esac
            shift 2
            ;;
        --next-name) NEXT_NAME=1; shift ;;
        *) usage "unexpected argument" ;;
    esac
done
[ -n "$ISSUE" ] && [ -n "$BRANCH" ] || usage "--issue and --branch are required"
[ -z "$FLEET" ] || [ -z "$SESSION" ] || usage "--fleet and --session name the fleet two ways; give one"

# --- 1. the values ----------------------------------------------------------

case "$ISSUE" in */*'#'*) ;; *) fail "the issue is not owner/repo#n" 2 "pass --issue as owner/repo#n" ;; esac
OWNER=${ISSUE%%/*}
REST=${ISSUE#*/}
NAME=${REST%%#*}
NUMBER=${ISSUE##*#}
hl_valid_owner "$OWNER" || fail "the issue's owner is not a GitHub owner name" 2 "pass --issue as owner/repo#n"
hl_valid_repo "$NAME" || fail "the issue's repository is not a GitHub repository name" 2 "pass --issue as owner/repo#n"
hl_valid_number "$NUMBER" || fail "the issue's number is not digits" 2 "pass --issue as owner/repo#n"
SLUG="$OWNER/$NAME"
ISSUE="$SLUG#$NUMBER"
git check-ref-format --branch "$BRANCH" >/dev/null 2>&1 \
    || fail "--branch is not a branch name git accepts" 2 "pass a work-named branch, such as feature/$NUMBER-<desc>"
[ -z "$TOPIC" ] || [[ $TOPIC =~ ^[a-z0-9][a-z0-9-]*$ ]] || fail "--topic is not a topic slug" 2 "pass --topic as a lowercase slug"

TARGET="$BRANCH"
if [ -n "$TOPIC" ]; then
    TARGET=$(held_branch_name "$TOPIC" "$BRANCH") || fail "the branch can't be mapped" 2 "pass --topic as a lowercase slug"
    TARGET=${TARGET#branch=}
fi
CHECK_OUT=$(held_branch_check "$TARGET" "$TOPIC") || {
    say "the branch name carries a session, run or fleet id"
    printf '%s\n' "$CHECK_OUT"
    exit 2
}
hl_valid_branch "$TARGET" || fail "the branch is not one the record can hold" 2 "pass a work-named branch, such as feature/$NUMBER-<desc>"

RC=0
FLEET=$(hl_resolve_fleet "$FLEET" "$SESSION") || RC=$?
[ "$RC" -eq 0 ] || fail "the fleet can't be read" 2 "pass --fleet <id> or a --session with a fleet_id"
[ -n "$FLEET" ] || fail "no fleet is named, so nothing can record the pull request" 2 "run fleet-id.sh ensure <session>, then pass --session <session>"

NEXT_RETRY="check gh auth status and the network, then run held-open.sh --issue $ISSUE --branch $TARGET again"
NEXT_RECORD="check that the session store can write the fleet's record session, then run held-open.sh --issue $ISSUE --branch $TARGET again"

T=$(mktemp -d "${TMPDIR:-/tmp}/held-open.XXXXXX") || fail "no scratch directory" 2 "check TMPDIR, then run held-open.sh again"
trap 'rm -rf "$T"' EXIT

# pr_url <n>: the pull request's URL.
pr_url() {
    gh pr view "$1" --repo "$SLUG" --json url --jq .url </dev/null
}
# read_login: the fleet's login into LOGIN, or exit 2.
read_login() {
    LOGIN=$(gh api user --jq .login </dev/null) || fail "gh api user failed" 2 "$NEXT_RETRY"
    [[ $LOGIN =~ ^[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?$ ]] || fail "gh api user returned an unusable login" 2 "$NEXT_RETRY"
}

# finish_held <n>: record, drop the pending entry, re-check, and report.
finish_held() {
    local n="$1" url rc=0 out
    hl_held_json "$SLUG" "$n" "$ISSUE" "$TARGET" held | hl_write "$FLEET" "$(hl_key_held "$OWNER" "$NAME" "$n")" \
        || fail "could not record $SLUG#$n in the fleet record" 2 "$NEXT_RECORD"
    hl_remove "$FLEET" "$(hl_key_pending "$OWNER" "$NAME" "$TARGET")" \
        || fail "could not remove the pending entry for $TARGET" 2 "$NEXT_RECORD"
    out=$(bash "$CHECK_BIN" --pr "$SLUG#$n" --fleet "$FLEET") || rc=$?
    case "$rc" in
        0)
            url=$(pr_url "$n") || fail "gh pr view $n failed" 2 "$NEXT_RETRY"
            printf 'pr=%s#%s\nurl=%s\nstate=held\n' "$SLUG" "$n" "$url"
            exit 0
            ;;
        *) printf '%s\n' "$out"; exit "$rc" ;;
    esac
}

# --- 2. a pending entry -----------------------------------------------------

# The names an open may use: the branch, then with --next-name its numbered
# successors. A pending entry on one of them is this take's, unfinished. The
# record's pending keys are listed once and the names matched here, so the
# search costs the same few koto calls however many names there are: koto
# runs this script under a time limit, and each call can take seconds.
MAX_NAMES=20
CANDIDATES="$TARGET"
if [ "$NEXT_NAME" -eq 1 ]; then
    for ((i = 2; i <= MAX_NAMES; i++)); do CANDIDATES="$CANDIDATES $TARGET-$i"; done
fi
RECOVER=""
PKEYS=$(hl_list_keys "$FLEET" "pending/$OWNER/$NAME/") || fail "the fleet record can't be read" 2 "$NEXT_RECORD"
RC=1
for c in $CANDIDATES; do
    PKEY=$(hl_key_pending "$OWNER" "$NAME" "$c") || fail "the branch is not one the record can hold" 2 "pass a work-named branch"
    grep -qxF -- "$PKEY" <<<"$PKEYS" || continue
    RC=0
    PENDING=$(hl_read "$FLEET" "$PKEY") || RC=$?
    TARGET="$c"
    break
done
# No pending entry: the key of the name the open starts on.
[ "$RC" -ne 1 ] || PKEY=$(hl_key_pending "$OWNER" "$NAME" "${CANDIDATES%% *}")
case "$RC" in
    0)
        AT=$(printf '%s' "$PENDING" | jq -r '.created_at')
        read_login
        LIST=$(gh pr list --repo "$SLUG" --head "$TARGET" --state open \
            --json number,author,createdAt,isCrossRepository,headRefName --limit 100 </dev/null) \
            || fail "gh pr list failed for $SLUG head $TARGET" 2 "$NEXT_RETRY"
        MATCH=$(printf '%s' "$LIST" | jq -r --arg l "$LOGIN" --arg at "$AT" --arg h "$TARGET" '
            if type != "array" then error("not an array") else . end
            | .[] | select(.isCrossRepository == false and .headRefName == $h
                and (.author.login // "") == $l and (.createdAt // "") >= $at and (.number | type) == "number")
            | .number' 2>/dev/null) || fail "gh pr list returned something that is not a list of pull requests" 2 "$NEXT_RETRY"
        COUNT=$(grep -c . <<<"$MATCH")
        case "$COUNT" in
            0) RECOVER=recover ;;
            1) finish_held "$MATCH" ;;
            *)
                say "several open pull requests on $SLUG head $TARGET match the pending entry"
                printf 'login=keep\n'
                while IFS= read -r m; do printf 'pr=%s#%s\n' "$SLUG" "$m"; done <<<"$MATCH"
                printf 'next=close all but one of the pull requests on %s head %s, then run held-open.sh again\n' "$SLUG" "$TARGET"
                exit 3
                ;;
        esac
        ;;
    1) ;;
    *) fail "the fleet record can't be read" 2 "$NEXT_RECORD" ;;
esac

# --- 3. the holder ----------------------------------------------------------

# read_issue: held-read.sh into READ, or exit 2.
read_issue() {
    local rc=0
    READ=$(bash "$READ_BIN" --issue "$ISSUE" --fleet "$FLEET") || rc=$?
    [ "$rc" -eq 0 ] || fail "the read of $ISSUE failed" 2 "$NEXT_RETRY"
}
# claimants: the issue's own open closing pull requests of class other or
# cant-tell, the lowest-numbered one in the issue's repository first.
claimants() {
    awk -v slug="$SLUG" '/^pr=/ && !/ via=roadmap/ && / class=(other|cant-tell) / {
        ref = $1; sub(/^pr=/, "", ref); r = ref; sub(/#.*/, "", r); m = ref; sub(/.*#/, "", m)
        printf "%d %d %s\n", (tolower(r) == tolower(slug)) ? 0 : 1, m, ref }' <<<"$READ" \
        | sort -n -k1,1 -k2,2 | awk '{ print $3 }'
}

# keep_for <owner/repo#n>: login=keep when the read classes that pull request
# as the login's own.
keep_for() {
    awk -v p="pr=$1" '$1 == p && $2 == "class=cant-tell" && $NF != "via=roadmap" { f = 1 } END { if (f) print "login=keep" }' <<<"$READ"
}

read_issue
HOLDER=$(sed -n 's/^holder=//p' <<<"$READ" | sed -n 1p)
MINE=$(awk '/^pr=/ && !/ via=roadmap/ && / class=mine / { sub(/^pr=/, "", $1); print $1; exit }' <<<"$READ")
case "$HOLDER" in
    mine)
        if [ -n "$MINE" ]; then
            hl_valid_ref "$MINE" || fail "the read named an unusable pull request" 2 "$NEXT_RETRY"
            URL=$(gh pr view "${MINE##*#}" --repo "${MINE%%#*}" --json url --jq .url </dev/null) \
                || fail "gh pr view ${MINE##*#} failed" 2 "$NEXT_RETRY"
            printf 'pr=%s\nurl=%s\nstate=held\n' "$MINE" "$URL"
            exit 0
        fi
        ;;
    free) ;;
    other|assigned-elsewhere)
        HELD_BY=$(awk '/^pr=/ && / class=(other|cant-tell) / { sub(/^pr=/, "", $1); print $1 }' <<<"$READ" | sed -n 1p)
        say "$ISSUE is not free ($HOLDER)"
        if [ -n "$HELD_BY" ]; then
            keep_for "$HELD_BY"
            printf 'next=%s holds %s; take another unit\n' "$HELD_BY" "$ISSUE"
        else
            printf 'next=another account is assigned to %s; take another unit\n' "$ISSUE"
        fi
        exit 3
        ;;
    *) fail "the read of $ISSUE printed no holder" 2 "$NEXT_RETRY" ;;
esac

# --- 4 and 5. the branch, the start commit, the push ------------------------

REPO_JSON=$(gh api "repos/$SLUG" </dev/null) || fail "gh api repos/$SLUG failed" 2 "$NEXT_RETRY"
DEF=$(printf '%s' "$REPO_JSON" | jq -r 'if type == "object" then (.default_branch // "") else "" end' 2>/dev/null)
hl_valid_branch "$DEF" || fail "the default branch of $SLUG is unusable" 2 "$NEXT_RETRY"
[ "$TARGET" != "$DEF" ] || fail "--branch names the default branch" 2 "pass a work-named branch, such as feature/$NUMBER-<desc>"
pending_key() { PKEY=$(hl_key_pending "$OWNER" "$NAME" "$TARGET") || fail "the branch is not one the record can hold" 2 "pass a work-named branch"; }
[ -n "$RECOVER" ] || pending_key
TITLE=$(gh issue view "$NUMBER" --repo "$SLUG" --json title --jq .title </dev/null) || fail "gh issue view $NUMBER failed" 2 "$NEXT_RETRY"
[ -n "$TITLE" ] || fail "$ISSUE has an empty title" 2 "give $ISSUE a title, then run held-open.sh again"
MSG="chore: start work on #$NUMBER"

# contested: the branch is someone else's. Yield to a claimant the re-read
# shows, else report the branch.
contested() {
    local win open
    hl_remove "$FLEET" "$PKEY" || fail "could not remove the pending entry for $TARGET" 2 "$NEXT_RECORD"
    read_issue
    win=$(claimants | sed -n 1p)
    if [ -n "$win" ]; then
        say "$TARGET is contested and $win holds $ISSUE"
        printf 'yielded_to=%s\n' "$win"
        keep_for "$win"
        printf 'next=%s holds %s; take another unit\n' "$win" "$ISSUE"
        exit 4
    fi
    say "origin's $TARGET is a branch this fleet doesn't hold"
    printf 'contested=%s\n' "$TARGET"
    branch_prs
    open=$(printf '%s' "$PRS" | jq -r '[.[] | select(.state == "OPEN")] | sort_by(.number) | .[0] // empty | "\(.number) \(.author.login // "")"')
    case "$(sed -n 's/^holder=//p' <<<"$READ" | sed -n 1p)" in
        assigned-elsewhere) ;;
        *)
            [ -z "$open" ] || read_login
            [ -n "$open" ] && [ "${open#* }" != "$LOGIN" ] || printf 'login=keep\n'
            ;;
    esac
    open=${open%% *}
    if [ -n "$open" ]; then
        printf "next=origin's %s is a branch this fleet can't tell is its own: the open pull request %s#%s uses it; a person checks whose it is, and the take moves to another unit\n" "$TARGET" "$SLUG" "$open"
    else
        printf "next=origin's %s is a branch this fleet can't tell is its own, and no pull request shows whose it is: another take may be opening one now, so run the take again in a few minutes; if it says this again, a person reads the branch's commits and, when nobody needs them, runs \`git push origin --delete %s\` in a checkout of %s and then the take again\n" "$TARGET" "$TARGET" "$SLUG"
    fi
    exit 3
}

# branch_prs: every pull request of the repository itself whose head is
# TARGET, into PRS.
branch_prs() {
    PRS=$(gh pr list --repo "$SLUG" --head "$TARGET" --state all \
        --json number,state,author,headRefOid,headRefName,isCrossRepository --limit 100 </dev/null) \
        || fail "gh pr list failed for $SLUG head $TARGET" 2 "$NEXT_RETRY"
    PRS=$(printf '%s' "$PRS" | jq -c --arg h "$TARGET" 'if type != "array" then error("not an array") else . end
        | map(select(.isCrossRepository == false and .headRefName == $h and (.number | type) == "number"))' 2>/dev/null) \
        || fail "gh pr list returned something that is not a list of pull requests" 2 "$NEXT_RETRY"
}

# probe: look at origin's TARGET. LEFT is its tip when it is proven a
# leftover, else empty; LEFT_PR the pull request that ended there; LEFT_WORK 1
# when it changes a file against the default branch.
probe() {
    local tip out rc=0 mb files
    LEFT="" LEFT_PR="" LEFT_WORK=0
    if [ "$LOCAL" -eq 1 ]; then
        out=$(git ls-remote origin "refs/heads/$TARGET" </dev/null) || fail "git ls-remote origin failed" 2 "$NEXT_RETRY"
        tip=$(awk 'NR == 1 { print $1 }' <<<"$out")
    else
        tip=$(gh api "repos/$SLUG/git/ref/heads/$TARGET" --jq .object.sha </dev/null 2>"$T/probe.err") || rc=$?
        if [ "$rc" -ne 0 ]; then
            grep -q 'HTTP 404' "$T/probe.err" || { cat "$T/probe.err" >&2; fail "origin's $TARGET can't be read" 2 "$NEXT_RETRY"; }
            tip=""
        fi
    fi
    [ -n "$tip" ] || return 0
    [[ $tip =~ ^[0-9a-f]{40}$ ]] || fail "the tip of $TARGET is unusable" 2 "$NEXT_RETRY"
    branch_prs
    LEFT_PR=$(printf '%s' "$PRS" | jq -r --arg t "$tip" 'if any(.[]; .state == "OPEN") then empty
        else [.[] | select(.headRefOid == $t) | .number] | max // empty end')
    if [ -z "$LEFT_PR" ]; then
        # Not proven. Only this fleet's own unfinished take goes on from it,
        # through the API; the local push reads the pending entry itself.
        [ -n "$RECOVER" ] && [ "$LOCAL" -eq 0 ] \
            && [ "$(printf '%s' "$PRS" | jq '[.[] | select(.state == "OPEN")] | length')" = 0 ] || return 0
    fi
    LEFT="$tip"
    if [ "$LOCAL" -eq 1 ]; then
        git fetch -q origin "refs/heads/$TARGET" </dev/null >&2 || fail "git fetch of $TARGET failed" 2 "$NEXT_RETRY"
        # The branch moved between the two reads: nothing is proven.
        [ "$(git rev-parse --verify -q FETCH_HEAD)" = "$tip" ] || { LEFT=""; return 0; }
        { mb=$(git merge-base "$TIP" "$tip") && git diff --quiet "$mb" "$tip"; } || LEFT_WORK=1
    else
        files=$(gh api "repos/$SLUG/compare/$TIP...$tip" --jq '.files | length' </dev/null) \
            || fail "origin's $TARGET can't be compared with $DEF" 2 "$NEXT_RETRY"
        [ "$files" = 0 ] || LEFT_WORK=1
        # Changes with no closed pull request behind them: someone's.
        [ -n "$LEFT_PR" ] || [ "$LEFT_WORK" -eq 0 ] || { LEFT="" LEFT_WORK=0; }
    fi
}

# pick_branch: settle TARGET. A name whose leftover carries changes gives way
# to the next with --next-name.
pick_branch() {
    local c
    probe
    [ "$LEFT_WORK" -eq 1 ] || return 0
    if [ -n "$RECOVER" ]; then
        # Another take used the name and ended there since: this fleet's
        # unfinished take has nothing on it.
        hl_remove "$FLEET" "$PKEY" || fail "could not remove the pending entry for $TARGET" 2 "$NEXT_RECORD"
        RECOVER=""
    fi
    [ "$NEXT_NAME" -eq 1 ] || return 0
    for c in $CANDIDATES; do
        TARGET="$c"; pending_key
        probe
        [ "$LEFT_WORK" -eq 1 ] || return 0
    done
    say "every name from $BRANCH to $TARGET is a closed pull request's branch that carries changes"
    printf 'next=a person deletes the branches of closed pull requests for %s that nobody needs, then runs the take again\n' "$ISSUE"
    exit 2
}

# leftover_work: the leftover carries changes this open doesn't have.
leftover_work() {
    say "origin's $TARGET carries the changes of $SLUG#$LEFT_PR, which is closed"
    printf 'contested=%s\n' "$TARGET"
    printf "next=origin's %s carries changes from %s#%s, which is closed; nothing was written to it. To go on from them, in a checkout of %s on the work's branch run \`git fetch origin %s\` and \`git merge FETCH_HEAD\`, then the take again. To start afresh, run the take on another branch name\n" "$TARGET" "$SLUG" "$LEFT_PR" "$SLUG" "$TARGET"
    exit 3
}

write_pending() {
    hl_pending_json "$SLUG" "$TARGET" "$ISSUE" | hl_write "$FLEET" "$PKEY" \
        || fail "could not write the pending entry for $TARGET" 2 "$NEXT_RECORD"
}

LOCAL=0
HERE_SLUG=$(gh repo view --json nameWithOwner --jq .nameWithOwner </dev/null 2>"$T/repo-view.err") || HERE_SLUG=""
if [ -n "$HERE_SLUG" ] && [ "$(printf '%s' "$HERE_SLUG" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$SLUG" | tr 'A-Z' 'a-z')" ]; then
    LOCAL=1
fi

if [ "$LOCAL" -eq 1 ]; then
    git fetch -q origin "refs/heads/$DEF" </dev/null >&2 || fail "git fetch of $DEF failed" 2 "$NEXT_RETRY"
    TIP=$(git rev-parse --verify -q "FETCH_HEAD^{commit}") || fail "the default branch tip can't be read" 2 "$NEXT_RETRY"
    pick_branch
    CUR=$(git symbolic-ref -q --short HEAD) || CUR=""
    case "$CUR" in
        "$TARGET"|session/*) SRC=HEAD ;;
        *)
            SRC="refs/heads/$TARGET"
            if ! git rev-parse --verify -q "$SRC" >/dev/null; then
                git update-ref "$SRC" "$TIP" "" || fail "could not create the local branch $TARGET" 2 "$NEXT_RETRY"
            fi
            ;;
    esac
    OLD=$(git rev-parse --verify -q "$SRC^{commit}") || fail "the branch $TARGET can't be read" 2 "$NEXT_RETRY"
    AHEAD=$(git rev-list --count "$TIP..$OLD") || fail "git rev-list failed" 2 "$NEXT_RETRY"
    PARENTS=(-p "$OLD") START=0
    [ "$AHEAD" -ne 0 ] || START=1
    if [ -n "$LEFT" ]; then
        if git merge-base --is-ancestor "$LEFT" "$OLD"; then
            # A start commit of its own, so the push claims the branch.
            [ "$LEFT" != "$OLD" ] || START=1
        else
            [ "$LEFT_WORK" -eq 0 ] || leftover_work
            # The leftover changes no file, so this branch's tree is already
            # the merge of the two.
            PARENTS=(-p "$OLD" -p "$LEFT") START=1
        fi
    fi
    if [ "$START" -eq 1 ]; then
        NEW=$(git commit-tree "$OLD^{tree}" "${PARENTS[@]}" -m "$MSG" </dev/null) || fail "git commit-tree failed" 2 "$NEXT_RETRY"
        git update-ref "$SRC" "$NEW" "$OLD" || fail "could not add the start commit to $TARGET" 2 "$NEXT_RETRY"
    fi
    write_pending
    RC=0
    held_push_from "$SRC" "$TARGET" "$SLUG" "$FLEET" "$RECOVER" "$LEFT" >"$T/push" || RC=$?
    case "$RC" in
        0) ;;
        3|5) contested ;;
        *) fail "the push of $TARGET failed" 2 "$NEXT_RETRY" ;;
    esac
else
    TIP=$(gh api "repos/$SLUG/git/ref/heads/$DEF" --jq .object.sha </dev/null) || fail "the default branch tip of $SLUG can't be read" 2 "$NEXT_RETRY"
    [[ $TIP =~ ^[0-9a-f]{40}$ ]] || fail "the default branch tip of $SLUG is unusable" 2 "$NEXT_RETRY"
    TREE=$(gh api "repos/$SLUG/git/commits/$TIP" --jq .tree.sha </dev/null) || fail "the default branch tree of $SLUG can't be read" 2 "$NEXT_RETRY"
    [[ $TREE =~ ^[0-9a-f]{40}$ ]] || fail "the default branch tree of $SLUG is unusable" 2 "$NEXT_RETRY"
    pick_branch
    [ -z "$LEFT" ] || [ "$LEFT_WORK" -eq 0 ] || leftover_work
    write_pending
    set -- -f "parents[]=$TIP"
    [ -z "$LEFT" ] || set -- "$@" -f "parents[]=$LEFT"
    NEW=$(gh api -X POST "repos/$SLUG/git/commits" -f message="$MSG" -f tree="$TREE" "$@" --jq .sha </dev/null) \
        || fail "the start commit can't be created in $SLUG" 2 "$NEXT_RETRY"
    [[ $NEW =~ ^[0-9a-f]{40}$ ]] || fail "the start commit's id is unusable" 2 "$NEXT_RETRY"
    RC=0
    if [ -n "$LEFT" ]; then
        gh api -X PATCH "repos/$SLUG/git/refs/heads/$TARGET" -f sha="$NEW" -F force=false </dev/null >"$T/ref" 2>"$T/ref.err" || RC=$?
    else
        gh api -X POST "repos/$SLUG/git/refs" -f ref="refs/heads/$TARGET" -f sha="$NEW" </dev/null >"$T/ref" 2>"$T/ref.err" || RC=$?
    fi
    if [ "$RC" -ne 0 ]; then
        if grep -Eq 'Reference already exists|not a fast forward' "$T/ref" "$T/ref.err"; then
            contested
        fi
        cat "$T/ref.err" >&2
        fail "the branch $TARGET can't be created in $SLUG" 2 "$NEXT_RETRY"
    fi
fi

# --- 6 and 7. the draft, the record, the re-check ---------------------------

printf 'Closes #%s.\n\n%s\n' "$NUMBER" "$HL_OPENING_LINE" >"$T/body"
URL=$(gh pr create --draft --repo "$SLUG" --base "$DEF" --head "$TARGET" --title "$TITLE" --body-file "$T/body" </dev/null 2>"$T/create.err") || {
    cat "$T/create.err" >&2
    # Another take opened its pull request on this branch first. Left pending,
    # the entry would make the next run record that pull request as its own.
    ! grep -q 'already exists' "$T/create.err" || contested
    fail "gh pr create failed for $SLUG head $TARGET; the pending entry stays for the next run" 2 "$NEXT_RETRY"
}
URL=$(printf '%s\n' "$URL" | grep -E '^https://[^ ]+/pull/[1-9][0-9]*$' | tail -n 1)
[ -n "$URL" ] || fail "gh pr create printed no pull request URL" 2 "$NEXT_RETRY"
finish_held "${URL##*/}"
