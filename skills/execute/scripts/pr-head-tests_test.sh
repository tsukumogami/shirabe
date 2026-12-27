#!/usr/bin/env bash
# pr-head-tests_test.sh -- pr-head-tests.sh with the real ci-fix-tests.sh, a
# git fixture with an origin, and stand-ins for koto, gh and held-own.sh.
# Part of the execute skill
#
# Covers:
#   judge  a judged head is recorded; an unjudged test is named and nothing is
#          recorded, an earlier record included; the pull request's head is
#          judged and not the checkout's, both ways round; a head pushed from
#          elsewhere is fetched; a merged pull request is not judged; every
#          failed read, a missing argument included, exits 2 with no record
#   name   a merge at the judged head names nothing; one at another head names
#          each unjudged test, after a merge commit and after a squash; one
#          that can't be decided says so; an open pull request names nothing;
#          an earlier answer is cleared; every case exits 0
#
# Usage: bash skills/execute/scripts/pr-head-tests_test.sh
set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
command -v jq  >/dev/null 2>&1 || suite_skip "jq not on PATH"
command -v git >/dev/null 2>&1 || suite_skip "git not on PATH"

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) ok "$1" ;; *) bad "$1" "[$3] lacks [$2]" ;; esac; }

W=$(mktemp -d "${TMPDIR:-/tmp}/pr-head-tests-test.XXXXXX") || { echo "FAIL: no temporary directory"; exit 1; }
ktg_on_exit 'rm -rf "$W"'
export HOME="$W/home"
mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t

# The script beside the real ci-fix-tests.sh, in a tree of its own so that
# held-own.sh can be a stand-in.
T="$W/plugin"
mkdir -p "$T/skills/execute/scripts/held" "$T/skills/work-on/scripts" "$T/skills/work-on/references" "$T/scripts"
cp "$HERE/pr-head-tests.sh" "$HERE/ci-fix-tests.sh" "$HERE/step-child.sh" "$T/skills/execute/scripts/"
cp "$ROOT/skills/work-on/scripts/review-level.sh" "$T/skills/work-on/scripts/"
cp "$ROOT/skills/work-on/references/review-level-rules.tsv" "$T/skills/work-on/references/"
cp -R "$ROOT/scripts/lib" "$T/scripts/lib"
cat > "$T/skills/execute/scripts/held/held-own.sh" <<'SHIM'
#!/usr/bin/env bash
[ ! -e "$FIX/lookup.rc" ] || [ "$(cat "$FIX/lookup.rc")" != 5 ] || echo "class=cant-tell pr=o/r#7"
[ ! -e "$FIX/lookup.rc" ] || exit "$(cat "$FIX/lookup.rc")"
cat "$FIX/url"
SHIM
SCRIPT="$T/skills/execute/scripts/pr-head-tests.sh"

BIN="$W/bin"
export FIX="$W/fix"
mkdir -p "$BIN" "$FIX/ctx/execute-x" "$FIX/ctx/kid"
echo https://github.com/o/r/pull/7 > "$FIX/url"
cat > "$BIN/koto" <<'SHIM'
#!/usr/bin/env bash
if [ "$1 ${2-}" = "workflows --children" ]; then
    echo '[{"name":"kid","parent_workflow":"execute-x","task_name":"step-1"}]'
    exit 0
fi
[ "$1" = context ] || exit 9
f="$FIX/ctx/$3/$4"
case "$2" in
    exists) [ -f "$f" ] ;;
    get) [ -f "$f" ] || exit 3; cat "$f" ;;
    add) [ ! -e "$FIX/add.fail" ] || exit 3; cat > "$f" ;;
    remove) rm -f "$f" ;;
    *) exit 9 ;;
esac
SHIM
cat > "$BIN/gh" <<'SHIM'
#!/usr/bin/env bash
[ "$1 $2" = "pr view" ] && [ -f "$FIX/view.json" ] || exit 1
cat "$FIX/view.json"
SHIM
chmod +x "$BIN/koto" "$BIN/gh"

