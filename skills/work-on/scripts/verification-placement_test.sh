#!/usr/bin/env bash
# verification-placement_test.sh -- where each started command's one run
# happens: does run-verification.sh --plan place a command on a declared twin,
# an inferred twin, a coverage unit's job or here, does the exit say whether
# anything runs here, does --start run only the local-only commands, and do
# --resolved, --twins and --relevant read the placements?
# Part of the work-on skill
#
# Builds throwaway repositories under $TMPDIR, each pushed to a bare origin,
# with a koto stand-in that keeps context keys as files and stand-ins for gh
# and cargo that record every call, so nothing here reaches the network or
# starts a real build.
#
# Cases:
#   - the fixture check: a fixture repository whose map's default runs
#     `cargo test --workspace` and whose build-and-test.yml runs it on every
#     pull request places a change to a Rust file on that job, exits 0, and
#     runs neither cargo nor gh;
#   - the clone check: a copy of this repository's own tree at HEAD (its map,
#     its workflows, its suite lists) places a change to a Rust file's cargo
#     test commands as their coverage units on build-and-test.yml's job, which
#     runs them through scripts/ci/build-and-test.list, runs no cargo and
#     starts no suite; the map's default also selects plan-to-tasks and
#     run-cascade, which no pull-request job runs for that change, so those
#     two are local_only, as are its signoff_only rows, and the plan exits 1;
#     skipped, saying so, outside a git checkout;
#   - a signoff_only row whose unit a pull-request job runs stays local_only;
#   - a list entry whose paths the change misses is started when the change
#     touches a path the suite runner protects (the list, a file of its own, a
#     directory of the workflows), and only for a tree whose runner has the
#     rule; the paths the runner protects and those the lookup counts are the
#     same;
#   - the lookup's own command entry (ci-argv-jobs.sh model and jobs) finds
#     the same job;
#   - a declared twin whose job, or whose workflow, isn't at the head holds
#     the run (exit 5, `held`, the reason naming each one) and starts
#     nothing; the twin check (ci-argv-jobs.sh twins) reads a matrix job's,
#     a reusable call's and an expression-named job's check names, and twins
#     that are at the head place their commands on them; without the coverage
#     reader a missing workflow file still holds, and a present one's command
#     is local_only, saying the job could not be checked;
#   - a command whose argv is a coverage unit's run, and one whose row names
#     `units`, are placed as units on the job that runs them, and one whose
#     units run in two different jobs, none running both, is local_only;
#   - `local_only: true` keeps a command here beside a hosted one: exit 1,
#     --start runs only it, --resolved reads local;
#   - a command a macOS job runs on every pull request is hosted on it, and
#     one whose workflow's paths filter leaves the change out is local_only;
#   - a command whose only jobs are a macOS one a pull request skips (its
#     `if:` names push), an `if: always()` one, and ones whose job or step is
#     `continue-on-error: true` is local_only, and the run
#     resolves local; it is hosted once main gains an ubuntu job with
#     `if: github.event_name == 'pull_request'` running it;
#   - a malformed `local_only` or `units` resolves local, naming the row;
#   - --twins keeps an inferred twin while the default branch's workflow still
#     runs the argv and its job passed at the head, and loses it once that
#     step is gone;
#   - --relevant waits on every check of an inferred twin's workflow.
#
# The inferred-twin cases need mikefarah yq v4, as the coverage reader does;
# without it they are skipped, and the run says so.
#
# Usage: verification-placement_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
RV="$SCRIPT_DIR/run-verification.sh"
CIAJ="$SCRIPT_DIR/ci-argv-jobs.sh"
HOSTED_REASON="hosted twins cover every selected command"
# shellcheck source=../../../scripts/lib/twin-gh-testlib.sh
. "$SCRIPT_DIR/../../../scripts/lib/twin-gh-testlib.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) pass "$1" ;; *) fail "$1: [$2] not in [$3]" ;; esac; }

hasnt() { case "$3" in *"$2"*) fail "$1: [$2] is in [$3]" ;; *) pass "$1" ;; esac; }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
[ -x "$RV" ] || { echo "$RV is not executable" >&2; exit 2; }
[ -x "$CIAJ" ] || { echo "$CIAJ is not executable" >&2; exit 2; }
case "$(yq --version 2>&1)" in
    *mikefarah/yq*' version v4.'* | *mikefarah/yq*' version 4.'*) ;;
    *)
        suite_skip "mikefarah yq v4 not on PATH -- no twin can be inferred, so the placement cases cannot run"
        ;;
esac

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/verification-placement-test.XXXXXX") || exit 2
WORKDIR=$(cd "$WORKDIR" && pwd -P) || exit 2
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
export XDG_STATE_HOME="$WORKDIR/state"
unset SHIRABE_VERIFY_FULL SHIRABE_VERIFY_BASE CI_WAIT
mkdir -p "$HOME" "$WORKDIR/bin"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main

REC="$WORKDIR/ran.rec"
export REC

# The koto stand-in: context add/exists/get/remove on files under
# $KOTO_STUB_STORE/<session>/<key>; anything else exits 9.
cat > "$WORKDIR/bin/koto" <<'EOF'
#!/bin/sh
echo "$*" >> "$KOTO_STUB_STORE/calls"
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
# gh and cargo stand-ins: each call is recorded, and does nothing else.
printf '#!/bin/sh\necho "gh $*" >> "$REC"\nexit 9\n' > "$WORKDIR/bin/gh"
printf '#!/bin/sh\necho "cargo $*" >> "$REC"\nexit 0\n' > "$WORKDIR/bin/cargo"
chmod +x "$WORKDIR/bin/koto" "$WORKDIR/bin/gh" "$WORKDIR/bin/cargo"
export KOTO_STUB_STORE="$WORKDIR/kotostore"
mkdir -p "$KOTO_STUB_STORE"
export PATH="$WORKDIR/bin:$PATH"

# mkrepo <name> <map json> <workflow file>=<yaml>...: a repository whose main
# carries the map and the workflows, plus a recording script per command,
# pushed to a bare origin; HEAD is a `work` branch at main. Leaves the shell
# in the repository.
mkrepo() {
    local name=$1 map=$2 dir="$WORKDIR/r-$1" spec
    shift 2
    git init -q --bare "$WORKDIR/o-$name.git" || exit 2
    mkdir -p "$dir/scripts" "$dir/src" "$dir/.claude/shirabe-extensions" "$dir/.github/workflows"
    cd "$dir" || exit 2
    git init -q -b main .
    for spec in check-a check-b check-s spread lo mac twin filtered; do
        printf '#!/bin/sh\necho "%s $*" >> "$REC"\n' "$spec" > "scripts/$spec.sh"
        chmod +x "scripts/$spec.sh"
    done
    echo 'fn main() {}' > src/main.rs
    echo base > top.txt
    printf '%s\n' "$map" > .claude/shirabe-extensions/verification-map.json
    for spec in "$@"; do
        printf '%s\n' "${spec#*=}" > ".github/workflows/${spec%%=*}"
    done
    git add -A && git commit -q -m init
    git remote add origin "$WORKDIR/o-$name.git"
    git push -q origin main || exit 2
    git fetch -q origin || exit 2
    git checkout -q -b work
}

# change <path>...: append to each path and commit.
change() {
    local p
    for p in "$@"; do
        mkdir -p "$(dirname "$p")"
        echo "change $RANDOM" >> "$p"
    done
    git add -A && git commit -q -m "change $*"
}

# plan <session>: run --plan; sets RC, OUT and REC_JSON (the record).
plan() {
    OUT=$("$RV" --plan --session "$1" 2>"$WORKDIR/plan.err")
    RC=$?
    REC_JSON=$(cat "$KOTO_STUB_STORE/$1/verification_plan" 2>/dev/null)
}
recq() { printf '%s' "$REC_JSON" | jq -r "$1" 2>/dev/null; }
placed() { recq "[.placements[] | {check, place, job}] | tojson"; }

# --- the fixture check ---------------------------------------------------------------

BUILD_AND_TEST='name: Build and Test
on:
  pull_request:
  push:
    branches: [main]
jobs:
  build-and-test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Run tests
        run: cargo test --workspace'
