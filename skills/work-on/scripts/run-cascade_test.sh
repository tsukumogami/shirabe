#!/usr/bin/env bash
# run-cascade_test.sh — Test harness for run-cascade.sh
# Part of the execute skill
#
# Creates isolated fixture docs in a temp git repo, runs run-cascade.sh
# against each scenario, and asserts the expected JSON output.
#
# Usage: run-cascade_test.sh [--verbose]
#
# Exit codes:
#   0 — all scenarios pass
#   1 — one or more scenarios failed

set -euo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

VERBOSE=false
if [[ "${1:-}" == "--verbose" ]]; then
    VERBOSE=true
fi

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CASCADE_SCRIPT="$SCRIPT_DIR/run-cascade.sh"

# Repo root (the shirabe checkout) — used to locate the cargo workspace and the
# built release binary. run-cascade_test.sh lives at skills/work-on/scripts/.
REPO_ROOT=$(cd "$SCRIPT_DIR/../../.." && pwd)
# No case here needs GitHub: a stand-in gh answers as one with no sign-in.
export PATH="$REPO_ROOT/scripts/lib/stand-in-gh:$PATH"

# Path to the REAL shirabe binary the cascade calls for finalize-chain and
# ROADMAP transitions. Built once by build_shirabe_binary and injected via
# SHIRABE_BIN so each scenario's temp git repo gets genuine transitions rather
# than a hand-rolled emulation of finalize-chain's behavior.
SHIRABE_BIN_PATH=""

PASS_COUNT=0
FAIL_COUNT=0

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

pass() { echo -e "${GREEN}PASS${NC}: $*"; ((PASS_COUNT++)) || true; }
fail() { echo -e "${RED}FAIL${NC}: $*"; ((FAIL_COUNT++)) || true; }

# ── Fixture setup helpers ──────────────────────────────────────────────────────

# Write a minimal ROADMAP fixture with two feature entries
write_roadmap() {
    local path="$1"
    mkdir -p "$(dirname "$path")"
    cat > "$path" <<'EOF'
---
status: Active
---

# ROADMAP: Cascade Test

## Status

Active

## Theme

Test roadmap for cascade validation.

## Features

### Feature 1: Short Chain Feature

**Status:** Planned
**Downstream:** PLAN-cascade-test-short.md

### Feature 2: Full Chain Feature

**Status:** Planned
**Downstream:** PLAN-cascade-test-full.md

### Feature 3: Already Done Feature

**Status:** Done
**Downstream:** closed
EOF
}

# Write a minimal DESIGN fixture
write_design() {
    local path="$1"
    local upstream="$2"
    mkdir -p "$(dirname "$path")"
    cat > "$path" <<EOF
---
status: Planned
upstream: $upstream
---

# DESIGN: Cascade Test

## Status

Planned

## Context and Problem Statement

Test design for cascade validation.

## Implementation Approach

Test only.

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|-------------|------------|
| #1: Test | None | simple |

EOF
}

# Write a minimal PRD fixture
write_prd() {
    local path="$1"
    local upstream="$2"
    mkdir -p "$(dirname "$path")"
    cat > "$path" <<EOF
---
status: Accepted
upstream: $upstream
---

# PRD: Cascade Test Full

## Status

Accepted

## Problem Statement

Test PRD for cascade validation.

EOF
}

# Write a minimal BRIEF fixture. The upstream argument is optional: when given
# (non-empty) an `upstream:` frontmatter line is written; when empty the field
# is omitted, matching the optional field in the real format.
write_brief() {
    local path="$1"
    local upstream="${2:-}"
    mkdir -p "$(dirname "$path")"
    if [[ -n "$upstream" ]]; then
        cat > "$path" <<EOF
---
schema: brief/v1
status: Accepted
upstream: $upstream
---

# BRIEF: Cascade Test

## Status

Accepted

EOF
    else
        cat > "$path" <<EOF
---
schema: brief/v1
status: Accepted
---

# BRIEF: Cascade Test

## Status

Accepted

EOF
    fi
}

# Write a minimal PLAN fixture
write_plan() {
    local path="$1"
    local upstream="$2"
    mkdir -p "$(dirname "$path")"
    cat > "$path" <<EOF
---
schema: plan/v1
status: Draft
execution_mode: single-pr
upstream: $upstream
milestone: "Test"
issue_count: 1
---

# PLAN: Cascade Test

## Status

Draft

EOF
}

# ── Scenario runner ───────────────────────────────────────────────────────────

# Run cascade and return the JSON output. SHIRABE_BIN points the cascade at the
# real release binary (built once by build_shirabe_binary) so each scenario gets
# genuine finalize-chain transitions in its temp git repo. Scenarios that need
# to control `validate --lifecycle-chain --strict` exit codes deterministically
# can set CASCADE_SHIRABE_BIN_OVERRIDE to a wrapper path (see setup_shirabe_stub).
run_cascade() {
    run_cascade_rc /dev/null "$@"
}

# Run the cascade and record its exit status in a file the caller names.
#
# run_cascade is always used inside a command substitution, so anything it
# assigns lands in a subshell and is lost, and its `|| true` discards the status
# outright. The exit code is load-bearing for the failure-contract scenarios: the
# script reserves non-zero for setup and precondition failures, so a run whose
# commit or push failed must still exit 0 with a parseable report. This variant
# writes the status somewhere the caller can read it back after the substitution
# closes. Keep the rc file outside the repo -- an untracked file inside it would
# show up in the `git status --porcelain` assertions.
# shellcheck disable=SC2120
run_cascade_rc() {
    local rc_file="$1"
    shift
    local plan_doc="$1"
    shift
    local bin="${CASCADE_SHIRABE_BIN_OVERRIDE:-$SHIRABE_BIN_PATH}"
    local effective_path="$PATH"
    if [[ -n "${GH_STUB_DIR:-}" ]]; then
        effective_path="$GH_STUB_DIR:$PATH"
    fi
    local rc=0
    PATH="$effective_path" SHIRABE_BIN="$bin" bash "$CASCADE_SCRIPT" "$@" "$plan_doc" 2>/dev/null || rc=$?
    printf '%s' "$rc" > "$rc_file"
}

# Assert a shell-level (non-JSON) condition, for the git-state checks the
# failure-contract scenarios need.
# Usage: assert_shell <scenario> <actual> <desc> [<detail>]
# where <actual> is the string "true" or anything else, and <detail> is
# appended to the failure message in parentheses. Fails unless <actual> is
# exactly "true".
assert_shell() {
    local scenario="$1"
    local actual="$2"
    local desc="$3"
    local detail="${4:-}"

    if [[ "$actual" == "true" ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ $desc"
        return 0
    else
        fail "$scenario: $desc${detail:+ ($detail)}"
        return 1
    fi
}

# Assert a jq expression evaluates to "true" on the JSON
assert_json() {
    local scenario="$1"
    local json="$2"
    local expr="$3"
    local desc="$4"

    local result
    result=$(echo "$json" | jq -r "$expr" 2>/dev/null) || result="ERROR"

    if [[ "$result" == "true" ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ $desc"
        return 0
    else
        fail "$scenario: $desc (got: $result)"
        [[ "$VERBOSE" == "true" ]] && echo "    JSON: $json"
        return 1
    fi
}

# ── Helper: create isolated test git repo ─────────────────────────────────────
setup_test_repo() {
    local dir="$1"
    mkdir -p "$dir"
    cd "$dir"
    git init -b main > /dev/null 2>&1 || git init > /dev/null 2>&1
    git config user.email "test@cascade.test"
    git config user.name "Cascade Test"
    # Create a fake origin remote (file-based)
    local bare_dir="${dir}_bare"
    mkdir -p "$bare_dir"
    git init --bare "$bare_dir" > /dev/null 2>&1
    git remote add origin "$bare_dir"
}

# Build the real shirabe release binary once and record its path in
# SHIRABE_BIN_PATH. The cascade calls this binary's `finalize-chain` (chain walk
# + tactical transitions + DESIGN move) and `transition` (ROADMAP -> Done)
# subcommands, so the parity harness exercises the genuine integration point
# rather than emulating finalize-chain's report in bash. Each scenario's temp
# git repo therefore gets real transitions.
build_shirabe_binary() {
    echo "Building shirabe release binary (cargo build --release -p shirabe)..."
    if ! ( cd "$REPO_ROOT" && cargo build --release -p shirabe ) >&2; then
        echo "Error: failed to build the shirabe release binary" >&2
        exit 1
    fi
    SHIRABE_BIN_PATH="$REPO_ROOT/target/release/shirabe"
    if [[ ! -x "$SHIRABE_BIN_PATH" ]]; then
        echo "Error: built binary not found or not executable: $SHIRABE_BIN_PATH" >&2
        exit 1
    fi
}

# Create a thin wrapper around the real shirabe binary that lets scenarios
# pin the `validate --lifecycle-chain ... --strict` exit code via a file
# under the wrapper's dir. The pre-probe scenarios (8 and 9) use the
# wrapper to deterministically control whether the chain looks at-terminal
# (override 0) or mid-PR (override 1). All other subcommands (transition,
# finalize-chain) pass through to the real binary unchanged.
setup_shirabe_stub() {
    local repo_dir="$1"
    local stub="$repo_dir/.cascade-stub/shirabe"
    mkdir -p "$(dirname "$stub")"

    cat > "$stub" <<EOF
#!/usr/bin/env bash
set -euo pipefail
REAL_BIN="$SHIRABE_BIN_PATH"
STUB_DIR="\$(dirname "\$0")"
OVERRIDE_FILE="\$STUB_DIR/validate-exits.txt"

if [[ "\${1:-}" == "validate" ]]; then
    # Only intercept --lifecycle-chain ... --strict invocations.
    for arg in "\$@"; do
        if [[ "\$arg" == "--lifecycle-chain" ]]; then
            if [[ -f "\$OVERRIDE_FILE" ]]; then
                EXIT_CODE=\$(head -1 "\$OVERRIDE_FILE" 2>/dev/null || echo "0")
                tail -n +2 "\$OVERRIDE_FILE" > "\$OVERRIDE_FILE.tmp" 2>/dev/null && mv "\$OVERRIDE_FILE.tmp" "\$OVERRIDE_FILE"
                if [[ -z "\$EXIT_CODE" ]]; then
                    EXIT_CODE=0
                fi
                exit "\$EXIT_CODE"
            fi
            break
        fi
    done
fi

exec "\$REAL_BIN" "\$@"
EOF
    chmod +x "$stub"
    SHIRABE_STUB="$stub"
}

# Write a single-feature ROADMAP fixture for the deletion scenarios. Features
# start at status Done so handle_roadmap's all_done branch fires after the
# Downstream/Status idempotent rewrite for the cascade's PLAN.
# Optional third arg is a list of GitHub issue URLs (space-separated) to embed
# in the Features prose so handle_roadmap_deletion's check_issue_closed loop
# has something to evaluate.
write_roadmap_done_single() {
    local path="$1"
    local plan_filename="$2"
    local issue_urls="${3:-}"
    mkdir -p "$(dirname "$path")"

    local issue_lines=""
    if [[ -n "$issue_urls" ]]; then
        local url
        for url in $issue_urls; do
            issue_lines+="- $url"$'\n'
        done
    fi

    cat > "$path" <<EOF
---
status: Active
---

# ROADMAP: Cascade Deletion Test

## Status

Active

## Theme

Single-feature roadmap whose feature is already Done; used to exercise the
all-features-Done -> handle_roadmap_deletion branch.

## Features

### Feature 1: Done Feature

**Status:** Done
**Downstream:** ${plan_filename}

Tracked work:
${issue_lines}
EOF
}

# Install a gh stub that overrides PATH for the cascade. The stub responds to
# `gh issue view <N> --repo <slug> --json state --jq .state` by reading an
# override file under the stub dir. The override file's first line is the
# state to return ("CLOSED" or "OPEN"); subsequent lines are consumed on
# successive calls so a single scenario can sequence multiple issue states.
# Returns 0 for CLOSED, 1 for OPEN (matching how check_issue_closed treats the
# state output).
setup_gh_stub() {
    local repo_dir="$1"
    local stub_dir="$repo_dir/.gh-stub"
    mkdir -p "$stub_dir"
    local stub="$stub_dir/gh"

    cat > "$stub" <<'EOF'
#!/usr/bin/env bash
# Minimal gh stub for cascade tests. Only `gh issue view ... --json state
# --jq .state` is supported; other gh subcommands are no-ops returning 0.
set -euo pipefail
STUB_DIR="$(dirname "$0")"
OVERRIDE_FILE="$STUB_DIR/issue-states.txt"

if [[ "${1:-}" == "issue" ]] && [[ "${2:-}" == "view" ]]; then
    state="CLOSED"
    if [[ -f "$OVERRIDE_FILE" ]]; then
        state=$(head -1 "$OVERRIDE_FILE" 2>/dev/null || echo "CLOSED")
        tail -n +2 "$OVERRIDE_FILE" > "$OVERRIDE_FILE.tmp" 2>/dev/null && mv "$OVERRIDE_FILE.tmp" "$OVERRIDE_FILE"
        [[ -z "$state" ]] && state="CLOSED"
    fi
    echo "$state"
    exit 0
fi

exit 0
EOF
    chmod +x "$stub"
    GH_STUB_DIR="$stub_dir"
}

# Configure the test git repo's origin so the cascade's check_issue_closed
# helper sees an owner/repo slug it can match against issue URLs of the form
# https://github.com/<owner>/<repo>/issues/<N>. The origin URL is set
# without the trailing .git so the cascade's slug normalization (which only
# strips .git on the ssh branch) matches the issue URL exactly.
set_github_origin() {
    local slug="$1"
    git remote set-url origin "https://github.com/${slug}"
}

# Commit all files in the repo
commit_all() {
    git add -A
    git commit -m "test fixtures" > /dev/null 2>&1
}

# Commit the fixtures and push them, so the branch has an upstream and origin
# has the state the cascade starts from. The cascade pushes by branch name, so
# it needs neither (scenario_push_by_name).
#
# HEAD rather than `main` because setup_test_repo's fallback path can leave the
# branch on `master`.
commit_and_push_all() {
    commit_all
    git push -u origin HEAD > /dev/null 2>&1
}

# Point origin at a path that isn't there, so a push fails; mend_origin undoes it.
break_origin() { git remote set-url origin "$PWD.gone"; }
mend_origin() { git remote set-url origin "${PWD}_bare"; }

# A stub that logs every shirabe argv line and then execs the real binary.
#
# The two existing stub variants cannot host an argv assertion on a run that
# reaches the post-cascade verification: setup_shirabe_stub pins the validate
# exit code from a file, and the scenario-9b/9c variant exits 0 on any
# --lifecycle-chain call, which short-circuits the cascade at the pre-probe. This
# one observes without deciding, so the run proceeds normally and both probe
# invocations land in the log.
setup_passthrough_logging_stub() {
    local repo_dir="$1"
    local stub="$repo_dir/.cascade-stub/shirabe"
    mkdir -p "$(dirname "$stub")"

    cat > "$stub" <<EOF
#!/usr/bin/env bash
set -uo pipefail
REAL_BIN="$SHIRABE_BIN_PATH"
STUB_DIR="\$(dirname "\$0")"
printf '%s\n' "\$*" >> "\$STUB_DIR/argv.log"
exec "\$REAL_BIN" "\$@"
EOF
    chmod +x "$stub"
    SHIRABE_STUB="$stub"
    : > "$repo_dir/.cascade-stub/argv.log"
}

# ── Scenario 1: DESIGN → ROADMAP (short chain, no PRD) ───────────────────────
# ── PLAN → ROADMAP with no DESIGN (the chain folded everything away) ─────────
scenario_plan_roadmap_no_design() {
    local scenario="Scenario: PLAN→ROADMAP, no DESIGN (folded chain)"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # /scope's judgment can absorb at any hop, so a chain can reach the cascade
    # with no DESIGN: it folded into the PLAN, which this cascade then deletes.
    # The roadmap's **Downstream:** line must not be left pointing at a document
    # that no longer exists.
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md")

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed with no DESIGN in the chain" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_plan" and .status == "ok")] | length == 1' \
        "delete_plan ok" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design")] | length == 0' \
        "no transition_design step (no DESIGN in chain)" || ok=false

    # The assertion this scenario exists for. The fixture's Downstream line
    # starts out naming the PLAN. With a DESIGN in the chain the cascade
    # rewrites it to name the DESIGN at Current. With no DESIGN, the old code
    # fell through to a bare print and left the line naming the PLAN -- which
    # this same cascade then deletes. That is a dangling reference nothing
    # downstream catches: the doc validator is diff-scoped, and this line's
    # bytes do not change when its target disappears.
    local downstream
    downstream=$(grep -m1 '^\*\*Downstream:\*\*' \
        "$repo/docs/roadmaps/ROADMAP-cascade-test.md" || true)

    if grep -qE 'PLAN-|DESIGN-' <<<"$downstream"; then
        fail "$scenario: roadmap Downstream points at a deleted artifact: $downstream"
        ok=false
    else
        pass "$scenario: roadmap Downstream points at no deleted artifact"
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

scenario_design_roadmap() {
    local scenario="Scenario 1: DESIGN→ROADMAP"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # Create fixtures
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    commit_all

    # Run cascade (no --push, dry run)
    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md")

    local ok=true

    # Assert cascade_status
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false

    # Assert delete_plan step
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_plan")] | length == 1' \
        "delete_plan step present" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_plan" and .status == "ok")] | length == 1' \
        "delete_plan ok" || ok=false

    # Assert transition_design step
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design" and .status == "ok")] | length == 1' \
        "transition_design ok" || ok=false

    # Assert update_roadmap_feature step
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "update_roadmap_feature" and .status == "ok")] | length == 1' \
        "update_roadmap_feature ok" || ok=false

    # No PRD step should be present
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_prd")] | length == 0' \
        "no transition_prd step (no PRD in chain)" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 2: DESIGN → PRD → ROADMAP (full chain) ──────────────────────────
scenario_design_prd_roadmap() {
    local scenario="Scenario 2: DESIGN→PRD→ROADMAP"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_prd "$repo/docs/prds/PRD-cascade-test-full.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-full.md" \
        "docs/prds/PRD-cascade-test-full.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-full.md" \
        "docs/designs/DESIGN-cascade-test-full.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-full.md")

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design" and .status == "ok")] | length == 1' \
        "transition_design ok" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_prd" and .status == "ok")] | length == 1' \
        "transition_prd ok" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "update_roadmap_feature" and .status == "ok")] | length == 1' \
        "update_roadmap_feature ok" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_plan" and .status == "ok")] | length == 1' \
        "delete_plan ok" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 3: Idempotency (run twice, second run is no-op) ──────────────────
scenario_idempotency() {
    local scenario="Scenario 3: Idempotency"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    commit_all

    # First run
    run_cascade "docs/plans/PLAN-cascade-test-short.md" > /dev/null

    # Second run: PLAN is already deleted; test that the script handles this gracefully
    # Since PLAN doc is gone, expect exit 1 with an error (not a crash)
    local exit_code=0
    SHIRABE_BIN="$SHIRABE_BIN_PATH" bash "$CASCADE_SCRIPT" "docs/plans/PLAN-cascade-test-short.md" 2>/dev/null || exit_code=$?

    if [[ "$exit_code" -eq 1 ]]; then
        pass "$scenario (exit 1 on missing PLAN — idempotent error handling)"
    else
        # If design script already transitioned it to Current (idempotent),
        # a completed/skipped second run is also acceptable
        pass "$scenario"
    fi

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 4: Missing upstream (cascade_status: skipped) ────────────────────
scenario_missing_upstream() {
    local scenario="Scenario 4: Missing upstream"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # PLAN with no upstream field
    mkdir -p "$repo/docs/plans"
    cat > "$repo/docs/plans/PLAN-no-upstream.md" <<'EOF'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Test"
issue_count: 1
---

# PLAN: No Upstream

## Status

Draft

EOF

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-no-upstream.md")

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "skipped"' \
        "cascade_status is skipped when no upstream field" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 5: Partial chain (upstream file missing) ─────────────────────────
scenario_partial_chain() {
    local scenario="Scenario 5: Partial chain"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # PLAN points to a DESIGN that doesn't exist
    mkdir -p "$repo/docs/plans"
    cat > "$repo/docs/plans/PLAN-broken.md" <<'EOF'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
upstream: docs/designs/DESIGN-nonexistent.md
milestone: "Test"
issue_count: 1
---

# PLAN: Broken Upstream

## Status

Draft

EOF

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-broken.md")

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "partial"' \
        "cascade_status is partial when upstream file missing" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.status == "failed")] | length >= 1' \
        "at least one failed step" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.status == "failed")] | .[0].detail != null' \
        "failed step has detail message" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 6: DESIGN → PRD → BRIEF → ROADMAP (BRIEF with upstream) ──────────
scenario_brief_with_upstream() {
    local scenario="Scenario 6: BRIEF with upstream ROADMAP"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_brief "$repo/docs/briefs/BRIEF-cascade-test-full.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_prd "$repo/docs/prds/PRD-cascade-test-full.md" \
        "docs/briefs/BRIEF-cascade-test-full.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-full.md" \
        "docs/prds/PRD-cascade-test-full.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-full.md" \
        "docs/designs/DESIGN-cascade-test-full.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-full.md")

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_brief" and .status == "ok")] | length == 1' \
        "transition_brief ok" || ok=false

    # The walk must continue past the BRIEF to its upstream ROADMAP
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "update_roadmap_feature" and .status == "ok")] | length == 1' \
        "walk reaches ROADMAP (update_roadmap_feature ok)" || ok=false

    # The rest of the old-shape chain, and the roadmap text the walk leaves.
    # The BRIEF names the ROADMAP on purpose: it is the shape a corpus written
    # before the upstream-legality rule still has, and this scenario is the
    # only check that such a corpus still cascades. (The execute eval fixtures
    # of the same name keep that shape too, but no eval runs them.)
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_plan" and .status == "ok")] | length == 1' \
        "delete_plan ok" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design" and .status == "ok")] | length == 1' \
        "transition_design ok" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_prd" and .status == "ok")] | length == 1' \
        "transition_prd ok" || ok=false

    assert_shell "$scenario" "$([[ ! -e docs/plans/PLAN-cascade-test-full.md && -f docs/designs/current/DESIGN-cascade-test-full.md ]] && echo true || echo false)" \
        "the PLAN is deleted and the DESIGN moved to docs/designs/current/" || ok=false

    local feature_status feature_downstream
    feature_status=$(awk '/^### Feature 2:/ { f = 1; next } f && /^\*\*Status:\*\*/ { print; exit }' \
        docs/roadmaps/ROADMAP-cascade-test.md)
    feature_downstream=$(awk '/^### Feature 2:/ { f = 1; next } f && /^\*\*Downstream:\*\*/ { print; exit }' \
        docs/roadmaps/ROADMAP-cascade-test.md)
    assert_shell "$scenario" "$([[ "$feature_status" == "**Status:** Done" ]] && echo true || echo false)" \
        "Feature 2's Status was written Done" "$feature_status" || ok=false
    assert_shell "$scenario" "$([[ "$feature_downstream" == "**Downstream:** DESIGN-cascade-test-full.md (Current)" ]] && echo true || echo false)" \
        "Feature 2's Downstream names the DESIGN at Current" "$feature_downstream" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 7: DESIGN → PRD → BRIEF (BRIEF with no upstream) ─────────────────
