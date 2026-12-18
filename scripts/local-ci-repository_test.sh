#!/usr/bin/env bash
# local-ci-repository_test.sh -- which repository's default branch does
# scripts/local-ci.sh merge a commit with, and can the commit choose it?
#
# The repository is the one the invoking checkout pushes to, read from its
# remote's push URL, which a commit can't edit. The map's
# `local_ci.repository` is a cross-check: a map that names another
# repository, on the default branch or in the tested commit, stops the run.
# Every case runs against fixture repositories and never the network: a
# directory stands in for GitHub through LOCAL_CI_GITHUB_URL, holding
# <directory>/<owner>/<name>.git.
#
# Usage: local-ci-repository_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/suite-skip.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
RUNNER="$SCRIPT_DIR/local-ci.sh"

for tool in git jq awk sed; do
    command -v "$tool" >/dev/null 2>&1 || { echo "local-ci-repository_test: $tool is not on PATH" >&2; exit 2; }
done

# The runner refuses to run as root, so as root there is nothing here to run.
if [ "$(id -u)" = 0 ]; then
    suite_skip "local-ci-repository_test.sh runs the runner, which refuses to run as root"
fi

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/local-ci-repository-test.XXXXXX") || exit 2
WORKDIR=$(CDPATH='' cd "$WORKDIR" && pwd -P) || exit 2
trap 'rm -rf "$WORKDIR"' EXIT

# Nothing of the caller's git, home or runner settings reaches a case.
unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_TEMPLATE_DIR
unset LOCAL_CI_SLOTS LOCAL_CI_UID LOCAL_CI_FREE_GB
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

RECORDS="$WORKDIR/records"
STATE_DIR="$XDG_STATE_HOME/shirabe/local-ci"
MAP=.claude/shirabe-extensions/verification-map.json

# q <dir> <git arguments>: git there, quietly; a failure fails the setup.
q() {
    local dir=$1
    shift
    git -C "$dir" "$@" >/dev/null 2>&1 || { echo "local-ci-repository_test: setup failed in $dir: git $*" >&2; exit 2; }
}

# unit_script <checkout> <name>: a unit at ci/<name>.sh that records that it
# ran, and the first parent of the commit it ran on, under $RECORDS/<name>.
unit_script() {
    mkdir -p "$1/ci"
    cat > "$1/ci/$2.sh" <<EOF
#!/usr/bin/env bash
mkdir -p "$RECORDS/$2"
git rev-parse HEAD^1 > "$RECORDS/$2/parent1" 2>/dev/null
echo "unit $2 ran"
EOF
    chmod +x "$1/ci/$2.sh"
}

# write_map <checkout> <local_ci json>
write_map() {
    mkdir -p "$1/$(dirname "$MAP")"
    jq -n --argjson local_ci "$2" '{
        schema: "shirabe-verification-map/v1",
        commands: {"noop": {"run": ["true"]}},
        entries: [],
        default: ["noop"],
        coverage: [{"id": "one", "run": ["ci/one.sh"], "class": "neutral", "reason": "reads text"}],
        local_ci: $local_ci
    }' > "$1/$MAP"
}

# new_fixture <name> <local_ci json>: a hub repository acme/widget whose main
# holds the map and one passing unit, and a clone of it. Sets HUB, BARE and
# WORK.
new_fixture() {
    HUB="$WORKDIR/hub-$1"
    export LOCAL_CI_GITHUB_URL="$HUB"
    BARE="$HUB/acme/widget.git"
    WORK="$WORKDIR/$1"
    rm -rf "$RECORDS"
    mkdir -p "$HUB/acme" "$WORK"
    git init -q --bare -b main "$BARE" || exit 2
    git init -q -b main "$WORK" || exit 2
    write_map "$WORK" "$2"
    unit_script "$WORK" one
    echo base > "$WORK/code.txt"
    q "$WORK" add -A
    q "$WORK" commit -m "base"
    q "$WORK" remote add origin "$BARE"
    q "$WORK" push -u origin main
}

# run_ci <checkout> [arguments]: leaves OUT (stdout), ERR (stderr) and RC.
run_ci() {
    local dir=$1
    shift
    OUT=$(cd "$dir" && "$RUNNER" "$@" 2>"$WORKDIR/stderr")
    RC=$?
    ERR=$(cat "$WORKDIR/stderr")
}

