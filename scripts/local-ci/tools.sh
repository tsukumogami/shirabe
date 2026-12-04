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
# probe with the pinned version. A tool that is missing, or at another
# version, is provisioned when its pin gives a route for this machine (its
# `provision`): a download checked against a pinned sha256, or for rustc a
# `rustup toolchain install`. The provisioned copy is probed in its turn and
# has to print exactly the pin; the host's own copy is never used in its
# place. A tool with no route, or whose route fails, leaves the unit not run.
#
#   LCI_TOOLS_PROBE_SECS
#       how long one probe may take.
#   LCI_TOOLS_DOWNLOAD_SECS
#       how long one download may take.
#   LCI_TOOLS_RUSTUP_SECS
#       how long one `rustup toolchain install` may take.
#
#   lci_tools_platform
#       Prints the key of this machine's downloads in a `provision` entry:
#       linux-x86_64, darwin-arm64 or darwin-x86_64, from what uname
#       reports, never from LOCAL_CI_PLATFORM: a provisioned program runs on
#       the real machine. Another machine prints its own <os>-<arch>, which
#       no map can key, so its tools have no download.
#
#   lci_tools_sha256 <file>
#       Prints the file's sha256 in lowercase hex, or nothing, returning 1,
#       when no hashing program (sha256sum, shasum, openssl) is found or the
#       file can't be read.
#
#   lci_tools_provision <tools json> <name> <platform key> <cache base> <unpack dir> <log> <search path> <NAME=value>...
#       Obtains the pinned version of tool <name> by its route for <platform
#       key>, and leaves:
#         LCI_PROV_DIR     the directory to put first on the search path
#         LCI_PROV_FROM    the URL it came from, or the rustup command run
#         LCI_PROV_CACHED  true when a cached download was used, false when
#                          it was downloaded now (empty for rustup)
#         LCI_PROV_WHY     why it could not be provisioned, empty otherwise
#         LCI_PROV_NONE    true when the pin gives no route at all, so the
#                          caller words its reason as it did before routes
#       and returns 0 when the directory is ready, 1 when it is not. It does
#       not probe the result: the caller probes the tool again with
#       LCI_PROV_DIR first on <search path>, and only an answer equal to the
#       pin counts.
#
#       The route is read from <tools json> as given. The runner gives the
#       pins with the default branch's routes only, every route of the
#       tested commit's map dropped, so a commit can't choose the binary that
#       answers for a pinned tool.
#
#       A download route is kept in
#       <cache base>/shirabe/local-ci/tools/<name>-<version>-<platform key>/,
#       made by lci_dir_private (slots.sh) under its rules: mode 0700, and a
#       symbolic link or another user's directory refused. The file there is
#       the download as fetched, kept once its sha256 matched the pin, so a
#       later run downloads nothing. On every use it is copied into <unpack
#       dir>/<name>, which is the run's own, and the copy is hashed again
#       before anything is unpacked from it, so a cached file that no longer
#       matches the pin is refused: it is not downloaded over, and the
#       message says to remove it. An entry with `bin` is a tar archive,
#       unpacked there, and `bin` is the directory inside it that goes on the
#       search path. One without is the program itself, installed there as
#       `bin/<the probe's program name>`, mode 0755. A URL is https; file://
#       only when LOCAL_CI_PROVISION_FILE_URLS is 1, which is for tests.
#
#       The rustup route runs `rustup toolchain install <version> --profile
#       minimal` through `env -i` with the assignments given (which carry
#       the toolchain manager's homes), from the file system's root, and the
#       directory is the one rustup is in, where its rustc proxy is. rustup
#       is the one on <search path>, else $CARGO_HOME/bin/rustup;
#       LOCAL_CI_RUSTUP names another program in its place, for tests.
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
LCI_TOOLS_DOWNLOAD_SECS=600
LCI_TOOLS_RUSTUP_SECS=1200

LCI_TOOL_PINNED=""
LCI_TOOL_FOUND=""
LCI_TOOL_WHY=""

LCI_PROV_DIR=""
LCI_PROV_FROM=""
LCI_PROV_CACHED=""
LCI_PROV_WHY=""
LCI_PROV_NONE=""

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

