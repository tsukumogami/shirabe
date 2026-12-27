#!/usr/bin/env bash
# progress-view_test.sh -- the progress table: four kinds of row in a fixed
# order (Ready to merge in merge order, Blocked on you, Ongoing, Waiting to be
# assigned in assignment order), a pull request as a clickable link, a session as inline
# code, and no commit hash. A unit held or contested elsewhere is named on
# one Held elsewhere line above the table and not queued.
# Usage: bash skills/coordinate/scripts/progress-view_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
V="$HERE/progress-view.sh"
F="$HERE/testdata/progress/pick.json"
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n%s\n' "$1" "${2-}"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/progress-view-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
# The table reads koto's view of each decision entry's question through
# reconcile-check.sh (shirabe#2333). A stub koto, first on PATH for the whole
# suite so no case reaches a real store, answers `decisions history <id>` and
# `decisions content read <id>` from $QSTUB/<id with / as _>.history and
# .content, with an optional .rc exit status and .sleep delay; a missing file
# is koto's refusal (exit 2). Every call is logged to $QSTUB/calls.
mkdir -p "$T/qbin" "$T/qstub"
cat > "$T/qbin/koto" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$QSTUB/calls"
case "$1 ${2-}" in
    "decisions history") k=${3-}; f=history ;;
    "decisions content") [ "${3-}" = read ] || exit 9; k=${4-}; f=content ;;
    *) exit 9 ;;
esac
k=$(printf '%s' "$k" | tr / _)
[ -f "$QSTUB/$k.$f.sleep" ] && sleep "$(cat "$QSTUB/$k.$f.sleep")"
[ -f "$QSTUB/$k.$f" ] || exit 2
cat "$QSTUB/$k.$f"
exit "$(cat "$QSTUB/$k.$f.rc" 2>/dev/null || echo 0)"
STUB
chmod +x "$T/qbin/koto"
export QSTUB="$T/qstub" PATH="$T/qbin:$PATH"
kinds() { printf '%s\n' "$1" | tail -n +3 | awk -F' \\| ' '{print $1}' | sed 's/^| //' | tr '\n' ','; }
col() { printf '%s\n' "$1" | tail -n +3 | awk -F' \\| ' -v c="$2" '{print $c}' | tr '\n' ','; }

# A blocked session: plugin-cli, with a second ongoing one beside it.
jq '.holdings += [{worker: "plugin-docs", unit: "Feature 7: Guides", phase: "scoping-ahead", dispatch_status: "dispatched", parked: false, pull_request: "[#15](https://github.com/acme/widgets/pull/15)"}]' "$F" > "$T/pick.json"
OUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest --blocked plugin-cli="credential NPM_TOKEN" "$T/pick.json" 2> "$T/err"); RC=$?
[ "$RC" = 0 ] && ok "the facts render" || bad "the facts render" "exit $RC: $(cat "$T/err")"
[ "$(head -1 <<<"$OUT")" = "| Kind | Unit | Session | PR | Status | Next or needs |" ] \
    && ok "the header names the six columns" || bad "the header names the six columns" "$OUT"
[ "$(kinds "$OUT")" = "Ready to merge,Ready to merge,Blocked on you,Ongoing,Waiting to be assigned,Waiting to be assigned," ] \
    && ok "the four kinds come in order: ready, blocked, ongoing, queued" || bad "the four kinds come in order" "$(kinds "$OUT")"
[ "$(col "$OUT" 3)" = '`plugin-sandbox`,`plugin-manifest`,`plugin-cli`,`plugin-docs`,N/A,N/A,' ] \
    && ok "ready rows follow the merge order, and a session is inline code" || bad "ready rows follow the merge order" "$(col "$OUT" 3)"
grep -qF '| [#14](https://github.com/acme/widgets/pull/14) |' <<<"$OUT" \
    && ok "a pull request is a clickable link" || bad "a pull request is a clickable link" "$OUT"
grep -qF '| merge 1 of 2 |' <<<"$OUT" && ok "a ready row says its merge position" || bad "a ready row says its merge position" "$OUT"
grep -qF '| `plugin-sandbox` | [#14](https://github.com/acme/widgets/pull/14) | checks passed, ready to merge | merge 1 of 2 |' <<<"$OUT" \
    && ok "a ready row says its checks passed" || bad "a ready row says its checks passed" "$OUT"
grep -qF '| blocked; not yet backed (no --queue session to read the question queue in) | credential: NPM_TOKEN |' <<<"$OUT" \
    && ok "a blocked row says what it needs, and that no queue was read to back it" || bad "a blocked row says what it needs" "$OUT"
grep -qF '| `plugin-docs` | [#15](https://github.com/acme/widgets/pull/15) | scoping ahead |' <<<"$OUT" \
    && ok "an ongoing row carries its link and status" || bad "an ongoing row carries its link and status" "$OUT"
# A merged row waiting for teardown: ongoing, merged, its worker torn down next.
jq '.holdings += [{worker: "plugin-done", unit: "Feature 8: Hooks", phase: "executing", dispatch_status: "dispatched", parked: false, merged: true, pull_request: ""}]' "$F" > "$T/pick-merged.json"
MOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-merged.json" 2> "$T/err")
grep -qF '| Ongoing | Feature 8: Hooks | `plugin-done` | none yet | merged | tear down its worker |' <<<"$MOUT" \
    && ok "a merged row reads merged, its worker to tear down" || bad "a merged row reads merged, its worker to tear down" "$MOUT $(cat "$T/err")"
# The same row with the pull request it merged with (shirabe#3457), and one whose worker went on to the next.
jq --arg m "[#21](https://github.com/acme/widgets/pull/21)" '.holdings += [
    {worker: "plugin-done", unit: "Feature 8: Hooks", phase: "executing", dispatch_status: "dispatched", parked: false, merged: true, pull_request: "", merged_pull_request: $m},
    {worker: "plugin-next", unit: "Feature 9: Themes", phase: "executing", dispatch_status: "dispatched", parked: false, pull_request: "[#22](https://github.com/acme/widgets/pull/22)", merged_pull_request: $m},
    {worker: "plugin-unread", unit: "Feature 10: Icons", phase: "executing", dispatch_status: "dispatched", parked: false, pull_request: "", merged_pull_request: $m, stale: true}]' "$F" > "$T/pick-kept.json"
LOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-kept.json" 2> "$T/err")
grep -qF '| `plugin-done` | [#21](https://github.com/acme/widgets/pull/21) (merged) | merged | tear down its worker |' <<<"$LOUT" \
    && ok "a merged row shows the pull request it merged with, marked merged" || bad "a merged row shows the pull request it merged with" "$LOUT $(cat "$T/err")"
grep -qF '| `plugin-next` | [#22](https://github.com/acme/widgets/pull/22) | executing |' <<<"$LOUT" \
    && ok "  ... and one that went on shows its open pull request alone" || bad "  ... and one that went on shows its open pull request alone" "$LOUT"
grep -qF '| `plugin-unread` | [#21](https://github.com/acme/widgets/pull/21) (merged) (stale, unread) | executing |' <<<"$LOUT" \
    && ok "  ... and one whose refresh failed still says it was unread" || bad "  ... and one whose refresh failed still says it was unread" "$LOUT"
# A stranded row (state-holding.sh --strand): its unit goes out again under a new topic.
jq '.holdings += [{worker: "plugin-quiet", unit: "Feature 9: Themes", phase: "executing", dispatch_status: "stranded", parked: false, pull_request: ""}]' "$F" > "$T/pick-stranded.json"
SOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-stranded.json" 2> "$T/err")
grep -qF '| Ongoing | Feature 9: Themes | `plugin-quiet` | none yet | stranded | dispatch its unit again under a new topic |' <<<"$SOUT" \
    && ok "a stranded row reads stranded, its unit to dispatch again" || bad "a stranded row reads stranded, its unit to dispatch again" "$SOUT $(cat "$T/err")"
# Two holdings of one unit, the second with the pull request: the first says whose it is (shirabe#3452).
jq '.holdings += [{worker: "plugin-first", unit: "Feature 9: Themes", phase: "executing", dispatch_status: "dispatched", parked: false, pull_request: ""},
    {worker: "plugin-second", unit: "Feature 9: Themes", phase: "executing", dispatch_status: "dispatched", parked: false, pull_request: "[#19](https://github.com/acme/widgets/pull/19)"}]' "$F" > "$T/pick-taken.json"
KOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-taken.json" 2> "$T/err")
grep -qF '| Ongoing | Feature 9: Themes | `plugin-first` | with `plugin-second` | executing |' <<<"$KOUT" \
    && ok "a holding whose pull request a later worker took over names that worker, not none yet" || bad "a taken-over holding" "$KOUT $(cat "$T/err")"
[ "$(col "$OUT" 2)" = "Feature 4: Plugin sandbox,Feature 1: Plugin manifest,Feature 6: CLI,Feature 7: Guides,Feature 3: Plugin registry,Feature 2: Plugin loader," ] \
    && ok "the queue is unblocked first, then blocked, and done or held units are left out" || bad "the queue order" "$(col "$OUT" 2)"
