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
#  H1-H6. with held pull requests on (SHIRABE_HELD_PR=on, the held scripts
#      stood in for on a second plugin root): a free milestone's confirmed
#      take opens its draft on docs/milestone-<n> and records it in
#      coord/held.json; one another fleet's pull request holds, or a silent
#      claim, goes back to pick_facts naming the pull request with no write;
#      a roadmap issue held elsewhere declines the run; a contested open
#      hands the milestone back; a hand-back closes the recorded pull request
#      once the login is gone;
#  10. across every case that ran, the only GitHub writes are assignee edits
#      of the session's own login;
#  11. every case above is in exactly one part, and every part has a script
#      case that runs it.
#
# Needs koto, jq and git; skips itself (exit 87) without koto, which
# run-tests.sh --engine turns into a failure.
# Usage: bash skills/coordinate/scripts/take-release_engine_test.sh [takes | held | held-own]
#
# With no argument every case runs. A part runs its own cases, case 10 over
# their writes and case 11, so scripts/cases/coordinate-take-release.sh can give each part
# the whole time limit of a script case (shirabe#3145):
#   takes     1 to 9, held pull requests off
#   held      H1 to H5a, a milestone the run takes itself
#   held-own  H5b to H6, a milestone already the login's, and the hand-back
# A new case goes inside one part's block, or case 11 fails; case 10 needs a
# write in each part.
set -uo pipefail
PART=${1-}
PARTS="takes held held-own"
case "$PART" in
    ''|takes|held|held-own) ;;
    *) echo "usage: take-release_engine_test.sh [takes | held | held-own]" >&2; exit 2 ;;
esac
# in_part <part>: whether this run includes that part's cases.
in_part() { [ -z "$PART" ] || [ "$PART" = "$1" ]; }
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
# The writes across every case that ran, checked at the end.
: > "$T/writes"
keep_writes() { grep -E '^issue (edit|comment|close|reopen)|--method (POST|PATCH|PUT|DELETE)' "$GH_DB.calls" >> "$T/writes"; }
# start <name> <issue-100-assignees>: a fresh run on the roadmap with #100.
start() {
    db_init
    [ -z "${START_DB:-}" ] || db "$START_DB"
    issue 100 "$2"; issue 101 '[]'; issue 102 '[]'
    ROADMAP_TEXT=$(rm_text) seed_roadmap "$1"
    seed_record "$1"
    open_run "$1"
}

if in_part takes; then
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

echo "== 7a. a free roadmap issue the login can't assign declines the run with no write =="
START_DB='.permissions = {"acme/widgets": {"coord": "read"}}' start take-unassignable '[]'
eq "the start ends at done_declined" done_declined "$(at)"
case "$(ctx failure_reason)" in *"cannot assign issues in acme/widgets"*"assigned to @coord"*) ok "  ... saying to get the issue assigned first" ;; *) bad "  ... saying to get the issue assigned first" "$(ctx failure_reason)" ;; esac
eq "  ... with no write" 0 "$(grep -c '^issue edit' "$GH_DB.calls")"
keep_writes
START_DB='.permissions = {"acme/widgets": {"coord": "read"}}' start take-unassignable-own '["coord"]'
eq "one already assigned to the login where it can't assign is adopted" "reconcile 0 #100:adopted" "$(at) $(grep -c '^issue edit' "$GH_DB.calls") $(takes)"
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
fi

