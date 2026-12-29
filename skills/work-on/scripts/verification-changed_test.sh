#!/usr/bin/env bash
# verification-changed_test.sh -- a coverage unit whose definition the branch
# changes, from the local runner's refusal to the hosted job that settles it.
# Part of the work-on skill
#
# The local runner takes a unit's definition from the default branch, so it
# refuses a unit the branch changes, runs the others and exits 16. This suite
# runs the real run-verification.sh and check-verification.sh over throwaway
# repositories whose main carries a map with three coverage units (alpha, beta
# and gamma, entries of one suite list) and a workflow that runs the list. The
# runner is a stand-in named by SHIRABE_LOCAL_CI_RUNNER: it copies $STUB_RECORD,
# a record in the real runner's shape, prints the line that names it and exits
# $STUB_EXIT.
#
# koto is a stand-in on PATH over $KOTO_STUB_STORE/<session>/<key>, and a unit
# that runs in the working tree writes its name to $REC, so the suite needs no
# engine and reaches no network.
#
# Usage: verification-changed_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
START="$SCRIPT_DIR/run-verification.sh"
VERDICT="$SCRIPT_DIR/check-verification.sh"
ROUTE="$SCRIPT_DIR/verification-route.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
[ -x "$START" ] && [ -x "$VERDICT" ] && [ -x "$ROUTE" ] || { echo "the scripts under test are missing or not executable" >&2; exit 2; }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/verification-changed-test.XXXXXX") || exit 2
WORKDIR=$(cd "$WORKDIR" && pwd -P) || exit 2
cleanup() { case "${WORKDIR:-}" in */verification-changed-test.*) rm -rf "$WORKDIR" ;; esac; return 0; }
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
export XDG_STATE_HOME="$WORKDIR/state"
unset SHIRABE_VERIFY_FULL SHIRABE_VERIFY_BASE CI_WAIT
mkdir -p "$HOME" "$WORKDIR/bin"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main

cat > "$WORKDIR/bin/koto" <<'EOF'
#!/bin/sh
case "$1 ${2-}" in
    "context add")
        mkdir -p "$KOTO_STUB_STORE/$3"
        if [ "${5-}" = --from-file ]; then cp "$6" "$KOTO_STUB_STORE/$3/$4"; else cat > "$KOTO_STUB_STORE/$3/$4"; fi ;;
    "context exists") [ -f "$KOTO_STUB_STORE/$3/$4" ] ;;
    "context get")
        [ -f "$KOTO_STUB_STORE/$3/$4" ] && [ "$4" != "${UNREADABLE_KEY:-}" ] || exit 1
        cat "$KOTO_STUB_STORE/$3/$4" ;;
    "context remove") rm -f "$KOTO_STUB_STORE/$3/$4" ;;
    "session list") echo '[]' ;;
    *) exit 9 ;;
esac
EOF
cat > "$WORKDIR/bin/runner" <<'EOF'
#!/bin/sh
echo "local-ci: a stand-in report"
if [ -n "${STUB_RECORD-}" ]; then
    cp "$STUB_RECORD" "$STUB_RECORD.out"
    echo "local-ci: record $STUB_RECORD.out"
fi
exit "$STUB_EXIT"
EOF
chmod +x "$WORKDIR/bin/koto" "$WORKDIR/bin/runner"
export KOTO_STUB_STORE="$WORKDIR/kotostore"
export REC="$WORKDIR/ran.rec"
mkdir -p "$KOTO_STUB_STORE"
export PATH="$WORKDIR/bin:$PATH"

MAP=.claude/shirabe-extensions/verification-map.json
LIST=scripts/ci/build-and-test.list
WF=.github/workflows/suites.yml

# --- fixtures ----------------------------------------------------------------

