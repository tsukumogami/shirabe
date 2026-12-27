#!/usr/bin/env bash
# check-evals-exist_test.sh -- test harness for scripts/check-evals-exist.sh
#
# Usage: bash scripts/check-evals-exist_test.sh
#        /bin/bash scripts/check-evals-exist_test.sh   (macOS: the bash 3.2 floor)
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed
#
# No model, no network, no koto. Each case builds a throwaway tree under this
# suite's own temporary directory holding a copy of check-evals-exist.sh and
# the runner it asks in scripts/ and fixture skills in skills/, and runs the copy, which reads the
# skills beside it. Only that directory is removed at the end. The check runs
# under this suite's own shell ($BASH), so running the suite with /bin/bash on
# macOS checks the check on bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CHECK_SRC="$SCRIPT_DIR/check-evals-exist.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-evals-exist-test.XXXXXX") || { echo "mktemp failed" >&2; exit 1; }
T=$(cd "$T" && pwd -P) || exit 1
cleanup() { case "${T:-}" in */check-evals-exist-test.*) rm -rf "$T" ;; esac; return 0; }
ktg_on_exit cleanup

ROOT=""
OUT=""
RC=0
N=0

DESCRIPTION='{"grader": "description", "name": "described", "prompt": "p", "expectations": ["e"]}'
SCRIPT='{"grader": "script", "name": "handoff", "handoff": "b", "run": "scripts/check-handoff.sh a b"}'

# new_tree: a fresh root with the check copied into scripts/.
new_tree() {
    N=$((N + 1))
    ROOT="$T/root.$N"
    mkdir -p "$ROOT/scripts/lib" "$ROOT/skills" || exit 1
    cp "$CHECK_SRC" "$ROOT/scripts/check-evals-exist.sh" || exit 1
    cp "$SCRIPT_DIR/lib/script-cases.py" "$SCRIPT_DIR/lib/check-evals-shape.py" "$ROOT/scripts/lib/" || exit 1
}

# skill <name> <evals entries, comma-joined JSON objects> [exempt]
skill() {
    mkdir -p "$ROOT/skills/$1/evals" || exit 1
    if [ "${3:-}" = exempt ]; then
        printf -- '---\nname: %s\ndisable-model-invocation: true\n---\n' "$1" > "$ROOT/skills/$1/SKILL.md"
    else
        printf -- '---\nname: %s\n---\n' "$1" > "$ROOT/skills/$1/SKILL.md"
    fi
    printf '{"evals": [%s]}\n' "$2" > "$ROOT/skills/$1/evals/evals.json"
}

run_check() {
    OUT=$("$BASH" "$ROOT/scripts/check-evals-exist.sh" 2>&1)
    RC=$?
}

# expect <label> <rc> [<text that must appear>...]
expect() {
    local label=$1 want=$2 ok=1 text
    shift 2
    if [ "$RC" != "$want" ]; then
        ok=0
        printf '  exit %s, want %s\n' "$RC" "$want"
    fi
    for text in "$@"; do
        case "$OUT" in
            *"$text"*) ;;
            *) ok=0; printf '  missing: %s\n' "$text" ;;
        esac
    done
    if [ "$ok" = 1 ]; then pass "$label"; else fail "$label"; printf '%s\n' "$OUT"; fi
}

# refute <label> <text that must not appear>
refute() {
    case "$OUT" in
        *"$2"*) fail "$1"; printf '%s\n' "$OUT" ;;
        *) pass "$1" ;;
    esac
}

new_tree
skill alpha "$SCRIPT,$DESCRIPTION"
skill beta "$SCRIPT"
run_check
expect "every skill covered: a clean pass" 0 "every one has a script case or an exemption"
refute "a clean pass names no uncovered skill" "UNCOVERED"

new_tree
skill alpha "$SCRIPT"
skill gamma "$DESCRIPTION,$DESCRIPTION"
run_check
expect "a skill with only description cases fails by name" 1 \
    "UNCOVERED gamma: no script case and no exemption" "1 have neither a script case nor an accepted exemption"
refute "a covered skill beside it is not named" "UNCOVERED alpha"

printf '{"script_case_exemption": "It hands work to nothing.", "evals": [%s]}\n' "$DESCRIPTION" \
    > "$ROOT/skills/gamma/evals/evals.json"
run_check
expect "an exempt skill passes, its reason printed" 0 "~ exempt: gamma: It hands work to nothing."
echo 'Then invoke `/alpha <topic>`.' >> "$ROOT/skills/gamma/SKILL.md"
run_check
expect "an exemption on a skill that makes a hand-off is refused" 1 \
    "UNCOVERED gamma: its exemption is refused: the skill hands work to another one" "skills/gamma/SKILL.md:4"

skill gamma "$DESCRIPTION,$SCRIPT"
run_check
expect "a skill that gained a script case passes" 0 "every one has a script case or an exemption"
refute "a skill that gained a script case is no longer named" "UNCOVERED gamma"

new_tree
skill alpha "$SCRIPT"
skill gamma '{"name": "no-grader", "prompt": "p", "expectations": ["e"]}'
run_check
expect "a case with no grader is not coverage" 1 "UNCOVERED gamma"

rm "$ROOT/scripts/lib/script-cases.py"
skill gamma "$SCRIPT"
run_check
expect "with no runner to ask the check fails" 1 "script-cases.py"

new_tree
skill alpha "$SCRIPT"
skill ref "$DESCRIPTION" exempt
mkdir -p "$ROOT/skills/bare" && printf -- '---\nname: bare\ndisable-model-invocation: true\n---\n' > "$ROOT/skills/bare/SKILL.md"
run_check
expect "a reference-only skill that keeps an evals.json still fails when uncovered" 1 \
    "UNCOVERED ref"
refute "a reference-only skill with no evals.json is not named" "UNCOVERED bare"

new_tree
skill alpha "$SCRIPT"
mkdir -p "$ROOT/skills/delta" && printf -- '---\nname: delta\n---\n' > "$ROOT/skills/delta/SKILL.md"
run_check
expect "a missing evals.json still fails, naming the skill" 1 "! delta -- needs skills/delta/evals/evals.json"

new_tree
skill alpha ''
run_check
expect "an empty evals list still fails" 1 "! alpha -- needs skills/alpha/evals/evals.json"
refute "an empty evals list is reported as missing, not as uncovered" "UNCOVERED alpha"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
