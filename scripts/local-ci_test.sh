#!/usr/bin/env bash
# local-ci_test.sh -- does scripts/local-ci.sh test a pushed commit on a clean
# merged copy, select the declared units, and report each one's outcome?
#
# Every case runs the runner against fixture repositories and never the
# network. A local bare repository stands in for GitHub: the runner builds the
# default branch's URL from LOCAL_CI_GITHUB_URL and the map's
# local_ci.repository, so pointing the first at a directory makes
# <directory>/acme/widget.git the repository it fetches. A working clone of it
# is the invoking checkout. Unit scripts are committed in the fixture and
# write what they saw (their arguments, their own path, their directory, the
# commit they ran on) under a records directory whose absolute path is written
# into them, so a case reads what a unit did without anything passing through
# the runner's environment.
#
# The one case that isn't here is the real run against GitHub, which needs
# the network and a pushed commit.
#
# Usage: local-ci_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/suite-skip.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
RUNNER="$SCRIPT_DIR/local-ci.sh"

for tool in git jq awk sed; do
    command -v "$tool" >/dev/null 2>&1 || { echo "local-ci_test: $tool is not on PATH" >&2; exit 2; }
done

# The runner refuses to run as root, so as root there is nothing here to
# run: a rootless container's root, say. The suite then reports that and
# passes; every other host runs it in full.
if [ "$(id -u)" = 0 ]; then
    suite_skip "local-ci_test.sh runs the runner, which refuses to run as root"
fi

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/local-ci-test.XXXXXX") || exit 2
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
# Most fixtures here hold no hosted workflow, so the drift check a run makes
# is answered by a stand-in that agrees. The cases about the drift check
# itself take the stand-in away and run the real one.
DRIFT_STUB="$WORKDIR/drift-agrees"
printf '#!/bin/sh\nexit 0\n' > "$DRIFT_STUB"
chmod +x "$DRIFT_STUB"
export LOCAL_CI_DRIFT_CHECK="$DRIFT_STUB"

HUB="$WORKDIR/hub"
export LOCAL_CI_GITHUB_URL="$HUB"
export LOCAL_CI_PLATFORM=linux
RECORDS="$WORKDIR/records"
MAP=.claude/shirabe-extensions/verification-map.json

# q <dir> <git arguments>: git there, quietly; a failure fails the suite's
# setup loudly instead of leaving a case to pass on a broken fixture.
q() {
    local dir=$1
    shift
    git -C "$dir" "$@" >/dev/null 2>&1 || { echo "local-ci_test: setup failed in $dir: git $*" >&2; exit 2; }
}

# unit_script <checkout> <path> <name> <exit status>: a unit that records
# what it saw under $RECORDS/<name> and exits with that status.
unit_script() {
    mkdir -p "$1/$(dirname "$2")"
    cat > "$1/$2" <<EOF
#!/usr/bin/env bash
d="$RECORDS/$3"
mkdir -p "\$d"
printf '%s\n' "\$#" > "\$d/argc"
: > "\$d/argv"
for a in "\$@"; do printf '[%s]\n' "\$a" >> "\$d/argv"; done
printf '%s\n' "\$0" > "\$d/self"
pwd -P > "\$d/pwd"
git rev-parse HEAD > "\$d/head" 2>/dev/null
git rev-parse HEAD^1 > "\$d/parent1" 2>/dev/null
git rev-parse HEAD^2 > "\$d/parent2" 2>/dev/null
echo "unit $3 ran"
exit $4
EOF
    chmod +x "$1/$2"
}

# write_map <checkout> <coverage json>: a map the supervisor's schema accepts,
# with the coverage section given and local_ci.repository naming the hub.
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
# map and two passing unit scripts, and a clone of it at $WORKDIR/<name>. Sets
# WORK to the clone and BARE to the hub repository.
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
    unit_script "$WORK" ci/one.sh one 0
    unit_script "$WORK" ci/two.sh two 0
    mkdir -p "$WORK/src" "$WORK/docs"
    echo base > "$WORK/src/code.txt"
    echo base > "$WORK/docs/guide.txt"
    q "$WORK" add -A
    q "$WORK" commit -m "base"
    q "$WORK" remote add origin "$BARE"
    q "$WORK" push -u origin main
}

# commit_all <checkout> <message>
commit_all() {
    q "$1" add -A
    q "$1" commit -m "$2"
}

# run_ci <checkout> [arguments]: runs the runner there, leaving OUT (stdout),
# ERR (stderr) and RC.
run_ci() {
    local dir=$1
    shift
    OUT=$(cd "$dir" && "$RUNNER" "$@" 2>"$WORKDIR/stderr")
    RC=$?
    ERR=$(cat "$WORKDIR/stderr")
}

# has_line <text> <extended regex>: 0 when a line of the text matches.
has_line() { grep -Eq -- "$2" <<<"$1"; }
# count_lines <text> <extended regex>
count_lines() { grep -Ec -- "$2" <<<"$1"; }
# ran <name>: 0 when the unit of that name left a record.
ran() { [ -f "$RECORDS/$1/argc" ]; }

TWO_UNITS='[
  {"id": "one", "run": ["ci/one.sh"], "class": "neutral", "reason": "reads text"},
  {"id": "two", "run": ["ci/two.sh", "--flag", "two words"], "class": "linux-bound"}
]'

echo "--- two passing units, no session and no token"
new_fixture basic "$TWO_UNITS"
run_ci "$WORK"
if [ "$RC" -eq 0 ]; then pass "a run of two passing units exits 0"
else fail "two passing units: rc $RC, stderr [$ERR]"; fi
if has_line "$OUT" '^unit one +neutral +passed +[0-9]+s$' && has_line "$OUT" '^unit two +linux-bound +passed +[0-9]+s$'; then
    pass "each unit has a line with its id, class, outcome passed and duration"
else fail "unit lines: [$OUT]"; fi
if [ "$(count_lines "$OUT" '^unit ')" -eq 2 ]; then pass "the report has one line per unit"
else fail "expected two unit lines: [$OUT]"; fi
if [ "$(tail -n 1 <<<"$OUT" | grep -Ec '^local-ci: total wall time [0-9]+s$')" -eq 1 ]; then
    pass "the report ends with the total wall time"
else fail "last line: [$(tail -n 1 <<<"$OUT")]"; fi
HEAD_ID=$(git -C "$WORK" rev-parse HEAD)
MAIN_ID=$(git -C "$BARE" rev-parse main)
if has_line "$OUT" "^local-ci: commit $HEAD_ID \\(the pushed head of origin/main\\)$"; then
    pass "the report prints the tested commit id and that it is the pushed head"
else fail "commit line: [$OUT]"; fi
if has_line "$OUT" "^local-ci: default branch main at $MAIN_ID, fetched from $BARE$"; then
    pass "the report prints the default branch's commit id and where it was fetched"
else fail "default branch line: [$OUT]"; fi
if has_line "$OUT" '^local-ci: platform linux$'; then pass "the report prints the platform"
else fail "platform line: [$OUT]"; fi
if [ -z "$(ls -A "$XDG_CACHE_HOME/shirabe/local-ci/runs" 2>/dev/null)" ]; then
    pass "the throwaway directory is removed when the run ends"
else fail "the run left $(ls -A "$XDG_CACHE_HOME/shirabe/local-ci/runs")"; fi

echo "--- the argument array, and where a unit runs"
if [ "$(cat "$RECORDS/two/argc")" = 2 ] && [ "$(cat "$RECORDS/two/argv")" = "[--flag]"$'\n'"[two words]" ]; then
    pass "a unit gets exactly its run array's arguments, an argument with a space whole"
else fail "unit two saw argc [$(cat "$RECORDS/two/argc")] argv [$(cat "$RECORDS/two/argv")]"; fi
if [ "$(cat "$RECORDS/two/self")" = ci/two.sh ] && [ "$(cat "$RECORDS/one/self")" = ci/one.sh ]; then
    pass "a unit is started by the path its run array names"
else fail "unit paths: [$(cat "$RECORDS/one/self")] [$(cat "$RECORDS/two/self")]"; fi
if [ "$(cat "$RECORDS/one/argc")" = 0 ]; then pass "a unit with no arguments gets none"
else fail "unit one saw $(cat "$RECORDS/one/argc") arguments"; fi
UNIT_PWD=$(cat "$RECORDS/one/pwd")
case "$UNIT_PWD" in
    "$WORK"|"$WORK"/*) fail "the unit ran inside the invoking checkout: $UNIT_PWD" ;;
    "$XDG_CACHE_HOME"/shirabe/local-ci/runs/*/tree) pass "a unit runs from the throwaway copy, not the invoking checkout" ;;
    *) fail "the unit ran from an unexpected directory: $UNIT_PWD" ;;
esac
# Here the tested commit is the default branch's head, so the commit the unit
# ran on has that one parent; the two-parent merge is a later case.
# (git commit-tree drops a parent given twice, and both would be that head.)
if [ "$(cat "$RECORDS/one/parent1")" = "$MAIN_ID" ] && [ "$(cat "$RECORDS/one/head")" != "$HEAD_ID" ]; then
    pass "a unit runs on a commit the runner made on top of the default branch's head"
else fail "tested commit: head [$(cat "$RECORDS/one/head")] parent [$(cat "$RECORDS/one/parent1")]"; fi

echo "--- a failing unit"
new_fixture failing "$TWO_UNITS"
unit_script "$WORK" ci/two.sh two 1
commit_all "$WORK" "break two"
q "$WORK" push origin main
run_ci "$WORK"
if [ "$RC" -eq 1 ]; then pass "a failing unit makes the run exit 1"
else fail "failing unit: rc $RC, stderr [$ERR]"; fi
if has_line "$OUT" '^unit two +linux-bound +failed +[0-9]+s +exit status 1$' \
    && has_line "$OUT" '^unit one +neutral +passed ' \
    && [ "$(count_lines "$OUT" ' failed ')" -eq 1 ]; then
    pass "failed is on the failing unit's line only"
else fail "unit lines: [$OUT]"; fi
case "$ERR" in
    *"unit two ran"*) pass "a failed unit's output is shown" ;;
    *) fail "the failed unit's output is missing from stderr: [$ERR]" ;;
esac

echo "--- a unit that can't start, and one past its limit"
new_fixture notrun '[
  {"id": "one", "run": ["ci/one.sh"], "class": "neutral"},
  {"id": "ghost", "run": ["ci/absent.sh"], "class": "neutral"}
]'
run_ci "$WORK"
if [ "$RC" -eq 13 ] && has_line "$OUT" '^unit ghost +neutral +not-run +0s +could not start: ci/absent.sh is not an executable program'; then
    pass "a unit whose program is missing is not run, with the reason, and the run exits 13"
else fail "not-run: rc $RC [$OUT]"; fi
new_fixture slow '[{"id": "slow", "run": ["ci/slow.sh"], "class": "neutral", "timeout_secs": 1}]'
printf '#!/usr/bin/env bash\nsleep 30\n' > "$WORK/ci/slow.sh"
chmod +x "$WORK/ci/slow.sh"
commit_all "$WORK" "slow unit"
q "$WORK" push origin main
run_ci "$WORK"
if [ "$RC" -eq 1 ] && has_line "$OUT" '^unit slow +neutral +failed +[0-9]+s +timed out after 1s$'; then
    pass "a unit past its timeout_secs fails, saying it timed out"
else fail "timeout: rc $RC [$OUT]"; fi

echo "--- platform classes"
CLASSES='[
  {"id": "any", "run": ["ci/one.sh"], "class": "neutral"},
  {"id": "bound", "run": ["ci/two.sh"], "class": "linux-bound"},
  {"id": "unclassed", "run": ["ci/two.sh"]},
  {"id": "both", "run": ["ci/one.sh"], "class": "per-platform"}
]'
new_fixture classes "$CLASSES"
LOCAL_CI_PLATFORM=macos run_ci "$WORK"
if [ "$RC" -eq 0 ]; then pass "on macOS a run whose units pass or are not covered exits 0"
else fail "macOS classes: rc $RC, stderr [$ERR]"; fi
if has_line "$OUT" '^unit bound +linux-bound +not-covered +- +a linux-bound unit is covered only by a run on Linux$' \
    && has_line "$OUT" '^unit unclassed +linux-bound +not-covered +- +a linux-bound unit'; then
    pass "on macOS a linux-bound unit, and one with no class, is not covered, with the reason"
else fail "macOS linux-bound lines: [$OUT]"; fi
if has_line "$OUT" '^unit both@macos +per-platform +passed ' \
    && has_line "$OUT" '^unit both@linux +per-platform +not-covered +- +the linux leg is covered only by a run on linux$'; then
    pass "on macOS a per-platform unit's macOS leg runs and its Linux leg is not covered"
else fail "macOS per-platform lines: [$OUT]"; fi
if has_line "$OUT" '^unit any +neutral +passed ' && has_line "$OUT" '^local-ci: platform macos$'; then
    pass "on macOS a neutral unit runs"
else fail "macOS neutral line: [$OUT]"; fi
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 0 ] \
    && has_line "$OUT" '^unit both@linux +per-platform +passed ' \
    && has_line "$OUT" '^unit both@macos +per-platform +not-covered +- +the macos leg is covered only by a run on macos$' \
    && has_line "$OUT" '^unit bound +linux-bound +passed ' \
    && has_line "$OUT" '^unit unclassed +linux-bound +passed '; then
    pass "on Linux the Linux leg and linux-bound units run, and the macOS leg is not covered"
else fail "Linux classes: rc $RC [$OUT]"; fi
if has_line "$OUT" '^local-ci: 4 passed, 0 failed, 0 not run, 1 not covered on linux$'; then
    pass "the report counts each outcome"
else fail "count line: [$OUT]"; fi
LOCAL_CI_PLATFORM=plan9 run_ci "$WORK"
if [ "$RC" -eq 2 ]; then pass "a platform other than linux or macos is refused with exit 2"
else fail "unknown platform: rc $RC"; fi

echo "--- no pushed head, and a local head that differs"
new_fixture pushed "$TWO_UNITS"
q "$WORK" checkout -b topic
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 10 ] && ! ran one; then pass "a branch with no pushed head exits 10 and runs no unit"
else fail "no pushed head: rc $RC"; fi
case "$ERR" in
    *"the branch topic has no pushed head"*) pass "the exit 10 message names the cause" ;;
    *) fail "exit 10 message: [$ERR]" ;;
esac
q "$WORK" push -u origin topic
echo more > "$WORK/src/code.txt"
commit_all "$WORK" "local only"
LOCAL_ONLY=$(git -C "$WORK" rev-parse HEAD)
run_ci "$WORK"
if [ "$RC" -eq 11 ] && ! ran one; then pass "a local head that differs from the pushed head exits 11 and runs no unit"
else fail "differing head: rc $RC"; fi
case "$ERR" in
    *"the local head differs from the pushed head of topic"*) pass "the exit 11 message names the cause" ;;
    *) fail "exit 11 message: [$ERR]" ;;
esac
run_ci "$WORK" --commit "$LOCAL_ONLY" --unpushed
if [ "$RC" -eq 0 ] && ran one && has_line "$OUT" "^local-ci: commit $LOCAL_ONLY \\(unpushed: "; then
    pass "--commit <id> --unpushed runs on the same branch, and the report says the commit is unpushed"
else fail "--commit --unpushed: rc $RC [$OUT] [$ERR]"; fi
run_ci "$WORK" --commit "$LOCAL_ONLY"
if [ "$RC" -eq 2 ]; then pass "--commit without --unpushed is a usage error"
else fail "--commit alone: rc $RC"; fi
run_ci "$WORK" --unpushed
if [ "$RC" -eq 2 ]; then pass "--unpushed without --commit is a usage error"
else fail "--unpushed alone: rc $RC"; fi
run_ci "$WORK" --commit no-such-commit --unpushed
if [ "$RC" -eq 2 ]; then pass "--commit with an id that names no commit exits 2"
else fail "--commit bad id: rc $RC"; fi
q "$WORK" checkout --detach
run_ci "$WORK"
case "$RC:$ERR" in
    2:*"on no branch"*) pass "a detached checkout with no option is refused, naming the options" ;;
    *) fail "detached head: rc $RC [$ERR]" ;;
esac
# A commit no ref reaches isn't in a clone; the runner still copies it.
q "$WORK" checkout topic
q "$WORK" reset --hard HEAD^
rm -rf "$RECORDS"
run_ci "$WORK" --commit "$LOCAL_ONLY" --unpushed
if [ "$RC" -eq 0 ] && [ "$(cat "$RECORDS/one/parent2" 2>/dev/null)" = "$LOCAL_ONLY" ]; then
    pass "--commit tests a commit no branch reaches"
else fail "unreachable commit: rc $RC [$ERR]"; fi

echo "--- --ref tests the remote branch's head"
new_fixture ref "$TWO_UNITS"
# The staging branch is pushed from a second clone, so its head isn't in the
# invoking checkout at all.
OTHER="$WORKDIR/ref-other"
git clone -q "$BARE" "$OTHER" || exit 2
q "$OTHER" checkout -b staging
echo staged > "$OTHER/src/code.txt"
commit_all "$OTHER" "staged"
q "$OTHER" push origin staging
STAGED=$(git -C "$OTHER" rev-parse HEAD)
echo unpushed > "$WORK/docs/guide.txt"
commit_all "$WORK" "local, not pushed"
rm -rf "$RECORDS"
run_ci "$WORK" --ref staging
if [ "$RC" -eq 0 ] && has_line "$OUT" "^local-ci: commit $STAGED \\(the pushed head of origin/staging\\)$"; then
    pass "--ref tests the remote branch's head, with the local branch at another commit"
