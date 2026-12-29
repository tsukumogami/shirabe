#!/usr/bin/env bash
# state-holding_test.sh -- state-holding.sh, the one way a Holdings row
# changes: upsert by topic, read by topic, list in record order.
#
# Covers: a new topic appended; the same topic replaced rather than added
# twice; --read printing the row and exiting 1 when absent; --list in record
# order and [] for None.; a row whose worker isn't the topic, a row with a
# status column and a malformed row refused (65); a session holding another
# scope's record refused (10); filed and closed deferrals dropped only once the
# run has dispatched; the write going through state-write.sh into the run's
# session, with nothing written on GitHub, and its refusals (a directed
# transition in the run, 10); both scopes; a pushed head kept beside its row;
# --strand only on a dispatched holding, on the message path or on a leg that
# has ended with no success or with one `wait` took in, and --retire of a
# stranded one or of a merged one whose removed teardown teardown-pass.sh
# check confirms, never of a live leg-bound holding or a merged one the check
# doesn't confirm; and --retire of a holding torn down outside the run, merged
# or not, once the check's reason carries the removed marker, with an entry
# saying the teardown was not the run's own (shirabe#1196). --merge-row
# printing the Side effects merge row the merged pair drops, with its index,
# null, or refused when two match. --off-path after the real off-path-facts.sh
# and --off-path --withdraw putting the row and Side effects back byte for
# byte with one `withdrawn` entry; a second withdrawal, and one with nothing
# written, changing nothing; refusals with nothing written (a capture from an
# earlier visit, another unit, a row that is neither the cells read nor the
# written pair, --off-path on a withdrawn capture or a merge row moved since
# the check); --retire refusing a withdrawn row; an ended outcome withdrawn
# by its entry alone; and partial writes (exit 14) finished by a re-run that
# reads GitHub again, or refused with no entry when GitHub changed.
# --by-session printing the Worker of the one holding whose kept session name
# is the one given, exiting 1 for none or a holding with no kept identity and
# 3 for two, a name with regex characters matching only itself.
# --retire cut after each write it makes, and after its leg's release, then run
# again: the row gone, the request abandoned once, the entry there once; asked
# again for a unit already retired it succeeds and writes nothing, and one that
# was never held is refused.
# --not-its keeping a pull request a worker named that isn't its own in
# coord/not_its.json: by URL, owner/repo#n or a Markdown link, once however it
# is written, for that worker alone, the record untouched; refused (65) for
# another shape or a topic no holding has, for a key that isn't a list (2), for
# a write that fails (11), and by the guard every write has (10).
#
# A long record (shirabe#3587): --off-path and --withdraw read the entries
# written since an hour before the check, however many older ones there are; one
# of them that can't be read fails the write, named, and no entry is written
# twice for it.
#
# Usage: bash skills/coordinate/scripts/state-holding_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
H="$HERE/state-holding.sh"

SR=coordinate-roadmap-plugin-system-20260926T070000Z
RM=(--scope roadmap --name plugin-system --repo "$REPO")
W_RM=("${RM[@]}" --skip-session-checks)
h() { RS_SESSION=$SR bash "$H" "${RM[@]}" "$@"; }      # a read, on the test record
hw() { RS_SESSION=$SR bash "$H" "${W_RM[@]}" "$@"; }   # a write, on the test record
seed() { db_init; seed_session "$SR" "$1"; } # seed <record-json>
live() { session_state "$SR"; }
gh_writes() { grep -E 'issue (create|edit|close)|pr (create|edit)|comment|--method (POST|PUT|PATCH|DELETE)' "$GH_DB.calls"; }

echo "== read and list =="
seed "$(record_json roadmap plugin-system)"
eq "--list on None. is []" "[]" "$(h --list 2>&1)"
h --topic alpha --read >/dev/null 2>&1; eq "--read with no row exits 1" 1 $?
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding zeta)" --argjson b "$(holding alpha)" --argjson c "$(holding mid)" '.holdings = [$a, $b, $c]')"
eq "--list keeps record order" "zeta alpha mid" "$(h --list | jq -r 'map(.worker) | join(" ")')"
eq "--read prints the topic's row as compact JSON" "$(holding alpha)" "$(h --topic alpha --read)"
h --topic beta --read >/dev/null 2>&1; eq "--read for an absent topic exits 1" 1 $?
h --topic alpha --check-row >/dev/null 2>&1; eq "--check-row exits 1 while the topic's row stands" 1 $?
eq "--check-row says the row stands" "the holding row for alpha still stands" "$(h --topic alpha --check-row 2>&1)"
h --topic beta --check-row >/dev/null 2>&1; eq "--check-row exits 0 for a topic with no row" 0 $?
eq "--check-row says the row is gone" "no holding row for beta" "$(h --topic beta --check-row 2>&1)"
h --check-row >/dev/null 2>&1; eq "--check-row without --topic is a usage error" 64 $?
eq "--check-row writes nothing and reads nothing on GitHub" "" "$(calls)"
eq "reads write nothing, and read nothing on GitHub" "" "$(calls)"
h --topic 'a/b' --read >/dev/null 2>&1; eq "a topic outside the worker grammar is a usage error" 64 $?
h --read >/dev/null 2>&1; eq "--read without --topic is a usage error" 64 $?
h --ref 7 --list >/dev/null 2>&1; eq "--ref is a usage error" 64 $?
seed_session "$SR" "$(record_json roadmap other)"
h --list >/dev/null 2>&1; eq "a session holding another scope's record is refused" 10 $?

echo "== write =="
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" '.holdings = [$a]')"
holding beta > "$T/beta.json"
OUT=$(hw --topic beta --row-file "$T/beta.json" 2>"$T/err"); rc=$?
eq "a new topic's row is written" "0 $SR" "$rc $OUT"
eq "it is appended after the existing rows" "alpha beta" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
holding beta '{"verified_head": "2222222222222222222222222222222222222222", "branch": "feat/beta"}' > "$T/beta2.json"
hw --topic beta --row-file "$T/beta2.json" >/dev/null 2>"$T/err"; eq "an update exits 0" 0 $?
eq "the topic's row is replaced, not added twice" "alpha beta" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
eq "the replacement carries the new cells" "feat/beta $SHA_HEAD" "$(live | jq -r '.holdings[1] | "\(.branch) \(.verified_head)"')"
eq "the write goes to the session, nothing to GitHub" "" "$(gh_writes)"
[ "$(live | jq -r .written)" != 2026-09-26T09:00:00Z ] && ok "the write carries a new written time" || bad "the write carries a new written time"
hw --topic gamma --row-file "$T/beta.json" >/dev/null 2>"$T/err"; eq "a row whose worker isn't the topic is refused" 65 $?
holding beta '{"status": "open"}' > "$T/status.json"
hw --topic beta --row-file "$T/status.json" >/dev/null 2>"$T/err"; eq "a status column is refused" 65 $?
grep -q 'never recorded' "$T/err" && ok "the schema's reason reaches stderr" || bad "the schema's reason reaches stderr" "$(cat "$T/err")"
holding beta '{"phase": "planning"}' > "$T/phase.json"
hw --topic beta --row-file "$T/phase.json" >/dev/null 2>&1; eq "a malformed cell is refused" 65 $?
holding beta '{"repo": "acme/secret"}' > "$T/secret.json"
hw --topic beta --row-file "$T/secret.json" >/dev/null 2>&1; eq "a private repository from a public host is refused by state-write.sh" 65 $?
printf 'not json' > "$T/junk.json"
hw --topic beta --row-file "$T/junk.json" >/dev/null 2>&1; eq "a row file that isn't JSON is refused" 65 $?

echo "== a confirmed merge clears its Side effects merge row (shirabe#1824) =="
# The write that clears a holding's Pull request cell after a confirmed merge
# (the row reads merged: Verified head kept, cell blank) drops the Side
# effects merge row for that pull request at that head, one a takeover
# carried included. Every other row stays: a merge row at another head, for
# another pull request or repository, and a row of another action.
MERGE_ROW() { jq -nc --arg t "$1" --arg s "$2" --arg a "${3:-merge}" \
    '{action: $a, target: $t, verified_head: $s, attempted: "2026-09-26T09:58Z", how_to_confirm: "gh pr view 12 --repo acme/widgets --json mergeCommit"}'; }
LINKED=$(holding alpha "{\"verified_head\": \"$SHA_HEAD\"}")
SE_ALL=$(jq -nc --argjson a "$(MERGE_ROW acme/widgets#12 "$SHA_HEAD")" \
    --argjson u "$(MERGE_ROW 'merge of https://github.com/acme/widgets/pull/12' "$SHA_HEAD")" \
    --argjson o "$(MERGE_ROW acme/widgets#12 "$SHA_OTHER")" \
    --argjson p "$(MERGE_ROW acme/widgets#13 "$SHA_HEAD")" \
    --argjson g "$(MERGE_ROW acme/gadgets#12 "$SHA_HEAD")" \
    --argjson t "$(MERGE_ROW acme/widgets#12 "$SHA_HEAD" teardown)" '[$a, $u, $o, $p, $g, $t]')
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$LINKED" --argjson se "$SE_ALL" '.holdings = [$h] | .side_effects = $se')"
holding alpha "{\"verified_head\": \"$SHA_HEAD\", \"pull_request\": \"\"}" > "$T/cleared.json"
hw --topic alpha --row-file "$T/cleared.json" >/dev/null 2>"$T/err"; eq "clearing the cell after a confirmed merge exits 0" 0 $?
eq "  ... the row is kept with its cell cleared" "alpha $SHA_HEAD " "$(live | jq -r '.holdings[0] | "\(.worker) \(.verified_head) \(.pull_request)"')"
eq "  ... and the merge rows for acme/widgets#12 at that head go, by o/r#n or URL" 0 \
    "$(live | jq --arg s "$SHA_HEAD" '[.side_effects[] | select(.action == "merge" and .verified_head == $s and (.target == "acme/widgets#12" or (.target | contains("widgets/pull/12"))))] | length')"
eq "  ... the rows at another head, for another pull request or repository, and of another action stay" \
    "merge acme/widgets#12 $SHA_OTHER|merge acme/widgets#13 $SHA_HEAD|merge acme/gadgets#12 $SHA_HEAD|teardown acme/widgets#12 $SHA_HEAD" \
    "$(live | jq -r '[.side_effects[] | "\(.action) \(.target) \(.verified_head)"] | join("|")')"
# Any other write leaves Side effects as it was: an update that keeps the
# link, and a merged row written again (no link to clear).
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$LINKED" --argjson se "$SE_ALL" '.holdings = [$h] | .side_effects = $se')"
holding alpha "{\"verified_head\": \"$SHA_HEAD\", \"branch\": \"feat/y\"}" > "$T/kept.json"
hw --topic alpha --row-file "$T/kept.json" >/dev/null 2>"$T/err"; eq "an update that keeps the link exits 0" 0 $?
eq "  ... and drops no Side effects row" 6 "$(live | jq '.side_effects | length')"
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$(cat "$T/cleared.json")" --argjson se "$SE_ALL" '.holdings = [$h] | .side_effects = $se')"
hw --topic alpha --row-file "$T/cleared.json" >/dev/null 2>"$T/err"; eq "a merged row written again exits 0" 0 $?
eq "  ... and drops no Side effects row" 6 "$(live | jq '.side_effects | length')"

echo "== deferrals and the session =="
DEFERRALS='[{"deferral":"a","reason":"r","raised":"2026-09-25T10:00Z","disposition":"filed #40"},
            {"deferral":"b","reason":"r","raised":"2026-09-25T10:00Z","disposition":"closed: moot"},
            {"deferral":"c","reason":"r","raised":"2026-09-25T10:00Z","disposition":"carried 2026-09-26T08:30Z: later"}]'
