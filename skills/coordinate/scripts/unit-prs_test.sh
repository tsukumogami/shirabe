#!/usr/bin/env bash
# unit-prs_test.sh -- unit-prs.sh, the read of every pull request tied to a
# /coordinate unit, on the gh-board stand-in.
#
# Covers: the row's own pull request and every same-repository one from the
# unit's branch, read together (`gh pr list --head <branch> --state all
# --limit 100`); an open or draft one, the row's own or another from the
# branch, reads as open-pr and is named; a fork's pull request from a branch
# of the same name is dropped, so it reads neither open nor landed; two merges
# read landed, the later by merge time giving the head and the entry listing
# both; a merge into a base other than the default branch, a closed one and
# none at all read ended, listed under closed with their base; the commits a
# branch holds beyond the default branch, and a merge that carries them; the
# entry's closed list and decision clause; a
# cell naming a pull request in another repository, a fork's, or one whose
# head isn't the unit's branch, a list of 100, a list that leaves out the
# row's own, and a branch git wouldn't take are each a read that can't be
# trusted; each of the six reads (view, list, repository, merge comparison,
# branch ref, branch comparison) past its deadline; responses that aren't
# JSON, list entries missing a field asked for and MERGED entries missing
# their merge fields; every ref-name rule, refused with no gh call; every
# call naming its repository with GH_HOST and GH_REPO unset; a decision read
# held (2) when the manager's log can't be read; and the fingerprint the
# write and the record step compare.
#
# Runs offline on the gh-board stand-in.
# Usage: bash skills/coordinate/scripts/unit-prs_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/unit-prs-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
mkdir -p "$T/bin"
ln -sf "$HERE/testdata/gh-board" "$T/bin/gh"
export PATH="$T/bin:$PATH" GH_BOARD_DIR="$T/gh"
PROG=unit-prs-test
. "$HERE/board-lib.sh"
. "$HERE/unit-prs.sh"

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

MC12=cccccccccccccccccccccccccccccccccccccccc
MC15=dddddddddddddddddddddddddddddddddddddddd
MC16=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
H12=1111111111111111111111111111111111111111
H15=2222222222222222222222222222222222222222
CELL='[#12](https://github.com/acme/widgets/pull/12)'

# pr <n> <state> [jq object to merge]: one pull request as gh gives it, from
# acme/widgets' feat/x into main.
pr() {
    local x=${3-}; [ -n "$x" ] || x='{}'
    jq -nc --argjson n "$1" --arg s "$2" --argjson x "$x" '{number: $n, state: $s, isDraft: false,
        isCrossRepository: false, baseRefName: "main", headRefName: "feat/x", headRefOid: "1111111111111111111111111111111111111111",
        mergeCommit: null, mergedBy: null, mergedAt: null} + $x'
}
merged() { # merged <n> <merge commit> <head> <merged at>
    pr "$1" MERGED "$(jq -nc --arg m "$2" --arg h "$3" --arg t "$4" '{headRefOid: $h, mergeCommit: {oid: $m}, mergedBy: {login: "alice"}, mergedAt: $t}')"
}
# fresh <view-12-json> <list-json>: a new case directory, the repository's
# default branch main.
fresh() {
    rm -rf "$GH_BOARD_DIR"; mkdir -p "$GH_BOARD_DIR"
    [ -n "$1" ] && printf '%s\n' "$1" > "$GH_BOARD_DIR/prview-12.out"
    printf '%s\n' "$2" > "$GH_BOARD_DIR/prlist.out"
    echo '{"full_name":"acme/widgets","default_branch":"main"}' > "$GH_BOARD_DIR/repo.out"
}
reach() { jq -nc --arg s "$2" '{status: $s}' > "$GH_BOARD_DIR/compare-main...$1.out"; } # reach <merge commit> <status>
read_all() { BL_START=$SECONDS; up_read acme/widgets "${1:-feat/x}" "${2-$CELL}" "$T/prs.json"; }
calls() { cat "$GH_BOARD_DIR/calls" 2>/dev/null; }

