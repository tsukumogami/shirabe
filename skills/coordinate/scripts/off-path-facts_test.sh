#!/usr/bin/env bash
# off-path-facts_test.sh -- off-path-facts.sh, the check action of
# off_path_facts, reads what a unit that ended off the workflow's path came
# to and refuses what doesn't hold.
#
# Covers: landed for a holding pull request merged onto the default branch,
# its facts key-sealed with the repository, branch and cell the re-reads take,
# and with the Side effects merge row the write drops (prior.merge_row, read
# through state-holding.sh --merge-row at the merged head, an explicit null
# when there is none or the unit ended, under the key seal), two such rows
# exiting 2 with nothing stored; open-pr for the holding's own pull request open, and for a merged one beside
# a draft from the unit's branch, naming it in the token and the stored
# reason, sealed and with no key seal; a fork's pull request from the same
# branch name ignored, so the unit reads landed; two merges read landed, both
# in the facts; ended for a merge into another base, a closed pull request or
# none at all; unmerged-work for a live worker whose branch is ahead with no
# merge carrying its head, and unreadable when that branch can't be read;
# handled for an ended unit citing a settled judgment, a cited decision kept
# beside landed, and bad-decision for each way a citation fails; and a Pull request
# cell whose head isn't the unit's branch, or that names another repository,
# read as unreadable, sealed, with the reason stored, as are a branch list of
# 100, one that isn't JSON, a merged entry missing its merge time, a list read
# past its deadline and a Branch cell git wouldn't take; a decision read that
# prints nothing, non-JSON or a non-object as bad-decision not-found; a unit
# no holding names as unknown-topic; and, with GH_HOST and GH_REPO unset,
# every gh call naming the unit's repository.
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
cp "$HERE/off-path-facts.sh" "$HERE/unit-prs.sh" "$HERE/worker-join.sh" "$PS/"
OPF="$PS/off-path-facts.sh"
CL="$PS/coord-log.sh"
PERMIT="readable merge:permit close:permit teardown:permit release:permit"
# The workspace root niwa lists instances from; it lists none, so the
# worker's instance is gone.
WS="$T/ws"
mkdir -p "$WS/.niwa"
: > "$WS/.niwa/workspace.toml"
# With $T/niwa-fail there, the listing fails (exit 1).
printf '#!/usr/bin/env bash\n[ "$1 ${2-}" = "list --json" ] || exit 2\n[ -e "%s" ] && exit 1\ncat "%s" 2>/dev/null || echo "[]"\n' "$T/niwa-fail" "$T/niwa-list" > "$T/bin/niwa"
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

echo "== landed keeps the Side effects merge row the write drops =="
MROW='{"at":1,"row":{"action":"merge","target":"acme/widgets#12","verified_head":"'$MOVED'","attempted":"2026-12-01T09:00Z","how_to_confirm":"gh pr view 12"}}'
keyseal() { printf '%s' "$OUT" | tr ' ' '\n' | sed -n 's/^keyseal:/sealed:/p'; }
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12)]"; reach $MC12 behind
printf '%s\n' "$MROW" > "$BT_STATE/merge_row"; : > "$BT_STATE/holding.calls"
run
eq "a merge row at the merged head: landed, exit 0" "0 landed" "$RC ${OUT%% feat-1*}"
eq "  ... prior.merge_row keeps it, row and index" "$(jq -c . <<< "$MROW")" "$(facts | jq -c '.prior.merge_row')"
grep -q -- "--topic feat-1 --merge-row $MOVED\$" "$BT_STATE/holding.calls" && ok "  ... asked of state-holding.sh at the merged head" \
    || bad "  ... asked of state-holding.sh at the merged head" "$(cat "$BT_STATE/holding.calls")"
bash "$CL" check --session "$S" --state off_path_facts --sealed "$(keyseal)" --key coord/off_path_facts.json > /dev/null 2>&1
eq "  ... the key seal verifies the stored facts" 0 $?
F="$KOTO_BOARD_DIR/sessions/$S/ctx/coord__off_path_facts.json"
jq -c '.prior.merge_row.at = 0' "$F" > "$T/f" && cp "$T/f" "$F"
bash "$CL" check --session "$S" --state off_path_facts --sealed "$(keyseal)" --key coord/off_path_facts.json > /dev/null 2>&1
eq "  ... and fails once prior.merge_row is edited: the seal covers it" 1 $?
rm -f "$BT_STATE/merge_row"
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12)]"; reach $MC12 behind
run
eq "no merge row: landed, prior.merge_row an explicit null" "0 landed true null" \
    "$RC ${OUT%% feat-1*} $(facts | jq -r '[(.prior | has("merge_row")), .prior.merge_row] | map(tojson) | join(" ")')"
