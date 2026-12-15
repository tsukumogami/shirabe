#!/usr/bin/env bash
# off-path-facts_test.sh -- off-path-facts.sh, the check action of
# off_path_facts, reads what a unit that ended off the workflow's path came
# to and refuses what doesn't hold.
#
# Covers: landed for a holding pull request merged onto the default branch,
# its facts key-sealed with the repository, branch and cell the re-reads take;
# open-pr for the holding's own pull request open, and for a merged one beside
# a draft from the unit's branch, naming it in the token and the stored
# reason, sealed and with no key seal; a fork's pull request from the same
# branch name ignored, so the unit reads landed; two merges read landed, both
# in the facts; a merge into a base other than the default branch holds the
# state (exit 2), printing no token and storing nothing; and a Pull request
# cell whose head isn't the unit's branch, or that names another repository,
# read as unreadable, sealed, with the reason stored.
#
# Runs offline on the gh-board and koto stand-ins in a localized plugin tree.
# Usage: bash skills/coordinate/scripts/off-path-facts_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }
T=$(mktemp -d "${TMPDIR:-/tmp}/off-path-facts-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
. "$HERE/testdata/board/helpers.sh"
bt_setup
cp "$HERE/off-path-facts.sh" "$HERE/unit-prs.sh" "$PS/"
OPF="$PS/off-path-facts.sh"
CL="$PS/coord-log.sh"
PERMIT="readable merge:permit close:permit teardown:permit release:permit"
# The workspace root niwa lists instances from; it lists none, so the
# worker's instance is gone.
WS="$T/ws"
mkdir -p "$WS/.niwa"
: > "$WS/.niwa/workspace.toml"
printf '#!/usr/bin/env bash\n[ "$1 ${2-}" = "list --json" ] || exit 2\necho "[]"\n' > "$T/bin/niwa"
chmod +x "$T/bin/niwa"
export NIWA="$T/bin/niwa"

MC12=cccccccccccccccccccccccccccccccccccccccc
MC15=dddddddddddddddddddddddddddddddddddddddd
H15=2222222222222222222222222222222222222222
CELL='[#12](https://github.com/acme/widgets/pull/12)'

pr() { # pr <n> <state> [jq object to merge]: a pull request from acme/widgets' feat/x into main
    local x=${3-}; [ -n "$x" ] || x='{}'
    jq -nc --argjson n "$1" --arg s "$2" --argjson x "$x" '{number: $n, state: $s, isDraft: false,
        isCrossRepository: false, baseRefName: "main", headRefName: "feat/x", headRefOid: "1111111111111111111111111111111111111111",
        mergeCommit: null, mergedBy: null, mergedAt: null} + $x'
}
merged() { # merged <n> <merge commit> [head] [merged at]
    pr "$1" MERGED "$(jq -nc --arg m "$2" --arg h "${3:-$MOVED}" --arg t "${4:-2026-12-01T10:00:00Z}" \
        '{headRefOid: $h, mergeCommit: {oid: $m}, mergedBy: {login: "alice"}, mergedAt: $t}')"
}
reach() { jq -nc --arg s "$2" '{status: $s}' > "$GH_BOARD_DIR/compare-main...$1.out"; } # reach <merge commit> <status>
N=0
# at_facts <view-12-json> <list-json> [cell]: a run at off_path_facts, entered
# from wait's off-path event for feat-1, whose row links the cell (#12).
at_facts() {
    N=$((N + 1))
    S="coordinate-demo-20261201T1000$(printf '%02d' "$N")Z"
    bt_run "$S" "$PERMIT"
    bt_enter "$S" wait
    bt_evidence "$S" wait '{"event":"off-path","unit":"feat-1","report":"merged by hand; the worker was gone"}'
    bt_enter "$S" off_path_facts
    jq -nc --arg c "${3-$CELL}" '[{worker: "feat-1", unit: "Feature 1", repo: "acme/widgets", branch: "feat/x",
        verified_head: "", pull_request: $c}]' > "$BT_STATE/holdings"
    rm -rf "$GH_BOARD_DIR"; mkdir -p "$GH_BOARD_DIR"
    [ -n "$1" ] && printf '%s\n' "$1" > "$GH_BOARD_DIR/prview-12.out"
    printf '%s\n' "$2" > "$GH_BOARD_DIR/prlist.out"
    echo '{"full_name":"acme/widgets","default_branch":"main"}' > "$GH_BOARD_DIR/repo.out"
}
run() { OUT=$(cd "$WS" && bash "$OPF" --session "$S" 2>"$T/err"); RC=$?; }
facts() { cat "$KOTO_BOARD_DIR/sessions/$S/ctx/coord__off_path_facts.json" 2>/dev/null; }
sealed() { bash "$CL" check --session "$S" --state off_path_facts --sealed "$OUT" >/dev/null 2>&1; }

