#!/usr/bin/env bash
# twins-reported_test.sh -- at ci_monitor, does a run that left a check to a
# hosted job stay off the green edge until that job reports at the head and
# passes, and go back to local verification once nothing there can report it?
# Part of the work-on skill
#
# One throwaway repository under $TMPDIR, pushed to a bare origin, with a koto
# stand-in that keeps context keys as files and the gh stand-in of
# scripts/lib/twin-gh-testlib.sh. Nothing here reaches the network. The window
# is ten minutes by default; a case moves the recorded start back instead of
# waiting.
#
# `run-verification.sh --twins` is ci_monitor's hosted_twins gate: exit 0 opens
# the green edge, 1 sends the run back to local verification, 2 holds it.
#
# Cases:
#   - the job passed: 0;
#   - queued, in progress, not listed yet or failed: 2, however long ago the
#     run started, and no window is recorded;
#   - never reported, skipped or neutral: 2 while the window is open and 1
#     past it; a run that turns up in between starts the window over, and so
#     does a new head;
#   - a matrix job the row names bare: every leg has to pass;
#   - a draft marked ready: the second run decides, here for a matrix built
#     from the draft state;
#   - a written-out matrix with fewer checks than it has legs, or one listed
#     under `include` with fewer than it has entries: 2;
#   - a job whose name other jobs' names start with: its own checks decide,
#     whether the others were skipped under their unexpanded names or failed,
#     and so do the others' own, for a row that names one of them or one of
#     its legs;
#   - a record from before placements, and one the old plan wrote that left a
#     check to a job this change never starts, still end, the second here,
#     even when a push or pull_request_target run passed that job;
#   - GitHub not readable, or a window that isn't a number: 2;
#   - --relevant leaves out a job a filter keeps off this head and one past
#     its window at this head, so ci_passing doesn't wait on a job that can't
#     come, and keeps an always_required one;
#   - a check that ran here because its job might not start still waits on the
#     job when it does: a push that starts it, a condition that passes, a run a
#     push event started. It is left out only once nothing at the head has been
#     able to report it for the window, and never when its run failed. A
#     workflow the default branch has changed since is no proof it won't
#     start, even when only this read's fetch brings the change;
#   - a job cancelled when the pull request merged, once the run's record
#     accepted it: 0;
#   - a commit the pull request doesn't have yet: 2, whatever its older head's
#     jobs say; and 2 when the pull request is ahead of HEAD, whether or not a
#     check ran here;
#   - a map without always_required: --relevant is off and asks GitHub nothing;
#   - a change of 3,001 long paths, more than one argument can hold: --plan,
#     --twins and --relevant all read it.
#
# Usage: twins-reported_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.
#
# Bash 3.2: no associative arrays, no mapfile.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
RV="$SCRIPT_DIR/run-verification.sh"
# shellcheck source=../../../scripts/lib/twin-gh-testlib.sh
. "$SCRIPT_DIR/../../../scripts/lib/twin-gh-testlib.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) pass "$1" ;; *) fail "$1: [$2] not in [$3]" ;; esac; }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
case "$(yq --version 2>&1)" in
    *mikefarah/yq*' version v4.'* | *mikefarah/yq*' version 4.'*) ;;
    *) suite_skip "mikefarah yq v4 not on PATH -- the workflows can't be read, so no check is left to a job" ;;
esac

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/twins-reported-test.XXXXXX") || exit 2
WORKDIR=$(cd "$WORKDIR" && pwd -P) || exit 2
cleanup() { cd / && [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
export XDG_STATE_HOME="$WORKDIR/state"
unset SHIRABE_VERIFY_FULL SHIRABE_VERIFY_BASE SHIRABE_ZERO_CHECKS_WINDOW CI_WAIT
mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main

twin_gh_init "$WORKDIR" || exit 2
cat > "$WORKDIR/bin/koto" <<'EOF'
#!/bin/sh
case "$1 ${2-}" in
    "context add")
        mkdir -p "$KOTO_STUB_STORE/$3"
        if [ "${5-}" = --from-file ]; then cp "$6" "$KOTO_STUB_STORE/$3/$4"; else cat > "$KOTO_STUB_STORE/$3/$4"; fi ;;
    "context exists") [ -f "$KOTO_STUB_STORE/$3/$4" ] ;;
    "context get") [ -f "$KOTO_STUB_STORE/$3/$4" ] || exit 1; cat "$KOTO_STUB_STORE/$3/$4" ;;
    "context remove") rm -f "$KOTO_STUB_STORE/$3/$4" ;;
    *) exit 9 ;;