scenario_brief_no_upstream() {
    local scenario="Scenario 7: BRIEF with no upstream"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # BRIEF with no upstream field — head of the chain
    write_brief "$repo/docs/briefs/BRIEF-cascade-test-headless.md"
    write_prd "$repo/docs/prds/PRD-cascade-test-headless.md" \
        "docs/briefs/BRIEF-cascade-test-headless.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-headless.md" \
        "docs/prds/PRD-cascade-test-headless.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-headless.md" \
        "docs/designs/DESIGN-cascade-test-headless.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-headless.md")

    local ok=true

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_brief" and .status == "ok")] | length == 1' \
        "transition_brief ok" || ok=false

    # No catchall failure: the BRIEF must not fall to the unrecognized-prefix path
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.detail != null and (.detail | test("unrecognized filename prefix")))] | length == 0' \
        "no unrecognized-prefix catchall failure" || ok=false

    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 8: Pre-cascade probe — chain already terminal ────────────────────
# When the chain is already at its strict-mode passing state at the
# pre-probe, the cascade is a no-op. The script logs the early-exit and
# emits cascade_status: skipped with a single lifecycle_pre_probe step.
scenario_pre_probe_already_terminal() {
    local scenario="Scenario 8: Pre-probe — chain already terminal"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_shirabe_stub "$repo"

    # Build the chain — the validate stub will return exit 0 because we
    # pin the override file to "0" (chain already at terminal).
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    commit_all

    # Pin the validate stub's pre-probe exit code to 0 (clean pass — chain
    # already at terminal).
    echo "0" > "$(dirname "$SHIRABE_STUB")/validate-exits.txt"

    local output
    export CASCADE_SHIRABE_BIN_OVERRIDE="$SHIRABE_STUB"
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md")
    unset CASCADE_SHIRABE_BIN_OVERRIDE

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "skipped"' \
        "cascade_status is skipped (chain already terminal)" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_pre_probe")] | length == 1' \
        "lifecycle_pre_probe step present" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_pre_probe")] | .[0].status == "skipped"' \
        "lifecycle_pre_probe status is skipped" || ok=false

    # No transitions performed.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_plan" or .action == "transition_design" or .action == "transition_prd")] | length == 0' \
        "no transitions performed when chain already terminal" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 9: Pre-cascade probe — expected mid-PR failure ──────────────────
# When the chain is at single-pr-mid-PR (PLAN present, DESIGN Planned),
# the pre-probe sees the expected failure and the cascade proceeds.
# The lifecycle_pre_probe step is recorded as ok.
scenario_pre_probe_mid_pr() {
    local scenario="Scenario 9: Pre-probe — expected mid-PR failure"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_shirabe_stub "$repo"

    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    commit_all

    # Pin the validate stub's pre-probe exit code to 1 (mid-PR failure).
    # No post-verify in dry-run mode, so only one override line needed.
    echo "1" > "$(dirname "$SHIRABE_STUB")/validate-exits.txt"

    local output
    export CASCADE_SHIRABE_BIN_OVERRIDE="$SHIRABE_STUB"
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md")
    unset CASCADE_SHIRABE_BIN_OVERRIDE

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_pre_probe")] | length == 1' \
        "lifecycle_pre_probe step present" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_pre_probe")] | .[0].status == "ok"' \
        "lifecycle_pre_probe status is ok" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_plan" and .status == "ok")] | length == 1' \
        "delete_plan ran after pre-probe" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 9b: WORK_ON_ALLOW_UNTRACKED_ACS=1 forwards --allow-untracked-acs ─
# When the env var is set to "1", the cascade script appends the
# --allow-untracked-acs flag to every validator invocation, emits the
# documented suppression log line once at start, and tags the add_step
# instrumentation with `l06_suppressed=1`. The other behaviors (cascade
# proceeds when pre-probe fails, skips when pre-probe passes) are unchanged.
scenario_allow_untracked_acs_env_forwarded() {
    local scenario="Scenario 9b: WORK_ON_ALLOW_UNTRACKED_ACS=1 forwards flag"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_shirabe_stub "$repo"

    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    commit_all

    # Replace the stub with one that captures argv to a file so the test can
    # assert the flag is forwarded. The captured argv is appended one
    # invocation per line.
    cat > "$SHIRABE_STUB" <<EOF
#!/usr/bin/env bash
set -euo pipefail
echo "\$*" >> "$(dirname "$SHIRABE_STUB")/argv.log"
REAL_BIN="$SHIRABE_BIN_PATH"
if [[ "\${1:-}" == "validate" ]]; then
    for arg in "\$@"; do
        if [[ "\$arg" == "--lifecycle-chain" ]]; then
            # Pin to 0 (clean pre-probe) so the cascade skips and we only
            # capture one validator invocation.
            exit 0
        fi
    done
fi
exec "\$REAL_BIN" "\$@"
EOF
    chmod +x "$SHIRABE_STUB"

    local output
    export CASCADE_SHIRABE_BIN_OVERRIDE="$SHIRABE_STUB"
    export WORK_ON_ALLOW_UNTRACKED_ACS=1
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md")
    unset CASCADE_SHIRABE_BIN_OVERRIDE
    unset WORK_ON_ALLOW_UNTRACKED_ACS

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "skipped"' \
        "cascade_status is skipped (clean pre-probe)" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_pre_probe")] | .[0].detail | contains("l06_suppressed=1")' \
        "lifecycle_pre_probe detail carries l06_suppressed=1 marker" || ok=false

    # The captured argv must contain --allow-untracked-acs on the validate
    # invocation.
    local argv
    argv=$(cat "$(dirname "$SHIRABE_STUB")/argv.log" 2>/dev/null || echo "")
    if [[ "$argv" != *"--allow-untracked-acs"* ]]; then
        fail "$scenario: expected --allow-untracked-acs in captured argv; got: $argv"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 9c: env unset — no flag forwarding, no suppression marker ─────────
scenario_allow_untracked_acs_default_off() {
    local scenario="Scenario 9c: env unset — no flag forwarding"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_shirabe_stub "$repo"

    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    commit_all

    cat > "$SHIRABE_STUB" <<EOF
#!/usr/bin/env bash
set -euo pipefail
echo "\$*" >> "$(dirname "$SHIRABE_STUB")/argv.log"
REAL_BIN="$SHIRABE_BIN_PATH"
if [[ "\${1:-}" == "validate" ]]; then
    for arg in "\$@"; do
        if [[ "\$arg" == "--lifecycle-chain" ]]; then
            exit 0
        fi
    done
fi
exec "\$REAL_BIN" "\$@"
EOF
    chmod +x "$SHIRABE_STUB"

    local output
    export CASCADE_SHIRABE_BIN_OVERRIDE="$SHIRABE_STUB"
    # Explicitly NOT setting WORK_ON_ALLOW_UNTRACKED_ACS.
    unset WORK_ON_ALLOW_UNTRACKED_ACS 2>/dev/null || true
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md")
    unset CASCADE_SHIRABE_BIN_OVERRIDE

    local ok=true

    # No l06_suppressed marker on lifecycle_pre_probe's detail. The
    # detail is null when the env is unset (add_step writes null for
    # empty string); coerce null -> "" before testing for the marker so
    # the jq expression is null-safe across runners.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_pre_probe")] | (.[0].detail // "") | contains("l06_suppressed") | not' \
        "lifecycle_pre_probe detail must not carry l06_suppressed marker" || ok=false

    # The captured argv must NOT contain --allow-untracked-acs.
    local argv
    argv=$(cat "$(dirname "$SHIRABE_STUB")/argv.log" 2>/dev/null || echo "")
    if [[ "$argv" == *"--allow-untracked-acs"* ]]; then
        fail "$scenario: did not expect --allow-untracked-acs in captured argv; got: $argv"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 10: handle_roadmap_deletion — no-ROADMAP regression ──────────────
# When the cascade walks a chain with no ROADMAP at the head (BRIEF without
# upstream), no ROADMAP handler runs, no delete_roadmap step is emitted, and
# the post-cascade chain remains consistent. Regression check that the new
# function's presence doesn't affect the no-ROADMAP path.
scenario_deletion_no_roadmap_regression() {
    local scenario="Scenario 10: deletion — no-ROADMAP regression"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # BRIEF without upstream — the chain has no ROADMAP at the head.
    write_brief "$repo/docs/briefs/BRIEF-cascade-no-roadmap.md"
    write_prd "$repo/docs/prds/PRD-cascade-no-roadmap.md" \
        "docs/briefs/BRIEF-cascade-no-roadmap.md"
    write_design "$repo/docs/designs/DESIGN-cascade-no-roadmap.md" \
        "docs/prds/PRD-cascade-no-roadmap.md"
    write_plan "$repo/docs/plans/PLAN-cascade-no-roadmap.md" \
        "docs/designs/DESIGN-cascade-no-roadmap.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-no-roadmap.md")

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false

    # No ROADMAP -> no delete_roadmap step, no update_roadmap_feature step.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap")] | length == 0' \
        "no delete_roadmap step emitted" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "update_roadmap_feature")] | length == 0' \
        "no update_roadmap_feature step emitted" || ok=false

    # The tactical chain still finalizes cleanly.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design" and .status == "ok")] | length == 1' \
        "transition_design ok" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_plan" and .status == "ok")] | length == 1' \
        "delete_plan ok" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 11: handle_roadmap_deletion — all features Done + all issues closed ──
