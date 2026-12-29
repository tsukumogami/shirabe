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
# step and shirabe's caller, prepare-release.yml, every one of whose lines
# must name its workflow and a job of that workflow, which must have a
# workflow_dispatch trigger, with the macOS floor's jobs listed exactly. A
# renamed job, a floor suite folded away, a lost dispatch trigger or a job
# listed under the wrong file would refuse every release, so these cases fail
# on that change, and four of them show it on copies of the workflows or the
# list. The koto release check has cases of its own, since dropping its line
# would refuse no release: it would let one out unread. All of them need
# mikefarah yq v4 and python3, as scripts/check-macos-floor-setup.sh does, and
# are skipped without them unless REQUIRED_CHECKS_REQUIRE_YQ is set, as the
# static-checks entry sets it.
#
# Usage: required-checks_test.sh
# Exit codes: 0 all pass, 1 any failed.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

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
ktg_on_exit 'rm -rf "$T"'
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

has_line() { grep -qxF -- "$1" <<<"$OUT"; }
out_has() { grep -q -- "$1" <<<"$OUT"; }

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
if [ "$RC" -eq 1 ] && has_line "pass: build" && out_has '^missing: static-checks'; then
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
if [ "$RC" -eq 1 ] && out_has '^missing: build' \
        && out_has '^missing: macOS floor: plan'; then
    pass "green results recorded on another commit don't count for the release commit"
else
    fail "other sha: rc=$RC out=[$OUT]"
fi
if ! grep -q "$OTHER" "$FIX/gh.log"; then
    pass "the gate reads the release commit by its sha and nothing else"
else
    fail "the gate read another commit: $(cat "$FIX/gh.log")"
fi

# -- the slices of one suite ------------------------------------------------------

# Four slice names, with a slash and parentheses, are four checks to the gate
# and to scripts/signoff-read.sh behind it: all four green pass, and one slice
# that failed, was cancelled (at the time limit too), was skipped, never got a
# runner or isn't on the commit at all refuses the release, by its name.
SLICES="macOS floor: coordinate (1/4)
macOS floor: coordinate (2/4)
macOS floor: coordinate (3/4)
macOS floor: coordinate (4/4)"
# slices <conclusion of slice 3, or absent>: the commit's four slice checks.
slices() {
    local i c
    for i in 1 2 3 4; do
        c=success
        [ "$i" = 3 ] && c=$1
        [ "$c" = absent ] || check "$SHA" "macOS floor: coordinate ($i/4)" completed "$c" \
            2026-01-01T10:00:00Z 2026-01-01T10:25:00Z
    done
}
new_case slices-green
slices success
run_gate "$SHA" "$SLICES"
if [ "$RC" -eq 0 ] && [ "$(grep -c '^pass: macOS floor: coordinate ([1-4]/4)$' <<<"$OUT")" -eq 4 ]; then
    pass "four green slices pass, each read under its own whole name"
else
    fail "slices green: rc=$RC out=[$OUT] err=[$(cat "$FIX/stderr")]"
fi
for concl in failure cancelled skipped; do
    new_case "slices-$concl"
    slices "$concl"
    run_gate "$SHA" "$SLICES"
    if [ "$RC" -eq 1 ] && has_line "failed: macOS floor: coordinate (3/4) ($concl)" \
            && [ "$(grep -c '^pass:' <<<"$OUT")" -eq 3 ]; then
        pass "one slice that ended $concl beside three green ones refuses the release"
    else
        fail "slices $concl: rc=$RC out=[$OUT]"
    fi
done
new_case slices-queued
slices absent
check "$SHA" "macOS floor: coordinate (3/4)" queued "" 2026-01-01T10:00:00Z ""
run_gate "$SHA" "$SLICES"
if [ "$RC" -eq 1 ] && has_line "pending: macOS floor: coordinate (3/4) (queued)"; then
    pass "one slice that never started, still queued, refuses the release"
else
    fail "slices queued: rc=$RC out=[$OUT]"
fi
new_case slices-absent
slices absent
run_gate "$SHA" "$SLICES"
if [ "$RC" -eq 1 ] && out_has '^missing: macOS floor: coordinate (3/4)'; then
    pass "one slice missing from the commit altogether refuses the release"
else
    fail "slices absent: rc=$RC out=[$OUT]"
