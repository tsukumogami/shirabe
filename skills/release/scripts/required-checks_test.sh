#!/usr/bin/env bash
# required-checks_test.sh -- does the release gate pass a commit only when
# every required check's newest result on exactly that commit is a check run
# that concluded success, and refuse it, naming each check, otherwise?
#
# The gate reads through scripts/signoff-read.sh, the real one, behind a gh
# stub on PATH. The stub answers per commit: each case writes the statuses and
# check runs of a sha as files named after it, so a result recorded on another
# commit is simply absent from the commit asked about. Nothing reaches GitHub.
#
# The last cases read the repository's own files: the release workflow's gate
# step and shirabe's caller, whose floor names must match the macOS floor's
# jobs. The floor-name case needs mikefarah yq v4 and python3, as
# scripts/check-macos-floor-setup.sh does, and is skipped without them.
#
# Usage: required-checks_test.sh
# Exit codes: 0 all pass, 1 any failed.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../../.." && pwd)
GATE="$SCRIPT_DIR/required-checks.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

command -v jq >/dev/null || { echo "required-checks_test: jq is required" >&2; exit 1; }
if [ ! -f "$GATE" ]; then
    echo "FAIL: the gate $GATE does not exist"
    echo "required-checks_test: 0 passed, 1 failed"
    exit 1
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/required-checks-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" || exit 1

SHA=1111111111111111111111111111111111111111
OTHER=2222222222222222222222222222222222222222
REPO=acme/widget

# gh api --paginate repos/<r>/commits/<sha>/statuses?per_page=100
#     prints $FIX/<sha>.statuses.json, or [] when the case wrote none, or
#     fails when $FIX/fail exists
# gh api --paginate repos/<r>/commits/<sha>/check-runs?per_page=100
#     prints $FIX/<sha>.checks.json, or an empty page
# Every call is one line of $FIX/gh.log.
cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
FIX="${GH_FIXTURE:?}"
echo "$*" >>"$FIX/gh.log"
if [ -f "$FIX/fail" ]; then
    echo "HTTP 502: Bad Gateway" >&2
    exit 1
fi
path=""
for a in "$@"; do
    case "$a" in repos/*) path=$a ;; esac
done
sha=$(printf '%s\n' "$path" | sed -n 's|^repos/[^/]*/[^/]*/commits/\([0-9a-f]*\)/.*|\1|p')
case "$path" in
    */statuses*)
        if [ -f "$FIX/$sha.statuses.json" ]; then cat "$FIX/$sha.statuses.json"; else echo '[]'; fi ;;
    */check-runs*)
        if [ -f "$FIX/$sha.checks.json" ]; then
            jq -c '{total_count: length, check_runs: .}' "$FIX/$sha.checks.json"
        else
            echo '{"total_count":0,"check_runs":[]}'
        fi ;;
    *) echo "stub gh: unexpected call: $*" >&2; exit 9 ;;
esac
exit 0
STUB
chmod +x "$T/bin/gh"

new_case() {
    FIX="$T/case-$1"
    rm -rf "$FIX"
    mkdir -p "$FIX"
    : >"$FIX/gh.log"
}

# check <sha> <name> <status> <conclusion> <started_at> <completed_at>:
# appends one check run to the commit's list.
check() {
    local f="$FIX/$1.checks.json"
    [ -f "$f" ] || echo '[]' >"$f"
    jq -c --arg n "$2" --arg s "$3" --arg c "$4" --arg st "$5" --arg ct "$6" \
        '. + [{name: $n, status: $s, conclusion: (if $c == "" then null else $c end),
               started_at: $st, completed_at: (if $ct == "" then null else $ct end),
               app: {slug: "github-actions"}}]' "$f" >"$f.new" && mv "$f.new" "$f"
}

# status <sha> <context> <state> <created_at>: prepends one commit status, as
# GitHub lists the newest first.
status() {
    local f="$FIX/$1.statuses.json"
    [ -f "$f" ] || echo '[]' >"$f"
    jq -c --arg c "$2" --arg s "$3" --arg at "$4" \
        '[{context: $c, state: $s, creator: {login: "someone", type: "User"},
           created_at: $at, updated_at: $at, description: "posted"}] + .' "$f" >"$f.new" && mv "$f.new" "$f"
}

