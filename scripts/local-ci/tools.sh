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
#   lci_tools_probe <tools json> <name> <output dir> <directory> <search path> <NAME=value>...
#       Runs the tool's probe from <directory> through `env -i` with the
#       assignments given, resolving a bare program name on <search path>
#       only, and compares what it printed with the pin. The runner gives the
#       file system's root as <directory>, never the tested tree: only the
#       probe's program is held to the rule below, and from the tree an
#       argument such as `ci/version.sh` after `bash` would be a script of
#       the tested commit all the same. Leaves:
#         LCI_TOOL_PINNED   the pinned version
#         LCI_TOOL_FOUND    the version found, empty when there is none
#         LCI_TOOL_WHY      why there is none, empty otherwise
#       and returns 0 when the pin is met, 1 when it isn't. The pin is met
#       only when the version found equals it, character for character: a
#       pin is written as lci_tools_version reads the probe's output.
#       Every call runs the probe. Its output goes to <output dir>/<name>.out,
#       which is read once, as soon as the probe has ended; no answer is kept
#       in a file and none is read back from one, so nothing a probe or a
#       unit writes answers for a tool. The caller keeps the three variables:
#       the runner probes every tool before the first unit starts and builds
#       its record of the answers from them, in its own memory.
#       A probe whose program is a path inside the tree (written with a
#       slash and not from the root) is never started: it would be a script
#       of the tested commit. The map's validation refuses one first.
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
    done < <(jq -rn --argjson tools "$1" '$tools | to_entries[] | .value.probe[0]')
}

lci_tools_version() {
    awk 'match($0, /[0-9]+(\.[0-9]+)+[-+.A-Za-z0-9]*/) { print substr($0, RSTART, RLENGTH); exit }'
}

lci_tools_probe() {
    local tools=$1 name=$2 outdir=$3 dir=$4 path=$5 prog out was rc spec rest count
    local probe
    shift 5
    LCI_TOOL_PINNED=""; LCI_TOOL_FOUND=""; LCI_TOOL_WHY=""
    # One checked read of the pin and the probe: the version, the number of
    # the probe's words, then each word on a line of its own (a word holds no
    # line break: the map's validation refuses a control character), then a
    # closing line. The tools go in as an argument, so nothing here needs a
    # temporary file, and a read that fails or stops short answers for no
    # tool.
    # shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
    if ! spec=$(jq -rn --argjson tools "$tools" --arg n "$name" '
            $tools[$n] as $t
            | if ($t | type) != "object" or ($t.version | type) != "string" or $t.version == ""
                 or ($t.version | test("[[:cntrl:]]"))
                 or ($t.probe | type) != "array" or ($t.probe | length) == 0
                 or ($t.probe | all(type == "string" and (test("[[:cntrl:]]") | not)) | not)
              then error("not a pin and a probe")
              else $t.version, ($t.probe | length), $t.probe[], "end-of-pin" end') \
        || [ -z "$spec" ]; then
        LCI_TOOL_WHY="its pin and probe could not be read"
        return 1
    fi
    rest="$spec"$'\n'
    LCI_TOOL_PINNED=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    count=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    case "$count" in
        ""|*[!0-9]*) LCI_TOOL_WHY="its pin and probe could not be read"; return 1 ;;
    esac
    probe=()
    while [ "${#probe[@]}" -lt "$count" ]; do
        probe[${#probe[@]}]=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    done
    if [ "${rest%%$'\n'*}" != end-of-pin ] || [ "$count" -lt 1 ] || [ -z "${probe[0]}" ]; then
        LCI_TOOL_WHY="its pin and probe could not be read"
        return 1
    fi
    out="$outdir/$name.out"
    case "${probe[0]}" in
        /*) prog=${probe[0]} ;;
        # A path inside the tree is a script of the tested commit. The map's
        # validation refuses one; it is not started here either.
        */*)
            LCI_TOOL_WHY="its probe, ${probe[0]}, is a path inside the tested tree, and a script of the commit does not answer for a tool"
            return 1 ;;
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
    # The answer is the three variables and the return code, and nothing is
    # written for a later call to read.
    if [ -n "$LCI_TOOL_FOUND" ] && [ "$LCI_TOOL_FOUND" = "$LCI_TOOL_PINNED" ]; then
        return 0
    fi
    return 1
}