echo "== the row's own pull request and the branch's, read together =="
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" "[$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)]"
reach $MC12 behind
read_all; eq "a merged pull request onto main reads" 0 $?
eq "it is landed" landed "$(up_outcome "$T/prs.json")"
eq "the record: the merge onto the default branch, by alice" "acme/widgets 12 MERGED true alice" \
    "$(jq -r '.[0] | "\(.repo) \(.number) \(.state) \(.on_default) \(.merged_by)"' "$T/prs.json")"
eq "one record for #12, read twice" 1 "$(jq length "$T/prs.json")"
grep -q -- '^pr list --repo acme/widgets --head feat/x --state all --limit 100 --json ' "$GH_BOARD_DIR/calls" \
    && ok "the branch's pull requests are listed by head, every state, up to 100" || bad "the branch's pull requests are listed by head, every state, up to 100" "$(calls)"
grep -q -- '^pr view 12 --repo acme/widgets --json .*isCrossRepository' "$GH_BOARD_DIR/calls" \
    && ok "the row's own is read on its own, with its head repository" || bad "the row's own is read on its own, with its head repository" "$(calls)"

echo "== an open or draft pull request is open-pr, named =="
fresh "$(pr 12 OPEN)" "[$(pr 12 OPEN)]"
read_all; eq "an open holding pull request reads" 0 $?
eq "it is open-pr" open-pr "$(up_outcome "$T/prs.json")"
eq "and names it" "acme/widgets#12" "$(up_open_list "$T/prs.json")"
eq "no comparison is read for an open one" "" "$(grep compare "$GH_BOARD_DIR/calls")"
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" \
    "[$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z), $(pr 13 OPEN '{"isDraft": true}')]"
reach $MC12 behind
read_all; eq "a merged holding pull request with a draft from the same branch reads" 0 $?
eq "it is open-pr, whatever merged" open-pr "$(up_outcome "$T/prs.json")"
eq "naming the draft" "acme/widgets#13 (draft)" "$(up_open_list "$T/prs.json")"

echo "== a fork's pull request from a branch of the same name doesn't count =="
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" \
    "[$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z), $(pr 14 OPEN '{"isCrossRepository": true}')]"
reach $MC12 behind
read_all; eq "with only a fork's pull request open, the read" 0 $?
eq "is landed" landed "$(up_outcome "$T/prs.json")"
eq "the fork's #14 is dropped" "12" "$(jq -r 'map(.number) | join(" ")' "$T/prs.json")"

echo "== two merges: landed, the later by merge time =="
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" \
    "[$(merged 15 $MC15 $H15 2026-12-02T09:00:00Z), $(merged 12 $MC12 $H12 2026-12-01T10:00:00Z), $(pr 17 CLOSED)]"
reach $MC12 behind; reach $MC15 identical
read_all; eq "two merged and one closed, none open, read" 0 $?
eq "landed" landed "$(up_outcome "$T/prs.json")"
eq "the head comes from the later merge, #15" "15 $H15" "$(up_latest_merge "$T/prs.json" | jq -r '"\(.number) \(.head_oid)"')"
eq "the merged list names both, in merge order" "acme/widgets#12 $MC12 by alice, acme/widgets#15 $MC15 by alice" "$(up_merged_list "$T/prs.json")"

echo "== a merge into another base reads ended, listed as closed with its base =="
fresh "$(merged 12 $MC16 $H12 2026-12-01T10:00:00Z | jq -c '.baseRefName = "release"')" \
    "[$(merged 12 $MC16 $H12 2026-12-01T10:00:00Z | jq -c '.baseRefName = "release"')]"
reach $MC16 diverged
read_all; eq "a merge into release reads" 0 $?
eq "and reads ended" ended "$(up_outcome "$T/prs.json")"
eq "it isn't on the default branch" false "$(jq -r '.[0].on_default' "$T/prs.json")"
eq "the merged list is none" none "$(up_merged_list "$T/prs.json")"
eq "the closed list names it with its base" "acme/widgets#12 into release" "$(up_closed_list "$T/prs.json")"
fresh "$(merged 12 $MC16 $H12 2026-12-01T10:00:00Z | jq -c '.baseRefName = "release"')" \
    "[$(merged 12 $MC16 $H12 2026-12-01T10:00:00Z | jq -c '.baseRefName = "release"'), $(merged 15 $MC15 $H15 2026-12-02T09:00:00Z)]"
