#!/usr/bin/env bash
# thrash-check_test.sh -- scripts/thrash-check.sh against reports in
# context-size.sh's format, on stdin and from a file, and once against a
# report context-size.sh printed for a synthetic transcript.
#
# Covers: three boundaries within 30 turns, at exactly 30 and at 31, with
# sizes after them near the window, small, and mixed; the newest boundary 30
# and 31 turns old; an earlier run of three among spread ones; five boundaries
# within 240 turns; three close ones above the limit beside an older one with
# room; the size limit's edge, with and without an integer window; the newest
# size unknown while no new message has begun, through the reader and in an
# older reader's report;
# three sessions that refill fast and recover, and four that keep about half
# their window or more free; a report without the turns and
# after_tokens lines, and with one of the two; fewer than three boundaries;
# context_tokens above, equal to and under hard_stop, and with no hard_stop;
# both reasons at once; every refusal (not key: value, unknown, repeated and
# missing keys, non-integer figures, a count that differs from the turns,
# turns out of order, a hard_stop without an integer window or none with one,
# a report over the size limit, a missing file); and that it never opens a
# transcript.
#
# Usage: bash scripts/thrash-check_test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/thrash-check.sh"
READER="$HERE/context-size.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/thrash-check-test.XXXXXX") || exit 1
trap 'case "$T" in */thrash-check-test.*) rm -rf "$T" ;; esac' EXIT
T=$(cd "$T" && pwd -P) || exit 1
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
check() { if eval "$2"; then ok "$1"; else bad "$1" "$2 :: rc=${rc-} out=${OUT-}"; fi; }

