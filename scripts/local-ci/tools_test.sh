#!/usr/bin/env bash
# tools_test.sh -- does scripts/local-ci/tools.sh find a pinned tool's
# version, and tell a met pin from a missing tool and from another version?
#
# Sources the library (and verification-lib.sh, whose bounded execution a
# probe runs under) and calls its functions against stub tools, with no network.
# One case reads this repository's verification map, and nothing else does: a host
# with macOS's own jq (jq-1.7.1-apple) gets the jq the map pins. A NOTE line
# says which jq this host has beside the map's pin, and never fails the suite.
#
# Usage: tools_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
LIB="$SCRIPT_DIR/tools.sh"
VLIB="$SCRIPT_DIR/../../skills/work-on/scripts/verification-lib.sh"
MAP="$SCRIPT_DIR/../../.claude/shirabe-extensions/verification-map.json"

for tool in jq awk; do
    command -v "$tool" >/dev/null 2>&1 || { echo "tools_test: $tool is not on PATH" >&2; exit 2; }
done

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/local-ci-tools-test.XXXXXX") || exit 2
WORKDIR=$(CDPATH='' cd "$WORKDIR" && pwd -P) || exit 2
trap 'rm -rf "$WORKDIR"' EXIT

echo "--- sourcing"
SOURCED=$(env -i PATH="$PATH" bash --norc -uc '. "$1"' _ "$LIB" 2>&1 </dev/null)
RC=$?
if [ "$RC" -eq 0 ] && [ -z "$SOURCED" ]; then pass "sourcing alone, under set -u, exits 0 and prints nothing"
else fail "sourcing alone: rc $RC, output [$SOURCED]"; fi
# shellcheck source=../../skills/work-on/scripts/verification-lib.sh
. "$VLIB" || { echo "tools_test: could not source verification-lib.sh" >&2; exit 1; }
# shellcheck source=tools.sh
. "$LIB" || { echo "tools_test: could not source tools.sh" >&2; exit 1; }
# A download is kept in a directory slots.sh's lci_dir_private makes.
# shellcheck source=slots.sh
. "$SCRIPT_DIR/slots.sh" || { echo "tools_test: could not source slots.sh" >&2; exit 1; }

echo "--- reading a version"
# version_is <probe output> <expected>
version_is() {
    local got
    got=$(printf '%s\n' "$1" | lci_tools_version)
    if [ "$got" = "$2" ]; then pass "[$1] reads as [$2]"
    else fail "[$1] read as [$got], expected [$2]"; fi
}
version_is "rustc 1.80.1 (3f5fd8dd4 2024-08-06)" "1.80.1"
version_is "cargo-nextest 0.9.150 (abc 2026-01-01)" "0.9.150"
version_is "jq-1.7.1" "1.7.1"
# macOS's own jq. Its suffix is part of the version, so it meets neither a
# 1.7 nor a 1.7.1 pin.
version_is "jq-1.7.1-apple" "1.7.1-apple"
version_is "tool 2.0.0-beta.1 extra" "2.0.0-beta.1"
version_is "ShellCheck - shell script analysis tool"$'\n'"version: 0.9.0" "0.9.0"
version_is "no version here 7" ""
version_is "" ""

# stub <dir> <name> <text> [<exit status>]: a tool that prints the text, and
# counts how often it was run.
stub() {
    mkdir -p "$1"
    cat > "$1/$2" <<EOF
#!/bin/sh
echo run >> "$WORKDIR/calls.$2"
printf '%s\n' "$3"
exit ${4:-0}
EOF
    chmod +x "$1/$2"
}
calls() { if [ -f "$WORKDIR/calls.$1" ]; then wc -l < "$WORKDIR/calls.$1" | tr -d ' '; else echo 0; fi; }

