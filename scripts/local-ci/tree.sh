# shellcheck shell=bash
# tree.sh -- the tree scripts/local-ci.sh tests: which commit, and a clean
# copy of it merged with the default branch.
#
# Sourced, never run. Sourcing it defines functions and variables and does
# nothing else. Every function reports through LCI_ variables, prints its
# refusal on stderr with a `local-ci:` prefix, and returns the runner's exit
# code for it, so the runner exits with what it was handed.
#
#   lci_tree_git_ok
#       0 when this git can build a merge without a work tree (`git merge-tree
#       --write-tree`, git 2.38 and later), 2 with a message otherwise.
#
#   lci_tree_resolve <source> head
#   lci_tree_resolve <source> ref <branch>
#   lci_tree_resolve <source> commit <id>
#       Names the commit to test, for the checkout at <source>:
#         head    the pushed head of the current branch, read from the
#                 branch's remote. Returns 10 when the remote has no such
#                 branch (or the checkout has no remote), and 11 when the
#                 local head is another commit.
#         ref     the head of <branch> on the remote, whatever the local
#                 checkout holds. Returns 10 when the remote has no such
#                 branch. Makes no comparison with the local head.
#         commit  a commit of the local repository, taken as unpushed.
#       Returns 2 when the question can't be asked: a detached head with no
#       branch to look up, a remote that doesn't answer, an id that names no
#       commit. On 0 it leaves:
#         LCI_COMMIT        the commit id, 40 hex characters
#         LCI_COMMIT_FROM   where it came from, a phrase for the report
#         LCI_PUSHED        true for head and ref, false for commit
#         LCI_FETCH_URL     the remote's URL when the commit has to be
#                           fetched from it (ref), empty otherwise
#         LCI_FETCH_REF     the ref to fetch there, empty otherwise
#
#   lci_tree_owner_name
#       Reads a remote's URL on standard input and prints the `owner/name`
#       it ends with: the last two path components, a trailing `.git` and
#       trailing slashes dropped, whatever the scheme (https, ssh, the
#       `host:owner/name` form, a local path). Returns 1, printing nothing,
#       when the URL doesn't end in two components of letters, digits, dots,
#       underscores and dashes.
#
#   lci_tree_repository <source>
#       Names the repository the checkout at <source> pushes to: the push URL
#       of the remote lci_tree_resolve reads (the current branch's configured
#       remote, else origin), as an `owner/name`. It is read from the
#       checkout's git configuration, which no commit can edit. Returns 2
#       with a message when the checkout has no such remote or its URL names
#       no `owner/name`. On 0 it leaves:
#         LCI_REPOSITORY    the owner/name
#         LCI_PUSH_REMOTE   the remote's name
#         LCI_PUSH_URL      its push URL, as configured
#
#   lci_tree_prepare <source> <default url> <dir>
#       Builds the run's pristine repository in <dir>, which must not exist,
#       from the variables lci_tree_resolve left. It is a bare repository no
#       unit is given: every unit's tree is a clone of it (lci_tree_unit).
#         1. clones <source> into <dir>, bare, with no hard links, no
#            template directory and hooks off. With LCI_FETCH_URL set (ref)
#            it then fetches LCI_FETCH_REF from there, always, and returns 2
#            when what arrives isn't LCI_COMMIT: the branch moved since it
#            was resolved. Without it, it copies the commit from <source>
#            when the clone doesn't hold it, as with a commit no ref reaches;
#         2. fetches the default branch's head from <default url>, never
#            from <source>;
#         3. merges the two without a work tree, and makes a merge commit
#            whose first parent is the default branch's head and whose
#            second is the tested commit, the commit a hosted pull-request
#            run checks out;
#         4. removes every ref the clone copied from <source> and leaves
#            HEAD at the merge commit, detached, so a clone of <dir> starts
#            with no branch or tag of the invoking checkout;
#         5. takes write permission off everything in <dir>. A unit runs as
#            the same user, so this is a guard against a stray write and not
#            a lock.
#       The repository keeps the whole history of both commits. A hosted
#       checkout at its default depth holds the merge commit alone, so a
#       unit that reads history passes here where such a job fails until its
#       workflow fetches more.
#       Returns 12 when the commit conflicts with the default branch, naming
#       the conflicting paths, and 2 when a step can't be done (the URL
#       doesn't answer, the two share no history). On 0 it leaves:
#         LCI_DEFAULT_BRANCH   the default branch's name
#         LCI_DEFAULT_COMMIT   its head, as fetched
#         LCI_MERGE_BASE       the merge base of the two
#         LCI_MERGE_COMMIT     the merge commit
#         LCI_TREE_ORIGIN      <default url>, the origin of every unit's tree
#
#   lci_tree_unit <pristine dir> <dir>
#       Makes one unit's tree in <dir>, which must not exist, from the
#       repository lci_tree_prepare built in this shell:
#         1. clones <pristine dir> with no hard links, so nothing in the
#            tree shares a file with the pristine repository or with another
#            unit's tree, no template directory and hooks off;
#         2. points the clone's `origin` at LCI_TREE_ORIGIN and leaves one
#            ref, refs/remotes/origin/<default branch>, at the default
#            branch's head as fetched: a unit sees the repository's remote
#            and its default branch as the run merged it, and none of the
#            invoking checkout's branches, tags or remotes;
#         3. checks the merge commit out, detached.
#       Every unit's tree is made this way, the first included, so each is
#       what the preparation gives and nothing an earlier unit wrote, in the
#       tree or in its repository, can be in it. Submodules are never
#       initialised. Returns 2 with a message when a step can't be done.
#
# The caller's environment decides which repository git reads: a caller that
# may run inside a git hook unsets GIT_DIR, GIT_WORK_TREE and GIT_INDEX_FILE
# before calling anything here, as scripts/local-ci.sh does. The caller's
# global and system git configuration reach neither clone and no command run
# in the pristine repository or a unit's tree (lci_tree_git); only the reads
# of a remote keep them.
#
# Written for the bash 3.2 floor, without `set -e`.

