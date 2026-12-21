#!/usr/bin/env bash
# roadmap-issues.sh -- the GitHub issues a roadmap and its milestones are
# paired with: create them, link them, and record the pointers in the roadmap.
#
#   roadmap-issues.sh ensure  <roadmap> [--no-pr [--activating]] [--repo <owner/repo>]
#   roadmap-issues.sh check   <roadmap> [--ref <ref>]
#   roadmap-issues.sh sync    <roadmap> [--tag <TAG>] [--confirmed]
#   roadmap-issues.sh resolve <roadmap> <TAG>
#   roadmap-issues.sh publish <roadmap> <TAG> --repo <owner/repo> --title-file <file>
#                             --body-file <file> [--confirm] [--no-pr]
#   roadmap-issues.sh bind    <roadmap> <TAG> --issue <owner/repo#n> [--confirm] [--no-pr]
#
# ensure pairs an Active roadmap only. Any other roadmap is left alone: no gh
# call, no edit, exit 0, a note on stderr. --activating (with --no-pr only)
# says the roadmap is being made Active in the same change, the /roadmap
# activation, so a Draft roadmap is paired too.
#
# ensure gives the roadmap and each unfinished milestone an issue. The
# roadmap's issue lives in the roadmap's own repository (--repo, else the
# repository `gh repo view` names from the roadmap's directory): its title is
# the roadmap's `# ` heading (a leading `ROADMAP: ` removed) and its body the
# frontmatter `theme` text. A milestone is unfinished while its Status doesn't
# close (the status table's `closes`, read through state-common.sh): its
# issue lands in the roadmap's own repository, whatever its `**Issue:**` line
# holds short of a recorded `owner/repo#n` pointer; a bare `owner/repo` is
# unpaired and the new pointer replaces it. Its title is the heading's title,
# its tag left out, and its body the Outcome and then the Evidence clauses.
# Nothing else goes into either: no tool name, run id, label or comment.
#
# A milestone issue is linked as a sub-issue of the roadmap's issue. The
# pointers are recorded in the roadmap: frontmatter `issue: owner/repo#n`
# after the `status:` line, and `**Issue:** owner/repo#n` under the
# milestone, rewriting its Issue line or added after its Status line. A
# milestone whose Issue line already names an issue, and a roadmap whose
# frontmatter already does, are left alone. With --no-pr the edit is made in
# the working tree only, for a caller whose own pull request carries it (the
# activation path).
#
# Without --no-pr the pointers go into a pull request of their own (the
# coordinator's reconcile). The run first asks whether the branch
# `roadmap-issues/<slug>` (the roadmap's file name, `ROADMAP-` and `.md`
# removed) has an open pull request: one that does prints `pending <url>` and
# the run stops there, creating nothing, since its pointers count once it
# lands. Otherwise the run records the pointers in the working tree as --no-pr
# does. When nothing failed and the roadmap then differs from its committed
# copy at HEAD (this run's pointers, or an earlier failed run's), the run
# commits the roadmap as the working tree holds it onto HEAD, with a
# temporary index so the caller's index and branch are untouched, pushes that
# commit to the branch on `origin`, opens one pull request against the
# default branch, prints `pr <url>`, and puts the working-tree roadmap back to
# its committed copy. The pull request's title, body and commit message name
# the roadmap's path and no issue, so the pull request puts no
# cross-reference on any issue's timeline. A git or GitHub failure on the
# way leaves the pointers in the working tree and exits 4 naming the rerun,
# which opens the pull request from them.
#
# Before creating an issue, ensure adopts one that already exists, so a run
# never makes a second issue for something that has one. An issue the older
# populate command filed for a milestone, linked from the roadmap's
# generated `## Implementation Issues` table, is adopted when it sits in the
# roadmap's repository; one anywhere else is not, and after the milestone's
# own line `not-adopted <TAG> <owner/repo#n> -- close it by hand` names it.
# Otherwise ensure looks, among the issues (open and closed) in the roadmap's
# repository that the gh caller's own login opened, for one whose title is
# exactly the title it would create (the roadmap's title for the roadmap's
# own), leaving out any issue the roadmap already records. One match is
# adopted, two or more refuse the milestone as `ambiguous`, naming every
# candidate. An adopted issue prints `adopted <TAG|roadmap> <owner/repo#n>`,
# is recorded as a created one is, and is linked under the roadmap's issue
# unless it is already a sub-issue; its title, body and state are never
# touched.
#
# A recorded milestone issue that is nobody's sub-issue (its link failed
# after the create) is linked on the next ensure or sync when it sits in the
# roadmap issue's repository, printing `linked <owner/repo#n>`. An older
# pointer to an issue in any other repository is left unlinked, its state
# still synced.
#
# The status-to-state table holds each recorded issue to its milestone's
# status: Not started and In progress open; Done (Shipped, Closed),
# Completed and Verified closed as completed; Dropped closed as not planned.
# The roadmap's own issue is open while the frontmatter `status:` reads
# Active and closed as completed once it reads Done. One case is agreement
# although the states differ: a milestone the table keeps open whose issue a
# merged pull request closed, in any repository (the issue's last
# ClosedEvent names a merged pull request as its closer). That merge closed
# it ahead of the milestone's verdict, which is still owed.
#
# check reads every recorded issue and changes nothing. It prints
# `awaiting-verdict <TAG> <owner/repo#n>` for a merge-closed issue awaiting
# its verdict, and `disagree <TAG|roadmap> <owner/repo#n> <want> <have>` for
# an issue in another state: `open` or `closed` when the two differ in
# state, `completed`, `not-planned` or `duplicate` when both are closed for
# different reasons. An issue in agreement prints nothing. On an Active
# roadmap it prints `missing <TAG>` for an unfinished milestone with no
# pointer. With --ref it reads the roadmap as committed at that git ref.
#
# sync moves each recorded issue to the state the table gives, one way, from
# the roadmap: `gh issue close --reason` for an open issue, `gh issue reopen`
# for a closed one, and a PATCH of the state reason for an issue closed for
# the wrong reason. It prints `closed <owner/repo#n> completed|not-planned`,
# `reopened <owner/repo#n>` or `unchanged <owner/repo#n>`. With --tag it
# syncs that milestone's issue only (matched by state-common.sh's tag key);
# without, every milestone issue and the roadmap's own. A merge-closed issue
# of a milestone the table keeps open is left closed, unless --confirmed
# says the milestone's verdict has landed since (roadmap-status.sh --confirm
# passes it): a milestone still open after a confirmed verdict had a
# changes-needed verdict or a reopen, and its issue reopens. An issue outside
# the repository of the roadmap's own issue (frontmatter `issue:`, compared
# case-insensitively) is left as it is, with no read and no write: sync prints
# `left <owner/repo#n> -- outside <owner/repo>`. check still reads and reports
# it. A roadmap with no frontmatter issue names no repository, so nothing is
# left.
#
# resolve prints a milestone's recorded issue, or exits 3 when it has none.
#
# publish and bind move one milestone's issue out of the roadmap's
# repository into a work repository: publish creates an issue there with
# exactly the caller's title and body (no label, nothing added), bind names an
# open issue that already exists there and writes nothing in that repository.
# Each reads first, stopping at the first refusal (`refused <TAG> <reason> --
# <detail>`, exit 2, nothing written): the roadmap is Active and records its
# own issue, and the milestone records one; the roadmap's issue is assigned
# to the caller alone (`gh api user`); the work repository exists, isn't
# archived, has issues on and isn't the roadmap's own (canonical names,
# compared case-insensitively), and for publish isn't private under a public
# roadmap repository; the record isn't already outside the roadmap's
# repository. Then the original's comments: the caller's own `Tracked in
# <work repo>#<n>.`, naming that run's open issue, resumes an earlier run at
# the close and the record. Otherwise the milestone's claim
# (scripts/unit-claim.sh read --parent <roadmap issue>, SHIRABE_HELD_PR=off;
# UNIT_CLAIM_BIN stands in for it) must read free, or own through the
# caller's roadmap, with no open pull request; for publish the title and body
# must not name the roadmap repository's owner/name, its name as a whole word
# (bounded by the text's ends or a character other than a letter, digit, -, _
# or .), or a word ending in .md, and the caller must have no open issue in
# the work repository with the same trimmed title; for bind the target must
# be an open issue, not a pull request, that no other milestone records.
#
# Without --confirm it prints `preview` lines and writes nothing. With it,
# publish creates the issue (`published <TAG> <issue>`) and bind prints
# `bound <TAG> <issue>`; both then comment exactly `Tracked in <issue>.` on
# the original (`commented`), close it as not planned (`closed <original>
# not-planned`) and record the new issue on the milestone's Issue line
# (`recorded`), through the pointer pull request unless --no-pr. Nothing is
# linked as a sub-issue. A failed write prints `failed <operation> <issue>
# -- done: <writes that ran>; <how to finish>` and exits 4; the re-run picks
# up from the comment, except after a failed comment, where it refuses at
# the duplicate check until a person comments by hand or closes the stray
# issue.
#
# sync is the repair: it moves states and relinks, and never creates, adopts,
# or edits a title or body.
#
# Output, one line per item: `created <TAG|roadmap> <owner/repo#n>`,
# `adopted <TAG|roadmap> <owner/repo#n>`, `not-adopted <TAG> <owner/repo#n>
# -- close it by hand`, `linked <TAG> <owner/repo#n>` (a link at creation or
# adoption), `linked <owner/repo#n>` (a link repaired), `unchanged
# <owner/repo#n>`, `recorded <path>`, `pr <url>`, `pending <url>`, `refused
# <TAG|roadmap> ambiguous -- <edit>`, `awaiting-verdict <TAG>
# <owner/repo#n>`, `disagree <TAG|roadmap> <owner/repo#n> <want> <have>`,
# `published <TAG> <owner/repo#n>`, `bound <TAG> <owner/repo#n>`, `commented
# <owner/repo#n>`, `preview ...`,
# `missing <TAG>`, `closed <owner/repo#n> completed|not-planned`, `reopened
# <owner/repo#n>`, `left <owner/repo#n> -- outside <owner/repo>` and `failed <operation> <detail> -- <command>`.
#
# Exit codes: 0 all done (for check, agreement); 1 check found disagreement
# (a disagree or missing line); 2 a refusal on at least one milestone, the
# others done; 3 resolve found no pointer; 4 a GitHub or git failure, the
# work done so far recorded; 64 usage.
#
# Requires: bash 3.2+, jq, awk, gh, and git (the pointer pull request).
set -uo pipefail