BIN="$WORKDIR/bin"
OTHER="$WORKDIR/other"
stub "$BIN" alpha "alpha 1.2.3"
stub "$BIN" beta "beta version 4.5.6 (build 9)"
stub "$OTHER" gamma "gamma 0.1.0"
stub "$BIN" broken "broken 1.0.0" 3
stub "$BIN" mute "nothing to say"
stub "$BIN" odd "odd release-candidate-7"
TOOLS=$(jq -cn '{
    alpha: {version: "1.2.3", probe: ["alpha", "--version"]},
    beta: {version: "4.5.7", probe: ["beta", "--version"]},
    gamma: {version: "0.1.0", probe: ["gamma"]},
    absent: {version: "1.0.0", probe: ["no-such-tool-here", "--version"]},
    broken: {version: "1.0.0", probe: ["broken"]},
    mute: {version: "1.0.0", probe: ["mute"]},
    odd: {version: "release-candidate-7", probe: ["odd"]},
    slashed: {version: "1.0.0", probe: ["tools/local.sh"]}
}')

echo "--- the tool directories"
GOT=$(PATH="$BIN:$OTHER:$PATH"; lci_tools_dirs "$TOOLS")
if [ "$GOT" = "$BIN"$'\n'"$OTHER" ]; then
    pass "each probe program's directory is listed once, in the map's order, and a missing or slashed one adds nothing"
else fail "dirs: [$GOT]"; fi
GOT=$(PATH="/usr/bin:/bin"; lci_tools_dirs "$TOOLS")
if [ -z "$GOT" ]; then pass "tools that aren't on the caller's search path give no directory"
else fail "dirs with no tool on the path: [$GOT]"; fi

echo "--- probing"
CACHE="$WORKDIR/cache"
mkdir "$CACHE" "$WORKDIR/tree"
UNIT_PATH="$BIN:/usr/bin:/bin"
# probe <name>: probes with the unit's path, leaving RC.
probe() {
    lci_tools_probe "$TOOLS" "$1" "$CACHE" "$WORKDIR/tree" "$UNIT_PATH" "PATH=$UNIT_PATH" "CI=true"
    RC=$?
}
probe alpha
if [ "$RC" -eq 0 ] && [ "$LCI_TOOL_FOUND" = 1.2.3 ] && [ "$LCI_TOOL_PINNED" = 1.2.3 ] && [ -z "$LCI_TOOL_WHY" ]; then
    pass "a tool at its pinned version meets the pin"
else fail "alpha: rc $RC found [$LCI_TOOL_FOUND] pinned [$LCI_TOOL_PINNED] why [$LCI_TOOL_WHY]"; fi
probe beta
if [ "$RC" -eq 1 ] && [ "$LCI_TOOL_FOUND" = 4.5.6 ] && [ "$LCI_TOOL_PINNED" = 4.5.7 ]; then
    pass "a tool at another version does not meet the pin, and both versions are left"
else fail "beta: rc $RC found [$LCI_TOOL_FOUND] pinned [$LCI_TOOL_PINNED]"; fi
probe gamma
if [ "$RC" -eq 1 ] && [ -z "$LCI_TOOL_FOUND" ] && [ "$LCI_TOOL_WHY" = "gamma is not on the unit's search path" ]; then
    pass "a tool outside the unit's search path is not found, though it is installed elsewhere"
else fail "gamma: rc $RC found [$LCI_TOOL_FOUND] why [$LCI_TOOL_WHY]"; fi
probe absent
if [ "$RC" -eq 1 ] && [ -z "$LCI_TOOL_FOUND" ] && [ -n "$LCI_TOOL_WHY" ]; then
    pass "a tool that isn't installed is not found, with the reason"
else fail "absent: rc $RC found [$LCI_TOOL_FOUND] why [$LCI_TOOL_WHY]"; fi
probe broken
if [ "$RC" -eq 1 ] && [ -z "$LCI_TOOL_FOUND" ] && [ "$LCI_TOOL_WHY" = "its probe failed" ]; then
    pass "a probe that exits nonzero finds nothing, whatever it printed"
else fail "broken: rc $RC found [$LCI_TOOL_FOUND] why [$LCI_TOOL_WHY]"; fi
probe mute
if [ "$RC" -eq 1 ] && [ -z "$LCI_TOOL_FOUND" ] && [ "$LCI_TOOL_WHY" = "its probe printed no version" ]; then
    pass "a probe that prints no version finds nothing"
