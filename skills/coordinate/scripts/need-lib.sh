# need-lib.sh -- the closed need grammar a blocked worker's need is read
# against, shared by need-check.sh (surface_check), need-raise.sh and
# progress-view.sh (--blocked), so the three can't drift apart. Sourced, never
# run.
#
# A need is one line, one of:
#   credential <name>                     a secret or login a person holds
#   access <owner>/<repo>                 access to a repository
#   reserved-step <step> <target>         a step the session can't take: it
#                                         goes to the session's escalation
#                                         target, or to a person:
#     merge|close <link>                  on a pull request or an issue (a
#                                         github.com link, <owner>/<repo>#<n>
#                                         or #<n>)
#     release <link>                      the same, or the repository's
#                                         releases page or a release tag
#                                         (https://github.com/<o>/<r>/releases
#                                         [/tag/<tag>]), since an undrafted
#                                         release has no pull request (#2660)
#     teardown <link>                     a worker's teardown: the same links
#                                         as merge, or a comment on a pull
#                                         request or an issue
#                                         (https://github.com/<o>/<r>/(pull|
#                                         issues)/<n>#issuecomment-<n>), the
#                                         worker's handoff when it has no
#                                         branch or issue of its own;
#                                         need-check.sh holds the comment's
#                                         repository to the run's scope
#     force-push <link>                   a force push to a pull request's
#                                         branch (a github.com pull request
#                                         link, <owner>/<repo>#<n> or #<n>).
#                                         It parses so need-check.sh can say
#                                         why it is never a need: a lease
#                                         force push to the pull request's own
#                                         non-default branch is the session's
#                                         own step, and need-check.sh always
#                                         refuses it
#     transition <session> <state>        a wedged run's way forward: the run
#                                         <session>, whose workflow refuses
#                                         every next step it offers, moved
#                                         past <state>, the step it skips (a
#                                         koto state name). It always names
#                                         the state, so whoever takes it knows
#                                         what is skipped
#     host <absolute path>                a change on a host path that worker
#                                         teardown refused to make
#
# need_parse <need>: 0 with NK (kind), NARG (the argument after the kind),
# NSTEP and NTARGET (a reserved step's two words, else empty), NSKIP (a
# transition's skipped state, else empty) and NCELL (the cell worded for a
# person: `credential: <name>`, `access to <repo>`, `<step> <target>,
# reserved for a person`, and for a transition `transition <session> past
# <state>, reserved for a person`) set; 1 with NERR saying why otherwise.
# need_step_words prints a reserved step's words for a cell: `<step>
# <target>`, or `transition <session> past <state>`.
# A merge, release, close, teardown or transition goes to the escalation
# target instead when the grant lookup answered (need-check.sh): the
# dispatcher under a bound answer (progress-view.sh --dispatcher), the person
# who started the run when nothing dispatched it (progress-view.sh --root).
# When the lookup didn't answer, a merge, release or close may go to the
# reports-to seat (--reports-to), and a teardown or a transition stays a
# person's. host is always a person's.
#
# need_person_step <step>: 0 when the step is a person's unless the grant
# lookup answered: teardown, transition and host.
#
# need_workspace_step <step>: 0 when the step is a person's whatever the
# grant answers: host.
#
# need_comment_link <target>: 0 when the target is a comment URL on a pull
# request or an issue, with NCREPO set to its <owner>/<repo>; 1 otherwise.
#
# need_grant_for <step>: the grant entry that holds the step, printed:
# merge-pr, close-issue, cut-release, or for teardown the own-worker teardown
# rule (teardown has no named authority).
#
# need_key <need>: the question key a need is raised under, printed:
# `need/<kind>-<first 32 hex of the sha256 of the need's words joined by one
# space>`. The same need gives the same key however it was spaced, so raising
# it twice reuses one question; different needs give different keys.

NEED_RE_NAME='^[A-Za-z0-9][A-Za-z0-9_.-]*$'
NEED_RE_SESSION='^[A-Za-z0-9][A-Za-z0-9+_.-]{0,255}$'
NEED_RE_REPO='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
NEED_RE_DOTS='(^|/)\.\.?(/|$)'
NEED_RE_LINK='^(https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/(pull|issues)/[1-9][0-9]*|[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*|#[1-9][0-9]*)$'
NEED_RE_PR_LINK='^(https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[1-9][0-9]*|[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*|#[1-9][0-9]*)$'
NEED_RE_RELEASE_LINK='^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/releases(/tag/([A-Za-z0-9][A-Za-z0-9_.+-]*))?$'
NEED_RE_PATH='^/[A-Za-z0-9_.+/-]{0,255}$'
NEED_RE_STATE='^[a-z][a-z0-9_]{0,63}$'
NEED_RE_COMMENT_LINK='^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/(pull|issues)/[1-9][0-9]*#issuecomment-[1-9][0-9]*$'

need_person_step() {
    case "$1" in teardown|transition|host) return 0 ;; *) return 1 ;; esac
}

