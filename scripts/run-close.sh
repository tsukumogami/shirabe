#!/usr/bin/env bash
# run-close.sh -- the end of a /work-on or /execute run: is the worktree
# closed, and is the run-end brief written?
#
# Usage:
#   scripts/run-close.sh baseline <session> [<from-session>]
#   scripts/run-close.sh enter <session>
#   scripts/run-close.sh check <session>
#   scripts/run-close.sh write <session> <reasoning-file>
#   scripts/run-close.sh brief <session>
#   scripts/run-close.sh is-child <session>
#
# Run it from the run's worktree. It wraps closing-step.sh (stray files and
# unpushed commits) and handoff-brief.sh (the brief), and adds what only the
# run knows: what was in the worktree before the run opened, and which head was
# pushed when it reached its end. It deletes, commits and pushes nothing.
#
# baseline records, in the session's closing_baseline key, the head and every
# stray or uncommitted file present as the run opens, so the end of the run
# doesn't stop on files the run didn't make. The openers call it, only for a
# session they just created: recorded on a resume, it would cover the run's
# own leftovers. With <from-session>, it copies that session's record instead;
# when that one has none, it records nothing, and every leftover counts. A fix
# round and a run that continues a waiting one are opened that way.
# /execute's opener doesn't use that form: when it replaces a finished run it
# puts that run's record back itself, and with none it calls baseline without
# <from-session>, which records what is there now.
#
# enter records, in closing_head, the head the remote branch has as the run
# reaches its end, as this checkout last saw it: the upstream's commit, or
# `none` without an upstream; and HEAD in place of either when it was pushed all
# the same, as check finds that out below. It stands in for
# the head CI passed on. It keeps a value already there, so ticking again
# changes nothing; an empty value, which the route back to CI writes, is
# recorded afresh.
#
# check is the gate. Each thing in the way is one line and one
# ::koto-finding:: line:
#   stray: <path>         a file git doesn't track or ignore
#   uncommitted: <path>   a tracked file with a change that isn't committed
#   unpushed: <commit>    a commit the remote branch doesn't have
#   no-upstream: <branch> / detached:   nothing says where the commits went;
#                         no-upstream is followed by an unpushed line per
#                         commit that is only here
# A leftover the baseline names is printed as `there before this run` and
# doesn't stop it. The baseline holds paths, not contents, so a change this run
# made to such a file isn't seen: write says so, and has the brief name the
# first 20 and count the rest. no-upstream and detached stop it only when HEAD is on no
# remote branch and moved since the run opened. A commit the upstream doesn't
# have isn't unpushed when the remote branch of this branch's own name has it,
# or, with no remote branch of that name, any other: the upstream can be the
# branch this one was made from. With nothing in the way, a
# head other than closing_head is head-moved: CI may not have passed on it. A
# head the run opened on is never head-moved, since the run committed nothing.
#
# What this clone knows of the remote can be missing or old: a single-branch
# clone keeps no ref for a new branch, and a push whose answer was lost leaves
# the old one. So before no-upstream or unpushed stops the run, and before enter
# records a head other than HEAD, the remote is asked once with `git ls-remote`
# where the branch stands. A commit is pushed when the branch stands at it, or
# at a commit this clone has with it in its history. When the remote can't be
# asked, or stands at a commit this clone doesn't have, the run stays stopped and
# the line says so. The read ends after 10 seconds and asks for no password.
#
# A pull request merged from this branch settles no-upstream, unpushed and
# head-moved for each commit its head holds: a merge often deletes the branch,
# and a squash leaves HEAD on no remote branch. The merged head can be ahead of
# HEAD, as after "Update branch" on GitHub. gh is asked only when one of the three
# would stop the run. When gh fails, or this clone doesn't have the merged head,
# the run stays stopped and the line says so and names the way out: tick again,
# or one `git fetch` for each head it lacks. This script fetches nothing.
#
# write runs the same check, then `handoff-brief.sh write --event end` for the
# session, and records the head the brief was written at in
# closing_brief_head.
#
# brief is the second gate: the end brief is there and was written at HEAD,
# and check still passes.
#
# A child run passes check and brief at once, and write writes nothing for it:
# the run that owns its branch checks its own checkout, and writes the brief. A
# child is a session with a koto parent (session-role.sh), or one opened with
# SHARED_BRANCH: another session owns its branch, its pushes and its pull
# request. That second kind is a coordinated run's work item, which has no koto
# parent and whose commits stay local until the node is done. A child in a
# worktree of its own, a coordinated node's or a grouped step's, gets no closing
# check, though landing a grouped step refuses uncommitted changes to tracked
# files (step-group.sh). A run whose
# result_route is already_complete opened no pull request, so no head of its
# has a CI result to hold it to.
#
# is-child answers that question alone, for a route that must not enter a
# closing state at all. It reads no worktree. When koto's parent can't be read
# and there's no SHARED_BRANCH to settle it, it is 2, never a child, so a failed
# read here lets no run past a closing state. ci_pass_counting in work-on.md asks
# session-role.sh itself and takes an unread role for a child's: a run whose role
# can't be read there still ends without its closing step.
#
# Exit codes:
#   0  baseline, enter, write: done. check: closed. brief: written, at HEAD.
#      check, write, brief: a child run, for which nothing is done. is-child: a
#      child run
#   1  check, write: something is in the way, named. brief: not written, or
#      written at another head. write: the brief was refused. is-child: a root
#      run
#   2  could not tell: git, koto or jq failed, or a usage error
#   3  check: the head moved since enter recorded it. brief: check no longer
#      passes
#
# bash 3.2.