ran() { [ -d "$RECORDS/$1" ]; }
# record: the path of the newest record file.
record() {
    # shellcheck disable=SC2012 # names the runner made, sorted by time
    ls -t "$STATE_DIR/records"/*.json 2>/dev/null | sed -n '1p'
}

echo "--- the record and the report name the repository and the URL fetched"
new_fixture plain '{"repository": "acme/widget"}'
run_ci "$WORK"
REC=$(record)
if [ "$RC" -eq 0 ] && [ -n "$REC" ] && [ "$(jq -r '.repository' "$REC")" = acme/widget ]; then
    pass "the record holds the repository the checkout pushes to"
else fail "record repository: rc $RC [$(jq -c '.repository' "$REC" 2>/dev/null)] [$ERR]"; fi
if [ -n "$REC" ] && [ "$(jq -r '.default_url' "$REC")" = "$BARE" ]; then
    pass "the record holds the URL the default branch was fetched from"
else fail "record default_url: [$(jq -c '.default_url' "$REC" 2>/dev/null)], fetched $BARE"; fi
if [ -n "$REC" ] && [ "$(jq -r '.github_url_overridden' "$REC")" = true ]; then
    pass "the record says the GitHub URL was overridden"
else fail "record github_url_overridden: [$(jq -c '.github_url_overridden' "$REC" 2>/dev/null)]"; fi
if grep -Eq '^local-ci: .*LOCAL_CI_GITHUB_URL' <<<"$OUT" && grep -Fq -- "$HUB" <<<"$OUT"; then
    pass "the report says the URL is overridden, and shows it"
else fail "the report does not show the overridden URL: [$OUT]"; fi

echo "--- a commit whose map names another repository"
# A second repository that names itself, with a default branch of its own: the
# branch a crafted commit would have the run merge with.
new_fixture crafted '{"repository": "acme/widget"}'
ELSEWHERE="$HUB/acme/elsewhere.git"
git clone -q --bare "$BARE" "$ELSEWHERE" || exit 2
SCRATCH="$WORKDIR/crafted-elsewhere"
git clone -q "$ELSEWHERE" "$SCRATCH" || exit 2
write_map "$SCRATCH" '{"repository": "acme/elsewhere"}'
q "$SCRATCH" add -A
q "$SCRATCH" commit -m "name itself"
q "$SCRATCH" push origin main
ELSEWHERE_MAIN=$(git -C "$SCRATCH" rev-parse HEAD)
q "$WORK" checkout -b topic
write_map "$WORK" '{"repository": "acme/elsewhere"}'
q "$WORK" add -A
q "$WORK" commit -m "name another repository"
q "$WORK" push -u origin topic
rm -rf "$RECORDS"
run_ci "$WORK"
if [ "$RC" -eq 2 ] && ! ran one; then
    pass "a commit whose map names another repository is refused, and no unit runs"
else
    fail "the tested commit chooses the authoritative repository: rc $RC, unit ran on parent [$(cat "$RECORDS/one/parent1" 2>/dev/null)], the other repository's main is $ELSEWHERE_MAIN [$ERR]"
fi
case "$ERR" in
    *acme/elsewhere*acme/widget*|*acme/widget*acme/elsewhere*) pass "the refusal names both repositories" ;;
    *) fail "the refusal does not name both repositories: [$ERR]" ;;
esac
if ! grep -Fq -- "$ELSEWHERE_MAIN" <<<"$OUT"; then pass "the other repository's default branch is never reported as merged with"
else fail "the run merged with the other repository's default branch: [$OUT]"; fi
# The same commit named with --ref and with --commit is refused too.
run_ci "$WORK" --ref topic
if [ "$RC" -eq 2 ] && ! ran one; then pass "--ref on that branch is refused"
else fail "--ref: rc $RC [$ERR]"; fi
run_ci "$WORK" --commit HEAD --unpushed
if [ "$RC" -eq 2 ] && ! ran one; then pass "--commit on that commit is refused"
else fail "--commit: rc $RC [$ERR]"; fi

echo "--- a default branch whose map names another repository"
new_fixture defaultside '{"repository": "acme/renamed"}'
run_ci "$WORK"
if [ "$RC" -eq 2 ] && ! ran one; then pass "a default branch whose map names another repository is refused"
else fail "default side: rc $RC [$ERR]"; fi
case "$ERR" in
    *acme/renamed*acme/widget*|*acme/widget*acme/renamed*) pass "that refusal names both repositories" ;;
    *) fail "that refusal does not name both repositories: [$ERR]" ;;
esac

echo "--- the working tree's map decides nothing"
new_fixture worktree '{"repository": "acme/widget"}'
write_map "$WORK" '{"repository": "acme/elsewhere"}'
run_ci "$WORK"
if [ "$RC" -eq 0 ] && ran one && [ "$(cat "$RECORDS/one/parent1")" = "$(git -C "$BARE" rev-parse main)" ]; then
    pass "an uncommitted edit of the map's repository changes nothing: the run merges with the pushed-to repository"
else fail "uncommitted edit: rc $RC [$ERR]"; fi

echo "--- a checkout with no remote"
new_fixture noremote '{"repository": "acme/widget"}'
q "$WORK" remote remove origin
rm -rf "$RECORDS"
run_ci "$WORK" --commit HEAD --unpushed
if [ "$RC" -eq 2 ] && ! ran one && grep -q 'remote' <<<"$ERR"; then
    pass "--commit in a checkout with no remote exits 2: there is no repository to merge with"
else fail "no remote: rc $RC [$ERR]"; fi

echo
echo "local-ci-repository_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" = 0 ]