esac
EOF
chmod +x "$WORKDIR/bin/koto"
export KOTO_STUB_STORE="$WORKDIR/kotostore"
mkdir -p "$KOTO_STUB_STORE"
export PATH="$WORKDIR/bin:$PATH"
export GH_RETRY_DELAYS=0

# one: a job of ci.yml; legs: a matrix job of ci.yml named bare; far: a job of
# far.yml, which is filtered to far/** and is always_required too.
CI=.github/workflows/ci.yml
REPO="$WORKDIR/repo"
mkdir -p "$REPO/.claude/shirabe-extensions" "$REPO/.github/workflows"
cd "$REPO" || exit 2
git init -q -b main .
git init -q --bare "$WORKDIR/origin.git" || exit 2
cat > $CI <<'EOF'
name: CI
on:
  pull_request:
jobs:
  one: {runs-on: ubuntu-latest, steps: [{run: "true"}]}
  legs: {strategy: {matrix: {v: [a, b]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  drafts:
    strategy:
      matrix:
        v: ${{ fromJSON(github.event.pull_request.draft && '["a"]' || '["a", "b"]') }}
    runs-on: ubuntu-latest
    steps: [{run: "true"}]
EOF
# test: a matrix job whose plain name two other jobs' names start with, which a
# draft skips.
STARTS=.github/workflows/test.yml
cat > $STARTS <<'EOF'
name: Tests
on:
  pull_request:
jobs:
  test:
    name: Test
    runs-on: ${{ matrix.os }}
    strategy:
      matrix:
        os: [ubuntu-latest]
    steps: [{run: "true"}]
  macos-unit:
    name: Test (macOS unit, ${{ matrix.part }})
    if: github.event.pull_request.draft == false
    runs-on: macos-latest
    strategy:
      matrix:
        include:
          - part: internal/cli 1 of 4
            cli_index: '0'
          - part: other packages
            cli_index: ''
    steps: [{run: "true"}]
  macos-functional:
    name: Test (macOS functional, ${{ matrix.shard }} of 4)
    if: github.event.pull_request.draft == false
    runs-on: macos-latest
    strategy:
      matrix:
        shard: [1, 2, 3, 4]
    steps: [{run: "true"}]
EOF
# The same three jobs, all of them started by every pull request.
ALL=.github/workflows/all.yml
sed -e 's/^name: Tests$/name: All/' -e '/^    if: /d' $STARTS > $ALL
cat > .github/workflows/far.yml <<'EOF'
name: Far
on:
  pull_request:
    paths: ['far/**']
jobs:
  far: {runs-on: ubuntu-latest, steps: [{run: "true"}]}
  always: {runs-on: ubuntu-latest, steps: [{run: "true"}]}
EOF
# maybe: a job behind an if, so the plan can't tell whether it runs. pushed: a
# job a push starts too, whatever its pull request filter leaves out.
MAYBE=.github/workflows/maybe.yml
PUSHED=.github/workflows/pushed.yml
cat > $MAYBE <<'EOF'
name: Maybe
on:
  pull_request:
jobs:
  maybe: {if: "${{ !github.event.pull_request.draft }}", runs-on: ubuntu-latest, steps: [{run: "true"}]}
EOF
cat > $PUSHED <<'EOF'
name: Pushed
on:
  push:
  pull_request:
    paths: ['far/**']
jobs:
  pushed: {runs-on: ubuntu-latest, steps: [{run: "true"}]}
EOF
jq -n --arg ci "$CI" --arg far .github/workflows/far.yml --arg maybe "$MAYBE" --arg pushed "$PUSHED" --arg starts "$STARTS" --arg all "$ALL" '{schema: "shirabe-verification-map/v1",
    commands: {
        one: {run: ["true"], hosted: [{workflow: $ci, job: "one", runs: "one"}]},
        legs: {run: ["true"], hosted: [{workflow: $ci, job: "legs", runs: "legs"}]},
        drafts: {run: ["true"], hosted: [{workflow: $ci, job: "drafts", runs: "drafts"}]},
        vet: {run: ["true"], hosted: [{workflow: $starts, job: "test", runs: "vet"}]},
        unit: {run: ["true"], hosted: [{workflow: $all, job: "macos-unit", runs: "unit"}]},
        functional: {run: ["true"], hosted: [{workflow: $all, job: "macos-functional", runs: "functional"}]},
        shard: {run: ["true"], hosted: [{workflow: $all, job: "Test (macOS functional, 2 of 4)", runs: "one shard"}]},
        far: {run: ["true"], hosted: [{workflow: $far, job: "far", runs: "far"}]},
        always: {run: ["true"], hosted: [{workflow: $far, job: "always", runs: "always"}]},
        maybe: {run: ["true"], hosted: [{workflow: $maybe, job: "maybe", runs: "maybe"}]},
        pushed: {run: ["true"], hosted: [{workflow: $pushed, job: "pushed", runs: "pushed"}]}},
    entries: [{paths: ["legs/**"], commands: ["legs"]},
              {paths: ["drafts/**"], commands: ["drafts"]},
              {paths: ["vet/**"], commands: ["vet"]},
              {paths: ["unit/**"], commands: ["unit"]},
              {paths: ["functional/**"], commands: ["functional"]},
              {paths: ["shard/**"], commands: ["shard"]},
              {paths: ["mixed/**"], commands: ["one", "far", "always"]},
              {paths: ["maybe/**"], commands: ["maybe"]},
              {paths: ["pushed/**"], commands: ["pushed"]}],
    default: ["one"],
    always_required: [{workflow: $far, job: "always"}]}' > .claude/shirabe-extensions/verification-map.json
git add -A && git commit -q -m init
git remote add origin "$WORKDIR/origin.git"
git push -q origin main && git fetch -q origin || exit 2

# plan <session> <path>: a branch from main changing <path>, then --plan, with
# no run at the head yet.
plan() {
    git checkout -q -B "$1" origin/main
    mkdir -p "$(dirname "$2")"
    echo "change $RANDOM" >> "$2"
    git add -A && git commit -q -m "change $2" || exit 2
    "$RV" --plan --session "$1" >/dev/null 2>"$WORKDIR/err"
    RC=$?
    twin_gh_reset
}
twins() { "$RV" --twins --session "$1" >/dev/null 2>"$WORKDIR/err"; RC=$?; ERR=$(cat "$WORKDIR/err"); }
is() { twins "$2"; eq "$1" "$3" "$RC"; }
SEEN=verification_twins_seen
seen() { jq -c '.absent | keys' "$KOTO_STUB_STORE/$1/$SEEN" 2>/dev/null; }
# age <session> <seconds>: the window started that much earlier.
age() {
    jq --argjson s "$2" '.absent |= map_values(. - $s)' "$KOTO_STUB_STORE/$1/$SEEN" > "$WORKDIR/aged" \
        && mv "$WORKDIR/aged" "$KOTO_STUB_STORE/$1/$SEEN"
}
clear_seen() { rm -f "$KOTO_STUB_STORE/$1/$SEEN"; }

echo "--- one job"
plan one src/a
eq "the check is left to the job" 0 "$RC"
twin_gh_run 1 $CI; twin_gh_job 1 one
is "it passed: the green edge is open" one 0

twin_gh_reset; twin_gh_run 1 $CI queued 2020-01-01T00:00:00Z
is "its run has been queued for years: hold" one 2
eq "a queued run starts no window" "" "$(seen one)"
twin_gh_reset; twin_gh_run 1 $CI in_progress; twin_gh_job 1 other in_progress
is "its run goes on without listing it: hold" one 2
eq "a run in progress starts no window" "" "$(seen one)"
twin_gh_reset; twin_gh_run 1 $CI completed failure; twin_gh_job 1 one completed failure
is "it failed: hold, for a fix" one 2
has "it failed: stderr names the job" "$CI/one: one failure" "$ERR"

for how in missing skipped neutral; do
    clear_seen one
    twin_gh_reset; twin_gh_run 1 $CI
    if [ "$how" = missing ]; then twin_gh_job 1 other; else twin_gh_job 1 one completed "$how"; fi
    is "$how in a completed run: hold at first" one 2
    eq "$how: the window is recorded" "[\"$CI/one\"]" "$(seen one)"
    age one 590
    is "$how, 590 seconds on: still hold" one 2
    age one 20
    is "$how, past ten minutes: the check runs here" one 1
    has "$how: stderr names the job" "$CI/one" "$ERR"
done

echo "--- the window starts over"
clear_seen one; twin_gh_reset
is "no run at all: hold at first" one 2
age one 700
twin_gh_run 1 $CI queued
is "a run turns up past the window: hold" one 2
eq "the window is gone" '[]' "$(seen one)"
twin_gh_reset
is "that run is gone again: hold, on a new window" one 2
age one 700
echo more >> src/a; git commit -q -am more; twin_gh_reset
is "a new head: hold, on a new window" one 2

echo "--- a matrix named bare"
plan legs legs/a
eq "the check is left to the matrix" 0 "$RC"
twin_gh_run 1 $CI in_progress; twin_gh_job 1 "legs (a)"
is "one leg passed, the run goes on: hold" legs 2
twin_gh_reset; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)"; twin_gh_job 1 "legs (b)"
is "both legs passed: open" legs 0
twin_gh_reset; twin_gh_run 1 $CI completed failure; twin_gh_job 1 "legs (a)"; twin_gh_job 1 "legs (b)" completed failure
is "one leg failed: hold" legs 2
twin_gh_reset; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)"
is "one leg of two is listed: hold" legs 2
has "stderr says how many are listed" "1 of its 2 checks" "$ERR"