PROG=roadmap-issues.sh
RI_DIR=$(cd "$(dirname "$0")" && pwd)

usage() {
    echo "usage: $PROG ensure <roadmap> [--no-pr [--activating]] [--repo <owner/repo>]" >&2
    echo "       $PROG check <roadmap> [--ref <ref>]" >&2
    echo "       $PROG sync <roadmap> [--tag <TAG>] [--confirmed]" >&2
    echo "       $PROG resolve <roadmap> <TAG>" >&2
    echo "       $PROG publish <roadmap> <TAG> --repo <owner/repo> --title-file <file> --body-file <file> [--confirm] [--no-pr]" >&2
    echo "       $PROG bind <roadmap> <TAG> --issue <owner/repo#n> [--confirm] [--no-pr]" >&2
    exit 64
}

[ $# -ge 2 ] || usage
CMD=$1 ROADMAP_FILE=$2
shift 2
NO_PR=0 ARG_REPO= TAG= REF= CONFIRMED=0 ACTIVATING=0 CONFIRM=0 TITLE_FILE= BODY_FILE= BIND_ISSUE=
case "$CMD" in
    ensure)
        while [ $# -gt 0 ]; do
            case "$1" in
                --no-pr) NO_PR=1; shift ;;
                --activating) ACTIVATING=1; shift ;;
                --repo) [ $# -ge 2 ] || usage; ARG_REPO=$2; shift 2 ;;
                *) usage ;;
            esac
        done
        # A Draft roadmap's pointers ride in its activation pull request,
        # never in a pointer pull request of their own.
        [ "$ACTIVATING" = 0 ] || [ "$NO_PR" = 1 ] || usage
        ;;
    check)
        while [ $# -gt 0 ]; do
            case "$1" in
                --ref) [ $# -ge 2 ] && [ -n "$2" ] || usage; REF=$2; shift 2 ;;
                *) usage ;;
            esac
        done
        ;;
    sync)
        while [ $# -gt 0 ]; do
            case "$1" in
                --tag) [ $# -ge 2 ] && [ -n "$2" ] || usage; TAG=$2; shift 2 ;;
                --confirmed) CONFIRMED=1; shift ;;
                *) usage ;;
            esac
        done
        ;;
    resolve) [ $# -eq 1 ] || usage; TAG=$1 ;;
    publish|bind)
        [ $# -ge 1 ] && [ -n "$1" ] || usage
        TAG=$1; shift
        while [ $# -gt 0 ]; do
            case "$CMD:$1" in
                *:--confirm) CONFIRM=1; shift ;;
                *:--no-pr) NO_PR=1; shift ;;
                publish:--repo) [ $# -ge 2 ] || usage; ARG_REPO=$2; shift 2 ;;
                publish:--title-file) [ $# -ge 2 ] || usage; TITLE_FILE=$2; shift 2 ;;
                publish:--body-file) [ $# -ge 2 ] || usage; BODY_FILE=$2; shift 2 ;;
                bind:--issue) [ $# -ge 2 ] || usage; BIND_ISSUE=$2; shift 2 ;;
                *) usage ;;
            esac
        done
        if [ "$CMD" = publish ]; then
            [ -n "$ARG_REPO" ] && [ -n "$TITLE_FILE" ] && [ -n "$BODY_FILE" ] || usage
        else
            [ -n "$BIND_ISSUE" ] || usage
        fi
        ;;
    *) usage ;;