set -uo pipefail

PROG=run-close.sh
HERE=$(cd "$(dirname "$0")" && pwd)
BASELINE_KEY=closing_baseline
HEAD_KEY=closing_head
BRIEF_HEAD_KEY=closing_brief_head
BRIEF_KEY=brief/brief.md
NL='
'

fault() {
    printf '%s: %s\n' "$PROG" "$1" >&2
    exit 2
}

usage() {
    sed -n '6,11p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
}

g() {
    git -c core.fsmonitor=false -c core.hooksPath=/dev/null -c log.showSignature=false "$@"
}

# clean <text>: control characters shown as ?, as closing-step.sh prints them.
clean() {
    printf '%s' "$1" | LC_ALL=C tr '[:cntrl:]' '?'
}

# get <key>: the key's value, empty when it isn't set. A session koto can't
# read is a fault, never an unset key.
get() {
    local rc
    koto context exists "$SESSION" "$1" >/dev/null
    rc=$?
    case "$rc" in
        0) koto context get "$SESSION" "$1" ;;
        1) return 0 ;;
        *) return 2 ;;
    esac
}

put() {
    printf '%s\n' "$2" | koto context add "$SESSION" "$1" >/dev/null \
        || fault "could not record $1 in session [$SESSION]"
}

# finding <rule> <message>
finding() {
    jq -rn --arg r "closing/$1" --arg m "$2" \
        '"::koto-finding::" + ({rule_id: $r, level: "error", message: $m} | tojson)'
}

# leftovers: one line per thing in the worktree, from closing-step.sh plus the
# tracked files it doesn't look at. Sets LEFT; faults when either can't tell.
# Here and below, a read of a name is bytewise: in a UTF-8 locale bash 5 takes
# the separator after a name that ends in half a character for the rest of it,
# and loses the next name or gives it this one's mark.
LEFT=""
leftovers() {
    local out rc rec path skip=0 tmp l
    out=$("$HERE/closing-step.sh" "$TOP" 2>&1)
    rc=$?
    [ "$rc" -le 1 ] || fault "closing-step.sh could not check the worktree: $out"
    LEFT=""
    while IFS= LC_ALL=C read -r l; do
        case "$l" in
            stray:*|detached:*|no-upstream:*|unpushed:*) LEFT="$LEFT$l$NL" ;;
        esac
    done <<EOF