echo "--- a draft marked ready"
plan drafts drafts/a
eq "the check is left to a matrix built from the draft state" 0 "$RC"
twin_gh_run 1 $CI; twin_gh_job 1 "drafts (a)"
is "the draft's one leg passed: open" drafts 0
twin_gh_run 2 $CI in_progress; twin_gh_job 2 "drafts (a)"
is "the ready run goes on: hold" drafts 2
twin_gh_reset; twin_gh_run 1 $CI; twin_gh_job 1 "drafts (a)"
twin_gh_run 2 $CI; twin_gh_job 2 "drafts (a)"; twin_gh_job 2 "drafts (b)"
is "the ready run passed both legs: open" drafts 0

echo "--- a job whose name other jobs' names start with"
UNIT='Test (macOS unit, ${{ matrix.part }})'
FUNCTIONAL='Test (macOS functional, ${{ matrix.shard }} of 4)'
# judged <name> <exit code>: as is, printing what stderr said on a mismatch.
judged() { is "$1" vet "$2"; [ "$RC" = "$2" ] || printf '%s\n' "$ERR"; }
plan vet vet/a
eq "the check is left to it" 0 "$RC"
twin_gh_run 1 $STARTS; twin_gh_job 1 "Test (ubuntu-latest)"
twin_gh_job 1 "$UNIT" completed skipped; twin_gh_job 1 "$FUNCTIONAL" completed skipped
judged "its own check passed and the draft skipped the others: open" 0
twin_gh_reset; twin_gh_run 1 $STARTS completed failure; twin_gh_job 1 "Test (ubuntu-latest)"
twin_gh_job 1 "Test (macOS unit, internal/cli 1 of 4)" completed failure
judged "its own check passed and another job failed: open" 0
twin_gh_reset; twin_gh_run 1 $STARTS completed failure; twin_gh_job 1 "Test (ubuntu-latest)" completed failure
twin_gh_job 1 "$UNIT" completed skipped; twin_gh_job 1 "$FUNCTIONAL" completed skipped
judged "its own check failed: hold" 2
has "stderr names it" "$STARTS/test: Test (ubuntu-latest) failure" "$ERR"
twin_gh_reset; twin_gh_run 1 $STARTS
twin_gh_job 1 "Test (macOS unit, other packages)"; twin_gh_job 1 "Test (macOS functional, 1 of 4)"
judged "only the other jobs are listed, and passed: hold at first" 2
age vet 700
judged "only the other jobs are listed, past ten minutes: the check runs here" 1
# all_run <conclusion of Test> <of the last unit leg> <of the last functional leg>
all_run() {
    twin_gh_reset; twin_gh_run 1 $ALL completed failure
    twin_gh_job 1 "Test (ubuntu-latest)" completed "$1"
    twin_gh_job 1 "Test (macOS unit, internal/cli 1 of 4)"; twin_gh_job 1 "Test (macOS unit, other packages)" completed "$2"
    twin_gh_job 1 "Test (macOS functional, 1 of 4)"; twin_gh_job 1 "Test (macOS functional, 2 of 4)"
    twin_gh_job 1 "Test (macOS functional, 3 of 4)"; twin_gh_job 1 "Test (macOS functional, 4 of 4)" completed "$3"
}
plan unit unit/a
eq "the check is left to a job whose name starts with another's" 0 "$RC"
all_run failure success failure
is "its own checks passed and the two other jobs failed: open" unit 0
all_run success failure success
is "one of its own checks failed: hold" unit 2
twin_gh_reset; twin_gh_run 1 $ALL; twin_gh_job 1 "Test (ubuntu-latest)"
twin_gh_job 1 "Test (macOS unit, internal/cli 1 of 4)"
twins unit
case "$ERR" in *"1 of its 2 checks are listed"*) COUNT="1 of 2" ;; *) COUNT="no count" ;; esac
eq "one of its two checks is missing: hold, and stderr counts them" "2, 1 of 2" "$RC, $COUNT"
plan functional functional/a
eq "the check is left to the other of them" 0 "$RC"
all_run failure failure success
is "all four of its checks passed and the two other jobs failed: open" functional 0
all_run success success failure
is "one of its four checks failed: hold" functional 2
all_run success success success; twin_gh_job 1 "Test (macOS functional, 5 of 4)"
is "all four passed, and so did a name the matrix doesn't give: open" functional 0
all_run success success success; twin_gh_job 1 "Test (macOS functional, 5 of 4)" completed failure
is "all four passed, and a name the matrix doesn't give failed: hold" functional 2
twin_gh_reset; twin_gh_run 1 $ALL; twin_gh_job 1 "Test (macOS functional, 1 of 4)"
twin_gh_job 1 "Test (macOS functional, 2 of 4)"; twin_gh_job 1 "Test (macOS functional, 3 of 4)"
twin_gh_job 1 "Test (macOS functional, 5 of 4)"
is "one of the four is missing, and a name the matrix doesn't give passed: hold" functional 2
plan shard shard/a
eq "the check is left to one leg of a job whose name starts with another's" 0 "$RC"
all_run failure failure failure
is "that leg passed and others failed: open" shard 0
twin_gh_reset; twin_gh_run 1 $ALL completed failure; twin_gh_job 1 "Test (ubuntu-latest)"
twin_gh_job 1 "Test (macOS functional, 1 of 4)"; twin_gh_job 1 "Test (macOS functional, 2 of 4)" completed failure
is "that leg failed: hold" shard 2