S=coordinate-roadmap-plugin-system-20260926T080000Z
db_init; seed_session "$S" "$(record_json roadmap plugin-system | jq -c --argjson d "$DEFERRALS" '.deferrals = $d')"
found_session "$S" "$(roadmap_vars plugin-system)"
slive() { session_state "$1"; }
bash "$H" --session "$S" --topic beta --row-file "$T/beta.json" >/dev/null 2>"$T/err"; eq "a session write exits 0" 0 $?
eq "before the first dispatch every deferral stays" "a b c" "$(slive "$S" | jq -r '.deferrals | map(.deferral) | join(" ")')"
log_to "$S" reconcile pick_facts; log_to "$S" pick_facts pick; log_to "$S" pick dispatch_check; log_to "$S" dispatch_check dispatch
bash "$H" --session "$S" --topic beta --row-file "$T/beta2.json" >/dev/null 2>"$T/err"; eq "a write after the first dispatch exits 0" 0 $?
eq "after it, filed and closed deferrals drop and carried stay" "c" "$(slive "$S" | jq -r '.deferrals | map(.deferral) | join(" ")')"
eq "the row still upserts" "beta" "$(slive "$S" | jq -r '.holdings | map(.worker) | join(" ")')"
eq "--read through the session" "feat/beta" "$(bash "$H" --session "$S" --topic beta --read | jq -r .branch)"
S2=coordinate-roadmap-plugin-system-20260926T090000Z
found_session "$S2" "$(roadmap_vars plugin-system)"
seed_session "$S2" "$(record_json roadmap plugin-system)"
log_end "$S"
bash "$H" --session "$S" --topic beta --row-file "$T/beta.json" >/dev/null 2>"$T/err"; eq "an ended run's session refuses the write" 10 $?
bash "$H" --session "$S2" --topic beta --row-file "$T/beta.json" >/dev/null 2>"$T/err"; eq "the live run's session writes" 0 $?
S=$S2
log_ev "$S" directed_transition '{"from":"dispatch","to":"wait"}'
bash "$H" --session "$S" --topic beta --row-file "$T/beta.json" >/dev/null 2>&1; eq "a directed transition in the run refuses the write" 10 $?
bash "$H" --session "$S" --topic beta --not-its acme/widgets#22 >/dev/null 2>&1; eq "  ... and --not-its" 10 $?
koto context exists "$S" coord/not_its.json && bad "  ... which keeps nothing" "$(koto context get "$S" coord/not_its.json)" || ok "  ... which keeps nothing"
S3=coordinate-roadmap-plugin-system-20260926T100000Z
log_new "$S3" "$(roadmap_vars plugin-system)"
log_end "$S2"
seed_session "$S3" "$(record_json roadmap plugin-system)"
bash "$H" --session "$S3" --list >/dev/null 2>"$T/err"; eq "a run with no found record is refused" 10 $?

echo "== discipline scope =="
SD=coordinate-discipline-ci-health-20260926T070000Z
db_init; seed_session "$SD" "$(record_json discipline ci-health)"
DH=(--scope discipline --name ci-health --repo "$REPO")
RS_SESSION=$SD bash "$H" "${DH[@]}" --skip-session-checks --topic beta --row-file "$T/beta.json" >/dev/null 2>"$T/err"; eq "a discipline write exits 0" 0 $?
eq "the rotation's record holds the row" "beta" "$(RS_SESSION=$SD bash "$H" "${DH[@]}" --list | jq -r 'map(.worker) | join(" ")')"
eq "  ... and nothing is written on GitHub" "" "$(gh_writes)"

echo "== a pushed head (PRD R17) =="
SH=coordinate-roadmap-plugin-system-20260926T180000Z
HEAD1=1111111111111111111111111111111111111111
HEAD2=2222222222222222222222222222222222222222
REC=$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" --argjson b "$(holding beta '{"unit": "Feature 3"}')" '.holdings = [$a, $b]')
db_init; seed_session "$SH" "$REC"
reset_calls
shw() { RS_SESSION=$SH bash "$H" "${W_RM[@]}" "$@"; }
shr() { RS_SESSION=$SH bash "$H" "${RM[@]}" "$@"; }
shw --topic alpha --pushed-head "$HEAD1" >/dev/null 2>"$T/err"; eq "--pushed-head sets alpha's head" 0 $?
eq "  ... --read prints it" "$HEAD1" "$(shr --topic alpha --read | jq -r .pushed_head)"
eq "  ... --list prints it beside its row only" "$HEAD1|null" "$(shr --list | jq -r 'map(.pushed_head) | map(tostring) | join("|")')"
eq "  ... and GitHub is never edited" "" "$(gh_writes)"
shr --topic beta --read | jq -c 'del(.pushed_head) | .pushed_head = $h' --arg h "$HEAD2" > "$T/beta-row.json"
shw --topic beta --row-file "$T/beta-row.json" >/dev/null 2>"$T/err"; eq "a row file may carry pushed_head" 0 $?
eq "  ... which lands beside the row, alpha's kept" "$HEAD1|$HEAD2" "$(koto context get "$SH" record/holdings | jq -r 'map(.pushed_head) | join("|")')"
shw --topic alpha --pushed-head nothex >/dev/null 2>"$T/err"; eq "a malformed head is refused" 65 $?
shw --topic gamma --pushed-head "$HEAD1" >/dev/null 2>"$T/err"; eq "a topic with no holding is refused" 65 $?

echo "== a named pull request that isn't the worker's (shirabe#3452) =="
NOT_ITS() { jq -c . "$KOTO_STORE/context/$SH/coord/not_its.json" 2>/dev/null; }
adds() { grep -c "context add $SH coord/not_its.json" "$KOTO_STORE/calls"; }
ROWS_BEFORE=$(koto context get "$SH" record/holdings)
P20='{"worker":"beta","repo":"acme/widgets","number":20}'
OUT=$(shw --topic beta --not-its https://github.com/acme/widgets/pull/20 2>"$T/err"); rc=$?
eq "--not-its keeps the pull request against that worker, and prints the session" "0 $SH" "$rc $OUT"
eq "  ... as {worker, repo, number}" "[$P20]" "$(NOT_ITS)"
N=$(adds)
shw --topic beta --not-its Acme/Widgets#20 >/dev/null 2>"$T/err"; rc=$?
eq "the same one again, by owner/repo#n in another case, writes nothing" "0 [$P20] $N" "$rc $(NOT_ITS) $(adds)"
shw --topic beta --not-its '[#21](https://github.com/acme/gadgets/pull/21)' >/dev/null 2>"$T/err"; rc=$?
eq "a Markdown link is read as its URL, and the first is kept" "0 [$P20,{\"worker\":\"beta\",\"repo\":\"acme/gadgets\",\"number\":21}]" "$rc $(NOT_ITS)"
shw --topic alpha --not-its acme/widgets#20 >/dev/null 2>"$T/err"; rc=$?
eq "another worker's is an entry of its own" '0 ["beta 20","beta 21","alpha 20"]' "$rc $(NOT_ITS | jq -c 'map("\(.worker) \(.number)")')"
WAS=$(NOT_ITS)
for bad in '#20' 20 'acme/widgets' 'https://github.com/acme/widgets/issues/20' ''; do
    shw --topic beta --not-its "$bad" >/dev/null 2>"$T/err"; eq "'$bad' is refused" 65 $?
done
shw --topic gamma --not-its acme/widgets#20 >/dev/null 2>"$T/err"; eq "a topic no holding has is refused" 65 $?
grep -q "no holding's Worker is gamma" "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
shw --not-its acme/widgets#20 >/dev/null 2>&1; eq "without --topic it is a usage error" 64 $?
shw --topic beta --not-its acme/widgets#20 --read >/dev/null 2>&1; eq "  ... as it is with another mode" 64 $?
KOTO_FAIL_ADD=coord/not_its.json shw --topic beta --not-its acme/widgets#22 >/dev/null 2>"$T/err"; eq "a write that fails exits 11" 11 $?
eq "  ... and none of these changed the key" "$WAS" "$(NOT_ITS)"
printf '{"worker": "beta"}' | koto context add "$SH" coord/not_its.json
shw --topic beta --not-its acme/widgets#22 >/dev/null 2>"$T/err"; eq "a key that isn't a list is never overwritten" "2 {\"worker\":\"beta\"}" "$? $(NOT_ITS)"
eq "the record's rows are untouched" "$ROWS_BEFORE" "$(koto context get "$SH" record/holdings)"
eq "  ... and GitHub is never edited" "" "$(gh_writes)"

echo "== a worker identity kept beside its row =="
# niwa's identity for a holding's worker (dispatch-worker.sh --identity),
# kept beside the row the way a pushed head is: cleaned to the members that
# hold their shape, read back with the row, replaced whole, and cleared by {}.
DIDA=5d0c1a2b-''3c4d-4e5f-8a6b-7c8d9e0f1a2b
jq -nc --arg d "$DIDA" '{dispatch_id: $d, session_name: "alpha-0000abcd", instance_name: "ws+alpha-''0000abcd",
    session_id: "9f8e7d6c-''5b4a-4321-9876-543210fedcba", workspace_root: "/ws", extra: "x"}' > "$T/id-alpha.json"
ROWS_BEFORE=$(koto context get "$SH" record/holdings | jq -c 'map(del(.identity))')
shw --topic alpha --identity "$T/id-alpha.json" >/dev/null 2>"$T/err"; eq "--identity sets alpha's identity" 0 $?
eq "  ... --read prints it, its extra member dropped" "$DIDA alpha-0000abcd ws+alpha-""0000abcd /ws null" \
    "$(shr --topic alpha --read | jq -r '.identity | "\(.dispatch_id) \(.session_name) \(.instance_name) \(.workspace_root) \(.extra)"')"
eq "  ... --list prints it beside its row only" "$DIDA|null" "$(shr --list | jq -r 'map(.identity.dispatch_id) | map(tostring) | join("|")')"
eq "  ... the pushed heads are kept" "$HEAD1|$HEAD2" "$(shr --list | jq -r 'map(.pushed_head) | join("|")')"
eq "  ... and no row cell changed" "$ROWS_BEFORE" "$(koto context get "$SH" record/holdings | jq -c 'map(del(.identity))')"
eq "  ... nor was GitHub edited" "" "$(gh_writes)"
jq -nc '{dispatch_id: "not-a-uuid", session_name: "Bad Name", workspace_root: "relative", session_id: "9f8e7d6c-''5b4a-4321-9876-543210fedcba"}' > "$T/id-bad.json"
shw --topic alpha --identity "$T/id-bad.json" >/dev/null 2>"$T/err"; eq "an identity with malformed members is written" 0 $?
eq "  ... keeping only the members that hold their shape, the earlier ones replaced" '["session_id"]' \
    "$(shr --topic alpha --read | jq -c '.identity | keys')"
jq -nc --arg d "$DIDA" '{dispatch_id: ($d + "\n"), session_name: "alpha-0000abcd\n", instance_name: "ws+alpha-''0000abcd\n",
    workspace_root: "/ws\n", session_id: "9f8e7d6c-''5b4a-4321-9876-543210fedcba\n"}' > "$T/id-nl.json"
shw --topic alpha --identity "$T/id-nl.json" >/dev/null 2>"$T/err"; eq "an identity whose members end in a newline is written" 0 $?
eq "  ... dropping every one of them" '{}' "$(shr --topic alpha --read | jq -c '.identity // {}')"
shr --topic beta --read | jq -c --arg d "$DIDA" 'del(.pushed_head) | .identity = {dispatch_id: $d}' > "$T/beta-id.json"
shw --topic beta --row-file "$T/beta-id.json" >/dev/null 2>"$T/err"; eq "a row file may carry identity" 0 $?
eq "  ... which lands beside the row, as --identity keeps it" "$DIDA $DIDA" \
    "$(shr --topic beta --read | jq -r .identity.dispatch_id) $(koto context get "$SH" record/holdings | jq -r .[1].identity.dispatch_id)"
echo '{}' > "$T/id-none.json"
shw --topic alpha --identity "$T/id-none.json" >/dev/null 2>"$T/err"; eq "{} clears alpha's identity" 0 $?
eq "  ... --read prints none, beta's kept" "null $DIDA" "$(shr --topic alpha --read | jq -c .identity) $(shr --topic beta --read | jq -r .identity.dispatch_id)"
echo '"x"' > "$T/id-str.json"
shw --topic alpha --identity "$T/id-str.json" >/dev/null 2>"$T/err"; eq "an identity that isn't an object is refused" 65 $?
shw --topic gamma --identity "$T/id-alpha.json" >/dev/null 2>"$T/err"; eq "an identity for a topic with no holding is refused" 65 $?
shw --topic alpha --identity "$T/no-such.json" >/dev/null 2>"$T/err"; eq "an identity file that can't be read is a usage error" 64 $?

echo "== --by-session: the holding a report's sender keeps =="
# A report names its unit by its sender: the niwa session name a holding's
# kept identity carries. One match prints the worker; none (no identity, or
# another name) exits 1; two exit 3, naming both. The name is data.
jq -nc '{session_name: "alpha-0000abcd"}' > "$T/id-sa.json"
jq -nc '{session_name: "beta-0000abcd"}' > "$T/id-sb.json"
shw --topic alpha --identity "$T/id-sa.json" >/dev/null 2>"$T/err"
shw --topic beta --identity "$T/id-sb.json" >/dev/null 2>"$T/err"
reset_calls
OUT=$(shr --by-session alpha-0000abcd 2>"$T/err"); RC=$?
eq "a session name one holding keeps prints its worker" "0 alpha" "$RC $OUT"
OUT=$(shr --by-session gamma-0000abcd 2>"$T/err"); RC=$?
eq "a name no holding keeps exits 1, printing nothing" "1 " "$RC $OUT"
OUT=$(shr --by-session 'alpha-0000....' 2>"$T/err"); RC=$?
eq "a name holding regex characters matches only itself" "1 " "$RC $OUT"
eq "  ... nor was GitHub edited" "" "$(gh_writes)"
shw --topic beta --identity "$T/id-none.json" >/dev/null 2>"$T/err"
OUT=$(shr --by-session beta-0000abcd 2>"$T/err"); RC=$?
eq "a holding with no kept identity never matches" "1 " "$RC $OUT"
shw --topic beta --identity "$T/id-sa.json" >/dev/null 2>"$T/err"
OUT=$(shr --by-session alpha-0000abcd 2>"$T/err"); RC=$?
eq "two holdings keeping the name exit 3, printing nothing" "3 " "$RC $OUT"
grep -qF 'alpha, beta' "$T/err"; eq "  ... and say which on stderr" 0 $?
shr --by-session alpha-0000abcd --topic alpha >/dev/null 2>&1; eq "--by-session with a topic is a usage error" 64 $?
shr --by-session '' >/dev/null 2>&1; eq "an empty name is a usage error" 64 $?

