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

echo
echo "roadmap-issues_test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