lci_tools_platform() {
    local os arch
    os=$(uname -s 2>/dev/null) || os=unknown
    arch=$(uname -m 2>/dev/null) || arch=unknown
    case "$os" in
        Linux) os=linux ;;
        Darwin) os=darwin ;;
        *) os=$(printf '%s' "$os" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz') ;;
    esac
    case "$arch" in
        x86_64|amd64) arch=x86_64 ;;
        arm64|aarch64) arch=arm64 ;;
    esac
    printf '%s-%s\n' "$os" "$arch"
}

lci_tools_sha256() {
    local out
    [ -f "$1" ] && [ -r "$1" ] || return 1
    if command -v sha256sum >/dev/null 2>&1; then
        out=$(sha256sum < "$1") || return 1
    elif command -v shasum >/dev/null 2>&1; then
        out=$(shasum -a 256 < "$1") || return 1
    elif command -v openssl >/dev/null 2>&1; then
        out=$(openssl dgst -sha256 -r < "$1") || return 1
    else
        return 1
    fi
    out=${out%% *}
    case "$out" in ""|*[!0-9a-fA-F]*) return 1 ;; esac
    [ "${#out}" -eq 64 ] || return 1
    printf '%s\n' "$out" | tr 'ABCDEF' 'abcdef'
}

# lci_tools_printable: standard input with each control character written as
# `?`, on one line, for a reason that quotes what a program printed.
lci_tools_printable() {
    LC_ALL=C tr -c '[:print:]' '?'
}