else fail "--ref: rc $RC [$OUT] [$ERR]"; fi
if [ "$(cat "$RECORDS/one/parent2" 2>/dev/null)" = "$STAGED" ]; then pass "the units ran on the remote branch's head"
else fail "--ref ran on [$(cat "$RECORDS/one/parent2" 2>/dev/null)]"; fi
run_ci "$WORK" --ref no-such-branch
if [ "$RC" -eq 10 ]; then pass "--ref with a branch the remote lacks exits 10"
else fail "--ref missing branch: rc $RC"; fi
run_ci "$WORK" --ref staging --commit "$STAGED" --unpushed
if [ "$RC" -eq 2 ]; then pass "--ref with --commit is a usage error"
else fail "--ref with --commit: rc $RC"; fi

echo "--- the invoking checkout's uncommitted state"
new_fixture dirty "$TWO_UNITS"
printf '#!/usr/bin/env bash\nexit 1\n' > "$WORK/ci/one.sh"
echo stray > "$WORK/untracked.txt"
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit one +neutral +passed '; then
    pass "an uncommitted edit that breaks a unit doesn't change the pushed head's result"
else fail "dirty checkout: rc $RC [$OUT]"; fi
UNIT_PWD=$(cat "$RECORDS/one/pwd" 2>/dev/null)
if [ -n "$UNIT_PWD" ] && [ "$UNIT_PWD" != "$WORK" ] && [ ! -e "$UNIT_PWD/untracked.txt" ]; then
    pass "the unit ran from another directory, which the untracked file never reached"
else fail "dirty checkout: the unit ran from [$UNIT_PWD]"; fi
if [ "$(cat "$WORK/untracked.txt")" = stray ] && [ "$(sed -n 2p "$WORK/ci/one.sh")" = "exit 1" ]; then
    pass "the invoking checkout's uncommitted state is left as it was"
else fail "the run changed the invoking checkout"; fi

echo "--- the default branch is fetched from the map's repository at run time"
new_fixture default "$TWO_UNITS"
# The invoking checkout's own remote is a second copy of the repository, a
# mirror under the same owner/name whose main never moves. The hub's main
# does.
FORK="$WORKDIR/default-mirror/acme/widget.git"
mkdir -p "$WORKDIR/default-mirror/acme"
git clone -q --bare "$BARE" "$FORK" || exit 2
q "$WORK" remote set-url origin "$FORK"
q "$WORK" checkout -b topic
echo topic > "$WORK/docs/guide.txt"
commit_all "$WORK" "topic"
q "$WORK" push -u origin topic
FORK_MAIN=$(git -C "$FORK" rev-parse main)
run_ci "$WORK"
FIRST_DEFAULT=$(sed -n 's/^local-ci: default branch main at \([0-9a-f]*\),.*/\1/p' <<<"$OUT")
if [ "$RC" -eq 0 ] && [ "$FIRST_DEFAULT" = "$(git -C "$BARE" rev-parse main)" ]; then
    pass "the default-branch id in the report is the hub's head"
else fail "first run: rc $RC default [$FIRST_DEFAULT] [$ERR]"; fi
ADVANCE="$WORKDIR/default-advance"
git clone -q "$BARE" "$ADVANCE" || exit 2
echo advanced > "$ADVANCE/src/code.txt"
commit_all "$ADVANCE" "advance main"
q "$ADVANCE" push origin main
NEW_MAIN=$(git -C "$ADVANCE" rev-parse HEAD)
rm -rf "$RECORDS"
run_ci "$WORK"
SECOND_DEFAULT=$(sed -n 's/^local-ci: default branch main at \([0-9a-f]*\),.*/\1/p' <<<"$OUT")
if [ "$RC" -eq 0 ] && [ "$SECOND_DEFAULT" = "$NEW_MAIN" ] && [ "$SECOND_DEFAULT" != "$FIRST_DEFAULT" ]; then
    pass "after the hub's default branch advances, the next report shows the new id"
else fail "second run: rc $RC default [$SECOND_DEFAULT], hub at $NEW_MAIN"; fi
if [ "$SECOND_DEFAULT" != "$FORK_MAIN" ] && [ "$(git -C "$WORK" rev-parse main)" = "$FORK_MAIN" ]; then
    pass "the default branch came from the repository's URL, not the source clone or its remote"
else fail "the default branch id equals the fork's stale main"; fi
TOPIC=$(git -C "$WORK" rev-parse HEAD)
if [ "$(cat "$RECORDS/one/parent1")" = "$NEW_MAIN" ] && [ "$(cat "$RECORDS/one/parent2")" = "$TOPIC" ] \
    && [ "$(cat "$RECORDS/one/head")" != "$TOPIC" ]; then
    pass "a commit that merges cleanly is tested as a merge commit with those two parents"
else fail "merge commit parents: [$(cat "$RECORDS/one/parent1")] [$(cat "$RECORDS/one/parent2")]"; fi
MERGE_ID=$(sed -n 's/^local-ci: merge commit \([0-9a-f]*\)$/\1/p' <<<"$OUT")
if [ -n "$MERGE_ID" ] && [ "$MERGE_ID" = "$(cat "$RECORDS/one/head")" ]; then
    pass "the report names the merge commit the units ran on"
else fail "merge commit line [$MERGE_ID], unit head [$(cat "$RECORDS/one/head")]"; fi
if ! git -C "$WORK" cat-file -e "$NEW_MAIN" 2>/dev/null && [ -z "$(git -C "$WORK" for-each-ref refs/local-ci)" ]; then
    pass "the fetch left nothing in the invoking repository"
else fail "the invoking repository gained the default branch's commit or a ref"; fi

echo "--- a commit that conflicts with the default branch"
echo "topic's line" > "$WORK/src/code.txt"
commit_all "$WORK" "conflict with main"
q "$WORK" push origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 12 ] && ! ran one && ! ran two; then pass "a conflicting commit exits 12 and no unit runs"
else fail "conflict: rc $RC [$OUT]"; fi
case "$ERR" in
    *"conflicts with main"*"src/code.txt"*) pass "the exit 12 message names the conflict and the path" ;;
    *) fail "exit 12 message: [$ERR]" ;;
esac
if [ -z "$(ls -A "$XDG_CACHE_HOME/shirabe/local-ci/runs" 2>/dev/null)" ]; then
    pass "a refused run removes its throwaway directory too"
else fail "the refused run left $(ls -A "$XDG_CACHE_HOME/shirabe/local-ci/runs")"; fi

echo "--- selection by path"
PATHED='[
  {"id": "code", "run": ["ci/one.sh"], "class": "neutral", "paths": ["src/**"]},
  {"id": "docs", "run": ["ci/two.sh"], "class": "neutral", "paths": ["docs/**", "*.md"]},
  {"id": "always", "run": ["ci/one.sh", "always"], "class": "neutral"}
]'
new_fixture paths "$PATHED"
q "$WORK" checkout -b topic
echo changed > "$WORK/src/code.txt"
commit_all "$WORK" "touch src only"
q "$WORK" push -u origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit code +neutral +passed ' && has_line "$OUT" '^unit always +neutral +passed ' \
    && ! has_line "$OUT" '^unit docs ' && ! ran two; then
    pass "a change under one unit's paths runs it and the unit with no paths, not the unit whose paths exclude it"
else fail "path selection: rc $RC [$OUT]"; fi
if [ "$(jq -c '.units_not_selected' "$(sed -n 's/^local-ci: record //p' <<<"$OUT")" 2>/dev/null)" = '["docs"]' ]; then
    pass "the record lists the declared unit the change did not select"
else fail "units not selected: [$(jq -c '.units_not_selected' "$(sed -n 's/^local-ci: record //p' <<<"$OUT")" 2>&1)]"; fi
run_ci "$WORK" --list
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit code +neutral +covered +-$' && has_line "$OUT" '^unit always +neutral +covered +-$' \
    && ! has_line "$OUT" '^unit docs '; then
    pass "--list prints the selected units, each class and that this platform covers it, and exits 0"
else fail "--list: rc $RC [$OUT]"; fi
rm -rf "$RECORDS"
run_ci "$WORK" --list
if ! ran one && ! ran two; then pass "--list runs no unit"
else fail "--list ran a unit"; fi
LOCAL_CI_GITHUB_URL="$WORKDIR/hub-classes" LOCAL_CI_PLATFORM=macos run_ci "$WORKDIR/classes" --list
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit bound +linux-bound +not-covered +- +a linux-bound unit' \
    && has_line "$OUT" '^unit both@macos +per-platform +covered +-$' \
    && has_line "$OUT" '^unit both@linux +per-platform +not-covered '; then
    pass "--list says which units this platform doesn't cover, and why"
else fail "--list on macOS: rc $RC [$OUT]"; fi
rm -rf "$RECORDS"
run_ci "$WORK" --unit docs
if [ "$RC" -eq 0 ] && [ "$(count_lines "$OUT" '^unit ')" -eq 1 ] && has_line "$OUT" '^unit docs +neutral +passed ' && ran two && ! ran one; then
    pass "--unit runs only the named unit"
else fail "--unit: rc $RC [$OUT]"; fi
run_ci "$WORK" --unit nonesuch
case "$RC:$ERR" in
    2:*"nonesuch"*) pass "--unit with an unknown id exits 2, naming it" ;;
    *) fail "--unit unknown: rc $RC [$ERR]" ;;
esac
run_ci "$WORK" --frobnicate
if [ "$RC" -eq 2 ]; then pass "an unknown option exits 2"
else fail "unknown option: rc $RC"; fi

echo "--- the units come from the default branch's side, plus those the commit adds"
# main declares `guard` as linux-bound. The topic commit deletes `guard`,
# redeclares `code` as another class and adds `fresh`.
new_fixture sides '[
  {"id": "guard", "run": ["ci/one.sh", "guard"], "class": "linux-bound"},
  {"id": "code", "run": ["ci/two.sh"], "class": "linux-bound"}
]'
q "$WORK" checkout -b topic
write_map "$WORK" '[
  {"id": "code", "run": ["ci/two.sh"], "class": "neutral"},
  {"id": "fresh", "run": ["ci/fresh.sh"], "class": "neutral"}
]'
unit_script "$WORK" ci/fresh.sh fresh 0
commit_all "$WORK" "delete guard, reclass code, add fresh"
q "$WORK" push -u origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
# The deleted unit stays declared: the commit can't take it out of the run's
# units. It is not run as the default branch has it either, since the hosted
# run of the commit starts no such unit; its line says it was removed.
if has_line "$OUT" '^unit guard +linux-bound +not-run +0s +removed by the tested commit: ' && ! ran one; then
    pass "a commit that deletes a unit's map entry still has that unit in the run, reported as removed and not run"
else fail "deleted unit: rc $RC [$OUT]"; fi
if has_line "$OUT" '^unit fresh +neutral +passed ' && ran fresh; then pass "a commit that adds a unit has the added unit run"
else fail "added unit: [$OUT]"; fi
if [ "$RC" -eq 16 ] && has_line "$OUT" '^unit code +linux-bound +not-run +0s +definition changed by the tested commit: class: default branch "linux-bound", tested commit "neutral"$' && ! ran two; then
    pass "a unit both sides declare keeps the default branch's class, and the commit's other class leaves it not run"
else fail "class of a unit on both sides: rc $RC [$OUT]"; fi
LOCAL_CI_PLATFORM=macos run_ci "$WORK" --list
if has_line "$OUT" '^unit code +linux-bound +not-covered ' && has_line "$OUT" '^unit fresh +neutral +covered '; then
    pass "the default branch's class decides coverage: the commit's neutral doesn't cover it on macOS"
else fail "class on macOS: [$OUT]"; fi

# record_of <report>: the path of the record the report names.
record_of() { sed -n 's/^local-ci: record //p' <<<"$1"; }

echo "--- a commit that changes a unit both sides declare"
# main runs ci/one.sh as the unit `strict`. The topic commit adds an argument
# to it, as it would to the hosted step: the hosted run starts the new
# command, so the default branch's definition can't stand for it here.
new_fixture changed '[
  {"id": "strict", "run": ["ci/one.sh"], "class": "neutral"},
  {"id": "other", "run": ["ci/two.sh"], "class": "neutral"}
]'
q "$WORK" checkout -b topic
write_map "$WORK" '[
  {"id": "strict", "run": ["ci/one.sh", "--strict"], "class": "neutral", "timeout_secs": 60},
  {"id": "other", "run": ["ci/two.sh"], "class": "neutral", "reason": "a reason is not what runs"}
]'
commit_all "$WORK" "run strict with --strict"
q "$WORK" push -u origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 16 ]; then pass "a commit that changes a unit's run makes the run exit 16"
else fail "a commit's change to a unit's run exits $RC here, want 16; a hosted run starts the changed command: [$OUT] [$ERR]"; fi
if has_line "$OUT" '^unit strict +neutral +not-run +0s +definition changed by the tested commit: run: default branch \["ci/one.sh"\], tested commit \["ci/one.sh","--strict"\]; timeout_secs: default branch absent, tested commit 60$'; then
    pass "the unit's line is not-run and names each changed field with both values"
else fail "the changed unit's line does not show the difference from what a hosted run starts: [$OUT]"; fi
if ! ran one && ran two && has_line "$OUT" '^unit other +neutral +passed '; then
    pass "the changed unit is not run under either definition, and a unit whose reason alone changed runs"
else fail "the changed unit ran under the default branch's definition, which is not what a hosted run starts: [$OUT]"; fi
REC=$(record_of "$OUT")
if [ "$(jq -c '.units[0].definition_changed' "$REC" 2>/dev/null)" = '[{"field":"run","default_branch":["ci/one.sh"],"tested_commit":["ci/one.sh","--strict"]},{"field":"timeout_secs","default_branch":null,"tested_commit":60}]' ] \
    && [ "$(jq -c '.units[1].definition_changed' "$REC")" = null ] \
    && [ "$(jq -c '[.exit_code, .outcome]' "$REC")" = '[16,"definition-changed"]' ]; then
    pass "the record holds the changed fields with both values, exit code 16 and an outcome word of its own"
else fail "record of a changed unit: [$(jq -c '{units, exit_code, outcome}' "$REC" 2>/dev/null)]"; fi
run_ci "$WORK" --list
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit strict +neutral +changed +- +definition changed by the tested commit: run: '; then
    pass "--list shows the unit as changed, with the difference"
else fail "--list of a changed unit: rc $RC [$OUT]"; fi