esac
[ -n "$REF" ] || [ -f "$ROADMAP_FILE" ] || { echo "$PROG: no roadmap at $ROADMAP_FILE" >&2; exit 64; }

# shellcheck source=skills/roadmap/scripts/roadmap-issues-lib.sh
. "$RI_DIR/roadmap-issues-lib.sh"

T=$(mktemp -d "${TMPDIR:-/tmp}/roadmap-issues.XXXXXX") || { echo "$PROG: cannot make a temporary directory" >&2; exit 4; }
trap 'rm -rf "$T"' EXIT

# check --ref reads the roadmap as committed at the ref.
ROADMAP_ARG=$ROADMAP_FILE
if [ -n "$REF" ]; then
    git -C "$(dirname "$ROADMAP_FILE")" show "$REF:./$(basename "$ROADMAP_FILE")" > "$T/at-ref.md" 2> /dev/null \
        || { echo "failed read $ROADMAP_FILE@$REF -- git show $REF:$ROADMAP_FILE"; exit 4; }
    ROADMAP_FILE="$T/at-ref.md"
fi

ri_milestones "$ROADMAP_FILE" > "$T/ms.json" 2> "$T/ms.err" \
    || { echo "$PROG: cannot read the milestones of $ROADMAP_ARG: $(lib_scrub < "$T/ms.err")" >&2; exit 2; }

if [ "$CMD" = resolve ]; then
    v=$(jq -r --arg t "$TAG" "$JQ_TAG_KEY"'[.[] | select((.tag | tag_key) == ($t | tag_key)) | .issue][0] // ""' "$T/ms.json")
    ri_pointer_ok "$v" || exit 3
    printf '%s\n' "$v"
    exit 0
fi

# create <repo> <title> <body-file>: create the issue and print its pointer.
create() {
    local url
    url=$(gh issue create --repo "$1" --title "$2" --body-file "$3" 2> "$T/create.err" < /dev/null) || return 1
    ri_issue_from_url "$(printf '%s' "$url" | tail -n 1)"
}