need_workspace_step() {
    case "$1" in host) return 0 ;; *) return 1 ;; esac
}

need_step_words() {
    if [ "$NSTEP" = transition ]; then
        printf '%s\n' "transition $NTARGET past $NSKIP"
    else
        printf '%s\n' "$NSTEP $NTARGET"
    fi
}

need_comment_link() {
    NCREPO=
    [[ $1 =~ $NEED_RE_COMMENT_LINK ]] || return 1
    NCREPO="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
    ! [[ $NCREPO =~ $NEED_RE_DOTS ]] || { NCREPO=; return 1; }
}

need_grant_for() {
    case "$1" in
        merge) echo merge-pr ;;
        close) echo close-issue ;;
        release) echo cut-release ;;
        teardown) echo "the own-worker teardown rule" ;;
        *) return 1 ;;
    esac
}

need_parse() {
    NK= NARG= NSTEP= NTARGET= NSKIP= NCELL= NERR=
    case "$1" in *$'\n'*|*$'\r'*) NERR="a need is one line"; return 1 ;; esac
    local -a w
    set -f; read -r -a w <<< "$1"; set +f
    NK=${w[0]-}
    case "$NK" in
        credential)
            [ ${#w[@]} -eq 2 ] && [[ ${w[1]} =~ $NEED_RE_NAME ]] || { NERR="credential takes one name"; return 1; }
            NARG=${w[1]} NCELL="credential: ${w[1]}" ;;
        access)
            [ ${#w[@]} -eq 2 ] && [[ ${w[1]} =~ $NEED_RE_REPO ]] && ! [[ ${w[1]} =~ $NEED_RE_DOTS ]] \
                || { NERR="access takes one owner/repo"; return 1; }
            NARG=${w[1]} NCELL="access to ${w[1]}" ;;
        reserved-step)
            if [ "${w[1]-}" = transition ]; then
                [ ${#w[@]} -eq 4 ] || { NERR="reserved-step transition names the koto session and the state its way forward skips"; return 1; }
                [[ ${w[3]} =~ $NEED_RE_STATE ]] || { NERR="reserved-step transition's skipped state is a koto state name"; return 1; }
                NSKIP=${w[3]}
            else
                [ ${#w[@]} -eq 3 ] || { NERR="reserved-step takes a step and what it acts on"; return 1; }
            fi
            NSTEP=${w[1]} NTARGET=${w[2]}
            case "$NSTEP" in
                merge|close)
                    [[ $NTARGET =~ $NEED_RE_LINK ]] || { NERR="reserved-step $NSTEP names a pull request or an issue"; return 1; } ;;
                force-push)
                    [[ $NTARGET =~ $NEED_RE_PR_LINK ]] || { NERR="reserved-step force-push names a pull request"; return 1; } ;;
                teardown)
                    [[ $NTARGET =~ $NEED_RE_LINK ]] || need_comment_link "$NTARGET" \
                        || { NERR="reserved-step teardown names a pull request or an issue, or a comment on one"; return 1; } ;;
                release)
                    if ! [[ $NTARGET =~ $NEED_RE_LINK ]]; then
                        local rrepo= rtag=
                        if [[ $NTARGET =~ $NEED_RE_RELEASE_LINK ]]; then
                            rrepo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}" rtag="${BASH_REMATCH[4]-}"
                        fi
                        [ -n "$rrepo" ] && ! [[ $rrepo =~ $NEED_RE_DOTS ]] && [[ $rtag != *..* ]] \
                            || { NERR="reserved-step release names a pull request, an issue, the releases page or a release tag"; return 1; }
                    fi ;;
                transition)
                    [[ $NTARGET =~ $NEED_RE_SESSION ]] || { NERR="reserved-step transition names one koto session"; return 1; } ;;
                host)
                    [[ $NTARGET =~ $NEED_RE_PATH ]] && ! [[ $NTARGET =~ $NEED_RE_DOTS ]] \
                        || { NERR="reserved-step host names one absolute path, with no . or .. part"; return 1; } ;;
                *) NERR="reserved-step is merge, release, close, teardown, force-push, transition or host"; return 1 ;;
            esac
            NARG="$NSTEP $NTARGET${NSKIP:+ $NSKIP}" NCELL="$(need_step_words), reserved for a person" ;;
        *) NERR="a need is credential <name>, access <owner/repo> or reserved-step <step> <target>; a decision is raised as an entry, never as a need"; return 1 ;;
    esac
    return 0
}

need_key() {
    local -a w
    local sum
    set -f; read -r -a w <<< "$1"; set +f
    local joined="${w[*]}"
    if command -v sha256sum > /dev/null 2>&1; then
        sum=$(printf '%s' "$joined" | sha256sum)
    else
        sum=$(printf '%s' "$joined" | shasum -a 256)
    fi
    printf 'need/%s-%s\n' "${w[0]-none}" "${sum:0:32}"
}
