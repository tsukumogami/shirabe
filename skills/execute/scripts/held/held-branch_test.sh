#!/usr/bin/env bash
# held-branch_test.sh -- /execute adopts the branch of the pull request
# /scope held, and a unit keeps one pull request from its take to /execute's
# first push.
#
# held-branch.sh's cases: the setting off, a branch other than session/, and
# no held pull request each leave the checkout as it was; a held pull request
# moves it onto docs/<slug>, caught up with origin's, the session/ branch
# untouched; several or can't-tell stop with exit 3; a conflict is undone and
# exits 4.
#
# Then the whole flow over the held gh stand-in (testdata/gh) and the
# file-backed koto from held-testlib.sh, in a real checkout with a local bare
# origin: held-take.sh at /scope's setup opens the draft, /scope's publish
# (publish-scoping-pr.sh) pushes the documents and rewrites its body,
# held-branch.sh and adopt-or-create-pr.sh at /execute's setup adopt it, and
# push-and-record.sh pushes. Exactly one gh pr create runs, and the pull
# request's body still closes the issue.
#
# Usage: held-branch_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq and git. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
ROOT=$(CDPATH='' cd "$HERE/../../../.." && pwd)
. "$HERE/held-testlib.sh"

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
# closers: the numbers of the open pull requests whose closing links name
# o/r#5, as the issue's own closing references would list them.
closers() { jq -r '[.prs[] | select(.state == "OPEN" and ((.closes // []) | index("o/r#5"))) | .number] | join(" ")' "$GH_DB"; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "FAIL: git is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-branch-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN" "$WORK/cases"
held_koto_stub "$BIN"
export PATH="$HERE/testdata:$BIN:$PATH"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_NOSYSTEM=1 HELD_RETRY_DELAY=0 HELD_NOW=1767225600

A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
TIP=1111111111111111111111111111111111111111
TREE=2222222222222222222222222222222222222222
EX=execute-export

new_case() { # new_case <name> [<jq filter>] -- a clone of o/r on session/0a1b2c3d
    CASE="$WORK/cases/$1"
    rm -rf "$CASE"; mkdir -p "$CASE"
    export KST="$CASE/koto" GH_DB="$CASE/db.json"
    : >"$GH_DB.calls"; : >"$GH_DB.writes"
    jq -n --arg tip "$TIP" --arg tree "$TREE" '{
        login: "octo", now: "2026-01-01T00:00:00Z", here: "o/r", next_pr: 20,
        repos: {"o/r": {default_branch: "main"}},
        issues: {"o/r#5": {title: "Export the report", assignees: [], parent: null}},
        prs: [], branches: {"o/r": {main: $tip}}, commits: {($tip): {tree: $tree}}, race: [], fail: []}' \
        | jq "${2:-.}" >"$GH_DB"
    git init -q --bare -b main "$CASE/origin.git"
    git init -q -b main "$CASE/clone"
    printf '# r\n' >"$CASE/clone/README.md"
    git -C "$CASE/clone" add README.md && git -C "$CASE/clone" commit -q -m initial
    git -C "$CASE/clone" remote add origin "$CASE/origin.git"
    git -C "$CASE/clone" push -q origin main
    git -C "$CASE/origin.git" symbolic-ref HEAD refs/heads/main
    git -C "$CASE/clone" checkout -q -b session/0a1b2c3d
    held_seed "$EX" fleet_id "$A"
    held_seed "$EX" repos o/r
}
in_clone() { # in_clone <setting> <command...>
    local setting="$1"; shift
    RC=0
    OUT=$(cd "$CASE/clone" && SHIRABE_HELD_PR="$setting" "$@" 2>"$CASE/err") || RC=$?
    ERR=$(cat "$CASE/err")
}
adopt() { in_clone "$1" bash "$HERE/held-branch.sh" adopt --session "$EX" --plan-slug export --repo o/r; }
branch() { git -C "$CASE/clone" symbolic-ref --short HEAD; }
# held_pr <n> -- origin's docs/export is main plus an empty start commit, with
# the fleet's open draft <n> on it.
held_pr() {
    local sc
    sc=$(git -C "$CASE/clone" commit-tree "main^{tree}" -p main -m "chore: start work on #5")
    git -C "$CASE/clone" push -q origin "$sc:refs/heads/docs/export"
    jq --argjson n "$1" '.prs += [{repo: "o/r", number: $n, state: "OPEN", author: "octo", baseRefName: "main",
        headRefName: "docs/export", closes: ["o/r#5"], isDraft: true, body: "Closes #5."}]' "$GH_DB" >"$GH_DB.n" && mv "$GH_DB.n" "$GH_DB"
    held_record "$A" o/r "$1" docs/export
    SC=$sc
}