reach $MC16 diverged; reach $MC15 behind
read_all; eq "a release merge beside a main merge reads" 0 $?
eq "and reads landed" landed "$(up_outcome "$T/prs.json")"
eq "the merged list names the main merge" "acme/widgets#15 $MC15 by alice" "$(up_merged_list "$T/prs.json")"
eq "the closed list names the release merge" "acme/widgets#12 into release" "$(up_closed_list "$T/prs.json")"

echo "== closed unmerged, or none at all, reads ended =="
fresh "" "[$(pr 21 CLOSED), $(pr 19 CLOSED)]"
read_all feat/x ''; eq "two closed pull requests read" 0 $?
eq "ended" ended "$(up_outcome "$T/prs.json")"
eq "the closed list names both, by number" "acme/widgets#19, acme/widgets#21" "$(up_closed_list "$T/prs.json")"
fresh "" "[]"
read_all feat/x ''; eq "a branch with no pull request reads" 0 $?
eq "ended" ended "$(up_outcome "$T/prs.json")"
eq "the closed list is none" none "$(up_closed_list "$T/prs.json")"
echo 'not json' > "$T/bad.json"
up_outcome "$T/bad.json" > "$T/out"; eq "a file that isn't a list reaches no outcome" "1 " "$? $(cat "$T/out")"
eq "handled compares as ended" ended "$(up_base_word handled)"
eq "landed compares as itself" landed "$(up_base_word landed)"

echo "== the branch's commits beyond the default branch =="
HB=3333333333333333333333333333333333333333
ahead() { # ahead <prs-json> -> AH, AHRC
    printf '%s\n' "$1" > "$T/ab.json"
    BL_START=$SECONDS; up_branch_ahead acme/widgets feat/x "$T/ab.json" > "$T/ah.out"; AHRC=$?; AH=$(cat "$T/ah.out")
}
fresh "" "[]"
jq -nc --arg s "$HB" '{ref: "refs/heads/feat/x", object: {sha: $s}}' > "$GH_BOARD_DIR/ref.out"
echo '{"ahead_by": 3, "status": "ahead"}' > "$GH_BOARD_DIR/compare-main...$HB.out"
ahead '[]'; eq "a branch three commits ahead, no merge carrying them" "0 3" "$AHRC $AH"
grep -q -- "^api --method GET repos/acme/widgets/git/ref/heads/feat/x$" "$GH_BOARD_DIR/calls" \
    && ok "  ... read by the branch's exact ref" || bad "  ... read by the branch's exact ref" "$(calls)"
ahead "[$(merged 12 $MC16 $HB 2026-12-01T10:00:00Z | jq -c '{number, state, head_oid: .headRefOid}')]"
eq "a merged pull request whose head is the branch's head carries them" "0 0" "$AHRC $AH"
fresh "" "[]"
echo 'gh: Not Found (HTTP 404)' > "$GH_BOARD_DIR/ref.err"; echo 1 > "$GH_BOARD_DIR/ref.rc"
ahead '[]'; eq "a branch GitHub doesn't have holds none" "0 0" "$AHRC $AH"
fresh "" "[]"
echo 'gh: server error (HTTP 502)' > "$GH_BOARD_DIR/ref.err"; echo 1 > "$GH_BOARD_DIR/ref.rc"
ahead '[]'; eq "a ref read that fails is no count" 1 "$AHRC"
case "$UP_WHY" in *"could not be read"*) ok "  ... saying why" ;; *) bad "  ... saying why" "$UP_WHY" ;; esac
fresh "" "[]"
jq -nc --arg s "$HB" '{object: {sha: $s}}' > "$GH_BOARD_DIR/ref.out"
echo '{"status": "ahead"}' > "$GH_BOARD_DIR/compare-main...$HB.out"
ahead '[]'; eq "a comparison with no count is no count" 1 "$AHRC"