grep -qF '| Waiting to be assigned | Feature 2: Plugin loader | N/A | N/A | waits on feature 1 | assigned as the cap frees, 2 of 2 in line |' <<<"$OUT" \
    && ok "a queued row reads N/A for session and PR, and its place in line" || bad "a queued row" "$OUT"
if grep -qE '(^|[^0-9A-Za-z])[0-9a-f]{7,40}([^0-9A-Za-z]|$)' <<<"$OUT"; then bad "no commit hash is shown" "$OUT"; else ok "no commit hash is shown"; fi
if grep -qE '(^|[^[])#1[0-9]([^]]|$)' <<<"$OUT"; then bad "no bare pull request number" "$OUT"; else ok "no bare pull request number"; fi

# A unit parked on a decision, one whose scoping alone landed, and a holding
# scoping alone: their rows say so.
jq '(.units[] | select(.unit == "Feature 3")).awaiting = "4"
    | .units += [{unit: "Feature 9", title: "Definitions", status: "Not started", done: false, blocked: false, blocked_by: [], holding: null,
                  follow_up: {after: "acme/widgets#41", next: "/shirabe:execute docs/plans/PLAN-definitions.md"}}]
    | .holdings += [{worker: "plugin-spec", unit: "Feature 10: Spec", phase: "scoping", dispatch_status: "dispatched", parked: false, pull_request: ""}]' "$F" > "$T/pick-routes.json"
ROUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-routes.json" 2> "$T/err")
grep -qF '| Waiting to be assigned | Feature 3: Plugin registry | N/A | N/A | waits on decision 4 | parked until the decision is settled |' <<<"$ROUT" \
    && ok "a parked unit waits on its decision" || bad "a parked unit waits on its decision" "$ROUT $(cat "$T/err")"
grep -qF '| Waiting to be assigned | Feature 9: Definitions | N/A | N/A | scoping landed in acme/widgets#41 | its execution: /shirabe:execute docs/plans/PLAN-definitions.md |' <<<"$ROUT" \
    && ok "a follow-up names its scoping and its execution" || bad "a follow-up names its scoping and its execution" "$ROUT"
grep -qF '| Ongoing | Feature 10: Spec | `plugin-spec` | none yet | scoping |' <<<"$ROUT" \
    && ok "a holding scoping alone reads scoping" || bad "a holding scoping alone reads scoping" "$ROUT"

# A unit whose work landed and whose verdict is owed: its own Ongoing row,
# never queued and never ready to assign. On v1 to v3 the pick facts read it
# not done; on roadmap/v4 done with takes_work false. Both render the same.
owed_row='| Ongoing | Feature 3: Plugin registry | N/A | N/A | landed, verdict owed | its verdict is given at the next pass |'
for shape in 'v3:.done = false' 'v4:.done = true | .takes_work = false'; do
    jq "(.units[] | select(.unit == \"Feature 3\")) |= (.verdict_owed = true | ${shape#*:})" "$F" > "$T/pick-owed.json"
    VOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-owed.json" 2> "$T/err")
    [ "$(grep -F '| Feature 3' <<<"$VOUT")" = "$owed_row" ] \
        && ok "${shape%%:*}: a verdict-owed unit has one row, landed with its verdict owed" \
        || bad "${shape%%:*}: a verdict-owed unit's row" "$VOUT $(cat "$T/err")"
    if grep -F '| Feature 3' <<<"$VOUT" | grep -qF 'ready to assign'; then
        bad "${shape%%:*}: a verdict-owed unit never reads ready to assign" "$VOUT"
    else ok "${shape%%:*}: a verdict-owed unit never reads ready to assign"; fi
    [ "$(kinds "$VOUT")" = "Ready to merge,Ready to merge,Ongoing,Ongoing,Waiting to be assigned," ] \
        && ok "${shape%%:*}: the owed row is Ongoing, and the queue holds the rest" || bad "${shape%%:*}: the owed row's kind" "$(kinds "$VOUT")"
    grep -qF '| Waiting to be assigned | Feature 2: Plugin loader | N/A | N/A | waits on feature 1 | assigned as the cap frees, 1 of 1 in line |' <<<"$VOUT" \
        && ok "${shape%%:*}: the queue counts its place in line without the owed unit" || bad "${shape%%:*}: the queue without the owed unit" "$VOUT"
done

OUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest --next plugin-cli="open its draft" --next "Feature 3=held for the 1.4 release" "$F")
grep -qF '| `plugin-cli` | none yet | executing | open its draft |' <<<"$OUT" && ok "--next sets a session's next step" || bad "--next for a session" "$OUT"
grep -qF '| ready to assign | held for the 1.4 release |' <<<"$OUT" && ok "--next sets a queued unit's next step" || bad "--next for a unit" "$OUT"
jq '.holdings[0].phase = "held" | .holdings = [.holdings[0]]' "$F" > "$T/one.json"
OUT=$(bash "$V" "$T/one.json")
grep -qF '| checks passed; merge held by your direction | merge 1 of 1 |' <<<"$OUT" \
    && ok "one ready row needs no merge order, and a held one says so" || bad "a single held ready row" "$OUT"

refused() { # refused <label> <stderr substring> <args...>
    local label=$1 want=$2 out rc; shift 2
    out=$(bash "$V" "$@" 2> "$T/err"); rc=$?
    if [ "$rc" = 65 ] && [ -z "$out" ] && grep -qF -- "$want" "$T/err"; then ok "$label"
    else bad "$label" "exit $rc, stdout [$out], stderr [$(cat "$T/err")]"; fi
}
refused "two ready without a merge order is refused" "--merge-order is required" "$F"
refused "a merge order missing a ready session is refused" "exactly once" --merge-order plugin-sandbox "$F"
refused "a merge order naming a session twice is refused" "exactly once" --merge-order plugin-sandbox,plugin-sandbox,plugin-manifest "$F"
refused "a merge order naming an ongoing session is refused" "exactly once" --merge-order plugin-sandbox,plugin-manifest,plugin-cli "$F"
refused "--blocked on a session with no holding is refused" "no holding" --merge-order plugin-sandbox,plugin-manifest --blocked nobody="credential X" "$F"
refused "--blocked on a ready session is refused" "a ready session" --merge-order plugin-sandbox,plugin-manifest --blocked plugin-sandbox="credential X" "$F"
jq '.holdings[2].pull_request = "#16"' "$F" > "$T/bare.json"
refused "a bare pull request number is refused, never shown" "plugin-cli: the pull request cell is not a link" --merge-order plugin-sandbox,plugin-manifest "$T/bare.json"
jq '.holdings[2].pull_request = "[#17](https://github.com/acme/widgets/pull/16)"' "$F" > "$T/mismatch.json"
refused "a link whose two numbers differ is refused" "not a link" --merge-order plugin-sandbox,plugin-manifest "$T/mismatch.json"
refused "a hash in a next step is refused" "a commit hash" --merge-order plugin-sandbox,plugin-manifest --next "plugin-cli=rebase onto 0123abcd" "$F"
jq '.units[2].title = "Registry at 0123456789abcdef0123456789abcdef01234567"' "$F" > "$T/hash.json"
refused "a hash in a unit's title is refused" "a commit hash" --merge-order plugin-sandbox,plugin-manifest "$T/hash.json"
echo '[]' > "$T/arr.json"
refused "input that isn't the pick facts is refused" "not the pick facts" "$T/arr.json"
bash "$V" --blocked nope "$F" > /dev/null 2>&1; [ $? = 64 ] && ok "a flag without = is a usage error" || bad "a flag without = is a usage error"

OUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest --next "plugin-cli=a | b" "$F")
grep -qF '| a \| b |' <<<"$OUT" && ok "a pipe in a cell is escaped" || bad "a pipe in a cell is escaped" "$OUT"

echo "== need kinds =="
MO=(--merge-order plugin-sandbox,plugin-manifest)
needcell() { bash "$V" "${MO[@]}" --blocked "plugin-cli=$1" "$F" 2> "$T/err" | grep -F '| Blocked on you |' | awk -F' \\| ' '{print $6}' | sed 's/ |$//'; }
eq_() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3] $(cat "$T/err")"; fi; }
eq_ "a credential is worded for its cell" "credential: NPM_TOKEN" "$(needcell 'credential NPM_TOKEN')"
eq_ "a reserved step is worded for its cell" "merge https://github.com/acme/widgets/pull/14, reserved for a person" \
    "$(needcell 'reserved-step merge https://github.com/acme/widgets/pull/14')"
eq_ "access is worded for its cell" "access to acme/secret" "$(needcell 'access acme/secret')"
# A release that waits on a person's grant has no pull request or issue until
# it is drafted (#2660): it names the repository's releases page or the tag
# it will have. Only a release takes those links.
eq_ "a reserved release names the releases page" "release https://github.com/acme/widgets/releases, reserved for a person" \
    "$(needcell 'reserved-step release https://github.com/acme/widgets/releases')"
eq_ "a reserved release names the tag it will have" "release https://github.com/acme/widgets/releases/tag/v1.4.0, reserved for a person" \
    "$(needcell 'reserved-step release https://github.com/acme/widgets/releases/tag/v1.4.0')"
