#!/usr/bin/env bash
# signoff-check_test.sh -- does the hosted sign-off check skip a suite-list
# entry only when a valid local sign-off stands for every unit that names it,
# and does every way it can fail leave the entry to run?
#
# Three things are tested, all in a throwaway git repository holding copies of
# the check, the reader, the suite runner and its library, a verification map
# and three suite lists:
#   - scripts/signoff-check.sh, entry by entry: who posted the status, its
#     state, its platform, its description, the map blob, the ancestry of its
#     base and the paths changed since;
#   - scripts/run-suites.sh with SUITE_SIGNOFF=1, which asks the check and
#     marks the signed-off entries skipped, and without it;
#   - scripts/signoff-decide.sh, the step that decides at the start of a job
#     whether anything is left to run.
# gh is a stub on PATH answering from a per-case statuses file. Nothing
# reaches GitHub.
#
# Usage: signoff-check_test.sh
# Exit codes: 0 all pass, 1 any failed.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail
unset SUITE_JOBS SUITE_BASE SUITE_EVENT SUITE_READY SUITE_SLICE SUITE_SLICE_COSTS
unset SUITE_SIGNOFF SUITE_SIGNOFF_SHA SUITE_SIGNOFF_BASE SUITE_SIGNOFF_TOKEN SUITE_SIGNOFF_REPO
unset GITHUB_STEP_SUMMARY GITHUB_OUTPUT GITHUB_ENV GITHUB_ACTIONS GH_TOKEN GITHUB_TOKEN

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

command -v jq >/dev/null || { echo "signoff-check_test: jq is required" >&2; exit 1; }
for f in signoff-check.sh signoff-decide.sh; do
    if [ ! -f "$SCRIPT_DIR/$f" ]; then
        echo "FAIL: $SCRIPT_DIR/$f does not exist"
        echo "signoff-check_test: 0 passed, 1 failed"
        exit 1
    fi
done

T=$(mktemp -d "${TMPDIR:-/tmp}/signoff-check-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" || exit 1

REPO=acme/widget
MAP=.claude/shirabe-extensions/verification-map.json
FIX="$T/fix"
mkdir -p "$FIX"

# gh api --paginate repos/<r>/commits/<sha>/statuses?...  $FIX/statuses.json,
#                                                         or $FIX/api.fail
# gh api --paginate repos/<r>/commits/<sha>/check-runs?... $FIX/checks.json
# Every call is one line of $FIX/gh.log.
cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
FIX="${GH_FIXTURE:?}"
echo "$*" >>"$FIX/gh.log"
if [ -f "$FIX/api.fail" ]; then
    echo "HTTP 502: Bad Gateway" >&2
    exit 1
fi
case "$*" in
    *"/statuses"*) cat "$FIX/statuses.json" ;;
    *"/check-runs"*) cat "$FIX/checks.json" 2>/dev/null || echo '{"total_count":0,"check_runs":[]}' ;;
    *) echo "stub gh: unexpected call: $*" >&2; exit 9 ;;
esac
STUB
chmod +x "$T/bin/gh"

# --- The fixture repository -------------------------------------------------
R="$T/repo"
mkdir -p "$R/scripts/lib" "$R/scripts/ci" "$R/.claude/shirabe-extensions" "$R/src" "$R/lib" "$R/docs"
cp "$SCRIPT_DIR/run-suites.sh" "$SCRIPT_DIR/signoff-check.sh" "$SCRIPT_DIR/signoff-read.sh" \
    "$SCRIPT_DIR/signoff-decide.sh" "$R/scripts/"
cp "$SCRIPT_DIR/lib/suite-run.sh" "$SCRIPT_DIR/lib/suite-slice.sh" "$SCRIPT_DIR/lib/suite-skip.sh" "$R/scripts/lib/"
g() { git -C "$R" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }

# The demo list: entries with units of each class, the drift check's entry and
# an entry no unit names. Each command leaves a mark, so a run shows which
# entries ran; `loose` also fails when a sign-off variable reached it.
cat >"$R/scripts/ci/demo.list" <<'EOF'
alpha | pr | src/** | - | touch "$MARKS/alpha"
beta | pr | lib/* | - | touch "$MARKS/beta"
gamma | pr | * | - | touch "$MARKS/gamma"
drift | pr | * | - | touch "$MARKS/drift" && echo bash scripts/check-ci-coverage.sh
loose | pr | * | - | touch "$MARKS/loose" && test -z "${SUITE_SIGNOFF_TOKEN:-}${SUITE_SIGNOFF:-}"
EOF
# Two lists for the start-of-job decision: one whose every entry has a unit,
# and one whose only other entry is the drift check.
cat >"$R/scripts/ci/clean.list" <<'EOF'
c1 | pr | * | - | true
c2 | pr | * | - | true
EOF
cat >"$R/scripts/ci/drift.list" <<'EOF'
d1 | pr | * | - | true
dcheck | pr | * | - | bash scripts/check-ci-coverage.sh
EOF
unit() {
    # unit <id> <list> <entry> <class> [<paths json>]
    jq -cn --arg id "$1" --arg l "$2" --arg e "$3" --arg c "$4" --argjson p "${5:-null}" \
        '{id: $id, run: ["scripts/run-suites.sh", "--list", $l, "--only", $e], class: $c, reason: "test"}
         + (if $p == null then {} else {paths: $p} end)'
}
{
    echo '{"schema": "shirabe-verification-map/v1", "coverage": ['
    unit u-alpha scripts/ci/demo.list alpha neutral '["src/**"]'; echo ','
    unit u-beta scripts/ci/demo.list beta linux-bound; echo ','
    unit u-gamma scripts/ci/demo.list gamma per-platform; echo ','
    unit u-drift scripts/ci/demo.list drift neutral; echo ','
    unit u-c1 scripts/ci/clean.list c1 neutral '["src/**"]'; echo ','
    unit u-c2 scripts/ci/clean.list c2 linux-bound '["src/**"]'; echo ','
    unit u-d1 scripts/ci/drift.list d1 neutral '["src/**"]'; echo ','
    unit u-dcheck scripts/ci/drift.list dcheck neutral
    echo '], "local_ci": {"repository": "acme/widget"}}'
} | jq . >"$R/$MAP"
echo base >"$R/docs/readme.txt"
g init -q -b main
g add -A
g commit -q -m base
B=$(g rev-parse HEAD)
DEF=$(g rev-parse "HEAD:$MAP")

# A commit on a side branch, never on main: a base that is not an ancestor.
g checkout -q -b side
echo side >"$R/docs/side.txt"
g add -A
g commit -q -m side
SIDE=$(g rev-parse HEAD)
g checkout -q main

# Pull request heads, each one commit on B: one changing an unrelated file
# (the head every case uses unless it says otherwise), one changing the
# check itself and one changing the map. The head is also the key of the
# statuses.
pr_head() {
    # pr_head <branch> <path>: a commit on B changing <path>; prints its id.
    g checkout -q -b "$1" "$B"
    mkdir -p "$R/$(dirname "$2")"
    echo "pr change" >>"$R/$2"
    g add -A
    g commit -q -m "pr: $2"
    g rev-parse HEAD
    g checkout -q main
}
SHA=$(pr_head pr-plain docs/pr-notes.txt)
SHA_CHECK=$(pr_head pr-check scripts/signoff-check.sh)
SHA_MAP=$(pr_head pr-map "$MAP")

# reset_main: main back at B, the work tree clean.
reset_main() {
    g checkout -q -f main
    g reset -q --hard "$B"
    g clean -q -fdx
}
# commit_touching <path>...: one commit on main that changes each path.
commit_touching() {
    local p
    for p in "$@"; do
        mkdir -p "$R/$(dirname "$p")"
        echo "$RANDOM" >>"$R/$p"
    done
    g add -A
    g commit -q -m "touch $*"
}

# statuses <status json>...: the commit's statuses for this case.
new_statuses() { rm -f "$FIX"/*; echo '[]' >"$FIX/statuses.json"; }
add_status() {
    # add_status <context> <state> <type> <description> [<created_at>]
    jq --arg c "$1" --arg s "$2" --arg t "$3" --arg d "$4" --arg at "${5:-2026-01-01T00:00:00Z}" \
        '. + [{context: $c, state: $s, creator: {login: "maint", type: $t}, created_at: $at,
               updated_at: $at, description: $d}]' "$FIX/statuses.json" >"$FIX/s.tmp" \
        && mv "$FIX/s.tmp" "$FIX/statuses.json"
}
good() { add_status "$1" success User "def=$DEF base=$B" "${2:-2026-01-01T00:00:00Z}"; }

# check [--platform p] <entry>...: the check, from the repository root, with
# merged-with base M (main's head); output in $OUT, status in $RC.
check() {
    local plat=linux
    if [ "$1" = "--platform" ]; then plat=$2; shift 2; fi
    local m
    m=$(g rev-parse main)
    OUT=$(cd "$R" && env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" GH_TOKEN=test-token \
        bash scripts/signoff-check.sh --repo "$REPO" --sha "$SHA" --base "$m" \
        --list scripts/ci/demo.list --platform "$plat" -- "$@" 2>"$T/stderr")
    RC=$?
}
decision() { grep -m1 "^signoff: [a-z]* $1:" <<<"$OUT"; }
is_skip() { case "$(decision "$1")" in "signoff: skip $1: signed off locally ("*")") return 0 ;; esac; return 1; }
is_run() { case "$(decision "$1")" in "signoff: run $1: "*) return 0 ;; esac; return 1; }

expect_skip() {
    # expect_skip <entry> <what>
    if [ "$RC" = 0 ] && is_skip "$1"; then pass "$2"; else fail "$2: rc=$RC out=[$OUT] err=[$(cat "$T/stderr")]"; fi
}
expect_run() {
    # expect_run <entry> <what> [<reason fragment>]
    local d
    d=$(decision "$1")
    if is_run "$1" && { [ -z "${3:-}" ] || case "$d" in *"$3"*) true ;; *) false ;; esac; }; then
        pass "$2"
    else
        fail "$2: rc=$RC out=[$OUT] err=[$(cat "$T/stderr")]"
    fi
}

# --- The status itself ---------------------------------------------------------
reset_main
new_statuses
good local-ci/u-alpha@linux
check alpha
expect_skip alpha "a valid sign-off skips its entry"
case "$(decision alpha)" in
    *"(local-ci/u-alpha@linux)") pass "the skip line names the context" ;;
    *) fail "skip line: $(decision alpha)" ;;
esac

new_statuses
add_status local-ci/u-alpha@linux success Bot "def=$DEF base=$B"
check alpha
expect_run alpha "a sign-off a Bot posted is not accepted" "Bot"
new_statuses
add_status local-ci/u-alpha@linux success App "def=$DEF base=$B"
check alpha
expect_run alpha "a sign-off an App posted is not accepted"

new_statuses
good local-ci/u-alpha@linux 2026-01-01T00:00:00Z
add_status local-ci/u-alpha@linux failure User "def=$DEF base=$B" 2026-01-02T00:00:00Z
check alpha
expect_run alpha "an older success under a newer failure does not count" "failure"
new_statuses
good local-ci/u-alpha@linux 2026-01-01T00:00:00Z
add_status local-ci/u-alpha@linux pending User "def=$DEF base=$B" 2026-01-02T00:00:00Z
check alpha
expect_run alpha "a newer pending status does not count" "pending"

new_statuses
check alpha
expect_run alpha "no status: the entry runs" "no sign-off"

# A check run of the same name, newer than the status, is the newest result.
new_statuses
good local-ci/u-alpha@linux 2026-01-01T00:00:00Z
echo '{"total_count":1,"check_runs":[{"name":"local-ci/u-alpha@linux","status":"completed","conclusion":"success","started_at":"2026-01-02T00:00:00Z","completed_at":"2026-01-02T00:00:00Z","app":{"slug":"github-actions"}}]}' >"$FIX/checks.json"
check alpha
expect_run alpha "a newer check run of the context's name replaces the status"

# --- The platform ----------------------------------------------------------------
new_statuses
good local-ci/u-alpha@macos
check alpha
expect_skip alpha "a neutral unit accepts a macOS sign-off"
new_statuses
add_status local-ci/u-alpha@linux failure User "def=$DEF base=$B"
good local-ci/u-alpha@macos
check alpha
expect_skip alpha "a neutral unit accepts either context when the other is not valid"

new_statuses
good local-ci/u-beta@macos
check beta
expect_run beta "a linux-bound unit refuses a macOS sign-off"
new_statuses
good local-ci/u-beta@linux
check beta
expect_skip beta "a linux-bound unit accepts a Linux sign-off"

new_statuses
good local-ci/u-gamma@macos
check gamma
expect_run gamma "a per-platform unit's Linux leg refuses a macOS sign-off"
new_statuses
good local-ci/u-gamma@linux
check gamma
expect_skip gamma "a per-platform unit's Linux leg accepts a Linux sign-off"
new_statuses
good local-ci/u-gamma@linux
check --platform macos gamma
expect_run gamma "a per-platform unit's macOS leg refuses a Linux sign-off"
new_statuses
good local-ci/u-gamma@macos
check --platform macos gamma
expect_skip gamma "a per-platform unit's macOS leg accepts a macOS sign-off"

# --- The description and the map blob -----------------------------------------
for desc in "def=$DEF" "def=$DEF base=$B extra" "base=$B def=$DEF" "def=XYZ base=$B" "def=$DEF  base=$B" "signed off"; do
    new_statuses
    add_status local-ci/u-alpha@linux success User "$desc"
    check alpha
    expect_run alpha "a description '$desc' is refused" "description"
done

new_statuses
add_status local-ci/u-alpha@linux success User "def=$(g rev-parse HEAD:docs/readme.txt) base=$B"
check alpha
expect_run alpha "a def that is not the map's blob at base is refused" "def"

# --- The base ----------------------------------------------------------------------
new_statuses
add_status local-ci/u-alpha@linux success User "def=$DEF base=$SIDE"
check alpha
expect_run alpha "a base that is not an ancestor of the merged-with commit is refused" "ancestor"

new_statuses
add_status local-ci/u-alpha@linux success User "def=$DEF base=abcdefabcdefabcdefabcdefabcdefabcdefabcd"
check alpha
expect_run alpha "a base this clone can't get is refused" "base"

# --- What changed between the base and the merged-with commit -----------------
reset_main
commit_touching src/feature.c
new_statuses
good local-ci/u-alpha@linux
check alpha
expect_run alpha "a commit since the base touching the unit's paths refuses" "src/feature.c"

reset_main
commit_touching docs/notes.txt
new_statuses
good local-ci/u-alpha@linux
check alpha
expect_skip alpha "a commit since the base touching other paths does not"

reset_main
commit_touching src/feature.c
commit_touching docs/revert.txt
new_statuses
good local-ci/u-alpha@linux
check alpha
expect_run alpha "an older commit in the range counts, not only the newest"

reset_main
commit_touching lib/deep/x.sh
new_statuses
good local-ci/u-beta@linux
check beta
expect_run beta "without unit paths, the entry's paths decide, with * crossing /" "lib/deep/x.sh"

reset_main
commit_touching docs/anything.txt
new_statuses
good local-ci/u-gamma@linux
check gamma
expect_run gamma "an entry whose paths are * is refused on any change"

reset_main
commit_touching "$MAP"
new_statuses
good local-ci/u-alpha@linux
check alpha
expect_run alpha "a change to the verification map since the base refuses" "verification-map.json"

reset_main
commit_touching scripts/ci/demo.list
new_statuses
good local-ci/u-alpha@linux
check alpha
expect_run alpha "a change to the list since the base refuses" "demo.list"

reset_main
commit_touching scripts/run-suites.sh
new_statuses
good local-ci/u-alpha@linux
check alpha
expect_run alpha "a change to the suite runner since the base refuses" "run-suites.sh"

reset_main
commit_touching .github/workflows/ci.yml
new_statuses
good local-ci/u-alpha@linux
check alpha
expect_run alpha "a change to a workflow since the base refuses" ".github/workflows/ci.yml"

# A merge on main brings a change the side branch made.
reset_main
g checkout -q -b feature "$B"
commit_touching src/merged.c
g checkout -q main
commit_touching docs/main.txt
g merge -q --no-ff -m merge feature
new_statuses
good local-ci/u-alpha@linux
check alpha
expect_run alpha "a change a merge brought onto main refuses" "src/merged.c"
g branch -q -D feature

# The tree's unit differs from the signed map's.
reset_main
new_statuses
good local-ci/u-beta@linux
jq '(.coverage[] | select(.id == "u-beta") | .class) = "neutral"' "$R/$MAP" >"$T/map.tmp"
cp "$T/map.tmp" "$R/$MAP"
check beta
expect_run beta "a unit the tested tree defines otherwise than the signed map is refused" "definition"
reset_main

# --- Never skipped -------------------------------------------------------------------
new_statuses
good local-ci/u-drift@linux
check drift
expect_run drift "the drift check's entry is never skipped" "drift check"
new_statuses
check loose
expect_run loose "an entry no unit names is never skipped" "no unit"

# --- A pull request that changes what decides or performs the skip -------------
reset_main
new_statuses
good local-ci/u-alpha@linux
good local-ci/u-beta@linux
PLAIN=$SHA
SHA=$SHA_CHECK
check alpha beta
if is_run alpha && is_run beta && grep -q 'pull request changes scripts/signoff-check.sh' <<<"$OUT"; then
    pass "a pull request touching signoff-check.sh skips nothing, naming the file"
else
    fail "pr touches the check: rc=$RC out=[$OUT]"
fi
SHA=$SHA_MAP
check alpha beta
if is_run alpha && is_run beta && grep -q "pull request changes $MAP" <<<"$OUT"; then
    pass "a pull request touching the verification map skips nothing, naming the file"
else
    fail "pr touches the map: rc=$RC out=[$OUT]"
fi
SHA=$PLAIN
check alpha beta
if [ "$RC" = 0 ] && is_skip alpha && is_skip beta; then
    pass "a pull request touching an unrelated file still skips"
else
    fail "pr touches other: rc=$RC out=[$OUT]"
fi
SHA=abcdef0123456789abcdef0123456789abcdef01
check alpha
if [ "$RC" != 0 ] && is_run alpha && grep -q "pull request's changed paths" <<<"$OUT"; then
    pass "a head commit the clone doesn't have skips nothing"
else
    fail "pr head missing: rc=$RC out=[$OUT]"
fi
SHA=$PLAIN

# --- Failures ------------------------------------------------------------------------
new_statuses
good local-ci/u-alpha@linux
touch "$FIX/api.fail"
check alpha beta
if [ "$RC" != 0 ] && is_run alpha && is_run beta; then
    pass "an API error leaves every entry to run"
else
    fail "API error: rc=$RC out=[$OUT]"
fi
rm -f "$FIX/api.fail"
: >"$FIX/gh.log"
m=$(g rev-parse main)
OUT=$(cd "$R" && env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" \
    bash scripts/signoff-check.sh --repo "$REPO" --sha "$SHA" --base "$m" \
    --list scripts/ci/demo.list --platform linux -- alpha 2>"$T/stderr")
RC=$?
if [ "$RC" != 0 ] && is_run alpha && [ ! -s "$FIX/gh.log" ]; then
    pass "no token: nothing is read and every entry runs"
else
    fail "no token: rc=$RC out=[$OUT]"
fi
OUT=$(cd "$R" && env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" GH_TOKEN=t \
    bash scripts/signoff-check.sh --repo "$REPO" --sha "$SHA" --base not-a-commit \
    --list scripts/ci/demo.list --platform linux -- alpha 2>"$T/stderr")
RC=$?
if [ "$RC" != 0 ] && is_run alpha; then
    pass "a merged-with base that isn't a commit id leaves every entry to run"
else
    fail "bad base: rc=$RC out=[$OUT]"
fi

# --- run-suites.sh with and without SUITE_SIGNOFF ------------------------------
MARKS="$T/marks"
mkdir -p "$MARKS"
run_list() {
    rm -f "$MARKS"/*
    (cd "$R" && env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" MARKS="$MARKS" "$@" \
        bash scripts/run-suites.sh --list scripts/ci/demo.list) >"$T/out" 2>&1
    RC=$?
}
marks() { (cd "$MARKS" && ls | LC_ALL=C sort | tr '\n' ' '); }
result() {
    awk -F'|' -v n="$1" '/^\| / { gsub(/^ +| +$/, "", $2); gsub(/^ +| +$/, "", $3); if ($2 == n) print $3 }' "$T/out"
}
reset_main
new_statuses
good local-ci/u-alpha@linux
good local-ci/u-beta@linux
good local-ci/u-drift@linux
M=$(g rev-parse main)
run_list SUITE_SIGNOFF=1 SUITE_SIGNOFF_SHA="$SHA" SUITE_SIGNOFF_BASE="$M" SUITE_SIGNOFF_TOKEN=t \
    SUITE_SIGNOFF_REPO="$REPO"
if [ "$RC" = 0 ] && [ "$(marks)" = "drift gamma loose " ] && [ "$(result alpha)" = skipped ] \
    && [ "$(result beta)" = skipped ] && [ "$(result drift)" = passed ] && [ "$(result loose)" = passed ] \
    && grep -q '^run-suites: skipped alpha (signed off locally (local-ci/u-alpha@linux))$' "$T/out"; then
    pass "SUITE_SIGNOFF=1 skips the signed-off entries, says why, and runs the rest without the sign-off variables"
else
    fail "SUITE_SIGNOFF=1: rc=$RC marks=[$(marks)] out=[$(cat "$T/out")]"
fi
if [ "$(grep -c '/statuses' "$FIX/gh.log")" = 1 ]; then
    pass "one read of the statuses serves every entry"
else
    fail "reads: $(cat "$FIX/gh.log")"
fi

: >"$FIX/gh.log"
run_list
if [ "$RC" = 0 ] && [ "$(marks)" = "alpha beta drift gamma loose " ] && [ ! -s "$FIX/gh.log" ] \
    && ! grep -q 'signed off' "$T/out"; then
    pass "SUITE_SIGNOFF unset runs everything and reads nothing"
else
    fail "unset: rc=$RC marks=[$(marks)]"
fi
: >"$FIX/gh.log"
run_list SUITE_SIGNOFF=0 SUITE_SIGNOFF_SHA="$SHA" SUITE_SIGNOFF_BASE="$M" SUITE_SIGNOFF_TOKEN=t \
    SUITE_SIGNOFF_REPO="$REPO"
if [ "$(marks)" = "alpha beta drift gamma loose " ] && [ ! -s "$FIX/gh.log" ]; then
    pass "SUITE_SIGNOFF=0 runs everything and reads nothing"
else
    fail "SUITE_SIGNOFF=0: marks=[$(marks)]"
fi

run_list SUITE_SIGNOFF=1 SUITE_SIGNOFF_SHA="$SHA" SUITE_SIGNOFF_BASE="$M" SUITE_SIGNOFF_REPO="$REPO"
if [ "$(marks)" = "alpha beta drift gamma loose " ] && grep -q 'run-suites: sign-off: nothing is skipped: SUITE_SIGNOFF_TOKEN is not set' "$T/out"; then
    pass "SUITE_SIGNOFF=1 with no token runs everything and says why"
else
    fail "no token: marks=[$(marks)] out=[$(cat "$T/out")]"
fi
run_list SUITE_SIGNOFF=1 SUITE_SIGNOFF_SHA="$SHA" SUITE_SIGNOFF_TOKEN=t SUITE_SIGNOFF_REPO="$REPO"
if [ "$(marks)" = "alpha beta drift gamma loose " ] && grep -q 'nothing is skipped: SUITE_SIGNOFF_BASE is not set' "$T/out"; then
    pass "SUITE_SIGNOFF=1 with no base runs everything"
else
    fail "no base: marks=[$(marks)]"
fi

touch "$FIX/api.fail"
run_list SUITE_SIGNOFF=1 SUITE_SIGNOFF_SHA="$SHA" SUITE_SIGNOFF_BASE="$M" SUITE_SIGNOFF_TOKEN=t \
    SUITE_SIGNOFF_REPO="$REPO"
if [ "$RC" = 0 ] && [ "$(marks)" = "alpha beta drift gamma loose " ]; then
    pass "SUITE_SIGNOFF=1 with an API error runs everything"
else
    fail "api error run: rc=$RC marks=[$(marks)] out=[$(cat "$T/out")]"
fi
rm -f "$FIX/api.fail"

# --- signoff-decide.sh at the start of a job ----------------------------------
# The hosted checkout: a merge commit whose first parent is main's head.
reset_main
g checkout -q -b pr "$B"
commit_touching src/pr-change.c
PRHEAD=$(g rev-parse HEAD)
g checkout -q main
commit_touching docs/later.txt
M=$(g rev-parse main)
g checkout -q --detach main
g merge -q --no-ff -m "merge pr" pr

decide() {
    # decide <list> [VAR=value]...: the step, with GITHUB_OUTPUT and GITHUB_ENV
    local list=$1
    shift
    : >"$T/gh_output"
    : >"$T/gh_env"
    OUT=$(cd "$R" && env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" GITHUB_OUTPUT="$T/gh_output" \
        GITHUB_ENV="$T/gh_env" SUITE_EVENT=pr SUITE_READY=1 SUITE_SIGNOFF_SHA="$PRHEAD" \
        SUITE_SIGNOFF_REPO="$REPO" "$@" bash scripts/signoff-decide.sh "$list" 2>&1)
    RC=$?
}
output() { awk -F= -v k="$1" '$1 == k { sub(/^[^=]*=/, ""); print }' "$T/gh_output"; }

new_statuses
good local-ci/u-c1@linux
good local-ci/u-c2@linux
decide scripts/ci/clean.list SUITE_SIGNOFF_TOKEN=t
if [ "$RC" = 0 ] && [ "$(output all_signed_off)" = true ] && [ "$(output skip)" = "c1 c2" ] \
    && grep -qx "SUITE_SIGNOFF_BASE=$M" "$T/gh_env" \
    && grep -q 'every entry this job would run is signed off locally' <<<"$OUT"; then
    pass "every entry signed off: the job is told to skip its setup and suites"
else
    fail "decide all: rc=$RC out=[$OUT] output=[$(cat "$T/gh_output")] env=[$(cat "$T/gh_env")]"
fi

new_statuses
good local-ci/u-c1@linux
decide scripts/ci/clean.list SUITE_SIGNOFF_TOKEN=t
if [ "$RC" = 0 ] && [ "$(output all_signed_off)" = false ] && [ "$(output skip)" = "c1" ]; then
    pass "one entry not signed off: the job runs"
else
    fail "decide one: rc=$RC out=[$OUT] output=[$(cat "$T/gh_output")]"
fi

new_statuses
good local-ci/u-c1@linux
good local-ci/u-c2@linux
touch "$FIX/api.fail"
decide scripts/ci/clean.list SUITE_SIGNOFF_TOKEN=t
if [ "$RC" = 0 ] && [ "$(output all_signed_off)" = false ] && [ "$(output only_drift_check)" = false ]; then
    pass "an API error: the job runs"
else
    fail "decide api: rc=$RC out=[$OUT] output=[$(cat "$T/gh_output")]"
fi
rm -f "$FIX/api.fail"

new_statuses
good local-ci/u-c1@linux
good local-ci/u-c2@linux
decide scripts/ci/clean.list
if [ "$(output all_signed_off)" = false ]; then
    pass "no token: the job runs"
else
    fail "decide no token: output=[$(cat "$T/gh_output")]"
fi

new_statuses
good local-ci/u-d1@linux
good local-ci/u-dcheck@linux
decide scripts/ci/drift.list SUITE_SIGNOFF_TOKEN=t
if [ "$(output all_signed_off)" = false ] && [ "$(output only_drift_check)" = true ] && [ "$(output skip)" = "d1" ]; then
    pass "every entry but the drift check signed off: only the drift check is left"
else
    fail "decide drift: out=[$OUT] output=[$(cat "$T/gh_output")]"
fi

new_statuses
good local-ci/u-alpha@linux
decide scripts/ci/demo.list SUITE_SIGNOFF_TOKEN=t
if [ "$(output all_signed_off)" = false ] && [ "$(output only_drift_check)" = false ]; then
    pass "entries no unit names keep the job running"
else
    fail "decide demo: output=[$(cat "$T/gh_output")]"
fi

echo
echo "signoff-check_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