echo "--- a commit that changes the command of a unit's suite list entry"
# A unit's `run` names an entry of a suite list, and what it starts is the
# command on that line. The list is read from the tested tree, so a commit
# that changes the line changes the check. The suite runner here is the real
# one, and ci/one.sh fails on the branch in every case.
ENTRY_LIST=scripts/ci/x.list
ENTRY_UNITS="[
  {\"id\": \"alpha\", \"run\": [$(printf '"scripts/run-suites.sh", "--list", "%s", "--only"' "$ENTRY_LIST"), \"alpha\"], \"class\": \"neutral\", \"reason\": \"why\"},
  {\"id\": \"beta\", \"run\": [$(printf '"scripts/run-suites.sh", "--list", "%s", "--only"' "$ENTRY_LIST"), \"beta\"], \"class\": \"neutral\"}
]"
new_fixture entry "$ENTRY_UNITS"
mkdir -p "$WORK/scripts/ci" "$WORK/scripts/lib"
cp "$SCRIPT_DIR/run-suites.sh" "$WORK/scripts/"
cp "$SCRIPT_DIR"/lib/suite-*.sh "$WORK/scripts/lib/"
printf '%s\n' 'alpha | pr,push | * | - | ci/one.sh' 'beta | pr,push | * | - | ci/two.sh' \
    'loose | pr,push | * | - | ci/two.sh' > "$WORK/$ENTRY_LIST"
commit_all "$WORK" "units of a real suite list"
q "$WORK" push origin main

# entry_branch <name>: a branch at main on which the script behind alpha fails.
entry_branch() {
    q "$WORK" checkout -B "$1" main
    unit_script "$WORK" ci/one.sh one 1
}
# entry_edit <sed expression>: edit the suite list in the working tree.
entry_edit() { sed "$1" "$WORK/$ENTRY_LIST" > "$WORKDIR/entry.new" && cat "$WORKDIR/entry.new" > "$WORK/$ENTRY_LIST"; }
# entry_run: commit and push the branch, then a run of it.
entry_run() {
    commit_all "$WORK" "an edit"
    q "$WORK" push -f -u origin HEAD
    rm -rf "$RECORDS"
    run_ci "$WORK"
}
# entry_fields: the changed fields the record gives alpha, as compact JSON.
entry_fields() { jq -c '.units[] | select(.id == "alpha") | .definition_changed' "$(record_of "$OUT")" 2>/dev/null; }

entry_branch entry-same
entry_run
if [ "$RC" -eq 1 ] && has_line "$OUT" '^unit alpha +neutral +failed ' && [ "$(entry_fields)" = null ]; then
    pass "an entry the branch leaves alone runs, and its failing script fails the unit"
else fail "an entry left alone: rc $RC [$OUT] [$ERR]"; fi

entry_branch entry-true
entry_edit 's#ci/one.sh$#true#'
entry_run
if [ "$RC" -eq 16 ] && has_line "$OUT" '^unit alpha +neutral +not-run +0s +definition changed by the tested commit: suite list command: default branch "ci/one.sh", tested commit "true"$'; then
    pass "a branch that changes only the entry's command to one that always passes gets no pass"
else fail "a branch that changes only the entry's command to one that always passes: rc $RC, want 16 with the unit not run: [$OUT]"; fi
if [ "$(entry_fields)" = '[{"field":"suite list command","default_branch":"ci/one.sh","tested_commit":"true"}]' ]; then
    pass "the record names the suite list command, with both versions"
else fail "the record of a changed command: [$(entry_fields)]"; fi
if ! ran one && ran two && has_line "$OUT" '^unit beta +neutral +passed '; then
    pass "the changed entry runs under neither command, and the entry beside it runs"
else fail "beside a changed command: [$OUT]"; fi
run_ci "$WORK" --list
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit alpha +neutral +changed +- +definition changed by the tested commit: suite list command: '; then
    pass "--list shows the unit as changed, with both commands"
else fail "--list of a changed command: rc $RC [$OUT]"; fi

entry_branch entry-append
entry_edit 's#ci/one.sh$#ci/one.sh \&\& ci/two.sh#'
entry_run
if [ "$RC" -eq 16 ] && [ "$(entry_fields)" = '[{"field":"suite list command","default_branch":"ci/one.sh","tested_commit":"ci/one.sh && ci/two.sh"}]' ]; then
    pass "one more suite at the end of the chain is a changed command as well"
else fail "a suite appended to the chain: rc $RC [$(entry_fields)]"; fi

entry_branch entry-reason
entry_edit 's#ci/one.sh$#true#'
write_map "$WORK" "$(jq -c '.[0].reason = "said another way"' <<<"$ENTRY_UNITS")"
entry_run
if [ "$RC" -eq 16 ] && [ "$(entry_fields | jq -c 'map(.field)')" = '["suite list command"]' ]; then
    pass "a changed reason beside a changed command adds no field of its own"
else fail "a command and a reason: rc $RC [$(entry_fields)]"; fi

entry_branch entry-paths
entry_edit 's#ci/one.sh$#true#'
write_map "$WORK" "$(jq -c '.[0].paths = ["ci/**"]' <<<"$ENTRY_UNITS")"
entry_run
if [ "$RC" -eq 16 ] && [ "$(entry_fields | jq -c 'map(.field) | sort')" = '["paths","suite list command"]' ]; then
    pass "a command changed together with the paths names both fields"
else fail "a command and paths: rc $RC [$(entry_fields)]"; fi

entry_branch entry-gone
entry_edit '/^alpha /d'
entry_run
if [ "$RC" -eq 16 ] && [ "$(entry_fields)" = '[{"field":"suite list command","default_branch":"ci/one.sh","tested_commit":null}]' ]; then
    pass "an entry the branch removes from the list is a changed command, with none on its side"
else fail "a removed entry: rc $RC [$(entry_fields)]"; fi

entry_branch entry-unreadable
echo 'a line the suite runner refuses' >> "$WORK/$ENTRY_LIST"
entry_run
if [ "$RC" -eq 16 ] && [ "$(entry_fields)" = '[{"field":"suite list command","default_branch":"ci/one.sh","tested_commit":null}]' ] && ! ran one && ! ran two \
    && has_line "$ERR" "^local-ci: the suite list $ENTRY_LIST of [0-9a-f]+ can't be read"; then
    pass "a list the suite runner would refuse has no command for any of its units, and the run says so"
else fail "an unreadable list: rc $RC [$(entry_fields)] [$ERR]"; fi

entry_branch entry-elsewhere
unit_script "$WORK" ci/one.sh one 0
entry_edit 's#^\(loose .*\)ci/two.sh$#\1true#'
printf '# a comment\n\n' >> "$WORK/$ENTRY_LIST"
entry_run
if [ "$RC" -eq 0 ] && [ "$(entry_fields)" = null ] && ran one && ran two; then
    pass "a comment, and the command of an entry no unit starts, change no unit"
else fail "an edit elsewhere in the list: rc $RC [$OUT]"; fi

echo "--- a suite list that is a symbolic link"
# git gives a link's target path where a file's text is expected, and the
# suite runner opens the file the link leads to.
new_fixture linked "$ENTRY_UNITS"
mkdir -p "$WORK/scripts/ci" "$WORK/scripts/lib"
cp "$SCRIPT_DIR/run-suites.sh" "$WORK/scripts/"
cp "$SCRIPT_DIR"/lib/suite-*.sh "$WORK/scripts/lib/"
printf '%s\n' 'alpha | pr,push | * | - | ci/one.sh' 'beta | pr,push | * | - | ci/two.sh' > "$WORK/scripts/ci/real.list"
ln -s real.list "$WORK/$ENTRY_LIST"
commit_all "$WORK" "a suite list behind a link"
q "$WORK" push origin main

entry_branch linked-same
entry_run
if [ "$RC" -eq 1 ] && has_line "$OUT" '^unit alpha +neutral +failed ' && [ "$(entry_fields)" = null ] && ran two; then
    pass "units of a list behind a link run when the branch changes no command"
else fail "a list behind a link, left alone: rc $RC [$(entry_fields)] [$OUT] [$ERR]"; fi

entry_branch linked-true
entry_edit 's#ci/one.sh$#true#'
entry_run
if [ "$RC" -eq 16 ] && [ "$(entry_fields)" = '[{"field":"suite list command","default_branch":"ci/one.sh","tested_commit":"true"}]' ] && ran two; then
    pass "a command changed in the file behind the link is a changed command"
else fail "a command changed behind a link: rc $RC [$(entry_fields)] [$OUT]"; fi

# A link out of the tree: nothing in the two commits says what it starts, so
# the two sides are never called the same.
# The name ends in ` blob` on purpose: git's answer for a link out of the tree
# ends in the link's target, and its answer for a file ends in ` blob`.
cp "$WORK/scripts/ci/real.list" "$WORKDIR/outside blob"
q "$WORK" checkout main
rm -f "$WORK/$ENTRY_LIST"
ln -s "$WORKDIR/outside blob" "$WORK/$ENTRY_LIST"
commit_all "$WORK" "a suite list behind a link out of the tree"
q "$WORK" push origin main
entry_branch linked-outside
entry_run
if [ "$RC" -eq 16 ] && [ "$(entry_fields)" = '[{"field":"suite list command","default_branch":null,"tested_commit":null}]' ] && ! ran one && ! ran two \
    && has_line "$ERR" "^local-ci: the suite list $ENTRY_LIST of [0-9a-f]+ can't be read"; then
    pass "a list no commit holds the text of has a changed command for each of its units"
else fail "a link out of the tree: rc $RC [$(entry_fields)] [$OUT] [$ERR]"; fi

# A path the suite runner opens and git doesn't name.
new_fixture otherpath "$(printf '%s' "$ENTRY_UNITS" | sed "s#$ENTRY_LIST#${ENTRY_LIST%/*}/./${ENTRY_LIST##*/}#")"
mkdir -p "$WORK/scripts/ci" "$WORK/scripts/lib"
cp "$SCRIPT_DIR/run-suites.sh" "$WORK/scripts/"
cp "$SCRIPT_DIR"/lib/suite-*.sh "$WORK/scripts/lib/"
printf '%s\n' 'alpha | pr,push | * | - | ci/one.sh' 'beta | pr,push | * | - | ci/two.sh' > "$WORK/$ENTRY_LIST"
commit_all "$WORK" "a suite list by another path"
q "$WORK" push origin main
entry_branch otherpath-true
entry_edit 's#ci/one.sh$#true#'
entry_run
if [ "$RC" -eq 16 ] && [ "$(entry_fields)" = '[{"field":"suite list command","default_branch":null,"tested_commit":null}]' ] && ! ran one && ! ran two; then
    pass "a list at a path git doesn't name has a changed command for each of its units"
else fail "a list by another path: rc $RC [$(entry_fields)] [$OUT] [$ERR]"; fi

echo "--- a commit that widens a unit's paths"
# main runs `docs` for docs/** only. The topic commit adds src/** to its
# paths and touches a file under src/: the hosted filter, read from the
# commit, starts the job, so the unit is selected here by the commit's paths
# too and shown as changed.
WIDENED='[
  {"id": "docs", "run": ["ci/one.sh"], "class": "neutral", "paths": ["docs/**"]},
  {"id": "always", "run": ["ci/two.sh"], "class": "neutral"}
]'
new_fixture widened "$WIDENED"
q "$WORK" checkout -b topic
write_map "$WORK" '[
  {"id": "docs", "run": ["ci/one.sh"], "class": "neutral", "paths": ["docs/**", "src/**"]},
  {"id": "always", "run": ["ci/two.sh"], "class": "neutral"}
]'
echo changed > "$WORK/src/code.txt"
commit_all "$WORK" "widen the paths of docs, and touch src"
q "$WORK" push -u origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 16 ] && ! ran one \
    && has_line "$OUT" '^unit docs +neutral +not-run +0s +definition changed by the tested commit: paths: default branch \["docs/\*\*"\], tested commit \["docs/\*\*","src/\*\*"\]$'; then
    pass "a unit whose widened paths reach the change is selected and left not run, exit 16"
else fail "a commit widened a unit's paths to reach its own change and the run here says rc $RC without the unit, where the hosted run starts it: [$OUT]"; fi
# A change neither side's paths reach selects the unit on neither side, so a
# changed field of it is no concern of this run.
new_fixture unreached "$WIDENED"
q "$WORK" checkout -b topic
write_map "$WORK" '[
  {"id": "docs", "run": ["ci/one.sh"], "class": "neutral", "paths": ["docs/**"], "timeout_secs": 60},
  {"id": "always", "run": ["ci/two.sh"], "class": "neutral"}
]'
echo changed > "$WORK/src/code.txt"
commit_all "$WORK" "change the timeout of docs, and touch src"
q "$WORK" push -u origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 0 ] && ! has_line "$OUT" '^unit docs ' && has_line "$OUT" '^unit always +neutral +passed '; then
    pass "a changed unit neither side's paths select is not selected, as its hosted job does not start"
else fail "a changed unit no path reaches: rc $RC [$OUT]"; fi

echo "--- each unit starts from a fresh tree, HOME and TMPDIR"
# The first unit leaves an untracked file, an ignored build directory, an
# edit to a tracked file, and a file in HOME and in TMPDIR. The second writes
# down which of them it can see.
new_fixture fresh '[
  {"id": "first", "run": ["ci/first.sh"], "class": "neutral"},
  {"id": "second", "run": ["ci/second.sh"], "class": "neutral"}
]'
echo 'build/' > "$WORK/.gitignore"
cat > "$WORK/ci/first.sh" <<'EOF'
#!/usr/bin/env bash
echo artifact > artifact.txt
mkdir -p build && echo object > build/out.o
echo edited > src/code.txt
git rm -q --cached docs/guide.txt
echo left > "$HOME/left-by-first"
echo left > "$TMPDIR/left-by-first"
[ -z "${LOCAL_CI_SHARED_BUILD:-}" ] || echo kept > "$LOCAL_CI_SHARED_BUILD/kept-by-first"
EOF
cat > "$WORK/ci/second.sh" <<EOF
#!/usr/bin/env bash
d="$RECORDS/second"
mkdir -p "\$d"
: > "\$d/seen"
[ ! -e artifact.txt ] || echo untracked >> "\$d/seen"
[ ! -e build/out.o ] || echo ignored >> "\$d/seen"
[ "\$(cat src/code.txt)" = base ] || echo tracked-edit >> "\$d/seen"
[ -z "\$(git status --porcelain)" ] || echo index >> "\$d/seen"
[ ! -e "\$HOME/left-by-first" ] || echo home >> "\$d/seen"
[ ! -e "\$TMPDIR/left-by-first" ] || echo tmpdir >> "\$d/seen"
[ -d "\$HOME" ] && [ -d "\$TMPDIR" ] && [ -d "\$XDG_CONFIG_HOME" ] || echo missing-directory >> "\$d/seen"
if [ -n "\${LOCAL_CI_SHARED_BUILD:-}" ] && [ -e "\$LOCAL_CI_SHARED_BUILD/kept-by-first" ]; then echo yes > "\$d/shared"; else echo no > "\$d/shared"; fi
EOF
chmod +x "$WORK/ci/first.sh" "$WORK/ci/second.sh"
commit_all "$WORK" "a unit that leaves things behind"
q "$WORK" push origin main
rm -rf "$RECORDS"
run_ci "$WORK"
SEEN=$(tr '\n' ' ' < "$RECORDS/second/seen" 2>/dev/null)
if [ "$RC" -eq 0 ] && [ -f "$RECORDS/second/seen" ] && [ -z "$SEEN" ]; then
    pass "a unit sees nothing an earlier unit left in the tree, the index, HOME or TMPDIR"
else fail "the second unit saw what the first left ( $SEEN), which a hosted run's fresh checkout never has: rc $RC [$ERR]"; fi
SHARED_DIR="$WORKDIR/fresh-shared"
mkdir -p "$SHARED_DIR"
rm -rf "$RECORDS"
run_ci "$WORK" --shared-build "$SHARED_DIR"
if [ "$RC" -eq 0 ] && [ "$(cat "$RECORDS/second/shared" 2>/dev/null)" = yes ] && [ -z "$(tr '\n' ' ' < "$RECORDS/second/seen")" ]; then
    pass "the --shared-build directory is the one thing that survives from unit to unit"
else fail "--shared-build between units: rc $RC shared [$(cat "$RECORDS/second/shared" 2>/dev/null)] seen [$(cat "$RECORDS/second/seen" 2>/dev/null)]"; fi

echo "--- units of one suite list share the tree their hosted job shares"
# The hosted job that runs a suite list runs every entry of it in one
# checkout, one HOME and one runner temp. Units of one list whose definitions
# agree but for the entry run the same way here: one tree, HOME and TMPDIR,
# the setup run once. A unit of another list, or of the same list with
# another env, starts fresh. The fixture's scripts/run-suites.sh stands in
# for the suite runner: each entry writes down which entries left a marker in
# the tree, HOME and TMPDIR before it, then leaves its own.
# suite_stub <checkout>: that stand-in, and a setup script that counts its runs.
suite_stub() {
    mkdir -p "$1/scripts" "$1/ci"
    cat > "$1/scripts/run-suites.sh" <<EOF
#!/usr/bin/env bash
entry=\$4
d="$RECORDS/\$entry"
mkdir -p "\$d"
ls -1 . | grep '^marker-' | sed 's/^marker-//' | tr '\n' ' ' > "\$d/seen-tree"
ls -1 "\$HOME" | grep '^marker-' | sed 's/^marker-//' | tr '\n' ' ' > "\$d/seen-home"
ls -1 "\$TMPDIR" | grep '^marker-' | sed 's/^marker-//' | tr '\n' ' ' > "\$d/seen-tmp"
[ ! -f "\$HOME/setup-count" ] || wc -l < "\$HOME/setup-count" | tr -d ' ' > "\$d/setup-count"
echo x > "marker-\$entry"
echo x > "\$HOME/marker-\$entry"
echo x > "\$TMPDIR/marker-\$entry"
case "\$entry" in
    fails*) echo "entry \$entry fails"; exit 1 ;;
