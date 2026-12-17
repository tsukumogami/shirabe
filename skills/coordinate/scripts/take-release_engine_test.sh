#!/usr/bin/env bash
# take-release_engine_test.sh -- the manager's take and hand-back of GitHub
# issues, the shipped coordinate.md driven through real koto
# (docs/designs/DESIGN-assignment-take-release.md). The setup and helpers are
# the coordinate engine suites' (testdata/coordinate-engine-lib.sh); gh is the
# DB stand-in, which applies --add-assignee and --remove-assignee to the
# issue's assignees and answers scripts/unit-claim.sh's one-issue read.
#
# Proves:
#   1. a free roadmap issue stops the start at take_roadmap_write with the
#      add-assignee command for the session's login; the write, then
#      write: ran, reads it back and the run goes on to reconcile, recording
#      `took`;
#   2. a milestone's take reads the one issue fresh with the roadmap's issue
#      as its parent, after dispatch_check and before dispatch: take_milestone
#      waits for the unit, the write state names the command, and a confirmed
#      read-back reaches dispatch;
#   3. a stop at wait passes release_roadmap_stopped, which holds until the
#      remove-assignee write lands and then ends at done_stopped, the roadmap
#      issue free again;
#   4. a roadmap issue already the login's takes no write (adopted);
#   5. one held elsewhere ends the run at done_declined, naming the holder;
#   6. a crowded roadmap take removes only the login at
#      release_roadmap_declined and ends declined, the other account kept;
#   7. a dropped write ends declined with the access way forward;
#   8. a crowded milestone take hands the milestone back at release_milestone
#      and goes on to pick_facts;
#   9. a milestone taken elsewhere between the pick and the take goes back to
#      pick_facts with no write;
#  10. across every case, the only GitHub writes are assignee edits of the
#      session's own login.
#
# Needs koto, jq and git; skips itself (exit 87) without koto, which
# run-tests.sh --engine turns into a failure.
# Usage: bash skills/coordinate/scripts/take-release_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"
export UNIT_CLAIM_RETRY_DELAY=0

# A roadmap whose frontmatter names its own issue, #100.
rm_text() { roadmap_text Active | awk 'NR == 2 { print "issue: acme/widgets#100" } { print }'; }
# issue <n> <assignees-json>: an open issue in acme/widgets.
issue() { db '.issues += [{repo: "acme/widgets", number: $n, title: "i", body: "", state: "open", author: "alice", editor: null, assignees: $a}]' \
    --argjson n "$1" --argjson a "$2"; }
assignees() { jq -c --argjson n "$1" '[.issues[] | select(.number == $n)][0].assignees' "$GH_DB"; }
ctx() { (cd "$WD" && koto context get "$S" "$1" 2>/dev/null); }
# run_cmd <key> <field>: the command a directive names, run as the agent runs it.
run_cmd() { local c; c=$(ctx "$1" | jq -r ".$2"); (cd "$WD" && eval "$c" > /dev/null); }
takes() { ctx coord/takes.json | jq -r '[.[] | "\(.issue | sub("acme/widgets"; "")):\(.action)"] | join(" ")'; }
# The writes across the whole suite, checked at the end.
: > "$T/writes"
keep_writes() { grep -E '^issue (edit|comment|close|reopen)|--method (POST|PATCH|PUT|DELETE)' "$GH_DB.calls" >> "$T/writes"; }
# start <name> <issue-100-assignees>: a fresh run on the roadmap with #100.
start() {
    db_init
    issue 100 "$2"; issue 101 '[]'; issue 102 '[]'
    ROADMAP_TEXT=$(rm_text) seed_roadmap "$1"
    seed_record "$1"
    open_run "$1"
}

echo "== 1. a free roadmap issue is taken =="
start take-free '[]'
eq "the start stops at take_roadmap_write" take_roadmap_write "$(at)"
eq "  ... naming the add-assignee command for the login" "gh issue edit 100 --repo acme/widgets --add-assignee coord" "$(ctx coord/take.json | jq -r .add)"
eq "  ... with nothing written yet" 0 "$(grep -c '^issue edit' "$GH_DB.calls")"
eq "  ... and a tick without the evidence stays" take_roadmap_write "$(at)"
run_cmd coord/take.json add
eq "write: ran reads it back and goes on to reconcile" reconcile "$(at --with-data '{"write":"ran"}')"
eq "  ... the issue is the login's" '["coord"]' "$(assignees 100)"
eq "  ... recorded as took" "#100:took" "$(takes)"

echo "== 2. a milestone is taken before its dispatch =="
eq "the run reaches pick" pick "$(at --with-data '{"reconciled":"reported"}')"
eq "  ... Feature 1 reads own through the roadmap" "own roadmap" "$(pickf | jq -r '.units[0] | "\(.claim) \(.claim_via)"')"
reset_calls
eq "a dispatch goes through dispatch_check to take_milestone, which waits for the unit" take_milestone "$(at --with-data '{"choice":"dispatch","unit":"feat-1"}')"
eq "  ... having read nothing yet" 0 "$(grep -c 'issue(number' "$GH_DB.calls")"
eq "the unit reads the milestone and stops at take_milestone_write" take_milestone_write "$(at --with-data '{"unit":"Feature 1"}')"
grep -q 'powner=acme' "$GH_DB.calls" && grep -q 'pnumber=100' "$GH_DB.calls" \
    && ok "  ... one read of #101 with the roadmap's issue as its parent" || bad "  ... one read of #101 with the roadmap's issue as its parent" "$(calls)"