eq_ "a reserved release still takes a pull request" "release acme/widgets#14, reserved for a person" \
    "$(needcell 'reserved-step release acme/widgets#14')"
for need in "reserved-step merge https://github.com/acme/widgets/releases" \
    "reserved-step close https://github.com/acme/widgets/releases/tag/v1.4.0" \
    "reserved-step teardown https://github.com/acme/widgets/releases"; do
    refused "a releases link goes with a release only: [$need]" "names a pull request or an issue" \
        --merge-order plugin-sandbox,plugin-manifest --blocked "plugin-cli=$need" "$F"
done
for need in "reserved-step release https://github.com/acme/widgets/releases/tag/" \
    "reserved-step release https://github.com/acme/widgets/releases/tag/.." \
    "reserved-step release https://github.com/acme/widgets/releases/tag/v1/x" \
    "reserved-step release https://example.com/acme/widgets/releases" \
    "reserved-step release https://github.com/acme/widgets/releases/latest" \
    "reserved-step release https://github.com/acme/../releases"; do
    refused "a release link that isn't a releases page or tag is refused: [$need]" \
        "reserved-step release names a pull request, an issue, the releases page or a release tag" \
        --merge-order plugin-sandbox,plugin-manifest --blocked "plugin-cli=$need" "$F"
done
# A coordinator bound to its dispatch hands a reserved merge, close, release
# or teardown to its dispatcher, its escalation target, never to a person; a
# forced transition and a host change stay a person's.
MO=(--merge-order plugin-sandbox,plugin-manifest --dispatcher lead-1a2b3c4d)
eq_ "bound: a reserved close goes to the dispatcher" "close https://github.com/acme/widgets/issues/34, for dispatcher lead-1a2b3c4d" \
    "$(needcell 'reserved-step close https://github.com/acme/widgets/issues/34')"
eq_ "bound: a reserved release by its tag goes to the dispatcher" "release https://github.com/acme/widgets/releases/tag/v1.4.0, for dispatcher lead-1a2b3c4d" \
    "$(needcell 'reserved-step release https://github.com/acme/widgets/releases/tag/v1.4.0')"
eq_ "bound: a teardown goes to the dispatcher" "teardown #34, for dispatcher lead-1a2b3c4d" "$(needcell 'reserved-step teardown #34')"
eq_ "bound: a teardown on a handoff comment goes to the dispatcher" \
    "teardown https://github.com/acme/gadgets/pull/3#issuecomment-77, for dispatcher lead-1a2b3c4d" \
    "$(needcell 'reserved-step teardown https://github.com/acme/gadgets/pull/3#issuecomment-77')"
eq_ "bound: a host change stays a person's" "host /srv/ws/instance-3, reserved for a person" "$(needcell 'reserved-step host /srv/ws/instance-3')"
eq_ "bound: other needs are worded as before" "credential: NPM_TOKEN" "$(needcell 'credential NPM_TOKEN')"
# A step the gate table denies is a person's whatever the other rows' seat.
HC="held by the gate table: gate table denies issue-close: [gate.operations] issue-close, issue-close is mapped to deny"
MO=(--merge-order plugin-sandbox,plugin-manifest --dispatcher lead-1a2b3c4d --held "plugin-cli=$HC")
eq_ "--held: the row is a person's, naming the table, under --dispatcher" "close #34, reserved for a person ($HC)" "$(needcell 'reserved-step close #34')"
refused "--held goes with a merge, close or release" "--held goes with a reserved-step merge, close or release" \
    "${MO[@]}" --blocked "plugin-cli=reserved-step teardown #34" "$F"
bash "$V" --held "plugin-cli=the owner said no" "$F" > /dev/null 2>&1
eq_ "--held takes only a gate table's cause" 64 $?
# A manager nothing dispatched: its escalation target is the person who
# started it, named in the cell.
MO=(--merge-order plugin-sandbox,plugin-manifest --root)
eq_ "root: a merge is for the person who started the run" "merge #14, for the person who started this run" "$(needcell 'reserved-step merge #14')"
eq_ "root: a teardown too" "teardown #34, for the person who started this run" "$(needcell 'reserved-step teardown #34')"
eq_ "root: a wedged run's way forward is for the person who started the run, naming the state it skips" \
    "transition coordinate-manager-a-20260926T080000Z past verification, for the person who started this run" \
    "$(needcell 'reserved-step transition coordinate-manager-a-20260926T080000Z verification')"
eq_ "root: a host change stays reserved for a person" "host /srv/ws/instance-3, reserved for a person" \
    "$(needcell 'reserved-step host /srv/ws/instance-3')"
MO=(--merge-order plugin-sandbox,plugin-manifest --root --dispatcher lead-1a2b3c4d)
eq_ "--dispatcher wins over --root" "merge #14, for dispatcher lead-1a2b3c4d" "$(needcell 'reserved-step merge #14')"
eq_ "bound: a wedged run's way forward is the dispatcher's" "transition manager-a past review, for dispatcher lead-1a2b3c4d" \
    "$(needcell 'reserved-step transition manager-a review')"
MO=(--merge-order plugin-sandbox,plugin-manifest --dispatcher -)
eq_ "bound, dispatcher unnamed: the dispatcher's" "merge #14, for the dispatcher" "$(needcell 'reserved-step merge #14')"
refused "bound: only the dispatcher's name is left out of the hash scan" "a cell holds a commit hash" \
    --merge-order plugin-sandbox,plugin-manifest --dispatcher lead-1a2b3c4d --next "plugin-cli=rebase onto abc1234" "$F"
refused "bound: the dispatcher's suffix alone is still a hash elsewhere" "a cell holds a commit hash" \
    --merge-order plugin-sandbox,plugin-manifest --dispatcher lead-1a2b3c4d --next "plugin-cli=rebase onto 1a2b3c4d" "$F"
bash "$V" --dispatcher abc1234 "$F" > /dev/null 2>&1; [ $? = 64 ] && ok "a hash-shaped dispatcher is a usage error" || bad "a hash-shaped dispatcher is a usage error"
MO=(--merge-order plugin-sandbox,plugin-manifest)
eq_ "without --dispatcher: a reserved close is a person's, as before" "close #34, reserved for a person" "$(needcell 'reserved-step close #34')"
# --called (#1519): the refusals that need no run. A pass, checked against a
# director's recorded call, is walked in alignment_engine_test.sh.
CH=0123456789abcdef0123456789abcdef01234567
refused "--called needs --session" "--called needs --session" \
    --merge-order plugin-sandbox,plugin-manifest --blocked "plugin-cli=reserved-step merge acme/widgets#14" --called "plugin-cli=$CH" "$F"
refused "--called goes with a merge" "--called goes with a reserved-step merge" \
    --merge-order plugin-sandbox,plugin-manifest --blocked "plugin-cli=reserved-step close acme/widgets#14" --called "plugin-cli=$CH" "$F"
refused "--called names a blocked session" "--called names a session --blocked doesn't" \
    --merge-order plugin-sandbox,plugin-manifest --called "plugin-cli=$CH" "$F"
bash "$V" --called "plugin-cli=abc1234" "$F" > /dev/null 2>&1; [ $? = 64 ] && ok "a --called head that isn't 40 hex is a usage error" || bad "a --called head that isn't 40 hex is a usage error"
refused "without --called a 40-hex head in a cell is still a hash" "a cell holds a commit hash" \
    --merge-order plugin-sandbox,plugin-manifest --next "plugin-cli=merge at $CH" "$F"
bash "$V" --dispatcher '../x' "$F" > /dev/null 2>&1; [ $? = 64 ] && ok "a dispatcher that isn't an instance name is a usage error" || bad "a dispatcher that isn't an instance name is a usage error"
for need in "decide whether to ship" "a product call: which config format" "credential" "credential two words" \
    "reserved-step deploy #12" "reserved-step merge somewhere" "access not-a-repo" "your call on the pin" \
    "credential decide-whether-to-ship" "access ../.."; do
    refused "--blocked refuses a need outside the kinds: [$need]" "refused" "${MO[@]}" --blocked "plugin-cli=$need" "$F"
done

echo "== --next against the phrasing list =="
while IFS= read -r p || [ -n "$p" ]; do
    [ -n "$p" ] || continue
    refused "--next refuses [$p]" "reads as a decision" "${MO[@]}" --next "plugin-cli=$p" "$F"
done < "$HERE/testdata/decision-phrasings/decision.txt"
while IFS= read -r p || [ -n "$p" ]; do
    [ -n "$p" ] || continue
    bash "$V" "${MO[@]}" --next "plugin-cli=$p" "$F" > /dev/null 2> "$T/err" && ok "--next accepts [$p]" || bad "--next accepts [$p]" "$(cat "$T/err")"
done < "$HERE/testdata/decision-phrasings/no-match.txt"

echo "== decision rows =="
ESC='{"decision": "4", "round": "1", "question": "Ship without the arm64 build?", "state": "escalated", "verdict": "escalate", "recommendation": "wait", "reason": "the release requires it", "target": "a person", "owed": ""}'
jq --argjson e "$ESC" '.decisions = [$e,
    ($e + {decision: "5", question: "Adopt the new schema?", target: "coordinator schema-rr"}),
    {decision: "6", round: "0", question: "Which helper?", state: "proposed", verdict: "", reason: "", recommendation: "", target: "", owed: ""},
    {decision: "7", round: "0", question: "Before or after the rebuild?", state: "coordinator-verdict", verdict: "hold", reason: "the lock benchmark", recommendation: "", target: "", owed: ""}]' \
    "$F" > "$T/dec.json"
