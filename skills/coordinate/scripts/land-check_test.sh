#!/usr/bin/env bash
# land-check_test.sh -- land-check.sh prints permit, deny, confirm, dirty,
# moved and unready for their fixtures, judging the live head against the
# unit's own verify capture, reading the worker's Review panel and the body,
# and narrowing the start's posture with a fresh read.
#
# The worker's round, as its report carried it (a message-path worker's
# result block, in this run's own log): none (no-evidence), seats sharing a
# Run or a Seat, too few seats, a failing seat, a line that isn't JSON (each
# unready with its reason), and a ready one under deny with coord/land.json's
# message and files. It lands with no table in the body, naming the source and
# the session the block names; the latest report carrying a round is read, a
# progress message's counts, and another worker's, a merged event's, a line
# outside a block, an unterminated block are not; an indented block is. A
# Review panel table in the body is never read: alone it is no-evidence, it
# neither outvotes nor spoils a round, and a round at an older head is stale
# whatever it says. The round the worker recorded in its session (found
# through its holding's leg): it lands with no table and is read before the
# report's; a failing, malformed or too-small one is unready; with no round,
# no bound child or a request this host doesn't hold, the report's round is
# read, and a table in the body is still no-evidence; a request or holdings
# read that fails is exit 2. The round's level: a code round (light,
# standard, full or none) still needs three seats; a document jury's round
# needs its jury's size (design 2, brief 1, PRD 3), lands only on documents
# of its kind (case-folded, added or modified, a regular file at the head),
# and is level-mismatch for a code path, another kind, a symlink, a rename, a
# mode change, a removal or a nested path; an unknown jury is
# malformed:level; a file list or listing that fails or can't settle a file
# is exit 2. Whose round it is: for a worker that took a second unit, whose
# holding still returns on the first unit's leg, the second unit's own round
# lands from its session or from any of the worker's reports, the reports read
# first, so an old round in the session doesn't hide a reported one; with none, or an
# outdated one, the land is refused, naming the other unit or as stale, even
# when the other unit's round is at the very head; a branch renamed since, a
# fork, a head repository GitHub doesn't name, a malformed unit and a session
# that can't be read (exit 2). A round from before rounds named their unit
# counts only when its session's result or issue, or its report's one pull
# request, says it is this one's. The reviewed head:
# fresh one main merge-in behind; stale for a file main didn't touch, a
# non-merge commit, a second parent not on main, more than ten merge-ins, a
# comparison at the 300-file limit; a failed read (exit 2). The body: failing
# PR-body checks, and a Part 1 the message builder refuses.
#
# Covers: each token; a head that moved before or during the re-read; the
# posture read fresh deciding both ways (a start deny is lifted by a permit
# now, a start permit is narrowed by a deny now); an unread posture that becomes
# permit only when posture_ask's latest evidence reads merge: permitted and a
# Reversals row from the human about the posture, dated at or after it, is in
# the record (Reversals prose alone never widens it); a missing,
# unverified or wrongly sealed verify capture (exit 2); a failed posture
# re-read; the repository found from the record's Holdings row. The
# milestone's Evidence for goal fit: on a roadmap/v2 or roadmap/v3 roadmap
# (a v3 one's `### Milestone 1:` found for a holding on `Feature 1` or
# `Milestone 1`, never `Feature 01`) read on the
# default branch, coord/land.json carries the holding's milestone tag and its
# numbered clauses (under permit and deny alike); a v1 roadmap and a pull
# request no holding names add nothing; a failed roadmap or default-branch
# read and a unit with no milestone leave the token as it was and say why in
# milestone_error. The record, its Reversals, holds and pauses, is read from
# the run's session, never from GitHub.
#
# A run that outlived its visit (shirabe#1263): one whose land visit a later
# entry into land overtook, or at whose own visit another run's verdict was
# captured while it ran, writes no coord/land.json, seals nothing and exits 2,
# naming the seqs; one at the latest visit, run by hand from surface after
# its visit's verdict was captured, writes and seals as before. The hand-over
# block: a detail that differs from the sealed verdict only in the posture
# word (permit, deny, confirm) gets the block worded for the sealed verdict;
# a detail for another pull request, one whose verdict isn't a posture word
# and one with no message are refused, each naming the re-run that recovers
# at surface.
#
# Who sat on the round's seats: a seat whose agent has no evidence in the
# round, one on another model than written, and, with a rule for the model, one
# on another model than the rule's, with only a label or not checked, are each
# unready; without a rule an unchecked seat lands and the detail lists it. The
# rule: the workspace's as found here, then a workspace's the round was recorded
# under, then the repository's on the base branch, then a repository's the round
# was recorded under. A round recorded without checks lands with a notice when
# there is no rule. With one, wherever it comes from, it is unready, with the
# command that records it again.
#
# A long record (shirabe#3587): the call is looked for among the entries written
# since a day before the pull request was opened, however many older ones there
# are, and in the full list when GitHub gives no time to go by.
#
# Runs offline on the gh-board and koto stand-ins in a localized plugin tree.
# Usage: bash skills/coordinate/scripts/land-check_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/land-check-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
. "$HERE/testdata/board/helpers.sh"
bt_setup
# The workspace the land step runs in is the test's own.
mkdir -p "$T/ws/.niwa" && printf '{}' > "$T/ws/.niwa/instance.json" && cd "$T/ws" || exit 1
LC="$PS/land-check.sh"
CL="$PS/coord-log.sh"
PERMIT="readable merge:permit close:permit teardown:permit release:permit"
N=0

# scenario <start-posture> <posture-now> [prview-state]: a fresh run at land,
# its pull request held by worker-f12 on the message path, whose report
# carried a passing three-seat round at the head; with NOROUND=1, a holding
# and no report.
scenario() {
    N=$((N + 1))
    S="coordinate-demo-20260926T10000${N}Z"
    bt_run "$S" "$1"
    bt_verified "$S" 12 "$H"
    bt_enter "$S" land
    printf '%s\n' "$2" > "$BT_STATE/posture"
    rm -f "$BT_STATE/posture.rc" "$BT_STATE/posture.json"
    bt_board complete-board
    bt_prview "${3:-CLEAN}"
    bt_record_body '[]'
    if [ "${NOROUND:-0}" = 1 ]; then bt_holdings "[#12](https://github.com/acme/widgets/pull/12)"
    else bt_reported_round "$S" worker-f12 "$(bt_round)"; fi
}
token() { bash "$LC" --session "$S" --repo acme/widgets "$@" 2>"$T/err" | sed 's/ sealed:.*//'; }

echo "== the five tokens =="
scenario "$PERMIT" "$PERMIT"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err")
eq "a permitted merge at the verified head is permit" "permit 12 $H" "${OUT% sealed:*}"
bash "$CL" check --session "$S" --state land --sealed "$OUT" && ok "the token is sealed to the latest entry into land" || bad "the token is sealed to the latest entry into land"
scenario "$PERMIT" "readable merge:deny close:permit teardown:permit release:permit"
eq "a denied merge is deny" "deny 12 $H" "$(token)"
scenario "$PERMIT" "readable merge:confirm close:permit teardown:permit release:permit"
eq "a merge behind a person's confirmation is confirm" "confirm 12 $H" "$(token)"
scenario "readable merge=permit close=permit teardown=permit release=permit" "readable merge=deny close=permit teardown=permit release=permit"
eq "the older = form between step and value is still read" "deny 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT" DIRTY
eq "a DIRTY merge state is dirty" "dirty 12" "$(token)"
scenario "$PERMIT" "$PERMIT"
jq -c --arg m "$MOVED" '.data.repository.pullRequest.headRefOid = $m | .data.repository.pullRequest.commits.nodes[0].commit.oid = $m' "$GH_BOARD_DIR/snapshot.out" > "$T/s" && mv "$T/s" "$GH_BOARD_DIR/snapshot.out"
jq -c --arg m "$MOVED" '.object.sha = $m' "$GH_BOARD_DIR/ref.out" > "$T/r" && mv "$T/r" "$GH_BOARD_DIR/ref.out"
eq "a head pushed since verify is moved" "moved 12 $H $MOVED" "$(token)"
scenario "$PERMIT" "$PERMIT"
jq -c --arg m "$MOVED" '.object.sha = $m' "$GH_BOARD_DIR/ref.out" > "$T/r" && mv "$T/r" "$GH_BOARD_DIR/ref.out"
eq "a push landing during the re-read is moved" "moved 12 $H $MOVED" "$(token)"
grep -q 'pr view' "$GH_BOARD_DIR/calls" && bad "a moved head reads nothing after the head" || ok "a moved head reads nothing after the head"

echo "== a reservation read while the grant lookup didn't run =="
CONFIRM_NOW="readable merge:confirm close:confirm teardown:confirm release:confirm"
landpl() { "$KOTO_BIN" context get "$S" coord/land.json | jq -r '.posture_lookup // "none"'; }
scenario "$PERMIT" "$CONFIRM_NOW"
echo '{"grant_check":{"lookup":"skipped","why":"CLAUDE_CODE_SESSION_ID is not set and KOTO_ANCHOR names no agent session"}}' > "$BT_STATE/posture.json"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err")
eq "a confirm read with the lookup skipped is still confirm" "confirm 12 $H" "${OUT% sealed:*}"
eq "  ... and coord/land.json says the lookup was skipped" skipped "$(landpl)"
bt_capture "$S" LAND "$OUT"
MOE=$(bash "$PS/merge-order-entry.sh" --session "$S" --repo acme/widgets 2>"$T/moe.err")
case "$MOE" in
    *"the merge is behind your confirmation; the coordinator's grant lookup was skipped, so this may not be a real reservation"*)
        ok "  ... and the hand-over block tells the person the lookup was skipped" ;;
    *) bad "  ... and the hand-over block tells the person the lookup was skipped" "$MOE $(cat "$T/moe.err")" ;;
esac
scenario "$PERMIT" "$CONFIRM_NOW"
echo '{"grant_check":{"lookup":"failed","why":"niwa authority check exited non-zero or ran past its bound"}}' > "$BT_STATE/posture.json"
rm -f "$BT_STATE/posture.calls"
token >/dev/null
eq "a confirm read with the lookup failed says it failed" failed "$(landpl)"
eq "  ... and the read goes on the authority entries as unreadable, with no second read" "unreadable|1" \
    "$("$KOTO_BIN" context get "$S" record/authority.jsonl 2>/dev/null | jq -r .kind)|$(wc -l < "$BT_STATE/posture.calls" | tr -d ' ')"
scenario "$PERMIT" "$CONFIRM_NOW"
echo '{"grant_check":{"lookup":"skipped","why":"no niwa on PATH or in NIWA_BIN","niwa":"absent"}}' > "$BT_STATE/posture.json"
token >/dev/null
eq "with niwa absent there is no lookup to report" none "$(landpl)"
scenario "$PERMIT" "$CONFIRM_NOW"
echo '{"grant_check":{"lookup":"answered","state":"not-dispatched"}}' > "$BT_STATE/posture.json"
token >/dev/null
eq "an answered lookup adds nothing" none "$(landpl)"
scenario "$PERMIT" "$PERMIT"
echo '{"grant_check":{"lookup":"skipped","why":"CLAUDE_CODE_SESSION_ID is not set and KOTO_ANCHOR names no agent session"}}' > "$BT_STATE/posture.json"
token >/dev/null
eq "a permitted merge says nothing about the lookup" none "$(landpl)"

echo "== the hand-over names what held the merge =="
# The posture here is the real posture-read.sh, reading a niwa double for a
# session bound with merge-pr, close-issue and cut-release at level
# autonomous; its token and detail stand in for the land step's fresh read.
GW="$T/gate-ws"; GI="$GW/inst"
mkdir -p "$GW/.niwa" "$GI/.niwa" "$GI/.claude" "$T/niwa-double"
: > "$GW/.niwa/workspace.toml"; printf '{}' > "$GI/.niwa/instance.json"
cat > "$T/niwa-double/niwa" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$T/niwa-double/calls"
cat "$T/niwa-double/answer.json"
EOF
chmod +x "$T/niwa-double/niwa"
niwa_answer() { # niwa_answer <jq patch>: the bound answer with the patch applied
    jq -nc '{schema: "niwa.authority.check/v1", state: "bound", binding: "mapping", dispatch_id: "dispatch-under-test",
             grant: [("merge-pr", "close-issue", "cut-release") | {authority: ., sources: ["dispatch"]}],
             level: "autonomous", points: [("merge-pr", "close-issue", "cut-release") | {point: ., decider: "session", author_exclusion: "off"}]}' \
        | jq -c "$1" > "$T/niwa-double/answer.json"
}
# real_read: the real reader's token and detail, as the land step's read.
real_read() {
    CLAUDE_CODE_SESSION_ID=session-under-test PATH="$T/niwa-double:$PATH" bash "$HERE/posture-read.sh" \
        --instance-root "$GI" --workspace-root "$GW" --no-seal --detail "$BT_STATE/posture.json" > "$BT_STATE/posture" 2>"$T/pr.err"
}
moe() { bash "$PS/merge-order-entry.sh" --session "$S" --repo acme/widgets 2>"$T/moe.err" | head -1; }
PR12="**[#12](https://github.com/acme/widgets/pull/12)**"

scenario "$PERMIT" "$PERMIT"
niwa_answer '(.points[] | select(.point == "merge-pr")) |= (.refused = true | .decider = "person" | .author_exclusion = "on" | .source = "pr-merge is mapped to deny"
    | .operations = [{operation: "pr-merge", refused: true, source: "[gate.operations] pr-merge", reason: "pr-merge is mapped to deny"}])'
rm -f "$T/niwa-double/calls"
real_read
eq "the real read of a refused pr-merge prints merge:deny" "readable merge:deny close:permit teardown:confirm release:permit" "$(cat "$BT_STATE/posture")"
: > "$GH_BOARD_DIR/calls"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err")
eq "  ... and the land check prints deny" "deny 12 $H" "${OUT% sealed:*}"
eq "  ... with the read's why and source in coord/land.json" \
    "gate-table|gate table denies pr-merge: [gate.operations] pr-merge, pr-merge is mapped to deny" \
    "$("$KOTO_BIN" context get "$S" coord/land.json | jq -r '.posture | "\(.source)|\(.why)"')"
bt_capture "$S" LAND "$OUT"
eq "  ... and the hand-over block names the gate table and its entry" \
    "$PR12, ready; held by the gate table: gate table denies pr-merge: [gate.operations] pr-merge, pr-merge is mapped to deny" "$(moe)"
grep -q 'pr merge' "$GH_BOARD_DIR/calls" && bad "  ... with no gh pr merge call" "$(grep 'pr merge' "$GH_BOARD_DIR/calls")" \
    || ok "  ... with no gh pr merge call"
eq "  ... and one niwa authority check for the read" 1 "$(wc -l < "$T/niwa-double/calls" | tr -d ' ')"