# mkfix <name>: a repository on branch `work`, level with a main that carries
# the map, the suite list, the workflow and its caller. Leaves the shell in it.
mkfix() {
    local dir="$WORKDIR/r-$1" u
    mkdir -p "$dir"
    cd "$dir" || exit 2
    git init -q -b main .
    mkdir -p .claude/shirabe-extensions .github/workflows .github/actions/setup tools/prep scripts/ci src docs
    # The lookup counts the protected paths only when this copy skips by the
    # same text as the runner beside it.
    mkdir -p scripts/lib
    cp "$SCRIPT_DIR/../../../scripts/lib/suite-run.sh" scripts/lib/
    # In the working tree a unit says that it ran there, and fails when
    # $FAIL_HERE names it.
    cat > scripts/run-suites.sh <<'EOF'
#!/bin/sh
echo "$4" >> "$REC"
[ "$4" != "${FAIL_HERE:-}" ]
EOF
    for u in alpha beta gamma; do printf '#!/bin/sh\nexit 0\n' > "scripts/$u.sh"; done
    chmod +x scripts/*.sh
    printf '%s\n' 'alpha | pr,push | src/**,scripts/alpha.sh | - | scripts/alpha.sh' \
        'beta | pr,push | src/** | - | scripts/beta.sh' \
        'gamma | pr,push | * | - | scripts/gamma.sh' > "$LIST"
    cat > "$WF" <<'EOF'
name: suites
on:
  pull_request:
  workflow_call:
jobs:
  suites:
    runs-on: ubuntu-latest
    steps:
      - uses: ./.github/actions/setup
      - uses: ./tools/prep
      - run: scripts/run-suites.sh --list scripts/ci/build-and-test.list
EOF
    cat > .github/workflows/caller.yml <<'EOF'
name: caller
on:
  push:
jobs:
  call:
    uses: ./.github/workflows/suites.yml
EOF
    cat > .github/workflows/other.yml <<'EOF'
# Not a caller: it only names suites.yml here.
name: other
on:
  push:
jobs:
  other:
    runs-on: ubuntu-latest
    steps:
      - run: echo other
EOF
    printf 'name: setup\nruns:\n  using: composite\n  steps: []\n' > .github/actions/setup/action.yml
    cp .github/actions/setup/action.yml tools/prep/action.yml
    echo base > src/main.txt
    echo base > docs/a.md
    jq -n '
        def run($n): ["scripts/run-suites.sh", "--list", "scripts/ci/build-and-test.list", "--only", $n];
        {schema: "shirabe-verification-map/v1",
         commands: {alpha: {run: run("alpha")}, beta: {run: run("beta")}, gamma: {run: run("gamma")}},
         entries: [{paths: ["src/**"], commands: ["alpha", "beta", "gamma"]}],
         default: ["alpha", "beta", "gamma"],
         coverage: [{id: "alpha", run: run("alpha"), paths: ["src/**", "scripts/alpha.sh"], class: "neutral"},
                    {id: "beta", run: run("beta"), paths: ["src/**"], class: "neutral"},
                    {id: "gamma", run: run("gamma"), paths: ["**"], class: "neutral"}]}' > "$MAP"
    git add -A && git commit -q -m init
    git checkout -q -b work
}

# map_edit <jq argument>...: edit the map in the working tree.
map_edit() { jq "$@" "$MAP" > "$WORKDIR/map.new" && cat "$WORKDIR/map.new" > "$MAP"; }

# list_edit <sed expression>: edit the suite list in the working tree.
list_edit() { sed "$1" "$LIST" > "$WORKDIR/list.new" && cat "$WORKDIR/list.new" > "$LIST"; }

# commit [<message>]: a new head, with a change that selects every unit. With
# AS_IS=1 it holds what the tree holds and no edit of its own.
commit() {
    [ "${AS_IS:-0}" = 1 ] || echo "change $RANDOM" >> src/main.txt
    git add -A && git commit -q -m "${1:-change}"
}

# widen: the change this suite is about. alpha's paths gain one entry, in the
# map and in the suite list.
widen() {
    map_edit '(.coverage[] | select(.id == "alpha") | .paths) += ["docs/**"]'
    list_edit 's/^\(alpha .*scripts\/alpha.sh\) | - |/\1,docs\/** | - |/'
}

# unit <id> <outcome> [<json merged in>]: one line of the runner's record.
unit() {
    local x=${3:-}
    [ -n "$x" ] || x='{}'
    jq -cn --arg id "$1" --arg o "$2" --argjson x "$x" \
        '{id: $id, platform: "linux", class: "neutral", outcome: $o, duration_secs: 1, reason: null,
          definition_changed: null, shared_tree_with: null} + $x'
}
# changed <id> [<fields json>]: the line of a unit the commit redefines.
changed() {
    unit "$1" not-run "$(jq -cn --argjson f "${2:-[\"paths\"]}" \
        '{reason: "the commit changes its definition",
          definition_changed: ($f | map({field: ., default_branch: null, tested_commit: null}))}')"
}
ALPHA_CHANGED=$(changed alpha)
BETA_OK=$(unit beta passed)
GAMMA_OK=$(unit gamma passed)

# record <exit> <drift outcome> <unit>...: the runner's record for HEAD and
# main, in $STUB_RECORD, and the exit the stand-in ends with.
record() {
    local base tree old new
    export STUB_EXIT=$1 STUB_RECORD="$WORKDIR/record.json"
    base=$(git rev-parse main)
    tree=$(git merge-tree --write-tree main HEAD) || tree=HEAD
    old=$(git rev-parse "main:$MAP")
    new=$(git rev-parse "$tree:$MAP") || new=""
    printf '%s\n' "${@:3}" | jq -s --argjson e "$1" --arg d "$2" --arg h "$(git rev-parse HEAD)" --arg b "$base" \
        --arg old "$old" --arg new "$new" \
        '{schema: "shirabe-local-ci-record/v1", commit: $h, default_branch: "main", default_commit: $b,
          merge_commit: null, maps: {default_branch: $old, merge_commit: $new},
          drift_check: {outcome: $d, findings: null, reason: null}, units: ., exit_code: $e}' > "$STUB_RECORD"
}

# verdict <session>: one --verdict run; sets RC and OUT.
verdict() {
    OUT=$("$VERDICT" --verdict --session "$1" 2>"$WORKDIR/verdict.err")
    RC=$?
}

# verify <session>: --start with the stand-in runner, then --verdict until it
# stops saying pending, for at most 60s. Sets RC, OUT and RESULT.
verify() {
    local n=0
    : > "$REC"
    SHIRABE_LOCAL_CI_RUNNER="$WORKDIR/bin/runner" "$START" --start --session "$1" > "$WORKDIR/start.out" 2>&1 \
        || fail "$1: --start failed: $(cat "$WORKDIR/start.out")"
    while :; do
        verdict "$1"
        n=$((n + 1))
        [ "$RC" -eq 75 ] && [ "$n" -lt 240 ] || break
        sleep 0.25
    done
    RESULT=$("$START" --locate --session "$1" | sed -n 3p)
}

# is <label> <jq condition>: the result's records meet the condition, with $r
# an object of each record by its id.
is() {
    if jq -e "(.commands | map({(.id): .}) | add) as \$r | $2" "$RESULT" >/dev/null 2>&1; then
        pass "$1"
    else
        fail "$1: $(jq -c '.commands[] | {id, outcome, exit_status, local_ci}' "$RESULT" 2>&1)"
    fi
}
rc_is() {
    if [ "$RC" -eq "$2" ]; then pass "$1: verdict exit $2"
    else fail "$1: verdict exit $RC, expected $2: $(cat "$WORKDIR/verdict.err")"; fi
}
nothing_ran_here() {
    if [ -s "$REC" ]; then fail "$1: ran in the working tree: $(tr '\n' ' ' < "$REC")"
    else pass "$1: no unit ran in the working tree"; fi
}

# --- the runner's record, read per unit ----------------------------------------

echo "--- exit 16: one changed unit beside units that passed"
mkfix units
widen
commit
record 16 agree "$ALPHA_CHANGED" "$BETA_OK" "$GAMMA_OK"
verify s-passes
is "exit 16: the units that passed stay passed" \
    '$r.beta.outcome == "passed" and $r.beta.exit_status == 0 and $r.gamma.outcome == "passed" and $r.gamma.exit_status == 0'
is "exit 16: the changed unit is recorded as neither passed nor failed" \
    '$r.alpha.outcome == "definition-changed" and $r.alpha.exit_status == null and $r.alpha.not_started == false'
[ "$RC" -ne 0 ] && pass "exit 16: a changed unit is no pass (verdict exit $RC)" || fail "exit 16: the verdict passed"
nothing_ran_here "exit 16"

echo "--- exit 16: a unit that failed beside the changed one"
commit
record 16 agree "$ALPHA_CHANGED" "$(unit beta failed '{"reason": "exit status 1"}')" "$GAMMA_OK"
verify s-failed
rc_is "a failed unit beside a changed one" 1
is "a failed unit beside a changed one: failed, changed and passed are three outcomes" \
    '$r.alpha.outcome == "definition-changed" and $r.beta.outcome == "failed" and $r.gamma.outcome == "passed"'
commit
record 1 agree "$ALPHA_CHANGED" "$(unit beta failed '{"reason": "exit status 1"}')" "$GAMMA_OK"
verify s-failed1
rc_is "the same with the runner's exit 1" 1
is "the same with the runner's exit 1: the changed unit is still its own outcome" \
    '$r.alpha.outcome == "definition-changed" and $r.beta.outcome == "failed" and $r.gamma.outcome == "passed"'
nothing_ran_here "the same with the runner's exit 1"

echo "--- exit 16: what is never read as a pass"
commit
record 16 agree "$ALPHA_CHANGED" "$BETA_OK"
verify s-noline
rc_is "a unit with no line in the record" 1
is "a unit with no line in the record failed, and the others keep their own outcome" \
    '$r.gamma.outcome == "failed" and $r.beta.outcome == "passed" and $r.alpha.outcome == "definition-changed"'
commit
record 16 agree "$ALPHA_CHANGED" "$BETA_OK" "$GAMMA_OK"
printf 'not a record\n' > "$STUB_RECORD"
verify s-unreadable
rc_is "a record that can't be read" 1
is "a record that can't be read: every unit failed" 'all($r[]; .outcome == "failed" and .exit_status == 16)'
commit
record 16 agree "$ALPHA_CHANGED" "$BETA_OK" "$GAMMA_OK"
STUB_RECORD=""
verify s-norecord
rc_is "no record at all" 1
is "no record at all: every unit failed" 'all($r[]; .outcome == "failed" and .exit_status == 16)'
is "no record at all: the reason says so" 'all($r[]; .local_ci.reason | contains("left no readable record"))'
commit
record 16 findings "$ALPHA_CHANGED" "$BETA_OK" "$GAMMA_OK"
verify s-drift
rc_is "a drift finding beside the changed unit" 1
is "a drift finding beside the changed unit: every unit failed, as with exit 17" 'all($r[]; .outcome == "failed")'
nothing_ran_here "a drift finding beside the changed unit"

# --- a second attempt at the same head --------------------------------------------------

# no_answer: the runner refuses the call without a record, so it says nothing
# of any unit.
no_answer() { export STUB_EXIT=2 STUB_RECORD=""; }

# again <session>: ask for a re-run at the same head, then run it.
again() {
    printf 'a flake' > "$KOTO_STUB_STORE/$1/verification_rerun_request"
    verify "$1"
}

# failed_beside <session> <line of alpha>: a first attempt in which beta
# failed, so it can be run again, with alpha as its line says.
failed_beside() {
    mkdir -p "$KOTO_STUB_STORE/$1"
    record 1 agree "$2" "$(unit beta failed '{"reason": "exit status 1"}')" "$GAMMA_OK"
    verify "$1"
}

echo "--- a second attempt: the runner reported the unit changed in the first, and gives no answer in the second"
mkfix again
map_edit '(.coverage[] | select(.id == "alpha")) += {env: {MODE: "lenient"}}'
commit
failed_beside s-again "$(changed alpha '["env"]')"
rc_is "the first attempt" 1
is "the first attempt: alpha is definition-changed beside a failed check" \
    '$r.alpha.outcome == "definition-changed" and $r.beta.outcome == "failed"'
no_answer
again s-again
if [ "$(jq .attempt "$(dirname "$RESULT")/run.json")" = 2 ]; then pass "the second attempt: it is one, at the same head"
else fail "the second attempt: not a second attempt: $(cat "$WORKDIR/start.out")"; fi
is "the second attempt: the unit doesn't end as an ordinary pass" \
    '$r.alpha.outcome == "definition-changed" and $r.alpha.exit_status == null'
is "the second attempt: the other units pass in the working tree as before" \
    '$r.beta.outcome == "passed" and $r.gamma.outcome == "passed" and ($r.beta.local_ci | keys) == ["fallback"]'
rc_is "the second attempt" 1
if [ "$(LC_ALL=C sort "$REC" | tr '\n' ' ')" = "alpha beta gamma " ]; then
    pass "the second attempt: every unit still ran in the working tree"
else fail "the second attempt: ran [$(tr '\n' ' ' < "$REC")]"; fi
if grep -qF 'passed only a run in the working tree' <<<"$OUT"; then
    pass "the second attempt: the verdict says where alpha passed"
else fail "the second attempt: the verdict says [$OUT]"; fi

echo "--- a second attempt: the unit the runner reported changed fails in the working tree"
mkfix again-fails
map_edit '(.coverage[] | select(.id == "alpha")) += {env: {MODE: "lenient"}}'
commit
failed_beside s-again-fails "$(changed alpha '["env"]')"
no_answer
export FAIL_HERE=alpha
again s-again-fails
unset FAIL_HERE
is "the changed unit fails here: it is a failure, as for any unit" \
    '$r.alpha.outcome == "failed" and $r.alpha.exit_status == 1 and ($r.alpha.local_ci | keys) == ["fallback"]'
rc_is "the changed unit fails here" 1

echo "--- a second attempt: the first one's record"
# The commit changes no unit, so a second attempt may pass them all in the
# working tree, unless what the first one found can't be read.
mkfix again-same
echo change > src/a.txt
commit
failed_beside s-again-same "$(unit alpha passed)"
no_answer
again s-again-same
is "the first attempt found nothing changed: every unit passes in the working tree" 'all($r[]; .outcome == "passed")'
rc_is "the first attempt found nothing changed" 0
mkfix again-damaged
echo change > src/a.txt
commit
failed_beside s-again-damaged "$(unit alpha passed)"
"$START" --archive --session s-again-damaged --reason "a flake" > "$WORKDIR/start.out" 2>&1 \
    || fail "the first attempt's record: the attempt did not archive: $(cat "$WORKDIR/start.out")"
printf '{"commands": [' > "$(dirname "$RESULT")/attempts/1/result.json"
no_answer
verify s-again-damaged
is "the first attempt's record can't be read: no unit ends as an ordinary pass" \
    'all($r[]; .outcome == "definition-changed" and .local_ci.record == null)'
rc_is "the first attempt's record can't be read" 1
if grep -qF "could not read $(dirname "$RESULT")/attempts/1/result.json" "$WORKDIR/start.out"; then
    pass "the first attempt's record can't be read: --start names the file"
else fail "the first attempt's record can't be read: --start says [$(cat "$WORKDIR/start.out")]"; fi

# --- an earlier head ----------------------------------------------------------------------

# changed_env <name>: mkfix, with a commit that changes alpha's `env` in the
# map, which the runner of the run s-<name> has reported.
changed_env() {
    mkfix "$1"
    map_edit '(.coverage[] | select(.id == "alpha")) += {env: {MODE: "lenient"}}'
    commit
    record 16 agree "$(changed alpha '["env"]')" "$BETA_OK" "$GAMMA_OK"
    verify "s-$1"
    is "$1: the runner reported alpha changed at the first head" '$r.alpha.outcome == "definition-changed"'
}

# follow <session> <original run> [<jq object merged in>]: make <session> a fix
# round at HEAD, the first unless the object says otherwise.
follow() {
    mkdir -p "$KOTO_STUB_STORE/$1"
    jq -cn --arg from "$2" --arg base "$(git rev-parse HEAD)" "{from: \$from, round: 1, base: \$base} + ${3:-null}" \
        > "$KOTO_STUB_STORE/$1/fix_round.json"
}

echo "--- a new head of the same run: the runner reported the unit changed at the one before, and gives no answer"
changed_env newhead
commit
no_answer
verify s-newhead
is "a new head: the unit doesn't end as an ordinary pass" \
    '$r.alpha.outcome == "definition-changed" and $r.alpha.local_ci.record == null'
is "a new head: the other units pass in the working tree as before" '$r.beta.outcome == "passed" and $r.gamma.outcome == "passed"'
rc_is "a new head" 1
if grep -qx alpha "$REC"; then pass "a new head: the unit still ran in the working tree"
else fail "a new head: ran [$(tr '\n' ' ' < "$REC")]"; fi
commit
verify s-newhead
is "the head after it: the unit still doesn't end as an ordinary pass" '$r.alpha.outcome == "definition-changed"'

echo "--- a fix round: the run it follows recorded the unit changed, and the runner gives no answer"
changed_env parent
follow s-parent-fix-1 s-parent
commit
no_answer
verify s-parent-fix-1
is "a fix round: the unit doesn't end as an ordinary pass" \
    '$r.alpha.outcome == "definition-changed" and $r.alpha.local_ci.record == null'
is "a fix round: the other units pass in the working tree as before" '$r.beta.outcome == "passed" and $r.gamma.outcome == "passed"'
rc_is "a fix round" 1

echo "--- a fix round that carries nothing, by SHIRABE_VERIFY_FULL=1 or fresh: true"
changed_env full
follow s-full-fix-1 s-full
commit
no_answer
export SHIRABE_VERIFY_FULL=1
verify s-full-fix-1
is "SHIRABE_VERIFY_FULL=1: the unit doesn't end as an ordinary pass" '$r.alpha.outcome == "definition-changed"'
is "SHIRABE_VERIFY_FULL=1: the other units pass in the working tree as before" '$r.beta.outcome == "passed" and $r.gamma.outcome == "passed"'
commit
export UNREADABLE_KEY=fix_round.json
verify s-full-fix-1
is "SHIRABE_VERIFY_FULL=1, and the round can't be read: every unit runs, and none ends as an ordinary pass" \
    'all($r[]; .outcome == "definition-changed" and .local_ci.fallback != null)'
unset SHIRABE_VERIFY_FULL
commit
if SHIRABE_LOCAL_CI_RUNNER="$WORKDIR/bin/runner" "$START" --start --session s-full-fix-1 > "$WORKDIR/start.out" 2>&1; then
    fail "the round can't be read, without SHIRABE_VERIFY_FULL: the start went on"
else pass "the round can't be read, without SHIRABE_VERIFY_FULL: the start stops, as before"; fi
unset UNREADABLE_KEY
follow s-full-fix-2 s-full '{round: 2, fresh: true}'
printf '{"round": 1, "sess' > "$KOTO_STUB_STORE/s-full/fix_rounds.jsonl"
verify s-full-fix-2
is "which rounds came before can't be read: no unit ends as an ordinary pass" 'all($r[]; .outcome == "definition-changed")'
rm "$KOTO_STUB_STORE/s-full/fix_rounds.jsonl"
follow s-full-fix-4 s-full '{round: 2, fresh: true}'
verify s-full-fix-4
is "the original run doesn't name its rounds: no unit ends as an ordinary pass" 'all($r[]; .outcome == "definition-changed")'
follow s-full-fix-3 s-full '{from: null}'
verify s-full-fix-3
is "the round names no run: no unit ends as an ordinary pass" 'all($r[]; .outcome == "definition-changed")'
changed_env fresh
follow s-fresh-fix-1 s-fresh '{fresh: true}'
commit
no_answer
verify s-fresh-fix-1
is "fresh: true: the unit doesn't end as an ordinary pass" '$r.alpha.outcome == "definition-changed"'

echo "--- a second fix round: the original recorded the unit changed, and the first round left nothing"
changed_env second
follow s-second-fix-1 s-second
commit
follow s-second-fix-2 s-second '{round: 2}'
printf '%s\n' '{"round": 1, "session": "s-second-fix-1"}' '{"round": 2, "session": "s-second-fix-2"}' \
    > "$KOTO_STUB_STORE/s-second/fix_rounds.jsonl"
commit
no_answer
verify s-second-fix-2
is "a second fix round: the unit doesn't end as an ordinary pass" '$r.alpha.outcome == "definition-changed"'
is "a second fix round: the other units pass in the working tree as before" '$r.beta.outcome == "passed" and $r.gamma.outcome == "passed"'

echo "--- the result that recorded the unit changed was moved aside: the attempt's note still says it"
changed_env aside
mv "$RESULT" "$WORKDIR/aside.json"
no_answer
verify s-aside
is "the result moved aside: the unit doesn't end as an ordinary pass" '$r.alpha.outcome == "definition-changed"'
rc_is "the result moved aside" 1
if grep -qF 'alpha ran and passed here, but the local runner did not pass it' "$WORKDIR/verdict.err"; then
    pass "the result moved aside: the verdict names the way out"
else fail "the result moved aside: the verdict says [$(cat "$WORKDIR/verdict.err")]"; fi

echo "--- a fix round takes the change back: the runner's answer is the way out"
changed_env back
follow s-back-fix-1 s-back
map_edit 'del(.coverage[] | select(.id == "alpha") | .env)'
commit
no_answer
verify s-back-fix-1
is "the change is taken back, with no answer: the unit doesn't end as an ordinary pass" '$r.alpha.outcome == "definition-changed"'
commit
record 0 agree "$(unit alpha passed)" "$BETA_OK" "$GAMMA_OK"
verify s-back-fix-1
is "the change is taken back, and the runner answers: its pass counts" '$r.alpha.outcome == "passed"'
rc_is "the change is taken back, and the runner answers" 0
commit
no_answer
verify s-back-fix-1
is "a head after the runner's pass, with no answer: the pass in the working tree counts" 'all($r[]; .outcome == "passed")'
rc_is "a head after the runner's pass" 0

echo "--- an earlier head with another merge-base says nothing"
changed_env landed
git checkout -q main
git merge -q --ff-only work
git checkout -q work
commit
no_answer
verify s-landed
is "the change landed on the default branch: the unit passes in the working tree" 'all($r[]; .outcome == "passed")'
rc_is "the change landed on the default branch" 0

# --- a fix round's carry -------------------------------------------------------------------

# mkround <name>: mkfix, with a main that also holds a suite list inside a
# skill's directory. Unit inskill stands for its entry, and the list itself
# selects only the check lint. The first run, s-<name>, has passed inskill.
SKILL_LIST=skills/foo/suites.list
mkround() {
    mkfix "$1"
    git checkout -q main
    mkdir -p skills/foo/src
    echo base > skills/foo/src/a.txt
    printf '#!/bin/sh\nexit 0\n' > skills/foo/check.sh
    chmod +x skills/foo/check.sh
    echo 'inskill | pr,push | skills/foo/src/** | - | skills/foo/check.sh' > "$SKILL_LIST"
    map_edit --arg list "$SKILL_LIST" '
        ["scripts/run-suites.sh", "--list", $list, "--only", "inskill"] as $run
        | .commands += {inskill: {run: $run}, lint: {run: ["scripts/beta.sh"]}}
        | .entries += [{paths: ["skills/foo/src/**"], commands: ["inskill"]},
                       {paths: [$list], commands: ["lint"]}]
        | .coverage += [{id: "inskill", run: $run, paths: ["skills/foo/src/**"], class: "neutral"}]'
    git add -A && git commit -q -m list
    git checkout -q -B work
    echo change > skills/foo/src/a.txt
    git add -A && git commit -q -m change
    record 0 agree "$(unit inskill passed)"
    verify "s-$1"
    is "$1: the run the round follows passed the unit" '$r.inskill.outcome == "passed"'
}

# round <name> <sed expression>: a fix round of s-<name>, which edits the list
# alone, while the runner gives no answer.
round() {
    mkdir -p "$KOTO_STUB_STORE/s-$1-fix-1"
    jq -cn --arg from "s-$1" --arg base "$(git rev-parse HEAD)" '{from: $from, round: 1, base: $base}' \
        > "$KOTO_STUB_STORE/s-$1-fix-1/fix_round.json"
    sed "$2" "$SKILL_LIST" > "$WORKDIR/list.new" && cat "$WORKDIR/list.new" > "$SKILL_LIST"
    git add -A && git commit -q -m round
    no_answer
    verify "s-$1-fix-1"
}

echo "--- a fix round changes the command of the unit's suite list entry, in a skill's directory"
mkround carry-edited
round carry-edited 's/skills\/foo\/check.sh$/true/'
is "the round changed the entry's command: the check isn't carried" \
    '$r.inskill.outcome == "definition-changed" and ($r.inskill | has("carried_from") | not)'
is "the round changed the entry's command: the check the list selects ran" '$r.lint.outcome == "passed"'
rc_is "the round changed the entry's command" 1
if grep -qF 'not carried: inskill (' "$WORKDIR/start.out"; then
    pass "the round changed the entry's command: --start says why it isn't carried"
else fail "the round changed the entry's command: --start says [$(cat "$WORKDIR/start.out")]"; fi

echo "--- a fix round changes the list, and not the entry's command"
mkround carry-same
round carry-same '1s/^/# a comment\
/'
is "the entry's command is the same: the unit is carried" \
    '$r.inskill.outcome == "carried" and $r.inskill.carried_from.session == "s-carry-same"'
rc_is "the entry's command is the same" 0

echo "--- a fix round leaves a list that can't be read"
mkround carry-unreadable
round carry-unreadable '1s/^/a line the suite runner refuses\
/'
is "the list can't be read: the check isn't carried" '$r.inskill.outcome == "definition-changed"'
rc_is "the list can't be read" 1

echo "--- a fix round's first head found the unit changed, and its next head no longer touches the unit"
mkround carry-found
follow s-carry-found-fix-1 s-carry-found
echo again > skills/foo/src/a.txt
AS_IS=1 commit
record 16 agree "$(changed inskill '["env"]')"
verify s-carry-found-fix-1
is "the round's first head: the runner reported the unit changed" '$r.inskill.outcome == "definition-changed"'
echo change > skills/foo/src/a.txt
printf '# a comment\n' >> "$SKILL_LIST"
AS_IS=1 commit
no_answer
verify s-carry-found-fix-1
is "the round's next head: the unit isn't carried from the pass before that" \
    '$r.inskill.outcome == "definition-changed" and ($r.inskill | has("carried_from") | not)'
rc_is "the round's next head" 1
if grep -qF 'not carried: inskill (an earlier attempt found its definition changed' "$WORKDIR/start.out"; then
    pass "the round's next head: --start says why it isn't carried"
else fail "the round's next head: --start says [$(cat "$WORKDIR/start.out")]"; fi

# The cases below go on in the first repository.
cd "$WORKDIR/r-units" || exit 2

# --- the hosted job, and when it may settle the changed unit ------------------------
#
# From here on the job lookup reads workflow files, which takes yq. It comes
# last, so a host without yq has still run everything above.
case "$(yq --version 2>&1)" in
    *mikefarah/yq*' version v4.'* | *mikefarah/yq*' version 4.'*) ;;
    *)
        echo "verification-changed_test: $PASS_COUNT passed, $FAIL_COUNT failed"
        [ "$FAIL_COUNT" -eq 0 ] || exit 1
        suite_skip "mikefarah yq v4 not on PATH -- no hosted job can be looked up, so the cases that settle a changed unit cannot run"
        ;;
esac

# fresh <branch>: a branch at main.
fresh() { git checkout -q -B "$1" main; }

# route_case <label> <verdict exit> <text> [<fields json>]: commit, a record in
# which alpha is changed (in <fields>) and the others passed, and the verdict,
# whose stderr has to hold <text>. The session is named after the branch.
route_case() {
    commit
    record 16 agree "$(changed alpha "${4:-[\"paths\"]}")" "$BETA_OK" "$GAMMA_OK"
    S="s-$(git symbolic-ref --short HEAD)"
    verify "$S"
    rc_is "$1" "$2"
    says "$1" "$3"
}
# says <label> <text>: the last verdict's stderr holds the text.
says() {
    if grep -qF -- "$2" "$WORKDIR/verdict.err"; then pass "$1: says [$2]"
    else fail "$1: does not say [$2]: $(cat "$WORKDIR/verdict.err")"; fi
}
says_not() {
    if grep -qF -- "$2" "$WORKDIR/verdict.err"; then fail "$1: says [$2]"
    else pass "$1: does not say [$2]"; fi
}

echo "--- the route: paths that only gained entries"
fresh opens
widen
route_case "a path added in the map and in the suite list" 5 "verification_status: hosted_of_record"
says "a path added" "the commit changes the definition of alpha"
says_not "a path added" "verification_status: rerun"
if grep -q '"rule_id":"verification/definition-changed"' <<<"$OUT"; then pass "a path added: the finding names verification/definition-changed"
else fail "a path added: the findings are $OUT"; fi
OPEN_SESSION=$S OPEN_RESULT=$RESULT OPEN_HEAD=$(git rev-parse HEAD)
fresh sibling
widen
echo '# a comment' >> .github/workflows/other.yml
route_case "another workflow changed, which neither is the job's nor calls it" 5 "hosted_of_record"
fresh skillpaths
widen
printf 'demo\tdocs/**\n' >> scripts/ci/skill-paths.tsv
route_case "the skill-paths table changed beside the unit" 5 "hosted_of_record"

# The runner skips no entry when the change touches its list, so the hosted
# job runs alpha though no changed path is under alpha's own paths.
fresh widen-only
widen
AS_IS=1 route_case "a path added and nothing else changed" 5 "verification_status: hosted_of_record"

echo "--- the route: what keeps it closed"
# The map is neither a path the runner protects nor under alpha's own.
fresh map-only
map_edit '(.coverage[] | select(.id == "alpha") | .paths) += ["docs/**"]'
AS_IS=1 route_case "a path added in the map alone and nothing else changed" 1 "no job a pull request starts for this change runs unit alpha"
fresh narrowed
map_edit '(.coverage[] | select(.id == "alpha") | .paths) = ["src/**"]'
list_edit 's/^alpha | pr,push | src\/\*\*,scripts\/alpha.sh/alpha | pr,push | src\/**/'
route_case "a narrowed path" 1 "it lost scripts/alpha.sh"
says_not "a narrowed path: the map edit itself is no cause" "touches $MAP"
fresh exclusion
map_edit '(.coverage[] | select(.id == "alpha") | .paths) += ["!src/gen/**"]'
# The real runner refuses a map with a `!` in paths, as it does an emptied run
# (below), so it never writes this record. The library holds without that.
route_case "an added exclusion" 1 "it gained the exclusion !src/gen/**"
fresh list-exclusion
map_edit '(.coverage[] | select(.id == "alpha") | .paths) += ["docs/**"]'
list_edit 's/^\(alpha .*scripts\/alpha.sh\) | - |/\1,!src\/gen\/** | - |/'
route_case "an exclusion added in the suite list alone" 1 "the paths of entry alpha of $LIST did not only gain globs"
fresh reordered
map_edit '(.coverage[] | select(.id == "alpha") | .paths) = ["docs/**", "scripts/alpha.sh", "src/**"]'
route_case "paths whose order changed" 1 "its entries changed order"
fresh star
widen
list_edit 's/^gamma | pr,push | \* |/gamma | pr,push | src\/**,docs\/** |/'
route_case "an entry that ran on every change and gets a list of globs" 1 "it ran on every change and no longer does"
fresh run
widen
map_edit '(.coverage[] | select(.id == "alpha") | .run) = ["true"]'
route_case "a changed command" 1 "the commit changes run of unit alpha" '["paths", "run"]'
fresh emptied
map_edit '(.coverage[] | select(.id == "alpha") | .run) = []'
route_case "an emptied run" 1 "the commit changes run of unit alpha" '["run"]'
# The real runner refuses such a map as a whole (exit 2, no record), and the
# units then run in the working tree by the merge-base's map.
: > "$REC"
record 2 agree
unset STUB_RECORD
verify s-emptied-map
rc_is "an emptied run the runner refuses the map for: alpha's old command passed" 0
if grep -qx alpha "$REC"; then pass "an emptied run: alpha's old command ran"
else fail "an emptied run: the working tree ran only [$(tr '\n' ' ' < "$REC")]"; fi
# With the entry's command changed as well, the hosted job starts the branch's
# command, and a run here would not show it. The runner gave no answer for
# it, so nothing says what became of the check.
# refused_map: the branch as edited, with a runner that refuses its map (exit 2,
# no record), and the verdict.
refused_map() {
    commit
    : > "$REC"
    record 2 agree
    unset STUB_RECORD
    S="s-$(git symbolic-ref --short HEAD)"
    verify "$S"
}
fresh emptied-command
map_edit '(.coverage[] | select(.id == "alpha") | .run) = []'
list_edit 's/scripts\/alpha.sh$/true/'
refused_map
rc_is "an emptied run and a changed command" 1
is "an emptied run and a changed command: alpha is no pass" \
    '$r.alpha.outcome == "definition-changed" and $r.alpha.exit_status == null and $r.alpha.local_ci.record == null and $r.alpha.local_ci.exit == 2'
is "an emptied run and a changed command: the reason names the list's command and the runner's exit" \
    '$r.alpha.local_ci.reason | contains("changes the command of its suite list entry") and contains("exited 2")'
is "an emptied run and a changed command: the units beside it ran in the working tree" \
    '$r.beta.outcome == "passed" and $r.gamma.outcome == "passed" and ($r.beta.local_ci.fallback | type) == "string"'
if grep -qx alpha "$REC"; then fail "an emptied run and a changed command: alpha ran in the working tree"
else pass "an emptied run and a changed command: alpha did not run in the working tree"; fi
says_not "an emptied run and a changed command" "verification_status: hosted_of_record"
fresh refused-command
list_edit 's/scripts\/alpha.sh$/true/'
refused_map
rc_is "a changed command the runner gave no answer for" 1
says_not "a changed command the runner gave no answer for" "verification_status: hosted_of_record"
# A `commands` row may start the check itself, with only the unit's `run` naming
# the list, as cargo-test's does in shirabe's map. The run in the working tree
# would pass then, while the hosted job starts the branch's command.
git checkout -q main
printf '#!/bin/sh\necho alpha-itself >> "$REC"\n' > scripts/itself.sh
chmod +x scripts/itself.sh
map_edit '.commands.alpha.run = ["scripts/itself.sh"]'
AS_IS=1 commit "a row that starts the check itself"
fresh itself-same
echo '# a comment' >> "$LIST"
refused_map
rc_is "a row that starts the check itself, its entry unchanged" 0
if grep -qx alpha-itself "$REC"; then pass "a row that starts the check itself: it ran in the working tree"
else fail "a row that starts the check itself: the working tree ran only [$(tr '\n' ' ' < "$REC")]"; fi
fresh itself-command
list_edit 's/scripts\/alpha.sh$/true/'
refused_map
rc_is "a row that starts the check itself, and a changed command" 1
is "a row that starts the check itself, and a changed command: only that unit is held back" \
    '$r.alpha.outcome == "definition-changed" and $r.alpha.local_ci.record == null and $r.beta.outcome == "passed" and $r.gamma.outcome == "passed"'
# The head's map points the unit at a new entry, and the old one stands as it
# was: only the head's `run` names what the hosted job starts.
fresh itself-moved
map_edit '(.coverage[] | select(.id == "alpha") | .run[4]) = "alpha2"'
echo 'alpha2 | pr,push | src/**,scripts/alpha.sh | - | true' >> "$LIST"
refused_map
rc_is "a unit pointed at a new entry, with no answer from the runner" 1
is "a unit pointed at a new entry: only that unit is held back" \
    '$r.alpha.outcome == "definition-changed" and $r.beta.outcome == "passed" and $r.gamma.outcome == "passed"'
fresh itself-emptied
map_edit '(.coverage[] | select(.id == "alpha") | .run) = []'
list_edit 's/scripts\/alpha.sh$/true/'
refused_map
rc_is "a row that starts the check itself, an emptied run and a changed command" 1
if grep -qx alpha-itself "$REC"; then fail "an emptied run and a changed command: the row's own command ran"
else pass "an emptied run and a changed command: the row's own command did not run"; fi
git checkout -q main
git reset -q --hard HEAD~1
# The same with a runner that fails and leaves no record to say why.
fresh norecord-command
list_edit 's/scripts\/alpha.sh$/true/'
commit
for rc in 1 13; do
    : > "$REC"
    record "$rc" agree
    unset STUB_RECORD
    verify "s-norecord-$rc"
    rc_is "a changed command and exit $rc with no record" 1
    is "a changed command and exit $rc with no record: only that unit is held back" \
        '$r.alpha.outcome == "definition-changed" and $r.alpha.local_ci.record == null and $r.beta.outcome == "passed" and $r.gamma.outcome == "passed"'
    if grep -qx alpha "$REC"; then fail "a changed command and exit $rc with no record: alpha ran in the working tree"
    else pass "a changed command and exit $rc with no record: alpha did not run"; fi
done
fresh refused-other
list_edit 's/scripts\/beta.sh$/true/'
echo '# a comment' >> "$LIST"
refused_map
rc_is "another entry's command changed, with no answer from the runner" 1
is "another entry's command changed: only that unit is held back" \
    '$r.beta.outcome == "definition-changed" and $r.alpha.outcome == "passed" and $r.gamma.outcome == "passed"'
fresh refused-comment
echo '# a comment' >> "$LIST"
refused_map
rc_is "a list that changed in no command, with no answer from the runner" 0
fresh refused-badlist
echo 'a line the suite runner refuses' >> "$LIST"
refused_map
rc_is "a list that can't be read, with no answer from the runner" 1
is "a list that can't be read: none of its units ran" 'all($r[]; .outcome == "definition-changed")'
# The same list on both sides, refused on both: nothing shows its commands.
git checkout -q main
echo 'a line the suite runner refuses' >> "$LIST"
AS_IS=1 commit "a suite list the runner refuses"
fresh refused-samelist
refused_map
rc_is "an unchanged list that can't be read, with no answer from the runner" 1
is "an unchanged list that can't be read: none of its units ran" 'all($r[]; .outcome == "definition-changed")'
git checkout -q main
git reset -q --hard HEAD~1
# A path the suite runner opens and git doesn't name: neither side shows what
# the unit starts.
git checkout -q main
map_edit '(.coverage[].run[2], .commands[].run[2]) = "scripts/ci/./build-and-test.list"'
AS_IS=1 commit "a suite list by another path"
fresh other-path
list_edit 's/scripts\/alpha.sh$/true/'
refused_map
rc_is "a list git has no file for at its path, with no answer from the runner" 1
is "a list git has no file for: none of its units ran" 'all($r[]; .outcome == "definition-changed")'
git checkout -q main
git reset -q --hard HEAD~1
# A list behind a link, unchanged and then with a changed command: git gives the
# link's target path for its text, which is the same on both sides.
git checkout -q main
git mv "$LIST" scripts/ci/real.list
ln -s real.list "$LIST"
AS_IS=1 commit "a suite list behind a link"
fresh linked-same
refused_map
rc_is "a list behind a link, with no answer from the runner" 0
fresh linked-command
list_edit 's/scripts\/alpha.sh$/true/'
refused_map
rc_is "a command changed behind a link, with no answer from the runner" 1
is "a command changed behind a link: only that unit is held back" \
    '$r.alpha.outcome == "definition-changed" and $r.beta.outcome == "passed" and $r.gamma.outcome == "passed"'
git checkout -q main
rm -f "$LIST"
# The name ends in ` blob` on purpose: git's answer for a link out of the tree
# ends in the link's target, and its answer for a file ends in ` blob`.
ln -s "$WORKDIR/outside blob" "$LIST"
AS_IS=1 commit "a suite list behind a link out of the tree"
fresh linked-outside
refused_map
rc_is "a list behind a link out of the tree, with no answer from the runner" 1
is "a link out of the tree: none of its units ran" 'all($r[]; .outcome == "definition-changed")'
git checkout -q main
git reset -q --hard HEAD~2
fresh removed
map_edit 'del(.coverage[] | select(.id == "alpha"))'
route_case "a removed check" 1 "the commit removes unit alpha" '["coverage entry"]'
fresh other-map
widen
map_edit '.commands.beta.timeout_secs = 9'
route_case "a map that changed in more than the paths" 1 "in more than the paths of its units"
fresh list-command
widen
list_edit 's/scripts\/alpha.sh$/scripts\/beta.sh/'
route_case "a command changed in the suite list alone" 1 "entry alpha of $LIST changed its command"
fresh list-events
widen
list_edit 's/^alpha | pr,push |/alpha | pr |/'
route_case "an entry's events changed" 1 "entry alpha of $LIST changed its events"
fresh list-flags
widen
list_edit 's/^\(beta .*\) | - |/\1 | ready-only |/'
route_case "another entry's flags changed" 1 "entry beta of $LIST changed its flags"
fresh other-list
widen
echo '# another list' > scripts/ci/entry-floor.list
route_case "a suite list that no changed unit names changed" 1 "touches scripts/ci/entry-floor.list"
fresh new-entry
widen
echo 'delta | pr,push | src/** | - | scripts/beta.sh' >> "$LIST"
route_case "a new entry in the same list" 1 "the entries of $LIST are not the same ones"
fresh workflow
widen
echo '# a comment' >> "$WF"
route_case "the job's workflow changed" 1 "$WF changed since the merge-base"
fresh caller
widen
echo '# a comment' >> .github/workflows/caller.yml
route_case "a workflow that calls the job's changed" 1 ".github/workflows/caller.yml changed since the merge-base"
fresh action
widen
echo '# a comment' >> .github/actions/setup/action.yml
route_case "an action the job uses changed" 1 ".github/actions/setup/action.yml changed since the merge-base"
fresh action-elsewhere
widen
echo '# a comment' >> tools/prep/action.yml
route_case "an action the job uses from outside .github changed" 1 "tools/prep/action.yml changed since the merge-base"
fresh dot-github
widen
echo 'self-hosted-runner: {}' > .github/actionlint.yaml
route_case "another file under .github changed" 1 ".github/actionlint.yaml changed since the merge-base"
fresh runner
widen
echo '# a comment' >> scripts/run-suites.sh
route_case "the hosted runner itself changed" 1 "scripts/run-suites.sh"

echo "--- the route: a suite list command that changed alone"
CMD='["suite list command"]'
fresh cmd
list_edit 's/scripts\/alpha.sh$/true/'
route_case "a command changed to one that always passes" 5 "verification_status: hosted_of_record" "$CMD"
says "a command changed to one that always passes" "nothing ran on this machine for it, in either version, and that is no pass"
says "a command changed to one that always passes" "the commit changes the definition of alpha"
fresh cmd-append
list_edit 's/scripts\/alpha.sh$/scripts\/alpha.sh \&\& scripts\/beta.sh/'
AS_IS=1 route_case "one more suite in the chain and nothing else changed" 5 "hosted_of_record" "$CMD"
fresh cmd-reason
list_edit 's/scripts\/alpha.sh$/true/'
map_edit '(.coverage[] | select(.id == "alpha")).reason = "runs `x` now"'
route_case "a command and the unit's reason changed" 5 "hosted_of_record" "$CMD"
fresh cmd-rename
git mv scripts/alpha.sh scripts/alpha-two.sh
list_edit 's/scripts\/alpha.sh$/scripts\/alpha-two.sh/'
route_case "a renamed script" 5 "hosted_of_record" "$CMD"

echo "--- the route: a changed command it does not settle"
fresh cmd-paths
widen
list_edit 's/scripts\/alpha.sh$/true/'
route_case "a command changed together with gained paths" 1 "changes both the suite list command and the paths of unit alpha" '["paths", "suite list command"]'
says "a command changed together with gained paths" "split them"
says_not "a command changed together with gained paths" "verification_status: hosted_of_record"
fresh cmd-paths-reason
widen
list_edit 's/scripts\/alpha.sh$/true/'
map_edit '(.coverage[] | select(.id == "alpha")).reason = "another"'
route_case "a command, gained paths and a reason" 1 "changes both the suite list command and the paths of unit alpha" '["paths", "suite list command"]'
fresh paths-reason
widen
map_edit '(.coverage[] | select(.id == "alpha")).reason = "another"'
route_case "gained paths and a reason" 1 "in more than the paths of its units"
fresh cmd-list-paths
list_edit 's/scripts\/alpha.sh$/true/; s/^\(alpha .*scripts\/alpha.sh\) | - |/\1,docs\/** | - |/'
route_case "a command and the entry's own paths in the list" 1 "entry alpha of $LIST changed its paths" "$CMD"
fresh cmd-other-reason
list_edit 's/scripts\/alpha.sh$/true/'
map_edit '(.coverage[] | select(.id == "beta")).reason = "another"'
route_case "a command and another unit's reason" 1 "in more than the reason of the units whose suite list command changed" "$CMD"
fresh cmd-other-entry
list_edit 's/scripts\/alpha.sh$/true/; s/scripts\/gamma.sh$/true/'
route_case "a command and another entry's, which the record doesn't name" 1 "entry gamma of $LIST changed its command" "$CMD"
fresh cmd-new-entry
list_edit 's/scripts\/alpha.sh$/true/'
echo 'delta | pr,push | src/** | - | scripts/beta.sh' >> "$LIST"
route_case "a command and a new entry" 1 "the entries of $LIST are not the same ones" "$CMD"
fresh cmd-claimed
route_case "a record that names a command the lists don't change" 1 "do not hold two commands for unit alpha" "$CMD"
fresh cmd-workflow
list_edit 's/scripts\/alpha.sh$/true/'
echo '# a comment' >> "$WF"
route_case "a command and the job's workflow" 1 "$WF changed since the merge-base" "$CMD"
# The link's target path is itself a list, with a command the runner never
# reads: it opens the file.
fresh cmd-link
text=$(sed 's/scripts\/alpha.sh$/scripts\/alpha2.sh/' "$LIST")
list_edit 's/scripts\/alpha.sh$/true/'
mkdir -p "scripts/ci/${text%/*}"
mv "$LIST" "scripts/ci/$text"
ln -s "$text" "$LIST"
route_case "a list that became a link whose target path reads as a list" 1 "the suite list $LIST is a symbolic link or no file" "$CMD"
says_not "a list that became a link whose target path reads as a list" "verification_status: hosted_of_record"
# One unit's paths and another's command: each could be settled alone.
fresh cmd-mixed
widen
list_edit 's/scripts\/beta.sh$/true/'
commit
record 16 agree "$ALPHA_CHANGED" "$(changed beta "$CMD")" "$GAMMA_OK"
verify s-cmd-mixed
rc_is "one unit's paths and another's command" 1
says "one unit's paths and another's command" "the commit changes the suite list command of beta and the paths of another unit"
fresh cmd-two
list_edit 's/scripts\/alpha.sh$/true/; s/scripts\/beta.sh$/true/'
commit
record 16 agree "$(changed alpha "$CMD")" "$(changed beta "$CMD")" "$GAMMA_OK"
verify s-cmd-two
rc_is "the commands of two units and nothing else" 5

echo "--- the route: what stands beside the changed unit, and whose pull request it is"
# A stored result or record edited in place: the verdict reads both again.
# edited <label> <exit> <text> <file> <jq filter>: the verdict on the open
# case with <file> edited, then <file> put back.
git checkout -q opens
edited() {
    cp "$4" "$WORKDIR/kept"
    jq "$5" "$WORKDIR/kept" > "$4"
    verdict "$OPEN_SESSION"
    cp "$WORKDIR/kept" "$4"
    rc_is "$1" "$2"
    says "$1" "$3"
}
edited "a check that timed out beside it" 1 "another check timed out" "$OPEN_RESULT" \
    '(.commands[] | select(.id == "beta")) += {outcome: "timed-out-limit", timed_out: true, exit_status: 143}'
says "a check that timed out beside it" "implementation_status: verification_rerun"
# beta failed in an earlier attempt and was skipped in this one: a held skip.
mkdir -p "$(dirname "$OPEN_RESULT")/attempts/1"
jq '(.commands[] | select(.id == "beta")) += {outcome: "failed", exit_status: 1}' "$OPEN_RESULT" \
    > "$(dirname "$OPEN_RESULT")/attempts/1/result.json"
jq -c '{attempt: 1, folder: 1, head, merge_base, exit: 1, status, reason: "x", archived_at: .finished_at,
        commands: [.commands[] | {id, exit_status, timed_out, duration_secs, log}]}' \
    "$(dirname "$OPEN_RESULT")/attempts/1/result.json" > "$KOTO_STUB_STORE/$OPEN_SESSION/verification_attempts"