echo "--- records written before this check"
plan old src/b
jq 'del(.placements)' "$KOTO_STUB_STORE/old/verification_plan" > "$WORKDIR/old.json" && mv "$WORKDIR/old.json" "$KOTO_STUB_STORE/old/verification_plan"
twin_gh_run 1 $CI; twin_gh_job 1 one
is "a record without placements whose job passed: open" old 0
twin_gh_reset
is "a record without placements whose job never came: hold at first" old 2
age old 700
is "a record without placements, past the window: local" old 1
clear_seen old

# What the plan used to record for a job this change never starts: hosted. The
# run is at ci_monitor with every check it can see green.
plan stuck mixed/b
jq '.placements |= map(if .check == "far" then {check, place: "hosted", units, job: .declared, twin: "declared",
        reason: "its map row names it"} else . end)' "$KOTO_STUB_STORE/stuck/verification_plan" > "$WORKDIR/old.json" \
    && mv "$WORKDIR/old.json" "$KOTO_STUB_STORE/stuck/verification_plan"
twin_gh_run 1 $CI; twin_gh_job 1 one
is "a job recorded as hosted that this change never starts: hold at first" stuck 2
has "stderr names it" ".github/workflows/far.yml/far (its workflow has no pull request run at the head)" "$ERR"
age stuck 700
is "past the window: its check runs here, never a green edge" stuck 1
# Its pull_request run was filtered out, and a run of another event passed it.
for how in push pull_request_target; do
    clear_seen stuck
    twin_gh_reset; twin_gh_run 1 $CI; twin_gh_job 1 one
    twin_gh_run 2 .github/workflows/far.yml completed success "" "$how"; twin_gh_job 2 far
    is "filtered out, and a $how run passed it: hold at first" stuck 2
    age stuck 700
    is "filtered out, and a $how run passed it, past the window: its check runs here" stuck 1
