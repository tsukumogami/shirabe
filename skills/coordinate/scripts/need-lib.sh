# need-lib.sh -- the closed need grammar a blocked worker's need is read
# against, shared by need-check.sh (surface_check), need-raise.sh and
# progress-view.sh (--blocked), so the three can't drift apart. Sourced, never
# run.
#
# A need is one line, one of:
#   credential <name>                     a secret or login a person holds
#   access <owner>/<repo>                 access to a repository
#   reserved-step <step> <target>         a step the workspace reserves for a
#                                         person:
#     merge|close <link>                  on a pull request or an issue (a
#                                         github.com link, <owner>/<repo>#<n>
#                                         or #<n>)
#     release <link>                      the same, or the repository's
#                                         releases page or a release tag
#                                         (https://github.com/<o>/<r>/releases
#                                         [/tag/<tag>]), since an undrafted
#                                         release has no pull request (#2660)
#     teardown <link>                     a worker's teardown
#     transition <session>                a forced `koto next <session> --to`,
#                                         which the skill reserves for a person
#     host <absolute path>                a change on a host path that worker
#                                         teardown refused to make
#
# need_parse <need>: 0 with NK (kind), NARG (the argument after the kind),
# NSTEP and NTARGET (a reserved step's two words, else empty) and NCELL (the
# cell worded for a person: `credential: <name>`, `access to <repo>`, `<step>
# <target>, reserved for a person`) set; 1 with NERR saying why otherwise.
# A merge, release or close may go to a dispatcher instead (need-check.sh,
# progress-view.sh --dispatcher); teardown, transition and host never do.
#
# need_person_step <step>: 0 when the step is always a person's.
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
NEED_RE_RELEASE_LINK='^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/releases(/tag/([A-Za-z0-9][A-Za-z0-9_.+-]*))?$'
NEED_RE_PATH='^/[A-Za-z0-9_.+/-]{0,255}$'

need_person_step() {
    case "$1" in teardown|transition|host) return 0 ;; *) return 1 ;; esac
}

need_parse() {
    NK= NARG= NSTEP= NTARGET= NCELL= NERR=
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
            [ ${#w[@]} -eq 3 ] || { NERR="reserved-step takes a step and what it acts on"; return 1; }
            NSTEP=${w[1]} NTARGET=${w[2]}
            case "$NSTEP" in
                merge|close|teardown)
                    [[ $NTARGET =~ $NEED_RE_LINK ]] || { NERR="reserved-step $NSTEP names a pull request or an issue"; return 1; } ;;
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
                *) NERR="reserved-step is merge, release, close, teardown, transition or host"; return 1 ;;
            esac
            NARG="$NSTEP $NTARGET" NCELL="$NSTEP $NTARGET, reserved for a person" ;;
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