scenario "$PERMIT" "$PERMIT"
niwa_answer '.grant = [{authority: "close-issue", sources: ["dispatch"]}]'
real_read
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err")
bt_capture "$S" LAND "$OUT"
eq "a merge the grant doesn't hold names what the grant holds and needs merge-pr" \
    "$PR12, ready; held by the grant: the grant holds close-issue; needs merge-pr" "$(moe)"

scenario "$PERMIT" "$PERMIT"
niwa_answer '.'
printf '{"permissions":{"deny":["Bash(gh pr merge:*)"]}}' > "$GI/.claude/settings.json"
real_read
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err")
bt_capture "$S" LAND "$OUT"
eq "a merge a deny rule holds names the rule" \
    "$PR12, ready; held by a workspace rule: deny Bash(gh pr merge:*)" "$(moe)"
rm -f "$GI/.claude/settings.json"

scenario "$PERMIT" "readable merge:deny close:permit teardown:permit release:permit"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err")
bt_capture "$S" LAND "$OUT"
eq "a detail with no merge step keeps the plain wording" "$PR12, ready; the workspace reserves the merge for you" "$(moe)"

echo "== the fresh read decides =="
scenario "readable merge:deny close:permit teardown:permit release:permit" "$PERMIT"
eq "a start deny is lifted by a permit now (a grant added since)" "permit 12 $H" "$(token)"
scenario "$PERMIT" "readable merge:deny close:permit teardown:permit release:permit"
eq "a start permit is narrowed by a deny now (a grant withdrawn since)" "deny 12 $H" "$(token)"
scenario "readable merge:confirm close:permit teardown:permit release:permit" "unread merge:unread close:permit teardown:permit release:permit"
eq "a start confirm stays confirm when the re-read is unread" "confirm 12 $H" "$(token)"
scenario "$PERMIT" "unread merge:unread close:unread teardown:unread release:unread"
eq "a start permit with an unreadable posture now is confirm" "confirm 12 $H" "$(token)"

echo "== an unread posture and the human's answer =="
# The answer is posture_ask's evidence (merge: permitted), never Reversals prose;
# the row on GitHub is the proof it was recorded, dated at or after it.
UNREAD="unread merge:unread close:unread teardown:unread release:unread"
ASKED=2026-09-26T12:20:07.000Z
HUMAN='{"date":"2026-09-26T12:30Z","reversed":"posture unreadable","now":"the coordinator holds merge","reason":"asked once at start","from":"the human"}'
answer() { # answer <merge> [timestamp]: posture_ask's evidence
    bt_evidence "$S" posture_ask "$(jq -nc --arg m "$1" '{merge: $m, close: "reserved", teardown: "reserved"}')" "${2:-$ASKED}"
}
row() { printf '%s' "$HUMAN" | jq -c "$1"; }
scenario "$UNREAD" "$UNREAD"; answer permitted
bt_record_body "[$HUMAN]"
eq "a permitted answer with the human's row in the record makes an unread merge permit" "permit 12 $H" "$(token)"
grep -q 'issues/' "$GH_BOARD_DIR/calls" && bad "the row is read from the session, never GitHub" "$(cat "$GH_BOARD_DIR/calls")" || ok "the row is read from the session, never GitHub"
scenario "$UNREAD" "$UNREAD"; answer permitted
bt_record_body "[$(row '.date = "2026-09-26T12:20Z"')]"
eq "a row dated in the answer's minute counts" "permit 12 $H" "$(token)"
scenario "$UNREAD" "$UNREAD"; answer permitted
eq "a permitted answer without the row in the record is confirm" "confirm 12 $H" "$(token)"
scenario "$UNREAD" "$UNREAD"; answer permitted
bt_record_body "[$(row '.date = "2026-09-26T12:19Z"')]"
eq "a row dated before the answer doesn't count" "confirm 12 $H" "$(token)"
scenario "$UNREAD" "$UNREAD"; answer permitted
bt_record_body "[$(row '.from = "coordinator"')]"
eq "a row not from the human doesn't count" "confirm 12 $H" "$(token)"
scenario "$UNREAD" "$UNREAD"; answer permitted
bt_record_body "[$(row '.reversed = "merge step" | .now = "the coordinator holds merge"')]"
eq "a row that doesn't mention the posture doesn't count" "confirm 12 $H" "$(token)"
scenario "$UNREAD" "$UNREAD"; answer reserved
bt_record_body "[$HUMAN]"
eq "a reserved answer is confirm, whatever the row says" "confirm 12 $H" "$(token)"
scenario "$UNREAD" "$UNREAD"; answer permitted 2026-09-26T12:10:00.000Z; answer reserved
bt_record_body "[$HUMAN]"
eq "the latest answer is the one that counts" "confirm 12 $H" "$(token)"
scenario "$UNREAD" "$UNREAD"
bt_record_body "[$HUMAN]"
eq "a row with no answer in the log is confirm" "confirm 12 $H" "$(token)"
for NOWTEXT in "merge reserved; close held; teardown held" "the human holds the merge" \
    "the human holds merges, the coordinator holds close and teardown"; do
    scenario "$UNREAD" "$UNREAD"
    bt_record_body "[$(printf '%s' "$HUMAN" | jq -c --arg n "$NOWTEXT" '.now = $n')]"
    eq "no answer in the log, row [$NOWTEXT]: confirm" "confirm 12 $H" "$(token)"
done
scenario "$UNREAD" "unread merge:deny close:unread teardown:unread release:unread"; answer permitted
bt_record_body "[$HUMAN]"
eq "a deny now beats the human's earlier answer" "deny 12 $H" "$(token)"
scenario "$PERMIT" "$UNREAD"; answer permitted
bt_record_body "[$HUMAN]"
eq "the answer counts only when the start read was unread" "confirm 12 $H" "$(token)"
scenario "$UNREAD" "$UNREAD"; answer permitted
bt_record_body "[$HUMAN]"
# The holds and the posture's Reversals row come from the check's one read
# (shirabe#1315), so no later read can fail on its own: a failed read
# fails the check.
echo 0 > "$KOTO_BOARD_DIR/get-count"; echo 0 > "$KOTO_BOARD_DIR/get-fail-after"
bash "$LC" --session "$S" --repo acme/widgets > "$T/out" 2> "$T/err"
eq "a failed record read exits 2, with no verdict" "2||1" "$?|$(cat "$T/out")|$(grep -c "the record couldn't be read for its pauses and holds" "$T/err")"
rm -f "$KOTO_BOARD_DIR/get-fail-after" "$KOTO_BOARD_DIR/get-count"

echo "== the verify capture =="
N=$((N + 1)); S="coordinate-demo-20260926T10010${N}Z"
bt_run "$S" "$PERMIT"; bt_enter "$S" land
bash "$LC" --session "$S" --repo acme/widgets >/dev/null 2>&1; eq "no verify capture: exit 2" 2 $?
N=$((N + 1)); S="coordinate-demo-20260926T10010${N}Z"
bt_run "$S" "$PERMIT"; bt_enter "$S" verify_board; bt_sealed "$S" verify_board VERIFIED "unverified 12 none"; bt_enter "$S" land
bash "$LC" --session "$S" --repo acme/widgets >/dev/null 2>&1; eq "an unverified capture: exit 2" 2 $?
N=$((N + 1)); S="coordinate-demo-20260926T10010${N}Z"
bt_run "$S" "$PERMIT"; bt_enter "$S" verify_board; bt_sealed "$S" verify "VERIFIED" "verified 12 $H"; bt_enter "$S" land
bash "$LC" --session "$S" --repo acme/widgets >/dev/null 2>&1; eq "a capture sealed at another state: exit 2" 2 $?
N=$((N + 1)); S="coordinate-demo-20260926T10010${N}Z"
bt_run "$S" "$PERMIT"; bt_enter "$S" verify_board; bt_capture "$S" VERIFIED "verified 12 $H"; bt_enter "$S" land
bash "$LC" --session "$S" --repo acme/widgets >/dev/null 2>&1; eq "an unsealed capture: exit 2" 2 $?
scenario "$PERMIT" "$PERMIT"
bt_enter "$S" verify_board
bt_sealed "$S" verify_board VERIFIED "verified 13 $MOVED"
bt_enter "$S" land
eq "--pr picks the unit's own capture from an earlier visit" "permit 12 $H" "$(token --pr 12)"

echo "== the worker's review round =="
# reason: the unready reason land-check.sh gave on stderr.
reason() { sed -n 's/^land-check: unready: //p' "$T/err" | head -1; }
evsrc() { "$KOTO_BIN" context get "$S" coord/land.json | jq -r '.evidence.source // ""'; }
# reported <round-json>: worker-f12's later report, carrying <round-json>.
reported() { bt_report "$S" worker-f12 "$1"; }
NOROUND=1 scenario "$PERMIT" "$PERMIT"
eq "a holding with no round anywhere is unready" "unready 12 $H" "$(token)"
eq "  ... for no-evidence" no-evidence "$(reason)"
eq "  ... and coord/land.json says nothing was read" none "$(evsrc)"
scenario "$PERMIT" "$PERMIT"
reported "$(bt_round | jq -c '.seats[1].run = "agent-r1"')"
eq "two seats sharing a Run are unready" "unready 12 $H" "$(token)"
eq "  ... for malformed:run-repeated" malformed:run-repeated "$(reason)"
scenario "$PERMIT" "$PERMIT"
reported "$(bt_round | jq -c '.seats[1].seat = "Architect"')"
eq "two seats naming one Seat are unready (malformed:seat-repeated)" malformed:seat-repeated "$(token >/dev/null; reason)"
scenario "$PERMIT" "$PERMIT"
reported "$(bt_round | jq -c '.seats |= .[0:2]')"
eq "two seats are too few" too-few-seats "$(token >/dev/null; reason)"
scenario "$PERMIT" "$PERMIT"
reported "$(bt_round "$H" fail)"
eq "a failing seat is not unanimous" "unready 12 $H" "$(token)"
eq "  ... for not-unanimous" not-unanimous "$(reason)"
scenario "$PERMIT" "$PERMIT"
reported 'not json'
eq "a round line that isn't JSON is unready (malformed:shape)" malformed:shape "$(token >/dev/null; reason)"
scenario "$PERMIT" "readable merge:deny close:permit teardown:permit release:permit"
eq "a ready pull request under a denied merge is deny" "deny 12 $H" "$(token)"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>/dev/null)
bash "$CL" check --session "$S" --state land --sealed "$OUT" >/dev/null 2>&1 \
    && eq "  ... and coord/land.json carries the message, equal to the title and Part 1" \
        "$(printf 'feat(land): read the round\n\nReads the worker'"'"'s review round in the land step.')" \
        "$("$KOTO_BIN" context get "$S" coord/land.json | jq -r .message)" \
    || bad "  ... the sealed deny token checks"
eq "  ... and the changed files" '["skills/x.sh"]' "$("$KOTO_BIN" context get "$S" coord/land.json | jq -c .files)"

echo "== the round's level: code rounds keep three seats =="
# leveled <level|""> <seats>: a passing round of the first <seats> seats at
# the head, with that level (none for "").
leveled() { bt_round | jq -c --arg l "$1" --argjson n "$2" '.seats |= .[0:$n] | if $l == "" then . else .level = $l end'; }
evlevel() { "$KOTO_BIN" context get "$S" coord/land.json | jq -r '.evidence.level // ""'; }
for c in light:1 standard:2 full:2 :2; do
    scenario "$PERMIT" "$PERMIT"
    reported "$(leveled "${c%:*}" "${c#*:}")"
    eq "a ${c#*:}-seat round at level [${c%:*}] is unready" "unready 12 $H" "$(token)"
    eq "  ... for too-few-seats" too-few-seats "$(reason)"
done
scenario "$PERMIT" "$PERMIT"
reported "$(leveled light 3)"
eq "a three-seat all-pass light round gets past step 4" "permit 12 $H" "$(token)"
eq "  ... and coord/land.json's evidence carries its level" light "$(evlevel)"

echo "== the round's level: document juries =="
# prfiles <path:status>...: pull request #12's file list, as the REST read
# returns it.
prfiles() {
    printf '%s\n' "$@" | jq -Rsc '[split("\n")[] | select(. != "") | split(":")
        | {filename: .[0], status: .[1], additions: 1, deletions: 0}]' > "$GH_BOARD_DIR/files.out"
}
# listing <dir> <path:type>...: the head's listing of <dir>.
listing() {
    local d=$1
    shift
    printf '%s\n' "$@" | jq -Rsc '[split("\n")[] | select(. != "") | split(":")
        | {name: (.[0] | split("/") | last), path: .[0], type: .[1]}]' \
        > "$GH_BOARD_DIR/contents-$H-$(printf '%s' "$d" | sed 's#/#__#g').out"
}
# jury <level> <seats>: a fresh run whose worker reported a passing jury round.
jury() { scenario "$PERMIT" "$PERMIT"; reported "$(leveled "$1" "$2")"; }
jury jury:design 2
prfiles docs/designs/DESIGN-foo.md:modified
listing docs/designs docs/designs/DESIGN-bar.md:file docs/designs/DESIGN-foo.md:file
eq "a two-seat jury:design round on a design document reaches freshness and lands" "permit 12 $H" "$(token)"
eq "  ... matching DESIGN-foo.md case-folded, with freshness checked" fresh "$("$KOTO_BIN" context get "$S" coord/land.json | jq -r .freshness)"
eq "  ... and coord/land.json's evidence carries jury:design" jury:design "$(evlevel)"
jury jury:brief 1
prfiles docs/briefs/BRIEF-foo.md:added
listing docs/briefs docs/briefs/BRIEF-foo.md:file
eq "a one-seat jury:brief round on a new brief passes step 4" "permit 12 $H" "$(token)"
jury jury:prd 3
prfiles docs/prds/PRD-foo.md:modified
listing docs/prds docs/prds/PRD-foo.md:file
eq "a three-seat jury:prd round on a PRD passes step 4" "permit 12 $H" "$(token)"
jury jury:prd 2
prfiles docs/prds/PRD-foo.md:modified
eq "a two-seat jury:prd round is too-few-seats" too-few-seats "$(token >/dev/null; reason)"
jury jury:design 1
prfiles docs/designs/DESIGN-foo.md:modified
eq "a one-seat jury:design round is too-few-seats" too-few-seats "$(token >/dev/null; reason)"
jury jury:plan 2
prfiles docs/plans/PLAN-foo.md:modified
eq "a two-seat jury the table doesn't name (jury:plan) is unready" "unready 12 $H" "$(token)"
eq "  ... for malformed:level, before any seat count" malformed:level "$(reason)"

