#!/usr/bin/env bash
# unit-ended-fixture_test.sh -- scripts/lib/unit-ended-fixture.sh gives a
# fixture the shipped UNIT_ENDED variable and `unit_ended` state, and nothing
# else.
#
# The text half needs awk and diff alone. The koto half compiles fixtures: one
# built around a state cut out of a shipped template compiles once the two are
# added, and one that lacks anything else is still refused. It compiles only,
# so it opens no session.
#
# Usage: bash scripts/lib/unit-ended-fixture_test.sh
# Exit codes: 0 all pass; 1 a failure; 87 the text half passed and there is no
# koto for the other.
set -uo pipefail
. "$(dirname "$0")/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd -P) || exit 1
. "$HERE/suite-skip.sh" || exit 1
. "$HERE/unit-ended-fixture.sh" || exit 1
ROOT=$(cd "$HERE/../.." && pwd -P) || exit 1

T=$(mktemp -d "${TMPDIR:-/tmp}/unit-ended-fixture.XXXXXX") || exit 1
cleanup() { case "${T:-}" in */unit-ended-fixture.*) rm -rf "$T" ;; esac; return 0; }
ktg_on_exit cleanup

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

# shipped <out> [<reason>]: a stand-in for a shipped template. The reason is a
# parameter so a case can show the text comes from the file, not the helper.
shipped() {
    cat >"$1" <<EOF
---
name: shipped
version: "1.0"
initial_state: work
variables:
  OTHER:
    description: not copied
    default: ""
  UNIT_ENDED:
    description: >-
      Never set.
    pattern: '^\$'
    default: ""

states:
  work:
    transitions:
      - target: unit_ended
        when:
          vars.UNIT_ENDED:
            is_set: true
  unit_ended:
    terminal: true
    failure: true
    result:
      outcome: unit-ended
      reason: "${2:-over}"
  done:
    terminal: true
---

## work

Work.

## unit_ended

Ended here.

## done

Done.
EOF
}

# piece <out> [--no-variables]: a fixture around one cut-out state.
piece() {
    {
        printf '%s\n' '---' 'name: piece' 'version: "1.0"' 'initial_state: work'
        [ "${2-}" = --no-variables ] || printf '%s\n' 'variables:' '  MINE:' '    default: ""'
        printf '%s\n' 'states:' '  work:' '    transitions:' '      - target: unit_ended' \
            '        when:' '          vars.UNIT_ENDED:' '            is_set: true' '      - target: done' \
            '  done:' '    terminal: true' '---' '' '## work' '' 'states:' '' '## done' '' 'Done.'
    } >"$1"
}

# added <name> <before> <after> <want file>: the lines the helper added are
# exactly those of <want file>, and it removed none.
added() {
    diff "$2" "$3" >"$T/diff"
    if grep -q '^<' "$T/diff"; then fail "$1" "it removed: $(grep '^<' "$T/diff" | head -3)"; return; fi
    grep '^>' "$T/diff" | sed 's/^> \{0,1\}//' >"$T/got"
    if cmp -s "$T/got" "$4"; then pass "$1"; else fail "$1" "$(diff "$4" "$T/got" | head -8)"; fi
}

# want <out> <reason> [variables]: the lines the helper should add.
want() {
    {
        [ -z "${3-}" ] || echo "variables:"
        printf '%s\n' '  UNIT_ENDED:' '    description: >-' '      Never set.' "    pattern: '^\$'" '    default: ""' \
            '  unit_ended:' '    terminal: true' '    failure: true' '    result:' '      outcome: unit-ended' \
            "      reason: \"$2\"" '' '## unit_ended' '' 'Ended here.' ''
    } >"$1"
}

echo "== what it adds =="
shipped "$T/shipped.md"
piece "$T/a.md"; cp "$T/a.md" "$T/a.before"
unit_ended_fixture "$T/shipped.md" "$T/a.md" 2>"$T/err" || fail "a fixture with variables is accepted" "$(cat "$T/err")"
want "$T/want" over
added "the variable, the state and its section, and no other line" "$T/a.before" "$T/a.md" "$T/want"
[ "$(grep -A1 '^variables:$' "$T/a.md" | tail -1)" = "  UNIT_ENDED:" ] \
    && pass "the variable goes under the fixture's variables" || fail "the variable goes under the fixture's variables" "$(cat "$T/a.md")"

piece "$T/b.md" --no-variables; cp "$T/b.md" "$T/b.before"
unit_ended_fixture "$T/shipped.md" "$T/b.md" 2>"$T/err" || fail "a fixture with no variables is accepted" "$(cat "$T/err")"
want "$T/want" over variables
added "a fixture with no variables gets the block too" "$T/b.before" "$T/b.md" "$T/want"

shipped "$T/changed.md" "another reason"
piece "$T/c.md"; cp "$T/c.md" "$T/c.before"
unit_ended_fixture "$T/changed.md" "$T/c.md" 2>"$T/err" || fail "a changed template is accepted" "$(cat "$T/err")"
want "$T/want" "another reason"
added "a change to the shipped state reaches the fixture" "$T/c.before" "$T/c.md" "$T/want"