esac
exit 0
EOF
    # shellcheck disable=SC2016 # $HOME is the unit's, expanded when it runs
    printf '#!/usr/bin/env bash\necho ran >> "$HOME/setup-count"\n' > "$1/ci/setup.sh"
    chmod +x "$1/scripts/run-suites.sh" "$1/ci/setup.sh"
}
LIST_X='"scripts/run-suites.sh", "--list", "scripts/ci/x.list", "--only"'
LIST_Y='"scripts/run-suites.sh", "--list", "scripts/ci/y.list", "--only"'
new_fixture grouped "[
  {\"id\": \"a\", \"run\": [$LIST_X, \"a\"], \"class\": \"neutral\", \"setup\": [[\"ci/setup.sh\"]]},
  {\"id\": \"c\", \"run\": [$LIST_Y, \"c\"], \"class\": \"neutral\", \"setup\": [[\"ci/setup.sh\"]]},
  {\"id\": \"b\", \"run\": [$LIST_X, \"b\"], \"class\": \"neutral\", \"setup\": [[\"ci/setup.sh\"]]},
  {\"id\": \"d\", \"run\": [$LIST_X, \"d\"], \"class\": \"neutral\", \"setup\": [[\"ci/setup.sh\"]], \"env\": {\"V\": \"1\"}}
]"
suite_stub "$WORK"
commit_all "$WORK" "units of two suite lists"
q "$WORK" push origin main
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 0 ] && [ "$(count_lines "$OUT" '^unit [abcd] +neutral +passed ')" -eq 4 ]; then
    pass "a run of grouped units passes, one line per unit as before"
else fail "grouped run: rc $RC [$OUT] [$ERR]"; fi
if [ "$(cat "$RECORDS/b/seen-tree" 2>/dev/null)" = "a " ] \
    && [ "$(cat "$RECORDS/b/seen-home" 2>/dev/null)" = "a " ] \
    && [ "$(cat "$RECORDS/b/seen-tmp" 2>/dev/null)" = "a " ]; then
    pass "a unit of the same list and definition runs in the tree, HOME and TMPDIR the earlier one left"
else fail "b saw tree [$(cat "$RECORDS/b/seen-tree" 2>/dev/null)] home [$(cat "$RECORDS/b/seen-home" 2>/dev/null)] tmp [$(cat "$RECORDS/b/seen-tmp" 2>/dev/null)]"; fi
if [ "$(cat "$RECORDS/b/setup-count" 2>/dev/null)" = 1 ]; then
    pass "the shared setup runs once for the group, as the hosted job runs it once before the list"
else fail "setup ran [$(cat "$RECORDS/b/setup-count" 2>/dev/null)] times before b"; fi
if [ -f "$RECORDS/c/seen-tree" ] && [ -z "$(cat "$RECORDS/c/seen-tree" "$RECORDS/c/seen-home" "$RECORDS/c/seen-tmp")" ]; then
    pass "a unit of another list starts from a fresh tree, HOME and TMPDIR"
else fail "c saw [$(cat "$RECORDS/c/seen-tree" "$RECORDS/c/seen-home" "$RECORDS/c/seen-tmp" 2>/dev/null)]"; fi
if [ -f "$RECORDS/d/seen-tree" ] && [ -z "$(cat "$RECORDS/d/seen-tree" "$RECORDS/d/seen-home" "$RECORDS/d/seen-tmp")" ]; then
    pass "a unit of the same list with another env starts fresh"
else fail "d saw [$(cat "$RECORDS/d/seen-tree" "$RECORDS/d/seen-home" "$RECORDS/d/seen-tmp" 2>/dev/null)]"; fi
if [ "$(count_lines "$ERR" '^local-ci: running b in the tree, HOME and TMPDIR of a,')" -eq 1 ] \
    && [ "$(count_lines "$ERR" 'in the tree, HOME and TMPDIR of ')" -eq 1 ]; then
    pass "the report says which unit ran in another's tree, and only that one did"
else fail "shared-tree lines: [$ERR]"; fi
REC=$(record_of "$OUT")
if [ "$(jq -c '[.units[] | [.id, .shared_tree_with]]' "$REC" 2>/dev/null)" = '[["a",null],["b","a"],["c",null],["d",null]]' ]; then
    pass "a group's units run one after another where its first unit is, and the record names the tree each shared"
else fail "record units: [$(jq -c '.units' "$REC" 2>/dev/null)]"; fi
if [ "$(jq -c '[.units[] | keys] | unique' "$REC" 2>/dev/null)" = '[["class","definition_changed","duration_secs","id","outcome","platform","reason","shared_tree_with"]]' ] \
    && [ "$(jq -c '[.outcome, .exit_code, ([.units[].outcome] | unique)]' "$REC")" = '["passed",0,["passed"]]' ]; then
    pass "a grouped run's record has the same fields and outcomes as any other"
else fail "record shape: [$(jq -c '.' "$REC" 2>/dev/null)]"; fi
run_ci "$WORK" --list
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$OUT" | grep -E '^unit ' | awk '{print $2}' | tr '\n' ' ')" = "a c b d " ]; then
    pass "--list keeps the map's order"
else fail "--list order: rc $RC [$OUT]"; fi

echo "--- a group is decided by the hosted job's platform, not the class"
# A job on macOS runs per-platform units only, so a neutral and a
# linux-bound unit of one list are run by the same Linux job, and a
# per-platform unit's macOS leg by another job.
new_fixture groupclass "[
  {\"id\": \"n1\", \"run\": [$LIST_X, \"n1\"], \"class\": \"neutral\"},
  {\"id\": \"lb\", \"run\": [$LIST_X, \"lb\"], \"class\": \"linux-bound\"},
  {\"id\": \"pp\", \"run\": [$LIST_X, \"pp\"], \"class\": \"per-platform\"}
]"
suite_stub "$WORK"
commit_all "$WORK" "units of one list, three classes"
q "$WORK" push origin main
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 0 ] && [ "$(cat "$RECORDS/lb/seen-tree" 2>/dev/null)" = "n1 " ]; then
    pass "on Linux a linux-bound unit shares the tree of a neutral unit of its list"
else fail "Linux classes: rc $RC lb saw [$(cat "$RECORDS/lb/seen-tree" 2>/dev/null)] [$ERR]"; fi
rm -rf "$RECORDS"
LOCAL_CI_PLATFORM=macos run_ci "$WORK"
if [ "$RC" -eq 0 ] && [ -f "$RECORDS/pp/seen-tree" ] && [ -z "$(cat "$RECORDS/pp/seen-tree")" ] \
    && has_line "$OUT" '^unit lb +linux-bound +not-covered '; then
    pass "on macOS a per-platform leg does not share the tree of a neutral unit, whose hosted job is on Linux"
else fail "macOS classes: rc $RC pp saw [$(cat "$RECORDS/pp/seen-tree" 2>/dev/null)] [$OUT]"; fi

echo "--- a failing unit of a group does not stop the next"
new_fixture groupfail "[
  {\"id\": \"fails-first\", \"run\": [$LIST_X, \"fails-first\"], \"class\": \"neutral\"},
  {\"id\": \"after\", \"run\": [$LIST_X, \"after\"], \"class\": \"neutral\"}
]"
suite_stub "$WORK"
commit_all "$WORK" "a failing entry first"
q "$WORK" push origin main
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 1 ] \
    && has_line "$OUT" '^unit fails-first +neutral +failed +[0-9]+s +exit status 1$' \
    && has_line "$OUT" '^unit after +neutral +passed '; then
    pass "after a failing unit the next of its group still runs, and each keeps its own outcome"
else fail "group with a failure: rc $RC [$OUT] [$ERR]"; fi
if [ "$(cat "$RECORDS/after/seen-tree" 2>/dev/null)" = "fails-first " ]; then
    pass "the next unit runs in the tree the failing one left"
else fail "after saw [$(cat "$RECORDS/after/seen-tree" 2>/dev/null)]"; fi
REC=$(record_of "$OUT")
if [ "$(jq -c '[.outcome, (.units[] | [.id, .outcome, .reason, .shared_tree_with])]' "$REC" 2>/dev/null)" = '["failed",["fails-first","failed","exit status 1",null],["after","passed",null,"fails-first"]]' ]; then
    pass "each unit of the group has its own record entry"
else fail "record: [$(jq -c '.units' "$REC" 2>/dev/null)]"; fi
if [ -z "$(ls -A "$XDG_CACHE_HOME/shirabe/local-ci/runs" 2>/dev/null)" ]; then
    pass "the throwaway directory is removed after a grouped run"
else fail "the run left $(ls -A "$XDG_CACHE_HOME/shirabe/local-ci/runs")"; fi

echo "--- a group whose setup fails"
new_fixture groupsetup "[
  {\"id\": \"p\", \"run\": [$LIST_X, \"p\"], \"class\": \"neutral\", \"setup\": [[\"ci/bad-setup.sh\"]]},
  {\"id\": \"r\", \"run\": [$LIST_X, \"r\"], \"class\": \"neutral\", \"setup\": [[\"ci/bad-setup.sh\"]]}
]"
suite_stub "$WORK"
printf '#!/usr/bin/env bash\nmkdir -p "%s"\necho ran >> "%s/bad-setup-runs"\nexit 3\n' "$RECORDS" "$RECORDS" > "$WORK/ci/bad-setup.sh"
chmod +x "$WORK/ci/bad-setup.sh"
commit_all "$WORK" "a setup that fails"
q "$WORK" push origin main
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 13 ] \
    && has_line "$OUT" '^unit p +neutral +not-run +0s +its setup failed, so the unit was not started: ci/bad-setup.sh \(exit status 3\)$' \
    && has_line "$OUT" '^unit r +neutral +not-run +0s +its setup failed, so the unit was not started: ci/bad-setup.sh \(exit status 3\)$' \
    && [ "$(wc -l < "$RECORDS/bad-setup-runs" | tr -d ' ')" = 1 ] && [ ! -e "$RECORDS/p" ] && [ ! -e "$RECORDS/r" ]; then
    pass "a group's setup runs once, and when it fails no unit of the group starts, each saying why"
else fail "group setup failure: rc $RC [$OUT] runs [$(cat "$RECORDS/bad-setup-runs" 2>/dev/null)]"; fi

echo "--- a unit that writes to the repository it runs in"
# Each unit gets a clone of its own, made from a copy no unit is given. The
# first unit writes everything a later git command would read from the
# repository: hooks with the clone's hook guard taken out, a configured
# command, a work tree set elsewhere, attributes, an exclude file, a sparse
# checkout, a skip-worktree bit over an edited file, and an initialised
# submodule. Both units write down what they start from, and the two must be
# the same, byte for byte. The runner's own git never runs in a repository a
# unit wrote to, so a planted hook never sees the runner's variables.
new_fixture planted '[
  {"id": "first", "run": ["ci/first.sh"], "class": "neutral"},
  {"id": "second", "run": ["ci/snapshot.sh", "second"], "class": "neutral"}
]'
PLANTED_SUB="$WORKDIR/planted-sub"
git init -q -b main "$PLANTED_SUB" || exit 2
echo inside > "$PLANTED_SUB/f"
q "$PLANTED_SUB" add -A
q "$PLANTED_SUB" commit -m "submodule"
git -C "$WORK" -c protocol.file.allow=always submodule add -q "$PLANTED_SUB" vendor/sub >/dev/null 2>&1 \
    || { echo "local-ci_test: could not add the fixture's submodule" >&2; exit 2; }
cat > "$WORK/ci/snapshot.sh" <<EOF
#!/usr/bin/env bash
# What a unit starts from: every file of the tree with its checksum, and the
# parts of the repository a later git command reads.
d="$RECORDS/\$1"
mkdir -p "\$d"
{
    echo "== files"
    find . -path ./.git -prune -o -type f -print | LC_ALL=C sort | while IFS= read -r f; do
        printf '%s %s\n' "\$(cksum < "\$f")" "\$f"
    done
    echo "== directories"
    find . -path ./.git -prune -o -type d -print | LC_ALL=C sort
    echo "== config"
    cat .git/config
    echo "== repository"
    ls -A .git | LC_ALL=C sort
    echo "== hooks"
    ls -A .git/hooks 2>/dev/null
    echo "== info"
    ls -A .git/info 2>/dev/null
    echo "== modules"
    ls -A .git/modules 2>/dev/null
    echo "== index"
    git ls-files -v
    echo "== status"
    git status --porcelain
    echo "== top"
    git rev-parse --show-toplevel
} > "\$d/snapshot" 2>&1
EOF
cat > "$WORK/ci/first.sh" <<EOF
#!/usr/bin/env bash
ci/snapshot.sh first || exit 1
p="$RECORDS/first/planted"
mkdir -p .git/hooks .git/info
printf '#!/bin/sh\nenv >> "%s/hook.env"\n' "$RECORDS" > .git/hooks/reference-transaction
chmod +x .git/hooks/reference-transaction
cp .git/hooks/reference-transaction .git/hooks/post-checkout
git config --unset core.hooksPath && echo hooks >> "\$p"
git config core.fsmonitor "\$PWD/.git/hooks/reference-transaction"
echo '*.txt -text' > .git/info/attributes
echo 'left-by-first' > .git/info/exclude
echo '/src/' > .git/info/sparse-checkout
git update-index --skip-worktree src/code.txt && echo skip-worktree >> "\$p"
echo edited > src/code.txt
git -c protocol.file.allow=always submodule update --init -q vendor/sub
[ -f vendor/sub/f ] && [ -d .git/modules ] && echo submodule >> "\$p"
mkdir -p "\$TMPDIR/moved"
git config core.worktree "\$TMPDIR/moved" && echo worktree >> "\$p"
exit 0
EOF
chmod +x "$WORK/ci/first.sh" "$WORK/ci/snapshot.sh"
commit_all "$WORK" "a unit that writes to its repository"
q "$WORK" push origin main
rm -rf "$RECORDS"
LOCAL_CI_PLANTED_SECRET=do-not-leak run_ci "$WORK"
if [ "$(tr '\n' ' ' < "$RECORDS/first/planted" 2>/dev/null)" = "hooks skip-worktree submodule worktree " ]; then
    pass "the first unit planted hooks, a skip-worktree bit, a submodule and another work tree"
else fail "the fixture's first unit did not plant what the case needs: [$(tr '\n' ' ' < "$RECORDS/first/planted" 2>/dev/null)] [$ERR]"; fi
if [ "$RC" -eq 0 ] && [ -s "$RECORDS/first/snapshot" ] && [ -s "$RECORDS/second/snapshot" ] \
    && cmp -s "$RECORDS/first/snapshot" "$RECORDS/second/snapshot"; then
    pass "the next unit starts from the same tree and repository as the first, byte for byte"
else fail "a unit left a trace for the next one: rc $RC [$(diff "$RECORDS/first/snapshot" "$RECORDS/second/snapshot" 2>&1 | sed -n '1,20p')] [$ERR]"; fi
if grep -q '^== hooks$' "$RECORDS/second/snapshot" 2>/dev/null \
    && ! grep -Eq 'reference-transaction|post-checkout|attributes|sparse-checkout|left-by-first|moved|^S ' "$RECORDS/second/snapshot"; then
    pass "no hook, attribute, exclude, sparse checkout, skip-worktree bit, submodule or work tree setting reaches the next unit"
else fail "the second unit's repository holds what the first wrote: [$(cat "$RECORDS/second/snapshot" 2>/dev/null)]"; fi
if ! grep -q 'do-not-leak' "$RECORDS/hook.env" 2>/dev/null; then
    pass "a hook a unit planted never sees the runner's own variables"
else fail "a planted hook ran with the runner's variables: [$(grep -c 'do-not-leak' "$RECORDS/hook.env" 2>/dev/null) leaks]"; fi

echo "--- a read of a unit's changed fields that fails"
# Whether a unit's definition changed is read from the selection with jq. A
# read that fails says nothing either way, so the unit is not run: here a jq
# that fails on exactly that read stands in for one that could not answer.
new_fixture unreadable "$TWO_UNITS"
REAL_JQ=$(command -v jq)
mkdir -p "$WORKDIR/jq-fails"
cat > "$WORKDIR/jq-fails/jq" <<EOF
#!/bin/sh
for a in "\$@"; do
    case "\$a" in *'.[\$i].changed'*) exit 5 ;; esac
done
exec "$REAL_JQ" "\$@"
EOF
chmod +x "$WORKDIR/jq-fails/jq"
rm -rf "$RECORDS"
PATH="$WORKDIR/jq-fails:$PATH" run_ci "$WORK"
if [ "$RC" -eq 13 ] && ! ran one && ! ran two \
    && has_line "$OUT" '^unit selected-unit-1 +unknown +not-run +0s +the fields of the unit could not be read' \
    && has_line "$OUT" '^unit selected-unit-2 +unknown +not-run +0s +the fields of the unit could not be read'; then
    pass "a unit whose changed fields can't be read is not run, exit 13, with the reason"
else fail "a failed read of the changed fields let the unit run under the default branch's definition: rc $RC [$OUT] [$ERR]"; fi
PATH="$WORKDIR/jq-fails:$PATH" run_ci "$WORK" --list
if [ "$RC" -eq 2 ] && ! has_line "$OUT" ' covered '; then
    pass "--list refuses to call a unit covered when its changed fields can't be read"
else fail "--list with an unreadable selection: rc $RC [$OUT] [$ERR]"; fi
# A read that succeeds on a selection holding no such entry answers null too,
# and that null says nothing about the unit: here the same read is given a
# selection of one entry with no fields on its standard input, in place of
# the one the runner writes there. The runner's selection is read to the end
# first, so the runner's writer is never cut off.
mkdir -p "$WORKDIR/jq-empties"
cat > "$WORKDIR/jq-empties/jq" <<EOF
#!/bin/sh
hit=0
for a in "\$@"; do
    case "\$a" in *'.[\$i].changed'*) hit=1 ;; esac
done
[ "\$hit" -eq 1 ] || exec "$REAL_JQ" "\$@"
cat > /dev/null
printf '[{}]\n' | "$REAL_JQ" "\$@"
EOF
chmod +x "$WORKDIR/jq-empties/jq"
rm -rf "$RECORDS"
PATH="$WORKDIR/jq-empties:$PATH" run_ci "$WORK"
if [ "$RC" -eq 13 ] && ! ran one && ! ran two \
    && [ "$(count_lines "$OUT" ' not-run +0s +the fields of the unit could not be read')" -eq 2 ]; then
    pass "a unit whose entry holds no changed fields at all, null or otherwise, is not run"
else fail "a selection entry with no changed key let the unit run: rc $RC [$OUT] [$ERR]"; fi

echo "--- the git state a unit sees"
# The invoking checkout's remote is a mirror whose main is stale, and the
# checkout holds branches of its own. The hub's main has moved on.
new_fixture gitstate '[{"id": "probe", "run": ["ci/probe.sh"], "class": "neutral"}]'
cat > "$WORK/ci/probe.sh" <<EOF
#!/usr/bin/env bash
d="$RECORDS/probe"
mkdir -p "\$d"
git remote get-url origin > "\$d/origin" 2>&1
git for-each-ref --format='%(refname)' > "\$d/refs" 2>&1
git rev-parse --verify --quiet origin/main > "\$d/origin_main" 2>&1
git rev-parse HEAD > "\$d/head" 2>&1
git symbolic-ref -q HEAD > "\$d/branch" 2>&1
echo "\$?" > "\$d/branch_status"
printf '%s\n' "\${TZ-unset}" > "\$d/tz"
date +%Z > "\$d/zone"
EOF
chmod +x "$WORK/ci/probe.sh"
commit_all "$WORK" "probe unit"
q "$WORK" push origin main
MIRROR="$WORKDIR/gitstate-mirror/acme/widget.git"
mkdir -p "$WORKDIR/gitstate-mirror/acme"
git clone -q --bare "$BARE" "$MIRROR" || exit 2
q "$WORK" remote set-url origin "$MIRROR"
q "$WORK" fetch origin
q "$WORK" branch scratch
q "$WORK" tag v-local
q "$WORK" checkout -b topic
echo topic > "$WORK/docs/guide.txt"
commit_all "$WORK" "topic"
q "$WORK" push -u origin topic
ADVANCE="$WORKDIR/gitstate-advance"
git clone -q "$BARE" "$ADVANCE" || exit 2
echo advanced > "$ADVANCE/src/code.txt"
commit_all "$ADVANCE" "advance main"
q "$ADVANCE" push origin main
HUB_MAIN=$(git -C "$ADVANCE" rev-parse HEAD)
STALE_MAIN=$(git -C "$WORK" rev-parse main)
rm -rf "$RECORDS"
TZ=America/New_York run_ci "$WORK"
if [ "$RC" -eq 0 ] && [ "$(cat "$RECORDS/probe/origin" 2>/dev/null)" = "$BARE" ]; then
    pass "origin in the tested tree is the URL the default branch was fetched from"
