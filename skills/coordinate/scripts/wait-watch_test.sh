#!/usr/bin/env bash
# wait-watch_test.sh -- wait-watch.sh blocks until a ring, a checks finish,
# the bound or a takeover, prints one line naming it, and exits; --check
# reports whether the run's wait is armed and --stop-extra stops all but the
# newest watcher.
#
# Covers: each cause against a stubbed koto watch and a stubbed gh GraphQL
# read (no network); --since honoured, a ring before arming exiting at once,
# and every line carrying the last slice's cursor; a passed and a failed
# finish printing unit, pr, head and result; a signature already in
# wait/checks_seen (with or without words after it) not exiting, and a re-run
# on the same head (a later completion time) exiting; merged and closed pull
# requests skipped, and a head still running not final; a GitHub failure
# never exiting, doubling the read interval up to its ceiling and ending at
# the bound, with gh's stderr reduced to its HTTP status line; one pull
# request GitHub can't resolve not holding back another's finish; the query
# taking every pull request as a variable, never in its text, and ten
# tracked pull requests costing one query a minute; a holding added while
# the watcher runs read at the next re-read; a cursor that fails its pattern
# a non-zero exit with no line; a koto failure exit 2; --check's four
# answers from a fixture process listing, counting only this user's watchers
# on this exact session and a watcher's subshell once; --stop-extra on real
# processes leaving the newest, and re-reading a pid before signalling it.
#
# Usage: bash skills/coordinate/scripts/wait-watch_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }
REAL_PS=$(command -v ps)
. "$HERE/testdata/test-lib.sh"
WWS="$HERE/wait-watch.sh"
export WW="$T/ww" TESTDATA="$HERE/testdata"
mkdir -p "$WW" "$T/bin" "$T/psbin" "$T/fake"

# koto stand-in: `request watch` served from $WW/rings (a count; the cursor is
# w1:<count>:), $WW/superseded (koto's takeover refusal), $WW/kotofail (any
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
echo slice >> "$WW/slices"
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
# gh stand-in: `api graphql` only, answered from $WW/prs.json (pull request
# objects keyed "owner/name#n"); every call's time and the query's variables
# are logged. $WW/ghfail answers a rate limit, with a body after the status;
# a pull request the fixture lacks answers null beside a NOT_FOUND error, and
# gh's exit is then 1, as GitHub and gh answer one that can't be resolved.
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
[ "${1:-} ${2:-}" = "api graphql" ] || { echo "gh stub: unexpected: $*" >&2; exit 9; }
shift 2
echo "$SECONDS" >> "$WW/gh.calls"
: > "$WW/vars"
while [ $# -gt 0 ]; do
    case "$1" in
        -f|-F) case "$2" in query=*) printf '%s\n' "${2#query=}" > "$WW/query" ;; *) printf '%s\n' "$2" >> "$WW/vars" ;; esac; shift 2 ;;
        *) shift ;;
    esac
done
if [ -e "$WW/ghfail" ]; then
    echo "gh: API rate limit exceeded for user. secret-body-text (HTTP 403)" >&2
    exit 1