# ---- held pull requests -----------------------------------------------------
# A second plugin root whose skills/execute/scripts/held holds stand-ins for
# held-read.sh, held-open.sh and held-release.sh; everything else links to the
# repository. take-check.sh finds the held scripts beside its own directory,
# so that directory is a real one here, holding links to each script. The
# stand-ins log their arguments to $FX/calls; held-read prints $FX/read-<n>
# (holder=free when absent), held-open prints $FX/open.out and exits with
# $FX/open.rc.
if in_part held || in_part held-own; then
FX="$T/heldfx"
HP="$T/plugin-held"
mkdir -p "$FX" "$HP/skills/coordinate/scripts" "$HP/skills/execute/scripts/held"
for e in "$REPO_ROOT"/* "$REPO_ROOT"/.[a-z]*; do [ "${e##*/}" = skills ] || ln -s "$e" "$HP/${e##*/}"; done
for e in "$REPO_ROOT"/skills/*; do case "${e##*/}" in coordinate|execute) ;; *) ln -s "$e" "$HP/skills/${e##*/}" ;; esac; done
for e in "$REPO_ROOT"/skills/coordinate/*; do [ "${e##*/}" = scripts ] || ln -s "$e" "$HP/skills/coordinate/${e##*/}"; done
for e in "$REPO_ROOT"/skills/coordinate/scripts/*; do ln -s "$e" "$HP/skills/coordinate/scripts/${e##*/}"; done
for e in "$REPO_ROOT"/skills/execute/*; do [ "${e##*/}" = scripts ] || ln -s "$e" "$HP/skills/execute/${e##*/}"; done
for e in "$REPO_ROOT"/skills/execute/scripts/*; do [ "${e##*/}" = held ] || ln -s "$e" "$HP/skills/execute/scripts/${e##*/}"; done
for s in held-read held-open held-release; do
    printf '#!/usr/bin/env bash\necho "%s $*" >> "%s/calls"\n' "$s" "$FX" > "$HP/skills/execute/scripts/held/$s.sh"
done
printf 'n=${2##*#}; if [ -f "%s/read-$n" ]; then cat "%s/read-$n"; else echo holder=free; fi\n' "$FX" "$FX" >> "$HP/skills/execute/scripts/held/held-read.sh"
printf 'cat "%s/open.out"; exit "$(cat "%s/open.rc")"\n' "$FX" "$FX" >> "$HP/skills/execute/scripts/held/held-open.sh"
printf 'echo state=released\n' >> "$HP/skills/execute/scripts/held/held-release.sh"
# The roadmap's own held pull request is coordinate-roadmap-held_engine_test.sh's:
# here its four states pass, so these cases read the milestones' held
# mechanics alone.
rm -f "$HP/skills/coordinate/scripts/roadmap-held.sh"
cat > "$HP/skills/coordinate/scripts/roadmap-held.sh" <<EOS
#!/usr/bin/env bash
case "\$1" in
    take) st=roadmap_held_take w=held-off ;; check) st=roadmap_held_check w=held-off ;;
    close-out) st=roadmap_held_close w=held-off ;; hand-back) st=roadmap_hand_back w=held-clear ;;
    *) exit 64 ;;
esac
sealed=\$(bash "$REPO_ROOT/skills/coordinate/scripts/coord-log.sh" seal --session "\$3" --state "\$st" --token "\$w") || exit 2
# --verdict is the command gates' form: route the token as the real script does.
[ "\${4-}" = --verdict ] || { printf '%s\n' "\$sealed"; exit 0; }
exec bash "$REPO_ROOT/skills/coordinate/scripts/coord-verdict.sh" --session "\$3" --state "\$st" --capture "\$sealed"
EOS
chmod +x "$HP/skills/coordinate/scripts/roadmap-held.sh"
held_calls() { grep -c -- "$1" "$FX/calls"; }
# held_start <name> <issue-100-assignees>: start, on the held plugin root.
held_start() {
    rm -f "$FX"/read-* "$FX/calls"; : > "$FX/calls"
    printf 'pr=acme/widgets#201\nurl=https://github.com/acme/widgets/pull/201\nstate=held\n' > "$FX/open.out"; echo 0 > "$FX/open.rc"
    local pr0=$PR ps0=$PS
    PR=$HP PS=$HP/skills/coordinate/scripts
    start "$@"
    PR=$pr0 PS=$ps0
}
# to_milestone_write: from a started run, on to take_milestone_write for #101.
to_milestone_write() {
    at > /dev/null
    at --with-data '{"reconciled":"reported"}' > /dev/null
    at --with-data '{"choice":"dispatch","unit":"feat-1"}' > /dev/null
    at --with-data '{"unit":"Feature 1"}'
}
export SHIRABE_HELD_PR=on
fi

if in_part held; then
echo "== H1. held=on: a free milestone opens its held pull request at the take =="
held_start held-free '["coord"]'
eq "the unit stops at take_milestone_write" take_milestone_write "$(to_milestone_write)"
eq "  ... held-read read the roadmap's issue and the milestone" "1 1" "$(held_calls "^held-read --issue acme/widgets#100 --session $S$") $(held_calls "^held-read --issue acme/widgets#101 --session $S$")"
eq "  ... and nothing is opened before the assignment is written" 0 "$(held_calls '^held-open')"
run_cmd coord/take.json add
eq "a confirmed read-back opens the draft and reaches dispatch" dispatch "$(at --with-data '{"write":"ran"}')"
eq "  ... held-open ran once, on the milestone's branch" 1 "$(held_calls "^held-open --issue acme/widgets#101 --branch docs/milestone-101 --next-name --session $S$")"
eq "  ... and coord/held.json maps the issue to its pull request" '{"acme/widgets#101":"acme/widgets#201"}' "$(ctx coord/held.json | jq -c .)"
keep_writes

