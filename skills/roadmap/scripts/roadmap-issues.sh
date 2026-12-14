#!/usr/bin/env bash
# roadmap-issues.sh -- the GitHub issues a roadmap and its milestones are
# paired with: create them, link them, and record the pointers in the roadmap.
#
#   roadmap-issues.sh ensure  <roadmap> [--no-pr] [--repo <owner/repo>]
#   roadmap-issues.sh check   <roadmap> [--ref <ref>]
#   roadmap-issues.sh sync    <roadmap> [--tag <TAG>] [--confirmed]
#   roadmap-issues.sh resolve <roadmap> <TAG>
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
# different reasons. An issue in agreement prints nothing. With --ref it
# reads the roadmap as committed at that git ref.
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
# Output, one line per item: `created <TAG|roadmap> <owner/repo#n>`,
# `linked <TAG> <owner/repo#n>` (a link at creation), `linked <owner/repo#n>`
# (a link repaired), `unchanged <owner/repo#n>`, `recorded <path>`, `pr
# <url>`, `pending <url>`, `refused
# <TAG> <reason> -- <edit>` (reasons `owner`, `visibility`,
# `public-field-missing` and `leak:<rule>`), `awaiting-verdict <TAG> <owner/repo#n>`,
# `disagree <TAG|roadmap> <owner/repo#n> <want> <have>`, `closed
# <owner/repo#n> completed|not-planned`, `reopened <owner/repo#n>` and
# `failed <operation> <detail> -- <command>`.
#
# Exit codes: 0 all done (for check, agreement); 1 check found disagreement;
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
    echo "usage: $PROG ensure <roadmap> [--no-pr] [--repo <owner/repo>]" >&2
    echo "       $PROG check <roadmap> [--ref <ref>]" >&2
    echo "       $PROG sync <roadmap> [--tag <TAG>] [--confirmed]" >&2
    echo "       $PROG resolve <roadmap> <TAG>" >&2
    exit 64
}

[ $# -ge 2 ] || usage
CMD=$1 ROADMAP_FILE=$2
shift 2
NO_PR=0 ARG_REPO= TAG= REF= CONFIRMED=0
case "$CMD" in
    ensure)
        while [ $# -gt 0 ]; do
            case "$1" in
                --no-pr) NO_PR=1; shift ;;
                --repo) [ $# -ge 2 ] || usage; ARG_REPO=$2; shift 2 ;;
                *) usage ;;
            esac
        done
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
    n=$(jq length "$T/sel.json")
    i=0
    while [ "$i" -lt "$n" ] && [ "$FAILED" = 0 ]; do
        jq -c --argjson i "$i" '.[$i]' "$T/sel.json" > "$T/m.json"
        i=$((i + 1))
        ISSUE=$(jq -r .issue "$T/m.json")
        ri_pointer_ok "$ISSUE" || continue
        one "$(jq -r .tag "$T/m.json")" "$ISSUE" "$(ri_want "$T/m.json")"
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

# The roadmap's repository.
if [ -n "$ARG_REPO" ]; then
    ROADMAP_REPO=$ARG_REPO
else
    NOPR_ARG=
    [ "$NO_PR" = 1 ] && NOPR_ARG=" --no-pr"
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

# The roadmap's own issue.
PARENT=$(ri_fm_scalar "$ROADMAP_FILE" issue)
if [ -n "$PARENT" ]; then
    ri_pointer_ok "$PARENT" || { echo "$PROG: the frontmatter issue: $PARENT is not owner/repo#n" >&2; exit 2; }
    echo "unchanged $PARENT"
else
    ri_fm_block "$ROADMAP_FILE" theme > "$T/roadmap.body"
    if PARENT=$(create "$ROADMAP_REPO" "$(ri_title "$ROADMAP_FILE")" "$T/roadmap.body") && [ -n "$PARENT" ]; then
        echo "created roadmap $PARENT"
        printf 'fm\tissue: %s\n' "$PARENT" >> "$T/edits"
    else
        echo "failed create roadmap -- $RERUN"
        exit 4
    fi
fi

# leak_terms: set LEAK_NAMES and LEAK_TAGS, once per run, for ri_leak. The
# names are every repository the roadmap records that isn't public, each as
# owner/repo and bare: the roadmap's own, and each one a milestone's Issue
# line or the frontmatter issue names. Another owner's repository is a name
# without being read; this owner's are read once, through the run's cache.
# The tags are every milestone's.
LEAK_DONE=0 LEAK_NAMES= LEAK_TAGS=
leak_terms() {
    local r
    [ "$LEAK_DONE" = 1 ] && return 0
    LEAK_DONE=1
    LEAK_TAGS=$(jq -r '.[].tag' "$T/ms.json")
    { echo "$ROADMAP_REPO"; [ -z "$PARENT" ] || echo "${PARENT%%#*}"; jq -r '.[].issue | sub("#.*$"; "")' "$T/ms.json"; } \
        | awk 'NF && !seen[$0]++' > "$T/leak.repos"
    while IFS= read -r r; do
        ri_repo_ok "$r" || continue
        if [ "${r%%/*}" = "$OWNER" ]; then
            ri_visibility "$r"
            [ "$RI_V" = public ] && continue
        fi
        LEAK_NAMES="$LEAK_NAMES$r"$'\n'"${r#*/}"$'\n'
    done < "$T/leak.repos"
}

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
        leak_terms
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
        printf '%s\n' "$PTEXT" > "$T/m.body"
        MTITLE=$PTITLE
    else
        jq -r '.outcome, "", "Evidence:", (.evidence[] | "- " + .)' "$T/m.json" > "$T/m.body"
        MTITLE=$(jq -r .title "$T/m.json")
    fi
    if CHILD=$(create "$TARGET" "$MTITLE" "$T/m.body") && [ -n "$CHILD" ]; then
        echo "created $TAGV $CHILD"
    else
        echo "failed create $TAGV -- $RERUN"
        FAILED=1; break
    fi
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
