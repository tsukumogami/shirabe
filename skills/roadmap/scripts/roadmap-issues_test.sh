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
# resolve prints a recorded issue and exits 3 for none. On a public roadmap
# whose M2 lands in a private repository, M2 is refused with its fixed line
# and no issue, M1 still gets its issue, and the exit is 2; a milestone in
# another owner's repository is refused as owner. A run without --no-pr is
# refused as usage, before any gh call.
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
# prints unchanged. A failed read exits 4 naming the sync that redoes it.
#
# Usage: bash skills/roadmap/scripts/roadmap-issues_test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq > /dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }
RI="$HERE/roadmap-issues.sh"
FX="$HERE/testdata/roadmap-issues"
T=$(mktemp -d "${TMPDIR:-/tmp}/roadmap-issues-test.XXXXXX") || exit 1
trap 'case "$T" in */roadmap-issues-test.*) rm -rf "$T" ;; esac' EXIT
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
# `gh repo view` is acme/widgets (public) plus the repositories named, and a
# copy of the fixture at $RM, in a docs/roadmaps directory of its own.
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
# writes: the recorded calls that change something on GitHub.
writes() { grep -E '^(issue (create|edit|close|reopen)|api --method (POST|PATCH|PUT|DELETE))' "$RI_GH/calls"; }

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
        for v in owner/repo/extra owner/..; do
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

echo "== a public roadmap's milestone in a private repository =="
world ROADMAP-two.md acme/secret private
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure exits 2" 2 "$RC"
eq "  ... refusing M2 and still creating M1's issue" "created roadmap acme/widgets#1
created M1 acme/widgets#2
linked M1 acme/widgets#2
refused M2 visibility -- edit the **Issue:** line of M2 to name a repository this roadmap may record
recorded $RM" "$OUT"
eq "  ... creating nothing in the private repository" "" "$(grep 'acme/secret' "$RI_GH/calls" | grep -v '^api repos/acme/secret --jq .visibility$')"
eq "  ... and leaving M2's Issue line as written" "**Issue:** acme/secret" "$(awk '/^### M2:/ { m = 1 } m && /^\*\*Issue:\*\*/ { print; exit }' "$RM")"

echo "== another owner's repository =="
world ROADMAP-two.md
sed 's#^\*\*Issue:\*\* acme/secret$#**Issue:** other/widgets#' "$RM" > "$T/rm" && cat "$T/rm" > "$RM"
OUT=$(bash "$RI" ensure "$RM" --no-pr 2> "$T/err"); RC=$?
eq "ensure exits 2" 2 "$RC"
eq "  ... refusing M2 as owner" "refused M2 owner -- edit the **Issue:** line of M2 to name a repository this roadmap may record" "$(grep '^refused' <<< "$OUT")"
eq "  ... without reading the other owner's repository" "" "$(grep 'other/' "$RI_GH/calls")"

echo "== the pull-request path =="
world ROADMAP-one.md
bash "$RI" ensure "$RM" > "$T/out" 2>&1
eq "ensure without --no-pr is refused as usage" 64 $?
eq "  ... before any gh call" "" "$(cat "$RI_GH/calls")"
cmp -s "$FX/ROADMAP-one.md" "$RM" && ok "  ... and the roadmap is untouched" || bad "  ... and the roadmap is untouched"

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

echo
echo "roadmap-issues_test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