FRESH_MAP='{"schema": "shirabe-verification-map/v1",
  "commands": {"cargo-test": {"run": ["cargo", "test", "--workspace"]}},
  "entries": [], "default": ["cargo-test"]}'

echo "--- the fixture check: cargo test on its pull-request job"
mkrepo fresh "$FRESH_MAP" "build-and-test.yml=$BUILD_AND_TEST"
change src/main.rs
rm -f "$REC"
plan fresh
eq "fresh: --plan exits 0 (hosted-ci, nothing here)" 0 "$RC"
eq "fresh: it prints the hosted reason" "hosted-ci: $HOSTED_REASON" "$(printf '%s\n' "$OUT" | sed -n 1p)"
eq "fresh: cargo-test is placed hosted on build-and-test" \
    '[{"check":"cargo-test","place":"hosted","job":".github/workflows/build-and-test.yml/build-and-test"}]' "$(placed)"
eq "fresh: the twin is inferred" inferred "$(recq '.placements[0].twin')"
has "fresh: the placement line names the job" \
    "cargo-test: hosted .github/workflows/build-and-test.yml/build-and-test (inferred twin" "$OUT"
[ ! -e "$REC" ] && pass "fresh: --plan ran neither cargo nor gh" || fail "fresh: --plan ran [$(cat "$REC")]"
RES=$("$RV" --locate --session fresh | sed -n 3p)
[ ! -e "$RES" ] && pass "fresh: no result, so no suite started" || fail "fresh: a result exists at $RES"
SUP=$(dirname "$RES")/lock
[ ! -e "$SUP" ] && [ ! -L "$SUP" ] && pass "fresh: no supervisor lock" || fail "fresh: a supervisor lock exists at $SUP"
eq "fresh: --resolved reads hosted-ci" hosted-ci "$("$RV" --resolved --session fresh)"

# --- the clone check: shirabe itself at this head ------------------------------------

# The design's check, run literally: a copy of this repository's tree at HEAD,
# with its own verification map, workflows and suite lists, committed as main
# of a scratch repository pushed to a bare origin. A change to a Rust file
# selects cargo test, which build-and-test.yml runs through
# scripts/ci/build-and-test.list, so --plan places it on that job as its
# coverage unit, exits 0 and starts nothing here.
SELF_ROOT=$(cd "$SCRIPT_DIR/../../.." && pwd -P)
if ! git -C "$SELF_ROOT" rev-parse -q --verify 'HEAD^{commit}' >/dev/null 2>&1; then
    echo "SKIP: the clone check: $SELF_ROOT is not a git checkout, so there is no head to copy"
else
    echo "--- the clone check: shirabe at this head places cargo test on build-and-test"
    SELF_TREE=$(git -C "$SELF_ROOT" rev-parse 'HEAD^{tree}')
    mkdir -p "$WORKDIR/self" && cd "$WORKDIR/self" || exit 2
    git -C "$SELF_ROOT" archive --format=tar HEAD | tar -xf - || exit 2
    git init -q -b main . && git add -A && git commit -q -m head || exit 2
    eq "clone: the copy's tree is the head's" "$SELF_TREE" "$(git rev-parse 'HEAD^{tree}')"
    git init -q --bare "$WORKDIR/o-self.git" || exit 2
    git remote add origin "$WORKDIR/o-self.git"
    git push -q origin main || exit 2
    git fetch -q origin || exit 2
    git checkout -q -b work
    change crates/shirabe/src/main.rs
    rm -f "$REC"
    plan self
    eq "clone: cargo-test is placed as its unit on build-and-test" \
        '{"check":"cargo-test","place":"unit","job":".github/workflows/build-and-test.yml/build-and-test"}' \
        "$(recq '.placements[] | select(.check == "cargo-test") | {check, place, job} | tojson')"
    eq "clone: cargo-test-host-shell is placed as its unit on build-and-test" \
        '{"check":"cargo-test-host-shell","place":"unit","job":".github/workflows/build-and-test.yml/build-and-test"}' \
        "$(recq '.placements[] | select(.check == "cargo-test-host-shell") | {check, place, job} | tojson')"
    # The map's default selects plan-to-tasks and run-cascade with cargo test.
    # No coverage unit names either, and a pull request touching only a Rust
    # file doesn't start run-cascade's list entry (none of its paths is under crates/),
    # so both stay here: the plan is hosted-ci with those two local (exit 1),
    # and nothing it starts here is cargo. The default's signoff_only rows,
    # read from the map rather than named, keep their local sign-off too.
    SELF_SO=$(jq -c '. as $m | [$m.default[] | select($m.commands[.].signoff_only == true)]' \
        .claude/shirabe-extensions/verification-map.json)
    eq "clone: --plan resolves hosted-ci with local-only commands (exit 1)" "1 hosted-ci" "$RC $(recq .resolution)"
    eq "clone: only plan-to-tasks, run-cascade and the signoff_only rows are local_only" \
        "$(jq -cn --argjson so "$SELF_SO" '["plan-to-tasks","run-cascade"] + $so | sort')" \
        "$(recq '[.placements[] | select(.place == "local_only") | .check] | sort | tojson')"
    eq "clone: each signoff_only row stays here by its flag" "$SELF_SO" \
        "$(recq '[.placements[] | select(.reason == "the map marks it signoff_only: it keeps its local sign-off") | .check] | tojson')"
    [ ! -e "$REC" ] && pass "clone: --plan ran neither cargo nor gh" || fail "clone: --plan ran [$(cat "$REC")]"
    RES=$("$RV" --locate --session self | sed -n 3p)
    [ ! -e "$RES" ] && pass "clone: no result, so no suite started" || fail "clone: a result exists at $RES"
    SUP=$(dirname "$RES")/lock
    [ ! -e "$SUP" ] && [ ! -L "$SUP" ] && pass "clone: no supervisor lock" || fail "clone: a supervisor lock exists at $SUP"
    cd "$WORKDIR" || exit 2
    rm -rf "$WORKDIR/self" "$WORKDIR/o-self.git"
fi
cd "$WORKDIR/r-fresh" || exit 2

echo "--- the lookup's command entry"
"$CIAJ" model "$PWD" HEAD .claude/shirabe-extensions/verification-map.json "$WORKDIR/ciaj" >/dev/null 2>"$WORKDIR/ciaj.err"
eq "ci-argv-jobs.sh model: exit 0" 0 "$?"
JOBS=$("$CIAJ" jobs "$WORKDIR/ciaj" '[{"key":"ct","argvs":[["cargo","test","--workspace"]]},{"key":"x","argvs":[["cargo","test"]]}]' '["src/main.rs"]' main)
eq "ci-argv-jobs.sh jobs: cargo test --workspace runs on build-and-test, cargo test alone on nothing" \
    '[{"key":"ct","jobs":[{"workflow":".github/workflows/build-and-test.yml","job":"build-and-test"}],"missing":[]},{"key":"x","jobs":[],"missing":[["cargo","test"]]}]' "$JOBS"
"$CIAJ" jobs "$WORKDIR/ciaj" >/dev/null 2>&1
eq "ci-argv-jobs.sh jobs with too few arguments: exit 2" 2 "$?"
"$CIAJ" nonsense >/dev/null 2>&1
eq "ci-argv-jobs.sh with an unknown subcommand: exit 2" 2 "$?"

echo "--- a unit run through a suite list, and the entries a pull request doesn't start"
# Each unit is an entry of scripts/ci/t.list. `plain`, `signed` and
# `signedexpr` count as running the list: the last two carry the sign-off
# `if` (bare, and inside ${{ }} with a decide step run without bash), naming
# their step that runs signoff-decide.sh on t.list. `sliced` sets
# SUITE_SLICE at job level, `report` only reports, and the sign-off `if`
# doesn't count in `wrongid` (it names another step than the decide step),
# `tailed` and `headed` (more follows or comes before the comparison),
# `decidedir`, `decideevent` and
# `decideready` (the decide step has its own working directory,
# SUITE_EVENT or SUITE_READY), `listevent` (the list step sets SUITE_EVENT
# to pr over the job's push, so the decide step selects other entries),
# `otherlist` (its decide step reads another list) or `notdecide` (its step
# isn't signoff-decide.sh). check-b runs plainly in `cmdplain` and behind the
# sign-off `if` in `cmdgate`, which gets no leave since it isn't a list step.
# Of the entries, a pull request changing src/main.rs starts on-pr (paths
# `*`) and crosses (`sr*.rs`, whose `*` crosses `/` as the runner's case
# does); push-only names no `pr` event, ready is ready-only, far's paths miss
# the change, and bracket's `[` pattern is read as matching nothing.
LISTS_YML='on:
  pull_request:
