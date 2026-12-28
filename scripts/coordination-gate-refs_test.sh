#!/usr/bin/env bash
# Tests for scripts/coordination-gate-refs.sh, the ref extraction and
# self-reference filter behind lifecycle.yml's coordination merge-last gate.
#
# The coordination PR under test is tsukumogami/shirabe#500. Its index can name
# itself in a single-repo effort; that entry must be dropped while every other
# ref survives.
#
# Usage: bash scripts/coordination-gate-refs_test.sh

set -euo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SUT="$SCRIPT_DIR/coordination-gate-refs.sh"

SELF_REPO="tsukumogami/shirabe"
SELF_NUMBER="500"

PASS=0
FAIL=0

# run_refs <body> -> prints the script's output for the fixed self PR.
run_refs() {
    printf '%s\n' "$1" | bash "$SUT" "$SELF_REPO" "$SELF_NUMBER"
}

assert_eq() {
    local name="$1" expected="$2" actual="$3"
    if [ "$expected" = "$actual" ]; then
        PASS=$((PASS + 1))
        echo "PASS: $name"
    else
        FAIL=$((FAIL + 1))
        echo "FAIL: $name"
        echo "  expected: $(printf '%s' "$expected" | tr '\n' ' ')"
        echo "  actual:   $(printf '%s' "$actual" | tr '\n' ' ')"
    fi
}

NL='
'

# --- self-reference dropped, same-repo other PR kept ---
BODY="> This is a **coordination PR** for a coordinated effort.

## PR Index

- pr-1 | tsukumogami/shirabe:docs/plans/PLAN-x.md#498 | open
- pr-2 | tsukumogami/shirabe:docs/plans/PLAN-x.md#499 | merged
- coord | tsukumogami/shirabe:docs/plans/PLAN-x.md#500 | open"
assert_eq "self-ref dropped, same-repo other PRs kept" \
    "tsukumogami/shirabe:docs/plans/PLAN-x.md#498${NL}tsukumogami/shirabe:docs/plans/PLAN-x.md#499" \
    "$(run_refs "$BODY")"

# --- same number in another repository is kept ---
BODY="- pr-1 | tsukumogami/koto:docs/plans/PLAN-y.md#500 | open
- coord | tsukumogami/shirabe:docs/plans/PLAN-x.md#500 | open"
assert_eq "same number in another repo kept" \
    "tsukumogami/koto:docs/plans/PLAN-y.md#500" \
    "$(run_refs "$BODY")"

# --- self-reference matched case-insensitively (GitHub slugs are) ---
BODY="- coord | Tsukumogami/Shirabe:docs/plans/PLAN-x.md#500 | open
- pr-1 | tsukumogami/shirabe:docs/plans/PLAN-x.md#5000 | open"
assert_eq "self-ref matched case-insensitively; #5000 is not #500" \
    "tsukumogami/shirabe:docs/plans/PLAN-x.md#5000" \
    "$(run_refs "$BODY")"

# --- self-reference-only index is empty ---
BODY="- coord | tsukumogami/shirabe:docs/plans/PLAN-x.md#500 | open"
assert_eq "self-ref-only index prints nothing (empty index)" "" "$(run_refs "$BODY")"

# --- no refs at all is empty, not an error ---
assert_eq "body with no refs prints nothing" "" "$(run_refs "no index here")"

# --- duplicates collapse ---
BODY="- a | tsukumogami/koto:docs/x.md#7 | open
- b | tsukumogami/koto:docs/x.md#7 | open"
assert_eq "duplicate refs collapse" "tsukumogami/koto:docs/x.md#7" "$(run_refs "$BODY")"

# --- the bodies /execute renders from a run's record ---
# skills/execute/scripts/testdata/rendered-body-*.md, the golden renders of
# scripts/lib/coordination-body.sh, whose coordination PR is acme/repo-a#10.
# The render never indexes the coordination PR, so the filter keeps every
# node and follow-up line and drops nothing.
RENDERED="$SCRIPT_DIR/../skills/execute/scripts/testdata"
assert_eq "rendered body (open nodes, a person's Part 1)" \
    "acme/repo-a:docs/plans/PLAN-t.md#11${NL}acme/repo-a:docs/plans/PLAN-t.md#12" \
    "$(bash "$SUT" acme/repo-a 10 < "$RENDERED/rendered-body-open.md")"