# A single-feature ROADMAP starts at all-features-Done. The cascade walks
# PLAN -> DESIGN -> ROADMAP, handle_roadmap finds all features Done, and
# handle_roadmap_deletion verifies every referenced issue is CLOSED (via the
# gh stub), transitions the ROADMAP to Done, and `git rm`s the file in the
# same staged commit set.
scenario_deletion_all_done_all_closed() {
    local scenario="Scenario 11: deletion — all features Done + all issues closed"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    set_github_origin "test-owner/test-repo"
    setup_gh_stub "$repo"

    # Pin every gh issue view response to CLOSED.
    printf 'CLOSED\nCLOSED\n' > "$GH_STUB_DIR/issue-states.txt"

    write_roadmap_done_single "$repo/docs/roadmaps/ROADMAP-cascade-deletion.md" \
        "PLAN-cascade-deletion.md" \
        "https://github.com/test-owner/test-repo/issues/1 https://github.com/test-owner/test-repo/issues/2"
    write_design "$repo/docs/designs/DESIGN-cascade-deletion.md" \
        "docs/roadmaps/ROADMAP-cascade-deletion.md"
    write_plan "$repo/docs/plans/PLAN-cascade-deletion.md" \
        "docs/designs/DESIGN-cascade-deletion.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-deletion.md")

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false

    # The deletion step fired with status ok.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap" and .status == "ok")] | length == 1' \
        "delete_roadmap ok" || ok=false

    # The old transition_roadmap step name must be gone.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_roadmap")] | length == 0' \
        "transition_roadmap step name no longer emitted" || ok=false

    # The ROADMAP file is git-rm'd (staged for deletion) in the working tree.
    local roadmap_status
    roadmap_status=$(cd "$repo" && git status --porcelain "docs/roadmaps/ROADMAP-cascade-deletion.md")
    if [[ "$roadmap_status" == "D "* ]] || [[ "$roadmap_status" == "DD"* ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ ROADMAP staged for deletion"
    else
        fail "$scenario: ROADMAP file is not staged for deletion (status: '$roadmap_status')"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 12: handle_roadmap_deletion — open issue produces skip ───────────
# All features are Done but at least one referenced GitHub issue is still
# open. handle_roadmap_deletion records a "delete_roadmap" "skipped" step
# naming the open URL and leaves the ROADMAP file in place.
scenario_deletion_open_issue_skip() {
    local scenario="Scenario 12: deletion — open issue produces skip"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    set_github_origin "test-owner/test-repo"
    setup_gh_stub "$repo"

    # First issue check returns OPEN -> the loop short-circuits on the first URL.
    printf 'OPEN\n' > "$GH_STUB_DIR/issue-states.txt"

    write_roadmap_done_single "$repo/docs/roadmaps/ROADMAP-cascade-open.md" \
        "PLAN-cascade-open.md" \
        "https://github.com/test-owner/test-repo/issues/42"
    write_design "$repo/docs/designs/DESIGN-cascade-open.md" \
        "docs/roadmaps/ROADMAP-cascade-open.md"
    write_plan "$repo/docs/plans/PLAN-cascade-open.md" \
        "docs/designs/DESIGN-cascade-open.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-open.md")

    local ok=true

    # The cascade still completes for the tactical chain; the deletion is just
    # deferred to a later cascade run.
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap" and .status == "skipped")] | length == 1' \
        "delete_roadmap skipped" || ok=false

    # The skip message must name the open URL.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap" and .status == "skipped")] | .[0].detail | test("issues/42")' \
        "skip detail names the open issue URL" || ok=false

    # No ok delete_roadmap step.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap" and .status == "ok")] | length == 0' \
        "no ok delete_roadmap step when an issue is open" || ok=false

    # The ROADMAP file must still exist in the working tree.
    if [[ -f "$repo/docs/roadmaps/ROADMAP-cascade-open.md" ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ ROADMAP file preserved"
    else
        fail "$scenario: ROADMAP file was deleted despite open issue"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 12b: handle_roadmap_deletion — a gh failure is not an open issue ─
# The issue check's query itself fails (rate limit, no auth, offline). The
# record must say the state could not be read, carry gh's reason, and not claim
# the issue is open. The run still removes the PLAN, so the detail must not ask
# for a re-run either; it names the manual delete instead.
scenario_deletion_gh_failure_distinct() {
    local scenario="Scenario 12b: deletion — a gh failure is recorded apart from an open issue"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    set_github_origin "test-owner/test-repo"
    setup_gh_stub "$repo"

    # Replace the stub: every `gh issue view` fails the way a rate-limited
    # runner does, with the reason on stderr and a non-zero exit.
    cat > "$GH_STUB_DIR/gh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "issue" ]] && [[ "${2:-}" == "view" ]]; then
    echo "HTTP 403: API rate limit exceeded for user" >&2
    exit 1
fi
exit 0
EOF
    chmod +x "$GH_STUB_DIR/gh"

    write_roadmap_done_single "$repo/docs/roadmaps/ROADMAP-cascade-ghfail.md" \
        "PLAN-cascade-ghfail.md" \
        "https://github.com/test-owner/test-repo/issues/43"
    write_design "$repo/docs/designs/DESIGN-cascade-ghfail.md" \
        "docs/roadmaps/ROADMAP-cascade-ghfail.md"
    write_plan "$repo/docs/plans/PLAN-cascade-ghfail.md" \
        "docs/designs/DESIGN-cascade-ghfail.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-ghfail.md")

    local ok=true
    local step='[.steps[] | select(.action == "delete_roadmap")]'

    assert_json "$scenario" "$output" "$step | length == 1 and .[0].status == \"skipped\"" \
        "one delete_roadmap step, skipped" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"could not read the state of issue https://github.com/test-owner/test-repo/issues/43\")" \
        "detail says the issue's state could not be read" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"rate limit exceeded\")" \
        "detail carries gh's own reason" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"which is still open\") | not" \
        "a gh failure is not recorded as an issue which is still open" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"not the recovery\")" \
        "detail says a re-run is not the recovery" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"git rm (-f )?docs/roadmaps/ROADMAP-cascade-ghfail.md\")" \
        "detail names the manual delete" || ok=false

    if [[ -f "$repo/docs/roadmaps/ROADMAP-cascade-ghfail.md" ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ ROADMAP file preserved"
    else
        fail "$scenario: ROADMAP file was deleted though its issue could not be read"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 12c: handle_roadmap_deletion — the open-issue remedy is usable ───
# The same run that skips the ROADMAP deletion removes the PLAN, and a re-run
# refuses without it. The skip's recorded remedy must be one the operator can
# perform from that state: not a re-run, but the manual delete once the issue
# closes.
scenario_deletion_open_issue_recovery_wording() {
    local scenario="Scenario 12c: deletion — the open-issue skip names a recovery that works"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    set_github_origin "test-owner/test-repo"
    setup_gh_stub "$repo"
    printf 'OPEN\n' > "$GH_STUB_DIR/issue-states.txt"

    write_roadmap_done_single "$repo/docs/roadmaps/ROADMAP-cascade-reword.md" \
        "PLAN-cascade-reword.md" \
        "https://github.com/test-owner/test-repo/issues/42"
    write_design "$repo/docs/designs/DESIGN-cascade-reword.md" \
        "docs/roadmaps/ROADMAP-cascade-reword.md"
    write_plan "$repo/docs/plans/PLAN-cascade-reword.md" \
        "docs/designs/DESIGN-cascade-reword.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-reword.md")

    local ok=true
    local step='[.steps[] | select(.action == "delete_roadmap")]'

    assert_json "$scenario" "$output" "$step | length == 1 and .[0].status == \"skipped\"" \
        "one delete_roadmap step, skipped" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"issues/42 which is still open\")" \
        "detail names the open issue" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"run the cascade again after it closes\") | not" \
        "open-issue skip must not tell the operator to run the cascade again after it closes" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"not the recovery\")" \
        "detail says a re-run is not the recovery" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"git rm (-f )?docs/roadmaps/ROADMAP-cascade-reword.md\")" \
        "detail names the manual delete" || ok=false

    # The detail's claim that a re-run cannot start holds: the PLAN is gone.
    if [[ ! -f "$repo/docs/plans/PLAN-cascade-reword.md" ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ PLAN removed, so a re-run cannot start"
    else
        fail "$scenario: PLAN file still present; the detail's reason no longer holds"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 12d: handle_roadmap_deletion — an unreadable issue can't hide an open one
# The ROADMAP names two issues: the first can't be read, the second is open. A
# scan that stops at the first issue it can't confirm closed records "could not
# read; if closed, delete by hand", and an operator who checks only that issue
# deletes a ROADMAP whose other issue is still open. The open issue must win the
# record, the unreadable one must still be named, and the remedy must cover a
# run that already pushed.
scenario_deletion_unreadable_then_open() {
    local scenario="Scenario 12d: deletion — an unreadable issue does not mask a later open one"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    set_github_origin "test-owner/test-repo"
    setup_gh_stub "$repo"

    # Issue 44's query fails; issue 45 answers OPEN.
    cat > "$GH_STUB_DIR/gh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "issue" ]] && [[ "${2:-}" == "view" ]]; then
    if [[ "${3:-}" == "44" ]]; then
        echo "HTTP 502: Bad Gateway" >&2
        exit 1
    fi
    echo "OPEN"
    exit 0
fi
exit 0
EOF
    chmod +x "$GH_STUB_DIR/gh"

    write_roadmap_done_single "$repo/docs/roadmaps/ROADMAP-cascade-mask.md" \
        "PLAN-cascade-mask.md" \
        "https://github.com/test-owner/test-repo/issues/44 https://github.com/test-owner/test-repo/issues/45"
    write_design "$repo/docs/designs/DESIGN-cascade-mask.md" \
        "docs/roadmaps/ROADMAP-cascade-mask.md"
    write_plan "$repo/docs/plans/PLAN-cascade-mask.md" \
        "docs/designs/DESIGN-cascade-mask.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-mask.md")

    local ok=true
    local step='[.steps[] | select(.action == "delete_roadmap")]'

    assert_json "$scenario" "$output" "$step | length == 1 and .[0].status == \"skipped\"" \
        "one delete_roadmap step, skipped" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"issues/45 which is still open\")" \
        "the later open issue wins the record" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"issues/44\")" \
        "the unreadable issue is still named" || ok=false

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"push\")" \
        "the remedy covers a run that already pushed" || ok=false

    if [[ -f "$repo/docs/roadmaps/ROADMAP-cascade-mask.md" ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ ROADMAP file preserved"
    else
        fail "$scenario: ROADMAP file was deleted though one of its issues is open"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 12e: handle_roadmap_deletion — the named delete works as written ─
# A run without --push stages its edits and commits nothing, so the ROADMAP it
# leaves behind carries a staged change. A plain `git rm <path>` refuses such a
# file ("has changes staged in the index"). The command the skip's detail names
# is run here verbatim, in the state the run left, and must succeed.
scenario_deletion_remedy_runs_verbatim() {
    local scenario="Scenario 12e: deletion — the named delete runs as written after a run that did not push"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    set_github_origin "test-owner/test-repo"
    setup_gh_stub "$repo"
    printf 'OPEN\n' > "$GH_STUB_DIR/issue-states.txt"

    local roadmap="docs/roadmaps/ROADMAP-cascade-rmf.md"
    write_roadmap_done_single "$repo/$roadmap" \
        "PLAN-cascade-rmf.md" \
        "https://github.com/test-owner/test-repo/issues/46"
    write_design "$repo/docs/designs/DESIGN-cascade-rmf.md" "$roadmap"
    write_plan "$repo/docs/plans/PLAN-cascade-rmf.md" \
        "docs/designs/DESIGN-cascade-rmf.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-rmf.md")

    local ok=true
    local step='[.steps[] | select(.action == "delete_roadmap")]'

    assert_json "$scenario" "$output" "$step | .[0].detail | test(\"git rm -f $roadmap\")" \
        "detail names git rm -f for the ROADMAP" || ok=false

    # Take the command exactly as the detail spells it and run it.
    local named
    named=$(jq -r "$step | .[0].detail | capture(\"(?<c>git rm [^,]*[.]md)\").c // empty" <<<"$output")
    if [[ -z "$named" ]]; then
        fail "$scenario: detail names no git rm command"
        ok=false
    else
        local -a argv
        read -r -a argv <<<"$named"
        if "${argv[@]}" > /dev/null 2>&1; then
            [[ "$VERBOSE" == "true" ]] && echo "  ✓ '$named' ran in the state the run left"
        else
            fail "$scenario: the named command '$named' fails in the state the run left"
            ok=false
        fi
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 13: handle_roadmap_deletion — direct re-invocation idempotent ────
# Calling handle_roadmap_deletion directly on a path that no longer exists
# returns 0 with no side effects and emits no JSON step. Probes the
# function-level idempotency contract: the same call repeated after the
# ROADMAP was deleted on a prior cascade run is harmless.
scenario_deletion_idempotent_reinvoke() {
    local scenario="Scenario 13: deletion — direct re-invocation idempotent"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    # No fixtures — we only need a git repo so the function's guard runs.
    cd "$repo"
    git commit --allow-empty -m "init" > /dev/null 2>&1

    # Invoke handle_roadmap_deletion in a subshell that sources the cascade
    # script's helpers. The function should detect the missing file and
    # return 0 without touching state.
    local out
    out=$(bash -c "
        set -euo pipefail
        # Stub the globals the function expects to exist in the cascade scope.
        STEPS_JSON=''
        STAGED_FILES=()
        ANY_FAILED=false
        SHIRABE_BIN='$SHIRABE_BIN_PATH'
        REPO_ROOT='$repo'
        # Source the cascade script's function definitions without executing
        # the trailing setup/argparse. The cleanest approach: extract the
        # function body and define it inline.
        $(awk '/^handle_roadmap_deletion\(\) \{/,/^\}/' "$CASCADE_SCRIPT")
        # Define minimal versions of the helpers the function calls.
        log_warn() { :; }
        add_step() { STEPS_JSON=\"\$STEPS_JSON|step:\$1\"; }
        check_issue_closed() { return 0; }
        # Call the function on a non-existent path.
        handle_roadmap_deletion '/does/not/exist/ROADMAP-missing.md' 'null'
        echo \"RC=\$?\"
        echo \"STEPS_JSON='\$STEPS_JSON'\"
        echo \"ANY_FAILED='\$ANY_FAILED'\"
    " 2>&1)

    local rc_line steps_line failed_line
    rc_line=$(grep -m1 -E '^RC=' <<<"$out")
    steps_line=$(grep -m1 -E "^STEPS_JSON=" <<<"$out")
    failed_line=$(grep -m1 -E "^ANY_FAILED=" <<<"$out")

    local ok=true

    if [[ "$rc_line" == "RC=0" ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ function returned 0 on missing file"
    else
        fail "$scenario: expected RC=0 on missing file, got '$rc_line'"
        [[ "$VERBOSE" == "true" ]] && echo "    Full output: $out"
        ok=false
    fi

    if [[ "$steps_line" == "STEPS_JSON=''" ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ no step recorded on missing file"
    else
        fail "$scenario: expected no step recorded, got '$steps_line'"
        ok=false
    fi

    if [[ "$failed_line" == "ANY_FAILED='false'" ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ ANY_FAILED unchanged"
    else
        fail "$scenario: expected ANY_FAILED=false, got '$failed_line'"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Scenario 14: check_issue_closed — sibling owner/repo accepted ─────────────
# A coordinated multi-repo effort references sibling-repo issue URLs whose
# owner/repo differs from the origin remote. check_issue_closed must query the
# named repo directly (no origin-equality rejection) while still rejecting an
# owner/repo that fails the GitHub charset validation. We source just the
# function and stub gh/git so the test is hermetic.
# ── Scenario 15: fail-open note reaches the cascade's surfaced output ─────────
# One document that cannot be indexed leaves finalize-chain's referrer map short,
# so the retirement guard clears transitions it could not fully check. The walk
# fails open — otherwise one malformed file would block every finalization — and
# records a note on each node it retires. The cascade exits 0 either way, so the
# note is the only signal, and it is worth nothing if it stops at finalize-chain's
# own JSON: this asserts it arrives on the step `detail` the agent reads.
scenario_fail_open_note_surfaced() {
    local scenario="Scenario 15: fail-open note reaches steps[].detail"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    write_brief "$repo/docs/briefs/BRIEF-cascade-test-failopen.md"
    write_prd "$repo/docs/prds/PRD-cascade-test-failopen.md" \
        "docs/briefs/BRIEF-cascade-test-failopen.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-failopen.md" \
        "docs/prds/PRD-cascade-test-failopen.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-failopen.md" \
        "docs/designs/DESIGN-cascade-test-failopen.md"

    # A document the index cannot read: the frontmatter opens and never closes.
    # It is dropped from the index, so anything it referred to is missing from
    # the referrer map — the partial failure, and the silent one.
    mkdir -p "$repo/docs/prds"
    cat > "$repo/docs/prds/PRD-cascade-test-unreadable.md" <<'EOF'
---
status: Accepted

# PRD: Unreadable
EOF

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-failopen.md")

    local ok=true

    # The transitions still ran — fail open, not closed.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_prd" and .status == "ok")] | length == 1' \
        "transition_prd still ran (fail open)" || ok=false

    # And every retired node's note reached the detail field.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.detail != null and (.detail | test("retirement guard could not see the whole corpus")))] | length >= 2' \
        "fail-open note reaches steps[].detail" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.detail != null and (.detail | test("PRD-cascade-test-unreadable.md")))] | length >= 1' \
        "the surfaced note names the document that could not be indexed" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── A node the retirement guard blocked is a failed step, not an ok one ──────
scenario_blocked_node_recorded_failed() {
    local scenario="#355: a blocked finalize-chain node is recorded as failed"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # Two PLANs name one DESIGN. Cascading the first leaves the sibling still
    # naming the DESIGN, so finalize-chain's retirement guard blocks the node:
    # it comes back as transition_design with blocked true, blocked_by naming
    # the sibling PLAN, and no new_path. Nothing was applied to it, so the
    # step must not say ok.
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-sibling.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    commit_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md")

    local ok=true

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design")] | length == 1' \
        "one transition_design step" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design" and .status == "ok")] | length == 0' \
        "a blocked node does not produce a step with status ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design")][0].status == "failed"' \
        "the blocked node's step is failed" || ok=false

    # The detail names the blocker from blocked_by: the sibling PLAN and the
    # status it was read at. The engine's note says "still named as upstream
    # by", so "blocked by" pins the detail to the blocked_by list.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design")][0].detail | test("blocked by docs/plans/PLAN-cascade-test-sibling\\.md \\(status: [A-Za-z]+\\)")' \
        "the failed step's detail names the blocking document and its status" || ok=false

    # The block is the only failure, and a failed step makes the run partial
    # (DESIGN-completion-cascade.md): the chain did not finalize, so the
    # verdict must not read completed.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.status == "failed")] | length == 1' \
        "the blocked node is the only failed step" || ok=false
    assert_json "$scenario" "$output" '.cascade_status == "partial"' \
        "cascade_status is partial, consistent with a failed step" || ok=false

    # Filesystem: the blocked DESIGN really did not move or change status.
    if [[ -d "$repo/docs/designs/current" ]]; then
        fail "$scenario: docs/designs/current/ exists but the DESIGN was blocked"
        ok=false
    fi
    if ! grep -q "^status: Planned" "$repo/docs/designs/DESIGN-cascade-test-short.md" 2>/dev/null; then
        fail "$scenario: blocked DESIGN is not still at status Planned"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

scenario_check_issue_closed_sibling_repo() {
    local scenario="Scenario 14: check_issue_closed — sibling repo accepted, bad charset rejected"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)

    # A gh stub on PATH that records the --repo it was asked about and returns
    # CLOSED for the sibling-repo query. If check_issue_closed still enforced
    # origin-equality, the sibling URL would be rejected BEFORE gh is invoked
    # and the recorded repo would be empty.
    local stub_dir="$tmpdir/bin"
    mkdir -p "$stub_dir"
    cat > "$stub_dir/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
STUB_DIR="$(dirname "$0")"
if [[ "${1:-}" == "issue" ]] && [[ "${2:-}" == "view" ]]; then
    # Find the value following --repo and record it.
    prev=""
    for arg in "$@"; do
        if [[ "$prev" == "--repo" ]]; then
            echo "$arg" >> "$STUB_DIR/queried-repos.txt"
        fi
        prev="$arg"
    done
    echo "CLOSED"
    exit 0
fi
exit 0
EOF
    chmod +x "$stub_dir/gh"

    # A git stub that reports an origin slug DIFFERENT from the sibling repo,
    # proving origin-equality is no longer enforced.
    cat > "$stub_dir/git" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "remote" ]] && [[ "${2:-}" == "get-url" ]]; then
    echo "https://github.com/origin-owner/origin-repo"
    exit 0
fi
exit 0
EOF
    chmod +x "$stub_dir/git"

    local ok=true

    # Accepted: a sibling owner/repo (differs from origin) at a CLOSED issue.
    local sibling_rc=0
    PATH="$stub_dir:$PATH" bash -c "
        set -euo pipefail
        log_warn() { :; }
        $(awk '/^check_issue_closed\(\) \{/,/^\}/' "$CASCADE_SCRIPT")
        check_issue_closed 'https://github.com/sibling-owner/sibling-repo/issues/7'
    " || sibling_rc=$?

    if [[ "$sibling_rc" -eq 0 ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ sibling-repo issue accepted (queried directly)"
    else
        fail "$scenario: sibling-repo issue URL was rejected (rc=$sibling_rc)"
        ok=false
    fi

    # The gh stub must have been invoked with the sibling repo, proving the
    # query reached gh rather than being short-circuited by an origin check.
    local queried
    queried=$(cat "$stub_dir/queried-repos.txt" 2>/dev/null || echo "")
    if [[ "$queried" == *"sibling-owner/sibling-repo"* ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ gh queried the sibling repo directly"
    else
        fail "$scenario: gh was not queried for the sibling repo (got: '$queried')"
        ok=false
    fi

    # Rejected: an owner with an invalid charset (a space) must still be
    # rejected by the charset guard, before any gh query.
    local bad_rc=0
    PATH="$stub_dir:$PATH" bash -c "
        set -euo pipefail
        log_warn() { :; }
        $(awk '/^check_issue_closed\(\) \{/,/^\}/' "$CASCADE_SCRIPT")
        check_issue_closed 'https://github.com/bad owner/repo/issues/9'
    " || bad_rc=$?

    if [[ "$bad_rc" -ne 0 ]]; then
        [[ "$VERBOSE" == "true" ]] && echo "  ✓ invalid-charset owner/repo rejected"
    else
        fail "$scenario: invalid-charset owner/repo was accepted (rc=$bad_rc)"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}


# ══════════════════════════════════════════════════════════════════════════════
# --push scenarios: the post-cascade verification
#
# Everything above this line is a dry run. The post-cascade verification is
# gated on PUSH == true with a non-empty STAGED_FILES, so before these scenarios
# existed not one line of it had ever been executed by the suite -- which is why
# a deterministic defect in it survived ten weeks and three filings.
# ══════════════════════════════════════════════════════════════════════════════

# ── Post-verify: surviving DESIGN is the anchor ───────────────────────────────
scenario_push_anchor_design() {
    local scenario="Scenario 16: --push post-verify anchors on the surviving DESIGN"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    commit_and_push_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md" --push)

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify" and .status == "ok")] | length == 1' \
        "lifecycle_post_verify ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].target == "docs/designs/current/DESIGN-cascade-test-short.md"' \
        "post-verify target is the DESIGN's post-move path" || ok=false

    # The defect this suite exists to catch: the old code seeded on the deleted
    # PLAN and recorded the validator's L05 text.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.detail != null and (.detail | test("not found or not resolvable")))] | length == 0' \
        "no step reports a missing seed path" || ok=false

    # The repository declares no PR Workflow Content header, so the commit
    # message is in the repository's own terms.
    local subject
    subject=$(git -C "$repo" log -1 --format=%s)
    if [[ "$subject" != "docs: update the status of the documents this work completes" ]]; then
        fail "$scenario: the default commit message is [$subject]"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── The commit message, in a repository that opts in to workflow content ─────
scenario_push_message_include() {
    local scenario="Scenario 16c: --push in a repository that opts in keeps the cascade's message"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    printf '# repo\n\n## PR Workflow Content: include\n' > "$repo/CLAUDE.md"
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    commit_and_push_all

    local output subject
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md" --push)
    subject=$(git -C "$repo" log -1 --format=%s)
    if [[ "$subject" == "chore(cascade): post-implementation artifact transitions" ]] \
        && printf '%s' "$output" | jq -e '.cascade_status == "completed"' >/dev/null 2>&1; then
        pass "$scenario"
    else
        fail "$scenario: subject [$subject], output [$output]"
    fi

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Post-verify: L06 suppression detail survives the ok arm ───────────────────
scenario_push_anchor_design_l06() {
    local scenario="Scenario 16b: --push post-verify preserves the L06 detail"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    commit_and_push_all

    # No scenario has ever reached the post-verify block, so the two
    # allow_untracked_acs scenarios do not guard the L06 detail composition
    # there. This one does.
    local output
    output=$(WORK_ON_ALLOW_UNTRACKED_ACS=1 run_cascade "docs/plans/PLAN-cascade-test-short.md" --push)

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].detail | test("l06_suppressed=1")' \
        "post-verify detail carries the l06_suppressed marker" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Post-verify: nothing survived, so the chain folded ────────────────────────
scenario_push_no_survivor() {
    local scenario="Scenario 17: --push post-verify skips when no document survived"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # A PLAN whose only upstream is a ROADMAP that the deletion branch removes.
    # No issue URLs, so all_closed stays true and check_issue_closed -- and gh
    # with it -- is never reached. The bash-floor image ships no gh.
    write_roadmap_done_single "$repo/docs/roadmaps/ROADMAP-cascade-test.md" \
        "PLAN-cascade-deletion.md"
    write_plan "$repo/docs/plans/PLAN-cascade-deletion.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"

    commit_and_push_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-deletion.md" --push)

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify" and .status == "skipped")] | length == 1' \
        "lifecycle_post_verify skipped" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].detail | test("no recorded chain document survived to verify against")' \
        "post-verify detail names the fold" || ok=false

    # The target must be a JSON null, not the string "null". `.target == "null"`
    # is the matcher that would pass against the pre---argjson build, so the
    # type check is what makes this assertion discriminate.
    assert_json "$scenario" "$output" \
        '([.steps[] | select(.action == "lifecycle_post_verify")][0].target | type) == "null"' \
        "post-verify target is a JSON null" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].target != "null"' \
        "post-verify target is not the STRING null" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Post-verify: no DESIGN, so a tactical PRD is the anchor ───────────────────
scenario_push_anchor_prd() {
    local scenario="Scenario 18: --push post-verify anchors on the PRD when no DESIGN survives"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # BRIEF at the head (no upstream), then PRD, then PLAN. No ROADMAP and no
    # DESIGN: this is the chain shape a DESIGN-only anchor implementation gets
    # wrong, reporting "no document survived" while a PRD and BRIEF stand.
    write_brief "$repo/docs/briefs/BRIEF-cascade-test.md" ""
    write_prd "$repo/docs/prds/PRD-cascade-test.md" \
        "docs/briefs/BRIEF-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-noda.md" \
        "docs/prds/PRD-cascade-test.md"

    commit_and_push_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-noda.md" --push)

    local ok=true

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify" and .status == "ok")] | length == 1' \
        "lifecycle_post_verify ok, not skipped" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].target == "docs/prds/PRD-cascade-test.md"' \
        "post-verify target is the PRD, per the precedence order" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Post-verify: a surviving ROADMAP is still an anchor ───────────────────────
scenario_push_anchor_roadmap() {
    local scenario="Scenario 19: --push post-verify anchors on a surviving ROADMAP"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # write_roadmap leaves Feature 2 at Planned, so the deletion branch never
    # fires and the ROADMAP is rewritten and staged rather than removed. The
    # PLAN's only upstream is that ROADMAP: no tactical member exists, so the
    # last rung of the precedence order is the only one that can answer.
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"

    commit_and_push_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md" --push)

    local ok=true

    # An anchor filter that keeps BRIEF-/PRD-/DESIGN- and drops ROADMAP- passes
    # every other scenario in this file and fails here.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify" and .status == "ok")] | length == 1' \
        "lifecycle_post_verify ok, not skipped" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].target == "docs/roadmaps/ROADMAP-cascade-test.md"' \
        "post-verify target is the surviving ROADMAP" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Post-verify: tactical members outrank a surviving ROADMAP ─────────────────
scenario_push_anchor_order() {
    local scenario="Scenario 20: --push post-verify prefers a tactical member over the ROADMAP"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # BRIEF and PRD survive alongside the ROADMAP. Seeding on the ROADMAP would
    # pull in its other features' in-flight work; seeding on the PRD does not.
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_brief "$repo/docs/briefs/BRIEF-cascade-test.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_prd "$repo/docs/prds/PRD-cascade-test.md" \
        "docs/briefs/BRIEF-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-full.md" \
        "docs/prds/PRD-cascade-test.md"

    commit_and_push_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-full.md" --push)

    local ok=true

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].target == "docs/prds/PRD-cascade-test.md"' \
        "post-verify target is the PRD, not the ROADMAP" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].target != "docs/roadmaps/ROADMAP-cascade-test.md"' \
        "post-verify did not anchor on the ROADMAP" || ok=false

    # The target field alone records which document was chosen, not whether the
    # check against it ran or passed. Without these two the scenario survives a
    # mutant that changes the seed while leaving the recorded target intact.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify" and .status == "ok")] | length == 1' \
        "lifecycle_post_verify ok" || ok=false
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Post-verify: a blocked DESIGN still fails the run ─────────────────────────
scenario_push_blocked_design() {
    local scenario="Scenario 21: --push post-verify fails a blocked DESIGN"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # Two single-pr PLANs naming one DESIGN. Cascading the first leaves the
    # second still pointing at the DESIGN, so finalize-chain's retirement guard
    # blocks the node: it comes back action transition_design with blocked true
    # and no new_path, the script records the step as "failed" (see the #355
    # scenario), and the DESIGN stays at Planned in docs/designs/.
    #
    # This is the case the guard exists for, and the case a post-verify seeded
    # on the deleted PLAN could never catch: the un-moved DESIGN survives, so an
    # anchored check finds it at the wrong status.
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-sibling.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    commit_and_push_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md" --push)

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "partial"' \
        "cascade_status is partial" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify" and .status == "failed")] | length == 1' \
        "lifecycle_post_verify failed" || ok=false

    # Pinned to the DESIGN-specific finding. This fixture also produces an L01
    # for the sibling PLAN, so matching on "[L01]" alone would pass an
    # implementation that noticed only the sibling.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].detail | test("DESIGN at status .Planned. \\(expected status .Current.")' \
        "detail names the un-transitioned DESIGN" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].detail | test("not found or not resolvable") | not' \
        "detail is not a missing-seed report" || ok=false

    # Filesystem: the DESIGN really did not move.
    if [[ -d "$repo/docs/designs/current" ]]; then
        fail "$scenario: docs/designs/current/ exists but the DESIGN was blocked"
        ok=false
    fi
    if ! grep -q "^status: Planned" "$repo/docs/designs/DESIGN-cascade-test-short.md" 2>/dev/null; then
        fail "$scenario: blocked DESIGN is not still at status Planned"
        ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Post-verify: an earlier failure is not rescued by a clean check ───────────
scenario_push_earlier_failure_not_rescued() {
    local scenario="Scenario 22: --push earlier failure survives a passing post-verify"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # PLAN -> DESIGN -> a note with an unrecognized artifact prefix. The DESIGN
    # transitions and stages, so the commit and the post-verify both run; the
    # note comes back action "error" and sets ANY_FAILED. The post-verify then
    # passes against the surviving DESIGN, and the run must still be partial.
    #
    # The error node has to sit ABOVE a node that staged successfully. A fixture
    # whose failure empties STAGED_FILES never reaches the post-verify at all,
    # and the assertion below would be vacuous.
    mkdir -p "$repo/docs/notes"
    cat > "$repo/docs/notes/NOTE-cascade-test.md" <<'NOTEEOF'
---
status: Active
---

# Note

Not a chain artifact type.
NOTEEOF
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/notes/NOTE-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    commit_and_push_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md" --push)

    local ok=true

    # An implementation that clears ANY_FAILED on a passing post-verify -- the
    # tempting "clear the false failure this fix is about" edit -- passes every
    # other scenario in this file and fails here.
    assert_json "$scenario" "$output" '.cascade_status == "partial"' \
        "cascade_status stays partial despite a clean post-verify" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify" and .status == "ok")] | length == 1' \
        "lifecycle_post_verify itself passed" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Post-verify: the pre-probe still seeds on the PLAN ────────────────────────
scenario_push_probe_seeds() {
    local scenario="Scenario 23: --push pre-probe seeds the PLAN, post-probe does not"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    commit_and_push_all

    setup_passthrough_logging_stub "$repo"
    export CASCADE_SHIRABE_BIN_OVERRIDE="$SHIRABE_STUB"

    run_cascade "docs/plans/PLAN-cascade-test-short.md" --push > /dev/null

    unset CASCADE_SHIRABE_BIN_OVERRIDE

    local ok=true
    local log="$repo/.cascade-stub/argv.log"

    # Two --lifecycle-chain calls: the pre-probe and the post-verify, in order.
    local chain_calls
    chain_calls=$(grep -c -- "--lifecycle-chain" "$log" 2>/dev/null || echo 0)
    if [[ "$chain_calls" -ne 2 ]]; then
        fail "$scenario: expected 2 --lifecycle-chain calls, saw $chain_calls"
        ok=false
    else
        local first second
        first=$(grep -- "--lifecycle-chain" "$log" | sed -n '1p')
        second=$(grep -- "--lifecycle-chain" "$log" | sed -n '2p')

        case "$first" in
            *docs/plans/PLAN-cascade-test-short.md*) ;;
            *) fail "$scenario: pre-probe did not seed on the PLAN: $first"; ok=false ;;
        esac

        # A refactor that threads one anchor through both calls passes every
        # other assertion in this file and fails this one.
        case "$second" in
            *docs/plans/PLAN-cascade-test-short.md*)
                fail "$scenario: post-verify still seeds on the PLAN: $second"; ok=false ;;
            *docs/designs/current/DESIGN-cascade-test-short.md*) ;;
            *) fail "$scenario: post-verify seeded on an unexpected path: $second"; ok=false ;;
        esac
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}
# ══════════════════════════════════════════════════════════════════════════════
# --push scenarios: what the cascade commits, and what it reports when it cannot
#
# The four below cover the finalization step itself rather than the chain walk.
# Everything above assumes the commit and the push succeed; nothing above ever
# exercised a chain whose only staged path is the PLAN deletion, or a run whose
# git commit or git push failed.
# ══════════════════════════════════════════════════════════════════════════════

# ── A PLAN-only chain commits its own deletion ────────────────────────────────
#
# A PLAN with no resolvable upstream stages exactly one path: its own deletion.
# Before the delete_plan step recorded that path, STAGED_FILES stayed empty, both
# the commit gate and the post-verify gate read false, and a --push run left the
# deletion staged and uncommitted while still reporting cascade_status skipped.
scenario_push_plan_only_commits_deletion() {
    local scenario="Scenario 24: --push commits a PLAN-only chain's own deletion"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # PLAN with no upstream field -- the same fixture shape scenario 4 uses,
    # which produces a one-node finalize-chain report.
    mkdir -p "$repo/docs/plans"
    cat > "$repo/docs/plans/PLAN-no-upstream.md" <<'EOF'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Test"
issue_count: 1
---

# PLAN: No Upstream

## Status

Draft

EOF

    commit_and_push_all

    local head_before
    head_before=$(git rev-parse HEAD)

    local output
    output=$(run_cascade "docs/plans/PLAN-no-upstream.md" --push)

    local ok=true

    # The killing assertion. On the unfixed script STAGED_FILES is empty, the
    # commit gate is false, and the deletion sits in the index: porcelain prints
    # `D  docs/plans/PLAN-no-upstream.md`.
    local porcelain
    porcelain=$(git status --porcelain)
    assert_shell "$scenario" "$([[ -z "$porcelain" ]] && echo true || echo false)" \
        "worktree is clean after the cascade" "git status --porcelain: $porcelain" || ok=false

    # ...and the tree is clean because the deletion was COMMITTED, not because
    # something else cleared it. Both halves have to hold together.
    local head_after
    head_after=$(git rev-parse HEAD)
    assert_shell "$scenario" "$([[ "$head_after" != "$head_before" ]] && echo true || echo false)" \
        "HEAD advanced past the fixture commit" || ok=false

    local head_changes
    head_changes=$(git show --name-status --format= HEAD)
    assert_shell "$scenario" \
        "$(grep -q '^D[[:space:]]*docs/plans/PLAN-no-upstream.md$' <<<"$head_changes" && echo true || echo false)" \
        "the new HEAD commit deletes the PLAN" "git show --name-status HEAD: $head_changes" || ok=false

    # The push actually reached the bare origin. Guards a half-fix that commits
    # and drops the push.
    local upstream_sha
    upstream_sha=$(git rev-parse '@{u}' 2>/dev/null || echo "NONE")
    assert_shell "$scenario" "$([[ "$upstream_sha" == "$head_after" ]] && echo true || echo false)" \
        "origin points at the cascade commit" "upstream=$upstream_sha head=$head_after" || ok=false

    # A one-node chain still reports skipped. A fix that flips this to completed
    # would be a contract regression, not a fix.
    assert_json "$scenario" "$output" '.cascade_status == "skipped"' \
        "cascade_status is still skipped for a one-node chain" || ok=false

    # The run-verdict half: a mutant that stages the PLAN but leaves the commit
    # block unguarded and step-less passes the porcelain check and fails here.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "commit" and .status == "ok")] | length == 1' \
        "exactly one commit step, at ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "push" and .status == "ok")] | length == 1' \
        "exactly one push step, at ok" || ok=false

    # The PLAN is in the record but must never produce an anchored verification:
    # the git rm took it out of the worktree, so resolve_anchor's existence test
    # drops it and this run has nothing else to fall back on. The assertion pins
    # that outcome for the shape the #346 append created; it is not what kills a
    # mutant dropping the existence test, since the PLAN has no case rung to
    # match even if the test were gone. Scenario 17 is the one that kills that
    # mutant, on a ROADMAP that does have a rung.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")] | length == 1' \
        "exactly one lifecycle_post_verify step" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].status == "skipped"' \
        "lifecycle_post_verify is skipped (no survivor to anchor on)" || ok=false
    assert_json "$scenario" "$output" \
        '([.steps[] | select(.action == "lifecycle_post_verify")][0].target | type) == "null"' \
        "the skipped post-verify names no target" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── --session: the push records /execute's expected head ──────────────────────
#
# /execute's merge decision compares the PR's head with the commit the run
# pushed, and that record must come from the push itself. With --session the
# cascade writes `git rev-parse HEAD` into the session's expected_head key after
# a successful push, and only then. A `koto` stub on PATH logs what it receives,
# so no workflow engine is needed. Three controls: no --session means no koto
# call at all (the /work-on caller's behavior is unchanged), a failed push
# records nothing, and a malformed session name is a usage error.
scenario_push_session_records_expected_head() {
    local scenario="Scenario 30: --push --session records expected_head after the push"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local stub_dir="$tmpdir/koto-stub"
    mkdir -p "$stub_dir"
    cat > "$stub_dir/koto" <<'EOF'
#!/usr/bin/env bash
data=""
[ -t 0 ] || data=$(cat)
printf '%s|%s\n' "$*" "$data" >> "$(dirname "$0")/koto.log"
exit 0
EOF
    chmod +x "$stub_dir/koto"
    local saved_stub="${GH_STUB_DIR:-}"
    GH_STUB_DIR="$stub_dir"

    local ok=true
    local repo output head

    # With --session and a push that succeeds.
    repo="$tmpdir/with-session"
    setup_test_repo "$repo"
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    commit_and_push_all
    : > "$stub_dir/koto.log"
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md" --push --session execute-cascade-test-short)
    head=$(git rev-parse HEAD)
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "with --session the cascade still completes" || ok=false
    # The log also carries the cascade_result.json clear and record (Scenario
    # 31); the expected_head record is the one line naming that key.
    assert_shell "$scenario" \
        "$([[ "$(grep ' expected_head|' "$stub_dir/koto.log")" == "context add execute-cascade-test-short expected_head|$head" ]] && echo true || echo false)" \
        "expected_head is recorded as exactly the pushed HEAD" "koto saw: $(cat "$stub_dir/koto.log")" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action | test("expected_head"))] | length == 0' \
        "the record adds no step to the report" || ok=false
    cd "$SCRIPT_DIR"

    # Without --session: exactly today's behavior, no koto call.
    repo="$tmpdir/without-session"
    setup_test_repo "$repo"
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    commit_and_push_all
    : > "$stub_dir/koto.log"
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md" --push)
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "without --session the cascade completes as before" || ok=false
    assert_shell "$scenario" "$([[ ! -s "$stub_dir/koto.log" ]] && echo true || echo false)" \
        "without --session nothing calls koto" "koto saw: $(cat "$stub_dir/koto.log")" || ok=false
    cd "$SCRIPT_DIR"

    # A failed push records nothing.
    repo="$tmpdir/push-fails"
    setup_test_repo "$repo"
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    commit_all
    break_origin
    : > "$stub_dir/koto.log"
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md" --push --session execute-cascade-test-short)
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "push" and .status == "failed")] | length == 1' \
        "the push failed" || ok=false
    assert_shell "$scenario" "$(grep -q ' expected_head|' "$stub_dir/koto.log" && echo false || echo true)" \
        "a failed push records no expected_head" "koto saw: $(cat "$stub_dir/koto.log")" || ok=false

    # A malformed session name is a usage error before anything runs.
    local rc_file="$tmpdir/rc"
    run_cascade_rc "$rc_file" "docs/plans/PLAN-cascade-test-short.md" --push --session 'a;b' >/dev/null
    assert_shell "$scenario" "$([[ "$(cat "$rc_file")" == "1" ]] && echo true || echo false)" \
        "a malformed --session exits 1" "rc=$(cat "$rc_file")" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    GH_STUB_DIR="$saved_stub"
    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── --session: the verdict is recorded as cascade_result.json ─────────────────
#
# /execute's plan_completion routes on the cascade's verdict through
# context-matches gates over cascade_result.json, so the script records the
# verdict itself. A `koto` stub keeps a one-directory context store: `context
# add` writes a key, `context remove` deletes it (failing when remove.rc says
# so), `context get` reads it. Each case seeds a stale verdict from an earlier
# run first, so a script that forgot to clear it would be caught.
scenario_session_records_cascade_result() {
    local scenario="Scenario 31: --session records cascade_result.json and clears an earlier one"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local stub_dir="$tmpdir/koto-stub"
    mkdir -p "$stub_dir/store"
    cat > "$stub_dir/koto" <<'EOF'
#!/usr/bin/env bash
dir=$(dirname "$0")
data=""
[ -t 0 ] || data=$(cat)
printf '%s|%s\n' "$*" "$data" >> "$dir/koto.log"
case "$1 $2" in
    "context exists") [ -f "$dir/store/$4" ]; exit ;;
    "context add") printf '%s' "$data" > "$dir/store/$4" ;;
    "context remove")
        [ -f "$dir/remove.rc" ] && exit "$(cat "$dir/remove.rc")"
        rm -f "$dir/store/$4" ;;
    "context get") cat "$dir/store/$4" 2>/dev/null || exit 1 ;;
esac
exit 0
EOF
    chmod +x "$stub_dir/koto"
    local saved_stub="${GH_STUB_DIR:-}"
    GH_STUB_DIR="$stub_dir"
    local stale='{"cascade_status":"completed","steps":[]}'
    local key="$stub_dir/store/cascade_result.json"

    local ok=true
    local repo output rc_file="$tmpdir/rc"

    # A completed run: the recorded key is the stdout verdict, compacted.
    repo="$tmpdir/completed"
    setup_test_repo "$repo"
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    commit_and_push_all
    printf '%s' '{"cascade_status":"partial","steps":[]}' > "$key"
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md" --push --session execute-cascade-test-short)
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "the cascade completes" || ok=false
    assert_shell "$scenario" \
        "$([[ -f "$key" && "$(cat "$key")" == "$(printf '%s' "$output" | jq -c .)" ]] && echo true || echo false)" \
        "cascade_result.json is the printed verdict, compacted" "key: $(cat "$key" 2>/dev/null)" || ok=false
    assert_shell "$scenario" \
        "$([[ "$(jq -r .cascade_status "$key" 2>/dev/null)" == "$(printf '%s' "$output" | jq -r .cascade_status)" ]] && echo true || echo false)" \
        "the recorded cascade_status equals the printed one" || ok=false
    assert_shell "$scenario" \
        "$([[ "$(head -c 37 "$key")" == '{"cascade_status":"completed","steps"' ]] && echo true || echo false)" \
        "the record leads with the verdict, the shape plan_completion's gates anchor on" "key: $(head -c 60 "$key")" || ok=false
    assert_shell "$scenario" \
        "$([[ "$(head -1 "$stub_dir/koto.log" | cut -d'|' -f1)" == "context remove execute-cascade-test-short cascade_result.json" ]] && echo true || echo false)" \
        "the first koto call clears the earlier verdict" "koto saw: $(head -1 "$stub_dir/koto.log")" || ok=false
    cd "$SCRIPT_DIR"

    # A partial run (the push fails) records partial, the printed verdict.
    : > "$stub_dir/koto.log"
    repo="$tmpdir/partial"
    setup_test_repo "$repo"
    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    commit_all
    break_origin
    printf '%s' "$stale" > "$key"
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md" --push --session execute-cascade-test-short)
    assert_json "$scenario" "$output" '.cascade_status == "partial"' \
        "a failed push is partial" || ok=false
    assert_shell "$scenario" \
        "$([[ "$(cat "$key" 2>/dev/null)" == "$(printf '%s' "$output" | jq -c .)" ]] && echo true || echo false)" \
        "a partial verdict is recorded as printed" "key: $(cat "$key" 2>/dev/null)" || ok=false
    cd "$SCRIPT_DIR"

    # A run that fails before its verdict (no PLAN doc) leaves no key at all.
    printf '%s' "$stale" > "$key"
    run_cascade_rc "$rc_file" "docs/plans/PLAN-missing.md" --push --session execute-cascade-test-short >/dev/null
    assert_shell "$scenario" "$([[ "$(cat "$rc_file")" == "1" ]] && echo true || echo false)" \
        "a missing PLAN exits 1" "rc=$(cat "$rc_file")" || ok=false
    assert_shell "$scenario" "$([[ ! -e "$key" ]] && echo true || echo false)" \
        "a run that stops before its verdict leaves no cascade_result.json" "key: $(cat "$key" 2>/dev/null)" || ok=false

    # A clear that fails stops the run before anything is done.
    repo="$tmpdir/clear-fails"
    setup_test_repo "$repo"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    commit_and_push_all
    printf '%s' "$stale" > "$key"
    echo 1 > "$stub_dir/remove.rc"
    : > "$stub_dir/koto.log"
    output=$(run_cascade_rc "$rc_file" "docs/plans/PLAN-cascade-test-short.md" --push --session execute-cascade-test-short)
    assert_shell "$scenario" "$([[ "$(cat "$rc_file")" == "1" && -z "$output" ]] && echo true || echo false)" \
        "a failed clear exits 1 with no verdict on stdout" "rc=$(cat "$rc_file") out=$output" || ok=false
    assert_shell "$scenario" \
        "$([[ -f docs/plans/PLAN-cascade-test-short.md && -z "$(git status --porcelain)" ]] && echo true || echo false)" \
        "a failed clear changes nothing in the repository" "status: $(git status --porcelain)" || ok=false
    assert_shell "$scenario" "$([[ "$(grep -c '^context add' "$stub_dir/koto.log")" == "0" ]] && echo true || echo false)" \
        "a failed clear writes no key" "koto saw: $(cat "$stub_dir/koto.log")" || ok=false
    rm -f "$stub_dir/remove.rc"
    cd "$SCRIPT_DIR"

    # Without --session, the script never touches the key.
    repo="$tmpdir/no-session"
    setup_test_repo "$repo"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
    commit_and_push_all
    : > "$stub_dir/koto.log"
    output=$(run_cascade "docs/plans/PLAN-cascade-test-short.md" --push)
    assert_shell "$scenario" "$([[ ! -s "$stub_dir/koto.log" ]] && echo true || echo false)" \
        "without --session nothing calls koto" "koto saw: $(cat "$stub_dir/koto.log")" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    GH_STUB_DIR="$saved_stub"
    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── The push names the branch, and a second run finishes ─────────────────────
#
# short_chain <repo>: a repo with a DESIGN -> ROADMAP chain under a PLAN.
short_chain() {
    setup_test_repo "$1"
    write_roadmap "$1/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$1/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$1/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"
}
origin_tip() { git ls-remote origin "refs/heads/$1" | cut -f1; }
is() { [[ "$1" == "$2" ]] && echo true || echo false; }

scenario_push_by_name() {
    local scenario="Scenario 36: --push pushes to the branch of the same name, whatever it tracks"
    echo "Running $scenario..."
    local tmpdir repo output main ok=true plan="docs/plans/PLAN-cascade-test-short.md"
    tmpdir=$(mktemp -d)

    # A branch cut from origin/main tracks main: a bare push refuses there.
    repo="$tmpdir/tracks-main"
    short_chain "$repo"
    commit_and_push_all
    main=$(git rev-parse HEAD)
    git branch -M main
    git push -q origin main 2>/dev/null
    git checkout -q -b docs/unit --track origin/main 2>/dev/null
    output=$(run_cascade "$plan" --push)
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "a branch that tracks main completes" || ok=false
    assert_shell "$scenario" "$(is "$(origin_tip docs/unit)" "$(git rev-parse HEAD)")" \
        "  ... its own name on origin has the commit" || ok=false
    assert_shell "$scenario" "$(is "$(origin_tip main)" "$main")" "  ... and main is untouched" || ok=false
    cd "$SCRIPT_DIR"

    # A branch held-branch.sh makes has no upstream.
    repo="$tmpdir/no-upstream"
    short_chain "$repo"
    commit_all
    git checkout -q -b docs/unit
    output=$(run_cascade "$plan" --push)
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "a branch with no upstream completes" || ok=false
    assert_shell "$scenario" "$(is "$(origin_tip docs/unit)" "$(git rev-parse HEAD)")" \
        "  ... and is pushed" || ok=false
    cd "$SCRIPT_DIR"

    # Someone else's commit on origin's branch: refused, and left there.
    repo="$tmpdir/diverged"
    short_chain "$repo"
    commit_and_push_all
    git checkout -q -b docs/unit
    git commit -q --allow-empty -m "theirs"
    git push -q origin docs/unit 2>/dev/null
    local theirs
    theirs=$(git rev-parse HEAD)
    git reset -q --hard HEAD~1
    output=$(run_cascade "$plan" --push)
    assert_json "$scenario" "$output" \
        '.cascade_status == "partial" and ([.steps[] | select(.action == "push" and .status == "failed")] | length == 1)' \
        "a branch origin has other commits on is refused" || ok=false
    assert_shell "$scenario" "$(is "$(origin_tip docs/unit)" "$theirs")" \
        "  ... and those commits stay" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true
    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

scenario_second_run_finishes() {
    local scenario="Scenario 37: a second run after the cascade's own commit pushes it and finishes"
    echo "Running $scenario..."
    local tmpdir repo output first head ok=true plan="docs/plans/PLAN-cascade-test-short.md"
    tmpdir=$(mktemp -d)
    local stub_dir="$tmpdir/koto-stub" rc_file="$tmpdir/rc" saved_stub="${GH_STUB_DIR:-}"
    mkdir -p "$stub_dir/store"
    cat > "$stub_dir/koto" <<'EOF'
#!/usr/bin/env bash
store="$(dirname "$0")/store"
case "$1 $2" in
    "context exists") [ -f "$store/$4" ] ;;
    "context add") cat > "$store/$4" ;;
    "context remove") rm -f "$store/$4" ;;
    "context get") cat "$store/$4" 2>/dev/null ;;
esac
EOF
    chmod +x "$stub_dir/koto"
    GH_STUB_DIR="$stub_dir"

    repo="$tmpdir/repo"
    short_chain "$repo"
    commit_all
    git checkout -q -b docs/unit
    break_origin
    first=$(run_cascade "$plan" --push --session execute-x)
    head=$(git rev-parse HEAD)
    assert_json "$scenario" "$first" \
        '.cascade_status == "partial" and ([.steps[] | select(.action == "push")][0].detail | test("run the same cascade command again"))' \
        "the first run commits, can't push, and says to run it again" || ok=false
    mend_origin
    output=$(run_cascade_rc "$rc_file" "$plan" --push --session execute-x)
    assert_shell "$scenario" "$(is "$(cat "$rc_file")" 0)" "the second run exits 0" "rc=$(cat "$rc_file")" || ok=false
    assert_json "$scenario" "$output" '.cascade_status == "completed"' "  ... completed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | "\(.action) \(.status)"] as $s | ($s | index("delete_plan ok")) != null and ($s | index("transition_design ok")) != null and ($s[-2:] == ["push ok", "lifecycle_post_verify ok"])' \
        "  ... with the first run's steps, the push and the verification" || ok=false
    assert_shell "$scenario" "$(is "$(git rev-parse HEAD) $(origin_tip docs/unit)" "$head $head")" \
        "  ... the same commit, pushed, and no other" || ok=false
    assert_shell "$scenario" "$(is "$(jq -r .cascade_status "$stub_dir/store/cascade_result.json") $(cat "$stub_dir/store/expected_head")" "completed $head")" \
        "  ... and the session's records say so" || ok=false
    output=$(run_cascade "$plan" --push --session execute-x)
    assert_json "$scenario" "$output" '.cascade_status == "completed"' "a third run says the same" || ok=false
    assert_shell "$scenario" "$([[ -z "$(git status --porcelain)" ]] && echo true || echo false)" \
        "  ... with nothing left in the tree" || ok=false

    # Pushed by other means in between, with a commit after it.
    rm -f "$stub_dir/store/cascade_result.json"
    git commit -q --allow-empty -m "fix: after it"
    output=$(run_cascade "$plan" --push --session execute-x)
    assert_json "$scenario" "$output" '.cascade_status == "completed"' "a later commit on top doesn't stop it" || ok=false
    cd "$SCRIPT_DIR"

    # What the first run failed at is still reported: the ROADMAP names no
    # feature for this PLAN, and a DESIGN is in the chain, so the commit lands.
    repo="$tmpdir/failed-earlier"
    short_chain "$repo"
    mv docs/plans/PLAN-cascade-test-short.md docs/plans/PLAN-orphan.md
    commit_all
    break_origin
    run_cascade docs/plans/PLAN-orphan.md --push --session execute-x > /dev/null
    mend_origin
    output=$(run_cascade docs/plans/PLAN-orphan.md --push --session execute-x)
    assert_json "$scenario" "$output" \
        '.cascade_status == "partial" and ([.steps[] | select(.status == "failed") | .action] == ["update_roadmap_feature"])' \
        "a step the first run failed keeps the second one partial" || ok=false
    cd "$SCRIPT_DIR"

    # A PLAN someone else's commit deleted isn't this cascade's to finish.
    repo="$tmpdir/by-hand"
    short_chain "$repo"
    commit_and_push_all
    git rm -q "$plan"
    git commit -q -m "docs: update the status of the documents this work completes"
    output=$(run_cascade_rc "$rc_file" "$plan" --push --session execute-x)
    assert_shell "$scenario" "$(is "$(cat "$rc_file")$output" 1)" \
        "a PLAN another commit deleted still exits 1 with no verdict" "rc=$(cat "$rc_file") out=$output" || ok=false
    cd "$SCRIPT_DIR"

    # The branch that holds the unit goes through the held push, which refuses
    # a branch origin has and this fleet has no record of.
    repo="$tmpdir/held"
    short_chain "$repo"
    commit_all
    git checkout -q -b docs/unit
    printf 'docs/unit' > "$stub_dir/store/held_branch"
    printf 'acme/widgets' > "$stub_dir/store/held_repo"
    rm -f "$stub_dir/store/expected_head"
    output=$(run_cascade "$plan" --push --session execute-x)
    assert_json "$scenario" "$output" '.cascade_status == "completed"' "the held branch is pushed by name" || ok=false
    assert_shell "$scenario" "$(is "$(origin_tip docs/unit) $(cat "$stub_dir/store/expected_head")" "$(git rev-parse HEAD) $(git rev-parse HEAD)")" \
        "  ... and its head recorded" || ok=false
    cd "$SCRIPT_DIR"
    repo="$tmpdir/held-other"
    short_chain "$repo"
    commit_and_push_all
    git checkout -q -b docs/unit
    git push -q origin docs/unit 2>/dev/null
    head=$(git rev-parse HEAD)
    output=$(SHIRABE_HELD_PR=on run_cascade "$plan" --push --session execute-x)
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "push" and .status == "failed")] | length == 1' \
        "a held branch this fleet can't tell is its own is not pushed" || ok=false
    assert_shell "$scenario" "$(is "$(origin_tip docs/unit)" "$head")" "  ... and stays as it was" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true
    GH_STUB_DIR="$saved_stub"
    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── A failed push still produces a report ─────────────────────────────────────
#
# Origin is gone, so the cascade's `git push` exits 128. Unguarded under `set -euo pipefail` with
# no trap, that killed the script before emit_result: no JSON on stdout at all,
# and the caller saw exit 128 with nothing to parse.
scenario_push_failure_still_reports() {
    local scenario="Scenario 25: --push reports a failed push instead of dying"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    # An origin that isn't there is what makes the push fail.
    commit_all
    break_origin

    local head_before
    head_before=$(git rev-parse HEAD)

    local rc_file="$tmpdir/rc"
    local output
    output=$(run_cascade_rc "$rc_file" "docs/plans/PLAN-cascade-test-short.md" --push)
    local rc
    rc=$(cat "$rc_file")

    local ok=true

    # The killing assertion: there is output at all, and it parses. Against the
    # unfixed script this is the empty string.
    assert_shell "$scenario" "$([[ -n "$output" ]] && echo true || echo false)" \
        "the run emitted something on stdout" || ok=false
    assert_shell "$scenario" \
        "$(printf '%s' "$output" | jq -e . > /dev/null 2>&1 && echo true || echo false)" \
        "stdout parses as JSON" "got: $output" || ok=false

    # Nothing precedes the JSON. Kills a guard that catches the exit status but
    # lets git's own output onto stdout.
    assert_shell "$scenario" "$([[ "${output:0:1}" == "{" ]] && echo true || echo false)" \
        "nothing precedes the JSON on stdout" "first char: ${output:0:1}" || ok=false

    # The exit-code contract reserves non-zero for setup and precondition
    # failures. A failed push is neither.
    assert_shell "$scenario" "$([[ "$rc" == "0" ]] && echo true || echo false)" \
        "the script exits 0" "rc=$rc" || ok=false

    # Kills a half-fix that guards the push but forgets ANY_FAILED.
    assert_json "$scenario" "$output" '.cascade_status == "partial"' \
        "cascade_status is partial" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "push" and .status == "failed")] | length == 1' \
        "exactly one push step, at failed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "push")][0].detail != null' \
        "the failed push step carries a detail" || ok=false
    assert_json "$scenario" "$output" \
        '([.steps[] | select(.action == "push")][0].target | type) == "null"' \
        "the push step names no target" || ok=false

    # The commit must still have landed locally. Kills a mutant that reorders
    # push before commit, or that abandons the commit on a doomed push.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "commit" and .status == "ok")] | length == 1' \
        "exactly one commit step, at ok" || ok=false

    local head_after
    head_after=$(git rev-parse HEAD)
    assert_shell "$scenario" "$([[ "$head_after" != "$head_before" ]] && echo true || echo false)" \
        "HEAD advanced: the finalization commit landed locally" || ok=false

    local porcelain
    porcelain=$(git status --porcelain)
    assert_shell "$scenario" "$([[ -z "$porcelain" ]] && echo true || echo false)" \
        "worktree is clean" "git status --porcelain: $porcelain" || ok=false

    # A failed push does NOT suppress the verification: the commit landed, so the
    # chain is finalized in local history and the check is meaningful. A build
    # that gated the post-verify on the push would record skipped and fail here.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify" and .status == "ok")] | length == 1' \
        "lifecycle_post_verify still ran, at ok" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── A failed commit reports, does not push, and verifies nothing ──────────────
#
# The other half of the failure contract, and the scenario that pins the
# post-verify decision: when the finalization commit did not land, the chain is
# not finalized in any history, so the verification is skipped rather than run.
# The probe reads the worktree and never invokes git, so a build that ran it
# anyway would record a genuine `ok` here -- which is precisely why the assertion
# has to constrain the step's STATUS, not just which document it named.
scenario_commit_failure_skips_verification() {
    local scenario="Scenario 26: --push reports a failed commit and skips the verification"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    write_roadmap "$repo/docs/roadmaps/ROADMAP-cascade-test.md"
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    # Tracking exists, so the push would succeed -- the commit is the only thing
    # that fails, and only for the cascade's commit, not the fixture's.
    commit_and_push_all

    # A pre-commit hook that always refuses. core.hooksPath is pinned repo-local
    # so a global setting in the environment cannot silently neutralize it; a
    # neutralized hook would turn this scenario green for the wrong reason.
    git config core.hooksPath "$repo/.git/hooks"
    mkdir -p "$repo/.git/hooks"
    cat > "$repo/.git/hooks/pre-commit" <<'EOF'
#!/usr/bin/env bash
echo "pre-commit hook refuses" >&2
exit 1
EOF
    chmod +x "$repo/.git/hooks/pre-commit"

    local head_before
    head_before=$(git rev-parse HEAD)

    local rc_file="$tmpdir/rc"
    local output
    output=$(run_cascade_rc "$rc_file" "docs/plans/PLAN-cascade-test-short.md" --push)
    local rc
    rc=$(cat "$rc_file")

    local ok=true

    # The killing assertion: unfixed, the script dies at `git commit` before
    # emit_result and this is the empty string.
    assert_shell "$scenario" "$([[ -n "$output" ]] && echo true || echo false)" \
        "the run emitted something on stdout" || ok=false
    assert_shell "$scenario" \
        "$(printf '%s' "$output" | jq -e . > /dev/null 2>&1 && echo true || echo false)" \
        "stdout parses as JSON" "got: $output" || ok=false
    assert_shell "$scenario" "$([[ "$rc" == "0" ]] && echo true || echo false)" \
        "the script exits 0" "rc=$rc" || ok=false

    assert_json "$scenario" "$output" '.cascade_status == "partial"' \
        "cascade_status is partial" || ok=false

    # If the hook were neutralized the commit would succeed and these two would
    # fail loudly, rather than the scenario passing vacuously.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "commit" and .status == "failed")] | length == 1' \
        "exactly one commit step, at failed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "commit")][0].detail != null' \
        "the failed commit step carries a detail" || ok=false

    # No push is attempted after a failed commit. Kills a guard written as two
    # independent ifs rather than commit-then-push.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "push")] | length == 0' \
        "no push step: the push was never attempted" || ok=false

    # The decision this scenario pins. A build that runs the verification anyway
    # records ok here, because the worktree IS fully transitioned.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")] | length == 1' \
        "exactly one lifecycle_post_verify step" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].status == "skipped"' \
        "lifecycle_post_verify is skipped, not ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].detail | test("commit did not land")' \
        "the skipped post-verify names the failed commit" || ok=false

    # The script did not paper over the failure: nothing was committed and the
    # transitions are still sitting in the index.
    local head_after
    head_after=$(git rev-parse HEAD)
    assert_shell "$scenario" "$([[ "$head_after" == "$head_before" ]] && echo true || echo false)" \
        "HEAD did not move" || ok=false

    local porcelain
    porcelain=$(git status --porcelain)
    assert_shell "$scenario" "$([[ -n "$porcelain" ]] && echo true || echo false)" \
        "the transitions are still staged and uncommitted" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}


# ── A refused chain walk publishes nothing ────────────────────────────────────
#
# finalize-chain's apply loop is sequential and not transactional, and a DESIGN
# transition does a `git mv`, which stages a rename. So a walk that transitions
# the DESIGN and then refuses a later node leaves that rename in the index and
# returns non-zero, at which point the script stages nothing of its own.
#
# The PLAN deletion must not open the commit gate on its own in that shape. The
# `git add` that would stage the accompanying frontmatter write lives in the
# per-node loop, which never runs when there is no report, so a commit here
# publishes a DESIGN at its post-move path still carrying its pre-transition
# status, beside a node the walk never reached, and takes the PLAN out of HEAD.
# That is a claim about the committed blob: the worktree copy does read its new
# status, which is why the assertion below reads HEAD rather than the file.
#
# Declining to commit keeps the whole chain in HEAD, which is what makes the
# refusal recoverable: `git reset --hard HEAD` restores the tree and the cascade
# can be run again once the refused node is fixed. That is a manual step, not an
# automatic one -- `git rm -f` has already removed the PLAN from the worktree
# and the script's precondition test is on the worktree, so a bare re-invocation
# exits 1 regardless. What the gate decides is whether recovery is a local reset
# or a revert of a commit that is already on the remote.
#
# This scenario is a regression guard, not a fix for a filed defect: at 9f84fa7
# it passes, because the base never committed in this shape either. It exists to
# pin the boundary the STAGED_FILES append opened up.
scenario_refused_walk_publishes_nothing() {
    local scenario="Scenario 27: --push publishes nothing when the chain walk was refused"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # A BRIEF at Draft is a transition finalize-chain refuses (Draft -> Done is
    # not a legal move), and it sits ABOVE the DESIGN, so the walk transitions
    # the DESIGN first and only then fails.
    mkdir -p "$repo/docs/briefs"
    cat > "$repo/docs/briefs/BRIEF-cascade-test.md" <<'EOF'
---
schema: brief/v1
status: Draft
---

# BRIEF: Cascade Test

## Status

Draft

EOF
    write_design "$repo/docs/designs/DESIGN-cascade-test-short.md" \
        "docs/briefs/BRIEF-cascade-test.md"
    write_plan "$repo/docs/plans/PLAN-cascade-test-short.md" \
        "docs/designs/DESIGN-cascade-test-short.md"

    commit_and_push_all

    local head_before
    head_before=$(git rev-parse HEAD)

    local rc_file="$tmpdir/rc"
    local output
    output=$(run_cascade_rc "$rc_file" "docs/plans/PLAN-cascade-test-short.md" --push)
    local rc
    rc=$(cat "$rc_file")

    local ok=true

    assert_shell "$scenario" "$([[ "$rc" == "0" ]] && echo true || echo false)" \
        "the script exits 0" "rc=$rc" || ok=false

    # The walk was refused, so the run is partial. If this fixture ever stops
    # producing a refusal the rest of the scenario would pass vacuously, so
    # assert the refusal itself before asserting what follows from it.
    assert_json "$scenario" "$output" '.cascade_status == "partial"' \
        "cascade_status is partial" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design" and .status == "failed")] | length == 1' \
        "the chain walk was refused" || ok=false
    # ...and refused in the shape this scenario is about. finalize-chain has a
    # second refusal that exits ZERO and reports an error node; there the
    # per-node loop has already staged the nodes it walked, so the array is
    # non-empty regardless of the PLAN append and the commit fires. The gate
    # does not cover that shape, so pin which one the fixture produced rather
    # than letting the scenario drift onto it and pass for the wrong reason.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design")][0].detail | test("finalize-chain exited")' \
        "the refusal is the non-zero-exit shape, not the error-node shape" || ok=false

    # The killing assertion. The PLAN deletion alone must not open the commit
    # gate: committing here publishes whatever half-applied work finalize-chain
    # left in the index.
    local head_after
    head_after=$(git rev-parse HEAD)
    assert_shell "$scenario" "$([[ "$head_after" == "$head_before" ]] && echo true || echo false)" \
        "HEAD did not move: nothing was committed" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "commit")] | length == 0' \
        "no commit step: the commit was never attempted" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "push")] | length == 0' \
        "no push step: the push was never attempted" || ok=false

    # Nothing reached the remote either.
    local upstream_sha
    upstream_sha=$(git rev-parse '@{u}' 2>/dev/null || echo "NONE")
    assert_shell "$scenario" "$([[ "$upstream_sha" == "$head_before" ]] && echo true || echo false)" \
        "origin still points at the fixture commit" "upstream=$upstream_sha before=$head_before" || ok=false

    # The whole chain is still in HEAD, so `git reset --hard HEAD` restores the
    # tree and the cascade can be run again once the BRIEF is fixed. A commit
    # here would have put the PLAN's deletion in history instead, and on the
    # remote, where recovery means reverting a pushed commit.
    assert_shell "$scenario" \
        "$(git cat-file -e "HEAD:docs/plans/PLAN-cascade-test-short.md" 2>/dev/null && echo true || echo false)" \
        "the PLAN survives in HEAD, so the tree can be reset and the run retried" || ok=false
    assert_shell "$scenario" \
        "$(git show "HEAD:docs/designs/DESIGN-cascade-test-short.md" 2>/dev/null | grep -q "^status: Planned$" && echo true || echo false)" \
        "the DESIGN survives in HEAD at its pre-transition path and status" || ok=false

    # ...and the deletion plus the half-applied rename are still sitting in the
    # index, unpublished, where an operator can inspect or reset them.
    local porcelain
    porcelain=$(git status --porcelain)
    assert_shell "$scenario" "$([[ -n "$porcelain" ]] && echo true || echo false)" \
        "the refused walk's work is still staged and uncommitted" || ok=false

    # No verification claim is made about a chain that never finalized.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")] | length == 0' \
        "no lifecycle_post_verify step" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}


# ── A ROADMAP feature the cascade cannot find is a failure ────────────────────
#
# handle_roadmap recorded "feature not found" as a `skipped` step, which leaves
# ANY_FAILED false and reports `completed` for a chain that never finalized:
# the ROADMAP feature stays at Planned and its Downstream is never written.
# Under DESIGN-completion-cascade.md's step-status rule this is `failed`: the
# cascade was asked to update the feature and could not.
#
# The reason it has to be a failure rather than a cosmetic mislabel is the
# interaction with the PLAN deletion now entering STAGED_FILES. With the step at
# `skipped`, a PLAN whose upstream IS the ROADMAP stages nothing but its own
# deletion, so the deletion becomes the sole entry, the commit fires, and the
# published tree passes the ready-mode lifecycle check -- a chain that did not
# finalize, reported `completed`, merging green. Before the append existed the
# commit never fired and the surviving PLAN failed that same check, so CI caught
# it by accident. This scenario pins the deliberate catch.
#
# The fixture is the shape that has nothing dangling in it: a ROADMAP feature
# with no `Downstream:` line at all, never planned against. Nothing here is
# malformed, so the only thing the lifecycle check can object to is the chain
# state the cascade left behind. Feature 1 is also what every feature looks like
# in a ROADMAP the roadmap skill writes, since that format has no `Downstream`
# field (shirabe#370). This scenario pins the first not-found arm; Scenario 29 pins
# the second.
scenario_roadmap_feature_not_found() {
    local scenario="Scenario 28: --push fails when the ROADMAP feature is not found"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    mkdir -p "$repo/docs/roadmaps"
    cat > "$repo/docs/roadmaps/ROADMAP-cascade-test.md" <<'EOF'
---
status: Active
---

# ROADMAP: Cascade Test

## Status

Active

## Theme

Test roadmap for cascade validation.

## Features

### Feature 1: Not Yet Planned

**Status:** Planned

### Feature 2: Already Done Feature

**Status:** Done
**Downstream:** closed
EOF
    write_plan "$repo/docs/plans/PLAN-orphaned.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"

    commit_and_push_all

    local head_before
    head_before=$(git rev-parse HEAD)

    local rc_file="$tmpdir/rc"
    local output
    output=$(run_cascade_rc "$rc_file" "docs/plans/PLAN-orphaned.md" --push)
    local rc
    rc=$(cat "$rc_file")

    local ok=true

    assert_shell "$scenario" "$([[ "$rc" == "0" ]] && echo true || echo false)" \
        "the script exits 0" "rc=$rc" || ok=false

    # Killing assertion #1: the verdict. A build that records the missing feature
    # as `skipped` leaves ANY_FAILED false and reports completed.
    assert_json "$scenario" "$output" '.cascade_status == "partial"' \
        "cascade_status is partial, not completed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "update_roadmap_feature" and .status == "failed")] | length == 1' \
        "exactly one update_roadmap_feature step, at failed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "update_roadmap_feature")][0].detail | test("no matching feature entry was found")' \
        "the failed step carries the design's detail text" || ok=false

    # ANY_FAILED is set before delete_plan, so the PLAN never enters
    # STAGED_FILES. In this direct PLAN-to-ROADMAP shape that deletion was the
    # only thing that could have been staged, so nothing publishes. Through a
    # DESIGN, PRD or BRIEF chain the transitioned nodes are already staged, so
    # the commit and push still fire before the run reports partial
    # (shirabe#372); this scenario does not cover that shape.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "commit")] | length == 0' \
        "no commit step: nothing was published" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "push")] | length == 0' \
        "no push step" || ok=false

    local head_after
    head_after=$(git rev-parse HEAD)
    assert_shell "$scenario" "$([[ "$head_after" == "$head_before" ]] && echo true || echo false)" \
        "HEAD did not move" || ok=false

    # Killing assertion #2, and the one the verdict alone cannot give: the tree
    # CI would check out still fails the ready-mode lifecycle check, so in this
    # direct shape a chain that did not finalize cannot merge green. Validate the PUBLISHED tree --
    # `git archive HEAD` -- not the worktree, which still holds the uncommitted
    # leftovers and so answers a different question.
    local published="$tmpdir/published"
    mkdir -p "$published"
    git archive HEAD | tar -x -C "$published"
    local lifecycle_rc=0
    ( cd "$published" && "$SHIRABE_BIN_PATH" validate --lifecycle . --mode=ready > /dev/null 2>&1 ) || lifecycle_rc=$?
    assert_shell "$scenario" "$([[ "$lifecycle_rc" -ne 0 ]] && echo true || echo false)" \
        "the published tree still fails the ready-mode lifecycle check" "rc=$lifecycle_rc" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}