jobs:
  plain:
    runs-on: ubuntu-latest
    steps:
      - run: scripts/run-suites.sh --list scripts/ci/t.list
  signed:
    runs-on: ubuntu-latest
    steps:
      - id: signoff
        run: bash scripts/signoff-decide.sh scripts/ci/t.list
      - if: steps.signoff.outputs.all_signed_off != '\''true'\''
        run: scripts/run-suites.sh --list scripts/ci/t.list
  signedexpr:
    runs-on: ubuntu-latest
    steps:
      - id: decide
        run: ./scripts/signoff-decide.sh scripts/ci/t.list
      - if: ${{ steps.decide.outputs.all_signed_off != '\''true'\'' }}
        run: scripts/run-suites.sh --list scripts/ci/t.list
  wrongid:
    runs-on: ubuntu-latest
    steps:
      - id: decide
        run: bash scripts/signoff-decide.sh scripts/ci/t.list
      - if: steps.signoff.outputs.all_signed_off != '\''true'\''
        run: scripts/run-suites.sh --list scripts/ci/t.list
  tailed:
    runs-on: ubuntu-latest
    steps:
      - id: signoff
        run: bash scripts/signoff-decide.sh scripts/ci/t.list
      - if: steps.signoff.outputs.all_signed_off != '\''true'\'' && github.actor == '\''x'\''
        run: scripts/run-suites.sh --list scripts/ci/t.list
  headed:
    runs-on: ubuntu-latest
    steps:
      - id: signoff
        run: bash scripts/signoff-decide.sh scripts/ci/t.list
      - if: github.actor == '\''x'\'' && steps.signoff.outputs.all_signed_off != '\''true'\''
        run: scripts/run-suites.sh --list scripts/ci/t.list
  decidedir:
    runs-on: ubuntu-latest
    steps:
      - id: signoff
        working-directory: sub
        run: bash scripts/signoff-decide.sh scripts/ci/t.list
      - if: steps.signoff.outputs.all_signed_off != '\''true'\''
        run: scripts/run-suites.sh --list scripts/ci/t.list
  decideevent:
    runs-on: ubuntu-latest
    steps:
      - id: signoff
        env:
          SUITE_EVENT: push
        run: bash scripts/signoff-decide.sh scripts/ci/t.list
      - if: steps.signoff.outputs.all_signed_off != '\''true'\''
        run: scripts/run-suites.sh --list scripts/ci/t.list
  decideready:
    runs-on: ubuntu-latest
    steps:
      - id: signoff
        env:
          SUITE_READY: "1"
        run: bash scripts/signoff-decide.sh scripts/ci/t.list
      - if: steps.signoff.outputs.all_signed_off != '\''true'\''
        run: scripts/run-suites.sh --list scripts/ci/t.list
  listevent:
    runs-on: ubuntu-latest
    env:
      SUITE_EVENT: push
    steps:
      - id: signoff
        run: bash scripts/signoff-decide.sh scripts/ci/t.list
      - if: steps.signoff.outputs.all_signed_off != '\''true'\''
        env:
          SUITE_EVENT: pr
        run: scripts/run-suites.sh --list scripts/ci/t.list
  otherlist:
    runs-on: ubuntu-latest
    steps:
      - id: signoff
        run: bash scripts/signoff-decide.sh scripts/ci/u.list
      - if: steps.signoff.outputs.all_signed_off != '\''true'\''
        run: scripts/run-suites.sh --list scripts/ci/t.list
  notdecide:
    runs-on: ubuntu-latest
    steps:
      - id: signoff
        run: bash scripts/check-s.sh scripts/ci/t.list
      - if: ${{ steps.signoff.outputs.all_signed_off != '\''true'\'' }}
        run: scripts/run-suites.sh --list scripts/ci/t.list
  cmdplain:
    runs-on: ubuntu-latest
    steps:
      - run: scripts/check-b.sh
  cmdgate:
    runs-on: ubuntu-latest
    steps:
      - id: signoff
        run: bash scripts/signoff-decide.sh scripts/ci/t.list
      - if: steps.signoff.outputs.all_signed_off != '\''true'\''
        run: scripts/check-b.sh
  sliced:
    runs-on: ubuntu-latest
    env:
      SUITE_SLICE: "1"
    steps:
      - run: scripts/run-suites.sh --list scripts/ci/t.list
  report:
    runs-on: ubuntu-latest
    steps:
      - run: scripts/run-suites.sh --list scripts/ci/t.list --report-not-run'
LIST_ENTRIES="on-pr push-only ready far bracket crosses"
LISTS_MAP=$(jq -cn --arg e "$LIST_ENTRIES" '{schema: "shirabe-verification-map/v1",
    commands: {x: {run: ["scripts/check-a.sh"]}}, entries: [], default: ["x"],
    coverage: [$e | split(" ")[] | {id: ., class: "neutral",
        run: ["scripts/run-suites.sh", "--list", "scripts/ci/t.list", "--only", .]}]}')
mkrepo lists "$LISTS_MAP" "lists.yml=$LISTS_YML"
mkdir -p scripts/ci
printf '#!/bin/sh\nexit 0\n' > scripts/run-suites.sh
chmod +x scripts/run-suites.sh
printf '%s\n' \
    'on-pr | pr | * | - | scripts/check-a.sh' \
    'push-only | push | * | - | scripts/check-a.sh' \
    'ready | pr | * | ready-only | scripts/check-a.sh' \
    'far | pr | docs/** | - | scripts/check-a.sh' \
    'bracket | pr | sr[c]/main.rs | - | scripts/check-a.sh' \
    'crosses | pr | sr*.rs | - | scripts/check-a.sh' > scripts/ci/t.list
git add -A && git commit -q -m list
"$CIAJ" model "$PWD" HEAD .claude/shirabe-extensions/verification-map.json "$WORKDIR/ciaj-lists" >/dev/null 2>"$WORKDIR/ciaj.err"
eq "lists: ci-argv-jobs.sh model: exit 0" 0 "$?"
LIST_TARGETS=$(jq -cn --arg e "$LIST_ENTRIES" '[$e | split(" ")[]
    | {key: ., argvs: [["scripts/run-suites.sh", "--list", "scripts/ci/t.list", "--only", .]]}]')
eq "lists: only plain, signed and signedexpr run the entries a pull request starts" \
    '{"on-pr":["plain","signed","signedexpr"],"push-only":[],"ready":[],"far":[],"bracket":[],"crosses":["plain","signed","signedexpr"]}' \
    "$("$CIAJ" jobs "$WORKDIR/ciaj-lists" "$LIST_TARGETS" '["src/main.rs"]' main | jq -c 'map({(.key): [.jobs[].job]}) | add')"
eq "lists: the sign-off if gives a step that isn't a list step no leave" \
    '[{"key":"b","jobs":[{"workflow":".github/workflows/lists.yml","job":"cmdplain"}],"missing":[]}]' \
    "$("$CIAJ" jobs "$WORKDIR/ciaj-lists" '[{"key":"b","argvs":[["scripts/check-b.sh"]]}]' '["src/main.rs"]' main)"
eq "lists: a change far's paths match starts far too" '["plain","signed","signedexpr"]' \
    "$("$CIAJ" jobs "$WORKDIR/ciaj-lists" "$LIST_TARGETS" '["docs/a/b.md"]' main | jq -c '.[] | select(.key == "far") | [.jobs[].job]')"

# The paths a change to which makes the runner skip nothing. They count when
# the tree's own runner has the rule of the one beside the lookup.
SR_LIB="$SCRIPT_DIR/../../../scripts/lib/suite-run.sh"
# started <model dir> <changed json>: every entry some job runs for the change.
started() {
    "$CIAJ" jobs "$1" "$LIST_TARGETS" "$2" main | jq -r '[.[] | select(.jobs | length > 0) | .key] | join(" ")'
}
eq "protected: a tree whose runner has no such rule: a change to the list starts no more" "on-pr" \
    "$(started "$WORKDIR/ciaj-lists" '["scripts/ci/t.list"]')"
