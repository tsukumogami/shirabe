#!/usr/bin/env bash
# checks-route_engine_test.sh -- a checks finish from the wait, driven through
# the shipped coordinate.md on real koto, from a run coordinate-open.sh opens
# (testdata/coordinate-engine-lib.sh). docs/designs/current/DESIGN-cf1-manager-wait.md.
#
# From a run at wait whose one holding (feat-1) links acme/widgets#12, a
# `checks` tick carrying the watcher's line goes to checks_facts, and:
#   failed        to checks_notify, with the failed checks' names scrubbed,
#                 links kept only for acme/widgets, quoted in a data block;
#                 the signature lands in wait/checks_seen and wait-watch.sh no
#                 longer exits on that finish (a later completion does)
#   passed-early  to checks_notify (no ready report on record)
#   passed-ready  to verify (the worker's round on record), then verify_board
#                 verifies the head coord/checks.json names; at a head other
#                 than that one it reads pending, back to wait
#   stale         the head moved since the line: back to wait
#   closed        merged on GitHub: back to wait
#   unreadable    a line field fails its pattern: back to wait; a GitHub read
#                 that fails only here (HTTP 502) counts per finish across a
#                 write for another finish; the third is given up only when
#                 its signature is known, as a refusal's is from its line,
#                 and the watcher then skips it
#   refused       GitHub refuses the token the check runs (HTTP 403, no rate
#                 limit): the watcher prints a checks-error line, whose tick
#                 goes to surface with the need access acme/widgets, the
#                 refusal lands in wait/checks_seen and the watcher no longer
#                 exits on it; the blocker surfaced goes back to wait. A
#                 checks-error line GitHub now answers is stale; a checks
#                 line whose re-read is refused is refused too
#   check runs refused, workflow runs readable: the finish is read from the
#                 runs, their jobs and the statuses, wakes the watcher as
#                 cause=checks and reaches the result check runs give, with
#                 no need. A required check only a check run could answer is
#                 unreadable, never passed, and wakes the watcher once
# checks_notify takes told: sent and told: unreachable, both to wait. The
# script finishes under 10 seconds and makes at most three gh calls, four when a
# workflow's check looks failed (none of the older fixtures here names one).
# With check runs refused a finish costs more: a call for each run's jobs.
#
# GitHub's answers on the REST routes checks-read.sh reads (for
# checks-facts.sh and the watcher alike) come from files under $T/ck; every
# other gh call goes to the lib's stand-ins.
#
# Needs koto, jq and git; skips itself (exit 87) without koto, which
# run-tests.sh --engine turns into a failure.
# Usage: bash skills/coordinate/scripts/checks-route_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"

CK="$T/ck"
mkdir -p "$CK" "$T/cbin"
# The REST routes checks-read.sh reads, for acme/widgets#12, answered from
# $CK/pr.json, $CK/runs.json and $CK/status.json, each logged to $CK/calls.
# $CK/status.fail answers the status route a server error (a read a later one
# may get past); $CK/refuse answers the check-runs and the workflow-runs
# routes as GitHub refuses a token it won't show them to (HTTP 403, no rate
# limit), $CK/refuse.checks the check-runs route alone and $CK/refuse.pr the
# pull request's. $CK/slow holds how
# many seconds each of these routes takes. The watcher asks
# with a trailing --include, checks-facts.sh without, and each answer carries
# headers only when they were asked for.
{ printf "#!/usr/bin/env bash\nCK=%q\nREAL=%q\n" "$CK" "$T/bin/gh"; cat <<'EOF'; } > "$T/cbin/gh"
ARGS="$*"
case "${ARGS% --include}" in
    "api --method GET repos/acme/widgets/pulls/12") f=pr ;;
    "api --method GET --paginate repos/acme/widgets/commits/"*"/check-runs?per_page=100") f=runs ;;
    "api --method GET --paginate repos/acme/widgets/commits/"*"/status?per_page=100") f=status ;;
    "api --method GET --paginate repos/acme/widgets/actions/runs?head_sha="*"&per_page=100") f=flows ;;
    "api --method GET --paginate repos/acme/widgets/actions/runs/"*"/jobs?filter=all&per_page=100")
        f=${ARGS#*/actions/runs/}; f=jobs-${f%%/*} ;;
    "api --method GET repos/acme/widgets/branches/main") f=branch ;;
    "api --method GET --paginate repos/acme/widgets/rules/branches/main") f=rules ;;
    *) exec "$REAL" "$@" ;;