done

echo "--- what can't be read holds"
twin_gh_reset; echo "head_sha=" > "$TWIN_GH/fail"
is "the runs answer HTTP 502: hold" old 2
eq "a failed read starts no window" "" "$(seen old)"
twin_gh_reset
SHIRABE_ZERO_CHECKS_WINDOW=soon "$RV" --twins --session old >/dev/null 2>&1
eq "a window that isn't a number: hold" 2 "$?"

echo "--- what ci_passing waits on"
rel() { OUT=$("$RV" --relevant --session "$1" 2>"$WORKDIR/err"); ERR=$(cat "$WORKDIR/err"); REL=$(cut -f2 <<<"$OUT" | sort | tr '\n' ' '); }
plan mixed mixed/a
eq "one is hosted; far and always run here" 1 "$RC"
eq "the placements" '["one hosted","far local_only","always local_only"]' \
    "$(jq -c '[.placements[] | "\(.check) \(.place)"]' "$KOTO_STUB_STORE/mixed/verification_plan")"
rel mixed
eq "a job the check wasn't left to isn't waited on, unless always_required names it" "always one " "$REL"
has "the one left out is said" ".github/workflows/far.yml/far" "$ERR"
twins mixed
age mixed 590
rel mixed
eq "a job inside its window is still waited on" "always one " "$REL"
age mixed 20
rel mixed
eq "a job past its window isn't, so the way back to local opens" "always " "$REL"
twins mixed
eq "and --twins sends the run back" 1 "$RC"
echo more >> mixed/a; git commit -q -am more; twin_gh_reset
rel mixed
eq "at a new head it is waited on again" "always one " "$REL"

