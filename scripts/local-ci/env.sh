# shellcheck shell=bash
# env.sh -- the environment a unit of scripts/local-ci.sh runs in.
#
# Sourced, never run. Sourcing it defines the declaration below and the
# functions that read it, and does nothing else.
#
# A unit starts through `env -i`, so it sees the variables this file declares
# and nothing else of the shell the runner was started from: no token, no
# variable the contributor exported. There are two exceptions: the toolchain
# manager's two home variables (LCI_ENV_TOOLCHAIN_HOMES below), which carry
# the caller's own values when the caller set them, and the build job limit
# (LCI_ENV_JOB_LIMITS), which carries the caller's value when it is a whole
# number, so a host's limit on parallel compile jobs holds inside a unit
# too. The declaration is the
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
#                            first is the CI indicator a hosted runner sets;
#                            TZ=UTC is a hosted runner's time zone, so a
#                            unit's dates don't follow the workstation's.
#   LCI_ENV_LOCALE_NAMES, LCI_ENV_LOCALE_WANTED, LCI_ENV_LOCALE_FALLBACK
#                            the locale variables and their value: the
#                            wanted locale where the host lists it (`locale
#                            -a`), else the fallback, which every host has.
#                            An older macOS has no C.UTF-8. The one used is
#                            left in LCI_ENV_LOCALE_USED, and the runner
#                            prints and records it.
#   LCI_ENV_RUN_DIRS         NAME=path pairs, each path relative to the
#                            directory a unit is given, which is made for the
#                            unit and removed after it, so a unit's home,
#                            temporary directory and configuration
#                            directories are its own.
#   LCI_ENV_TOOLCHAIN_HOMES  NAME=path pairs for the toolchain manager, each
#                            path relative to the caller's home directory. A
#                            unit's home is a throwaway, so the manager would
#                            not find its toolchains without them. Each is
#                            passed with the caller's value when the caller
#                            set one, else with the default path when that
#                            directory exists, else not at all.
#   LCI_ENV_JOB_LIMITS       names of build job limits a unit keeps from the
#                            caller. Each is passed only when the caller set
#                            it to a whole number from 1 to 9999, written in
#                            digits with no leading zero; any other value is
#                            left out, with a line on stderr saying so, and
#                            the build tool then uses its own default. Unset,
#                            nothing is passed.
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
#   lci_env_start <unit dir> <platform> <tool directories> <shared build dir or empty>
#       Leaves the declared set in the array LCI_ENV, one NAME=value per
#       element, and the search path in LCI_ENV_PATH. <unit dir> is the
#       directory a unit is given, which the paths of LCI_ENV_RUN_DIRS are
#       under; it makes nothing there.
#   lci_env_locale
#       Prints the locale a unit gets on this host.
#   lci_env_dirs <unit dir>
#       Makes the directories of LCI_ENV_RUN_DIRS under <unit dir>, which the
#       runner makes anew for each unit, so a unit starts with a home and a
#       temporary directory nothing has written to. Returns 2 with a message
#       when one can't be made.
#   lci_env_overlay <json object of strings>
#       Applies the object's entries to LCI_ENV. Returns 1, having applied
#       none, when the object could not be read whole; the caller then does
#       not start the unit.
#   lci_env_print [<suffix>]
#       Prints LCI_ENV, one `local-ci: env NAME=value` line each.
#
# Written for the bash 3.2 floor, without `set -e`.

# shellcheck disable=SC2034 # read by tests and the guide as well as below
LCI_ENV_FIXED='CI=true TERM=dumb TZ=UTC'
LCI_ENV_LOCALE_NAMES='LANG LC_ALL'
LCI_ENV_LOCALE_WANTED='C.UTF-8'
LCI_ENV_LOCALE_FALLBACK='C'
LCI_ENV_RUN_DIRS='HOME=home TMPDIR=tmp XDG_CONFIG_HOME=home/.config GH_CONFIG_DIR=home/.config/gh'
LCI_ENV_TOOLCHAIN_HOMES='RUSTUP_HOME=.rustup CARGO_HOME=.cargo'
LCI_ENV_JOB_LIMITS='CARGO_BUILD_JOBS'
LCI_ENV_SYSTEM_PATH_LINUX='/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
LCI_ENV_SYSTEM_PATH_MACOS='/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin'
LCI_ENV_SHARED_BUILD='LOCAL_CI_SHARED_BUILD'
LCI_ENV_RESERVED='PATH HOME TMPDIR BASH_ENV ENV'
LCI_ENV_RESERVED_PREFIXES='LD_ DYLD_'
LCI_ENV_MASK='0022'

LCI_ENV=()
LCI_ENV_PATH=""
LCI_ENV_LOCALE_USED=""