fi
jq -Rn --slurpfile prs "$WW/prs.json" '[inputs | capture("^(?<k>[orn])(?<i>[0-9]+)=(?<v>.*)$")]
    | group_by(.i)
    | map({i: .[0].i, o: (map(select(.k == "o"))[0].v), r: (map(select(.k == "r"))[0].v), n: (map(select(.k == "n"))[0].v)})
    | {data: (map({key: "p\(.i)", value: {pullRequest: ($prs[0]["\(.o)/\(.r)#\(.n)"] // null)}}) | from_entries)}
    | if any(.data[]; .pullRequest == null) then .errors = [{type: "NOT_FOUND", message: "Could not resolve"}] else . end' \
    < "$WW/vars" > "$WW/answer.json"
cat "$WW/answer.json"
# Like gh, exit 1 on an answer that carries errors.
jq -e '.errors == null' "$WW/answer.json" > /dev/null || exit 1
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

run_check() { check_run '"COMPLETED"' "\"$1\"" "\"$2\""; }
check_run() { printf '{"__typename":"CheckRun","status":%s,"conclusion":%s,"completedAt":%s}' "$1" "$2" "$3"; }
# pr <key> <state> <head> <check-json>...: put one pull request in the fixture.
pr() {
    local key=$1 st=$2 head=$3 nodes
    shift 3
    nodes=$(printf '%s\n' "$@" | jq -sc .)
    [ -f "$WW/prs.json" ] || echo '{}' > "$WW/prs.json"
    jq --arg k "$key" --arg s "$st" --arg h "$head" --argjson n "$nodes" \
        '.[$k] = {state: $s, headRefOid: $h, commits: {nodes: [{commit: {oid: $h,
            statusCheckRollup: {contexts: {pageInfo: {hasNextPage: false}, nodes: $n}}}}]}}' \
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
ONE=$(jq -nc --argjson a "$(holding alpha)" '[$a]')
RUNNING=$(check_run '"IN_PROGRESS"' null null)

echo "== a ring =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
( sleep 2; echo 1 > "$WW/rings" ) &
watch --bound-secs 20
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
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check SUCCESS 2026-09-26T09:00:00Z)" "$(run_check SKIPPED 2026-09-26T09:01:00Z)"
watch --bound-secs 10
eq "a passing finish prints unit, pr, head and result" \
    "0 cause=checks unit=alpha pr=https://github.com/acme/widgets/pull/12 head=$SHA_HEAD result=passed cursor=w1:0:" "$RC $OUT"
fresh "$ONE"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check SUCCESS 2026-09-26T09:00:00Z)" "$(run_check FAILURE 2026-09-26T09:01:00Z)"
watch --bound-secs 10
eq "a failing finish is result=failed" \
    "0 cause=checks unit=alpha pr=https://github.com/acme/widgets/pull/12 head=$SHA_HEAD result=failed cursor=w1:0:" "$RC $OUT"
fresh "$ONE"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check SUCCESS 2026-09-26T09:00:00Z)" \
    '{"__typename":"StatusContext","state":"ERROR","createdAt":"2026-09-26T09:02:00Z"}'
watch --bound-secs 10
eq "a status context in ERROR is a failed finish" "0 failed" "$RC $(printf '%s' "$OUT" | sed -n 's/.*result=\([a-z]*\).*/\1/p')"

echo "== wait/checks_seen =="
fresh "$ONE"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check SUCCESS 2026-09-26T09:00:00Z)" "$(run_check SUCCESS 2026-09-26T09:05:00Z)"
printf 'acme/widgets#12 %s passed 2026-09-26T09:05:00Z\n' "$SHA_HEAD" | koto context add "$S" wait/checks_seen
watch --bound-secs 3
eq "a signature already in wait/checks_seen doesn't exit" "0 cause=bound cursor=w1:0:" "$RC $OUT"
printf 'acme/widgets#12 %s passed 2026-09-26T09:05:00Z given-up\n' "$SHA_HEAD" | koto context add "$S" wait/checks_seen
watch --bound-secs 3
eq "  ... nor one with words after it" "0 cause=bound cursor=w1:0:" "$RC $OUT"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check SUCCESS 2026-09-26T09:00:00Z)" "$(run_check SUCCESS 2026-09-26T09:40:00Z)"
watch --bound-secs 5
eq "a re-run on the same head completes later, so it exits" "0 cause=checks $SHA_HEAD" "$RC $(printf '%s' "$OUT" | sed -n 's/^\(cause=checks\).*head=\([0-9a-f]*\).*/\1 \2/p')"
pr "acme/widgets#12" OPEN "$SHA_OTHER" "$(run_check SUCCESS 2026-09-26T09:05:00Z)"
watch --bound-secs 5
eq "a new head is a new signature" "0 $SHA_OTHER" "$RC $(printf '%s' "$OUT" | sed -n 's/.*head=\([0-9a-f]*\).*/\1/p')"

echo "== merged and closed pull requests =="
for st in MERGED CLOSED; do
    fresh "$ONE"; pr "acme/widgets#12" "$st" "$SHA_HEAD" "$(run_check SUCCESS 2026-09-26T09:00:00Z)"
    watch --bound-secs 3
    eq "a $st pull request is skipped" "0 cause=bound cursor=w1:0:" "$RC $OUT"
done

