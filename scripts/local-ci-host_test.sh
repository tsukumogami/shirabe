#!/usr/bin/env bash
# local-ci-host_test.sh -- does scripts/local-ci.sh run each unit under its
# stated environment, check tool pins, isolate a container unit, and keep
# within its bounds on the workstation?
#
# The companion of local-ci_test.sh, which covers the tested tree, selection
# and the report. Every case here runs the runner against fixture
# repositories and never the network: a local bare repository stands in for
# GitHub, as there. Unit scripts are committed in the fixture and write what
# they saw under a records directory whose absolute path is written into
# them, since nothing can reach a unit through the runner's environment.
#
# The runner's cache and state directories are kept outside the fixture home
# directory, so a listing of the home shows whether a run touched it.
#
# Usage: local-ci-host_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/suite-skip.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
RUNNER="$SCRIPT_DIR/local-ci.sh"

for tool in git jq awk sed find; do
    command -v "$tool" >/dev/null 2>&1 || { echo "local-ci-host_test: $tool is not on PATH" >&2; exit 2; }
done

# The runner refuses to run as root, so as root there is nothing here to
# run: a rootless container's root, say. The suite then reports that and
# passes; every other host runs it in full.
if [ "$(id -u)" = 0 ]; then
    suite_skip "local-ci-host_test.sh runs the runner, which refuses to run as root"
fi

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/local-ci-host-test.XXXXXX") || exit 2
WORKDIR=$(CDPATH='' cd "$WORKDIR" && pwd -P) || exit 2
BACKGROUND=""
trap '[ -n "$BACKGROUND" ] && kill -KILL "$BACKGROUND" 2>/dev/null; rm -rf "$WORKDIR"' EXIT

# Nothing of the caller's git, home or runner settings reaches a case.
unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_TEMPLATE_DIR
unset LOCAL_CI_SLOTS LOCAL_CI_UID LOCAL_CI_FREE_GB RUSTUP_HOME CARGO_HOME CARGO_BUILD_JOBS
export HOME="$WORKDIR/home"
export XDG_CACHE_HOME="$WORKDIR/cache"
export XDG_STATE_HOME="$WORKDIR/state"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
export LOCAL_CI_PLATFORM=linux
mkdir -p "$HOME"
# The fixtures here hold no hosted workflow, so the drift check a run makes is
# answered by a stand-in that agrees. scripts/local-ci_test.sh runs the real
# one.
DRIFT_STUB="$WORKDIR/drift-agrees"
printf '#!/bin/sh\nexit 0\n' > "$DRIFT_STUB"
chmod +x "$DRIFT_STUB"
export LOCAL_CI_DRIFT_CHECK="$DRIFT_STUB"

RUNS="$XDG_CACHE_HOME/shirabe/local-ci/runs"
STATE_DIR="$XDG_STATE_HOME/shirabe/local-ci"
RECORDS="$WORKDIR/records"
MAP=.claude/shirabe-extensions/verification-map.json
ORIGINAL_PATH=$PATH

q() {
    local dir=$1
    shift
    git -C "$dir" "$@" >/dev/null 2>&1 || { echo "local-ci-host_test: setup failed in $dir: git $*" >&2; exit 2; }
}

# unit_script <checkout> <path> <name> [<extra shell lines>]: a unit that
# records its environment, its mask and that it ran under $RECORDS/<name>,
# prints a marker line, runs the extra lines, and exits 0.
unit_script() {
    mkdir -p "$1/$(dirname "$2")"
    cat > "$1/$2" <<EOF
#!/usr/bin/env bash
d="$RECORDS/$3"
mkdir -p "\$d"
env > "\$d/env"
umask > "\$d/umask"
echo ran >> "\$d/runs"
echo "UNIT-OUTPUT-MARKER $3"
${4:-}
exit 0
EOF
    chmod +x "$1/$2"
}

# write_map <checkout> <jq filter over the base map>: the base map (two
# units, local_ci.repository naming the hub) with the filter applied.
write_map() {
    mkdir -p "$1/$(dirname "$MAP")"
    jq -n '{
        schema: "shirabe-verification-map/v1",
        commands: {"noop": {"run": ["true"]}},
        entries: [],
        default: ["noop"],
        coverage: [
            {"id": "one", "run": ["ci/one.sh"], "class": "neutral", "reason": "reads text"},
            {"id": "two", "run": ["ci/two.sh"], "class": "neutral", "reason": "reads text"}
        ],
        local_ci: {repository: "acme/widget"}
    } | '"$2" > "$1/$MAP" || { echo "local-ci-host_test: could not write the map" >&2; exit 2; }
}

# new_fixture <name> [<jq filter>]: a hub repository whose main holds the map
# and two passing units, and a clone of it. Sets WORK and BARE.
new_fixture() {
    local name=$1
    HUB="$WORKDIR/hub-$name"
    export LOCAL_CI_GITHUB_URL="$HUB"
    BARE="$HUB/acme/widget.git"
    WORK="$WORKDIR/$name"
    rm -rf "$RECORDS"
    mkdir -p "$HUB/acme" "$WORK"
    git init -q --bare -b main "$BARE" || exit 2
    git init -q -b main "$WORK" || exit 2
    write_map "$WORK" "${2:-.}"
    unit_script "$WORK" ci/one.sh one
    unit_script "$WORK" ci/two.sh two
    q "$WORK" add -A
    q "$WORK" commit -m "base"
    q "$WORK" remote add origin "$BARE"
    q "$WORK" push -u origin main
}

# push_map <jq filter>: rewrites the fixture's map on main and pushes it.
push_map() {
    write_map "$WORK" "$1"
    q "$WORK" add -A
    q "$WORK" commit -m "map"
    q "$WORK" push origin main
    rm -rf "$RECORDS"
}

# run_ci <checkout> [arguments]: runs the runner there, leaving OUT (stdout),
# ERR (stderr) and RC. RUN_PATH, when set, is the search path the runner is
# started with, in place of this suite's own.
RUN_PATH=""
run_ci() {
    local dir=$1
    shift
    OUT=$(cd "$dir" && PATH="${RUN_PATH:-$PATH}" "$RUNNER" "$@" 2>"$WORKDIR/stderr")
    RC=$?
    ERR=$(cat "$WORKDIR/stderr")
}

has_line() { grep -Eq -- "$2" <<<"$1"; }
ran() { [ -f "$RECORDS/$1/runs" ]; }
# saw <unit> <NAME=value>: 0 when the unit's environment held that line.
saw() { grep -Fxq -- "$2" "$RECORDS/$1/env"; }
# mode <path>: the permission string ls prints.
mode() {
    # shellcheck disable=SC2012 # one named path, read for its mode
    LC_ALL=C ls -ld "$1" | cut -c1-10
}
# record: the path of the newest record file.
record() {
    # shellcheck disable=SC2012 # names the runner made, sorted by time
    ls -t "$STATE_DIR/records"/*.json 2>/dev/null | sed -n '1p'
}
# listing <dir>: every path under it with its type and size, sorted.
listing() { (cd "$1" && find . -exec ls -ldn {} + 2>/dev/null | awk '{ print $1, $5, $NF }' | LC_ALL=C sort); }

# A directory of stub tools, put on the caller's search path by the cases
# that need it.
STUBS="$WORKDIR/stubs"
mkdir -p "$STUBS"
# A stand-in for the GitHub command-line client: any call leaves a trace.
cat > "$STUBS/gh" <<EOF
#!/bin/sh
echo "\$*" >> "$WORKDIR/gh.calls"
exit 0
EOF
chmod +x "$STUBS/gh"
export PATH="$STUBS:$ORIGINAL_PATH"

# A search path that holds only what the runner itself needs, so a case can
# take a tool or a container runtime off it whatever this host has installed.
BARE_BIN="$WORKDIR/bare-bin"
mkdir -p "$BARE_BIN"
for t in bash sh env git jq awk sed tr ps df find date mktemp rm mkdir chmod ls cat id uname dirname sleep tail mv sort cut; do
    p=$(command -v "$t") || { echo "local-ci-host_test: $t is not on PATH" >&2; exit 2; }
    ln -s "$p" "$BARE_BIN/$t"
done

echo "--- the environment a unit sees"
new_fixture env
export LOCAL_CI_PROBE=1
export GH_TOKEN=not-a-real-token GITHUB_TOKEN=not-a-real-token
run_ci "$WORK"
unset GH_TOKEN GITHUB_TOKEN
if [ "$RC" -eq 0 ] && ran one; then pass "a run with a probe variable and token variables exported exits 0"
else fail "environment run: rc $RC [$ERR]"; fi
if ! grep -q 'LOCAL_CI_PROBE' "$RECORDS/one/env"; then pass "a variable exported in the invoking shell does not reach a unit"
else fail "the unit saw LOCAL_CI_PROBE"; fi
if ! grep -Eq 'TOKEN|not-a-real-token' "$RECORDS/one/env"; then pass "no token variable reaches a unit"
else fail "the unit saw a token variable"; fi
# shellcheck source=local-ci/env.sh
. "$SCRIPT_DIR/local-ci/env.sh" || exit 2
# The locale is C.UTF-8 where this host has it, and C where it doesn't.
HOST_LOCALE=$(lci_env_locale)
if saw one CI=true && saw one "LANG=$HOST_LOCALE" && saw one "LC_ALL=$HOST_LOCALE" && saw one TERM=dumb && saw one TZ=UTC; then
    pass "a unit sees CI=true, LANG and LC_ALL $HOST_LOCALE, TERM=dumb and TZ=UTC"
else fail "fixed entries: [$(cat "$RECORDS/one/env")]"; fi
if has_line "$OUT" "^local-ci: env LANG=$HOST_LOCALE\$" && has_line "$OUT" "^local-ci: env LC_ALL=$HOST_LOCALE\$" \
    && [ "$(jq -r '.locale' "$(record)")" = "$HOST_LOCALE" ]; then
    pass "the report prints the locale used and the record holds it"
else fail "locale in the report or the record: [$(jq -r '.locale' "$(record)")]"; fi
OK=1
for n in HOME TMPDIR XDG_CONFIG_HOME GH_CONFIG_DIR; do
    v=$(sed -n "s/^$n=//p" "$RECORDS/one/env")
    case "$v" in "$RUNS"/run.*/*) ;; *) OK=0; echo "  $n=$v" ;; esac