echo "== the round's level: level-mismatch =="
# mismatch <label> <level> <seats> <listing-dir|-> <listing-entry> <path:status>...
mismatch() {
    local label=$1 lv=$2 n=$3 d=$4 e=$5
    shift 5
    jury "$lv" "$n"
    prfiles "$@"
    [ "$d" = - ] || listing "$d" "$e"
    eq "$label is unready" "unready 12 $H" "$(token)"
    eq "  ... for level-mismatch" level-mismatch "$(reason)"
}
mismatch "a jury:design round that also changes scripts/foo.sh" jury:design 2 docs/designs docs/designs/DESIGN-foo.md:file \
    docs/designs/DESIGN-foo.md:modified scripts/foo.sh:modified
eq "  ... naming the file in coord/land.json" "scripts/foo.sh (modified)" "$("$KOTO_BIN" context get "$S" coord/land.json | jq -r .level_mismatch)"
mismatch "a jury:brief round changing a design document" jury:brief 1 - - docs/designs/DESIGN-foo.md:modified
mismatch "a jury:brief round whose BRIEF-foo.md is a symlink (mode 120000)" jury:brief 1 docs/briefs docs/briefs/BRIEF-foo.md:symlink \
    docs/briefs/BRIEF-foo.md:added
mismatch "a jury:design round renaming DESIGN-a.md to DESIGN-b.md" jury:design 2 - - docs/designs/DESIGN-b.md:renamed
mismatch "a jury:design round whose design document only changes mode" jury:design 2 - - docs/designs/DESIGN-foo.md:changed
mismatch "a jury:design round removing a design document" jury:design 2 - - docs/designs/DESIGN-foo.md:removed
mismatch "a jury:design round on a design one directory down" jury:design 2 - - docs/designs/current/DESIGN-foo.md:modified

echo "== the round's level: reads that can't settle the documents =="
# lcexit: land-check's exit status, its token discarded.
lcexit() { bash "$LC" --session "$S" --repo acme/widgets >/dev/null 2>"$T/err"; echo $?; }
jury jury:design 2
prfiles docs/designs/DESIGN-foo.md:modified
echo 'HTTP 502: Bad Gateway' > "$GH_BOARD_DIR/files.err"; echo 1 > "$GH_BOARD_DIR/files.rc"
eq "a file list read that fails exits 2" 2 "$(lcexit)"
rm -f "$GH_BOARD_DIR/files.err" "$GH_BOARD_DIR/files.rc"
jury jury:design 2
prfiles docs/designs/DESIGN-foo.md:modified
echo 'HTTP 502: Bad Gateway' > "$GH_BOARD_DIR/contents-$H-docs__designs.err"; echo 1 > "$GH_BOARD_DIR/contents-$H-docs__designs.rc"
eq "a directory listing that fails exits 2" 2 "$(lcexit)"
rm -f "$GH_BOARD_DIR/contents-$H-docs__designs.err" "$GH_BOARD_DIR/contents-$H-docs__designs.rc"
jury jury:design 2
prfiles docs/designs/DESIGN-foo.md:modified
listing docs/designs docs/designs/DESIGN-bar.md:file
eq "a listing that doesn't hold the file exits 2" 2 "$(lcexit)"
jury jury:design 2
prfiles docs/designs/DESIGN-foo.md:modified
echo '{"message":"not a list"}' > "$GH_BOARD_DIR/files.out"
eq "a file list that isn't a list exits 2" 2 "$(lcexit)"

echo "== the round a message-path worker's report carried =="
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_reported_round "$S" worker-f12 "$(bt_round)"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err")
eq "A coordinated worker that reports by message, whose run session can't be read from the coordinator's machine, lands with no \`## Review panel\` table in its body." \
    "permit 12 $H" "${OUT% sealed:*}"
eq "  ... and coord/land.json says the report was read" report "$(evsrc)"
eq "  ... naming the session the result block names" issue_12 "$("$KOTO_BIN" context get "$S" coord/land.json | jq -r .evidence.session)"
# koto captures the action's sealed token as LAND; the stand-in log needs it
# written by hand.
bt_capture "$S" LAND "$OUT"
MOE=$(bash "$PS/merge-order-entry.sh" --session "$S" --repo acme/widgets 2>"$T/moe.err")
case "$MOE" in
    *"- Review: 3 of 3 seats pass (architect, maintainer, pragmatic) at $H, carried in the worker's report from its run session issue_12"*)
        ok "  ... and the hand-over block says the round came in the worker's report" ;;
    *) bad "  ... and the hand-over block says the round came in the worker's report" "$MOE $(cat "$T/moe.err")" ;;
esac
scenario "$PERMIT" "$PERMIT"
reported "$(bt_round "$H" fail)"
reported ""
eq "the latest report that carries a round is the one read" not-unanimous "$(token >/dev/null; reason)"
scenario "$PERMIT" "$PERMIT"
bt_report "$S" worker-f12 "$(bt_round "$H" fail)" progress
eq "a progress message's round counts like a report's" not-unanimous "$(token >/dev/null; reason)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_report "$S" worker-other "$(bt_round)"
eq "a round another worker's report carried is not this pull request's" no-evidence "$(token >/dev/null; reason)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_evidence "$S" wait "$(jq -nc --arg r "$(bt_result "$(bt_round)")" '{event: "merged", unit: "worker-f12", report: $r}')"
eq "a round in an event that isn't a report or progress isn't read" no-evidence "$(token >/dev/null; reason)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_evidence "$S" wait "$(jq -nc --arg r "Ready. review_round=$(bt_round)" '{event: "report", unit: "worker-f12", report: $r}')"
eq "a round line outside a result block isn't read" no-evidence "$(token >/dev/null; reason)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_evidence "$S" wait "$(jq -nc --arg r "$(bt_result "$(bt_round)" | sed '/END RESULT/d')" '{event: "report", unit: "worker-f12", report: $r}')"
eq "a result block that never ends isn't read" no-evidence "$(token >/dev/null; reason)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_evidence "$S" wait "$(jq -nc --arg r "$(bt_result "$(bt_round)" | sed 's/^/    /')" '{event: "report", unit: "worker-f12", report: $r}')"
eq "a result block pasted indented is read" "permit 12 $H" "$(token)"

echo "== a Review panel table in the body is not a round =="
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_table_body > "$T/body"; bt_prview CLEAN "$T/body"
eq "a well-formed table in the body, with no round in any session or report, is unready" "unready 12 $H" "$(token)"
eq "  ... for no-evidence" no-evidence "$(reason)"
scenario "$PERMIT" "$PERMIT"
reported "$(bt_round "$H" fail)"
bt_table_body > "$T/body"; bt_prview CLEAN "$T/body"
eq "a passing table doesn't outvote a failing round" not-unanimous "$(token >/dev/null; reason)"
scenario "$PERMIT" "$PERMIT"
bt_table_body "$H" fail > "$T/body"; bt_prview CLEAN "$T/body"
eq "a failing table doesn't spoil a passing round" "permit 12 $H" "$(token)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_table_body > "$T/body"; bt_prview CLEAN "$T/body"
bt_reported_round "$S" worker-f12 "$(bt_round 2222222222222222222222222222222222222222)"
jq -nc '{parents: [{sha: "2222222222222222222222222222222222222222"}]}' > "$GH_BOARD_DIR/commit-$H.out"
eq "a round at an older head is stale, whatever table the body carries at the head" stale:not-a-merge "$(token >/dev/null; reason)"
rm -f "$GH_BOARD_DIR/commit-$H.out"

echo "== the round recorded in the worker's session =="
REQ=req-land-check-round
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_leg_round "$REQ" work-on issue_12 "$(bt_round)"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err")
eq "a round in the worker's session lands with no table in the body" "permit 12 $H" "${OUT% sealed:*}"
eq "  ... and coord/land.json says the session was read" session "$(evsrc)"
eq "  ... naming the worker's session" issue_12 "$("$KOTO_BIN" context get "$S" coord/land.json | jq -r .evidence.session)"
bt_capture "$S" LAND "$OUT"
MOE=$(bash "$PS/merge-order-entry.sh" --session "$S" --repo acme/widgets 2>"$T/moe.err")
case "$MOE" in
    *"- Review: 3 of 3 seats pass (architect, maintainer, pragmatic) at $H, recorded in the worker's run session issue_12"*)
        ok "  ... and the hand-over block says the round is in the worker's session" ;;
    *) bad "  ... and the hand-over block says the round is in the worker's session" "$MOE $(cat "$T/moe.err")" ;;
esac
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_leg_round "$REQ" work-on issue_12 "$(bt_round)"
bt_report "$S" w "$(bt_round "$H" fail)"
eq "the session's round is read before the one the report carried" "permit 12 $H" "$(token)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_leg_round "$REQ" work-on issue_12 "$(bt_round "$H" fail)"
eq "a failing seat in the session's round is not unanimous" not-unanimous "$(token >/dev/null; reason)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_leg_round "$REQ" work-on issue_12 "$(bt_round | jq -c '.seats[1].run = "agent-r1"')"
eq "a malformed session round is unready" malformed:run-repeated "$(token >/dev/null; reason)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_leg_round "$REQ" work-on issue_12 "$(bt_round | jq -c '.seats |= .[0:2]')"
eq "two seats in the session's round are too few" too-few-seats "$(token >/dev/null; reason)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_leg_round "$REQ" work-on issue_12
bt_table_body > "$T/body"; bt_prview CLEAN "$T/body"
eq "a bound session with no round and a table in the body: no-evidence" no-evidence "$(token >/dev/null; reason)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_leg_round "$REQ" work-on issue_12
bt_report "$S" w "$(bt_round)"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err")
eq "a bound session with no round: the round the worker's report carried" "permit 12 $H" "${OUT% sealed:*}"
eq "  ... and coord/land.json says the report was read" report "$(evsrc)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_leg_round "$REQ" work-on issue_12 "$(bt_round)"
jq -c '.legs["work-on"].bound_child = null' "$KOTO_BOARD_DIR/requests/$REQ.json" > "$T/q" && mv "$T/q" "$KOTO_BOARD_DIR/requests/$REQ.json"
bt_table_body > "$T/body"; bt_prview CLEAN "$T/body"
eq "a leg nobody is bound to yet, a table in the body: no-evidence" no-evidence "$(token >/dev/null; reason)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_leg_round "$REQ" work-on issue_12 "$(bt_round)"
touch "$KOTO_BOARD_DIR/requests/$REQ.gone"
bt_table_body > "$T/body"; bt_prview CLEAN "$T/body"
eq "a request this host's store doesn't hold, a table in the body: no-evidence" no-evidence "$(token >/dev/null; reason)"
bt_report "$S" w "$(bt_round)"
eq "  ... and with the round the worker's report carried: permit" "permit 12 $H" "$(token)"
eq "  ... read from the report" report "$(evsrc)"
rm -f "$KOTO_BOARD_DIR/requests/$REQ.gone"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_leg_round "$REQ" work-on issue_12 "$(bt_round)"
touch "$KOTO_BOARD_DIR/requests/$REQ.fail"
bash "$LC" --session "$S" --repo acme/widgets --no-seal >/dev/null 2>&1
eq "a request read that fails: exit 2, never another source" 2 $?
rm -f "$KOTO_BOARD_DIR/requests/$REQ.fail"
scenario "$PERMIT" "$PERMIT"
echo 2 > "$BT_STATE/holding.rc"
bash "$LC" --session "$S" --repo acme/widgets --no-seal >/dev/null 2>&1
eq "holdings that can't be read: exit 2" 2 $?
rm -f "$BT_STATE/holding.rc"

echo "== a worker re-briefed off its leg onto the message path =="
# rebriefed_case <topic-of-key> [round-json]: the holding returns by message
# (dispatch-worker.sh --rebrief moved it), the run's key for the leg it left
# names worker w, the child koto bound to it and `rebriefed`, and that child
# holds the round when one is given; no report carries a round.
rebriefed_case() {
    NOROUND=1 scenario "$PERMIT" "$PERMIT"
    jq -nc '[{worker: "w", pull_request: "[#12](https://github.com/acme/widgets/pull/12)", repo: "acme/widgets", return_path: "message"}]' > "$BT_STATE/holdings"
    jq -nc --arg t "$1" '{request: "req-left", leg: "work-on", topic: $t, state: "taken", templates: ["work-on.md"], inputs: {},
        child: "issue_12", rebriefed: "2026-09-26T10:00:00Z"}' > "$T/key"
    "$KOTO_BIN" context add "$S" legs/req-left/work-on --from-file "$T/key"
    mkdir -p "$KOTO_BOARD_DIR/sessions/issue_12/ctx"
    rm -f "$KOTO_BOARD_DIR/sessions/issue_12/ctx/review_round.json"
    [ $# -lt 2 ] || printf '%s\n' "$2" > "$KOTO_BOARD_DIR/sessions/issue_12/ctx/review_round.json"
}
rebriefed_case w "$(bt_round)"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err")
eq "a round in the session the re-briefed worker's leg was bound to lands with no report block" "permit 12 $H" "${OUT% sealed:*}"
eq "  ... and coord/land.json says the session was read" session "$(evsrc)"
eq "  ... naming the worker's session" issue_12 "$("$KOTO_BIN" context get "$S" coord/land.json | jq -r .evidence.session)"
rebriefed_case w "$(bt_round "$H" fail)"
eq "a failing seat in that session's round is not unanimous" not-unanimous "$(token >/dev/null; reason)"
rebriefed_case w
bt_report "$S" w "$(bt_round)"
eq "no round in that session: the round the worker's report carried" "permit 12 $H" "$(token)"
eq "  ... read from the report" report "$(evsrc)"
rebriefed_case someone-else "$(bt_round)"
eq "a stamped key of another worker is not this worker's evidence" no-evidence "$(token >/dev/null; reason)"
# The holding's Dispatched date: the re-brief's own day keeps the stamp; a
# later dispatch makes it stale.
dispatched_on() {
    jq -c --arg d "$1" '.[0].dispatched = $d' "$BT_STATE/holdings" > "$T/h" && mv "$T/h" "$BT_STATE/holdings"
}
rebriefed_case w "$(bt_round)"
dispatched_on 2026-09-26
eq "a stamp dated the holding's dispatch day is read" "permit 12 $H" "$(token)"
rebriefed_case w "$(bt_round)"
dispatched_on 2026-09-27
eq "a stamp older than the holding's dispatch is stale: no-evidence" no-evidence "$(token >/dev/null; reason)"
# Dispatched again the same day, the dates can't tell: the ids the key and the
# holding keep of their workers can. Dispatch ids are compared when both have
# one, else session ids; with no id on both sides the stamp stays in effect.
# workers <key-ids> <holding-identity>: both as JSON objects.
workers() {
    rebriefed_case w "$(bt_round)"
    dispatched_on 2026-09-26
    jq -c --argjson i "$1" '. + $i' "$T/key" > "$T/key3"
    "$KOTO_BIN" context add "$S" legs/req-left/work-on --from-file "$T/key3"
    jq -c --argjson i "$2" '.[0].identity = $i' "$BT_STATE/holdings" > "$T/h" && mv "$T/h" "$BT_STATE/holdings"
}
workers '{"harness_id": "aaaa1111", "dispatch_id": "d-1"}' '{"session_id": "bbbb2222", "dispatch_id": "d-2"}'
eq "a same-day stamp of another worker is stale: no-evidence" no-evidence "$(token >/dev/null; reason)"
workers '{"harness_id": "aaaa1111"}' '{"session_id": "bbbb2222", "dispatch_id": "d-2"}'
eq "  ... told by the session ids when the key has no dispatch id" no-evidence "$(token >/dev/null; reason)"
workers '{"harness_id": "aaaa1111", "dispatch_id": "d-1"}' '{"session_id": "aaaa1111", "dispatch_id": "d-2"}'
eq "  ... told by the dispatch ids when the session ids agree" no-evidence "$(token >/dev/null; reason)"
workers '{"harness_id": "aaaa1111", "dispatch_id": "d-1"}' '{"dispatch_id": "d-2"}'
eq "  ... told by the dispatch ids when the holding has no session id" no-evidence "$(token >/dev/null; reason)"
workers '{"harness_id": "aaaa1111", "dispatch_id": "d-1"}' '{"session_id": "bbbb2222", "dispatch_id": "d-1"}'
eq "a same-day stamp with the holding's dispatch id is read, whatever the session ids" "permit 12 $H" "$(token)"
workers '{"harness_id": "aaaa1111", "dispatch_id": "d-1"}' '{"session_id": "aaaa1111", "dispatch_id": "d-1"}'
eq "a same-day stamp of the holding's own worker is read" "permit 12 $H" "$(token)"
workers '{"harness_id": "aaaa1111"}' '{"dispatch_id": "d-2"}'
eq "a same-day stamp with no id on both sides is read" "permit 12 $H" "$(token)"
# other_leg <opened>: another leg key of worker w, opened at that time and
# never stamped.
other_leg() {
    jq -nc --arg o "$1" '{request: "req-later", leg: "work-on", topic: "w", state: "replaced", templates: ["work-on.md"], inputs: {},
        opened: $o}' > "$T/key2"
    "$KOTO_BIN" context add "$S" legs/req-later/work-on --from-file "$T/key2"
}
rebriefed_case w "$(bt_round)"
other_leg 2026-09-26T09:00:00Z
eq "a leg of the topic opened before the stamp leaves it in effect" "permit 12 $H" "$(token)"
rebriefed_case w "$(bt_round)"
other_leg 2026-09-26T11:00:00Z
eq "a leg of the topic opened after the stamp supersedes it: no-evidence" no-evidence "$(token >/dev/null; reason)"
bt_report "$S" w "$(bt_round)"
eq "  ... and the worker's report is read instead" report "$(token >/dev/null; evsrc)"

