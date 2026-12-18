#!/usr/bin/env bash
# local-ci-setup_test.sh -- does scripts/local-ci.sh run a unit's setup before
# the unit?
#
# Each case runs the runner against fixture repositories and never the
# network (a local bare repository stands in for GitHub, as in
# scripts/local-ci_test.sh):
#
#   - a unit whose check fails without its setup passes with it; the setup
#     runs in the unit's own clone, under the unit's environment, in the map's
#     order, and nothing it left reaches the next unit
#   - a setup command that fails, or names no script of the tree, leaves the
#     unit not run, with the command named, and the run exits 13
#   - a commit that changes a unit's setup changes the unit
#   - a setup that is not a call of a script of the tree, and the map-wide
#     local_ci.setup, are refused
#
# Usage: local-ci-setup_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/suite-skip.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
RUNNER="$SCRIPT_DIR/local-ci.sh"

for tool in git jq awk sed; do
    command -v "$tool" >/dev/null 2>&1 || { echo "local-ci-setup_test: $tool is not on PATH" >&2; exit 2; }
done

# The runner refuses to run as root, so as root there is nothing here to run.
if [ "$(id -u)" = 0 ]; then
    suite_skip "local-ci-setup_test.sh runs the runner, which refuses to run as root"
fi

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/local-ci-setup-test.XXXXXX") || exit 2
WORKDIR=$(CDPATH='' cd "$WORKDIR" && pwd -P) || exit 2
trap 'rm -rf "$WORKDIR"' EXIT

# Nothing of the caller's git or home reaches a case, and no token variable.
unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export HOME="$WORKDIR/home"
export XDG_CACHE_HOME="$WORKDIR/cache"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
mkdir -p "$HOME"
# The fixtures hold no hosted workflow, so the drift check a run makes is
# answered by a stand-in that agrees.
DRIFT_STUB="$WORKDIR/drift-agrees"
printf '#!/bin/sh\nexit 0\n' > "$DRIFT_STUB"
chmod +x "$DRIFT_STUB"
export LOCAL_CI_DRIFT_CHECK="$DRIFT_STUB"
export LOCAL_CI_PLATFORM=linux
RECORDS="$WORKDIR/records"
MAP=.claude/shirabe-extensions/verification-map.json

q() {
    local dir=$1
    shift
    git -C "$dir" "$@" >/dev/null 2>&1 || { echo "local-ci-setup_test: setup failed in $dir: git $*" >&2; exit 2; }
}

# script <checkout> <path> <body>: an executable script of the fixture. The
# body is bash; $RECORDS is written into it as an absolute path, so a case
# reads what the script did without anything passing through the runner.
script() {
    mkdir -p "$1/$(dirname "$2")"
    {
        printf '#!/usr/bin/env bash\n'
        printf 'RECORDS=%s\n' "$RECORDS"
        # shellcheck disable=SC2016 # the script's own variable
        printf 'mkdir -p "$RECORDS"\n'
        printf '%s\n' "$3"
    } > "$1/$2"
    chmod +x "$1/$2"
}

# write_map <checkout> <coverage json>
write_map() {
    mkdir -p "$1/$(dirname "$MAP")"
    jq -n --argjson coverage "$2" '{
        schema: "shirabe-verification-map/v1",
        commands: {"noop": {"run": ["true"]}},
        entries: [],
        default: ["noop"],
        coverage: $coverage,
        local_ci: {repository: "acme/widget"}
    }' > "$1/$MAP"
}

# new_fixture <name> <coverage json>: a hub repository whose main holds the
# map and the scripts below, and a clone of it. Sets WORK and BARE.
#   ci/prepare.sh <word>...  appends its words to built/marker in the tree, and
#                            records its directory and the variable STAGE
#   ci/check.sh <name>       passes when built/marker is there, and records
#                            what the marker holds
#   ci/broken.sh             exits 3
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
    write_map "$WORK" "$2"
    # shellcheck disable=SC2016 # the scripts' own variables
    script "$WORK" ci/prepare.sh 'mkdir -p built