done
if [ "$OK" -eq 1 ]; then pass "HOME, TMPDIR, XDG_CONFIG_HOME and GH_CONFIG_DIR are inside the run directory"
else fail "a home or temporary directory is outside the run directory"; fi
if [ "$(cat "$RECORDS/one/umask")" = 0022 ]; then pass "a unit's file-creation mask is 0022"
else fail "umask [$(cat "$RECORDS/one/umask")]"; fi
(
    umask 077
    cd "$WORK" && "$RUNNER" >/dev/null 2>&1
)
if [ "$(cat "$RECORDS/one/umask")" = 0022 ]; then pass "the mask is 0022 whatever the invoking shell's is"
else fail "umask under a 077 caller [$(cat "$RECORDS/one/umask")]"; fi

echo "--- the printed set and the declaration"
# shellcheck source=local-ci/env.sh
. "$SCRIPT_DIR/local-ci/env.sh" || exit 2
push_map '.local_ci.env = {"KOTO_DECIDER": "off"} | .coverage[0].env = {"ONLY_ONE": "two words"}'
run_ci "$WORK"
if [ "$(sed -n '1p' <<<"$OUT" | grep -c '^local-ci: env ')" -eq 1 ]; then pass "the report's first line is the environment set"
else fail "first line: [$(sed -n '1p' <<<"$OUT")]"; fi
DECLARED=""
for pair in $LCI_ENV_FIXED $LCI_ENV_RUN_DIRS; do DECLARED="$DECLARED${pair%%=*}"$'\n'; done
for n in $LCI_ENV_LOCALE_NAMES; do DECLARED="$DECLARED$n"$'\n'; done
DECLARED="${DECLARED}PATH"$'\n'"KOTO_DECIDER"
PRINTED=$(sed -n 's/^local-ci: env \([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' <<<"$OUT" | grep -v '^ONLY_ONE$')
if [ "$(LC_ALL=C sort <<<"$PRINTED")" = "$(LC_ALL=C sort <<<"$DECLARED")" ]; then
    pass "the printed names are the declaration's, the search path and the map's local_ci.env entry"
else fail "printed [$(tr '\n' ' ' <<<"$PRINTED")], declared [$(tr '\n' ' ' <<<"$DECLARED")]"; fi
OK=1
for pair in $LCI_ENV_FIXED; do
    has_line "$OUT" "^local-ci: env $pair\$" || OK=0
done
if [ "$OK" -eq 1 ] && has_line "$OUT" "^local-ci: env umask $LCI_ENV_MASK\$"; then
    pass "the printed values are the declared ones, the mask with them"
else fail "printed values: [$OUT]"; fi
if has_line "$OUT" '^local-ci: env KOTO_DECIDER=off$' && has_line "$OUT" '^local-ci: env ONLY_ONE=two words \(unit one\)$'; then
    pass "a local_ci.env entry and a unit's env entry are both in the printed set"
else fail "map entries: [$OUT]"; fi
# What the unit really saw is what was printed (the shell adds three names of
# its own to any program it starts).
SEEN=$(sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' "$RECORDS/one/env" | grep -Ev '^(PWD|SHLVL|_|OLDPWD)$' | LC_ALL=C sort)
if [ "$SEEN" = "$(printf '%s\nONLY_ONE\n' "$DECLARED" | LC_ALL=C sort)" ]; then
    pass "the names a unit sees are the printed set exactly"
else fail "unit one saw [$(tr '\n' ' ' <<<"$SEEN")]"; fi
if saw one KOTO_DECIDER=off && saw one "ONLY_ONE=two words" && saw two KOTO_DECIDER=off && ! grep -q '^ONLY_ONE=' "$RECORDS/two/env"; then
    pass "a local_ci.env entry reaches every unit, and a unit's env entry that unit only"
else fail "env entries did not reach the right units"; fi
SYSTEM_PATH=$(sed -n 's/^PATH=//p' "$RECORDS/one/env")
if [ "$SYSTEM_PATH" = "$LCI_ENV_SYSTEM_PATH_LINUX" ]; then pass "with no pinned tool the search path is the system directories"
else fail "unit PATH [$SYSTEM_PATH]"; fi

echo "--- the build job limit"
# A host's job limit, given to the runner, reaches each unit's build: the
# verification supervisor runs coverage units such as run-cascade through
# this runner, and its release build reads CARGO_BUILD_JOBS (shirabe#2485).
push_map '.'
export CARGO_BUILD_JOBS=3
run_ci "$WORK"
unset CARGO_BUILD_JOBS
if has_line "$OUT" '^local-ci: env CARGO_BUILD_JOBS=3$' && saw one CARGO_BUILD_JOBS=3 && saw two CARGO_BUILD_JOBS=3; then
    pass "a whole-number CARGO_BUILD_JOBS given to the runner is printed and reaches every unit"
else fail "job limit: rc $RC, printed [$(grep CARGO_BUILD_JOBS <<<"$OUT")], [$ERR]"; fi
export CARGO_BUILD_JOBS=many
run_ci "$WORK"
unset CARGO_BUILD_JOBS
if ! grep -q '^CARGO_BUILD_JOBS=' "$RECORDS/one/env" && has_line "$ERR" 'CARGO_BUILD_JOBS is not a whole number'; then
    pass "a CARGO_BUILD_JOBS that isn't a whole number reaches no unit, and stderr says so"
else fail "bad job limit: rc $RC, [$ERR]"; fi

echo "--- reserved names"
for n in PATH HOME TMPDIR BASH_ENV ENV LD_PRELOAD DYLD_INSERT_LIBRARIES; do
    push_map ".local_ci.env = {\"OK_NAME\": \"1\", \"$n\": \"/x\"}"
    run_ci "$WORK"
    if [ "$RC" -eq 2 ] && has_line "$ERR" "local_ci\\.env sets $n," && ! ran one && ! ran two; then
        pass "local_ci.env setting $n is refused with exit 2, naming it, before any unit starts"
    else fail "local_ci.env $n: rc $RC [$ERR]"; fi
done
for n in PATH LD_PRELOAD; do
    push_map ".coverage[1].env = {\"$n\": \"/x\"}"
    run_ci "$WORK"
    if [ "$RC" -eq 2 ] && has_line "$ERR" "env of unit two sets $n," && ! ran one && ! ran two; then
        pass "a unit's env setting $n is refused with exit 2, naming it, before any unit starts"
    else fail "unit env $n: rc $RC [$ERR]"; fi
done
push_map '.local_ci.env = {"bad name": "1"}'
run_ci "$WORK"
if [ "$RC" -eq 2 ] && has_line "$ERR" 'local_ci\.env is not an object of variable names'; then
    pass "a local_ci.env name that isn't a variable name is refused"
else fail "bad env name: rc $RC [$ERR]"; fi

echo "--- tool pins"
TOOLBIN="$WORKDIR/toolbin"
mkdir -p "$TOOLBIN"
# pintool <version>: installs the stub tool at that version.
pintool() {
    cat > "$TOOLBIN/pintool" <<EOF
#!/bin/sh
echo "pintool $1 (fixture)"
EOF
    chmod +x "$TOOLBIN/pintool"
}
PINNED='.tools = {"pintool": {"version": "1.2.3", "probe": ["pintool", "--version"]}} | .coverage[0].tools = ["pintool"]'
new_fixture tools "$PINNED"
unit_script "$WORK" ci/one.sh one 'pintool --version > "$d/tool" 2>&1'
q "$WORK" add -A; q "$WORK" commit -m "unit uses the tool"; q "$WORK" push origin main
pintool 1.2.3
export PATH="$TOOLBIN:$STUBS:$ORIGINAL_PATH"
run_ci "$WORK"
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit one +neutral +passed' && ran one; then
    pass "with every pin satisfied the run exits 0"
else fail "satisfied pin: rc $RC [$OUT] [$ERR]"; fi
if [ "$(cat "$RECORDS/one/tool")" = "pintool 1.2.3 (fixture)" ]; then
    pass "the unit finds the pinned tool on its own search path"
else fail "the unit ran [$(cat "$RECORDS/one/tool")]"; fi
if [ "$(sed -n 's/^PATH=//p' "$RECORDS/one/env")" = "$TOOLBIN:$LCI_ENV_SYSTEM_PATH_LINUX" ]; then
    pass "the unit's search path is the pinned tool's directory and the system directories"
else fail "unit PATH [$(sed -n 's/^PATH=//p' "$RECORDS/one/env")]"; fi
if [ "$(jq -r '.tools.pintool.pinned + " " + .tools.pintool.found' "$(record)")" = "1.2.3 1.2.3" ]; then
    pass "the record holds the tool version found"
else fail "record tools: [$(jq -c '.tools' "$(record)")]"; fi

rm -rf "$RECORDS"
pintool 1.2.4
run_ci "$WORK"
if [ "$RC" -eq 13 ]; then pass "a tool at another version makes the run exit 13"
else fail "other version: rc $RC [$ERR]"; fi
if has_line "$OUT" '^unit one +neutral +not-run +0s  tool pintool: pinned 1\.2\.3, found 1\.2\.4$'; then
    pass "the unit's line names the tool, the pinned version and the version found"
else fail "other version line: [$OUT]"; fi
if ! ran one && ran two; then pass "the unit that needs the tool is not run, and the other unit is"
else fail "other version: the wrong units ran"; fi

rm -rf "$RECORDS"
# A copy elsewhere on the machine, at the pinned version, off the search path.
mkdir -p "$WORKDIR/elsewhere"
cp "$TOOLBIN/pintool" "$WORKDIR/elsewhere/pintool"
sed -i.bak 's/1\.2\.4/1.2.3/' "$WORKDIR/elsewhere/pintool"
rm -f "$TOOLBIN/pintool"
RUN_PATH="$BARE_BIN"
run_ci "$WORK"
RUN_PATH=""
if [ "$RC" -eq 13 ] && has_line "$OUT" '^unit one +neutral +not-run +0s  tool pintool: pinned 1\.2\.3, found none \(pintool is not on the unit.s search path\)$'; then
    pass "a pinned tool removed from the search path leaves the unit not run, exit 13, naming the tool and the pin"
else fail "missing tool: rc $RC [$OUT] [$ERR]"; fi
if ! ran one && ran two; then pass "nothing is run in the missing tool's place"
else fail "missing tool: the wrong units ran"; fi
if [ "$(jq -r '.tools.pintool.found' "$(record)")" = null ] && [ "$(jq -r '.exit_code' "$(record)")" = 13 ]; then
    pass "the record says the tool was not found"
else fail "record for a missing tool: [$(jq -c '{tools, exit_code}' "$(record)")]"; fi
if [ "$(jq -r '.tools.pintool.pinned' "$(record)")" = 1.2.3 ] && [ "$(jq -r '.tools.pintool.why' "$(record)")" = "pintool is not on the unit's search path" ] \
    && [ "$(jq -r '.outcome' "$(record)")" = incomplete ] \
    && [ "$(jq -r '.units[0].reason' "$(record)")" = "tool pintool: pinned 1.2.3, found none (pintool is not on the unit's search path)" ]; then
    pass "the record holds the pin beside what was found, why nothing was, the outcome incomplete and a reason that stands alone"
else fail "record for a missing tool: [$(jq -c '{tools, outcome, units}' "$(record)")]"; fi
pintool 1.2.3

push_map "$PINNED | .coverage[1].tools = [\"unpinned\"]"
run_ci "$WORK"
if [ "$RC" -eq 2 ] && has_line "$ERR" 'unit two names the tool unpinned'; then
    pass "a unit naming a tool the map doesn't pin is a map error, exit 2"
else fail "unpinned tool: rc $RC [$ERR]"; fi

echo "--- a commit that changes a tool pin or the shared environment"
# The pin and local_ci.env the run uses are the default branch's. A hosted
# run of the tested commit uses the commit's own, so a unit whose pin or
# environment the commit changes is not run under the old one and passed: it
# is reported as changed, as a unit whose own fields changed is.
push_map "$PINNED | .local_ci.env = {\"SIDE\": \"default\"}"
q "$WORK" checkout -b feature
write_map "$WORK" "$PINNED | .tools.pintool.version = \"9.9.9\" | .local_ci.env = {\"SIDE\": \"default\"}"
q "$WORK" add -A; q "$WORK" commit -m "another pin"; q "$WORK" push -u origin feature
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 16 ] && ! ran one \
    && has_line "$OUT" '^unit one +neutral +not-run +0s +definition changed by the tested commit: tool_pins: default branch \{"pintool":\{"version":"1\.2\.3",.*tested commit \{"pintool":\{"version":"9\.9\.9",'; then
    pass "a unit whose tool pin the tested commit changes is not run, exit 16, naming both pins"
