#!/usr/bin/env bash
# wait-watch_test.sh -- wait-watch.sh blocks until a ring, a checks finish,
# the bound or a takeover, prints one line naming it, and exits; --check
# reports whether the run's wait is armed and --stop-extra stops all but the
# newest watcher.
#
# Covers: each cause against a stubbed koto watch and a stubbed gh serving the
# REST routes checks-read.sh reads (no network); --since honoured, a
# ring before arming exiting at once, and every line carrying the last slice's
# cursor; a passed and a failed finish (a failing check run, a status in
# error) printing unit, pr, head and result; a signature already in
# wait/checks_seen (with or without words after it) not exiting, and a re-run
# on the same head (a later completion time) exiting; merged and closed pull
# requests skipped, and a head still running not final; a rate limit and a
# server error never exiting, doubling the read interval (a server error's up
# to its ceiling) and ending at the bound, with gh's stderr reduced to its
# exit status and HTTP status; the default pace of five minutes, a ring heard
# at once before the first read, between two reads and during a quota's wait,
# and WAIT_WATCH_READ_SECS or --read-secs setting another, which --check's arm
# line carries as the flag; a used-up quota waited out until
# the time the refusal names (retry-after, or x-ratelimit-reset with none
# remaining), each sign of one enough by itself, or for longer after each
# refusal in a row, one good read between two not ending the row, and a
# watcher armed again keeping to the pace, after a failed read too, and to the
# refusal; a refused checks read (HTTP 403 with no rate limit, or a pull
# request answering 404) printing a checks-error line on the first read, not
# exiting again once its signature is in wait/checks_seen and not backed off,
# and a new head's refusal exiting again; one refused pull request not holding
# back another's finish; the checks of a run a later run of its workflow and
# event replaced left out, a failed one of the latest run, of another workflow
# or event, or not run again still failed, a later run still going no finish,
# runs that can't be read never a pass, and the runs asked for only when a
# workflow's check looks failed; ten tracked pull requests costing one read of three
# calls each an interval, and more of them a longer interval; check runs over
# several pages read whole, and an empty answer, one shorter than GitHub's own
# count or one that can't be split from its headers a failed read, never a
# pass, that leaves the pace as it was; a repository or number outside its
# pattern refused before any call; a holding added while the watcher runs read
# at the next re-read, and in the next paced read beside one already tracked; a
# kept time that can't be right passed over; a cursor that
# fails its pattern a non-zero exit with no line; a koto failure exit 2;
# --check's four answers from a fixture process listing, counting only this
# user's watchers on this exact session and a watcher's subshell once; a
# hand-over's deadline ending the wait, told again by --check once it has
# passed, and giving way to a takeover that landed or a settle that came
# first; a gh call that never returns cut short in time for the bound and for
# a hand-over's deadline, a read after it still finding the finish, and no
# process of it left; --stop-extra on real processes leaving the newest, and
# re-reading a pid before signalling it. --check's untracked= and refused=
# lines: each form a message can name a pull request in, in its text or its
# pull_request field and on a misbehavior tick too; a name shown whatever
# the messages' order until a holding links it, a list of open pull requests
# read since lacks it, it is set aside for that worker or its repository isn't
# the run's, with a missing, failed, older, unreadable or unknown-shape list or
# set-aside key hiding nothing; three names at most, the open ones first and
# then the last named, and the rest counted; and the word a holding with no
# name to show gets instead.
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
# Where the watcher keeps its last read and refusal between two armings.
export SHIRABE_STATE_DIR="$T/state"
mkdir -p "$WW" "$T/bin" "$T/psbin" "$T/fake"

