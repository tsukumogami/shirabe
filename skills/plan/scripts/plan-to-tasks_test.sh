#!/usr/bin/env bash
#
# plan-to-tasks_test.sh - Tests for plan-to-tasks.sh
#
# Exercises multi-pr parsing, single-pr parsing, diamond dependency graphs, and
# coordinated-mode (repo, pr_group) contraction on both the table path and the
# outline path (two-node DAG, gate nodes, per-node REPO/PR_GROUP/ISSUES/
# ISSUE_SOURCE vars, the X->Y->X contraction-cycle resolution, and
# irreducible-atomicity refusal), and `plan/v2` step plans in single-pr and
# multi-pr (step-<N> task names, declared edges, an outline step waiting on
# the step before it, and the tracking-level refusal).
#
# Usage:
#   bash plan-to-tasks_test.sh
#
# Exit codes:
#   0 - All tests passed
#   1 - One or more tests failed

set -euo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PARSER_SCRIPT="$SCRIPT_DIR/plan-to-tasks.sh"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
# No case here needs GitHub: a stand-in gh answers as one with no sign-in.
export PATH="$REPO_ROOT/scripts/lib/stand-in-gh:$PATH"
TEST_DIR=""
PASS_COUNT=0
FAIL_COUNT=0

# The single-pr path reads `## Issue Outlines` through `shirabe plan outlines`
# rather than parsing it here, so the suite needs the real binary. Built once
# and pinned via SHIRABE_BIN so every scenario exercises the genuine
# integration point, the same way run-cascade_test.sh does for finalize-chain.
build_shirabe_binary() {
    if [[ -n "${SHIRABE_BIN:-}" && -x "${SHIRABE_BIN:-}" ]]; then
        echo "Using pre-set SHIRABE_BIN=$SHIRABE_BIN" >&2
        return 0
    fi
    echo "Building shirabe release binary (cargo build --release -p shirabe)..." >&2
    if ! ( cd "$REPO_ROOT" && cargo build --release -p shirabe ) >&2; then
        echo "Error: failed to build the shirabe release binary" >&2
        exit 1
    fi
    SHIRABE_BIN="$REPO_ROOT/target/release/shirabe"
    if [[ ! -x "$SHIRABE_BIN" ]]; then
        echo "Error: built binary not found or not executable: $SHIRABE_BIN" >&2
        exit 1
    fi
    export SHIRABE_BIN
}

setup() {
    TEST_DIR=$(mktemp -d)
}

teardown() {
    rm -rf "$TEST_DIR"
}

fail() {
    local test_name="$1"
    local reason="$2"
    echo "FAIL: $test_name - $reason" >&2
    ((FAIL_COUNT++)) || true
}

pass() {
    local test_name="$1"
    echo "PASS: $test_name" >&2
    ((PASS_COUNT++)) || true
}

# ── Fixture A: multi-pr mode ──
# Two issues: #10 has no deps, #11 depends on #10.
test_multi_pr_basic() {
    local name="multi-pr basic dependency"
    setup

    cat > "$TEST_DIR/plan-multi.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: multi-pr
milestone: "Test Milestone"
issue_count: 2
---

# PLAN: test

## Status

Active

## Scope Summary

Test plan for multi-pr mode parsing.

## Decomposition Strategy

Horizontal.

## Issue Outlines

_(omitted in multi-pr mode)_

## Implementation Issues

| Issue | Title | Complexity | Dependencies |
|-------|-------|------------|--------------|
| #10 | feat: add foundation | testable | None |
| #11 | feat: add extension | simple | #10 |

## Dependency Graph

```mermaid
graph LR
    I10["#10: add foundation"]
    I11["#11: add extension"]
    I10 --> I11
```

## Implementation Sequence

Critical path: Issue 10 -> Issue 11.
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-multi.md" 2>/dev/null)

    # Assert: valid JSON array with 2 elements
    local count
    count=$(echo "$output" | jq 'length' 2>/dev/null) || true
    if [[ "$count" != "2" ]]; then
        fail "$name" "expected 2 elements, got: $count (output: $output)"
        teardown
        return
    fi
    pass "$name (array length)"

    # Assert: issue-10 has no waits_on
    local waits_10
    waits_10=$(echo "$output" | jq -r '.[] | select(.name == "issue-10") | .waits_on | length' 2>/dev/null) || true
    if [[ "$waits_10" != "0" ]]; then
        fail "$name" "issue-10 should have empty waits_on, got length: $waits_10"
    else
        pass "$name (issue-10 waits_on empty)"
    fi

    # Assert: issue-11 has waits_on: ["issue-10"]
    local waits_11
    waits_11=$(echo "$output" | jq -r '.[] | select(.name == "issue-11") | .waits_on[0]' 2>/dev/null) || true
    if [[ "$waits_11" != "issue-10" ]]; then
        fail "$name" "issue-11 should wait on issue-10, got: $waits_11"
    else
        pass "$name (issue-11 waits_on issue-10)"
    fi

    # Assert: ISSUE_SOURCE is github
    local issue_source
    issue_source=$(echo "$output" | jq -r '.[] | select(.name == "issue-10") | .vars.ISSUE_SOURCE' 2>/dev/null) || true
    if [[ "$issue_source" != "github" ]]; then
        fail "$name" "expected ISSUE_SOURCE=github, got: $issue_source"
    else
        pass "$name (ISSUE_SOURCE=github)"
    fi

    # Assert: ISSUE_NUMBER correct
    local issue_number
    issue_number=$(echo "$output" | jq -r '.[] | select(.name == "issue-10") | .vars.ISSUE_NUMBER' 2>/dev/null) || true
    if [[ "$issue_number" != "10" ]]; then
        fail "$name" "expected ISSUE_NUMBER=10, got: $issue_number"
    else
        pass "$name (ISSUE_NUMBER=10)"
    fi

    teardown
}

# ── Fixture B: single-pr mode ──
# Two issues: Issue 1 has no deps, Issue 2 blocked by Issue 1.
test_single_pr_basic() {
    local name="single-pr basic dependency"
    setup

    cat > "$TEST_DIR/plan-single.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Test Milestone"
issue_count: 2
---

# PLAN: test

## Status

Draft

## Scope Summary

Test plan for single-pr mode parsing.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: add core parser

**Complexity**: testable

**Goal**: Implement the core parser module.

**Acceptance Criteria**:
- [ ] Parser exists

**Dependencies**: None.

---

### Issue 2: feat: add validator

**Complexity**: simple

**Goal**: Add validation on top of the parser.

**Acceptance Criteria**:
- [ ] Validator exists

**Dependencies**: Blocked by Issue 1.

## Dependency Graph

```mermaid
graph LR
    I1["#1: add core parser"]
    I2["#2: add validator"]
    I1 --> I2
```

## Implementation Sequence

Critical path: Issue 1 -> Issue 2.
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-single.md" 2>/dev/null)

    # Assert: valid JSON array with 2 elements
    local count
    count=$(echo "$output" | jq 'length' 2>/dev/null) || true
    if [[ "$count" != "2" ]]; then
        fail "$name" "expected 2 elements, got: $count (output: $output)"
        teardown
        return
    fi
    pass "$name (array length)"

    # Assert: names start with o-
    local name1
    name1=$(echo "$output" | jq -r '.[0].name' 2>/dev/null) || true
    if [[ ! "$name1" =~ ^o- ]]; then
        fail "$name" "expected name to start with 'o-', got: $name1"
    else
        pass "$name (name starts with o-)"
    fi

    # Assert: ISSUE_SOURCE=plan_outline
    local issue_source
    issue_source=$(echo "$output" | jq -r '.[0].vars.ISSUE_SOURCE' 2>/dev/null) || true
    if [[ "$issue_source" != "plan_outline" ]]; then
        fail "$name" "expected ISSUE_SOURCE=plan_outline, got: $issue_source"
    else
        pass "$name (ISSUE_SOURCE=plan_outline)"
    fi

    # Assert: Issue 2 waits_on contains Issue 1's name
    local issue1_name
    issue1_name=$(echo "$output" | jq -r '.[0].name' 2>/dev/null) || true
    local issue2_waits
    issue2_waits=$(echo "$output" | jq -r '.[1].waits_on[0]' 2>/dev/null) || true
    if [[ "$issue2_waits" != "$issue1_name" ]]; then
        fail "$name" "Issue 2 should wait on '${issue1_name}', got: $issue2_waits"
    else
        pass "$name (issue 2 waits_on issue 1)"
    fi

    # Assert: Issue 1 has no waits_on
    local waits_1
    waits_1=$(echo "$output" | jq -r '.[0].waits_on | length' 2>/dev/null) || true
    if [[ "$waits_1" != "0" ]]; then
        fail "$name" "Issue 1 should have empty waits_on, got length: $waits_1"
    else
        pass "$name (issue 1 waits_on empty)"
    fi

    teardown
}

# ── Fixture C: diamond dependency (single-pr) ──
# Four issues: 1->2, 1->3, 2->4, 3->4
test_single_pr_diamond() {
    local name="single-pr diamond dependency"
    setup

    cat > "$TEST_DIR/plan-diamond.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Diamond Test"
issue_count: 4
---

# PLAN: diamond-test

## Status

Draft

## Scope Summary

Diamond dependency test plan.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: foundation layer

**Complexity**: testable

**Goal**: Build the foundation.

**Acceptance Criteria**:
- [ ] Foundation exists

**Dependencies**: None.

---

### Issue 2: feat: left branch

**Complexity**: simple

**Goal**: Left branch implementation.

**Acceptance Criteria**:
- [ ] Left branch exists

**Dependencies**: Blocked by Issue 1.

---

### Issue 3: feat: right branch

**Complexity**: simple

**Goal**: Right branch implementation.

**Acceptance Criteria**:
- [ ] Right branch exists

**Dependencies**: Blocked by Issue 1.

---

### Issue 4: feat: integration layer

**Complexity**: testable

**Goal**: Integrate left and right branches.

**Acceptance Criteria**:
- [ ] Integration exists

**Dependencies**: Blocked by Issue 2, Issue 3.

## Dependency Graph

```mermaid
graph LR
    I1["#1: foundation layer"]
    I2["#2: left branch"]
    I3["#3: right branch"]
    I4["#4: integration layer"]
    I1 --> I2
    I1 --> I3
    I2 --> I4
    I3 --> I4
```

## Implementation Sequence

Critical path: Issue 1 -> Issue 2 -> Issue 4.
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-diamond.md" 2>/dev/null)

    # Assert: valid JSON array with 4 elements
    local count
    count=$(echo "$output" | jq 'length' 2>/dev/null) || true
    if [[ "$count" != "4" ]]; then
        fail "$name" "expected 4 elements, got: $count (output: $output)"
        teardown
        return
    fi
    pass "$name (array length)"

    # Assert: issue 4 has 2 entries in waits_on
    local issue4_waits_count
    # Find the outline for issue 4 (the integration layer)
    issue4_waits_count=$(echo "$output" | jq '[.[] | select(.name | test("integration"))] | .[0].waits_on | length' 2>/dev/null) || true
    if [[ "$issue4_waits_count" != "2" ]]; then
        fail "$name" "issue 4 (integration) should have 2 waits_on, got: $issue4_waits_count"
    else
        pass "$name (issue 4 has 2 waits_on)"
    fi

    # Assert: issue 1 has no waits_on
    local issue1_waits
    issue1_waits=$(echo "$output" | jq '[.[] | select(.name | test("foundation"))] | .[0].waits_on | length' 2>/dev/null) || true
    if [[ "$issue1_waits" != "0" ]]; then
        fail "$name" "issue 1 (foundation) should have 0 waits_on, got: $issue1_waits"
    else
        pass "$name (issue 1 has 0 waits_on)"
    fi

    # Assert: issues 2 and 3 each have 1 waits_on (issue 1)
    local issue2_waits
    issue2_waits=$(echo "$output" | jq '[.[] | select(.name | test("left"))] | .[0].waits_on | length' 2>/dev/null) || true
    if [[ "$issue2_waits" != "1" ]]; then
        fail "$name" "issue 2 (left branch) should have 1 waits_on, got: $issue2_waits"
    else
        pass "$name (issue 2 has 1 waits_on)"
    fi

    local issue3_waits
    issue3_waits=$(echo "$output" | jq '[.[] | select(.name | test("right"))] | .[0].waits_on | length' 2>/dev/null) || true
    if [[ "$issue3_waits" != "1" ]]; then
        fail "$name" "issue 3 (right branch) should have 1 waits_on, got: $issue3_waits"
    else
        pass "$name (issue 3 has 1 waits_on)"
    fi

    teardown
}

# ── Test: exit 1 on missing file ──
# ── Fixture: issueless multi-pr (tracking_level: none) ──
# A multi-pr PLAN whose tracking level is `none` has no GitHub issues,
# so no `#N` exists to key work items on. It keys on the PLAN's own
# outlines instead, reusing the single-pr parser and local-id algorithm
# with a distinct prefix and ISSUE_SOURCE.
test_issueless_multi_pr() {
    local name="issueless multi-pr keys on outlines"
    setup

    cat > "$TEST_DIR/plan-issueless.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: multi-pr
tracking_level: none
milestone: "Test Milestone"
issue_count: 2
split_rationale: |
  Hard Constraint. Fixture plan.
---

# PLAN: test

## Status

Active

## Scope Summary

Issueless multi-pr plan.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: add foundation

**Complexity**: testable

**Goal**: Build the shared foundation.

**Acceptance Criteria**:
- [ ] Foundation exists

**Dependencies**: None.

---

### Issue 2: feat: add extension

**Complexity**: simple

**Goal**: Extend the foundation.

**Acceptance Criteria**:
- [ ] Extension exists

**Dependencies**: Blocked by Issue 1.

## Implementation Sequence

Critical path: Issue 1 -> Issue 2.
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-issueless.md" 2>/dev/null)

    local count
    count=$(echo "$output" | jq 'length' 2>/dev/null) || true
    if [[ "$count" != "2" ]]; then
        fail "$name" "expected 2 elements, got: $count (output: $output)"
        teardown
        return
    fi
    pass "$name (array length)"

    # Distinct prefix: m- rather than single-pr's o-.
    local name1
    name1=$(echo "$output" | jq -r '.[0].name' 2>/dev/null) || true
    if [[ ! "$name1" =~ ^m- ]]; then
        fail "$name" "expected name to start with 'm-', got: $name1"
    else
        pass "$name (name starts with m-)"
    fi

    local issue_source
    issue_source=$(echo "$output" | jq -r '.[0].vars.ISSUE_SOURCE' 2>/dev/null) || true
    if [[ "$issue_source" != "plan_item" ]]; then
        fail "$name" "expected ISSUE_SOURCE=plan_item, got: $issue_source"
    else
        pass "$name (ISSUE_SOURCE=plan_item)"
    fi

    # The fixture carries a real dependency edge on purpose: over an
    # empty edge set "every edge resolves" is vacuously true, and an
    # implementation that emitted no edges at all would pass.
    local issue2_waits
    issue2_waits=$(echo "$output" | jq -r '.[1].waits_on[0]' 2>/dev/null) || true
    if [[ "$issue2_waits" != "$name1" ]]; then
        fail "$name" "Issue 2 should wait on '${name1}', got: $issue2_waits"
    else
        pass "$name (dependency edge resolves)"
    fi

    # No ISSUE_NUMBER: the whole point is that no GitHub issue exists.
    local issue_number
    issue_number=$(echo "$output" | jq -r '.[0].vars.ISSUE_NUMBER // "absent"' 2>/dev/null) || true
    if [[ "$issue_number" != "absent" ]]; then
        fail "$name" "expected no ISSUE_NUMBER, got: $issue_number"
    else
        pass "$name (no ISSUE_NUMBER emitted)"
    fi

    teardown
}

