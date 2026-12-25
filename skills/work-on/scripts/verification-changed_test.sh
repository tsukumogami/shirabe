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

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
[ -x "$START" ] && [ -x "$VERDICT" ] || { echo "the scripts under test are missing or not executable" >&2; exit 2; }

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
    "context get") [ -f "$KOTO_STUB_STORE/$3/$4" ] || exit 1; cat "$KOTO_STUB_STORE/$3/$4" ;;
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
LIST=scripts/ci/t.list
WF=.github/workflows/suites.yml

# --- fixtures ----------------------------------------------------------------

# mkfix <name>: a repository on branch `work`, level with a main that carries
# the map, the suite list, the workflow and its caller. Leaves the shell in it.
mkfix() {
    local dir="$WORKDIR/r-$1" u
    mkdir -p "$dir"
    cd "$dir" || exit 2
    git init -q -b main .
    mkdir -p .claude/shirabe-extensions .github/workflows .github/actions/setup scripts/ci src docs
    # In the working tree a unit only says that it ran there.
    cat > scripts/run-suites.sh <<'EOF'
#!/bin/sh
echo "$4" >> "$REC"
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
      - run: scripts/run-suites.sh --list scripts/ci/t.list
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
    echo base > src/main.txt
    echo base > docs/a.md
    jq -n '
        def run($n): ["scripts/run-suites.sh", "--list", "scripts/ci/t.list", "--only", $n];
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

# map_edit <jq filter>: edit the map in the working tree.
map_edit() { jq "$1" "$MAP" > "$WORKDIR/map.new" && cat "$WORKDIR/map.new" > "$MAP"; }

# list_edit <sed expression>: edit the suite list in the working tree.
list_edit() { sed "$1" "$LIST" > "$WORKDIR/list.new" && cat "$WORKDIR/list.new" > "$LIST"; }

# commit [<message>]: a new head, with a change that selects every unit.
commit() {
    echo "change $RANDOM" >> src/main.txt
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
commit
record 16 findings "$ALPHA_CHANGED" "$BETA_OK" "$GAMMA_OK"
verify s-drift
rc_is "a drift finding beside the changed unit" 1
is "a drift finding beside the changed unit: every unit failed, as with exit 17" 'all($r[]; .outcome == "failed")'
nothing_ran_here "a drift finding beside the changed unit"

echo "verification-changed_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
