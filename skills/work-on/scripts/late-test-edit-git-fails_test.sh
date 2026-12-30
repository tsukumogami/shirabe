#!/usr/bin/env bash
# late-test-edit-git-fails_test.sh -- a git call that fails never lets one
# judgment in place clear a late test edit that a condition excludes
# (references/red-first.md, A late edit, judged once in place), and never makes
# test-change.sh status count a test whose change from the default branch a merge
# dropped. Each git call of panel-scope.sh --late-open fails in turn, and so does each
# one status makes where it decides on such a merge. Last, a commit in the branch's
# history is gone from the object store, which git can answer with its plain `no`.
#
# Usage: bash skills/work-on/scripts/late-test-edit-git-fails_test.sh
#        LATE_EDIT_EVERY_GIT_CALL=1 bash ... fails every git call of those status runs,
#        about eight times as many. No hosted job does; run it by hand after a change to
#        what status asks git.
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

# ------------------------------------- status, after a merge dropped main's change

# The stand-in fails call number NTH_FAILS of those made inside the function NTH_IN, or
# inside one NTH_IN names with its callers, or of all with NTH_IN empty. A shell function
# in front of it, which every bash that status starts reads from BASH_ENV, passes on who
# called. The names don't start with GIT_: own_difference clears those.
cat > "$W/failbin/git" <<SHIM
#!/bin/sh
case "\$NTH_CALLER" in *" \$NTH_IN "*) ;; *) [ -z "\$NTH_IN" ] || exec "$(type -P git)" "\$@" ;; esac
echo \$\$ >> "\$NTH_DIR/calls"
n=0
while read -r pid; do n=\$((n + 1)); [ "\$pid" != \$\$ ] || break; done < "\$NTH_DIR/calls"
if [ "\$n" = "\$NTH_FAILS" ]; then
    printf '%s [git %s]\n' "\$NTH_CALLER" "\$*" > "\$NTH_DIR/failed"
    exit 128
fi
exec "$(type -P git)" "\$@"
SHIM
cat > "$W/caller.sh" <<'EOF'
git() {
    local NTH_CALLER=" ${FUNCNAME[*]:1} "
    export NTH_CALLER
    command git "$@"
}
EOF
# one.sh <k>: status with that call failing, on a copy of the session, its output in
# $NTH_TOP/<k>/out and its exit in rc.
cat > "$W/one.sh" <<'EOF'
#!/bin/sh
d="$NTH_TOP/$1"
mkdir -p "$d/store" && cp -R "$NTH_STORE/$NTH_SESSION" "$d/store/$NTH_SESSION" && : > "$d/calls" || exit 1
rc=0
SHIM_STORE="$d/store" SHIRABE_STATE_DIR="$d/state" NTH_DIR="$d" NTH_FAILS="$1" BASH_ENV="$NTH_ENV" \
    PATH="$NTH_BIN:$PATH" bash "$NTH_STATUS" status "$NTH_SESSION" > "$d/out" 2> "$d/err" || rc=$?
echo "$rc" > "$d/rc"
EOF
export NTH_BIN="$W/failbin" NTH_ENV="$W/caller.sh" NTH_STATUS="$TC" NTH_STORE="$STORE" NTH_CALLER=""

# What status asks to find what a merge dropped. It asks the same once more to see whether
# a reader may judge, which these cases leave to LATE_EDIT_EVERY_GIT_CALL.
UNDONE="late_undone due_items main"

# none_passes <name> <function>: with no failure status sends the test to the panels
# (exit 1, a late round to use), and with any one git call of that function failing it neither counts the
# test nor offers it to a reader. Four at a time: each run has a store of its own.
none_passes() {
    local calls k passed="" asked=0
    export NTH_IN="$2" NTH_SESSION="$S" NTH_TOP="$W/nth-$S"
    [ -z "${LATE_EDIT_EVERY_GIT_CALL:-}" ] || NTH_IN=""
    mkdir -p "$NTH_TOP"
    sh "$W/one.sh" 0
    fixture_eq "with no failure the test is sent to the panels" 1 "$(cat "$NTH_TOP/0/rc")"
    fixture_has "for what the merge did" "one reader can't stand in" "$(cat "$NTH_TOP/0/out")"
    calls=$(wc -l < "$NTH_TOP/0/calls" | tr -d ' ')
    [ "$calls" -gt 0 ] || fixture_bad "$2 calls git" ""
    [ "$FIXTURE_BAD" -eq 0 ] || return
    k=0
    while [ "$k" -lt "$calls" ]; do k=$((k + 1)); echo "$k"; done | xargs -n 1 -P 4 sh "$W/one.sh"
    k=0
    while [ "$k" -lt "$calls" ]; do
        k=$((k + 1))
        # edited_tests takes a lookup of impl_base that fails for no impl_base, and on a
        # branch the default one has already it then finds no edited test. That holds with
        # no merge and no late edit too, so it isn't asked here (shirabe#3643).
        case "$(cat "$NTH_TOP/$k/failed" 2>/dev/null)" in
            "") continue ;;
            " edited_tests "*"rev-parse --verify -q $BASE^{commit}]") continue ;;
        esac
        asked=$((asked + 1))
        if [ "$(cat "$NTH_TOP/$k/rc")" = 0 ] || grep -q -- --late-plan "$NTH_TOP/$k/out"; then
            passed="$passed; exit $(cat "$NTH_TOP/$k/rc"), call $k$(cat "$NTH_TOP/$k/failed")"
        fi
    done
    [ "$asked" -gt 0 ] || { bad "$1" "no call failed"; return; }
    if [ -z "$passed" ]; then ok "$1: none of $asked git calls, failing, lets it pass"; else bad "$1: a failing git call lets it pass" "${passed#; }"; fi
}

