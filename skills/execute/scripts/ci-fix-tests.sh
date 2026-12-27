#!/usr/bin/env bash
# ci-fix-tests.sh -- has every test change on the shared branch been judged by
# a /work-on run's panels?
# Part of the execute skill
#
# ci_monitor's ci_fix_tests_judged gate runs it through pr-head-tests.sh, and
# koto holds every way on for an open pull request until it exits 0. A CI fix /execute makes on
# the shared PR is committed after every child reached `done`, so no panel of
# any child saw it. A fix that edits production files only is fine as it is.
# A fix that edits a test has to go through a fix round of the step's /work-on
# run (`fix-round.sh start --from <child>`), whose panels judge the test and
# whose counting gate then records the head it counted at. This script is how
# ci_monitor tells the two apart.
#
# Usage: ci-fix-tests.sh <execute session> [--head <sha>] [--default <rev>]
#                        [--child-for <path>]
#
#   --head     the commit to judge, the checkout's HEAD without it. "HEAD" below
#              means this commit.
#   --default  where the default branch stood, without it the branch as it is
#              now. pr-head-tests.sh names it for a merged pull request, whose
#              commits the default branch may already hold.
#   --child-for  judge nothing: print the child a fix round for <path> starts
#              from, and exit 0. It is the child whose stretch holds the newest
#              commit that changed the path, else the child counted closest to
#              HEAD. It goes by the commits, not by a child's
#              changed_paths.txt, which says what one lap of that child
#              recorded. With no counted child it exits 2.
#
# Counting is by stretch. Each child of the session (`koto workflows
# --children`, which lists every fix round too, since a round is started under
# the run's parent) that recorded a `counted_head` covers the commits from its
# own start, its `impl_base` key, to that head. A step that ran in its own
# worktree was rebased when it landed, so the `base` and `counted` of its
# step_group.jsonl `landed` record stand in for the two, and a step recorded as
# stopped is skipped (see step-group.sh). A landed step with no `counted` has no
# stretch of its own: the fix round it landed through covers its commits, and
# without one nothing says which of them its panels saw. A commit in no stretch
# is one no child's panels saw.
#
# The commits read are the shared branch's own, oldest first: HEAD's
# first-parent line down to where it left the default branch. For each test
# file they change, the script keeps the content last judged and whether the
# file stands at it:
#
#   - a change inside a stretch is judged, unless the file stood at content
#     nobody judged where the stretch starts: its panels read the diff from
#     there to its end, so only ending at the judged content clears the file
#   - a change outside every stretch is unjudged, until a later commit puts the
#     judged content back
#   - a merge of the default branch outside every stretch brings in tests that
#     were judged there, so they count as judged; a test the merge's own author
#     changed (`git show --remerge-diff` names it, one resolved to either side
#     included) is unjudged until a later stretch that starts with it at
#     either side's content changes it
#
# So a late edit is cleared by restoring the file, and by a fix round when the
# edit is wanted: restore it, start the round, commit it inside the round.
#
# What is a test is said by the `review_level_rules.tsv` copy of the child
# counted closest to HEAD, or, when it has none, by the effective rules
# `review-level.sh rules` prints (the shipped rules plus the repository's own,
# as init would store them).
#
# It only reads: no koto context write, no git write, nothing to GitHub.
#
# Exit codes:
#   0  every test file the branch changed stands at judged content
#   1  one or more don't; each is printed as `untested: <path>`
#   2  could not decide: a counted child's start or head is missing, isn't 40
#      hex, names no commit or isn't in HEAD's history, a landed step's counted
#      commit isn't known and no round covers its commits, no default branch
#      resolves, a koto read failed, or a git read failed
#   64 usage
#
# Requires: bash 3.2+, jq, koto, git. Written without `set -e`.

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=step-child.sh
. "$HERE/step-child.sh" || exit 2
PLUGIN_ROOT_SELF=$(cd "$HERE/../../.." && pwd)
REVIEW_LEVEL="$PLUGIN_ROOT_SELF/skills/work-on/scripts/review-level.sh"
COUNTED_KEY=counted_head
START_KEY=impl_base
RULES_KEY=review_level_rules.tsv
GROUP_KEY=step_group.jsonl