else fail "origin in the tested tree is [$(cat "$RECORDS/probe/origin" 2>/dev/null)], the developer's own remote, and not the repository a hosted run checks out from ($BARE): rc $RC [$ERR]"; fi
if [ "$(cat "$RECORDS/probe/origin_main" 2>/dev/null)" = "$HUB_MAIN" ] && [ "$HUB_MAIN" != "$STALE_MAIN" ]; then
    pass "origin/main is the default branch's commit the run merged, not the checkout's stale main"
else fail "origin/main in the tested tree is [$(cat "$RECORDS/probe/origin_main" 2>/dev/null)], want $HUB_MAIN as a hosted run has it (the stale local main is $STALE_MAIN)"; fi
if [ "$(cat "$RECORDS/probe/refs" 2>/dev/null)" = "refs/remotes/origin/main" ]; then
    pass "no branch or tag of the invoking checkout is in the tested tree"
else fail "the tested tree holds refs a hosted run's checkout does not: [$(tr '\n' ' ' < "$RECORDS/probe/refs" 2>/dev/null)]"; fi
# git symbolic-ref -q exits 1, printing nothing, when HEAD is detached.
if [ "$(cat "$RECORDS/probe/head" 2>/dev/null)" = "$(sed -n 's/^local-ci: merge commit //p' <<<"$OUT")" ] \
    && [ "$(cat "$RECORDS/probe/branch_status" 2>/dev/null)" = 1 ] && [ ! -s "$RECORDS/probe/branch" ]; then
    pass "the unit still runs on the merge commit, detached"
else fail "the probe unit's HEAD is [$(cat "$RECORDS/probe/head" 2>/dev/null)], on branch [$(cat "$RECORDS/probe/branch" 2>/dev/null)] (status $(cat "$RECORDS/probe/branch_status" 2>/dev/null))"; fi
if [ "$(cat "$RECORDS/probe/tz" 2>/dev/null)" = UTC ] && [ "$(cat "$RECORDS/probe/zone" 2>/dev/null)" = UTC ] \
    && has_line "$OUT" '^local-ci: env TZ=UTC$'; then
    pass "a unit runs in UTC whatever the caller's time zone, and the report prints it"
else fail "the unit's time zone is [$(cat "$RECORDS/probe/tz" 2>/dev/null)] ($(cat "$RECORDS/probe/zone" 2>/dev/null)), the host's and not UTC as on a hosted run"; fi

echo "--- what the report and the record say about the run itself"
REC=$(record_of "$OUT")
RUNNER_ROOT=$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null)
if [ -n "$RUNNER_ROOT" ]; then
    WANT_COMMIT=$(git -C "$RUNNER_ROOT" rev-parse HEAD)
    # Only the runner's own files count: an edit elsewhere in its checkout
    # changes nothing the runner does.
    if [ -n "$(git -C "$RUNNER_ROOT" status --porcelain -- scripts/local-ci.sh scripts/local-ci scripts/check-ci-coverage.sh scripts/ci-coverage-lib.sh skills/work-on/scripts/verification-lib.sh 2>/dev/null)" ]; then WANT_DIRTY=true; else WANT_DIRTY=false; fi
    if [ "$(jq -c '.runner' "$REC")" = "{\"commit\":\"$WANT_COMMIT\",\"uncommitted_changes\":$WANT_DIRTY}" ] \
        && has_line "$OUT" "^local-ci: runner $WANT_COMMIT"; then
        pass "the report and the record name the runner's own commit and whether the runner's own files have uncommitted changes"
    else fail "runner commit: record [$(jq -c '.runner' "$REC")], want $WANT_COMMIT dirty $WANT_DIRTY"; fi
else
    if [ "$(jq -c '.runner' "$REC")" = '{"commit":null,"uncommitted_changes":null}' ]; then
        pass "a runner outside a git checkout records no commit"
    else fail "runner commit outside a checkout: [$(jq -c '.runner' "$REC")]"; fi
fi
if [ "$(jq -r '.host_tools | (.bash | type) + " " + (.git | type)' "$REC")" = "string string" ] \
    && has_line "$OUT" '^local-ci: unpinned bash ' && has_line "$OUT" '^local-ci: unpinned git '; then
    pass "the report and the record hold the versions of bash and git, which no unit pins"
else fail "host tools: [$(jq -c '.host_tools' "$REC")]"; fi
if [ "$(jq -c '.min_free_gb' "$REC")" = '{"gb":5,"from":"runner-default"}' ]; then
    pass "the record holds the free-disk threshold and where it came from, as a fixed token"
else fail "record threshold: [$(jq -c '.min_free_gb' "$REC")]"; fi
if [ "$(jq -r '.maps.default_branch' "$REC")" = "$(git -C "$BARE" rev-parse "main:$MAP")" ] \
    && [ "$(jq -r '.maps.merge_commit' "$REC")" = "$(git -C "$WORK" rev-parse "HEAD:$MAP")" ] \
    && [ "$(jq -r '.maps.default_branch | length' "$REC")" = 40 ]; then
    pass "the record names the two map files the run read, as git names them"
else fail "record maps: [$(jq -c '.maps' "$REC")]"; fi
if [ "$(jq -c '.units_not_selected' "$REC")" = '[]' ] && [ "$(jq -c '[.units[].platform]' "$REC")" = '["linux"]' ]; then
    pass "the record lists no unit as not selected when every declared unit was, and each line names its platform"
else fail "record selection: [$(jq -c '{units_not_selected, units}' "$REC")]"; fi
if [ "$(jq -r '.outcome' "$REC")" = passed ] && [ "$(jq -r '.locale' "$REC")" = "$(sed -n 's/^local-ci: env LC_ALL=//p' <<<"$OUT")" ]; then
    pass "the record holds the outcome passed and the locale the units ran in"
else fail "record outcome and locale: [$(jq -c '{outcome, locale}' "$REC")]"; fi
# An uncommitted edit that raises the threshold in the working copy is
# enforced, and the record says the figure is the working copy's.
jq '.local_ci.min_free_gb = 7' "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
LOCAL_CI_FREE_GB=50 run_ci "$WORK"
REC=$(record_of "$OUT")
if [ "$RC" -eq 0 ] && [ "$(jq -c '.min_free_gb' "$REC")" = '{"gb":7,"from":"working-copy"}' ]; then
    pass "a threshold raised by an uncommitted edit is recorded as the working copy's"
else fail "working-copy threshold: rc $RC [$(jq -c '.min_free_gb' "$REC" 2>/dev/null)] [$ERR]"; fi
q "$WORK" checkout -- "$MAP"

echo "--- no usable map"
new_fixture nomap "$TWO_UNITS"
q "$WORK" checkout -b topic
git -C "$WORK" rm -q "$MAP"
commit_all "$WORK" "no map"
q "$WORK" push -u origin topic
run_ci "$WORK"
case "$RC:$ERR" in
    2:*"no usable map in this checkout"*) pass "a checkout with no map exits 2" ;;
    *) fail "no map: rc $RC [$ERR]" ;;
esac
new_fixture nocoverage "$TWO_UNITS"
jq 'del(.coverage)' "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
commit_all "$WORK" "no coverage"
q "$WORK" push origin main
rm -rf "$RECORDS"
run_ci "$WORK"
case "$RC:$ERR" in
    2:*"no coverage section"*) pass "a map with no coverage section exits 2" ;;
    *) fail "no coverage: rc $RC [$ERR]" ;;
esac
new_fixture badschema "$TWO_UNITS"
jq '.schema = "something-else/v9"' "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
commit_all "$WORK" "bad schema"
q "$WORK" push origin main
run_ci "$WORK"
case "$RC:$ERR" in
    2:*"schema is not shirabe-verification-map/v1"*) pass "a map the library refuses exits 2, with the library's reason" ;;
    *) fail "bad schema: rc $RC [$ERR]" ;;
esac
new_fixture badunit '[{"id": "one", "run": "ci/one.sh", "class": "neutral"}]'
run_ci "$WORK"
case "$RC:$ERR" in
    2:*"unit one: run is not a non-empty array of strings"*) pass "a unit whose run is not an array exits 2, naming the unit" ;;
    *) fail "bad unit: rc $RC [$ERR]" ;;
esac
new_fixture badclass '[{"id": "one", "run": ["ci/one.sh"], "class": "windows"}]'
run_ci "$WORK"
case "$RC:$ERR" in
    2:*"unit one: class is not neutral, per-platform or linux-bound"*) pass "a unit with an unknown class exits 2" ;;
    *) fail "bad class: rc $RC [$ERR]" ;;
esac
# A control character in a `run` element or a `probe` element is refused, NUL
# included, as it is in an `env` value: each becomes an argument of a program.
# shellcheck source=local-ci/units.sh
. "$SCRIPT_DIR/local-ci/units.sh" || exit 2
# units_error <map json>: the message the field rules refuse the map with.
units_error() {
    jq -rn --argjson m "$1" "$LCI_UNITS_DEFS_JQ"'
        try ($m | side_units("map") | $m | side_tools("map") | "") catch .'
}
for esc in '\u0000' '\n' '\t' '\u001b' '\u007f'; do
    GOT=$(units_error '{"coverage": [{"id": "one", "run": ["ci/one.sh", "a'"$esc"'b"]}]}')
    case "$GOT" in
        *"unit one: run holds a control character"*) pass "a run element holding $esc is refused, naming the unit" ;;
        *) fail "run element with $esc: [$GOT]" ;;
    esac
    GOT=$(units_error '{"tools": {"jq": {"version": "1.7", "probe": ["jq", "--vers'"$esc"'ion"]}}}')
    case "$GOT" in
        *"tool jq: probe holds a control character"*) pass "a probe element holding $esc is refused, naming the tool" ;;
        *) fail "probe element with $esc: [$GOT]" ;;
    esac
done
GOT=$(units_error '{"coverage": [{"id": "one", "run": ["ci/one.sh", "two words", "caf\u00e9"]}], "tools": {"jq": {"version": "1.7", "probe": ["jq", "--version"]}}}')
if [ -z "$GOT" ]; then pass "run and probe elements of plain text, spaces and non-ASCII letters included, are accepted"
else fail "plain elements were refused: [$GOT]"; fi
# Which fields of a unit are compared across the two sides: every one but
# `reason`, so a field the rules come to read later is compared without
# anyone adding it to a list.
# unit_changes_of <one side's unit> <the other side's unit>
unit_changes_of() {
    jq -cn --argjson a "$1" --argjson b "$2" "$LCI_UNITS_DEFS_JQ"'$a | unit_changes($b)'
}
GOT=$(unit_changes_of '{"id": "u", "run": ["x"], "later_field": 1, "reason": "one"}' '{"id": "u", "run": ["x"], "later_field": 2, "reason": "another"}')
if [ "$GOT" = '[{"field":"later_field","default_branch":1,"tested_commit":2}]' ]; then
    pass "a field no list names is compared, and reason is not"
else fail "a field added to a unit later is not compared across the two sides: [$GOT]"; fi
GOT=$(unit_changes_of '{"id": "u", "run": ["x"]}' '{"id": "u", "run": ["x"], "only_there": true}')
if [ "$GOT" = '[{"field":"only_there","default_branch":null,"tested_commit":true}]' ]; then
    pass "a field one side alone holds is a difference, absent shown as null"
else fail "a field only the tested commit holds is not compared: [$GOT]"; fi
# The reserved fields count: side_units gives each a value, and a change to
# one is a changed definition.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
GOT=$(jq -cn "$LCI_UNITS_DEFS_JQ"'
    ({coverage: [{id: "u", run: ["x"]}]} | side_units("a")[0]) as $a
    | ({coverage: [{id: "u", run: ["x"], tree_only: false, sliced_by: "SLICE"}]} | side_units("b")[0]) as $b
    | [$a | unit_changes($b)[] | .field]')
if [ "$GOT" = '["tree_only","sliced_by"]' ]; then pass "a change to tree_only or sliced_by is a changed definition"
else fail "reserved fields compared: [$GOT]"; fi
# The effective definition: local_ci.env under the unit's own env, and the pin
# and probe of each tool the unit names.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
GOT=$(jq -cn "$LCI_UNITS_DEFS_JQ"'
    ({coverage: [{id: "u", run: ["x"], tools: ["jq"], env: {"OWN": "1", "BOTH": "unit"}}]} | side_units("a")[0])
    | effective({"SHARED": "s", "BOTH": "shared"}; {"jq": {version: "1.7", probe: ["jq", "--version"]}, "other": {version: "2", probe: ["other"]}})
    | [.env, .tool_pins]')
if [ "$GOT" = '[{"SHARED":"s","BOTH":"unit","OWN":"1"},{"jq":{"version":"1.7","probe":["jq","--version"]}}]' ]; then
    pass "a unit's effective definition holds local_ci.env under its own env and the pins of the tools it names"
else fail "effective definition: [$GOT]"; fi
new_fixture ctrl '[{"id": "one", "run": ["ci/one.sh", "a\tb"], "class": "neutral"}]'
run_ci "$WORK"
case "$RC:$ERR" in
    2:*"unit one: run holds a control character"*) pass "the runner exits 2 on a unit whose run holds a control character" ;;
    *) fail "control character in run: rc $RC [$ERR]" ;;
esac
new_fixture norepo "$TWO_UNITS"
jq 'del(.local_ci)' "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
commit_all "$WORK" "no repository"
q "$WORK" push origin main
run_ci "$WORK"
case "$RC:$ERR" in
    2:*"local_ci.repository"*) pass "a map with no local_ci.repository exits 2, naming the field" ;;
    *) fail "no repository: rc $RC [$ERR]" ;;
esac
# The tested commit names one repository and the checkout pushes to another.
# scripts/local-ci-repository_test.sh has the cases where that other
# repository exists and names itself.
new_fixture mismatch "$TWO_UNITS"
q "$WORK" checkout -b topic
jq '.local_ci.repository = "acme/elsewhere"' "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
commit_all "$WORK" "name another repository"
q "$WORK" push -u origin topic
git clone -q --bare "$BARE" "$HUB/acme/elsewhere.git" || exit 2
rm -rf "$RECORDS"
run_ci "$WORK"
case "$RC:$ERR" in
    2:*"acme/elsewhere"*"acme/widget"*) pass "a commit whose map names another repository than the checkout pushes to exits 2, naming both" ;;
    *) fail "repository mismatch: rc $RC [$ERR]" ;;
esac
if ! ran one && ! ran two; then pass "no unit runs when the repositories disagree"
else fail "a unit ran although the repositories disagree"; fi
NOREPO="$WORKDIR/not-a-repo"
mkdir -p "$NOREPO"
run_ci "$NOREPO"
if [ "$RC" -eq 2 ]; then pass "outside a git checkout the runner exits 2"
else fail "outside a checkout: rc $RC"; fi

echo "--- no selected unit"
new_fixture nothing '[{"id": "code", "run": ["ci/one.sh"], "class": "neutral", "paths": ["src/**"]}]'
q "$WORK" checkout -b topic
echo doc > "$WORK/docs/guide.txt"
commit_all "$WORK" "docs only"
q "$WORK" push -u origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 0 ] && ! ran one && has_line "$OUT" '^local-ci: no unit is selected for this change$'; then
    pass "a change no unit's paths reach runs nothing and exits 0, saying so"
else fail "nothing selected: rc $RC [$OUT]"; fi
REC=$(record_of "$OUT")
if [ "$(jq -r '.outcome' "$REC" 2>/dev/null)" = no-units ] && [ "$(jq -r '.units | length' "$REC")" = 0 ]; then
    pass "the record of a run that selected no unit has the outcome no-units, not passed"
else fail "the record of a run with no unit reads as [$(jq -r '.outcome' "$REC" 2>/dev/null)], which a reader can take for the coverage a hosted run gives"; fi
LOCAL_CI_GITHUB_URL="$WORKDIR/hub-classes" LOCAL_CI_PLATFORM=macos run_ci "$WORKDIR/classes" --unit bound
REC=$(record_of "$OUT")
if [ "$RC" -eq 0 ] && [ "$(jq -r '.outcome' "$REC" 2>/dev/null)" = not-covered ]; then
    pass "the record of a run whose only unit is not covered here has the outcome not-covered"
else fail "all not covered: rc $RC outcome [$(jq -r '.outcome' "$REC" 2>/dev/null)]"; fi
if [ "$(jq -c '[.platform, .units[0].platform]' "$REC" 2>/dev/null)" = '["macos","linux"]' ]; then
    pass "a linux-bound unit's record line answers for linux, on a run that answers for macOS"
else fail "platform of a linux-bound line on macOS: [$(jq -c '[.platform, .units[0].platform]' "$REC" 2>/dev/null)]"; fi