# koto stand-in: `request watch` served from $WW/rings (a count; the cursor is
# w1:<count>:; each call is a slice, and adds a line with its start time to
# $WW/slices; $WW/ring_at holds the number of a slice that rings),
# $WW/superseded (koto's takeover refusal), $WW/kotofail (any other failure)
# and $WW/badcursor (a cursor outside koto's alphabet); a `context get` of the
# key WW_NOGET names fails; every other call goes to testdata/koto.
cat > "$T/bin/koto" <<'EOF'
#!/usr/bin/env bash
[ "${1:-} ${2:-} ${4:-}" != "context get ${WW_NOGET:-none}" ] || exit 1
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
# gh stand-in: the four REST routes checks-read.sh reads, answered from
# $WW/prs.json (pull requests keyed "owner/name#n": {state, head, runs,
# statuses}); every call's time and route are logged to $WW/gh.calls. A pull
# request the fixture lacks answers HTTP 404. With --include each page comes
# after its status line and headers, as gh prints them, a refusal's too.
# $WW/ghfail answers a rate limit (HTTP 403 naming it, with a body after the
# status), its lines being headers the refusal carries, `+<n>` in one standing
# for the epoch second n from now; $WW/ghfail.msg is its message in place of
# GitHub's, $WW/ghfail.http its status line in place of `403 Forbidden`,
# $WW/ghfail.only the one route it refuses, and $WW/ghfail.turns one
# word per pull request read, `ok` letting that read through; $WW/gh502 a server
# error; $WW/ghrefuse refuses the check-runs route as a token GitHub won't
# let read checks is refused (HTTP 403, no rate limit), the pull request
# route still answering; $WW/runs.body and $WW/status.body are the whole body
# of that route's answer, in place of the fixture's, $WW/runs.only naming the
# one head it is for. $WW/flows.json is the answer on the head's workflow runs,
# which checks-read.sh reads only for a finished head that lists a red GitHub
# Actions check. $WW/flows.502, $WW/flows.quota and $WW/flows.refuse are a
# server error, a used-up quota and a refusal there. $WW/ghslow holds how
# many seconds every call takes.
# $WW/ghhang holds how many calls from here on don't return, each one's process id
# going into $WW/hung; they give up after 50 seconds, so a watcher with no
# deadline of its own fails its case and doesn't stop the suite.
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
[ "${1:-} ${2:-} ${3:-}" = "api --method GET" ] || { echo "gh stub: unexpected: $*" >&2; exit 9; }
shift 3
[ "${1:-}" = --paginate ] && shift
route=$1 include=${2:-}
echo "$(date +%s) $route" >> "$WW/gh.calls"
[ -e "$WW/ghslow" ] && sleep "$(cat "$WW/ghslow")"
hang=$(cat "$WW/ghhang" 2>/dev/null || echo 0)
if [ "$hang" -gt 0 ]; then echo $((hang - 1)) > "$WW/ghhang"; echo $$ >> "$WW/hung"; exec sleep 50; fi
# head_ <status> [<file of header lines>]: a reply's status line and headers.
head_() {
    [ "$include" = --include ] || return 0
    { echo "HTTP/2.0 $1"; echo "Content-Type: application/json"
      [ -z "${2:-}" ] || awk -v now="$(date +%s)" '{ if ($2 ~ /^[+]/) $2 = now + substr($2, 2); print }' "$2"
      echo; } | awk '{ printf "%s\r\n", $0 }'
}
# pages: each line on stdin as one page of the reply.
pages() { while IFS= read -r page; do head_ "200 OK"; printf '%s\n' "$page"; done; }
refuse=0
if [ -e "$WW/ghfail" ]; then
    refuse=1
    [ -e "$WW/ghfail.only" ] && [ "$(cat "$WW/ghfail.only")" != "$route" ] && refuse=0
    if [ -s "$WW/ghfail.turns" ]; then
        case "$route" in
            */pulls/*) [ "$(sed -n 1p "$WW/ghfail.turns")" = ok ] && refuse=0
                       sed 1d "$WW/ghfail.turns" > "$WW/turns.new" && mv "$WW/turns.new" "$WW/ghfail.turns" ;;
            *) refuse=0 ;;
        esac
    fi
fi
if [ "$refuse" = 1 ]; then
    http=$(cat "$WW/ghfail.http" 2>/dev/null || echo "403 Forbidden")
    head_ "$http" "$WW/ghfail"
    echo '{"message":"secret-body-text"}'
    echo "gh: $(cat "$WW/ghfail.msg" 2>/dev/null || echo "API rate limit exceeded for user.") secret-body-text (HTTP ${http%% *})" >&2
    exit 1
fi
[ -e "$WW/gh502" ] && { echo "gh: Bad Gateway secret-body-text (HTTP 502)" >&2; exit 1; }
case "$route" in
    repos/*/pulls/*)
        r=${route#repos/}; r=${r%/pulls/*}; n=${route##*/}
        body=$(jq -ce --arg k "$r#$n" '.[$k] // empty | {state: (if .state == "OPEN" then "open" else "closed" end),
            merged_at: (if .state == "MERGED" then "2026-09-26T10:00:00Z" else null end), head: {sha: .head}}' "$WW/prs.json") \
            || { head_ "404 Not Found"; echo '{"message":"Not Found"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
        printf '%s\n' "$body" | pages ;;
    repos/*/commits/*/check-runs\?*)
        [ -e "$WW/ghrefuse" ] && { echo "gh: Resource not accessible by personal access token secret-body-text (HTTP 403)" >&2; exit 1; }
        r=${route#repos/}; r=${r%/commits/*}; h=${route#*/commits/}; h=${h%%/*}
        [ -e "$WW/runs.body" ] && [ "$(cat "$WW/runs.only" 2>/dev/null || echo "$h")" = "$h" ] \
            && { head_ "200 OK"; cat "$WW/runs.body"; exit 0; }
        # $WW/paged answers one page per check run, as --paginate prints them,
        # each page giving the whole count.
        jq -c --arg r "$r" --arg h "$h" --argjson paged "$([ -e "$WW/paged" ] && echo true || echo false)" '
            [to_entries[] | select((.key | startswith($r + "#")) and .value.head == $h) | .value.runs] | first // []
            | length as $n | if $paged and $n > 0 then .[] | {total_count: $n, check_runs: [.]} else {total_count: length, check_runs: .} end' "$WW/prs.json" | pages ;;
    repos/*/commits/*/status\?*)
        [ -e "$WW/status.body" ] && { head_ "200 OK"; cat "$WW/status.body"; exit 0; }
        r=${route#repos/}; r=${r%/commits/*}; h=${route#*/commits/}; h=${h%%/*}
        jq -c --arg r "$r" --arg h "$h" '[to_entries[] | select((.key | startswith($r + "#")) and .value.head == $h) | .value.statuses] | first // []
            | {sha: $h, total_count: length, statuses: .}' "$WW/prs.json" | pages ;;
    repos/*/actions/runs\?head_sha=*)
        [ -e "$WW/flows.refuse" ] && { echo "gh: Resource not accessible by personal access token secret-body-text (HTTP 403)" >&2; exit 1; }
        [ -e "$WW/flows.quota" ] && { echo "gh: API rate limit exceeded for user. secret-body-text (HTTP 403)" >&2; exit 1; }
        [ -e "$WW/flows.502" ] && { echo "gh: Bad Gateway secret-body-text (HTTP 502)" >&2; exit 1; }
        [ -e "$WW/flows.json" ] || { echo "gh stub: no workflow runs in the fixture: $route" >&2; exit 9; }
        pages < "$WW/flows.json" ;;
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

# A name of its own for each run: the watcher finds a session's watchers with ps
# over the whole machine, so under one name two runs of this suite would stop
# and count each other's. The process id goes in the slug, since the time after
# it is six digits and a process id can have seven.
S=coordinate-roadmap-plugin-system-$$-20260926T080000Z
ME=$(id -u)
OTHER=$((ME + 1))

run_check() { check_run '"completed"' "\"$1\"" "\"$2\""; }
check_run() { printf '{"name":"ci","status":%s,"conclusion":%s,"completed_at":%s}' "$1" "$2" "$3"; }
# act <run> <name> <conclusion|null> <time>: a check run of that workflow run,
# still going when the conclusion is null. flow <id> <workflow> <event>
# <status> <conclusion|null> <created>: a workflow run at the head, and flows
# <flow>...: GitHub's answer listing them.
act() {
    jq -nc --argjson r "$1" --arg n "$2" --arg c "$3" --arg t "$4" '{name: $n, id: ($r * 100 + ($n | length)),
        status: (if $c == "null" then "in_progress" else "completed" end), conclusion: (if $c == "null" then null else $c end),
        completed_at: (if $c == "null" then null else $t end), app: {slug: "github-actions"}, check_suite: {id: (9000 + $r)},
        details_url: "https://github.com/acme/widgets/actions/runs/\($r)/job/1"}'
}
flow() {
    jq -nc --argjson i "$1" --argjson w "$2" --arg e "$3" --arg s "$4" --arg c "$5" --arg t "$6" '{id: $i, workflow_id: $w,
        name: "flow \($w)", event: $e, status: $s, conclusion: (if $c == "null" then null else $c end), created_at: $t,
        check_suite_id: (9000 + $i), html_url: "https://github.com/acme/widgets/actions/runs/\($i)"}'
}
flows() { printf '%s\n' "$@" | jq -sc '{total_count: length, workflow_runs: .}' > "$WW/flows.json"; }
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
    rm -rf "$KOTO_STORE/context/$S" "$KOTO_STORE/sessions/$S" "$WW"/* "$SHIRABE_STATE_DIR"
    db_init
    found_session "$S" "$(roadmap_vars plugin-system)"
    seed_session "$S" "$(record_json roadmap plugin-system | jq -c --argjson h "$1" '.holdings = $h')"
    echo '{}' > "$WW/prs.json"
    echo 0 > "$WW/rings"
}
# watch [args]: run the watcher with one-second slices and reads; OUT, RC and
# EL, the seconds it ran.
watch() {
    local t0=$SECONDS
    OUT=$(WAIT_WATCH_SLICE_SECS=1 WAIT_WATCH_READ_SECS=${READ:-1} bash "$WWS" --session "$S" "$@" 2> "$T/err")
    RC=$?
    EL=$((SECONDS - t0))
}
# shipped_pace [args]: the same with the watcher's own read interval, as shipped.
shipped_pace() {
    OUT=$(env -u WAIT_WATCH_READ_SECS WAIT_WATCH_SLICE_SECS=1 bash "$WWS" --session "$S" "$@" 2> "$T/err")
    RC=$?
}
# slices <n> [args]: watch until a ring on the nth slice, so what is counted is
# rounds and not seconds: at a one-second interval a read is due after every
# slice, however slow the host, which makes n - 1 reads, and at a longer one the
# first read is due after the first slice. The bound only stops a watcher that
# never hears the ring. SHIPPED=1 runs shipped_pace in place of watch.
slices() {
    rm -f "$WW/slices"; echo 0 > "$WW/rings"; echo "$1" > "$WW/ring_at"; shift
    if [ -n "${SHIPPED:-}" ]; then shipped_pace --bound-secs 300 "$@"; else watch --bound-secs 300 "$@"; fi
    rm -f "$WW/ring_at"
}
# kept <json>: what an earlier watcher on the run kept, its times given as
# seconds from now. field <name>: one field of what is kept now.
KEPT="$SHIRABE_STATE_DIR/wait-watch/$S.json"
kept() {
    mkdir -p "$SHIRABE_STATE_DIR/wait-watch"
    jq -nc --argjson k "$1" --argjson now "$(date +%s)" \
        '{read_at: null, good_at: null, refusals: 0, until: null} + $k
         | (.read_at, .good_at, .until) |= (if . then . + $now else . end)' > "$KEPT"
}
field() { jq -r ".$1 // 0" "$KEPT" 2> /dev/null || echo 0; }
calls() { if [ -f "$WW/gh.calls" ]; then grep -c . "$WW/gh.calls"; else echo 0; fi; }
# ring_after <n>: ring a second after GitHub's nth call, so the watcher has made
# its read and is waiting for the next; $WW/rung is when. Run in the background.
ring_after() {
    local i=0
    while [ "$(calls)" -lt "$1" ] && [ "$i" -lt 1200 ]; do sleep 0.1; i=$((i + 1)); done
    sleep 1
    date +%s > "$WW/rung"; echo 1 > "$WW/rings"
}
# after_calls <n> [args]: watch, from an empty call log, until that ring.
after_calls() {
    rm -f "$WW/gh.calls"; echo 0 > "$WW/rings"
    ring_after "$1" & shift
    watch --bound-secs 300 "$@"
    wait
}
# gaps: the seconds between one read of a pull request and the next, in a line.
gaps() { awk '/\/pulls\// { if (n++) printf "%s%d", (n > 2 ? " " : ""), $1 - a; a = $1 }' "$WW/gh.calls"; }
# watching: return once the watcher armed on a fresh fixture is in its first
# slice, its start and its first look at the record behind it.
watching() { local i=0; while [ ! -s "$WW/slices" ] && [ "$i" -lt 1200 ]; do sleep 0.1; i=$((i + 1)); done; }
# heard: seconds from that ring to now.
heard() { echo $(($(date +%s) - $(cat "$WW/rung" 2> /dev/null || echo 0))); }
# slow_reads: under WW_SLOW_READ=<seconds>, every gh call from here to the next
# `fresh` takes that long, as on a loaded host. The two sections on a failed and
# a refused read call it, so their checks can be run against slow reads.
slow_reads() { [ -z "${WW_SLOW_READ:-}" ] || echo "$WW_SLOW_READ" > "$WW/ghslow"; }
ONE=$(jq -nc --argjson a "$(holding alpha)" '[$a]')
RUNNING=$(check_run '"in_progress"' null null)

echo "== a ring =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
slices 3
eq "a ring exits 0 with cause=ring and the cursor of the slice that heard it; a check still running is no finish" \
    "0 cause=ring cursor=w1:1: 6" "$RC $OUT $(calls)"

echo "== --since =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
echo 1 > "$WW/rings"
watch --since w1:0: --bound-secs 20
eq "a ring after the cursor passed in, before arming, exits at once" "0 cause=ring cursor=w1:1:" "$RC $OUT"
eq "  ... on the first slice, before any read" "1 0" "$(grep -c . "$WW/slices") $(calls)"
watch --since w1:1: --bound-secs 10
eq "a cursor that already covers the ring doesn't wake; the bound line carries the cursor" "0 cause=bound cursor=w1:1:" "$RC $OUT"

echo "== the bound =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
watch --bound-secs 10
eq "nothing before the bound exits 0 with cause=bound" "0 cause=bound cursor=w1:0:" "$RC $OUT"

echo "== a takeover =="
fresh "$ONE"; touch "$WW/superseded"
watch --since w1:4: --bound-secs 20
eq "koto's session_superseded refusal is cause=superseded with the cursor held" "0 cause=superseded cursor=w1:4:" "$RC $OUT"
fresh "$ONE"; touch "$WW/kotofail"
watch --bound-secs 20
eq "any other koto failure exits 2 with no line" "2 " "$RC $OUT"
grep -q 'koto request watch failed' "$T/err" && ok "  ... and says why on stderr" || bad "  ... and says why on stderr" "$(cat "$T/err")"
fresh "$ONE"; touch "$WW/badcursor"
watch --bound-secs 20
eq "a cursor outside its pattern exits 3 and prints no line" "3 " "$RC $OUT"

echo "== a checks finish =="
fresh "$ONE"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$(run_check skipped 2026-09-26T09:01:00Z)"
watch --bound-secs 20
eq "a passing finish prints unit, pr, head and result" \
    "0 cause=checks unit=alpha pr=https://github.com/acme/widgets/pull/12 head=$SHA_HEAD result=passed cursor=w1:0:" "$RC $OUT"
fresh "$ONE"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$(run_check failure 2026-09-26T09:01:00Z)"
watch --bound-secs 20
eq "a failing finish is result=failed" \
    "0 cause=checks unit=alpha pr=https://github.com/acme/widgets/pull/12 head=$SHA_HEAD result=failed cursor=w1:0:" "$RC $OUT"
fresh "$ONE"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" \
    "$(status_ctx error 2026-09-26T09:02:00Z)"
watch --bound-secs 20
eq "a status in error is a failed finish" "0 failed" "$RC $(printf '%s' "$OUT" | sed -n 's/.*result=\([a-z]*\).*/\1/p')"

echo "== wait/checks_seen =="
fresh "$ONE"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$(run_check success 2026-09-26T09:05:00Z)"
printf 'acme/widgets#12 %s passed 2026-09-26T09:05:00Z\n' "$SHA_HEAD" | koto context add "$S" wait/checks_seen
slices 3
eq "a signature already in wait/checks_seen doesn't exit" "0 cause=ring cursor=w1:1: 6" "$RC $OUT $(calls)"
printf 'acme/widgets#12 %s passed 2026-09-26T09:05:00Z given-up\n' "$SHA_HEAD" | koto context add "$S" wait/checks_seen
slices 3
eq "  ... nor one with words after it" "0 cause=ring cursor=w1:1: 12" "$RC $OUT $(calls)"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$(run_check success 2026-09-26T09:40:00Z)"
watch --bound-secs 20
eq "a re-run on the same head completes later, so it exits" "0 cause=checks $SHA_HEAD" "$RC $(printf '%s' "$OUT" | sed -n 's/^\(cause=checks\).*head=\([0-9a-f]*\).*/\1 \2/p')"
pr "acme/widgets#12" OPEN "$SHA_OTHER" "$(run_check success 2026-09-26T09:05:00Z)"
watch --bound-secs 20
eq "a new head is a new signature" "0 $SHA_OTHER" "$RC $(printf '%s' "$OUT" | sed -n 's/.*head=\([0-9a-f]*\).*/\1/p')"

echo "== merged and closed pull requests =="
for st in MERGED CLOSED; do
    fresh "$ONE"; pr "acme/widgets#12" "$st" "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
    slices 3
    eq "a $st pull request is skipped" "0 cause=ring cursor=w1:1: 2" "$RC $OUT $(calls)"
done

echo "== a GitHub failure =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
slow_reads
touch "$WW/ghfail"
# When a read is due is checked in ways a slow host can't upset. Each failed
# read is one call, so the seconds between two calls are the wait between two
# reads and whatever the first one took: a slow host only makes them longer.
# How many reads fit is counted over the watcher's slices, up to the one that
# rings, never over seconds. On a fast host the reads come after slices 1, 3, 7
# and 15, so sixteen whole slices hold four; a slower one fits more in, never
# fewer. A watcher keeps its wait for the next one, so each part starts with
# nothing kept.
slices 17
UNCAPPED=$(gaps)
awk -v g="$UNCAPPED" 'BEGIN { n = split(g, a, " "); exit !(n >= 3 && a[1] >= 2 && a[2] >= 4 && a[3] >= 8) }' \
    && ok "the read interval doubles after each failure (gaps of $UNCAPPED)" || bad "the read interval doubles after each failure" "gaps of $UNCAPPED"
eq "  ... with no line of its own" "0 cause=ring cursor=w1:1:" "$RC $OUT"
grep -q 'gh-exit-1,http-403' "$T/err" && ! grep -q 'secret-body-text' "$T/err" && ok "  ... gh's stderr is reduced to its exit status and HTTP status" \
    || bad "  ... gh's stderr is reduced to its exit status and HTTP status" "$(cat "$T/err")"
rm -f "$WW/gh.calls"; kept '{"refusals": 1, "until": 900}'; echo 0 > "$WW/rings"
watch --bound-secs 10
eq "a rate limit that lasts to the bound ends with cause=bound" "0 cause=bound cursor=w1:0: 0" "$RC $OUT $(calls)"
rm -rf "$WW/ghfail" "$WW/gh.calls" "$SHIRABE_STATE_DIR"
touch "$WW/gh502"
# The ceiling holds for a server error only: a rate limit waits for the time
# GitHub names. At two seconds a read is due at most two slices after the last,
# since a slice ends only once the clock's second has changed: at least six
# reads in twelve slices, however slow the host. With no ceiling a fast host
# makes three.
WAIT_WATCH_READ_MAX_SECS=2 slices 13
CAPPED=$(calls)
[ "$RC $OUT" = "0 cause=ring cursor=w1:1:" ] && [ "$CAPPED" -ge 6 ] \
    && ok "  ... up to its ceiling for a server error ($CAPPED reads in twelve slices at a 2s ceiling)" \
    || bad "  ... up to its ceiling for a server error" "$RC $OUT, $CAPPED reads in twelve slices, wanted at least 6"
rm -rf "$WW/gh.calls" "$SHIRABE_STATE_DIR"
slices 17
G502=$(gaps)
[ "$RC $OUT" = "0 cause=ring cursor=w1:1:" ] && awk -v g="$G502" 'BEGIN { n = split(g, a, " "); exit !(n >= 3 && a[1] >= 2 && a[2] >= 4 && a[3] >= 8) }' \
    && ok "a server error backs off the same way, never a line (gaps of $G502)" \
    || bad "a server error backs off the same way, never a line" "$RC $OUT, gaps of $G502"
rm -f "$WW/gh502" "$WW/ghslow"; echo 0 > "$WW/rings"
watch --bound-secs 20
eq "after the failure clears, the finish is read" "0 cause=checks" "$RC ${OUT%% *}"

echo "== the default pace =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
( watching; ring_after 0 ) &
OUT=$(env -u WAIT_WATCH_READ_SECS -u WAIT_WATCH_SLICE_SECS bash "$WWS" --session "$S" --bound-secs 40 2> "$T/err"); RC=$?
HEARD=$(heard); wait
eq "a worker's result before the first read wakes the coordinator, every setting at its default" "0 cause=ring cursor=w1:1:" "$RC $OUT"
[ "$HEARD" -le 15 ] && ok "  ... inside the slice, not at its end (${HEARD}s after the ring)" || bad "  ... inside the slice, not at its end" "${HEARD}s after the ring"
# The next two ring once the read is made, five and fifteen minutes before the
# next: a watcher that slept until then would end at the bound.
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
ring_after 3 &
shipped_pace --bound-secs 90
HEARD=$(heard); wait
eq "a worker's result wakes the coordinator while the checks wait for their next read" "0 cause=ring cursor=w1:1: 3" "$RC $OUT $(calls)"
[ "$HEARD" -le 15 ] && ok "  ... at once, five minutes before that read (${HEARD}s after the ring)" || bad "  ... at once, five minutes before that read" "${HEARD}s after the ring"
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
echo "Retry-After: 900" > "$WW/ghfail"
ring_after 1 &
shipped_pace --bound-secs 90
HEARD=$(heard); wait
eq "  ... and while a used-up quota is waited out" "0 cause=ring cursor=w1:1: 1 1" "$RC $OUT $(calls) $(field refusals)"
[ "$HEARD" -le 15 ] && ok "  ... at once too (${HEARD}s after the ring)" || bad "  ... at once too" "${HEARD}s after the ring"
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
kept '{"read_at": -280}'
SHIPPED=1 slices 3
eq "280 seconds after the last read the default pace reads nothing (it used to read every 60 seconds by default)" 0 "$(calls)"
kept '{"read_at": -298}'
SHIPPED=1 slices 4
eq "  ... and at five minutes it reads once" 3 "$(calls)"
[ "$(field read_at)" -ge $(($(date +%s) - 60)) ] && ok "  ... and keeps the time of that read" || bad "  ... and keeps the time of that read" "$(cat "$KEPT" 2>&1)"
rm -f "$WW/gh.calls"; kept '{"read_at": -100}'
READ=60 slices 3
eq "WAIT_WATCH_READ_SECS sets another pace: 60 reads after 100 seconds" 3 "$(calls)"
rm -f "$WW/gh.calls"; kept '{"read_at": -100}'
SHIPPED=1 slices 3 --read-secs 60
eq "  ... and so does --read-secs" 3 "$(calls)"

echo "== a watcher armed again keeps the pace =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
READ=60 slices 3
FIRST=$(calls)
READ=60 slices 3
eq "two watchers armed one after the other inside an interval make one read, the first one's" "3 3" "$FIRST $(calls)"
mkdir -p "$SHIRABE_STATE_DIR/wait-watch"; printf 'not json' > "$KEPT"
READ=60 slices 3
eq "  ... and a kept file that can't be read is passed over, with a fresh read" "0 cause=ring cursor=w1:1: 6" "$RC $OUT $(calls)"
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
READ=60 watch --bound-secs 20
pr "acme/widgets#12" OPEN "$SHA_OTHER" "$(run_check success 2026-09-26T09:00:00Z)"
READ=60 watch --bound-secs 20
eq "a finish told doesn't hold back the next watcher's read" "0 cause=checks $SHA_OTHER" \
    "$RC $(printf '%s' "$OUT" | sed -n 's/^\(cause=checks\).*head=\([0-9a-f]*\).*/\1 \2/p')"
[ "$(field good_at)" -gt 0 ] && [ "$(field read_at)" = 0 ] && ok "  ... and leaves the time of its good read, not one the pace goes by" \
    || bad "  ... and leaves the time of its good read, not one the pace goes by" "$(cat "$KEPT" 2>&1)"
# A time that can't be right is passed over: a last read still to come, and a
# wait longer than any refusal is believed for.
for K in '{"read_at": 4000}' '{"until": 9000, "refusals": 1}'; do
    fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"; kept "$K"
    READ=60 slices 3
    eq "a kept time that can't be right ($K) doesn't hold back the read" "0 cause=ring cursor=w1:1: 3" "$RC $OUT $(calls)"
done
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
touch "$WW/gh502"
READ=60 slices 3
FIRST=$(calls)
rm -f "$WW/gh502"
READ=60 slices 3
eq "a read a server error failed keeps the next watcher to the pace too" "1 1" "$FIRST $(calls)"
eq "  ... though it was no good read" 0 "$(field good_at)"

echo "== a used-up quota =="
# The refusal names a time: nothing is read before it, whoever is armed.
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
echo "Retry-After: 20" > "$WW/ghfail"
slices 3
eq "a refusal that names a time is no line and no result, and nothing is read before that time" "0 cause=ring cursor=w1:1: 1" "$RC $OUT $(calls)"
grep -q 'quota used up' "$T/err" && grep -q 'no good read yet' "$T/err" && ok "  ... it says so on stderr" || bad "  ... it says so on stderr" "$(cat "$T/err")"
rm -f "$WW/ghfail"
watch --bound-secs 90
eq "  ... a watcher armed again waits for it too, then reads the finish" "0 cause=checks" "$RC ${OUT%% *}"
GAP=$(awk 'NR == 1 { a = $1 } NR == 2 { print $1 - a }' "$WW/gh.calls")
[ "${GAP:-0}" -ge 20 ] && ok "  ... the next call ${GAP}s after the refused one, which asked for 20" || bad "  ... the next call no sooner than the refusal asked" "${GAP:-none}s"
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
printf 'X-Ratelimit-Remaining: 0\nX-Ratelimit-Reset: +2000\n' > "$WW/ghfail"
echo "Forbidden" > "$WW/ghfail.msg"
kept '{"read_at": -300, "good_at": -600}'
GOOD=$(jq -r '.good_at | todate' "$KEPT")
slices 3
eq "none remaining and a reset time is a used-up quota whatever the message says, never a checks-error" "0 cause=ring cursor=w1:1: 1" "$RC $OUT $(calls)"
LEFT=$(($(field until) - $(date +%s)))
[ "$LEFT" -ge 1985 ] && [ "$LEFT" -le 2000 ] && ok "  ... waited out until that time (${LEFT}s left)" || bad "  ... waited out until that time" "${LEFT}s left"
grep -q "the last good read was at $GOOD" "$T/err" && ok "  ... and stderr says when the last good read was, by the clock" || bad "  ... and stderr says when the last good read was, by the clock" "$(cat "$T/err")"
# One sign of a used-up quota at a time: Retry-After alone, then HTTP 429 alone.
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
echo "Retry-After: 900" > "$WW/ghfail"; echo "Forbidden" > "$WW/ghfail.msg"
slices 3
LEFT=$(($(field until) - $(date +%s)))
eq "a 403 whose only sign is Retry-After is a used-up quota" "0 cause=ring cursor=w1:1: 1 1" "$RC $OUT $(calls) $(field refusals)"
[ "$LEFT" -ge 880 ] && [ "$LEFT" -le 900 ] && ok "  ... waited out for as long as it says (${LEFT}s left)" || bad "  ... waited out for as long as it says" "${LEFT}s left"
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
: > "$WW/ghfail"; echo "429 Too Many Requests" > "$WW/ghfail.http"; echo "Too many" > "$WW/ghfail.msg"
READ=60 slices 3
eq "HTTP 429 is one with no other sign" "0 cause=ring cursor=w1:1: 1 1" "$RC $OUT $(calls) $(field refusals)"
grep -q 'quota used up (gh-exit-1,http-429)' "$T/err" && ok "  ... and stderr names its status" || bad "  ... and stderr names its status" "$(cat "$T/err")"
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
printf 'X-Ratelimit-Remaining: 0\nX-Ratelimit-Reset: +-50\n' > "$WW/ghfail"
READ=60 slices 3
LEFT=$(($(field until) - $(date +%s)))
[ "$(calls)" = 1 ] && [ "$LEFT" -ge 30 ] && [ "$LEFT" -le 60 ] && ok "a named time already past still waits an interval (${LEFT}s left)" \
    || bad "a named time already past still waits an interval" "$(calls) calls, ${LEFT}s left"
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
echo "Retry-After: 90000" > "$WW/ghfail"
READ=60 slices 3
LEFT=$(($(field until) - $(date +%s)))
[ "$(calls)" = 1 ] && [ "$LEFT" -ge 7185 ] && [ "$LEFT" -le 7200 ] && ok "a named time a day off is believed for two hours (${LEFT}s left)" \
    || bad "a named time a day off is believed for two hours" "$(calls) calls, ${LEFT}s left"
# The refusal names none: each in a row waits longer, and one good read
# between two of them doesn't start the row again.
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
: > "$WW/ghfail"; printf 'no\nno\nok\nno\n' > "$WW/ghfail.turns"
# Six calls: one for each refusal, three for the good read.
after_calls 6
eq "refusals that name no time are counted in a row, past one good read" "0 cause=ring cursor=w1:1: 3" "$RC $OUT $(field refusals)"
GAPS=$(gaps)
awk -v g="$GAPS" 'BEGIN { n = split(g, a, " "); exit !(n == 3 && a[1] >= 2 && a[2] >= 4 && a[3] < a[2]) }' \
    && ok "  ... each wait longer than the last, and the good read back at the pace (gaps of $GAPS)" || bad "  ... each wait longer than the last" "$GAPS"
THIRD=$(($(field until) - $(tail -n 1 "$WW/gh.calls" | cut -d' ' -f1)))
[ "$THIRD" -ge 8 ] && [ "$THIRD" -lt 16 ] && ok "  ... the third longer again (${THIRD}s)" || bad "  ... the third longer again" "${THIRD}s"
kept '{"read_at": -4000, "refusals": 5, "until": -3000}'
rm -f "$WW/ghfail.turns" "$WW/gh.calls"
READ=60 slices 3
eq "a row that ended half an hour ago is over: the next refusal is the first" "1 1" "$(calls) $(field refusals)"
kept '{"refusals": 9, "until": -10}'
READ=60 slices 3
LEFT=$(($(field until) - $(date +%s)))
[ "$(field refusals)" = 10 ] && [ "$LEFT" -ge 1785 ] && [ "$LEFT" -le 1800 ] && ok "a long row waits at most half an hour (${LEFT}s left)" \
    || bad "a long row waits at most half an hour" "$(field refusals) refusals, ${LEFT}s left"

echo "== a refused checks read =="
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
slow_reads
touch "$WW/ghrefuse" "$WW/flows.refuse"
watch --bound-secs 60
eq "checks GitHub refuses (HTTP 403, no rate limit) are a checks-error line, never silence" \
    "0 cause=checks-error unit=alpha pr=https://github.com/acme/widgets/pull/12 head=$SHA_HEAD detail=gh-exit-1,http-403 cursor=w1:0:" "$RC $OUT"
# One slice, then one read of three calls: the pull request and the refused check runs and workflow runs.
eq "  ... on the first read, with no backoff" "1 slice, 3 calls" "$(grep -c . "$WW/slices") slice, $(calls) calls"
! grep -q 'secret-body-text' "$T/err" && ok "  ... with none of gh's message" || bad "  ... with none of gh's message" "$(cat "$T/err")"
printf 'acme/widgets#12 %s error refused\n' "$SHA_HEAD" | koto context add "$S" wait/checks_seen
rm -f "$WW/gh.calls"
slices 6
eq "a refusal already in wait/checks_seen doesn't exit" "0 cause=ring cursor=w1:1:" "$RC $OUT"
# Three calls a read, and a read after each of the five slices before the ring,
# as at the base interval below. A backed-off read leaves slices without one.
eq "  ... and isn't backed off" "15 calls in five slices" "$(calls) calls in five slices"
[ "$(field read_at)" -gt 0 ] && [ "$(field good_at)" = 0 ] && ok "  ... and a read that met nothing else is no good read, though the pace goes by it" \
    || bad "  ... and a read that met nothing else is no good read, though the pace goes by it" "$(cat "$KEPT" 2>&1)"
rm -f "$WW/ghslow"
pr "acme/widgets#12" OPEN "$SHA_OTHER" "$(run_check success 2026-09-26T09:00:00Z)"
watch --bound-secs 20
eq "  ... a new head's refusal is a new one" "0 cause=checks-error $SHA_OTHER" \
    "$RC $(printf '%s' "$OUT" | sed -n 's/^\(cause=checks-error\).*head=\([0-9a-f]*\).*/\1 \2/p')"
rm -f "$WW/ghrefuse" "$WW/flows.refuse"
fresh "$ONE"
watch --bound-secs 20
eq "a pull request GitHub answers 404 is a checks-error with no head" \
    "0 cause=checks-error unit=alpha pr=https://github.com/acme/widgets/pull/12 head=none detail=gh-exit-1,http-404 cursor=w1:0:" "$RC $OUT"
[ ! -e "$KEPT" ] && ok "  ... which leaves no time, for there was no good read" || bad "  ... which leaves no time, for there was no good read" "$(cat "$KEPT")"

echo "== a run a later run replaced =="
# head_reads <what> <passed|failed|none> <calls>: what one read of the head
# finds (none: no finish, so the ring on the second slice ends the watch) and
# how many GitHub calls it took.
head_reads() {
    slices 2
    case "$OUT" in
        cause=checks\ *) GOT=${OUT##* result=}; GOT=${GOT%% *} ;;
        cause=ring\ *) GOT=none ;;
        *) GOT=$OUT ;;
    esac
    eq "$1" "0 $2 $3" "$RC $GOT $(calls)"
}
PRW="acme/widgets#12"
T1=2026-09-26T09:00:00Z T2=2026-09-26T09:05:00Z T3=2026-09-26T09:10:00Z
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build cancelled $T1)" "$(act 101 summary failure $T1)" \
    "$(act 102 build success $T2)" "$(act 102 summary success $T2)"