# run_gate <sha> <names, one per line>
run_gate() {
    OUT=$(printf '%s\n' "$2" | env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" GH_TOKEN=test-token \
        bash "$GATE" "$REPO" "$1" 2>"$FIX/stderr")
    RC=$?
}

has_line() { printf '%s\n' "$OUT" | grep -qxF -- "$1"; }

# -- pass -------------------------------------------------------------------------

new_case pass
check "$SHA" build completed success 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
check "$SHA" "macOS floor: plan" completed success 2026-01-01T10:00:00Z 2026-01-01T10:30:00Z
check "$SHA" unrelated completed failure 2026-01-01T10:00:00Z 2026-01-01T10:01:00Z
run_gate "$SHA" "build
macOS floor: plan"
if [ "$RC" -eq 0 ] && has_line "pass: build" && has_line "pass: macOS floor: plan"; then
    pass "every required check green on the commit passes, and a failed check nobody requires is not read"
else
    fail "all green: rc=$RC out=[$OUT] err=[$(cat "$FIX/stderr")]"
fi
if ! grep -q -E 'dispatch|rerun|POST' "$FIX/gh.log" && grep -q "commits/$SHA/check-runs" "$FIX/gh.log"; then
    pass "the gate only reads the commit's results: no dispatch, no re-run, no write"
else
    fail "the gate made a call other than the reads: $(cat "$FIX/gh.log")"
fi

# Names are trimmed and blank lines skipped, as a YAML block scalar leaves them.
new_case trim
check "$SHA" build completed success 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
run_gate "$SHA" "
   build

"
if [ "$RC" -eq 0 ] && has_line "pass: build"; then
    pass "surrounding spaces and blank lines in the list are ignored"
else
    fail "trim: rc=$RC out=[$OUT]"
fi

# -- missing ----------------------------------------------------------------------

new_case missing
check "$SHA" build completed success 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
run_gate "$SHA" "build
static-checks"
if [ "$RC" -eq 1 ] && has_line "pass: build" && printf '%s\n' "$OUT" | grep -q '^missing: static-checks'; then
    pass "a required check with no result on the commit refuses the release and is named"
else
    fail "missing: rc=$RC out=[$OUT]"
fi

# -- pending ----------------------------------------------------------------------

new_case pending
check "$SHA" build in_progress "" 2026-01-01T10:00:00Z ""
check "$SHA" lint queued "" 2026-01-01T10:00:00Z ""
run_gate "$SHA" "build
lint"
if [ "$RC" -eq 1 ] && has_line "pending: build (in_progress)" && has_line "pending: lint (queued)"; then
    pass "a required check still queued or running refuses the release and is named"
else
    fail "pending: rc=$RC out=[$OUT]"
fi

# A re-run in progress replaces the green run before it: the gate never waits
# on it and never reads the older green.
new_case rerun-pending
check "$SHA" build completed success 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
check "$SHA" build in_progress "" 2026-01-01T11:00:00Z ""
run_gate "$SHA" "build"
if [ "$RC" -eq 1 ] && has_line "pending: build (in_progress)"; then
    pass "a re-run still running hides the older green run, and refuses"
else
    fail "rerun pending: rc=$RC out=[$OUT]"
fi

# -- failed -----------------------------------------------------------------------

for concl in failure cancelled skipped timed_out neutral action_required; do
    new_case "failed-$concl"
    check "$SHA" build completed "$concl" 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
    run_gate "$SHA" "build"
    if [ "$RC" -eq 1 ] && has_line "failed: build ($concl)"; then
        pass "a required check that concluded $concl refuses the release and is named"
    else
        fail "failed $concl: rc=$RC out=[$OUT]"
    fi
done

# An older green run never hides a newer red one: a scheduled run on the same
# commit that failed after the push run passed.
new_case newer-red
check "$SHA" build completed success 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
check "$SHA" build completed failure 2026-01-02T06:00:00Z 2026-01-02T06:10:00Z
run_gate "$SHA" "build"
if [ "$RC" -eq 1 ] && has_line "failed: build (failure)"; then
    pass "a newer failed run of a required check refuses even beside an older green one"
else
    fail "newer red: rc=$RC out=[$OUT]"
fi

# And the other way round: a newer green run is the result.
new_case newer-green
check "$SHA" build completed failure 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
check "$SHA" build completed success 2026-01-02T06:00:00Z 2026-01-02T06:10:00Z
run_gate "$SHA" "build"
if [ "$RC" -eq 0 ] && has_line "pass: build"; then
    pass "a newer green run of a required check replaces an older failed one"
else
    fail "newer green: rc=$RC out=[$OUT]"
fi

# -- a different commit -----------------------------------------------------------

# Green results on another commit (main's next commit, or the commit a floor
# dispatched with ref recorded on) never count for this one.
new_case other-sha
check "$OTHER" build completed success 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
check "$OTHER" "macOS floor: plan" completed success 2026-01-01T10:00:00Z 2026-01-01T10:30:00Z
run_gate "$SHA" "build
macOS floor: plan"
if [ "$RC" -eq 1 ] && printf '%s\n' "$OUT" | grep -q '^missing: build' \
        && printf '%s\n' "$OUT" | grep -q '^missing: macOS floor: plan'; then
    pass "green results recorded on another commit don't count for the release commit"
else
    fail "other sha: rc=$RC out=[$OUT]"
fi
if ! grep -q "$OTHER" "$FIX/gh.log"; then
    pass "the gate reads the release commit by its sha and nothing else"
else
    fail "the gate read another commit: $(cat "$FIX/gh.log")"
fi

# -- a commit status under a required name ----------------------------------------

new_case status-newest
check "$SHA" build completed success 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
status "$SHA" build failure 2026-01-01T11:00:00Z
run_gate "$SHA" "build"
if [ "$RC" -eq 1 ] && printf '%s\n' "$OUT" | grep -q '^failed: build (commit status failure'; then
    pass "a newer failed commit status under a required name refuses"
else
    fail "status newest failure: rc=$RC out=[$OUT]"
fi

new_case status-only
status "$SHA" build success 2026-01-01T11:00:00Z
run_gate "$SHA" "build"
if [ "$RC" -eq 1 ] && printf '%s\n' "$OUT" | grep -q '^failed: build (commit status success'; then
    pass "a green commit status can't stand in for a required check run"
else
    fail "status only: rc=$RC out=[$OUT]"
fi

# -- the read fails ---------------------------------------------------------------

new_case read-fails
check "$SHA" build completed success 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
: >"$FIX/fail"
run_gate "$SHA" "build"
if [ "$RC" -eq 3 ] && ! printf '%s\n' "$OUT" | grep -q '^pass:'; then
    pass "a read that fails exits 3 and passes nothing"
else
    fail "read fails: rc=$RC out=[$OUT]"
fi

# -- usage ------------------------------------------------------------------------

new_case usage
run_gate "abc" "build"
rc_short=$RC
run_gate "$SHA" "

"
rc_empty=$RC
OUT=$(env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" bash "$GATE" "not-a-repo" "$SHA" </dev/null 2>/dev/null)
rc_repo=$?
if [ "$rc_short" -eq 2 ] && [ "$rc_empty" -eq 2 ] && [ "$rc_repo" -eq 2 ] && [ ! -s "$FIX/gh.log" ]; then
    pass "a short sha, an empty list or a bad repository name is usage (exit 2), with no read"
else
    fail "usage: short=$rc_short empty=$rc_empty repo=$rc_repo log=[$(cat "$FIX/gh.log")]"
fi

# -- the repository's own files ---------------------------------------------------

RELEASE_YML="$REPO_ROOT/.github/workflows/release.yml"
PREPARE_YML="$REPO_ROOT/.github/workflows/prepare-release.yml"

if grep -q 'skills/release/scripts/required-checks.sh' "$RELEASE_YML" \
        && grep -q 'scripts/signoff-read.sh' "$RELEASE_YML" \
        && grep -q 'required-checks:' "$RELEASE_YML"; then
    pass "release.yml takes required-checks and runs this gate through the shared reader"
else
    fail "release.yml does not wire the gate: no required-checks input or no fetch of the two scripts"
fi

# The gate step sits after the release commit is resolved and before the first
# step that stamps, commits, tags or pushes.
steps=$(grep -n -E '^      - name: ' "$RELEASE_YML" | sed 's/^\([0-9]*\):      - name: /\1 /')
gate_at=$(printf '%s\n' "$steps" | awk '/^[0-9]+ Check required checks on the release commit$/ {print $1}')
resolve_at=$(printf '%s\n' "$steps" | awk '/^[0-9]+ Resolve release commit$/ {print $1}')
stamp_at=$(printf '%s\n' "$steps" | awk '/^[0-9]+ Stamp release version$/ {print $1}')
if [ -n "$gate_at" ] && [ -n "$resolve_at" ] && [ -n "$stamp_at" ] \
        && [ "$resolve_at" -lt "$gate_at" ] && [ "$gate_at" -lt "$stamp_at" ]; then
    pass "release.yml's gate runs after the release commit resolves and before the version stamp"
else
    fail "release.yml's gate step is missing or out of place: resolve=$resolve_at gate=$gate_at stamp=$stamp_at"
fi

# shirabe's caller lists the floor's jobs: one "macOS floor: <suite>" per suite
# with a job of its own, and "macOS floor (folded)" when any suite is folded.
if command -v yq >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 \
        && yq --version 2>/dev/null | grep -q 'mikefarah'; then
    suites=$(bash "$REPO_ROOT/scripts/check-macos-floor-setup.sh" --suites 2>/dev/null | jq -r '.[]' 2>/dev/null)
    folded=$(yq -r '.env.FLOOR_FOLDED_SUITES' "$REPO_ROOT/.github/workflows/macos-floor.yml" 2>/dev/null)
    want=""
    any_folded=""
    for s in $suites; do
        case " $folded " in
            *" $s "*) any_folded=1 ;;
            *) want="$want
macOS floor: $s" ;;
        esac
    done
    [ -z "$any_folded" ] || want="$want
macOS floor (folded)"
    want=$(printf '%s\n' "$want" | sed '/^$/d' | LC_ALL=C sort)
    have=$(yq -r '.jobs.release.with["required-checks"]' "$PREPARE_YML" 2>/dev/null \
        | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep '^macOS floor' | LC_ALL=C sort)
    if [ -n "$suites" ] && [ "$want" = "$have" ]; then
        pass "prepare-release.yml lists exactly the macOS floor's jobs as required checks"
    else
        fail "prepare-release.yml's floor names differ from the floor's jobs:
want:
$want
have:
$have"
    fi
else
    echo "SKIP: the floor-name check needs mikefarah yq v4 and python3"
fi

echo
echo "required-checks_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
