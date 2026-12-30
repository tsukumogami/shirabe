#!/usr/bin/env bash
# verification-nomap_test.sh -- a repository with no verification map, or one
# whose map selects nothing: does run-verification.sh --plan take the three
# cases (hosted CI when a pull-request workflow reaches the change, the
# repository's own test entry point when none does, none when it has
# neither), does --deferral give verification_deferred its reason, and does
# --zero-checks send a head that got no hosted checks back to the plan?
# Part of the work-on skill
#
# Builds throwaway repositories with a bare origin, each with only what its
# case needs on main: a workflow file, a test entry point, a map. koto is a
# stand-in on PATH that keeps context keys as files, and gh is a stand-in that
# answers `pr list` and `pr checks` from files, so nothing here reaches a real
# koto store or GitHub.
#
# Cases:
#   - a workflow whose on: block reaches the change resolves to hosted-ci
#     (exit 0) and records the workflow; the trigger forms it reads (a list,
#     a flow list, types, branches, branches-ignore, paths, paths-ignore, a
#     `!` pattern, a quoted "on") each reach or don't as GitHub would, but a
#     types filter reaches only when it lists both opened and synchronize, and
#     a paths filter never does past 3,000 changed files; a shape it can't
#     follow never reaches, since its filters may leave the change out, and
#     neither does pull_request_target, since its run usually checks out the
#     base branch;
#   - with no workflow that reaches it, the entry point resolves to local
#     (exit 1), in the order Makefile test target, scripts/test.sh, go.mod,
#     Cargo.toml, package.json test script; npm's placeholder and a Makefile
#     variable named test are no entry point;
#   - with neither, the plan resolves to none, exits 3 and says the notice on
#     stdout and stderr; --resolved reads none;
#   - a map that selects nothing takes the same three cases;
#   - zero_checks in the session skips the hosted case, and turns a hosted
#     resolution of a map's twins into local;
#   - --deferral exits 0 for twins, 4 for a no-map hosted plan, 3 for none,
#     and 1 for a plan with no hosted or none record, which it writes as an
#     undecided hosted-ci record; a koto failure is exit 2 and writes nothing;
#   - a plan record that is not one JSON object is never read as no record:
#     --deferral and --resolved exit 2 and say so, --deferral writes nothing
#     over it, and --zero-checks says so and does not route;
#   - --twins keeps a no-map hosted plan and an undecided one hosted when the
#     default branch has no map, since neither started a command with a twin;
#   - --zero-checks reads no checks only where it could route, starts the
#     window on the first empty read at a head, and past it exits 3 for a
#     hosted plan with no zero_checks, 5 for none, or for a local plan made
#     after zero_checks, from the repository's own entry point, or with a row
#     whose named job it couldn't be left to (3 instead when that plan was made
#     for another head, or a local one has no result at this head; 0 when a
#     check was skipped or timed out here), and 0 otherwise.
#
# Usage: verification-nomap_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
RV="$SCRIPT_DIR/run-verification.sh"
NOMAP_HOSTED_REASON="no verification map: hosted CI is the build of record"
UNDECIDED_REASON="the verification plan could not decide: hosted CI is the build of record"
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

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/verification-nomap-test.XXXXXX") || exit 2
WORKDIR=$(cd "$WORKDIR" && pwd -P) || exit 2
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
export XDG_STATE_HOME="$WORKDIR/state"
unset SHIRABE_VERIFY_FULL SHIRABE_VERIFY_BASE SHIRABE_ZERO_CHECKS_WINDOW
mkdir -p "$HOME" "$WORKDIR/bin"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main

# The koto stand-in: context add/exists/get/remove on files under
# $KOTO_STUB_STORE/<session>/<key>. A session whose name starts `broken`
# answers every call with exit 9, as a koto that can't be read.
cat > "$WORKDIR/bin/koto" <<'EOF'
#!/bin/sh
echo "$*" >> "$KOTO_STUB_STORE/calls"
case "${3-}" in broken*) exit 9 ;; esac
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
# The gh stand-in: `pr list` prints $GH_STUB/pr (the pull request's number)
# when it exists; `pr checks` prints $GH_STUB/checks, or $GH_STUB/checks.err
# on stderr with exit 1, or gh's own answer for a head with no checks. The two
# reads checks-newest.sh makes to judge a list are answered too: the pull
# request's URL and head, and when it was marked ready (never). Only
# acme/widgets#7 is answered; anything else exits 9.
cat > "$WORKDIR/bin/gh" <<'EOF'
#!/bin/sh
args="$*"
echo "$args" >> "$GH_STUB/calls"
case "$args" in
    "pr list "*) [ -f "$GH_STUB/pr" ] && cat "$GH_STUB/pr"; exit 0 ;;
    "pr view 7 --json url,headRefOid --jq "*)
        head=$(git rev-parse HEAD) || exit 1
        printf 'https://github.com/acme/widgets/pull/7\t%s\n' "$head"; exit 0 ;;
    "api graphql --include -f owner=acme -f name=widgets -F pr=7 "*READY_FOR_REVIEW_EVENT*" --hostname github.com")
        printf 'HTTP/2.0 200 OK\r\nDate: %s\r\n\r\n' "$(jq -nr 'now | strftime("%a, %d %b %Y %H:%M:%S GMT")')"
        echo '{"data": {"repository": {"pullRequest": {"state": "OPEN", "isDraft": false, "mergeable": "MERGEABLE", "updatedAt": "2020-01-01T00:00:00Z", "timelineItems": {"nodes": []}}}}}'
        exit 0 ;;
    "pr checks 7 "*)
        if [ -f "$GH_STUB/checks" ]; then cat "$GH_STUB/checks"; exit 0; fi
        if [ -f "$GH_STUB/checks.err" ]; then cat "$GH_STUB/checks.err" >&2; exit 1; fi
        echo "no checks reported on the 'work' branch" >&2
        exit 1 ;;