echo "== the entry's closed list and decision clause =="
jq -nc '{verdict: "handled", unit: "feat-1", instance: "gone", reason: "dropped by the owner",
    prs: [{repo: "acme/widgets", number: 12, state: "CLOSED", base: "main", on_default: false, merge_commit: "", merged_by: "", merged_at: ""}],
    decision: {session: "dir-1", id: "000000000004", decider_kind: "person", decider: "bob", surface: "relay",
        reading: null, reason: "not needed any more", time: "2026-12-02T10:00:00.000Z"}}' > "$T/f.json"
eq "a handled entry carries the closed list and the decision" \
    'off-path feat-1: handled; merged: none; closed: acme/widgets#12; instance: gone; reason: dropped by the owner; decided by person bob via relay (dir-1 000000000004): "not needed any more"' \
    "$(up_entry_text "$T/f.json")"
jq -c '.verdict = "ended" | .decision = null | .prs = []' "$T/f.json" > "$T/g.json"
eq "an ended entry with no pull request" \
    'off-path feat-1: ended; merged: none; closed: none; instance: gone; reason: dropped by the owner' "$(up_entry_text "$T/g.json")"

echo "== reads that can't be trusted =="
# untrusted <label> <why-pattern> [branch [cell]]: up_read returns 1, UP_WHY saying why.
untrusted() {
    read_all "${3:-feat/x}" "${4-$CELL}"; local rc=$?
    eq "$1: not read" 1 "$rc"
    case "$UP_WHY" in *"$2"*) ok "$1: says why" ;; *) bad "$1: says why" "$UP_WHY" ;; esac
}
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z | jq -c '.headRefName = "other"')" "[]"
untrusted "a cell naming a pull request whose head isn't the unit's branch" "is not the unit's branch"
fresh "$(pr 12 OPEN '{"isCrossRepository": true}')" "[]"
untrusted "a cell naming a fork's pull request" "a fork"
fresh "" "[]"
untrusted "a cell naming a pull request in another repository" "outside the unit's repository" feat/x \
    '[#12](https://github.com/other/widgets/pull/12)'
eq "  ... with nothing read" "" "$(calls)"
untrusted "a cell that isn't a link" "is not a pull request link" feat/x '#12'
fresh "" "[]"
untrusted "a branch git wouldn't take" "is not a branch name" -feat ''
eq "  ... with nothing read" "" "$(calls)"
untrusted "a branch with .." "is not a branch name" 'feat/../x' ''
fresh "$(pr 12 OPEN)" "[]"
untrusted "a list that leaves out the row's own pull request" "leave out the holding's own"
fresh "" "$(jq -nc '[range(1; 101) | {number: ., state: "CLOSED", isDraft: false, isCrossRepository: false,
    baseRefName: "main", headRefName: "feat/x"}]')"
untrusted "a list of 100, which may be cut short" "may be cut short" feat/x ''
fresh "" '[{"number": 3, "state": "OPEN"}]'
untrusted "a list entry without the fields asked for" "not the shape asked for" feat/x ''
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" "[$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)]"
reach $MC12 weird
untrusted "a comparison that reads neither on nor off the default branch" "reads [weird]"

fresh "" "$(jq -nc '[range(1; 101) | {number: ., state: "CLOSED", isDraft: false, isCrossRepository: false,
    baseRefName: "main", headRefName: "feat/x", headRefOid: "1111111111111111111111111111111111111111",
    mergeCommit: null, mergedBy: null, mergedAt: null}]')"
untrusted "a list of exactly 100 well-formed closed pull requests" "may be cut short" feat/x ''