flows "$(flow 101 7 pull_request completed cancelled $T1)" "$(flow 102 7 pull_request completed success $T2)"
head_reads "a cancelled run's checks, a failed summary job among them, drop out once a later run passed" passed 4
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build failure $T1)" "$(act 102 build success $T2)"
flows "$(flow 101 7 pull_request completed failure $T1)" "$(flow 102 7 pull_request completed success $T2)"
head_reads "a failed check that a later run ran again and passed drops out" passed 4
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build success $T1)" "$(act 102 build failure $T2)"
flows "$(flow 101 7 pull_request completed success $T1)" "$(flow 102 7 pull_request completed failure $T2)"
head_reads "a failure in the latest run is failed" failed 4
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build cancelled $T1)"
flows "$(flow 101 7 pull_request completed cancelled $T1)"
head_reads "a cancelled run nothing replaced is failed" failed 4
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build failure $T1)" "$(act 102 build success $T2)"
flows "$(flow 101 7 pull_request completed failure $T1)" "$(flow 102 8 pull_request completed success $T2)"
head_reads "a check of the same name in another workflow doesn't clear a failure" failed 4
flows "$(flow 101 7 pull_request completed failure $T1)" "$(flow 102 7 push completed success $T2)"
rm -f "$WW/gh.calls"
head_reads "  ... nor one in the same workflow under another event" failed 4
for C in failure timed_out; do
    fresh "$ONE"
    pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build $C $T1)" "$(act 102 build cancelled $T2)"
    flows "$(flow 101 7 pull_request completed failure $T1)" "$(flow 102 7 pull_request completed cancelled $T2)"
    head_reads "a check that ended $C isn't cleared by a later run that was cancelled" failed 4
    fresh "$ONE"
    pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build $C $T1)" "$(act 102 build skipped $T2)" "$(act 102 lint success $T2)"
    flows "$(flow 101 7 pull_request completed failure $T1)" "$(flow 102 7 pull_request completed success $T2)"
    head_reads "  ... nor by one that skipped it" failed 4
