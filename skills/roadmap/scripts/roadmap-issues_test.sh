#!/usr/bin/env bash
# roadmap-issues_test.sh -- roadmap-issues.sh ensure --no-pr and resolve,
# against the gh stand-in in testdata/gh, which records every call.
#
# Covers: on a roadmap with one Not started milestone in its own public
# repository, ensure creates the roadmap's issue (its title the roadmap's
# heading, its body the theme) and the milestone's (its title the heading
# without the tag, its body the Outcome and Evidence, with no comment, tool
# name, run id or label), links the second as a sub-issue of the first and of
# no other, records both pointers, prints the four lines and exits 0; the file
# is byte-for-byte testdata/roadmap-issues/ROADMAP-one.ensured.md (the roadmap
# pick-facts_test.sh reads) and passes shirabe validate. A second run prints
# only unchanged lines, makes no gh write and leaves the file as it was.
# resolve prints a recorded issue and exits 3 for none. On ROADMAP-two.md,
# with M2 set to `**Issue:** acme/secret`, both milestone issues are
# created in the roadmap's repository and linked under the roadmap's issue,
# no call names acme/secret, M2's bare line is rewritten to its pointer, and
# a second run prints only unchanged lines with the file byte for byte the
# same. A bare value of the same owner or another, and two milestones with
# bare values, land the same way. A failed sub-issue POST records the
# pointer, prints `failed link` and exits 4; the next run links it.
#
# No visibility: a roadmap in an internal repository is paired like a public
# one; on a private roadmap whose M2 still carries `**Public title:**` and
# `**Public text:**` lines, M2's issue lands in the roadmap's repository with
# its own title and body, neither public field reaching any call, and the
# lines stay in the file. Across ensure, check and sync no call reads a
# repository's visibility.
#
# The pointer pull request, ensure without --no-pr, in a git fixture
# repository with a bare origin: on the one-milestone roadmap it creates the
# issues as --no-pr does, pushes one commit holding the pointers to the branch
# roadmap-issues/one, opens one pull request against the default branch,
# prints `pr <url>` last and exits 0, leaving the caller's branch, index and
# working tree as they were. While that pull request is open a rerun prints
# `pending <url>` and does nothing; on a roadmap whose committed copy already
# records every pointer it prints only unchanged lines and opens nothing. On
# the private fixture M2 lands in the roadmap's repository, not the acme/pub
# its line names, and the title, body and commit message name neither acme/pub
# nor M2's issue number. A refused (ambiguous) milestone still lets the pull request open
# for the others, carrying none of its text, and the run exits 2. A failed
# `gh pr create` exits 4 naming the rerun, the pointers left in the working
# tree, and the rerun opens the pull request from them.
#
# check and sync, against the stand-in's issue state and ClosedEvent closer:
# an In progress milestone whose issue a merged pull request closed is
# `awaiting-verdict` to check (exit 0) and left closed by sync, and reopened
# by sync --confirmed; Done (on v3), Completed and Verified leave a
# merge-closed issue closed as completed with no write; Dropped changes a
# completed close to not planned in place; Done with the issue open closes it
# as completed; an In progress issue closed by hand is a disagreement (exit
# 1) that sync reopens; a Done roadmap's own issue closes. A link that failed
# after the create is made on the next ensure or sync, and a second run
# prints unchanged; a recorded older pointer in another repository, of the
# same owner or not, is reported by check (disagree, or awaiting-verdict once
# a merged pull request in its own repository closed it) and left by sync
# (`left ... -- outside`), with no call naming it and nothing linked. A failed read exits 4
# naming the sync that redoes it.
#
# Adoption: an issue made and not recorded (open or closed, a milestone's or
# the roadmap's own) by the caller's login with the exact title is adopted,
# with no create and no edit, and a second run is unchanged; another login's,
# or a title differing in case or whitespace, is not; two matches refuse the
# milestone as ambiguous, naming both, and the others go ahead. An adopted
# issue that is already a sub-issue keeps its parent. An older roadmap's
# populate table: an issue in the roadmap's repository is adopted, one
# elsewhere is named not-adopted and a new one created. A Draft or Done
# roadmap gets no gh call and no edit, unless --activating. check prints
# missing for an unfinished milestone with no pointer, and nothing for a
# private or internal roadmap's recorded issues whatever public fields it
# holds; sync repairs toward the table and a second sync is unchanged.
#
# publish and bind, over the stand-in and a unit-claim.sh stand-in: a
# confirmed publish creates the issue with exactly the text, comments Tracked
# in, closes the original as not planned and records the new issue; the
# preview writes nothing; each refusal (holder, claim, work repository, text,
# duplicate, target) writes nothing; a failed close or record is finished by
# the re-run with no second create, a failed comment refuses on the re-run;
# without --no-pr the record goes through the pointer pull request; bind
# writes nothing in the work repository.
#
# Usage: bash skills/roadmap/scripts/roadmap-issues_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq > /dev/null 2>&1 || suite_skip "jq not on PATH"
RI="$HERE/roadmap-issues.sh"
FX="$HERE/testdata/roadmap-issues"
# The name holds M1 and M2 on purpose: the script prints paths below $T, so a
# check that finds a milestone's lines by its name alone fails on every run
# here, not only when the random part happens to spell one.
T=$(mktemp -d "${TMPDIR:-/tmp}/roadmap-issues-test.M1M2.XXXXXX") || exit 1
ktg_on_exit 'case "$T" in */roadmap-issues-test.*) rm -rf "$T" ;; esac'
PATH="$HERE/testdata:$PATH"
export PATH
# The shirabe the suites run: CI's build of the branch, else the one on PATH.
VALIDATOR=${SHIRABE_BIN:-$(command -v shirabe || true)}

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