echo "== stranded (PRD R15; shirabe#732) =="
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" --argjson b "$(holding beta '{"return_path": "leg req_1:deliver"}')" \
    --argjson c "$(holding gamma '{"dispatch_status": "dispatching"}')" '.holdings = [$a, $b, $c]')"
hw --topic beta --strand >/dev/null 2>"$T/err"; eq "--strand refuses a holding off the message path" 65 $?
grep -q 'only a holding on the message path is stranded' "$T/err" && ok "  ... and says why" || bad "  ... and says why" "$(cat "$T/err")"
# A leg-bound holding is stranded once koto shows its leg ended with no
# success (shirabe#3259); beta's is on req_1:deliver.
leg_view() { # leg_view <request_state> <disposition> <result status>
    mkdir -p "$KOTO_STORE/requests"
    jq -nc --arg r "$1" --arg d "$2" --arg s "${3-}" '{request_id: "req_1", request_state: $r,
        legs: {deliver: {name: "deliver", disposition: $d, result: (if $s == "" then null else {status: $s} end)}}}' >"$KOTO_STORE/requests/req_1.json"
}
leg_view open open ""
hw --topic beta --strand >/dev/null 2>"$T/err"; eq "--strand refuses one whose leg is still open" 65 $?
leg_view open resolved success
hw --topic beta --strand >/dev/null 2>"$T/err"; eq "  ... or holds a success" 65 $?
leg_view closed resolved success
hw --topic beta --strand >/dev/null 2>"$T/err"; eq "  ... or holds a success on a closed request" 65 $?
# A success the wait took in never arrives again; the row's #12 decides then.
SEEDED=$(live)
pr12() { db '.prs = [{repo: "acme/widgets", number: 12, title: "t", body: "", state: $s, isDraft: false, isCrossRepository: false,
    baseRefName: "main", headRefName: "feat/x", headRefOid: "1111111111111111111111111111111111111111", author: "alice"}]' --arg s "$1"; }
printf 'req_9:deliver\n' | koto context add "$SR" taken_legs
hw --topic beta --strand >/dev/null 2>"$T/err"; eq "  ... or when another leg's success was taken in" 65 $?
printf 'req_9:deliver\nreq_1:deliver\n' | koto context add "$SR" taken_legs
pr12 MERGED
hw --topic beta --strand >/dev/null 2>"$T/err"; eq "--strand refuses one whose success was taken in and is merged" "65 1" "$? $(grep -c 'its pull request acme/widgets#12 is merged' "$T/err")"
pr12 OPEN
hw --topic beta --strand >/dev/null 2>"$T/err"; eq "--strand marks one whose success was taken in, its pull request open" 0 $?
rm -f "$KOTO_STORE/context/$SR/taken_legs"
seed "$SEEDED"
SEEDED=$(live)
for v in "open resolved failure" "closed open "; do
    # shellcheck disable=SC2086 # three words, the last of them empty on purpose
    leg_view ${v% } ${v##*[a-z]}
    hw --topic beta --strand >/dev/null 2>"$T/err"; eq "--strand marks a leg-bound holding whose leg ended with no success (${v% })" 0 $?
    eq "  ... stranded, its Return path as it was" "stranded leg req_1:deliver" "$(live | jq -r '.holdings[] | select(.worker == "beta") | "\(.dispatch_status) \(.return_path)"')"
    seed "$SEEDED"
done
rm -f "$KOTO_STORE/requests/req_1.json"
hw --topic gamma --strand >/dev/null 2>"$T/err"; eq "--strand refuses a holding that isn't dispatched" 65 $?
hw --topic nobody --strand >/dev/null 2>"$T/err"; eq "--strand refuses a topic with no holding" 65 $?
SNAP=$(session_snapshot "$SR")
hw --topic alpha --retire >/dev/null 2>"$T/err"; eq "--retire refuses a holding that isn't stranded" 65 $?
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
hw --topic alpha --strand >/dev/null 2>"$T/err"; eq "--strand marks a message-path holding" 0 $?
eq "  ... stranded, the rest of the row as it was" "stranded message feat/x" "$(live | jq -r '.holdings[0] | "\(.dispatch_status) \(.return_path) \(.branch)"')"
: >"$KOTO_STORE/calls"
hw --topic alpha --retire >/dev/null 2>"$T/err"; eq "--retire removes a stranded row" 0 $?
eq "  ... and only it" "beta gamma" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
eq "  ... and abandons no request (shirabe#1833)" "" "$(grep 'request abandon-request' "$KOTO_STORE/calls")"
hw --strand >/dev/null 2>&1; eq "--strand without --topic is a usage error" 64 $?

echo "== retired after a removed teardown (shirabe#1593) =="
# A stand-in for teardown-pass.sh: it logs each call and answers its check
# with the exit code in $T/check.rc (0 confirmed, 1 not), the reason on stderr.
# When $T/check.msg holds a line, it prints that line on stdout, the way the
# real check prints its confirmed reason.
CHECK="$T/teardown-pass-check.sh"
cat >"$CHECK" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$CHECK_LOG"
rc=$(cat "$CHECK_RC")
[ -s "$CHECK_MSG" ] && cat "$CHECK_MSG"
[ "$rc" = 0 ] || echo "teardown-pass: teardown-incomplete: niwa still lists the instance" >&2
exit "$rc"
EOF
chmod +x "$CHECK"
export CHECK_LOG="$T/check.log" CHECK_RC="$T/check.rc" CHECK_MSG="$T/check.msg"
: >"$CHECK_MSG"
hr() { STATE_HOLDING_TEARDOWN_PASS=$CHECK hw "$@"; }
MERGED='{"return_path": "leg req_9:work-on", "entry_point": "/shirabe:work-on", "verified_head": "3333333333333333333333333333333333333333", "pull_request": ""}'
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" \
    --argjson b "$(holding beta '{"return_path": "leg req_8:work-on", "entry_point": "/shirabe:work-on"}')" \
    --argjson c "$(holding gamma "$MERGED")" '.holdings = [$a, $b, $c]')"
: >"$CHECK_LOG"
echo 0 >"$CHECK_RC"
SNAP=$(session_snapshot "$SR")
hr --topic beta --retire >/dev/null 2>"$T/err"; eq "--retire refuses a live leg-bound holding" 65 $?
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
# Its check is asked (an unmerged row may be one torn down outside the run,
# shirabe#1196), and confirms no removed teardown.
grep -q 'confirms no removed teardown' "$T/err" && ok "  ... and names the missing removed teardown" \
    || bad "  ... and names the missing removed teardown" "$(cat "$T/err")"
: >"$CHECK_LOG"
echo 1 >"$CHECK_RC"
hr --topic gamma --retire >/dev/null 2>"$T/err"; eq "--retire refuses a merged leg-bound holding with no confirmed removed teardown" 65 $?
grep -q 'niwa still lists the instance' "$T/err" && ok "  ... and says why" || bad "  ... and says why" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
eq "  ... the check asked of its topic in the run's session" "check --session $SR --topic gamma" "$(head -1 "$CHECK_LOG")"
echo 0 >"$CHECK_RC"
W0=$(live | jq -r .written)
hr --topic gamma --retire >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "--retire removes a merged leg-bound holding whose teardown is confirmed" \
    || bad "--retire removes a merged leg-bound holding whose teardown is confirmed" "exit $rc: $(cat "$T/err")"
eq "  ... and only it" "alpha beta" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
# The record step after destroy waits for a newer written time (shirabe#1148):
# the retire's own write must carry one.
[ "$(live | jq -r .written)" != "$W0" ] && ok "  ... and the retire carries a new written time" \
    || bad "  ... and the retire carries a new written time" "still $W0"
eq "  ... the write goes to the session, nothing to GitHub" "" "$(gh_writes)"

echo "== retired after a teardown outside the run (shirabe#1196) =="
# A unit whose pull request a person merged outside the run's land path keeps
# a dispatched row that never reads as merged. Once the check confirms its
# removed teardown, the reason starting with the marker, the row goes and an
# entry says the teardown was not the run's own; without the marker, or
# unconfirmed, it stays.
OUTSIDE_ENTRY="retired after a teardown that was not this run's own: its instance and job were removed outside the run's teardown pass, which archived only what survived and removed nothing."
# dbpr <n> <state> [branch]: a same-repository pull request from the branch
# (feat/x) into main. A merged one carries its merge commit, time and merger.
dbpr() { db '.prs += [{repo: "acme/widgets", number: ($n | tonumber), state: $s, isDraft: false, isCrossRepository: false,
    baseRefName: "main", headRefName: $b, headRefOid: "3333333333333333333333333333333333333333", title: "t", body: "", author: "alice"}
    + (if $s == "MERGED" then {mergeCommit: "4444444444444444444444444444444444444444", mergedAt: "2026-12-01T10:00:00Z", mergedBy: "alice"} else {} end)]' \
    --arg n "$1" --arg s "$2" --arg b "${3:-feat/x}"; }
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" \
    --argjson d "$(holding delta '{"return_path": "leg req_7:work-on", "entry_point": "/shirabe:work-on", "pull_request": "[#768](https://github.com/acme/widgets/pull/768)"}')" \
    --argjson g "$(holding gamma "$MERGED")" '.holdings = [$a, $d, $g]')"
# GitHub has delta's #768 closed and the branch's #12 merged: none open.
dbpr 768 CLOSED; dbpr 12 MERGED
: >"$CHECK_LOG"
: >"$CHECK_MSG"
SNAP=$(session_snapshot "$SR")
echo 1 >"$CHECK_RC"
hr --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses a dispatched holding whose teardown check doesn't confirm" 65 $?
grep -q 'niwa still lists the instance' "$T/err" && ok "  ... and says why" || bad "  ... and says why" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
eq "  ... the check asked of its topic in the run's session" "check --session $SR --topic delta" "$(head -1 "$CHECK_LOG")"
echo 0 >"$CHECK_RC"
echo "teardown-pass: teardown-confirmed: the instance and the job are gone and the archive is whole" >"$CHECK_MSG"
hr --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses a dispatched holding whose confirmed teardown isn't a removed one" 65 $?
grep -q 'confirms no removed teardown' "$T/err" && ok "  ... and says why" || bad "  ... and says why" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
echo "teardown-pass: teardown-confirmed: removed outside the run: the instance and the job were already gone, and the run's removed pass archived what survived; the archive is whole" >"$CHECK_MSG"
: >"$KOTO_STORE/calls"
hr --topic delta --retire >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "--retire removes a dispatched holding whose worker was torn down outside its own teardown pass" \
    || bad "--retire removes a dispatched holding whose worker was torn down outside its own teardown pass" "exit $rc: $(cat "$T/err")"
eq "  ... and only it" "alpha gamma" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
# A leg-bound row's request is abandoned, and the entry says the leg was
# released (shirabe#1833). It says nothing about a merge: this check's reason
# doesn't say nothing merged, and a row never marked merged may have merged
# outside the land path.
grep -q '^request abandon-request req_7 ' "$KOTO_STORE/calls" && ok "  ... and abandons its leg's request req_7" \
    || bad "  ... and abandons its leg's request req_7" "$(grep request "$KOTO_STORE/calls")"
eq "  ... and leaves an entry saying the teardown was not the run's own" \
    "entry|Holding delta (unit $(holding delta | jq -r .unit)) $OUTSIDE_ENTRY The retirement released its leg req_7:work-on." \
    "$(koto context get "$SR" record/entries/000001 | jq -r '"\(.kind)|\(.text)"')"
hr --topic gamma --retire >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "--retire removes a merged holding whose removed teardown outside the run is confirmed" \
    || bad "--retire removes a merged holding whose removed teardown outside the run is confirmed" "exit $rc: $(cat "$T/err")"
eq "  ... and only it" "alpha" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
grep -q '^request abandon-request req_9 ' "$KOTO_STORE/calls" && ok "  ... and abandons its leg's request req_9" \
    || bad "  ... and abandons its leg's request req_9" "$(grep request "$KOTO_STORE/calls")"
eq "  ... and leaves the same entry, with the leg released and no unmerged clause" \
    "entry|Holding gamma (unit $(holding gamma | jq -r .unit)) $OUTSIDE_ENTRY The retirement released its leg req_9:work-on." \
    "$(koto context get "$SR" record/entries/000002 | jq -r '"\(.kind)|\(.text)"')"
