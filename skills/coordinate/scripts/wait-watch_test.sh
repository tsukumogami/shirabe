#!/usr/bin/env bash
# wait-watch_test.sh -- wait-watch.sh blocks until a ring, a checks finish,
# the bound or a takeover, prints one line naming it, and exits; --check
# reports whether the run's wait is armed and --stop-extra stops all but the
# newest watcher.
#
# Covers: each cause against a stubbed koto watch and a stubbed gh serving
# the three REST routes checks-read.sh reads (no network); --since honoured,
# a ring before arming exiting at once, and every line carrying the last
# slice's cursor; a passed and a failed finish (a failing check run, a status
# in error) printing unit, pr, head and result; a signature already in
# wait/checks_seen (with or without words after it) not exiting, and a re-run
# on the same head (a later completion time) exiting; merged and closed pull
# requests skipped, and a head still running not final; a rate limit and a
# server error never exiting, doubling the read interval up to its ceiling
# and ending at the bound, with gh's stderr reduced to its exit status and
# HTTP status; a refused checks read (HTTP 403 with no rate limit, or a pull
# request answering 404) printing a checks-error line on the first read, not
# exiting again once its signature is in wait/checks_seen and not backed off,
# and a new head's refusal exiting again; one refused pull request not holding
# back another's finish; ten tracked pull requests costing one read of three
# calls each a minute; check runs over several pages read whole; a repository
# or number outside its pattern refused before any call; a holding added
# while the watcher runs read at the next re-read; a cursor that fails its
# pattern a non-zero exit with no line; a koto failure exit 2; --check's four
# answers from a fixture process listing, counting only this user's watchers
# on this exact session and a watcher's subshell once; a hand-over's deadline
# ending the wait, told again by --check once it has passed, and giving way to
# a takeover that landed or a settle that came first; --stop-extra on real
# processes leaving the newest, and re-reading a pid before signalling it.
#
# Usage: [WW_SLOW_READ=<seconds>] bash skills/coordinate/scripts/wait-watch_test.sh
# WW_SLOW_READ makes each gh call of the sections that call slow_reads take that
# long, which is what a loaded host does to them (shirabe#3336).
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
REAL_PS=$(command -v ps)
. "$HERE/testdata/test-lib.sh"
WWS="$HERE/wait-watch.sh"
export WW="$T/ww" TESTDATA="$HERE/testdata"
mkdir -p "$WW" "$T/bin" "$T/psbin" "$T/fake"

# koto stand-in: `request watch` served from $WW/rings (a count; the cursor is
# w1:<count>:; each call is a slice, and adds a line with its start time to
# $WW/slices; $WW/ring_at holds the number of a slice that rings), $WW/superseded (koto's takeover refusal), $WW/kotofail (any
# other failure) and $WW/badcursor (a cursor outside koto's alphabet); every
# other call goes to testdata/koto.
cat > "$T/bin/koto" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-} ${2:-}" != "request watch" ]; then exec bash "$TESTDATA/koto" "$@"; fi
shift 2
to=1 since=
while [ $# -gt 0 ]; do
    case "$1" in --timeout-secs) to=$2; shift 2 ;; --since) since=$2; shift 2 ;; *) shift ;; esac