N=0
# world <fixture> [<owner/repo> <visibility>]...: a fresh gh stand-in whose
# `gh repo view` is acme/widgets, and a copy of the fixture, as committed, at
# $RM in a docs/roadmaps directory of its own. The stand-in knows a
# repository by its file under vis/: acme/widgets and each one named. It
# serves issues only in a repository it knows. The script under test never
# reads the visibility written there; a case that sets it to internal or
# private does so only to show nothing changes.
world() {
    N=$((N + 1))
    export RI_GH="$T/gh$N"
    mkdir -p "$RI_GH/vis" "$T/repo$N/docs/roadmaps"
    echo acme/widgets > "$RI_GH/repo"
    echo public > "$RI_GH/vis/acme_widgets"
    : > "$RI_GH/calls"
    RM="$T/repo$N/docs/roadmaps/$1"
    cp "$FX/$1" "$RM"
    shift
    while [ $# -ge 2 ]; do
        printf '%s\n' "$2" > "$RI_GH/vis/$(printf '%s' "$1" | tr '/' '_')"
        shift 2
    done
}
# naming <TAG>: the lines of $OUT that name the milestone, without the
# `recorded <path>` line, whose path can hold any short name by chance.
naming() { grep -v '^recorded ' <<< "$OUT" | grep "$1"; }
# writes: the recorded calls that change something on GitHub.
writes() { grep -E '^(issue (create|edit|close|reopen)|api --method (POST|PATCH|PUT|DELETE))' "$RI_GH/calls"; }
# repo_reads: the recorded calls that read a repository itself
# (`api repos/<owner>/<repo>`, no path below it), as a visibility read does.
repo_reads() { grep -E '^api repos/[^/ ]+/[^/ ]+( |$)' "$RI_GH/calls"; }
# m_issue <TAG>: the milestone's **Issue:** line.
m_issue() { awk -v h="### $1:" 'index($0, h) == 1 { m = 1; next } /^### / { m = 0 } m && /^\*\*Issue:\*\*/ { print; exit }' "$RM"; }
# set_issue <TAG> <value>: the milestone's **Issue:** line set to the value,
# rewritten in place or added before its Dependencies line.
set_issue() {
    awk -v h="### $1:" -v v="**Issue:** $2" '
        index($0, h) == 1 { m = 1; print; next }
        /^### / { m = 0 }
        m && /^\*\*Issue:\*\*/ { print v; m = 0; next }
        m && /^\*\*Dependencies:\*\*/ { print v; m = 0 }
        { print }' "$RM" > "$T/si" && cat "$T/si" > "$RM"
}
# two_world [<owner/repo> <visibility>]...: world on ROADMAP-two.md with M2's
# Issue line set to the bare acme/secret. The bare value is written here, not
# in the fixture, because shirabe validate refuses it in a committed roadmap.
two_world() { world ROADMAP-two.md "$@"; set_issue M2 acme/secret; }

echo "== ensure on a one-milestone roadmap =="
world ROADMAP-one.md
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure exits 0" 0 "$RC"
eq "  ... and prints the created, linked and recorded lines" "created roadmap acme/widgets#1
created M1 acme/widgets#2
linked M1 acme/widgets#2
recorded $RM" "$OUT"
eq "  ... with nothing on stderr" "" "$(cat "$T/err")"
cmp -s "$FX/ROADMAP-one.ensured.md" "$RM" && ok "  ... and the roadmap is the recorded fixture, byte for byte" \
    || bad "  ... and the roadmap is the recorded fixture, byte for byte" "$(diff "$FX/ROADMAP-one.ensured.md" "$RM")"
eq "  ... its frontmatter names the roadmap's issue" "issue: acme/widgets#1" "$(grep '^issue:' "$RM")"
eq "  ... and M1 its issue" "**Issue:** acme/widgets#2" "$(awk '/^### M1:/ { m = 1 } m && /^\*\*Issue:\*\*/ { print; exit }' "$RM")"
eq "two issue creates" 2 "$(grep -c '^issue create ' "$RI_GH/calls")"
eq "  ... and one sub-issue add" 1 "$(grep -c '^api --method POST repos/.*/sub_issues ' "$RI_GH/calls")"
eq "  ... and no other write" 3 "$(writes | wc -l | tr -d ' ')"
eq "the sub-issue add names the roadmap's issue as the parent and M1's as the child" "acme/widgets#1 acme/widgets#2" "$(cat "$RI_GH/links")"
eq "the roadmap issue's title is the roadmap's title" "plugin search" "$(cat "$RI_GH/issues/acme_widgets_1.title")"
eq "  ... and its body the theme" "Plugins a maintainer can find by name, from one search that reads
every installed plugin." "$(cat "$RI_GH/issues/acme_widgets_1.body")"
eq "M1's title is the milestone's title without its tag" "A maintainer finds a plugin by name" "$(cat "$RI_GH/issues/acme_widgets_2.title")"
eq "  ... and its body the Outcome and Evidence" "A maintainer who installed three plugins runs one search and sees each one by name, with the version it loaded.

Evidence:
- A reviewer, from a clean install with the three sample plugins, runs the search and sees exactly those three names and versions.
- The same reviewer removes one plugin and sees the search name the plugin it skipped." "$(cat "$RI_GH/issues/acme_widgets_2.body")"
if grep -Eiq '<!--|roadmap-issues|shirabe|koto|run[ -]?id|label' "$RI_GH"/issues/*; then
    bad "no issue carries a comment, a tool name, a run id or a label" "$(cat "$RI_GH"/issues/*)"
else
    ok "no issue carries a comment, a tool name, a run id or a label"
fi
if [ -n "$VALIDATOR" ]; then
    (cd "$T" && "$VALIDATOR" validate "$RM") > "$T/v.out" 2>&1; VRC=$?
    eq "shirabe validate passes on the result" 0 "$VRC"
    [ "$VRC" = 0 ] || cat "$T/v.out"
    # The branch's own build (SHIRABE_BIN) holds the field's shape; a release
    # from before the field existed doesn't, so only that build is asked.
    if [ -n "${SHIRABE_BIN:-}" ]; then
        for v in acme/widgets owner/repo/extra owner/..; do
            sed "s|^\*\*Issue:\*\* acme/widgets#2\$|**Issue:** $v|" "$RM" > "$T/repo1/docs/roadmaps/ROADMAP-bad.md"
            (cd "$T" && "$VALIDATOR" validate "$T/repo1/docs/roadmaps/ROADMAP-bad.md") > "$T/v.out" 2>&1; VRC=$?
            eq "shirabe validate rejects **Issue:** $v" 2 "$VRC"
            grep -q "line=40::\[FC21\] .*'\*\*Issue:\*\* $v' at line 40" "$T/v.out" && ok "  ... naming the field and the line" \
                || bad "  ... naming the field and the line" "$(cat "$T/v.out")"
        done
        rm -f "$T/repo1/docs/roadmaps/ROADMAP-bad.md"
    fi
else
    echo "SKIP: shirabe validate (no shirabe on PATH and SHIRABE_BIN unset)"
fi

echo "== a second ensure changes nothing =="
cp "$RM" "$T/before.md"
: > "$RI_GH/calls"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "a second ensure exits 0" 0 "$RC"
eq "  ... and prints only unchanged lines" "unchanged acme/widgets#1
unchanged acme/widgets#2" "$OUT"
eq "  ... makes no gh write" "" "$(writes)"
cmp -s "$T/before.md" "$RM" && ok "  ... and leaves the file byte for byte the same" || bad "  ... and leaves the file byte for byte the same" "$(diff "$T/before.md" "$RM")"

echo "== resolve =="
eq "resolve prints M1's issue" "acme/widgets#2" "$(bash "$RI" resolve "$RM" M1)"
bash "$RI" resolve "$FX/ROADMAP-one.md" M1 > "$T/out" 2>&1
eq "  ... and exits 3 on a roadmap that records none" 3 $?
eq "  ... printing nothing" "" "$(cat "$T/out")"

echo "== a milestone whose Issue line names another repository =="
two_world acme/secret private
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure exits 0" 0 "$RC"
eq "  ... creating both milestone issues in the roadmap's repository, each linked" "created roadmap acme/widgets#1
created M1 acme/widgets#2
linked M1 acme/widgets#2
created M2 acme/widgets#3
linked M2 acme/widgets#3
recorded $RM" "$OUT"
eq "  ... M2's issue created against the roadmap's repository" 1 "$(grep -cF -e '--repo acme/widgets --title The search cache answers a repeat search ' "$RI_GH/calls")"
eq "  ... and no call naming acme/secret" "" "$(grep 'acme/secret' "$RI_GH/calls")"
eq "  ... a sub_issues POST for each milestone issue, under the roadmap's issue" "2|acme/widgets#1 acme/widgets#2
acme/widgets#1 acme/widgets#3" "$(grep -c '^api --method POST repos/acme/widgets/issues/1/sub_issues ' "$RI_GH/calls")|$(cat "$RI_GH/links")"
eq "  ... and M2's bare line rewritten to the pointer" "**Issue:** acme/widgets#3" "$(m_issue M2)"
if [ -n "$VALIDATOR" ]; then
    (cd "$T" && "$VALIDATOR" validate "$RM") > "$T/v.out" 2>&1
    eq "shirabe validate passes on the result" 0 $?
else
    echo "SKIP: shirabe validate (no shirabe on PATH and SHIRABE_BIN unset)"
fi
cp "$RM" "$T/before.md"
: > "$RI_GH/calls"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "a second ensure prints only unchanged lines" "0 unchanged acme/widgets#1
unchanged acme/widgets#2
unchanged acme/widgets#3" "$RC $OUT"
eq "  ... making no issue create" "" "$(grep '^issue create' "$RI_GH/calls")"
cmp -s "$T/before.md" "$RM" && ok "  ... and leaving the file byte for byte the same" || bad "  ... and leaving the file byte for byte the same" "$(diff "$T/before.md" "$RM")"

echo "== a bare Issue value of the same owner or another =="
for v in acme/widgets acme/secret other/widgets; do
    world ROADMAP-two.md
    set_issue M2 "$v"
    OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
    eq "[$v] ensure exits 0, M2 created and linked in the roadmap's repository" "0 created M2 acme/widgets#3
linked M2 acme/widgets#3" "$RC $(naming M2)"
    eq "  ... the line rewritten to the new pointer" "**Issue:** acme/widgets#3" "$(m_issue M2)"
    eq "  ... and no call naming $v but the roadmap's own" "" "$(grep -F "$v" "$RI_GH/calls" | grep -v 'acme/widgets')"
done

echo "== two milestones with bare Issue values =="
two_world
set_issue M1 other/tools
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure exits 0, both created in the roadmap's repository" "0 created M1 acme/widgets#2
created M2 acme/widgets#3" "$RC $(grep '^created M' <<< "$OUT")"
eq "  ... both lines rewritten" "**Issue:** acme/widgets#2|**Issue:** acme/widgets#3" "$(m_issue M1)|$(m_issue M2)"
eq "  ... no call naming either bare value" "" "$(grep -e 'other/tools' -e 'acme/secret' "$RI_GH/calls")"

echo "== a sub-issue POST that fails on a bare-valued roadmap =="
two_world
set_issue M1 other/tools
echo 'sub_issues' > "$RI_GH/fail"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure exits 4" 4 "$RC"
eq "  ... printing failed link for M1" "failed link M1 acme/widgets#2 -- gh api --method POST repos/acme/widgets/issues/1/sub_issues -F sub_issue_id=<id of acme/widgets#2>" "$(grep '^failed' <<< "$OUT")"
eq "  ... with the pointer recorded in the file" "**Issue:** acme/widgets#2" "$(m_issue M1)"
rm -f "$RI_GH/fail"
: > "$RI_GH/calls"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "the next ensure links it and pairs M2, exiting 0" "0 unchanged acme/widgets#1
linked acme/widgets#2
created M2 acme/widgets#3
linked M2 acme/widgets#3
recorded $RM" "$RC $OUT"
eq "  ... both under the roadmap's issue" "acme/widgets#1 acme/widgets#2
acme/widgets#1 acme/widgets#3" "$(cat "$RI_GH/links")"

# ---- the pointer pull request (ensure without --no-pr) -------------------
# A git identity and no user or system configuration, so a commit is the
# same on every host.
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
# git_world: the current world's repository made a git repository on main,
# its files committed and pushed to a bare origin at $ORIGIN.
git_world() {
    REPO="$T/repo$N" ORIGIN="$T/origin$N.git"
    git init -q "$REPO" && git -C "$REPO" checkout -q -b main \
        && git -C "$REPO" add -A && git -C "$REPO" commit -qm init \
        && git init -q --bare "$ORIGIN" && git -C "$REPO" remote add origin "$ORIGIN" \
        && git -C "$REPO" push -q origin main 2> /dev/null || bad "git_world sets up the repository"
    HEAD0=$(git -C "$REPO" rev-parse HEAD)
}
# prtext <n>: pull request n's title and body, and the commit message on its branch.
prtext() {
    cat "$RI_GH/prs/$1.title" "$RI_GH/prs/$1.body"
    git -C "$ORIGIN" log -1 --format=%B "$(cat "$RI_GH/prs/$1.head")"
}
prcreates() { grep -c '^pr create ' "$RI_GH/calls"; }

echo "== the pointer pull request on a one-milestone roadmap =="
world ROADMAP-one.md
git_world
OUT=$(bash "$RI" ensure "$RM" 2> "$T/err"); RC=$?
eq "ensure without --no-pr exits 0" 0 "$RC"
eq "  ... printing the created, linked and recorded lines, then the pull request" "created roadmap acme/widgets#1
created M1 acme/widgets#2
linked M1 acme/widgets#2
recorded $RM
pr https://github.com/acme/widgets/pull/1" "$OUT"
eq "  ... with nothing on stderr" "" "$(cat "$T/err")"
eq "one gh pr create" 1 "$(prcreates)"
eq "  ... from roadmap-issues/one against main" "roadmap-issues/one main" "$(cat "$RI_GH/prs/1.head") $(cat "$RI_GH/prs/1.base")"
eq "  ... and the issue writes --no-pr makes" 3 "$(writes | wc -l | tr -d ' ')"
git -C "$ORIGIN" show roadmap-issues/one:docs/roadmaps/ROADMAP-one.md > "$T/branch.md" 2> /dev/null
cmp -s "$FX/ROADMAP-one.ensured.md" "$T/branch.md" && ok "the branch holds the ensured roadmap, byte for byte" \
    || bad "the branch holds the ensured roadmap, byte for byte" "$(diff "$FX/ROADMAP-one.ensured.md" "$T/branch.md")"
eq "  ... in one commit on the caller's HEAD" "$HEAD0" "$(git -C "$ORIGIN" rev-parse roadmap-issues/one^)"
eq "  ... touching only the roadmap" "docs/roadmaps/ROADMAP-one.md" "$(git -C "$ORIGIN" diff --name-only "$HEAD0" roadmap-issues/one)"
eq "the caller's branch is where it was" "main $HEAD0" "$(git -C "$REPO" rev-parse --abbrev-ref HEAD) $(git -C "$REPO" rev-parse HEAD)"
eq "  ... with a clean index and working tree" "" "$(git -C "$REPO" status --porcelain)"
eq "the title, body and commit message name no issue" "" "$(prtext 1 | grep -E '#|acme/')"
: > "$RI_GH/calls"
OUT=$(bash "$RI" ensure "$RM" 2> "$T/err"); RC=$?
eq "while the pull request is open a rerun is pending" "0 pending https://github.com/acme/widgets/pull/1" "$RC $OUT"
eq "  ... making no gh write" "|0" "$(writes)|$(prcreates)"

echo "== the pointer pull request on a roadmap that records every pointer =="
world ROADMAP-one.md
bash "$RI" ensure "$RM" --no-pr > /dev/null 2>&1 || bad "ensure --no-pr sets up the world"
git_world
: > "$RI_GH/calls"
OUT=$(bash "$RI" ensure "$RM" 2> "$T/err"); RC=$?
eq "ensure prints only unchanged lines" "0 unchanged acme/widgets#1
unchanged acme/widgets#2" "$RC $OUT"
eq "  ... opens no pull request and makes no write" "0|" "$(prcreates)|$(writes)"
eq "  ... and pushes no branch" "main" "$(git -C "$ORIGIN" for-each-ref --format='%(refname:short)' refs/heads)"

echo "== the pointer pull request whose create fails =="
world ROADMAP-one.md
git_world
echo '^pr create' > "$RI_GH/fail"
OUT=$(bash "$RI" ensure "$RM" 2> "$T/err"); RC=$?
eq "ensure exits 4 naming the rerun" "4 failed pr-create $RM -- roadmap-issues.sh ensure $RM" "$RC $(tail -n 1 <<< "$OUT")"
eq "  ... the pointers left in the working tree" "**Issue:** acme/widgets#2" "$(grep -F '**Issue:** acme/widgets#2' "$RM")"
rm -f "$RI_GH/fail"
: > "$RI_GH/calls"
OUT=$(bash "$RI" ensure "$RM" 2> "$T/err"); RC=$?
eq "the rerun opens the pull request from them" "0 unchanged acme/widgets#1
unchanged acme/widgets#2
pr https://github.com/acme/widgets/pull/1" "$RC $OUT"
eq "  ... creating no issue" "" "$(grep '^issue create' "$RI_GH/calls")"
eq "  ... and the working tree is clean again" "" "$(git -C "$REPO" status --porcelain)"

# ---- check and sync: the status-to-state table --------------------------
# ensured: a fresh world holding ROADMAP-one.md after ensure, M1's issue
# acme/widgets#2 linked under the roadmap's acme/widgets#1.
ensured() {
    world ROADMAP-one.md
    bash "$RI" ensure "$RM" --no-pr > /dev/null 2>&1 || bad "ensure sets up the world" "$(cat "$RI_GH/calls")"
    : > "$RI_GH/calls"
}
# status <text>: M1's Status line on the roadmap.
status() { sed "s/^\*\*Status:\*\* .*/**Status:** $1/" "$RM" > "$T/st" && cat "$T/st" > "$RM"; }
# v3: the roadmap read as roadmap/v3, whose closing status is Done (v4 has none).
v3() { sed "s|^schema: roadmap/v4\$|schema: roadmap/v3|" "$RM" > "$T/st" && cat "$T/st" > "$RM"; }
# issue2 <STATE> <REASON|-> <merged|other|->: acme/widgets#2 as GitHub holds it.
issue2() {
    local f="$RI_GH/issues/acme_widgets_2"
    echo "$1" > "$f.state"
    rm -f "$f.reason" "$f.closer"
    [ "$2" = - ] || echo "$2" > "$f.reason"
    [ "$3" = - ] || echo "$3" > "$f.closer"
}
have2() { local f="$RI_GH/issues/acme_widgets_2"; echo "$(cat "$f.state") $(cat "$f.reason" 2>/dev/null)"; }

echo "== a merge closed M1's issue while M1 reads In progress =="
ensured
status "In progress"
issue2 CLOSED COMPLETED merged
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "check reports the issue awaiting its verdict and exits 0" "0 awaiting-verdict M1 acme/widgets#2" "$RC $OUT"
OUT=$(bash "$RI" sync "$RM" --tag M1 2> "$T/err"); RC=$?
eq "sync --tag M1 without --confirmed leaves it" "0 unchanged acme/widgets#2" "$RC $OUT"
eq "  ... closed, with no gh write" "CLOSED COMPLETED|" "$(have2)|$(writes)"
OUT=$(bash "$RI" sync "$RM" --tag M1 --confirmed 2> "$T/err"); RC=$?
eq "sync --tag M1 --confirmed (a changes-needed verdict or a reopen) reopens it" "0 reopened acme/widgets#2" "$RC $OUT"
eq "  ... through gh issue reopen" "issue reopen 2 --repo acme/widgets" "$(writes)"
eq "  ... and the issue is open" "OPEN" "$(cat "$RI_GH/issues/acme_widgets_2.state")"
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "check then prints nothing for M1" "0 " "$RC $OUT"

echo "== a confirmed verdict that closes M1 =="
for st in Done Completed Verified; do
    ensured
    [ "$st" = Done ] && v3
    status "$st"
    issue2 CLOSED COMPLETED merged
    OUT=$(bash "$RI" sync "$RM" --tag M1 --confirmed 2> "$T/err"); RC=$?
    eq "$st, the issue closed by the merge: unchanged" "0 unchanged acme/widgets#2" "$RC $OUT"
    eq "  ... no gh write, closed as completed" "|CLOSED COMPLETED" "$(writes)|$(have2)"
    OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
    eq "  ... and check prints nothing" "0 " "$RC $OUT"
done
ensured
v3
status Dropped
issue2 CLOSED COMPLETED merged
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "check on Dropped with the issue closed as completed disagrees on the reason" "1 disagree M1 acme/widgets#2 not-planned completed" "$RC $OUT"
OUT=$(bash "$RI" sync "$RM" --tag M1 --confirmed 2> "$T/err"); RC=$?
eq "Dropped, closed as completed by the merge: the reason changes" "0 closed acme/widgets#2 not-planned" "$RC $OUT"
eq "  ... in place, the issue left closed" "api --method PATCH repos/acme/widgets/issues/2 -f state=closed -f state_reason=not_planned|CLOSED NOT_PLANNED" "$(writes)|$(have2)"
ensured
v3
status Done
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "check on Done with the issue still open disagrees" "1 disagree M1 acme/widgets#2 closed open" "$RC $OUT"
OUT=$(bash "$RI" sync "$RM" --tag M1 --confirmed 2> "$T/err"); RC=$?
eq "Done, no pull request closed the issue: it closes as completed" "0 closed acme/widgets#2 completed" "$RC $OUT"
eq "  ... through gh issue close" "issue close 2 --repo acme/widgets --reason completed|CLOSED COMPLETED" "$(writes)|$(have2)"
OUT=$(bash "$RI" sync "$RM" --tag M1 --confirmed 2> "$T/err"); RC=$?
eq "  ... and a second sync changes nothing" "0 unchanged acme/widgets#2|" "$RC $OUT|$(writes | grep -v '^issue close')"

echo "== an In progress milestone's issue closed by hand =="
ensured
status "In progress"
issue2 CLOSED COMPLETED other
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "check disagrees and exits 1" "1 disagree M1 acme/widgets#2 open closed" "$RC $OUT"
OUT=$(bash "$RI" sync "$RM" 2> "$T/err"); RC=$?
eq "sync reopens it, and the roadmap's own issue (Active) stays open" "0 reopened acme/widgets#2
unchanged acme/widgets#1" "$RC $OUT"
eq "  ... the one write the reopen" "issue reopen 2 --repo acme/widgets" "$(writes)"
bash "$RI" check "$RM" > /dev/null 2>&1
eq "  ... after which check agrees" 0 $?
sed 's/^status: Active$/status: Done/' "$RM" > "$T/st" && cat "$T/st" > "$RM"
v3
status Done
issue2 CLOSED COMPLETED merged
OUT=$(bash "$RI" sync "$RM" 2> "$T/err"); RC=$?
eq "sync on a Done roadmap closes the roadmap's own issue" "0 unchanged acme/widgets#2
closed acme/widgets#1 completed" "$RC $OUT"

echo "== a link that failed after the create =="
world ROADMAP-one.md
echo 'sub_issues' > "$RI_GH/fail"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure whose link fails exits 4, the pointers recorded" "4 recorded" "$RC $(grep -c '^\*\*Issue:\*\* acme/widgets#2$' "$RM" | sed 's/^1$/recorded/')"
rm -f "$RI_GH/fail"
: > "$RI_GH/calls"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "the next ensure links the recorded issue" "0 unchanged acme/widgets#1
linked acme/widgets#2" "$RC $OUT"
eq "  ... as a sub-issue of the roadmap's issue" "acme/widgets#1 acme/widgets#2" "$(cat "$RI_GH/links")"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "  ... and a second run prints unchanged" "0 unchanged acme/widgets#1
unchanged acme/widgets#2" "$RC $OUT"
world ROADMAP-one.md
echo 'sub_issues' > "$RI_GH/fail"
bash "$RI" ensure "$RM" --no-pr > /dev/null 2>&1
rm -f "$RI_GH/fail"
OUT=$(bash "$RI" sync "$RM" --tag M1 2> "$T/err"); RC=$?
eq "sync links it too" "0 linked acme/widgets#2
unchanged acme/widgets#2" "$RC $OUT"
OUT=$(bash "$RI" sync "$RM" --tag M1 2> "$T/err"); RC=$?
eq "  ... and a second sync prints unchanged" "0 unchanged acme/widgets#2" "$RC $OUT"

echo "== a GitHub failure during sync =="
ensured
v3
status Done
echo 'graphql' > "$RI_GH/fail"
OUT=$(bash "$RI" sync "$RM" --tag M1 --confirmed 2> "$T/err"); RC=$?
eq "sync whose read fails exits 4 with its rerun command" "4 failed read acme/widgets#2 -- roadmap-issues.sh sync $RM --tag M1 --confirmed" "$RC $OUT"
eq "  ... writing nothing" "" "$(writes)"
bash "$RI" sync "$RM" --tag M9 > /dev/null 2>&1
eq "sync --tag naming no milestone is usage" 64 $?

# ---- a private roadmap ----------------------------------------------------
# private_world: ROADMAP-private.md in acme/vault (private). M2's Issue line
# names acme/pub (public) and still carries **Public title:** and **Public
# text:** lines; M3 records acme/build-kit#5 (private), already a sub-issue.
private_world() {
    world ROADMAP-private.md acme/vault private acme/pub public acme/build-kit private
    set_issue M2 acme/pub
    echo acme/vault > "$RI_GH/repo"
    mkdir -p "$RI_GH/issues"
    echo "The build helper learns the index" > "$RI_GH/issues/acme_build-kit_5.title"
    : > "$RI_GH/issues/acme_build-kit_5.body"
    echo "acme/vault#9 acme/build-kit#5" > "$RI_GH/links"
}
# public_field <title|text> <value>: M2's **Public title:** or **Public text:** line.
public_field() {
    awk -v f="**Public $1:**" -v v="$2" 'index($0, f) == 1 { print f " " v; next } { print }' "$RM" > "$T/pt" && cat "$T/pt" > "$RM"
}

echo "== the pointer pull request on the private roadmap =="
private_world
git_world
OUT=$(bash "$RI" ensure "$RM" 2> "$T/err"); RC=$?
eq "ensure exits 0, the pull request last" "0 pr https://github.com/acme/vault/pull/1" "$RC $(tail -n 1 <<< "$OUT")"
eq "  ... M2's issue made in the roadmap's repository, not acme/pub" "created M2 acme/vault#3" "$(grep '^created M2' <<< "$OUT")"
eq "  ... and recorded on the branch" "**Issue:** acme/vault#3" "$(git -C "$ORIGIN" show roadmap-issues/private:docs/roadmaps/ROADMAP-private.md | grep -F '**Issue:** acme/vault#3')"
eq "the pull request's title names the roadmap's path" "Record the issue pointers of docs/roadmaps/ROADMAP-private.md" "$(cat "$RI_GH/prs/1.title")"
eq "  ... and the commit message carries it" "docs(roadmap): Record the issue pointers of docs/roadmaps/ROADMAP-private.md" "$(git -C "$ORIGIN" log -1 --format=%s roadmap-issues/private)"
eq "the title, body and commit message name neither acme/pub nor M2's issue" "" "$(prtext 1 | grep -E 'acme/pub|#')"

echo "== an internal roadmap is paired like a public one =="
world ROADMAP-one.md
echo internal > "$RI_GH/vis/acme_widgets"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure exits 0, creating and linking its issues" "0 created roadmap acme/widgets#1
created M1 acme/widgets#2
linked M1 acme/widgets#2
recorded $RM" "$RC $OUT"
eq "  ... with no refusal" "" "$(grep '^refused' <<< "$OUT")"
eq "  ... M1's issue a sub-issue of the roadmap's" "acme/widgets#1 acme/widgets#2" "$(cat "$RI_GH/links")"
eq "  ... and no read of the repository itself" "" "$(repo_reads)"

echo "== a private roadmap whose M2 still carries public fields =="
PT="Search installed plugins by name"
PX="Add a command that lists the installed plugins matching a name."
private_world
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure exits 0, M2 created and linked in the roadmap's repository" "0 created roadmap acme/vault#1
created M1 acme/vault#2
linked M1 acme/vault#2
created M2 acme/vault#3
linked M2 acme/vault#3
unchanged acme/build-kit#5
recorded $RM" "$RC $OUT"
eq "  ... M2's issue titled with the milestone's own title" "The public search command" "$(cat "$RI_GH/issues/acme_vault_3.title")"
eq "  ... and its body the Outcome and Evidence" "The internal index from docs/index.md answers the public command, as planned in the private roadmap.

Evidence:
- A reviewer runs the command and sees the answer." "$(cat "$RI_GH/issues/acme_vault_3.body")"
eq "  ... neither public field in any call or issue" "" "$(grep -rF -e "$PT" -e "$PX" "$RI_GH/calls" "$RI_GH/issues")"
eq "  ... and both public lines left in the file as they were" "$(grep '^\*\*Public ' "$FX/ROADMAP-private.md")" "$(grep '^\*\*Public ' "$RM")"
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "check on it prints nothing and exits 0" "0 " "$RC $OUT"
public_field text "Mirrors the Vault index for everyone."
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "  ... and still nothing once the public text names the roadmap's repository" "0 " "$RC $OUT"
echo internal > "$RI_GH/vis/acme_vault"
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "  ... or the roadmap's repository reads internal" "0 " "$RC $OUT"
OUT=$(bash "$RI" sync "$RM" 2> "$T/err"); RC=$?
eq "sync on it changes nothing, and leaves the issue outside the roadmap's repository" "0 unchanged acme/vault#2
unchanged acme/vault#3
left acme/build-kit#5 -- outside acme/vault
unchanged acme/vault#1" "$RC $OUT"
eq "across ensure, check and sync no call reads a repository's visibility" "" "$(repo_reads)"

# ---- adoption: an issue made and not recorded ----------------------------
# own_issue <owner/repo> <n> <title> [<STATE> [<author>]]: an issue already
# on GitHub, as an earlier run (or someone else) left it.
own_issue() {
    local f="$RI_GH/issues/$(printf '%s' "$1" | tr '/' '_')_$2"
    mkdir -p "$RI_GH/issues" "$RI_GH/next"
    printf '%s' "$3" > "$f.title"
    printf 'body as written\n' > "$f.body"
    [ -z "${4-}" ] || echo "$4" > "$f.state"
    [ -z "${5-}" ] || echo "$5" > "$f.author"
    local k; k=$(printf '%s' "$1" | tr '/' '_')
    [ "$(cat "$RI_GH/next/$k" 2>/dev/null || echo 0)" -ge "$2" ] || echo "$2" > "$RI_GH/next/$k"
}
M1T="A maintainer finds a plugin by name"
creates() { grep -c '^issue create ' "$RI_GH/calls"; }

for st in OPEN CLOSED; do
    echo "== M1's issue made and not recorded ($st) =="
    world ROADMAP-one.md
    own_issue acme/widgets 1 "$M1T" "$st"
    OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
    eq "ensure adopts it and exits 0" "0 created roadmap acme/widgets#2
adopted M1 acme/widgets#1
linked M1 acme/widgets#1
recorded $RM" "$RC $OUT"
    eq "  ... recording the pointer" "**Issue:** acme/widgets#1" "$(grep -F '**Issue:**' "$RM")"
    eq "  ... with one issue create, the roadmap's" "1 0" "$(creates) $(grep -cF -e "--title $M1T" "$RI_GH/calls")"
    eq "  ... and no edit to its title or body" "$M1T|body as written" "$(cat "$RI_GH/issues/acme_widgets_1.title")|$(cat "$RI_GH/issues/acme_widgets_1.body")"
    eq "  ... the search limited to the caller's own login" 1 "$(grep -c '^issue list --repo acme/widgets --author me --state all' "$RI_GH/calls")"
    : > "$RI_GH/calls"
    OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
    eq "  ... a second run prints only unchanged" "0 unchanged acme/widgets#2
unchanged acme/widgets#1" "$RC $OUT"
    eq "  ... with no write" "" "$(writes)"
done

echo "== the roadmap's own issue made and not recorded, closed =="
world ROADMAP-one.md
own_issue acme/widgets 1 "plugin search" CLOSED
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure adopts the roadmap's issue" "0 adopted roadmap acme/widgets#1
created M1 acme/widgets#2
linked M1 acme/widgets#2
recorded $RM" "$RC $OUT"
eq "  ... recording it in the frontmatter" "issue: acme/widgets#1" "$(grep '^issue:' "$RM")"
eq "  ... leaving its state alone" "CLOSED|plugin search" "$(cat "$RI_GH/issues/acme_widgets_1.state")|$(cat "$RI_GH/issues/acme_widgets_1.title")"
: > "$RI_GH/calls"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "  ... and a second run prints only unchanged" "0 unchanged acme/widgets#1
unchanged acme/widgets#2|" "$RC $OUT|$(writes)"

echo "== no adoption: another login, or a title that differs in case or whitespace =="
for t in "other:$M1T" "me:a maintainer finds a plugin by name" "me:$M1T " "me:A maintainer  finds a plugin by name"; do
    world ROADMAP-one.md
    own_issue acme/widgets 1 "${t#*:}" OPEN "${t%%:*}"
    OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
    eq "[${t%%:*}: '${t#*:}'] a new issue is created" "0 created M1 acme/widgets#3" "$RC $(grep '^created M1' <<< "$OUT")"
    eq "  ... and nothing adopted" "" "$(grep '^adopted' <<< "$OUT")"
done

echo "== two own issues with M1's exact title =="
two_world
own_issue acme/widgets 1 "$M1T"
own_issue acme/widgets 2 "$M1T" CLOSED
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure exits 2" 2 "$RC"
eq "  ... refusing M1 as ambiguous, naming both" "refused M1 ambiguous -- record the right issue on the **Issue:** line of M1 (acme/widgets#1 acme/widgets#2)" "$(grep '^refused' <<< "$OUT")"
eq "  ... creating nothing for M1" "" "$(grep '^issue create' "$RI_GH/calls" | grep -F "$M1T")"
eq "  ... and still pairing M2, in the roadmap's repository" "created M2 acme/widgets#4" "$(grep '^created M2' <<< "$OUT")"
eq "  ... recording nothing for M1" "**Issue:** acme/widgets#4" "$(grep -F '**Issue:**' "$RM")"

echo "== the pointer pull request with a refused milestone =="
two_world
own_issue acme/widgets 1 "$M1T"
own_issue acme/widgets 2 "$M1T"
git_world
OUT=$(bash "$RI" ensure "$RM" 2> "$T/err"); RC=$?
eq "ensure exits 2, refusing M1" "2 refused M1 ambiguous -- record the right issue on the **Issue:** line of M1 (acme/widgets#1 acme/widgets#2)" "$RC $(grep '^refused' <<< "$OUT")"
eq "  ... and still opens the pull request for M2" "pr https://github.com/acme/widgets/pull/1" "$(grep '^pr ' <<< "$OUT")"
eq "  ... recording M2's issue on the branch" "**Issue:** acme/widgets#4" "$(git -C "$ORIGIN" show roadmap-issues/two:docs/roadmaps/ROADMAP-two.md | grep -F '**Issue:**')"
eq "  ... naming neither candidate" "" "$(prtext 1 | grep -E '#|acme/')"

echo "== an adopted issue that is already a sub-issue =="
world ROADMAP-one.md
own_issue acme/widgets 1 "$M1T"
echo "acme/widgets#9 acme/widgets#1" > "$RI_GH/links"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure adopts it and links nothing" "0 created roadmap acme/widgets#2
adopted M1 acme/widgets#1
recorded $RM" "$RC $OUT"
eq "  ... no sub-issue add, its parent kept" "|acme/widgets#9 acme/widgets#1" "$(grep 'sub_issues' "$RI_GH/calls")|$(cat "$RI_GH/links")"

echo "== an older pointer in another repository, with no parent =="
for r in acme/tools other/tools; do
    ensured
    echo public > "$RI_GH/vis/$(printf '%s' "$r" | tr '/' '_')"
    own_issue "$r" 4 "Elsewhere" CLOSED
    status "In progress"
    sed "s|^\*\*Issue:\*\* acme/widgets#2\$|**Issue:** $r#4|" "$RM" > "$T/st" && cat "$T/st" > "$RM"
    eq "[$r] M1 records the older pointer" "**Issue:** $r#4" "$(m_issue M1)"
    OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
    eq "[$r] check still reads it and reports it" "1 disagree M1 $r#4 open closed" "$RC $OUT"
    : > "$RI_GH/calls"
    OUT=$(bash "$RI" sync "$RM" 2> "$T/err"); RC=$?
    eq "[$r] sync leaves it, outside the roadmap's repository" "0 left $r#4 -- outside acme/widgets
unchanged acme/widgets#1" "$RC $OUT"
    eq "  ... with no call naming it, no write to it and no sub-issue add" "|CLOSED" \
        "$(grep -e "$r" -e 'sub_issues' "$RI_GH/calls")|$(cat "$RI_GH/issues/$(printf '%s' "$r" | tr '/' '_')_4.state")"
    eq "  ... the links as ensure left them" "acme/widgets#1 acme/widgets#2" "$(cat "$RI_GH/links")"
    # Its own repository's merged pull request closed it: awaiting the verdict.
    echo merged > "$RI_GH/issues/$(printf '%s' "$r" | tr '/' '_')_4.closer"
    OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
    eq "[$r] closed by a merged pull request in its own repository, check reads it awaiting its verdict" \
        "0 awaiting-verdict M1 $r#4" "$RC $OUT"
done


echo "== an older roadmap whose populate table lists issues =="
world ROADMAP-legacy.md
own_issue acme/widgets 12 "Plugin search" OPEN someone
own_issue acme/widgets 14 "The old cache" CLOSED someone
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure exits 0" 0 "$RC"
eq "  ... adopting M1's issue, creating only the roadmap's and M2's" "created roadmap acme/widgets#15
adopted M1 acme/widgets#12
linked M1 acme/widgets#12
created M2 acme/widgets#16
not-adopted M2 other/widgets#3 -- close it by hand
linked M2 acme/widgets#16
recorded $RM" "$OUT"
eq "  ... never reading the other owner's issue" "" "$(grep 'other/widgets' "$RI_GH/calls")"
eq "  ... nor editing the adopted one" "Plugin search|body as written" "$(cat "$RI_GH/issues/acme_widgets_12.title")|$(cat "$RI_GH/issues/acme_widgets_12.body")"
eq "  ... and the Dropped M3 gets nothing" "" "$(awk '/^### M3:/ { m = 1 } m && /^\*\*Issue:\*\*/ { print; exit }' "$RM")"
: > "$RI_GH/calls"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "  ... a second run prints only unchanged" "0 unchanged acme/widgets#15
unchanged acme/widgets#12
unchanged acme/widgets#16" "$RC $OUT"
eq "  ... with no write" "" "$(writes)"
world ROADMAP-legacy.md acme/vault private acme/pub public
echo acme/vault > "$RI_GH/repo"
sed 's#https://github.com/acme/widgets/issues/12#https://github.com/acme/pub/issues/7#' "$RM" > "$T/lg" && cat "$T/lg" > "$RM"
own_issue acme/pub 7 "Plugin search"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "an older issue in another repository of the owner: a new one in the roadmap's repository" "0 created M1 acme/vault#2
not-adopted M1 acme/pub#7 -- close it by hand" "$RC $(naming M1 | grep -v '^linked')"
eq "  ... the older issue never read or linked" "" "$(grep -e 'acme/pub/issues' -e 'sub_issues.*pub' "$RI_GH/calls")"

echo "== a roadmap that isn't Active is left alone =="
for st in Draft Done; do
    world ROADMAP-legacy.md
    sed "s/^status: Active\$/status: $st/" "$RM" > "$T/lg" && cat "$T/lg" > "$RM"
    cp "$RM" "$T/before.md"
    OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
    eq "$st: ensure exits 0 printing nothing" "0 " "$RC $OUT"
    eq "  ... making no gh call" "" "$(cat "$RI_GH/calls")"
    cmp -s "$T/before.md" "$RM" && ok "  ... and no edit" || bad "  ... and no edit" "$(diff "$T/before.md" "$RM")"
done
world ROADMAP-one.md
sed "s/^status: Active\$/status: Draft/" "$RM" > "$T/lg" && cat "$T/lg" > "$RM"
OUT=$(bash "$RI" ensure "$RM" --no-pr --activating 2> "$T/err"); RC=$?
eq "Draft with --activating (the activation) pairs it" "0 created roadmap acme/widgets#1" "$RC $(head -n 1 <<< "$OUT")"
bash "$RI" ensure "$RM" --activating > /dev/null 2>&1
eq "  ... and --activating without --no-pr is usage" 64 $?

# ---- check: missing ------------------------------------------------------
echo "== check on an unfinished milestone with no pointer =="
world ROADMAP-one.md
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "check prints missing M1 and exits 1" "1 missing M1" "$RC $OUT"
sed "s/^status: Active\$/status: Draft/" "$RM" > "$T/lg" && cat "$T/lg" > "$RM"
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "  ... a Draft roadmap's unpaired milestone is not missing" "0 " "$RC $OUT"
sed "s/^status: Draft\$/status: Active/" "$RM" > "$T/lg" && cat "$T/lg" > "$RM"
v3
status Dropped
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "  ... a finished milestone with no pointer prints nothing" "0 " "$RC $OUT"

echo "== sync repairs what check reported =="
ensured
status Verified
issue2 OPEN - -
OUT=$(bash "$RI" check "$RM" 2> "$T/err"); RC=$?
eq "check: a Verified milestone's issue is open" "1 disagree M1 acme/widgets#2 closed open" "$RC $OUT"
OUT=$(bash "$RI" sync "$RM" 2> "$T/err"); RC=$?
eq "sync closes it and leaves the roadmap's own open" "0 closed acme/widgets#2 completed
unchanged acme/widgets#1" "$RC $OUT"
eq "  ... with one close and no reopen, create or edit" "issue close 2 --repo acme/widgets --reason completed" "$(writes)"
: > "$RI_GH/calls"
OUT=$(bash "$RI" sync "$RM" 2> "$T/err"); RC=$?
eq "  ... and a second sync prints only unchanged" "0 unchanged acme/widgets#2
unchanged acme/widgets#1|" "$RC $OUT|$(writes)"
ensured
status "In progress"
issue2 CLOSED COMPLETED other
bash "$RI" sync "$RM" > /dev/null 2>&1
eq "an In progress milestone's hand-closed issue reopens, never closes" "issue reopen 2 --repo acme/widgets" "$(writes)"

# ---- publish and bind ----------------------------------------------------
# A unit-claim.sh stand-in: $RI_GH/claim holds its exit code on the first
# line and its output after; no file reads free.
mkdir -p "$T/ucbin"
cat > "$T/ucbin/unit-claim.sh" <<'UC'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$RI_GH/uc.calls"
printf 'held_pr=%s\n' "${SHIRABE_HELD_PR-}" >> "$RI_GH/uc.calls"
if [ -f "$RI_GH/claim" ]; then
    sed -n '2,$p' "$RI_GH/claim"; exit "$(sed -n 1p "$RI_GH/claim")"
fi
printf 'issue=acme/widgets#2\nlogin=me\nclaim=free\nholders=\nvia=none\npr_open=false\nverdict=take-free\n'
UC
export UNIT_CLAIM_BIN="$T/ucbin/unit-claim.sh"
# claim <rc> <claim> <via> <holders> <pr_open> [next]: what the claim read answers.
claim() { printf '%s\nclaim=%s\nvia=%s\nholders=%s\npr_open=%s\nnext=%s\nreason=%s\n' "$1" "$2" "$3" "$4" "$5" "${6-}" "${6-}" > "$RI_GH/claim"; }
# pwrites: every call that changes something on GitHub, a comment and a pull
# request included.
pwrites() { grep -E '^(issue (create|edit|close|reopen|comment)|pr (create|edit)|api --method)' "$RI_GH/calls"; }
# pub_world: ensured, the roadmap's issue assigned to the caller alone, a
# public work repository acme/site, and a title and body that name nothing.
pub_world() {
    ensured
    echo me > "$RI_GH/issues/acme_widgets_1.assignees"
    echo public > "$RI_GH/vis/acme_site"
    printf 'Search plugins by name\n' > "$T/title"
    printf 'A maintainer runs one search and sees each installed plugin by name.\n\nDone when a reviewer sees the three sample plugins.\n' > "$T/body"
    rm -f "$RI_GH/claim"
    : > "$RI_GH/calls"
}
pub() { OUT=$(bash "$RI" publish "$RM" M1 --repo "${PUB_REPO:-acme/site}" --title-file "$T/title" --body-file "$T/body" --no-pr "$@" 2> "$T/err"); RC=$?; }
bind() { OUT=$(bash "$RI" bind "$RM" M1 --issue "${BIND_TO:-acme/site#7}" --no-pr "$@" 2> "$T/err"); RC=$?; }
# refused_clean <label> <want-prefix>: the run refused with that line, exit 2, and wrote nothing.
refused_clean() {
    case "$OUT" in "$2"*) eq "$1" "2|" "$RC|$(pwrites)" ;; *) bad "$1" "rc=$RC out=[$OUT] err=[$(cat "$T/err")]" ;; esac
}