# report <context_tokens> <boundaries> <boundary_turns> <window> [hard_stop]
report() {
    printf 'context_tokens: %s\nboundaries: %s\nboundary_turns: %s\nwindow: %s\n' "$1" "$2" "$3" "$4"
    if [ -n "${5-}" ]; then
        printf 'hard_stop: %s\n' "$5"
    fi
}
# sized <boundary_turns> <turns> <after_tokens> [window]: a report with the two
# lines on what each compaction left, 100000 tokens in context, and the count
# and hard stop worked out.
sized() {
    local w=${4-280000} n
    n=$(wc -w <<<"$1")
    case "$w" in
    unset | invalid) report 100000 "$((n))" "$1" "$w" ;;
    *) report 100000 "$((n))" "$1" "$w" "$((w * 5 / 4))" ;;
    esac
    printf 'turns: %s\nafter_tokens: %s\n' "$2" "$3"
}
run_stdin() { bash "$SCRIPT" <<<"$1"; }
# The three answers: a plain continue, a continue with the one advice line
# naming the turns in $1, and a stop.
is_plain() { [ "$rc" -eq 0 ] && [ "$OUT" = "status: continue" ]; }
is_advice() {
    [ "$rc" -eq 0 ] && [ "$(wc -l <<<"$OUT")" -eq 2 ] &&
        [ "$(sed -n 1p <<<"$OUT")" = "status: continue" ] &&
        [[ $(sed -n 2p <<<"$OUT") == "advice: three compactions within 30 turns ($1); "* ]]
}
is_stop() { [ "$rc" -eq 1 ] && [ "$OUT" = "status: cant_continue
reason: thrash $1" ]; }

echo "== three boundaries within 30 turns, each leaving it near its window =="
OUT=$(run_stdin "$(sized "361 365 380" 382 "240000 238000 241000")" 2>&1); rc=$?
check "exit 1" '[ "$rc" -eq 1 ]'
check "status: cant_continue" 'grep -qx "status: cant_continue" <<<"$OUT"'
check "reason names the three turns" 'grep -qx "reason: thrash 361 365 380" <<<"$OUT"'
check "no hard_stop reason" '! grep -q "reason: hard_stop" <<<"$OUT"'
check "no advice beside a stop" '! grep -q "^advice:" <<<"$OUT"'
OUT=$(run_stdin "$(sized "100 110 130" 131 "240000 240000 240000")" 2>&1); rc=$?
check "a span of exactly 30 is thrash" 'is_stop "100 110 130"'
OUT=$(run_stdin "$(sized "100 110 131" 132 "240000 240000 240000")" 2>&1); rc=$?
check "a span of 31 continues" 'is_plain'
OUT=$(run_stdin "$(sized "7 7 7" 8 "noturn noturn 200000" unset)" 2>&1); rc=$?
check "three at one turn is thrash: a compaction with no turn after it counts as near the window" 'is_stop "7 7 7"'
OUT=$(run_stdin "$(sized "7 7 7" 8 "noturn noturn 20000" unset)" 2>&1); rc=$?
check "but not when the last one freed the room" 'is_advice "7 7 7"'
OUT=$(run_stdin "$(sized "10 12 14" 15 "58000 58000 58000" 100000)" 2>&1); rc=$?
check "58000 of a 100000 window is near it" 'is_stop "10 12 14"'

echo "== sessions that refill fast from a small size continue, with advice =="
A_TURNS="11 20 33" A_AFTER="56406 47296 48706"
B_TURNS="18 33 46" B_AFTER="53653 59384 68368"
C_TURNS="12 24 39" C_AFTER="61795 59615 67353"
OUT=$(run_stdin "$(sized "$A_TURNS" 34 "$A_AFTER")" 2>&1); rc=$?
check "session A continues with advice" 'is_advice "$A_TURNS"'
check "the advice says what to do" 'grep -q "do large reads through local agents that return short answers" <<<"$OUT"'
check "and when it ends" 'grep -q "ends once the latest three span more than 30 turns or the newest is more than 30 turns old" <<<"$OUT"'
OUT=$(run_stdin "$(sized "$B_TURNS" 47 "$B_AFTER")" 2>&1); rc=$?
check "session B continues with advice" 'is_advice "$B_TURNS"'
OUT=$(run_stdin "$(sized "$C_TURNS" 40 "$C_AFTER")" 2>&1); rc=$?
check "session C continues with advice" 'is_advice "$C_TURNS"'

echo "== so do sessions that come back near 3/8 of the window but keep real room (#3169) =="
# The issue has 130919 as one session's newest size only. Its other sizes and
# all its turns are made up here.
OUT=$(run_stdin "$(sized "40 52 66" 70 "130919 130919 130919")" 2>&1); rc=$?
check "three that each left 130919 of 280000 give the advice" 'is_advice "40 52 66"'
OUT=$(run_stdin "$(sized "25 39 48" 55 "114495 112597 123568")" 2>&1); rc=$?
check "so do 114495, 112597 and 123568" 'is_advice "25 39 48"'
OUT=$(run_stdin "$(sized "16 26 45" 59 "122358 132966 127693")" 2>&1); rc=$?
check "and 122358, 132966 and 127693" 'is_advice "16 26 45"'
# Only the newest of this session's six sizes is known, so all have it here,
# and every turn but 97 is made up.
OUT=$(run_stdin "$(sized "20 40 60 75 86 97" 98 "116578 116578 116578 116578 116578")" 2>&1); rc=$?
check "and 116578 after each of the latest five of six" 'is_advice "75 86 97"'
OUT=$(run_stdin "$(sized "100 160 220 280 340" 341 "130919 130919 130919 130919 130919")" 2>&1); rc=$?
check "five of 130919 within 240 turns, not three within 30: a plain continue" 'is_plain'

echo "== the advice and the stop both end with the stretch =="
OUT=$(run_stdin "$(sized "$B_TURNS 71" 72 "$B_AFTER 61144")" 2>&1); rc=$?
check "session B after its fourth compaction: a plain continue" 'is_plain'
OUT=$(run_stdin "$(sized "$A_TURNS" 63 "$A_AFTER")" 2>&1); rc=$?
check "the newest 30 turns old still counts" 'is_advice "$A_TURNS"'
OUT=$(run_stdin "$(sized "$A_TURNS" 64 "$A_AFTER")" 2>&1); rc=$?
check "the newest 31 turns old doesn't" 'is_plain'
OUT=$(run_stdin "$(sized "361 365 380" 410 "240000 238000 241000")" 2>&1); rc=$?
check "a stop with the newest 30 turns old" 'is_stop "361 365 380"'
OUT=$(run_stdin "$(sized "361 365 380" 411 "240000 238000 241000")" 2>&1); rc=$?
check "no stop with the newest 31 turns old" 'is_plain'

echo "== five boundaries within 240 turns stop only when each left it above the limit =="
T10="510 526 530 533 542 566 574 592 610 623"
OUT=$(run_stdin "$(sized "$T10" 626 "116000 127000 124000 118000 123000")" 2>&1); rc=$?
check "ten in a row that come back just under half the window continue" 'is_plain'
OUT=$(run_stdin "$(sized "$T10" 626 "146000 157000 154000 148000 153000")" 2>&1); rc=$?
check "ten in a row that come back above half the window stop" 'is_stop "566 574 592 610 623"'
OUT=$(run_stdin "$(sized "100 160 220 280 340" 341 "150000 150000 150000 150000 150000")" 2>&1); rc=$?
check "a span of exactly 240 stops" 'is_stop "100 160 220 280 340"'
OUT=$(run_stdin "$(sized "100 160 220 280 341" 342 "150000 150000 150000 150000 150000")" 2>&1); rc=$?
check "a span of 241 continues" 'is_plain'
OUT=$(run_stdin "$(sized "100 160 220 280 340" 371 "150000 150000 150000 150000 150000")" 2>&1); rc=$?
check "the newest 31 turns old continues" 'is_plain'
OUT=$(run_stdin "$(sized "160 220 280 340" 341 "150000 150000 150000 150000")" 2>&1); rc=$?
check "four boundaries aren't enough" 'is_plain'

echo "== three within 30 turns are read before five within 240 (#3597) =="
# mixed <boundary_turns>: five within 240 turns, the oldest of which came back
# small while the last three are above the limit.
mixed() {
    report 150000 5 "$1" 280000 350000
    printf 'turns: 98\nafter_tokens: 100000 150000 150000 150000 150000\n'
}
OUT=$(run_stdin "$(mixed "20 60 75 86 97")" 2>&1); rc=$?
check "an older compaction with room doesn't clear three close ones above the limit" 'is_stop "75 86 97"'
OUT=$(run_stdin "$(mixed "20 60 65 86 97")" 2>&1); rc=$?
check "it does once the last three span more than 30 turns" 'is_plain'

echo "== the limit's edge: half the window, 140000 of 280000 =="
OUT=$(run_stdin "$(sized "100 160 220 280 340" 341 "140001 140001 140001 140001 140001")" 2>&1); rc=$?
check "all five just above the limit stops" 'is_stop "100 160 220 280 340"'
OUT=$(run_stdin "$(sized "100 160 220 280 340" 341 "140001 140001 139999 140001 140001")" 2>&1); rc=$?
check "one of the five just below it doesn't" 'is_plain'
OUT=$(run_stdin "$(sized "100 160 220 280 340" 341 "140000 140001 140001 140001 140001")" 2>&1); rc=$?
check "nor does one exactly at it" 'is_plain'
OUT=$(run_stdin "$(sized "100 110 120" 121 "140001 140001 140001")" 2>&1); rc=$?
check "three in 30 turns, all just above: stops" 'is_stop "100 110 120"'
OUT=$(run_stdin "$(sized "100 110 120" 121 "140001 139999 140001")" 2>&1); rc=$?
check "one of the three just below: advice" 'is_advice "100 110 120"'
OUT=$(run_stdin "$(sized "100 110 120" 121 "100001 100001 100001" 200000)" 2>&1); rc=$?
check "the limit follows the window: 100001 of 200000 is above it" 'is_stop "100 110 120"'
OUT=$(run_stdin "$(sized "100 110 120" 121 "100000 100000 100000" 200000)" 2>&1); rc=$?
check "and 100000 of 200000 isn't" 'is_advice "100 110 120"'
for w in unset invalid; do
    OUT=$(run_stdin "$(sized "100 110 120" 121 "140001 140001 140001" "$w")" 2>&1); rc=$?
    check "window $w: 140001 is above the limit" 'is_stop "100 110 120"'
    OUT=$(run_stdin "$(sized "100 110 120" 121 "140000 140000 140000" "$w")" 2>&1); rc=$?
    check "window $w: 140000 isn't" 'is_advice "100 110 120"'
done

echo "== a report without the two lines, from an older context-size.sh =="
OUT=$(run_stdin "$(report 100000 3 "361 365 380" 280000 350000)" 2>&1); rc=$?
check "three in 30 turns gives the advice, never a stop" 'is_advice "361 365 380"'
OUT=$(run_stdin "$(report 100000 4 "$B_TURNS 71" 280000 350000)" 2>&1); rc=$?
check "session B after its fourth compaction isn't stopped for its first three" 'is_plain'
OUT=$(run_stdin "$(report 100000 5 "100 160 220 280 340" 280000 350000)" 2>&1); rc=$?
check "five in 240 turns gives a plain continue" 'is_plain'
OUT=$(run_stdin "$(report 350001 3 "361 365 380" 280000 350000)" 2>&1); rc=$?
check "the hard stop still stops it, alone" '[ "$rc" -eq 1 ] && [ "$OUT" = "status: cant_continue
reason: hard_stop 350001 350000" ]'

echo "== spread boundaries, and a run of three among them =="
OUT=$(run_stdin "$(report 100000 3 "361 742 1100" 280000 350000)" 2>&1); rc=$?
check "spread wider than 30: exit 0" '[ "$rc" -eq 0 ]'
check "status: continue and nothing else" '[ "$OUT" = "status: continue" ]'
OUT=$(run_stdin "$(sized "50 400 900 905 912 2000" 2001 "240000 240000 240000 240000 240000")" 2>&1); rc=$?
check "an earlier run of three among spread ones is over" 'is_plain'
OUT=$(run_stdin "$(report 100000 2 "5 6" 280000 350000)" 2>&1); rc=$?
check "two boundaries close together continue" '[ "$rc" -eq 0 ]'
OUT=$(run_stdin "$(report 100000 0 none 280000 350000)" 2>&1); rc=$?
check "no boundaries continue" '[ "$rc" -eq 0 ]'

echo "== the hard stop =="
OUT=$(run_stdin "$(report 350001 1 "400" 280000 350000)" 2>&1); rc=$?
check "above hard_stop: exit 1" '[ "$rc" -eq 1 ]'
check "reason names both figures" 'grep -qx "reason: hard_stop 350001 350000" <<<"$OUT"'
OUT=$(run_stdin "$(report 350000 1 "400" 280000 350000)" 2>&1); rc=$?
check "equal to hard_stop continues" '[ "$rc" -eq 0 ]'
OUT=$(run_stdin "$(report 900000 1 "400" unset)" 2>&1); rc=$?
check "no hard_stop line: size alone never stops it" '[ "$rc" -eq 0 ]'
OUT=$(run_stdin "$(report 900000 1 "400" invalid)" 2>&1); rc=$?
check "an invalid window: size alone never stops it" '[ "$rc" -eq 0 ]'
OUT=$(run_stdin "$(report 400000 3 "1 2 3" 280000 350000; printf 'turns: 4\nafter_tokens: 240000 240000 240000\n')" 2>&1); rc=$?
check "both reasons print" '[ "$rc" -eq 1 ] && grep -qx "reason: thrash 1 2 3" <<<"$OUT" && grep -qx "reason: hard_stop 400000 350000" <<<"$OUT"'

echo "== the report from a file, from -, in any order, with blank lines =="
report 350001 1 "400" 280000 350000 >"$T/r.txt"
OUT=$(bash "$SCRIPT" "$T/r.txt" 2>&1); rc=$?
check "file: exit 1 with the reason" '[ "$rc" -eq 1 ] && grep -qx "reason: hard_stop 350001 350000" <<<"$OUT"'
OUT=$(bash "$SCRIPT" - <"$T/r.txt" 2>&1); rc=$?
check "dash reads stdin" '[ "$rc" -eq 1 ]'
OUT=$(run_stdin "$(printf 'hard_stop: 350000\n\nwindow: 280000\nboundary_turns: 4\nboundaries: 1\n\ncontext_tokens: 10\n')" 2>&1); rc=$?
check "any order and blank lines" '[ "$rc" -eq 0 ]'
printf 'context_tokens: 10\nboundaries: 0\nboundary_turns: none\nwindow: unset' >"$T/nonl.txt"
OUT=$(bash "$SCRIPT" "$T/nonl.txt" 2>&1); rc=$?
check "a last line with no newline is read" '[ "$rc" -eq 0 ]'

echo "== a report context-size.sh printed =="
TR="$T/t.jsonl"
for i in 1 2 3; do
    printf '{"type":"assistant","isSidechain":false,"message":{"id":"m%s","model":"x","usage":{"input_tokens":1,"cache_read_input_tokens":100,"cache_creation_input_tokens":0}}}\n' "$i"
    printf '{"type":"system","subtype":"compact_boundary","isSidechain":false}\n'
done >"$TR"
printf '{"type":"assistant","isSidechain":false,"message":{"id":"m4","model":"x","usage":{"input_tokens":1,"cache_read_input_tokens":100,"cache_creation_input_tokens":0}}}\n' >>"$TR"
REP=$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=280000 bash "$READER" "$TR" 2>&1)
OUT=$(run_stdin "$REP" 2>&1); rc=$?
check "the reader's own report parses, and its small sizes give the advice" 'is_advice "1 2 3"'
sed 's/"cache_read_input_tokens":100,/"cache_read_input_tokens":240000,/' "$TR" >"$T/big.jsonl"
REP=$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=280000 bash "$READER" "$T/big.jsonl" 2>&1)
OUT=$(run_stdin "$REP" 2>&1); rc=$?
check "and one whose compactions free nothing shows thrash" 'is_stop "1 2 3"'