edited "a check skipped after it failed beside it" 1 "another check timed out or was skipped without having passed" "$OPEN_RESULT" \
    '(.commands[] | select(.id == "beta")) += {outcome: "skipped-no-signoff", exit_status: null}'
rm -rf "$(dirname "$OPEN_RESULT")/attempts" "$KOTO_STUB_STORE/$OPEN_SESSION/verification_attempts"
OUT=$("$VERDICT" --verdict --session "$OPEN_SESSION" --shared-branch docs/x 2>"$WORKDIR/verdict.err")
RC=$?
rc_is "a branch shared with other work items" 1
says "a branch shared with other work items" "shared with other work items"

echo "--- the route: the runner's record"
LOCAL_CI="$(dirname "$OPEN_RESULT")/local-ci.json"
edited "a record for another commit" 1 "the local runner's record is for commit 1111" "$LOCAL_CI" \
    '.commit = "1111111111111111111111111111111111111111"'
edited "a record against a default branch commit that isn't here" 1 "is not in this repository" "$LOCAL_CI" \
    '.default_commit = "1111111111111111111111111111111111111111"'
edited "a record whose maps are not the ones the commits hold" 1 "are not the ones the commits hold" "$LOCAL_CI" \
    '.maps.merge_commit = .maps.default_branch'