esac
# The base branch's rules are the board's stand-in's until a case writes them.
case "$f" in branch | rules) [ -e "$CK/$f.json" ] || exec "$REAL" "$@" ;; esac
echo "$f" >> "$CK/calls"
[ ! -e "$CK/slow" ] || sleep "$(cat "$CK/slow")"
# After any read, ring the run's wake file (its path in $CK/ring), so a read
# that emits nothing ends the watch at its next slice.
if [ -s "$CK/ring" ]; then
    W=$(cat "$CK/ring"); mkdir -p "$(dirname "$W")" && printf 'checks-route.%s\n' "$$" >> "$W"
fi
if { [ -e "$CK/refuse" ] && { [ "$f" = runs ] || [ "$f" = flows ]; }; } \
    || { [ -e "$CK/refuse.checks" ] && [ "$f" = runs ]; } || { [ -e "$CK/refuse.pr" ] && [ "$f" = pr ]; }; then
    echo "gh: Resource not accessible by personal access token (HTTP 403)" >&2; exit 1
fi
if [ "$f" = status ] && [ -e "$CK/status.fail" ]; then
    echo "gh: Bad Gateway (HTTP 502)" >&2; exit 1
fi
[ -f "$CK/$f.json" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
case "$ARGS" in *" --include") printf 'HTTP/2.0 200 OK\r\nX-Ratelimit-Remaining: 4999\r\n\r\n' ;; esac
cat "$CK/$f.json"
EOF
chmod +x "$T/cbin/gh"
PATH="$T/cbin:$PATH"
export PATH

OTHER=2222222222222222222222222222222222222222
URL=https://github.com/acme/widgets/pull/12

# answer <state> <head> <conclusion> <completed_at>: GitHub's answer on the
# three routes: one check run with that conclusion and one passing status.
answer() {
    jq -nc --arg s "$1" --arg h "$2" '{state: (if $s == "OPEN" then "open" else "closed" end),
        merged_at: (if $s == "MERGED" then "2026-12-01T11:00:00Z" else null end), head: {sha: $h}, base: {ref: "main"}}' > "$CK/pr.json"
    jq -nc --arg c "$3" --arg t "$4" '{total_count: 1, check_runs: [{name: "build", status: "completed",
        conclusion: ($c | ascii_downcase), completed_at: $t, details_url: "https://github.com/acme/widgets/actions/runs/9"}]}' > "$CK/runs.json"
    jq -nc '{state: "success", total_count: 1, statuses: [{context: "ci/ext", state: "success", created_at: "2026-12-01T09:00:00Z"}]}' > "$CK/status.json"
}
# The watcher and checks-facts.sh read the same routes now: both set the answer.
facts() { answer "$@"; }
watch() { answer "$@"; }
# names <head>: the head's checks as a failed run names them, the check
# runs completing at 10:00.
names() {
    jq -nc '{total_count: 3, check_runs: [
        {name: ("unit\u0007tests ---- " + ("x" * 200)), status: "completed", conclusion: "failure", completed_at: "2026-12-01T10:00:00Z", details_url: "https://github.com/acme/widgets/actions/runs/1"},
        {name: "lint", status: "completed", conclusion: "timed_out", completed_at: "2026-12-01T09:59:00Z", details_url: "https://evil.example.com/acme/widgets"},
        {name: "build", status: "completed", conclusion: "success", completed_at: "2026-12-01T09:58:00Z", details_url: "https://github.com/acme/widgets/actions/runs/2"}]}' > "$CK/runs.json"
    jq -nc '{state: "error", total_count: 1, statuses: [{context: "ci/other", state: "error", created_at: "2026-12-01T09:00:00Z", target_url: "https://github.com/other/repo/runs/3"}]}' > "$CK/status.json"
}
line() { printf 'cause=checks unit=feat-1 pr=%s head=%s result=%s cursor=c1' "$URL" "$1" "$2"; }
checks_tick() { # checks_tick <line>: the state the tick lands on
    : > "$CK/calls"
    at --with-data "$(jq -nc --arg r "$1" '{event: "checks", unit: "feat-1", report: $r}')"
}
ctx() { (cd "$WD" && koto context exists "$S" "$1" >/dev/null 2>&1 && koto context get "$S" "$1" 2>/dev/null); }
cj() { ctx coord/checks.json | jq -r "$1"; }
calls() { cat "$CK/calls" 2>/dev/null | grep -c . ; }
# watcher: the line wait-watch.sh prints. Its first GitHub read answers from
# $CK/watch.json and then rings the run's wake file, so the watcher ends on
# that read: cause=checks when the read found a finish not yet seen, else
# cause=ring at the next slice, which says a read was made and emitted
# nothing. Neither waits on the bound, which is long (60 seconds) so a loaded
# host can't end the watch before its first read; cause=bound is a failure.
watcher() {
    printf '%s/.koto/wakes/%s' "$HOME" "$S" > "$CK/ring"
    (cd "$WD" && SHIRABE_STATE_DIR="$T/state" WAIT_WATCH_SLICE_SECS=1 WAIT_WATCH_READ_SECS=1 bash "$PS/wait-watch.sh" --session "$S" --bound-secs 60 2>/dev/null) \
        | sed 's/ cursor=.*//'
    : > "$CK/ring"
}

