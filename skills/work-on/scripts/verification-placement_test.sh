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
#   - the fresh-repo check: a repository shaped like this one, whose map's
#     default runs `cargo test --workspace` and whose build-and-test.yml runs
#     it on every pull request, places a change to a Rust file on that job,
#     exits 0, and runs neither cargo nor gh;
#   - the lookup's own command entry (ci-argv-jobs.sh model and jobs) finds
#     the same job;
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
#     runs the argv and loses it once that step is gone;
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

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) pass "$1" ;; *) fail "$1: [$2] not in [$3]" ;; esac; }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
[ -x "$RV" ] || { echo "$RV is not executable" >&2; exit 2; }
[ -x "$CIAJ" ] || { echo "$CIAJ is not executable" >&2; exit 2; }
case "$(yq --version 2>&1)" in
    *mikefarah/yq*' version v4.'* | *mikefarah/yq*' version 4.'*) ;;
    *)
        echo "SKIP: mikefarah yq v4 not on PATH -- no twin can be inferred, so the placement cases cannot run"
        exit 0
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

# --- the fresh-repo check ------------------------------------------------------------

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

echo "--- the fresh-repo check: cargo test on its pull-request job"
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

echo "--- --start without a plan runs everything"
rm -f "$REC"
"$RV" --start --session lo-noplan >"$WORKDIR/start.out" 2>&1 || fail "no plan: --start: $(cat "$WORKDIR/start.out")"
RES=$("$RV" --locate --session lo-noplan | sed -n 3p)
k=0
while [ ! -f "$RES" ] && [ "$k" -lt 150 ]; do sleep 0.2; k=$((k + 1)); done
eq "no plan: the result holds both" '["lo","unit-a"]' "$(jq -c '[.commands[].check] | sort' "$RES" 2>/dev/null)"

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
"$RV" --twins --session twins >/dev/null 2>"$WORKDIR/twins.err"
eq "twins: the default branch still runs check-a: exit 0" 0 "$?"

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