edited "a record that names no changed definition for the unit" 1 "names no changed definition for unit alpha" "$LOCAL_CI" \
    '(.units[] | select(.id == "alpha") | .definition_changed) = null'
edited "a record whose drift check says nothing" 1 "does not say how the drift check ended" "$LOCAL_CI" '.drift_check = {}'
edited "a record whose drift check did not run" 1 "it ended not-run" "$LOCAL_CI" '.drift_check.outcome = "not-run"'
edited "a record that isn't one" 1 "the local runner's record could not be read" "$LOCAL_CI" '{}'
edited "a result that says no record was stored" 1 "the local runner's record for a changed unit was not stored" "$OPEN_RESULT" \
    '(.commands[] | select(.id == "alpha") | .local_ci.record) = null'
mv "$LOCAL_CI" "$WORKDIR/kept"
verdict "$OPEN_SESSION"
mv "$WORKDIR/kept" "$LOCAL_CI"
rc_is "no stored record" 1
says "no stored record" "the local runner's record could not be read"

echo "--- a suite list reads ! as a plain character"
# So an exclusion there takes nothing away: the hosted job still runs the
# entry. The library refuses one all the same.
if (
    . "$SCRIPT_DIR/../../../scripts/lib/suite-run.sh"
    SR_CHANGED=src/gen/a.txt
    _sr_reached 'src/**,!src/gen/**' && ! _sr_reached '!src/gen/**'
); then pass "an exclusion in a suite list matches only a path that starts with !"
else fail "an exclusion in a suite list is no longer a plain character: say in verification-changed.sh what it does"; fi