# The old legs of a long run cost no koto call of their own (shirabe#3257).
# calls_with <count>: the calls one check makes with that many other workers'
# legs in the record.
calls_with() {
    local i=0
    rebriefed_case w "$(bt_round)"
    while [ "$i" -lt "$1" ]; do
        i=$((i + 1))
        jq -c --arg n "$i" '.request = "req-old\($n)" | .topic = "other-\($n)"' "$T/key" > "$T/key4"
        "$KOTO_BIN" context add "$S" "legs/req-old$i/work-on" --from-file "$T/key4"
    done
    : > "$KOTO_BOARD_DIR/koto.calls"
    eq "a re-briefed worker's round is found beside $1 old legs" "permit 12 $H" "$(token)"
    CALLS=$(wc -l < "$KOTO_BOARD_DIR/koto.calls" | tr -d ' ')
}
calls_with 1; FEW=$CALLS
calls_with 30
eq "  ... and thirty take no more koto calls than one" "$FEW" "$CALLS"

echo "== a worker with two units =="
OLD=2222222222222222222222222222222222222222
why() { "$KOTO_BIN" context get "$S" coord/land.json | jq -r '.evidence.why // ""'; }
evsession() { "$KOTO_BIN" context get "$S" coord/land.json | jq -r '.evidence.session // ""'; }
# holding <jq filter>: change the pull request's Holdings row.
holding() { jq -c ".[0] |= ($1)" "$BT_STATE/holdings" > "$T/h" && mv "$T/h" "$BT_STATE/holdings"; }
# leg_case [round-json]: pull request #12 is for issue 12, its holding returns
# on a leg bound to acme_widgets_issue_11, which holds the round when one is
# given; nothing else is recorded. The head is a plain commit on $OLD.
FIRST=acme_widgets_issue_11 SECOND=acme_widgets_issue_12
leg_case() {
    NOROUND=1 scenario "$PERMIT" "$PERMIT"
    rm -rf "$KOTO_BOARD_DIR/sessions/$FIRST" "$KOTO_BOARD_DIR/sessions/$SECOND" "$KOTO_BOARD_DIR/status" "$KOTO_BOARD_DIR/unreadable"
    bt_leg_round "$REQ" work-on "$FIRST" "$@"
    holding '.unit = "#12"'
    jq -nc --arg a "$OLD" '{parents: [{sha: $a}]}' > "$GH_BOARD_DIR/commit-$H.out"
}
# two_units [head]: the leg's session holds the first unit's round, on its own
# branch and at $OLD unless given.
two_units() { leg_case "$(bt_round "${1:-$OLD}" | bt_of feat/first 11)"; }
two_units
bt_child "$SECOND" "$(bt_round)"
eq "the second unit's round, in its own session, lands it" "permit 12 $H" "$(token)"
eq "  ... naming that session" "session $SECOND" "$(evsrc) $(evsession)"
two_units
holding '.unit = "Acme/Widgets#12"'
bt_child "$SECOND" "$(bt_round)"
eq "  ... with the unit written owner/repo#N" "permit 12 $H" "$(token)"
# The session name is spelled twice, here and by /work-on's session-name.sh,
# asked with a koto that knows no session.
mkdir -p "$T/nokoto"; printf '#!/bin/sh\nexit 1\n' > "$T/nokoto/koto"; chmod +x "$T/nokoto/koto"
ODD=$(PATH="$T/nokoto:$PATH" bash "$HERE/../../work-on/scripts/session-name.sh" 12 Acme/My_odd.repo)
two_units
holding '.unit = "Acme/My_odd.repo#12"'
bt_child "$ODD" "$(bt_round)"
eq "  ... and in the session /work-on names for a repository with a dot and an underscore" \
    "acme_my_uodd_drepo_issue_12 permit 12 $H $ODD" "$ODD $(token) $(evsession)"
two_units
eq "no round for the second unit: unready" "unready 12 $H" "$(token)"
eq "  ... for the other unit's round, by name" other-unit:acme/widgets#11 "$(reason)"
case "$(why)" in
    *feat/first*feat/x*) ok "  ... and why names both branches" ;;
    *) bad "  ... and why names both branches" "$(why)" ;;
esac
two_units
bt_child "$SECOND" "$(bt_round "$OLD")"
eq "an outdated round of the second unit is stale" "stale:not-a-merge $SECOND" "$(token >/dev/null; reason) $(evsession)"
bt_report "$S" w "$(bt_round)"
eq "  ... but doesn't hide the round its report carried, from a run under another name" "permit 12 $H report" "$(token) $(evsrc)"
two_units
bt_child "$SECOND" "$(bt_round)"
bt_report "$S" w "$(bt_round "$OLD")"
eq "an outdated round of the second unit in the report is stale, and nothing after it is read" "stale:not-a-merge report" \
    "$(token >/dev/null; reason) $(evsrc)"
two_units
bt_child "$SECOND" "$(bt_round "$H" fail)"
eq "a failing seat in the second unit's round is not unanimous" not-unanimous "$(token >/dev/null; reason)"
two_units "$H"
eq "the first unit's round at the very head is still another unit's" other-unit:acme/widgets#11 "$(token >/dev/null; reason)"
two_units
bt_report "$S" w "$(bt_round)"
eq "the second unit's round, in the worker's report, lands it" "permit 12 $H" "$(token)"
eq "  ... read from the report" report "$(evsrc)"
bt_report "$S" w "$(bt_round "$OLD" | bt_of feat/first 11)"
eq "  ... and a later report on the first unit doesn't hide it" "permit 12 $H" "$(token)"
two_units
bt_report "$S" w "$(bt_round | bt_of feat/first 11)"
eq "a report on the first unit only: other-unit" other-unit:acme/widgets#11 "$(token >/dev/null; reason)"
two_units
bt_child "$SECOND" "$(bt_round)"
mkdir -p "$KOTO_BOARD_DIR/unreadable"; touch "$KOTO_BOARD_DIR/unreadable/$SECOND"
bash "$LC" --session "$S" --repo acme/widgets --no-seal >/dev/null 2>&1
eq "the second unit's session can't be read: exit 2" 2 $?
two_units
mkdir -p "$KOTO_BOARD_DIR/unreadable"; touch "$KOTO_BOARD_DIR/unreadable/$FIRST"
bt_report "$S" w "$(bt_round)"
bash "$LC" --session "$S" --repo acme/widgets --no-seal >/dev/null 2>&1
eq "the leg's session can't be read: exit 2, never the next place" 2 $?
# The same worker, idle after its first unit and given the second by message:
# the holding returns by message and the stamped leg's child is the first
# unit's run (#2656).
# reused [round-json]: that run holds the round given, else the first unit's.
reused() {
    rebriefed_case w "${1:-$(bt_round "$OLD" | bt_of feat/first 11)}"
    holding '.unit = "#12"'
    rm -rf "$KOTO_BOARD_DIR/sessions/$SECOND" "$KOTO_BOARD_DIR/status" "$KOTO_BOARD_DIR/unreadable"
    jq -nc --arg a "$OLD" '{parents: [{sha: $a}]}' > "$GH_BOARD_DIR/commit-$H.out"
}
reused
bt_child "$SECOND" "$(bt_round)"
eq "a worker reused by message: the second unit's own session lands it" "permit 12 $H session $SECOND" "$(token) $(evsrc) $(evsession)"
reused
bt_report "$S" w "$(bt_round)"
eq "  ... and so does the round its report carried" "permit 12 $H report" "$(token) $(evsrc)"
reused
eq "  ... and with neither, the first unit's round is refused by name" other-unit:acme/widgets#11 "$(token >/dev/null; reason)"
reused "$(bt_round "$OLD" | bt_old)"
bt_child_log issue_12 11 "" acme/widgets
bt_report "$S" w "$(bt_round)"
eq "  ... a first round from before rounds named their unit doesn't hide the report either" "permit 12 $H report" "$(token) $(evsrc)"

echo "== whose round it is =="
leg_case "$(bt_round | jq -c '.unit.repo = "Acme/Widgets"')"
eq "the repository's case doesn't matter" "permit 12 $H" "$(token)"
leg_case "$(bt_round | jq -c '.unit |= {repo, branch}')"
eq "a round of a unit with no issue lands by its branch" "permit 12 $H" "$(token)"
leg_case "$(bt_round | jq -c '.unit.repo = "acme/gadgets"')"
eq "the same branch in another repository is another unit's" "unready 12 $H" "$(token)"
leg_case "$(bt_round | bt_of feat/X 12)"
eq "a branch that differs in case is another branch" "unready 12 $H" "$(token)"
leg_case "$(bt_round | bt_of feat/x-before 12)"
bt_child_log "$FIRST" 12 "" acme/widgets
bt_child_result "$FIRST" https://github.com/acme/widgets/pull/12
eq "a branch renamed after the review is refused, whatever the session's issue and result" "unready 12 $H" "$(token)"
case "$(reason) $(why)" in
    other-unit:*feat/x-before*feat/x*) ok "  ... naming both branches" ;;
    *) bad "  ... naming both branches" "$(reason) $(why)" ;;
esac
# head_of <headRepository-json> <owner-json>: the pull request's head as GitHub gives it.
head_of() {
    jq -c --argjson r "$1" --argjson o "$2" '.headRepository = $r | .headRepositoryOwner = $o' "$GH_BOARD_DIR/prview-12.out" > "$T/p" \
        && mv "$T/p" "$GH_BOARD_DIR/prview-12.out"
}
FORK='{"name":"widgets","nameWithOwner":"alice/widgets"}' ALICE='{"login":"alice"}'
leg_case "$(bt_round)"; head_of "$FORK" "$ALICE"
eq "a fork's pull request: a round of the same branch in the base repository is another unit's" \
    other-unit:acme/widgets#12 "$(token >/dev/null; reason)"
leg_case "$(bt_round | jq -c '.unit.repo = "alice/widgets"')"; head_of "$FORK" "$ALICE"
eq "  ... and one in the fork lands it" "permit 12 $H" "$(token)"
leg_case "$(bt_round | jq -c '.unit.repo = "alice/widgets"')"; head_of '{"name":"widgets"}' "$ALICE"
eq "  ... with GitHub naming the head by owner and name" "permit 12 $H" "$(token)"
leg_case "$(bt_round)"; head_of null null
eq "a head repository GitHub doesn't name: refused" unit-unknown "$(token >/dev/null; reason)"
case "$(why)" in
    *"recording one again doesn't help"*) ok "  ... saying that recording the round again doesn't help" ;;
    *) bad "  ... saying that recording the round again doesn't help" "$(why)" ;;
esac
leg_case "$(bt_round | jq -c '.unit = null')"
eq "a unit that is there but names none is malformed, not missing" malformed:unit "$(token >/dev/null; reason)"

echo "== a round from before rounds named their unit =="
BARE=$(bt_round | bt_old)
leg_case "$BARE"; bt_child_log "$FIRST" 12 "" acme/widgets
eq "its session ran the holding's issue: it lands" "permit 12 $H" "$(token)"
leg_case "$BARE"; bt_child_log "$FIRST" 12 Acme/widgets
eq "  ... with the issue's repository given to the run" "permit 12 $H" "$(token)"
leg_case "$BARE"; bt_child_log "$FIRST" 12 acme/gadgets
eq "its session ran the same number in another repository: refused" other-unit:acme/gadgets#12 "$(token >/dev/null; reason)"
leg_case "$BARE"; bt_child_log "$FIRST" 11 "" acme/widgets
eq "its session ran another issue: refused" other-unit:acme/widgets#11 "$(token >/dev/null; reason)"
case "$(why)" in
    *"from before rounds named their branch"*feat/x*) ok "  ... saying the round names no branch, and which the pull request's is" ;;
    *) bad "  ... saying the round names no branch, and which the pull request's is" "$(why)" ;;
esac
bt_child "$SECOND" "$BARE"; bt_child_log "$SECOND" 12 "" acme/widgets
eq "  ... and the unit's own session holds one too: it lands" "permit 12 $H" "$(token)"
leg_case "$BARE"; bt_child_log "$FIRST" 12
eq "its session's repository isn't known: refused" unit-unknown "$(token >/dev/null; reason)"
case "$(why)" in
    *feat/x*"review-round.sh record --session $FIRST"*) ok "  ... saying how to record it again" ;;
    *) bad "  ... saying how to record it again" "$(why)" ;;
