# shellcheck shell=bash
# tools.sh -- the tool pins scripts/local-ci.sh checks before a unit runs.
#
# Sourced, never run, after skills/work-on/scripts/verification-lib.sh, whose
# bounded execution a probe runs under. Sourcing it defines functions and
# variables and does nothing else.
#
# The map's `tools` section pins each tool a unit names in its own `tools`
# list: a `version`, and a `probe`, the argument array that prints the
# installed version. A unit runs only when every tool it names answers its
# probe with the pinned version. The runner installs nothing and looks
# nowhere else: a tool that is missing, or at another version, leaves the
# unit not run.
#
#   LCI_TOOLS_PROBE_SECS
#       how long one probe may take.
#
#   lci_tools_dirs <tools json>
#       Prints the directory of each probe's program as found on the caller's
#       search path, one per line, in the map's order, each once. A probe
#       whose program is written with a slash, or isn't found, adds nothing.
#       These directories are the toolchain part of a unit's search path.
#
#   lci_tools_version
#       Prints the first version-shaped word of standard input (digits and
#       dots, at least two numbers, with any suffix written against it such
#       as `-beta.1`), or nothing.
#
#   lci_tools_probe <tools json> <name> <cache dir> <directory> <search path> <NAME=value>...
#       Runs the tool's probe from <directory> through `env -i` with the
#       assignments given, resolving a bare program name on <search path>
#       only, and compares what it printed with the pin. Leaves:
#         LCI_TOOL_PINNED   the pinned version
#         LCI_TOOL_FOUND    the version found, empty when there is none
#         LCI_TOOL_WHY      why there is none, empty otherwise
#       and returns 0 when the pin is met, 1 when it isn't. The pin is met
#       only when the version found equals it, character for character: a
#       pin is written as lci_tools_version reads the probe's output. A tool
#       is probed once per run: the answer is kept under <cache dir> and read
#       back on a later call. Whoever can write to <cache dir> can answer for
#       a tool, so the runner keeps it where no unit is given a path, probes
#       every tool before the first unit starts, and reads the answers into
#       its own memory then (lci_tools_found), never from a file afterwards.
#
#   lci_tools_found <cache dir>
#       Prints a JSON object of every tool probed so far, name to
#       {"pinned": ..., "found": ..., "why": ...}: `found` is null for a tool
#       with none, and `why` says why, null when a version was found.
#
# Written for the bash 3.2 floor, without `set -e`.

LCI_TOOLS_PROBE_SECS=60
# How many processes a probe may hold, the bound verification_exec applies.
LCI_TOOLS_PROBE_PROCS=256

LCI_TOOL_PINNED=""
LCI_TOOL_FOUND=""
LCI_TOOL_WHY=""

lci_tools_dirs() {
    local prog path seen=""
    while IFS= read -r prog; do
        case "$prog" in ""|*/*) continue ;; esac
        path=$(type -P "$prog" 2>/dev/null) || continue
        case "$path" in /*) ;; *) continue ;; esac
        path=${path%/*}
        [ -n "$path" ] || path=/
        case "$seen" in *"|$path|"*) continue ;; esac
        seen="$seen|$path|"
        printf '%s\n' "$path"
    done < <(jq -r 'to_entries[] | .value.probe[0]' <<<"$1")
}

lci_tools_version() {
    awk 'match($0, /[0-9]+(\.[0-9]+)+[-+.A-Za-z0-9]*/) { print substr($0, RSTART, RLENGTH); exit }'
}

lci_tools_probe() {
    local tools=$1 name=$2 cache=$3 dir=$4 path=$5 a prog out was rc
    local probe
    shift 5
    LCI_TOOL_PINNED=$(jq -r --arg n "$name" '.[$n].version' <<<"$tools")
    LCI_TOOL_FOUND=""; LCI_TOOL_WHY=""
    # The answer kept from an earlier call. This trusts the files, so it is
    # only as good as <cache dir> is private: the runner probes each tool
    # once, before any unit, and never comes back here after a unit has run.
    if [ -f "$cache/$name.found" ]; then
        LCI_TOOL_FOUND=$(cat "$cache/$name.found")
        LCI_TOOL_WHY=$(cat "$cache/$name.why")
        [ -f "$cache/$name.met" ]
        return $?
    fi
    probe=()
    while IFS= read -r -d '' a; do probe[${#probe[@]}]=$a; done \
        < <(jq -j --arg n "$name" '.[$n].probe[] | (., "\u0000")' <<<"$tools")
    out="$cache/$name.out"
    case "${probe[0]}" in
        /*) prog=${probe[0]} ;;
        */*) prog="$dir/${probe[0]}" ;;
        *) prog=$(PATH=$path; type -P "${probe[0]}" 2>/dev/null) ;;
    esac
    if [ -z "$prog" ] || [ ! -f "$prog" ] || [ ! -x "$prog" ]; then
        LCI_TOOL_WHY="${probe[0]} is not on the unit's search path"
    else
        probe[0]=$prog
        # In this shell, not a subshell: the runner's signal trap stops the
        # probe through the variables verification_exec leaves here.
        was=$PWD
        if ! cd "$dir"; then
            LCI_TOOL_WHY="its probe could not start in $dir"
        else
            verification_exec "$LCI_TOOLS_PROBE_SECS" "$LCI_TOOLS_PROBE_PROCS" "$out" \
                /usr/bin/env -i "$@" "${probe[@]}"
            rc=$?
            cd "$was" || cd / || return 1
            case "$rc" in
                0)
                    LCI_TOOL_FOUND=$(lci_tools_version < "$out")
                    [ -n "$LCI_TOOL_FOUND" ] || LCI_TOOL_WHY="its probe printed no version"
                    ;;
                124) LCI_TOOL_WHY="its probe did not answer in ${LCI_TOOLS_PROBE_SECS}s" ;;
                *) LCI_TOOL_WHY="its probe failed" ;;
            esac
        fi
    fi
    printf '%s\n' "$LCI_TOOL_FOUND" > "$cache/$name.found"
    printf '%s\n' "$LCI_TOOL_WHY" > "$cache/$name.why"
    printf '%s\n' "$LCI_TOOL_PINNED" > "$cache/$name.pinned"
    if [ -n "$LCI_TOOL_FOUND" ] && [ "$LCI_TOOL_FOUND" = "$LCI_TOOL_PINNED" ]; then
        : > "$cache/$name.met"
        return 0
    fi
    return 1
}

lci_tools_found() {
    local f name out='{}'
    for f in "$1"/*.pinned; do
        [ -f "$f" ] || continue
        name=${f##*/}; name=${name%.pinned}
        out=$(jq -c --arg n "$name" --arg p "$(cat "$f")" --arg v "$(cat "$1/$name.found")" --arg w "$(cat "$1/$name.why")" \
            '. + {($n): {pinned: $p, found: (if $v == "" then null else $v end), why: (if $w == "" then null else $w end)}}' <<<"$out") || return 1
    done
    printf '%s\n' "$out"
}