esac
echo "gh stand-in: refused: $args" >&2
exit 9
EOF
chmod +x "$WORKDIR/bin/koto" "$WORKDIR/bin/gh"
export KOTO_STUB_STORE="$WORKDIR/kotostore"
export GH_STUB="$WORKDIR/ghstub"
mkdir -p "$KOTO_STUB_STORE" "$GH_STUB"
export PATH="$WORKDIR/bin:$PATH"

# mkrepo <name>: a repository on main with top.txt, src/f.txt and docs/d.md
# and nothing else. Leaves the shell in it; put adds files to main.
mkrepo() {
    local dir="$WORKDIR/r-$1"
    REPO_NAME=$1
    git init -q --bare "$WORKDIR/o-$1.git" || exit 2
    mkdir -p "$dir/src" "$dir/docs"
    cd "$dir" || exit 2
    git init -q -b main .
    echo base > top.txt
    echo base > src/f.txt
    echo base > docs/d.md
}

# put <path> <content>: write <path> on main (printf %b, so \t and \n work).
put() {
    mkdir -p "$(dirname "$1")"
    printf '%b' "$2" > "$1"
}

# fork: commit main, push it to the bare origin, and check out a `work`
# branch from it.
fork() {
    git add -A && git commit -q -m init
    git remote add origin "$WORKDIR/o-$REPO_NAME.git"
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

# plan <session>: run --plan; sets RC, OUT, ERR and REC_JSON (the record).
plan() {
    OUT=$("$RV" --plan --session "$1" 2>"$WORKDIR/plan.err")
    RC=$?
    ERR=$(cat "$WORKDIR/plan.err")
    REC_JSON=$(cat "$KOTO_STUB_STORE/$1/verification_plan" 2>/dev/null)
}
recq() { printf '%s' "$REC_JSON" | jq -r "$1" 2>/dev/null; }

# mode <session> <mode> [env...]: run one mode; sets RC, OUT and ERR.
mode() {
    local s=$1 m=$2
    shift 2
    OUT=$(env "$@" "$RV" "$m" --session "$s" 2>"$WORKDIR/mode.err")
    RC=$?
    ERR=$(cat "$WORKDIR/mode.err")
}

WF_PR='on:\n  pull_request:\njobs:\n  t:\n    runs-on: ubuntu-latest\n'

# --- the hosted case -----------------------------------------------------------------

echo "--- no map, a pull-request workflow"
mkrepo hosted
put .github/workflows/ci.yml "$WF_PR"
fork
change top.txt
plan n-hosted
eq "hosted: --plan exits 0" 0 "$RC"
eq "hosted: it prints the resolution and the reason" "hosted-ci: $NOMAP_HOSTED_REASON" "$OUT"
eq "hosted: the record resolves to hosted-ci" hosted-ci "$(recq .resolution)"
eq "hosted: the record names the workflow" .github/workflows/ci.yml "$(recq .workflow)"
eq "hosted: the record starts nothing" 0 "$(recq '.started | length')"
eq "hosted: the record has no entry point and no notice" "null null" "$(recq '"\(.entry_point) \(.notice)"')"
eq "hosted: --resolved reads hosted-ci" hosted-ci "$("$RV" --resolved --session n-hosted)"
mode n-hosted --deferral
eq "hosted: --deferral exits 4 (no map, hosted CI)" 4 "$RC"
eq "hosted: --deferral prints the reason" "hosted-ci: $NOMAP_HOSTED_REASON" "$OUT"

# wfcase <label> <want: hosted-ci|none> <workflow text> <changed path>...
wfcase() {
    local label=$1 want=$2 text=$3
    shift 3
    mkrepo "wf-$label"
    put .github/workflows/w.yml "$text"
    fork
    change "$@"
    plan "w-$label"
    if [ "$want" = hosted-ci ]; then
        eq "on: $label: reaches the change (hosted-ci, exit 0)" "0 hosted-ci" "$RC $(recq .resolution)"
    else
        eq "on: $label: does not reach the change (none, exit 3)" "3 none" "$RC $(recq .resolution)"
    fi
}

echo "--- the trigger forms"
wfcase list hosted-ci 'on:\n  - push\n  - pull_request\n' top.txt
wfcase flow-list hosted-ci 'on: [push, pull_request]\n' top.txt
wfcase scalar hosted-ci 'on: pull_request\n' top.txt
wfcase quoted-on hosted-ci '"on":\n  pull_request:\n' top.txt
wfcase target none 'on:\n  pull_request_target:\n' top.txt
wfcase target-beside hosted-ci 'on: [pull_request, pull_request_target]\n' top.txt
wfcase push-only none 'on:\n  push:\n    branches: [main]\n' top.txt
wfcase types-opened hosted-ci 'on:\n  pull_request:\n    types: [opened, synchronize]\n' top.txt
wfcase types-no-push none 'on:\n  pull_request:\n    types: [opened, reopened, ready_for_review]\n' top.txt
wfcase types-push-only none 'on:\n  pull_request:\n    types:\n      - synchronize\n' top.txt
wfcase types-more hosted-ci 'on:\n  pull_request:\n    types: [opened, synchronize, reopened, labeled]\n' top.txt
wfcase types-closed none 'on:\n  pull_request:\n    types: [closed, labeled]\n' top.txt
wfcase branches-main hosted-ci 'on:\n  pull_request:\n    branches:\n      - main\n' top.txt
wfcase branches-release none "on:\n  pull_request:\n    branches: ['release/**']\n" top.txt
wfcase branches-ignore none 'on:\n  pull_request:\n    branches-ignore: [main]\n' top.txt
wfcase branches-negated none "on:\n  pull_request:\n    branches: ['**', '!main']\n" top.txt
wfcase paths-hit hosted-ci "on:\n  pull_request:\n    paths: ['src/**']\n" src/f.txt
wfcase paths-miss none "on:\n  pull_request:\n    paths: ['src/**']   # code only\n" top.txt docs/d.md
wfcase paths-ignore-all none "on:\n  pull_request:\n    paths-ignore: ['docs/**', '*.txt']\n" top.txt docs/d.md
wfcase paths-ignore-some hosted-ci "on:\n  pull_request:\n    paths-ignore: ['docs/**']\n" top.txt docs/d.md
# A trigger the reader can't parse doesn't count, even one that would start: its
# filters may leave the change out. These repositories have no test entry point
# to run instead, so the plan resolves none.
wfcase flow-mapping none 'on: {pull_request: {branches: [nope]}}\n' top.txt
wfcase target-mapping none 'on: {pull_request_target: {}}\n' top.txt
wfcase target-mapping-lines none 'on: {\n  push: {},\n  pull_request_target: {}\n  }\njobs:\n  a:\n    if: github.event_name == '"'pull_request'"'\n' top.txt
wfcase target-list-lines none 'on: [\n  pull_request_target\n  ]\n' top.txt
wfcase mapping-lines none 'on: {\n  push: {},\n  pull_request: {}\n  }\n' top.txt
wfcase mapping-first-column none 'on: {\npull_request: {}\n}\n' top.txt
wfcase mapping-quoted-hash none 'on: {push: {branches: ["a #b"]}, pull_request: {}}\n' top.txt
wfcase target-value none 'on: {pull_request_target: {paths: ["ci/pull_request.sh"]}}\n' ci/pull_request.sh
wfcase both-mapping none 'on: {pull_request: {paths: ["src/**"]}, pull_request_target: {}}\n' top.txt
wfcase both-inline-filter none 'on:\n  pull_request: {paths: ["src/**"]}\n  pull_request_target:\n' top.txt
wfcase inline-filter none 'on:\n  pull_request: {paths: ["src/**"]}\n' top.txt
wfcase filter-lines none 'on:\n  pull_request:\n    paths: [\n      "src/**"\n    ]\n' top.txt
wfcase anchor none 'on:\n  push:\n    paths-ignore: &skip\n      - "docs/**"\n  pull_request:\n    paths-ignore: *skip\n' docs/d.md
wfcase anchor-own none 'on:\n  pull_request:\n    paths-ignore: &skip\n      - "docs/**"\n' docs/d.md
wfcase anchor-item none 'on:\n  pull_request:\n    paths-ignore:\n      - *docs\n' docs/d.md
wfcase tag none 'on:\n  pull_request:\n    paths-ignore:\n      - !!str docs/**\n' docs/d.md
wfcase filters-under none 'on:\n  pull_request:\n    {paths: ["src/**"]}\n' top.txt
wfcase quoted-comma none 'on:\n  pull_request:\n    paths-ignore: ["docs,1/**"]\n' docs,1/d.md
wfcase quoted-hash none 'on:\n  pull_request:\n    paths-ignore:\n      - "docs #1/**"\n' "docs #1/d.md"
wfcase second-event none "on:\n  pull_request:\n    paths: ['src/**']\n  pull_request_target:\n" top.txt

echo "--- a change longer than GitHub compares with a path filter"
mkrepo wf-long
put .github/workflows/w.yml "on:\n  pull_request:\n    paths: ['src/**']\n"
fork
mkdir -p src && (cd src && awk 'BEGIN { for (i = 1; i <= 3001; i++) { f = "f" i; print i > f; close(f) } }')
git add -A && git commit -q -m "a long change" || exit 2
plan w-long
eq "3,001 files and a paths filter: none (exit 3)" "3 none" "$RC $(recq .resolution)"

echo "--- without ci-argv-jobs.sh no trigger can be judged, so none counts"
mkrepo wf-nolib
put .github/workflows/w.yml "on: pull_request\n"
fork
change top.txt
mkdir -p "$WORKDIR/nolib/skills/work-on"
cp -R "$SCRIPT_DIR" "$WORKDIR/nolib/skills/work-on/scripts"
cp -R "$SCRIPT_DIR/../../../scripts" "$WORKDIR/nolib/scripts"
rm "$WORKDIR/nolib/skills/work-on/scripts/ci-argv-jobs.sh"
OUT=$("$WORKDIR/nolib/skills/work-on/scripts/run-verification.sh" --plan --session w-nolib 2>"$WORKDIR/plan.err")
RC=$?
REC_JSON=$(cat "$KOTO_STUB_STORE/w-nolib/verification_plan" 2>/dev/null)
eq "no ci-argv-jobs.sh: none (exit 3)" "3 none" "$RC $(recq .resolution)"

echo "--- a workflow file that is not YAML by name is not read"
mkrepo wf-md
put .github/workflows/notes.md "$WF_PR"
fork
change top.txt
plan w-md
eq "a .md under the workflow directory: none (exit 3)" "3 none" "$RC $(recq .resolution)"

# --- the entry point -----------------------------------------------------------------

# entrycase <label> <want argv json> <want from> -- <path> <content> ...
entrycase() {
    local label=$1 argv=$2 from=$3
    shift 4
    mkrepo "ep-$label"
    while [ $# -ge 2 ]; do
        put "$1" "$2"
        shift 2
    done
    [ ! -f scripts/test.sh ] || [ "$label" = script-plain ] || chmod +x scripts/test.sh
    fork
    change top.txt
    plan "e-$label"
    if [ "$argv" = none ]; then
        eq "entry point: $label: none (exit 3)" "3 none" "$RC $(recq .resolution)"
        return
    fi
    eq "entry point: $label: local (exit 1)" "1 local" "$RC $(recq .resolution)"
    eq "entry point: $label: its argv" "$argv" "$(recq '.entry_point.argv | tojson')"
    eq "entry point: $label: where it was found" "$from" "$(recq .entry_point.from)"
}

echo "--- the test entry point, in order"
entrycase make '["make","test"]' "the test target of Makefile" -- \
    Makefile 'build:\n\ttrue\ntest: build\n\ttrue\n' scripts/test.sh '#!/bin/sh\n' go.mod 'module x\n'
entrycase make-multi '["make","test"]' "the test target of Makefile" -- \
    Makefile 'lint test check: deps\n\ttrue\n'
entrycase make-double-colon '["make","test"]' "the test target of Makefile" -- \
    Makefile 'test::\n\ttrue\n'
entrycase script '["scripts/test.sh"]' scripts/test.sh -- \
    Makefile 'build:\n\ttrue\n' scripts/test.sh '#!/bin/sh\n' go.mod 'module x\n'
entrycase script-plain '["bash","scripts/test.sh"]' scripts/test.sh -- \
    scripts/test.sh 'true\n'
entrycase make-var '["go","test","./..."]' go.mod -- \
    Makefile 'test := yes\nbuild:\n\ttrue\n' go.mod 'module x\n'
entrycase go '["go","test","./..."]' go.mod -- \
    go.mod 'module x\n' Cargo.toml '[package]\n' package.json '{"scripts": {"test": "node t.js"}}\n'
entrycase cargo '["cargo","test"]' Cargo.toml -- \
    Cargo.toml '[package]\n' package.json '{"scripts": {"test": "node t.js"}}\n'
entrycase npm '["npm","test"]' "the test script of package.json" -- \
    package.json '{"scripts": {"test": "node t.js"}}\n'
entrycase npm-placeholder none "" -- \
    package.json '{"scripts": {"test": "echo \\"Error: no test specified\\" && exit 1"}}\n'
entrycase nothing none "" -- \
    README.md 'hello\n'

echo "--- the local record"
cd "$WORKDIR/r-ep-script" || exit 2
plan e-script
case "$OUT" in
    "local: no .claude/shirabe-extensions/verification-map.json at the merge-base "*", and no pull-request workflow at the merge-base is known to reach the change: the repository's own test entry point runs here, from scripts/test.sh: scripts/test.sh")
        pass "local: the reason names the entry point" ;;
    *) fail "local: printed [$OUT]" ;;