usage() { echo "usage: ci-fix-tests.sh <execute session> [--head <sha>] [--default <rev>] [--child-for <path>]" >&2; exit 64; }
undecided() { echo "ci-fix-tests: $*" >&2; exit 2; }

[ $# -ge 1 ] || usage
SESSION=$1
shift
AT=HEAD MAIN="" CHILD_FOR=""
while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || usage
    case "$1=$2" in
        --head=|--default=|--child-for=|--*=-*) usage ;;
        --head=*) AT=$2 ;;
        --default=*) MAIN=$2 ;;
        --child-for=*) CHILD_FOR=$2 ;;
        *) usage ;;
    esac
    shift 2
done
case "$SESSION" in
    ''|-*|*..*|*[!A-Za-z0-9._-]*) usage ;;
esac

command -v jq >/dev/null 2>&1 || undecided "jq is not on PATH"
command -v koto >/dev/null 2>&1 || undecided "koto is not on PATH"

# shellcheck source=../../../scripts/lib/test-classify.sh
. "$PLUGIN_ROOT_SELF/scripts/lib/test-classify.sh" || undecided "cannot load scripts/lib/test-classify.sh"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/ci-fix-tests.XXXXXX") || undecided "could not create a temporary directory"
trap 'rm -rf "$WORK"' EXIT

HEAD=$(git rev-parse -q --verify "$AT^{commit}" 2>/dev/null) || undecided "$AT names no commit"

koto workflows --children "$SESSION" > "$WORK/children.json" 2> "$WORK/koto.err" \
    || undecided "koto workflows --children $SESSION failed: $(tail -n 1 "$WORK/koto.err")"
jq -e 'type == "array" and all(.[]; (.name | type) == "string")' "$WORK/children.json" >/dev/null 2>&1 \
    || undecided "koto workflows --children $SESSION did not answer a list of sessions"
jq -r '.[].name' "$WORK/children.json" > "$WORK/children.txt"

# /execute's concurrent steps (scripts/step-group.sh): a step cut into its own
# worktree counts on its step branch, and `land` then rebases that branch onto
# the shared one, so the counted_head its child recorded is not on the shared
# branch. The step's `landed` record in the run's step_group.jsonl names where
# the same commits start and where that head is on the shared branch, and the
# two stand in for the child's own. A step recorded as stopped landed nothing, so its child is
# skipped.
koto context exists "$SESSION" "$GROUP_KEY" >/dev/null 2>"$WORK/koto.err" < /dev/null
rc=$?
case "$rc" in
    0) koto context get "$SESSION" "$GROUP_KEY" > "$WORK/group.jsonl" 2>"$WORK/koto.err" < /dev/null \
           || undecided "koto context get $SESSION $GROUP_KEY failed: $(tail -n 1 "$WORK/koto.err")" ;;
    1) : > "$WORK/group.jsonl" ;;
    *) undecided "koto context exists $SESSION $GROUP_KEY failed (exit $rc): $(tail -n 1 "$WORK/koto.err")" ;;
esac
jq -es 'all(type == "object")' "$WORK/group.jsonl" > "$WORK/group.ok" 2>&1 \
    || undecided "$GROUP_KEY in $SESSION is not JSON lines"

# commit_of <child> <what> <sha>: exits 2 unless <sha> is 40 lowercase hex and
# names a commit in HEAD's history.
commit_of() {
    case "$3" in
        *[!0-9a-f]*|'') undecided "$1 recorded a $2 that isn't 40 hex" ;;
    esac
    [ "${#3}" -eq 40 ] || undecided "$1 recorded a $2 that isn't 40 hex"
    git cat-file -e "$3^{commit}" 2>/dev/null || undecided "$1's $2 $3 names no commit here"
    git merge-base --is-ancestor "$3" "$HEAD" 2>/dev/null || undecided "$1's $2 $3 is not an ancestor of HEAD"
}

