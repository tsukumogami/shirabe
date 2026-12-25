# shellcheck shell=bash
# tree-shirabe.sh -- sourced, never run: the shirabe a source tree builds, found
# where cargo put it.
#
# Cargo writes its build wherever CARGO_TARGET_DIR, a cargo config's
# build.target-dir or build.target says, so target/release/shirabe can be
# missing after a build that worked, or be a file an earlier build left there.
# A runner that looked only at that path tested the installed release, or the
# old file (shirabe#3058). Here cargo names the file it built, and cargo
# decides whether an existing build is current.
#
# Used by scripts/check-skill.sh, scripts/skill-gate.sh and
# scripts/check-bash-floor.sh. scripts/lib/script-cases.py is Python and is
# copied alone into fixture trees, so its resolve_shirabe has code of its own. It
# never uses the installed release either, but it looks only at
# target/release/shirabe and judges it by file times. A file there that no
# source is newer than is used without asking cargo, even when cargo builds
# elsewhere. Otherwise it builds, and stops and asks for SHIRABE_BIN when the
# build went elsewhere. That variable, which every caller reads first, is the
# caller's to handle.
#
# Both functions set, and print nothing on stdout:
#   TREE_SHIRABE_BIN    the binary's absolute path, empty when there is none
#   TREE_SHIRABE_FRESH  1 when it was current already, 0 when it was just built
#   TREE_SHIRABE_WHY    why there is none
# Cargo's own output, compile errors included, goes to stderr.
#
#   tree_shirabe_build <root> [<target triple>]
#       Build it with cargo, or have cargo find it current. Returns 1 when
#       cargo or python3 (which reads cargo's messages) is missing, the build
#       fails, or cargo names no executable file.
#   tree_shirabe <root> [<target triple>]
#       The same with cargo on PATH. Without cargo, an existing build when no
#       source is newer than it, looked for only where cargo's environment
#       variables put it.
#
# bash 3.2 floor: no associative arrays, no mapfile, no `${var,,}`.

tree_shirabe_build() {
    local root=$1 triple=${2:-} messages found
    TREE_SHIRABE_BIN="" TREE_SHIRABE_FRESH=0 TREE_SHIRABE_WHY=""
    if ! command -v cargo >/dev/null 2>&1; then
        TREE_SHIRABE_WHY="cargo is not on PATH"
        return 1
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        TREE_SHIRABE_WHY="python3, which reads the path cargo reports, is not on PATH"
        return 1
    fi
    if ! messages=$(cd "$root" && cargo build --release --locked -p shirabe \
        --message-format=json-render-diagnostics ${triple:+--target "$triple"} </dev/null); then
        TREE_SHIRABE_WHY="the build failed"
        return 1
    fi
    # `<fresh> <path>` of the shirabe binary's own artifact message.
    found=$(python3 -c '
import json, sys
found = ""
for line in sys.stdin:
    try:
        m = json.loads(line)
    except ValueError:
        continue
    if not isinstance(m, dict) or m.get("reason") != "compiler-artifact":
        continue
    target = m.get("target") or {}
    if target.get("name") == "shirabe" and "bin" in (target.get("kind") or []) and m.get("executable"):
        found = "%d %s" % (1 if m.get("fresh") else 0, m["executable"])
print(found)
' <<EOF
$messages
EOF
    ) || found=""
    if [ -z "$found" ]; then
        TREE_SHIRABE_WHY="cargo built it but named no shirabe binary"
        return 1
    fi
    if [ ! -f "${found#* }" ] || [ ! -x "${found#* }" ]; then
        TREE_SHIRABE_WHY="cargo named ${found#* }, which is not an executable file"
        return 1
    fi
    TREE_SHIRABE_BIN=${found#* }
    TREE_SHIRABE_FRESH=${found%% *}
}

tree_shirabe() {
    local root=$1 triple=${2:-} dir bin newer
    if command -v cargo >/dev/null 2>&1; then
        tree_shirabe_build "$@"
        return
    fi
    TREE_SHIRABE_BIN="" TREE_SHIRABE_FRESH=0 TREE_SHIRABE_WHY=""
    dir=${CARGO_TARGET_DIR:-${CARGO_BUILD_TARGET_DIR:-target}}
    triple=${triple:-${CARGO_BUILD_TARGET:-}}
    case "$dir" in /*) ;; *) dir="$root/$dir" ;; esac
    bin="$dir${triple:+/$triple}/release/shirabe"
    if [ ! -f "$bin" ] || [ ! -x "$bin" ]; then
        TREE_SHIRABE_WHY="there is no build at $bin and cargo is not on PATH to make one"
        return 1
    fi
    newer=$(find "$root/crates" "$root/Cargo.toml" "$root/Cargo.lock" -newer "$bin" -type f 2>/dev/null)
    if [ -n "$newer" ]; then
        TREE_SHIRABE_WHY="the build at $bin is older than the sources and cargo is not on PATH to renew it"
        return 1
    fi
    TREE_SHIRABE_BIN=$bin
    TREE_SHIRABE_FRESH=1
}