esac
eq "local: the record starts the entry point" '[{"check":"entry-point","id":"entry-point","hosted":[]}]' "$(recq '.started | tojson')"
eq "local: the record's entry point id" entry-point "$(recq .entry_point.id)"
eq "local: --resolved reads local" local "$("$RV" --resolved --session e-script)"

# --- none --------------------------------------------------------------------------

echo "--- none"
cd "$WORKDIR/r-ep-nothing" || exit 2
plan e-nothing
eq "none: --plan exits 3" 3 "$RC"
eq "none: stdout is the resolution line, then the notice" 2 "$(printf '%s\n' "$OUT" | grep -c .)"
case "$(printf '%s\n' "$OUT" | sed -n 1p)" in
    "none: "*"and the repository has no test entry point: nothing verifies this change") pass "none: the first line is the reason" ;;
    *) fail "none: the first line is [$(printf '%s\n' "$OUT" | sed -n 1p)]" ;;
esac
has "none: stdout carries the notice" "notice: nothing will verify this change" "$OUT"
has "none: stderr carries the notice" "notice: nothing will verify this change" "$ERR"
has "none: the record carries the notice" "notice: nothing will verify this change" "$(recq .notice)"
eq "none: --resolved reads none" none "$("$RV" --resolved --session e-nothing)"
mode e-nothing --deferral
eq "none: --deferral exits 3" 3 "$RC"
has "none: --deferral prints the resolution" "none: " "$OUT"
eq "none: --deferral leaves the record as it was" none "$(jq -r .resolution "$KOTO_STUB_STORE/e-nothing/verification_plan")"