# child_key <child> <key>: VALUE is the key without whitespace, empty when the
# child has none.
VALUE=""
child_key() {
    VALUE=""
    koto context exists "$1" "$2" >/dev/null 2>"$WORK/koto.err" < /dev/null
    case $? in
        0) ;;
        1) return 0 ;;
        *) undecided "koto context exists $1 $2 failed: $(tail -n 1 "$WORK/koto.err")" ;;
    esac
    VALUE=$(koto context get "$1" "$2" 2>"$WORK/koto.err" < /dev/null) \
        || undecided "koto context get $1 $2 failed: $(tail -n 1 "$WORK/koto.err")"
    VALUE=$(printf '%s' "$VALUE" | tr -d '[:space:]')
}

# The stretches: $WORK/covered lists every commit in one, with its child.
NEWEST_CHILD="" NEWEST_DIST=""
: > "$WORK/covered"
: > "$WORK/uncounted"
while IFS= read -r child; do
    [ -n "$child" ] || continue
    child_key "$child" "$COUNTED_KEY"
    end=$VALUE
    [ -n "$end" ] || continue
    start="" start_name=$START_KEY end_name=$COUNTED_KEY landed=""
    step=$(sc_step "$(cat "$WORK/children.json")" "$child") \
        || undecided "could not read which step $child belongs to"
    if [ -n "$step" ] && [ -s "$WORK/group.jsonl" ]; then
        last=$(jq -rs --arg s "$step" '[.[] | select(.step == $s and (.event == "landed" or .event == "stopped"))]
            | (.[-1] // {}) | "\(.event // "")=\(.base // "")=\(.counted // "")=\(.head // "")"' "$WORK/group.jsonl") \
            || undecided "could not read step $step's record in $GROUP_KEY"
        case "$last" in
            stopped=*) continue ;;
            landed=*)
                landed=1 start_name="landed base" end_name="landed counted commit"
                last=${last#landed=}
                start=${last%%=*} last=${last#*=}
                end=${last%%=*} head=${last#*=}
                ;;
        esac
    fi
    if [ -z "$landed" ]; then
        child_key "$child" "$START_KEY"
        start=$VALUE
    fi
    [ -n "$start" ] || undecided "$child recorded no $start_name, so nothing says where its commits start"
    commit_of "$child" "$start_name" "$start"
    if [ -z "$end" ]; then
        commit_of "$child" "landed head" "$head"
        printf '%s %s %s %s\n' "$child" "$step" "$start" "$head" >> "$WORK/uncounted"
        continue
    fi
    commit_of "$child" "$end_name" "$end"
    git rev-list "$start..$end" > "$WORK/stretch" 2>/dev/null || undecided "could not list the commits from $start to $end"
    awk -v c="$child" '{ print $1 "\t" c }' "$WORK/stretch" >> "$WORK/covered"
    dist=$(git rev-list --count "$end..$HEAD" 2>/dev/null) || undecided "could not count the commits from $end to HEAD"
    if [ -z "$NEWEST_DIST" ] || [ "$dist" -lt "$NEWEST_DIST" ]; then
        NEWEST_CHILD=$child NEWEST_DIST=$dist
    fi
done < "$WORK/children.txt"

if [ -n "$CHILD_FOR" ]; then
    [ -n "$NEWEST_CHILD" ] || undecided "no child recorded a $COUNTED_KEY"
    git log --first-parent --diff-merges=first-parent --format=%H "$HEAD" -- ":(top,literal)$CHILD_FOR" > "$WORK/touched" 2>"$WORK/git.err" \
        || undecided "could not read the commits that changed $CHILD_FOR: $(head -c 300 "$WORK/git.err")"
    owner=$(LC_ALL=C awk 'FILENAME == ARGV[1] { child[$1] = $2; next } $1 in child { print child[$1]; exit }' "$WORK/covered" "$WORK/touched") \
        || undecided "could not match the commits that changed $CHILD_FOR to a child"
    printf '%s\n' "${owner:-$NEWEST_CHILD}"
    exit 0
fi

while read -r child step start head; do
    git rev-list "$start..$head" > "$WORK/stretch" 2>/dev/null || undecided "could not list the commits from $start to $head"
    LC_ALL=C awk 'FILENAME == ARGV[1] { covered[$1]; next } !($1 in covered) { exit 1 }' "$WORK/covered" "$WORK/stretch" \
        || undecided "step $step landed with no record of which commits $child counted, and no fix round covers them"
done < "$WORK/uncounted"

rc=1
if [ -n "$NEWEST_CHILD" ]; then
    koto context exists "$NEWEST_CHILD" "$RULES_KEY" >/dev/null 2>"$WORK/koto.err" < /dev/null
    rc=$?
fi
case "$rc" in
    0) koto context get "$NEWEST_CHILD" "$RULES_KEY" > "$WORK/rules" 2>"$WORK/koto.err" < /dev/null \
           || undecided "koto context get $NEWEST_CHILD $RULES_KEY failed: $(tail -n 1 "$WORK/koto.err")" ;;
    # No stored copy: the effective rules, as init would store them. A
    # non-zero exit is an unreadable rules file.
    1) bash "$REVIEW_LEVEL" rules > "$WORK/rules" 2>/dev/null || undecided "cannot read the effective rules from $REVIEW_LEVEL rules" ;;
    *) undecided "koto context exists $NEWEST_CHILD $RULES_KEY failed (exit $rc): $(tail -n 1 "$WORK/koto.err")" ;;
