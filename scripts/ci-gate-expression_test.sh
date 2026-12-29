#!/usr/bin/env bash
# Tests for the expression the koto templates' CI gates judge checks with.
#
# The gate decides whether a pull request's checks are green. This test checks
# that each template's gate runs ci-gate.sh, pulls the live jq filter out of that
# script and drives it against synthetic `gh pr checks` payloads, so it can't
# drift from what ships.
#
# The payloads carry only the fields the script actually asks gh for. That's
# what catches a command that requests one field and filters on another.
#
# The bucket values below come from gh's own aggregation, which folds the check
# states into five buckets (cli/cli v2.97.0, pkg/cmd/pr/checks/aggregate.go:73-87):
#
#   pass      SUCCESS
#   skipping  SKIPPED, NEUTRAL
#   fail      ERROR, FAILURE, TIMED_OUT, ACTION_REQUIRED
#   cancel    CANCELLED
#   pending   everything else, including EXPECTED, REQUESTED, WAITING, QUEUED,
#             PENDING, IN_PROGRESS and STALE
#
# The gate asks for `bucket` rather than `state` precisely so that the last row
# holds: a state gh has never heard of arrives as `pending` and gates, instead of
# slipping through. That means the states above are documentation of gh's
# behavior, not inputs to these assertions -- the assertions run per bucket.
#
# Usage: bash scripts/ci-gate-expression_test.sh

set -euo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# shellcheck source=lib/koto-gates.sh
. "$SCRIPT_DIR/lib/koto-gates.sh"

PASS=0
FAIL=0

# The filter is GATE_JQ in skills/work-on/scripts/ci-gate.sh, which both gates
# run. What the script does with the filter's answer, and its fallbacks for a
# list that isn't green, skills/work-on/scripts/ci-gate_test.sh pins.
#
# Every koto template carrying a CI-green gate belongs here, as
# "<template>:<gate>". work-on.md's is ci_passing. execute.md's is
# owned_ci_passing: it resolves the PR through owned-pr.sh rather than the first
# `gh pr list --head` hit, so its command differs, and the validator's check 4
# (one gate name, one command) is why it carries its own name. The jq filter
# that decides green is the same in both, and that filter is what this file
# drives, so a template added there and forgotten here would be gated but never
# exercised.
TEMPLATES=(
    "skills/work-on/koto-templates/work-on.md:ci_passing"
    "skills/execute/koto-templates/execute.md:owned_ci_passing"
)

GATE_SCRIPT="$REPO_ROOT/skills/work-on/scripts/ci-gate.sh"

# Prints the comma-separated field list ci-gate.sh passes to pr-checks.sh with
# the filter.
extract_json_fields() {
    sed -n 's/.* --json \([a-zA-Z,]*\) --jq "\$GATE_JQ".*/\1/p' "$1"
}

# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

# Builds a `gh pr checks --json <fields>` payload from a list of bucket values,
# emitting only the fields the command asked for.
# Usage: build_payload "<fields>" pass skipping
build_payload() {
    local fields="$1"
    shift
    local out="[" first=1
    local bucket state obj f value
    for bucket in "$@"; do
        obj=""
        state=UNCHECKED_STATE
        case "$bucket" in *:*) state="${bucket#*:}"; bucket="${bucket%%:*}" ;; esac
        while IFS= read -r f; do
            case "$f" in
                bucket) value="$bucket" ;;
                state)  value="$state" ;;
                name)   value="some check" ;;
                *)      value="" ;;
            esac
            [[ -n "$obj" ]] && obj="${obj},"
            obj="${obj}\"${f}\":\"${value}\""
        done < <(printf '%s\n' "$fields" | tr ',' '\n')
        [[ $first -eq 0 ]] && out="${out},"
        first=0
        out="${out}{${obj}}"
    done
    printf '%s]' "$out"
}

# ---------------------------------------------------------------------------
# Assertions
# ---------------------------------------------------------------------------

# assert_gate <label> <expected true|false> <name> <fields> <filter> <buckets...>
assert_gate() {
    local label="$1" expected="$2" name="$3" fields="$4" filter="$5"
    shift 5

    local payload actual
    payload=$(build_payload "$fields" "$@")

    if ! actual=$(printf '%s' "$payload" | jq -r "$filter" 2>&1); then
        echo "FAIL: [$label] $name (jq error: $actual)"
        FAIL=$((FAIL + 1))
        return
    fi

    if [[ "$actual" == "$expected" ]]; then
        echo "PASS: [$label] $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: [$label] $name (expected $expected, got $actual)"
        echo "       payload: $payload"
        FAIL=$((FAIL + 1))
    fi
}

# ---------------------------------------------------------------------------
# Run the fixture set against every template's live expression
# ---------------------------------------------------------------------------

