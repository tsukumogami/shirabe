#!/usr/bin/env bash
# Tests for lifecycle.yml's "Coordination merge-last gate" step, run from the
# workflow file itself.
#
# The step's `run:` script is cut out of .github/workflows/lifecycle.yml, its
# `${{ ... }}` expressions are replaced with a ready PR's values, and it runs
# under `bash -e` (as Actions runs it) with the step's variables set and
# stand-ins for gh and shirabe on PATH. Both bodies a coordination PR can have
# must reach the gate with every listed pull request; an ordinary body must take
# the skip branch with exit 0 and no gh call; a list that can't be read, and an
# empty one, must fail the step before the gate.
#
# Usage: bash scripts/lifecycle-merge-gate-detect_test.sh

set -euo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WORKFLOW="$SCRIPT_DIR/../.github/workflows/lifecycle.yml"

T="$(mktemp -d "${TMPDIR:-/tmp}/lifecycle-merge-gate.XXXXXX")" || {
    echo "mktemp failed" >&2
    exit 1
}
ktg_on_exit 'rm -rf "$T"'

PASS=0
FAIL=0
check() {
    if [ "$2" = yes ]; then
        PASS=$((PASS + 1))
        echo "PASS: $1"
    else
        FAIL=$((FAIL + 1))
        echo "FAIL: $1"
        [ -z "${3-}" ] || echo "  $3"
    fi
}

# The step's run: block: from the `run: |` line after the step's name to the
# next line indented no deeper than `run:` itself, with the block's own
# indentation removed.
awk '
    /^      - name: Coordination merge-last gate[ \t]*$/ { step = 1; next }
    step && /^      - name: / { exit }
    step && /^        run: \|[ \t]*$/ { inrun = 1; next }
    inrun {
        if ($0 ~ /^[ \t]*$/) { print ""; next }
        if ($0 !~ /^          /) exit
        print substr($0, 11)
    }
' "$WORKFLOW" >"$T/step.raw"
[ -s "$T/step.raw" ] || { echo "FAIL: no run: block found for the merge-last gate step"; exit 1; }

# A ready PR #7 in o/r.
sed -e 's/\${{ github\.event\.pull_request\.draft }}/false/g' \
    -e 's/\${{ github\.event\.pull_request\.number }}/7/g' \
    -e 's#\${{ github\.repository }}#o/r#g' \
    "$T/step.raw" >"$T/step.sh"
if grep -q '\${{' "$T/step.sh"; then
    check "every expression in the step is substituted" no "$(grep '\${{' "$T/step.sh")"
else
    check "every expression in the step is substituted" yes
fi

# Stand-ins that log their calls. gh prints the live body and exits GH_RC;
# shirabe exits GATE_RC. Each notes a call made with another token than
# WANT_TOKEN, or with the passed-in token's own variable still set.
mkdir -p "$T/bin" "$T/.shirabe-src"
ln -s "$SCRIPT_DIR" "$T/.shirabe-src/scripts"
cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >>"$STEP_DIR/calls"
[ "${GH_TOKEN-}" = "$WANT_TOKEN" ] || echo "gh with another token" >>"$STEP_DIR/calls"
[ -z "${COORDINATION_READ_TOKEN+set}" ] || echo "gh with the second variable" >>"$STEP_DIR/calls"
[ "${GH_RC:-0}" -eq 0 ] || exit "$GH_RC"
printf '%s\n' "$LIVE_BODY"
STUB
cat >"$T/bin/shirabe" <<'STUB'
#!/usr/bin/env bash
printf 'shirabe %s\n' "$*" >>"$STEP_DIR/calls"
[ "${GH_TOKEN-}" = "$WANT_TOKEN" ] || echo "shirabe with another token" >>"$STEP_DIR/calls"
[ -z "${COORDINATION_READ_TOKEN+set}" ] || echo "shirabe with the second variable" >>"$STEP_DIR/calls"
exit "${GATE_RC:-0}"
STUB
chmod +x "$T/bin/gh" "$T/bin/shirabe"
JOB_TOKEN=stand-in-job-token
PASSED_TOKEN=stand-in-passed-token
TOKEN_PRINTED=no

