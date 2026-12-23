#!/usr/bin/env bash
# Tests for the detection branch of lifecycle.yml's "Coordination merge-last
# gate" step, run from the workflow file itself.
#
# The step's `run:` script is cut out of .github/workflows/lifecycle.yml, its
# `${{ ... }}` expressions are replaced with a ready PR's values, and it runs
# under `bash -e` (as Actions runs it) with PR_BODY set and stand-ins for gh
# and shirabe on PATH. A plain body, which carries no declaration, must take
# the skip branch with exit 0 and no gh call. An old-shape body, which still
# carries the declaration, must reach the gate. The workflow is unchanged by
# the move to plain bodies; this pins what it does with each shape.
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

# gh and shirabe stand-ins that log their calls and fail, so the gate path
# stops right after detection.
mkdir -p "$T/bin"
for tool in gh shirabe; do
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s $*" >>"%s/calls"\nexit 3\n' "$tool" "$T" >"$T/bin/$tool"
    chmod +x "$T/bin/$tool"
done

# run_step <body> -- OUT, RC; the call log starts empty.
run_step() {
    local rc=0
    : >"$T/calls"
    OUT="$(cd "$T" && PATH="$T/bin:$PATH" PR_BODY="$1" bash -e "$T/step.sh" 2>&1)" || rc=$?
    RC="$rc"
}

PLAIN='The coordination pull request for x, which merges after every node pull request.

---

## Node pull requests

- o/r#5 (open)'
run_step "$PLAIN"
SKIP='Not a coordination PR (no declaration marker); skipping merge-last gate.'
if [ "$RC" -eq 0 ] && grep -qxF "$SKIP" <<<"$OUT"; then
    check "a plain body skips the gate with exit 0" yes
else
    check "a plain body skips the gate with exit 0" no "rc=$RC out=[$OUT]"
fi
if [ -s "$T/calls" ]; then
    check "the skip makes no gh or shirabe call" no "$(cat "$T/calls")"
else
    check "the skip makes no gh or shirabe call" yes
fi

OLD='The coordination pull request for x.

---

# Coordination PR: x

> This is a **coordination PR** for a coordinated effort. It is docs-only and
> merges **last**.

## PR Index

- n1 | o/r:docs/plans/PLAN-x.md#5 | open'
run_step "$OLD"
if grep -qxF 'Coordination PR detected and ready; running the merge-last gate.' <<<"$OUT"; then
    check "an old-shape body reaches the gate" yes
else
    check "an old-shape body reaches the gate" no "rc=$RC out=[$OUT]"
fi

echo
echo "lifecycle-merge-gate-detect: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
