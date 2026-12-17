#!/usr/bin/env bash
# checks-route_engine_test.sh -- a checks finish from the wait, driven through
# the shipped coordinate.md on real koto, from a run coordinate-open.sh opens
# (testdata/coordinate-engine-lib.sh). docs/designs/DESIGN-cf1-manager-wait.md.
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
#                 that fails only here counts per finish across a write for
#                 another finish, and the third records the finish given up,
#                 which the watcher then skips
# checks_notify takes told: sent and told: unreachable, both to wait. The
# script finishes under 10 seconds and makes at most two gh calls.
#
# GitHub's answers for checks-facts.sh's two queries and the watcher's come
# from files under $T/ck; every other gh call goes to the lib's stand-ins.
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
{ printf "#!/usr/bin/env bash\nCK=%q\nREAL=%q\n" "$CK" "$T/bin/gh"; cat <<'EOF'; } > "$T/cbin/gh"
case "$*" in
    *checksFacts*) echo facts >> "$CK/calls"; f=facts ;;
    *checksNames*) echo names >> "$CK/calls"; f=names ;;
    *"p0: repository"*) f=watch ;;
    *) exec "$REAL" "$@" ;;
esac
[ -f "$CK/$f.json" ] || { echo "HTTP 502: stand-in failure" >&2; exit 1; }
cat "$CK/$f.json"
# After answering the watcher, ring the run's wake file (its path in
# $CK/ring), so a read that emits nothing ends the watch at its next slice.
if [ "$f" = watch ] && [ -s "$CK/ring" ]; then
    W=$(cat "$CK/ring"); mkdir -p "$(dirname "$W")" && printf 'checks-route.%s\n' "$$" >> "$W"
fi
EOF
chmod +x "$T/cbin/gh"
PATH="$T/cbin:$PATH"
export PATH

OTHER=2222222222222222222222222222222222222222
URL=https://github.com/acme/widgets/pull/12

# answer <alias> <state> <head> <conclusion> <completedAt>: one GraphQL answer.
answer() {
    jq -nc --arg a "$1" --arg s "$2" --arg h "$3" --arg c "$4" --arg t "$5" '{data: {($a): {pullRequest: {state: $s, headRefOid: $h,
        commits: {nodes: [{commit: {oid: $h, statusCheckRollup: {contexts: {pageInfo: {hasNextPage: false},
            nodes: [{__typename: "CheckRun", status: "COMPLETED", conclusion: $c, completedAt: $t},
                    {__typename: "StatusContext", state: "SUCCESS", createdAt: "2026-12-01T09:00:00Z"}]}}}}]}}}}}'
}
facts() { answer checksFacts "$@" > "$CK/facts.json"; }
watch() { answer p0 "$@" > "$CK/watch.json"; }
names() {
    jq -nc --arg h "$1" '{data: {checksNames: {pullRequest: {commits: {nodes: [{commit: {oid: $h, statusCheckRollup: {contexts: {nodes: [
        {__typename: "CheckRun", name: ("unit\u0007tests ---- " + ("x" * 200)), conclusion: "FAILURE", detailsUrl: "https://github.com/acme/widgets/actions/runs/1"},
        {__typename: "CheckRun", name: "lint", conclusion: "TIMED_OUT", detailsUrl: "https://evil.example.com/acme/widgets"},
        {__typename: "CheckRun", name: "build", conclusion: "SUCCESS", detailsUrl: "https://github.com/acme/widgets/actions/runs/2"},
        {__typename: "StatusContext", context: "ci/other", state: "ERROR", targetUrl: "https://github.com/other/repo/runs/3"}]}}}}]}}}}}' > "$CK/names.json"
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
    (cd "$WD" && WAIT_WATCH_SLICE_SECS=1 WAIT_WATCH_READ_SECS=1 bash "$PS/wait-watch.sh" --session "$S" --bound-secs 60 2>/dev/null) \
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
eq "  ... two gh calls" 2 "$(calls)"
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
eq "  ... passed-early, not ready, one gh call" "passed-early false 1" "$(cj '"\(.verdict) \(.ready)"') $(calls)"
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
rm -f "$CK/names.json"
K="acme/widgets#12 $H failed"
eq "a names read that fails is unreadable, counted once" "wait unreadable 1" \
    "$(checks_tick "$(line "$H" failed)") $(cj .verdict) $(cj ".unreadable_counts[\"$K\"]")"
facts OPEN "$MOVED" FAILURE 2026-12-01T10:00:00Z
eq "a write for another finish keeps the count" "stale 1" \
    "$(checks_tick "$(line "$H" failed)" >/dev/null; cj .verdict) $(cj ".unreadable_counts[\"$K\"]")"
facts OPEN "$H" FAILURE 2026-12-01T10:00:00Z
eq "the second counts two" "unreadable 2 false" "$(checks_tick "$(line "$H" failed)" >/dev/null; cj '"\(.verdict)"') $(cj ".unreadable_counts[\"$K\"]") $(cj .given_up)"
eq "the third gives the finish up" "unreadable true" "$(checks_tick "$(line "$H" failed)" >/dev/null; cj '"\(.verdict) \(.given_up)"')"
eq "  ... wait/checks_seen marks it given up" "$SIG given-up" "$(ctx wait/checks_seen)"
watch OPEN "$H" FAILURE 2026-12-01T10:00:00Z
eq "  ... and the watcher no longer exits on it" "cause=ring" "$(watcher)"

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
[ "$(calls)" -le 2 ] && ok "  ... in at most two gh calls" || bad "  ... in at most two gh calls" "$(calls)"

echo
echo "checks-route_engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