# run_step <event body> [<live body>] -- OUT, RC, CALLS. HOME_VISIBILITY, READ,
# WANT_TOKEN, GH_RC and GATE_RC come from the caller; the live body is the
# event's by default. READ is the secret, empty by default, as Actions passes an
# absent one.
run_step() {
    local rc=0
    : >"$T/calls"
    OUT="$(cd "$T" && PATH="$T/bin:$PATH" PR_BODY="$1" LIVE_BODY="${2-$1}" STEP_DIR="$T" \
        GH_TOKEN="$JOB_TOKEN" COORDINATION_READ_TOKEN="${READ:-}" \
        WANT_TOKEN="${WANT_TOKEN:-$JOB_TOKEN}" HOME_VISIBILITY="${HOME_VISIBILITY-public}" \
        bash -e "$T/step.sh" 2>&1)" || rc=$?
    RC="$rc"
    CALLS="$(cat "$T/calls")"
    case "$OUT" in *"$JOB_TOKEN"* | *"$PASSED_TOKEN"*) TOKEN_PRINTED=yes ;; esac
}
# want <name> <rc> <calls> <line of the output>
want() {
    if [ "$RC" -eq "$2" ] && [ "$CALLS" = "$3" ] && grep -qxF -- "$4" <<<"$OUT"; then
        check "$1" yes
    else
        check "$1" no "rc=$RC calls=[$CALLS] out=[$OUT]"
    fi
}
VIEW='gh pr view 7 --json body --jq .body'
GATE='shirabe validate --merge-gate --mode=ready --visibility'
SKIP='Not a coordination PR; skipping merge-last gate.'
FOUND='Coordination PR detected and ready; running the merge-last gate.'
UNREADABLE="::error::The coordination PR's list of pull requests can't be read; merge-last gate blocks."
EMPTY='::error::Coordination PR is ready but its PR-index is empty; merge-last gate blocks.'

PLAIN='The coordination pull request for x, which merges after every node pull request.

---

## Node pull requests

- o/r#5 (open)'
run_step "$PLAIN"
want "a plain body reaches the gate with its node pull request" 0 \
    "$VIEW
$GATE=public --pr o/r:pull/5#5" "$FOUND"

# The passed-in token is used only when the calling repository is private.
READ="$PASSED_TOKEN" run_step "$PLAIN"
want "a public caller that passes a token gets the job's own" 0 \
    "$VIEW
$GATE=public --pr o/r:pull/5#5" "$FOUND"
HOME_VISIBILITY=private READ="$PASSED_TOKEN" WANT_TOKEN="$PASSED_TOKEN" run_step "$PLAIN"
want "a private caller that passes a token gets it" 0 \
    "$VIEW
$GATE=private --pr o/r:pull/5#5" "$FOUND"
HOME_VISIBILITY=private READ="" run_step "$PLAIN"
want "a private caller with an empty token gets the job's own" 0 \
    "$VIEW
$GATE=private --pr o/r:pull/5#5" "$FOUND"

HOME_VISIBILITY="" READ="$PASSED_TOKEN" run_step "$PLAIN"
want "a caller of unknown visibility gets the job's own token" 0 \
    "$VIEW
$GATE= --pr o/r:pull/5#5" "$FOUND"

run_step "$PLAIN" "$PLAIN
- o/r#6 (merged)
- o/other#9 (open)
- o/r#7 (open)"
want "the live list is the one gated, without the coordination PR itself" 0 \
    "$VIEW
$GATE=public --pr o/other:pull/9#9 --pr o/r:pull/5#5 --pr o/r:pull/6#6" "$FOUND"

GATE_RC=2 run_step "$PLAIN"
want "a gate that blocks fails the step" 2 \
    "$VIEW
$GATE=public --pr o/r:pull/5#5" "$FOUND"

