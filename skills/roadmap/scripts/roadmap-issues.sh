#!/usr/bin/env bash
# roadmap-issues.sh -- the GitHub issues a roadmap and its milestones are
# paired with: create them, link them, and record the pointers in the roadmap.
#
#   roadmap-issues.sh ensure  <roadmap> [--no-pr [--activating]] [--repo <owner/repo>]
#   roadmap-issues.sh check   <roadmap> [--ref <ref>]
#   roadmap-issues.sh sync    <roadmap> [--tag <TAG>] [--confirmed]
#   roadmap-issues.sh resolve <roadmap> <TAG>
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
# close (the status table's `closes`, read through state-common.sh): its issue
# lands in the repository its `**Issue:** owner/repo` line names, or the
# roadmap's own without one. Its title is the heading's title, its tag left
# out, and its body the Outcome and then the Evidence clauses. Nothing else
# goes into either: no tool name, run id, label or comment.
#
# A milestone issue is linked as a sub-issue of the roadmap's issue. Only
# pairs of the same visibility are linked. The pointers are recorded in the
# roadmap: frontmatter `issue: owner/repo#n` after the `status:` line, and
# `**Issue:** owner/repo#n` under the milestone, rewriting its Issue line or
# added after its Status line. A milestone whose Issue line already names an
# issue, and a roadmap whose frontmatter already does, are left alone. With
# --no-pr the edit is made in the working tree only, for a caller whose own
# pull request carries it (the activation path).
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
# the roadmap's path and no issue: a public issue made from a private roadmap
# is never named in the private repository, so no cross-reference reaches the
# public issue's timeline. A git or GitHub failure on the way leaves the
# pointers in the working tree and exits 4 naming the rerun, which opens the
# pull request from them.
#
# Before creating an issue, ensure adopts one that already exists, so a run
# never makes a second issue for something that has one. An issue the older
# populate command filed for a milestone, linked from the roadmap's generated
# `## Implementation Issues` table, is adopted when it sits in the repository
# the rules below give the milestone's issue; one anywhere else is not, and
# after the milestone's own line `not-adopted <TAG> <owner/repo#n> -- close it
# by hand` names it. Otherwise ensure looks, among the issues (open and
# closed) in the target repository that the gh caller's own login opened,
# for one whose title is exactly the title it would create (the public title
# for a published milestone; the roadmap's title, in the roadmap's
# repository, for the roadmap's own), leaving out any issue the roadmap
# already records. One match is adopted, two or more refuse the milestone as
# `ambiguous`, naming every candidate. An adopted issue prints `adopted
# <TAG|roadmap> <owner/repo#n>`, is recorded as a created one is, and is
# linked by the rule creation links by unless it is already a sub-issue; its
# title, body and state are never touched.
#
# A milestone is refused, and the others still go ahead, when its target is
# another owner's repository (`owner`), or when the pair's visibility says it
# can't be published (`visibility`): a public roadmap naming a private
# repository, an internal repository, or one whose visibility can't be read.
#
# A private roadmap's milestone landing in a public repository of the same
# owner is published from the author's one-line `**Public title:**` and
# `**Public text:**` alone: the title is the issue's title and the text its
# whole body, with no Outcome, Evidence, tag, path or roadmap name. A
# milestone missing either is refused (`public-field-missing`); one whose
# fields fail ri_leak (roadmap-issues-lib.sh) is refused as
# `leak:<rule>`, one line per failing field, naming the field and never the
# text that matched. Such an issue is never linked as a sub-issue of the
# private roadmap's issue, at creation or by a later repair.
#
# A recorded milestone issue that is nobody's sub-issue (its link failed
# after the create) is linked on the next ensure or sync, under the same
# rule creation links by, printing `linked <owner/repo#n>`.
#
# The status-to-state table holds each recorded issue to its milestone's
# status: Not started and In progress open; Done (Shipped, Closed),
# Completed and Verified closed as completed; Dropped closed as not planned.
# The roadmap's own issue is open while the frontmatter `status:` reads
# Active and closed as completed once it reads Done. One case is agreement
# although the states differ: a milestone the table keeps open whose issue a
# merged pull request closed (the issue's last ClosedEvent names a merged
# pull request as its closer). The merge of the milestone's work closed it,
# and its verdict is still owed.
#
# check reads every recorded issue and changes nothing. It prints
# `awaiting-verdict <TAG> <owner/repo#n>` for a merge-closed issue awaiting
# its verdict, and `disagree <TAG|roadmap> <owner/repo#n> <want> <have>` for
# an issue in another state: `open` or `closed` when the two differ in
# state, `completed`, `not-planned` or `duplicate` when both are closed for
# different reasons. An issue in agreement prints nothing. On an Active
# roadmap it prints `missing <TAG>` for an unfinished milestone with no
# pointer. On a private roadmap, for each milestone published to a public
# repository of its owner, it re-reads the landing repository's visibility
# and re-runs ri_leak on the public fields, printing `leak-drift <TAG>
# <rule>` (`visibility`, `public-field-missing`, or the ri_leak rule) when
# the pair no longer holds; it names the rule, never the text, and never
# edits the issue. With --ref it reads the roadmap as committed at that git
# ref.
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
# changes-needed verdict or a reopen, and its issue reopens.
#
# resolve prints a milestone's recorded issue, or exits 3 when it has none.
#
# sync is the repair: it moves states and relinks, and never creates, adopts,
# or edits a title or body.
#
# Output, one line per item: `created <TAG|roadmap> <owner/repo#n>`,
# `adopted <TAG|roadmap> <owner/repo#n>`, `not-adopted <TAG> <owner/repo#n>
# -- close it by hand`, `linked <TAG> <owner/repo#n>` (a link at creation or
# adoption), `linked <owner/repo#n>` (a link repaired), `unchanged
# <owner/repo#n>`, `recorded <path>`, `pr <url>`, `pending <url>`, `refused
# <TAG|roadmap> <reason> -- <edit>` (reasons `owner`, `visibility`,
# `public-field-missing`, `leak:<rule>` and `ambiguous`), `awaiting-verdict
# <TAG> <owner/repo#n>`, `disagree <TAG|roadmap> <owner/repo#n> <want>
# <have>`, `missing <TAG>`, `leak-drift <TAG> <rule>`, `closed <owner/repo#n>
# completed|not-planned`, `reopened <owner/repo#n>` and `failed <operation>
# <detail> -- <command>`.
#
# Exit codes: 0 all done (for check, agreement); 1 check found disagreement
# (a disagree, missing or leak-drift line);
# 2 a refusal on at least one milestone, the others done; 3 resolve found no
# pointer; 4 a GitHub or git failure, the work done so far recorded; 64
# usage.
#
# Requires: bash 3.2+, jq, awk, gh, git (the pointer pull request), and perl
# (Encode, Unicode::Normalize) for the leak check.
set -uo pipefail

