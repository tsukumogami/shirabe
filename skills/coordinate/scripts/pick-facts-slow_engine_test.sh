#!/usr/bin/env bash
# pick-facts-slow_engine_test.sh -- a run at pick_facts while its script is too
# slow for the limit it runs under (shirabe#3041): the shipped coordinate.md
# driven through real koto, with one of the script's own koto writes held
# back, as a shared store holds one. The setup and helpers are the coordinate
# engine suites' (testdata/coordinate-engine-lib.sh).
#
# koto ends a foreground default action at 30 seconds, so case 1 holds the
# write just past that, the least that shows the fault. Case 2 cuts the limit
# with koto's own host setting, and only while the write is held, to three
# times what a visit took on this machine a moment before (12 seconds at
# least): a fixed cut stops an ordinary visit when the machine is busy.
#
# Needs koto, jq and git; skips itself (exit 87) without them.
# Usage: bash skills/coordinate/scripts/pick-facts-slow_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"

# koto with the write of the facts held back while $T/write-wait names a
# number of seconds; every other call goes straight to the real one. It is a
# file since a command koto runs doesn't see a variable exported here.
REAL_KOTO=$(type -P koto)
cat > "$T/bin/koto" <<STAND_IN
#!/usr/bin/env bash
case "\$*" in
    "context add "*" coord/pick.json "*)
        echo x >> "$T/write.calls"
        [ ! -f "$T/write-wait" ] || sleep "\$(cat "$T/write-wait")" ;;
esac
exec "$REAL_KOTO" "\$@"
STAND_IN
chmod +x "$T/bin/koto"
hash -r

# raw [koto next args...]: exactly one tick of $S, unlike the lib's tick, which
# waits a background run out. Sets OUT, koto's answer.
raw() { OUT=$(cd "$WD" && command koto next "$S" "$@" --no-cleanup 2>"$T/tick.err"); }
hold() { (cd "$WD" && bash "$PS/pick-facts.sh" --hold --session "$S" "$@"); }
action() { printf '%s' "$OUT" | jq -r '(.blocking_conditions // [])[] | select(.name == "__action__") | .status' 2>/dev/null; }
state() { printf '%s' "$OUT" | jq -r '.state // empty'; }
why() { printf '%s' "$OUT" | jq -c '{state, directive, blocking_conditions}' 2>/dev/null | cut -c1-6000; }
# settle [koto next args...]: tick, then hold and tick until the action is no
# longer running, as the directive says to. TICKS counts the ticks.
settle() {
    local end=$((SECONDS + 240))
    raw "$@"; TICKS=1
    while case "$(action)" in running | orphaned) [ "$SECONDS" -lt "$end" ] ;; *) false ;; esac; do
        hold --at-most 180 > "$T/hold.out" 2>&1
        raw; TICKS=$((TICKS + 1))
    done
}
sealed() { (cd "$WD" && bash "$PS/coord-log.sh" capture --session "$S" --name PICK --state pick_facts) | sed 's/ sealed:.*//'; }
runs() { (cd "$WD" && bash "$PS/coord-log.sh" action-runs --session "$S" --state pick_facts); }
# The run's record and its entries, as the session holds them.
record() { (cd "$WD" && for k in $(koto context list "$S" | jq -r '.[] | select(startswith("record/"))' | sort); do printf '%s ' "$k"; koto context get "$S" "$k"; done); }
RESUME='{"event":"resume"}'

echo "== 1. a visit whose write takes 32 seconds still reaches pick =="
if empty_run slowpick; then
    echo 32 > "$T/write-wait"
    settle --with-data "$RESUME"
    rm -f "$T/write-wait"
    CROSSED="1: pick-facts.sh took longer than koto's 30-second limit for a command, and the run still goes on to pick"
    if [ "$(state)" = pick ]; then ok "$CROSSED"; else bad "$CROSSED" "$(why)"; fi
    eq "1: in two ticks, one that starts the read and one after it" 2 "$TICKS"
    eq "1: and its verdict is pick" pick "$(sealed)"
else
    bad "1: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo "== 2. a script that outlasts its limit: the way back to wait =="