esac
leg_case "$BARE"; bt_child_log "$FIRST" ""; holding '.unit = "Feature 2"'
eq "a roadmap unit, nothing else to tell by: refused" unit-unknown "$(token >/dev/null; reason)"
bt_child_result "$FIRST" https://github.com/Acme/widgets/pull/12
eq "  ... and lands when the session's result names the pull request" "permit 12 $H" "$(token)"
bt_child_result "$FIRST" https://github.com/acme/widgets/pull/11
eq "  ... and is another's when the result names another" other-unit:acme/widgets#11 "$(token >/dev/null; reason)"
touch "$KOTO_BOARD_DIR/status/$FIRST.fail"
bash "$LC" --session "$S" --repo acme/widgets --no-seal >/dev/null 2>&1
eq "  ... and a status that can't be read is exit 2" 2 $?
leg_case; bt_report "$S" w "$BARE"
eq "a report with one pull request, this one: it lands" "permit 12 $H" "$(token)"
# report_prs <round-json> <pr-number>...: w's report naming those pull requests.
report_prs() {
    local r=$1 n b
    shift
    b=$(printf '=== RESULT ===\nsession=%s\n' "$FIRST"
        for n in "$@"; do printf 'pr=https://github.com/acme/widgets/pull/%s\n' "$n"; done
        printf 'review_round=%s\n=== END RESULT ===\n' "$r")
    bt_evidence "$S" wait "$(jq -nc --arg r "$b" '{event: "report", unit: "w", report: $r}')"
}
leg_case; report_prs "$BARE" 11
eq "a report with one pull request, another: refused" other-unit:acme/widgets#11 "$(token >/dev/null; reason)"
leg_case; report_prs "$BARE" 11 12
eq "a report with two pull requests: refused" unit-unknown "$(token >/dev/null; reason)"
leg_case; report_prs "$BARE"
eq "a report with none: refused" unit-unknown "$(token >/dev/null; reason)"
# again_for <run>: the two commands a message prints to record <run>'s round
# again; commands <text>: those a text holds. MISNAMED ends a message whose
# name hasn't the form of a koto session.
again_for() { printf '`koto context get %s review_round.json > round.json`\n`skills/coordinate/scripts/review-round.sh record --session %s round.json`\n' "$1" "$1"; }
commands() { printf '%s\n' "$1" | grep -oE '`(koto context get|skills/coordinate/scripts/review-round\.sh record) [^`]*`'; }
MISNAMED="; then it sends its report again. The name given for the run hasn't the form of a koto session: put the worker's own run in place of <its run>"
# no_pr <report>: w's report with no pull request in its block, so its round's
# unit is unknown.
no_pr() {
    leg_case
    bt_evidence "$S" wait "$(jq -nc --arg r "$(printf '%s\n' "$1" | grep -v '^pr=')" '{event: "report", unit: "w", report: $r}')"
    eq "a report $2: refused" unit-unknown "$(token >/dev/null; reason)"
    eq "  ... with the commands for $3" "$(again_for "$3")" "$(commands "$(why)")"
    eq "  ... on stderr as in the detail" "land-check: $(why)" "$(grep 'which unit it is of' "$T/err")"
}
no_pr "$(bt_result "$BARE" "$FIRST")" "naming its run" "$FIRST"
case "$(why)" in *"; then it sends its report again") ok "  ... and nothing after them but the report" ;; *) bad "  ... and nothing after them but the report" "$(why)" ;; esac
no_pr "$(bt_result "$BARE" "my run")" "whose name hasn't the form of a koto session" "<its run>"
case "$(why)" in *"$MISNAMED") ok "  ... saying what to put there" ;; *) bad "  ... saying what to put there" "$(why)" ;; esac
no_pr "$(bt_result "$BARE" | grep -v '^session=')" "naming no run" "<its run>"
case "$(why)" in *"; then it sends its report again") ok "  ... and nothing after them but the report" ;; *) bad "  ... and nothing after them but the report" "$(why)" ;; esac

echo "== the reviewed head =="
MAINC=3333333333333333333333333333333333333333
# fresh_case <files-merged-in> <files-main-changed> [parents-count]: the head
# $H is a merge of $OLD (the reviewed head) and $MAINC (on main).
fresh_case() {
    scenario "$PERMIT" "$PERMIT"
    reported "$(bt_round "$OLD")"
    if [ "${3:-2}" = 2 ]; then
        jq -nc --arg a "$OLD" --arg b "$MAINC" '{parents: [{sha: $a}, {sha: $b}]}' > "$GH_BOARD_DIR/commit-$H.out"
    else
        jq -nc --arg a "$OLD" '{parents: [{sha: $a}]}' > "$GH_BOARD_DIR/commit-$H.out"
    fi
    echo '{"status":"behind","files":[]}' > "$GH_BOARD_DIR/compare-main...$MAINC.out"
    jq -nc --argjson f "$2" '{status: "ahead", files: [$f[] | {filename: .}]}' > "$GH_BOARD_DIR/compare-$OLD...$MAINC.out"
    jq -nc --argjson f "$1" '{status: "ahead", files: [$f[] | {filename: .}]}' > "$GH_BOARD_DIR/compare-$OLD...$H.out"
}
fresh_case '["a.md"]' '["a.md","b.md"]'
eq "a reviewed head one main merge-in behind is fresh" "permit 12 $H" "$(token)"
fresh_case '["a.md","mine.sh"]' '["a.md"]'
eq "a merge-in that touches a file main didn't is unready" "unready 12 $H" "$(token)"
eq "  ... for stale:files" stale:files "$(reason)"
fresh_case '["a.md"]' '["a.md"]' 1
eq "a commit after the round that isn't a merge is stale:not-a-merge" stale:not-a-merge "$(token >/dev/null; reason)"
fresh_case '["a.md"]' '["a.md"]'
echo '{"status":"ahead","files":[]}' > "$GH_BOARD_DIR/compare-main...$MAINC.out"
eq "a second parent not on main is stale:not-on-base" stale:not-on-base "$(token >/dev/null; reason)"
fresh_case '["a.md"]' "$(jq -nc '[range(300) | "f\(.).md"]')"
eq "a comparison at the 300-file limit is stale:too-many-files" stale:too-many-files "$(token >/dev/null; reason)"
# A chain of eleven main merge-ins, each fresh on its own: past the cap of ten.
fresh_case '["a.md"]' '["a.md"]'
prev=$H
for i in 1 2 3 4 5 6 7 8 9 10 11; do
    p=$(printf '%040d' "$i")
    jq -nc --arg a "$p" --arg b "$MAINC" '{parents: [{sha: $a}, {sha: $b}]}' > "$GH_BOARD_DIR/commit-$prev.out"
    echo '{"status":"ahead","files":[{"filename":"a.md"}]}' > "$GH_BOARD_DIR/compare-$p...$MAINC.out"
    echo '{"status":"ahead","files":[{"filename":"a.md"}]}' > "$GH_BOARD_DIR/compare-$p...$prev.out"
    prev=$p
done
eq "more than ten merge-ins is stale:too-many-merges" stale:too-many-merges "$(token >/dev/null; reason)"
fresh_case '["a.md"]' '["a.md"]'
echo 1 > "$GH_BOARD_DIR/commit-$H.rc"; echo 'gh: Server Error (HTTP 502)' > "$GH_BOARD_DIR/commit-$H.err"; rm -f "$GH_BOARD_DIR/commit-$H.out"
bash "$LC" --session "$S" --repo acme/widgets >/dev/null 2>&1; eq "a failed commit read: exit 2" 2 $?

echo "== the body checks and the message =="
scenario "$PERMIT" "$PERMIT"
echo '{"schema":"shirabe-pr-body/v1","outcome":"violations","findings":[{"line":1,"message":"bad title"}]}' > "$BT_STATE/shirabe.out"
eq "a body failing the PR-body checks is unready" "unready 12 $H" "$(token)"
eq "  ... for body-checks" body-checks "$(reason)"
rm -f "$BT_STATE/shirabe.out"
scenario "$PERMIT" "$PERMIT"
bt_body | sed '1s/.*/Co-Authored-By: someone/' > "$T/body"; bt_prview CLEAN "$T/body"
eq "a Part 1 with an attribution line is unready for message" message "$(token >/dev/null; reason)"

echo "== holds =="
# hold <name> <on> <until> [lifted]: one Holds row.
hold() { jq -nc --arg h "$1" --arg o "$2" --arg u "$3" --arg l "${4-}" \
    '{hold: $h, on: $o, until: $u, set_by: "the workspace coordinator", set: "2026-09-26T09:00Z", lifted: $l}'; }
prstate() { jq -nc --arg s "$2" '{state: $s}' > "$GH_BOARD_DIR/prview-$1.out"; }
scenario "$PERMIT" "$PERMIT"
bt_record_body '[]' "[$(hold after-346 acme/widgets#12 'merged acme/gadgets#346')]"
prstate 346 OPEN
eq "a hold until another pull request merges, still open: held" "held 12 $H" "$(token)"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>/dev/null)
eq "  ... and coord/land.json names it unmet" "after-346 unmet" "$("$KOTO_BIN" context get "$S" coord/land.json | jq -r '.holds[] | "\(.hold) \(.state)"')"
scenario "$PERMIT" "$PERMIT"
bt_record_body '[]' "[$(hold after-346 acme/widgets#12 'merged acme/gadgets#346')]"
prstate 346 MERGED
eq "once that pull request merged, the hold is met: permit" "permit 12 $H" "$(token)"
scenario "$PERMIT" "readable merge:deny close:permit teardown:permit release:permit"
bt_record_body '[]' "[$(hold after-346 acme/widgets#12 'merged acme/gadgets#346')]"
prstate 346 CLOSED
eq "a hold beats the posture: held, not deny" "held 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"
bt_record_body '[]' "[$(hold v028 acme/widgets#12 'tag acme/gadgets v0.28.0')]"
echo '{"ref":"refs/tags/v0.28.0","object":{"sha":"abc"}}' > "$GH_BOARD_DIR/tag-v0.28.0.out"
eq "a hold until a tag, tagged: permit" "permit 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"
bt_record_body '[]' "[$(hold v028 acme/widgets#12 'tag acme/gadgets v0.28.0')]"
echo 'gh: Not Found (HTTP 404)' > "$GH_BOARD_DIR/tag-v0.28.0.err"; echo 1 > "$GH_BOARD_DIR/tag-v0.28.0.rc"
eq "a hold until a tag, not yet tagged: held" "held 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"
bt_record_body '[]' "[$(hold v028 acme/widgets#12 'tag acme/gadgets v0.28.0')]"
echo 'gh: Server Error (HTTP 502)' > "$GH_BOARD_DIR/tag-v0.28.0.err"; echo 1 > "$GH_BOARD_DIR/tag-v0.28.0.rc"
eq "a condition that can't be read: held" "held 12 $H" "$(token)"
grep -q 'unreadable' "$T/err" && ok "  ... naming it unreadable" || bad "  ... naming it unreadable" "$(cat "$T/err")"
scenario "$PERMIT" "$PERMIT"
bt_record_body '[]' "[$(hold go acme/widgets#12 lifted)]"
eq "a hold a person lifts, standing: held" "held 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"
bt_record_body '[]' "[$(hold go acme/widgets#12 lifted '2026-09-26T10:00Z by the human')]"
eq "once lifted, with who and when: permit" "permit 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"
bt_record_body '[]' "[$(hold other acme/widgets#13 lifted), $(hold elsewhere acme/gadgets#12 lifted)]"
eq "holds on another pull request, or the same number elsewhere, don't apply" "permit 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"
bt_record_body '[]'
rm -f "$KOTO_BOARD_DIR/sessions/$S/ctx/record__meta"
bash "$LC" --session "$S" --repo acme/widgets >/dev/null 2>&1; eq "a session that holds no record can't be read for its holds: exit 2" 2 $?