echo "== publish: a free milestone, confirmed =="
pub_world
cp "$RM" "$T/before.md"
pub --confirm
eq "publish prints published, commented, closed and recorded, in order" "0 published M1 acme/site#1
commented acme/widgets#2
closed acme/widgets#2 not-planned
recorded $RM" "$RC $OUT"
eq "  ... the issue created with exactly the title and body, and no label" "Search plugins by name|$(cat "$T/body")" \
    "$(cat "$RI_GH/issues/acme_site_1.title")|$(cat "$RI_GH/issues/acme_site_1.body")"
eq "  ... the writes: the create, the one comment and the close as not planned" "issue create --repo acme/site --title Search plugins by name --body-file $(grep -o -- '--body-file [^ ]*' "$RI_GH/calls" | head -1 | cut -d' ' -f2)
issue comment 2 --repo acme/widgets --body-file $(grep '^issue comment' "$RI_GH/calls" | sed 's/.*--body-file //')
issue close 2 --repo acme/widgets --reason not planned" "$(pwrites)"
eq "  ... the comment is exactly Tracked in acme/site#1." "Tracked in acme/site#1." "$(jq -r .body "$RI_GH/issues/acme_widgets_2.comments" | sed -n 1p)"
eq "  ... the original closed as not planned" "CLOSED NOT_PLANNED" "$(have2)"
eq "  ... the record names the new issue" "**Issue:** acme/site#1" "$(m_issue M1)"
eq "  ... and nothing else in the roadmap changed" "1" "$(diff "$T/before.md" "$RM" | grep -c '^>')"
eq "  ... no sub-issue add" "" "$(grep sub_issues "$RI_GH/calls")"
eq "  ... the claim read with the roadmap's issue as parent and the one-login setting off" "read --issue acme/widgets#2 --parent acme/widgets#1
held_pr=off" "$(cat "$RI_GH/uc.calls")"
: > "$RI_GH/calls"
pub --confirm
refused_clean "a second publish refuses: the record is already outside the roadmap's repository" "refused M1 recorded -- M1 already records acme/site#1"

