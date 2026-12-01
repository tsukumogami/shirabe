#!/usr/bin/env bash
# tools_test.sh -- does scripts/local-ci/tools.sh find a pinned tool's
# version, and tell a met pin from a missing tool and from another version?
#
# Sources the library (and verification-lib.sh, whose bounded execution a
# probe runs under) and calls its functions against stub tools; no repository
# and no network.
#
# Usage: tools_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
LIB="$SCRIPT_DIR/tools.sh"
VLIB="$SCRIPT_DIR/../../skills/work-on/scripts/verification-lib.sh"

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

echo "--- one probe per run"
BEFORE=$(calls alpha)
probe alpha
SECOND_RC=$RC
probe beta
if [ "$SECOND_RC" -eq 0 ] && [ "$RC" -eq 1 ] && [ "$(calls alpha)" = "$BEFORE" ] && [ "$LCI_TOOL_FOUND" = 4.5.6 ]; then
    pass "a second question about a tool is answered from the first, without running it again"
else fail "cached: alpha rc $SECOND_RC, beta rc $RC, alpha ran $(calls alpha) times (was $BEFORE)"; fi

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

echo "--- what was found"
FOUND=$(lci_tools_found "$CACHE")
if [ "$(jq -r '.alpha.pinned + " " + .alpha.found' <<<"$FOUND")" = "1.2.3 1.2.3" ] \
    && [ "$(jq -r '.beta.pinned + " " + .beta.found' <<<"$FOUND")" = "4.5.7 4.5.6" ] \
    && [ "$(jq -r '.absent.found' <<<"$FOUND")" = null ]; then
    pass "the versions found are reported per tool, null for one with none"
else fail "found: [$FOUND]"; fi
if [ "$(jq -r '.alpha.why' <<<"$FOUND")" = null ] && [ "$(jq -r '.broken.why' <<<"$FOUND")" = "its probe failed" ] \
    && [ "$(jq -r '.gamma.why' <<<"$FOUND")" = "gamma is not on the unit's search path" ]; then
    pass "a tool with no version found carries why, and a tool that was found carries none"
else fail "why: [$FOUND]"; fi
if [ "$(lci_tools_found "$WORKDIR/tree")" = '{}' ]; then pass "with nothing probed the report is empty"
else fail "an empty cache reported tools"; fi

echo
echo "tools_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
