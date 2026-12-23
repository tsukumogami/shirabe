#!/usr/bin/env bash
# local-ci-pre-push_test.sh -- does the pre-push hook `shirabe install-hooks`
# installs hand a local run's sign-off to the poster only when a record of the
# pushed commit agrees, and never block, slow or print on a push?
#
# Each case builds a scratch repository with a bare one standing in for the
# remote, at a path ending in acme/widget.git, so the remote names the
# repository the records name. scripts/local-ci-pre-push.sh is copied in as
# .git/hooks/pre-push with a stub poster beside it as shirabe-local-ci-post:
# the stub sleeps, then writes its arguments to a marker file, so a case can
# tell that the poster started, that it started detached (the push returned
# before the stub woke) and what it was handed. Records are written under a
# scratch XDG_STATE_HOME, where the runner and the verification run keep
# them. Nothing reaches GitHub: the remote is a local path and no gh is
# involved.
#
# Usage: local-ci-pre-push_test.sh
# Exit codes: 0 all pass, 1 any failed.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
HOOK="$SCRIPT_DIR/local-ci-pre-push.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

command -v jq >/dev/null || { echo "local-ci-pre-push_test: jq is required" >&2; exit 1; }
command -v git >/dev/null || { echo "local-ci-pre-push_test: git is required" >&2; exit 1; }
if [ ! -f "$HOOK" ]; then
    echo "FAIL: the hook $HOOK does not exist"
    echo "local-ci-pre-push_test: 0 passed, 1 failed"
    exit 1
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/local-ci-pre-push-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export HOME="$T/home"
export XDG_STATE_HOME="$T/state"
mkdir -p "$HOME" || exit 1

N=0
# new_repo: a scratch repository with one commit and the hook installed, in
# $REPO, its remote in $REMOTE, the stub's marker at $MARK; HEAD_SHA is its
# head. The state directory starts empty.
new_repo() {
    N=$((N+1))
    rm -rf "$XDG_STATE_HOME"
    REMOTE="$T/r$N/acme/widget.git"
    REPO="$T/w$N"
    MARK="$T/mark$N"
    mkdir -p "$REMOTE" "$REPO" || exit 1
    git init -q --bare "$REMOTE" || exit 1
    git -C "$REPO" init -q -b main || exit 1
    git -C "$REPO" config user.name Test
    git -C "$REPO" config user.email test@example.invalid
    git -C "$REPO" config commit.gpgsign false
    printf 'x\n' >"$REPO/f"
    git -C "$REPO" add f
    git -C "$REPO" commit -q -m initial || exit 1
    git -C "$REPO" remote add origin "$REMOTE"
    HEAD_SHA=$(git -C "$REPO" rev-parse HEAD)
    cp "$HOOK" "$REPO/.git/hooks/pre-push" || exit 1
    chmod 755 "$REPO/.git/hooks/pre-push"
    # The stub poster: sleeps past the push, then writes what it was handed.
    cat >"$REPO/.git/hooks/shirabe-local-ci-post" <<STUB
#!/usr/bin/env bash
sleep 3
printf '%s\n' "\$@" >"$MARK.tmp"
mv "$MARK.tmp" "$MARK"
STUB
    chmod 755 "$REPO/.git/hooks/shirabe-local-ci-post"
}

# record <path> <sha> <drift outcome> [<repository> [<platform override>]]: a
# v1 record with one passed unit and one failed.
record() {
    mkdir -p "$(dirname "$1")" || exit 1
    jq -n --arg sha "$2" --arg drift "$3" --arg repo "${4:-acme/widget}" --arg po "${5:-}" '
        {schema: "shirabe-local-ci-record/v1", started_at: "2026-01-02T03:04:05Z",
         outcome: "failed", commit: $sha, commit_pushed: false, repository: $repo,
         github_url_overridden: false,
         platform: "linux", platform_override: (if $po == "" then null else $po end),
         default_branch: "main", default_commit: ("b" * 40), merge_commit: ("c" * 40),
         maps: {default_branch: ("d" * 40), merge_commit: ("e" * 40)},
         drift_check: {outcome: $drift, findings: [], reason: null, program_overridden: false},
         units: [{id: "lint", platform: "linux", class: "neutral", outcome: "passed",
                  duration_secs: 1, reason: null, definition_changed: null, shared_tree_with: null},
                 {id: "unit-tests", platform: "linux", class: "neutral", outcome: "failed",
                  duration_secs: 2, reason: "exit 1", definition_changed: null, shared_tree_with: null}]}' >"$1"
}