echo "== publish: the preview =="
pub_world
cp "$RM" "$T/before.md"
pub
eq "without --confirm the preview prints" "0 preview repository acme/site public
preview title Search plugins by name
preview body A maintainer runs one search and sees each installed plugin by name.
preview body 
preview body Done when a reviewer sees the three sample plugins.
preview then -- comment Tracked in <issue>. on acme/widgets#2, close it as not planned, record the issue on M1" "$RC $OUT"
eq "  ... with no write and the roadmap unchanged" "|same" "$(pwrites)|$(cmp -s "$T/before.md" "$RM" && echo same)"

echo "== publish: the holder =="
pub_world; rm -f "$RI_GH/issues/acme_widgets_1.assignees"; pub --confirm
refused_clean "an unassigned roadmap issue refuses" "refused M1 unheld -- nobody holds the roadmap"
pub_world; echo alice > "$RI_GH/issues/acme_widgets_1.assignees"; pub --confirm
refused_clean "a roadmap issue held by another refuses, naming them" "refused M1 held -- acme/widgets#1 is assigned to @alice"
pub_world; printf 'me\nalice\n' > "$RI_GH/issues/acme_widgets_1.assignees"; pub --confirm
refused_clean "a shared roadmap issue refuses, naming the other" "refused M1 held -- acme/widgets#1 is assigned to @alice"