done
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build failure $T1)" "$(act 102 build cancelled $T2)" "$(act 103 build skipped $T3)" "$(act 103 lint success $T3)"
flows "$(flow 101 7 pull_request completed failure $T1)" "$(flow 102 7 pull_request completed cancelled $T2)" "$(flow 103 7 pull_request completed success $T3)"
head_reads "a failure isn't cleared by a cancelled run and a later one that skipped the job" failed 4
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build failure $T1)" "$(act 102 build cancelled $T2)" "$(act 103 build success $T3)"
flows "$(flow 101 7 pull_request completed failure $T1)" "$(flow 102 7 pull_request completed cancelled $T2)" "$(flow 103 7 pull_request completed success $T3)"
head_reads "  ... and is by a pass after the cancelled run" passed 4
for C in failure timed_out; do
    fresh "$ONE"
    pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build failure $T1)" "$(act 102 build $C $T2)" "$(act 103 build skipped $T3)" "$(act 103 lint success $T3)"
    flows "$(flow 101 7 pull_request completed failure $T1)" "$(flow 102 7 pull_request completed cancelled $T2)" "$(flow 103 7 pull_request completed success $T3)"
    head_reads "a failure isn't cleared by a job that ended $C in a cancelled run and was then skipped" failed 4
done
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build cancelled $T1)" "$(act 102 build success $T2)" \
    "$(act 101 report failure $T1 | jq -c '.details_url = "https://github.com/acme/widgets/runs/9"')"
flows "$(flow 101 7 pull_request completed cancelled $T1)" "$(flow 102 7 pull_request completed success $T2)"
head_reads "a failed check that is no job of the replaced run stays" failed 4
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build cancelled $T1)" "$(act 102 build success $T2)"
flows "$(flow 101 7 pull_request completed cancelled $T1)" "$(flow 102 7 pull_request completed success $T2)" "$(flow 103 8 pull_request completed startup_failure $T2)"
head_reads "a red run that lists no check is failed" failed 4
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build cancelled $T1)" "$(act 102 build success $T2)"
flows "$(flow 101 7 pull_request completed cancelled $T1)" "$(flow 102 7 pull_request completed success $T2)" "$(flow 103 8 pull_request queued null $T2)"
head_reads "another workflow's run still going leaves the head unfinished" none 4
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build cancelled $T1)"
flows "$(flow 101 7 pull_request completed cancelled $T1)" "$(flow 102 7 pull_request queued null $T2)"
head_reads "a later run that has listed no check yet leaves the head unfinished" none 4
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build failure $T1)" "$(act 102 build null $T2)"
rm -f "$WW/gh.calls"
head_reads "  ... and one whose check is still going does too, with no read of the runs" none 3
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build failure $T1)" "$(act 102 build success $T2)"
flows "$(flow 101 7 pull_request completed failure $T1)" "$(flow 102 7 pull_request completed success $T2)"
touch "$WW/flows.502"
head_reads "workflow runs that can't be read (HTTP 502) are no finish" none 4
rm -f "$WW/flows.502" "$WW/gh.calls"; touch "$WW/flows.quota"
head_reads "  ... nor is a used-up quota there" none 4
# The quota's wait is kept for the next watcher, which would read nothing yet.
rm -f "$WW/flows.quota" "$WW/gh.calls" "$KEPT"; touch "$WW/flows.refuse"
head_reads "  ... and runs GitHub refuses the token leave the head failed" failed 4
rm -f "$WW/flows.refuse" "$WW/gh.calls"
jq -c '.total_count = 3' "$WW/flows.json" > "$WW/flows.new" && mv "$WW/flows.new" "$WW/flows.json"
head_reads "  ... and a list shorter than GitHub's own count is no finish" none 4
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build failure $T1)" "$(act 102 build success $T2)"
flows "$(flow 101 7 pull_request completed failure $T1 | jq -c 'del(.workflow_id)')" "$(flow 102 7 pull_request completed success $T2)"
head_reads "  ... nor is a run listed without its workflow" none 4
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build cancelled $T1 | jq -c 'del(.id)')" "$(act 102 build failure $T2 | jq -c 'del(.id)')"
flows "$(flow 101 7 pull_request completed cancelled $T1)" "$(flow 102 7 pull_request completed failure $T2)"
head_reads "  ... and checks listed without their ids are no finish, never a pass" none 4
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build success $T1)" "$(act 102 build success $T2)"
head_reads "a green head is read in three calls, its runs not asked for" passed 3
fresh "$ONE"
pr "$PRW" OPEN "$SHA_HEAD" "$(act 101 build success $T1)" "$(status_ctx failure $T2)"
head_reads "  ... and so is one whose only failure is no workflow's" failed 3