fi
# No slice at all, and the one entry GitHub lists for a matrix job it skipped
# or cancelled before expanding it.
for concl in skipped cancelled; do
    new_case "slices-unexpanded-$concl"
    check "$SHA" 'macOS floor: coordinate (${{ matrix.slice }}/4)' completed "$concl" 2026-01-01T10:00:00Z 2026-01-01T10:00:00Z
    run_gate "$SHA" "$SLICES"
    if [ "$RC" -eq 1 ] && [ "$(grep -c '^missing: macOS floor: coordinate ([1-4]/4)' <<<"$OUT")" -eq 4 ]; then
        pass "no slice, only the unexpanded job, $concl, refuses the release for all four"
    else
        fail "unexpanded $concl: rc=$RC out=[$OUT]"
    fi
done

# -- a commit status under a required name ----------------------------------------

new_case status-newest
check "$SHA" build completed success 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
status "$SHA" build failure 2026-01-01T11:00:00Z
run_gate "$SHA" "build"
if [ "$RC" -eq 1 ] && out_has '^failed: build (commit status failure'; then
    pass "a newer failed commit status under a required name refuses"
else
    fail "status newest failure: rc=$RC out=[$OUT]"
fi

new_case status-only
status "$SHA" build success 2026-01-01T11:00:00Z
run_gate "$SHA" "build"
if [ "$RC" -eq 1 ] && out_has '^failed: build (commit status success'; then
    pass "a green commit status can't stand in for a required check run"
else
    fail "status only: rc=$RC out=[$OUT]"
fi

# -- the read fails ---------------------------------------------------------------

new_case read-fails
check "$SHA" build completed success 2026-01-01T10:00:00Z 2026-01-01T10:05:00Z
: >"$FIX/fail"
run_gate "$SHA" "build"
if [ "$RC" -eq 3 ] && ! out_has '^pass:'; then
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