echo "== a run at wait with feat-1 on acme/widgets#12 =="
db '.prs = [{repo: "acme/widgets", number: 12, title: "feat: the loader", body: $b, state: "OPEN", isDraft: false,
    isCrossRepository: false, baseRefName: "main", headRefName: "feat/x", headRefOid: $h, author: "alice",
    mergeStateStatus: "CLEAN"}]' --arg h "$H" --arg b "$(bt_body)"
bt_board complete-board
if to_pick checks "$(record_json roadmap checks | jq -c --argjson h "$(land_row)" '.holdings = [$h]')" \
    && [ "$(at --with-data '{"choice":"hold"}')" = wait ]; then
    ok "the run is at wait"
    snap_save base
else
    bad "the run is at wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
    echo; echo "checks-route_engine: $PASS passed, $FAIL failed"; exit 1
fi

echo "== failed =="
snap_load base
facts OPEN "$H" FAILURE 2026-12-01T10:00:00Z; names "$H"
eq "failed goes to checks_notify" checks_notify "$(checks_tick "$(line "$H" failed)")"
eq "  ... the verdict, head and result in coord/checks.json" "failed $H failed" "$(cj '"\(.verdict) \(.head) \(.result)"')"
eq "  ... three gh calls, the failed names from the same read" 3 "$(calls)"
X88=$(printf "%88s" ""); X88=${X88// /x}
eq "  ... failed names cut to 100 characters, control characters and dash runs removed" \
    "unittests - $X88|lint|ci/other" "$(cj '[.failed_checks[].name] | join("|")')"
eq "  ... a link kept only for acme/widgets" "https://github.com/acme/widgets/actions/runs/1||" "$(cj '.failed_checks | map(.link // "") | join("|")')"
case "$(cj .message)" in
    *"--- failed checks (data) ---"*"- lint"*"--- end of failed checks ---") ok "  ... the message quotes them in a delimited data block" ;;
    *) bad "  ... the message quotes them in a delimited data block" "$(cj .message)" ;;
esac
SIG="acme/widgets#12 $H failed 2026-12-01T10:00:00Z"
eq "  ... the signature is in wait/checks_seen" "$SIG" "$(ctx wait/checks_seen)"
watch OPEN "$H" FAILURE 2026-12-01T10:00:00Z
eq "  ... the watcher doesn't exit on the line checks-facts.sh wrote" "cause=ring" "$(watcher)"
watch OPEN "$H" FAILURE 2026-12-01T11:00:00Z
eq "  ... a re-run's later completion wakes it" "cause=checks unit=feat-1 pr=$URL head=$H result=failed" "$(watcher)"
eq "told: sent goes to wait" wait "$(at --with-data '{"told":"sent"}')"