OUT=$(bash "$V" "${MO[@]}" "$T/dec.json" 2> "$T/err")
grep -qF '| Blocked on you | Ship without the arm64 build? | N/A | N/A | decide | recommended: wait, because the release requires it |' <<<"$OUT" \
    && ok "an escalation to a person is a Blocked on you row with its recommendation and reason" || bad "an escalation to a person is a Blocked on you row" "$OUT $(cat "$T/err")"
grep -qF '| Ongoing | Adopt the new schema? | N/A | N/A | with `schema-rr` for a decision | N/A |' <<<"$OUT" \
    && ok "an escalation to a coordinator is Ongoing, asking the reader nothing" || bad "an escalation to a coordinator is Ongoing" "$OUT"
grep -qF '| Ongoing | Which helper? | N/A | N/A | with me for a verdict | N/A |' <<<"$OUT" \
    && ok "a proposed entry is with me for a verdict" || bad "a proposed entry is with me for a verdict" "$OUT"
grep -qF '| Ongoing | Before or after the rebuild? | N/A | N/A | with me for a verdict, waiting on the lock benchmark | N/A |' <<<"$OUT" \
    && ok "a held entry says what it waits on" || bad "a held entry says what it waits on" "$OUT"
[ "$(printf '%s\n' "$OUT" | grep -c '| Blocked on you |')" = 1 ] \
    && ok "only the escalation to a person asks the reader" || bad "only the escalation to a person asks the reader" "$OUT"
jq '.decisions[0].reason = " "' "$T/dec.json" > "$T/dec-noreason.json"
refused "a decision row without its reason is refused" "recommendation and reason" "${MO[@]}" "$T/dec-noreason.json"
jq '.decisions[0].recommendation = ""' "$T/dec.json" > "$T/dec-norec.json"
refused "a decision row without its recommendation is refused" "recommendation and reason" "${MO[@]}" "$T/dec-norec.json"
# An entry held by a question carries no Recommendation (shirabe#2306): its
# cell names the question, with no empty option, and its reason when it has one.
# koto shows the question open, and its content can't be read here.
QK="$QSTUB/raiser-a_000000000002"
echo '{"identity":"raiser-a/000000000002","open":true}' > "$QK.history"
jq '.decisions[0] += {recommendation: "", reason: "", identity: "raiser-a/000000000002"}' "$T/dec.json" > "$T/dec-q.json"
OUT=$(bash "$V" "${MO[@]}" "$T/dec-q.json" 2> "$T/err")
grep -qF '| Blocked on you | Ship without the arm64 build? | N/A | N/A | decide | options and recommendation in question `raiser-a/000000000002` |' <<<"$OUT" \
    && ok "a held entry with no recommendation names its question" || bad "a held entry with no recommendation names its question" "$OUT $(cat "$T/err")"
grep -q 'recommended: ,' <<<"$OUT" && bad "no cell renders an empty option" "$OUT" || ok "no cell renders an empty option"
jq '.decisions[0].reason = "the owner asked"' "$T/dec-q.json" > "$T/dec-q2.json"
OUT=$(bash "$V" "${MO[@]}" "$T/dec-q2.json" 2> "$T/err")
grep -qF 'options and recommendation in question `raiser-a/000000000002`, because the owner asked |' <<<"$OUT" \
    && ok "  ... with its reason when it has one" || bad "  ... with its reason when it has one" "$OUT $(cat "$T/err")"

echo "== koto's view of a decision row's question (shirabe#2333) =="
# pv <facts>: the table, its exit status in $RC, the stub's calls in $CALLS.
pv() { : > "$QSTUB/calls"; OUT=$(bash "$V" "${MO[@]}" "$1" 2> "$T/err"); RC=$?; CALLS=$(cat "$QSTUB/calls"); }
QROW='| Ship without the arm64 build? | N/A | N/A |'
cp "$T/dec-q.json" "$T/dec-q.orig"
pv "$T/dec-q.json"
[ "$CALLS" = "$(printf 'decisions history raiser-a/000000000002\ndecisions content read raiser-a/000000000002')" ] \
    && ok "an open entry escalated to a person costs one history read and one content read" || bad "the reads for an open escalated entry" "$CALLS"
cmp -s "$T/dec-q.json" "$T/dec-q.orig" \
    && ok "  ... and the input facts are left as they were" || bad "  ... and the input facts are left as they were" "$(cat "$T/dec-q.json")"
for o in withdrawn answered; do
    echo "{\"identity\":\"raiser-a/000000000002\",\"open\":false,\"answer\":{\"session\":\"s\",\"id\":3,\"outcome\":\"$o\",\"text\":\"x\"}}" > "$QK.history"
    pv "$T/dec-q.json"
    if [ "$RC" = 0 ] && ! grep -qF "| Blocked on you $QROW" <<<"$OUT" \
        && grep -qF "| Ongoing $QROW closed in koto ($o) | the record settles it at its next decision step |" <<<"$OUT"; then
        ok "a question koto shows $o is not Blocked on you, and reads closed under Ongoing"
    else bad "a question koto shows $o is not Blocked on you" "exit $RC: $OUT $(cat "$T/err")"; fi
    [ "$CALLS" = "decisions history raiser-a/000000000002" ] \
        && ok "  ... with no content read for a closed question" || bad "  ... with no content read for a closed question" "$CALLS"
done
echo '{"identity":"raiser-a/000000000002","open":true}' > "$QK.history"
echo '{"context":"c","problem":"p","ask":"a","question":"q","options":[{"label":"wait","reason":"the release requires it"},{"label":"ship","reason":"users asked"}],"ground":"g","waiting":[],"label":"arm64"}' > "$QK.content"
pv "$T/dec-q.json"
[ "$RC" = 0 ] && grep -qF "| Blocked on you $QROW decide | recommended: wait, because the release requires it |" <<<"$OUT" \
    && ok "an open question escalated to a person shows koto's recommendation and its reason" || bad "koto's recommendation and reason" "exit $RC: $OUT $(cat "$T/err")"
pv "$T/dec-q2.json"
grep -qF "| decide | recommended: wait, because the release requires it |" <<<"$OUT" \
    && ok "  ... in place of the pointer and the record's reason" || bad "  ... in place of the pointer and the record's reason" "$OUT $(cat "$T/err")"
echo '{"context":"c","problem":"p","ask":"a","question":"q","need":"credential","needed":"NPM_TOKEN for the publish job","ground":"g","waiting":[],"label":"npm"}' > "$QK.content"
pv "$T/dec-q.json"
[ "$RC" = 0 ] && grep -qF "| Blocked on you $QROW decide | needed (credential): NPM_TOKEN for the publish job |" <<<"$OUT" \
    && ok "a question that states a need shows the need" || bad "a question that states a need" "exit $RC: $OUT $(cat "$T/err")"
POINTER="| Blocked on you $QROW decide | options and recommendation in question \`raiser-a/000000000002\` |"
echo '{"options":[{"label":"rebase onto 0123abcd","reason":"the base moved"},{"label":"merge","reason":"x"}]}' > "$QK.content"
pv "$T/dec-q.json"
[ "$RC" = 0 ] && grep -qF "$POINTER" <<<"$OUT" \
    && ok "hash-shaped content falls back to the pointer, never a refusal" || bad "hash-shaped content falls back to the pointer" "exit $RC: $OUT $(cat "$T/err")"
echo '{"options":[{"label":"wait","reason":"r"},{"label":"ship","reason":"s"}]}' > "$QK.content"
echo 4 > "$QK.content.rc"
pv "$T/dec-q.json"
[ "$RC" = 0 ] && grep -qF "$POINTER" <<<"$OUT" \
    && ok "a content read koto fails falls back to the pointer" || bad "a failed content read falls back to the pointer" "exit $RC: $OUT $(cat "$T/err")"
rm -f "$QK.content" "$QK.content.rc"
echo 2 > "$QK.history.rc"
pv "$T/dec-q.json"
[ "$RC" = 0 ] && grep -qF "| Blocked on you $QROW decide; koto not read (koto could not read the question) | options and recommendation in question" <<<"$OUT" \
    && ok "an unread history read keeps the row, saying koto was not read" || bad "an unread history read" "exit $RC: $OUT $(cat "$T/err")"
[ "$CALLS" = "decisions history raiser-a/000000000002" ] && ok "  ... with no content read" || bad "  ... with no content read" "$CALLS"
rm -f "$QK.history.rc"
echo 3 > "$QK.history.sleep"
OUT=$(RECONCILE_READ_DEADLINE=1 bash "$V" "${MO[@]}" "$T/dec-q.json" 2> "$T/err"); RC=$?
[ "$RC" = 0 ] && grep -qF "| Blocked on you $QROW decide; koto not read (timed out after 1s) |" <<<"$OUT" \
    && ok "a history read past its deadline reads not read, timed out" || bad "a history read past its deadline" "exit $RC: $OUT $(cat "$T/err")"
