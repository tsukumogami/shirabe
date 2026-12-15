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
# trusted; and the fingerprint the write and the record step compare.
#
# Runs offline on the gh-board stand-in.
# Usage: bash skills/coordinate/scripts/unit-prs_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }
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
fresh "$(pr 12 MERGED | jq -c '.headRefName = "other"')" "[]"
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
