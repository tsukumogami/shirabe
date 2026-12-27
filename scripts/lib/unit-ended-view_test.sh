#!/usr/bin/env bash
# unit-ended-view_test.sh -- scripts/lib/unit-ended-view.sh leaves out the
# generated edge and condition, and nothing else.
#
# Each case is a compiled template cut down to what matters: what goes in, and
# what the view must print. The last block changes a template the way a mistake
# would and shows that the view changes with it, so a suite that reads the view
# still fails.
#
# Needs jq alone.
# Usage: bash scripts/lib/unit-ended-view_test.sh
# Exit codes: 0 all pass; 1 a failure.
set -uo pipefail
. "$(dirname "$0")/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd -P) || exit 1
. "$HERE/unit-ended-view.sh" || exit 1
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is not on PATH"; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/unit-ended-view.XXXXXX") || exit 1
cleanup() { case "${T:-}" in */unit-ended-view.*) rm -rf "$T" ;; esac; return 0; }
ktg_on_exit cleanup

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

# view <json>: the view of it, in one line.
view() {
    printf '%s' "$1" >"$T/in.json"
    unit_ended_view "$T/in.json" 2>"$T/err" | jq -cS .
}

# edges <name> <edges in> <edges out>: a template whose one state has <edges in>.
edges() {
    local want got
    want=$(printf '{"states":{"a":{"transitions":%s}}}' "$3" | jq -cS .)
    got=$(view "{\"states\":{\"a\":{\"transitions\":$2}}}")
    if [ "$got" = "$want" ]; then pass "$1"; else fail "$1" "want $want, got $got"; fi
}

ENDED='{"target":"unit_ended","when":{"vars.UNIT_ENDED":{"is_set":true}}}'

echo "== what it leaves out =="
edges "the generated edge" "[$ENDED]" '[]'
edges "the condition beside others, which stay" \
    "[{\"target\":\"b\",\"when\":{\"gates.g.exit_code\":0,\"vars.UNIT_ENDED\":{\"is_set\":false}}},$ENDED]" \
    '[{"target":"b","when":{"gates.g.exit_code":0}}]'
edges "the condition on a lone edge, with the when it leaves empty" \
    "[{\"target\":\"b\",\"when\":{\"vars.UNIT_ENDED\":{\"is_set\":false}},\"context_assignments\":{\"k\":\"v\"}},$ENDED]" \
    '[{"target":"b","context_assignments":{"k":"v"}}]'

echo "== what it keeps =="
# keeps <name> <edges>: the view is what went in.
keeps() { edges "$1" "$2" "$2"; }
keeps "edges with neither, in their order" \
    '[{"target":"c","when":{"x":1}},{"target":"b","when":{"vars.OTHER":{"is_set":true}}},{"target":"d"}]'
keeps "an edge to unit_ended with no condition" '[{"target":"unit_ended"}]'
keeps "an edge to unit_ended on another condition" '[{"target":"unit_ended","when":{"gates.g.exit_code":1}}]'
keeps "an edge to unit_ended with a second condition" \
    '[{"target":"unit_ended","when":{"gates.g.exit_code":1,"vars.UNIT_ENDED":{"is_set":true}}}]'
keeps "an edge to unit_ended that assigns something" \
    '[{"target":"unit_ended","when":{"vars.UNIT_ENDED":{"is_set":true}},"context_assignments":{"k":"v"}}]'
keeps "an edge elsewhere that asks for the variable" '[{"target":"b","when":{"vars.UNIT_ENDED":{"is_set":true}}}]'
keeps "the variable compared with a value" '[{"target":"b","when":{"vars.UNIT_ENDED":"x"}}]'
keeps "a when that was empty already" '[{"target":"b","when":{}}]'

WHOLE='{"initial_state":"a","variables":{"UNIT_ENDED":{"pattern":"^$"}},"states":{"a":{"gates":{"g":{"type":"command"}},"accepts":{"x":{}},"directive":"UNIT_ENDED unit_ended","transitions":[]},"unit_ended":{"terminal":true,"failure":true,"result":{"outcome":"unit-ended"}}}}'
if [ "$(view "$WHOLE")" = "$(printf '%s' "$WHOLE" | jq -cS .)" ]; then
    pass "the variable, the terminal, gates, evidence and directives"
else
    fail "the variable, the terminal, gates, evidence and directives" "$(view "$WHOLE")"
fi

