#!/usr/bin/env bash
# report-questions-slow_engine_test.sh -- a worker report crossing
# report_questions while koto's open-questions read is slow (shirabe#2270):
# the shipped coordinate.md driven through real koto, with only that one read
# held back. The setup and helpers are the coordinate engine suites'
# (testdata/coordinate-engine-lib.sh).
#
# koto ends an ordinary default action at 30 seconds and gives no field to
# change that, while `koto decisions open` allows itself 120. So case 1 holds
# the read just past 30 seconds, the least that shows the fault: it is the one
# slow case here.
#
# Needs koto, jq and git; skips itself (exit 87) without them.
# Usage: bash skills/coordinate/scripts/report-questions-slow_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"

# koto with its open-questions read held back: every other call goes straight
# to the real one. The seconds to wait are in a file, since a command koto runs
# doesn't see a variable exported here.
REAL_KOTO=$(type -P koto)
cat > "$T/bin/koto" <<STAND_IN
#!/usr/bin/env bash
case "\$*" in
    "decisions open --person owner "*) [ ! -f "$T/open-wait" ] || sleep "\$(cat "$T/open-wait")" ;;
esac
exec "$REAL_KOTO" "\$@"
STAND_IN
chmod +x "$T/bin/koto"
hash -r

# settle [koto next args...]: tick $S until the state's action is no longer
# running, for at most 60 seconds. Sets OUT, koto's last answer, and TICKS.
action() { printf '%s' "$OUT" | jq -r '(.blocking_conditions // [])[] | select(.name == "__action__") | .status' 2>/dev/null; }
settle() {
    local end=$((SECONDS + 60))
    OUT=$(tick "$@"); TICKS=1
    while [ "$(action)" = running ] && [ "$SECONDS" -lt "$end" ]; do
        sleep 1
        OUT=$(tick); TICKS=$((TICKS + 1))
    done
}
state() { printf '%s' "$OUT" | jq -r '.state // empty'; }
why() { printf '%s' "$OUT" | jq -c '{state, directive, blocking_conditions}' 2>/dev/null | cut -c1-900; }

echo "== 1. a report with no questions crosses while koto's read takes 32 seconds =="
if empty_run slowread; then
    echo 32 > "$T/open-wait"
    settle --with-data '{"event":"report","unit":"feat-1","report":"The loader is in review."}'
    rm -f "$T/open-wait"
    if [ "$(state)" = classify_report ]; then ok "1: the report goes on to classify_report"
    else bad "1: the report goes on to classify_report" "$(why)"; fi
else
    bad "1: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo
echo "report-questions-slow: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