LCI_COMMIT=""
LCI_COMMIT_FROM=""
LCI_PUSHED=false
LCI_FETCH_URL=""
LCI_FETCH_REF=""
LCI_REPOSITORY=""
LCI_PUSH_REMOTE=""
LCI_PUSH_URL=""
LCI_DEFAULT_BRANCH=""
LCI_DEFAULT_COMMIT=""
LCI_MERGE_BASE=""
LCI_MERGE_COMMIT=""
# The URL the default branch was fetched from, which lci_tree_unit makes the
# origin of every unit's tree.
LCI_TREE_ORIGIN=""

# lci_tree_printable: stdin with every byte outside printable ASCII replaced,
# for names read from a repository that end up on a terminal.
lci_tree_printable() {
    LC_ALL=C tr -c '[:print:]\n' '?'
}

lci_tree_git_ok() {
    local v major minor
    v=$(git --version 2>/dev/null)
    v=${v#git version }
    major=${v%%.*}
    minor=${v#*.}; minor=${minor%%.*}
    case "$major:$minor" in
        *[!0-9:]*|:*|*:) echo "local-ci: could not read git's version" >&2; return 2 ;;
    esac
    if [ "$major" -gt 2 ] || { [ "$major" -eq 2 ] && [ "$minor" -ge 38 ]; }; then
        return 0
    fi
    echo "local-ci: git $v is too old: building the merge needs git 2.38 or later" >&2
    return 2
}

# lci_tree_remote <source> <branch or empty>: prints the remote to read, the
# branch's configured one, else origin. Returns 1 when there is neither.
lci_tree_remote() {
    local src=$1 branch=$2 remote=""
    if [ -n "$branch" ]; then
        remote=$(git -C "$src" config --get "branch.$branch.remote" 2>/dev/null)
    fi
    # A branch tracking a local branch names the remote "."; that is no remote.
    if [ -z "$remote" ] || [ "$remote" = "." ]; then
        remote=origin
    fi
    git -C "$src" remote get-url "$remote" >/dev/null 2>&1 || return 1
    printf '%s\n' "$remote"
}

# lci_tree_remote_head <source> <remote> <branch>: prints the id of
# refs/heads/<branch> on the remote, or nothing when it has none. Returns 2
# when the remote doesn't answer.
lci_tree_remote_head() {
    local src=$1 remote=$2 branch=$3 out
    if ! out=$(git -C "$src" ls-remote "$remote" "refs/heads/$branch" 2>&1); then
        echo "local-ci: could not read the remote $remote: $(printf '%s' "$out" | lci_tree_printable)" >&2
        return 2
    fi
    # ls-remote matches a pattern at any depth; keep the exact ref.
    printf '%s\n' "$out" | awk -v ref="refs/heads/$branch" '$2 == ref { print $1; exit }'
}

lci_tree_resolve() {
    local src=$1 mode=$2 arg=${3:-} branch remote upstream remote_head local_head
    LCI_COMMIT=""; LCI_COMMIT_FROM=""; LCI_PUSHED=false; LCI_FETCH_URL=""; LCI_FETCH_REF=""
    case "$mode" in
        head)
            if ! branch=$(git -C "$src" symbolic-ref --quiet --short HEAD 2>/dev/null) || [ -z "$branch" ]; then
                echo "local-ci: this checkout is on no branch, so there is no pushed head to test; name one with --ref <branch>, or a local commit with --commit <id> --unpushed" >&2
                return 2
            fi
            if ! remote=$(lci_tree_remote "$src" "$branch"); then
                echo "local-ci: the branch $branch has no pushed head: this checkout has no remote to read it from" >&2
                return 10
            fi
            upstream=$(git -C "$src" config --get "branch.$branch.merge" 2>/dev/null)
            case "$upstream" in
                refs/heads/?*) upstream=${upstream#refs/heads/} ;;
                *) upstream=$branch ;;
            esac
            remote_head=$(lci_tree_remote_head "$src" "$remote" "$upstream") || return 2
            if [ -z "$remote_head" ]; then
                echo "local-ci: the branch $branch has no pushed head: $remote has no branch $upstream. Push it, or test a local commit with --commit <id> --unpushed" >&2
                return 10
            fi
            local_head=$(git -C "$src" rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null)
            if [ "$local_head" != "$remote_head" ]; then
                echo "local-ci: the local head differs from the pushed head of $branch: local ${local_head:-none}, $remote/$upstream $remote_head. Push or pull first, or test a local commit with --commit <id> --unpushed" >&2
                return 11
            fi
            LCI_COMMIT=$remote_head
            LCI_COMMIT_FROM="the pushed head of $remote/$upstream"
            LCI_PUSHED=true
            ;;
        ref)
            branch=$(git -C "$src" symbolic-ref --quiet --short HEAD 2>/dev/null)
            if ! remote=$(lci_tree_remote "$src" "$branch"); then
                echo "local-ci: --ref $arg: this checkout has no remote to read the branch from" >&2
                return 2
            fi
            remote_head=$(lci_tree_remote_head "$src" "$remote" "$arg") || return 2
            if [ -z "$remote_head" ]; then
                echo "local-ci: the branch $arg has no pushed head: $remote has no branch $arg" >&2
                return 10
            fi
            LCI_COMMIT=$remote_head
            LCI_COMMIT_FROM="the pushed head of $remote/$arg"
            LCI_PUSHED=true
            LCI_FETCH_URL=$(git -C "$src" remote get-url "$remote" 2>/dev/null)
            LCI_FETCH_REF="refs/heads/$arg"
            ;;
        commit)
            if ! LCI_COMMIT=$(git -C "$src" rev-parse --verify --quiet "$arg^{commit}" 2>/dev/null) || [ -z "$LCI_COMMIT" ]; then
                LCI_COMMIT=""
                echo "local-ci: --commit $arg names no commit in this repository" >&2
                return 2
            fi
            LCI_COMMIT_FROM="unpushed: a commit of the local repository, not read from the remote"
            ;;
        *)
            echo "local-ci: lci_tree_resolve: unknown mode $mode" >&2
            return 2
            ;;
    esac
    return 0
}

