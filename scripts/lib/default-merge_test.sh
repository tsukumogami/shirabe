#!/usr/bin/env bash
# default-merge_test.sh: tests for scripts/lib/default-merge.sh's
# fold_default_merge, the base a diff measures a branch's own change from
# when the branch merged the default branch after it, default_branch_tip, the commit
# that branch is at, and own_difference, which says whether that change to one file
# is the same at two commits.
#
# Usage: bash scripts/lib/default-merge_test.sh
#
# Builds throwaway git repositories under a temporary directory and touches
# nothing else: no network, no koto.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=default-merge.sh
. "$HERE/default-merge.sh"

PASS_COUNT=0
FAIL_COUNT=0
ok() { PASS_COUNT=$((PASS_COUNT + 1)); echo "PASS: $1"; }
bad() { FAIL_COUNT=$((FAIL_COUNT + 1)); echo "FAIL: $1"; }

ROOT=$(mktemp -d "${TMPDIR:-/tmp}/default-merge-test.XXXXXX") || exit 1
trap 'rm -rf "$ROOT"' EXIT
export HOME="$ROOT/home"
# git would read its attributes and settings from there instead of $HOME.
unset XDG_CONFIG_HOME
export GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME"
git config --global user.name t
git config --global user.email t@example.com
git config --global init.defaultBranch main
git config --global commit.gpgsign false

# repo <name>: a repository with main at one commit and a branch `work` with
# one commit of its own; sets R and BASE (main's commit, where work forked).
repo() {
    R="$ROOT/$1"
    git init -q "$R"
    (cd "$R" && seq 1 10 > a.txt && git add a.txt && git commit -q -m init) || exit 1
    BASE=$(git -C "$R" rev-parse HEAD)
    (cd "$R" && git checkout -q -b work && echo own > own.txt && git add own.txt && git commit -q -m own) || exit 1
}

# main_moves <file>: main commits 300 lines to <file>.
main_moves() {
    (cd "$R" && git checkout -q main && seq 1 300 > "$1" && git add "$1" && git commit -q -m main-moves \
        && git checkout -q work) >/dev/null 2>&1
}

# own_paths <base>: the paths the diff from <base> to HEAD names, one line.
own_paths() {
    git -C "$R" diff --name-only "$1" HEAD | tr '\n' ' '
}

fold() {
    (cd "$R" && fold_default_merge "$1" && printf '%s %s\n' "$FOLDED_BASE" "$FOLDED_DEFAULT")
}

# default_branch_tip and default_merge_base read the same ref, whichever that is. Most
# refs here are at a commit HEAD's history holds, so both print it; for one that has
# moved past HEAD's history the third argument is the merge base.
# tip_is <name> <tip> [<merge base>]
tip_is() {
    local tip mb want_mb="${3-$2}"
    tip=$(cd "$R" && default_branch_tip)
    mb=$(cd "$R" && default_merge_base)
    if [ "$tip" = "$2" ] && [ "$mb" = "$want_mb" ]; then
        ok "default_branch_tip: $1"
    else
        bad "default_branch_tip: $1: tip [$tip] merge base [$mb] expected [$2] and [$want_mb]"
    fi
}
repo tips
(cd "$R" && git commit -q --allow-empty -m two && git commit -q --allow-empty -m three) || exit 1
tip_is "local main when the clone has nothing from origin" "$BASE"
git -C "$R" update-ref refs/remotes/origin/main HEAD~2
tip_is "origin/main before local main" "$(git -C "$R" rev-parse HEAD~2)"
git -C "$R" update-ref refs/remotes/origin/trunk HEAD~1
git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk
tip_is "what origin/HEAD names before origin/main" "$(git -C "$R" rev-parse HEAD~1)"
# A git call that fails isn't a branch that isn't there: another ref's commit would be a
# wrong answer.
for call in symbolic-ref cat-file merge-base; do
    rc=0
    tip=$(cd "$R" && git() { [ "$1" != "$call" ] || return 128; command git "$@"; } && default_branch_tip) || rc=$?
    if [ "$rc" = 1 ] && [ -z "$tip" ]; then
        ok "default_branch_tip: git $call failing gives no tip, and 1"
    else
        bad "default_branch_tip: git $call failing gives no tip, and 1: exit $rc, tip [$tip]"
    fi