at_facts "$(pr 12 CLOSED)" "[$(pr 12 CLOSED)]"; printf '%s\n' "$MROW" > "$BT_STATE/merge_row"; : > "$BT_STATE/holding.calls"
run
eq "ended: prior.merge_row null, whatever Side effects holds" "0 ended true null" \
    "$RC ${OUT%% feat-1*} $(facts | jq -r '[(.prior | has("merge_row")), .prior.merge_row] | map(tojson) | join(" ")')"
grep -q -- '--merge-row' "$BT_STATE/holding.calls" && bad "  ... with no merge row asked for" "$(cat "$BT_STATE/holding.calls")" \
    || ok "  ... with no merge row asked for"
rm -f "$BT_STATE/merge_row"
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12)]"; reach $MC12 behind
echo 65 > "$BT_STATE/merge_row.rc"
run
eq "two merge rows at the merged head (state-holding.sh exits 65): exit 2, nothing printed" "2 " "$RC $OUT"
eq "  ... and no facts stored" "" "$(facts)"
grep -q "Side effects can't be kept" "$T/err" && ok "  ... saying why" || bad "  ... saying why" "$(cat "$T/err")"
rm -f "$BT_STATE/merge_row.rc"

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

echo "== ended: nothing merged onto the default branch =="
at_facts "$(merged 12 $MC12 | jq -c '.baseRefName = "release"')" "[$(merged 12 $MC12 | jq -c '.baseRefName = "release"')]"
reach $MC12 diverged
run
eq "a merge into release, the instance gone: ended, exit 0" "0 ended feat-1 keyseal" "$RC $(printf '%s' "$OUT" | cut -d: -f1)"
sealed && ok "  ... sealed to off_path_facts" || bad "  ... sealed to off_path_facts" "$OUT"
eq "  ... the facts keep it, with no decision" "ended release null" "$(facts | jq -r '"\(.verdict) \(.prs[0].base) \(.decision)"')"
grep -q 'closed: acme/widgets#12 into release' "$T/err" && ok "  ... saying where it merged" || bad "  ... saying where it merged" "$(cat "$T/err")"
at_facts "$(pr 12 CLOSED)" "[$(pr 12 CLOSED)]"
run
eq "the holding's pull request closed unmerged: ended" "0 ended" "$RC ${OUT%% feat-1*}"
at_facts "" "[]" ""
run
eq "no pull request at all: ended" "0 ended" "$RC ${OUT%% feat-1*}"

unreadable() { # unreadable <label> <why-fragment>
    run
    eq "$1: unreadable, exit 0" "0 unreadable feat-1" "$RC ${OUT% sealed:*}"
    sealed && ok "$1: sealed to off_path_facts" || bad "$1: sealed to off_path_facts" "$OUT"
    eq "$1: the stored reason says why" "unreadable true" "$(facts | jq -r --arg w "$2" '"\(.verdict) \(.why | contains($w))"')"
}
echo "== unmerged-work: a live worker's branch holds work no merge carries =="
HB=3333333333333333333333333333333333333333
# The instance niwa names <topic>-<8 hex>, assembled from its hex part.
HX=0a1b2c3d
live() { echo "[{\"session_name\": \"feat_1-$HX\", \"path\": \"/w/feat_1-$HX\"}]" > "$T/niwa-list"; }
branch_at() { # branch_at <sha> <ahead_by>
    jq -nc --arg s "$1" '{ref: "refs/heads/feat/x", object: {sha: $s}}' > "$GH_BOARD_DIR/ref.out"
    jq -nc --argjson n "$2" '{ahead_by: $n, status: "ahead"}' > "$GH_BOARD_DIR/compare-main...$1.out"
}
at_facts "$(pr 12 CLOSED)" "[$(pr 12 CLOSED)]"; live; branch_at $HB 2
run
eq "a closed pull request, the instance present, two commits ahead: unmerged-work" "0 unmerged-work feat-1 feat/x" "$RC ${OUT% sealed:*}"
sealed && ok "  ... sealed to off_path_facts" || bad "  ... sealed to off_path_facts" "$OUT"
case "$OUT" in *keyseal*) bad "  ... no key seal" "$OUT" ;; *) ok "  ... no key seal" ;; esac
eq "  ... the stored reason counts the commits" "unmerged-work true" "$(facts | jq -r '"\(.verdict) \(.why | contains("holds 2 commits"))"')"
at_facts "$(merged 12 $MC12 $HB | jq -c '.baseRefName = "release"')" "[$(merged 12 $MC12 $HB | jq -c '.baseRefName = "release"')]"
reach $MC12 diverged; live; branch_at $HB 2
run
eq "the branch's head carried by a merge into release: ended" "0 ended" "$RC ${OUT%% feat-1*}"
at_facts "$(pr 12 CLOSED)" "[$(pr 12 CLOSED)]"; live; branch_at $HB 0
run
eq "a live branch with nothing beyond the default branch: ended" "0 ended" "$RC ${OUT%% feat-1*}"
at_facts "$(pr 12 CLOSED)" "[$(pr 12 CLOSED)]"; live
echo 'gh: server error (HTTP 502)' > "$GH_BOARD_DIR/ref.err"; echo 1 > "$GH_BOARD_DIR/ref.rc"
unreadable "a branch read that fails, the instance present" "could not be read"
rm -f "$T/niwa-list"