echo "== a mistake still shows =="
GOOD="{\"states\":{\"a\":{\"transitions\":[{\"target\":\"b\",\"when\":{\"gates.g.exit_code\":0,\"vars.UNIT_ENDED\":{\"is_set\":false}}},$ENDED]}}}"
# shows <name> <jq edit>: the edit changes the template, and so the view.
shows() {
    local bad
    bad=$(printf '%s' "$GOOD" | jq -c "$2")
    if [ "$(view "$bad")" != "$(view "$GOOD")" ]; then pass "$1"; else fail "$1" "the view is the same"; fi
}
shows "a changed target" '.states.a.transitions[0].target = "c"'
shows "a changed condition" '.states.a.transitions[0].when["gates.g.exit_code"] = 1'
shows "an extra condition" '.states.a.transitions[0].when["vars.MODE"] = "auto"'
shows "a dropped condition" 'del(.states.a.transitions[0].when["gates.g.exit_code"])'
shows "an extra edge" '.states.a.transitions += [{target: "c", when: {y: 1}}]'
shows "a dropped edge" 'del(.states.a.transitions[0])'
shows "an assignment" '.states.a.transitions[0].context_assignments = {k: "v"}'

echo "== what it can't read =="
# refused <name> <file text>
refused() {
    local out
    printf '%s' "$2" >"$T/in.json"
    if out=$(unit_ended_view "$T/in.json" 2>/dev/null); then
        fail "$1" "it exited 0"
    elif [ -n "$out" ]; then
        fail "$1" "it printed [$out]"
    else
        pass "$1"
    fi
}
refused "text that isn't JSON fails and prints nothing" 'not json'
refused "JSON with no states fails and prints nothing" '{"a":1}'

echo "== the same view of a template's text =="
# text <name> <transitions in> <transitions out>, both as the template has them.
text() {
    local want got
    printf -- '---\nstates:\n  a:\n    transitions:\n%s\n---\n\n## a\n' "$2" >"$T/in.md"
    want=$(printf -- '---\nstates:\n  a:\n    transitions:\n%s---\n\n## a\n' "$3")
    got=$(unit_ended_view_source "$T/in.md")
    if [ "$got" = "$want" ]; then pass "$1"; else fail "$1" "want [$want], got [$got]"; fi
}
E='      - target: unit_ended
        when:
          vars.UNIT_ENDED:
            is_set: true'
UNSET='          vars.UNIT_ENDED:
            is_set: false'
B='      - target: b
        when:
'
text "leaves out the generated edge, and the condition beside another" "$B          x: 1
$UNSET
$E" "$B          x: 1
"
text "and the when the condition leaves empty" "$B$UNSET
        context_assignments:
          k: v
$E" "      - target: b
        context_assignments:
          k: v
"
for kept in "      - target: unit_ended" "$E
          x: 1" "$E
        context_assignments:
          k: v" "$B          vars.UNIT_ENDED:
            is_set: true" "$B          vars.UNIT_ENDED: x"; do
    text "keeps [$(printf '%s' "$kept" | tr -s '\n ' ' ')]" "$kept" "$kept
"
done
printf -- '---\nstates:\n---\n%s\n' "$E" >"$T/in.md"
if unit_ended_view_source "$T/in.md" | cmp -s - "$T/in.md"; then pass "keeps the directives' text"; else fail "keeps the directives' text"; fi
if out=$(unit_ended_view_source "$T/none.md" 2>/dev/null) || [ -n "$out" ]; then
    fail "a file it can't read fails and prints nothing" "$out"
else
    pass "a file it can't read fails and prints nothing"
fi
# On the shipped templates, what's gone is only lines the script writes.
for tpl in work-on/koto-templates/work-on scope/koto-templates/scope execute/koto-templates/execute \
    execute/koto-templates/execute-coordinated deliver/koto-templates/deliver; do
    f="$HERE/../../skills/$tpl.md"
    unit_ended_view_source "$f" >"$T/view.md"
    gone=$(diff "$f" "$T/view.md" | grep '^[<>]' | sort -u)
    left=$(grep -cE '^ +- target: unit_ended$|^ +vars\.UNIT_ENDED:$' "$T/view.md")
    want=$(printf '%s\n' "<         when:" "<       - target: unit_ended" "<             is_set: false" \
        "<             is_set: true" "<           vars.UNIT_ENDED:" | sort)
    extra=$(printf '%s\n' "$gone" | grep -vxF "$want")
    if [ -z "$extra" ] && [ "$left" -eq 0 ] && [ -n "$gone" ]; then
        pass "${tpl##*/}.md: every edge and condition is out, and nothing else"
    else
        fail "${tpl##*/}.md: every edge and condition is out, and nothing else" "$left left; also gone: $extra"
    fi
done

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