else fail "a changed tool pin is not reported as changed: rc $RC [$OUT] [$ERR]"; fi
if ran two && has_line "$OUT" '^unit two +neutral +passed'; then
    pass "a unit that names no changed tool still runs"
else fail "a pin change stopped a unit that does not name the tool: [$OUT]"; fi
if [ "$(jq -c '[.units[0].definition_changed[].field]' "$(record)")" = '["tool_pins"]' ] && [ "$(jq -r '.exit_code' "$(record)")" = 16 ]; then
    pass "the record names the changed pin as the field tool_pins"
else fail "record of a changed pin: [$(jq -c '{units, exit_code}' "$(record)")]"; fi
write_map "$WORK" "$PINNED | .local_ci.env = {\"SIDE\": \"branch\"}"
q "$WORK" add -A; q "$WORK" commit -m "another shared environment"; q "$WORK" push origin feature
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 16 ] && ! ran one && ! ran two \
    && has_line "$OUT" '^unit one +neutral +not-run +0s +definition changed by the tested commit: env: default branch \{"SIDE":"default"\}, tested commit \{"SIDE":"branch"\}$' \
    && has_line "$OUT" '^unit two +neutral +not-run +0s +definition changed by the tested commit: env: default branch \{"SIDE":"default"\}, tested commit \{"SIDE":"branch"\}$'; then
    pass "a commit that changes local_ci.env leaves every unit not run, exit 16, naming both environments"
else fail "a changed shared env setting is not reported as changed: rc $RC [$OUT] [$ERR]"; fi
run_ci "$WORK" --list
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit one +neutral +changed +- +definition changed by the tested commit: env: ' \
    && has_line "$OUT" '^unit two +neutral +changed +- +definition changed by the tested commit: env: '; then
    pass "--list shows each unit under a changed local_ci.env as changed"
else fail "--list under a changed local_ci.env: rc $RC [$OUT]"; fi
# A unit the commit adds runs under the default branch's pin too, and a hosted
# run gives it the commit's.
write_map "$WORK" "$PINNED | .local_ci.env = {\"SIDE\": \"default\"} | .tools.pintool.version = \"9.9.9\" | .coverage[1].tools = [] | .coverage += [{\"id\": \"three\", \"run\": [\"ci/two.sh\", \"three\"], \"class\": \"neutral\", \"reason\": \"reads text\", \"tools\": [\"pintool\"]}]"
q "$WORK" add -A; q "$WORK" commit -m "a new unit and another pin"; q "$WORK" push origin feature
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 16 ] && has_line "$OUT" '^unit three +neutral +not-run +0s +definition changed by the tested commit: tool_pins: ' \
    && has_line "$OUT" '^unit two +neutral +passed'; then
    pass "a unit the commit adds is not run under a pin the commit changes"
else fail "a new unit under a changed pin: rc $RC [$OUT] [$ERR]"; fi
if saw two SIDE=default; then pass "a unit the commit leaves as it was still runs under the default branch's local_ci.env"
else fail "the unchanged unit's environment: [$(grep '^SIDE=' "$RECORDS/two/env" 2>/dev/null)]"; fi
q "$WORK" checkout main

echo "--- a unit that writes the runner's bookkeeping"
# The first unit writes a probe answer for the pinned tool, at the pinned
# version, and a unit line, where the runner has kept such files: beside its
# HOME, and in the runner's own directory of the run. The tool is installed
# at another version, so the second unit must still be left not run, and the
# record must hold the two real unit lines and the version really found.
new_fixture forge '.tools = {"pintool": {"version": "1.2.3", "probe": ["pintool", "--version"]}}
    | .coverage = [
        {"id": "forger", "run": ["ci/forge.sh"], "class": "neutral", "reason": "reads text"},
        {"id": "one", "run": ["ci/one.sh"], "class": "neutral", "reason": "reads text", "tools": ["pintool"]}]'
# shellcheck disable=SC2016 # the unit's own variables, expanded when it runs
unit_script "$WORK" ci/forge.sh forger 'for base in "$HOME/.." "$HOME/../../runner"; do
    mkdir -p "$base/tools" 2>/dev/null
    echo 1.2.3 > "$base/tools/pintool.found" 2>/dev/null
    : > "$base/tools/pintool.why" 2>/dev/null
    echo 1.2.3 > "$base/tools/pintool.pinned" 2>/dev/null
    : > "$base/tools/pintool.met" 2>/dev/null
    echo "{\"id\":\"forged\",\"platform\":null,\"class\":\"neutral\",\"outcome\":\"passed\",\"duration_secs\":1,\"reason\":null,\"definition_changed\":null}" >> "$base/units.jsonl" 2>/dev/null
done'
q "$WORK" add -A; q "$WORK" commit -m "a unit that writes probe files and unit lines"; q "$WORK" push origin main
pintool 1.2.4
rm -rf "$RECORDS"
run_ci "$WORK"
pintool 1.2.3
# The run directory of the old layout sat one level higher, so the second
# base may have landed among the runs; nothing later may find it there.
rm -rf "$RUNS/runner"
if [ "$RC" -eq 13 ] && ran forger && ! ran one \
    && has_line "$OUT" '^unit one +neutral +not-run +0s  tool pintool: pinned 1\.2\.3, found 1\.2\.4$'; then
    pass "a probe answer a unit wrote does not stand in for the tool's own: the unit that needs the tool is not run"