echo "== what it refuses =="
# refuses <name> <shipped> <fixture> <words in the message>: exit 1, saying so,
# with the fixture as it was.
refuses() {
    local rc
    cp "$3" "$T/r.before"
    unit_ended_fixture "$2" "$3" 2>"$T/err"; rc=$?
    if [ "$rc" -ne 1 ]; then fail "$1" "exit $rc"
    elif ! grep -qF "$4" "$T/err"; then fail "$1" "the message is: $(cat "$T/err")"
    elif ! cmp -s "$3" "$T/r.before"; then fail "$1" "the fixture changed"
    else pass "$1"; fi
}
piece "$T/d.md"
awk '/^  UNIT_ENDED:/ { skip = 1; next } /^$/ { skip = 0 } !skip' "$T/shipped.md" >"$T/no-var.md"
awk '/^  unit_ended:/ { skip = 1; next } /^  done:/ { skip = 0 } !skip' "$T/shipped.md" >"$T/no-state.md"
awk '/^## unit_ended/ { skip = 1; next } /^## done/ { skip = 0 } !skip' "$T/shipped.md" >"$T/no-section.md"
refuses "a shipped template without the variable" "$T/no-var.md" "$T/d.md" "$T/no-var.md has no unit_ended variable"
refuses "a shipped template without the state" "$T/no-state.md" "$T/d.md" "$T/no-state.md has no unit_ended state"
refuses "a shipped template without the section" "$T/no-section.md" "$T/d.md" "$T/no-section.md has no unit_ended section"
refuses "a fixture that already has them" "$T/shipped.md" "$T/a.md" "already has a unit_ended variable"
unit_ended_fixture "$T/none.md" "$T/d.md" 2>"$T/err" && fail "a missing template" "exit 0" \
    || { grep -q "can't read the shipped template" "$T/err" && pass "a missing template" || fail "a missing template" "$(cat "$T/err")"; }
unit_ended_fixture "$T/shipped.md" "$T/none.md" 2>"$T/err" && fail "a missing fixture" "exit 0" \
    || { grep -q "can't read the fixture" "$T/err" && pass "a missing fixture" || fail "a missing fixture" "$(cat "$T/err")"; }
if ls "$T"/*.ue-* >/dev/null 2>&1; then fail "it leaves no file behind" "$(ls "$T")"; else pass "it leaves no file behind"; fi

finish() { echo "passed: $PASS   failed: $FAIL"; [ "$FAIL" -eq 0 ] || exit 1; }
if ! command -v koto >/dev/null 2>&1; then
    finish
    suite_skip "koto is not on PATH; the compile half did not run"
fi

echo "== what koto makes of it =="
export HOME="$T/home"
mkdir -p "$HOME"
WORK_ON="$ROOT/skills/work-on/koto-templates/work-on.md"
# cut_fixture <out>: verification_deferred as shipped, its other
# targets stub terminals.
cut_fixture() {
    local t targets block
    block=$(awk '$0 == "  verification_deferred:" { on = 1; print; next } on && /^  [a-z_]+:$/ { exit } on { print }' "$WORK_ON")
    targets=$(printf '%s\n' "$block" | awk '/^      - target:/ && $3 != "unit_ended" { print $3 }' | sort -u)
    {
        printf '%s\n' '---' 'name: cut' 'version: "1.0"' 'description: One shipped state.' \
            'initial_state: verification_deferred' 'variables:'
        for t in SHARED_BRANCH PLUGIN_ROOT VERIFICATION VERIFICATION_DEFERRAL_REASON; do
            printf '%s\n' "  $t:" '    description: fixture' '    default: ""'
        done
        printf '%s\n' 'states:' "$block"
        for t in $targets; do printf '%s\n' "  $t:" '    terminal: true'; done
        printf '%s\n' '---' '' '## verification_deferred' '' 'Cut.'
        for t in $targets; do printf '%s\n' '' "## $t" '' 'Stub.'; done
    } >"$1"
}
compiles() { koto template compile "$1" >"$T/err" 2>&1; }

cut_fixture "$T/cut.md"
if compiles "$T/cut.md"; then
    fail "koto refuses the cut-out state without the two declarations" "it compiled"
else
    pass "koto refuses the cut-out state without the two declarations"
fi
cp "$T/cut.md" "$T/whole.md"
unit_ended_fixture "$WORK_ON" "$T/whole.md" 2>"$T/err" || fail "the shipped work-on.md is accepted" "$(cat "$T/err")"
if compiles "$T/whole.md"; then pass "it compiles once they are added"; else fail "it compiles once they are added" "$(head -3 "$T/err")"; fi

# A piece that lacks something else stays refused, each for its own reason.
# still_refused <name> <awk that takes something out> <words koto must say>
still_refused() {
    awk "$2" "$T/cut.md" >"$T/lacks.md"
    if cmp -s "$T/lacks.md" "$T/cut.md"; then fail "$1" "nothing was taken out"; return; fi
    unit_ended_fixture "$WORK_ON" "$T/lacks.md" 2>"$T/err" || { fail "$1" "$(cat "$T/err")"; return; }
    if compiles "$T/lacks.md"; then fail "$1" "it compiled"
    elif grep -q "$3" "$T/err" && ! grep -qi 'unit_ended' "$T/err"; then pass "$1"
    else fail "$1" "koto says: $(head -3 "$T/err")"; fi
}
still_refused "a piece that lacks another target is still refused" \
    '/^  pass_counting:$/ { getline; next } /^## pass_counting$/ { getline; getline; next } { print }' pass_counting
still_refused "a piece that lacks another variable is still refused" \
    '/^  VERIFICATION:$/ { getline; getline; next } { print }' 'VERIFICATION'

finish