PROG=roadmap-issues.sh
RI_DIR=$(cd "$(dirname "$0")" && pwd)

usage() {
    echo "usage: $PROG ensure <roadmap> [--no-pr [--activating]] [--repo <owner/repo>]" >&2
    echo "       $PROG check <roadmap> [--ref <ref>]" >&2
    echo "       $PROG sync <roadmap> [--tag <TAG>] [--confirmed]" >&2
    echo "       $PROG resolve <roadmap> <TAG>" >&2
    exit 64
}

[ $# -ge 2 ] || usage
CMD=$1 ROADMAP_FILE=$2
shift 2
NO_PR=0 ARG_REPO= TAG= REF= CONFIRMED=0 ACTIVATING=0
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
# is nobody's sub-issue to the roadmap's issue (PARENT), when the two are one
# owner's and of one visibility (ROADMAP_VIS), the rule creation links by.
# Returns 0 having linked it and printed `linked <issue>`; 1 with nothing to
# do; 2 when the link failed, the failure printed and FAILED set.
link_repair() {
    [ -n "$PARENT" ] && [ -z "$RI_PARENT" ] || return 1
    [ "${1%%/*}" = "${PARENT%%/*}" ] || return 1
    ri_visibility "${1%%#*}"
    [ "$RI_V" = "$ROADMAP_VIS" ] || return 1
    if link "$PARENT" "$1"; then
        echo "linked $1"
        return 0
    fi
    echo "failed link $1 -- gh api --method POST repos/${PARENT%%#*}/issues/${PARENT##*#}/sub_issues -F sub_issue_id=<id of $1>"
    FAILED=1
    return 2
}

if [ "$CMD" = check ] || [ "$CMD" = sync ]; then
    if [ "$CMD" = check ]; then
        RERUN="$PROG check $ROADMAP_ARG${REF:+ --ref $REF}"
    else
        RERUN="$PROG sync $ROADMAP_ARG"
        case "$TAG" in *' '*) RERUN="$RERUN --tag \"$TAG\"" ;; ?*) RERUN="$RERUN --tag $TAG" ;; esac
        [ "$CONFIRMED" = 0 ] || RERUN="$RERUN --confirmed"
    fi
    FAILED=0 DISAGREE=0 ROADMAP_VIS=
    PARENT=$(ri_fm_scalar "$ROADMAP_FILE" issue)
    if [ -n "$PARENT" ]; then
        ri_pointer_ok "$PARENT" || { echo "$PROG: the frontmatter issue: $PARENT is not owner/repo#n" >&2; exit 2; }
    fi

    # one <TAG|roadmap> <owner/repo#n> <want>: check or sync one issue.
    one() {
        local label=$1 iss=$2 want=$3 w h r=${2%%#*} n=${2##*#}
        if ! ri_issue_read "$iss"; then
            echo "failed read $iss -- $RERUN"
            FAILED=1; return
        fi
        if [ "$CMD" = sync ] && [ "$label" != roadmap ]; then
            if [ -n "$PARENT" ] && [ -z "$ROADMAP_VIS" ]; then
                ri_visibility "${PARENT%%#*}"
                ROADMAP_VIS=$RI_V
            fi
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
    # drift <TAG> <owner/repo#n>: for check, on a private roadmap, a
    # milestone published to a public repository of its owner (one whose
    # landing repository reads public, or that carries public fields) is held
    # again to what its creation was: the landing repository still public,
    # both public fields present, and each passing ri_leak. A pair that no
    # longer holds prints `leak-drift <TAG> <rule>`; the issue is never
    # touched.
    drift() {
        local lr=${2%%#*} pt px v rule
        [ -n "$PARENT" ] && [ "${lr%%/*}" = "${PARENT%%/*}" ] || return 0
        if [ -z "$ROADMAP_VIS" ]; then
            ri_visibility "${PARENT%%#*}"
            ROADMAP_VIS=$RI_V
        fi
        [ "$ROADMAP_VIS" = private ] || return 0
        pt=$(jq -r .public_title "$T/m.json")
        px=$(jq -r .public_text "$T/m.json")
        ri_visibility "$lr"
        if [ "$RI_V" != public ]; then
            [ -n "$pt$px" ] || return 0
            echo "leak-drift $1 visibility"; DISAGREE=1; return 0
        fi
        if [ -z "$pt" ] || [ -z "$px" ]; then
            echo "leak-drift $1 public-field-missing"; DISAGREE=1; return 0
        fi
        ri_leak_terms "${PARENT%%#*}" "$PARENT" "$T/ms.json"
        for v in "$pt" "$px"; do
            rule=$(ri_leak "$v" "$LEAK_NAMES" "$LEAK_TAGS")
            case $? in
                0) ;;
                1) echo "leak-drift $1 $rule"; DISAGREE=1; return 0 ;;
                *) echo "failed leak-check $1 -- $RERUN"; FAILED=1; return 0 ;;
            esac
        done
    }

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
        [ "$CMD" = check ] && [ "$FAILED" = 0 ] && drift "$TAGV" "$ISSUE"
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
OWNER=${ROADMAP_REPO%%/*}
RERUN="$PROG ensure $ROADMAP_FILE"
[ "$NO_PR" = 1 ] && RERUN="$RERUN --no-pr"
[ "$ACTIVATING" = 1 ] && RERUN="$RERUN --activating"
[ -z "$ARG_REPO" ] || RERUN="$RERUN --repo $ARG_REPO"

# The pointer pull request's branch, and whether one is already open.
if [ "$NO_PR" != 1 ]; then
    SLUG=$(basename "$ROADMAP_FILE" .md)
    SLUG=$(printf '%s' "${SLUG#ROADMAP-}" | tr -c 'A-Za-z0-9._-' '-')
    BRANCH="roadmap-issues/$SLUG"
    OPEN=$(gh pr list --repo "$ROADMAP_REPO" --head "$BRANCH" --state open --json url --jq '.[0].url // empty' 2> "$T/pr.err" < /dev/null) \
        || { echo "failed pr-list $BRANCH -- $RERUN"; exit 4; }
    if [ -n "$OPEN" ]; then
        echo "pending $(printf '%s' "$OPEN" | tail -n 1)"
        exit 0
    fi
fi

REFUSED=0 FAILED=0
# The edits, applied in one pass at the end: `fm<TAB>text` adds a frontmatter
# line after `status:`; `set<TAB>line<TAB>text` rewrites a line; `add<TAB>
# line<TAB>text` adds one after it.
: > "$T/edits"

ri_visibility "$ROADMAP_REPO"
ROADMAP_VIS=$RI_V
case "$ROADMAP_VIS" in
    public|private) ;;
    *) echo "refused roadmap visibility -- keep the roadmap in a public or private repository"; exit 2 ;;
esac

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
    if [ -z "$ISSUE" ]; then
        TARGET=$ROADMAP_REPO
    elif ri_repo_ok "$ISSUE"; then
        TARGET=$ISSUE
    else
        echo "refused $TAGV visibility -- edit the **Issue:** line of $TAGV to name a repository this roadmap may record"
        REFUSED=1; continue
    fi
    if [ "${TARGET%%/*}" != "$OWNER" ]; then
        echo "refused $TAGV owner -- edit the **Issue:** line of $TAGV to name a repository this roadmap may record"
        REFUSED=1; continue
    fi
    ri_visibility "$TARGET"
    TVIS=$RI_V
    PUBLISH=0
    if [ "$ROADMAP_VIS" = private ] && [ "$TVIS" = public ]; then
        # A private roadmap's milestone in a public repository: its issue
        # carries the author's public fields, checked, and nothing else.
        PUBLISH=1
    elif [ "$TVIS" != "$ROADMAP_VIS" ]; then
        # Otherwise only a pair of one visibility, public or private.
        echo "refused $TAGV visibility -- edit the **Issue:** line of $TAGV to name a repository this roadmap may record"
        REFUSED=1; continue
    fi
    if [ "$PUBLISH" = 1 ]; then
        PTITLE=$(jq -r .public_title "$T/m.json")
        PTEXT=$(jq -r .public_text "$T/m.json")
        if [ -z "$PTITLE" ] || [ -z "$PTEXT" ]; then
            echo "refused $TAGV public-field-missing -- add **Public title:** and **Public text:** under $TAGV"
            REFUSED=1; continue
        fi
        ri_leak_terms "$ROADMAP_REPO" "$PARENT" "$T/ms.json"
        LEAKED=0
        for FIELD in title text; do
            if [ "$FIELD" = title ]; then V=$PTITLE FL='**Public title:**'; else V=$PTEXT FL='**Public text:**'; fi
            RULE=$(ri_leak "$V" "$LEAK_NAMES" "$LEAK_TAGS")
            case $? in
                0) ;;
                1) echo "refused $TAGV leak:$RULE -- rewrite the public fields of $TAGV ($FL)"; LEAKED=1 ;;
                *) echo "failed leak-check $TAGV -- $RERUN"; FAILED=1; break ;;
            esac
        done
        [ "$FAILED" = 0 ] || break
        if [ "$LEAKED" = 1 ]; then REFUSED=1; continue; fi
        MTITLE=$PTITLE
    else
        MTITLE=$(jq -r .title "$T/m.json")
    fi
    # An issue the older populate command filed for this milestone is
    # adopted when it sits where the rules above put the milestone's issue;
    # one anywhere else is named for the author to close.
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
        if [ "$PUBLISH" = 1 ]; then
            printf '%s\n' "$PTEXT" > "$T/m.body"
        else
            jq -r '.outcome, "", "Evidence:", (.evidence[] | "- " + .)' "$T/m.json" > "$T/m.body"
        fi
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
    # A public issue made from a private roadmap is nobody's sub-issue: the
    # link would show the private roadmap's issue on the public one.
    [ "$PUBLISH" = 1 ] && continue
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
if [ -s "$T/edits" ]; then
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
fi

[ "$FAILED" = 0 ] || exit 4

# The pointer pull request: the roadmap as the working tree holds it,
# committed onto HEAD and proposed against the default branch, when it
# differs from its committed copy.
if [ "$NO_PR" != 1 ]; then
    RD=$(cd "$(dirname "$ROADMAP_FILE")" && pwd)
    gitf() { git -C "$TOP" "$@" 2>> "$T/git.err" < /dev/null; }
    pr_fail() { echo "failed $1 $ROADMAP_FILE -- $RERUN"; exit 4; }
    TOP=$(git -C "$RD" rev-parse --show-toplevel 2> "$T/git.err" < /dev/null) || pr_fail git
    REL=$(git -C "$RD" rev-parse --show-prefix 2>> "$T/git.err" < /dev/null)$(basename "$ROADMAP_FILE") || pr_fail git
    BLOB=$(gitf hash-object -w -- "$REL") || pr_fail git
    if [ "$BLOB" != "$(gitf rev-parse -q --verify "HEAD:$REL")" ]; then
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
    fi
fi

[ "$REFUSED" = 0 ] || exit 2
exit 0