else fail "mute: rc $RC found [$LCI_TOOL_FOUND] why [$LCI_TOOL_WHY]"; fi
probe slashed
if [ "$RC" -eq 1 ] && [ -z "$LCI_TOOL_FOUND" ]; then pass "a probe by path that the tree doesn't hold finds nothing"
else fail "slashed: rc $RC found [$LCI_TOOL_FOUND]"; fi
if [ "$PWD" != "$WORKDIR/tree" ]; then pass "a probe leaves the caller's directory as it was"
else fail "the probe left the caller in the tree"; fi

echo "--- a pin that isn't the version found"
# The pin is met only by the version read from the probe's output. Pinned
# text that is some other whole word of that output meets nothing: a probe
# could print any word.
stub "$BIN" odd "odd 0.0.1 release-candidate-7"
rm -f "$CACHE"/odd.*
probe odd
if [ "$RC" -eq 1 ] && [ "$LCI_TOOL_FOUND" = 0.0.1 ]; then pass "a pin that is another whole word of the probe's output is not met"
else fail "odd: rc $RC found [$LCI_TOOL_FOUND]"; fi
stub "$BIN" odd "odd 0.0.1 release-candidate-70"
rm -f "$CACHE"/odd.*
probe odd
if [ "$RC" -eq 1 ]; then pass "a pin that is only part of a word is not met"
else fail "a partial word met the pin"; fi

echo "--- no answer is read back from a file"
# Every call runs the probe and answers from what it printed. A file in the
# output directory, whoever wrote it, answers for no tool.
BEFORE=$(calls alpha)
probe alpha
if [ "$RC" -eq 0 ] && [ "$(calls alpha)" -gt "$BEFORE" ]; then
    pass "a second question about a tool runs its probe again"
else fail "a second question was answered without the probe: rc $RC, alpha ran $(calls alpha) times (was $BEFORE)"; fi
PLANTED="$WORKDIR/planted"
mkdir "$PLANTED"
echo 4.5.7 > "$PLANTED/beta.found"
: > "$PLANTED/beta.why"
echo 4.5.7 > "$PLANTED/beta.pinned"
: > "$PLANTED/beta.met"
lci_tools_probe "$TOOLS" beta "$PLANTED" "$WORKDIR/tree" "$UNIT_PATH" "PATH=$UNIT_PATH" "CI=true"
RC=$?
if [ "$RC" -eq 1 ] && [ "$LCI_TOOL_FOUND" = 4.5.6 ]; then
    pass "an answer planted in the output directory does not stand in for the probe's"
else fail "a planted answer was taken for the tool's: rc $RC found [$LCI_TOOL_FOUND]"; fi
if [ "$(type -t lci_tools_found)" != function ]; then
    pass "nothing reads the probes' answers back from files"
else fail "lci_tools_found still builds the answers from files"; fi

echo "--- the probe's environment"
cat > "$BIN/envy" <<'EOF'
#!/bin/sh
echo "envy 1.0.0"
env > "$PROBE_SEES"
EOF
chmod +x "$BIN/envy"
TOOLS=$(jq -c '. + {envy: {version: "1.0.0", probe: ["envy"]}}' <<<"$TOOLS")
export LOCAL_CI_PROBE=1
lci_tools_probe "$TOOLS" envy "$CACHE" "$WORKDIR/tree" "$UNIT_PATH" "PATH=$UNIT_PATH" "PROBE_SEES=$WORKDIR/sees"
if [ -f "$WORKDIR/sees" ] && ! grep -q LOCAL_CI_PROBE "$WORKDIR/sees" && grep -q "^PATH=$UNIT_PATH\$" "$WORKDIR/sees"; then
    pass "a probe sees the assignments it was given and none of the caller's variables"
else fail "the probe saw [$(cat "$WORKDIR/sees" 2>/dev/null)]"; fi

echo "--- a probe by a path"
# A probe written as a path inside the tree would be a script of the tested
# commit answering for a tool. The map's validation refuses one; the probe
# itself never starts one either.
mkdir -p "$WORKDIR/tree/tools"
printf '#!/bin/sh\necho "local 1.0.0"\necho ran > "%s/tree-probe-ran"\n' "$WORKDIR" > "$WORKDIR/tree/tools/local.sh"
chmod +x "$WORKDIR/tree/tools/local.sh"
# Nothing an earlier question about this tool left stands in for this one.
rm -f "$CACHE"/slashed.*
probe slashed
if [ "$RC" -eq 1 ] && [ -z "$LCI_TOOL_FOUND" ] && [ ! -e "$WORKDIR/tree-probe-ran" ]; then
    pass "a probe written as a path inside the tree is not started"