eq "  ... the writes go to the session, nothing to GitHub" "" "$(gh_writes)"
# An abandon that fails doesn't undo the retirement: the row still goes, the
# exit is 0, and stderr and the entry say how to release the leg by hand.
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" \
    --argjson e "$(holding epsilon '{"return_path": "leg req_5:work-on", "entry_point": "/shirabe:work-on"}')" '.holdings = [$a, $e]')"
dbpr 12 CLOSED
: >"$KOTO_STORE/calls"
KOTO_ABANDON_FAIL=1 hr --topic epsilon --retire >/dev/null 2>"$T/err"; rc=$?
eq "--retire whose leg's abandon fails still exits 0" 0 "$rc"
eq "  ... and the row is gone" "alpha" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
grep -q '^request abandon-request req_5 ' "$KOTO_STORE/calls" && ok "  ... and the abandon was asked" \
    || bad "  ... and the abandon was asked" "$(grep request "$KOTO_STORE/calls")"
grep -q '^state-holding: .*req_5' "$T/err" && ok "  ... and stderr names the request" || bad "  ... and stderr names the request" "$(cat "$T/err")"
eq "  ... and the entry says the release failed and how to finish it" \
    "entry|Holding epsilon (unit $(holding epsilon | jq -r .unit)) $OUTSIDE_ENTRY The release of its leg req_5:work-on failed; abandon it with koto request abandon-request req_5." \
    "$(koto context get "$SR" record/entries/000001 | jq -r '"\(.kind)|\(.text)"')"
# A row removed outside the run whose pull request is still open stays:
# a merge could still land after the retirement (exit 65, the row kept).
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" \
    --argjson e "$(holding epsilon '{"return_path": "leg req_5:work-on", "entry_point": "/shirabe:work-on"}')" '.holdings = [$a, $e]')"
dbpr 12 MERGED; dbpr 13 OPEN
SNAP=$(session_snapshot "$SR")
: >"$KOTO_STORE/calls"
hr --topic epsilon --retire >/dev/null 2>"$T/err"; eq "--retire refuses a row removed outside the run whose pull request is open" 65 $?
grep -q 'acme/widgets#13 is still open' "$T/err" && ok "  ... and names it" || bad "  ... and names it" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
eq "  ... and no leg was released" "" "$(grep request "$KOTO_STORE/calls")"
: >"$CHECK_MSG"

echo "== retired after a unit that ended with no pull request (shirabe#1075) =="
# The run's own teardown pass tore the unit down, and its check confirms it
# with a reason that ends saying nothing of it merged and naming the handoff
# (a `pr none` verdict). The row goes, merged or not; a leg-bound one's
# request is abandoned with the handoff link in its rationale, and the entry
# says the unit ended with no pull request. A confirmed reason without the
# ending still retires only a merged row.
HLINK="https://github.com/acme/widgets/issues/591#issuecomment-1005"
NOPR_ENTRY="retired after its teardown pass: the unit ended with no pull request merged, and its handoff comment is on its issue."
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" \
    --argjson z "$(holding zeta '{"return_path": "leg req_6:work-on", "entry_point": "/shirabe:work-on", "branch": ""}')" \
    --argjson e "$(holding eta '{"branch": ""}')" '.holdings = [$a, $z, $e]')"
SNAP=$(session_snapshot "$SR")
echo 0 >"$CHECK_RC"
echo "teardown-pass: teardown-confirmed: the instance and the job are gone and the archive is whole" >"$CHECK_MSG"
hr --topic zeta --retire >/dev/null 2>"$T/err"; eq "--retire refuses an unmerged holding whose confirmed teardown doesn't say nothing merged" 65 $?
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
echo "teardown-pass: teardown-confirmed: the instance and the job are gone and the archive is whole; no pull request of it merged; handoff $HLINK" >"$CHECK_MSG"
echo 1 >"$CHECK_RC"
hr --topic zeta --retire >/dev/null 2>"$T/err"; eq "--retire refuses one whose teardown isn't confirmed" 65 $?
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
echo 0 >"$CHECK_RC"
: >"$KOTO_STORE/calls"
hr --topic zeta --retire >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "--retire removes a leg-bound holding that ended with no pull request" \
    || bad "--retire removes a leg-bound holding that ended with no pull request" "exit $rc: $(cat "$T/err")"
eq "  ... and only it" "alpha eta" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
eq "  ... and abandons its leg's request with the handoff link as the rationale" \
    "request abandon-request req_6 --rationale zeta was retired after its unit ended with no pull request; handoff $HLINK" \
    "$(grep '^request abandon-request' "$KOTO_STORE/calls")"
eq "  ... and its entry says the unit ended with no pull request" \
    "entry|Holding zeta (unit $(holding zeta | jq -r .unit)) $NOPR_ENTRY The retirement released its leg req_6:work-on." \
    "$(koto context get "$SR" record/entries/000001 | jq -r '"\(.kind)|\(.text)"')"
: >"$KOTO_STORE/calls"
hr --topic eta --retire >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "--retire removes a message-path holding that ended with no pull request" \
    || bad "--retire removes a message-path holding that ended with no pull request" "exit $rc: $(cat "$T/err")"
eq "  ... abandoning nothing" "" "$(grep 'request abandon-request' "$KOTO_STORE/calls")"
eq "  ... with the entry alone" "entry|Holding eta (unit $(holding eta | jq -r .unit)) $NOPR_ENTRY" \
    "$(koto context get "$SR" record/entries/000002 | jq -r '"\(.kind)|\(.text)"')"
: >"$CHECK_MSG"

echo "== a report holding (result kind, shirabe#1270) =="
# A holding carries a result kind, `pr` (the default, never written) or
# `report`. --result-kind sets it beside the row; a report row is sealed by its
# handoff comment alone, so --retire confirms it with no pull request on the
# row, and --check-row says its row is gone once it is retired. A report row
# that has since linked a pull request is refused until put back to `pr`.
REPORT_ENTRY="retired after its teardown pass: the unit ended as a report, and its handoff comment is on GitHub."
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" \
    --argjson r "$(holding rho '{"branch": "", "pull_request": ""}')" '.holdings = [$a, $r]')"
eq "a row has no result kind to begin with" "" "$(h --topic rho --read | jq -r '.result_kind // ""')"
hw --topic rho --result-kind bogus >/dev/null 2>&1; eq "--result-kind refuses a kind that isn't pr or report" 64 $?
hw --topic rho --result-kind report >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "--result-kind report sets the kind" || bad "--result-kind report sets the kind" "exit $rc: $(cat "$T/err")"
eq "  ... --read prints it" "report" "$(h --topic rho --read | jq -r '.result_kind')"
eq "  ... --list prints it" "report" "$(h --list | jq -r '.[] | select(.worker == "rho") | .result_kind')"
eq "  ... and the other row has none" "" "$(h --topic alpha --read | jq -r '.result_kind // ""')"
eq "  ... and its other cells are as they were" "$(holding rho '{"branch": "", "pull_request": ""}')" "$(h --topic rho --read | jq -c 'del(.result_kind)')"
hw --topic nobody --result-kind report >/dev/null 2>&1; eq "--result-kind refuses a topic with no row" 65 $?
echo 0 >"$CHECK_RC"
echo "teardown-pass: teardown-confirmed: the instance and the job are gone and the archive is whole; no pull request of it merged; handoff $HLINK" >"$CHECK_MSG"
h --topic rho --check-row >/dev/null 2>&1; eq "--check-row says a report row stands while it does" 1 $?
hr --topic rho --retire >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "--retire removes a report row with no pull request on it" \
    || bad "--retire removes a report row with no pull request on it" "exit $rc: $(cat "$T/err")"
eq "  ... and only it" "alpha" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
eq "  ... and its entry says the unit ended as a report" \
    "entry|Holding rho (unit $(holding rho | jq -r .unit)) $REPORT_ENTRY" \
    "$(for N in 1 2 3 4 5 6 7 8; do koto context get "$SR" "record/entries/$(printf '%06d' "$N")" 2>/dev/null | jq -r '"\(.kind)|\(.text)"'; done | grep -F 'Holding rho' | tail -1)"
h --topic rho --check-row >/dev/null 2>&1; eq "--check-row says it is gone once retired" 0 $?
# A row written with the kind in its row file keeps it, and `pr` writes none.
ROWF="$T/rho-row.json"
holding sigma '{"branch": "", "pull_request": "", "result_kind": "report"}' >"$ROWF"
hw --topic sigma --row-file "$ROWF" >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "a row file carrying result_kind report is written" || bad "a row file carrying result_kind report is written" "exit $rc: $(cat "$T/err")"
eq "  ... and read back as a report" "report" "$(h --topic sigma --read | jq -r '.result_kind')"
holding sigma '{"branch": "", "pull_request": "", "result_kind": "pr"}' >"$ROWF"
hw --topic sigma --row-file "$ROWF" >/dev/null 2>&1
eq "  ... and a row file saying pr leaves no kind" "" "$(h --topic sigma --read | jq -r '.result_kind // ""')"
holding sigma '{"branch": "", "pull_request": "", "result_kind": "other"}' >"$ROWF"
hw --topic sigma --row-file "$ROWF" >/dev/null 2>&1; eq "  ... and an unknown kind is refused" 65 $?
# A report unit that expects a pull request can't be a report.
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" \
    --argjson m "$(holding mu "$MERGED")" '.holdings = [$a, $m]')"
hw --topic mu --result-kind report >/dev/null 2>"$T/err"; eq "--result-kind report refuses a row with a verified head" 65 $?
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" \
    --argjson r "$(holding rho '{"branch": "", "pull_request": "", "result_kind": "report", "verified_head": "3333333333333333333333333333333333333333"}')" '.holdings = [$a, $r]')"
SNAP=$(session_snapshot "$SR")
hr --topic rho --retire >/dev/null 2>"$T/err"; eq "--retire refuses a report row that holds a verified head" 65 $?
grep -q 'result kind back to pr' "$T/err" && ok "  ... and says to put the kind back" || bad "  ... and says to put the kind back" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
: >"$CHECK_MSG"

echo "== a dispatch-failed holding retired (shirabe#1612) =="
# A failed launch's row goes through --retire only when no worker exists for
# its topic: niwa's listing reads its worker gone (worker-join.sh
# wj_liveness), and no unfinished Claude job carries its session name. Either
# one found refuses it, and a listing that reads unknown (failed, not JSON,
# two rows pairing) exits 2 and writes nothing. The runs start in a stand-in workspace root, with
# stand-ins for niwa's listing and the Claude job directory.
WS="$T/ws"
mkdir -p "$WS/.niwa" "$T/claude/jobs"
: >"$WS/.niwa/workspace.toml"
NIWA_OUT="$T/niwa-list.json" NIWA_FAIL="$T/niwa-fail"
cat >"$T/niwa-stand-in.sh" <<'EOF'
#!/usr/bin/env bash
[ -e "$NIWA_FAIL" ] && { echo "niwa: cannot read the instances" >&2; exit 1; }
cat "$NIWA_OUT"
EOF
chmod +x "$T/niwa-stand-in.sh"
hf() { (cd "$WS" && export NIWA="$T/niwa-stand-in.sh" NIWA_OUT NIWA_FAIL DC_CLAUDE_HOME="$T/claude" && hw "$@"); }
job() { mkdir -p "$T/claude/jobs/$1" && jq -nc --arg n "$2" --arg s "$3" '{name: $n, state: $s}' >"$T/claude/jobs/$1/state.json"; }
rawjob() { mkdir -p "$T/claude/jobs/$1" && printf '%s' "$2" >"$T/claude/jobs/$1/state.json"; }
nojob() { rm -rf "$T/claude/jobs/$1"; }
seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" --argjson d "$(holding delta '{"dispatch_status": "dispatch-failed"}')" \
    --argjson g "$(holding gamma '{"dispatch_status": "stranded"}')" '.holdings = [$a, $d, $g]')"