echo "== publish: the milestone's claim =="
pub_world; claim 10 held assignee alice false; pub --confirm
refused_clean "a milestone assigned to another refuses, naming the assignment" "refused M1 taken -- acme/widgets#2 is assigned to @alice"
pub_world; claim 0 own assignee me false; pub --confirm
refused_clean "a milestone assigned to the caller refuses" "refused M1 taken -- acme/widgets#2 is assigned to @me"
pub_world; claim 10 held pr alice true "acme/widgets#2 has open pull request #12"; pub --confirm
refused_clean "an open closing pull request refuses, naming it" "refused M1 taken -- acme/widgets#2 has an open pull request: acme/widgets#2 has open pull request #12"
pub_world; claim 12 done closed "" false; pub --confirm
refused_clean "a done milestone refuses" "refused M1 done -- acme/widgets#2 is closed or merged"
pub_world; claim 11 contested assignee "me,alice" false; pub --confirm
refused_clean "a contested milestone refuses" "refused M1 contested -- acme/widgets#2 is contested by @me @alice"
pub_world; claim 2 "" "" "" "" "GitHub's rate limit refused the read"; pub --confirm
refused_clean "an unreadable claim refuses" "refused M1 unreadable -- the claim of acme/widgets#2 could not be read"
pub_world; claim 0 own roadmap me false; pub
eq "held only through the caller's own roadmap: allowed" "0 preview repository acme/site public" "$RC $(sed -n 1p <<< "$OUT")"
pub_world; claim 14 free none "" false; pub
eq "free where the caller can't assign: allowed, no assignment is written" "0 preview repository acme/site public" "$RC $(sed -n 1p <<< "$OUT")"