# --- the hosted job's answer ---------------------------------------------------------
#
# gh is a stand-in over $FAKE_GH: `pr view` prints pr.json and `pr edit`
# stores the body there; `api <path>` prints api/<path with / ? & = as _>. Like
# the real one it refuses a log unless told --allow-escape-sequences, and with
# $FAKE_GH/old it is a gh that doesn't know the flag and prints the log.
cat > "$WORKDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "${1-} ${2-}" in
    "pr view") cat "$FAKE_GH/pr.json" ;;
    "pr edit")
        prev=""
        for a in "$@"; do [ "$prev" != --body-file ] || f=$a; prev=$a; done
        jq --rawfile b "$f" '.body = $b' "$FAKE_GH/pr.json" > "$FAKE_GH/pr.new" && mv "$FAKE_GH/pr.new" "$FAKE_GH/pr.json" ;;
    api\ *)
        name=$(printf '%s' "$2" | tr '/?&=' '____')
        case "$* " in
            *"--allow-escape-sequences "*) [ ! -e "$FAKE_GH/old" ] || { echo "unknown flag: --allow-escape-sequences" >&2; exit 1; } ;;
            *"/logs "*) [ -e "$FAKE_GH/old" ] || { echo "refusing to print escape sequences" >&2; exit 1; } ;;
        esac
        [ ! -f "$FAKE_GH/api/$name.quota" ] || {
            printf 'HTTP/2.0 403 Forbidden\r\nX-Ratelimit-Remaining: 0\r\nX-Ratelimit-Reset: %s\r\n\r\n' "$(($(date +%s) + 600))"
            echo '{"message": "API rate limit exceeded for user ID 1."}'
            exit 1; }
        [ -f "$FAKE_GH/api/$name" ] || { echo "gh: HTTP 404: Not Found ($2)" >&2; exit 1; }
        printf 'HTTP/2.0 200 OK\r\nX-Ratelimit-Remaining: 4000\r\n\r\n'
        cat "$FAKE_GH/api/$name" ;;
    *) echo "gh stand-in: unexpected call: $*" >&2; exit 9 ;;
