# default-merge.sh: sourced, never run. Tells a branch's own change from what a
# merge of the default branch brought in. fold_default_merge sets the merge aside
# when a diff measures the change. own_difference, further down, says whether the
# branch's own change to one file is still the same after the merge;
# panel-scope-late.sh asks it, and default_branch_tip for the commit it takes.
#
# A branch that merges the default branch after the commit a diff starts from
# carries everything that merge brought in, so `git diff <base> HEAD` reports
# the default branch's work as the branch's own. fold_default_merge gives the
# diff a base that already holds that merge, and the diff from it to HEAD is
# the branch's own change again.
#
# fold_default_merge <base>: sets FOLDED_BASE to the commit a diff to HEAD
# starts from, and FOLDED_DEFAULT to the default-branch commit folded into it,
# or "". The default branch is what origin/HEAD names, else origin/main; with
# neither, or no shared history with it, local main. When that branch's
# merge-base with HEAD is already in <base>, or there is none, nothing of the
# default branch came in after <base> and FOLDED_BASE is <base> itself. The
# same holds when HEAD is itself in the default branch (the merge-base is
# HEAD): the work was committed there, and folding it in would hide it. Otherwise
# FOLDED_BASE is a commit whose tree is the clean merge of the two (parents
# <base> and the merge-base, a fixed author and date, so the same inputs give
# the same commit). A merge that conflicts, or that git can't build
# (merge-tree --write-tree needs git 2.38), leaves FOLDED_BASE at <base>,
# which counts what the merge brought in: never less than the branch's own
# change.
#
# review-level.sh, record-changed-paths.sh, panel-scope.sh and review-packet.sh
# source this library and fold with it, so the facts, the changed-paths record,
# the panel round's size and the review packet all measure one change.
#
# Callers run under `set -u`; no function here exits the shell, and each always
# returns 0, but for default_branch_tip, which returns 1 when git couldn't say, and
# ask_merge_base, whose returns its own comment lists.

FOLDED_BASE=""
FOLDED_DEFAULT=""

# default_merge_base: prints the merge-base of HEAD with the default branch, or
# nothing.
default_merge_base() {
    local ref="" mb=""
    ref=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) || ref=""
    if [ -z "$ref" ] && git rev-parse --verify -q "refs/remotes/origin/main^{commit}" >/dev/null 2>&1; then
        ref=origin/main
    fi
    [ -z "$ref" ] || mb=$(git merge-base HEAD "$ref" 2>/dev/null) || mb=""
    if [ -z "$mb" ] && git rev-parse --verify -q "refs/heads/main^{commit}" >/dev/null 2>&1; then
        mb=$(git merge-base HEAD main 2>/dev/null) || mb=""
    fi
    [ -z "$mb" ] || printf '%s\n' "$mb"
    return 0
}

fold_default_merge() {
    local base="$1" mb tree commit
    FOLDED_BASE="$base"
    FOLDED_DEFAULT=""
    [ -n "$base" ] || return 0
    mb=$(default_merge_base)
    [ -n "$mb" ] || return 0
    git merge-base --is-ancestor "$mb" "$base" 2>/dev/null && return 0
    git merge-base --is-ancestor HEAD "$mb" 2>/dev/null && return 0
    tree=$(git merge-tree --write-tree "$base" "$mb" 2>/dev/null) || return 0
    commit=$(GIT_AUTHOR_NAME=work-on GIT_AUTHOR_EMAIL=work-on@localhost \
        GIT_AUTHOR_DATE='2000-01-01T00:00:00+0000' GIT_COMMITTER_NAME=work-on \
        GIT_COMMITTER_EMAIL=work-on@localhost GIT_COMMITTER_DATE='2000-01-01T00:00:00+0000' \
        git commit-tree --no-gpg-sign "$tree" -p "$base" -p "$mb" \
        -m "base with the default branch merged in" </dev/null 2>/dev/null) || return 0
    [ -n "$commit" ] || return 0
    FOLDED_BASE="$commit"
    FOLDED_DEFAULT="$mb"
    return 0
}