# --- held-branch.sh ----------------------------------------------------------

new_case off
held_pr 20
adopt off
check "adopt: the setting off changes nothing" eval 'rc_is 0 && [ "$OUT" = adopted=none ] && [ "$(branch)" = session/0a1b2c3d ] && ! [ -s "$GH_DB.calls" ]'

new_case not-session
held_pr 20
git -C "$CASE/clone" checkout -q -b feature/x
adopt on
check "adopt: a branch other than session/ changes nothing" eval 'rc_is 0 && [ "$OUT" = adopted=none ] && [ "$(branch)" = feature/x ]'

new_case none
adopt on
check "adopt: no held pull request changes nothing" eval 'rc_is 0 && [ "$OUT" = adopted=none ] && [ "$(branch)" = session/0a1b2c3d ]'

new_case held
held_pr 20
BEFORE=$(git -C "$CASE/clone" rev-parse session/0a1b2c3d)
adopt on
check "adopt: a held pull request moves the checkout onto docs/<slug>" eval 'rc_is 0 && [ "$OUT" = "adopted=docs/export pr=https://github.com/o/r/pull/20" ] && [ "$(branch)" = docs/export ]'
check "adopt: the branch is caught up with origin's" eval 'git -C "$CASE/clone" merge-base --is-ancestor "$SC" HEAD'
check "adopt: the session/ branch is untouched" eval '[ "$(git -C "$CASE/clone" rev-parse session/0a1b2c3d)" = "$BEFORE" ]'
check "adopt: the session records the held branch and its repository" eval '[ "$(cat "$KST/sessions/$EX/ctx/held_branch")" = docs/export ] && [ "$(cat "$KST/sessions/$EX/ctx/held_repo")" = o/r ]'
check "adopt: nothing was written to GitHub" eval '! grep -qE "^pr (create|edit|close|ready)" "$GH_DB.calls"'

new_case diverged
held_pr 20
printf 'local\n' >"$CASE/clone/notes.md"
git -C "$CASE/clone" add notes.md && git -C "$CASE/clone" commit -q -m "docs: local notes"
adopt on
check "adopt: local work on the session/ branch is rebased onto origin's" eval 'rc_is 0 && [ "$(branch)" = docs/export ] && git -C "$CASE/clone" merge-base --is-ancestor "$SC" HEAD && [ -f "$CASE/clone/notes.md" ]'

new_case conflict
held_pr 20
git -C "$CASE/clone" checkout -q -b other main
printf 'theirs\n' >"$CASE/clone/notes.md"
git -C "$CASE/clone" add notes.md && git -C "$CASE/clone" commit -q -m "docs: their notes"
git -C "$CASE/clone" push -q -f origin other:refs/heads/docs/export
git -C "$CASE/clone" checkout -q session/0a1b2c3d
printf 'mine\n' >"$CASE/clone/notes.md"
git -C "$CASE/clone" add notes.md && git -C "$CASE/clone" commit -q -m "docs: my notes"
MINE=$(git -C "$CASE/clone" rev-parse HEAD)
adopt on
check "adopt: a conflict exits 4 with a next= line" eval 'rc_is 4 && grep -q "^next=rebase session/0a1b2c3d onto origin" <<<"$OUT"'
check "adopt: a conflict puts the checkout back as it was" eval '[ "$(branch)" = session/0a1b2c3d ] && [ "$(git -C "$CASE/clone" rev-parse HEAD)" = "$MINE" ] && ! [ -d "$CASE/clone/.git/rebase-merge" ]'

