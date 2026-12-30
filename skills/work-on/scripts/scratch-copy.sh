#!/usr/bin/env bash
# scratch-copy.sh -- make a scratch copy of a repository at a commit, without
# agent settings, and remove a copy this script made
# Part of the work-on skill
#
# Usage:
#   scratch-copy.sh make [--repo <dir>] [--list] <commit> [<path>...]
#   scratch-copy.sh remove <copy>
#
#   make    writes the files of <commit>, or only those under each <path>
#           (from the repository's root), into a new folder under $TMPDIR
#           (/tmp when unset) and prints the folder's path, with every
#           symbolic link on the way to it resolved. Leaves out every
#           .claude and .niwa, at any depth and in any letter case. The files
#           are checked out through a temporary index, so a file marked
#           export-ignore is there too, and the repository's own index and
#           work tree aren't touched. The copy isn't a git repository. A test
#           that needs the folders left out, or work that needs the history,
#           uses a tracked worktree (git worktree add, or the way your
#           workspace makes one) instead. --list prints the files the copy
#           would hold and leaves nothing behind.
#           A submodule becomes an empty folder.
#           Names that differ only in letter case fail on a disk that ignores it.
#           <dir> needs a work tree, so a bare repository is refused.
#   remove  takes the path make printed and deletes that copy. It deletes
#           nothing unless the folder is one this script made, and nothing
#           when a .claude, .niwa or .git has turned up inside it since. A
#           bare repository inside the copy isn't looked for: it goes too.
#           When a removal was cut off after the copy was gone, running it
#           again finishes it. When no folder is at that path any more,
#           deleted or moved, only the record is cleared.
#           Nobody should write into a copy while it is being removed: what
#           arrives after the look through it is deleted with it.
#
# How a folder is known as this script's own: make writes a record outside the
# copy, ${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/scratch-copies/<name>,
# with the copy's path, the device and inode of the copy and of its parent
# folder, and a random token, and puts the token in a mark file beside the copy.
# remove needs all of them to agree. A folder that was moved, copied or put in
# the copy's place has another path or inode. The mark is there because a disk
# can give a deleted folder's inode to a new one; a mark somebody else wrote has
# no record. The parent folder holds the copy and the mark, and nothing else.
# remove needs the same HOME or XDG_STATE_HOME as make.
#
# Exit codes:
#   0   done
#   1   the copy couldn't be made or deleted
#   2   refused: nothing was made or deleted
#   64  usage
#
# Requires: bash 3.2+, git.

set -uo pipefail

PROG=scratch-copy.sh
say() { printf '%s: %s\n' "$PROG" "$*" >&2; }
refuse() { say "refused: $*"; exit 2; }
fail() { say "$*"; exit 1; }
usage() {
    say "$*"
    cat >&2 <<EOF
usage: $PROG make [--repo <dir>] [--list] <commit> [<path>...]
       $PROG remove <copy>
make writes the commit's files, or only those under each <path> from the
repository's root, into a new folder under \$TMPDIR (/tmp when unset) and prints
the copy's path. It leaves out .claude and .niwa; a test that needs them uses a
tracked worktree (git worktree add, or the way your workspace makes one).
--list prints the files and makes no copy.
remove deletes a copy, given the path make printed. It refuses a copy that holds
a .claude, .niwa or .git by then, so don't run git init in one. If it refuses,
do what the refusal says; if it names no step, leave the folder and report the
path. A removal that was cut off can be run again.
EOF
    exit 64
}

# A git hook sets the first four for its own repository, and they would win over
# -C. The others change which attributes or files git picks, or whether it sees
# a repository around a folder.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_ATTR_SOURCE \
    GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS \
    GIT_CEILING_DIRECTORIES
# The repository's own hooks don't run for a copy, and git starts no file watcher,
# which would write into the repository's git folder.
git() { command git -c core.hooksPath=/dev/null -c core.fsmonitor=false "$@"; }