rm -f "$QK.history.sleep"
# A question raised by a session named after its instance: the identity's
# suffix reads like a hash, and is left out of the scan as the dispatcher's
# name is, so the row renders instead of refusing the table.
HQ=work-1a2b3c4d/000000000007
echo "{\"identity\":\"$HQ\",\"open\":true}" > "$QSTUB/work-1a2b3c4d_000000000007.history"
jq --arg q "$HQ" '.decisions[0] += {recommendation: "", reason: "", identity: $q}' "$T/dec.json" > "$T/dec-hq.json"
pv "$T/dec-hq.json"
[ "$RC" = 0 ] && grep -qF "options and recommendation in question \`$HQ\` |" <<<"$OUT" \
    && ok "a question-held entry never refuses the table, even with a hash-like session name" || bad "a question-held entry never refuses the table" "exit $RC: $OUT $(cat "$T/err")"
jq '.decisions[0].recommendation = "rebase onto 0123abcd"' "$T/dec-hq.json" > "$T/dec-hq2.json"
refused "  ... while a hash elsewhere in its row is still refused" "a cell holds a commit hash" "${MO[@]}" "$T/dec-hq2.json"
# An entry escalated to a coordinator reads its history only, and a closed one
# leaves its row for the closed one.
echo '{"identity":"raiser-a/000000000002","open":false,"answer":{"outcome":"settled"}}' > "$QK.history"
jq '.decisions[1] += {identity: "raiser-a/000000000002"} | .decisions = [.decisions[1]]' "$T/dec.json" > "$T/dec-cq.json"
pv "$T/dec-cq.json"
[ "$RC" = 0 ] && grep -qF '| Ongoing | Adopt the new schema? | N/A | N/A | closed in koto (settled) | the record settles it at its next decision step |' <<<"$OUT" \
    && ! grep -qF 'for a decision' <<<"$OUT" \
    && ok "an entry escalated to a coordinator whose question closed reads closed, once" || bad "a coordinator entry whose question closed" "exit $RC: $OUT $(cat "$T/err")"
[ "$CALLS" = "decisions history raiser-a/000000000002" ] \
    && ok "  ... with one history read and no content read" || bad "  ... with one history read and no content read" "$CALLS"
# Pick facts with no question identity make no koto read.
pv "$T/dec.json"
[ -z "$CALLS" ] && ok "entries with no question make no koto read" || bad "entries with no question make no koto read" "$CALLS"

# Pauses: a line above the table, the paused rows saying so, the table unchanged.
jq '.pauses = [{standing: "s4", kind: "pause", on: "all", until: "time 2026-10-07T14:00Z", what: "x", owner: "the human", relayed_by: "the process owner", set: "2026-10-01T19:37Z", state: "in-force"},
               {standing: "s5", kind: "pause", on: "Feature 9", until: "lifted", what: "y", owner: "the human", relayed_by: "", set: "2026-10-02T13:10Z", state: "met"}]
    | .paused_all = "s4" | (.holdings[] | select(.worker == "plugin-sandbox" or .worker == "plugin-cli")).paused = "s4"
    | (.units[] | select(.unit == "Feature 2")).paused = "s4"' "$F" > "$T/pick-paused.json"
POUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-paused.json" 2> "$T/err"); RC=$?
[ "$RC" = 0 ] && ok "paused facts render" || bad "paused facts render" "exit $RC: $(cat "$T/err")"
[ "$(head -1 <<<"$POUT")" = "Paused: s4 on all, since 2026-10-01 19:37 UTC, until 2026-10-07 14:00 UTC (the human, relayed by the process owner); s5 on Feature 9, since 2026-10-02 13:10 UTC, until a person resumes it (the human), met, to end" ] \
    && ok "one line above the table names every pause, since when, until what and who" || bad "the pause line" "$(head -1 <<<"$POUT")"
[ "$(printf '%s\n' "$POUT" | sed -n 3p)" = "| Kind | Unit | Session | PR | Status | Next or needs |" ] \
    && ok "  ... and the table follows it with its six columns" || bad "  ... and the table follows it" "$POUT"
grep -qF '| `plugin-sandbox` | [#14](https://github.com/acme/widgets/pull/14) | checks passed; held by pause s4 |' <<<"$POUT" \
    && ok "a ready pull request a pause holds says so" || bad "a ready pull request a pause holds says so" "$POUT"
cli_rows=$(grep -F '| `plugin-cli` |' <<<"$POUT")
grep -qF '| `plugin-cli` |' <<<"$POUT" && grep -qF '| paused (s4) |' <<<"$cli_rows" \
    && ok "an ongoing holding a pause holds reads paused" || bad "an ongoing holding a pause holds reads paused" "$POUT"
f2_rows=$(grep -F '| Feature 2' <<<"$POUT")
grep -qF '| held by pause s4 |' <<<"$f2_rows" \
    && ok "a queued unit a pause holds says so in its next cell" || bad "a queued unit a pause holds says so" "$POUT"
NOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$F" 2> "$T/err")
[ "$(head -1 <<<"$NOUT")" = "| Kind | Unit | Session | PR | Status | Next or needs |" ] \
    && ok "with no pause the table starts at its header" || bad "with no pause the table starts at its header" "$NOUT"
grep -qF 'the table is undated: pass --session' "$T/err" \
    && ok "without --session stderr says the table is undated" || bad "without --session stderr says the table is undated" "$(cat "$T/err")"

# Claims (pick-facts.sh, scripts/lib/claim-state.sh): a unit held or contested
# elsewhere goes on one Held elsewhere line above the table, after Paused,
# and out of the queue; an unreadable one stays queued and says so.
# held <unit> <issue> <claim> <via> <holders-json> <age_hours> <silent>
held() {
    jq -nc --arg u "$1" --arg i "$2" --arg c "$3" --arg v "$4" --argjson h "$5" --argjson a "$6" --argjson s "$7" \
        '{unit: $u, number: 0, title: "T", status: "Not started", done: false, blocked: false, blocked_by: [], blocker_landed: false,
          holding: null, issue: $i, claim: $c, holders: $h, claim_via: $v, pr_open: ($v == "pr"), last_activity: "",
          age_hours: $a, silent: $s}'
}
CLAIMED=$(jq -nc --argjson a "$(held M8 acme/widgets#12 held assignee '["alice"]' 72 false)" \
    --argjson b "$(held M9 acme/widgets#14 held pr '["bob"]' 216 true)" \
    --argjson c "$(held M10 acme/widgets#15 contested assignee '["carol"]' 400 false)" \
    --argjson d "$(held M11 acme/widgets#16 held roadmap '["dave"]' 720 false)" \
    --argjson e "$(held M12 acme/tools#17 contested pr '["eve", "ghost"]' 10 false)" \
    --argjson f "$(held M13 acme/widgets#18 free none '[]' 900 false)" \
    --argjson g "$(held M14 acme/widgets#19 unreadable none '[]' 0 false | jq -c '.claim_reason = "the claim read failed"')" \
    '[$a, $b, $c, $d, $e, $f, $g]')
jq --argjson c "$CLAIMED" '.host = "acme/widgets" | .login = "me" | .units += $c' "$F" > "$T/pick-held.json"
HOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-held.json" 2> "$T/err"); RC=$?
[ "$RC" = 0 ] && ok "facts with claims render" || bad "facts with claims render" "exit $RC: $(cat "$T/err")"
[ "$(head -1 <<<"$HOUT")" = "Held elsewhere: #12 by @alice (3d); #14 by @bob, silent (9d); #15 contested by @me and @carol; #16 by @dave with the roadmap, no pull request; acme/tools#17 contested by @eve and @ghost" ] \
    && ok "one Held elsewhere line names each held unit, a silent one, a contested one and one held with the roadmap" || bad "the Held elsewhere line" "$(head -1 <<<"$HOUT")"
[ "$(printf '%s\n' "$HOUT" | sed -n 3p)" = "| Kind | Unit | Session | PR | Status | Next or needs |" ] \
    && ok "  ... and the table follows it" || bad "  ... and the table follows it" "$HOUT"
grep -qE '\| (M8|M9|M10|M11|M12): ' <<<"$HOUT" && bad "  ... a held or contested unit is not queued" "$HOUT" || ok "  ... a held or contested unit is not queued"
grep -qF '| Waiting to be assigned | M13: T (acme/widgets#18) | N/A | N/A | ready to assign |' <<<"$HOUT" \
    && ok "  ... a free unit is queued as before" || bad "  ... a free unit is queued as before" "$HOUT"
grep -qF '| Waiting to be assigned | M14: T (acme/widgets#19) | N/A | N/A | claim unreadable | its claim is read again at the next pass |' <<<"$HOUT" \
    && ok "  ... an unreadable claim stays queued and says so" || bad "  ... an unreadable claim stays queued and says so" "$HOUT"