assert_eq "rendered body (merged, closed, follow-ups)" \
    "acme/repo-a:docs/plans/PLAN-t.md#11${NL}acme/repo-a:docs/plans/PLAN-t.md#21${NL}acme/repo-a:docs/plans/PLAN-t.md#22${NL}acme/repo-b:docs/plans/PLAN-t.md#5${NL}acme/repo-b:docs/plans/PLAN-t.md#7" \
    "$(bash "$SUT" acme/repo-a 10 < "$RENDERED/rendered-body-mixed.md")"
assert_eq "rendered body (the composed Part 1)" \
    "acme/repo-a:docs/plans/PLAN-t.md#11" \
    "$(bash "$SUT" acme/repo-a 10 < "$RENDERED/rendered-body-composed.md")"

# --- the plain body's list ---
# plain <list text> -> a plain body with that text below the `---`.
plain() {
    printf 'Coordination pull request for x. See acme/other#99.\n\n---\n\n%s' "$1"
}
HEADING="## Node pull requests"

assert_eq "plain body: every line of the list, whatever its state" \
    "acme/a:pull/11#11${NL}acme/b.c:pull/5#5${NL}tsukumogami/shirabe:pull/498#498${NL}tsukumogami/shirabe:pull/499#499" \
    "$(run_refs "$(plain "$HEADING

- tsukumogami/shirabe#498 (open)
- tsukumogami/shirabe#499 (merged)
- acme/a#11 (closed)
- acme/b.c#5 (unknown)")")"

assert_eq "plain body: the coordination PR itself is dropped" \
    "acme/a:pull/500#500" \
    "$(run_refs "$(plain "$HEADING

- Tsukumogami/Shirabe#500 (open)
- acme/a#500 (open)")")"

assert_eq "plain body with CRLF line ends" \
    "acme/a:pull/11#11" \
    "$(run_refs "$(plain "$HEADING

- acme/a#11 (open)" | awk '{ printf "%s\r\n", $0 }')")"

assert_eq "plain body: a list above the first --- isn't read" \
    "acme/a:pull/11#11" \
    "$(run_refs "$HEADING

- acme/z#1 (open)

\`\`\`
---
\`\`\`

- acme/z#2 (open)

$(plain "$HEADING

- acme/a#11 (open)")")"

assert_eq "plain body: the list ends at the next heading" \
    "acme/a:pull/11#11" \
    "$(run_refs "$(plain "$HEADING

- acme/a#11 (open)

## Notes

- see acme/z#3")")"

assert_eq "plain body with no node pull request prints nothing" "" \
    "$(run_refs "$(plain "No node pull request is open yet.")")"

# refused <name> <list text> -- the list can't be read: exit 3, nothing printed.
refused() {
    local out rc=0
    out="$(run_refs "$(plain "$2")" 2>/dev/null)" || rc=$?
    assert_eq "$1" "rc=3 out=[]" "rc=$rc out=[$out]"
}
refused "an entry with no number is refused, and the good one isn't printed" "$HEADING

- acme/a#11 (open)
- acme/b (open)"
refused "an entry in an unknown state is refused" "$HEADING

- acme/a#11 (ready)"
refused "an entry given as a link is refused" "$HEADING

- https://github.com/acme/a/pull/11 (open)"
refused "prose inside the list is refused" "$HEADING

- acme/a#11 (open)

The other one follows."

# --- --is-coordination ---
# detect <name> <want rc> <body>
detect() {
    local rc=0
    printf '%s\n' "$3" | bash "$SUT" --is-coordination >/dev/null 2>&1 || rc=$?
    assert_eq "$1" "$2" "$rc"
}
detect "is one: the older declaration" 0 "> This is a **coordination PR** for a coordinated effort."
detect "is one: a plain body with a list" 0 "$(plain "$HEADING

- acme/a#11 (open)")"
detect "is one: a plain body with no node pull request yet" 0 "$(plain "No node pull request is open yet.")"
detect "is one: the heading with nothing below it" 0 "$(plain "$HEADING")"
detect "is one: the heading with only another section below it" 0 "$(plain "$HEADING

## Notes")"
detect "is one: a damaged first entry" 0 "$(plain "$HEADING

acme/a#11 (open)")"
detect "is one: the body /scope opens it with" 0 "The coordination pull request for a-topic, which merges after every node pull request.

---

## Documents

- docs/designs/DESIGN-a-topic.md"
# The same, with the sentence taken from the script that writes it.
SENTENCE="$(sed -n "s/^ *printf '\\(The coordination [^']*\\.\\)[^']*' .*/\\1/p" \
    "$SCRIPT_DIR/../skills/scope/scripts/publish-scoping-pr.sh")"
detect "is one: the sentence publish-scoping-pr.sh writes" 0 "${SENTENCE/\%s/a-topic}

---

## Documents"
detect "is not one: /scope's sentence quoted in a fence" 1 "\`\`\`
The coordination pull request for a-topic, which merges after every node pull request.
\`\`\`"
detect "is not one: /scope's sentence inside another" 1 "It said: The coordination pull request for a-topic, which merges after every node pull request."
detect "is not one: an ordinary body" 1 "Fix the thing.

---

Fixes #3"
detect "is not one: an empty body" 1 ""
detect "is not one: the heading above the first ---" 1 "$HEADING

- acme/a#11 (open)

---

Fixes #3"
detect "is not one: the heading with no ---" 1 "$HEADING

- acme/a#11 (open)"
detect "is not one: the heading followed by prose" 1 "$(plain "$HEADING

This section explains how they are listed.")"
# The body /scope rewrites after a render: its own section comes first below the
# ---, and the list it keeps comes after.
DOCUMENTS="## Documents

- docs/designs/DESIGN-a-topic.md"
LIST_AFTER="---

$DOCUMENTS

$HEADING

- acme/a#11 (open)"
COMPOSED="$(head -n 1 "$SCRIPT_DIR/../skills/execute/scripts/testdata/rendered-body-composed.md")"
detect "is one: a person's opening line, and the list after another section" 0 "My own words.

$LIST_AFTER"
detect "is one: /execute's own sentence, and the list after another section" 0 "$COMPOSED

$LIST_AFTER"
detect "is one: /execute's own sentence, and no list" 0 "$COMPOSED

---

$DOCUMENTS"
detect "is one: /execute's own sentence with another number" 0 "${COMPOSED/for 2 node/for 14 node}

---

$DOCUMENTS"
# An ordinary body with that heading and an entry in the same form below its first
# --- can't be told apart. It counts as one, and the gate waits for what it lists.
detect "is one: an ordinary body with such a list below its first ---" 0 "$(plain "Some notes.

$HEADING

- acme/a#11 (open)")"
detect "is not one: the heading followed by prose, above the first ---" 1 "$HEADING

This section explains how they are listed.

---

Fixes #3"
detect "is not one: the heading and its list in a fence above the first ---" 1 "\`\`\`
$HEADING

- acme/a#11 (open)
\`\`\`

---

Fixes #3"
detect "is not one: the heading and its list in a fence right below the ---" 1 "$(plain "\`\`\`
$HEADING

- acme/a#11 (open)
\`\`\`")"
detect "is not one: /execute's sentence quoted in a fence" 1 "\`\`\`
$COMPOSED
\`\`\`"
detect "is not one: /execute's sentence inside another" 1 "It said: $COMPOSED"
detect "is not one: the heading after another section, followed by prose" 1 "$(plain "$DOCUMENTS

$HEADING

This section explains how they are listed.")"
detect "is not one: the heading after another section, with its list in a fence" 1 "$(plain "$DOCUMENTS

$HEADING

\`\`\`
- acme/a#11 (open)
\`\`\`")"
detect "is not one: the heading and its list in a fence after another section" 1 "$(plain "$DOCUMENTS

\`\`\`
$HEADING

- acme/a#11 (open)
\`\`\`")"
detect "is not one: a plain body quoted in a fence" 1 "Example:

\`\`\`
$(plain "$HEADING

- acme/a#11 (open)")
\`\`\`"

# --- a list quoted in a fence below the list is not read ---
assert_eq "a list in a fence is not read" "acme/a:pull/11#11" "$(run_refs "$(plain "$HEADING

- acme/a#11 (open)

## Notes

\`\`\`
$HEADING

- acme/b#12 (open)
\`\`\`")")"

# --- usage errors ---
if printf '' | bash "$SUT" "$SELF_REPO" "abc" >/dev/null 2>&1; then
    FAIL=$((FAIL + 1)); echo "FAIL: non-numeric pr-number rejected"
else
    PASS=$((PASS + 1)); echo "PASS: non-numeric pr-number rejected"
fi
if printf '' | bash "$SUT" "$SELF_REPO" >/dev/null 2>&1; then
    FAIL=$((FAIL + 1)); echo "FAIL: missing argument rejected"
else
    PASS=$((PASS + 1)); echo "PASS: missing argument rejected"
fi

echo ""
echo "coordination-gate-refs: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