# --- a map that selects nothing -------------------------------------------------------

MAP_DOCS='{"schema": "shirabe-verification-map/v1", "commands": {"d": {"run": ["true"]}}, "entries": [{"paths": ["docs/**"], "commands": ["d"]}]}'

echo "--- a map that selects nothing"
mkrepo sel-hosted
put .claude/shirabe-extensions/verification-map.json "$MAP_DOCS"
put .github/workflows/ci.yml "$WF_PR"
fork
change top.txt
plan s-hosted
eq "selects nothing, a workflow: hosted-ci (exit 0)" "0 hosted-ci" "$RC $(recq .resolution)"
eq "selects nothing, a workflow: the no-map reason" "$NOMAP_HOSTED_REASON" "$(recq .reason)"

mkrepo sel-entry
put .claude/shirabe-extensions/verification-map.json "$MAP_DOCS"
put Makefile 'test:\n\ttrue\n'
fork
change top.txt
plan s-entry
eq "selects nothing, a Makefile: local (exit 1)" "1 local" "$RC $(recq .resolution)"
case "$OUT" in "local: the map selects nothing for this change, and no pull-request workflow"*) pass "selects nothing: the reason says the map selects nothing" ;;
    *) fail "selects nothing: printed [$OUT]" ;; esac

mkrepo sel-none
put .claude/shirabe-extensions/verification-map.json "$MAP_DOCS"
fork
change top.txt
plan s-none
eq "selects nothing, neither: none (exit 3)" "3 none" "$RC $(recq .resolution)"