# Silence is the facts' (168 hours in claim-state.sh): 167 hours is 6 days, not silent.
jq --argjson c "[$(held M8 acme/widgets#12 held assignee '["alice"]' 167 false)]" '.host = "acme/widgets" | .units += $c' "$F" > "$T/pick-167.json"
[ "$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-167.json" 2> "$T/err" | head -1)" = "Held elsewhere: #12 by @alice (6d)" ] \
    && ok "a unit held 167 hours is not named silent" || bad "a unit held 167 hours" "$(cat "$T/err")"
jq --argjson c "$CLAIMED" '.pauses = [{standing: "s4", kind: "pause", on: "all", until: "lifted", what: "x", owner: "the human", relayed_by: "", set: "2026-10-01T19:37Z", state: "in-force"}]
    | .host = "acme/widgets" | .login = "me" | .units += $c' "$F" > "$T/pick-held-paused.json"
HPOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-held-paused.json" 2> "$T/err")
[ "$(printf '%s\n' "$HPOUT" | sed -n 1p | cut -c1-8)|$(printf '%s\n' "$HPOUT" | sed -n 2p | cut -c1-15)|$(printf '%s\n' "$HPOUT" | sed -n 3p)" = "Paused: |Held elsewhere:|" ] \
    && ok "  ... after the Paused line, then a blank line" || bad "  ... after the Paused line" "$HPOUT"
jq '.units += [{unit: "M15", number: 0, title: "T", status: "Not started", done: false, blocked: false, blocked_by: [], blocker_landed: false,
                holding: null, issue: "acme/widgets#20", claim: "own", holders: [], claim_via: "roadmap", pr_open: false,
                last_activity: "", age_hours: 0, silent: false}]' "$F" > "$T/pick-own.json"
OOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-own.json" 2> "$T/err")
[ "$(head -1 <<<"$OOUT")" = "| Kind | Unit | Session | PR | Status | Next or needs |" ] && grep -qF '| M15: T (acme/widgets#20) | N/A | N/A | ready to assign |' <<<"$OOUT" \
    && ok "with nothing held there is no Held elsewhere line, and an own unit is queued" || bad "with nothing held" "$OOUT"

# --session: the facts are dated by their own coord/pick.json write and read
# stale once a record/meta write has a higher seq (the seat-progress design's
# rule). A stub koto answers `context history` from files and logs each call.
mkdir -p "$T/bin" "$T/hist"
cat > "$T/bin/koto" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
if [ "$1 $2 $3 $4" = "context get run-a coord/authority_read.json" ]; then cat "$STUB_DIR/auth.json" 2>/dev/null; exit; fi
[ "$1 $2" = "context history" ] || exit 9
[ "$3" = run-a ] || exit 1
case "$4" in
    coord/pick.json) cat "$STUB_DIR/pick.hist" ;;
    record/meta) cat "$STUB_DIR/meta.hist" ;;
    *) exit 9 ;;
esac
STUB
chmod +x "$T/bin/koto"
export STUB_DIR="$T/hist"
if command -v sha256sum > /dev/null 2>&1; then SUM=$(sha256sum < "$F"); else SUM=$(shasum -a 256 < "$F"); fi
SUM=${SUM%% *}
# hist <file> <seq:time:hash>...: a history array, oldest first.
hist() {
    local out=$1; shift
    printf '%s\n' "$@" | jq -R 'split("|") | {seq: (.[0] | tonumber), timestamp: .[1], writer: "agent", hash: .[2], size: 1, state: .[3]}' \
        | jq -s . > "$out"
}
sv() { KOTO_BIN="$T/bin/koto" bash "$V" --merge-order plugin-sandbox,plugin-manifest --session run-a "$F" 2> "$T/err"; }
rows() { printf '%s\n' "$1" | grep '^| ' | grep -vc '^| Kind |'; }

# Fresh: the newest record/meta write is older than the facts.
hist "$T/hist/pick.hist" "40|2026-11-28T10:00:00.000Z|0000|pick_facts" "100|2026-11-29T22:10:31.512Z|$SUM|pick_facts"
hist "$T/hist/meta.hist" "90|2026-11-29T22:09:02.000Z|aa|record"
: > "$T/hist/calls"
FOUT=$(sv); RC=$?
[ "$RC" = 0 ] && ok "fresh facts render with --session" || bad "fresh facts render with --session" "exit $RC: $(cat "$T/err")"
[ "$(head -1 <<<"$FOUT")" = "Pick facts as of 2026-11-29 22:10 UTC." ] \
    && ok "the first line dates the facts by their own write" || bad "the first line dates the facts" "$FOUT"
[ "$(sed -n 3p <<<"$FOUT")" = "| Kind | Unit | Session | PR | Status | Next or needs |" ] \
    && ok "a blank line separates the date from the table" || bad "a blank line separates the date from the table" "$FOUT"
if grep -qF 'may be stale' <<<"$FOUT"; then bad "fresh facts carry no stale mark" "$FOUT"; else ok "fresh facts carry no stale mark"; fi
[ "$(tail -n +3 <<<"$FOUT")" = "$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$F" 2>/dev/null)" ] \
    && ok "fresh facts render the same rows as without --session" || bad "fresh facts render the same rows" "$FOUT"
[ "$(sort "$T/hist/calls")" = "$(printf 'context get run-a coord/authority_read.json\ncontext history run-a coord/pick.json\ncontext history run-a record/meta')" ] \
    && ok "the reads are two context histories and the authority baseline, all of the run's own session" || bad "the reads" "$(cat "$T/hist/calls")"

# Held at escalate: decision_raise wrote the record after the facts, and the
# record kept changing while the escalation's render failed; pick_facts never
# ran again.
hist "$T/hist/meta.hist" "90|2026-11-29T22:09:02.000Z|aa|record" "120|2026-11-29T23:01:44.100Z|bb|decision_raise" "160|2026-11-30T09:15:00.000Z|cc|escalate"
SOUT=$(sv); RC=$?
[ "$RC" = 0 ] && ok "stale facts still render" || bad "stale facts still render" "exit $RC: $(cat "$T/err")"
[ "$(head -1 <<<"$SOUT")" = "Pick facts as of 2026-11-29 22:10 UTC, may be stale: record changed after it, at 2026-11-29 23:01 UTC." ] \
    && ok "a run held at escalate: the facts read stale, as of their write, since the first record write after them" \
    || bad "a run held at escalate: the stale line" "$SOUT"
NR=$(rows "$SOUT"); NM=$(grep -c '(may be stale) |' <<<"$SOUT")
[ "$NR" -gt 0 ] && [ "$NR" = "$NM" ] && ok "every row's Status cell is marked (may be stale)" || bad "every row is marked" "$NR rows, $NM marked: $SOUT"
grep -qF '| Waiting to be assigned | Feature 2: Plugin loader | N/A | N/A | waits on feature 1 (may be stale) |' <<<"$SOUT" \
    && ok "a queued row's status keeps its words and adds the mark" || bad "a queued row's mark" "$SOUT"

# A tie is never stale.
hist "$T/hist/meta.hist" "100|2026-11-29T22:10:31.512Z|aa|pick_facts"
if sv | grep -qF 'may be stale'; then bad "a tie is never stale" "$(sv)"; else ok "a tie is never stale"; fi
# No record/meta write at all: fresh.
echo '[]' > "$T/hist/meta.hist"
[ "$(sv | head -1)" = "Pick facts as of 2026-11-29 22:10 UTC." ] && ok "a run with no record write reads fresh" || bad "no record write" "$(sv)"

# What the run holds and since when: the Authority lines, from the baseline
# authority-refresh.sh keeps, below the dated line and above the blank one.
jq -nc '{accepted: {read_at: "2026-11-29T22:00:00Z", state: "bound",
          held: [{authority: "merge-pr", since: "2026-11-29T08:15:42Z"},
                 {authority: "close-issue", since: "2026-11-28T10:00:00+02:00", since_at_or_before: true},
                 {authority: "cut-release"}],
          level: "autonomous", level_since: "2026-11-27T09:30:00Z", level_since_at_or_before: true},
         latest: {read_at: "2026-11-29T22:05:00Z", lookup: "failed", how: "niwa authority check exited non-zero or ran past its bound"}}' > "$T/hist/auth.json"
AOUT=$(sv)
echo "Authority lines:"; printf '%s\n' "$AOUT" | grep '^Authority:' | sed 's/^/    /'
[ "$(printf '%s\n' "$AOUT" | sed -n 2,7p)" = "$(printf '%s\n' \
    'Authority: merge-pr held since 2026-11-29 08:15 UTC' \
    'Authority: close-issue held since 2026-11-28 08:00 UTC or earlier' \
    'Authority: cut-release held since unknown' \
    'Authority: level autonomous since 2026-11-27 09:30 UTC or earlier' \
    'Authority: latest read failed at 2026-11-29 22:05 UTC (niwa authority check exited non-zero or ran past its bound)' '')" ] \
    && ok "the Authority lines name each authority, the level and a failed latest read, below the dated line" || bad "the Authority lines" "$AOUT"