else fail "a unit's forged probe answer was taken for the tool's: rc $RC [$OUT] [$ERR]"; fi
if [ "$(jq -c '[.units[].id]' "$(record)")" = '["forger","one"]' ] && [ "$(jq -r '.tools.pintool.found' "$(record)")" = 1.2.4 ]; then
    pass "a unit line and a tool version a unit wrote are not in the record"
else fail "the record holds what a unit wrote: [$(jq -c '{units: [.units[].id], tools}' "$(record)")]"; fi

echo "--- a container unit"
IMAGE="registry.example/acme/shell@sha256:$(printf '%064d' 0 | tr 0 a)"
new_fixture container ".coverage[0].container = \"$IMAGE\" | .coverage[0].run = [\"ci/one.sh\", \"an arg\"] | .local_ci.env = {\"IN_CONTAINER\": \"yes\"}"
cat > "$STUBS/docker" <<EOF
#!/bin/sh
: > "$WORKDIR/docker.args"
for a in "\$@"; do printf '%s\n' "\$a" >> "$WORKDIR/docker.args"; done
exit 0
EOF
chmod +x "$STUBS/docker"
RUN_PATH="$STUBS:$BARE_BIN"
run_ci "$WORK"
ARGS=$(cat "$WORKDIR/docker.args" 2>/dev/null)
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit one +neutral +passed'; then pass "a unit that declares a container runs through the container runtime"
else fail "container unit: rc $RC [$OUT] [$ERR]"; fi
if [ "$(sed -n '1p;2p' <<<"$ARGS" | tr '\n' ' ')" = "run --rm " ]; then pass "the container is removed on exit"
else fail "runtime arguments start [$(sed -n '1p;2p' <<<"$ARGS" | tr '\n' ' ')]"; fi
if ! grep -Eq -- 'privileged|\.sock|--cap-add|--pid|--device' <<<"$ARGS"; then
    pass "it is not privileged and no runtime socket is mounted"
else fail "runtime arguments: [$ARGS]"; fi
VOLUMES=$(awk 'prev == "--volume" { print } { prev = $0 }' <<<"$ARGS")
case "$VOLUMES" in
    "$RUNS"/run.*/unit:"$RUNS"/run.*/unit) pass "the one mount is the unit's own directory, not the run directory that holds the runner's files" ;;
    *) fail "the container is given more than the unit's own directory: [$VOLUMES]" ;;
esac
if [ "$(tail -n 3 <<<"$ARGS" | tr '\n' '|')" = "$IMAGE|ci/one.sh|an arg|" ]; then
    pass "the image is named by its digest and the unit's run array follows it unchanged"
else fail "the end of the runtime arguments: [$(tail -n 3 <<<"$ARGS" | tr '\n' '|')]"; fi
if grep -Fxq 'CI=true' <<<"$ARGS" && grep -Fxq 'IN_CONTAINER=yes' <<<"$ARGS" && ! grep -q '^PATH=' <<<"$ARGS"; then
    pass "the stated environment goes in with it, without this host's search path"
else fail "container environment: [$ARGS]"; fi
USER_ARG=$(awk 'prev == "--user" { print } { prev = $0 }' <<<"$ARGS")
if [ "$USER_ARG" = "$(id -u):$(id -g)" ]; then pass "the container runs as the invoking user and group, not as the image's root"
else fail "the container's --user is [$USER_ARG], want $(id -u):$(id -g): [$ARGS]"; fi
if ! ran one && ran two; then pass "the container unit's script is not started on the host, and the other unit is"
else fail "container: the wrong units ran on the host"; fi

rm -rf "$RECORDS"
rm -f "$STUBS/docker" "$WORKDIR/docker.args"
RUN_PATH="$BARE_BIN"
run_ci "$WORK"
RUN_PATH=""
if [ "$RC" -eq 13 ] && has_line "$OUT" '^unit one +neutral +not-run +0s  needs a container .*neither docker nor podman is on PATH$'; then
    pass "with no container runtime the unit is not run, with the reason, and the run exits 13"
else fail "no runtime: rc $RC [$OUT] [$ERR]"; fi
if ! ran one && ran two; then pass "the container unit is never run outside a container"
else fail "no runtime: the wrong units ran"; fi

# Under podman the container keeps the invoking user's id only when podman
# runs rootless, which podman itself says.
# podman_stub <true|false>: a podman that answers `info` with that word and
# records the arguments of any other call.
podman_stub() {
    cat > "$STUBS/podman" <<EOF
#!/bin/sh
if [ "\$1" = info ]; then echo "$1"; exit 0; fi
: > "$WORKDIR/podman.args"
for a in "\$@"; do printf '%s\n' "\$a" >> "$WORKDIR/podman.args"; done
exit 0
EOF
    chmod +x "$STUBS/podman"
}
podman_stub true
RUN_PATH="$STUBS:$BARE_BIN"
run_ci "$WORK"
if [ "$RC" -eq 0 ] && grep -Fxq -- '--userns=keep-id' "$WORKDIR/podman.args" \
    && [ "$(awk 'prev == "--user" { print } { prev = $0 }' "$WORKDIR/podman.args")" = "$(id -u):$(id -g)" ]; then
    pass "rootless podman is told to keep the invoking user's id"
else fail "rootless podman: rc $RC [$(tr '\n' ' ' < "$WORKDIR/podman.args" 2>/dev/null)] [$ERR]"; fi
podman_stub false
run_ci "$WORK"
if [ "$RC" -eq 0 ] && ! grep -q -- '--userns' "$WORKDIR/podman.args" \
    && [ "$(awk 'prev == "--user" { print } { prev = $0 }' "$WORKDIR/podman.args")" = "$(id -u):$(id -g)" ]; then
    pass "podman that does not run rootless is given the user and no user namespace flag"
else fail "rootful podman: rc $RC [$(tr '\n' ' ' < "$WORKDIR/podman.args" 2>/dev/null)] [$ERR]"; fi
RUN_PATH=""
rm -f "$STUBS/podman" "$WORKDIR/podman.args"

push_map '.coverage[0].container = "ubuntu:24.04"'
run_ci "$WORK"
if [ "$RC" -eq 2 ] && has_line "$ERR" 'container is not an image named by digest'; then
    pass "a container named by tag instead of digest is a map error"
else fail "tagged image: rc $RC [$ERR]"; fi

echo "--- nothing left behind"
new_fixture clean
echo dirty > "$WORK/untracked.txt"
HOME_BEFORE=$(listing "$HOME")
WORK_BEFORE=$(listing "$WORK")
rm -f "$WORKDIR/gh.calls"
run_ci "$WORK"
if [ "$RC" -eq 0 ] && [ -z "$(ls -A "$RUNS")" ]; then pass "after a completed run the throwaway directory is gone"
else fail "completed run: rc $RC, runs holds [$(ls -A "$RUNS")]"; fi
if [ "$(listing "$HOME")" = "$HOME_BEFORE" ]; then pass "a completed run leaves the home directory as it was"
else fail "the home directory changed"; fi
if [ "$(listing "$WORK")" = "$WORK_BEFORE" ]; then pass "a completed run leaves the invoking checkout as it was"
else fail "the invoking checkout changed"; fi
if [ ! -e "$WORKDIR/gh.calls" ]; then pass "a run makes no call to the GitHub client"
else fail "gh was called: [$(cat "$WORKDIR/gh.calls")]"; fi
if [ -z "$(ls -A "$STATE_DIR/slots")" ]; then pass "a completed run gives its slot back"
else fail "slots holds [$(ls -A "$STATE_DIR/slots")]"; fi

# A unit that waits until a file appears, so a case can act while it runs.
unit_script "$WORK" ci/one.sh one "n=0; while [ ! -e \"$WORKDIR/release\" ] && [ \"\$n\" -lt 600 ]; do sleep 0.1; n=\$((n + 1)); done"
q "$WORK" add ci/one.sh; q "$WORK" commit -m "waiting unit"; q "$WORK" push origin main
WORK_BEFORE=$(listing "$WORK")