$out
EOF
    tmp=$(umask 077 && mktemp "${TMPDIR:-/tmp}/run-close.XXXXXX") || fault "cannot create a temporary file"
    if ! g -C "$TOP" status --porcelain=v1 -z --untracked-files=no >"$tmp"; then
        rm -f -- "$tmp"
        fault "git status failed in [$TOP]"
    fi
    # -z writes a rename as two records, the new path then the old one.
    while IFS= LC_ALL=C read -r -d '' rec; do
        if [ "$skip" -eq 1 ]; then
            skip=0
            continue
        fi
        path="${rec:3}"
        case "${rec:0:2}" in
            *R*|*C*) skip=1 ;;
        esac
        LEFT="${LEFT}uncommitted: $(clean "$path")$NL"
    done <"$tmp"
    rm -f -- "$tmp"
}

# on_remote: a remote branch already holds HEAD, so no commit is only here.
on_remote() {
    [ -n "$(g branch -r --contains HEAD 2>/dev/null)" ]
}

# pushed <commit>: the remote branch of this branch's own name holds the
# commit, or, when no remote has one of that name, some remote branch does. A
# branch made from origin/main and pushed without -u keeps origin/main as its
# upstream, so @{u} says nothing about where its commits are.
pushed() {
    local branch where=refs/remotes
    branch=$(g symbolic-ref --quiet --short HEAD) || branch=""
    if [ -n "$branch" ] && [ -n "$(g for-each-ref "refs/remotes/*/$branch")" ]; then
        where="refs/remotes/*/$branch"
    fi
    [ -n "$(g for-each-ref --contains "$1" "$where")" ]
}

# limited <seconds> <command>...: run the command, and kill it with everything
# it started once the seconds are up. macOS has no timeout(1). Job control gives
# the command and the watcher a process group each.
limited() {
    local secs="$1" pid w rc
    shift
    set -m
    "$@" </dev/null &
    pid=$!
    (exec >/dev/null 2>&1 </dev/null; sleep "$secs"; kill -KILL -- "-$pid") &
    w=$!
    set +m
    wait "$pid"
    rc=$?
    kill -KILL -- "-$w" 2>/dev/null
    wait "$w" 2>/dev/null
    return "$rc"
}

# read_heads <remote> <own ref> [<other ref>]: where those branches stand on the
# remote now; <own ref> can be empty. REMOTE_HEADS gets each head this clone has,
# and REMOTE_NOTE the words for one it doesn't have, or for a remote that didn't
# answer. The remote is asked at the address it is pushed to. Nothing asks for a
# password: git doesn't prompt or start an askpass program, and ssh runs in batch
# mode unless an ssh command is set already. git's own message isn't shown, since
# it can hold an address with a sign-in in it, and neither is a remote that is
# given as an address and not by name.
read_heads() {
    local remote="$1" own="$2" other="${3:-}" from="$1" name="" url out oid ref
    [[ ! "$remote" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || name=$remote
    if url=$(g remote get-url --push "$remote" 2>/dev/null) \
        && [ "$url" != "$(g remote get-url "$remote" 2>/dev/null)" ]; then
        from=$url
    fi
    if ! out=$(
        export GIT_TERMINAL_PROMPT=0 GIT_ASKPASS='' SSH_ASKPASS=''
        [ -n "${GIT_SSH_COMMAND:-}${GIT_SSH:-}" ] || g config --get core.sshCommand >/dev/null \
            || export GIT_SSH_COMMAND="ssh -o BatchMode=yes"
        limited 10 git -c core.fsmonitor=false -c core.hooksPath=/dev/null -c credential.interactive=false \
            ls-remote -- "$from" ${own:+"$own"} ${other:+"$other"} 2>/dev/null
    ); then
        REMOTE_NOTE="$REMOTE_NOTE (${name:-the remote} couldn't be asked whether it has this)"
        return 0
    fi
    while IFS=$'\t' read -r oid ref; do
        # ls-remote also lists a branch whose name only ends the same way.
        [ -n "$ref" ] || continue
        [ "$ref" = "$own" ] || [ "$ref" = "$other" ] || continue
        [[ "$oid" =~ ^[0-9a-f]+$ ]] || continue
        if GIT_NO_LAZY_FETCH=1 g cat-file -e "$oid^{commit}" 2>/dev/null; then
            REMOTE_HEADS+=("$oid")
        elif [ "$ref" = "$own" ] && [ -n "$name" ]; then
            REMOTE_NOTE="$REMOTE_NOTE (may have landed: $name has ${ref#refs/heads/} at $oid, which this clone doesn't have; run git fetch $name $oid; then tick again)"
        else
            REMOTE_NOTE="$REMOTE_NOTE (${name:-the remote} has ${ref#refs/heads/} at $oid, which this clone doesn't have)"
        fi
    done <<<"$out"
}

# ask_remote: ask, once, where the branch this run pushes stands on the remote.
# This clone's own copy can be missing or old: a single-branch clone keeps none
# of a new branch, and a push whose answer was lost leaves the old one. Two
# branches count, the one of this branch's own name where a push goes, and the
# one it tracks, which can have another name or be on another remote. It can
# also be the main branch this one was made from, so a head of it that this clone
# lacks is no sign that the commit was pushed. Nothing is fetched and no ref moves.
REMOTE_HEADS=()
REMOTE_NOTE=""
REMOTE_ASKED=0
ask_remote() {
    local branch to up merge
    [ "$REMOTE_ASKED" -eq 0 ] || return 0
    REMOTE_ASKED=1
    branch=$(g symbolic-ref --quiet --short HEAD) || return 0
    up=$(g config --get "branch.$branch.remote") || up=""
    merge=$(g config --get "branch.$branch.merge") || merge=""
    # A `.` is this repository: the branch tracks a local one.
    [ "$up" != . ] && [ -n "$merge" ] || up=""
    to=$(g config --get "branch.$branch.pushRemote") || to=$(g config --get remote.pushDefault) || to=origin
    if [ "$up" = "$to" ] && [ "$merge" != "refs/heads/$branch" ]; then
        read_heads "$to" "refs/heads/$branch" "$merge"
        return 0
    fi
    if [ "$up" = "$to" ] || g config --get "remote.$to.url" >/dev/null; then
        read_heads "$to" "refs/heads/$branch"
    fi
    if [ -n "$up" ] && [ "$up" != "$to" ]; then
        if [ "$merge" = "refs/heads/$branch" ]; then read_heads "$up" "$merge"; else read_heads "$up" "" "$merge"; fi
    fi
}

# at_remote <commit>: the remote has the commit, as asked just now: the branch
# stands at it, or at a commit this clone has with it in its history. False also
# when that can't be told; REMOTE_NOTE then says why.
at_remote() {
    local oid
    ask_remote
    for oid in ${REMOTE_HEADS[@]+"${REMOTE_HEADS[@]}"}; do
        g merge-base --is-ancestor "$1" "$oid"
        case $? in
            0) return 0 ;;
            1) ;;
            *) fault "git could not compare $1 with the remote head $oid" ;;
        esac
    done
    return 1
}