echo "== a GitHub failure =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check SUCCESS 2026-09-26T09:00:00Z)"
touch "$WW/ghfail"
watch --bound-secs 9
eq "a failure that lasts to the bound ends with cause=bound" "0 cause=bound cursor=w1:0:" "$RC $OUT"
UNCAPPED=$(wc -l < "$WW/gh.calls" | tr -d ' ')
# Reads at about 1s, then 1+2, then 3+4: three in nine seconds, not nine.
[ "$UNCAPPED" -ge 2 ] && [ "$UNCAPPED" -le 4 ] && ok "the read interval doubles after each failure ($UNCAPPED reads in 9s)" \
    || bad "the read interval doubles after each failure" "$UNCAPPED reads"
grep -q 'HTTP 403' "$T/err" && ! grep -q 'secret-body-text' "$T/err" && ok "  ... gh's stderr is reduced to its HTTP status" \
    || bad "  ... gh's stderr is reduced to its HTTP status" "$(cat "$T/err")"
rm -f "$WW/gh.calls"
WAIT_WATCH_READ_MAX_SECS=2 watch --bound-secs 9
CAPPED=$(wc -l < "$WW/gh.calls" | tr -d ' ')
[ "$CAPPED" -gt "$UNCAPPED" ] && ok "  ... up to its ceiling ($CAPPED reads in 9s at a 2s ceiling)" || bad "  ... up to its ceiling" "$CAPPED vs $UNCAPPED"
rm -f "$WW/ghfail" "$WW/gh.calls"
watch --bound-secs 9
eq "after the failure clears, the finish is read" "0 cause=checks" "$RC ${OUT%% *}"

echo "== a pull request GitHub can't resolve =="
TWO=$(jq -nc --argjson a "$(holding alpha '{"unit": "Feature 1", "pull_request": "[#11](https://github.com/acme/widgets/pull/11)"}')" \
    --argjson b "$(holding beta)" '[$a, $b]')
fresh "$TWO"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check SUCCESS 2026-09-26T09:00:00Z)"
watch --bound-secs 6
eq "one unresolvable pull request beside an error doesn't hold back the other's finish" \
    "0 cause=checks unit=beta" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
eq "  ... read on the first query, not after a backoff" 1 "$(wc -l < "$WW/gh.calls" | tr -d ' ')"
fresh "$ONE"; echo '{}' > "$WW/prs.json"
watch --bound-secs 4
eq "an answer with errors and no pull request at all is a failed read" "0 cause=bound" "$RC ${OUT% cursor=*}"
grep -q 'the GitHub read failed' "$T/err" && ok "  ... said on stderr" || bad "  ... said on stderr" "$(cat "$T/err")"

echo "== ten pull requests, one query a minute =="
TEN=$(for i in 0 1 2 3 4 5 6 7 8 9; do holding "w$i" "{\"unit\": \"Feature 1$i\", \"pull_request\": \"[#2$i](https://github.com/acme/widgets/pull/2$i)\"}"; done | jq -sc .)
fresh "$TEN"
for i in 0 1 2 3 4 5 6 7 8 9; do pr "acme/widgets#2$i" OPEN "$SHA_HEAD" "$RUNNING"; done
READ=60 watch --bound-secs 6
eq "ten tracked pull requests over six seconds: the bound, after one query" "0 cause=bound 1" "$RC ${OUT% cursor=*} $(wc -l < "$WW/gh.calls" | tr -d ' ')"
eq "  ... the one query names all ten" "10" "$(grep -c '^n[0-9]*=2[0-9]$' "$WW/vars")"
if grep -q 'acme\|widgets\|2[0-9]' "$WW/query"; then bad "  ... and none of them is in the query text" "$(cat "$WW/query")"
else ok "  ... and none of them is in the query text"; fi
grep -q '\$n9: Int!' "$WW/query" && ok "  ... each is a typed variable" || bad "  ... each is a typed variable" "$(cat "$WW/query")"

echo "== a holding added mid-wait =="
NOPR=$(jq -nc --argjson a "$(holding alpha '{"pull_request": ""}')" '[$a]')
fresh "$NOPR"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check SUCCESS 2026-09-26T09:00:00Z)"
( sleep 2; seed_session "$S" "$(record_json roadmap plugin-system | jq -c --argjson h "$ONE" '.holdings = $h')" ) &
WAIT_WATCH_REREAD_SECS=3 watch --bound-secs 15
wait
eq "a pull request linked while the watcher runs is read at the next re-read" "0 cause=checks unit=alpha" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"

echo "== --check =="
P="$T/psbin:$PATH"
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