# A multi-pr PLAN with issues (or with no tracking_level at all, the
# pre-existing shape) still takes the '#N' path unchanged.
test_multi_pr_with_issues_unchanged() {
    local name="multi-pr with issues still keys on #N"
    setup

    cat > "$TEST_DIR/plan-tracked.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: multi-pr
tracking_level: issues-and-milestone
milestone: "Test Milestone"
issue_count: 1
split_rationale: |
  Hard Constraint. Fixture plan.
---

# PLAN: test

## Status

Active

## Scope Summary

Tracked multi-pr plan.

## Decomposition Strategy

Horizontal.

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#41: feat: add thing](https://github.com/o/r/issues/41) | None | simple |

## Dependency Graph

```mermaid
graph LR
    I1["#41"]
```

## Implementation Sequence

Only one issue.
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-tracked.md" 2>/dev/null)

    local issue_source
    issue_source=$(echo "$output" | jq -r '.[0].vars.ISSUE_SOURCE' 2>/dev/null) || true
    if [[ "$issue_source" != "github" ]]; then
        fail "$name" "expected ISSUE_SOURCE=github, got: $issue_source"
    else
        pass "$name (ISSUE_SOURCE=github)"
    fi

    local issue_number
    issue_number=$(echo "$output" | jq -r '.[0].vars.ISSUE_NUMBER' 2>/dev/null) || true
    if [[ "$issue_number" != "41" ]]; then
        fail "$name" "expected ISSUE_NUMBER=41, got: $issue_number"
    else
        pass "$name (ISSUE_NUMBER preserved)"
    fi

    teardown
}

# An unrecognized tracking_level falls through to the mode-derived
# default rather than redirecting extraction.
test_unrecognized_tracking_level_falls_through() {
    local name="unrecognized tracking_level falls through"
    setup

    cat > "$TEST_DIR/plan-bogus.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: multi-pr
tracking_level: nonsense
milestone: "Test Milestone"
issue_count: 1
split_rationale: |
  Hard Constraint. Fixture plan.
---

# PLAN: test

## Status

Active

## Scope Summary

Bogus tracking level.

## Decomposition Strategy

Horizontal.

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#7: feat: add thing](https://github.com/o/r/issues/7) | None | simple |

## Dependency Graph

```mermaid
graph LR
    I1["#7"]
```

## Implementation Sequence

Only one issue.
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-bogus.md" 2>/dev/null)

    local issue_source
    issue_source=$(echo "$output" | jq -r '.[0].vars.ISSUE_SOURCE' 2>/dev/null) || true
    if [[ "$issue_source" != "github" ]]; then
        fail "$name" "expected fall-through to github, got: $issue_source"
    else
        pass "$name (falls through to the mode default)"
    fi

    teardown
}

test_missing_file_exit_code() {
    local name="exit 1 on missing file"

    local exit_code=0
    "$PARSER_SCRIPT" "/nonexistent/path/PLAN.md" 2>/dev/null || exit_code=$?

    if [[ "$exit_code" -eq 1 ]]; then
        pass "$name"
    else
        fail "$name" "expected exit code 1, got: $exit_code"
    fi
}

# ── Test: exit 2 on wrong schema ──
test_wrong_schema_exit_code() {
    local name="exit 2 on wrong schema"
    setup

    cat > "$TEST_DIR/bad-schema.md" <<'FIXTURE'
---
schema: plan/v2
status: Draft
execution_mode: single-pr
milestone: "Test"
issue_count: 1
---

# PLAN: test
FIXTURE

    local exit_code=0
    "$PARSER_SCRIPT" "$TEST_DIR/bad-schema.md" 2>/dev/null || exit_code=$?

    if [[ "$exit_code" -eq 2 ]]; then
        pass "$name"
    else
        fail "$name" "expected exit code 2, got: $exit_code"
    fi

    teardown
}

# ── Test: exit 2 on missing execution_mode ──
test_missing_execution_mode() {
    local name="exit 2 on missing execution_mode"
    setup

    cat > "$TEST_DIR/no-mode.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
milestone: "Test"
issue_count: 1
---

# PLAN: test
FIXTURE

    local exit_code=0
    "$PARSER_SCRIPT" "$TEST_DIR/no-mode.md" 2>/dev/null || exit_code=$?

    if [[ "$exit_code" -eq 2 ]]; then
        pass "$name"
    else
        fail "$name" "expected exit code 2, got: $exit_code"
    fi

    teardown
}

# ── Test: <<ISSUE:N>> placeholder dependencies (single-pr) ──
test_single_pr_placeholder_deps() {
    local name="single-pr <<ISSUE:N>> placeholder deps"
    setup

    cat > "$TEST_DIR/plan-placeholder.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Placeholder Test"
issue_count: 3
---

# PLAN: placeholder-test

## Status

Draft

## Scope Summary

Test plan for placeholder dependency format.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: add base component

**Goal**: Build the base.

**Dependencies**: None.

---

### Issue 2: feat: add middle layer

**Goal**: Add middle layer.

**Dependencies**: None.

---

### Issue 3: feat: add top layer

**Goal**: Add top layer dependent on Issue 2.

**Dependencies**: <<ISSUE:2>>

## Dependency Graph

(omitted)

## Implementation Sequence

Critical path: Issue 2 -> Issue 3.
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-placeholder.md" 2>/dev/null)

    # Assert: valid JSON array with 3 elements
    local count
    count=$(echo "$output" | jq 'length' 2>/dev/null) || true
    if [[ "$count" != "3" ]]; then
        fail "$name" "expected 3 elements, got: $count (output: $output)"
        teardown
        return
    fi
    pass "$name (array length)"

    # Assert: Issue 3 waits_on Issue 2's generated name
    local issue2_name issue3_waits
    issue2_name=$(echo "$output" | jq -r '.[1].name' 2>/dev/null) || true
    issue3_waits=$(echo "$output" | jq -r '.[2].waits_on[0]' 2>/dev/null) || true
    if [[ "$issue3_waits" != "$issue2_name" ]]; then
        fail "$name" "Issue 3 should wait on '${issue2_name}', got: $issue3_waits"
    else
        pass "$name (<<ISSUE:2>> resolves to issue 2 name)"
    fi

    # Assert: Issue 1 and Issue 2 have no waits_on
    local waits_1 waits_2
    waits_1=$(echo "$output" | jq -r '.[0].waits_on | length' 2>/dev/null) || true
    waits_2=$(echo "$output" | jq -r '.[1].waits_on | length' 2>/dev/null) || true
    if [[ "$waits_1" != "0" || "$waits_2" != "0" ]]; then
        fail "$name" "Issues 1 and 2 should have empty waits_on, got: $waits_1, $waits_2"
    else
        pass "$name (issues 1 and 2 have no waits_on)"
    fi

    teardown
}

# ── Test: section-header ### Dependencies format (single-pr) ──
test_single_pr_section_header_deps() {
    local name="single-pr section-header ### Dependencies deps"
    setup

    cat > "$TEST_DIR/plan-section-deps.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Section Header Test"
issue_count: 2
---

# PLAN: section-header-test

## Status

Draft

## Scope Summary

Test plan for section-header dependency format.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: add foundation layer

**Goal**: Build the foundation.

**Dependencies**: None.

---

### Issue 2: feat: add extension layer

**Goal**: Add extension.

### Dependencies

Issue 1

## Dependency Graph

(omitted)

## Implementation Sequence

Critical path: Issue 1 -> Issue 2.
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-section-deps.md" 2>/dev/null)

    # Assert: valid JSON array with 2 elements
    local count
    count=$(echo "$output" | jq 'length' 2>/dev/null) || true
    if [[ "$count" != "2" ]]; then
        fail "$name" "expected 2 elements, got: $count (output: $output)"
        teardown
        return
    fi
    pass "$name (array length)"

    # Assert: Issue 2 waits_on Issue 1's generated name
    local issue1_name issue2_waits
    issue1_name=$(echo "$output" | jq -r '.[0].name' 2>/dev/null) || true
    issue2_waits=$(echo "$output" | jq -r '.[1].waits_on[0]' 2>/dev/null) || true
    if [[ "$issue2_waits" != "$issue1_name" ]]; then
        fail "$name" "Issue 2 should wait on '${issue1_name}', got: $issue2_waits"
    else
        pass "$name (### Dependencies section resolves to issue 1 name)"
    fi

    # Assert: Issue 1 has no waits_on
    local waits_1
    waits_1=$(echo "$output" | jq -r '.[0].waits_on | length' 2>/dev/null) || true
    if [[ "$waits_1" != "0" ]]; then
        fail "$name" "Issue 1 should have empty waits_on, got length: $waits_1"
    else
        pass "$name (issue 1 waits_on empty)"
    fi

    teardown
}