echo "== passed-early =="
snap_load base
facts OPEN "$H" SUCCESS 2026-12-01T10:00:00Z
eq "a pass with no ready report goes to checks_notify" checks_notify "$(checks_tick "$(line "$H" passed)")"
eq "  ... passed-early, not ready, three gh calls" "passed-early false 3" "$(cj '"\(.verdict) \(.ready)"') $(calls)"
case "$(cj .message)" in *"report is owed"*) ok "  ... the message says the report is owed" ;; *) bad "  ... the message says the report is owed" "$(cj .message)" ;; esac
eq "told: unreachable goes to wait" wait "$(at --with-data '{"told":"unreachable"}')"

echo "== passed-ready =="
snap_load base
eq "a progress report carrying the worker's round comes back to wait" wait \
    "$(at --with-data "$(jq -nc --arg r "$(bt_result "$(bt_round)")" '{event: "progress", unit: "feat-1", report: $r}')")"
snap_save ready
facts OPEN "$H" SUCCESS 2026-12-01T10:00:00Z
eq "a pass after the ready report goes to verify" verify "$(checks_tick "$(line "$H" passed)")"
eq "  ... passed-ready" "passed-ready true" "$(cj '"\(.verdict) \(.ready)"')"
eq "  ... verify_board verifies the head coord/checks.json names" verified_confirm \
    "$(at --with-data '{"predicted":"recorded","prediction":"every job green"}')"
case "$(bash "$PS/coord-log.sh" capture --session "$S" --name VERIFIED)" in
    "verified 12 $H "*) ok "  ... VERIFIED is #12 at $H" ;; *) bad "  ... VERIFIED is #12 at $H" ;;
esac
# A cancelled run and the later one that replaced it: what an edit of the pull
# request, or its ready mark, leaves at a head. replaced <last conclusion>.
replaced() {
    facts OPEN "$H" SUCCESS 2026-12-01T10:00:00Z
    jq -nc --arg c "$1" 'def ck($r; $n; $e; $t): {id: ($r * 100 + ($n | length)), name: $n, status: "completed", conclusion: $e, completed_at: $t,
            app: {slug: "github-actions"}, check_suite: {id: (900 + $r)}, details_url: "https://github.com/acme/widgets/actions/runs/\($r)/job/1"};
        {total_count: 4, check_runs: [ck(1; "build"; "cancelled"; "2026-12-01T09:00:00Z"), ck(1; "summary"; "failure"; "2026-12-01T09:00:00Z"),
                                      ck(2; "build"; $c; "2026-12-01T10:00:00Z"), ck(2; "summary"; "success"; "2026-12-01T10:00:00Z")]}' > "$CK/runs.json"
    jq -nc --arg c "$1" 'def run($i; $e; $t): {id: $i, workflow_id: 7, name: "ci", event: "pull_request", status: "completed", conclusion: $e,
            created_at: $t, check_suite_id: (900 + $i), html_url: "https://github.com/acme/widgets/actions/runs/\($i)"};
        {total_count: 2, workflow_runs: [run(1; "cancelled"; "2026-12-01T08:00:00Z"), run(2; $c; "2026-12-01T09:00:00Z")]}' > "$CK/flows.json"
}
snap_load ready
replaced success
eq "a head whose only red checks are a replaced run's goes to verify, in four gh calls" "verify passed-ready 4" \
    "$(checks_tick "$(line "$H" passed)") $(cj .verdict) $(calls)"
snap_load ready
eq "  ... a line that called it failed too" "verify passed-ready 4" "$(checks_tick "$(line "$H" failed)") $(cj .verdict) $(calls)"
snap_load ready
replaced failure
eq "a failure in the run that replaced it goes to checks_notify, which names that check alone" \
    "checks_notify build https://github.com/acme/widgets/actions/runs/2/job/1" \
    "$(checks_tick "$(line "$H" failed)") $(cj '.failed_checks | map("\(.name) \(.link)") | join("|")')"
snap_load ready
facts OPEN "$OTHER" SUCCESS 2026-12-01T10:00:00Z
eq "a pass at another head than the board's goes to verify" verify "$(checks_tick "$(line "$OTHER" passed)")"
eq "  ... verify_board reads pending at the board's head, back to wait, never verified" wait \
    "$(at --with-data '{"predicted":"recorded","prediction":"every job green"}')"