# Once the run is back here --twins no longer reads the head, so its record of
# the window stands still.
plan late mixed/a
twins late
age late 700
twins late
eq "a job never came: the run goes back" 1 "$RC"
twin_gh_run 1 $CI in_progress; twin_gh_job 1 one in_progress
rel late
eq "it comes after all: waited on again" "always one " "$REL"
twin_gh_reset; twin_gh_run 1 $CI completed failure; twin_gh_job 1 one completed failure
rel late
eq "and when it fails" "always one " "$REL"
twin_gh_reset; echo "head_sha=" > "$TWIN_GH/fail"
rel late
eq "and when GitHub can't be read" "always one " "$REL"

echo "--- a check that ran here still waits on its job when the job starts"
# age_rel <session> <seconds>: as age, for the window --relevant keeps.
age_rel() { SEEN=verification_relevant_seen; age "$@"; SEEN=verification_twins_seen; }
mkdir -p far; echo x > far/x; git add -A; git commit -q -m "fix: starts far"; twin_gh_reset
rel mixed
eq "a push that starts the job: it is waited on" "always far one " "$REL"
twin_gh_run 1 .github/workflows/far.yml completed failure; twin_gh_job 1 far completed failure
rel mixed
eq "and when it fails there" "always far one " "$REL"

plan maybe maybe/a
eq "a job behind an if: the check runs here" "local_only" "$(jq -r '.placements[0].place' "$KOTO_STUB_STORE/maybe/verification_plan")"
rel maybe
eq "no run yet: the job is waited on" "always maybe " "$REL"
age_rel maybe 590
rel maybe
eq "590 seconds on: still waited on" "always maybe " "$REL"
age_rel maybe 20
rel maybe
eq "past ten minutes: it isn't" "always " "$REL"
has "and that is said" "$MAYBE/maybe" "$ERR"
twin_gh_run 1 $MAYBE queued
rel maybe
eq "its run turns up: waited on again" "always maybe " "$REL"
twin_gh_reset; twin_gh_run 1 $MAYBE completed failure; twin_gh_job 1 maybe completed failure
rel maybe
eq "it failed: waited on" "always maybe " "$REL"
twin_gh_reset; twin_gh_run 1 $MAYBE; twin_gh_job 1 maybe completed skipped
rel maybe
eq "skipped: waited on at first" "always maybe " "$REL"
age_rel maybe 700
rel maybe
eq "skipped in a run that passed, past ten minutes: it isn't" "always " "$REL"
twin_gh_reset; twin_gh_run 1 $MAYBE completed failure; twin_gh_job 1 maybe completed skipped
rel maybe
eq "skipped in a run that failed: waited on, however long" "always maybe " "$REL"
twin_gh_reset; echo "head_sha=" > "$TWIN_GH/fail"
rel maybe
eq "GitHub can't be read: waited on" "always maybe " "$REL"