echo "== a read past its deadline is unreadable, naming the read =="
# late <key>: the response for <key> comes after the deadline. BL_START is
# bash's whole-second SECONDS, so the fast reads before the late one can
# cross a second tick and spend part of the budget; at 3 s that leaves the
# late read at least 2 s to run past, where 1 s let an earlier read run out
# of time first and name itself in UP_WHY.
late() { echo 8 > "$GH_BOARD_DIR/$1.sleep"; }
SAVED_DEADLINE=$BL_DEADLINE
BL_DEADLINE=3
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" "[$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)]"
reach $MC12 behind; late prview-12
untrusted "the pull request view past the deadline" "acme/widgets#12 could not be read (deadline)"
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" "[$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)]"
reach $MC12 behind; late prlist
untrusted "the branch's list past the deadline" "could not be listed (deadline)"
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" "[$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)]"
reach $MC12 behind; late repo
untrusted "the repository past the deadline" "acme/widgets could not be read (deadline)"
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" "[$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)]"
reach $MC12 behind; late "compare-main...$MC12"
untrusted "a merge comparison past the deadline" "merge commit could not be read (deadline)"
fresh "" "[]"
jq -nc --arg s "$HB" '{object: {sha: $s}}' > "$GH_BOARD_DIR/ref.out"; late ref
ahead '[]'; eq "the branch ref past the deadline: no count" 1 "$AHRC"
case "$UP_WHY" in *"branch feat/x could not be read (deadline)"*) ok "  ... naming the ref read" ;; *) bad "  ... naming the ref read" "$UP_WHY" ;; esac
fresh "" "[]"
jq -nc --arg s "$HB" '{object: {sha: $s}}' > "$GH_BOARD_DIR/ref.out"
echo '{"ahead_by": 0, "status": "identical"}' > "$GH_BOARD_DIR/compare-main...$HB.out"; late "compare-main...$HB"
ahead '[]'; eq "the branch comparison past the deadline: no count, never 0" "1 " "$AHRC $AH"
case "$UP_WHY" in *"with feat/x could not be read (deadline)"*) ok "  ... naming the comparison" ;; *) bad "  ... naming the comparison" "$UP_WHY" ;; esac
BL_DEADLINE=$SAVED_DEADLINE

echo "== a response that isn't JSON, or lacks a field asked for =="
fresh 'not json' "[]"
untrusted "a pull request view that isn't JSON" "not the shape asked for"
fresh "" 'not json'
untrusted "a list that isn't JSON" "are not a list" feat/x ''
fresh "" '{"number": 3}'
untrusted "a list that is an object" "are not a list" feat/x ''
for f in number state isDraft isCrossRepository baseRefName headRefName; do
    fresh "" "[$(pr 21 CLOSED | jq -c --arg f "$f" 'del(.[$f])')]"
    untrusted "a list entry missing $f" "not the shape asked for" feat/x ''
done
for f in headRefOid mergeCommit mergedBy mergedAt; do
    fresh "" "[$(merged 21 $MC12 $H12 2026-12-01T10:00:00Z | jq -c --arg f "$f" 'del(.[$f])')]"
    reach $MC12 behind
    untrusted "a MERGED entry missing $f" "not the shape asked for" feat/x ''
done
fresh "" "[$(merged 21 $MC12 $H12 2026-12-01T10:00:00Z | jq -c '.mergeCommit = null')]"
untrusted "a MERGED entry with a null merge commit" "not the shape asked for" feat/x ''
fresh "" "[$(merged 21 $MC12 $H12 yesterday)]"
untrusted "a MERGED entry whose merge time isn't a time" "not the shape asked for" feat/x ''
fresh "" "[$(merged 21 $MC12 $H12 2026-12-01T10:00:00Z | jq -c '.mergedBy = null')]"
reach $MC12 behind
read_all feat/x ''; eq "a MERGED entry whose merger GitHub no longer names still reads" 0 $?
eq "  ... merged by unknown" "acme/widgets#21 $MC12 by unknown" "$(up_merged_list "$T/prs.json")"
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" "[$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)]"
echo 'not json' > "$GH_BOARD_DIR/repo.out"; reach $MC12 behind
untrusted "a repository read that isn't JSON" "acme/widgets's record is not JSON"
fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" "[$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)]"
echo 'not json' > "$GH_BOARD_DIR/compare-main...$MC12.out"
untrusted "a merge comparison that isn't JSON" "is not JSON"
for st in "" ahead_of_time BEHIND; do
    fresh "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)" "[$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z)]"
    reach $MC12 "$st"
    untrusted "a merge comparison status [$st]" "reads [$st]"