echo "== a pull request GitHub can't read beside another's finish =="
TWO=$(jq -nc --argjson a "$(holding alpha '{"unit": "Feature 1", "pull_request": "[#11](https://github.com/acme/widgets/pull/11)"}')" \
    --argjson b "$(holding beta)" '[$a, $b]')
fresh "$TWO"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
watch --bound-secs 20
eq "one refused pull request doesn't hold back the other's finish" \
    "0 cause=checks unit=beta" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
eq "  ... read on the first round, not after a backoff (four calls)" 4 "$(wc -l < "$WW/gh.calls" | tr -d ' ')"
printf 'acme/widgets#12 %s passed 2026-09-26T09:00:00Z\n' "$SHA_HEAD" | koto context add "$S" wait/checks_seen
watch --bound-secs 20
eq "  ... and once that finish is taken in, the refusal is the line" "0 cause=checks-error unit=alpha head=none" \
    "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2) $(printf '%s' "$OUT" | cut -d' ' -f4)"
echo "Retry-After: 900" > "$WW/ghfail"; echo "repos/acme/widgets/pulls/12" > "$WW/ghfail.only"
watch --bound-secs 20
eq "  ... a used-up quota met after a refusal is kept, though the line is the refusal's" "0 cause=checks-error unit=alpha 1" \
    "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2) $(field refusals)"
fresh "$TWO"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
watch --bound-secs 20
eq "  ... and the refusal's line leaves the time of the other's good read, not one the pace goes by" \
    "0 cause=checks-error unit=alpha good 0" \
    "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2) $([ "$(field good_at)" -gt 0 ] && echo good) $(field read_at)"
fresh "$TWO"
pr "acme/widgets#11" OPEN "$SHA_HEAD" "$RUNNING"
pr "acme/widgets#12" OPEN "$SHA_OTHER" "$RUNNING"
echo "Retry-After: 900" > "$WW/ghfail"; echo "repos/acme/widgets/pulls/12" > "$WW/ghfail.only"
READ=60 slices 3
[ "$(field refusals)" = 1 ] && [ "$(field good_at)" -gt 0 ] && ok "  ... and one read before a used-up quota was met makes it a good read" \
    || bad "  ... and one read before a used-up quota was met makes it a good read" "$(cat "$KEPT" 2>&1)"
fresh "$TWO"
pr "acme/widgets#11" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
pr "acme/widgets#12" OPEN "$SHA_OTHER" "$(run_check success 2026-09-26T09:00:00Z)"
echo '{"total_count":3,"check_runs":[]}' > "$WW/runs.body"; echo "$SHA_HEAD" > "$WW/runs.only"
READ=60 watch --bound-secs 20
eq "a pull request whose answer is cut short doesn't hold back the other's finish either" \
    "0 cause=checks unit=beta" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"

echo "== ten pull requests, one read =="
TEN=$(for i in 0 1 2 3 4 5 6 7 8 9; do holding "w$i" "{\"unit\": \"Feature 1$i\", \"pull_request\": \"[#2$i](https://github.com/acme/widgets/pull/2$i)\"}"; done | jq -sc .)
fresh "$TEN"
for i in 0 1 2 3 4 5 6 7 8 9; do pr "acme/widgets#2$i" OPEN "$SHA_HEAD" "$RUNNING"; done
READ=60 slices 3
eq "ten tracked pull requests make one read of three calls each, and no line" "0 cause=ring 30" \
    "$RC ${OUT% cursor=*} $(wc -l < "$WW/gh.calls" | tr -d ' ')"
eq "  ... each pull request read on its own route" "10" "$(grep -c ' repos/acme/widgets/pulls/2[0-9]$' "$WW/gh.calls")"
eq "  ... and each head's check runs and status, every page" "10 10" \
    "$(grep -c "/commits/$SHA_HEAD/check-runs?per_page=100\$" "$WW/gh.calls") $(grep -c "/commits/$SHA_HEAD/status?per_page=100\$" "$WW/gh.calls")"

echo "== ten pull requests, paced to the request budget =="
# Three requests a pull request, a base interval per two of them at a base of
# a minute or less: ten tracked read every five base intervals. What's judged
# is the wait from the first read's last call to the second's first, which is
# the pace alone, however long a read of ten takes.
fresh "$TEN"
for i in 0 1 2 3 4 5 6 7 8 9; do pr "acme/widgets#2$i" OPEN "$SHA_HEAD" "$RUNNING"; done
after_calls 60
GAP=$(awk 'NR == 30 { a = $1 } NR == 31 { print $1 - a }' "$WW/gh.calls")
[ "$RC" = 0 ] && [ "${GAP:-0}" -ge 5 ] && ok "  ... at least five one-second intervals between two reads (${GAP}s)" \
    || bad "  ... at least five one-second intervals between two reads" "rc $RC, $(calls) calls, ${GAP:-no}s"
# Two tracked keep the one-second base, counted in slices and not in seconds.
# The stand-in's one-second slice ends only once the clock's second has
# changed, so a ring on the sixth slice comes after five six-call reads (30
# calls: three requests a pull request). Reading Holdings again before each
# read adds none. A longer interval passes slices by with no read, and makes
# fewer.
fresh "$TWO"
pr "acme/widgets#11" OPEN "$SHA_HEAD" "$RUNNING"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
slices 6
eq "  ... while two pull requests keep the base interval: a read after each of five slices" \
    "0 cause=ring cursor=w1:1: 30 calls" "$RC $OUT $(wc -l < "$WW/gh.calls" | tr -d ' ') calls"

# due <read secs> <seconds since the last read> <holdings>: the calls a
# watcher makes in its first two rounds; the holdings' pull requests all run.
due() {
    local i
    fresh "$3"
    for i in $(jq -r '.[].pull_request' <<< "$3" | sed -n 's/.*pull\/\([0-9]*\)).*/\1/p'); do pr "acme/widgets#$i" OPEN "$SHA_HEAD" "$RUNNING"; done
    kept "{\"read_at\": -$2}"
    echo 3 > "$WW/ring_at"
    if [ "$1" = default ]; then shipped_pace --bound-secs 300; else READ=$1 watch --bound-secs 300; fi
    calls
}
ELEVEN=$(jq -c --argjson h "$(holding w10 '{"unit": "Feature 20", "pull_request": "[#30](https://github.com/acme/widgets/pull/30)"}')" '. + [$h]' <<< "$TEN")
THREE=$(jq -c '.[0:3]' <<< "$TEN")
eq "ten pull requests read every five minutes at the default, 360 requests an hour" "0 30" "$(due default 280 "$TEN") $(due default 300 "$TEN")"
eq "  ... and eleven every ten" "0 33" "$(due default 580 "$ELEVEN") $(due default 600 "$ELEVEN")"
eq "set to 60, two are read every minute and three every two, as before" "6 0 9" \
    "$(due 60 60 "$TWO") $(due 60 100 "$THREE") $(due 60 120 "$THREE")"

echo "== check runs over several pages =="
fresh "$ONE"; touch "$WW/paged"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$RUNNING"
slices 3
eq "a check still running on a later page keeps the head open" "0 cause=ring cursor=w1:1: 6" "$RC $OUT $(calls)"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$(run_check failure 2026-09-26T09:03:00Z)"
watch --bound-secs 20
eq "  ... and a failure on a later page is a failed finish" "0 failed" "$RC $(printf '%s' "$OUT" | sed -n 's/.*result=\([a-z]*\).*/\1/p')"

echo "== an answer cut short =="
# short <what> <route> <body>: beside a green check run and a green status, that
# route's answer replaced by a cut-short one is a failed read, never a pass.
short() {
    fresh "$ONE"
    pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)" "$(status_ctx success 2026-09-26T09:02:00Z)"
    printf '%s' "$3" > "$WW/$2.body"
    READ=60 slices 3
    eq "$1 is no result" "0 cause=ring cursor=w1:1: 3 0" "$RC $OUT $(calls) $(field good_at)"
    grep -q "answer on acme/widgets#12's checks was cut short (shape)" "$T/err" && ok "  ... and stderr says so, naming the pull request" \
        || bad "  ... and stderr says so, naming the pull request" "$(cat "$T/err")"
}
GREEN=$(run_check success 2026-09-26T09:00:00Z)
short "an empty check-runs answer" runs ""
short "one check run listed where GitHub counts three" runs "{\"total_count\":3,\"check_runs\":[$GREEN]}"
short "a two-page answer listing two check runs where GitHub counts three" runs \
    "$(printf '{"total_count":3,"check_runs":[%s]}\n{"total_count":3,"check_runs":[%s]}' "$GREEN" "$GREEN")"
short "a check-runs answer with no count" runs "{\"check_runs\":[$GREEN]}"
short "an empty status answer" status ""
short "one status listed where GitHub counts two" status "{\"total_count\":2,\"statuses\":[$(status_ctx success 2026-09-26T09:02:00Z)]}"
# A backoff would leave two reads in five slices.
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
echo '{"total_count":3,"check_runs":[]}' > "$WW/runs.body"
slices 6
eq "an answer that stays short is no reason to back off: a read after each of five slices" "0 cause=ring cursor=w1:1: 5" \
    "$RC $OUT $(grep -c '/pulls/' "$WW/gh.calls")"
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(status_ctx success 2026-09-26T09:02:00Z)"
watch --bound-secs 20
eq "no check runs, and GitHub counting none, beside a green status is a pass: a repository with statuses only" \
    "0 cause=checks passed" "$RC $(printf '%s' "$OUT" | sed -n 's/^\(cause=checks\) .*result=\([a-z]*\).*/\1 \2/p')"
(
    T2=$(mktemp -d "${TMPDIR:-/tmp}/cr.XXXXXX")
    . "$HERE/checks-read.sh"
    cr_read "acme/widgets" 12 "$T2"; r1=$?
    awk() { command awk "$@"; return 2; }
    cr_read "acme/widgets" 12 "$T2"; r2=$?
    echo "$r1 $r2 $CR_DETAIL"
    rm -rf "$T2"
) > "$T/split"
eq "an answer whose headers can't be split off is a failed read, though gh exited 0" "0 1 gh-exit-x" "$(cat "$T/split")"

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
# The re-read comes ten seconds after the start, so the record, taken away and
# put back from the first slice on, is whole again by then.
NOPR=$(jq -nc --argjson a "$(holding alpha '{"pull_request": ""}')" '[$a]')
fresh "$NOPR"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
( watching; seed_session "$S" "$(record_json roadmap plugin-system | jq -c --argjson h "$ONE" '.holdings = $h')" ) &
WAIT_WATCH_REREAD_SECS=10 watch --bound-secs 60
wait
eq "a pull request linked while the watcher runs is read at the next re-read" "0 cause=checks unit=alpha" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
fresh "$NOPR"
pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
( watching; seed_session "$S" "$(record_json roadmap plugin-system | jq -c --argjson h "$ONE" '.holdings = $h')" ) &
READ=120 WAIT_WATCH_REREAD_SECS=10 watch --bound-secs 60
wait
eq "  ... at once when none was tracked before, not a paced interval later" "0 cause=checks unit=alpha" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
fresh "$(jq -c '.[0:1]' <<< "$TWO")"
pr "acme/widgets#11" OPEN "$SHA_HEAD" "$RUNNING"
pr "acme/widgets#12" OPEN "$SHA_OTHER" "$(run_check success 2026-09-26T09:00:00Z)"
( i=0; while [ "$(calls)" -lt 3 ] && [ "$i" -lt 1200 ]; do sleep 0.1; i=$((i + 1)); done
  seed_session "$S" "$(record_json roadmap plugin-system | jq -c --argjson h "$TWO" '.holdings = $h')" ) &
READ=10 WAIT_WATCH_REREAD_SECS=600 watch --bound-secs 60
wait
eq "  ... and beside a tracked one in the next paced read, whose Holdings are read afresh" "0 cause=checks $SHA_OTHER 9" \
    "$RC $(printf '%s' "$OUT" | sed -n 's/^\(cause=checks\).*head=\([0-9a-f]*\).*/\1 \2/p') $(calls)"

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
watch --bound-secs 10
eq "a deadline past the bound leaves the bound as it was" "0 cause=bound cursor=w1:0:" "$RC $OUT"
fresh '[]'; handover_in 15
( watching; koto context remove "$S" coord/handover_by > /dev/null ) &
WAIT_WATCH_REREAD_SECS=60 watch --bound-secs 20
wait
eq "a hand-over settled while the watcher runs doesn't end its wait" "0 cause=bound cursor=w1:0:" "$RC $OUT"
fresh '[]'; printf 'soon' | koto context add "$S" coord/handover_by > /dev/null
watch --bound-secs 20
eq "a deadline that can't be read is exit 2, with no line" "2 " "$RC $OUT"

echo "== a gh call that never returns =="
# left: how many of the hung calls still run, given a moment to be gone.
left() {
    local i=0 n p
    while :; do
        n=0
        while read -r p; do kill -0 "$p" 2> /dev/null && n=$((n + 1)); done < "$WW/hung"
        [ "$n" -gt 0 ] && [ "$i" -lt 50 ] || break
        sleep 0.1; i=$((i + 1))
    done
    echo "$n"
}
# hung_calls: how many calls hung.
hung_calls() { grep -c . "$WW/hung" 2> /dev/null || true; }
# A call hangs for 50 seconds; the 40 leave a slow host room beside the bound.
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
echo 99 > "$WW/ghhang"
WAIT_WATCH_CALL_SECS=600 watch --bound-secs 10
eq "a gh that never returns doesn't hold the watcher past its bound" "0 cause=bound cursor=w1:0: 1" "$RC $OUT $(hung_calls)"
[ "$EL" -le 40 ] && ok "  ... which ends it on time (${EL}s of a bound of 10)" || bad "  ... which ends it on time" "${EL}s of a bound of 10"
eq "  ... and leaves no gh behind" 0 "$(left)"
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
echo 99 > "$WW/ghhang"; handover_in 8
WAIT_WATCH_CALL_SECS=600 watch --bound-secs 80
eq "  ... nor past a hand-over's deadline" "0 cause=handover cursor=w1:0: 1" "$RC $OUT $(hung_calls)"
[ "$EL" -le 40 ] && ok "  ... told on time too (${EL}s of a deadline of 8)" || bad "  ... told on time too" "${EL}s of a deadline of 8"
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$(run_check success 2026-09-26T09:00:00Z)"
echo 1 > "$WW/ghhang"
WAIT_WATCH_CALL_SECS=2 watch --bound-secs 60
eq "a gh that hangs once and then answers: the finish is read afterwards" "0 cause=checks passed 1" \
    "$RC $(printf '%s' "$OUT" | sed -n 's/^\(cause=checks\) .*result=\([a-z]*\).*/\1 \2/p') $(hung_calls)"
grep -q 'the GitHub read failed (gh-exit-124)' "$T/err" && ok "  ... the cut call a failed read, said on stderr" \
    || bad "  ... the cut call a failed read, said on stderr" "$(cat "$T/err")"
eq "  ... and leaves no gh behind either" 0 "$(left)"
# Stopped mid-call, as --stop-extra does: neither the call nor the watcher's
# own timer outlives it, or --check would take the timer for a watcher.
fresh "$ONE"; pr "acme/widgets#12" OPEN "$SHA_HEAD" "$RUNNING"
echo 99 > "$WW/ghhang"
WAIT_WATCH_SLICE_SECS=1 WAIT_WATCH_READ_SECS=1 bash "$WWS" --session "$S" --bound-secs 80 > /dev/null 2>&1 &
W_PID=$!
i=0; while [ ! -s "$WW/hung" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
kill -TERM "$W_PID" 2> /dev/null; wait "$W_PID" 2> /dev/null
eq "a watcher stopped while a call hangs takes the call with it" "1 0" "$(hung_calls) $(left)"
i=0
while N=$("$REAL_PS" -A -o args= | grep -c "^bash $WWS --session $S "); [ "$N" -gt 0 ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
eq "  ... and leaves no process that looks like a watcher" 0 "$N"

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
eq "  ... which carries the pace as a flag when the variable sets it, so the line starts with the script" \
    "arm: bash $WWS --session $S --read-secs 60" "$(WAIT_WATCH_READ_SECS=60 PATH=$P bash "$WWS" --check --session "$S" | sed -n 2p)"
eq "  ... and when the flag does, which wins over the variable" "arm: bash $WWS --session $S --read-secs 90" \
    "$(WAIT_WATCH_READ_SECS=60 PATH=$P bash "$WWS" --check --session "$S" --read-secs 90 | sed -n 2p)"
eq "  ... a value that isn't whole seconds is the default, in the variable or on the flag" \
    "arm: bash $WWS --session $S --read-secs 300|arm: bash $WWS --session $S --read-secs 300" \
    "$(WAIT_WATCH_READ_SECS=5m PATH=$P bash "$WWS" --check --session "$S" 2> /dev/null | sed -n 2p)|$(WAIT_WATCH_READ_SECS=60 PATH=$P bash "$WWS" --check --session "$S" --read-secs 5m 2> /dev/null | sed -n 2p)"
WAIT_WATCH_READ_SECS=60 PATH=$P bash "$WWS" --check --session "$S" --read-secs 5m > /dev/null 2> "$T/err"
grep -q "the pace 5m isn't a whole number of seconds; reading every 300 seconds" "$T/err" && ok "  ... and stderr says so" || bad "  ... and stderr says so" "$(cat "$T/err")"
eq "  ... an empty one on the flag as well, which an unset shell variable makes" "arm: bash $WWS --session $S --read-secs 300" \
    "$(WAIT_WATCH_READ_SECS=60 PATH=$P bash "$WWS" --check --session "$S" --read-secs "" 2> "$T/err" | sed -n 2p)"
grep -q "the pace '' isn't a whole number of seconds; reading every 300 seconds" "$T/err" && ok "  ... and stderr says so too" || bad "  ... and stderr says so too" "$(cat "$T/err")"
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

echo "== --check: the holdings in flight it isn't tracking (shirabe#3452) =="
# said <fields-json> [REPORT capture]: a wait tick, and report_facts' answer to it.
said() {
    log_evidence "$S" wait "$1"
    log_to "$S" wait report_facts
    [ -z "${2:-}" ] || log_capture "$S" REPORT "$2 sealed:9:abc"
    log_to "$S" report_facts wait
}
# tells <progress|report> <topic> <text> [capture]: a message with no pull_request field.
tells() { said "$(jq -nc --arg e "$1" --arg u "$2" --arg r "$3" '{event: $e, unit: $u, report: $r}')" "${4:-progress none $2}"; }
# untracked: what --check says of the holdings and the refusals, in a line.
untracked() { PATH=$P bash "$WWS" --check --session "$S" 2> "$T/err" | grep -E '^(untracked|refused|log)[=-]' | tr '\n' '|'; }
# lists <{repo: [numbers]}>: pick_facts read these lists of open pull requests now.
lists() {
    jq -nc --argjson o "$1" --argjson at "$(bash "$HERE/coord-log.sh" count --session "$S")" '$o | map_values({at: $at, open: .})' \
        | koto context add "$S" coord/open_prs.json
}
# aside <json>: what state-holding.sh --not-its has set aside.
aside() { printf '%s' "$1" | koto context add "$S" coord/not_its.json; }
PULL=https://github.com/acme/widgets/pull
GPULL=https://github.com/acme/gadgets/pull
BLANK='{"branch": "", "pull_request": ""}'
# u <worker> <word> <pull request url>: the line that names one.
u() { printf 'untracked=%s why=%s pr=%s|' "$1" "$2" "$3"; }
# on <holding-json>...: a run with these holdings and no watcher.
on() { fresh "$(printf '%s\n' "$@" | jq -sc .)"; : > "$WW/ps.txt"; }
ALPHA=$(holding alpha)
BETA=$(holding beta "$BLANK" | jq -c '.unit = "Feature 3"')
OTHER_REPO=$(holding other '{"unit": "Feature 9", "pull_request": "[#90](https://github.com/acme/gadgets/pull/90)"}' | jq -c '.repo = "acme/gadgets"')
MERGED=$(holding merged '{"pull_request": "", "unit": "Feature 4"}' | jq -c --arg h "$SHA_HEAD" '.verified_head = $h')
NONE="untracked=beta why=no-pull-request|"

on "$ALPHA" "$BETA"
eq "a holding in flight with no Branch and no pull request is named as having none; a linked one isn't" "$NONE" "$(untracked)"
OUT=$(PATH=$P bash "$WWS" --check --session "$S" 2> "$T/err"); RC=$?
eq "  ... after the lines --check printed before, with exit 0" "0 armed=no arm: untracked=beta" \
    "$RC $(printf '%s\n' "$OUT" | awk '{ print $1 }' | tr '\n' ' ' | sed 's/ $//')"
tells progress beta "The draft is open: $PULL/20."
eq "one its worker's message names by URL is named, for the pull_request field" "$(u beta named "$PULL/20")" "$(untracked)"
tells progress beta "Tests are running."
eq "  ... and still is after a later message that names none" "$(u beta named "$PULL/20")" "$(untracked)"
tells progress alpha "see $PULL/31" "progress 12 alpha"
eq "  ... and after another worker's, which gets its own line" "$(u alpha also-named "$PULL/31")$(u beta named "$PULL/20")" "$(untracked)"
tells report beta "acme/widgets#22 is ready" "holding none beta"
eq "a later message naming another, by owner/repo#number on a report, adds it and takes none away" \
    "$(u alpha also-named "$PULL/31")$(u beta named "$PULL/22")$(u beta named "$PULL/20")" "$(untracked)"
on "$ALPHA" "$BETA"
tells progress beta "$PULL/20 is up, see $PULL/20/files, [#20]($PULL/20) and ACME/Widgets#20"
eq "one named four ways is one" "$(u beta named "$PULL/20")" "$(untracked)"
# What stands before the owner isn't part of it, and a host has no letter case.
for said in "The PR is _acme/widgets#20_" "__acme/widgets#20__" "ready...acme/widgets#20" "PR -acme/widgets#20" "it-is-ready--acme/widgets#20" "PR_acme/widgets#20" "(acme/widgets#20)" \
    "https://GitHub.com/acme/widgets/pull/20" "HTTPS://WWW.GITHUB.COM/acme/widgets/pull/20" "github.com/acme/widgets/pull/20" "_${PULL}/20_"; do
    on "$ALPHA" "$BETA"
    tells progress beta "$said"
    eq "'$said' names it" "$(u beta named "$PULL/20")" "$(untracked)"
done
on "$ALPHA" "$BETA"
tells progress beta "$PULL/20"
tells progress beta "a bare #21, https://github.com/acme/widgets/issues/23, https://notgithub.com/acme/widgets/pull/25, old-acme/widgets#26 and https://github.com/acme/other/pull/3"
eq "a bare number, an issue's URL, another host and a repository outside the run's name none" "$(u beta named "$PULL/20")" "$(untracked)"
tells progress beta "waiting on $PULL/12"
eq "one another holding links isn't offered" "$(u beta named "$PULL/20")" "$(untracked)"
tells progress beta "PRs **acme/widgets#22**; [acme/widgets#23]($PULL/23), and
acme/widgets#24"
eq "of more than three the ones named last are named and the rest counted" \
    "$(u beta named "$PULL/24")$(u beta named "$PULL/23")$(u beta named "$PULL/22")untracked=beta why=named-more count=1|" "$(untracked)"
lists '{"acme/widgets": [12, 20, 22, 23, 24]}'
tells progress beta "closes acme/widgets#40, acme/widgets#41 and acme/widgets#42"
eq "  ... those the list shows open before any other" \
    "$(u beta named "$PULL/24")$(u beta named "$PULL/23")$(u beta named "$PULL/22")untracked=beta why=named-more count=4|" "$(untracked)"
lists '{"acme/widgets": [12, 20]}'
eq "  ... and the next list leaves only what is open" "$(u beta named "$PULL/20")" "$(untracked)"

# An open one is hidden by a link, a later list without it, the coordinator's
# word or a repository outside the run's, and by nothing else.
on "$ALPHA" "$BETA"
tells progress beta "$PULL/20 is up, for acme/widgets#7"
B20=$(u beta named "$PULL/20")
B7=$(u beta named "$PULL/7")
B21=$(u beta named "$PULL/21")
eq "with no list yet, every name is shown" "$B20$B7" "$(untracked)"
lists '{"acme/widgets": [12, 20]}'
eq "a list read since shows only the open one" "$B20" "$(untracked)"
tells progress beta "acme/widgets#7 is nearly done"
eq "  ... and an issue named again after it stays hidden" "$B20" "$(untracked)"
lists '{"acme/gadgets": [7]}'
eq "a repository with no list, as when each read of it failed, shows every name" "$B20$B7" "$(untracked)"
lists '{"ACME/Widgets": [12, 20]}'
eq "  ... and one whose case differs is found" "$B20" "$(untracked)"
lists '{"acme/widgets": [12]}'
tells progress beta "and $PULL/21"
eq "a name first given after the list is shown, though the list lacks it" "$B21" "$(untracked)"
lists '{"acme/widgets": [12]}'
eq "a key that can't be read shows every name" "$B21$B20$B7" "$(WW_NOGET=coord/open_prs.json untracked)"
eq "  ... which the same key hides when it reads" "$NONE" "$(untracked)"
for bad in 'not json' '[]' '"x"' '{"acme/widgets": [12]}' '{"acme/widgets": {"at": "999", "open": [12]}}' \
    '{"acme/widgets": {"at": 999}}' '{"acme/widgets": {"at": 999, "open": [{"number": 12}]}}' '{} {}' ''; do
    printf '%s' "$bad" | koto context add "$S" coord/open_prs.json
    eq "  ... and one of an unknown shape shows every name: $bad" "$B21$B20$B7" "$(untracked)"
done
printf '%s' '{"acme/gadgets": 3, "acme/widgets": {"at": 999, "open": [20]}}' | koto context add "$S" coord/open_prs.json
eq "  ... while one bad entry leaves the others good" "$B20" "$(untracked)"
lists '{"acme/widgets": [12]}'
eq "a pull request that closed is hidden" "$NONE" "$(untracked)"
lists '{"acme/widgets": [12, 20]}'
eq "  ... and shown again once it is reopened" "$B20" "$(untracked)"

on "$ALPHA" "$BETA"
tells progress beta "$PULL/20 is up"
tells progress alpha "beside $PULL/20" "progress 12 alpha"
A20=$(u alpha also-named "$PULL/20")
aside '[{"worker": "alpha", "repo": "Acme/widgets", "number": 20}]'
eq "one set aside is hidden for that worker only" "$B20" "$(untracked)"
eq "  ... and for none when the key can't be read" "$A20$B20" "$(WW_NOGET=coord/not_its.json untracked)"
for bad in 'not json' '{"worker": "alpha", "repo": "acme/widgets", "number": 20}' '[["alpha", "acme/widgets", 20], 7, null]' ''; do
    aside "$bad"
    eq "  ... or has an unknown shape: $bad" "$A20$B20" "$(untracked)"
done
aside '[7, {"worker": "alpha", "repo": "acme/widgets", "number": 20}, {"worker": "beta", "repo": "acme/gadgets", "number": 20}]'
eq "  ... a bad entry leaves the others good, and one in another repository isn't it" "$B20" "$(untracked)"

# One series, whatever its order: a URL, an issue, a neighbour's URL, the same
# number in another of the run's repositories, an answer and a merge.
m1() { tells progress beta "The draft is open: $PULL/20."; }
m2() { tells progress beta "working on acme/widgets#7"; }
m3() { tells report beta "waits on $PULL/12" "holding none beta"; }
m4() { tells progress beta "the other half: $GPULL/20"; }
m5() { said '{"event": "progress", "unit": "beta", "report": "up", "pull_request": "acme/widgets#20"}' "progress 20 beta"; }
m6() { log_evidence "$S" wait '{"event": "merged", "unit": "beta"}'; log_to "$S" wait merge_facts; log_to "$S" merge_facts wait; }
BMERGED=$(jq -c --arg h "$SHA_HEAD" '.verified_head = $h' <<< "$BETA")
G20=$(u beta named "$GPULL/20")
for order in "1 2 3 4 5 6" "6 5 4 3 2 1" "2 1 4 3 6 5" "4 5 1 6 2 3" "5 6 3 2 4 1" "3 4 6 1 5 2"; do
    on "$ALPHA" "$BMERGED" "$OTHER_REPO"
    for m in $order; do "m$m"; done
    eq "messages in the order $order: every name but the linked one" "$G20$B20$B7" "$(untracked)"
    lists '{"acme/widgets": [12, 20], "acme/gadgets": [90]}'
    eq "  ... and after the lists the open one" "$B20" "$(untracked)"
done
on "$ALPHA" "$BMERGED" "$OTHER_REPO"
m4; m1; m5
lists '{"acme/widgets": [12, 20], "acme/gadgets": [90]}'
m3; m6; m2
eq "  ... with the lists read between two of them, the open one and what came after" "$B20$B7" "$(untracked)"
on "$ALPHA" "$BMERGED" "$OTHER_REPO"
m2; m3
lists '{"acme/widgets": [12, 20], "acme/gadgets": [90]}'
m6; m1; m4; m5
eq "  ... and read after two others" "$B20$G20" "$(untracked)"

# Merged holdings with nothing to do for them are one line, however many.
MERGED2=$(printf '%s' "$MERGED" | jq -c '.worker = "merged-2"')
on "$MERGED" "$ALPHA" "$BETA" "$MERGED2" "$OTHER_REPO"
eq "several merged holdings are one line with their count, after the others'" "${NONE}untracked-merged count=2|" "$(untracked)"
tells progress merged-2 "the next is up: $PULL/13" "refused merged-2 fork-head"
eq "  ... which leaves out one with a name, and keeps its refusal" \
    "${NONE}$(u merged-2 named "$PULL/13")refused=merged-2 why=fork-head|untracked-merged count=1|" "$(untracked)"

# A long word with no slash isn't searched: with one elsewhere in the text,
# the search took 20 seconds.
on "$BETA"
tells progress beta "$(jq -nr --arg p "$PULL/20" '"log/tail " + ("a" * 64000) + "\t" + $p + "\nacme/widgets#21"')"
START=$(date +%s)
eq "names around a very long word are read, whatever white space parts them" "$(u beta named "$PULL/21")$(u beta named "$PULL/20")" "$(untracked)"
[ $(($(date +%s) - START)) -lt 10 ] && ok "  ... and at once" || bad "  ... and at once" "took $(($(date +%s) - START))s"

# An answer takes no name away, whichever pull request it was about.
on "$MERGED" "$OTHER_REPO"
tells progress merged "opened it"
eq "a merged holding with no name is counted" "untracked-merged count=1|" "$(untracked)"
tells progress merged "$PULL/12 is green, and the next is up: $PULL/13" "progress 12 merged"
eq "a second one, named in the message whose answer took the first, is still named" \
    "$(u merged named "$PULL/13")$(u merged named "$PULL/12")" "$(untracked)"
lists '{"acme/widgets": [13], "acme/gadgets": [90]}'
eq "  ... and alone once the first merged, rather than merged" "$(u merged named "$PULL/13")" "$(untracked)"
tells progress merged "PR for acme/widgets#7: see the issue"
eq "an issue named later doesn't replace it" "$(u merged named "$PULL/13")$(u merged named "$PULL/7")" "$(untracked)"
tells progress merged "waits on $GPULL/90, and acme/widgets#14 is the PR"
eq "a neighbour's URL doesn't hide the worker's own number beside it" \
    "$(u merged named "$PULL/13")$(u merged named "$PULL/14")$(u merged named "$PULL/7")" "$(untracked)"
lists '{"acme/widgets": [], "acme/gadgets": [90]}'
tells progress merged "up" "progress 12 merged"
tells progress merged "the other half: $GPULL/12"
eq "the number an answer took isn't taken in another repository" "$(u merged named "$GPULL/12")" "$(untracked)"

on "$ALPHA" "$BETA"
said '{"event":"progress","unit":"beta","report":"up","pull_request":"PR 20"}' "refused beta bad-report-pr"
eq "a refused answer on a progress event is said with its reason" "${NONE}refused=beta why=bad-report-pr|" "$(untracked)"
tells progress beta "Tests are running."
eq "  ... and a plain progress message doesn't clear it" "${NONE}refused=beta why=bad-report-pr|" "$(untracked)"
tells progress alpha "up" "refused alpha branch-mismatch"
eq "  ... for a linked holding too, each its own" "refused=alpha why=branch-mismatch|${NONE}refused=beta why=bad-report-pr|" "$(untracked)"
tells progress alpha "up" "progress 12 alpha"
eq "  ... until an answer for that worker accepts a pull request" "${NONE}refused=beta why=bad-report-pr|" "$(untracked)"
said '{"event":"progress","unit":"beta","report":"up","pull_request":"acme/widgets#20"}' "progress 20 beta"
eq "  ... whose number clears the other's too, and is named until a holding links it" "$B20" "$(untracked)"
tells progress alpha "up" "refused alpha pr-held"
eq "a refusal only a holding with no link can get is over once it links one" "$B20" "$(untracked)"

on "$(holding first "$BLANK")" "$(holding second)" "$(holding other "$BLANK" | jq -c '.unit = "Feature 3"')"
eq "a holding whose unit another holding's pull request serves says whose; another unit's doesn't" \
    "untracked=first why=taken-over by=second|untracked=other why=no-pull-request|" "$(untracked)"
on "$(holding first "$BLANK")" "$(holding second '{"dispatch_status": "stranded"}')" \
    "$(holding cell '{"pull_request": "[#12](https://github.com/acme/widgets/pull/17)", "unit": "Feature 3"}')"
eq "  ... a stranded one's doesn't, since nothing tracks it; and a cell whose link names two numbers is a bad one" \
    "untracked=first why=no-pull-request|untracked=cell why=bad-link|" "$(untracked)"
tells progress cell "it is $PULL/17"
eq "  ... which says what its worker named as well" \
    "untracked=first why=no-pull-request|untracked=cell why=bad-link|$(u cell named "$PULL/17")" "$(untracked)"
fresh "$(jq -nc --argjson a "$(holding odd "$BLANK" | jq -c '.worker = "a b"')" '[$a]')"
OUT=$(PATH=$P bash "$WWS" --check --session "$S" 2> "$T/err"); RC=$?
eq "a holding the record's reader refuses stops the check as before, with no line about it" "2 " "$RC $OUT"

# A coordinate run: its progress names its workers' pull requests, and on a
# request leg report-source.sh refuses or demotes its report.
COORD=$(holding coord "$BLANK" | jq -c '.entry_point = "/shirabe:coordinate" | .return_path = "message"')
on "$COORD" "$(holding gone "$BLANK" | jq -c '.unit = "Feature 4" | .dispatch_status = "stranded"')"
tells progress coord "a worker opened $PULL/20"
eq "a coordinate run isn't asked for one its progress names, and a stranded holding isn't in flight" \
    "untracked=coord why=coordinator|" "$(untracked)"
tells report coord "ready: $PULL/21" "holding none coord"
eq "  ... while the one its report names is named" "$(u coord named "$PULL/21")" "$(untracked)"
on "$(jq -c '.return_path = "leg req-1:coordinate"' <<< "$COORD")" "$(jq -c '.return_path = "leg req-2:work-on"' <<< "$BETA")"
tells report coord "ready: $PULL/20"
tells report beta "ready: $PULL/21"
eq "one on a request leg isn't named, since no message links its own, while another worker on one is" \
    "untracked=coord why=coordinator|$B21" "$(untracked)"

# A linked holding: the watcher tracks the one it links, and no other.
on "$ALPHA" "$(holding beta '{"unit": "Feature 2", "pull_request": "[#13](https://github.com/acme/widgets/pull/13)"}')"
tells progress alpha "$PULL/12 is green, and waits on $PULL/13"
eq "a linked holding whose message names only linked ones has no line" "" "$(untracked)"
tells progress alpha "acme/widgets#14, acme/widgets#15, acme/widgets#16, acme/widgets#17 and acme/widgets#18" "progress 12 alpha"
eq "  ... and others are named and counted beside it" \
    "$(u alpha also-named "$PULL/18")$(u alpha also-named "$PULL/17")$(u alpha also-named "$PULL/16")untracked=alpha why=also-named-more count=2|" "$(untracked)"

# Names from the pull_request field and from a misbehavior tick (shirabe#3476).
on "$ALPHA" "$BETA"
said "$(jq -nc --arg p "$PULL/20" '{event: "progress", unit: "beta", report: "it is up", pull_request: $p}')" "refused beta branch-mismatch"
eq "one only the pull_request field named, and refused, is named beside its refusal" "${B20}refused=beta why=branch-mismatch|" "$(untracked)"
for said in "[#20]($PULL/20)" "ACME/Widgets#20"; do
    on "$ALPHA" "$BETA"
    said "$(jq -nc --arg p "$said" '{event: "report", unit: "beta", pull_request: $p}')" "refused beta pr-held"
    eq "  ... written '$said', with no report text" "${B20}refused=beta why=pr-held|" "$(untracked)"
done
on "$ALPHA" "$BETA"
log_evidence "$S" wait '{"event": "misbehavior", "unit": "beta", "report": "fix acme/widgets#20", "finding": 7}'
eq "one only a misbehavior tick named is named for the worker it is about" "$B20" "$(untracked)"
log_evidence "$S" wait '{"event": "misbehavior", "report": "fix acme/widgets#21"}'
eq "  ... and one about this coordinator itself names none" "$B20" "$(untracked)"
on "$COORD"
log_evidence "$S" wait '{"event": "misbehavior", "unit": "coord", "report": "fix acme/widgets#20"}'
eq "  ... nor does one about a coordinate run, whose workers' it can be" "untracked=coord why=coordinator|" "$(untracked)"

# With more than three names the last named are shown, whatever their numbers.
G7=$(u beta named "$GPULL/7")
G8=$(u beta named "$GPULL/8")
B30=$(u beta named "$PULL/30")
B31=$(u beta named "$PULL/31")
MORE1="untracked=beta why=named-more count=1|"
on "$ALPHA" "$BETA" "$OTHER_REPO"
tells progress beta "$PULL/31"
tells progress beta "$PULL/30"
tells progress beta "$GPULL/7"
eq "three names are all shown, the highest number first" "$B31$B30$G7" "$(untracked)"
tells progress beta "$GPULL/8"
eq "of more than three over two repositories, those named last are shown, the last first" "$G8$G7$B30$MORE1" "$(untracked)"
tells progress beta "back on acme/widgets#31"
eq "  ... and one named again counts from then" "$B31$G8$G7$MORE1" "$(untracked)"
lists '{"acme/widgets": [12, 30]}'
tells progress beta "acme/widgets#32 is next"
eq "  ... but one the list shows open is before them all" "$B30$(u beta named "$PULL/32")$G8$MORE1" "$(untracked)"
on "$ALPHA" "$BETA" "$OTHER_REPO"
said "$(jq -nc --arg r "acme/widgets#31,$GPULL/8 $PULL/30" '{event: "progress", unit: "beta", report: $r, pull_request: "acme/gadgets#7"}')" "refused beta branch-mismatch"
eq "  ... and in one message by their place in it, the pull_request field last" \
    "$G7$B30$G8${MORE1}refused=beta why=branch-mismatch|" "$(untracked)"

# Only what pick writes in coord/open_prs.json hides a name.
on "$ALPHA" "$BETA"
tells progress beta "$PULL/20 is up, for acme/widgets#7"
for bad in '{"acme/widgets": {"at": 999, "open": [12, 20.0]}}' '{"acme/widgets": {"at": 999, "open": [12, 2e1]}}' \
    '{"acme/widgets": {"at": 999, "open": [12, -20]}}' '{"acme/widgets": {"at": 999.0, "open": [12, 20]}}' \
    '{"acme/widgets": {"at": 999, "open": [12, 20]}, "ACME/Widgets": {"at": 999, "open": [12]}}' \
    '{"ACME/Widgets": {"at": 999, "open": [12]}, "acme/widgets": {"at": 999, "open": [12, 20]}}' \
    '{"acme/widgets": {"at": 999, "open": [12, 20]}, "ACME/Widgets": 3}' \
    '{"acme/widgets": {"at": 999, "open": [12, 20]}, "acme/widgets": {"at": 999, "open": [12]}}' \
    '{"acme/widgets": {"at": 999, "open": [12, 20]}, "acme\/widgets": {"at": 999, "open": [12]}}' \
    '{"acme/widgets": {"at": 999, "open": [12, 20], "open": [12]}}' '{"x": {"acme/widgets": {"at": 999, "open": [12]}}}'; do
    printf '%s' "$bad" | koto context add "$S" coord/open_prs.json
    eq "a list pick doesn't write hides nothing: $bad" "$B20$B7" "$(untracked)"
done
printf '%s' '{"acme/gadgets": {"at": 999, "open": [90.0]}, "acme/widgets": {"at": 999, "open": [20]}}' | koto context add "$S" coord/open_prs.json
eq "  ... and leaves another repository's list good" "$B20" "$(untracked)"
lists '{"acme/gadgets": [], "acme/widgets": []}'
eq "  ... and an empty list pick wrote hides every name" "$NONE" "$(untracked)"

# A log that can't be read: a coord-log.sh that fails its evidence read beside the real scripts.
on "$ALPHA" "$BETA"
tells progress beta "The draft is open: $PULL/20."
mkdir -p "$T/blind"
for f in "$HERE"/*; do ln -s "$f" "$T/blind/"; done
rm "$T/blind/coord-log.sh"
printf '#!/usr/bin/env bash\n[ "$1" != "$BLIND" ] || exit 2\nexec bash "%s/coord-log.sh" "$@"\n' "$HERE" > "$T/blind/coord-log.sh"
for b in evidence captures; do
    OUT=$(BLIND=$b PATH=$P bash "$T/blind/wait-watch.sh" --check --session "$S" 2> "$T/err"); RC=$?
    eq "a log whose $b can't be read is said, never no-pull-request, with the same exit" "0 armed=no untracked=beta why=unreadable|log=unreadable|" \
        "$RC $(printf '%s\n' "$OUT" | sed -n 1p) $(printf '%s\n' "$OUT" | sed 1,2d | tr '\n' '|')"
done
# The cases below compare whole outputs, so none of the names above may stay.
fresh "$ONE"

echo "== --stop-extra =="
cat > "$T/fake/wait-watch.sh" <<'EOF'
trap 'kill $c 2>/dev/null; exit 0' TERM
sleep 120 & c=$!
wait
EOF
bash "$T/fake/wait-watch.sh" --session "$S" & P1=$!
sleep 1.2
bash "$T/fake/wait-watch.sh" --session "$S" & P2=$!
bash "$T/fake/wait-watch.sh" --session "${S}x" & P4=$!
sleep 1.2
bash "$T/fake/wait-watch.sh" --session "$S" & P3=$!
for i in {1..100}; do ps -p "$P3" -o args= | grep -q 'fake/wait-watch' && break; sleep 0.1; done
alive() { kill -0 "$1" 2> /dev/null && echo up || echo down; }
eq "three real watchers on the run are extra" "armed=extra pids=$P1,$P2,$P3" "$(bash "$WWS" --check --session "$S" | sed -n 1p)"
eq "--stop-extra stops all but the newest" "stopped=$P1,$P2 kept=$P3" "$(bash "$WWS" --stop-extra --session "$S")"
for i in {1..100}; do [ "$(alive "$P1") $(alive "$P2")" = "down down" ] && break; sleep 0.1; done
eq "  ... the older two are gone, the newest and another session's watcher run on" "down down up up" \
    "$(alive "$P1") $(alive "$P2") $(alive "$P3") $(alive "$P4")"
eq "  ... and the run is armed once" "armed=yes pid=$P3" "$(bash "$WWS" --check --session "$S")"
kill "$P3" "$P4" 2> /dev/null; wait 2> /dev/null
# A pid the listing named as a watcher that is no longer one by the time it
# would be signalled is re-read and left alone.
sleep 120 & PS1=$!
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
# Each has a short bound, so a check that breaks fails instead of starting a watcher for two hours.
bash "$WWS" --session "$S" --bound-secs 2 --read-secs --check > /dev/null 2>&1; eq "--read-secs followed by another flag is a usage error" 64 $?
bash "$WWS" --bound-secs 2 > /dev/null 2>&1; eq "no --session is a usage error" 64 $?
bash "$WWS" --session "$S" --bound-secs 2 --since 'w1;x' > /dev/null 2>&1; eq "a --since outside the cursor alphabet is a usage error" 64 $?
bash "$WWS" --session "$S" --bound-secs 0 > /dev/null 2>&1; eq "a zero bound is a usage error" 64 $?

done_tests wait-watch_test