jq '.latest = {read_at: "2026-11-29T22:05:00Z", lookup: "answered", state: "bound"} | .accepted.held = [.accepted.held[0]]' "$T/hist/auth.json" > "$T/hist/auth.new" && mv "$T/hist/auth.new" "$T/hist/auth.json"
grep -qF 'latest read failed' <<<"$(sv)" && bad "a latest read that didn't fail adds no failed line" "$(sv)" || ok "a latest read that didn't fail adds no failed line"
echo 'not json' > "$T/hist/auth.json"
[ "$(sv | sed -n 2p)" = "" ] && ok "a baseline that can't be read prints no Authority line" || bad "an unreadable baseline" "$(sv)"
rm -f "$T/hist/auth.json"

# The input must be the newest coord/pick.json the session wrote.
hist "$T/hist/pick.hist" "100|2026-11-29T22:10:31.512Z|$SUM|pick_facts" "200|2026-11-30T10:00:00.000Z|ffff|pick_facts"
ROUT=$(sv); RC=$?
[ "$RC" = 65 ] && [ -z "$ROUT" ] && grep -qF 'not the newest coord/pick.json' "$T/err" \
    && ok "an older copy of the facts is refused" || bad "an older copy is refused" "exit $RC: $ROUT $(cat "$T/err")"
echo '[]' > "$T/hist/pick.hist"
ROUT=$(sv); RC=$?
[ "$RC" = 65 ] && grep -qF 'run-a holds no coord/pick.json' "$T/err" \
    && ok "a session with no pick facts is refused" || bad "no pick facts" "exit $RC: $ROUT $(cat "$T/err")"
ROUT=$(KOTO_BIN="$T/bin/koto" bash "$V" --merge-order plugin-sandbox,plugin-manifest --session run-b "$F" 2> "$T/err"); RC=$?
[ "$RC" = 65 ] && grep -qF "koto can't read run-b's coord/pick.json history" "$T/err" \
    && ok "a koto read that fails refuses the table" || bad "a failed koto read" "exit $RC: $ROUT $(cat "$T/err")"
bash "$V" --session 'bad name' "$F" > /dev/null 2>&1; RC=$?
[ "$RC" = 64 ] && ok "a malformed session name is a usage error" || bad "a malformed session name" "exit $RC"

# A unit's recorded issue shows beside it, in a queued row and in the row of
# the holding that covers it; a queued roadmap unit pick lists as unpaired
# (no issue recorded) reads so, and is paired before it is offered.
jq '(.units[] | select(.unit == "Feature 4")).issue = "acme/widgets#40"
    | (.units[] | select(.unit == "Feature 3")).issue = "acme/widgets#30"
    | (.units[] | select(.unit == "Feature 2")).issue = null
    | .unpaired = ["Feature 2"]' "$F" > "$T/issues.json"
IOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/issues.json" 2> "$T/err"); RC=$?
[ "$RC" = 0 ] && ok "facts carrying issues render" || bad "facts carrying issues render" "exit $RC: $(cat "$T/err")"
grep -qF '| Waiting to be assigned | Feature 3: Plugin registry (acme/widgets#30) | N/A | N/A | ready to assign |' <<<"$IOUT" \
    && ok "a queued unit names its issue beside it" || bad "a queued unit names its issue beside it" "$IOUT"
grep -qF '| Ready to merge | Feature 4: Plugin sandbox (acme/widgets#40) | `plugin-sandbox` |' <<<"$IOUT" \
    && ok "a holding's row names the issue of the unit it covers" || bad "a holding's row names its unit's issue" "$IOUT"
grep -qF '| Waiting to be assigned | Feature 2: Plugin loader | N/A | N/A | unpaired: no issue recorded | pair it with roadmap-issues.sh ensure |' <<<"$IOUT" \
    && ok "an unpaired unit is marked as such" || bad "an unpaired unit is marked as such" "$IOUT"
grep -qF '| Ready to merge | Feature 1: Plugin manifest | `plugin-manifest` |' <<<"$IOUT" \
    && ok "a unit with no issue key reads as before" || bad "a unit with no issue key reads as before" "$IOUT"

# What niwa and GitHub report for each holding (pick-facts.sh's liveness,
# session name and refresh fields): the Session cell names the kept session
# name and the liveness with its reason; the PR cell is the live pull request
# with its state, a stale read's stored cell marked unread, or the conflict's
# candidates; a holding routed off-path says where it goes; and the manager's
# workers no holding names are listed below the table.
P='https://github.com/acme/widgets/pull'
jq --arg p "$P" '
    def h($w; $u): {worker: $w, unit: $u, phase: "executing", dispatch_status: "dispatched", parked: false, merged: false,
                    stale: false, conflict: null, route: null, pr_state: "", is_draft: null, pull_request: ""};
    .holdings = [
      (.holdings[0] + {session_name: "plugin_manifest-''0000aaa1", liveness: "live", reason: "listed", pr_state: "OPEN", is_draft: false}),
      (.holdings[1] + {liveness: "live", reason: "listed", pr_state: "OPEN", is_draft: false}),
      (h("plugin-live"; "Feature 6: CLI") + {session_name: "plugin_live-''0000aaa2", liveness: "live", reason: "listed",
          pull_request: "[#21](\($p)/21)", pr_state: "OPEN", is_draft: false}),
      (h("plugin-gone"; "Feature 7: Guides") + {session_name: "plugin_gone-''0000aaa3", liveness: "gone", reason: "not-listed",
          pull_request: "[#22](\($p)/22)", pr_state: "CLOSED", is_draft: false, route: "off-path"}),
      (h("plugin-unknown"; "Feature 8: Hooks") + {liveness: "unknown", reason: "listing-failed",
          pull_request: "[#23](\($p)/23)", pr_state: "OPEN", is_draft: true}),
      (h("plugin-merged"; "Feature 9: Themes") + {liveness: "gone", reason: "not-listed",
          pull_request: "[#24](\($p)/24)", pr_state: "MERGED", is_draft: false, merged: true, route: "off-path"}),
      (h("plugin-stale"; "Feature 10: Ports") + {liveness: "unknown", reason: "ambiguous",
          pull_request: "[#25](\($p)/25)", stale: true}),
      (h("plugin-conflict"; "Feature 11: Locks") + {liveness: "live", reason: "listed", conflict: ["#26", "#27"]}),
      (h("plugin-closed"; "Feature 12: Logs") + {liveness: "live", reason: "listed",
          pull_request: "[#28](\($p)/28)", pr_state: "CLOSED", is_draft: false})]
    | .orphans = [{session_name: "stray_one-''0000bbb1", instance_name: "ws+stray_one-''0000bbb1"},
                  {instance_name: "ws+stray_two-''0000bbb2"}, {session_name: "Not A Name"}]' "$F" > "$T/live.json"
LOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/live.json" 2> "$T/err"); RC=$?
[ "$RC" = 0 ] && ok "facts carrying liveness and the refresh render" || bad "facts carrying liveness and the refresh render" "exit $RC: $(cat "$T/err")"
grep -qF '| Ready to merge | Feature 1: Plugin manifest | `plugin-manifest`, session `plugin_manifest-''0000aaa1`, live (listed) | [#12]('"$P"'/12) | checks passed, ready to merge |' <<<"$LOUT" \
    && ok "a ready holding names its session and reads live with its reason" || bad "a ready holding names its session" "$LOUT"
grep -qF '| `plugin-sandbox`, live (listed) | [#14]('"$P"'/14) |' <<<"$LOUT" \
    && ok "a holding that keeps no session name shows its liveness alone" || bad "no kept session name" "$LOUT"
grep -qF '| Ongoing | Feature 6: CLI | `plugin-live`, session `plugin_live-''0000aaa2`, live (listed) | [#21]('"$P"'/21) | executing |' <<<"$LOUT" \
    && ok "a live holding whose cell was linked this visit shows that pull request, open" || bad "a linked holding" "$LOUT"
grep -qF '| Ongoing | Feature 7: Guides | `plugin-gone`, session `plugin_gone-''0000aaa3`, gone (not-listed) | [#22]('"$P"'/22) (closed) | ended outside the run | send it through the off-path event |' <<<"$LOUT" \
    && ok "a gone holding reads gone with its reason; a closed one routed off-path goes to the off-path event" || bad "a gone off-path holding" "$LOUT"
grep -qF '| `plugin-unknown`, unknown (listing-failed) | [#23]('"$P"'/23) (draft) |' <<<"$LOUT" \
    && ok "an unknown holding reads unknown with its reason, and a draft says so" || bad "an unknown draft holding" "$LOUT"
grep -qF '| `plugin-merged`, gone (not-listed) | [#24]('"$P"'/24) (merged) | ended outside the run | send it through the off-path event |' <<<"$LOUT" \
    && ok "a pull request merged outside the run reads merged and routes off-path, never merged-and-torn-down" || bad "a merged-outside holding" "$LOUT"
grep -qF '| `plugin-stale`, unknown (ambiguous) | [#25]('"$P"'/25) (stale, unread) | executing |' <<<"$LOUT" \
    && ok "a stale holding shows its stored cell marked unread, not a state" || bad "a stale holding" "$LOUT"
grep -qF '| `plugin-conflict`, live (listed) | conflict: #26, #27 | executing |' <<<"$LOUT" \
    && ok "a conflict names its candidates" || bad "a conflict names its candidates" "$LOUT"