eq "  ... with reason checks-head" checks-head "$(ctx coord/board.json | jq -r '[.reasons[].code] | last')"

echo "== stale, closed, unreadable =="
snap_load base
facts OPEN "$MOVED" FAILURE 2026-12-01T10:00:00Z
eq "a head that moved since the line goes back to wait" "wait stale" "$(checks_tick "$(line "$H" failed)") $(cj .verdict)"
eq "  ... nothing in wait/checks_seen" "" "$(ctx wait/checks_seen)"
facts MERGED "$H" SUCCESS 2026-12-01T10:00:00Z
eq "a merged pull request goes back to wait" "wait closed" "$(checks_tick "$(line "$H" passed)") $(cj .verdict)"
eq "a head that fails its pattern goes back to wait, with no GitHub read" "wait unreadable 0" \
    "$(checks_tick "$(line 0123 failed)") $(cj .verdict) $(calls)"
eq "a unit other than the tick's is unreadable" "wait unreadable" \
    "$(at --with-data "$(jq -nc --arg r "$(line "$H" failed | sed 's/unit=feat-1/unit=feat-2/')" '{event: "checks", unit: "feat-1", report: $r}')") $(cj .verdict)"

echo "== unreadable three times for one finish =="
snap_load base
facts OPEN "$H" FAILURE 2026-12-01T10:00:00Z
touch "$CK/status.fail"
K="acme/widgets#12 $H failed"
eq "a read that fails only here (HTTP 502) is unreadable, counted once" "wait unreadable 1" \
    "$(checks_tick "$(line "$H" failed)") $(cj .verdict) $(cj ".unreadable_counts[\"$K\"]")"
rm -f "$CK/status.fail"
facts OPEN "$MOVED" FAILURE 2026-12-01T10:00:00Z
eq "a write for another finish keeps the count" "stale 1" \
    "$(checks_tick "$(line "$H" failed)" >/dev/null; cj .verdict) $(cj ".unreadable_counts[\"$K\"]")"
facts OPEN "$H" FAILURE 2026-12-01T10:00:00Z
touch "$CK/status.fail"
eq "the second counts two" "unreadable 2 false" "$(checks_tick "$(line "$H" failed)" >/dev/null; cj '"\(.verdict)"') $(cj ".unreadable_counts[\"$K\"]") $(cj .given_up)"
eq "the third counts three, but a finish whose signature no read got isn't given up" "unreadable 3 false" \
    "$(checks_tick "$(line "$H" failed)" >/dev/null; cj '"\(.verdict)"') $(cj ".unreadable_counts[\"$K\"]") $(cj .given_up)"
eq "  ... nothing in wait/checks_seen" "" "$(ctx wait/checks_seen)"
# A refusal's signature is on its line, so its third unreadable gives it up.
ERRLINE="cause=checks-error unit=feat-1 pr=$URL head=$H detail=gh-exit-1,http-403 cursor=c1"
snap_load base
facts OPEN "$H" FAILURE 2026-12-01T10:00:00Z
checks_tick "$ERRLINE" > /dev/null
checks_tick "$ERRLINE" > /dev/null
eq "a refusal whose re-read fails (HTTP 502, retried once) three times is given up" "unreadable true 4" \
    "$(checks_tick "$ERRLINE" >/dev/null; cj '"\(.verdict) \(.given_up)"') $(calls)"
eq "  ... wait/checks_seen marks the refusal given up" "acme/widgets#12 $H error refused given-up" "$(ctx wait/checks_seen)"
rm -f "$CK/status.fail"
touch "$CK/refuse"
eq "  ... and the watcher no longer exits on that refusal" "cause=ring" "$(watcher)"
rm -f "$CK/refuse"