# ask_merged: ask GitHub, once, for the pull requests merged from this branch.
# MERGED gets the head of each one this clone has. MAYBE gets the words that go
# after a commit when the answer can't be had or compared: gh failed, or a
# merged head isn't in this clone. They name the way out; nothing is fetched
# here, not even by git itself in a partial clone.
MERGED=()
MAYBE=""
ASKED=0
ask_merged() {
    local branch heads oid remote missing=""
    [ "$ASKED" -eq 0 ] || return 0
    ASKED=1
    branch=$(g symbolic-ref --quiet --short HEAD) || return 0
    if ! heads=$(gh pr list --head "$branch" --state merged --json headRefOid --jq '.[].headRefOid'); then
        MAYBE=" (may have landed: GitHub couldn't be asked; tick again once it answers)"
        return 0
    fi
    remote=$(g config --get "branch.$branch.remote") || remote=origin
    [[ "$remote" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || remote=origin
    while IFS= read -r oid; do
        [[ "$oid" =~ ^[0-9a-f]+$ ]] || continue
        if GIT_NO_LAZY_FETCH=1 g cat-file -e "$oid^{commit}" 2>/dev/null; then
            MERGED+=("$oid")
        else
            # One command per head: a head the remote no longer has fails the
            # whole fetch it is in.
            missing="$missing git fetch $remote $oid;"
        fi
    done <<<"$heads"
    [ -z "$missing" ] || MAYBE=" (may have landed: this clone doesn't have the merged head; run$missing then tick again)"
}

# landed <commit>: a pull request merged from this branch held the commit: its
# head is the commit, or has it in its history, as after "Update branch" on
# GitHub. False also when that can't be told; MAYBE then says why.
landed() {
    local oid
    ask_merged
    for oid in ${MERGED[@]+"${MERGED[@]}"}; do
        g merge-base --is-ancestor "$1" "$oid"
        case $? in
            0) return 0 ;;
            1) ;;
            *) fault "git could not compare $1 with the merged head $oid" ;;
        esac
    done
    return 1
}