echo "== H2. held=on: a milestone another fleet's pull request holds =="
held_start held-other '["coord"]'
printf 'holder=other\npr=acme/widgets#7 class=cant-tell silent=no\n' > "$FX/read-101"
to_milestone_write > /dev/null
from_to take_milestone pick_facts && ok "take_milestone reads it held and goes back to pick_facts" || bad "take_milestone reads it held and goes back to pick_facts" "$(now_at)"
case "$(ctx failure_reason)" in *"acme/widgets#101 is held by acme/widgets#7, and this run can't tell whether that pull request is its own"*"; next: "*) ok "  ... naming the pull request, and saying the run can't tell whose it is" ;; *) bad "  ... naming the pull request, and saying the run can't tell whose it is" "$(ctx failure_reason)" ;; esac
eq "  ... with no write and nothing opened" "0 0" "$(grep -c '^issue edit' "$GH_DB.calls") $(held_calls '^held-open')"
keep_writes

echo "== H3. held=on: a silent claim goes to a person =="
held_start held-silent '["coord"]'
printf 'holder=other\npr=acme/widgets#7 class=other silent=yes\n' > "$FX/read-101"
to_milestone_write > /dev/null
from_to take_milestone pick_facts && ok "take_milestone goes back to pick_facts" || bad "take_milestone goes back to pick_facts" "$(now_at)"
case "$(ctx failure_reason)" in *"acme/widgets#7, which is silent; next: a person checks acme/widgets#7"*) ok "  ... the reason asks a person to look" ;; *) bad "  ... the reason asks a person to look" "$(ctx failure_reason)" ;; esac
eq "  ... nothing written, opened or closed" "0 0 0" "$(grep -c '^issue edit' "$GH_DB.calls") $(held_calls '^held-open') $(held_calls '^held-release')"
keep_writes

echo "== H4. held=on: a roadmap issue held elsewhere declines the run =="
held_start held-roadmap '[]'
printf 'holder=other\npr=acme/widgets#8 class=cant-tell silent=no\n' > "$FX/read-100"
eq "the start ends at done_declined" done_declined "$(at)"
case "$(ctx failure_reason)" in *"acme/widgets#100 is held by acme/widgets#8, and this run can't tell whether that pull request is its own"*) ok "  ... naming the pull request, and saying the run can't tell whose it is" ;; *) bad "  ... naming the pull request, and saying the run can't tell whose it is" "$(ctx failure_reason)" ;; esac
eq "  ... with no write" 0 "$(grep -c '^issue edit' "$GH_DB.calls")"
keep_writes

echo "== H5. held=on: a contested open hands the milestone back =="
held_start held-contested '["coord"]'
printf 'contested=docs/milestone-101\nnext=docs/milestone-101 is on origin and no pull request of this fleet holds it; a person checks who holds it\n' > "$FX/open.out"; echo 3 > "$FX/open.rc"
to_milestone_write > /dev/null
run_cmd coord/take.json add
eq "an open that exits 3 holds at release_milestone" release_milestone "$(at --with-data '{"write":"ran"}')"
case "$(ctx failure_reason)" in *"the branch is contested"*) ok "  ... the reason says the branch is contested" ;; *) bad "  ... the reason says the branch is contested" "$(ctx failure_reason)" ;; esac
run_cmd coord/release.json remove
at > /dev/null
from_to release_milestone pick_facts && ok "  ... and once the login is gone goes on to pick_facts" || bad "  ... and once the login is gone goes on to pick_facts" "$(now_at)"
eq "  ... nothing to close: no pull request was opened" 0 "$(held_calls '^held-release')"
keep_writes

echo "== H5a. held=on: a milestone yielded to the login's own other session keeps the login =="
held_start held-same-login '["coord"]'
printf 'yielded_to=acme/widgets#150\nlogin=keep\nnext=acme/widgets#150 holds acme/widgets#101; take another unit\n' > "$FX/open.out"; echo 4 > "$FX/open.rc"
to_milestone_write > /dev/null
run_cmd coord/take.json add
at --with-data '{"write":"ran"}' > /dev/null
from_to release_milestone pick_facts && ok "the run passes release_milestone on its own" || bad "the run passes release_milestone on its own" "$(now_at)"
eq "  ... with no command that removes the login" "" "$(ctx coord/release.json | jq -r '.remove // empty')"
eq "  ... the login still assigned, recorded as kept" '["coord"] #100:adopted #101:took #101:kept' "$(assignees 101) $(takes)"
case "$(ctx failure_reason)" in *"it yielded to acme/widgets#150"*) ok "  ... the reason names the winner" ;; *) bad "  ... the reason names the winner" "$(ctx failure_reason)" ;; esac
keep_writes
fi