echo "--- path globs a hosted filter reads another way"
for glob in 'src/?.txt' 'src/[ab].txt' '!docs/**' 'src/a]b'; do
    GOT=$(units_error "$(jq -cn --arg g "$glob" '{coverage: [{id: "one", run: ["ci/one.sh"], paths: ["src/**", $g]}]}')")
    case "$GOT" in
        *"unit one: paths holds"*"$glob"*) pass "a paths glob $glob is refused, naming the unit and the glob" ;;
        *) fail "paths glob $glob: [$GOT]" ;;
    esac
done
GOT=$(units_error '{"coverage": [{"id": "one", "run": ["ci/one.sh"], "paths": ["src/**", "*.md", "docs/**/*.txt"]}]}')
if [ -z "$GOT" ]; then pass "globs of names, * and ** are accepted"
else fail "plain globs were refused: [$GOT]"; fi

echo "--- an interrupted run"
new_fixture interrupt '[{"id": "slow", "run": ["ci/slow.sh"], "class": "neutral"}]'
# The unit starts a child and records both pids before it waits.
cat > "$WORK/ci/slow.sh" <<EOF
#!/usr/bin/env bash
mkdir -p "$RECORDS"
sleep 60 &
echo "\$!" > "$RECORDS/slow.child"
echo "\$\$" > "$RECORDS/slow.pid"
wait
EOF
chmod +x "$WORK/ci/slow.sh"
commit_all "$WORK" "slow unit"
q "$WORK" push origin main
rm -rf "$RECORDS"
(cd "$WORK" && exec "$RUNNER" >"$WORKDIR/int.out" 2>"$WORKDIR/int.err") &
RUNNER_PID=$!
n=0
while [ ! -s "$RECORDS/slow.pid" ] && [ "$n" -lt 150 ]; do sleep 0.1; n=$((n + 1)); done
if [ -s "$RECORDS/slow.pid" ]; then
    UNIT_PID=$(cat "$RECORDS/slow.pid")
    CHILD_PID=$(cat "$RECORDS/slow.child")
    kill -TERM "$RUNNER_PID"
    wait "$RUNNER_PID"
    RC=$?
    if [ "$RC" -eq 143 ]; then pass "a run interrupted by SIGTERM exits 143"
    else fail "SIGTERM: rc $RC [$(cat "$WORKDIR/int.err")]"; fi
    n=0
    while { kill -0 "$UNIT_PID" 2>/dev/null || kill -0 "$CHILD_PID" 2>/dev/null; } && [ "$n" -lt 30 ]; do sleep 0.1; n=$((n + 1)); done
    if ! kill -0 "$UNIT_PID" 2>/dev/null && ! kill -0 "$CHILD_PID" 2>/dev/null; then
        pass "the interrupted unit and the process it started are stopped"
    else
        fail "the interrupted unit or its child is still running"
        kill -KILL "$UNIT_PID" "$CHILD_PID" 2>/dev/null
    fi
    if [ -z "$(ls -A "$XDG_CACHE_HOME/shirabe/local-ci/runs" 2>/dev/null)" ]; then
        pass "an interrupted run removes its throwaway directory"
    else fail "the interrupted run left $(ls -A "$XDG_CACHE_HOME/shirabe/local-ci/runs")"; fi
else
    kill -KILL "$RUNNER_PID" 2>/dev/null
    wait "$RUNNER_PID" 2>/dev/null
    fail "the slow unit never started: [$(cat "$WORKDIR/int.err")]"
fi

# The unit's log goes with the throwaway directory, so the interrupted run says
# whether the unit it was running had failed. $1 is what the unit prints before
# the stop, $2 what it prints on being stopped, $3 what the run has to say.
interrupted_unit() { # interrupted_unit <name> <before> <on TERM> <wanted>
    new_fixture "interrupt-$(printf '%s' "$1" | tr ' ' '-')" '[{"id": "slow", "run": ["ci/slow.sh"], "class": "neutral"}]'
    cat > "$WORK/ci/slow.sh" <<EOF
#!/usr/bin/env bash
mkdir -p "$RECORDS"
trap 'echo "$3"; exit 1' TERM
echo "$2"
sleep 60 &
echo "\$\$" > "$RECORDS/slow.pid"
wait
EOF
    chmod +x "$WORK/ci/slow.sh"
    commit_all "$WORK" "slow unit"
    q "$WORK" push origin main
    rm -rf "$RECORDS"
    (cd "$WORK" && exec "$RUNNER" >"$WORKDIR/int.out" 2>"$WORKDIR/int.err") &
    RUNNER_PID=$!
    n=0
    while [ ! -s "$RECORDS/slow.pid" ] && [ "$n" -lt 150 ]; do sleep 0.1; n=$((n + 1)); done
    kill -TERM "$RUNNER_PID"
    wait "$RUNNER_PID"
    if [ "$(grep '^local-ci: stopped while running slow: ' "$WORKDIR/int.err" | tail -1)" = "local-ci: stopped while running slow: $4" ]; then
        pass "an interrupted run, the unit $1: $4"
    else
        fail "an interrupted run, the unit $1: wanted [$4], got [$(cat "$WORKDIR/int.err")]"
    fi
}
interrupted_unit "had failed" "FAIL: case one" "bye" "its output already shows a failure"
if grep -q '^FAIL: case one$' "$WORKDIR/int.err"; then pass "the interrupted run prints the unit's failure line"
else fail "the unit's failure line is lost: [$(cat "$WORKDIR/int.err")]"; fi
interrupted_unit "is a runner whose suite had failed" "ok so far" \
    "FAIL: a_test.sh (still running; had failed before the stop)" "its output already shows a failure"
interrupted_unit "had no failure" "ok so far" "FAIL: case one: the process went away" "its output shows no failure so far"

# A failed unit's quoted output ends on a line of its own even when the unit
# left no final newline: run-verification.sh reads what follows that line.
new_fixture "no-final-newline" '[{"id": "cut", "run": ["ci/cut.sh"], "class": "neutral"}]'
printf '#!/usr/bin/env bash\nprintf "FAIL: case one"\nexit 1\n' > "$WORK/ci/cut.sh"
chmod +x "$WORK/ci/cut.sh"
commit_all "$WORK" "cut unit"
q "$WORK" push origin main
(cd "$WORK" && exec "$RUNNER" >"$WORKDIR/cut.out" 2>"$WORKDIR/cut.err")
if grep -qx 'FAIL: case one' "$WORKDIR/cut.err" && grep -qx -- '--- cut: end of output' "$WORKDIR/cut.err"; then
    pass "quoted output with no final newline still ends on a line of its own"
else
    fail "quoted output with no final newline runs into its end line: [$(cat "$WORKDIR/cut.err")]"
fi

# The other lines run-verification.sh reads from a stopped runner's log, as the
# real runner prints them; its own tests use a stand-in's.
if grep -qx 'local-ci: running cut' "$WORKDIR/cut.err" \
    && grep -qxE -- '--- cut: the last [0-9]+ lines of its output' "$WORKDIR/cut.err" \
    && grep -qE '^unit cut +neutral +failed ' "$WORKDIR/cut.out"; then
    pass "a run prints the lines a stopped run is read from"
else
    fail "a line run-verification.sh reads from a stopped run changed: [$(cat "$WORKDIR/cut.out")] [$(cat "$WORKDIR/cut.err")]"
fi

echo "--- the drift check is part of a run"
# A run in which a unit is declared runs scripts/check-ci-coverage.sh on the merged
# tree before a pass counts, so a commit that edits a hosted step and leaves
# the map alone is not a pass.
case "$(yq --version 2>&1)" in
    *mikefarah/yq*' version v4.'* | *mikefarah/yq*' version 4.'*) HAVE_YQ=1 ;;
    *) HAVE_YQ=0 ;;
esac
new_fixture drift '[{"id": "one", "run": ["ci/one.sh"], "class": "neutral", "reason": "reads text"}]'
mkdir -p "$WORK/.github/workflows"
cat > "$WORK/.github/workflows/ci.yml" <<'EOF'
name: CI
on:
  pull_request:
jobs:
  one:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: ci/one.sh
  other:
    runs-on: ubuntu-latest
    steps:
      - run: echo a job that runs no unit
EOF
commit_all "$WORK" "a hosted workflow that runs the unit"
q "$WORK" push origin main
run_ci "$WORK"
if [ "$RC" -eq 0 ] && has_line "$OUT" '^local-ci: LOCAL_CI_DRIFT_CHECK is set' \
    && [ "$(jq -c '.drift_check.program_overridden' "$(record_of "$OUT")" 2>/dev/null)" = true ]; then
    pass "a run whose drift check is a stand-in says so, in the report and in the record"
else fail "a stand-in drift check is not reported: rc $RC [$OUT] [$ERR]"; fi
run_ci "$WORK" --list
if [ "$RC" -eq 0 ] && ! has_line "$OUT" 'drift check'; then pass "--list runs no drift check"
else fail "--list and the drift check: rc $RC [$OUT]"; fi
unset LOCAL_CI_DRIFT_CHECK
if [ "$HAVE_YQ" -eq 1 ]; then
    run_ci "$WORK"
    REC=$(record_of "$OUT")
    if [ "$RC" -eq 0 ] && has_line "$OUT" '^local-ci: drift check: the hosted workflows and the map agree$' \
        && [ "$(jq -c '[.drift_check.outcome, .drift_check.program_overridden]' "$REC" 2>/dev/null)" = '["agree",false]' ]; then
        pass "a run whose workflows agree with the map says the drift check agreed, and the record holds it"
    else fail "the drift check of an agreeing tree: rc $RC [$OUT] [$ERR]"; fi
    if [ "$RC" -eq 0 ] && has_line "$OUT" '^local-ci: drift check: 1 not covered'; then
        pass "a hosted job that runs no unit is counted as not covered and the run exits 0"
    else fail "a hosted step with no unit fails the run or is not counted: rc $RC [$OUT] [$ERR]"; fi
    q "$WORK" checkout -b topic
    sed -i.bak 's|run: ci/one.sh|run: ci/one.sh --fast|' "$WORK/.github/workflows/ci.yml"
    rm -f "$WORK/.github/workflows/ci.yml.bak"
    commit_all "$WORK" "edit the hosted step only"
    q "$WORK" push -u origin topic
    rm -rf "$RECORDS"
    run_ci "$WORK"
    REC=$(record_of "$OUT")
    if [ "$RC" -eq 17 ]; then pass "a commit that edits only a hosted step makes the run exit 17"
    else fail "a workflow-only edit exits $RC here, want 17; the hosted run starts the edited step: [$OUT] [$ERR]"; fi
    if has_line "$OUT" '^local-ci: drift check: [0-9]+ finding' && has_line "$ERR" 'rule 2: .*ci/one\.sh --fast'; then
        pass "the run names the finding"
    else fail "the finding of a workflow-only edit is not named: [$OUT] [$ERR]"; fi
    if [ "$(jq -c '[.exit_code, .outcome, .drift_check.outcome]' "$REC" 2>/dev/null)" = '[17,"workflows-disagree","findings"]' ] \
        && [ "$(jq -r '.drift_check.findings | length > 0' "$REC")" = true ]; then
        pass "the record holds exit code 17, an outcome word of its own and the findings"
    else fail "record of a workflow-only edit: [$(jq -c '{exit_code, outcome, drift_check}' "$REC" 2>/dev/null)]"; fi
    q "$WORK" checkout main
else
    echo "SKIP: mikefarah yq v4 not on PATH -- the real drift check cannot run"
fi
# A drift check that can't answer is not an agreement.
printf '#!/bin/sh\necho "cannot read" >&2\nexit 2\n' > "$WORKDIR/drift-broken"
chmod +x "$WORKDIR/drift-broken"
export LOCAL_CI_DRIFT_CHECK="$WORKDIR/drift-broken"
run_ci "$WORK"
if [ "$RC" -eq 13 ] && has_line "$OUT" '^local-ci: drift check: not run'; then
    pass "a drift check that could not run leaves the run incomplete, exit 13"
else fail "a drift check that could not run: rc $RC [$OUT] [$ERR]"; fi
# The real check needs mikefarah yq v4. Without it, or with another yq in its
# place, the check is not made: the run says why, the unit still runs, and
# the run is incomplete, not a pass. Neither case needs a yq on this host.
unset LOCAL_CI_DRIFT_CHECK
# A search path with every program of this one but yq: each directory that
# holds a yq is replaced by one of links to everything else in it.
NO_YQ_PATH=""
NO_YQ_N=0
OLD_IFS=$IFS
IFS=:
for d in $PATH; do
    IFS=$OLD_IFS
    [ -n "$d" ] || continue
    if [ -e "$d/yq" ]; then
        NO_YQ_N=$((NO_YQ_N + 1))
        mkdir -p "$WORKDIR/no-yq/$NO_YQ_N"
        for f in "$d"/*; do
            [ "${f##*/}" = yq ] || ln -s "$f" "$WORKDIR/no-yq/$NO_YQ_N/" 2>/dev/null
        done
        d="$WORKDIR/no-yq/$NO_YQ_N"
    fi
    NO_YQ_PATH="${NO_YQ_PATH:+$NO_YQ_PATH:}$d"
done
IFS=$OLD_IFS
# with_path <search path> <checkout>: a run under that search path.
with_path() {
    local was=$PATH
    PATH=$1
    run_ci "$2"
    PATH=$was
}
rm -rf "$RECORDS"
with_path "$NO_YQ_PATH" "$WORK"
REC=$(record_of "$OUT")
if [ "$RC" -eq 13 ] && has_line "$OUT" '^local-ci: drift check: not run: .*yq \(mikefarah v4\) is not on PATH'; then
    pass "with no yq on the search path the drift check is not run, the run says why and exits 13"
else fail "a run with no yq: rc $RC [$OUT] [$ERR]"; fi
if [ "$(jq -c '[.exit_code, .outcome, .drift_check.outcome]' "$REC" 2>/dev/null)" = '[13,"incomplete","not-run"]' ] \
    && [ "$(jq -r '.drift_check.reason | test("yq")' "$REC" 2>/dev/null)" = true ]; then
    pass "the record of a run with no yq is incomplete and holds the reason"
else fail "record of a run with no yq: [$(jq -c '{exit_code, outcome, drift_check}' "$REC" 2>/dev/null)]"; fi
# Another program named yq: the Python wrapper of jq answers --version so.
mkdir -p "$WORKDIR/other-yq"
printf '#!/bin/sh\necho "yq 3.4.3"\n' > "$WORKDIR/other-yq/yq"
chmod +x "$WORKDIR/other-yq/yq"
rm -rf "$RECORDS"
with_path "$WORKDIR/other-yq:$NO_YQ_PATH" "$WORK"
REC=$(record_of "$OUT")
if [ "$RC" -eq 13 ] && has_line "$OUT" '^local-ci: drift check: not run: .*not mikefarah yq v4 \(yq 3\.4\.3\)' \
    && [ "$(jq -c '[.outcome, .drift_check.outcome]' "$REC" 2>/dev/null)" = '["incomplete","not-run"]' ]; then
    pass "with a yq that is not mikefarah yq v4 the drift check is not run, and the run names the yq it found"
else fail "a run with another yq: rc $RC [$OUT] [$ERR]"; fi
export LOCAL_CI_DRIFT_CHECK="$DRIFT_STUB"

echo "--- the drift check when the change selects no unit"
# The unit has `paths`, and its workflow the same path filter. The commit
# edits the unit's hosted step and widens the workflow's filter to reach its
# own change, and touches nothing the unit's paths match: no unit is selected
# here, and the hosted run starts the edited step. The drift check still runs,
# since the merged map declares a unit.
if [ "$HAVE_YQ" -eq 1 ]; then
    unset LOCAL_CI_DRIFT_CHECK
    new_fixture scoped '[{"id": "one", "run": ["ci/one.sh"], "class": "neutral", "reason": "reads text", "paths": ["src/**"]}]'
    mkdir -p "$WORK/.github/workflows"
    cat > "$WORK/.github/workflows/ci.yml" <<'EOF'
name: CI
on:
  pull_request:
    paths:
      - 'src/**'
jobs:
  one:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: ci/one.sh
EOF
    commit_all "$WORK" "a hosted workflow that runs the path-scoped unit"
    q "$WORK" push origin main
    q "$WORK" checkout -b topic
    cat > "$WORK/.github/workflows/ci.yml" <<'EOF'
name: CI
on:
  pull_request:
    paths:
      - 'src/**'
      - '.github/workflows/ci.yml'
jobs:
  one:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: ci/one.sh --fast
EOF
    commit_all "$WORK" "edit the hosted step and widen the workflow's path filter"
    q "$WORK" push -u origin topic
    rm -rf "$RECORDS"
    run_ci "$WORK"
    REC=$(record_of "$OUT")
    if [ "$RC" -eq 17 ] && has_line "$OUT" '^local-ci: no unit is selected for this change$' \
        && has_line "$ERR" '^local-ci: drift check: rule [0-9]+: .*unit one( |$)' && ! ran one; then
        pass "a workflow-only edit that selects no unit still exits 17, naming the declared unit"
    else fail "the drift check is skipped when no unit is selected: rc $RC, want 17 naming unit one: [$OUT] [$ERR]"; fi
    if [ "$(jq -c '[.exit_code, .outcome, .drift_check.outcome, (.units | length)]' "$REC" 2>/dev/null)" = '[17,"workflows-disagree","findings",0]' ]; then
        pass "the record of that run holds exit code 17 and the findings, with no unit line"
    else fail "record of a workflow-only edit that selects no unit: [$(jq -c '{exit_code, outcome, drift_check}' "$REC" 2>/dev/null)]"; fi
    run_ci "$WORK" --list
    if [ "$RC" -eq 0 ] && ! has_line "$OUT" 'drift check'; then pass "--list of that commit still runs no drift check"
    else fail "--list of a commit that selects no unit: rc $RC [$OUT] [$ERR]"; fi
    # The commit takes the unit out of the map and edits its hosted step. The
    # unit's paths don't match the change, so it is not selected, and the
    # merged tree's map declares no unit: the check is still made, with the
    # default branch's units as what is declared.
    new_fixture scopedgone '[{"id": "one", "run": ["ci/one.sh"], "class": "neutral", "reason": "reads text", "paths": ["src/**"]}]'
    mkdir -p "$WORK/.github/workflows"
    cat > "$WORK/.github/workflows/ci.yml" <<'EOF'
