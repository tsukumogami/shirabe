# shellcheck shell=bash
# env.sh -- the environment a unit of scripts/local-ci.sh runs in.
#
# Sourced, never run. Sourcing it defines the declaration below and the
# functions that read it, and does nothing else.
#
# A unit starts through `env -i`, so it sees the variables this file declares
# and nothing else of the shell the runner was started from: no token, no
# variable the contributor exported. There is one exception, the toolchain
# manager's two home variables (LCI_ENV_TOOLCHAIN_HOMES below), which carry
# the caller's own values when the caller set them. The declaration is the
# whole rule; the runner prints the set it produced at the top of its report,
# so a reader can compare one with the other.
#
# A container unit is the other exception to `env -i`: it starts through the
# container runtime, which is handed each entry as an `--env` flag, the
# search path and the toolchain homes left out, so the unit has the image's
# own search path.
#
# The declaration:
#
#   LCI_ENV_FIXED            NAME=value pairs every unit gets as written. The
#                            first is the CI indicator a hosted runner sets.
#   LCI_ENV_RUN_DIRS         NAME=path pairs, each path relative to the run's
#                            throwaway directory, so a unit's home, temporary
#                            directory and configuration directories are
#                            removed with the run.
#   LCI_ENV_TOOLCHAIN_HOMES  NAME=path pairs for the toolchain manager, each
#                            path relative to the caller's home directory. A
#                            unit's home is a throwaway, so the manager would
#                            not find its toolchains without them. Each is
#                            passed with the caller's value when the caller
#                            set one, else with the default path when that
#                            directory exists, else not at all.
#   LCI_ENV_SYSTEM_PATH_LINUX, LCI_ENV_SYSTEM_PATH_MACOS
#                            the system directories of the search path.
#   LCI_ENV_SHARED_BUILD     the variable that carries --shared-build's
#                            directory, set only when the option was given.
#   LCI_ENV_RESERVED, LCI_ENV_RESERVED_PREFIXES
#                            names, and name prefixes, a map's `local_ci.env`
#                            or a unit's `env` may not set: each changes
#                            which programs a unit runs or where it writes.
#   LCI_ENV_MASK             the file-creation mask, a hosted runner's.
#
# The search path is the directory of each pinned tool's probe program, as
# found on the caller's search path before the environment is cleared, then
# the system directories. Nothing else of the caller's path is kept.
#
# After the declared set come the map's `local_ci.env` entries, then the
# unit's own `env` entries; a later entry replaces an earlier one of the same
# name.
#
#   lci_env_reserved <name>
#       0 when a map may not set <name>.
#   lci_env_refused <json object>
#       Prints the first reserved name the object sets, and returns 0; returns
#       1, printing nothing, when it sets none, and 2 when the object's names
#       could not be read (jq failed, or the value is no object). A caller
#       takes 2 as a refusal too: the check fails closed.
#   lci_env_path <platform> <tool directories, one per line>
#       Prints the search path.
#   lci_env_start <run dir> <platform> <tool directories> <shared build dir or empty>
#       Makes the run directories and leaves the declared set in the array
#       LCI_ENV, one NAME=value per element, and the search path in
#       LCI_ENV_PATH. Returns 2 with a message when a directory can't be made.
#   lci_env_overlay <json object of strings>
#       Applies the object's entries to LCI_ENV.
#   lci_env_print [<suffix>]
#       Prints LCI_ENV, one `local-ci: env NAME=value` line each.
#
# Written for the bash 3.2 floor, without `set -e`.

# shellcheck disable=SC2034 # read by tests and the guide as well as below
LCI_ENV_FIXED='CI=true LANG=C.UTF-8 LC_ALL=C.UTF-8 TERM=dumb'
LCI_ENV_RUN_DIRS='HOME=home TMPDIR=tmp XDG_CONFIG_HOME=home/.config GH_CONFIG_DIR=home/.config/gh'
LCI_ENV_TOOLCHAIN_HOMES='RUSTUP_HOME=.rustup CARGO_HOME=.cargo'
LCI_ENV_SYSTEM_PATH_LINUX='/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
LCI_ENV_SYSTEM_PATH_MACOS='/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin'
LCI_ENV_SHARED_BUILD='LOCAL_CI_SHARED_BUILD'
LCI_ENV_RESERVED='PATH HOME TMPDIR BASH_ENV ENV'
LCI_ENV_RESERVED_PREFIXES='LD_ DYLD_'
LCI_ENV_MASK='0022'