# view <state> <head> [<merge commit>]: what GitHub says of the pull request.
view() {
    jq -nc --arg s "$1" --arg h "$2" --arg m "${3:-}" \
        '{state: $s, headRefOid: $h, baseRefName: "main", mergeCommit: (if $m == "" then null else {oid: $m} end)}' > "$FIX/view.json"
}
ctx() { cat "$FIX/ctx/execute-x/$1" 2>/dev/null; }
OUT="" RC=0
run() {
    local mode=$1
    shift
    [ $# -gt 0 ] || set -- --session execute-x --repo o/r --head-branch impl/x
    OUT=$(cd "$W/here" && PATH="$BIN:$PATH" bash "$SCRIPT" "$mode" "$@" 2>"$W/err")
    RC=$?
}

# origin holds main and the branch; `here` is the run's checkout, `other` a
# second clone someone else pushes from.
git init -q --bare -b main "$W/origin.git"
git clone -q "$W/origin.git" "$W/here" 2>/dev/null
cd "$W/here" || exit 1
git checkout -q -b main 2>/dev/null
mkdir tests
echo one > app.sh
echo true > tests/a_test.sh
git add app.sh tests/a_test.sh && git commit -q -m base && git push -q origin main
git remote set-head origin main
C0=$(git rev-parse HEAD)
git checkout -q -b impl/x
echo 'true # step' > tests/a_test.sh
git commit -q -am "feat: the step" && git push -q origin impl/x
C1=$(git rev-parse HEAD)
echo "$C0" > "$FIX/ctx/kid/impl_base"
echo "$C1" > "$FIX/ctx/kid/counted_head"

echo "--- judge"
view OPEN "$C1"
run judge
eq "a judged head: exit 0" 0 "$RC"
eq "the head is recorded" "$C1" "$(ctx judged_head)"

# A pull request against another branch: what that branch holds came in with a
# merge of it, not with a late edit.
git push -q origin "$C0:refs/heads/next"
git checkout -q --detach "$C0"
echo true > tests/next_test.sh
git add tests/next_test.sh && git commit -q -m "feat: on next" && git push -q origin HEAD:next
git checkout -q --detach "$C1"
git merge -q --no-edit origin/next
M0=$(git rev-parse HEAD)
git checkout -q impl/x
jq -nc --arg h "$M0" '{state: "OPEN", headRefOid: $h, baseRefName: "next", mergeCommit: null}' > "$FIX/view.json"
run judge
eq "a merge of the pull request's own base branch: exit 0" 0 "$RC"
eq "its head is recorded" "$M0" "$(ctx judged_head)"
view OPEN "$M0"
run judge
eq "the same head against main: exit 1" 1 "$RC"
view OPEN "$C1"

echo 'true # late' > tests/a_test.sh
git commit -q -am "fix: a late edit"
C2=$(git rev-parse HEAD)
run judge
eq "a late edit committed here and not pushed: the pull request's head is judged, exit 0" 0 "$RC"
eq "and recorded" "$C1" "$(ctx judged_head)"
view OPEN "$C2"
run judge
eq "the late edit on the pull request: exit 1" 1 "$RC"
has "the test is named" "untested: tests/a_test.sh" "$OUT"
eq "the earlier record is cleared" "" "$(ctx judged_head)"

git push -q origin impl/x
git clone -q "$W/origin.git" "$W/other"
(cd "$W/other" && git checkout -q impl/x && echo two > app.sh && echo false > tests/b_test.sh \
    && git add tests/b_test.sh && git commit -q -am "fix: pushed from elsewhere" \
    && git push -q origin impl/x && git push -q origin HEAD:refs/pull/7/head)
C3=$(git -C "$W/other" rev-parse HEAD)
git reset -q --hard "$C1"
view OPEN "$C3"
git cat-file -e "$C3^{commit}" 2>/dev/null && bad "the fixture: $C3 is already here"
run judge
eq "a push from elsewhere, with a clean checkout: exit 1" 1 "$RC"
has "the test it adds is named" "untested: tests/b_test.sh" "$OUT"
eq "the checkout's HEAD didn't move" "$C1" "$(git rev-parse HEAD)"

view MERGED "$C3" "$C3"
run judge
eq "a merged pull request: exit 0" 0 "$RC"
eq "and no head is recorded" "" "$(ctx judged_head)"

# undecided <label>: judge exits 2 and leaves no record.
undecided() {
    printf '%s' "$C1" > "$FIX/ctx/execute-x/judged_head"
    run judge
    eq "$1: exit 2" 2 "$RC"
    eq "$1: no head is recorded" "" "$(ctx judged_head)"
}
view OPEN "$C1"
echo 2 > "$FIX/lookup.rc"; undecided "a failed lookup"
echo 5 > "$FIX/lookup.rc"; undecided "a lookup that can't tell whose pull request it is"
rm "$FIX/lookup.rc"
: > "$FIX/url"; undecided "no pull request"
echo https://github.com/o/r/pull/7 > "$FIX/url"
rm "$FIX/view.json"; undecided "an unreadable pull request"
view OPEN 9999999999999999999999999999999999999999; undecided "a head that can't be fetched"
view OPEN "$C1"
mv "$FIX/ctx/kid/impl_base" "$W/impl_base"; undecided "a child with no recorded start"
mv "$W/impl_base" "$FIX/ctx/kid/impl_base"
: > "$FIX/add.fail"; undecided "a record that can't be written"
rm "$FIX/add.fail"
run judge --session execute-x --repo "" --head-branch impl/x
eq "an empty repository: exit 2" 2 "$RC"
run nothing
eq "an unknown mode: exit 2" 2 "$RC"

echo "--- name"
view OPEN "$C3"
run name
eq "an open pull request: exit 0" 0 "$RC"
eq "nothing is named" "" "$OUT"

# Merged with a merge commit: main now holds the branch's own commits.
(cd "$W/other" && git checkout -q main && git merge -q --no-ff -m "merge the branch" impl/x && git push -q origin main)
M=$(git -C "$W/other" rev-parse HEAD)
view MERGED "$C3" "$M"
printf '%s' "$C3" > "$FIX/ctx/execute-x/judged_head"
run name
eq "merged at the judged head: exit 0" 0 "$RC"
eq "nothing is named" "" "$OUT"
printf '%s' "$C1" > "$FIX/ctx/execute-x/judged_head"
run name
eq "merged at a later head: exit 0" 0 "$RC"
eq "each unjudged test is named" "untested: tests/a_test.sh
untested: tests/b_test.sh" "$OUT"
rm "$FIX/ctx/execute-x/judged_head"
run name
has "merged before any head was judged: the tests are named" "untested: tests/b_test.sh" "$OUT"

# Merged with a squash.
(cd "$W/other" && git reset -q --hard "$C0" && git merge -q --squash impl/x && git commit -q -m "squash" && git push -q -f origin main) >/dev/null 2>&1
view MERGED "$C3" "$(git -C "$W/other" rev-parse HEAD)"
run name
eq "after a squash merge the same tests are named" "untested: tests/a_test.sh
untested: tests/b_test.sh" "$OUT"

view MERGED "$C1" "$M"
run name
eq "merged with every test judged: exit 0" 0 "$RC"
eq "nothing is named when every test is judged" "" "$OUT"

view MERGED "$C3"
run name
eq "no merge commit: exit 0" 0 "$RC"
has "it says it could not decide" "could not decide: " "$OUT"
echo 2 > "$FIX/lookup.rc"
run name
eq "a failed lookup: exit 0" 0 "$RC"
has "a failed lookup says so" "could not decide: " "$OUT"
rm "$FIX/lookup.rc"

echo
echo "pr-head-tests_test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