# push: pushes main quietly; OUT holds everything printed, RC the exit, SECS
# how long it took.
push() {
    local t0
    t0=$(date +%s)
    OUT=$(git -C "$REPO" push -q origin main 2>&1)
    RC=$?
    SECS=$(($(date +%s) - t0))
}

# wait_mark <secs>: true once the marker exists, false at the bound.
wait_mark() {
    local i=0
    while [ "$i" -lt "$1" ]; do
        [ -f "$MARK" ] && return 0
        sleep 1
        i=$((i+1))
    done
    [ -f "$MARK" ]
}

LOGREL=.git/shirabe/local-ci-post.log

# --- no record ---------------------------------------------------------------
new_repo
push
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then pass "no record: the push succeeds and nothing is printed"
else fail "no record: rc=$RC output=[$OUT]"; fi
if [ "$(git -C "$REMOTE" rev-parse main)" = "$HEAD_SHA" ]; then pass "no record: the commit reached the remote"
else fail "no record: the remote does not hold the commit"; fi
if ! wait_mark 4; then pass "no record: no poster started"
else fail "no record: the poster started"; fi
if grep -q "no record" "$REPO/$LOGREL"; then pass "no record: the log says so"
else fail "no record: the log holds [$(cat "$REPO/$LOGREL" 2>&1)]"; fi

# --- a record whose drift check disagreed ------------------------------------
new_repo
record "$XDG_STATE_HOME/shirabe/local-ci/records/20260102T030405Z-${HEAD_SHA:0:12}-1.json" "$HEAD_SHA" findings
push
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then pass "drift findings: the push succeeds and nothing is printed"
else fail "drift findings: rc=$RC output=[$OUT]"; fi
if ! wait_mark 4; then pass "drift findings: no poster started"
else fail "drift findings: the poster started for a record whose drift check disagreed"; fi

# --- a record made under a test override -------------------------------------
new_repo
record "$XDG_STATE_HOME/shirabe/local-ci/records/20260102T030405Z-${HEAD_SHA:0:12}-1.json" "$HEAD_SHA" agree acme/widget macos
push
if [ "$RC" -eq 0 ] && [ -z "$OUT" ] && ! wait_mark 4; then pass "platform override: nothing started, nothing printed"
else fail "platform override: rc=$RC output=[$OUT] or the poster started"; fi

# --- a record of another commit ----------------------------------------------
new_repo
record "$XDG_STATE_HOME/shirabe/local-ci/records/20260102T030405Z-${HEAD_SHA:0:12}-1.json" "$(printf 'f%.0s' $(seq 40))" agree
push
if [ "$RC" -eq 0 ] && [ -z "$OUT" ] && ! wait_mark 4; then pass "another commit's record: nothing started"
else fail "another commit's record: rc=$RC output=[$OUT] or the poster started"; fi

# --- a record of another repository ------------------------------------------
new_repo
record "$XDG_STATE_HOME/shirabe/local-ci/records/20260102T030405Z-${HEAD_SHA:0:12}-1.json" "$HEAD_SHA" agree acme/other
push
if [ "$RC" -eq 0 ] && [ -z "$OUT" ] && ! wait_mark 4; then pass "another repository's record: nothing started"
else fail "another repository's record: rc=$RC output=[$OUT] or the poster started"; fi