# ask_merge_base [--is-ancestor|--all] <commit> <commit>: git merge-base with these
# arguments, for a caller that acts on a `no`. Prints what git prints, and returns:
#
#   0       yes (--is-ancestor), or there is a merge base and it is printed
#   1       no
#   2       git could not say: its no came without reading the whole history
#   other   git's own exit when it fails, 128 as a rule, which is no answer either
#
# When git can't read a commit on its way, it can say so on stderr and still exit 1,
# the exit of its plain no. It also writes to stderr with nothing wrong, on every call
# in some repositories (a stale line in objects/info/alternates, a branch named HEAD),
# so the words can't tell the two apart and aren't looked at. rev-list walks the whole
# history of both commits and fails on one it can't read: where it ends well, the no
# stands. The closing -- keeps it from failing on a file named HEAD, which it could take
# for the commit. What merge-base wrote to stderr is passed on.
ask_merge_base() {
    local rc=0 said
    { said=$(git merge-base "$@" 2>&1 >&3 3>&-); } 3>&1 || rc=$?
    [ -n "$said" ] || return "$rc"
    printf '%s\n' "$said" >&2
    [ "$rc" -eq 1 ] || return "$rc"
    case "$1" in -*) shift ;; esac
    git rev-list --count "$@" -- >/dev/null 2>&1 || return 2
    return 1
}

# default_branch_tip: prints the commit the default branch is at, read from the
# same ref default_merge_base reads, or nothing. The two choose that ref alike and
# have to change together. They differ where a tag or another branch has the same
# short name, since this one reads the full ref, and where a git call fails: this one
# prints nothing and returns 1, since another ref's commit, or none, would be a wrong
# answer.
default_branch_tip() {
    local ref tip rc=0
    # Exit 1 is git's word for an origin/HEAD that isn't there or names no other ref.
    ref=$(git symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null) || rc=$?
    case "$rc" in 0) ;; 1) ref=refs/remotes/origin/main ;; *) return 1 ;; esac
    for ref in "$ref" refs/heads/main; do
        tip=$(printf '%s^{commit}\n' "$ref" | git cat-file --batch-check='%(objectname)' 2>/dev/null) || return 1
        case "$tip" in *' missing') continue ;; ''|*[!0-9a-f]*) return 1 ;; esac
        rc=0
        ask_merge_base HEAD "$tip" >/dev/null 2>&1 || rc=$?
        case "$rc" in 0) printf '%s\n' "$tip"; return 0 ;; 1) ;; *) return 1 ;; esac
    done
    return 0
}

# own_difference <repo> <judged> <later> <main> <path>: whether the branch's own
# change to one file is the same at two of its commits, whatever it took in from
# the default branch between them. <repo> is any directory of the repository, a
# bare one included; <judged>, <later> and <main> are object ids, <main> the
# default branch's commit. <path> is exactly the name git stores for the file, from
# the top of the tree: `./dir/a` and `dir//a` name nothing and give unknown. The
# caller names everything: no HEAD, branch name or current directory is read. Always
# returns 0, and sets:
#
#   OWN_DIFF          same, changed, or unknown when it can't tell
#   OWN_DIFF_REASON   a word for why it isn't `same`, below; empty for `same`
#   OWN_DIFF_WHY      that reason as a clause of its own, to put after a colon;
#                     "it" in it is the file
#   OWN_DIFF_LINES    for `changed`, how many added and removed lines are in one
#                     difference and not in the other, a repeated line counted
#                     each time; `unknown` when lines can't say (a binary file,
#                     a changed mode); empty otherwise. Decide by the answer. The
#                     number only says how large a change is: `changed` with 0
#                     lines is still a change.
#   OWN_DIFF_MAIN     touched, untouched or unknown: whether the default branch
#                     changed the file between the two merge bases
#   OWN_DIFF_THEN     the merge base of <judged> with <main>, or empty
#   OWN_DIFF_NOW      the merge base of <later> with <main>, or empty
#
# The branch's own change at a commit is the difference from that commit's merge
# base with <main> to it: added and removed lines and the file's mode, without
# context or positions. `same` needs all of these: neither commit is on <main>;
# each has exactly one merge base with it; the two differences are equal line for
# line; and merging the file again, from <judged> and the later merge base, ends
# without a conflict in exactly the file <later> has. A file the branch never
# changed is `same` when it is the default branch's at both commits.
#
#   changed   difference  the lines differ
#             moved       the same lines in other places (OWN_DIFF_LINES is 0).
#                         Said only when no other line differs: with any other
#                         reason, lines can have moved too, and nothing says so
#             replay      the same lines, but the merge puts them elsewhere (0)
#             conflict    the merge conflicts in the file, so someone resolved it
#             binary      a binary file whose contents differ
#             mode        the mode changed
#   unknown   on-main     a commit is on the default branch already
#             merge-base  no merge base with the default branch, or several
#             history     <judged> is not in <later>'s history
#             missing     a commit or part of the history isn't there, or none of
#                         the four versions has a file of exactly that name: a
#                         name spelled otherwise, or quoted as git prints it
#             kind        a directory or a submodule
#             silent      git shows no difference between contents that differ
#             merge-tree  git can't replay the merge (it needs git 2.38)
#             git         any other failure, a temporary file that can't be
#                         written among them
#
# Attributes and settings could change what git prints or how it merges, so
# nothing of the kind is in reach: git runs in an empty bare repository that only
# borrows <repo>'s objects, with no user or system configuration or attributes
# file and no GIT_* variable of the caller's, and sees the four versions of the
# file under one fixed name, with no .gitattributes beside them. That leaves out
# replaced objects and grafts too. Whatever git writes to stderr while it reads
# counts as a failure, so history it can't read is never taken for history that isn't there.