echo '[{"name": "tsuku+delta", "session_name": "delta-0123abcd", "path": "/ws/tsuku+delta"}]' >"$NIWA_OUT"
SNAP=$(session_snapshot "$SR")
hf --topic delta --strand >/dev/null 2>"$T/err"; eq "--strand still refuses a dispatch-failed holding" 65 $?
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses a dispatch-failed holding while niwa lists its session" 65 $?
grep -q "niwa lists delta's session delta-0123abcd" "$T/err" && ok "  ... and says why" || bad "  ... and says why" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
: >"$NIWA_FAIL"
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire of a dispatch-failed holding exits 2 when niwa's listing can't be read" 2 $?
grep -q "listing-failed), so delta's worker can't be ruled out" "$T/err" && ok "  ... reading it unknown, not gone" || bad "  ... reading it unknown, not gone" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
rm -f "$NIWA_FAIL"
# worker-join.sh wj_liveness reads these unknown too: never gone.
echo 'not json' >"$NIWA_OUT"
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire of a dispatch-failed holding exits 2 when niwa's listing isn't JSON" 2 $?
grep -q "listing-invalid" "$T/err" && ok "  ... naming why" || bad "  ... naming why" "$(cat "$T/err")"
echo '[{"name": "tsuku+delta", "session_name": "delta-0123abcd", "path": "/ws/tsuku+delta"},
       {"name": "tsuku+delta-b", "session_name": "delta-89abcdef", "path": "/ws/tsuku+delta-b"}]' >"$NIWA_OUT"
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire of a dispatch-failed holding exits 2 when two listing rows pair with it" 2 $?
grep -q "ambiguous" "$T/err" && ok "  ... naming why" || bad "  ... naming why" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
echo '[{"name": "tsuku+deltav2", "session_name": "deltav2-0123abcd", "path": "/ws/tsuku+deltav2"}]' >"$NIWA_OUT"
job 0a1b2c3d delta-89abcdef working
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses a dispatch-failed holding while an unfinished job carries its session" 65 $?
grep -q 'Claude job 0a1b2c3d carries delta' "$T/err" && ok "  ... and says why" || bad "  ... and says why" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
job 0a1b2c3d delta-89abcdef done
job 4e5f6a7b deltav2-0123abcd working
hf --topic delta --retire >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "--retire removes a dispatch-failed holding once no worker exists for it (a finished job, another topic's session)" \
    || bad "--retire removes a dispatch-failed holding once no worker exists for it (a finished job, another topic's session)" "exit $rc: $(cat "$T/err")"
eq "  ... and only it" "alpha gamma" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
eq "  ... and leaves an entry naming the topic" \
    "entry|Holding delta (unit $(holding delta | jq -r .unit)) retired: its dispatch failed, and no niwa session or unfinished Claude job exists for it." \
    "$(koto context get "$SR" record/entries/000001 | jq -r '"\(.kind)|\(.text)"')"
hw --topic gamma --retire >/dev/null 2>"$T/err"; eq "--retire of a stranded holding still writes no entry" 0 $?
koto context get "$SR" record/entries/000002 >/dev/null 2>&1; eq "  ... (no second entry)" 1 $?

echo "== a dispatch-failed holding's job check fails closed (shirabe#1612) =="
# Only done, stopped and failed count as finished, and a job state file whose
# name can't be read could be the topic's worker, so each one refuses.
seed "$(record_json roadmap plugin-system | jq -c --argjson d "$(holding delta '{"dispatch_status": "dispatch-failed"}')" '.holdings = [$d]')"
SNAP=$(session_snapshot "$SR")
job 0a1b2c3d delta-89abcdef idle
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses a dispatch-failed holding while a job carrying its session is idle" 65 $?
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
job 0a1b2c3d delta-89abcdef done
rawjob 5c6d7e8f 'not json'
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses a dispatch-failed holding while a job's state file isn't JSON" 65 $?
grep -q 'Claude job 5c6d7e8f has no readable name' "$T/err" && ok "  ... and says why" || bad "  ... and says why" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
rawjob 5c6d7e8f '{"state": "working"}'
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses a dispatch-failed holding while a job's state file has no name" 65 $?
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
nojob 5c6d7e8f

echo "== an unnamed job is ruled out by its own state, pid and cwd (shirabe#1937) =="
# niwa lists only deltav2's instance, at /ws/tsuku+deltav2. An unnamed job
# goes once its state file says it finished and its pid is gone, or once its
# cwd lies in an instance niwa lists for another session; any other refuses.
retire_seed() { seed "$(record_json roadmap plugin-system | jq -c --argjson d "$(holding delta '{"dispatch_status": "dispatch-failed"}')" '.holdings = [$d]')"; }
retire_seed
SNAP=$(session_snapshot "$SR")
rawjob 5c6d7e8f "{\"name\": null, \"state\": \"stopped\", \"pid\": $$}"
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses while an unnamed job reads stopped but its pid is still running" 65 $?
grep -q 'Claude job 5c6d7e8f has no readable name' "$T/err" && ok "  ... and says why" || bad "  ... and says why" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
rawjob 5c6d7e8f '{"name": null, "state": "working", "pid": null, "cwd": "/srv/elsewhere"}'
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses while an unnamed working job's cwd is in no instance niwa lists" 65 $?
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
rawjob 5c6d7e8f '{"name": null, "state": "working", "pid": null, "cwd": "/ws/tsuku+deltav2x/public/shirabe"}'
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses while an unnamed working job's cwd only shares a prefix with a listed instance" 65 $?
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
rawjob 5c6d7e8f '{"name": null, "state": "working", "pid": null, "cwd": "/ws/tsuku+deltav2/../tsuku+deltaother"}'
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses while an unnamed working job's cwd climbs out of a listed instance" 65 $?
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
rawjob 5c6d7e8f '{"name": null, "state": "working", "pid": null, "cwd": 7}'
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire refuses while an unnamed working job's cwd isn't a path" 65 $?
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
nojob 5c6d7e8f
rawjob 31e9216f '{"name": null, "state": "stopped", "pid": null, "cwd": "/ws/tsuku+epsilon"}'
hf --topic delta --retire >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "--retire rules out an unnamed job that is stopped with no pid (the issue's job)" \
    || bad "--retire rules out an unnamed job that is stopped with no pid (the issue's job)" "exit $rc: $(cat "$T/err")"
eq "  ... and the holding is gone" "" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
nojob 31e9216f
retire_seed
rawjob 5c6d7e8f '{"state": "working", "cwd": "/ws/tsuku+deltav2/public/shirabe"}'
hf --topic delta --retire >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "--retire rules out an unnamed working job whose cwd is in another session's listed instance" \
    || bad "--retire rules out an unnamed working job whose cwd is in another session's listed instance" "exit $rc: $(cat "$T/err")"
retire_seed
rawjob 5c6d7e8f '{"state": "working", "cwd": "/ws/tsuku+deltav2"}'
hf --topic delta --retire >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ok "  ... and one whose cwd is that instance's root" \
    || bad "  ... and one whose cwd is that instance's root" "exit $rc: $(cat "$T/err")"
nojob 5c6d7e8f

echo "== a dispatch-failed holding whose instance niwa left half made (shirabe#3040) =="
for st in half-made half-removed; do
    rm -rf "$T/claude/jobs"
    retire_seed
    jq -nc --arg s "$st" '[{name: "tsuku+delta-''0123abcd", path: "/ws/tsuku+delta-''0123abcd", state: $s}]' >"$NIWA_OUT"
    hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire removes it with only a $st instance listed" 0 $?
done
retire_seed
echo '[{"name": "tsuku+delta-''0123abcd", "path": "/ws/tsuku+delta-''0123abcd", "state": "being-made"}]' >"$NIWA_OUT"
hf --topic delta --retire >/dev/null 2>"$T/err"; eq "--retire exits 2 while niwa is still making its instance" 2 $?
grep -q "niwa is still making an instance for delta" "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
echo '[]' >"$NIWA_OUT"

echo "== a dispatch-failed holding retired through the session (shirabe#1612) =="
# Its own roadmap, so no other live run of the same record is in the way.
SF=coordinate-roadmap-retire-path-20260927T070000Z
seed_session "$SF" "$(record_json roadmap retire-path | jq -c --argjson d "$(holding delta '{"dispatch_status": "dispatch-failed"}')" '.holdings = [$d]')"
found_session "$SF" "$(roadmap_vars retire-path)"
(cd "$WS" && export NIWA="$T/niwa-stand-in.sh" NIWA_OUT NIWA_FAIL DC_CLAUDE_HOME="$T/claude" && bash "$H" --session "$SF" --topic delta --retire) >/dev/null 2>"$T/err"
eq "--retire through --session removes a dispatch-failed holding with no worker" 0 $?
eq "  ... and the row is gone" "" "$(session_state "$SF" | jq -r '.holdings | map(.worker) | join(" ")')"
eq "  ... and the session holds the entry" \
    "entry|Holding delta (unit $(holding delta | jq -r .unit)) retired: its dispatch failed, and no niwa session or unfinished Claude job exists for it." \
    "$(koto context get "$SF" record/entries/000001 | jq -r '"\(.kind)|\(.text)"')"

echo "== a retirement cut at each of its writes and run again =="
# Cut after each key it writes, and after its leg's release, then run again: it
# ends as a run that isn't cut does, the request abandoned once and the entry
# there once. A third run finds it retired and writes nothing.
. "$HERE/testdata/test_cut.sh"
retire_seed_leg() {
    seed "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding alpha)" \
        --argjson d "$(holding delta '{"return_path": "leg req_7:work-on", "entry_point": "/shirabe:work-on"}')" '.holdings = [$a, $d]')"
    dbpr 12 MERGED
    mkdir -p "$KOTO_STORE/requests"
    echo '{"request_id": "req_7", "request_state": "open"}' >"$KOTO_STORE/requests/req_7.json"
    : >"$KOTO_STORE/calls"
}
retire_cut() { RS_SESSION=$SR STATE_HOLDING_TEARDOWN_PASS=$CHECK cut_run after "$1" bash "$H" "${W_RM[@]}" --topic delta --retire; }
# What a real koto does on the abandon the stand-in only logs.
released() { ! grep -q '^request abandon-request req_7 ' "$KOTO_STORE/calls" || echo '{"request_id": "req_7", "request_state": "closed"}' >"$KOTO_STORE/requests/req_7.json"; }
entries() { (RS_SESSION=$SR bash "$HERE/state-entry.sh" "${RM[@]}" --list) | jq -r '.[].text'; }
# retired_once <case>: run it again, and once more.
retired_once() {
    released
    hr --topic delta --retire >/dev/null 2>"$T/err"; rc=$?
    released
    eq "$1 and run again: retired, its leg released once, its entry there once" \
        "0 alpha 1 Holding delta (unit $(holding delta | jq -r .unit)) $OUTSIDE_ENTRY The retirement released its leg req_7:work-on." \
        "$rc $(live | jq -r '.holdings | map(.worker) | join(" ")') $(grep -c '^request abandon-request req_7 ' "$KOTO_STORE/calls") $(entries)"
    SNAP=$(session_snapshot "$SR")
    OUT=$(hr --topic delta --retire 2>"$T/err"); rc=$?
    eq "  ... and a third run succeeds and writes nothing" "0 $SR $SNAP" "$rc $OUT $(session_snapshot "$SR")"
}
echo 0 >"$CHECK_RC"
echo "teardown-pass: teardown-confirmed: removed outside the run: the instance and the job were already gone, and the run's removed pass archived what survived; the archive is whole" >"$CHECK_MSG"
n=1
while [ "$n" -le 20 ]; do
    retire_seed_leg
    CUT_NTH=$n retire_cut 'koto context add *'
    cut_hit || break
    retired_once "cut after write $n"
    n=$((n + 1))
done
[ "$n" -ge 5 ] && ok "the cuts covered the trace's, the row's and the entry's writes" || bad "the cuts covered the trace's, the row's and the entry's writes" "$n: $(cat "$T/cut/err")"
eq "a run that isn't cut retires it the same way" "0 alpha" "$CUT_RC $(live | jq -r '.holdings | map(.worker) | join(" ")')"
retire_seed_leg
retire_cut 'koto request abandon-request *'
cut_hit && ok "cut after the leg's release" || bad "cut after the leg's release" "$(cat "$T/cut/err")"
retired_once "cut after the leg's release"
# A unit that was never held is refused, whatever another unit's trace says.
retire_seed_leg
retire_cut 'koto context add * record/holdings *'
released
jq -e '.owed == true' <(koto context get "$SR" coord/retired/delta.json) >/dev/null && ok "a cut retirement's trace says it is owed" \
    || bad "a cut retirement's trace says it is owed" "$(koto context get "$SR" coord/retired/delta.json)"
SNAP=$(session_snapshot "$SR")
hr --topic omega --retire >/dev/null 2>"$T/err"; eq "a unit that was never held is still refused" 65 $?
grep -q "no holding's Worker is omega" "$T/err" && ok "  ... and says why" || bad "  ... and says why" "$(cat "$T/err")"
eq "  ... and nothing was written" "$SNAP" "$(session_snapshot "$SR")"
# A stranded holding owes nothing after its row: its trace says so from the
# start, so the retirement writes it once, and a cut at any of its writes,
# run again, ends retired.
n=1
while [ "$n" -le 10 ]; do
    seed "$(record_json roadmap plugin-system | jq -c --argjson g "$(holding gamma '{"dispatch_status": "stranded"}')" '.holdings = [$g]')"
    : >"$KOTO_STORE/calls"
    CUT_NTH=$n RS_SESSION=$SR cut_run after 'koto context add *' bash "$H" "${W_RM[@]}" --topic gamma --retire
    cut_hit || break
    hw --topic gamma --retire >/dev/null 2>"$T/err"; rc=$?
    eq "a stranded row's retirement cut after write $n and run again: retired" "0 " "$rc $(live | jq -r '.holdings | map(.worker) | join(" ")')"
    n=$((n + 1))