# only_here: one `unpushed:` line per commit that no remote branch has and no
# merged pull request held. With no upstream, closing-step.sh names none. Call
# ask_remote and ask_merged first: this runs in a subshell and only reads what
# they set.
only_here() {
    local out l
    out=$(g log --format='%H %s' HEAD --not --remotes ${REMOTE_HEADS[@]+"${REMOTE_HEADS[@]}"} \
        ${MERGED[@]+"${MERGED[@]}"}) || fault "git log failed in [$TOP]"
    while IFS= LC_ALL=C read -r l; do
        [ -z "$l" ] || printf 'unpushed: %s%s%s\n' "$(clean "$l")" "$REMOTE_NOTE" "$MAYBE"
    done <<<"$out"
}

# marked <baseline>: each line of LEFT, in order, with `=` before it when the
# baseline has that very line and `-` when it doesn't. One awk for all of them: a
# checkout can hold thousands of older files, and a program started for each would
# outlast the gate. LEFT has no empty line, so the first one ends it.
marked() {
    printf '%s\n%s\n' "$LEFT" "$1" | LC_ALL=C awk '
        !base && $0 == "" { base = 1; next }
        !base { left[++n] = $0; next }
        { has[$0] = 1 }
        END { for (i = 1; i <= n; i++) { m = (left[i] in has) ? "=" : "-"; print m left[i] } }'
}