printf "%s\n" "$*" >> built/marker
pwd -P >> "$RECORDS/prepare-pwd"
printf "%s\n" "${STAGE-unset}" >> "$RECORDS/prepare-stage"
printf "%s\n" "$*" >> "$RECORDS/prepare-args"'
    # shellcheck disable=SC2016
    script "$WORK" ci/check.sh 'pwd -P >> "$RECORDS/check-pwd"
if [ -f built/marker ]; then
    cat built/marker > "$RECORDS/check-marker-${1:-plain}"
    exit 0
fi
echo "no built/marker: the setup did not run here"
: > "$RECORDS/check-unprepared-${1:-plain}"
exit 1'
    script "$WORK" ci/broken.sh 'echo "the setup broke"
exit 3'
    q "$WORK" add -A
    q "$WORK" commit -m "base"
    q "$WORK" remote add origin "$BARE"
    q "$WORK" push -u origin main
}

run_ci() {
    local dir=$1
    shift
    OUT=$(cd "$dir" && "$RUNNER" "$@" 2>"$WORKDIR/stderr")
    RC=$?
    ERR=$(cat "$WORKDIR/stderr")
}
has_line() { grep -Eq -- "$2" <<<"$1"; }

echo "--- a unit's setup"
new_fixture setup '[
  {"id": "bare", "run": ["ci/check.sh", "bare"], "class": "neutral", "reason": "reads the tree"},
  {"id": "prepared", "run": ["ci/check.sh", "prepared"], "class": "neutral", "reason": "reads the tree",
   "env": {"STAGE": "unit"},
   "setup": [["ci/prepare.sh", "first", "two words"], ["ci/prepare.sh", "second"]]},
  {"id": "after", "run": ["ci/check.sh", "after"], "class": "neutral", "reason": "reads the tree"}
]'
run_ci "$WORK"
if [ "$RC" -eq 1 ] && has_line "$OUT" '^unit bare +neutral +failed +[0-9]+s +exit status 1$'; then
    pass "a unit whose check needs a setup fails without one"
else fail "the unit without setup: rc $RC [$OUT] [$ERR]"; fi
if has_line "$OUT" '^unit prepared +neutral +passed +[0-9]+s$'; then
    pass "the same check passes in the unit that declares the setup"
else fail "the unit with setup: rc $RC [$OUT] [$ERR]"; fi
if [ "$(cat "$RECORDS/check-marker-prepared" 2>/dev/null)" = "first two words"$'\n'"second" ]; then
    pass "the setup commands ran before the unit, in the map's order, each with its own arguments"
else fail "what the setup left: [$(cat "$RECORDS/check-marker-prepared" 2>/dev/null)]"; fi
if [ "$(sort -u "$RECORDS/prepare-stage" 2>/dev/null)" = unit ]; then
    pass "a setup command runs under its unit's environment"