echo "== while no new message has begun, the newest size is unknown =="
# msg <id> <tokens> and cut_rec: one assistant record, one compaction.
msg() { printf '{"type":"assistant","isSidechain":false,"message":{"id":"%s","model":"x","usage":{"input_tokens":0,"cache_read_input_tokens":%s,"cache_creation_input_tokens":0}}}\n' "$1" "$2"; }
cut_rec() { printf '{"type":"system","subtype":"compact_boundary","isSidechain":false}\n'; }
# piped <transcript>: the reader's report through the check.
piped() {
    REP=$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=280000 bash "$READER" "$1" 2>&1)
    run_stdin "$REP"
}
# close_cuts <tokens>: three compactions at turns 1, 2 and 3. The record after
# the last belongs to the message from before it, so it has the old size.
close_cuts() {
    msg o1 "$1"; cut_rec; msg o2 "$1"; cut_rec; msg o3 "$1"; cut_rec; msg o3 "$1"
}
close_cuts 240000 >"$T/three.jsonl"
OUT=$(piped "$T/three.jsonl" 2>&1); rc=$?
check "three above the limit, only the old message after the newest: advice, no stop" 'is_advice "1 2 3"'
{ cat "$T/three.jsonl"; msg n1 240000; } >"$T/three-new.jsonl"
OUT=$(piped "$T/three-new.jsonl" 2>&1); rc=$?
check "a new message of the same size stops it" 'is_stop "1 2 3"'
{ cat "$T/three.jsonl"; msg n1 60000; } >"$T/three-small.jsonl"
OUT=$(piped "$T/three-small.jsonl" 2>&1); rc=$?
check "a new message with room doesn't" 'is_advice "1 2 3"'
# A message first written after the newest compaction, whose parent was written
# before it.
{
    msg o1 240000; cut_rec; msg o2 240000; cut_rec; msg o3 240000 | jq -c '. + {uuid: "r3"}'
    cut_rec; msg late 240000 | jq -c '. + {uuid: "r4", parentUuid: "r3"}'
} >"$T/late.jsonl"
OUT=$(piped "$T/late.jsonl" 2>&1); rc=$?
check "a message first written after the newest one that answers an older record: advice, no stop" 'is_advice "1 2 4"'
{ cat "$T/late.jsonl"; msg n1 240000 | jq -c '. + {uuid: "r5", parentUuid: "r4"}'; } >"$T/late-new.jsonl"
OUT=$(piped "$T/late-new.jsonl" 2>&1); rc=$?
check "the new message that answers it stops the session" 'is_stop "1 2 4"'
# It began after the first of three close compactions and is written after the
# second: its size is what the first left, known by its parent or by a record
# without usage. Only a size above the limit stops the session.
late_first() {
    msg o1 240000; cut_rec; printf '{"type":"user","uuid":"u1"}\n'; cut_rec
    msg late "$1" | jq -c '. + {uuid: "r1", parentUuid: "u1"}'
    msg o2 240000; cut_rec; msg n1 240000
}
late_first 60000 >"$T/first.jsonl"
OUT=$(piped "$T/first.jsonl" 2>&1); rc=$?
check "a late message shows that the first of three left room: advice, no stop" 'is_advice "1 2 3"'
late_first 240000 >"$T/first-full.jsonl"
OUT=$(piped "$T/first-full.jsonl" 2>&1); rc=$?
check "or that it didn't: a stop" 'is_stop "1 2 3"'
{
    msg o1 240000; cut_rec; msg late 0 | jq -c '.message.usage = null'; cut_rec
    msg late 60000; msg o2 240000; cut_rec; msg n1 240000
} >"$T/first-nousage.jsonl"
OUT=$(piped "$T/first-nousage.jsonl" 2>&1); rc=$?
check "a message whose first record had no usage shows the same: advice, no stop" 'is_advice "1 2 3"'
# Five compactions 20 turns apart: within 240, the last three not within 30.
{
    for c in 1 2 3 4 5; do
        for m in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
            msg "c$c-$m" 240000
        done
        cut_rec
    done
    msg c5-20 240000
} >"$T/five.jsonl"
OUT=$(piped "$T/five.jsonl" 2>&1); rc=$?
check "five above the limit, only the old message after the newest: a plain continue" 'is_plain'
{ cat "$T/five.jsonl"; msg n1 240000; } >"$T/five-new.jsonl"
OUT=$(piped "$T/five-new.jsonl" 2>&1); rc=$?
check "a new message of the same size stops that one too" 'is_stop "20 40 60 80 100"'
close_cuts 360000 >"$T/over.jsonl"
OUT=$(piped "$T/over.jsonl" 2>&1); rc=$?
check "the hard stop still fires while the newest size is unknown, and alone" '[ "$rc" -eq 1 ] && [ "$OUT" = "status: cant_continue
reason: hard_stop 360000 350000" ]'
# An older reader prints the old size there. turns, equal to the newest
# boundary, still tells.
OUT=$(run_stdin "$(sized "361 365 380" 380 "240000 238000 241000")" 2>&1); rc=$?
check "an older reader's old size never stops three within 30" 'is_advice "361 365 380"'
OUT=$(run_stdin "$(sized "100 160 220 280 340" 340 "150000 150000 150000 150000 150000")" 2>&1); rc=$?
check "nor five within 240" 'is_plain'
OUT=$(run_stdin "$(sized "361 365 380" 381 "240000 238000 241000")" 2>&1); rc=$?
check "one turn later it stops" 'is_stop "361 365 380"'