done
# asked <name> <exit> <printed> <arg>...: what ask_merge_base answers.
asked() {
    local name="$1" want="$2" printed="$3" got rc=0
    shift 3
    got=$(cd "$R" && ask_merge_base "$@" 2>/dev/null) || rc=$?
    if [ "$rc" = "$want" ] && [ "$got" = "$printed" ]; then
        ok "ask_merge_base: $name"
    else
        bad "ask_merge_base: $name: exit $rc, printed [$got], expected $want and [$printed]"
    fi
}
# git_says <exit> <stderr line>: git merge-base, for the next questions, prints the line
# and exits so. Every other call is git's own.
git_says() {
    SAYS_RC=$1 SAYS=$2
    git() {
        [ "$1" = merge-base ] || { command git "$@"; return; }
        echo "$SAYS" >&2; echo "$BASE"; return "$SAYS_RC"
    }
}
asked "yes" 0 "" --is-ancestor HEAD~1 HEAD
asked "no" 1 "" --is-ancestor HEAD HEAD~1
asked "the merge base" 0 "$(git -C "$R" rev-parse HEAD~1)" HEAD HEAD~1
git_says 0 "warning: anything at all"
asked "a yes with a warning stays a yes" 0 "$BASE" HEAD main
git_says 128 "fatal: Not a valid object name"
asked "git's own failure stays one" 128 "$BASE" HEAD main
# A no with something on stderr is one when git can read the whole history, whatever the
# words are, and no answer when a commit isn't there, as far back as it may be.
git_says 1 "error: Could not read $BASE"
asked "a no stands when every commit can be read" 1 "$BASE" HEAD main
asked "and with --is-ancestor" 1 "$BASE" --is-ancestor HEAD main
asked "and with --all" 1 "$BASE" --all HEAD main
FIRST=$(command git -C "$R" rev-list --max-parents=0 HEAD | head -n 1)
GONE="$R/.git/objects/$(printf '%s' "$FIRST" | cut -c1-2)/$(printf '%s' "$FIRST" | cut -c3-)"
mv "$GONE" "$R/.git/gone" || exit 1
git_says 1 "warning: anything at all"
asked "a no is no answer when the first commit isn't there" 2 "$BASE" HEAD main
asked "nor with --is-ancestor" 2 "$BASE" --is-ancestor HEAD main
asked "nor with --all" 2 "$BASE" --all HEAD main
mv "$R/.git/gone" "$GONE" || exit 1
unset -f git
# Repositories where git writes to stderr on every call, with nothing wrong.
echo "$R/no-such-objects" > "$R/.git/objects/info/alternates"
asked "a no with a stale line in alternates" 1 "" --is-ancestor HEAD HEAD~1
: > "$R/HEAD"
asked "and with a file named HEAD in the folder" 1 "" --is-ancestor HEAD HEAD~1
rm "$R/HEAD"
rm "$R/.git/objects/info/alternates"
GIT_TRACE=1 asked "a no with GIT_TRACE set" 1 "" --is-ancestor HEAD HEAD~1
git -C "$R" update-ref refs/heads/HEAD "$BASE"
asked "a no with a branch named HEAD" 1 "" --is-ancestor HEAD HEAD~1
git -C "$R" update-ref -d refs/heads/HEAD
mkdir -p "$R/.git/info"
git -C "$R" rev-list --parents -n 1 HEAD > "$R/.git/info/grafts"
asked "a no with a grafts file" 1 "" --is-ancestor HEAD HEAD~1
rm "$R/.git/info/grafts"
AHEAD=$(git -C "$R" commit-tree -m ahead -p HEAD~1 "HEAD^{tree}")
git -C "$R" update-ref refs/remotes/origin/trunk "$AHEAD"
tip_is "a default branch with a commit HEAD lacks" "$AHEAD" "$(git -C "$R" rev-parse HEAD~1)"
git -C "$R" update-ref refs/remotes/origin/trunk "$(git -C "$R" commit-tree -m unrelated "HEAD^{tree}")"
tip_is "local main when origin's branch shares no history" "$BASE"
git -C "$R" branch -q -D main
tip_is "nothing, not origin/main, when origin's branch shares no history and there is no local main" ""
git -C "$R" branch -q main refs/remotes/origin/trunk
tip_is "nothing when local main shares no history either" ""

# No merge of main: the base stands.
repo plain
main_moves docs.md
read -r fb fd <<<"$(fold "$BASE")"
[ "$fb" = "$BASE" ] && [ -z "${fd:-}" ] \
    && ok "main moved but was not merged: the base stands" || bad "unmerged: [$fb] [${fd:-}]"

# A merge of main after the base: folded, and the diff is the branch's own.
repo merged
main_moves docs.md
(cd "$R" && git merge -q --no-ff --no-edit main && echo more >> own.txt && git commit -q -am more) >/dev/null 2>&1
MAIN_TIP=$(git -C "$R" rev-parse main)
read -r fb fd <<<"$(fold "$BASE")"
[ "$fb" != "$BASE" ] && [ "${fd:-}" = "$MAIN_TIP" ] \
    && ok "a merge of main after the base: folded, naming main's commit" || bad "merged: [$fb] [${fd:-}]"
[ "$(cd "$R" && own_paths "$fb")" = "own.txt " ] \
    && ok "a merge of main after the base: the diff from the fold is the branch's own" \
    || bad "merged paths: [$(cd "$R" && own_paths "$fb")]"
