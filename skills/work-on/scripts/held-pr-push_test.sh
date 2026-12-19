#!/usr/bin/env bash
# held-pr-push_test.sh -- an issue-backed /work-on publishes to the pull
# request its setup took the unit by, and never opens a second one.
#
# held-pr-push.sh's cases: no work/held_pr prints held=none and pushes
# nothing; a held pull request is re-checked and HEAD pushed to its branch,
# printing its URL; a yield (held-check exit 4) pushes nothing; a malformed
# work/held_pr exits 2.
#
# Then the flow over the held gh stand-in and the file-backed koto from
# execute's held-testlib.sh, in a real checkout with a local bare origin:
# held-take.sh at setup opens the draft on the work branch, the run commits,
# held-pr-push.sh pushes, and the agent's gh pr edit and gh pr ready rewrite
# and ready it. Exactly one gh pr create runs, and the body closes the issue.
#
# Usage: held-pr-push_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq and git. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
HELD="$HERE/../../execute/scripts/held"
. "$HELD/held-testlib.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }
check() { # check <name> <condition...>
    local n="$1"; shift
    if "$@"; then ok "$n"; else bad "$n" "out=[$OUT] rc=$RC err=[$(tr '\n' ' ' <<<"$ERR")]"; fi
}
has() { grep -qxF -- "$1" <<<"$OUT"; }
rc_is() { [ "$RC" = "$1" ]; }
creates() { grep -c '^pr create' "$GH_DB.calls" | tr -d ' '; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "FAIL: git is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-pr-push-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN" "$WORK/cases"
held_koto_stub "$BIN"
# held-check stand-in for the unit cases: exits HELD_CHECK_RC, printing the
# lines a yield prints.
cat >"$BIN/held-check" <<'EOF'
#!/usr/bin/env bash
case "${HELD_CHECK_RC:-0}" in
    0) echo state=held ;;
    4) echo state=withdrawn; echo yielded_to=o/r#19; echo "next=the unit is held by o/r#19" ;;
    *) echo "next=check again" ;;
esac
exit "${HELD_CHECK_RC:-0}"
EOF
chmod +x "$BIN/held-check"
export PATH="$HELD/testdata:$BIN:$PATH"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_NOSYSTEM=1 HELD_RETRY_DELAY=0 HELD_NOW=1767225600

A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
TIP=1111111111111111111111111111111111111111
TREE=2222222222222222222222222222222222222222
S=work-on-5

new_case() { # new_case <name> -- a clone of o/r on feature/5-export
    CASE="$WORK/cases/$1"
    rm -rf "$CASE"; mkdir -p "$CASE"
    export KST="$CASE/koto" GH_DB="$CASE/db.json"
    : >"$GH_DB.calls"; : >"$GH_DB.writes"
    jq -n --arg tip "$TIP" --arg tree "$TREE" '{
        login: "octo", now: "2026-01-01T00:00:00Z", here: "o/r", next_pr: 20,
        repos: {"o/r": {default_branch: "main"}},
        issues: {"o/r#5": {title: "Export the report", assignees: [], parent: null}},
        prs: [], branches: {"o/r": {main: $tip}}, commits: {($tip): {tree: $tree}}, race: [], fail: []}' >"$GH_DB"
    git init -q --bare -b main "$CASE/origin.git"
    git init -q -b main "$CASE/clone"
    printf '# r\n' >"$CASE/clone/README.md"
    git -C "$CASE/clone" add README.md && git -C "$CASE/clone" commit -q -m initial
    git -C "$CASE/clone" remote add origin "$CASE/origin.git"
    git -C "$CASE/clone" push -q origin main
    git -C "$CASE/origin.git" symbolic-ref HEAD refs/heads/main
    git -C "$CASE/clone" checkout -q -b feature/5-export
    held_seed "$S" fleet_id "$A"
}
in_clone() { # in_clone <command...>
    RC=0
    OUT=$(cd "$CASE/clone" && SHIRABE_HELD_PR=on "$@" 2>"$CASE/err") || RC=$?
    ERR=$(cat "$CASE/err")
}
commit_work() {
    printf 'impl\n' >"$CASE/clone/impl.txt"
    git -C "$CASE/clone" add impl.txt && git -C "$CASE/clone" commit -q -m "feat: export the report"
}
remote_tip() { git -C "$CASE/origin.git" rev-parse -q --verify "refs/heads/$1"; }
push() { in_clone env HELD_CHECK_BIN="$BIN/held-check" bash "$HERE/held-pr-push.sh" --session "$S"; }

# --- held-pr-push.sh ---------------------------------------------------------

new_case none
commit_work
push
check "no work/held_pr: held=none, nothing pushed" eval 'rc_is 0 && [ "$OUT" = held=none ] && [ -z "$(remote_tip feature/5-export)" ]'

new_case pushed
commit_work
held_seed "$S" work/held_pr o/r#20
HELD_CHECK_RC=0 push
check "a held pull request: HEAD pushed to its branch, its URL printed" eval 'rc_is 0 && has held=pushed && has url=https://github.com/o/r/pull/20 && [ "$(remote_tip feature/5-export)" = "$(git -C "$CASE/clone" rev-parse HEAD)" ]'

new_case yielded
commit_work
held_seed "$S" work/held_pr o/r#20
HELD_CHECK_RC=4 push
check "a yield: exit 4 with yielded_to=, nothing pushed" eval 'rc_is 4 && has yielded_to=o/r#19 && grep -q "^next=" <<<"$OUT" && [ -z "$(remote_tip feature/5-export)" ]'

new_case malformed
held_seed "$S" work/held_pr "not a pull request"
push
check "a malformed work/held_pr: exit 2 with a next= line" eval 'rc_is 2 && grep -q "^next=" <<<"$OUT"'

check "the unit cases wrote nothing to GitHub" eval '! grep -qE "^pr (create|edit|close|ready)" "$GH_DB.calls"'

# --- the flow: one pull request from the take to the ready ------------------

new_case flow
in_clone bash "$HELD/held-take.sh" --session "$S" --issue o/r#5 --repo o/r
check "flow: setup takes the unit on the work branch" eval 'rc_is 0 && has held=ready && has pr=o/r#20'
check "flow: the draft is on the work branch" eval 'jq -e ".prs[] | select(.number == 20) | .headRefName == \"feature/5-export\" and .isDraft" "$GH_DB" >/dev/null'
commit_work
in_clone bash "$HERE/held-pr-push.sh" --session "$S"
check "flow: the push lands on the held pull request's branch" eval 'rc_is 0 && has url=https://github.com/o/r/pull/20 && [ "$(remote_tip feature/5-export)" = "$(git -C "$CASE/clone" rev-parse HEAD)" ]'
printf 'Exports the report.\n\nFixes #5\n' >"$CASE/body.md"
in_clone gh pr edit https://github.com/o/r/pull/20 --body-file "$CASE/body.md"
in_clone gh pr ready https://github.com/o/r/pull/20
check "flow: the pull request is ready and closes the issue" eval 'jq -e ".prs[] | select(.number == 20) | (.isDraft | not) and (.body | test(\"Fixes #5\"))" "$GH_DB" >/dev/null'
check "flow: exactly one gh pr create" eval '[ "$(creates)" = 1 ]'
check "flow: nothing written names a tool, a fleet or a run" eval '! grep -qiE "shirabe|koto|niwa|$A|fleet" "$GH_DB.writes"'

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