echo "== refusals: exit 2, the line named, no status =="
refused() {
    OUT=$(run_stdin "$2" 2>&1); rc=$?
    check "$1" '[ "$rc" -eq 2 ] && ! grep -q "^status:" <<<"$OUT"'
}
refused "not key: value" "$(report 1 0 none unset; printf 'garbage\n')"
refused "no space after the colon" "$(printf 'context_tokens:1\nboundaries: 0\nboundary_turns: none\nwindow: unset\n')"
refused "unknown key" "$(report 1 0 none unset; printf 'extra: 1\n')"
refused "repeated key" "$(report 1 0 none unset; printf 'boundaries: 0\n')"
refused "missing context_tokens" "$(printf 'boundaries: 0\nboundary_turns: none\nwindow: unset\n')"
refused "missing window" "$(printf 'context_tokens: 1\nboundaries: 0\nboundary_turns: none\n')"
refused "non-integer context_tokens" "$(report 1.5 0 none unset)"
refused "negative context_tokens" "$(report -1 0 none unset)"
refused "leading zero" "$(report 010 0 none unset)"
refused "sixteen digits" "$(report 1234567890123456 0 none unset)"
refused "expression in a figure" "$(report '1+1' 0 none unset)"
refused "command text in a figure" "$(report '$(touch x)' 0 none unset)"
refused "trailing carriage return" "$(printf 'context_tokens: 1\r\nboundaries: 0\nboundary_turns: none\nwindow: unset\n')"
refused "non-integer turn" "$(report 1 2 "4 x" unset)"
refused "two spaces between turns" "$(report 1 2 "4  5" unset)"
refused "count differs from the turns" "$(report 1 3 "4 5" unset)"
refused "turns out of order" "$(report 1 3 "4 9 5" unset)"
refused "bad window word" "$(report 1 0 none huge)"
refused "hard_stop with no integer window" "$(report 1 0 none unset 350000)"
refused "integer window with no hard_stop" "$(report 1 0 none 280000)"
refused "turns without after_tokens" "$(report 1 1 4 unset; printf 'turns: 5\n')"
refused "after_tokens without turns" "$(report 1 1 4 unset; printf 'after_tokens: 5\n')"
refused "turns that isn't an integer" "$(sized 4 x 5 unset)"
refused "turns below the newest boundary" "$(sized "4 9" 8 "5 5" unset)"
refused "after_tokens with a word it doesn't know" "$(sized "4 9" 10 "5 x" unset)"
refused "after_tokens with two spaces" "$(sized "4 9" 10 "5  5" unset)"
refused "after_tokens short of the boundaries" "$(sized "4 9" 10 "5" unset)"
refused "after_tokens for more than five" "$(sized "1 2 3 4 5 6" 7 "5 5 5 5 5 5" unset)"
refused "after_tokens for four of six" "$(sized "1 2 3 4 5 6" 7 "5 5 5 5" unset)"
refused "after_tokens: none with a boundary" "$(sized "4" 5 none unset)"
refused "a noturn last" "$(sized "4 9" 10 "5 noturn" unset)"
check "it names the after_tokens line and why" 'grep -qF "line 6: after_tokens ends in noturn but turns is above the newest boundary" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 0 none unset; printf 'turns: 3\nafter_tokens: none\n')" 2>&1); rc=$?
check "no boundaries: after_tokens is none" 'is_plain'
OUT=$(run_stdin "$(report 1 0 none unset; printf 'extra: 1\n')" 2>&1); rc=$?
check "a refusal says it isn't a stop" 'grep -q "a refused report is not a stop" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 0 none unset; printf 'secret-%s: 1\n' VALUE)" 2>&1)
check "the refused line's text is not echoed" '! grep -q secret <<<"$OUT"'
check "the refusal names the line number" 'grep -q "line 5" <<<"$OUT"'
BIG=$(head -c 70000 /dev/zero | tr '\0' 'a')
refused "a report over 65,536 bytes" "$BIG"
refused "a leading zero in boundary_turns" "$(report 1 3 "010 020 045" unset)"
refused "no boundary_turns line" "$(printf 'context_tokens: 1\nboundaries: 0\nwindow: unset\n')"