echo "== handled: ended with a decision that holds =="
# A stand-in for standing-provenance.sh --writer --kind: prints $T/prov.
printf '#!/usr/bin/env bash\ncat "%s"\n' "$T/prov" > "$T/prov.sh"
export OFF_PATH_PROVENANCE="$T/prov.sh"
prov() { # prov [jq edit]: a settled judgment by person bob, pointer unit:feat-1, after the run started
    jq -nc '{session: "dir-1", id: "000000000004", status: "in-effect", kind: "judgment", outcome: "settled",
        time: "2026-12-02T10:00:00.000Z", reading: null,
        decider: {kind: "person", surface: "relay"}, writer: {run: ["coordinate-demo-x"]},
        quoted: {subject: {what: "close", pointer: "unit:feat-1"}, reason: "dropped by the owner", handle: "bob"}}' \
        | jq -c "${1:-.}" > "$T/prov"
}
# at_decided <cite>: an ended unit (its pull request closed) whose event cites <cite>.
at_decided() {
    at_facts "$(pr 12 CLOSED)" "[$(pr 12 CLOSED)]"
    jq -nc --arg d "$1" '{event: "off-path", unit: "feat-1", report: "dropped", decision: $d}' > "$T/ev"
    bt_evidence "$S" wait "$(cat "$T/ev")"
    bt_enter "$S" off_path_facts
}
prov; at_decided "dir-1 000000000004"
run
eq "a closed pull request with a settled judgment by bob: handled" "0 handled feat-1 keyseal" "$RC $(printf '%s' "$OUT" | cut -d: -f1)"
sealed && ok "  ... sealed to off_path_facts" || bad "  ... sealed to off_path_facts" "$OUT"
eq "  ... the facts keep the decision" "dir-1 000000000004 person bob relay" \
    "$(facts | jq -r '.decision | "\(.session) \(.id) \(.decider_kind) \(.decider) \(.surface)"')"
prov '.quoted.reason = "drop it; \"now\"\nplease"'; at_decided "dir-1 000000000004"
run
eq "a decision reason with ; \" and a newline is kept as data" 'drop it now please' "$(facts | jq -r '.decision.reason')"
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12)]"; reach $MC12 behind
bt_evidence "$S" wait '{"event":"off-path","unit":"feat-1","report":"merged","decision":"dir-1 000000000004"}'
bt_enter "$S" off_path_facts
run
eq "a decision cited beside a merge onto main: still landed" "0 landed" "$RC ${OUT%% feat-1*}"
eq "  ... with the decision in the facts" "bob" "$(facts | jq -r '.decision.decider')"

echo "== bad-decision =="
# bad <label> <slug> <cite> [prov jq edit]
bad_dec() {
    prov "${4:-.}"; at_decided "$3"
    run
    eq "$1: bad-decision $2" "0 bad-decision feat-1 $2" "$RC ${OUT% sealed:*}"
    case "$OUT" in *keyseal*) bad "$1: no key seal" "$OUT" ;; *) ok "$1: no key seal" ;; esac
}
bad_dec "a citation that isn't <session> <id>" malformed "dir-1 4"
bad_dec "a decision koto can't find" not-found "dir-1 000000000004" '{why: "no such decision"}'
bad_dec "a reversed decision" reversed "dir-1 000000000004" '.status = "reversed"'
bad_dec "a refused decision" refused "dir-1 000000000004" '.status = "refused"'
bad_dec "a provisional state choice" not-settled "dir-1 000000000004" '.kind = "state-choice" | .outcome = "provisional"'
bad_dec "a decision with no decider" no-decider "dir-1 000000000004" '.quoted.handle = ""'
bad_dec "a decision about another unit" wrong-unit "dir-1 000000000004" '.quoted.subject.pointer = "unit:feat-2"'
bad_dec "a decision recorded before the run started" before-dispatch "dir-1 000000000004" '.time = "2026-09-01T10:00:00.000Z"'
bad_dec "a decision by the manager's own run" self-decided "dir-1 000000000004" \
    '.decider = {kind: "session", session: "coordinate-demo-x", surface: "session"}'