# link <parent owner/repo#n> <child owner/repo#n>: make the child a sub-issue
# of the parent. The REST call takes the child's id, read first.
link() {
    local id cr=${2%%#*} cn=${2##*#} pr=${1%%#*} pn=${1##*#}
    id=$(gh api "repos/$cr/issues/$cn" --jq .id 2> "$T/link.err" < /dev/null) || return 1
    [[ $id =~ ^[1-9][0-9]*$ ]] || return 1
    gh api --method POST "repos/$pr/issues/$pn/sub_issues" -F "sub_issue_id=$id" > /dev/null 2> "$T/link.err" < /dev/null
}

# link_repair <owner/repo#n>: after ri_issue_read, link a recorded issue that
# is nobody's sub-issue to the roadmap's issue (PARENT), when it sits in the
# roadmap issue's repository. An older pointer elsewhere is left unlinked.
# Returns 0 having linked it and printed `linked <issue>`; 1 with nothing to
# do; 2 when the link failed, the failure printed and FAILED set.
link_repair() {
    [ -n "$PARENT" ] && [ -z "$RI_PARENT" ] || return 1
    [ "${1%%#*}" = "${PARENT%%#*}" ] || return 1
    if link "$PARENT" "$1"; then
        echo "linked $1"
        return 0
    fi
    echo "failed link $1 -- gh api --method POST repos/${PARENT%%#*}/issues/${PARENT##*#}/sub_issues -F sub_issue_id=<id of $1>"
    FAILED=1
    return 2
}

# apply_edits: apply $T/edits to the roadmap in the working tree, printing
# `recorded <path>`; nothing to do when there are none. A failure prints the
# rerun and exits 4.
apply_edits() {
    [ -s "$T/edits" ] || return 0
    awk -v edits="$T/edits" '
        BEGIN {
            while ((getline e < edits) > 0) {
                split(e, f, "\t")
                if (f[1] == "fm") fm = fm f[2] "\n"
                else if (f[1] == "set") set[f[2]] = f[3]
                else add[f[2]] = add[f[2]] f[3] "\n"
            }
        }
        # The frontmatter line goes after `status:`, or before the closing
        # fence of a frontmatter that has none.
        {
            line = $0
            if (NR in set) line = set[NR]
            if (infm && $0 == "---") { infm = 0; printf "%s", fm; fm = "" }
            print line
            if (NR == 1 && $0 == "---") infm = 1
            if (infm && fm != "" && index($0, "status:") == 1) { printf "%s", fm; fm = "" }
            if (NR in add) printf "%s", add[NR]
        }' "$ROADMAP_FILE" > "$T/roadmap.new" \
        && cat "$T/roadmap.new" > "$ROADMAP_FILE" \
        || { echo "failed record $ROADMAP_FILE -- $RERUN"; exit 4; }
    echo "recorded $ROADMAP_FILE"
}

# pointer_branch: set BRANCH to the pointer pull request's branch,
# roadmap-issues/<slug>.
pointer_branch() {
    SLUG=$(basename "$ROADMAP_FILE" .md)
    SLUG=$(printf '%s' "${SLUG#ROADMAP-}" | tr -c 'A-Za-z0-9._-' '-')
    BRANCH="roadmap-issues/$SLUG"
}

# pointer_pending: print `pending <url>` and return 0 when the pointer
# branch already has an open pull request in ROADMAP_REPO; return 1 when it
# has none. A failed read prints the rerun and exits 4.
pointer_pending() {
    local open
    open=$(gh pr list --repo "$ROADMAP_REPO" --head "$BRANCH" --state open --json url --jq '.[0].url // empty' 2> "$T/pr.err" < /dev/null) \
        || { echo "failed pr-list $BRANCH -- $RERUN"; exit 4; }
    [ -n "$open" ] || return 1
    echo "pending $(printf '%s' "$open" | tail -n 1)"
    return 0
}

# pointer_pr: without --no-pr, the roadmap as the working tree holds it,
# committed onto HEAD and proposed against the default branch, when it
# differs from its committed copy.
pointer_pr() {
    [ "$NO_PR" != 1 ] || return 0
    local RD TOP REL BLOB DEFAULT TITLE MODE TREE COMMIT URL
    RD=$(cd "$(dirname "$ROADMAP_FILE")" && pwd)
    gitf() { git -C "$TOP" "$@" 2>> "$T/git.err" < /dev/null; }
    pr_fail() { echo "failed $1 $ROADMAP_FILE -- $RERUN"; exit 4; }
    TOP=$(git -C "$RD" rev-parse --show-toplevel 2> "$T/git.err" < /dev/null) || pr_fail git
    REL=$(git -C "$RD" rev-parse --show-prefix 2>> "$T/git.err" < /dev/null)$(basename "$ROADMAP_FILE") || pr_fail git
    BLOB=$(gitf hash-object -w -- "$REL") || pr_fail git
    [ "$BLOB" != "$(gitf rev-parse -q --verify "HEAD:$REL")" ] || return 0
    DEFAULT=$(gh repo view "$ROADMAP_REPO" --json defaultBranchRef --jq .defaultBranchRef.name 2> "$T/pr.err" < /dev/null) \
        && [ -n "$DEFAULT" ] || pr_fail default-branch
    TITLE="Record the issue pointers of $REL"
    printf '%s\n' "Records the GitHub issues this roadmap and its milestones are paired with, as pointers in $REL." \
        "The pointers count once this pull request is on $DEFAULT." > "$T/pr.body"
    export GIT_INDEX_FILE="$T/index"
    gitf read-tree HEAD || pr_fail commit
    MODE=$(gitf ls-files -s -- "$REL" | awk '{ print $1; exit }')
    gitf update-index --add --cacheinfo "${MODE:-100644},$BLOB,$REL" || pr_fail commit
    TREE=$(gitf write-tree) || pr_fail commit
    unset GIT_INDEX_FILE
    COMMIT=$(gitf commit-tree "$TREE" -p HEAD -m "docs(roadmap): $TITLE" -F "$T/pr.body") || pr_fail commit
    gitf push --force origin "$COMMIT:refs/heads/$BRANCH" > /dev/null || pr_fail push
    URL=$(gh pr create --repo "$ROADMAP_REPO" --base "$DEFAULT" --head "$BRANCH" --title "$TITLE" --body-file "$T/pr.body" 2> "$T/pr.err" < /dev/null) \
        && [ -n "$URL" ] || pr_fail pr-create
    echo "pr $(printf '%s' "$URL" | tail -n 1)"
    # The pointers now live on the branch; the working tree goes back to
    # the committed copy, since they count once they read on $DEFAULT.
    gitf cat-file blob "HEAD:$REL" > "$T/committed.md" && cat "$T/committed.md" > "$ROADMAP_FILE"
}

# publish and bind: move one milestone's issue to a work repository, by
# creating it there (publish) or naming an issue that already exists there
# (bind). Every read runs before any write, stopping at the first refusal.
if [ "$CMD" = publish ] || [ "$CMD" = bind ]; then
    RERUN="$PROG $CMD $ROADMAP_ARG $TAG"
    case "$TAG" in *' '*) RERUN="$PROG $CMD $ROADMAP_ARG \"$TAG\"" ;; esac
    if [ "$CMD" = publish ]; then
        RERUN="$RERUN --repo $ARG_REPO --title-file $TITLE_FILE --body-file $BODY_FILE"
    else
        RERUN="$RERUN --issue $BIND_ISSUE"
    fi
    [ "$NO_PR" = 0 ] || RERUN="$RERUN --no-pr"
    RERUN="$RERUN --confirm"
    refuse() { echo "refused $TAG $*"; exit 2; }
    lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

    # 1. The arguments.
    [ "$(ri_fm_scalar "$ROADMAP_FILE" status)" = Active ] || refuse "not-active -- $ROADMAP_ARG is not Active"
    PARENT=$(ri_fm_scalar "$ROADMAP_FILE" issue)
    ri_pointer_ok "$PARENT" || refuse "no-roadmap-issue -- $ROADMAP_ARG records no issue: in its frontmatter"
    ROADMAP_REPO=${PARENT%%#*}
    jq -c --arg t "$TAG" "$JQ_TAG_KEY"'[.[] | select((.tag | tag_key) == ($t | tag_key))]' "$T/ms.json" > "$T/sel.json"
    [ "$(jq length "$T/sel.json")" = 1 ] || { echo "$PROG: $ROADMAP_ARG has no milestone $TAG" >&2; exit 64; }
    jq -c '.[0]' "$T/sel.json" > "$T/m.json"
    TAGV=$(jq -r .tag "$T/m.json")
    ORIG=$(jq -r .issue "$T/m.json")
    IL=$(jq -r .issue_line "$T/m.json")
    ri_pointer_ok "$ORIG" && [ "$IL" -gt 0 ] || refuse "no-issue -- $TAGV records no issue; run $PROG ensure first"
    if [ "$CMD" = publish ]; then
        ri_repo_ok "$ARG_REPO" || { echo "$PROG: --repo $ARG_REPO is not an owner/repo" >&2; exit 64; }
        [ -s "$TITLE_FILE" ] && [ -s "$BODY_FILE" ] || { echo "$PROG: the title and body files must exist and not be empty" >&2; exit 64; }
        NEW_TITLE=$(cat "$TITLE_FILE")
        case "$NEW_TITLE" in *$'\n'*) echo "$PROG: the title must be one line" >&2; exit 64 ;; esac
        WREPO_ARG=$ARG_REPO
    else
        ri_pointer_ok "$BIND_ISSUE" || { echo "$PROG: --issue $BIND_ISSUE is not owner/repo#n" >&2; exit 64; }
        WREPO_ARG=${BIND_ISSUE%%#*}
    fi

    # 2. The holder: exactly the caller is assigned to the roadmap's issue.
    ri_login || { echo "failed login -- $RERUN"; exit 4; }
    if ! HOLD=$(gh issue view "${PARENT##*#}" --repo "$ROADMAP_REPO" --json assignees --jq '[.assignees[].login] | join(" ")' 2> "$T/hold.err" < /dev/null); then
        grep -qiE 'could not resolve|not found' "$T/hold.err" && refuse "no-roadmap-issue -- GitHub returns no issue $PARENT"
        echo "failed read $PARENT -- $RERUN"; exit 4
    fi
    [ -n "$HOLD" ] || refuse "unheld -- nobody holds the roadmap: $PARENT has no assignee"
    OTHERS=$(printf '%s\n' $HOLD | grep -vxF "$RI_LOGIN" | tr '\n' ' ' | sed 's/ $//')
    [ -z "$OTHERS" ] || refuse "held -- $PARENT is assigned to $(printf '@%s ' $OTHERS | sed 's/ $//'); only its sole assignee publishes or binds"

    # 3. The work repository, and the roadmap's, read the same way.
    repo_read() { gh repo view "$1" --json nameWithOwner,visibility,hasIssuesEnabled,isArchived 2> "$T/repo.err" < /dev/null; }
    RR=$(repo_read "$ROADMAP_REPO") || { echo "failed repository $ROADMAP_REPO -- $RERUN"; exit 4; }
    if ! WR=$(repo_read "$WREPO_ARG"); then
        grep -qiE 'not found|could not resolve' "$T/repo.err" && refuse "no-repository -- GitHub returns no repository $WREPO_ARG"
        echo "failed repository $WREPO_ARG -- $RERUN"; exit 4
    fi
    RNAME=$(printf '%s' "$RR" | jq -r '.nameWithOwner // empty')
    WREPO=$(printf '%s' "$WR" | jq -r '.nameWithOwner // empty')
    WVIS=$(printf '%s' "$WR" | jq -r '.visibility // empty' | tr '[:upper:]' '[:lower:]')
    RVIS=$(printf '%s' "$RR" | jq -r '.visibility // empty' | tr '[:upper:]' '[:lower:]')
    [ -n "$RNAME" ] && [ -n "$WREPO" ] || { echo "failed repository $WREPO_ARG -- $RERUN"; exit 4; }
    [ "$(printf '%s' "$WR" | jq -r .isArchived)" != true ] || refuse "archived -- $WREPO is archived"
    [ "$(printf '%s' "$WR" | jq -r .hasIssuesEnabled)" = true ] || refuse "no-issues -- $WREPO has issues turned off"
    [ "$(lc "$WREPO")" != "$(lc "$RNAME")" ] || refuse "same-repository -- $WREPO is the roadmap's own repository"
    if [ "$CMD" = publish ] && [ "$WVIS" = private ] && [ "$RVIS" = public ]; then
        refuse "private -- $WREPO is private and the roadmap's repository $RNAME is public"
    fi
    if [ "$CMD" = bind ]; then
        BIND_ISSUE="$WREPO#${BIND_ISSUE##*#}"
    fi

    # 4. Earlier runs. A record already outside the roadmap's repository
    # refuses; the caller's own Tracked in comment on the original resumes.
    [ "$(lc "${ORIG%%#*}")" = "$(lc "$RNAME")" ] || refuse "recorded -- $TAGV already records $ORIG"
    ON=${ORIG##*#}
    if ! OV=$(gh issue view "$ON" --repo "$ROADMAP_REPO" --json state,comments 2> "$T/orig.err" < /dev/null); then
        grep -qiE 'could not resolve|not found' "$T/orig.err" && refuse "no-issue -- GitHub returns no issue $ORIG"
        echo "failed read $ORIG -- $RERUN"; exit 4
    fi
    OSTATE=$(printf '%s' "$OV" | jq -r .state)
    TRACKED=$(printf '%s' "$OV" | jq -r --arg me "$RI_LOGIN" --arg w "$WREPO" '
        [.comments[] | select(.author.login == $me) | .body | sub("\\s+$"; "")
         | select(test("^Tracked in [^ ]+#[1-9][0-9]*\\.$"))
         | sub("^Tracked in "; "") | sub("\\.$"; "")
         | select((split("#")[0] | ascii_downcase) == ($w | ascii_downcase))
         | $w + "#" + split("#")[1]] | last // empty')
    # issue_view <owner/repo#n>: the issue's number, title, state, url and
    # author, or a refusal for none.
    issue_view() {
        gh issue view "${1##*#}" --repo "${1%%#*}" --json number,title,state,url,author 2> "$T/iv.err" < /dev/null
    }
    trim() { printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'; }
    RESUME=
    if [ -n "$TRACKED" ]; then
        if ! TV=$(issue_view "$TRACKED"); then
            refuse "tracked -- $ORIG names $TRACKED, which GitHub does not return; remove that comment or fix it, then re-run"
        fi
        ok=1
        [ "$(printf '%s' "$TV" | jq -r .state)" = OPEN ] || ok=0
        case "$(printf '%s' "$TV" | jq -r .url)" in */pull/*) ok=0 ;; esac
        if [ "$CMD" = publish ]; then
            [ "$(printf '%s' "$TV" | jq -r .author.login)" = "$RI_LOGIN" ] || ok=0
            [ "$(trim "$(printf '%s' "$TV" | jq -r .title)")" = "$(trim "$NEW_TITLE")" ] || ok=0
        else
            [ "$(lc "$TRACKED")" = "$(lc "$BIND_ISSUE")" ] || ok=0
        fi
        [ "$ok" = 1 ] || refuse "tracked -- $ORIG already names $TRACKED, which is not this $CMD's open issue; a person decides"
        RESUME=$TRACKED
    fi

    if [ -z "$RESUME" ]; then
        # 5. The claim, read with the one-login setting off.
        UC=${UNIT_CLAIM_BIN:-"$RI_DIR/../../../scripts/unit-claim.sh"}
        SHIRABE_HELD_PR=off bash "$UC" read --issue "$ORIG" --parent "$PARENT" > "$T/claim" 2> "$T/claim.err" < /dev/null
        crc=$?
        cl() { sed -n "s/^$1=//p" "$T/claim" | sed -n 1p; }
        CLAIM=$(cl claim) VIA=$(cl via) PROPEN=$(cl pr_open) CHOLD=$(cl holders)
        # Exit 14 is allowed on purpose: publish and bind never assign the
        # original, which stays in the roadmap's repository, so an account
        # that can't assign there loses nothing here.
        case "$crc:$CLAIM:$VIA:$PROPEN" in
            0:free:*:false|0:own:roadmap:false|14:free:*:false|14:own:roadmap:false) ;;
            2:*|64:*) refuse "unreadable -- the claim of $ORIG could not be read: $(cl reason)" ;;
            *:done:*) refuse "done -- $ORIG is closed or merged" ;;
            *:contested:*) refuse "contested -- $ORIG is contested by $(printf '@%s ' $(printf '%s' "$CHOLD" | tr ',' ' ') | sed 's/ $//')" ;;
            *)
                if [ "$VIA" = pr ] || [ "$PROPEN" = true ]; then
                    refuse "taken -- $ORIG has an open pull request: $(cl next)"
                fi
                # Assigned to the caller: the read may list no holder for it.
                [ "$CLAIM" != own ] || refuse "taken -- $ORIG is assigned to @$RI_LOGIN"
                refuse "taken -- $ORIG is assigned to $(printf '@%s ' $(printf '%s' "$CHOLD" | tr ',' ' ') | sed 's/ $//')" ;;
        esac

        if [ "$CMD" = publish ]; then
            # 6. The text names nothing of the roadmap's repository.
            ROWNER=${RNAME%%/*} RREPO=${RNAME#*/}
            esc() { printf '%s' "$1" | sed 's/[].[\*^$+?(){}|]/\\&/g'; }
            B='[^A-Za-z0-9._-]'
            # The name's end: a character no name holds, or a full stop that
            # ends the sentence rather than joining a suffix (widgets.io).
            E="($B|\\.[^A-Za-z0-9_-])"
            for part in title body; do
                if [ "$part" = title ]; then f=$TITLE_FILE; else f=$BODY_FILE; fi
                # Each match is read whole and cut to its first line, so no
                # reader stops early on a pipe.
                flat=" $(tr '\n' ' ' < "$f") "
                hit=$(grep -oiE -- "$(esc "$ROWNER")/$(esc "$RREPO")" <<< "$flat"); hit=${hit%%$'\n'*}
                [ -z "$hit" ] || refuse "text -- the $part names the roadmap's repository: \"$hit\""
                hit=$(grep -oiE -- "$B$(esc "$RREPO")$E" <<< "$flat"); hit=${hit%%$'\n'*}
                hit=$(sed -E "s/^$B//; s/$E\$//" <<< "$hit")
                [ -z "$hit" ] || refuse "text -- the $part names the roadmap's repository: \"$hit\""
                hit=$(grep -oiE -- '[^[:space:]]*\.md[^A-Za-z0-9_-]' <<< "$flat"); hit=${hit%%$'\n'*}
                hit=$(sed -E 's/[^A-Za-z0-9_-]$//' <<< "$hit")
                [ -z "$hit" ] || refuse "text -- the $part names a document: \"$hit\""
            done
            # 7. A duplicate: an open issue of the caller's with the title.
            DUP=$(gh issue list --repo "$WREPO" --author "$RI_LOGIN" --state open --limit 1000 --json number,title,author,state 2> "$T/dup.err" < /dev/null \
                | jq -r --arg me "$RI_LOGIN" --arg t "$(trim "$NEW_TITLE")" '
                    [.[] | select(.state == "OPEN" and .author.login == $me and ((.title | sub("^\\s+"; "") | sub("\\s+$"; "")) == $t)) | .number][0] // empty') \
                || { echo "failed issue-list $WREPO -- $RERUN"; exit 4; }
            [ -z "$DUP" ] || refuse "duplicate -- $WREPO#$DUP is open with this title; if it is this milestone's, comment Tracked in $WREPO#$DUP. on $ORIG and re-run, else close it"
        else
            # 8. The target: an open issue no other milestone records.
            TV=$(issue_view "$BIND_ISSUE") || refuse "target -- GitHub returns no issue $BIND_ISSUE"
            case "$(printf '%s' "$TV" | jq -r .url)" in */pull/*) refuse "target -- $BIND_ISSUE is a pull request" ;; esac
            [ "$(printf '%s' "$TV" | jq -r .state)" = OPEN ] || refuse "target -- $BIND_ISSUE is closed"
            OTHER=$(jq -r --arg t "$TAGV" --arg b "$(lc "$BIND_ISSUE")" "$JQ_TAG_KEY"'
                [.[] | select((.tag | tag_key) != ($t | tag_key) and ((.issue // "") | ascii_downcase) == $b) | .tag][0] // empty' "$T/ms.json")
            [ -z "$OTHER" ] || refuse "target -- $BIND_ISSUE is already $OTHER's issue"
            BIND_TITLE=$(printf '%s' "$TV" | jq -r .title)
        fi
    fi

    if [ "$CONFIRM" != 1 ]; then
        echo "preview repository $WREPO $WVIS"
        if [ -n "$RESUME" ]; then
            echo "preview resume $RESUME"
        elif [ "$CMD" = publish ]; then
            echo "preview title $NEW_TITLE"
            while IFS= read -r l || [ -n "$l" ]; do echo "preview body $l"; done < "$BODY_FILE"
        else
            echo "preview issue $BIND_ISSUE $BIND_TITLE"
        fi
        echo "preview then -- comment Tracked in <issue>. on $ORIG, close it as not planned, record the issue on $TAGV"
        exit 0
    fi

    if [ "$NO_PR" != 1 ]; then
        pointer_branch
        ! pointer_pending || exit 0
    fi
    # The writes: publish's create, then the comment, the close and the record.
    DONE=
    stop() { echo "failed $1 $NEWI -- done:${DONE:- nothing}; $2"; exit 4; }
    if [ -n "$RESUME" ]; then
        NEWI=$RESUME
    elif [ "$CMD" = publish ]; then
        NEWI=$(create "$WREPO" "$NEW_TITLE" "$BODY_FILE") && [ -n "$NEWI" ] \
            || { echo "failed create $WREPO -- nothing written; $RERUN"; exit 4; }
        echo "published $TAGV $NEWI"
        DONE="$DONE create"
    else
        NEWI=$BIND_ISSUE
        echo "bound $TAGV $NEWI"
    fi
    if [ -z "$RESUME" ]; then
        printf 'Tracked in %s.\n' "$NEWI" > "$T/tracked"
        gh issue comment "$ON" --repo "$ROADMAP_REPO" --body-file "$T/tracked" > /dev/null 2> "$T/comment.err" < /dev/null \
            || stop comment "comment Tracked in $NEWI. on $ORIG by hand and re-run, or close $NEWI and re-run"
        echo "commented $ORIG"
        DONE="$DONE comment"
    fi
    if [ "$OSTATE" != CLOSED ] || [ -z "$RESUME" ]; then
        gh issue close "$ON" --repo "$ROADMAP_REPO" --reason "not planned" > /dev/null 2> "$T/close.err" < /dev/null \
            || stop close "re-run: $RERUN"
        echo "closed $ORIG not-planned"
        DONE="$DONE close"
    fi
    : > "$T/edits"
    printf 'set\t%s\t**Issue:** %s\n' "$IL" "$NEWI" >> "$T/edits"
    # A record failure names the issue and what ran; the re-run resumes it.
    RERUN="$NEWI, done:$DONE; re-run: $RERUN"
    apply_edits
    pointer_pr
    exit 0
fi

if [ "$CMD" = check ] || [ "$CMD" = sync ]; then
    if [ "$CMD" = check ]; then
        RERUN="$PROG check $ROADMAP_ARG${REF:+ --ref $REF}"
    else
        RERUN="$PROG sync $ROADMAP_ARG"
        case "$TAG" in *' '*) RERUN="$RERUN --tag \"$TAG\"" ;; ?*) RERUN="$RERUN --tag $TAG" ;; esac
        [ "$CONFIRMED" = 0 ] || RERUN="$RERUN --confirmed"
    fi
    FAILED=0 DISAGREE=0
    PARENT=$(ri_fm_scalar "$ROADMAP_FILE" issue)
    if [ -n "$PARENT" ]; then
        ri_pointer_ok "$PARENT" || { echo "$PROG: the frontmatter issue: $PARENT is not owner/repo#n" >&2; exit 2; }
    fi

    # one <TAG|roadmap> <owner/repo#n> <want>: check or sync one issue.
    one() {
        local label=$1 iss=$2 want=$3 w h r=${2%%#*} n=${2##*#}
        # An issue outside the roadmap issue's repository is that
        # repository's: sync writes nothing to it.
        if [ "$CMD" = sync ] && [ -n "$PARENT" ] \
            && [ "$(printf '%s' "$r" | tr '[:upper:]' '[:lower:]')" != "$(printf '%s' "${PARENT%%#*}" | tr '[:upper:]' '[:lower:]')" ]; then
            echo "left $iss -- outside ${PARENT%%#*}"
            return
        fi
        if ! ri_issue_read "$iss"; then
            echo "failed read $iss -- $RERUN"
            FAILED=1; return
        fi
        if [ "$CMD" = sync ] && [ "$label" != roadmap ]; then
            link_repair "$iss"
            [ $? = 2 ] && return
        fi
        # The merge of the work of a milestone still open on the roadmap
        # closed it: its verdict is owed, unless --confirmed says it landed.
        if [ "$want" = open ] && [ "$RI_STATE" = closed ] && [ "$RI_MERGED" = true ] \
            && [ "$label" != roadmap ] && [ "$CONFIRMED" = 0 ]; then
            if [ "$CMD" = check ]; then echo "awaiting-verdict $label $iss"; else echo "unchanged $iss"; fi
            return
        fi
        if [ "$want" = "$RI_HAVE" ]; then
            [ "$CMD" = check ] || echo "unchanged $iss"
            return
        fi
        if [ "$CMD" = check ]; then
            if [ "$want" = open ] || [ "$RI_STATE" = open ]; then
                w=closed h=closed
                [ "$want" = open ] && w=open
                [ "$RI_STATE" = open ] && h=open
            else
                w=$want h=$RI_HAVE
            fi
            echo "disagree $label $iss $w $h"
            DISAGREE=1
            return
        fi
        if [ "$want" = open ]; then
            if gh issue reopen "$n" --repo "$r" > /dev/null 2>&1 < /dev/null; then
                echo "reopened $iss"
            else
                echo "failed reopen $iss -- $RERUN"; FAILED=1
            fi
        elif [ "$RI_STATE" = open ]; then
            if gh issue close "$n" --repo "$r" --reason "${want/-/ }" > /dev/null 2>&1 < /dev/null; then
                echo "closed $iss $want"
            else
                echo "failed close $iss -- $RERUN"; FAILED=1
            fi
        else
            # Closed for another reason: set the reason, leaving it closed.
            if gh api --method PATCH "repos/$r/issues/$n" -f state=closed -f "state_reason=${want/-/_}" > /dev/null 2>&1 < /dev/null; then
                echo "closed $iss $want"
            else
                echo "failed close $iss -- $RERUN"; FAILED=1
            fi
        fi
    }

    if [ -n "$TAG" ]; then
        jq -c --arg t "$TAG" "$JQ_TAG_KEY"'[.[] | select((.tag | tag_key) == ($t | tag_key))]' "$T/ms.json" > "$T/sel.json"
        [ "$(jq length "$T/sel.json")" -gt 0 ] || { echo "$PROG: $ROADMAP_ARG has no milestone $TAG" >&2; exit 64; }
    else
        cp "$T/ms.json" "$T/sel.json"
    fi
    RSTATUS=$(ri_fm_scalar "$ROADMAP_FILE" status)
    n=$(jq length "$T/sel.json")
    i=0
    while [ "$i" -lt "$n" ] && [ "$FAILED" = 0 ]; do
        jq -c --argjson i "$i" '.[$i]' "$T/sel.json" > "$T/m.json"
        i=$((i + 1))
        ISSUE=$(jq -r .issue "$T/m.json")
        TAGV=$(jq -r .tag "$T/m.json")
        if ! ri_pointer_ok "$ISSUE"; then
            # An Active roadmap's unfinished milestone with no issue.
            if [ "$CMD" = check ] && [ "$RSTATUS" = Active ] && ! jq -e .closes "$T/m.json" > /dev/null; then
                echo "missing $TAGV"
                DISAGREE=1
            fi
            continue
        fi
        one "$TAGV" "$ISSUE" "$(ri_want "$T/m.json")"
    done
    # The roadmap's own issue: open while Active, closed once Done.
    if [ -z "$TAG" ] && [ -n "$PARENT" ] && [ "$FAILED" = 0 ]; then
        case "$(ri_fm_scalar "$ROADMAP_FILE" status)" in
            Active) one roadmap "$PARENT" open ;;
            Done) one roadmap "$PARENT" completed ;;
        esac
    fi
    [ "$FAILED" = 0 ] || exit 4
    [ "$DISAGREE" = 0 ] || exit 1
    exit 0
fi

# ensure pairs an Active roadmap only, or a Draft one --activating makes
# Active in the same change. Any other roadmap is left alone, before any gh
# call.
RSTATUS=$(ri_fm_scalar "$ROADMAP_FILE" status)
case "$RSTATUS" in
    Active) ;;
    Draft) [ "$ACTIVATING" = 1 ] || { echo "$PROG: $ROADMAP_FILE is Draft; nothing to do until it is Active" >&2; exit 0; } ;;
    *) echo "$PROG: $ROADMAP_FILE is ${RSTATUS:-without a status}, not Active; nothing to do" >&2; exit 0 ;;
esac

# The roadmap's repository.
if [ -n "$ARG_REPO" ]; then
    ROADMAP_REPO=$ARG_REPO
else
    NOPR_ARG=
    [ "$NO_PR" = 1 ] && NOPR_ARG=" --no-pr"
    [ "$ACTIVATING" = 1 ] && NOPR_ARG="$NOPR_ARG --activating"
    ROADMAP_REPO=$(cd "$(dirname "$ROADMAP_FILE")" && gh repo view --json nameWithOwner --jq .nameWithOwner 2> "$T/repo.err" < /dev/null) || ROADMAP_REPO=
    if [ -z "$ROADMAP_REPO" ]; then
        echo "failed repository $ROADMAP_FILE -- $PROG ensure $ROADMAP_FILE$NOPR_ARG --repo <owner/repo>"
        exit 4
    fi
fi
ri_repo_ok "$ROADMAP_REPO" || { echo "$PROG: $ROADMAP_REPO is not an owner/repo" >&2; exit 64; }
RERUN="$PROG ensure $ROADMAP_FILE"
[ "$NO_PR" = 1 ] && RERUN="$RERUN --no-pr"
[ "$ACTIVATING" = 1 ] && RERUN="$RERUN --activating"
[ -z "$ARG_REPO" ] || RERUN="$RERUN --repo $ARG_REPO"

# The pointer pull request's branch, and whether one is already open.
if [ "$NO_PR" != 1 ]; then
    pointer_branch
    ! pointer_pending || exit 0
fi

REFUSED=0 FAILED=0
# The edits, applied in one pass at the end: `fm<TAB>text` adds a frontmatter
# line after `status:`; `set<TAB>line<TAB>text` rewrites a line; `add<TAB>
# line<TAB>text` adds one after it.
: > "$T/edits"

# The pointers no adoption may take: every one the roadmap records, and each
# this run makes or adopts.
mkdir -p "$T/lists"
{ ri_fm_scalar "$ROADMAP_FILE" issue; jq -r '.[].issue' "$T/ms.json"; } | while IFS= read -r p; do
    ri_pointer_ok "$p" && printf '%s\n' "$p"
done > "$T/taken"

# adopt <TAG|roadmap> <owner/repo> <title>: look for the issue an earlier run
# made with this exact title and didn't record (ri_adopt_search). Returns 0
# with ADOPTED set for one match; 1 for none; 2 for two or more, the refusal
# printed and REFUSED set; 3 when GitHub can't be read, the failure printed
# and FAILED set.
adopt() {
    local found
    ADOPTED=
    if ! ri_login; then
        echo "failed login -- $RERUN"; FAILED=1; return 3
    fi
    if ! found=$(ri_adopt_search "$2" "$3" "$T/lists" "$T/taken"); then
        echo "failed issue-list $2 -- $RERUN"; FAILED=1; return 3
    fi
    [ -n "$found" ] || return 1
    if [ "$(printf '%s\n' "$found" | wc -l | tr -d ' ')" -gt 1 ]; then
        if [ "$1" = roadmap ]; then
            echo "refused roadmap ambiguous -- record the right issue as issue: in the frontmatter ($(printf '%s' "$found" | tr '\n' ' '))"
        else
            echo "refused $1 ambiguous -- record the right issue on the **Issue:** line of $1 ($(printf '%s' "$found" | tr '\n' ' '))"
        fi
        REFUSED=1
        return 2
    fi
    ADOPTED=$found
    printf '%s\n' "$ADOPTED" >> "$T/taken"
    return 0
}

# The roadmap's own issue: recorded, adopted, or created.
PARENT=$(ri_fm_scalar "$ROADMAP_FILE" issue)
if [ -n "$PARENT" ]; then
    ri_pointer_ok "$PARENT" || { echo "$PROG: the frontmatter issue: $PARENT is not owner/repo#n" >&2; exit 2; }
    echo "unchanged $PARENT"
else
    RTITLE=$(ri_title "$ROADMAP_FILE")
    adopt roadmap "$ROADMAP_REPO" "$RTITLE"
    case $? in
        0)  PARENT=$ADOPTED
            echo "adopted roadmap $PARENT"
            printf 'fm\tissue: %s\n' "$PARENT" >> "$T/edits" ;;
        1)  ri_fm_block "$ROADMAP_FILE" theme > "$T/roadmap.body"
            if PARENT=$(create "$ROADMAP_REPO" "$RTITLE" "$T/roadmap.body") && [ -n "$PARENT" ]; then
                echo "created roadmap $PARENT"
                printf '%s\n' "$PARENT" >> "$T/taken"
                printf 'fm\tissue: %s\n' "$PARENT" >> "$T/edits"
            else
                echo "failed create roadmap -- $RERUN"
                exit 4
            fi ;;
        2)  exit 2 ;;
        *)  exit 4 ;;
    esac
fi

# The older populate command's issues, by tag.
ri_legacy "$ROADMAP_FILE" > "$T/legacy.json" || echo '[]' > "$T/legacy.json"

# The milestones, in order, while no GitHub call has failed.
n=$(jq length "$T/ms.json")
i=0
while [ "$i" -lt "$n" ] && [ "$FAILED" = 0 ]; do
    jq -c --argjson i "$i" '.[$i]' "$T/ms.json" > "$T/m.json"
    i=$((i + 1))
    TAGV=$(jq -r .tag "$T/m.json")
    ISSUE=$(jq -r .issue "$T/m.json")
    if ri_pointer_ok "$ISSUE"; then
        # Recorded: link it when an earlier run's link failed after the create.
        if ! ri_issue_read "$ISSUE"; then
            echo "failed read $ISSUE -- $RERUN"
            FAILED=1; break
        fi
        link_repair "$ISSUE"
        case $? in 1) echo "unchanged $ISSUE" ;; 2) break ;; esac
        continue
    fi
    # A finished milestone gets no new issue.
    jq -e .closes "$T/m.json" > /dev/null && continue
    # Every new milestone issue goes to the roadmap's repository. An Issue
    # line that holds anything but a pointer (a bare owner/repo, #n, a URL)
    # is unpaired, and the pointer made here replaces it.
    TARGET=$ROADMAP_REPO
    MTITLE=$(jq -r .title "$T/m.json")
    # An issue the older populate command filed for this milestone is
    # adopted when it sits in the roadmap's repository; one anywhere else is
    # named for the author to close.
    CHILD= HOW=created NOTADOPTED=
    LEGACY=$(jq -r --arg t "$TAGV" "$JQ_TAG_KEY"'[.[] | select((.tag | tag_key) == ($t | tag_key)) | .issue][0] // ""' "$T/legacy.json")
    if ri_pointer_ok "$LEGACY" && ! grep -qxF "$LEGACY" "$T/taken"; then
        if [ "${LEGACY%%#*}" = "$TARGET" ]; then
            CHILD=$LEGACY HOW=adopted
            printf '%s\n' "$CHILD" >> "$T/taken"
        else
            NOTADOPTED=$LEGACY
        fi
    fi
    # Otherwise the issue an earlier run made and didn't record, by title.
    if [ -z "$CHILD" ]; then
        adopt "$TAGV" "$TARGET" "$MTITLE"
        case $? in
            0) CHILD=$ADOPTED HOW=adopted ;;
            1) ;;
            2) continue ;;
            *) break ;;
        esac
    fi
    if [ -z "$CHILD" ]; then
        jq -r '.outcome, "", "Evidence:", (.evidence[] | "- " + .)' "$T/m.json" > "$T/m.body"
        if CHILD=$(create "$TARGET" "$MTITLE" "$T/m.body") && [ -n "$CHILD" ]; then
            printf '%s\n' "$CHILD" >> "$T/taken"
        else
            echo "failed create $TAGV -- $RERUN"
            FAILED=1; break
        fi
    fi
    echo "$HOW $TAGV $CHILD"
    [ -z "$NOTADOPTED" ] || echo "not-adopted $TAGV $NOTADOPTED -- close it by hand"
    IL=$(jq -r .issue_line "$T/m.json")
    if [ "$IL" -gt 0 ]; then
        printf 'set\t%s\t**Issue:** %s\n' "$IL" "$CHILD" >> "$T/edits"
    else
        AT=$(jq -r 'if .status_line > 0 then .status_line else .heading_line end' "$T/m.json")
        printf 'add\t%s\t**Issue:** %s\n' "$AT" "$CHILD" >> "$T/edits"
    fi
    # An adopted issue already somebody's sub-issue keeps its parent.
    if [ "$HOW" = adopted ]; then
        if ! ri_issue_read "$CHILD"; then
            echo "failed read $CHILD -- $RERUN"
            FAILED=1; break
        fi
        [ -z "$RI_PARENT" ] || continue
    fi
    if link "$PARENT" "$CHILD"; then
        echo "linked $TAGV $CHILD"
    else
        echo "failed link $TAGV $CHILD -- gh api --method POST repos/${PARENT%%#*}/issues/${PARENT##*#}/sub_issues -F sub_issue_id=<id of $CHILD>"
        FAILED=1
    fi
done

# Record what was created, whatever came after it.
apply_edits

[ "$FAILED" = 0 ] || exit 4

pointer_pr

[ "$REFUSED" = 0 ] || exit 2
exit 0