lci_tree_owner_name() {
    local url owner name
    IFS= read -r url || [ -n "$url" ] || return 1
    while :; do
        case "$url" in
            */) url=${url%/} ;;
            *) break ;;
        esac
    done
    url=${url%.git}
    case "$url" in
        */*) ;;
        *) return 1 ;;
    esac
    name=${url##*/}
    owner=${url%/*}
    # `host:owner/name` has no slash before the owner.
    owner=${owner##*/}
    owner=${owner##*:}
    case "$owner/$name" in
        /*|*/|*[!A-Za-z0-9._/-]*|.*|*/.*) return 1 ;;
    esac
    printf '%s/%s\n' "$owner" "$name"
}

lci_tree_repository() {
    local src=$1 branch
    LCI_REPOSITORY=""; LCI_PUSH_REMOTE=""; LCI_PUSH_URL=""
    branch=$(git -C "$src" symbolic-ref --quiet --short HEAD 2>/dev/null)
    if ! LCI_PUSH_REMOTE=$(lci_tree_remote "$src" "$branch"); then
        LCI_PUSH_REMOTE=""
        echo "local-ci: this checkout has no remote, so there is no repository whose default branch the commit can be merged with: the repository is the one the checkout pushes to. Add the remote and run again" >&2
        return 2
    fi
    if ! LCI_PUSH_URL=$(git -C "$src" remote get-url --push "$LCI_PUSH_REMOTE" 2>/dev/null) || [ -z "$LCI_PUSH_URL" ]; then
        LCI_PUSH_URL=""
        echo "local-ci: could not read the push URL of the remote $LCI_PUSH_REMOTE" >&2
        return 2
    fi
    if ! LCI_REPOSITORY=$(printf '%s\n' "$LCI_PUSH_URL" | lci_tree_owner_name); then
        LCI_REPOSITORY=""
        echo "local-ci: the push URL of the remote $LCI_PUSH_REMOTE, $(printf '%s' "$LCI_PUSH_URL" | lci_tree_printable), does not end in an owner/name, so it names no repository whose default branch the commit can be merged with" >&2
        return 2
    fi
    return 0
}