mkdir -p scripts/lib
cp "$SR_LIB" scripts/lib/suite-run.sh
git add -A && git commit -q -m runner
"$CIAJ" model "$PWD" HEAD .claude/shirabe-extensions/verification-map.json "$WORKDIR/ciaj-same" >/dev/null 2>"$WORKDIR/ciaj.err"
eq "protected: ci-argv-jobs.sh model: exit 0" 0 "$?"
SAME="$WORKDIR/ciaj-same"
eq "protected: a change to the list alone starts every entry but the push-only and ready-only ones" \
    "on-pr far bracket crosses" "$(started "$SAME" '["scripts/ci/t.list"]')"
eq "protected: only the jobs that run the list start them" '["plain","signed","signedexpr"]' \
    "$("$CIAJ" jobs "$SAME" "$LIST_TARGETS" '["scripts/ci/t.list"]' main | jq -c '.[] | select(.key == "far") | [.jobs[].job]')"
eq "protected: a change to neither such a path nor an entry's own paths starts only the entry of every change" "on-pr" \
    "$(started "$SAME" '["scripts/ci/u.list", ".github/actionlint.yaml", ".github/workflows.md", "sub/.github/workflows/a.yml"]')"
# The runner reads a diff in which git quotes such a name, so it sees neither
# a directory it protects nor an entry's path.
eq "protected: a name git quotes starts nothing" "on-pr" \
    "$(started "$SAME" '[".github/workflows/\u00e9.yml", ".github/actions/a\"b", ".github/workflows/a\nb", "docs/\u00e9.md"]')"

# The runner's own answer, over every file of this repository's scripts, skills
# and .github and some paths that aren't there, against the lookup's.
echo "--- the runner's protected paths and the lookup's are the same"
(cd "$SCRIPT_DIR/../../.." && find scripts skills .github -type f 2>/dev/null; printf '%s\n' scripts/ci/t.list \
    .github/actions/a/b/action.yml .github/workflows/deep/a.txt .github/workflows .github/CODEOWNERS README.md) \
    | LC_ALL=C grep -v '[^ -~]' | LC_ALL=C sort -u > "$WORKDIR/paths"
( # shellcheck source=../../../scripts/lib/suite-run.sh
  . "$SR_LIB" || exit 1
  while IFS= read -r p; do
      if _sr_protected "$p" scripts/ci/t.list; then echo "$p" >&3; else echo "$p"; fi
  done < "$WORKDIR/paths" > "$WORKDIR/unprotected" 3> "$WORKDIR/protected" ) || fail "drift: the runner's library could not be read"
for p in scripts/lib/suite-run.sh scripts/ci/t.list .github/actions/a/b/action.yml .github/workflows/deep/a.txt; do
    grep -Fqx -- "$p" "$WORKDIR/protected" || fail "drift: the runner does not protect $p, so the comparison is empty"
done
# 200 at a time: Linux allows one argument 128 KiB.
EXTRA=""
while IFS= read -r some; do
    got=$(started "$SAME" "$some")
    [ "$got" = on-pr ] || EXTRA="$EXTRA [$got] for $some"
done <<EOF
$(jq -Rnc '[inputs] | range(0; length; 200) as $i | .[$i:$i + 200]' "$WORKDIR/unprotected")
EOF
eq "drift: a change to every path the runner doesn't protect starts no more" "" "$EXTRA"
MISSED=""
while IFS= read -r p; do
    [ "$(started "$SAME" "$(jq -cn --arg p "$p" '[$p]')")" = "on-pr far bracket crosses" ] || MISSED="$MISSED $p"
done < "$WORKDIR/protected"
eq "drift: a change to any one path the runner protects starts every entry" "" "$MISSED"

# A tree whose runner skips by another rule: its job may skip what the runner
# beside the lookup would run.
sed 's|^SUITE_RUN_PROTECTED_DIRS=.*|SUITE_RUN_PROTECTED_DIRS=".github/actions/"|' "$SR_LIB" > scripts/lib/suite-run.sh
git add -A && git commit -q -m "another rule"
"$CIAJ" model "$PWD" HEAD .claude/shirabe-extensions/verification-map.json "$WORKDIR/ciaj-other" >/dev/null 2>"$WORKDIR/ciaj.err"
eq "protected: a tree whose runner has another rule: a change under .github/workflows starts no more" "on-pr" \
    "$(started "$WORKDIR/ciaj-other" '[".github/workflows/lists.yml", "scripts/ci/t.list"]')"
eq "protected: a tree whose runner has another rule: an entry's own paths still count" "on-pr far" \
    "$(started "$WORKDIR/ciaj-other" '["docs/a/b.md"]')"
# An edit of the library outside the rule changes nothing.
{ cat "$SR_LIB"; echo '# a comment'; } > scripts/lib/suite-run.sh
git add -A && git commit -q -m "the same rule"
"$CIAJ" model "$PWD" HEAD .claude/shirabe-extensions/verification-map.json "$WORKDIR/ciaj-comment" >/dev/null 2>"$WORKDIR/ciaj.err"
eq "protected: a tree whose runner differs outside the rule: the paths count" "on-pr far bracket crosses" \
    "$(started "$WORKDIR/ciaj-comment" '["scripts/ci/t.list"]')"

# --- a declared twin missing at the head ---------------------------------------------

# ci.yml has a plain job, a one-value matrix job and a reusable call;
# expr.yml has a job whose name is an expression. A twin names a job by
# its id or name, a matrix job's check by `<job> (<values>)` and a reusable
# call's by `<caller> / <callee>`; an expression name matches anything in its
# workflow, since its check name can't be read without running it.
HELD_CI='on:
  pull_request:
jobs:
  plain:
    runs-on: ubuntu-latest
    steps:
      - run: echo plain
  gate:
    strategy:
      matrix:
        os: [ubuntu-latest]
    runs-on: ${{ matrix.os }}
    steps:
      - run: echo gate
  call:
    uses: ./.github/workflows/inner.yml
  mcall:
    strategy:
      matrix:
        v: [a]
    uses: ./.github/workflows/inner.yml'
HELD_INNER='on:
  workflow_call:
jobs:
  inner:
    runs-on: ubuntu-latest
    steps:
      - run: echo inner'
HELD_EXPR='on:
  pull_request:
jobs:
  e:
    name: ${{ github.event_name }} build
    runs-on: ubuntu-latest
    steps:
      - run: echo e'
# held_map <chk job> <gone workflow> <gone job>: chk's twin is a job of
# ci.yml, gone's a job of the named workflow.
held_map() {
    jq -cn --arg cj "$1" --arg gw "$2" --arg gj "$3" '{schema: "shirabe-verification-map/v1",
        commands: {
            chk: {run: ["scripts/check-a.sh"], hosted: [{workflow: ".github/workflows/ci.yml", job: $cj, runs: "chk"}]},
            gone: {run: ["scripts/check-b.sh"], hosted: [{workflow: $gw, job: $gj, runs: "gone"}]}},
        entries: [], default: ["chk", "gone"]}'
}

echo "--- a declared twin missing at the head holds the run"
mkrepo held "$(held_map gone-job .github/workflows/gone.yml x)" \
    "ci.yml=$HELD_CI" "inner.yml=$HELD_INNER" "expr.yml=$HELD_EXPR"
change src/main.rs
rm -f "$REC"
plan held
eq "held: --plan exits 5" 5 "$RC"
eq "held: the record resolves held" held "$(recq .resolution)"
eq "held: the reason names each missing twin" \
    "held: a declared twin is not at the head: chk: .github/workflows/ci.yml/gone-job; gone: .github/workflows/gone.yml/x" \
    "$(printf '%s\n' "$OUT" | sed -n 1p)"
has "held: the reason is on stderr too" "gone: .github/workflows/gone.yml/x" "$(cat "$WORKDIR/plan.err")"
has "held: chk's placement line says its twin is missing" \
    "chk: hosted .github/workflows/ci.yml/gone-job (its declared twin .github/workflows/ci.yml/gone-job is not at the head, so the run holds)" "$OUT"
