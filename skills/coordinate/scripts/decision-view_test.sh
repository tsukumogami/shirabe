#!/usr/bin/env bash
# decision-view_test.sh -- koto's view of the decision rows a table renders:
# a question koto shows closed is dropped, an open one escalated to a person
# takes koto's wording, an unreadable one is marked unread, and a row no
# question holds costs no koto call. Runs against the koto stand-in.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }
. "$HERE/testdata/test-lib.sh"
DV="$HERE/decision-view.sh"

QO=coord-a/000000000002   # open, escalated to a person
QC=coord-a/000000000003   # withdrawn in koto
QN=coord-a/000000000004   # open need
QX=coord-a/000000000005   # koto has no history for it
QR=coord-a/000000000006   # open, escalated to a coordinator
QE=coord-a/000000000007   # open, content with no wording

key() { printf '%s' "$1" | tr '/' '_'; }
history() { # history <identity> <open>
    mkdir -p "$KOTO_STORE/decisions/history"
    jq -nc --arg q "$1" --argjson o "$2" '{identity: $q, open: $o, addressee: "person:owner", entries: []}' \
        > "$KOTO_STORE/decisions/history/$(key "$1").json"
}
content() { # content <identity> <json>
    mkdir -p "$KOTO_STORE/decisions/content"
    printf '%s\n' "$2" > "$KOTO_STORE/decisions/content/$(key "$1").json"
}
row() { # row <n> <source> <target> [state]
    jq -nc --arg n "$1" --arg s "$2" --arg t "$3" --arg st "${4:-escalated}" \
        '{decision: $n, question: "Q\($n)?", state: $st, recommendation: "", reason: "", target: $t, source: $s}'
}
held() { printf 'question %s [20260926T080000Z raise 1]' "$1"; }

history "$QO" true; history "$QC" false; history "$QN" true; history "$QR" true; history "$QE" true
content "$QO" '{"question": "Ship now?", "options": [{"label": "wait", "reason": "the release requires it"}, {"label": "ship", "reason": "sooner"}]}'
content "$QN" '{"question": "Token?", "need": "credential", "needed": "a deploy token for the staging account"}'
content "$QE" '{"question": "Ship now?", "options": [{"label": "", "reason": ""}]}'

jq -s -c . <(row 1 "$(held "$QO")" "a person") <(row 2 "$(held "$QC")" "a person") <(row 3 "$(held "$QN")" "a person") \
    <(row 4 "$(held "$QX")" "a person") <(row 5 "$(held "$QR")" "coordinator schema-rr") <(row 6 "$(held "$QE")" "a person") \
    <(row 7 "self [20260926T080000Z raise 7]" "a person" | jq -c '.recommendation = "pin" | .reason = "the lock benchmark"') \
    > "$T/rows.json"
: > "$KOTO_STORE/calls"
OUT=$(bash "$DV" < "$T/rows.json" 2> "$T/err"); RC=$?
eq "decision-view exits 0" 0 "$RC"
eq "the withdrawn question's row is dropped" '[]' "$(jq -c '[.[] | select(.decision == "2")]' <<< "$OUT")"
eq "an open question escalated to a person takes the first option koto holds" \
    '{"identity":"coord-a/000000000002","wording":"koto","recommendation":"wait","reason":"the release requires it"}' \
    "$(jq -c '.[] | select(.decision == "1") | {identity, wording, recommendation, reason}' <<< "$OUT")"
eq "an open need gives its kind and what is needed" \
    '{"wording":"koto","need":"credential","needed":"a deploy token for the staging account"}' \
    "$(jq -c '.[] | select(.decision == "3") | {wording, need, needed}' <<< "$OUT")"
eq "a question koto has no history for is kept, marked unread" unread "$(jq -r '.[] | select(.decision == "4") | .wording' <<< "$OUT")"
eq "content with no wording is marked unread, never an empty option" unread "$(jq -r '.[] | select(.decision == "6") | .wording' <<< "$OUT")"
eq "an open question escalated to a coordinator is kept as the record words it" '{"wording":"record","target":"coordinator schema-rr"}' \
    "$(jq -c '.[] | select(.decision == "5") | {wording, target}' <<< "$OUT")"
eq "a row no question holds passes through with no identity" '{"identity":"","wording":"record","recommendation":"pin"}' \
    "$(jq -c '.[] | select(.decision == "7") | {identity, wording, recommendation}' <<< "$OUT")"
eq "the rows keep their order" '["1","3","4","5","6","7"]' "$(jq -c '[.[].decision]' <<< "$OUT")"

# Cost: one history read per question-held row, one content read per open
# row escalated to a person, and nothing for the row no question holds.
eq "one history read per question-held row" 6 "$(grep -c '^decisions history' "$KOTO_STORE/calls")"
eq "one content read per open row escalated to a person" 3 "$(grep -c '^decisions content read' "$KOTO_STORE/calls")"
eq "no read names anything but a row's own question" 0 "$(grep -c '^decisions \(open\|attempts\|show\)' "$KOTO_STORE/calls")"

: > "$KOTO_STORE/calls"
OUT=$(row 9 "self [20260926T080000Z raise 9]" "a person" | jq -s -c . | bash "$DV" 2> "$T/err")
eq "rows no question holds make no koto call" 0 "$(wc -l < "$KOTO_STORE/calls" | tr -d ' ')"
QH=coord-a/000000000008
history "$QH" true
content "$QH" '{"question": "Revert?", "options": [{"label": "revert", "reason": "commit abc1234 broke the build"}, {"label": "keep", "reason": "r"}]}'
OUT=$(row 8 "$(held "$QH")" "a person" | jq -s -c . | bash "$DV" 2> "$T/err")
eq "koto wording with a hash-shaped word, which the table refuses, is marked unread" unread "$(jq -r '.[0].wording' <<< "$OUT")"
OUT=$(printf '[]' | bash "$DV" 2> "$T/err")
eq "no rows give an empty array" '[]' "$OUT"
printf '{"not": "an array"}' | bash "$DV" > /dev/null 2> "$T/err"; RC=$?
eq "input that is not an array is refused (exit 2)" 2 "$RC"
bash "$DV" extra < /dev/null > /dev/null 2> "$T/err"; RC=$?
eq "an argument is a usage error (exit 64)" 64 "$RC"

done_tests decision-view
