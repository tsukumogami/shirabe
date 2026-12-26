#!/usr/bin/env bash
# late-test-edit-git-fails_test.sh -- a git call that fails never lets one
# judgment in place clear a late test edit that a condition excludes
# (references/red-first.md, A late edit, judged once in place). Each git call
# of panel-scope.sh --late-open fails in turn.
#
# Usage: bash skills/work-on/scripts/late-test-edit-git-fails_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# shellcheck source=testdata/late-edit-testlib.sh
. "$(dirname "$0")/testdata/late-edit-testlib.sh" || exit 1

# A read that fails must never open what a condition closes. A git stand-in
# fails its GIT_FAIL_AT-th call, for each call of --late-open in turn, on an
# edit closed only because a shipping file changed beside the test.
case_of git_fails
late_edit
echo '# a comment' >> greet.sh
commit_all "fix: a shipping file"
at_pass_counting
mkdir -p "$W/failbin"
export GIT_CALLS="$W/gitcalls"
cat > "$W/failbin/git" <<SHIM
#!/bin/sh
echo "\$*" >> "\$GIT_CALLS"
n=0
while read -r _; do n=\$((n + 1)); done < "\$GIT_CALLS"
[ "\$n" != "\$GIT_FAIL_AT" ] || exit 128
exec "$(type -P git)" "\$@"
SHIM
chmod +x "$W/failbin/git"
# open_failing <k>: --late-open with its k-th git call failing, exit in ORC.
open_failing() {
    : > "$GIT_CALLS"
    ORC=0
    GIT_FAIL_AT="$1" PATH="$W/failbin:$PATH" "$PS" --late-open "$S" >"$W/out" 2>"$W/err" || ORC=$?
}
open_failing 0
fixture_eq "with no failure the short way is closed" 1 "$ORC"
fixture_has "for the shipping file" "greet.sh changed since" "$(cat "$W/out")"
CALLS=$(wc -l < "$GIT_CALLS" | tr -d ' ')
[ "$CALLS" -gt 5 ] || fixture_bad "the calls were logged" "$CALLS"
OPENED="" K=0
while [ "$K" -lt "$CALLS" ]; do
    K=$((K + 1))
    open_failing "$K"
    [ "$ORC" != 0 ] || OPENED="$OPENED; call $K ($(sed -n "${K}p" "$GIT_CALLS"))"
done
if [ "$FIXTURE_BAD" -eq 0 ]; then
    if [ -z "$OPENED" ]; then ok "none of its $CALLS git calls, failing, opens it"; else bad "a failing git call opens it" "${OPENED#; }"; fi
fi

# A test read as weakens and then edited again is closed by that answer alone,
# so each git call that follows it to HEAD must close it when it fails.
case_of held_fails
late_edit
at_pass_counting
judged_as weakens
printf '# a remark\n' >> "$T"
commit_all "test: a remark"
at_pass_counting
cat > "$W/failbin/git" <<SHIM
#!/bin/sh
case "\$*" in \$GIT_FAIL_ON) echo x >> "\$GIT_CALLS"; exit 128 ;; esac
exec "$(type -P git)" "\$@"
SHIM
for on in "cat-file --batch-check*" "merge-base --is-ancestor * HEAD" "rev-list *..HEAD" "diff-tree -r *" "diff-tree --stdin *"; do
    : > "$GIT_CALLS"
    ORC=0
    GIT_FAIL_ON="$on" PATH="$W/failbin:$PATH" "$PS" --late-open "$S" >"$W/out" 2>"$W/err" || ORC=$?
    [ -s "$GIT_CALLS" ] || fixture_bad "git [$on] was called" "$(cat "$W/out" "$W/err")"
    if [ "$ORC" = 2 ] && grep -q '^closed: could not decide: ' "$W/out"; then
        ok "git [$on] failing leaves it undecided"
    else
        bad "git [$on] failing leaves it undecided" "exit $ORC: $(cat "$W/out" "$W/err")"
    fi
done

echo
echo "late-test-edit-git-fails: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