echo "== landed =="
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12)]"; reach $MC12 behind
run
eq "a merged holding pull request onto main: landed, exit 0" "0 landed feat-1 keyseal" "$RC $(printf '%s' "$OUT" | cut -d: -f1)"
sealed && ok "sealed to the latest entry into off_path_facts" || bad "sealed to the latest entry into off_path_facts" "$OUT"
eq "the facts keep the repository, branch and cell the re-reads take" "acme/widgets|feat/x|$CELL|gone" \
    "$(facts | jq -r '[.prior.repo, .prior.branch, .prior.pr_cell, .instance] | join("|")')"

echo "== open-pr =="
# open_pr <label> <token name> <named>: refused as open-pr, the token
# naming <token name> and the stored reason <named>, sealed, the
# reason stored with no key seal, exit 0.
open_pr() {
    run
    eq "$1: open-pr, naming it, exit 0" "0 open-pr feat-1 $2" "$RC ${OUT% sealed:*}"
    sealed && ok "$1: sealed to off_path_facts" || bad "$1: sealed to off_path_facts" "$OUT"
    case "$OUT" in *keyseal*) bad "$1: no key seal, so no write takes it" "$OUT" ;; *) ok "$1: no key seal, so no write takes it" ;; esac
    eq "$1: the stored reason names it" "open-pr true" "$(facts | jq -r --arg n "$3" '"\(.verdict) \(.why | contains($n))"')"
}
at_facts "$(pr 12 OPEN)" "[$(pr 12 OPEN)]"
open_pr "the holding's own pull request open" acme/widgets/pull/12 "acme/widgets#12"
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12), $(pr 13 OPEN '{"isDraft": true}')]"; reach $MC12 behind
open_pr "merged, with a draft from the unit's branch" acme/widgets/pull/13 "acme/widgets#13 (draft)"

echo "== a fork's pull request doesn't count; two merges land =="
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12), $(pr 14 OPEN '{"isCrossRepository": true}')]"; reach $MC12 behind
run
eq "with only a fork's pull request open: landed" "0 landed" "$RC ${OUT%% feat-1*}"
eq "  ... and the fork's isn't in the facts" "12" "$(facts | jq -r '.prs | map(.number) | join(" ")')"
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12), $(merged 15 $MC15 $H15 2026-12-02T09:00:00Z)]"
reach $MC12 behind; reach $MC15 behind
run
eq "two merges, none open: landed" "0 landed" "$RC ${OUT%% feat-1*}"
eq "  ... both in the facts" "12 15" "$(facts | jq -r '[.prs[] | select(.state == "MERGED" and .on_default) | .number] | join(" ")')"

echo "== a merge into another base holds, storing nothing =="
at_facts "$(merged 12 $MC12 | jq -c '.baseRefName = "release"')" "[$(merged 12 $MC12 | jq -c '.baseRefName = "release"')]"
reach $MC12 diverged
run
eq "exit 2, no token" "2 " "$RC $OUT"
eq "  ... and nothing stored" "" "$(facts)"
grep -q 'MERGED into release' "$T/err" && ok "  ... saying where it merged" || bad "  ... saying where it merged" "$(cat "$T/err")"

echo "== unreadable =="
unreadable() { # unreadable <label> <why-fragment>
    run
    eq "$1: unreadable, exit 0" "0 unreadable feat-1" "$RC ${OUT% sealed:*}"
    sealed && ok "$1: sealed to off_path_facts" || bad "$1: sealed to off_path_facts" "$OUT"
    eq "$1: the stored reason says why" "unreadable true" "$(facts | jq -r --arg w "$2" '"\(.verdict) \(.why | contains($w))"')"
}
at_facts "$(pr 12 MERGED | jq -c '.headRefName = "other"')" "[]"
unreadable "a cell naming a pull request whose head isn't the unit's branch" "is not the unit's branch"
at_facts "" "[]" '[#12](https://github.com/other/widgets/pull/12)'
unreadable "a cell naming a pull request in another repository" "outside the unit's repository"
eq "  ... with nothing read on GitHub" "" "$(cat "$GH_BOARD_DIR/calls" 2>/dev/null)"

echo
echo "off-path-facts: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
