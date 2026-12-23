#!/usr/bin/env bash
# session-name.sh -- the koto session name of an issue-backed /work-on run:
# `<WF>` in SKILL.md.
#
# Usage:
#   session-name.sh <N> [<owner/repo>]
#
# Prints one name and exits 0. The repository is <owner/repo> when it is given
# and not empty (the run's ISSUE_REPO), and otherwise the one the current
# directory's `origin` remote names.
#
# The name of a new run is `<owner>_<repo>_issue_<N>`, lowercased. An issue
# number alone isn't unique on a host that works across several repositories,
# and the name is all koto keys a session on, so it has to carry the
# repository (#1842).
#
# A run already open keeps its name. Runs opened before names carried the
# repository are called `issue_<N>`, and some `<repo>_issue_<N>`. When one of
# those is live and is this repository's run of this issue, its name is
# printed instead, so a resume finds the run rather than opening a second one.
# It is this run when its ISSUE_NUMBER is <N> and its repository (its
# ISSUE_REPO, else the origin of the directory it runs in) is this one. It is
# live when koto, asked from that directory, says it isn't at a terminal state,
# or that it is at done_waiting, which --continue-waiting picks up. A run whose
# directory is gone has no worker in it: it isn't taken, and a line on stderr
# names it. Another repository's run is passed over without a word.
#
# Why no `.`: when koto moves or replaces a session it takes everything before
# the last dot of the name as its parent, so a dotted root run would come back
# as a child. A repository name may hold dots and underscores, so `.` becomes
# `_d` and `_` becomes `_u`. An owner holds neither, so the first `_` ends the
# owner and no two repositories share a name.
#
# ARTIFACT_PREFIX is not this name. It stays `issue_<N>`: it names context keys
# and branches inside the one repository, and a request leg can pin it.
#
# Refusals, each with exit 64, a message on stderr and nothing on stdout: <N>
# isn't a positive issue number; <owner/repo> isn't one GitHub allows; or no
# repository was given and `origin` is missing or names none. There is no
# fallback to the bare `issue_<N>`.
#
# koto failing to answer for an older name isn't a refusal: the new name is
# printed, with koto's words on stderr. An open under --koto-leg asks the same
# backend next and stops there if it still can't answer.
#
# Requires: bash 3.2+, git, jq, koto.
set -uo pipefail

PROG=session-name

refuse() {
    echo "$PROG: $*" >&2
    exit 64
}

RE_NUM='^[1-9][0-9]{0,9}$'
RE_SLUG='^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}$'

# slug_of_url <url>: its last two path segments, lowercased, without `.git`.
slug_of_url() {
    printf '%s' "$1" | sed -E 's#/$##; s#\.git$##; s#^.*[:/]([^/:]+/[^/:]+)$#\1#' | LC_ALL=C tr 'A-Z' 'a-z'
}

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || refuse "usage: session-name.sh <N> [<owner/repo>]"
NUM="$1"
SLUG=$(printf '%s' "${2:-}" | LC_ALL=C tr 'A-Z' 'a-z')
[[ "$NUM" =~ $RE_NUM ]] || refuse "the issue number must be a positive integer, got [$NUM]"

if [ -z "$SLUG" ]; then
    URL=$(git remote get-url origin) \
        || refuse "no repository was given and this directory has no origin remote; pass <owner/repo>"
    SLUG=$(slug_of_url "$URL")
fi
[[ "$SLUG" =~ $RE_SLUG ]] || refuse "not an owner/repo GitHub allows: [$SLUG]"
OWNER="${SLUG%%/*}"
REPO="${SLUG#*/}"
case "$REPO" in .|..) refuse "not an owner/repo GitHub allows: [$SLUG]" ;; esac

NAME="${OWNER}_$(printf '%s' "$REPO" | sed 's/_/_u/g; s/\./_d/g')_issue_$NUM"

# state_log <session>: the path of its state log on this host, or nothing.
state_log() {
    local dir
    dir=$(koto session dir "$1") || return 0
    [ -r "$dir/koto-$1.state.jsonl" ] && printf '%s' "$dir/koto-$1.state.jsonl"
    return 0
}

# is_this_run <session>: 0 when it is a live run of issue <N> of this
# repository. See the header for each rule.
is_this_run() {
    local s="$1" log facts num repo dir url status
    log=$(state_log "$s")
    if [ -z "$log" ]; then
        # No copy on this host. koto fetches one kept for this directory, as
        # for a run begun on another host in the same path.
        status=$(koto status "$s" 2>&1) || {
            case "$status" in
                *session_lookup_failed*) echo "$PROG: could not ask koto about $s: $status" >&2 ;;
            esac
            return 1
        }
        log=$(state_log "$s")
        [ -n "$log" ] || return 1
    fi
    facts=$(jq -sr '
        ([.[] | select(.type == "workflow_initialized")][0].payload.variables // {}) as $v
        | ($v.ISSUE_NUMBER // "" | tostring), ($v.ISSUE_REPO // "" | tostring),
          (.[0].execution_dir // .[0].origin.anchor // "")' "$log") || return 1
    { IFS= read -r num; IFS= read -r repo; IFS= read -r dir; } <<<"$facts"
    [ "$num" = "$NUM" ] || return 1
    if [ ! -d "$dir" ]; then
        echo "$PROG: $s is a run of an issue $NUM whose directory [$dir] is gone; it is not resumed" >&2
        return 1
    fi
    if [ -n "$repo" ]; then
        repo=$(printf '%s' "$repo" | LC_ALL=C tr 'A-Z' 'a-z')
    else
        url=$(git -C "$dir" remote get-url origin) || return 1
        repo=$(slug_of_url "$url")
    fi
    [ "$repo" = "$SLUG" ] || return 1
    status=$(cd "$dir" && koto status "$s") || {
        echo "$PROG: koto could not read $s from $dir: $status" >&2
        return 1
    }
    printf '%s' "$status" \
        | jq -e '(.current_state // "") != "" and (.is_terminal != true or .current_state == "done_waiting")' >/dev/null
}

if ! is_this_run "$NAME"; then
    for old in "issue_$NUM" "${REPO}_issue_$NUM"; do
        case "$old" in [!a-z0-9]*) continue ;; esac
        if is_this_run "$old"; then
            NAME="$old"
            break
        fi
    done
fi
printf '%s\n' "$NAME"