done
[ "$n" -ge 3 ] && ok "the cuts covered the trace's and the row's writes" || bad "the cuts covered the trace's and the row's writes" "$n: $(cat "$T/cut/err")"
eq "--retire removes a stranded row" "0 " "$CUT_RC $(live | jq -r '.holdings | map(.worker) | join(" ")')"
eq "  ... writing its trace once, owing nothing" "1 false" \
    "$(grep -c "^context add $SR coord/retired/gamma.json" "$KOTO_STORE/calls") $(koto context get "$SR" coord/retired/gamma.json | jq -r .owed)"
SNAP=$(session_snapshot "$SR")
hw --topic gamma --retire >/dev/null 2>"$T/err"; eq "  ... and asked again succeeds" 0 $?
eq "  ... and writes nothing" "$SNAP" "$(session_snapshot "$SR")"
# The same topic held again and not retired is not taken for retired.
seed_session "$SR" "$(record_json roadmap plugin-system | jq -c --argjson g "$(holding gamma)" '.holdings = [$g]')"
hr --topic gamma --retire >/dev/null 2>"$T/err"
eq "a topic held again goes through the checks again" gamma "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
: >"$CHECK_MSG"

echo "== six leg-bound holdings whose workers were removed outside the run, nothing merged (shirabe#1833) =="
# A takeover carries six dispatched, leg-bound holdings whose workers were
# torn down outside the run before any pull request of theirs merged: no niwa
# instance, no Claude job, and the worker's koto session long idle. Two are
# scope legs, three work-on legs and one a review-fix worker whose unit was
# reassigned. Each goes through the route the run has: the teardown hand-off
# seals its verdict (the real teardown-handoff.sh --seal, removed mode, no
# handoff link), then --retire asks the real teardown-pass.sh check. Each
# holding retires, its leg's request is abandoned, and its entry says the
# pull request had not merged and the leg was released. --strand of such a
# row still refuses. The plugin tree holds the real hand-off, pass and
# libraries; the hand-off's `read`, which needs the engine's capture and
# seals, is a stand-in that prints the verdict the seal stored, as read does
# for a ready one, and refuses as read does for a refused one.
TT="$(cd -P "$T" && pwd -P)/gone-workers"
TS="$TT/plugin/skills/coordinate/scripts"
TB="$TT/bin"
TW="$TT/ws"
mkdir -p "$TS" "$TB" "$TW/.niwa" "$TT/home" "$TT/claude" "$TT/koto-sessions"
: >"$TW/.niwa/workspace.toml"
: >"$TW/.niwa/instance.json"
cp "$HERE/teardown-pass.sh" "$HERE/dispatch-common.sh" "$HERE/archive-common.sh" "$HERE/worker-join.sh" "$HERE/state-schema.jq" "$TS/"
cp "$HERE/teardown-handoff.sh" "$TS/teardown-handoff.real.sh"
cat >"$TS/teardown-handoff.sh" <<'EOF'
#!/usr/bin/env bash
if [ "${1-}" = read ]; then
    [ "$(sed -n 1p "$TH_ST/ctx/teardown_handoff" 2>/dev/null)" = ready ] \
        || { echo "teardown-handoff: the teardown verdict is a refusal" >&2; exit 1; }
    sed 1d "$TH_ST/ctx/teardown_handoff"
    printf 'keyseal keyseal:7:%064d\n' 0
    exit 0
fi
exec bash "$(dirname "$0")/teardown-handoff.real.sh" "$@"
EOF
# The locator answers absent (5): niwa lists no instance for the topic.
cat >"$TS/teardown-locate.sh" <<'EOF'
#!/usr/bin/env bash
printf 'absent\n'
exit 5
EOF
# coord-log.sh: a file seal stores the file under ctx/<key>; a token seal is
# printed back sealed; the latest entry into teardown and its evidence,
# `teardown: removed` with no handoff link.
cat >"$TS/coord-log.sh" <<'EOF'
#!/usr/bin/env bash
cmd="$1"; shift
A_file="" A_key="" A_token=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session|--name|--where|--state|--after) shift 2 ;;
        --key) A_key=$2; shift 2 ;;
        --file) A_file=$2; shift 2 ;;
        --token) A_token=$2; shift 2 ;;
        *) exit 64 ;;
    esac
done
case "$cmd" in
    seal)
        if [ -n "$A_file" ]; then
            cp "$A_file" "$TH_ST/ctx/$A_key"
            printf 'sealed:7:%064d\n' 0
        else
            printf '%s sealed:8:%064d\n' "$A_token" 0
        fi ;;
    capture) printf 'sealed:6:%064d\n' 0 ;;
    entry) echo "4 wait" ;;
    evidence) printf '{"seq":5,"timestamp":"t","fields":{"teardown":"removed"}}\n' ;;
    *) exit 64 ;;