eq "  ... the stored reason says why" "true" "$(facts | jq -r '.why | contains("authorize its own closure")')"
# The provenance read printing nothing, something that isn't JSON, or JSON
# that isn't an object: not-found, never handled.
for body in '' 'not json' '[1, 2]' '"in-effect"'; do
    at_decided "dir-1 000000000004"
    printf '%s' "$body" > "$T/prov"
    run
    eq "provenance printing [$body]: bad-decision not-found" "0 bad-decision feat-1 not-found" "$RC ${OUT% sealed:*}"
done
unset OFF_PATH_PROVENANCE

echo "== unreadable =="
at_facts "$(merged 12 $MC12 | jq -c '.headRefName = "other"')" "[]"
unreadable "a cell naming a pull request whose head isn't the unit's branch" "is not the unit's branch"
at_facts "" "[]" '[#12](https://github.com/other/widgets/pull/12)'
unreadable "a cell naming a pull request in another repository" "outside the unit's repository"
eq "  ... with nothing read on GitHub" "" "$(cat "$GH_BOARD_DIR/calls" 2>/dev/null)"
at_facts "$(merged 12 $MC12)" "$(jq -nc '[range(1; 101) | {number: ., state: "CLOSED", isDraft: false,
    isCrossRepository: false, baseRefName: "main", headRefName: "feat/x", headRefOid: "1111111111111111111111111111111111111111",
    mergeCommit: null, mergedBy: null, mergedAt: null}]')"
unreadable "a branch list of exactly 100" "may be cut short"
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12)]"
echo 'not json' > "$GH_BOARD_DIR/prlist.out"
unreadable "a branch list that isn't JSON" "are not a list"
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12 | jq -c 'del(.mergedAt)')]"; reach $MC12 behind
unreadable "a merged list entry missing its merge time" "not the shape asked for"
# A 3 s deadline, not 1: the deadline counts whole seconds from the start, and
# the reads before the list can cross a tick and spend part of it.
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12)]"; echo 8 > "$GH_BOARD_DIR/prlist.sleep"
OUT=$(cd "$WS" && BOARD_DEADLINE_SECS=3 bash "$OPF" --session "$S" 2>"$T/err"); RC=$?
eq "the branch list past the deadline: unreadable" "0 unreadable feat-1" "$RC ${OUT% sealed:*}"
eq "  ... naming the read" "true" "$(facts | jq -r '.why | contains("could not be listed (deadline)")')"
at_facts "" "[]"
jq -c '.[0].branch = "feat..x"' "$BT_STATE/holdings" > "$T/h" && cp "$T/h" "$BT_STATE/holdings"
unreadable "a Branch cell git wouldn't take" "is not a branch name"
eq "  ... with nothing read on GitHub" "" "$(cat "$GH_BOARD_DIR/calls" 2>/dev/null)"

echo "== unknown-topic: a unit no holding names =="
at_facts "$(merged 12 $MC12)" "[$(merged 12 $MC12)]"; reach $MC12 behind
jq -c '.[0].worker = "feat-9"' "$BT_STATE/holdings" > "$T/h" && cp "$T/h" "$BT_STATE/holdings"
run
eq "an event for feat-1 with no feat-1 row: unknown-topic, exit 0" "0 unknown-topic feat-1" "$RC ${OUT% sealed:*}"
sealed && ok "  ... sealed to off_path_facts" || bad "  ... sealed to off_path_facts" "$OUT"
case "$OUT" in *keyseal*) bad "  ... no key seal" "$OUT" ;; *) ok "  ... no key seal" ;; esac
eq "  ... the stored reason names the unit" "unknown-topic true" "$(facts | jq -r '"\(.verdict) \(.why | contains("feat-1"))"')"
eq "  ... with nothing read on GitHub" "" "$(cat "$GH_BOARD_DIR/calls" 2>/dev/null)"