done
fresh "" "[]"
echo 'not json' > "$GH_BOARD_DIR/ref.out"
ahead '[]'; eq "a branch ref that isn't JSON: no count" 1 "$AHRC"
fresh "" "[]"
jq -nc --arg s "$HB" '{object: {sha: $s}}' > "$GH_BOARD_DIR/ref.out"
echo 'gh: Forbidden (HTTP 403)' > "$GH_BOARD_DIR/ref.err"; echo 1 > "$GH_BOARD_DIR/ref.rc"
ahead '[]'; eq "a branch ref refused (403), not a 404: no count" 1 "$AHRC"
fresh "" "[]"
jq -nc --arg s "$HB" '{object: {sha: $s}}' > "$GH_BOARD_DIR/ref.out"
echo '{"ahead_by": "3", "status": "ahead"}' > "$GH_BOARD_DIR/compare-main...$HB.out"
ahead '[]'; eq "a comparison whose ahead_by isn't an integer: no count" 1 "$AHRC"
fresh "" "[]"
jq -nc --arg s "$HB" '{object: {sha: $s}}' > "$GH_BOARD_DIR/ref.out"
echo '{"ahead_by": -1, "status": "ahead"}' > "$GH_BOARD_DIR/compare-main...$HB.out"
ahead '[]'; eq "a comparison whose ahead_by is negative: no count" 1 "$AHRC"

echo "== a branch git's ref-name rules refuse is read nowhere =="
for b in -feat .feat 'feat/../x' 'feat//x' 'feat@{1}' 'feat/' 'feat.' 'feat.lock' 'feat/.x' 'feat x' 'feat~1' 'feat:x' 'feat^' 'fé'; do
    fresh "" "[]"
    untrusted "branch [$b]" "is not a branch name" "$b" ''
    eq "  ... with no gh call" "" "$(calls)"
done
fresh "" "[]"
ahead_bad() { BL_START=$SECONDS; up_branch_ahead acme/widgets "$1" "$T/ab.json" >/dev/null; }
echo '[]' > "$T/ab.json"
ahead_bad 'feat..x'; eq "the ahead read refuses [feat..x] too" 1 $?
eq "  ... with no gh call" "" "$(calls)"

echo "== GH_HOST and GH_REPO unset: every call names its repository =="
# repo_named: every logged call carries --repo acme/widgets or a
# repos/acme/widgets path.
repo_named() {
    local line bad_lines=
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        case " $line " in
            *" --repo acme/widgets "*|*" repos/acme/widgets/"*|*" repos/acme/widgets "*) ;;
            *) bad_lines="$bad_lines[$line] " ;;
        esac
    done < "$GH_BOARD_DIR/calls"
    if [ -s "$GH_BOARD_DIR/calls" ] && [ -z "$bad_lines" ]; then ok "$1"; else bad "$1" "${bad_lines:-no calls}"; fi
}
fresh "$(merged 12 $MC16 $H12 2026-12-01T10:00:00Z | jq -c '.baseRefName = "release"')" \
    "[$(merged 12 $MC16 $H12 2026-12-01T10:00:00Z | jq -c '.baseRefName = "release"')]"
reach $MC16 diverged
jq -nc --arg s "$HB" '{object: {sha: $s}}' > "$GH_BOARD_DIR/ref.out"
echo '{"ahead_by": 2, "status": "ahead"}' > "$GH_BOARD_DIR/compare-main...$HB.out"
(
    unset GH_HOST GH_REPO
    BL_START=$SECONDS
    up_read acme/widgets feat/x "$CELL" "$T/prs.json" && up_branch_ahead acme/widgets feat/x "$T/prs.json" >/dev/null
)
eq "the view, list, repository, merge comparison, ref and branch comparison all read" 0 $?
eq "  ... seven calls (the repository read twice)" 7 "$(grep -c . "$GH_BOARD_DIR/calls")"
repo_named "  ... each naming acme/widgets"