[ "$(cd "$R" && own_paths "$BASE")" = "docs.md own.txt " ] \
    && ok "a merge of main after the base: the raw base still counts main's file (the bug's shape)" \
    || bad "raw paths: [$(cd "$R" && own_paths "$BASE")]"
read -r fb2 _ <<<"$(fold "$BASE")"
[ "$fb2" = "$fb" ] && ok "the fold is the same commit on the same inputs" || bad "fold not stable: $fb vs $fb2"

# A base that already holds the merged main stands.
MERGE=$(git -C "$R" rev-parse HEAD~1)
read -r fb fd <<<"$(fold "$MERGE")"
[ "$fb" = "$MERGE" ] && [ -z "${fd:-}" ] \
    && ok "a base past the merge: the base stands" || bad "past merge: [$fb] [${fd:-}]"

# origin/main is preferred over local main when it exists.
repo origin
main_moves docs.md
(cd "$R" && git update-ref refs/remotes/origin/main main && git merge -q --no-ff --no-edit main) >/dev/null 2>&1
(cd "$R" && git checkout -q main && git reset -q --hard "$BASE" && git checkout -q work) >/dev/null 2>&1
read -r fb fd <<<"$(fold "$BASE")"
[ "${fd:-}" = "$(git -C "$R" rev-parse origin/main)" ] && [ "$(cd "$R" && own_paths "$fb")" = "own.txt " ] \
    && ok "origin/main is read before local main" || bad "origin: [$fb] [${fd:-}]"

# An origin/main that shares no history with HEAD: local main is read instead,
# and its merge is folded (#1715).
repo orphan
main_moves docs.md
(cd "$R" && git merge -q --no-ff --no-edit main \
    && git update-ref refs/remotes/origin/main \
        "$(git commit-tree -m orphan "$(git hash-object -t tree -w /dev/null)")") >/dev/null 2>&1
read -r fb fd <<<"$(fold "$BASE")"
[ "${fd:-}" = "$(git -C "$R" rev-parse main)" ] && [ "$(cd "$R" && own_paths "$fb")" = "own.txt " ] \
    && ok "an origin/main with no shared history falls back to local main" || bad "orphan origin: [$fb] [${fd:-}]"

# HEAD on the default branch itself: folding would hide the work.
repo onmain
(cd "$R" && git checkout -q main && git merge -q --ff-only work) >/dev/null 2>&1
read -r fb fd <<<"$(fold "$BASE")"
[ "$fb" = "$BASE" ] && [ -z "${fd:-}" ] \
    && ok "HEAD in the default branch: the base stands" || bad "on main: [$fb] [${fd:-}]"

# A merge that conflicts with the base: the base stands, counting what the
# merge brought in. The base is the branch's own commit (a panel's last head),
# which edits the file main then edits too.
repo conflict
OWN=$(git -C "$R" rev-parse work)
(cd "$R" && git checkout -q main && echo main-side > own.txt && git add own.txt && git commit -q -m clash \
    && git checkout -q work && { git merge -q --no-edit main || true; } && git checkout -q --ours own.txt \
    && git add own.txt && git commit -q --no-edit) >/dev/null 2>&1
read -r fb fd <<<"$(fold "$OWN")"
[ "$fb" = "$OWN" ] && [ -z "${fd:-}" ] \
    && ok "a conflicting merge: the base stands" || bad "conflict: [$fb] [${fd:-}]"

# No default branch at all, and an empty base.
repo nomain
(cd "$R" && git branch -q -m main trunk) >/dev/null 2>&1
read -r fb fd <<<"$(fold "$BASE")"
[ "$fb" = "$BASE" ] && [ -z "${fd:-}" ] && ok "no default branch: the base stands" || bad "no main: [$fb] [${fd:-}]"
read -r fb fd <<<"$(fold "")"
[ -z "${fb:-}" ] && [ -z "${fd:-}" ] && ok "an empty base stays empty" || bad "empty: [${fb:-}] [${fd:-}]"

# ----------------------------------------------------------- own_difference ---
#
# The base every case starts from: main has t.txt with 20 lines, the branch
# changed line 10, and that commit is the one that was judged (J). main then
# changes the file away from it, unless the case says otherwise.

# A name the shell has to quote, as own_difference removes a directory in it.
export TMPDIR="$ROOT/tmp dir's"
mkdir -p "$TMPDIR"

# branch <name>: the repository of a case, at J on `work`.
branch() {
    R="$ROOT/od-$1"
    git init -q "$R"
    (cd "$R" && seq 1 20 > t.txt && seq 1 5 > other.txt && git add . && git commit -q -m init \
        && git checkout -q -b work && edit_line t.txt 10 "the branch's line" \
        && git commit -q -am own) >/dev/null 2>&1 || bad "$1: setup"
    BASE=$(git -C "$R" rev-parse main)
    J=$(git -C "$R" rev-parse work)
}

# edit_line <file> <n> <text>: in the current directory.
edit_line() {
    awk -v n="$2" -v t="$3" 'NR == n { print t; next } { print }' "$1" > "$1.new" && mv "$1.new" "$1"
}