plan pushed pushed/a
twin_gh_run 1 $PUSHED completed failure "" push; twin_gh_job 1 pushed completed failure
rel pushed
eq "a run the push started failed: waited on" "always pushed " "$REL"
twin_gh_reset; twin_gh_run 1 $PUSHED completed failure; twin_gh_job 1 pushed completed failure
twin_gh_run 2 $PUSHED completed success "" push; twin_gh_job 2 pushed completed skipped
rel pushed
# Only a job read as out of reach has a window to age.
[ ! -f "$KOTO_STUB_STORE/pushed/verification_relevant_seen" ] || age_rel pushed 700
rel pushed
eq "it failed on the pull request and a newer push run skipped it: waited on" "always pushed " "$REL"

echo "--- a leg cancelled when the pull request merged"
plan merged src/c
twin_gh_run 1 $CI completed cancelled; twin_gh_job 1 one completed cancelled
is "cancelled, and nothing accepted it: hold" merged 2
printf 'one\tCI\thttps://github.com/acme/widgets/job/1\n' > "$KOTO_STUB_STORE/merged/ci_cancelled_after_merge.txt"
is "the run's record accepted it: open" merged 0

echo "--- a commit the pull request doesn't have yet"
plan unpushed src/d
twin_gh_run 1 $CI; twin_gh_job 1 one
is "the pull request is at HEAD and the job passed: open" unpushed 0
echo more >> src/d; git commit -q -am more
is "a commit isn't pushed: hold, whatever the older head's job says" unpushed 2
has "and stderr says so" "is not in the pull request" "$ERR"
twin_gh_reset; twin_gh_run 1 $CI; twin_gh_job 1 one
git reset -q --hard HEAD~1
is "the pull request is ahead of HEAD: hold, since its newer commits may need a check of their own" unpushed 2
has "and stderr says what to do" "move this branch to that head" "$ERR"
twin_gh_reset 2222222222222222222222222222222222222222; twin_gh_run 1 $CI; twin_gh_job 1 one
is "its head is a commit this checkout doesn't have: hold" unpushed 2
# Some checks ran here, and somebody else pushed a commit they never saw.
plan ahead mixed/d
echo more >> mixed/d; git commit -q -am "somebody else's" || exit 2
twin_gh_reset; twin_gh_run 1 $CI; twin_gh_job 1 one
git reset -q --hard HEAD~1
is "the pull request is ahead of HEAD and a check ran here: hold" ahead 2
has "and stderr says to run it again" "run again the checks no hosted job covers" "$ERR"
git reset -q --hard "ahead@{1}" || exit 2
is "this checkout is at its head: open" ahead 0