name: CI
on:
  pull_request:
    paths:
      - 'src/**'
jobs:
  one:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: ci/one.sh
EOF
    commit_all "$WORK" "a hosted workflow that runs the path-scoped unit"
    q "$WORK" push origin main
    q "$WORK" checkout -b topic
    write_map "$WORK" '[]'
    sed -i.bak 's|run: ci/one.sh|run: ci/one.sh --strict|' "$WORK/.github/workflows/ci.yml"
    rm -f "$WORK/.github/workflows/ci.yml.bak"
    commit_all "$WORK" "remove the unit and edit its hosted step"
    q "$WORK" push -u origin topic
    rm -rf "$RECORDS"
    run_ci "$WORK"
    REC=$(record_of "$OUT")
    if [ "$RC" -eq 17 ] && has_line "$ERR" '^local-ci: drift check: rule 7: unit one is declared by the default branch' \
        && [ "$(jq -c '[.exit_code, .outcome, .drift_check.outcome]' "$REC" 2>/dev/null)" = '[17,"workflows-disagree","findings"]' ]; then
        pass "a commit that removes an unselected unit from the map and edits its hosted step exits 17, naming the unit"
    else fail "a unit the commit removed is not covered and the run passes: rc $RC, want 17 naming unit one: [$OUT] [$ERR]"; fi
    export LOCAL_CI_DRIFT_CHECK="$DRIFT_STUB"
else
    echo "SKIP: mikefarah yq v4 not on PATH -- the real drift check cannot run"
fi

echo "--- a commit that removes a unit the default branch declares"
# The default branch's unit would otherwise run and stand for a hosted job
# the commit no longer declares: removal is a change of the unit's
# definition, and the unit is not run.
new_fixture removed "$TWO_UNITS"
q "$WORK" checkout -b topic
write_map "$WORK" '[{"id": "two", "run": ["ci/two.sh", "--flag", "two words"], "class": "linux-bound"}]'
commit_all "$WORK" "remove a unit"
q "$WORK" push -u origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
REC=$(record_of "$OUT")
if [ "$RC" -eq 16 ] && ! ran one && ran two \
    && has_line "$OUT" '^unit one +neutral +not-run +0s +removed by the tested commit: '; then
    pass "a unit the tested commit removes is not run and the run exits 16, naming it as removed"
else fail "a commit that removes a unit: rc $RC, want 16 with unit one removed: [$OUT] [$ERR]"; fi
if [ "$(jq -c '[.outcome, (.units[] | select(.id == "one") | .definition_changed != null)]' "$REC" 2>/dev/null)" = '["definition-changed",true]' ]; then
    pass "the record holds the removal as a changed definition"
else fail "record of a removed unit: [$(jq -c '{outcome, units}' "$REC" 2>/dev/null)]"; fi
run_ci "$WORK" --list
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit one +neutral +changed +- +removed by the tested commit: '; then
    pass "--list shows a removed unit as changed"
else fail "--list of a removed unit: rc $RC [$OUT] [$ERR]"; fi

echo "--- a probe that names a script of the tree in an argument"
# The probe's program is on the search path and its argument is a script of
# the tested tree, which the commit could edit to print the pinned version.
# A probe starts outside the tree, so the argument reaches no file of it.
new_fixture probearg "$TWO_UNITS"
jq '.tools = {"lint": {"version": "1.0.0", "probe": ["bash", "ci/ver.sh"]}} | .coverage[0].tools = ["lint"]' \
    "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
printf '#!/bin/sh\necho "lint 1.0.0"\n' > "$WORK/ci/ver.sh"
chmod +x "$WORK/ci/ver.sh"
commit_all "$WORK" "a probe that runs a script of the tree through bash"
q "$WORK" push origin main
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 13 ] && ! ran one && ran two && has_line "$OUT" '^unit one +neutral +not-run +0s +tool lint: pinned 1\.0\.0, found none'; then
    pass "a probe whose argument is a script of the tree is not answered by that script, and the unit is not run"
else fail "a script of the tested tree answered for a tool: rc $RC, want 13 with unit one not run: [$OUT] [$ERR]"; fi

echo "--- a probe answer that can't be read"
# The pin is 2.0.0 and the tool answers 1.0.0. A jq that prints nothing for
# the read of that answer and exits 0 leaves no line saying the pin is met,
# which is a failed read and never a met pin.
new_fixture noanswer "$TWO_UNITS"
jq '.tools = {"lint": {"version": "2.0.0", "probe": ["lint-tool", "--version"]}} | .coverage[0].tools = ["lint"]' \
    "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
commit_all "$WORK" "pin a tool"
q "$WORK" push origin main
mkdir -p "$WORKDIR/lint-bin" "$WORKDIR/quiet-jq"
printf '#!/bin/sh\necho "lint 1.0.0"\n' > "$WORKDIR/lint-bin/lint-tool"
chmod +x "$WORKDIR/lint-bin/lint-tool"
REAL_JQ=$(command -v jq)
cat > "$WORKDIR/quiet-jq/jq" <<EOF
#!/bin/sh
for a in "\$@"; do
    case "\$a" in *'not a probe answer'*) exit 0 ;; esac
done
exec "$REAL_JQ" "\$@"
EOF
chmod +x "$WORKDIR/quiet-jq/jq"
rm -rf "$RECORDS"
with_path "$WORKDIR/lint-bin:$PATH" "$WORK"
if [ "$RC" -eq 13 ] && ! ran one && has_line "$OUT" '^unit one +neutral +not-run +0s +tool lint: pinned 2\.0\.0, found 1\.0\.0$'; then
    pass "a tool at another version than its pin leaves the unit not run"
else fail "a tool at another version: rc $RC [$OUT] [$ERR]"; fi
rm -rf "$RECORDS"
with_path "$WORKDIR/quiet-jq:$WORKDIR/lint-bin:$PATH" "$WORK"
if [ "$RC" -eq 13 ] && ! ran one && has_line "$OUT" '^unit one +neutral +not-run +0s +tool lint: its probe answer could not be read'; then
    pass "an empty read of a probe answer leaves the unit not run, exit 13"
else fail "an empty read of a probe answer started the unit: rc $RC, want 13 with unit one not run: [$OUT] [$ERR]"; fi

echo "--- a URL rewrite that answers for the default branch"
# The caller's configuration can rewrite the URL the default branch is read
# from. The run says so and the record holds the URL that answered.
new_fixture rewritten "$TWO_UNITS"
ASKED=https://rewritten.invalid
printf '[url "%s/"]\n\tinsteadOf = %s/\n' "$HUB" "$ASKED" > "$WORKDIR/rewrite-gitconfig"
export LOCAL_CI_GITHUB_URL="$ASKED"
export GIT_CONFIG_GLOBAL="$WORKDIR/rewrite-gitconfig"
run_ci "$WORK"
export GIT_CONFIG_GLOBAL=/dev/null
export LOCAL_CI_GITHUB_URL="$HUB"
REC=$(record_of "$OUT")
if [ "$RC" -eq 0 ] && has_line "$OUT" "^local-ci: a URL rewrite in your git configuration answered for $ASKED/acme/widget.git: the default branch was read from $BARE\$" \
    && [ "$(jq -c '[.default_url, .default_url_effective, .default_url_rewritten]' "$REC" 2>/dev/null)" = "[\"$ASKED/acme/widget.git\",\"$BARE\",true]" ]; then
    pass "a run whose default branch a URL rewrite answered for says so, and the record holds the URL that answered"
else fail "a URL rewrite is not reported: rc $RC [$OUT] [$ERR] [$(jq -c '{default_url, default_url_effective, default_url_rewritten}' "$REC" 2>/dev/null)]"; fi
run_ci "$WORK"
REC=$(record_of "$OUT")
if [ "$RC" -eq 0 ] && ! has_line "$OUT" 'URL rewrite' \
    && [ "$(jq -c '[.default_url_effective, .default_url_rewritten]' "$REC" 2>/dev/null)" = "[\"$BARE\",false]" ]; then
    pass "a run with no rewrite records the URL it asked for as the one that answered"
else fail "a run with no rewrite: rc $RC [$(jq -c '{default_url, default_url_effective, default_url_rewritten}' "$REC" 2>/dev/null)]"; fi

echo "--- uncommitted changes to the drift check are the runner's own"
# The drift check and its reader decide exit 17, and the suite list's readers
# decide which commands count as changed, so an uncommitted edit to any of
# them is an edit to the runner. A copy of the runner in a checkout of its
# own, with one of them edited.
RUNNER_COPY="$WORKDIR/runner-copy"
mkdir -p "$RUNNER_COPY/scripts/lib" "$RUNNER_COPY/skills/work-on/scripts"
cp "$SCRIPT_DIR/local-ci.sh" "$SCRIPT_DIR/check-ci-coverage.sh" "$SCRIPT_DIR/ci-coverage-lib.sh" "$RUNNER_COPY/scripts/"
cp -R "$SCRIPT_DIR/local-ci" "$RUNNER_COPY/scripts/local-ci"
cp "$SCRIPT_DIR/lib/suite-run.sh" "$SCRIPT_DIR/lib/suite-skip.sh" "$RUNNER_COPY/scripts/lib/"
cp "$SCRIPT_DIR/../skills/work-on/scripts/verification-lib.sh" "$SCRIPT_DIR/../skills/work-on/scripts/verification-changed.sh" \
    "$RUNNER_COPY/skills/work-on/scripts/"
git init -q -b main "$RUNNER_COPY" || exit 2
commit_all "$RUNNER_COPY" "the runner"
new_fixture runnerdirty "$TWO_UNITS"
# runner_copy_run: a run by the copy, leaving OUT, RC and DIRTY, what the
# record says about the copy's own files.
runner_copy_run() {
    OUT=$(cd "$WORK" && "$RUNNER_COPY/scripts/local-ci.sh" 2>"$WORKDIR/stderr")
    RC=$?
    DIRTY=$(jq -c '.runner.uncommitted_changes' "$(record_of "$OUT")" 2>/dev/null)
}
runner_copy_run
if [ "$DIRTY" = false ] && ! has_line "$OUT" 'with uncommitted changes'; then
    pass "a committed copy of the runner records no uncommitted change"
else fail "a committed copy of the runner: rc $RC [$OUT] [$(cat "$WORKDIR/stderr")]"; fi
for own in scripts/check-ci-coverage.sh scripts/ci-coverage-lib.sh scripts/lib/suite-run.sh scripts/lib/suite-skip.sh \
    skills/work-on/scripts/verification-changed.sh; do
    echo "# edited" >> "$RUNNER_COPY/$own"
    runner_copy_run
    if [ "$DIRTY" = true ] && has_line "$OUT" "with uncommitted changes to the runner's own files\$"; then
        pass "an uncommitted edit to $own is recorded as a change to the runner's own files"
    else fail "an uncommitted edit to $own is not counted as the runner's: rc $RC [$(jq -c '.runner' "$(record_of "$OUT")" 2>/dev/null)]"; fi
    q "$RUNNER_COPY" checkout -- "$own"
done

echo "--- a tool probe that is a script of the tree"
# A probe written as a path inside the tree is the tested commit's own script
# answering for a tool, so the map is refused, on either side.
# with_probe <checkout> <probe json>: pins the tool `lint` with that probe and
# has the first unit name it.
with_probe() {
    jq --argjson probe "$2" '.tools = {"lint": {"version": "1.0.0", "probe": $probe}} | .coverage[0].tools = ["lint"]' \
        "$1/$MAP" > "$1/$MAP.new" && mv "$1/$MAP.new" "$1/$MAP"
    printf '#!/bin/sh\necho "lint 1.0.0"\n' > "$1/ci/probe.sh"
    chmod +x "$1/ci/probe.sh"
}
new_fixture treeprobe "$TWO_UNITS"
with_probe "$WORK" '["ci/probe.sh", "--version"]'
commit_all "$WORK" "a probe in the tree"
q "$WORK" push origin main
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 2 ] && ! ran one && has_line "$ERR" 'the default branch map: tool lint: probe .*ci/probe\.sh.*path inside the tested tree'; then
    pass "a default branch whose tool probe is a tree-relative path is refused, and no unit runs"
else fail "a tree-relative probe on the default branch: rc $RC [$OUT] [$ERR]"; fi
new_fixture treeprobe2 "$TWO_UNITS"
q "$WORK" checkout -b topic
with_probe "$WORK" '["./ci/probe.sh"]'
commit_all "$WORK" "a probe in the tree"
q "$WORK" push -u origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 2 ] && ! ran one && has_line "$ERR" 'the tested commit map: tool lint: probe .*ci/probe\.sh.*path inside the tested tree'; then
    pass "a tested commit whose tool probe is a tree-relative path is refused too"
else fail "a tree-relative probe in the tested commit: rc $RC [$OUT] [$ERR]"; fi

echo "--- a commit that adds a key the runner does not know to a unit"
new_fixture unknownkey "$TWO_UNITS"
q "$WORK" checkout -b topic
write_map "$WORK" '[
  {"id": "one", "run": ["ci/one.sh"], "class": "neutral", "reason": "reads text", "shard": 2},
  {"id": "two", "run": ["ci/two.sh", "--flag", "two words"], "class": "linux-bound"}
]'
commit_all "$WORK" "a key of a later schema"
q "$WORK" push -u origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 16 ] && ! ran one && ran two \
    && has_line "$OUT" '^unit one +neutral +not-run +0s +definition changed by the tested commit: shard: default branch absent, tested commit 2$'; then
    pass "an unknown key on a unit is compared, not dropped: the unit is reported as changed"
else fail "a commit that adds an unknown key to a unit changed nothing: rc $RC [$OUT] [$ERR]"; fi

echo "--- a map larger than one command-line argument may be"
# Linux caps a single argument at 128 KiB. Forty units, each with a 4000-byte
# reason and a setup argument as long, make the units well past that, and the
# selected units too, so a run that handed either to jq as an argument would
# fail with "Argument list too long". The map is written by jq from a pad
# given as an argument, since the coverage itself is too large to pass.
new_fixture bigmap "$TWO_UNITS"
PAD=$(printf '%4000s' '' | tr ' ' x)
jq -n --arg pad "$PAD" '{
    schema: "shirabe-verification-map/v1",
    commands: {"noop": {"run": ["true"]}},
    entries: [],
    default: ["noop"],
    coverage: [range(40) | {id: "big\(.)", run: ["ci/one.sh"], class: "neutral",
                            reason: $pad, setup: [["ci/two.sh", $pad]]}],
    local_ci: {repository: "acme/widget"}
}' > "$WORK/$MAP"
commit_all "$WORK" "a large map"
q "$WORK" push origin main
MAP_BYTES=$(wc -c < "$WORK/$MAP" | tr -d ' ')
rm -rf "$RECORDS"
run_ci "$WORK"
REC=$(record_of "$OUT")
if [ "$MAP_BYTES" -gt 262144 ] && [ "$RC" -eq 0 ] && ! has_line "$ERR" 'Argument list too long' \
    && [ "$(count_lines "$OUT" '^unit big[0-9]+ +neutral +passed ')" -eq 40 ] \
    && [ "$(jq '.units | length' "$REC" 2>/dev/null)" = 40 ]; then
    pass "a map of forty units past the argument limit runs every unit and writes the record"
else fail "a map of $MAP_BYTES bytes: rc $RC [$(tail -n 3 <<<"$OUT")] [$(tail -n 5 <<<"$ERR")]"; fi

echo "--- a pinned tool the host lacks is provisioned"
# A tool missing on the host, or at another version, is obtained by the
# pin's route for this machine: here a file:// download of a tar.gz built
# below, which LOCAL_CI_PROVISION_FILE_URLS lets a test use in place of an
# https URL. Nothing here touches the network.
# host_key: the key of this machine's downloads, from uname, as the runner
# reads it.
host_key() {
    local os arch
    case "$(uname -s)" in Linux) os=linux ;; Darwin) os=darwin ;; *) os=other ;; esac
    case "$(uname -m)" in x86_64|amd64) arch=x86_64 ;; arm64|aarch64) arch=arm64 ;; *) arch=other ;; esac
    printf '%s-%s\n' "$os" "$arch"
}
HOST_KEY=$(host_key)
# other_key: a platform key the map can name that is not this machine's.
if [ "$HOST_KEY" = darwin-x86_64 ]; then OTHER_KEY=linux-x86_64; else OTHER_KEY=darwin-x86_64; fi
# sha_of <file>
sha_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum < "$1" | awk '{ print $1 }'
    else shasum -a 256 < "$1" | awk '{ print $1 }'; fi
}
case "$HOST_KEY" in
    linux-x86_64|darwin-arm64|darwin-x86_64) PROV_OK=1 ;;
    *) PROV_OK=0 ;;