OWN_DIFF=""
OWN_DIFF_REASON=""
OWN_DIFF_WHY=""
OWN_DIFF_LINES=""
OWN_DIFF_MAIN=""
OWN_DIFF_THEN=""
OWN_DIFF_NOW=""

own_difference() {
    local out="" first
    # First what holds when anything below fails, so that no answer about the file
    # before can stand. Nothing here uses a here-string: bash 3.2 keeps one in a
    # temporary file, and a `read` that can't have it leaves its variables alone.
    OWN_DIFF=unknown OWN_DIFF_REASON=git OWN_DIFF_LINES="" OWN_DIFF_MAIN=unknown OWN_DIFF_THEN="" OWN_DIFF_NOW=""
    OWN_DIFF_WHY="git failed while comparing it"
    out=$(_own_difference "$@" 2>/dev/null) || out=""
    first=${out%%
*}
    case "$first" in
        same\|*\|*\|*\|*\|*|changed\|*\|*\|*\|*\|*|unknown\|*\|*\|*\|*\|*) ;;
        *) return 0 ;;
    esac
    OWN_DIFF_NOW=${first##*|};    first=${first%|*}
    OWN_DIFF_THEN=${first##*|};   first=${first%|*}
    OWN_DIFF_MAIN=${first##*|};   first=${first%|*}
    OWN_DIFF_LINES=${first##*|};  first=${first%|*}
    OWN_DIFF_REASON=${first##*|}; OWN_DIFF=${first%|*}
    OWN_DIFF_WHY=""
    [ "$OWN_DIFF" = same ] || OWN_DIFF_WHY=${out#*
}
    return 0
}

# The rest runs in own_difference's subshell, so what it sets or unsets stays
# there. _od_say prints the answer and ends the subshell.
_od_say() { # <answer> <reason> <lines> <why>
    printf '%s|%s|%s|%s|%s|%s\n%s\n' "$1" "$2" "$3" "$_od_main" "$_od_then" "$_od_now" "$4"
    exit 0
}

# _od_unwritten: the answer when a temporary file can't be written, as on a full
# disk. A file cut short could equal another one, so no write goes unchecked.
_od_unwritten() { _od_say unknown git "" "a temporary file for comparing it can't be written"; }

# _od_unnamed: the answer when git has no file of the name asked for, which leaves
# what the default branch did to it unknown too.
_od_unnamed() { _od_main=unknown; _od_say unknown missing "" "git has no file of exactly that name"; }

# _od_git <file> <arg>...: one git call in the throwaway repository, its output
# in <file>. Returns git's status, or 128 when git wrote to stderr, which goes
# through no file, or when <file> can't be made. The repository's
# commit graph is a cache that can name a parent whose commit isn't there any more,
# so it isn't read: history comes from the commits themselves. On macOS git would
# also compose the letters of a name it is given, and then find no file whose name
# is stored decomposed.
_od_git() {
    local to="$1" rc=0 err
    shift
    : >"$_od_dir/$to" || return 128
    err=$(git --git-dir="$_od_dir/repo" --literal-pathspecs -c core.commitGraph=false \
        -c core.precomposeunicode=false "$@" \
        2>&1 >"$_od_dir/$to" </dev/null) || rc=$?
    [ -z "$err" ] || rc=128
    return "$rc"
}

# _od_commit <id>: prints the full id of the commit, or fails.
_od_commit() {
    case "$1" in ''|*[!0-9a-f]*) return 1 ;; esac
    _od_git id rev-parse --verify "$1^{commit}" || return 1
    cat "$_od_dir/id"
}

# _od_base <commit> <main>: sets _od_base_is to their one merge base.
_od_base() {
    local rc=0
    _od_git bases merge-base --all "$1" "$2" || rc=$?
    [ "$rc" -le 1 ] || _od_say unknown missing "" "part of the branch's history can't be read"
    [ "$rc" -eq 0 ] || _od_say unknown merge-base "" "the branch and the default branch share no history"
    [ "$(wc -l <"$_od_dir/bases")" -eq 1 ] \
        || _od_say unknown merge-base "" "the branch has more than one merge base with the default branch"
    _od_base_is=$(cat "$_od_dir/bases")
}

# The four versions of the file are numbered: 1 and 2 are the merge base's and
# the branch's then, 3 and 4 the same two now.
_od_mode=()
_od_blob=()
_od_tree=()

# _od_file <n> <commit> <path>: reads version <n>'s mode and blob, both `none`
# when the commit has no such file. git may answer about another name than the one
# asked for, as about what is in `dir/`, and that says nothing about the file.
_od_file() {
    local mode=none kind=blob blob=none entry
    _od_git entry ls-tree -z --full-tree "$2" -- "$3" \
        || _od_say unknown missing "" "one of its versions can't be read"
    if [ -s "$_od_dir/entry" ]; then
        IFS= read -r -d '' entry <"$_od_dir/entry" && [ "${entry#*$'\t'}" = "$3" ] \
            || _od_unnamed
        entry=${entry%%$'\t'*}
        mode=${entry%% *} blob=${entry##* }
        kind=${entry#* } kind=${kind%% *}
    fi
    [ "$kind" = blob ] || _od_say unknown kind "" "it is a directory or a submodule at one of the commits"
    _od_mode[$1]=$mode
    _od_blob[$1]=$blob
}

# _od_alone <n>: makes the tree that holds version <n> and nothing else.
_od_alone() {
    local tree
    tree=$(set -o pipefail
        { [ "${_od_mode[$1]}" = none ] || printf '%s blob %s\tfile\n' "${_od_mode[$1]}" "${_od_blob[$1]}"; } \
            | git --git-dir="$_od_dir/repo" mktree 2>/dev/null) && [ -n "$tree" ] \
        || _od_say unknown missing "" "one of its versions can't be read"
    _od_tree[$1]=$tree
}

# _od_own <file> <from> <to>: writes the difference between two versions to
# <file>: a line for the mode, `@` where a hunk starts, and each added or removed
# line, marked when no newline ends it. Sets _od_binary when the file is binary,
# and _od_chmod when the mode changed on a file both versions have.
_od_own() {
    local m1="${_od_mode[$2]}" m2="${_od_mode[$3]}" b1="${_od_blob[$2]}" b2="${_od_blob[$3]}" size=1
    if [ "$m1" = "$m2" ]; then
        printf 'mode unchanged\n' >"$_od_dir/$1" || _od_unwritten
    else
        printf 'mode %s %s\n' "$m1" "$m2" >"$_od_dir/$1" || _od_unwritten
        [ "$m1" = none ] || [ "$m2" = none ] || _od_chmod=1
    fi
    [ "$b1" != "$b2" ] || return 0
    _od_git patch diff-tree -p --unified=0 --no-renames --no-ext-diff --no-textconv --full-index --no-color \
        "${_od_tree[$2]}" "${_od_tree[$3]}" \
        || _od_say unknown git "" "git failed while comparing it"
    # git looks for a NUL in the first bytes only, and awk may stop at a later one.
    if grep -q '^Binary files ' "$_od_dir/patch" \
        || ! tr -d '\000' <"$_od_dir/patch" | cmp -s - "$_od_dir/patch"; then
        _od_binary=1
        return 0
    fi
    if ! grep -q '^@@ ' "$_od_dir/patch"; then
        # Only an empty file that came or went has nothing to show.
        if [ "$b1" = none ]; then
            _od_git size cat-file -s "$b2" && size=$(cat "$_od_dir/size")
        elif [ "$b2" = none ]; then
            _od_git size cat-file -s "$b1" && size=$(cat "$_od_dir/size")
        fi
        [ "$size" = 0 ] || _od_say unknown silent "" "git shows no difference between contents that differ"
        return 0
    fi
    awk '
        function flush() { if (held != "") print held; held = "" }
        /^diff / { flush(); hunk = 0; next }
        /^@@ /   { flush(); hunk = 1; print "@"; next }
        !hunk    { next }
        /^\\/    { held = substr(held, 1, 1) "\\" substr(held, 3); next }
                 { flush(); held = substr($0, 1, 1) " " substr($0, 2) }
        END      { flush() }' "$_od_dir/patch" >>"$_od_dir/$1" || _od_unwritten
}

# _od_commit_tree <tree> [-p <parent>]: prints a commit of that tree.
_od_commit_tree() {
    git --git-dir="$_od_dir/repo" commit-tree --no-gpg-sign "$@" -m replay </dev/null 2>/dev/null
}

# _od_replay: merges the file again, alone in its tree, and prints clean, other,
# conflict or failed.
_od_replay() {
    local base ours theirs tree="" rc=0
    base=$(_od_commit_tree "${_od_tree[1]}") \
        && ours=$(_od_commit_tree "${_od_tree[2]}" -p "$base") \
        && theirs=$(_od_commit_tree "${_od_tree[3]}" -p "$base") \
        || { echo failed; return 0; }
    _od_git merged merge-tree --write-tree --no-messages "$ours" "$theirs" || rc=$?
    read -r tree <"$_od_dir/merged" || tree=""
    case "$tree" in ''|*[!0-9a-f]*) echo failed; return 0 ;; esac
    if [ "$rc" -eq 1 ]; then
        echo conflict
    elif [ "$rc" -ne 0 ]; then
        echo failed
    elif [ "$tree" = "${_od_tree[4]}" ]; then
        echo clean
    else
        echo other
    fi
}

_own_difference() {
    local repo="${1:-}" path="${5:-}" judged later main objects format v rc=0 replay lines why modes=same
    local _od_dir="" _od_main=unknown _od_then="" _od_now="" _od_base_is="" _od_binary="" _od_chmod=""
    set +e

    for v in ${!GIT_@}; do
        [ "$v" = GIT_EXEC_PATH ] || unset "$v"
    done
    export LC_ALL=C
    # The user's own settings still say whose repository may be read here.
    objects=$(git -C "$repo" rev-parse --path-format=absolute --git-path objects 2>/dev/null) \
        && format=$(git -C "$repo" rev-parse --show-object-format 2>/dev/null) \
        && [ -n "$repo" ] && [ -n "$objects" ] && [ -n "$path" ] \
        || _od_say unknown git "" "the repository can't be read"

    _od_dir=$(mktemp -d "${TMPDIR:-/tmp}/own-difference.XXXXXX") \
        || _od_say unknown git "" "no temporary directory could be made"
    # The name goes into the trap itself: bash 3.2 runs it when the local is gone.
    # shellcheck disable=SC2064
    trap "rm -rf -- $(printf '%q' "$_od_dir")" EXIT
    export HOME="$_od_dir/home" XDG_CONFIG_HOME="$_od_dir/home" GIT_CONFIG_NOSYSTEM=1 GIT_ATTR_NOSYSTEM=1
    export GIT_AUTHOR_NAME=work-on GIT_AUTHOR_EMAIL=work-on@localhost GIT_AUTHOR_DATE='2000-01-01T00:00:00+0000'
    export GIT_COMMITTER_NAME=work-on GIT_COMMITTER_EMAIL=work-on@localhost GIT_COMMITTER_DATE='2000-01-01T00:00:00+0000'
    git init -q --bare --template= --object-format="$format" "$_od_dir/repo" >/dev/null 2>&1 \
        && mkdir -p "$_od_dir/home" "$_od_dir/repo/objects/info" \
        && printf '%s\n' "$objects" >"$_od_dir/repo/objects/info/alternates" \
        || _od_say unknown git "" "no temporary repository could be made"

    judged=$(_od_commit "${2:-}") && later=$(_od_commit "${3:-}") && main=$(_od_commit "${4:-}") \
        || _od_say unknown missing "" "one of the commits to compare isn't in the repository"
    _od_base "$judged" "$main"; _od_then=$_od_base_is
    _od_base "$later" "$main"; _od_now=$_od_base_is
    if [ "$_od_then" = "$judged" ] || [ "$_od_now" = "$later" ]; then
        _od_say unknown on-main "" "the branch's commits are on the default branch already, which leaves no change of its own to compare"
    fi
    _od_git out merge-base --is-ancestor "$judged" "$later" || rc=$?
    [ "$rc" -le 1 ] || _od_say unknown missing "" "part of the branch's history can't be read"
    [ "$rc" -eq 0 ] || _od_say unknown history "" "the commit it was judged at is no longer in the branch's history"

    _od_file 1 "$_od_then" "$path"
    _od_file 3 "$_od_now" "$path"
    _od_main=touched
    [ "${_od_mode[1]} ${_od_blob[1]}" != "${_od_mode[3]} ${_od_blob[3]}" ] || _od_main=untouched
    _od_file 2 "$judged" "$path"
    _od_file 4 "$later" "$path"
    [ "${_od_mode[1]}${_od_mode[2]}${_od_mode[3]}${_od_mode[4]}" != nonenonenonenone ] \
        || _od_unnamed
    for v in 1 2 3 4; do _od_alone "$v"; done
    _od_own before 1 2
    _od_own after 3 4
    if [ -n "$_od_binary" ]; then
        # No lines to compare: the same change is the same two contents.
        v=unchanged
        [ "${_od_blob[1]}" = "${_od_blob[2]}" ] || v="${_od_blob[1]} ${_od_blob[2]}"
        printf 'binary %s\n' "$v" >>"$_od_dir/before" || _od_unwritten
        v=unchanged
        [ "${_od_blob[3]}" = "${_od_blob[4]}" ] || v="${_od_blob[3]} ${_od_blob[4]}"
        printf 'binary %s\n' "$v" >>"$_od_dir/after" || _od_unwritten
    fi
    replay=$(_od_replay)
    # Where a merge base lacks the file, the branch has no mode to change from, so
    # the file's mode is compared at the two commits.
    if { [ "${_od_mode[1]}" = none ] || [ "${_od_mode[3]}" = none ]; } && [ "${_od_mode[2]}" != "${_od_mode[4]}" ] \
        && [ "${_od_mode[2]}" != none ] && [ "${_od_mode[4]}" != none ]; then
        _od_chmod=1
    fi

    [ "$(head -n 1 "$_od_dir/before")" = "$(head -n 1 "$_od_dir/after")" ] || modes=differ
    if [ -n "$_od_binary$_od_chmod" ]; then
        lines=unknown
    else
        lines=$(awk '
            !/^[-+]/ { next }
            FILENAME == ARGV[1] { n[$0]++; next }
            { n[$0]-- }
            END { for (l in n) sum += n[l] < 0 ? -n[l] : n[l]; print sum + 0 }' \
            "$_od_dir/before" "$_od_dir/after") || lines=unknown
    fi

    if [ "$replay" = conflict ]; then
        why="so its text was chosen by hand or by a merge option"
        [ "${_od_mode[4]}" != none ] || why="and it is deleted now"
        _od_say changed conflict "$lines" "merging the default branch conflicts in it, $why"
    elif cmp -s "$_od_dir/before" "$_od_dir/after"; then
        case "$replay" in
            clean) _od_say same "" "" "" ;;
            other) _od_say changed replay "$lines" "the branch's own lines are the same, but not where merging the default branch puts them" ;;
            *) _od_say unknown merge-tree "" "git can't replay the merge of the default branch (it needs git 2.38 or later)" ;;
        esac
    elif [ "$modes" = differ ] && [ -n "$_od_chmod" ]; then
        _od_say changed mode "$lines" "the branch's own change to its file mode is another one now"
    elif [ -n "$_od_binary" ]; then
        _od_say changed binary "$lines" "it is a binary file and the branch's own change to it is another one now"
    elif [ "$lines" = 0 ] && [ "$modes" = same ]; then
        _od_say changed moved 0 "the branch's own lines are the same, but they moved"
    fi
    why="the branch's own change to it is another one now"
    [ "$lines" = unknown ] || why="$why ($lines added or removed lines differ)"
    _od_say changed difference "$lines" "$why"
}
