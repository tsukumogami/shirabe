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
#           uses a tracked worktree (git worktree add) instead. --list prints
#           the files the copy would hold, and makes none.
#   remove  takes the path make printed and deletes that copy. It deletes
#           nothing unless the folder is one this script made, and nothing
#           when a .claude, .niwa or .git has turned up inside it since.
#
# How a folder is known as this script's own: make writes a record outside the
# copy, ${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/scratch-copies/<name>,
# with the copy's path, the device and inode of its parent folder, and a random
# token, and puts the token in a mark file beside the copy. remove needs all of
# them to agree. A folder that was moved or copied has another path or inode,
# and a mark somebody else wrote has no record. The parent folder holds the
# copy and the mark, and nothing else.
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
    say "usage: $PROG make [--repo <dir>] [--list] <commit> [<path>...] | $PROG remove <copy>"
    exit 64
}

# A git hook sets these for its own repository, and they would win over -C.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX

STATE_HOME=${XDG_STATE_HOME:-}
[ -n "$STATE_HOME" ] || STATE_HOME=${HOME:+$HOME/.local/state}
case "$STATE_HOME" in
    /*) RECORDS="$STATE_HOME/shirabe/scratch-copies" ;;
    *) refuse "no absolute XDG_STATE_HOME or HOME to keep the record of a copy in" ;;
esac

# identity <dir> -- its device and inode, on GNU or BSD stat.
identity() { stat -c '%d:%i' -- "$1" 2>/dev/null || stat -f '%d:%i' -- "$1" 2>/dev/null; }

# --- make --------------------------------------------------------------------

BOX=""
RECORD=""
# drop_box -- an unfinished copy goes again, with the box this process created.
drop_box() {
    [ -n "$BOX" ] || return 0
    rm -rf -- "$BOX"
    [ -z "$RECORD" ] || rm -f -- "$RECORD"
}

# selected <top> [<path>...] -- the files a copy holds, each ended by a NUL,
# read from the temporary index. The one place that says what is left out:
# .claude and .niwa, whether folder, file or link.
selected() {
    local top=$1 path specs=()
    shift
    for path in "$@"; do specs+=(":(literal)${path%/}"); done
    for path in .claude .niwa; do
        specs+=(":(exclude,icase,glob)**/$path" ":(exclude,icase,glob)**/$path/**")
    done
    git -C "$top" ls-files -z -- "${specs[@]}"
}

make_copy() {
    local repo=. list="" top commit tmp inside name token id path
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

    top=$(git -C "$repo" rev-parse --show-toplevel) && [ -n "$top" ] || fail "no git work tree at $repo"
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
    name=${BOX##*/}

    export GIT_INDEX_FILE="$BOX/index"
    # The repository's own settings mustn't leave files out or write beside its index.
    git -C "$top" -c core.sparseCheckout=false -c core.splitIndex=false read-tree "$commit" || fail "can't read $commit"
    for path in "$@"; do
        [ "$(selected "$top" "$path" | wc -c)" -gt 0 ] ||
            fail "$path has no files at $commit that a copy may hold: .claude and .niwa are left out, and a test that needs them uses a tracked worktree (git worktree add)"
    done
    if [ -n "$list" ]; then
        selected "$top" "$@" | tr '\0' '\n' || fail "can't list the files of $commit"
        return 0
    fi
    mkdir "$BOX/copy" || fail "can't make $BOX/copy"
    selected "$top" "$@" | git -C "$top" checkout-index -z --stdin --prefix="$BOX/copy/" ||
        fail "can't write the files of $commit"
    unset GIT_INDEX_FILE
    rm -f -- "$BOX/index" || fail "can't remove the temporary index"

    token=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n') && [ "${#token}" -eq 32 ] || fail "can't make a token"
    id=$(identity "$BOX") && [ -n "$id" ] || fail "can't read the device and inode of $BOX"
    mkdir -p -- "$RECORDS" || fail "can't make $RECORDS"
    printf '%s\n' "$token" >"$BOX/mark" || fail "can't write the mark"
    RECORD="$RECORDS/$name"
    printf '%s\n%s\n%s\n' "$BOX/copy" "$id" "$token" >"$RECORD" || fail "can't write the record $RECORD"

    printf '%s\n' "$BOX/copy" || fail "can't print the path"
    trap - EXIT
}

# --- remove ------------------------------------------------------------------

remove_copy() {
    local copy box name record found r_path r_id r_token r_rest mark
    [ $# -eq 1 ] || usage "remove takes one path"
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
    box=${copy%/*}
    [ -n "$box" ] || refuse "$1 is directly under /"
    [ "${box%/*}" != "" ] || refuse "$box is directly under /"
    [ -d "$copy" ] || refuse "$1 is no folder"
    [ "$(cd -P -- "$copy" && pwd -P)" = "$copy" ] || refuse "$1 is a symbolic link, or one is on the way to it; give the path make printed"

    name=${box##*/}
    record="$RECORDS/$name"
    [ -f "$record" ] && [ ! -L "$record" ] || refuse "$1 has no record, so this script didn't make it here"
    r_path="" r_id="" r_token="" r_rest=""
    { IFS= read -r r_path && IFS= read -r r_id && IFS= read -r r_token; IFS= read -r r_rest; } <"$record"
    [ -n "$r_path" ] && [ -n "$r_id" ] && [ "${#r_token}" -eq 32 ] && [ -z "$r_rest" ] ||
        refuse "the record $record can't be read"
    [ "$copy" = "$r_path" ] || refuse "$1 isn't the path in its record"
    [ "$(identity "$box")" = "$r_id" ] || refuse "$box isn't the folder this script made at that path"
    [ -f "$box/mark" ] && [ ! -L "$box/mark" ] || refuse "$box has no mark"
    mark=""
    IFS= read -r mark <"$box/mark"
    [ "$mark" = "$r_token" ] || refuse "the mark in $box isn't the one this script wrote"

    found=$(find "$box" -mindepth 1 -maxdepth 1 ! -name copy ! -name mark) || refuse "can't look through $box"
    [ -z "$found" ] || refuse "something else is beside the copy: $found"
    # make never writes these, so somebody put them there: settings, or a
    # repository whose commits may exist nowhere else.
    found=$(find "$copy" \( -iname .claude -o -iname .niwa -o -iname .git \) -prune -print) ||
        refuse "can't look through all of $1"
    [ -z "$found" ] || refuse "nothing was deleted, since the copy holds something make didn't put there; leave it and report the path: $found"

    rm -rf -- "$copy" || fail "couldn't delete all of $copy"
    rm -f -- "$box/mark" && rmdir -- "$box" && rm -f -- "$record" || fail "deleted $copy, but not all of $box and $record"
    printf 'removed=%s\n' "$copy"
}

case "${1:-}" in
    make) shift; make_copy "$@" ;;
    remove) shift; remove_copy "$@" ;;
    *) usage "say make or remove" ;;
esac
