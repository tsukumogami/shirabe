#!/usr/bin/env bash
# coordinate-fleet_engine_test.sh -- a coordinator's run has a fleet id from
# its start, so it can take its roadmap through the real held scripts, and a
# run that continues another keeps its fleet.
#
# Nothing is stood in for but GitHub: coordinate-open.sh, roadmap-held.sh,
# held-open.sh, held-read.sh and held-release.sh are the shipped ones, koto is
# the real one, and the held branches go to a bare repository on this disk,
# written from a checkout (git push) and through GitHub's git data API, which
# the held/ stand-in serves from the same repository.
#
# Covered:
#   F1. a fresh manager takes its roadmap: the start recorded a fleet id, and
#       the take opens the roadmap's held pull request and records it;
#   F2. after a hand-back, a run of another fleet, with an empty record, takes
#       the same roadmap;
#   F3. a run that carries the earlier one's record keeps its fleet id and
#       coord/held.json, and its take keeps the pull request, opening none;
#   F4. so does a run that takes a live one over, and resuming it changes
#       neither;
#   F5. a predecessor with no fleet id leaves its successor a new one;
#   F6. a milestone whose issue is already the login's and that nothing holds
#       gets its held pull request before the run reaches dispatch;
#   F7. with the setting off, the start's output is the same, the run holds no
#       fleet id, and the take opens nothing.
#
# Needs koto, jq and git; skips itself (exit 87) without one, which
# run-tests.sh --engine turns into a failure.
# Usage: bash skills/coordinate/scripts/coordinate-fleet_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"
. "$HERE/testdata/takeover-flags.sh"

HELD="$REPO_ROOT/skills/execute/scripts/held"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export HELD_RETRY_DELAY=0 SHIRABE_HELD_PR=on
A_ID=$(printf '%s-0000-4000-8000-%012d' aaaaaaaa 1)
B_ID=$(printf '%s-0000-4000-8000-%012d' bbbbbbbb 2)
export DC_CLAUDE_HOME="$T/claude" CLAUDE_CODE_SESSION_ID=$A_ID
# B's name, which the record's coordinator row doesn't name: A drives the run.
mkdir -p "$DC_CLAUDE_HOME/jobs/job-b"
jq -n --arg s "$B_ID" '{sessionId: $s, name: "coord-b", state: "working"}' > "$DC_CLAUDE_HOME/jobs/job-b/state.json"