# -- every required name is a job a workflow defines ------------------------------
#
# A required name that no job carries any more (a renamed job, a folded floor
# suite) would refuse every release as missing, so a change that renames a job
# without updating prepare-release.yml fails here first.
#
# required_lines <prepare-release.yml>: the list's lines, trimmed, blank lines
# dropped.
required_lines() {
    yq -r '.jobs.release.with["required-checks"] // ""' "$1" 2>/dev/null \
        | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | sed '/^$/d'
}
# The split required-checks-run.sh makes: a workflow file, a colon, at least
# one space, then the check name. A line without that space is no prefix.
PREFIX_RE='^[A-Za-z0-9._-]*\.ya*ml:[[:space:]][[:space:]]*'
# required_names <prepare-release.yml>: the check names, any workflow prefix
# taken off.
required_names() {
    required_lines "$1" | sed "s/$PREFIX_RE//"
}
# floor_names <workflows dir> <suites, space-separated>: the macOS floor's job
# names: "macOS floor: <suite>" for each suite with a job of its own, one name
# per slice for each job with a slice matrix, and "macOS floor (folded)" when
# FLOOR_FOLDED_SUITES folds any. The matrix job's name is an expression, so its
# names come from the suites, not the file; a sliced job's come from its own
# `name:` and its matrix, as GitHub expands them.
floor_names() {
    local folded sliced s any=""
    folded=$(yq -r '.env.FLOOR_FOLDED_SUITES // ""' "$1/macos-floor.yml" 2>/dev/null)
    sliced=$(yq -r '.env.FLOOR_SLICED_SUITES // ""' "$1/macos-floor.yml" 2>/dev/null)
    yq -o=json '.jobs' "$1/macos-floor.yml" 2>/dev/null \
        | jq -r '.[] | (.strategy?.matrix?.slice? // empty) as $slices | .name as $n
            | $slices[] as $i | $n | sub("\\$\\{\\{ matrix\\.slice \\}\\}"; "\($i)")'
    for s in $2; do
        case " $sliced " in *" $s "*) continue ;; esac
        case " $(printf "%s" "$folded" | tr "\n" " ") " in
            *" $s "*) any=1 ;;
            *) echo "macOS floor: $s" ;;
        esac
    done
    [ -z "$any" ] || echo "macOS floor (folded)"
}
# job_names <workflows dir>: every job's check name (its name:, else its id),
# leaving out names built from an expression.
job_names() {
    local f
    for f in "$1"/*.yml; do
        yq -r '.jobs // {} | to_entries[] | (.value.name // .key)' "$f" 2>/dev/null
    done | grep -v -e '^---$' -e '\${{'
}
# file_names <workflows dir> <file> <suites>: the check names of one workflow
# file's jobs, the macOS floor's included when the file is macos-floor.yml.
file_names() {
    local one
    one=$(mktemp -d "$T/one.XXXXXX") || return 1
    cp "$1/$2" "$one/" || return 1
    job_names "$one"
    [ "$2" != macos-floor.yml ] || floor_names "$1" "$3"
}
# undefined <prepare-release.yml> <workflows dir> <suites>: each required line
# no job matches, one per line; nothing when every line matches. A bare name
# is any job's; a "<file>: <name>" line is a job of <file>, which the release
# can dispatch only when it has a workflow_dispatch trigger.
undefined() {
    local defined wf n
    defined=$( { job_names "$2"; floor_names "$2" "$3"; } | LC_ALL=C sort -u)
    required_lines "$1" | while IFS= read -r l; do
        # The file part of a prefix holds no colon, so it ends at the first.
        wf=""
        if grep -q -e "$PREFIX_RE" <<<"$l"; then wf=${l%%:*}; fi
        if [ -z "$wf" ]; then
            grep -qxF -- "$l" <<<"$defined" || echo "$l"
            continue
        fi
        n=$(printf '%s\n' "$l" | sed "s/$PREFIX_RE//")
        if [ ! -f "$2/$wf" ] \
                || [ "$(yq -r '.on | has("workflow_dispatch")' "$2/$wf" 2>/dev/null)" != true ] \
                || ! grep -qxF -- "$n" <<<"$(file_names "$2" "$wf" "$3")"; then
            echo "$l"
        fi
    done
}

# -- the koto release check is part of what a release requires --------------------
#
# scripts/check-koto-release.sh fails while a template lets an answer act on a
# route that tests a gate. The release reads it only through a chain: the list
# names its job, the job runs on every push to main and can be dispatched, and
# the job runs the script. A break anywhere in the chain is reported here.
KOTO_CHECK_WF=check-koto-release.yml
KOTO_CHECK_JOB=check-koto-release
# koto_check_command: the command the pull requests' entry-floor list runs the
# check with, its environment prefix taken off. The job has to run the same one.
koto_check_command() {
    sed -n 's/^entry-floor@check-koto-release |.*[|] *KOTO_FLOOR_RELEASE="[^"]*" *//p' \
        "$REPO_ROOT/scripts/ci/entry-floor.list"
}
# koto_check_problems <workflows dir>: each break in the chain, one per line;
# nothing when the release requires the check.
koto_check_problems() {
    local wf job cmd
    wf="$1/$KOTO_CHECK_WF"
    grep -qxF -- "$KOTO_CHECK_WF: $KOTO_CHECK_JOB" <<<"$(required_lines "$1/prepare-release.yml")" \
        || echo "required-checks: the list doesn't name it"
    if [ ! -f "$wf" ]; then
        echo "$KOTO_CHECK_WF: no such workflow"
        return
    fi
    [ "$(yq -o=json -I0 '.on.push.branches' "$wf" 2>/dev/null)" = '["main"]' ] \
        || echo "$KOTO_CHECK_WF: doesn't run on a push to main"
    [ "$(yq '.on.push // {} | (has("paths") or has("paths-ignore"))' "$wf" 2>/dev/null)" = false ] \
        || echo "$KOTO_CHECK_WF: a path filter lets a push to main go without it"
    [ "$(yq '.on | has("workflow_dispatch")' "$wf" 2>/dev/null)" = true ] \
        || echo "$KOTO_CHECK_WF: the release can't dispatch it"
    # The gate matches a result by its job's name alone, so a second job of
    # that name anywhere could stand in for this one.
    [ "$(job_names "$1" | grep -cxF -- "$KOTO_CHECK_JOB")" -eq 1 ] \
        || echo "$KOTO_CHECK_JOB: not the name of exactly one job"
    job=$(yq -o=json '.jobs' "$wf" 2>/dev/null \
        | jq -c --arg n "$KOTO_CHECK_JOB" 'to_entries[] | select((.value.name // .key) == $n) | .value')
    [ -n "$job" ] || { echo "$KOTO_CHECK_WF: no job named $KOTO_CHECK_JOB"; return; }
    cmd=$(koto_check_command)
    # The step is the command and a name, nothing else: a shell of its own, for
    # one, could drop the exit status.
    if [ -z "$cmd" ] || ! jq -e --arg c "$cmd" \
            'any(.steps[]; del(.name) == {run: $c})' >/dev/null <<<"$job"; then
        echo "$KOTO_CHECK_JOB: no step runs the check as the pull requests do"
    fi
    jq -e 'any(.steps[]; (.uses // "" | startswith("actions/checkout@")) and (has("with") | not))' >/dev/null <<<"$job" \
        || echo "$KOTO_CHECK_JOB: doesn't check out the commit it reports on"
    jq -e 'any(.steps[]; .uses == "./.github/actions/setup-floor-koto")' >/dev/null <<<"$job" \
        || echo "$KOTO_CHECK_JOB: doesn't set up the lowest supported koto"
    jq -e '[., .steps[]] | all((has("if") or has("continue-on-error")) | not)' >/dev/null <<<"$job" \
        || echo "$KOTO_CHECK_JOB: a condition can skip it, or its failure is ignored"
}
# koto_mutant <case> <file> <yq expression, or sed:<script>> <expected problems>:
# the chain's check on a copy of the workflows with one file changed.
koto_mutant() {
    local dir="$T/koto-check-$1" got
    mkdir -p "$dir" && cp "$WF"/*.yml "$dir/"
    case "$3" in
        sed:*) sed "${3#sed:}" "$WF/$2" >"$dir/$2" ;;
        *) yq "$3" "$WF/$2" >"$dir/$2" ;;
    esac
    got=$(koto_check_problems "$dir")
    if [ "$got" = "$4" ]; then
        pass "the koto release check, $1: reported"
    else
        fail "the koto release check, $1: want [$4], got [$got]"
    fi
}

if command -v yq >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 \
        && yq --version 2>/dev/null | grep -q 'mikefarah'; then
    WF="$REPO_ROOT/.github/workflows"
    suites=$(bash "$REPO_ROOT/scripts/check-macos-floor-setup.sh" --suites 2>/dev/null | jq -r '.[]' 2>/dev/null | tr '\n' ' ')
    have_n=$(required_names "$PREPARE_YML" | grep -c .)
    missing=$(undefined "$PREPARE_YML" "$WF" "$suites")
    if [ -n "$suites" ] && [ "$have_n" -gt 0 ] && [ -z "$missing" ]; then
        pass "every name prepare-release.yml requires is a job a workflow defines ($have_n names)"
    else
        fail "prepare-release.yml requires names no job defines (suites: [$suites]):
$missing"
    fi

    # Every floor job is required, so a new floor suite joins the list too.
    want=$(floor_names "$WF" "$suites" | LC_ALL=C sort)
    have=$(required_names "$PREPARE_YML" | grep '^macOS floor' | LC_ALL=C sort)
    if [ -n "$want" ] && [ "$want" = "$have" ]; then
        pass "prepare-release.yml lists exactly the macOS floor's jobs as required checks"
    else
        fail "prepare-release.yml's floor names differ from the floor's jobs:
want:
$want
have:
$have"
    fi

    # The check fails on the change it exists for: a copy of the workflows in
    # which a required job was renamed, and one in which a floor suite went
    # away (renamed or folded), each without updating the list.
    COPY="$T/workflows-renamed"
    mkdir -p "$COPY" && cp "$WF"/*.yml "$COPY/"
    sed 's/^  check-skill-requires:$/  skill-requires-renamed:/' "$WF/check-skill-requires.yml" >"$COPY/check-skill-requires.yml"
    missing=$(undefined "$COPY/prepare-release.yml" "$COPY" "$suites")
    if [ "$missing" = "check-skill-requires.yml: check-skill-requires" ]; then
        pass "a renamed required job, the list unchanged, is reported by name"
    else
        fail "the renamed job check-skill-requires was not reported alone: [$missing]"
    fi

    # shellcheck disable=SC2086  # the suites split into one per line
    fewer=$(printf '%s\n' $suites | grep -vx 'plan' | tr '\n' ' ')
    missing=$(undefined "$PREPARE_YML" "$WF" "$fewer")
    if [ "$missing" = "macos-floor.yml: macOS floor: plan" ]; then
        pass "a floor suite that no longer has its own job, the list unchanged, is reported by name"
    else
        fail "the floor suite plan was not reported alone: [$missing]"
    fi

    # The same for a sliced job: a slice renamed, or one more slice in its
    # matrix, the list unchanged, is a difference the exact-list case above
    # fails on, and a renamed slice's old name is reported as no job's.
    COPY="$T/workflows-slices"
    mkdir -p "$COPY" && cp "$WF"/*.yml "$COPY/"
    sed 's|macOS floor: coordinate (\${{ matrix.slice }}/4)|macOS floor: coordinate slice ${{ matrix.slice }}|' "$WF/macos-floor.yml" >"$COPY/macos-floor.yml"
    missing=$(undefined "$COPY/prepare-release.yml" "$COPY" "$suites" | tr '\n' ',')
    have_slices=""
    for i in 1 2 3 4; do have_slices="${have_slices}macos-floor.yml: macOS floor: coordinate ($i/4),"; done
    if [ "$missing" = "$have_slices" ]; then
        pass "a renamed sliced job, the list unchanged, is reported slice by slice"
    else
        fail "the renamed coordinate slices were not reported alone: [$missing]"
    fi
    sed 's|slice: \[1, 2, 3, 4\]|slice: [1, 2, 3, 4, 5]|' "$WF/macos-floor.yml" >"$COPY/macos-floor.yml"
    extra=$(floor_names "$COPY" "$suites" | LC_ALL=C sort | LC_ALL=C comm -23 - <(printf '%s\n' "$have"))
    if [ "$extra" = "macOS floor: coordinate (5/4)" ]; then
        pass "a slice added to the matrix, the list unchanged, is a floor job the list lacks"
    else
        fail "the added slice was not the one difference: [$extra]"
    fi

    # A slice's line taken out of the list leaves that one floor job unrequired,
    # a difference the exact-list case above fails on.
    lacking=$(printf '%s\n' "$have" | grep -vxF 'macOS floor: work-on (3/5)' \
        | LC_ALL=C comm -23 <(printf '%s\n' "$want") -)
    if [ "$lacking" = "macOS floor: work-on (3/5)" ]; then
        pass "a work-on slice the list doesn't name is a floor job the list lacks"
    else
        fail "no slice of macOS floor: work-on is a required check of its own: [$lacking]"
    fi

    # Every line names its workflow, so the release can dispatch any check the
    # commit lacks.
    bare=$(required_lines "$PREPARE_YML" | grep -v -e "$PREFIX_RE" || true)
    if [ -z "$bare" ]; then
        pass "every line of prepare-release.yml names the workflow its check comes from"
    else
        fail "prepare-release.yml has lines the release could not dispatch for:
$bare"
    fi

    # A workflow the list names that loses its workflow_dispatch trigger can't
    # be dispatched by the release: reported, each of its lines.
    COPY="$T/workflows-undispatchable"
    mkdir -p "$COPY" && cp "$WF"/*.yml "$COPY/"
    yq 'del(.on.workflow_dispatch)' "$WF/ci-static.yml" >"$COPY/ci-static.yml"
    missing=$(undefined "$COPY/prepare-release.yml" "$COPY" "$suites")
    if [ "$missing" = "ci-static.yml: static-checks" ]; then
        pass "a listed workflow with no workflow_dispatch trigger is reported"
    else
        fail "ci-static.yml without workflow_dispatch was not reported alone: [$missing]"
    fi

    # A job of another workflow, named under the wrong file, is reported.
    COPY="$T/workflows-wrongfile"
    mkdir -p "$COPY" && cp "$WF"/*.yml "$COPY/"
    sed 's|^        ci-static.yml: static-checks$|        build-and-test.yml: static-checks|' "$PREPARE_YML" >"$COPY/prepare-release.yml"
    missing=$(undefined "$COPY/prepare-release.yml" "$COPY" "$suites")
    if [ "$missing" = "build-and-test.yml: static-checks" ]; then
        pass "a job listed under a workflow that doesn't define it is reported"
    else
        fail "static-checks under build-and-test.yml was not reported alone: [$missing]"
    fi

    # "<file>.yml:<name>" with no space is no prefix, as in
    # required-checks-run.sh, which refuses it: the whole line is read as a
    # check name, which no job has, and reported.
    COPY="$T/workflows-nospace"
    mkdir -p "$COPY" && cp "$WF"/*.yml "$COPY/"
    sed 's|^        ci-static.yml: static-checks$|        ci-static.yml:static-checks|' "$PREPARE_YML" >"$COPY/prepare-release.yml"
    missing=$(undefined "$COPY/prepare-release.yml" "$COPY" "$suites")
    if [ "$missing" = "ci-static.yml:static-checks" ]; then
        pass "a workflow prefix with no space after its colon is not read as a prefix"
    else
        fail "ci-static.yml:static-checks was not reported alone: [$missing]"
    fi

    problems=$(koto_check_problems "$WF")
    if [ -z "$problems" ]; then
        pass "a release requires the koto release check, which runs on every push to main"
    else
        fail "a release doesn't require scripts/check-koto-release.sh:
$problems"
    fi
    koto_mutant "its line gone from the list" prepare-release.yml \
        "sed:/^ *$KOTO_CHECK_WF: $KOTO_CHECK_JOB\$/d" \
        "required-checks: the list doesn't name it"
    koto_mutant "the push trigger gone" "$KOTO_CHECK_WF" 'del(.on.push)' \
        "$KOTO_CHECK_WF: doesn't run on a push to main"
    koto_mutant "a push to another branch" "$KOTO_CHECK_WF" '.on.push.branches = ["maintenance"]' \
        "$KOTO_CHECK_WF: doesn't run on a push to main"
    koto_mutant "a path filter on the push" "$KOTO_CHECK_WF" '.on.push.paths = ["skills/**"]' \
        "$KOTO_CHECK_WF: a path filter lets a push to main go without it"
    koto_mutant "paths ignored on the push" "$KOTO_CHECK_WF" '.on.push.paths-ignore = ["docs/**"]' \
        "$KOTO_CHECK_WF: a path filter lets a push to main go without it"
    koto_mutant "the manual trigger gone" "$KOTO_CHECK_WF" 'del(.on.workflow_dispatch)' \
        "$KOTO_CHECK_WF: the release can't dispatch it"
    koto_mutant "the call to the script gone" "$KOTO_CHECK_WF" \
        'del(.jobs[].steps[] | select(.run == "*check-koto-release.sh*"))' \
        "$KOTO_CHECK_JOB: no step runs the check as the pull requests do"
    koto_mutant "the script's failure swallowed" "$KOTO_CHECK_WF" \
        '(.jobs[].steps[] | select(.run == "*check-koto-release.sh*") | .run) += " || true"' \
        "$KOTO_CHECK_JOB: no step runs the check as the pull requests do"
    koto_mutant "the script's failure dropped by its shell" "$KOTO_CHECK_WF" \
        '(.jobs[].steps[] | select(.run == "*check-koto-release.sh*") | .shell) = "bash {0} || true"' \
        "$KOTO_CHECK_JOB: no step runs the check as the pull requests do"
    koto_mutant "the checkout pinned to another commit" "$KOTO_CHECK_WF" \
        '(.jobs[].steps[] | select(.uses == "actions/checkout*") | .with.ref) = "v0.1.0"' \
        "$KOTO_CHECK_JOB: doesn't check out the commit it reports on"
    koto_mutant "the koto setup gone" "$KOTO_CHECK_WF" \
        'del(.jobs[].steps[] | select(.uses == "*setup-floor-koto"))' \
        "$KOTO_CHECK_JOB: doesn't set up the lowest supported koto"
    koto_mutant "the job given a condition" "$KOTO_CHECK_WF" '.jobs[].if = "github.event_name == '\''pull_request'\''"' \
        "$KOTO_CHECK_JOB: a condition can skip it, or its failure is ignored"
    koto_mutant "the job renamed" "$KOTO_CHECK_WF" '.jobs[].name = "koto release"' \
        "$KOTO_CHECK_JOB: not the name of exactly one job
$KOTO_CHECK_WF: no job named $KOTO_CHECK_JOB"
    koto_mutant "another job of its name" ci-static.yml ".jobs.other = {\"name\": \"$KOTO_CHECK_JOB\"}" \
        "$KOTO_CHECK_JOB: not the name of exactly one job"
elif [ -n "${REQUIRED_CHECKS_REQUIRE_YQ:-}" ]; then
    fail "the required-name checks need mikefarah yq v4 and python3, and REQUIRED_CHECKS_REQUIRE_YQ is set"
else
    echo "SKIP: the required-name checks need mikefarah yq v4 and python3"
fi

# The runner refuses the line the required-name check above reads as no
# prefix, so the two read it alike. Needs neither yq nor python3.
# gh is a stub that fails, so a regression never reaches GitHub.
mkdir -p "$T/nogh" && printf '#!/bin/sh\nexit 9\n' >"$T/nogh/gh" && chmod +x "$T/nogh/gh"
printf '%s\n' "ci-static.yml:static-checks" | env PATH="$T/nogh:$PATH" GH_TOKEN=test-token \
    bash "$SCRIPT_DIR/required-checks-run.sh" acme/widget 1111111111111111111111111111111111111111 main >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then
    pass "required-checks-run.sh refuses the same line as usage, so the two read it alike"
else
    fail "required-checks-run.sh did not refuse a prefix with no space as usage (exit $rc)"
fi

echo
echo "required-checks_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
