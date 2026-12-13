#!/usr/bin/env bash
# cut-capture_perf_test.sh -- one cut's compute grows in step with its
# interval, not faster.
#
# gen-large.sh writes two synthetic transcripts into the test's own
# temporary directory, each with one compaction boundary in the middle, so
# cut 1's interval is about 16 MB in the first and 32 MB in the second.
# `compute --cut 1` runs three times over each, and the best of the 32 MB
# runs takes at most 2.6 times the best of the 16 MB runs. Linear growth is
# 2.0; a breakdown that grows twice as fast as its interval fails, as the
# matching before this test was written did (3 to 5 times per doubling).
#
# Both sizes run on the same host one after the other, so the host's load
# mostly cancels out of the ratio. Should it fail on hosted CI for a reason
# other than the change, the ratio is to be replaced by a count of the
# breakdown's operations, not loosened.
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
CC="$HERE/cut-capture.sh"
GEN="$HERE/testdata/cuts/gen-large.sh"
LIMIT_X10=26

T=$(mktemp -d "${TMPDIR:-/tmp}/cut-capture-perf.XXXXXX") || { echo "FAIL a temporary directory"; exit 1; }
trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1${2:+: $2}"; }

# now_ms: milliseconds. Bash before 5.0 (macOS's 3.2) has no EPOCHREALTIME,
# and `date +%s` counts whole seconds, which turns a 1.4 s then 2.6 s pair
# into 1000 ms then 3000 ms; perl's Time::HiRes keeps the milliseconds there,
# as coordinate-takeover-load_engine_test.sh does.
now_ms() {
    if [ -n "${EPOCHREALTIME:-}" ]; then
        local u=${EPOCHREALTIME//[!0-9]/}
        echo $((10#$u / 1000))
    elif command -v perl >/dev/null 2>&1; then
        perl -MTime::HiRes=time -e 'printf "%d\n", time() * 1000'
    else
        echo $(($(date +%s) * 1000))
    fi
}

: >"$T/events.jsonl"
# best <transcript>: the fastest of three `compute --cut 1` runs, in
# milliseconds; nothing when a run fails or prints no record.
best() {
    local i t0 ms b=""
    for i in 1 2 3; do
        t0=$(now_ms)
        bash "$CC" compute --cut 1 --transcript "$1" --events "$T/events.jsonl" --capture loop \
            --home /home/u --tmpdir /tmp-fixture >"$T/out" 2>"$T/err" || return 1
        ms=$(($(now_ms) - t0))
        [ "$(wc -l <"$T/out" | tr -d ' ')" = 1 ] || return 1
        if [ -z "$b" ] || [ "$ms" -lt "$b" ]; then b=$ms; fi
    done
    echo "$b"
}

bash "$GEN" 32 1 >"$T/g16.jsonl" && bash "$GEN" 64 1 >"$T/g32.jsonl" \
    && ok "gen-large.sh writes both transcripts" || { bad "gen-large.sh writes both transcripts"; exit 1; }
bash "$GEN" 32 1 | cmp -s - "$T/g16.jsonl" && ok "gen-large.sh prints the same bytes for the same arguments" \
    || bad "gen-large.sh prints the same bytes for the same arguments"

b16=$(best "$T/g16.jsonl") && [ -n "$b16" ] && ok "compute --cut 1 over the 16 MB interval prints its record (best $b16 ms)" \
    || bad "compute --cut 1 over the 16 MB interval prints its record" "$(head -c 300 "$T/err" 2>/dev/null)"
b32=$(best "$T/g32.jsonl") && [ -n "$b32" ] && ok "compute --cut 1 over the 32 MB interval prints its record (best $b32 ms)" \
    || bad "compute --cut 1 over the 32 MB interval prints its record" "$(head -c 300 "$T/err" 2>/dev/null)"

if [ -n "${b16:-}" ] && [ -n "${b32:-}" ] && [ "$b16" -gt 0 ]; then
    ratio_x100=$((b32 * 100 / b16))
    [ $((b32 * 10)) -le $((b16 * LIMIT_X10)) ] \
        && ok "doubling the interval multiplies the time by $((ratio_x100 / 100)).$(printf '%02d' $((ratio_x100 % 100))), at most 2.6" \
        || bad "doubling the interval multiplies the time by at most 2.6" "$b16 ms then $b32 ms"
else
    bad "both sizes timed" "16 MB [${b16:-}] 32 MB [${b32:-}]"
fi

echo
echo "cut-capture perf: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