# on_main <command>...: runs it on main and commits what it did.
on_main() {
    (cd "$R" && git checkout -q main && "$@" && git add -A && git commit -q -m main && git checkout -q work) \
        >/dev/null 2>&1 || bad "main could not commit: $*"
}

# on_work <command>...: the same on the branch.
on_work() {
    (cd "$R" && "$@" && git add -A && git commit -q -m work) >/dev/null 2>&1 || bad "the branch could not commit: $*"
}

merge_main() { (cd "$R" && git merge -q --no-ff --no-edit main) >/dev/null 2>&1 || bad "main does not merge"; }

# beside <name>: the plain case: main changed line 1, merged cleanly.
beside() {
    branch "$1"
    on_main edit_line t.txt 1 "main's line"
    merge_main
}

compare() { own_difference "$R" "${J_AT:-$J}" "${L_AT:-$(git -C "$R" rev-parse HEAD)}" "${M_AT:-$(git -C "$R" rev-parse main)}" "${1:-t.txt}"; }

# answers <label> <answer> <reason> <lines> [<main>]: what the last comparison
# said.
answers() {
    local got="$OWN_DIFF|$OWN_DIFF_REASON|$OWN_DIFF_LINES|$OWN_DIFF_MAIN" want="$2|$3|$4|${5:-touched}"
    if [ "$got" = "$want" ] && { [ "$2" = same ] || [ -n "$OWN_DIFF_WHY" ]; }; then
        ok "own_difference: $1"
    else
        bad "own_difference: $1: got [$got] ($OWN_DIFF_WHY), want [$want]"
    fi
}

# The three answers.
beside same
compare
answers "same: main changed another line of the file" same "" ""
[ "$OWN_DIFF_THEN $OWN_DIFF_NOW" = "$BASE $(git -C "$R" rev-parse main)" ] && [ -z "$OWN_DIFF_WHY" ] \
    && ok "own_difference: names both merge bases, and no reason for same" \
    || bad "own_difference: merge bases [$OWN_DIFF_THEN $OWN_DIFF_NOW] why [$OWN_DIFF_WHY]"

on_work edit_line t.txt 10 "another line"
compare
answers "changed: the branch edited its line after the merge" changed difference 2

own_difference "$R" "$J" 1111111111111111111111111111111111111111 "$(git -C "$R" rev-parse main)" t.txt
answers "can't tell: a commit that isn't there" unknown missing "" unknown

# Where it works from.
beside bare
git clone -q --bare "$R" "$R.git" 2>/dev/null
L_AT=$(git -C "$R" rev-parse work) M_AT=$(git -C "$R" rev-parse main)
R="$R.git"
git -C "$R" symbolic-ref HEAD refs/heads/none
before=$(cd "$R" && find . -type f | sort)
(cd / && compare && [ "$OWN_DIFF" = same ]) \
    && ok "own_difference: a bare repository with no usable HEAD, from another directory" \
    || bad "own_difference: bare repository"
[ "$before" = "$(cd "$R" && find . -type f | sort)" ] \
    && ok "own_difference: writes nothing into the repository" || bad "own_difference: the repository changed"
T_NOW=$(printf '%s\n' "$(git -C "$R" show "$L_AT:t.txt")" "one more" | git -C "$R" hash-object -w --stdin)
T_NOW=$(printf '100644 blob %s\tt.txt\n' "$T_NOW" | git -C "$R" mktree)
own_difference "$R" "$J" "$(git -C "$R" commit-tree -m more -p "$L_AT" "$T_NOW")" "$M_AT" t.txt
answers "a bare repository: changed" changed difference 1
own_difference "$R" "$J" 1111111111111111111111111111111111111111 "$M_AT" t.txt
answers "a bare repository: can't tell" unknown missing "" unknown
own_difference "$R" work "$L_AT" "$M_AT" t.txt
answers "a branch name is not an object id" unknown missing "" unknown
unset L_AT M_AT
own_difference "$ROOT/nowhere" "$J" "$J" "$J" t.txt
answers "no repository" unknown git "" unknown

# History.
beside shallow
git clone -q --depth 1 --no-single-branch "file://$R" "$R-shallow" 2>/dev/null
(cd "$R-shallow" && git fetch -q --depth 1 origin "$J") >/dev/null 2>&1
L_AT=$(git -C "$R" rev-parse work) M_AT=$(git -C "$R" rev-parse main)
R="$R-shallow"
compare
answers "a shallow clone's missing history" unknown missing "" unknown
unset L_AT M_AT

branch rebased
on_main edit_line t.txt 1 "main's line"
(cd "$R" && git rebase -q main) >/dev/null 2>&1
compare
answers "a rebased branch" unknown history "" unknown

