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
# It is this run when its ISSUE_NUMBER is <N> and its repository is this one:
# its ISSUE_REPO, else the origin of the directory it runs in, else the
# repository its claim read recorded (work/take_read), which outlives the
# directory. Another repository's run is passed over without a word.
#
# It is live in these states:
#   - done_waiting, whether or not its directory is still there: no worker is
#     meant to be in it, and --continue-waiting picks it up from anywhere;
#   - any state that isn't terminal, while its directory is there. With the
#     directory gone no worker is in it and koto won't tick it from elsewhere,
#     so it isn't taken, and a line on stderr names it and the command that
#     points it at another directory, for a checkout that was only moved. A run
#     left behind under the new name still holds it, so the name is printed, the
#     open is refused until the run is moved or dropped, and stderr says how;
#   - one koto refuses to read. The caller reads the state next and stops on
#     koto's own words, where a new name would hide them behind a second run.
# A run under an older name whose repository nothing records isn't taken in any
# state, and stderr names it: taking it could hold this issue behind another
# repository's run.
#
# The name printed is the one the run's own log records. A disk that ignores
# letter case (a Mac's default) finds `MyRepo_issue_<N>` when asked for
# `myrepo_issue_<N>`, and koto would then work on the one local run under a
# second spelling, which a backend that tells case apart keeps as another
# session. A log that records no name, or one that isn't the name asked for in
# some spelling, is passed over.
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
# backend next and stops there if it still can't answer. A plain open doesn't
# ask, so it can open a second run of an issue whose first is known only to a
# backend that is down. That is accepted: refusing would stop every plain open,
# with or without an older run, for as long as the backend is out of reach.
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

lower() { printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z'; }

# slug_of_url <url>: its last two path segments, as written, without `.git`.
slug_of_url() {
    printf '%s' "$1" | sed -E 's#/$##; s#\.git$##; s#^.*[:/]([^/:]+/[^/:]+)$#\1#'
}

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || refuse "usage: session-name.sh <N> [<owner/repo>]"
NUM="$1"
GIVEN="${2:-}"
[[ "$NUM" =~ $RE_NUM ]] || refuse "the issue number must be a positive integer, got [$NUM]"

if [ -z "$GIVEN" ]; then
    URL=$(git remote get-url origin) \
        || refuse "no repository was given and this directory has no origin remote; pass <owner/repo>"
    GIVEN=$(slug_of_url "$URL")
fi
SLUG=$(lower "$GIVEN")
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
# repository, with FOUND set to the name its log records. See the header for
# each rule.
is_this_run() {
    local s="$1" log facts recorded num repo dir url status state from=.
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
          (.[0].execution_dir // .[0].origin.anchor // ""),
          (.[0].workflow // "" | tostring)' "$log") || return 1
    { IFS= read -r num; IFS= read -r repo; IFS= read -r dir; IFS= read -r recorded; } <<<"$facts"
    [ "$(lower "$recorded")" = "$(lower "$s")" ] || return 1
    s="$recorded"
    [ "$num" = "$NUM" ] || return 1
    if [ -z "$repo" ] && [ -d "$dir" ] && url=$(git -C "$dir" remote get-url origin); then
        repo=$(slug_of_url "$url")
    fi
    if [ -z "$repo" ]; then
        repo=$(koto context get "$s" work/take_read | sed -n 's/^issue=\(.*\)#[0-9]*$/\1/p')
    fi
    # No other repository's new name is this one, so it says whose run it is.
    # The exception is an older run opened by hand as <repo>_issue_<N> in a
    # repository whose own name is this one's <owner>_<repo>.
    [ -n "$repo" ] || [ "$(lower "$s")" != "$NAME" ] || repo="$SLUG"
    [ -z "$repo" ] || [ "$(lower "$repo")" = "$SLUG" ] || return 1

    # koto answers for a session from the directory it runs in, and from any
    # directory once that one is gone.
    [ -d "$dir" ] && from="$dir"
    status=$(cd "$from" && koto status "$s") || {
        echo "$PROG: koto could not read $s: $status" >&2
        [ -n "$repo" ] || return 1
        FOUND="$s"
        return 0
    }
    state=$(printf '%s' "$status" | jq -r 'if .current_state == "done_waiting" then "waiting"
        elif .is_terminal == true then "over" else "running" end') || return 1
    [ "$state" != over ] || return 1
    if [ -z "$repo" ]; then
        echo "$PROG: $s is a $state run of an issue $NUM, and nothing says of which repository; it is not resumed" >&2
        return 1
    fi
    if [ "$state" = running ] && [ ! -d "$dir" ]; then
        echo "$PROG: $s is a run of this issue whose directory [$dir] is gone; it is not resumed." \
            "If the checkout moved: koto session update $s --execution-dir <its new path>" >&2
        [ "$(lower "$s")" != "$NAME" ] \
            || echo "$PROG: until then no new run can open under that name. If the run isn't wanted: koto session cleanup $s" >&2
        return 1
    fi
    FOUND="$s"
    return 0
}

FOUND=
if ! is_this_run "$NAME"; then
    # The last is the repository's name with its own capitals, as a person
    # would have typed it. koto takes no name that starts with `.` or `_`.
    seen=
    for old in "issue_$NUM" "${REPO}_issue_$NUM" "${GIVEN#*/}_issue_$NUM"; do
        case "$old" in [!A-Za-z0-9]*|"$seen") continue ;; esac
        seen="$old"
        if is_this_run "$old"; then
            break
        fi
    done
fi
printf '%s\n' "${FOUND:-$NAME}"