on_main() {
    git checkout -q main
    "$@"
    git commit -q -am "main: a change" || fixture_bad "main commits" "$*"
    git checkout -q "b-$S"
}
# shellcheck disable=SC2016  # the fixture script's own expansion
add_check() { echo '[ -n "$out" ] || { echo "expected a greeting"; exit 1; }' >> "$T"; }
comment() { LC_ALL=C awk '{ print } NR == 1 { print "# main says so" }' "$T" > "$W/t" && cat "$W/t" > "$T"; }
# dropped <session>: main adds a check to the judged test, and the merge that conflicts
# there is settled for the branch's side alone.
dropped() {
    case_of "$1"
    on_main add_check
    git merge -q --no-edit main >"$W/out" 2>&1
    git checkout -q --ours -- "$T" && git commit -q -am "merge main" || fixture_bad "the conflict is settled" "$(cat "$W/out")"
    fixture_eq "the test has the text the panels judged" "$(git rev-parse "$JUDGED:$T")" "$(git rev-parse "HEAD:$T")"
    at_pass_counting
}
main_at() { git branch -q -f main "$1"; }
origin_at() {
    git update-ref refs/remotes/origin/main "$1"
    git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
}

dropped dropped_knows
none_passes "main has what was merged" "$UNDONE"
main_at "$BASE"

dropped dropped_behind
main_at "$BASE"
none_passes "main is behind what was merged" "$UNDONE"

dropped dropped_has_head
main_at HEAD
none_passes "main has HEAD already" "$UNDONE"
main_at "$BASE"

# With origin's branch to ask, local main is another answer, and none is one too.
dropped dropped_origin_knows
origin_at main
main_at "$BASE"
none_passes "origin's branch has what was merged, and local main doesn't" default_branch_tip

dropped dropped_origin_behind
origin_at "$BASE"
none_passes "origin's branch is behind what was merged, and local main isn't" default_branch_tip
git symbolic-ref -d refs/remotes/origin/HEAD
git update-ref -d refs/remotes/origin/main
main_at "$BASE"

# Two readers judged two late edits, and the merge takes the second out again. From the
# newer judgment the branch's change is another one, from the older it is the same, so
# with the newer missed a reader would be asked. One panel: the others would still say no.
case_of two_readers
jq '.seats |= with_entries(select(.key | startswith("review/"))) | .judgments |= {review}
    | .history |= map(select(.panel == "review")) | .runs |= with_entries(select(.value.panel == "review"))' \
    "$STORE/$S/verdict_ledger.json" > "$W/l" && cp "$W/l" "$STORE/$S/verdict_ledger.json"
late_edit
at_ci
judged_as corrects
echo '# the second edit' >> "$T"
commit_all "test: a remark"
at_ci
judged_as corrects
on_main comment
git merge -q --no-edit --no-commit main >"$W/out" 2>&1
LC_ALL=C awk '$0 != "# the second edit"' "$T" > "$W/t" && cat "$W/t" > "$T"
git commit -q -am "merge main" || fixture_bad "the merge is committed" "$(cat "$W/out")"
at_ci
none_passes "the newest reader's judgment stands" late_read_at
main_at "$BASE"

# ------------------------------------------- a commit of the history is not there

# not_passed <name> <commit>: with the commit's object gone, status neither counts the
# test nor offers it to a reader. Which exit it takes is git's version to decide: one
# says it couldn't read the commit where another answers a plain `no`. The object is
# moved away, not made unreadable, since root reads any file.
not_passed() {
    local object
    object=".git/objects/$(printf '%s' "$2" | cut -c1-2)/$(printf '%s' "$2" | cut -c3-)"
    status "$S"
    fixture_eq "with every commit there the test is sent to the panels" 1 "$RC"
    mv "$object" "$W/object" || fixture_bad "the commit is an object of its own" "$object"
    [ "$FIXTURE_BAD" -eq 0 ] || return
    status "$S"
    mv "$W/object" "$object"
    if [ "$RC" != 0 ] && [[ $OUT != *--late-plan* ]]; then ok "$1"; else bad "$1" "exit $RC: [$OUT] $(cat "$W/err")"; fi
}

# The panels judged again after a first merge, and a second one dropped main's check. The
# first commit they judged at, further back, says nothing about the newer judgment.
case_of older_commit_gone
on_main comment
git merge -q --no-edit main >"$W/out" 2>&1 || fixture_bad "the first merge is clean" "$(cat "$W/out")"
rejudged "$T"
on_main add_check
git merge -q --no-edit main >"$W/out" 2>&1
git checkout -q --ours -- "$T" && git commit -q -am "merge main" || fixture_bad "the conflict is settled" "$(cat "$W/out")"
at_pass_counting
not_passed "older_commit_gone: a commit judged at before isn't there (pass_counting)" "$JUDGED"
at_ci
not_passed "older_commit_gone: a commit judged at before isn't there (ci)" "$JUDGED"
main_at "$BASE"

# Git writes to stderr on every call here, with nothing wrong, and nothing was merged. A
# hold on that would stay for good, since no judgment ends it.
case_of stale_alternates
echo "$W/no-such-objects" > .git/objects/info/alternates
at_pass_counting
counts "stale_alternates: what the panels judged is counted (pass_counting)"
at_ci
counts "stale_alternates: what the panels judged is counted (ci)"
# A file of that name must not be taken for the commit when git is asked again.
: > HEAD
counts "stale_alternates: the same with a file named HEAD (ci)"
at_pass_counting
counts "stale_alternates: the same with a file named HEAD (pass_counting)"
rm HEAD .git/objects/info/alternates

echo
echo "late-test-edit-git-fails: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