esac
GLOBS=$(awk -F '\t' '$1 == "class" && $2 == "test" && $3 != "" { print $3 }' "$WORK/rules")
[ -n "$GLOBS" ] || undecided "the rules have no test class"

[ -n "$MAIN" ] || MAIN=$(_tc_default_ref)
[ -n "$MAIN" ] || undecided "no default branch resolves, so nothing says where the shared branch left it"

# The branch's own commits, oldest first, each followed by what it changed
# against its first parent. A rename is a deletion and an addition, so both
# paths are read. Without -z, git quotes a path that holds a control character,
# a quote or a backslash; the quoted form is one line and still names one path.
G() { git -c core.quotePath=false -c log.showSignature=false "$@"; }
G log --first-parent --reverse --diff-merges=first-parent --raw --no-abbrev --no-renames \
    --format='commit %H %P' "$HEAD" "^$MAIN" > "$WORK/log" 2>"$WORK/git.err" \
    || undecided "could not read the shared branch's commits: $(head -c 300 "$WORK/git.err")"

# The tests among the paths they changed.
LC_ALL=C awk -F '\t' '/^:/ { print $2 }' "$WORK/log" | LC_ALL=C sort -u > "$WORK/paths"
while IFS= read -r path; do
    bare=${path#\"}
    ! _tc_is_test "${bare%\"}" "$GLOBS" || printf '%s\n' "$path"
done < "$WORK/paths" > "$WORK/tests"

# The merges of the default branch no stretch holds, one per line in mains,
# and in resolved each path the merge's author changed, with the content the
# default branch's side had. A merge of anything else is read as an ordinary
# commit, so what it brings in is unjudged.
: > "$WORK/mains"
: > "$WORK/resolved"
LC_ALL=C awk 'FILENAME == ARGV[1] { covered[$1]; next }
    $1 == "commit" && NF == 4 && !($2 in covered) { print $2, $4 }' "$WORK/covered" "$WORK/log" > "$WORK/merges"
while read -r merge other; do
    git merge-base --is-ancestor "$other" "$MAIN" 2>/dev/null || continue
    echo "$merge" >> "$WORK/mains"
    G show --remerge-diff --name-only --no-renames --format= "$merge" > "$WORK/names" 2>"$WORK/git.err" \
        || undecided "could not read what the merge $merge resolved: $(head -c 300 "$WORK/git.err")"
    G diff-tree -r --raw --no-abbrev --no-renames "$other" "$merge" > "$WORK/theirs" 2>"$WORK/git.err" \
        || undecided "could not compare the merge $merge with the default branch: $(head -c 300 "$WORK/git.err")"
    LC_ALL=C awk -F '\t' -v m="$merge" 'FILENAME == ARGV[1] { split($1, f, " "); side[$2] = substr(f[1], 2) f[3]; next }
        $0 != "" { print m "\t" (($0 in side) ? side[$0] : "same") "\t" $0 }' "$WORK/theirs" "$WORK/names" >> "$WORK/resolved" \
        || undecided "could not list what the merge $merge resolved"
    # A test resolved to the branch's own side isn't in the log's changes.
    while IFS= read -r path; do
        bare=${path#\"}
        ! _tc_is_test "${bare%\"}" "$GLOBS" || printf '%s\n' "$path"
    done < "$WORK/names" >> "$WORK/tests"
done < "$WORK/merges"

if [ ! -s "$WORK/tests" ]; then
    echo "judged: the shared branch changes no test file up to $HEAD"
    exit 0
fi

# One pass over the log. A file's content is its mode and blob id; judged[p]
# is the content last judged. bad[p] is 0 when the file stands at it and 1 when
# it doesn't. It is 2 after a merge's author changed the file: a stretch that
# starts with it at the content either side had (ready[p]) then has to change
# it. held[s, p] marks a test that stood at neither where stretch s starts: no
# change s makes to it is judged, whatever its commits do on the way.
LC_ALL=C awk -F '\t' '
    function flush(   p, new, i, n, s, seen, in_stretch) {
        n = split(covered[id], in_stretch, "\t")
        for (i = 1; i < n; i++) {
            s = in_stretch[i]
            if (s in begun) continue
            begun[s]
            for (p in bad) if (bad[p] == 1 || (bad[p] == 2 && !ready[p])) held[s, p]
        }
        for (p in res) {
            if (!(p in test)) continue
            new = (p in now) ? now[p] : (p in cur) ? cur[p] : "same"
            if (!(p in judged)) judged[p] = (p in was) ? was[p] : new
            ours[p] = judged[p]
            theirs[p] = (res[p] == "same") ? new : res[p]
            ready[p] = (!bad[p] && new == ours[p]) || new == theirs[p]
            bad[p] = 2
            cur[p] = new
            delete now[p]
        }
        for (p in now) {
            new = now[p]
            # A resolution to the branch side of a file the branch had not
            # changed before is known by no id until the next change.
            if (ours[p] == "same") ours[p] = was[p]
            if (!(p in judged) || judged[p] == "same") judged[p] = was[p]
            seen = 0
            for (i = 1; i < n; i++) if (!((in_stretch[i], p) in held)) seen = 1
            if (seen) { bad[p] = 0; judged[p] = new }
            else if (bad[p] == 2) ready[p] = (new == ours[p] || new == theirs[p])
            else if (kind == "main" && !bad[p]) judged[p] = new
            else bad[p] = (new != judged[p])
            cur[p] = new
        }
        split("", now); split("", was); split("", res)
    }
    FILENAME == ARGV[1] { covered[$1] = covered[$1] $2 "\t"; next }
    FILENAME == ARGV[2] { mains[$1]; next }
    FILENAME == ARGV[3] { test[$0]; next }
    FILENAME == ARGV[4] { resolved[$1] = resolved[$1] $2 "\t" $3 "\n"; next }
    /^commit / {
        flush()
        split($0, c, " ")
        id = c[2]
        kind = (c[2] in covered) ? "covered" : (c[2] in mains) ? "main" : "own"
        if (kind == "main") {
            n = split(resolved[c[2]], r, "\n")
            for (i = 1; i < n; i++) { split(r[i], f, "\t"); res[f[2]] = f[1] }
        }
        next
    }
    /^:/ && ($2 in test) { split($1, f, " "); was[$2] = substr(f[1], 2) f[3]; now[$2] = f[2] f[4] }
    END { flush(); for (p in bad) if (bad[p]) print p }' \
    "$WORK/covered" "$WORK/mains" "$WORK/tests" "$WORK/resolved" "$WORK/log" > "$WORK/bad" \
    || undecided "could not follow the test files through the shared branch's commits"

if [ ! -s "$WORK/bad" ]; then
    echo "judged: every test file the shared branch changes up to $HEAD stands at content a child's panels judged"
    exit 0
fi
LC_ALL=C sort "$WORK/bad" | LC_ALL=C sed 's/[[:cntrl:]]/?/g; s/^/untested: /'
echo "ci-fix-tests: no child's panels judged these test files as they stand; restore each one, then start a fix round and commit the change inside it" >&2
exit 1