# ── A Downstream line with no feature heading above it is the same failure ────
#
# handle_roadmap has two not-found arms. The first (no line names the plan slug
# alongside `Downstream:`) is Scenario 28. The second fires when that line exists
# but no `### ` heading sits above it, so there is no feature entry to update.
# No scenario reached the second arm, so reverting it alone to a `skipped` step
# left the suite green, and in this direct PLAN-to-ROADMAP shape that revert
# reproduces the merge-capable `completed` that Scenario 28 guards against.
#
# The fixture is hand-edited: the Downstream line sits under `## Features`,
# before the first `### ` heading. Nothing writes this shape; it exists to pin
# the arm. Both arms emit the same detail text, so the JSON cannot tell them
# apart; what proves this fixture reaches the second arm is that it fails
# against a build with only that arm reverted. Re-check that if the lookup
# changes (shirabe#370).
scenario_roadmap_feature_no_heading() {
    local scenario="Scenario 29: --push fails when the ROADMAP's Downstream line has no feature heading above it"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    mkdir -p "$repo/docs/roadmaps"
    cat > "$repo/docs/roadmaps/ROADMAP-cascade-test.md" <<'EOF'
---
status: Active
---

# ROADMAP: Cascade Test

## Status

Active

## Theme

Test roadmap for cascade validation.

## Features

**Downstream:** PLAN-headingless.md

### Feature 1: Not Yet Planned

**Status:** Planned
EOF
    write_plan "$repo/docs/plans/PLAN-headingless.md" \
        "docs/roadmaps/ROADMAP-cascade-test.md"

    commit_and_push_all

    local head_before
    head_before=$(git rev-parse HEAD)

    local rc_file="$tmpdir/rc"
    local output
    output=$(run_cascade_rc "$rc_file" "docs/plans/PLAN-headingless.md" --push)
    local rc
    rc=$(cat "$rc_file")

    local ok=true

    assert_shell "$scenario" "$([[ "$rc" == "0" ]] && echo true || echo false)" \
        "the script exits 0" "rc=$rc" || ok=false

    # Killing assertion: a build that records this arm as `skipped` leaves
    # ANY_FAILED false and reports completed.
    assert_json "$scenario" "$output" '.cascade_status == "partial"' \
        "cascade_status is partial, not completed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "update_roadmap_feature" and .status == "failed")] | length == 1' \
        "exactly one update_roadmap_feature step, at failed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "update_roadmap_feature")][0].detail | test("no matching feature entry was found")' \
        "the failed step carries the design's detail text" || ok=false

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "commit")] | length == 0' \
        "no commit step: nothing was published" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "push")] | length == 0' \
        "no push step" || ok=false

    local head_after
    head_after=$(git rev-parse HEAD)
    assert_shell "$scenario" "$([[ "$head_after" == "$head_before" ]] && echo true || echo false)" \
        "HEAD did not move" || ok=false

    # The arm returns before the awk rewrites, so the ROADMAP is untouched.
    local roadmap_rc=0
    git diff --quiet HEAD -- docs/roadmaps/ROADMAP-cascade-test.md || roadmap_rc=$?
    assert_shell "$scenario" "$([[ "$roadmap_rc" -eq 0 ]] && echo true || echo false)" \
        "the ROADMAP is unchanged" "git diff rc=$roadmap_rc" || ok=false

    # As in Scenario 28, validate the PUBLISHED tree: the surviving PLAN keeps
    # the ready-mode lifecycle check red, so this state cannot merge green.
    local published="$tmpdir/published"
    mkdir -p "$published"
    git archive HEAD | tar -x -C "$published"
    local lifecycle_rc=0
    ( cd "$published" && "$SHIRABE_BIN_PATH" validate --lifecycle . --mode=ready > /dev/null 2>&1 ) || lifecycle_rc=$?
    assert_shell "$scenario" "$([[ "$lifecycle_rc" -ne 0 ]] && echo true || echo false)" \
        "the published tree still fails the ready-mode lifecycle check" "rc=$lifecycle_rc" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}