# lci_tree_git <dir> <git arguments>: git in a repository this file made, the
# pristine one or a unit's tree before the unit has run, with an identity of
# its own and with the caller's global and the system configuration off, so
# nothing depends on the caller's configuration: a hosted checkout has no
# core.autocrlf, filter or attributes file of the caller's, and a tree made
# under one is not the tree the hosted job sees. It is never called on a tree
# a unit has written to: such a tree is removed, not reused.
#
# The two clones run through lci_tree_clone, under the same settings
# (lci_tree_git_alone). Commands that only read the caller's own checkout
# (its branch, its remote, a commit id) run under the caller's configuration
# and write nothing.
#
# The reads of a remote are the exception and keep the caller's configuration:
# the ls-remote of the tested branch's pushed head (lci_tree_remote_head), the
# ls-remote of the default branch's name, the fetch of the default branch's
# head, and with --ref the fetch of the tested branch. They are the only
# commands that talk to a server, and they need the caller's credential
# helper, URL rewrites, proxy and certificates to reach a private repository
# at all; the runner takes no token of its own. They can't change what is
# tested: each writes objects and one ref into a repository with no work
# tree, so nothing is checked out under the caller's settings, an object is
# named by its content, and the commits are read back by id afterwards. The
# caller's configuration decides only which server answers for the URL.
lci_tree_git() {
    local dir=$1
    shift
    GIT_AUTHOR_NAME=local-ci GIT_AUTHOR_EMAIL=local-ci@localhost \
    GIT_COMMITTER_NAME=local-ci GIT_COMMITTER_EMAIL=local-ci@localhost \
        lci_tree_git_alone -C "$dir" "$@"
}