branch onmain
on_main edit_line t.txt 1 "main's line"
merge_main
(cd "$R" && git checkout -q main && git merge -q --no-ff --no-edit work && git checkout -q work) >/dev/null 2>&1
compare
answers "the branch merged into main by a merge commit" unknown on-main "" unknown
(cd "$R" && git reset -q --hard "$J" && git checkout -q main && git reset -q --hard "$BASE" \
    && git merge -q --ff-only work && git checkout -q work) >/dev/null 2>&1
on_work edit_line t.txt 1 "a later line"
(cd "$R" && git checkout -q main && git merge -q --ff-only work && git checkout -q work) >/dev/null 2>&1
compare
answers "main fast-forwarded to the branch" unknown on-main "" unknown

branch orphan
O=$(git -C "$R" commit-tree -m orphan "$J^{tree}")
M_AT=$O; compare; unset M_AT
answers "no history shared with main" unknown merge-base "" unknown

branch crossed
on_main edit_line t.txt 1 "main's line"
W1=$(git -C "$R" rev-parse work) M1=$(git -C "$R" rev-parse main)
(cd "$R" && git merge -q --no-ff --no-edit "$M1" && git checkout -q main && git merge -q --no-ff --no-edit "$W1" \
    && git checkout -q work) >/dev/null 2>&1
on_work edit_line other.txt 1 x
on_main edit_line other.txt 5 y
compare
answers "two merge bases" unknown merge-base "" unknown

# Files only one side has or changes.
branch mainonly
on_main edit_line other.txt 1 "main's line"
merge_main
compare other.txt
answers "a file only main changed" same "" "" touched
compare
answers "a file main didn't change" same "" "" untouched
on_work edit_line t.txt 3 "one more"
compare
answers "a file main didn't change and the branch edited again" changed difference 2 untouched

branch added
on_work cp other.txt new.txt
J=$(git -C "$R" rev-parse work)
on_main edit_line t.txt 1 "main's line"
merge_main
compare new.txt
answers "a file the branch added" same "" "" untouched
on_work chmod +x new.txt
compare new.txt
answers "a changed mode on a file the branch added" changed mode unknown untouched
on_work rm new.txt
compare new.txt
answers "a file the branch added, then deleted" changed difference 5 untouched
on_work touch empty.txt
J_AT=$(git -C "$R" rev-parse work) compare empty.txt
answers "an empty file the branch added" same "" "" untouched

branch maingone
on_main rm other.txt
merge_main
compare other.txt
answers "a file only main deleted" same "" "" touched
on_main rm t.txt
(cd "$R" && git merge -q --no-edit main; git add -A; git commit -q --no-edit) >/dev/null 2>&1
compare
answers "a file main deleted and the branch edited" changed conflict 20
on_work chmod +x t.txt
compare
answers "a changed mode on a file main deleted" changed conflict unknown
on_work rm t.txt
compare
answers "a file the merge conflicted in, deleted since" changed conflict 2
[ "$OWN_DIFF_WHY" = "merging the default branch conflicts in it, and it is deleted now" ] \
    && ok "own_difference: a deleted file's text isn't called chosen by hand" \
    || bad "own_difference: a deleted file's reason is [$OWN_DIFF_WHY]"

# What the lines and the replay tell apart.
branch conflict
on_main edit_line t.txt 10 "main's line"
(cd "$R" && git merge -q --no-edit main; edit_line t.txt 10 "both"; git checkout -q --ours t.txt; git add t.txt; git commit -q --no-edit) >/dev/null 2>&1
compare
answers "a conflict someone resolved" changed conflict 2

branch replay
on_main sh -c '{ seq 1 20; echo; seq 1 20; } > t.txt'
merge_main
# The branch's line moves from the first copy to the second in the merge commit.
(cd "$R" && { seq 1 20; echo; seq 1 20; } > t.txt && edit_line t.txt 31 "the branch's line" && git commit -q --amend -a --no-edit) >/dev/null 2>&1
compare
answers "the same lines, where the merge doesn't put them" changed replay 0

branch moved
on_work sh -c 'awk "{ print } NR == 3 { print \"own\" }" t.txt > n && mv n t.txt'
J=$(git -C "$R" rev-parse work)
on_main edit_line t.txt 20 "main's line"
merge_main
on_work sh -c 'grep -v "^own$" t.txt | awk "{ print } NR == 15 { print \"own\" }" > n && mv n t.txt'
compare
answers "a line that moved counts as none" changed moved 0
case "$OWN_DIFF_WHY" in *moved*) ok "own_difference: the reason says the lines moved" ;; *) bad "moved: why [$OWN_DIFF_WHY]" ;; esac

beside repeated
on_work sh -c '{ cat t.txt; echo again; echo again; echo again; } > n && mv n t.txt'
J_AT=$(git -C "$R" rev-parse work)
on_work sh -c '{ grep -v again t.txt; echo again; } > n && mv n t.txt'
compare; unset J_AT
answers "a repeated line counts each time" changed difference 2 untouched