grep -qF '| `plugin-closed`, live (listed) | [#28]('"$P"'/28) (closed) | executing | report at its next checkpoint |' <<<"$LOUT" \
    && ok "a closed pull request with a live worker reads closed and carries no route" || bad "a closed holding with a live worker" "$LOUT"
LTAIL2=$(tail -2 <<<"$LOUT")
[ "${LTAIL2%%$'\n'*}" = "" ] \
    && [ "$(printf '%s\n' "$LOUT" | tail -1)" = 'Workers of this run no holding names: `stray_one-''0000bbb1`, `ws+stray_two-''0000bbb2`, one with no session name' ] \
    && ok "the orphans are listed below the table, a name out of its shape not shown" || bad "the orphans line" "$(printf '%s\n' "$LOUT" | tail -3)"
NOUT=$(jq '.orphans = []' "$T/live.json" | bash "$V" --merge-order plugin-sandbox,plugin-manifest 2> "$T/err")
[ "$(printf '%s\n' "$NOUT" | tail -1 | cut -c1-1)" = "|" ] \
    && ok "an empty orphans list adds nothing below the table" || bad "an empty orphans list" "$(printf '%s\n' "$NOUT" | tail -2)"
# Pick facts without the new fields (the base fixture carries none of them)
# render as they did: the topic alone, the stored cell alone, no line below.
BOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$F" 2> /dev/null)
if grep -qF '| Ready to merge | Feature 1: Plugin manifest | `plugin-manifest` | [#12]('"$P"'/12) | checks passed, ready to merge | merge 2 of 2 |' <<<"$BOUT" \
    && grep -qF '| Ongoing | Feature 6: CLI | `plugin-cli` | none yet | executing | report at its next checkpoint |' <<<"$BOUT" \
    && [ "$(printf '%s\n' "$BOUT" | tail -1 | cut -c1-1)" = "|" ]; then
    ok "pick facts without the new fields render as before"
else
    bad "pick facts without the new fields render as before" "$BOUT"
fi
# Every Blocked on you row is backed by a recorded need: a row the question
# queue's complete read shows no need for, open or met, is left out and named
# on stderr; a read that fails or runs past its deadline can't tell, and its
# rows still print marked not yet backed. A shirabe stand-in answers `question
# pending` with $PENDING_OUT, or fails, or sleeps.
printf '%s\n' '#!/usr/bin/env bash' \
    '[ -z "${PENDING_SLEEP:-}" ] || sleep "$PENDING_SLEEP"' \
    '[ -z "${PENDING_FAIL:-}" ] || { echo "{\"error\":{\"message\":\"koto is down\"}}"; exit 5; }' \
    'printf "%s\n" "$PENDING_OUT"' > "$T/qbin/shirabe-pending"
chmod +x "$T/qbin/shirabe-pending"
KEY_CRED=$(. "$HERE/need-lib.sh"; need_key "credential NPM_TOKEN")
KEY_TD=$(. "$HERE/need-lib.sh"; need_key "reserved-step teardown #34")
jq '.holdings += [{worker: "plugin-docs", unit: "Feature 7: Guides", phase: "scoping-ahead", dispatch_status: "dispatched", parked: false, pull_request: "[#15](https://github.com/acme/widgets/pull/15)"}]' "$F" > "$T/pick-back.json"
backed() { # backed <extra flags...>: the table with plugin-cli and plugin-docs blocked
    SHIRABE_BIN="$T/qbin/shirabe-pending" bash "$V" --merge-order plugin-sandbox,plugin-manifest --queue coord "$@" \
        --blocked plugin-cli="credential NPM_TOKEN" --blocked plugin-docs="reserved-step teardown #34" "$T/pick-back.json" 2> "$T/err"
}
export PENDING_OUT
PENDING_OUT=$(jq -nc --arg k "$KEY_CRED" '{needs: [{key: $k, identity: "coord/000000000001"}], met: []}')
BOUT=$(backed); RC=$?
[ "$RC" = 0 ] && ok "a table with an unbacked row still renders" || bad "a table with an unbacked row still renders" "exit $RC: $(cat "$T/err")"
grep -qF '| Blocked on you | Feature 6: CLI | `plugin-cli` |' <<<"$BOUT" && grep -qF '| blocked; question `coord/000000000001` | credential: NPM_TOKEN |' <<<"$BOUT" \
    && ok "  ... a row the queue backs is Blocked on you, naming its question" || bad "  ... a backed row names its question" "$BOUT"
grep -F '| Blocked on you |' <<<"$BOUT" | grep -qF '`plugin-docs`' \
    && bad "  ... a row with no recorded need is left out of Blocked on you" "$BOUT" || ok "  ... a row with no recorded need is left out of Blocked on you"
grep -qF '| Ongoing | Feature 7: Guides | `plugin-docs` |' <<<"$BOUT" \
    && ok "  ... its holding reads as Ongoing" || bad "  ... its holding reads as Ongoing" "$BOUT"
grep -qF "progress-view: refused: plugin-docs: no recorded need under $KEY_TD" "$T/err" \
    && ok "  ... and it is named on stderr" || bad "  ... and it is named on stderr" "$(cat "$T/err")"
PENDING_OUT=$(jq -nc --arg k "$KEY_TD" '{needs: [], met: [{key: $k, identity: "coord/000000000002"}]}')
BOUT=$(backed)
grep -qF '| met-pending-withdraw; question `coord/000000000002` was last found met |' <<<"$BOUT" && grep -qF "refused: plugin-cli: no recorded need" "$T/err" \
    && ok "a need last found met still backs its row" || bad "a need last found met still backs its row" "$BOUT $(cat "$T/err")"
BOUT=$(PENDING_FAIL=1 backed); RC=$?
[ "$RC" = 0 ] && grep -qF '| `plugin-docs` | [#15](https://github.com/acme/widgets/pull/15) | blocked; not yet backed (the question queue read failed (exit 5)) |' <<<"$BOUT" \
    && ! grep -q "no recorded need" "$T/err" \
    && ok "a failed queue read leaves every row, marked not yet backed" || bad "a failed queue read leaves every row" "exit $RC: $BOUT $(cat "$T/err")"
BOUT=$(PENDING_SLEEP=3 PROGRESS_QUEUE_DEADLINE=1 backed); RC=$?
[ "$RC" = 0 ] && grep -qF '| blocked; not yet backed (the question queue read timed out after 1s) | credential: NPM_TOKEN |' <<<"$BOUT" \
    && ok "a timed-out queue read leaves every row, marked not yet backed" || bad "a timed-out queue read leaves every row" "exit $RC: $BOUT $(cat "$T/err")"
PENDING_OUT=$(jq -nc --arg k "$KEY_CRED" '{needs: [{key: $k, identity: "coord/000000000001"}], met: [], incomplete: [{session: "other", reason: "unreadable"}]}')
BOUT=$(backed)
grep -qF '| blocked; not yet backed (the question queue read was partial; no open need under' <<<"$BOUT" \
    && ok "a partial read keeps the row it can't confirm, marked not yet backed" || bad "a partial read keeps the row" "$BOUT $(cat "$T/err")"
# A tree that wasn't read has a null needs list, whatever this machine's store
# holds beside it: no row is dropped on it.
PENDING_OUT=$(jq -nc --arg k "$KEY_CRED" '{needs: null, met: null, incomplete: null, store: {needs: [{key: $k, identity: "coord/000000000001", store_only: true}]}, listing: "partial", unread: ["tree"], tree_unread: null}')
BOUT=$(backed)
[ "$(grep -cF 'blocked; not yet backed (the question queue read printed no needs)' <<<"$BOUT")" = 2 ] && ! grep -q "no recorded need" "$T/err" \
    && ok "an unread tree keeps every row, marked not yet backed" || bad "an unread tree keeps every row" "$BOUT $(cat "$T/err")"
# A tree read in part, its needs with one the store added: that one backs its row.
PENDING_OUT=$(jq -nc --arg k "$KEY_CRED" '{needs: [{key: $k, identity: "coord/000000000001", store_only: true}], met: [], incomplete: [], listing: "partial", unread: ["tree"], tree_unread: [{machine: "host-b"}]}')
BOUT=$(backed)
grep -qF '| blocked; question `coord/000000000001` | credential: NPM_TOKEN |' <<<"$BOUT" \
    && ok "a need the store added to a partial listing backs its row" || bad "a need the store added to a partial listing backs its row" "$BOUT $(cat "$T/err")"
# A row routed to the dispatcher asks no person anything and is never looked
# up, so the queue's answer doesn't touch it: it reads as it did.
PENDING_OUT='{"needs":[],"met":[]}'
BOUT=$(backed --dispatcher lead-1a2b3c4d)
grep -qF '| Blocked on you | Feature 7: Guides | `plugin-docs` | [#15](https://github.com/acme/widgets/pull/15) | blocked | teardown #34, for dispatcher lead-1a2b3c4d |' <<<"$BOUT" \
    && ok "a dispatcher's row is unchanged by the queue read" || bad "a dispatcher's row is unchanged" "$BOUT $(cat "$T/err")"
grep -qF "refused: plugin-docs" "$T/err" && bad "  ... and is never named as unbacked" "$(cat "$T/err")" || ok "  ... and is never named as unbacked"

echo
echo "progress-view: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