# origin_for <name> <local|api>: the held scripts' GitHub for one roadmap, a
# bare repository with a main commit and issue #100. With `local` the working
# directory is a checkout of the target, so the branch is pushed; with `api`
# it isn't, so the branch is written through the git data API.
origin_for() {
    ORIGIN="$T/$1.git" HDB="$T/$1.db.json"
    git init -q --bare -b main "$ORIGIN"
    (cd "$T/work" && git commit -q --allow-empty -m initial && git push -q "$ORIGIN" HEAD:refs/heads/main) || return 1
    : > "$HDB.calls"; : > "$HDB.writes"
    jq -n --arg o "$ORIGIN" --arg h "$2" '{login: "coord", now: "2026-01-01T00:00:00Z",
        here: (if $h == "local" then "acme/widgets" else null end), next_pr: 200, origins: {"acme/widgets": $o},
        repos: {"acme/widgets": {default_branch: "main"}},
        issues: {"acme/widgets#100": {title: "Roadmap", assignees: ["coord"], parent: null}},
        prs: [], branches: {}, commits: {}, race: [], fail: []}' > "$HDB"
}
# as_held <command...>: a command run from the run's directory against that
# GitHub. The checkout's origin is the bare repository only while it runs: a
# start reads the host from it.
as_held() {
    (cd "$WD" && git remote set-url origin "$ORIGIN" \
        && PATH="$HELD/testdata:$PATH" GH_DB="$HDB" "$@" > "$T/held.out" 2> "$T/held.err"
     rc=$?; git remote set-url origin https://github.com/acme/widgets.git; exit $rc)
}
# take: roadmap-held.sh take as roadmap_held_take runs it, start-check.sh's
# key (the roadmap's issue) already in the run.
take() {
    printf 'acme/widgets#100' > "$T/rmi"
    ctx_add "$S" coord/roadmap_issue "$T/rmi"
    as_held bash "$PS/roadmap-held.sh" take --session "$S"
}
ctx() { (cd "$WD" && koto context get "$1" "$2" 2> /dev/null); }
ctx_add() { (cd "$WD" && koto context add "$1" "$2" --from-file "$3" > /dev/null); }
fleet() { ctx "$1" fleet_id; }
held_line() { sed -n "s/^$1=//p" "$T/held.out"; }
held_map() { ctx "$1" coord/held.json | jq -r '.["acme/widgets#100"] // empty' 2> /dev/null; }
creates() { grep -c '^pr create' "$HDB.calls"; }
why() { tr '\n' ' ' < "$T/held.out"; tr '\n' ' ' < "$T/held.err"; }
is_id() { [[ $1 =~ ^[0-9a-f]{32}$ ]]; }
# start <name> <claude id>: one start of <name>'s roadmap by that session.
start() { export CLAUDE_CODE_SESSION_ID=$2; sleep 1; open_run "$1"; }
# live_run <name>: a run by A holding its record and its roadmap. It is driven
# to reconcile with the setting off, and takes the roadmap with it on.
live_run() {
    seed_roadmap "$1"; seed_record "$1"
    origin_for "$1" api && start "$1" "$A_ID" || { bad "$1: the first run opens" "$(cat "$T/open.err")"; return 1; }
    [ "$(SHIRABE_HELD_PR=off at)" = reconcile ] || { bad "$1: the first run reconciles" "$(now_at) $(cat "$T/tick.err")"; return 1; }
    take && [ "$(held_line held)" = taken ] || { bad "$1: the first run holds its roadmap" "$(why)"; return 1; }
    FIRST=$S FIRST_FLEET=$(fleet "$S")
}

for way in local api; do
    echo "== F1, F2. a fresh manager takes its roadmap, and another after a hand-back ($way) =="
    seed_roadmap "fresh-$way"; origin_for "fresh-$way" "$way"
    if start "fresh-$way" "$A_ID"; then
        ONE=$S ONE_FLEET=$(fleet "$S")
        is_id "$ONE_FLEET" && ok "$way: the start records a fleet id" || bad "$way: the start records a fleet id" "[$ONE_FLEET]"
        take; eq "$way: the fresh manager takes its roadmap" "0 taken acme/widgets#200" "$? $(held_line held) $(held_line pr)"
        [ "$(held_line held)" = taken ] || why
        eq "$way:   ... the branch is on origin, changing no file" 0 \
            "$(git -C "$ORIGIN" diff --quiet main refs/heads/docs/roadmap-100 2> /dev/null; echo $?)"
        eq "$way:   ... coord/held.json and the fleet's record name it" "acme/widgets#200 held" \
            "$(held_map "$S") $( (cd "$WD" && koto context get "fleet-$ONE_FLEET" held/acme/widgets/200.json 2> /dev/null) | jq -r .state)"
        as_held bash "$HELD/held-release.sh" --pr acme/widgets#200 --session "$S"
        eq "$way: the hand-back closes it, its branch left on origin" "0 released CLOSED" \
            "$? $(held_line state) $(jq -r '.prs[0].state' "$HDB")"
        git -C "$ORIGIN" rev-parse -q --verify refs/heads/docs/roadmap-100 > /dev/null \
            && ok "$way:   ... branch there" || bad "$way:   ... branch there" "gone"
        if start "fresh-$way" "$B_ID"; then
            [ "$S" != "$ONE" ] && is_id "$(fleet "$S")" && [ "$(fleet "$S")" != "$ONE_FLEET" ] \
                && ok "$way: a run that continues nothing is another fleet" || bad "$way: a run that continues nothing is another fleet" "$S $(fleet "$S")"
            take; eq "$way: it takes the handed-back roadmap with an empty record" "0 taken acme/widgets#201" "$? $(held_line held) $(held_line pr)"
        else bad "$way: the second run opens" "$(cat "$T/open.err")"; fi
    else bad "$way: the fresh run opens" "$(cat "$T/open.err")"; fi
done

echo "== F3. a run that carries the record keeps the fleet =="
if live_run carried; then
    koto cancel "$FIRST" > /dev/null 2>&1
    start carried "$A_ID"
    grep -qx "carried=$FIRST" <<< "$OPEN_OUT" && ok "the next start carries the run" || bad "the next start carries the run" "$OPEN_OUT $(cat "$T/open.err")"
    eq "  ... keeping its fleet id" "$FIRST_FLEET" "$(fleet "$S")"
    eq "  ... and the pull request it holds the roadmap through" "acme/widgets#200" "$(held_map "$S")"
    take; eq "  ... and its take keeps that pull request, opening none" "0 taken acme/widgets#200 1" "$? $(held_line held) $(held_line pr) $(creates)"
fi

echo "== F4. a run that takes a live one over keeps the fleet =="
if needs_takeover "F4: the takeover" && live_run takeover; then
    start takeover "$B_ID"
    eq "another session's start takes the live run over" "continued $FIRST" \
        "$(sed -n 's/^outcome=//p' <<< "$OPEN_OUT") $(sed -n 's/^predecessor=//p' <<< "$OPEN_OUT")"
    eq "  ... keeping its fleet id" "$FIRST_FLEET" "$(fleet "$S")"
    eq "  ... and the pull request it holds the roadmap through" "acme/widgets#200" "$(held_map "$S")"
    take; eq "  ... and its take keeps that pull request, opening none" "0 taken acme/widgets#200 1" "$? $(held_line held) $(held_line pr) $(creates)"
    NEXT=$S
    start takeover "$B_ID"
    eq "the same session's next start resumes it, the fleet unchanged" "$NEXT resumed $FIRST_FLEET" \
        "$S $(sed -n 's/^outcome=//p' <<< "$OPEN_OUT") $(fleet "$S")"
    as_held bash "$HELD/held-release.sh" --pr acme/widgets#200 --session "$S"
    eq "  ... and it can hand the roadmap back" "0 released" "$? $(held_line state)"
fi

echo "== F5. a predecessor with no fleet id =="
if live_run bare; then
    (cd "$WD" && koto context remove "$FIRST" fleet_id > /dev/null && koto cancel "$FIRST" > /dev/null 2>&1)
    start bare "$A_ID"
    is_id "$(fleet "$S")" && [ "$(fleet "$S")" != "$FIRST_FLEET" ] && ok "the run that carries it gets its own" \
        || bad "the run that carries it gets its own" "[$(fleet "$S")] $(cat "$T/open.err")"
fi

echo "== F6. a milestone already assigned to the login =="
# The claim read has its own suites and its own GitHub stand-in; here it says
# the issue is already the login's.
cat > "$T/unit-claim" <<'EOS'
#!/usr/bin/env bash
printf 'verdict=take-own\nissue=acme/widgets#101\nlogin=coord\nclaim=own\n'
EOS
chmod +x "$T/unit-claim"
db '.issues += [100, 101, 102 | {repo: "acme/widgets", number: ., title: "i", body: "", state: "open", author: "alice", editor: null, assignees: ["coord"]}]'
ROADMAP_TEXT=$(roadmap_text Active | awk 'NR == 2 { print "issue: acme/widgets#100" } { print }') seed_roadmap own
seed_record own; origin_for own api
jq '.issues["acme/widgets#101"] = {title: "Milestone", assignees: ["coord"], parent: "acme/widgets#100"}' "$HDB" > "$HDB.new" && mv "$HDB.new" "$HDB"
if start own "$A_ID"; then
    (   export SHIRABE_HELD_PR=off
        at > /dev/null; at --with-data '{"reconciled":"reported"}' > /dev/null
        at --with-data '{"choice":"dispatch","unit":"feat-1"}' > /dev/null )
    eq "the run stops at take_milestone for the unit" take_milestone "$(now_at)"
    UNIT_CLAIM_BIN="$T/unit-claim" as_held koto next "$S" --with-data '{"unit":"Feature 1"}' --no-cleanup
    eq "the unit reaches dispatch" dispatch "$(now_at)"
    eq "  ... with one draft open, closing the milestone's issue" "1 true OPEN yes" \
        "$(creates) $(jq -r '.prs[0] | "\(.isDraft) \(.state) \(if (.body | contains("#101")) then "yes" else "no" end)"' "$HDB")"
    eq "  ... recorded in coord/held.json" "acme/widgets#200" "$(ctx "$S" coord/held.json | jq -r '.["acme/widgets#101"] // empty')"
    eq "  ... and the assignment as adopted" adopted "$(ctx "$S" coord/takes.json | jq -r '[.[] | select(.issue == "acme/widgets#101")] | last | .action')"
else bad "the run opens" "$(cat "$T/open.err")"; fi

echo "== F7. the setting off =="
unset SHIRABE_HELD_PR
seed_roadmap off; origin_for off api
if start off "$A_ID"; then
    eq "the start prints no fleet line" "" "$(grep -i fleet <<< "$OPEN_OUT")$(grep -i 'fleet id' "$T/open.err")"
    (cd "$WD" && koto context exists "$S" fleet_id > /dev/null 2>&1) && bad "  ... and records no fleet id" "$(fleet "$S")" || ok "  ... and records no fleet id"
    take; eq "the take opens nothing" "0 off 0" "$? $(held_line held) $(creates)"
else bad "the run opens with the setting off" "$(cat "$T/open.err")"; fi

echo
echo "coordinate-fleet engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