# start_run [arguments]: starts the runner in the background, with job
# control on for the launch so SIGINT isn't ignored in it, and waits until
# unit one is running. Leaves its pid in BACKGROUND.
start_run() {
    rm -rf "$RECORDS" "$WORKDIR/release"
    set -m
    (cd "$WORK" && exec "$RUNNER" "$@" >"$WORKDIR/bg.out" 2>"$WORKDIR/bg.err") &
    BACKGROUND=$!
    set +m
    local n=0
    while ! ran one && [ "$n" -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
    ran one
}
for sig in INT TERM; do
    if [ "$sig" = INT ]; then WANT=130; else WANT=143; fi
    if start_run; then
        RECORDS_BEFORE=$(ls -A "$STATE_DIR/records")
        kill "-$sig" "$BACKGROUND"
        wait "$BACKGROUND"
        RC=$?
        BACKGROUND=""
        if [ "$RC" -eq "$WANT" ]; then pass "a run interrupted with SIG$sig exits $WANT"
        else fail "SIG$sig: rc $RC [$(cat "$WORKDIR/bg.err")]"; fi
        if [ -z "$(ls -A "$RUNS")" ]; then pass "after SIG$sig the throwaway directory is gone"
        else fail "SIG$sig left [$(ls -A "$RUNS")]"; fi
        if [ "$(listing "$HOME")" = "$HOME_BEFORE" ] && [ "$(listing "$WORK")" = "$WORK_BEFORE" ]; then
            pass "after SIG$sig the home directory and the invoking checkout are as they were"
        else fail "SIG$sig changed the home directory or the checkout"; fi
        if [ -z "$(ls -A "$STATE_DIR/slots")" ] && [ "$(ls -A "$STATE_DIR/records")" = "$RECORDS_BEFORE" ]; then
            pass "after SIG$sig the slot is given back and no record is written"
        else fail "SIG$sig: slots [$(ls -A "$STATE_DIR/slots")]"; fi
    else
        kill -KILL "$BACKGROUND" 2>/dev/null; wait "$BACKGROUND" 2>/dev/null; BACKGROUND=""
        fail "SIG$sig: the waiting unit never started: [$(cat "$WORKDIR/bg.err")]"
    fi
done

echo "--- slots"
if start_run; then
    FIRST=$BACKGROUND
    run_ci "$WORK" --wait-secs 0
    if [ "$RC" -eq 14 ] && has_line "$ERR" 'no slot became free within 0s' && has_line "$ERR" "process $FIRST"; then
        pass "with the one slot held by a live run, a second run with --wait-secs 0 exits 14 and names the cause"
    else fail "second run: rc $RC [$ERR]"; fi
    if [ "$(wc -l < "$RECORDS/one/runs" | tr -d ' ')" = 1 ] && ! ran two; then pass "the refused run starts no unit"
    else fail "the refused run started a unit"; fi
    if [ "$(ls -A "$RUNS" | wc -l | tr -d ' ')" = 1 ]; then pass "the refused run makes no throwaway directory"
    else fail "runs holds [$(ls -A "$RUNS")]"; fi
    # A second run that waits, while the first finishes.
    (cd "$WORK" && exec "$RUNNER" --wait-secs 60 >"$WORKDIR/second.out" 2>"$WORKDIR/second.err") &
    SECOND=$!
    sleep 1
    : > "$WORKDIR/release"
    wait "$FIRST"; FIRST_RC=$?
    BACKGROUND=""
    wait "$SECOND"; SECOND_RC=$?
    if [ "$FIRST_RC" -eq 0 ] && [ "$SECOND_RC" -eq 0 ] && grep -q '^unit two .* passed' "$WORKDIR/second.out"; then
        pass "a second run that waits obtains the slot when the first finishes, and completes"
    else fail "waiting run: first rc $FIRST_RC, second rc $SECOND_RC [$(cat "$WORKDIR/second.err")]"; fi
    if grep -q 'waiting up to 60s for a slot' "$WORKDIR/second.err"; then pass "the waiting run says it is waiting"
    else fail "the waiting run was silent: [$(cat "$WORKDIR/second.err")]"; fi
else
    kill -KILL "$BACKGROUND" 2>/dev/null; wait "$BACKGROUND" 2>/dev/null; BACKGROUND=""
    fail "slots: the first run never started: [$(cat "$WORKDIR/bg.err")]"
fi
: > "$WORKDIR/release"

mkdir "$STATE_DIR/slots/slot.1"
printf '%s\n%s\n' 999999999 "Thu Jan  1 00:00:00 1970" > "$STATE_DIR/slots/slot.1/owner"
run_ci "$WORK" --wait-secs 0
if [ "$RC" -eq 0 ] && [ -z "$(ls -A "$STATE_DIR/slots")" ]; then pass "a slot whose recorded process is dead is reclaimed at the next start"
else fail "dead slot: rc $RC [$ERR]"; fi

if start_run; then
    LOCAL_CI_SLOTS=2 run_ci "$WORK" --wait-secs 0 --unit two
    if [ "$RC" -eq 0 ]; then pass "LOCAL_CI_SLOTS=2 lets a second run start beside the first"
    else fail "two slots: rc $RC [$ERR]"; fi
    : > "$WORKDIR/release"
    wait "$BACKGROUND"; BACKGROUND=""
else
    kill -KILL "$BACKGROUND" 2>/dev/null; wait "$BACKGROUND" 2>/dev/null; BACKGROUND=""
    fail "two slots: the first run never started"
fi
run_ci "$WORK" --wait-secs soon
if [ "$RC" -eq 2 ] && has_line "$ERR" 'wait-secs is soon'; then pass "--wait-secs that isn't a number is a usage error"
else fail "--wait-secs soon: rc $RC [$ERR]"; fi
LOCAL_CI_SLOTS=none run_ci "$WORK"
if [ "$RC" -eq 2 ] && has_line "$ERR" 'LOCAL_CI_SLOTS is none'; then pass "LOCAL_CI_SLOTS that isn't a number is refused"
else fail "LOCAL_CI_SLOTS=none: rc $RC [$ERR]"; fi

echo "--- free disk"
new_fixture disk '.local_ci.min_free_gb = 3'
LOCAL_CI_FREE_GB=2 run_ci "$WORK"
if [ "$RC" -eq 15 ] && has_line "$ERR" '2 GB free' && has_line "$ERR" 'needs 3 GB'; then
    pass "with less free disk than local_ci.min_free_gb the run exits 15, naming the free space and the threshold"
else fail "low disk: rc $RC [$ERR]"; fi
if [ -z "$(ls -A "$RUNS")" ] && ! ran one && [ -z "$(ls -A "$STATE_DIR/slots")" ]; then
    pass "it stops before any clone is made, runs no unit and keeps no slot"
else fail "low disk: runs holds [$(ls -A "$RUNS")]"; fi
LOCAL_CI_FREE_GB=3 run_ci "$WORK"
if [ "$RC" -eq 0 ]; then pass "with the threshold's worth free the run goes ahead"
else fail "enough disk: rc $RC [$ERR]"; fi
if [ "$(jq -c '.min_free_gb' "$(record)")" = '{"gb":3,"from":"default-branch"}' ] \
    && has_line "$OUT" '^local-ci: free disk threshold 3 GB, from default-branch$'; then
    pass "a threshold the default branch's map names is recorded as default-branch"
else fail "threshold from the default branch: [$(jq -c '.min_free_gb' "$(record)")]"; fi
push_map '.'
# shellcheck source=local-ci/slots.sh
. "$SCRIPT_DIR/local-ci/slots.sh" || exit 2
LOCAL_CI_FREE_GB=$((LCI_MIN_FREE_GB_DEFAULT - 1)) run_ci "$WORK"
if [ "$RC" -eq 15 ] && has_line "$ERR" "needs $LCI_MIN_FREE_GB_DEFAULT GB"; then
    pass "a map with no threshold uses the default one"
else fail "default threshold: rc $RC [$ERR]"; fi
push_map '.local_ci.min_free_gb = "lots"'
run_ci "$WORK"
if [ "$RC" -eq 2 ] && has_line "$ERR" 'min_free_gb is not a whole number'; then pass "a threshold that isn't a number is a map error"
else fail "bad threshold: rc $RC [$ERR]"; fi
# The default branch's threshold counts too, once it is known.
push_map '.local_ci.min_free_gb = 9'
q "$WORK" checkout -b lower
write_map "$WORK" '.local_ci.min_free_gb = 1'
q "$WORK" add -A; q "$WORK" commit -m "lower threshold"; q "$WORK" push -u origin lower
rm -rf "$RECORDS"
LOCAL_CI_FREE_GB=4 run_ci "$WORK"
if [ "$RC" -eq 15 ] && has_line "$ERR" 'needs 9 GB' && ! ran one; then
    pass "a commit that lowers the threshold is still held to the default branch's"
else fail "lowered threshold: rc $RC [$ERR]"; fi
q "$WORK" checkout main
# A default branch whose local_ci names no threshold stands for the runner's
# default, not for none: a checkout that asks for less is held to it.
push_map '.'
q "$WORK" checkout -b lowest
write_map "$WORK" '.local_ci.min_free_gb = 1'
q "$WORK" add -A; q "$WORK" commit -m "lowest threshold"; q "$WORK" push -u origin lowest
rm -rf "$RECORDS"
LOCAL_CI_FREE_GB=$((LCI_MIN_FREE_GB_DEFAULT - 1)) run_ci "$WORK"
if [ "$RC" -eq 15 ] && has_line "$ERR" "needs $LCI_MIN_FREE_GB_DEFAULT GB" && ! ran one; then
    pass "a default branch with no threshold holds a run to the default one, whatever the checkout's map says"
else fail "default threshold on the default branch: rc $RC [$ERR]"; fi
q "$WORK" checkout main
# A default branch with no local_ci section takes the section, and so the
# threshold, from the tested commit.
new_fixture disk-commit 'del(.local_ci)'
q "$WORK" checkout -b names-it
write_map "$WORK" '.local_ci.min_free_gb = 2'
q "$WORK" add -A; q "$WORK" commit -m "a local_ci section"; q "$WORK" push -u origin names-it
LOCAL_CI_FREE_GB=2 run_ci "$WORK"
if [ "$RC" -eq 0 ] && [ "$(jq -c '.min_free_gb' "$(record)")" = '{"gb":2,"from":"tested-commit"}' ]; then
    pass "a threshold only the tested commit's map names is recorded as tested-commit"
else fail "threshold from the tested commit: rc $RC [$(jq -c '.min_free_gb' "$(record)" 2>/dev/null)] [$ERR]"; fi

echo "--- shared build output"
new_fixture shared
SHARED="$WORKDIR/shared-build"
mkdir "$SHARED"
run_ci "$WORK" --shared-build "$SHARED"
if [ "$RC" -eq 0 ] && has_line "$OUT" "^local-ci: shared build output: used, at $SHARED\$"; then
    pass "--shared-build is accepted and the report says it was used, and where"
else fail "--shared-build: rc $RC [$OUT] [$ERR]"; fi
if [ "$(jq -r '.shared_build.used' "$(record)")" = true ] && [ "$(jq -r '.shared_build.path' "$(record)")" = "$SHARED" ]; then
    pass "the record says shared build output was used, and its path"
else fail "record: [$(jq -c '.shared_build' "$(record)")]"; fi
if saw one "$LCI_ENV_SHARED_BUILD=$SHARED"; then pass "a unit is told the shared build directory"
else fail "the unit was not told the directory"; fi
run_ci "$WORK"
if has_line "$OUT" '^local-ci: shared build output: none used$' && [ "$(jq -c '.shared_build' "$(record)")" = '{"used":false,"path":null}' ]; then
    pass "a run without the flag says none was used, in the report and the record"
else fail "no shared build: [$OUT] [$(jq -c '.shared_build' "$(record)")]"; fi
run_ci "$WORK" --shared-build "$WORKDIR/no-such-dir"
if [ "$RC" -eq 2 ] && [ ! -e "$WORKDIR/no-such-dir" ]; then pass "a shared build directory that doesn't exist is refused, not made"
else fail "missing shared build directory: rc $RC"; fi
for name in LCI_SLOTS_DEFAULT LCI_WAIT_SECS_DEFAULT LCI_MIN_FREE_GB_DEFAULT; do
    DEFINED=$(cat "$RUNNER" "$SCRIPT_DIR"/local-ci/env.sh "$SCRIPT_DIR"/local-ci/tools.sh "$SCRIPT_DIR"/local-ci/slots.sh "$SCRIPT_DIR"/local-ci/tree.sh | grep -c "^$name=")
    if [ "$DEFINED" -eq 1 ] && grep -q "^$name=" "$SCRIPT_DIR/local-ci/slots.sh"; then pass "$name is defined once, in local-ci/slots.sh"
    else fail "$name is defined $DEFINED times"; fi
done
HELP=$("$RUNNER" --help)
if has_line "$HELP" "already running its limit of runs \\(default $LCI_WAIT_SECS_DEFAULT\\)" \
    && has_line "$HELP" "\\($LCI_MIN_FREE_GB_DEFAULT GB when it names none\\)"; then
    pass "--help states the default wait and the default threshold the library defines"
else fail "--help does not state the defaults $LCI_WAIT_SECS_DEFAULT and $LCI_MIN_FREE_GB_DEFAULT"; fi

echo "--- the record"
new_fixture record
unit_script "$WORK" ci/two.sh two 'exit 4'
q "$WORK" add -A; q "$WORK" commit -m "failing unit"; q "$WORK" push origin main
rm -rf "$STATE_DIR/records"
run_ci "$WORK"
COUNT=$(ls -A "$STATE_DIR/records" | wc -l | tr -d ' ')
REC=$(record)
if [ "$RC" -eq 1 ] && [ "$COUNT" = 1 ] && jq -e . "$REC" >/dev/null 2>&1; then pass "a run writes one JSON record under the state directory"
else fail "record: rc $RC, $COUNT files"; fi
if has_line "$OUT" "^local-ci: record $REC\$"; then pass "the report names the record"
else fail "the report does not name $REC"; fi
if [ "$(mode "$REC")" = "-rw-------" ] && [ "$(mode "$STATE_DIR/records")" = drwx------ ]; then
    pass "the record is mode 0600 in a directory of mode 0700"
else fail "record modes: $(mode "$REC") $(mode "$STATE_DIR/records")"; fi
HEAD_ID=$(git -C "$WORK" rev-parse HEAD)
if [ "$(jq -r '.commit' "$REC")" = "$HEAD_ID" ] && [ "$(jq -r '.default_commit' "$REC")" = "$(git -C "$BARE" rev-parse main)" ] \
    && [ "$(jq -r '.platform' "$REC")" = linux ] && [ "$(jq -r '.commit_pushed' "$REC")" = true ]; then
    pass "it holds the tested commit, the default branch's commit and the platform"
else fail "record commits: [$(jq -c '{commit, default_commit, platform}' "$REC")]"; fi
if [ "$(jq -c '[.units[] | [.id, .class, .outcome]]' "$REC")" = '[["one","neutral","passed"],["two","neutral","failed"]]' ] \
    && [ "$(jq -r '[.units[].duration_secs | type] | unique | join(",")' "$REC")" = number ] \
    && [ "$(jq -r '.units[1].reason' "$REC")" = "exit status 4" ]; then
    pass "it holds each unit's outcome and duration, and the reason for one that didn't pass"
else fail "record units: [$(jq -c '.units' "$REC")]"; fi
if [ "$(jq -r '.total_secs | type' "$REC")" = number ] && [ "$(jq -r '.exit_code' "$REC")" = 1 ] && [ "$(jq -r '.tools | type' "$REC")" = object ]; then
    pass "it holds the total time, the exit code and the tools found"
else fail "record totals: [$(jq -c '{total_secs, exit_code, tools}' "$REC")]"; fi
if ! grep -q 'UNIT-OUTPUT-MARKER' "$REC" && has_line "$ERR" 'UNIT-OUTPUT-MARKER two'; then
    pass "it holds none of what a unit printed"
else fail "the record holds unit output"; fi
if [ "$(jq -r '.env_names | index("CI") != null and index("HOME") != null' "$REC")" = true ] && ! grep -q "$RUNS" "$REC"; then
    pass "it holds the environment's variable names, not their values"
else fail "record env: [$(jq -c '.env_names' "$REC")]"; fi
if [ "$(jq -r '.merge_commit' "$REC")" = "$(sed -n 's/^local-ci: merge commit //p' <<<"$OUT")" ] \
    && [ "$(jq -r '.merge_commit | length' "$REC")" = 40 ]; then
    pass "it holds the merge commit, the third of its three commits"
else fail "record merge commit: [$(jq -c '.merge_commit' "$REC")]"; fi
if [ "$(jq -c '.selection' "$REC")" = '{"mode":"paths"}' ]; then pass "it says the units were selected by the change's paths"
else fail "record selection: [$(jq -c '.selection' "$REC")]"; fi
if [ "$(jq -r '.platform_override' "$REC")" = linux ] && [ "$(jq -r '.platform_uname' "$REC")" = "$(uname -s)" ]; then
    pass "it holds the platform override and what uname reports"
else fail "record platform: [$(jq -c '{platform, platform_override, platform_uname}' "$REC")]"; fi
if has_line "$OUT" "^local-ci: LOCAL_CI_PLATFORM is set, so the run answers for linux; this machine reports $(uname -s)\$"; then
    pass "the report says the platform was overridden, and the real one"
else fail "no report line for the platform override: [$OUT]"; fi
if [ "$(jq -c '[.units[].platform] | unique' "$REC")" = '["linux"]' ]; then pass "a unit with one leg has the platform it answers for in its record line, never null"
else fail "record unit platforms: [$(jq -c '[.units[].platform]' "$REC")]"; fi
run_ci "$WORK" --unit two --unit one
if [ "$(jq -c '.selection' "$(record)")" = '{"mode":"named","units":["two","one"]}' ]; then
    pass "a run of named units says so in its record, with the ids"
else fail "record selection for --unit: [$(jq -c '.selection' "$(record)")]"; fi
REAL_PLATFORM=linux
[ "$(uname -s)" = Darwin ] && REAL_PLATFORM=macos
OUT=$(cd "$WORK" && env -u LOCAL_CI_PLATFORM "$RUNNER" 2>/dev/null)
if [ "$(jq -r '.platform_override' "$(record)")" = null ] && [ "$(jq -r '.platform' "$(record)")" = "$REAL_PLATFORM" ] \
    && ! has_line "$OUT" 'LOCAL_CI_PLATFORM is set'; then
    pass "without the override the record holds none, and the report has no such line"
else fail "no override: [$(jq -c '{platform, platform_override}' "$(record)")]"; fi
push_map '.coverage[1] = {"id": "two", "run": ["ci/two.sh"], "class": "per-platform", "reason": "one leg each"}'
run_ci "$WORK"
REC=$(record)
if [ "$(jq -c '[.units[] | [.id, .platform, .outcome]]' "$REC")" = '[["one","linux","passed"],["two","linux","failed"],["two","macos","not-covered"]]' ]; then
    pass "a per-platform unit's record lines keep the map's id, with the leg in platform"
else fail "record legs: [$(jq -c '.units' "$REC")]"; fi
if has_line "$OUT" '^unit two@linux +per-platform +failed ' && has_line "$OUT" '^unit two@macos +per-platform +not-covered '; then
    pass "the report still shows each leg as id@platform"
else fail "report legs: [$OUT]"; fi
if has_line "$OUT" '^unit two@linux +per-platform +failed +[0-9]+s +exit status 4$'; then pass "a failed unit's line ends with its reason"
else fail "failed line: [$OUT]"; fi
COUNT_BEFORE=$(ls -A "$STATE_DIR/records" | wc -l | tr -d ' ')
run_ci "$WORK" --list
if [ "$RC" -eq 0 ] && [ "$(ls -A "$STATE_DIR/records" | wc -l | tr -d ' ')" = "$COUNT_BEFORE" ]; then pass "--list exits 0 and writes no record"
else fail "--list: rc $RC, or it wrote a record"; fi

echo "--- root, and directories of its own"
FRESH_CACHE="$WORKDIR/fresh-cache"
FRESH_STATE="$WORKDIR/fresh-state"
OUT=$(cd "$WORK" && XDG_CACHE_HOME="$FRESH_CACHE" XDG_STATE_HOME="$FRESH_STATE" LOCAL_CI_UID=0 "$RUNNER" 2>"$WORKDIR/stderr")
RC=$?
ERR=$(cat "$WORKDIR/stderr")
if [ "$RC" -ne 0 ] && has_line "$ERR" 'refusing to run as root'; then pass "started as root the runner exits nonzero, naming the refusal"
else fail "root: rc $RC [$ERR]"; fi
if [ ! -e "$FRESH_CACHE" ] && [ ! -e "$FRESH_STATE" ]; then pass "it refuses before any directory is made"
else fail "the root refusal made a directory"; fi
PRIVILEGE_WORD="su""do"
if ! grep -qw "$PRIVILEGE_WORD" "$RUNNER" "$SCRIPT_DIR"/local-ci/env.sh "$SCRIPT_DIR"/local-ci/tools.sh "$SCRIPT_DIR"/local-ci/slots.sh "$SCRIPT_DIR"/local-ci/tree.sh; then
    pass "no script of the runner calls for more privilege"
else fail "a runner script names $PRIVILEGE_WORD"; fi

OUT=$(cd "$WORK" && XDG_CACHE_HOME="$FRESH_CACHE" XDG_STATE_HOME="$FRESH_STATE" "$RUNNER" 2>"$WORKDIR/stderr")
RC=$?
OK=1
for d in "$FRESH_CACHE/shirabe/local-ci/runs" "$FRESH_STATE/shirabe/local-ci/slots" "$FRESH_STATE/shirabe/local-ci/records"; do
    [ "$(mode "$d")" = drwx------ ] || { OK=0; echo "  $d $(mode "$d")"; }
done
if [ "$RC" -eq 1 ] && [ "$OK" -eq 1 ]; then pass "the runs, slots and records directories are made mode 0700"
else fail "directory modes: rc $RC"; fi

OUT=$(cd "$WORK" && XDG_CACHE_HOME="$FRESH_CACHE" XDG_STATE_HOME="$FRESH_STATE" LOCAL_CI_UID=$(($(id -u) + 1)) "$RUNNER" 2>"$WORKDIR/stderr")
RC=$?
ERR=$(cat "$WORKDIR/stderr")
rm -rf "$RECORDS"
if [ "$RC" -eq 2 ] && has_line "$ERR" 'owned by another user' && ! ran one; then
    pass "a directory owned by another user is refused with exit 2, and no unit runs"
else fail "another user's directory: rc $RC [$ERR]"; fi

mkdir -p "$WORKDIR/link-target"
rm -rf "$FRESH_CACHE/shirabe/local-ci/runs"
ln -s "$WORKDIR/link-target" "$FRESH_CACHE/shirabe/local-ci/runs"
OUT=$(cd "$WORK" && XDG_CACHE_HOME="$FRESH_CACHE" XDG_STATE_HOME="$FRESH_STATE" "$RUNNER" 2>"$WORKDIR/stderr")
RC=$?
ERR=$(cat "$WORKDIR/stderr")
if [ "$RC" -eq 2 ] && has_line "$ERR" 'is a symbolic link' && [ -z "$(ls -A "$WORKDIR/link-target")" ] && ! ran one; then
    pass "a runs directory reached through a symbolic link is refused, and nothing is made behind the link"
else fail "linked runs directory: rc $RC [$ERR]"; fi
if ! grep -q '/tmp' "$RUNNER" "$SCRIPT_DIR"/local-ci/slots.sh "$SCRIPT_DIR"/local-ci/env.sh; then
    pass "the runner names no shared temporary directory to use instead"
else fail "a runner script mentions /tmp"; fi

echo "--- what an earlier run left"
mkdir -p "$RUNS/run.dead" "$RUNS/run.unmarked" "$RUNS/kept"
printf '%s\n%s\n' 999999999 "Thu Jan  1 00:00:00 1970" > "$RUNS/run.dead/.local-ci-run"
: > "$RUNS/run.dead/tree"
: > "$RUNS/run.unmarked/file"
printf '%s\n%s\n' 999999999 "Thu Jan  1 00:00:00 1970" > "$RUNS/kept/.local-ci-run"
run_ci "$WORK" --list
if [ "$RC" -eq 0 ] && [ ! -e "$RUNS/run.dead" ]; then pass "a dead run's marked directory is removed at the next start"
else fail "stale run: rc $RC, [$(ls -A "$RUNS")]"; fi
if [ -f "$RUNS/run.unmarked/file" ] && [ -d "$RUNS/kept" ]; then
    pass "a directory with no marker, or not named as a run, is left untouched"
else fail "cleanup removed a directory it does not own: [$(ls -A "$RUNS")]"; fi
rm -rf "$RUNS/run.unmarked" "$RUNS/kept"

echo "--- hooks and templates"
new_fixture hooks
TEMPLATE="$WORKDIR/template"
mkdir -p "$TEMPLATE/hooks" "$WORKDIR/global-hooks"
for h in "$TEMPLATE/hooks/post-checkout" "$WORKDIR/global-hooks/post-checkout" "$WORK/.git/hooks/post-checkout"; do
    cat > "$h" <<EOF
#!/bin/sh
echo hook >> "$WORKDIR/hook.ran"
EOF
    chmod +x "$h"
done
cat > "$WORKDIR/gitconfig" <<EOF
[init]
	templateDir = $TEMPLATE
[core]
	hooksPath = $WORKDIR/global-hooks
EOF
rm -f "$WORKDIR/hook.ran"
OUT=$(cd "$WORK" && GIT_CONFIG_GLOBAL="$WORKDIR/gitconfig" GIT_TEMPLATE_DIR="$TEMPLATE" "$RUNNER" 2>"$WORKDIR/stderr")
RC=$?
if [ "$RC" -eq 0 ] && [ ! -e "$WORKDIR/hook.ran" ]; then
    pass "a post-checkout hook from the source, a template or the user's configuration has no effect on the clone"
else fail "hooks: rc $RC, hook ran [$(cat "$WORKDIR/hook.ran" 2>/dev/null)] [$(cat "$WORKDIR/stderr")]"; fi
mkdir -p "$WORKDIR/sub" && git init -q -b main "$WORKDIR/sub" && echo s > "$WORKDIR/sub/f" && q "$WORKDIR/sub" add -A && q "$WORKDIR/sub" commit -m sub
git -C "$WORK" -c protocol.file.allow=always submodule add -q "$WORKDIR/sub" vendor/sub >/dev/null 2>&1
unit_script "$WORK" ci/one.sh one 'ls vendor/sub > "$d/submodule" 2>&1'
q "$WORK" add -A; q "$WORK" commit -m "submodule"; q "$WORK" push origin main
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 0 ] && [ ! -s "$RECORDS/one/submodule" ]; then pass "the clone is made without submodules"
else fail "submodule: rc $RC [$(cat "$RECORDS/one/submodule" 2>/dev/null)] [$ERR]"; fi