echo "== cut after it counts an unreadable visit and run again in that visit =="
# The tick's own run is undone (its keys put back as they were), then the same
# visit is run again by hand, cut after its write, and run once more.
. "$HERE/testdata/test_cut.sh"
EK="acme/widgets#12 $H error"
run_facts() { (cd "$WD" && bash "$PS/checks-facts.sh" --session "$S" >/dev/null 2>&1); }
cut_facts() { (cd "$WD" && cut_run after 'koto context add * coord/checks.json *' bash "$PS/checks-facts.sh" --session "$S"); }
snap_load base
facts OPEN "$H" FAILURE 2026-12-01T10:00:00Z
touch "$CK/status.fail"
checks_tick "$ERRLINE" > /dev/null
(cd "$WD" && koto context remove "$S" coord/checks.json >/dev/null 2>&1)
cut_facts
cut_hit && ok "cut after the count's write" || bad "cut after the count's write" "$(cat "$T/cut/err")"
run_facts
eq "  ... and run again in the same visit: counted once" "unreadable 1" "$(cj .verdict) $(cj ".unreadable_counts[\"$EK\"]")"
eq "the next visit counts two" "2 false" "$(checks_tick "$ERRLINE" >/dev/null; cj ".unreadable_counts[\"$EK\"]") $(cj .given_up)"
ctx coord/checks.json > "$T/after-two.json"
eq "the third visit gives up" true "$(checks_tick "$ERRLINE" >/dev/null; cj .given_up)"
(cd "$WD" && koto context add "$S" coord/checks.json --from-file "$T/after-two.json" >/dev/null && koto context remove "$S" wait/checks_seen >/dev/null 2>&1)
cut_facts
cut_hit && ok "the third visit's run cut before it marks the finish given up" || bad "the third visit's run cut before it marks the finish given up" "$(cat "$T/cut/err")"
eq "  ... nothing in wait/checks_seen" "" "$(ctx wait/checks_seen)"
run_facts
eq "  ... and run again: given up, and marked" "true acme/widgets#12 $H error refused given-up" "$(cj .given_up) $(ctx wait/checks_seen)"
rm -f "$CK/status.fail"

echo "== check runs refused, the workflow runs readable =="
# The watcher and checks_facts keep what they read in one place, as they do on
# one host. fresh_state forgets it.
export SHIRABE_STATE_DIR="$T/state"
fresh_state() { rm -rf "$T/state/checks-read"; }
# flow <id> <workflow id> <status> <conclusion|null> <minute created>: one run.
flow() {
    jq -nc --argjson i "$1" --argjson w "$2" --arg s "$3" --arg c "$4" --arg m "$5" --arg h "$H" '{id: $i, workflow_id: $w, name: "wf\($w)",
        event: "pull_request", status: $s, conclusion: (if $c == "null" then null else $c end), head_sha: $h, run_attempt: 1,
        created_at: "2026-12-01T09:\($m):00Z", updated_at: "2026-12-01T10:00:09Z", check_suite_id: (900 + $i),
        html_url: "https://github.com/acme/widgets/actions/runs/\($i)"}'
}
flows() { printf '%s\n' "$@" | jq -sc '{total_count: length, workflow_runs: .}' > "$CK/flows.json"; }
# jobs <run id> <name=conclusion>...: that run's jobs, done at 10:00.
jobs() {
    local i=$1; shift
    printf '%s\n' "$@" | jq -Rnc --argjson i "$i" '[inputs | split("=") as [$n, $c] | {id: ($i * 100 + ($n | length)), run_id: $i, name: $n,
        status: "completed", conclusion: $c, completed_at: "2026-12-01T10:00:00Z", run_attempt: 1, steps: [{name: "s", conclusion: $c}]}
        | .html_url = "https://github.com/acme/widgets/actions/runs/\($i)/job/\(.id)"] | {total_count: length, jobs: .}' > "$CK/jobs-$i.json"
}
# required [<name>]: what main requires, through its classic protection.
required() {
    jq -nc '$ARGS.positional as $n | {protected: (($n | length) > 0),
        protection: {enabled: (($n | length) > 0), required_status_checks: {contexts: $n, checks: []}}}' --args "$@" > "$CK/branch.json"
    printf '[]' > "$CK/rules.json"
}
WAKE="cause=checks unit=feat-1 pr=$URL head=$H result"
snap_load ready
fresh_state; touch "$CK/refuse.checks"
facts OPEN "$H" SUCCESS 2026-12-01T10:00:00Z; required
flows "$(flow 1 7 completed success 00)" "$(flow 2 8 in_progress null 00)"
jobs 1 build=success; jobs 2 lint=success
eq "a run still going wakes nobody" "cause=ring" "$(watcher)"
flows "$(flow 1 7 completed success 00)" "$(flow 2 8 completed success 00)"
eq "every run finished green wakes the watcher as a finish, never as refused checks" "$WAKE=passed" "$(watcher)"
eq "  ... and checks_facts reads it passed, on to verify" "verify passed-ready passed" \
    "$(checks_tick "$(line "$H" passed)") $(cj '"\(.verdict) \(.result)"')"