# lci_tree_git_alone <git arguments>: git with nothing of the caller's that
# decides what a checkout writes. The two configuration files are off. So is
# what git takes from outside them: the user's attributes and excludes files,
# which it reads from $XDG_CONFIG_HOME/git or $HOME/.config/git when no setting
# names another (an `eol` or `filter` attribute there rewrites files as
# core.autocrlf does), the system's attributes file, and configuration handed
# over in the environment, GIT_CONFIG_COUNT with its keys and values and
# GIT_CONFIG_PARAMETERS, which this replaces with its own. GIT_ATTR_SOURCE
# names a tree to read attributes from in place of the checkout's own; git
# has no value that means "none" for it, so it is unset, in a subshell that
# leaves the caller's shell as it was.
lci_tree_git_alone() {
    (
        unset GIT_ATTR_SOURCE
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ATTR_NOSYSTEM=1 \
        GIT_CONFIG_PARAMETERS='' GIT_CONFIG_COUNT=2 \
        GIT_CONFIG_KEY_0=core.attributesFile GIT_CONFIG_VALUE_0=/dev/null \
        GIT_CONFIG_KEY_1=core.excludesFile GIT_CONFIG_VALUE_1=/dev/null \
            git "$@"
    )
}

# lci_tree_clone <git clone arguments>: a clone under none of the caller's
# settings, as lci_tree_git_alone runs it.
lci_tree_clone() {
    lci_tree_git_alone clone "$@"
}