# --- zero_checks ------------------------------------------------------------------

echo "--- zero_checks"
cd "$WORKDIR/r-hosted" || exit 2
mkdir -p "$KOTO_STUB_STORE/z-wf"
echo "no checks" > "$KOTO_STUB_STORE/z-wf/zero_checks"
plan z-wf
eq "zero_checks, a workflow and no entry point: none (exit 3)" "3 none" "$RC $(recq .resolution)"
has "zero_checks: the reason says the head got no hosted checks" "the head got no hosted checks after the start window" "$(recq .reason)"
eq "zero_checks: the record says so" true "$(recq .zero_checks)"

mkrepo zero-entry
put .github/workflows/ci.yml "$WF_PR"
put Makefile 'test:\n\ttrue\n'
fork
change top.txt
plan z-entry-first
eq "a workflow and a Makefile, before zero_checks: hosted-ci" "0 hosted-ci" "$RC $(recq .resolution)"
mkdir -p "$KOTO_STUB_STORE/z-entry"
echo "no checks" > "$KOTO_STUB_STORE/z-entry/zero_checks"
plan z-entry
eq "a workflow and a Makefile, with zero_checks: local (exit 1)" "1 local" "$RC $(recq .resolution)"
eq "with zero_checks: the entry point runs" '["make","test"]' "$(recq '.entry_point.argv | tojson')"

TWIN='{"workflow": ".github/workflows/ci.yml", "job": "gate (ubuntu-latest)", "runs": "chk {skill}"}'
MAP_TWIN=$(jq -cn --argjson t "$TWIN" '{schema: "shirabe-verification-map/v1",
    commands: {chk: {run: ["true"], each: "skills/*", hosted: [$t]}},
    entries: [{paths: ["skills/**"], commands: ["chk"]}]}')
mkrepo zero-twin
put .claude/shirabe-extensions/verification-map.json "$MAP_TWIN"
put .github/workflows/ci.yml 'on:\n  pull_request:\njobs:\n  gate:\n    strategy:\n      matrix:\n        os: [ubuntu-latest]\n    runs-on: ubuntu-latest\n    steps:\n      - run: "true"\n'
put skills/a/f.txt 'base\n'
fork
change skills/a/f.txt
plan z-twin-first
eq "a map's twins, before zero_checks: hosted-ci" "0 hosted-ci" "$RC $(recq .resolution)"
mkdir -p "$KOTO_STUB_STORE/z-twin"
echo "no checks" > "$KOTO_STUB_STORE/z-twin/zero_checks"
plan z-twin
eq "a map's twins, with zero_checks: local (exit 1)" "1 local" "$RC $(recq .resolution)"
has "a map's twins, with zero_checks: the reason names the key" "(zero_checks)" "$OUT"
eq "a map's twins, with zero_checks: the record says so" true "$(recq .zero_checks)"

# --- --deferral ---------------------------------------------------------------------

echo "--- --deferral"
mode z-twin-first --deferral
eq "twins: --deferral exits 0" 0 "$RC"
eq "twins: --deferral prints the reason" "hosted-ci: $HOSTED_REASON" "$OUT"

mode d-none --deferral
eq "no record: --deferral exits 1" 1 "$RC"
eq "no record: it prints the undecided reason" "hosted-ci: $UNDECIDED_REASON" "$OUT"
REC_JSON=$(cat "$KOTO_STUB_STORE/d-none/verification_plan" 2>/dev/null)
eq "no record: it writes a hosted-ci record" hosted-ci "$(recq .resolution)"
eq "no record: the record is undecided, at this head, replacing nothing" "true $(git rev-parse HEAD) null" \
    "$(recq '"\(.undecided) \(.head) \(.replaced)"')"
eq "no record: --resolved then reads hosted-ci" hosted-ci "$("$RV" --resolved --session d-none)"
mode d-none --deferral
eq "an undecided record: a second --deferral exits 1 too" 1 "$RC"