echo "== a director's alignment call (director-alignment Step 5) =="
# role_record <role|-> [holds-json]: the record with a Run `role` row (none for
# -), and the run's coordinator; align <n> <head> <call> [pr]: an alignment
# entry on acme/widgets#12 (or <pr>), as state-entry.sh writes one.
role_record() {
    jq -nc --arg r "$1" --argjson h "${2:-[]}" '{scope: {kind: "roadmap", name: "demo"}, holdings: [], deferrals: [], side_effects: [], reversals: [], holds: $h,
        run: ([{key: "coordinator", value: "director-a", set_by: "alice", set: "2026-09-26T08:00Z"}]
              + (if $r == "-" then [] else [{key: "role", value: $r, set_by: "alice", set: "2026-09-26T08:00Z"}] end))}' > "$T/rec.json"
    bt_session_record "$S"
}
align() {
    jq -nc --argjson n "$1" --arg t "$(printf 'Alignment: %s at %s -- %s\nRead: full\nSources: standing s1\nReason: r\nEvidence: none\nFollow-ups: none\nAction: %s' \
        "${4:-acme/widgets#12}" "$2" "$3" "$([ "$3" = diverges ] && echo hold || echo none)")" \
        '{n: $n, stamp: "2026-09-26T09:00:00Z", kind: "alignment", text: $t}' > "$T/al.json"
    "$KOTO_BIN" context add "$S" "record/entries/$(printf '%06d' "$1")" --from-file "$T/al.json" >/dev/null
}
aligned() { "$KOTO_BIN" context get "$S" coord/land.json | jq -c '.alignment'; }
scenario "$PERMIT" "$PERMIT"; role_record -
eq "a record with no role row gets no call check: permit" "permit 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"; role_record manager
eq "a manager's record gets no call check: permit" "permit 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"; role_record director
eq "a director with no call on the pull request: uncalled" "uncalled 12 $H" "$(token)"
eq "  ... coord/land.json counts the calls read" '{"on":"acme/widgets#12","calls":0,"standing":null}' "$(aligned)"
scenario "$PERMIT" "$PERMIT"; role_record director; align 1 "$H" fits
eq "a director's fits call at the head: permit" "permit 12 $H" "$(token)"
scenario "$PERMIT" "readable merge:deny close:permit teardown:permit release:permit"; role_record director; align 1 "$H" "fits with follow-ups"
eq "a fits-with-follow-ups call goes on to the posture: deny" "deny 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"; role_record director; align 1 "$MOVED" fits
eq "a call only for another head: uncalled" "uncalled 12 $H" "$(token)"
grep -q '1 call(s), none for this head' "$T/err" && ok "  ... saying no call is for this head" || bad "  ... saying no call is for this head" "$(cat "$T/err")"
scenario "$PERMIT" "$PERMIT"; role_record director; align 1 "$H" fits; align 2 "$H" diverges
eq "a later diverges call at the head stands: uncalled" "uncalled 12 $H" "$(token)"
eq "  ... naming the standing call" '{"n":2,"head":"'"$H"'","call":"diverges"}' "$(aligned | jq -c '.standing')"
scenario "$PERMIT" "$PERMIT"; role_record director; align 1 "$H" diverges; align 2 "$H" fits
eq "a later fits call at the head stands over an earlier diverges: permit" "permit 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"; role_record director; align 1 "$H" fits acme/widgets#13; align 2 "$H" fits acme/gadgets#12
eq "calls on another pull request, or the same number elsewhere, don't count: uncalled" "uncalled 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"; role_record director "[$(hold align-widgets-12 acme/widgets#12 lifted)]"; align 1 "$H" diverges
eq "a director's standing diverges hold reads held, before the call check" "held 12 $H" "$(token)"
# The call is never older than the pull request, so the check reads the entries
# from a day before it was created, however many older ones the record holds
# (shirabe#3587).
# older <n>: n entries of another kind, 000101 up, logged in January; created
# <time>: when #12 was created; reads: the entries the last check read.
older() {
    local i
    for ((i = 101; i <= 100 + $1; i++)); do
        printf '{"n":%d,"stamp":"2026-01-01T00:00:00Z","kind":"entry","text":"note"}' "$i" > "$T/old.json"
        "$KOTO_BIN" context add "$S" "record/entries/000$i" --from-file "$T/old.json" > /dev/null
        bt_append "$S" context_added "{\"key\":\"record/entries/000$i\"}" 2026-01-01T00:00:00.000Z
    done
}
created() { jq -c --arg c "$1" '.createdAt = $c' "$GH_BOARD_DIR/prview-12.out" > "$T/pv" && mv "$T/pv" "$GH_BOARD_DIR/prview-12.out"; }
reads() { grep -c "^context get $S record/entries/" "$KOTO_BOARD_DIR/koto.calls"; }
for n in 6 24; do
    scenario "$PERMIT" "$PERMIT"; role_record director; align 1 "$H" fits; older "$n"; created 2026-09-26T08:00:00Z
    : > "$KOTO_BOARD_DIR/koto.calls"
    eq "on $n older entries: the call is found" "permit 12 $H" "$(token)"
    eq "  ... reading only the entry since" 1 "$(reads)"
done
scenario "$PERMIT" "$PERMIT"; role_record director; align 1 "$H" fits; older 6
bt_append "$S" context_added '{"key":"record/entries/000001"}' 2026-01-01T00:00:00.000Z
eq "with no creation time every entry is read, so a call is never missed" "permit 12 $H" "$(token)"
created 2099-01-01T00:00:00Z
eq "  ... and with one that lies ahead" "permit 12 $H" "$(token)"
created soon
eq "  ... and with one that isn't a time" "permit 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"; role_record observer; align 1 "$H" fits
eq "a role row reading neither role: unready" "unready 12 $H" "$(token)"
eq "  ... for role-unreadable" role-unreadable "$(reason)"
scenario "$PERMIT" "$PERMIT"; role_record director
jq -c '.run = {role: "director"}' "$T/rec.json" > "$T/r2" && mv "$T/r2" "$T/rec.json"; bt_session_record "$S"
eq "a Run section that isn't rows: unready" "unready 12 $H" "$(token)"
eq "  ... for role-unreadable" role-unreadable "$(reason)"

echo "== reads and repository =="
scenario "$PERMIT" "$PERMIT"
echo 1 > "$BT_STATE/posture.rc"
bash "$LC" --session "$S" --repo acme/widgets >/dev/null 2>&1; eq "a failed posture re-read: exit 2" 2 $?
scenario "$PERMIT" "$PERMIT"
echo 1 > "$GH_BOARD_DIR/ref.rc"
bash "$LC" --session "$S" --repo acme/widgets >/dev/null 2>&1; eq "a failed head re-read: exit 2" 2 $?
scenario "$PERMIT" "$PERMIT"
bt_holdings "[#12](https://github.com/acme/widgets/pull/12)" "[#9](https://github.com/acme/gadgets/pull/9)"
eq "the repository comes from the Holdings row linking the pull request" "permit 12 $H" "$(bash "$LC" --session "$S" --no-seal 2>"$T/err")"
bt_holdings "[#12](https://github.com/acme/widgets/pull/12)" "[#12](https://github.com/acme/gadgets/pull/12)"
bash "$LC" --session "$S" --no-seal >/dev/null 2>&1; eq "two holdings linking #12 in two repositories: exit 2" 2 $?
bash "$LC" --session "$S" --bogus >/dev/null 2>&1; eq "usage: exit 64" 64 $?
bash "$LC" >/dev/null 2>&1; eq "no session: exit 64" 64 $?

echo "== the record is the session's =="
# The hold and the pause are read from the run's session keys; GitHub serves
# no record.
scenario "$PERMIT" "$PERMIT"
bt_record_paused "[$(bt_pause s1 pause "Feature 2" lifted)]" "[$(hold after-346 acme/widgets#12 'merged acme/gadgets#346')]"
prstate 346 OPEN
: > "$GH_BOARD_DIR/calls"
eq "a pause in the session holds the merge" "paused 12 $H" "$(token)"
grep -q 'issues/' "$GH_BOARD_DIR/calls" && bad "  ... with no record read on GitHub" "$(cat "$GH_BOARD_DIR/calls")" || ok "  ... with no record read on GitHub"
scenario "$PERMIT" "$PERMIT"
bt_record_paused '[]' "[$(hold after-346 acme/widgets#12 'merged acme/gadgets#346')]"
prstate 346 OPEN
eq "a hold in the session holds it too" "held 12 $H" "$(token)"

echo "== pauses =="
paused_record() { bt_record_paused "$@"; }
prow() { bt_pause "$@"; }
scenario "$PERMIT" "$PERMIT"
paused_record "[$(prow s1 pause "Feature 2" lifted)]"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err")
eq "a pause on the pull request's unit: paused" "paused 12 $H" "${OUT% sealed:*}"
bash "$CL" check --session "$S" --state land --sealed "$OUT" && ok "  ... sealed to the latest entry into land" || bad "  ... sealed to the latest entry into land"
eq "  ... and coord/land.json names the unit and the pause" "Feature 2 s1 paused" \
    "$("$KOTO_BIN" context get "$S" coord/land.json | jq -r '"\(.pauses.unit) \(.pauses.paused) \(.verdict)"')"
scenario "$PERMIT" "$PERMIT"
paused_record "[$(prow s1 pause all "time 2099-01-01T00:00Z")]" "[$(hold after-346 acme/widgets#12 'merged acme/gadgets#346')]"
prstate 346 OPEN
eq "a pause on all beats a hold: paused, not held" "paused 12 $H" "$(token)"
NOROUND=1 scenario "$PERMIT" "$PERMIT"
paused_record "[$(prow s1 pause all lifted)]"
bt_prview CLEAN /dev/null
eq "a pause comes before the worker's evidence: paused, not unready" "paused 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"
paused_record "[$(prow s1 pause "Feature 3" lifted)]"
eq "a pause on another unit holds nothing here: permit" "permit 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"
paused_record "[$(prow s1 pause all lifted), $(prow s2 go-ahead "Feature 2" "")]"
eq "a go-ahead on the unit lets it through an all pause: permit" "permit 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"
paused_record "[$(prow s1 pause all "time 2000-01-01T00:00Z")]"
eq "a pause whose minute has passed: permit" "permit 12 $H" "$(token)"


echo "== the milestone's Evidence for goal fit =="
# milestone_record <unit>: the run's record with pull request #12's holding on <unit>.
milestone_record() {
    jq -nc --arg u "$1" '{scope: {kind: "roadmap", name: "demo"},
        holdings: [{unit: $u, entry_point: "/shirabe:deliver", mode: "--auto", phase: "executing",
            dispatch_status: "dispatched", return_path: "message", worker: "worker-mv1", repo: "acme/widgets",
            branch: "feat/x", verified_head: "", dispatched: "2026-09-26",
            pull_request: "[#12](https://github.com/acme/widgets/pull/12)"}],
        deferrals: [], side_effects: [], reversals: [], holds: []}' > "$T/rec.json"
    bt_record_here
}
# main_roadmap <file>: the host's default branch, main, with <file> as the
# run's roadmap on it.
main_roadmap() {
    echo '{"full_name":"acme/widgets","default_branch":"main"}' > "$GH_BOARD_DIR/repo.out"
    jq -nc --arg c "$(base64 < "$1")" '{content: $c, encoding: "base64"}' > "$GH_BOARD_DIR/contents-main-docs__roadmaps__ROADMAP-demo.md.out"
}
landjson() { "$KOTO_BIN" context get "$S" coord/land.json; }
cat > "$T/v2.md" <<'EOF'
---
schema: roadmap/v2
status: Active
---

# ROADMAP: demo

## Features

### MV1: the plugin list

**Outcome:** A maintainer lists the plugins they installed.

**Evidence:**
- A reviewer runs `widgets list` and sees exactly the three sample plugins.
- The same reviewer removes one manifest and sees it named as skipped.

**Left open:** the output layout.

**Dependencies:** None
**Status:** In progress

## Progress

- 2026-10-01: MV1 started
EOF
printf -- '---\nstatus: Active\n---\n\n# Roadmap\n\n## Features\n\n### Feature 2: second\n\n**Dependencies:** None\n**Status:** In progress\n' > "$T/v1.md"

scenario "$PERMIT" "$PERMIT"
milestone_record MV1; main_roadmap "$T/v2.md"
eq "a pull request for a milestone on a v2 roadmap: the token is unchanged" "permit 12 $H" "$(token)"
eq "  ... and coord/land.json carries the milestone's tag and numbered Evidence" \
    '{"tag":"MV1","evidence":["A reviewer runs `widgets list` and sees exactly the three sample plugins.","The same reviewer removes one manifest and sees it named as skipped."]}' \
    "$(landjson | jq -c .milestone)"
grep -q 'contents/docs/roadmaps/ROADMAP-demo.md?ref=main' "$GH_BOARD_DIR/calls" && ok "  ... read on the default branch" || bad "  ... read on the default branch" "$(cat "$GH_BOARD_DIR/calls")"
scenario "$PERMIT" "readable merge:deny close:permit teardown:permit release:permit"
milestone_record MV1; main_roadmap "$T/v2.md"
eq "under a denied merge too, which goal fit also reads" "deny 12 $H MV1" "$(token) $(landjson | jq -r .milestone.tag)"
scenario "$PERMIT" "$PERMIT"
milestone_record "Feature 2"; main_roadmap "$T/v1.md"
eq "a v1 roadmap adds nothing" "permit 12 $H null null" "$(token) $(landjson | jq -c '.milestone, .milestone_error' | tr '\n' ' ' | sed 's/ $//')"
scenario "$PERMIT" "$PERMIT"
main_roadmap "$T/v2.md"
eq "no holding naming the pull request adds nothing" "permit 12 $H null null" "$(token) $(landjson | jq -c '.milestone, .milestone_error' | tr '\n' ' ' | sed 's/ $//')"
grep -q 'contents/docs/' "$GH_BOARD_DIR/calls" && bad "  ... and reads no roadmap" "$(cat "$GH_BOARD_DIR/calls")" || ok "  ... and reads no roadmap"
scenario "$PERMIT" "$PERMIT"
milestone_record MV1; main_roadmap "$T/v2.md"
K="$GH_BOARD_DIR/contents-main-docs__roadmaps__ROADMAP-demo.md"
rm -f "$K.out"; echo 'gh: Server Error (HTTP 502)' > "$K.err"; echo 1 > "$K.rc"
eq "a failed roadmap read doesn't change the token" "permit 12 $H" "$(token)"
eq "  ... coord/land.json says why, with no milestone" "null true" "$(landjson | jq -c '.milestone, (.milestone_error | test("couldn.t be read"))' | tr '\n' ' ' | sed 's/ $//')"
scenario "$PERMIT" "$PERMIT"
milestone_record MV1
eq "neither does a failed default-branch read" "permit 12 $H" "$(token)"
scenario "$PERMIT" "$PERMIT"
milestone_record MV7; main_roadmap "$T/v2.md"
eq "a unit with no milestone on a v2 roadmap: the token stands" "permit 12 $H" "$(token)"
case "$(landjson | jq -r '.milestone_error // ""')" in
    "MV7 has no Evidence on main"*) ok "  ... and coord/land.json says so" ;;
    *) bad "  ... and coord/land.json says so" "$(landjson | jq -c .)" ;;
esac
# The same roadmap as v3: `## Milestones`, `### Milestone 1:`, and a record
# whose holding still names the unit `Feature 1`.
sed -e 's/^schema: roadmap\/v2$/schema: roadmap\/v3/' -e 's/^## Features$/## Milestones/' -e 's/^### MV1: /### Milestone 1: /' "$T/v2.md" > "$T/v3.md"
scenario "$PERMIT" "$PERMIT"
milestone_record "Feature 1"; main_roadmap "$T/v3.md"
eq "a pull request for a unit held as Feature 1 on a v3 roadmap: the token is unchanged" "permit 12 $H" "$(token)"
eq "  ... and coord/land.json carries its tag and Milestone 1's numbered Evidence" \
    '{"tag":"Feature 1","evidence":["A reviewer runs `widgets list` and sees exactly the three sample plugins.","The same reviewer removes one manifest and sees it named as skipped."]}' \
    "$(landjson | jq -c .milestone)"
scenario "$PERMIT" "$PERMIT"
milestone_record "Milestone 1"; main_roadmap "$T/v3.md"
eq "a unit held as Milestone 1 reads the same Evidence" "permit 12 $H 2" "$(token) $(landjson | jq '.milestone.evidence | length')"
scenario "$PERMIT" "$PERMIT"
milestone_record "Feature 01"; main_roadmap "$T/v3.md"
eq "a unit held as Feature 01 isn't Milestone 1: the token stands, no Evidence" "permit 12 $H null" "$(token) $(landjson | jq -c .milestone)"
case "$(landjson | jq -r '.milestone_error // ""')" in
    "Feature 01 has no Evidence on main"*) ok "  ... and coord/land.json says so" ;;
    *) bad "  ... and coord/land.json says so" "$(landjson | jq -c .)" ;;
esac

echo "== a run that outlived its visit writes nothing (shirabe#1263) =="
# A check koto timed out, or one run by hand, can still be running when a
# later tick re-enters land, or when another run at its own visit has had its
# verdict captured. posture-read.sh is the check's last read before it writes,
# so a stand-in for it first appends what that later tick left in the log:
# $BT_STATE/overtake's events, one JSON line each, numbered as bt_append
# numbers them.
cp "$PS/posture-read.sh" "$BT_STATE/posture-read.real"
cat > "$PS/posture-read.sh" <<'EOF'
#!/usr/bin/env bash
if [ -f "$BT_STATE/overtake" ]; then
    s=$(cat "$BT_STATE/overtake.session")
    f="$KOTO_BOARD_DIR/sessions/$s/koto-$s.state.jsonl"
    while IFS= read -r e; do
        printf '%s\n' "$e" | jq -c --argjson q "$(wc -l < "$f" | tr -d ' ')" '.seq = $q' >> "$f"
    done < "$BT_STATE/overtake"
    rm -f "$BT_STATE/overtake"