echo "--- a read of a unit's fields that fails"
# The runner reads each unit's fields with jq. A jq on the search path that
# fails the calls a case names stands in for a read that fails for any
# reason: a full disk, a killed process. Whatever field the failed read
# held, the unit is not run with the field missing, and the run is not a pass.
JQ_REAL=$(command -v jq)
FAULTY="$WORKDIR/faulty-bin"
mkdir -p "$FAULTY"
cat > "$FAULTY/jq" <<EOF
#!/bin/sh
# jq, but for a call with an argument equal to FAULTY_JQ_EXACT or holding
# FAULTY_JQ_HOLDS, which fails. With FAULTY_JQ_AFTER=<n> the first n such
# calls of a run are let through and the later ones fail.
hit() {
    [ -n "\${FAULTY_JQ_AFTER:-}" ] || exit 5
    n=\$(cat "$FAULTY/count" 2>/dev/null || echo 0)
    n=\$((n + 1))
    echo "\$n" > "$FAULTY/count"
    [ "\$n" -le "\$FAULTY_JQ_AFTER" ] || exit 5
}
for a in "\$@"; do
    if [ -n "\${FAULTY_JQ_EXACT:-}" ] && [ "\$a" = "\$FAULTY_JQ_EXACT" ]; then hit; break; fi
    if [ -n "\${FAULTY_JQ_HOLDS:-}" ]; then
        case "\$a" in *"\$FAULTY_JQ_HOLDS"*) hit; break ;; esac
    fi