lci_tree_prepare() {
    local src=$1 url=$2 dir=$3 out rc head_line tree conflicts fetched
    LCI_DEFAULT_BRANCH=""; LCI_DEFAULT_COMMIT=""; LCI_MERGE_BASE=""; LCI_MERGE_COMMIT=""; LCI_TREE_ORIGIN=""
    if [ -z "$LCI_COMMIT" ]; then
        echo "local-ci: lci_tree_prepare: no commit was resolved" >&2
        return 2
    fi
    if [ -e "$dir" ]; then
        echo "local-ci: lci_tree_prepare: $dir already exists" >&2
        return 2
    fi

    # A copy of the objects and nothing else from the source: no hard links
    # into it, no template (a template directory can carry hooks), hooks off,
    # and no work tree.
    if ! out=$(lci_tree_clone --quiet --bare --no-hardlinks --template= \
            -c core.hooksPath=/dev/null "$src" "$dir" 2>&1); then
        echo "local-ci: could not clone $src: $(printf '%s' "$out" | lci_tree_printable)" >&2
        return 2
    fi

    if [ -n "$LCI_FETCH_URL" ]; then
        # From the source's directory, so a remote given as a relative path
        # means what it means there.
        if ! out=$(cd "$src" && git --git-dir="$dir" fetch --quiet --no-tags "$LCI_FETCH_URL" "$LCI_FETCH_REF" 2>&1); then
            echo "local-ci: could not fetch $LCI_FETCH_REF from $LCI_FETCH_URL: $(printf '%s' "$out" | lci_tree_printable)" >&2
            return 2
        fi
        fetched=$(lci_tree_git "$dir" rev-parse --verify --quiet 'FETCH_HEAD^{commit}' 2>/dev/null)
        if [ "$fetched" != "$LCI_COMMIT" ]; then
            echo "local-ci: $LCI_FETCH_REF moved while the run was starting: it was $LCI_COMMIT and is now ${fetched:-unreadable}. Run again" >&2
            return 2
        fi
    elif ! lci_tree_git "$dir" cat-file -e "$LCI_COMMIT^{commit}" 2>/dev/null; then
        # A commit no ref of the source reaches isn't in the clone.
        if ! out=$(lci_tree_git "$dir" fetch --quiet --no-tags "$src" "$LCI_COMMIT" 2>&1); then
            echo "local-ci: could not copy the commit $LCI_COMMIT from $src: $(printf '%s' "$out" | lci_tree_printable)" >&2
            return 2
        fi
    fi

    # The default branch, by name and head, from the URL and nowhere else.
    if ! out=$(git ls-remote --symref "$url" HEAD 2>&1); then
        echo "local-ci: could not read the default branch from $url: $(printf '%s' "$out" | lci_tree_printable)" >&2
        return 2
    fi
    head_line=$(printf '%s\n' "$out" | awk '$1 == "ref:" && $3 == "HEAD" { print $2; exit }')
    case "$head_line" in
        refs/heads/?*) LCI_DEFAULT_BRANCH=${head_line#refs/heads/} ;;
        *)
            echo "local-ci: $url names no default branch" >&2
            return 2
            ;;
    esac
    # A read of a remote, under the caller's configuration: see lci_tree_git.
    if ! out=$(git -C "$dir" fetch --quiet --no-tags "$url" "+refs/heads/$LCI_DEFAULT_BRANCH:refs/local-ci/default" 2>&1); then
        echo "local-ci: could not fetch $LCI_DEFAULT_BRANCH from $url: $(printf '%s' "$out" | lci_tree_printable)" >&2
        return 2
    fi
    if ! LCI_DEFAULT_COMMIT=$(lci_tree_git "$dir" rev-parse --verify --quiet 'refs/local-ci/default^{commit}') || [ -z "$LCI_DEFAULT_COMMIT" ]; then
        LCI_DEFAULT_COMMIT=""
        echo "local-ci: the fetch of $LCI_DEFAULT_BRANCH from $url left no commit" >&2
        return 2
    fi

    if ! LCI_MERGE_BASE=$(lci_tree_git "$dir" merge-base "$LCI_DEFAULT_COMMIT" "$LCI_COMMIT" 2>/dev/null) || [ -z "$LCI_MERGE_BASE" ]; then
        LCI_MERGE_BASE=""
        echo "local-ci: the commit $LCI_COMMIT shares no history with $LCI_DEFAULT_BRANCH ($LCI_DEFAULT_COMMIT), so there is nothing to merge it with" >&2
        return 2
    fi

    # The merge, without a work tree: exit 0 is a clean tree, 1 a conflict
    # (the tree id, then the conflicting paths), anything else a failure.
    out=$(lci_tree_git "$dir" merge-tree --write-tree --name-only --no-messages "$LCI_DEFAULT_COMMIT" "$LCI_COMMIT" 2>&1)
    rc=$?
    tree=${out%%$'\n'*}
    if [ "$rc" -eq 1 ]; then
        conflicts=$(printf '%s\n' "$out" | sed '1d' | lci_tree_printable | awk 'NF { printf "%s%s", sep, $0; sep = ", " }')
        echo "local-ci: the commit $LCI_COMMIT conflicts with $LCI_DEFAULT_BRANCH ($LCI_DEFAULT_COMMIT) in: ${conflicts:-paths git did not name}. Merge or rebase, push, and run again" >&2
        return 12
    elif [ "$rc" -ne 0 ]; then
        echo "local-ci: could not merge $LCI_COMMIT with $LCI_DEFAULT_BRANCH: $(printf '%s' "$out" | lci_tree_printable)" >&2
        return 2
    fi

    if ! LCI_MERGE_COMMIT=$(lci_tree_git "$dir" commit-tree "$tree" -p "$LCI_DEFAULT_COMMIT" -p "$LCI_COMMIT" \
            -m "Merge $LCI_COMMIT into $LCI_DEFAULT_BRANCH" 2>/dev/null) || [ -z "$LCI_MERGE_COMMIT" ]; then
        LCI_MERGE_COMMIT=""
        echo "local-ci: could not write the merge commit" >&2
        return 2
    fi
    # Nothing of the source's branches and tags is left for a unit's clone to
    # copy: every ref goes, and HEAD names the merge commit itself.
    lci_tree_drop_refs "$dir" || return 2
    if ! lci_tree_git "$dir" update-ref --no-deref HEAD "$LCI_MERGE_COMMIT" 2>/dev/null; then
        echo "local-ci: could not leave the pristine repository at the merge commit" >&2
        return 2
    fi
    # Not fatal when it fails: the repository is still one no unit is given.
    # It stops a write by mistake and nothing more, since a unit runs as the
    # same user and could set the permission back.
    chmod -R a-w "$dir" 2>/dev/null
    LCI_TREE_ORIGIN=$url
    return 0
}

