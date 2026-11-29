#!/usr/bin/env bash
# cut-capture_test.sh -- cut-capture.sh compute over saved fixtures: one
# compaction gives one record with the hand-computed values, the output is
# byte-identical across runs, every field passes the sender's shapes, and a
# transcript cut before its boundary, or with no turn after it, gives none.
# Offline: no koto, no sender.
#
# Usage: bash skills/coordinate/scripts/cut-capture_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd -P)
CC="$HERE/cut-capture.sh"
FX="$HERE/testdata/cuts/compaction"
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }

PASS=0
FAIL=0
ok() { echo "ok   $1"; PASS=$((PASS + 1)); }
bad() { echo "FAIL $1${2:+: $2}"; FAIL=$((FAIL + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/cut-capture-test.XXXXXX") || exit 1
cleanup() { rm -rf "$T"; }
ktg_on_exit cleanup

SID=0b1c2d3e-aaaa-4bbb-8ccc-0123456789ab
cp "$FX/transcript.jsonl" "$T/$SID.jsonl"

echo "== one compaction =="
bash "$CC" compute --transcript "$T/$SID.jsonl" --events "$FX/events.jsonl" --capture loop >"$T/out1"; rc=$?
[ "$rc" = 0 ] && ok "compute exits 0" || bad "compute exits 0" "rc=$rc"
[ "$(wc -l <"$T/out1" | tr -d ' ')" = 1 ] && ok "prints exactly one line" || bad "prints exactly one line" "$(cat "$T/out1")"
cmp -s "$T/out1" "$FX/expected.ndjson" && ok "the record equals the hand-computed fixture" || bad "the record equals the hand-computed fixture" "$(cat "$T/out1")"
for f in cut.id:"$SID:1" cut.cause:compaction cut.form:compaction cut.capture:loop \
    cut.lineage:7f3e9a10-1111-4222-8333-444455556666 cut.session:"$SID" \
    cut.at:1795946700 cut.context_before:153005 cut.context_after:21003; do
    k=${f%%:*}
    v=${f#*:}
    got=$(jq -r --arg k "$k" '.[$k] | tostring' "$T/out1")
    [ "$got" = "$v" ] && ok "$k is $v" || bad "$k is $v" "got $got"
done

echo "== determinism =="
bash "$CC" compute --transcript "$T/$SID.jsonl" --events "$FX/events.jsonl" --capture loop >"$T/out2"
cmp -s "$T/out1" "$T/out2" && ok "a second run prints byte-identical output" || bad "a second run prints byte-identical output"

echo "== shapes =="
. "$HERE/../../../scripts/emit-event.sh"
while IFS=$'\t' read -r k v; do
    shape=$(ee_shape coordinator-cut "$k") || { bad "$k is in the coordinator-cut table"; continue; }
    ee_value_ok "$shape" "$v" && ok "$k=$v passes the $shape shape" || bad "$k=$v passes the $shape shape"
done < <(jq -r 'to_entries[] | [.key, (.value | tostring)] | @tsv' "$T/out1")
jq -e 'all(.[]; type == "string" or (type == "number" and . == floor and . >= 0))' "$T/out1" >/dev/null \
    && ok "every value is a string or a whole number" || bad "every value is a string or a whole number"

echo "== no finished cut =="
head -n 5 "$FX/transcript.jsonl" >"$T/$SID.jsonl"
out=$(bash "$CC" compute --transcript "$T/$SID.jsonl" --events "$FX/events.jsonl" --capture loop)
[ -z "$out" ] && ok "a transcript cut before its boundary prints nothing" || bad "a transcript cut before its boundary prints nothing" "$out"
head -n 7 "$FX/transcript.jsonl" >"$T/$SID.jsonl"
out=$(bash "$CC" compute --transcript "$T/$SID.jsonl" --events "$FX/events.jsonl" --capture loop)
[ -z "$out" ] && ok "a boundary with no turn after it prints nothing" || bad "a boundary with no turn after it prints nothing" "$out"

echo "== inputs =="
cp "$FX/transcript.jsonl" "$T/$SID.jsonl"
printf 'not json\n' >>"$T/$SID.jsonl"
out=$(bash "$CC" compute --transcript "$T/$SID.jsonl" --events "$FX/events.jsonl" --capture loop)
[ "$out" = "$(cat "$FX/expected.ndjson")" ] && ok "an unreadable line is skipped" || bad "an unreadable line is skipped" "$out"
: >"$T/empty-events"
out=$(bash "$CC" compute --transcript "$FX/transcript.jsonl" --events "$T/empty-events" --capture loop --session "$SID")
printf '%s' "$out" | jq -e 'has("cut.lineage") | not' >/dev/null && ok "no event log leaves cut.lineage out" || bad "no event log leaves cut.lineage out" "$out"
bash "$CC" compute --transcript "$T/missing.jsonl" --events "$FX/events.jsonl" --capture loop 2>/dev/null; rc=$?
[ "$rc" = 2 ] && ok "a missing transcript exits 2" || bad "a missing transcript exits 2" "rc=$rc"
bash "$CC" compute --transcript "$FX/transcript.jsonl" --events "$FX/events.jsonl" --capture sometimes 2>/dev/null; rc=$?
[ "$rc" = 64 ] && ok "a capture outside the list exits 64" || bad "a capture outside the list exits 64" "rc=$rc"

echo
echo "cut-capture: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