# limit_runs <seconds>: background runs koto starts from now on end at this
# limit, a setting of this suite's own HOME. unlimit_runs: the template's again.
limit_runs() { mkdir -p "$HOME/.koto" && printf '[background]\nmax_timeout_secs = %s\n' "$1" > "$HOME/.koto/config.toml"; }
unlimit_runs() { rm -f "$HOME/.koto/config.toml"; }
[ ! -e "$HOME/.koto/config.toml" ] || bad "2: this suite's koto has no config to overwrite" "$(cat "$HOME/.koto/config.toml")"
# The shipped limit, which --hold's 310 seconds and the directive's 330000 ms
# are set from.
eq "2: pick_facts ships with 300 seconds" 300 \
    "$(sed -n '/^  pick_facts:$/,/^    gates:$/s/^      timeout_secs: //p' "$TPL")"
if empty_run stuckpick; then
    BEFORE=$(record)
    VISIT=$(jq -rs '[.[] | select(.type == "default_action_executed" and .payload.state == "pick_facts") | .payload.duration_ms] | last | . / 1000 | ceil' "$(logf)")
    LIMIT=$((VISIT * 3)); [ "$LIMIT" -ge 12 ] || LIMIT=12
    limit_runs "$LIMIT"
    echo $((LIMIT * 10)) > "$T/write-wait"
    raw --with-data "$RESUME"
    eq "2: the tick that starts the read answers running" "pick_facts running" "$(state) $(action)"
    eq "2: under the cut limit (a visit took $VISIT s)" "$LIMIT true" \
        "$(printf '%s' "$OUT" | jq -r '.blocking_conditions[] | select(.name == "__action__") | .output // . | "\(.timeout_secs) \(.timeout_capped)"')"
    case "$(why)" in *330000*--hold*) ok "2: the directive names the one-call wait and the timeout to give it" ;;
        *) bad "2: the directive names the one-call wait and the timeout to give it" "$(why)" ;; esac
    for n in 1 2 3; do
        settle
        eq "2: run $n is stopped at its limit, and the state holds" "pick_facts timed_out" "$(state) $(action)"
        # What koto's answer says, on this tick, about what to do next.
        case "$(why)" in *"unknown, not nothing"*"Tick again with nothing submitted"*) ok "2: run $n: the answer says what to do next" ;;
            *) bad "2: run $n: the answer says what to do next" "$(why)" ;; esac
    done
    eq "2: the three stopped runs count, the last at the part it was in" "3 pick-facts: reading the-writes-of-the-facts" \
        "$(runs | jq -r '"\(.failed) \(.stderr | split("\n") | map(select(startswith("pick-facts: reading"))) | last)"')"
    eq "2: they changed nothing in the record" "$BEFORE" "$(record)"
    : > "$T/write.calls"
    settle
    eq "2: the next tick leaves pick_facts for the state that says so" pick_unread "$(state)"
    eq "2: writing nothing" 0 "$(wc -l < "$T/write.calls" | tr -d ' ')"
    eq "2: its verdict is not nothing-free" "pick-unread 3 the-writes-of-the-facts" "$(sealed)"
    # One sentence: what happened, and what the coordinator does next.
    SAYS=$(printf '%s' "$OUT" | jq -r '.directive' | tr '\n' ' ' | sed 's/  */ /g')
    for want in "Three reads of what pick needs ended badly" "unknown and nothing was picked" "submit \`go: wait\`" \
        "tick \`resume\` to read again" "pick-unread 3 the-writes-of-the-facts"; do
        case "$SAYS" in *"$want"*) ok "2: the directive says: $want" ;; *) bad "2: the directive says: $want" "$SAYS" ;; esac
    done
    raw --with-data '{"go":"wait"}'
    eq "2: go: wait reaches wait" wait "$(state)"
    snap_save unread
    settle --with-data '{"event":"report","unit":"feat-1","report":"The loader is in review."}'
    eq "2: a report that came in meanwhile is taken there" classify_report "$(state)"
    if snap_load unread; then
        # Still slow: the tries are a new visit's, so it reads again.
        settle --with-data "$RESUME"
        eq "2: resume tries again, its tries counted from one" "pick_facts timed_out 1" "$(state) $(action) $(runs | jq -r '.failed')"
        rm -f "$T/write-wait"
        unlimit_runs
        settle
        eq "2: once the store answers in time, that visit reaches pick" "pick pick" "$(state) $(sealed)"
    else
        bad "2: load the run as it stood at wait"
    fi
else
    bad "2: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo
echo "pick-facts-slow: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