fi
exec bash "$BT_STATE/posture-read.real" "$@"
EOF
# overtake <event-json>...: the events a later tick appends while this run checks.
overtake() { printf '%s\n' "$S" > "$BT_STATE/overtake.session"; printf '%s\n' "$@" > "$BT_STATE/overtake"; }
land_entry_event() { jq -nc '{seq: 0, timestamp: "2026-09-26T12:00:00.000Z", type: "transitioned", payload: {from: "verified_confirm", to: "land", condition_type: "auto"}}'; }
land_capture_event() { jq -nc --arg v "$1" '{seq: 0, timestamp: "2026-09-26T12:00:00.000Z", type: "variable_captured", payload: {key: "LAND", value: $v}}'; }
visit() { bash "$CL" entry --session "$S" --state land | cut -d' ' -f1; }
# later_detail: the detail the later run wrote, which this one must leave alone.
later_detail() {
    printf '%s\n' '{"pr":"12","verdict":"confirm","later":true}' > "$T/later.json"
    "$KOTO_BIN" context add "$S" coord/land.json --from-file "$T/later.json" >/dev/null
}
CONFIRM_NOW="readable merge:confirm close:permit teardown:permit release:permit"
DENY_NOW="readable merge:deny close:permit teardown:permit release:permit"

scenario "$PERMIT" "$DENY_NOW"
V1=$(visit)
later_detail
overtake "$(land_entry_event)"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err"); RC=$?
V2=$(visit)
eq 'a run whose land visit is no longer the latest never overwrites `coord/land.json`' true "$(landjson | jq -r '.later // false')"
eq "  ... exits 2 and prints no sealed verdict" "2 []" "$RC [$OUT]"
case "$(cat "$T/err")" in
    *"seq $V1"*"seq $V2"*) ok "  ... naming its own visit's seq and the later one ($V1, $V2)" ;;
    *) bad "  ... naming its own visit's seq and the later one ($V1, $V2)" "$(cat "$T/err")" ;;
esac
scenario "$PERMIT" "$DENY_NOW"
later_detail
overtake "$(land_capture_event "confirm 12 $H sealed:$(visit):0")"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>"$T/err"); RC=$?
eq 'a run at its own visit whose verdict another run had captured meanwhile never overwrites `coord/land.json`' true "$(landjson | jq -r '.later // false')"
eq "  ... exits 2 and prints no sealed verdict" "2 []" "$RC [$OUT]"
grep -q 'captured' "$T/err" && ok "  ... saying a later run's verdict was captured" || bad "  ... saying a later run's verdict was captured" "$(cat "$T/err")"
scenario "$PERMIT" "$CONFIRM_NOW"
FIRST=$(bash "$LC" --session "$S" --repo acme/widgets 2>/dev/null)
bt_capture "$S" LAND "$FIRST"
bt_enter "$S" goal_fit
bt_enter "$S" surface
printf '%s\n' "$DENY_NOW" > "$BT_STATE/posture"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets --pr 12 2>"$T/err"); RC=$?
eq "a run at the latest visit, by hand from surface after its verdict was captured, writes and seals as before" "0 deny 12 $H" "$RC ${OUT% sealed:*}"
bash "$CL" check --session "$S" --state land --sealed "$OUT" >/dev/null 2>&1 \
    && ok "  ... sealed to the latest entry into land" || bad "  ... sealed to the latest entry into land" "$OUT"
eq "  ... and coord/land.json is its detail" "deny 12" "$(landjson | jq -r '"\(.verdict) \(.pr)"')"
cp "$BT_STATE/posture-read.real" "$PS/posture-read.sh"

echo "== merge-order-entry.sh against the sealed verdict (shirabe#1263) =="
# moe_with <jq filter>: coord/land.json rewritten by <filter>, as a later
# check would have written it, then the hand-over block.
moe_with() {
    landjson | jq -c "$1" > "$T/rewritten.json"
    "$KOTO_BIN" context add "$S" coord/land.json --from-file "$T/rewritten.json" >/dev/null
    MOE=$(bash "$PS/merge-order-entry.sh" --session "$S" --repo acme/widgets 2>"$T/moe.err"); RC=$?
}
scenario "$PERMIT" "$CONFIRM_NOW"
OUT=$(bash "$LC" --session "$S" --repo acme/widgets 2>/dev/null)
bt_capture "$S" LAND "$OUT"
moe_with '.verdict = "deny"'
eq "a detail that differs from the sealed confirm only in the posture word (deny) still gets its block" 0 "$RC"
case "$MOE" in
    "**[#12](https://github.com/acme/widgets/pull/12)**, ready; the merge is behind your confirmation"*) ok "  ... worded for the sealed confirm" ;;
    *) bad "  ... worded for the sealed confirm" "$MOE $(cat "$T/moe.err")" ;;
esac
grep -q 'deny' "$T/moe.err" && ok "  ... and says on stderr that the detail read deny" || bad "  ... and says on stderr that the detail read deny" "$(cat "$T/moe.err")"
moe_with '.verdict = "permit"'
eq "  ... and one that reads permit under a sealed confirm too" 0 "$RC"
moe_with '.verdict = "confirm" | .pr = "13"'
eq "a detail for another pull request is still refused" 2 "$RC"
case "$(cat "$T/moe.err")" in
    *"land-check.sh --session $S --pr 12"*"merge-order-entry.sh"*) ok "  ... with a refusal that names the recovery at surface" ;;
    *) bad "  ... with a refusal that names the recovery at surface" "$(cat "$T/moe.err")" ;;
esac
moe_with '.verdict = "unready" | .pr = "12" | .reason = "no-evidence"'
eq "a detail whose verdict isn't a posture word is still refused" 2 "$RC"
case "$(cat "$T/moe.err")" in
    *"land-check.sh --session $S --pr 12"*"merge-order-entry.sh"*) ok "  ... naming the recovery too" ;;
    *) bad "  ... naming the recovery too" "$(cat "$T/moe.err")" ;;
esac
moe_with '.verdict = "confirm" | del(.message)'
eq "a detail with no message is still refused" 2 "$RC"
case "$(cat "$T/moe.err")" in
    *"land-check.sh --session $S --pr 12"*"merge-order-entry.sh"*) ok "  ... naming the recovery too" ;;
    *) bad "  ... naming the recovery too" "$(cat "$T/moe.err")" ;;
esac

echo "== land: the koto calls don't grow with the entries (shirabe#1315) =="
# The check reads the four sections it judges (Holdings, Holds, Reversals,
# Standing), each directly, and never lists record/, which names every entry:
# the same permit on a record with a few entries and with 300 makes the same
# koto calls. The real state-holding.sh stands in the tree here, so the
# Holdings reads reach the session's keys too.
# filler <session> <count>: plain entries numbered from 1, as the stand-in
# keeps keys.
filler() {
    local d="$KOTO_BOARD_DIR/sessions/$1/ctx" i
    mkdir -p "$d"
    for ((i = 1; i <= $2; i++)); do
        printf '{"n":%d,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"note %d"}' "$i" "$i" > "$d/record__entries__$(printf '%06d' "$i")"
    done
}
# koto_calls <entries>: a permitted run at land whose record holds
# worker-f12's row on MV1 (the worker whose report carried the round), the
# v2 roadmap on main, and <entries> entries, run as the template runs it (the
# repository from that row); prints the token, the milestone coord/land.json
# names, and the check's koto calls, kept in $T/kc.calls.
koto_calls() {
    scenario "$PERMIT" "$PERMIT"
    jq -nc '{scope: {kind: "roadmap", name: "demo"},
        holdings: [{unit: "MV1", entry_point: "/shirabe:deliver", mode: "--auto", phase: "executing",
            dispatch_status: "dispatched", return_path: "message", worker: "worker-f12", repo: "acme/widgets",
            branch: "feat/x", verified_head: "", dispatched: "2026-09-26",
            pull_request: "[#12](https://github.com/acme/widgets/pull/12)"}],
        deferrals: [], side_effects: [], reversals: [], holds: [], standing: []}' > "$T/rec.json"
    bt_record_here
    main_roadmap "$T/v2.md"
    filler "$S" "$1"
    # Both counts run in the one session (scenario's N doesn't leave the
    # command substitution): the authority baseline the first left would
    # cost the second a read the first didn't make.
    rm -f "$KOTO_BOARD_DIR/sessions/$S/ctx/coord__authority_read.json"
    : > "$KOTO_BOARD_DIR/koto.calls"
    OUT=$(bash "$LC" --session "$S" 2>"$T/err")
    printf '%s %s %s' "${OUT% sealed:*}" "$(landjson | jq -r '.milestone.tag')" "$(wc -l < "$KOTO_BOARD_DIR/koto.calls" | tr -d ' ')"
    cp "$KOTO_BOARD_DIR/koto.calls" "$T/kc.calls"
}
cp "$HERE/state-holding.sh" "$PS/state-holding.sh"
FEW=$(koto_calls 3)
MANY=$(koto_calls 300)
cp "$TD/board/stand-in-state-holding.sh" "$PS/state-holding.sh"
eq "the same token and koto calls with 3 entries and with 300 (${FEW##* } calls)" "$FEW" "$MANY"
eq "  ... a permit at the head, with MV1's Evidence" "permit 12 $H MV1" "${FEW% *}"
eq "  ... reading the four sections it judges" "holdings holds reversals standing" \
    "$(sed -n 's|^context get [^ ]* record/\([a-z-]*\)$|\1|p' "$T/kc.calls" | grep -vx meta | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//')"
eq "  ... never listing record/" 0 "$(grep -cE '^context list (.* )?--prefix record/( |$)' "$T/kc.calls")"

echo "== who sat on the seats =="
# checked [jq]: a round recorded with checks, its three reviewers seen on
# Opus, with the patch applied.
checked() {
    bt_round | jq -c '.seat_check = 1 | .seats |= [to_entries[] | .value + {model: "opus", agent: "agent0\(.key + 1)",
        check: {result: "seen", model: "claude-opus-5-6", first: "t1", last: "t2", bytes: 9, sha256: ("a" * 64), names_head: true, checked_at: "t3"}}]' | jq -c "${1:-.}"
}
OPUS='.seat_model = {model: "opus", from: "workspace"}'
UNCHECKED='.seats[1] |= (.elsewhere = "ran on machine-two" | .check = {result: "unchecked", why: "elsewhere: ran on machine-two"})'
ALLUNCHECKED='.seats |= map(.elsewhere = "ran on machine-two" | .check = {result: "unchecked", why: "elsewhere: ran on machine-two"})'
LABEL='.seats[0] |= (del(.agent) | .check = {result: "unchecked", why: "no agent id given"})'
ONSONNET='.seats[2] |= (.model = "sonnet" | .check.model = "claude-sonnet-5-6")'
# seats <round> [workspace CLAUDE.md] [repository CLAUDE.md]: the token of a
# land with that round and those rules, and the detail's reason when unready.
seats() {
    scenario "$PERMIT" "$PERMIT"
    bt_reported_round "$S" worker-f12 "$1"
    rm -f "$T/ws/CLAUDE.md"
    [ -z "${2-}" ] || printf '%s\n' "$2" > "$T/ws/CLAUDE.md"
    if [ -n "${3-}" ]; then
        jq -nc --arg c "$(printf '%s\n' "$3" | base64)" '{content: $c, encoding: "base64"}' > "$GH_BOARD_DIR/contents-main-CLAUDE.md.out"
    fi
    TOK=$(token)
    case "$TOK" in unready*) TOK="$TOK $("$KOTO_BIN" context get "$S" coord/land.json | jq -r .reason)" ;; esac
}
sev() { "$KOTO_BIN" context get "$S" coord/land.json | jq -r ".seat_evidence$1"; }
says() { case "$(cat "$T/err")" in *"$2"*) ok "$1" ;; *) bad "$1" "$(cat "$T/err")" ;; esac; }
# unsaid <text>: how many lines of the whole land detail and of stderr hold it.
unsaid() { { "$KOTO_BIN" context get "$S" coord/land.json; cat "$T/err"; } | grep -cF -- "$1"; }
RULE_OPUS='## Review Seat Model: opus' RULE_SONNET='## Review Seat Model: sonnet'