eq "  ... naming its add-assignee command" "gh issue edit 101 --repo acme/widgets --add-assignee coord" "$(ctx coord/take.json | jq -r .add)"
run_cmd coord/take.json add
eq "a confirmed read-back reaches dispatch" dispatch "$(at --with-data '{"write":"ran"}')"
eq "  ... #101 is the login's, and both takes are recorded" '["coord"] #100:took #101:took' "$(assignees 101) $(takes)"

echo "== 3. a stop hands the roadmap issue back =="
eq "a paused dispatch goes to wait" wait "$(at --with-data '{"dispatched":"paused","topic":"feat-1"}')"
eq "the stop holds at release_roadmap_stopped until the write lands" release_roadmap_stopped "$(at --with-data '{"event":"end"}')"
eq "  ... naming the remove-assignee command" "gh issue edit 100 --repo acme/widgets --remove-assignee coord" "$(ctx coord/release.json | jq -r .remove)"
run_cmd coord/release.json remove
eq "once the login is gone the run ends at done_stopped" done_stopped "$(at)"
eq "  ... #100 is free again and the release is recorded" '[] #100:took #101:took #100:released' "$(assignees 100) $(takes)"
keep_writes

echo "== 4. a roadmap issue already the login's is adopted =="
start take-own '["coord"]'
eq "the start goes on to reconcile" reconcile "$(at)"
eq "  ... with no write, recorded as adopted" "0 #100:adopted" "$(grep -c '^issue edit' "$GH_DB.calls") $(takes)"
keep_writes

echo "== 5. a roadmap issue held elsewhere declines the run =="
start take-held '["alice"]'
eq "the start ends at done_declined" done_declined "$(at)"
case "$(ctx failure_reason)" in *"acme/widgets#100 is held by alice"*) ok "  ... naming the holder" ;; *) bad "  ... naming the holder" "$(ctx failure_reason)" ;; esac
eq "  ... with no write" 0 "$(grep -c '^issue edit' "$GH_DB.calls")"
keep_writes

echo "== 6. a crowded roadmap take removes only the login =="
start take-crowded '[]'
eq "the start stops at take_roadmap_write" take_roadmap_write "$(at)"
run_cmd coord/take.json add
db '(.issues[] | select(.number == 100)).assignees += ["bob"]'
eq "write: ran reads both accounts and holds at release_roadmap_declined" release_roadmap_declined "$(at --with-data '{"write":"ran"}')"
run_cmd coord/release.json remove
eq "the login's removal ends the run at done_declined" done_declined "$(at)"
eq "  ... bob keeps the issue; took, crowded, released" '["bob"] #100:took #100:crowded #100:released' "$(assignees 100) $(takes)"
case "$(ctx failure_reason)" in *bob*) ok "  ... the reason names the other account" ;; *) bad "  ... the reason names the other account" "$(ctx failure_reason)" ;; esac
keep_writes

echo "== 7. a dropped write declines the run =="
start take-dropped '[]'
db '.drop_assignee_writes = true'
eq "the start stops at take_roadmap_write" take_roadmap_write "$(at)"
run_cmd coord/take.json add
eq "write: ran finds the login missing and ends at done_declined" done_declined "$(at --with-data '{"write":"ran"}')"
case "$(ctx failure_reason)" in *"Issues write permission"*) ok "  ... with the access way forward" ;; *) bad "  ... with the access way forward" "$(ctx failure_reason)" ;; esac
keep_writes

echo "== 8. a crowded milestone take is handed back =="
start take-ms-crowded '["coord"]'
at > /dev/null
eq "the run reaches pick" pick "$(at --with-data '{"reconciled":"reported"}')"
at --with-data '{"choice":"dispatch","unit":"feat-1"}' > /dev/null
eq "the unit stops at take_milestone_write" take_milestone_write "$(at --with-data '{"unit":"Feature 1"}')"
run_cmd coord/take.json add
db '(.issues[] | select(.number == 101)).assignees += ["bob"]'
eq "a crowded read-back holds at release_milestone" release_milestone "$(at --with-data '{"write":"ran"}')"
run_cmd coord/release.json remove
at > /dev/null
from_to release_milestone pick_facts && ok "  ... and once the login is gone goes on to pick_facts" || bad "  ... and once the login is gone goes on to pick_facts" "$(now_at)"
eq "  ... bob keeps #101; took, crowded, released" '["bob"] #100:adopted #101:took #101:crowded #101:released' "$(assignees 101) $(takes)"
keep_writes

echo "== 9. a milestone taken elsewhere since the pick =="
start take-ms-stale '["coord"]'
at > /dev/null
eq "the run reaches pick" pick "$(at --with-data '{"reconciled":"reported"}')"
at --with-data '{"choice":"dispatch","unit":"feat-1"}' > /dev/null
db '(.issues[] | select(.number == 101)).assignees = ["bob"]'
at --with-data '{"unit":"Feature 1"}' > /dev/null
from_to take_milestone pick_facts && ok "take_milestone reads it held and goes back to pick_facts" || bad "take_milestone reads it held and goes back to pick_facts" "$(now_at)"
eq "  ... with no write" 0 "$(grep -c '^issue edit' "$GH_DB.calls")"
keep_writes

echo "== 10. the only writes are the login's assignee edits =="
eq "every write the suite saw is an assignee edit of coord" "" "$(grep -vE '^issue edit [0-9]+ --repo acme/widgets --(add|remove)-assignee coord$' "$T/writes")"
eq "  ... and there were some" true "$([ -s "$T/writes" ] && echo true || echo false)"

echo
echo "take-release: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