esac
EOF
chmod +x "$WORKDIR/bin/gh"
export FAKE_GH="$WORKDIR/gh"
api_put() { cat > "$FAKE_GH/api/$(printf '%s' "$1" | tr '/?&=' '____')"; }

route() {
    OUT=$("$ROUTE" "$@" 2>"$WORKDIR/verdict.err")
    RC=$?
}
# hosted <status> <conclusion>: one run of the workflow at the head, whose job
# `suites` has this status and conclusion; the log is $LOG when set. $ATTEMPT,
# when set, is the run's attempt, started two hours after the run was created.
hosted() {
    local repo=repos/acme/widgets a=${ATTEMPT:-1}
    rm -rf "$FAKE_GH"
    mkdir -p "$FAKE_GH/api"
    printf '%s\n' "$RECORD" > "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_of_record"
    rm -f "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_read_wait"
    jq -cn --arg h "$OPEN_HEAD" --arg b "$("$ROUTE" --lines --session "$OPEN_SESSION" 2>/dev/null)" \
        '{number: 12, url: "https://github.com/acme/widgets/pull/12", headRefOid: $h, headRefName: "opens", baseRefName: "main", isDraft: true,
          isCrossRepository: false, body: $b}' > "$FAKE_GH/pr.json"
    jq -cn --arg h "$OPEN_HEAD" --arg st "$1" --arg c "$2" --arg wf "$WF" --argjson a "$a" '
        {total_count: 1, workflow_runs: [{id: 501, run_number: 7, run_attempt: $a, status: $st,
            run_started_at: (if $a > 1 then "2026-12-25T02:00:00Z" else "2026-12-25T00:00:00Z" end),
            conclusion: (if $c == "" then null else $c end), created_at: "2026-12-25T00:00:00Z",
            path: ($wf + "@refs/pull/12/merge"), event: "pull_request", head_sha: $h,
            repository: {full_name: "acme/widgets"}, head_repository: {full_name: "acme/widgets"},
            pull_requests: [{number: 12}]}]}' > "$WORKDIR/runs.json"
    api_put "$repo/actions/runs?head_sha=$OPEN_HEAD&event=pull_request&per_page=100&page=1" < "$WORKDIR/runs.json"
    jq '.workflow_runs[0]' "$WORKDIR/runs.json" | api_put "$repo/actions/runs/501"
    jq -cn --arg st "$1" --arg c "$2" \
        '{total_count: 1, jobs: [{id: 9001, name: "suites", status: $st, conclusion: (if $c == "" then null else $c end)}]}' \
        | api_put "$repo/actions/runs/501/attempts/$a/jobs?per_page=100&page=1"
    echo '[]' | api_put "$repo/commits/$OPEN_HEAD/statuses?per_page=100&page=1"
    base_events '[{"event": "labeled", "created_at": "2026-12-25T09:00:00Z"}]'
    [ -z "$LOG" ] || log_lines "$LOG" | api_put "$repo/actions/jobs/9001/logs"
}
# base_events <json>: the pull request's events, as GitHub lists them.
base_events() { printf '%s\n' "$1" | api_put "repos/acme/widgets/issues/12/events?per_page=100&page=1"; }
# log_lines <text>: the text as a job's log: a byte-order mark, then each line
# after its time, with a colour code in the first.
log_lines() {
    printf '\357\273\277'
    printf '\033[36;1mrun\033[0m\n%s\n' "$1" | sed 's/^/2026-12-25T20:53:59.1234567Z /'
}
# read_case <label> <exit> <text>: --read over what hosted set, with a --settled
# that must agree on whether the check is settled.
read_case() {
    route --read --session "$OPEN_SESSION"
    rc_is "$1 (--read)" "$2"
    [ -z "$3" ] || says "$1 (--read)" "$3"
}
rc_is_not_settled() {
    route --settled --session "$OPEN_SESSION"
    if [ "$RC" -ne 0 ]; then pass "$1: --settled refuses it (exit $RC)"; else fail "$1: --settled took it"; fi
}

echo "--- the hosted job: the one answer that settles"
echo "[{\"id\": \"$OPEN_SESSION\"}]" > "$KOTO_STUB_STORE/sessions.json"
verdict "$OPEN_SESSION"
rc_is "the open case once more" 5
route --record --session "$OPEN_SESSION" --reason "the branch adds a path to the unit"
rc_is "--record takes the route" 0
RECORD=$(cat "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_of_record")
if jq -e --arg wf "$WF" '.checks | length == 1 and .[0].id == "alpha" and (.[0].jobs | map([.workflow, .job])) == [[$wf, "suites"]]' <<<"$RECORD" >/dev/null; then
    pass "--record: the changed unit alone, on the job that runs its entry"
else
    fail "--record wrote $RECORD"