echo "== GH_HOST and GH_REPO unset: every gh call names its repository =="
HB2=4444444444444444444444444444444444444444
at_facts "$(pr 12 CLOSED)" "[$(pr 12 CLOSED)]"; live; branch_at $HB2 0
OUT=$(cd "$WS" && env -u GH_HOST -u GH_REPO bash "$OPF" --session "$S" 2>"$T/err"); RC=$?
eq "a live worker's closed unit, read with GH_HOST and GH_REPO unset: ended" "0 ended" "$RC ${OUT%% feat-1*}"
NOREPO=$(grep -v -e ' --repo acme/widgets\( \|$\)' -e ' repos/acme/widgets\(/\|$\)' "$GH_BOARD_DIR/calls" | grep . )
eq "  ... every call (view, list, ref, repository, comparison) names acme/widgets" "" "$NOREPO"
eq "  ... five calls" 5 "$(grep -c . "$GH_BOARD_DIR/calls")"
rm -f "$T/niwa-list"

echo "== the instance is what worker-join.sh wj_liveness reads of the same listing =="
# Each case writes one listing and the Holdings rows, reads wj_liveness
# directly from the workspace root (the holding by its kept identity, the
# other holdings' identities claimed), and runs off-path-facts on a closed
# unit with nothing beyond the default branch: live is `present`, gone is
# `gone`, and unknown is a refusal (exit 2) with no facts stored.
D1=0a1b2c3d-''1111-4111-8111-111111111111
D2=0a1b2c3d-''2222-4222-8222-222222222222
mkdir -p "$T/wj"
wj_read() {
    (cd "$WS" && PROG=off-path-facts-test && . "$PS/worker-join.sh" && wj_open "$T/wj" \
        && R=$(cat "$BT_STATE/holdings") \
        && wj_liveness "$(wj_holding_of feat-1 "$R")" "$(wj_claimed_of feat-1 "$R")" | jq -r '.liveness')
}
# wj_case <label> <listing> <holdings-jq-edit> <want-liveness> [niwa-fails]
wj_case() {
    at_facts "$(pr 12 CLOSED)" "[$(pr 12 CLOSED)]"; branch_at $HB 0
    printf '%s\n' "$2" > "$T/niwa-list"
    jq -c "$3" "$BT_STATE/holdings" > "$T/h" && cp "$T/h" "$BT_STATE/holdings"
    rm -f "$T/niwa-fail"; [ -z "${5-}" ] || : > "$T/niwa-fail"
    local lv want
    lv=$(wj_read)
    eq "$1: wj_liveness reads $4" "$4" "$lv"
    case "$lv" in
        live) want="0 ended present" ;;
        gone) want="0 ended gone" ;;
        *) want="2  " ;;
    esac
    run
    eq "  ... off-path-facts reads the same" "$want" "$RC ${OUT%% feat-1*} $(facts | jq -r '.instance // ""')"
    rm -f "$T/niwa-fail" "$T/niwa-list"
}
ROW1="{\"session_name\": \"feat_1-$HX\", \"name\": \"tsuku+feat_1-$HX\", \"path\": \"/w/feat_1-$HX\""
wj_case "the topic's row listed" "[$ROW1}]" '.' live
wj_case "nothing listed" '[]' '.' gone
wj_case "a kept dispatch id the listing doesn't carry, the topic's row listed" "[$ROW1, \"dispatch_id\": \"$D2\"}]" \
    ".[0].identity = {dispatch_id: \"$D1\"}" gone
wj_case "a kept dispatch id the listing carries" "[$ROW1, \"dispatch_id\": \"$D1\"}]" \
    ".[0].identity = {dispatch_id: \"$D1\"}" live
wj_case "the topic's row claimed by another holding's kept identity" "[$ROW1, \"dispatch_id\": \"$D2\"}]" \
    ". + [{worker: \"feat-2\", unit: \"Feature 2\", repo: \"acme/widgets\", branch: \"feat/y\", identity: {dispatch_id: \"$D2\"}}]" gone
wj_case "two rows pairing with the topic" "[$ROW1}, {\"session_name\": \"feat_1-""9f8e7d6c\", \"path\": \"/w/feat_1-""9f8e7d6c\"}]" '.' unknown
wj_case "a listing that isn't JSON" 'not json' '.' unknown
wj_case "a listing that fails" "[$ROW1}]" '.' unknown fail
at_facts "$(pr 12 CLOSED)" "[$(pr 12 CLOSED)]"; : > "$T/niwa-fail"
run
grep -q "listing-failed), so feat-1's instance can't be told" "$T/err" && ok "a failed listing's refusal says why" \
    || bad "a failed listing's refusal says why" "$(cat "$T/err")"
rm -f "$T/niwa-fail"

echo
echo "off-path-facts: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