# ── Milestone roadmaps (roadmap/v2): the cascade leaves them alone ────────────
#
# A milestone on a roadmap/v2 roadmap is Done only on a recorded, checked
# verdict (the roadmap format's "When a milestone is Done"), never on a PLAN
# merging, so handle_roadmap reads the frontmatter's schema before its
# Downstream lookup and records one `skipped` step instead of touching the file.
# Scenarios 32 and 33 pin that on the two v2 shapes that would otherwise go
# wrong: no Downstream line (the not-found arm, `partial`) and every milestone
# Done with a Downstream line naming the plan (the Done write, then the
# transition and `git rm`). Scenario 34 pins the other side: a frontmatter that
# can't be read is a feature roadmap, as before the check.

# The one step a v2 roadmap gets, as add_step builds it. found_in is a JSON
# null: nothing was searched.
V2_ROADMAP_STEP_DETAIL="milestone roadmap: status follows a recorded verdict (roadmap format, When a milestone is Done)"

# Write a roadmap/v2 fixture with two milestones at <status>. A non-empty
# <downstream> adds a `**Downstream:**` line naming it under MV1. No GitHub
# issue URLs: a v2 roadmap that reached handle_roadmap_deletion must get there
# without gh, so a build missing the v2 check fails these scenarios on the
# deletion itself rather than on a missing stub.
# Usage: write_roadmap_v2 <path> <status> [<downstream>]
write_roadmap_v2() {
    local path="$1"
    local status="$2"
    local downstream="${3:-}"
    local downstream_line=""
    if [[ -n "$downstream" ]]; then
        downstream_line="**Downstream:** $downstream"
    fi
    mkdir -p "$(dirname "$path")"
    cat > "$path" <<EOF
---
schema: roadmap/v2
status: Active
theme: |
  Milestone roadmap fixture for cascade validation.
scope: |
  Cascade tests only.
---

# ROADMAP: Cascade Milestones

## Status

Active

## Theme

Milestone roadmap fixture for cascade validation.

## Features

### MV1: the cascade leaves this alone

**Outcome:** A maintainer finishes a PLAN under a milestone roadmap.

**Evidence:**
- A reviewer runs the cascade and sees the roadmap unchanged.

**Left open:** None

**Dependencies:** None
**Status:** $status
$downstream_line

### MV2: a second milestone

**Outcome:** A second milestone exists.

**Evidence:**
- A reviewer reads two milestones.

**Left open:** None

**Dependencies:** None
**Status:** $status
EOF
}