done
date +%s >> "$WW/slices"
[ -e "$WW/ring_at" ] && [ "$(grep -c . "$WW/slices")" -ge "$(cat "$WW/ring_at")" ] && echo 1 > "$WW/rings"
[ -e "$WW/superseded" ] && { echo '{"error":{"code":"session_superseded","message":"superseded by a newer session"}}'; exit 1; }
[ -e "$WW/kotofail" ] && { echo "koto stub: watch failed" >&2; exit 5; }
rings() { cat "$WW/rings" 2>/dev/null || echo 0; }
answer() {
    c="w1:$2:"; [ -e "$WW/badcursor" ] && c='w1;$(x)'
    printf '{"session":"s","woke":%s,"cursor":"%s"}\n' "$1" "$c"
    exit 0
}
if [ -n "$since" ]; then base=${since#w1:}; base=${base%:}; else base=$(rings); fi
end=$((SECONDS + to))
while :; do
    n=$(rings)
    [ "$n" -gt "$base" ] && answer true "$n"
    [ "$SECONDS" -ge "$end" ] && answer false "$n"
    sleep 0.1
done
EOF
# gh stand-in: the three REST routes checks-read.sh reads, answered from
# $WW/prs.json (pull requests keyed "owner/name#n": {state, head, runs,
# statuses}); every call's time and route are logged to $WW/gh.calls, and the
# clock's second it began in to $WW/gh.times. A pull request the fixture
# lacks answers HTTP 404. $WW/ghfail answers a rate limit
# (HTTP 403 naming it, with a body after the status); $WW/gh502 a server
# error; $WW/ghrefuse refuses the check-runs route as a token GitHub won't
# let read checks is refused (HTTP 403, no rate limit), the pull request
# route still answering. $WW/ghslow holds how many seconds every call takes.
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
[ "${1:-} ${2:-} ${3:-}" = "api --method GET" ] || { echo "gh stub: unexpected: $*" >&2; exit 9; }
shift 3
[ "${1:-}" = --paginate ] && shift
route=$1
echo "$SECONDS $route" >> "$WW/gh.calls"
date +%s >> "$WW/gh.times"
[ -e "$WW/ghslow" ] && sleep "$(cat "$WW/ghslow")"
if [ -e "$WW/ghfail" ]; then
    echo "gh: API rate limit exceeded for user. secret-body-text (HTTP 403)" >&2
    exit 1
fi
[ -e "$WW/gh502" ] && { echo "gh: Bad Gateway secret-body-text (HTTP 502)" >&2; exit 1; }
case "$route" in
    repos/*/pulls/*)
        r=${route#repos/}; r=${r%/pulls/*}; n=${route##*/}
        jq -e --arg k "$r#$n" '.[$k] // empty | {state: (if .state == "OPEN" then "open" else "closed" end),
            merged_at: (if .state == "MERGED" then "2026-09-26T10:00:00Z" else null end), head: {sha: .head}}' "$WW/prs.json" \
            || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; } ;;
    repos/*/commits/*/check-runs\?*)
        [ -e "$WW/ghrefuse" ] && { echo "gh: Resource not accessible by personal access token secret-body-text (HTTP 403)" >&2; exit 1; }
        r=${route#repos/}; r=${r%/commits/*}; h=${route#*/commits/}; h=${h%%/*}
        # $WW/paged answers one page per check run, as --paginate prints them.
        jq -c --arg r "$r" --arg h "$h" --argjson paged "$([ -e "$WW/paged" ] && echo true || echo false)" '
            [to_entries[] | select((.key | startswith($r + "#")) and .value.head == $h) | .value.runs] | first // []
            | if $paged and length > 0 then .[] | {total_count: 1, check_runs: [.]} else {total_count: length, check_runs: .} end' "$WW/prs.json" ;;
    repos/*/commits/*/status\?*)
        r=${route#repos/}; r=${r%/commits/*}; h=${route#*/commits/}; h=${h%%/*}
        jq -c --arg r "$r" --arg h "$h" '[to_entries[] | select((.key | startswith($r + "#")) and .value.head == $h) | .value.statuses] | first // []
            | {sha: $h, total_count: length, statuses: .}' "$WW/prs.json" ;;
    *) echo "gh stub: unexpected route: $route" >&2; exit 9 ;;
esac
EOF
# ps stand-in for --check: `ps -A ...` prints $WW/ps.txt; any other call (the
# --stop-extra re-read, `ps -p`) is logged and goes to the real ps.
cat > "$T/psbin/ps" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = -A ]; then cat "\$WW/ps.txt"; exit 0; fi
echo "\$*" >> "\$WW/ps.calls"
exec "$REAL_PS" "\$@"
EOF
chmod +x "$T/bin/koto" "$T/bin/gh" "$T/psbin/ps"
PATH="$T/bin:$PATH"
export PATH

S=coordinate-roadmap-plugin-system-20260926T080000Z
ME=$(id -u)
OTHER=$((ME + 1))