new_case several
held_pr 20
jq '.prs += [{repo: "o/r", number: 21, state: "OPEN", author: "octo", baseRefName: "main", headRefName: "docs/export", closes: []}]' "$GH_DB" >"$GH_DB.n" && mv "$GH_DB.n" "$GH_DB"
held_record "$A" o/r 21 docs/export
adopt on
check "adopt: two held pull requests on the branch stop with exit 3, nothing changed" eval 'rc_is 3 && grep -q "^next=" <<<"$OUT" && [ "$(branch)" = session/0a1b2c3d ]'

# --- the whole flow: one pull request from the take to /execute's push --------

new_case flow
SC_S=scope-export
held_seed "$SC_S" fleet_id "$A"
held_seed "$SC_S" held_issue o/r#5
# The stand-in koto refuses to remove an absent key; the publish clears this one first.
held_seed "$SC_S" publish_step none
in_clone on bash "$HERE/held-take.sh" --session "$SC_S" --topic export --repo o/r
check "flow: /scope's setup takes the unit" eval 'rc_is 0 && has held=ready && has pr=o/r#20 && [ "$(closers)" = 20 ]'
mkdir -p "$CASE/clone/docs/plans"
printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: single-pr\n---\n\n# PLAN: export\n' >"$CASE/clone/docs/plans/PLAN-export.md"
git -C "$CASE/clone" add docs && git -C "$CASE/clone" commit -q -m "docs: scope export"
in_clone on bash "$ROOT/skills/scope/scripts/publish-scoping-pr.sh" --topic export --exit full-run --intent continue --session "$SC_S"
check "flow: /scope's publish pushes to the held pull request" eval 'rc_is 0 && has pr=https://github.com/o/r/pull/20 && [ "$(closers)" = 20 ]'
in_clone on bash "$HERE/held-branch.sh" adopt --session "$EX" --plan-slug export --repo o/r
check "flow: /execute's setup moves onto the held branch" eval 'rc_is 0 && [ "$(branch)" = docs/export ]'
in_clone on bash "$HERE/../adopt-or-create-pr.sh" --session "$EX" --repo o/r --head docs/export
check "flow: /execute adopts the held pull request" eval 'rc_is 0'
printf 'impl\n' >"$CASE/clone/impl.txt"
git -C "$CASE/clone" add impl.txt && git -C "$CASE/clone" commit -q -m "feat: implement export"
in_clone on bash "$HERE/../push-and-record.sh" "$EX"
check "flow: /execute's push lands on docs/export" eval 'rc_is 0 && [ "$(git -C "$CASE/origin.git" rev-parse docs/export)" = "$(git -C "$CASE/clone" rev-parse HEAD)" ] && [ "$(closers)" = 20 ]'
# The push goes through held_push: under another fleet's id the record doesn't
# hold the branch, so it is refused and nothing is pushed.
BEFORE=$(git -C "$CASE/origin.git" rev-parse docs/export)
held_seed "$EX" fleet_id bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
printf 'more\n' >>"$CASE/clone/impl.txt"
git -C "$CASE/clone" commit -q -am "fix: more"
in_clone on bash "$HERE/../push-and-record.sh" "$EX"
check "flow: a branch the record doesn't hold is refused, nothing pushed" eval 'rc_is 68 && grep -q "result=contested" <<<"$ERR" && [ "$(git -C "$CASE/origin.git" rev-parse docs/export)" = "$BEFORE" ]'
held_seed "$EX" fleet_id "$A"
check "flow: exactly one gh pr create, from the take to the push" eval '[ "$(creates)" = 1 ]'
check "flow: the pull request still closes the issue" eval 'jq -e ".prs[] | select(.number == 20) | .body | test(\"Closes #5[.]\")" "$GH_DB" >/dev/null'
check "flow: no session/ branch on origin and none in a gh call" eval '[ -z "$(git -C "$CASE/origin.git" for-each-ref refs/heads/session)" ] && ! grep -q "session/" "$GH_DB.calls"'
check "flow: nothing written names a tool, a fleet or a run" eval '! grep -qiE "shirabe|koto|niwa|$A|fleet" "$GH_DB.writes"'

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
