#!/usr/bin/env bash
# roadmap-issues.sh -- the GitHub issues a roadmap and its milestones are
# paired with: create them, link them, and record the pointers in the roadmap.
#
#   roadmap-issues.sh ensure  <roadmap> --no-pr [--repo <owner/repo>]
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
# pull request carries it (the activation path). The pointer pull request a
# run without --no-pr opens is not built yet, and such a run is refused (64).
#
# A milestone is refused, and the others still go ahead, when its target is
# another owner's repository (`owner`), or when the pair's visibility says it
# can't be published (`visibility`): a public roadmap naming a private
# repository, an internal repository, or one whose visibility can't be read.
# A private roadmap's milestone landing in a public repository is refused as
# `visibility` too, until the checked public fields exist to publish from.
#
# resolve prints a milestone's recorded issue, or exits 3 when it has none.
#
# Output, one line per item: `created <TAG|roadmap> <owner/repo#n>`,
# `linked <TAG> <owner/repo#n>`, `unchanged <owner/repo#n>`, `recorded
# <path>`, `refused <TAG> <reason> -- <edit>` and `failed <operation>
# <detail> -- <command>`.
#
# Exit codes: 0 all done; 2 a refusal on at least one milestone, the others
# done; 3 resolve found no pointer; 4 a GitHub failure, the work done so far
# recorded; 64 usage.
#
# Requires: bash 3.2+, jq, awk, gh.
set -uo pipefail

PROG=roadmap-issues.sh
RI_DIR=$(cd "$(dirname "$0")" && pwd)

usage() {
    echo "usage: $PROG ensure <roadmap> --no-pr [--repo <owner/repo>]" >&2
    echo "       $PROG resolve <roadmap> <TAG>" >&2
    exit 64
}

[ $# -ge 2 ] || usage
CMD=$1 ROADMAP_FILE=$2
shift 2
NO_PR=0 ARG_REPO= TAG=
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
    resolve) [ $# -eq 1 ] || usage; TAG=$1 ;;
    *) usage ;;
esac
[ -f "$ROADMAP_FILE" ] || { echo "$PROG: no roadmap at $ROADMAP_FILE" >&2; exit 64; }

# shellcheck source=skills/roadmap/scripts/roadmap-issues-lib.sh
. "$RI_DIR/roadmap-issues-lib.sh"

T=$(mktemp -d "${TMPDIR:-/tmp}/roadmap-issues.XXXXXX") || { echo "$PROG: cannot make a temporary directory" >&2; exit 4; }
trap 'rm -rf "$T"' EXIT

ri_milestones "$ROADMAP_FILE" > "$T/ms.json" 2> "$T/ms.err" \
    || { echo "$PROG: cannot read the milestones of $ROADMAP_FILE: $(lib_scrub < "$T/ms.err")" >&2; exit 2; }

if [ "$CMD" = resolve ]; then
    v=$(jq -r --arg t "$TAG" '[.[] | select(.tag == $t) | .issue][0] // ""' "$T/ms.json")
    ri_pointer_ok "$v" || exit 3
    printf '%s\n' "$v"
    exit 0
fi

if [ "$NO_PR" != 1 ]; then
    echo "$PROG: ensure records its pointers in the working tree only (--no-pr); the pointer pull request is not built yet" >&2
    exit 64
fi

# The roadmap's repository.
if [ -n "$ARG_REPO" ]; then
    ROADMAP_REPO=$ARG_REPO
else
    ROADMAP_REPO=$(cd "$(dirname "$ROADMAP_FILE")" && gh repo view --json nameWithOwner --jq .nameWithOwner 2> "$T/repo.err" < /dev/null) || ROADMAP_REPO=
    if [ -z "$ROADMAP_REPO" ]; then
        echo "failed repository $ROADMAP_FILE -- $PROG ensure $ROADMAP_FILE --no-pr --repo <owner/repo>"
        exit 4
    fi
fi
ri_repo_ok "$ROADMAP_REPO" || { echo "$PROG: $ROADMAP_REPO is not an owner/repo" >&2; exit 64; }
OWNER=${ROADMAP_REPO%%/*}
RERUN="$PROG ensure $ROADMAP_FILE --no-pr"

REFUSED=0 FAILED=0
# The edits, applied in one pass at the end: `fm<TAB>text` adds a frontmatter
# line after `status:`; `set<TAB>line<TAB>text` rewrites a line; `add<TAB>
# line<TAB>text` adds one after it.
: > "$T/edits"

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

# The milestones, in order, while no GitHub call has failed.
n=$(jq length "$T/ms.json")
i=0
while [ "$i" -lt "$n" ] && [ "$FAILED" = 0 ]; do
    jq -c --argjson i "$i" '.[$i]' "$T/ms.json" > "$T/m.json"
    i=$((i + 1))
    TAGV=$(jq -r .tag "$T/m.json")
    ISSUE=$(jq -r .issue "$T/m.json")
    if ri_pointer_ok "$ISSUE"; then
        echo "unchanged $ISSUE"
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
    # Only a pair of one visibility, public or private, is created here.
    if [ "$TVIS" != "$ROADMAP_VIS" ]; then
        echo "refused $TAGV visibility -- edit the **Issue:** line of $TAGV to name a repository this roadmap may record"
        REFUSED=1; continue
    fi
    jq -r '.outcome, "", "Evidence:", (.evidence[] | "- " + .)' "$T/m.json" > "$T/m.body"
    if CHILD=$(create "$TARGET" "$(jq -r .title "$T/m.json")" "$T/m.body") && [ -n "$CHILD" ]; then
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
[ "$REFUSED" = 0 ] || exit 2
exit 0