beside signs
on_work sh -c 'grep -v "^5$" t.txt > n && mv n t.txt'
J_AT=$(git -C "$R" rev-parse work)
on_work sh -c 'awk "{ print } /^4\$/ { print 5; print 5 }" t.txt > n && mv n t.txt'
compare; unset J_AT
answers "an added line isn't a removed one" changed difference 2 untouched

beside newline
on_work sh -c 'printf "%s" "$(cat t.txt)" > n && mv n t.txt'
compare
answers "a newline taken off the end" changed difference 2

branch binary
on_main sh -c 'printf "a\\000b" > b.bin'
merge_main
J=$(git -C "$R" rev-parse work)
on_work sh -c 'printf "a\\000c" > b.bin'
compare b.bin
answers "a binary file" changed binary unknown untouched
J_AT=$(git -C "$R" rev-parse work)
on_main edit_line t.txt 1 "main's line"
merge_main
compare b.bin; unset J_AT
answers "a binary file changed the same way at both commits" same "" "" untouched

branch latenul
on_work sh -c '{ seq 1 9000; printf "x\\000y\\n"; } > late.txt'
J=$(git -C "$R" rev-parse work)
on_work sh -c '{ seq 1 9000; printf "x\\000z\\n"; } > late.txt'
compare late.txt
answers "a NUL far into the file" changed binary unknown untouched

beside mode
on_work chmod +x t.txt
compare
answers "a changed mode" changed mode unknown

branch kind
on_main sh -c 'rm other.txt && mkdir other.txt && echo x > other.txt/x'
merge_main
compare other.txt
answers "a directory where the file was" unknown kind "" unknown

# The number of lines is what the two differences don't share, gained and lost
# together. It is 0 for some files that changed: the answer says whether one did.

# again <n>: t.txt with the branch's line and <n> repeated lines at its end.
again() { grep -v '^again$' t.txt > n; yes again | head -n "$1" >> n; mv n t.txt; }

beside gained
on_work again 1
J_AT=$(git -C "$R" rev-parse work)
on_work again 3
compare
answers "a repeated line added once before and three times now counts two" changed difference 2 untouched
on_work edit_line t.txt 10 "another line"
compare; unset J_AT
answers "lines gained and lines lost are added together" changed difference 4 untouched

branch empty
on_work touch empty.txt
compare empty.txt
answers "an empty file added since counts none" changed difference 0 untouched
J=$(git -C "$R" rev-parse work)
on_work git mv empty.txt moved.txt
compare empty.txt
answers "an empty file the branch renamed, by its old name, counts none" changed difference 0 untouched
compare moved.txt
answers "an empty file the branch renamed, by its new name, counts none" changed difference 0 untouched

branch renamed
on_work git mv t.txt moved.txt
compare
answers "a file the branch renamed, by its old name" changed difference 20 untouched
compare moved.txt
answers "a file the branch renamed, by its new name" changed difference 20 untouched

# settled <command>...: merges main, which has to conflict, and commits what the
# command makes of it.
settled() {
    (cd "$R" && ! git merge -q --no-ff --no-edit main && "$@" && git add -A && git commit -q --no-edit) \
        >/dev/null 2>&1 || bad "no conflict to settle: $*"
}

# text <line 10> [<line 11>]: t.txt with these lines.
text() { seq 1 20 > t.txt; edit_line t.txt 10 "$1"; edit_line t.txt 11 "${2:-11}"; }

branch gone
on_work git rm -q t.txt
J=$(git -C "$R" rev-parse work)
on_main chmod +x t.txt
settled git rm -q t.txt
compare
answers "a file the branch deleted and main gave another mode counts none" changed conflict 0

branch neighbours
on_main edit_line t.txt 11 "main's line"
settled text "the branch's line" "main's line"
compare
answers "a conflict settled with the branch's lines as before counts none" changed conflict 0

# Each starts from main changing the branch's own line.
branch clash
on_main edit_line t.txt 10 "main's line"
settled text "a third line"
compare
answers "a conflict settled with other text" changed conflict 4
(cd "$R" && git reset -q --hard "$J")
settled git checkout -q --theirs t.txt
compare
answers "a conflict settled with --theirs" changed conflict 2
for side in ours theirs; do
    (cd "$R" && git reset -q --hard "$J" && git merge -q --no-ff --no-edit -X "$side" main) >/dev/null 2>&1 \
        || bad "merge -X $side does not merge"
    compare
    answers "a conflict merge -X $side settles" changed conflict 2
done

# A conflict is one the replay meets, from the judged commit to main as merged
# now. Where that merges cleanly into the very file that is there, it is `same`.
branch takenback
on_main edit_line t.txt 10 "main's line"
settled text "the branch's line"
compare
answers "a conflict main hasn't taken back" changed conflict 2
on_main edit_line t.txt 10 10
settled text "the branch's line"
compare
answers "a conflict main took back later" same "" "" untouched