echo "== publish: the work repository =="
pub_world; PUB_REPO=acme/nowhere pub --confirm
refused_clean "a missing work repository refuses" "refused M1 no-repository -- GitHub returns no repository acme/nowhere"
pub_world; : > "$RI_GH/archived/acme_site" 2>/dev/null || { mkdir -p "$RI_GH/archived"; : > "$RI_GH/archived/acme_site"; }; pub --confirm
refused_clean "an archived work repository refuses" "refused M1 archived -- acme/site is archived"
pub_world; mkdir -p "$RI_GH/noissues"; : > "$RI_GH/noissues/acme_site"; pub --confirm
refused_clean "a work repository with issues off refuses" "refused M1 no-issues -- acme/site has issues turned off"
pub_world; echo public > "$RI_GH/vis/Acme_Widgets"; mkdir -p "$RI_GH/canon"; echo acme/widgets > "$RI_GH/canon/Acme_Widgets"; PUB_REPO=Acme/Widgets pub --confirm
refused_clean "the roadmap's own repository, in another case, refuses" "refused M1 same-repository -- acme/widgets is the roadmap's own repository"
pub_world; echo private > "$RI_GH/vis/acme_site"; pub --confirm
refused_clean "a private work repository under a public roadmap refuses" "refused M1 private -- acme/site is private"
pub_world; echo private > "$RI_GH/vis/acme_site"; echo private > "$RI_GH/vis/acme_widgets"; pub
eq "  ... but not under a private roadmap" "0 preview repository acme/site private" "$RC $(sed -n 1p <<< "$OUT")"