# --- a passing record ----------------------------------------------------------
new_repo
REC="$XDG_STATE_HOME/shirabe/local-ci/records/20260102T030405Z-${HEAD_SHA:0:12}-1.json"
record "$REC" "$HEAD_SHA" agree
push
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then pass "passing record: the push succeeds and nothing is printed"
else fail "passing record: rc=$RC output=[$OUT]"; fi
if [ "$SECS" -lt 3 ]; then pass "passing record: the push returned before the poster finished (${SECS}s)"
else fail "passing record: the push took ${SECS}s, waiting on the poster"; fi
if [ ! -f "$MARK" ] && wait_mark 10; then pass "passing record: the poster ran on, detached, after the hook returned"
else fail "passing record: the poster never finished, or finished before the push returned"; fi
# The log as git names the git directory, which on macOS resolves a
# temporary directory's symbolic link.
WANT=$(printf '%s\n%s\n%s' "$HEAD_SHA" "$REC" "$(git -C "$REPO" rev-parse --absolute-git-dir)/shirabe/local-ci-post.log")
if [ "$(cat "$MARK" 2>/dev/null)" = "$WANT" ]; then pass "passing record: the poster got the sha, the record and the log"
else fail "passing record: the poster got [$(cat "$MARK" 2>/dev/null)]"; fi

# --- the verification run's copy ---------------------------------------------
new_repo
REC="$XDG_STATE_HOME/shirabe/verification/some-run/$HEAD_SHA/local-ci.json"
record "$REC" "$HEAD_SHA" agree
push
if [ "$RC" -eq 0 ] && [ -z "$OUT" ] && wait_mark 10 && [ "$(sed -n 2p "$MARK")" = "$REC" ]; then
    pass "verification copy: found, and the poster started"
else fail "verification copy: rc=$RC output=[$OUT] marker=[$(cat "$MARK" 2>/dev/null)]"; fi

# --- the poster missing --------------------------------------------------------
new_repo
record "$XDG_STATE_HOME/shirabe/local-ci/records/20260102T030405Z-${HEAD_SHA:0:12}-1.json" "$HEAD_SHA" agree
rm -f "$REPO/.git/hooks/shirabe-local-ci-post"
push
if [ "$RC" -eq 0 ] && [ -z "$OUT" ] && grep -q "poster is missing" "$REPO/$LOGREL"; then
    pass "poster missing: the push succeeds silently and the log says why"
else fail "poster missing: rc=$RC output=[$OUT]"; fi

# --- the hook run by hand, on input it can't use -----------------------------
new_repo
HOUT=$(printf 'garbage\nrefs/heads/x 0000000000000000000000000000000000000000 refs/heads/x %s\n' "$HEAD_SHA" \
    | (cd "$REPO" && bash .git/hooks/pre-push origin "$REMOTE") 2>&1)
HRC=$?
if [ "$HRC" -eq 0 ] && [ -z "$HOUT" ] && ! wait_mark 2; then pass "bad input and a deleted ref: exit 0, nothing printed, nothing started"
else fail "bad input: rc=$HRC output=[$HOUT]"; fi
HOUT=$(printf 'refs/heads/main %s refs/heads/main 0\n' "$HEAD_SHA" \
    | (cd "$T" && bash "$REPO/.git/hooks/pre-push" origin "$REMOTE") 2>&1)
HRC=$?
if [ "$HRC" -eq 0 ] && [ -z "$HOUT" ]; then pass "outside a repository: exit 0, nothing printed"
else fail "outside a repository: rc=$HRC output=[$HOUT]"; fi

# --- the log stays bounded -----------------------------------------------------
new_repo
mkdir -p "$REPO/.git/shirabe"
seq 1 60000 >"$REPO/$LOGREL"
push
LINES=$(wc -l <"$REPO/$LOGREL" | tr -d ' ')
if [ "$RC" -eq 0 ] && [ "$LINES" -le 510 ]; then pass "an oversized log is cut back ($LINES lines)"
else fail "the log was not cut back: $LINES lines"; fi

echo "local-ci-pre-push_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