[ ! -e "$REC" ] && pass "held: --plan ran neither command, cargo nor gh" || fail "held: --plan ran [$(cat "$REC")]"
RES=$("$RV" --locate --session held | sed -n 3p)
[ ! -e "$RES" ] && pass "held: no result, so no suite started" || fail "held: a result exists at $RES"
[ "$("$RV" --resolved --session held 2>/dev/null)" != hosted-ci ] \
    && pass "held: --resolved doesn't read hosted-ci" || fail "held: --resolved reads hosted-ci"

echo "--- the twin check reads matrix, reusable and expression names"
"$CIAJ" model "$PWD" HEAD .claude/shirabe-extensions/verification-map.json "$WORKDIR/ciaj-held" >/dev/null 2>"$WORKDIR/ciaj.err"
eq "ci-argv-jobs.sh model on the held repository: exit 0" 0 "$?"
TWINS=$("$CIAJ" twins "$WORKDIR/ciaj-held" '[
    {"key":"plain","workflow":".github/workflows/ci.yml","job":"plain"},
    {"key":"matrix","workflow":".github/workflows/ci.yml","job":"gate (ubuntu-latest)"},
    {"key":"bare-matrix","workflow":".github/workflows/ci.yml","job":"gate"},
    {"key":"suffixed-plain","workflow":".github/workflows/ci.yml","job":"plain (ubuntu-latest)"},
    {"key":"reusable","workflow":"./.github/workflows/ci.yml","job":"call / inner"},
    {"key":"matrix-reusable","workflow":".github/workflows/ci.yml","job":"mcall (a) / inner"},
    {"key":"suffixed-reusable","workflow":".github/workflows/ci.yml","job":"call (a) / inner"},
    {"key":"expression","workflow":".github/workflows/expr.yml","job":"pull_request build"},
    {"key":"no-job","workflow":".github/workflows/ci.yml","job":"gone-job"},
    {"key":"no-workflow","workflow":".github/workflows/gone.yml","job":"x"}]' '["src/main.rs"]' main | jq -c 'map({(.key): .present}) | add')
eq "ci-argv-jobs.sh twins: present and missing" \
    '{"plain":true,"matrix":true,"bare-matrix":true,"suffixed-plain":false,"reusable":true,"matrix-reusable":true,"suffixed-reusable":false,"expression":true,"no-job":false,"no-workflow":false}' "$TWINS"

echo "--- declared twins at the head place their commands"
mkrepo held-ok "$(held_map "gate (ubuntu-latest)" .github/workflows/ci.yml "call / inner")" \
    "ci.yml=$HELD_CI" "inner.yml=$HELD_INNER" "expr.yml=$HELD_EXPR"
change src/main.rs
rm -f "$REC"
plan held-ok
eq "held-ok: --plan exits 0 (hosted-ci)" 0 "$RC"
eq "held-ok: both are placed on their declared twins" \
    '[{"check":"chk","place":"hosted","job":".github/workflows/ci.yml/gate (ubuntu-latest)"},{"check":"gone","place":"hosted","job":".github/workflows/ci.yml/call / inner"}]' "$(placed)"
[ ! -e "$REC" ] && pass "held-ok: --plan ran nothing" || fail "held-ok: --plan ran [$(cat "$REC")]"

echo "--- without the coverage reader, only the workflow file is checked"
# A yq that fails stops the reader. gone's workflow file isn't at the head,
# so the run still holds on it; chk's is, but nothing says its job is there or
# starts, so chk runs here, its reason saying the job could not be checked.
mkdir -p "$WORKDIR/noyq"
printf '#!/bin/sh\nexit 1\n' > "$WORKDIR/noyq/yq"
chmod +x "$WORKDIR/noyq/yq"
cd "$WORKDIR/r-held" || exit 2
OUT=$(PATH="$WORKDIR/noyq:$PATH" "$RV" --plan --session held-noyq 2>"$WORKDIR/plan.err")
RC=$?
REC_JSON=$(cat "$KOTO_STUB_STORE/held-noyq/verification_plan" 2>/dev/null)
eq "no reader: --plan still exits 5 on the missing workflow" 5 "$RC"
eq "no reader: the reason names only the missing workflow" \
    "held: a declared twin is not at the head: gone: .github/workflows/gone.yml/x" "$(printf '%s\n' "$OUT" | sed -n 1p)"
eq "no reader: chk runs here" '{"place":"local_only","job":null}' \
    "$(recq '.placements[] | select(.check == "chk") | {place, job} | tojson')"
has "no reader: chk's reason says its job couldn't be checked" \
    "its declared twin .github/workflows/ci.yml/gone-job could not be checked at the head" \
    "$(recq '.placements[] | select(.check == "chk") | .reason')"
# The workflow path is the root's, so a plan run from a subdirectory finds the
# same file.
cd "$WORKDIR/r-held/src" || exit 2
OUT=$(PATH="$WORKDIR/noyq:$PATH" "$RV" --plan --session held-noyq-sub 2>"$WORKDIR/plan.err")
RC=$?
REC_JSON=$(cat "$KOTO_STUB_STORE/held-noyq-sub/verification_plan" 2>/dev/null)
eq "no reader, from a subdirectory: the reason still names only the missing workflow" \
    "5 held: a declared twin is not at the head: gone: .github/workflows/gone.yml/x" "$RC $(printf '%s\n' "$OUT" | sed -n 1p)"
eq "no reader, from a subdirectory: chk runs here" '{"place":"local_only","job":null}' \
    "$(recq '.placements[] | select(.check == "chk") | {place, job} | tojson')"
cd "$WORKDIR/r-held" || exit 2

# --- units, local_only, macOS and path filters --------------------------------------

CI_YML='name: CI
on:
  pull_request:
jobs:
  checks:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: scripts/check-a.sh
      - run: ./scripts/check-b.sh
  other:
    runs-on: ubuntu-latest
    steps:
      - run: scripts/check-s.sh
  macos:
    runs-on: macos-latest
    steps:
      - run: scripts/mac.sh
  always:
    if: always()
    runs-on: ubuntu-latest
    steps:
      - run: scripts/twin.sh
  macos-push:
    if: github.event_name == '"'"'push'"'"'
    runs-on: macos-latest
    steps:
      - run: scripts/twin.sh
  soft-job:
    continue-on-error: true
    runs-on: ubuntu-latest
    steps:
      - run: scripts/twin.sh
  soft-step:
    runs-on: ubuntu-latest
    steps:
      - run: scripts/twin.sh
        continue-on-error: true
  not-draft:
    if: github.event.pull_request.draft == false
    runs-on: ubuntu-latest
    steps:
      - run: echo ready
  gated:
    needs: not-draft
    runs-on: ubuntu-latest
    steps:
      - run: scripts/gated.sh
  deep:
    needs: [gated]
    runs-on: ubuntu-latest
    steps:
      - run: scripts/deep.sh
  orphan:
    needs: [nowhere]
    runs-on: ubuntu-latest
    steps:
      - run: scripts/orphan.sh
  setup:
    runs-on: ubuntu-latest
    steps:
      - run: echo setup
  after:
    needs: [setup]
    runs-on: ubuntu-latest
    steps:
      - run: scripts/after.sh'
FILTERED_YML='name: Filtered
on:
  pull_request:
    paths: ["docs/**"]
jobs:
  filtered:
    runs-on: ubuntu-latest
    steps:
      - run: scripts/filtered.sh'
PL_MAP=$(jq -cn '{schema: "shirabe-verification-map/v1",
    always_required: [],
    coverage: [{id: "check-a", run: ["scripts/check-a.sh"], class: "neutral", paths: ["a/**"]},
               {id: "check-b", run: ["scripts/check-b.sh"], class: "neutral", paths: ["b/**"]},
               {id: "check-s", run: ["scripts/check-s.sh"], class: "neutral", paths: ["s/**"]}],
    commands: {
        "unit-a": {run: ["scripts/check-a.sh"]},
        "named-b": {run: ["scripts/check-b.sh", "--all"], units: ["check-b"]},
        spread: {run: ["scripts/spread.sh"], units: ["check-a", "check-s"]},
        lo: {run: ["scripts/lo.sh"], local_only: true},
        "so-a": {run: ["scripts/check-a.sh"], signoff_only: true},
        mac: {run: ["scripts/mac.sh"]},
        twin: {run: ["scripts/twin.sh"]},
        filtered: {run: ["scripts/filtered.sh"]},
        gated: {run: ["scripts/gated.sh"]},
        deep: {run: ["scripts/deep.sh"]},
        orphan: {run: ["scripts/orphan.sh"]},
        after: {run: ["scripts/after.sh"]}},
    entries: [{paths: ["a/**"], commands: ["unit-a"]},
              {paths: ["b/**"], commands: ["named-b"]},
              {paths: ["s/**"], commands: ["spread"]},
              {paths: ["lo/**"], commands: ["lo"]},
              {paths: ["so/**"], commands: ["so-a"]},
              {paths: ["mac/**"], commands: ["mac"]},
              {paths: ["twin/**"], commands: ["twin"]},
              {paths: ["f/**"], commands: ["filtered"]},
              {paths: ["needs/**"], commands: ["gated", "deep", "orphan", "after"]}]}')

