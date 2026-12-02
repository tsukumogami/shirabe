# bash completion for shirabe, printed by `shirabe completion bash`.
#
# Load it into the current shell:
#
#   source <(shirabe completion bash)
#
# or save it where bash-completion finds it, such as
# ${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion/completions/shirabe.
#
# Tab after `shirabe dashboard ` offers this host's seat names in the order
# shirabe gives them, which bash 4.4 or later keeps. The names come from
# `shirabe __seat-names`; when it fails, Tab offers nothing and leaves the
# line as typed.

_shirabe() {
    local cur=${COMP_WORDS[COMP_CWORD]}
    local prev=${COMP_WORDS[COMP_CWORD-1]}
    local words='' word line out
    COMPREPLY=()
    if [ "$COMP_CWORD" -eq 1 ]; then
        words='validate roadmap plan transition finalize-chain slug-prefix-detect install-hooks work-summary compaction pr-body-hook pre-action-hook hook question dashboard seats completion'
    else
        case ${COMP_WORDS[1]} in
            dashboard)
                case $prev in
                    --session) return 0 ;;
                esac
                case $cur in
                    -*) words='--session --json --sources --public' ;;
                    *)
                        # The names, read only on success, one per line and
                        # never expanded: no word splitting, no globbing.
                        out=$(command shirabe __seat-names -- "$cur" 2>/dev/null) || return 0
                        while IFS= read -r line; do
                            [ -n "$line" ] && COMPREPLY+=("$line")
                        done <<<"$out"
                        return 0
                        ;;
                esac
                ;;
            seats)
                case $prev in
                    --since | --limit) return 0 ;;
                esac
                words='--since --limit --json --sources --public'
                ;;
            completion)
                [ "$COMP_CWORD" -eq 2 ] || return 0
                words='bash zsh'
                ;;
            *) return 0 ;;
        esac
    fi
    for word in $words; do
        case $word in
            "$cur"*) COMPREPLY+=("$word") ;;
        esac
    done
    return 0
}

# No -o default or -o bashdefault: an empty result inserts nothing.
complete -o nosort -F _shirabe shirabe 2>/dev/null || complete -F _shirabe shirabe