mode z-twin --deferral
eq "a local record: --deferral exits 1" 1 "$RC"
REC_JSON=$(cat "$KOTO_STUB_STORE/z-twin/verification_plan" 2>/dev/null)
eq "a local record: it is replaced, and says what it replaced" "hosted-ci local true" \
    "$(recq '"\(.resolution) \(.replaced) \(.undecided)"')"

mode broken-koto --deferral
eq "koto can't be read: --deferral exits 2" 2 "$RC"
[ ! -e "$KOTO_STUB_STORE/broken-koto/verification_plan" ] && pass "koto can't be read: nothing is written" \
    || fail "koto can't be read: a record was written"

# A broken record, text that isn't JSON or JSON that isn't an object, is said
# on stderr and never read as no record, so it is never written over as an
# undecided plan or taken to mean local.
mkdir -p "$KOTO_STUB_STORE/m-text" "$KOTO_STUB_STORE/m-array"
printf 'not json' > "$KOTO_STUB_STORE/m-text/verification_plan"
printf '["none"]' > "$KOTO_STUB_STORE/m-array/verification_plan"
mode m-text --deferral
eq "a record that is not JSON: --deferral exits 2" 2 "$RC"
has "a record that is not JSON: --deferral says why" "is not one JSON object" "$ERR"
eq "a record that is not JSON: it is not written over" "not json" "$(cat "$KOTO_STUB_STORE/m-text/verification_plan")"
mode m-array --deferral
eq "a record that is not an object: --deferral exits 2" 2 "$RC"
eq "a record that is not an object: it is not written over" '["none"]' "$(cat "$KOTO_STUB_STORE/m-array/verification_plan")"
mode m-text --resolved
eq "a record that is not JSON: --resolved exits 2" 2 "$RC"
eq "a record that is not JSON: --resolved prints no route" "" "$OUT"
has "a record that is not JSON: --resolved says why" "is not one JSON object" "$ERR"
mode m-array --resolved
eq "a record that is not an object: --resolved exits 2" 2 "$RC"

# --- --twins ------------------------------------------------------------------------
#
# ci_monitor's twin re-check reads the default branch's map. In a repository
# with none, a hosted record that started no command must stay hosted.

echo "--- --twins"
cd "$WORKDIR/r-hosted" || exit 2
[ -z "$(git ls-tree origin/main -- .claude/shirabe-extensions/verification-map.json)" ] \
    && pass "twins: the default branch has no map" || fail "twins: the default branch has a map"
mode n-hosted --twins
eq "twins: a no-map hosted plan stays hosted (exit 0)" 0 "$RC"
eq "twins: it says nothing about a lost twin" "" "$ERR"
mode t-undecided --deferral
eq "twins: an undecided record is written first" 1 "$RC"
mode t-undecided --twins
eq "twins: an undecided hosted record stays hosted (exit 0)" 0 "$RC"
eq "twins: --resolved still reads hosted-ci" hosted-ci "$("$RV" --resolved --session t-undecided)"

# --- --zero-checks ------------------------------------------------------------------

# stored <session> <outcome>: the result at HEAD, holding one record.
stored() {
    local res
    res=$("$RV" --locate --session "$1" | sed -n 3p)
    mkdir -p "$(dirname "$res")"
    jq -n --arg o "$2" '{status: "done", commands: [{check: "chk", outcome: $o}]}' > "$res"
}

echo "--- --zero-checks"
cd "$WORKDIR/r-hosted" || exit 2
HEAD_NOW=$(git rev-parse HEAD)
echo 7 > "$GH_STUB/pr"
rm -f "$GH_STUB/calls"
mode n-hosted --zero-checks
eq "hosted, first empty read: exit 0" 0 "$RC"
has "hosted, first empty read: the window starts" "the start window of 600s runs from now" "$OUT"
eq "hosted, first empty read: zero_checks_seen holds this head" "$HEAD_NOW" \
    "$(jq -r .head "$KOTO_STUB_STORE/n-hosted/zero_checks_seen" 2>/dev/null)"
mode n-hosted --zero-checks
eq "hosted, inside the window: exit 0" 0 "$RC"
has "hosted, inside the window: it says how far in" "into the start window of 600s" "$OUT"
mode n-hosted --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "hosted, past the window: exit 3 (back to the plan)" 3 "$RC"
has "hosted, past the window: it says so" "no hosted checks on $HEAD_NOW after the start window" "$OUT"

echo '[{"bucket":"pass"}]' > "$GH_STUB/checks"
mode n-hosted --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "hosted, with a check: exit 0" 0 "$RC"
case "$ERR" in
    *"could not read the checks"*) fail "hosted, with a check: the checks were read: $ERR" ;;
    *) pass "hosted, with a check: the checks were read" ;;
esac
echo '[]' > "$GH_STUB/checks"
mode n-hosted --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "hosted, an empty list reads as no checks: exit 3" 3 "$RC"
rm -f "$GH_STUB/checks"

echo 'HTTP 502: Bad Gateway' > "$GH_STUB/checks.err"
mode n-hosted --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "hosted, a failed read: exit 0" 0 "$RC"
has "hosted, a failed read: stderr says so" "could not read the checks of #7" "$ERR"
echo 'GraphQL: a line that holds the words no checks reported' > "$GH_STUB/checks.err"
mode n-hosted --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "hosted, a failed read whose error text holds the words inside a line isn't no checks: exit 0" 0 "$RC"
has "hosted, the words inside a line: stderr says the read failed" "could not read the checks of #7" "$ERR"
echo "no checks reported on the 'work' branch" > "$GH_STUB/checks.err"
mode n-hosted --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "hosted, gh's own line at the same head still reads as no checks: exit 3" 3 "$RC"
rm -f "$GH_STUB/checks.err"