branch attribute
on_work sh -c 'echo "t.txt merge=binary" > .gitattributes'
J=$(git -C "$R" rev-parse work)
on_main edit_line t.txt 1 "main's line"
settled sh -c 'seq 1 20 > t.txt'
compare
answers "a conflict only an attribute makes, settled with other text" changed difference 4
(cd "$R" && git reset -q --hard "$J")
both() { text "the branch's line"; edit_line t.txt 1 "main's line"; }
settled both
compare
answers "a conflict only an attribute makes" same "" ""

branch bothbinary
on_main sh -c 'printf "a\\000b" > b.bin'
merge_main
on_work sh -c 'printf "a\\000c" > b.bin'
J=$(git -C "$R" rev-parse work)
on_main sh -c 'printf "a\\000d" > b.bin'
settled git checkout -q --ours b.bin
compare b.bin
answers "a binary file both changed" changed conflict unknown

# Attributes and settings. Each case first shows that plain git is moved by it.
plain() { (cd "$R" && env "$@" git diff-tree -p --unified=0 "$BASE" "$J" -- t.txt); }
beside attributes
CLEAN=$(plain A=1)
on_work sh -c 'echo "* -diff merge=binary" > .gitattributes'
[ "$(plain A=1)" != "$CLEAN" ] || bad "attributes: plain git ignores .gitattributes"
compare
answers "the branch's .gitattributes" same "" ""

beside userattributes
mkdir -p "$HOME/.config/git"
echo '* -diff merge=binary' > "$HOME/.config/git/attributes"
[ "$(plain A=1)" != "$CLEAN" ] || bad "attributes: plain git ignores the user's file"
compare
answers "the user's attributes file" same "" ""
rm "$HOME/.config/git/attributes"
echo '* -diff merge=binary' > "$R/.git/info/attributes"
[ "$(plain A=1)" != "$CLEAN" ] || bad "attributes: plain git ignores info/attributes"
compare
answers "the repository's info/attributes" same "" ""
rm "$R/.git/info/attributes"

cp "$HOME/.gitconfig" "$ROOT/gitconfig"
git config --global core.bigFileThreshold 1
[ "$(plain A=1)" != "$CLEAN" ] || bad "settings: plain git ignores the user's config"
compare
answers "the user's configuration" same "" ""
cp "$ROOT/gitconfig" "$HOME/.gitconfig"
git -C "$R" config core.bigFileThreshold 1
compare
answers "the repository's configuration" same "" ""
git -C "$R" config --unset core.bigFileThreshold

LATER=$(git -C "$R" rev-parse HEAD) MAIN=$(git -C "$R" rev-parse main)
[ "$(plain GIT_DIFF_OPTS=--unified=3)" != "$CLEAN" ] || bad "settings: plain git ignores GIT_DIFF_OPTS"
(export GIT_DIFF_OPTS=--unified=3 GIT_EXTERNAL_DIFF=true GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.bigFileThreshold \
    GIT_CONFIG_VALUE_0=1 GIT_CONFIG_PARAMETERS="'core.bigfilethreshold'='1'" GIT_DIR="$ROOT/od-binary/.git" \
    GIT_OBJECT_DIRECTORY="$ROOT/od-binary/.git/objects" GIT_INDEX_FILE=/nowhere
    own_difference "$R" "$J" "$LATER" "$MAIN" t.txt; [ "$OWN_DIFF" = same ]) 2>/dev/null \
    && ok "own_difference: GIT_* variables of the caller" || bad "own_difference: GIT_* variables of the caller"

git -C "$R" replace "$(git -C "$R" rev-parse HEAD:t.txt)" "$(git -C "$R" rev-parse HEAD:other.txt)" >/dev/null 2>&1
compare
answers "a replaced object" same "" ""

# A git that can't do its part. The stand-in fails or lies for one subcommand.
standin() { # <subcommand> <what it runs instead>
    mkdir -p "$ROOT/standin"
    cat > "$ROOT/standin/git" <<SH
#!/usr/bin/env bash
for a in "\$@"; do [ "\$a" != "$1" ] || { $2; }; done
exec "$(command -v git)" "\$@"
SH
    chmod +x "$ROOT/standin/git"
}
with_standin() { local PATH="$ROOT/standin:$PATH"; compare; }
beside standin
REAL_LATER=$(git -C "$R" rev-parse HEAD)
for how in "exit 129" "echo 'fatal: no' >&2; exit 128" "exit 1" "exit 0" "exit 127"; do
    standin merge-tree "$how"
    L_AT=$REAL_LATER M_AT=$(git -C "$R" rev-parse main) with_standin
    answers "merge-tree that ends with [$how]" unknown merge-tree "" touched
done
standin diff-tree "exit 0"
with_standin
answers "a difference git shows nothing of" unknown silent "" touched
standin diff-tree "echo warning >&2"
with_standin
answers "a git that writes to stderr" unknown git "" touched
standin merge-base "exit 128"
with_standin
answers "a merge base git can't work out" unknown missing "" unknown
standin init "exit 1"
with_standin
answers "no throwaway repository" unknown git "" unknown