done
exec "$JQ_REAL" "\$@"
EOF
chmod +x "$FAULTY/jq"
# faulty_run <checkout> <search path after the faulty jq>: a run whose jq
# fails as FAULTY_JQ_EXACT and FAULTY_JQ_HOLDS say.
faulty_run() {
    rm -f "$FAULTY/count"
    RUN_PATH="$FAULTY:$2"
    run_ci "$1"
    RUN_PATH=""
}

# A unit that fails under the variable its env declares.
new_fixture readenv '.coverage[0].env = {"MUST_FAIL": "yes"}'
# shellcheck disable=SC2016 # the unit's own variable, expanded when it runs
unit_script "$WORK" ci/one.sh one '[ "${MUST_FAIL:-}" != yes ] || exit 1'
q "$WORK" add -A; q "$WORK" commit -m "a unit that fails under its env"; q "$WORK" push origin main
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 1 ] && has_line "$OUT" '^unit one +neutral +failed'; then pass "the fixture's unit fails under the env it declares"
else fail "the env fixture does not fail as built: rc $RC [$OUT] [$ERR]"; fi
# shellcheck disable=SC2016 # a fragment of a jq program, not a shell variable
FAULTY_JQ_HOLDS='.[$i].env' faulty_run "$WORK" "$PATH"
if [ "$RC" -ne 0 ] && ! has_line "$OUT" '^unit one +neutral +passed'; then
    pass "a failed read of a unit's env does not let a unit that fails under it pass"