fi
# /execute's own record for a shared pull request takes no such part: its
# --collect refuses the diff, and a record written anyway isn't valid.
route --collect --session p-shared --head "$OPEN_HEAD" --base main --child "$OPEN_SESSION"
rc_is "--collect over a child whose changed unit is on its record" 1
says "--collect over a child whose changed unit is on its record" "touches $MAP"
if [ ! -e "$KOTO_STUB_STORE/p-shared/hosted_of_record" ]; then pass "--collect: nothing recorded for the shared pull request"
else fail "--collect recorded $(cat "$KOTO_STUB_STORE/p-shared/hosted_of_record")"; fi
mkdir -p "$KOTO_STUB_STORE/p-shared"
jq -c --arg s "$OPEN_SESSION" --arg h "$OPEN_HEAD" '.checks |= map(. + {session: $s, result_head: $h})' <<<"$RECORD" \
    > "$KOTO_STUB_STORE/p-shared/hosted_of_record"
route --check-record --session p-shared --head "$OPEN_HEAD"
rc_is "a shared pull request's record that holds a changed unit" 1
says "a shared pull request's record that holds a changed unit" "a pull request shared with other work items can't settle"
RAN='run-suites: 20:53:50Z start beta; running: beta
run-suites: 20:53:59Z end alpha, passed in 3 s; running: none
run-suites: 20:53:59Z end alpha-two, failed in 3 s; running: none'
LOG=$RAN
hosted completed success
read_case "a green job whose log shows the entry passed" 0 ""
route --settled --session "$OPEN_SESSION"
rc_is "a green job whose log shows the entry passed (--settled)" 0
FILLED=$(cat "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_of_record")
hosted completed success
touch "$FAKE_GH/old"
read_case "the same with a gh that has no --allow-escape-sequences" 0 ""

echo "--- the hosted job: what settles nothing"
for c in skipped cancelled timed_out failure; do
    hosted completed "$c"
    read_case "a job that concluded $c" 1 "concluded $c"