# need_records -- sets RECORDS, the folder the records are in.
need_records() {
    local state=${XDG_STATE_HOME:-}
    [ -n "$state" ] || state=${HOME:+$HOME/.local/state}
    case "$state" in
        /*) RECORDS="$state/shirabe/scratch-copies" ;;
        *) refuse "no absolute XDG_STATE_HOME or HOME to keep the record of a copy in" ;;
    esac
}

present() { [ -e "$1" ] || [ -L "$1" ]; }

# identity <dir> -- its device and inode, on GNU or BSD stat.
identity() { stat -c '%d:%i' -- "$1" 2>/dev/null || stat -f '%d:%i' -- "$1" 2>/dev/null; }

# The folder around the copy, and the copy's record.
BOX=""
RECORD=""

# --- make --------------------------------------------------------------------

# drop_box -- an unfinished copy goes again, with the box this process created.
drop_box() {
    [ -n "$BOX" ] || return 0
    rm -rf -- "$BOX"
    [ -z "$RECORD" ] || rm -f -- "$RECORD"
}

# leave_out <top> -- takes .claude and .niwa, whether folder, file or link, out
# of the temporary index. The one place that says what is left out. It is a step
# of its own because git ls-files misreads an exclude pattern given beside a
# path: it cuts the paths' common folder off the pattern's start too.
leave_out() {
    local name specs=()
    for name in .claude .niwa; do specs+=(":(icase,glob)**/$name" ":(icase,glob)**/$name/**"); done
    git -C "$1" ls-files -z -- "${specs[@]}" |
        git -C "$1" -c core.splitIndex=false update-index -z --force-remove --stdin
}

# selected <top> [<path>...] -- the files a copy holds, each ended by a NUL,
# read from the temporary index once leave_out has been through it.
selected() {
    local top=$1 path specs=()
    shift
    for path in "$@"; do specs+=(":(literal)${path%/}"); done
    git -C "$top" ls-files -z -- ${specs[@]+"${specs[@]}"}
}
LEFT_OUT=".claude and .niwa are left out, and a test that needs them uses a tracked worktree (git worktree add, or the way your workspace makes one)"

make_copy() {
    local repo=. list="" top gitdir commit tmp inside token box_id copy_id path
    while :; do
        case "${1:-}" in
            --repo)
                [ $# -ge 2 ] && [ -n "$2" ] || usage "--repo needs a directory"
                repo=$2
                shift 2 ;;
            --list) list=1; shift ;;
            *) break ;;
        esac
    done
    [ $# -ge 1 ] || usage "make needs a commit"
    case "$1" in ""|-*) usage "not a commit: $1" ;; esac
    [ -n "$list" ] || need_records

    top=$(git -C "$repo" rev-parse --show-toplevel) && [ -n "$top" ] || fail "no git work tree at $repo"
    gitdir=$(git -C "$top" rev-parse --absolute-git-dir) || fail "no git folder for $top"
    commit=$(git -C "$top" rev-parse --verify --quiet "$1^{commit}") || fail "no commit $1 in $top"
    shift
    for path in "$@"; do [ -n "${path%/}" ] || usage "an empty path"; done

    tmp=$(CDPATH="" cd -P -- "${TMPDIR:-/tmp}" && pwd -P) || fail "can't use the temporary directory ${TMPDIR:-/tmp}"
    case "$tmp" in
        /) refuse "the temporary directory is /" ;;
        *$'\n'*) refuse "the temporary directory has a line break in its name" ;;
    esac
    # Inside a repository, git and an agent would take the copy as part of it.
    if inside=$(LC_ALL=C git -C "$tmp" rev-parse --git-dir 2>&1); then
        refuse "the temporary directory $tmp lies in a git repository, $inside"
    fi
    case "$inside" in
        *"not a git repository"*) ;;
        *) refuse "can't tell whether $tmp lies in a git repository: $inside" ;;
    esac

    trap drop_box EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    BOX=$(mktemp -d "$tmp/shirabe-scratch-copy.XXXXXX") || fail "can't make a folder in $tmp"

    export GIT_INDEX_FILE="$BOX/index"
    # The repository's own settings mustn't leave files out or write beside its index.
    git -C "$top" -c core.sparseCheckout=false -c core.splitIndex=false read-tree "$commit" || fail "can't read $commit"
    leave_out "$top" || fail "can't leave .claude and .niwa out"
    for path in "$@"; do
        [ "$(selected "$top" "$path" | wc -c)" -gt 0 ] ||
            fail "no files at $commit under $path; give a file or folder from the repository's root. $LEFT_OUT"
    done
    if [ "$(selected "$top" "$@" | wc -c)" -eq 0 ] && [ -n "$(git -C "$top" ls-tree --name-only "$commit")" ]; then
        fail "$commit has no files a copy may hold. $LEFT_OUT"
    fi
    if [ -n "$list" ]; then
        selected "$top" "$@" | tr '\0' '\n' || fail "can't list the files of $commit"
        return 0
    fi
    mkdir -p -- "$RECORDS" || fail "can't make $RECORDS"
    mkdir "$BOX/copy" || fail "can't make $BOX/copy"
    # With the empty copy as its work tree, git reads the attributes (line
    # endings, filters) from the index: the commit's, not the checked-out ones.
    selected "$top" "$@" |
        GIT_DIR="$gitdir" GIT_WORK_TREE="$BOX/copy" git -C "$BOX/copy" checkout-index -z --stdin ||
        fail "can't write the files of $commit"
    unset GIT_INDEX_FILE
    rm -f -- "$BOX/index" || fail "can't remove the temporary index"

    token=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n') && [ "${#token}" -eq 32 ] || fail "can't make a token"
    box_id=$(identity "$BOX") && [ -n "$box_id" ] || fail "can't read the device and inode of $BOX"
    copy_id=$(identity "$BOX/copy") && [ -n "$copy_id" ] || fail "can't read the device and inode of $BOX/copy"
    printf '%s\n' "$token" >"$BOX/mark" || fail "can't write the mark"
    RECORD="$RECORDS/${BOX##*/}"
    # remove reads these lines in this order.
    printf '%s\n%s\n%s\n%s\n' "$BOX/copy" "$box_id" "$copy_id" "$token" >"$RECORD" || fail "can't write the record $RECORD"

    say "keep other files somewhere else, not beside the copy: remove refuses while one is there"
    printf '%s\n' "$BOX/copy" || fail "can't print the path"
    trap - EXIT
}