lci_tools_provision() {
    local tools=$1 name=$2 plat=$3 base=$4 unpack=$5 log=$6 path=$7
    local spec rest kind ver url sum bin prog kdir file partial protos got rc dest asset why rustup a was curl
    shift 7
    LCI_PROV_DIR=""; LCI_PROV_FROM=""; LCI_PROV_CACHED=""; LCI_PROV_WHY=""; LCI_PROV_NONE=""
    # One checked read of the route for this platform: its kind, then its
    # fields one to a line (none holds a line break: the map's validation
    # refuses a control character), then a closing line. A download for the
    # platform comes before the rustup route.
    # shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
    if ! spec=$(jq -rn --argjson tools "$tools" --arg n "$name" --arg p "$plat" '
            def one: type == "string" and (test("[[:cntrl:]]") | not);
            $tools[$n] as $t
            | if ($t | type) != "object" or ($t.version | one | not) or ($t.probe | type) != "array"
                 or ($t.probe[0] | one | not)
              then error("not a pin")
              elif ($t | has("provision") | not) then "none", "end-of-route"
              elif ($t.provision | type) != "object" then error("not a route")
              elif ($t.provision | has($p)) then
                $t.provision[$p] as $r
                | if ($r | type) != "object" or ($r.url | one | not) or ($r.sha256 | one | not)
                     or (($r.bin // "") | one | not)
                  then error("not a route")
                  else "download", $t.version, $r.url, $r.sha256, "bin=\($r.bin // "")", $t.probe[0], "end-of-route" end
              elif ($t.provision | has("rustup")) then
                if ($t.provision.rustup | type) == "object" and ($t.provision.rustup.toolchain | one)
                then "rustup", $t.provision.rustup.toolchain, "end-of-route"
                else error("not a route") end
              else "no-platform", "end-of-route" end' 2>/dev/null) \
        || [ -z "$spec" ]; then
        LCI_PROV_WHY="its provision route could not be read"
        return 1
    fi
    rest="$spec"$'\n'
    kind=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    case "$kind" in
        none)
            LCI_PROV_NONE=true
            LCI_PROV_WHY="the map gives it no provision route"
            return 1 ;;
        no-platform)
            LCI_PROV_WHY="the map gives it no download for $plat"
            return 1 ;;
        rustup)
            ver=${rest%%$'\n'*}; rest=${rest#*$'\n'}
            if [ "${rest%%$'\n'*}" != end-of-route ] || [ -z "$ver" ]; then
                LCI_PROV_WHY="its provision route could not be read"
                return 1
            fi
            LCI_PROV_FROM="rustup toolchain install $ver --profile minimal"
            if [ -n "${LOCAL_CI_RUSTUP+set}" ]; then
                rustup=$LOCAL_CI_RUSTUP
            else
                rustup=$(PATH=$path; type -P rustup 2>/dev/null) || rustup=""
                if [ -z "$rustup" ]; then
                    for a in "$@"; do
                        case "$a" in
                            CARGO_HOME=/*) [ -x "${a#CARGO_HOME=}/bin/rustup" ] && rustup="${a#CARGO_HOME=}/bin/rustup" ;;
                        esac
                    done
                fi
            fi
            case "$rustup" in
                /*) ;;
                *) rustup="" ;;
            esac
            if [ -z "$rustup" ] || [ ! -f "$rustup" ] || [ ! -x "$rustup" ]; then
                LCI_PROV_WHY="its route is rustup, and no rustup is on the unit's search path or in CARGO_HOME/bin"
                return 1
            fi
            # The command as run, the program named by its path.
            LCI_PROV_FROM="$rustup toolchain install $ver --profile minimal"
            was=$PWD
            cd / || { LCI_PROV_WHY="rustup could not start in /"; return 1; }
            verification_exec "$LCI_TOOLS_RUSTUP_SECS" "$LCI_TOOLS_PROBE_PROCS" "$log" \
                /usr/bin/env -i "$@" "$rustup" toolchain install "$ver" --profile minimal
            rc=$?
            cd "$was" || cd / || return 1
            case "$rc" in
                0) ;;
                124)
                    LCI_PROV_WHY="$LCI_PROV_FROM did not end in ${LCI_TOOLS_RUSTUP_SECS}s"
                    return 1 ;;
                *)
                    LCI_PROV_WHY="$LCI_PROV_FROM failed (exit $rc: $(tail -n 1 "$log" 2>/dev/null | lci_tools_printable))"
                    return 1 ;;
            esac
            LCI_PROV_DIR=${rustup%/*}
            [ -n "$LCI_PROV_DIR" ] || LCI_PROV_DIR=/
            return 0 ;;
        download) ;;
        *)
            LCI_PROV_WHY="its provision route could not be read"
            return 1 ;;
    esac
    ver=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    url=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    sum=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    bin=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    prog=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    if [ "${rest%%$'\n'*}" != end-of-route ]; then
        LCI_PROV_WHY="its provision route could not be read"
        return 1
    fi
    bin=${bin#bin=}
    LCI_PROV_FROM=$url
    # The map's validation holds each of these; they are held again here,
    # where they become a URL fetched and paths written.
    case "$url" in
        https://*) ;;
        file://*)
            if [ "${LOCAL_CI_PROVISION_FILE_URLS:-}" != 1 ]; then
                LCI_PROV_WHY="its download for $plat is $url, and only an https URL is fetched"
                return 1
            fi ;;
        *)
            LCI_PROV_WHY="its download for $plat is $url, and only an https URL is fetched"
            return 1 ;;
    esac
    case "$sum" in
        *[!0-9a-f]*|"") LCI_PROV_WHY="its download's sha256 is not 64 hex digits"; return 1 ;;
    esac
    if [ "${#sum}" -ne 64 ]; then
        LCI_PROV_WHY="its download's sha256 is not 64 hex digits"
        return 1
    fi
    case "$ver" in
        ""|.*|*/*) LCI_PROV_WHY="its version can't name a directory"; return 1 ;;
    esac
    if [ -n "$bin" ]; then
        case "/$bin/" in
            *//*|*/../*|*/./*) LCI_PROV_WHY="its bin is not a path inside the archive"; return 1 ;;
        esac
    fi
    case "$prog" in
        ""|*/*) LCI_PROV_WHY="its probe names its program by a path, and a downloaded program is found by its name"; return 1 ;;
    esac

    if ! why=$(lci_dir_private "$base" shirabe local-ci tools "$name-$ver-$plat" 2>&1 >/dev/null); then
        LCI_PROV_WHY="its cache directory can't be used: ${why#local-ci: }"
        return 1
    fi
    kdir="$base/shirabe/local-ci/tools/$name-$ver-$plat"
    file="$kdir/download"
    if [ -L "$file" ] || { [ -e "$file" ] && [ ! -f "$file" ]; }; then
        LCI_PROV_WHY="the cached download $file is not a regular file, and it is refused; remove it to download again"
        return 1
    fi
    if [ -f "$file" ]; then
        LCI_PROV_CACHED=true
    else
        LCI_PROV_CACHED=false
        if ! curl=$(type -P curl 2>/dev/null) || [ -z "$curl" ]; then
            LCI_PROV_WHY="curl is not on PATH, so $url could not be downloaded"
            return 1
        fi
        if [ "${LOCAL_CI_PROVISION_FILE_URLS:-}" = 1 ]; then protos='=https,file'; else protos='=https'; fi
        partial="$file.partial.$$"
        rm -f "$partial"
        # -q first: no .curlrc of the caller's changes the request.
        verification_exec "$LCI_TOOLS_DOWNLOAD_SECS" "$LCI_TOOLS_PROBE_PROCS" "$log" \
            "$curl" -q -fsSL --proto "$protos" --proto-redir '=https' \
            --max-time "$LCI_TOOLS_DOWNLOAD_SECS" -o "$partial" "$url"
        rc=$?
        if [ "$rc" -ne 0 ]; then
            rm -f "$partial"
            if [ "$rc" = 124 ]; then
                LCI_PROV_WHY="the download of $url did not end in ${LCI_TOOLS_DOWNLOAD_SECS}s"
            else
                LCI_PROV_WHY="the download of $url failed (exit $rc: $(tail -n 1 "$log" 2>/dev/null | lci_tools_printable))"
            fi
            return 1
        fi
        if ! got=$(lci_tools_sha256 "$partial"); then
            rm -f "$partial"
            LCI_PROV_WHY="the download of $url could not be hashed: no sha256sum, shasum or openssl"
            return 1
        fi
        if [ "$got" != "$sum" ]; then
            rm -f "$partial"
            LCI_PROV_WHY="the download of $url has the sha256 digest $got, and the map pins $sum"
            return 1
        fi
        if ! mv -f "$partial" "$file"; then
            rm -f "$partial"
            LCI_PROV_WHY="the download of $url could not be kept at $file"
            return 1
        fi
    fi

    # Every use, a cached file and one just fetched alike: the copy that is
    # unpacked or installed is the one hashed, so nothing written to the cache
    # after it was checked is run.
    dest="$unpack/$name"
    rm -rf "$dest" "$dest.download" 2>/dev/null
    if ! mkdir -p "$dest" || ! cp "$file" "$dest.download"; then
        LCI_PROV_WHY="the download could not be copied into $unpack"
        return 1
    fi
    asset="$dest.download"
    if ! got=$(lci_tools_sha256 "$asset"); then
        rm -f "$asset"
        LCI_PROV_WHY="the download from $url could not be hashed: no sha256sum, shasum or openssl"
        return 1
    fi
    if [ "$got" != "$sum" ]; then
        rm -f "$asset"
        if [ "$LCI_PROV_CACHED" = true ]; then
            LCI_PROV_WHY="the cached download $file has the sha256 digest $got, and the map pins $sum: it is refused and not downloaded over; remove it to download again"
        else
            LCI_PROV_WHY="the download from $url has the sha256 digest $got once kept, and the map pins $sum"
        fi
        return 1
    fi
    if [ -n "$bin" ]; then
        if ! tar -xf "$asset" -C "$dest" >"$log" 2>&1; then
            rm -f "$asset"
            LCI_PROV_WHY="the archive from $url could not be unpacked ($(tail -n 1 "$log" 2>/dev/null | lci_tools_printable))"
            return 1
        fi
        rm -f "$asset"
        if [ ! -d "$dest/$bin" ]; then
            LCI_PROV_WHY="the archive from $url holds no directory $bin"
            return 1
        fi
        LCI_PROV_DIR="$dest/$bin"
    else
        if ! mkdir "$dest/bin" || ! mv "$asset" "$dest/bin/$prog" || ! chmod 755 "$dest/bin/$prog"; then
            rm -f "$asset"
            LCI_PROV_WHY="the program from $url could not be installed as $dest/bin/$prog"
            return 1
        fi
        LCI_PROV_DIR="$dest/bin"
    fi
    return 0
}
