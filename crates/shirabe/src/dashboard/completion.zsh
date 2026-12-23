#compdef shirabe
# zsh completion for shirabe, printed by `shirabe completion zsh`.
#
# Load it into the current shell, after compinit:
#
#   source <(shirabe completion zsh)
#
# or save it as _shirabe in a directory on $fpath.
#
# Tab after `shirabe dashboard ` offers this host's seat names in the order
# shirabe gives them. The names come from `shirabe __seat-names`; when it
# fails, Tab offers nothing and leaves the line as typed.

_shirabe() {
    local cur=${words[CURRENT]} prev=${words[CURRENT-1]} out
    local -a names
    if (( CURRENT == 2 )); then
        compadd -- validate roadmap plan transition finalize-chain slug-prefix-detect install-hooks work-summary compaction pr-body-hook pre-action-hook hook question dashboard seats completion
        return 0
    fi
    case ${words[2]} in
        dashboard)
            [[ $prev == --session ]] && return 0
            if [[ $cur == -* ]]; then
                compadd -- --session --json --sources --public
                return 0
            fi
            # The names, read only on success, one per line; an unsorted
            # group keeps shirabe's order, and compadd quotes each name.
            out=$(command shirabe __seat-names -- "$cur" 2>/dev/null) || return 0
            [[ -n $out ]] || return 0
            names=("${(@f)out}")
            compadd -V seats -- "${names[@]}"
            ;;
        seats)
            [[ $prev == --since || $prev == --limit ]] && return 0
            compadd -- --since --limit --json --sources --public
            ;;
        completion)
            (( CURRENT == 3 )) && compadd -- bash zsh
            ;;
    esac
    return 0
}

if [[ ${zsh_eval_context[-1]} == loadautofunc ]]; then
    _shirabe "$@"
else
    compdef _shirabe shirabe
fi