rm -f "$GH_STUB/pr"
mode n-hosted --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "hosted, no pull request: exit 0" 0 "$RC"
echo 7 > "$GH_STUB/pr"

jq -cn '{head: "0000000000000000000000000000000000000000", at: 0}' > "$KOTO_STUB_STORE/n-hosted/zero_checks_seen"
mode n-hosted --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "hosted, a window seen at another head: exit 0, the window starts again" 0 "$RC"
eq "hosted, another head: zero_checks_seen now holds this head" "$HEAD_NOW" \
    "$(jq -r .head "$KOTO_STUB_STORE/n-hosted/zero_checks_seen" 2>/dev/null)"

echo "no checks" > "$KOTO_STUB_STORE/n-hosted/zero_checks"
rm -f "$GH_STUB/calls"
mode n-hosted --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "hosted, zero_checks already recorded: exit 0" 0 "$RC"
[ ! -e "$GH_STUB/calls" ] && pass "hosted, zero_checks already recorded: no checks read" \
    || fail "hosted, zero_checks recorded: gh was called: $(cat "$GH_STUB/calls")"
rm -f "$KOTO_STUB_STORE/n-hosted/zero_checks"

cd "$WORKDIR/r-ep-nothing" || exit 2
mode e-nothing --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "none, first empty read: exit 0" 0 "$RC"
mode e-nothing --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "none, past the window: exit 5 (on to ci_pass_counting)" 5 "$RC"

cd "$WORKDIR/r-ep-script" || exit 2
mode e-script --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
mode e-script --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "local from the entry point, no result at this head: exit 3 (back to the plan)" 3 "$RC"
stored e-script passed
mode e-script --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "local from the entry point, past the window: exit 5" 5 "$RC"

# A workflow that doesn't start on a push gives a pushed fix no checks, so what
# ran here before the fix must not stand for it.
mkrepo zero-moved
put .github/workflows/w.yml "on:\n  pull_request:\n    types: [opened, reopened, ready_for_review]\n"
put Makefile "test:\n\t@true\n"
fork
change top.txt
plan z-moved
eq "a workflow no push starts: local, from the entry point" "1 local" "$RC $(recq .resolution)"
stored z-moved passed
mode z-moved --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
mode z-moved --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "local, the head it was planned at: exit 5" 5 "$RC"
change top.txt
mode z-moved --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "local, a fix pushed since: the window starts again" 0 "$RC"
mode z-moved --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "local, a fix pushed since, past the window: exit 3 (back to the plan)" 3 "$RC"
echo "no checks" > "$KOTO_STUB_STORE/z-moved/zero_checks"
plan z-moved
stored z-moved passed
mode z-moved --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "local, planned again at the new head: exit 5" 5 "$RC"
change top.txt
mode z-moved --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
mode z-moved --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "local, a second fix after zero_checks: exit 3" 3 "$RC"

# The map selects nothing for the first commit and its check for the fix.
mkrepo zero-none-moved
put .github/workflows/w.yml "on:\n  pull_request:\n    types: [opened, reopened, ready_for_review]\n"
put .claude/shirabe-extensions/verification-map.json '{"schema":"shirabe-verification-map/v1","commands":{"src":{"run":["true"]}},"entries":[{"paths":["src/**"],"commands":["src"]}]}\n'
fork
change top.txt
plan z-none
eq "a map that selects nothing, a workflow no push starts: none" "3 none" "$RC $(recq .resolution)"
mode z-none --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
mode z-none --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "none, the head it was planned at: exit 5" 5 "$RC"
change src/f.txt
mode z-none --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
mode z-none --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "none, a fix the map covers pushed since: exit 3 (back to the plan)" 3 "$RC"
echo "no checks" > "$KOTO_STUB_STORE/z-none/zero_checks"
plan z-none
eq "none, planned again at the new head: local" "1 local" "$RC $(recq .resolution)"
case "$(recq .reason)" in
    *"the commands the map selects run here") pass "none, planned again: the map's commands run here" ;;
    *) fail "none, planned again: the reason is [$(recq .reason)]" ;;
esac
stored z-none passed
mode z-none --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "none, once that head verified here: exit 5" 5 "$RC"