echo "== refusals with a line name it =="
# report() puts context_tokens on line 1, boundaries on 2, boundary_turns on
# 3, window on 4 and hard_stop on 5.
OUT=$(run_stdin "$(report 1 0 none unset; printf 'garbage\n')" 2>&1); rc=$?
check "not key: value names line 5" '[ "$rc" -eq 2 ] && grep -qF "line 5: not a key: value line" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 0 none unset; printf 'extra: 1\n')" 2>&1); rc=$?
check "unknown key names line 5" '[ "$rc" -eq 2 ] && grep -qF "line 5: unknown key" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 0 none unset; printf 'boundaries: 0\n')" 2>&1); rc=$?
check "repeated key names line 5" '[ "$rc" -eq 2 ] && grep -qF "line 5: boundaries appears twice" <<<"$OUT"'
OUT=$(run_stdin "$(report 1.5 0 none unset)" 2>&1); rc=$?
check "non-integer context_tokens names line 1" '[ "$rc" -eq 2 ] && grep -qF "line 1: context_tokens is not an integer" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 x none unset)" 2>&1); rc=$?
check "non-integer boundaries names line 2" '[ "$rc" -eq 2 ] && grep -qF "line 2: boundaries is not an integer" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 2 "4 x" unset)" 2>&1); rc=$?
check "non-integer turn names line 3" '[ "$rc" -eq 2 ] && grep -qF "line 3: boundary_turns is not none or integers" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 0 none huge)" 2>&1); rc=$?
check "bad window word names line 4" '[ "$rc" -eq 2 ] && grep -qF "line 4: window is not an integer" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 0 none 280000 x)" 2>&1); rc=$?
check "non-integer hard_stop names line 5" '[ "$rc" -eq 2 ] && grep -qF "line 5: hard_stop is not an integer" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 3 "4 5" unset)" 2>&1); rc=$?
check "count mismatch names both lines" '[ "$rc" -eq 2 ] && grep -qF "lines 2 and 3: the boundaries count differs from the number of boundary_turns" <<<"$OUT"'
OUT=$(run_stdin "$(printf 'boundary_turns: 4 5\nwindow: unset\ncontext_tokens: 1\nboundaries: 3\n')" 2>&1); rc=$?
check "count mismatch names the lines where the keys sit" '[ "$rc" -eq 2 ] && grep -qF "lines 4 and 1: the boundaries count differs" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 7 "40 50" unset)" 2>&1); rc=$?
check "count mismatch prints none of the report figures" '[ "$rc" -eq 2 ] && ! grep -q "[4-9]" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 3 "4 9 5" unset)" 2>&1); rc=$?
check "out of order names the boundary_turns line" '[ "$rc" -eq 2 ] && grep -qF "line 3: boundary_turns is out of order" <<<"$OUT"'
OUT=$(run_stdin "$(printf 'boundary_turns: 9 5\nboundaries: 2\ncontext_tokens: 1\nwindow: unset\n')" 2>&1); rc=$?
check "out of order names the line where boundary_turns sits" '[ "$rc" -eq 2 ] && grep -qF "line 1: boundary_turns is out of order" <<<"$OUT"'
OUT=$(run_stdin "$(report 1 3 "40 90 50" unset)" 2>&1); rc=$?
check "out of order prints none of the report figures" '[ "$rc" -eq 2 ] && ! grep -q "[4-9]" <<<"$OUT"'
# A report padded with newlines to past the cap, with a repeated key and a
# hard_stop beyond it: command substitution would drop the padding.
{
    report 400000 0 none 280000 350000
    head -c 65600 /dev/zero | tr '\0' '\n'
    printf 'boundaries: 0\n'
} >"$T/padded.txt"
OUT=$(bash "$SCRIPT" "$T/padded.txt" 2>&1); rc=$?
check "a newline-padded report over the cap exits 2" '[ "$rc" -eq 2 ] && grep -q "over 65536 bytes" <<<"$OUT"'
check "and prints no status" '! grep -q "^status:" <<<"$OUT"'
OUT=$(bash "$SCRIPT" - <"$T/padded.txt" 2>&1); rc=$?
check "the same on stdin" '[ "$rc" -eq 2 ] && grep -q "over 65536 bytes" <<<"$OUT"'
report 1 0 none unset >"$T/exact.txt"
head -c "$((65536 - $(wc -c <"$T/exact.txt")))" /dev/zero | tr '\0' '\n' >>"$T/exact.txt"
OUT=$(bash "$SCRIPT" "$T/exact.txt" 2>&1); rc=$?
check "a report of exactly 65,536 bytes is read" '[ "$rc" -eq 0 ] && [ "$(wc -c <"$T/exact.txt")" -eq 65536 ]'
{
    printf 'context_tokens: 35'
    printf '\000'
    printf '0001\nboundaries: 0\nboundary_turns: none\nwindow: 280000\nhard_stop: 350000\n'
} >"$T/nul.txt"
OUT=$(bash "$SCRIPT" "$T/nul.txt" 2>&1); rc=$?
check "a NUL byte in the report exits 2" '[ "$rc" -eq 2 ] && grep -q "NUL byte" <<<"$OUT"'
OUT=$(bash "$SCRIPT" "" 2>&1); rc=$?
check "an empty path argument exits 2" '[ "$rc" -eq 2 ] && grep -q "empty report path" <<<"$OUT"'
OUT=$(bash "$SCRIPT" "$T/missing.txt" 2>&1); rc=$?
check "a missing report file exits 2" '[ "$rc" -eq 2 ]'
OUT=$(bash "$SCRIPT" "$T" 2>&1); rc=$?
check "a directory exits 2" '[ "$rc" -eq 2 ]'
OUT=$(bash "$SCRIPT" a b 2>&1); rc=$?
check "two arguments exit 2" '[ "$rc" -eq 2 ]'

echo "== it never opens a transcript =="
OUT=$(bash "$SCRIPT" "$TR" 2>&1); rc=$?
check "a transcript given as the report is refused, not read as one" '[ "$rc" -eq 2 ] && ! grep -q "^status:" <<<"$OUT"'
check "the script names no transcript reader" '! grep -Eq "jq|jsonl|compact_boundary" "$SCRIPT"'

echo
printf 'thrash-check: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