eq "  ... with no need stored, and the signature check runs would give" "null acme/widgets#12 $H passed 2026-12-01T10:00:00Z" \
    "$(cj '"\(.need) \(.signature)"')"
eq "  ... which the watcher then knows" "cause=ring" "$(watcher)"

snap_load base; fresh_state
flows "$(flow 1 7 completed failure 00)" "$(flow 2 8 completed success 00)"
jobs 1 build=failure summary=success
eq "a failed job wakes the watcher as failed" "$WAKE=failed" "$(watcher)"
eq "  ... and checks_facts names it to the worker, with no need" "checks_notify failed null build https://github.com/acme/widgets/actions/runs/1/job/105" \
    "$(checks_tick "$(line "$H" failed)") $(cj '"\(.verdict) \(.need) \(.failed_checks | map("\(.name) \(.link)") | join("|"))"')"

snap_load ready; fresh_state
flows "$(flow 1 7 completed cancelled 00)" "$(flow 2 7 completed success 05)"
jobs 1 build=cancelled summary=failure; jobs 2 build=success summary=success
eq "a cancelled run a later run of its workflow replaced is no failure" "$WAKE=passed" "$(watcher)"
eq "  ... to checks_facts either" "verify passed-ready" "$(checks_tick "$(line "$H" passed)") $(cj .verdict)"

snap_load ready; fresh_state; required build cla/external
UNREAD="cause=checks-error unit=feat-1 pr=$URL head=$H detail=unreadable"
eq "a required check only a check run could answer is unreadable, never passed" "$UNREAD" "$(watcher)"
eq "  ... to checks_facts too, which names it and goes back to wait with no need" "wait unreadable null cla/external" \
    "$(checks_tick "$UNREAD cursor=c1") $(cj '"\(.verdict) \(.need) \(.unreadable_checks | join("|"))"')"
eq "  ... and the watcher wakes once on it" "cause=ring" "$(watcher)"
eq "  ... a line that called it passed is unreadable too" "wait unreadable" "$(checks_tick "$(line "$H" passed)") $(cj .verdict)"

snap_load ready; fresh_state; required
flows "$(flow 1 7 completed success 00)"
echo '{"total_count": 0, "jobs": []}' > "$CK/jobs-1.json"
eq "a green run that goes on listing no job ends the wait as unreadable, never passed" "$UNREAD" "$(watcher)"
eq "  ... to checks_facts too, with no need" "wait unreadable null the jobs of wf7" \
    "$(checks_tick "$UNREAD cursor=c1") $(cj '"\(.verdict) \(.need) \(.unreadable_checks | join("|"))"')"
eq "  ... and the watcher wakes once on it" "cause=ring" "$(watcher)"

snap_load ready; fresh_state
jobs 1 build=success
jq -c '.jobs[].conclusion = null' "$CK/jobs-1.json" > "$CK/k" && mv "$CK/k" "$CK/jobs-1.json"
eq "so does a finished job that goes on having no conclusion" "$UNREAD" "$(watcher)"
eq "  ... to checks_facts too" "wait unreadable null the result of build" \
    "$(checks_tick "$UNREAD cursor=c1") $(cj '"\(.verdict) \(.need) \(.unreadable_checks | join("|"))"')"

# A finished head with 40 runs: one jobs call each, more than checks_facts has
# time for. The watcher has, and keeps the answer before it wakes the manager.
snap_load ready; fresh_state; required
flows "$(for ((n = 1; n <= 40; n++)); do flow "$n" "$n" completed success 00; done)"
for ((n = 1; n <= 40; n++)); do jobs "$n" "job$n=success"; done
echo 0.2 > "$CK/slow"
export BOARD_DEADLINE_SECS=6
eq "40 runs don't fit a short deadline of checks_facts: cut short, never a result" "wait unreadable" \
    "$(checks_tick "$(line "$H" passed)") $(cj .verdict)"