echo "--- --zero-checks where the map's checks all ran here"
# here_repo <name> <row fields>: a map row naming a job in a workflow whose
# filter leaves the change out, planned at HEAD, its window already over.
here_repo() {
    mkrepo "$1"
    put .github/workflows/ci.yml "on:\n  pull_request:\n    paths: ['other/**']\njobs:\n  gate:\n    runs-on: ubuntu-latest\n    steps:\n      - run: chk\n"
    put .claude/shirabe-extensions/verification-map.json "{\"schema\":\"shirabe-verification-map/v1\",\"commands\":{\"chk\":{\"run\":[\"true\"]$2}},\"entries\":[{\"paths\":[\"src/**\"],\"commands\":[\"chk\"]}]}\n"
    fork
    change src/f.txt
    plan "$1"
    eq "$1: the check runs here" "1 local local_only" "$RC $(recq .resolution) $(recq '.placements[0].place')"
    mode "$1" --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
    mode "$1" --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
}
JOB=',\"hosted\":[{\"workflow\":\".github/workflows/ci.yml\",\"job\":\"gate\",\"runs\":\"chk\"}]'
JOB=${JOB//\\/}
here_repo here-left-out "$JOB"
eq "a named job this change doesn't start, no result: exit 3 (back to the plan)" 3 "$RC"
stored here-left-out passed
mode here-left-out --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "a named job, its check passed here: exit 5" 5 "$RC"
stored here-left-out skipped-no-signoff
mode here-left-out --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "a named job, a sign-off check skipped here: exit 0, it waits" 0 "$RC"
has "a skipped sign-off check: stderr says nothing passed it" "a check was skipped or didn't pass on this host" "$ERR"
change src/f.txt
mode here-left-out --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
mode here-left-out --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "a named job, a commit pushed since: exit 3 (back to the plan)" 3 "$RC"
here_repo here-local-only "$JOB,\"local_only\":true"
eq "a row the map keeps here: exit 0, it waits" 0 "$RC"
here_repo here-signoff "$JOB,\"signoff_only\":true"
eq "a row that only a sign-off runs: exit 0, it waits" 0 "$RC"
echo "no checks" > "$KOTO_STUB_STORE/here-signoff/zero_checks"
stored here-signoff passed
mode here-signoff --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
mode here-signoff --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "after zero_checks, a sign-off check that passed here: exit 5" 5 "$RC"
stored here-signoff skipped-no-signoff
mode here-signoff --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "after zero_checks, a sign-off check skipped here: exit 0, it waits" 0 "$RC"
# Timed out here and left to its hosted job, which never came: exit 5 would
# leave ci_monitor no edge, since the hosted record can't settle.
for out in timed-out-limit timed-out-inside; do
    stored here-signoff "$out"
    mode here-signoff --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
    eq "after zero_checks, a check that ended $out here: exit 0, it waits" 0 "$RC"
    has "after zero_checks, $out: stderr says nothing passed it" "nothing passed it" "$ERR"
done
stored here-signoff carried
mode here-signoff --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "after zero_checks, a carried check: exit 5" 5 "$RC"
here_repo here-gone "$JOB"
echo gone > "$KOTO_STUB_STORE/here-gone/verification_twin_gone"
plan here-gone
mode here-gone --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "a twin gone, planned again: local, and it waits" "local 0" "$(recq .resolution) $RC"

# The workflow doesn't parse, so nothing says whether the job starts.
mkrepo here-unread
put .github/workflows/ci.yml "on: [pull_request\njobs: {gate: {\n"
put .claude/shirabe-extensions/verification-map.json "{\"schema\":\"shirabe-verification-map/v1\",\"commands\":{\"chk\":{\"run\":[\"true\"]$JOB}},\"entries\":[{\"paths\":[\"src/**\"],\"commands\":[\"chk\"]}]}\n"
fork
change src/f.txt
plan here-unread
eq "a job that can't be read: the check runs here" "1 local local_only" "$RC $(recq .resolution) $(recq '.placements[0].place')"
stored here-unread passed
mode here-unread --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
mode here-unread --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "a job that can't be read, its check ran here: exit 5" 5 "$RC"

mkrepo here-badmap
put .github/workflows/w.yml "$WF_PR"
put .claude/shirabe-extensions/verification-map.json "{\n"
fork
change src/f.txt
plan here-badmap
eq "a map that doesn't parse: local, never hosted or none" "1 local" "$RC $(recq .resolution)"
mode here-badmap --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
mode here-badmap --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "a map that doesn't parse: exit 0" 0 "$RC"

cd "$WORKDIR/r-hosted" || exit 2
mode here-undecided --deferral
mode here-undecided --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
mode here-undecided --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "a plan that couldn't decide: exit 3 (back to the plan)" 3 "$RC"

cd "$WORKDIR/r-zero-twin" || exit 2
mode z-twin-local --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "no record at all: exit 0" 0 "$RC"
mkdir -p "$KOTO_STUB_STORE/z-twin-local"
jq -cn --arg h "$(git rev-parse HEAD)" '{head: $h, resolution: "local", reason: "x", started: [], carried: []}' > "$KOTO_STUB_STORE/z-twin-local/verification_plan"
rm -f "$GH_STUB/calls"
mode z-twin-local --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "a local map run with no zero_checks: exit 0" 0 "$RC"
[ ! -e "$GH_STUB/calls" ] && pass "a local map run: no checks read" \
    || fail "a local map run: gh was called: $(cat "$GH_STUB/calls")"
echo "no checks" > "$KOTO_STUB_STORE/z-twin-local/zero_checks"
stored z-twin-local passed
mode z-twin-local --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
mode z-twin-local --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "a local run after zero_checks, past the window: exit 5" 5 "$RC"

mode z-twin-local --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=ten
eq "a window that is not a number of seconds: exit 2" 2 "$RC"

: > "$GH_STUB/calls"
mode m-text --zero-checks SHIRABE_ZERO_CHECKS_WINDOW=0
eq "a record that is not JSON: --zero-checks exits 0" 0 "$RC"
has "a record that is not JSON: --zero-checks says why" "is not one JSON object" "$ERR"
eq "a record that is not JSON: --zero-checks reads no checks" "" "$(cat "$GH_STUB/calls")"

echo
echo "verification-nomap_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