esac
EOF
# The hand-off's record read: the holding's row.
cat >"$TS/state-holding.sh" <<'EOF'
#!/usr/bin/env bash
cat "$TH_ST/row.json"
EOF
# niwa and Claude Code list nothing, and GitHub lists no merged pull request
# from any of the branches.
printf '#!/usr/bin/env bash\n[ "$1" = list ] && { echo "[]"; exit 0; }\nexit 64\n' >"$TB/niwa"
printf '#!/usr/bin/env bash\n[ "$1" = agents ] && { echo "[]"; exit 0; }\nexit 64\n' >"$TB/claude"
printf '#!/usr/bin/env bash\n[ "$1 $2" = "pr list" ] && { echo "[]"; exit 0; }\nexit 64\n' >"$TB/gh"
chmod +x "$TS"/*.sh "$TB"/*
export TH_ST="$TT/state"
mkdir -p "$TH_ST/ctx"
gone_env() { export NIWA="$TB/niwa" CLAUDE_CLI="$TB/claude" GH="$TB/gh" HOME="$TT/home" \
    TEARDOWN_CLAUDE_HOME="$TT/claude" TEARDOWN_KOTO_SESSIONS="$TT/koto-sessions" TH_ST; }
# gone <topic> <request> <leg> <entry point> <unit> <pull request cell>: one
# dispatched leg-bound holding, its worker's instance path recorded by its
# koto session, which last moved long ago.
GONE_ROWS="[]"
gone() {
    local inst="$TW/tsuku+$1-1a2b3c4d" row
    row=$(holding "$1" "$(jq -nc --arg rp "leg $2:$3" --arg ep "$4" --arg u "$5" --arg pr "$6" --arg b "feat/$1" \
        '{return_path: $rp, entry_point: $ep, unit: $u, pull_request: $pr, branch: $b}')")
    GONE_ROWS=$(jq -c --argjson r "$row" '. + [$r]' <<<"$GONE_ROWS")
    mkdir -p "$TT/koto-sessions/wk-$1"
    printf '{"schema_version":1,"workflow":"wk-%s","execution_dir":"%s/public/shirabe"}\n{"seq":1}\n{"seq":2,"timestamp":"2026-09-20T09:00:00.000Z","type":"transitioned"}\n' \
        "$1" "$inst" >"$TT/koto-sessions/wk-$1/koto-wk-$1.state.jsonl"
}
gone scopeauth req_21 scope /shirabe:scope "Feature 4" ""
gone scopecache req_22 scope /shirabe:scope "Feature 5" ""
gone workdocs req_23 work-on /shirabe:work-on "Feature 6" "[#801](https://github.com/acme/widgets/pull/801)"
gone workindex req_24 work-on /shirabe:work-on "Feature 7" "[#802](https://github.com/acme/widgets/pull/802)"
gone worksearch req_25 work-on /shirabe:work-on "Feature 8" ""
gone reviewfix req_26 work-on /shirabe:work-on "Feature 9" "[#803](https://github.com/acme/widgets/pull/803)"
seed "$(record_json roadmap plugin-system | jq -c --argjson g "$GONE_ROWS" '.holdings = $g')"
# GitHub has the three linked pull requests closed unmerged.
dbpr 801 CLOSED feat/workdocs; dbpr 802 CLOSED feat/workindex; dbpr 803 CLOSED feat/reviewfix
: >"$KOTO_STORE/calls"
(cd "$TW" && gone_env && hw --topic scopeauth --strand) >/dev/null 2>"$T/err"
eq "--strand still refuses a leg-bound holding whose worker is gone" 65 $?
N=0
for topic in scopeauth scopecache workdocs workindex worksearch reviewfix; do
    N=$((N + 1))
    REQ=$(jq -r --arg t "$topic" '.[] | select(.worker == $t) | .return_path' <<<"$GONE_ROWS")
    REQ=${REQ#leg }
    printf '%s' "$topic" >"$TH_ST/topic"
    jq -c --arg t "$topic" '.[] | select(.worker == $t)' <<<"$GONE_ROWS" >"$TH_ST/row.json"
    rm -f "$TH_ST/ctx/teardown_handoff"
    printf '%s' "$topic" | koto context add "$SR" teardown_topic
    SEAL=$(cd "$TW" && gone_env && bash "$TS/teardown-handoff.sh" --seal --session "$SR" 2>"$T/seal.err")
    case "$SEAL" in "handoff-ready keyseal:"*) ok "$topic: the hand-off seals a ready verdict" ;;
        *) bad "$topic: the hand-off seals a ready verdict" "$SEAL $(sed -n 2p "$TH_ST/ctx/teardown_handoff" 2>/dev/null) $(cat "$T/seal.err")" ;; esac
    (cd "$TW" && gone_env && STATE_HOLDING_TEARDOWN_PASS="$TS/teardown-pass.sh" hw --topic "$topic" --retire) >/dev/null 2>"$T/err"
    rc=$?
    [ "$rc" = 0 ] && ok "$topic: --retire ends the holding of a worker removed outside the run, nothing merged" \
        || bad "$topic: --retire ends the holding of a worker removed outside the run, nothing merged" "exit $rc: $(cat "$T/err")"
    live | jq -e --arg t "$topic" '.holdings | any(.worker == $t) | not' >/dev/null \
        && ok "  ... and its row is gone" || bad "  ... and its row is gone" "$(live | jq -c '.holdings | map(.worker)')"
    grep -q "^request abandon-request ${REQ%%:*} " "$KOTO_STORE/calls" && ok "  ... and its leg's request ${REQ%%:*} is abandoned" \
        || bad "  ... and its leg's request ${REQ%%:*} is abandoned" "$(grep request "$KOTO_STORE/calls")"
    ENTRY=$(koto context get "$SR" "record/entries/$(printf '%06d' "$N")" 2>/dev/null | jq -r '.text // ""')
    case "$ENTRY" in *"Holding $topic "*"had not merged"*"released its leg $REQ"*) ok "  ... and its entry says what was found and that the leg was released" ;;
        *) bad "  ... and its entry says what was found and that the leg was released" "[$ENTRY]" ;; esac
done
eq "  ... every one of the six is gone" "" "$(live | jq -r '.holdings | map(.worker) | join(" ")')"
eq "  ... and nothing is written on GitHub" "" "$(gh_writes)"

echo "== --merge-row: the Side effects merge row the merged pair drops =="
# Read-only: the row the drop would remove at that head, with its index, or
# null; two rows refuse, since no write could tell which one to put back.
OPH=3333333333333333333333333333333333333333 OPMC=4444444444444444444444444444444444444444
OPSE=$(jq -nc --argjson a "$(MERGE_ROW acme/widgets#40 "$SHA_OTHER")" --argjson m "$(MERGE_ROW acme/widgets#12 "$OPH")" \
    --argjson t "$(MERGE_ROW acme/widgets#12 "$OPH" teardown)" '[$a, $m, $t]')
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$(holding feat-1)" --argjson se "$OPSE" '.holdings = [$h] | .side_effects = $se')"
eq "the merge row for #12 at the head, with its index" "$(jq -nc --argjson r "$(MERGE_ROW acme/widgets#12 "$OPH")" '{at: 1, row: $r}')" \
    "$(h --topic feat-1 --merge-row "$OPH")"
eq "none at another head: null" null "$(h --topic feat-1 --merge-row "$SHA_HEAD")"
h --topic feat-9 --merge-row "$OPH" >/dev/null 2>&1; eq "no holding for the topic: exit 1" 1 $?
h --topic feat-1 --merge-row nothex >/dev/null 2>&1; eq "a head that isn't a sha: usage" 64 $?
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$(holding feat-1 '{"pull_request": ""}')" --argjson se "$OPSE" '.holdings = [$h] | .side_effects = $se')"
eq "a cell that links no pull request: null" null "$(h --topic feat-1 --merge-row "$OPH")"
seed "$(record_json roadmap plugin-system | jq -c --argjson h "$(holding feat-1)" \
    --argjson se "$(jq -c --argjson u "$(MERGE_ROW 'merge of https://github.com/acme/widgets/pull/12' "$OPH")" '. + [$u]' <<< "$OPSE")" \
    '.holdings = [$h] | .side_effects = $se')"
h --topic feat-1 --merge-row "$OPH" >/dev/null 2>"$T/err"; eq "two merge rows for #12 at the head: refused" 65 $?
grep -q 'rows 1, 3' "$T/err" && ok "  ... naming both" || bad "  ... naming both" "$(cat "$T/err")"

echo "== --off-path and --withdraw (DESIGN-cf2-off-path-exit) =="
# A run at record after off_path_facts read feat-1, its row linking
# acme/widgets#12, with Side effects holding a merge row for #12 at its head
# between two other rows. The real off-path-facts.sh reads GitHub (the db
# stand-in) and the record, and its token is captured as koto would.
printf '[]' > "$NIWA_OUT"; rm -f "$NIWA_FAIL"
OPREC=$(record_json roadmap off-path | jq -c --argjson h "$(holding feat-1)" --argjson se "$OPSE" '.holdings = [$h] | .side_effects = $se')
# op_db [closed]: GitHub has #12 merged onto main (its merge commit behind
# main), or closed unmerged.
op_db() {
    db_init
    if [ "${1-}" = closed ]; then dbpr 12 CLOSED; else dbpr 12 MERGED; fi
    db '.compare = {"acme/widgets": {($m + "..." + $c): "behind"}}' --arg m "$SHA_MAIN" --arg c "$OPMC"
}
OPN=0 SO=
# op_run: a fresh run of roadmap off-path, at record after off_path_facts
# read feat-1 from GitHub as the DB has it, teardown_topic feat-1. OPTOK is
# the captured token.
op_run() {
    [ -z "$SO" ] || log_end "$SO"
    OPN=$((OPN + 1))
    SO=coordinate-roadmap-off-path-20261201T07$(printf '%02d' "$OPN")00Z
    seed_session "$SO" "$OPREC"
    found_session "$SO" "$(roadmap_vars off-path)"
    log_to "$SO" reconcile wait 2026-12-01T09:00:00.000Z
    log_evidence "$SO" wait '{"event":"off-path","unit":"feat-1","report":"merged by hand"}' 2026-12-01T09:00:01.000Z
    log_to "$SO" wait off_path_facts 2026-12-01T09:00:01.000Z
    OPTOK=$(cd "$WS" && NIWA="$T/niwa-stand-in.sh" NIWA_OUT=$NIWA_OUT NIWA_FAIL=$NIWA_FAIL bash "$HERE/off-path-facts.sh" --session "$SO" 2>"$T/opf.err")
    log_capture "$SO" OFF_PATH_FACTS "$OPTOK" 2026-12-01T09:00:02.000Z
    log_to "$SO" off_path_facts record 2026-12-01T09:00:02.000Z
    printf 'feat-1' | koto context add "$SO" teardown_topic
}
op() { (cd "$WS" && bash "$H" --session "$SO" --topic "${OPT:-feat-1}" "$@" >/dev/null 2>"$T/err"); }
op_rec() { session_state "$SO" | jq -c '{holdings, side_effects}'; }
op_entries() { bash "$HERE/state-entry.sh" --session "$SO" --list | jq -r '[.[] | select(.kind == "off-path") | .text | split(";")[0]] | join("|")'; }
op_row() { session_state "$SO" | jq -r '.holdings[] | select(.worker == "feat-1") | "[\(.pull_request)] [\(.verified_head)]"'; }
CELL12='[#12](https://github.com/acme/widgets/pull/12)'

op_db; op_run
eq "off_path_facts reads landed" "landed feat-1 keyseal" "$(printf '%s' "$OPTOK" | cut -d: -f1)"
eq "  ... and keeps the merge row the write drops in prior.merge_row" \
    "$(jq -nc --argjson r "$(MERGE_ROW acme/widgets#12 "$OPH")" '{at: 1, row: $r}')" \
    "$(koto context get "$SO" coord/off_path_facts.json | jq -c '.prior.merge_row')"
BEFORE=$(op_rec)
op --off-path; eq "--off-path writes the landed outcome" 0 $?
eq "  ... the row holds the merged pair" "[] [$OPH]" "$(op_row)"
eq "  ... and the merge row for #12 at that head is dropped" 2 "$(op_rec | jq '.side_effects | length')"
op --off-path --withdraw; eq "--withdraw puts it back" 0 $?
eq "  ... the row and Side effects are the record before the write, byte for byte" "$BEFORE" "$(op_rec)"
eq "  ... and the entries are the outcome, then its withdrawal" "off-path feat-1: landed|off-path feat-1: withdrawn" "$(op_entries)"
SNAP=$(session_snapshot "$SO")
op --off-path --withdraw; eq "a second --withdraw exits 0" 0 $?
grep -q 'already withdrawn' "$T/err" && ok "  ... saying it is already withdrawn" || bad "  ... saying it is already withdrawn" "$(cat "$T/err")"
eq "  ... changes nothing" "$SNAP" "$(session_snapshot "$SO")"
eq "  ... and appends no second entry" "off-path feat-1: landed|off-path feat-1: withdrawn" "$(op_entries)"
op --off-path; eq "--off-path on a withdrawn capture is refused" 65 $?
grep -q 'was withdrawn' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
eq "  ... and writes nothing" "$SNAP" "$(session_snapshot "$SO")"
echo 0 > "$CHECK_RC"; echo "teardown-pass: teardown-confirmed: the instance and the job are gone and the archive is whole" > "$CHECK_MSG"
(export STATE_HOLDING_TEARDOWN_PASS=$CHECK && op --retire); eq "--retire doesn't take a row whose latest off-path entry is a withdrawal" 65 $?
grep -q 'no off-path entry closed it as ended or handled' "$T/err" && ok "  ... saying why" || bad "  ... saying why" "$(cat "$T/err")"
: > "$CHECK_MSG"

op_db; op_run
SNAP=$(session_snapshot "$SO")
op --off-path --withdraw; eq "--withdraw with nothing written exits 0" 0 $?
grep -q 'nothing to withdraw' "$T/err" && ok "  ... saying there is nothing to withdraw" || bad "  ... saying there is nothing to withdraw" "$(cat "$T/err")"
eq "  ... changes nothing" "$SNAP" "$(session_snapshot "$SO")"
eq "  ... and appends no entry" "" "$(op_entries)"

# Refusals, each with nothing written.
op_db; op_run
op --off-path
SNAP=$(session_snapshot "$SO") ENTS=$(op_entries)
log_to "$SO" record wait 2026-12-01T09:01:00.000Z
log_evidence "$SO" wait '{"event":"off-path","unit":"feat-1","report":"again"}' 2026-12-01T09:01:01.000Z
log_to "$SO" wait off_path_facts 2026-12-01T09:01:01.000Z
op --off-path --withdraw; eq "--withdraw of a capture from an earlier visit is refused" 65 $?
eq "  ... nothing written" "$SNAP $ENTS" "$(session_snapshot "$SO") $(op_entries)"
op_db; op_run
op --off-path
SNAP=$(session_snapshot "$SO") ENTS=$(op_entries)
OPT=feat-2 op --off-path --withdraw; eq "--withdraw for a unit the capture doesn't name is refused" 65 $?
grep -q 'read feat-1, not feat-2' "$T/err" && ok "  ... naming both" || bad "  ... naming both" "$(cat "$T/err")"
eq "  ... nothing written" "$SNAP $ENTS" "$(session_snapshot "$SO") $(op_entries)"
holding feat-1 "{\"verified_head\": \"$SHA_OTHER\"}" > "$T/third.json"
(cd "$WS" && bash "$H" --session "$SO" --topic feat-1 --row-file "$T/third.json" >/dev/null 2>&1)
SNAP=$(session_snapshot "$SO")
op --off-path --withdraw; eq "--withdraw of a row that is neither the cells read nor the written pair is refused" 65 $?
grep -q 'is neither the cells off_path_facts read nor the pair the write put there' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
eq "  ... nothing written" "$SNAP $ENTS" "$(session_snapshot "$SO") $(op_entries)"

# ended: the write leaves the cells, so the withdrawal only appends its entry.
op_db closed; op_run
eq "a closed pull request reads ended, with prior.merge_row null" "ended feat-1 keyseal null" \
    "$(printf '%s' "$OPTOK" | cut -d: -f1) $(koto context get "$SO" coord/off_path_facts.json | jq -c '.prior.merge_row')"
BEFORE=$(op_rec)
op --off-path; eq "--off-path writes the ended outcome" 0 $?
op --off-path --withdraw; eq "--withdraw of an ended outcome exits 0" 0 $?
eq "  ... the row and Side effects as they were" "$BEFORE" "$(op_rec)"
eq "  ... and the withdrawn entry follows the ended one" "off-path feat-1: ended|off-path feat-1: withdrawn" "$(op_entries)"

# A Side effects merge row that moved since the check: no write could put it back.
op_db; op_run
jq -c '.[1].attempted = "2026-12-01T09:30Z"' "$KOTO_STORE/context/$SO/record/side-effects" > "$T/se.json" \
    && cp "$T/se.json" "$KOTO_STORE/context/$SO/record/side-effects"
SNAP=$(session_snapshot "$SO")
op --off-path; eq "--off-path with the merge row changed since the check is refused" 65 $?
grep -q 'Side effects merge row for acme/widgets#12 changed' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
eq "  ... nothing written" "$SNAP " "$(session_snapshot "$SO") $(op_entries)"

echo "== --off-path, landed, with a blank Pull request cell =="
# The row's cell is blank, so off-path-facts.sh reads the unit's pull
# requests from its branch and keeps no merge row (prior.merge_row null):
# the write has no cell to link a merge row to, and drops none.
OPREC_LINKED=$OPREC
OPREC=$(record_json roadmap off-path | jq -c --argjson h "$(holding feat-1 '{"pull_request": ""}')" --argjson se "$OPSE" '.holdings = [$h] | .side_effects = $se')
op_db; op_run
eq "landed with a blank Pull request cell: off_path_facts reads landed, prior.merge_row null" "landed feat-1 keyseal null" \
    "$(printf '%s' "$OPTOK" | cut -d: -f1) $(koto context get "$SO" coord/off_path_facts.json | jq -c '.prior.merge_row')"
BEFORE=$(op_rec)
op --off-path; eq "landed with a blank Pull request cell: --off-path writes the outcome" 0 $?
eq "  ... the row holds the merged pair" "[] [$OPH]" "$(op_row)"
eq "  ... Side effects as they were" "$(jq -c '.side_effects' <<< "$BEFORE")" "$(op_rec | jq -c '.side_effects')"
eq "  ... and the entry is written" "off-path feat-1: landed" "$(op_entries)"
op --off-path --withdraw; eq "landed with a blank Pull request cell: --withdraw puts it back" 0 $?
eq "  ... the record before the write" "$BEFORE" "$(op_rec)"
eq "  ... the entries are the outcome, then its withdrawal" "off-path feat-1: landed|off-path feat-1: withdrawn" "$(op_entries)"
# The row already in the merged pair when the check read it (an earlier
# write): only the entry is owed, and the withdrawal only appends its own.
OPREC=$(record_json roadmap off-path | jq -c --argjson h "$(holding feat-1 "$(jq -nc --arg h "$OPH" '{pull_request: "", verified_head: $h}')")" \
    --argjson se "$OPSE" '.holdings = [$h] | .side_effects = $se')
op_db; op_run
BEFORE=$(op_rec)
op --off-path; eq "landed, the row already the merged pair: --off-path writes the entry" 0 $?
eq "  ... the record as it was" "$BEFORE" "$(op_rec)"
eq "  ... with the entry" "off-path feat-1: landed" "$(op_entries)"
op --off-path --withdraw; eq "landed, the row already the merged pair: --withdraw exits 0" 0 $?
eq "  ... the record as it was" "$BEFORE" "$(op_rec)"
eq "  ... with the withdrawn entry" "off-path feat-1: landed|off-path feat-1: withdrawn" "$(op_entries)"
OPREC=$OPREC_LINKED

echo "== --off-path on a long record (shirabe#3587) =="
# What was written before the check can't be this check's entry, so the write
# and its withdrawal read what was written since, however long the record is.
op_counted() { : > "$KOTO_STORE/calls"; op "$@"; }
op_reads() { grep -c "^context get $SO record/entries/" "$KOTO_STORE/calls"; }
for n in 12 48; do
    op_db; op_run; old_entries "$SO" "$n"
    op_counted --off-path; eq "on $n older entries: --off-path writes the outcome" 0 $?
    op_reads > "$T/reads-write-$n"
    op_counted --off-path --withdraw; eq "on $n older entries: --withdraw puts it back" 0 $?
    op_reads > "$T/reads-withdraw-$n"
    eq "  ... each with its one entry" "off-path feat-1: landed|off-path feat-1: withdrawn" "$(op_entries)"
done
for w in write withdraw; do
    a=$(cat "$T/reads-$w-12") b=$(cat "$T/reads-$w-48")
    [ "$a" = "$b" ] && ok "the $w reads as many entries of 48 as of 12" \
        || bad "the $w reads as many entries of 48 as of 12" "$a of 12, $b of 48: its time grows with the number of entries"
done
# Checked at 09:00:02: of the day's entries, only those of the hour before are read.
op_margin() { sed -n "s|^context get $SO record/entries/0*||p" "$KOTO_STORE/calls" | grep -x '1[34]' | sort -u | tr '\n' ' ' | sed 's/ $//'; }
op_db; op_run; old_entries "$SO" 12
entry_at "$SO" 13 2026-12-01T07:50:00; entry_at "$SO" 14 2026-12-01T08:10:00
op_counted --off-path
eq "of two entries 70 and 50 minutes older than the check, --off-path reads the second" "0 14" "$? $(op_margin)"
op_counted --off-path --withdraw
eq "  ... and so does --withdraw" "0 14" "$? $(op_margin)"

# An entry since the check that can't be read fails the write, naming it, and
# the entry isn't written twice once it can be.
op_db; op_run; old_entries "$SO" 12
op --off-path
cp "$KOTO_STORE/context/$SO/record/entries/000013" "$T/e13"
printf 'not json' > "$KOTO_STORE/context/$SO/record/entries/000013"
op --off-path; eq "an entry since the check that can't be read fails the write" 2 $?
grep -q 'record/entries/000013' "$T/err" && ok "  ... naming it" || bad "  ... naming it" "$(cat "$T/err")"
cp "$T/e13" "$KOTO_STORE/context/$SO/record/entries/000013"
op --off-path
eq "  ... and once it can be, a re-run writes no second entry" "off-path feat-1: landed" "$(op_entries)"

# Retiring a unit that ended, then finishing that retirement after its entry's
# write failed: what was written since the check, and since the retirement
# began, is read, however long the record is.
echo 0 > "$CHECK_RC"; echo "teardown-pass: teardown-confirmed: the instance and the job are gone and the archive is whole" > "$CHECK_MSG"
retire_counted() { (export STATE_HOLDING_TEARDOWN_PASS=$CHECK && op_counted --retire); }
for n in 12 48; do
    op_db closed; op_run; old_entries "$SO" "$n"
    op --off-path
    KOTO_FAIL_ADD=record/entries/$(printf '%06d' $((n + 2))) retire_counted
    eq "on $n older entries: a unit that ended is retired, its entry's write failing" "14 0" "$? $(session_state "$SO" | jq '.holdings | length')"
    op_reads > "$T/reads-retire-$n"
    retire_counted; eq "  ... and run again it finishes" 0 $?
    op_reads > "$T/reads-resumed-$n"
    retire_counted
    eq "  ... its entry there once" "0 1" "$? $(bash "$HERE/state-entry.sh" --session "$SO" --list | jq '[.[] | select(.text | startswith("Holding feat-1 "))] | length')"
done
: > "$CHECK_MSG"
for w in retire resumed; do
    a=$(cat "$T/reads-$w-12") b=$(cat "$T/reads-$w-48")
    [ "$a" = "$b" ] && ok "the $w reads as many entries of 48 as of 12" \
        || bad "the $w reads as many entries of 48 as of 12" "$a of 12, $b of 48: its time grows with the number of entries"
done

echo "== the merged pull request kept in its own key (shirabe#3457) =="
# A confirmed merge empties the Pull request cell, and the same write keeps
# the link beside the row, in merged_pull_request. The land step's write takes
# it from the cell it empties, only when this run's own sealed confirmation
# names that pull request at the row's Verified head: a cell emptied after a
# pull request closed unmerged looks the same on the row.
CELL13='[#13](https://github.com/acme/widgets/pull/13)'
KN=0 SK=
# kr_run <holding-json>: a fresh run whose record holds that row.
kr_run() {
    [ -z "$SK" ] || log_end "$SK"
    KN=$((KN + 1))
    SK=coordinate-roadmap-kept-link-20261202T07$(printf '%02d' "$KN")00Z
    db_init
    seed_session "$SK" "$(record_json roadmap kept-link | jq -c --argjson h "$1" '.holdings = [$h]')"
    found_session "$SK" "$(roadmap_vars kept-link)"
}
# kr_confirm <state> <capture> <token>: the engine's sealed capture of a merge check.
kr_confirm() {
    log_to "$SK" wait "$1"
    log_capture "$SK" "$2" "$(bash "$HERE/coord-log.sh" seal --session "$SK" --state "$1" --token "$3")"
    log_to "$SK" "$1" record
}
# kr_set <jq filter>: read the row, change it and write it back, as a directive says to.
kr_set() {
    bash "$H" --session "$SK" --topic feat-1 --read | jq -c "$1" > "$T/kr-row.json"
    (cd "$WS" && bash "$H" --session "$SK" --topic feat-1 --row-file "$T/kr-row.json" > /dev/null 2> "$T/err")
}
# kr_row: the row's cell, then its key (`none` when it has none).
kr_row() { session_state "$SK" | jq -r '.holdings[] | select(.worker == "feat-1") | "[\(.pull_request)] \(.merged_pull_request // "none")"'; }
for KP in "merge_confirm MERGE_CONFIRM" "merged_facts MERGED_FACTS"; do
    kr_run "$(holding feat-1 "{\"verified_head\": \"$SHA_HEAD\"}")"
    kr_confirm ${KP% *} ${KP#* } "merged 12 $SHA_HEAD"
    kr_set '.pull_request = ""'; rc=$?
    eq "a merge confirmed at ${KP% *}: the cell is empty and the link is in its own key" "0 [] $CELL12" "$rc $(kr_row)"
done
# The worker goes on to its next pull request.
kr_set ".pull_request = \"$CELL13\" | .verified_head = \"$SHA_OTHER\""
eq "a second pull request, not merged yet, leaves the key" "[$CELL13] $CELL12" "$(kr_row)"
kr_set '.pull_request = ""'
eq "a second one closed unmerged, its cell emptied, leaves it too" "[] $CELL12" "$(kr_row)"
eq "  ... and one line on stderr says the link was not kept" \
    "state-holding: feat-1's Pull request cell is cleared, but this run holds no confirmed merge of acme/widgets#13 at the row's Verified head, so it is not kept as the merged pull request" "$(cat "$T/err")"
kr_set ".pull_request = \"$CELL13\""
kr_confirm merge_confirm MERGE_CONFIRM "unconfirmed 13 $SHA_OTHER"
kr_set '.pull_request = ""'
eq "  ... and so does one whose merge was not confirmed" "[] $CELL12" "$(kr_row)"
kr_set ".pull_request = \"$CELL13\""
kr_confirm merge_confirm MERGE_CONFIRM "merged 13 $SHA_OTHER"
# The confirmation is there, but the read of the log's captures fails: a jq
# that fails on that one filter and passes every other call on.
mkdir -p "$T/kr-bin"
{
    echo '#!/usr/bin/env bash'
    echo 'case "$*" in *"{seq, timestamp, value: .payload.value}"*) exit 5 ;; esac'
    echo "exec '$(command -v jq)' \"\$@\""
} > "$T/kr-bin/jq"
chmod +x "$T/kr-bin/jq"
PATH="$T/kr-bin:$PATH" kr_set '.pull_request = ""'; rc=$?
eq "a log that can't be read: the row is written and the key stays" "0 [] $CELL12" "$rc $(kr_row)"
eq "  ... and the line on stderr says so, not that no merge was confirmed" \
    "state-holding: feat-1's Pull request cell is cleared, but this run's log couldn't be read for a confirmed merge of acme/widgets#13, so it is not kept as the merged pull request" "$(cat "$T/err")"
kr_set ".pull_request = \"$CELL13\""
kr_set '.pull_request = ""'
eq "a second one confirmed merged replaces it" "[] $CELL13" "$(kr_row)"
# The key is this script's own: a row file neither drops it nor sets it.
kr_set 'del(.merged_pull_request) | .branch = "feat/z"'
eq "a row file without the key keeps it" "[] $CELL13" "$(kr_row)"
kr_set ".merged_pull_request = \"$CELL12\""; rc=$?
eq "a row file with another value doesn't change it" "0 [] $CELL13" "$rc $(kr_row)"
eq "--read prints it" "$CELL13" "$(bash "$H" --session "$SK" --topic feat-1 --read | jq -r '.merged_pull_request // "none"')"

# The off-path event keeps it too, taken from the latest merge GitHub lists.
op_key() { session_state "$SO" | jq -r '.holdings[] | select(.worker == "feat-1") | .merged_pull_request // "none"'; }
op_db; op_run
op --off-path; rc=$?
eq "an off-path merge: the cell is empty and the link is in its own key" "0 [] [$OPH] $CELL12" "$rc $(op_row) $(op_key)"
KEPT=$(op_key)
op --off-path --withdraw; rc=$?
eq "  ... and a withdrawal takes the key away again" "$CELL12, then 0 none [$CELL12] []" "$KEPT, then $rc $(op_key) $(op_row)"
OPREC=$(jq -c '.holdings[0].pull_request = ""' <<< "$OPREC_LINKED")
op_db; op_run
op --off-path; rc=$?
eq "an off-path merge with a blank cell keeps the link of the merge it read" "0 [] [$OPH] $CELL12" "$rc $(op_row) $(op_key)"
OPREC=$(jq -c --arg c "$CELL13" '.holdings[0].merged_pull_request = $c' <<< "$OPREC_LINKED")
op_db; op_run
BEFORE=$(op_rec)
op --off-path; rc=$?
eq "an off-path merge replaces an earlier one's key" "0 $CELL12" "$rc $(op_key)"
op --off-path --withdraw; rc=$?
eq "  ... and a withdrawal puts the earlier one back" "0 $CELL13" "$rc $(op_key)"
eq "  ... the row and Side effects as they were, the key among them" "$CELL13 $BEFORE" "$(op_key) $(op_rec)"
# Two pull requests from the unit's branch, the first merged and the second
# linked: while it is open the event is refused and nothing moves; once it is
# closed unmerged the key names the first, not the link the write clears.
OPREC=$(jq -c --arg c "$CELL13" --arg m "$CELL12" '.holdings[0] |= (.pull_request = $c | .merged_pull_request = $m)' <<< "$OPREC_LINKED")
op_db; dbpr 13 OPEN; op_run
BEFORE=$(op_rec)
op --off-path; rc=$?
eq "off-path with the second pull request still open is refused, the link and the key as they were" "65 [$CELL13] [] $CELL12 $BEFORE" "$rc $(op_row) $(op_key) $(op_rec)"
OPREC=$(jq -c --arg c "$CELL13" '.holdings[0].pull_request = $c' <<< "$OPREC_LINKED")
op_db; dbpr 13 CLOSED; op_run
op --off-path; rc=$?
eq "  ... and with the second one closed unmerged the key names the first" "0 [] [$OPH] $CELL12" "$rc $(op_row) $(op_key)"
OPREC=$OPREC_LINKED

echo "== a partial off-path write finishes, or is refused, on a re-run =="
# The row written and the entry not (exit 14): a re-run reads GitHub again
# before it writes only the entry, and writes none when GitHub changed.
op_db; op_run
BEFORE=$(op_rec)
KOTO_FAIL_ADD=record/entries/000001 op --off-path; eq "the entry's add fails: exit 14" 14 $?
eq "  ... the row is written" "[] [$OPH]" "$(op_row)"
eq "  ... and no entry" "" "$(op_entries)"
reset_calls
op --off-path; eq "a re-run with GitHub unchanged writes the entry" 0 $?
grep -q 'pr view 12' "$GH_DB.calls" && ok "  ... after reading the pull requests again" || bad "  ... after reading the pull requests again" "$(calls)"
eq "  ... once" "off-path feat-1: landed" "$(op_entries)"
op_db; op_run
KOTO_FAIL_ADD=record/entries/000001 op --off-path; eq "a second partial write: exit 14" 14 $?
dbpr 13 OPEN
reset_calls
op --off-path; eq "a re-run once a pull request opened from the branch is refused" 65 $?
grep -q 'pr list' "$GH_DB.calls" && ok "  ... after reading the pull requests again" || bad "  ... after reading the pull requests again" "$(calls)"
grep -q 'acme/widgets#13' "$T/err" && ok "  ... naming it" || bad "  ... naming it" "$(cat "$T/err")"
eq "  ... with no entry written" "" "$(op_entries)"
op --off-path --withdraw; eq "--withdraw puts the partly written row back" 0 $?
eq "  ... the record before the write" "$BEFORE" "$(op_rec)"
eq "  ... with only the withdrawn entry" "off-path feat-1: withdrawn" "$(op_entries)"
op_db; op_run
op --off-path
KOTO_FAIL_ADD=record/entries/000002 op --off-path --withdraw; eq "a withdrawal whose entry's add fails: exit 14" 14 $?
eq "  ... the row is put back" "$BEFORE" "$(op_rec)"
eq "  ... with no withdrawn entry yet" "off-path feat-1: landed" "$(op_entries)"
op --off-path --withdraw; eq "  ... a re-run appends it" 0 $?
eq "  ... once" "off-path feat-1: landed|off-path feat-1: withdrawn" "$(op_entries)"
eq "  ... and the record is still the one before the write" "$BEFORE" "$(op_rec)"
eq "nothing is written on GitHub" "" "$(gh_writes)"

done_tests state-holding
