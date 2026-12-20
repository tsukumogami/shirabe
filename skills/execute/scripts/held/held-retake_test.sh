#!/usr/bin/env bash
# held-retake_test.sh -- a unit handed back, or lost in a race, can be taken
# again although its branch is still on origin.
#
# The real held-open.sh, held-release.sh and held-take.sh run over a local
# bare origin, through both ways held-open.sh writes: a checkout of the
# issue's repository, and GitHub's git data API (testdata/gh reads and writes
# the same bare repository). The koto stand-in holds two fleets' records. No
# case touches GitHub.
#
# Covered:
#   released      a released roadmap and milestone is taken by another fleet
#                 with an empty record, and by the same fleet, on the same
#                 branch name; the old tip stays in the new branch's history
#   withdrawn     a branch left by a lost race is taken the same way
#   real commits  a leftover with commits is never written: --next-name opens
#                 on <branch>-2, then -3; without it the take stops with the
#                 steps to go on, and goes on once HEAD contains the commits
#   not proven    a branch no closed pull request ends at, or with an open
#                 one, stays contested and untouched, and next= says exactly
#                 what to do
#   races         two fleets take one handed-back unit at once, on the old
#                 branch and on the next name: one holds it, the other yields
#   just pushed   a branch whose pull request isn't open yet is never read as
#                 a leftover
#   recovery      a take that died after its pending entry finishes
#   a short #n    held-take.sh reads #n as this checkout's repository
#
# Usage: held-retake_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq and git. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
. "$HERE/held-testlib.sh"