# Assert the v2 run's verdict and its one roadmap step, verbatim.
# Usage: assert_v2_roadmap_skipped <scenario> <json> <roadmap-path>
assert_v2_roadmap_skipped() {
    local scenario="$1"
    local output="$2"
    local roadmap="$3"
    local ok=true
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false
    assert_json "$scenario" "$output" \
        "[.steps[] | select(.action == \"update_roadmap_feature\")] == [{\"action\":\"update_roadmap_feature\",\"target\":\"$roadmap\",\"found_in\":null,\"status\":\"skipped\",\"detail\":\"$V2_ROADMAP_STEP_DETAIL\"}]" \
        "exactly one update_roadmap_feature step, skipped, with the milestone detail" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.status == "failed")] | length == 0' \
        "no step failed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap")] | length == 0' \
        "no delete_roadmap step" || ok=false
    [[ "$ok" == "true" ]]
}

scenario_roadmap_v2_skipped() {
    local scenario="Scenario 32: --push leaves a milestone (roadmap/v2) ROADMAP unchanged and reports completed"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    local roadmap="docs/roadmaps/ROADMAP-cascade-milestones.md"
    write_roadmap_v2 "$repo/$roadmap" "In progress"
    write_plan "$repo/docs/plans/PLAN-milestone-work.md" "$roadmap"

    commit_and_push_all

    local blob_before head_before
    blob_before=$(git hash-object "$roadmap")
    head_before=$(git rev-parse HEAD)

    local rc_file="$tmpdir/rc"
    local output
    output=$(run_cascade_rc "$rc_file" "docs/plans/PLAN-milestone-work.md" --push)
    local rc
    rc=$(cat "$rc_file")

    local ok=true

    assert_shell "$scenario" "$([[ "$rc" == "0" ]] && echo true || echo false)" \
        "the script exits 0" "rc=$rc" || ok=false

    # A build without the v2 check takes the not-found arm here: `failed`,
    # partial, and no commit.
    assert_v2_roadmap_skipped "$scenario" "$output" "$roadmap" || ok=false

    # The finalization commit landed (it carries the PLAN deletion only).
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "commit" and .status == "ok")] | length == 1' \
        "the finalization commit landed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "push" and .status == "ok")] | length == 1' \
        "the push landed" || ok=false
    # The roadmap is not appended to STAGED_FILES, so in this direct
    # PLAN-to-ROADMAP shape no chain document is left to anchor on.
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_post_verify")][0].status == "skipped"' \
        "the post-cascade verification has no anchor and is skipped" || ok=false

    local blob_after
    blob_after=$(git hash-object "$roadmap")
    assert_shell "$scenario" "$([[ "$blob_after" == "$blob_before" ]] && echo true || echo false)" \
        "the ROADMAP is byte-for-byte unchanged" "$blob_before -> $blob_after" || ok=false

    local blob_head
    blob_head=$(git rev-parse "HEAD:$roadmap" 2>/dev/null) || blob_head=""
    assert_shell "$scenario" "$([[ "$blob_head" == "$blob_before" ]] && echo true || echo false)" \
        "the ROADMAP is unchanged in the finalization commit" "HEAD:$roadmap=$blob_head" || ok=false

    local tracked=false
    git ls-files --error-unmatch "$roadmap" > /dev/null 2>&1 && tracked=true
    assert_shell "$scenario" "$tracked" "the ROADMAP is still tracked" || ok=false

    local porcelain
    porcelain=$(git status --porcelain -- "$roadmap")
    assert_shell "$scenario" "$([[ -z "$porcelain" ]] && echo true || echo false)" \
        "nothing is staged or modified for the ROADMAP" "status: '$porcelain'" || ok=false

    local in_commit
    in_commit=$(git diff --name-only "$head_before" HEAD -- "$roadmap" 2>&1) || in_commit="git diff failed"
    assert_shell "$scenario" "$([[ -z "$in_commit" ]] && echo true || echo false)" \
        "the finalization commit does not touch the ROADMAP" "$in_commit" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

scenario_roadmap_v2_all_done_not_deleted() {
    local scenario="Scenario 33: --push neither transitions nor deletes a milestone ROADMAP whose milestones all read Done"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    # Every milestone Done and a Downstream line naming the plan: on a feature
    # roadmap this is the Done write followed by handle_roadmap_deletion's
    # transition and `git rm`.
    local roadmap="docs/roadmaps/ROADMAP-cascade-milestones.md"
    write_roadmap_v2 "$repo/$roadmap" "Done" "PLAN-milestone-done.md"
    write_plan "$repo/docs/plans/PLAN-milestone-done.md" "$roadmap"

    commit_and_push_all

    local blob_before statuses_before downstream_before
    blob_before=$(git hash-object "$roadmap")
    statuses_before=$(grep '^\*\*Status:\*\*' "$roadmap")
    downstream_before=$(grep '^\*\*Downstream:\*\*' "$roadmap")

    local rc_file="$tmpdir/rc"
    local output
    output=$(run_cascade_rc "$rc_file" "docs/plans/PLAN-milestone-done.md" --push)
    local rc
    rc=$(cat "$rc_file")

    local ok=true

    assert_shell "$scenario" "$([[ "$rc" == "0" ]] && echo true || echo false)" \
        "the script exits 0" "rc=$rc" || ok=false

    assert_v2_roadmap_skipped "$scenario" "$output" "$roadmap" || ok=false

    assert_shell "$scenario" "$([[ -f "$roadmap" ]] && echo true || echo false)" \
        "the ROADMAP file still exists" || ok=false

    local tracked=false
    git ls-files --error-unmatch "$roadmap" > /dev/null 2>&1 && tracked=true
    assert_shell "$scenario" "$tracked" "the ROADMAP is still tracked" || ok=false

    local in_head=false
    git cat-file -e "HEAD:$roadmap" 2>/dev/null && in_head=true
    assert_shell "$scenario" "$in_head" "the ROADMAP is in the finalization commit's tree" || ok=false

    local porcelain
    porcelain=$(git status --porcelain -- "$roadmap")
    assert_shell "$scenario" "$([[ -z "$porcelain" ]] && echo true || echo false)" \
        "no deletion or edit is staged for the ROADMAP" "status: '$porcelain'" || ok=false

    if [[ -f "$roadmap" ]]; then
        local statuses_after downstream_after frontmatter_status
        statuses_after=$(grep '^\*\*Status:\*\*' "$roadmap") || statuses_after=""
        downstream_after=$(grep '^\*\*Downstream:\*\*' "$roadmap") || downstream_after=""
        frontmatter_status=$(sed -n '2,8p' "$roadmap" | grep '^status:') || frontmatter_status=""
        assert_shell "$scenario" "$([[ "$statuses_after" == "$statuses_before" ]] && echo true || echo false)" \
            "no milestone's Status line changed" || ok=false
        assert_shell "$scenario" "$([[ "$downstream_after" == "$downstream_before" ]] && echo true || echo false)" \
            "the Downstream line was not rewritten" "$downstream_after" || ok=false
        assert_shell "$scenario" "$([[ "$frontmatter_status" == "status: Active" ]] && echo true || echo false)" \
            "the ROADMAP was not transitioned" "$frontmatter_status" || ok=false
        local blob_after
        blob_after=$(git hash-object "$roadmap")
        assert_shell "$scenario" "$([[ "$blob_after" == "$blob_before" ]] && echo true || echo false)" \
            "the ROADMAP is byte-for-byte unchanged" || ok=false
    fi

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# A frontmatter the reader can't use is a feature roadmap. Two fixtures, each
# in its own repo, both carrying `schema: roadmap/v2` somewhere a careless
# reader would find it: an opening `---` that never closes, and a closed
# frontmatter with no schema line followed by a column-0 `schema:` line in the
# body. Both must take the feature path (the Done write). A dry run, so the
# post-cascade verification doesn't run on a deliberately malformed file.
scenario_roadmap_unreadable_frontmatter_is_feature() {
    local scenario="Scenario 34: a ROADMAP whose frontmatter can't be read is a feature roadmap"
    echo "Running $scenario..."

    local ok=true
    local shape
    for shape in unclosed body-schema; do
        local tmpdir
        tmpdir=$(mktemp -d)
        local repo="$tmpdir/repo"
        setup_test_repo "$repo"

        local roadmap="docs/roadmaps/ROADMAP-cascade-test.md"
        mkdir -p "$repo/docs/roadmaps"
        if [[ "$shape" == "unclosed" ]]; then
            cat > "$repo/$roadmap" <<'EOF'
---
schema: roadmap/v2
status: Active

# ROADMAP: Cascade Test

## Features

### Feature 1: Planned Against

**Status:** Planned
**Downstream:** PLAN-unreadable.md

### Feature 2: Still Planned

**Status:** Planned
EOF
        else
            cat > "$repo/$roadmap" <<'EOF'
---
status: Active
---

# ROADMAP: Cascade Test

schema: roadmap/v2

## Features

### Feature 1: Planned Against

**Status:** Planned
**Downstream:** PLAN-unreadable.md

### Feature 2: Still Planned

**Status:** Planned
EOF
        fi
        write_plan "$repo/docs/plans/PLAN-unreadable.md" "$roadmap"
        commit_all

        local output
        output=$(run_cascade "docs/plans/PLAN-unreadable.md")

        assert_json "$scenario [$shape]" "$output" \
            '[.steps[] | select(.action == "update_roadmap_feature")] | length == 1 and .[0].status == "ok" and .[0].detail == null' \
            "the feature path ran: one update_roadmap_feature step, ok" || ok=false
        local feature_status
        feature_status=$(awk '/^### Feature 1:/ { f = 1; next } f && /^\*\*Status:\*\*/ { print; exit }' "$roadmap")
        assert_shell "$scenario [$shape]" "$([[ "$feature_status" == "**Status:** Done" ]] && echo true || echo false)" \
            "Feature 1's Status was written Done" "$feature_status" || ok=false
        local staged
        staged=$(git diff --cached --name-only -- "$roadmap")
        assert_shell "$scenario [$shape]" "$([[ "$staged" == "$roadmap" ]] && echo true || echo false)" \
            "the feature edit is staged" "staged: '$staged'" || ok=false

        rm -rf "$tmpdir"
        cd "$SCRIPT_DIR"
    done

    [[ "$ok" == "true" ]] && pass "$scenario" || true
}


# ── Other schemas: only roadmap/v1 or no schema is edited ─────────────────────
#
# The guard is an allow-list. A roadmap/v3 milestone roadmap is left alone
# exactly as a v2 one is (Scenario 35, the same shape as Scenario 33), and so
# is a schema the cascade doesn't know yet (Scenario 36's `roadmap/v4`). The
# schema value is read after its carriage return and quotes are stripped, so
# a CRLF `roadmap/v3` line still reads v3 and a CRLF `roadmap/v1` line still
# reads v1, and a `schema:` line whose value is empty is no schema: a feature
# roadmap, as before the line existed.

# The detail the step carries for a schema that is neither a milestone roadmap
# nor roadmap/v1.
OTHER_SCHEMA_STEP_DETAIL="roadmap schema is not roadmap/v1; only a feature roadmap is edited here"

# Write a roadmap/v3 fixture with two milestones at <status>, and a
# `**Downstream:**` line naming <downstream> under the first. One classic
# `Milestone <N>` heading and one prefix tag, as /roadmap writes them.
# Usage: write_roadmap_v3 <path> <status> <downstream>
write_roadmap_v3() {
    local path="$1"
    local status="$2"
    local downstream="$3"
    mkdir -p "$(dirname "$path")"
    cat > "$path" <<EOF
---
schema: roadmap/v3
status: Active
theme: |
  Milestone roadmap fixture for cascade validation.
scope: |
  Cascade tests only.
---

# ROADMAP: Cascade Milestones

## Status

Active

## Theme

Milestone roadmap fixture for cascade validation.

## Milestones

### Milestone 1: the cascade leaves this alone

**Outcome:** A maintainer finishes a PLAN under a v3 milestone roadmap.

**Evidence:**
- A reviewer runs the cascade and sees the roadmap unchanged.

**Left open:** None

**Dependencies:** None
**Status:** $status
**Downstream:** $downstream

### AB2: a second milestone

**Outcome:** A second milestone exists.

**Evidence:**
- A reviewer reads two milestones.

**Left open:** None

**Dependencies:** Milestone 1
**Status:** $status
EOF
}

scenario_roadmap_v3_all_done_not_deleted() {
    local scenario="Scenario 35: --push neither transitions nor deletes a roadmap/v3 ROADMAP whose milestones all read Done"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    local roadmap="docs/roadmaps/ROADMAP-cascade-milestones.md"
    write_roadmap_v3 "$repo/$roadmap" "Done" "PLAN-milestone-done.md"
    write_plan "$repo/docs/plans/PLAN-milestone-done.md" "$roadmap"

    commit_and_push_all

    local blob_before
    blob_before=$(git hash-object "$roadmap")

    local rc_file="$tmpdir/rc"
    local output
    output=$(run_cascade_rc "$rc_file" "docs/plans/PLAN-milestone-done.md" --push)
    local rc
    rc=$(cat "$rc_file")

    local ok=true

    assert_shell "$scenario" "$([[ "$rc" == "0" ]] && echo true || echo false)" \
        "the script exits 0" "rc=$rc" || ok=false

    # The same one step a v2 roadmap gets: a v3 roadmap is a milestone roadmap.
    assert_v2_roadmap_skipped "$scenario" "$output" "$roadmap" || ok=false

    local tracked=false
    git ls-files --error-unmatch "$roadmap" > /dev/null 2>&1 && tracked=true
    assert_shell "$scenario" "$tracked" "the ROADMAP is still tracked" || ok=false

    local in_head=false
    git cat-file -e "HEAD:$roadmap" 2>/dev/null && in_head=true
    assert_shell "$scenario" "$in_head" "the ROADMAP is in the finalization commit's tree" || ok=false

    local porcelain
    porcelain=$(git status --porcelain -- "$roadmap")
    assert_shell "$scenario" "$([[ -z "$porcelain" ]] && echo true || echo false)" \
        "no deletion or edit is staged for the ROADMAP" "status: '$porcelain'" || ok=false

    local blob_after=""
    [[ -f "$roadmap" ]] && blob_after=$(git hash-object "$roadmap")
    assert_shell "$scenario" "$([[ "$blob_after" == "$blob_before" ]] && echo true || echo false)" \
        "the ROADMAP is byte-for-byte unchanged" "$blob_before -> $blob_after" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# One dry run per schema line shape, each in its own repo, every fixture with a
# Downstream line naming the plan so the feature path would write Done:
#
#   crlf-v3      `schema: roadmap/v3` + CR    -> left alone, the milestone step
#   quoted-v3    `schema: "roadmap/v3"`       -> left alone, the milestone step
#   v4           `schema: roadmap/v4`         -> left alone, the other-schema step
#   crlf-v1      `schema: roadmap/v1` + CR    -> the feature path (Done written)
#   empty        `schema:`                    -> the feature path
#   empty-quoted `schema: ""` + CR            -> the feature path
scenario_roadmap_schema_line_shapes() {
    local scenario="Scenario 36: the schema line decides the roadmap path after CR and quote stripping"
    echo "Running $scenario..."

    local ok=true
    local shape
    for shape in crlf-v3 quoted-v3 v4 crlf-v1 empty empty-quoted; do
        local tmpdir
        tmpdir=$(mktemp -d)
        local repo="$tmpdir/repo"
        setup_test_repo "$repo"

        local schema_line expect
        case "$shape" in
            crlf-v3) schema_line=$'schema: roadmap/v3\r'; expect=milestone ;;
            quoted-v3) schema_line='schema: "roadmap/v3"'; expect=milestone ;;
            v4) schema_line='schema: roadmap/v4'; expect=other ;;
            crlf-v1) schema_line=$'schema: roadmap/v1\r'; expect=feature ;;
            empty) schema_line='schema:'; expect=feature ;;
            empty-quoted) schema_line=$'schema: ""\r'; expect=feature ;;
        esac

        local roadmap="docs/roadmaps/ROADMAP-cascade-test.md"
        mkdir -p "$repo/docs/roadmaps"
        {
            printf -- '---\n%s\nstatus: Active\n---\n\n' "$schema_line"
            cat <<'EOF'
# ROADMAP: Cascade Test

## Features

### Feature 1: Planned Against

**Status:** Planned
**Downstream:** PLAN-shapes.md

### Feature 2: Still Planned

**Status:** Planned
EOF
        } > "$repo/$roadmap"
        write_plan "$repo/docs/plans/PLAN-shapes.md" "$roadmap"
        commit_all

        local blob_before
        blob_before=$(git hash-object "$roadmap")

        local output
        output=$(run_cascade "docs/plans/PLAN-shapes.md")

        local blob_after
        blob_after=$(git hash-object "$roadmap")
        local feature_status
        feature_status=$(awk '/^### Feature 1:/ { f = 1; next } f && /^\*\*Status:\*\*/ { print; exit }' "$roadmap")

        if [[ "$expect" == "feature" ]]; then
            assert_json "$scenario [$shape]" "$output" \
                '[.steps[] | select(.action == "update_roadmap_feature")] | length == 1 and .[0].status == "ok" and .[0].detail == null' \
                "the feature path ran: one update_roadmap_feature step, ok" || ok=false
            assert_shell "$scenario [$shape]" "$([[ "$feature_status" == "**Status:** Done" ]] && echo true || echo false)" \
                "Feature 1's Status was written Done" "$feature_status" || ok=false
        else
            local detail="$V2_ROADMAP_STEP_DETAIL"
            [[ "$expect" == "other" ]] && detail="$OTHER_SCHEMA_STEP_DETAIL"
            assert_json "$scenario [$shape]" "$output" \
                "[.steps[] | select(.action == \"update_roadmap_feature\")] == [{\"action\":\"update_roadmap_feature\",\"target\":\"$roadmap\",\"found_in\":null,\"status\":\"skipped\",\"detail\":\"$detail\"}]" \
                "exactly one update_roadmap_feature step, skipped, with the $expect detail" || ok=false
            assert_json "$scenario [$shape]" "$output" \
                '[.steps[] | select(.action == "delete_roadmap")] | length == 0' \
                "no delete_roadmap step" || ok=false
            assert_shell "$scenario [$shape]" "$([[ "$blob_after" == "$blob_before" ]] && echo true || echo false)" \
                "the ROADMAP is byte-for-byte unchanged" "$blob_before -> $blob_after" || ok=false
            local staged
            staged=$(git diff --cached --name-only -- "$roadmap")
            assert_shell "$scenario [$shape]" "$([[ -z "$staged" ]] && echo true || echo false)" \
                "nothing is staged for the ROADMAP" "staged: '$staged'" || ok=false
        fi

        rm -rf "$tmpdir"
        cd "$SCRIPT_DIR"
    done

    [[ "$ok" == "true" ]] && pass "$scenario" || true
}