lci_env_locale() {
    local listed name
    # A host with no `locale` program, or one that lists nothing, gets the
    # fallback: every host has the C locale.
    listed=$(locale -a 2>/dev/null) || listed=""
    # Split in this shell: before 5.1 bash writes a here-document to a
    # temporary file and skips the loop when that file can't be made, which
    # would answer with the fallback on a host that has the wanted locale.
    listed="$listed"$'\n'
    while [ -n "$listed" ]; do
        name=${listed%%$'\n'*}
        listed=${listed#*$'\n'}
        case "$name" in
            C.UTF-8|C.utf8|C.UTF8|C.utf-8)
                printf '%s\n' "$LCI_ENV_LOCALE_WANTED"
                return 0 ;;
        esac
    done
    printf '%s\n' "$LCI_ENV_LOCALE_FALLBACK"
}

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
    local name names rest count n=0
    # One checked read: the number of names, then each on a line of its own,
    # then a closing line. The object goes in as an argument and the lines
    # are split in this shell, so the check needs no temporary file, and an
    # empty string, which is what a caller's own failed read hands over, is
    # no object. A read that fails or stops short answers 2, never "none".
    names=$(jq -rn --argjson e "$1" '
        $e | if type == "object" then (keys_unsorted | length, .[]), "end-of-names"
             else error("not an object") end' 2>/dev/null) || return 2
    [ -n "$names" ] || return 2
    rest="$names"$'\n'
    count=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    case "$count" in
        ""|*[!0-9]*) return 2 ;;
    esac
    while [ "$n" -lt "$count" ]; do
        name=${rest%%$'\n'*}; rest=${rest#*$'\n'}
        if lci_env_reserved "$name"; then
            printf '%s\n' "$name"
            return 0
        fi
        n=$((n + 1))
    done
    # A name holding a line break moves the closing line: refused as unread.
    [ "${rest%%$'\n'*}" = end-of-names ] || return 2
    return 1
}

lci_env_path() {
    local sys dirs="" d rest
    if [ "$1" = macos ]; then sys=$LCI_ENV_SYSTEM_PATH_MACOS; else sys=$LCI_ENV_SYSTEM_PATH_LINUX; fi
    # Split in this shell, not read through a here-document: before 5.1 bash
    # writes one to a file, and where that file can't be made the tools'
    # directories would be left off the path with nothing said.
    rest="$2"$'\n'
    while [ -n "$rest" ]; do
        d=${rest%%$'\n'*}; rest=${rest#*$'\n'}
        case "$d" in
            ""|*:*) continue ;;
            /*) ;;
            *) continue ;;
        esac
        case ":$dirs$sys:" in *":$d:"*) continue ;; esac
        dirs="$dirs$d:"
    done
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
    LCI_ENV_LOCALE_USED=$(lci_env_locale)
    for name in $LCI_ENV_LOCALE_NAMES; do
        LCI_ENV[${#LCI_ENV[@]}]="$name=$LCI_ENV_LOCALE_USED"
    done
    for pair in $LCI_ENV_RUN_DIRS; do
        name=${pair%%=*}; rel=${pair#*=}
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
    for name in $LCI_ENV_JOB_LIMITS; do
        # Set but empty reads as unset, as cargo reads it.
        [ -n "${!name:-}" ] || continue
        value=${!name}
        case "$value" in
            [1-9]|[1-9][0-9]|[1-9][0-9][0-9]|[1-9][0-9][0-9][0-9])
                LCI_ENV[${#LCI_ENV[@]}]="$name=$value" ;;
            *)
                printf 'local-ci: %s is not a whole number from 1 to 9999, so units get none\n' "$name" >&2 ;;
        esac
    done
    if [ -n "$shared" ]; then
        LCI_ENV[${#LCI_ENV[@]}]="$LCI_ENV_SHARED_BUILD=$shared"
    fi
    return 0
}

lci_env_dirs() {
    local dir=$1 pair rel
    # In the declaration's order: a later directory can sit inside an
    # earlier one.
    for pair in $LCI_ENV_RUN_DIRS; do
        rel=${pair#*=}
        if ! mkdir -p "$dir/$rel"; then
            echo "local-ci: could not make $dir/$rel" >&2
            return 2
        fi
    done
    return 0
}

lci_env_overlay() {
    local name value out rest check count n=0
    # One checked read: the number of entries, then each name and value on a
    # line of its own (neither holds a line break: the map's validation
    # refuses a control character), then a closing line. The object goes in
    # as an argument, so nothing here needs a temporary file. A read that
    # fails, or stops short of the closing line, sets nothing and returns 1:
    # a unit must not start with part of its env.
    # shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
    out=$(jq -rn --argjson e "$1" '
        $e
        | if type != "object" or (all(type == "string" and (test("[[:cntrl:]]") | not)) | not)
          then error("not an object of one-line strings")
          else length, (to_entries[] | (.key, .value)), "end-of-env" end' 2>/dev/null) || return 1
    [ -n "$out" ] || return 1
    rest="$out"$'\n'
    count=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    case "$count" in
        ""|*[!0-9]*) return 1 ;;
    esac
    check=$rest
    while [ "$n" -lt $((count * 2)) ]; do check=${check#*$'\n'}; n=$((n + 1)); done
    [ "${check%%$'\n'*}" = end-of-env ] || return 1
    n=0
    while [ "$n" -lt "$count" ]; do
        name=${rest%%$'\n'*}; rest=${rest#*$'\n'}
        value=${rest%%$'\n'*}; rest=${rest#*$'\n'}
        lci_env_set "$name" "$value"
        n=$((n + 1))
    done
    return 0
}

lci_env_print() {
    local e
    for e in "${LCI_ENV[@]}"; do
        printf 'local-ci: env %s%s\n' "$e" "${1:-}"
    done
}