# closed: run the check. Sets FOUND to what is in the way and OLDER to the
# files the baseline excuses, prints what it excuses, and returns 0, 1 or 3
# (see the header).
FOUND=""
OLDER=""
closed() {
    local base lines old l at route oid unmoved=0
    FOUND="" OLDER=""
    leftovers
    base=$(get "$BASELINE_KEY") || fault "could not read $BASELINE_KEY in session [$SESSION]"
    if grep -qxF -- "head: $HEAD" <<<"$base"; then unmoved=1; fi
    if [ -n "$LEFT" ]; then
        lines=$(marked "$base") || fault "could not compare the worktree with $BASELINE_KEY"
        while IFS= LC_ALL=C read -r l; do
            old="${l:0:1}"
            l="${l:1}"
            case "$l" in
                stray:*|uncommitted:*)
                    if [ "$old" = "=" ]; then
                        printf 'there before this run: %s\n' "$l"
                        OLDER="$OLDER$l$NL"
                        continue
                    fi
                    ;;
                *)
                    if [ "$unmoved" -eq 1 ]; then
                        printf 'there before this run: %s\n' "$l"
                        continue
                    fi
                    case "$l" in
                        no-upstream:*|detached:*) on_remote && continue ;;
                        unpushed:*)
                            oid="${l#unpushed: }"
                            pushed "${oid%% *}" && continue
                            at_remote "${oid%% *}" && continue
                            landed "${oid%% *}" && continue
                            l="$l$REMOTE_NOTE$MAYBE"
                            ;;
                    esac
                    case "$l" in
                        no-upstream:*)
                            at_remote "$HEAD" && continue
                            landed "$HEAD" && continue
                            l="$l$NL$(only_here)" || exit 2
                            ;;
                    esac
                    ;;
            esac
            FOUND="$FOUND$l$NL"
        done <<EOF
$lines
EOF
        [ -z "$FOUND" ] || return 1
    fi
    route=$(get result_route) || fault "could not read result_route in session [$SESSION]"
    [ "$route" != already_complete ] || return 0
    at=$(get "$HEAD_KEY") || fault "could not read $HEAD_KEY in session [$SESSION]"
    if [ -n "$at" ] && [ "$at" != "$HEAD" ] && [ "$unmoved" -eq 0 ] && ! landed "$HEAD"; then
        FOUND="head-moved: HEAD is $HEAD, and the run reached its end on $at$MAYBE$NL"
        return 3
    fi
    return 0
}

# report <findings 0|1>: FOUND, as lines and, for a gate, as findings.
report() {
    local l
    while IFS= LC_ALL=C read -r l; do
        [ -n "$l" ] || continue
        printf '%s\n' "$l"
        [ "$1" -eq 0 ] || finding "${l%%:*}" "$l"
    done <<EOF
$FOUND
EOF
}

# is_child: true for a child run. session-role.sh answers child, on stderr
# too, when it can't tell; here that must hold the run, not pass it. It answers
# root for a coordinated work item, which has no koto parent, so any session it
# doesn't call a child is asked for the SHARED_BRANCH it was opened with, which
# settles it whether or not the role could be read. koto prints no variables, so
# that comes from the session's log: its first workflow_initialized event, with
# no later line read, so a bad one doesn't matter.
is_child() {
    local err role unread dir shared
    err=$(umask 077 && mktemp "${TMPDIR:-/tmp}/run-close.XXXXXX") || fault "cannot create a temporary file"
    role=$("$HERE/../skills/work-on/scripts/session-role.sh" "$SESSION" 2>"$err")
    unread=""
    [ "$role" = root ] || unread=$(cat "$err")
    rm -f -- "$err"
    [ "$role" != child ] || [ -n "$unread" ] || return 0
    dir=$(koto session dir "$SESSION") || fault "could not locate the directory of session [$SESSION]"
    shared=$(jq -Rrn '([first(inputs | fromjson? | select(type == "object" and .type == "workflow_initialized"))][0]
        // error("no workflow_initialized event")) | .payload.variables.SHARED_BRANCH // ""' \
        "$dir/koto-$SESSION.state.jsonl") \
        || fault "could not read the variables of session [$SESSION] from its log"
    [ -z "$shared" ] || return 0
    [ -z "$unread" ] || fault "$unread"
    return 1
}

MODE="${1:-}"
SESSION="${2:-}"
[ -n "$SESSION" ] || usage
case "$MODE" in
    baseline) [ "$#" -le 3 ] || usage ;;
    write)    [ "$#" -eq 3 ] || usage ;;
    enter|check|brief|is-child) [ "$#" -eq 2 ] || usage ;;
    *) usage ;;
esac
for t in koto git jq; do
    command -v "$t" >/dev/null || fault "$t is not on PATH"