LCI_ENV=()
LCI_ENV_PATH=""

lci_env_reserved() {
    local n
    for n in $LCI_ENV_RESERVED; do
        [ "$1" = "$n" ] && return 0
    done
    for n in $LCI_ENV_RESERVED_PREFIXES; do
        case "$1" in "$n"*) return 0 ;; esac
    done
    return 1
}

lci_env_refused() {
    local name names
    names=$(jq -r 'if type == "object" then keys_unsorted[] else error("not an object") end' <<<"$1" 2>/dev/null) || return 2
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        if lci_env_reserved "$name"; then
            printf '%s\n' "$name"
            return 0
        fi
    done <<EOF
$names
EOF
    return 1
}

lci_env_path() {
    local sys dirs="" d
    if [ "$1" = macos ]; then sys=$LCI_ENV_SYSTEM_PATH_MACOS; else sys=$LCI_ENV_SYSTEM_PATH_LINUX; fi
    while IFS= read -r d; do
        case "$d" in
            ""|*:*) continue ;;
            /*) ;;
            *) continue ;;
        esac
        case ":$dirs$sys:" in *":$d:"*) continue ;; esac
        dirs="$dirs$d:"
    done <<EOF
$2
EOF
    printf '%s\n' "$dirs$sys"
}

# lci_env_set <name> <value>: sets one entry of LCI_ENV, in place when the
# name is there already.
lci_env_set() {
    local i=0
    while [ "$i" -lt "${#LCI_ENV[@]}" ]; do
        case "${LCI_ENV[$i]}" in
            "$1="*) LCI_ENV[i]="$1=$2"; return 0 ;;
        esac
        i=$((i + 1))
    done
    LCI_ENV[i]="$1=$2"
}

lci_env_start() {
    local run=$1 platform=$2 tool_dirs=$3 shared=$4 pair name rel value
    LCI_ENV=()
    for pair in $LCI_ENV_FIXED; do
        LCI_ENV[${#LCI_ENV[@]}]=$pair
    done
    for pair in $LCI_ENV_RUN_DIRS; do
        name=${pair%%=*}; rel=${pair#*=}
        if ! mkdir -p "$run/$rel"; then
            echo "local-ci: could not make $run/$rel" >&2
            return 2
        fi
        LCI_ENV[${#LCI_ENV[@]}]="$name=$run/$rel"
    done
    LCI_ENV_PATH=$(lci_env_path "$platform" "$tool_dirs")
    LCI_ENV[${#LCI_ENV[@]}]="PATH=$LCI_ENV_PATH"
    for pair in $LCI_ENV_TOOLCHAIN_HOMES; do
        name=${pair%%=*}; rel=${pair#*=}
        value=${!name:-}
        if [ -z "$value" ] && [ -n "${HOME:-}" ] && [ -d "$HOME/$rel" ]; then
            value="$HOME/$rel"
        fi
        [ -n "$value" ] && LCI_ENV[${#LCI_ENV[@]}]="$name=$value"
    done
    if [ -n "$shared" ]; then
        LCI_ENV[${#LCI_ENV[@]}]="$LCI_ENV_SHARED_BUILD=$shared"
    fi
    return 0
}

lci_env_overlay() {
    local name value
    while IFS= read -r -d '' name && IFS= read -r -d '' value; do
        lci_env_set "$name" "$value"
    done < <(jq -j 'to_entries[] | (.key, "\u0000", .value, "\u0000")' <<<"$1")
}

lci_env_print() {
    local e
    for e in "${LCI_ENV[@]}"; do
        printf 'local-ci: env %s%s\n' "$e" "${1:-}"
    done
}