# lci_tree_drop_refs <dir>: removes every ref of the repository at <dir>.
lci_tree_drop_refs() {
    local dir=$1 ref refs
    if ! refs=$(lci_tree_git "$dir" for-each-ref --format='%(refname)' 2>/dev/null); then
        echo "local-ci: could not list the refs of $dir" >&2
        return 2
    fi
    # Split in this shell, not read through a here-document: before 5.1 bash
    # writes one to a file, and where that file can't be made the loop would
    # be skipped and every ref left, with nothing said.
    refs="$refs"$'\n'
    while [ -n "$refs" ]; do
        ref=${refs%%$'\n'*}; refs=${refs#*$'\n'}
        [ -n "$ref" ] || continue
        # --no-deref: origin/HEAD is a symbolic ref, removed as itself.
        if ! lci_tree_git "$dir" update-ref --no-deref -d "$ref" 2>/dev/null; then
            echo "local-ci: could not remove the copied ref $(printf '%s' "$ref" | lci_tree_printable) from $dir" >&2
            return 2
        fi
    done
    return 0
}

lci_tree_unit() {
    local pristine=$1 dir=$2 out
    # Everything lci_tree_prepare leaves is used below; it leaves all four
    # or, when it fails, the last of them empty.
    if [ -z "$LCI_MERGE_COMMIT" ] || [ -z "$LCI_TREE_ORIGIN" ] \
        || [ -z "$LCI_DEFAULT_BRANCH" ] || [ -z "$LCI_DEFAULT_COMMIT" ]; then
        echo "local-ci: lci_tree_unit: no pristine repository was prepared" >&2
        return 2
    fi
    if [ -e "$dir" ]; then
        echo "local-ci: lci_tree_unit: $dir already exists" >&2
        return 2
    fi
    # No hard links: a file of this tree's repository is a copy, so a unit
    # that writes to it changes neither the pristine repository nor the tree
    # of a later unit. No template and hooks off, as in the pristine one.
    if ! out=$(lci_tree_clone --quiet --no-hardlinks --no-checkout --template= \
            -c core.hooksPath=/dev/null "$pristine" "$dir" 2>&1); then
        echo "local-ci: could not clone the pristine repository for a unit: $(printf '%s' "$out" | lci_tree_printable)" >&2
        return 2
    fi
    # The remote and the refs as a hosted checkout has them: the clone's
    # origin names the pristine repository's directory, and a hosted
    # checkout's names the repository the default branch was fetched from.
    if ! out=$(lci_tree_git "$dir" remote set-url origin "$LCI_TREE_ORIGIN" 2>&1); then
        echo "local-ci: could not point the tested tree's origin at $LCI_TREE_ORIGIN: $(printf '%s' "$out" | lci_tree_printable)" >&2
        return 2
    fi
    # The pristine repository has no branch or tag for a clone to copy.
    # Whatever ref the clone does make is removed here, so the tree's one
    # ref is the one set below and not what a version of git chose to copy.
    lci_tree_drop_refs "$dir" || return 2
    if ! lci_tree_git "$dir" update-ref "refs/remotes/origin/$LCI_DEFAULT_BRANCH" "$LCI_DEFAULT_COMMIT" 2>/dev/null; then
        echo "local-ci: could not set origin/$LCI_DEFAULT_BRANCH in the tested tree" >&2
        return 2
    fi
    if ! out=$(lci_tree_git "$dir" -c advice.detachedHead=false checkout --quiet --detach "$LCI_MERGE_COMMIT" 2>&1); then
        echo "local-ci: could not check out the merge commit: $(printf '%s' "$out" | lci_tree_printable)" >&2
        return 2
    fi
    return 0
}