else fail "the setup's STAGE: [$(cat "$RECORDS/prepare-stage" 2>/dev/null)]"; fi
SETUP_PWD=$(sort -u "$RECORDS/prepare-pwd" 2>/dev/null)
case "$SETUP_PWD" in
    "$XDG_CACHE_HOME"/shirabe/local-ci/runs/*/unit/tree) pass "a setup command runs from the unit's own clone" ;;
    *) fail "the setup ran from: [$SETUP_PWD]" ;;
esac
if has_line "$OUT" '^unit after +neutral +failed ' && [ -f "$RECORDS/check-unprepared-after" ]; then
    pass "what a unit's setup left does not reach the next unit"
else fail "the unit after the prepared one: [$OUT]"; fi

echo "--- a setup that fails"
new_fixture setupfails '[
  {"id": "prepared", "run": ["ci/check.sh", "prepared"], "class": "neutral", "reason": "reads the tree",
   "setup": [["ci/prepare.sh", "first"], ["ci/broken.sh", "--now"], ["ci/prepare.sh", "never"]]}
]'
run_ci "$WORK"
if [ "$RC" -eq 13 ] \
    && has_line "$OUT" '^unit prepared +neutral +not-run +0s +its setup failed, so the unit was not started: ci/broken.sh --now \(exit status 3\)$'; then
    pass "a failed setup leaves the unit not run, naming the command, and the run exits 13"
else fail "a failed setup: rc $RC [$OUT] [$ERR]"; fi
if [ ! -f "$RECORDS/check-pwd" ] && [ "$(cat "$RECORDS/prepare-args" 2>/dev/null)" = first ]; then
    pass "after a failed setup neither the unit nor a later setup command is started"
else fail "after a failed setup: check ran [$(cat "$RECORDS/check-pwd" 2>/dev/null)], setup args [$(cat "$RECORDS/prepare-args" 2>/dev/null)]"; fi
case "$ERR" in
    *"the setup broke"*) pass "a failed setup's output is shown" ;;
    *) fail "the failed setup's output is missing from stderr: [$ERR]" ;;
esac
new_fixture setupmissing '[
  {"id": "prepared", "run": ["ci/check.sh"], "class": "neutral", "reason": "reads the tree",
   "setup": [["ci/absent.sh"]]}
]'
run_ci "$WORK"
if [ "$RC" -eq 13 ] && has_line "$OUT" '^unit prepared +neutral +not-run +0s +its setup could not start: ci/absent.sh is not an executable script'; then
    pass "a setup command that names no script of the tree leaves the unit not run"
else fail "a missing setup script: rc $RC [$OUT] [$ERR]"; fi

echo "--- a commit that changes a unit's setup"
new_fixture setupchanged '[
  {"id": "prepared", "run": ["ci/check.sh"], "class": "neutral", "reason": "reads the tree",
   "setup": [["ci/prepare.sh", "first"]]}
]'
q "$WORK" checkout -b topic
write_map "$WORK" '[
  {"id": "prepared", "run": ["ci/check.sh"], "class": "neutral", "reason": "reads the tree",
   "setup": [["ci/prepare.sh", "other"]]}
]'
q "$WORK" add -A
q "$WORK" commit -m "another setup"
q "$WORK" push -u origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 16 ] && [ ! -f "$RECORDS/check-pwd" ] \
    && has_line "$OUT" '^unit prepared +neutral +not-run +0s +definition changed by the tested commit: setup: '; then
    pass "a commit that changes a unit's setup changes the unit, which is not run"
else fail "a changed setup: rc $RC [$OUT] [$ERR]"; fi

echo "--- what the map's validation refuses"
# refused <name> <coverage json> <text> [<jq edit of the map>]
refused() {
    new_fixture "$1" '[{"id": "one", "run": ["ci/check.sh"], "class": "neutral", "reason": "reads text"}]'
    write_map "$WORK" "$2"
    if [ -n "${4:-}" ]; then
        jq "$4" "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
    fi
    q "$WORK" add -A
    q "$WORK" commit -m "a map the runner refuses"
    q "$WORK" push origin main
    rm -rf "$RECORDS"
    run_ci "$WORK"
    case "$RC:$ERR" in
        2:*"$3"*) pass "$1: refused, saying: $3" ;;
        *) fail "$1: rc $RC [$ERR]" ;;
    esac
}
refused setup-not-a-script \
    '[{"id": "one", "run": ["ci/check.sh"], "setup": [["make", "all"]]}]' \
    "unit one: setup is not an array of argument arrays, each a script of the repository"
refused setup-outside-the-tree \
    '[{"id": "one", "run": ["ci/check.sh"], "setup": [["../elsewhere/install.sh"]]}]' \
    "unit one: setup is not an array of argument arrays, each a script of the repository"
refused local-ci-setup '[{"id": "one", "run": ["ci/check.sh"]}]' \
    "local_ci.setup is not read: a unit declares its own setup" \
    '.local_ci.setup = [["ci/prepare.sh"]]'

echo
echo "local-ci-setup_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