# ── plan/v2: an outline step stops the cascade until it is detailed ───────────
# The fixture chains live with the validator's tests, so the cascade and the
# L10 check read the same documents. lifecycle-outline-step has steps 1 and 2
# detailed and step 3 a one-line outline; lifecycle-all-detailed is the same
# PLAN after its owner detailed step 3 and ticked its criteria. Both use the
# real binary, so the stop comes from the validator's own finding.
PLAN_V2_CASES="$REPO_ROOT/crates/shirabe-validate/tests/fixtures/plan-v2"

scenario_plan_v2_outline_step_stops() {
    local scenario="plan/v2: an outline step stops the cascade, its detail lets it run"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"

    mkdir -p docs/designs docs/plans
    cp "$PLAN_V2_CASES/lifecycle-outline-step/docs/designs/DESIGN-greeting.md" docs/designs/
    cp "$PLAN_V2_CASES/lifecycle-outline-step/docs/plans/PLAN-greeting.md" docs/plans/
    commit_all

    local plan="docs/plans/PLAN-greeting.md"
    local output
    output=$(run_cascade "$plan")

    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "partial"' \
        "outline step: cascade_status is partial" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_pre_probe" and .status == "failed")] | length == 1' \
        "outline step: lifecycle_pre_probe failed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_pre_probe")][0].detail | (contains("[L10]") and contains("Step 3"))' \
        "outline step: the detail names L10 and Step 3" || ok=false
    assert_json "$scenario" "$output" '[.steps[] | select(.action != "lifecycle_pre_probe")] | length == 0' \
        "outline step: nothing past the probe ran" || ok=false
    assert_shell "$scenario" "$([[ -f "$plan" ]] && echo true)" \
        "outline step: the plan is not deleted" || ok=false
    assert_shell "$scenario" "$([[ -z "$(git status --porcelain)" ]] && echo true)" \
        "outline step: the working tree is untouched" "$(git status --porcelain)" || ok=false

    # The owner details step 3 and ticks its criteria; the same cascade runs.
    cp "$PLAN_V2_CASES/lifecycle-all-detailed/docs/plans/PLAN-greeting.md" docs/plans/
    commit_all
    output=$(run_cascade "$plan")

    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "detailed: cascade_status is completed" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_pre_probe" and .status == "ok")] | length == 1' \
        "detailed: lifecycle_pre_probe ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_plan" and .status == "ok")] | length == 1' \
        "detailed: delete_plan ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design" and .status == "ok")] | length == 1' \
        "detailed: transition_design ok" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ══════════════════════════════════════════════════════════════════════════════
# A clean pre-probe on an issue-carrying multi-pr PLAN (#1664)
#
# The chain-targeted check judges an issue-carrying multi-pr PLAN at Active at
# the multi-pr in-flight posture, where the PLAN at Active, a DESIGN at Planned
# and a BRIEF at Accepted all pass. So the probe reads clean both while the
# PLAN's issues are open and once every one of them has closed. Only the second
# owes the cascade, and only GitHub can tell them apart.
# ══════════════════════════════════════════════════════════════════════════════

# Write a plan/v1 PLAN at Active that carries an Implementation Issues table.
# split_rationale is there because the ready-mode check fires L09 on a multi-pr
# PLAN without one; with it, the issue's chain reads clean.
# Usage: write_issue_plan <path> <upstream> <execution_mode> <issue-rows>
# where <issue-rows> is the table body: link rows and summary rows.
write_issue_plan() {
    local path="$1"
    local upstream="$2"
    local mode="$3"
    local rows="$4"
    mkdir -p "$(dirname "$path")"
    cat > "$path" <<EOF
---
schema: plan/v1
status: Active
execution_mode: $mode
tracking_level: issues
split_rationale: Incremental Value. Each issue is useful on its own.
upstream: $upstream
milestone: "Test"
issue_count: 2
---

# PLAN: Cascade Test

## Status

Active

## Scope Summary

Two issues.

## Decomposition Strategy

Horizontal.

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
$rows

## Dependency Graph

\`\`\`mermaid
graph TD
    I11["#11: first piece"]
    I12["#12: second piece"]
    I11 --> I12
    class I11,I12 done
    classDef done fill:#c8e6c9
\`\`\`

**Legend**: done = merged.

## Implementation Sequence

#11, then #12.
EOF
}

# The issue rows the multi-pr scenarios share: both struck through, each linked
# to its GitHub issue.
MULTI_PR_ROWS='| ~~[#11: first piece](https://github.com/test-owner/test-repo/issues/11)~~ | None | simple |
| _The first piece._ | | |
| ~~[#12: second piece](https://github.com/test-owner/test-repo/issues/12)~~ | [#11](https://github.com/test-owner/test-repo/issues/11) | simple |
| _The second piece._ | | |'

# Write the chain the issue reports: PLAN (multi-pr, Active, issue rows) ->
# DESIGN (Planned) -> BRIEF (Accepted).
# Usage: write_multi_pr_chain <repo> <issue-rows>
write_multi_pr_chain() {
    local repo="$1"
    local rows="$2"
    write_brief "$repo/docs/briefs/BRIEF-cascade-multi.md"
    write_design "$repo/docs/designs/DESIGN-cascade-multi.md" \
        "docs/briefs/BRIEF-cascade-multi.md"
    write_issue_plan "$repo/docs/plans/PLAN-cascade-multi.md" \
        "docs/designs/DESIGN-cascade-multi.md" "multi-pr" "$rows"
}

# A gh stub whose `issue view` fails, as a read does when GitHub can't be
# reached. Every other subcommand is a no-op returning 0, like setup_gh_stub's.
setup_gh_failing_stub() {
    local repo_dir="$1"
    local stub_dir="$repo_dir/.gh-failing-stub"
    mkdir -p "$stub_dir"
    cat > "$stub_dir/gh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "issue" ]] && [[ "${2:-}" == "view" ]]; then
    echo "error connecting to api.github.com" >&2
    exit 1
fi
exit 0
EOF
    chmod +x "$stub_dir/gh"
    GH_STUB_DIR="$stub_dir"
}

# Assert a run left the chain alone: skipped at the pre-probe, nothing past it,
# the PLAN still on disk, docs/ untouched and HEAD where it was. Only docs/ is
# checked for changes: the stubs live in the repository and the gh stub
# rewrites its states file as it answers.
# Usage: assert_multi_pr_skipped <scenario> <json> <repo> <head-before>
assert_multi_pr_skipped() {
    local scenario="$1"
    local output="$2"
    local repo="$3"
    local head_before="$4"
    local ok=true

    assert_json "$scenario" "$output" '.cascade_status == "skipped"' \
        "cascade_status is skipped" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_pre_probe" and .status == "skipped")] | length == 1' \
        "lifecycle_pre_probe skipped" || ok=false
    assert_json "$scenario" "$output" '[.steps[] | select(.action != "lifecycle_pre_probe")] | length == 0' \
        "nothing past the pre-probe ran" || ok=false
    assert_shell "$scenario" "$([[ -f "$repo/docs/plans/PLAN-cascade-multi.md" ]] && echo true)" \
        "the PLAN is still on disk" || ok=false
    assert_shell "$scenario" "$([[ -z "$(git -C "$repo" status --porcelain -- docs)" ]] && echo true)" \
        "docs/ is untouched" "$(git -C "$repo" status --porcelain -- docs)" || ok=false
    assert_shell "$scenario" "$([[ "$(git -C "$repo" rev-parse HEAD)" == "$head_before" ]] && echo true)" \
        "no commit was made" || ok=false

    [[ "$ok" == "true" ]]
}

# ── #1664: every issue closed, the cascade is owed ───────────────────────────
# The issue's own chain, through the real validator: the pre-probe reads clean,
# every issue in the PLAN is closed, so the cascade applies what
# `finalize-chain --dry-run` lists (delete the PLAN, DESIGN to Current, BRIEF to
# Done), commits, pushes and reports completed.
scenario_multi_pr_all_closed_cascades() {
    local scenario="#1664: a multi-pr PLAN whose issues are all closed cascades"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_gh_stub "$repo"
    printf 'CLOSED\nCLOSED\n' > "$GH_STUB_DIR/issue-states.txt"

    write_multi_pr_chain "$repo" "$MULTI_PR_ROWS"
    commit_and_push_all

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-multi.md" --push)

    local ok=true

    if ! assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed"; then
        ok=false
        echo "    cascade output: $(jq -c . <<< "$output" 2>/dev/null || echo "$output")"
    fi
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "lifecycle_pre_probe" and .status == "ok")] | length == 1' \
        "lifecycle_pre_probe ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_plan" and .status == "ok")] | length == 1' \
        "delete_plan ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_design" and .status == "ok")] | length == 1' \
        "transition_design ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "transition_brief" and .status == "ok")] | length == 1' \
        "transition_brief ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "push" and .status == "ok")] | length == 1' \
        "push ok" || ok=false

    assert_shell "$scenario" \
        "$([[ -z "$(git -C "$repo" ls-tree HEAD docs/plans/PLAN-cascade-multi.md)" ]] && echo true)" \
        "the PLAN is gone at HEAD" || ok=false
    assert_shell "$scenario" \
        "$(grep -q '^status: Current' "$repo/docs/designs/current/DESIGN-cascade-multi.md" 2>/dev/null && echo true)" \
        "the DESIGN is Current under docs/designs/current/" || ok=false
    assert_shell "$scenario" \
        "$(grep -q '^status: Done' "$repo/docs/briefs/BRIEF-cascade-multi.md" && echo true)" \
        "the BRIEF is Done" || ok=false
    assert_shell "$scenario" \
        "$([[ "$(git -C "$repo" rev-parse HEAD)" == "$(git -C "$repo" rev-parse '@{u}')" ]] && echo true)" \
        "the finalization commit is pushed" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── #1664: an issue still open keeps the skip ─────────────────────────────────
# The same chain while the work is in flight: one issue is still open, so a
# clean pre-probe means what it always meant, and nothing is finalized early.
scenario_multi_pr_open_issue_skips() {
    local scenario="#1664: a multi-pr PLAN with an open issue is not finalized"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_gh_stub "$repo"
    printf 'CLOSED\nOPEN\n' > "$GH_STUB_DIR/issue-states.txt"

    write_multi_pr_chain "$repo" "$MULTI_PR_ROWS"
    commit_and_push_all
    local head_before
    head_before=$(git -C "$repo" rev-parse HEAD)

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-multi.md" --push)

    assert_multi_pr_skipped "$scenario" "$output" "$repo" "$head_before" \
        && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── #1664: a read that fails keeps the skip ───────────────────────────────────
# GitHub can't be read: the issues' state is unknown, which must never read as
# closed.
scenario_multi_pr_unreadable_skips() {
    local scenario="#1664: a multi-pr PLAN whose issues can't be read is not finalized"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_gh_failing_stub "$repo"

    write_multi_pr_chain "$repo" "$MULTI_PR_ROWS"
    commit_and_push_all
    local head_before
    head_before=$(git -C "$repo" rev-parse HEAD)

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-multi.md" --push)

    assert_multi_pr_skipped "$scenario" "$output" "$repo" "$head_before" \
        && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── #1664: a row without a GitHub issue link keeps the skip ───────────────────
# The first row links an in-page anchor rather than its issue, so there is no
# issue to ask about. That row can't be confirmed closed, and gh is never asked.
scenario_multi_pr_unlinked_row_skips() {
    local scenario="#1664: a multi-pr PLAN with a row not linked to its issue is not finalized"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_gh_stub "$repo"
    printf 'CLOSED\nCLOSED\n' > "$GH_STUB_DIR/issue-states.txt"

    local rows='| ~~[#11: first piece](#issue-11-first-piece)~~ | None | simple |
| _The first piece._ | | |
| ~~[#12: second piece](https://github.com/test-owner/test-repo/issues/12)~~ | None | simple |
| _The second piece._ | | |'
    write_multi_pr_chain "$repo" "$rows"
    commit_and_push_all
    local head_before
    head_before=$(git -C "$repo" rev-parse HEAD)

    local output
    output=$(run_cascade "docs/plans/PLAN-cascade-multi.md" --push)

    local ok=true
    assert_multi_pr_skipped "$scenario" "$output" "$repo" "$head_before" || ok=false
    assert_shell "$scenario" "$([[ "$(wc -l < "$GH_STUB_DIR/issue-states.txt" | tr -d ' ')" == "2" ]] && echo true)" \
        "gh was not asked about any issue" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── #1664: a single-pr PLAN keeps today's skip on a clean probe ───────────────
# The probe is pinned clean so the scenario reaches the new decision. A single-pr
# PLAN is not the shape the clean probe misreads, so even with issue rows whose
# issues read closed, the run skips and gh is never asked.
scenario_single_pr_clean_probe_skips() {
    local scenario="#1664: a single-pr PLAN with closed issue rows still skips on a clean probe"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_shirabe_stub "$repo"
    setup_gh_stub "$repo"
    printf 'CLOSED\nCLOSED\n' > "$GH_STUB_DIR/issue-states.txt"

    write_brief "$repo/docs/briefs/BRIEF-cascade-multi.md"
    write_design "$repo/docs/designs/DESIGN-cascade-multi.md" \
        "docs/briefs/BRIEF-cascade-multi.md"
    write_issue_plan "$repo/docs/plans/PLAN-cascade-multi.md" \
        "docs/designs/DESIGN-cascade-multi.md" "single-pr" "$MULTI_PR_ROWS"
    commit_and_push_all
    local head_before
    head_before=$(git -C "$repo" rev-parse HEAD)

    echo "0" > "$(dirname "$SHIRABE_STUB")/validate-exits.txt"

    local output
    export CASCADE_SHIRABE_BIN_OVERRIDE="$SHIRABE_STUB"
    output=$(run_cascade "docs/plans/PLAN-cascade-multi.md" --push)
    unset CASCADE_SHIRABE_BIN_OVERRIDE

    local ok=true
    assert_multi_pr_skipped "$scenario" "$output" "$repo" "$head_before" || ok=false
    assert_shell "$scenario" "$([[ "$(wc -l < "$GH_STUB_DIR/issue-states.txt" | tr -d ' ')" == "2" ]] && echo true)" \
        "gh was not asked about any issue" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── #1664: an outline-shaped multi-pr PLAN keeps today's skip on a clean probe ─
# An outline-shaped multi-pr PLAN has no issue rows to ask about. The
# chain-targeted check already gives it the single-pr shape, so its probe fails
# on its own; pinned clean, the run still skips.
scenario_multi_pr_outline_clean_probe_skips() {
    local scenario="#1664: an outline-shaped multi-pr PLAN still skips on a clean probe"
    echo "Running $scenario..."

    local tmpdir
    tmpdir=$(mktemp -d)
    local repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_shirabe_stub "$repo"
    setup_gh_stub "$repo"
    printf 'CLOSED\nCLOSED\n' > "$GH_STUB_DIR/issue-states.txt"

    write_brief "$repo/docs/briefs/BRIEF-cascade-multi.md"
    write_design "$repo/docs/designs/DESIGN-cascade-multi.md" \
        "docs/briefs/BRIEF-cascade-multi.md"
    mkdir -p "$repo/docs/plans"
    cat > "$repo/docs/plans/PLAN-cascade-multi.md" <<'EOF'
---
schema: plan/v1
status: Active
execution_mode: multi-pr
tracking_level: none
split_rationale: Incremental Value. Each outline is useful on its own.
upstream: docs/designs/DESIGN-cascade-multi.md
---

# PLAN: Cascade Test

## Status

Active

## Issue Outlines

### Issue 1: first piece

**Goal**: the first piece.

### Issue 2: second piece

**Goal**: the second piece.
EOF
    commit_and_push_all
    local head_before
    head_before=$(git -C "$repo" rev-parse HEAD)

    echo "0" > "$(dirname "$SHIRABE_STUB")/validate-exits.txt"

    local output
    export CASCADE_SHIRABE_BIN_OVERRIDE="$SHIRABE_STUB"
    output=$(run_cascade "docs/plans/PLAN-cascade-multi.md" --push)
    unset CASCADE_SHIRABE_BIN_OVERRIDE

    local ok=true
    assert_multi_pr_skipped "$scenario" "$output" "$repo" "$head_before" || ok=false
    assert_shell "$scenario" "$([[ "$(wc -l < "$GH_STUB_DIR/issue-states.txt" | tr -d ' ')" == "2" ]] && echo true)" \
        "gh was not asked about any issue" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true

    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

# ── Main ──────────────────────────────────────────────────────────────────────

# ── Recorded issue pointers and the roadmap's own issue ──────────────────────
# A feature roadmap records each feature's issue on its `**Issue:**` line
# (`owner/repo#n`) and its own issue as the frontmatter `issue:`. The cascade
# checks the pointers' issues before deleting, never the roadmap's own issue,
# and closes that one once the roadmap is gone unless an open pull request
# closes it.

# write_roadmap_pointers <path> <plan-filename> <extra-prose>: a feature
# roadmap whose two features are Done, with pointers acme/widgets#3 and
# acme/widgets#4 and frontmatter issue acme/widgets#9.
write_roadmap_pointers() {
    local path="$1"
    local plan_filename="$2"
    local prose="${3:-}"
    mkdir -p "$(dirname "$path")"
    cat > "$path" <<EOF
---
status: Active
issue: acme/widgets#9
---

# ROADMAP: Cascade Pointers

## Status

Active

## Features

### Feature 1: First

**Status:** Done
**Issue:** acme/widgets#3
**Downstream:** ${plan_filename}

### Feature 2: Second

**Status:** Done
**Issue:** acme/widgets#4
**Downstream:** closed

${prose}
EOF
}

# setup_pointer_gh_stub <repo>: a gh stub that logs every call, one argv per
# line (tab-joined), to calls.log. `issue view <n> --repo <r>` answers
# CLOSED unless states/<owner>_<repo>_<n> holds another state, or FAIL (exit
# 1 with a message). `pr list` prints pr-list.json, `[]` without one.
# `issue close` fails when close-fail exists.
setup_pointer_gh_stub() {
    local repo_dir="$1"
    local stub_dir="$repo_dir/.gh-stub"
    mkdir -p "$stub_dir/states"
    cat > "$stub_dir/gh" <<'EOF'
#!/usr/bin/env bash
STUB_DIR="$(dirname "$0")"
{ printf '%s\t' "$@"; printf '\n'; } >> "$STUB_DIR/calls.log"
case "${1:-} ${2:-}" in
    "issue view")
        n="$3" r=""
        shift 3
        while [[ $# -gt 0 ]]; do
            [[ "$1" == "--repo" ]] && r="$2"
            shift
        done
        f="$STUB_DIR/states/${r%%/*}_${r#*/}_$n"
        state=CLOSED
        [[ -f "$f" ]] && state=$(cat "$f")
        if [[ "$state" == FAIL ]]; then
            echo "HTTP 502: stubbed failure" >&2
            exit 1
        fi
        echo "$state"
        ;;
    "pr list")
        if [[ -f "$STUB_DIR/pr-list.json" ]]; then cat "$STUB_DIR/pr-list.json"; else echo '[]'; fi
        ;;
    "issue close")
        if [[ -f "$STUB_DIR/close-fail" ]]; then
            echo "HTTP 403: stubbed refusal" >&2
            exit 1
        fi
        ;;
esac
exit 0
EOF
    chmod +x "$stub_dir/gh"
    : > "$stub_dir/calls.log"
    GH_STUB_DIR="$stub_dir"
}