# --- remove ------------------------------------------------------------------

# doubt <why> -- refuses, unless the folder around the copy is gone by now:
# another removal or the system's cleaning took it, or somebody moved it, and
# the record is all that is left here.
# Unless that folder's own parent can be searched, nobody can tell: a disk may
# be missing, or a permission.
doubt() {
    [ -d "${BOX%/*}" ] && [ -x "${BOX%/*}" ] || refuse "can't look into ${BOX%/*}"
    if ! present "$BOX"; then
        rm -f -- "$RECORD" || fail "can't delete the record $RECORD"
        say "there is no folder at $BOX any more; cleared the record"
        exit 0
    fi
    refuse "$*"
}

remove_copy() {
    local copy path real found r_path r_id r_copy_id r_token r_rest mark
    [ $# -eq 1 ] || usage "remove takes one path"
    need_records
    copy=$1
    while [ "${copy%/}" != "$copy" ]; do copy=${copy%/}; done
    case "$copy" in
        "") refuse "'$1' is no copy" ;;
        /*) ;;
        *) refuse "$1 isn't the full path make printed" ;;
    esac
    case "$copy/" in
        */../*|*/./*|*//*) refuse "$1 has '.', '..' or '//' in it; give the path make printed" ;;
    esac
    BOX=${copy%/*}
    [ -n "$BOX" ] || refuse "$1 is directly under /"
    [ "${BOX%/*}" != "" ] || refuse "$BOX is directly under /"
    for path in "$BOX" "$copy"; do
        real=$(cd -P -- "$path" 2>/dev/null && pwd -P)
        [ -z "$real" ] || [ "$real" = "$path" ] ||
            refuse "$1 is a symbolic link, or one is on the way to it; give the path make printed"
    done

    RECORD="$RECORDS/${BOX##*/}"
    [ -f "$RECORD" ] && [ ! -L "$RECORD" ] ||
        refuse "no record $RECORD: $1 was removed already, or this script didn't make it, or made it with another HOME or XDG_STATE_HOME; if the folder is there, leave it and report the path"
    r_path="" r_id="" r_copy_id="" r_token="" r_rest=""
    {
        IFS= read -r r_path && IFS= read -r r_id && IFS= read -r r_copy_id && IFS= read -r r_token
        IFS= read -r r_rest
    } <"$RECORD"
    [ -n "$r_path" ] && [ -n "$r_copy_id" ] && [ -n "$r_id" ] && [ "${#r_token}" -eq 32 ] && [ -z "$r_rest" ] ||
        refuse "the record $RECORD can't be read"
    [ "$copy" = "$r_path" ] || refuse "$1 isn't the path in its record"

    # The copy may be gone, when a removal was cut off or another is at work.
    # Whatever is still there has to agree with the record.
    [ "$(identity "$BOX")" = "$r_id" ] || doubt "$BOX isn't the folder this script made at that path"
    [ "$(identity "$copy")" = "$r_copy_id" ] || ! present "$copy" ||
        doubt "$copy isn't the folder this script made at that path"
    mark=""
    [ ! -f "$BOX/mark" ] || [ -L "$BOX/mark" ] || IFS= read -r mark 2>/dev/null <"$BOX/mark"
    # With copy and mark both gone there is only an empty folder to delete, and
    # rmdir deletes nothing else.
    if present "$copy" || present "$BOX/mark"; then
        [ -n "$mark" ] || doubt "$BOX has no mark"
        [ "$mark" = "$r_token" ] || doubt "the mark in $BOX isn't the one this script wrote"
    fi

    found=$(find "$BOX" -mindepth 1 -maxdepth 1 ! -name copy ! -name mark) || doubt "can't look through $BOX"
    [ -z "$found" ] || refuse "something else is beside the copy; if you made this file, move it out and run remove again; if you didn't, leave the folder and report the path: $found"
    # make never writes these, so somebody put them there: settings, or a
    # repository or worktree whose work may exist nowhere else.
    if present "$copy"; then
        found=$(find "$copy" \( -iname .claude -o -iname .niwa -o -iname .git \) -prune -print) || ! present "$copy" ||
            refuse "can't look through all of $1"
        [ -z "$found" ] || refuse "nothing was deleted, since the copy holds something make didn't put there; leave it and report the path: $found"
    fi

    # What counts is that each is gone, whichever removal took it. The order
    # matters when a removal is cut off: the mark has to be there as long as any
    # of the copy is, and the record goes last.
    if [ -n "$mark" ]; then
        rm -rf -- "$copy" || ! present "$copy" ||
            fail "couldn't delete all of $copy; put right what rm names above, then run remove again"
        rm -f -- "$BOX/mark"
    fi
    rmdir -- "$BOX" 2>/dev/null || ! present "$BOX" ||
        fail "the copy is deleted, but the folder around it isn't: look at what $BOX holds, then run remove again"
    rm -f -- "$RECORD" || fail "the copy is deleted, but its record $RECORD isn't"
    printf 'removed=%s\n' "$copy"
}

case "${1:-}" in
    make) shift; make_copy "$@" ;;
    remove) shift; remove_copy "$@" ;;
    *) usage "say make or remove" ;;
esac