run_check() { check_run '"completed"' "\"$1\"" "\"$2\""; }
check_run() { printf '{"name":"ci","status":%s,"conclusion":%s,"completed_at":%s}' "$1" "$2" "$3"; }
status_ctx() { printf '{"context":"ci/ext","state":"%s","created_at":"%s"}' "$1" "$2"; }
# pr <key> <state> <head> <check-json>...: put one pull request in the
# fixture; a check with a context is a status, any other a check run.
pr() {
    local key=$1 st=$2 head=$3 nodes
    shift 3
    nodes=$(printf '%s\n' "$@" | jq -sc .)
    [ -f "$WW/prs.json" ] || echo '{}' > "$WW/prs.json"
    jq --arg k "$key" --arg s "$st" --arg h "$head" --argjson n "$nodes" \
        '.[$k] = {state: $s, head: $h, runs: [$n[] | select(has("context") | not)], statuses: [$n[] | select(has("context"))]}' \
        "$WW/prs.json" > "$WW/prs.new" && mv "$WW/prs.new" "$WW/prs.json"
}
# fresh <holdings-json>: a new run whose record holds these rows, and an empty
# fixture, ring count and call log.
fresh() {
    rm -rf "$KOTO_STORE/context/$S" "$KOTO_STORE/sessions/$S" "$WW"/*
    db_init
    found_session "$S" "$(roadmap_vars plugin-system)"
    seed_session "$S" "$(record_json roadmap plugin-system | jq -c --argjson h "$1" '.holdings = $h')"
    echo '{}' > "$WW/prs.json"
    echo 0 > "$WW/rings"
}
# watch [args]: run the watcher with one-second slices and reads; OUT, RC, EL.
watch() {
    local t0=$SECONDS
    OUT=$(WAIT_WATCH_SLICE_SECS=1 WAIT_WATCH_READ_SECS=${READ:-1} bash "$WWS" --session "$S" "$@" 2> "$T/err")
    RC=$?
    EL=$((SECONDS - t0))
}
# slow_reads: under WW_SLOW_READ=<seconds>, every gh call from here to the next
# `fresh` takes that long, as on a loaded host. The two sections on a failed and
# a refused read call it, so their checks can be run against slow reads.
slow_reads() { [ -z "${WW_SLOW_READ:-}" ] || echo "$WW_SLOW_READ" > "$WW/ghslow"; }
ONE=$(jq -nc --argjson a "$(holding alpha)" '[$a]')
RUNNING=$(check_run '"in_progress"' null null)

echo "== a ring =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
echo 2 > "$WW/ring_at"
watch --bound-secs 60
eq "a ring exits 0 with cause=ring and the cursor of the slice that heard it; a check still running is no finish" \
    "0 cause=ring cursor=w1:1:" "$RC $OUT"

echo "== --since =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
echo 1 > "$WW/rings"
watch --since w1:0: --bound-secs 20
eq "a ring after the cursor passed in, before arming, exits at once" "0 cause=ring cursor=w1:1:" "$RC $OUT"
[ "$EL" -le 1 ] && ok "  ... without waiting for a slice" || bad "  ... without waiting for a slice" "took ${EL}s"
watch --since w1:1: --bound-secs 2
eq "a cursor that already covers the ring doesn't wake; the bound line carries the cursor" "0 cause=bound cursor=w1:1:" "$RC $OUT"

echo "== the bound =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
watch --bound-secs 2
eq "nothing before the bound exits 0 with cause=bound" "0 cause=bound cursor=w1:0:" "$RC $OUT"

echo "== a takeover =="
fresh "$ONE"; touch "$WW/superseded"
watch --since w1:4: --bound-secs 5
eq "koto's session_superseded refusal is cause=superseded with the cursor held" "0 cause=superseded cursor=w1:4:" "$RC $OUT"
fresh "$ONE"; touch "$WW/kotofail"
watch --bound-secs 5
eq "any other koto failure exits 2 with no line" "2 " "$RC $OUT"
grep -q 'koto request watch failed' "$T/err" && ok "  ... and says why on stderr" || bad "  ... and says why on stderr" "$(cat "$T/err")"
fresh "$ONE"; touch "$WW/badcursor"
watch --bound-secs 5
eq "a cursor outside its pattern exits 3 and prints no line" "3 " "$RC $OUT"

echo "== a checks finish =="
fresh "$ONE"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$(run_check skipped 2026-09-26T09:01:00Z)"
watch --bound-secs 10
eq "a passing finish prints unit, pr, head and result" \
    "0 cause=checks unit=alpha pr=https://github.com/acme/widgets/pull/12 head=$SHA_HEAD result=passed cursor=w1:0:" "$RC $OUT"
fresh "$ONE"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$(run_check failure 2026-09-26T09:01:00Z)"
watch --bound-secs 10
eq "a failing finish is result=failed" \
    "0 cause=checks unit=alpha pr=https://github.com/acme/widgets/pull/12 head=$SHA_HEAD result=failed cursor=w1:0:" "$RC $OUT"
fresh "$ONE"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" \
    "$(status_ctx error 2026-09-26T09:02:00Z)"
watch --bound-secs 10
eq "a status in error is a failed finish" "0 failed" "$RC $(printf '%s' "$OUT" | sed -n 's/.*result=\([a-z]*\).*/\1/p')"

echo "== wait/checks_seen =="
fresh "$ONE"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$(run_check success 2026-09-26T09:05:00Z)"
printf 'acme/widgets#12 %s passed 2026-09-26T09:05:00Z\n' "$SHA_HEAD" | koto context add "$S" wait/checks_seen
watch --bound-secs 3
eq "a signature already in wait/checks_seen doesn't exit" "0 cause=bound cursor=w1:0:" "$RC $OUT"
printf 'acme/widgets#12 %s passed 2026-09-26T09:05:00Z given-up\n' "$SHA_HEAD" | koto context add "$S" wait/checks_seen
watch --bound-secs 3
eq "  ... nor one with words after it" "0 cause=bound cursor=w1:0:" "$RC $OUT"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$(run_check success 2026-09-26T09:40:00Z)"
watch --bound-secs 5
eq "a re-run on the same head completes later, so it exits" "0 cause=checks $SHA_HEAD" "$RC $(printf '%s' "$OUT" | sed -n 's/^\(cause=checks\).*head=\([0-9a-f]*\).*/\1 \2/p')"
pr "acme/widgets#12" OPEN "$SHA_OTHER" "$(run_check success 2026-09-26T09:05:00Z)"
watch --bound-secs 5
eq "a new head is a new signature" "0 $SHA_OTHER" "$RC $(printf '%s' "$OUT" | sed -n 's/.*head=\([0-9a-f]*\).*/\1/p')"

echo "== merged and closed pull requests =="
for st in MERGED CLOSED; do
    fresh "$ONE"; pr "acme/widgets#12" "$st" "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
    watch --bound-secs 3
    eq "a $st pull request is skipped" "0 cause=bound cursor=w1:0:" "$RC $OUT"
done

echo "== a GitHub failure =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
slow_reads
touch "$WW/ghfail"
watch --bound-secs 3
eq "a rate limit that lasts to the bound ends with cause=bound" "0 cause=bound cursor=w1:0:" "$RC $OUT"
# When a read is due is checked in ways a slow host can't upset. Each failed
# read is one call, so the seconds between two calls are the wait between two
# reads and whatever the first one took: a slow host only makes them longer.
# How many reads fit is counted over the watcher's slices, up to the one that
# rings, never over seconds. The bounds of 300 only stop a watcher that never
# hears the ring.
# gaps <n>: the seconds between the first <n> + 1 calls, on one line.
gaps() { awk -v n="$1" 'NR > 1 && NR <= n + 1 { printf "%s%s", sep, $1 - last; sep = " " } { last = $1 }' "$WW/gh.times"; }
# at_least <gaps> <want>...: each gap is there and no shorter than its wanted one.
at_least() {
    local got="$1 " g w
    shift
    for w in "$@"; do
        g=${got%% *}
        got=${got#* }
        [ -n "$g" ] && [ "$g" -ge "$w" ] || return 1
    done
}
# ring_after <n>: the next watch hears a ring on slice n + 1, after n whole
# slices, and starts with no slice and no call on record.
ring_after() {
    echo 0 > "$WW/rings"
    echo $(($1 + 1)) > "$WW/ring_at"
    rm -f "$WW/slices" "$WW/gh.calls" "$WW/gh.times"
}
no_ring() { echo 0 > "$WW/rings"; rm -f "$WW/ring_at"; }
RUNG="0 cause=ring cursor=w1:1:"
# On a fast host the reads come after slices 1, 3 and 7, so eight slices hold
# three; a slower one fits more in, never fewer.
ring_after 8
watch --bound-secs 300
GAPS=$(gaps 2)
[ "$RC $OUT" = "$RUNG" ] && at_least "$GAPS" 2 4 \
    && ok "the read interval doubles after each failure (${GAPS/ /s, then }s between reads)" \
    || bad "the read interval doubles after each failure" "$RC $OUT, gaps [$GAPS], wanted at least 2 and 4"
grep -q 'gh-exit-1,http-403' "$T/err" && ! grep -q 'secret-body-text' "$T/err" && ok "  ... gh's stderr is reduced to its exit status and HTTP status" \
    || bad "  ... gh's stderr is reduced to its exit status and HTTP status" "$(cat "$T/err")"
# At a two-second ceiling a read is due at most two slices after the last, since
# a slice ends only once the clock's second has changed: at least six reads in
# twelve slices, however slow the host. With no ceiling a fast host makes three.
ring_after 12
WAIT_WATCH_READ_MAX_SECS=2 watch --bound-secs 300
CAPPED=$(wc -l < "$WW/gh.calls" | tr -d ' ')
[ "$RC $OUT" = "$RUNG" ] && [ "$CAPPED" -ge 6 ] && ok "  ... up to its ceiling ($CAPPED reads in twelve slices at a 2s ceiling)" \
    || bad "  ... up to its ceiling" "$RC $OUT, $CAPPED reads in twelve slices, wanted at least 6"
rm -f "$WW/ghfail"
touch "$WW/gh502"
ring_after 4
watch --bound-secs 300
GAPS=$(gaps 1)
[ "$RC $OUT" = "$RUNG" ] && at_least "$GAPS" 2 && ok "a server error backs off the same way, never a line (${GAPS}s between reads)" \
    || bad "a server error backs off the same way, never a line" "$RC $OUT, gap [$GAPS], wanted at least 2"
no_ring
rm -f "$WW/gh502" "$WW/gh.calls" "$WW/ghslow"
watch --bound-secs 9
eq "after the failure clears, the finish is read" "0 cause=checks" "$RC ${OUT%% *}"

echo "== a refused checks read =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
slow_reads
touch "$WW/ghrefuse"
watch --bound-secs 60
eq "checks GitHub refuses (HTTP 403, no rate limit) are a checks-error line, never silence" \
    "0 cause=checks-error unit=alpha pr=https://github.com/acme/widgets/pull/12 head=$SHA_HEAD detail=gh-exit-1,http-403 cursor=w1:0:" "$RC $OUT"
# One slice, then one read of two calls: the pull request and the refused check runs.
eq "  ... on the first read, with no backoff" "1 slice, 2 calls" \
    "$(wc -l < "$WW/slices" | tr -d ' ') slice, $(wc -l < "$WW/gh.calls" | tr -d ' ') calls"
! grep -q 'secret-body-text' "$T/err" && ok "  ... with none of gh's message" || bad "  ... with none of gh's message" "$(cat "$T/err")"
printf 'acme/widgets#12 %s error refused\n' "$SHA_HEAD" | koto context add "$S" wait/checks_seen
ring_after 5
watch --bound-secs 300
eq "a refusal already in wait/checks_seen doesn't exit" "$RUNG" "$RC $OUT"
# Two calls a read, and a read after each of the five slices before the ring,
# as at the base interval below. A backed-off read leaves slices without one.
eq "  ... and isn't backed off" "10 calls in five slices" "$(wc -l < "$WW/gh.calls" | tr -d ' ') calls in five slices"
no_ring
rm -f "$WW/ghslow"
pr "acme/widgets#12" OPEN "$SHA_OTHER" "$(run_check success 2026-09-26T09:00:00Z)"
watch --bound-secs 5
eq "  ... a new head's refusal is a new one" "0 cause=checks-error $SHA_OTHER" \
    "$RC $(printf '%s' "$OUT" | sed -n 's/^\(cause=checks-error\).*head=\([0-9a-f]*\).*/\1 \2/p')"
rm -f "$WW/ghrefuse"
fresh "$ONE"
watch --bound-secs 5
eq "a pull request GitHub answers 404 is a checks-error with no head" \
    "0 cause=checks-error unit=alpha pr=https://github.com/acme/widgets/pull/12 head=none detail=gh-exit-1,http-404 cursor=w1:0:" "$RC $OUT"

echo "== a pull request GitHub can't read beside another's finish =="
TWO=$(jq -nc --argjson a "$(holding alpha '{"unit": "Feature 1", "pull_request": "[#11](https://github.com/acme/widgets/pull/11)"}')" \
    --argjson b "$(holding beta)" '[$a, $b]')
fresh "$TWO"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
watch --bound-secs 6
eq "one refused pull request doesn't hold back the other's finish" \
    "0 cause=checks unit=beta" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
eq "  ... read on the first round, not after a backoff (four calls)" 4 "$(wc -l < "$WW/gh.calls" | tr -d ' ')"
printf 'acme/widgets#12 %s passed 2026-09-26T09:00:00Z\n' "$SHA_HEAD" | koto context add "$S" wait/checks_seen
watch --bound-secs 6
eq "  ... and once that finish is taken in, the refusal is the line" "0 cause=checks-error unit=alpha head=none" \
    "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2) $(printf '%s' "$OUT" | cut -d' ' -f4)"

echo "== ten pull requests, one read inside the bound =="
TEN=$(for i in 0 1 2 3 4 5 6 7 8 9; do holding "w$i" "{\"unit\": \"Feature 1$i\", \"pull_request\": \"[#2$i](https://github.com/acme/widgets/pull/2$i)\"}"; done | jq -sc .)
fresh "$TEN"
for i in 0 1 2 3 4 5 6 7 8 9; do pr "acme/widgets#2$i" OPEN "$SHA_HEAD" "$RUNNING"; done
READ=60 watch --bound-secs 6
eq "ten tracked pull requests over six seconds: the bound, after one read of three calls each" "0 cause=bound 30" \
    "$RC ${OUT% cursor=*} $(wc -l < "$WW/gh.calls" | tr -d ' ')"
eq "  ... each pull request read on its own route" "10" "$(grep -c ' repos/acme/widgets/pulls/2[0-9]$' "$WW/gh.calls")"
eq "  ... and each head's check runs and status, every page" "10 10" \
    "$(grep -c "/commits/$SHA_HEAD/check-runs?per_page=100\$" "$WW/gh.calls") $(grep -c "/commits/$SHA_HEAD/status?per_page=100\$" "$WW/gh.calls")"

echo "== ten pull requests, paced to the request budget =="
# Three requests a pull request, a base interval per two of them: ten tracked
# read every five base intervals, 360 an hour at the one-minute base. At a
# one-second base over eight seconds that is two reads (60 calls), where an
# unpaced watcher would make seven or eight (210 or more). The floor of 30
# allows one read, for a slow host whose second read lands past the bound.
fresh "$TEN"
for i in 0 1 2 3 4 5 6 7 8 9; do pr "acme/widgets#2$i" OPEN "$SHA_HEAD" "$RUNNING"; done
watch --bound-secs 8
NPACED=$(wc -l < "$WW/gh.calls" | tr -d ' ')
[ "$RC" = 0 ] && [ "$NPACED" -ge 30 ] && [ "$NPACED" -le 60 ] \
    && ok "  ... at most two reads in eight one-second intervals ($NPACED calls)" \
    || bad "  ... at most two reads in eight one-second intervals" "rc $RC, $NPACED calls"
# Two tracked keep the one-second base, counted in slices and not in seconds.
# The stand-in's one-second slice ends only once the clock's second has
# changed, so at a one-second interval a read is due after every slice, however
# slow the host: a ring on the sixth slice comes after five six-call reads (30
# calls). A longer interval passes slices by with no read, and makes fewer. The
# bound only stops a watcher that never hears the ring.
fresh "$TWO"
pr "acme/widgets#11" OPEN "$SHA_HEAD" "$RUNNING"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
echo 6 > "$WW/ring_at"
watch --bound-secs 300
eq "  ... while two pull requests keep the base interval: a read after each of five slices" \
    "0 cause=ring cursor=w1:1: 30 calls" "$RC $OUT $(wc -l < "$WW/gh.calls" | tr -d ' ') calls"

echo "== check runs over several pages =="
fresh "$ONE"; touch "$WW/paged"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$RUNNING"
watch --bound-secs 3
eq "a check still running on a later page keeps the head open" "0 cause=bound cursor=w1:0:" "$RC $OUT"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$(run_check failure 2026-09-26T09:03:00Z)"
watch --bound-secs 5
eq "  ... and a failure on a later page is a failed finish" "0 failed" "$RC $(printf '%s' "$OUT" | sed -n 's/.*result=\([a-z]*\).*/\1/p')"

echo "== the route's values held to their patterns =="
(
    T2=$(mktemp -d "${TMPDIR:-/tmp}/cr.XXXXXX")
    . "$HERE/checks-read.sh"
    rm -f "$WW/gh.calls"
    cr_read "../.." 12 "$T2"; r1=$?
    cr_read "acme/widgets" "12/../x" "$T2"; r2=$?
    echo "$r1 $r2 $CR_DETAIL $(cat "$WW/gh.calls" 2>/dev/null | grep -c .)"
    rm -rf "$T2"
) > "$T/pat"
eq "a repository with a dot component or a number that isn't one is refused before any call" "2 2 pattern 0" "$(cat "$T/pat")"

echo "== a holding added mid-wait =="
NOPR=$(jq -nc --argjson a "$(holding alpha '{"pull_request": ""}')" '[$a]')
fresh "$NOPR"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
( sleep 2; seed_session "$S" "$(record_json roadmap plugin-system | jq -c --argjson h "$ONE" '.holdings = $h')" ) &
WAIT_WATCH_REREAD_SECS=3 watch --bound-secs 15
wait
eq "a pull request linked while the watcher runs is read at the next re-read" "0 cause=checks unit=alpha" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"

echo "== a hand-over's deadline =="
# handover_in <seconds>: the run's hand-over deadline, that far from now.
handover_in() { HANDOVER_AT=$(($(date +%s) + $1)); printf '%s' "$HANDOVER_AT" | koto context add "$S" coord/handover_by > /dev/null; }
# The 40 s leave room for a slow host to start up and stay under the 60 s bound.
fresh '[]'; handover_in 3
watch --bound-secs 60
eq "a hand-over nobody takes up ends the wait at its deadline, no holding in flight" "0 cause=handover cursor=w1:0:" "$RC $OUT"
[ "$EL" -ge 2 ] && [ "$EL" -le 40 ] && ok "  ... not before it, and not at the bound" || bad "  ... not before it, and not at the bound" "took ${EL}s"
# Told late shows in slices, whatever the host's speed. wait-watch.sh looks at the
# deadline before each slice, and once it has passed takes one last slice to hear
# a takeover that has landed. So two slices at most start at or past it: that
# last one, and one whose look came just before the deadline and whose start,
# on a slow host, came after.
LATE=$(awk -v at="$HANDOVER_AT" '$1 >= at { n++ } END { print n + 0 }' "$WW/slices")
[ "$LATE" -le 2 ] && ok "  ... with at most two slices started once it passed" || bad "  ... with at most two slices started once it passed" "$LATE started once it passed"
fresh '[]'; handover_in -60
watch --bound-secs 60
eq "a watcher armed past the deadline, as after a restart, says so" "0 cause=handover cursor=w1:0:" "$RC $OUT"
fresh '[]'; handover_in -60; : > "$WW/superseded"
watch --bound-secs 60
eq "a takeover that has landed is what's told, deadline passed or not" "0 superseded" "$RC $(printf '%s' "$OUT" | sed -n 's/^cause=\([a-z]*\) .*/\1/p')"
fresh '[]'; handover_in 600
watch --bound-secs 2
eq "a deadline past the bound leaves the bound as it was" "0 cause=bound cursor=w1:0:" "$RC $OUT"
fresh '[]'; handover_in 5
( sleep 2; koto context remove "$S" coord/handover_by > /dev/null ) &
WAIT_WATCH_REREAD_SECS=60 watch --bound-secs 9
wait
eq "a hand-over settled while the watcher runs doesn't end its wait" "0 cause=bound cursor=w1:0:" "$RC $OUT"
fresh '[]'; printf 'soon' | koto context add "$S" coord/handover_by > /dev/null
watch --bound-secs 3
eq "a deadline that can't be read is exit 2, with no line" "2 " "$RC $OUT"

echo "== --check =="
P="$T/psbin:$PATH"
fresh '[]'; handover_in 600; : > "$WW/ps.txt"
OUT=$(PATH=$P bash "$WWS" --check --session "$S")
eq "a hand-over waiting wants a watcher with no holding in flight" "armed=no" "$(printf '%s\n' "$OUT" | sed -n 1p)"
eq "  ... with the arming command" "arm: bash $WWS --session $S" "$(printf '%s\n' "$OUT" | sed -n 2p)"
LEFT=$(printf '%s\n' "$OUT" | sed -n 's/^handover=waiting left=\([0-9]*\)$/\1/p')
[ "${LEFT:-0}" -gt 540 ] && [ "$LEFT" -le 600 ] && ok "  ... and the time left" || bad "  ... and the time left" "$OUT"
fresh '[]'; handover_in -60
eq "an expired one wants no watcher and names the settle" \
    "armed=not-needed|handover=expired|settle: bash $HERE/handover-settle.sh --session $S|" \
    "$(PATH=$P bash "$WWS" --check --session "$S" | tr '\n' '|')"
fresh "$ONE"; handover_in -60; : > "$WW/ps.txt"
eq "  ... and with a holding in flight still says whether one is armed" "armed=no handover=expired" \
    "$(PATH=$P bash "$WWS" --check --session "$S" | grep -E '^(armed|handover)=' | tr '\n' ' ' | sed 's/ $//')"
fresh '[]'
eq "no holding in flight: not needed" "armed=not-needed" "$(PATH=$P bash "$WWS" --check --session "$S")"
fresh "$ONE"
: > "$WW/ps.txt"
OUT=$(PATH=$P bash "$WWS" --check --session "$S")
eq "no watcher: armed=no" "armed=no" "$(printf '%s\n' "$OUT" | sed -n 1p)"
eq "  ... with the arming command" "arm: bash $WWS --session $S" "$(printf '%s\n' "$OUT" | sed -n 2p)"
cat > "$WW/ps.txt" <<EOF
 4001     1 $ME    01:00 bash /plugins/a/skills/coordinate/scripts/wait-watch.sh --session $S --since w1:3:
 4002  4001 $ME    00:30 bash /plugins/a/skills/coordinate/scripts/wait-watch.sh --session $S --since w1:3:
 4003     1 $OTHER 00:10 bash /plugins/a/skills/coordinate/scripts/wait-watch.sh --session $S
 4004     1 $ME    00:10 /plugins/a/skills/coordinate/scripts/wait-watch.sh --session ${S}x
 4005     1 $ME    00:01 bash /plugins/a/skills/coordinate/scripts/wait-watch.sh --check --session $S
 4007     1 $ME    00:01 bash /plugins/a/skills/coordinate/scripts/not-wait-watch.sh --session $S
EOF
eq "one watcher, its subshell once, another user's and another session's not counted" "armed=yes pid=4001" \
    "$(PATH=$P bash "$WWS" --check --session "$S")"
echo " 4006     1 $ME 1-00:00:05 /plugins/b/skills/coordinate/scripts/wait-watch.sh --session=$S" >> "$WW/ps.txt"
OUT=$(PATH=$P bash "$WWS" --check --session "$S")
eq "two watchers: armed=extra, oldest first" "armed=extra pids=4006,4001" "$(printf '%s\n' "$OUT" | sed -n 1p)"
eq "  ... with the --stop-extra command" "stop: bash $WWS --stop-extra --session $S" "$(printf '%s\n' "$OUT" | sed -n 2p)"

echo "== --stop-extra =="
cat > "$T/fake/wait-watch.sh" <<'EOF'
trap 'kill $c 2>/dev/null; exit 0' TERM
sleep 30 & c=$!
wait
EOF
bash "$T/fake/wait-watch.sh" --session "$S" & P1=$!
sleep 1.2
bash "$T/fake/wait-watch.sh" --session "$S" & P2=$!
bash "$T/fake/wait-watch.sh" --session "${S}x" & P4=$!
sleep 1.2
bash "$T/fake/wait-watch.sh" --session "$S" & P3=$!
sleep 0.3
alive() { kill -0 "$1" 2> /dev/null && echo up || echo down; }
eq "three real watchers on the run are extra" "armed=extra pids=$P1,$P2,$P3" "$(bash "$WWS" --check --session "$S" | sed -n 1p)"
eq "--stop-extra stops all but the newest" "stopped=$P1,$P2 kept=$P3" "$(bash "$WWS" --stop-extra --session "$S")"
sleep 0.5
eq "  ... the older two are gone, the newest and another session's watcher run on" "down down up up" \
    "$(alive "$P1") $(alive "$P2") $(alive "$P3") $(alive "$P4")"
eq "  ... and the run is armed once" "armed=yes pid=$P3" "$(bash "$WWS" --check --session "$S")"
kill "$P3" "$P4" 2> /dev/null; wait 2> /dev/null
# A pid the listing named as a watcher that is no longer one by the time it
# would be signalled is re-read and left alone.
sleep 30 & PS1=$!
cat > "$WW/ps.txt" <<EOF
 $PS1     1 $ME    01:00 bash /plugins/a/skills/coordinate/scripts/wait-watch.sh --session $S
 4006     1 $ME    00:05 bash /plugins/a/skills/coordinate/scripts/wait-watch.sh --session $S
EOF
: > "$WW/ps.calls"
OUT=$(PATH=$P bash "$WWS" --stop-extra --session "$S")
eq "a reused pid is re-read before the signal and skipped" "stopped= kept=4006 skipped=$PS1" "$(printf '%s\n' "$OUT" | tr '\n' ' ' | sed 's/ $//')"
grep -q -- "-p $PS1" "$WW/ps.calls" && ok "  ... from its own ps read" || bad "  ... from its own ps read" "$(cat "$WW/ps.calls")"
eq "  ... and it still runs" up "$(alive "$PS1")"
kill "$PS1" 2> /dev/null; wait 2> /dev/null

echo "== usage =="
bash "$WWS" > /dev/null 2>&1; eq "no --session is a usage error" 64 $?
bash "$WWS" --session "$S" --since 'w1;x' > /dev/null 2>&1; eq "a --since outside the cursor alphabet is a usage error" 64 $?
bash "$WWS" --session "$S" --bound-secs 0 > /dev/null 2>&1; eq "a zero bound is a usage error" 64 $?

done_tests wait-watch_test