echo "--- no always_required, so every check is waited on"
git checkout -q main
jq 'del(.always_required)' .claude/shirabe-extensions/verification-map.json > "$WORKDIR/map" && cp "$WORKDIR/map" .claude/shirabe-extensions/verification-map.json
git commit -q -am "no always_required" && git push -q origin main && git fetch -q origin || exit 2
plan every maybe/b
rel every
eq "the filter is off" off "$OUT"
eq "GitHub isn't asked about any job" "" "$(cat "$TWIN_GH/calls" 2>/dev/null)"
[ ! -f "$KOTO_STUB_STORE/every/verification_relevant_seen" ] && pass "and no window is recorded" || fail "a window is recorded"
git checkout -q main && git revert --no-edit HEAD >/dev/null && git push -q origin main && git fetch -q origin || exit 2

echo "--- the default branch's copy of the workflow has changed since"
plan widened mixed/c
sed "s|'far/\*\*'|'**'|" .github/workflows/far.yml > "$WORKDIR/far.yml"
git checkout -q main && cp "$WORKDIR/far.yml" .github/workflows/far.yml
git commit -q -am "far runs on every change" && git push -q origin main && git checkout -q widened || exit 2
# A push moves this clone's origin/main too: put it back, as when somebody
# else changed the workflow, so only --relevant's own fetch can see the copy.
git update-ref refs/remotes/origin/main "$(git merge-base widened main)" || exit 2
rel widened
eq "GitHub may run the newer copy: the job is waited on" "always far one " "$REL"
twin_gh_run 1 .github/workflows/far.yml completed failure; twin_gh_job 1 far completed failure
rel widened
eq "and when it fails" "always far one " "$REL"
twin_gh_reset
rel widened
age_rel widened 700
rel widened
eq "nothing reported it for ten minutes: it isn't" "always one " "$REL"

echo "--- a change whose list of paths is too long for one argument"
# 3,001 paths of about 70 characters: past the 128 KiB Linux allows one
# argument, and past the 3,000 files GitHub compares with a path filter.
git checkout -q -B long origin/main
mkdir -p mixed/a-directory-with-a-name-long-enough-to-matter
(cd mixed/a-directory-with-a-name-long-enough-to-matter && awk 'BEGIN { for (i = 1; i <= 3001; i++) { f = sprintf("a-file-%05d.txt", i); print i > f; close(f) } }')
git add -A && git commit -q -m "a long change" || exit 2
"$RV" --plan --session long >/dev/null 2>"$WORKDIR/err"
eq "the plan can still be made, and some of it runs here" 1 "$?"
eq "the placements" '["one hosted","far local_only","always local_only"]' \
    "$(jq -c '[.placements[]? | "\(.check) \(.place)"]' "$KOTO_STUB_STORE/long/verification_plan" 2>/dev/null)"
has "the reason names the limit" "3000" "$(jq -r '.placements[]? | select(.check == "far") | .reason' "$KOTO_STUB_STORE/long/verification_plan" 2>/dev/null)"
twin_gh_reset; twin_gh_run 1 $CI; twin_gh_job 1 one
is "its hosted job passed: open" long 0
rel long
has "--relevant reads it too" "one" "$REL"

echo
echo "twins-reported_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