esac
if [ "$PROV_OK" -eq 0 ]; then
    echo "SKIP: this machine ($HOST_KEY) has no platform key a provision route can name"
else
# The fixture tool: a script printing its version, packed as pkg/bin/faketool
# in a tar.gz, and the same script on its own for a single-file download.
PROV_SRC="$WORKDIR/prov-src"
mkdir -p "$PROV_SRC/pkg/bin" "$PROV_SRC/old/bin" "$PROV_SRC/wrong/pkg/bin"
printf '#!/bin/sh\necho "faketool 2.0.0"\n' > "$PROV_SRC/pkg/bin/faketool"
printf '#!/bin/sh\necho "faketool 1.0.0"\n' > "$PROV_SRC/old/bin/faketool"
printf '#!/bin/sh\necho "faketool 1.5.0"\n' > "$PROV_SRC/wrong/pkg/bin/faketool"
chmod +x "$PROV_SRC/pkg/bin/faketool" "$PROV_SRC/old/bin/faketool" "$PROV_SRC/wrong/pkg/bin/faketool"
mkdir -p "$WORKDIR/prov-dl"
tar -czf "$WORKDIR/prov-dl/faketool.tar.gz" -C "$PROV_SRC" pkg
tar -czf "$WORKDIR/prov-dl/wrong.tar.gz" -C "$PROV_SRC/wrong" pkg
PROV_URL="file://$WORKDIR/prov-dl/faketool.tar.gz"
PROV_SHA=$(sha_of "$WORKDIR/prov-dl/faketool.tar.gz")
WRONG_SHA=$(sha_of "$WORKDIR/prov-dl/wrong.tar.gz")
PROV_CACHE="$XDG_CACHE_HOME/shirabe/local-ci/tools/fake-2.0.0-$HOST_KEY"

# prov_fixture <name> <tools json>: a fixture whose unit `one` names the tool
# `fake` and records which faketool it found and what it printed.
prov_fixture() {
    new_fixture "$1" "$TWO_UNITS"
    jq --argjson tools "$2" '.tools = $tools | .coverage[0].tools = [($tools | keys[0])]' \
        "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
    cat > "$WORK/ci/one.sh" <<EOF
#!/usr/bin/env bash
d="$RECORDS/one"
mkdir -p "\$d"
echo 0 > "\$d/argc"
command -v faketool > "\$d/which"
faketool --version > "\$d/version"
printf '%s\n' "\$PATH" > "\$d/path"
EOF
    chmod +x "$WORK/ci/one.sh"
    commit_all "$WORK" "pin a provisioned tool"
    q "$WORK" push origin main
}
# fake_tools <url> <sha256> [<platform key>]: the pin of `fake` at 2.0.0 with
# a download of the archive for that platform (this machine's by default).
fake_tools() {
    jq -n --arg url "$1" --arg sha "$2" --arg key "${3:-$HOST_KEY}" \
        '{fake: {version: "2.0.0", probe: ["faketool", "--version"],
                 provision: {($key): {url: $url, sha256: $sha, bin: "pkg/bin"}}}}'
}

rm -rf "$PROV_CACHE"
prov_fixture provision "$(fake_tools "$PROV_URL" "$PROV_SHA")"
rm -rf "$RECORDS"
# The host carries faketool 1.0.0, off the pin.
export LOCAL_CI_PROVISION_FILE_URLS=1
with_path "$PROV_SRC/old/bin:$PATH" "$WORK"
REC=$(record_of "$OUT")
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit one +neutral +passed ' \
        && [ "$(cat "$RECORDS/one/version" 2>/dev/null)" = "faketool 2.0.0" ]; then
    pass "a tool at another version on the host is provisioned from its route, and the unit runs with the pinned version"
else fail "provisioning a tool the host has at another version: rc $RC [$OUT] [$ERR] [$(cat "$RECORDS/one/version" 2>/dev/null)]"; fi
case "$(cat "$RECORDS/one/which" 2>/dev/null)" in
    "$PROV_SRC"/*|"") fail "the unit found faketool at [$(cat "$RECORDS/one/which" 2>/dev/null)], not the provisioned copy" ;;
    *) case "$(cat "$RECORDS/one/path" 2>/dev/null)" in
           "$(dirname "$(cat "$RECORDS/one/which")")":*) pass "the provisioned tool's directory is first on the unit's search path, ahead of the host's copy" ;;
           *) fail "the provisioned directory is not first on the unit's PATH: [$(cat "$RECORDS/one/path" 2>/dev/null)]" ;;
       esac ;;
esac
if has_line "$OUT" "^local-ci: tool fake 2\\.0\\.0: provisioned from file://.*faketool\\.tar\\.gz \\(downloaded by this run; .*the host has 1\\.0\\.0\\)$"; then
    pass "the report says the tool was provisioned, from which URL, and what the host has"
else fail "the report's tool line: [$OUT]"; fi
if [ "$(jq -c '.tools.fake | [.source, .found, .host_found, .provisioned_from, .provision_cached]' "$REC" 2>/dev/null)" \
        = "[\"provisioned\",\"2.0.0\",\"1.0.0\",\"$PROV_URL\",false]" ]; then
    pass "the record says the tool was provisioned, from which URL, by a download of this run"
else fail "the record's tools: [$(jq -c '.tools' "$REC" 2>/dev/null)]"; fi
# shellcheck disable=SC2012 # one named directory, read for its mode
PROV_MODE=$(LC_ALL=C ls -ld "$PROV_CACHE" 2>/dev/null | cut -c1-10)
if [ -f "$PROV_CACHE/download" ] && [ "$(sha_of "$PROV_CACHE/download")" = "$PROV_SHA" ] \
        && [ "$PROV_MODE" = drwx------ ]; then
    pass "the download is kept in the cache, per tool, version and platform, in a directory of mode 0700"
else fail "the cache at $PROV_CACHE: [$(ls -la "$PROV_CACHE" 2>&1)]"; fi

echo "--- a second run uses the cached download"
# The source is gone, so a run that downloaded again would fail.
mv "$WORKDIR/prov-dl/faketool.tar.gz" "$WORKDIR/prov-dl/faketool.tar.gz.away"
rm -rf "$RECORDS"
with_path "$PROV_SRC/old/bin:$PATH" "$WORK"
REC=$(record_of "$OUT")
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit one +neutral +passed ' \
        && [ "$(cat "$RECORDS/one/version" 2>/dev/null)" = "faketool 2.0.0" ] \
        && has_line "$OUT" '^local-ci: tool fake 2\.0\.0: provisioned from .*\(a cached download;' \
        && [ "$(jq -c '.tools.fake.provision_cached' "$REC" 2>/dev/null)" = true ]; then
    pass "a second run provisions from the cache and downloads nothing"
else fail "a second run with the source gone: rc $RC [$OUT] [$ERR]"; fi

echo "--- a tampered cached download is refused"
printf 'x' >> "$PROV_CACHE/download"
rm -rf "$RECORDS"
with_path "$PROV_SRC/old/bin:$PATH" "$WORK"
if [ "$RC" -eq 13 ] && ! ran one \
        && has_line "$OUT" '^unit one +neutral +not-run +0s +tool fake: pinned 2\.0\.0, found 1\.0\.0, and it could not be provisioned: the cached download .* has the sha256 digest [0-9a-f]{64}, and the map pins [0-9a-f]{64}: it is refused'; then
    pass "a cached download that no longer matches its sha256 is refused, and the unit is not run"
else fail "a tampered cache: rc $RC [$OUT] [$ERR]"; fi
mv "$WORKDIR/prov-dl/faketool.tar.gz.away" "$WORKDIR/prov-dl/faketool.tar.gz"
rm -rf "$PROV_CACHE"

echo "--- a download whose digest differs from the pin"
prov_fixture provbad "$(fake_tools "$PROV_URL" "$(printf '%064d' 0)")"
rm -rf "$RECORDS"
with_path "$PROV_SRC/old/bin:$PATH" "$WORK"
if [ "$RC" -eq 13 ] && ! ran one \
        && has_line "$OUT" "^unit one +neutral +not-run +0s +tool fake: pinned 2\\.0\\.0, found 1\\.0\\.0, and it could not be provisioned: the download of file://.* has the sha256 digest $PROV_SHA, and the map pins $(printf '%064d' 0)\$" \
        && [ ! -e "$PROV_CACHE/download" ]; then
    pass "a download whose sha256 differs from the pin leaves the unit not run, names both digests, and is not kept"
else fail "a bad digest: rc $RC [$OUT] [$ERR]"; fi

echo "--- a provisioned copy that prints another version"
rm -rf "$PROV_CACHE"
prov_fixture provwrong "$(fake_tools "file://$WORKDIR/prov-dl/wrong.tar.gz" "$WRONG_SHA")"
rm -rf "$RECORDS"
with_path "$PROV_SRC/old/bin:$PATH" "$WORK"
if [ "$RC" -eq 13 ] && ! ran one \
        && has_line "$OUT" '^unit one +neutral +not-run +0s +tool fake: pinned 2\.0\.0, found 1\.0\.0, and it could not be provisioned: the copy provisioned from file://.*wrong\.tar\.gz answers 1\.5\.0$'; then
    pass "a provisioned copy whose probe prints another version than the pin leaves the unit not run"
else fail "a provisioned copy off the pin: rc $RC [$OUT] [$ERR]"; fi
rm -rf "$PROV_CACHE"

echo "--- no download for this platform"
prov_fixture provother "$(fake_tools "$PROV_URL" "$PROV_SHA" "$OTHER_KEY")"
rm -rf "$RECORDS"
with_path "$PROV_SRC/old/bin:$PATH" "$WORK"
if [ "$RC" -eq 13 ] && ! ran one \
        && has_line "$OUT" "^unit one +neutral +not-run +0s +tool fake: pinned 2\\.0\\.0, found 1\\.0\\.0, and it could not be provisioned: the map gives it no download for $HOST_KEY\$" \
        && [ ! -e "$PROV_CACHE" ]; then
    pass "a tool whose route has no download for this platform leaves the unit not run, saying so"
else fail "no download for this platform: rc $RC [$OUT] [$ERR]"; fi

echo "--- an https route is required outside tests"
unset LOCAL_CI_PROVISION_FILE_URLS
rm -rf "$RECORDS"
with_path "$PROV_SRC/old/bin:$PATH" "$WORK"
if [ "$RC" -eq 2 ] && ! ran one && has_line "$ERR" 'tool fake: provision\.[a-z0-9_-]+\.url is not an https URL'; then
    pass "a file:// route is refused when LOCAL_CI_PROVISION_FILE_URLS is not set"
else fail "a file:// route without the test override: rc $RC [$OUT] [$ERR]"; fi
export LOCAL_CI_PROVISION_FILE_URLS=1

echo "--- a route the tested commit adds is not used"
# The default branch pins fake with no route; the tested commit adds one. A
# route picks the binary that answers for the pin, so it is read from the
# default branch alone: the unit is not run, as before routes, and nothing is
# downloaded.
rm -rf "$PROV_CACHE"
new_fixture provcommit "$TWO_UNITS"
jq '.tools = {fake: {version: "2.0.0", probe: ["faketool", "--version"]}} | .coverage[0].tools = ["fake"]' \
    "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
commit_all "$WORK" "pin fake with no route"
q "$WORK" push origin main
jq --argjson tools "$(fake_tools "$PROV_URL" "$PROV_SHA")" '.tools = $tools' \
    "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
commit_all "$WORK" "add a provision route for fake"
COMMIT_ID=$(git -C "$WORK" rev-parse HEAD)
rm -rf "$RECORDS"
WAS_PATH=$PATH
PATH="$PROV_SRC/old/bin:$PATH"
run_ci "$WORK" --commit "$COMMIT_ID" --unpushed
PATH=$WAS_PATH
REC=$(record_of "$OUT")
if [ "$RC" -eq 13 ] && ! ran one \
        && has_line "$OUT" '^unit one +neutral +not-run +0s +tool fake: pinned 2\.0\.0, found 1\.0\.0$' \
        && has_line "$OUT" '^local-ci: tool fake 2\.0\.0: the host has 1\.0\.0, and the map gives it no provision route$' \
        && [ ! -e "$PROV_CACHE" ] \
        && [ "$(jq -c '.tools.fake | [.source, .provisioned_from]' "$REC" 2>/dev/null)" = '[null,null]' ]; then
    pass "a provision route only the tested commit adds is not used: the unit is not run and nothing is downloaded"
else fail "a route the tested commit adds: rc $RC [$OUT] [$ERR]"; fi

echo "--- a rustup route"
# rustc is provisioned by `rustup toolchain install <version> --profile
# minimal`. LOCAL_CI_RUSTUP stands in for the rustup the runner would look
# for, so no real rustup, and no network, is reached.
RUSTUP_DIR="$WORKDIR/fake-rustup"
mkdir -p "$RUSTUP_DIR"
cat > "$RUSTUP_DIR/rustup" <<EOF
#!/bin/sh
[ "\$*" = "toolchain install 9.9.9 --profile minimal" ] || exit 3
touch "$RUSTUP_DIR/installed"
EOF
cat > "$RUSTUP_DIR/fakerustc" <<EOF
#!/bin/sh
[ -f "$RUSTUP_DIR/installed" ] || { echo "error: toolchain '9.9.9' is not installed" >&2; exit 1; }
echo "rustc 9.9.9 (fake)"
EOF
chmod +x "$RUSTUP_DIR/rustup" "$RUSTUP_DIR/fakerustc"
RUSTC_TOOLS='{"rustc": {"version": "9.9.9", "probe": ["fakerustc", "+9.9.9", "--version"], "provision": {"rustup": {"toolchain": "9.9.9"}}}}'
new_fixture rustup "$TWO_UNITS"
jq --argjson tools "$RUSTC_TOOLS" '.tools = $tools | .coverage[0].tools = ["rustc"]' \
    "$WORK/$MAP" > "$WORK/$MAP.new" && mv "$WORK/$MAP.new" "$WORK/$MAP"
commit_all "$WORK" "pin rustc with a rustup route"
q "$WORK" push origin main
rm -rf "$RECORDS"
LOCAL_CI_RUSTUP=/nonexistent/rustup
export LOCAL_CI_RUSTUP
run_ci "$WORK"
if [ "$RC" -eq 13 ] && ! ran one \
        && has_line "$OUT" '^unit one +neutral +not-run +0s +tool rustc: pinned 9\.9\.9, found none \(.*\), and it could not be provisioned: its route is rustup, and no rustup is on the unit.s search path or in CARGO_HOME/bin$'; then
    pass "a rustc unit whose toolchain is missing is not run when there is no rustup"
else fail "a rustup route with no rustup: rc $RC [$OUT] [$ERR]"; fi
rm -rf "$RECORDS"
LOCAL_CI_RUSTUP="$RUSTUP_DIR/rustup"
run_ci "$WORK"
REC=$(record_of "$OUT")
if [ "$RC" -eq 0 ] && has_line "$OUT" '^unit one +neutral +passed ' && [ -f "$RUSTUP_DIR/installed" ] \
        && [ "$(jq -c '.tools.rustc | [.source, .provisioned_from]' "$REC" 2>/dev/null)" = "[\"provisioned\",\"$RUSTUP_DIR/rustup toolchain install 9.9.9 --profile minimal\"]" ]; then
    pass "a rustc unit runs once rustup installs the pinned toolchain, and the record says so"
else fail "a rustup route with rustup: rc $RC [$OUT] [$ERR]"; fi
unset LOCAL_CI_RUSTUP
unset LOCAL_CI_PROVISION_FILE_URLS
fi

echo "--- the runner's own shape"
HELP=$("$RUNNER" --help 2>&1)
RC=$?
if [ "$RC" -eq 0 ] && has_line "$HELP" '^Exit codes:$' && has_line "$HELP" '^ +--list '; then
    pass "--help prints the options and the exit codes, and exits 0"
else fail "--help: rc $RC"; fi
# The header's list is the statuses the runner exits with by its own choice.
LISTED=$(sed -n '/^Exit codes:$/,/^$/s/^ *\([0-9][0-9]*\) *- .*/\1/p' <<<"$HELP" | sort -n | tr '\n' ' ')
if [ "$LISTED" = "0 1 2 10 11 12 13 14 15 16 17 " ]; then pass "--help lists the exit codes 0, 1, 2 and 10 to 17"
else fail "--help lists the exit codes [$LISTED]"; fi
if has_line "$HELP" '^Signals:$' && has_line "$HELP" '130 or 143'; then
    pass "--help says what an interrupted run exits with"
else fail "--help does not name the statuses of an interrupted run"; fi
LIBRARY_CALLS=0
for fn in verification_map_load verification_map_validate verification_map_select verification_exec verification_exec_stop verification_exec_resolve; do
    grep -Eq "(^|[^A-Za-z_])$fn( |\$)" "$RUNNER" && LIBRARY_CALLS=$((LIBRARY_CALLS + 1))
done
if [ "$LIBRARY_CALLS" -eq 6 ] && grep -q 'verification-lib.sh' "$RUNNER"; then
    pass "the runner sources verification-lib.sh and calls its loader, validator, selector and execution"
else fail "the runner calls $LIBRARY_CALLS of the library's six functions"; fi
if ! grep -Eq 'set -m|ps -A -o pgid=|def glob_re' "$RUNNER" "$SCRIPT_DIR/local-ci/tree.sh"; then
    pass "the runner copies none of the library's process-group or glob code"
else fail "the runner holds a copy of library code"; fi

echo
echo "local-ci_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" = 0 ]
