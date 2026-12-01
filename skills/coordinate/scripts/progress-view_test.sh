#!/usr/bin/env bash
# progress-view_test.sh -- the progress table: four kinds of row in a fixed
# order (Ready to merge in merge order, Blocked on you, Ongoing, Waiting to be
# assigned in assignment order), a pull request as a clickable link, a session as inline
# code, and no commit hash.
# Usage: bash skills/coordinate/scripts/progress-view_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }
V="$HERE/progress-view.sh"
F="$HERE/testdata/progress/pick.json"
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n%s\n' "$1" "${2-}"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/progress-view-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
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
grep -qF '| blocked | credential: NPM_TOKEN |' <<<"$OUT" \
    && ok "a blocked row says what it needs" || bad "a blocked row says what it needs" "$OUT"
grep -qF '| `plugin-docs` | [#15](https://github.com/acme/widgets/pull/15) | scoping ahead |' <<<"$OUT" \
    && ok "an ongoing row carries its link and status" || bad "an ongoing row carries its link and status" "$OUT"
# A merged row waiting for teardown: ongoing, merged, its worker torn down next.
jq '.holdings += [{worker: "plugin-done", unit: "Feature 8: Hooks", phase: "executing", dispatch_status: "dispatched", parked: false, merged: true, pull_request: ""}]' "$F" > "$T/pick-merged.json"
MOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-merged.json" 2> "$T/err")
grep -qF '| Ongoing | Feature 8: Hooks | `plugin-done` | none yet | merged | tear down its worker |' <<<"$MOUT" \
    && ok "a merged row reads merged, its worker to tear down" || bad "a merged row reads merged, its worker to tear down" "$MOUT $(cat "$T/err")"
# A stranded row (state-holding.sh --strand): its unit goes out again under a new topic.
jq '.holdings += [{worker: "plugin-quiet", unit: "Feature 9: Themes", phase: "executing", dispatch_status: "stranded", parked: false, pull_request: ""}]' "$F" > "$T/pick-stranded.json"
SOUT=$(bash "$V" --merge-order plugin-sandbox,plugin-manifest "$T/pick-stranded.json" 2> "$T/err")
grep -qF '| Ongoing | Feature 9: Themes | `plugin-quiet` | none yet | stranded | dispatch its unit again under a new topic |' <<<"$SOUT" \
    && ok "a stranded row reads stranded, its unit to dispatch again" || bad "a stranded row reads stranded, its unit to dispatch again" "$SOUT $(cat "$T/err")"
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
# A coordinator bound to its dispatch hands a reserved merge, close or
# release to its dispatcher, never to a person; a teardown stays a person's.
MO=(--merge-order plugin-sandbox,plugin-manifest --dispatcher lead-1a2b3c4d)
eq_ "bound: a reserved close goes to the dispatcher" "close https://github.com/acme/widgets/issues/34, for dispatcher lead-1a2b3c4d" \
    "$(needcell 'reserved-step close https://github.com/acme/widgets/issues/34')"
eq_ "bound: a teardown stays a person's" "teardown #34, reserved for a person" "$(needcell 'reserved-step teardown #34')"
eq_ "bound: other needs are worded as before" "credential: NPM_TOKEN" "$(needcell 'credential NPM_TOKEN')"
MO=(--merge-order plugin-sandbox,plugin-manifest --dispatcher -)
eq_ "bound, dispatcher unnamed: the dispatcher's" "merge #14, for the dispatcher" "$(needcell 'reserved-step merge #14')"
refused "bound: only the dispatcher's name is left out of the hash scan" "a cell holds a commit hash" \
    --merge-order plugin-sandbox,plugin-manifest --dispatcher lead-1a2b3c4d --next "plugin-cli=rebase onto abc1234" "$F"
refused "bound: the dispatcher's suffix alone is still a hash elsewhere" "a cell holds a commit hash" \
    --merge-order plugin-sandbox,plugin-manifest --dispatcher lead-1a2b3c4d --next "plugin-cli=rebase onto 1a2b3c4d" "$F"
bash "$V" --dispatcher abc1234 "$F" > /dev/null 2>&1; [ $? = 64 ] && ok "a hash-shaped dispatcher is a usage error" || bad "a hash-shaped dispatcher is a usage error"
MO=(--merge-order plugin-sandbox,plugin-manifest)
eq_ "without --dispatcher: a reserved close is a person's, as before" "close #34, reserved for a person" "$(needcell 'reserved-step close #34')"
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
jq '.decisions[0] += {recommendation: "", reason: "", identity: "raiser-a/000000000002"}' "$T/dec.json" > "$T/dec-q.json"
OUT=$(bash "$V" "${MO[@]}" "$T/dec-q.json" 2> "$T/err")
grep -qF '| Blocked on you | Ship without the arm64 build? | N/A | N/A | decide | options and recommendation in question `raiser-a/000000000002` |' <<<"$OUT" \
    && ok "a held entry with no recommendation names its question" || bad "a held entry with no recommendation names its question" "$OUT $(cat "$T/err")"
grep -q 'recommended: ,' <<<"$OUT" && bad "no cell renders an empty option" "$OUT" || ok "no cell renders an empty option"
jq '.decisions[0].reason = "the owner asked"' "$T/dec-q.json" > "$T/dec-q2.json"
OUT=$(bash "$V" "${MO[@]}" "$T/dec-q2.json" 2> "$T/err")
grep -qF 'options and recommendation in question `raiser-a/000000000002`, because the owner asked |' <<<"$OUT" \
    && ok "  ... with its reason when it has one" || bad "  ... with its reason when it has one" "$OUT $(cat "$T/err")"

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

# --session: the facts are dated by their own coord/pick.json write and read
# stale once a record/meta write has a higher seq (the seat-progress design's
# rule). A stub koto answers `context history` from files and logs each call.
mkdir -p "$T/bin" "$T/hist"
cat > "$T/bin/koto" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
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
[ "$(sort "$T/hist/calls")" = "$(printf 'context history run-a coord/pick.json\ncontext history run-a record/meta')" ] \
    && ok "the reads are two context histories of the run's own session" || bad "the reads" "$(cat "$T/hist/calls")"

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

echo
echo "progress-view: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