echo "--- coverage units"
mkrepo pl "$PL_MAP" "ci.yml=$CI_YML" "filtered.yml=$FILTERED_YML"
change a/x.txt b/x.txt
plan units
eq "units: --plan exits 0" 0 "$RC"
eq "units: both are units on the checks job" \
    '[{"check":"unit-a","place":"unit","job":".github/workflows/ci.yml/checks"},{"check":"named-b","place":"unit","job":".github/workflows/ci.yml/checks"}]' "$(placed)"
eq "units: each names its unit" '[["check-a"],["check-b"]]' "$(recq '[.placements[].units] | tojson')"

echo "--- units spread over two jobs"
# spread names check-a and check-s; the checks job runs one and the other job
# the other, and no one job runs both, so no job is its twin: a placement
# records one job, the one its checks are waited on by.
git checkout -q -B spread main
change s/x.txt
plan spread
eq "spread: --plan exits 1 (local)" 1 "$RC"
eq "spread: placed local_only" '[{"check":"spread","place":"local_only","job":null}]' "$(placed)"
eq "spread: the reason names both units" "no pull-request job runs coverage unit check-a, check-s" \
    "$(recq '.placements[0].reason')"

echo "--- local_only beside a hosted command"
git checkout -q -B lo-mixed main
change a/x.txt lo/x.txt
plan lo-mixed
eq "local_only: --plan exits 1 (something runs here)" 1 "$RC"
eq "local_only: it resolves hosted-ci" hosted-ci "$(recq .resolution)"
has "local_only: the reason names it" "the local-only ones run here: lo" "$(printf '%s\n' "$OUT" | sed -n 1p)"
eq "local_only: lo stays here, by the map's word" "the map marks it local_only" \
    "$(recq '.placements[] | select(.check == "lo") | .reason')"
eq "local_only: --resolved reads local" local "$("$RV" --resolved --session lo-mixed)"
rm -f "$REC"
"$RV" --start --session lo-mixed >"$WORKDIR/start.out" 2>&1 || fail "local_only: --start: $(cat "$WORKDIR/start.out")"
has "local_only: --start says it starts only the local-only commands" "starting only the local-only commands: lo" "$(cat "$WORKDIR/start.out")"
RES=$("$RV" --locate --session lo-mixed | sed -n 3p)
k=0
while [ ! -f "$RES" ] && [ "$k" -lt 150 ]; do sleep 0.2; k=$((k + 1)); done
eq "local_only: the result holds lo alone" '["lo"]' "$(jq -c '[.commands[].check]' "$RES" 2>/dev/null)"
eq "local_only: only lo ran" "lo " "$(cat "$REC" 2>/dev/null)"

echo "--- a result with only the local commands, once hosted jobs no longer run the rest"
# again <label> <want checks>: start lo-again and read what its result holds
# once no supervisor is left.
again() {
    "$RV" --start --session lo-again >"$WORKDIR/start.out" 2>&1 || fail "$1: --start: $(cat "$WORKDIR/start.out")"
    k=0
    while { [ ! -f "$RES" ] || [ -L "$(dirname "$RES")/lock" ]; } && [ "$k" -lt 150 ]; do sleep 0.2; k=$((k + 1)); done
    eq "$1" "$2" "$(jq -c '[.commands[].check] | sort' "$RES" 2>/dev/null)"
}
plan lo-again
RES=$("$RV" --locate --session lo-again | sed -n 3p)
again "a hosted plan: lo alone" '["lo"]'
rm -f "$REC"
again "the plan still hosted: the result stands" '["lo"]'
[ ! -e "$REC" ] && pass "the plan still hosted: nothing runs again" || fail "the plan still hosted: ran [$(cat "$REC")]"
echo gone > "$KOTO_STUB_STORE/lo-again/verification_twin_gone"
again "a twin gone since: both run here" '["lo","unit-a"]'
rm -f "$REC"
again "a twin gone since: the whole result stands" '["lo","unit-a"]'
[ ! -e "$REC" ] && pass "a twin gone since: nothing runs a third time" || fail "a twin gone since: ran again [$(cat "$REC")]"
rm -f "$KOTO_STUB_STORE/lo-again/verification_twin_gone"
rm -rf "$(dirname "$RES")"
again "hosted again, no result: lo alone" '["lo"]'
LA_PLAN="$KOTO_STUB_STORE/lo-again/verification_plan"
jq '.head = "0000000000000000000000000000000000000000"' "$LA_PLAN" > "$WORKDIR/la.json" && cp "$WORKDIR/la.json" "$LA_PLAN"
again "a hosted plan made for another commit: both run here" '["lo","unit-a"]'
has "a hosted plan made for another commit: --start warns" "WARNING: the verification plan is out of date" "$(cat "$WORKDIR/start.out")"
has "a hosted plan made for another commit: the warning names the current commit" "$(git rev-parse HEAD)" "$(cat "$WORKDIR/start.out")"
plan lo-again
rm -rf "$(dirname "$RES")"
again "planned here again, no result: lo alone" '["lo"]'
jq '.placements |= map(.place = "local_only")' "$LA_PLAN" > "$WORKDIR/la.json" && cp "$WORKDIR/la.json" "$LA_PLAN"
again "a plan that now leaves both here: both run" '["lo","unit-a"]'
plan lo-again
rm -rf "$(dirname "$RES")"
again "planned a third time, no result: lo alone" '["lo"]'
# Three launches that failed: --start never judged the partial result, so it
# goes, and the verdict holds rather than pass on it.
printf 'launch\nlaunch\nlaunch\n' > "$(dirname "$RES")/launches"
"$RV" --launch --session lo-again 2>"$WORKDIR/launch.err"
eq "the launch cap, a partial result: exit 1, nothing launched" 1 "$?"
[ ! -e "$RES" ] && pass "the launch cap: the partial result is gone" || fail "the launch cap: the partial result is still there"
has "the launch cap: stderr says why" "holds only the commands a hosted plan left here" "$(cat "$WORKDIR/launch.err")"
"$SCRIPT_DIR/check-verification.sh" --verdict --session lo-again >"$WORKDIR/verdict.out" 2>&1
eq "the launch cap: the verdict holds (7)" 7 "$?"
rm -f "$(dirname "$RES")/launches"
echo "no checks" > "$KOTO_STUB_STORE/lo-again/zero_checks"
plan lo-again
eq "no hosted checks: the plan resolves local" "1 local" "$RC $(recq .resolution)"
again "no hosted checks: both run here" '["lo","unit-a"]'
rm -rf "$(dirname "$RES")"
echo uncommitted >> top.txt
again "an uncommitted change: nothing runs" '[]'
eq "an uncommitted change: the result says so" dirty-tree "$(jq -r .status "$RES" 2>/dev/null)"
git checkout -q top.txt
again "the tree clean again: both run here" '["lo","unit-a"]'
printf 'launch\nlaunch\nlaunch\n' > "$(dirname "$RES")/launches"
"$RV" --launch --session lo-again
eq "the launch cap, a whole result: exit 1" 1 "$?"
eq "the launch cap, a whole result: it stays" '["lo","unit-a"]' "$(jq -c '[.commands[].check] | sort' "$RES" 2>/dev/null)"
rm -f "$(dirname "$RES")/launches"