# ── Test: long title is truncated to 64 chars (single-pr) ──
test_single_pr_name_truncation() {
    local name="single-pr long title truncated to 64 chars"
    setup

    cat > "$TEST_DIR/plan-long-name.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Truncation Test"
issue_count: 1
---

# PLAN: truncation-test

## Status

Draft

## Scope Summary

Test plan for name truncation.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: fix(plan-to-tasks): fix placeholder parsing dependency format and name truncation to avoid koto length errors

**Goal**: Fix all the parsing bugs.

**Dependencies**: None.

## Dependency Graph

(omitted)

## Implementation Sequence

Single issue.
FIXTURE

    local output stderr_output
    stderr_output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-long-name.md" 2>&1 >/dev/null) || true
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-long-name.md" 2>/dev/null)

    # Assert: script emits a truncation warning to stderr
    if grep -qi "truncat" <<<"$stderr_output"; then
        pass "$name (truncation warning emitted)"
    else
        fail "$name" "expected truncation warning on stderr, got: $stderr_output"
    fi

    # Assert: valid JSON (script should not die)
    local count
    count=$(echo "$output" | jq 'length' 2>/dev/null) || true
    if [[ "$count" != "1" ]]; then
        fail "$name" "expected 1 element, got: $count (output: $output)"
        teardown
        return
    fi
    pass "$name (array length)"

    # Assert: generated name is at most 64 chars
    local generated_name name_len
    generated_name=$(echo "$output" | jq -r '.[0].name' 2>/dev/null) || true
    name_len=${#generated_name}
    if [[ $name_len -gt 64 ]]; then
        fail "$name" "expected name length <= 64, got: $name_len (name: $generated_name)"
    else
        pass "$name (name length ${name_len} <= 64)"
    fi

    # Assert: name still starts with o-
    if [[ ! "$generated_name" =~ ^o- ]]; then
        fail "$name" "expected name to start with 'o-', got: $generated_name"
    else
        pass "$name (name starts with o-)"
    fi

    teardown
}

# ── Run all tests ──
# ── Fixture: Type and Files annotations ──

test_single_pr_type_annotation() {
    local name="single-pr **Type**: annotation"
    setup

    cat > "$TEST_DIR/plan.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Test"
issue_count: 2
---

## Issue Outlines

### Issue 1: code issue

**Goal**: Code work.

**Acceptance Criteria**:
- [ ] AC

**Dependencies**: None

**Type**: code

### Issue 2: docs issue

**Goal**: Doc work.

**Acceptance Criteria**:
- [ ] AC

**Dependencies**: None

**Type**: docs
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan.md" 2>/dev/null)

    local i1_type
    i1_type=$(echo "$output" | jq -r '.[0].vars.ISSUE_TYPE // "absent"')
    if [[ "$i1_type" == "code" ]]; then
        pass "$name (Issue 1 ISSUE_TYPE=code)"
    else
        fail "$name (Issue 1 ISSUE_TYPE)" "expected 'code', got '$i1_type'"
    fi

    local i2_type
    i2_type=$(echo "$output" | jq -r '.[1].vars.ISSUE_TYPE // "absent"')
    if [[ "$i2_type" == "docs" ]]; then
        pass "$name (Issue 2 ISSUE_TYPE=docs)"
    else
        fail "$name (Issue 2 ISSUE_TYPE)" "expected 'docs', got '$i2_type'"
    fi

    teardown
}

test_single_pr_missing_type() {
    local name="single-pr missing **Type**: produces no ISSUE_TYPE"
    setup

    cat > "$TEST_DIR/plan.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Test"
issue_count: 1
---

## Issue Outlines

### Issue 1: no type

**Goal**: No type annotation.

**Acceptance Criteria**:
- [ ] AC

**Dependencies**: None
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan.md" 2>/dev/null)

    local has_type
    has_type=$(echo "$output" | jq -r '.[0].vars | has("ISSUE_TYPE")')
    if [[ "$has_type" == "false" ]]; then
        pass "$name (no ISSUE_TYPE key)"
    else
        fail "$name (ISSUE_TYPE key present)" "expected key absent, got: has_key=$has_type"
    fi

    teardown
}

test_single_pr_files_waits_on() {
    local name="single-pr **Files**: shared file generates waits_on"
    setup

    cat > "$TEST_DIR/plan.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Test"
issue_count: 3
---

## Issue Outlines

### Issue 1: writes shared file

**Goal**: First.

**Acceptance Criteria**:
- [ ] AC

**Dependencies**: None

**Files**: `shared/output.md`

### Issue 2: also writes shared file

**Goal**: Second.

**Acceptance Criteria**:
- [ ] AC

**Dependencies**: None

**Files**: `shared/output.md`, `other/file.md`

### Issue 3: writes different file

**Goal**: Third.

**Acceptance Criteria**:
- [ ] AC

**Dependencies**: None

**Files**: `unique/file.md`
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan.md" 2>/dev/null)

    # Issue 1 has no waits_on (it's the first owner of shared/output.md)
    local i1_waits
    i1_waits=$(echo "$output" | jq -r '.[0].waits_on | length')
    if [[ "$i1_waits" == "0" ]]; then
        pass "$name (Issue 1 waits_on empty)"
    else
        fail "$name (Issue 1 waits_on)" "expected 0, got $i1_waits"
    fi

    # Issue 2 waits on Issue 1 because they share shared/output.md
    local i2_waits
    i2_waits=$(echo "$output" | jq -r '.[1].waits_on | length')
    if [[ "$i2_waits" == "1" ]]; then
        pass "$name (Issue 2 waits_on length=1)"
    else
        fail "$name (Issue 2 waits_on length)" "expected 1, got $i2_waits"
    fi

    local i2_waits_name
    i2_waits_name=$(echo "$output" | jq -r '.[1].waits_on[0]')
    if [[ "$i2_waits_name" == "o-writes-shared-file" ]]; then
        pass "$name (Issue 2 waits_on references Issue 1)"
    else
        fail "$name (Issue 2 waits_on target)" "expected 'o-writes-shared-file', got '$i2_waits_name'"
    fi

    # Issue 3 has no shared files, no waits_on
    local i3_waits
    i3_waits=$(echo "$output" | jq -r '.[2].waits_on | length')
    if [[ "$i3_waits" == "0" ]]; then
        pass "$name (Issue 3 no shared file, waits_on empty)"
    else
        fail "$name (Issue 3 waits_on)" "expected 0, got $i3_waits"
    fi

    teardown
}

# ── Test: mixed-case **Type**: annotation normalized to lowercase ──
test_single_pr_type_annotation_mixed_case() {
    local name="single-pr **Type**: mixed-case normalized to lowercase"
    setup

    cat > "$TEST_DIR/plan.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Test"
issue_count: 3
---

## Issue Outlines

### Issue 1: code issue mixed case

**Goal**: Code work.

**Acceptance Criteria**:
- [ ] AC

**Dependencies**: None

**Type**: Code

### Issue 2: docs issue mixed case

**Goal**: Doc work.

**Acceptance Criteria**:
- [ ] AC

**Dependencies**: None

**Type**: Docs

### Issue 3: task issue mixed case

**Goal**: Task work.

**Acceptance Criteria**:
- [ ] AC

**Dependencies**: None

**Type**: Task
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan.md" 2>/dev/null)

    local i1_type
    i1_type=$(echo "$output" | jq -r '.[0].vars.ISSUE_TYPE // "absent"')
    if [[ "$i1_type" == "code" ]]; then
        pass "$name (Issue 1 ISSUE_TYPE=code from 'Code')"
    else
        fail "$name (Issue 1 ISSUE_TYPE)" "expected 'code', got '$i1_type'"
    fi

    local i2_type
    i2_type=$(echo "$output" | jq -r '.[1].vars.ISSUE_TYPE // "absent"')
    if [[ "$i2_type" == "docs" ]]; then
        pass "$name (Issue 2 ISSUE_TYPE=docs from 'Docs')"
    else
        fail "$name (Issue 2 ISSUE_TYPE)" "expected 'docs', got '$i2_type'"
    fi

    local i3_type
    i3_type=$(echo "$output" | jq -r '.[2].vars.ISSUE_TYPE // "absent"')
    if [[ "$i3_type" == "task" ]]; then
        pass "$name (Issue 3 ISSUE_TYPE=task from 'Task')"
    else
        fail "$name (Issue 3 ISSUE_TYPE)" "expected 'task', got '$i3_type'"
    fi

    teardown
}

# ── Fixture: #156 colon-outside-bold form (canonical) ──
# Two-issue single-pr PLAN using **Dependencies**: (colon outside bold).
# Verifies the canonical form continues to parse with the loosened regex.
test_single_pr_deps_colon_outside_bold() {
    local name="single-pr **Dependencies**: colon-outside-bold parses correctly"
    setup

    cat > "$TEST_DIR/plan-outside.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Colon Outside Test"
issue_count: 2
---

# PLAN: colon-outside

## Status

Draft

## Scope Summary

Test for **Dependencies**: (colon outside bold).

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: foundation

**Goal**: Build foundation.

**Acceptance Criteria**:
- [ ] Exists

**Dependencies**: None

---

### Issue 2: feat: extension

**Goal**: Extend foundation.

**Acceptance Criteria**:
- [ ] Exists

**Dependencies**: Blocked by Issue 1
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-outside.md" 2>/dev/null)

    local count
    count=$(echo "$output" | jq 'length' 2>/dev/null) || true
    if [[ "$count" != "2" ]]; then
        fail "$name" "expected 2 issues, got $count"
        teardown
        return
    fi
    pass "$name (array length)"

    local issue1_name
    issue1_name=$(echo "$output" | jq -r '.[0].name')
    local issue2_waits_len
    issue2_waits_len=$(echo "$output" | jq -r '.[1].waits_on | length')
    if [[ "$issue2_waits_len" != "1" ]]; then
        fail "$name" "Issue 2 waits_on length expected 1, got $issue2_waits_len"
    else
        pass "$name (Issue 2 has 1 waits_on edge)"
    fi

    local issue2_waits
    issue2_waits=$(echo "$output" | jq -r '.[1].waits_on[0]')
    if [[ "$issue2_waits" != "$issue1_name" ]]; then
        fail "$name" "Issue 2 waits_on Issue 1's name, got: $issue2_waits"
    else
        pass "$name (Issue 2 waits_on Issue 1)"
    fi

    teardown
}

# ── Fixture: #156 colon-inside-bold form (silently-dropped before fix) ──
# Same PLAN shape as colon-outside but using **Dependencies:** (colon inside bold).
# Before the fix this form was silently dropped — waits_on edges vanished.
# With the loosened regex it parses identically.
test_single_pr_deps_colon_inside_bold() {
    local name="single-pr **Dependencies:** colon-inside-bold parses correctly (#156 AC1.1)"
    setup

    cat > "$TEST_DIR/plan-inside.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Colon Inside Test"
issue_count: 2
---

# PLAN: colon-inside

## Status

Draft

## Scope Summary

Test for **Dependencies:** (colon inside bold).

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: foundation

**Goal**: Build foundation.

**Acceptance Criteria**:
- [ ] Exists

**Dependencies:** None

---

### Issue 2: feat: extension

**Goal**: Extend foundation.

**Acceptance Criteria**:
- [ ] Exists

**Dependencies:** Blocked by Issue 1
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-inside.md" 2>/dev/null)

    local count
    count=$(echo "$output" | jq 'length' 2>/dev/null) || true
    if [[ "$count" != "2" ]]; then
        fail "$name" "expected 2 issues, got $count"
        teardown
        return
    fi
    pass "$name (array length)"

    local issue1_name
    issue1_name=$(echo "$output" | jq -r '.[0].name')
    local issue2_waits_len
    issue2_waits_len=$(echo "$output" | jq -r '.[1].waits_on | length')
    if [[ "$issue2_waits_len" != "1" ]]; then
        fail "$name" "Issue 2 waits_on length expected 1, got $issue2_waits_len (regex still dropping colon-inside form)"
    else
        pass "$name (Issue 2 has 1 waits_on edge — regex accepts colon-inside form)"
    fi

    local issue2_waits
    issue2_waits=$(echo "$output" | jq -r '.[1].waits_on[0]')
    if [[ "$issue2_waits" != "$issue1_name" ]]; then
        fail "$name" "Issue 2 should wait on Issue 1's name, got: $issue2_waits"
    else
        pass "$name (Issue 2 waits_on Issue 1)"
    fi

    teardown
}

# ── Fixture: colon-outside and colon-inside produce identical JSON ──
# Cross-check #156 AC1.1: both forms parse to byte-identical output (modulo
# the issue title which differs across the fixtures by design — we compare
# the structural fields, not the title-derived name).
test_single_pr_deps_colon_both_forms_identical_structure() {
    local name="single-pr both colon placements yield identical waits_on structure (#156 AC1.1)"
    setup

    cat > "$TEST_DIR/plan-outside-cross.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Cross-check"
issue_count: 2
---

# PLAN: x

## Status

Draft

## Scope Summary

Cross-check.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: foundation

**Goal**: G.

**Acceptance Criteria**:
- [ ] A

**Dependencies**: None

---

### Issue 2: feat: extension

**Goal**: G.

**Acceptance Criteria**:
- [ ] A

**Dependencies**: Blocked by Issue 1
FIXTURE

    cat > "$TEST_DIR/plan-inside-cross.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Cross-check"
issue_count: 2
---

# PLAN: x

## Status

Draft

## Scope Summary

Cross-check.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: foundation

**Goal**: G.

**Acceptance Criteria**:
- [ ] A

**Dependencies:** None

---

### Issue 2: feat: extension

**Goal**: G.

**Acceptance Criteria**:
- [ ] A

**Dependencies:** Blocked by Issue 1
FIXTURE

    local out_outside out_inside
    out_outside=$("$PARSER_SCRIPT" "$TEST_DIR/plan-outside-cross.md" 2>/dev/null)
    out_inside=$("$PARSER_SCRIPT" "$TEST_DIR/plan-inside-cross.md" 2>/dev/null)

    if [[ "$out_outside" == "$out_inside" ]]; then
        pass "$name (byte-identical JSON across colon placements)"
    else
        fail "$name" "JSON output diverges across colon placements"
    fi

    teardown
}

# ── Fixture: both colon placements are equivalent (#156 AC1.2) ──
# This asserted that a specific regex literal appeared in the script body.
# The parse moved into `shirabe plan outlines`, so there is no regex here to
# grep for -- and a source-text assertion could only ever have been a proxy
# for the property it cared about. The property is asserted directly instead:
# the two colon placements produce byte-identical output.
test_parser_colon_placements_are_equivalent() {
    local name="both **Dependencies**: colon placements produce identical output (#156 AC1.2)"
    setup

    local outside="$TEST_DIR/plan-colon-outside.md"
    local inside="$TEST_DIR/plan-colon-inside.md"

    cat > "$outside" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Colon Equivalence"
issue_count: 2
---

# PLAN: colon-equivalence

## Status

Draft

## Scope Summary

Colon placement equivalence.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: first

**Goal**: First.

**Dependencies**: None

### Issue 2: feat: second

**Goal**: Second.

**Dependencies**: Blocked by Issue 1

## Implementation Sequence

Issue 1 then Issue 2.
FIXTURE

    sed 's/\*\*Dependencies\*\*:/**Dependencies:**/' "$outside" > "$inside"

    # Guard the fixture itself: if the sed stopped matching, the test would
    # compare a file against a copy of itself and pass for the wrong reason.
    if ! grep -q '\*\*Dependencies:\*\*' "$inside"; then
        fail "$name" "fixture rewrite produced no colon-inside-bold lines"
        teardown
        return
    fi

    local out_outside out_inside
    out_outside=$("$PARSER_SCRIPT" "$outside" 2>/dev/null) || true
    out_inside=$("$PARSER_SCRIPT" "$inside" 2>/dev/null) || true

    if [[ -z "$out_outside" ]]; then
        fail "$name" "canonical colon-outside fixture produced no output"
    elif [[ "$out_outside" != "$out_inside" ]]; then
        fail "$name" "colon placements diverge: outside=$out_outside inside=$out_inside"
    else
        pass "$name (identical task JSON from both spellings)"
    fi

    teardown
}

# ── Fixture: #156 AC2.1 asymmetric-empty-deps warning ──
# Multi-issue single-pr PLAN where Issue 1 has populated deps (declared via
# the section-header form to avoid the colon-line) and Issue 2 has no
# **Dependencies** line at all. The asymmetric-empty pattern should trigger
# the stderr warning.
test_single_pr_asymmetric_empty_deps_warns() {
    local name="single-pr asymmetric empty-deps triggers warning (#156 AC2.1)"
    setup

    cat > "$TEST_DIR/plan-asymmetric.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Asymmetric Empty Deps"
issue_count: 2
---

# PLAN: asymmetric

## Status

Draft

## Scope Summary

Asymmetric empty-deps test.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: foundation

**Goal**: G.

**Acceptance Criteria**:
- [ ] A

**Dependencies**: None

---

### Issue 2: feat: extension

**Goal**: Extension that should depend on Issue 1.

**Acceptance Criteria**:
- [ ] A
FIXTURE

    local stderr_out
    stderr_out=$("$PARSER_SCRIPT" "$TEST_DIR/plan-asymmetric.md" 2>&1 >/dev/null) || true

    if grep -q "asymmetric empty-deps" <<<"$stderr_out"; then
        pass "$name (warning fired)"
    else
        fail "$name" "expected 'asymmetric empty-deps' in stderr, got: $stderr_out"
    fi

    # AC2.2: the warning text names BOTH colon placements as the likely cause.
    if grep -q '\*\*Dependencies\*\*:' <<<"$stderr_out" && grep -q '\*\*Dependencies:\*\*' <<<"$stderr_out"; then
        pass "$name (warning text names both colon placements, AC2.2)"
    else
        fail "$name" "warning text does not name both colon placements: $stderr_out"
    fi

    teardown
}

# ── Fixture: all-empty-deps does NOT trigger warning ──
# Strictly-independent multi-issue set — every issue lacks a Dependencies
# line. This is a legitimate authoring pattern that the warning must NOT
# flag (per #156 AC: "warning does NOT fire when every issue has empty
# deps").
test_single_pr_all_empty_deps_no_warning() {
    local name="single-pr all-empty-deps does not trigger warning (#156 legit-pattern suppression)"
    setup

    cat > "$TEST_DIR/plan-all-empty.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "All Empty"
issue_count: 2
---

# PLAN: all-empty

## Status

Draft

## Scope Summary

All empty deps.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: A

**Goal**: G.

**Acceptance Criteria**:
- [ ] A

---

### Issue 2: feat: B

**Goal**: G.

**Acceptance Criteria**:
- [ ] A
FIXTURE

    local stderr_out
    stderr_out=$("$PARSER_SCRIPT" "$TEST_DIR/plan-all-empty.md" 2>&1 >/dev/null) || true

    if grep -q "asymmetric empty-deps" <<<"$stderr_out"; then
        fail "$name" "warning fired on all-empty-deps fixture (expected suppression): $stderr_out"
    else
        pass "$name (no warning, as expected for symmetric all-empty)"
    fi

    teardown
}

# ── Fixture: single-issue does NOT trigger warning ──
# The asymmetric check only applies to multi-issue PLANs (count >= 2).
# A single-issue PLAN with no Dependencies line must not warn.
test_single_pr_single_issue_no_warning() {
    local name="single-pr single-issue does not trigger asymmetric warning (#156 single-issue suppression)"
    setup

    cat > "$TEST_DIR/plan-single-issue.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Single Issue"
issue_count: 1
---

# PLAN: single

## Status

Draft

## Scope Summary

One issue.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: only

**Goal**: G.

**Acceptance Criteria**:
- [ ] A
FIXTURE

    local stderr_out
    stderr_out=$("$PARSER_SCRIPT" "$TEST_DIR/plan-single-issue.md" 2>&1 >/dev/null) || true

    if grep -q "asymmetric empty-deps" <<<"$stderr_out"; then
        fail "$name" "warning fired on single-issue fixture (expected suppression): $stderr_out"
    else
        pass "$name (no warning, as expected for single-issue PLAN)"
    fi

    teardown
}

# ── Fixture: ### Dependencies section-header format still parses unchanged ──
# R3 protection: the multi-line accumulator at lines 312-339 must continue to
# parse `### Dependencies` blocks identically. The fix only loosens the
# single-line **Dependencies** regex; section-header parsing must be untouched.
test_single_pr_section_header_deps_unchanged() {
    local name="single-pr ### Dependencies section-header parses unchanged (#156 R3 protection)"
    setup

    cat > "$TEST_DIR/plan-section.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Section Format"
issue_count: 2
---

# PLAN: section

## Status

Draft

## Scope Summary

Section format.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: A

**Goal**: G.

**Acceptance Criteria**:
- [ ] A

**Dependencies**: None

---

### Issue 2: feat: B

**Goal**: G.

**Acceptance Criteria**:
- [ ] A

### Dependencies

Issue 1
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-section.md" 2>/dev/null)

    local issue2_waits_len
    issue2_waits_len=$(echo "$output" | jq -r '.[1].waits_on | length')
    if [[ "$issue2_waits_len" == "1" ]]; then
        pass "$name (### Dependencies block produces waits_on edge)"
    else
        fail "$name" "Issue 2 waits_on length expected 1, got $issue2_waits_len"
    fi

    teardown
}

# ── Fixture: coordinated mode, basic two-repo linear order ──
# Two repos, one PR each: repo-a -> repo-b. The issue-level DAG contracts to a
# clean two-node PR DAG with no cycle.
test_coordinated_basic() {
    local name="coordinated basic two-repo order"
    setup

    cat > "$TEST_DIR/plan-coord.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: coordinated
milestone: "Coord Basic"
issue_count: 2
---

# PLAN: coord basic

## Status

Active

## Scope Summary

Two repos, one PR each, linear.

## Decomposition Strategy

Horizontal.

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#1: feat a](https://example.com/1) | None | testable |
| ^_Repo: acme/repo-a \| Group: default_ | | |
| [#2: feat b](https://example.com/2) | [#1](https://example.com/1) | testable |
| ^_Repo: acme/repo-b \| Group: default_ | | |

## Dependency Graph

```mermaid
graph TD
    I1["a"]
    I2["b"]
    I1 --> I2
```

## Implementation Sequence

a then b.
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-coord.md" 2>/dev/null)

    local count
    count=$(echo "$output" | jq 'length' 2>/dev/null) || true
    if [[ "$count" != "2" ]]; then
        fail "$name" "expected 2 PR nodes, got: $count (output: $output)"
        teardown
        return
    fi
    pass "$name (two PR nodes)"

    local a_waits b_waits
    a_waits=$(echo "$output" | jq -r '.[] | select(.name=="pr-repo-a-default") | .waits_on | length') || true
    b_waits=$(echo "$output" | jq -r '.[] | select(.name=="pr-repo-b-default") | .waits_on[0]') || true
    if [[ "$a_waits" == "0" && "$b_waits" == "pr-repo-a-default" ]]; then
        pass "$name (repo-b waits on repo-a)"
    else
        fail "$name" "expected repo-a no deps / repo-b waits on repo-a; got a_waits=$a_waits b_waits=$b_waits"
    fi

    local kind
    kind=$(echo "$output" | jq -r '.[] | select(.name=="pr-repo-a-default") | .vars.NODE_KIND') || true
    if [[ "$kind" == "pr" ]]; then
        pass "$name (NODE_KIND=pr)"
    else
        fail "$name" "expected NODE_KIND=pr, got: $kind"
    fi

    # Multi-repo PLAN with Group: default keeps one node per repository, and
    # each node carries its repo, group, issues, and issue source as strings.
    local a_vars b_vars
    a_vars=$(echo "$output" | jq -c '.[] | select(.name=="pr-repo-a-default") | [.vars.REPO, .vars.PR_GROUP, .vars.ISSUES, .vars.ISSUE_SOURCE]') || true
    b_vars=$(echo "$output" | jq -c '.[] | select(.name=="pr-repo-b-default") | [.vars.REPO, .vars.PR_GROUP, .vars.ISSUES, .vars.ISSUE_SOURCE]') || true
    if [[ "$a_vars" == '["acme/repo-a","default","1","github"]' \
        && "$b_vars" == '["acme/repo-b","default","2","github"]' ]]; then
        pass "$name (REPO/PR_GROUP/ISSUES/ISSUE_SOURCE on both nodes)"
    else
        fail "$name" "unexpected node vars: a=$a_vars b=$b_vars"
    fi

    teardown
}

# ── Fixture: coordinated mode, X->Y->X contraction cycle (resolvable) ──
# Issue level: #1(repo-x) -> #2(repo-y) -> #3(repo-x) is ACYCLIC. Per-repo
# contraction yields pr-repo-x -> pr-repo-y -> pr-repo-x, a CYCLE. The resolver
# must split repo-x at the seam and emit an acyclic order (never a cyclic one).
test_coordinated_contraction_cycle_resolved() {
    local name="coordinated contraction cycle (X->Y->X) resolved"
    setup

    cat > "$TEST_DIR/plan-cycle.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: coordinated
milestone: "Coord Cycle"
issue_count: 3
---

# PLAN: coord cycle

## Status

Active

## Scope Summary

Acyclic at issue level, cyclic after per-repo contraction.

## Decomposition Strategy

Horizontal.

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#1: feat x base](https://example.com/1) | None | testable |
| ^_Repo: acme/repo-x \| Group: default_ | | |
| [#2: feat y middle](https://example.com/2) | [#1](https://example.com/1) | testable |
| ^_Repo: acme/repo-y \| Group: default_ | | |
| [#3: feat x top](https://example.com/3) | [#2](https://example.com/2) | testable |
| ^_Repo: acme/repo-x \| Group: default_ | | |

## Dependency Graph

```mermaid
graph TD
    I1["x base"]
    I2["y middle"]
    I3["x top"]
    I1 --> I2
    I2 --> I3
```

## Implementation Sequence

Issue level acyclic; per-repo cyclic.
FIXTURE

    local output="" rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-cycle.md" 2>/dev/null) || rc=$?

    if [[ $rc -ne 0 ]]; then
        fail "$name" "expected exit 0 (resolved), got $rc"
        teardown
        return
    fi
    pass "$name (resolved, exit 0)"

    # The emitted order must be acyclic: assert a valid topological property.
    # repo-y must wait on the repo-x half it depends on, and the trailing
    # repo-x half must wait on repo-y. We verify no node lists itself, and that
    # repo-y depends on a repo-x split node while a repo-x split node depends on
    # repo-y (proving the seam split, not a cycle).
    local y_deps
    y_deps=$(echo "$output" | jq -r '.[] | select(.name=="pr-repo-y-default") | .waits_on[]') || true
    if grep -q '^pr-repo-x-default-i1$' <<<"$y_deps"; then
        pass "$name (repo-y waits on repo-x split half i1)"
    else
        fail "$name" "repo-y should wait on pr-repo-x-default-i1; got: $y_deps"
    fi

    local x3_deps
    x3_deps=$(echo "$output" | jq -r '.[] | select(.name=="pr-repo-x-default-i3") | .waits_on[]') || true
    if grep -q '^pr-repo-y-default$' <<<"$x3_deps"; then
        pass "$name (repo-x split half i3 waits on repo-y)"
    else
        fail "$name" "pr-repo-x-default-i3 should wait on pr-repo-y-default; got: $x3_deps"
    fi

    # Crucial: prove the order is acyclic. Build the edge set from waits_on and
    # confirm no node transitively reaches itself by checking the original
    # cyclic node id is gone (the split eliminated pr-repo-x-default).
    if echo "$output" | jq -e '.[] | select(.name=="pr-repo-x-default")' >/dev/null 2>&1; then
        fail "$name" "unsplit cyclic node pr-repo-x-default still present (cycle not resolved)"
    else
        pass "$name (no cyclic order emitted: pr-repo-x-default was split)"
    fi

    # Each split node holds one issue and inherits its origin's repo and group.
    local x1_vars x3_vars
    x1_vars=$(echo "$output" | jq -c '.[] | select(.name=="pr-repo-x-default-i1") | [.vars.REPO, .vars.PR_GROUP, .vars.ISSUES, .vars.ISSUE_SOURCE]') || true
    x3_vars=$(echo "$output" | jq -c '.[] | select(.name=="pr-repo-x-default-i3") | [.vars.REPO, .vars.PR_GROUP, .vars.ISSUES, .vars.ISSUE_SOURCE]') || true
    if [[ "$x1_vars" == '["acme/repo-x","default","1","github"]' \
        && "$x3_vars" == '["acme/repo-x","default","3","github"]' ]]; then
        pass "$name (split nodes carry single-number ISSUES and inherited REPO/PR_GROUP)"
    else
        fail "$name" "unexpected split node vars: i1=$x1_vars i3=$x3_vars"
    fi

    teardown
}

# ── Fixture: coordinated mode, irreducible atomicity across PR groups (refused) ──
# Single-issue repos whose PR nodes form a 2-cycle (via gates) cannot be split.
# The parser must REFUSE with exit 2, never emit a cyclic order.
test_coordinated_atomicity_refused() {
    local name="coordinated irreducible atomicity refused"
    setup

    cat > "$TEST_DIR/plan-atomic.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: coordinated
milestone: "Coord Atomic"
issue_count: 2
---

# PLAN: coord atomic

## Status

Active

## Scope Summary

Single-issue repos in a contraction 2-cycle: irreducible.

## Decomposition Strategy

Horizontal.

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#1: feat a](https://example.com/1) | [#2](https://example.com/2) | testable |
| ^_Repo: acme/repo-a \| Group: default_ | | |
| ^_Gate: needs-a \| After: pr-repo-a-default \| Before: pr-repo-b-default_ | | |
| [#2: feat b](https://example.com/2) | None | testable |
| ^_Repo: acme/repo-b \| Group: default_ | | |

## Dependency Graph

```mermaid
graph TD
    I2["b"]
    I1["a"]
    I2 --> I1
```

## Implementation Sequence

Irreducible.
FIXTURE

    local output="" rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-atomic.md" 2>/dev/null) || rc=$?

    if [[ $rc -eq 2 ]]; then
        pass "$name (refused with exit 2)"
    else
        fail "$name" "expected exit 2 (refused), got $rc (output: $output)"
    fi

    # Never emit a (partial) order on refusal.
    if [[ -z "$output" ]]; then
        pass "$name (no order emitted on refusal)"
    else
        fail "$name" "expected empty stdout on refusal, got: $output"
    fi

    teardown
}

# ── Fixture: coordinated mode, irreducible PR-node cycle (refused, no gate) ──
# Three single-issue repos form a pure PR-node contraction cycle X->Y->Z->X via
# cross-repo issue deps alone (no gate closes it). Every PR node maps exactly one
# issue, so split_repo_at_seam has no multi-issue victim: the cycle is genuine
# atomicity across PR groups. The parser must REFUSE with exit 2 and carry the
# reshaping guidance, never split a single-issue node and never emit an order.
test_coordinated_atomicity_refused_pr_nodes() {
    local name="coordinated irreducible PR-node cycle refused (no gate)"
    setup

    cat > "$TEST_DIR/plan-atomic-pr.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: coordinated
milestone: "Coord Atomic PR"
issue_count: 3
---

# PLAN: coord atomic pr

## Status

Active

## Scope Summary

Three single-issue repos in a pure PR-node contraction 3-cycle: no node maps
more than one issue, so the seam split has no victim. Irreducible atomicity.

## Decomposition Strategy

Horizontal.

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#1: feat x](https://example.com/1) | [#3](https://example.com/3) | testable |
| ^_Repo: acme/repo-x \| Group: default_ | | |
| [#2: feat y](https://example.com/2) | [#1](https://example.com/1) | testable |
| ^_Repo: acme/repo-y \| Group: default_ | | |
| [#3: feat z](https://example.com/3) | [#2](https://example.com/2) | testable |
| ^_Repo: acme/repo-z \| Group: default_ | | |

## Dependency Graph

```mermaid
graph TD
    I1["x"]
    I2["y"]
    I3["z"]
    I3 --> I1
    I1 --> I2
    I2 --> I3
```

## Implementation Sequence

Irreducible: a 3-cycle of single-issue PR nodes.
FIXTURE

    local output="" rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-atomic-pr.md" 2>/dev/null) || rc=$?

    if [[ $rc -eq 2 ]]; then
        pass "$name (refused with exit 2)"
    else
        fail "$name" "expected exit 2 (refused), got $rc (output: $output)"
    fi

    # Never emit a (partial) order on refusal.
    if [[ -z "$output" ]]; then
        pass "$name (no order emitted on refusal)"
    else
        fail "$name" "expected empty stdout on refusal, got: $output"
    fi

    # The diagnostic must carry the reshaping guidance (the die_schema message
    # about atomicity across PR groups / compatible-intermediate sequence).
    local diag="" drc=0
    diag=$("$PARSER_SCRIPT" "$TEST_DIR/plan-atomic-pr.md" 2>&1 >/dev/null) || drc=$?
    if grep -qi "atomicity across PR groups" <<<"$diag" \
        && grep -qi "compatible-intermediate sequence" <<<"$diag"; then
        pass "$name (diagnostic carries reshaping guidance)"
    else
        fail "$name" "diagnostic missing reshaping guidance; got: $diag"
    fi

    teardown
}

# ── Fixture: coordinated mode, non-PR gate node in serialized order ──
# A package-publish gate sits between two PR nodes and must appear in the order
# with NODE_KIND=gate.
test_coordinated_gate_node() {
    local name="coordinated non-PR gate node in order"
    setup

    cat > "$TEST_DIR/plan-gate.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: coordinated
milestone: "Coord Gate"
issue_count: 2
---

# PLAN: coord gate

## Status

Active

## Scope Summary

A non-PR gate sits between two PR nodes.

## Decomposition Strategy

Horizontal.

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#1: feat lib](https://example.com/1) | None | testable |
| ^_Repo: acme/lib \| Group: default_ | | |
| ^_Gate: publish-lib \| After: pr-lib-default \| Before: pr-app-default_ | | |
| [#2: feat app](https://example.com/2) | [#1](https://example.com/1) | testable |
| ^_Repo: acme/app \| Group: default_ | | |

## Dependency Graph

```mermaid
graph TD
    I1["lib"]
    I2["app"]
    I1 --> I2
```

## Implementation Sequence

lib, publish, app.
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-gate.md" 2>/dev/null)

    local gate_kind
    gate_kind=$(echo "$output" | jq -r '.[] | select(.name=="gate-publish-lib") | .vars.NODE_KIND') || true
    if [[ "$gate_kind" == "gate" ]]; then
        pass "$name (gate node present with NODE_KIND=gate)"
    else
        fail "$name" "expected gate-publish-lib with NODE_KIND=gate; got: $gate_kind (output: $output)"
    fi

    local gate_waits
    gate_waits=$(echo "$output" | jq -r '.[] | select(.name=="gate-publish-lib") | .waits_on[0]') || true
    if [[ "$gate_waits" == "pr-lib-default" ]]; then
        pass "$name (gate waits on pr-lib-default)"
    else
        fail "$name" "expected gate to wait on pr-lib-default; got: $gate_waits"
    fi

    local app_waits
    app_waits=$(echo "$output" | jq -r '.[] | select(.name=="pr-app-default") | .waits_on | contains(["gate-publish-lib"])') || true
    if [[ "$app_waits" == "true" ]]; then
        pass "$name (app waits on the gate)"
    else
        fail "$name" "expected pr-app-default to wait on gate-publish-lib"
    fi

    local gate_keys
    gate_keys=$(echo "$output" | jq -r '.[] | select(.name=="gate-publish-lib") | .vars | [has("REPO"), has("PR_GROUP"), has("ISSUES"), has("ISSUE_SOURCE")] | any') || true
    if [[ "$gate_keys" == "false" ]]; then
        pass "$name (gate carries no REPO/PR_GROUP/ISSUES/ISSUE_SOURCE)"
    else
        fail "$name" "gate node must carry none of the PR-node vars; got: $(echo "$output" | jq -c '.[] | select(.name=="gate-publish-lib") | .vars')"
    fi

    teardown
}

# ── Fixture: coordinated mode, invalid repo/pr_group tags rejected ──
test_coordinated_invalid_tags() {
    local name="coordinated invalid repo/pr_group tags rejected"
    setup

    cat > "$TEST_DIR/plan-badtag.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: coordinated
milestone: "Coord Bad"
issue_count: 1
---

# PLAN: coord bad

## Status

Active

## Scope Summary

Bad pr_group tag.

## Decomposition Strategy

Horizontal.

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#1: feat a](https://example.com/1) | None | testable |
| ^_Repo: acme/repo-a \| Group: Bad_Group_ | | |

## Dependency Graph

```mermaid
graph TD
    I1["a"]
```

## Implementation Sequence

a.
FIXTURE

    local rc=0
    "$PARSER_SCRIPT" "$TEST_DIR/plan-badtag.md" >/dev/null 2>&1 || rc=$?
    if [[ $rc -eq 2 ]]; then
        pass "$name (invalid pr_group rejected with exit 2)"
    else
        fail "$name" "expected exit 2 for invalid pr_group, got $rc"
    fi

    teardown
}

# ── Fixture: single-pr slug collision suffixing ──
# Three outlines whose titles slugify identically, plus one that does not.
# The first occurrence keeps the bare name; later ones take -2, -3. This is the
# one output path fed by a map lookup whose iteration order could otherwise
# leak into the emitted names, so it is asserted explicitly.
test_single_pr_slug_collision() {
    local name="single-pr slug collision suffixing"
    setup

    cat > "$TEST_DIR/plan-collision.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Collision"
issue_count: 4
---

# PLAN: collision

## Status

Draft

## Scope Summary

Three outlines slugify to the same base name.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: fix: same title

**Goal**: First.

**Acceptance Criteria**:
- [ ] a

**Dependencies**: None

---

### Issue 2: fix: same title

**Goal**: Second.

**Acceptance Criteria**:
- [ ] b

**Dependencies**: None

---

### Issue 3: fix! same title

**Goal**: Third, punctuation differs but slugifies the same.

**Acceptance Criteria**:
- [ ] c

**Dependencies**: None

---

### Issue 4: chore: distinct title

**Goal**: Fourth, no collision.

**Acceptance Criteria**:
- [ ] d

**Dependencies**: None

## Implementation Sequence

Any order.
FIXTURE

    local output
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-collision.md" 2>/dev/null)

    local names
    names=$(echo "$output" | jq -r '[.[].name] | join(",")' 2>/dev/null) || true

    local base
    base=$(echo "$output" | jq -r '.[0].name' 2>/dev/null) || true

    if [[ "$names" == "${base},${base}-2,${base}-3,o-chore-distinct-title" ]]; then
        pass "$name (first bare, later ones suffixed -2 and -3 in outline order)"
    else
        fail "$name" "expected '${base},${base}-2,${base}-3,o-chore-distinct-title', got: $names"
    fi

    # Runs of separators collapse to a single dash. This is platform-sensitive:
    # the original `sed 's/-\+/-/g'` relied on a GNU extension BSD sed ignores,
    # so the same PLAN produced different names on macOS than on Linux.
    if [[ "$base" == "o-fix-same-title" ]]; then
        pass "$name (separator runs collapse identically on BSD and GNU sed)"
    else
        fail "$name" "expected base name 'o-fix-same-title', got: $base"
    fi

    # Names must stay unique -- the property the suffixing exists to hold.
    local uniq_count total_count
    uniq_count=$(echo "$output" | jq -r '[.[].name] | unique | length' 2>/dev/null) || true
    total_count=$(echo "$output" | jq -r 'length' 2>/dev/null) || true
    if [[ "$uniq_count" == "$total_count" && "$total_count" == "4" ]]; then
        pass "$name (all four names unique)"
    else
        fail "$name" "expected 4 unique names, got $uniq_count unique of $total_count"
    fi

    teardown
}

# ── Fixture: an unresolvable dependency refuses rather than dropping the edge ──
# The #275 fail-open case. A reference in a shape the parser does not
# recognize used to be dropped silently and the orchestrator ran the work
# ── Fixture: outlines whose trailing envelope fields are all empty ──
# Regression guard for the record-framing bug the macOS leg caught. The
# envelope is read as a fixed number of lines per outline, and the common
# outline -- no unresolved deps, no **Type**, no **Files** -- ends in three
# empty fields. Reading the stream through `<<< "$(...)"` dropped them,
# because command substitution strips every trailing newline, and the last
# outline's reads then hit EOF mid-record. Two outlines, so the bug shows up
# as a truncated record rather than an empty result.
test_single_pr_trailing_empty_fields_survive() {
    local name="single-pr outlines with no Type/Files still parse (trailing-empty-field framing)"
    setup

    cat > "$TEST_DIR/plan-trailing.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Trailing"
issue_count: 2
---

# PLAN: trailing

## Status

Draft

## Scope Summary

Outlines carrying none of the optional annotations.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: first

**Goal**: First.

**Dependencies**: None

### Issue 2: feat: second

**Goal**: Second.

**Dependencies**: Blocked by Issue 1

## Implementation Sequence

Issue 1 then Issue 2.
FIXTURE

    local output rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-trailing.md" 2>/dev/null) || rc=$?

    if [[ $rc -ne 0 ]]; then
        fail "$name" "expected exit 0, got $rc"
        teardown
        return
    fi

    local count
    count=$(echo "$output" | jq 'length' 2>/dev/null) || true
    if [[ "$count" != "2" ]]; then
        fail "$name" "expected 2 entries, got: $count (output: $output)"
        teardown
        return
    fi
    pass "$name (both outlines survive)"

    local second_waits
    second_waits=$(echo "$output" | jq -r '.[1].waits_on[0] // ""' 2>/dev/null) || true
    if [[ "$second_waits" == "o-feat-first" ]]; then
        pass "$name (the last outline's edge survives)"
    else
        fail "$name" "expected the second outline to wait on o-feat-first, got: '$second_waits'"
    fi

    teardown
}

# unordered; extraction now refuses.
test_single_pr_unresolvable_dependency_refuses() {
    local name="single-pr unresolvable dependency refuses instead of emitting an edgeless task set (#275)"
    setup

    cat > "$TEST_DIR/plan-bare-numeric.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Bare Numeric"
issue_count: 2
---

# PLAN: bare-numeric

## Status

Draft

## Scope Summary

A dependency written as a bare number.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: foundation

**Goal**: Foundation.

**Dependencies**: None

### Issue 2: feat: extension

**Goal**: Extension.

**Dependencies**: 1

## Implementation Sequence

Issue 1 then Issue 2.
FIXTURE

    local output rc stderr_out
    rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-bare-numeric.md" 2>/dev/null) || rc=$?
    stderr_out=$("$PARSER_SCRIPT" "$TEST_DIR/plan-bare-numeric.md" 2>&1 >/dev/null) || true

    if [[ $rc -eq 0 ]]; then
        fail "$name" "expected a non-zero exit, got 0 with output: $output"
        teardown
        return
    fi
    pass "$name (non-zero exit)"

    if grep -q "name no sibling outline" <<<"$stderr_out"; then
        pass "$name (message names the defect)"
    else
        fail "$name" "expected 'name no sibling outline' in stderr, got: $stderr_out"
    fi

    if grep -q "issue 2" <<<"$stderr_out"; then
        pass "$name (message names the offending outline)"
    else
        fail "$name" "expected the offending outline number in stderr, got: $stderr_out"
    fi

    teardown
}

# ── Fixture: a reference to a missing sibling still refuses ──
# This half already refused before the change; the assertion pins that the
# collapse did not turn it into a silent drop.
test_single_pr_missing_sibling_refuses() {
    local name="single-pr Issue N naming a missing sibling refuses"
    setup

    cat > "$TEST_DIR/plan-missing-sibling.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Missing Sibling"
issue_count: 1
---

# PLAN: missing-sibling

## Status

Draft

## Scope Summary

A dependency on an outline that does not exist.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: only

**Goal**: Only.

**Dependencies**: Blocked by Issue 42

## Implementation Sequence

Just the one.
FIXTURE

    local rc=0
    "$PARSER_SCRIPT" "$TEST_DIR/plan-missing-sibling.md" >/dev/null 2>&1 || rc=$?
    if [[ $rc -eq 2 ]]; then
        pass "$name (exit 2)"
    else
        fail "$name" "expected exit 2, got $rc"
    fi

    teardown
}

# ── Fixture: the heading-shape mismatch still fails closed ──
# The safe half of #275. A section whose headings the extractor cannot read
# must produce no tasks and say so, not a partial graph.
test_single_pr_noncanonical_headings_fail_closed() {
    local name="single-pr non-canonical headings fail closed and name what was found"
    setup

    cat > "$TEST_DIR/plan-bad-headings.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Bad Headings"
issue_count: 2
---

# PLAN: bad-headings

## Status

Draft

## Scope Summary

Headings in the wrong shape.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### 1. feat: foundation

**Goal**: Foundation.

**Dependencies**: None

### 2. feat: extension

**Goal**: Extension.

**Dependencies**: None

## Implementation Sequence

One then two.
FIXTURE

    local rc=0 stderr_out
    "$PARSER_SCRIPT" "$TEST_DIR/plan-bad-headings.md" >/dev/null 2>&1 || rc=$?
    stderr_out=$("$PARSER_SCRIPT" "$TEST_DIR/plan-bad-headings.md" 2>&1 >/dev/null) || true

    if [[ $rc -eq 2 ]]; then
        pass "$name (exit 2)"
    else
        fail "$name" "expected exit 2, got $rc"
    fi

    if grep -q "no issue outlines" <<<"$stderr_out"; then
        pass "$name (existing no-outlines message preserved)"
    else
        fail "$name" "expected 'no issue outlines' in stderr, got: $stderr_out"
    fi

    if grep -q "1. feat: foundation" <<<"$stderr_out"; then
        pass "$name (names the headings it found instead)"
    else
        fail "$name" "expected the stray heading text in stderr, got: $stderr_out"
    fi

    teardown
}

# ── Fixture: a missing binary is a hard failure, never a fallback parse ──
# A second implementation of this section reachable only when the primary is
# unavailable is the arrangement #275 removed. It must not come back as an
# error path.
test_single_pr_missing_binary_fails_hard() {
    local name="single-pr missing shirabe binary fails with a clear message and no fallback parse"
    setup

    cat > "$TEST_DIR/plan-simple.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Simple"
issue_count: 1
---

# PLAN: simple

## Status

Draft

## Scope Summary

One outline.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: only

**Goal**: Only.

**Dependencies**: None

## Implementation Sequence

Just the one.
FIXTURE

    # No SHIRABE_BIN, an empty PATH so `shirabe` cannot be found, and a cwd
    # outside any checkout so the built-binary fallbacks miss too. Invoked as
    # `"$BASH" <script>` rather than executed directly, by absolute path,
    # because an empty PATH defeats both the `#!/usr/bin/env bash` shebang and
    # any attempt to resolve `bash` by name.
    # A PATH carrying the script's other dependencies but no `shirabe`, so the
    # failure under test is the missing binary rather than a missing jq.
    mkdir -p "$TEST_DIR/tools"
    local tool tool_path
    for tool in jq git; do
        tool_path=$(command -v "$tool" 2>/dev/null) || continue
        ln -sf "$tool_path" "$TEST_DIR/tools/$tool"
    done

    # /usr/bin:/bin supplies the coreutils the script uses (head, awk, sed,
    # tr, grep). shirabe installs under the user's tool prefix, never there,
    # so this PATH has everything except the binary under test. If a host did
    # put shirabe in /usr/bin the assertion below fails loudly rather than
    # passing for the wrong reason.
    local rc=0 stderr_out
    stderr_out=$(cd "$TEST_DIR" && env -u SHIRABE_BIN PATH="$TEST_DIR/tools:/usr/bin:/bin" \
        "$BASH" "$PARSER_SCRIPT" "$TEST_DIR/plan-simple.md" 2>&1 >/dev/null) || rc=$?

    if [[ $rc -ne 0 ]]; then
        pass "$name (non-zero exit)"
    else
        fail "$name" "expected a non-zero exit with no binary available"
    fi

    if grep -q "shirabe binary not found" <<<"$stderr_out"; then
        pass "$name (message names the missing binary)"
    else
        fail "$name" "expected 'shirabe binary not found' in stderr, got: $stderr_out"
    fi

    teardown
}

# ── Fixture: an unrecognized envelope schema is refused ──
# The binary and this script ship together but can skew across an install.
# Reading fields positionally from an envelope of unknown shape is how that
# skew would become a wrong task graph instead of an error.
test_single_pr_unknown_envelope_schema_refused() {
    local name="single-pr unrecognized envelope schema is refused rather than read"
    setup

    cat > "$TEST_DIR/plan-simple.md" <<'FIXTURE'
---
schema: plan/v1
status: Draft
execution_mode: single-pr
milestone: "Simple"
issue_count: 1
---

# PLAN: simple

## Status

Draft

## Scope Summary

One outline.

## Decomposition Strategy

Horizontal.

## Issue Outlines

### Issue 1: feat: only

**Goal**: Only.

**Dependencies**: None

## Implementation Sequence

Just the one.
FIXTURE

    # A stub standing in for a skewed binary: well-formed JSON, wrong schema.
    cat > "$TEST_DIR/fake-shirabe" <<'STUB'
#!/usr/bin/env bash
echo '{"schema":"shirabe-plan-outlines/v99","outlines":[],"nonconforming_headings":[]}'
STUB
    chmod +x "$TEST_DIR/fake-shirabe"

    local rc=0 stderr_out
    stderr_out=$(SHIRABE_BIN="$TEST_DIR/fake-shirabe" \
        "$PARSER_SCRIPT" "$TEST_DIR/plan-simple.md" 2>&1 >/dev/null) || rc=$?

    if [[ $rc -ne 0 ]]; then
        pass "$name (non-zero exit)"
    else
        fail "$name" "expected a non-zero exit on an unknown envelope schema"
    fi

    if grep -q "unrecognized outline envelope" <<<"$stderr_out"; then
        pass "$name (message names the skew)"
    else
        fail "$name" "expected 'unrecognized outline envelope' in stderr, got: $stderr_out"
    fi

    teardown
}

# ── Coordinated fixtures shared by the single-repo and outline-path tests ──
# write_coord_outline_plan <path> <outline-body> writes a coordinated PLAN at
# tracking_level none whose ## Issue Outlines section is <outline-body>.
write_coord_outline_plan() {
    local path="$1" body="$2"
    {
        printf '%s\n' '---' 'schema: plan/v1' 'status: Active' 'execution_mode: coordinated' \
            'tracking_level: none' 'milestone: "Coord Outlines"' 'issue_count: 3' '---' '' \
            '# PLAN: coord outlines' '' '## Status' '' 'Active' '' '## Scope Summary' '' \
            'One repository, two PR groups.' '' '## Decomposition Strategy' '' 'Horizontal.' '' \
            '## Issue Outlines' ''
        printf '%s\n' "$body"
        printf '%s\n' '' '## Dependency Graph' '' '```mermaid' 'graph TD' '    I1 --> I3' '```' '' \
            '## Implementation Sequence' '' 'core, then cli.'
    } > "$path"
}

# Three outlines in one repository, two groups, and a dependency across
# groups (3 waits on 1). The outline twin of the single-repo table fixture.
COORD_OUTLINES_TWO_GROUPS='### Issue 1: feat: core base

**Repo**: acme/repo-a

**Group**: core

**Goal**: Base.

**Acceptance Criteria**:
- [ ] base

**Dependencies**: None

### Issue 2: feat: core more

**Repo**: acme/repo-a

**Group**: core

**Goal**: More.

**Acceptance Criteria**:
- [ ] more

**Dependencies**: Blocked by Issue 1

### Issue 3: feat: cli

**Repo**: `acme/repo-a`

**Group**: cli

**Goal**: CLI.

**Acceptance Criteria**:
- [ ] cli

**Dependencies**: Blocked by Issue 1'

# Assert the node shape both single-repo two-group fixtures must produce.
# assert_single_repo_two_groups <name> <output> <issue-source>
assert_single_repo_two_groups() {
    local name="$1" output="$2" source="$3"

    local names
    names=$(echo "$output" | jq -c '[.[].name]') || true
    if [[ "$names" == '["pr-repo-a-core","pr-repo-a-cli"]' ]]; then
        pass "$name (two PR nodes in one repository)"
    else
        fail "$name" "expected [pr-repo-a-core, pr-repo-a-cli], got: $names"
    fi

    local cli_waits core_waits
    cli_waits=$(echo "$output" | jq -c '.[] | select(.name=="pr-repo-a-cli") | .waits_on') || true
    core_waits=$(echo "$output" | jq -c '.[] | select(.name=="pr-repo-a-core") | .waits_on') || true
    if [[ "$cli_waits" == '["pr-repo-a-core"]' && "$core_waits" == '[]' ]]; then
        pass "$name (cli waits on core)"
    else
        fail "$name" "expected cli -> [core], core -> []; got cli=$cli_waits core=$core_waits"
    fi

    local core_vars cli_vars
    core_vars=$(echo "$output" | jq -c '.[] | select(.name=="pr-repo-a-core") | [.vars.NODE_KIND, .vars.REPO, .vars.PR_GROUP, .vars.ISSUES, .vars.ISSUE_SOURCE]') || true
    cli_vars=$(echo "$output" | jq -c '.[] | select(.name=="pr-repo-a-cli") | [.vars.NODE_KIND, .vars.REPO, .vars.PR_GROUP, .vars.ISSUES, .vars.ISSUE_SOURCE]') || true
    if [[ "$core_vars" == "[\"pr\",\"acme/repo-a\",\"core\",\"1,2\",\"${source}\"]" \
        && "$cli_vars" == "[\"pr\",\"acme/repo-a\",\"cli\",\"3\",\"${source}\"]" ]]; then
        pass "$name (node vars: ISSUES 1,2 and 3, ISSUE_SOURCE ${source})"
    else
        fail "$name" "unexpected node vars: core=$core_vars cli=$cli_vars"
    fi

    # ISSUES partitions the work items: each appears in exactly one node.
    local partition
    partition=$(echo "$output" | jq -r '[.[] | select(.vars.NODE_KIND=="pr") | .vars.ISSUES | split(",")[]] | sort | join(",")') || true
    if [[ "$partition" == "1,2,3" ]]; then
        pass "$name (ISSUES partitions the work items)"
    else
        fail "$name" "ISSUES should partition 1,2,3; got: $partition"
    fi
}

# ── Fixture: coordinated table path, one repository, two PR groups ──
test_coordinated_single_repo_two_groups() {
    local name="coordinated single repo two groups (table path)"
    setup

    cat > "$TEST_DIR/plan-one-repo.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: coordinated
milestone: "Coord One Repo"
issue_count: 3
---

# PLAN: coord one repo

## Status

Active

## Scope Summary

One repository, two PR groups.

## Decomposition Strategy

Horizontal.

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#1: feat core base](https://example.com/1) | None | testable |
| ^_Repo: acme/repo-a \| Group: core_ | | |
| [#2: feat core more](https://example.com/2) | [#1](https://example.com/1) | testable |
| ^_Repo: acme/repo-a \| Group: core_ | | |
| [#3: feat cli](https://example.com/3) | [#1](https://example.com/1) | testable |
| ^_Repo: acme/repo-a \| Group: cli_ | | |

## Dependency Graph

```mermaid
graph TD
    I1 --> I2
    I1 --> I3
```

## Implementation Sequence

core, then cli.
FIXTURE

    local output="" rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-one-repo.md" 2>/dev/null) || rc=$?
    if [[ $rc -ne 0 ]]; then
        fail "$name" "expected exit 0, got $rc"
        teardown
        return
    fi
    assert_single_repo_two_groups "$name" "$output" "github"

    teardown
}

# ── Fixture: coordinated outline path, one repository, two PR groups ──
test_coordinated_outlines_two_groups() {
    local name="coordinated outlines two groups (outline path)"
    setup

    write_coord_outline_plan "$TEST_DIR/plan-outlines.md" "$COORD_OUTLINES_TWO_GROUPS"

    local output="" rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-outlines.md" 2>/dev/null) || rc=$?
    if [[ $rc -ne 0 ]]; then
        fail "$name" "expected exit 0, got $rc"
        teardown
        return
    fi
    assert_single_repo_two_groups "$name" "$output" "plan_outline"

    teardown
}

# ── Fixture: coordinated outline path, a ### Gate: block ──
# The gate node and its edges must match what the equivalent ^_Gate: row
# produces on the table path.
test_coordinated_outlines_gate_block() {
    local name="coordinated outlines gate block"
    setup

    write_coord_outline_plan "$TEST_DIR/plan-outline-gate.md" '### Issue 1: feat: lib

**Repo**: acme/lib

**Group**: default

**Goal**: Lib.

**Acceptance Criteria**:
- [ ] lib

**Dependencies**: None

### Gate: publish-lib

**After**: Issue 1

**Before**: Issue 2

**Condition**: the lib release is published.

### Issue 2: feat: app

**Repo**: acme/app

**Group**: default

**Goal**: App.

**Acceptance Criteria**:
- [ ] app

**Dependencies**: Blocked by Issue 1'

    cat > "$TEST_DIR/plan-table-gate.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: coordinated
milestone: "Coord Gate"
issue_count: 2
---

# PLAN: coord gate

## Status

Active

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#1: feat lib](https://example.com/1) | None | testable |
| ^_Repo: acme/lib \| Group: default_ | | |
| ^_Gate: publish-lib \| After: pr-lib-default \| Before: pr-app-default_ | | |
| [#2: feat app](https://example.com/2) | [#1](https://example.com/1) | testable |
| ^_Repo: acme/app \| Group: default_ | | |

## Dependency Graph

```mermaid
graph TD
    I1 --> I2
```
FIXTURE

    local outline_out="" table_out="" rc1=0 rc2=0
    outline_out=$("$PARSER_SCRIPT" "$TEST_DIR/plan-outline-gate.md" 2>/dev/null) || rc1=$?
    table_out=$("$PARSER_SCRIPT" "$TEST_DIR/plan-table-gate.md" 2>/dev/null) || rc2=$?
    if [[ $rc1 -ne 0 || $rc2 -ne 0 ]]; then
        fail "$name" "expected both paths to exit 0, got outline=$rc1 table=$rc2"
        teardown
        return
    fi

    local outline_graph table_graph
    outline_graph=$(echo "$outline_out" | jq -c '[.[] | {name, kind: .vars.NODE_KIND, waits_on}]')
    table_graph=$(echo "$table_out" | jq -c '[.[] | {name, kind: .vars.NODE_KIND, waits_on}]')
    if [[ "$outline_graph" == "$table_graph" ]]; then
        pass "$name (gate node and edges match the ^_Gate: row)"
    else
        fail "$name" "graphs differ: outline=$outline_graph table=$table_graph"
    fi

    local gate_vars
    gate_vars=$(echo "$outline_out" | jq -c '.[] | select(.name=="gate-publish-lib") | .vars')
    if [[ "$gate_vars" == '{"NODE_KIND":"gate"}' ]]; then
        pass "$name (gate carries only NODE_KIND)"
    else
        fail "$name" "unexpected gate vars: $gate_vars"
    fi

    teardown
}

# ── Fixture: coordinated outline path, a gate retargets after a seam split ──
# X->Y->X across repos forces repo-x to split; the gate declared on outline 3
# must follow outline 3 to its split node.
test_coordinated_outlines_gate_follows_split() {
    local name="coordinated outlines gate edge follows a seam split"
    setup

    write_coord_outline_plan "$TEST_DIR/plan-split-gate.md" '### Issue 1: feat: x base

**Repo**: acme/repo-x

**Group**: default

**Dependencies**: None

### Issue 2: feat: y middle

**Repo**: acme/repo-y

**Group**: default

**Dependencies**: Blocked by Issue 1

### Issue 3: feat: x top

**Repo**: acme/repo-x

**Group**: default

**Dependencies**: Blocked by Issue 2

### Gate: ship-x

**After**: Issue 3

**Condition**: repo-x top is released.'

    local output="" rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-split-gate.md" 2>/dev/null) || rc=$?
    local gate_waits
    gate_waits=$(echo "$output" | jq -c '.[] | select(.name=="gate-ship-x") | .waits_on' 2>/dev/null) || true
    if [[ $rc -eq 0 && "$gate_waits" == '["pr-repo-x-default-i3"]' ]]; then
        pass "$name (gate waits on the split node holding outline 3)"
    else
        fail "$name" "expected exit 0 and gate waits on pr-repo-x-default-i3; got rc=$rc waits=$gate_waits"
    fi

    teardown
}

# assert_outline_refusal <name> <path> <expected-exit> <stderr-pattern>
assert_outline_refusal() {
    local name="$1" path="$2" want="$3" pattern="$4"
    local out="" err="" rc=0
    err=$("$PARSER_SCRIPT" "$path" 2>&1 >/dev/null) || rc=$?
    out=$("$PARSER_SCRIPT" "$path" 2>/dev/null) || true
    if [[ $rc -eq $want && -z "$out" ]] && grep -qF -- "$pattern" <<<"$err"; then
        pass "$name (exit $want, empty stdout, names the defect)"
    else
        fail "$name" "expected exit $want, empty stdout, stderr containing '$pattern'; got rc=$rc stdout=$out stderr=$err"
    fi
}

# ── Fixture: coordinated outline path refusals ──
test_coordinated_outlines_refusals() {
    setup

    write_coord_outline_plan "$TEST_DIR/missing-group.md" '### Issue 1: feat: a

**Repo**: acme/repo-a

**Group**: core

**Dependencies**: None

### Issue 3: feat: b

**Repo**: acme/repo-a

**Dependencies**: None'
    assert_outline_refusal "coordinated outlines missing Group refused" \
        "$TEST_DIR/missing-group.md" 2 \
        "coordinated outline Issue 3 is missing a Repo/Group declaration (**Repo**: owner/repo and **Group**: <pr-group>)"

    write_coord_outline_plan "$TEST_DIR/bad-repo.md" '### Issue 1: feat: a

**Repo**: acme/repo-a/extra

**Group**: core

**Dependencies**: None'
    assert_outline_refusal "coordinated outlines invalid repo tag refused" \
        "$TEST_DIR/bad-repo.md" 2 "coordinated outline Issue 1 has invalid repo tag 'acme/repo-a/extra'"

    write_coord_outline_plan "$TEST_DIR/bad-group.md" '### Issue 1: feat: a

**Repo**: acme/repo-a

**Group**: Core_Group

**Dependencies**: None'
    assert_outline_refusal "coordinated outlines invalid pr_group refused" \
        "$TEST_DIR/bad-group.md" 2 "has invalid pr_group tag 'Core_Group'"

    write_coord_outline_plan "$TEST_DIR/gate-missing.md" '### Issue 1: feat: a

**Repo**: acme/repo-a

**Group**: core

**Dependencies**: None

### Gate: release

**After**: Issue 1

**Before**: Issue 7'
    assert_outline_refusal "coordinated outlines gate naming a missing outline refused" \
        "$TEST_DIR/gate-missing.md" 2 "coordinated gate 'release' **Before**: names no outline: Issue 7"

    write_coord_outline_plan "$TEST_DIR/gate-bad-name.md" '### Issue 1: feat: a

**Repo**: acme/repo-a

**Group**: core

**Dependencies**: None

### Gate: Release_1

**After**: Issue 1'
    assert_outline_refusal "coordinated outlines invalid gate name refused" \
        "$TEST_DIR/gate-bad-name.md" 2 "coordinated gate name 'Release_1'"

    write_coord_outline_plan "$TEST_DIR/unresolved-dep.md" '### Issue 1: feat: a

**Repo**: acme/repo-a

**Group**: core

**Dependencies**: Blocked by Issue 9'
    assert_outline_refusal "coordinated outlines unresolved dependency refused" \
        "$TEST_DIR/unresolved-dep.md" 2 "issue 1 declares dependencies that name no sibling outline: Issue 9"

    write_coord_outline_plan "$TEST_DIR/no-outlines.md" 'No outlines were written here.'
    assert_outline_refusal "coordinated outlines with no outlines refused" \
        "$TEST_DIR/no-outlines.md" 2 "coordinated PLAN at tracking_level none has no issue outlines"

    teardown
}

# ── Fixture: an envelope without the repo key is a skew, not a PLAN defect ──
test_coordinated_outlines_envelope_skew() {
    local name="coordinated outlines envelope missing repo is reported as skew"
    setup

    write_coord_outline_plan "$TEST_DIR/plan-skew.md" "$COORD_OUTLINES_TWO_GROUPS"

    # A stand-in for a binary built before the repo/group/gates keys: a valid
    # v1 envelope whose outlines lack "repo".
    cat > "$TEST_DIR/old-shirabe" <<'STUB'
#!/usr/bin/env bash
echo '{"schema":"shirabe-plan-outlines/v1","outlines":[{"number":1,"title":"a","waits_on":[],"unresolved_dependencies":[],"group":"core"}],"nonconforming_headings":[],"gates":[]}'
STUB
    chmod +x "$TEST_DIR/old-shirabe"

    local rc=0 out="" err=""
    err=$(SHIRABE_BIN="$TEST_DIR/old-shirabe" "$PARSER_SCRIPT" "$TEST_DIR/plan-skew.md" 2>&1 >/dev/null) || rc=$?
    out=$(SHIRABE_BIN="$TEST_DIR/old-shirabe" "$PARSER_SCRIPT" "$TEST_DIR/plan-skew.md" 2>/dev/null) || true
    if [[ $rc -eq 1 && -z "$out" ]] && grep -q "out of step; rebuild or reinstall" <<<"$err" \
        && ! grep -q "missing a Repo/Group" <<<"$err"; then
        pass "$name (exit 1 with rebuild guidance)"
    else
        fail "$name" "expected exit 1 and rebuild guidance; got rc=$rc stderr=$err"
    fi

    teardown
}

# ── Fixture: a coordinated PLAN without tracking_level reads the table ──
# The outline form needs an explicit tracking_level: none. A PLAN carrying
# both outlines and a table, with no field, extracts from the table.
test_coordinated_without_tracking_level_uses_table() {
    local name="coordinated without tracking_level extracts from the table"
    setup

    cat > "$TEST_DIR/plan-both.md" <<'FIXTURE'
---
schema: plan/v1
status: Active
execution_mode: coordinated
milestone: "Coord Both"
issue_count: 1
---

# PLAN: coord both

## Status

Active

## Issue Outlines

### Issue 5: feat: outline only

**Repo**: acme/outline-repo

**Group**: outline

**Dependencies**: None

## Implementation Issues

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#1: feat a](https://example.com/1) | None | testable |
| ^_Repo: acme/repo-a \| Group: default_ | | |
FIXTURE

    local output="" rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-both.md" 2>/dev/null) || rc=$?
    local got
    got=$(echo "$output" | jq -c '[.[] | [.name, .vars.ISSUES, .vars.ISSUE_SOURCE]]' 2>/dev/null) || true
    if [[ $rc -eq 0 && "$got" == '[["pr-repo-a-default","1","github"]]' ]]; then
        pass "$name (table rows, not outlines)"
    else
        fail "$name" "expected the table's single node; got rc=$rc $got"
    fi

    teardown
}

# ── plan/v2 step plans ──
#
# The minimal step plan the validator's own tests use: steps 1 and 2
# detailed (step 2 depends on step 1), step 3 a one-line outline. Each mode
# variant is derived from it by a one-line rewrite of the frontmatter.
PLAN_V2_FIXTURE="$REPO_ROOT/crates/shirabe-validate/tests/fixtures/PLAN-v2-minimal.md"

# plan_v2_variant <out> <mode> [tracking_level] -- copy the fixture with its
# execution_mode set to <mode> and, when given, a tracking_level line added.
plan_v2_variant() {
    local out="$1" mode="$2" level="${3:-}"
    awk -v mode="$mode" -v level="$level" '
        /^execution_mode: / && !done {
            print "execution_mode: " mode
            if (level != "") print "tracking_level: " level
            done = 1
            next
        }
        { print }
    ' "$PLAN_V2_FIXTURE" > "$out"
}

# The task names, edges and ISSUE_SOURCE values, as one compact JSON value.
plan_v2_shape() {
    jq -c '[.[] | [.name, .waits_on, .vars.ISSUE_SOURCE, .vars.ARTIFACT_PREFIX]]'
}

test_plan_v2_single_pr() {
    local name="plan/v2 single-pr: one step-<N> task per step, in order, with its edges"
    setup

    local output="" rc=0
    output=$("$PARSER_SCRIPT" "$PLAN_V2_FIXTURE" 2>"$TEST_DIR/stderr") || rc=$?
    local got
    got=$(printf '%s' "$output" | plan_v2_shape 2>/dev/null) || got=""
    local want='[["step-1",[],"plan_outline","step-1"],["step-2",["step-1"],"plan_outline","step-2"],["step-3",["step-2"],"plan_outline","step-3"]]'
    if [[ $rc -ne 0 ]]; then
        fail "$name" "expected exit 0, got $rc: $(cat "$TEST_DIR/stderr")"
    elif [[ "$got" != "$want" ]]; then
        fail "$name" "expected $want, got $got"
    elif grep -q "asymmetric empty-deps" "$TEST_DIR/stderr"; then
        fail "$name" "an outline step's missing dependencies line raised the asymmetry warning"
    else
        pass "$name"
    fi

    teardown
}

test_plan_v2_multi_pr() {
    local name="plan/v2 multi-pr: the same task names and edges as single-pr"
    setup

    local level got rc output
    local want='[["step-1",[],"plan_item","step-1"],["step-2",["step-1"],"plan_item","step-2"],["step-3",["step-2"],"plan_item","step-3"]]'
    for level in "" none; do
        plan_v2_variant "$TEST_DIR/PLAN-multi.md" multi-pr "$level"
        rc=0
        output=$("$PARSER_SCRIPT" "$TEST_DIR/PLAN-multi.md" 2>"$TEST_DIR/stderr") || rc=$?
        got=$(printf '%s' "$output" | plan_v2_shape 2>/dev/null) || got=""
        if [[ $rc -ne 0 ]]; then
            fail "$name" "tracking_level '${level:-absent}': expected exit 0, got $rc: $(cat "$TEST_DIR/stderr")"
        elif [[ "$got" != "$want" ]]; then
            fail "$name" "tracking_level '${level:-absent}': expected $want, got $got"
        else
            pass "$name (tracking_level ${level:-absent})"
        fi
    done

    teardown
}

test_plan_v2_unsupported_tracking_level() {
    local name="plan/v2 refuses a tracking level other than none"
    setup

    local mode level rc
    for mode in single-pr multi-pr; do
        for level in issues issues-and-milestone; do
            plan_v2_variant "$TEST_DIR/PLAN-tracked.md" "$mode" "$level"
            rc=0
            "$PARSER_SCRIPT" "$TEST_DIR/PLAN-tracked.md" >/dev/null 2>"$TEST_DIR/stderr" || rc=$?
            if [[ $rc -ne 2 ]]; then
                fail "$name" "$mode/$level: expected exit 2, got $rc"
            elif ! grep -q "plan/v2 supports only tracking_level 'none'" "$TEST_DIR/stderr"; then
                fail "$name" "$mode/$level: message does not say plan/v2 supports only none: $(cat "$TEST_DIR/stderr")"
            else
                pass "$name ($mode, $level)"
            fi
        done
    done

    teardown
}

test_plan_v2_coordinated_refused() {
    local name="plan/v2 refuses execution_mode coordinated, naming plan/v1"
    setup

    plan_v2_variant "$TEST_DIR/PLAN-coord.md" coordinated none
    local rc=0
    "$PARSER_SCRIPT" "$TEST_DIR/PLAN-coord.md" >/dev/null 2>"$TEST_DIR/stderr" || rc=$?
    if [[ $rc -eq 2 ]] && grep -q "coordinated plan stays on plan/v1" "$TEST_DIR/stderr"; then
        pass "$name"
    else
        fail "$name" "expected exit 2 naming plan/v1, got $rc: $(cat "$TEST_DIR/stderr")"
    fi

    teardown
}

test_plan_v2_unresolved_step_refuses() {
    local name="plan/v2 refuses a dependency that names no step"
    setup

    sed 's/^\*\*Dependencies\*\*: Step 1$/**Dependencies**: Step 7/' "$PLAN_V2_FIXTURE" > "$TEST_DIR/PLAN-dangling.md"
    local rc=0
    "$PARSER_SCRIPT" "$TEST_DIR/PLAN-dangling.md" >/dev/null 2>"$TEST_DIR/stderr" || rc=$?
    if [[ $rc -eq 2 ]] && grep -q "step 2 declares dependencies that name no step: Step 7" "$TEST_DIR/stderr"; then
        pass "$name"
    else
        fail "$name" "expected exit 2 naming step 2 and Step 7, got $rc: $(cat "$TEST_DIR/stderr")"
    fi

    teardown
}

# Outline steps run in step order: each waits on the step before it, while a
# detailed step keeps exactly what its **Dependencies**: line declares. The
# validator's PLAN-v2-valid.md has two outline steps in a row (3 and 4); the
# variant makes detailed step 2 declare `None`, which must leave it with no
# edge even though it follows step 1.
test_plan_v2_outline_steps_wait_on_the_step_before() {
    local name="plan/v2 outline steps wait on the step before them; detailed steps keep their declared edges"
    setup

    local valid="$REPO_ROOT/crates/shirabe-validate/tests/fixtures/PLAN-v2-valid.md"
    local output="" rc=0 got want mode
    for mode in single-pr multi-pr; do
        sed "s/^execution_mode: .*/execution_mode: $mode/" "$valid" > "$TEST_DIR/PLAN-outlines.md"
        rc=0
        output=$("$PARSER_SCRIPT" "$TEST_DIR/PLAN-outlines.md" 2>"$TEST_DIR/stderr") || rc=$?
        got=$(printf '%s' "$output" | jq -c '[.[] | [.name, .waits_on]]' 2>/dev/null) || got=""
        want='[["step-1",[]],["step-2",["step-1"]],["step-3",["step-2"]],["step-4",["step-3"]]]'
        if [[ $rc -ne 0 ]]; then
            fail "$name" "$mode: expected exit 0, got $rc: $(cat "$TEST_DIR/stderr")"
        elif [[ "$got" != "$want" ]]; then
            fail "$name" "$mode: expected $want, got $got"
        else
            pass "$name ($mode, steps 3 and 4 are outlines)"
        fi
    done

    sed 's/^\*\*Dependencies\*\*: Step 1$/**Dependencies**: None/' "$PLAN_V2_FIXTURE" > "$TEST_DIR/PLAN-none.md"
    rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/PLAN-none.md" 2>"$TEST_DIR/stderr") || rc=$?
    got=$(printf '%s' "$output" | jq -c '[.[] | [.name, .waits_on]]' 2>/dev/null) || got=""
    want='[["step-1",[]],["step-2",[]],["step-3",["step-2"]]]'
    if [[ $rc -ne 0 ]]; then
        fail "$name" "Dependencies None: expected exit 0, got $rc: $(cat "$TEST_DIR/stderr")"
    elif [[ "$got" != "$want" ]]; then
        fail "$name" "Dependencies None: expected $want, got $got"
    else
        pass "$name (a detailed step declaring None keeps no edge)"
    fi

    teardown
}

test_unknown_schema_names_both_versions() {
    local name="exit 2 on a schema that is neither plan/v1 nor plan/v2"
    setup

    sed 's/^schema: plan\/v2$/schema: plan\/v3/' "$PLAN_V2_FIXTURE" > "$TEST_DIR/PLAN-v3.md"
    local rc=0
    "$PARSER_SCRIPT" "$TEST_DIR/PLAN-v3.md" >/dev/null 2>"$TEST_DIR/stderr" || rc=$?
    if [[ $rc -eq 2 ]] && grep -q "'plan/v1' or 'plan/v2', got: 'plan/v3'" "$TEST_DIR/stderr"; then
        pass "$name"
    else
        fail "$name" "expected exit 2 naming both versions, got $rc: $(cat "$TEST_DIR/stderr")"
    fi

    teardown
}

# A step's **Fixes**: line reaches its task as vars.FIX_REPORT, the run's fix
# report (skills/work-on/references/red-first.md). The fixture gains a Fixes
# line in step 2 and one inside a fenced block in step 1, which is not a
# declaration; steps 1 and 3 get no FIX_REPORT, and the plan still validates.
test_plan_v2_fixes_line() {
    local name="plan/v2 a step's Fixes line becomes its FIX_REPORT"
    setup

    awk '
        { print }
        /^\*\*Goal\*\*: The command line reaches/ { print ""; print "```"; print "**Fixes**: not a declaration, it is in a fence"; print "```" }
        /^\*\*Goal\*\*: A `greeting` value/ { print ""; print "**Fixes**: greet prints Hello for an empty name instead of error: name required" }
    ' "$PLAN_V2_FIXTURE" > "$TEST_DIR/PLAN-fixes.md"
    local output="" rc=0 got
    output=$("$PARSER_SCRIPT" "$TEST_DIR/PLAN-fixes.md" 2>"$TEST_DIR/stderr") || rc=$?
    got=$(printf '%s' "$output" | jq -c '[.[] | [.name, (.vars.FIX_REPORT // null)]]' 2>/dev/null) || got=""
    local want='[["step-1",null],["step-2","greet prints Hello for an empty name instead of error: name required"],["step-3",null]]'
    if [[ $rc -ne 0 ]]; then
        fail "$name" "expected exit 0, got $rc: $(cat "$TEST_DIR/stderr")"
    elif [[ "$got" != "$want" ]]; then
        fail "$name" "expected $want, got $got"
    elif ! "$SHIRABE_BIN" validate "$TEST_DIR/PLAN-fixes.md" >"$TEST_DIR/validate.out" 2>&1; then
        fail "$name" "a plan with a Fixes line does not pass shirabe validate: $(cat "$TEST_DIR/validate.out")"
    else
        pass "$name"
    fi

    # A Fixes line koto would refuse as a variable value (a comma, a
    # backtick) is refused here, naming the step, rather than failing the
    # child at init.
    sed 's/^\*\*Fixes\*\*: greet prints Hello for an empty name/**Fixes**: `greet` prints Hello, for an empty name/' \
        "$TEST_DIR/PLAN-fixes.md" > "$TEST_DIR/PLAN-badfix.md"
    rc=0
    "$PARSER_SCRIPT" "$TEST_DIR/PLAN-badfix.md" >/dev/null 2>"$TEST_DIR/stderr" || rc=$?
    if [[ $rc -eq 2 ]] && grep -q "step 2's \*\*Fixes\*\*: line uses a character koto refuses" "$TEST_DIR/stderr"; then
        pass "plan/v2 a Fixes line with a character koto refuses: exit 2 naming the step"
    else
        fail "plan/v2 a Fixes line with a character koto refuses: exit 2 naming the step" "rc=$rc: $(cat "$TEST_DIR/stderr")"
    fi

    # The colon inside the bold reads the same.
    sed 's/^\*\*Fixes\*\*: greet/**Fixes:** greet/' "$TEST_DIR/PLAN-fixes.md" > "$TEST_DIR/PLAN-colon.md"
    got=$("$PARSER_SCRIPT" "$TEST_DIR/PLAN-colon.md" 2>/dev/null | jq -r '.[1].vars.FIX_REPORT // ""')
    if [[ "$got" == "greet prints Hello for an empty name instead of error: name required" ]]; then
        pass "plan/v2 a **Fixes:** line with the colon inside the bold reads the same"
    else
        fail "plan/v2 a **Fixes:** line with the colon inside the bold reads the same" "got [$got]"
    fi

    teardown
}

# A step plan whose titles carry a command substitution, backticks, a leading
# `--`, an ANSI escape, a closing keyword and a mention. The fixture is
# /execute's (skills/execute/scripts/testdata/), shared with the scope and
# execute readers' suites. Task names come from step numbers, so nothing in a
# title reaches the task list or runs: four tasks in step order, no PWNED file.
test_plan_v2_hostile_titles() {
    local name="plan/v2 hostile step titles: exit 0, step-<N> tasks only, nothing runs"
    setup

    local fx="$REPO_ROOT/skills/execute/scripts/testdata/PLAN-v2-hostile.md"
    local output="" rc=0 got
    if ! "$SHIRABE_BIN" validate "$fx" >"$TEST_DIR/validate.out" 2>&1; then
        fail "$name" "the fixture does not pass shirabe validate: $(cat "$TEST_DIR/validate.out")"
        teardown
        return
    fi
    output=$(cd "$TEST_DIR" && "$PARSER_SCRIPT" "$fx" 2>"$TEST_DIR/stderr") || rc=$?
    got=$(printf '%s' "$output" | plan_v2_shape 2>/dev/null) || got=""
    local want='[["step-1",[],"plan_outline","step-1"],["step-2",["step-1"],"plan_outline","step-2"],["step-3",["step-2"],"plan_outline","step-3"],["step-4",["step-3"],"plan_outline","step-4"]]'
    if [[ $rc -ne 0 ]]; then
        fail "$name" "expected exit 0, got $rc: $(cat "$TEST_DIR/stderr")"
    elif [[ "$got" != "$want" ]]; then
        fail "$name" "expected $want, got $got"
    elif [[ -e "$TEST_DIR/PWNED" || -e "$SCRIPT_DIR/PWNED" || -e "$REPO_ROOT/PWNED" ]]; then
        fail "$name" "a PWNED file appeared"
    elif grep -q 'PWNED' <<<"$output"; then
        fail "$name" "title text reached the task list: $output"
    else
        pass "$name"
    fi

    teardown
}

# ── Fixtures: a #N in a table description row is text, not an issue row ──
# Every entity row is followed by an italic description row, and a
# description may cite an issue ("Lands after #7", "Fixes acme#461"). Only a
# row whose first cell holds the issue key is an entity row.
write_description_ref_plan() {
    local path="$1" mode="$2" table="$3"
    {
        printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: %s\n' "$mode"
        printf 'milestone: "Description refs"\nissue_count: 2\n---\n\n'
        printf '# PLAN: description refs\n\n## Status\n\nActive\n\n'
        printf '## Scope Summary\n\nTwo issues.\n\n## Decomposition Strategy\n\nHorizontal.\n\n'
        printf '## Implementation Issues\n\n'
        printf '| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n'
        printf '%s\n' "$table"
        printf '\n## Dependency Graph\n\n```mermaid\ngraph TD\n    I1 --> I2\n```\n\n'
        printf '## Implementation Sequence\n\ncore, then cli.\n'
    } > "$path"
}

assert_description_ref_coordinated() {
    local name="$1" table="$2"
    setup
    write_description_ref_plan "$TEST_DIR/plan-desc.md" coordinated "$table"

    local output="" rc=0 err="$TEST_DIR/desc.err"
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-desc.md" 2>"$err") || rc=$?
    if [[ $rc -ne 0 ]]; then
        fail "$name" "expected exit 0, got $rc: $(cat "$err")"
        teardown
        return
    fi
    pass "$name (exit 0)"

    local got
    got=$(echo "$output" | jq -c '[.[] | [.name, .vars.REPO, .vars.PR_GROUP, .vars.ISSUES]]') || true
    if [[ "$got" == '[["pr-repo-a-core","acme/repo-a","core","1"],["pr-repo-a-cli","acme/repo-a","cli","2"]]' ]]; then
        pass "$name (only issues 1 and 2, each with its own annotation)"
    else
        fail "$name" "expected core=[1], cli=[2]; got: $got"
    fi
    teardown
}

test_coordinated_description_row_issue_refs() {
    assert_description_ref_coordinated \
        "coordinated description row carrying #N after the Repo/Group row" \
        '| [#1: feat core](https://example.com/1) | None | testable |
| ^_Repo: acme/repo-a \| Group: core_ | | |
| _Lands after #7 merges._ | | |
| [#2: feat cli](https://example.com/2) | [#1](https://example.com/1) | testable |
| ^_Repo: acme/repo-a \| Group: cli_ | | |
| _Fixes acme#461._ | | |'

    assert_description_ref_coordinated \
        "coordinated description row carrying #N above the Repo/Group row" \
        '| [#1: feat core](https://example.com/1) | None | testable |
| _Lands after #7 merges._ | | |
| ^_Repo: acme/repo-a \| Group: core_ | | |
| [#2: feat cli](https://example.com/2) | [#1](https://example.com/1) | testable |
| _Fixes acme#461._ | | |
| ^_Repo: acme/repo-a \| Group: cli_ | | |'
}

test_multi_pr_description_row_issue_refs() {
    local name="multi-pr description row carrying #N"
    setup
    write_description_ref_plan "$TEST_DIR/plan-desc.md" multi-pr \
        '| [#1: feat core](https://example.com/1) | None | testable |
| _Lands after #7 merges._ | | |
| [#2: feat cli](https://example.com/2) | [#1](https://example.com/1) | testable |
| _Fixes acme#461._ | | |'

    local output="" rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-desc.md" 2>/dev/null) || rc=$?
    local got
    got=$(echo "$output" | jq -c '[.[] | [.name, .waits_on]]' 2>/dev/null) || true
    if [[ $rc -eq 0 && "$got" == '[["issue-1",[]],["issue-2",["issue-1"]]]' ]]; then
        pass "$name (two tasks, issue-2 waits on issue-1)"
    else
        fail "$name" "expected exit 0 and [issue-1, issue-2 <- issue-1]; got rc=$rc tasks=$got"
    fi
    teardown
}

test_coordinated_struck_through_entity_row() {
    assert_description_ref_coordinated \
        "coordinated struck-through entity and description rows" \
        '| ~~[#1: feat core](https://example.com/1)~~ | ~~None~~ | ~~testable~~ |
| ^_Repo: acme/repo-a \| Group: core_ | | |
| ~~_Lands after #7 merges._~~ | | |
| [#2: feat cli](https://example.com/2) | [#1](https://example.com/1) | testable |
| ^_Repo: acme/repo-a \| Group: cli_ | | |
| _Fixes acme#461._ | | |'
}

test_multi_pr_struck_through_entity_row() {
    local name="multi-pr struck-through entity and description rows"
    setup
    write_description_ref_plan "$TEST_DIR/plan-struck.md" multi-pr \
        '| ~~[#1: feat core](https://example.com/1)~~ | ~~None~~ | ~~testable~~ |
| ~~_Lands after #7 merges._~~ | | |
| [#2: feat cli](https://example.com/2) | [#1](https://example.com/1) | testable |
| _Fixes acme#461._ | | |'

    local output="" rc=0
    output=$("$PARSER_SCRIPT" "$TEST_DIR/plan-struck.md" 2>/dev/null) || rc=$?
    local got
    got=$(echo "$output" | jq -c '[.[] | [.name, .waits_on]]' 2>/dev/null) || true
    if [[ $rc -eq 0 && "$got" == '[["issue-1",[]],["issue-2",["issue-1"]]]' ]]; then
        pass "$name (struck-through issue-1 kept, no phantom from its description)"
    else
        fail "$name" "expected exit 0 and [issue-1, issue-2 <- issue-1]; got rc=$rc tasks=$got"
    fi
    teardown
}

build_shirabe_binary

echo "Running plan-to-tasks.sh tests..." >&2
echo "" >&2

test_coordinated_basic
test_coordinated_contraction_cycle_resolved
test_coordinated_atomicity_refused
test_coordinated_atomicity_refused_pr_nodes
test_coordinated_gate_node
test_coordinated_invalid_tags
test_coordinated_single_repo_two_groups
test_coordinated_outlines_two_groups
test_coordinated_outlines_gate_block
test_coordinated_outlines_gate_follows_split
test_coordinated_outlines_refusals
test_coordinated_outlines_envelope_skew
test_coordinated_without_tracking_level_uses_table
test_coordinated_description_row_issue_refs
test_multi_pr_description_row_issue_refs
test_coordinated_struck_through_entity_row
test_multi_pr_struck_through_entity_row
test_multi_pr_basic
test_single_pr_basic
test_single_pr_diamond
test_issueless_multi_pr
test_multi_pr_with_issues_unchanged
test_unrecognized_tracking_level_falls_through
test_missing_file_exit_code
test_wrong_schema_exit_code
test_missing_execution_mode
test_single_pr_placeholder_deps
test_single_pr_section_header_deps
test_single_pr_name_truncation
test_single_pr_type_annotation
test_single_pr_missing_type
test_single_pr_files_waits_on
test_single_pr_type_annotation_mixed_case
test_single_pr_deps_colon_outside_bold
test_single_pr_deps_colon_inside_bold
test_single_pr_deps_colon_both_forms_identical_structure
test_parser_colon_placements_are_equivalent
test_single_pr_trailing_empty_fields_survive
test_single_pr_unresolvable_dependency_refuses
test_single_pr_missing_sibling_refuses
test_single_pr_noncanonical_headings_fail_closed
test_single_pr_missing_binary_fails_hard
test_single_pr_unknown_envelope_schema_refused
test_single_pr_asymmetric_empty_deps_warns
test_single_pr_all_empty_deps_no_warning
test_single_pr_single_issue_no_warning
test_single_pr_section_header_deps_unchanged
test_single_pr_slug_collision
test_plan_v2_single_pr
test_plan_v2_multi_pr
test_plan_v2_unsupported_tracking_level
test_plan_v2_coordinated_refused
test_plan_v2_unresolved_step_refuses
test_plan_v2_outline_steps_wait_on_the_step_before
test_plan_v2_hostile_titles
test_plan_v2_fixes_line
test_unknown_schema_names_both_versions

echo "" >&2
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed" >&2

if [[ $FAIL_COUNT -gt 0 ]]; then
    exit 1
fi
exit 0