for entry in "${TEMPLATES[@]}"; do
    template="${entry%%:*}"
    gate="${entry#*:}"
    label="$(basename "$template")"
    path="$REPO_ROOT/$template"

    if [[ ! -f "$path" ]]; then
        echo "FAIL: [$label] template not found at $path"
        FAIL=$((FAIL + 1))
        continue
    fi

    raw=$(koto_gate_command "$path" "$gate")
    if [[ -z "$raw" ]]; then
        echo "FAIL: [$label] no readable $gate gate command found."
        echo "       Either the gate was renamed or scripts/lib/koto-gates.sh no"
        echo "       longer matches koto's template layout."
        FAIL=$((FAIL + 1))
        continue
    fi

    cmd=$(koto_unquote_scalar "$raw")
    if [[ "$cmd" != *'; "{{PLUGIN_ROOT}}/skills/work-on/scripts/ci-gate.sh" "'* ]]; then
        echo "FAIL: [$label] $gate doesn't run ci-gate.sh: $cmd"
        FAIL=$((FAIL + 1))
        continue
    fi
    fields=$(extract_json_fields "$GATE_SCRIPT")
    filter=$(ci_gate_filter "$GATE_SCRIPT")

    if [[ -z "$fields" || -z "$filter" ]]; then
        echo "FAIL: [$label] the fields or the filter couldn't be read from $GATE_SCRIPT."
        FAIL=$((FAIL + 1))
        continue
    fi

    # A field the filter never reads, or one it reads and nobody asked for,
    # would fail every assertion below for a reason that has nothing to do with
    # the gate's semantics.
    unmentioned=""
    for f in ${fields//,/ }; do [[ "$filter" == *".$f"* ]] || unmentioned="$unmentioned $f"; done
    if [[ -n "$unmentioned" ]]; then
        echo "FAIL: [$label] the extracted filter does not mention every requested field."
        echo "       Requested: $fields; not mentioned:$unmentioned"
        echo "       Filter:    $filter"
        FAIL=$((FAIL + 1))
        continue
    fi

    # Green: nothing failed and nothing is still running.
    assert_gate "$label" true "all checks pass" \
        "$fields" "$filter" pass pass pass
    assert_gate "$label" true "pass plus skipping passes (#244)" \
        "$fields" "$filter" pass skipping
    assert_gate "$label" true "every check skipping passes" \
        "$fields" "$filter" skipping skipping

    # Red: a real failure must still gate.
    assert_gate "$label" false "fail gates" \
        "$fields" "$filter" pass fail
    assert_gate "$label" false "fail alongside skipping still gates" \
        "$fields" "$filter" skipping fail

    # Cancelled produced no verdict, so it isn't green.
    assert_gate "$label" false "cancel gates" \
        "$fields" "$filter" pass cancel

    # A check that's still running isn't green either. Loosening the gate to
    # "nothing is in the fail bucket" would break this one case and nothing else,
    # which is why it's called out here and in the template comment.
    assert_gate "$label" false "pending gates" \
        "$fields" "$filter" pass pending

    # An unrecognized bucket must gate rather than slip through, which is what
    # makes the filter safe against gh growing a sixth bucket.
    assert_gate "$label" false "an unknown bucket gates" \
        "$fields" "$filter" pass something_new

    # pr-checks.sh's own bucket, for a required check its fallback can't see
    # when GitHub refuses the check read (#1132): it gates like any other.
    assert_gate "$label" false "an unreadable required check gates (#1132)" \
        "$fields" "$filter" pass unreadable

    # `stuck` is the gate's exit 4: waiting can't settle a check (UNSETTLED), and
    # nothing failed that a fix could change.
    assert_gate "$label" stuck "a check that waiting can't settle stops the wait (#3588)" \
        "$fields" "$filter" pass unreadable:UNSETTLED
    assert_gate "$label" stuck "a check that waiting can't settle stops it beside a pending one (#3588)" \
        "$fields" "$filter" pending unreadable:UNSETTLED
    assert_gate "$label" false "a failed check beside it is there to fix (#3588)" \
        "$fields" "$filter" fail unreadable:UNSETTLED
    assert_gate "$label" false "so is a cancelled one (#3588)" \
        "$fields" "$filter" cancel unreadable:UNSETTLED
    assert_gate "$label" false "a check the newest run failed without gates (#3588)" \
        "$fields" "$filter" pass unreadable:MISSING

    # A pull request with no checks at all is not green (#1018): no checks yet
    # is the window just after a push, and a list that stays empty is CI that
    # never ran. Today's gh never prints `[]` for one -- it errors with `no
    # checks reported` -- so this case is the filter's own
    # answer if a gh release ever does. The one way zero checks passes is a
    # repository's stated no-CI declaration, through ci-none-declared.sh, which
    # skills/work-on/scripts/ci-none-declared_test.sh pins.
    assert_gate "$label" false "no checks at all is not green (#1018)" \
        "$fields" "$filter"
done

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