echo "--- a plan made for another commit"
# fits <session> [<PATH prefix>]: run --plan-fits; sets RC and OUT (stderr).
fits() {
    OUT=$(PATH="${2:+$2:}$PATH" "$RV" --plan-fits --session "$1" 2>&1 >"$WORKDIR/fits.out")
    RC=$?
}
# start_fitting <session>: --start as the template's action runs it.
start_fitting() {
    "$RV" --start --require-fitting-plan --session "$1" >"$WORKDIR/start.out" 2>&1
    RC=$?
    RES=$("$RV" --locate --session "$1" | sed -n 3p)
}
# settled: wait until the result is there and its supervisor is gone.
settled() {
    k=0
    while { [ ! -f "$RES" ] || [ -L "$(dirname "$RES")/lock" ]; } && [ "$k" -lt 150 ]; do sleep 0.2; k=$((k + 1)); done
}
# untouched <label>: nothing ran at the head, and nothing is running.
untouched() {
    if [ ! -e "$REC" ] && [ ! -e "$RES" ] && [ ! -L "$(dirname "$RES")/lock" ]; then
        pass "$1: nothing started"
    else
        fail "$1: ran [$(cat "$REC" 2>/dev/null)], result [$(head -c 200 "$RES" 2>/dev/null)]"
    fi
}
git checkout -q -B fits main
change a/x.txt lo/x.txt
FITS_STORE="$KOTO_STUB_STORE/fits"
fits fits
eq "fits: a session with no plan: exit 0, nothing said" "0 " "$RC $OUT"
plan fits
fits fits
eq "fits: a plan made here: exit 0, nothing said" "0 " "$RC $OUT"
[ ! -e "$FITS_STORE/verification_plan_outdated" ] && pass "fits: a plan made here records no move" \
    || fail "fits: verification_plan_outdated is there for a plan that fits"
PLAN_HEAD=$(git rev-parse HEAD)
change a/x_test.txt
NOW_HEAD=$(git rev-parse HEAD)
fits fits
eq "fits: a commit since: exit 3" 3 "$RC"
has "fits: a commit since: it says out of date" "the verification plan is out of date" "$OUT"
has "fits: a commit since: it names the plan's commit" "$PLAN_HEAD" "$OUT"
has "fits: a commit since: it names the current commit" "$NOW_HEAD" "$OUT"
eq "fits: a commit since: the key records both" "$PLAN_HEAD $NOW_HEAD" \
    "$(jq -r '"\(.plan.head) \(.current.head)"' "$FITS_STORE/verification_plan_outdated" 2>/dev/null)"

rm -f "$REC"
start_fitting fits
eq "fits: --start --require-fitting-plan on it: exit 0" 0 "$RC"
untouched "fits: --start --require-fitting-plan on it"
has "fits: --start says out of date" "the verification plan is out of date" "$(cat "$WORKDIR/start.out")"
has "fits: --start names the plan's commit" "$PLAN_HEAD" "$(cat "$WORKDIR/start.out")"
has "fits: --start names the current commit" "$NOW_HEAD" "$(cat "$WORKDIR/start.out")"
"$SCRIPT_DIR/check-verification.sh" --verdict --session fits >"$WORKDIR/verdict.out" 2>&1
eq "fits: the verdict then reads 6, the way back to the go point" 6 "$?"

plan fits
fits fits
eq "fits: planned again: exit 4" 4 "$RC"
has "fits: planned again: it names the earlier plan's commit" "$PLAN_HEAD" "$OUT"
has "fits: planned again: it names the current commit" "$NOW_HEAD" "$OUT"
has "fits: planned again: it asks for a go" "needs a go now" "$OUT"
start_fitting fits
settled
eq "fits: planned again: --start runs the local-only check alone" "0 lo " "$RC $(cat "$REC" 2>/dev/null)"
# The message shows on every later visit at this commit, so it has to stay true
# after the new go was used, whatever an earlier go started.
fits fits
eq "fits: a visit after the new go: exit 4 still" 4 "$RC"
has "fits: a visit after the new go: the message still holds" "No earlier go carries over" "$OUT"
jq '.current.merge_base = "0000000000000000000000000000000000000000"' "$FITS_STORE/verification_plan_outdated" > "$WORKDIR/od.json" \
    && cp "$WORKDIR/od.json" "$FITS_STORE/verification_plan_outdated"
fits fits
eq "fits: a move recorded for another commit is not repeated: exit 0" "0 " "$RC $OUT"
jq '.merge_base = "0000000000000000000000000000000000000000"' "$FITS_STORE/verification_plan" > "$WORKDIR/od.json" \
    && cp "$WORKDIR/od.json" "$FITS_STORE/verification_plan"
fits fits
eq "fits: only the merge-base differs: exit 3" 3 "$RC"
has "fits: only the merge-base differs: it names that one" "0000000000000000000000000000000000000000" "$OUT"

echo "--- a plan that can't be read is not out of date"
rm -f "$REC" "$FITS_STORE/verification_plan_outdated"
change a/y.txt
for broken in 'not json' '[]' '{}' '{"head": 7, "merge_base": "abc"}' '{"head": "abc"}'; do
    printf '%s\n' "$broken" > "$FITS_STORE/verification_plan"
    fits fits
    eq "unreadable [$broken]: exit 2" 2 "$RC"
    has "unreadable [$broken]: it names the key" "verification_plan for session fits" "$OUT"
    hasnt "unreadable [$broken]: it isn't called out of date" "out of date" "$OUT"
    start_fitting fits
    eq "unreadable [$broken]: --start --require-fitting-plan exits 2" 2 "$RC"
    untouched "unreadable [$broken]: --start --require-fitting-plan"
done
[ ! -e "$FITS_STORE/verification_plan_outdated" ] && pass "unreadable: no move is recorded" \
    || fail "unreadable: verification_plan_outdated was written"
mkdir -p "$WORKDIR/badkoto"
printf '#!/bin/sh\necho "the store is locked"\nexit 1\n' > "$WORKDIR/badkoto/koto"
chmod +x "$WORKDIR/badkoto/koto"
fits fits "$WORKDIR/badkoto"
eq "unreadable: koto can't answer: exit 2" 2 "$RC"
has "unreadable: koto can't answer: it says so" "could not read verification_plan" "$OUT"

echo "--- a re-run and a run with no plan pass the check"
plan fits
rm -f "$REC"
start_fitting fits
settled
# A failed attempt at this head, a request to run it again, and a plan that is
# another commit's: the request is the agent's go, so the suite starts.
jq '.commands[0].exit_status = 1 | .commands[0].outcome = "failed"' "$RES" > "$WORKDIR/od.json" && cp "$WORKDIR/od.json" "$RES"
echo "a flake" > "$FITS_STORE/verification_rerun_request"
jq '.head = "0000000000000000000000000000000000000000"' "$FITS_STORE/verification_plan" > "$WORKDIR/od.json" \
    && cp "$WORKDIR/od.json" "$FITS_STORE/verification_plan"
rm -f "$REC"
start_fitting fits
settled
[ -s "$REC" ] && pass "a re-run taken: the suite starts" || fail "a re-run taken: nothing ran ($(cat "$WORKDIR/start.out"))"
rm -f "$REC"
start_fitting fits-none
settled
eq "no plan: --start --require-fitting-plan runs both" '0 ["lo","unit-a"]' "$RC $(jq -c '[.commands[].check] | sort' "$RES" 2>/dev/null)"
"$RV" --plan --require-fitting-plan --session fits >/dev/null 2>&1
eq "--require-fitting-plan is --start's alone: exit 2" 2 "$?"
"$RV" --start --require-fitting-plan --require-fitting-plan --session fits >/dev/null 2>&1
eq "--require-fitting-plan twice: exit 2" 2 "$?"
git checkout -q lo-mixed

echo "--- --start without a plan runs everything"
rm -f "$REC"
"$RV" --start --session lo-noplan >"$WORKDIR/start.out" 2>&1 || fail "no plan: --start: $(cat "$WORKDIR/start.out")"
RES=$("$RV" --locate --session lo-noplan | sed -n 3p)
k=0
while [ ! -f "$RES" ] && [ "$k" -lt 150 ]; do sleep 0.2; k=$((k + 1)); done
eq "no plan: the result holds both" '["lo","unit-a"]' "$(jq -c '[.commands[].check] | sort' "$RES" 2>/dev/null)"