echo "== publish: the text =="
for bad_text in "see acme/widgets for the plan" "tracked at https://github.com/ACME/widgets/issues/3" "follows acme/widgets#3" \
    "the widgets repository" "(widgets)" "Widgets, then" "This comes from widgets." "from widgets. Then more" "(from widgets.)" "from widgets..." "read ROADMAP-one.md first" "notes in plan.MD, then"; do
    pub_world; printf '%s\n' "$bad_text" > "$T/body"; pub --confirm
    case "$OUT" in
        "refused M1 text -- the body names "*) eq "the body [$bad_text] refuses, quoting the part" "2|" "$RC|$(pwrites)" ;;
        *) bad "the body [$bad_text] refuses" "rc=$RC out=[$OUT]" ;;
    esac
done
pub_world; printf 'Fix widgets search\n' > "$T/title"; pub --confirm
eq "a title naming the repository refuses, quoting it" "2 refused M1 text -- the title names the roadmap's repository: \"widgets\"" "$RC $OUT"
pub_world; printf 'Fix the search in widgets.\n' > "$T/title"; pub --confirm
eq "a title ending in the name and a full stop refuses, quoting the name alone" "2 refused M1 text -- the title names the roadmap's repository: \"widgets\"" "$RC $OUT"
for near in "the widgets-ui package" "widgets_v2 and gadgets" "a widgetsmith" "widgets.io" "see widgets.io." "file.mdx" "a .mdpi screen" "markdown docs"; do
    pub_world; printf '%s\n' "$near" > "$T/body"; pub
    eq "the near-miss [$near] is accepted" "0 preview repository acme/site public" "$RC $(sed -n 1p <<< "$OUT")"