if in_part held-own; then
# own_milestone: #101 is already the login's, as a person left it.
own_milestone() { db '(.issues[] | select(.number == 101)).assignees = ["coord"]'; }

echo "== H5b. held=on: a milestone already the login's that nothing holds gets its held pull request =="
held_start held-own-free '["coord"]'
own_milestone
eq "it reaches dispatch with no write to make" "dispatch 0" "$(to_milestone_write) $(grep -c '^issue edit' "$GH_DB.calls")"
eq "  ... held-open ran once, on the milestone's branch" 1 "$(held_calls "^held-open --issue acme/widgets#101 --branch docs/milestone-101 --next-name --session $S$")"
eq "  ... coord/held.json maps the issue to its pull request" '{"acme/widgets#101":"acme/widgets#201"}' "$(ctx coord/held.json | jq -c .)"
eq "  ... and the assignment is recorded as adopted" "#100:adopted #101:adopted" "$(takes)"
keep_writes

echo "== H5c. held=on: one this fleet's pull request holds gets no second =="
held_start held-own-mine '["coord"]'
own_milestone
printf 'holder=mine\npr=acme/widgets#201 class=mine silent=no\n' > "$FX/read-101"
eq "it reaches dispatch, and nothing is opened" "dispatch 0" "$(to_milestone_write) $(held_calls '^held-open')"
keep_writes

echo "== H5d. held=on: an open lost to another session leaves the assignment =="
held_start held-own-lost '["coord"]'
own_milestone
printf 'yielded_to=acme/widgets#150\nlogin=keep\nnext=acme/widgets#150 holds acme/widgets#101; take another unit\n' > "$FX/open.out"; echo 4 > "$FX/open.rc"
to_milestone_write > /dev/null
from_to take_milestone pick_facts && ok "take_milestone goes back to pick_facts" || bad "take_milestone goes back to pick_facts" "$(now_at)"
case "$(ctx failure_reason)" in *"it yielded to acme/widgets#150"*) ok "  ... the reason names the winner" ;; *) bad "  ... the reason names the winner" "$(ctx failure_reason)" ;; esac
eq "  ... the login still assigned, nothing recorded for a release" '["coord"] #100:adopted' "$(assignees 101) $(takes)"
keep_writes

echo "== H5e. held=on: an open that failed partway is finished by the next tick =="
held_start held-own-retry '["coord"]'
own_milestone
printf 'next=run held-open.sh again\n' > "$FX/open.out"; echo 2 > "$FX/open.rc"
eq "the failed open holds at take_milestone" take_milestone "$(to_milestone_write)"
# The pull request is open by now, so the issue reads as this fleet's.
printf 'holder=mine\npr=acme/widgets#201 class=mine silent=no\n' > "$FX/read-101"
printf 'pr=acme/widgets#201\nurl=https://github.com/acme/widgets/pull/201\nstate=held\n' > "$FX/open.out"; echo 0 > "$FX/open.rc"
eq "the next tick reaches dispatch" dispatch "$(at --with-data '{"unit":"Feature 1"}')"
eq "  ... with the pull request in coord/held.json" '{"acme/widgets#101":"acme/widgets#201"}' "$(ctx coord/held.json | jq -c .)"
keep_writes

echo "== H5f. held=off: a milestone already the login's goes to dispatch as before =="
SHIRABE_HELD_PR=off
held_start held-own-off '["coord"]'
own_milestone
eq "it reaches dispatch, and no held script runs" "dispatch 0" "$(to_milestone_write) $(held_calls '^held-')"
SHIRABE_HELD_PR=on
keep_writes