echo "--- a signoff_only row keeps its local sign-off"
# so-a runs coverage unit check-a, which the checks job runs on a pull
# request, as unit-a does; its row says signoff_only, so it stays here.
git checkout -q -B so-mixed main
change a/x.txt so/x.txt
plan so-mixed
eq "signoff_only: --plan exits 1 (something runs here)" 1 "$RC"
eq "signoff_only: unit-a goes to the checks job, so-a stays here" \
    '[{"check":"unit-a","place":"unit","job":".github/workflows/ci.yml/checks"},{"check":"so-a","place":"local_only","job":null}]' "$(placed)"
eq "signoff_only: the reason says it keeps its local sign-off" "the map marks it signoff_only: it keeps its local sign-off" \
    "$(recq '.placements[] | select(.check == "so-a") | .reason')"

echo "--- a macOS job a pull request runs, and a filtered-out workflow"
# The macos job has no if: and a pull request runs it, so it is mac's twin:
# a hosted job covers a command on whichever OS it runs. The filtered
# workflow's paths leave this change out, so filtered stays here.
git checkout -q -B mac main
change mac/x.txt f/x.txt
plan mac
eq "mac and filtered: --plan exits 1 (filtered runs here)" 1 "$RC"
eq "mac and filtered: it resolves hosted-ci" hosted-ci "$(recq .resolution)"
has "mac and filtered: the reason names filtered alone" "the local-only ones run here: filtered" "$(printf '%s\n' "$OUT" | sed -n 1p)"
eq "mac and filtered: mac is hosted on the macOS job, filtered local_only" \
    '[{"check":"filtered","place":"local_only","job":null},{"check":"mac","place":"hosted","job":".github/workflows/ci.yml/macos"}]' \
    "$(recq '[.placements[] | {check, place, job}] | sort_by(.check) | tojson')"

echo "--- jobs a pull request skips or may skip, then a Linux one it runs"
# Four jobs run scripts/twin.sh: a macOS job whose if: keeps it off pull
# requests; an ubuntu job under if: always(), an if the lookup reads as no
# twin; and two whose job or step is continue-on-error, so a failure there
# fails no check. None is a twin, so twin stays here. Once main gains an
# ubuntu job whose if: is the pull_request event, that job is its twin.
git checkout -q -B mac-if main
change twin/x.txt
plan mac-if
eq "four jobs a pull request skips or may skip: --plan exits 1 (local)" 1 "$RC"
eq "four jobs a pull request skips or may skip: twin is local_only" '[{"check":"twin","place":"local_only","job":null}]' "$(placed)"
has "four jobs a pull request skips or may skip: the reason names it" "no hosted twin, declared or inferred, for: twin" "$OUT"

echo "--- jobs behind needs:"
# gated needs not-draft, whose if: is not the plain pull_request comparison,
# and GitHub skips a job whose needed job was skipped, so gated is no twin;
# deep needs gated, so it is none either; orphan needs a job the workflow
# doesn't define. after needs setup, which has no if:, so after is a twin.
git checkout -q -B needs main
change needs/x.txt
plan needs
eq "needs: --plan exits 1 (three run here)" 1 "$RC"
eq "needs: only after, whose need a pull request runs, is hosted" \
    '[{"check":"after","place":"hosted","job":".github/workflows/ci.yml/after"},{"check":"deep","place":"local_only","job":null},{"check":"gated","place":"local_only","job":null},{"check":"orphan","place":"local_only","job":null}]' \
    "$(recq '[.placements[] | {check, place, job}] | sort_by(.check) | tojson')"
git checkout -q -B linux-twin main
printf "  linux:\n    if: github.event_name == 'pull_request'\n    runs-on: ubuntu-latest\n    steps:\n      - run: scripts/twin.sh\n" >> .github/workflows/ci.yml
git commit -q -am "an ubuntu job runs twin.sh"
git push -q origin linux-twin:main && git fetch -q origin
git checkout -q -B linux-twin2 origin/main
change twin/x.txt
plan linux-twin
eq "an ubuntu job whose if: is the pull_request event: --plan exits 0" 0 "$RC"
eq "an ubuntu job a pull request runs: twin is hosted on it" '[{"check":"twin","place":"hosted","job":".github/workflows/ci.yml/linux"}]' "$(placed)"

echo "--- malformed placement fields"
git checkout -q -B bad origin/main
jq '.commands.lo.local_only = "yes"' .claude/shirabe-extensions/verification-map.json > m.json
mv m.json .claude/shirabe-extensions/verification-map.json
git commit -q -am "a bad local_only"
git push -q origin bad:main && git fetch -q origin
git checkout -q -B bad2 origin/main
change lo/x.txt
plan bad-lo
eq "bad local_only: --plan exits 1 (local)" 1 "$RC"
has "bad local_only: the reason names the row" "lo: local_only is not true or false" "$OUT"
git checkout -q -B bad3 origin/main
jq '.commands.lo.local_only = true | .commands["named-b"].units = ["check-z"]' .claude/shirabe-extensions/verification-map.json > m.json
mv m.json .claude/shirabe-extensions/verification-map.json
git commit -q -am "a unit that is not there"
git push -q origin bad3:main && git fetch -q origin
git checkout -q -B bad4 origin/main
change b/x.txt
plan bad-units
eq "unknown unit: --plan exits 1 (local)" 1 "$RC"
has "unknown unit: the reason names it" "named-b: units names a unit the coverage section does not have: check-z" "$OUT"
# Put the map back for the twins cases.
jq '.commands["named-b"].units = ["check-b"]' .claude/shirabe-extensions/verification-map.json > m.json
mv m.json .claude/shirabe-extensions/verification-map.json
git commit -q -am "the unit again"
git push -q origin bad4:main && git fetch -q origin

# --- --twins and --relevant ---------------------------------------------------------

echo "--- --twins with an inferred twin"
git checkout -q -B twins origin/main
change a/x.txt
plan twins
eq "twins: the run resolves hosted-ci, nothing here" 0 "$RC"
# The job the placement names reported and passed.
twin_gh_init "$WORKDIR/twin-gh" || exit 2
twin_gh_reset
twin_gh_run 1 .github/workflows/ci.yml
JOB=$(recq '.placements[0].job')
twin_gh_job 1 "${JOB#.github/workflows/ci.yml/}"
PATH="$WORKDIR/twin-gh/bin:$PATH" "$RV" --twins --session twins >/dev/null 2>"$WORKDIR/twins.err"
eq "twins: the default branch still runs check-a and its job passed: exit 0" 0 "$?"
# The same record holds while the workflow runs and hasn't listed the job yet.
twin_gh_reset
twin_gh_run 1 .github/workflows/ci.yml in_progress
PATH="$WORKDIR/twin-gh/bin:$PATH" "$RV" --twins --session twins >/dev/null 2>"$WORKDIR/twins.err"
eq "twins: an inferred twin's job that hasn't reported: exit 2" 2 "$?"

echo "--- --relevant with an inferred twin"
REL=$("$RV" --relevant --session twins 2>"$WORKDIR/rel.err")
eq "relevant: exit 0" 0 "$?"
has "relevant: every check of the inferred twin's workflow" "$(printf '.github/workflows/ci.yml\t*\tCI')" "$REL"

OTHER="$WORKDIR/other"
git clone -q "$WORKDIR/o-pl.git" "$OTHER" || exit 2
(cd "$OTHER" && grep -v 'check-a' .github/workflows/ci.yml > ci.new && mv ci.new .github/workflows/ci.yml \
    && git commit -q -am "drop check-a from CI" && git push -q origin main) || fail "twins: could not edit the remote's workflow"
"$RV" --twins --session twins >/dev/null 2>"$WORKDIR/twins.err"
eq "twins: the default branch's CI dropped the step: exit 1 after a fetch" 1 "$?"
has "twins: stderr names the check" "for: unit-a" "$(cat "$WORKDIR/twins.err")"
"$RV" --twins --session lo-mixed >/dev/null 2>"$WORKDIR/twins.err"
eq "twins: a local_only command has no twin to lose (its partner's is gone too)" 1 "$?"
has "twins: only the hosted one is named" "for: unit-a;" "$(cat "$WORKDIR/twins.err")"

echo
echo "verification-placement_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