done

if [ "$MODE" = is-child ]; then
    is_child
    exit $?
fi

if [ "$MODE" = baseline ] && [ -n "${3:-}" ]; then
    TO=$SESSION
    SESSION=$3
    base=$(get "$BASELINE_KEY") || fault "could not read $BASELINE_KEY in session [$SESSION]"
    SESSION=$TO
    [ -z "$base" ] || put "$BASELINE_KEY" "$base"
    exit 0
fi

TOP=$(g rev-parse --show-toplevel) || fault "not inside a git work tree"
HEAD=$(g rev-parse HEAD) || fault "HEAD has no commit"

case "$MODE" in
    baseline)
        leftovers
        # In a UTF-8 locale GNU grep leaves out a name that isn't UTF-8.
        put "$BASELINE_KEY" "head: $HEAD$NL$(LC_ALL=C grep -E '^(stray|uncommitted): ' <<<"$LEFT")"
        ;;
    enter)
        at=$(get "$HEAD_KEY") || fault "could not read $HEAD_KEY in session [$SESSION]"
        [ -z "$at" ] || exit 0
        if ! at=$(g rev-parse --verify --quiet '@{u}'); then
            if on_remote || at_remote "$HEAD"; then at=$HEAD; else at=none; fi
        elif ! g merge-base --is-ancestor HEAD "$at" && { pushed "$HEAD" || at_remote "$HEAD"; }; then
            at=$HEAD
        fi
        put "$HEAD_KEY" "$at"
        ;;
    check)
        if is_child; then
            echo "closing=not-ours (a child run: its parent checks only the checkout the parent runs in)"
            exit 0
        fi
        closed
        rc=$?
        report 1
        [ "$rc" -ne 0 ] || echo "closing=pass"
        exit "$rc"
        ;;
    write)
        if is_child; then
            echo "brief=not-ours (a child run: its parent writes the brief, so none was written here)"
            exit 0
        fi
        closed
        rc=$?
        if [ -n "$OLDER" ]; then
            n=$(LC_ALL=C grep -c . <<<"$OLDER")
            note="$n untracked or changed when this run opened and still so; this run may have changed them too, and nothing compared them"
            printf '%s\n' "$note"
            # At most 20 names, so a long list takes little of the brief's size limit.
            OLDER="$note$NL$(LC_ALL=C sed -n '1,20p' <<<"$OLDER")"
            [ "$n" -le 20 ] || OLDER="$OLDER${NL}and $((n - 20)) more"
        fi
        if [ "$rc" -ne 0 ]; then
            echo "$PROG: the worktree isn't closed, so no brief was written" >&2
            report 0
            exit 1
        fi
        KOTO_SESSION="$SESSION" "$HERE/handoff-brief.sh" write --reasoning "$3" --event end \
            ${OLDER:+--older "$OLDER"} || exit $?
        put "$BRIEF_HEAD_KEY" "$HEAD"
        ;;
    brief)
        if is_child; then
            echo "brief=not-ours (a child run: its parent writes the brief)"
            exit 0
        fi
        closed
        rc=$?
        if [ "$rc" -ne 0 ]; then
            report 1
            exit 3
        fi
        brief=$(get "$BRIEF_KEY") || fault "could not read $BRIEF_KEY in session [$SESSION]"
        at=$(get "$BRIEF_HEAD_KEY") || fault "could not read $BRIEF_HEAD_KEY in session [$SESSION]"
        if ! grep -qx 'event: end' <<<"${brief%%"$NL## "*}"; then
            finding brief-missing "the run-end brief is not written yet"
            exit 1
        fi
        if [ "$at" != "$HEAD" ]; then
            finding brief-stale "the run-end brief was written at ${at:-no recorded head}, and HEAD is $HEAD: write it again"
            exit 1
        fi
        echo "brief=written"
        ;;
esac
exit 0