echo "== H6. held=on: a hand-back closes the held pull request =="
held_start held-release '["coord"]'
to_milestone_write > /dev/null
printf '{"acme/widgets#101":"acme/widgets#201"}' > "$T/held.json"
(cd "$WD" && koto context add "$S" coord/held.json --from-file "$T/held.json" > /dev/null 2>&1)
run_cmd coord/take.json add
db '(.issues[] | select(.number == 101)).assignees += ["bob"]'
eq "a crowded read-back holds at release_milestone" release_milestone "$(at --with-data '{"write":"ran"}')"
eq "  ... nothing closed while the login is assigned" 0 "$(held_calls '^held-release')"
run_cmd coord/release.json remove
at > /dev/null
eq "  ... the login's removal closes the held pull request once" 1 "$(held_calls "^held-release --pr acme/widgets#201 --session $S$")"
keep_writes
fi
unset SHIRABE_HELD_PR

echo "== 10. the only writes are the login's assignee edits =="
eq "every write the suite saw is an assignee edit of coord" "" "$(grep -vE '^issue edit [0-9]+ --repo acme/widgets --(add|remove)-assignee coord$' "$T/writes")"
eq "  ... and there were some" true "$([ -s "$T/writes" ] && echo true || echo false)"

echo "== 11. every case is in exactly one part =="
# part_faults <suite> <case-script>: one line per case that isn't in exactly
# one part, and per part with no case or no arm in the case script. A part's
# cases sit between `if in_part <part>; then` and the `fi` at the start of a
# line; a case is an `echo "== <label>. ` line, or a run started at the start
# of a line. Cases 10 and 11 run in every part.
part_faults() {
    awk -v parts="$PARTS" '
        BEGIN { n = split(parts, p, " "); for (i = 1; i <= n; i++) known[p[i]] = 1 }
        /^if in_part [a-z-]+; then$/ {
            if (block != "") print "line " NR ": a part inside another"
            block = $3; sub(/;$/, "", block)
            if (!(block in known)) print "line " NR ": no such part: " block
            next
        }
        /^if .*in_part/ { block = "several parts"; next }
        /^if / && !/fi$/ { inner++; next }
        /^fi$/ { if (inner > 0) inner--; else block = ""; next }
        /^[ \t]*echo "== / {
            label = $3
            if (label == "10." || label == "11.") next
            if (label in seen) print "case " label " is there twice"
            seen[label] = 1
            if (block in known) cases[block]++; else print "case " label " is in no one part"
            next
        }
        /^(START_DB=.* )?(held_)?start [a-z]/ { if (!(block in known)) print "line " NR ": a run in no one part" }
        END { for (i = 1; i <= n; i++) if (!cases[p[i]]) print "part " p[i] " has no case" }
    ' "$1"
    local p
    for p in $PARTS; do
        grep -q "^    $p) exec bash \"\$SUITE\" $p ;;\$" "$2" || echo "part $p has no arm in the case script"
    done
}
SUITE_SRC="$HERE/take-release_engine_test.sh"
CASE_SRC="$REPO_ROOT/scripts/cases/coordinate-take-release.sh"
eq "every case is in exactly one part, and every part has its arm" "" "$(part_faults "$SUITE_SRC" "$CASE_SRC")"
# made_up <label> <want> <line to insert after> <text>: the fault a made-up
# case, put into a copy of this file, is reported with.
made_up() {
    awk -v after="$3" -v text="$4" '{ print } $0 == after { print text }' "$SUITE_SRC" > "$T/made-up.sh"
    eq "$1" "$2" "$(part_faults "$T/made-up.sh" "$CASE_SRC" | sed 's/^line [0-9]*/line N/')"
}
made_up "  ... a made-up case outside every part is named" "case X9. is in no one part" "unset SHIRABE_HELD_PR" 'echo "== X9. made up =="'
made_up "  ... and so is one in the block two parts share" "case X9. is in no one part" 'FX="$T/heldfx"' 'echo "== X9. made up =="'
made_up "  ... one that is in two parts" "case H1. is there twice" "own_milestone() { db '(.issues[] | select(.number == 101)).assignees = [\"coord\"]'; }" 'echo "== H1. made up =="'
made_up "  ... one in a part the suite doesn't know" "line N: no such part: other
case X9. is in no one part" "unset SHIRABE_HELD_PR" 'if in_part other; then\necho "== X9. made up =="\nfi'
made_up "  ... and a run with no heading outside every part" "line N: a run in no one part" "unset SHIRABE_HELD_PR" "held_start made-up '[]'"
grep -v '^    held-own) ' "$CASE_SRC" > "$T/made-up-case.sh"
eq "  ... a part the case script has no arm for is named" "part held-own has no arm in the case script" "$(part_faults "$SUITE_SRC" "$T/made-up-case.sh")"

echo
echo "take-release: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