eq "  ... they fit the watcher's read" "$WAKE=passed" "$(watcher)"
# The count alone shows the kept answer, so a slow host gets the whole deadline.
unset BOARD_DEADLINE_SECS
eq "  ... which checks_facts then answers from, in three calls" "verify passed-ready 3" \
    "$(checks_tick "$(line "$H" passed)") $(cj .verdict) $(calls)"
rm -f "$CK/slow" "$CK/refuse.checks" "$CK/branch.json" "$CK/rules.json"; fresh_state

echo "== refused =="
snap_load base
facts OPEN "$H" SUCCESS 2026-12-01T10:00:00Z
touch "$CK/refuse"
eq "the watcher prints a checks-error line when GitHub refuses the token the checks" \
    "cause=checks-error unit=feat-1 pr=$URL head=$H detail=gh-exit-1,http-403" "$(watcher)"
eq "  ... its checks tick goes to surface" surface "$(checks_tick "$ERRLINE")"
eq "  ... refused, the need access to the repository, after three gh calls" "refused access acme/widgets 3" \
    "$(cj '"\(.verdict) \(.need)"') $(calls)"
eq "  ... the refusal is in wait/checks_seen" "acme/widgets#12 $H error refused" "$(ctx wait/checks_seen)"
eq "  ... and the watcher no longer exits on it" "cause=ring" "$(watcher)"
eq "  ... the need surfaced as a blocker is accepted, back to wait" wait \
    "$(at --with-data '{"surfaced":"blocker","need":"access acme/widgets"}')"
rm -f "$CK/refuse"
snap_load base
facts OPEN "$H" SUCCESS 2026-12-01T10:00:00Z
touch "$CK/refuse.pr"
eq "so does a refused pull request, with no head to name" \
    "cause=checks-error unit=feat-1 pr=$URL head=none detail=gh-exit-1,http-403" "$(watcher)"
eq "  ... which goes to surface too" surface \
    "$(checks_tick "cause=checks-error unit=feat-1 pr=$URL head=none detail=gh-exit-1,http-403 cursor=c1")"
eq "  ... for the same need, after one gh call" "refused access acme/widgets 1" "$(cj '"\(.verdict) \(.need)"') $(calls)"
rm -f "$CK/refuse.pr"
snap_load base
facts OPEN "$H" SUCCESS 2026-12-01T10:00:00Z
eq "a checks-error line whose re-read GitHub now answers is stale, back to wait" "wait stale" \
    "$(checks_tick "$ERRLINE") $(cj .verdict)"
eq "  ... nothing in wait/checks_seen" "" "$(ctx wait/checks_seen)"
eq "a checks-error line with a detail outside its pattern is unreadable, with no GitHub read" "wait unreadable 0" \
    "$(checks_tick "${ERRLINE/detail=gh-exit-1,http-403/detail=boom}") $(cj .verdict) $(calls)"
touch "$CK/refuse"
eq "a checks line whose re-read is refused is refused too" "surface refused" \
    "$(checks_tick "$(line "$H" passed)") $(cj .verdict)"
rm -f "$CK/refuse"

echo "== bounds =="
snap_load base
facts OPEN "$H" FAILURE 2026-12-01T10:00:00Z; names "$H"
at --with-data "$(jq -nc --arg r "$(line "$H" failed)" '{event: "checks", unit: "feat-1", report: $r}')" > /dev/null
: > "$CK/calls"
START=$SECONDS
V=$(cd "$WD" && bash "$PS/checks-facts.sh" --session "$S" --no-seal 2>/dev/null)
EL=$((SECONDS - START))
eq "checks-facts.sh run by itself reads failed" failed "$V"
[ "$EL" -lt 10 ] && ok "  ... in under 10 seconds ($EL)" || bad "  ... in under 10 seconds" "$EL"
[ "$(calls)" -le 3 ] && ok "  ... in at most three gh calls" || bad "  ... in at most three gh calls" "$(calls)"

echo
echo "checks-route_engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