echo "== the manager's log can't be read: held, never handled =="
mkdir -p "$T/stub"
printf '#!/usr/bin/env bash\nexit 2\n' > "$T/stub/coord-log.sh"
printf '#!/usr/bin/env bash\necho "{}"\n' > "$T/stub/prov.sh"
( HERE=$T/stub; OFF_PATH_PROVENANCE=$T/stub/prov.sh; up_decision dir-1 000000000004 feat-1 coordinate-demo-x "$T/dec.json" )
eq "a dispatch read that fails returns 2" 2 $?
printf '#!/usr/bin/env bash\ncase "$1" in evidence) exit 1 ;; *) exit 2 ;; esac\n' > "$T/stub/coord-log.sh"
( HERE=$T/stub; OFF_PATH_PROVENANCE=$T/stub/prov.sh; up_decision dir-1 000000000004 feat-1 coordinate-demo-x "$T/dec.json" )
eq "no dispatch evidence and a run start that can't be read returns 2" 2 $?

echo "== a dispatch that launched nobody isn't when the holding was dispatched (shirabe#3259) =="
# The log holds a sent dispatch at 08:00 and a later paused one at 10:00, the
# answer after a redispatch that launched nobody; the decision is from 09:00.
cat > "$T/stub/coord-log.sh" <<'EOF'
#!/usr/bin/env bash
[ "$1" = evidence ] || exit 2
case " $* " in *" --where topic=feat-1 "*) ;; *) exit 1 ;; esac
case " $* " in *" --where dispatched=sent "*) t=08 ;; *) t=10 ;; esac
printf '{"timestamp":"2026-10-01T%s:00:00Z"}\n' "$t"
EOF
cat > "$T/stub/prov.sh" <<'EOF'
#!/usr/bin/env bash
echo '{"status":"in-effect","kind":"judgment","outcome":"settled","decider":{"kind":"person","surface":"app"},"quoted":{"handle":"owner","subject":{"pointer":"unit:feat-1"},"reason":"r"},"time":"2026-10-01T09:00:00Z","session":"dir-1","id":"000000000004","reading":"x"}'
EOF
( HERE=$T/stub; OFF_PATH_PROVENANCE=$T/stub/prov.sh; up_decision dir-1 000000000004 feat-1 coordinate-demo-x "$T/dec.json" || { echo "$UP_WHY"; exit 1; } ) > "$T/why"
eq "a decision after the dispatch that was sent is accepted" "0 " "$? $(cat "$T/why")"

echo "== a branch with no cell: the list alone =="
fresh "" "[$(pr 21 CLOSED)]"
read_all feat/x ''; eq "a row with a branch and no pull request cell reads" 0 $?
eq "the branch's pull requests" "21 CLOSED" "$(jq -r '.[] | "\(.number) \(.state)"' "$T/prs.json")"
eq "no pull request view is read" "" "$(grep '^pr view' "$GH_BOARD_DIR/calls")"

echo "== the fingerprint =="
printf '[%s]\n' "$(merged 12 $MC12 $H12 2026-12-01T10:00:00Z | jq -c '{repo: "acme/widgets", number, state, draft: false, merge_commit: .mergeCommit.oid, on_default: true}')" > "$T/a.json"
jq -c '.[0].draft = true' "$T/a.json" > "$T/b.json"
jq -c '. + [{repo: "acme/widgets", number: 30, state: "OPEN", draft: false, merge_commit: "", on_default: false}]' "$T/a.json" > "$T/c.json"
[ "$(up_fingerprint "$T/a.json")" = "$(up_fingerprint "$T/a.json")" ] && ok "the same facts give the same fingerprint" || bad "the same facts give the same fingerprint"
[ "$(up_fingerprint "$T/a.json")" != "$(up_fingerprint "$T/b.json")" ] && ok "a draft flag that changed changes it" || bad "a draft flag that changed changes it"
[ "$(up_fingerprint "$T/a.json")" != "$(up_fingerprint "$T/c.json")" ] && ok "a new pull request changes it" || bad "a new pull request changes it"

echo
echo "unit-prs: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