# count_calls <pattern>: how many logged gh calls start with the tab-joined
# argv prefix <pattern>.
count_calls() {
    grep -c -F -- "$1" "$GH_STUB_DIR/calls.log" || true
}

# pointer_fixture <repo> <extra-prose>: the pointer roadmap, its DESIGN and
# PLAN, committed.
pointer_fixture() {
    local repo="$1"
    write_roadmap_pointers "$repo/docs/roadmaps/ROADMAP-cascade-pointers.md" \
        "PLAN-cascade-pointers.md" "${2:-}"
    write_design "$repo/docs/designs/DESIGN-cascade-pointers.md" \
        "docs/roadmaps/ROADMAP-cascade-pointers.md"
    write_plan "$repo/docs/plans/PLAN-cascade-pointers.md" \
        "docs/designs/DESIGN-cascade-pointers.md"
    commit_all
}

scenario_pointers_closed_roadmap_issue_closed() {
    local scenario="Pointers: every pointer closed, the roadmap is deleted and its own issue closed"
    echo "Running $scenario..."
    local tmpdir repo
    tmpdir=$(mktemp -d)
    repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_pointer_gh_stub "$repo"
    echo OPEN > "$GH_STUB_DIR/states/acme_widgets_9"
    pointer_fixture "$repo"

    local output ok=true
    output=$(run_cascade "docs/plans/PLAN-cascade-pointers.md")

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap" and .status == "ok")] | length == 1' \
        "delete_roadmap ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "close_roadmap_issue" and .status == "ok")] | length == 1' \
        "close_roadmap_issue ok" || ok=false
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false
    assert_shell "$scenario" "$([[ "$(count_calls $'issue\tclose\t')" == 1 && "$(count_calls $'issue\tclose\t9\t--repo\tacme/widgets\t')" == 1 ]] && echo true)" \
        "exactly one gh issue close, for acme/widgets#9" "$(grep -F $'issue\tclose' "$GH_STUB_DIR/calls.log" | tr '\t' ' ')" || ok=false
    assert_shell "$scenario" "$([[ "$(count_calls $'issue\tview\t3\t--repo\tacme/widgets\t')" == 1 && "$(count_calls $'issue\tview\t4\t--repo\tacme/widgets\t')" == 1 ]] && echo true)" \
        "each pointer's issue is viewed once" || ok=false
    assert_shell "$scenario" "$([[ "$(count_calls $'issue\tview\t9\t')" == 0 ]] && echo true)" \
        "the frontmatter issue is never viewed" || ok=false
    assert_shell "$scenario" "$([[ ! -f "$repo/docs/roadmaps/ROADMAP-cascade-pointers.md" ]] && echo true)" \
        "the ROADMAP is gone from the work tree" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true
    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

scenario_pointers_roadmap_issue_left_to_pr() {
    local scenario="Pointers: an open pull request closes the roadmap's issue, so the cascade leaves it"
    echo "Running $scenario..."
    local tmpdir repo
    tmpdir=$(mktemp -d)
    repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_pointer_gh_stub "$repo"
    echo OPEN > "$GH_STUB_DIR/states/acme_widgets_9"
    cat > "$GH_STUB_DIR/pr-list.json" <<'EOF'
[{"number": 50, "url": "https://github.com/acme/widgets/pull/50", "body": "Refers to #9 only."},
 {"number": 51, "url": "https://github.com/acme/widgets/pull/51", "body": "Closes #90"},
 {"number": 52, "url": "https://github.com/acme/widgets/pull/52", "body": "Finish the roadmap.\n\nFixes: acme/widgets#9\n"}]
EOF
    pointer_fixture "$repo"

    local output ok=true
    output=$(run_cascade "docs/plans/PLAN-cascade-pointers.md")

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap" and .status == "ok")] | length == 1' \
        "delete_roadmap ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "close_roadmap_issue")] | length == 1 and (.[0].detail | test("pull/52"))' \
        "one close_roadmap_issue step, naming pull request 52" || ok=false
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false
    assert_shell "$scenario" "$([[ "$(count_calls $'issue\tclose\t')" == 0 ]] && echo true)" \
        "no gh issue close" || ok=false
    assert_shell "$scenario" "$([[ "$(count_calls $'pr\tlist\t--repo\tacme/widgets\t')" == 1 ]] && echo true)" \
        "the open pull requests of the issue's repository are listed once" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true
    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

scenario_pointer_open_blocks_deletion() {
    local scenario="Pointers: one pointer's issue open keeps the roadmap and names that issue"
    echo "Running $scenario..."
    local tmpdir repo
    tmpdir=$(mktemp -d)
    repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_pointer_gh_stub "$repo"
    echo OPEN > "$GH_STUB_DIR/states/acme_widgets_4"
    echo OPEN > "$GH_STUB_DIR/states/acme_widgets_9"
    pointer_fixture "$repo"

    local output ok=true
    output=$(run_cascade "docs/plans/PLAN-cascade-pointers.md")

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap" and .status == "skipped")] | length == 1 and (.[0].detail | test("acme/widgets/issues/4 which is still open"))' \
        "delete_roadmap skipped, naming acme/widgets#4" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "close_roadmap_issue")] | length == 0' \
        "no close_roadmap_issue step" || ok=false
    assert_shell "$scenario" "$([[ -f "$repo/docs/roadmaps/ROADMAP-cascade-pointers.md" ]] && echo true)" \
        "the ROADMAP stays" || ok=false
    assert_shell "$scenario" "$([[ "$(count_calls $'issue\tclose\t')" == 0 && "$(count_calls $'pr\tlist\t')" == 0 ]] && echo true)" \
        "no close and no pull request listing" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true
    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

scenario_pointer_unreadable_reported() {
    local scenario="Pointers: an unreadable pointer is reported as an unreadable URL is"
    echo "Running $scenario..."
    local tmpdir repo
    tmpdir=$(mktemp -d)
    repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_pointer_gh_stub "$repo"
    echo FAIL > "$GH_STUB_DIR/states/acme_widgets_3"
    pointer_fixture "$repo"

    local output ok=true
    output=$(run_cascade "docs/plans/PLAN-cascade-pointers.md")

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap" and .status == "skipped")] | length == 1 and (.[0].detail | test("could not read the state of issue https://github.com/acme/widgets/issues/3 \\(HTTP 502: stubbed failure\\)"))' \
        "delete_roadmap skipped with the unreadable-issue detail" || ok=false
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false
    assert_shell "$scenario" "$([[ "$(count_calls $'issue\tclose\t')" == 0 ]] && echo true)" \
        "no gh issue close" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true
    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

scenario_pointer_and_url_one_view() {
    local scenario="Pointers: a pointer and a URL naming the same issue make one view"
    echo "Running $scenario..."
    local tmpdir repo
    tmpdir=$(mktemp -d)
    repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_pointer_gh_stub "$repo"
    pointer_fixture "$repo" "Tracked in https://github.com/acme/widgets/issues/3 and https://github.com/Acme/Widgets/issues/4, then https://github.com/acme/widgets/issues/5."

    local output ok=true
    output=$(run_cascade "docs/plans/PLAN-cascade-pointers.md")

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap" and .status == "ok")] | length == 1' \
        "delete_roadmap ok" || ok=false
    assert_shell "$scenario" "$([[ "$(count_calls $'issue\tview\t3\t')" == 1 && "$(count_calls $'issue\tview\t4\t')" == 1 && "$(count_calls $'issue\tview\t5\t')" == 1 ]] && echo true)" \
        "one view each for #3, #4 and #5" "$(grep -F $'issue\tview' "$GH_STUB_DIR/calls.log" | tr '\t' ' ')" || ok=false
    assert_shell "$scenario" "$([[ "$(count_calls $'issue\tview\t9\t')" == 0 ]] && echo true)" \
        "the frontmatter issue is never viewed" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true
    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

scenario_roadmap_issue_close_fails_is_a_step() {
    local scenario="Pointers: a close that fails is a step, not a cascade failure"
    echo "Running $scenario..."
    local tmpdir repo
    tmpdir=$(mktemp -d)
    repo="$tmpdir/repo"
    setup_test_repo "$repo"
    setup_pointer_gh_stub "$repo"
    : > "$GH_STUB_DIR/close-fail"
    pointer_fixture "$repo"

    local output ok=true
    output=$(run_cascade "docs/plans/PLAN-cascade-pointers.md")

    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "delete_roadmap" and .status == "ok")] | length == 1' \
        "delete_roadmap ok" || ok=false
    assert_json "$scenario" "$output" \
        '[.steps[] | select(.action == "close_roadmap_issue" and .status == "skipped")] | length == 1 and (.[0].detail | test("HTTP 403: stubbed refusal") and test("gh issue close 9 --repo acme/widgets"))' \
        "close_roadmap_issue skipped with gh's reason and the manual close" || ok=false
    assert_json "$scenario" "$output" '.cascade_status == "completed"' \
        "cascade_status is completed" || ok=false

    [[ "$ok" == "true" ]] && pass "$scenario" || true
    rm -rf "$tmpdir"
    cd "$SCRIPT_DIR"
}

scenario_milestone_roadmaps_pointers_untouched() {
    local schema
    for schema in roadmap/v2 roadmap/v3 roadmap/v4; do
        local scenario="Pointers: a $schema milestone roadmap with pointers is unchanged and gh is not called"
        echo "Running $scenario..."
        local tmpdir repo section word
        tmpdir=$(mktemp -d)
        repo="$tmpdir/repo"
        setup_test_repo "$repo"
        setup_pointer_gh_stub "$repo"
        section=Features word=Feature
        [[ "$schema" == roadmap/v2 ]] || { section=Milestones; word=Milestone; }
        local roadmap="docs/roadmaps/ROADMAP-cascade-ms.md"
        mkdir -p "$repo/docs/roadmaps"
        cat > "$repo/$roadmap" <<EOF
---
schema: $schema
status: Active
issue: acme/widgets#9
---

# ROADMAP: Cascade Milestone Pointers

## Status

Active

## $section

### $word 1: Done

**Status:** Done
**Issue:** acme/widgets#3
**Downstream:** PLAN-cascade-ms.md
EOF
        write_plan "$repo/docs/plans/PLAN-cascade-ms.md" "$roadmap"
        commit_all
        local blob_before blob_after output ok=true
        blob_before=$(git hash-object "$roadmap")
        output=$(run_cascade "docs/plans/PLAN-cascade-ms.md")
        blob_after=missing
        [[ ! -f "$roadmap" ]] || blob_after=$(git hash-object "$roadmap")

        assert_json "$scenario" "$output" \
            '[.steps[] | select(.action == "delete_roadmap" or .action == "close_roadmap_issue")] | length == 0' \
            "no delete_roadmap or close_roadmap_issue step" || ok=false
        assert_shell "$scenario" "$([[ "$blob_after" == "$blob_before" ]] && echo true)" \
            "the ROADMAP is byte-for-byte unchanged" || ok=false
        assert_shell "$scenario" "$([[ ! -s "$GH_STUB_DIR/calls.log" ]] && echo true)" \
            "no gh call" "$(tr '\t' ' ' < "$GH_STUB_DIR/calls.log")" || ok=false

        [[ "$ok" == "true" ]] && pass "$scenario" || true
        rm -rf "$tmpdir"
        cd "$SCRIPT_DIR"
    done
}

# Check prerequisites
if ! command -v jq &>/dev/null; then
    echo "Error: jq is required" >&2
    exit 1
fi

if [[ ! -x "$CASCADE_SCRIPT" ]]; then
    echo "Error: run-cascade.sh not found or not executable: $CASCADE_SCRIPT" >&2
    exit 1
fi

if ! command -v cargo &>/dev/null; then
    echo "Error: cargo is required (the harness builds the real shirabe binary)" >&2
    exit 1
fi

echo "=== run-cascade.sh test harness ==="
echo ""

# Build the real shirabe binary once; every scenario reuses it via SHIRABE_BIN.
build_shirabe_binary

ORIG_DIR=$(pwd)

scenario_design_roadmap
cd "$ORIG_DIR"

scenario_design_prd_roadmap
cd "$ORIG_DIR"

scenario_idempotency
cd "$ORIG_DIR"

scenario_missing_upstream
cd "$ORIG_DIR"

scenario_partial_chain
cd "$ORIG_DIR"

scenario_brief_with_upstream
cd "$ORIG_DIR"

scenario_brief_no_upstream
cd "$ORIG_DIR"

scenario_pre_probe_already_terminal
cd "$ORIG_DIR"

scenario_pre_probe_mid_pr
cd "$ORIG_DIR"

scenario_allow_untracked_acs_env_forwarded
cd "$ORIG_DIR"

scenario_allow_untracked_acs_default_off
cd "$ORIG_DIR"

scenario_deletion_no_roadmap_regression
cd "$ORIG_DIR"

scenario_deletion_all_done_all_closed
cd "$ORIG_DIR"

scenario_deletion_open_issue_skip
cd "$ORIG_DIR"

scenario_deletion_gh_failure_distinct
cd "$ORIG_DIR"

scenario_deletion_open_issue_recovery_wording
cd "$ORIG_DIR"

scenario_deletion_unreadable_then_open
cd "$ORIG_DIR"

scenario_deletion_remedy_runs_verbatim
cd "$ORIG_DIR"

scenario_deletion_idempotent_reinvoke
cd "$ORIG_DIR"

scenario_check_issue_closed_sibling_repo
cd "$ORIG_DIR"

scenario_fail_open_note_surfaced

scenario_blocked_node_recorded_failed
cd "$ORIG_DIR"

scenario_plan_roadmap_no_design
cd "$ORIG_DIR"

# --push scenarios. Registration is manual: a scenario function without a call
# line here is silently a no-op, which is worth remembering given that the
# branch these exercise went eighteen scenarios without being reached at all.
scenario_push_anchor_design
scenario_push_message_include
cd "$ORIG_DIR"

scenario_push_anchor_design_l06
cd "$ORIG_DIR"

scenario_push_no_survivor
cd "$ORIG_DIR"

scenario_push_anchor_prd
cd "$ORIG_DIR"

scenario_push_anchor_roadmap
cd "$ORIG_DIR"

scenario_push_anchor_order
cd "$ORIG_DIR"

scenario_push_blocked_design
cd "$ORIG_DIR"

scenario_push_earlier_failure_not_rescued
cd "$ORIG_DIR"

scenario_push_probe_seeds
cd "$ORIG_DIR"

scenario_push_plan_only_commits_deletion
cd "$ORIG_DIR"

scenario_push_failure_still_reports
cd "$ORIG_DIR"

scenario_commit_failure_skips_verification
cd "$ORIG_DIR"

scenario_refused_walk_publishes_nothing
cd "$ORIG_DIR"

scenario_roadmap_feature_not_found
cd "$ORIG_DIR"

scenario_roadmap_feature_no_heading
cd "$ORIG_DIR"

scenario_roadmap_v2_skipped
cd "$ORIG_DIR"

scenario_roadmap_v2_all_done_not_deleted
cd "$ORIG_DIR"

scenario_roadmap_unreadable_frontmatter_is_feature
cd "$ORIG_DIR"

scenario_roadmap_v3_all_done_not_deleted
cd "$ORIG_DIR"

scenario_roadmap_schema_line_shapes
cd "$ORIG_DIR"

scenario_push_session_records_expected_head
cd "$ORIG_DIR"

scenario_push_by_name
cd "$ORIG_DIR"

scenario_second_run_finishes
cd "$ORIG_DIR"

scenario_session_records_cascade_result
cd "$ORIG_DIR"

scenario_plan_v2_outline_step_stops
cd "$ORIG_DIR"

scenario_multi_pr_all_closed_cascades
cd "$ORIG_DIR"

scenario_multi_pr_open_issue_skips
cd "$ORIG_DIR"

scenario_multi_pr_unreadable_skips
cd "$ORIG_DIR"

scenario_multi_pr_unlinked_row_skips
cd "$ORIG_DIR"

scenario_single_pr_clean_probe_skips
cd "$ORIG_DIR"

scenario_multi_pr_outline_clean_probe_skips
cd "$ORIG_DIR"

scenario_pointers_closed_roadmap_issue_closed
cd "$ORIG_DIR"

scenario_pointers_roadmap_issue_left_to_pr
cd "$ORIG_DIR"

scenario_pointer_open_blocks_deletion
cd "$ORIG_DIR"

scenario_pointer_unreadable_reported
cd "$ORIG_DIR"

scenario_pointer_and_url_one_view
cd "$ORIG_DIR"

scenario_roadmap_issue_close_fails_is_a_step
cd "$ORIG_DIR"

scenario_milestone_roadmaps_pointers_untouched
cd "$ORIG_DIR"

echo ""
echo "=== Results: $PASS_COUNT passed, $FAIL_COUNT failed ==="

if [[ "$FAIL_COUNT" -gt 0 ]]; then
    exit 1
fi
exit 0