GH_RC=4 run_step "$PLAIN"
want "a live body that can't be read fails the step before the gate" 4 "$VIEW" "$FOUND"

run_step "$PLAIN
- o/r (open)"
want "a list with a line that can't be read fails the step before the gate" 1 "$VIEW" "$UNREADABLE"

run_step 'The coordination pull request for x.

---

No node pull request is open yet.'
want "a plain body with no node pull request fails the step" 1 "$VIEW" "$EMPTY"

run_step 'Fix the thing.

---

Fixes #3'
want "an ordinary body skips the gate, with no gh or shirabe call" 0 "" "$SKIP"

run_step 'Explain the list.

---

## Node pull requests

This section says how node pull requests are listed.

Fixes #3'
want "an ordinary body with a section of that name skips the gate" 0 "" "$SKIP"

# The body /scope opens it with lists nothing yet.
run_step 'The coordination pull request for x, which merges after every node pull request.

---

## Documents

- docs/designs/DESIGN-x.md'
want "the body /scope posts reaches the gate step and fails it" 1 "$VIEW" "$EMPTY"

# A detection that fails is neither answer.
mv "$T/.shirabe-src/scripts" "$T/scripts.link"
mkdir "$T/.shirabe-src/scripts"
printf 'exit 2\n' >"$T/.shirabe-src/scripts/coordination-gate-refs.sh"
run_step 'Fix the thing.'
want "a detection that fails stops the step, with no gh or shirabe call" 1 "" \
    "::error::Could not tell whether this is a coordination PR; merge-last gate blocks."
rm -f "$T/.shirabe-src/scripts/coordination-gate-refs.sh"
rmdir "$T/.shirabe-src/scripts"
mv "$T/scripts.link" "$T/.shirabe-src/scripts"

run_step ""
want "an empty body skips the gate" 0 "" "$SKIP"

sed 's/\[ "false" != "false" \]/[ "true" != "false" ]/' "$T/step.sh" >"$T/draft.sh"
mv "$T/step.sh" "$T/ready.sh"
mv "$T/draft.sh" "$T/step.sh"
run_step "$PLAIN"
want "a draft skips the gate, with no gh or shirabe call" 0 "" "PR is draft; skipping coordination merge-last gate."
mv "$T/ready.sh" "$T/step.sh"

OLD='The coordination pull request for x.

---

# Coordination PR: x

> This is a **coordination PR** for a coordinated effort. It is docs-only and
> merges **last**.

## PR Index

- n1 | o/r:docs/plans/PLAN-x.md#5 | open'
run_step "$OLD"
want "an older body reaches the gate with its indexed pull request" 0 \
    "$VIEW
$GATE=public --pr o/r:docs/plans/PLAN-x.md#5" "$FOUND"

if [ "$TOKEN_PRINTED" = no ]; then
    check "no case prints either token" yes
else
    check "no case prints either token" no
fi

# What the step's variables are set from. Actions evaluates these, so only
# their text can be checked here.
# shellcheck disable=SC2016
for line in \
    'COORDINATION_READ_TOKEN: ${{ secrets.coordination-read-token }}' \
    "HOME_VISIBILITY: \${{ github.event.repository.private && 'private' || 'public' }}"; do
    if [ "$(grep -cF "          $line" "$WORKFLOW")" -eq 1 ]; then
        check "the step sets ${line%%:*} from the caller" yes
    else
        check "the step sets ${line%%:*} from the caller" no "$line"
    fi
done
# Outside comments, the token is declared once and used on that one line.
USES="$(grep -v '^ *#' "$WORKFLOW" | grep -cF 'coordination-read-token')"
if [ "$USES" -eq 2 ] && grep -A6 '^      coordination-read-token:$' "$WORKFLOW" | grep -qx '        required: false'; then
    check "the token is optional and no other step gets it" yes
else
    check "the token is optional and no other step gets it" no "$USES uses"
fi

echo
echo "lifecycle-merge-gate-detect: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