else fail "a script of the tree answered for a tool: rc $RC found [$LCI_TOOL_FOUND]"; fi

echo "--- a Mac's own jq and the map's pin"
# On a host whose jq is jq-1.7.1-apple, the units that need jq run with the
# jq the map pins, from its download for that Mac. The pin and its route are
# the map's own; only the file it fetches is a stand-in here, by a file URL
# and with that file's digest.
PIN=$(jq -c '{jq: .tools.jq}' "$MAP") || PIN='{}'
PINNED=$(jq -r '.jq.version // empty' <<<"$PIN")
MAC="$WORKDIR/mac"
stub "$MAC" jq "jq-1.7.1-apple"
stub "$WORKDIR/release" jq-macos "jq-$PINNED"
MAC_PATH="$MAC:/usr/bin:/bin"
lci_tools_probe "$PIN" jq "$CACHE" "$WORKDIR/tree" "$MAC_PATH" "PATH=$MAC_PATH"
RC=$?
if [ -n "$PINNED" ] && [ "$RC" -eq 1 ] && [ "$LCI_TOOL_FOUND" = 1.7.1-apple ] && [ "$LCI_TOOL_PINNED" = "$PINNED" ]; then
    pass "a Mac's jq-1.7.1-apple does not meet the map's jq pin ($PINNED)"
else fail "the map's pin and jq-1.7.1-apple: rc $RC found [$LCI_TOOL_FOUND] pinned [$LCI_TOOL_PINNED]"; fi
SUM=$(lci_tools_sha256 "$WORKDIR/release/jq-macos")
for PLAT in darwin-arm64 darwin-x86_64; do
    case "$(jq -r --arg p "$PLAT" '.jq.provision[$p].url // empty' <<<"$PIN")" in
        https://github.com/jqlang/jq/releases/download/jq-"$PINNED"/*) pass "the map downloads its jq for $PLAT from that version's release" ;;
        *) fail "the map gives no download of jq $PINNED for $PLAT" ;;
    esac
    ROUTE=$(jq -c --arg p "$PLAT" --arg u "file://$WORKDIR/release/jq-macos" --arg s "$SUM" \
        '.jq.provision[$p] |= (. + {url: $u, sha256: $s})' <<<"$PIN")
    mkdir -p "$WORKDIR/unpack-$PLAT"
    LOCAL_CI_PROVISION_FILE_URLS=1 lci_tools_provision "$ROUTE" jq "$PLAT" "$WORKDIR/kept" \
        "$WORKDIR/unpack-$PLAT" "$WORKDIR/provision.log" "$MAC_PATH" "PATH=$MAC_PATH"
    RC=$?
    if [ "$RC" -ne 0 ]; then
        fail "the map's jq for $PLAT was not provisioned: rc $RC [$LCI_PROV_WHY]"
        continue
    fi
    NEW_PATH="$LCI_PROV_DIR:$MAC_PATH"
    lci_tools_probe "$ROUTE" jq "$CACHE" "$WORKDIR/tree" "$NEW_PATH" "PATH=$NEW_PATH"
    RC=$?
    if [ "$RC" -eq 0 ] && [ "$LCI_TOOL_FOUND" = "$PINNED" ]; then
        pass "a $PLAT host with jq-1.7.1-apple first on its path gets the map's jq $PINNED by its download"
    else fail "provisioned jq for $PLAT: rc $RC found [$LCI_TOOL_FOUND] why [$LCI_TOOL_WHY]"; fi
done
# This host's own jq, for a reader of a hosted Mac's log. The runner image
# brings that jq and changes when it likes, so a difference is said and never
# fails: a local run provisions the pin whatever the host has.
HOST_JQ=$(jq --version 2>/dev/null | lci_tools_version)
if [ "$HOST_JQ" = "$PINNED" ]; then HOW="the same version"; else HOW="another version"; fi
echo "NOTE: jq on this host is ${HOST_JQ:-unknown} ($(type -P jq), $(lci_tools_platform)); the map pins $PINNED: $HOW"

echo
echo "tools_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