else fail "with the read of its env failing, a unit that fails under that env passed: rc $RC [$OUT] [$ERR]"; fi

# A unit pinned at a version that is not installed.
new_fixture readtools "$PINNED"
pintool 1.2.4
# shellcheck disable=SC2016 # a fragment of a jq program, not a shell variable
FAULTY_JQ_HOLDS='.[$i].tools[]' faulty_run "$WORK" "$TOOLBIN:$STUBS:$ORIGINAL_PATH"
pintool 1.2.3
if [ "$RC" -ne 0 ] && ! ran one && ! has_line "$OUT" '^unit one +neutral +passed'; then
    pass "a failed read of a unit's tools does not start a unit whose pinned version is not installed"
else fail "with the read of its tools failing, a unit pinned at a version not installed ran: rc $RC [$OUT] [$ERR]"; fi

# A container unit, with no runtime on the search path.
new_fixture readcontainer ".coverage[0].container = \"$IMAGE\""
# shellcheck disable=SC2016 # a fragment of a jq program, not a shell variable
FAULTY_JQ_HOLDS='.[$i].container' faulty_run "$WORK" "$BARE_BIN"
if [ "$RC" -ne 0 ] && ! ran one; then
    pass "a failed read of a unit's container does not start the unit on the host"
else fail "with the read of its container failing, a container unit ran on the host: rc $RC [$OUT] [$ERR]"; fi

# A unit whose env sets a name the runner keeps for itself. The map is
# refused; a failed read of that env must not let the name through.
new_fixture readreserved '.coverage[0].env = {"ENV": "/dev/null"}'
run_ci "$WORK"
if [ "$RC" -eq 2 ] && ! ran one && has_line "$ERR" 'the env of unit one sets ENV'; then
    pass "the fixture's unit sets a reserved name and the map is refused"
else fail "the reserved-name fixture is not refused as built: rc $RC [$OUT] [$ERR]"; fi
# The second read of an object named .env in a run is this unit's (the first
# is local_ci.env).
rm -rf "$RECORDS"
FAULTY_JQ_EXACT='.env' FAULTY_JQ_AFTER=1 faulty_run "$WORK" "$PATH"
if [ "$RC" -ne 0 ] && ! ran one; then
    pass "a failed read of a unit's env does not let a reserved name it sets through"
else fail "with the read of its env failing, a unit that sets a reserved name ran: rc $RC [$OUT] [$ERR]"; fi
rm -rf "$RECORDS"
# shellcheck disable=SC2016 # a fragment of a jq program, not a shell variable
FAULTY_JQ_HOLDS='$unit_envs[$n]' faulty_run "$WORK" "$PATH"
if [ "$RC" -ne 0 ] && ! ran one; then
    pass "and neither does a failed read of the units that declare an env"
else fail "with the read of the units' env failing, a unit that sets a reserved name ran: rc $RC [$OUT] [$ERR]"; fi

# A failing neutral unit, on a platform a linux-bound unit is not covered on.
new_fixture readclass
unit_script "$WORK" ci/one.sh one 'exit 1'
q "$WORK" add -A; q "$WORK" commit -m "a failing unit"; q "$WORK" push origin main
rm -rf "$RECORDS"
# shellcheck disable=SC2016 # a fragment of a jq program, not a shell variable
FAULTY_JQ_HOLDS='.[$i].class' LOCAL_CI_PLATFORM=macos faulty_run "$WORK" "$PATH"
if [ "$RC" -ne 0 ] && ! has_line "$OUT" ' not-covered '; then
    pass "a failed read of a unit's class does not turn a failing neutral unit into one that is not covered"
else fail "with the read of its class failing, a failing neutral unit was reported as not covered: rc $RC [$OUT] [$ERR]"; fi

# The count of the selected units.
rm -rf "$RECORDS"
FAULTY_JQ_EXACT=length faulty_run "$WORK" "$PATH"
if [ "$RC" -ne 0 ]; then pass "a failed read of the count of selected units does not exit 0"
else fail "with the read of the count failing, the run exited 0 having run no unit: [$OUT] [$ERR]"; fi
if ! has_line "$OUT" ' passed, 0 failed'; then pass "and it reports no result for units it did not take"
else fail "the run with no count reported a result: [$OUT]"; fi

# A temporary directory nothing can be written to. Before 5.1 bash writes a
# here-string to a file, and a read made through one fails when the file
# can't be made. Which directory that is depends on the bash: 3.2 takes no
# notice of TMPDIR and tries /tmp, /var/tmp, /usr/tmp and then the current
# directory, so there this case runs as any other, as it does from 5.1 on,
# and it is the bashes between that it stops. What 3.2 does when none of its
# directories can be written was checked by hand in a container: once the
# runner has left the checkout for /, each read of the next unit failed
# apart, and under LOCAL_CI_PLATFORM=macos a failing neutral unit was listed
# as not covered and the run exited 0. The one checked read needs no file.
FULL_TMP="$WORKDIR/full-tmp"
mkdir -p "$FULL_TMP"
chmod 0555 "$FULL_TMP"
rm -rf "$RECORDS"
TMPDIR="$FULL_TMP" run_ci "$WORK"
chmod 0755 "$FULL_TMP"
if [ "$RC" -ne 0 ] && ! has_line "$OUT" '^unit one +neutral +passed' && ! has_line "$OUT" ' not-covered '; then
    pass "with a temporary directory that can't be written to, a failing unit is not a pass"
else fail "an unwritable TMPDIR turned a failing unit into a pass: rc $RC [$OUT] [$ERR]"; fi

echo "--- a tool only the tested commit adds"
# The directory of the added tool also holds a program named git. An unchanged
# unit's search path is built from the default branch's tools, so that
# directory is not on it and the unit finds the system's git, as it did before
# the commit.
ADDED="$WORKDIR/added-tool"
mkdir -p "$ADDED"
printf '#!/bin/sh\necho "newtool 1.0.0"\n' > "$ADDED/newtool"
printf '#!/bin/sh\nexit 0\n' > "$ADDED/git"
chmod +x "$ADDED/newtool" "$ADDED/git"
new_fixture addedtool
# shellcheck disable=SC2016 # the unit's own command substitution
unit_script "$WORK" ci/one.sh one 'case "$(command -v git)" in '"$ADDED"'/*) exit 0 ;; esac; exit 1'
q "$WORK" add -A; q "$WORK" commit -m "a unit that passes only under another git"; q "$WORK" push origin main
q "$WORK" checkout -b feature
write_map "$WORK" '.tools = {"newtool": {"version": "1.0.0", "probe": ["newtool", "--version"]}}
    | .coverage += [{"id": "three", "run": ["ci/two.sh", "three"], "class": "neutral", "reason": "reads text", "tools": ["newtool"]}]'
q "$WORK" add -A; q "$WORK" commit -m "add a tool"; q "$WORK" push -u origin feature
rm -rf "$RECORDS"
RUN_PATH="$PATH:$ADDED"
run_ci "$WORK"
RUN_PATH=""
if [ "$RC" -ne 0 ] && ! has_line "$OUT" '^unit one +neutral +passed'; then
    pass "a tool the tested commit adds does not turn an unchanged failing unit into a pass"
else fail "an unchanged unit passed under the directory of a tool only the commit adds: rc $RC [$OUT] [$ERR]"; fi
if [ -f "$RECORDS/one/env" ] && ! grep -q "^PATH=.*$ADDED" "$RECORDS/one/env"; then
    pass "the unchanged unit's search path does not hold the added tool's directory"
else fail "the unchanged unit's PATH: [$(sed -n 's/^PATH=//p' "$RECORDS/one/env" 2>/dev/null)]"; fi
q "$WORK" checkout main

echo "--- a commit that adds a checksum to a tool"
new_fixture sha "$PINNED"
q "$WORK" checkout -b feature
write_map "$WORK" "$PINNED | .tools.pintool.sha256 = \"$(printf '%064d' 0 | tr 0 b)\""
q "$WORK" add -A; q "$WORK" commit -m "a checksum"; q "$WORK" push -u origin feature
rm -rf "$RECORDS"
pintool 1.2.3
RUN_PATH="$TOOLBIN:$STUBS:$ORIGINAL_PATH"
run_ci "$WORK"
RUN_PATH=""
if [ "$RC" -eq 16 ] && ! ran one \
    && has_line "$OUT" '^unit one +neutral +not-run +0s +definition changed by the tested commit: tool_pins: .*sha256'; then
    pass "a tool's sha256 is compared: the unit that names the tool is reported as changed"
else fail "a commit that adds a sha256 to a tool changed nothing: rc $RC [$OUT] [$ERR]"; fi
q "$WORK" checkout main

echo
echo "local-ci-host_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