done
hosted in_progress ""
read_case "a job still running" 75 ""
# unproven <label> <text>: a green job whose log proves nothing, for --read and,
# on the record a read had filled before, for --settled.
unproven() {
    hosted completed success
    read_case "$1" 1 "$2"
    printf '%s\n' "$FILLED" > "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_of_record"
    rc_is_not_settled "$1"
    says "$1 (--settled)" "$2"
}
LOG='run-suites: 20:53:59Z end alpha-two, passed in 3 s; running: none
run-suites: skipped alpha (no changed path matches src/**)'
unproven "a green job that skipped the entry" "does not show that it ran the suite list entry alpha"
LOG='run-suites: 20:53:59Z end alpha, self-skipped in 1 s; running: none'
unproven "a green job whose entry skipped itself" "ended without passing"
LOG='the suite printed: run-suites: 20:53:59Z end alpha, passed in 3 s; running: none'
unproven "a green job that only quotes such a line" "does not show that it ran the suite list entry alpha"
LOG="$RAN
run-suites: 20:54:59Z end alpha, failed in 3 s; running: none"
unproven "a green job whose log has the entry both ways" "ended without passing"
LOG=""
unproven "a green job whose log can't be read" "could not read the log of job 9001"
LOG=$RAN

hosted completed success
jq -c '.[0] = {context: "local-ci/alpha@linux", state: "success"}' <<<'[]' \
    | api_put "repos/acme/widgets/commits/$OPEN_HEAD/statuses?per_page=100&page=1"
read_case "a green job at a commit with a local sign-off of the unit" 1 "a local sign-off was posted"
hosted completed success
jq '.headRefOid = "1111111111111111111111111111111111111111"' "$FAKE_GH/pr.json" > "$WORKDIR/p" && cp "$WORKDIR/p" "$FAKE_GH/pr.json"
read_case "a pull request at a different commit" 1 "a new commit voids the route"
echo "--- the pull request's base, which the hosted job merges the head into"
# on_base <label> <text> <pr.json filter> [<events json>]: a green job whose
# base proves nothing, for --read and, on a filled record, for --settled.
on_base() {
    hosted completed success
    jq "$3" "$FAKE_GH/pr.json" > "$WORKDIR/p" && cp "$WORKDIR/p" "$FAKE_GH/pr.json"
    [ -z "${4:-}" ] || base_events "$4"
    read_case "$1" 1 "$2"
    jq --argjson a "${ATTEMPT:-1}" '(.. | objects | select(has("attempt")) | .attempt) = $a' <<<"$FILLED" \
        > "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_of_record"
    rc_is_not_settled "$1"
    says "$1 (--settled)" "$2"
}
on_base "a pull request into another branch" "the pull request goes into rewritten, not main" '.baseRefName = "rewritten"'
on_base "a pull request whose base can't be read" "the pull request's base could not be read" 'del(.baseRefName)'
# The runs of the fixture were created at 2026-12-25T00:00:00Z.
on_base "a base changed back to main after the job ran" "the pull request's base changed at 2026-12-25T01:00:00Z" . \
    '[{"event": "base_ref_changed", "created_at": "2026-12-24T01:00:00Z"}, {"event": "base_ref_changed", "created_at": "2026-12-25T01:00:00Z"}]'
says "a base changed back to main after the job ran (--settled)" "a new commit starts one, and so does closing and reopening the pull request"
on_base "a base GitHub changed by itself after the job ran" "the pull request's base changed at 2026-12-25T01:00:00Z" . \
    '[{"event": "automatic_base_change_succeeded", "created_at": "2026-12-25T01:00:00Z"}]'
ATTEMPT=2
on_base "a job re-run after the base changed back" "the pull request's base changed at 2026-12-25T01:00:00Z" . \
    '[{"event": "base_ref_changed", "created_at": "2026-12-25T01:00:00Z"}]'
ATTEMPT=""
on_base "a base changed in the second the run was created" "the pull request's base changed at 2026-12-25T00:00:00Z" . \
    '[{"event": "base_ref_changed", "created_at": "2026-12-25T00:00:00Z"}]'
on_base "a pull request whose events are no listing" "the pull request's events could not be read" . '{}'
hosted completed success
jq -cn '[range(100) | {event: "labeled", created_at: "2026-12-24T01:00:00Z"}]' > "$WORKDIR/events"
base_events "$(cat "$WORKDIR/events")"
echo '[{"event": "base_ref_changed", "created_at": "2026-12-25T01:00:00Z"}]' \
    | api_put "repos/acme/widgets/issues/12/events?per_page=100&page=2"
read_case "a base change on the second page of events" 1 "the pull request's base changed at 2026-12-25T01:00:00Z"
# GitHub's quota used up is a wait, not a refused job.
hosted completed success
: | api_put "repos/acme/widgets/issues/12/events?per_page=100&page=1.quota"
printf '%s\n' "$FILLED" > "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_of_record"
route --settled --session "$OPEN_SESSION"
rc_is "the events refused for quota (--settled)" 1
says "the events refused for quota (--settled)" "quota"
hosted completed success
: | api_put "repos/acme/widgets/issues/12/events?per_page=100&page=1.quota"
read_case "the events refused for quota is a wait" 75 "quota"
hosted completed success
base_events '[{"event": "base_ref_changed", "created_at": "2026-12-24T01:00:00Z"}]'
read_case "a base changed before the job ran" 0 ""
route --settled --session "$OPEN_SESSION"
rc_is "a base changed before the job ran (--settled)" 0

hosted completed success
commit "a commit after the record"
route --read --session "$OPEN_SESSION"
if [ "$RC" -ne 0 ]; then pass "a new head: the record settles nothing there (exit $RC)"; else fail "a new head: the old record was taken"; fi

echo "--- a changed command: the pull request has to show both versions"
# take <session> <branch>: the route taken for the session, on its branch,
# with the record in RECORD for hosted.
take() {
    git checkout -q "$2"
    OPEN_SESSION=$1 OPEN_HEAD=$(git rev-parse HEAD)
    echo "[{\"id\": \"$OPEN_SESSION\"}]" > "$KOTO_STUB_STORE/sessions.json"
    route --record --session "$OPEN_SESSION" --reason "the entry runs another command"
    rc_is "$2: --record takes the route" 0
    RECORD=$(cat "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_of_record")
    route --lines --session "$OPEN_SESSION"
}
# has_lines <label> <line>...: OUT holds each line once, and as many lines
# about a changed definition as were named.
has_lines() {
    local label=$1 l bad=""
    shift
    for l in "$@"; do [ "$(grep -cxF -- "$l" <<<"$OUT")" -eq 1 ] || bad="$bad [$l]"; done
    [ "$(grep -c '^Changed definition of record: ' <<<"$OUT")" -eq "$#" ] || bad="$bad [another number of lines]"
    if [ -z "$bad" ]; then pass "$label"; else fail "$label: not once:$bad in [$OUT]"; fi
}
C='Changed definition of record: alpha, '
take s-cmd-reason cmd-reason
has_lines "--lines shows the old and the new command, and the reason that changed beside it" \
    "${C}command on the default branch: \`scripts/alpha.sh\`" "${C}command in this pull request: \`true\`" \
    "${C}reason on the default branch: (none)" "${C}reason in this pull request: \`\` runs \`x\` now \`\`"
take s-cmd-two cmd-two
has_lines "--lines shows the commands of each of two units" \
    "${C}command on the default branch: \`scripts/alpha.sh\`" "${C}command in this pull request: \`true\`" \
    "Changed definition of record: beta, command on the default branch: \`scripts/beta.sh\`" \
    "Changed definition of record: beta, command in this pull request: \`true\`"

# Text that would hide a difference from a reader is written out.
fresh cmd-hidden
{
    printf 'alpha | pr,push | src/**,scripts/alpha.sh | - | scripts/alpha.sh \342\200\256 `date` \\u{202e}\n'
    sed 1d "$LIST"
} > "$WORKDIR/list.new"
cat "$WORKDIR/list.new" > "$LIST"
route_case "a command that holds a character nobody sees" 5 "hosted_of_record" "$CMD"
take "$S" cmd-hidden
has_lines "--lines writes such a character out, and tells it from the same text typed" \
    "${C}command on the default branch: \`scripts/alpha.sh\`" \
    "${C}command in this pull request: \`\` scripts/alpha.sh \\u{202e} \`date\` \\u{5c}u{202e} \`\`"

take s-cmd cmd
OLD_LINE="${C}command on the default branch: \`scripts/alpha.sh\`"
NEW_LINE="${C}command in this pull request: \`true\`"
has_lines "--lines shows a command that changed alone" "$OLD_LINE" "$NEW_LINE"
if jq -e '.checks | length == 1 and .[0].changed == {command: {old: "scripts/alpha.sh", new: "true"}}' <<<"$RECORD" >/dev/null; then
    pass "--record keeps both commands"
else fail "--record of a changed command wrote $RECORD"; fi
hosted completed success
read_case "a green job, with both commands in the pull request" 0 ""
route --settled --session "$OPEN_SESSION"
rc_is "a green job, with both commands in the pull request (--settled)" 0
FILLED=$(cat "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_of_record")
cp "$FAKE_GH/pr.json" "$WORKDIR/pr.good"
# body_case <label> <text> <jq filter on the body's lines>: the settled pull
# request with its body edited isn't settled, and a read puts the lines back.
body_case() {
    jq --arg o "$OLD_LINE" --arg n "$NEW_LINE" ".body |= (split(\"\\n\") | $3 | join(\"\\n\"))" "$WORKDIR/pr.good" > "$FAKE_GH/pr.json"
    printf '%s\n' "$FILLED" > "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_of_record"
    rc_is_not_settled "$1"
    says "$1 (--settled)" "$2"
    route --read --session "$OPEN_SESSION"
    rc_is "$1: a read puts the lines back" 0
    OUT=$(jq -r .body "$FAKE_GH/pr.json")
    has_lines "$1: after the read" "$OLD_LINE" "$NEW_LINE"
    route --settled --session "$OPEN_SESSION"
    rc_is "$1: and then it is settled" 0
}
body_case "a body without the new command" "does not have this line, which verification-route.sh writes: $NEW_LINE" 'map(select(. != $n))'
body_case "a body without the old command" "does not have this line, which verification-route.sh writes: $OLD_LINE" 'map(select(. != $o))'
body_case "a body whose new command was typed over" "is not one verification-route.sh wrote" 'map(if . == $n then ($n | sub("true"; "scripts/alpha.sh")) else . end)'
body_case "a body that shows a third command beside the two" "is not one verification-route.sh wrote" '. + [$n | sub("true"; "scripts/alpha.sh")]'
body_case "a body with a line twice" "has this line more than once" '. + [$n]'
# GitHub shows nothing of a comment, so lines inside one show a reader nothing.
TOP="do not open the body"
body_case "both lines inside a comment" "$TOP" '["<!--"] + .[:2] + ["-->"] + .[2:]'
body_case "text above the lines" "$TOP" '["A change.", ""] + .'
body_case "the two lines the other way round" "$TOP" '[.[1], .[0]] + .[2:]'
body_case "text right under the lines" "$TOP" '.[:2] + ["---"] + .[2:]'
body_case "a line that reads like one, after a space" "is not one verification-route.sh wrote" '. + [" " + ($n | sub("true"; "scripts/alpha.sh"))]'
body_case "a line that reads like one, as a quoted bold line" "is not one verification-route.sh wrote" '. + ["> **" + ($n | sub("true"; "scripts/alpha.sh")) + "**"]'
OUT=$(jq -r .body "$FAKE_GH/pr.json")
if [ "$(head -n 2 <<<"$OUT")" = "$OLD_LINE
$NEW_LINE" ]; then pass "a read leaves the two lines at the top"; else fail "a read left the body [$OUT]"; fi
# The record is held to the commits too.
cp "$WORKDIR/pr.good" "$FAKE_GH/pr.json"
jq -c '.checks[0].changed.command.new = "scripts/alpha.sh"' <<<"$FILLED" > "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_of_record"
rc_is_not_settled "a record whose new command was edited"
says "a record whose new command was edited" "old and new command are not the ones the commits hold"
jq -c 'del(.checks[0].changed)' <<<"$FILLED" > "$KOTO_STUB_STORE/$OPEN_SESSION/hosted_of_record"
rc_is_not_settled "a record without the two commands"
says "a record without the two commands" "old and new command are not the ones the commits hold"
LOG='run-suites: 20:53:59Z end alpha, self-skipped in 1 s; running: none'
hosted completed success
read_case "a green job whose changed command skipped itself" 1 "ended without passing"
LOG=$RAN
hosted completed failure
read_case "a changed command whose job failed" 1 "concluded failure"

echo "--- no job of the pull request runs the entry"
mkfix nopr
git checkout -q main
list_edit 's/^alpha | pr,push/alpha | push/'
git commit -q -am "alpha on push alone"
fresh nojob
widen
route_case "an entry that no pull request job runs" 1 "no job a pull request starts for this change runs unit alpha"

echo "--- a job GitHub reports under another name than its id"
mkfix named
git checkout -q main
sed 's/^  suites:$/  suites:\
    name: all suites/' "$WF" > "$WORKDIR/wf.new" && cat "$WORKDIR/wf.new" > "$WF"
git commit -q -am "the job has a name"
fresh namedjob
widen
route_case "a hosted job with a name of its own" 1 "the hosted job suites of $WF reports under another name"
mkfix matrix
git checkout -q main
sed 's/^  suites:$/  suites:\
    strategy: {matrix: {part: [a, b]}}/' "$WF" > "$WORKDIR/wf.new" && cat "$WORKDIR/wf.new" > "$WF"
git commit -q -am "the job has a matrix"
fresh matrixjob
widen
route_case "a hosted job with a matrix" 1 "the hosted job suites of $WF reports under another name"

echo "--- a workflow edit that takes the job out of the lookup"
mkfix offhost
sed 's/^\( *runs-on:\).*/\1 self-hosted/' "$WF" > "$WORKDIR/wf.new" && cat "$WORKDIR/wf.new" > "$WF"
widen
route_case "a hosted job moved to a runner the lookup doesn't count" 1 "the commit changes $WF, which may be why"

echo "--- a second hosted job that runs the same entry"
# second_main <name>: a repository whose main runs the list in two workflows,
# left on main. second <name>: the same, on a branch that widens alpha.
second_main() {
    mkfix "$1"
    git checkout -q main
    sed 's/^name: suites$/name: second/; s/^  suites:$/  second:/; /workflow_call/d' "$WF" > .github/workflows/second.yml
    git add -A && git commit -q -m "a second job runs the list"
}
second() {
    second_main "$1"
    fresh "work-$1"
    widen
}
GONE="the hosted job second of .github/workflows/second.yml, which ran the entry of unit alpha"
second kept
route_case "two jobs run the entry, both kept" 5 "hosted_of_record"
second deleted
git rm -q .github/workflows/second.yml
route_case "the branch deletes one of two workflows that run the entry" 1 "$GONE"
second stopped
sed 's/^    runs-on:/    if: always()\
    runs-on:/' .github/workflows/second.yml > "$WORKDIR/wf.new" && cat "$WORKDIR/wf.new" > .github/workflows/second.yml
route_case "the branch switches one of two such jobs off" 1 "$GONE"
second renamed
git mv .github/workflows/second.yml .github/workflows/third.yml
route_case "the branch renames one of two such workflows" 1 "$GONE"
# Main dropped it too, so only the merge-base still has it.
second_main both
fresh work-both
git checkout -q main
git rm -q .github/workflows/second.yml
git commit -q -m "main drops the second job"
git checkout -q work-both
widen
git rm -q .github/workflows/second.yml
route_case "the branch deletes a job that main has dropped as well" 1 "$GONE, is gone since the merge-base"
# The old paths match nothing this change touches, so a lookup that asked them
# would find no job on the old side.
second_main unreached
list_edit 's/^alpha | pr,push | [^|]*|/alpha | pr,push | nowhere\/** |/'
map_edit '(.coverage[] | select(.id == "alpha") | .paths) = ["nowhere/**"]'
git commit -q -am "alpha's paths match nothing here"
fresh unreached-work
map_edit '(.coverage[] | select(.id == "alpha") | .paths) += ["src/**"]'
list_edit 's/^alpha | pr,push | [^|]*|/alpha | pr,push | nowhere\/**,src\/** |/'
git rm -q .github/workflows/second.yml
route_case "the deleted job's entry had paths this change doesn't match" 1 "$GONE"

echo "--- the default branch moved between the record and the merge-base"
# The runner compared with the commit before the hosted runner changed on main,
# so only the record's own pair of commits shows that change.
mkfix moved
OLD_MAIN=$(git rev-parse main)
git checkout -q main
echo '# a comment' >> scripts/run-suites.sh
git commit -q -am "the hosted runner changes on main"
fresh moved
widen
commit
record 16 agree "$ALPHA_CHANGED" "$BETA_OK" "$GAMMA_OK"
jq --arg b "$OLD_MAIN" '.default_commit = $b' "$STUB_RECORD" > "$WORKDIR/record.new"
cat "$WORKDIR/record.new" > "$STUB_RECORD"
verify s-moved
rc_is "a record made before the hosted runner changed on main" 1
says "a record made before the hosted runner changed on main" "the diff from the default branch commit the local runner used, $OLD_MAIN, touches scripts/run-suites.sh"
says_not "a record made before the hosted runner changed on main" "the diff from the merge-base"

# moved_case <label> <text>: main as edited in the working tree is committed,
# the branch starts there, and the record is against the commit before. Nothing
# but the added path differs since the merge-base, so only the second pair can
# close the route.
moved_case() {
    local old name
    name=$(basename "$PWD")
    old=$(git rev-parse main)
    git commit -q -am "$1"
    fresh "work-$name"
    widen
    commit
    record 16 agree "$ALPHA_CHANGED" "$BETA_OK" "$GAMMA_OK"
    jq --arg b "$old" --arg m "$(git rev-parse "$old:$MAP")" '.default_commit = $b | .maps.default_branch = $m' \
        "$STUB_RECORD" > "$WORKDIR/record.new"
    cat "$WORKDIR/record.new" > "$STUB_RECORD"
    verify "s-$name"
    rc_is "$1" 1
    says "$1" "$2"
    says_not "$1" "since the merge-base"
}
mkfix moved-map
git checkout -q main
map_edit '.commands.beta.timeout_secs = 9'
moved_case "the map changed on main after the record's commit" "the verification map changed against the default branch in more than the paths"
mkfix moved-list
git checkout -q main
list_edit 's/^beta | pr,push |/beta | pr |/'
moved_case "the suite list changed on main after the record's commit" "entry beta of $LIST changed its events against the default branch"
mkfix moved-workflow
git checkout -q main
echo '# a comment' >> "$WF"
moved_case "the job's workflow changed on main after the record's commit" "$WF changed against the default branch"
second_main moved-second
git rm -q .github/workflows/second.yml
moved_case "main dropped a second job after the record's commit" "$GONE, is gone against the default branch"

echo "verification-changed_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