seats "$(checked)"
eq "three seats seen, no rule: lands" "permit 12 $H" "$TOK"
eq "  ... with nothing unchecked in the detail" "true none 0 0" "$(sev ' | "\(.recorded_with_checks) \(.rule) \(.faults | length) \(.unchecked | length)"')"
seats "$(checked "$UNCHECKED")"
eq "an unchecked seat, no rule: lands" "permit 12 $H" "$TOK"
eq "  ... and the detail lists it with its reason" "maintainer ran elsewhere, by the worker's word" "$(sev '.unchecked[] | "\(.seat) \(.why)"')"
eq "  ... whose free text is neither in the detail nor on stderr" 0 "$(unsaid machine-two)"
seats "$(checked 'del(.seats[0].check)')"
eq "an agent the round holds no evidence for: unready" "unready 12 $H seat-unproven:architect" "$TOK"
seats "$(checked '.seats[0].check = {result: "seen", model: "claude-opus-5-6"}')"
eq "a check that isn't in the form record writes counts as none" "unready 12 $H seat-unproven:architect" "$TOK"
seats "$(checked '.seats[1].agent = "agent01"')"
eq "two seats with one agent: unready" "unready 12 $H malformed:agent-repeated" "$TOK"
for P in 'trailing line break|"agent01\n"' 'leading line break|"\nagent01"' 'trailing space|"agent01 "' 'trailing carriage return|"agent01\r"'; do
    seats "$(checked ".seats[1].agent = ${P#*|}")"
    eq "one agent on two seats, once with a ${P%%|*}: unready" "unready 12 $H malformed:agent" "$TOK"
done
seats "$(checked '.seats[2].check.model = "claude-sonnet-5-6"')"
eq "a seat on another model than written: unready" "unready 12 $H seat-model:pragmatic" "$TOK"
says "  ... naming both models" "seat pragmatic ran on claude-sonnet-5-6, but the round says opus"

seats "$(checked "$OPUS")" "$RULE_OPUS"
eq "with a rule that is met: lands" "permit 12 $H" "$TOK"
grep -q 'contents/CLAUDE.md' "$GH_BOARD_DIR/calls" && bad "  ... and the repository's isn't read" || ok "  ... and the repository's isn't read"
seats "$(checked "$OPUS | $ONSONNET")" "$RULE_OPUS"
eq "with a rule, a seat on another model: unready" "unready 12 $H seat-model:pragmatic" "$TOK"
says "  ... naming the rule's model and its file" "reviews here have to run on opus (## Review Seat Model in the workspace's CLAUDE.md)"
seats "$(checked "$OPUS | $LABEL")" "$RULE_OPUS"
eq "with a rule, a seat with only its label: unready" "unready 12 $H seat-unproven:architect" "$TOK"
seats "$(checked "$OPUS | $UNCHECKED")" "$RULE_OPUS"
eq "with a rule, an unchecked seat: unready" "unready 12 $H seat-unchecked:maintainer" "$TOK"
says "  ... with the reason" "nobody checked who sat on seat maintainer (ran elsewhere, by the worker's word), and reviews here have to run on opus"
says "  ... and the way on, once every other check has passed" "every other check of this pull request passed. If you look the seat up and it holds, and the pull request does what its brief asks, you can land the pull request by hand, at this head and with the message in coord/land.json"
eq "  ... with the holds, the message and the freshness read" "true true fresh" \
    "$("$KOTO_BIN" context get "$S" coord/land.json | jq -r '"\(has("holds")) \(has("message")) \(.freshness)"')"
# by_hand: whether stderr offers to land by hand.
by_hand() { grep -c 'land the pull request by hand' "$T/err"; }
bt_record_body '[]' "[$(hold v028 acme/widgets#12 'tag acme/gadgets v0.28.0')]"
eq "  ... a hold that isn't met comes first" "held 12 $H 0" "$(token) $(by_hand)"
role_record director
eq "  ... a director's missing call comes first" "uncalled 12 $H 0" "$(token) $(by_hand)"
bt_record_body '[]'
echo '{"schema":"shirabe-pr-body/v1","outcome":"violations","findings":[{"line":1,"message":"bad title"}]}' > "$BT_STATE/shirabe.out"
eq "  ... a body that fails its checks comes first" "body-checks 0" "$(token >/dev/null; reason) $(by_hand)"
rm -f "$BT_STATE/shirabe.out"
seats "$(checked "$OPUS | $UNCHECKED | .reviewed_head = \"2222222222222222222222222222222222222222\"")" "$RULE_OPUS"
jq -nc '{parents: [{sha: "2222222222222222222222222222222222222222"}]}' > "$GH_BOARD_DIR/commit-$H.out"
eq "  ... a stale head comes first" "stale:not-a-merge 0" "$(token >/dev/null; reason) $(by_hand)"
rm -f "$GH_BOARD_DIR/commit-$H.out"
seats "$(checked "$OPUS | $UNCHECKED")" "$RULE_OPUS"
printf '%s\n' "readable merge:deny close:permit teardown:permit release:permit" > "$BT_STATE/posture"
eq "  ... under a denied merge: unready, and not to be landed by hand" "unready 12 $H 0" "$(token) $(by_hand)"
says "  ... but by whoever merges" "hand it to whoever merges here"
printf '%s\n' "readable merge:confirm close:permit teardown:permit release:permit" > "$BT_STATE/posture"
eq "  ... under a merge that waits for a yes: the same" "unready 12 $H 0" "$(token) $(by_hand)"
says "  ... and it says whom to ask" "ask whoever the merge waits for"
seats "$(checked "$OPUS | $UNCHECKED | $ONSONNET")" "$RULE_OPUS"
eq "  ... and a later seat's other fault comes first" "unready 12 $H seat-model:pragmatic" "$TOK"
seats "$(checked "$OPUS | $UNCHECKED")" "$RULE_OPUS"
eq "  ... whose free text is neither in the detail nor on stderr" 0 "$(unsaid machine-two)"

seats "$(checked "$OPUS | .seats[1].check = {result: \"unchecked\", why: \"its log is under another session and its prompt doesn't name the reviewed head\"}")" "$RULE_OPUS"
eq "  ... and so is one whose log is another session's and names another head" "unready 12 $H seat-unchecked:maintainer" "$TOK"
says "  ... with that reason" "(its log is under another session and its prompt doesn't name the reviewed head)"

seats "$(checked "$ONSONNET")" '# ws' "$RULE_OPUS"
eq "the repository's rule, on the base branch, counts when the workspace has none" "unready 12 $H seat-model:pragmatic" "$TOK"
eq "  ... named as the repository's, found at landing" "opus repository landing" "$(sev ' | "\(.rule) \(.rule_source)"')"
# GitHub answers with the link itself, without content, when it leads to no
# file of the repository.
seats "$(checked "$ONSONNET")" '# ws'
echo '{"type": "symlink", "target": "../outside.md", "path": "CLAUDE.md"}' > "$GH_BOARD_DIR/contents-main-CLAUDE.md.out"
eq "a repository's CLAUDE.md that links to no file of it: no rule, as at the record" "permit 12 $H none" "$(token) $(sev .rule)"
# A file too large for this read comes without its content, but with its size.
echo '{"type": "file", "encoding": "none", "size": 1200000, "content": "", "path": "CLAUDE.md"}' > "$GH_BOARD_DIR/contents-main-CLAUDE.md.out"
bash "$LC" --session "$S" --repo acme/widgets > /dev/null 2> "$T/err"
eq "a repository's CLAUDE.md that comes without its content can't be read: exit 2" 2 $?
seats "$(checked "$OPUS")" '' "$RULE_SONNET"
eq "no workspace rule found, but one in the round: it counts, not the repository's" "permit 12 $H" "$TOK"
eq "  ... named as the workspace's, from the round" "opus workspace round" "$(sev ' | "\(.rule) \(.rule_source)"')"
says "  ... and the repository's is named as not used" "now sonnet, set in the repository's CLAUDE.md. The recorded one is used"
seats "$(checked "$OPUS")" "$RULE_OPUS" "$RULE_SONNET"
eq "the workspace's opus wins over the repository's sonnet" "permit 12 $H" "$TOK"
seats "$(checked "$OPUS")" "$RULE_SONNET"
eq "a rule that changed since the record: the one now is used" "unready 12 $H seat-model:architect" "$TOK"
says "  ... and both are named" "isn't the one the round was recorded under: then opus, set in the workspace's CLAUDE.md; now sonnet, set in the workspace's CLAUDE.md"
seats "$(checked "$OPUS | $UNCHECKED")"
eq "no rule found now: the recorded one is used" "unready 12 $H seat-unchecked:maintainer" "$TOK"
seats "$(checked "$OPUS | .seat_model.from = \"repository\" | $UNCHECKED")"
eq "  ... also when it was the repository's" "unready 12 $H seat-unchecked:maintainer" "$TOK"
eq "  ... named as the repository's, from the round" "opus repository round" "$(sev ' | "\(.rule) \(.rule_source)"')"
seats "$(checked "$OPUS | .seat_model.from = \"repository\"")" '' "$RULE_SONNET"
eq "two rules of the repository: the one now is used" "unready 12 $H seat-model:architect" "$TOK"
seats "$(checked)" '## Review Seat Model: opsu'
eq "a misspelt rule: exit 2" "" "$TOK"
seats "$(checked)"
echo 'gh: Server Error (HTTP 502)' > "$GH_BOARD_DIR/contents-main-CLAUDE.md.err"; echo 1 > "$GH_BOARD_DIR/contents-main-CLAUDE.md.rc"
bash "$LC" --session "$S" --repo acme/widgets >/dev/null 2>&1
eq "the repository's CLAUDE.md can't be read: exit 2" 2 $?

seats "$(bt_round)"
eq "a round recorded without checks, no rule: lands" "permit 12 $H" "$TOK"
says "  ... with a notice on stderr" "Nobody checked who sat on these seats: this round was recorded without seat evidence."
case "$(sev .notice)" in "Nobody checked"*) ok "  ... and in the detail" ;; *) bad "  ... and in the detail" "$(sev '')" ;; esac
eq "  ... with no word of recording it again" null "$(sev .why)"
# A round whose written models meet the rule, so only the evidence is missing.
WRITTEN=$(bt_round | jq -c '.seats[].model = "opus"')
seats "$WRITTEN" "$RULE_OPUS"
eq "a round recorded without checks, the workspace's rule: unready" "unready 12 $H no-seat-evidence" "$TOK"
says "  ... naming the reason and the rule" "this round was recorded without seat evidence, and reviews here have to run on opus (## Review Seat Model in the workspace's CLAUDE.md)"
says "  ... and the command that records it again" "review-round.sh record --session issue_12 round.json"
says "  ... and what to do about a seat whose id is gone" "(a seat whose id is gone is reviewed again)"
says "  ... and that a round from a report needs the report again" "then it sends its report again"
case "$(sev .why)" in *"review-round.sh record --session issue_12 round.json"*) ok "  ... and in the detail" ;; *) bad "  ... and in the detail" "$(sev '')" ;; esac
seats "$WRITTEN" '# ws' "$RULE_OPUS"
eq "  ... the repository's rule: unready" "unready 12 $H no-seat-evidence" "$TOK"
says "  ... named as the repository's" "(## Review Seat Model in the repository's CLAUDE.md)"
for FROM in workspace repository; do
    seats "$(printf '%s' "$WRITTEN" | jq -c --arg f "$FROM" '.seat_model = {model: "opus", from: $f}')"
    eq "  ... a rule only the round holds, the $FROM's: unready" "unready 12 $H no-seat-evidence $FROM round" \
        "$TOK $(sev ' | "\(.rule | split(" ")[1]) \(.rule_source)"')"
done
# A document jury's round, which lands without a rule (the jury cases above).
scenario "$PERMIT" "$PERMIT"
reported "$(leveled jury:design 2 | jq -c '.seats[].model = "opus"')"
prfiles docs/designs/DESIGN-foo.md:modified
listing docs/designs docs/designs/DESIGN-foo.md:file
printf '%s\n' "$RULE_OPUS" > "$T/ws/CLAUDE.md"
eq "  ... a document jury's round: unready" "unready 12 $H" "$(token)"
eq "  ... for the same reason" no-seat-evidence "$(reason)"
# A report whose result block names no run.
scenario "$PERMIT" "$PERMIT"
bt_evidence "$S" wait "$(jq -nc --arg r "$(bt_result "$WRITTEN" | grep -v '^session=')" '{event: "report", unit: "worker-f12", report: $r}')"
printf '%s\n' "$RULE_OPUS" > "$T/ws/CLAUDE.md"
eq "  ... from a report that names no run: unready" "unready 12 $H" "$(token)"
says "  ... saying what to put in the command" "The report names no run: put the worker's own in place of <its run>"
eq "  ... with the placeholder in the commands" "$(again_for "<its run>")" "$(commands "$(sev .why)")"
# A report whose name hasn't the form of a koto session, then one whose has.
scenario "$PERMIT" "$PERMIT"
bt_evidence "$S" wait "$(jq -nc --arg r "$(bt_result "$WRITTEN" "my run")" '{event: "report", unit: "worker-f12", report: $r}')"
printf '%s\n' "$RULE_OPUS" > "$T/ws/CLAUDE.md"
eq "  ... from a report whose name hasn't the form of a koto session: unready" "unready 12 $H" "$(token)"
eq "  ... for the same reason" no-seat-evidence "$(reason)"
eq "  ... with the placeholder in the commands" "$(again_for "<its run>")" "$(commands "$(sev .why)")"
case "$(sev .why)" in *"$MISNAMED") ok "  ... saying what to put there" ;; *) bad "  ... saying what to put there" "$(sev .why)" ;; esac
eq "  ... on stderr as in the detail" "land-check: $(sev .why)" "$(grep 'recorded without seat evidence, and' "$T/err")"
seats "$WRITTEN" "$RULE_OPUS"
eq "  ... from a report that names its run: the commands for it" "$(again_for issue_12)" "$(commands "$(sev .why)")"
case "$(sev .why)" in *"; then it sends its report again") ok "  ... and nothing after them but the report" ;; *) bad "  ... and nothing after them but the report" "$(sev .why)" ;; esac
# The round read from the worker's own session: there is no report to send again.
NOROUND=1 scenario "$PERMIT" "$PERMIT"
bt_leg_round req-land-check-evidence work-on issue_12 "$WRITTEN"
printf '%s\n' "$RULE_OPUS" > "$T/ws/CLAUDE.md"
eq "  ... from the worker's session: unready" "unready 12 $H" "$(token)"
says "  ... with the command for that session" "review-round.sh record --session issue_12 round.json"
eq "  ... and no word of a report" 0 "$(unsaid "sends its report again")"
seats "$(bt_round)" "$RULE_OPUS"
eq "a round recorded without checks: the refusal comes before a written model that isn't the rule's" "unready 12 $H no-seat-evidence" "$TOK"
seats "$(printf '%s' "$WRITTEN" | jq -c '.seats |= [to_entries[] | .value + {agent: "agent0\(.key + 1)"}]')" "$RULE_OPUS"
eq "a round recorded without checks: refused also when its seats name agents nobody looked up" "unready 12 $H no-seat-evidence" "$TOK"
seats "$(checked "$OPUS | $ALLUNCHECKED")" "$RULE_OPUS"
eq "a round recorded with checks, every seat unchecked, keeps its own answer" "unready 12 $H seat-unchecked:architect" "$TOK"
# entry_seats: the line about unchecked seats in the hand-over block of the
# round just landed.
entry_seats() {
    bt_capture "$S" LAND "$(bash "$LC" --session "$S" --repo acme/widgets 2>/dev/null)"
    MOE=$(bash "$PS/merge-order-entry.sh" --session "$S" --repo acme/widgets 2>"$T/moe.err")
    printf '%s\n' "$MOE" > "$T/moe.out"
    printf '%s\n' "$MOE" | grep '^- Seats nobody checked' || printf '%s' "$MOE" | grep -c '^- Review: 3 of 3'
}
seats "$(checked)"
eq "the hand-over block says nothing more when every seat was checked" 1 "$(entry_seats)"
seats "$(checked "$UNCHECKED")"
eq "  ... and names the seats nobody checked" "- Seats nobody checked: 1 of 3 (maintainer)" "$(entry_seats)"
eq "  ... without the free text of where a reviewer ran" 0 "$(cat "$T/moe.out" "$T/moe.err" | grep -c machine-two)"
seats "$(bt_round)"
eq "  ... and says when the round has no seat evidence" \
    "- Seats nobody checked: 3 of 3 (architect, maintainer, pragmatic); the round was recorded without seat evidence" "$(entry_seats)"
seats "$(checked '.seats[].check += {host: "machine-one", session: "session-one"}')"
case "$("$KOTO_BIN" context get "$S" coord/land.json)$(cat "$T/err")" in
    *machine-one*|*session-one*) bad "a round's machine and session never reach the detail" ;;
    *) ok "a round's machine and session never reach the detail" ;;
esac
cd "$HERE" || exit 1

echo
echo "land-check: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