done

echo "== publish: a duplicate =="
pub_world; own_issue acme/site 4 "  Search plugins by name " OPEN; pub --confirm
refused_clean "an open issue of the caller's with the trimmed title refuses, naming it" "refused M1 duplicate -- acme/site#4 is open with this title"
pub_world; own_issue acme/site 4 "Search plugins by name" OPEN alice; pub
eq "  ... another login's issue with the title doesn't" "0 preview repository acme/site public" "$RC $(sed -n 1p <<< "$OUT")"
pub_world; own_issue acme/site 4 "Search plugins by name" CLOSED; pub
eq "  ... nor a closed one" "0 preview repository acme/site public" "$RC $(sed -n 1p <<< "$OUT")"

echo "== publish: a partial run is finished by the re-run =="
pub_world
echo '^issue close' > "$RI_GH/fail"
pub --confirm
eq "a failed close exits 4, naming the new issue and what ran" "4 failed close acme/site#1 -- done: create comment; re-run: roadmap-issues.sh publish $RM M1 --repo acme/site --title-file $T/title --body-file $T/body --no-pr --confirm" \
    "$RC $(tail -n 1 <<< "$OUT")"
rm -f "$RI_GH/fail"; : > "$RI_GH/calls"
pub --confirm
eq "  ... the re-run closes and records, creating nothing" "0 closed acme/widgets#2 not-planned
recorded $RM|issue close 2 --repo acme/widgets --reason not planned" "$RC $OUT|$(pwrites)"
eq "  ... one issue in the work repository" "1" "$(cat "$RI_GH/next/acme_site")"
pub_world
cp "$RM" "$T/before.md"; chmod a-w "$RM"
pub --confirm
chmod u+w "$RM"
eq "a failed record exits 4, naming the new issue" "4 failed record $RM -- acme/site#1, done: create comment close; re-run: roadmap-issues.sh publish $RM M1 --repo acme/site --title-file $T/title --body-file $T/body --no-pr --confirm" \
    "$RC $(tail -n 1 <<< "$OUT")"
: > "$RI_GH/calls"
pub --confirm
eq "  ... the re-run records it, writing nothing on GitHub" "0 recorded $RM||**Issue:** acme/site#1" "$RC $OUT|$(pwrites)|$(m_issue M1)"
pub_world
echo '^issue comment' > "$RI_GH/fail"
pub --confirm
eq "a failed comment exits 4, saying how to finish" "4 failed comment acme/site#1 -- done: create; comment Tracked in acme/site#1. on acme/widgets#2 by hand and re-run, or close acme/site#1 and re-run" \
    "$RC $(tail -n 1 <<< "$OUT")"
rm -f "$RI_GH/fail"; : > "$RI_GH/calls"
pub --confirm
refused_clean "  ... and the re-run refuses, naming the issue" "refused M1 duplicate -- acme/site#1 is open with this title"

echo "== publish: the pointer pull request =="
pub_world
git_world
: > "$RI_GH/calls"
OUT=$(bash "$RI" publish "$RM" M1 --repo acme/site --title-file "$T/title" --body-file "$T/body" --confirm 2> "$T/err"); RC=$?
eq "without --no-pr the record goes through the pointer pull request" "0 recorded $RM
pr https://github.com/acme/widgets/pull/1" "$RC $(tail -n 2 <<< "$OUT")"
eq "  ... whose branch records the new issue" "**Issue:** acme/site#1" \
    "$(git -C "$ORIGIN" show roadmap-issues/one:docs/roadmaps/ROADMAP-one.md | grep -F '**Issue:**')"
eq "  ... and the working tree is back to its committed copy" "" "$(git -C "$REPO" status --porcelain)"

echo "== bind: an existing issue =="
pub_world
own_issue acme/site 7 "Plugin search, the public side" OPEN alice
cp "$RM" "$T/before.md"
bind
eq "the preview names the target" "0 preview repository acme/site public
preview issue acme/site#7 Plugin search, the public side" "$RC $(sed -n 1,2p <<< "$OUT")"
eq "  ... and writes nothing" "|same" "$(pwrites)|$(cmp -s "$T/before.md" "$RM" && echo same)"
bind --confirm
eq "a confirmed bind prints bound, commented, closed and recorded" "0 bound M1 acme/site#7
commented acme/widgets#2
closed acme/widgets#2 not-planned
recorded $RM" "$RC $OUT"
eq "  ... with no write of any kind to the work repository" "" "$(pwrites | grep -- 'acme/site')"
eq "  ... the comment names the target" "Tracked in acme/site#7." "$(jq -r .body "$RI_GH/issues/acme_widgets_2.comments")"
eq "  ... and the record names it" "**Issue:** acme/site#7" "$(m_issue M1)"

echo "== bind: the target =="
pub_world; own_issue acme/site 7 "A fix" OPEN; echo "https://github.com/acme/site/pull/7" > "$RI_GH/issues/acme_site_7.url"; bind --confirm
refused_clean "a pull request refuses" "refused M1 target -- acme/site#7 is a pull request"
pub_world; own_issue acme/site 7 "A fix" CLOSED; bind --confirm
refused_clean "a closed issue refuses" "refused M1 target -- acme/site#7 is closed"
pub_world; bind --confirm
refused_clean "a missing issue refuses" "refused M1 target -- GitHub returns no issue acme/site#7"
pub_world; BIND_TO=acme/widgets#2 bind --confirm
refused_clean "an issue in the roadmap's repository refuses" "refused M1 same-repository -- acme/widgets is the roadmap's own repository"
pub_world; echo alice > "$RI_GH/issues/acme_widgets_1.assignees"; own_issue acme/site 7 "A fix" OPEN; bind --confirm
refused_clean "a roadmap held by another refuses the bind" "refused M1 held -- acme/widgets#1 is assigned to @alice"
pub_world; claim 10 held assignee alice false; own_issue acme/site 7 "A fix" OPEN; bind --confirm
refused_clean "a taken milestone refuses the bind" "refused M1 taken -- acme/widgets#2 is assigned to @alice"
pub_world; own_issue acme/site 7 "A fix" OPEN
echo '^issue close' > "$RI_GH/fail"; bind --confirm; rm -f "$RI_GH/fail"; : > "$RI_GH/calls"
bind --confirm
eq "a re-run after a failed close finishes the bind" "0 closed acme/widgets#2 not-planned
recorded $RM|issue close 2 --repo acme/widgets --reason not planned" "$RC $OUT|$(pwrites)"

echo "== bind: an issue another milestone records =="
world ROADMAP-two.md
bash "$RI" ensure "$RM" --no-pr > /dev/null 2>&1 || bad "ensure sets up the two-milestone world"
echo me > "$RI_GH/issues/acme_widgets_1.assignees"; echo public > "$RI_GH/vis/acme_site"; rm -f "$RI_GH/claim"
own_issue acme/site 7 "A fix" OPEN
sed "s|^\*\*Issue:\*\* acme/widgets#3\$|**Issue:** acme/site#7|" "$RM" > "$T/st" && cat "$T/st" > "$RM"
: > "$RI_GH/calls"
bind --confirm
refused_clean "the target another milestone records refuses" "refused M1 target -- acme/site#7 is already M2's issue"

echo
echo "roadmap-issues_test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