PASS=0
FAIL=0
check() { # check <name> <condition>
    if eval "$2"; then
        PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"
    else
        FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      out=[%s] rc=%s err=[%s]\n' "$1" "$OUT" "$RC" "$(tr '\n' ' ' <"$CASE/err")"
    fi
}
has() { grep -qxF -- "$1" <<<"$OUT"; }
one_next() { [ "$(grep -c '^next=' <<<"$OUT")" -eq 1 ]; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "FAIL: git is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-retake-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN"
held_koto_stub "$BIN"
# git runs $PUSH_HOOK once, just before the first push.
REAL_GIT=$(command -v git)
cat >"$BIN/git" <<STUB
#!/usr/bin/env bash
if [ "\${1-}" = push ] && [ -n "\${PUSH_HOOK-}" ]; then
    hook="\$PUSH_HOOK"
    unset PUSH_HOOK
    bash "\$hook" </dev/null >/dev/null 2>&1
fi
exec "$REAL_GIT" "\$@"
STUB
chmod +x "$BIN/git"
export PATH="$HERE/testdata:$BIN:$PATH"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_NOSYSTEM=1 HELD_RETRY_DELAY=0 SHIRABE_HELD_PR=on
A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
export HELD_NOW=1767225600 # 2026-01-01T00:00:00Z

# new_case <name> <local|api> -- a bare origin, a clone of it, and issue
# o/r#5. `here` decides which way held-open.sh writes.
new_case() {
    CASE="$WORK/$1" OUT="" RC=0
    mkdir -p "$CASE"
    export KST="$CASE/koto" GH_DB="$CASE/db.json"
    : >"$GH_DB.calls"; : >"$GH_DB.writes"; : >"$CASE/err"
    git init -q --bare -b main "$CASE/origin.git"
    git init -q -b main "$CASE/clone"
    echo base >"$CASE/clone/base"
    git -C "$CASE/clone" add base
    git -C "$CASE/clone" commit -q -m initial
    git -C "$CASE/clone" remote add origin "$CASE/origin.git"
    git -C "$CASE/clone" push -q origin main
    jq -n --arg o "$CASE/origin.git" --arg h "$2" '{login: "octo", now: "2026-01-01T00:00:00Z",
        here: (if $h == "local" then "o/r" else null end), next_pr: 20, origins: {"o/r": $o},
        repos: {"o/r": {default_branch: "main"}},
        issues: {"o/r#5": {title: "Roadmap", assignees: [], parent: null}},
        prs: [], branches: {}, commits: {}, race: [], fail: []}' >"$GH_DB"
}
db() { jq "$@" "$GH_DB" >"$GH_DB.n" && mv "$GH_DB.n" "$GH_DB"; }
run() { # run <script> <args...> -- from the case's clone
    local s="$1"; shift
    RC=0
    OUT=$(cd "$CASE/clone" && bash "$HERE/$s" "$@" 2>"$CASE/err") || RC=$?
}
open() { run held-open.sh --issue o/r#5 --branch "$BR" "$@"; }
tip() { git -C "$CASE/origin.git" rev-parse -q --verify "refs/heads/$1"; }
in_history() { git -C "$CASE/origin.git" merge-base --is-ancestor "$1" "refs/heads/$2"; }
state_of() { jq -r .state "$KST/sessions/fleet-$1/ctx/held/o/r/$2.json" 2>/dev/null; }
creates() { grep -c '^pr create' "$GH_DB.calls"; }
# add_commit <branch> <file> -- one real commit pushed to origin's branch
add_commit() {
    git -C "$CASE/clone" fetch -q origin "refs/heads/$1"
    git -C "$CASE/clone" worktree add -q --detach "$CASE/wt-$2" FETCH_HEAD
    echo "$2" >"$CASE/wt-$2/$2"
    git -C "$CASE/wt-$2" add "$2"
    git -C "$CASE/wt-$2" commit -q -m "docs: add $2"
    git -C "$CASE/wt-$2" push -q origin "HEAD:refs/heads/$1"
}
forced() { grep -qE -- '--force|force=true' "$GH_DB.calls"; }

# --- released, then taken again -------------------------------------------

for way in local api; do
    for unit in roadmap milestone; do
        BR="docs/$unit-5"
        new_case "release-$way-$unit" "$way"
        open --fleet "$A"
        check "$way $unit: the first take opens on $BR" '[ "$RC" = 0 ] && has "pr=o/r#20"'
        OLD=$(tip "$BR")
        run held-release.sh --pr o/r#20 --fleet "$A"
        check "$way $unit: the hand-back closes it and leaves the branch" '[ "$RC" = 0 ] && has state=released && [ "$(tip "$BR")" = "$OLD" ]'
        open --fleet "$B"
        check "$way $unit: another fleet with an empty record takes it" '[ "$RC" = 0 ] && has "pr=o/r#21" && has state=held && [ "$(state_of "$B" 21)" = held ]'
        check "$way $unit: on the same branch, whose old tip stays in its history" '[ "$(tip "$BR")" != "$OLD" ] && in_history "$OLD" "$BR"'
        check "$way $unit: the branch changes no file against main" 'git -C "$CASE/origin.git" diff --quiet main "refs/heads/$BR"'
        check "$way $unit: nothing was forced" '! forced'
        run held-release.sh --pr o/r#21 --fleet "$B"
        open --fleet "$B"
        check "$way $unit: the same fleet takes it again after its own hand-back" '[ "$RC" = 0 ] && has "pr=o/r#22" && [ "$(state_of "$B" 22)" = held ]'
        open --fleet "$A"
        check "$way $unit: while it is held, the first fleet is refused" '[ "$RC" = 3 ] && one_next'
    done
done

# main moved on between the hand-back and the next take.
for way in local api; do
    BR=docs/roadmap-5
    new_case "moved-$way" "$way"
    open --fleet "$A"; OLD=$(tip "$BR")
    run held-release.sh --pr o/r#20 --fleet "$A"
    add_commit main later
    open --fleet "$B"
    check "$way: a leftover behind main is taken, and undoes nothing on main" '[ "$RC" = 0 ] && in_history "$OLD" "$BR" &&
        [ -z "$(git -C "$CASE/origin.git" diff --name-only "main...refs/heads/$BR")" ]'
done

# --- a lost race leaves its branch -----------------------------------------

for way in local api; do
    BR=docs/milestone-5
    new_case "withdrawn-$way" "$way"
    db '.race = [{repo: "o/r", number: 19, state: "OPEN", author: "octo", baseRefName: "main", headRefName: "feature/19", closes: ["o/r#5"]}]'
    open --fleet "$A"
    check "$way: the loser withdraws" '[ "$RC" = 4 ] && has state=withdrawn && has "yielded_to=o/r#19"'
    db '.prs |= map(if .number == 19 then .state = "CLOSED" else . end)'
    open --fleet "$B"
    check "$way: once the winner is closed, another fleet takes the unit on the loser's branch name" '[ "$RC" = 0 ] && has "pr=o/r#21" && [ -n "$(tip "$BR")" ]'
done

# --- a leftover with real commits ------------------------------------------

for way in local api; do
    BR=docs/roadmap-5
    new_case "work-$way" "$way"
    open --fleet "$A"
    add_commit "$BR" notes
    run held-release.sh --pr o/r#20 --fleet "$A"
    OLD=$(tip "$BR")
    open --fleet "$B"
    check "$way: without --next-name a leftover with commits stops the take" '[ "$RC" = 3 ] && has "contested=$BR" && one_next && [ "$(creates)" = 1 ]'
    check "$way: and next= names the closed pull request and the steps" 'grep -q "^next=.*o/r#20.*git merge FETCH_HEAD" <<<"$OUT"'
    open --fleet "$B" --next-name
    check "$way: with --next-name the take opens on $BR-2" '[ "$RC" = 0 ] && has "pr=o/r#21" && [ -n "$(tip "$BR-2")" ]'
    check "$way: the branch with commits is untouched" '[ "$(tip "$BR")" = "$OLD" ]'
    add_commit "$BR-2" more
    run held-release.sh --pr o/r#21 --fleet "$B"
    open --fleet "$A" --next-name
    check "$way: the next take opens on $BR-3" '[ "$RC" = 0 ] && [ -n "$(tip "$BR-3")" ] && [ "$(tip "$BR")" = "$OLD" ]'
    check "$way: nothing was forced" '! forced'
done

BR=feature/5-export
new_case work-continue local
git -C "$CASE/clone" checkout -q -b "$BR"
open --fleet "$A"
add_commit "$BR" notes
run held-release.sh --pr o/r#20 --fleet "$A"
OLD=$(tip "$BR")
git -C "$CASE/clone" fetch -q origin "refs/heads/$BR"
git -C "$CASE/clone" merge -q --no-edit FETCH_HEAD
open --fleet "$B"
check "continue: once HEAD holds the leftover's commits the take goes on from them" '[ "$RC" = 0 ] && has "pr=o/r#21" && in_history "$OLD" "$BR" && [ "$(git -C "$CASE/origin.git" show "$BR:notes")" = notes ]'
check "continue: the checkout is clean" '[ -z "$(git -C "$CASE/clone" status --porcelain)" ]'

# A session's own unpushed work goes onto an empty leftover.
new_case own-work local
open --fleet "$A"
run held-release.sh --pr o/r#20 --fleet "$A"
OLD=$(tip "$BR")
git -C "$CASE/clone" checkout -q -b session/mine main
echo mine >"$CASE/clone/mine"; git -C "$CASE/clone" add mine; git -C "$CASE/clone" commit -q -m "feat: mine"
open --fleet "$B"
check "own work: the session's commits are pushed onto the empty leftover" '[ "$RC" = 0 ] && in_history "$OLD" "$BR" && [ "$(git -C "$CASE/origin.git" show "$BR:mine")" = mine ]'
check "own work: the checkout stays clean on its branch" '[ -z "$(git -C "$CASE/clone" status --porcelain)" ] && [ "$(git -C "$CASE/clone" symbolic-ref --short HEAD)" = session/mine ]'

# --- a branch that isn't proven to be a leftover ----------------------------

for way in local api; do
    BR=docs/roadmap-5
    new_case "moved-tip-$way" "$way"
    open --fleet "$A"
    run held-release.sh --pr o/r#20 --fleet "$A"
    add_commit "$BR" after
    OLD=$(tip "$BR")
    open --fleet "$B" --next-name
    check "$way: a branch pushed to after its pull request closed stays contested" '[ "$RC" = 3 ] && has "contested=$BR" && one_next && [ "$(tip "$BR")" = "$OLD" ] && [ -z "$(tip "$BR-2")" ]'
    check "$way: next= says to run the take again, and how a person clears the branch" 'grep -q "^next=.*run the take again.*git push origin --delete $BR" <<<"$OUT"'
    db --arg b "$BR" '.prs += [{repo: "o/r", number: 30, state: "OPEN", author: "octo", baseRefName: "main", headRefName: $b, closes: []}]'
    open --fleet "$B" --next-name
    check "$way: a branch a live pull request uses stays contested, and next= names it" '[ "$RC" = 3 ] && one_next && grep -q "^next=.*o/r#30" <<<"$OUT" && ! grep -q "delete" <<<"$OUT" && [ "$(tip "$BR")" = "$OLD" ]'
    check "$way: the login stays while its own pull request uses the branch" 'has login=keep'
    db '(.prs[] | select(.number == 30)).author = "alice"'
    open --fleet "$B" --next-name
    check "$way: and doesn't when the pull request is another account's" '[ "$RC" = 3 ] && has "contested=$BR" && ! has login=keep'
done

# --- two takes of one leftover ----------------------------------------------

for way in local api; do
    BR=docs/roadmap-5
    new_case "race-$way" "$way"
    open --fleet "$A"
    run held-release.sh --pr o/r#20 --fleet "$A"
    # The other take's pull request appears on the same branch while this one
    # is about to create its own: GitHub refuses the second.
    db --arg b "$BR" '.race = [{repo: "o/r", number: 19, state: "OPEN", author: "octo", baseRefName: "main", headRefName: $b, closes: ["o/r#5"]}]'
    open --fleet "$B"
    check "$way race: the second take yields to the first's pull request" '[ "$RC" = 4 ] && has "yielded_to=o/r#19" && one_next'
    check "$way race: the login stays assigned, since the winner uses it" 'has login=keep'
    check "$way race: and leaves no pending entry that would adopt it later" '! [ -e "$KST/sessions/fleet-$B/ctx/pending/o/r/$BR.json" ]'
done

# The same race lost to another account: the login holds nothing, so it isn't kept.
for way in local api; do
    BR=docs/roadmap-5
    new_case "race-other-$way" "$way"
    db --arg b "$BR" '.race = [{repo: "o/r", number: 19, state: "OPEN", author: "alice", baseRefName: "main", headRefName: $b, closes: ["o/r#5"]}]'
    open --fleet "$B"
    check "$way race: a take lost to another account doesn't keep the login" '[ "$RC" = 4 ] && has "yielded_to=o/r#19" && ! has login=keep'
done

# at_once <way> <args...> -- fleet B takes the unit, and fleet A's whole take
# runs after B chose its branch and just before B writes it.
at_once() {
    local way="$1"; shift
    git clone -q "$CASE/origin.git" "$CASE/clone-a" 2>/dev/null
    printf 'cd "%s" && bash "%s/held-open.sh" --issue o/r#5 --branch %s --fleet %s %s >"%s/a.out" 2>&1\n' \
        "$CASE/clone-a" "$HERE" "$BR" "$A" "$*" "$CASE" >"$CASE/a.sh"
    if [ "$way" = local ]; then
        export PUSH_HOOK="$CASE/a.sh"
    else
        db --arg s "$CASE/a.sh" '.fail = [{match: "-X POST repos/o/r/git/commits", run: $s}]'
    fi
    open --fleet "$B" "$@"
    unset PUSH_HOOK
}
open_prs() { jq -r '[.prs[] | select(.state == "OPEN") | .headRefName] | join(" ")' "$GH_DB"; }

for way in local api; do
    BR=docs/roadmap-5
    new_case "at-once-$way" "$way"
    open --fleet "$A"
    run held-release.sh --pr o/r#20 --fleet "$A"
    at_once "$way" --next-name
    check "$way at once: on the old branch, the first take holds the unit" 'grep -qx "pr=o/r#21" "$CASE/a.out" && [ "$(state_of "$A" 21)" = held ]'
    check "$way at once: the second yields to it and opens nothing" '[ "$RC" = 4 ] && has "yielded_to=o/r#21" && [ "$(open_prs)" = "$BR" ] && [ -z "$(tip "$BR-2")" ]'

    new_case "at-once-next-$way" "$way"
    open --fleet "$A"
    add_commit "$BR" notes
    run held-release.sh --pr o/r#20 --fleet "$A"
    at_once "$way" --next-name
    check "$way at once: on the next name, the first take holds the unit" 'grep -qx "pr=o/r#21" "$CASE/a.out" && [ "$(state_of "$A" 21)" = held ]'
    check "$way at once: the second yields, and only $BR-2 is held" '[ "$RC" = 4 ] && has "yielded_to=o/r#21" && [ "$(open_prs)" = "$BR-2" ] && [ -z "$(tip "$BR-3")" ]'
done

# --- pushed, its pull request not open yet -----------------------------------

for way in local api; do
    for name in "" -2; do
        BR=docs/roadmap-5
        new_case "just-pushed-$way$name" "$way"
        open --fleet "$A"
        [ -z "$name" ] || add_commit "$BR" notes
        run held-release.sh --pr o/r#20 --fleet "$A"
        # Fleet A's take pushes, then stops before its pull request opens.
        db '.fail = [{match: "pr create", rc: 1, stderr: "HTTP 502", once: true}]'
        open --fleet "$A" --next-name
        MID=$(tip "$BR$name")
        open --fleet "$B" --next-name
        check "$way just pushed: $BR$name is contested, not a leftover" '[ "$RC" = 3 ] && has "contested=$BR$name" && [ "$(tip "$BR$name")" = "$MID" ] && [ -z "$(open_prs)" ]'
        check "$way just pushed: the login stays, as the other take may be its own" 'has login=keep'
        open --fleet "$A" --next-name
        check "$way just pushed: and the take that pushed $BR$name finishes" '[ "$RC" = 0 ] && [ "$(open_prs)" = "$BR$name" ]'
    done
done

# --- recovery ----------------------------------------------------------------

for way in local api; do
    BR=docs/roadmap-5
    new_case "recover-$way" "$way"
    open --fleet "$A"
    run held-release.sh --pr o/r#20 --fleet "$A"
    db '.fail = [{match: "pr create", rc: 1, stderr: "HTTP 502", once: true}]'
    open --fleet "$B" --next-name
    check "$way recovery: a failed create exits 2 and keeps the pending entry" '[ "$RC" = 2 ] && [ -e "$KST/sessions/fleet-$B/ctx/pending/o/r/$BR.json" ]'
    open --fleet "$B" --next-name
    check "$way recovery: the next run finishes the take" '[ "$RC" = 0 ] && has "pr=o/r#21" && [ "$(state_of "$B" 21)" = held ]'
done

# A take died before its push; another took the name, worked and ended there.
for way in local api; do
    BR=docs/roadmap-5
    new_case "stale-pending-$way" "$way"
    open --fleet "$A"
    add_commit "$BR" notes
    run held-release.sh --pr o/r#20 --fleet "$A"
    OLD=$(tip "$BR")
    held_seed "fleet-$B" "pending/o/r/$BR.json" '{"branch":"'"$BR"'","created_at":"2025-12-31T00:00:00Z","issue":"o/r#5","repo":"o/r"}'
    open --fleet "$B" --next-name
    check "$way stale: the take moves on to $BR-2 and drops the old entry" '[ "$RC" = 0 ] && [ -n "$(tip "$BR-2")" ] && [ "$(tip "$BR")" = "$OLD" ] && ! [ -e "$KST/sessions/fleet-$B/ctx/pending/o/r/$BR.json" ]'
done

# --- the search for an unfinished take costs the same however many names -----

# koto runs held-open.sh under a time limit, and a koto call can take seconds
# on a remote store, so --next-name's twenty names must not cost twenty calls.
# koto_reads <fleet> -- how many koto calls the open made before its first
# write to the fleet's record.
koto_reads() { awk -v s="fleet-$1" '$0 ~ ("^context add " s " ") { exit } { n++ } END { print n + 0 }' "$KST/calls"; }
for way in local api; do
    BR=docs/roadmap-5
    new_case "count-one-$way" "$way"
    open --fleet "$A"
    ONE=$(koto_reads "$A")
    new_case "count-many-$way" "$way"
    open --fleet "$A" --next-name
    MANY=$(koto_reads "$A")
    check "$way: a fresh take with --next-name makes no more koto calls than one without ($ONE, $MANY)" '[ "$RC" = 0 ] && [ "$ONE" -gt 0 ] && [ "$MANY" = "$ONE" ]'
    # An unfinished take on a numbered name is still found.
    new_case "count-pending-$way" "$way"
    held_seed "fleet-$A" pending/o/r/docs/roadmap-5-7.json \
        "$(jq -nc '{branch: "docs/roadmap-5-7", created_at: "2026-01-01T00:00:00Z", issue: "o/r#5", repo: "o/r"}')"
    open --fleet "$A" --next-name
    check "$way: a pending entry on the seventh name is this take's, recovered there" '[ "$RC" = 0 ] && [ -n "$(tip docs/roadmap-5-7)" ] && [ -z "$(tip docs/roadmap-5)" ]'
    check "$way:   ... found with the same few koto calls ($(koto_reads "$A"))" '[ "$(koto_reads "$A")" -le $((ONE + 3)) ]'
done

# held-read.sh reads the record for the pull requests it found, not every
# entry the fleet ever held.
for size in 1 40; do
    BR=docs/roadmap-5
    new_case "count-read-$size" local
    open --fleet "$A"
    for ((k = 1; k <= size; k++)); do held_record "$A" o/r $((100 + k)) "docs/old-$k" released; done
    : >"$KST/calls"
    run held-read.sh --issue o/r#5 --fleet "$A"
    eval "READ_$size=\$(grep -c . \"\$KST/calls\")"
    check "held-read with $size old entries still reads its own pull request as mine" '[ "$RC" = 0 ] && has holder=mine'
done
check "held-read makes as many koto calls with 40 old entries as with 1 ($READ_1, $READ_40)" '[ "$READ_1" -gt 0 ] && [ "$READ_40" = "$READ_1" ]'

# --- a worker continues in the pull request its coordinator opened -----------

# The coordinator took the milestone and opened its held pull request on
# docs/milestone-5; the worker it dispatched starts on a branch of its own.
coordinator_holds() { # coordinator_holds <case> <worker branch>
    new_case "$1" local
    BR=docs/milestone-5
    open --fleet "$A"
    git -C "$CASE/clone" checkout -q -b "$2"
    mkdir -p "$KST/sessions/issue_5/ctx"
    held_seed issue_5 fleet_id "$A"
}
coordinator_holds worker-work-on feature/5-x
run held-take.sh --session issue_5 --issue "#5"
check "work-on worker: its take reuses the coordinator's pull request and moves onto its branch" \
    '[ "$RC" = 0 ] && has held=ready && has "pr=o/r#20" && has branch=docs/milestone-5 && [ "$(creates)" = 1 ]'
check "work-on worker:   ... its checkout is on docs/milestone-5" '[ "$(git -C "$CASE/clone" rev-parse --abbrev-ref HEAD)" = docs/milestone-5 ]'
echo work >"$CASE/clone/work.txt"; git -C "$CASE/clone" add work.txt; git -C "$CASE/clone" commit -q -m "feat: the work"
OUT=$(cd "$CASE/clone" && bash "$HERE/../../../work-on/scripts/held-pr-push.sh" --session issue_5 2>"$CASE/err"); RC=$?
check "work-on worker: its push lands in the coordinator's pull request" \
    '[ "$RC" = 0 ] && has held=pushed && in_history "$(git -C "$CASE/clone" rev-parse HEAD)" docs/milestone-5'
check "work-on worker:   ... and nothing goes to a branch no pull request uses" '[ -z "$(tip feature/5-x)" ] && [ "$(creates)" = 1 ]'

coordinator_holds worker-own-commits feature/5-x
echo early >"$CASE/clone/early.txt"; git -C "$CASE/clone" add early.txt; git -C "$CASE/clone" commit -q -m "feat: early work"
OWN=$(git -C "$CASE/clone" rev-parse HEAD)
run held-take.sh --session issue_5 --issue "#5"
check "a worker with commits of its own stops, naming the steps" '[ "$RC" = 3 ] && has held=bail && one_next && grep -q "git switch -c docs/milestone-5 FETCH_HEAD" <<<"$OUT"'
check "  ... and its branch and checkout are as they were" \
    '[ "$(git -C "$CASE/clone" rev-parse --abbrev-ref HEAD)" = feature/5-x ] && [ "$(git -C "$CASE/clone" rev-parse HEAD)" = "$OWN" ] && ! forced'
# The pull request is the coordinator's: a run that stopped short of it must
# not record it as its own, or its release would close it, and the issue's
# assignment stays with the coordinator.
check "  ... and the run records no held pull request of its own, and keeps the assignment" \
    '! [ -e "$KST/sessions/issue_5/ctx/work/held_pr" ] && [ "$(cat "$KST/sessions/issue_5/ctx/work/held_keep" 2>/dev/null)" = yes ]'

# Work the worker already pushed to its own branch is still its own.
coordinator_holds worker-pushed feature/5-x
echo early >"$CASE/clone/early.txt"; git -C "$CASE/clone" add early.txt; git -C "$CASE/clone" commit -q -m "feat: early work"
git -C "$CASE/clone" push -q origin feature/5-x 2>/dev/null
OWN=$(git -C "$CASE/clone" rev-parse HEAD)
run held-take.sh --session issue_5 --issue "#5"
check "a worker whose own commits are already on origin stops too" \
    '[ "$RC" = 3 ] && has held=bail && grep -q "has 1 commit(s)" <<<"$OUT" && [ "$(git -C "$CASE/clone" rev-parse --abbrev-ref HEAD)" = feature/5-x ] && [ "$(git -C "$CASE/clone" rev-parse HEAD)" = "$OWN" ]'

coordinator_holds worker-scope session/abc
mkdir -p "$KST/sessions/scope-t/ctx"
held_seed scope-t fleet_id "$A"
run held-take.sh --session scope-t --issue o/r#5 --topic t
check "scope worker: its take moves onto the coordinator's branch, not docs/t" \
    '[ "$RC" = 0 ] && has "pr=o/r#20" && has branch=docs/milestone-5 && [ "$(git -C "$CASE/clone" rev-parse --abbrev-ref HEAD)" = docs/milestone-5 ] && [ "$(creates)" = 1 ]'

# A worker on the pull request's own branch moves nowhere.
coordinator_holds worker-same feature/5-y
git -C "$CASE/clone" checkout -q docs/milestone-5
run held-take.sh --session issue_5 --issue "#5"
check "a worker already on the pull request's branch takes it with no move" '[ "$RC" = 0 ] && has "pr=o/r#20" && ! grep -q "^branch=" <<<"$OUT"'

# --- held-take.sh with a short issue reference -------------------------------

new_case short local
git -C "$CASE/clone" checkout -q -b feature/5-x
mkdir -p "$KST/sessions/issue_5/ctx"
held_seed issue_5 fleet_id "$A"
# The arguments come from the line /work-on's setup directive prints, with the
# variables filled in as for an issue in the checkout's own repository.
LINE=$(sed -n 's/^`"{{PLUGIN_ROOT}}\/skills\/execute\/scripts\/held\/held-take\.sh" \(.*\)`$/\1/p' "$HERE/../../../work-on/koto-templates/work-on.md" \
    | sed -e 's/{{SESSION_NAME}}/issue_5/' -e 's/{{ISSUE_REPO}}//' -e 's/{{ISSUE_NUMBER}}/5/' -e 's/"//g')
check "short: /work-on's setup directive prints one held-take.sh command" '[ "$LINE" = "--session issue_5 --issue #5" ]'
read -r -a TAKE <<<"$LINE"
run held-take.sh "${TAKE[@]}"
check "short: #5 is this checkout's issue, on the current branch" '[ "$RC" = 0 ] && has held=ready && has "pr=o/r#20" && [ -n "$(tip feature/5-x)" ]'
SHIRABE_HELD_PR=off
run held-take.sh "${TAKE[@]}"
check "short: with the setting off it reads off" '[ "$RC" = 0 ] && [ "$OUT" = held=off ]'
run held-take.sh --session issue_5 --issue "5x"
check "short: anything else is still a usage error" '[ "$RC" = 64 ] && one_next'
SHIRABE_HELD_PR=on

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