# A name none of the four versions has. main left the file itself alone, or changed
# it, and neither may stand for an answer about another name.
branch names
on_work sh -c 'mkdir d && echo in > d/in.txt && echo accent > "$1"' sh "$(printf '\303\251.txt')"
J=$(git -C "$R" rev-parse HEAD)
on_main edit_line t.txt 1 "main's line"
merge_main
compare "$(printf '\303\251.txt')"
answers "a name with a letter beyond ASCII" same "" "" untouched
compare '"\303\251.txt"'
answers "that name quoted as git prints it" unknown missing "" unknown
compare T.txt
answers "a name in other letter case" unknown missing "" unknown
compare no-such-file.txt
answers "a name no version has" unknown missing "" unknown
compare d/in.txt
answers "a file in a directory" same "" "" untouched
compare ./d/in.txt
answers "that file with a dot before its directory" unknown missing "" unknown
compare d//in.txt
answers "that file with two slashes" unknown missing "" unknown
compare d/
answers "a directory's name with a slash, which git answers with what is in it" unknown missing "" unknown

# A name stored decomposed, an e and an accent. On macOS git composes the names it is
# given unless told not to, and the composed one isn't stored.
if [ "$(uname -s)" = Darwin ]; then
    branch decomposed
    NAME=$(printf 'e\314\201.txt')
    # Through the index, so the name is stored as it is whatever the file system does.
    stored() {
        git -c core.precomposeunicode=false update-index --add --cacheinfo "100644,$(git hash-object -w "$1"),$NAME" \
            && git commit -q -m "$1"
    }
    (cd "$R" && stored t.txt) >/dev/null 2>&1 || bad "decomposed: setup"
    J=$(git -C "$R" rev-parse HEAD)
    on_main edit_line t.txt 1 "main's line"
    merge_main
    compare "$NAME"
    answers "a name stored decomposed" same "" "" untouched
else
    echo "SKIP: own_difference: a name stored decomposed: only git on macOS composes the names it is given, and this is $(uname -s)"
fi

# What can't be written may not end in `same`. A write that is lost leaves a file
# empty, and main has the branch's very change here, so nothing but these lines tells
# the two differences apart.
# lost_writes <format>: compare, with each printf whose format starts so failing.
lost_writes() {
    local lost="$1"
    # shellcheck disable=SC2059,SC2329  # called by the function under test
    printf() {
        case "$1" in "$lost"*) return 1 ;; esac
        builtin printf "$@"
    }
    compare
    unset -f printf
}
branch lostbinary
on_work sh -c 'printf "a\000b" > t.txt'
J=$(git -C "$R" rev-parse HEAD)
on_main sh -c 'printf "a\000b" > t.txt'
merge_main
compare
answers "a binary file main changed the same way" changed binary unknown
lost_writes binary
answers "a binary file whose contents can't be noted" unknown git ""
branch lostmode
on_work chmod +x t.txt
J=$(git -C "$R" rev-parse HEAD)
on_main chmod +x t.txt
merge_main
compare
answers "a mode main changed the same way" changed mode unknown
lost_writes mode
answers "a mode that can't be noted" unknown git ""

# Nothing can be written at all, right after another file was `same`. bash 3.2 keeps a
# here-string in a file, so a `read` from one would leave that answer standing.
beside full
LATER=$(git -C "$R" rev-parse HEAD) MAIN=$(git -C "$R" rev-parse main)
compare
answers "before the disk is full" same "" ""
(trap '' XFSZ; ulimit -f 0; own_difference "$R" "$J" "$LATER" "$MAIN" t.txt
    [ "$OWN_DIFF|$OWN_DIFF_REASON|$OWN_DIFF_MAIN" = "unknown|git|unknown" ] && [ -n "$OWN_DIFF_WHY" ]) 2>/dev/null \
    && ok "own_difference: a full disk" || bad "own_difference: a full disk leaves the answer before it standing"
if (trap '' XFSZ; ulimit -f 0; read -r _ <<<y) 2>/dev/null; then
    echo "SKIP: own_difference: a full disk for a here-string: bash $BASH_VERSION keeps none in a file; bash 3.2 does"
fi
! grep -n '<<<' "$HERE/default-merge.sh" \
    && ok "default-merge.sh reads nothing through a here-string" || bad "default-merge.sh reads through a here-string"

[ "${BASH_VERSINFO[0]}" -le 3 ] \
    || echo "SKIP: own_difference: a trap run when its local is gone: bash $BASH_VERSION still has it; bash 3.2 doesn't"
[ -z "$(ls -A "$TMPDIR")" ] \
    && ok "own_difference: leaves no temporary directory behind" || bad "own_difference: left $(ls -A "$TMPDIR")"

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
